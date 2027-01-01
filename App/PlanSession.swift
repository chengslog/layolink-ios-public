import AuthenticationServices
import CryptoKit
import Network
import Security
import SwiftUI

private extension Data {
    var url64: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

}

@MainActor final class PlanSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = PlanSession()
    private let issuer = "https://auth.openai.com"
    private let api = "https://api.openai.com/v1"
    private var browser: ASWebAuthenticationSession?
    private var changing = false {
        didSet { if changing { authorization = UUID() } }
    }
    // A login or logout invalidates outstanding streams even if the UI
    // audience stays the same. Ordinary token rotation leaves them intact.
    private var authorization = UUID()
    private var invalid: ChaoXiError { .invalid("请重新登录 ChatGPT，并允许使用套餐。") }
    private struct Ticket: Codable, Equatable {
        var client, subject, access, refresh, label: String
        var expires: Date
        var scopes, identityToken, hostID: String?
        var signedOut: Bool?
    }
    private var clientID: String? {
        guard #available(iOS 17.4, *),
              let client = Bundle.main.infoDictionary?["SIWCClientID"] as? String,
              let redirect = Bundle.main.infoDictionary?["SIWCCallback"] as? String,
              PlanProtocol.registered(client:client,redirect:redirect) != nil else { return nil }
        return client
    }
    // The self-hosted open-source client never substitutes a loopback for a registered redirect.
    var usesLoopback: Bool {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-NoLoginConfiguration") { return false }
        #endif
        return ["SIWCClientID","SIWCCallback"].allSatisfy {
            (Bundle.main.infoDictionary?[$0] as? String ?? "").isEmpty
        }
    }
    var configured: Bool { usesLoopback || clientID != nil }
    #if DEBUG && targetEnvironment(simulator)
    private static let fixture: [String] = {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-ChaoXiScreens"), args.contains("-ServiceFixture"),
              let i = args.firstIndex(of: "-TestStorage"), args.indices.contains(i + 1),
              UUID(uuidString: args[i + 1]) != nil else { return [] }
        return args
    }()
    private lazy var sample: Ticket? = {
        let args = Self.fixture
        guard !args.isEmpty, !args.contains("-SignedOutPlan") else { return nil }
        return Ticket(client: "fixture", subject: "fixture", access: "sample", refresh: "initial",
                      label: "sample-long-account-for-layout-checks@example.invalid",
                      expires: Date().addingTimeInterval(args.contains("-ExpiredPlan") ? -1 : 600),
                      scopes: args.contains("-ConsentPlan") ? "openid" : PlanProtocol.scope)
    }()
    private var sampleAttempts = 0
    #endif
    private func localTicket() throws -> Ticket? {
        let text = try Secret.planSession.read()
        guard !text.isEmpty else { return nil }
        let ticket = try JSONDecoder().decode(Ticket.self, from:Data(text.utf8))
        let host = try Secret.localHost.read()
        guard !host.isEmpty, ticket.hostID == host, LocalAuthorization.validID(ticket.client),
              !ticket.subject.isEmpty, ticket.access.isEmpty || PlanProtocol.allowsInference(ticket.scopes,refreshing:false) else { throw invalid }
        return ticket
    }
    private func load() throws -> Ticket {
        #if DEBUG && targetEnvironment(simulator)
        if !Self.fixture.isEmpty {
            guard let sample else { throw invalid }
            return sample
        }
        #endif
        if usesLoopback {
            guard let current = try localTicket() else { throw invalid }
            return current
        }
        guard let client = clientID else {
            throw ChaoXiError.invalid("此构建或系统无法登录 ChatGPT。请在助手服务中选择本机整理。")
        }
        let bytes = Data(try Secret.planSession.read().utf8)
        guard let ticket = try? JSONDecoder().decode(Ticket.self, from: bytes), ticket.client == client else { throw invalid }
        return ticket
    }
    var needsConsent: Bool {
        guard usesLoopback, let ticket = try? load(), ticket.signedOut != true else { return false }
        return !PlanProtocol.allowsInference(ticket.scopes,refreshing:false)
    }
    enum State: String {
        case unavailable = "不可用", absent = "未登录", signedOut = "已退出，可重新登录"
        case consent = "未授权套餐", login = "请重新登录", expired = "需刷新", authorized = "已授权"
        var ready: Bool { self == .authorized || self == .expired }
    }
    struct Status {
        let account: String?
        let state: State
        var expires: Date?
    }
    // Only this non-secret projection is observed by the two settings screens.
    @Observable fileprivate final class Display { var status: Status? }
    private let display = Display()
    var status: Status {
        let value = display.status ?? readStatus()
        if let expiry = value.expires, expiry <= Date() {
            return Status(account: value.account, state: .expired, expires: expiry)
        }
        return value
    }

    private func readStatus() -> Status {
        guard configured else { return Status(account: nil, state: .unavailable) }
        guard let t = try? load() else { return Status(account: nil, state: .absent) }
        if t.signedOut == true { return Status(account: nil, state: .signedOut) }
        if usesLoopback && !PlanProtocol.allowsInference(t.scopes, refreshing: false) {
            return Status(account: t.label, state: .consent)
        }
        if t.access.isEmpty || t.refresh.isEmpty { return Status(account: t.label, state: .login) }
        return Status(account: t.label, state: .authorized, expires: t.expires)
    }

    private func save(_ ticket: Ticket?) throws {
        #if DEBUG && targetEnvironment(simulator)
        if !Self.fixture.isEmpty {
            sample = ticket
            didSave()
            return
        }
        #endif
        let value = try ticket.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        try Secret.planSession.save(value ?? "")
        didSave()
    }

    private func didSave() {
        catalogCache = nil
        stopRecovery()
        display.status = readStatus()
    }

    struct Scope: Equatable {
        let audience: UUID?
        let profile: String?
        @MainActor init?(_ app: AppStore) {
            guard app.studioOptions.provider == .plan else { return nil }
            audience = app.studioOptions.audience
            profile = app.workspace.local.pairedID
        }
    }
    private weak var owner: AppStore?
    private var scope: Scope?
    private var generation = UUID()
    private var foreground = false
    private var renewal: Task<String, Error>?
    private var recovery: NWPathMonitor?
    private var offline = false

    func bind(_ app: AppStore) {
        let next = Scope(app)
        if owner !== app || next != scope {
            owner = app
            scope = next
            generation = UUID()
            renewal?.cancel()
            renewal = nil
            catalogCache = nil
            display.status = nil
            stopRecovery()
        }
    }

    func activate(_ app: AppStore, foreground: Bool) {
        bind(app)
        self.foreground = foreground
        guard foreground, scope != nil else { stopRecovery(); return }
        if app.testClock != nil {
            #if DEBUG && targetEnvironment(simulator)
            guard Self.fixture.contains("-AutomaticPlan") else { return }
            #else
            return
            #endif
        }
        // Do not wait for prices or reminders, and never start a browser or a
        // model catalog request just to renew a locally expired authorization.
        let id = generation
        Task {
            await Task.yield()
            guard self.foreground, self.current(id), !self.changing, self.renewal == nil else { return }
            self.display.status = self.readStatus()
            guard let expiry = self.status.expires, Self.due(expiry) else { return }
            _ = try? await self.token()
        }
    }

    private static func due(_ expiry: Date) -> Bool { expiry.timeIntervalSinceNow <= 90 }

    private func current(_ id: UUID) -> Bool {
        guard generation == id, let owner, let scope else { return false }
        return Scope(owner) == scope
    }

    private func stopRecovery() {
        recovery?.cancel()
        recovery = nil
        offline = false
    }

    private func retryOnReconnect(_ error: Error) {
        guard foreground, status.state.ready else { return }
        if (error as? URLError)?.code == .notConnectedToInternet { offline = true }
        guard recovery == nil else { return }
        let monitor = NWPathMonitor()
        recovery = monitor
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            let available = path.status == .satisfied
            Task { @MainActor in
                guard let self, let monitor, self.recovery === monitor else { return }
                let restored = self.offline && available
                self.offline = !available
                if restored, let app = self.owner { self.activate(app, foreground: self.foreground) }
            }
        }
        monitor.start(queue: .main)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? UIWindow()
    }
    private func request(_ path: String, form: [String:String]? = nil, bearer: String? = nil,
                         renewing: Ticket? = nil) async throws -> [String:Any] {
        let id = generation
        let url = try HTTPSClient.address(path)
        guard url.host == (bearer == nil ? "auth.openai.com" : "api.openai.com"), url.port == nil else { throw invalid }
        var r = URLRequest(url: url)
        if let form {
            r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            r.httpBody = Data(form.map { key, value in
                key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
            }.joined(separator: "&").utf8)
        }
        if let bearer { r.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        let result: HTTPResult
        #if DEBUG && targetEnvironment(simulator)
        if !Self.fixture.isEmpty {
            guard Self.fixture.contains("-AutomaticPlan") else { throw invalid }
            if path.hasSuffix("openid-configuration") {
                return ["issuer":issuer, "token_endpoint":issuer + "/fixture"]
            }
            guard renewing != nil else { throw invalid }
            sampleAttempts += 1
            if Self.fixture.contains("-RetryPlan") && sampleAttempts == 1 { throw URLError(.timedOut) }
            #if targetEnvironment(simulator)
            if Self.fixture.contains("-WaitForTaskReturn53") {
                // Hold this synthetic renewal across real inbox navigation.
                // Never block the main actor or accept a duplicate exchange.
                let expected = Self.fixture.contains("-RetryPlan") ? 2 : 1
                guard sampleAttempts == expected, owner?.activeScope == nil else { throw invalid }
                let deadline = Date().addingTimeInterval(180)
                while owner?.activeScope != .list(.inbox) {
                    guard Date() < deadline else { throw URLError(.timedOut) }
                    try await Task.sleep(for: .milliseconds(50))
                }
                while owner?.isRoot != true {
                    guard Date() < deadline else { throw URLError(.timedOut) }
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard sampleAttempts == expected else { throw invalid }
            }
            #endif
            if Self.fixture.contains("-RejectPlan") {
                result = HTTPResult(data: Data(#"{"error":"invalid_grant"}"#.utf8), status: 400)
            } else {
                return ["access_token":"sample", "refresh_token":UUID().uuidString, "expires_in":600]
            }
        } else {
            result = try await HTTPSClient.shared.perform(r)
        }
        #else
        result = try await HTTPSClient.shared.perform(r)
        #endif
        if renewing != nil || bearer != nil {
            guard current(id), !Task.isCancelled else { throw CancellationError() }
        }
        if result.status == 401, let bearer { try requireLogin(access:bearer) }
        if let renewing, [400,401].contains(result.status),
           let error = try? JSONSerialization.jsonObject(with:result.data) as? [String:Any],
           error["error"] as? String == "invalid_grant", (try? load()) == renewing {
            try requireLogin(access:renewing.access)
        }
        if bearer != nil && !(200...299).contains(result.status) {
            throw ChaoXiError.invalid("模型目录请求失败（HTTP \(result.status)），请核对套餐权限或稍后重试。")
        }
        let data = try result.checked()
        if data.isEmpty { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String:Any] else { throw invalid }
        return object
    }
    private func verify(_ jwt: String, nonce: String, client: String, keys: String) async throws -> (String,String) {
        guard let jwks = try await request(keys)["keys"] as? [[String:Any]] else { throw invalid }
        return try PlanIdentity.verify(jwt,nonce:nonce,client:client,issuer:issuer,jwks:jwks)
    }
    private func discovery() async throws -> [String:Any] {
        let doc = try await request(issuer + "/.well-known/openid-configuration")
        guard doc["issuer"] as? String == issuer else { throw invalid }
        return doc
    }
    private func registerLocal() async throws {
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.arguments.contains("-LocalAuthorizationFixture") else { throw invalid }
        let synthetic = LocalAuthorization(previous:nil, hostID:"urn:uuid:"+UUID().uuidString)
        let returned = try await LocalBrowser(synthetic).run(self)
        guard returned.form["code"] == "fixture", returned.client == "synthetic_client" else { throw invalid }
        throw ChaoXiError.invalid("模拟回跳已完成，未登录真实账号。")
        #else
        guard !changing else { throw invalid }
        changing = true
        defer { changing = false }
        let id = generation
        let old = try localTicket()
        var host = try Secret.localHost.read()
        if host.isEmpty {
            host = "urn:uuid:" + UUID().uuidString.lowercased()
            try Secret.localHost.save(host)
        }
        let pendingID = try Secret.localRegistration.read().nonempty
        let attempt = LocalAuthorization(previous:old?.client ?? pendingID,hostID:host,consent:needsConsent)
        let returned = try await LocalBrowser(attempt).run(self)
        try Task.checkCancellation()
        guard current(id) else { throw CancellationError() }
        guard attempt.live else { throw URLError(.timedOut) }
        if old == nil { try Secret.localRegistration.save(returned.client) }
        let result = try await request(LocalAuthorization.tokenURL, form:returned.form)
        guard let jwt = result["id_token"] as? String,
              (result["token_type"] as? String)?.lowercased() == "bearer" else {
            throw ChaoXiError.invalid("未收到有效的身份令牌，请重新登录。")
        }
        let (subject,label) = try await verify(jwt,nonce:attempt.nonce,client:returned.client,keys:LocalAuthorization.keys)
        guard old == nil || (old?.subject == subject && old?.client == returned.client) else {
            throw ChaoXiError.invalid("与已登记账号不符。未替换本机授权。")
        }
        try Task.checkCancellation()
        guard current(id) else { throw CancellationError() }
        var ticket = Ticket(client:returned.client,subject:subject,access:"",refresh:"",label:label,
                            expires:Date(),identityToken:jwt,hostID:host)
        if !PlanProtocol.allowsInference(result["scope"] as? String,refreshing:false) {
            ticket.scopes = result["scope"] as? String
            ticket.refresh = result["refresh_token"] as? String ?? ""
            try save(ticket)
            try Secret.localRegistration.save("")
            throw ChaoXiError.invalid("已验证身份，但尚未授权套餐。可在助手服务中点「授权 ChatGPT 套餐」。")
        }
        _ = try store(result,ticket:ticket)
        try Secret.localRegistration.save("")
        #endif
    }
    func login() async throws {
        guard renewal == nil else { throw invalid }
        let id = generation
        if usesLoopback { try await registerLocal(); return }
        guard #available(iOS 17.4, *), !changing,
              let client = clientID,
              let redirect = Bundle.main.infoDictionary?["SIWCCallback"] as? String,
              let url = PlanProtocol.registered(client:client,redirect:redirect), let host = url.host
        else { throw ChaoXiError.invalid("需要 iOS 17.4 及已注册的公开客户端、HTTPS 回调与关联域名。") }
        changing = true
        defer { changing = false; browser = nil }
        let doc = try await discovery()
        guard let endpoint = doc["authorization_endpoint"] as? String,
              var address = URLComponents(string: endpoint), address.host == "auth.openai.com", address.scheme == "https",
              let tokenURL = doc["token_endpoint"] as? String, let jwks = doc["jwks_uri"] as? String else { throw invalid }
        let state = UUID().uuidString, nonce = UUID().uuidString
        let verifier = UUID().uuidString + UUID().uuidString
        let fields = ["client_id":client, "response_type":"code", "redirect_uri":redirect,
                      "scope":PlanProtocol.scope,
                      "state":state, "nonce":nonce, "resource":api, "code_challenge_method":"S256",
                      "code_challenge":Data(SHA256.hash(data: Data(verifier.utf8))).url64]
        address.queryItems = fields.map { URLQueryItem(name:$0.key, value:$0.value) }
        guard let auth = address.url else { throw invalid }
        let received: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: auth, callback: .https(host: host, path: url.path)) { result, error in
                if let result { continuation.resume(returning: result) }
                else { continuation.resume(throwing: error ?? URLError(.cancelled)) }
            }
            browser = session
            session.presentationContextProvider = self
            if !session.start() { continuation.resume(throwing: URLError(.cannotConnectToHost)) }
        }
        let code = try PlanProtocol.code(received,redirect:redirect,state:state)
        let result = try await request(tokenURL, form: ["client_id":client, "grant_type":"authorization_code",
            "code":code, "code_verifier":verifier, "redirect_uri":redirect, "resource":api])
        guard let jwt = result["id_token"] as? String else { throw invalid }
        let (subject,label) = try await verify(jwt, nonce:nonce, client:client, keys:jwks)
        guard current(id), !Task.isCancelled else { throw CancellationError() }
        if let old = try? load(), old.subject != subject { throw ChaoXiError.invalid("切换账号前请先退出。") }
        _ = try store(result, ticket: Ticket(client:client, subject:subject, access:"", refresh:"", label:label, expires:Date()))
    }
    private func store(_ response: [String:Any], ticket: Ticket) throws -> String {
        var next = ticket
        let refreshing = !ticket.refresh.isEmpty
        guard PlanProtocol.allowsInference(response["scope"] as? String, refreshing: refreshing),
              let access = response["access_token"] as? String, !access.isEmpty,
              let ttl = PlanIdentity.numericClaim(response["expires_in"]), ttl.isFinite, ttl > 0 else {
            throw ChaoXiError.invalid("授权响应缺少有效令牌或权限，请重新登录。")
        }
        let returnedRefresh = (response["refresh_token"] as? String)?.nonempty
        if usesLoopback {
            guard let rotated = returnedRefresh, rotated != ticket.refresh else {
                throw ChaoXiError.invalid("未收到轮换的刷新令牌，请重新登录。")
            }
            next.scopes = (response["scope"] as? String)?.nonempty ?? ticket.scopes
            guard PlanProtocol.allowsInference(next.scopes, refreshing: false) else {
                throw ChaoXiError.invalid("缺少 ChatGPT 套餐调用权限，请重新授权。")
            }
        }
        next.access = access
        next.refresh = returnedRefresh ?? ticket.refresh
        guard !next.refresh.isEmpty else {
            throw ChaoXiError.invalid("未收到刷新令牌，请重新登录。")
        }
        next.expires = Date().addingTimeInterval(ttl)
        try save(next)
        return access
    }
    private func requireLogin(access: String) throws -> Never {
        if var current = try? load(), current.access == access {
            current.access = ""
            current.expires = Date(timeIntervalSince1970:0)
            try save(current)
        }
        throw invalid
    }
    func token(force: Bool = false) async throws -> String {
        let id = generation
        guard !changing, current(id) else { throw invalid }
        if let renewal { return try await renewal.value }
        let t = try load()
        guard t.signedOut != true, !t.access.isEmpty, !t.refresh.isEmpty,
              !usesLoopback || PlanProtocol.allowsInference(t.scopes, refreshing: false) else { throw invalid }
        if !force && !Self.due(t.expires) { return t.access }
        // The refresh token rotates. Detail, chat and foreground checks must
        // share one exchange even if the first caller leaves its screen.
        let task = Task<String, Error> {
            defer { if self.generation == id { self.renewal = nil } }
            do {
                try Task.checkCancellation()
                guard let endpoint = try await self.discovery()["token_endpoint"] as? String else { throw self.invalid }
                guard self.current(id), try self.load() == t else { throw CancellationError() }
                let result = try await self.request(endpoint, form:["grant_type":"refresh_token", "client_id":t.client,
                    "refresh_token":t.refresh, "resource":self.api], renewing: t)
                guard self.current(id), try self.load() == t else { throw CancellationError() }
                return try self.store(result, ticket:t)
            } catch {
                if self.current(id), !Task.isCancelled, (try? self.load()) == t {
                    self.display.status = Status(account: t.label, state: .expired)
                    self.retryOnReconnect(error)
                }
                throw error
            }
        }
        renewal = task
        return try await task.value
    }
    func logout(localOnly: Bool) async throws {
        guard !changing else { throw invalid }
        let id = generation
        if let renewal { _ = try? await renewal.value }
        guard generation == id, !changing, !Task.isCancelled else { throw CancellationError() }
        changing = true
        defer { changing = false }
        if !localOnly {
            let t = try load()
            guard !t.refresh.isEmpty, let endpoint = try await discovery()["revocation_endpoint"] as? String else { throw invalid }
            guard current(id), try load() == t, !Task.isCancelled else { throw CancellationError() }
            _ = try await request(endpoint, form:["token":t.refresh, "token_type_hint":"refresh_token", "client_id":t.client])
            guard current(id), try load() == t, !Task.isCancelled else { throw CancellationError() }
        }
        if usesLoopback {
            try Secret.localRegistration.save("")
            if !localOnly {
                var saved = try load()
                saved.access = ""
                saved.refresh = ""
                saved.identityToken = nil
                saved.label = ""
                saved.signedOut = true
                try save(saved)
                return
            }
        }
        try save(nil)
    }
    private var catalogCache: (subject:String, expires:Date, rows:[(String,String)])?
    func models() async throws -> [(String,String)] {
        let id = generation
        let access = try await token()
        guard current(id), try load().access == access, !Task.isCancelled else { throw CancellationError() }
        return try await catalog(access)
    }
    private func catalog(_ access: String) async throws -> [(String,String)] {
        let id = generation
        let rows: [(String,String)]
        do { rows = try StudioProvider.catalog(try await request(api + "/models", bearer:access)) }
        catch {
            if current(id), (try? load())?.access == access { catalogCache = nil }
            throw error
        }
        let ticket = try load()
        guard current(id), ticket.access == access else { throw invalid }
        catalogCache = (ticket.subject,Date().addingTimeInterval(300),rows)
        return rows
    }
    #if DEBUG && targetEnvironment(simulator)
    private var fixtureTurn = 0
    #endif
    func respond(_ prompt: String, model: String, instructions: String, parts: [StudioAttachment] = [], progress: (String) -> Void = { _ in }) async throws -> String {
        #if DEBUG && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-DailyFixture"), args.contains("-ChaoXiScreens"), args.contains("-TestStorage") {
            fixtureTurn += 1
            let r = try StudioProvider.responses(prompt,instructions:instructions,model:model,list:[("gpt-6.3-astra","Demo")],access:"fixture",parts:parts)
            let request = try JSONSerialization.jsonObject(with:r.httpBody ?? Data()) as? [String:Any]
            guard request?["stream"] as? Bool == true, request?["store"] as? Bool == false,
                  let input = request?["input"] as? [[String:Any]] else { throw invalid }
            if parts.isEmpty {
                guard input.first?["content"] as? String == prompt else { throw invalid }
            } else {
                if let document = parts.first(where: { $0.kind == .file && $0.name == "DailySample.txt" }) {
                    guard document.file == Data("Synthetic document".utf8) else { throw invalid }
                }
                let sent = input.first?["content"] as? [[String:String]]
                guard try sent == [["type":"input_text","text":prompt]] + parts.map({ try $0.content() }) else { throw invalid }
            }
            if args.contains("-ScopedActionsFixture") {
                guard let object = try JSONSerialization.jsonObject(with:Data(prompt.utf8)) as? [String:Any],
                      let input = object["本轮请求"] as? String else { throw invalid }
                if input.isEmpty {
                    guard parts.count == 1 && parts[0].source == "https://example.org/plain" else { throw invalid }
                    return #"{"reply":"仅收到原始链接","mode":"answer","cards":[]}"#
                }
                if input == "这是交易信息" {
                    guard parts.count == 1 && parts[0].source == "https://example.org/plain" else { throw invalid }
                    return #"{"reply":"要登记已经成交的部分吗？","mode":"clarify","cards":[]}"#
                }
                if input == "合成分组" {
                    return #"{"reply":"请核对四项安排","mode":"propose","authority":"合成分组","cards":[{"类型":"待办","标题":"合成联系场地","项目":"合成春展","标签":"合成外联"},{"类型":"区域","标题":"合成工作"},{"类型":"项目","标题":"合成春展","区域":"合成工作"},{"类型":"标签","标题":"合成外联"}]}"#
                }
                throw invalid
            }
            if args.contains("-Conversation47") {
                var stream = PlanProtocol.Stream()
                try await Task.sleep(for:.seconds(3))
                _ = try stream.consume(#"data: {"type":"response.output_text.delta","delta":"{\"reply\":\"图书馆"}"#)
                progress(stream.visibleText)
                try await Task.sleep(for:.seconds(13))
                _ = try stream.consume(#"data: {"type":"response.output_text.delta","delta":"是阅读空间。\",\"cards\":[]}"}"#)
                guard let text = try stream.consume(#"data: {"type":"response.completed"}"#) else { throw invalid }
                return text
            }
            let event: String
            if !parts.isEmpty { event = #"data: {"type":"response.output_text.delta","delta":"已收到材料"}"# }
            else if fixtureTurn == 1 { event = #"data: {"type":"response.output_text.delta","delta":"今天下午去图书馆。"}"# }
            else { event = #"data: {"type":"response.output_text.done","text":"{\"reply\":\"已整理为待办草稿\",\"cards\":[]}"}"# }
            var decoder = PlanProtocol.Stream()
            _ = try decoder.consume(event)
            guard let output = try decoder.consume(#"data: {"type":"response.completed"}"#) else { throw invalid }
            return output
        }
        #endif
        let id = generation
        let login = authorization
        let access = try await token()
        guard current(id), login == authorization else { throw CancellationError() }
        let list: [(String,String)]
        let subject = try load().subject
        if let cache = catalogCache, cache.subject == subject, cache.expires > Date(),
           cache.rows.contains(where:{ model.isEmpty || model == $0.0 }) {
            list = cache.rows
        } else {
            list = try await catalog(access)
        }
        try Task.checkCancellation()
        guard current(id), login == authorization, !changing, try load().access == access else { throw invalid }
        let r = try StudioProvider.responses(prompt,instructions:instructions,model:model,list:list,access:access,parts:parts)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 45
        let session = URLSession(configuration:config, delegate:HTTPSClient.shared, delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let (stream,response) = try await session.bytes(for:r)
        guard current(id), login == authorization, !changing, !Task.isCancelled else { throw CancellationError() }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw invalid }
        if status == 401 { try requireLogin(access:access) }
        if !parts.isEmpty, [400,413,415,422].contains(status) {
            let hint = status == 413 ? "附件或请求超过服务大小上限" : "服务拒绝请求，请核对当前模型、原件格式和大小"
            throw ChaoXiError.invalid("\(hint)（HTTP \(status)）。没有改发文字。")
        }
        if status == 400 || status == 404 {
            catalogCache = nil
            throw ChaoXiError.invalid("生成请求被拒绝（HTTP \(status)），请刷新目录并核对模型。")
        }
        _ = try HTTPResult(data:Data(), status:status).checked()
        var decoder = PlanProtocol.Stream()
        var last = Date.distantPast
        for try await line in stream.lines {
            try Task.checkCancellation()
            guard current(id), login == authorization, !changing else { throw CancellationError() }
            if let output = try decoder.consume(line) { return output }
            if Date().timeIntervalSince(last) >= 0.065, line.hasPrefix("data:") {
                last = Date()
                if let text = decoder.visibleText.nonempty { progress(text) }
            }
        }
        throw URLError(.networkConnectionLost)
    }
}

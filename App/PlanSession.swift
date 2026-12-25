import AuthenticationServices
import CryptoKit
import Security
import SwiftUI

private extension Data {
    var url64: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    init?(url64: String) {
        let s = url64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: s + String(repeating: "=", count: (4 - s.count % 4) % 4))
    }
}

@MainActor final class PlanSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = PlanSession()
    private let issuer = "https://auth.openai.com"
    private let api = "https://api.openai.com/v1"
    private var browser: ASWebAuthenticationSession?
    private var changing = false
    private var invalid: ChaoXiError { .invalid("请重新登录 ChatGPT，并允许使用套餐。") }
    private struct Ticket: Codable {
        var client, subject, access, refresh, label: String
        var expires: Date
    }
    private var clientID: String? {
        guard #available(iOS 17.4, *),
              let client = Bundle.main.infoDictionary?["SIWCClientID"] as? String,
              let redirect = Bundle.main.infoDictionary?["SIWCCallback"] as? String,
              PlanProtocol.registered(client:client,redirect:redirect) != nil else { return nil }
        return client
    }
    var configured: Bool { clientID != nil }
    private func load() throws -> Ticket {
        guard let client = clientID else {
            throw ChaoXiError.invalid("此构建或系统无法登录 ChatGPT。请在助手服务中选择本机整理。")
        }
        let bytes = Data(try Secret.planSession.read().utf8)
        guard let ticket = try? JSONDecoder().decode(Ticket.self, from: bytes), ticket.client == client else { throw invalid }
        return ticket
    }
    var hasSession: Bool {
        guard let ticket = try? load() else { return false }
        return !ticket.subject.isEmpty && !ticket.access.isEmpty
    }
    var status: String {
        guard let t = try? load() else { return "未登录" }
        if t.access.isEmpty { return t.label + " · 请重新登录" }
        return t.label + (t.expires <= Date() ? " · 需刷新" : " · 已授权")
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? UIWindow()
    }
    private func request(_ path: String, form: [String:String]? = nil, bearer: String? = nil) async throws -> [String:Any] {
        let url = try HTTPSClient.address(path)
        guard url.host == (bearer == nil ? "auth.openai.com" : "api.openai.com"), url.port == nil else { throw invalid }
        var r = URLRequest(url: url)
        if let form {
            r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(form.map { key, value in
                key + "=" + (value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
            }.joined(separator: "&").utf8)
        }
        if let bearer { r.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        let result = try await HTTPSClient.shared.perform(r)
        if result.status == 401, let bearer { try requireLogin(access:bearer) }
        if form?["grant_type"] == "refresh_token", [400,401].contains(result.status),
           let error = try? JSONSerialization.jsonObject(with:result.data) as? [String:Any],
           error["error"] as? String == "invalid_grant", let current = try? load(),
           current.refresh == form?["refresh_token"] {
            try requireLogin(access:current.access)
        }
        let data = try result.checked()
        if data.isEmpty { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String:Any] else { throw invalid }
        return object
    }
    private func verify(_ jwt: String, nonce: String, client: String, keys: String) async throws -> (String,String) {
        let parts = jwt.components(separatedBy: ".")
        guard parts.count == 3, let header = Data(url64: parts[0]), let payload = Data(url64: parts[1]),
              let signature = Data(url64: parts[2]),
              let fields = try JSONSerialization.jsonObject(with: header) as? [String:Any],
              fields["alg"] as? String == "RS256", let kid = fields["kid"] as? String,
              let jwks = try await request(keys)["keys"] as? [[String:Any]],
              let jwk = jwks.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }),
              let n = jwk["n"] as? String, let e = jwk["e"] as? String,
              let modulus = Data(url64: n), (256...1024).contains(modulus.count),
              let exponent = Data(url64: e), (1...8).contains(exponent.count) else { throw invalid }
        func der(_ tag: UInt8, _ bytes: Data) -> Data {
            let body = tag == 2 && (bytes.first ?? 0) >= 128 ? Data([0]) + bytes : bytes
            let count = body.count
            let length = count < 128 ? Data([UInt8(count)]) : count < 256
                ? Data([129, UInt8(count)]) : Data([130, UInt8(count / 256), UInt8(count % 256)])
            return Data([tag]) + length + body
        }
        let attrs = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeyClass as String: kSecAttrKeyClassPublic]
        guard let key = SecKeyCreateWithData(der(48, der(2, modulus) + der(2, exponent)) as CFData, attrs as CFDictionary, nil),
              SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                  Data((parts[0] + "." + parts[1]).utf8) as CFData, signature as CFData, nil),
              let claims = try JSONSerialization.jsonObject(with: payload) as? [String:Any],
              claims["iss"] as? String == issuer, claims["aud"] as? String == client,
              claims["nonce"] as? String == nonce,
              let exp = claims["exp"] as? Double, exp > Date().timeIntervalSince1970,
              let sub = claims["sub"] as? String, !sub.isEmpty else { throw invalid }
        return (sub, claims["email"] as? String ?? "ChatGPT")
    }
    private func discovery() async throws -> [String:Any] {
        let doc = try await request(issuer + "/.well-known/openid-configuration")
        guard doc["issuer"] as? String == issuer else { throw invalid }
        return doc
    }
    func login() async throws {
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
        if let old = try? load(), old.subject != subject { throw ChaoXiError.invalid("切换账号前请先退出。") }
        _ = try store(result, ticket: Ticket(client:client, subject:subject, access:"", refresh:"", label:label, expires:Date()))
    }
    private func store(_ response: [String:Any], ticket: Ticket) throws -> String {
        var next = ticket
        guard PlanProtocol.allowsInference(response["scope"] as? String,refreshing:!ticket.refresh.isEmpty),
              let access = response["access_token"] as? String, !access.isEmpty,
              let ttl = response["expires_in"] as? Double, ttl > 0 else { throw invalid }
        next.access = access
        next.refresh = response["refresh_token"] as? String ?? ticket.refresh
        guard !next.refresh.isEmpty else { throw invalid }
        next.expires = Date().addingTimeInterval(ttl)
        try Secret.planSession.save(String(decoding: try JSONEncoder().encode(next), as:UTF8.self))
        return access
    }
    private func requireLogin(access: String) throws -> Never {
        if var current = try? load(), current.access == access {
            current.access = ""
            current.expires = Date(timeIntervalSince1970:0)
            try Secret.planSession.save(String(decoding:try JSONEncoder().encode(current),as:UTF8.self))
        }
        throw invalid
    }
    func token(force: Bool = false) async throws -> String {
        guard !changing else { throw invalid }
        let t = try load()
        guard !t.access.isEmpty else { throw invalid }
        if !force && t.expires.timeIntervalSinceNow > 90 { return t.access }
        changing = true
        defer { changing = false }
        guard let endpoint = try await discovery()["token_endpoint"] as? String else { throw invalid }
        let result = try await request(endpoint, form:["grant_type":"refresh_token", "client_id":t.client,
            "refresh_token":t.refresh, "resource":api])
        return try store(result, ticket:t)
    }
    func logout(localOnly: Bool) async throws {
        guard !changing else { throw invalid }
        changing = true
        defer { changing = false }
        if !localOnly {
            let t = try load()
            guard let endpoint = try await discovery()["revocation_endpoint"] as? String else { throw invalid }
            _ = try await request(endpoint, form:["token":t.refresh, "token_type_hint":"refresh_token", "client_id":t.client])
        }
        try Secret.planSession.save("")
    }
    func models() async throws -> [(String,String)] {
        let access = try await token()
        return try StudioProvider.catalog(try await request(api + "/models", bearer:access))
    }
    func respond(_ prompt: String, model: String, instructions: String) async throws -> String {
        let access = try await token()
        let list = try StudioProvider.catalog(try await request(api + "/models",bearer:access))
        try Task.checkCancellation()
        guard !changing, try load().access == access else { throw invalid }
        let r = try StudioProvider.responses(prompt,instructions:instructions,model:model,list:list,access:access)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 120
        let session = URLSession(configuration:config, delegate:HTTPSClient.shared, delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let (stream,response) = try await session.bytes(for:r)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw invalid }
        if status == 401 { try requireLogin(access:access) }
        _ = try HTTPResult(data:Data(), status:status).checked()
        var decoder = PlanProtocol.Stream()
        for try await line in stream.lines {
            try Task.checkCancellation()
            if let output = try decoder.consume(line) { return output }
        }
        throw URLError(.networkConnectionLost)
    }
}

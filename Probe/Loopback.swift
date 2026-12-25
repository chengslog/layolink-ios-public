#if targetEnvironment(simulator)
import SwiftUI
import AuthenticationServices
import Network
import CryptoKit

// Synthetic, local-only HTTP fixture. No OAuth provider or real identity.
@main struct LoopbackLab: App {
    @StateObject private var lab = Trial()
    @Environment(\.scenePhase) var phase
    var body: some Scene {
        WindowGroup {
            VStack {
                Text(lab.result).accessibilityIdentifier("result")
                Text(lab.events.joined(separator:" ")).accessibilityIdentifier("events")
                Button("Start") { lab.start() }
                Button("Cancel") { lab.end("cancelled") }
            }.onChange(of:phase) { _,new in
                lab.events.append(new == .active ? "active" : new == .background ? "background" : "inactive")
            }
        }
    }
}

@MainActor final class Trial: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published var events = [String]()
    @Published var result = "fresh"
    let mode = ProcessInfo.processInfo.environment["LAB_MODE"] ?? "fast"
    let state = UUID().uuidString
    let nonce = UUID().uuidString
    let verifier = UUID().uuidString + UUID().uuidString
    let code = UUID().uuidString
    var listener: NWListener?
    var session: ASWebAuthenticationSession?
    var deadline = Date.distantPast
    var port = ""
    var redirect: String { "http://127.0.0.1:" + port + "/auth/callback" }
    var challenge: String {
        Data(SHA256.hash(data:Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? UIWindow()
    }
    func start() {
        guard result == "fresh" else { return }
        result = "pending"
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host:.ipv4(IPv4Address("127.0.0.1")!),port:.any)
        p.requiredInterfaceType = .loopback
        do {
            let server = try NWListener(using:p)
            self.listener = server
            server.stateUpdateHandler = { [weak self] status in
                Task { @MainActor in
                    guard let self, self.result == "pending" else { return }
                    switch status {
                    case .ready:
                        guard let bound = self.listener?.port else { self.end("no-port"); return }
                        self.port = String(bound.rawValue)
                        self.open()
                    case .failed: self.end("bind-failed")
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self] c in
                Task { @MainActor in self?.accept(c) }
            }
            server.start(queue:.main)
        } catch { end("listen-failed") }
    }
    func open() {
        events.append("listening")
        let limit = mode == "timeout" ? 5.0 : (mode == "session-timeout" ? 15.0 : 75.0)
        deadline = Date().addingTimeInterval(limit)
        DispatchQueue.main.asyncAfter(deadline:.now()+limit) { self.end("expired") }
        let url = URL(string:"http://127.0.0.1:" + port + "/fixture/" + nonce + "/" + challenge)!
        if mode.hasPrefix("session") {
            let browser = ASWebAuthenticationSession(url:url,callbackURLScheme:nil) { [weak self] _,_ in
                Task { @MainActor in self?.end("browser-closed") }
            }
            session = browser
            browser.presentationContextProvider = self
            browser.prefersEphemeralWebBrowserSession = true
            if !browser.start() { end("session-refused") }
        } else {
            UIApplication.shared.open(url,options:[:]) { ok in
                if !ok { self.end("launch-refused") }
            }
        }
    }
    func accept(_ c: NWConnection) {
        guard case .hostPort(.ipv4(let remote),_) = c.endpoint, remote == IPv4Address("127.0.0.1"),
              result == "pending" else { c.cancel(); return }
        c.start(queue:.main)
        receive(c,Data())
    }
    func receive(_ c: NWConnection,_ prior: Data) {
        c.receive(minimumIncompleteLength:1,maximumLength:8192) { data,_,_,_ in
            Task { @MainActor in
                guard let data, !data.isEmpty, prior.count+data.count <= 8192, self.result == "pending"
                else { c.cancel(); return }
                let all = prior+data
                guard let block = String(data:all,encoding:.utf8),
                      let boundary = block.range(of:"\r\n\r\n") else { self.receive(c,all); return }
                self.handle(c,String(block[..<boundary.lowerBound]))
            }
        }
    }
    func handle(_ c:NWConnection,_ header:String) {
        let lines = header.components(separatedBy:"\r\n")
        let request = lines[0].split(separator:" ")
        let hosts = lines.filter { $0.lowercased().hasPrefix("host:") }
        guard request.count == 3, request[0] == "GET", hosts.count == 1,
              hosts[0].lowercased() == "host: 127.0.0.1:" + port else { c.cancel(); return }
        let path = String(request[1])
        let callback = redirect + "?state=" + state + "&code=" + code
        if path == "/fixture/" + nonce + "/" + challenge {
            events.append("browser-get")
            if mode.hasSuffix("timeout") || mode.hasSuffix("cancel") {
                reply(c,"200 OK","Synthetic wait")
                if mode == "session-cancel" {
                    DispatchQueue.main.asyncAfter(deadline:.now()+1) { self.end("cancelled") }
                }
            } else if mode == "delayed" || mode == "session-delay" {
                reply(c,"200 OK","<meta http-equiv='refresh' content='12;url=" + callback.replacingOccurrences(of:"&",with:"&amp;") + "'>Synthetic delay")
            } else {
                let target = mode == "bad-state" ? callback + "&state=wrong" : callback
                reply(c,"302 Found","",location:target)
            }
        } else if path.hasPrefix("/auth/callback?") {
            guard Date() < deadline else { c.cancel(); end("expired"); return }
            guard let url = URL(string:"http://127.0.0.1:" + port + path),
                  let value = try? PlanProtocol.code(url,redirect:redirect,state:state), value == code
            else { reply(c,"400 Bad Request","Rejected"); end("rejected"); return }
            events.append("callback")
            reply(c,"200 OK","Synthetic callback received. Return to the lab.")
            end("received")
        } else { reply(c,"404 Not Found","") }
    }
    func reply(_ c:NWConnection,_ status:String,_ body:String,location:String?=nil) {
        let header = location.map { "Location: " + $0 + "\r\n" } ?? ""
        let message = "HTTP/1.1 " + status + "\r\n" + header + "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Type: text/html\r\nConnection: close\r\nContent-Length: \(body.utf8.count)\r\n\r\n" + body
        c.send(content:Data(message.utf8),completion:.contentProcessed { _ in c.cancel() })
    }
    func end(_ status:String) {
        guard result == "pending" else { return }
        result = status
        listener?.cancel()
        listener = nil
        events.append("closed")
        session?.cancel()
        session = nil
    }
}
#else
#error("Simulator only")
#endif

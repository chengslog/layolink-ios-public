import AuthenticationServices
import Network
import CryptoKit
import UIKit

/// The system authentication sheet remains open while loopback receives the authorization response.
/// Nothing binds an external interface. This listener never handles hosted or native-client callbacks.
@MainActor final class LocalBrowser {
    private let attempt: LocalAuthorization
    private var server: NWListener?
    private var browser: ASWebAuthenticationSession?
    private var timer: Task<Void,Never>?
    private var clients: [ObjectIdentifier:NWConnection] = [:]
    private var pending: CheckedContinuation<LocalAuthorization.Exchange,Error>?
    init(_ attempt: LocalAuthorization) { self.attempt=attempt }

    func run(_ anchor: ASWebAuthenticationPresentationContextProviding) async throws -> LocalAuthorization.Exchange {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.pending=continuation
                do {
                    let parameters = NWParameters.tcp
                    parameters.requiredInterfaceType = .loopback
                    parameters.requiredLocalEndpoint = .hostPort(host:.ipv4(IPv4Address("127.0.0.1")!),port:.any)
                    let server=try NWListener(using:parameters)
                    self.server=server
                    server.stateUpdateHandler = { [weak self] status in
                        Task { @MainActor in
                            guard let self, self.pending != nil else { return }
                            switch status {
                            case .ready:
                                guard self.browser == nil, let port=self.server?.port?.rawValue else { return }
                                self.present(port,anchor)
                            case .failed: self.finish(.failure(URLError(.cannotConnectToHost)))
                            default: break
                            }
                        }
                    }
                    server.newConnectionHandler = { [weak self] client in
                        Task { @MainActor in
                            guard let self, self.pending != nil, self.clients.count < 8,
                                  case .hostPort(.ipv4(let remote),_) = client.endpoint,
                                  remote == IPv4Address("127.0.0.1") else { client.cancel(); return }
                            self.clients[ObjectIdentifier(client)] = client
                            client.start(queue:.main)
                            self.read(client,Data())
                            DispatchQueue.main.asyncAfter(deadline:.now()+5) { [weak self] in self?.close(client) }
                        }
                    }
                    server.start(queue:.main)
                    self.timer=Task { [weak self] in
                        do { try await Task.sleep(nanoseconds:300_000_000_000) } catch { return }
                        self?.finish(.failure(URLError(.timedOut)))
                    }
                } catch { self.finish(.failure(error)) }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }
    private func present(_ port: UInt16,_ anchor: ASWebAuthenticationPresentationContextProviding) {
        do {
            let digest=Data(SHA256.hash(data:Data(attempt.verifier.utf8))).base64EncodedString()
                .replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
            let authorize=try attempt.authorize(port:port,challenge:digest)
            #if targetEnvironment(simulator)
            guard authorize.host == "auth.openai.com",
                  let url=URL(string:"http://127.0.0.1:\(port)/fixture/"+attempt.nonce) else { throw URLError(.badURL) }
            #else
            let url=authorize
            #endif
            let session=ASWebAuthenticationSession(url:url,callbackURLScheme:nil) { [weak self] _,_ in
                Task { @MainActor in self?.finish(.failure(URLError(.cancelled))) }
            }
            browser=session
            session.presentationContextProvider=anchor
            session.prefersEphemeralWebBrowserSession=true
            if !session.start() { finish(.failure(URLError(.cannotConnectToHost))) }
        } catch { finish(.failure(error)) }
    }
    private func close(_ c:NWConnection) {
        clients.removeValue(forKey:ObjectIdentifier(c))?.cancel()
    }
    private func read(_ c:NWConnection,_ previous:Data) {
        c.receive(minimumIncompleteLength:1,maximumLength:16384) { [weak self] data,_,_,_ in
            Task { @MainActor in
                guard let self, self.pending != nil, let port=self.server?.port?.rawValue,
                      self.clients[ObjectIdentifier(c)] != nil,
                      let data, !data.isEmpty, previous.count + data.count <= 16384 else { c.cancel(); return }
                let all=previous+data
                guard let end=all.range(of:Data("\r\n\r\n".utf8)) else { self.read(c,all);return }
                guard let header=String(data:all[..<end.lowerBound],encoding:.utf8) else { self.close(c);return }
                #if targetEnvironment(simulator)
                if header.hasPrefix("GET /fixture/"+self.attempt.nonce+" HTTP/1.1\r\n"),
                   header.lowercased().contains("\r\nhost: 127.0.0.1:\(port)") {
                    let target=self.attempt.redirect(port)+"?state="+self.attempt.state+"&code=fixture&client_id=synthetic_client"
                    let response="HTTP/1.1 302 Found\r\nLocation: "+target+"\r\nContent-Length: 0\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
                    c.send(content:Data(response.utf8),completion:.contentProcessed { _ in c.cancel() })
                    return
                }
                #endif
                guard let url=try? self.attempt.callback(header,port:port) else { self.close(c);return }
                let result=Result { try self.attempt.exchange(url,port:port) }
                self.clients.removeValue(forKey:ObjectIdentifier(c))
                let response="HTTP/1.1 200 OK\r\nContent-Length: 0\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
                c.send(content:Data(response.utf8),completion:.contentProcessed { _ in c.cancel() })
                self.finish(result)
            }
        }
    }
    private func finish(_ result:Result<LocalAuthorization.Exchange,Error>) {
        guard let continuation=pending else { return }
        pending=nil
        timer?.cancel()
        server?.cancel()
        for c in clients.values { c.cancel() }
        clients.removeAll()
        browser?.cancel()
        browser=nil
        server=nil
        continuation.resume(with:result)
    }
}

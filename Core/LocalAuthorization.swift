import Foundation

/// Open-source local runtime only. No website credentials or native redirect substitutions.
struct LocalAuthorization {
    static let first = "dynamic_agent_client"
    static let name = "叠应"
    static let resource = "https://api.openai.com/v1"
    static let endpoint = "https://auth.openai.com/api/accounts/authorize"
    static let tokenURL = "https://auth.openai.com/api/accounts/oauth/token"
    static let keys = "https://auth.openai.com/.well-known/jwks.json"
    let previous: String?
    let hostID: String
    let consent: Bool
    let state = UUID().uuidString
    let nonce = UUID().uuidString
    let verifier = UUID().uuidString + UUID().uuidString
    let expires: TimeInterval
    init(previous:String?, hostID:String, consent:Bool = false, now:TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.previous=previous
        self.hostID=hostID
        self.consent=consent
        expires=now+300
    }
    private let wallDeadline = Date().addingTimeInterval(300)
    var live: Bool { Date() < wallDeadline && ProcessInfo.processInfo.systemUptime < expires }
    static func validID(_ id: String) -> Bool {
        id != first && id.range(of:"^[A-Za-z0-9_-]{4,255}$",options:.regularExpression) != nil
    }
    func redirect(_ port: UInt16) -> String { "http://127.0.0.1:\(port)/auth/callback" }
    func authorize(port:UInt16, challenge:String) throws -> URL {
        guard port != 0, live, hostID.hasPrefix("urn:uuid:"), UUID(uuidString:String(hostID.dropFirst(9))) != nil,
              previous.map(Self.validID) ?? true, challenge.range(of:"^[A-Za-z0-9_-]{43}$",options:.regularExpression) != nil,
              var url = URLComponents(string:Self.endpoint) else { throw URLError(.badURL) }
        var fields = ["client_id":previous ?? Self.first,"ext_agent_host_id":hostID,"response_type":"code",
                      "redirect_uri":redirect(port),"scope":PlanProtocol.scope,"resource":Self.resource,
                      "state":state,"nonce":nonce,"code_challenge_method":"S256","code_challenge":challenge]
        if previous == nil { fields["agent_name_hint"] = Self.name }
        if previous != nil && consent { fields["prompt"]="consent" }
        url.queryItems = fields.map { URLQueryItem(name:$0.key,value:$0.value) }
        guard let result = url.url else { throw URLError(.badURL) }
        return result
    }
    struct Exchange {
        let client: String
        let form: [String:String]
    }
    func exchange(_ url:URL, port:UInt16) throws -> Exchange {
        guard live, port != 0 else { throw URLError(.timedOut) }
        let code = try PlanProtocol.code(url,redirect:redirect(port),state:state)
        let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems
        let supplied = query?.first(where:{ $0.name=="client_id" })
        guard supplied == nil || supplied?.value != nil,
              let client = supplied?.value ?? previous, Self.validID(client),
              previous == nil || client == previous else {
            throw ChaoXiError.invalid("未收到本次登记的有效客户端编号，请重新登录。")
        }
        return Exchange(client:client,form:["grant_type":"authorization_code","client_id":client,"code":code,
            "redirect_uri":redirect(port),"code_verifier":verifier,"resource":Self.resource])
    }
    func callback(_ header:String, port:UInt16) throws -> URL {
        let lines = header.components(separatedBy:"\r\n")
        let first = lines[0].split(separator:" ")
        let hosts = lines.filter { $0.lowercased().hasPrefix("host:") }
        guard first.count==3, first[0]=="GET", first[2]=="HTTP/1.1", first[1].hasPrefix("/auth/callback?"),
              hosts.count==1, hosts[0].dropFirst(5).trimmingCharacters(in: .whitespaces).lowercased()=="127.0.0.1:\(port)",
              let url=URL(string:"http://127.0.0.1:\(port)"+String(first[1])),
              let parts=URLComponents(url:url,resolvingAgainstBaseURL:false), url.fragment == nil,
              let fields=parts.queryItems, Set(fields.map(\.name)).count==fields.count,
              fields.first(where:{$0.name=="state"})?.value==state else { throw URLError(.badServerResponse) }
        return url
    }
}

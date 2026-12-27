import Foundation

/// Native public client only. The OSS dynamic client has an incompatible callback.
enum PlanProtocol {
    static let scope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    static func registered(client: String, redirect: String) -> URL? {
        guard client.nonempty != nil, client != "dynamic_agent_client", !client.contains("$"),
              let url = try? HTTPSClient.address(redirect), url.host?.contains(".") == true,
              url.host != "127.0.0.1", !url.path.isEmpty, url.port == nil else { return nil }
        return url
    }
    static func code(_ received: URL, redirect: String, state: String) throws -> String {
        guard !state.isEmpty, var parts = URLComponents(url:received,resolvingAgainstBaseURL:false),
              let items = parts.queryItems, Set(items.map(\.name)).count == items.count,
              !items.contains(where:{ $0.name == "error" }),
              items.first(where:{ $0.name == "state" })?.value == state,
              let code = items.first(where:{ $0.name == "code" })?.value?.nonempty else {
            throw ChaoXiError.invalid("授权未完成或请求已失效。")
        }
        parts.query = nil
        guard parts.string == redirect else { throw ChaoXiError.invalid("登录回调不匹配。") }
        return code
    }
    static func allowsInference(_ scope: String?, refreshing: Bool) -> Bool {
        guard let scope else { return refreshing }
        let fields = Set(scope.split(separator:" "))
        return fields.contains("resource.invoke") && fields.contains("chatgpt.tokens.use.direct")
    }
    struct Stream {
        private var output = ""
        private var finishedText = ""
        private var size = 0
        // Publish only a leading reply string, never the cards or an incomplete escape.
        var visibleText: String { Self.visible(finishedText.isEmpty ? output : finishedText) }
        static func visible(_ raw:String) -> String {
            let text = String(raw.prefix(12000)).trimmed
            guard !text.isEmpty, !text.hasPrefix("\u{60}"), !text.hasPrefix("[") else { return "" }
            if !text.contains("{") { return text }
            guard let start = text.range(of:#"^\{\s*"reply"\s*:\s*""#,options:.regularExpression) else { return "" }
            var quoted = "\"", escape = false
            for c in text[start.upperBound...] {
                if !escape && c == "\"" { break }
                quoted.append(c)
                escape = c == "\\" && !escape
            }
            // A delta may end inside a Unicode escape, including a surrogate pair.
            for _ in 0...12 where !quoted.isEmpty {
                if let decoded = try? JSONDecoder().decode(String.self,from:Data((quoted + "\"").utf8)) {
                    return decoded.contains("{") || decoded.hasPrefix("[") ? "" : decoded
                }
                quoted.removeLast()
            }
            return ""
        }
        mutating func consume(_ line: String) throws -> String? {
            size += line.utf8.count
            guard size <= 4_000_000 else { throw ChaoXiError.invalid("模型回复过长。") }
            guard line.hasPrefix("data:") else { return nil }
            let payload = String(line.dropFirst(5)).trimmed
            if payload == "[DONE]" { throw ChaoXiError.invalid("未收到完整回复，请重试。") }
            guard let event = try? JSONSerialization.jsonObject(with:Data(payload.utf8)) as? [String:Any] else {
                throw ChaoXiError.invalid("回复事件格式不正确。")
            }
            switch event["type"] as? String {
            case "response.output_text.delta": output += event["delta"] as? String ?? ""
            case "response.output_text.done": finishedText += event["text"] as? String ?? ""
            case "response.completed":
                let response = event["response"] as? [String:Any]
                if let status = response?["status"] as? String, status != "completed" {
                    throw ChaoXiError.invalid("本轮回复中断，请重试。")
                }
                let items = response?["output"] as? [[String:Any]] ?? []
                let text = items.filter { $0["type"] as? String == "message" }
                    .flatMap { $0["content"] as? [[String:Any]] ?? [] }
                    .filter { $0["type"] as? String == "output_text" }
                    .compactMap { $0["text"] as? String }.joined()
                guard let complete = text.nonempty ?? finishedText.nonempty ?? output.nonempty else {
                    throw ChaoXiError.invalid("未收到文字回复。")
                }
                return complete
            case "response.failed","response.incomplete","error": throw ChaoXiError.invalid("本轮回复中断，请重试。")
            default: break
            }
            return nil
        }
    }
}

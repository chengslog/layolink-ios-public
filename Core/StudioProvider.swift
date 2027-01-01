import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum StudioProvider {
    static func catalog(_ object: [String:Any]) throws -> [(String,String)] {
        guard let rows = object["models"] as? [[String:Any]] else { throw ChaoXiError.invalid("无法读取套餐模型列表。") }
        var seen = Set<String>()
        let result: [(String,String)] = rows.compactMap { row in
            guard row["visibility"] as? String == "list", let id = (row["slug"] as? String)?.nonempty,
                  seen.insert(id).inserted else { return nil }
            return (id,(row["display_name"] as? String)?.nonempty ?? id)
        }
        guard !result.isEmpty else { throw ChaoXiError.invalid("当前账号没有可用模型，请检查套餐授权。") }
        return result
    }
    static func responses(_ prompt: String, instructions: String, model: String, list: [(String,String)], access: String, parts: [StudioAttachment] = []) throws -> URLRequest {
        guard let id = list.first(where:{ model.isEmpty || model == $0.0 })?.0, access.nonempty != nil else {
            throw ChaoXiError.invalid("请核对授权并重新选择套餐模型。")
        }
        var request = URLRequest(url:try HTTPSClient.address("https://api.openai.com/v1/responses"),timeoutInterval:30)
        request.httpMethod = "POST"
        request.setValue("Bearer " + access,forHTTPHeaderField:"Authorization")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("text/event-stream",forHTTPHeaderField:"Accept")
        try StudioMaterialPlan(items: parts).validate(.plan)
        var content: Any = prompt
        if !parts.isEmpty {
            content = [["type":"input_text","text":prompt]] + (try parts.map { try $0.content() })
        }
        request.httpBody = try JSONSerialization.data(withJSONObject:["model":id,"stream":true,"store":false,
            "instructions":instructions,"input":[["role":"user","content":content]]] as [String:Any])
        return request
    }
    static func compatibleURL(_ endpoint: String) throws -> URL {
        var url = try HTTPSClient.address(endpoint)
        let host = url.host?.lowercased().trimmingCharacters(in:CharacterSet(charactersIn:".")) ?? ""
        guard !host.isEmpty, host != "openai.com", !host.hasSuffix(".openai.com"),
              host != "chatgpt.com", !host.hasSuffix(".chatgpt.com") else {
            throw ChaoXiError.invalid("OpenAI 请使用 ChatGPT 套餐授权或自行管理的安全接口。")
        }
        if !url.path.hasSuffix("/chat/completions") {
            if url.path.isEmpty || url.path == "/" { url.appendPathComponent("v1") }
            url.appendPathComponent("chat/completions")
        }
        return url
    }
    static func modelProbe(endpoint: String, key: String) throws -> URLRequest {
        let base = try compatibleURL(endpoint).deletingLastPathComponent().deletingLastPathComponent()
        var request = URLRequest(url:base.appendingPathComponent("models"))
        request.httpMethod = "GET"
        if let token = key.nonempty { request.setValue("Bearer " + token,forHTTPHeaderField:"Authorization") }
        return request
    }
    static func modelNames(_ result: HTTPResult) throws -> [String] {
        let root = try JSONSerialization.jsonObject(with:result.checked()) as? [String:Any]
        let names = (root?["data"] as? [[String:Any]])?.compactMap { ($0["id"] as? String)?.nonempty } ?? []
        guard !names.isEmpty else { throw ChaoXiError.invalid("服务未返回可用的模型目录。") }
        return names
    }
    static func compatible(_ prompt: String, preferences: Preferences, key: String) throws -> URLRequest {
        var request = URLRequest(url:try compatibleURL(preferences.endpoint))
        request.httpMethod = "POST"
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        if let token = key.nonempty { request.setValue("Bearer " + token,forHTTPHeaderField:"Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject:[
            "model":try preferences.chatModel.required("模型"),"stream":true,
            "messages":[["role":"system","content":AssistantCard.legacyInstructions],["role":"user","content":prompt]]
        ] as [String:Any])
        return request
    }
    struct ChatStream {
        private(set) var text = ""
        private var size = 0
        private var stopped = false
        mutating func consume(_ line:String) throws -> String? {
            size += line.utf8.count
            guard size <= 2_000_000 else { throw ChaoXiError.invalid("模型回复过长。") }
            guard line.hasPrefix("data:") else { return nil }
            let payload = String(line.dropFirst(5)).trimmed
            if payload == "[DONE]" {
                guard stopped, let value = text.nonempty else { throw URLError(.networkConnectionLost) }
                return value
            }
            guard let object = try JSONSerialization.jsonObject(with:Data(payload.utf8)) as? [String:Any],
                  let choices = object["choices"] as? [[String:Any]] else { throw URLError(.cannotParseResponse) }
            guard let row = choices.first(where:{ ($0["index"] as? Int ?? 0) == 0 }) else { return nil }
            guard !stopped else { throw URLError(.cannotParseResponse) }
            if let delta = row["delta"] as? [String:Any], let content = delta["content"] as? String { text += content }
            if let finish = row["finish_reason"] as? String {
                guard finish == "stop" else { throw ChaoXiError.invalid("回复中断，请重试。") }
                stopped = true
            }
            return nil
        }
    }
    static func reply(_ response: HTTPResult) throws -> String {
        let root = try JSONSerialization.jsonObject(with:response.checked()) as? [String:Any]
        guard let choices = root?["choices"] as? [[String:Any]], let choice = choices.first,
              choice["finish_reason"] as? String == "stop",
              let message = choice["message"] as? [String:Any], let content = message["content"] as? String,
              !content.isEmpty else { throw ChaoXiError.invalid("回复不完整，已保留原草稿。") }
        return content
    }
}

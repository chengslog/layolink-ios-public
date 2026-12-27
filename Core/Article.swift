import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Text only. This importer does not execute page scripts, load images, follow redirects,
/// use cookies, sign in to a website or forward sync or assistant credentials.
struct ClippedArticle: Equatable {
    var host: String
    var title: String?
    var content: String

    static func read(_ target: String) async throws -> Self {
        let url = try HTTPSClient.address(target, allowQuery: true)
        var request = URLRequest(url: url)
        request.setValue("text/html, text/plain", forHTTPHeaderField: "Accept")
        #if DEBUG && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-TestStorage"), args.contains("-ChaoXiScreens"), args.contains("-DailyFixture"), url.host == "example.org" {
            return try extract(Data("<main>Daily sample</main>".utf8),host:"example.org")
        }
        #endif
        let response = try await HTTPSClient.shared.perform(request, limit: 2_400_000)
        return try extract(response.checked(), host: url.host ?? "")
    }
    static func extract(_ bytes: Data, host: String) throws -> Self {
        guard bytes.count <= 2_400_000, !bytes.contains(0), let original = String(data: bytes, encoding: .utf8)
        else {
            throw ChaoXiError.invalid("网页不是可读取的 UTF-8 正文。可以直接粘贴文本。")
        }
        func first(_ tag: String, in source: String) -> String? {
            let startPattern = "(?i)<" + tag + "(?:\\s[^<>]*)?>"
            guard let start = source.range(of: startPattern, options: .regularExpression),
                let end = source.range(
                    of: "</" + tag + ">", options: .caseInsensitive, range: start.upperBound..<source.endIndex)
            else { return nil }
            return String(source[start.upperBound..<end.lowerBound])
        }
        func text(_ markup: String) -> String {
            var string = markup.replacingOccurrences(
                of: #"(?i)<(?:br|/p|/div|/h[1-6]|/li|/tr|/blockquote)\b[^>]*>"#, with: "\n",
                options: .regularExpression)
            string = string.replacingOccurrences(of: #"<[/!a-zA-Z][^<>]*>"#, with: " ", options: .regularExpression)
            for (key, value) in [
                ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
                ("&amp;", "&"),
            ] {
                string = string.replacingOccurrences(of: key, with: value)
            }
            return string.replacingOccurrences(of: "[ \t]+", with: " ", options: .regularExpression)
                .components(separatedBy: .newlines).compactMap { $0.nonempty }.joined(separator: "\n\n")
        }
        var source = original
        for tag in ["script", "style", "noscript", "nav", "aside", "form", "footer", "svg", "iframe", "template"] {
            source = source.replacingOccurrences(
                of: "(?is)<" + tag + "\\b[^>]*>.*?</" + tag + "\\s*>", with: " ", options: .regularExpression)
        }
        let title = first("h1", in: source) ?? first("title", in: source)
        let body = first("article", in: source) ?? first("main", in: source) ?? first("body", in: source) ?? source
        let clipped = text(body)
        guard !clipped.isEmpty, clipped.count <= 300_000 else {
            throw ChaoXiError.invalid("未取得可用的文章正文，请粘贴文本或从文件导入。")
        }
        return Self(
            host: host, title: title.map { text($0) }?.nonempty.map { String($0.prefix(200)) }, content: clipped)
    }
}

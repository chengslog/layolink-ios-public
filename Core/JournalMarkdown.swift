import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The editor always receives Record.body. These blocks exist only in the reader.
enum JournalBlock: Equatable {
    case paragraph(String)
    case heading(String)
    case table([[String]], [Bool])
    case picture(String, String)
    case code(String)

    static func excerpt(_ source: String) -> String {
        let snippets = parse(String(source.prefix(4096))).compactMap { block -> String? in
            switch block {
            case .picture: return nil
            case .table(let rows, _): return rows.first?.joined(separator: " · ")
            case .paragraph(let text), .heading(let text), .code(let text): return text
            }
        }
        return snippets.joined(separator: " ").replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "").nonempty ?? "配图"
    }

    static func webURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              ["https", "http"].contains(scheme), url.host?.isEmpty == false,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    private static func cells(_ line: String) -> [String] {
        var value = line.trimmed
        guard value.contains("|") else { return [] }
        if value.first == "|" { value.removeFirst() }
        if value.last == "|" && !value.hasSuffix("\\|") { value.removeLast() }
        var columns = [String](), cell = ""
        for c in value {
            if c == "|" {
                if cell.last == "\\" { cell.removeLast(); cell.append(c) }
                else { columns.append(cell.trimmed); cell = "" }
            } else { cell.append(c) }
        }
        return columns + [cell.trimmed]
    }

    private static let imagePattern = try! NSRegularExpression(pattern: #"!\[([^\]\n]{0,512})\]\(([^)\n]{1,2048})\)"#)
    static func parse(_ body: String) -> [Self] {
        let lines = body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks = [Self](), paragraph = [String]()
        func flush() {
            let text = paragraph.joined(separator: "\n")
            paragraph.removeAll(keepingCapacity: true)
            if !text.isEmpty { blocks.append(.paragraph(text)) }
        }
        var i = 0
        while i < lines.count {
            let line = lines[i].trimmed
            i += 1
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("~~~") || line.hasPrefix("```") {
                flush()
                let fence = String(line.prefix(3))
                var code = [String]()
                while i < lines.count && !lines[i].trimmed.hasPrefix(fence) {
                    code.append(lines[i])
                    i += 1
                }
                i += 1
                blocks.append(.code(code.joined(separator: "\n")))
                continue
            }
            if line.contains("|"), i < lines.count, lines[i].contains("-") {
                let columns = cells(line), rule = cells(lines[i])
                if !columns.isEmpty, rule.count == columns.count,
                   rule.allSatisfy({ $0.range(of: "^:?-{3,}:?$", options: .regularExpression) != nil }) {
                    flush()
                    i += 1
                    var rows = [columns]
                    while i < lines.count {
                        let row = cells(lines[i])
                        guard row.count == columns.count else { break }
                        rows.append(row)
                        i += 1
                    }
                    blocks.append(.table(rows, rule.map { $0.hasSuffix(":") }))
                    continue
                }
            }
            let hashes = line.prefix(while: { $0 == "#" })
            if (1...6).contains(hashes.count), line.dropFirst(hashes.count).first == " " {
                flush()
                blocks.append(.heading(String(line.dropFirst(hashes.count + 1))))
                continue
            }
            var cursor = line.startIndex
            if line.contains("![") {
                for match in imagePattern.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    guard let span = Range(match.range, in: line), let alt = Range(match.range(at: 1), in: line),
                          let path = Range(match.range(at: 2), in: line) else { continue }
                    let prefix = line[cursor..<span.lowerBound]
                    guard prefix.last != "\\", prefix.filter({ $0 == "`" }).count.isMultiple(of: 2) else { continue }
                    if cursor < span.lowerBound { paragraph.append(String(line[cursor..<span.lowerBound])) }
                    flush()
                    blocks.append(.picture(String(line[alt]), String(line[path])))
                    cursor = span.upperBound
                }
            }
            if cursor < line.endIndex { paragraph.append(String(line[cursor...])) }
        }
        flush()
        return blocks
    }
}

struct ArticleAsset: Hashable {
    let address: String
    let device: String
    let epoch: String
    let articleId: String
    let path: String
    static let limit = 8 * 1024 * 1024
    static func valid(_ path: String) -> Bool {
        path.hasPrefix("assets/") && path.utf16.count <= 2048
            && path.range(of: #"[\x00-\x20\x7f\\%?#&:<>"']"#, options: .regularExpression) == nil
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
            && ["jpg", "jpeg", "png", "webp", "gif"].contains((path as NSString).pathExtension.lowercased())
    }
    init?(link: LinkState?, articleId: String?, path: String) {
        guard let link, let articleId, !articleId.isEmpty, Self.valid(path) else { return nil }
        address = link.address
        device = link.device
        epoch = link.epoch
        self.articleId = articleId
        self.path = path
    }
    func request(token: String) throws -> URLRequest {
        let base = try LinkAPI.pairedBase(address, token: token)
        var request = URLRequest(url: base.appendingPathComponent("v1/article-asset"), timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try LinkAPI.json(["epoch": epoch, "articleId": articleId, "path": path])
        return request
    }

    enum Response: Equatable { case replace, invalidate, offline }
    static func response(_ status: Int) -> Response {
        if status == 200 { return .replace }
        if status == 408 || status == 429 || (500...599).contains(status) { return .offline }
        return .invalidate
    }
}

// Fetch first on each open. Only a transport outage may fall back to the
// protected local file. An explicit server denial or missing reference retires it.
struct ArticleImageFile {
    let url: URL
    func resolve<Image>(_ response: HTTPResult?, decode: (Data) -> Image?) -> Image? {
        switch response.map({ ArticleAsset.response($0.status) }) ?? .offline {
        case .offline:
            guard let bytes = try? Data(contentsOf: url), bytes.count <= ArticleAsset.limit else { return nil }
            return decode(bytes)
        case .invalidate:
            try? FileManager.default.removeItem(at: url)
            return nil
        case .replace:
            guard let bytes = response?.data, bytes.count <= ArticleAsset.limit, let image = decode(bytes) else {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            do {
                #if os(iOS)
                try bytes.write(to: url, options: [.atomic, .completeFileProtection])
                #else
                try bytes.write(to: url, options: .atomic)
                #endif
            } catch { try? FileManager.default.removeItem(at: url) }
            return image
        }
    }
}

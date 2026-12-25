import Foundation

struct SharedCapture: Codable, Identifiable {
    enum Kind: String,Codable { case text, link, photo, pdf }
    let id: UUID
    let kind: Kind
    let content: Data
    let created: Date
    init(kind: Kind, content: Data, created: Date = Date()) throws {
        id = UUID()
        self.kind = kind
        self.content = content
        self.created = created
        try validate()
    }
    enum Invalid: LocalizedError {
        case content, group
        var errorDescription: String? {
            switch self {
            case .content: return "只接收文字、HTTPS 链接、图片和 PDF。单份文件限 10 MB，文字限 12000 字。"
            case .group: return "分享容器不可用，请检查应用组签名。"
            }
        }
    }
    func validate() throws {
        guard !content.isEmpty, content.count <= 10_000_000 else { throw Invalid.content }
        if kind == .text || kind == .link {
            guard let text = String(data:content,encoding:.utf8), text.count <= 12000 else { throw Invalid.content }
            if kind == .link {
                guard let u = URL(string:text), u.scheme?.lowercased() == "https", u.host != nil,
                      u.user == nil, u.password == nil else { throw Invalid.content }
            }
        }
    }
}

struct ShareInbox {
    var directory: URL
    #if os(iOS)
    static func shared() throws -> ShareInbox {
        guard Bundle.main.infoDictionary?["SIWCLocalTest"] as? Bool != true else { throw SharedCapture.Invalid.group }
        if Bundle.main.bundleURL.pathExtension != "appex" {
            guard let plugins = Bundle.main.builtInPlugInsURL,
                  FileManager.default.fileExists(atPath:plugins.appendingPathComponent("StudioShare.appex").path)
            else { throw SharedCapture.Invalid.group }
        }
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:"group.com.chengslog.chaoxi.studio") else {
            throw SharedCapture.Invalid.group
        }
        return ShareInbox(directory:url.appendingPathComponent("AssistantShare",isDirectory:true))
    }
    #endif
    private func path(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".capture") }
    func put(_ item: SharedCapture) throws {
        try item.validate()
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        #if os(iOS)
        var dir = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        #endif
        guard !FileManager.default.fileExists(atPath:path(item.id).path) else { return }
        let data = try PropertyListEncoder().encode(item)
        #if os(iOS)
        try data.write(to:path(item.id),options:[.atomic,.completeFileProtection])
        #else
        try data.write(to:path(item.id),options:.atomic)
        #endif
    }
    func identifiers() throws -> [UUID] {
        if !FileManager.default.fileExists(atPath:directory.path) { return [] }
        let urls = try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.creationDateKey])
        return urls.filter { $0.pathExtension == "capture" }.sorted {
            let a = try? $0.resourceValues(forKeys:[.creationDateKey]).creationDate
            let b = try? $1.resourceValues(forKeys:[.creationDateKey]).creationDate
            return (a ?? .distantPast) < (b ?? .distantPast)
        }.compactMap { UUID(uuidString:$0.deletingPathExtension().lastPathComponent) }
    }
    func get(_ id: UUID) throws -> SharedCapture {
        let file = path(id)
        let info = try file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? .max) < 10_100_000 else {
            throw SharedCapture.Invalid.content
        }
        let row = try PropertyListDecoder().decode(SharedCapture.self,from:Data(contentsOf:file))
        guard row.id == id else { throw SharedCapture.Invalid.content }
        try row.validate()
        return row
    }
    func remove(_ id: UUID) throws {
        if FileManager.default.fileExists(atPath:path(id).path) { try FileManager.default.removeItem(at:path(id)) }
    }
}

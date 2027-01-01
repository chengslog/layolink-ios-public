import Foundation

/// Names and thumbnails are presentation only. Never substitute them for payload bytes.
struct StudioAttachment: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case photo, file, link, quotation }
    enum Phase: Codable, Equatable {
        case waiting, reading, extracting, ready, failed(String)
        var processing: Bool {
            switch self {
            case .waiting, .reading, .extracting: return true
            case .ready, .failed: return false
            }
        }
    }
    var id = UUID()
    var kind: Kind
    var name: String
    var source = ""
    var size: Int?
    var text = ""
    var originalCount = 0
    var image: Data?
    var thumbnail: Data?
    var file: Data?
    var mime: String?
    var phase: Phase = .waiting
    var attempt = UUID()

    // Stable identities for current v50 draft data and the optional page excerpt.
    static let legacyID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    static let selectionID = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!

    static func quote(_ text: String, name: String = "引用文本", source: String = "") -> Self {
        var item = Self(kind: .quotation, name: name, source: source)
        item.setText(text)
        return item
    }
    mutating func setText(_ value: String) {
        text = value
        originalCount = value.count
        phase = value.nonempty == nil ? .failed("没有可用的文字。") : .ready
    }
    var bytes: Data? { image ?? file }
    var legacyMissing: Bool {
        (kind == .photo || kind == .file) && bytes == nil && phase == .ready ||
        kind == .quotation && originalCount > text.count
    }
    var payloadType: String? {
        guard let data = bytes else { return nil }
        if data.starts(with: [0xff,0xd8,0xff]) { return "image/jpeg" }
        if data.starts(with: [137,80,78,71,13,10,26,10]) { return "image/png" }
        if data.starts(with: Data("RIFF".utf8)), data.dropFirst(8).starts(with: Data("WEBP".utf8)) { return "image/webp" }
        if image != nil || kind == .photo || mime?.hasPrefix("image/") == true { return nil }
        let ext = (name as NSString).pathExtension.lowercased()
        return Self.types[ext]
    }
    static let types = [
        "pdf":"application/pdf","txt":"text/plain","md":"text/markdown","json":"application/json",
        "html":"text/html","xml":"application/xml","csv":"text/csv","rtf":"application/rtf",
        "doc":"application/msword","docx":"application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "ppt":"application/vnd.ms-powerpoint","pptx":"application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "xls":"application/vnd.ms-excel","xlsx":"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "odt":"application/vnd.oasis.opendocument.text","py":"text/x-python","js":"text/javascript","css":"text/css"
    ]
    func issue(for service: StudioOptions.Provider) -> String? {
        if case .failed(let error) = phase { return error }
        if phase.processing { return "仍在准备" }
        if legacyMissing { return "旧稿缺少完整原件，请重新选择" }
        if service == .local { return "本机整理不支持附件" }
        switch kind {
        case .link:
            guard let url = URL(string:source), ["https","http"].contains(url.scheme?.lowercased() ?? ""),
                  url.host?.nonempty != nil, url.user == nil, url.password == nil else { return "需有效的网页地址" }
        case .quotation:
            if text.nonempty == nil { return "引用为空" }
        case .file, .photo:
            if service != .plan { return "此接口尚未验证原件输入，请切换到 ChatGPT" }
            guard let data = bytes, !data.isEmpty else { return "缺少原件，请重选" }
            if data.count > 10_000_000 { return "超过单件 10 MB" }
            if payloadType == nil { return "暂不支持此原件格式，请另选原件" }
        }
        return nil
    }
    func content() throws -> [String:String] {
        if let reason = issue(for:.plan) { throw ChaoXiError.invalid(name + " · " + reason) }
        switch kind {
        case .link: return ["type":"input_text","text":source]
        case .quotation: return ["type":"input_text","text":text]
        case .file, .photo:
            guard let data = bytes, let type = payloadType else { throw ChaoXiError.invalid("请重新选择原件。") }
            let url = "data:" + type + ";base64," + data.base64EncodedString()
            if type.hasPrefix("image/") { return ["type":"input_image","image_url":url,"detail":"high"] }
            return ["type":"input_file","filename":name,"file_data":url]
        }
    }
}

struct AttachmentRead: Equatable {
    let conversation: UUID
    let generation: UUID
    let profile: String?
    let id: UUID
    let attempt: UUID
}

/// Snapshot the complete ordered set for both review and transport. No content extraction.
struct StudioMaterialPlan: Equatable {
    struct Part: Identifiable, Equatable {
        let item: StudioAttachment
        var id: UUID { item.id }
    }
    let parts: [Part]
    init(items: [StudioAttachment]) { parts = items.map(Part.init) }
    var items: [StudioAttachment] { parts.map(\.item) }
    var canSubmit: Bool { parts.allSatisfy { $0.item.phase == .ready } }
    var text: String { items.compactMap { $0.kind == .quotation ? $0.text : $0.kind == .link ? $0.source : nil }.joined(separator:"\n") }
    func validate(_ provider: StudioOptions.Provider) throws {
        var issues = [String]()
        var total = 0
        for (index,item) in items.enumerated() {
            total += item.bytes?.count ?? item.text.utf8.count + item.source.utf8.count
            if let problem = item.issue(for:provider) {
                issues.append("\(index+1). \(item.name) · \(problem)")
            } else if total > 20_000_000 || index >= 20 {
                issues.append("\(index+1). \(item.name) · 超过每次 20 MB 或 20 件的限制")
            }
        }
        if !issues.isEmpty { throw ChaoXiError.invalid(issues.joined(separator:"\n") + "\n本轮未发送，已保留全部附件。") }
    }
}

protocol StudioAttachmentInput {
    func placeholder(_ ordinal: Int) -> StudioAttachment
    func extract(progress: @escaping @MainActor (Int) -> Void) async throws -> StudioAttachmentOutput
    static func restore(_ item: StudioAttachment) -> Self?
}

struct StudioAttachmentOutput {
    var text: String
    var title: String?
    var size: Int?
    var image: Data?
    var thumbnail: Data?
    var file: Data?
    var mime: String?
}

/// Provider handles and unfinished operations are never written to the archive.
/// A restored failed local file asks the user to select just that item again.
@MainActor final class StudioAttachmentReader<Source: StudioAttachmentInput> {
    private let timeout: Duration
    init(timeout: Duration = .seconds(30)) { self.timeout = timeout }
    private var sources: [UUID: Source] = [:]
    private var queue: [AttachmentRead] = []
    private var reads: [UUID: Task<StudioAttachmentOutput, Error>] = [:]
    private var timeouts: [UUID: Task<Void, Never>] = [:]
    private var running: [UUID: AttachmentRead] = [:]

    func add(_ sources: [Source], to app: AppStore, replacing id: UUID? = nil) {
        guard !sources.isEmpty else { return }
        let offset = app.studio.pendingAttachments.count
        let placeholders = sources.enumerated().map { $0.element.placeholder(offset + $0.offset + 1) }
        if let id {
            guard let token = app.retryAttachment(id, replacement: placeholders[0]) else { return }
            self.sources[id] = sources[0]
            queue.append(token)
        } else {
            let tokens = app.enqueueAttachments(placeholders)
            for (token, source) in zip(tokens, sources) {
                self.sources[token.id] = source
                queue.append(token)
            }
        }
        pump(app)
    }
    func retry(_ item: StudioAttachment, in app: AppStore) -> Bool {
        if sources[item.id] == nil { sources[item.id] = Source.restore(item) }
        guard sources[item.id] != nil, let token = app.retryAttachment(item.id) else { return false }
        queue.append(token)
        pump(app)
        return true
    }
    func cancel(_ id: UUID, in app: AppStore) {
        queue.removeAll { $0.id == id }
        finish(id)
        sources[id] = nil
        app.removeAttachment(id)
        pump(app)
    }
    func reset() {
        queue.removeAll()
        sources.removeAll()
        for id in Array(running.keys) { finish(id) }
    }
    private func finish(_ id: UUID) {
        running[id] = nil
        reads.removeValue(forKey: id)?.cancel()
        timeouts.removeValue(forKey: id)?.cancel()
    }
    private func pump(_ app: AppStore) {
        // Bound simultaneous image decodes. Removing a stalled item frees its slot.
        while reads.count < 2 && !queue.isEmpty {
            let token = queue.removeFirst()
            let id = token.id
            guard let source = sources[id], app.updateAttachment(token, { $0.phase = .reading }) else {
                sources[id] = nil
                continue
            }
            running[id] = token
            let progress: @MainActor (Int) -> Void = { [weak app] size in
                app?.updateAttachment(token) { $0.phase = .extracting; $0.size = size }
            }
            let work = Task.detached(priority: .userInitiated) {
                try await source.extract(progress: progress)
            }
            reads[id] = work
            timeouts[id] = Task { [weak self, weak app, timeout] in
                do { try await Task.sleep(for: timeout) } catch { return }
                guard let self, let app, self.running[id] == token else { return }
                self.finish(id)
                app.updateAttachment(token) { $0.phase = .failed("读取超时，请重试。") }
                self.pump(app)
            }
            Task { [weak self, weak app] in
                let result = await work.result
                guard let self, let app, self.running[id] == token else { return }
                self.finish(id)
                app.updateAttachment(token) { item in
                    switch result {
                    case .success(let output):
                        if let title = output.title?.nonempty { item.name = title }
                        item.size = output.size
                        item.image = output.image
                        item.thumbnail = output.thumbnail
                        item.file = output.file
                        item.mime = output.mime
                        if item.kind == .quotation { item.setText(output.text) }
                        else { item.phase = .ready }
                        if item.phase == .ready { self.sources[id] = nil }
                    case .failure(let error):
                        item.phase = .failed(error.localizedDescription)
                    }
                }
                self.pump(app)
            }
        }
    }
}

extension StudioDraft {
    // Legacy fields stay decodable and still serve the existing single-item
    // share/reader routes. Promote them once if a user adds another item.
    var allAttachments: [StudioAttachment] {
        if let attachments {
            return attachments.map { saved in
                var item = saved
                if item.legacyMissing { item.phase = .failed("旧稿缺少完整原件，请重选。") }
                return item
            }
        }
        guard material.nonempty != nil else { return [] }
        let kind: StudioAttachment.Kind = image != nil ? .photo : (source.isEmpty ? .quotation : .link)
        let label = kind == .photo ? "照片" : (URL(string: source)?.host ?? "引用文本")
        var item = StudioAttachment(id: StudioAttachment.legacyID, kind: kind, name: label,
                                    source: source, size: image?.count, image: image,
                                    attempt: StudioAttachment.legacyID)
        item.setText(material)
        if image == nil && source.isEmpty { item.phase = .failed("旧稿仅有文字，请重新选择原件。") }
        return [item]
    }
    var pendingAttachments: [StudioAttachment] { consumed == true ? [] : allAttachments }
    var hasMaterial: Bool { !(attachments?.isEmpty ?? true) || material.nonempty != nil }
    var attachmentSource: String { allAttachments.count == 1 ? allAttachments.first?.source ?? "" : "" }
    var singleEvidence: Data? {
        guard consumed != true, allAttachments.count == 1 else { return nil }
        return allAttachments.first?.image
    }
    func materialPlan(selection: String?) -> StudioMaterialPlan {
        var items = pendingAttachments
        if let text = selection?.nonempty {
            var page = StudioAttachment.quote(text, name: "引用正文")
            page.id = StudioAttachment.selectionID
            page.attempt = page.id
            items.append(page)
        }
        return StudioMaterialPlan(items: items)
    }
    mutating func setPending(_ items: [StudioAttachment]) {
        attachments = items.isEmpty ? nil : items
        material = ""
        image = nil
        source = ""
        materialReplyID = nil
        consumed = nil
    }
    mutating func suspendReads() {
        guard var items = attachments, items.contains(where: { $0.phase.processing }) else { return }
        for index in items.indices where items[index].phase.processing {
            items[index].attempt = UUID()
            items[index].phase = .failed("读取已暂停，请重试。")
        }
        attachments = items
    }
}

extension AppStore {
    private func readToken(for item: StudioAttachment) -> AttachmentRead {
        AttachmentRead(conversation: assistantID, generation: studioGeneration, profile: workspace.local.pairedID,
                       id: item.id, attempt: item.attempt)
    }
    // Reserve the positions together, before starting any provider callback.
    func enqueueAttachments(_ added: [StudioAttachment]) -> [AttachmentRead] {
        guard assistantOpen, !assistantBusy, !chatRequiresUnlock, spokenConversation == nil, !added.isEmpty else { return [] }
        let existing = studio.pendingAttachments
        let items = existing + added
        guard Set(items.map(\.id)).count == items.count else { return [] }
        studio.setPending(items)
        persistAttachments()
        return added.filter { $0.phase.processing }.map(readToken(for:))
    }
    func retryAttachment(_ id: UUID, replacement: StudioAttachment? = nil) -> AttachmentRead? {
        var items = studio.pendingAttachments
        guard assistantOpen, !assistantBusy, !chatRequiresUnlock, spokenConversation == nil,
              let i = items.firstIndex(where: { $0.id == id }),
              case .failed = items[i].phase else { return nil }
        if let replacement {
            items[i] = replacement
            items[i].id = id
        }
        items[i].attempt = UUID()
        items[i].phase = .waiting
        studio.setPending(items)
        persistAttachments()
        return readToken(for: items[i])
    }
    @discardableResult func updateAttachment(_ read: AttachmentRead, _ apply: (inout StudioAttachment) -> Void) -> Bool {
        guard assistantOpen, !chatRequiresUnlock, studio.consumed != true,
              var items = studio.attachments, let i = items.firstIndex(where: { $0.id == read.id }),
              items[i].phase.processing, read == readToken(for: items[i]) else { return false }
        apply(&items[i])
        studio.attachments = items
        if !items[i].phase.processing { persistAttachments() }
        return true
    }
    // PHPicker supplies the numbered order. Document providers only supply
    // their URL array, so allow the user to put a priority file first.
    @discardableResult func moveAttachment(_ id: UUID, by step: Int) -> Bool {
        var items = studio.pendingAttachments
        guard assistantOpen, !assistantBusy, !chatRequiresUnlock, spokenConversation == nil,
              step == -1 || step == 1, let i = items.firstIndex(where: { $0.id == id }),
              items.indices.contains(i + step) else { return false }
        items.swapAt(i, i + step)
        studio.setPending(items)
        persistAttachments()
        return true
    }
    @discardableResult func removeAttachment(_ id: UUID) -> UUID? {
        var items = studio.pendingAttachments
        guard assistantOpen, !assistantBusy, !chatRequiresUnlock, spokenConversation == nil,
              let i = items.firstIndex(where: { $0.id == id }) else { return nil }
        items.remove(at: i)
        studio.setPending(items)
        persistAttachments()
        return items.isEmpty ? nil : items[min(i, items.count - 1)].id
    }
    func persistAttachments() {
        guard prefs.keepChat else { return }
        if studio == StudioDraft() { discard("studio") }
        else { stash(studio, key: "studio") }
    }
}

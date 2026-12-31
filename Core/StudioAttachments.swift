import Foundation

/// Binary data stays on the device. Only the reviewed character slice can
/// become request material. The read attempt changes on every retry.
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
        let trimmed = value.trimmed
        text = StudioDraft.clippedMaterial(trimmed)
        originalCount = trimmed.count
        phase = text.isEmpty ? .failed("没有可用的文字。") : .ready
    }
    var extracted: Bool { phase == .ready && kind != .quotation }
}

struct AttachmentRead: Equatable {
    let conversation: UUID
    let generation: UUID
    let profile: String?
    let id: UUID
    let attempt: UUID
}

/// One ordered plan drives the item previews, the confirmation sheet and the
/// real payload. Budget Swift Characters (including delimiters), never bytes.
struct StudioMaterialPlan: Equatable {
    struct Part: Identifiable, Equatable {
        let item: StudioAttachment
        let sent: String
        var id: UUID { item.id }
        var clipped: Bool { item.phase == .ready && sent.count < max(item.originalCount, item.text.count) }
    }
    let parts: [Part]
    let text: String
    var clipped: Bool { parts.contains(where: \.clipped) }
    var nearLimit: Bool { clipped || text.count >= (StudioDraft.materialLimit * 9 / 10) }
    var canSubmit: Bool { parts.allSatisfy { $0.item.phase == .ready && !$0.item.text.isEmpty } }
    init(items: [StudioAttachment]) {
        var used = 0
        var result: [Part] = []
        for item in items {
            let separator = used == 0 ? 0 : 1
            let room = max(0, StudioDraft.materialLimit - used - separator)
            let slice = item.phase == .ready ? String(item.text.prefix(room)) : ""
            if !slice.isEmpty { used += separator + slice.count }
            result.append(Part(item: item, sent: slice))
        }
        parts = result
        text = result.map(\.sent).filter { !$0.isEmpty }.joined(separator: "\n")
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
                        item.setText(output.text)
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
        if let attachments { return attachments }
        guard material.nonempty != nil else { return [] }
        let kind: StudioAttachment.Kind = image != nil ? .photo : (source.isEmpty ? .quotation : .link)
        let label = kind == .photo ? "照片" : (URL(string: source)?.host ?? "引用文本")
        var item = StudioAttachment(id: StudioAttachment.legacyID, kind: kind, name: label,
                                    source: source, size: image?.count, image: image,
                                    attempt: StudioAttachment.legacyID)
        item.setText(material)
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
        let items = studio.pendingAttachments + added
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

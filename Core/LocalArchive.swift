import Foundation

// Each write replaces the protected on-device archive atomically.
struct LocalArchive {
    let file: URL

    static func appData() throws -> Self {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
        var name = "personal-v2.json"
        #if DEBUG && targetEnvironment(simulator)
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-ChaoXiScreens"), let index = args.firstIndex(of: "-TestStorage"),
                args.indices.contains(index + 1),
                let uid = UUID(uuidString: args[index + 1])
            {
                name = "ui-" + uid.uuidString + ".json"
            }
        #endif
        return Self(
            file: root.appendingPathComponent("ChaoXi", isDirectory: true)
                .appendingPathComponent(name))
    }

    private struct PrivatePart: Codable, Equatable {
        var images: [String:Data]?
        var chat: [AssistantMessage]?
        var conversations: AssistantArchive?
        var history: [String]?
        var drafts: [String:Data]?
    }
    private var parent: URL { file.deletingLastPathComponent() }
    var vault: URL { parent.appendingPathComponent(".Private-" + file.lastPathComponent,isDirectory:true) }
    func part(_ id: UUID) -> URL { vault.appendingPathComponent(id.uuidString + ".private") }

    private static func mark(_ url: URL, excluded: Bool) throws {
        #if os(iOS)
        var target = url
        if !excluded, try target.resourceValues(forKeys:[.isExcludedFromBackupKey]).isExcludedFromBackup == false { return }
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = excluded
        try target.setResourceValues(flags)
        guard try target.resourceValues(forKeys:[.isExcludedFromBackupKey]).isExcludedFromBackup == excluded else {
            throw ChaoXiError.invalid("无法确认设备备份标记。")
        }
        #endif
    }
    private static func write(_ bytes: Data, to target: URL) throws {
        #if os(iOS)
        try bytes.write(to:target,options:[.atomic,.completeFileProtection])
        #else
        try bytes.write(to:target,options:.atomic)
        #endif
    }
    // A protected short-lived copy spans only the first legacy pointer replacement.
    // Never overwrite a readable, newer generation with an earlier archive.
    var rollbackFile: URL { vault.appendingPathComponent("upgrade.rollback") }
    private func recoverLegacy() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath:rollbackFile.path) else { return }
        if let current = try? readJoined(), !current.missing {
            try fm.removeItem(at:rollbackFile)
            return
        }
        let source = try Data(contentsOf:rollbackFile)
        let prior = try JSONDecoder().decode(LocalEdits.self,from:source)
        guard prior.privateGeneration == nil else { throw CocoaError(.fileReadCorruptFile) }
        try Self.write(source,to:file)
        try verify(prior)
        try fm.removeItem(at:rollbackFile)
    }
    private func readJoined() throws -> (state:LocalEdits, missing:Bool) {
        var state = try JSONDecoder().decode(LocalEdits.self,from:Data(contentsOf:file))
        guard let key = state.privateGeneration else { return (state,false) }
        state.privateGeneration = nil
        let data: Data
        do { data = try Data(contentsOf:part(key)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // A device restore lacks the excluded generation. Keep exactly the pending
            // bytes, but never replay them automatically under a new installation.
            state.link?.enabled = false
            state.link?.restored = true
            state.optionsValue.disconnectServices()
            return (state,true)
        }
        let payload = try JSONDecoder().decode(PrivatePart.self,from:data)
        state.receipts = payload.images
        state.assistant = payload.chat
        state.conversations = payload.conversations
        state.assistantLog = payload.history
        if let drafts = payload.drafts {
            if state.workInProgress == nil { state.workInProgress = [:] }
            for (key,value) in drafts { state.workInProgress?[key] = value }
        }
        return (state,false)
    }
    // Both files are immutable until the verified private generation is ready.
    // The atomic replacement of the small public pointer commits the pair.
    private func store(_ state: LocalEdits, beforeCommit: () throws -> Void = {}) throws {
        let manager = FileManager.default
        try manager.createDirectory(at:vault,withIntermediateDirectories:true)
        try Self.mark(vault,excluded:true)
        try recoverLegacy()
        var business = state
        let id = UUID()
        business.privateGeneration = id
        let drafts = state.workInProgress?.filter { ["assistant-text","studio"].contains($0.key) }
        let payload = PrivatePart(images: state.receipts, chat: state.assistant, conversations: state.conversations,
                                  history: state.assistantLog, drafts: drafts)
        business.receipts = nil
        business.assistant = nil
        business.conversations = nil
        business.assistantLog = nil
        business.workInProgress?["studio"] = nil
        business.workInProgress?["assistant-text"] = nil
        let encoded = try JSONEncoder().encode(business)
        guard try JSONDecoder().decode(LocalEdits.self,from:encoded) == business else {
            throw ChaoXiError.invalid("业务归档编码复核失败。")
        }
        try Self.write(JSONEncoder().encode(payload),to:part(id))
        guard try JSONDecoder().decode(PrivatePart.self,from:Data(contentsOf:part(id))) == payload else {
            throw ChaoXiError.invalid("本机凭证复核失败，旧归档已保留。")
        }
        let legacy: Data?
        if manager.fileExists(atPath:file.path) {
            let current = try Data(contentsOf:file)
            legacy = (try JSONDecoder().decode(LocalEdits.self,from:current)).privateGeneration == nil ? current : nil
        } else { legacy = nil }
        if let legacy {
            try Self.write(legacy,to:rollbackFile)
            guard try Data(contentsOf:rollbackFile) == legacy else { throw CocoaError(.fileWriteUnknown) }
        }
        try beforeCommit()
        try Self.write(encoded,to:file)
        if let legacy {
            do { try verify(state) }
            catch {
                try Self.write(legacy,to:file)
                throw error
            }
            try? manager.removeItem(at:rollbackFile)
        }
        collect(except:id)
    }
    private func collect(except keep: UUID) {
        let manager = FileManager.default
        for url in (try? manager.contentsOfDirectory(at:vault,includingPropertiesForKeys:nil)) ?? []
            where url.pathExtension == "private" && url.lastPathComponent != part(keep).lastPathComponent &&
                  UUID(uuidString:url.deletingPathExtension().lastPathComponent) != nil {
            try? manager.removeItem(at:url)
        }
    }
    // Process just this archive family and the app's offline recovery records.
    // No backup exclusion is lifted until each surviving generation is readable.
    private func familyMembers() throws -> [Self] {
        let manager = FileManager.default
        let offline = parent.appendingPathComponent("OfflineRecovery",isDirectory:true)
        var family = [self,fallback,linkRecovery]
        if manager.fileExists(atPath:offline.path) {
            guard try offline.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else {
                throw ChaoXiError.invalid("离线恢复目录无效。")
            }
            let items = try manager.contentsOfDirectory(at:offline,includingPropertiesForKeys:[.isSymbolicLinkKey,.isRegularFileKey])
            for item in items where item.pathExtension == "json" && !item.lastPathComponent.hasSuffix(".pending.json")
                && !item.lastPathComponent.hasPrefix(".Private-") {
                let info = try item.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true else {
                    throw ChaoXiError.invalid("离线恢复路径无效。")
                }
                family.append(Self(file:item))
            }
        }
        return family
    }
    func clearRecoveryImages() throws {
        try migrate()
        for archive in try familyMembers().dropFirst() where FileManager.default.fileExists(atPath:archive.file.path) {
            var snapshot = try archive.readJoined().state
            guard snapshot.receipts != nil else { continue }
            snapshot.receipts = nil
            snapshot.receiptKeys = nil
            try archive.save(snapshot)
            try archive.verify(snapshot)
        }
    }
    func migrate(beforeCommit: () throws -> Void = {}) throws {
        let family = try familyMembers()
        let manager = FileManager.default
        let offline = parent.appendingPathComponent("OfflineRecovery",isDirectory:true)
        for archive in family {
            try archive.recoverLegacy()
            guard manager.fileExists(atPath:archive.file.path) else { continue }
            let raw = try JSONDecoder().decode(LocalEdits.self,from:Data(contentsOf:archive.file))
            let pair = try archive.readJoined()
            var state = pair.state
            state.pruneReceipts()
            if raw.privateGeneration == nil || pair.missing || state != pair.state {
                try archive.store(state,beforeCommit:beforeCommit)
                try archive.verify(state)
            } else if let id = raw.privateGeneration {
                try Self.mark(archive.vault,excluded:true)
                archive.collect(except:id)
            }
        }
        try Self.mark(parent,excluded:false)
        if manager.fileExists(atPath:offline.path) { try Self.mark(offline,excluded:false) }
        for archive in family {
            for path in [archive.file,archive.stagedTransfer] where manager.fileExists(atPath:path.path) {
                try Self.mark(path,excluded:false)
            }
        }
    }
    func open(sample: Snapshot, day: DayBoundary, warning: (String) -> Void = { _ in }) throws -> Workspace {
        try recoverLegacy()
        if !FileManager.default.fileExists(atPath:file.path) {
            let initial = try Workspace(sample:sample,day:day)
            try save(initial.local)
        }
        // A failure on a sibling or a metadata operation must not lock the user
        // out of a readable archive. The app also exposes explicit migration retry.
        if parent.lastPathComponent != "OfflineRecovery" &&
            !file.lastPathComponent.hasSuffix(".backup.json") && !file.lastPathComponent.hasSuffix(".link-recovery.json") {
            do { try migrate() }
            catch { warning("业务备份迁移尚未完成。资料已保留，请在同步与数据中复核备份资格。") }
        }
        var local = try readJoined().state
        local.pruneReceipts()
        return try Workspace(sample:sample,local:local,day:day)
    }
    func verify(_ expected: LocalEdits) throws {
        let pair = try readJoined()
        guard !pair.missing, pair.state == expected else {
            throw ChaoXiError.invalid("本机写入复核失败，尚未确认同步。请先保留资料并重试。")
        }
    }
    func save(_ local: LocalEdits) throws {
        var cleaned = local
        cleaned.pruneReceipts()
        try store(cleaned)
    }

    @discardableResult
    func commit<Value>(_ model: inout Workspace, _ edit: (inout Workspace) throws -> Value) throws -> Value {
        var staged = model
        let result = try edit(&staged)
        staged.local.pruneReceipts()
        guard staged.local != model.local else { return result }
        try save(staged.local)
        model = staged
        return result
    }
}

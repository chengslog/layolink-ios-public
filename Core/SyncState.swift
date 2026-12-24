import Foundation

/// The change list is calculated using the same typed IDs as desktop review.
/// A company article and a diary entry may have identical raw UUIDs.
struct TransferSummary {
    struct Row: Identifiable, Equatable {
        let id: String
        let kind: String
        let action: String
        let title: String
        var containsTrade = false
    }
    var rows: [Row] = []
    var additions = 0, edits = 0, deletions = 0
    var count: Int { rows.count }
    var caption: String { "新增 \(additions)　修改 \(edits)　删除 \(deletions)" }
    init(before: Snapshot, after: Snapshot) {
        compare("待办", before.things.tasks, after.things.tasks) { $0.title }
        compare("项目", before.things.projects, after.things.projects) { $0.name }
        compare("区域", before.things.areas, after.things.areas) { $0.name }
        compare("标签", before.things.tags, after.things.tags) { $0.name }
        compare("标的", before.journal.stocks, after.journal.stocks) { $0.name }
        compare("计划", before.journal.plans, after.journal.plans) { row in
            after.journal.stocks.first { $0.id == row.stockId }?.name ?? row.buyReason ?? "投资计划"
        }
        compare("记录", before.journal.entries, after.journal.entries) { $0.headline }
        compare("文章", before.journal.articles, after.journal.articles) { $0.headline }
    }
    mutating func compare<T: Identifiable & Equatable>(_ kind: String, _ old: [T], _ new: [T], title: (T) -> String)
    where T.ID == String {
        let left = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let right = Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0) })
        for row in new where row != left[row.id] {
            let added = left[row.id] == nil
            if added { additions += 1 } else { edits += 1 }
            rows.append(
                Row(
                    id: kind + ":" + row.id, kind: kind, action: added ? "新增" : "修改",
                    title: String(title(row).prefix(150)), containsTrade: (row as? Record)?.isTrade == true))
        }
        for row in old where right[row.id] == nil {
            deletions += 1
            rows.append(
                Row(id: kind + ":" + row.id, kind: kind, action: "删除", title: String(title(row).prefix(150)),
                    containsTrade: (row as? Record)?.isTrade == true))
        }
    }
}
extension Workspace {
    mutating func awaitConfirmation(_ file: ExchangeFile) throws {
        guard file.sender == local.phoneID, file.profile == local.pairedID,
            file.direction == ExchangeFile.fromPhone,
            local.origin == file.baseline, local.syncInFlight == nil || local.syncInFlight == file.transfer
        else {
            throw ChaoXiError.invalid("工作区或同步版本已变动，请先读取电脑端。")
        }
        local.syncInFlight = file.transfer
        local.originalRejections = file.acknowledged ?? []
    }
}
extension LocalArchive {
    var outboxExists: Bool { FileManager.default.fileExists(atPath: stagedTransfer.path) }
    func outbox() throws -> ExchangeFile? {
        if !outboxExists { return nil }
        let data = try Data(contentsOf: stagedTransfer)
        let message = try JSONDecoder().decode(ExchangeFile.self, from: data)
        try message.validate(direction: ExchangeFile.fromPhone)
        return message
    }
    func stage(_ file: ExchangeFile) throws {
        if let existing = try outbox() {
            guard existing == file else { throw ChaoXiError.invalid("请先核对之前的同步。") }
            return
        }
        try writeOutbox(file)
    }
    func replaceOutbox(_ previous: ExchangeFile, with file: ExchangeFile) throws {
        guard previous.profile == file.profile, previous.sender == file.sender, try outbox() == previous else {
            throw ChaoXiError.invalid("同步环境已更改，请重新核对。")
        }
        try writeOutbox(file)
    }
    private func writeOutbox(_ file: ExchangeFile) throws {
        try file.validate(direction: ExchangeFile.fromPhone)
        let bytes = try JSONEncoder().encode(file)
        guard bytes.count <= 32 * 1024 * 1024 else { throw ChaoXiError.invalid("单次发送超过 32 MB。") }
        #if os(iOS)
            try bytes.write(to: stagedTransfer, options: [.atomic, .completeFileProtection])
        #else
            try bytes.write(to: stagedTransfer, options: .atomic)
        #endif
    }
    func clearOutbox(_ file: ExchangeFile) throws {
        guard let existing = try outbox(), existing == file else { return }
        try FileManager.default.removeItem(at: stagedTransfer)
    }
}

extension AppStore {
    var hasUnconfirmedExchange: Bool {
        workspace.local.syncInFlight != nil || workspace.local.replacingTransfer != nil || disk.outboxExists
    }

    // An interrupted transfer from a previous version is not a NAS operation. Preserve its actual
    // bytes and local baseline separately before retiring the queue, without fabricating a receipt.
    @discardableResult
    func archiveUnconfirmedExchange() throws -> URL {
        guard hasUnconfirmedExchange, !linkBusy, !inTransfer, !quoteBusy,
              workspace.local.link?.enabled != true, workspace.local.link?.pending == nil else {
            throw ChaoXiError.invalid("请先暂停自动同步，核对待传状态。")
        }
        let pending = try disk.outbox()
        if let pending {
            guard pending.profile == workspace.local.pairedID, pending.sender == workspace.local.phoneID else {
                throw ChaoXiError.invalid("待传文件属于另一工作区，已保留原文件。")
            }
        }
        let saved = LocalArchive(file: disk.file.deletingLastPathComponent()
            .appendingPathComponent("OfflineRecovery", isDirectory: true)
            .appendingPathComponent(UUID().uuidString + ".json"))
        var original = workspace.local
        original.edition = workspace.sample
        try saved.save(original)
        if let pending { try saved.stage(pending) }
        guard try saved.outbox() == pending,
              try JSONDecoder().decode(LocalEdits.self, from: Data(contentsOf: saved.file)) == original,
              try disk.outbox() == pending else { throw ChaoXiError.invalid("未能核实备份，保留待传状态。") }
        guard update({ book in
            book.local.syncInFlight = nil
            book.local.replacingTransfer = nil
            return true
        }) == true else { throw ChaoXiError.invalid("保存失败，请稍后重试。") }
        if let pending { try disk.clearOutbox(pending) }
        return saved.file
    }
}

struct TransferPreview: Identifiable {
    var id: String { file.transfer }
    var file: ExchangeFile
    var summary: TransferSummary?
    var conflicts: [Reconcile.Difference]
    var original: LocalEdits
    var first: Bool { original.origin == nil }
    var orderChanged: Bool {
        let order = file.companyOrder ?? []
        return !first && !order.isEmpty && order != (original.originalCompanyOrder ?? [])
    }
}

extension AppStore {
    func incoming(_ file: ExchangeFile) throws -> TransferPreview {
        guard workspace.local.link?.enabled != true, workspace.local.link?.pending == nil,
              !linkBusy, !quoteBusy else { throw ChaoXiError.invalid("请暂停 NAS 同步并核对待传批次。") }
        if workspace.local.origin == nil && workspace.local.link != nil {
            throw ChaoXiError.invalid("请先核对并封存已有 NAS 连接，再切换到离线资料。")
        }
        let (_, issues) = try workspace.received(file, acceptingFirst: true, now: now)
        let changes = workspace.local.origin.map { TransferSummary(before: $0, after: file.snapshot) }
        return TransferPreview(file: file, summary: changes, conflicts: issues, original: workspace.local)
    }
    func applyTransfer(_ preview: TransferPreview, choices: [String: Reconcile.Choice]) throws {
        let file = preview.file
        guard file.direction == ExchangeFile.fromPC, workspace.local == preview.original,
              workspace.local.link?.enabled != true, workspace.local.link?.pending == nil,
              !linkBusy, !quoteBusy else {
            throw ChaoXiError.invalid("本机资料已变化，请重新预览。")
        }
        let (result, conflicts) = try workspace.received(file, resolving: choices, acceptingFirst: true, now: now)
        guard conflicts.isEmpty else { throw ChaoXiError.invalid("请先处理双端同时修改的内容。") }
        var next = result
        let staged = try disk.outbox()
        let receipt = file.received
        if let staged, staged.transfer == receipt, staged.profile == file.profile,
            staged.sender == next.local.phoneID
        {
            next.local.confirmedTransfer = staged.transfer
            next.local.syncInFlight = nil
            next.local.replacingTransfer = nil
            next.local.originalRejections = staged.acknowledged
        }
        try replaceData(next, backUp: preview.first)
        if let staged, staged.transfer == receipt && staged.profile == file.profile && staged.sender == next.local.phoneID {
            try disk.clearOutbox(staged)
        }
        notice("已读取第 " + String(file.snapshot.seq) + " 批资料")
    }
}

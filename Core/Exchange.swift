import Foundation

/// Resolves only complete, already decoded plugin views. Does not open SiYuan's private repository files.
struct NoteSource: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var text: String
}
struct ExchangeFile: Codable, Equatable {
    static let typeName = "siyuan-export-v1"
    static let fromPC = "chaoxi-desktop-v1"
    static let fromPhone = "chaoxi-phone-v1"
    var format = 1
    var direction: String
    var profile: String
    var transfer: String
    var snapshot: Snapshot
    var baseline: Snapshot?
    var sender: String?
    var received: String?
    var proposals: [Proposal]?
    var blocks: [NoteSource]?
    var studies: [Study]?
    var companyOrder: [String]?
    var acknowledged: [String]?

    func validate(direction expected: String) throws {
        guard format == 1, direction == expected, !profile.trimmed.isEmpty, !transfer.isEmpty,
            profile.count < 129, transfer.count < 199, snapshot.source == Self.typeName,
            (direction == Self.fromPhone) == (baseline != nil)
        else {
            throw ChaoXiError.invalid("同步文件的来源、版本或方向不符合要求。")
        }
        try snapshot.validateForSync()
        if let base = baseline { try base.validateForSync() }
        if let proposals {
            guard Set(proposals.map(\.id)).count == proposals.count,
                proposals.allSatisfy({ p in
                    !p.id.isEmpty && !p.rows.isEmpty && Set(p.rows.map(\.id)).count == p.rows.count
                        && p.rows.allSatisfy { !$0.id.isEmpty && !$0.title.trimmed.isEmpty }
                })
            else { throw ChaoXiError.invalid("同步草稿不完整。") }
        }
        if let blocks {
            guard Set(blocks.map(\.id)).count == blocks.count, blocks.allSatisfy({ $0.id.isBlockID }) else {
                throw ChaoXiError.invalid("来源块标识无效。")
            }
        }
        if let studies {
            try Study.validate(studies)
            let companies = Set(snapshot.journal.stocks.map(\.id))
            guard
                studies.allSatisfy({ study in
                    study.stockId.map { companies.contains($0) } ?? !study.id.hasPrefix("desktop:")
                })
            else { throw ChaoXiError.invalid("指标找不到对应的标的，请在电脑端重新导出。") }
        }
        if let companyOrder, Set(companyOrder).count != companyOrder.count { throw ChaoXiError.invalid("标的排序无效。") }
    }
}
extension String {
    var isBlockID: Bool { range(of: "^[0-9]{14}-[a-z0-9]{7}$", options: .regularExpression) != nil }
    var blockReference: String? {
        let source =
            trimmed.hasPrefix("siyuan://blocks/") ? String(trimmed.dropFirst("siyuan://blocks/".count)) : trimmed
        let key = String(source.prefix(22))
        return key.isBlockID ? key : nil
    }
}

extension Snapshot {
    static func empty(at date: Date) -> Snapshot {
        Snapshot(
            schema: 1, complete: true, source: "local", zone: "Asia/Shanghai", day: DayBoundary.iso(date), seq: 1,
            things: .init(tasks: [], projects: [], areas: [], tags: []),
            journal: .init(stocks: [], plans: [], entries: [], articles: []),
            feeds: .init(periods: nil, market: [:]))
    }
    func validateForSync() throws {
        try validateLedgerIdentity()
        _ = try Self.load(JSONEncoder().encode(self), allowedSource: ExchangeFile.typeName)
        guard Set(journal.plans.map(\.stockId)).count == journal.plans.count,
            things.projects.allSatisfy({ p in
                ["active", "onhold", "completed", "canceled"].contains(p.status ?? "active")
                    && abs(Double(p.order)) < 9e15
                    && !(p.headings ?? []).contains(where: { $0.title.trimmed.isEmpty })
            }),
            things.tasks.allSatisfy({ r in
                !r.title.trimmed.isEmpty && abs(Double(r.order)) < 9e15
                    && r.repeatRule.map({ Workspace.recurrenceNames[$0] != nil }) != false
                    && r.blockId.map({
                        !$0.isEmpty && $0.utf8.count <= 160 && $0.rangeOfCharacter(from: .controlCharacters) == nil
                    }) != false
            }),
            journal.stocks.allSatisfy({ s in
                !s.name.trimmed.isEmpty && !s.code.isEmpty
                    && s.currency.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
            }),
            journal.entries.allSatisfy({ r in
                DayBoundary.stamp(r.date ?? "") != nil && (!r.isTrade || r.stockId != nil)
            }),
            (feeds.rates ?? [:]).values.allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 1000 })
        else {
            throw ChaoXiError.invalid("同步包里存在无效项目、待办或账务数据，已保留旧版本。")
        }
        for (key, quote) in feeds.market {
            guard let company = journal.stocks.first(where: { $0.id == key }), quote.code == company.code,
                quote.stockId == key,
                quote.currency == company.currency, quote.market == company.market, quote.hasValidIndex,
                quote.last > 0, quote.last.isFinite,
                quote.curve.allSatisfy({ $0.isFinite && $0 >= 0 })
            else { throw ChaoXiError.invalid("行情与标的无法对应。") }
        }
        let trades = Dictionary(grouping: journal.entries.filter(\.isTrade), by: { $0.stockId ?? "" })
        for s in journal.stocks {
            _ = try Position.calculate(stock: s, entries: trades[s.id] ?? [], quote: nil, rate: nil)
        }
    }
}

struct Reconcile {
    enum Choice: Hashable { case local, remote }
    struct Difference: Identifiable, Hashable {
        var id: String
        var title: String
        var group: String
        var local: String
        var remote: String
        var containsTrade = false
        var localLabel = "本机"
        var localAllowed = true
    }
    var answers: [String: Choice] = [:]
    var automatic = false
    var dependentTasks = Set<String>()
    var conflicts: [Difference] = []
    private mutating func rows<T: Identifiable & Equatable & Codable>(
        _ group: String, _ old: [T], _ edited: [T], _ incoming: [T], describe: (T) -> String
    ) -> [T] where T.ID == String {
        let base = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let local = Dictionary(uniqueKeysWithValues: edited.map { ($0.id, $0) })
        let theirs = Dictionary(uniqueKeysWithValues: incoming.map { ($0.id, $0) })
        var seen = Set<String>()
        var result: [T] = []
        for item in incoming + edited + old where seen.insert(item.id).inserted {
            let id = item.id
            let prior = base[id]
            let left = local[id]
            let right = theirs[id]
            var final: T?
            if left == prior || left == right {
                final = right
            } else if right == prior {
                final = left
            } else {
                let key = group + "|" + id
                if automatic, let prior, let left, let right,
                   let combined = LinkMerge.fields(group, prior, left, right, choice: answers[key]) {
                    result.append(combined)
                    continue
                }
                let deleted = automatic && prior != nil && right == nil && left != nil
                let copyable = ["文章", "记录"].contains(group) || (group == "待办" &&
                    (left as? TodoItem)?.recurrenceSourceId == nil && !dependentTasks.contains(id))
                switch deleted && !copyable && answers[key] == .local ? nil : answers[key] {
                case .local:
                    if deleted, let left {
                        // A tombstoned identifier cannot be resurrected on the NAS.
                        // Only copy independent rows, never orphan children or rewrite a chain.
                        final = LinkMerge.independentCopy(left)
                        if final == nil {
                            conflicts.append(.init(id: key, title: describe(item), group: group,
                                local: describe(left), remote: "已删除", containsTrade: (left as? Record)?.isTrade == true))
                        }
                    } else { final = left }
                case .remote: final = right
                case nil:
                    conflicts.append(
                        .init(
                            id: key, title: describe(item), group: group, local: left.map(describe) ?? "已删除",
                            remote: right.map(describe) ?? "已删除",
                            containsTrade: (left as? Record)?.isTrade == true || (right as? Record)?.isTrade == true,
                            localLabel: deleted ? "另存为新记录" : "本机", localAllowed: !deleted || copyable))
                    final = left
                }
            }
            if let final { result.append(final) }
        }
        return result
    }
    mutating func merge(_ base: Snapshot, _ phone: Snapshot, _ pc: Snapshot) -> Snapshot {
        var result = pc
        let a = base.things
        let b = phone.things
        let c = pc.things
        func shared(_ rows: [TodoItem]) -> [TodoItem] {
            rows.map { item in
                var row = item
                row.reminder = nil
                return row
            }
        }
        dependentTasks = Set(b.tasks.flatMap { [$0.parentId, $0.recurrenceSourceId].compactMap { $0 } })
        result.things.tasks = rows("待办", shared(a.tasks), shared(b.tasks), shared(c.tasks)) {
            $0.title + " · " + ($0.done ? "已完成" : DayBoundary.display($0.startDate)) + " "
                + String(($0.notes ?? "").prefix(64))
        }
        result.things.projects = rows("项目", a.projects, b.projects, c.projects) {
            $0.name + " · " + ($0.status ?? "")
        }
        result.things.areas = rows("区域", a.areas, b.areas, c.areas) { $0.name }
        result.things.tags = rows("标签", a.tags, b.tags, c.tags) { $0.name }
        let d = base.journal
        let e = phone.journal
        let f = pc.journal
        result.journal.stocks = rows("标的", d.stocks, e.stocks, f.stocks) { $0.name + " · " + $0.code }
        result.journal.plans = rows("计划", d.plans, e.plans, f.plans) { $0.buyReason ?? "投资计划" }
        result.journal.entries = rows("记录", d.entries, e.entries, f.entries) {
            if $0.isTrade {
                let details = [$0.headline,$0.displayDate,"账户 " + $0.tradingAccount,"成交编号 " + ($0.layoFillID ?? "无"),
                               "数量 " + TransactionForm.text($0.quantity),"价格 " + TransactionForm.text($0.price),
                               "费用 " + TransactionForm.text($0.fees)]
                return details.joined(separator:" · ")
            }
            return $0.headline + " · " + $0.displayDate + " " + String(($0.body ?? "").prefix(62))
        }
        result.journal.articles = rows("文章", d.articles, e.articles, f.articles) {
            $0.headline + " · " + $0.displayDate
        }
        // User reminders are device metadata. They are never sent to the Things store.
        let phoneTasks = Dictionary(uniqueKeysWithValues: b.tasks.map { ($0.id, $0) })
        let reminders = Dictionary(uniqueKeysWithValues: b.tasks.compactMap { r in r.reminder.map { (r.id, $0) } })
        for i in result.things.tasks.indices {
            let item = result.things.tasks[i]
            if let local = phoneTasks[item.id], item.startDate == local.startDate {
                result.things.tasks[i].reminder = reminders[item.id]
            }
        }
        if phone.feeds.funds != base.feeds.funds || pc.feeds.funds == nil { result.feeds.funds = phone.feeds.funds }
        if result.feeds.rates == nil { result.feeds.rates = phone.feeds.rates }
        for (id, q) in phone.feeds.market where q.asOf > (pc.feeds.market[id]?.asOf ?? "") {
            result.feeds.market[id] = q
        }
        if pc.feeds.valuations == nil { result.feeds.valuations = phone.feeds.valuations }
        if let stamp = phone.feeds.asOf, stamp > (pc.feeds.asOf ?? "") {
            result.feeds.asOf = stamp
            if let rates = phone.feeds.rates { result.feeds.rates = rates }
        }
        let phonePeriod = phone.feeds.periodDay ?? phone.feeds.asOf ?? phone.day
        let pcPeriod = pc.feeds.periodDay ?? pc.feeds.asOf ?? pc.day
        if phone.feeds.periods != nil && phone.sameInvestmentLedger(as: result)
            && (pc.feeds.periods == nil || phonePeriod > pcPeriod || !pc.sameInvestmentLedger(as: result)) {
            result.feeds.periods = phone.feeds.periods
            result.feeds.curves = phone.feeds.curves
            result.feeds.periodDay = phonePeriod
        } else if !pc.sameInvestmentLedger(as: result) {
            result.feeds.periods = nil
            result.feeds.curves = nil
        } else if result.feeds.periods != nil {
            result.feeds.periodDay = pcPeriod
        }
        let quotes = Dictionary(uniqueKeysWithValues: result.journal.stocks.map { ($0.id, $0) })
        result.feeds.market = result.feeds.market.filter { key, quote in
            let stock = quotes[key]
            return quote.code == stock?.code && quote.currency == stock?.currency && quote.market == stock?.market
        }
        return result
    }
}

extension Snapshot {
    func sameInvestmentLedger(as other: Snapshot) -> Bool {
        journal.stocks.sorted { $0.id < $1.id } == other.journal.stocks.sorted { $0.id < $1.id }
            && journal.entries.filter(\.isTrade).sorted { $0.id < $1.id }
            == other.journal.entries.filter(\.isTrade).sorted { $0.id < $1.id }
    }
}

extension Workspace {
    func materialized() -> Snapshot {
        var packet = sample
        packet.things.tasks = allTasks
        packet.things.projects = sample.things.projects + local.projects
        packet.things.areas = sample.things.areas + local.areas
        packet.things.tags = sample.things.tags + (local.tags ?? [])
        packet.journal.stocks = sample.journal.stocks + local.companies
        packet.journal.entries.append(contentsOf: local.records.filter { $0.type != nil })
        packet.journal.articles.append(contentsOf: local.records.filter { $0.type == nil })
        return packet
    }
    var hasUnsyncedChanges: Bool {
        guard let origin = local.origin else {
            return sample.source != "preview-only"
                && (!allTasks.isEmpty || !allCompanies.isEmpty || !allRecords.isEmpty)
        }
        return TransferSummary(before: origin, after: mobileSnapshot()).count > 0
            || local.originalCompanyOrder.map { $0 != visibleOrder } == true
            || Set(local.originalRejections ?? []) != Set(local.rejected ?? [])

    }
    func received(
        _ file: ExchangeFile, resolving answers: [String: Reconcile.Choice] = [:], acceptingFirst: Bool = false,
        now: Date = Date()
    ) throws -> (Workspace, [Reconcile.Difference]) {
        try file.validate(direction: ExchangeFile.fromPC)
        var current = local
        let first = local.origin == nil
        var next = file.snapshot
        if let origin = local.origin {
            guard local.pairedID == file.profile else { throw ChaoXiError.invalid("这份数据来自另一工作区，已暂停同步。") }
            guard next.seq >= origin.seq else { throw ChaoXiError.invalid("收到较旧的版本，已停止覆盖。") }
            if next.seq == origin.seq {
                guard next == origin && file.transfer == local.latestChangeID else {
                    throw ChaoXiError.invalid("同一版本含不同内容，已保留本机数据。")
                }
                return (self, [])
            }
            var reconcile = Reconcile(answers: answers)
            let mine = materialized()
            next = reconcile.merge(origin, mine, file.snapshot)
            var frozen = Set(reconcile.conflicts.map(\.id))
            LinkMerge.reviewTrades(origin,mine,file.snapshot,merged:&next,merge:&reconcile,frozen:&frozen)
            if !reconcile.conflicts.isEmpty { return (self, reconcile.conflicts) }
            try next.validateConcurrentChanges(base:origin,local:mine,remote:file.snapshot)
        } else {
            guard acceptingFirst else { throw ChaoXiError.invalid("首次接入前请核对同步预览。") }
            current = LocalEdits(anchor: DayBoundary(now).start)
            current.options = local.options
            current.leftHanded = local.leftHanded
        }
        try next.validateForSync()
        current.edition = next
        current.origin = file.snapshot
        current.tasks = []
        current.companies = []
        current.projects = []
        current.areas = []
        current.tags = []
        current.records = []
        current.completions = [:]
        current.pairedID = file.profile
        current.latestChangeID = file.transfer
        current.phoneID = current.phoneID ?? UUID().uuidString
        current.optionsValue.lastSync = now
        if let receipt = file.received, receipt == local.syncInFlight {
            current.syncInFlight = nil
            current.confirmedTransfer = receipt
        }
        current.contacts = file.blocks ?? []
        var draftIDs = Set(current.rejected ?? [])
        current.drafts = ((first ? [] : pending) + (file.proposals ?? [])).filter {
            draftIDs.insert($0.id).inserted
        }
        let valid = Set(next.journal.stocks.map(\.id))
        if let studies = file.studies {
            let localStudies = current.metrics ?? []
            let previous = Dictionary(localStudies.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let keep = localStudies.filter { !$0.fromDesktop }
            let replacements = studies.compactMap { incoming -> Study? in
                guard incoming.fromDesktop || previous[incoming.id] == nil else { return nil }
                if let stock = incoming.stockId, !valid.contains(stock) { return nil }
                var updated = incoming
                if let old = previous[incoming.id], old.stockId == incoming.stockId {
                    updated.excluded = old.excluded.intersection(incoming.values.map(\.date))
                    updated.rangeStart = old.rangeStart
                    updated.rangeEnd = old.rangeEnd
                }
                return updated
            }
            current.metrics = keep + replacements
        }
        var ordered = Set<String>()
        let remoteOrder = file.companyOrder ?? file.snapshot.journal.stocks.filter { $0.hidden != true }.map(\.id)
        let keepLocal = !first && local.originalCompanyOrder.map { $0 != visibleOrder } == true
        let preferred = keepLocal ? visibleOrder : remoteOrder
        current.companyOrder = (preferred + remoteOrder + next.journal.stocks.map(\.id)).filter {
            valid.contains($0) && ordered.insert($0).inserted
        }
        current.originalCompanyOrder = remoteOrder
        if first { current.originalRejections = [] }
        if !first, let origin = local.origin {
            // Local view ordering should never pin a stale desktop sort if the
            // user hasn't changed it on this phone.
            for (kind, previous) in [
                (Directory.projects, origin.things.projects), (.areas, origin.things.areas),
                (.tags, origin.things.tags),
            ] {
                if let arranged = current.displayOrders[kind.key],
                    arranged == previous.sorted(by: { $0.order < $1.order }).map(\.id)
                {
                    current.displayOrders[kind.key] = nil
                }
            }
        }
        return (try Workspace(sample: next, local: current, day: DayBoundary(now)), [])
    }
    var visibleOrder: [String] { allCompanies.filter { $0.hidden != true }.map(\.id) }
    func mobileSnapshot() -> Snapshot {
        var now = materialized()
        if let origin = local.origin {
            // Only the neutral feed previously received from the computer can go
            // back. Personal balance adjustments, studies and keys remain local.
            now.feeds = origin.feeds
            let byID = Dictionary(uniqueKeysWithValues: now.journal.stocks.map { ($0.id, $0) })
            now.feeds.market = now.feeds.market.filter { key, quote in
                guard let c = byID[key] else { return false }
                return c.code == quote.code && c.currency == quote.currency && c.market == quote.market
            }
        }
        for i in now.things.tasks.indices { now.things.tasks[i].reminder = nil }
        func ranked(_ rows: [GroupItem], kind: Directory) -> [GroupItem] {
            guard local.displayOrders[kind.key] != nil else { return rows }
            return groups(kind).enumerated().map { (index, g) in
                var row = g
                row.order = index
                return row
            }
        }
        now.things.projects = ranked(now.things.projects, kind: .projects)
        now.things.areas = ranked(now.things.areas, kind: .areas)
        now.things.tags = ranked(now.things.tags, kind: .tags)
        return now
    }
    func outgoing() throws -> ExchangeFile {
        guard let origin = local.origin, let profile = local.pairedID, let phone = local.phoneID,
            sample.source == ExchangeFile.typeName
        else {
            throw ChaoXiError.invalid("请先从思源同步，示例和独立数据不会发送。")
        }
        guard local.syncInFlight == nil else { throw ChaoXiError.invalid("上次的修改仍在等待电脑确认。请先读取最新数据。") }
        let now = mobileSnapshot()
        let result = ExchangeFile(
            direction: ExchangeFile.fromPhone, profile: profile, transfer: UUID().uuidString, snapshot: now,
            baseline: origin, sender: phone,
            companyOrder: allCompanies.filter { $0.hidden != true }.map(\.id), acknowledged: local.rejected)
        try result.validate(direction: ExchangeFile.fromPhone)
        return result
    }
    mutating func resetToEmpty(now: Date = Date()) throws {
        var state = LocalEdits(anchor: DayBoundary(now).start)
        state.leftHanded = local.leftHanded
        state.options = local.options
        state.optionsValue.lastSync = nil
        state.edition = Snapshot.empty(at: now)
        self = try Workspace(sample: state.edition!, local: state, day: DayBoundary(now))
    }
}

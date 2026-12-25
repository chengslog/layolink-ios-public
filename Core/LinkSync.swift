import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Cursor, remote materialization and exact unacknowledged bytes live in one protected archive.
// CX1 has an independent baseline. Neither a reset nor a manual import implies remote deletion.
struct LinkState: Codable, Equatable {
    var address: String
    var enabled = false
    var restored: Bool?
    var device: String
    var epoch: String
    var cursor: String
    var rev: Int
    var next: Int
    var view: Data
    var anchor: Snapshot?
    var order: [String]?
    var pending: Data?
    var rejected: Data?
    var sent: Snapshot?
    var sentOrder: [String]?
    var success: Date?
    var dirty = true
    var unresolved: Bool?
    var verified: Int?

    static let emptyView = Data("null".utf8)
    var waitingForFirst: Bool { rev == 0 && next == 1 && view == Self.emptyView }
    var connectionSummary: String {
        let suffix = waitingForFirst ? "NAS 暂无资料" : "第 \(rev) 批"
        return "连接成功 · \(device) · \(suffix)"
    }
}

// The home screen describes this phone's last confirmed sync, not NAS reachability.
// Keep status independent of server messages, credentials and individual record details.
enum HomeSyncStatus: Equatable {
    case paused, syncing, conflict, problem, pending, waiting
    case synced(Date)

    func title(on day: DayBoundary) -> String {
        switch self {
        case .paused: return "同步已暂停"
        case .syncing: return "同步中"
        case .conflict: return "同步冲突"
        case .problem: return "同步异常"
        case .pending: return "待同步"
        case .waiting: return "已配对，等待资料"
        case .synced(let date):
            let calendar = DayBoundary.calendar
            let today = DayBoundary.date(day.start)
            if calendar.isDate(date, inSameDayAs: today) {
                return String(format: "已同步 %02d:%02d", calendar.component(.hour, from: date),
                              calendar.component(.minute, from: date))
            }
            if calendar.component(.year, from: date) == calendar.component(.year, from: today) {
                return String(format: "上次同步 %02d/%02d", calendar.component(.month, from: date),
                              calendar.component(.day, from: date))
            }
            return "上次同步 " + DayBoundary.iso(date)
        }
    }
}

struct LinkAPI {
    typealias Object = [String: Any]
    static let defaultAddress = ""
    static func initialAddress(_ saved: LinkState?, tested: String = "") -> String {
        if let address = saved?.address.trimmed.nonempty { return address }
        return (try? HTTPSClient.address(tested)) == nil ? defaultAddress : tested.trimmed
    }

    // JSON booleans can bridge to 0/1 on Apple platforms. They are never a valid cursor counter.
    private static func counter(_ field: Any?) -> Int? {
        guard let n = field as? NSNumber, !["c", "f", "d"].contains(String(cString: n.objCType)) else { return nil }
        return n as? Int
    }
    let send: (String, Data) async throws -> HTTPResult
    static func pairedBase(_ address: String, token: String) throws -> URL {
        let base = try HTTPSClient.address(address)
        guard token.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
            throw ChaoXiError.invalid("请填写本设备的 64 位令牌。")
        }
        return base
    }
    static func secure(_ address: String, token: String) throws -> Self {
        let base = try pairedBase(address, token: token)
        return Self { method, body in
            var request = URLRequest(url: base.appendingPathComponent("v1").appendingPathComponent(method))
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            let small = method == "watch" || method == "receipts"
            if method == "watch" { request.timeoutInterval = 30 }
            let response = try await HTTPSClient.shared.perform(request, limit: small ? 512 * 1024 : 64 * 1024 * 1024)
            if response.status == 401 { throw LinkExtensionError.unauthorized }
            if response.status == 410 { throw LinkExtensionError.reset }
            return response
        }
    }
    static let invalid = ChaoXiError.invalid("服务器数据不完整或版本异常，已保留本机资料。")
    static func json(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
    }
    static func object(_ data: Data) throws -> Object {
        guard let value = try JSONSerialization.jsonObject(with: data) as? Object else { throw invalid }
        return value
    }
    func connect(_ address: String) async throws -> LinkState {
        let result = try await send("init", Data("{}".utf8))
        return try Self.connection(try Self.object(result.checked()), at: address)
    }
    static func connection(_ o: Object, at address: String) throws -> LinkState {
        guard let features = o["writeback"] as? Object,
              counter(features["protocol"]) == 2, features["role"] as? String == "editor" else {
            throw ChaoXiError.invalid("请使用叠应同步服务和分配给这台 iPhone 的编辑设备令牌（editor）。")
        }
        guard let device = o["device"] as? String, !device.trimmed.isEmpty,
              let epoch = o["epoch"] as? String, !epoch.isEmpty,
              let cursor = o["cursor"] as? String, !cursor.isEmpty,
              let rev = counter(o["rev"]), rev >= 0, let next = counter(o["next"]), next > 0
        else { throw Self.invalid }
        // Only an explicit null at revision zero denotes a new NAS. Missing or damaged
        // snapshots must never grant permission to initialize a workspace.
        if o["view"] is NSNull, rev == 0, next == 1 {
            return LinkState(address: address, device: device, epoch: epoch, cursor: cursor, rev: rev,
                             next: next, view: LinkState.emptyView, dirty: false)
        }
        guard rev > 0, let view = o["view"] as? Object, view["versions"] is [String: Int] else {
            throw Self.invalid
        }
        let state = LinkState(address: address, device: device, epoch: epoch, cursor: cursor, rev: rev,
                              next: next, view: try Self.json(view))
        _ = try Self.packet(state)
        return state
    }

    static func checkPairing(_ fresh: LinkState, previous: LinkState?, profile: String?) throws {
        if let old = previous {
            guard fresh.address == old.address, fresh.device == old.device, fresh.epoch == old.epoch,
                  fresh.rev >= old.rev, fresh.next >= old.next,
                  fresh.next == old.next || (old.pending != nil && fresh.next - 1 == old.next) else {
                throw ChaoXiError.invalid("与原设备或同步进度不符，请核对服务地址、设备令牌和 NAS 数据卷。已保留原连接。")
            }
        }
        if !fresh.waitingForFirst, let profile, try packet(fresh).profile != profile {
            throw ChaoXiError.invalid("此 NAS 与原工作区不符，已保留本机资料和原连接。")
        }
    }

    static func hasRecords(_ snapshot: Snapshot) -> Bool {
        let t = snapshot.things, j = snapshot.journal
        return !t.tasks.isEmpty || !t.projects.isEmpty || !t.areas.isEmpty || !t.tags.isEmpty ||
            !j.stocks.isEmpty || !j.plans.isEmpty || !j.entries.isEmpty || !j.articles.isEmpty
    }

    static func initialPacket(_ book: Workspace) throws -> ExchangeFile? {
        guard book.sample.source != "preview-only" else { throw ChaoXiError.invalid("示例资料不会上传。") }
        var snapshot = book.mobileSnapshot()
        guard hasRecords(snapshot) else { return nil }
        // v1 stores a canonical, complete snapshot. This does not grant a phone the
        // writer role or acknowledge a desktop writeback. Never seed device-only feeds.
        snapshot.source = ExchangeFile.typeName
        snapshot.seq = 1
        snapshot.feeds = .init(periods: nil, market: [:])
        let seed = ExchangeFile(direction: ExchangeFile.fromPC, profile: book.local.pairedID ?? UUID().uuidString,
                                transfer: UUID().uuidString, snapshot: snapshot, companyOrder: book.visibleOrder)
        try seed.validate(direction: ExchangeFile.fromPC)
        return seed
    }
    static func packet(_ s: LinkState) throws -> ExchangeFile {
        let view = try object(s.view)
        guard let packet = view["packet"] as? Object else { throw invalid }
        var file = try JSONDecoder().decode(ExchangeFile.self, from: json(packet))
        // Quotes belong to the initial seed. A later symbol edit cannot retain a mismatched quote.
        let stocks = file.snapshot.journal.stocks
        file.snapshot.feeds.market = file.snapshot.feeds.market.filter { key, q in
            stocks.contains { $0.id == key && $0.code == q.code && $0.currency == q.currency && $0.market == q.market }
        }
        try file.validate(direction: ExchangeFile.fromPC)
        return file
    }
    static let kinds = ["tasks", "projects", "areas", "tags", "stocks", "plans", "entries", "articles"]
    static func section(_ kind: String) -> String { kinds.prefix(4).contains(kind) ? "things" : "journal" }
    static func key(_ kind: String, _ id: String) throws -> String {
        String(decoding: try json([kind, id]), as: UTF8.self)
    }
    static func rows(_ snapshot: Object, _ kind: String) throws -> [Object] {
        guard let group = snapshot[section(kind)] as? Object, let list = group[kind] as? [Object],
            Set(list.compactMap { $0["id"] as? String }).count == list.count else { throw invalid }
        return list
    }
    static func replay(_ events: [Object], _ s: inout LinkState) throws {
        var view = try object(s.view)
        guard var packet = view["packet"] as? Object, var versions = view["versions"] as? [String: Int],
              var snapshot = packet["snapshot"] as? Object else { throw invalid }
        for event in events {
            guard let changes = event["changes"] as? [Object], let seq = event["seq"] as? Int,
                let previous = snapshot["seq"] as? Int, seq == previous + 1,
                let transfer = event["transfer"] as? String, let orders = event["orders"] as? [String: [String]],
                changes.allSatisfy({ kinds.contains($0["kind"] as? String ?? "") }) else { throw invalid }
            for kind in kinds {
                let updates = changes.filter { $0["kind"] as? String == kind }
                if updates.isEmpty && orders[kind] == nil { continue }
                let group = section(kind)
                var bucket = snapshot[group] as? Object ?? [:]
                let list = try rows(snapshot, kind)
                var ids = list.compactMap { $0["id"] as? String }
                var map = Dictionary(uniqueKeysWithValues: zip(ids, list))
                for change in updates {
                    guard let id = change["id"] as? String, let base = change["base"] as? Int else { throw invalid }
                    let k = try key(kind, id)
                    guard base == versions[k, default: 0] else { throw invalid }
                    versions[k] = base + 1
                    if change["value"] is NSNull { map[id] = nil }
                    else {
                        guard let row = change["value"] as? Object, row["id"] as? String == id else { throw invalid }
                        if map.updateValue(row, forKey: id) == nil { ids.append(id) }
                    }
                }
                let order = orders[kind] ?? ids.filter { map[$0] != nil }
                guard order.count == map.count, Set(order) == Set(map.keys) else { throw invalid }
                bucket[kind] = order.compactMap { map[$0] }
                snapshot[group] = bucket
            }
            if let order = orders["companyOrder"] { packet["companyOrder"] = order }
            packet["transfer"] = transfer
            snapshot["seq"] = seq
        }
        packet["snapshot"] = snapshot
        view["packet"] = packet
        view["versions"] = versions
        s.view = try json(view)
    }

    // Carry opaque desktop extensions through typed edits, including headings and goal stages.
    static func extend(_ raw: Any?, _ before: Any?, _ after: Any) -> Any {
        if let old = raw as? Object, let known = before as? Object, var row = after as? Object {
            for (field, value) in old {
                if let next = row[field] { row[field] = extend(value, known[field], next) }
                else if known[field] == nil { row[field] = value }
            }
            return row
        }
        if let old = raw as? [Object], let known = before as? [Object], let list = after as? [Object] {
            return list.map { row -> Any in
                guard let id = row["id"] as? String else { return row }
                return extend(old.first { $0["id"] as? String == id }, known.first { $0["id"] as? String == id }, row)
            }
        }
        return after
    }
    static func delta(_ s: LinkState, _ file: ExchangeFile, _ book: Workspace, frozen: Set<String> = []) throws -> Data? {
        let view = try object(s.view)
        guard let versions = view["versions"] as? [String: Int], let packet = view["packet"] as? Object,
              let raw = packet["snapshot"] as? Object else { throw invalid }
        let a = try object(JSONEncoder().encode(file.snapshot))
        let outgoing = LinkMerge.replacing(book.mobileSnapshot(), frozen: frozen, from: file.snapshot)
        let b = try object(JSONEncoder().encode(outgoing))
        var changes: [Object] = []
        for kind in kinds {
            func index(_ obj: Object) throws -> [String: Object] {
                let list = try rows(obj, kind)
                return Dictionary(uniqueKeysWithValues: list.map { ($0["id"] as! String, $0) })
            }
            let old = try index(a), new = try index(b), original = try index(raw)
            for id in Set(old.keys).union(new.keys).sorted() {
                if let x = old[id], let y = new[id], try json(x) == json(y) { continue }
                let version = versions[try key(kind, id)] ?? 0
                guard old[id] != nil || version == 0 else { throw ChaoXiError.invalid("该标识已有删除记录，请核对并以新条目恢复。") }
                if kind == "stocks" && (new[id] == nil || old[id]?["hidden"] as? Bool == true) {
                    throw ChaoXiError.invalid("历史账务标的需在思源端核对，请先恢复本机标的。")
                }
                changes.append(["kind": kind, "id": id, "base": version,
                                "value": new[id].map { extend(original[id], old[id], $0) } ?? NSNull()])
            }
        }
        var body: Object = ["id": UUID().uuidString, "profile": file.profile, "epoch": s.epoch,
                            "n": s.next, "changes": changes]
        // Match the writer's trade-head guard. A simultaneous fill under a
        // different UUID must force another pull and another duplicate check.
        if changes.contains(where: { $0["kind"] as? String == "entries" }) { body["tradeRev"] = s.rev }
        if !frozen.contains("order"), book.visibleOrder != (file.companyOrder ?? []) {
            body["orders"] = ["companyOrder": ["before": file.companyOrder ?? [], "after": book.visibleOrder]]
        }
        return changes.isEmpty && body["orders"] == nil ? nil : try json(body)
    }
}

extension AppStore {
    func homeSyncStatus(showPoll: Bool = true) -> HomeSyncStatus? {
        guard !isPreview, let state = workspace.local.link else { return nil }
        guard state.enabled else { return .paused }
        let outstanding = state.dirty || state.pending != nil
        // Show real uploads immediately. Brief background polls can keep the last result.
        if linkBusy && (showPoll || outstanding) { return .syncing }
        if !linkConflicts.isEmpty || state.unresolved == true { return .conflict }
        if linkIssue { return .problem }
        if outstanding { return .pending }
        if state.waitingForFirst { return .waiting }
        guard let last = state.success else { return .pending }
        return .synced(last)
    }

    func checkpoint(_ state: LinkState, replacing book: Workspace? = nil) throws {
        guard workspace.local.link?.enabled == true else { throw CancellationError() }
        var next = book ?? workspace
        next.local.link = state
        try saveLink(next)
    }

    var pairingBlocker: String? {
        if isPreview { return "当前是示例资料，不能上传。请先核对自己的内容和备份，再切换到个人资料。" }
        if hasUnconfirmedExchange { return "有旧版待确认批次。请在「离线文件」导入回执，或核对后封存，再启用同步。" }
        if inTransfer || linkBusy || quoteBusy { return "还有操作进行中，等当前操作结束后再试。" }
        return nil
    }

    // Repeating “start empty” on a fresh device must not replace the only
    // pre-reset backup with another empty archive.
    var alreadyBlankWithBackup: Bool {
        guard disk.hasBackup, workspace.sample.source == "local", workspace.local.link == nil,
              workspace.local.origin == nil, !hasUnconfirmedExchange else { return false }
        return !LinkAPI.hasRecords(workspace.materialized())
    }

    func reportLink(_ message: String, issue: Bool = false) {
        linkIssue = issue
        linkMessage = message
    }

    // Empty devices can pair without pushing an empty library. A failed response may
    // have committed remotely, so retry the exact stored body before inspecting init.
    private func firstLink(_ api: LinkAPI, _ saved: LinkState) async throws -> LinkState? {
        var state = saved
        func checkActive() throws {
            guard let current = workspace.local.link, current.enabled,
                  current.address == state.address, current.device == state.device,
                  current.cursor == state.cursor, current.epoch == state.epoch, current.pending == state.pending,
                  current.waitingForFirst, !isPreview, !hasUnconfirmedExchange, !inTransfer else {
                throw CancellationError()
            }
        }
        func refresh() async throws -> LinkState {
            var fresh = try await api.connect(state.address)
            try checkActive()
            try LinkAPI.checkPairing(fresh, previous: state, profile: workspace.local.pairedID)
            fresh.enabled = true
            return fresh
        }
        guard state.anchor == nil, state.next == 1 else { throw LinkAPI.invalid }
        if state.pending == nil {
            let fresh = try await refresh()
            if !fresh.waitingForFirst {
                try checkpoint(fresh)
                return fresh
            }
            guard let seed = try LinkAPI.initialPacket(workspace) else {
                if state.dirty {
                    state.dirty = false
                    try checkpoint(state)
                }
                reportLink("已配对，等待第一条资料。在手机或电脑上添加后会自动同步。")
                return nil
            }
            state.pending = try LinkAPI.json([
                "id": seed.transfer, "n": state.next, "epoch": state.epoch,
                "seed": LinkAPI.object(JSONEncoder().encode(seed))
            ])
            state.sent = seed.snapshot
            state.sentOrder = seed.companyOrder
            state.dirty = true
            try checkpoint(state)
        }
        guard let bytes = state.pending, let sent = state.sent else { throw LinkAPI.invalid }
        let result = try await api.send("push", bytes)
        try checkActive()
        // Protocol 2 rejects a seed with "profile" when another device got there first.
        // That is a first merge, never a reason to replace either side.
        let lostRace = result.status == 422 && (try? LinkAPI.object(result.data)["error"] as? String) == "profile"
        if !lostRace && [413, 422].contains(result.status) {
            state.rejected = bytes
            state.pending = nil
            state.sent = nil
            state.sentOrder = nil
            try checkpoint(state)
            throw ChaoXiError.invalid(result.status == 413
                ? "首次同步的资料超出服务大小限制，本机资料已保留。"
                : "NAS 未接受首次同步的资料，请核对内容后重试。本机资料已保留。")
        }
        if !lostRace {
            let receipt = try LinkAPI.object(result.checked())
            guard receipt["rev"] as? Int == 1 else { throw LinkAPI.invalid }
        }
        var fresh = try await refresh()
        guard !fresh.waitingForFirst, fresh.next == (lostRace ? state.next : state.next + 1) else {
            throw LinkAPI.invalid
        }
        if !lostRace {
            // Edits made after the upload started remain local changes against this anchor.
            fresh.anchor = sent
            fresh.order = state.sentOrder
        }
        try checkpoint(fresh)
        return fresh
    }

    func runLink(_ api: LinkAPI, answers: [String: Reconcile.Choice] = [:]) async throws {
        guard !linkBusy, !inTransfer, var state = workspace.local.link, state.enabled else { return }
        guard state.restored != true else { throw ChaoXiError.invalid("还原后请重新配对并核对待传批次。") }
        guard workspace.sample.source != "preview-only", !hasUnconfirmedExchange else { throw ChaoXiError.invalid("请先备份并切换出示例资料，或完成旧版待传批次。") }
        linkBusy = true
        defer { linkBusy = false }
        if state.waitingForFirst {
            guard let started = try await firstLink(api, state) else { return }
            state = started
        }
        var choices = workspace.local == linkReview ? answers : [:]
        for _ in 0..<5 {
            try Task.checkCancellation()
            if let bytes = state.pending {
                let response = try await api.send("push", bytes)
                guard workspace.local.link?.enabled == true, workspace.local.link?.cursor == state.cursor, workspace.local.link?.epoch == state.epoch else { throw CancellationError() }
                if [413, 422].contains(response.status) || (response.status == 409 &&
                    (try? LinkAPI.object(response.data)["error"] as? String) == "recurrence_taken") {
                    state.rejected = bytes
                    state.pending = nil
                    state.sent = nil
                    state.sentOrder = nil
                    state.dirty = true
                    try checkpoint(state)
                    throw ChaoXiError.invalid("服务拒绝了本批次，已保留修改。请核对重复实例或资料格式后重试。")
                }
                if response.status == 409, let reason = try LinkAPI.object(response.data)["error"] as? String,
                   ["conflict", "order_conflict"].contains(reason) {
                    // Definite rejection. Local edits are still durable against the previous anchor.
                    state.dirty = true
                } else {
                    _ = try response.checked()
                    state.anchor = state.sent
                    state.order = state.sentOrder
                    state.next += 1
                }
                state.pending = nil
                state.sent = nil
                state.sentOrder = nil
                try checkpoint(state)
            }
            var more = true
            while more {
                try Task.checkCancellation()
                let result = try await api.send("pull", LinkAPI.json(["cursor": state.cursor, "limit": 10]))
                guard workspace.local.link?.enabled == true, workspace.local.link?.cursor == state.cursor, workspace.local.link?.epoch == state.epoch else { throw CancellationError() }
                let page = try LinkAPI.object(result.checked())
                guard let events = page["events"] as? [LinkAPI.Object], let cursor = page["cursor"] as? String,
                      let rev = page["rev"] as? Int, rev == state.rev + events.count,
                      let again = page["more"] as? Bool, !again || !events.isEmpty,
                      page["next"] as? Int == state.next else { throw LinkAPI.invalid }
                more = again
                if !events.isEmpty {
                    choices = [:]
                    try LinkAPI.replay(events, &state)
                    state.cursor = cursor
                    state.rev = rev
                    try checkpoint(state)
                }
            }
            guard !inTransfer, !quoteBusy, editor == nil, taskDraft == nil, drag == nil,
                !hasUnconfirmedExchange else { throw CancellationError() }
            let remote = try LinkAPI.packet(state)
            if state.unresolved != true && state.anchor == remote.snapshot && !state.dirty && state.order == workspace.visibleOrder &&
                workspace.mobileSnapshot().things == remote.snapshot.things &&
                workspace.mobileSnapshot().journal == remote.snapshot.journal {
                state.success = Date()
                state.verified = state.rev
                try checkpoint(state)
                reportLink("已同步至第 \(state.rev) 批")
                return
            }
            guard workspace.local.pairedID == nil || workspace.local.pairedID == remote.profile else {
                throw ChaoXiError.invalid("工作区与原配对不符，请核对设备。")
            }
            if workspace.local != linkReview { choices = [:] }
            var merge = Reconcile(answers: choices, automatic: true)
            let base = state.anchor ?? Snapshot.empty(at: Date())
            let local = workspace.mobileSnapshot()
            var merged = merge.merge(base, local, remote.snapshot)
            var frozen = Set(merge.conflicts.map(\.id))
            LinkMerge.reviewTrades(base, local, remote.snapshot, merged: &merged, merge: &merge, frozen: &frozen)
            // Independent offline completions can create two UUIDs for one occurrence.
            // Keep the accepted chain, but only after review and a local backup.
            var discarded = Set<String>()
            for item in local.things.tasks {
                guard let source = item.recurrenceSourceId,
                    let accepted = remote.snapshot.things.tasks.first(where: {
                        $0.recurrenceSourceId == source && $0.id != item.id
                    }) else { continue }
                let id = "重复|" + item.id
                if choices[id] == .remote { discarded.insert(item.id) }
                else {
                    frozen.insert("待办|" + item.id)
                    frozen.insert("待办|" + accepted.id)
                    merge.conflicts.append(.init(id: id, title: "同一次重复产生两个后继，请核对",
                        group: "重复", local: item.title + " · " + item.id,
                        remote: accepted.title + " · " + accepted.id))
                }
            }
            while !discarded.isEmpty {
                let count = discarded.count
                for item in merged.things.tasks where discarded.contains(item.parentId ?? "") ||
                    discarded.contains(item.recurrenceSourceId ?? "") {
                    discarded.insert(item.id)
                }
                if count == discarded.count { break }
            }
            merged.things.tasks.removeAll { discarded.contains($0.id) }
            let reminders = Dictionary(uniqueKeysWithValues: workspace.allTasks.map { ($0.id, $0) })
            for i in merged.things.tasks.indices {
                if let old = reminders[merged.things.tasks[i].id], old.startDate == merged.things.tasks[i].startDate {
                    merged.things.tasks[i].reminder = old.reminder
                }
            }
            merged.feeds = Self.mergeFeeds(workspace.materialized(), merged)
            let incoming = remote.companyOrder ?? []
            let mine = workspace.visibleOrder
            var preferred = incoming
            if let prior = state.order, mine != prior && mine != incoming {
                preferred = mine
                if prior != incoming {
                    if choices["order"] == .remote { preferred = incoming }
                    else if choices["order"] == nil {
                        frozen.insert("order")
                        merge.conflicts.append(.init(id: "order", title: "公司排序", group: "投资",
                            local: mine.joined(separator: " "), remote: incoming.joined(separator: " ")))
                    }
                }
            }
            let blocked = !merge.conflicts.isEmpty
            state.unresolved = blocked ? true : nil
            if blocked {
                LinkMerge.dependencies(local, remote.snapshot, frozen: &frozen)
                merged = LinkMerge.replacing(merged, frozen: frozen, from: workspace.materialized())
                if frozen.contains("order") { preferred = mine }
                var proposed = LinkMerge.replacing(merged, frozen: frozen, from: remote.snapshot)
                proposed.feeds = .init(periods: nil, market: [:])
                try proposed.validateConcurrentChanges(base:LinkMerge.replacing(base,frozen:frozen,from:remote.snapshot),local:local,remote:remote.snapshot)
                try proposed.validateForSync()
            }
            let deletions = TransferSummary(before: local, after: merged).deletions
            if !choices.isEmpty {
                var backup = workspace.local
                backup.edition = workspace.sample
                try disk.fallback.save(backup)
            }
            if deletions > 0 {
                var saved = workspace.local
                saved.edition = workspace.sample
                try disk.linkRecovery.save(saved)
            }
            choices = [:]
            try merged.validateConcurrentChanges(base:LinkMerge.replacing(base,frozen:frozen,from:local),local:local,remote:remote.snapshot)
            try merged.validateForSync()
            var book = workspace
            book.sample = merged
            book.local.tasks = []
            book.local.projects = []
            book.local.areas = []
            book.local.tags = []
            book.local.records = []
            book.local.companies = []
            book.local.completions = [:]
            let ids = Set(merged.journal.stocks.map(\.id))
            var seen = Set<String>()
            book.local.companyOrder = (preferred + incoming + mine).filter { ids.contains($0) && seen.insert($0).inserted }
            for kind in [Directory.projects, .areas, .tags] { book.local.displayOrders[kind.key] = nil }
            state.anchor = LinkMerge.replacing(remote.snapshot, frozen: frozen, from: base)
            if !frozen.contains("order") { state.order = incoming }
            state.pending = try LinkAPI.delta(state, remote, book, frozen: frozen)
            state.dirty = state.pending != nil || blocked
            if state.pending != nil {
                state.sent = LinkMerge.replacing(book.mobileSnapshot(), frozen: frozen, from: base)
                state.sentOrder = frozen.contains("order") ? state.order : book.visibleOrder
            } else if !blocked {
                state.success = Date()
                state.verified = state.rev
            }
            try checkpoint(state, replacing: book)
            linkConflicts = merge.conflicts
            linkReview = blocked ? workspace.local : nil
            if state.pending == nil {
                if blocked {
                    throw ChaoXiError.invalid("有 \(merge.conflicts.count) 项待核对，其他独立修改可继续同步。")
                }
                reportLink("已同步至第 \(state.rev) 批")
                return
            }
        }
        throw ChaoXiError.invalid("资料仍在变化，稍后继续同步。")
    }

    nonisolated static func mergeFeeds(_ local: Snapshot, _ merged: Snapshot) -> Snapshot.Feeds {
        var copy = merged
        let companies = Dictionary(uniqueKeysWithValues: merged.journal.stocks.map { ($0.id, $0) })
        for (id, quote) in local.feeds.market {
            guard let stock = companies[id], stock.code == quote.code, stock.currency == quote.currency,
                  stock.market == quote.market, quote.asOf >= (copy.feeds.market[id]?.asOf ?? "") else { continue }
            copy.feeds.market[id] = quote
        }
        copy.feeds.asOf = local.feeds.asOf ?? copy.feeds.asOf
        copy.feeds.historical = local.feeds.historical
        copy.feeds.funds = local.feeds.funds
        copy.feeds.valuations = local.feeds.valuations
        copy.feeds.rates = local.feeds.rates ?? copy.feeds.rates
        if local.sameInvestmentLedger(as: merged) {
            copy.feeds.periodDay = local.feeds.periodDay ?? local.feeds.asOf ?? local.day
            copy.feeds.periods = local.feeds.periods
            copy.feeds.curves = local.feeds.curves
        } else {
            copy.feeds.periods = nil
            copy.feeds.curves = nil
        }
        return copy.feeds
    }
}

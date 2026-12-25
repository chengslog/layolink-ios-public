import Foundation

enum LinkMerge {
    // Keep the same coupled editing units as the Windows writer. Never construct
    // an unreviewed fill by combining one user's quantity with another's price.
    static let units = [
        "待办": ["projectId areaId parentId headingId goalStageId order",
               "status completedDate startDate deadline someday repeatRule recurrenceSourceId recurrenceGeneratedAt"],
        "项目": ["headings groupOrder collapsedGroups goal", "areaId order"],
        "标签": ["parentId order"],
        "标的": ["code market currency status hidden endedAt"],
        "记录": ["layoAccount layoFillID type stockId date price quantity fees priceCurrency feesCurrency exchangeRate connectChannel settlementStatus settlementDate actualTurnoverCny actualAmountCny feeSource tradeFx"]
    ]

    static func independentCopy<T: Codable>(_ row: T) -> T? {
        guard var value = try? LinkAPI.object(JSONEncoder().encode(row)) else { return nil }
        value["id"] = UUID().uuidString
        value["blockId"] = nil
        return try? JSONDecoder().decode(T.self, from: LinkAPI.json(value))
    }

    static func fields<T: Codable>(_ group: String, _ base: T, _ mine: T, _ other: T, choice: Reconcile.Choice?) -> T? {
        do {
            func object(_ value: T) throws -> LinkAPI.Object { try LinkAPI.object(JSONEncoder().encode(value)) }
            let a = try object(base), x = try object(mine), y = try object(other)
            var out = y
            var remaining = Set(a.keys).union(x.keys).union(y.keys)
            func differs(_ lhs: LinkAPI.Object, _ rhs: LinkAPI.Object, _ keys: Set<String>) throws -> Bool {
                try LinkAPI.json(lhs.filter { keys.contains($0.key) }) != LinkAPI.json(rhs.filter { keys.contains($0.key) })
            }
            for key in ["updated", "updatedAt"] {
                remaining.remove(key)
                if let l = x[key] as? Int64 { out[key] = max(l, y[key] as? Int64 ?? 0) }
                if let l = x[key] as? String { out[key] = max(l, y[key] as? String ?? "") }
            }
            var groups: [Set<String>] = []
            for unit in units[group] ?? [] {
                let keys = Set(unit.components(separatedBy: " "))
                remaining.subtract(keys)
                groups.append(keys)
            }
            for keys in groups + remaining.map({ Set([$0]) }) {
                guard try differs(x, a, keys), try differs(x, y, keys) else { continue }
                if try differs(y, a, keys) {
                    guard let choice else { return nil }
                    if choice == .remote { continue }
                }
                for key in keys { out[key] = x[key] }
            }
            return try JSONDecoder().decode(T.self, from: LinkAPI.json(out))
        } catch { return nil }
    }

    // The visible snapshot retains the local side. The outgoing diff sees the
    // server side. Both the saved and in-flight anchors keep the common ancestor.
    static func replacing(_ value: Snapshot, frozen: Set<String>, from source: Snapshot) -> Snapshot {
        guard !frozen.isEmpty else { return value }
        func rows<T: Identifiable>(_ group: String, _ current: [T], _ old: [T]) -> [T] where T.ID == String {
            func blocked(_ item: T) -> Bool { frozen.contains(group + "|" + item.id) }
            return current.filter { !blocked($0) } + old.filter(blocked)
        }
        var result = value
        result.things.tasks = rows("待办", value.things.tasks, source.things.tasks)
        result.things.projects = rows("项目", value.things.projects, source.things.projects)
        result.things.areas = rows("区域", value.things.areas, source.things.areas)
        result.things.tags = rows("标签", value.things.tags, source.things.tags)
        result.journal.stocks = rows("标的", value.journal.stocks, source.journal.stocks)
        result.journal.entries = rows("记录", value.journal.entries, source.journal.entries)
        result.journal.plans = rows("计划", value.journal.plans, source.journal.plans)
        result.journal.articles = rows("文章", value.journal.articles, source.journal.articles)
        return result
    }

    // A held deletion may remove a parent still referenced by an unreviewed
    // child. Keep both sides of such references together, without blocking the
    // rest of the library (including other tasks under an unchanged parent).
    static func dependencies(_ local: Snapshot, _ remote: Snapshot, frozen: inout Set<String>) {
        guard !frozen.isEmpty else { return }
        var edges: [String: Set<String>] = [:]
        var missing = Set<String>()
        func compare<T: Identifiable>(_ group: String, _ lhs: [T], _ rhs: [T]) where T.ID == String {
            let diff = Set(lhs.map(\.id)).symmetricDifference(rhs.map(\.id))
            missing.formUnion(diff.map { group + "|" + $0 })
        }
        compare("待办", local.things.tasks, remote.things.tasks)
        compare("项目", local.things.projects, remote.things.projects)
        compare("区域", local.things.areas, remote.things.areas)
        compare("标签", local.things.tags, remote.things.tags)
        compare("标的", local.journal.stocks, remote.journal.stocks)
        func depend(_ row: String, _ parent: String, _ id: String?, coupled: Bool = false) {
            guard let id else { return }
            let key = parent + "|" + id
            guard missing.contains(key) || coupled else { return }
            edges[key, default: []].insert(row)
            if missing.contains(key) { edges[row, default: []].insert(key) }
        }
        for value in [local, remote] {
            for task in value.things.tasks {
                let row = "待办|" + task.id
                depend(row, "待办", task.parentId)
                depend(row, "待办", task.recurrenceSourceId, coupled: true)
                depend(row, "项目", task.projectId, coupled: task.headingId != nil || task.goalStageId != nil)
                depend(row, "区域", task.areaId)
                for tag in task.tags ?? [] { depend(row, "标签", tag) }
            }
            for item in value.things.projects { depend("项目|" + item.id, "区域", item.areaId) }
            for item in value.things.tags { depend("标签|" + item.id, "标签", item.parentId) }
            for item in value.journal.entries { depend("记录|" + item.id, "标的", item.stockId) }
            for item in value.journal.articles { depend("文章|" + item.id, "标的", item.stockId) }
            for item in value.journal.plans { depend("计划|" + item.id, "标的", item.stockId) }
        }
        var queue = Array(frozen)
        while let key = queue.popLast() {
            for row in edges[key] ?? [] where frozen.insert(row).inserted { queue.append(row) }
        }
        if frozen.contains(where: { $0.hasPrefix("标的|") && missing.contains($0) }) { frozen.insert("order") }
    }

    struct Fill: Hashable {
        let market: String, code: String, side: String, date: String
        let price: Double, quantity: Double
        let account: String, fillID: String
        init?(_ row: Record, _ stocks: [String: Company]) {
            guard let id = row.stockId, let side = row.type, ["buy", "sell"].contains(side),
                  let date = row.date, let price = row.price, price > 0,
                  let quantity = row.quantity, quantity > 0 else { return nil }
            market = stocks[id]?.market ?? ""
            code = stocks[id]?.code ?? id
            account = row.tradingAccount
            fillID = row.layoFillID?.trimmed ?? ""
            self.side = side
            self.date = String(date.prefix(10))
            self.price = price
            self.quantity = quantity
        }
        var title: String { "\(account) · \(code) · \(date) · \(side == "buy" ? "买入" : "卖出") \(quantity) × \(price)" }
    }

    // Identity is only partially known on older writers. Missing fields are
    // never wildcards in Hashable equality. Compare candidate pairs explicitly.
    static func incompletePair(_ a: Fill, _ b: Fill) -> Bool {
        guard a.market == b.market, a.code == b.code, a.date == b.date,
              a.account == b.account || a.account == LedgerAccount.legacy || b.account == LedgerAccount.legacy,
              (a.account == LedgerAccount.legacy) != (b.account == LedgerAccount.legacy)
                || a.fillID.isEmpty != b.fillID.isEmpty else { return false }
        if !a.fillID.isEmpty && !b.fillID.isEmpty { return a.fillID == b.fillID }
        return a.side == b.side && a.price == b.price && a.quantity == b.quantity
    }
    static func tradeLabel(_ r: Record) -> String {
        let values = [r.tradingAccount, r.layoFillID ?? "无成交编号", r.displayDate,
                      r.direction, TransactionForm.text(r.quantity) + " × " + TransactionForm.text(r.price),
                      "费用 " + TransactionForm.text(r.fees),r.id]
        return values.joined(separator:" · ")
    }
    static func reviewTrades(_ base: Snapshot, _ local: Snapshot, _ remote: Snapshot, merged: inout Snapshot,
                             merge: inout Reconcile, frozen: inout Set<String>) {
        let known = Set(base.journal.entries.map(\.id))
        let here = Set(local.journal.entries.map(\.id))
        let there = Set(remote.journal.entries.map(\.id))
        let stocks = Dictionary(uniqueKeysWithValues: local.journal.stocks.map { ($0.id, $0) })
        let others = Dictionary(uniqueKeysWithValues: remote.journal.stocks.map { ($0.id, $0) })
        var groups: [Fill: [Record]] = [:]
        var hide = Set<String>()
        let originals = Dictionary(uniqueKeysWithValues:base.journal.entries.map { ($0.id,$0) })
        let left = Dictionary(uniqueKeysWithValues:local.journal.entries.map { ($0.id,$0) })
        let right = Dictionary(uniqueKeysWithValues:remote.journal.entries.map { ($0.id,$0) })
        var available = Set(merged.journal.entries.map(\.id))
        for i in merged.journal.entries.indices {
            let row = merged.journal.entries[i]
            guard row.isTrade, let a = left[row.id], let b = right[row.id] else { continue }
            let prior = originals[row.id]
            let lostAccount = (a.layoAccount == nil) != (b.layoAccount == nil) && (prior == nil || prior?.layoAccount != nil)
            let lostNumber = (a.layoFillID == nil) != (b.layoFillID == nil) && (prior == nil || prior?.layoFillID != nil)
            guard lostAccount || lostNumber else { continue }
            let key = "记录|" + row.id
            merge.conflicts.removeAll { $0.id == key }
            // Never infer an account from free text or combine versions. A deficient
            // side can only recover the complete prior version, explicitly labelled.
            func candidate(_ r: Record) -> Record {
                if (lostAccount && r.layoAccount == nil) || (lostNumber && r.layoFillID == nil) {
                    return prior ?? (r == a ? b : a)
                }
                return r
            }
            let mine = candidate(a), theirs = candidate(b)
            func label(_ value: Record, _ selected: Record) -> String {
                value == selected ? tradeLabel(value) : "缺少账户或编号，改用完整版本 " + tradeLabel(selected)
            }
            if let answer = merge.answers[key] {
                merged.journal.entries[i] = answer == .local ? mine : theirs
                frozen.remove(key)
            } else {
                merge.conflicts.append(.init(id:key,title:"成交身份缺失 · " + row.headline,group:"成交身份",
                    local:label(a,mine),remote:label(b,theirs),containsTrade:true))
                frozen.insert(key)
                merged.journal.entries[i] = a
            }
        }
        let incoming = remote.journal.entries.compactMap { row -> (Record,Fill)? in
            guard let key = Fill(row,others) else { return nil }
            return (row,key)
        }
        let byDay = Dictionary(grouping:incoming,by:{ [$0.1.market,$0.1.code,$0.1.date] })
        for row in local.journal.entries where available.contains(row.id) {
            guard let mark = Fill(row,stocks) else { continue }
            for (other,match) in byDay[[mark.market,mark.code,mark.date]] ?? [] {
                guard available.contains(row.id), row.id != other.id, available.contains(other.id),
                      (!here.contains(other.id) || !there.contains(row.id)),
                      (!known.contains(row.id) || !known.contains(other.id)),
                      incompletePair(mark,match) else { continue }
                let key = "缺号|" + row.id + "|" + other.id
                switch merge.answers[key] {
                case .local: hide.insert(other.id); available.remove(other.id)
                case .remote: hide.insert(row.id); available.remove(row.id)
                case nil:
                    merge.conflicts.append(.init(id:key,title:"账户或编号缺失 · " + mark.code + " · 同笔仅保留一版，若确为两笔请先补全标识",
                        group:"成交身份",local:tradeLabel(row),remote:tradeLabel(other),containsTrade:true))
                    frozen.insert("记录|" + row.id)
                    frozen.insert("记录|" + other.id)
                    if !here.contains(other.id) { hide.insert(other.id) }
                }
            }
        }
        for row in remote.journal.entries {
            if let key = Fill(row, others) { groups[key, default: []].append(row) }
        }
        for row in local.journal.entries where !known.contains(row.id) && !there.contains(row.id) {
            guard let key = Fill(row, stocks), let matches = groups[key] else { continue }
            let id = "成交|" + row.id
            switch merge.answers[id] {
            case .local: break // A genuine additional fill.
            case .remote: hide.insert(row.id)
            case nil:
                merge.conflicts.append(.init(id: id, title: "疑似重复 · " + key.title, group: "成交复核",
                    local: row.id, remote: matches.map(\.id).joined(separator: "、"), containsTrade: true))
                frozen.insert("记录|" + row.id)
                for other in matches where !here.contains(other.id) {
                    frozen.insert("记录|" + other.id)
                    hide.insert(other.id)
                }
            }
        }
        // A legacy client may have committed a second ID even after the first
        // was accepted. Explicitly review the incoming copy before booking it.
        for (key, rows) in groups where rows.count > 1 {
            guard let first = rows.first(where: { here.contains($0.id) }) ?? rows.first else { continue }
            for row in rows where row.id != first.id && !here.contains(row.id) && !known.contains(row.id) {
                let id = "来账|" + row.id
                switch merge.answers[id] {
                case .remote: break
                case .local: hide.insert(row.id)
                case nil:
                    merge.conflicts.append(.init(id: id, title: "NAS 相似成交 · " + key.title, group: "来账复核",
                        local: first.id, remote: row.id, containsTrade: true))
                    frozen.insert("记录|" + row.id)
                    hide.insert(row.id)
                }
            }
        }
        merged.journal.entries.removeAll { hide.contains($0.id) }
    }
}

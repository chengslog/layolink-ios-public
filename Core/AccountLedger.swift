import Foundation

/// A presentation grouping only. Preserve every ledger entry and its original kind for export and reconciliation.
struct LedgerOperation: Identifiable, Equatable {
    let debitOrSingle: CashFlow
    let credit: CashFlow?
    var id: String { debitOrSingle.id }
    var kind: String {
        switch debitOrSingle.kind {
        case "费用", "支出": return "费用"
        case "兑换": return "换汇"
        default: return debitOrSingle.kind
        }
    }

    static func grouped(_ flows: [CashFlow]) -> [LedgerOperation] {
        let pairs = Dictionary(grouping: flows.filter { $0.pairID?.nonempty != nil }, by: { $0.pairID ?? "" })
        var shown = Set<String>()
        return flows.compactMap { flow in
            guard let key = flow.pairID, let legs = pairs[key], legs.count == 2,
                  ["转账", "兑换"].contains(flow.kind), legs[0].kind == legs[1].kind, legs[0].date == legs[1].date,
                  let debit = legs.first(where: { $0.amount < 0 }), let credit = legs.first(where: { $0.amount > 0 }) else {
                // Legacy/malformed pairs stay visible as independent, signed entries.
                return LedgerOperation(debitOrSingle: flow, credit: nil)
            }
            guard shown.insert(key).inserted else { return nil }
            return LedgerOperation(debitOrSingle: debit, credit: credit)
        }
    }
}

enum LedgerAccount {
    static let legacy = "未分配"
    static func checked(_ raw: String?) throws -> String? {
        guard let value = raw?.nonempty else { return nil }
        guard value != legacy, value.count <= 64, value.rangeOfCharacter(from:.controlCharacters) == nil else {
            throw ChaoXiError.invalid("账户请用 1 至 64 字的别名，未分配为保留名称。")
        }
        return value
    }
}
extension Record {
    var tradingAccount: String { layoAccount?.nonempty ?? LedgerAccount.legacy }
    // Old assistant builds wrote a description only. Never silently reassign a historical fill.
    var suggestedAccount: String? {
        guard isTrade, layoAccount == nil, let first = body?.components(separatedBy:"\n").first,
              first.hasPrefix("账户 ") else { return nil }
        let parts = first.dropFirst(3).components(separatedBy:" · ")
        guard parts.count == 2, ["已成交","部分成交"].contains(parts[1]) else { return nil }
        return try? LedgerAccount.checked(parts[0])
    }
    func sameExecution(as other: Record) -> Bool {
        guard isTrade, other.isTrade, tradingAccount == other.tradingAccount else { return false }
        if let a = layoFillID?.nonempty, let b = other.layoFillID?.nonempty {
            return date == other.date && a == b
        }
        return stockId == other.stockId && date == other.date && type == other.type
            && quantity == other.quantity && price == other.price
    }
}

struct AccountAnchor: Codable, Equatable {
    var date: String
    var confirmed: Double
    var movements: Double
}
struct AccountStatement {
    var account: String
    var positions: [(Company,Position)] = []
    var movements: [String:Double] = [:]
    var balances: [String:Double] = [:]
    var pending = 0
    var marketCNY: Double? = 0
    var realizedCNY: Double? = 0
    var costCNY: Double? = 0
}
extension Workspace {
    var ledgerAccounts: [String] {
        Set((local.accountProfiles ?? [:]).keys).union(allRecords.filter(\.isTrade).map(\.tradingAccount) +
            (local.fundsLog ?? []).map { $0.account?.nonempty ?? LedgerAccount.legacy }
            + (local.accountAnchors ?? [:]).keys.map { $0 }).sorted()
    }
    func statement(_ name: String, through date: String) throws -> AccountStatement {
        var result = AccountStatement(account:name)
        let fills = allRecords.filter { $0.isTrade && $0.tradingAccount == name && $0.displayDate <= date }
        let replaced = replacedArchives()
        for company in allCompanies where replaced[company.id] == nil {
            let trades = fills.filter { $0.stockId == company.id }
            guard !trades.isEmpty else { continue }
            let p = try Position.calculate(stock:company,entries:trades,quote:quote(company.id),
                rate:weightedRate(company,trades:trades,day:date))
            result.positions.append((company,p))
            result.marketCNY = Position.sum(result.marketCNY,p.marketCNY)
            result.realizedCNY = Position.sum(result.realizedCNY,p.realizedCNY)
            result.costCNY = Position.sum(result.costCNY,p.costCNY)
            for row in trades where row.openingBalance != true {
                let money = try row.amounts(currency:company.currency)
                guard !row.isPending, let fee = row.fees else { result.pending += 1; continue }
                let sign = row.type == "buy" ? -1.0 : 1.0
                if row.connectChannel != nil || row.actualAmountCny != nil || row.actualTurnoverCny != nil {
                    guard let net = money.netCNY else { result.pending += 1; continue }
                    result.movements["CNY",default:0] += sign * net
                } else {
                    result.movements[company.currency,default:0] += sign * money.gross
                    result.movements[row.feesCurrency ?? company.currency,default:0] -= fee
                }
            }
        }
        for flow in local.fundsLog ?? [] where (flow.account?.nonempty ?? LedgerAccount.legacy) == name && flow.date <= date {
            result.movements[flow.currency,default:0] += flow.amount
        }
        if result.pending == 0 {
            for (currency,anchor) in local.accountAnchors?[name] ?? [:] where anchor.date <= date {
                let balance = anchor.confirmed + (result.movements[currency] ?? 0) - anchor.movements
                guard balance.isFinite, abs(balance) <= 9e15 else { throw ChaoXiError.invalid("账户金额超限。") }
                result.balances[currency] = balance
            }
        }
        return result
    }
    mutating func reconcileAccount(_ name: String, currency: String, amount: Double, on day: DayBoundary) throws {
        guard let key = try LedgerAccount.checked(name), currency.range(of:"^[A-Z]{3}$",options:.regularExpression) != nil,
              amount.isFinite, abs(amount) <= 9e15 else { throw ChaoXiError.invalid("请核对账户、三位币种和对账余额。") }
        let row = try statement(key,through:day.iso)
        guard row.pending == 0 else { throw ChaoXiError.invalid("有未交割交易，请补齐后再对账。") }
        if local.accountAnchors == nil { local.accountAnchors = [:] }
        local.accountAnchors?[key,default:[:]][currency] = AccountAnchor(date:day.iso,confirmed:amount,movements:row.movements[currency] ?? 0)
    }

    // One atomic migration for a stock, including unopened/closed lots and their sales.
    mutating func assignLegacy(stock: String, account: String) throws {
        guard let name = try LedgerAccount.checked(account), company(stock)?.visibleName != nil else {
            throw ChaoXiError.invalid("请选择标的与账户。")
        }
        let old = allRecords.filter { $0.isTrade && $0.stockId == stock && $0.tradingAccount == LedgerAccount.legacy }
        guard !old.isEmpty else { throw ChaoXiError.invalid("该标的没有未分配成交。") }
        let ids = Set(old.map(\.id))
        var copy = self
        let stamp = ISO8601DateFormatter().string(from:Date())
        func mark(_ rows: inout [Record]) {
            for i in rows.indices where rows[i].isTrade && ids.contains(rows[i].id) {
                rows[i].layoAccount = name
                rows[i].updatedAt = stamp
            }
        }
        mark(&copy.local.records)
        mark(&copy.sample.journal.entries)
        _ = try copy.position(stock)
        try copy.materialized().validateLedgerIdentity()
        self = copy
    }
}

extension Snapshot {
    func validateLedgerIdentity() throws {
        let trades = journal.entries.filter(\.isTrade)
        var executions = Set<[String]>()
        for fill in trades {
            if let account = fill.layoAccount {
                guard try LedgerAccount.checked(account) == account else { throw ChaoXiError.invalid("账户名称有误。") }
            }
            if let id = fill.layoFillID {
                guard !id.isEmpty, id.count <= 128, executions.insert([fill.tradingAccount,fill.displayDate,id]).inserted else {
                    throw ChaoXiError.invalid("同一账户有重复成交编号，请核对两端记录。")
                }
            }
        }
        let byStock = Dictionary(grouping:trades,by:{ $0.stockId ?? "" })
        for fill in trades where fill.layoAssistant == true {
            if (byStock[fill.stockId ?? ""] ?? []).contains(where:{ $0.id != fill.id && fill.sameExecution(as:$0) }) {
                throw ChaoXiError.invalid("两端存在疑似重复成交，请核对编号后同步。")
            }
        }
    }
    func validateConcurrentChanges(base: Snapshot, local: Snapshot, remote: Snapshot) throws {
        try validateLedgerIdentity()
        let before = Set(base.things.tasks.map(\.id))
        let localIDs = Set(local.things.tasks.map(\.id)).subtracting(before)
        let remoteIDs = Set(remote.things.tasks.map(\.id)).subtracting(before)
        let active = things.tasks.filter { !$0.done && $0.parentId == nil }
        let left = active.filter { localIDs.contains($0.id) && !remoteIDs.contains($0.id) }
        let right = active.filter { remoteIDs.contains($0.id) && !localIDs.contains($0.id) }
        for task in left where right.contains(where: {
            ($0.layoAssistant == true || task.layoAssistant == true) && $0.title.trimmed == task.title.trimmed
                && $0.projectId == task.projectId && $0.startDate == task.startDate
        }) { throw ChaoXiError.invalid("两端同时添加同一待办，请先核对重复项。") }
        let baseNotes = Set((base.journal.entries + base.journal.articles).map(\.key))
        let localNotes = Set((local.journal.entries + local.journal.articles).map(\.key)).subtracting(baseNotes)
        let remoteNotes = Set((remote.journal.entries + remote.journal.articles).map(\.key)).subtracting(baseNotes)
        let notes = (journal.entries + journal.articles).filter { !$0.isTrade }
        for note in notes where localNotes.contains(note.key) && !remoteNotes.contains(note.key) {
            guard !notes.contains(where:{ other in
                remoteNotes.contains(other.key) && !localNotes.contains(other.key)
                    && (note.layoAssistant == true || other.layoAssistant == true)
                    && note.stockId == other.stockId && note.title == other.title && note.body == other.body
            }) else { throw ChaoXiError.invalid("两端新增了同一篇手记，请先核对并移除重复项。") }
        }
        let original = Dictionary(uniqueKeysWithValues:base.journal.entries.map { ($0.id,$0) })
        for row in journal.entries where row.isTrade {
            if let prior = original[row.id], (prior.layoAccount != nil && row.layoAccount == nil)
                || (prior.layoFillID != nil && row.layoFillID == nil) {
                throw ChaoXiError.invalid("对端丢失了交易账户或成交编号，已停止合并。")
            }
        }
    }
}

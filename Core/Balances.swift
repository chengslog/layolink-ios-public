import Foundation

/// A user-reconciled cash balance is independent of the dedicated reserve.
/// Corrections to historical trades and incoming changes use exactly one delta.
struct CashBaseline: Codable, Equatable {
    var cash: Double
    var flows: Double
    var excluded: Set<String>
    var settledMovements: Set<String>
    var scope: [String: String]
}

extension Workspace {
    private struct TradeIdentity: Hashable {
        let kind: String
        let date: String
        let price: Double
        let quantity: Double
    }
    func replacedArchives() -> [String: String] {
        let directory = allCompanies
        guard directory.contains(where: { $0.hidden == true }) else { return [:] }
        let byStock = Dictionary(grouping: allRecords.filter(\.isTrade), by: { $0.stockId ?? "" })
        func fingerprint(_ buyer: Company) -> [TradeIdentity: Int] {
            var counts: [TradeIdentity: Int] = [:]
            for item in byStock[buyer.id] ?? [] {
                guard let date = item.date, let p = item.price, let n = item.quantity else { return [:] }
                let key = TradeIdentity(kind: item.type ?? "", date: date, price: p, quantity: n)
                counts[key, default: 0] += 1
            }
            return counts
        }
        var hidden: [String: String] = [:]
        for old in directory where old.hidden == true {
            let prior = fingerprint(old)
            guard let created = old.createdAt, !prior.isEmpty else { continue }
            let options = directory.filter { s in
                guard s.hidden != true, s.market == old.market, s.code == old.code, s.currency == old.currency,
                    let born = s.createdAt, born > created
                else { return false }
                let current = fingerprint(s)
                return prior.allSatisfy { current[$0.key, default: 0] >= $0.value }
            }
            if options.count == 1 { hidden[old.id] = options[0].id }
        }
        return hidden
    }
    private static func roundedCash(_ n: Double) -> Double { (n * 100).rounded() / 100 }
    private func settled(excluding: Set<String>, replaced: [String: String]) -> (
        net: Double, unsettled: Set<String>
    ) {
        var pending = Set<String>()
        var sum = 0.0
        let map = Dictionary(uniqueKeysWithValues: allCompanies.map { ($0.id, $0.currency) })
        for trade in allRecords where trade.isTrade && trade.openingBalance != true && !excluding.contains(trade.id) {
            let id = trade.stockId ?? ""
            if replaced[id] != nil { continue }
            guard let currency = map[id], let value = try? trade.amounts(currency: currency),
                let cny = value.netCNY,
                !trade.isPending || trade.actualAmountCny != nil
            else {
                pending.insert(trade.id)
                continue
            }
            sum += Self.roundedCash(cny) * (trade.type == "sell" ? 1 : -1)
        }
        return (Self.roundedCash(sum), pending)
    }
    func makeBaseline(_ amount: Double) -> CashBaseline {
        let scope = replacedArchives()
        let entries = settled(excluding: [], replaced: scope)
        return CashBaseline(
            cash: Self.roundedCash(amount), flows: entries.net, excluded: entries.unsettled,
            settledMovements: Set((local.fundsLog ?? []).map(\.id)), scope: scope)
    }
    mutating func captureOpeningBalance() {
        if local.cashBaseline == nil, let funds = sample.feeds.funds, let rate = exchange(funds.currency) {
            local.cashBaseline = makeBaseline(funds.cash * rate)
            local.cashBaseline?.settledMovements = []
        }
    }
    func currentCash() -> Double? {
        let base = local.cashBaseline
        var amount: Double
        if let base {
            let scope = replacedArchives()
            guard base.scope == scope else { return nil }
            let total = settled(excluding: base.excluded, replaced: scope)
            guard total.unsettled.isEmpty else { return nil }
            amount = base.cash + total.net - base.flows
        } else {
            guard let funds = sample.feeds.funds, let rate = exchange(funds.currency) else { return nil }
            amount = funds.cash * rate
        }
        for flow in local.fundsLog ?? [] where base?.settledMovements.contains(flow.id) != true {
            guard let rate = exchange(flow.currency) else { return nil }
            amount += Self.roundedCash(flow.amount * rate)
        }
        guard amount.isFinite, abs(amount) < 9e15 else { return nil }
        return Self.roundedCash(amount)
    }
}

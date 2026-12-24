import Foundation

extension Workspace {
    // These are private demo notes. This module does not contact a broker or price feed.
    @discardableResult
    mutating func addTrade(companyID: String, isBuy: Bool, price: Double, quantity: Int, date: Date) throws
        -> String
    {
        guard let stock = company(companyID), price.isFinite, price > 0, price <= 1_000_000_000,
            quantity > 0, quantity <= 1_000_000_000
        else {
            throw ChaoXiError.invalid("请输入有效的成交价和数量。")
        }
        let note = Record(
            id: UUID().uuidString, stockId: companyID, type: isBuy ? "buy" : "sell",
            title: "", body: nil,
            date: DayBoundary.iso(date), createdAt: ISO8601DateFormatter().string(from: Date()),
            price: price, quantity: Double(quantity), priceCurrency: stock.currency, settlementStatus: "pending")
        local.records.insert(note, at: 0)
        return note.key
    }

    @discardableResult
    mutating func addArticle(companyID: String, title: String, text: String, now: Date) throws -> String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, company(companyID) != nil else { throw ChaoXiError.invalid("请填写标题并选择公司。") }
        let article = Record(
            id: UUID().uuidString, stockId: companyID, type: nil, title: name, body: text,
            date: DayBoundary.iso(now), createdAt: ISO8601DateFormatter().string(from: now))
        local.records.insert(article, at: 0)
        return article.key
    }
}

extension Workspace {
    // Use only the bundled, settled CNY example. Local notes never affect the sample return graph.
    var exampleRealizedCNY: Decimal? {
        var result: Decimal = 0
        let trades = sample.journal.entries.filter { $0.section == .trades }
        guard !trades.isEmpty, trades.allSatisfy({ $0.stockId != nil }) else { return nil }
        for company in sample.journal.stocks {
            let rows = trades.filter { $0.stockId == company.id }.sorted {
                $0.displayDate == $1.displayDate ? $0.createdAt < $1.createdAt : $0.displayDate < $1.displayDate
            }
            var balance: Decimal = 0
            var basis: Decimal = 0
            for row in rows {
                guard row.priceCurrency == "CNY", company.currency == "CNY",
                    row.settlementStatus == "complete",
                    let money = row.price, let count = row.quantity, let paid = row.fees,
                    money > 0, count > 0, paid >= 0,
                    let price = Decimal(string: String(money)), let quantity = Decimal(string: String(count)),
                    let fees = Decimal(string: String(paid))
                else { return nil }
                if row.type == "buy" {
                    balance += quantity
                    basis += price * quantity + fees
                } else {
                    guard quantity <= balance else { return nil }
                    let partial = (basis / balance) * quantity
                    result += price * quantity - fees - partial
                    basis -= partial
                    balance -= quantity
                    if balance == 0 { basis = 0 }
                }
            }
        }
        return result
    }
}

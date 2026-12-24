import Foundation

/// Keep the decimal strings while the user types. Never round a fee, currency rate or
/// quantity merely because a form was opened and saved without changing that field.
struct TransactionForm: Codable, Equatable {
    var row: Record
    var price: String
    var units: String
    var fee: String
    var feeCurrency: String
    var rate: String
    var turnover: String
    var net: String
    var pending: Bool
    var baseCode: String?
    var oldType: String?
    var oldDay: String?
    // Absent on prior drafts and manual entries. A missing direction must never turn into an article.
    private(set) var needsDirection: Bool?
    mutating func applyTradeSuggestion(_ suggestion: AssistantAnswer) {
        guard row.isTrade, suggestion.action == "trade" else { return }
        let side = suggestion.tradeSide
        row.type = side == "buy" || side == "sell" ? side : nil
        needsDirection = row.type == nil
        oldType = row.type
    }
    mutating func chooseDirection(_ side: String) {
        guard side == "buy" || side == "sell" else { return }
        row.type = side
        needsDirection = nil
    }
    var hasContent: Bool {
        row.title.nonempty != nil || row.body?.nonempty != nil || row.url?.nonempty != nil
            || row.note?.nonempty != nil || row.author?.nonempty != nil || row.source?.nonempty != nil
            || [price, units, fee, rate, net, turnover].contains { $0.nonempty != nil }
    }
    init(_ row: Record) {
        self.row = row
        price = Self.text(row.price)
        units = Self.text(row.quantity)
        fee = row.pendingFees ? "" : Self.text(row.fees)
        feeCurrency = row.feesCurrency ?? row.priceCurrency ?? ""
        rate = Self.text(row.exchangeRate ?? row.tradeFx?.rateToCny)
        turnover = Self.text(row.actualTurnoverCny)
        net = Self.text(row.actualAmountCny)
        pending = row.pendingFees
        baseCode = row.stockId
        oldType = row.type
        oldDay = row.date
    }
    static func text(_ value: Double?) -> String {
        guard let value else { return "" }
        var text = String(value)
        if text.hasSuffix(".0") { text.removeLast(2) }
        return text
    }
    mutating func useReference(_ value: PublicMarket.Rate) throws {
        guard let day = row.date, row.connectChannel == nil, let req = DayBoundary.stamp(day),
            let observed = DayBoundary.stamp(value.date),
            value.base == "CNY", ["HKD", "USD"].contains(value.quote), value.inverse.isFinite,
            value.inverse > 0, value.inverse <= 1000, (0...7 * DayBoundary.dayLength).contains(req - observed)
        else { throw ChaoXiError.invalid("请核对日期、币种和成交渠道。") }
        rate = Self.text(value.inverse)
        row.exchangeRate = value.inverse
        row.tradeFx = Record.TradeFx(
            currency: value.quote, date: value.date, requestedDate: day,
            rateToCny: value.inverse, source: "Frankfurter 日参考汇率")
        baseCode = row.stockId
        oldDay = day
        oldType = row.type
    }
    mutating func clearSettlement() {
        feeCurrency = ""
        rate = ""
        turnover = ""
        net = ""
        pending = false
        row.connectChannel = nil
        row.settlementDate = nil
        row.tradeFx = nil
        row.exchangeRate = nil
        row.actualTurnoverCny = nil
        row.actualAmountCny = nil
    }
    static func amount(_ raw: String, label: String) throws -> Double? {
        let normal = raw.trimmed.replacingOccurrences(of: "。", with: ".").replacingOccurrences(of: "−", with: "-")
        guard !normal.isEmpty else { return nil }
        guard normal.utf8.count < 50,
            normal.range(
                of: "^-?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]{1,3})?$", options: .regularExpression)
                != nil,
            let value = Double(normal), value.isFinite, abs(value) < 9_007_199_254_740_991
        else {
            throw ChaoXiError.invalid("请核对" + label + "。")
        }
        return value
    }
    static func number(_ raw: String, label: String) throws -> Double {
        guard let value = try amount(raw, label: label) else { throw ChaoXiError.invalid("请填写" + label + "。") }
        return value
    }
    func final(stock: Company?) throws -> Record {
        var result = row
        guard needsDirection != true else { throw ChaoXiError.invalid("请先选择买入或卖出。") }
        guard row.isTrade else { return row }
        guard let stock, stock.id == row.stockId else { throw ChaoXiError.invalid("请选择交易标的。") }
        result.price = try Self.number(price, label: "成交价")
        result.quantity = try Self.number(units, label: "数量")
        result.priceCurrency = stock.currency
        result.fees = pending ? nil : try Self.number(fee, label: "费用")
        result.feesCurrency = feeCurrency.nonempty ?? stock.currency
        if pending && row.connectChannel == nil { throw ChaoXiError.invalid("请选择港股通渠道。") }
        result.feeSource = pending ? "pending" : "manual"
        let fx = try Self.amount(rate, label: "成交日汇率")
        if stock.currency == "CNY" {
            result.connectChannel = nil
            result.tradeFx = nil
            result.exchangeRate = nil
            result.actualAmountCny = nil
            result.actualTurnoverCny = nil
            result.feesCurrency = "CNY"
        } else {
            if let saved = row.tradeFx, saved.source == "Frankfurter 日参考汇率", fx == saved.rateToCny,
                row.date != saved.requestedDate || stock.currency != saved.currency || row.connectChannel != nil
            {
                throw ChaoXiError.invalid("成交信息有变化，请重新查询汇率或填写实际交割汇率。")
            }
            if let saved = row.tradeFx, fx == saved.rateToCny, stock.id == baseCode,
                oldType == row.type || saved.source == "Frankfurter 日参考汇率", oldDay == row.date,
                saved.channel == nil || saved.channel == row.connectChannel
            {
                result.tradeFx = saved
            } else {
                result.tradeFx = nil
                if let fx, let day = row.date {
                    result.tradeFx = Record.TradeFx(
                        currency: stock.currency, date: day, requestedDate: day, rateToCny: fx, source: "手动填写",
                        channel: row.connectChannel, side: row.type)
                }
                result.exchangeRate = fx
            }
            result.actualTurnoverCny = try Self.amount(turnover, label: "实际成交金额")
            result.actualAmountCny = try Self.amount(net, label: "实际发生金额")
        }
        let unresolved =
            stock.currency == "HKD" && row.connectChannel != nil && fx == nil && result.actualAmountCny == nil
            && result.actualTurnoverCny == nil
        result.settlementStatus = pending || unresolved ? "pending" : "complete"
        return result
    }
}

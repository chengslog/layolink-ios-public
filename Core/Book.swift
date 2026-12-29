import Foundation

struct TradeAmounts: Equatable {
    let gross: Double
    let fee: Double?
    let grossCNY: Double?
    let netCNY: Double?
    let feeCNY: Double?
    let rate: Double?
}

extension Record {
    var isTrade: Bool { type == "buy" || type == "sell" }
    var direction: String { type == "buy" ? "买入" : "卖出" }
    var pendingFees: Bool {
        feeSource == "pending" || (settlementStatus == "pending" && (fees == nil || feeSource == "rule"))
    }
    var isPending: Bool { pendingFees || settlementStatus == "pending" }
    var channelName: String {
        switch connectChannel {
        case "sh": return "沪市港股通"
        case "sz": return "深市港股通"
        default: return "普通交易"
        }
    }
    var headline: String {
        if !title.trimmed.isEmpty { return title }
        if isTrade { return direction + " " + String(format: "%g", quantity ?? 0) + " 股" }
        return String((body ?? "").prefix(40))
    }
    var historicalRate: Double? {
        if priceCurrency == "CNY" { return 1 }
        if let fx = tradeFx {
            guard fx.currency == priceCurrency, fx.requestedDate == date, fx.rateToCny > 0, fx.rateToCny <= 1000,
                !fx.source.trimmed.isEmpty, let start = DayBoundary.stamp(fx.date),
                let end = DayBoundary.stamp(fx.requestedDate),
                (0...7 * DayBoundary.dayLength).contains(end - start),
                fx.channel == nil || fx.channel == connectChannel, fx.side == nil || fx.side == type
            else { return nil }
            if fx.kind == "settlement"
                && (start != end || fx.channel == nil || fx.rateSide != (type == "buy" ? "sell" : "buy"))
            {
                return nil
            }
            if isPending && priceCurrency == "HKD"
                && (start != end || !(["手动填写", "用户提供", "交割单金额推算"].contains(fx.source) || fx.kind == "settlement"))
            {
                return nil
            }
            return fx.rateToCny
        }
        guard let value = exchangeRate, value.isFinite, value > 0, value <= 1000 else { return nil }
        return value
    }
    func amounts(currency: String) throws -> TradeAmounts {
        let maxAmount = 9_007_199_254_740_991.0
        guard isTrade, let price, let quantity, price > 0, quantity > 0,
            (price * quantity).isFinite, price * quantity <= maxAmount, price * quantity > 0,
            let date, DayBoundary.stamp(date) != nil
        else { throw ChaoXiError.invalid("请核对成交日期、单价和数量。") }
        if let s = settlementDate, DayBoundary.stamp(s) == nil || s < date {
            throw ChaoXiError.invalid("交收日不能早于成交日。")
        }
        if let s = settlementStatus, !["complete", "pending"].contains(s) { throw ChaoXiError.invalid("结算状态无效。") }
        guard (priceCurrency ?? currency) == currency,
            feesCurrency == nil || feesCurrency == currency || feesCurrency == "CNY"
        else {
            throw ChaoXiError.invalid("费用须为人民币或标的报价币种。")
        }
        if let c = connectChannel, !["sh", "sz"].contains(c) || currency != "HKD" {
            throw ChaoXiError.invalid("请检查港股通渠道。")
        }
        guard
            [fees, actualTurnoverCny, actualAmountCny].compactMap({ $0 }).allSatisfy({
                $0.isFinite && $0 >= 0 && $0 <= maxAmount
            }),
            exchangeRate.map({ $0 > 0 && $0 <= 1000 }) != false, actualTurnoverCny != 0
        else { throw ChaoXiError.invalid("金额或汇率超出范围。") }
        let gross = price * quantity
        let sign: Double = type == "buy" ? 1 : -1
        let inCNY = (feesCurrency ?? currency) == "CNY"
        let known: Double? = pendingFees ? nil : (fees ?? 0)
        var actual = actualTurnoverCny
        if let net = actualAmountCny, let cost = known, inCNY {
            if let actual, abs((actual + sign * cost) - net) > 0.011 {
                throw ChaoXiError.invalid("交割单发生金额与成交金额、费用不相符。")
            }
            actual = actual ?? (net - sign * cost)
            guard (actual ?? 0) > 0 else { throw ChaoXiError.invalid("交割单成交金额必须为正数。") }
        }
        if let actual, currency == "CNY", abs(actual - gross) > 0.011 {
            throw ChaoXiError.invalid("人民币成交金额与单价、数量不符。")
        }
        if let actual, let given = historicalRate, abs(gross * given - actual) > 0.02 {
            throw ChaoXiError.invalid("成交日汇率与实际交割金额不相符。")
        }
        let rate = currency == "CNY" ? 1 : (actual.map { $0 / gross } ?? historicalRate)
        let fee: Double? = known.flatMap { value in
            if currency == "CNY" || !inCNY || value == 0 { return value }
            return rate.map { value / $0 }
        }
        let feeCNY: Double? = known.flatMap { v in inCNY ? v : rate.map { $0 * v } }
        let grossCNY = actual ?? rate.map { $0 * gross }
        let net = actualAmountCny ?? grossCNY.flatMap { v in feeCNY.map { v + sign * $0 } }
        guard [fee, feeCNY, grossCNY, net].compactMap({ $0 }).allSatisfy({ $0.isFinite && abs($0) <= maxAmount })
        else {
            throw ChaoXiError.invalid("折算金额超出范围。")
        }
        return TradeAmounts(gross: gross, fee: fee, grossCNY: grossCNY, netCNY: net, feeCNY: feeCNY, rate: rate)
    }
}

struct Position: Equatable {
    var quantity = 0.0
    var cost: Double? = 0
    var costCNY: Double? = 0
    var cumulativeBuyCNY: Double? = 0
    var realized: Double? = 0
    var realizedCNY: Double? = 0
    var fees: Double? = 0
    var trades = 0
    var pending = 0
    var average: Double? { quantity > 0 ? cost.map { $0 / quantity } : nil }
    var marketValue: Double?
    var marketCNY: Double?
    var floating: Double? { cost.flatMap { c in marketValue.map { $0 - c } } }
    var floatingCNY: Double? { costCNY.flatMap { c in marketCNY.map { $0 - c } } }

    static func sum(_ a: Double?, _ b: Double?) -> Double? {
        guard let a, let b, (a + b).isFinite else { return nil }
        return a + b
    }
    static func calculate(stock: Company, entries: [Record], quote: Quote?, rate: Double?) throws -> Position {
        let groups = Dictionary(grouping:entries.filter { $0.stockId == stock.id && $0.isTrade },by:\.tradingAccount)
        if groups.count > 1 {
            var combined = Position()
            for key in groups.keys.sorted() {
                let p = try calculate(stock:stock,entries:groups[key] ?? [],quote:quote,rate:rate)
                combined.quantity += p.quantity
                combined.trades += p.trades
                combined.pending += p.pending
                combined.fees = sum(combined.fees,p.fees)
                combined.cost = sum(combined.cost,p.cost)
                combined.costCNY = sum(combined.costCNY,p.costCNY)
                combined.cumulativeBuyCNY = sum(combined.cumulativeBuyCNY,p.cumulativeBuyCNY)
                combined.realized = sum(combined.realized,p.realized)
                combined.realizedCNY = sum(combined.realizedCNY,p.realizedCNY)
            }
            combined.marketValue = combined.quantity == 0 ? 0 : quote.map { $0.last * combined.quantity }
            combined.marketCNY = combined.quantity == 0 ? 0 : combined.marketValue.flatMap { value in rate.map { value * $0 } }
            guard [combined.quantity,combined.cost,combined.costCNY,combined.realized,combined.realizedCNY].compactMap({$0})
                .allSatisfy({ $0.isFinite && abs($0) <= 9_007_199_254_740_991 }) else {
                throw ChaoXiError.invalid("账户合计超出可计算范围。")
            }
            return combined
        }
        var book = Position()
        let ordered = entries.filter { $0.stockId == stock.id && $0.isTrade }.sorted { a, b in
            if a.date != b.date { return (a.date ?? "") < (b.date ?? "") }
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.id < b.id
        }
        for row in ordered {
            let money = try row.amounts(currency: stock.currency)
            guard let count = row.quantity else { throw ChaoXiError.invalid("缺少成交数量。") }
            book.trades += 1
            if row.isPending { book.pending += 1 }
            book.fees = sum(book.fees, money.fee)
            if row.type == "buy" {
                book.quantity += count
                book.cost = sum(book.cost, sum(money.gross, money.fee))
                book.costCNY = sum(book.costCNY, money.netCNY)
                book.cumulativeBuyCNY = sum(book.cumulativeBuyCNY, money.netCNY)
            } else {
                let tolerance = max(count, book.quantity) * Double.ulpOfOne * 8
                guard book.quantity > 0, count <= book.quantity + tolerance else {
                    throw ChaoXiError.invalid("\(row.displayDate) 的卖出数量超过当时持仓。请先核对买入记录。")
                }
                let sold = min(count, book.quantity)
                let part = book.cost.map { $0 / book.quantity * sold }
                let cny = book.costCNY.map { $0 / book.quantity * sold }
                book.realized = sum(
                    book.realized, part.flatMap { v in money.fee.map { sold * (row.price ?? 0) - $0 - v } })
                book.realizedCNY = sum(book.realizedCNY, cny.flatMap { v in money.netCNY.map { $0 - v } })
                book.cost = sum(book.cost, part.map { -$0 })
                book.costCNY = sum(book.costCNY, cny.map { -$0 })
                book.quantity -= sold
                if abs(book.quantity) <= tolerance {
                    book.quantity = 0
                    book.cost = 0
                    book.costCNY = 0
                }
            }
            if [book.cost, book.realized, book.costCNY, book.realizedCNY, book.quantity].compactMap({ $0 })
                .contains(where: { !$0.isFinite || abs($0) > 9_007_199_254_740_991 })
            {
                throw ChaoXiError.invalid("持仓或金额超过可计算范围。")
            }
        }
        book.marketValue = book.quantity == 0 ? 0 : quote.map { $0.last * book.quantity }
        book.marketCNY = book.quantity == 0 ? 0 : book.marketValue.flatMap { v in rate.map { $0 * v } }
        return book
    }
}

struct PortfolioSummary {
    var cash: Double?
    var reserve: Double
    var market: Double? = 0
    var gain: Double? = 0
    var floating: Double? = 0
    var heldCost: Double? = 0
    var cumulativeBuy: Double? = 0
    static func percentage(_ amount: Double?, _ basis: Double?) -> Double? {
        guard let amount, let basis, basis > 0, amount.isFinite, basis.isFinite else { return nil }
        let rate = amount / basis * 100
        return rate.isFinite ? rate : nil
    }
    var floatingRate: Double? { pending == 0 ? Self.percentage(floating, heldCost) : nil }
    var totalRate: Double? { pending == 0 ? Self.percentage(Position.sum(gain, floating), cumulativeBuy) : nil }
    var pending = 0
    var investmentTotal: Double? { Position.sum(cash, market) }
    var equity: Double? { Position.sum(investmentTotal, reserve) }
    var available: Double? { cash }
    var allocation: Double? {
        guard let market, let total = investmentTotal, total > 0, let cash, cash >= 0, market >= 0 else {
            return nil
        }
        return 100 * market / total
    }
    var details: [(Company, Position)] = []
}

extension Workspace {
    var allRecords: [Record] {
        (local.records + sample.journal.entries + sample.journal.articles).sorted { a, b in
            if a.displayDate != b.displayDate { return a.displayDate > b.displayDate }
            if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
            return a.key < b.key
        }
    }
    func exchange(_ currency: String) -> Double? {
        if currency == "CNY" { return 1 }
        guard let rate = sample.feeds.rates?[currency], rate.isFinite, rate > 0, rate <= 1000 else { return nil }
        return rate
    }
    func position(_ id: String) throws -> Position {
        guard let c = company(id) else { throw ChaoXiError.invalid("找不到该标的。") }
        let records = allRecords
        return try Position.calculate(stock: c, entries: records, quote: quote(id),
                                      rate: weightedRate(c, trades: records, day: orderingDay.iso))
    }
    func summary() throws -> PortfolioSummary {
        let fund = sample.feeds.funds
        let cash = currentCash()
        var total = PortfolioSummary(
            cash: cash, reserve: fund.flatMap { f in exchange(f.currency).map { $0 * f.reserve } } ?? 0)
        for stock in allCompanies where stock.hidden != true {
            let pos = try position(stock.id)
            if pos.trades == 0 { continue }
            total.details.append((stock, pos))
            total.market = Position.sum(total.market, pos.marketCNY)
            total.heldCost = Position.sum(total.heldCost, pos.costCNY)
            total.cumulativeBuy = Position.sum(total.cumulativeBuy, pos.cumulativeBuyCNY)
            total.gain = Position.sum(total.gain, pos.pending == 0 ? pos.realizedCNY : nil)
            total.floating = Position.sum(total.floating, pos.floatingCNY)
            total.pending += pos.pending
        }
        return total
    }
    func search(_ text: String, section: JournalSection? = nil, owner: String? = nil, maskTrades: Bool? = nil) -> [Record] {
        let term = text.trimmed
        let masked = maskTrades ?? (local.optionsValue.privateFigures || local.optionsValue.useBiometrics)
        let names = Dictionary(uniqueKeysWithValues: allCompanies.filter { $0.hidden != true }.map {
            ($0.id, $0.name + " " + $0.code)
        })
        return allRecords.filter { row in
            if let owner, row.stockId != owner { return false }
            if let section, section != .overview, row.section != section { return false }
            if term.isEmpty { return true }
            var fields: [String?] = [row.displayDate, names[row.stockId ?? ""]]
            if masked && row.hasPrivateFigures {
                fields.append(row.isTrade ? row.direction : "报告复盘")
            } else {
                fields += [row.headline, row.body, row.source, row.author, row.note, row.url]
            }
            return fields.contains { $0?.localizedCaseInsensitiveContains(term) == true }
        }
    }
}

// A display-only choice. Only the four original windows have indices in the feed.
enum ReturnWindow: String, CaseIterable, Identifiable {
    case day = "日", week = "本周", month = "本月", quarter = "本季", year = "本年"
    var id: String { feedIndex.map { String($0) } ?? "day" }
    var feedIndex: Int? {
        switch self {
        case .day: return nil
        case .week: return 0
        case .month: return 1
        case .quarter: return 2
        case .year: return 3
        }
    }
    var title: String { self == .day ? "单日证券盈亏" : rawValue + "收益率" }
    func shifted(_ step: Int) -> Self {
        let items = Self.allCases
        guard let index = items.firstIndex(of: self), items.indices.contains(index + step) else { return self }
        return items[index + step]
    }
}

struct DailyProfit {
    let date: String
    let amount: Double?
    let note: String
    var referenceRate: Double?
}

extension Workspace {
    // Mark opening and remaining shares at the same reference FX. Only trades change
    // the securities cash leg. Deposits, withdrawals, reserves and cash resets do not.
    func dailyProfit(on day: DayBoundary) -> DailyProfit {
        let all = allRecords.filter(\.isTrade)
        let visible = allCompanies.filter { $0.hidden != true }
        let grouped = Dictionary(grouping: all, by: { $0.stockId ?? "" })
        // The preview's tasks move with the clock, but its dated market data does not.
        var session = day
        if sample.source == "preview-only", sample.feeds.asOf == nil, local.anchor - offset < day.start {
            session = DayBoundary(DayBoundary.date(local.anchor - offset))
        }
        let weekday = DayBoundary.calendar.component(.weekday, from: DayBoundary.date(session.start))
        let stamp = session.adding(weekday == 1 ? -2 : weekday == 7 ? -1 : 0)
        let date = DayBoundary.iso(DayBoundary.date(stamp))
        func missing(_ note: String) -> DailyProfit { DailyProfit(date: date, amount: nil, note: note) }
        let invalid = "请核对交易日期和持仓记录"
        guard Set(grouped.keys).isSubset(of: Set(allCompanies.map(\.id))) else { return missing(invalid) }
        var total = 0.0
        var invested = false
        var foreign = false
        for stock in visible {
            guard let trades = grouped[stock.id] else { continue }
            guard trades.allSatisfy({ ($0.date ?? "") <= date }),
                let end = try? Position.calculate(stock: stock, entries: trades, quote: nil, rate: nil)
            else { return missing(invalid) }
            let fills = trades.filter { $0.date == date }
            if end.quantity == 0 && fills.isEmpty { continue }
            invested = true
            let opening: Double
            if fills.isEmpty {
                opening = end.quantity
            } else {
                guard let prior = try? Position.calculate(
                    stock: stock, entries: trades.filter { $0.date != date }, quote: nil, rate: nil)
                else { return missing(invalid) }
                opening = prior.quantity
            }
            for fill in fills {
                guard !fill.isPending, fill.fees != nil || fill.actualAmountCny != nil,
                    let amounts = try? fill.amounts(currency: stock.currency),
                    let net = amounts.netCNY else { return missing("等待成交费用和人民币结算金额确认") }
                total += fill.type == "sell" ? net : -net
            }
            // A same-day round trip is fully determined by the two cash legs.
            if opening == 0 && end.quantity == 0 { continue }
            guard let price = quote(stock.id), price.asOf == date,
                price.change.isFinite, (price.last - price.change).isFinite, price.last - price.change > 0
            else { return missing("等待同一交易日的完整行情") }
            guard let fx = exchange(stock.currency),
                stock.currency == "CNY" || local.optionsValue.rateDate == date
            else { return missing("缺少对应交易日的人民币汇率") }
            foreign = foreign || stock.currency != "CNY"
            total += (opening * price.change + (end.quantity - opening) * price.last) * fx
        }
        guard invested else { return missing("当日没有持仓或成交") }
        guard total.isFinite && abs(total) < 9e15 else { return missing(invalid) }
        return DailyProfit(date: date, amount: total,
                           note: foreign ? "持仓按当日汇率折算，不含隔夜汇兑变动" : "已计入当日成交及费用，不含出入金")
    }
}

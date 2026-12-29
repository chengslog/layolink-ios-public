import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Local only. Never include account identifiers, positions or trade dates in a public query.
struct PortfolioHistory: Codable, Equatable {
    var prices: [String: [MeasurementPoint]] = [:]
    var fx: [String: [MeasurementPoint]] = [:]
    var fetched: [String: String] = [:]

    static func key(_ stock: Company) -> String {
        [stock.id, stock.market, stock.currency, stock.code].map { "\($0.utf8.count):\($0)" }.joined()
    }
    static func combine(_ old: [MeasurementPoint], _ incoming: [MeasurementPoint]) -> [MeasurementPoint] {
        var values = [String: MeasurementPoint]()
        for item in old + incoming where item.value.isFinite && item.value > 0 { values[item.date] = item }
        return Array(values.values.sorted { $0.date < $1.date }.suffix(550))
    }
    mutating func merge(_ incoming: Self, companies: [Company]) {
        let keys = Set(companies.map(Self.key))
        prices = prices.filter { keys.contains($0.key) }
        for (key, points) in incoming.prices where keys.contains(key) {
            prices[key] = Self.combine(prices[key] ?? [], points)
        }
        for (key, points) in incoming.fx { fx[key] = Self.combine(fx[key] ?? [], points) }
        fetched = fetched.filter { keys.contains($0.key) || ["fx", "HKD.sh", "HKD.sz"].contains($0.key) }
        fetched.merge(incoming.fetched) { _, new in new }
    }
}

extension PublicMarket {
    static func dailyCloses(_ data: Data, symbol: String, from: String, through: String) throws -> [MeasurementPoint] {
        // Only unadjusted closes are comparable with the actual transaction quantities.
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let symbols = root["data"] as? [String: Any], let record = symbols[symbol] as? [String: Any],
              let rows = record["day"] as? [[Any]], rows.count <= 550 else { return [] }
        var points = [MeasurementPoint]()
        for row in rows where row.count >= 3 {
            guard let day = row[0] as? String, day >= from, day <= through, DayBoundary.stamp(day) != nil,
                  let value = Double(String(describing: row[2])), value > 0, value < 1e12 else { continue }
            points.append(.init(date: day, value: value))
        }
        return PortfolioHistory.combine([], points)
    }

    static func history(_ w: Workspace, day: String, stocks: [Company]) async throws -> PortfolioHistory {
        let start = String(day.prefix(4)) + "-01-01"
        let from = DayBoundary.iso(DayBoundary.date(try DayBoundary(iso: start).adding(-14)))
        let cache = w.local.priceHistory ?? PortfolioHistory()
        var result = PortfolioHistory()
        if stocks.contains(where: { $0.currency == "HKD" }) {
            // Fixed calendar windows independent of account activity. Refresh recent days
            // for late publications; do not refetch old complete windows on every visit.
            for route in ["sh", "sz"] {
                let key = "HKD." + route
                let previous = cache.fx[key] ?? []
                let current = previous.last?.date == day
                if cache.fetched[key] == day && current { continue }
                var until = day
                var rows = [MeasurementPoint]()
                while until >= from {
                    try Task.checkCancellation()
                    let first = max(from, DayBoundary.iso(DayBoundary.date(try DayBoundary(iso: until).adding(-83))))
                    if until == day || !previous.contains(where: { $0.date >= first && $0.date <= until }) {
                        guard let points = try? await ConnectValuation.load(route: route, from: first, to: until)
                        else { break }
                        rows.append(contentsOf: points)
                    }
                    if cache.fetched[key] == day || first <= from { break }
                    until = DayBoundary.iso(DayBoundary.date(try DayBoundary(iso: first).adding(-1)))
                }
                if !rows.isEmpty {
                    result.fx[key] = rows
                    result.fetched[key] = day
                }
            }
        }
        if cache.fetched["fx"] != day, stocks.contains(where: { $0.currency != "CNY" }),
           let url = try? HTTPSClient.address(
            "https://api.frankfurter.dev/v2/rates?base=CNY&quotes=HKD,USD&from=\(from)&to=\(day)", allowQuery: true),
           let bytes = try? await HTTPSClient.shared.perform(URLRequest(url: url), limit: 350000).checked(),
           let rows = try? JSONDecoder().decode([Rate].self, from: bytes) {
            for row in rows where row.base == "CNY" && ["USD", "HKD"].contains(row.quote)
                && row.date >= from && row.date <= day && DayBoundary.stamp(row.date) != nil
                && row.inverse > 0 && row.inverse <= 1000 {
                result.fx[row.quote, default: []].append(.init(date: row.date, value: row.inverse))
            }
            if result.fx["HKD"] != nil && result.fx["USD"] != nil { result.fetched["fx"] = day }
        }
        // Bound concurrent downloads and skip successful history requests for the rest of the day.
        let pending = stocks.filter { cache.fetched[PortfolioHistory.key($0)] != day && symbol($0) != nil }
        for offset in stride(from: 0, to: pending.count, by: 4) {
            try Task.checkCancellation()
            await withTaskGroup(of: (String, [MeasurementPoint]).self) { group in
                for stock in pending.dropFirst(offset).prefix(4) {
                    guard let symbol = symbol(stock) else { continue }
                    let key = PortfolioHistory.key(stock)
                    group.addTask {
                        // hkfqkline requires an adjustment flag. The shared endpoint
                        // returns raw day rows for both mainland and Hong Kong.
                        let address = "https://web.ifzq.gtimg.cn/appstock/app/fqkline/get?param=\(symbol),day,\(from),\(day),550,"
                        guard let url = try? HTTPSClient.address(address, allowQuery: true),
                              let bytes = try? await HTTPSClient.shared.perform(URLRequest(url: url, timeoutInterval: 10), limit: 2000000).checked(),
                              let points = try? dailyCloses(bytes, symbol: symbol, from: from, through: day)
                        else { return (key, []) }
                        return (key, points)
                    }
                }
                for await (key, points) in group where !points.isEmpty {
                    result.prices[key] = points
                    result.fetched[key] = day
                }
            }
        }
        return result
    }
}

struct InvestmentReturn {
    static let explanation = """
    持仓参考收益率 =（期末证券市值 + 期间卖出净额 − 期初证券市值 − 期间买入成本）÷（期初证券市值 + 期间买入成本）。
    用人民币计价，买卖计入已知费用。清仓后再买入也计入成本。未复权市价不含分红和送转调整。现金、出入金、利息和专款预留不计入，此值不代表账户收益，未年化。
    """
    let values: [Double]
    let days: [String]
    let note: String
    // The same RMB numerator used by the rate. An external rate alone cannot provide this amount.
    var amount: Double?
    static func missing(_ note: String) -> Self { Self(values: [], days: [], note: note) }
}

extension Workspace {
    // Desktop securities basis: net sale proceeds minus purchases including fees.
    // Opening positions count at their prior close. Cash deposits and withdrawals are outside this portfolio.
    func investmentReturn(period: Int, today: DayBoundary) -> InvestmentReturn {
        let units: [Calendar.Component] = [.weekOfYear, .month, .quarter, .year]
        var calendar = DayBoundary.calendar
        calendar.firstWeekday = 2
        guard units.indices.contains(period),
              let start = calendar.dateInterval(of: units[period], for: DayBoundary.date(today.start))?.start
        else { return .missing("无法确定统计周期") }
        let opening = DayBoundary.iso(DayBoundary.date(DayBoundary(start).adding(-1)))
        let weekday = calendar.component(.weekday, from: DayBoundary.date(today.start))
        let end = DayBoundary.iso(DayBoundary.date(today.adding(weekday == 1 ? -2 : weekday == 7 ? -1 : 0)))
        guard end > opening else { return .missing("本期尚无交易日") }
        let history = local.priceHistory ?? PortfolioHistory()
        let trades = Dictionary(grouping: allRecords.filter(\.isTrade), by: { $0.stockId ?? "" })
        guard Set(trades.keys).isSubset(of: Set(allCompanies.map(\.id))) else { return .missing("交易缺少标的") }
        var dates: Set<String> = [opening, end]
        let openingLimit = DayBoundary.iso(DayBoundary.date(DayBoundary(start).adding(-8)))
        var openingDates = Set<String>()
        struct Holding {
            var stock: Company
            var quantity: Double
            var prices: [MeasurementPoint]
            var verifiedOpening: String?
            var key: String
            var fills: [String: [Record]]
        }
        var holdings = [Holding]()
        for stock in allCompanies where stock.hidden != true {
            guard let stockTrades = trades[stock.id] else { continue }
            let groups = Dictionary(grouping: stockTrades) { valuationKey($0, currency: stock.currency) }
            for (key, rows) in groups {
                guard rows.allSatisfy({ ($0.date ?? "") <= end }),
                      let final = try? Position.calculate(stock: stock, entries: rows, quote: nil, rate: nil),
                      let initial = try? Position.calculate(stock: stock, entries: rows.filter { ($0.date ?? "") <= opening }, quote: nil, rate: nil)
                else { return .missing("请核对交易日期和数量") }
                let fills = rows.filter { ($0.date ?? "") > opening }
                if initial.quantity == 0 && fills.isEmpty { continue }
                guard final.pending == 0 else { return .missing("等待交割金额或费用确认") }
                let symbolKey = PortfolioHistory.key(stock)
                let daily = history.prices[symbolKey] ?? []
                let prices = PortfolioHistory.combine(daily,
                    quote(stock.id).map { [.init(date: $0.asOf, value: $0.last)] } ?? [])
                // A weekday holiday at a boundary can only be bridged by a fetched
                // series spanning both sides and no later pre-period fill.
                var verified: String?
                if let last = daily.last(where: { $0.date <= opening }), last.date >= openingLimit,
                   let fetched = history.fetched[symbolKey], fetched > opening && fetched <= today.iso,
                   daily.contains(where: { $0.date > opening && $0.date <= end }),
                   !rows.contains(where: { ($0.date ?? "") > last.date && ($0.date ?? "") <= opening }) {
                    verified = last.date
                }
                dates.formUnion(prices.map(\.date).filter { $0 > opening && $0 <= end })
                dates.formUnion(fills.compactMap(\.date))
                holdings.append(.init(stock: stock, quantity: initial.quantity, prices: prices, verifiedOpening: verified, key: key,
                                      fills: Dictionary(grouping: fills, by: { $0.date ?? "" })))
            }
        }
        guard !holdings.isEmpty else { return .missing("本期没有持仓或成交") }
        var values = [Double](), days = [String]()
        var amount: Double?
        var basis = 0.0, proceeds = 0.0, gaps = 0
        for date in dates.sorted() {
            guard let stamp = DayBoundary.stamp(date) else { return .missing("请核对行情日期") }
            let weekDay = calendar.component(.weekday, from: DayBoundary.date(stamp))
            let lastSession = DayBoundary.iso(DayBoundary.date(stamp - Int64(weekDay == 1 ? 2 : weekDay == 7 ? 1 : 0) * DayBoundary.dayLength))
            var market = 0.0, hasEvent = false
            var missing: String?
            for i in holdings.indices {
                let stock = holdings[i].stock
                for row in holdings[i].fills[date] ?? [] {
                    hasEvent = true
                    guard let amount = try? row.amounts(currency: stock.currency), let net = amount.netCNY,
                          let count = row.quantity, row.fees != nil || row.actualAmountCny != nil
                    else { return .missing("缺少成交汇率、交割金额或费用") }
                    if row.type == "buy" { basis += net; holdings[i].quantity += count }
                    else { proceeds += net; holdings[i].quantity -= count }
                }
                let quantity = holdings[i].quantity
                if abs(quantity) < 1e-10 { continue }
                hasEvent = true
                guard let price = holdings[i].prices.last(where: { $0.date <= date }),
                      price.date >= lastSession || (date == opening && price.date == holdings[i].verifiedOpening)
                else {
                    missing = "\(stock.name) 缺少 \(lastSession) 收盘价，可能休市或行情过期"
                    continue
                }
                if date == opening && price.date != opening { openingDates.insert(price.date) }
                guard let rate = valuationRate(holdings[i].key, on: date)
                else {
                    missing = "缺少 \(date) 可用的 \(holdings[i].key) 估值汇率"
                    continue
                }
                market += quantity * price.value * rate
            }
            if !hasEvent { continue }
            if let missing {
                // Market holidays differ. Keep processing every intervening fill but
                // plot only dates with a complete set of independently observed marks.
                if date == opening || date == end { return .missing(missing) }
                gaps += 1
                continue
            }
            if date == opening { basis = market }
            guard basis > 0 else { continue }
            let value = (market + proceeds - basis) / basis * 100
            guard value.isFinite, abs(value) < 1e10 else { return .missing("请核对成交金额") }
            days.append(date)
            values.append(value)
            amount = market + proceeds - basis
        }
        guard !values.isEmpty else { return .missing("缺少期初市值或买入成本") }
        let note = "截至 \(end)，仅计证券持仓，含费用，不含分红和出入金"
        let prior = openingDates.isEmpty ? "" : "。期初沿用 " + openingDates.sorted().joined(separator: "、") + " 收盘价"
        let coverage = gaps > 0 ? "。已跳过 \(gaps) 个估值不完整的日期" : ""
        return .init(values: values, days: days, note: (values.count < 2 ? "仅有一个完整估值点" : note) + prior + coverage, amount: amount)
    }
}

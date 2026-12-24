import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Match desktop valuation.cjs: an investor selling HK shares receives the
// exchange's HKD buy settlement rate, never the stock purchase rate.
enum ConnectValuation {
    static func key(_ entry: Record, publicSource: Bool) -> String {
        let route = entry.connectChannel ?? entry.tradeFx?.channel
        return route.map { "HKD." + $0 } ?? (publicSource ? "HKD.sh" : "HKD")
    }

    static func parse(_ bytes: Data, route: String, from: String, to: String) throws -> [MeasurementPoint] {
        var data = bytes
        if route == "sh", var text = String(data: bytes, encoding: .utf8)?.trimmed, text.hasPrefix("ijConnectFx(") {
            if text.hasSuffix(";") { text.removeLast() }
            guard text.hasSuffix(")") else { return [] }
            data = Data(text.dropFirst("ijConnectFx(".count).dropLast().utf8)
        }
        typealias Object = [String: Any]
        let root = try JSONSerialization.jsonObject(with: data)
        let rows: [Object]?
        if route == "sh", let object = root as? Object, object["errorType"] == nil,
           String(describing: object["success"] ?? true) != "false", object["success"] as? Bool != false {
            rows = object["result"] as? [Object] ?? (object["pageHelp"] as? Object)?["data"] as? [Object]
        } else if route == "sz", let blocks = root as? [Object] {
            rows = blocks.first { block in
                guard let meta = block["metadata"] as? Object else { return false }
                return ((meta["tabkey"] ?? meta["tabKey"]) as? String)?.lowercased() == "tab2"
            }?["data"] as? [Object]
        } else { return [] }
        var chosen: [String: (stamp: String, value: Double?)] = [:]
        for row in rows ?? [] {
            let sh = route == "sh"
            guard (row[sh ? "currencyType" : "yhbzl"] as? String)?.trimmed.uppercased() == "HKD",
                  let raw = row[sh ? "validDate" : "sxrq"],
                  let rate = Double(String(describing: row[sh ? "buyPrice" : "mrhl"] ?? "").trimmed),
                  rate > 0, rate <= 1000 else { continue }
            let rawDate = String(String(describing: raw).prefix(10)).replacingOccurrences(of: "/", with: "-")
            let day = rawDate.count == 8 ? "\(rawDate.prefix(4))-\(rawDate.dropFirst(4).prefix(2))-\(rawDate.suffix(2))" : rawDate
            guard day >= from, day <= to, DayBoundary.stamp(day) != nil else { continue }
            let stamp = String(describing: row["updateDate"] ?? "")
            if let previous = chosen[day] {
                if previous.stamp > stamp { continue }
                if previous.stamp == stamp && previous.value != rate { chosen[day] = (stamp, nil); continue }
            }
            chosen[day] = (stamp, rate)
        }
        return chosen.compactMap { date, item in item.value.map { MeasurementPoint(date: date, value: $0) } }
            .sorted { $0.date < $1.date }
    }

    static func pageCount(_ data: Data, page: Int) throws -> Int {
        typealias Object = [String: Any]
        guard let tabs = try JSONSerialization.jsonObject(with: data) as? [Object],
              let meta = tabs.compactMap({ $0["metadata"] as? Object }).first(where: {
                  (($0["tabkey"] ?? $0["tabKey"]) as? String)?.lowercased() == "tab2"
              }), let count = meta["pagecount"] as? Int, (0...10).contains(count),
              meta["pageno"] as? Int == page else { throw ChaoXiError.invalid("深市结算汇率分页信息异常") }
        return count
    }

    static func load(route: String, from: String, to: String) async throws -> [MeasurementPoint] {
        let sh = route == "sh"
        let start = from.replacingOccurrences(of: "-", with: "")
        let end = to.replacingOccurrences(of: "-", with: "")
        let url = sh
            ? "https://query.sse.com.cn/commonSoaQuery.do?jsonCallBack=ijConnectFx&isPagination=true&updateDate=\(start)&updateDateEnd=\(end)&sqlId=FW_HGT_JSHDBL&pageHelp.cacheSize=1&pageHelp.pageSize=100&pageHelp.pageNo=1&pageHelp.beginPage=1&pageHelp.endPage=1"
            : "https://www.szse.cn/api/report/ShowReport/data?SHOWTYPE=JSON&CATALOGID=SGT_LSHL&TABKEY=tab2&txtStart=\(from)&txtEnd=\(to)"
        // SZSE ignores pageSize and normally returns twenty rows per page.
        var page = 1, total = 1
        var observations = [MeasurementPoint]()
        repeat {
            try Task.checkCancellation()
            let address = sh ? url : url + "&PAGENO=\(page)"
            var request = URLRequest(url: try HTTPSClient.address(address, allowQuery: true), timeoutInterval: 10)
            request.setValue(sh ? "https://www.sse.com.cn/" : "https://www.szse.cn/", forHTTPHeaderField: "Referer")
            let data = try await HTTPSClient.shared.perform(request, limit: 1000000).checked()
            if !sh { total = try pageCount(data, page: page) }
            observations += try parse(data, route: route, from: from, to: to)
            page += 1
        } while page <= total
        return PortfolioHistory.combine([], observations)
    }
}

extension Workspace {
    func valuationKey(_ row: Record, currency: String) -> String {
        currency == "HKD" ? ConnectValuation.key(row, publicSource: local.optionsValue.publicPrices == true) : currency
    }
    func valuationRate(_ key: String, on day: String) -> Double? {
        if key == "CNY" { return 1 }
        guard let end = DayBoundary.stamp(day) else { return nil }
        let history = local.priceHistory?.fx[key]?.last(where: { $0.date <= day })
        if !key.contains("."), let date = local.optionsValue.rateDate, date <= day, date >= (history?.date ?? ""),
           let stamp = DayBoundary.stamp(date), end - stamp <= 7 * DayBoundary.dayLength, let rate = exchange(key) { return rate }
        guard let history, let stamp = DayBoundary.stamp(history.date), end - stamp <= 7 * DayBoundary.dayLength else { return nil }
        return history.value
    }
    func weightedRate(_ stock: Company, trades: [Record], day: String) -> Double? {
        if stock.currency != "HKD" {
            return local.optionsValue.hasPriceService ? valuationRate(stock.currency, on: day) : exchange(stock.currency)
        }
        var quantities: [String: Double] = [:]
        for trade in trades where trade.isTrade && trade.stockId == stock.id {
            quantities[valuationKey(trade, currency: stock.currency), default: 0] += (trade.quantity ?? 0) * (trade.type == "buy" ? 1 : -1)
        }
        if quantities.keys.allSatisfy({ $0 == "HKD" }) { return exchange("HKD") }
        var sum = 0.0, count = 0.0
        for (key, q) in quantities where abs(q) > 1e-10 {
            guard q >= 0, let rate = valuationRate(key, on: day) else { return nil }
            sum += rate * q
            count += q
        }
        return count > 0 ? sum / count : nil
    }

    func referenceProfit(on today: DayBoundary) -> DailyProfit {
        if sample.source == "preview-only" { return dailyProfit(on: today) }
        var dates = Set<String>(), total = 0.0, basis = 0.0
        func unavailable(_ note: String) -> DailyProfit { DailyProfit(date: today.iso, amount: nil, note: note) }
        let rows = Dictionary(grouping: allRecords.filter(\.isTrade), by: { $0.stockId ?? "" })
        for stock in allCompanies where stock.hidden != true {
            guard let trades = rows[stock.id] else { continue }
            let quote = quote(stock.id)
            let groups = Dictionary(grouping: trades, by: { valuationKey($0, currency: stock.currency) })
            for (key, group) in groups {
                guard let held = try? Position.calculate(stock: stock, entries: group, quote: nil, rate: nil)
                else { return unavailable("请核对交易和港股通渠道") }
                if held.quantity == 0 && !group.contains(where: { $0.date == today.iso || $0.date == quote?.asOf }) { continue }
                guard let quote, let stamp = DayBoundary.stamp(quote.asOf), stamp <= today.start,
                      stamp >= today.adding(-7), group.allSatisfy({ ($0.date ?? "") <= quote.asOf }),
                      quote.last > quote.change else { return unavailable("\(stock.name) 缺少有效行情或行情早于交易") }
                guard let rate = valuationRate(key, on: today.iso) else { return unavailable("缺少 \(key) 估值汇率") }
                let fills = group.filter { $0.date == quote.asOf }
                var opening = held.quantity, cash = 0.0
                for trade in fills {
                    let units = (trade.quantity ?? 0) * (trade.type == "buy" ? -1 : 1)
                    opening += units
                    cash += units * (trade.price ?? 0)
                    if trade.type == "buy" { basis -= units * (trade.price ?? 0) * rate }
                }
                basis += opening * (quote.last - quote.change) * rate
                total += (held.quantity * quote.last - opening * (quote.last - quote.change) + cash) * rate
                dates.insert(quote.asOf)
            }
        }
        guard !dates.isEmpty, total.isFinite, abs(total) < 9e15 else { return unavailable("暂无可用的持仓估值") }
        return DailyProfit(date: dates.sorted().joined(separator: "、"), amount: total,
                           note: "当日参考盈亏除以昨收期初市值与当日买入额之和。按各市场报价日和当前汇率计算，不含费用、分红和日内汇兑变化",
                           referenceRate: PortfolioSummary.percentage(total, basis))
    }
}

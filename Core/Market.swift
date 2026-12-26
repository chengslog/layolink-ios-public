import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// The stock list is sent only after choosing this source on the device. No authorization
/// header, name, balances, units, notes or portfolio identifiers leave the device.
enum PublicMarket {
    struct Rate: Decodable, Equatable {
        let date: String
        let base: String
        let quote: String
        let rate: Double
        var inverse: Double { 1 / rate }
    }
    static func symbol(_ stock: Company) -> String? {
        let raw = stock.code.trimmed
        var code = raw.uppercased()
        guard !code.isEmpty, code.utf8.count <= 24 else { return nil }
        let expected = ["A股": "CNY", "港股": "HKD", "美股": "USD"]
        guard stock.market == "ETF" || expected[stock.market] == stock.currency else { return nil }
        switch stock.currency {
        case "CNY":
            var prefix: String?
            for p in ["SH", "SZ", "BJ"] {
                if code.hasPrefix(p) {
                    prefix = p.lowercased()
                    code = String(code.dropFirst(2))
                    if code.first == "." || code.first == ":" { code.removeFirst() }
                }
                if code.hasSuffix("." + p) {
                    if let prefix, prefix != p.lowercased() { return nil }
                    prefix = p.lowercased()
                    code = String(code.dropLast(3))
                }
            }
            guard code.range(of: "^[0-9]{6}$", options: .regularExpression) != nil else { return nil }
            let bj = code.hasPrefix("4") || code.hasPrefix("8") || code.hasPrefix("920")
            let sh = code.hasPrefix("5") || code.hasPrefix("6") || code.hasPrefix("9")
            return (prefix ?? (bj ? "bj" : sh ? "sh" : "sz")) + code
        case "HKD":
            if code.hasPrefix("HK") {
                code = String(code.dropFirst(2))
                if code.first == "." || code.first == ":" { code.removeFirst() }
            }
            if code.hasSuffix(".HK") { code = String(code.dropLast(3)) }
            guard code.range(of: "^[0-9]{1,5}$", options: .regularExpression) != nil else { return nil }
            return "hk" + String(repeating: "0", count: 5 - code.count) + code
        case "USD":
            if code.hasPrefix("US:") || code.hasPrefix("US.") {
                code = String(code.dropFirst(3))
            } else if raw.hasPrefix("us"), raw.dropFirst(2).first?.isUppercase == true {
                code = String(code.dropFirst(2))
            }
            guard code.range(of: "^[A-Z][A-Z0-9.-]{0,14}$", options: .regularExpression) != nil else { return nil }
            return "us" + code
        default: return nil
        }
    }
    static func quoteDay(_ time: String) -> String? {
        let clean = time.trimmed.replacingOccurrences(of: "/", with: "-")
        let day: String
        if clean.range(of: "^[0-9]{8}([01][0-9]|2[0-3])([0-5][0-9]){2}$", options: .regularExpression) != nil {
            day = String(clean.prefix(4)) + "-" + clean.dropFirst(4).prefix(2) + "-" + clean.dropFirst(6).prefix(2)
        } else if clean.range(
            of: "^[0-9]{4}-[0-9]{2}-[0-9]{2} ([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9])?$",
            options: .regularExpression) != nil
        {
            day = String(clean.prefix(10))
        } else {
            return nil
        }
        return DayBoundary.stamp(day) != nil ? day : nil
    }
    static func parse(_ bytes: Data, companies: [Company], on day: String) -> [String: Quote] {
        // Parse only ASCII fields of the provider's GB18030 response. Never evaluate scripts.
        var values = [String: (String, Double, Double)]()
        for line in String(decoding: bytes, as: UTF8.self).split(separator: ";") {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let left = String(parts[0]).trimmed
            let right = String(parts[1]).trimmed
            guard left.hasPrefix("v_"), right.hasPrefix("\""), right.hasSuffix("\"") else { continue }
            let fields = right.dropFirst().dropLast().split(separator: "~", omittingEmptySubsequences: false)
            guard fields.count > 31, let price = Double(fields[3]), price.isFinite, price > 0, price < 1e12,
                let change = Double(fields[31]), change.isFinite, (price - change) > 0, abs(change) < 1e12,
                let date = quoteDay(String(fields[30])), date <= day
            else { continue }
            values[String(left.dropFirst(2))] = (date, price, change)
        }
        var map = [String: Quote]()
        for company in companies {
            guard let code = symbol(company), let (date, price, delta) = values[code] else { continue }
            map[company.id] = Quote(
                stockId: company.id, asOf: date, code: company.code, last: price, change: delta, curve: [],
                currency: company.currency, market: company.market)
        }
        return map
    }
    static func parseRates(_ bytes: Data, for day: String, currencies: [String]) throws -> [String: Rate] {
        guard let stamp = DayBoundary.stamp(day) else { throw ChaoXiError.invalid("请选择交易日。") }
        let rows = try JSONDecoder().decode([Rate].self, from: bytes)
        var found = [String: Rate]()
        for row in rows {
            guard row.base == "CNY", currencies.contains(row.quote), let observed = DayBoundary.stamp(row.date),
                stamp >= observed, stamp - observed <= 7 * DayBoundary.dayLength, row.rate.isFinite, row.rate > 0,
                row.inverse.isFinite, row.inverse <= 1000, row.inverse > 0,
                row.date > (found[row.quote]?.date ?? "")
            else { continue }
            found[row.quote] = row
        }
        guard found.count == Set(currencies).count, !found.isEmpty else {
            throw ChaoXiError.invalid("缺少当日或之前七天内的参考汇率，请核对交割单。")
        }
        return found
    }
    static func rates(for day: String, currencies: [String]) async throws -> [String: Rate] {
        guard let stamp = DayBoundary.stamp(day), day <= DayBoundary.iso(Date()), !currencies.isEmpty,
            currencies.allSatisfy({ ["USD", "HKD", "EUR", "JPY", "GBP"].contains($0) })
        else { throw ChaoXiError.invalid("暂不支持这个日期或币种。") }
        let from = DayBoundary.iso(DayBoundary.date(stamp - 7 * DayBoundary.dayLength))
        let url = try HTTPSClient.address(
            "https://api.frankfurter.dev/v2/rates?base=CNY&quotes=" + currencies.joined(separator: ",") + "&from="
                + from + "&to=" + day, allowQuery: true)
        let response = try await HTTPSClient.shared.perform(URLRequest(url: url), limit: 150_000)
        return try parseRates(response.checked(), for: day, currencies: currencies)
    }
    static func load(_ w: Workspace, day: String) async throws -> (PriceFeed, String?) {
        guard w.sample.source != "preview-only" else { throw ChaoXiError.invalid("示例标的不查询公开行情。请切换到自己的资料后使用。") }
        let year = String(day.prefix(4)) + "-01-01"
        let traded = Set(w.allRecords.filter { $0.isTrade && ($0.date ?? "") >= year }.compactMap(\.stockId))
        let stocks = w.allCompanies.filter { $0.hidden != true && ($0.group == .holding || traded.contains($0.id)) }
        async let backfill = PublicMarket.history(w, day: day, stocks: stocks)
        async let spotRates = try? rates(for: day, currencies: ["HKD", "USD"])
        var market = [String: Quote]()
        let codes = Array(Set(stocks.compactMap(symbol))).sorted()
        for i in stride(from: 0, to: codes.count, by: 50) {
            try Task.checkCancellation()
            let batch = codes[i..<min(i + 50, codes.count)].joined(separator: ",")
            let r = URLRequest(url: try HTTPSClient.address("https://qt.gtimg.cn/q=" + batch))
            guard let bytes = try? await HTTPSClient.shared.perform(r, limit: 2_000_000).checked() else { continue }
            for (id, quote) in parse(bytes, companies: stocks, on: day) {
                if quote.asOf >= (w.quote(id)?.asOf ?? "") { market[id] = quote }
            }
        }
        try Task.checkCancellation()
        let fx = await spotRates
        let observed = fx?.values.map(\.date).min()
        let fresh = observed.map { $0 >= (w.local.optionsValue.rateDate ?? "") } ?? false
        let validFX = fresh ? fx : nil
        var history = try await backfill
        for (currency, row) in validFX ?? [:] {
            history.fx[currency, default: []].append(.init(date: row.date, value: row.inverse))
        }
        guard !market.isEmpty || validFX != nil || !history.prices.isEmpty || !history.fx.isEmpty
        else { throw ChaoXiError.invalid("行情和汇率暂时不可用，已保留上次结果。") }
        var warnings = [String]()
        if market.count < stocks.count { warnings.append("\(stocks.count-market.count) 个标的未更新") }
        if validFX == nil { warnings.append("参考汇率未更新") }
        if stocks.contains(where: { $0.currency == "HKD" }) {
            for key in ["HKD.sh", "HKD.sz"] where history.fx[key] == nil && w.local.priceHistory?.fx[key]?.last?.date != day {
                warnings.append(key == "HKD.sh" ? "沪市港股通汇率未更新" : "深市港股通汇率未更新")
            }
        }
        let existing = w.sample.feeds.rates ?? [:]
        let updated = validFX.map { existing.merging($0.mapValues(\.inverse)) { _, value in value } }
        let payload = PriceFeed(asOf: day, market: market, rates: updated, rateDay: validFX == nil ? nil : observed, history: history)
        return (payload, warnings.isEmpty ? nil : warnings.joined(separator: "，"))
    }
}

/// Only explicit text entered in the lookup field is sent. Never send the portfolio or a restored draft.
struct SecurityMatch: Identifiable, Equatable, Codable {
    let name: String
    let code: String
    let exchange: String
    let market: String
    let currency: String
    let etf: Bool
    var id: String { exchange + ":" + code }
    var caption: String { code + " · " + exchange + " · " + (etf ? "ETF" : "公司") }

    func apply(to company: inout Company) {
        company.name = name
        company.code = code
        company.market = etf ? "ETF" : market
        company.currency = currency
    }

    static func request(_ query: String, category: String? = nil) throws -> URLRequest {
        let input = query.trimmed
        guard !input.isEmpty, input.count <= 40,
            input.rangeOfCharacter(from: .controlCharacters) == nil,
            var parts = URLComponents(string: "https://searchapi.eastmoney.com/api/suggest/get")
        else { throw ChaoXiError.invalid("请输入名称或代码，最多 40 字。") }
        parts.queryItems = [
            URLQueryItem(name: "type", value: "14"), URLQueryItem(name: "count", value: category == nil ? "40" : "100"),
            URLQueryItem(name: "input", value: input),
        ]
        if let category { parts.queryItems?.append(URLQueryItem(name: "classify", value: category)) }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw ChaoXiError.invalid("无法查询此关键词。") }
        return URLRequest(url: url, timeoutInterval: 9)
    }
    static func lookup(_ query: String) async throws -> [Self] {
        // The mixed results sometimes exhaust their limit on substring matches before a prefix appears.
        let numeric = query.range(of: "^[0-9]{1,5}$", options: .regularExpression) != nil
        var categories: [String?] = [nil]
        if numeric {
            if query.first == "0" { categories += ["HK", "AStock"] }
            if query.first == "1" || query.first == "5" { categories.append("Fund") }
        }
        let batches = await withTaskGroup(of: (Int, [Self]?).self) { group in
            for (index, category) in categories.enumerated() {
                group.addTask {
                    do {
                        try Task.checkCancellation()
                        let req = try request(query, category: category)
                        let result = try await HTTPSClient.shared.perform(req, limit: 128_000)
                        return (index, try parse(result.checked(), query: query))
                    } catch { return (index, nil) }
                }
            }
            var valid: [(Int, [Self])] = []
            for await (index, rows) in group { if let rows { valid.append((index, rows)) } }
            return valid.sorted { $0.0 < $1.0 }.map(\.1)
        }
        try Task.checkCancellation()
        guard !batches.isEmpty else { throw ChaoXiError.invalid("暂时无法联网查询。") }
        var seen = Set<String>()
        let rows = batches.flatMap { $0 }.filter { seen.insert($0.id).inserted }
        guard numeric else { return rows }
        let prefixes = rows.filter { $0.code.hasPrefix(query) }
        return prefixes.isEmpty ? rows : prefixes.sorted { $0.code.count < $1.code.count }
    }
    static func parse(_ bytes: Data, query: String) throws -> [Self] {
        guard let payload = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
            let table = payload["QuotationCodeTable"] as? [String: Any], table["Status"] as? Int == 0
        else { throw ChaoXiError.invalid("联想服务响应异常。") }
        if table["Data"] is NSNull { return [] }
        guard let rows = table["Data"] as? [[String: Any]] else { throw ChaoXiError.invalid("联想数据不完整。") }
        var seen = Set<String>()
        let matches = rows.prefix(100).compactMap { row -> Self? in
            guard let name = (row["Name"] as? String)?.nonempty, name.count <= 80,
                !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                let code = (row["Code"] as? String)?.nonempty?.uppercased(),
                let kind = row["Classify"] as? String, let source = row["MktNum"] as? String,
                let type = row["TypeUS"] as? String else { return nil }
            let exchange: String
            let market: String
            let currency: String
            let etf: Bool
            // The provider mixes indices, warrants, bonds and OTC funds into the same result set.
            switch kind {
            case "AStock", "Fund", "NEEQ":
                guard code.range(of: "^[0-9]{6}$", options: .regularExpression) != nil,
                    ["0", "1"].contains(source) else { return nil }
                if kind == "NEEQ" && !code.hasPrefix("920") { return nil }
                etf = kind == "Fund"
                if etf && !name.uppercased().contains("ETF") { return nil }
                exchange = kind == "NEEQ" ? "北交所" : source == "1" ? "上交所" : "深交所"
                market = "A股"
                currency = "CNY"
            case "HK":
                guard source == "116", ["1", "3"].contains(type),
                    code.range(of: "^[0-9]{5}$", options: .regularExpression) != nil,
                    !code.hasPrefix("8"), !code.hasPrefix("09") || !name.uppercased().hasSuffix("-U")
                else { return nil }
                etf = type == "1"
                exchange = "港交所"
                market = "港股"
                currency = "HKD"
            case "UsStock":
                guard let venue = row["JYS"] as? String, ["NASDAQ", "NYSE", "AMEX"].contains(venue),
                    ["1", "3", "5"].contains(type),
                    code.range(of: "^[A-Z][A-Z0-9.-]{0,14}$", options: .regularExpression) != nil else { return nil }
                etf = type == "5"
                exchange = venue
                market = "美股"
                currency = "USD"
            default: return nil
            }
            let match = Self(name: name, code: code, exchange: exchange, market: market, currency: currency, etf: etf)
            return seen.insert(match.id).inserted ? match : nil
        }
        let term = query.trimmed.uppercased()
        func rank(_ match: Self) -> Int {
            if match.code == term || match.name.uppercased() == term { return 0 }
            return match.code.hasPrefix(term) || match.name.uppercased().hasPrefix(term) ? 1 : 2
        }
        return matches.sorted { rank($0) < rank($1) }
    }
}

struct SecuritySearch {
    private(set) var generation = UUID()
    private(set) var query = ""
    private(set) var results: [SecurityMatch] = []
    private(set) var pending = false
    private(set) var failed = false
    mutating func begin(_ text: String) {
        generation = UUID()
        query = text.trimmed
        results = []
        pending = !query.isEmpty
        failed = false
    }
    mutating func finish(_ ticket: UUID, matches: [SecurityMatch]?) {
        guard ticket == generation, pending else { return }
        pending = false
        failed = matches == nil
        results = matches ?? []
    }
}

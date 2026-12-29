import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
#if canImport(CryptoKit)
    import CryptoKit
#endif

struct HTTPResult {
    let data: Data
    let status: Int
    func checked() throws -> Data {
        switch status {
        case 200...299: return data
        case 401, 403: throw ChaoXiError.invalid("服务拒绝访问，请在设置中核对授权。")
        case 404: throw ChaoXiError.invalid("服务地址或接口不存在，请核对 HTTPS 根地址。")
        case 409, 412: throw ChaoXiError.invalid("远端内容已更改，请先刷新并处理冲突。")
        case 429: throw ChaoXiError.invalid("请求过于频繁，请稍后再试。")
        case 300...399: throw ChaoXiError.invalid("服务要求重定向，请填写最终的 HTTPS 地址。")
        default: throw ChaoXiError.invalid("服务暂不可用（HTTP \(status)）。")
        }
    }
}

final class HTTPSClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = HTTPSClient()
    static func address(_ text: String, allowQuery: Bool = false) throws -> URL {
        guard let url = URL(string: text.trimmed), url.scheme?.lowercased() == "https", url.host?.isEmpty == false,
            url.user == nil, url.password == nil, url.fragment == nil, allowQuery || url.query == nil
        else {
            throw ChaoXiError.invalid("请输入 HTTPS 地址，账号和密钥请单独填写。")
        }
        return url
    }
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
    func perform(_ request: URLRequest, limit: Int = 2_000_000) async throws -> HTTPResult {
        guard request.url?.scheme?.lowercased() == "https" else { throw ChaoXiError.invalid("需要安全连接。") }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 35
        config.timeoutIntervalForResource = 90
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let payload: Data
        let response: URLResponse
        #if os(iOS) || os(macOS)
            let pair = try await session.bytes(for: request)
            response = pair.1
            guard response.expectedContentLength <= Int64(limit) else { throw ChaoXiError.invalid("文件超过接收限制。") }
            var buffer = Data()
            for try await byte in pair.0 {
                guard buffer.count < limit else {
                    pair.0.task.cancel()
                    throw ChaoXiError.invalid("文件过大，已停止读取。")
                }
                buffer.append(byte)
            }
            payload = buffer
        #else
            (payload, response) = try await session.data(for: request)
        #endif
        guard let result = response as? HTTPURLResponse, payload.count <= limit else {
            throw ChaoXiError.invalid("响应不完整。")
        }
        return HTTPResult(data: payload, status: result.statusCode)
    }
}

/// The offline file key is independent of the NAS device token.
struct Pairing {
    let key: String
    static func material(_ hex: String) throws -> Data {
        let value = hex.filter { !$0.isWhitespace }
        guard value.utf8.count == 64, value.count == 64, value.allSatisfy(\.isHexDigit) else {
            throw ChaoXiError.invalid("请填写电脑生成的 64 位配对密钥。")
        }
        var bytes = Data()
        var p = value.startIndex
        while p != value.endIndex {
            let end = value.index(p, offsetBy: 2)
            guard let byte = UInt8(value[p..<end], radix: 16) else { throw ChaoXiError.invalid("无效的配对密钥。") }
            bytes.append(byte)
            p = end
        }
        return bytes
    }
    #if canImport(CryptoKit)
        func seal(_ file: ExchangeFile) throws -> Data {
            try file.validate(direction: file.direction)
            let bytes = try JSONEncoder().encode(file)
            guard bytes.count <= 32 * 1024 * 1024 else { throw ChaoXiError.invalid("单次同步超过 32 MB。") }
            let secret = SymmetricKey(data: try Self.material(key))
            let cipher = try AES.GCM.seal(bytes, using: secret, authenticating: Data(file.direction.utf8))
            guard let combined = cipher.combined else { throw ChaoXiError.invalid("暂时无法打包同步文件。") }
            return Data("CX1".utf8) + combined
        }
        func decode(_ bytes: Data, direction: String) throws -> ExchangeFile {
            guard bytes.count > 31, bytes.count <= 32 * 1024 * 1024 + 31, bytes.starts(with: Data("CX1".utf8))
            else { throw ChaoXiError.invalid("同步文件格式无效。") }
            let secret = SymmetricKey(data: try Self.material(key))
            let data: Data
            do {
                let sealed = try AES.GCM.SealedBox(combined: Data(bytes.dropFirst(3)))
                data = try AES.GCM.open(sealed, using: secret, authenticating: Data(direction.utf8))
            } catch { throw ChaoXiError.invalid("无法验证文件，请检查密钥和所选目录。") }
            let file = try JSONDecoder().decode(ExchangeFile.self, from: data)
            try file.validate(direction: direction)
            return file
        }
    #endif
}

struct MarketChanges: Equatable {
    struct Row: Equatable, Identifiable {
        let id: String
        let label: String
        let before: String?
        let after: String?
        var action: String { after == nil ? "移除" : before == nil ? "新增" : "替换" }
    }
    private(set) var rows: [Row] = []
    var removals: [Row] { rows.filter { $0.after == nil } }

    init(previous: [String: Double], proposed: [String: Double]?) {
        // A missing table preserves all current rates. An explicit table replaces them.
        guard let proposed else { return }
        for code in Set(previous.keys).union(proposed.keys).subtracting(["CNY"]).sorted() {
            guard previous[code] != proposed[code] else { continue }
            rows.append(Row(id: "fx/" + code, label: code + " 兑人民币",
                            before: previous[code].map { TransactionForm.text($0) },
                            after: proposed[code].map { TransactionForm.text($0) }))
        }
    }

    init(_ feed: PriceFeed, in book: Workspace) {
        let old = book.sample.feeds
        self.init(previous: old.rates ?? [:], proposed: feed.rates)
        for id in feed.market.keys.sorted() {
            guard let q = feed.market[id], q != old.market[id] else { continue }
            let name = book.company(id)?.visibleName ?? "已隐藏标的"
            let before = old.market[id].map { TransactionForm.text($0.last) + " · " + $0.asOf }
            rows.append(Row(id: "market/" + id, label: name + " · " + (q.currency ?? "币种待核对"), before: before,
                            after: TransactionForm.text(q.last) + " · " + q.asOf))
        }
        // Quotes and valuation series merge by identifier and date, missing quotes are preserved.
        for key in (feed.valuations ?? [:]).keys.sorted() {
            guard let items = feed.valuations?[key] else { continue }
            let series = old.valuations?[key] ?? []
            let previous = Dictionary(series.map { ($0.date, $0.value) }, uniquingKeysWith: { _, last in last })
            let added = items.filter { previous[$0.date] == nil }.count
            let replaced = items.filter { previous[$0.date] != nil && previous[$0.date] != $0.value }.count
            let dropped = max(0, previous.count + added - 12_000)
            let parts = key.split(separator: "|", maxSplits: 1)
            let label = (parts.first.flatMap { book.company(String($0))?.visibleName } ?? "标的")
                + " · " + (parts.last.map(String.init) ?? "估值")
            if added > 0 { rows.append(Row(id: "series/add/" + key, label: label, before: nil, after: "\(added) 个日期")) }
            if replaced > 0 { rows.append(Row(id: "series/edit/" + key, label: label, before: "\(replaced) 个日期", after: "对应新数值")) }
            if dropped > 0 { rows.append(Row(id: "series/remove/" + key, label: label, before: "最早 \(dropped) 个日期", after: nil)) }
        }
        if let periods = feed.periods, periods != old.periods {
            rows.append(Row(id: "periods", label: "周期收益率", before: old.periods?.joined(separator: " · "),
                            after: periods.joined(separator: " · ")))
        }
        if feed.periods != nil && feed.curves == nil && old.curves != nil {
            rows.append(Row(id: "curves", label: "旧周期曲线", before: "原有曲线", after: nil))
        }
    }
}

struct PriceFeed: Codable {
    var asOf: String
    var market: [String: Quote]
    var rates: [String: Double]?
    var periods: [String]?
    var curves: [[Double]]?
    var valuations: [String: [MeasurementPoint]]?
    var rateDay: String?
    var history: PortfolioHistory?
    func apply(to workspace: inout Workspace, now: Date = Date()) throws {
        guard DayBoundary.stamp(asOf) != nil, asOf >= (workspace.sample.feeds.asOf ?? ""),
            asOf <= DayBoundary.iso(now)
        else { throw ChaoXiError.invalid("收到过期或未来的行情。") }
        guard
            market.allSatisfy({ id, q in
                guard let c = workspace.company(id) else { return false }
                return q.code == c.code && q.stockId == id && q.market == c.market && q.currency == c.currency
                    && q.hasValidIndex && q.last.isFinite && q.last > 0 && q.change.isFinite
                    && q.last - q.change > 0 && DayBoundary.stamp(q.asOf) != nil && q.asOf <= asOf
                    && q.asOf >= (workspace.quote(id)?.asOf ?? "") && q.curve.allSatisfy { $0.isFinite && $0 >= 0 }
            })
        else { throw ChaoXiError.invalid("行情标的、币种或日期不符，未覆盖旧行情。") }
        if let periods {
            guard periods.count == 4,
                periods.allSatisfy({ s in
                    s.range(of: "^[+−-]?[0-9]{1,6}(\\.[0-9]{1,4})?%$", options: .regularExpression) != nil
                })
            else { throw ChaoXiError.invalid("周期收益率格式不正确。") }
        }
        if let curves,
            curves.count != 4
                || !curves.allSatisfy({ $0.count <= 12000 && $0.count > 1 && $0.allSatisfy(\.isFinite) })
        {
            throw ChaoXiError.invalid("曲线数据无效。")
        }
        if let valuations {
            let etfs = Set(workspace.allCompanies.filter(\.isETF).map(\.id))
            for (key, series) in valuations {
                let parts = key.split(separator: "|", maxSplits: 1)
                guard parts.count == 2, etfs.contains(String(parts[0])), !String(parts[1]).trimmed.isEmpty,
                    !series.isEmpty, series.count <= 12000, Set(series.map(\.date)).count == series.count,
                    series.allSatisfy({ $0.value.isFinite && DayBoundary.stamp($0.date) != nil && $0.date <= asOf })
                else {
                    throw ChaoXiError.invalid("估值序列含有未知标的、无效或重复日期。")
                }
            }
        }
        if let rates {
            let day = rateDay ?? asOf
            guard day <= asOf, day >= (workspace.local.optionsValue.rateDate ?? ""), !rates.isEmpty else {
                throw ChaoXiError.invalid("参考汇率日期无效或已过期。")
            }
        }
        var archive = workspace.local.priceHistory ?? PortfolioHistory()
        var input = history ?? PortfolioHistory()
        let companies = workspace.allCompanies
        let allowed = Set(companies.map(PortfolioHistory.key))
        guard Set(input.prices.keys).isSubset(of: allowed),
              Set(input.fx.keys).isSubset(of: Set(companies.map(\.currency) + ["HKD", "USD", "HKD.sh", "HKD.sz"])),
              (Array(input.prices.values) + Array(input.fx.values)).allSatisfy({ rows in
                  rows.count <= 550 && rows.allSatisfy { $0.value > 0 && $0.value.isFinite && $0.date <= asOf && DayBoundary.stamp($0.date) != nil }
              }), input.fx.values.allSatisfy({ $0.allSatisfy { $0.value <= 1000 } })
        else { throw ChaoXiError.invalid("无效的历史价格或汇率。") }
        if let rates { try workspace.updateRates(rates, date: rateDay ?? asOf) }
        var feeds = workspace.sample.feeds
        for (id, var quote) in market {
            guard let stock = workspace.company(id) else { continue }
            let key = PortfolioHistory.key(stock)
            input.prices[key, default: []].append(.init(date: quote.asOf, value: quote.last))
            if quote.curve.isEmpty {
                let points = PortfolioHistory.combine(archive.prices[key] ?? [], input.prices[key] ?? [])
                let dated = points.filter { $0.date <= quote.asOf }.suffix(60).map(\.value)
                if let previous = workspace.quote(id), previous.curve.count > dated.count {
                    var values = previous.curve
                    if previous.asOf == quote.asOf && !values.isEmpty { values.removeLast() }
                    values.append(quote.last)
                    quote.curve = Array(values.suffix(60))
                } else { quote.curve = dated }
            }
            feeds.market[id] = quote
        }
        if let rates, history == nil {
            for (key, rate) in rates where key != "CNY" {
                input.fx[key, default: []].append(.init(date: rateDay ?? asOf, value: rate))
            }
        }
        archive.merge(input, companies: companies)
        workspace.local.priceHistory = archive
        if let valuations {
            var series = feeds.valuations ?? [:]
            for (key, points) in valuations {
                var dates = [String: MeasurementPoint]()
                for item in (series[key] ?? []) + points { dates[item.date] = item }
                series[key] = Array(dates.values.sorted { $0.date < $1.date }.suffix(12000))
            }
            feeds.valuations = series
        }
        if let periods {
            feeds.periodDay = asOf
            feeds.periods = periods
            feeds.curves = curves
        } else if feeds.periods != nil {
            feeds.periodDay = feeds.periodDay ?? feeds.asOf ?? workspace.sample.day
            if feeds.periodDay == asOf, let curves { feeds.curves = curves }
        }
        feeds.asOf = asOf
        workspace.sample.feeds = feeds
        workspace.local.optionsValue.lastPrices = now
    }
    static func load(from url: String, token: String) async throws -> Self {
        var r = URLRequest(url: try HTTPSClient.address(url))
        if !token.isEmpty { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let result = try await HTTPSClient.shared.perform(r, limit: 16 * 1024 * 1024)
        return try JSONDecoder().decode(Self.self, from: result.checked())
    }
}

// The user supplies a dedicated random key. Neither the key nor the file is
// uploaded, stored in settings or shared with the synchronization transport.
struct ReceiptPackage: Codable, Equatable {
    static let limit = 128 * 1024 * 1024
    private static let header = Data("CXImages1".utf8)
    let version: Int
    let bindings: [String:String]
    let identities: [String:[String]]
    let images: [String:Data]
    private static func records(_ state: LocalEdits) throws -> [String:[String]] {
        let rows = state.records + (state.edition?.journal.entries ?? []) + (state.recycle ?? []).flatMap(\.records)
        var result: [String:[String]] = [:]
        for r in rows where r.isTrade {
            guard result[r.id] == nil else { throw ChaoXiError.invalid("成交标识不唯一。") }
            result[r.id] = [r.stockId ?? "",r.tradingAccount,r.layoFillID ?? "",r.type ?? "",r.displayDate,
                            TransactionForm.text(r.price),TransactionForm.text(r.quantity)]
        }
        return result
    }
    init(_ state: LocalEdits) throws {
        let known = try Self.records(state)
        var links = [String:String]()
        let data = state.receipts ?? [:]
        for id in known.keys {
            let key = state.receiptKeys?[id] ?? id
            if data[key] != nil { links[id] = key }
        }
        guard !links.isEmpty, Set(links.values) == Set(data.keys) else { throw ChaoXiError.invalid("没有可完整导出的成交凭证。") }
        version = 1
        bindings = links
        identities = known.filter { links[$0.key] != nil }
        images = data
    }
    func restore(into state: inout LocalEdits) throws {
        let known = try Self.records(state)
        guard version == 1, !bindings.isEmpty, Set(bindings.keys) == Set(identities.keys),
              Set(bindings.values) == Set(images.keys) else { throw ChaoXiError.invalid("凭证文件不完整。") }
        var keys = state.receiptKeys ?? [:], data = state.receipts ?? [:]
        for (id,key) in bindings {
            guard identities[id] == known[id], let bytes = images[key], !bytes.isEmpty, bytes.count <= 10_000_000,
                  keys[id] == nil || keys[id] == key, data[key] == nil || data[key] == bytes else {
                throw ChaoXiError.invalid("成交或原图与当前账本不符。")
            }
            keys[id] = key
            data[key] = bytes
        }
        state.receiptKeys = keys
        state.receipts = data
    }
    #if canImport(CryptoKit)
    func seal(_ key: String) throws -> Data {
        let plain = try JSONEncoder().encode(self)
        guard plain.count + 28 + Self.header.count <= Self.limit else { throw ChaoXiError.invalid("凭证包超过 128 MB。") }
        let secret = SymmetricKey(data:try Pairing.material(key))
        guard let bytes = try AES.GCM.seal(plain,using:secret,authenticating:Self.header).combined else {
            throw ChaoXiError.invalid("凭证加密失败。")
        }
        return Self.header + bytes
    }
    static func read(_ bytes: Data, key: String) throws -> Self {
        guard bytes.starts(with:header), bytes.count <= limit else { throw ChaoXiError.invalid("凭证包格式错误。") }
        let seal = try AES.GCM.SealedBox(combined:Data(bytes.dropFirst(header.count)))
        let secret = SymmetricKey(data:try Pairing.material(key))
        let plain = try AES.GCM.open(seal,using:secret,authenticating:header)
        return try JSONDecoder().decode(Self.self,from:plain)
    }
    #endif
}

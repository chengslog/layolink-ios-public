import Foundation

// Explicit opt-in only. No app archive, user-provided symbols, URLs or secrets.
// Run with --public-example for an HTTPS check, or --fixtures <directory> to
// replay previously downloaded public response bodies through the same parsers.
@main
struct PublicPricesProbe {
    static func main() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args == ["--public-example"] || (args.count == 2 && args.first == "--fixtures") else { return }
        let day = DayBoundary(Date())
        let now = DayBoundary.date(day.start)
        let month = String(day.iso.prefix(7)) + "-01"
        let from = DayBoundary.iso(DayBoundary.date(try DayBoundary(iso: month).adding(-10)))
        var w = try Workspace(sample: .empty(at: now), day: day)
        w.local.optionsValue.publicPrices = true
        let stocks = [
            Company(id: "cn", name: "A", code: "600519", market: "A股", currency: "CNY", status: "holding"),
            Company(id: "hk", name: "B", code: "00700", market: "港股", currency: "HKD", status: "holding")
        ]
        for stock in stocks {
            try w.saveCompany(stock)
            for channel in stock.currency == "HKD" ? ["sh", "sz"] : [""] {
                // Arbitrary synthetic pre-period position. No fill details leave the process.
                var fill = Record.new(.trades, company: stock.id, date: DayBoundary.date(try DayBoundary(iso: from).start))
                fill.price = 1
                fill.quantity = 1
                fill.fees = 0
                if !channel.isEmpty { fill.connectChannel = channel; fill.exchangeRate = 1 }
                try w.saveRecord(fill)
            }
        }
        let feed: PriceFeed
        if args.count == 1 {
            let result = try await PublicMarket.load(w, day: day.iso)
            feed = result.0
            if let warning = result.1 { print(warning) }
        } else {
            func bytes(_ name: String) throws -> Data {
                try Data(contentsOf: URL(fileURLWithPath: args[1]).appendingPathComponent(name + ".bytes"))
            }
            let quotes = PublicMarket.parse(try bytes("qt"), companies: stocks, on: day.iso)
            var history = PortfolioHistory()
            for stock in stocks {
                let raw = try bytes(stock.id == "cn" ? "sh" : "hkraw")
                history.prices[PortfolioHistory.key(stock)] = try PublicMarket.dailyCloses(
                    raw, symbol: PublicMarket.symbol(stock)!, from: from, through: day.iso)
            }
            history.fx["HKD.sh"] = try ConnectValuation.parse(bytes("sse"), route: "sh", from: from, to: day.iso)
            let first = try bytes("szse")
            var sz: [MeasurementPoint] = []
            for page in 1...max(1, try ConnectValuation.pageCount(first, page: 1)) {
                let data = try page == 1 ? first : bytes("szse\(page)")
                _ = try ConnectValuation.pageCount(data, page: page)
                sz += try ConnectValuation.parse(data, route: "sz", from: from, to: day.iso)
            }
            history.fx["HKD.sz"] = PortfolioHistory.combine([], sz)
            let fx = try PublicMarket.parseRates(bytes("spot"), for: day.iso, currencies: ["USD", "HKD"])
            feed = PriceFeed(asOf: day.iso, market: quotes, rates: fx.mapValues(\.inverse),
                             rateDay: fx.values.map(\.date).min(), history: history)
        }
        try feed.apply(to: &w, now: now)
        for stock in stocks {
            print(stock.code, "quote", w.quote(stock.id)?.asOf ?? "missing",
                  "raw", w.local.priceHistory?.prices[PortfolioHistory.key(stock)]?.count ?? 0)
        }
        for key in ["HKD.sh", "HKD.sz"] {
            let points = w.local.priceHistory?.fx[key] ?? []
            print(key, points.count, points.last?.date ?? "missing", points.last?.value ?? 0)
        }
        print("Frankfurter", feed.rateDay ?? "missing", feed.rates?.keys.sorted() ?? [])
        let monthly = w.investmentReturn(period: 1, today: day)
        print("month", monthly.days.first ?? "-", monthly.days.last ?? "-", monthly.values.count, monthly.note)
        guard monthly.values.count >= 2, feed.market.count == stocks.count, feed.rates?.count == 2
        else { throw ChaoXiError.invalid("示例行情或估值不完整") }
    }
}

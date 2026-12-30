import Foundation

// Shared by the trade preview, reader, asset list and formatting regression tests.
enum Figures {
    static func digits(_ value: Double?, _ n: Int = 2, signed: Bool = false, grouped: Bool = true) -> String {
        guard let value, value.isFinite else { return "—" }
        let amount = abs(value).formatted(.number.locale(Locale(identifier: "en_US"))
            .grouping(grouped ? .automatic : .never)
            .rounded(rule: .toNearestOrAwayFromZero)
            .precision(.fractionLength(n)))
        guard amount.contains(where: { $0 >= "1" && $0 <= "9" }) else { return amount }
        return (value < 0 ? "−" : signed ? "+" : "") + amount
    }
    static func price(_ value: Double?, minimum: Int = 2, signed: Bool = false) -> String {
        guard let value, value.isFinite else { return "—" }
        var text = digits(value, 6, signed: signed)
        while text.last == "0", (text.split(separator: ".").last?.count ?? 0) > minimum {
            text.removeLast()
        }
        return text
    }
    static func unitPrice(_ value: Double?, _ currency: String = "CNY", etf: Bool = false) -> String {
        guard let value, value.isFinite else { return "—" }
        return currency + " " + price(value, minimum: etf ? 3 : 2)
    }
    static func units(_ value: Double?) -> String {
        guard let value else { return "—" }
        return digits(value, value.rounded() == value ? 0 : 4)
    }
    static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return digits(value, signed: true, grouped: false) + "%"
    }
    static func rate(_ text: String?) -> Double? {
        guard let text else { return nil }
        guard let result = Double(
            text.replacingOccurrences(of: "% ", with: "").replacingOccurrences(of: "%", with: "")
                .replacingOccurrences(of: "−", with: "-")), result.isFinite else { return nil }
        return result
    }
    static func cash(_ value: Double?, _ currency: String = "CNY", signed: Bool = false) -> String {
        guard let value, value.isFinite else { return "—" }
        let amount = digits(abs(value))
        let sign = amount == "0.00" ? "" : value < 0 ? "−" : signed ? "+" : ""
        let unit =
            ["CNY": "¥", "USD": "$", "HKD": "HK$", "EUR": "€", "JPY": "JP¥", "GBP": "£"][currency] ?? currency
        return sign + unit + " " + amount
    }
    // Keep the plain string intact for exports, VoiceOver and matching. Only the
    // renderer replaces the separator after a known currency in a cash amount.
    private static let displaySymbol = try! NSRegularExpression(pattern: #"(?:HK\$|JP¥|[¥$€£]) (?=[0-9•])"#)
    static func currencySpans(in label: String) -> [Range<String.Index>] {
        displaySymbol.matches(in: label, range: NSRange(label.startIndex..., in: label))
            .compactMap { Range($0.range, in: label) }
    }
    static func currency(_ code: String) -> String {
        ["CNY": "人民币", "HKD": "港元", "USD": "美元", "EUR": "欧元", "JPY": "日元", "GBP": "英镑"][code] ?? code
    }
    static func date(_ day: String) -> String {
        day.count == 10 ? String(day.suffix(5)).replacingOccurrences(of: "-", with: "/") : day
    }
    static func ticks(ending day: String, length: Int = 30) -> [String] {
        guard let end = DayBoundary.stamp(day) else { return [] }
        return (0..<4).map { i in
            date(DayBoundary.iso(DayBoundary.date(end - Int64(length * (3 - i) / 3) * DayBoundary.dayLength)))
        }
    }
}

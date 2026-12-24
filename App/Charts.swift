import SwiftUI

enum Figures {
    static func digits(_ value: Double?, _ n: Int = 2, signed: Bool = false, grouped: Bool = true) -> String {
        guard let value, value.isFinite else { return "—" }
        let fmt = NumberFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.numberStyle = .decimal
        fmt.usesGroupingSeparator = grouped
        fmt.groupingSize = 3
        fmt.minimumFractionDigits = n
        fmt.maximumFractionDigits = n
        let amount = fmt.string(from: NSNumber(value: abs(value))) ?? "—"
        if abs(value) < pow(10.0, -Double(n)) * 0.5 { return amount }
        return (value < 0 ? "−" : signed ? "+" : "") + amount
    }
    static func units(_ value: Double?) -> String {
        guard let value else { return "—" }
        return digits(value, value.rounded() == value ? 0 : 4)
    }
    static func percent(_ value: Double?) -> String {
        value == nil ? "—" : digits(value, signed: true, grouped: false) + "%"
    }
    static func rate(_ text: String?) -> Double? {
        guard let text else { return nil }
        return Double(
            text.replacingOccurrences(of: "% ", with: "").replacingOccurrences(of: "%", with: "")
                .replacingOccurrences(of: "−", with: "-"))
    }
    static func cash(_ value: Double?, _ currency: String = "CNY", signed: Bool = false) -> String {
        guard let value, value.isFinite else { return "—" }
        let sign = abs(value) < 0.005 ? "" : value < 0 ? "−" : signed ? "+" : ""
        let unit =
            ["CNY": "¥", "USD": "$", "HKD": "HK$", "EUR": "€", "JPY": "JP¥", "GBP": "£"][currency] ?? currency
        return sign + unit + " " + digits(abs(value))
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

extension AppStore {
    func figure(_ value: String) -> String { isLocked ? "••••" : value }
    func colorFor(_ value: Double?) -> Color { isLocked ? .muted : .market(value) }
}

enum PrototypeLines {
    // The approved design uses separate illustrative paths for the mini chart and full chart.
    // Only the demo data may draw these paths. Imported portfolios always need genuine series.
    static let mini: [Double] = [
        0, 5, 3, 7, 6, 11, 8, 7, 11, 16, 13, 17, 18, 15, 16, 13, 11, 14, 20, 19, 22, 21, 25, 29, 26, 28, 30, 28, 33,
        35, 30, 32, 36, 41, 39, 44,
    ]
    static let demoIndex: [Double] = [
        2, 5, 4, 8, 9, 12, 8, 11, 17, 18, 21, 19, 23, 27, 24, 26, 22, 18, 21, 17, 15, 19, 22, 20, 26, 29, 28, 26,
        32, 29, 34, 32, 34, 38, 37, 41, 39, 44, 42,
    ].map { 45.0 - Double($0) }
    static let monthly: [Double] = [
        0, 2, 1, 4, 2, 7, 6, 5, 8, 6, 10, 15, 14, 12, 15, 14, 18, 17, 19, 23, 21, 19, 22, 18, 16, 18, 14, 17, 19,
        22, 20, 24, 25, 31, 30, 26, 28, 33, 31, 35, 34, 33, 36, 34, 29, 30, 26, 28, 32, 34, 32, 35, 41, 38, 39, 43,
        42, 46,
    ]
    static func returns(_ period: Int) -> [Double] {
        monthly.enumerated().map { index, value in
            switch period {
            case 0: return 45 - value
            case 1: return value
            case 2: return 23 + sin(Double(index) * 0.64) * 4 + value * 0.015
            default: return 0.8 * value + 6 * sin(Double(index) / 3) + 5
            }
        }
    }
    static let axes = [
        ["周一", "周三", "周五", "今天"], ["12/01", "12/07", "12/13", "12/19"], ["10/01", "11/01", "12/01", "今天"],
        ["1 月", "4 月", "8 月", "12 月"],
    ]
}

struct PeriodSeries {
    var note: String?
    var supplied = false
    func title(_ window: ReturnWindow) -> String {
        window.rawValue + (supplied ? "收益率 · 外部来源" : "持仓参考收益率")
    }
    let rateText: String?
    let data: [Double]
    let ticks: [String]
    let illustration: Bool
    var rate: Double? { Figures.rate(rateText) }
    var color: Color {
        if let rate { return rate > 0 ? Color(cx: 0xdb394b) : rate < 0 ? Color(cx: 0x2565d9) : Color(cx: 0x828995) }
        return Color.fog
    }
    init(_ w: Workspace, period index: Int, today: DayBoundary, mini: Bool = false) {
        let feeds = w.sample.feeds
        let end = feeds.periodDay ?? feeds.asOf ?? w.sample.day
        let preview = w.sample.source == "preview-only" && feeds.asOf == nil
        let period = min(3, max(index, 0))
        let fresh = preview || end == DayBoundary.iso(DayBoundary.date(today.start))
        let text = feeds.periods.flatMap { $0.indices.contains(period) ? $0[period].nonempty : nil }
        let genuine = feeds.curves.flatMap { $0.indices.contains(period) ? $0[period] : nil }
        illustration = preview && genuine == nil
        if !preview && !(fresh && Figures.rate(text) != nil && (genuine?.count ?? 0) >= 2) {
            let result = w.investmentReturn(period: period, today: today)
            if let value = result.values.last {
                rateText = Figures.digits(value, signed: true, grouped: false) + "%"
                data = result.values
                note = result.note
                let count = min(4, result.days.count)
                let span = max(1, count - 1)
                ticks = (0..<count).map { Figures.date(result.days[$0 * (result.days.count - 1) / span]) }
                return
            }
            note = fresh ? result.note : "估值未更新 · " + result.note
        }
        if fresh, let text, Figures.rate(text) != nil {
            supplied = !preview
            if supplied {
                note = (genuine?.count ?? 0) < 2 ? "外部来源仅提供了收益率，未提供完整走势" : "外部数据，计算口径以来源说明为准"
            }
            rateText = text
            data = genuine ?? (preview ? (mini ? PrototypeLines.mini : PrototypeLines.returns(period)) : [])
        } else {
            rateText = nil
            data = []
        }
        if preview {
            ticks = PrototypeLines.axes[period]
        } else {
            let cal = DayBoundary.calendar
            let date = DayBoundary.date(today.start)
            let units: [Calendar.Component] = [.weekOfYear, .month, .quarter, .year]
            let first = cal.dateInterval(of: units[period], for: date)?.start ?? date
            let days = cal.dateComponents([.day], from: first, to: date).day ?? 0
            ticks = Figures.ticks(ending: end, length: max(0, days))
        }
    }
}

struct TrendPlot: View {
    var values: [Double]
    var tint: Color
    var ticks: [String] = []
    var demo = false
    var mini = false
    var dashed = true
    var bands: [Double] = []
    var range: ClosedRange<Double>?
    var highlight: Int?
    var body: some View {
        VStack(spacing: 2) {
            if values.count < 2 {
                Text("暂无完整估值").cx(12).foregroundStyle(Color.fog).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let palette = Appearance.shared.theme.palette
                Canvas { context, size in draw(&context, size, palette: palette) }
                if !ticks.isEmpty {
                    HStack(spacing: 1) {
                        ForEach(Array(ticks.enumerated()), id: \.offset) { i, value in
                            if i != 0 { Spacer(minLength: 0) }
                            Text(value).cx(11).foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.68)
                        }
                    }.frame(height: 17)
                }
            }
        }.drawingGroup(opaque: false).accessibilityElement(children: .ignore)
            .accessibilityLabel("走势").accessibilityValue(description)
    }
    private var description: String {
        if demo { return "示例走势" }
        guard let first = values.first, let last = values.last else { return "暂无可用曲线" }
        return "共 \(values.count) 个数据点，从 \(Figures.digits(first)) 到 \(Figures.digits(last))"
    }
    func draw(_ context: inout GraphicsContext, _ size: CGSize, palette: AppTheme.Palette) {
        guard size.width > 5, size.height > 5, let low = (values + bands).min(), let high = (values + bands).max()
        else { return }
        let width = size.width
        let height = size.height
        func cx(_ i: Int) -> CGFloat {
            let p = CGFloat(i) / CGFloat(max(1, values.count - 1))
            return mini ? p * width : (4 + 332 * p) / 340 * width
        }
        func cy(_ v: Double) -> CGFloat {
            if demo && mini { return CGFloat(54 - 46 * v / 46) / 62 * height }
            if demo { return CGFloat(138 - v * 2.7) / 150 * height }
            let f = high > low ? (v - low) / (high - low) : 0.5
            guard f.isFinite else { return height / 2 }
            return CGFloat(128 - f * 110) / 150 * height
        }
        if dashed && !mini {
            var guide = Path()
            for y in [25, 79, 134] {
                let line = CGFloat(y) / 150 * height
                guide.move(to: CGPoint(x: 0, y: line))
                guide.addLine(to: CGPoint(x: width, y: line))
            }
            context.stroke(
                guide, with: .color(Color(cx: palette.muted).opacity(0.22)),
                style: StrokeStyle(lineWidth: 0.75, dash: [3, 4]))
        }
        for level in bands {
            var band = Path()
            band.move(to: CGPoint(x: 0, y: cy(level)))
            band.addLine(to: CGPoint(x: width, y: cy(level)))
            context.stroke(
                band, with: .color(Color(cx: palette.muted).opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        var path = Path()
        for (i, value) in values.enumerated() {
            let point = CGPoint(x: cx(i), y: cy(value))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        let last = values.count - 1
        var area = path
        area.addLine(to: CGPoint(x: cx(last), y: height))
        area.addLine(to: CGPoint(x: cx(0), y: height))
        area.closeSubpath()
        let gradient = Gradient(colors: [tint.opacity(mini ? 0.23 : 0.210), tint.opacity(0.01)])
        context.fill(area, with: .linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: height)))
        context.stroke(
            path, with: .color(tint),
            style: StrokeStyle(lineWidth: mini ? 2.2 : 1.95, lineCap: .round, lineJoin: .round))
        let focus = highlight ?? last
        if values.indices.contains(focus) {
            let x = mini ? min(width - 3, cx(focus)) : cx(focus)
            let y = cy(values[focus])
            if !mini {
                let halo = CGRect(x: x - 7, y: y - 7, width: 14, height: 14)
                context.fill(Path(ellipseIn: halo), with: .color(tint.opacity(0.18)))
                let ring = CGRect(x: x - 4.25, y: y - 4.25, width: 8.5, height: 8.5)
                context.fill(Path(ellipseIn: ring), with: .color(.white))
            }
            let point = CGRect(x: x - 3.25, y: y - 3.25, width: 6.5, height: 6.5)
            context.fill(Path(ellipseIn: point), with: .color(tint))
        }
        if let range {
            let rect = CGRect(
                x: CGFloat(range.lowerBound) * width, y: 0,
                width: CGFloat(range.upperBound - range.lowerBound) * width, height: height)
            context.fill(Path(rect), with: .color(Color(cx: palette.action).opacity(0.12)))
        }
    }
}
struct HomeReturn: View {
    @Environment(AppStore.self) var app
    var body: some View {
        let series = PeriodSeries(app.workspace, period: 1, today: app.day, mini: true)
        HStack(spacing: 0) {
            if series.rateText != nil && !app.isLocked {
                TrendPlot(values: series.data, tint: series.color, demo: series.illustration, mini: true)
                    .frame(height: 69).padding(.trailing, 10)
                Rectangle().fill(Color.hair).frame(width: 0.75, height: 61)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(app.isPreview ? "本月收益率" : series.title(.month)).cx(12).foregroundStyle(Color.muted).frame(minHeight: 19)
                Text(app.figure(series.rateText ?? "—")).cx(32, .bold).tracking(-0.7).monospacedDigit()
                    .foregroundStyle(app.colorFor(series.rate))
                    .lineLimit(1).minimumScaleFactor(0.67).frame(minHeight: 40)
                if series.rateText == nil { Text("暂无完整估值").cx(11).foregroundStyle(Color.muted) }
            }.padding(.leading, series.rateText == nil ? 0 : 18).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(minHeight: 69)
    }
}
struct StatNumber: View {
    let title: String
    let text: String
    var tint: Color
    var align: HorizontalAlignment
    init(_ title: String, _ text: String, tint: Color = .ink, align: HorizontalAlignment = .leading) {
        self.title = title
        self.text = text
        self.tint = tint
        self.align = align
    }
    var body: some View {
        VStack(alignment: align, spacing: 5) {
            Text(title).cx(12).foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.7)
            Text(text).cx(15, .semibold).monospacedDigit().foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.58)
        }.frame(
            maxWidth: .infinity,
            alignment: align == .trailing ? .trailing : align == .center ? .center : .leading)
    }
}

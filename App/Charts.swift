import SwiftUI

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
    var amount: Double?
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
        if let rate { return rate > 0 ? .chartUp : rate < 0 ? .chartDown : .chartFlat }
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
                amount = result.amount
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
    var selection: ((Int, Int) -> Void)?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(spacing: 2) {
            if values.count < 2 {
                Text("暂无完整估值").cx(12).foregroundStyle(Color.fog).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let palette = scheme == .dark ? Appearance.shared.theme.darkPalette : Appearance.shared.theme.palette
                Canvas { context, size in draw(&context, size, palette: palette) }
                    .overlay {
                        if let selection {
                            GeometryReader { proxy in
                                let axis = TrendAxis(width: proxy.size.width, count: values.count, mini: mini)
                                Color.clear.contentShape(Rectangle())
                                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                                        selection(axis.index(at: event.startLocation.x), axis.index(at: event.location.x))
                                    })
                            }
                        }
                    }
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
        let axis = TrendAxis(width: width, count: values.count, mini: mini)
        func cx(_ i: Int) -> CGFloat { axis.x(i) }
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
                band, with: .color(Color(cx: palette.chartPercentileLine)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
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
                context.fill(Path(ellipseIn: ring), with: .color(Color(cx: palette.bgCardEffective)))
            }
            let point = CGRect(x: x - 3.25, y: y - 3.25, width: 6.5, height: 6.5)
            context.fill(Path(ellipseIn: point), with: .color(tint))
        }
        if let range {
            let rect = CGRect(
                x: axis.x(Int(range.lowerBound)), y: 0,
                width: max(1, axis.x(Int(range.upperBound)) - axis.x(Int(range.lowerBound))), height: height)
            context.fill(Path(rect), with: .color(Color(cx: palette.chartSelectionBand).opacity(palette.chartSelectionAlpha)))
        }
    }
}
// All primary amounts and prices share the same scale and currency treatment
// (0.70x baseline-aligned currency symbol + 2-3pt micro-gap, never wide ASCII space).
struct HeroNumber: View {
    @Environment(\.cxLargerText) private var large
    @Environment(\.cxSmallerText) private var small
    @ScaledMetric(relativeTo: .body) private var heroPoints: CGFloat = 30
    let label: String

    init(_ label: String) { self.label = label }

    var body: some View {
        let size = heroPoints * (large ? 1.10 : small ? 0.93 : 1)
        Text(Self.formattedAmount(label, size: size, weight: .light))
            .font(.system(size: size, weight: .light))
            .financialDigits().fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(label)
    }

    static func formattedAmount(_ label: String, size: CGFloat, weight: Font.Weight) -> AttributedString {
        var text = AttributedString()
        var cursor = label.startIndex
        for span in Figures.currencySpans(in: label) {
            var prefix = AttributedString(String(label[cursor..<span.lowerBound]))
            if let sign = prefix.characters.last, sign == "+" || sign == "−" {
                prefix[prefix.characters.index(before: prefix.endIndex)...].kern = size >= 24 ? 1.0 : 0.6
            }
            text += prefix
            // HK$ and JP¥ are single units. Only the final glyph carries the gap.
            var symbol = AttributedString(String(label[span].dropLast()))
            symbol.font = Font.system(size: size * 0.70, weight: weight == .light ? .regular : weight)
            symbol[symbol.characters.index(before: symbol.endIndex)...].kern = size >= 24 ? 2.5 : 2.0
            text += symbol
            cursor = span.upperBound
        }
        text += AttributedString(String(label[cursor...]))
        return text
    }
}

struct CurrencyText: View {
    @Environment(\.cxLargerText) private var large
    @Environment(\.cxSmallerText) private var small
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    let label: String
    let size: CGFloat
    var weight: Font.Weight = .medium

    init(_ label: String, size: CGFloat, weight: Font.Weight = .medium) {
        self.label = label
        self.size = size
        self.weight = weight
    }

    var body: some View {
        let points = max(11, size * scale * (large ? 1.10 : small ? 0.93 : 1))
        Text(HeroNumber.formattedAmount(label, size: points, weight: weight))
            .font(.system(size: points, weight: weight))
            .financialDigits()
            .accessibilityLabel(label)
    }
}

// Large text uses a single vertical subtree. Avoid inserting an empty
// horizontal candidate into ViewThatFits when accessibility sizes are active.
struct FigureAlternatives<Row: View, Column: View>: View {
    @Environment(\.dynamicTypeSize) private var type
    @ViewBuilder let row: () -> Row
    @ViewBuilder let column: () -> Column

    var body: some View {
        if type.isAccessibilitySize {
            column()
        } else {
            ViewThatFits(in: .horizontal) {
                row()
                column()
            }
        }
    }
}

// Keep the last placed size in the layout pass. No observed state, text or
// unmasked copy of the view is retained when the figures are hidden.
private struct FigureHeight: Layout {
    let masked: Bool
    let type: DynamicTypeSize

    struct Cache {
        var revealed: CGSize?
        var type: DynamicTypeSize?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        if cache.type != type { cache = Cache() }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard let item = subviews.first else { return .zero }
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let size = item.sizeThatFits(ProposedViewSize(width: width, height: nil))
        guard masked, cache.type == type, let previous = cache.revealed,
              abs(size.width - previous.width) < 1 else { return size }
        return CGSize(width: size.width, height: max(size.height, previous.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        if !masked {
            cache = Cache(revealed: bounds.size, type: type)
        } else if let previous = cache.revealed, abs(bounds.width - previous.width) >= 1 {
            cache = Cache()
        }
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

private struct StableFigureHeight: ViewModifier {
    @Environment(\.dynamicTypeSize) private var type
    let masked: Bool

    func body(content: Content) -> some View {
        FigureHeight(masked: masked, type: type) { content }
    }
}

extension View {
    func stableFigureHeight(masked: Bool) -> some View {
        modifier(StableFigureHeight(masked: masked))
    }
}

// Keep the value together when the amount and its label no longer fit side by side.
struct FinancialRow<Leading: View, Value: View>: View {
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var value: () -> Value
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                leading().fixedSize()
                Spacer(minLength: 0)
                value().fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                leading().fixedSize(horizontal: false, vertical: true)
                value().fixedSize(horizontal: false, vertical: true)
            }.flexStart().padding(.vertical, 5)
        }
    }
}

private enum StackedStatsKey: EnvironmentKey { static let defaultValue = false }
private extension EnvironmentValues {
    var stackedStats: Bool {
        get { self[StackedStatsKey.self] }
        set { self[StackedStatsKey.self] = newValue }
    }
}

struct StatGrid<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 8) { content() }
            VStack(alignment: .leading, spacing: 8) { content() }
                .environment(\.stackedStats, true)
        }
    }
}

struct StatNumber: View {
    @Environment(\.stackedStats) private var stacked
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
        let caption = Text(title).cx(12).foregroundStyle(Color.muted)
        let value = CurrencyText(text, size: 15, weight: .semibold).foregroundStyle(tint)
        if stacked {
            FinancialRow { caption } value: { value }
        } else {
            VStack(alignment: align, spacing: 5) {
                caption.fixedSize()
                value.fixedSize()
            }.frame(maxWidth: .infinity,
                    alignment: align == .trailing ? .trailing : align == .center ? .center : .leading)
        }
    }
}

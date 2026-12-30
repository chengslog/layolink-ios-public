import SwiftUI
import UIKit

struct JournalBar: View {
    var options: [JournalSection]
    @Binding var selection: JournalSection
    var all = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced

    private func title(_ kind: JournalSection) -> String {
        kind == .overview && all ? "全部" : kind.rawValue
    }

    var body: some View {
        // The ETF chart is a toolbar action. Keep it in the page swipe order,
        // without squeezing six segments onto a narrow screen.
        let sections = options.filter { $0 != .index }
        let selected = Binding<Int>(
            get: { sections.firstIndex(of: selection) ?? -1 },
            set: { if sections.indices.contains($0) { selection = sections[$0] } })
        Group {
            if typeSize.isAccessibilitySize {
                let columns = typeSize >= .accessibility3 ? 2 : 3
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44), spacing: 4), count: columns), spacing: 4) {
                    ForEach(sections) { kind in
                        let on = selection == kind
                        Button {
                            withAnimation(reduced ? LayoMotion.reducedFade : LayoMotion.tabLens) { selection = kind }
                        } label: {
                            Text(title(kind))
                                .cx(14, on ? .semibold : .medium)
                                .foregroundStyle(on ? Color.ink : Color.muted)
                                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 6)
                                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                                .background {
                                    if on { SegmentThumb(shape: Capsule()) }
                                    else { Capsule().fill(Color.surfaceControl) }
                                }
                                .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(on ? .isSelected : []).cxID("section." + kind.key)
                    }
                }
            } else {
                SwitchBar(titles: sections.map(title), index: selected, compact: true,
                          key: "section", identifierKeys: sections.map(\.key))
            }
        }.pageMargins()
    }
}
extension JournalSection {
    var key: String {
        switch self {
        case .overview: return "overview"
        case .trades: return "trades"
        case .reviews: return "reviews"
        case .ideas: return "ideas"
        case .articles: return "articles"
        case .index: return "index"
        }
    }
}
// Keep the accessibility element on the control, separate from the navigation
// bar's host. A shared toolbar group compresses custom views to its 36pt inset
// and can report the host's traits instead of the selected button's traits.
private struct IndexObservationButton: UIViewRepresentable {
    @Binding var selection: JournalSection
    @Environment(\.accessibilityReduceMotion) private var reduced
    let compact: Bool

    final class Container: UIView {
        let button = UIButton(type: .custom)

        override func layoutSubviews() {
            super.layoutSubviews()
            button.frame = bounds
        }
    }

    func makeUIView(context: Context) -> Container {
        let view = Container()
        let button = view.button
        button.accessibilityIdentifier = "section.index"
        button.accessibilityLabel = JournalSection.index.rawValue
        button.isAccessibilityElement = true
        view.isAccessibilityElement = false
        view.addSubview(button)
        view.accessibilityElements = [button]
        return view
    }

    func updateUIView(_ view: Container, context: Context) {
        let button = view.button
        let observing = selection == .index
        button.addAction(UIAction(identifier: UIAction.Identifier("section.index")) { _ in
            withAnimation(reduced ? LayoMotion.reducedFade : LayoMotion.tabLens) {
                selection = selection == .index ? .overview : .index
            }
        }, for: .primaryActionTriggered)
        button.setTitle(compact ? "指数" : JournalSection.index.rawValue, for: .normal)
        button.setTitleColor(UIColor(Color.ink), for: .normal)
        button.setTitleColor(UIColor(Color.action), for: .selected)
        let font = UIFont.systemFont(ofSize: 14, weight: observing ? .bold : .semibold)
        button.titleLabel?.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: font, maximumPointSize: 16)
        button.isSelected = observing
        button.accessibilityTraits = observing ? [.button, .selected] : [.button]
    }
}

struct CompanyView: View {
    @Environment(AppStore.self) var app
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.cxPageMargin) private var pageMargin
    var stockID: String
    var current: Bool { app.path.last == .company(stockID) }
    var canTurn: Bool { current && app.editor == nil && !app.activePanel && !app.assistantOpen && !app.showMenu }
    var body: some View {
        @Bindable var model = app
        if let stock = app.workspace.company(stockID), stock.hidden != true {
            let options = JournalSection.options(for: stock)
            VStack(spacing: 0) {
                JournalBar(options: options, selection: $model.journalSection)
                content(stock, app.journalSection)
                    .id(app.journalSection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .contentShape(Rectangle())
            .swipePage(canTurn) { delta in
                guard let index = options.firstIndex(of: app.journalSection),
                    options.indices.contains(index + delta)
                else { return }
                withAnimation(reduced ? LayoMotion.reducedFade : LayoMotion.tabLens) {
                    app.journalSection = options[index + delta]
                }
            }
            .onChange(of: stock.isETF) { _, isETF in
                if !isETF && app.journalSection == .index { app.journalSection = .overview }
            }
            .secondaryNavigation(stock.name)
            .toolbar {
                if stock.isETF && app.editor == nil && !app.assistantOpen {
                    IsolatedToolbarItem(placement: .topBarTrailing) {
                        let narrow = pageMargin < PageSpacing.standardMargin
                        IndexObservationButton(selection: $model.journalSection, compact: narrow)
                            .frame(width: narrow ? ToolbarMetrics.diameter : 80, height: ToolbarMetrics.diameter)
                            .toolbarGlass(in: Capsule())
                    }
                }
            }
            .accessibilityElement(children: .contain).cxID("company." + stockID)
        }
    }
    private func content(_ stock: Company, _ section: JournalSection) -> some View {
        let records = section != .overview && section != .index
        let rows = records ? app.workspace.records(stockID, section) : []
        let empty: NoRows?
        if records && rows.isEmpty {
            empty = NoRows(
                title: "还没有" + section.rawValue,
                caption: "轻点加号开始记录",
                icon: section == .trades ? "chart" : section == .articles ? "bookmark" : "journal")
        } else if section == .index && app.workspace.quote(stock.id)?.index == nil
            && !app.workspace.valuations.contains(where: { $0.stockId == stock.id }) {
            empty = NoRows(title: "尚无指数数据", caption: "通过行情来源或投资工具添加指数观测。", icon: "chart")
        } else { empty = nil }
        return ResultScroll(empty: empty, tail: 20, top: 12) {
            LazyVStack(spacing: 12) {
                if section == .overview {
                    QuoteCard(company: stock)
                    PlanCard(company: stock)
                } else if section == .index {
                    IndexCard(company: stock)
                } else {
                    ForEach(rows, id: \.key) { row in
                        RecordCard(row: row) { app.presentRecord(row, among: rows) }
                    }
                }
            }
        }.accessibilityElement(children: .contain).cxID("company.list." + section.key)
    }
}
private struct QuoteChange: View {
    let change: Double
    let rate: Double?
    var precision = 2

    var body: some View {
        let amount = Text(Figures.price(change, minimum: precision, signed: true))
            .cx(13).financialDigits().foregroundStyle(Color.market(change))
        let percent = Text(Figures.percent(rate)).cx(16, .semibold)
            .financialDigits().foregroundStyle(Color.market(rate))
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) { amount.fixedSize(); percent.fixedSize() }
            VStack(alignment: .leading, spacing: 4) { amount; percent }
        }
    }
}

struct QuoteCard: View {
    @Environment(AppStore.self) var app
    let company: Company
    var body: some View {
        let quote = app.workspace.quote(company.id)
        let position = try? app.workspace.position(company.id)
        VStack(spacing: 0) {
            let symbol = company.market + " · " + company.code
            let market = StatusTag(text: symbol).monospacedDigit()
            let currency = StatusTag(text: Figures.currency(company.currency), tint: .muted, background: .surfaceControl)
            let source = Text(quote.map { (app.isPreview ? "示例 · " : "") + Figures.date($0.asOf) } ?? "暂无行情")
                .cx(12).monospacedDigit().foregroundStyle(Color.muted)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    market.fixedSize()
                    currency.fixedSize()
                    Spacer(minLength: 3)
                    source.fixedSize()
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(symbol).cx(13, .semibold).monospacedDigit().foregroundStyle(Color.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        currency.fixedSize()
                        Spacer(minLength: 3)
                        source.fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            if let quote, !app.prefs.hideChanges {
                FinancialRow {
                    HeroNumber(Figures.price(quote.last, minimum: company.isETF ? 3 : 2))
                } value: {
                    QuoteChange(change: quote.change, rate: quote.percent, precision: company.isETF ? 3 : 2)
                }.frame(minHeight: 43).padding(.top, 5)
            } else {
                HeroNumber(Figures.price(quote?.last, minimum: company.isETF ? 3 : 2))
                    .flexStart().frame(minHeight: 43).padding(.top, 5)
            }
            if let quote, quote.curve.count > 1 {
                TrendPlot(
                    values: quote.curve, tint: Color.chartTrend(quote.change), ticks: Figures.ticks(ending: quote.asOf)
                )
                .frame(height: 160).padding(.top, 10).cxID("company.trend")
            } else {
                NoRows(title: "暂无价格走势").frame(height: 104)
            }
            StatGrid {
                let unit = company.isETF ? " 份" : " 股"
                StatNumber("持有数量", app.figure(Figures.units(position?.quantity) + unit))
                StatNumber("持仓市值", app.figure(Figures.cash(position?.marketValue, company.currency)))
                StatNumber(
                    "浮动盈亏", app.figure(Figures.cash(position?.floating, company.currency, signed: true)),
                    tint: app.colorFor(position?.floating), align: .trailing)
            }.padding(.top, 14).frame(minHeight: 57)
                .stableFigureHeight(masked: app.isLocked).thinLine(true).padding(.top, 13)
            if (position?.pending ?? 0) > 0 {
                Text("有待补交割信息的交易，盈亏暂不完整。").cx(12).foregroundStyle(Color.muted).flexStart().padding(.top, 10)
            } else if position == nil {
                Text("请核对历史成交记录。").cx(12).foregroundStyle(Color.danger).flexStart().padding(.top, 10)
            }
        }.padding(16.5).plate(CXRadius.card).accessibilityElement(children: .contain).cxID("company.quote")
    }
}
struct PlanCard: View {
    @Environment(AppStore.self) var app
    let company: Company
    var body: some View {
        let plan = app.workspace.plan(company.id)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("投资计划").cx(17, .bold)
                Spacer()
                Button(plan == nil ? "添加" : "编辑") { app.editor = .plan(company.id) }.cx(14, .medium)
                    .foregroundStyle(Color.sky).hitArea().cxID("plan.edit")
            }.frame(minHeight: 48)
            if let plan {
                planValue("买入逻辑", plan.buyReason)
                planValue("估值依据", plan.valuation)
                planValue("仓位上限", plan.positionLimit)
                planValue("判断失效条件", plan.invalidation)
                planValue("退出条件", plan.exit)
                planValue("下次复盘日期", plan.reviewDate)
            } else {
                Text("记录买入逻辑、估值依据与退出条件，帮助保持纪律。")
                    .cx(13).foregroundStyle(Color.muted).lineSpacing(3).padding(.bottom, 12)
            }
        }.padding(.horizontal, 16.5).padding(.top, 4).padding(.bottom, 5).plate(CXRadius.card).accessibilityElement(
            children: .contain
        ).cxID("company.plan")
    }
    @ViewBuilder func planValue(_ label: String, _ value: String?) -> some View {
        if let clean = value?.nonempty {
            let blocks = JournalBlock.parse(clean)
            VStack(alignment: .leading, spacing: 10) {
                Text(label).cx(13, .medium).foregroundStyle(Color.muted)
                ForEach(blocks.indices, id: \.self) { index in
                    JournalReading(block: blocks[index], size: 14)
                }
            }.flexStart().padding(.vertical, 12).frame(minHeight: 44).thinLine(true)
        }
    }
}

struct IndexCard: View {
    @Environment(AppStore.self) var app
    let company: Company
    @State private var selected: String?
    private var histories: [Study] { app.workspace.valuations.filter { $0.stockId == company.id } }
    var body: some View {
        let quote = app.workspace.quote(company.id)
        if let quote, let index = quote.index {
            let demo = app.isPreview && index.curve == nil && company.id == "stock-2" && app.prefs.lastPrices == nil
            let points = demo ? PrototypeLines.demoIndex : (index.curve ?? [])
            let base = index.value - index.change
            VStack(spacing: 0) {
                HStack {
                    Text(index.name + " · 标的指数").cx(13, .semibold).foregroundStyle(Color.deep)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 2)
                    Text(demo ? "近一月 · 示例" : Figures.date(quote.asOf)).cx(12).foregroundStyle(Color.muted)
                }.frame(minHeight: 20)
                FinancialRow {
                    HeroNumber(Figures.digits(index.value))
                } value: {
                    if !app.prefs.hideChanges {
                        QuoteChange(change: index.change, rate: base > 0 ? index.change / base * 100 : nil)
                    }
                }.frame(minHeight: 43).padding(.top, 5)
                if points.count > 1 {
                    TrendPlot(
                        values: points, tint: .chartTrend(index.change),
                        ticks: Figures.ticks(ending: demo ? app.day.iso : quote.asOf), demo: demo
                    )
                    .frame(height: 165).padding(.top, 10).cxID("index.trend")
                }
            }.padding(17).plate(CXRadius.card)
            if !index.measures.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("指数估值").cx(16, .bold)
                        Spacer()
                        Text(index.window ?? (demo ? "近五年分位" : "历史分位")).cx(12).foregroundStyle(Color.muted)
                    }.padding(.bottom, 9)
                    ForEach(Array(index.measures.enumerated()), id: \.offset) { i, m in
                        let series = histories.first { $0.name == m.name }
                        let tone = percentileColor(m.percentile)
                        if i > 0 { Rectangle().fill(Color.hair).frame(height: 0.5) }
                        let metric = HStack(spacing: 8) {
                            HStack(spacing: 3) {
                                Text(m.name).cx(13, .semibold).foregroundStyle(Color.deep).lineLimit(1)
                                if series != nil {
                                    Mark(selected == m.name ? "ChevronUp" : "ChevronDown", 11, .action)
                                }
                            }.frame(minWidth: 42, alignment: .leading)
                            Text(Figures.digits(m.value)).cx(14).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                                .frame(minWidth: 48, alignment: .trailing)
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.haze)
                                    Capsule().fill(tone).frame(
                                        width: g.size.width * CGFloat(min(100, max(0, m.percentile))) / 100)
                                    HStack(spacing: 0) {
                                        Spacer()
                                        Rectangle().fill(Color.white.opacity(0.75)).frame(width: 1)
                                        Spacer()
                                        Rectangle().fill(Color.white.opacity(0.75)).frame(width: 1)
                                        Spacer()
                                        Rectangle().fill(Color.white.opacity(0.75)).frame(width: 1)
                                        Spacer()
                                    }
                                }
                            }.frame(minWidth: 64, maxHeight: 6).frame(height: 6)
                            Text(Figures.digits(m.percentile, 0) + "%").cx(13, .semibold).monospacedDigit()
                                .foregroundStyle(tone).lineLimit(1).frame(minWidth: 40, alignment: .trailing)
                        }.frame(minHeight: 47).contentShape(Rectangle())
                        if series != nil {
                            Button {
                                selected = selected == m.name ? nil : m.name
                            } label: {
                                metric
                            }
                        } else {
                            metric.accessibilityElement(children: .combine)
                        }
                        if let series, selected == m.name { indexPlot(series).padding(.bottom, 12) }
                    }
                    let method = index.weighting ?? (demo ? "总市值加权" : "")
                    Text((method.isEmpty ? "" : method + " · ") + "分位表示当前估值在历史区间中的位置。")
                        .cx(12).foregroundStyle(Color.muted).padding(.top, 10)
                }.padding(17).plate(CXRadius.card)
            }
        }
        ForEach(
            histories.filter { study in quote?.index?.measures.contains(where: { $0.name == study.name }) != true }
        ) { study in
            VStack(alignment: .leading, spacing: 12) {
                Text(study.name).cx(15, .semibold)
                indexPlot(study)
            }.padding(17).plate(CXRadius.card)
        }
    }
    private func percentileColor(_ value: Double) -> Color {
        if value < 30 { return Color(cx: 0x1d9a78) }
        if value > 70 { return Color(cx: 0xd96b27) }
        return .sky
    }
    private func indexPlot(_ study: Study) -> some View {
        let report = study.report()
        return VStack(spacing: 8) {
            TrendPlot(values: report.points.map(\.value), tint: .chartFlat, dashed: false, bands: report.bands).frame(
                height: 154)
            StatGrid {
                StatNumber("最新", Figures.digits(report.current))
                StatNumber("均值", Figures.digits(report.average))
                StatNumber("历史分位", report.percentile.map { Figures.digits($0, 1) + "%" } ?? "—", align: .trailing)
            }
        }
    }
}

struct RecordCard: View {
    @Environment(AppStore.self) var app
    let row: Record
    var includeStock = false
    var open: () -> Void
    var stock: Company? { row.stockId.flatMap { app.workspace.company($0) } }
    var date: String {
        if let time = DayBoundary.stamp(row.displayDate) {
            if app.day.contains(time) { return "今天" }
            let thisYear = DayBoundary.iso(DayBoundary.date(app.day.start)).prefix(4)
            if row.displayDate.prefix(4) == thisYear {
                return DayBoundary.display(time).replacingOccurrences(of: " ", with: "")
            }
        }
        return row.displayDate
    }
    private var sectionStyle: (Color, Color) {
        switch row.section {
        case .trades: return (.action, .surfaceTint)
        case .reviews: return (Color.auxiliary, Color.auxiliary.opacity(0.11))
        case .ideas: return (.sky, .surfaceTint)
        case .articles: return (.warn, .surfaceWarn)
        default: return (.muted, .surfaceControl)
        }
    }
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                if includeStock {
                    HStack(spacing: 6) {
                        if let name = stock?.visibleName {
                            Text(name).cx(12, .medium).foregroundStyle(Color.muted).lineLimit(1)
                        }
                        StatusTag(text: row.section.rawValue, tint: sectionStyle.0, background: sectionStyle.1)
                        Spacer(minLength: 0)
                    }.padding(.bottom, 8)
                }
                switch row.section {
                case .trades: trade
                case .articles: article
                default: note
                }
            }.stableFigureHeight(masked: app.isLocked && row.hasPrivateFigures)
                .padding(16.5).plate(CXRadius.card)
                .contentShape(RoundedRectangle(cornerRadius: CXRadius.card, style: .continuous))
        }.multilineTextAlignment(.leading).cxID("record." + row.key)
    }
    private var note: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(app.visibleHeadline(row)).cx(16, .bold).lineLimit(1)
                Spacer(minLength: 0)
                Text(date).cx(12).monospacedDigit().foregroundStyle(Color.muted)
            }.frame(minHeight: 24)
            if !(app.isLocked && row.isReportReview), let text = row.body?.nonempty {
                Text(JournalBlock.excerpt(text))
                    .cx(14).lineSpacing(4.8).foregroundStyle(Color.muted)
                    .lineLimit(2).flexStart().frame(minHeight: 44, alignment: .topLeading)
            }
        }
    }
    private var trade: some View {
        let unit = stock?.isETF == true ? " 份" : " 股"
        let currency = row.priceCurrency ?? stock?.currency ?? "CNY"
        let value = try? row.amounts(currency: currency)
        let isBuy = row.type == "buy"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                StatusTag(
                    text: row.direction,
                    tint: isBuy ? .rise : .fall,
                    background: isBuy ? .surfaceRise : .surfaceFall,
                    icon: isBuy ? "buyArrow" : "sellArrow")
                if row.isPending {
                    StatusTag(text: "待补交割", tint: .warn, background: .surfaceWarn)
                } else {
                    Text(row.connectChannel == nil ? "普通账户" : row.channelName).cx(11)
                        .foregroundStyle(Color.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(row.displayDate).cx(12).monospacedDigit().foregroundStyle(Color.muted)
                Mark("ChevronRight", CXIcon.chevron, .faint)
            }.frame(minHeight: 24)
            FinancialRow {
                CurrencyText(app.figure(Figures.cash(value?.gross, currency)), size: 22, weight: .regular)
            } value: {
                Text(app.figure(Figures.units(row.quantity) + unit + " × "
                                + Figures.price(row.price, minimum: stock?.isETF == true ? 3 : 2)))
                    .cx(14).financialDigits().foregroundStyle(Color.muted)
            }.frame(minHeight: 34)
            if !app.isLocked, let text = row.body?.nonempty ?? row.note?.nonempty {
                Text(text).cx(14).lineSpacing(4).foregroundStyle(Color.muted).lineLimit(2).flexStart()
            }
        }
    }
    private var article: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Mark("bookmark", 16)
                Text(row.source?.nonempty ?? "收藏文章").cx(12).foregroundStyle(Color.muted)
                Spacer()
                Mark("ChevronRight", CXIcon.chevron, .faint)
            }
            Text(app.visibleHeadline(row)).cx(16, .bold).lineLimit(2)
            if let note = row.note?.nonempty ?? row.body?.nonempty {
                Text(JournalBlock.excerpt(note)).cx(14).lineSpacing(4).foregroundStyle(Color.muted).lineLimit(2).flexStart()
            }
            Text(row.displayDate + (row.publishedAt == nil ? " 收藏" : " 发表")).cx(12).monospacedDigit()
                .foregroundStyle(Color.muted).padding(.top, 3)
        }
    }
}

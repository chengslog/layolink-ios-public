import SwiftUI

// The monolith is dark even in the light appearance. With Reduce Transparency the
// hero becomes a regular solid card, so every label and chart follows the card ink.
struct HeroInk {
    let solid: Bool
    var obsidian: Bool = false
    var primary: Color { solid ? .ink : .heroInkPrimary }
    var secondary: Color { solid ? .inkSecondary : .heroInkSecondary }
    var control: Color { solid ? .surfaceSoft : primary.opacity(0.08) }
    var selectedPillBg: Color { solid ? .surfaceCardSolid : obsidian ? Color(cx: 0x2D323E) : .selectedSurface }
    var selectedPillFg: Color { solid ? .ink : obsidian ? .heroInkPrimary : .ink }
    var alertFg: Color { solid ? .danger : obsidian ? .heroMarketUpFg : .danger }
    var alertBg: Color { solid ? .surfaceDanger : obsidian ? .heroMarketUpBg : .surfaceDanger }
    var separator: Color { solid ? .hair : primary.opacity(0.11) }
    func tint(_ change: Double?) -> Color { solid ? .market(change) : .heroMarket(change) }
    func tag(_ change: Double?) -> Color { solid ? .marketBackground(change) : .heroMarketBackground(change) }
    func line(_ value: Double?) -> Color {
        guard let value, abs(value) > 0.000001 else { return secondary }
        if solid { return value > 0 ? .chartUp : .chartDown }
        return value > 0 ? .heroChartUp : .heroChartDown
    }
}

struct InvestmentOverview: View {
    @Environment(AppStore.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.cxReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    @State private var showExplanation = false
    let home: Bool
    private var isObsidian: Bool { !solid && scheme == .light && Appearance.shared.theme == .softMonolith }
    private var ink: HeroInk { HeroInk(solid: solid, obsidian: isObsidian) }
    private var window: ReturnWindow { home ? .month : app.period }
    private var book: Workspace { app.workspace }
    private var privatePage: Bool { app.prefs.useBiometrics && app.isLocked }
    private var showExplanationFixture: Bool {
        #if DEBUG && targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("-ShowExplanationFixture")
        #else
        false
        #endif
    }

    var body: some View {
        let series = app.isLocked ? nil : window.feedIndex.map { PeriodSeries(book, period: $0, today: app.day, mini: home) }
        let day = !app.isLocked && (home || window == .day) ? book.referenceProfit(on: app.day) : nil
        let gain = app.isLocked ? nil : (try? book.summary())?.gain
        AirHeroCard {
            VStack(alignment: .leading, spacing: 0) {
                heading(series)
                if !home { windows }
                if home {
                    Button {
                        if privatePage { app.protectedRequest = true } else {
                            app.period = .month
                            app.switchTab(.journal)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            value(series, day: nil)
                            plot(series, day: nil)
                            separator
                            homeMetrics(day, gain: gain)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).cxID("today.return")
                } else {
                    value(series, day: day)
                    plot(series, day: day).padding(.vertical, 6)
                    separator
                    prices(gain: gain)
                    if !app.isPreview || showExplanationFixture { explanation(series) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .stableFigureHeight(masked: app.isLocked)
        }.accessibilityElement(children: .contain).cxID(home ? "today.investment" : "market.chart")
    }

    private func periodTitle(_ series: PeriodSeries?) -> String {
        if window == .day { return app.isPreview ? window.title : "单日参考盈亏" }
        if series?.amount != nil { return window.rawValue + "收益（人民币）" }
        if app.isLocked { return window.rawValue + "收益" }
        return app.isPreview ? window.title : (series?.title(window) ?? window.title)
    }

    private func heading(_ series: PeriodSeries?) -> some View {
        let period = periodTitle(series)
        let name = (home ? "投资手记 · " : "") + period
        let label = Text(name).cx(12).foregroundStyle(ink.secondary)
            .cxID(home ? "today.period" : "period.title")
        return FigureAlternatives {
            HStack(spacing: 6) {
                label.fixedSize()
                Spacer(minLength: 2)
                amountVisibility
            }
        } column: {
            VStack(alignment: .leading, spacing: 2) {
                if home {
                    HStack(spacing: 6) {
                        Text("投资手记").cx(12).foregroundStyle(ink.secondary).cxID("today.period")
                        Spacer(minLength: 2)
                        amountVisibility
                    }
                    Text(period).cx(12).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    label.fixedSize(horizontal: false, vertical: true)
                    amountVisibility
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.top, -6)
    }

    private var amountVisibility: some View {
        let action = app.isLocked ? (privatePage ? "验证身份" : "显示金额") : "隐藏金额"
        return Button {
            app.toggleAmountVisibility()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: app.isLocked ? "eye.slash" : "eye")
                    .font(.system(size: 12, weight: .regular))
                    .symbolEffect(.bounce, options: .nonRepeating, value: reduced ? false : app.isLocked)
                Text(action).cx(11, .medium)
            }.foregroundStyle(ink.secondary)
                .padding(.horizontal, 9).frame(minHeight: 26)
                .background(ink.control, in: Capsule()).frame(minHeight: 44).contentShape(Rectangle())
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(action)
        .accessibilityValue(app.isLocked ? "已隐藏" : "可见")
        .accessibilityHint(app.isLocked ? "临时显示，离开应用后重新隐藏" : "隐藏收益、曲线与报告转存的复盘")
        .cxID(home ? "today.privacy" : "portfolio.privacy")
    }

    private var windows: some View {
        HStack(spacing: 0) {
            ForEach(ReturnWindow.allCases) { option in
                let selected = window == option
                Button {
                    withAnimation(reduced ? nil : LayoMotion.tabLens) { app.period = option }
                } label: {
                    Text(option.rawValue).cx(13, selected ? .semibold : .regular, capped: true)
                        .foregroundStyle(selected ? ink.selectedPillFg : ink.secondary)
                        .lineLimit(1).minimumScaleFactor(0.86)
                        .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
                        .background {
                            if selected {
                                SegmentThumb(shape: RoundedRectangle(cornerRadius: 8, style: .continuous),
                                             fill: ink.selectedPillBg, obsidian: isObsidian)
                                    .shadow(color: solid || isObsidian ? .clear : Color.shadowCool.opacity(0.08), radius: 3, y: 1)
                            }
                        }
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityLabel(option.rawValue).accessibilityAddTraits(selected ? .isSelected : [])
                    .cxID("period." + option.id)
            }
        }
        .padding(.horizontal, 3)
        .background { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(ink.control).frame(height: 38) }
        .padding(.top, 2).padding(.bottom, 6)
        .accessibilityElement(children: .contain).cxID("period.windows")
    }

    private func value(_ series: PeriodSeries?, day: DailyProfit?) -> some View {
        let amount = window == .day ? day?.amount : series?.amount
        let text = amount == nil && window != .day ? (series?.rateText ?? "—") : Figures.cash(amount, signed: true)
        let rate = window == .day ? day?.referenceRate : series?.rate
        let label = app.isLocked ? "¥ ••••••" : text
        let heading = HeroNumber(label).foregroundStyle(ink.primary)
            .cxID(home ? "today.value" : "period.value")
        let visibleRate = app.isLocked || amount == nil ? nil : rate
        return FigureAlternatives {
            HStack(alignment: .lastTextBaseline, spacing: 9) {
                heading.fixedSize()
                if let visibleRate { tag(visibleRate) }
            }
        } column: {
            VStack(alignment: .leading, spacing: 4) {
                heading
                if visibleRate != nil || (app.isLocked && type.isAccessibilitySize) {
                    // Reserve one line on a cold masked launch. Never keep the old
                    // number around for VoiceOver or an in-flight numeric animation.
                    tag(visibleRate ?? 0)
                        .opacity(visibleRate == nil ? 0 : 1)
                        .accessibilityHidden(visibleRate == nil)
                }
            }
        }.frame(minHeight: 42, alignment: .leading)
            .transaction { if app.isLocked { $0.animation = nil } }
    }

    private func tag(_ rate: Double) -> some View {
        StatusTag(text: Figures.percent(rate), tint: ink.tint(rate), background: ink.tag(rate),
                  icon: rate > 0 ? "arrow.up.right" : rate < 0 ? "arrow.down.right" : "minus")
            .financialDigits()
    }

    @ViewBuilder private func plot(_ series: PeriodSeries?, day: DailyProfit?) -> some View {
        if app.isLocked {
            Label(privatePage ? "验证身份查看投资手记" : "收益与走势已隐藏", systemImage: "lock")
                .cx(13).foregroundStyle(ink.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: home ? 60 : 74)
        } else if let day {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(day.amount == nil ? "暂无法计算单日盈亏" : "暂无日内走势")
                        .cx(13, .medium).foregroundStyle(ink.primary).cxID("period.day.state")
                    Spacer()
                    Text(day.date).cx(12).monospacedDigit().foregroundStyle(ink.secondary).cxID("period.date")
                }
                Text(day.note).cx(12).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            }.frame(minHeight: home ? 60 : 74, alignment: .leading)
        } else if let series, series.data.count >= 2 {
            TrendPlot(values: series.data, tint: ink.line(series.rate), demo: series.illustration, mini: home)
                .frame(height: home ? 60 : 74).padding(.horizontal, 2)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(series?.rateText == nil ? "暂无完整估值" : "暂无完整走势").cx(13, .medium).foregroundStyle(ink.primary)
                if let note = series?.note {
                    Text(note).cx(12).foregroundStyle(ink.secondary).multilineTextAlignment(.leading)
                }
            }.frame(minHeight: home ? 60 : 74, alignment: .leading).cxID("period.missing")
        }
    }

    private func homeMetrics(_ day: DailyProfit?, gain: Double?) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        return layout {
            metric("今日参考", amount: day?.amount, tinted: true)
            metric("累计已落袋", amount: gain)
        }.padding(.vertical, 3)
    }

    private func metric(_ title: String, amount: Double?, tinted: Bool = false) -> some View {
        let raw = app.isLocked ? "••••" : Figures.cash(amount, signed: true)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).cx(11).foregroundStyle(ink.secondary)
            CurrencyText(raw, size: 15, weight: .medium)
                .foregroundStyle(app.isLocked ? ink.secondary : (tinted ? ink.line(amount) : ink.primary))
                .multilineTextAlignment(.leading)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var separator: some View { Rectangle().fill(ink.separator).frame(height: 0.5) }

    private func prices(gain: Double?) -> some View {
        let holdings = book.companies(.holding)
        let dates = holdings.compactMap { book.quote($0.id)?.asOf }
        let stamp = dates.min().map { " · 最早 " + Figures.date($0) + ($0 < app.day.iso ? "（缓存）" : "") } ?? ""
        let covered = app.prefs.hasPriceService || app.isPreview
        let label = covered ? "行情覆盖 \(dates.count)/\(holdings.count)" + stamp : "行情未配置"
        return HStack(spacing: 6) {
            Button { app.editor = .quoteSource } label: {
                VStack(alignment: .leading, spacing: 3) {
                    CurrencyText("累计已落袋 " + app.figure(Figures.cash(gain, signed: true)), size: 13, weight: .medium)
                        .foregroundStyle(ink.primary)
                    Text(label).cx(11).foregroundStyle(ink.secondary)
                }.multilineTextAlignment(.leading).frame(minHeight: 44)
            }.cxID("portfolio.prices")
            Spacer(minLength: 0)
            if app.prefs.hasPriceService {
                Button {
                    Task { await app.requestPrices() }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .symbolEffect(.pulse, isActive: app.quoteBusy && !reduced)
                        .font(.system(size: 14)).frame(width: 30, height: 30).foregroundStyle(ink.secondary)
                        .background(ink.control, in: Circle()).hitArea()
                }.accessibilityLabel(app.quoteBusy ? "更新中" : "刷新行情")
                    .disabled(app.quoteBusy || app.inTransfer).cxID("portfolio.refresh")
            } else if !app.isPreview {
                Button("设置行情来源") { app.editor = .quoteSource }.cx(12, .medium).foregroundStyle(ink.primary)
                    .frame(minHeight: 44).cxID("portfolio.setup")
            }
        }.padding(.top, 4)
    }

    @ViewBuilder private func explanation(_ series: PeriodSeries?) -> some View {
        if let issue = app.serviceIssue, app.prefs.hasPriceService {
            Text(issue).cx(11).foregroundStyle(ink.secondary)
        }
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(reduced ? LayoMotion.reducedFade : LayoMotion.containerLayout) {
                    showExplanation.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Text("计算说明").cx(12, .medium).foregroundStyle(ink.secondary)
                    Spacer(minLength: 4)
                    Mark(showExplanation ? "ChevronDown" : "ChevronRight", CXIcon.chevron, ink.secondary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showExplanation ? "已展开" : "已收起")
            .cxID("portfolio.explanation")
            if showExplanation {
                VStack(alignment: .leading, spacing: 5) {
                    if series?.supplied != true { Text(InvestmentReturn.explanation) }
                    if let series, series.data.count >= 2, let note = series.note { Text(note) }
                    let stocks = book.companies(.holding)
                    if stocks.contains(where: { $0.currency != "CNY" }) {
                        Text("参考汇率 · " + (app.prefs.rateDate ?? "暂无日期"))
                        if app.prefs.publicPrices == true && stocks.contains(where: { $0.currency == "HKD" }) {
                            Text("港股按沪深港股通结算买入价折算，未标渠道按沪市")
                        }
                    }
                }
                .cx(12).foregroundStyle(ink.secondary)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true).flexStart()
                .padding(.bottom, 6)
            }
        }
    }
}

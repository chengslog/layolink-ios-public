import SwiftUI

// The monolith is dark even in the light appearance. With Reduce Transparency the
// hero becomes a regular solid card, so every label and chart follows the card ink.
struct HeroInk {
    let solid: Bool
    var primary: Color { solid ? .ink : .heroInkPrimary }
    var secondary: Color { solid ? .inkSecondary : .heroInkSecondary }
    var control: Color { solid ? .surfaceSoft : primary.opacity(0.065) }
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
    @Environment(\.cxReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.cxLargerText) private var large
    @Environment(\.cxSmallerText) private var small
    @ScaledMetric(relativeTo: .body) private var heroPoints: CGFloat = 30
    let home: Bool
    private var ink: HeroInk { HeroInk(solid: solid) }
    private var window: ReturnWindow { home ? .month : app.period }
    private var book: Workspace { app.workspace }
    private var privatePage: Bool { app.prefs.useBiometrics && app.isLocked }

    var body: some View {
        let series = app.isLocked ? nil : window.feedIndex.map { PeriodSeries(book, period: $0, today: app.day, mini: home) }
        let day = !app.isLocked && (home || window == .day) ? book.referenceProfit(on: app.day) : nil
        let gain = app.isLocked ? nil : (try? book.summary())?.gain
        AirHeroCard {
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
                        if !app.isLocked {
                            separator
                            homeMetrics(day, gain: gain)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).cxID("today.return")
            } else {
                value(series, day: day)
                plot(series, day: day).padding(.vertical, 6)
                separator
                prices(gain: gain)
                if !app.isLocked && !app.isPreview { explanation(series) }
            }
        }.accessibilityElement(children: .contain).cxID(home ? "today.investment" : "market.chart")
    }

    private func title(_ series: PeriodSeries?) -> String {
        let prefix = home ? "投资手记 · " : ""
        if window == .day { return app.isPreview ? window.title : "单日参考盈亏" }
        if series?.amount != nil { return prefix + window.rawValue + "收益（人民币）" }
        if app.isLocked { return prefix + window.rawValue + "收益" }
        return prefix + (app.isPreview ? window.title : (series?.title(window) ?? window.title))
    }

    private func heading(_ series: PeriodSeries?) -> some View {
        HStack(spacing: 6) {
            Text(title(series)).cx(12).foregroundStyle(ink.secondary)
                .fixedSize(horizontal: false, vertical: true).cxID(home ? "today.period" : "period.title")
            Spacer(minLength: 2)
            let action = app.isLocked ? (privatePage ? "验证身份" : "显示金额") : "隐藏金额"
            Button {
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
        }.padding(.top, -6)
    }

    private var windows: some View {
        HStack(spacing: 0) {
            ForEach(ReturnWindow.allCases) { option in
                let selected = window == option
                Button {
                    withAnimation(reduced ? nil : LayoMotion.tabLens) { app.period = option }
                } label: {
                    Text(option.rawValue).cx(13, selected ? .semibold : .regular, capped: true)
                        .foregroundStyle(selected ? Color.ink : ink.secondary)
                        .lineLimit(1).minimumScaleFactor(0.86)
                        .frame(maxWidth: .infinity, minHeight: 27)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.surfaceCardSolid)
                                    .shadow(color: solid ? .clear : Color.shadowCool.opacity(0.08), radius: 3, y: 1)
                            }
                        }
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityLabel(option.rawValue).accessibilityAddTraits(selected ? .isSelected : [])
                    .cxID("period." + option.id)
            }
        }.padding(.horizontal, 3)
            .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ink.control).frame(height: 33) }
            .accessibilityElement(children: .contain).cxID("period.windows")
    }

    private func value(_ series: PeriodSeries?, day: DailyProfit?) -> some View {
        let amount = window == .day ? day?.amount : series?.amount
        let text = amount == nil && window != .day ? (series?.rateText ?? "—") : Figures.cash(amount, signed: true)
        let rate = window == .day ? day?.referenceRate : series?.rate
        let label = app.isLocked ? "¥ ••••••" : text
        let size = heroPoints * (large ? 1.10 : small ? 0.93 : 1)
        let heading = Text(formattedAmount(label, size: size))
            .font(.system(size: size, weight: .light)).tracking(-size * 0.03)
            .financialDigits().foregroundStyle(ink.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(label).cxID(home ? "today.value" : "period.value")
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .lastTextBaseline, spacing: 9) {
                heading.fixedSize()
                if !app.isLocked, amount != nil, let rate { tag(rate) }
            }
            VStack(alignment: .leading, spacing: 4) {
                heading
                if !app.isLocked, amount != nil, let rate { tag(rate) }
            }
        }.frame(minHeight: 42, alignment: .leading)
            .animation(reduced ? nil : LayoMotion.tabLens, value: label)
    }

    private func formattedAmount(_ label: String, size: CGFloat) -> AttributedString {
        var text = AttributedString(label)
        if let currency = text.range(of: "¥") {
            text[currency].font = Font.system(size: max(11, size * 0.62), weight: .light)
        }
        return text
    }

    private func tag(_ rate: Double) -> some View {
        StatusTag(text: Figures.percent(rate), tint: ink.tint(rate), background: ink.tag(rate),
                  icon: rate > 0 ? "arrow.up.right" : rate < 0 ? "arrow.down.right" : "minus")
            .financialDigits()
    }

    @ViewBuilder private func plot(_ series: PeriodSeries?, day: DailyProfit?) -> some View {
        if app.isLocked {
            Label(privatePage ? "验证身份查看投资手记" : "收益与走势已隐藏", systemImage: "lock")
                .cx(13).foregroundStyle(ink.secondary).frame(minHeight: 56)
        } else if let day {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(day.amount == nil ? "暂无法计算单日盈亏" : "暂无日内走势")
                        .cx(13, .medium).foregroundStyle(ink.primary).cxID("period.day.state")
                    Spacer()
                    Text(day.date).cx(12).monospacedDigit().foregroundStyle(ink.secondary).cxID("period.date")
                }
                Text(day.note).cx(12).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            }.frame(minHeight: 64)
        } else if let series, series.data.count >= 2 {
            TrendPlot(values: series.data, tint: ink.line(series.rate), demo: series.illustration, mini: home)
                .frame(height: home ? 60 : 74).padding(.horizontal, 2)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(series?.rateText == nil ? "暂无完整估值" : "暂无完整走势").cx(13, .medium).foregroundStyle(ink.primary)
                if let note = series?.note {
                    Text(note).cx(12).foregroundStyle(ink.secondary).multilineTextAlignment(.leading)
                }
            }.frame(minHeight: 54).cxID("period.missing")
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
        VStack(alignment: .leading, spacing: 4) {
            Text(title).cx(11).foregroundStyle(ink.secondary)
            Text(Figures.cash(amount, signed: true)).cx(15, .medium).financialDigits()
                .foregroundStyle(tinted ? ink.line(amount) : ink.primary).multilineTextAlignment(.leading)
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
                    Text("累计已落袋 " + app.figure(Figures.cash(gain, signed: true))).cx(13, .medium)
                        .financialDigits().foregroundStyle(ink.primary)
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
        if let series {
            DisclosureGroup("计算说明") {
                VStack(alignment: .leading, spacing: 5) {
                    if !series.supplied { Text(InvestmentReturn.explanation) }
                    if series.data.count >= 2, let note = series.note { Text(note) }
                    let stocks = book.companies(.holding)
                    if stocks.contains(where: { $0.currency != "CNY" }) {
                        Text("参考汇率 · " + (app.prefs.rateDate ?? "暂无日期"))
                        if app.prefs.publicPrices == true && stocks.contains(where: { $0.currency == "HKD" }) {
                            Text("港股按沪深港股通结算买入价折算，未标渠道按沪市")
                        }
                    }
                }.lineSpacing(3).fixedSize(horizontal: false, vertical: true).flexStart()
            }.cx(12, .medium).tint(ink.secondary).foregroundStyle(ink.secondary).frame(minHeight: 44)
        }
    }
}

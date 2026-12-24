import SwiftUI

struct PortfolioView: View {
    @Environment(AppStore.self) var app
    @State private var searching = false
    @State private var query = ""
    @State private var requestPrivate = false
    @FocusState private var searchFocus: Bool
    private var book: Workspace { app.workspace }
    private var canSwipe: Bool {
        app.isRoot && app.tab == .journal && !searching && app.editor == nil && !app.showMenu && !app.assistantOpen
            && app.drag == nil && app.folderReveal == nil
    }
    private var index: Binding<Int> {
        Binding(get: { app.holding == .holding ? 0 : 1 }, set: { app.holding = $0 == 0 ? .holding : .closed })
    }
    var body: some View {
        ZStack(alignment: .top) {
            HomeFeed { size in
                HomeLeadGroup {
                    MainHeading(title: "投资手记", viewport: size, hint: app.isPreview ? "人民币 · 示例数据" : "人民币")
                } content: {
                    returns(width: size.width, height: size.height)
                        .swipePage(canSwipe) { step in
                            withAnimation(.easeOut(duration: 0.17)) {
                                app.period = app.period.shifted(step)
                            }
                        }
                }
                HomeGroup { holdings }
                HomeGroup { secondary }
            }.accessibilityHidden(searching).accessibilityElement(children: .contain).cxID("investment")
            if searching { searchResults }
        }.onChange(of: app.closeRequest) { _, _ in if searching { dismiss() } }
    }
    @ViewBuilder private func returns(width: CGFloat, height: CGFloat) -> some View {
        let window = app.period
        let series = window.feedIndex.map { PeriodSeries(book, period: $0, today: app.day) }
        let daily = window == .day && !app.isLocked ? book.referenceProfit(on: app.day) : nil
        let value = window == .day ? Figures.cash(daily?.amount, signed: true) : (series?.rateText ?? "—")
        let financial = window == .day ? nil : (try? book.summary())
        VStack(spacing: 0) {
            HStack {
                Text(app.isPreview ? window.title : (series?.title(window) ?? "单日参考盈亏"))
                    .cx(13).foregroundStyle(Color.muted).cxID("period.title")
                Spacer()
                Menu {
                    ForEach(ReturnWindow.allCases) { option in
                        Button {
                            app.period = option
                        } label: {
                            if window == option { Label(option.rawValue, systemImage: "checkmark") }
                            else { Text(option.rawValue) }
                        }.cxID("period." + option.id)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(window.rawValue).cx(13, .medium)
                        Mark("ChevronDown", 12)
                    }.padding(.horizontal, 12).frame(minHeight: 32)
                        .background(Color.surfaceSoft, in: Capsule()).hitArea()
                }.cxID("period.menu")
            }
            HStack(alignment: .bottom, spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.figure(value)).cx(min(44, max(31, width * 0.1)), .bold)
                        .tracking(-0.8).monospacedDigit().lineLimit(1).minimumScaleFactor(0.60)
                        .foregroundStyle(app.colorFor(daily?.amount ?? series?.rate)).frame(minHeight: 49).cxID("period.value")
                }.layoutPriority(1)
                Spacer(minLength: 0)
                if let daily {
                    VStack(alignment: .trailing, spacing: 4) {
                        if let rate = daily.referenceRate {
                            Text(Figures.percent(rate)).cx(16, .semibold).foregroundStyle(app.colorFor(rate))
                        }
                        Text(daily.date).cx(12).foregroundStyle(Color.muted).cxID("period.date")
                    }.padding(.bottom, 6)
                } else if window != .day {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(app.isPreview ? "已落袋" : "累计已落袋").cx(12).foregroundStyle(Color.muted)
                        Text(app.figure(Figures.cash(financial?.gain, signed: true))).cx(18, .bold).monospacedDigit()
                            .foregroundStyle(app.colorFor(financial?.gain)).lineLimit(1).minimumScaleFactor(0.52)
                    }.padding(.bottom, 5)
                }
            }.frame(minHeight: 52)
            let plotHeight = min(211, max(140, height * 0.28))
            Group {
                if app.isLocked {
                    VStack(spacing: 10) {
                        Mark("lock", 18, .action).frame(width: 38, height: 38)
                            .background(Color.surfaceTint, in: Circle())
                        Button {
                            if app.prefs.useBiometrics { app.protectedRequest = true } else { app.revealFigures() }
                        } label: {
                            HStack(spacing: 6) {
                                Mark("eye22", 16, .action)
                                Text("显示资金").cx(14, .semibold).foregroundStyle(Color.action)
                            }
                            .padding(.horizontal, 16).frame(minHeight: 38)
                            .background(Color.surfaceTint, in: Capsule())
                            .hitArea(96)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: plotHeight)
                } else if let daily {
                    VStack(spacing: 7) {
                        Mark("chart", 19, .action).frame(width: 38, height: 38)
                            .background(Color.surfaceTint, in: Circle())
                        Text(daily.amount == nil ? "暂无法计算单日盈亏" : "暂无日内走势")
                            .cx(14, .medium).foregroundStyle(Color.deep).cxID("period.day.state")
                        Text(daily.note).cx(12).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: plotHeight)
                } else if let series {
                    if series.data.count >= 2 {
                        TrendPlot(values: series.data, tint: series.color, ticks: series.ticks, demo: series.illustration)
                            .frame(height: plotHeight)
                    } else {
                        VStack(spacing: 8) {
                            Mark("chart", 20, .action)
                            Text(series.rateText == nil ? "暂无完整估值" : "暂无完整走势").cx(14, .medium).foregroundStyle(Color.deep)
                            if let note = series.note {
                                Text(note).cx(12).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                            }
                        }.frame(maxWidth: .infinity, minHeight: 104).cxID("period.missing")
                    }
                }
            }.frame(maxWidth: .infinity).padding(.top, 16)
            if !app.isPreview {
                if !app.isLocked && series?.supplied == false {
                    DisclosureGroup("计算说明") {
                        Text(InvestmentReturn.explanation).cx(12).lineSpacing(3).foregroundStyle(Color.muted)
                            .fixedSize(horizontal: false, vertical: true).flexStart()
                    }.cx(12, .medium).tint(Color.action).foregroundStyle(Color.muted).padding(.top, 8)
                }
                if !app.isLocked, let series, series.data.count >= 2, let note = series.note {
                    Text(note).cx(11).foregroundStyle(Color.muted).flexStart().padding(.top, 8)
                }
                priceStatus.padding(.top, 8)
            }
        }.contentShape(Rectangle()).accessibilityElement(children: .contain).cxID("market.chart")
    }
    private var priceStatus: some View {
        let holdings = book.companies(.holding)
        let dates = holdings.compactMap { book.quote($0.id)?.asOf }.sorted()
        let stamp = dates.first.map { " · 最早 " + Figures.date($0) + ($0 < app.day.iso ? "（缓存）" : "") } ?? ""
        let label = app.prefs.hasPriceService ? "行情 \(dates.count)/\(holdings.count)" + stamp : "行情未配置"
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Button { app.editor = .quoteSource } label: {
                    Text(label).cx(12, .medium).foregroundStyle(Color.action).multilineTextAlignment(.leading)
                        .frame(minHeight: 40)
                }.cxID("portfolio.prices")
                Spacer(minLength: 4)
                if app.prefs.hasPriceService {
                    Button(app.quoteBusy ? "更新中" : "刷新行情") {
                        Task { await app.requestPrices() }
                    }.cx(12, .medium).foregroundStyle(Color.action).disabled(app.quoteBusy || app.inTransfer)
                        .cxID("portfolio.refresh")
                } else {
                    Button("设置行情来源") { app.editor = .quoteSource }.cx(12, .medium).foregroundStyle(Color.action)
                        .frame(minHeight: 44).cxID("portfolio.setup")
                }
            }
            if let issue = app.serviceIssue, app.prefs.hasPriceService {
                Text(issue).cx(11).foregroundStyle(Color.muted)
            }
            if !app.isLocked && holdings.contains(where: { $0.currency != "CNY" }) {
                Text("参考汇率 · " + (app.prefs.rateDate ?? "暂无日期")).cx(11).foregroundStyle(Color.muted)
                if app.prefs.publicPrices == true && holdings.contains(where: { $0.currency == "HKD" }) {
                    Text("港股按沪深港股通结算买入价折算，未标渠道按沪市").cx(11).foregroundStyle(Color.muted)
                }
            }
        }
    }
    private var holdingsTitle: some View {
        Text("我的投资").cx(15, .semibold).foregroundStyle(Color.deep)
    }
    private var holdingsControls: some View {
        HStack(spacing: 4) {
            SwitchBar(titles: HoldingGroup.allCases.map(\.rawValue), index: index, compact: true, key: "holding")
                .frame(minWidth: 126).fixedSize(horizontal: true, vertical: false)
            IconTap("Search", "搜索公司、记录和文章", size: 18, color: .muted) {
                searching = true
                app.activePanel = true
            }.cxID("stocks.find")
        }
    }
    private var holdings: some View {
        let rows = book.companies(app.holding)
        return VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    holdingsTitle.fixedSize()
                    Spacer(minLength: 0)
                    holdingsControls
                }
                VStack(alignment: .leading, spacing: 4) {
                    holdingsTitle
                    holdingsControls
                }
            }.frame(minHeight: 52)
                .swipePage(canSwipe) { step in
                    index.wrappedValue = min(1, max(0, index.wrappedValue + step))
                }
            if rows.isEmpty {
                NoRows(
                    title: app.holding == .holding ? "暂无持有中的公司" : "暂无已结束的公司",
                    icon: "stock")
            }
            ForEach(rows) { stock in
                CompanyLink(stock: stock) { app.openCompany(stock.id) }
                    .modifier(FolderSwipe(kind: nil, id: stock.id, active: app.isRoot && !searching, panel: false))
                    .lifted(.stock(stock.id), stock.name, enabled: app.isRoot && !searching)
            }
        }.contentShape(Rectangle())
    }
    var secondary: some View {
        let showHide = app.prefs.privateFigures && !app.isLocked
        return VStack(spacing: 0) {
            direct("cash", "资金总览", count: nil) { app.go(.funds) }.thinLine().cxID("funds")
            direct("journal", "全部记录", count: book.allRecords.count) {
                app.search = ""
                app.journalFilter = .overview
                app.go(.allRecords)
            }.overlay(alignment: .bottom) {
                if showHide { Rectangle().fill(Color.hair).frame(height: 0.5) }
            }.cxID("records")
            if showHide {
                direct("eyeOff22", "隐藏资金", count: nil) { app.lockFunds() }
            }
        }
    }
    private func direct(_ icon: String, _ title: String, count: Int?, act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 13) {
                Mark(icon, 20)
                Text(title).cx(15, .medium).foregroundStyle(Color.deep)
                Spacer()
                if let count { Text("\(count)").cx(13).monospacedDigit().foregroundStyle(Color.fog) }
                Mark("ChevronRight", CXIcon.chevron, .faint)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
    }
    func dismiss() {
        searching = false
        app.activePanel = false
        query = ""
    }
    @ViewBuilder private var searchResults: some View {
        let term = query.trimmed
        let companies = book.allCompanies.filter { s in
            s.hidden != true
                && (term.isEmpty
                    || [s.name, s.market, s.code].contains { $0.localizedCaseInsensitiveContains(term) })
        }
        let matches = app.visibleRecords(term)
        Floating("搜索", icon: "Search", width: 364, dismiss: dismiss) {
            VStack(spacing: 5) {
                SearchBox(placeholder: "公司、代码、记录或文章", text: $query, id: "portfolio.query")
                    .focused($searchFocus)
                if !companies.isEmpty {
                    FieldCaption("公司与 ETF")
                    ForEach(companies) { stock in
                        CompanyLink(stock: stock) {
                            dismiss()
                            app.openCompany(stock.id)
                        }.thinLine()
                    }
                }
                if !matches.isEmpty {
                    FieldCaption("记录与文章 · \(matches.count)")
                    ForEach(Array(matches.prefix(10)), id: \.key) { row in
                        let style = searchSectionStyle(row.section)
                        Button {
                            dismiss()
                            app.presentRecord(row, among: matches, query: term)
                        } label: {
                            HStack(spacing: 8) {
                                Text(app.visibleHeadline(row)).cx(14).lineLimit(1)
                                Spacer(minLength: 4)
                                StatusTag(text: row.section.rawValue, tint: style.0, background: style.1)
                            }.frame(minHeight: 45).contentShape(Rectangle())
                        }.thinLine()
                    }
                    if matches.count > 10 {
                        TextLink("查看全部匹配记录") {
                            app.search = term
                            app.journalFilter = .overview
                            dismiss()
                            app.go(.allRecords)
                        }
                    }
                }
                if matches.isEmpty && companies.isEmpty { NoRows(title: "没有匹配的内容", icon: "Search") }
            }
        }.onAppear { searchFocus = true }
    }
    private func searchSectionStyle(_ section: JournalSection) -> (Color, Color) {
        switch section {
        case .trades: return (.action, .surfaceTint)
        case .reviews: return (Color.auxiliary, Color.auxiliary.opacity(0.11))
        case .ideas: return (.sky, .surfaceTint)
        case .articles: return (.warn, .surfaceWarn)
        default: return (.muted, .surfaceControl)
        }
    }
}

struct StockControl: View {
    @Environment(AppStore.self) private var app
    let stock: Company
    let action: FolderAction
    var close: () -> Void

    var body: some View {
        switch action {
        case .trade:
            Button { close(); app.editor = .journal(.trades, stock.id) } label: {
                SwipeLabel("交易", "chart")
            }.cxID("swipe.trade")
        case .plan:
            Button { close(); app.editor = .plan(stock.id) } label: {
                SwipeLabel("计划", "plan18")
            }.cxID("swipe.plan")
        case .edit:
            Button { close(); app.editor = .editCompany(stock.id) } label: {
                SwipeLabel("编辑", "edit18")
            }.cxID("swipe.edit")
        case .tracking:
            Button {
                close()
                var next = stock
                next.status = stock.group == .holding ? "closed" : "holding"
                app.perform(stock.group == .holding ? "已结束跟踪" : "已恢复跟踪") { try $0.saveCompany(next) }
            } label: {
                SwipeLabel(stock.group == .holding ? "结束" : "恢复", "stock")
            }.accessibilityLabel(stock.group == .holding ? "结束跟踪" : "恢复跟踪").cxID("swipe.tracking")
        case .more:
            Menu {
                ForEach([JournalSection.reviews, .ideas, .articles]) { kind in
                    Button("新增" + kind.rawValue) { close(); app.editor = .journal(kind, stock.id) }
                }
                if stock.isETF {
                    Button("查看指数") { close(); app.openCompany(stock.id, at: .index) }
                }
            } label: { SwipeLabel("更多", "more") }.cxID("swipe.more")
        case .delete:
            Button { close(); app.editor = .deleteCompany(stock.id) } label: {
                SwipeLabel("删除", "trash13", danger: true)
            }.cxID("swipe.delete")
        default: EmptyView()
        }
    }
}

struct CompanyRemoval: View {
    @Environment(AppStore.self) private var app
    let stock: Company
    var close: () -> Void
    var body: some View {
        let linked = app.workspace.companyHasLinks(stock.id)
        return Floating("删除标的", icon: "trash13", sub: stock.name + " · " + stock.code, dismiss: close) {
            if linked {
                HStack(alignment: .top, spacing: 8) {
                    Mark("info18", 16, .warn).padding(.top, 2)
                    Text("仍有关联记录、计划、指标或回收站内容，暂不能删除。结束跟踪可保留所有历史。")
                        .cx(14).foregroundStyle(Color.warn).lineSpacing(4).flexStart()
                }
                .padding(12)
                .background(Color.surfaceWarn, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
            } else {
                Text("将删除这项标的资料和对应行情。保存后可立即撤销。")
                    .cx(15).lineSpacing(4).padding(8)
            }
        } footer: {
            HStack {
                PanelButton("取消", primary: false, action: close).cxID("stock.cancel")
                if !linked {
                    PanelButton("删除", danger: true) {
                        if app.perform("已删除标的", { try $0.removeCompany(stock.id) }) { close() }
                    }.cxID("stock.confirm")
                } else if stock.group == .holding {
                    PanelButton("结束跟踪") {
                        var next = stock
                        next.status = "closed"
                        if app.perform("已结束跟踪", { try $0.saveCompany(next) }) { close() }
                    }
                }
            }
        }.onChange(of: app.closeRequest) { _, _ in close() }
    }
}

struct CompanyLink: View {
    @Environment(AppStore.self) var app
    let stock: Company
    var action: () -> Void
    var body: some View {
        let change = app.workspace.quote(stock.id)?.percent
        let duplicate = app.workspace.allCompanies.contains { $0.hidden != true && $0.id != stock.id && $0.name == stock.name }
        Button(action: action) {
            HStack(spacing: 13) {
                Mark("stock", 20)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(stock.name).cx(15, .medium).foregroundStyle(Color.deep).lineLimit(1)
                        if stock.isETF {
                            Text("ETF").cx(10, .semibold).foregroundStyle(Color.action)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.surfaceTint, in: Capsule())
                        }
                    }
                    if duplicate { Text(stock.market + " · " + stock.code).cx(11).monospacedDigit().foregroundStyle(Color.fog) }
                }
                Spacer(minLength: 3)
                if !app.prefs.hideChanges {
                    let tone = Color.market(change)
                    Text(Figures.percent(change)).cx(13, .semibold).monospacedDigit().foregroundStyle(tone)
                        .padding(.horizontal, 8).frame(minWidth: 66, minHeight: 26)
                        .background(tone.opacity(0.085), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                Mark("ChevronRight", CXIcon.chevron, .faint)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.cxID("stock." + stock.id)
    }
}

struct AllRecordsView: View {
    @Environment(AppStore.self) var app
    @State private var showSearch = false
    @FocusState private var focus: Bool
    private let kinds: [JournalSection] = [.overview, .trades, .reviews, .ideas, .articles]
    var body: some View {
        @Bindable var model = app
        let results = app.visibleRecords(app.search, section: app.journalFilter)
        VStack(spacing: 0) {
            Heading("全部记录") {
                StatusTag(text: "\(results.count)", tint: .action, background: .surfaceTint).monospacedDigit()
                if !showSearch {
                    IconTap("Search", "搜索记录", size: 19) {
                        withAnimation(.easeOut(duration: 0.18)) { showSearch = true }
                        focus = true
                    }.cxID("records.find")
                }
            }
            if showSearch {
                HStack(spacing: 8) {
                    SearchBox(placeholder: "搜索记录、文章或标的", text: $model.search).focused($focus)
                    Button("取消") {
                        app.search = ""
                        withAnimation(.easeOut(duration: 0.18)) { showSearch = false }
                        focus = false
                    }.cx(14, .medium).foregroundStyle(Color.action).hitArea().cxID("records.cancel")
                }.pageMargins().padding(.bottom, 4)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            JournalBar(options: kinds, selection: $model.journalFilter, all: true)
            let filtered = !app.search.isEmpty || app.journalFilter != .overview
            let empty = results.isEmpty ? NoRows(
                title: filtered ? "暂无符合条件的记录" : "还没有投资记录",
                icon: "journal",
                actionTitle: filtered ? "清空搜索条件" : nil,
                action: filtered ? {
                    app.search = ""
                    app.journalFilter = .overview
                    showSearch = false
                } : nil) : nil
            ResultScroll(empty: empty, tail: 14) {
                LazyVStack(spacing: 12) {
                    ForEach(results, id: \.key) { entry in
                        RecordCard(row: entry, includeStock: true) { app.presentRecord(entry, among: results, query: app.search) }
                    }
                }
            }.scrollDismissesKeyboard(.interactively)
        }.contentShape(Rectangle()).swipePage(
            app.path.last == .allRecords && app.editor == nil && !app.showMenu && !app.assistantOpen
        ) { step in
            let next = (kinds.firstIndex(of: app.journalFilter) ?? 0) + step
            if kinds.indices.contains(next) { app.journalFilter = kinds[next] }
        }.onAppear { if !app.search.isEmpty { showSearch = true } }
    }
}

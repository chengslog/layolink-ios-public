import SwiftUI

struct PortfolioView: View {
    @Environment(AppStore.self) var app
    @State private var searching = false
    @State private var query = ""
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var marketHint: String {
        if app.isPreview { return "人民币 · 示例数据" }
        if !app.prefs.hasPriceService { return "人民币 · 暂无行情" }
        return app.prefs.publicPrices == true ? "人民币 · 公开行情" : "人民币 · 自选行情"
    }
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
            HomeFeed(title: "投资手记", hint: marketHint) { _ in
                InvestmentOverview(home: false)
                    .swipePage(canSwipe) { step in
                        withAnimation(reduced ? nil : LayoMotion.tabLens) { app.period = app.period.shifted(step) }
                    }
                HomeGroup(topInset: 10, bottomInset: 8) { holdings }
                HomeGroup { secondary }
            }.accessibilityHidden(searching).accessibilityElement(children: .contain).cxID("investment")
            if searching { searchResults }
        }.onChange(of: app.closeRequest) { _, _ in if searching { dismiss() } }
    }
    private var holdings: some View {
        let rows = book.companies(app.holding)
        let labels = HoldingGroup.allCases.map { "\($0.rawValue) (\(book.companies($0).count))" }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                SwitchBar(titles: labels, index: index, compact: true, key: "holding")
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 244)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    searching = true
                    app.activePanel = true
                } label: {
                    Mark("Search", 17, .inkSecondary)
                        .frame(width: 38, height: 38)
                        .background(Color.surfaceControl, in: Circle())
                        .overlay { Circle().stroke(Color.hair, lineWidth: 0.5) }
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("搜索公司、记录和文章")
                .cxID("stocks.find")
            }
            // A 38pt track in its 44pt target leaves another 3pt below the track.
            .padding(.bottom, 12)
            .swipePage(canSwipe) { step in
                index.wrappedValue = min(1, max(0, index.wrappedValue + step))
            }
            if rows.isEmpty {
                NoRows(title: app.holding == .holding ? "暂无跟踪中的公司" : "暂无已结束的公司", icon: "stock")
            }
            ForEach(rows) { stock in
                CompanyLink(stock: stock) { app.openCompany(stock.id) }
                    .overlay(alignment: .bottom) {
                        if stock.id != rows.last?.id { Rectangle().fill(Color.hair).frame(height: 0.5) }
                    }
                    .modifier(FolderSwipe(kind: nil, id: stock.id, active: app.isRoot && !searching, panel: false))
                    .lifted(.stock(stock.id), stock.name, enabled: app.isRoot && !searching)
            }
        }.contentShape(Rectangle())
    }
    var secondary: some View {
        VStack(spacing: 0) {
            direct("cash", "资金总览", count: nil) { app.go(.funds) }.thinLine().cxID("funds")
            direct("journal", "全部记录", count: book.allRecords.count) {
                app.search = ""
                app.journalFilter = .overview
                app.go(.allRecords)
            }.cxID("records")
        }
    }
    private func direct(_ icon: String, _ title: String, count: Int?, act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 13) {
                Mark(icon, 20)
                Text(title).cx(15, .medium).foregroundStyle(Color.deep)
                Spacer()
                if let count {
                    Text("\(count)").cx(13).financialDigits().foregroundStyle(Color.muted)
                } else if app.prefs.useBiometrics {
                    Label(DeviceVerification.name, systemImage: "lock").cx(12).foregroundStyle(Color.muted)
                }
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
    @Environment(\.dynamicTypeSize) private var type
    let stock: Company
    var action: () -> Void
    var body: some View {
        let quote = app.workspace.quote(stock.id)
        let change = quote?.percent
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                if !type.isAccessibilitySize {
                    HStack(spacing: 6) {
                        identity
                        Spacer(minLength: 2)
                        price(quote, change: change).fixedSize(horizontal: true, vertical: true)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    identity
                    price(quote, change: change)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 7).frame(minHeight: 52)
                .stableFigureHeight(masked: app.isLocked).contentShape(Rectangle())
        }.cxID("stock." + stock.id)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(stock.name).cx(15, .medium).foregroundStyle(Color.ink).lineLimit(2)
            HStack(spacing: 4) {
                if stock.isETF && stock.market.uppercased() != "ETF" { StatusTag(text: "ETF") }
                Text(stock.market + " " + stock.code).cx(11).monospacedDigit().foregroundStyle(Color.muted)
            }
        }
    }

    @ViewBuilder private func price(_ quote: Quote?, change: Double?) -> some View {
        HStack(spacing: 6) {
            if app.isLocked {
                Text("••••").cx(14, .medium).foregroundStyle(Color.muted).accessibilityLabel("金额已隐藏")
                if quote != nil && !app.prefs.hideChanges {
                    StatusTag(text: "0.00%").hidden().accessibilityHidden(true)
                }
            } else if let quote {
                Text(Figures.price(quote.last, minimum: stock.isETF ? 3 : 2)).cx(14, .medium)
                    .financialDigits().foregroundStyle(Color.ink)
                if !app.prefs.hideChanges {
                    StatusTag(text: Figures.percent(change), tint: .market(change), background: .marketBackground(change),
                              icon: change.map { $0 > 0 ? "arrow.up.right" : $0 < 0 ? "arrow.down.right" : "minus" })
                        .financialDigits().fixedSize(horizontal: true, vertical: true)
                }
            } else {
                Text("暂无行情 · —").cx(12).foregroundStyle(Color.muted)
            }
        }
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
            if showSearch {
                HStack(spacing: 8) {
                    SearchBox(placeholder: "搜索记录、文章或标的", text: $model.search).focused($focus)
                    Button("取消") {
                        app.search = ""
                        withAnimation(.easeOut(duration: 0.18)) { showSearch = false }
                        focus = false
                    }.cx(14, .medium).foregroundStyle(Color.action).hitArea().cxID("records.cancel")
                }.pageMargins().padding(.top, 8).padding(.bottom, 4)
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
            ResultScroll(empty: empty, tail: 14, top: 12) {
                LazyVStack(spacing: 12) {
                    ForEach(results, id: \.key) { entry in
                        RecordCard(row: entry, includeStock: true) { app.presentRecord(entry, among: results, query: app.search) }
                    }
                }
            }.scrollDismissesKeyboard(.interactively)
        }
        .secondaryNavigation("全部记录") {
            Text("\(results.count)")
                .cx(12, .semibold, capped: true)
                .monospacedDigit()
                .foregroundStyle(Color.inkSecondary)
                .padding(.horizontal, 4)
            if !showSearch {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { showSearch = true }
                    focus = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.ink)
                }
                .accessibilityLabel("搜索记录")
                .cxID("records.find")
            }
        }
        .contentShape(Rectangle()).swipePage(
            app.path.last == .allRecords && app.editor == nil && !app.showMenu && !app.assistantOpen
        ) { step in
            let next = (kinds.firstIndex(of: app.journalFilter) ?? 0) + step
            if kinds.indices.contains(next) { app.journalFilter = kinds[next] }
        }.onAppear { if !app.search.isEmpty { showSearch = true } }
    }
}

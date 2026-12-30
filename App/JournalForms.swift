import SwiftUI
import UIKit
import UniformTypeIdentifiers

#if DEBUG && targetEnvironment(simulator)
// SwiftUI reports the entire modal for the enclosing accessibility group.
// Measure the card itself in UI tests, before its outer padding and shadow.
private struct FormBounds: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = "editor.surface"
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
#endif

struct TopForm<Fields: View>: View {
    var title: String
    var label: String = "保存"
    var cancel: (() -> Void)?
    var changed = false
    var save: () -> Void
    var dismiss: () -> Void
    @ViewBuilder var fields: () -> Fields
    @Environment(\.cxBottom) private var bottom
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var content: CGFloat = 274
    @State private var discarding = false
    var body: some View {
        GeometryReader { g in
            let spacing = PageSpacing.TopForm(available: g.size.height - bottom)
            ZStack(alignment: .top) {
                Color.surfaceMask.ignoresSafeArea().contentShape(Rectangle()).onTapGesture {
                    dismiss()
                }.accessibilityHidden(true)
                VStack(spacing: 0) {
                    HStack(spacing: 5) {
                        Group {
                            if let cancel {
                                PanelDismissButton(id: "editor.cancel") {
                                    if changed { discarding = true } else { cancel() }
                                }
                            } else {
                                PanelDismissButton(back: true, id: "editor.back", action: dismiss)
                            }
                        }
                        .frame(minWidth: 59, alignment: .leading)
                        Spacer(minLength: 0)
                        Text(title).cx(17, .bold).lineLimit(1).minimumScaleFactor(0.69).accessibilityAddTraits(
                            .isHeader)
                        Spacer(minLength: 0)
                        Button(action: save) {
                            Text(label).cx(14, .semibold).lineLimit(1).minimumScaleFactor(0.72)
                                .padding(.horizontal, 14).frame(minWidth: 59, minHeight: 44)
                        }.buttonStyle(CapsuleActionStyle()).cxID("editor.save")
                    }.padding(.horizontal, 12).frame(minHeight: PageSpacing.TopForm.bar).thinLine()
                        .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) { fields() }
                            .padding(.horizontal, 16.5).padding(.top, 12).padding(.bottom, 21)
                            .background {
                                GeometryReader { p in
                                    Color.clear.onChange(of: p.size.height, initial: true) { _, h in content = h }
                                }
                            }
                    }.frame(maxHeight: content)
                        .scrollDismissesKeyboard(.interactively).scrollBounceBehavior(.basedOnSize)
                }.frame(maxWidth: .infinity).plate(CXRadius.sheet)
                    #if DEBUG && targetEnvironment(simulator)
                    .background {
                        if ProcessInfo.processInfo.arguments.contains("-ChaoXiScreens") {
                            FormBounds()
                        }
                    }
                    #endif
                    .accessibilityElement(children: .contain).cxID("editor.form")
                    .shadow(color: Color.shadowCool.opacity(0.14), radius: 22, y: 8)
                    .pageMargins().padding(.top, spacing.top).padding(.bottom, bottom + spacing.bottom)
                    .transition(reduced ? .opacity : .scale(scale: 0.965).combined(with: .opacity))
            }
        }.accessibilityAction(.escape) { dismiss() }
            .discardDraftAlert($discarding) { cancel?() }
    }
}
extension Binding where Value == String? {
    func iso(_ fallback: Date) -> Binding<Date> {
        Binding<Date>(
            get: { wrappedValue.flatMap { DayBoundary.stamp($0) }.map(DayBoundary.date) ?? fallback },
            set: { wrappedValue = DayBoundary.iso($0) })
    }
}
struct BasketPicker: View {
    @Environment(AppStore.self) private var app
    @Binding var selection: String?
    var allowGeneral = false
    var locked = false
    private var options: [Company] { app.workspace.allCompanies.filter { $0.hidden != true } }
    func stockTitle(_ stock: Company) -> String {
        guard stock.hidden != true else { return "已隐藏标的" }
        let duplicate = options.contains { $0.id != stock.id && $0.name == stock.name }
        return stock.name + (duplicate ? " · " + stock.market + " " + stock.code : "")
    }
    @ViewBuilder var body: some View {
        if locked, let id = selection, let c = app.workspace.company(id) {
            HStack(spacing: 6) {
                Mark("stock", 16, .action)
                Text(stockTitle(c)).cx(14, .semibold).foregroundStyle(Color.deep)
            }
            .frame(minHeight: 28).accessibilityLabel("标的 " + stockTitle(c))
        } else {
            Menu {
                Picker("归属", selection: $selection.plain) {
                    Text(allowGeneral ? "不关联公司" : "请选择公司或 ETF").tag("")
                    if let id = selection, app.workspace.company(id)?.hidden == true {
                        Text("已隐藏标的").tag(id)
                    }
                    ForEach(options) { stock in Text(stockTitle(stock)).tag(stock.id) }
                }
            } label: {
                HStack {
                    Mark("stock", 18, .action)
                    let label = selection.flatMap { app.workspace.company($0) }.map(stockTitle)
                    Text(label ?? (allowGeneral ? "不关联公司" : "选择公司或 ETF")).cx(14, .medium).lineLimit(1)
                    Spacer()
                    Mark("ChevronDown", 13, .muted)
                }.fieldStyle()
            }.cxID("stock.picker")
        }
    }
}

// Ignore marked pinyin until the input method commits it. Keep this transient text out of saved drafts.
private struct SymbolInput: UIViewRepresentable {
    @Environment(\.cxLargerText) private var large
    @Environment(\.cxSmallerText) private var small
    @ScaledMetric(relativeTo: .body) private var typeScale: CGFloat = 1
    let change: (String) -> Void
    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.placeholder = "输入名称或证券代码"
        field.font = UIFont.systemFont(ofSize: 15)
        field.accessibilityIdentifier = "company.lookup"
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.clearButtonMode = .always
        field.returnKeyType = .done
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.addTarget(field, action: #selector(UIResponder.resignFirstResponder), for: .editingDidEndOnExit)
        return field
    }
    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.change = change
        field.textColor = UIColor(Color.ink)
        field.tintColor = UIColor(Color.action)
        field.font = .systemFont(ofSize: max(13, 15 * typeScale * (large ? 1.10 : small ? 0.93 : 1)))
        field.attributedPlaceholder = NSAttributedString(string: "输入名称或证券代码",
                                                          attributes: [.foregroundColor: UIColor(Color.placeholderInk)])
    }
    func makeCoordinator() -> Coordinator { Coordinator(change) }
    final class Coordinator: NSObject {
        var change: (String) -> Void
        init(_ callback: @escaping (String) -> Void) { change = callback }
        @MainActor @objc func changed(_ field: UITextField) {
            change(field.markedTextRange == nil ? field.text ?? "" : "")
        }
    }
}

struct CompanyEditor: View {
    @Environment(AppStore.self) var app
    @Environment(\.scenePhase) var phase
    var company: Company?
    @State private var draft: Company
    @State private var initial: Company?
    @State private var search = SecuritySearch()
    @State private var manual = false
    @State private var selected: SecurityMatch?
    @State private var currencyEdited = false
    @State private var other = false
    @FocusState private var focus: Bool
    private var key: String { company.map { "edit-stock-" + $0.id } ?? "new-company" }
    init(company: Company?) {
        self.company = company
        _draft = State(
            initialValue: company
                ?? Company(
                    id: UUID().uuidString, name: "", code: "", market: "A股", currency: "CNY", status: "holding"))
        _other = State(initialValue: company != nil)
    }
    private var newMarket: Binding<Int> {
        Binding(
            get: { Company.marketOptions.firstIndex(of: draft.market) ?? -1 },
            set: { index in
                guard Company.marketOptions.indices.contains(index) else { return }
                draft.selectMarket(Company.marketOptions[index], preserveCurrency: currencyEdited)
            })
    }
    var body: some View {
        TopForm(title: company == nil ? "添加公司或 ETF" : "编辑标的", cancel: cancel,
                changed: initial != nil && draft != initial, save: submit, dismiss: dismiss) {
            if company == nil && !manual {
                lookup
            } else {
                if company == nil {
                    HStack {
                        Text(selected?.caption ?? "手动填写").cx(13).foregroundStyle(Color.muted)
                        Spacer()
                        TextLink("重新查找") { manual = false }
                    }
                }
                fields
            }
        }.onAppear {
            guard initial == nil else { return }
            initial = draft
            if let prior = app.unpack(Company.self, key: key) {
                draft = prior
                currencyEdited = true
                other = other || prior.currency != "CNY"
                manual = true
            }
            if company == nil && manual { focus = true }
        }.onChange(of: phase) { _, p in if p == .background { keep() } }
            .onChange(of: app.closeRequest) { _, _ in dismiss() }
    }
    @ViewBuilder private var fields: some View {
        FieldCaption("证券名称")
        TextField(inputHint: "名称", text: $draft.name).fieldStyle().focused($focus).cxID("company.name")
        FieldCaption("证券代码")
        TextField(inputHint: "证券代码", text: $draft.code).fieldStyle().textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .cxID("company.code")
        if company == nil {
            VStack(alignment: .leading, spacing: 4) {
                FieldCaption(Company.marketOptions.contains(draft.market) ? "市场" : "市场 · " + draft.market)
                SwitchBar(titles: Company.marketOptions, index: newMarket, key: "company.market")
                HStack {
                    Text("币种").cx(14)
                    Spacer()
                    currencyField
                }
            }
        }
        DisclosureGroup(isExpanded: $other) {
            VStack(spacing: 8) {
                if company != nil {
                    HStack {
                        Text("市场").cx(14)
                        Spacer()
                        Menu(draft.market) {
                            ForEach(Company.marketOptions, id: \.self) { label in
                                Button(label) {
                                    draft.market = label
                                    draft.currency = label == "港股" ? "HKD" : label == "美股" ? "USD" : "CNY"
                                }
                            }
                        }.foregroundStyle(Color.sky)
                        currencyField
                    }
                }
                SwitchBar(
                    titles: ["持有中", "已结束"],
                    index: Binding(
                        get: { draft.status == "closed" ? 1 : 0 },
                        set: { draft.status = $0 == 1 ? "closed" : "holding" }),
                    compact: true, key: "company.status")
                if company != nil {
                    Toggle(
                        "从列表隐藏",
                        isOn: Binding(get: { draft.hidden == true }, set: { draft.hidden = $0 ? true : nil })
                    ).cx(14).tint(.sky).cxID("company.hide")
                }
            }.padding(.vertical, 6)
        } label: {
            Text(company == nil ? "跟踪状态" : "市场与跟踪状态").cx(13).foregroundStyle(Color.muted)
        }
    }
    private var currencyField: some View {
        TextField(inputHint: "币种", text: Binding(
            get: { draft.currency },
            set: { draft.currency = $0; currencyEdited = true }
        )).textInputAutocapitalization(.characters).autocorrectionDisabled().monospacedDigit()
            .fieldStyle().frame(minWidth: 84, maxWidth: 108)
            .accessibilityLabel("币种").cxID("company.currency")
    }
    private var lookup: some View {
        let token = search.generation
        let term = search.query
        return VStack(alignment: .leading, spacing: 6) {
            FieldCaption("证券名称或代码")
            HStack(spacing: 8) {
                Mark("Search", 15, .muted)
                SymbolInput() { search.begin($0) }.frame(height: 44)
            }.fieldStyle()
            if search.pending {
                ProgressView("查找中").frame(minHeight: 44)
            } else if search.failed {
                HStack {
                    Text("查询失败，可离线填写").cx(13)
                    Spacer()
                    TextLink("重试") { search.begin(term) }
                }
            } else if !term.isEmpty && search.results.isEmpty {
                Text("没有匹配标的，试试其他名称或代码").cx(13).foregroundStyle(Color.muted)
            }
            HStack {
                Text("仅将搜索词发给东方财富").cx(12).foregroundStyle(Color.muted)
                Spacer(minLength: 2)
                TextLink("手动输入") {
                    search.begin("")
                    selected = nil
                    manual = true
                    focus = true
                }.cxID("company.manual")
            }
            ForEach(search.results) { result in
                Button {
                    result.apply(to: &draft)
                    currencyEdited = false
                    selected = result
                    other = true
                    search.begin("")
                    manual = true
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(result.name).cx(15, .medium).lineLimit(2)
                            Text(result.caption).cx(13).monospacedDigit().foregroundStyle(Color.muted)
                        }.flexStart()
                        StatusTag(text: result.market, tint: .action, background: .surfaceTint)
                    }.frame(minHeight: 54).contentShape(Rectangle())
                }.thinLine().cxID("match." + result.id)
            }
        }.task(id: token) {
            guard !term.isEmpty else { return }
            do {
                try await Task.sleep(for: .milliseconds(320))
                try Task.checkCancellation()
                let matches = try await SecurityMatch.lookup(term)
                if !Task.isCancelled { search.finish(token, matches: matches) }
            } catch {
                if !Task.isCancelled { search.finish(token, matches: nil) }
            }
        }
    }
    func keep() {
        if app.prefs.keepInput && draft != company && (!draft.name.isEmpty || !draft.code.isEmpty) {
            app.stash(draft, key: key)
        }
    }
    func dismiss() {
        keep()
        app.editor = nil
    }
    func cancel() {
        app.discard(key)
        app.editor = nil
    }
    func submit() {
        guard company != nil || manual else {
            app.message = "请先选取候选，或点手动输入。"
            return
        }
        if app.perform(
            company == nil ? "已添加到我的投资" : "已更新标的",
            { w in
                try w.saveCompany(draft)
                w.local.workInProgress?[key] = nil
            })
        {
            app.editor = nil
            app.holding = draft.group
            app.search = ""
            app.repairRoutes()
        }
    }
}
struct PlanEditor: View {
    @Environment(AppStore.self) var app
    let stockID: String
    var body: some View {
        EditDraft(
            "投资计划", icon: "plan18", hint: app.workspace.company(stockID)?.visibleName, key: "plan-" + stockID,
            value: draft, restore: app.actionSeed == nil,
            save: { value in
                app.perform("已更新投资计划") { w in try w.savePlan(value) }
            },
            fields: { value in
                EntryText("买入逻辑", value.buyReason.plain, "例：核心竞争力、护城河与增长空间", lines: true, key: "plan.reason")
                EntryText("估值依据", value.valuation.plain, "例：PE < 15 倍或股息率 > 4%", lines: true)
                EntryText("仓位上限", value.positionLimit.plain, "例：单标的仓位上限 15%")
                EntryText("判断失效条件", value.invalidation.plain, "例：核心业务增速连续两季转负", lines: true)
                EntryText("退出条件", value.exit.plain, "例：达到目标估值或逻辑发生变化", lines: true)
                DateLine(
                    title: "下次复盘日期",
                    value: Binding(
                        get: { value.wrappedValue.reviewDate.flatMap(DayBoundary.stamp) },
                        set: { stamp in
                            value.wrappedValue.reviewDate = stamp.map { DayBoundary.iso(DayBoundary.date($0)) }
                        }), fallback: app.now)
            })
    }
    private var draft: CompanyPlan {
        var initial = app.workspace.plan(stockID) ?? .init(id: UUID().uuidString, stockId: stockID)
        if let suggestion = app.actionSeed?.body?.nonempty {
            initial.buyReason = [initial.buyReason?.nonempty, suggestion].compactMap { $0 }.joined(separator: "\n")
        }
        return initial
    }
}

struct RecordEditor: View {
    @Environment(AppStore.self) var app
    @Environment(\.scenePhase) var phase
    var section: JournalSection
    var owner: String?
    var record: Record?
    var seed: AssistantAnswer?
    @State private var draft: TransactionForm
    @State private var initial: TransactionForm?
    @State private var loaded = false
    @State private var advanced = false
    @State private var staged: Record?
    @State private var session: UUID?
    @State private var importing = false
    @State private var lookingUp = false
    @State private var clipping = false
    @State private var articleText: ClippedArticle?
    @State private var lookup: Task<Void, Never>?
    @FocusState private var focus: Field?
    private enum Field: Hashable { case title, price, units, body }
    init(section: JournalSection, owner: String?, record: Record?, seed: AssistantAnswer?) {
        self.section = section
        self.owner = owner
        self.record = record
        self.seed = seed
        _draft = State(initialValue: TransactionForm(record ?? Record.new(section, company: owner)))
    }
    var key: String { record.map { "entry-" + $0.key } ?? "new:" + section.key + ":" + (owner ?? "public") }
    var stock: Company? { draft.row.stockId.flatMap { app.workspace.company($0) } }
    var trade: Bool { section == .trades }
    var title: String { record != nil ? "编辑" + section.rawValue : Editor.journal(section, owner).title }
    var body: some View {
        if trade && app.isLocked && app.prefs.useBiometrics {
            EmptyView()
        } else if trade && app.isLocked {
            Floating("交易金额已隐藏", icon: "lock", dismiss: dismissHidden) {
                Text("显示金额后才能填写和核对交易。").cx(14).foregroundStyle(Color.muted)
                    .padding(.vertical, 8).padding(.horizontal, 4)
            } footer: {
                PanelButton("显示金额并继续") { app.revealFigures() }.cxID("trade.reveal")
            }.onChange(of: app.closeRequest) { _, _ in dismissHidden() }
        } else {
            form
        }
    }
    private var form: some View {
        TopForm(
            title: staged != nil ? "核对交易" : title, label: staged != nil ? "确认保存" : "保存",
            cancel: staged == nil ? cancel : nil, changed: initial != nil && initial != draft, save: submit, dismiss: outside
        ) {
            if let staged {
                tradeCheck(staged)
            } else {
                BasketPicker(
                    selection: $draft.row.stockId, allowGeneral: !trade, locked: owner != nil && record == nil)
                if trade { tradeFields } else { writing }
            }
        }
        .onAppear(perform: open)
        .onDisappear { lookup?.cancel() }
        .onChange(of: draft.row.url) { _, _ in articleText = nil }
        .onChange(of: draft.row.stockId) { old, next in
            if trade, let old, old != next {
                draft.clearSettlement()
            }
        }
        .onChange(of: app.closeRequest) { _, _ in outside() }
        .onChange(of: phase) { _, p in if p == .background { keep() } }
        .fileImporter(
            isPresented: $importing, allowedContentTypes: [.plainText, .utf8PlainText],
            allowsMultipleSelection: false
        ) { result in
            do {
                guard let url = try result.get().first else { return }
                let held = url.startAccessingSecurityScopedResource()
                defer { if held { url.stopAccessingSecurityScopedResource() } }
                guard let length = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, length <= 2_400_000
                else { throw ChaoXiError.invalid("文章文件过大。") }
                let body = try String(contentsOf: url, encoding: .utf8)
                guard body.nonempty != nil else { throw ChaoXiError.invalid("文件中没有可导入的正文。") }
                let title = url.deletingPathExtension().lastPathComponent
                if draft.row.body?.nonempty == nil {
                    if draft.row.title.isEmpty { draft.row.title = title }
                    draft.row.body = body
                } else {
                    articleText = ClippedArticle(host: "", title: title, content: body)
                }
            } catch {
                if (error as NSError).code != NSUserCancelledError { app.message = error.localizedDescription }
            }
        }
    }
    private func open() {
        guard !loaded else { return }
        session = app.editorSession
        loaded = true
        initial = draft
        if seed == nil, let previous = app.unpack(TransactionForm.self, key: key) {
            draft = previous
        } else if record == nil {
            var value = Record.new(section, company: owner, date: app.now)
            value.title = seed?.title ?? ""
            value.body = seed?.body ?? ""
            if section == .articles, let body = seed?.body, body.hasPrefix("https://"), !body.contains(" ") {
                value.url = body
                value.body = nil
            }
            draft = TransactionForm(value)
            if seed == nil { initial = draft }
            if trade, let seed { draft.applyTradeSuggestion(seed) }
        }
        advanced = draft.row.connectChannel != nil
        if record == nil { focus = trade ? .price : .title }
    }
    private var currentSession: Bool { !trade || (app.editingTrade && session == app.editorSession) }
    private func dismissHidden() {
        guard !loaded || currentSession else { return }
        if loaded { keep() }
        close()
    }
    private var ownsDraft: Bool { !trade || seed == nil || app.ownsTradeDraft(key, id: draft.row.id) }
    private func keep() {
        guard currentSession, loaded, app.prefs.keepInput, draft.hasContent else { return }
        guard ownsDraft else {
            app.notice("已有交易草稿，本次建议未覆盖原草稿")
            return
        }
        app.stash(draft, key: key)
    }
    private func close() {
        app.editor = nil
        app.actionSeed = nil
    }
    private func outside() {
        guard currentSession, !trade || !app.isLocked else { return }
        if staged != nil {
            staged = nil
            return
        }
        keep()
        close()
    }
    private func cancel() {
        guard currentSession, !trade || !app.isLocked else { return }
        if staged != nil {
            staged = nil
            return
        }
        if ownsDraft { app.discard(key) }
        close()
    }
    private func submit() {
        do {
            guard currentSession, !trade || (!app.isLocked && phase == .active && loaded) else { return }
            let row = try draft.final(stock: stock)
            guard !trade || row.isTrade else { throw ChaoXiError.invalid("请先选择买入或卖出。") }
            if trade && staged == nil {
                var preview = app.workspace
                try preview.saveRecord(row)
                staged = row
                focus = nil
                return
            }
            let target = staged ?? row
            let isNew = record == nil
            let clearDraft = ownsDraft
            if app.perform(
                isNew ? "已保存" + section.rawValue : "已更新记录",
                { w in
                    if isNew && w.record(key: target.key) != nil { throw ChaoXiError.invalid("这条草稿已经保存过。") }
                    if !isNew && w.record(key: target.key) == nil { throw ChaoXiError.invalid("原记录已删除，未覆盖。") }
                    try w.saveRecord(target)
                    if clearDraft { w.local.workInProgress?[key] = nil }
                })
            {
                close()
                if isNew, case .company(let id) = app.path.last, id == target.stockId {
                    app.journalSection = section
                } else if isNew, app.path.last == .allRecords {
                    app.journalFilter = section
                    app.search = ""
                }
                app.repairRoutes()
            }
        } catch { app.message = error.localizedDescription }
    }
    @ViewBuilder private var writing: some View {
        FieldCaption(section == .articles ? "文章标题" : "标题")
        TextField(inputHint: section == .articles ? "文章标题" : "标题", text: $draft.row.title, axis: .vertical)
            .lineLimit(1...3).cx(17, .semibold).focused($focus, equals: .title).fieldStyle().cxID("record.title")
        if section == .articles {
            FieldCaption("原文链接")
            TextField(inputHint: "原文链接", text: $draft.row.url.plain).keyboardType(.URL).textInputAutocapitalization(.never)
                .autocorrectionDisabled().fieldStyle().cxID("article.url")
            HStack(spacing: 9) {
                EntryText("来源", $draft.row.source.plain)
                EntryText("作者", $draft.row.author.plain)
            }
            EntryText("阅读笔记", $draft.row.note.plain, lines: true)
            HStack(spacing: 13) {
                Button("导入本地文本") { importing = true }.hitArea()
                if draft.row.url?.nonempty != nil {
                    Spacer(minLength: 0)
                    Button(clipping ? "正在摘取…" : "从原文摘取") { loadArticle() }.disabled(clipping).hitArea()
                }
            }.cx(14, .medium).foregroundStyle(Color.action)
            if let preview = articleText {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text(preview.title ?? "原文预览").cx(15, .semibold).lineLimit(2).flexStart()
                        StatusTag(text: "\(preview.content.count) 字", tint: .muted, background: .surfaceControl)
                            .monospacedDigit()
                    }
                    Text(preview.content).cx(14).lineSpacing(3).foregroundStyle(Color.muted).lineLimit(4)
                    HStack(spacing: 8) {
                        Button {
                            articleText = nil
                        } label: {
                            Text("取消").cx(13, .medium).foregroundStyle(Color.muted)
                                .padding(.horizontal, 14).frame(minHeight: 44)
                                .background(Color.surfaceControl, in: Capsule())
                        }
                        Spacer()
                        Button {
                            if draft.row.title.isEmpty { draft.row.title = preview.title ?? "" }
                            if draft.row.source?.nonempty == nil, let source = preview.host.nonempty { draft.row.source = source }
                            draft.row.body = preview.content
                            articleText = nil
                        } label: {
                            Text(draft.row.body?.nonempty == nil ? "填入正文" : "替换当前正文")
                                .cx(13, .semibold).padding(.horizontal, 14).frame(minHeight: 44)
                        }.buttonStyle(CapsuleActionStyle())
                    }
                }.padding(12).background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
                            .stroke(Color.hair, lineWidth: 0.7)
                    }
            }
        }
        FieldCaption(section == .articles ? "摘要或正文" : "正文")
        TextField(
            inputHint: section == .ideas ? "记下观察…" : section == .articles ? "摘要或正文" : "回看当时的判断、结果和原因…",
            text: $draft.row.body.plain, axis: .vertical
        )
        .lineLimit(5...15).padding(.vertical, 10).focused($focus, equals: .body).fieldStyle().cxID("record.body")
        DatePicker(
            section == .articles ? "发表日期" : "日期",
            selection: section == .articles ? $draft.row.publishedAt.iso(app.now) : $draft.row.date.iso(app.now),
            displayedComponents: .date
        )
        .cx(14).datePickerStyle(.compact)
    }
    @ViewBuilder private var tradeFields: some View {
        let code = stock?.currency ?? "CNY"
        let unit = stock?.isETF == true ? "份" : "股"
        if draft.needsDirection == true {
            HStack(spacing: 8) {
                Mark("info18", 16, .action)
                Text("交易方向待核对，请选择买入或卖出。").cx(13, .semibold).foregroundStyle(Color.warn).flexStart()
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.surfaceTint, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous)
                    .stroke(Color.borderAccent, lineWidth: 0.8)
            }
            .cxID("trade.direction.required")
        }
        HStack(spacing: 2) {
            ForEach(["buy", "sell"], id: \.self) { type in
                let buy = type == "buy"
                let on = draft.row.type == type
                Button {
                    draft.chooseDirection(type)
                } label: {
                    Text(buy ? "买入" : "卖出").cx(14, on ? .semibold : .regular)
                        .foregroundStyle(on ? (buy ? Color.rise : Color.fall) : Color.muted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(
                            on ? Color.selectedSurface : Color.clear,
                            in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous))
                }.accessibilityAddTraits(on ? .isSelected : []).cxID("trade." + type)
            }
        }.padding(3).background(Color.surfaceControl, in: RoundedRectangle(cornerRadius: CXRadius.field + 2, style: .continuous))
        HStack(spacing: 10) {
            EntryText("成交价 · " + code, $draft.price, "0.00", key: "trade.price").keyboardType(.decimalPad)
                .monospacedDigit().focused($focus, equals: .price)
            EntryText("数量 · " + unit, $draft.units, stock?.isETF == true ? "份数" : "股数", key: "trade.units")
                .keyboardType(.decimalPad).monospacedDigit().focused($focus, equals: .units)
        }
        Text("只记入手记，不会下单").cx(13).foregroundStyle(Color.muted).flexStart().padding(.bottom, 10).thinLine()
        HStack(spacing: 9) {
            VStack(spacing: 5) {
                FieldCaption("日期")
                DatePicker("日期", selection: $draft.row.date.iso(app.now), displayedComponents: .date).labelsHidden()
                    .datePickerStyle(.compact)
                    .frame(maxWidth: .infinity, minHeight: 44).background(
                        Color.surfaceInset, in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous))
            }
            VStack(spacing: 5) {
                FieldCaption("渠道")
                Menu {
                    Button("其他市场") {
                        draft.row.connectChannel = nil
                        draft.pending = false
                    }
                    if code == "HKD" {
                        Button("沪市港股通") {
                            draft.row.connectChannel = "sh"
                            draft.feeCurrency = "CNY"
                            advanced = true
                        }
                        Button("深市港股通") {
                            draft.row.connectChannel = "sz"
                            draft.feeCurrency = "CNY"
                            advanced = true
                        }
                    }
                } label: {
                    HStack {
                        Text(draft.row.connectChannel == nil ? "其他市场" : draft.row.channelName).lineLimit(1)
                            .minimumScaleFactor(0.68)
                        Spacer(minLength: 0)
                        Mark("ChevronDown", 13, .muted)
                    }.fieldStyle()
                }
            }
        }
        if draft.row.connectChannel != nil {
            Toggle("费用待补，暂记成交", isOn: $draft.pending).cx(14).tint(.sky)
        }
        if !draft.pending {
            EntryText(
                code == "CNY" ? "费用" : "费用 · " + (draft.feeCurrency.nonempty ?? code), $draft.fee, "按交割单填写",
                key: "trade.fee"
            ).keyboardType(.decimalPad)
        }
        if code != "CNY" { settlement(code) }
        EntryText("账户别名", $draft.row.layoAccount.plain, "历史未分配请留空", key:"trade.account")
        EntryText("成交编号", $draft.row.layoFillID.plain, "券商成交编号（可选）", key:"trade.fill")
        EntryText("交易理由", $draft.row.body.plain, "补充这次交易的理由", lines: true, key: "trade.reason")
        if app.isPreview && record == nil {
            Button("填入示例成交 · 100 股 × 28") {
                draft.units = "100"
                draft.price = "28"
                draft.fee = "2"
                focus = nil
            }.cx(13).foregroundStyle(Color.action).hitArea().cxID("trade.sample")
        }
    }
    private func loadArticle() {
        guard let target = draft.row.url?.nonempty else { return }
        clipping = true
        focus = nil
        articleText = nil
        lookup = Task {
            defer { clipping = false }
            do {
                let result = try await ClippedArticle.read(target)
                if !Task.isCancelled, draft.row.url?.nonempty == target { articleText = result }
            } catch { if !Task.isCancelled { app.message = error.localizedDescription } }
        }
    }
    private func loadRate(_ code: String) {
        guard let date = draft.row.date, let owner = draft.row.stockId else { return }
        let prior = draft.rate
        lookingUp = true
        focus = nil
        lookup = Task {
            defer { lookingUp = false }
            do {
                let fx = try await PublicMarket.rates(for: date, currencies: [code])
                guard !Task.isCancelled, currentSession, !app.isLocked, staged == nil, draft.row.date == date, draft.row.stockId == owner, draft.rate == prior,
                    stock?.currency == code, draft.row.connectChannel == nil, let rate = fx[code]
                else { return }
                try draft.useReference(rate)
            } catch { if !Task.isCancelled { app.message = error.localizedDescription } }
        }
    }
    private func settlement(_ code: String) -> some View {
        DisclosureGroup("汇率与交割", isExpanded: $advanced) {
            VStack(alignment: .leading, spacing: 9) {
                if !draft.pending {
                    SwitchBar(
                        titles: [code, "CNY"],
                        index: Binding(
                            get: { draft.feeCurrency == "CNY" ? 1 : 0 },
                            set: { draft.feeCurrency = $0 == 1 ? "CNY" : code }),
                        compact: true, key: "trade.feeCurrency")
                }
                EntryText("成交日汇率", $draft.rate, "1 " + code + " 折合的人民币").keyboardType(.decimalPad)
                if draft.row.connectChannel == nil, ["HKD", "USD"].contains(code) {
                    Button(lookingUp ? "正在查询…" : "查询成交日参考汇率") { loadRate(code) }.disabled(lookingUp).cx(14, .medium)
                        .hitArea()
                    if let fx = draft.row.tradeFx, fx.source == "Frankfurter 日参考汇率",
                        fx.rateToCny == Double(draft.rate)
                    {
                        Footnote("参考日 \(fx.date) · 以券商实际交割为准")
                    } else {
                        Footnote("仅向 Frankfurter 发送币种和日期。")
                    }
                }
                EntryText("实际成交金额 · CNY", $draft.turnover, "不含费用").keyboardType(.decimalPad)
                EntryText("实际发生金额 · CNY", $draft.net, "含费用的实际收支").keyboardType(.decimalPad)
                DateLine(
                    title: "交收日",
                    value: Binding(
                        get: { draft.row.settlementDate.flatMap(DayBoundary.stamp) },
                        set: { stamp in
                            draft.row.settlementDate = stamp.map { DayBoundary.iso(DayBoundary.date($0)) }
                        }), fallback: app.now)
            }.padding(.top, 8)
        }.cx(14).foregroundStyle(Color.action)
    }
    private func tradeCheck(_ record: Record) -> some View {
        let currency = stock?.currency ?? "CNY"
        let unit = stock?.isETF == true ? " 份" : " 股"
        let numbers = try? record.amounts(currency: currency)
        let isBuy = record.type == "buy"
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                StatusTag(
                    text: record.direction,
                    tint: isBuy ? .rise : .fall,
                    background: isBuy ? .surfaceRise : .surfaceFall,
                    icon: isBuy ? "buyArrow" : "sellArrow")
                Text(stock?.visibleName ?? "标的").cx(18, .bold).foregroundStyle(Color.ink).lineLimit(1)
                Spacer(minLength: 4)
                StatusTag(
                    text: record.isPending ? "待补交割" : "已确认",
                    tint: record.isPending ? .warn : .success,
                    background: record.isPending ? .surfaceWarn : .surfaceSuccess).fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("成交金额").cx(12).foregroundStyle(Color.muted)
                CurrencyText(Figures.cash(numbers?.gross, currency), size: 28, weight: .light)
                    .foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                receiptRow("市场与代码", stock.map { $0.market + " " + $0.code } ?? "未指定")
                receiptRow("账户", record.tradingAccount)
                receiptRow("成交编号", record.layoFillID?.nonempty ?? "未填写")
                receiptRow("成交日期", record.displayDate)
                receiptRow("交易渠道", record.channelName)
                receiptRow("币种", Figures.currency(currency) + " · " + currency)
                receiptRow("成交单价", Figures.unitPrice(record.price, currency, etf: stock?.isETF == true))
                receiptRow("成交数量", Figures.units(record.quantity) + unit)
                receiptRow(
                    "费用",
                    record.pendingFees ? "待补" : Figures.cash(record.fees, record.feesCurrency ?? currency),
                    warn: record.pendingFees)
                if currency != "CNY" {
                    receiptRow("成交汇率", numbers?.rate.map { Figures.digits($0, 6) } ?? "待补", warn: numbers?.rate == nil)
                }
                if let amount = numbers?.netCNY {
                    receiptRow(record.type == "buy" ? "实际支出" : "实际收入", Figures.cash(amount), emphasis: true, last: true)
                } else {
                    HStack(spacing: 6) {
                        Mark("info18", 14, .warn)
                        Text("交割信息不完整，人民币金额暂缺。").cx(12).foregroundStyle(Color.warn).flexStart()
                    }.padding(.vertical, 10)
                }
            }
            .padding(.vertical, 4)
            if let body = record.body?.nonempty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("交易理由").cx(12, .medium).foregroundStyle(Color.muted)
                    Text(body).cx(14).foregroundStyle(Color.deep).lineSpacing(4).flexStart()
                }
                .padding(12)
                .background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
            }
            PanelButton("返回修改", primary: false) { staged = nil }.cxID("trade.revise")
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain).cxID("trade.confirmation")
    }
    private func receiptRow(_ label: String, _ value: String, emphasis: Bool = false, warn: Bool = false, last: Bool = false) -> some View {
        let caption = Text(label).cx(13, emphasis ? .semibold : .regular)
            .foregroundStyle(emphasis ? Color.deep : Color.muted)
        let figure = CurrencyText(value, size: emphasis ? 15 : 14, weight: emphasis ? .semibold : .medium)
            .foregroundStyle(warn ? Color.warn : Color.ink)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                caption.fixedSize()
                Spacer(minLength: 4)
                figure.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                caption
                figure.fixedSize(horizontal: false, vertical: true)
            }.padding(.vertical, 8).flexStart()
        }
        .accessibilityElement(children: .combine)
        .frame(minHeight: 38)
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(Color.hair).frame(height: 0.5) }
        }
    }
}

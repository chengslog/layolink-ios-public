import Foundation
import Observation

enum AppTab: String, CaseIterable, Identifiable {
    case today = "今天"
    case tasks = "待办"
    case journal = "投资"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .today: return "sun.max"
        case .tasks: return "checkmark.circle"
        case .journal: return "chart.line.uptrend.xyaxis"
        }
    }
    var testID: String {
        switch self {
        case .today: return "today"
        case .tasks: return "tasks"
        case .journal: return "journal"
        }
    }
}

enum Screen: Hashable {
    case tasks(TaskScope)
    case company(String)
    case record(String)
    case catalog
    case proposals
    case allRecords
    case funds
    case settings
    case appearance
    case advanced
    case transfer
    case service
    case tracking
    case rates
    case studies
    case recycle
    case privacy

    var isSettingsScreen: Bool {
        switch self {
        case .settings, .appearance, .advanced, .transfer, .service, .tracking, .rates, .studies, .recycle, .privacy:
            return true
        default:
            return false
        }
    }
}

enum Editor: Identifiable, Hashable {
    case group(Directory)
    case newCompany
    case journal(JournalSection, String?)
    case editGroup(Directory, String)
    case folderAction(Directory, String, FolderAction)
    case editCompany(String)
    case deleteCompany(String)
    case plan(String)
    case entry(String)
    case proposal(String)
    case cash
    case movement
    case study(String?)
    case quoteSource
    case dates(String)

    var id: String {
        switch self {
        case .folderAction(let kind, let key, let action): return action.rawValue + kind.key + key
        case .editGroup(let kind, let key): return "edit" + kind.key + key
        case .deleteCompany(let id): return "delete-stock-" + id
        case .editCompany(let id): return "edit-stock-" + id
        case .plan(let id): return "plan-" + id
        case .entry(let id): return "entry-" + id
        case .proposal(let id): return "accept-" + id
        case .cash: return "cash"
        case .movement: return "movement"
        case .study(let id): return "study-" + (id ?? "")
        case .quoteSource: return "quotes"
        case .dates(let key): return "dates-" + key
        case .group(let dir): return "new-" + dir.key
        case .newCompany: return "new-company"
        case .journal(let section, let stock): return section.rawValue + (stock ?? "")
        }
    }
    var title: String {
        switch self {
        case .folderAction(let kind, _, let action): return (action == .delete ? "删除" : "编辑") + kind.rawValue
        case .editGroup(let kind, _): return "编辑" + kind.rawValue
        case .deleteCompany: return "删除标的"
        case .editCompany: return "编辑标的"
        case .plan: return "投资计划"
        case .entry: return "编辑记录"
        case .proposal: return "核对待办"
        case .cash: return "资金配置"
        case .movement: return "资金流水"
        case .study: return "指标记录"
        case .quoteSource: return "行情来源"
        case .dates: return "图表区间"
        case .group(let dir): return "新建" + dir.rawValue
        case .newCompany: return "添加公司或 ETF"
        case .journal(let section, _):
            switch section {
            case .trades: return "记交易"
            case .reviews: return "写复盘"
            case .articles: return "收藏文章"
            default: return "记想法"
            }
        }
    }
}

@MainActor
@Observable
final class AppStore {
    var linkBusy = false
    var linkMessage = ""
    var linkIssue = false
    var linkConflicts: [Reconcile.Difference] = []
    @ObservationIgnored var linkReview: LocalEdits?
    var linkProgress: LinkProgress?
    var linkTransport = ""
    @ObservationIgnored var linkWatch: Task<Void, Never>?
    @ObservationIgnored var linkActive = true
    @ObservationIgnored var linkOperation: Task<Void, Never>?
    @ObservationIgnored var linkSession = UUID()
    @ObservationIgnored var legacyWatch = false
    @ObservationIgnored var legacyReceipts = false
    var authorizationStopped = false
    @ObservationIgnored var linkTimer: Task<Void, Never>?
    @ObservationIgnored var linkWake: (() -> Void)?
    // Navigation and interactive back gestures repeatedly evaluate page bodies.
    // Invalidate on every workspace replacement, including undo, sync and profile changes.
    private struct PageKey: Hashable {
        let scope: TaskScope
        let filter: String?
        let insertion: Insertion?

        // A draft contributes a slot, never its title, notes or check items.
        // Include everything that determines the slot's identity, date or section.
        struct Insertion: Hashable {
            let id: String
            let before: String?
            let heading: String?
            let stage: String?
            let start: Int64?
            let deadline: Int64?

            init?(_ draft: TaskDraft?) {
                guard let draft, !draft.existing else { return nil }
                id = draft.id
                before = draft.beforeID
                heading = draft.item.headingId
                stage = draft.item.goalStageId
                start = draft.item.startDate
                deadline = draft.item.deadline
            }
        }
    }
    private struct RowIndex {
        var parents = Set<String>()
        var done: [String: Bool] = [:]

        init(_ rows: [TodoItem]) {
            done.reserveCapacity(rows.count)
            for row in rows {
                if done[row.id] == nil { done[row.id] = row.done }
                if let parent = row.parentId, row.status != "canceled" { parents.insert(parent) }
            }
        }
    }
    @ObservationIgnored private var source: Workspace.TaskSource?
    @ObservationIgnored private var rowIndex: RowIndex?
    @ObservationIgnored private var counts: [TaskScope: (done: Int, total: Int)]?
    @ObservationIgnored private var aliases: [String: String]?
    @ObservationIgnored private var pageGroups: [(PageKey, [TaskBucket])] = []
    @ObservationIgnored private var liftCache: (PageKey, Bool, [RowAnchor], PlanLift?)?

    private func taskSource() -> Workspace.TaskSource {
        if let source { return source }
        let result = Workspace.TaskSource(workspace)
        source = result
        return result
    }
    private func indexedRows() -> RowIndex {
        // Observe replacements even on a hit, without copying Workspace per row.
        access(keyPath: \.workspace)
        if let rowIndex { return rowIndex }
        let result = RowIndex(taskSource().rows)
        rowIndex = result
        return result
    }
    func isCompleted(_ row: TodoItem) -> Bool {
        indexedRows().done[row.id] ?? row.done
    }
    func hasSubitems(_ id: String) -> Bool {
        indexedRows().parents.contains(id)
    }
    func directoryLabel(_ kind: Directory, _ item: GroupItem) -> String {
        guard kind == .tags else { return item.name }
        let book = workspace
        if aliases == nil { aliases = book.tagAliases() }
        return aliases?[item.id] ?? item.name
    }
    func taskProgress(_ scope: TaskScope) -> (done: Int, total: Int, ratio: Double) {
        access(keyPath: \.workspace)
        let date = day
        if counts == nil { counts = workspace.taskProgressIndex(on: date, source: taskSource()) }
        let value = counts?[scope] ?? (done: 0, total: 0)
        return (value.done, value.total, Double(value.done) / Double(max(1, value.total)))
    }
    func pageBuckets(_ scope: TaskScope, filter: String?, adding: TaskDraft?) -> [TaskBucket] {
        access(keyPath: \.workspace)
        let date = day
        let key = PageKey(scope: scope, filter: filter, insertion: PageKey.Insertion(adding))
        if let hit = pageGroups.last(where: { $0.0 == key }) { return hit.1 }
        let result = workspace.buckets(scope, day: date, filter: filter, adding: adding, source: taskSource())
        if pageGroups.count >= 6 { pageGroups.removeFirst() }
        pageGroups.append((key, result))
        return result
    }
    func todayPreview() -> [TaskBucket] {
        Workspace.todayPreview(from: pageBuckets(.list(.today), filter: nil, adding: nil))
    }
    func taskTargets(_ scope: TaskScope, filter: String?, preview: Bool) -> (rows: [RowAnchor], plan: PlanLift?) {
        access(keyPath: \.workspace)
        access(keyPath: \.day)
        let key = PageKey(scope: scope, filter: preview ? nil : filter, insertion: nil)
        if let hit = liftCache, hit.0 == key, hit.1 == preview { return (hit.2, hit.3) }
        let sections = preview ? todayPreview() : pageBuckets(scope, filter: filter, adding: nil)
        let plan = scope == .list(.upcoming) ? PlanLift(sections) : nil
        let rows = plan?.anchors ?? sections.flatMap { group -> [RowAnchor] in
            guard group.canMove else { return [] }
            var result: [RowAnchor] = []
            if case .directory(.projects, _) = scope { result.append(.heading(group.id)) }
            for row in group.rows where !row.done { result.append(.task(row.id, group.id)) }
            return result
        }
        liftCache = (key, preview, rows, plan)
        return (rows, plan)
    }
    private(set) var workspace: Workspace {
        didSet {
            source = nil
            rowIndex = nil
            counts = nil
            aliases = nil
            pageGroups.removeAll()
            liftCache = nil
            let changedProfile = workspace.sample.source != oldValue.sample.source
                || workspace.local.pairedID != oldValue.local.pairedID
            if changedProfile {
                priceDraft = nil
                priceReview = nil
                endTradeEditor(previous: oldValue)
            } else if case .entry(let key) = editor, (backgrounded || isLocked),
                      oldValue.record(key: key) != workspace.record(key: key) {
                endTradeEditor(previous: oldValue)
            }
            if changedProfile || prefs.useBiometrics != oldValue.local.optionsValue.useBiometrics
                || prefs.privateFigures != oldValue.local.optionsValue.privateFigures {
                lockFunds()
            }
        }
    }
    private(set) var day = DayBoundary(Date()) {
        didSet {
            if day != oldValue { counts = nil; pageGroups.removeAll(); liftCache = nil }
        }
    }
    var tab: AppTab = .today {
        didSet {
            if oldValue != tab {
                endTradeEditor()
                invalidateAuthentication()
            }
        }
    }
    var path: [Screen] = [] {
        didSet {
            if oldValue != path {
                #if DEBUG && targetEnvironment(simulator)
                    if case .tasks(let scope) = path.last {
                        TaskTimingProbe.active?.begin(scope: scope)
                    } else if case .tasks = oldValue.last {
                        TaskTimingProbe.active?.begin("back")
                    }
                #endif
                // The native back button, edge swipe and history menu can all pop
                // the reader via the path binding without calling back().
                if path.count < oldValue.count, case .record = oldValue.last { activeRecord = nil }
                taskFilter = nil
                endTradeEditor()
                invalidateAuthentication()
                if oldValue.last == .funds && !prefs.useBiometrics { lockFunds() }
            }
            showMenu = false
            clearUndo()
            if path.isEmpty {
                composing = false
                journalSection = .overview
            }
        }
    }
    var showMenu = false
    private(set) var editorSession = UUID()
    var editor: Editor? {
        didSet {
            if oldValue != editor {
                editorSession = UUID()
                if authenticationID != nil { invalidateAuthentication() }
            }
        }
    }
    private func tradeEditor(in book: Workspace) -> Bool {
        switch editor {
        case .journal(.trades, _): return true
        case .entry(let key): return book.record(key: key)?.section == .trades
        default: return false
        }
    }
    var editingTrade: Bool { tradeEditor(in: workspace) }
    private func endTradeEditor(previous: Workspace? = nil) {
        guard tradeEditor(in: previous ?? workspace) else { return }
        editor = nil
        actionSeed = nil
    }
    func resumeProtectedPage() {
        // Reauthentication unlocks the existing route. Only an initial tab request navigates.
        guard accessGranted, isRoot, tab != .journal, editor == nil else { return }
        switchTab(.journal)
    }
    var composing = false
    // The list and the window's drag recognizer must share the same visible rows.
    var taskFilter: String?
    var journalSection = JournalSection.overview
    var holding = HoldingGroup.holding { didSet { if holding != oldValue { clearUndo() } } }
    var message: String?
    private(set) var undo: [String]?
    @ObservationIgnored private var undoTimer: Task<Void, Never>?
    let disk: LocalArchive
    var catalog: Directory = .projects
    @ObservationIgnored var initialTaskItem: TodoItem?
    var taskDraft: TaskDraft?
    var selection: Set<String> = []
    var isSelecting = false
    var activePanel = false
    // A chat survives input-mode changes. Generation also changes on close and service switches.
    var assistantID = UUID()
    var studioGeneration = UUID()
    var remoteCardIDs = Set<UUID>()
    var explicitRevision = false
    var assistantOpen = false {
        didSet { if oldValue != assistantOpen { studioGeneration = UUID() } }
    }
    // A press can temporarily cover an existing editor. Scene callbacks may
    // arrive before the dock gets a chance to end that gesture.
    private(set) var voiceResumesEditor = false
    var voicePhase: VoicePhase = .inactive {
        didSet {
            if voicePhase == .inactive || voicePhase == .typing {
                voiceResumesEditor = false
            } else if oldValue == .typing {
                voiceResumesEditor = true
            }
        }
    }
    var spokenConversation: SpokenConversation?
    var spokenRequest: SpokenConversation.Turn?
    var assistantInput = ""
    var studio = StudioDraft()
    var priorCards: [AssistantCard] = []
    var report = LocalReport()
    var studioExpanded = false
    var assistantReply: AssistantAnswer?
    var studioRun: UUID?
    var studioFailure: String?
    var studioProgress = ""
    var sendingText = ""
    var streamingText = ""
    var failedText = ""
    var savingCards = false
    var assistantBusy = false
    var assistantSession: [AssistantMessage] = []
    var sourceText: String?
    var readerKeys: [String] = []
    var readerQuery: String?
    var activeRecord: String?
    var period = ReturnWindow.month
    var search = ""
    var journalFilter: JournalSection = .overview
    // Never persist an identity grant or infer one from the visibility of amounts.
    private(set) var accessGranted = false
    private(set) var figuresRevealed = false
    private var previewAccess = false
    private var authenticationID: UUID?
    private var backgrounded = false
    var fundsUnlocked: Bool {
        accessGranted || (isPreview && !prefs.useBiometrics && previewAccess)
    }
    func revealFigures() {
        guard !backgrounded, !prefs.useBiometrics, prefs.privateFigures else { return }
        figuresRevealed = true
    }
    func openPreviewFunds() {
        guard !backgrounded, isPreview, !prefs.useBiometrics, path.last == .funds else { return }
        previewAccess = true
    }
    func invalidateAuthentication() {
        authenticationID = nil
        protectedRequest = false
    }
    func lockFunds() {
        invalidateAuthentication()
        accessGranted = false
        previewAccess = false
        figuresRevealed = false
    }
    func fundsBackgrounded(_ value: Bool) {
        backgrounded = value
        if value { lockFunds() }
    }
    func beginAuthentication() -> UUID? {
        guard !backgrounded, authenticationID == nil else { return nil }
        let id = UUID()
        authenticationID = id
        return id
    }
    func authenticating(_ id: UUID) -> Bool { authenticationID == id && !backgrounded }
    @discardableResult func finishAuthentication(_ id: UUID, success: Bool) -> Bool {
        guard authenticating(id) else { return false }
        authenticationID = nil
        guard success else { lockFunds(); return false }
        accessGranted = true
        return true
    }
    var protectedRequest = false
    var quoteBusy = false
    var priceReview: PriceFeed?
    struct PriceDraft {
        var endpoint: String
        var automatic: Bool
        var minutes: Int
        var usePublic: Bool
        var feed: PriceFeed?
    }
    // Session-only drafts never contain the credential or alter the active service.
    @ObservationIgnored var priceDraft: PriceDraft?
    var serviceIssue: String?
    var receiptWaiting = false
    @ObservationIgnored var lastPriceAttempt: Date?
    var inTransfer = false
    var toast: String?
    private(set) var noticeID = UUID()
    private(set) var noticeDurationMs = 0
    @discardableResult func beginNotice(duration: Int) -> UUID {
        bannerTimer?.cancel()
        clearUndo()
        noticeID = UUID()
        noticeDurationMs = duration
        return noticeID
    }
    var editingContext: String?
    var metricTemplate: MetricForm?
    var selectedProject: String?
    var checkedProposal: Proposal?
    var actionSeed: AssistantAnswer?
    var folderReveal: FolderReveal?
    var folderShortcut: FolderShortcut?
    var drag: LiftState?
    var hotspots: [String: CGRect] = [:]
    var scrollRequest: String?
    var closeRequest = UUID()
    var lastIncoming: String?
    var undoLocal: LocalEdits?
    var undoTitle: String?
    @ObservationIgnored var bannerTimer: Task<Void, Never>?
    @ObservationIgnored var assistantJob: Task<Void, Never>?
    @ObservationIgnored var reminderUpdate: ((Workspace) -> Void)?
    @ObservationIgnored var pendingReminderTimer: Task<Void, Never>?
    @ObservationIgnored var undoBoundary: LocalEdits?
    @ObservationIgnored var testClock: Date?
    enum VoicePhase { case inactive, held, recording, cancelled, typing }

    convenience init() throws {
        guard let url = Bundle.main.url(forResource: "Preview", withExtension: "json") else {
            throw ChaoXiError.sample("找不到内置数据。")
        }
        let sample = try Snapshot.load(Data(contentsOf: url))
        #if DEBUG && targetEnvironment(simulator)
            let args = ProcessInfo.processInfo.arguments
            let test = args.contains("-ChaoXiScreens")
            let now = test ? DayBoundary.date(try DayBoundary(iso: sample.day).start + 9 * 3_600_000) : Date()
            let archive = try LocalArchive.appData()
            let syncFixture = test && archive.file.lastPathComponent.hasPrefix("ui-") && args.contains("-TestHomeSync")
            try self.init(sample: syncFixture ? .empty(at: now) : sample, archive: archive, now: now)
            if test { testClock = now }
            if test && archive.file.lastPathComponent.hasPrefix("ui-") {
                if args.contains("-TaskRows52") && workspace.sample.source == "preview-only" {
                    workspace.prepareTaskRows(on: day)
                    if args.contains("-TaskTiming52") { TaskTimingProbe.start() }
                }
                if let n = args.firstIndex(of:"-Scene49"), args.indices.contains(n+1) {
                    if ["today", "tasks", "journal"].contains(args[n+1]) {
                        workspace.prepareLayoutSample(on: day)
                    }
                    switch args[n+1] {
                    case "tasks": tab = .tasks
                    case "archive":
                        tab = .tasks
                        if workspace.sample.source == "preview-only" {
                            let titles = ["核对项目清单", "整理会议纪要", "归档阅读笔记", "更新每日计划"]
                            let archiveRows = (0..<720).map { index -> TodoItem in
                                let stamp = day.adding(-(index / 4)) + Int64(9 * 60 - index % 4) * 60_000
                                return TodoItem(id: "archive-\(index)", title: titles[index % 4], status: "done",
                                                order: index, completedDate: stamp)
                            }
                            workspace.local.tasks.append(contentsOf: archiveRows)
                        }
                    case "journal": tab = .journal
                    case "funds":
                        tab = .journal
                        path = [.funds]
                        openPreviewFunds()
                    case "company": openCompany("stock-2")
                    case "trade-detail":
                        tab = .journal
                        if let trade = workspace.record(key: "entry:record-16") {
                            presentRecord(trade, among: [trade])
                        }
                    case "new-entry": openList(.list(.today), adding: true)
                    case "selection":
                        openList(.list(.today))
                        isSelecting = true
                        selection = ["todo-0", "todo-1"]
                    case "settings": path = [.settings]
                    case "appearance": path = [.settings, .appearance]
                    case "assistant", "assistant-mixed":
                        revealFigures()
                        configureStudio { $0.provider = .plan }
                        studio.request = "帮我记一笔融资利息支出，12 元，记在港股主账户。"
                        assistantReply = AssistantAnswer(reply:"请核对方向、金额与账户，确认后再记账。")
                        studio.cards = [AssistantCard(kind:.flow, values:["类别":"费用", "备注":"【利息支出】融资利息",
                            "金额":"12.00","币种":"CNY","账户":"港股主账户","日期":day.iso])]
                        if args[n+1] == "assistant-mixed" {
                            studio.request = "明天上午复核持仓清单，再把 12 元融资利息支出记在港股主账户。"
                            assistantReply = AssistantAnswer(reply: "已整理 2 项草稿。请核对方向和字段后保存。")
                            studio.cards[0].selected = true
                            let tomorrow = DayBoundary.iso(DayBoundary.date(day.next))
                            let item = AssistantCard(kind: .task, values: ["标题": "复核持仓清单", "计划": tomorrow])
                            studio.cards.insert(item, at: 0)
                            studio.cards[0].selected = true
                        }
                        assistantOpen = true
                        voicePhase = .typing
                    default: break
                    }
                    if args.contains("-LeftFixture") { workspace.local.leftHanded = true }
                }
                if let n = args.firstIndex(of:"-CardLayoutTest"), args.indices.contains(n+1) {
                    revealFigures()
                    let rows = try AssistantCard.decode(args[n+1],in:workspace,original:"").1
                    studio.cards = rows.map { row in
                        var value = row
                        value.selected = !value.needsCheck && !value.kind.destructive
                        return value
                    }
                    assistantOpen = true
                    voicePhase = .typing
                }
                if args.contains("-AudioFixture") { change { $0.useSpeech = true } }
                if args.contains("-ThreadFixture") {
                    revealFigures()
                    assistantSession = (1...24).map { AssistantMessage(role:$0.isMultiple(of:2) ? "assistant" : "user",text:"Sample message " + String($0)) }
                }
                if args.contains("-ServiceFixture") {
                    configureStudio { $0.provider = .plan; $0.model = "sample-model" }
                    if args.contains("-ShowServiceTest") { path = [.service] }
                    change { $0.endpoint = "https://example.invalid/v1"; $0.chatModel = "sample-compatible" }
                }
                if args.contains("-DailyFixture") {
                    configureStudio { $0.provider = .plan; $0.model = "gpt-6.3-astra" }
                    revealFigures()
                    assistantInput = args.contains("-Conversation47") ? "请介绍图书馆" : "今天下午去图书馆"
                }
            }
            if test && archive.file.lastPathComponent.hasPrefix("ui-") && args.contains("-CalendarFixture") {
                configureStudio { $0.provider = .plan }
                assistantInput = "明天要参加图书馆的旁听活动"
            }
            if test && archive.file.lastPathComponent.hasPrefix("ui-") && args.contains("-JournalReadingFixture") {
                let table = "| 分位 | 对应市净率 | 观察价格 |\n|---|---:|---:|\n| 30 | 1.313 | 2.50 港元 |"
                workspace.sample.journal.plans = [
                    CompanyPlan(id: "table-plan", stockId: "stock-0", valuation: "按历史分位观察\n\n" + table,
                                positionLimit: "预算分档\n\n" + table)
                ]
                workspace.sample.journal.articles = [
                    Record(id: "reading", stockId: "stock-0", title: "图文阅读样本",
                           body: "![图片](assets/fixture.jpg)\n\n**摘要**：[公开资料](https://example.org/)\n\n" +
                                String(repeating: "正文段落用于验证小屏阅读和滚动。\n\n", count: 15) + "正文末行",
                           createdAt: ISO8601DateFormatter().string(from: now))
                ]
            }
            if syncFixture {
                // Only an isolated simulator archive can display this offline test receipt.
                workspace.local.link = LinkState(
                    address: "https://example.invalid", enabled: true, device: "iPhone", epoch: "fixture",
                    cursor: "one", rev: 1, next: 2, view: Data(), success: now, dirty: false, verified: 1)
                linkIssue = args.contains("-TestHomeSyncIssue")
                if args.contains("-TestRootScroll") {
                    // Exercise each real scroll view, including on tall phones.
                    let evening = day.eveningStart
                    workspace.local.tasks = (0..<12).map {
                        TodoItem(id: "header-task-\($0)", title: "晚间安排 \($0)", status: "todo",
                                 startDate: evening, order: $0)
                    }
                    workspace.local.projects = (0..<12).map {
                        GroupItem(id: "header-project-\($0)", name: "项目 \($0)", order: $0)
                    }
                    workspace.local.companies = (0..<12).map {
                        Company(id: "header-stock-\($0)", name: "公司 \($0)", code: String(format: "6001%02d", $0),
                                market: "A", currency: "CNY", status: "holding")
                    }
                }
                linkProgress = LinkProgress(rev: 1, devices: [
                    .init(id: "iPhone", role: "editor", presence: "online", verified: 1),
                    .init(id: "家庭", role: "writer", presence: "online", verified: 1),
                    .init(id: "工作", role: "writer", presence: "offline", verified: nil)
                ])
            }
        #else
            try self.init(sample: sample, archive: LocalArchive.appData(), now: Date())
        #endif
    }

    init(sample: Snapshot, archive: LocalArchive, now: Date) throws {
        disk = archive
        let current = DayBoundary(now)
        var issue: String?
        workspace = try archive.open(sample: sample, day: current) { issue = $0 }
        day = current
        restoreAssistantDraft()
        if let issue { message = issue }
    }

    func saveLink(_ proposed: Workspace) throws {
        var next = proposed
        next.local.pruneReceipts()
        let changed = workspace.materialized() != next.materialized() || workspace.visibleOrder != next.visibleOrder
        try disk.save(next.local)
        try disk.verify(next.local)
        workspace = next
        if changed {
            clearUndo()
            repairRoutes()
            scheduleReminders()
        } else if undoBoundary != nil {
            undoBoundary?.link = next.local.link
            undoLocal?.link = next.local.link
        }
    }

    func refreshDay(now: Date = Date()) { day = DayBoundary(testClock ?? now) }

    // Commit the change first. A write error keeps both the old model and the editor.
    @discardableResult
    func update<T>(_ action: (inout Workspace) throws -> T) -> T? {
        do {
            var copy = workspace
            let result = try disk.commit(&copy) { book in
                book.orderingDay = day
                let value = try action(&book)
                if book.sample.source != "preview-only" && book.sample.feeds.periods != nil
                    && !book.materialized().sameInvestmentLedger(as: workspace.materialized()) {
                    book.sample.feeds.periods = nil
                    book.sample.feeds.curves = nil
                }
                if book.local.link != nil && book.local.link == workspace.local.link {
                    let after = book.mobileSnapshot(), before = workspace.mobileSnapshot()
                    if after.journal != before.journal || after.things != before.things || book.visibleOrder != workspace.visibleOrder {
                        book.local.link?.dirty = true
                    }
                }
                return value
            }
            if workspace.local != copy.local {
                undoLocal = nil
                undoTitle = nil
                undoBoundary = nil
                if workspace.local.companyOrder == copy.local.companyOrder { clearUndo() }
                let beforeAlerts = workspace.local.optionsValue.alerts
                let updateAlerts = copy.local.optionsValue.alerts || beforeAlerts
                workspace = copy
                if copy.local.link?.enabled == true { linkWake?() }
                if updateAlerts { scheduleReminders() }
            }
            return result
        } catch {
            message = error.localizedDescription
            return nil
        }
    }

    func openList(_ scope: TaskScope, adding: Bool = false) {
        showMenu = false
        tab = .tasks
        let target: TaskScope = adding && scope == .list(.logbook) ? .list(.today) : scope
        path = [.tasks(target)]
        composing = adding
    }

    func openCompany(_ id: String, at section: JournalSection = .overview) {
        showMenu = false
        tab = .journal
        journalSection = section
        path = [.company(id)]
    }

    func newItem(now: Date = Date()) {
        if showMenu {
            showMenu = false
            return
        }
        refreshDay(now: now)
        if case .tasks(let scope) = path.last {
            if scope == .list(.logbook) {
                openList(.list(.today), adding: true)
            } else {
                composing = true
            }
            return
        }
        if case .record(let key) = path.last {
            if let row = workspace.record(key: activeRecord ?? key) { editor = .journal(row.section, row.stockId) }
            return
        }
        if path.last == .catalog {
            editor = .group(catalog)
            return
        }
        if path.last == .allRecords {
            let target: JournalSection = [.trades, .reviews, .ideas, .articles].contains(journalFilter) ? journalFilter : .reviews
            editor = .journal(target, nil)
            return
        }
        if path.last == .funds {
            if fundsUnlocked {
                editor = workspace.currentCash() == nil ? .cash : .movement
            } else {
                notice("请先验证身份")
            }
            return
        }
        if path.last == .studies {
            editor = .study(nil)
            return
        }
        if path.last == .tracking {
            editor = .newCompany
            return
        }
        if path.last == .proposals {
            openList(.list(.inbox), adding: true)
            return
        }

        if tab == .today {
            openList(.list(.today), adding: true)
        } else if case .company(let id) = path.last, ![.overview, .index].contains(journalSection) {
            editor = .journal(journalSection, id)
        } else {
            if case .company(let id) = path.last {
                editor = .journal(.reviews, id)
            } else if tab == .journal {
                editor = .newCompany
            } else {
                openList(workspace.preferredScope, adding: true)
            }
        }
    }

    func reorder(_ offsets: IndexSet, _ target: Int) {
        let previous = workspace.local.companyOrder
        let group = holding
        guard update({ $0.moveCompanies(group, from: offsets, to: target) }) == true else { return }
        let event = beginNotice(duration: LayoUndoDuration.standardActionMs)
        toast = nil
        undoLocal = nil
        undoTitle = nil
        undoBoundary = nil
        undo = previous
        undoTimer = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(LayoUndoDuration.standardActionMs)) } catch { return }
            guard self?.noticeID == event else { return }
            self?.undo = nil
        }
    }

    func clearUndo() {
        undoTimer?.cancel()
        undo = nil
    }
    func restoreOrder(event: UUID? = nil) {
        guard event == nil || event == noticeID, let order = undo else { return }
        if update({ state in
            state.local.companyOrder = order
            return true
        }) == true {
            clearUndo()
        }
    }
}

#if STUDIO_SIMULATION || (DEBUG && targetEnvironment(simulator))
extension Workspace {
    // Only the bundled, isolated data is eligible for simulated closing prices and deadlines.
    mutating func prepareLayoutSample(on day: DayBoundary) {
        guard sample.source == "preview-only" else { return }
        let dates = [-8, -5, -4, -3, -2, -1].map { day.adding($0) }
        var history = PortfolioHistory()
        for stock in sample.journal.stocks {
            guard let quote = sample.feeds.market[stock.id] else { continue }
            let values = quote.curve.suffix(dates.count)
            history.prices[PortfolioHistory.key(stock)] = zip(dates, values).map { millis, price in
                MeasurementPoint(date: DayBoundary.iso(DayBoundary.date(millis)), value: price)
            }
        }
        local.priceHistory = history
        sample.feeds.periods = nil
        sample.feeds.asOf = day.iso
        for i in sample.things.tasks.indices {
            switch sample.things.tasks[i].id {
            case "todo-0": sample.things.tasks[i].deadline = day.adding(-1)
            case "todo-1": sample.things.tasks[i].deadline = day.start + 14 * 3_600_000
            case "todo-2": sample.things.tasks[i].startDate = day.eveningStart
            default: break
            }
        }
    }
}
#endif

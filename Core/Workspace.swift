import Foundation

enum TaskList: String, CaseIterable, Identifiable, Hashable {
    case inbox = "收件箱"
    case today = "今天"
    case upcoming = "计划"
    case anytime = "随时"
    case someday = "某天"
    case logbook = "日志"
    var id: String { rawValue }
    var key: String {
        switch self {
        case .inbox: return "inbox"
        case .today: return "today"
        case .upcoming: return "upcoming"
        case .anytime: return "anytime"
        case .someday: return "someday"
        case .logbook: return "logbook"
        }
    }
}

enum Directory: String, CaseIterable, Identifiable, Hashable {
    case projects = "项目"
    case areas = "区域"
    case tags = "标签"
    var id: String { rawValue }
    var key: String {
        switch self {
        case .projects: return "project"
        case .areas: return "area"
        case .tags: return "tag"
        }
    }
}

enum TaskScope: Hashable {
    case list(TaskList)
    case directory(Directory, String)
    var key: String {
        switch self {
        case .list(let list): return "list:" + list.key
        case .directory(let kind, let id): return kind.key + ":" + id
        }
    }
}

enum Schedule: String, CaseIterable, Identifiable {
    case unscheduled = "不排期"
    case today = "今天"
    case evening = "今晚"
    case tomorrow = "明天"
    case someday = "某天"
    var id: String { rawValue }
    func start(in day: DayBoundary) -> Int64? {
        switch self {
        case .today: return day.start
        case .evening: return day.eveningStart
        case .tomorrow: return day.next
        case .unscheduled, .someday: return nil
        }
    }
}

struct LocalEdits: Codable, Equatable {
    var priceHistory: PortfolioHistory?
    var link: LinkState?
    var version = 1
    var edition: Snapshot?
    var tags: [GroupItem]?
    var options: Preferences?
    var recycle: [TrashBatch]? {
        didSet { if (oldValue?.count ?? 0) > (recycle?.count ?? 0) { pruneReceipts() } }
    }
    mutating func pruneReceipts() {
        guard receipts != nil || receiptKeys != nil else { return }
        let live = records + (edition?.journal.entries ?? []) + (recycle ?? []).flatMap(\.records)
        let ids = Set(live.filter(\.isTrade).map(\.id))
        receiptKeys = receiptKeys?.filter { ids.contains($0.key) }
        let keys = Set(ids.map { receiptKeys?[$0] ?? $0 })
        receipts = receipts?.filter { keys.contains($0.key) }
    }
    var drafts: [Proposal]?
    var origin: Snapshot?
    var pairedID: String?
    var latestChangeID: String?
    var confirmedTransfer: String?
    var replacingTransfer: String?
    var originalCompanyOrder: [String]?
    var originalRejections: [String]?
    var syncInFlight: String?
    var phoneID: String?
    var contacts: [NoteSource]?
    var metrics: [Study]?
    var fundsLog: [CashFlow]?
    var cashBaseline: CashBaseline?
    var accountProfiles: [String:[String:String]]?
    var accountAnchors: [String:[String:AccountAnchor]]?
    var assistant: [AssistantMessage]?
    var conversations: AssistantArchive?
    // Stored only in the recoverable file. In-memory copies use the joined representation.
    var privateGeneration: UUID?
    var receipts: [String:Data]?
    var receiptKeys: [String:String]?
    var assistantLog: [String]?
    var workInProgress: [String: Data]?
    var readPositions: [String: Double]?
    var rejected: [String]?
    var optionsValue: Preferences {
        get { options ?? Preferences() }
        set { options = newValue }
    }
    var anchor: Int64
    var leftHanded = false
    var projects: [GroupItem] = []
    var areas: [GroupItem] = []
    var companies: [Company] = []
    var tasks: [TodoItem] = []
    var records: [Record] = []
    // A negative value means the user reopened a completed task.
    var completions: [String: Int64] = [:]
    var companyOrder: [String] = []
    var displayOrders: [String: [String]] = [:]
    // Optional for older archives. Changing the clock never writes this field.
    var todayOrderDay: Int64?
}

struct Workspace {
    private let seed: Snapshot
    var sample: Snapshot {
        get { local.edition ?? seed }
        set { local.edition = newValue }
    }
    var orderingDay: DayBoundary
    let offset: Int64
    var local: LocalEdits

    init(sample: Snapshot, local: LocalEdits? = nil, day: DayBoundary) throws {
        let state = local ?? LocalEdits(anchor: day.start)
        let original = try DayBoundary(iso: sample.day)
        var anchored = sample
        let shift = sample.source == "preview-only" ? state.anchor - original.start : 0
        if shift != 0 {
            for i in anchored.things.tasks.indices { anchored.things.tasks[i].shift(milliseconds: shift) }
            for i in anchored.things.projects.indices {
                anchored.things.projects[i].deadline = anchored.things.projects[i].deadline.map { $0 + shift }
            }
            anchored.day = DayBoundary.iso(DayBoundary.date(state.anchor))
        }
        let sample = state.edition ?? anchored
        guard state.version == 1, state.anchor >= 0, state.anchor < 10_000_000_000_000,
            state.companyOrder.count == Set(state.companyOrder).count,
            state.displayOrders.values.allSatisfy({ Set($0).count == $0.count })
        else {
            throw ChaoXiError.invalid("本机版本或列表顺序有误。已保留原文件。")
        }
        let stocks = (sample.journal.stocks + state.companies).map(\.id)
        let tasks = (sample.things.tasks + state.tasks).map(\.id)
        let journal = (sample.journal.entries + sample.journal.articles + state.records).map(\.key)
        let projects = (sample.things.projects + state.projects).map(\.id)
        let areas = (sample.things.areas + state.areas).map(\.id)
        guard
            [stocks, tasks, journal, projects, areas].allSatisfy({ !$0.contains("") && Set($0).count == $0.count })
        else {
            throw ChaoXiError.invalid("发现重复的资料标识，已保留原文件。")
        }
        let tags = Set((sample.things.tags + (state.tags ?? [])).map(\.id))
        guard state.records.allSatisfy({ $0.stockId.map(stocks.contains) != false && !$0.id.isEmpty }),
            state.tasks.allSatisfy({ task in
                task.projectId.map(projects.contains) != false && task.areaId.map(areas.contains) != false
                    && Set(task.tags ?? []).isSubset(of: tags)
            })
        else {
            throw ChaoXiError.invalid("有本机记录缺少对应的公司或分组。已保留原文件。")
        }
        orderingDay = day
        self.seed = anchored
        self.local = state
        // Keep the preview usable when first opened after the original design date.
        offset = shift
    }

    func ordered<T: Identifiable>(_ rows: [T], by keys: [String]?) -> [T] where T.ID == String {
        guard let keys, !keys.isEmpty else { return rows }
        let rank = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($0.element, $0.offset) })
        return rows.sorted { (rank[$0.id] ?? Int.max) < (rank[$1.id] ?? Int.max) }
    }

    func moving(_ ids: [String], from: IndexSet, to destination: Int) -> [String]? {
        guard from.count == 1, let index = from.first, ids.indices.contains(index),
            (0...ids.count).contains(destination), destination != index, destination != index + 1
        else { return nil }
        var result = ids
        let id = result.remove(at: index)
        result.insert(id, at: destination > index ? destination - 1 : destination)
        return result
    }

    private func groupSources(_ kind: Directory) -> ([GroupItem], [GroupItem]) {
        switch kind {
        case .projects: return (sample.things.projects, local.projects)
        case .areas: return (sample.things.areas, local.areas)
        case .tags: return (sample.things.tags, local.tags ?? [])
        }
    }

    func groups(_ kind: Directory) -> [GroupItem] {
        let (originals, additions) = groupSources(kind)
        let items = originals + additions
        let sorted = ordered(items.sorted { $0.order < $1.order }, by: local.displayOrders[kind.key])
        if kind == .projects {
            let ranks = ["active": 0, "onhold": 1, "completed": 2, "canceled": 3]
            return sorted.sorted { (ranks[$0.status ?? "active"] ?? 4) < (ranks[$1.status ?? "active"] ?? 4) }
        }
        // Desktop parent links remain in the snapshot. Mobile ordering is strictly by ID.
        return sorted
    }

    func homeGroups(_ kind: Directory) -> [GroupItem] {
        // Legacy hiddenFolders still decodes, but no valid directory can be stranded by it.
        groups(kind).filter { kind != .projects || ($0.status ?? "active") == "active" }
    }

    // A tag keeps its suffix when a namesake is dragged past it. No display-order sort is needed.
    func tagAliases() -> [String: String] {
        let (originals, additions) = groupSources(.tags)
        var labels: [String: String] = [:]
        for (name, tags) in Dictionary(grouping: originals + additions, by: \.name) where tags.count > 1 {
            for (index, id) in tags.map(\.id).sorted().enumerated() {
                labels[id] = name + " · " + String(index + 1)
            }
        }
        return labels
    }

    func directoryLabel(_ kind: Directory, _ item: GroupItem) -> String {
        kind == .tags ? tagAliases()[item.id] ?? item.name : item.name
    }

    @discardableResult
    mutating func addGroup(_ kind: Directory, name: String) throws -> String {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw ChaoXiError.invalid("请填写项目或区域名称。") }
        let id = UUID().uuidString
        let group = GroupItem(
            id: id, name: title, order: (groups(kind).map(\.order).max() ?? -1) + 1,
            parentId: nil, areaId: nil, notes: nil, color: nil,
            status: kind == .projects ? "active" : nil, headings: nil)
        try saveGroup(kind, group)
        return id
    }

    func group(_ kind: Directory, id: String) -> GroupItem? {
        let (originals, additions) = groupSources(kind)
        return originals.first { $0.id == id } ?? additions.first { $0.id == id }
    }

    func title(for scope: TaskScope) -> String {
        switch scope {
        case .list(let list): return list.rawValue
        case .directory(let dir, let id): return group(dir, id: id).map { directoryLabel(dir, $0) } ?? dir.rawValue
        }
    }

    @discardableResult
    mutating func moveDirectory(_ kind: Directory, from: IndexSet, to target: Int) -> Bool {
        let rows = groups(kind)
        guard let index = from.first, rows.indices.contains(index), target >= 0, target <= rows.count,
            let newIDs = moving(rows.map(\.id), from: from, to: target)
        else { return false }
        let source = rows[index]
        let destination = rows[target > index ? target - 1 : target]
        if kind == .projects && (source.status ?? "active") != (destination.status ?? "active") { return false }
        local.displayOrders[kind.key] = newIDs
        return true
    }

    var allTasks: [TodoItem] {
        let originals = sample.things.tasks
        if local.completions.isEmpty {
            if local.tasks.isEmpty { return originals }
            if originals.isEmpty { return local.tasks }
            return local.tasks + originals
        }
        return (local.tasks + originals).map { item in
            guard let stamp = local.completions[item.id] else { return item }
            var row = item
            row.status = stamp < 0 ? "todo" : "done"
            row.completedDate = stamp < 0 ? nil : stamp
            return row
        }
    }

    func subitems(of id: String) -> [TodoItem] {
        allTasks.filter { $0.parentId == id && $0.status != "canceled" }.sorted { $0.order < $1.order }
    }

    private func includes(_ item: TodoItem, project: GroupItem?, in scope: TaskScope, on day: DayBoundary) -> Bool {
        guard item.parentId == nil else { return false }
        if scope == .list(.logbook) { return item.done }
        guard item.status == "todo" else { return false }
        if case .directory(let dir, let id) = scope {
            switch dir {
            case .projects: return item.projectId == id
            case .areas: return item.areaId == id || project?.areaId == id
            case .tags: return item.tags?.contains(id) == true
            }
        }
        let someday = item.someday == true
        if scope == .list(.inbox) {
            return !someday && item.startDate == nil && item.projectId == nil && item.areaId == nil
        }
        guard project?.status != "onhold", project?.status != "canceled" else { return false }
        if scope == .list(.someday) { return someday }
        guard !someday else { return false }
        switch scope {
        case .list(.today):
            return (item.startDate.map { $0 < day.next } ?? false) || day.contains(item.deadline)
        case .list(.upcoming):
            return (item.startDate ?? item.deadline).map { $0 >= day.next } ?? false
        case .list(.anytime):
            return item.startDate.map { $0 < day.next } ?? true
        default: return false
        }
    }

    // One row may enter several independent manual orders. Compare actual membership, including
    // inherited areas and section changes. A title edit or a drag inside a section adds nothing.
    private func destinations(_ item: TodoItem, on day: DayBoundary) -> [TaskScope: String] {
        guard item.parentId == nil, item.status == "todo" else { return [:] }
        let project = item.projectId.flatMap { group(.projects, id: $0) }
        var result: [TaskScope: String] = [:]
        for list in TaskList.allCases where list != .logbook && includes(item, project: project, in: .list(list), on: day) {
            switch list {
            case .today: result[.list(list)] = item.isEvening(day) ? "evening" : "day"
            case .upcoming:
                if let date = item.startDate ?? item.deadline {
                    result[.list(list)] = (item.startDate == nil ? "deadline:" : "date:") + DayBoundary.iso(DayBoundary.date(date))
                }
            default: result[.list(list)] = "active"
            }
        }
        if let project { result[.directory(.projects, project.id)] = project.section(for: item) }
        for area in [item.areaId, project?.areaId].compactMap({ $0 }) { result[.directory(.areas, area)] = "none" }
        for tag in item.tags ?? [] { result[.directory(.tags, tag)] = "none" }
        return result
    }

    // Project drags also renumber desktop rows. Capture independent views before those shared
    // order values change so a drag cannot silently reorder Today, an area or a tag.
    mutating func preserveOtherOrders(for ids: Set<String>, except scope: TaskScope, day: DayBoundary) {
        var related = Set<TaskScope>()
        for row in allTasks where ids.contains(row.id) {
            related.formUnion(destinations(row, on: day).keys)
        }
        for other in related where other != scope {
            let visible = tasks(other, on: day).map(\.id)
            if visible.count > 1 { setTaskOrder(visible, in: other, on: day) }
        }
    }

    mutating func promoteArrivals(from prior: Workspace, ids: [String], on day: DayBoundary) {
        guard !ids.isEmpty else { return }
        let affected = Set(ids)
        let old = Dictionary(uniqueKeysWithValues: prior.allTasks.filter { affected.contains($0.id) }.map { ($0.id, $0) })
        let new = Dictionary(uniqueKeysWithValues: allTasks.filter { affected.contains($0.id) }.map { ($0.id, $0) })
        var arrivals: [TaskScope: [String]] = [:]
        var seen = Set<String>()
        for id in ids where seen.insert(id).inserted {
            guard let item = new[id] else { continue }
            let previous = old[id].map { prior.destinations($0, on: day) } ?? [:]
            for (scope, bucket) in destinations(item, on: day) where previous[scope] != bucket {
                arrivals[scope, default: []].append(id)
            }
        }
        for (scope, front) in arrivals {
            let moved = Set(front)
            let rest = tasks(scope, on: day).map(\.id).filter { !moved.contains($0) }
            setTaskOrder(front + rest, in: scope, on: day)
        }
    }

    mutating func setTaskOrder(_ ids: [String], in scope: TaskScope, on day: DayBoundary) {
        local.displayOrders[scope.key] = ids
        if scope == .list(.today) { local.todayOrderDay = day.start }
    }

    // Derive arrivals from the schedule, not the presence of a stale ID in yesterday's ranks.
    // Stable sorting keeps every previous cohort in order, including after several days away.
    private func todayOrder(_ rows: [TodoItem], on day: DayBoundary) -> [TodoItem] {
        let length = DayBoundary.dayLength
        // Undated archives cannot distinguish a manual placement from a stale rank.
        // Keep recorded IDs in their saved order and sort only newcomers by arrival.
        let legacyRanks = local.todayOrderDay == nil ? Set(local.displayOrders[TaskScope.list(.today).key] ?? []) : []
        let baseline = max(0, local.todayOrderDay ?? local.anchor)
        guard day.start > baseline || !legacyRanks.isEmpty else { return rows }
        func arrival(_ row: TodoItem) -> Int64 {
            if legacyRanks.contains(row.id) { return Int64.min }
            guard let start = row.startDate, start < day.next else {
                // Today includes this row only because its deadline falls on this date.
                return day.start
            }
            guard start >= baseline else { return baseline }
            let date = day.start - ((day.next - 1 - start) / length) * length
            let evening = day.isEvening(day.start + (start - date))
            // Yesterday's evening moves into daytime. Today's evening remains its own bucket.
            if evening { return min(day.start, date + length) }
            // A deadline immediately before the start day keeps a daytime row continuously visible.
            if let due = row.deadline, (date - length..<date).contains(due) {
                return max(baseline, date - length)
            }
            return date
        }
        return rows.sorted { arrival($0) > arrival($1) }
    }

    // A snapshot of one workspace revision. Dates and filters are applied by callers.
    struct TaskSource {
        let rows: [TodoItem]
        let projects: [String: GroupItem]

        init(_ book: Workspace) {
            rows = book.allTasks
            let items = book.sample.things.projects + book.local.projects
            projects = Dictionary(items.lazy.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
    }

    // Directory badges need membership only. Do not sort the full logbook and every
    // folder each time the navigation stack reveals the directory.
    func taskProgressIndex(on day: DayBoundary, source: TaskSource? = nil) -> [TaskScope: (done: Int, total: Int)] {
        let source = source ?? TaskSource(self)
        let lists = TaskList.allCases.filter { $0 != .logbook }
        var counts: [TaskScope: (done: Int, total: Int)] = [:]
        func count(_ scope: TaskScope, done: Bool) {
            counts[scope, default: (0, 0)].total += 1
            if done { counts[scope, default: (0, 0)].done += 1 }
        }
        for row in source.rows where row.parentId == nil && (row.done || row.status == "todo") {
            let project = row.projectId.flatMap { source.projects[$0] }
            if row.done {
                // Logbook rows are visible entries. Only Today and folders report a done fraction.
                count(.list(.logbook), done: false)
                if day.contains(row.completedDate ?? row.updated) { count(.list(.today), done: true) }
            } else {
                for list in lists where includes(row, project: project, in: .list(list), on: day) {
                    count(.list(list), done: false)
                }
            }
            if let id = row.projectId { count(.directory(.projects, id), done: row.done) }
            if let id = row.areaId { count(.directory(.areas, id), done: row.done) }
            if let id = project?.areaId, id != row.areaId { count(.directory(.areas, id), done: row.done) }
            if let tags = row.tags {
                for id in Set(tags) { count(.directory(.tags, id), done: row.done) }
            }
        }
        return counts
    }

    func tasks(_ scope: TaskScope, on day: DayBoundary) -> [TodoItem] {
        tasks(scope, on: day, source: TaskSource(self))
    }

    func tasks(_ scope: TaskScope, on day: DayBoundary, source: TaskSource) -> [TodoItem] {
        let result = source.rows.filter { item in
            includes(item, project: source.projects[item.projectId ?? ""], in: scope, on: day)
        }
        if scope == .list(.logbook) {
            return result.sorted { ($0.completedDate ?? 0) > ($1.completedDate ?? 0) }
        }
        let manual = ordered(result.sorted { $0.order < $1.order }, by: local.displayOrders[scope.key])
        if scope == .list(.today) { return todayOrder(manual, on: day) }
        return scope == .list(.upcoming) ? plannedOrder(manual, on: day) : manual
    }

    func plannedOrder(_ manual: [TodoItem], on day: DayBoundary) -> [TodoItem] {
        // Manual positions only break ties within one calendar day, even in a month bucket.
        return manual.sorted {
            let lhs = ($0.startDate ?? $0.deadline ?? 0) - day.start
            let rhs = ($1.startDate ?? $1.deadline ?? 0) - day.start
            return lhs / DayBoundary.dayLength < rhs / DayBoundary.dayLength
        }
    }

    @discardableResult
    mutating func moveTasks(_ scope: TaskScope, on day: DayBoundary, from: IndexSet, to: Int) -> Bool {
        guard scope != .list(.logbook), scope != .list(.upcoming) else { return false }
        let items = tasks(scope, on: day)
        guard let result = moving(items.map(\.id), from: from, to: to) else { return false }
        setTaskOrder(result, in: scope, on: day)
        return true
    }

    @discardableResult
    mutating func addTask(
        title: String, notes: String, in scope: TaskScope, schedule: Schedule,
        day: DayBoundary, id: String = UUID().uuidString
    ) throws -> String {
        let label = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, !id.isEmpty, !allTasks.contains(where: { $0.id == id }) else {
            throw ChaoXiError.invalid("请检查待办标题和标识。")
        }
        var row = TodoItem(
            id: id, title: label, notes: notes, status: "todo", tags: [],
            startDate: schedule.start(in: day), someday: schedule == .someday, order: -1 - local.tasks.count)
        if case .directory(let dir, let parent) = scope {
            guard group(dir, id: parent) != nil else { throw ChaoXiError.invalid("所属分组已不存在。") }
            switch dir {
            case .projects: row.projectId = parent
            case .areas: row.areaId = parent
            case .tags: row.tags = [parent]
            }
        }
        let prior = self
        local.tasks.insert(row, at: 0)
        promoteArrivals(from: prior, ids: [id], on: day)
        return id
    }

    mutating func toggle(_ id: String, now: Date) {
        guard let row = allTasks.first(where: { $0.id == id }) else { return }
        let prior = self
        if !row.done && row.repeatRule != nil { generateNext(row, now: now) }
        local.completions[id] = row.done ? -1 : DayBoundary.timestamp(now)
        if row.done { promoteArrivals(from: prior, ids: [id], on: DayBoundary(now)) }
    }

    var allCompanies: [Company] {
        ordered(sample.journal.stocks + local.companies, by: local.companyOrder)
    }

    func companies(_ kind: HoldingGroup) -> [Company] {
        allCompanies.filter { $0.group == kind && $0.hidden != true }
    }

    func company(_ id: String) -> Company? { allCompanies.first { $0.id == id } }

    // The visible drag is relative to a sibling. Never reuse a display position as a company ID.
    @discardableResult
    mutating func moveCompanies(_ group: HoldingGroup, from: IndexSet, to target: Int) -> Bool {
        let visible = companies(group).map(\.id)
        guard let old = from.first, let newList = moving(visible, from: from, to: target) else { return false }
        let moved = visible[old]
        guard let slot = newList.firstIndex(of: moved) else { return false }
        let after = slot > old
        let anchor = newList[after ? slot - 1 : slot + 1]
        var all = allCompanies.map(\.id).filter { $0 != moved }
        guard let i = all.firstIndex(of: anchor) else { return false }
        all.insert(moved, at: i + (after ? 1 : 0))
        local.companyOrder = all
        return true
    }

    func quote(_ id: String) -> Quote? {
        guard let q = sample.feeds.market[id], let stock = company(id), q.stockId == id, q.code == stock.code,
            q.market.map({ $0 == stock.market }) != false, q.currency.map({ $0 == stock.currency }) != false,
            q.last.isFinite && q.last > 0
        else { return nil }
        return q
    }

    func records(_ companyID: String, _ section: JournalSection) -> [Record] {
        guard company(companyID) != nil else { return [] }
        let from = section == .articles ? sample.journal.articles : sample.journal.entries
        return (local.records + from).filter { $0.stockId == companyID && $0.section == section }
            .sorted { lhs, rhs in
                if lhs.displayDate != rhs.displayDate { return lhs.displayDate > rhs.displayDate }
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
                return lhs.id < rhs.id
            }
    }

    func record(key: String) -> Record? {
        (local.records + sample.journal.entries + sample.journal.articles).first { $0.key == key }
    }

    @discardableResult
    mutating func addCompany(name: String, code: String, isETF: Bool, id: String = UUID().uuidString) throws
        -> String
    {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let symbol = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !id.isEmpty, company(id) == nil else { throw ChaoXiError.invalid("请填写标的名称。") }
        guard
            !allCompanies.contains(where: {
                $0.code == symbol && !symbol.isEmpty && $0.currency == "CNY" && $0.isETF == isETF
            })
        else {
            throw ChaoXiError.invalid("这个证券代码已存在。")
        }
        local.companyOrder.removeAll { $0 == id }
        local.companyOrder.insert(id, at: 0)
        local.companies.append(
            Company(
                id: id, name: clean, code: symbol, market: isETF ? "ETF" : "A股", currency: "CNY", status: "holding")
        )
        return id
    }

    @discardableResult
    mutating func addNote(
        companyID: String, section: JournalSection, title: String, body: String,
        now: Date, id: String = UUID().uuidString
    ) throws -> String {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !id.isEmpty, company(companyID) != nil, [.reviews, .ideas].contains(section),
            record(key: "entry:" + id) == nil
        else { throw ChaoXiError.invalid("请检查记录标题、类型和所属公司。") }
        let note = Record(
            id: id, stockId: companyID, type: section == .reviews ? "review" : "thought",
            title: clean, body: body, date: DayBoundary.iso(now),
            createdAt: ISO8601DateFormatter().string(from: now))
        local.records.insert(note, at: 0)
        return note.key
    }
}

import Foundation

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nonempty: String? { trimmed.isEmpty ? nil : trimmed }
    func required(_ description: String, limit: Int = 240) throws -> String {
        guard !trimmed.isEmpty, trimmed.count <= limit else {
            throw ChaoXiError.invalid("请填写\(description)，最多 \(limit) 个字。")
        }
        return trimmed
    }
}

extension DayBoundary {
    var iso: String { Self.iso(Self.date(start)) }
    static let dayLength: Int64 = 86_400_000
    static func stamp(_ iso: String) -> Int64? { (try? DayBoundary(iso: iso))?.start }
    static func display(_ value: Int64?, clock: Bool = false, full: Bool = false) -> String {
        guard let value else { return "" }
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date(value))
        let prefix = full ? "\(c.year!) 年 " : ""
        let time = clock && (c.hour != 0 || c.minute != 0) ? String(format: " %02d:%02d", c.hour!, c.minute!) : ""
        return prefix + "\(c.month!) 月 \(c.day!) 日" + time
    }
    var eveningStart: Int64 { start + 18 * 3_600_000 }
    // The desktop plug-in marks tonight with 18:00, including timestamps with sub-minute precision.
    func isEvening(_ millis: Int64?) -> Bool {
        guard let millis else { return false }
        return (eveningStart..<(eveningStart + 60_000)).contains(millis)
    }
    func label(_ millis: Int64?) -> String {
        guard let millis else { return "时间" }
        if contains(millis) {
            if isEvening(millis) { return "今晚" }
            if millis == start { return "今天" }
        }
        if millis == next { return "明天" }
        return Self.display(millis, clock: true)
    }
    var weekday: String {
        Self.weekdayName(Self.calendar.component(.weekday, from: Self.date(start)))
    }
    static func weekdayName(_ number: Int) -> String {
        ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][number - 1]
    }
    func adding(_ delta: Int) -> Int64 { start + Int64(delta) * Self.dayLength }
}

/// Date-only deadlines are inclusive. A precise deadline expires at its own time.
struct TaskDeadline: Equatable {
    let overdue: Bool
    let label: String
    init?(_ value: Int64?, day: DayBoundary, now: Date) {
        guard let value else { return nil }
        let date = DayBoundary.date(value)
        let clock = DayBoundary.calendar.dateComponents([.hour, .minute], from: date)
        let hasTime = (clock.hour ?? 0) != 0 || (clock.minute ?? 0) != 0
        overdue = value < day.start || (day.contains(value) && hasTime && value < DayBoundary.timestamp(now))
        let suffix = hasTime ? String(format: " %02d:%02d", clock.hour ?? 0, clock.minute ?? 0) : ""
        let when: String
        if day.contains(value) { when = "今天" + suffix }
        else if value >= day.adding(-1), value < day.start { when = "昨天" + suffix }
        else { when = DayBoundary.display(value, clock: true) }
        label = overdue ? "已逾期 · " + when : when + " 截止"
    }
}

struct Preferences: Codable, Equatable {
    var largerText = false
    var smallerText: Bool?
    var refreshInterval: Int?
    var hideProgress = false
    var shortDate = false
    var defaultScope = "inbox"
    // Retain older preference keys for decoding and round trips. Only the logbook now lists completed tasks.
    var hideCompleted = false
    var concealDone: [String: Bool]?
    var hideChanges = false
    var useBiometrics = false
    var privateFigures = false
    var keepChat = true
    var studio: StudioOptions?
    var useSpeech = false
    var alerts = false
    var updatePrices = true
    var keepInput = true
    var useSearch = false
    var endpoint = ""
    var chatModel = ""
    var searchEndpoint = ""
    var quotesEndpoint = ""
    var publicPrices: Bool?
    var hasPriceService: Bool { publicPrices == true || !quotesEndpoint.isEmpty }
    mutating func disconnectServices() {
        studio = nil
        endpoint = ""
        searchEndpoint = ""
        useSearch = false
        quotesEndpoint = ""
        publicPrices = false
        updatePrices = false
    }
    var workspaceID = ""
    var lastSync: Date?
    var lastPrices: Date?
    var rateDate: String?
    // Optional for archives written before build 29. Leave desktop heading flags untouched.
    var foldedProjects: Set<String>?
    mutating func toggleSections(_ project: String) {
        var ids = foldedProjects ?? []
        if !ids.insert(project).inserted { ids.remove(project) }
        foldedProjects = ids
    }
    var hiddenFolders = Set<String>()
    var calendarFirstWeekday = 2
}

struct TrashBatch: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var date = Date()
    var tasks: [TodoItem]
    var records: [Record] = []
    var visibleTaskIDs: [String]?
}

struct Proposal: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var title: String
    var rows: [Item]
    var source: String?
    struct Item: Codable, Equatable, Identifiable {
        var id = UUID().uuidString
        var title: String
        var notes: String?
        var phase: String?
        var projectId: String?
        var headingId: String?
        var areaId: String?
        var tags: [String]?
        var startDate: Int64?
        var deadline: Int64?
        var blockId: String?
        var schedule: String?
    }
    static var examples: [Proposal] {
        [
            Proposal(
                id: "sample-one", title: "整理上线说明", rows: [Item(id: "s1", title: "整理上线说明", schedule: "今天")],
                source: "思源"),
            Proposal(
                id: "sample-series", title: "新品上线安排",
                rows: [
                    Item(id: "s2", title: "预约演示", phase: "资料准备", projectId: "project-0", headingId: "section-0"),
                    Item(id: "s3", title: "提交测试报告", phase: "资料准备", projectId: "project-0", headingId: "section-0"),
                    Item(id: "s4", title: "复核上线时间", phase: "上线发布", projectId: "project-0", headingId: "section-2"),
                ], source: "助手"),
            Proposal(
                id: "sample-list", title: "周末阅读",
                rows: [Item(id: "s5", title: "整理读书笔记"), Item(id: "s6", title: "预约下周借阅")], source: "思源"),
        ]
    }
}

struct AssistantMessage: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var role: String
    var text: String
    var context: String?
    var linkedTaskID: String?
    var linkedRecord: String?
    var linkedStock: String?
    var linkedGroup: String?
    var linkedAccount: String?
    var groupType: String?
    var storage: String?
    var date = Date()
}

struct MeasurementPoint: Codable, Equatable, Identifiable {
    var date: String
    var value: Double
    var id: String { date }
}

struct Study: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var category: String
    var unit: String
    var stockId: String?
    var notes: String?
    var source: String?
    var values: [MeasurementPoint] = []
    var excluded: Set<String> = []
    var rangeStart: String?
    var rangeEnd: String?
}

struct CashFlow: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var date: String
    var amount: Double
    var currency: String
    var kind: String
    var memo: String
    var account: String?
    var linkedStock: String?
    var pairID: String?
}

extension TodoItem {
    mutating func shift(milliseconds: Int64) {
        startDate = startDate.map { $0 + milliseconds }
        deadline = deadline.map { $0 + milliseconds }
        reminder = reminder.map { $0 + milliseconds }
        completedDate = completedDate.map { $0 + milliseconds }
    }
    static func blank(_ scope: TaskScope, on day: DayBoundary) -> Self {
        var row = TodoItem(id: UUID().uuidString, title: "", status: "todo", tags: [], order: 0)
        switch scope {
        case .list(.today): row.startDate = day.start
        case .list(.upcoming): row.startDate = day.next
        case .list(.someday): row.someday = true
        case .directory(.projects, let id): row.projectId = id
        case .directory(.areas, let id): row.areaId = id
        case .directory(.tags, let id): row.tags = [id]
        default: break
        }
        return row
    }
    func isEvening(_ day: DayBoundary) -> Bool { day.isEvening(startDate) }
    func copyAsNew(parent: String? = nil) -> TodoItem {
        var item = TodoItem(
            id: UUID().uuidString, title: title, notes: notes, status: "todo", parentId: parent,
            projectId: projectId, areaId: areaId, headingId: headingId, tags: tags, startDate: startDate,
            deadline: deadline, someday: someday, order: order)
        item.priority = priority
        item.reminder = reminder
        item.goalStageId = goalStageId
        item.repeatRule = repeatRule
        item.blockId = blockId
        return item
    }
}

extension GroupItem {
    static func blank(_ kind: Directory) -> GroupItem {
        GroupItem(
            id: UUID().uuidString, name: "", order: 0, parentId: nil, areaId: nil, notes: nil,
            color: kind == .tags ? "#377ef6" : nil,
            status: kind == .projects ? "active" : nil, headings: kind == .projects ? [] : nil)
    }
    var groupIDs: [String] {
        let normal = (headings ?? []).sorted { $0.order < $1.order }.map(\.id)
        let headingIDs = Set(normal)
        let legacy = (goal?.stages ?? []).filter { $0.archived != true && !headingIDs.contains($0.headingId ?? "") }
            .map(\.id)
        let base = normal + legacy + ["none"]
        let allowed = Set(base)
        var visited = Set<String>()
        return ((groupOrder ?? []) + base).filter { allowed.contains($0) && visited.insert($0).inserted }
    }
    func groupTitle(_ id: String) -> String {
        if id == "none" { return "进行中" }
        if id == "completed" { return "已完成" }
        return headings?.first { $0.id == id }?.title ?? goal?.stages.first { $0.id == id }?.name ?? "进行中"
    }
    func section(for task: TodoItem) -> String {
        if let h = task.headingId, headings?.contains(where: { $0.id == h }) == true { return h }
        if let stage = goal?.stages.first(where: { $0.id == task.goalStageId && $0.archived != true }) {
            if let h = stage.headingId, headings?.contains(where: { $0.id == h }) == true { return h }
            return stage.id
        }
        return "none"
    }
    func collapsed(_ id: String) -> Bool {
        headings?.first { $0.id == id }?.collapsed ?? collapsedGroups?[id] ?? false
    }
    mutating func fold(_ id: String) {
        let value = !collapsed(id)
        if let i = headings?.firstIndex(where: { $0.id == id }) {
            headings?[i].collapsed = value
        } else {
            var map = collapsedGroups ?? [:]
            map[id] = value
            collapsedGroups = map
        }
    }
}

extension Workspace {
    var preferredScope: TaskScope {
        let key = local.optionsValue.defaultScope
        if key == "today" { return .list(.today) }
        for kind in [Directory.projects, .areas] {
            if let row = groups(kind).first(where: {
                TaskScope.directory(kind, $0.id).key == key && !["completed", "canceled"].contains($0.status ?? "")
            }) {
                return .directory(kind, row.id)
            }
        }
        return .list(.inbox)
    }
}
extension Quote {
    var hasValidIndex: Bool {
        guard let index else { return true }
        return index.name.nonempty != nil && index.value.isFinite && index.value > 0 && index.change.isFinite
            && index.value > index.change && (index.curve ?? []).count <= 12000
            && (index.curve ?? []).allSatisfy { $0.isFinite && $0 >= 0 }
            && index.measures.allSatisfy {
                $0.value.isFinite && $0.name.nonempty != nil && (0...100).contains($0.percentile)
            }
    }
}

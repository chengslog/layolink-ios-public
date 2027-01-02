import Foundation

private extension TodoItem {
    func sameLocation(as previous: TodoItem?) -> Bool {
        guard let previous else { return false }
        return projectId == previous.projectId && areaId == previous.areaId
            && headingId == previous.headingId && goalStageId == previous.goalStageId
    }

    mutating func inheritLocation(from parent: TodoItem) {
        projectId = parent.projectId
        areaId = parent.areaId
        headingId = parent.headingId
        goalStageId = parent.goalStageId
    }
}

// A batch has no representative row. A project requires an explicit section, including "none".
enum BatchDestination: Equatable {
    case inbox
    case unassigned
    case area(String)
    case project(String, section: String)

    struct Target: Equatable {
        var name: String
        var project: String?
        var area: String?
        var heading: String?
        var stage: String?
        var projectStatus: String?
        var clearSchedule = false

        func apply(to row: inout TodoItem) {
            row.projectId = project
            row.areaId = area
            row.headingId = heading
            row.goalStageId = stage
            if clearSchedule {
                row.startDate = nil
                row.someday = false
                row.reminder = nil
            }
        }
    }

    // Keep names stable across reorderings, and avoid collisions with literal numbered names.
    private static func label(_ id: String, among rows: [(String, String)]) -> String {
        guard let name = rows.first(where: { $0.0 == id })?.1 else { return "" }
        let matches = rows.filter { $0.1 == name }.map { $0.0 }.sorted()
        guard matches.count > 1, let index = matches.firstIndex(of: id) else { return name }
        var result = "（同名 \(index + 1)）" + name
        while rows.contains(where: { $0.1 == result }) { result = "·" + result }
        return result
    }

    static func directoryName(_ item: GroupItem, kind: Directory, in book: Workspace) -> String {
        label(item.id, among: book.groups(kind).map { ($0.id, $0.name.trimmed) })
    }

    static func sectionName(_ key: String, in project: GroupItem) -> String? {
        let headings = project.headings ?? []
        let stages = (project.goal?.stages ?? []).filter { $0.archived != true }
        guard project.groupIDs.contains(key), !key.trimmed.isEmpty else { return nil }
        if key == "none" {
            guard !headings.contains(where: { $0.id == key }),
                !stages.contains(where: { $0.id == key || $0.headingId == key }) else { return nil }
            return "未分组"
        }
        let linked = stages.filter { $0.id == key || $0.headingId == key }
        guard linked.count <= 1, headings.filter({ $0.id == key }).count <= 1 else { return nil }
        if let stage = linked.first, stage.id == key, stage.headingId != key,
            headings.contains(where: { $0.id == key || $0.id == stage.headingId }) { return nil }
        let names = project.groupIDs.filter { $0 != "none" }.map { id -> (String, String) in
            let name = (headings.first { $0.id == id }?.title ?? stages.first { $0.id == id }?.name ?? "").trimmed
            return (id, name == "未分组" ? "分组「未分组」" : name)
        }
        let name = label(key, among: names)
        return name.isEmpty ? nil : name
    }

    func resolve(in book: Workspace) -> Target? {
        switch self {
        case .inbox: return Target(name: "收件箱", clearSchedule: true)
        case .unassigned: return Target(name: "无归属")
        case .area(let id):
            guard !id.trimmed.isEmpty, let area = book.group(.areas, id: id) else { return nil }
            return Target(name: "区域 · " + Self.directoryName(area, kind: .areas, in: book), area: id)
        case .project(let id, let key):
            guard !id.trimmed.isEmpty, let project = book.group(.projects, id: id), project.status != "canceled",
                let label = Self.sectionName(key, in: project) else { return nil }
            let name = Self.directoryName(project, kind: .projects, in: book)
            var target = Target(name: "项目 · " + name + " · " + label, project: id, projectStatus: project.status ?? "active")
            if key != "none" {
                target.heading = project.headings?.first { $0.id == key }?.id
                target.stage = project.goal?.stages.first {
                    $0.archived != true && ($0.id == key || $0.headingId == key)
                }?.id
                guard target.heading != nil || target.stage != nil else { return nil }
            }
            return target
        }
    }
}

struct BatchMove {
    let destination: BatchDestination
    let target: BatchDestination.Target

    private let selection: [String]
    private let members: [TodoItem]

    init?(_ destination: BatchDestination, in book: Workspace, orderedIDs: [String]) {
        let ids = Set(orderedIDs)
        let rows = book.allTasks.filter { ids.contains($0.id) }
        guard !ids.isEmpty, ids.count == orderedIDs.count, rows.count == ids.count,
            rows.allSatisfy({ $0.parentId == nil && $0.status != "canceled" }),
            let target = destination.resolve(in: book) else { return nil }
        self.destination = destination
        self.target = target
        selection = orderedIDs
        members = rows
    }

    func changedIDs(in book: Workspace, orderedIDs: [String]) -> [String]? {
        guard selection == orderedIDs, destination.resolve(in: book) == target else { return nil }
        let ids = Set(orderedIDs)
        let rows = book.allTasks.filter { ids.contains($0.id) }
        guard rows == members else { return nil }
        let project = target.project.flatMap { book.group(.projects, id: $0) }
        let changed = Set(rows.filter { row in
            if row.projectId != target.project || row.areaId != target.area { return true }
            if target.clearSchedule && (row.startDate != nil || row.someday == true || row.reminder != nil) {
                return true
            }
            // Older tasks may represent the same group by its stage alone. Leave them intact.
            if case .project(_, let key) = destination, let project {
                return project.section(for: row) != key
            }
            return row.headingId != nil || row.goalStageId != nil
        }.map(\.id))
        return orderedIDs.filter(changed.contains)
    }

    struct Difference: Identifiable {
        let id: String
        let title: String
        let detail: String
    }

    func preview(in book: Workspace, changes: [String]) -> [Difference] {
        let changed = Set(changes)
        let rows = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return selection.compactMap { id -> Difference? in
            guard let row = rows[id] else { return nil }
            let source = book.taskGroup(row).nonempty ?? "无归属"
            var details = [changed.contains(id) ? source + " → " + target.name : source + " · 不变"]
            if target.clearSchedule && changed.contains(id) {
                if let date = row.startDate { details.append("移除排期 " + DayBoundary.display(date, clock: true, full: true)) }
                if row.someday == true { details.append("移除「某天」") }
                if let time = row.reminder { details.append("移除提醒 " + DayBoundary.display(time, clock: true, full: true)) }
            }
            return Difference(id: id, title: row.title, detail: details.joined(separator: " · "))
        }
    }

    func commit(to book: inout Workspace, orderedIDs: [String]) throws {
        guard let ids = changedIDs(in: book, orderedIDs: orderedIDs), !ids.isEmpty else {
            throw ChaoXiError.invalid("待办或目标已变化，请重新选择。")
        }
        var next = book
        try next.batch(Set(ids), orderedIDs: ids) { target.apply(to: &$0) }
        try next.rebaseMovedDrafts(from: book)
        book = next
    }
}

struct TaskTiming {
    var start: Int64?
    var someday = false
    var alert: Int64?
    var changedAlert = false
    init(_ item: TodoItem?) {
        start = item?.startDate
        someday = item?.someday == true
        alert = item?.reminder
    }
    mutating func choose(_ value: Int64?, someday: Bool = false) {
        self.someday = someday
        if let value, let old = alert {
            let seconds = old - DayBoundary(DayBoundary.date(old)).start
            alert = DayBoundary(DayBoundary.date(value)).start + seconds
        } else if value == nil {
            alert = nil
        }
        start = value
    }
    func apply(_ row: inout TodoItem) {
        let oldStart = row.startDate
        row.startDate = start
        row.someday = someday
        if changedAlert || start == nil {
            row.reminder = alert
        } else if let clock = row.reminder, let start {
            let original = oldStart ?? clock
            row.reminder =
                clock - DayBoundary(DayBoundary.date(original)).start + DayBoundary(DayBoundary.date(start)).start
        }
    }
}

struct TaskDraft: Equatable, Codable, Identifiable {
    var item: TodoItem
    var checks: [TodoItem]
    var existing: Bool
    var beforeID: String?
    // Local draft only. An older draft has no reliable evidence of intentional check deletions.
    struct CheckSource: Codable, Equatable {
        let id: String
        let title: String
        let status: String
        let updated: Int64?
        init(_ row: TodoItem) {
            id = row.id
            title = row.title
            status = row.status
            updated = row.updated
        }
    }
    var originalChecks: [CheckSource]?
    var id: String { item.id }

    func mergedChecks(with current: [TodoItem]) throws -> [TodoItem] {
        if checks == current { return checks }
        let conflict = ChaoXiError.invalid("检查项已变化，请打开待办核对草稿和当前检查项。")
        guard let base = originalChecks else { throw conflict }
        if checks.map(CheckSource.init) == base { return current }

        // Preserve the side that edited membership/order. Do not infer a combined order.
        let ids = checks.map(\.id), oldIDs = base.map(\.id), liveIDs = current.map(\.id)
        guard ids == oldIDs || liveIDs == oldIDs || ids == liveIDs,
              Set(ids).count == ids.count, Set(oldIDs).count == oldIDs.count,
              Set(liveIDs).count == liveIDs.count else { throw conflict }
        let mine = Dictionary(uniqueKeysWithValues: checks.map { ($0.id, $0) })
        let live = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        var merged = live
        for old in base {
            guard let input = mine[old.id], var actual = live[old.id] else {
                // One side deleted a row the other side edited.
                if let remaining = mine[old.id] ?? live[old.id], CheckSource(remaining) != old { throw conflict }
                continue
            }
            if input.title != old.title {
                // Saving an empty field removes the check and its descendants.
                if input.title.trimmed.isEmpty && CheckSource(actual) != old { throw conflict }
                guard actual.title == old.title || actual.title == input.title else { throw conflict }
                actual.title = input.title
            }
            if input.status != old.status {
                guard actual.status == old.status || actual.status == input.status else { throw conflict }
                actual.status = input.status
                if !input.done { actual.completedDate = nil }
            }
            merged[old.id] = actual
        }
        if ids == oldIDs { return current.map { merged[$0.id] ?? $0 } }
        let prior = Set(oldIDs)
        return try checks.map { input in
            if !prior.contains(input.id), let other = live[input.id], other != input { throw conflict }
            return merged[input.id] ?? input
        }
    }

    mutating func refreshChecks(from current: [TodoItem]) throws {
        checks = try mergedChecks(with: current)
        originalChecks = current.map(CheckSource.init)
    }

    mutating func useCurrentChecks(_ current: [TodoItem]) {
        checks = current
        originalChecks = current.map(CheckSource.init)
    }

    mutating func followLocationUndo(from moved: Workspace, to restored: Workspace) {
        guard existing, let prior = moved.task(id), let actual = restored.task(id),
              !prior.sameLocation(as: actual) else { return }
        if item.sameLocation(as: prior) { item.inheritLocation(from: actual) }
        if item.updated == prior.updated { item.updated = actual.updated }
        let before = moved.subitems(of: id), after = restored.subitems(of: id)
        for index in checks.indices {
            let key = checks[index].id
            if let old = before.first(where: { $0.id == key }), checks[index].sameLocation(as: old),
               let child = after.first(where: { $0.id == key }), !child.sameLocation(as: old) {
                checks[index].inheritLocation(from: child)
            }
        }
    }

    var hasChanges: Bool {
        !item.title.trimmed.isEmpty || item.notes?.nonempty != nil || checks.contains { !$0.title.trimmed.isEmpty }
    }
    // Date, assignment or recurrence can be the only edit made before a title is entered.
    // Compare against the insertion context, which may itself already contain a date or owner.
    func changedDetails(from initial: TodoItem?) -> Bool {
        guard let initial else { return false }
        return item.startDate != initial.startDate || item.deadline != initial.deadline
            || item.reminder != initial.reminder || item.repeatRule != initial.repeatRule
            || item.projectId != initial.projectId || item.areaId != initial.areaId
            || item.headingId != initial.headingId || item.goalStageId != initial.goalStageId
            || (item.tags ?? []) != (initial.tags ?? []) || (item.someday ?? false) != (initial.someday ?? false)
            || item.priority != initial.priority || item.status != initial.status
    }
    enum CardAction { case dismiss, save, needsTitle }

    func cardAction(comparedTo original: TaskDraft?) -> CardAction {
        guard item.title.nonempty != nil else {
            return !existing && !hasChanges ? .dismiss : .needsTitle
        }
        guard existing, let original else { return .save }
        // An empty placeholder is not an edit to a stored check.
        let saved = Set(original.checks.map(\.id))
        let meaningful = checks.filter { $0.title.nonempty != nil || saved.contains($0.id) }
        return item == original.item && meaningful == original.checks ? .dismiss : .save
    }
    mutating func unlink(_ kind: Directory, id: String) {
        func detach(_ row: inout TodoItem) {
            if kind == .tags { row.tags?.removeAll { $0 == id } }
            if kind == .areas && row.areaId == id { row.areaId = nil }
            if kind == .projects && row.projectId == id {
                row.projectId = nil
                row.headingId = nil
                row.goalStageId = nil
            }
        }
        detach(&item)
        for index in checks.indices { detach(&checks[index]) }
    }
    func insertionScope(from scope: TaskScope) -> TaskScope {
        guard !existing else { return scope }
        // A drop in a filtered area targets that area's order, independent of its project's order.
        if beforeID != nil, case .directory(.areas, _) = scope { return scope }
        switch scope {
        case .directory(.projects, _), .directory(.areas, _):
            if let project = item.projectId { return .directory(.projects, project) }
            if let area = item.areaId { return .directory(.areas, area) }
            return .list(.inbox)
        default: return scope
        }
    }
    @discardableResult mutating func newCheck(after id: String? = nil) -> String {
        if let blank = checks.first(where: { $0.title.nonempty == nil }) { return blank.id }
        let row = TodoItem(
            id: UUID().uuidString, title: "", status: "todo", parentId: item.id, tags: [], order: checks.count)
        if let id, let index = checks.firstIndex(where: { $0.id == id }) {
            checks.insert(row, at: index + 1)
        } else {
            checks.append(row)
        }
        return row.id
    }
}

extension TodoItem {
    func samePlanDay(as other: TodoItem) -> Bool {
        guard let a = startDate ?? deadline, let b = other.startDate ?? other.deadline else { return false }
        return DayBoundary(DayBoundary.date(a)).contains(b)
    }
}

// A day or month is a real insertion target even if it has no tasks.
// Month headers use the first day not already covered by the seven daily rows.
struct PlanPeriod: Equatable {
    let start: Int64
    let dayNumber: Int?

    func rowLabel(for item: TodoItem) -> String? {
        guard let stamp = item.startDate else { return nil }
        let c = DayBoundary.calendar.dateComponents([.month, .day, .hour, .minute], from: DayBoundary.date(stamp))
        guard let month = c.month, let day = c.day, let hour = c.hour, let minute = c.minute else { return nil }
        let time = hour == 0 && minute == 0 ? nil : String(format: "%02d:%02d", hour, minute)
        guard dayNumber == nil else { return time }
        return "\(month)月\(day)日" + (time.map { "\n" + $0 } ?? "")
    }

    static func groups(_ entries: [TodoItem], day: DayBoundary) -> [TaskBucket] {
        let calendar = DayBoundary.calendar
        let cutoff = day.adding(8)
        let year = calendar.component(.year, from: DayBoundary.date(day.start))
        var daily: [Int64: [TodoItem]] = [:]
        var monthly: [Int64: [TodoItem]] = [:]
        var due: [TodoItem] = []
        for offset in 1...7 { daily[day.adding(offset)] = [] }
        let window = DayBoundary.date(cutoff)
        if let first = calendar.dateInterval(of: .month, for: window)?.start {
            for offset in 0..<5 {
                if let date = calendar.date(byAdding: .month, value: offset, to: first) {
                    monthly[DayBoundary.timestamp(date)] = []
                }
            }
        }
        for row in entries {
            guard let stamp = row.startDate else {
                due.append(row)
                continue
            }
            let date = DayBoundary.date(stamp)
            if stamp >= cutoff, let month = calendar.dateInterval(of: .month, for: date)?.start {
                // Do not hide a later scheduled task just because it is outside the five months.
                monthly[DayBoundary.timestamp(month), default: []].append(row)
            } else {
                // A draft can be moved back to today before the card closes.
                daily[DayBoundary.timestamp(calendar.startOfDay(for: date)), default: []].append(row)
            }
        }
        var result: [TaskBucket] = []
        for start in daily.keys.sorted() {
            let date = DayBoundary.date(start)
            let number = calendar.component(.day, from: date)
            let label = start == day.next ? "明天" : (start == day.start ? "今天" : DayBoundary(date).weekday)
            result.append(TaskBucket(id: "date-" + DayBoundary.iso(date), title: label,
                                     rows: daily[start] ?? [], period: PlanPeriod(start: start, dayNumber: number)))
        }
        let months = ["一月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "十一月", "十二月"]
        for start in monthly.keys.sorted() {
            let date = DayBoundary.date(start)
            let y = calendar.component(.year, from: date)
            let m = calendar.component(.month, from: date)
            let label = (y == year ? "" : "\(y) 年 ") + months[m - 1]
            result.append(TaskBucket(id: "month-" + DayBoundary.iso(date).prefix(7), title: label,
                                     rows: monthly[start] ?? [], period: PlanPeriod(start: max(start, cutoff), dayNumber: nil)))
        }
        if !due.isEmpty { result.append(TaskBucket(id: "deadline", title: "仅截止", rows: due)) }
        return result
    }
}

/// Selection is based on data, not the set of mounted cells in a lazy stack.
struct TaskSelection {
    static func visible(in groups: [TaskBucket], project: Bool,
                        folded: (TaskBucket) -> Bool, showsCompleted: (TaskBucket) -> Bool) -> Set<String> {
        var ids = Set<String>()
        for group in groups where group.isVisible(project: project) && !folded(group) {
            ids.formUnion(group.rows.map(\.id))
            if showsCompleted(group) { ids.formUnion(group.doneRows.map(\.id)) }
        }
        return ids
    }

    static func togglingAll(_ selection: Set<String>, visible: Set<String>) -> Set<String> {
        selection == visible ? [] : visible
    }
}

/// Bind the confirmation to the exact selection *and* the complete deletion set.
/// Equal totals are not sufficient if a child was moved while the alert was open.
struct TaskDeletionReview: Equatable {
    let selection: Set<String>
    let affected: Set<String>

    init?(book: Workspace, selection: Set<String>) {
        guard !selection.isEmpty, selection.isSubset(of: Set(book.allTasks.map(\.id))) else { return nil }
        self.selection = selection
        affected = book.familyIDs(selection)
    }

    func commit(in book: inout Workspace, selection current: Set<String>, scope: TaskScope, now: Date) throws {
        guard Self(book: book, selection: current) == self else {
            throw ChaoXiError.invalid("选中项或子项已变化，请重新确认删除。")
        }
        book.removeTasks(selection, from: scope, now: now)
        for id in affected { book.local.workInProgress?["edit:" + id] = nil }
    }
}

// One slot per lazy child. No enumerated array or optional second view per
// task. The draft has a stable scroll target even at the end of a long group.
struct TaskSlots: RandomAccessCollection {
    struct Element: Identifiable {
        let id: String
        let row: TodoItem?
        let nextID: String?
    }
    let group: TaskBucket
    let showDone: Bool
    var startIndex: Int { 0 }
    var endIndex: Int {
        group.rows.count + (showDone ? group.doneRows.count : 0) + (group.entryIndex == nil ? 0 : 1)
    }
    private func row(_ i: Int) -> TodoItem? {
        guard i < endIndex, i != group.entryIndex else { return nil }
        let j = i - ((group.entryIndex ?? endIndex) < i ? 1 : 0)
        return j < group.rows.count ? group.rows[j] : group.doneRows[j - group.rows.count]
    }
    subscript(i: Int) -> Element {
        guard let row = row(i) else { return Element(id: "task.entry.host", row: nil, nextID: nil) }
        let done = i >= group.rows.count + (group.entryIndex == nil ? 0 : 1)
        return Element(id: group.id + (done ? "-done-row:" : "-row:") + row.id,
                       row: row, nextID: self.row(i + 1)?.id)
    }
}

// Group by the local civil day. Format the public section ID and heading
// once, even when many completions share a date. Use the calendar's weekday
// for that same instant (historical Shanghai offsets are not all +08:00).
private struct LogbookDay: Equatable {
    let year: Int
    let month: Int
    let day: Int

    init(_ parts: DateComponents) {
        year = parts.year!
        month = parts.month!
        day = parts.day!
    }

    var id: String { String(format: "log-%04d-%02d-%02d", year, month, day) }

    func label(_ stamp: Int64, weekday: Int, today: DayBoundary) -> String {
        if today.contains(stamp) { return "今天" }
        let name = stamp >= today.next && stamp < today.tomorrowEnd
            ? "明天" : "\(year) 年 \(month) 月 \(day) 日"
        return name + "  " + DayBoundary.weekdayName(weekday)
    }
}

struct TaskBucket: Identifiable {
    let id: String
    let title: String
    var rows: [TodoItem]
    var doneRows: [TodoItem] = []
    var collapsed = false
    var doneCount = 0
    // A slot in the visible group, never a persisted row or part of its count.
    var entryIndex: Int?
    var period: PlanPeriod?
    var canMove: Bool { !id.hasPrefix("log-") }

    func isVisible(project: Bool) -> Bool {
        project || period != nil || !rows.isEmpty || entryIndex != nil
    }

    func isFolded(project: Bool, inserting: Bool, toggled: Bool, revealedTask: String?) -> Bool {
        if entryIndex != nil || (inserting && project) { return false }
        if let revealedTask, rows.contains(where: { $0.id == revealedTask }) { return false }
        return project ? collapsed : collapsed != toggled
    }
}

extension Workspace {
    static let recurrenceNames = [
        "daily": "每天", "weekdays": "工作日", "weekly": "每周", "monthly": "每月", "yearly": "每年",
    ]
    var pending: [Proposal] {
        get { local.drafts ?? (sample.source == "preview-only" ? Proposal.examples : []) }
        set { local.drafts = newValue }
    }
    func task(_ id: String) -> TodoItem? { allTasks.first { $0.id == id } }
    func draft(for id: String) -> TaskDraft? {
        guard let item = task(id) else { return nil }
        let children = subitems(of: id)
        return TaskDraft(item: item, checks: children, existing: true, originalChecks: children.map(TaskDraft.CheckSource.init))
    }
    func taskGroup(_ item: TodoItem) -> String {
        if let id = item.projectId, let project = group(.projects, id: id) {
            let section = project.section(for: item)
            return project.name + (section == "none" ? "" : " · " + project.groupTitle(section))
        }
        return item.areaId.flatMap { group(.areas, id: $0)?.name } ?? ""
    }
    func belongs(_ row: TodoItem, to kind: Directory, id: String) -> Bool {
        switch kind {
        case .projects: return row.projectId == id
        case .areas: return row.areaId == id || row.projectId.flatMap { group(.projects, id: $0)?.areaId } == id
        case .tags: return row.tags?.contains(id) == true
        }
    }
    func completed(_ scope: TaskScope, day: DayBoundary) -> [TodoItem] {
        let finished = tasks(.list(.logbook), on: day)
        switch scope {
        case .list(.today): return finished.filter { day.contains($0.completedDate ?? $0.updated) }
        case .directory(let type, let id): return finished.filter { belongs($0, to: type, id: id) }
        default: return []
        }
    }
    // The editor still uses an empty evening bucket. Both visible lists omit its header until needed.
    func todayPreview(on day: DayBoundary) -> [TaskBucket] {
        Self.todayPreview(from: buckets(.list(.today), day: day))
    }
    static func todayPreview(from groups: [TaskBucket]) -> [TaskBucket] {
        groups.compactMap { group in
            guard group.id == "day" else { return group.isVisible(project: false) ? group : nil }
            var preview = group
            preview.rows = Array(group.rows.prefix(4))
            return preview
        }
    }
    func buckets(_ scope: TaskScope, day: DayBoundary, filter: String? = nil, adding: TaskDraft? = nil,
                 source: TaskSource? = nil) -> [TaskBucket] {
        let source = source ?? TaskSource(self)
        let areaID = filter.flatMap { $0.hasPrefix("area:") ? String($0.dropFirst(5)) : nil }
        let projectID = filter.flatMap { $0.hasPrefix("project:") ? String($0.dropFirst(8)) : nil }
        let tag = filter.map { $0.hasPrefix("tag:") ? String($0.dropFirst(4)) : $0 }
        func match(_ item: TodoItem) -> Bool {
            guard let filter, let tag else { return true }
            if let areaID { return item.areaId == areaID || item.projectId.flatMap { source.projects[$0]?.areaId } == areaID }
            if let projectID { return item.projectId == projectID }
            if filter == "direct" { return item.projectId == nil }
            if filter == "no-tag" { return item.tags?.isEmpty != false }
            return item.tags?.contains(tag) == true
        }
        var entries = tasks(scope, on: day, source: source)
        if filter != nil { entries = entries.filter(match) }
        let entry = adding.flatMap { draft -> TaskDraft? in
            guard !draft.existing, scope != .list(.logbook),
                  !source.rows.contains(where: { $0.id == draft.id }) else { return nil }
            return draft
        }
        if let entry {
            // Use the regular grouping code, including dates for which there are no saved rows.
            let index: Int
            if let before = entry.beforeID, let target = entries.firstIndex(where: { $0.id == before }) {
                index = target
            } else {
                index = entry.beforeID == "$end" ? entries.endIndex : 0
            }
            entries.insert(entry.item, at: index)
            if scope == .list(.upcoming) { entries = plannedOrder(entries, on: day) }
        }
        var groups: [TaskBucket] = []
        func bucket(_ key: String, _ caption: String, _ rows: [TodoItem], _ group: GroupItem? = nil, count: Int = 0)
        {
            groups.append(
                TaskBucket(
                    id: key, title: caption, rows: rows, collapsed: group?.collapsed(key) ?? false, doneCount: count
                ))
        }
        switch scope {
        case .list(.today):
            bucket("day", "待完成", entries.filter { !$0.isEvening(day) })
            bucket("evening", "今晚", entries.filter { $0.isEvening(day) })
        case .list(.upcoming):
            groups = PlanPeriod.groups(entries, day: day)
        case .list(.logbook):
            let calendar = DayBoundary.calendar
            // Reuse the section ID for consecutive completions on the same
            // civil day. Only a long run needs the exact half-open interval.
            var positions: [String: Int] = [:]
            var last: (key: LogbookDay?, index: Int)?
            // Stay on the per-stamp path for small groups. Resolving a
            // calendar interval for every pair is slower than reading components.
            var interval: DateInterval?
            for item in entries {
                let raw = item.completedDate ?? item.updated
                let date = raw.map(DayBoundary.date)
                if let date, let last, let interval, date >= interval.start && date < interval.end {
                    groups[last.index].rows.append(item)
                    continue
                }
                let parts = date.map { calendar.dateComponents([.year, .month, .day, .weekday], from: $0) }
                let key = parts.map(LogbookDay.init)
                if let last, last.key == key {
                    groups[last.index].rows.append(item)
                    if let date, groups[last.index].rows.count == 16 {
                        interval = calendar.dateInterval(of: .day, for: date)
                    }
                    continue
                }
                interval = nil
                let id = key?.id ?? "log-unknown"
                if let index = positions[id] {
                    last = (key, index)
                    groups[index].rows.append(item)
                } else {
                    last = (key, groups.count)
                    positions[id] = groups.count
                    if let key, let raw, let weekday = parts?.weekday {
                        bucket(id, key.label(raw, weekday: weekday, today: day), [item])
                    } else {
                        bucket(id, "更早", [item])
                    }
                }
            }
        case .directory(.projects, let id):
            if let project = source.projects[id] {
                // Match section(for:) including legacy stages and missing headings.
                // Resolve each row once and retain the order within every bucket.
                let headings = Set((project.headings ?? []).map(\.id))
                var stages: [String: String] = [:]
                for stage in project.goal?.stages ?? [] where stage.archived != true && stages[stage.id] == nil {
                    stages[stage.id] = stage.headingId.flatMap { headings.contains($0) ? $0 : nil } ?? stage.id
                }
                func section(_ row: TodoItem) -> String {
                    if let h = row.headingId, headings.contains(h) { return h }
                    return row.goalStageId.flatMap { stages[$0] } ?? "none"
                }
                let done = source.rows.filter {
                    $0.parentId == nil && $0.done && $0.projectId == id && match($0)
                }.sorted { ($0.completedDate ?? 0) > ($1.completedDate ?? 0) }
                let pendingBySection = Dictionary(grouping: entries, by: section)
                let doneBySection = Dictionary(grouping: done, by: section)
                let folded = local.optionsValue.foldedProjects?.contains(id) == true
                for key in project.groupIDs {
                    let rows = pendingBySection[key] ?? []
                    let sectionDone = doneBySection[key] ?? []
                    // Empty sections (including the ungrouped destination) remain drop targets.
                    groups.append(TaskBucket(
                        id: key, title: key == "none" ? "未分组" : project.groupTitle(key), rows: rows,
                        doneRows: sectionDone,
                        collapsed: folded,
                        doneCount: sectionDone.count))
                }
            }
        case .directory(let dir, let id): bucket("none", "进行中", entries, group(dir, id: id))
        default: bucket("active", "待完成", entries)
        }
        if let entry {
            for i in groups.indices {
                guard let slot = groups[i].rows.firstIndex(where: { $0.id == entry.id }) else { continue }
                groups[i].rows.remove(at: slot)
                groups[i].entryIndex = slot
                break
            }
        }
        return groups
    }
    mutating func put(_ row: TodoItem) {
        local.completions[row.id] = nil
        if let i = local.tasks.firstIndex(where: { $0.id == row.id }) {
            local.tasks[i] = row
        } else if let i = sample.things.tasks.firstIndex(where: { $0.id == row.id }) {
            sample.things.tasks[i] = row
        } else {
            local.tasks.append(row)
        }
    }
    mutating func eraseTasks(_ ids: Set<String>) {
        local.tasks.removeAll { ids.contains($0.id) }
        if sample.things.tasks.contains(where: { ids.contains($0.id) }) {
            sample.things.tasks.removeAll { ids.contains($0.id) }
        }
        for id in ids { local.completions[id] = nil }
        for key in Array(local.displayOrders.keys) where key.contains(":") {
            local.displayOrders[key]?.removeAll { ids.contains($0) }
        }
    }
    func familyIDs(_ seed: Set<String>) -> Set<String> {
        var result = seed
        let rows = allTasks
        var old = -1
        while old != result.count {
            old = result.count
            for item in rows where item.parentId.map(result.contains) == true { result.insert(item.id) }
        }
        return result
    }
    mutating func removeTasks(_ ids: Set<String>, from scope: TaskScope = .list(.today), now: Date = Date()) {
        let all = familyIDs(ids)
        let removed = allTasks.filter { all.contains($0.id) }
        if !removed.isEmpty {
            // Capture the source's visual order before eraseTasks removes all display ranks.
            let visible = buckets(scope, day: orderingDay).flatMap(\.rows).map(\.id).filter(ids.contains)
            let batch = TrashBatch(date: now, tasks: removed, visibleTaskIDs: visible)
            local.recycle = [batch] + (local.recycle ?? [])
            eraseTasks(all)
        }
    }
    mutating func recover(_ batchID: String) throws {
        guard let item = local.recycle?.first(where: { $0.id == batchID }) else { return }
        let current = Set(allTasks.map(\.id))
        guard current.isDisjoint(with: item.tasks.map(\.id)),
            item.records.allSatisfy({ record(key: $0.key) == nil })
        else { throw ChaoXiError.invalid("已有同一标识的记录，无法恢复。") }
        let prior = self
        for var row in item.tasks {
            if let id = row.projectId, group(.projects, id: id) == nil {
                row.projectId = nil
                row.headingId = nil
                row.goalStageId = nil
            }
            if let id = row.areaId, group(.areas, id: id) == nil { row.areaId = nil }
            row.tags = row.tags?.filter { group(.tags, id: $0) != nil }
            if row.parentId.map({ !current.contains($0) && !item.tasks.map(\.id).contains($0) }) == true {
                row.parentId = nil
            }
            put(row)
        }
        // Legacy trash has no view ranks. Use the saved task order, not the storage sequence.
        let restored = Set(item.tasks.map(\.id))
        let visible = (item.visibleTaskIDs ?? []).filter(restored.contains)
        let fallback = item.tasks.sorted { $0.order < $1.order }.map(\.id)
        promoteArrivals(from: prior, ids: visible + fallback, on: orderingDay)
        for record in item.records { try saveRecord(record) }
        local.recycle?.removeAll { $0.id == batchID }
    }
    func checkParent(_ row: TodoItem) throws {
        if let pid = row.projectId {
            guard let p = group(.projects, id: pid),
                row.headingId.map({ id in p.headings?.contains { $0.id == id } == true }) != false
            else {
                throw ChaoXiError.invalid("项目或分组已变动，请重新选择归属。")
            }
        } else if row.headingId != nil || row.goalStageId != nil {
            throw ChaoXiError.invalid("请先选择项目。")
        }
        if let id = row.areaId, group(.areas, id: id) == nil { throw ChaoXiError.invalid("区域已不存在。") }
        if (row.tags ?? []).contains(where: { group(.tags, id: $0) == nil }) {
            throw ChaoXiError.invalid("标签已变更，请重新选择。")
        }
    }
    @discardableResult
    mutating func save(_ draft: TaskDraft, scope: TaskScope, on day: DayBoundary, now: Date = Date()) throws
        -> String
    {
        var row = draft.item
        row.title = try row.title.required("待办标题", limit: 2000)
        let stamp = DayBoundary.timestamp(now)
        let old = task(row.id)
        guard (old != nil) == draft.existing, !row.id.isEmpty else { throw ChaoXiError.invalid("这条待办已变更，请返回清单刷新。") }
        try checkParent(row)
        if row.someday == true {
            row.startDate = nil
            row.reminder = nil
        }
        if row.repeatRule.map({ Self.recurrenceNames[$0] == nil }) == true { throw ChaoXiError.invalid("重复规则不可用。") }
        if !draft.existing { row.order = max(-1_000_000_000, (allTasks.map(\.order).min() ?? 0)) - 1 }
        row.updated = stamp
        row.created = row.created ?? stamp
        if row.done { row.completedDate = row.completedDate ?? stamp } else { row.completedDate = nil }
        let existingChecks = subitems(of: row.id)
        let resolved = draft.existing ? try draft.mergedChecks(with: existingChecks) : draft.checks
        let children = resolved.filter { !$0.title.trimmed.isEmpty }
        let existingIDs = Set(existingChecks.map(\.id))
        guard Set(children.map(\.id)).count == children.count,
            children.allSatisfy({ $0.id != row.id && (existingIDs.contains($0.id) || task($0.id) == nil) })
        else { throw ChaoXiError.invalid("检查清单存在重复条目。") }
        let prior = self
        let before = tasks(scope, on: day).filter { $0.id != row.id }
        if let old {
            var compare = row
            compare.updated = old.updated
            compare.created = old.created
            compare.reminder = old.reminder
            if compare == old {
                row.updated = old.updated
                row.created = old.created
            }
        }
        put(row)
        let removed = existingIDs.subtracting(children.map(\.id))
        if !removed.isEmpty { eraseTasks(familyIDs(removed)) }
        // Linked items may inherit their location implicitly from the parent on the desktop.
        // Preserve their exact fields and order when the parent is just rescheduled or checked off.
        let moved = !row.sameLocation(as: old)
        let orderChanged = children.map(\.id) != existingChecks.map(\.id)
        for (i, var child) in children.enumerated() {
            if !moved && !orderChanged && child == existingChecks[i] { continue }
            child.title = child.title.trimmed
            child.parentId = row.id
            if moved || !existingIDs.contains(child.id) { child.inheritLocation(from: row) }
            if orderChanged { child.order = i }
            child.updated = stamp
            child.created = child.created ?? stamp
            child.completedDate = child.done ? (child.completedDate ?? stamp) : nil
            if let prior = task(child.id) {
                var compare = child
                compare.updated = prior.updated
                compare.created = prior.created
                if compare == prior { child = prior }
            }
            put(child)
        }
        if moved && old != nil { moveDescendants(of: [row.id]) }
        if row.done && old?.done != true { generateNext(row, now: now) }
        promoteArrivals(from: prior, ids: [row.id], on: day)
        if draft.beforeID != nil && scope != .list(.logbook) {
            var order = before.map(\.id)
            let index =
                draft.beforeID.flatMap { order.firstIndex(of: $0) } ?? (draft.beforeID == "$end" ? order.count : 0)
            if tasks(scope, on: day).contains(where: { $0.id == row.id }) {
                order.insert(row.id, at: index)
                setTaskOrder(order, in: scope, on: day)
                if case .directory(.projects, let project) = scope, row.projectId == project,
                    draft.beforeID != nil {
                    // Persist the drop in the desktop order too, using the same path as a row move.
                    let section = group(.projects, id: project)?.section(for: row) ?? "none"
                    let target = draft.beforeID.flatMap { key in
                        before.first { $0.id == key && group(.projects, id: project)?.section(for: $0) == section }
                    }
                    try moveItem(row.id, nextTo: target?.id, after: draft.beforeID == "$end",
                                 in: scope, targetBucket: section, day: day, persistInsertion: true)
                }
            }
        }
        return row.id
    }
    mutating func generateNext(_ item: TodoItem, now: Date) {
        guard let rule = item.repeatRule, item.parentId == nil,
            item.recurrenceGeneratedAt == nil || (item.recurrenceSourceId != nil && item.recurrenceGeneratedAt == item.created),
            !allTasks.contains(where: { $0.recurrenceSourceId == item.id })
        else { return }
        let calendar = DayBoundary.calendar
        let nowDay = DayBoundary(now)
        var value = DayBoundary.date(item.startDate ?? nowDay.start)
        let component: Calendar.Component
        switch rule {
        case "daily", "weekdays": component = .day
        case "weekly": component = .weekOfYear
        case "monthly": component = .month
        case "yearly": component = .year
        default: return
        }
        repeat {
            guard let future = calendar.date(byAdding: component, value: 1, to: value) else { return }
            value = future
        } while value < DayBoundary.date(nowDay.next) || (rule == "weekdays" && calendar.isDateInWeekend(value))
        var next = item.copyAsNew()
        let newStart = DayBoundary.timestamp(value)
        next.shift(milliseconds: newStart - (item.startDate ?? nowDay.start))
        next.startDate = newStart
        next.someday = false
        next.recurrenceSourceId = item.id
        // Things checks the marker on the completed source. Older phones stamped the child.
        var source = item
        source.recurrenceGeneratedAt = DayBoundary.timestamp(now)
        put(source)
        next.recurrenceGeneratedAt = nil
        next.created = source.recurrenceGeneratedAt
        next.updated = next.created
        let prior = self
        put(next)
        promoteArrivals(from: prior, ids: [next.id], on: nowDay)
        for child in subitems(of: item.id) { put(child.copyAsNew(parent: next.id)) }
    }
    // Walk only live branches. A canceled parent also cuts off its descendants.
    private mutating func moveDescendants(of roots: Set<String>) {
        let rows = allTasks
        let children = Dictionary(grouping: rows.filter { $0.status != "canceled" }, by: \.parentId)
        var pending = rows.filter { roots.contains($0.id) && $0.status != "canceled" }
        var seen = roots
        while let parent = pending.popLast() {
            for var child in children[parent.id] ?? [] where seen.insert(child.id).inserted {
                if !child.sameLocation(as: parent) {
                    child.inheritLocation(from: parent)
                    put(child)
                }
                pending.append(child)
            }
        }
    }

    fileprivate mutating func rebaseMovedDrafts(from prior: Workspace) throws {
        guard let drafts = local.workInProgress, !drafts.isEmpty else { return }
        let before = Dictionary(uniqueKeysWithValues: prior.allTasks.map { ($0.id, $0) })
        let after = Dictionary(uniqueKeysWithValues: allTasks.map { ($0.id, $0) })
        for (id, row) in after where !row.sameLocation(as: before[id]) {
            let key = "edit:" + id
            guard let bytes = drafts[key] else { continue }
            guard var draft = try? JSONDecoder().decode(TaskDraft.self, from: bytes),
                draft.existing, draft.id == id,
                draft.item.sameLocation(as: before[id]) || draft.item.sameLocation(as: row)
            else { throw ChaoXiError.invalid("待办草稿的归属有冲突，请先处理草稿再移动。") }
            let current = prior.subitems(of: id)
            if local.optionsValue.keepInput {
                try draft.refreshChecks(from: current)
            } else {
                // Validate a previously retained draft, but do not add new checklist data to it.
                _ = try draft.mergedChecks(with: current)
            }
            draft.item.inheritLocation(from: row)
            for i in draft.checks.indices {
                let check = draft.checks[i]
                if let child = after[check.id] {
                    guard child.parentId == id, child.status != "canceled" else {
                        throw ChaoXiError.invalid("草稿中的检查项已变更，请先处理草稿。")
                    }
                    draft.checks[i].inheritLocation(from: child)
                } else if check.created != nil || local.recycle?.contains(where: { batch in
                    batch.tasks.contains { $0.id == check.id }
                }) == true {
                    throw ChaoXiError.invalid("草稿中的检查项已删除，请先处理草稿。")
                }
            }
            local.workInProgress?[key] = try JSONEncoder().encode(draft)
        }
    }

    mutating func batch(_ ids: Set<String>, orderedIDs: [String] = [], change: (inout TodoItem) -> Void) throws {
        let prior = self
        var changed = allTasks.filter { ids.contains($0.id) }
        guard changed.count == ids.count else { throw ChaoXiError.invalid("部分任务已被移除。") }
        var relocated = Set<String>()
        for i in changed.indices {
            let previous = changed[i]
            change(&changed[i])
            if !changed[i].sameLocation(as: previous) { relocated.insert(previous.id) }
            changed[i].updated = DayBoundary.timestamp(Date())
            try checkParent(changed[i])
        }
        for item in changed { put(item) }
        if !relocated.isEmpty { moveDescendants(of: relocated) }
        let sequence = orderedIDs.filter(ids.contains) + changed.map(\.id)
        promoteArrivals(from: prior, ids: sequence, on: orderingDay)
    }
    mutating func duplicate(_ ids: Set<String>, orderedIDs: [String] = []) {
        let prior = self
        var created: [String] = []
        for row in ordered(allTasks.filter { ids.contains($0.id) }, by: orderedIDs) {
            let copy = row.copyAsNew()
            put(copy)
            created.append(copy.id)
            for child in subitems(of: row.id) { put(child.copyAsNew(parent: copy.id)) }
        }
        promoteArrivals(from: prior, ids: created, on: orderingDay)
    }
    @discardableResult
    mutating func convertToProject(_ taskID: String) throws -> String {
        guard let row = task(taskID), row.parentId == nil else { throw ChaoXiError.invalid("待办已不存在。") }
        let id = try addGroup(.projects, name: row.title)
        if var project = group(.projects, id: id) {
            project.notes = row.notes
            project.deadline = row.deadline
            project.areaId = row.areaId ?? row.projectId.flatMap { group(.projects, id: $0)?.areaId }
            try saveGroup(.projects, project)
        }
        let prior = self
        let children = subitems(of: taskID)
        for var child in children {
            child.parentId = nil
            child.projectId = id
            child.areaId = nil
            child.headingId = nil
            child.goalStageId = nil
            put(child)
        }
        eraseTasks([taskID])
        promoteArrivals(from: prior, ids: children.map(\.id), on: orderingDay)
        return id
    }
}

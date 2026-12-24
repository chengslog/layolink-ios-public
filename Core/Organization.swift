import Foundation

extension Workspace {
    mutating func saveGroup(_ kind: Directory, _ value: GroupItem) throws {
        var row = value
        row.name = try row.name.required(kind.rawValue + "名称", limit: 200)
        guard !row.id.isEmpty else { throw ChaoXiError.invalid("缺少分类标识。") }
        let prior = self
        let entries = groups(kind)
        let existing = group(kind, id: row.id)
        if existing == nil { row.order = (entries.map(\.order).max() ?? -1) + 1 }
        let now = DayBoundary.timestamp(Date())
        if kind != .tags {
            row.created = row.created ?? now
            row.updated = now
        }
        switch kind {
        case .projects:
            if let id = row.areaId, group(.areas, id: id) == nil { throw ChaoXiError.invalid("请选择有效区域。") }
            guard ["active", "onhold", "completed", "canceled"].contains(row.status ?? "active"),
                Set((row.headings ?? []).map(\.id)).count == (row.headings ?? []).count
            else {
                throw ChaoXiError.invalid("项目状态或分组有误。")
            }
            row.status = row.status ?? "active"
            if let index = local.projects.firstIndex(where: { $0.id == row.id }) {
                local.projects[index] = row
            } else if let index = sample.things.projects.firstIndex(where: { $0.id == row.id }) {
                sample.things.projects[index] = row
            } else {
                local.projects.append(row)
            }
        case .areas:
            if let index = local.areas.firstIndex(where: { $0.id == row.id }) {
                local.areas[index] = row
            } else if let index = sample.things.areas.firstIndex(where: { $0.id == row.id }) {
                sample.things.areas[index] = row
            } else {
                local.areas.append(row)
            }
        case .tags:
            // A restored pre-29 creation draft may still point at a parent.
            if existing == nil { row.parentId = nil }
            var seen: Set<String> = [row.id]
            var parent = row.parentId
            while let id = parent {
                guard seen.insert(id).inserted, let next = group(.tags, id: id) else {
                    throw ChaoXiError.invalid("上级标签不能是自己或它的下级。")
                }
                parent = next.parentId
            }
            if let index = local.tags?.firstIndex(where: { $0.id == row.id }) {
                local.tags?[index] = row
            } else if let index = sample.things.tags.firstIndex(where: { $0.id == row.id }) {
                sample.things.tags[index] = row
            } else {
                local.tags = (local.tags ?? []) + [row]
            }
        }
        if existing == nil || (kind == .projects && (existing?.status ?? "active") != row.status) {
            local.displayOrders[kind.key] = [row.id] + entries.map(\.id).filter { $0 != row.id }
        }
        if kind == .projects, let existing,
            existing.areaId != row.areaId || existing.status != row.status {
            promoteProjectMembers(row.id, from: prior)
        }
    }

    private mutating func promoteProjectMembers(_ id: String, from prior: Workspace) {
        let ids = prior.buckets(.directory(.projects, id), day: orderingDay).flatMap { $0.rows.map(\.id) }
        promoteArrivals(from: prior, ids: ids, on: orderingDay)
    }

    mutating func removeGroup(_ kind: Directory, id: String) throws {
        guard let group = group(kind, id: id) else { return }
        let prior = self
        switch kind {
        case .projects:
            for var item in allTasks where item.projectId == id {
                item.projectId = nil
                item.headingId = nil
                item.goalStageId = nil
                item.areaId = item.areaId ?? group.areaId
                put(item)
            }
            local.projects.removeAll { $0.id == id }
            sample.things.projects.removeAll { $0.id == id }
        case .areas:
            for var project in groups(.projects) where project.areaId == id {
                project.areaId = nil
                try saveGroup(.projects, project)
            }
            for var row in allTasks where row.areaId == id {
                row.areaId = nil
                put(row)
            }
            local.areas.removeAll { $0.id == id }
            sample.things.areas.removeAll { $0.id == id }
        case .tags:
            for var tag in groups(.tags) where tag.parentId == id {
                tag.parentId = group.parentId
                try saveGroup(.tags, tag)
            }
            for var row in allTasks where row.tags?.contains(id) == true {
                row.tags?.removeAll { $0 == id }
                put(row)
            }
            local.tags?.removeAll { $0.id == id }
            sample.things.tags.removeAll { $0.id == id }
        }
        let ids = prior.buckets(.directory(kind, id), day: orderingDay).flatMap { $0.rows.map(\.id) }
        promoteArrivals(from: prior, ids: ids, on: orderingDay)
        local.displayOrders[kind.key]?.removeAll { $0 == id }
        let scope = TaskScope.directory(kind, id).key
        local.displayOrders[scope] = nil
        local.optionsValue.hiddenFolders.remove(scope)
        if local.optionsValue.defaultScope == scope { local.optionsValue.defaultScope = "inbox" }
        if kind == .projects { local.optionsValue.foldedProjects?.remove(id) }
        local.workInProgress?["group:" + scope] = nil
    }
    @discardableResult
    mutating func heading(_ projectID: String, id: String? = nil, name: String) throws -> String {
        guard var project = group(.projects, id: projectID) else { throw ChaoXiError.invalid("找不到项目。") }
        let title = try name.required("分组名称")
        let selected = id ?? UUID().uuidString
        var headings = project.headings ?? []
        if let i = headings.firstIndex(where: { $0.id == selected }) {
            headings[i].title = title
        } else if let i = project.goal?.stages.firstIndex(where: { $0.id == selected }) {
            project.goal?.stages[i].name = title
        } else {
            headings.append(GroupItem.Heading(id: selected, title: title, order: headings.count))
            var order = project.groupIDs
            order.insert(selected, at: 0)
            project.groupOrder = order
        }
        project.headings = headings
        try saveGroup(.projects, project)
        return selected
    }
    mutating func deleteHeading(_ projectID: String, id: String) throws {
        guard var project = group(.projects, id: projectID), id != "none" else { return }
        let prior = self
        for var row in allTasks where row.projectId == projectID && project.section(for: row) == id {
            row.headingId = nil
            row.goalStageId = nil
            put(row)
        }
        project.headings?.removeAll { $0.id == id }
        project.groupOrder?.removeAll { $0 == id }
        if let goal = project.goal {
            for (index, stage) in goal.stages.enumerated() where stage.id == id || stage.headingId == id {
                project.goal?.stages[index].archived = true
                project.goal?.stages[index].headingId = nil
            }
        }
        try saveGroup(.projects, project)
        promoteProjectMembers(projectID, from: prior)
    }
    mutating func moveHeading(_ projectID: String, from: String, to: String, after: Bool) throws {
        guard var project = group(.projects, id: projectID), project.groupIDs.contains(from), from != to else {
            return
        }
        var order = project.groupIDs.filter { $0 != from }
        guard let i = order.firstIndex(of: to) else { return }
        order.insert(from, at: i + (after ? 1 : 0))
        guard order != project.groupIDs else { return }
        project.groupOrder = order
        try saveGroup(.projects, project)
    }
    // A plan drop changes the start and the rank together. A dated row is a
    // precise target within a month, while a month header uses its first available day.
    private mutating func movePlanItem(
        _ row: TodoItem, nextTo target: String?, after: Bool, destination: TaskBucket, day: DayBoundary
    ) throws {
        let peer = destination.rows.first { $0.id == target }
        guard target == nil || peer != nil else { throw ChaoXiError.invalid("放置位置已变更。") }
        let targetStart: Int64
        if let period = destination.period {
            let stamp = peer?.startDate ?? period.start
            targetStart = DayBoundary(DayBoundary.date(stamp)).start
        } else {
            // A deadline is never rewritten by a scheduling gesture.
            guard destination.id == "deadline", let peer, row.startDate == nil,
                  row.samePlanDay(as: peer), let due = row.deadline else { return }
            targetStart = DayBoundary(DayBoundary.date(due)).start
        }
        guard targetStart >= day.next else { throw ChaoXiError.invalid("放置日期已过，请重新拖动。") }
        var updated = self
        let scope = TaskScope.list(.upcoming)
        let oldDay = row.startDate.map { DayBoundary(DayBoundary.date($0)).start }
        let reschedule = destination.period != nil && oldDay != targetStart
        if reschedule {
            let clock = (row.startDate ?? 0) - (oldDay ?? 0)
            var timing = TaskTiming(row)
            timing.choose(targetStart + clock)
            try updated.batch([row.id]) { timing.apply(&$0) }
        }
        let all = updated.tasks(scope, on: day)
        guard let moved = all.first(where: { $0.id == row.id }) else {
            throw ChaoXiError.invalid("待办已不在计划中。")
        }
        let peers = all.filter {
            ($0.startDate == nil) == (moved.startDate == nil) && $0.samePlanDay(as: moved)
        }.map(\.id)
        var ordered = peers.filter { $0 != row.id }
        if let target {
            guard let index = ordered.firstIndex(of: target) else { throw ChaoXiError.invalid("放置位置已变更。") }
            ordered.insert(row.id, at: index + (after ? 1 : 0))
        } else {
            ordered.insert(row.id, at: after ? ordered.count : 0)
        }
        guard reschedule || peers != ordered else { return }
        let changed = Set(peers)
        var sequence = ordered.makeIterator()
        let ids = all.map { changed.contains($0.id) ? (sequence.next() ?? $0.id) : $0.id }
        updated.setTaskOrder(ids, in: scope, on: day)
        self = updated
    }

    mutating func moveItem(
        _ id: String, nextTo target: String?, after: Bool, in scope: TaskScope, targetBucket: String,
        day: DayBoundary, persistInsertion: Bool = false
    ) throws {
        guard let row = task(id), !row.done, row.parentId == nil, target != id else { return }
        var groups = buckets(scope, day: day)
        guard let source = groups.first(where: { $0.rows.contains(where: { $0.id == id }) }), source.canMove else {
            return
        }
        if scope == .list(.upcoming) {
            guard let destination = groups.first(where: { $0.id == targetBucket }) else {
                throw ChaoXiError.invalid("放置位置已变更。")
            }
            try movePlanItem(row, nextTo: target, after: after, destination: destination, day: day)
            return
        }
        if source.id != targetBucket {
            guard case .directory(.projects, let projectID) = scope, let project = group(.projects, id: projectID),
                project.groupIDs.contains(targetBucket)
            else { throw ChaoXiError.invalid("请在同一时段内排序。") }
            try batch([id]) { item in
                item.headingId = project.headings?.first { $0.id == targetBucket }?.id
                item.goalStageId =
                    project.goal?.stages.first { $0.id == targetBucket || $0.headingId == targetBucket }?.id
            }
            groups = buckets(scope, day: day)
        }
        guard let dest = groups.first(where: { $0.id == targetBucket }), dest.canMove else { return }
        var list = dest.rows.map(\.id).filter { $0 != id }
        if let target {
            guard let index = list.firstIndex(of: target) else { throw ChaoXiError.invalid("放置位置已变更。") }
            list.insert(id, at: index + (after ? 1 : 0))
        } else {
            list.insert(id, at: after ? list.count : 0)
        }
        if !persistInsertion && source.id == targetBucket && list == dest.rows.map(\.id) { return }
        let arranged = groups.filter(\.canMove).flatMap { $0.id == targetBucket ? list : $0.rows.map(\.id) }
        setTaskOrder(arranged, in: scope, on: day)
        if case .directory(.projects, _) = scope {
            preserveOtherOrders(for: Set(arranged), except: scope, day: day)
            for (i, ref) in arranged.enumerated() {
                if var item = task(ref) {
                    item.order = i
                    put(item)
                }
            }
        }
    }
    @discardableResult
    mutating func scheduleSection(_ projectID: String, section: String?, date: Int64, replace: Bool = false) throws
        -> Int
    {
        guard let project = group(.projects, id: projectID) else { throw ChaoXiError.invalid("项目已不存在。") }
        let ids = Set(
            allTasks.filter { item in
                item.projectId == projectID && item.status == "todo" && item.parentId == nil
                    && (section == nil || project.section(for: item) == section)
                    && (replace || (item.startDate == nil && item.someday != true))
            }.map(\.id))
        let visible = buckets(.directory(.projects, projectID), day: orderingDay).flatMap { $0.rows.map(\.id) }
        try batch(ids, orderedIDs: visible) { item in
            if let old = item.startDate, let remind = item.reminder { item.reminder = remind + date - old }
            item.startDate = date
            item.someday = false
        }
        return ids.count
    }
    @discardableResult
    mutating func accept(_ draft: Proposal, selected: Set<String>, day: DayBoundary) throws -> [String] {
        guard pending.contains(where: { $0.id == draft.id }), !selected.isEmpty,
            selected.isSubset(of: Set(draft.rows.map(\.id)))
        else { throw ChaoXiError.invalid("请选择要添加的待办。") }
        var copy = self
        var keys: [String] = []
        for entry in draft.rows.reversed() where selected.contains(entry.id) {
            var row = TodoItem.blank(.list(.inbox), on: day)
            row.title = entry.title
            row.notes = entry.notes
            row.projectId = entry.projectId
            row.headingId = entry.headingId
            row.areaId = entry.areaId
            row.tags = entry.tags ?? []
            row.blockId = entry.blockId
            row.startDate = entry.startDate
            row.deadline = entry.deadline
            if let raw = entry.schedule, let schedule = Schedule(rawValue: raw) {
                row.startDate = schedule.start(in: day)
                row.someday = schedule == .someday
            }
            keys.append(
                try copy.save(TaskDraft(item: row, checks: [], existing: false), scope: .list(.today), on: day))
        }
        guard keys.count == selected.count else { throw ChaoXiError.invalid("待确认条目标识重复，未写入。") }
        copy.pending.removeAll { $0.id == draft.id }
        copy.local.rejected = (copy.local.rejected ?? []) + [draft.id]
        self = copy
        return keys.reversed()
    }
}

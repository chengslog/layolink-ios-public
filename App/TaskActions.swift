import SwiftUI

extension TaskPage {
    private var selectedRows: [TodoItem] {
        buckets.flatMap { group in
            group.rows + (showsCompleted(for: group) ? group.doneRows : [])
        }.filter { app.selection.contains($0.id) }
    }
    @ViewBuilder func board(_ kind: TaskPanel) -> some View {
        switch kind {
        case .time, .bulkTime:
            ScheduleBoard(item: kind == .bulkTime ? nil : moving ?? app.taskDraft?.item, dismiss: closeBoard) {
                timing in
                let tonight = app.day.isEvening(timing.start)
                if kind == .bulkTime {
                    let ids = app.selection
                    if app.perform(tonight ? "已安排到今晚" : "已批量调整时间", { w in
                        try w.batch(ids, orderedIDs: selectedRows.map(\.id)) { timing.apply(&$0) }
                    }) {
                        finishBatch()
                        if tonight { revealTonight(ids) }
                    }
                } else if let moving {
                    if app.perform(tonight ? "已安排到今晚" : "已调整时间", { w in
                        try w.batch([moving.id]) { timing.apply(&$0) }
                    }) {
                        closeBoard()
                        if tonight { revealTonight([moving.id]) }
                    }
                } else {
                    if var draft = app.taskDraft {
                        timing.apply(&draft.item)
                        app.taskDraft = draft
                    }
                    closeBoard()
                }
            }
        case .deadline:
            DeadlineBoard(current: app.taskDraft?.item.deadline, dismiss: closeBoard) { deadline in
                app.taskDraft?.item.deadline = deadline
                closeBoard()
            }
        case .tags, .bulkTags:
            TagBoard(
                initial: kind == .bulkTags ? [] : Set(app.taskDraft?.item.tags ?? []), batch: kind == .bulkTags,
                dismiss: closeBoard
            ) { chosen in
                let ordered = book.groups(.tags).map(\.id).filter(chosen.contains)
                if kind == .bulkTags {
                    if app.perform(
                        "已添加标签",
                        { w in
                            try w.batch(app.selection, orderedIDs: selectedRows.map(\.id)) { row in
                                let previous = row.tags ?? []
                                row.tags = previous + ordered.filter { !previous.contains($0) }
                            }
                        })
                    {
                        finishBatch()
                    }
                } else {
                    if Set(app.taskDraft?.item.tags ?? []) != Set(ordered) {
                        app.taskDraft?.item.tags = ordered
                    }
                    closeBoard()
                }
            }
        case .check(let key): checkboard(key)
        case .filter: filterBoard
        case .more: extraBoard
        case .convert: if let draft = app.taskDraft { conversionBoard(draft) }
        case .search: searchBoard
        case .repeatRule: repeatBoard
        case .detail:
            Floating("完整详情", icon: "info18", dismiss: closeBoard) {
                Text(taskText).cx(15).textSelection(.enabled).lineSpacing(5).padding(9)
            }
        case .owner:
            if let draft = app.taskDraft { ownerBoard(draft) }
        case .bulkMore: bulkBoard
        case .bulkMove:
            BatchMoveBoard(orderedIDs: selectedRows.map(\.id), dismiss: closeBoard, finish: finishBatch)
        default: folderBoard(kind)
        }
    }
    var filterBoard: some View {
        Floating("筛选", icon: "rows22", dismiss: closeBoard) {
            ForEach(filterOptions, id: \.0) { key, name in
                let icon =
                    key.hasPrefix("area:")
                    ? "folder" : key.hasPrefix("project:") ? "project13" : key.isEmpty ? "rows22" : "tag13"
                let area = key.hasPrefix("area:") ? book.group(.areas, id: String(key.dropFirst(5))) : nil
                let option = Choice(name, icon: area?.icon(.areas) ?? icon, color: area?.directoryTint ?? .muted,
                                    checked: key == (filter ?? "")) {
                    filter = key.nonempty
                    closeBoard()
                }
                if let kind = Directory.allCases.first(where: { key.hasPrefix($0.key + ":") }),
                    let item = book.group(kind, id: String(key.dropFirst(kind.key.count + 1))) {
                    option.cxID("filter." + key).folderSwipe(kind, item, active: active, panel: true)
                } else { option }
            }
        }
    }
    private func ownerBoard(_ draft: TaskDraft) -> some View {
        TaskOwnerBoard(item: Binding(get: { app.taskDraft?.item ?? draft.item }, set: { item in
            guard var current = app.taskDraft, current.id == draft.id else { return }
            current.item = item
            if kind == .projects || kind == .areas { current.beforeID = nil }
            app.taskDraft = current
        }), active: active, closeBoard: closeBoard)
    }
    private var repeatBoard: some View {
        Floating("重复", icon: "repeat19", dismiss: closeBoard) {
            Choice("不重复", checked: app.taskDraft?.item.repeatRule == nil) {
                app.taskDraft?.item.repeatRule = nil
                closeBoard()
            }
            ForEach(["daily", "weekdays", "weekly", "monthly", "yearly"], id: \.self) { key in
                Choice(Workspace.recurrenceNames[key] ?? key, checked: app.taskDraft?.item.repeatRule == key) {
                    app.taskDraft?.item.repeatRule = key
                    closeBoard()
                }
            }
        }
    }
    private func checkboard(_ key: String) -> some View {
        Floating("检查清单", icon: "list13", dismiss: closeBoard) {
            if let draft = app.taskDraft, draft.checks.contains(where: { $0.id == key }) {
                Choice("在下方插入", icon: "plus") {
                    let id = app.taskDraft?.newCheck(after: key)
                    closeBoard()
                    if let id { focus = .check(id) }
                }
                Choice("移除这一项", icon: "trash13", color: .danger) {
                    app.taskDraft?.checks.removeAll { $0.id == key }
                    closeBoard()
                }
            }
        }
    }
    private var searchBoard: some View {
        Floating("在文本中查找", icon: "find19", dismiss: closeBoard) {
            SearchBox(placeholder: "搜索标题、备注或清单", text: $searchTerm, id: "task.find")
            let query = searchTerm.trimmed
            let lines = taskText.components(separatedBy: "\n").filter {
                query.isEmpty || $0.localizedCaseInsensitiveContains(query)
            }
            if lines.isEmpty { NoRows(title: "没有匹配的内容", icon: "find19") }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(highlighted(line, query: query)).cx(14).textSelection(.enabled).flexStart()
                    .padding(.vertical, 10).thinLine()
            }
        }
    }
    private func highlighted(_ line: String, query: String) -> AttributedString {
        var result = AttributedString(line)
        guard !query.isEmpty else { return result }
        var start = result.startIndex
        while start < result.endIndex,
              let range = result[start..<result.endIndex].range(of: query, options: .caseInsensitive, locale: .current) {
            guard range.upperBound > start else { break }
            result[range].backgroundColor = Color.surfaceTint
            result[range].foregroundColor = Color.action
            start = range.upperBound
        }
        return result
    }
    private func moreLine(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 11) {
            Mark(icon, 18)
            Text(title).cx(15).foregroundStyle(Color.deep)
            Spacer()
        }
        .padding(.horizontal, 12).frame(minHeight: 46).contentShape(Rectangle())
    }
    private var extraBoard: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.surfaceMask.ignoresSafeArea().contentShape(Rectangle()).onTapGesture {
                closeBoard()
            }
            VStack(spacing: 0) {
                Button {
                    showDetail.toggle()
                    closeBoard()
                } label: {
                    moreLine(showDetail ? "收起详情" : "完整详情", "info18")
                }.cxID("task.detail")
                Button {
                    guard let row = app.taskDraft else { return }
                    if app.perform(
                        "已复制待办",
                        { w in
                            let item = row.item.copyAsNew()
                            let checks = row.checks.map { $0.copyAsNew(parent: item.id) }
                            try w.save(
                                .init(item: item, checks: checks, existing: false), scope: scope, on: app.day,
                                now: app.now)
                        })
                    {
                        closeBoard()
                    }
                } label: {
                    moreLine("复制", "copy18")
                }.padding(.top, 4).cxID("task.duplicate")
                Button { panel = .convert } label: {
                    moreLine("转换为项目", "convert19")
                }.padding(.bottom, 4).thinLine().cxID("task.convert")
                Button {
                    panel = .search
                } label: {
                    moreLine("在文本中查找", "find19")
                }.padding(.top, 4)
                ShareLink(item: taskText) { moreLine("共享", "share19") }
            }.padding(8).frame(minWidth: 208, maxWidth: 248).plate(CXRadius.sheet)
                .padding(.trailing, 18).padding(.bottom, bottom + 62)
        }
    }
    private func conversionBoard(_ draft: TaskDraft) -> some View {
        let rows = draft.checks.filter { $0.title.nonempty != nil }
        return Floating("转换为项目", icon: "convert19", sub: "影响 \(rows.count + 1) 项", dismiss: closeBoard) {
            Text(draft.item.title).cx(16, .semibold).flexStart()
            Text("原待办将替换为同名项目，保留备注、截止日期与所属区域。原项目分组、排期、提醒、重复规则和标签不会转入新项目。")
                .cx(13).foregroundStyle(Color.muted).padding(.vertical, 8)
            Text("检查清单将成为 \(rows.count) 条独立待办").cx(14, .medium)
            ForEach(rows) { row in
                Text((row.done ? "已完成 · " : "未完成 · ") + row.title).cx(14).flexStart().padding(.vertical, 6)
            }
        } footer: {
            HStack {
                PanelButton("返回", primary: false) { panel = .more }
                PanelButton("确认转换") {
                    guard app.taskDraft == draft else { return }
                    var project: String?
                    let ok = app.perform("已转换为项目") { w in
                        try w.save(draft, scope: scope, on: app.day, now: app.now)
                        project = try w.convertToProject(draft.id)
                        w.local.workInProgress?["edit:" + draft.id] = nil
                    }
                    if ok, let project {
                        app.taskDraft = nil
                        app.composing = false
                        closeBoard()
                        app.openList(.directory(.projects, project))
                    }
                }.disabled(draft.item.title.nonempty == nil).cxID("task.convert.confirm")
            }
        }
    }
    private var bulkBoard: some View {
        Floating("已选 \(app.selection.count) 项", icon: "multi18", dismiss: closeBoard) {
            Choice("添加标签", icon: "tag13") { panel = .bulkTags }.cxID("batch.tags")
            Choice("复制", icon: "copy18") {
                if app.perform("已复制待办", { $0.duplicate(app.selection, orderedIDs: selectedRows.map(\.id)) }) { finishBatch() }
            }
            let rows = selectedRows
            let done = rows.allSatisfy(\.done)
            Choice(done ? "全部恢复" : "标记完成", icon: "CircleCheck") {
                if app.perform(
                    done ? "已恢复" : "已移入日志",
                    { w in for r in rows.reversed() where r.done == done { w.toggle(r.id, now: app.now) } })
                {
                    finishBatch()
                }
            }
            ShareLink(item: rows.map(\.title).joined(separator: "\n")) { moreLine("共享", "share19") }
        }
    }
}

/// Shared by the regular task card, a proposed assistant task and its saved receipt.
struct TaskOwnerBoard: View {
    @Environment(AppStore.self) private var app
    @Binding var item: TodoItem
    var active = false
    var closeBoard: () -> Void
    private var book: Workspace { app.workspace }

    var body: some View {
        let isInbox = item.projectId == nil && item.areaId == nil
            && item.startDate == nil && item.someday != true
        return Floating("归属", icon: "move18", dismiss: closeBoard) {
            Choice("收件箱", icon: "box", hint: "移除排期与提醒", checked: isInbox) {
                moveDraftToInbox()
                closeBoard()
            }.cxID("owner.inbox")
            Choice("无归属", hint: "保留排期与提醒", checked: item.projectId == nil && item.areaId == nil && !isInbox) {
                chooseOwner(nil, nil)
                closeBoard()
            }.cxID("owner.unassigned")
            if let id = item.projectId, let project = book.group(.projects, id: id) {
                FieldCaption(project.name + " · 分组")
                ForEach(project.groupIDs, id: \.self) { section in
                    Choice(section == "none" ? "未分组" : project.groupTitle(section),
                           checked: project.section(for: item) == section) {
                        chooseOwner(project.id, nil, section: section)
                        closeBoard()
                    }
                }
            }
            FieldCaption("项目")
            ForEach(book.groups(.projects)) { project in
                Choice(project.name, icon: "project13", checked: item.projectId == project.id) {
                    if item.projectId != project.id { chooseOwner(project.id, nil) }
                    if project.groupIDs.count == 1 { closeBoard() }
                }.cxID("owner.project." + project.id).folderSwipe(.projects, project, active: active, panel: true)
            }
            FieldCaption("区域")
            ForEach(book.groups(.areas)) { area in
                Choice(area.name, icon: area.icon(.areas), color: area.directoryTint, checked: item.areaId == area.id) {
                    chooseOwner(nil, area.id)
                    closeBoard()
                }.folderSwipe(.areas, area, active: active, panel: true)
            }
        }
    }
    private func moveDraftToInbox() {
        var row = item
        BatchDestination.Target(name: "收件箱", clearSchedule: true).apply(to: &row)
        item = row
    }
    private func chooseOwner(_ project: String?, _ area: String?, section: String = "none") {
        var row = item
        row.projectId = project
        row.areaId = area
        let group = project.flatMap { book.group(.projects, id: $0) }
        row.headingId = group?.headings?.first { $0.id == section }?.id
        row.goalStageId = group?.goal?.stages.first {
            $0.archived != true && ($0.id == section || $0.headingId == section)
        }?.id
        item = row
    }
}

private struct BatchMoveBoard: View {
    @Environment(AppStore.self) private var app
    let orderedIDs: [String]
    let dismiss: () -> Void
    let finish: () -> Void
    @State private var projectID: String?
    @State private var move: BatchMove?
    @State private var invalid = false

    private func choose(_ destination: BatchDestination) {
        projectID = nil
        move = BatchMove(destination, in: app.workspace, orderedIDs: orderedIDs)
        invalid = move == nil
    }
    var body: some View {
        let book = app.workspace
        let validSelection = !orderedIDs.isEmpty && Set(orderedIDs) == app.selection
        let changes = move?.changedIDs(in: book, orderedIDs: orderedIDs)
        let count = changes?.count ?? 0
        Floating("移动 \(app.selection.count) 项", icon: "move18", dismiss: dismiss) {
            if let projectID {
                Choice("重新选择归属", icon: "left") { self.projectID = nil }
                if let project = book.group(.projects, id: projectID), project.status != "canceled" {
                    let title = BatchDestination.directoryName(project, kind: .projects, in: book)
                    FieldCaption(title + " · 请选择分组")
                    ForEach(project.groupIDs, id: \.self) { key in
                        if let name = BatchDestination.sectionName(key, in: project) {
                            Choice(name) { choose(.project(project.id, section: key)) }
                                .accessibilityLabel(title + " · " + name).cxID("batch.section." + key)
                        } else {
                            Text("分组标识有冲突，无法安全移动到此分组或未分组。").cx(14).foregroundStyle(Color.danger)
                        }
                    }
                } else {
                    Text("项目已取消或不存在，请重新选择。").cx(14)
                }
            } else {
                if let move {
                    if changes == nil || !validSelection {
                        Text("待办或目标已变化，请重新选择。").cx(14).foregroundStyle(Color.danger)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(move.target.name).cx(15, .semibold).foregroundStyle(Color.ink)
                                .flexStart().cxID("batch.target")
                            Text(count == 0 ? "归属未改变" : "将移动 \(count) 项，\(orderedIDs.count - count) 项不变")
                                .cx(13, .semibold).monospacedDigit().foregroundStyle(Color.muted).cxID("batch.impact")
                            Text(move.target.clearSchedule ? "移除排期与提醒，保留截止日期" : "保留排期、提醒与截止日期")
                                .cx(13).foregroundStyle(Color.muted)
                            ForEach(move.preview(in: book, changes: changes ?? [])) { line in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(line.title).cx(14, .medium).flexStart()
                                    Text(line.detail).cx(12).foregroundStyle(Color.muted).flexStart()
                                }.padding(.vertical, 5).thinLine()
                            }
                        }.padding(.vertical, 8).flexStart()
                    }
                    Choice("重新选择归属", icon: "left") { self.move = nil }.cxID("batch.reset")
                } else {
                    if invalid { Text("待办或目标已变化，请重新选择。").cx(14).foregroundStyle(Color.danger) }
                    FieldCaption("请选择目标归属")
                    Choice("收件箱", icon: "box", hint: "移除排期与提醒") { choose(.inbox) }.cxID("batch.inbox")
                    Choice("无归属", hint: "保留排期与提醒") { choose(.unassigned) }.cxID("batch.unassigned")
                    FieldCaption("项目")
                    ForEach(book.groups(.projects).filter { $0.status != "canceled" }) { project in
                        let name = BatchDestination.directoryName(project, kind: .projects, in: book)
                        Choice(name, icon: "project13") { projectID = project.id }
                            .accessibilityLabel("项目 · " + name)
                            .cxID("batch.project." + project.id)
                    }
                    FieldCaption("区域")
                    ForEach(book.groups(.areas)) { area in
                        let name = BatchDestination.directoryName(area, kind: .areas, in: book)
                        Choice(name, icon: area.icon(.areas), color: area.directoryTint) { choose(.area(area.id)) }
                            .accessibilityLabel("区域 · " + name).cxID("batch.area." + area.id)
                    }
                }
            }
        } footer: {
            PanelButton("移动") {
                guard let move, validSelection, count > 0, Set(orderedIDs) == app.selection else { return }
                if app.perform("已移动待办", { try move.commit(to: &$0, orderedIDs: orderedIDs) }) { finish() }
            }.disabled(!validSelection || count == 0).cxID("batch.commit")
        }
    }
}

struct TagBoard: View {
    @Environment(AppStore.self) var app
    @State private var chosen: Set<String>
    @State private var managing = false
    @State private var create: GroupItem?
    let batch: Bool
    var dismiss: () -> Void
    var commit: (Set<String>) -> Void
    init(initial: Set<String>, batch: Bool, dismiss: @escaping () -> Void, commit: @escaping (Set<String>) -> Void)
    {
        _chosen = State(initialValue: initial)
        self.batch = batch
        self.dismiss = dismiss
        self.commit = commit
    }
    private func close() { if create != nil { create = nil } else if batch { dismiss() } else { commit(chosen) } }
    var body: some View {
        Floating(
            create != nil ? "编辑标签" : managing ? "管理标签" : "标签", icon: "tag13",
            sub: create == nil ? "已选 \(chosen.count) 项" : nil, dismiss: close
        ) {
            if let tag = create {
                TagFields(item: Binding(get: { create ?? tag }, set: { create = $0 }))
            } else {
                let rows = app.workspace.groups(.tags)
                if rows.isEmpty { NoRows(title: "还没有标签") }
                ForEach(rows) { tag in
                    let on = chosen.contains(tag.id)
                    Button {
                        if managing { create = tag } else { chosen.toggleValue(tag.id) }
                    } label: {
                        HStack(spacing: 14) {
                            FolderIcon(kind: .tags, item: tag)
                            Text(app.workspace.directoryLabel(.tags, tag)).cx(15, on ? .semibold : .regular).foregroundStyle(
                                on ? Color.sky : Color.ink)
                            Spacer()
                            if managing {
                                Mark("edit18", 15, .action)
                                    .frame(width: 28, height: 28)
                                    .background(Color.surfaceSoft, in: Circle())
                            } else if on {
                                Mark("check", 15, .white).frame(width: 19, height: 19).background(
                                    Color.sky, in: Circle())
                            } else {
                                Circle().strokeBorder(Color.faint.opacity(0.55), lineWidth: 1.1).frame(
                                    width: 19, height: 19)
                            }
                        }.padding(.horizontal, 12)
                        .frame(minHeight: 46).contentShape(Rectangle())
                        .background(
                            on ? Color.surfaceTint : Color.clear,
                            in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous))
                    }.accessibilityAddTraits(on ? .isSelected : []).cxID("tag." + tag.id)
                        .folderSwipe(.tags, tag, active: true, panel: true)
                }
            }
        } footer: {
            HStack(spacing: 9) {
                if let tag = create {
                    PanelButton("取消", primary: false) { create = nil }
                    PanelButton("保存") {
                        let isNew = app.workspace.group(.tags, id: tag.id) == nil
                        if app.update({ w in
                            try w.saveGroup(.tags, tag)
                            return true
                        }) == true {
                            if isNew { chosen.insert(tag.id) }
                            create = nil
                            managing = false
                        }
                    }
                } else if batch {
                    PanelButton("取消", primary: false) { dismiss() }
                    PanelButton("应用标签") { commit(chosen) }.disabled(chosen.isEmpty)
                } else {
                    PanelButton(managing ? "选取标签" : "管理标签", primary: false) { managing.toggle() }
                    PanelButton("新建标签", primary: false) { create = GroupItem.blank(.tags) }.cxID("tag.new")
                }
            }
        }
        .onChange(of: app.workspace.groups(.tags).map(\.id)) { _, ids in
            chosen.formIntersection(ids)
        }
    }
}
struct TagFields: View {
    @Environment(AppStore.self) var app
    @Binding var item: GroupItem
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            EntryText("标签名称", $item.name, key: "group.name")
            EntryText("备注", $item.notes.plain, "填写备注", lines: true)
            FieldCaption("颜色")
            DirectoryColorGrid(current: item.color) { item.color = $0.lightHex }
            ColorPicker(
                "自定义颜色",
                selection: Binding(
                    get: { Color(tag: item.color) },
                    set: { color in
                        var r: CGFloat = 0
                        var g: CGFloat = 0
                        var b: CGFloat = 0
                        var a: CGFloat = 0
                        if UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) {
                            item.color = String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
                        }
                    }), supportsOpacity: false
            ).cx(14)
        }
    }
}

struct DirectoryColorGrid: View {
    let current: String?
    var choose: (LayoTagSwatch) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44), spacing: 4), count: 4), spacing: 8) {
            ForEach(LayoTagSwatch.all) { item in
                let selected = item.id == LayoTagSwatch.match(current)?.id
                Button { choose(item) } label: {
                    VStack(spacing: 5) {
                        Circle().fill(Color(tag: item.lightHex)).frame(width: 28, height: 28)
                            .overlay {
                                if selected {
                                    Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Color.adaptive(item.lightCheckFg, dark: item.darkCheckFg))
                                }
                            }
                        Text(item.zhName).cx(11, selected ? .semibold : .regular)
                            .foregroundStyle(selected ? Color.ink : Color.muted)
                    }.frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
                }.accessibilityLabel(item.zhName).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

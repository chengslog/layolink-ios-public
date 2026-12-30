import SwiftUI
import UIKit

extension TaskPage {
    @ViewBuilder func folderBoard(_ state: TaskPanel) -> some View {
        if let folder, let kind {
            switch state {
            case .project:
                GroupEditor(kind: kind, original: folder, dismiss: closeBoard)
            case .stage(let key): stagePanel(folder, key)
            case .heading(let key):
                Floating(key == nil ? "添加分组" : "重命名分组", icon: "list22", dismiss: closeBoard) {
                    EntryText("分组名称", $draftHeading, key: "heading.name")
                } footer: {
                    HStack {
                        PanelButton("取消", primary: false, action: closeBoard)
                        PanelButton("保存") {
                            if app.perform(
                                "分组已更新", { w in _ = try w.heading(folder.id, id: key, name: draftHeading) })
                            {
                                closeBoard()
                            }
                        }.disabled(draftHeading.nonempty == nil)
                    }
                }
            case .scheduleAll(let key):
                Floating("安排待办", icon: "date", dismiss: closeBoard) {
                    VStack(spacing: 4) {
                        DatePicker("计划日期", selection: $newTiming, displayedComponents: .date)
                            .cx(14).frame(minHeight: 46).thinLine()
                        Toggle("包括已有安排的待办", isOn: $replaceDate).cx(14).tint(.sky).frame(minHeight: 44)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
                            .stroke(Color.hair, lineWidth: 0.7)
                    }
                } footer: {
                    PanelButton("应用到分组") {
                        if app.perform(
                            "已调整分组排期",
                            { w in
                                let n = try w.scheduleSection(
                                    folder.id, section: key, date: DayBoundary(newTiming).start,
                                    replace: replaceDate)
                                if n == 0 { throw ChaoXiError.invalid("没有需要安排的待办。") }
                            })
                        {
                            closeBoard()
                        }
                    }
                }
            case .result(let key):
                Floating(folder.groupTitle(key), icon: "plan18", dismiss: closeBoard) {
                    EntryText("完成条件", $stageCondition, lines: true)
                    EntryText("阶段结果", $stageResult, lines: true)
                } footer: {
                    PanelButton("保存") {
                        if app.perform(
                            "阶段结果已更新",
                            { w in
                                var group = folder
                                if let i = folder.goal?.stages.firstIndex(where: {
                                    $0.id == key || $0.headingId == key
                                }) {
                                    group.goal?.stages[i].condition = stageCondition
                                    group.goal?.stages[i].result = stageResult.nonempty
                                } else {
                                    var goal = folder.goal ?? .init(title: folder.name, stages: [])
                                    goal.stages.append(
                                        .init(
                                            id: UUID().uuidString, headingId: key, name: folder.groupTitle(key),
                                            condition: stageCondition, result: stageResult.nonempty))
                                    group.goal = goal
                                }
                                try w.saveGroup(.projects, group)
                            })
                        {
                            closeBoard()
                        }
                    }
                }
            case .removeHeading(let key):
                Floating("删除分组", icon: "trash13", dismiss: closeBoard) {
                    Text("删除「" + folder.groupTitle(key) + "」后，原有待办会移到未分组。").cx(15).lineSpacing(4).padding(8)
                } footer: {
                    HStack {
                        PanelButton("取消", primary: false, action: closeBoard)
                        PanelButton("删除", danger: true) {
                            if app.perform("分组已删除", { try $0.deleteHeading(folder.id, id: key) }) { closeBoard() }
                        }
                    }
                }
            default: EmptyView()
            }
        }
    }
    private func stagePanel(_ folder: GroupItem, _ key: String) -> some View {
        let bucket = buckets.first { $0.id == key }
        let doneCount = bucket?.doneCount ?? 0
        let showingDone = bucket.map(showsCompleted(for:)) ?? false
        return Floating(folder.groupTitle(key), icon: "list22", width: 358, dismiss: closeBoard) {
            if doneCount > 0 {
                Choice(showingDone ? "隐藏已完成（\(doneCount)）" : "显示已完成（\(doneCount)）", icon: "CircleCheck") {
                    toggleSectionCompleted(key)
                    closeBoard()
                }.thinLine().cxID("stage.toggleCompleted")
            }
            Choice("添加到今天", icon: "star13", color: .solar) {
                if app.perform(
                    "已安排到今天",
                    { w in
                        let n = try w.scheduleSection(folder.id, section: key, date: app.day.start, replace: false)
                        if n == 0 { throw ChaoXiError.invalid("当前分组没有未排期待办。") }
                    })
                {
                    closeBoard()
                }
            }.thinLine().cxID("stage.today")
            if key != "none" {
                Choice("重命名分组", icon: "pencil22") {
                    draftHeading = folder.groupTitle(key)
                    panel = .heading(key)
                }.thinLine()
            }
            Choice("调整分组排期", icon: "date") {
                newTiming = app.now
                replaceDate = false
                panel = .scheduleAll(key)
            }.thinLine()
            if key != "none" {
                if let previous = stage(for: key) {
                    Choice("完成条件与结果", icon: "plan18") {
                        stageCondition = previous.condition
                        stageResult = previous.result ?? ""
                        panel = .result(key)
                    }.thinLine()
                }
                Choice("删除分组", icon: "trash13", color: .danger) { panel = .removeHeading(key) }
            }
        }
    }
}

struct GroupEditor: View {
    @Environment(AppStore.self) var app
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    var kind: Directory
    var original: GroupItem?
    var dismiss: () -> Void
    @State private var item: GroupItem
    @State private var initial: GroupItem?
    @State private var discarding = false
    @State private var deleting = false
    @State private var choosingDeadline = false
    @State private var choosingArea = false
    @State private var choosingStatus = false
    init(
        kind: Directory, original: GroupItem?, dismiss: @escaping () -> Void,
        deadline: Bool = false
    ) {
        _choosingDeadline = State(initialValue: deadline)
        self.kind = kind
        self.original = original
        self.dismiss = dismiss
        _item = State(initialValue: original ?? .blank(kind))
    }
    private var title: String { original == nil ? "新建" + kind.rawValue : kind.rawValue + "管理" }
    private var key: String { "group:" + kind.key + ":" + (original?.id ?? "new") }
    private var icon: String { kind == .projects ? "project13" : kind == .areas ? "area13" : "tag13" }
    var body: some View {
        Floating(deleting ? "删除" + kind.rawValue : title, icon: icon, width: 358, dismiss: outside) {
            if deleting {
                Text("删除「" + app.workspace.directoryLabel(kind, item) + "」？" + kind.removalImpact).cx(15).lineSpacing(4).padding(8)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    if kind == .tags {
                        TagFields(item: $item)
                    } else {
                        EntryText(kind.rawValue + "名称", $item.name, key: "group.name")
                        EntryText("备注", $item.notes.plain, "填写备注", lines: true)
                        if kind == .projects { projectFields }
                        if kind == .areas {
                            FieldCaption("颜色")
                            DirectoryColorGrid(current: item.color) { item.color = $0.lightHex }
                        }
                        if varGoal != nil {
                            TextField(
                                inputHint: "项目目标",
                                text: Binding(get: { item.goal?.title ?? "" }, set: { item.goal?.title = $0 })
                            ).fieldStyle()
                        }
                    }
                    if original != nil { management }
                }.padding(.horizontal, 4).padding(.top, 6)
            }
        } footer: {
            HStack(spacing: 10) {
                PanelButton("取消", primary: false) {
                    if deleting {
                        deleting = false
                    } else if initial != nil && item != initial {
                        discarding = true
                    } else { dismiss() }
                }.cxID("group.cancel")
                PanelButton(deleting ? "删除" : "保存", danger: deleting) {
                    if deleting {
                        remove()
                    } else {
                        _ = save()
                        if app.message == nil { dismiss() }
                    }
                }.disabled(!deleting && item.name.nonempty == nil).cxID("group.save")
            }
        }
        .scaleEffect(choosingDeadline && !reduced ? 0.97 : 1)
        .animation(reduced ? nil : .easeOut(duration: 0.18), value: choosingDeadline)
        .allowsHitTesting(!choosingDeadline)
        .accessibilityHidden(choosingDeadline)
        .overlay {
            if choosingDeadline {
                Floating("截止日期", icon: "flag13", dismiss: { choosingDeadline = false }) {
                    DateGrid(selected: item.deadline, expanded: true, allowPast: true) { stamp in
                        item.deadline = stamp
                        choosingDeadline = false
                    }
                } footer: {
                    HStack {
                        PanelButton("取消", primary: false) { choosingDeadline = false }.cxID("project.date.cancel")
                        PanelButton("今天") {
                            item.deadline = app.day.start
                            choosingDeadline = false
                        }.cxID("project.date.today")
                        if item.deadline != nil {
                            PanelButton("清除", danger: true) {
                                item.deadline = nil
                                choosingDeadline = false
                            }.cxID("project.date.clear")
                        }
                    }
                }
            }
        }
        .onAppear {
            guard initial == nil else { return }
            initial = item
            if let saved = app.unpack(GroupItem.self, key: key) { item = saved }
        }
        .discardDraftAlert($discarding) {
            app.discard(key)
            dismiss()
        }
        .onChange(of: phase) { _, p in if p == .background { keep() } }
        .onChange(of: app.closeRequest) { _, _ in if app.editor != nil { outside() } }
    }
    private var varGoal: GroupItem.Goal? { item.goal }
    @ViewBuilder private var projectFields: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 5) {
                FieldCaption("所属区域")
                Button {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    choosingArea = true
                } label: {
                    HStack {
                        Text(item.areaId.flatMap { app.workspace.group(.areas, id: $0)?.name } ?? "未分配")
                            .lineLimit(1).minimumScaleFactor(0.75)
                        Spacer(minLength: 2)
                        Mark("ChevronDown", 13, .muted)
                    }.fieldStyle()
                }
                .buttonStyle(.plain)
                .confirmationDialog("所属区域", isPresented: $choosingArea, titleVisibility: .visible) {
                    Button("未分配") { item.areaId = nil }
                    ForEach(app.workspace.groups(.areas)) { a in Button(a.name) { item.areaId = a.id } }
                }
            }
            VStack(spacing: 5) {
                FieldCaption("状态")
                Button {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    choosingStatus = true
                } label: {
                    HStack {
                        Text(item.statusName).lineLimit(1).minimumScaleFactor(0.75)
                        Spacer(minLength: 2)
                        Mark("ChevronDown", 13, .muted)
                    }.fieldStyle()
                }
                .buttonStyle(.plain)
                .confirmationDialog("项目状态", isPresented: $choosingStatus, titleVisibility: .visible) {
                    ForEach(GroupItem.statuses, id: \.self) { s in
                        Button(GroupItem.statusText(s)) { item.status = s }
                    }
                }
            }
        }
        Button {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            choosingDeadline = true
        } label: {
            HStack {
                Mark("flag13", 17, .muted)
                Text("截止日期")
                Spacer(minLength: 4)
                Text(item.deadline.map { DayBoundary.display($0, full: true) } ?? "未设置")
                    .monospacedDigit().foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.75)
                Mark("ChevronDown", 13, .muted)
            }.fieldStyle().contentShape(Rectangle())
        }.cxID("project.deadline")
    }
    @ViewBuilder private var management: some View {
        VStack(spacing: 0) {
            Choice("删除" + kind.rawValue, icon: "trash13", color: .danger) { deleting = true }
                .padding(.horizontal, 4)
                .background(Color.surfaceDanger.opacity(0.65), in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous))
                .cxID("group.delete")
        }.padding(.top, 10).thinLine(true)
    }
    private func keep() {
        if app.prefs.keepInput && item != original && item.name.nonempty != nil { app.stash(item, key: key) }
    }
    private func outside() {
        if choosingDeadline { choosingDeadline = false; return }
        if deleting {
            deleting = false
            return
        }
        keep()
        dismiss()
    }
    private func save() -> Bool {
        app.perform(original == nil ? "已创建" + kind.rawValue : "已更新" + kind.rawValue) { w in
            var current = item
            if let base = original, let updated = w.group(kind, id: base.id) {
                if kind == .tags { current.parentId = updated.parentId }
                current.headings = updated.headings
                current.groupOrder = updated.groupOrder
                current.collapsedGroups = updated.collapsedGroups
                if current.goal != nil { current.goal?.stages = updated.goal?.stages ?? [] }
                if item == base { current = updated }
            }
            if current != original { try w.saveGroup(kind, current) }
            w.local.workInProgress?[key] = nil
        }
    }
    private func remove() {
        if app.perform(
            kind.rawValue + "已删除",
            { w in
                try w.removeGroup(kind, id: item.id)
                w.local.workInProgress?[key] = nil
            })
        {
            app.taskDraft?.unlink(kind, id: item.id)
            dismiss()
            app.repairRoutes()
        }
    }
}

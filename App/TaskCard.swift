import SwiftUI
import UIKit
import UniformTypeIdentifiers

#if DEBUG && targetEnvironment(simulator)
// Only the isolated long-list test can record this sequence. No field text,
// model keys, coordinates or other user values can enter the event file.
@MainActor private enum TaskEditorProbe {
    enum Event: String { case focus, blur, change, inside, outside, submit, saved, rejected, fade, recovery, finish }
    private static let enabled = ["-ChaoXiScreens", "-TestStorage", "-TaskRows52", "-TaskEditor52"]
        .allSatisfy { ProcessInfo.processInfo.arguments.contains($0) }
    private static var events = [Event]()
    static func mark(_ event: Event) {
        guard enabled, events.count < 40, events.last != event else { return }
        events.append(event)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("task-editor-52.txt")
        try? events.map(\.rawValue).joined(separator: " ").write(to: file, atomically: true, encoding: .ascii)
    }
}
#endif

extension TaskPage {
    var taskText: String {
        guard let draft = app.taskDraft else { return "" }
        var lines =
            [draft.item.title, draft.item.notes ?? ""] + draft.checks.map { ($0.done ? "☑ " : "☐ ") + $0.title }
        if let date = draft.item.startDate {
            lines.append("计划 " + DayBoundary.display(date, clock: true, full: true))
        }
        if let date = draft.item.deadline {
            lines.append("截止 " + DayBoundary.display(date, clock: true, full: true))
        }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }
    func currentBinding(_ current: TaskDraft) -> Binding<TaskDraft> {
        Binding(
            get: { app.taskDraft ?? current },
            set: { next in
                guard app.taskDraft?.id == next.id else { return }
                app.taskDraft = next
            })
    }
    func editingSurface(_ draft: TaskDraft, anchors: TaskCardAnchors.Value) -> some View {
        GeometryReader { g in
            let frames = anchors.mapValues { g[$0] }
            let shift = (frames[.resting]?.minY ?? 0) - (frames[.shifted]?.minY ?? 0)
            let row = frames[.row]?.offsetBy(dx: 0, dy: shift)
            let section = frames[.section]?.offsetBy(dx: 0, dy: shift)
            let target = frames[.entry].map { TaskCardLayout(entry: $0) } ?? TaskCardLayout(
                height: g.size.height, bottom: bottom, footer: draft.existing && focus == nil,
                headerEnd: frames[.header]?.maxY ?? 0, contextEnd: frames[.context]?.maxY ?? 0,
                group: section, row: row?.minY ?? 0,
                content: bodyHeight + TaskCardLayout.actions)
            let pending = row.flatMap { bounds -> TaskExpansion? in
                guard draft.existing, measuredID == draft.id else { return nil }
                let start = section.map { $0.maxY + TaskCardLayout.groupGap } ?? frames[.resting]?.minY
                return TaskExpansion(id: draft.id, row: bounds, layout: target,
                                     firstInSection: abs(bounds.minY - (start ?? 0)) < 1)
            }
            let slot = expansion?.id == draft.id ? expansion : nil
            let layout = slot?.layout ?? target
            let folded = draft.existing && (slot == nil || closingCard) && (row != nil || slot != nil)
            let origin = slot?.row ?? row
            let radius = layout.scrollTools ? CGFloat(12) : CXRadius.card
            ZStack(alignment: .top) {
                Color.clear.contentShape(Rectangle()).onTapGesture { closeTaskCard(tapOutside: true) }
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    if !draft.existing && !layout.scrollTools { editHeader() }
                    cardScroll(draft, layout: layout).frame(height: layout.scrollHeight)
                    if layout.pinnedActions > 0 { taskActions(draft) }
                }
                .frame(height: folded ? origin?.height : layout.pinnedHeight + layout.viewport, alignment: .top)
                .background {
                    Color.clear.contentShape(Rectangle()).onTapGesture {
                        #if DEBUG && targetEnvironment(simulator)
                            TaskEditorProbe.mark(.inside)
                        #endif
                        focus = nil
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .taskSurface(radius)
                .accessibilityAction(named: Text("保存并收起")) { closeTaskCard() }
                .accessibilityAction(.escape) { closeTaskCard() }
                .pageMargins()
                .scaleEffect(x: closingCard && !draft.existing ? 0.94 : 1, y: 1, anchor: .top)
                .opacity(folded ? 0 : 1)
                .offset(y: folded ? (origin?.minY ?? layout.top) : layout.top)
                if draft.existing && focus == nil && !layout.scrollTools {
                    operations(bulk: false).frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .alert("放弃本次修改？", isPresented: $confirmTaskDiscard) {
                Button("继续编辑", role: .cancel) {}
                Button("放弃修改", role: .destructive) { closeTaskCard(cancel: true) }
            } message: {
                Text("已填写的内容和安排将一并丢弃。")
            }
            .onChange(of: pending, initial: true) { _, next in
                guard let next, !closingCard, app.taskDraft?.id == next.id else { return }
                withAnimation(reduceCardMotion ? nil : LayoMotion.containerLayout) {
                    expansion = next
                }
            }
            .onChange(of: layout.clipsSection(frames[.section]), initial: true) { _, clipped in
                if !closingCard && clippedSection != clipped { clippedSection = clipped }
            }
        }
    }

    private func cardScroll(_ draft: TaskDraft, layout: TaskCardLayout) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    if !draft.existing && layout.scrollTools { editHeader() }
                    TaskCard(
                        draft: currentBinding(draft), focus: $focus, extra: showDetail,
                        show: { panel = $0 }, save: { closeTaskCard() }
                    ).background {
                        GeometryReader { size in
                            Color.clear.onChange(of: size.size.height, initial: true) { _, value in
                                guard !closingCard, app.taskDraft?.id == draft.id else { return }
                                if abs(value - bodyHeight) > 1 {
                                    if measuredID == draft.id && !reduceCardMotion {
                                        withAnimation(LayoMotion.containerLayout) { bodyHeight = value }
                                    } else {
                                        bodyHeight = value
                                    }
                                }
                                measuredID = draft.id
                            }
                        }
                    }.id(draft.id)
                    if layout.pinnedActions == 0 { taskActions(draft) }
                    if layout.scrollTools && draft.existing && focus == nil { operations(bulk: false, inline: true) }
                }
            }.targetFrame("card.viewport").scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: layout.scrollTools) { _, compact in
                    guard compact else { return }
                    switch focus {
                    case .title: proxy.scrollTo(TaskField.title, anchor: .center)
                    case .notes: proxy.scrollTo(TaskField.notes, anchor: .top)
                    case .check(let id): proxy.scrollTo(id, anchor: .center)
                    case nil: break
                    }
                }
                .onChange(of: focus) { _, next in
                    #if DEBUG && targetEnvironment(simulator)
                        TaskEditorProbe.mark(next == nil ? .blur : .focus)
                    #endif
                    if case .check(let id) = next {
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(120))
                            guard focus == .check(id) else { return }
                            withAnimation(reduceCardMotion ? nil : .easeOut(duration: 0.18)) { proxy.scrollTo(id, anchor: .center) }
                        }
                    }
                }
        }
    }

    private func editHeader() -> some View {
        let canSubmit = app.taskDraft?.item.title.nonempty != nil
        return ZStack(alignment: .leading) {
            Text("新建待办")
                .cx(14, .semibold).foregroundStyle(Color.muted).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity)
            Button("取消") {
                if app.taskDraftChanged { confirmTaskDiscard = true } else { closeTaskCard(cancel: true) }
            }.cx(14, .medium).foregroundStyle(Color.inkSecondary)
                .hitArea().cxID("task.cancel")
            Button { closeTaskCard() } label: {
                Text("完成").cx(14, .semibold, capped: true)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 56, minHeight: 34)
            }
            .buttonStyle(CapsuleActionStyle())
            .chromeIdentity("fabOrb")
            .disabled(!canSubmit)
            .frame(maxWidth: .infinity, alignment: .trailing).cxID("task.submit")
        }.padding(.horizontal, 10).frame(height: TaskCardLayout.toolbar)
    }

    private func taskActions(_ draft: TaskDraft) -> some View {
        TaskActionRow(draft: draft, show: { panel = $0 }) {
            guard let id = app.taskDraft?.newCheck() else { return }
            focus = .check(id)
        }
    }

    private func closeTaskCard(cancel: Bool = false, tapOutside: Bool = false) {
        #if DEBUG && targetEnvironment(simulator)
            TaskEditorProbe.mark(tapOutside ? .outside : .submit)
        #endif
        guard let draft = app.taskDraft, !closingCard, panel == nil else { return }
        let tonight = !cancel && !draft.item.done && draft.item.isEvening(app.day)
            && book.task(draft.id)?.isEvening(app.day) != true && draft.item.title.nonempty != nil
        // A successful save can immediately remove or reorder the row. Retain
        // the original section positions until the return animation finishes.
        let before: [TaskBucket]? = draft.existing && !cancel && !reduceCardMotion
            ? (embeddedHome ? app.todayPreview() : buckets) : nil
        guard cancel || app.commitTaskCard(in: scope, tapOutside: tapOutside) else {
            #if DEBUG && targetEnvironment(simulator)
                TaskEditorProbe.mark(.rejected)
            #endif
            return
        }
        #if DEBUG && targetEnvironment(simulator)
            TaskEditorProbe.mark(.saved)
        #endif
        closingGroups = before
        // Keep a folded destination visible for this visit without changing the stored preference.
        if !cancel, !draft.existing, folder != nil, book.task(draft.id) != nil { revealedTask = draft.id }
        focus = nil
        let returnID = UUID()
        let finish: @MainActor (Bool) -> Void = { recovered in
            guard cardReturnID == returnID, app.taskDraft?.id == draft.id else { return }
            cardReturnID = nil
            closingGroups = nil
            app.finishEditing(preserve: false)
            #if DEBUG && targetEnvironment(simulator)
                if recovered { TaskEditorProbe.mark(.recovery) }
                TaskEditorProbe.mark(.finish)
            #endif
            if tonight { revealTonight([draft.id]) }
        }
        if reduceCardMotion {
            cardReturnID = returnID
            finish(false)
        } else {
            withAnimation(LayoMotion.containerLayout, completionCriteria: .logicallyComplete) {
                cardReturnID = returnID
                #if DEBUG && targetEnvironment(simulator)
                    TaskEditorProbe.mark(.fade)
                #endif
            } completion: {
                finish(false)
            }
            // Keyboard dismissal can interrupt the row's return transaction.
            // Give the spring its full duration before settling a still-pending
            // close. Neither path can save twice or end a subsequent edit.
            Task { @MainActor in
                do { try await Task.sleep(for: .seconds(LayoMotion.containerDuration + 0.10)) }
                catch { return }
                finish(true)
            }
        }
    }
    func operations(bulk: Bool, inline: Bool = false) -> some View {
        let allowed = !bulk || !app.selection.isEmpty
        return HStack(spacing: 0) {
            if bulk {
                Button {
                    panel = .bulkTime
                } label: {
                    bubbleButton("date", "时间", enabled: allowed)
                }
                .cxID("selection.time")
            }
            Button {
                panel = bulk ? .bulkMove : .owner
            } label: {
                bubbleButton("arrow13", "移动", enabled: allowed)
            }.cxID("selection.move")
            Button {
                if bulk {
                    guard pick, app.selection.isSubset(of: selectableIDs) else { return }
                    deletionReview = TaskDeletionReview(book: book, selection: app.selection)
                    return
                }
                let ids = Set([app.taskDraft?.id].compactMap { $0 })
                if !ids.isEmpty
                    && app.perform(
                        "已移入最近删除",
                        { w in
                            w.removeTasks(ids, from: scope, now: app.now)
                            for id in ids { w.local.workInProgress?["edit:" + id] = nil }
                        })
                {
                    app.taskDraft = nil
                    app.composing = false
                    finishBatch()
                }
            } label: {
                if bulk {
                    bubbleButton("trash13", "删除", tint: .danger, enabled: allowed)
                } else {
                    Mark("trash13", 19, allowed ? .danger : .disabledInk).hitArea()
                }
            }.accessibilityLabel("删除").accessibilityFocused($deleteFocused).cxID("selection.delete")
            IconTap("more", "更多操作", size: 19, color: allowed ? .action : .disabledInk) { panel = bulk ? .bulkMore : .more }.cxID(
                "selection.more")
        }.disabled(!allowed)
            .padding(.horizontal, 9).padding(.vertical, 2).glassBar()
            .chromeIdentity(bulk ? "bottomChrome" : "editControls")
            .padding(.bottom, inline || bulk ? 4 : bottom + 4)
            .opacity(panel != nil && panel != .more && panel != .bulkMore ? 0 : 1)
            .frame(maxWidth: .infinity)
    }
    func bubbleButton(_ icon: String, _ text: String, tint: Color = .deep, enabled: Bool = true) -> some View {
        HStack(spacing: 5) {
            Mark(icon, 19, !enabled ? .disabledInk : tint == .danger ? .danger : .action)
            Text(text).cx(14, .medium).foregroundStyle(enabled ? tint : .disabledInk).lineLimit(1)
        }.padding(.horizontal, 10).frame(minHeight: 44).contentShape(Capsule())
    }
}

private extension View {
    func taskSurface(_ radius: CGFloat = CXRadius.card) -> some View {
        plate(radius, editing: true)
            .accessibilityElement(children: .contain).cxID("task.card")
    }
}

struct TaskActionRow: View {
    @Environment(AppStore.self) private var app
    let draft: TaskDraft
    let show: (TaskPanel) -> Void
    let addCheck: () -> Void
    private var row: TodoItem { draft.item }
    private var symbol: String {
        if row.someday == true { return "someday19" }
        if row.isEvening(app.day) { return "moon19" }
        if app.day.contains(row.startDate) { return "star13" }
        return "date"
    }

    var body: some View {
        let owner = app.workspace.taskGroup(row).nonempty
        let date = row.someday == true ? "某天" : app.day.label(row.startDate)
        HStack(spacing: 0) {
            Button { show(.time) } label: {
                HStack(spacing: 6) {
                    Mark(symbol, 18, symbol == "star13" ? .solar : .action)
                    Text(date).cx(14).foregroundStyle(Color.deep).lineLimit(1).minimumScaleFactor(0.8)
                }.frame(minWidth: 44, maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }.accessibilityLabel("计划日期").accessibilityValue(date).cxID("task.time")
            HStack(spacing: 0) {
                IconTap("move18", "归属", size: 19, color: owner == nil ? .fog : .sky) { show(.owner) }
                    .accessibilityValue(owner ?? "无归属").cxID("task.owner")
                IconTap("tag13", "标签", size: 19, color: row.tags?.isEmpty == false ? .sky : .fog) { show(.tags) }
                    .cxID("task.tags")
                IconTap("list13", "检查清单", size: 19, color: draft.checks.isEmpty ? .fog : .sky, addCheck)
                    .accessibilityHint("添加检查项或继续填写空行").cxID("task.checks")
                IconTap("flag13", "截止日期", size: 19, color: row.deadline == nil ? .fog : .danger) { show(.deadline) }
                    .cxID("task.deadline")
            }.fixedSize()
        }
        .padding(.leading, 16).padding(.trailing, 8)
        .frame(height: TaskCardLayout.actions)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.hair).frame(height: 0.5).padding(.horizontal, 16).allowsHitTesting(false)
        }
    }
}

struct TaskCard: View {
    @Environment(AppStore.self) var app
    @Binding var draft: TaskDraft
    var focus: FocusState<TaskField?>.Binding
    let extra: Bool
    var show: (TaskPanel) -> Void
    var save: () -> Void
    var assistantActions: AnyView? = nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var lift: ChecklistLift?
    @State private var lastDrop = Date.distantPast
    @State private var confirmReload = false
    private var row: TodoItem { draft.item }
    private var book: Workspace { app.workspace }
    var body: some View {
        let noteContent = TaskNoteContent.parse(row.notes)
        let noteTextBinding = Binding<String>(
            get: { TaskNoteContent.parse(draft.item.notes).text },
            set: { nextText in
                let parsed = TaskNoteContent.parse(draft.item.notes)
                guard nextText != parsed.text else { return }
                let combined = TaskNoteContent.compose(text: nextText, images: parsed.images)
                draft.item.notes = combined.isEmpty ? nil : combined
            }
        )
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                Button {
                    draft.item.status = row.done ? "todo" : "done"
                    if draft.existing && draft.item.title.nonempty != nil { save() }
                } label: {
                    TaskTick(done: row.done).padding(.top, 2)
                        .frame(width: TaskCardLayout.titleInset, height: TaskCardLayout.checkTarget, alignment: .top)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(row.done ? "恢复待办" : "标记完成").cxID("task.check")
                TextField(inputHint: "新建待办事项", text: $draft.item.title, axis: .vertical)
                    .cx(17, .semibold).lineSpacing(3).lineLimit(assistantActions == nil ? 5 : nil)
                    .fixedSize(horizontal:false,vertical:assistantActions != nil).padding(.top, 1)
                    .frame(minHeight: 44, alignment: .top).focused(focus, equals: .title)
                    .submitLabel(.done).onSubmit { if row.title.nonempty != nil { save() } }
                    .onChange(of: draft.item.title) { _, t in
                        #if DEBUG && targetEnvironment(simulator)
                            TaskEditorProbe.mark(.change)
                        #endif
                        if t.hasSuffix("\n") {
                            draft.item.title = t.trimmed
                            if t.nonempty != nil { save() }
                        }
                    }.cxID("task.title").id(TaskField.title)
                if let assistantActions { assistantActions }
            }.padding(.trailing, 16)
            TextField(inputHint: "备注", text: noteTextBinding, axis: .vertical)
                .cx(14).foregroundStyle(Color.inkSecondary).lineSpacing(4).focused(focus, equals: .notes)
                .frame(minHeight: 44, alignment: .top)
                .padding(.leading, TaskCardLayout.titleInset).padding(.trailing, 16)
                .padding(.top, 2)
                .cxID("task.notes").id(TaskField.notes)
            if !noteContent.images.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(noteContent.images.enumerated()), id: \.offset) { _, image in
                        TaskNotePicture(taskID: row.id, image: image)
                    }
                }
                .padding(.leading, TaskCardLayout.titleInset).padding(.trailing, 16)
                .padding(.bottom, 10)
            }
            if draft.existing, (try? draft.mergedChecks(with: book.subitems(of: row.id))) == nil {
                Button("检查项有冲突，查看处理方式") { confirmReload = true }
                    .cx(14, .medium).foregroundStyle(Color.action).hitArea()
                    .padding(.horizontal, 16).cxID("task.checkConflict")
                    .alert("采用当前已保存的检查项？", isPresented: $confirmReload) {
                        Button("保留草稿", role: .cancel) {}
                        Button("替换草稿中的检查项", role: .destructive) {
                            draft.useCurrentChecks(book.subitems(of: row.id))
                        }
                    } message: {
                        Text("替换只放弃草稿中的检查项修改，保留标题和备注。点卡片外保存修改。")
                    }
            }
            if !draft.checks.isEmpty {
                checkList.padding(.leading, TaskCardLayout.checkInset).padding(.trailing, 8).padding(.top, 2)
            }
            if extra {
                details.padding(.horizontal, 16).padding(.top, 7)
            }
            facts
        }.padding(.top, draft.existing ? 14 : 6).padding(.bottom, 12)
    }
    @ViewBuilder private var facts: some View {
        let owner = book.taskGroup(row).nonempty
        let has =
            owner != nil || (row.tags?.isEmpty == false) || row.deadline != nil || (!extra && row.repeatRule != nil)
            || row.reminder != nil || row.blockId != nil
        if has {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let owner {
                        factChip(icon: "move18", text: owner, tint: .action, background: .surfaceTint) { show(.owner) }
                    }
                    if let deadline = TaskDeadline(row.deadline, day: app.day, now: app.now) {
                        let warn = !row.done && deadline.overdue
                        factChip(
                            icon: "flag13", text: row.done ? DayBoundary.display(row.deadline, clock: true) : deadline.label,
                            tint: warn ? .danger : .inkSecondary, background: warn ? .surfaceDanger : .surfaceControl
                        ) { show(.deadline) }
                    }
                    if let alarm = row.reminder {
                        factChip(
                            icon: "bell19", text: DayBoundary.display(alarm, clock: true),
                            tint: .action, background: .surfaceTint
                        ) { show(.time) }
                    }
                    if !extra, let rule = row.repeatRule {
                        factChip(
                            icon: "repeat19", text: Workspace.recurrenceNames[rule] ?? rule,
                            tint: .action, background: .surfaceTint
                        ) { show(.repeatRule) }
                    }
                    ForEach(row.tags ?? [], id: \.self) { id in
                        if let tag = book.group(.tags, id: id) {
                            let tagColor = Color(tag: tag.color)
                            Button { show(.tags) } label: {
                                HStack(spacing: 5) {
                                    Circle().fill(tagColor).frame(width: 7, height: 7)
                                    Text(app.directoryLabel(.tags, tag)).cx(12, .medium).foregroundStyle(Color.deep)
                                }
                                .padding(.horizontal, 9).frame(minHeight: 26)
                                .background(tagColor.opacity(0.11), in: Capsule())
                                .hitArea()
                            }
                        }
                    }
                    if let block = row.blockId?.blockReference, let url = URL(string: "siyuan://blocks/" + block) {
                        Link(destination: url) {
                            HStack(spacing: 4) {
                                Text("思源原文").cx(12, .medium).foregroundStyle(Color.action)
                                Mark("ArrowUpRight", 11, .action)
                            }
                            .padding(.horizontal, 9).frame(minHeight: 26)
                            .background(Color.surfaceTint, in: Capsule())
                            .hitArea()
                        }
                    }
                }.padding(.leading, TaskCardLayout.titleInset).padding(.trailing, 16).frame(minHeight: 44)
            }
        }
    }
    func factChip(icon: String, text: String, tint: Color, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Mark(icon, 12, tint)
                Text(text).cx(12, .medium).monospacedDigit().foregroundStyle(tint)
            }
            .padding(.horizontal, 9).frame(minHeight: 26)
            .background(background, in: Capsule())
            .hitArea()
        }
    }
    var details: some View {
        VStack(spacing: 0) {
            HStack {
                Text("优先级").cx(14)
                Spacer()
                Picker(
                    "优先级",
                    selection: Binding(get: { draft.item.priority ?? "none" }, set: { draft.item.priority = $0 })
                ) {
                    Text("无").tag("none")
                    Text("低").tag("low")
                    Text("中").tag("medium")
                    Text("高").tag("high")
                }.pickerStyle(.menu)
            }.frame(minHeight: 44)
            Choice(row.repeatRule.flatMap { Workspace.recurrenceNames[$0] } ?? "设置重复", icon: "repeat19") {
                show(.repeatRule)
            }.cxID("task.repeat")
            if let date = row.created {
                Text("创建于 " + DayBoundary.display(date, clock: true, full: true)).cx(12).subdued().flexStart()
            }
        }
    }
    @ViewBuilder var checkList: some View {
        VStack(spacing: 3) {
            ForEach($draft.checks) { $item in
                let id = item.id
                let picked = lift?.id == id
                HStack(spacing: 0) {
                    Button {
                        guard lift == nil else { return }
                        item.status = item.done ? "todo" : "done"
                    } label: {
                        TaskTick(done: item.done, checklist: true)
                            .frame(width: TaskCardLayout.checkTarget, height: TaskCardLayout.checkTarget)
                            .contentShape(Rectangle())
                    }.accessibilityLabel((item.done ? "取消完成" : "完成") + item.title)
                        .cxID("check.toggle." + id)
                    TextField(inputHint: "检查列表", text: $item.title).cx(15).strikethrough(item.done)
                        .frame(minHeight: 44)
                        .foregroundStyle(item.done ? Color.fog : Color.ink)
                        .focused(focus, equals: .check(id)).submitLabel(.next)
                        .onSubmit {
                            if item.title.nonempty != nil { appendCheck(after: id) } else { removeCheck(id) }
                        }
                        .cxID("checklist." + id)
                    Button {
                        if lift == nil && Date().timeIntervalSince(lastDrop) > 0.22 { show(.check(id)) }
                    } label: {
                        Mark("drag22", 15, picked ? .sky : .fog).hitArea()
                    }.accessibilityActions {
                        if let i = draft.checks.firstIndex(where: { $0.id == id }) {
                            if i > 0 { Button("上移") { moveCheck(id, by: -1) } }
                            if i + 1 < draft.checks.count { Button("下移") { moveCheck(id, by: 1) } }
                        }
                    }.accessibilityLabel("调整清单项").cxID("check.handle." + id).targetFrame("grip:" + id)
                }.frame(minHeight: 44)
                    .background(picked ? Color.surfaceTint : Color.clear, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
                    .overlay {
                        if picked {
                            RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous).stroke(
                                lift?.cancelled == true ? Color.danger : Color.sky, lineWidth: 1)
                        }
                    }
                    .shadow(color: Color.deep.opacity(picked ? 0.16 : 0), radius: 7, y: 3)
                    .offset(y: checklistOffset(id))
                    .animation(picked || reduced ? nil : .easeOut(duration: 0.15), value: lift?.destination)
                    .zIndex(picked ? 1 : 0)
                    .targetFrame("check:" + id)
                    .id(id)
            }
        }.background {
            TouchReader(active: !app.activePanel && app.editor == nil && draft.checks.count > 1,
                        acceptsHold: { handle(at: $0) != nil }, onLift: reorderCheck)
        }.onDisappear { lift = nil }
    }
    private func moveCheck(_ id: String, by step: Int) {
        guard let i = draft.checks.firstIndex(where: { $0.id == id }), draft.checks.indices.contains(i + step)
        else { return }
        draft.checks.swapAt(i, i + step)
        DragFeedback.placed()
    }
    private func handle(at point: CGPoint) -> Int? {
        guard app.hotspots["card.viewport"]?.contains(point) == true else { return nil }
        return draft.checks.firstIndex { app.hotspots["grip:" + $0.id]?.contains(point) == true }
    }
    private func checklistOffset(_ id: String) -> CGFloat {
        guard let lift, let index = draft.checks.firstIndex(where: { $0.id == id }),
            let frame = app.hotspots["check:" + id], let source = app.hotspots["check:" + lift.id] else { return 0 }
        return lift.offset(at: index, frame: frame, gap: source.height + 3)
    }
    private func reorderCheck(_ point: CGPoint, _ state: UIGestureRecognizer.State) {
        if state == .began, let i = handle(at: point) {
            let id = draft.checks[i].id
            guard let frame = app.hotspots["check:" + id] else { return }
            lift = ChecklistLift(id: id, index: i, frame: frame, touch: point.y)
            DragFeedback.lifted()
            return
        }
        guard var next = lift else { return }
        let frames = draft.checks.compactMap { app.hotspots["check:" + $0.id] }
        guard frames.count == draft.checks.count, let viewport = app.hotspots["card.viewport"] else {
            lift = nil
            return
        }
        next.move(point, frames: frames, viewport: viewport)
        if state == .changed {
            if !next.cancelled && next.destination != next.source && lift?.destination != next.destination {
                DragFeedback.changed()
            }
            lift = next
        } else {
            lastDrop = Date()
            withAnimation(reduced ? nil : .easeOut(duration: 0.18)) {
                if state == .ended && next.commit(&draft) { DragFeedback.placed() }
                lift = nil
            }
        }
    }
    private func appendCheck(after id: String) {
        let next = draft.newCheck(after: id)
        focus.wrappedValue = .check(next)
    }
    private func removeCheck(_ id: String) {
        focus.wrappedValue = nil
        draft.checks.removeAll { $0.id == id }
    }
}

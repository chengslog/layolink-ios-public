import SwiftUI
import UIKit

enum TaskPanel: Equatable {
    case time, deadline, tags, more, repeatRule, detail
    case check(String)
    case search
    case owner, convert, bulkMore, bulkTime, bulkMove, bulkTags
    case project
    case stage(String)
    case heading(String?)
    case scheduleAll(String?)
    case removeHeading(String)
    case result(String)
}
enum TaskField: Hashable {
    case title, notes
    case check(String)
}

// Each task page resolves its own anchors. They survive the removal of drag
// targets during editing and cannot be overwritten by a page underneath it.
struct TaskCardAnchors: PreferenceKey {
    enum Region: Hashable { case header, context, section, row, entry, resting, shifted }
    typealias Value = [Region: Anchor<CGRect>]
    static var defaultValue: Value { [:] }
    static func reduce(value: inout Value, nextValue: () -> Value) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}
extension View {
    func taskAnchor(_ region: TaskCardAnchors.Region, when enabled: Bool = true) -> some View {
        // Keep content identity intact when editing starts. Only the selected
        // row and section need geometry, and their anchors merge with the list.
        background {
            if enabled {
                Color.clear.anchorPreference(key: TaskCardAnchors.self, value: .bounds) { [region: $0] }
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
    func taskSlot(_ id: String, selected: String?, expansion: TaskExpansion?) -> some View {
        let open = expansion?.id == id
        return opacity(open ? 0 : 1)
            .taskAnchor(.row, when: selected == id)
            .padding(.bottom, open ? expansion?.extra ?? 0 : 0)
    }

    // Measure both origins so the live displacement never feeds back into
    // the next placement calculation, including during keyboard transitions.
    func taskRows(_ expansion: TaskExpansion?, editing: Bool) -> some View {
        taskAnchor(.shifted, when: editing)
            .offset(y: -(expansion?.lift ?? 0))
            .taskAnchor(.resting, when: editing)
            .padding(.horizontal, 32).clipped().padding(.horizontal, -32)
    }

    func taskSectionAnchor(_ group: TaskBucket, editingID: String?, clipped: Bool, includeDone: Bool = false) -> some View {
        let selected = editingID != nil && (
            group.rows.contains { $0.id == editingID }
            || (includeDone && group.doneRows.contains { $0.id == editingID })
        )
        return taskAnchor(.section, when: selected).opacity(selected && clipped ? 0 : 1)
    }
}

// Keep small sections together for card transitions. Large sections only
// install row views and drag frames near the viewport.
struct TaskRowStack<Content: View>: View {
    let lazy: Bool
    @ViewBuilder var content: () -> Content
    var body: some View {
        if lazy { LazyVStack(spacing: 0, content: content) }
        else { VStack(spacing: 0, content: content) }
    }
}

// One set of commands per mounted page. These resolve the current store and
// @State at invocation, never a captured filter, row or completion snapshot.
private struct TaskPageActions: Equatable {
    enum Action { case edit, schedule, select, complete }
    let lifetime: UUID
    let store: ObjectIdentifier
    let dispatch: (Action, TodoItem) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.lifetime == rhs.lifetime && lhs.store == rhs.store
    }
}

// Make the full set of row inputs explicit. A new workspace still refreshes
// the parent, but unchanged rows keep their gesture, focus and button state.
private struct TaskPageLine: View, Equatable {
    let row: TodoItem
    let scope: TaskScope
    let selecting: Bool
    let project: Bool
    let context: String
    let planLabel: String?
    let status: TaskLineStatus
    let actions: TaskPageActions
    let moveBucket: String?
    let showDivider: Bool
    let editingID: String?
    let expansion: TaskExpansion?

    private var content: some View {
        TaskLine(row: row, scope: scope, simple: false, selecting: selecting, showStar: project,
                 context: context, onEdit: { actions.dispatch(.edit, row) },
                 onSchedule: { actions.dispatch(.schedule, row) },
                 onSelect: { actions.dispatch(.select, row) }, planLabel: planLabel,
                 onComplete: { actions.dispatch(.complete, $0) }, status: status)
            .overlay(alignment: .bottom) {
                if showDivider {
                    Rectangle().fill(Color.hair.opacity(0.7)).frame(height: 0.5).padding(.leading, project ? 44 : 34)
                }
            }
    }

    @ViewBuilder private var anchoredLine: some View {
        // Keep drag and motion subscriptions off permanent history rows.
        if let moveBucket {
            content.lifted(.task(row.id, moveBucket), row.title, enabled: !row.done)
        } else {
            content
        }
    }

    var body: some View {
        anchoredLine
            .padding(.leading, project ? 22 : 0)
            .taskSlot(row.id, selected: editingID, expansion: expansion)
    }
}

struct TaskPage: View {
    @Environment(AppStore.self) var app
    @Environment(\.cxBottom) var bottom
    @Environment(\.accessibilityReduceMotion) var reduceCardMotion
    let scope: TaskScope
    var embeddedHome = false
    @State private var rowLifetime = UUID()
    @State var panel: TaskPanel?
    @State var deletionReview: TaskDeletionReview?
    @AccessibilityFocusState var deleteFocused: Bool
    @AccessibilityFocusState private var filterFocused: Bool
    var filter: String? {
        get { !embeddedHome && active ? app.taskFilter : nil }
        nonmutating set { if !embeddedHome && active { app.taskFilter = newValue } }
    }
    @State var exposed = Set<String>()
    @State var showProjectCompleted = false
    @State var completedOverrides = Set<String>()
    @State var revealedTask: String?
    @State var moving: TodoItem?
    @State var showDetail = false
    @State var searchTerm = ""
    @State var draftHeading = ""
    @State var stageCondition = ""
    @State var stageResult = ""
    @State var replaceDate = false
    @State var newTiming = Date()
    @State var tagsChanged = Set<String>()
    @State var bodyHeight: CGFloat = 160
    @State var listHeight: CGFloat?
    @State var clippedSection = false
    @State var expansion: TaskExpansion?
    @State var closingGroups: [TaskBucket]?
    @State private var completing: [TaskBucket]?
    @State private var completionEvent: UUID?
    @State var measuredID: String?
    var visibleExpansion: TaskExpansion? {
        guard editing, !closingCard, expansion?.id == app.taskDraft?.id else { return nil }
        return expansion
    }
    @State var cardReturnID: UUID?
    var closingCard: Bool { cardReturnID != nil }
    @State var confirmTaskDiscard = false
    @State private var eveningTarget: String?
    @FocusState var focus: TaskField?
    var book: Workspace { app.workspace }
    var active: Bool { embeddedHome ? (app.isRoot && app.tab == .today) : app.activeScope == scope }
    var editing: Bool { active && app.taskDraft != nil }
    private var adding: TaskDraft? {
        guard active, let draft = app.taskDraft, !draft.existing else { return nil }
        return draft
    }
    var kind: Directory? {
        if case .directory(let kind, _) = scope { return kind }
        return nil
    }
    var folder: GroupItem? {
        if case .directory(let k, let id) = scope { return book.group(k, id: id) }
        return nil
    }
    var title: String { book.title(for: scope) }
    var layoutIcon: String? {
        if case .list(let list) = scope { return list.artwork.0 }
        if let folder, let kind { return folder.icon(kind) }
        return nil
    }
    var buckets: [TaskBucket] { app.pageBuckets(scope,filter:filter,adding:adding) }
    var isProject: Bool { kind == .projects }
    var selectedToday: Bool { scope == .list(.today) }
    private var planning: Bool { scope == .list(.upcoming) }
    var pick: Bool { app.isSelecting && active }
    private var pageLayers: some View {
        ZStack(alignment: .bottom) {
            ScrollViewReader { proxy in
                Group {
                    if embeddedHome {
                        TodayView(complete: complete, openRow: openRow, quickSchedule: quickSchedule, clippedSection: clippedSection,
                                  expansion: visibleExpansion, closingGroups: closingGroups ?? completing)
                    } else {
                        listPage(proxy)
                    }
                }
                // Keep the list viewport stable as the floating controls give way to the card.
                .resolveTaskDropFrames(active: active)
                .routeTaskSlides()
                .targetFrame(active ? "task.list" : "unused")
                .frame(height: editing ? listHeight : nil, alignment: .top)
                .allowsHitTesting(!editing && panel == nil)
                .accessibilityHidden(editing || panel != nil)
                .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                // ScrollView clips its own rows. Clipping the entire page here cuts off the
                // large-title canvas at the status bar and leaves a seam behind the dock.
                .onChange(of: eveningTarget) { _, target in
                    guard let target, active else { return }
                    eveningTarget = nil
                    withAnimation(reduceCardMotion ? nil : LayoMotion.containerLayout) {
                        proxy.scrollTo("evening-row:" + target, anchor: .center)
                    }
                }
            }
            .overlayPreferenceValue(TaskCardAnchors.self) { anchors in
                if active, let draft = app.taskDraft, draft.existing || anchors[.entry] != nil || embeddedHome {
                    editingSurface(draft, anchors: anchors)
                        .opacity(closingCard ? 0 : 1)
                        .allowsHitTesting(!closingCard)
                        .transition(.opacity).zIndex(1)
                }
            }
            if active {
                if pick && !editing { operations(bulk: true) }
                if let panel { board(panel).zIndex(3) }
            }
        }
        .sensoryFeedback(.success, trigger: completionEvent) { _, event in event != nil }
        .task(id: completionEvent) {
            guard let event = completionEvent else { return }
            do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
            guard event == completionEvent else { return }
            withAnimation(reduceCardMotion ? nil : LayoMotion.containerLayout) { completing = nil }
        }
        .onChange(of: active) { _, _ in clearCompletion() }
    }

    private var confirmingDeletion: Binding<Bool> {
        Binding<Bool>(
            get: { deletionReview != nil },
            set: { shown in if !shown { deletionReview = nil } }
        )
    }

    private var liveDeletionReview: TaskDeletionReview? {
        guard deletionReview != nil else { return nil }
        return TaskDeletionReview(book: book, selection: app.selection)
    }

    private var selectionContent: some View {
        pageLayers
        .onChange(of: pick) { _, _ in
            clearCompletion()
            deletionReview = nil
        }
        .onChange(of: pick ? selectableIDs : Set<String>()) { _, ids in
            if pick { app.selection.formIntersection(ids) }
        }
        .onChange(of: app.selection) { _, ids in
            guard pick else { return }
            if deletionReview?.selection != ids { deletionReview = nil }
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement, argument: "已选 \(ids.count)")
            }
        }
        .onChange(of: liveDeletionReview) { _, live in
            guard let review = deletionReview, review != live else { return }
            deletionReview = nil
            app.notice("选中项或子项已变化，请重新确认删除。")
            deleteFocused = true
        }
        .alert("删除待办？", isPresented: confirmingDeletion, presenting: deletionReview) { review in
            Button("取消", role: .cancel) { deleteFocused = true }
            Button("删除", role: .destructive) { confirmDeletion(review) }
        } message: { review in
            Text("共 \(review.affected.count) 项（含子项，已去重）。删除后可撤销，或从最近删除中恢复。")
        }
    }

    var body: some View {
        selectionContent
        .onChange(of: filter) { _, _ in clearCompletion() }
        .onChange(of: app.folderShortcut, initial: true) { _, request in
            guard active, let request, request.scope == scope else { return }
            app.folderShortcut = nil
            draftHeading = ""
            panel = .heading(nil)
        }
        .onChange(of: app.composing, initial: true) { _, on in
            if active && on && app.taskDraft == nil {
                withAnimation(reduceCardMotion ? nil : LayoMotion.containerLayout) {
                    app.startTask(in: scope)
                }
            }
        }
        .onChange(of: app.taskDraft?.id, initial: true) { _, id in
            guard active else { return }
            if expansion?.id != id { expansion = nil }
            closingGroups = nil
            clearCompletion()
            if measuredID != id { measuredID = nil }
            showDetail = false
            cardReturnID = nil
            confirmTaskDiscard = false
            searchTerm = ""
            moving = nil
            guard id != nil else {
                focus = nil
                clippedSection = false
                listHeight = nil
                bodyHeight = 160
                return
            }
            if app.composing { listHeight = nil }
        }
        .onChange(of: app.closeRequest) { _, _ in if active && panel != nil && app.editor == nil { closeBoard() } }
        .onChange(of: panel) { _, new in
            if active {
                app.activePanel = new != nil
                if new != nil { focus = nil }
            }
        }
        .onChange(of: active) { _, on in if !on { panel = nil } }
        .onChange(of: app.editingContext, initial: true) { _, id in
            if active, let id, let row = book.task(id) {
                app.editingContext = nil
                quickSchedule(row)
            }
        }
        .onChange(of: app.workspace.local.latestChangeID) { _, _ in
            if active {
                filter = nil
                exposed = []
                completedOverrides = []
                revealedTask = nil
                if !app.selection.isEmpty { app.selection.formIntersection(book.allTasks.lazy.map(\.id)) }
            }
        }
        .animation(.easeOut(duration: 0.17), value: panel)
        .animation(.easeOut(duration: 0.18), value: pick)
    }
    private func listPage(_ reader: ScrollViewProxy) -> some View {
        GeometryReader { space in
            listBody(reader, height: space.size.height)
        }
        .accessibilityElement(children: .contain)
        .cxID("page." + scope.key)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(pick || editing || panel != nil || app.folderReveal != nil || app.showMenu)
        .toolbar {
            if pick {
                ToolbarItem(placement: .topBarLeading) { selectAllButton }
            } else if editing || panel != nil || app.folderReveal != nil || app.showMenu {
                ToolbarItem(placement: .topBarLeading) {
                    NativeBackButton()
                }
            }
            ToolbarItem(placement: .principal) {
                principalHeader
            }
            if pick {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { finishBatch() } label: {
                        Text("完成").font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.action).frame(width: 60, height: 44)
                    }.cxID("selection.done")
                }
            } else if !editing && panel == nil && app.folderReveal == nil && !app.showMenu {
                if let kind, folder != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { panel = .project } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Color.ink)
                        }
                        .accessibilityLabel(kind.rawValue + "操作").cxID("folder.menu")
                    }
                } else {
                    IsolatedToolbarItem(placement: .topBarTrailing) { filterButton }
                }
            }
        }
    }

    private func listBody(_ reader: ScrollViewProxy, height: CGFloat) -> some View {
        let groups = closingGroups ?? completing ?? buckets
        let editingID = active ? app.taskDraft?.id : nil
        let expanded = visibleExpansion
        let deferGroups = scope == .list(.logbook) || groups.count > 8
        let actions = TaskPageActions(lifetime: rowLifetime, store: ObjectIdentifier(app)) { action, row in
            guard active else { return }
            switch action {
            case .edit: openRow(row)
            case .schedule: quickSchedule(row)
            case .select:
                app.isSelecting = true
                app.selection.toggleValue(row.id)
            case .complete: complete(row)
            }
        }
        let entryHeight = TaskCardLayout.entryHeight(body: bodyHeight, available: height - bottom)
        // Keep real stages and the plan timeline available as drop targets.
        let hasStages = isProject && groups.contains { $0.id != "none" || $0.doneCount > 0 }
        let noRows = !hasStages && !planning && adding == nil && groups.allSatisfy { $0.rows.isEmpty }
            && !(isProject && app.drag?.source == .insert)
        let empty = noRows ? NoRows(
            title: filter == nil ? "这里还没有待办" : "没有符合条件的待办",
            caption: scope == .list(.logbook) ? "完成的待办会按日期归档" : nil,
            icon: layoutIcon ?? "yes") : nil
        return ResultScroll(empty: empty, tail: max(18, adding == nil ? 0 : bottom)) {
            VStack(alignment: .leading, spacing: 0) {
                if folder != nil {
                    VStack(alignment: .leading, spacing: 0) { folderControls(groups) }
                        .disabled(pick).taskAnchor(.context, when: editingID != nil)
                } else if filter != nil {
                    activeFilterBar.disabled(pick)
                }
                TaskRowStack(lazy: deferGroups) {
                    // A notification can open a task outside the current Today filter.
                    if editing, let draft = app.taskDraft, draft.existing,
                       !groups.contains(where: { group in
                           group.rows.contains { $0.id == draft.id }
                               || (showsCompleted(for: group) && group.doneRows.contains { $0.id == draft.id })
                       }) {
                        Color.clear.frame(height: 0)
                            .taskSlot(draft.id, selected: draft.id, expansion: expanded)
                    }
                    let currentStage = isProject ? groups.firstIndex { !$0.rows.isEmpty } : nil
                    // One child per identity lets a lazy stack count sections
                    // without constructing offscreen section bodies.
                    let visible = groups.enumerated().filter { !noRows && $0.element.isVisible(project: isProject) }
                    ForEach(visible, id: \.element.id) { number, group in
                        section(group, index: number, first: number == visible.first?.offset,
                                currentStage: currentStage, entryHeight: entryHeight,
                                editingID: editingID, expanded: expanded, actions: actions)
                            .makesRoom(for: .heading(group.id), section: true)
                            .taskDropFrame(isProject && active ? "block:" + RowAnchor.heading(group.id).key : nil)
                    }
                    if app.drag?.openingSpace == true { Color.clear.frame(height: LiftState.insertionHeight) }
                }.taskRows(expanded, editing: editingID != nil)
            }.background {
                if (isProject || planning) && active { InsertScroller(app: app) }
            }
        }.targetFrame(active && (isProject || planning) ? "insertion.viewport" : "unused")
            .task(id: revealKey(groups, height: height, card: entryHeight)) {
                guard adding != nil, let group = groups.first(where: { $0.entryIndex != nil }) else { return }
                // A new slot can belong to a still-unmounted project section or month.
                if deferGroups && app.hotspots[RowAnchor.heading(group.id).key] == nil {
                    reader.scrollTo(group.id)
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                }
                if group.rows.count + group.doneRows.count > 16 {
                    reader.scrollTo("task.entry.host")
                }
                await Task.yield()
                guard !Task.isCancelled else { return }
                reader.scrollTo("task.entry.reveal")
            }
    }
    private func revealKey(_ groups: [TaskBucket], height: CGFloat, card: CGFloat) -> String {
        guard let draft = adding, let group = groups.first(where: { $0.entryIndex != nil }) else { return "" }
        return "\(draft.id)-\(group.id)-\(group.entryIndex ?? 0)-\(Int(height))-\(Int(card))"
    }

    private func entrySlot(_ height: CGFloat) -> some View {
        Color.clear.frame(height: height)
            .taskAnchor(.entry)
            .padding(.top, TaskCardLayout.groupGap).padding(.bottom, 8)
            // The reader targets the label and the card together without an extra gap.
            .padding(.top, 58).id("task.entry.reveal").padding(.top, -58)
            .accessibilityHidden(true)
    }
    @ViewBuilder private var principalHeader: some View {
        if pick {
            HStack(spacing: 5) {
                Text(title).cx(16, .semibold, capped: true).foregroundStyle(Color.ink)
                    .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.8)
                Text("已选 \(app.selection.count)").cx(12, capped: true).monospacedDigit().foregroundStyle(Color.muted)
                    .lineLimit(1).layoutPriority(1).cxID("selection.count")
            }.accessibilityElement(children: .contain)
        } else if let folder, let kind {
            let value = app.taskProgress(scope)
            VStack(spacing: 1) {
                HStack(spacing: 5) {
                    if isProject {
                        Ring(ratio: value.ratio, size: 18)
                    } else {
                        Mark(folder.icon(kind), 15, folder.directoryTint)
                    }
                    Text(folder.name).cx(16, .semibold, capped: true).foregroundStyle(Color.ink)
                        .lineLimit(1).minimumScaleFactor(0.76)
                        .accessibilityAddTraits(.isHeader).cxID("folder.title")
                }
                if isProject {
                    let overdue = (folder.deadline ?? Int64.max) < app.day.next && (folder.status ?? "active") == "active"
                    ProjectHintLine(
                        area: book.projectArea(folder),
                        deadline: book.projectDeadline(folder, day: app.day),
                        overdue: overdue)
                    .fixedSize(horizontal: true, vertical: false)
                } else {
                    Text(kind.rawValue + " · \(value.total-value.done) 待办").cx(11, capped: true).monospacedDigit()
                        .foregroundStyle(Color.muted).lineLimit(1)
                }
            }
        } else {
            HStack(spacing: 5) {
                if let icon = layoutIcon { Mark(icon, 16, selectedToday ? .solar : .action).fitted }
                Text(title).cx(17, .semibold, capped: true).foregroundStyle(Color.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
            .cxID("task.page.title")
        }
    }

    private var filterButton: some View {
        let activeFilter = filter != nil
        return Menu {
            Picker("筛选条件", selection: Binding(get: { filter ?? "" }, set: { value in
                filter = value.nonempty
                filterFocused = true
            })) {
                ForEach(filterOptions, id: \.0) { key, name in
                    Text(name).tag(key).cxID("filter." + (key.isEmpty ? "all" : key))
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(activeFilter ? Color.action : Color.ink)
                .frame(width: 44, height: 44)
                .overlay(alignment: .topTrailing) {
                    if activeFilter {
                        Circle().fill(Color.action).frame(width: 7, height: 7)
                            .padding([.top, .trailing], 7).accessibilityHidden(true)
                    }
                }
                .contentShape(Circle())
        }
        // A toolbar menu otherwise adds its own indicator to the 44 pt label.
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .menuActionDismissBehavior(.enabled)
        .frame(width: ToolbarMetrics.diameter, height: ToolbarMetrics.diameter)
        .contentShape(Circle())
        .toolbarGlass(in: Circle())
        .accessibilityLabel("筛选")
        .accessibilityValue(activeFilter ? "已筛选，" + filterName : "全部")
        .accessibilityFocused($filterFocused)
        .cxID("filter")
    }

    private var activeFilterBar: some View {
        HStack(spacing: 8) {
            Text("已筛选 · " + filterName).cx(13, .medium).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(Color.ink).cxID("filter.current")
            Spacer(minLength: 0)
            Button {
                filter = nil
                filterFocused = true
            } label: {
                Label("清除", systemImage: "xmark").cx(13, .medium).foregroundStyle(Color.action).hitArea()
            }
            .accessibilityLabel("清除筛选").cxID("filter.clear")
        }
        .padding(.horizontal, 12).background(Color.surfaceTint, in: Capsule())
        .padding(.bottom, 8)
    }

    private func folded(_ group: TaskBucket) -> Bool {
        let closed = group.isFolded(project: isProject, inserting: app.drag?.source == .insert,
                                    toggled: exposed.contains("fold:" + group.id), revealedTask: revealedTask)
        return closed && !(showsCompleted(for: group) && exposed.contains("done-open:" + group.id))
    }
    var selectableIDs: Set<String> {
        TaskSelection.visible(in: buckets, project: isProject, folded: folded, showsCompleted: showsCompleted(for:))
    }

    private var selectAllButton: some View {
        let ids = selectableIDs
        let all = !ids.isEmpty && app.selection == ids
        return Button {
            app.selection = TaskSelection.togglingAll(app.selection, visible: selectableIDs)
        } label: {
            Text(all ? "取消全选" : "全选").font(.system(size: 14, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.9).frame(width: 60, height: 44)
        }
        .foregroundStyle(Color.action).disabled(ids.isEmpty)
        .accessibilityHint("筛选后未折叠的全部行，含滚出屏幕项")
        .cxID("selection.all")
    }

    private func confirmDeletion(_ review: TaskDeletionReview) {
        guard pick, review.selection.isSubset(of: selectableIDs), app.selection == review.selection else {
            app.notice("选中项已变化，请重新确认删除。")
            return
        }
        let ids = app.selection
        if app.perform("已移入最近删除", { workspace in
            try review.commit(in: &workspace, selection: ids, scope: scope, now: app.now)
        }) {
            finishBatch()
        }
    }

    var filterOptions: [(String, String)] {
        var rows = [("", "全部"), ("direct", "未分配项目"), ("no-tag", "无标签")]
        rows += book.groups(.projects).map { ("project:" + $0.id, $0.name) }
        rows += book.groups(.areas).map { ("area:" + $0.id, $0.name) }
        rows += book.groups(.tags).map { ("tag:" + $0.id, app.directoryLabel(.tags, $0)) }
        return rows
    }
    var filterName: String { filterOptions.first { $0.0 == filter }?.1 ?? "全部" }
    @ViewBuilder private func folderControls(_ groups: [TaskBucket]) -> some View {
        if let folder, let kind {
            if let notes = folder.notes?.nonempty ?? folder.goal?.title.nonempty {
                Button { app.editor = .editGroup(kind, folder.id) } label: {
                    Text(notes).cx(14).foregroundStyle(Color.muted).lineSpacing(4)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        .flexStart()
                        .padding(.leading, 11.5)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.sky.opacity(0.32)).frame(width: 2.5)
                        }
                        .padding(.vertical, 8).frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityHint("编辑备注").cxID("folder.notes")
            }
            if kind == .areas {
                let linked = book.groups(.projects).filter { $0.areaId == folder.id }
                if !linked.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            scopeChip("全部", on: filter == nil) { filter = nil }
                            ForEach(linked) { child in
                                let key = "project:" + child.id
                                scopeChip(child.name, on: filter == key) {
                                    filter = key
                                }
                            }
                            if kind == .areas
                                && book.tasks(scope, on: app.day).contains(where: { $0.projectId == nil })
                            {
                                scopeChip("直属", on: filter == "direct") { filter = "direct" }
                            }
                        }.frame(minHeight: 44)
                    }.padding(.top, 8).padding(.bottom, 4)
                }
            }
            if isProject {
                let folded = app.prefs.foldedProjects?.contains(folder.id) == true
                let hasCompleted = groups.contains { $0.doneCount > 0 }
                HStack(spacing: 10) {
                    Button {
                        revealedTask = nil
                        exposed.removeAll()
                        app.change { $0.toggleSections(folder.id) }
                    } label: {
                        HStack(spacing: 5) {
                            Mark(folded ? "ChevronRight" : "ChevronDown", 14)
                            Text(folded ? "展开全部分组" : "收起全部分组").cx(14, .medium).lineLimit(1).minimumScaleFactor(0.85)
                        }.hitArea()
                    }.cxID("project.sections")
                    Spacer(minLength: 4)
                    if hasCompleted {
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) {
                                showProjectCompleted.toggle()
                                completedOverrides.removeAll()
                                if showProjectCompleted && folded {
                                    app.change { $0.toggleSections(folder.id) }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: showProjectCompleted ? "eye.slash" : "eye")
                                    .font(.system(size: 13, weight: .medium))
                                Text(showProjectCompleted ? "隐藏已完成" : "显示已完成")
                                    .cx(13, .medium).lineLimit(1).minimumScaleFactor(0.82)
                            }.hitArea()
                        }
                        .accessibilityLabel(showProjectCompleted ? "隐藏已完成任务" : "显示已完成任务")
                        .cxID("project.completed")
                    }
                    Button("添加分组") {
                        draftHeading = ""
                        panel = .heading(nil)
                    }.cx(14).lineLimit(1).minimumScaleFactor(0.85).hitArea().cxID("heading.new")
                }.foregroundStyle(Color.action).disabled(pick)
            }
        }
    }
    private func scopeChip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).cx(13, on ? .semibold : .regular).lineLimit(1).foregroundStyle(
                on ? Color.btnStrongFg : Color.deep
            )
            .padding(.horizontal, 14).frame(height: 36)
            .background(on ? Color.btnStrongBg : Color.surfaceCardTop, in: Capsule())
            .overlay { Capsule().stroke(on ? Color.clear : Color.hair, lineWidth: 0.7) }
            .shadow(color: on ? Color.sky.opacity(0.18) : Color.clear, radius: 5, y: 2)
            .hitArea()
        }
    }
    private func sectionHeader(_ group: TaskBucket, index: Int, current: Bool, collapsed: Bool) -> some View {
        VStack(spacing: 0) {
            if isProject {
                stageHead(group, index: index, isCurrent: current)
            } else if folder != nil {
                Button {
                    fold(group)
                } label: {
                    HStack(spacing: 6) {
                        Mark(collapsed ? "ChevronRight" : "ChevronDown", 15, .muted)
                        Text(group.title).cx(14, .semibold)
                        Text("\(group.rows.count)").cx(12).monospacedDigit()
                        Spacer()
                    }.foregroundStyle(Color.action).frame(minHeight: 44).contentShape(Rectangle())
                }.disabled(pick).cxID("task.group." + group.id)
            } else if let period = group.period {
                planHeading(group, period: period)
            } else if selectedToday && group.id == "evening" {
                if !group.rows.isEmpty {
                    TonightHeading(count: group.rows.count).makesRoom(for: .heading(group.id))
                }
            } else {
                HStack(spacing: 6) {
                    if scope == .list(.logbook) {
                        Circle()
                            .fill(Color.fog.opacity(0.55))
                            .frame(width: 6, height: 6)
                    }
                    Text(group.title).cx(13, .bold).foregroundStyle(Color.sectionHeader)
                    Spacer()
                    Text("\(group.rows.count)").cx(12).monospacedDigit().foregroundStyle(Color.fog)
                }.frame(minHeight: 24).accessibilityElement(children: .combine)
                    .cxID("task.group." + group.id).makesRoom(for: .heading(group.id))
            }
            if !collapsed, isProject, let note = stage(for: group.id)?.condition.nonempty {
                Text(note).cx(12).foregroundStyle(Color.muted).flexStart().padding(.leading, 35).padding(
                    .vertical, 7).makesRoom(for: .heading(group.id))
            }
        }
        .geometryGroup()
    }
    func showsCompleted(for group: TaskBucket) -> Bool {
        isProject && !group.doneRows.isEmpty && (showProjectCompleted != completedOverrides.contains(group.id))
    }
    func toggleSectionCompleted(_ groupID: String) {
        let nextShow = !(showProjectCompleted != completedOverrides.contains(groupID))
        withAnimation(.easeOut(duration: 0.18)) {
            completedOverrides.toggleValue(groupID)
            if nextShow {
                exposed.insert("done-open:" + groupID)
            } else {
                exposed.remove("done-open:" + groupID)
            }
        }
    }
    private func section(_ group: TaskBucket, index: Int, first: Bool, currentStage: Int?, entryHeight: CGFloat,
                         editingID: String?, expanded: TaskExpansion?, actions: TaskPageActions) -> some View {
        let projectGroup = isProject
        let showingDone = showsCompleted(for: group)
        let collapsed = folded(group)
        let slots = TaskSlots(group: group, showDone: showingDone)
        let hasVisibleRows = !group.rows.isEmpty || (showingDone && !group.doneRows.isEmpty)
        let picking = pick
        return VStack(spacing: 0) {
            sectionHeader(group, index: index, current: currentStage == index, collapsed: collapsed)
                .taskSectionAnchor(group, editingID: editingID, clipped: clippedSection, includeDone: showingDone)
                // Keep the gap below the section title. When adding first,
                // the entry slot supplies it; empty dates stay compact.
                .padding(.bottom, collapsed || !hasVisibleRows || group.entryIndex == 0 ? 0 : TaskCardLayout.groupGap)
            if !collapsed {
                TaskRowStack(lazy: group.rows.count + group.doneRows.count > 16) {
                    ForEach(slots) { slot in
                        if let row = slot.row {
                            let divider = slot.nextID != nil && slot.nextID != expanded?.id
                            line(row, bucket: group, project: projectGroup, showDivider: divider,
                                 picking: picking, editingID: editingID, expanded: expanded, actions: actions)
                        } else {
                            entrySlot(entryHeight)
                        }
                    }
                }
            }
        }.background(alignment: .leading) {
            if projectGroup && !collapsed && hasVisibleRows {
                LinearGradient(
                    colors: [Color.sky.opacity(0.22), Color.sky.opacity(0.05)],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(width: 1.2).padding(.leading, 11.9).padding(.top, 26)
            }
        }.padding(.top, first || projectGroup ? 0 : 10)
            .overlay(alignment: .top) {
                if !first && folder == nil && group.period == nil && hasVisibleRows {
                    Rectangle().fill(Color.hair).frame(height: 0.5)
                }
            }
            .padding(.bottom, isProject ? 12 : 8)
            .geometryGroup()
    }
    private func planHeading(_ group: TaskBucket, period: PlanPeriod) -> some View {
        let anchor = RowAnchor.heading(group.id)
        let targeted = app.drag?.target == anchor
        let name = period.dayNumber == nil ? group.title : DayBoundary.display(period.start) + " " + group.title
        return HStack(spacing: 10) {
            if let number = period.dayNumber {
                Text("\(number)").cx(28, .bold).monospacedDigit()
                    .frame(minWidth: 36, alignment: .trailing)
                VStack(alignment: .leading, spacing: 5) {
                    Text(group.title).cx(13, .semibold)
                    Rectangle().fill(Color.hair).frame(height: 0.5)
                }
            } else {
                Text(group.title).cx(16, .semibold).fixedSize(horizontal: true, vertical: false)
                Rectangle().fill(Color.hair).frame(height: 0.5)
            }
        }
        .foregroundStyle(targeted ? Color.action : Color.sectionHeader)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background {
            if targeted {
                RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
                    .fill(Color.sky.opacity(0.09)).padding(.horizontal, -7)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(name)
        .accessibilityAddTraits(.isHeader).cxID("task.group." + group.id)
        .makesRoom(for: anchor).taskDropFrame(active && !pick ? anchor.key : nil)
        .geometryGroup()
    }
    func stage(for key: String) -> GroupItem.Stage? {
        folder?.goal?.stages.first { $0.id == key || $0.headingId == key }
    }
    private func stageHead(_ group: TaskBucket, index: Int, isCurrent: Bool) -> some View {
        let allDone = group.rows.isEmpty && group.doneCount > 0
        let showingDone = showsCompleted(for: group)
        return HStack(spacing: 0) {
            Button {
                if allDone {
                    toggleSectionCompleted(group.id)
                } else {
                    panel = .stage(group.id)
                }
            } label: {
                HStack(spacing: 8) {
                    Group {
                        if allDone {
                            Mark("check", 13, .sky)
                                .frame(width: 25, height: 25)
                                .background(Color.surfaceTint, in: Circle())
                        } else {
                            Text("\(index+1)").cx(13, .bold).monospacedDigit()
                                .foregroundStyle(isCurrent ? Color.btnStrongFg : Color.action)
                                .frame(width: 25, height: 25)
                                .background(isCurrent ? Color.btnStrongBg : Color.surfaceTint, in: Circle())
                        }
                    }
                    Text(group.title).cx(15, .semibold).lineLimit(1).minimumScaleFactor(0.68)
                    StatusTag(
                        text: "\(group.doneCount)/\(group.doneCount+group.rows.count)",
                        tint: allDone ? .sky : .muted,
                        background: allDone ? .surfaceTint : .surfaceControl
                    ).monospacedDigit()
                    Spacer(minLength: 4)
                }.frame(minHeight: 48).contentShape(Rectangle())
            }.disabled(pick).cxID("stage." + group.id)
            if !pick && group.doneCount > 0 {
                Button {
                    toggleSectionCompleted(group.id)
                } label: {
                    Image(systemName: showingDone ? "eye.slash" : "eye")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(showingDone ? Color.action : Color.fog)
                        .frame(width: 44, height: 48)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(showingDone ? "隐藏已完成" : "显示已完成")
                .accessibilityValue(group.title)
                .cxID("stage.completed." + group.id)
            }
            if !pick {
                Button {
                    panel = .stage(group.id)
                } label: {
                    Mark("more", 18, .fog).frame(width: 44, height: 48).contentShape(Rectangle())
                }
                .accessibilityLabel(group.title + "分组操作")
                .cxID("stage.menu." + group.id)
            }
        }
        .geometryGroup()
        .lifted(.heading(group.id), group.title, enabled: active)
    }
    private func fold(_ group: TaskBucket) {
        if group.collapsed, let revealedTask, group.rows.contains(where: { $0.id == revealedTask }) {
            self.revealedTask = nil
            return
        }
        guard var folder, let kind, kind != .projects else {
            exposed.toggleValue("fold:" + group.id)
            return
        }
        folder.fold(group.id)
        app.update { w in try w.saveGroup(kind, folder) }
    }
    private func line(_ row: TodoItem, bucket: TaskBucket, project: Bool, showDivider: Bool,
                      picking: Bool, editingID: String?, expanded: TaskExpansion?, actions: TaskPageActions) -> some View {
        // Equate the complete slot, including its divider, drag and card geometry.
        // Only the edited task needs expansion data. Adjacent dividers keep
        // their existing update path when the expansion moves or disappears.
        TaskPageLine(
            row: row, scope: scope, selecting: picking, project: project,
            context: book.rowContext(row, scope: scope, day: app.day),
            planLabel: bucket.period?.rowLabel(for: row),
            status: TaskLineStatus(completed: app.isCompleted(row), hasSubitems: app.hasSubitems(row.id)),
            actions: actions, moveBucket: bucket.canMove ? bucket.id : nil, showDivider: showDivider,
            editingID: row.id == editingID ? editingID : nil, expansion: row.id == expanded?.id ? expanded : nil
        ).equatable()
    }
    // Commit immediately. Only the positions stay frozen while a sequence of taps is in progress.
    private func complete(_ row: TodoItem) {
        #if DEBUG && targetEnvironment(simulator)
            TaskTimingProbe.active?.begin("update")
        #endif
        guard active, let current = book.task(row.id) else { return }
        let snapshot = completing ?? (embeddedHome ? app.todayPreview() : buckets)
        if app.perform(current.done ? "已恢复待办" : "已移入日志", { $0.toggle(current.id, now: app.now) }) {
            completing = snapshot
            completionEvent = UUID()
        }
    }
    private func clearCompletion() {
        completionEvent = nil
        completing = nil
    }
    func openRow(_ item: TodoItem) {
        // A freshly opened copy of the same task is a different edit.
        cardReturnID = nil
        listHeight = app.hotspots["task.list"]?.height
        app.editTask(item.id)
    }
    func revealTonight(_ ids: Set<String>) {
        guard selectedToday else { return }
        eveningTarget = buckets.first { $0.id == "evening" }?.rows.first { ids.contains($0.id) }?.id
    }
    func quickSchedule(_ item: TodoItem) {
        moving = item
        panel = .time
    }
    func closeBoard() {
        panel = nil
        moving = nil
        app.activePanel = false
        searchTerm = ""
    }
    func finishBatch() {
        deletionReview = nil
        app.isSelecting = false
        app.selection = []
        closeBoard()
    }
}

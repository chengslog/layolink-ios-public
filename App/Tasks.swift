import SwiftUI

extension TaskList {
    var heading: String { rawValue }
    var artwork: (String, Color) {
        switch self {
        case .inbox: return ("box", Color.action)
        case .today: return ("star13", .solar)
        case .upcoming: return ("date", Color(cx: 0xf55656))
        case .anytime: return ("layers13", Color.auxiliary)
        case .someday: return ("someday19", Color.progressLead)
        case .logbook: return ("log", Color.muted)
        }
    }
}
extension GroupItem {
    func icon(_ kind: Directory) -> String {
        switch kind {
        case .projects:
            if name.contains("发布") || name.contains("上线") { return "rocket" }
            if name.contains("成长") || name.contains("学习") { return "sprout" }
            if name.contains("阅读") || name.contains("读书") { return "book" }
            return "project13"
        case .areas: return name == "生活" || name == "家庭" ? "house" : "folder"
        case .tags: return "tag"
        }
    }
    var statusName: String { Self.statusText(status ?? "active") }
    static let statuses = ["active", "onhold", "completed", "canceled"]
    static func statusText(_ status: String) -> String {
        switch status {
        case "onhold": return "已暂停"
        case "completed": return "已完成"
        case "canceled": return "已作废"
        default: return "进行中"
        }
    }
    var statusTint: Color {
        switch status {
        case "onhold": return Color(cx: 0x9a6119)
        case "completed": return Color.auxiliary
        case "canceled": return .fog
        default: return .sky
        }
    }
}
extension Workspace {
    func progress(_ scope: TaskScope, day: DayBoundary) -> (done: Int, total: Int, ratio: Double) {
        let done = completed(scope, day: day).count
        let total = tasks(scope, on: day).count + done
        return (done, total, Double(done) / Double(max(1, total)))
    }
    func rowContext(_ item: TodoItem, scope: TaskScope, day: DayBoundary) -> String {
        let isProject: Bool
        if case .directory(.projects, _) = scope { isProject = true } else { isProject = false }
        var hints: [String] = []
        if !isProject, let name = taskGroup(item).nonempty { hints.append(name) }
        if scope != .list(.today) && scope != .list(.logbook) && scope != .list(.upcoming) {
            if item.someday == true {
                hints.append("某天")
            } else if let d = item.startDate {
                hints.append(day.label(d))
            }
        }
        return hints.joined(separator: " · ")
    }
    func rowDeadline(_ item: TodoItem, scope: TaskScope) -> String? {
        guard scope != .list(.today) && scope != .list(.logbook), let deadline = item.deadline else { return nil }
        return DayBoundary.display(deadline, clock: true)
    }
    func projectArea(_ item: GroupItem) -> String? {
        item.areaId.flatMap { group(.areas, id: $0)?.name }
    }
    func projectDeadline(_ item: GroupItem, day: DayBoundary) -> String? {
        item.deadline.map { d in
            let start = DayBoundary.iso(DayBoundary.date(day.start))
            let end = DayBoundary.iso(DayBoundary.date(d))
            let sameYear = start.prefix(4) == end.prefix(4)
            return String(end.dropFirst(sameYear ? 5 : 2)).replacingOccurrences(of: "-", with: "/")
        }
    }
    func projectHint(_ item: GroupItem, day: DayBoundary) -> String {
        [projectArea(item), projectDeadline(item, day: day)].compactMap { $0 }.joined(separator: "  ·  ")
    }
}

struct ProjectHintLine: View {
    let area: String?
    let deadline: String?
    var overdue = false
    var body: some View {
        if area != nil || deadline != nil {
            HStack(spacing: 6) {
                if let area {
                    Text(area).cx(12).foregroundStyle(Color.muted).lineLimit(1)
                }
                if area != nil && deadline != nil {
                    Text("·").cx(12).foregroundStyle(Color.faint)
                }
                if let deadline {
                    HStack(spacing: 3) {
                        Mark("flag13", 11, overdue ? .danger : .muted)
                        Text(deadline).cx(12, overdue ? .medium : .regular).monospacedDigit()
                            .foregroundStyle(overdue ? Color.danger : Color.muted)
                    }.lineLimit(1)
                }
            }
        }
    }
}

struct TextLink: View {
    let text: String
    var muted = false
    var chevron = true
    var action: () -> Void
    init(_ text: String, muted: Bool = false, chevron: Bool = true, action: @escaping () -> Void) {
        self.text = text
        self.muted = muted
        self.chevron = chevron
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(text).cx(13).lineLimit(1).minimumScaleFactor(0.78)
                if chevron { Mark("ChevronRight", 12, muted ? .muted : .action) }
            }.foregroundStyle(muted ? Color.muted : Color.action).hitArea()
        }
    }
}
struct TonightHeading: View {
    let count: Int
    var body: some View {
        HStack(spacing: 6) {
            Mark("moon19", 16, Color.auxiliary)
            Text("今晚").cx(14, .semibold).foregroundStyle(Color.auxiliary)
            Spacer()
            StatusTag(
                text: "\(count)",
                tint: Color.auxiliary,
                background: Color.auxiliary.opacity(0.11)
            ).monospacedDigit()
        }
        .frame(minHeight: 32).accessibilityElement(children: .combine).cxID("today.evening")
    }
}

// Measure both rows in the same pass. Scrolling must not change the gap under the last card.
private struct TodayStack: Layout {
    let viewport: CGFloat

    private func measure(_ width: CGFloat?, _ views: Subviews) -> (size: CGSize, toolsY: CGFloat) {
        let finiteWidth = width.flatMap { $0.isFinite ? $0 : nil }
        let proposal = ProposedViewSize(width: finiteWidth, height: nil)
        let content = views[0].sizeThatFits(proposal)
        let tools = views[1].sizeThatFits(proposal)
        let y = PageSpacing.shortcutsTop(content: content.height, row: tools.height, viewport: viewport)
        return (CGSize(width: finiteWidth ?? max(content.width, tools.width), height: y + tools.height), y)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        measure(proposal.width, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let y = measure(bounds.width, subviews).toolsY
        let row = ProposedViewSize(width: bounds.width, height: nil)
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: row)
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + y), anchor: .topLeading, proposal: row)
    }
}

struct TodayView: View {
    @Environment(AppStore.self) var app
    @Environment(\.cxScrollTail) private var tail
    var openRow: (TodoItem) -> Void
    var quickSchedule: (TodoItem) -> Void
    var clippedSection: Bool
    var expansion: TaskExpansion?
    var closingGroups: [TaskBucket]?
    private let scope = TaskScope.list(.today)
    var body: some View {
        HomeFeed { size in
            TodayStack(viewport: size.height) {
                VStack(alignment: .leading, spacing: PageSpacing.groups) {
                    HomeLeadGroup {
                        MainHeading(title: "今天", viewport: size)
                            .taskAnchor(.header)
                    } content: {
                        todayBlock
                    }
                    investmentBlock
                }
                HStack(spacing: 0) {
                    shortcut("import18", "从思源创建") { app.go(.source) }.cxID("source")
                    Rectangle().fill(Color.muted.opacity(0.21)).frame(width: 1, height: 16)
                        .accessibilityHidden(true)
                    shortcut("gear18", "设置") { app.go(.settings) }.cxID("settings")
                }.padding(.horizontal, size.width <= 360 ? 9 : PageSpacing.homeInset)
                    .visualEffect { [covered = tail] effect, proxy in
                        let top = proxy.frame(in: .named("today.stack")).minY
                        let scrolled = top - proxy.frame(in: .scrollView).minY
                        return effect.offset(y: PageSpacing.shortcutOffset(
                            top: top, row: proxy.size.height, viewport: size.height, covered: covered, scrolled: scrolled))
                    }
            }.coordinateSpace(name: "today.stack")
        }.accessibilityElement(children: .contain).cxID("today.home")
    }
    private func shortcut(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Mark(icon, 17, .action)
                Text(title).cx(14, .medium).foregroundStyle(Color.action)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
    }
    @ViewBuilder private var todayBlock: some View {
        let book = app.workspace
        let sections = closingGroups ?? book.todayPreview(on: app.day)
        let progress = book.progress(scope, day: app.day)
        let count = progress.total - progress.done
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 7) {
                    Text("今日待办").cx(15, .bold).cxID("today.section.title")
                    Spacer()
                    if !app.prefs.hideProgress {
                        Text("已完成").cx(12).foregroundStyle(Color.muted)
                        Text("\(progress.done) / \(progress.total)").cx(13, .semibold).foregroundStyle(Color.action)
                            .monospacedDigit()
                    }
                }.frame(minHeight: 27)
                if !app.prefs.hideProgress {
                    ProgressLine(completed: progress.done, total: progress.total).padding(.top, 10)
                }
            }.taskAnchor(.context)
                .padding(.bottom, count > 0 || !app.prefs.hideProgress ? TaskCardLayout.groupGap : 0)
            if count == 0 && closingGroups == nil {
                Button {
                    app.openList(scope, adding: true)
                } label: {
                    HStack(spacing: 10) {
                        Mark("star13", 18, .solar)
                        Text(progress.done == 0 ? "为今天安排一件事" : "今天的待办已完成").cx(15, .medium)
                            .foregroundStyle(Color.deep)
                        Spacer()
                        Mark("ChevronRight", CXIcon.chevron, .fog)
                    }
                    .frame(minHeight: 62).contentShape(Rectangle())
                }
            }
            VStack(spacing: 0) {
                ForEach(sections) { group in
                    if group.id == "evening" {
                        TonightHeading(count: group.rows.count).padding(.top, 7).makesRoom(for: .heading(group.id))
                            .taskSectionAnchor(group, editingID: app.taskDraft?.id, clipped: clippedSection)
                            .padding(.bottom, TaskCardLayout.groupGap)
                    }
                    ForEach(group.rows) { item in
                        homeTask(item, in: group.id)
                            .taskSlot(item.id, selected: app.taskDraft?.id, expansion: expansion)
                            .id(group.id + "-row:" + item.id)
                    }
                }
                if app.drag?.openingSpace == true { Color.clear.frame(height: LiftState.insertionHeight) }
            }.taskRows(expansion)
            TextLink("全部待办 · \(count) 项") { app.openList(scope) }.cxID("today.all")
        }
    }
    private func homeTask(_ item: TodoItem, in bucket: String) -> some View {
        TaskLine(
            row: item, scope: scope, simple: true, selecting: false, showStar: false, context: "",
            onEdit: { openRow(item) }, onSchedule: { quickSchedule(item) },
            onSelect: {
                app.openList(scope)
                app.isSelecting = true
                app.selection = [item.id]
            }
        )
        .lifted(.task(item.id, bucket), item.title, enabled: app.isRoot && app.tab == .today)
        .frame(minHeight: 45, alignment: .top)
    }
    @ViewBuilder private var investmentBlock: some View {
        let book = app.workspace
        let reviews = book.search("", section: .reviews)
        let protected = app.isLocked && app.prefs.useBiometrics
        HomeGroup {
            HStack {
                Button("投资手记") { app.switchTab(.journal) }.cx(16, .bold).hitArea()
                Spacer()
                TextLink("全部记录") {
                    app.journalFilter = .overview
                    app.search = ""
                    app.go(.allRecords)
                }.cxID("today.records")
            }
            if protected {
                Button {
                    app.protectedRequest = true
                } label: {
                    HStack {
                        Mark("lock", 18, .muted)
                        Text("验证身份查看投资手记").cx(14, .medium).foregroundStyle(Color.muted)
                    }
                    .flexStart().frame(minHeight: 90)
                }
            } else {
                Button {
                    app.period = .month
                    app.switchTab(.journal)
                } label: {
                    HomeReturn().padding(.vertical, 8).contentShape(Rectangle())
                }.cxID("today.return")
            }
        }
        if !protected {
            HomeGroup { recentReviews(reviews, book: book) }
        }
    }
    @ViewBuilder private func recentReviews(_ reviews: [Record], book: Workspace) -> some View {
        Text("最新复盘").cx(16, .bold).frame(minHeight: 34)
        if reviews.isEmpty { NoRows(title: "暂无复盘", icon: "journal") }
        ForEach(Array(reviews.prefix(2).enumerated()), id: \.element.key) { i, entry in
            Button {
                app.presentRecord(entry, among: reviews)
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(entry.headline).cx(14, .bold).lineLimit(1)
                            Spacer(minLength: 1)
                            Text(entry.shortDate).cx(12).monospacedDigit().foregroundStyle(Color.muted).lineLimit(1)
                        }
                        let name = entry.stockId.flatMap { book.company($0)?.visibleName }
                        let line = entry.body?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if let name {
                                Text(name).cx(11, .semibold).foregroundStyle(Color.action)
                                    .lineLimit(1)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.surfaceTint, in: Capsule())
                            }
                            if let snippet = line?.nonempty {
                                Text(snippet).cx(12).foregroundStyle(Color.muted).lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                        }.flexStart()
                    }
                    Mark("ChevronRight", CXIcon.chevron, .fog)
                }.padding(.vertical, 8).frame(minHeight: 59).contentShape(Rectangle())
            }.overlay(alignment: .bottom) { if i == 0 { Rectangle().fill(Color.hair).frame(height: 0.5) } }
                .cxID("today.review.\(i)")
        }
    }
}
struct TaskDirectoryView: View {
    @Environment(AppStore.self) var app
    @State private var folded = Set<Directory>()
    private var day: DayBoundary { app.day }
    private var book: Workspace { app.workspace }
    var body: some View {
        HomeFeed { size in
            HomeLeadGroup {
                MainHeading(title: "待办", viewport: size)
            } content: {
                if !app.prefs.hideProgress {
                    let totals = book.progress(.list(.today), day: day)
                    HStack {
                        Text("今日已完成").cx(13).foregroundStyle(Color.muted).cxID("tasks.progress.title")
                        Spacer()
                        Text("\(totals.done) / \(totals.total)").cx(14, .semibold).foregroundStyle(Color.action)
                            .monospacedDigit()
                    }.frame(minHeight: 27)
                    ProgressLine(completed: totals.done, total: totals.total).padding(.top, 8).padding(.bottom, 18)
                }
                ForEach(TaskList.allCases) { list in
                    Button {
                        app.openList(.list(list))
                    } label: {
                        HStack(spacing: 12) {
                            Mark(list.artwork.0, 20, list.artwork.1)
                            Text(list.heading).cx(16, .medium).foregroundStyle(Color.deep)
                            Spacer()
                            if list == .inbox || list == .today {
                                let count = book.tasks(.list(list), on: day).count
                                if count > 0 { Text("\(count)").cx(13).monospacedDigit().foregroundStyle(Color.muted) }
                            }
                        }.frame(minHeight: 45).contentShape(Rectangle())
                    }.cxID("list." + list.key)
                }
            }
            ForEach(Directory.allCases) { kind in
                HomeGroup { directory(kind) }
            }
        }.accessibilityElement(children: .contain).cxID("task.root")
    }
    private func directory(_ kind: Directory) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    app.catalog = kind
                    app.go(.catalog)
                } label: {
                    HStack(spacing: 5) {
                        Text(kind.rawValue).cx(13, .bold).tracking(0.3).foregroundStyle(Color.sectionHeader)
                        Mark("ChevronRight", CXIcon.chevron, .fog)
                        Spacer()
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.cxID("catalog." + kind.key)
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { folded.toggleValue(kind) }
                } label: {
                    Mark(folded.contains(kind) ? "ChevronRight" : "ChevronDown", 13, .fog)
                        .frame(width: 28, height: 28)
                        .background(Color.haze.opacity(0.7), in: Circle())
                        .frame(width: 45, height: 44, alignment: .trailing).contentShape(Rectangle())
                }.accessibilityLabel((folded.contains(kind) ? "展开" : "收起") + kind.rawValue)
            }
            if !folded.contains(kind) {
                let rows = book.homeGroups(kind)
                ForEach(rows) { group in
                    let anchor = RowAnchor.folder(kind, group.id)
                    HStack(spacing: 0) {
                        Button {
                            app.openList(.directory(kind, group.id))
                        } label: {
                            HStack(spacing: 12) {
                                FolderIcon(kind: kind, item: group)
                                Text(book.directoryLabel(kind, group)).cx(15.5, .medium).foregroundStyle(Color.deep).lineLimit(1)
                                Spacer()
                                let progress = book.progress(.directory(kind, group.id), day: day)
                                if kind == .projects {
                                    Ring(ratio: progress.ratio, size: 17)
                                } else if progress.done < progress.total {
                                    Text("\(progress.total-progress.done)").cx(13).monospacedDigit().foregroundStyle(Color.muted)
                                }
                            }.frame(minHeight: 45).contentShape(Rectangle())
                        }.cxID("folder." + kind.key + "." + group.id)
                    }.folderSwipe(kind, group, active: app.isRoot && app.tab == .tasks)
                        .lifted(anchor, group.name, enabled: app.isRoot && app.tab == .tasks)
                }
            }
        }
    }
}
struct FolderIcon: View {
    let kind: Directory
    let item: GroupItem
    var body: some View {
        if kind == .tags {
            let tint = Color(tag: item.color)
            Circle().fill(tint).frame(width: 13, height: 13)
                .overlay { Circle().stroke(tint.opacity(0.28), lineWidth: 1) }
                .frame(width: 20, height: 20)
        } else {
            Mark(item.icon(kind), 20, kind == .projects ? .sky : .auxiliary)
        }
    }
}
extension Set {
    mutating func toggleValue(_ key: Element) { if contains(key) { remove(key) } else { insert(key) } }
}
extension Record {
    var shortDate: String {
        if displayDate.count < 10 { return displayDate }
        return String(displayDate.prefix(10).suffix(5)).replacingOccurrences(of: "-", with: " / ")
    }
}

struct TaskLine: View {
    @Environment(AppStore.self) var app
    let row: TodoItem
    let scope: TaskScope
    var simple: Bool
    var selecting: Bool
    var showStar: Bool
    var context: String
    var onEdit: () -> Void
    var onSchedule: () -> Void
    var onSelect: () -> Void
    var planLabel: String? = nil
    @State private var offset: CGFloat = 0
    private var selected: Bool { app.selection.contains(row.id) }
    private var canSwipe: Bool {
        let inFront = simple ? (app.isRoot && app.tab == .today) : app.activeScope == scope
        return inFront && !selecting && !app.activePanel && app.taskDraft == nil && app.editor == nil
            && app.drag == nil && !app.assistantOpen && !app.showMenu
    }
    private func toggle() {
        if selecting {
            onSelect()
            return
        }
        app.perform(row.done ? "已恢复待办" : "已移入日志") { w in w.toggle(row.id, now: app.now) }
    }
    var body: some View {
        let deadlineText = simple ? nil : app.workspace.rowDeadline(row, scope: scope)
        let overdue = (row.deadline ?? Int64.max) < app.day.next && !row.done
        let hasSubtitle = !simple && (context.nonempty != nil || deadlineText != nil)
        HStack(spacing: 0) {
            Button(action: toggle) { TaskTick(done: row.done, muted: scope == .list(.logbook)).hitArea() }.padding(.leading, -12)
                .accessibilityLabel((row.done ? "重开" : "完成") + row.title).cxID(
                    (simple ? "home." : "") + "check." + row.id)
            Button(action: selecting ? onSelect : onEdit) {
                HStack(spacing: 4) {
                    if let planLabel {
                        Text(planLabel).cx(12, .medium).monospacedDigit()
                            .foregroundStyle(Color.action).lineLimit(2).minimumScaleFactor(0.8)
                            .multilineTextAlignment(.leading).layoutPriority(1).padding(.trailing, 5)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(row.title).cx(15).foregroundStyle(row.done ? Color.fog : Color.ink).strikethrough(
                                row.done
                            ).lineLimit(1)
                            if !app.workspace.subitems(of: row.id).isEmpty { Mark("list13", 14, .fog) }
                            if row.repeatRule != nil { Mark("repeat19", 14, .fog) }
                            if row.reminder != nil { Mark("bell19", 13, .fog) }
                        }
                        if hasSubtitle {
                            HStack(spacing: 6) {
                                if let text = context.nonempty {
                                    Text(text).cx(11).foregroundStyle(Color.fog).lineLimit(1)
                                }
                                if let deadlineText {
                                    HStack(spacing: 3) {
                                        Mark("flag13", 11, overdue ? .danger : .fog)
                                        Text(deadlineText).cx(11, overdue ? .medium : .regular).monospacedDigit()
                                            .foregroundStyle(overdue ? Color.danger : Color.fog)
                                    }.lineLimit(1)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 2)
                    if selecting {
                        ZStack {
                            Circle().strokeBorder(selected ? Color.sky : Color.faint, lineWidth: 1.6)
                            if selected { Circle().fill(Color.sky).padding(4) }
                        }.frame(width: 22, height: 22)
                    } else if !simple && !showStar {
                        ForEach(Array((row.tags ?? []).prefix(3)), id: \.self) { id in
                            if let item = app.workspace.group(.tags, id: id) {
                                Circle().fill(Color(tag: item.color)).frame(width: 7, height: 7)
                            }
                        }
                        if overdue { Mark("flag13", 15, .danger) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).frame(
                    minHeight: hasSubtitle ? 56 : 45
                ).contentShape(Rectangle())
            }.cxID((simple ? "home." : "") + "task." + row.id)
            if showStar && !selecting && !row.done && !app.day.contains(row.startDate) {
                IconTap("starOutline", "添加到今天", size: 17, color: .faint) {
                    app.perform("已安排在今天") { w in
                        try w.batch([row.id]) {
                            $0.startDate = app.day.start
                            $0.someday = false
                        }
                    }
                }
            }
        }.padding(.trailing, simple ? 0 : 3)
            .background {
                if selecting && selected {
                    let shape = RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
                    shape.fill(Color.sky.opacity(0.11))
                        .overlay { shape.stroke(Color.borderAccent, lineWidth: 0.8) }
                        .padding(.horizontal, -10)
                }
            }
            .offset(x: offset)
            .background(alignment: offset > 0 ? .leading : .trailing) {
                if offset != 0 { Mark(offset > 0 ? "date" : "multi18", 19).opacity(min(1, abs(offset) / 42)) }
            }
            .background {
                TouchReader(
                    active: canSwipe, onSlide: { dx in offset = max(-84, min(84, dx * 0.72)) },
                    onRelease: { dx in
                        withAnimation(.snappy(duration: 0.19)) { offset = 0 }
                        if dx > 52 { onSchedule() } else if dx < -52 { onSelect() }
                    })
            }
            .onChange(of: canSwipe) { _, value in if !value { offset = 0 } }
            .accessibilityAction(named: "选择时间") { onSchedule() }
            .accessibilityAction(named: "多选") { onSelect() }
    }
}

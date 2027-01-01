import SwiftUI

extension TaskList {
    var heading: String { rawValue }
    var artwork: (String, Color) {
        switch self {
        case .inbox: return ("box", Color.action)
        case .today: return ("star13", .solar)
        case .upcoming: return ("date", .danger)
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
        case .areas:
            if let glyph = assistantGlyph, let icon = ["房子":"house", "公文包":"bag", "书本":"book", "星星":"star13"][glyph] {
                return icon
            }
            return name == "生活" || name == "家庭" ? "house" : "folder"
        case .tags: return "tag"
        }
    }
    var directoryTint: Color { color == nil ? .muted : Color(tag: color) }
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
        case "onhold": return .warn
        case "completed": return Color.auxiliary
        case "canceled": return .fog
        default: return .sky
        }
    }
}
extension Workspace {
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
        .geometryGroup()
    }
}

struct TodayView: View {
    @Environment(AppStore.self) var app
    var complete: (TodoItem) -> Void
    var openRow: (TodoItem) -> Void
    var quickSchedule: (TodoItem) -> Void
    var clippedSection: Bool
    var expansion: TaskExpansion?
    var closingGroups: [TaskBucket]?
    private let scope = TaskScope.list(.today)
    var body: some View {
        HomeFeed(title: "今天") {
            InvestmentOverview(home: true)
            ShortcutReviewLink()
            HomeGroup(topInset: 6, bottomInset: 9) { todayBlock }
            if !app.isLocked || !app.prefs.useBiometrics {
                investmentBlock
            }
        }.accessibilityElement(children: .contain).cxID("today.home")
    }
    @ViewBuilder private var todayBlock: some View {
        let sections = closingGroups ?? app.todayPreview()
        let editingID = app.taskDraft?.id
        let progress = app.taskProgress(scope)
        let count = progress.total - progress.done
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        title(progress.done, progress.total)
                        Spacer(minLength: 1)
                        todayLink(progress.total)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        title(progress.done, progress.total)
                        todayLink(progress.total)
                    }
                }
                if !app.prefs.hideProgress {
                    ProgressLine(completed: progress.done, total: progress.total)
                }
            }.taskAnchor(.context, when: editingID != nil).padding(.bottom, 6)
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
                            .taskSectionAnchor(group, editingID: editingID, clipped: clippedSection)
                            .padding(.bottom, TaskCardLayout.groupGap)
                    }
                    TaskRowStack(lazy: group.rows.count > 16) {
                        ForEach(TaskSlots(group: group, showDone: false)) { slot in
                            if let item = slot.row {
                                homeTask(item, in: group.id)
                                    .overlay(alignment: .bottom) {
                                        if slot.nextID != nil && slot.nextID != expansion?.id {
                                            Rectangle().fill(Color.hair.opacity(0.7)).frame(height: 0.5).padding(.leading, 34)
                                        }
                                    }
                                    .taskSlot(item.id, selected: editingID, expansion: expansion)
                            }
                        }
                    }
                }
                if app.drag?.openingSpace == true { Color.clear.frame(height: LiftState.insertionHeight) }
            }.taskRows(expansion, editing: editingID != nil)
        }
    }
    private func title(_ done: Int, _ total: Int) -> some View {
        HStack(spacing: 6) {
            Text("今日待办").cx(15, .semibold).cxID("today.section.title")
            if !app.prefs.hideProgress {
                StatusTag(text: "\(done) / \(total)").financialDigits()
            }
        }.accessibilityElement(children: .contain)
    }
    private func todayLink(_ total: Int) -> some View {
        TextLink("查看今天全部 \(total) 项") { app.openList(scope) }.cxID("today.all")
    }
    private func homeTask(_ item: TodoItem, in bucket: String) -> some View {
        TaskLine(
            row: item, scope: scope, simple: true, selecting: false, showStar: false, context: app.workspace.taskGroup(item),
            onEdit: { openRow(item) }, onSchedule: { quickSchedule(item) },
            onSelect: {
                app.openList(scope)
                app.isSelecting = true
                app.selection = [item.id]
            }, onComplete: complete
        )
        .lifted(.task(item.id, bucket), item.title, enabled: app.isRoot && app.tab == .today)
        .frame(minHeight: 45, alignment: .top)
    }
    @ViewBuilder private var investmentBlock: some View {
        let book = app.workspace
        let reviews = book.search("", section: .reviews)
        HomeGroup(topInset: 7, bottomInset: 8) { recentReviews(reviews, book: book) }
        let stocks = book.companies(.holding)
        if !stocks.isEmpty {
            HomeGroup(topInset: 7, bottomInset: 8) {
                HStack {
                    Text("跟踪中").cx(15, .semibold)
                    Spacer()
                    TextLink("投资手记") {
                        app.holding = .holding
                        app.switchTab(.journal)
                    }
                }
                ForEach(stocks.prefix(3)) { stock in
                    CompanyLink(stock: stock) { app.openCompany(stock.id) }
                }
            }
        }
    }
    @ViewBuilder private func recentReviews(_ reviews: [Record], book: Workspace) -> some View {
        HStack {
            Text("最新复盘").cx(15, .semibold)
            Spacer()
            TextLink("全部记录") {
                app.journalFilter = .overview
                app.search = ""
                app.go(.allRecords)
            }.cxID("today.records")
        }
        if reviews.isEmpty { NoRows(title: "暂无复盘", icon: "journal") }
        ForEach(Array(reviews.prefix(2).enumerated()), id: \.element.key) { i, entry in
            Button {
                app.presentRecord(entry, among: reviews)
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(app.visibleHeadline(entry)).cx(14, .bold).lineLimit(1)
                            Spacer(minLength: 1)
                            Text(entry.shortDate).cx(12).monospacedDigit().foregroundStyle(Color.muted).lineLimit(1)
                        }
                        let name = entry.stockId.flatMap { book.company($0)?.visibleName }
                        let line = app.isLocked && entry.isReportReview
                            ? "报告内容已隐藏"
                            : entry.body?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if let name {
                                Text(name).cx(11, .semibold).foregroundStyle(Color.inkSecondary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.surfaceSoft, in: Capsule())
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

private struct TaskDirectoryLabel: View {
    let list: TaskList
    let count: Int
    @ScaledMetric(relativeTo: .body) private var symbolSize: CGFloat = CXIcon.row

    // Keep the widest outline inside the project ring column as text grows.
    @ViewBuilder private var icon: some View {
        let (name, tint) = list.artwork
        let size = min(18.5, max(16, symbolSize))
        // The tray and star carry their weight low, the calendar in its top bar.
        switch list {
        case .inbox:
            Mark(name, size - 0.5, tint).offset(y: -0.5)
        case .today:
            Mark(name, size + 1, tint).offset(y: -0.5)
        case .upcoming:
            Mark(name, size, tint).offset(y: 0.5)
        case .anytime:
            Mark(name, size - 0.5, tint)
        case .someday:
            // Enlarging the inset template would also thicken its stroke.
            Image(systemName: "archivebox")
                .font(.system(size: size, weight: .light))
                .foregroundStyle(tint).accessibilityHidden(true)
        case .logbook:
            Mark(name, size, tint)
        }
    }

    var body: some View {
        let title = Text(list.heading).cx(15.5).foregroundStyle(Color.ink)
        HStack(spacing: 12) {
            icon.frame(width: 22, height: 22)
            if count > 0 {
                let number = Text("\(count)").cx(13).financialDigits().foregroundStyle(Color.muted)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        title.fixedSize()
                        Spacer(minLength: 8)
                        number.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        number
                    }.flexStart()
                }
            } else {
                title.flexStart()
            }
            Mark("ChevronRight", CXIcon.chevron, .muted)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 46)
        .contentShape(Rectangle())
    }
}

struct TaskDirectoryView: View {
    @Environment(AppStore.self) var app
    @State private var folded = Set<Directory>()
    private var book: Workspace { app.workspace }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.cxReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let totals = app.taskProgress(.list(.today))
        let hint = app.prefs.hideProgress ? "列表与项目" : "今日已完成 \(totals.done) / \(totals.total)"
        HomeFeed(title: "待办", hint: hint) {
            if !app.prefs.hideProgress {
                progressHero(totals)
            }
            ShortcutReviewLink()
            HomeGroup(topInset: 5, bottomInset: 5) {
                ForEach(TaskList.allCases) { list in
                    Button { app.openList(.list(list)) } label: {
                        TaskDirectoryLabel(list: list, count: remainingCount(list))
                    }.cxID("list." + list.key)
                    if list != .logbook { Divider() }
                }
            }
            ForEach(Directory.allCases) { kind in
                HomeGroup(topInset: 5, bottomInset: 5) { directory(kind) }
            }
        }.accessibilityElement(children: .contain).cxID("task.root")
    }

    private func remainingCount(_ list: TaskList) -> Int {
        guard list == .inbox || list == .today else { return 0 }
        let result = app.taskProgress(.list(list))
        return result.total - result.done
    }

    private func progressHero(_ totals: (done: Int, total: Int, ratio: Double)) -> some View {
        let isObsidian = !opaque && scheme == .light && Appearance.shared.theme == .softMonolith
        let ink = HeroInk(solid: opaque, obsidian: isObsidian)
        let rows = app.pageBuckets(.list(.today), filter: nil, adding: nil)
        let evening = rows.first { $0.id == "evening" }?.rows.count ?? 0
        let overdue = rows.flatMap(\.rows).filter { TaskDeadline($0.deadline, day: app.day, now: app.now)?.overdue == true }.count
        let percent = Int((totals.ratio * 100).rounded())
        return AirHeroCard {
            HStack {
                Text("今日进度").cx(13).foregroundStyle(ink.secondary).cxID("tasks.progress.title")
                Spacer()
                StatusTag(text: "\(totals.done) / \(totals.total) 已完成", tint: ink.secondary, background: ink.control)
                    .financialDigits()
            }
            Text("\(percent)%").cx(30, .light).tracking(-0.9).financialDigits()
                .foregroundStyle(ink.primary).padding(.vertical, 4)
            ProgressLine(completed: totals.done, total: totals.total, track: ink.separator,
                         fill: isObsidian ? ink.primary : .action)
            let remaining = Text("剩余 \(totals.total - totals.done) 项  ·  今晚 \(evening) 项")
                .cx(12).foregroundStyle(ink.secondary)
            let flag = StatusTag(text: "逾期 \(overdue) 项", tint: ink.alertFg, background: ink.alertBg)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    remaining.fixedSize()
                    if overdue > 0 { flag.fixedSize() }
                }
                VStack(alignment: .leading, spacing: 4) {
                    remaining.fixedSize(horizontal: false, vertical: true)
                    if overdue > 0 { flag }
                }
            }.financialDigits().padding(.top, 9)
        }.accessibilityElement(children: .contain).cxID("tasks.hero")
    }

    private func directory(_ kind: Directory) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    app.catalog = kind
                    app.go(.catalog)
                } label: {
                    HStack(spacing: 5) {
                        Text(kind == .projects ? "项目（进行中）" : kind.rawValue).cx(13, .semibold).tracking(0.3).foregroundStyle(Color.sectionHeader)
                        Mark("ChevronRight", CXIcon.chevron, .fog)
                        Spacer()
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.cxID("catalog." + kind.key)
                Button {
                    withAnimation(reduced ? nil : LayoMotion.containerLayout) { folded.toggleValue(kind) }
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
                    Divider()
                    let anchor = RowAnchor.folder(kind, group.id)
                    HStack(spacing: 0) {
                        Button {
                            app.openList(.directory(kind, group.id))
                        } label: {
                            let progress = app.taskProgress(.directory(kind, group.id))
                            HStack(spacing: 12) {
                                if kind == .projects && group.assistantGlyph?.nonempty == nil {
                                    Ring(ratio: progress.ratio, size: 22)
                                } else {
                                    FolderIcon(kind: kind, item: group)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.directoryLabel(kind, group)).cx(15.5, .medium).foregroundStyle(Color.ink)
                                        .lineLimit(2).multilineTextAlignment(.leading)
                                    if kind == .projects, let detail = TaskDeadline(group.deadline, day: app.day, now: app.now) {
                                        Text(detail.label).cx(12).monospacedDigit()
                                            .foregroundStyle(detail.overdue ? Color.danger : Color.muted)
                                    }
                                }.padding(.vertical, 7)
                                Spacer()
                                if progress.done < progress.total {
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
            Mark(item.icon(kind), 20, kind == .projects ? .sky : item.directoryTint)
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

// Compare only display inputs. Button actions, gesture state, completion
// callbacks and accessibility actions remain on the live TaskLine.
private struct TaskLineLabel: View, Equatable {
    let title: String
    let context: String?
    let due: TaskDeadline?
    let completed: Bool
    let hasSubitems: Bool
    let repeats: Bool
    let reminder: Bool
    let evening: Bool
    let planLabel: String?
    let large: Bool

    var body: some View {
        let hasSubtitle = context != nil || due != nil || evening
        let overdue = due?.overdue == true
        let text = Text(title).cx(15).foregroundStyle(completed ? Color.fog : Color.ink)
            .strikethrough(completed).lineLimit(large ? 3 : 1)
        if planLabel == nil && !hasSubtitle && !hasSubitems && !repeats && !reminder {
            // The common title needs the same 4 pt stack gap and 2 pt minimum
            // spacer, with no second layout pass to distribute the slack.
            text.padding(.trailing, 6)
                .frame(maxWidth: .infinity, minHeight: 45, alignment: .leading)
                .contentShape(Rectangle())
        } else {
            HStack(spacing: 4) {
                if let planLabel {
                    Text(planLabel).cx(12, .medium).monospacedDigit()
                        .foregroundStyle(Color.action).lineLimit(2).minimumScaleFactor(0.8)
                        .multilineTextAlignment(.leading).layoutPriority(1).padding(.trailing, 5)
                }
                if !hasSubtitle && !hasSubitems && !repeats && !reminder {
                    // Keep the same outer spacing, title styling and hit area.
                    // A lone title needs neither a subtitle stack nor an icon row.
                    text
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            text
                            if hasSubitems { Mark("list13", 14, .fog) }
                            if repeats { Mark("repeat19", 14, .fog) }
                            if reminder { Mark("bell19", 13, .fog) }
                        }
                        if hasSubtitle {
                            let layout = large
                                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                : AnyLayout(HStackLayout(spacing: 6))
                            layout {
                                if let due {
                                    HStack(spacing: 3) {
                                        if overdue { Mark("flag13", 11, .danger) }
                                        Text(due.label).cx(11, overdue ? .medium : .regular).monospacedDigit()
                                            .foregroundStyle(overdue ? Color.danger : Color.muted)
                                    }.lineLimit(2).layoutPriority(1)
                                } else if evening {
                                    Text("18:00").cx(11).monospacedDigit().foregroundStyle(Color.muted)
                                }
                                if let text = context {
                                    Text(text).cx(11).foregroundStyle(Color.muted)
                                        .lineLimit(large ? 3 : 1)
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 2)
            }.frame(maxWidth: .infinity, alignment: .leading).frame(
                minHeight: hasSubtitle ? 56 : 45
            ).contentShape(Rectangle())
        }
    }
}

struct TaskLineStatus: Equatable {
    let completed: Bool
    let hasSubitems: Bool
}

// Keep one horizontal recognizer per page. A row publishes only the bounds of
// its title button, never the checkbox, star or selection affordance.
private struct TaskSlideArea {
    let bounds: Anchor<CGRect>
    let slide: (CGFloat) -> Void
    let release: (CGFloat) -> Void
}

private enum TaskSlideAreas: PreferenceKey {
    typealias Value = [UUID: TaskSlideArea]
    static var defaultValue: Value { [:] }
    static func reduce(value: inout Value, nextValue: () -> Value) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

// No view invalidation when an ordinary tap or a vertical pan is considered.
// Keep the original mounted row across motion, even as its title moves.
private final class TaskSlideRoute {
    private var target: UUID?
    private var sliding = false

    func begin(_ point: CGPoint, frames: [UUID: CGRect]) -> Bool {
        guard !sliding else { return false }
        target = nil
        guard point.x >= 28 else { return false }
        for (id, frame) in frames where frame.contains(point) {
            // Overlapping titles during a transition cannot pick a unique task.
            guard target == nil else { target = nil; return false }
            target = id
        }
        return target != nil
    }
    func move() -> UUID? {
        sliding = target != nil
        return target
    }
    func end() -> UUID? {
        defer { target = nil; sliding = false }
        return target
    }
    func cancel() -> UUID? {
        let moved = sliding
        let id = end()
        return moved ? id : nil
    }
}

private struct TaskSlideReader: View {
    let areas: TaskSlideAreas.Value
    @State private var route = TaskSlideRoute()

    var body: some View {
        GeometryReader { page in
            let viewport = page.frame(in: .global)
            let frames = areas.mapValues { area in
                page[area.bounds].offsetBy(dx: viewport.minX, dy: viewport.minY).intersection(viewport)
            }
            TouchReader(
                onSlide: { dx in
                    if let id = route.move() { areas[id]?.slide(dx) }
                },
                onRelease: { dx in
                    if let id = route.end() { areas[id]?.release(dx) }
                },
                acceptsSlide: { point in route.begin(point, frames: frames) })
                .frame(width: page.size.width, height: page.size.height)
        }.allowsHitTesting(false).accessibilityHidden(true)
            .onDisappear {
                if let id = route.cancel() { areas[id]?.release(0) }
            }
    }
}

// Navigation already hides covered pages from touch and VoiceOver. A
// window gesture recognizer also needs explicit deactivation. Own that
// subscription once, without rebuilding every mounted row during a pop.
private struct TaskSlideOutlet: ViewModifier {
    @Environment(\.cxActivePage) private var active
    func body(content: Content) -> some View {
        content.backgroundPreferenceValue(TaskSlideAreas.self) { areas in
            if active && !areas.isEmpty { TaskSlideReader(areas: areas) }
        }
    }
}

extension View {
    func routeTaskSlides() -> some View { modifier(TaskSlideOutlet()) }
}

struct TaskLine: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var motionReduced
    @Environment(AppStore.self) var app
    let row: TodoItem
    let scope: TaskScope
    var simple: Bool
    var selecting: Bool
    var showStar: Bool
    var context: String
    var onEdit: () -> Void
    var onSchedule: (() -> Void)?
    var onSelect: (() -> Void)?
    var planLabel: String? = nil
    var onComplete: ((TodoItem) -> Void)? = nil
    var status: TaskLineStatus? = nil
    @State private var offset: CGFloat = 0
    @State private var slideID = UUID()
    private var selected: Bool { app.selection.contains(row.id) }
    private var canSwipe: Bool {
        // Standalone previews use the root tab. A detail page routes its
        // entire set of title frames through its own active-page outlet.
        let available = !simple || (app.isRoot && app.tab == .today)
        return available && onSchedule != nil && onSelect != nil && !selecting && !app.activePanel && app.taskDraft == nil && app.editor == nil
            && app.drag == nil && !app.assistantOpen && !app.showMenu
    }
    private func toggle() {
        guard !selecting, !app.isSelecting else { return }
        if let onComplete { onComplete(row); return }
        app.perform(row.done ? "已恢复待办" : "已移入日志") { w in w.toggle(row.id, now: app.now) }
    }
    var body: some View {
        #if DEBUG && targetEnvironment(simulator)
            let _ = TaskTimingProbe.active?.rowBody(scope: scope, simple: simple)
        #endif
        let due = scope == .list(.logbook) || row.done || row.deadline == nil ? nil
            : TaskDeadline(row.deadline, day: app.day, now: app.now)
        let overdue = due?.overdue == true
        let swipeEnabled = canSwipe
        let completed = status?.completed ?? (onComplete == nil ? row.done : app.isCompleted(row))
        let hasSubitems = status?.hasSubitems ?? app.hasSubitems(row.id)
        HStack(spacing: 0) {
            Button(action: toggle) {
                TaskTick(done: completed, muted: completed, overdue: overdue).hitArea()
            }
            .padding(.leading, -12)
            .opacity(selecting ? 0.38 : 1)
            .disabled(selecting).allowsHitTesting(!selecting)
            .accessibilityLabel((selecting ? "完成状态，" : (completed ? "重开" : "完成")) + row.title)
            .accessibilityValue(completed ? "已完成" : "未完成")
            .cxID((simple ? "home." : "") + "check." + row.id)
            Button { if !selecting { onEdit() } } label: {
                TaskLineLabel(title: row.title, context: context.nonempty, due: due, completed: completed,
                              hasSubitems: hasSubitems, repeats: row.repeatRule != nil,
                              reminder: row.reminder != nil, evening: simple && row.startDate == app.day.eveningStart,
                              planLabel: planLabel, large: typeSize.isAccessibilitySize).equatable()
            }
            .disabled(selecting).allowsHitTesting(!selecting)
            .accessibilityHint(selecting ? "在右侧圆钮选择" : "编辑待办")
            .cxID((simple ? "home." : "") + "task." + row.id)
            // Put the non-swipe commands on the focusable task button.
            // The surrounding row owns the independent reorder actions.
            .accessibilityActions {
                if swipeEnabled, let onSchedule { Button("选择时间", action: onSchedule) }
                if swipeEnabled, let onSelect { Button("多选", action: onSelect) }
            }
            .anchorPreference(key: TaskSlideAreas.self, value: .bounds) { bounds in
                guard swipeEnabled else { return [:] }
                return [slideID: TaskSlideArea(
                    bounds: bounds, slide: { dx in offset = max(-84, min(84, dx * 0.72)) },
                    release: { dx in
                        withAnimation(motionReduced ? nil : LayoMotion.gestureSettle) { offset = 0 }
                        if dx > 52 { onSchedule?() } else if dx < -52 { onSelect?() }
                    })]
            }
            // Keep the same trailing slot in both modes so long text never reflows on entry.
            if !simple {
                ZStack(alignment: .trailing) {
                    if selecting, let onSelect {
                        Button(action: onSelect) {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 23, weight: .medium))
                                .foregroundStyle(selected ? Color.action : Color.borderInput)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel((selected ? "取消选择" : "选择") + row.title)
                        .accessibilityValue(selected ? "已选中" : "未选中")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .cxID("selection.row." + row.id)
                    } else if showStar {
                        if !row.done && !app.day.contains(row.startDate) { addToToday }
                    } else if overdue || row.tags?.isEmpty == false {
                        HStack(spacing: 2) {
                            ForEach(Array((row.tags ?? []).prefix(3)), id: \.self) { id in
                                if let item = app.workspace.group(.tags, id: id) {
                                    Circle().fill(Color(tag: item.color)).frame(width: 7, height: 7)
                                }
                            }
                            if overdue { Mark("flag13", 15, .danger) }
                        }.allowsHitTesting(false)
                    }
                }
                .frame(width: 44, height: 44, alignment: .trailing)
            } else if showStar && !row.done && !app.day.contains(row.startDate) {
                addToToday
            }
        }.padding(.trailing, simple ? 0 : 3)
            .background {
                if selecting && selected {
                    RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
                        .fill(Color.action.opacity(0.11))
                        .padding(.horizontal, -10)
                }
            }
            .offset(x: offset)
            .background(alignment: offset > 0 ? .leading : .trailing) {
                if offset != 0 { Mark(offset > 0 ? "date" : "multi18", 19).opacity(min(1, abs(offset) / 42)) }
            }
            .onChange(of: swipeEnabled) { _, value in if !value { offset = 0 } }
            .accessibilityElement(children: .contain)
            .geometryGroup()
    }

    private var addToToday: some View {
        IconTap("starOutline", "添加到今天", size: 17, color: .faint) {
            app.perform("已安排在今天") { w in
                try w.batch([row.id]) {
                    $0.startDate = app.day.start
                    $0.someday = false
                }
            }
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
// TASK_TIMING_FIXTURE_BEGIN
import Darwin
import UIKit

// Only the isolated synthetic UI archive enables these hooks. No task text,
// identifiers, simulator metadata or raw application logs leave the fixture.
extension Workspace {
    mutating func prepareTaskRows(on day: DayBoundary) {
        var p = GroupItem(id: "load", name: "分组样本", order: 0, status: "active")
        p.headings = (0..<12).map { .init(id: "h\($0)", title: "分组 \($0)", order: $0) }
        sample.things.projects = [p]
        sample.things.tasks = []
        local.displayOrders = [:]
        local.completions = [:]
        local.tasks = []
        for (key, count) in [("inbox", 120), ("today", 120), ("log", 60), ("project", 240)] {
            for i in 0..<count {
                var row = TodoItem(id: "\(key)-\(i)", title: "样本 \(key) \(i)",
                                   status: key == "log" ? "done" : "todo", order: i)
                if key == "project" {
                    row.projectId = p.id
                    row.headingId = "h\(i / 20)"
                }
                if key == "today" { row.startDate = day.start }
                if key == "log" { row.completedDate = day.start - Int64(i) * 1000 }
                local.tasks.append(row)
            }
        }
    }
}

@MainActor
final class TaskTimingProbe: NSObject {
    static private(set) var active: TaskTimingProbe?
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("task-timing-52.txt")
    private var observer: CFRunLoopObserver?
    private var link: CADisplayLink?
    private var event = ""
    private var serial = 0
    private var started = 0.0, busy = 0.0, peak = 0.0, first = 0.0
    private var startCPU = 0.0, busyCPU = 0.0, firstCPU = 0.0, peakCPU = 0.0
    private var rowStart = 0.0
    private var slideReaders = 0
    private var ready = false
    private var rows = 0, firstRows = 0, slow = 0
    private var records = ""

    // Elapsed wall time includes descheduling on a shared simulator host.
    // Sample the same main thread at both ends of each measured interval.
    private func threadSeconds() -> Double {
        var value = timespec()
        guard clock_gettime(CLOCK_THREAD_CPUTIME_ID, &value) == 0 else { return -1 }
        return Double(value.tv_sec) + Double(value.tv_nsec) * 1e-9
    }

    private func activeSlideReaders() -> Int {
        var count = 0
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows where !window.isHidden {
                for case let pan as UIPanGestureRecognizer in window.gestureRecognizers ?? [] {
                    if pan.isEnabled, let reader = pan.delegate as? TouchSensor,
                       reader.handler?.onSlide != nil { count += 1 }
                }
            }
        }
        return count
    }

    static func start() {
        let probe = TaskTimingProbe()
        active = probe
        try? Data().write(to: probe.file)
        let flags = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.afterWaiting.rawValue
        probe.observer = CFRunLoopObserverCreateWithHandler(nil, flags, true, CFIndex.max - 1) { _, activity in
            MainActor.assumeIsolated { TaskTimingProbe.active?.observe(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), probe.observer, .commonModes)
    }
    func begin(scope: TaskScope) {
        if case .list(let list) = scope { begin(list.key) } else { begin("project") }
    }
    func begin(_ target: String) {
        finish()
        event = target
        serial += 1
        started = CACurrentMediaTime()
        busy = started
        startCPU = threadSeconds()
        busyCPU = startCPU
        firstCPU = 0
        peakCPU = 0
        rowStart = 0
        slideReaders = 0
        peak = 0
        first = 0
        rows = 0
        firstRows = 0
        slow = 0
        ready = false
        let frame = CADisplayLink(target: self, selector: #selector(display))
        link = frame
        frame.add(to: .main, forMode: .common)
    }
    func rowBody(scope: TaskScope, simple: Bool) {
        guard !simple, !event.isEmpty else { return }
        let destination: String
        if case .list(let list) = scope { destination = list.key } else { destination = "project" }
        if event == destination || event == "update" {
            if rows == 0 { rowStart = CACurrentMediaTime() - started }
            rows += 1
        }
    }
    private func observe(_ activity: CFRunLoopActivity) {
        guard !event.isEmpty else { return }
        let t = CACurrentMediaTime()
        if activity == .afterWaiting {
            busy = t
            busyCPU = threadSeconds()
        } else if busy > 0 {
            let elapsed = t - busy
            if elapsed > peak {
                peak = elapsed
                peakCPU = threadSeconds() - busyCPU
            }
            if elapsed >= 0.250 { slow += 1 }
            busy = 0
            if rows > 0 || event == "back" || event == "update" { ready = true }
        }
    }
    // Proxy for presentation: first display-link callback after a main-loop
    // commit opportunity with a row body. This is not a device frame trace.
    @objc private func display() {
        guard ready, first == 0 else { return }
        first = CACurrentMediaTime() - started
        firstCPU = threadSeconds() - startCPU
        firstRows = rows
        slideReaders = activeSlideReaders()
        link?.invalidate()
        link = nil
        let expected = serial
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            if let self, self.serial == expected { self.finish() }
        }
    }
    private func finish() {
        guard !event.isEmpty else { return }
        link?.invalidate()
        link = nil
        records += "\(event) \(Int(first * 1e6)) \(Int(peak * 1e6)) \(slow) \(firstRows) \(rows)"
        records += " \(Int(rowStart * 1e6)) \(Int(firstCPU * 1e6)) \(Int(peakCPU * 1e6)) \(slideReaders)\n"
        event = ""
        try? Data(records.utf8).write(to: file, options: .atomic)
    }
}
// TASK_TIMING_FIXTURE_END
#endif

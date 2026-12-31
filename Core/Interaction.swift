import Foundation

#if canImport(CoreGraphics)
    import CoreGraphics
#endif

enum ToolbarMetrics {
    static let diameter: CGFloat = 44
    static let brandHeight: CGFloat = 22
}

// The official 671×744 SVG includes transparent margins. Derive the layout
// size from the path's outermost nodes so the requested height is visible ink.
enum BrandMarkGeometry {
    static let pathHeight: CGFloat = 672.34
    static let pathWidth: CGFloat = 598.77

    static func canvas(for height: CGFloat) -> CGSize {
        let scale = height / pathHeight
        return CGSize(width: 671 * scale, height: 744 * scale)
    }
}

/// Coordinates are relative to the safe area. Only the scroll view supplies
/// displacement. There is no second, independently animated or snapped position.
struct RootHeaderMetrics: Equatable {
    static let travel: CGFloat = 64
    static let topInset: CGFloat = 16
    static let expandedDiameter: CGFloat = 56
    static let expandedMarkHeight: CGFloat = 32
    private static let gap: CGFloat = 8

    let progress: CGFloat
    private let extra: CGFloat

    static func offset(_ y: CGFloat) -> CGFloat { min(travel, max(0, y)) }

    init(offset: CGFloat, textScale: CGFloat = 1) {
        progress = Self.offset(offset) / Self.travel
        // Same chrome cap as ReadingSize. Reserve extra line spacing once,
        // independent of sync state and the current scroll position.
        extra = max(0, min(1.35, textScale) - 1) * 24
    }

    var diameter: CGFloat {
        Self.expandedDiameter + (ToolbarMetrics.diameter - Self.expandedDiameter) * progress
    }
    var markHeight: CGFloat {
        Self.expandedMarkHeight + (ToolbarMetrics.brandHeight - Self.expandedMarkHeight) * progress
    }
    var axis: CGFloat { Self.topInset + diameter / 2 }
    var titleSize: CGFloat { 30 - 6 * progress }
    var subtitleOpacity: Double { Double(max(0, 1 - 2 * progress)) }

    // 106 → 72pt at standard size. Keep both scroll insets constant and
    // compensate only the moving cards, so the first card clears the logo
    // at 64pt and the last card still ends exactly at the dock's clearance.
    var expandedHeight: CGFloat { Self.topInset + Self.expandedDiameter / 2 + 34 + extra + 28 }
    // Keep the extra space through the fade. Interpolating it away early
    // pushes a 44pt healthy-state target into the large title mid-scroll.
    private var compactHeight: CGFloat { Self.topInset + ToolbarMetrics.diameter + 12 + extra }
    var compensation: CGFloat { Self.travel - (expandedHeight - compactHeight) }
    var cardTranslation: CGFloat { compensation * progress }
    var height: CGFloat { expandedHeight - Self.travel * progress + cardTranslation }
    var fadeHeight: CGFloat { 14 - 6 * progress }

    /// The measured text, status and button use the same origin. A single
    /// status control first clears the summary, then closes the horizontal gap.
    func labels(width: CGFloat, title: CGSize, subtitle: CGSize, status: CGSize?, persistent: Bool)
        -> (title: CGRect, subtitle: CGRect, status: CGRect?)
    {
        let room = max(0, width - Self.expandedDiameter - Self.gap)
        let badgeWidth = min(status?.width ?? 0, room * 0.4)
        let budget = max(0, room - (status == nil ? 0 : badgeWidth + Self.gap))
        let titleWidth = min(title.width, budget * titleSize / 30)
        let subtitleWidth = min(subtitle.width, budget)
        let distance = 34 + extra
        let summaryY = axis + distance - 6 * progress
        let badgeHeight = status?.height ?? 0
        let targetY = persistent ? summaryY : min(summaryY, height - badgeHeight / 2)
        let rowY = max(targetY, axis + (title.height + subtitle.height) / 2 + 1)
        let titleFrame = CGRect(x: 0, y: axis - title.height / 2, width: titleWidth, height: title.height)
        let subtitleFrame = CGRect(x: 0, y: rowY - subtitle.height / 2, width: subtitleWidth, height: subtitle.height)
        guard status != nil else { return (titleFrame, subtitleFrame, nil) }

        let rise = persistent ? min(1, progress / 0.40) : 0
        let slide = persistent ? min(1, max(0, (progress - 0.40) / 0.14)) : 0
        let start = max(titleWidth, subtitleWidth)
        let x = start + (titleWidth - start) * slide + Self.gap
        let y = persistent ? axis + distance * (1 - rise) : targetY
        let badgeFrame = CGRect(x: x, y: y - badgeHeight / 2, width: badgeWidth, height: badgeHeight)
        return (titleFrame, subtitleFrame, badgeFrame)
    }
}

extension HomeSyncStatus {
    var isPendingCaption: Bool {
        switch self {
        case .paused, .pending, .syncing, .waiting: return true
        case .conflict, .problem, .synced: return false
        }
    }

    /// A new fault always wins. Only successful completion may briefly retain P2.
    static func caption(for status: Self?, retaining previous: Self?) -> Self? {
        if case .synced? = status, let previous, previous.isPendingCaption { return previous }
        return status
    }

    var compactCaption: String? {
        switch self {
        case .synced: return nil
        case .conflict: return "有冲突"
        case .problem: return "连接异常"
        case .syncing: return "同步中"
        case .pending: return "待上传"
        case .paused: return "已暂停"
        case .waiting: return "等待首次资料"
        }
    }
}

/// The track includes the capsule padding, never the independent assistant or add controls.
struct DockTrack {
    let size: CGSize
    private let inset = DockLayout.capsulePadding
    var slot: CGFloat { max(0, size.width - 2 * inset) / CGFloat(AppTab.allCases.count) }
    var innerHeight: CGFloat { size.height - 2 * inset }
    func center(_ tab: AppTab) -> CGFloat {
        let index = AppTab.allCases.firstIndex(of: tab) ?? 0
        return inset + (CGFloat(index) + 0.5) * slot
    }

    func target(at point: CGPoint) -> AppTab? {
        guard slot > 0, size.height > 0, CGRect(origin: .zero, size: size).contains(point) else { return nil }
        let radius = size.height / 2
        let dx = max(0, radius - min(point.x, size.width - point.x))
        let dy = abs(point.y - radius)
        guard dx * dx + dy * dy <= radius * radius else { return nil }
        let tabs = AppTab.allCases
        return tabs[min(tabs.count - 1, max(0, Int((point.x - inset) / slot)))]
    }

    struct Contact: Equatable {
        var origin: AppTab
        var candidate: AppTab?
        var dragging: Bool
        var center: CGFloat
        var highlight: CGPoint
        var destination: AppTab? { dragging || candidate == origin ? candidate : nil }
    }

    func contact(start: CGPoint, current: CGPoint, previous: Contact?) -> Contact? {
        guard let origin = target(at: start) else { return nil }
        let dx = current.x - start.x
        let dragging = previous?.dragging == true || (abs(dx) > 6 && abs(dx) > abs(current.y - start.y))
        let proposed = center(origin) + dx
        // Derive the two end stops with the same arithmetic as the slot centers.
        let first = center(AppTab.allCases.first ?? origin)
        let last = center(AppTab.allCases.last ?? origin)
        let clamped = max(first, min(last, proposed))
        let excess = proposed - clamped
        // A soft, bounded extension keeps the magnified lens inside the clipped track.
        let damped = clamped + (inset - 1) * excess / (abs(excess) + 12)
        let highlight = CGPoint(x: min(1, max(0, 0.5 + (current.x - damped) / slot)),
                                y: min(1, max(0, current.y / size.height)))
        return Contact(origin: origin, candidate: target(at: current), dragging: dragging, center: damped,
                       highlight: highlight)
    }
}

struct DockLayout {
    static let height: CGFloat = 54
    static let narrowHeight: CGFloat = 48
    static let systemTabHeight: CGFloat = 54
    static let capsulePadding: CGFloat = 4
    static let sideInset: CGFloat = 20
    static let narrowSideInset: CGFloat = 16
    static let orbSpacing: CGFloat = 8
    static let menuGap: CGFloat = 12
    static let contentGap: CGFloat = 16
    static let homeGap: CGFloat = 16
    static let fullScreenBottom: CGFloat = 21
    static let compactBottom: CGFloat = 14

    let bottom: CGFloat
    let editorBottom: CGFloat
    let homeHeight: CGFloat
    private let scrollSafeArea: CGFloat

    init(safeArea: CGFloat, keyboard: Bool, assistant: Bool, width: CGFloat = 390) {
        editorBottom = Self.editorInset(safeArea: safeArea, keyboard: keyboard)
        bottom = assistant ? editorBottom : Self.bottomInset(safeArea: safeArea, keyboard: keyboard)
        homeHeight = Self.barHeight(for: width)
        scrollSafeArea = keyboard ? 0 : max(0, safeArea)
    }

    // NavigationStack already insets scroll content by the system safe area.
    // The target clearance is measured from the physical bottom of the window.
    func scrollPadding(for clearance: CGFloat) -> CGFloat {
        max(0, clearance - scrollSafeArea)
    }

    static func barHeight(for width: CGFloat) -> CGFloat {
        width <= 360 ? narrowHeight : height
    }

    static func orbDiameter(for width: CGFloat) -> CGFloat {
        barHeight(for: width)
    }

    static func horizontalInset(for width: CGFloat) -> CGFloat {
        width <= 360 ? narrowSideInset : sideInset
    }

    // Concentric floating bottom dock: 21pt from physical screen bottom on Face ID devices
    // (8pt clear of the Home Indicator top edge at 13pt), falling back to 14pt otherwise.
    static func bottomInset(safeArea: CGFloat, keyboard: Bool) -> CGFloat {
        if keyboard { return 6 }
        return safeArea >= 20 ? fullScreenBottom : max(compactBottom, safeArea + 6)
    }
    static func editorInset(safeArea: CGFloat, keyboard: Bool) -> CGFloat {
        keyboard ? 6 : max(12, safeArea + 6)
    }
    static func contentInset(bottom: CGFloat, home: Bool = false, barHeight: CGFloat = height) -> CGFloat {
        bottom + barHeight + (home ? homeGap : contentGap)
    }

    // Reserve the actual glass footprint plus the same 16pt gap at every width.
    static func home(bottom: CGFloat, assistant: Bool, barHeight: CGFloat = systemTabHeight) -> (reserved: CGFloat, tail: CGFloat) {
        let clearance = contentInset(bottom: bottom, home: true, barHeight: barHeight)
        return assistant ? (clearance, 0) : (0, clearance)
    }

    // On a detail page only the orbs cover the scroll view. Keep clearance at
    // the end of the content, so rows can use the whole window while scrolling.
    static func detail(bottom: CGFloat, floating: Bool, assistant: Bool, editing: Bool, barHeight: CGFloat = height)
        -> (reserved: CGFloat, tail: CGFloat)
    {
        if assistant { return (contentInset(bottom: bottom, barHeight: barHeight), 0) }
        if floating { return (0, contentInset(bottom: bottom, barHeight: barHeight)) }
        return (0, editing ? 0 : max(compactBottom, bottom))
    }

    static func canLift(at point: CGPoint, frame: CGRect, bottom: CGFloat, home: Bool, plus: CGRect?,
                        barHeight: CGFloat = height) -> Bool {
        let reserved = home ? bottom + barHeight : bottom
        guard point.y > frame.minY + (home ? 0 : 44), point.y < frame.maxY - reserved else { return false }
        return plus?.insetBy(dx: -2, dy: -2).contains(point) != true
    }
}

enum BackSwipe {
    static let width: CGFloat = 56

    // The first horizontal motion decides ownership for the whole gesture.
    static func accepts(startX: CGFloat, velocity: CGPoint) -> Bool {
        (0...width).contains(startX) && velocity.x > abs(velocity.y) * 1.3
    }

    static func finishes(distance: CGFloat, speed: CGFloat, width: CGFloat) -> Bool {
        guard width > 0, distance > 0, speed > -260 else { return false }
        return distance > width * 0.26 || (distance > 36 && distance + speed * 0.22 > width * 0.6)
    }
}

enum PageSpacing {
    static let groups: CGFloat = 14
    static let fade: CGFloat = 10
    static let detailCard: CGFloat = 16

    // Measure against the usable window width, including when running in a narrow window.
    static let standardMargin: CGFloat = 18
    static func sideMargin(width: CGFloat) -> CGFloat {
        width >= 430 ? 20 : width >= 390 ? standardMargin : width > 360 ? 16 : 12
    }
    static let homeInset: CGFloat = 16

    static func homeMargin(width: CGFloat) -> CGFloat {
        width <= 360 ? sideMargin(width: width) : 20
    }

    // Leave room for a header and an editable field before spending space on margins.
    struct TopForm {
        static let bar: CGFloat = 59
        let top: CGFloat
        let bottom: CGFloat
        init(available: CGFloat) {
            let scale = min(1, max(0, available - Self.bar - 60) / (24 + 18))
            top = 24 * scale
            bottom = 18 * scale
        }
    }

    static func emptyInset(available: CGFloat, controls: CGFloat, message: CGFloat) -> CGFloat {
        max(0, available - controls - message) / 2
    }

    static let homeEnd: CGFloat = 13

    static func shortcutsTop(content: CGFloat, row: CGFloat, viewport: CGFloat) -> CGFloat {
        let start = content + groups
        return start + row > viewport ? max(start, viewport) : start
    }

    // Start both shortcuts together below the screen when they cannot fit above
    // the dock. Release that offset as the list scrolls so it never becomes a
    // permanent dock-sized gap between the last review and the shortcuts.
    static func shortcutOffset(top: CGFloat, row: CGFloat, viewport: CGFloat, covered: CGFloat, scrolled: CGFloat) -> CGFloat {
        // A row that did not fit was placed at or below the viewport. Allow for
        // pixel rounding when the geometry proxy reports a row that just fits.
        guard top >= viewport - 1, covered > 0 else { return 0 }
        let initial = max(0, viewport + covered - top)
        let travel = max(1, top + row + homeEnd - viewport)
        return initial * (1 - min(1, max(0, scrolled / travel)))
    }
}

// The row remains measurable at its original height. The extra space belongs to
// the scroll content, so later sections and the home shortcuts move with it.
struct TaskExpansion: Equatable {
    static let gap: CGFloat = 24
    let id: String
    let row: CGRect
    let layout: TaskCardLayout
    var firstInSection = false
    var lift: CGFloat { max(0, row.minY + (firstInSection ? 0 : Self.gap) - layout.top) }
    var extra: CGFloat { max(0, layout.top + lift + layout.viewport + Self.gap - row.maxY) }
}

struct TaskCardLayout: Equatable {
    // Align the small checkbox's leading edge with the title while keeping its full hit target.
    static let titleInset: CGFloat = 44
    static let checkMark: CGFloat = 14
    static let checkTarget: CGFloat = 44
    static let checkInset = titleInset - (checkTarget - checkMark) / 2
    static let toolbar: CGFloat = 46
    static let actions: CGFloat = 54
    static let groupGap: CGFloat = 10
    let top: CGFloat
    let viewport: CGFloat
    let scrollTools: Bool
    let pinnedHeight: CGFloat
    var pinnedActions: CGFloat { !scrollTools && viewport >= Self.actions + 44 ? Self.actions : 0 }
    var scrollHeight: CGFloat { viewport - pinnedActions }

    // In a very short viewport the top margin and the section can occupy the
    // same space. Fade only that label, without changing the list's geometry.
    func clipsSection(_ section: CGRect?) -> Bool {
        guard let section else { return false }
        return section.minY < top && top < section.maxY
    }

    static func entryHeight(body: CGFloat, available: CGFloat) -> CGFloat {
        // Leave room for the section heading above the editor and the keyboard below it.
        min(toolbar + max(0, body) + actions, max(44, available - 84))
    }

    init(entry: CGRect) {
        top = entry.minY
        scrollTools = entry.height < Self.toolbar + 44
        pinnedHeight = scrollTools ? 0 : Self.toolbar
        viewport = max(0, entry.height - pinnedHeight)
    }

    init(height: CGFloat, bottom: CGFloat, footer: Bool, headerEnd: CGFloat, contextEnd: CGFloat,
         group: CGRect? = nil, row: CGFloat, content: CGFloat) {
        // Protect the visible title, note, filters or progress bar. Leave a gap
        // below the section too, unless it is so low that the editor cannot fit.
        let header = max(0, headerEnd)
        let boundary = max(header + PageSpacing.detailCard, contextEnd + Self.groupGap)
        let available = max(0, height - bottom)
        pinnedHeight = 0
        let capacity = max(0, height - bottom - (footer ? 60 : 6))
        var protected = boundary
        var ceiling = CGFloat.infinity
        if let group, group.height > 0, group.maxY > header, group.maxY <= row + 1 {
            let below = max(boundary, group.maxY + Self.groupGap)
            let nearTop = group.minY <= boundary + 1
            // A group near the top can keep its label even with the tools
            // scrolling. Farther down, leave room for both the field and tools.
            let scrollEnd = bottom == 6 ? height : available
            if below + 44 + Self.actions <= capacity || (nearTop && below + 44 <= scrollEnd) {
                protected = below
            } else {
                // For a late section, cover the heading from its top edge.
                // A visible note or the title's clearance always takes priority.
                ceiling = max(boundary, group.minY)
            }
        }
        scrollTools = capacity - protected < 44 + Self.actions
        if scrollTools {
            // Keep full-size controls inside the scrollable card. At the keyboard the
            // six-point gap is decorative; reclaim only what is needed for one row.
            let reclaim = bottom == 6 ? min(6, max(0, protected + 44 - available)) : 0
            let end = min(max(0, height), available + reclaim)
            top = min(protected, max(0, end - 44))
            viewport = min(end - top, max(0, content) + (footer ? 52 : 0))
        } else {
            viewport = min(max(0, content), capacity - protected)
            top = min(max(protected, row), capacity - viewport, ceiling)
        }
    }
}

enum DirectoryRowMode {
    case standard, catalog, editing
}

enum FolderAction: String, Hashable {
    case edit, status, more, delete, heading, area, deadline
    case trade, plan, tracking

    static func actions(_ kind: Directory, right: Bool, mode: DirectoryRowMode = .standard) -> [Self] {
        if !right { return kind == .projects ? [.more, .delete] : [.delete] }
        switch mode {
        case .standard: return kind == .projects ? [.edit, .status] : [.edit]
        case .catalog: return [.edit]
        case .editing: return kind == .projects ? [.status] : []
        }
    }
    static func menu(_ kind: Directory, panel: Bool) -> [Self] {
        guard kind == .projects else { return [] }
        return panel ? [.area, .deadline] : [.area, .deadline, .heading]
    }
    static func side(_ dx: CGFloat) -> Bool? { abs(dx) >= 34 ? dx > 0 : nil }
}

struct FolderShortcut: Equatable {
    let scope: TaskScope
    let action: FolderAction
}

struct FolderReveal: Equatable {
    // A nil directory identifies an investment row, which shares the same dismissal shield.
    let kind: Directory?
    let id: String
    let right: Bool
    let panel: Bool
    var mode: DirectoryRowMode = .standard
    var key: String { "swipe:" + (kind?.key ?? "stock") + ":" + id }
    var actions: [FolderAction] {
        if let kind { return FolderAction.actions(kind, right: right, mode: mode) }
        return right ? [.edit, .trade, .plan] : [.tracking, .more, .delete]
    }
    var width: CGFloat { actions.isEmpty ? 0 : CGFloat(actions.count * 52 + 8) }
    var rightLabel: String {
        if actions == [.status] { return "状态" }
        if actions == [.edit] { return "编辑" }
        return "编辑与常用操作"
    }
    var offset: CGFloat { right ? width : -width }
}

extension Directory {
    var removalImpact: String {
        switch self {
        case .projects: return "项目、目标和分组将删除。待办和日志保留，解除项目与分组关联，保留或沿用项目区域。"
        case .areas: return "关联项目、待办和日志都会保留，仅解除与此区域的关联。"
        case .tags: return "仅移除此标签及其关联。待办、日志和其他标签均保留。"
        }
    }
}

enum RowAnchor: Hashable {
    case task(String, String)
    case heading(String)
    case folder(Directory, String)
    case stock(String)
    case insert

    // VoiceOver moves between model neighbors. A lazy stack does not supply
    // geometry for the next row just outside its viewport. Only a visible
    // section or an expanded project can contribute an unmounted neighbor.
    func canReorderOffscreen(with other: RowAnchor, expandedProject: Bool) -> Bool {
        switch (self, other) {
        case (.task(_, let from), .task(_, let to)): return from == to || expandedProject
        case (.heading, .heading): return true
        default: return false
        }
    }
    var key: String {
        switch self {
        case .task(let id, _): return "todo:" + id
        case .heading(let id): return "section:" + id
        case .folder(let kind, let id): return kind.key + ":" + id
        case .stock(let id): return "stock:" + id
        case .insert: return "add"
        }
    }
}
// Measure unshifted rows in window coordinates. Only the final drop mutates the draft.
struct ChecklistLift {
    let id: String
    let source: Int
    let grip: CGFloat
    var y: CGFloat
    var destination: Int
    var cancelled = false
    init(id: String, index: Int, frame: CGRect, touch: CGFloat) {
        self.id = id
        source = index
        destination = index
        grip = touch - frame.minY
        y = touch
    }
    mutating func move(_ point: CGPoint, frames: [CGRect], viewport: CGRect) {
        guard frames.indices.contains(source) else { cancelled = true; return }
        cancelled = !viewport.insetBy(dx: 0, dy: -26).contains(point)
        y = point.y
        let middle = point.y - grip + frames[source].height / 2
        destination = cancelled ? source : frames.indices.filter { $0 != source && frames[$0].midY < middle }.count
    }
    func offset(at i: Int, frame: CGRect, gap: CGFloat) -> CGFloat {
        if i == source { return y - grip - frame.minY }
        if source < i && i <= destination { return -gap }
        if destination <= i && i < source { return gap }
        return 0
    }
    @discardableResult func commit(_ draft: inout TaskDraft) -> Bool {
        guard !cancelled, source != destination, draft.checks.indices.contains(source),
            draft.checks.indices.contains(destination), draft.checks[source].id == id else { return false }
        let row = draft.checks.remove(at: source)
        draft.checks.insert(row, at: destination)
        return true
    }
}

// One immutable set of date targets per drag. Frame updates never mutate tasks.
// Re-check this snapshot before writing so a midnight rollover or sync can't move
// a different row under the finger.
struct PlanLift: Equatable {
    let anchors: [RowAnchor]
    let dates: [RowAnchor: Int64]

    init(_ groups: [TaskBucket]) {
        var rows: [RowAnchor] = []
        var starts: [RowAnchor: Int64] = [:]
        for group in groups {
            if let period = group.period {
                let heading = RowAnchor.heading(group.id)
                rows.append(heading)
                starts[heading] = period.start
            }
            for row in group.rows where !row.done {
                let anchor = RowAnchor.task(row.id, group.id)
                rows.append(anchor)
                if let raw = row.startDate ?? row.deadline {
                    starts[anchor] = DayBoundary(DayBoundary.date(raw)).start
                }
            }
        }
        anchors = rows
        dates = starts
    }

    func accepts(_ source: RowAnchor, _ target: RowAnchor) -> Bool {
        guard dates[target] != nil, source != target else { return false }
        if source == .insert { return true }
        guard case .task(_, let from) = source, dates[source] != nil else { return false }
        if case .task(_, "deadline") = target { return from == "deadline" && dates[source] == dates[target] }
        return true
    }

    func changedDay(_ source: RowAnchor, _ target: RowAnchor) -> Int64? {
        guard case .task(_, let from) = source, accepts(source, target) else { return nil }
        if case .task(_, "deadline") = target { return nil }
        return from == "deadline" || dates[source] != dates[target] ? dates[target] : nil
    }
}

struct LiftState: Equatable {
    var source: RowAnchor
    var label: String
    var origin: CGPoint
    var position: CGPoint
    var sourceFrame: CGRect?
    var plan: PlanLift?
    var target: RowAnchor?
    var slot: String?
    var after = false
    var cancel = false
    var shifts: [RowAnchor: CGFloat] = [:]
    static let insertionHeight: CGFloat = 52

    var liftingSection: Bool {
        if case .heading = source { return true }
        return false
    }
    var openingSpace: Bool {
        guard source == .insert, !cancel, let target else { return false }
        switch target {
        case .heading, .task: return true
        default: return false
        }
    }

    // Compare the lifted row's midpoint, not the edge grabbed by the finger.
    // Inside a tall section, keep the placement stable past its header.
    func dropGeometry(row: CGRect, section: CGRect? = nil, insertInProject: Bool = false)
        -> (distance: CGFloat, after: Bool)
    {
        let center = sourceFrame.map { $0.midY + position.y - origin.y } ?? position.y
        let distance: CGFloat
        if liftingSection, let section {
            distance = max(0, section.minY - center, center - section.maxY)
        } else if insertInProject {
            distance = max(0, row.minY - center, center - row.maxY)
        } else {
            distance = abs(row.midY - center)
        }
        return (distance, center > row.midY)
    }

    // Calculate the displaced rows once per change of destination. All hit testing
    // uses the original row frames. An entire project section travels as one block.
    mutating func preview(rows: [RowAnchor], frames: [String: CGRect]) {
        shifts.removeAll(keepingCapacity: true)
        guard !cancel, let target, slot != nil else { return }
        let visible = liftingSection ? rows.filter {
            if case .heading = $0 { return true }
            return false
        } : rows
        guard let end = visible.firstIndex(of: target) else { return }
        let belowHeading: Bool
        if case .heading = target { belowHeading = !liftingSection } else { belowHeading = false }
        let destination = end + ((after || belowHeading) ? 1 : 0)
        if source == .insert {
            guard openingSpace else { return }
            let group: String
            switch target {
            case .heading(let id), .task(_, let id): group = id
            default: return
            }
            for row in visible.dropFirst(destination) {
                shifts[row] = Self.insertionHeight
                if case .task(_, let id) = row, id != group {
                    shifts[.heading(id)] = Self.insertionHeight
                }
            }
            return
        }
        guard let start = visible.firstIndex(of: source) else { return }
        let block = liftingSection ? frames["block:" + source.key] : nil
        guard let size = (block ?? sourceFrame ?? frames[source.key])?.height, size > 0 else { return }
        if start < destination {
            for row in visible[(start + 1)..<destination] { shifts[row] = -size }
        } else if destination < start {
            for row in visible[destination..<start] { shifts[row] = size }
        }
    }

    // The lower half of one row and upper half of the next represent a single gap.
    static func dropSlot(_ source: RowAnchor, next target: RowAnchor, after: Bool, rows: [RowAnchor],
                         plan: PlanLift? = nil) -> String? {
        guard source != target, rows.contains(target), plan?.accepts(source, target) != false else { return nil }
        let newDay = plan?.changedDay(source, target)
        let prefix = newDay.map { "plan:\($0):" } ?? "task:"
        if source == .insert, case .folder = target { return target.key }
        if case .task(let id, let bucket) = source, case .heading(let key) = target {
            if newDay == nil, bucket == key, rows.first(where: {
                if case .task(_, let section) = $0 { return section == key }
                return false
            }) == .task(id, bucket) { return nil }
            return prefix + "\(key):0"
        }
        if source == .insert, case .heading(let key) = target { return "task:\(key):0" }
        let peers = rows.filter { row in
            switch (target, row) {
            case (.task(_, let a), .task(_, let b)): return a == b
            case (.folder(let a, _), .folder(let b, _)): return a == b
            case (.stock, .stock), (.heading, .heading): return true
            default: return false
            }
        }
        guard let j = peers.firstIndex(of: target) else { return nil }
        var slot = j + (after ? 1 : 0)
        if let i = peers.firstIndex(of: source) {
            if i < slot { slot -= 1 }
            if i == slot && newDay == nil { return nil }
        }
        if case .task(_, let group) = target { return prefix + "\(group):\(slot)" }
        return "row:\(slot)"
    }

    // The source may scroll out of view. Preserve the original grasp offset for the entire drag.
    func feedbackFrame(in viewport: CGRect) -> CGRect {
        if source != .insert, let frame = sourceFrame, !frame.isEmpty {
            return frame.offsetBy(dx: -viewport.minX, dy: position.y - origin.y - viewport.minY)
        }
        let width = max(1, viewport.width - 34)
        let inset: CGFloat = source == .insert ? 55 : 0
        let y = min(viewport.height - 36, max(36, position.y - viewport.minY - inset))
        return CGRect(x: (viewport.width - width) / 2, y: y - 26, width: width, height: 52)
    }

    static func == (a: LiftState, b: LiftState) -> Bool {
        a.source == b.source && a.label == b.label && a.target == b.target && a.origin.x == b.origin.x
            && a.origin.y == b.origin.y && a.position.x == b.position.x && a.position.y == b.position.y
            && a.slot == b.slot && a.after == b.after && a.cancel == b.cancel && a.sourceFrame == b.sourceFrame
            && a.shifts == b.shifts && a.plan == b.plan
    }
}

extension LocalArchive {
    var linkRecovery: Self { Self(file: file.deletingPathExtension().appendingPathExtension("link-recovery.json")) }
    var hasLinkRecovery: Bool { FileManager.default.fileExists(atPath: linkRecovery.file.path) }
    var fallback: Self { Self(file: file.deletingPathExtension().appendingPathExtension("backup.json")) }
    var stagedTransfer: URL { file.deletingPathExtension().appendingPathExtension("pending.json") }
    var hasBackup: Bool { FileManager.default.fileExists(atPath: fallback.file.path) }
}

extension AppStore {
    var prefs: Preferences { workspace.local.optionsValue }
    var isPreview: Bool { workspace.sample.source == "preview-only" }
    var isLocked: Bool {
        if prefs.useBiometrics { return !accessGranted }
        return prefs.privateFigures && !figuresRevealed && !fundsUnlocked
    }
    func toggleAmountVisibility() {
        if isLocked {
            if prefs.useBiometrics { protectedRequest = true } else { revealFigures() }
        } else {
            if !prefs.privateFigures { change { $0.privateFigures = true } }
            lockFunds()
        }
    }
    func visibleRecords(_ query: String, section: JournalSection? = nil) -> [Record] {
        workspace.search(query, section: section, maskTrades: isLocked)
    }
    func visibleHeadline(_ row: Record) -> String {
        if isLocked && row.isReportReview { return "报告复盘 · 已隐藏" }
        if isLocked && row.isTrade { return row.direction + " · 金额已隐藏" }
        // Some old records contain the same generic share label as the
        // generated headline. Keep authored titles and saved records intact.
        if row.isTrade, let id = row.stockId, let units = row.quantity, units.isFinite,
           let company = workspace.company(id), company.isETF, company.hidden != true,
           row.title.trimmed.isEmpty || row.title == row.direction + " " + String(format: "%g", units) + " 股" {
            return row.direction + " " + Figures.units(units) + " 份"
        }
        return row.headline
    }
    var isRoot: Bool { path.isEmpty }
    var activeScope: TaskScope? {
        if case .tasks(let scope) = path.last { return scope }
        return nil
    }
    var stockID: String? {
        if case .company(let id) = path.last { return id }
        if case .record(let key) = path.last { return workspace.record(key: activeRecord ?? key)?.stockId }
        return nil
    }
    var now: Date { testClock ?? Date() }
    func change(_ body: (inout Preferences) -> Void) {
        update { state in body(&state.local.optionsValue) }
    }
    func scheduleReminders() {
        pendingReminderTimer?.cancel()
        pendingReminderTimer = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard let self else { return }
            reminderUpdate?(workspace)
        }
    }
    func stash<T: Encodable>(_ value: T, key: String) {
        if value is TaskDraft && !prefs.keepInput { return }
        do {
            let bytes = try JSONEncoder().encode(value)
            guard workspace.local.workInProgress?[key] != bytes else { return }
            update { state in
                if state.local.workInProgress == nil { state.local.workInProgress = [:] }
                if (key == "assistant-text" || key == "studio") && prefs.keepChat {
                    state.local.identifyConversation(assistantID)
                }
                state.local.workInProgress?[key] = bytes
            }
        } catch { message = "草稿暂存失败。" }
    }
    func unpack<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let bytes = workspace.local.workInProgress?[key] else { return nil }
        return try? JSONDecoder().decode(T.self, from: bytes)
    }
    // A suggestion opens independently of an existing manual trade draft at the same destination.
    func ownsTradeDraft(_ key: String, id: String) -> Bool {
        guard workspace.local.workInProgress?[key] != nil else { return true }
        return unpack(TransactionForm.self, key: key)?.row.id == id
    }
    func discard(_ key: String) {
        if workspace.local.workInProgress?[key] != nil { update { $0.local.workInProgress?[key] = nil } }
    }
    func notice(_ text: String, duration: Int = LayoUndoDuration.plainNoticeMs / 1000) {
        notice(text, durationMs: duration * 1000, clearUndoAction: true)
    }
    func notice(_ text: String, durationMs: Int, clearUndoAction: Bool = true) {
        let event = beginNotice(duration: durationMs)
        if clearUndoAction {
            undoLocal = nil
            undoBoundary = nil
            undoTitle = nil
        }
        toast = text
        bannerTimer = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(durationMs)) } catch { return }
            guard self?.noticeID == event else { return }
            self?.toast = nil
            self?.undoLocal = nil
            self?.undoBoundary = nil
            self?.undoTitle = nil
        }
    }
    @discardableResult func perform(_ label: String, undoMs: Int = LayoUndoDuration.standardActionMs, _ body: (inout Workspace) throws -> Void) -> Bool {
        let old = workspace.local
        guard
            update({ w in
                try body(&w)
                return true
            }) == true
        else { return false }
        if old != workspace.local {
            undoLocal = old
            undoBoundary = workspace.local
            undoTitle = label
            notice(label, durationMs: undoMs, clearUndoAction: false)
        }
        return true
    }
    func restoreLast(event: UUID? = nil) {
        guard event == nil || event == noticeID else { return }
        guard let state = undoLocal, undoBoundary == workspace.local else {
            notice("内容已更改，无法撤销")
            return
        }
        let moved = workspace
        if update({ w in
            w.local = state
            return true
        }) == true {
            if assistantSession.last?.role == "receipt" && moved.local.assistantLog != state.assistantLog {
                assistantSession = state.assistant ?? []
            }
            taskDraft?.followLocationUndo(from: moved, to: workspace)
            toast = nil
            undoLocal = nil
            undoTitle = nil
            repairRoutes()
        }
    }
    func replaceData(_ replacement: Workspace, backUp: Bool) throws {
        if backUp {
            var existing = workspace.local
            existing.edition = workspace.sample
            try disk.fallback.save(existing)
        }
        guard
            update({ w in
                w = replacement
                return true
            }) == true
        else { throw ChaoXiError.invalid("未写入本机存储。") }
        if backUp {
            path = []
            tab = .today
            assistantJob?.cancel()
            assistantBusy = false
            assistantReply = nil
            assistantOpen = false
            taskDraft = nil
            voicePhase = .inactive
            resetEditing()
            activeRecord = nil
            readerKeys = []
            serviceIssue = nil
            priceDraft = nil
            priceReview = nil
            lockFunds()
            restoreAssistantDraft()
        }
        repairRoutes()
    }
    func restoreBackup(linkRecovery: Bool = false) {
        do {
            var saved = try (linkRecovery ? disk.linkRecovery : disk.fallback).open(sample: workspace.sample, day: day)
            saved.local.optionsValue.disconnectServices()
            saved.local.link = nil
            try replaceData(saved, backUp: true)
            notice("已切换到备份，原资料也已保留")
        } catch { message = error.localizedDescription }
    }
    func repairRoutes() {
        for (i, screen) in path.enumerated() {
            let valid: Bool
            switch screen {
            case .tasks(.directory(let kind, let id)): valid = workspace.group(kind, id: id) != nil
            case .company(let id): valid = workspace.company(id).map { $0.hidden != true } == true
            case .record(let key):
                if let record = workspace.record(key: activeRecord ?? key) {
                    if i > 0, case .company(let stock) = path[i - 1] {
                        valid = record.stockId == stock && record.section == journalSection
                    } else {
                        valid = true
                    }
                } else {
                    valid = false
                }
            default: valid = true
            }
            if !valid {
                path = Array(path.prefix(i))
                resetEditing()
                break
            }
        }
    }
    func switchTab(_ target: AppTab) {
        if isLocked && prefs.useBiometrics && target == .journal {
            protectedRequest = true
            return
        }
        resetEditing()
        hideAssistant()
        path = []
        tab = target
        search = ""
    }
    func go(_ screen: Screen) {
        if path.last == screen { return }
        if path.count >= 3 { path.removeLast() }
        path.append(screen)
    }
    func returnToFigureSetting() {
        guard path.suffix(2).elementsEqual([.settings, .privacy]), editor == nil, !activePanel else { return }
        back()
        if path.last == .settings { scrollRequest = "settings.figures" }
    }
    func back() {
        if folderReveal != nil { folderReveal = nil; return }
        if assistantOpen {
            hideAssistant()
            return
        }
        if showMenu {
            showMenu = false
            return
        }
        if editor != nil || activePanel {
            closeRequest = UUID()
            return
        }
        if composing || taskDraft != nil {
            finishEditing(preserve: true)
            return
        }
        if isSelecting {
            isSelecting = false
            selection = []
            return
        }
        if !path.isEmpty {
            path.removeLast()
        }
    }
    func visibleReaderKeys(current: String) -> [String] {
        let rows = readerQuery.map { visibleRecords($0) } ?? workspace.allRecords
        let known = Set(rows.map(\.key))
        // A relock can remove the current match. Keep the open history item, not the old match count.
        guard known.contains(current) else { return [current] }
        let existing = readerKeys.filter { known.contains($0) }
        return existing.isEmpty ? [current] : existing
    }
    func presentRecord(_ row: Record, among rows: [Record], query: String? = nil) {
        if isLocked && prefs.useBiometrics {
            protectedRequest = true
            return
        }
        activeRecord = row.key
        readerQuery = query?.nonempty
        readerKeys = rows.map(\.key)
        go(.record(row.key))
    }
    func editTask(_ id: String) {
        if activeScope == nil && !(isRoot && tab == .today) { openList(.list(.today)) }
        guard let current = workspace.draft(for: id) else { return }
        if var saved = unpack(TaskDraft.self, key: "edit:" + id), saved.id == id, saved.existing {
            // A retained note can predate a completion or a restore from the logbook.
            saved.item.status = current.item.status
            saved.item.completedDate = current.item.completedDate
            // On conflict leave the original draft intact for explicit resolution in the card.
            try? saved.refreshChecks(from: current.checks)
            taskDraft = saved
        } else {
            taskDraft = current
        }
        composing = false
        selection = []
        isSelecting = false
    }
    func startTask(
        in scope: TaskScope, heading: String? = nil, before: String? = nil, project: String? = nil,
        tag: String? = nil, filter: String? = nil
    ) {
        var row = TodoItem.blank(scope, on: day)
        if scope == .list(.today), heading == "evening" { row.startDate = day.eveningStart }
        if scope == .list(.upcoming), let heading,
           let start = workspace.buckets(scope, day: day).first(where: { $0.id == heading })?.period?.start {
            row.startDate = start
        }
        if let project {
            row.projectId = project
            row.areaId = nil
        }
        if let tag { row.tags = [tag] }
        if let filter = filter ?? (activeScope == scope ? taskFilter : nil), project == nil, tag == nil {
            if filter.hasPrefix("project:") {
                let id = String(filter.dropFirst(8))
                if workspace.group(.projects, id: id) != nil {
                    row.projectId = id
                    row.areaId = nil
                }
            } else if filter.hasPrefix("area:") && row.projectId == nil {
                let id = String(filter.dropFirst(5))
                if workspace.group(.areas, id: id) != nil { row.areaId = id }
            } else if filter.hasPrefix("tag:") {
                let id = String(filter.dropFirst(4))
                if workspace.group(.tags, id: id) != nil { row.tags = [id] }
            }
        }
        if case .directory(.projects, _) = scope, let heading, heading != "none",
           let pid = row.projectId, let p = workspace.group(.projects, id: pid) {
            row.headingId = p.headings?.first { $0.id == heading }?.id
            row.goalStageId = p.goal?.stages.first { $0.id == heading || $0.headingId == heading }?.id
        }
        initialTaskItem = row
        var result = TaskDraft(item: row, checks: [], existing: false, beforeID: before)
        if heading == nil && before == nil, let saved = unpack(TaskDraft.self, key: "new:" + scope.key) {
            result = saved
        }
        // A retained draft can carry a previous drop target. Keep its text and chosen date.
        if before == nil { result.beforeID = nil }
        taskDraft = result
        composing = true
    }
    func startInsertion(in scope: TaskScope, group: String, relativeTo id: String? = nil, after: Bool = false) {
        let filter = activeScope == scope ? taskFilter : nil
        guard scope != .list(.logbook),
              let bucket = workspace.buckets(scope, day: day, filter: filter).first(where: { $0.id == group })
        else { return }
        let index: Int
        if let id {
            guard let hit = bucket.rows.firstIndex(where: { $0.id == id }) else { return }
            index = hit + (after ? 1 : 0)
        } else {
            index = 0
        }
        let next: String
        if scope == .list(.upcoming), id == nil {
            // A month header may have no rows on its first eligible day.
            guard bucket.period != nil else { return }
            next = bucket.rows.first?.id ?? "$end"
        } else {
            next = bucket.rows.indices.contains(index) ? bucket.rows[index].id : "$end"
        }
        startTask(in: scope, heading: group, before: next, filter: filter)
        if scope == .list(.upcoming), let id, let original = workspace.task(id) {
            // A newly inserted item inherits the day, never another task's clock or reminder.
            taskDraft?.item.startDate = original.startDate.map { DayBoundary(DayBoundary.date($0)).start }
            taskDraft?.item.deadline = original.startDate == nil ? original.deadline : nil
            initialTaskItem = taskDraft?.item
        }
    }

    var taskDraftChanged: Bool {
        guard let draft = taskDraft else { return false }
        if draft.existing { return draft.cardAction(comparedTo: workspace.draft(for: draft.id)) != .dismiss }
        return draft.hasChanges || draft.changedDetails(from: initialTaskItem)
    }

    // Only a deliberate close of the task card commits. Navigation and interruptions
    // keep their draft policy. Do not unmount the card when validation or writing fails.
    func commitTaskCard(in scope: TaskScope, tapOutside: Bool = false) -> Bool {
        guard let draft = taskDraft else { return false }
        let original = draft.existing ? workspace.draft(for: draft.id) : nil
        let action = !draft.existing && draft.item.title.nonempty == nil && draft.changedDetails(from: initialTaskItem)
            ? TaskDraft.CardAction.needsTitle : draft.cardAction(comparedTo: original)
        switch action {
        case .dismiss: return true
        case .needsTitle:
            message = draft.existing ? "请填写待办标题后再保存。" : "请填写待办标题，或点「取消」放弃本次修改。"
            return false
        case .save: break
        }
        let wasDone = original?.item.done == true
        let label: String
        if draft.item.done && !wasDone { label = "已移入日志" }
        else if wasDone && !draft.item.done { label = "已恢复待办" }
        else if !draft.item.done, draft.item.isEvening(day), original?.item.isEvening(day) != true {
            label = "已安排到今晚"
        } else { label = draft.existing ? "待办已更新" : "已添加待办" }
        let key = draft.existing ? "edit:" + draft.id : "new:" + scope.key
        let stored = unpack(TaskDraft.self, key: key)
        let undoDuration = tapOutside ? LayoUndoDuration.inlineTaskTapOutsideSaveMs : LayoUndoDuration.standardActionMs
        return perform(label, undoMs: undoDuration) { w in
            try w.save(draft, scope: draft.insertionScope(from: scope), on: day, now: now)
            if stored?.id == draft.id { w.local.workInProgress?[key] = nil }
        }
    }

    func finishEditing(preserve: Bool) {
        if let draft = taskDraft {
            let scope = activeScope ?? .list(.today)
            let key = draft.existing ? "edit:" + draft.id : "new:" + scope.key
            if preserve && prefs.keepInput && taskDraftChanged {
                stash(draft, key: key)
                notice("已保留草稿")
            } else if unpack(TaskDraft.self, key: key)?.id == draft.id {
                discard(key)
            }
        }
        taskDraft = nil
        initialTaskItem = nil
        composing = false
        activePanel = false
    }
    func resetEditing() {
        folderReveal = nil
        folderShortcut = nil
        if taskDraft != nil { finishEditing(preserve: true) }
        showMenu = false
        editor = nil
        actionSeed = nil
        activePanel = false
        selection = []
        isSelecting = false
        drag = nil
        composing = false
    }
    var chatRequiresUnlock: Bool {
        // Check before the very first attachment/utterance too. If authorization
        // depended on having a draft, writing the pending item would lock its own callback.
        prefs.useBiometrics && !accessGranted
    }
    func restoreAssistantDraft() {
        let keep = prefs.keepChat
        let slot = AssistantThread(id: keep ? workspace.local.conversations?.current ?? UUID() : UUID(),
                                   messages: keep ? workspace.local.assistant ?? [] : [],
                                   input: keep ? unpack(String.self, key: "assistant-text") ?? "" : "",
                                   studio: keep ? unpack(StudioDraft.self, key: "studio") ?? StudioDraft() : StudioDraft())
        installAssistant(slot)
    }
    private func installAssistant(_ slot: AssistantThread) {
        isolateStudio()
        assistantID = slot.id
        assistantSession = slot.messages
        assistantInput = slot.input
        studio = slot.studio
        studio.suspendReads()
        priorCards = []
        report = LocalReport()
        studioExpanded = false
        assistantReply = nil
    }

    // The sole fresh-chat entry. Keyboard, photo/camera dismissal, a voice exit
    // and the contextual editor deliberately never call this function.
    @discardableResult func openAssistantFromStar() -> Bool {
        guard !assistantOpen, voicePhase == .inactive, !assistantBusy, !chatRequiresUnlock, !savingCards else { return false }
        let blank = AssistantThread(id: UUID(), messages: [], input: "", studio: StudioDraft())
        guard switchAssistant(to: blank) else { return false }
        folderReveal = nil
        refreshDay()
        assistantOpen = true
        voicePhase = .typing
        return true
    }
    var savedConversations: [AssistantThread] {
        guard prefs.keepChat, !isLocked else { return [] }
        return workspace.local.conversations?.saved ?? []
    }
    @discardableResult func openConversation(_ id: UUID) -> Bool {
        guard assistantOpen, !assistantBusy, !savingCards, spokenConversation == nil, !isLocked,
              let saved = savedConversations.first(where: { $0.id == id }) else { return false }
        return switchAssistant(to: saved)
    }
    private func switchAssistant(to next: AssistantThread) -> Bool {
        let previous = AssistantThread(id: assistantID, messages: assistantSession,
                                       input: assistantInput, studio: studio)
        if prefs.keepChat && (previous.hasContent || next.hasContent || workspace.local.assistant != nil ||
                              workspace.local.workInProgress?["studio"] != nil ||
                              workspace.local.workInProgress?["assistant-text"] != nil) {
            // Commit both sides in a single private generation. Do not replace a
            // working draft or expose an old slot when the write fails.
            guard update({ book in
                var archive = book.local.conversations ?? AssistantArchive(current: assistantID)
                archive.saved.removeAll { $0.id == previous.id || $0.id == next.id }
                if previous.hasContent { archive.saved.insert(previous, at: 0) }
                archive.current = next.id
                book.local.conversations = archive
                book.local.assistant = next.messages.isEmpty ? nil : next.messages
                if next.hasContent, book.local.workInProgress == nil { book.local.workInProgress = [:] }
                book.local.workInProgress?["assistant-text"] = try next.input.nonempty.map { _ in try JSONEncoder().encode(next.input) }
                book.local.workInProgress?["studio"] = next.studio == StudioDraft() ? nil : try JSONEncoder().encode(next.studio)
                return true
            }) == true else { return false }
        }
        installAssistant(next)
        return true
    }
    func clearStudio(disableHistory: Bool = false) {
        guard update({ book in
            if disableHistory { book.local.optionsValue.keepChat = false }
            book.local.assistant = nil
            book.local.assistantLog = nil
            book.local.conversations = nil
            book.local.workInProgress?["studio"] = nil
            book.local.workInProgress?["assistant-text"] = nil
            return true
        }) == true else { return }
        installAssistant(AssistantThread(id: UUID(), messages: [], input: "", studio: StudioDraft()))
    }
    // A first hold floats above the current screen. A repeat hold over a
    // draft must preserve the room already reserved for its editor.
    var assistantReservesSpace: Bool {
        assistantOpen && (voicePhase == .typing || voiceResumesEditor)
    }
    func cancelVoiceHold() {
        guard voicePhase == .held || voicePhase == .recording || voicePhase == .cancelled else { return }
        // Sliding up cancels only the new take. Do not persist the open editor.
        if voiceResumesEditor {
            voicePhase = .typing
        } else {
            hideAssistant()
        }
    }
    func hideAssistant() {
        // A first hold has no editor to close. A re-hold interrupted by
        // inactivity must save or discard the working text before going idle.
        if !voiceResumesEditor && (voicePhase == .held || voicePhase == .recording || voicePhase == .cancelled) {
            assistantOpen = false
            voicePhase = .inactive
            return
        }
        if let speech = spokenConversation { endSpeech(speech.id) }
        stopStudio()
        studio.suspendReads()
        assistantReply = nil
        if prefs.keepChat {
            if studio == StudioDraft() { discard("studio") } else { stash(studio,key:"studio") }
            if assistantInput.nonempty != nil {
                stash(assistantInput, key: "assistant-text")
            } else {
                discard("assistant-text")
            }
        } else {
            discard("assistant-text")
            assistantInput = ""
            studio = StudioDraft()
            discard("studio")
            assistantSession = []
            assistantReply = nil
        }
        priorCards = []
        report = LocalReport()
        studioExpanded = false
        assistantOpen = false
        voicePhase = .inactive
    }
    var assistantContext: AssistantContext {
        if case .record(let key) = path.last {
            guard let record = workspace.record(key: activeRecord ?? key) else {
                return AssistantContext(title: "投资手记", section: .overview)
            }
            let owner = record.stockId.flatMap { workspace.company($0) }
            let title = (owner?.visibleName ?? "投资手记") + " · " + record.section.rawValue
            return AssistantContext(
                title: title, owner: owner?.id, section: record.section, recordKey: record.key,
                selection: isLocked && record.hasPrivateFigures ? nil : record.headline + "\n" + (record.body ?? ""))
        }
        if let id = stockID, let company = workspace.company(id), company.hidden != true {
            return AssistantContext(
                title: company.name + " · " + journalSection.rawValue, owner: id, section: journalSection,
                selection: workspace.plan(id)?.buyReason)
        }
        if tab == .journal || path.last == .allRecords || path.last == .funds {
            return AssistantContext(title: "投资手记", section: .overview)
        }
        let scope = activeScope ?? (tab == .today ? .list(.today) : .list(.inbox))
        return AssistantContext(
            title: workspace.title(for: scope), scope: scope, currentTask: taskDraft?.id,
            selection: taskDraft?.item.title)
    }
    func ask(_ token: String, include: Bool) {
        guard !assistantBusy, let input = assistantInput.nonempty else { return }
        var context = assistantContext
        if !include {
            context.selection = nil
            context.title = context.section?.rawValue ?? "待办"
        }
        let config = prefs
        let generation = studioGeneration
        let today = day
        assistantBusy = true
        assistantReply = nil
        assistantJob = Task { [weak self] in
            do {
                let answer = try await AssistantEngine.answer(
                    input, context: context, day: today, config: config, token: token, history: [])
                guard !Task.isCancelled, let self, self.studioGeneration == generation else { return }
                self.assistantBusy = false
                self.assistantSession.append(.init(role: "user", text: input, context: context.title))
                self.assistantSession.append(.init(role: "assistant", text: answer.reply, context: context.title))
                self.assistantReply = answer
                self.assistantInput = ""
                if config.keepChat {
                    let saved = Array(self.assistantSession.suffix(80))
                    self.update { w in
                        w.local.assistant = saved
                        w.local.workInProgress?["assistant-text"] = nil
                    }
                }
            } catch {
                guard !Task.isCancelled, self?.studioGeneration == generation else { return }
                self?.assistantBusy = false
                self?.message = error.localizedDescription
            }
        }
    }
    func actOnAnswer() {
        guard let answer = assistantReply, let action = answer.action else { return }
        let context = assistantContext
        hideAssistant()
        assistantReply = nil
        if action == "tasks", !answer.tasks.isEmpty {
            let proposal = Proposal(
                title: answer.tasks.count == 1 ? answer.tasks[0].title : "助手整理的计划", rows: answer.tasks, source: "助手"
            )
            if update({ w in
                w.pending.insert(proposal, at: 0)
                return true
            }) == true {
                editor = .proposal(proposal.id)
            }
        } else if action == "plan", let owner = context.owner {
            actionSeed = answer
            editor = .plan(owner)
        } else {
            let section: JournalSection
            switch action {
            case "review": section = .reviews
            case "trade": section = .trades
            case "article": section = .articles
            default: section = .ideas
            }
            actionSeed = answer
            editor = .journal(section, context.owner)
        }
    }
}

// An engine start alone cannot light up the waveform. Admit only samples from
// the active tap, including silent buffers, and ignore queued work after stop.
struct VoiceCapture {
    private var active: UUID?
    var isActive: Bool { active != nil }
    private(set) var meter: VoiceMeter?

    mutating func start(_ token: UUID) {
        active = token
        meter = nil
    }
    mutating func receive(_ level: Double, from token: UUID, at instant: ContinuousClock.Instant) {
        guard active == token else { return }
        if meter == nil { meter = VoiceMeter(started: instant) }
        meter?.append(level)
    }
    mutating func stop() {
        active = nil
        meter = nil
    }
}

struct VoiceMeter {
    // The quiet outline is stationary. Only samples from the current tap
    // animate it, with extra resolution for a softly spoken phrase.
    private static let bars: [(quiet: CGFloat, peak: CGFloat)] = [
        (3.7, 4), (5.4, 10), (7.4, 17), (4.9, 7), (6.4, 13), (8, 22),
        (6, 12), (4.5, 5), (5, 9), (7, 16), (5.5, 11), (3.7, 5)
    ]
    let started: ContinuousClock.Instant
    private(set) var levels = Array(repeating: 0.0, count: VoiceMeter.bars.count)

    mutating func append(_ level: Double) {
        levels.removeFirst()
        levels.append(level.isFinite ? min(1, max(0, level)) : 0)
    }

    func height(at index: Int, reducedMotion: Bool) -> CGFloat {
        let bar = Self.bars[index]
        let amplitude = CGFloat(levels[index].squareRoot()) * (reducedMotion ? 0.45 : 1)
        return bar.quiet + (bar.peak - bar.quiet) * amplitude
    }

    func elapsed(at now: ContinuousClock.Instant) -> String {
        VoiceHold.clock(Int(started.duration(to: now).components.seconds))
    }
}

enum VoiceHold {
    static let delay = Duration.milliseconds(360)
    static let moveLimit: CGFloat = 12
    static let gap: CGFloat = 13
    static let minimumWidth: CGFloat = 166
    static let minimumHeight: CGFloat = 39

    static func moved(_ translation: CGSize) -> Bool {
        hypot(translation.width, translation.height) > moveLimit
    }
    static func cancelling(_ translation: CGSize) -> Bool {
        translation.height < -56
    }
    static func clock(_ seconds: Int) -> String {
        let t = max(0, seconds)
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

// A final result may replace only the provisional text from the same release.
// The text binding invalidates this ticket even for an edit followed by undo.
struct VoiceDraft {
    func maySend(final: Bool, text: String) -> Bool {
        ticket != nil && final && prefix.isEmpty && text.nonempty != nil
    }
    private(set) var ticket: UUID?
    private var prefix = ""
    private var displayed = ""

    mutating func release(_ draft: String, partial: String) -> String {
        ticket = UUID()
        prefix = draft
        displayed = draft + partial
        return displayed
    }
    mutating func invalidate() { self = VoiceDraft() }

    mutating func finish(_ id: UUID, current: String, result: String, focused: Bool) -> String? {
        guard ticket == id else { return nil }
        defer { self = VoiceDraft() }
        guard focused, current == displayed else { return nil }
        return result.nonempty == nil ? displayed : prefix + result
    }
}

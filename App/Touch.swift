import SwiftUI
import UIKit

@MainActor
enum DragFeedback {
    static func lifted() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func changed() { UISelectionFeedbackGenerator().selectionChanged() }
    static func placed() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
}

struct RowPositions: PreferenceKey {
    static var defaultValue: [String: CGRect] { [:] }
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, b in b })
    }
}

// Resolve the visible task targets together in the page's coordinate space.
// A GeometryReader on every row also tracks every intermediate navigation frame.
private struct TaskDropAnchors: PreferenceKey {
    typealias Value = [String: Anchor<CGRect>]
    static var defaultValue: Value { [:] }
    static func reduce(value: inout Value, nextValue: () -> Value) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

extension View {
    func targetFrame(_ key: String) -> some View {
        background {
            if key != "unused" {
                GeometryReader { proxy in
                    Color.clear.preference(key: RowPositions.self, value: [key: proxy.frame(in: .global)])
                }
            }
        }
    }
    func taskDropFrame(_ key: String?) -> some View {
        background {
            if let key {
                Color.clear.anchorPreference(key: TaskDropAnchors.self, value: .bounds) { [key: $0] }
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
    func resolveTaskDropFrames(active: Bool) -> some View {
        // Gate the page once so a departing list stops contributing drop
        // frames without toggling each row's lift state during the animation.
        backgroundPreferenceValue(TaskDropAnchors.self) { anchors in
            if active && !anchors.isEmpty {
                GeometryReader { page in
                    let origin = page.frame(in: .global).origin
                    let frames = anchors.mapValues { anchor in
                        page[anchor].offsetBy(dx: origin.x, dy: origin.y)
                    }
                    Color.clear.preference(key: RowPositions.self, value: frames)
                }.allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
    @ViewBuilder fileprivate func liftTarget(_ anchor: RowAnchor, enabled: Bool) -> some View {
        switch anchor {
        case .task, .heading: taskDropFrame(enabled ? anchor.key : nil)
        default: targetFrame(enabled ? anchor.key : "unused")
        }
    }
    func lifted(_ target: RowAnchor, _ label: String, enabled: Bool = true) -> some View {
        modifier(LiftModifier(anchor: target, label: label, enabled: enabled))
    }
    func makesRoom(for anchor: RowAnchor, section: Bool = false) -> some View {
        modifier(ReorderMotion(anchor: anchor, section: section))
    }
    func swipePage(_ enabled: Bool = true, action: @escaping (Int) -> Void) -> some View {
        background {
            TouchReader(active: enabled, onRelease: { dx in if abs(dx) >= 48 { action(dx < 0 ? 1 : -1) } })
        }
    }
}

private struct ReorderMotion: ViewModifier {
    @Environment(AppStore.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduced
    let anchor: RowAnchor
    let section: Bool
    func body(content: Content) -> some View {
        let drag = app.drag
        let applies = drag?.liftingSection == section
        let shift = applies ? drag?.shifts[anchor] ?? 0 : 0
        let lifted = applies && drag?.source == anchor && drag?.cancel == false
        content
            .opacity(lifted ? 0.001 : 1)
            .offset(y: shift)
            .animation(reduced || drag == nil ? nil : .easeOut(duration: 0.17), value: shift)
    }
}

private struct LiftModifier: ViewModifier {
    @Environment(AppStore.self) var app
    let anchor: RowAnchor
    let label: String
    var enabled: Bool
    func body(content: Content) -> some View {
        let allowed =
            enabled && !app.isSelecting && !app.composing && app.taskDraft == nil && !app.activePanel
            && !app.showMenu && app.editor == nil && !app.assistantOpen
        content.disabled(app.drag?.source == anchor)
            .background {
                if case .folder = anchor, app.drag?.source == .insert, app.drag?.target == anchor {
                    RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
                        .fill(Color.surfaceTint).allowsHitTesting(false)
                }
            }
            .makesRoom(for: anchor)
            .liftTarget(anchor, enabled: allowed)
            .accessibilityActions {
                if allowed {
                    Button("上移") { app.accessibleMove(anchor, label: label, up: true) }
                    Button("下移") { app.accessibleMove(anchor, label: label, up: false) }
                }
            }
    }
}

/// Observes the row without covering its buttons. Horizontal recognition fails before vertical scrolling.
struct TouchReader: UIViewRepresentable {
    var active = true
    var onSlide: ((CGFloat) -> Void)?
    var onRelease: ((CGFloat) -> Void)?
    var acceptsSlide: ((CGPoint) -> Bool)?
    var acceptsHold: ((CGPoint) -> Bool)?
    var onLift: ((CGPoint, UIGestureRecognizer.State) -> Void)?
    var onBack: ((CGFloat, CGFloat, UIGestureRecognizer.State) -> Void)?
    func makeUIView(context: Context) -> TouchSensor {
        let sensor = TouchSensor()
        sensor.isUserInteractionEnabled = false
        sensor.configure(self, canReturn: context.environment.cxCanReturn)
        return sensor
    }
    func updateUIView(_ uiView: TouchSensor, context: Context) {
        uiView.configure(self, canReturn: context.environment.cxCanReturn)
    }
    static func dismantleUIView(_ uiView: TouchSensor, coordinator: ()) { uiView.detach() }
}
// A SwiftUI Button begins tracking before a stationary press has elapsed. Retain a
// candidate through that phase, but let touch movement fail it before ordinary scrolling.
private final class RowHold: UILongPressGestureRecognizer {
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}
final class TouchSensor: UIView, UIGestureRecognizerDelegate {
    var handler: TouchReader?
    private weak var owner: UIWindow?
    private var hold: UILongPressGestureRecognizer?
    private var swipe: UIPanGestureRecognizer?
    private var scrollTimer: CADisplayLink?
    private var lastPosition = CGPoint.zero
    private var pressOrigin = CGPoint.zero
    private weak var scrolling: UIScrollView?
    private weak var suspendedPan: UIPanGestureRecognizer?
    private func resumeScrolling() {
        suspendedPan?.isEnabled = true
        suspendedPan = nil
    }
    private var canReturn = false
    private var panStartX: CGFloat = 0
    func configure(_ options: TouchReader, canReturn: Bool) {
        self.canReturn = canReturn
        handler = options
        attach()
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        attach()
    }
    func detach() {
        resumeScrolling()
        scrollTimer?.invalidate()
        scrollTimer = nil
        scrolling = nil
        if let hold { owner?.removeGestureRecognizer(hold) }
        if let swipe { owner?.removeGestureRecognizer(swipe) }
        owner = nil
        hold = nil
        swipe = nil
    }
    private func attach() {
        if owner !== window { detach() }
        guard let opts = handler, let window else { return }
        owner = window
        if opts.onLift != nil && hold == nil {
            let gesture = RowHold(target: self, action: #selector(lifting(_:)))
            gesture.minimumPressDuration = 0.39
            gesture.allowableMovement = 10
            gesture.delegate = self
            gesture.cancelsTouchesInView = true
            window.addGestureRecognizer(gesture)
            hold = gesture
        }
        if (opts.onRelease != nil || opts.onBack != nil) && swipe == nil {
            let gesture = UIPanGestureRecognizer(target: self, action: #selector(sliding(_:)))
            gesture.maximumNumberOfTouches = 1
            gesture.delegate = self
            gesture.cancelsTouchesInView = true
            window.addGestureRecognizer(gesture)
            swipe = gesture
        }
        if hold?.isEnabled != opts.active { hold?.isEnabled = opts.active }
        if swipe?.isEnabled != opts.active { swipe?.isEnabled = opts.active }
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard handler?.active == true, let window else { return false }
        let point = touch.location(in: window)
        if gestureRecognizer === swipe { panStartX = point.x - window.bounds.minX }
        if handler?.onBack != nil {
            return (0...BackSwipe.width).contains(panStartX) && handler?.acceptsSlide?(point) != false
        }
        guard point.x > 18 else { return false }
        if gestureRecognizer === swipe && handler?.onRelease != nil {
            var view = touch.view
            while let current = view {
                if let scroll = current as? UIScrollView, scroll.isScrollEnabled,
                   scroll.contentSize.width > scroll.bounds.width + 1 { return false }
                view = current.superview
            }
        }
        if gestureRecognizer === hold {
            guard handler?.acceptsHold?(point) == true else { return false }
            // The SwiftUI label can sit in an isolated background hosting view. Use the
            // scrolling view under the actual finger, not a background view's ancestry.
            scrolling = nil
            var ancestor = touch.view
            while let current = ancestor {
                if let scroll = current as? UIScrollView, scroll.isScrollEnabled {
                    scrolling = scroll
                    break
                }
                ancestor = current.superview
            }
            return true
        }
        guard bounds.contains(touch.location(in: self)), handler?.acceptsSlide?(point) != false else { return false }
        var next: UIView? = self
        while let v = next {
            if v.isHidden || v.alpha < 0.04 { return false }
            if v.clipsToBounds && !v.bounds.contains(touch.location(in: v)) { return false }
            next = v.superview
        }
        return true
    }
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if let pan = recognizer as? UIPanGestureRecognizer {
            let v = pan.velocity(in: window)
            let back = BackSwipe.accepts(startX: panStartX, velocity: v)
            if handler?.onBack != nil { return back }
            if canReturn && back { return false }
            return abs(v.x) > abs(v.y) * 1.45
        }
        return true
    }
    // Wait for the edge pan to choose a direction before a scroll view claims it.
    // Outside the start area the back recognizer never receives the touch.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        guard handler?.onBack != nil, gestureRecognizer === swipe, let scroll = other.view as? UIScrollView
        else { return false }
        return other === scroll.panGestureRecognizer
    }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        if gestureRecognizer === hold {
            if let scroll = other.view as? UIScrollView, other === scroll.panGestureRecognizer { return false }
            return true
        }
        return handler?.onBack == nil && other.view is UIScrollView
    }
    @objc private func sliding(_ sender: UIPanGestureRecognizer) {
        let x = sender.translation(in: window).x
        if let back = handler?.onBack {
            back(x, sender.velocity(in: window).x, sender.state)
            return
        }
        switch sender.state {
        case .began, .changed: handler?.onSlide?(x)
        case .ended: handler?.onRelease?(x)
        default: handler?.onRelease?(0)
        }
    }
    @objc private func lifting(_ sender: UILongPressGestureRecognizer) {
        let p = sender.location(in: window)
        lastPosition = p
        if sender.state == .began {
            pressOrigin = p
            if let pan = scrolling?.panGestureRecognizer, pan.isEnabled {
                suspendedPan = pan
                pan.isEnabled = false
            }
            let timer = CADisplayLink(target: self, selector: #selector(scrollEdge))
            timer.add(to: .main, forMode: .common)
            scrollTimer = timer
        }
        handler?.onLift?(p, sender.state)
        if sender.state != .began && sender.state != .changed {
            scrollTimer?.invalidate()
            scrollTimer = nil
            resumeScrolling()
        }
    }
    @objc private func scrollEdge() {
        guard abs(lastPosition.y - pressOrigin.y) >= 8, let scroll = scrolling, let window else { return }
        let box = scroll.convert(scroll.bounds, to: window)
        let dy = max(0, lastPosition.y - box.maxY + 48) - max(0, box.minY + 48 - lastPosition.y)
        guard abs(dy) > 0.2 else { return }
        let low = -scroll.adjustedContentInset.top
        let high = max(low, scroll.contentSize.height - box.height + scroll.adjustedContentInset.bottom)
        scroll.contentOffset.y = min(high, max(low, scroll.contentOffset.y + max(-7, min(7, dy * 0.11))))
        handler?.onLift?(lastPosition, .changed)
    }
}

/// Only one long-press recognizer per window. Use the same live row frames for picking
/// up and dropping. This keeps the gesture alive if SwiftUI reuses a row while scrolling.
struct ReorderSensor: View {
    @Environment(AppStore.self) private var app
    let dock: DockLayout
    var body: some View {
        TouchReader(
            active: app.folderReveal == nil && !app.showMenu && app.editor == nil && !app.assistantOpen
                && !app.isSelecting && !app.composing && app.taskDraft == nil && !app.activePanel,
            acceptsHold: { point in
                guard app.drag == nil, let frame = app.hotspots["window"],
                    DockLayout.canLift(at: point, frame: frame, bottom: dock.bottom, home: app.isRoot,
                                       plus: app.hotspots["dock.plus"], barHeight: dock.homeHeight)
                else { return false }
                let anchor = app.row(at: point)
                dragTrace("touch y=\(Int(point.y)) hit=\(anchor != nil) frames=\(app.hotspots.count)")
                return anchor != nil
            },
            onLift: { point, phase in
                switch phase {
                case .began:
                    guard let anchor = app.row(at: point) else { return }
                    app.lift(anchor, label: app.rowName(anchor), at: point)
                    dragTrace("lift y=\(Int(point.y)) active=\(app.drag != nil)")
                case .changed: app.shiftLift(point)
                case .ended:
                    dragTrace("drop y=\(Int(point.y)) target=\(app.drag?.target != nil)")
                    app.releaseLift(point)
                default:
                    dragTrace("cancel")
                    app.drag = nil
                }
            }
        ).allowsHitTesting(false).accessibilityHidden(true)
    }
}

private func dragTrace(_ message: @autoclosure () -> String) {
    #if DEBUG && targetEnvironment(simulator)
        guard ProcessInfo.processInfo.arguments.contains("-ChaoXiScreens") else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cx-lift-test.log")
        var data = (try? Data(contentsOf: url)) ?? Data()
        data.append(contentsOf: (message() + "\n").utf8)
        try? data.write(to: url)
    #endif
}

extension AppStore {
    private func liftFrame(_ row: RowAnchor) -> CGRect? {
        guard var frame = hotspots[row.key] else { return nil }
        if drag?.liftingSection == true, case .heading = row, let block = hotspots["block:" + row.key] {
            frame.origin.y = block.minY
        }
        return frame
    }
    func row(at point: CGPoint) -> RowAnchor? {
        guard activeScope != nil || isRoot || path.last == .catalog else { return nil }
        // A touch on the plot or an empty area must never start a reorder.
        let hits = Set(
            hotspots.compactMap { key, rect in
                rect.contains(point) && key != "window" && key != "unused" ? key : nil
            })
        guard !hits.isEmpty else { return nil }
        if activeScope == .list(.upcoming), let area = hotspots["insertion.viewport"], !area.contains(point) {
            return nil
        }
        return liftRows.first { anchor in
            if dragScope == .list(.upcoming), case .heading = anchor { return false }
            return hits.contains(anchor.key)
        }
    }
    func rowName(_ anchor: RowAnchor) -> String {
        switch anchor {
        case .stock(let id): return workspace.company(id)?.name ?? "公司"
        case .folder(let kind, let id): return workspace.group(kind, id: id)?.name ?? kind.rawValue
        case .task(let id, _): return workspace.task(id)?.title ?? "待办"
        case .heading(let key):
            return pageBuckets(dragScope, filter: taskFilter, adding: nil).first { $0.id == key }?.title ?? "分组"
        case .insert: return "新建待办"
        }
    }
    private var dragScope: TaskScope { activeScope ?? .list(.today) }
    private var planLift: PlanLift? {
        guard activeScope == .list(.upcoming) else { return nil }
        return taskTargets(dragScope, filter: taskFilter, preview: false).plan
    }
    var liftRows: [RowAnchor] {
        guard !activePanel else { return [] }
        if activeScope != nil || (isRoot && tab == .today) {
            return taskTargets(dragScope, filter: taskFilter, preview: isRoot).rows
        }
        if tab == .journal && isRoot { return workspace.companies(holding).map { .stock($0.id) } }
        if tab == .tasks || path.last == .catalog {
            var result: [RowAnchor] = []
            for kind in Directory.allCases { result += workspace.groups(kind).map { .folder(kind, $0.id) } }
            return result
        }
        return []
    }
    private func permits(_ src: RowAnchor, _ dst: RowAnchor, plan: PlanLift? = nil) -> Bool {
        guard src != dst else { return false }
        if let plan { return plan.accepts(src, dst) }
        switch (src, dst) {
        case (.stock, .stock), (.heading, .heading): return true
        case (.task(_, let from), .task(_, let to)):
            if case .directory(.projects, _) = dragScope { return true }
            return from == to
        case (.task, .heading):
            if case .directory(.projects, _) = dragScope { return true }
            return false
        case (.folder(let a, let i), .folder(let b, let j)):
            guard a == b, let left = workspace.group(a, id: i), let right = workspace.group(b, id: j) else {
                return false
            }
            if a == .projects { return (left.status ?? "active") == (right.status ?? "active") }
            return true
        case (.insert, .task), (.insert, .heading): return true
        case (.insert, .folder) where isRoot && tab == .tasks: return true
        default: return false
        }
    }
    func lift(_ anchor: RowAnchor, label: String, at point: CGPoint) {
        guard drag == nil, !activePanel, !isSelecting, taskDraft == nil, editor == nil else { return }
        let plan = planLift
        let available = plan?.anchors ?? liftRows
        if plan != nil, case .heading = anchor { return }
        if anchor != .insert && !available.contains(where: { other in
            guard permits(anchor, other, plan: plan), liftFrame(other) != nil else { return false }
            if plan == nil, case .task(_, let bucket) = anchor, case .heading(let section) = other,
               bucket == section { return false }
            return true
        }) {
            notice("当前分组没有可移动的位置")
            return
        }
        DragFeedback.lifted()
        drag = LiftState(
            source: anchor, label: label, origin: point, position: point,
            sourceFrame: anchor == .insert ? nil : liftFrame(anchor), plan: plan)
    }
    func shiftLift(_ point: CGPoint) {
        guard var state = drag else { return }
        state.position = point
        let box = hotspots["window"] ?? CGRect(x: 0, y: 0, width: 400, height: 900)
        state.cancel =
            point.x < box.minX + 1 || point.x > box.maxX - 1 || point.y < box.minY - 12 || point.y > box.maxY + 10
        let dropArea = state.source == .insert || state.plan != nil ? hotspots["insertion.viewport"] : nil
        let overInbox = state.source == .insert && hotspots["inboxDrop"]?.insetBy(dx: -10, dy: -12).contains(point) == true
        if let viewport = dropArea, !(viewport.minY...viewport.maxY).contains(point.y), !overInbox {
            state.cancel = true
        }
        if state.plan != nil && hotspots["dock.plus"]?.contains(point) == true { state.cancel = true }
        let candidates = state.plan?.anchors ?? liftRows
        var closest: RowAnchor?
        var distance: CGFloat = state.plan == nil ? 84 : 16
        var after = false
        if !state.cancel {
            for row in candidates {
                let allowed = permits(state.source, row, plan: state.plan)
                guard allowed || state.plan != nil else { continue }
                guard let rect = liftFrame(row) else { continue }
                let block = state.liftingSection ? hotspots["block:" + row.key] : nil
                guard (block ?? rect).intersects(dropArea ?? box) else { continue }
                let match = state.dropGeometry(row: rect, section: block, insertInProject: dropArea != nil || state.plan != nil)
                // Keep the original row and ineligible deadline rows neutral. Never
                // snap to an adjacent date while the lifted row is still over one.
                if !allowed {
                    if match.distance == 0 { closest = nil; break }
                    continue
                }
                if match.distance < distance {
                    distance = match.distance
                    closest = row
                    after = match.after
                    if state.source == .insert, case .heading = row { after = true }
                }
            }
        }
        if state.source != .insert && abs(point.y - state.origin.y) < 12 { closest = nil }
        let inbox = !state.cancel && overInbox
        let slot = inbox ? "inbox" : closest.flatMap {
            LiftState.dropSlot(state.source, next: $0, after: after, rows: candidates, plan: state.plan)
        }
        if slot != nil && state.slot != slot { DragFeedback.changed() }
        let needsPreview = state.slot != slot || state.target != closest || state.after != after
        state.slot = slot
        state.target = slot == nil || inbox ? nil : closest
        state.after = after
        if needsPreview { state.preview(rows: candidates, frames: hotspots) }
        drag = state
    }
    func accessibleMove(_ src: RowAnchor, label: String, up: Bool) {
        let plan = planLift
        let expandedProject: Bool
        if case .directory(.projects, let id) = dragScope {
            expandedProject = prefs.foldedProjects?.contains(id) != true
        } else {
            expandedProject = false
        }
        let rows = (plan?.anchors ?? liftRows).filter { row in
            guard row == src || src.canReorderOffscreen(with: row, expandedProject: expandedProject)
                    || liftFrame(row) != nil else { return false }
            if case .task = src, case .heading = row { return false }
            // VoiceOver's “上移 / 下移” describes a reorder, not a calendar edit.
            if plan?.changedDay(src, row) != nil { return false }
            return row == src || permits(src, row, plan: plan)
        }
        guard let i = rows.firstIndex(of: src), rows.indices.contains(i + (up ? -1 : 1)) else { return }
        place(src, next: rows[i + (up ? -1 : 1)], after: !up)
    }
    func releaseLift(_ point: CGPoint) {
        shiftLift(point)
        guard let state = drag else { return }
        drag = nil
        if state.cancel { return }
        if state.slot == "inbox" {
            openList(.list(.inbox), adding: true)
            DragFeedback.placed()
            return
        }
        guard let target = state.target, permits(state.source, target, plan: state.plan) else { return }
        guard state.plan == planLift else {
            notice("计划已有变化，请重新拖动")
            return
        }
        place(state.source, next: target, after: state.after)
    }
    private func place(_ src: RowAnchor, next: RowAnchor, after: Bool) {
        let plan = planLift
        let rows = plan?.anchors ?? liftRows
        guard src == .insert || rows.contains(src),
            LiftState.dropSlot(src, next: next, after: after, rows: rows, plan: plan) != nil else { return }
        let dateNotice = plan?.changedDay(src, next).map { "已改到" + DayBoundary.display($0) }
        let previous = workspace.local
        defer {
            if workspace.local != previous || (src == .insert && composing) { DragFeedback.placed() }
        }
        switch (src, next) {
        case (.stock(let id), .stock(let target)):
            let rows = workspace.companies(holding).map(\.id)
            guard let i = rows.firstIndex(of: id), let j = rows.firstIndex(of: target) else { return }
            reorder(IndexSet(integer: i), j + (after ? 1 : 0))
        case (.folder(let kind, let id), .folder(_, let target)):
            let list = workspace.groups(kind)
            guard let i = list.firstIndex(where: { $0.id == id }),
                let j = list.firstIndex(where: { $0.id == target })
            else { return }
            perform("已调整" + kind.rawValue + "顺序") { book in
                _ = book.moveDirectory(kind, from: IndexSet(integer: i), to: j + (after ? 1 : 0))
            }
        case (.heading(let from), .heading(let to)):
            guard case .directory(.projects, let id) = dragScope else { return }
            perform("分组已移动") { try $0.moveHeading(id, from: from, to: to, after: after) }
        case (.task(let id, _), .task(let target, let section)):
            perform(dateNotice ?? "待办顺序已更新") {
                try $0.moveItem(id, nextTo: target, after: after, in: dragScope, targetBucket: section, day: day)
            }
        case (.task(let id, _), .heading(let section)):
            perform(dateNotice ?? (plan == nil ? "已移动到分组" : "待办顺序已更新")) {
                try $0.moveItem(id, nextTo: nil, after: false, in: dragScope, targetBucket: section, day: day)
            }
        case (.insert, .folder(let kind, let id)): openList(.directory(kind, id), adding: true)
        case (.insert, .task(let id, let group)):
            let scope = dragScope
            if activeScope == nil { openList(scope) }
            startInsertion(in: scope, group: group, relativeTo: id, after: after)
        case (.insert, .heading(let key)):
            startInsertion(in: dragScope, group: key)
        default: break
        }
    }
}
struct LiftFeedback: View {
    @Environment(AppStore.self) var app
    var body: some View {
        GeometryReader { g in
            if let drag = app.drag {
                let frame = drag.feedbackFrame(in: g.frame(in: .global))
                preview(drag)
                    .frame(width: frame.width, height: frame.height)
                    .plate(15).shadow(color: Color.action.opacity(0.12), radius: 10, y: 4)
                    .opacity(drag.cancel ? 0.5 : 1)
                    .position(x: frame.midX, y: frame.midY)
                    .accessibilityHidden(true).transaction { $0.animation = nil }
            }
        }
    }
    @ViewBuilder private func preview(_ drag: LiftState) -> some View {
        let destination = drag.target.flatMap { target -> String? in
            guard let stamp = drag.plan?.dates[target] else { return nil }
            if case .task(_, "deadline") = target { return nil }
            return DayBoundary.display(stamp).replacingOccurrences(of: " ", with: "")
        }
        if case .task(let id, _) = drag.source, let row = app.workspace.task(id), !drag.cancel {
            let scope = app.activeScope ?? .list(.today)
            let simple = app.isRoot && app.tab == .today
            TaskLine(
                row: row, scope: scope, simple: simple, selecting: false, showStar: isProject(scope),
                context: simple ? "" : app.workspace.rowContext(row, scope: scope, day: app.day),
                onEdit: {}, onSchedule: nil, onSelect: nil, planLabel: destination).allowsHitTesting(false).accessibilityHidden(true)
        } else {
            let hint = drag.target == nil ? "拖到目标位置" : drag.after ? "放在下方" : "放在上方"
            let title = drag.cancel ? "松开取消" : (destination ?? hint)
            HStack(spacing: 10) {
                Mark("drag22", 18, .fog)
                Text(drag.label).cx(15, .semibold).lineLimit(1)
                Spacer(minLength: 4)
                Text(title).cx(12).foregroundStyle(drag.cancel ? Color.danger : Color.action)
            }.padding(.horizontal, 15)
        }
    }
    private func isProject(_ scope: TaskScope) -> Bool {
        if case .directory(.projects, _) = scope { return true }
        return false
    }
}

// Dock drags originate outside the list, so the row long-press sensor has no scroll view.
struct InsertScroller: UIViewRepresentable {
    let app: AppStore
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) {
        view.app = app
        view.track(app.drag?.source == .insert && app.hotspots["insertion.viewport"] != nil)
    }
    static func dismantleUIView(_ view: Probe, coordinator: ()) { view.track(false) }

    final class Probe: UIView {
        weak var app: AppStore?
        private var link: CADisplayLink?
        func track(_ on: Bool) {
            if !on {
                link?.invalidate()
                link = nil
            } else if link == nil {
                let timer = CADisplayLink(target: self, selector: #selector(step))
                timer.add(to: .main, forMode: .common)
                link = timer
            }
        }
        @objc private func step() {
            guard let app, let drag = app.drag, drag.source == .insert, !drag.cancel,
                let box = app.hotspots["insertion.viewport"] else { return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let scroll = ancestor as? UIScrollView else { return }
            let y = drag.position.y
            let delta = max(0, y - box.maxY + 48) - max(0, box.minY + 48 - y)
            guard abs(delta) > 0.1 else { return }
            let minY = -scroll.adjustedContentInset.top
            let maxY = max(minY, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            let next = min(maxY, max(minY, scroll.contentOffset.y + delta * 0.11))
            guard abs(scroll.contentOffset.y - next) > 0.1 else { return }
            scroll.contentOffset.y = next
            app.shiftLift(drag.position)
        }
    }
}

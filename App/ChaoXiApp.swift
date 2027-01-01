import Combine
import LocalAuthentication
import SwiftUI
import UIKit

@main
struct ChaoXiApp: App {
    var body: some Scene {
        WindowGroup {
            StartView()
                .tint(Color.action)
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .environment(\.timeZone, DayBoundary.calendar.timeZone)
        }
    }
}

enum AssistantAppearance: String, CaseIterable {
    case light = "浅色", dark = "深色", system = "跟随系统"
    var override: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }
    static var key: String {
        #if DEBUG && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-ChaoXiScreens"), let i = args.firstIndex(of:"-TestStorage"),
           args.indices.contains(i+1), let id = UUID(uuidString:args[i+1]) { return "test.assistant." + id.uuidString }
        #endif
        return "layolink.assistant.appearance"
    }
}

struct StartView: View {
    @AppStorage(AssistantAppearance.key) private var assistantAppearance: AssistantAppearance = .light
    private var previewWidth: CGFloat? {
        #if DEBUG && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-ChaoXiScreens"), args.contains("-TestStorage"), args.contains("-CompactFixture") { return 320 }
        #endif
        return nil
    }
    @State private var updates = PhoneUpdates()
    @State private var app: AppStore?
    @State private var error: String?
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        Group {
            if let app {
                RootView().frame(width:previewWidth).environment(app).environment(updates).environment(\.cxLargerText, app.prefs.largerText)
                    .background {
                        SnapshotShield(protect: app.prefs.privateFigures || app.prefs.useBiometrics || app.path.last == .funds)
                            .frame(width: 0, height: 0).allowsHitTesting(false)
                    }
                    .sheet(isPresented: $updates.showing, onDismiss: updates.postpone) {
                        if let item = updates.release {
                            UpdateSheet(item: item)
                                .preferredColorScheme(assistantAppearance.override)
                                .tint(Color.action)
                        }
                    }
                    .environment(\.cxSmallerText, app.prefs.smallerText == true)
                    .task { await refresh(app) }
                    .onChange(of: PlanSession.Scope(app), initial: true) { _, _ in
                        PlanSession.shared.activate(app, foreground: phase == .active && !app.chatRequiresUnlock)
                    }
                    .onChange(of: phase == .active && !app.chatRequiresUnlock) { _, active in
                        PlanSession.shared.activate(app, foreground: active)
                    }
                    .onChange(of: QuickIntentRoute.available(app) && app.studio.cards.isEmpty && !app.isLocked) { _, available in
                        if available && phase == .active { QuickIntentRoute.handlePending() }
                    }
                    .onChange(of: app.tab) { _, _ in app.scheduleLink(immediate: true) }
                    .onChange(of: app.path) { _, _ in app.scheduleLink(immediate: true) }
                    .onChange(of: app.workspace.local.link?.enabled) { _, enabled in
                        guard app.testClock == nil else { return }
                        app.stopLinkWatch()
                        if enabled == true { app.resumeLink() }
                    }
            } else if let error {
                ContentUnavailableView {
                    Label("暂时无法打开叠应", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text(error + "\n已保留原文件。")
                } actions: {
                    Button("重试") { start() }
                }
            } else {
                VStack(spacing: 16) {
                    Image("LayoLinkSignature")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
                        .frame(height: 26)
                    ProgressView()
                }.task { start() }
            }
        }
        .preferredColorScheme(assistantAppearance.override)
        .onChange(of: phase) { _, phase in
            guard let app else { return }
            if phase == .active {
                app.fundsBackgrounded(false)
                QuickIntentRoute.handlePending()
                shareNotice(app)
                app.refreshDay()
                Task { await refresh(app) }
            } else {
                app.drag = nil
                if phase == .background {
                    if app.assistantOpen { app.hideAssistant() }
                    if app.path.last == .funds { app.editor = nil }
                    app.finishLink()
                    app.fundsBackgrounded(true)
                    if let draft = app.taskDraft, app.taskDraftChanged {
                        let scope = app.activeScope ?? .list(.today)
                        app.stash(draft, key: draft.existing ? "edit:" + draft.id : "new:" + scope.key)
                    }
                }
            }
        }
        .onReceive(Timer.publish(every: 25, on: .main, in: .common).autoconnect()) { _ in
            if phase == .active { app?.scheduleLink() }
        }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
            guard let app, phase == .active, app.testClock == nil else { return }
            Task { await updates.check(app) }
            app.refreshDay()
            if app.prefs.updatePrices && app.prefs.hasPriceService && app.canRefresh {
                let interval = TimeInterval(min(1440, max(5, app.prefs.refreshInterval ?? 15)) * 60)
                if app.now.timeIntervalSince(app.prefs.lastPrices ?? .distantPast) >= interval {
                    Task { await app.requestPrices(silent: true) }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in app?.refreshDay() }
        .onReceive(NotificationCenter.default.publisher(for: .cxOpenTask)) { event in
            guard let app, let key = event.object as? String, app.workspace.task(key) != nil else { return }
            app.openList(.list(.today))
            app.editTask(key)
        }
    }
    private func shareNotice(_ app: AppStore) {
        guard app.testClock == nil, !app.assistantOpen, !app.chatRequiresUnlock,
              let ids = try? ShareInbox.shared().identifiers(), !ids.isEmpty else { return }
        app.notice("有待核对的分享，轻点星光按钮打开助手")
    }
    private func start() {
        do {
            let model = try AppStore()
            model.reminderUpdate = { book in Task { await PhoneAlerts.shared.refresh(book) } }
            PhoneAlerts.shared.attach()
            QuickIntentRoute.current = model
            shareNotice(model)
            QuickIntentRoute.handlePending()
            model.linkWake = { [weak model] in model?.scheduleLink() }
            app = model
        } catch { self.error = error.localizedDescription }
    }
    private func refresh(_ app: AppStore) async {
        guard app.testClock == nil else { return }
        app.resumeLink()
        Task { await updates.check(app) }
        await app.refreshServices()
    }

}

struct RootView: View {
    @Environment(AppStore.self) private var app
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var voice = VoiceInput()
    @State private var keyboard = false
    private var editing: Bool { app.composing || app.taskDraft != nil }
    private var displayDock: Bool {
        if editing || app.isSelecting || app.activePanel || app.editor != nil { return false }
        if app.path.last == .funds && !app.fundsUnlocked { return false }
        if app.assistantOpen { return true }
        if app.path.last?.isSettingsScreen == true { return false }
        return true
    }
    private var canReturn: Bool {
        !app.path.isEmpty && !app.assistantOpen && !app.showMenu && app.editor == nil
            && !app.activePanel && !editing && !app.isSelecting && app.folderReveal == nil
            && app.drag == nil && app.message == nil && phase == .active && !lockedPage
    }
    private var lockedPage: Bool {
        guard app.prefs.useBiometrics && !app.accessGranted else { return false }
        if app.editingTrade { return true }
        switch app.path.last {
        case .funds, .record, .company, .allRecords, .studies, .rates, .tracking, .recycle, .transfer: return true
        default: return app.tab == .journal
        }
    }
    var body: some View {
        @Bindable var model = app
        GeometryReader { g in
            let dock = DockLayout(safeArea: g.safeAreaInsets.bottom, keyboard: keyboard,
                                  assistant: app.assistantReservesSpace, width: g.size.width)
            let extra = keyboard ? CGFloat(0) : g.safeAreaInsets.bottom
            let height = g.size.height + extra
            ZStack(alignment: .bottom) {
                Horizon(tab: app.tab, detail: !app.path.isEmpty)
                if lockedPage {
                    LockedPage().frame(maxHeight: .infinity)
                } else {
                    layers(width: g.size.width, height: height, dock: dock)
                        .allowsHitTesting(!app.assistantOpen && app.editor == nil)
                        .accessibilityHidden(app.assistantOpen || app.editor != nil || phase != .active)
                    if app.showMenu {
                        Color.surfaceMask.ignoresSafeArea()
                            .contentShape(Rectangle()).onTapGesture { app.showMenu = false }
                            .accessibilityHidden(true).transition(.opacity).zIndex(7)
                    }
                    if displayDock {
                        VStack(spacing: 10) {
                            if app.assistantOpen && app.spokenConversation == nil && (app.toast != nil || app.undo != nil) {
                                NoticeBar()
                            }
                            ActionDock(voice: voice, dock: dock, viewportHeight: g.size.height - dock.bottom, viewportWidth: g.size.width)
                                .padding(.horizontal, DockLayout.horizontalInset(for: g.size.width))
                        }.padding(.bottom, app.assistantOpen && dock.bottom > 18 ? dock.bottom - 6 : dock.bottom)
                            .background {
                                if app.assistantOpen {
                                    Horizon(tab: app.tab, detail: true).ignoresSafeArea(.container).allowsHitTesting(false)
                                }
                            }.zIndex(8)
                    }
                    if let reveal = app.folderReveal {
                        FolderTray(reveal: reveal).zIndex(35)
                    }
                    if app.drag != nil { LiftFeedback().allowsHitTesting(false).zIndex(12) }
                    if !app.showMenu && !(displayDock && app.assistantOpen) && (app.toast != nil || app.undo != nil) {
                        let barHeight = app.isRoot ? dock.homeHeight : DockLayout.orbDiameter(for: g.size.width)
                        NoticeBar().padding(.bottom, displayDock ? dock.bottom + barHeight + 12 : dock.editorBottom + 6)
                            .zIndex(30)
                    }
                }
                // A locked trade retains only its editor state. RecordEditor removes all sensitive controls.
                if let editor = app.editor, !lockedPage || app.editingTrade {
                    EditorScene(editor: editor).id(app.editorSession).zIndex(20)
                        .allowsHitTesting(!lockedPage && phase == .active)
                        .accessibilityHidden(lockedPage || phase != .active)
                }
                if phase != .active && (app.prefs.privateFigures || app.prefs.useBiometrics || app.path.last == .funds) {
                    ZStack {
                        Color.canvasEdge
                        VStack(spacing: 18) {
                            Mark("lock", 28, .action)
                                .frame(width: 68, height: 68)
                                .plate(34)
                            LayoBrandMark(height: 30)
                                .accessibilityHidden(true)
                        }
                    }
                    .ignoresSafeArea().zIndex(50)
                }
            }
            .modifier(FloatingChrome())
            .frame(width: g.size.width, height: height, alignment: .bottom)
            .environment(\.cxBottom, dock.editorBottom)
            .environment(\.cxPageMargin, PageSpacing.sideMargin(width: g.size.width))
            .coordinateSpace(name: "app")
            .targetFrame("window")
            .background {
                if !lockedPage && !app.assistantOpen && phase == .active { ReorderSensor(dock: dock) }
            }
            .onPreferenceChange(RowPositions.self) { positions in
                if app.hotspots != positions { app.hotspots = positions }
                if let reveal = app.folderReveal, positions[reveal.key] == nil { app.folderReveal = nil }
            }
            .onChange(of: phase) { _, phase in
                if phase != .active { app.folderReveal = nil; app.drag = nil }
            }
            .sensoryFeedback(.error, trigger: app.message) { _, next in next != nil }
            .animation(reduceMotion ? LayoMotion.reducedFade : LayoMotion.glassMorph, value: app.showMenu)
            .animation(reduceMotion ? LayoMotion.reducedFade : LayoMotion.glassMorph, value: app.isSelecting)
            .animation(reduceMotion ? LayoMotion.reducedFade : LayoMotion.glassMorph, value: app.assistantOpen)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: app.editor != nil)
            .animation(reduceMotion ? LayoMotion.reducedFade : LayoMotion.microTap, value: app.toast != nil)
            .tint(Color.sky).foregroundStyle(Color.ink)
            .font(.system(size: 15)).buttonStyle(.plain)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboard = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboard = false
        }
        .onChange(of: phase) { _, p in
            if p != .active {
                if app.voicePhase != .typing && app.assistantOpen { app.hideAssistant() }
            }
        }
        .onChange(of: app.protectedRequest) { _, requested in
            guard requested, app.protectedRequest else { return }
            app.protectedRequest = false
            guard let request = app.beginAuthentication() else { return }
            Task {
                if await app.authorizeFunds(request) { app.resumeProtectedPage() }
            }
        }
        .alert("叠应", isPresented: Binding(get: { app.message != nil }, set: { if !$0 { app.message = nil } })) {
            Button("知道了", role: .cancel) { app.message = nil }
        } message: {
            Text(model.message ?? "")
        }
    }
    @ViewBuilder func layers(width: CGFloat, height: CGFloat, dock: DockLayout) -> some View {
        @Bindable var model = app
        let reserveEditor = app.assistantReservesSpace
        let homeLayout = DockLayout.home(bottom: dock.bottom, assistant: reserveEditor, barHeight: dock.homeHeight)
        // The selection toolbar replaces the orbs without changing the scrollable extent.
        let floating = displayDock || app.isSelecting || app.editor != nil || app.taskDraft?.existing == true || app.activePanel
        let detail = DockLayout.detail(
            bottom: floating ? dock.bottom : dock.editorBottom, floating: floating,
            assistant: reserveEditor, editing: editing || app.isSelecting, barHeight: dock.homeHeight)
        let homeTail = dock.scrollPadding(for: homeLayout.tail)
        let detailTail = floating ? dock.scrollPadding(for: detail.tail) : detail.tail
        let inactiveTail = dock.scrollPadding(for: DockLayout.contentInset(bottom: dock.bottom, barHeight: dock.homeHeight))
        ZStack(alignment: .topLeading) {
            NavigationStack(path: $model.path) {
                home(app.tab)
                    .environment(\.cxPageMargin, PageSpacing.homeMargin(width: width))
                    .environment(\.cxScrollTail, homeTail)
                    .padding(.bottom, homeLayout.reserved)
                    .accessibilityElement(children: app.path.isEmpty ? .contain : .ignore)
                    .allowsHitTesting(app.path.isEmpty && !app.assistantOpen && !app.showMenu)
                    .accessibilityHidden(!app.path.isEmpty || app.editor != nil || app.showMenu)
                    .background {
                        NativeBackSwipeController(
                            enabled: canReturn,
                            compactWidth: width <= 360,
                            acceptsPoint: { point in
                                !displayDock || !["dock.plus", "dock.ai"].contains { app.hotspots[$0]?.contains(point) == true }
                            }
                        )
                    }
                    .navigationDestination(for: Screen.self) { page in
                        let active = app.path.last == page
                        let margin = active ? detail.reserved : 0
                        let covered = active && (app.editor != nil || app.showMenu)
                        screen(page)
                            .environment(\.cxActivePage, active)
                            .environment(\.cxScrollTail, active ? detailTail : inactiveTail)
                            .padding(.bottom, margin)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .background { Horizon(tab: app.tab, detail: true) }
                            .allowsHitTesting(active && !app.assistantOpen && !app.showMenu)
                            .accessibilityHidden(!active || covered)
                    }
            }
            if app.assistantOpen {
                Color.clear.contentShape(Rectangle()).onTapGesture {
                    // Keep intercepting background touches during a hold.
                    guard app.voicePhase == .typing else { return }
                    voice.cancel()
                    app.hideAssistant()
                }
                .frame(width: width, height: height)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .environment(\.cxCanReturn, canReturn)
        .background {
            // Preserve the extended 56pt back-swipe zone (e.g. empty lists) without competing
            // with UIKit's native edge pop recognizer or leaving a dead zone over left controls.
            TouchReader(
                active: canReturn,
                acceptsSlide: { point in
                    point.x > 12 && (!displayDock || !["dock.plus", "dock.ai"].contains { app.hotspots[$0]?.contains(point) == true })
                },
                onBack: { distance, speed, state in
                    if state == .ended, canReturn, BackSwipe.finishes(distance: distance, speed: speed, width: width) {
                        app.back()
                    }
                }
            ).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
    @ViewBuilder private func home(_ tab: AppTab) -> some View {
        switch tab {
        case .today: TaskPage(scope: .list(.today), embeddedHome: true)
        case .tasks: TaskDirectoryView()
        case .journal: PortfolioView()
        }
    }
    @ViewBuilder private func screen(_ screen: Screen) -> some View {
        switch screen {
        case .tasks(let scope): TaskPage(scope: scope)
        case .catalog: CatalogView()
        case .company(let id): CompanyView(stockID: id)
        case .record(let key): ReaderView(recordKey: key)
        case .proposals: ProposalList()
        case .allRecords: AllRecordsView()
        case .funds: FundsView()
        case .settings, .advanced: PreferenceView()
        case .appearance: AppearanceSettingsView()
        case .transfer: TransferView()
        case .service: ServiceView()
        case .rates: RatesView()
        case .tracking: TrackingView()
        case .studies: StudiesView()
        case .recycle: RecycleView()
        case .privacy: PrivacyView()
        }
    }
}

private struct NativeBackSwipeController: UIViewControllerRepresentable {
    let enabled: Bool
    let compactWidth: Bool
    let acceptsPoint: (CGPoint) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> HostController {
        let controller = HostController()
        controller.onAttach = { [weak coordinator = context.coordinator] nav in
            coordinator?.configure(nav: nav)
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: HostController, context: Context) {
        let coordinator = context.coordinator
        coordinator.enabled = enabled
        coordinator.compactWidth = compactWidth
        coordinator.acceptsPoint = acceptsPoint
        coordinator.configure(nav: uiViewController.navigationController)
    }

    final class HostController: UIViewController {
        var onAttach: ((UINavigationController?) -> Void)?
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            onAttach?(navigationController)
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            onAttach?(navigationController)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var enabled = false
        var compactWidth = false
        var acceptsPoint: (CGPoint) -> Bool = { _ in true }
        private weak var navigationController: UINavigationController?

        func configure(nav: UINavigationController?) {
            guard let nav else { return }
            navigationController = nav
            // Keep the system chevron and its native glass hit target, without a
            // different-width previous-page title on every push.
            for controller in nav.viewControllers where controller.navigationItem.backButtonDisplayMode != .minimal {
                controller.navigationItem.backButtonDisplayMode = .minimal
            }
            nav.interactivePopGestureRecognizer?.isEnabled = enabled
            nav.interactivePopGestureRecognizer?.delegate = self
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                nav.interactiveContentPopGestureRecognizer?.isEnabled = false
            }
            #endif
            if compactWidth {
                nav.viewRespectsSystemMinimumLayoutMargins = false
                nav.navigationBar.directionalLayoutMargins = NSDirectionalEdgeInsets(
                    top: 0, leading: 12, bottom: 0, trailing: 12
                )
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard enabled, let nav = navigationController, nav.viewControllers.count > 1 else { return false }
            let point = gestureRecognizer.location(in: nil)
            return acceptsPoint(point)
        }
    }
}

enum DeviceVerification {
    static var name: String {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            switch context.biometryType {
            case .faceID: return "面容 ID"
            case .touchID: return "触控 ID"
            case .opticID: return "视控 ID"
            default: return "设备密码"
            }
        }
        return "设备密码"
    }

}

struct LockedPage: View {
    @Environment(AppStore.self) var app

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Mark("lock", 28, .action)
                .frame(width: 68, height: 68)
                .plate(34)
            VStack(spacing: 6) {
                Text("投资手记已锁定").cx(18, .semibold).foregroundStyle(Color.ink)
                Text(DeviceVerification.name == "设备密码" ? "使用设备密码解锁投资手记" : "使用\(DeviceVerification.name)或设备密码解锁投资手记").cx(13).foregroundStyle(Color.muted)
            }
            Button { app.protectedRequest = true } label: {
                Text("验证身份").cx(15, .semibold).frame(width: 168, height: 45)
            }.buttonStyle(CapsuleActionStyle())
                .padding(.top, 4)
            Button("回到今天") { app.switchTab(.today) }.cx(14, .medium).foregroundStyle(Color.action).hitArea()
            Spacer()
            LayoBrandMark(height: 30)
                .accessibilityHidden(true)
                .padding(.bottom, 22)
        }.frame(maxWidth: .infinity)
    }
}
struct NoticeBar: View {
    @Environment(AppStore.self) var app
    var body: some View {
        let event = app.noticeID
        let canUndo = app.undo != nil || app.undoLocal != nil
        HStack(spacing: 10) {
            Mark(canUndo ? "Undo2" : "CircleCheck", 16, .action)
            Text(app.undo != nil ? "公司顺序已更新" : app.toast ?? "")
                .cx(13, .medium)
                .foregroundStyle(Color.ink)
                .lineLimit(2)
            if app.undo != nil {
                Button("撤销") { app.restoreOrder(event: event) }.cx(14, .semibold).foregroundStyle(Color.action).hitArea().cxID(
                    "undo.order")
            } else if app.undoLocal != nil {
                Button("撤销") { app.restoreLast(event: event) }.cx(14, .semibold).foregroundStyle(Color.action).hitArea().cxID(
                    "undo")
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16)
        .glassBar().id(event)
        .padding(.horizontal, 14)
        .transition(.opacity)
        .accessibilityElement(children: .contain)
    }
}

// A native sheet can sit above the SwiftUI root. Cover only the window that hosts
// this view, synchronously before it becomes inactive, including presented sheets.
private struct SnapshotShield: UIViewRepresentable {
    let protect: Bool
    final class Host: UIView {
        var protect = false
        private let cover = UIView()
        override init(frame: CGRect) {
            super.init(frame: frame)
            cover.backgroundColor = UIColor(Color.canvasEdge)
            cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            cover.accessibilityViewIsModal = true
            cover.isAccessibilityElement = true
            cover.accessibilityLabel = "内容已隐藏"
            NotificationCenter.default.addObserver(self, selector: #selector(hideContent),
                name: UIApplication.willResignActiveNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(revealContent),
                name: UIApplication.didBecomeActiveNotification, object: nil)
        }
        required init?(coder: NSCoder) { nil }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { revealContent() }
        }
        @objc private func hideContent() {
            guard protect, let window else { return }
            cover.frame = window.bounds
            window.addSubview(cover)
        }
        @objc private func revealContent() { cover.removeFromSuperview() }
    }
    func makeUIView(context: Context) -> Host { Host(frame: .zero) }
    func updateUIView(_ host: Host, context: Context) { host.protect = protect }
}

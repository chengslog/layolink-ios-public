import AVFoundation
import Combine
import SwiftUI
import UIKit

extension DockLayout {
    static var hasSystemGlass: Bool {
        #if compiler(>=6.2)
            if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }
}

private extension AppTab {
    var dockIcon: String {
        switch self {
        case .today: return "sun"
        case .tasks: return "yes"
        case .journal: return "chart"
        }
    }
}

// One weak connection per window. A page can change without recreating the bar,
// and the bar can disappear while the previous page stays alive for Back.
@MainActor
final class HomeDockEdge {
    private weak var interaction: (any UIInteraction)?
    weak var scrollView: UIScrollView? {
        didSet {
            #if compiler(>=6.2)
                if #available(iOS 26.0, *), oldValue !== scrollView {
                    (interaction as? UIScrollEdgeElementContainerInteraction)?.scrollView = scrollView
                }
            #endif
        }
    }

    func install(on host: UIView) {
        #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                if interaction?.view === host { return }
                if let interaction { interaction.view?.removeInteraction(interaction) }
                let edge = UIScrollEdgeElementContainerInteraction()
                edge.edge = .bottom
                edge.scrollView = scrollView
                host.addInteraction(edge)
                interaction = edge
            }
        #endif
    }

    func remove(from host: UIView) {
        guard let installed = interaction, installed.view === host else { return }
        host.removeInteraction(installed)
        interaction = nil
    }
}

private struct HomeDockEdgeKey: EnvironmentKey { static let defaultValue: HomeDockEdge? = nil }
extension EnvironmentValues {
    var homeDockEdge: HomeDockEdge? {
        get { self[HomeDockEdgeKey.self] }
        set { self[HomeDockEdgeKey.self] = newValue }
    }
}

// Placed inside the feed, not on top of it. Use only the nearest scroll ancestor.
struct HomeScrollSource: UIViewRepresentable {
    @Environment(\.homeDockEdge) private var edge

    final class Source: UIView {
        weak var edge: HomeDockEdge?
        private weak var owner: UIScrollView?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { attach() }
        }

        func attach() {
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let list = ancestor as? UIScrollView, let edge, owner !== list else { return }
            owner = list
            edge.scrollView = list
        }

        func detach() {
            if edge?.scrollView === owner { edge?.scrollView = nil }
            owner = nil
        }
    }

    func makeUIView(context: Context) -> Source {
        let source = Source(frame: .zero)
        source.isUserInteractionEnabled = false
        source.edge = edge
        return source
    }
    func updateUIView(_ source: Source, context: Context) {
        if source.edge !== edge {
            source.detach()
            source.edge = edge
        }
        source.attach()
    }
    static func dismantleUIView(_ source: Source, coordinator: ()) { source.detach() }
}

// Keep the three destinations in one system tab bar. The adjacent add button
// is an action with its own drag and hold gestures, never a fourth destination.
private struct SystemHomeTabs: UIViewRepresentable {
    @Environment(\.homeDockEdge) private var edge
    let dock: DockLayout
    let selection: AppTab
    let tint: Color
    let ink: Color
    let onSelect: @MainActor (AppTab) -> AppTab

    final class Host: UIView, UITabBarDelegate {
        let bar = UITabBar(frame: .zero)
        var dock: DockLayout?
        weak var edge: HomeDockEdge?
        var onSelect: (@MainActor (AppTab) -> AppTab)?

        override func layoutSubviews() {
            super.layoutSubviews()
            if let dock { bar.frame = dock.systemBarFrame(in: bounds) }
        }

        func show(_ tab: AppTab) {
            guard let index = AppTab.allCases.firstIndex(of: tab),
                  let items = bar.items, items.indices.contains(index),
                  bar.selectedItem !== items[index] else { return }
            bar.selectedItem = items[index]
        }

        func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
            guard let onSelect, AppTab.allCases.indices.contains(item.tag) else { return }
            // A protected investment page may still be awaiting authentication.
            // Keep the indicator on the actual page even after a rejected tap.
            show(onSelect(AppTab.allCases[item.tag]))
        }
    }

    func makeUIView(context: Context) -> Host {
        let host = Host(frame: .zero)
        let bar = host.bar
        bar.items = AppTab.allCases.enumerated().map { index, tab in
            let image = UIImage(named: "cx-" + tab.dockIcon) ?? UIImage(systemName: tab.symbol)
            let item = UITabBarItem(title: tab.rawValue, image: image?.withRenderingMode(.alwaysTemplate), tag: index)
            item.accessibilityIdentifier = "tab." + tab.testID
            return item
        }
        bar.delegate = host
        host.addSubview(bar)
        return host
    }

    func updateUIView(_ host: Host, context: Context) {
        host.onSelect = onSelect
        if host.edge !== edge {
            host.edge?.remove(from: host)
            host.edge = edge
            edge?.install(on: host)
        }
        if host.dock?.bottom != dock.bottom {
            host.dock = dock
            host.setNeedsLayout()
        }
        let accent = UIColor(tint), label = UIColor(ink)
        if host.bar.tintColor != accent { host.bar.tintColor = accent }
        if host.bar.unselectedItemTintColor != label { host.bar.unselectedItemTintColor = label }
        host.show(selection)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Host, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: width, height: dock.homeHeight)
    }

    static func dismantleUIView(_ host: Host, coordinator: ()) {
        host.edge?.remove(from: host)
        host.bar.delegate = nil
        host.onSelect = nil
    }
}

private struct DockGlassGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    @ViewBuilder var body: some View {
        #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                // Keep the navigation capsule and the round add button separate.
                GlassEffectContainer(spacing: 0) { content() }
            } else {
                content()
            }
        #else
            content()
        #endif
    }
}

private struct ComposerGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:26,style:.continuous)
        Group {
            if opaque {
                content.background(Color(uiColor:.secondarySystemBackground),in:shape)
            } else {
                #if compiler(>=6.2)
                if #available(iOS 26.0, *) {
                    content.glassEffect(.regular,in:shape)
                } else {
                    content.background(.ultraThinMaterial,in:shape)
                }
                #else
                content.background(.ultraThinMaterial,in:shape)
                #endif
            }
        }.overlay {
            shape.strokeBorder(LinearGradient(colors:[
                .white.opacity(scheme == .dark ? 0.32 : 0.9),
                .primary.opacity(opaque ? 0.22 : 0.11)
            ],startPoint:.top,endPoint:.bottom),lineWidth:0.7).allowsHitTesting(false)
        }
    }
}

struct ActionDock: View {
    @Environment(AppStore.self) var app
    let voice: VoiceInput
    let dock: DockLayout
    let viewportHeight: CGFloat
    let viewportWidth: CGFloat
    private var entryMargin: CGFloat { max(0,min(42,viewportWidth * 0.08) - 14) }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionMotion
    @State private var waiting: Task<Void, Never>?
    @GestureState private var touching = false
    @State private var tracking = false
    @State private var ignoreUntilLift = false
    @State private var moved = false
    @Environment(\.scenePhase) private var scene
    @State private var recording = false
    @State private var continuous = false
    @State private var spokenTurns: [String] = []
    @State private var muted = false
    @State private var finishing = false
    @State private var attachments = false
    @State private var importing = false
    @State private var take = ConversationTake()
    @State private var silence: Task<Void,Never>?
    @State private var include = false
    @State private var referencePrompt: String?
    private var outboundReferences: String {
        guard [.plan,.compatible].contains(app.studioOptions.provider) else { return "" }
        var lines: [String] = []
        if include, let text = app.assistantContext.selection?.nonempty { lines.append(app.assistantContext.title + "\n" + text) }
        if app.studio.consumed != true, let text = app.studio.material.nonempty { lines.append("材料\n" + text) }
        for card in app.revisionCards {
            let values = card.values.keys.sorted().map { $0 + " " + card[$0] }
            lines.append(card.kind.rawValue + " · " + values.joined(separator:"，"))
        }
        guard !lines.isEmpty else { return "" }
        let service = app.studioOptions.provider == .compatible ? app.prefs.endpoint : "ChatGPT"
        return ([service,app.assistantInput] + lines).joined(separator:"\n\n")
    }
    @State private var showService = false
    @State private var authorizing = false
    @State private var showHistory = false
    @State private var verifying = false
    @State private var unlockAttempt: UUID?
    @State private var voiceReport = ""
    @FocusState private var typing: Bool
    var left: Bool { app.workspace.local.leftHanded }
    var typingNow: Bool { app.voicePhase == .typing }
    var body: some View {
        VStack(alignment:left ? .leading : .trailing,spacing:0) {
            if typingNow {
                Group {
                    if showService { ServiceView(onBack:{ showService = false }) }
                    else { conversation }
                }
                    .task {
                        await Task.yield()
                        #if DEBUG && targetEnvironment(simulator)
                        if app.testClock != nil && ProcessInfo.processInfo.arguments.contains("-CardLayoutTest") { return }
                        #endif
                        if typingNow && !continuous && !recording && !app.assistantBusy { typing = true }
                    }
                    .accessibilityHidden(continuous).allowsHitTesting(!continuous)
                    .overlay { if continuous { livePanel } }
                    .background(Color(uiColor:.systemBackground).ignoresSafeArea())
                    .padding(.horizontal,-DockLayout.sideInset)
            } else {
                DockGlassGroup {
                    ZStack(alignment: left ? .bottomLeading : .bottomTrailing) {
                        if app.drag?.source == .insert {
                            HStack {
                                if left { Spacer(minLength: 0) }
                                HStack(spacing: 5) {
                                    Mark("bag", 18)
                                    Text("收件箱").cx(14, .semibold).foregroundStyle(Color.action)
                                }
                                .padding(.horizontal, 15).frame(height: 48).glassBar().targetFrame("inboxDrop")
                                if !left { Spacer(minLength: 0) }
                            }
                        } else if !app.assistantReservesSpace && app.isRoot {
                            tabs.padding(left ? .leading : .trailing, DockLayout.actionSpace + DockLayout.height + 8)
                                .opacity(app.showMenu ? 0.55 : 1)
                                .allowsHitTesting(!app.showMenu).accessibilityHidden(app.showMenu)
                                .transition(.opacity)
                        } else {
                            Color.clear.frame(height: 1).allowsHitTesting(false)
                        }
                        HStack(spacing:8) {
                            if left { plusButton.targetFrame("dock.plus") }
                            if app.drag == nil {
                                Button {
                                    if !verifySharedChat() { activateKeyboard() }
                                } label: {
                                    actionCircle("Sparkles")
                                }.buttonStyle(.plain).accessibilityLabel("打开助手").cxID("assistant.open")
                            }
                            if !left { plusButton.targetFrame("dock.plus") }
                        }
                    }.frame(maxWidth: .infinity)
                        .frame(height: app.isRoot ? dock.homeHeight : DockLayout.height, alignment: .bottom)
                }
            }
        }
        .onDisappear {
            unlockAttempt = nil
            abortTouch()
        }
        .onChange(of: scene) { _, phase in
            if phase == .background { unlockAttempt = nil }
            if phase == .active && voiceReport.contains("语音识别") { voiceReport = VoiceInput.permissionStatus }
            if phase != .active { interruptSpeech(); abortTouch() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: RunLoop.main)) { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            interruptSpeech()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification).receive(on: RunLoop.main)) { _ in
            interruptSpeech()
        }
        .onChange(of:voice.transcript) { _, text in
            silence?.cancel()
            guard continuous, recording, !muted, !text.isEmpty else { return }
            silence = Task { @MainActor in
                do { try await Task.sleep(for:.milliseconds(1500)) } catch { return }
                finishSpeech(send:true)
            }
        }
        .onChange(of:voice.completedToken) { _, token in
            if token != nil && recording && !finishing { finishSpeech(send:continuous) }
        }
        .onChange(of: app.voicePhase, initial: true) { _, phase in
            if phase == .typing { typing = !continuous && !recording }
            if phase == .inactive {
                // An external close must not rearm the same finger before lift.
                continuous = false
                showService = false
                attachments = false
                abortTouch()
                typing = false
                showHistory = false
                include = false
                voiceReport = ""
            }
        }
    }
    @ViewBuilder private var tabs: some View {
        if dock.systemTabs {
            SystemHomeTabs(dock: dock, selection: app.tab, tint: .action, ink: .ink) { target in
                guard app.isRoot, !app.showMenu, !app.assistantOpen, app.drag == nil else { return app.tab }
                app.switchTab(target)
                return app.tab
            }
            .frame(maxWidth: .infinity).frame(height: dock.homeHeight)
        } else {
            compatibilityTabs
        }
    }
    private var compatibilityTabs: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { tab in
                let selected = app.tab == tab
                Button {
                    app.switchTab(tab)
                } label: {
                    VStack(spacing: 2) {
                        Mark(tab.dockIcon, 23, selected ? .sky : .ink)
                        Text(tab.rawValue).cx(11, selected ? .medium : .regular).foregroundStyle(
                            selected ? Color.sky : Color.ink)
                    }.frame(maxWidth: .infinity, minHeight: 50)
                        .background {
                            if selected {
                                Capsule().fill(Color.ink.opacity(0.075))
                                    .matchedGeometryEffect(id: "selection", in: selectionMotion)
                            }
                        }
                        .contentShape(Capsule())
                }.cxID("tab." + tab.testID).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(4).dockGlass(in: Capsule())
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: app.tab)
    }
    private func actionCircle(_ icon: String) -> some View {
        Mark(icon,26,.action)
            .frame(width:DockLayout.height,height:DockLayout.height)
            .dockGlass(in:Circle()).contentShape(Circle())
    }
    private var plusButton: some View {
        actionCircle("plus")
            .opacity(app.drag?.source == .insert ? 0.32 : 1)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($touching) { _, value, _ in value = true }
                    .onChanged { value in dragChanged(value) }.onEnded { value in released(value) }
            )
            .onChange(of: touching) { _, down in
                // A system cancellation can reset GestureState without delivering onEnded.
                if !down && tracking && !typingNow { abortTouch() }
                if !down { ignoreUntilLift = false }
            }
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel("添加")
            .accessibilityHint("轻点新建，长按开始单次听写")
            .accessibilityAction { addItem() }
            .accessibilityAction(named:"单次听写") {
                if !verifySharedChat() { activateKeyboard(); beginSpeech() }
            }
            .cxID("add")
    }
    private func addItem() {
        guard !app.assistantBusy else { return }
        app.newItem()
    }
    private func abandonResult() {
        take.cancel(mute:continuous && muted)
        silence?.cancel()
        recording = false
        finishing = false
        voice.cancel()
    }
    private func abortTouch() {
        if tracking && touching { ignoreUntilLift = true }
        waiting?.cancel()
        tracking = false
        if moved && app.drag?.source == .insert { app.drag = nil }
        abandonResult()
    }
    private func verifySharedChat() -> Bool {
        guard app.chatRequiresUnlock else { return false }
        guard !verifying, let request = app.beginAuthentication() else { return true }
        tracking = false
        verifying = true
        let attempt = UUID()
        unlockAttempt = attempt
        Task { @MainActor in
            defer { verifying = false }
            guard await app.authorizeFunds(request), unlockAttempt == attempt,
                scene != .background, !app.chatRequiresUnlock else { return }
            activateKeyboard()
        }
        return true
    }
    private func dragChanged(_ data: DragGesture.Value) {
        guard !typingNow, !verifying, !ignoreUntilLift, scene == .active else { return }
        if !tracking {
            tracking = true
            moved = false
            if app.assistantBusy { tracking = false; return }
            if app.showMenu { return }
            waiting?.cancel()
            waiting = Task { @MainActor in
                do { try await Task.sleep(for: VoiceHold.delay) } catch { return }
                guard !Task.isCancelled, tracking, !moved, scene == .active,
                    !app.showMenu, app.drag == nil, !app.assistantBusy else { return }
                if verifySharedChat() { return }
                abandonResult()
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                tracking = false
                activateKeyboard()
                beginSpeech()
            }
        }
        if app.showMenu || app.assistantBusy { return }
        if !moved && VoiceHold.moved(data.translation) {
            waiting?.cancel()
            moved = true
            if app.activeScope != nil || (app.isRoot && app.tab != .journal) {
                app.lift(.insert, label: "新建待办事项", at: data.startLocation)
            }
        }
        if moved && app.drag?.source == .insert { app.shiftLift(data.location) }
    }
    private func released(_ data: DragGesture.Value) {
        ignoreUntilLift = false
        guard tracking else { return }
        tracking = false
        waiting?.cancel()
        waiting = nil
        if app.showMenu {
            if hypot(data.translation.width, data.translation.height) < 24 { app.showMenu = false }
            return
        }
        if moved {
            if app.drag?.source == .insert { app.releaseLift(data.location) }
            return
        }
        guard scene == .active, !app.assistantBusy else { abortTouch(); return }
        addItem()
    }
    private func activateKeyboard() {
        app.folderReveal = nil
        app.refreshDay()
        app.assistantOpen = true
        app.voicePhase = .typing
        typing = true
    }
    private func submit() {
        attachments = false
        abandonResult()
        guard !importing, !app.assistantBusy, app.assistantInput.nonempty != nil else { return }
        let references = outboundReferences
        if !references.isEmpty {
            if continuous { leaveLive() }
            referencePrompt = references
            typing = false
            return
        }
        sendReviewedInput()
    }
    private func sendReviewedInput() {
        voiceReport = ""
        typing = false
        showHistory = false
        let phrase = app.assistantInput
        let provider = app.studioOptions.provider
        let context = continuous && app.studioOptions.context
        app.submitStudio(include:include,spoken:context ? spokenTurns : [])
        // Local responses can finish between two SwiftUI renders.
        if continuous {
            let id = take.id
            Task { @MainActor in
                while app.assistantBusy && id == take.id {
                    try? await Task.sleep(for:.milliseconds(100))
                }
                guard id == take.id, continuous, !muted, typingNow, scene == .active else { return }
                if app.assistantInput.isEmpty && app.message == nil && app.studio.cards.isEmpty {
                    if context && provider != .local && provider == app.studioOptions.provider && app.report.text.isEmpty,
                       let answer = app.assistantReply?.reply.nonempty {
                        spokenTurns = Array((spokenTurns + [String(phrase.prefix(500)) + "\n" + String(answer.prefix(800))]).suffix(4))
                    }
                    beginSpeech()
                }
                else { leaveLive() }
            }
        }
    }
    private func beginSpeech() {
        guard typingNow, !importing, !app.assistantBusy, !finishing, !authorizing, scene == .active else { continuous = false; return }
        showHistory = false
        attachments = false
        voiceReport = ""
        typing = false
        voice.begin(enabled:app.prefs.useSpeech)
        guard voice.live else {
            voiceReport = VoiceInput.denied ? VoiceInput.permissionStatus :
                (app.prefs.useSpeech ? voice.hint : "听写未开启，可继续打字")
            continuous = false
            typing = true
            return
        }
        take.begin(live:continuous)
        recording = true
        typing = false
    }
    private func interruptSpeech() {
        guard recording || continuous else { return }
        if recording { app.assistantInput += voice.transcript }
        abandonResult()
        continuous = false
        voiceReport = "听写中断，已保留文字"
    }
    private func finishSpeech(send: Bool) {
        guard recording, !finishing else { return }
        finishing = true
        silence?.cancel()
        let id = take.id
        let token = voice.endCapture()
        Task { @MainActor in
            guard let result = await voice.finish(token), typingNow else {
                if id == take.id { abandonResult(); continuous = false }
                return
            }
            guard let completed = take.finish(id,draft:app.assistantInput,text:result.text,final:result.final,send:send && result.failure == nil) else { return }
            recording = false
            finishing = false
            app.assistantInput = completed.draft
            if let error = result.failure { voiceReport = error; leaveLive() }
            else if result.text.isEmpty || (send && continuous && !completed.send) {
                voiceReport = result.text.isEmpty ? "没听清，请重试" : "听写未完成，请核对后发送"
                leaveLive()
            } else if completed.send { submit() }
            else { typing = true }
        }
    }
    private func leaveLive() {
        if recording { app.assistantInput += voice.transcript }
        abandonResult()
        continuous = false
        muted = false
        typing = true
    }
    private var voiceBlue: Color { Color(cx: 0x3666EF) }
    private func control(_ symbol:String, _ label:String, blue:Bool = false, action:@escaping () -> Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:18,weight:.medium))
                .foregroundStyle(blue ? Color.white : Color.primary)
                .frame(width:36,height:36).background(blue ? voiceBlue : Color.clear,in:Circle())
                .frame(width:44,height:44).contentShape(Rectangle())
        }.accessibilityLabel(label)
    }
    private var assistantEntry: some View {
        HStack(spacing:0) {
            if recording { control("xmark","取消本次听写") { abandonResult(); typing = true }.cxID("speech.cancel") }
            else { control("plus","添加附件") { showHistory = false
                voiceReport = ""
                withAnimation(reduceMotion ? nil : .snappy(duration:0.2)) { attachments.toggle() } }.disabled(app.assistantBusy).cxID("assistant.attach") }
            ZStack {
                TextField("告诉叠应…",text:Binding(get:{ app.assistantInput },set:{ if !recording { app.studioFailure = nil; app.assistantInput = $0 } }),axis:.vertical)
                    .lineLimit(1...4).cx(17).focused($typing)
                    .onChange(of:app.assistantInput) { _, _ in if attachments { attachments = false } }
                    .disabled(app.assistantBusy || recording).opacity(recording ? 0 : 1).cxID("assistant.input")
                if recording && voice.meter == nil { Text("正在连接麦克风…").cx(13) }
                if recording, let meter = voice.meter {
                    HStack(spacing:3) {
                        ForEach(meter.levels.indices,id:\.self) { i in
                            Capsule().frame(maxWidth:4).frame(height:meter.height(at:i,reducedMotion:reduceMotion))
                        }
                    }.animation(reduceMotion ? nil : .linear(duration:0.1),value:meter.levels)
                }
            }
            if app.assistantBusy {
                control("stop.fill","停止生成") { app.stopStudio("已停止，输入已保留。") }
                    .cxID("assistant.stop")
            } else if finishing { ProgressView().padding() }
            else if recording {
                control("checkmark","停止并编辑",blue:true) { finishSpeech(send:false) }.cxID("speech.edit")
            } else {
                control("mic","单次听写") { beginSpeech() }.cxID("assistant.mic")
                if app.assistantInput.nonempty == nil {
                    control("waveform","连续语音",blue:true) { continuous = true; muted = false; beginSpeech() }.cxID("assistant.live")
                } else {
                    control("arrow.up","发送",blue:true) { submit() }.cxID("assistant.send")
                }
            }
        }.padding(.horizontal,6).padding(.vertical,4)
            .modifier(ComposerGlass())
            .padding(.horizontal,entryMargin)
            .layoutPriority(1)
    }
    private var livePanel: some View {
        VStack(spacing:22) {
            Spacer()
            TimelineView(.animation(minimumInterval:1/30,paused:reduceMotion || muted)) { tick in
                let phase = reduceMotion || muted ? 0 : sin(tick.date.timeIntervalSinceReferenceDate * 2)
                let level = voice.meter?.levels.last ?? 0
                Circle().fill(LinearGradient(colors:[voiceBlue,voiceBlue.opacity(0.64),.white,voiceBlue.opacity(0.32)],
                    startPoint:.topLeading,endPoint:.bottomTrailing))
                    .frame(width:188,height:188).scaleEffect(CGFloat(1 + phase * 0.05 + level * 0.13))
                    .saturation(muted ? 0 : 1).shadow(color:voiceBlue.opacity(0.18),radius:24)
            }
            Text(muted ? "已静音" : app.assistantBusy ? app.studioProgress : voice.transcript.nonempty ?? app.assistantReply?.reply ?? "正在听…")
                .lineLimit(5).multilineTextAlignment(.center).padding(.horizontal)
            Spacer()
            HStack {
                if app.assistantBusy {
                    Button("停止") { app.stopStudio("已停止，输入已保留。"); leaveLive() }
                }
                Button("切换文字") { leaveLive() }.padding().frame(maxWidth:.infinity).background(.thinMaterial,in:Capsule())
                control(muted ? "mic.slash" : "mic",muted ? "恢复" : "静音") {
                    muted.toggle()
                    if muted { app.assistantInput += voice.transcript; abandonResult() }
                    else if app.assistantInput.nonempty != nil { leaveLive() }
                    else { beginSpeech() }
                }.disabled(app.assistantBusy)
                control("xmark","返回聊天") { leaveLive() }.cxID("speech.close")
            }.padding()
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(uiColor:.systemBackground))
    }
    private var historyToggle: some View {
        IconTap("History", "会话记录", size: 19, color: showHistory ? .sky : .muted) {
            abandonResult()
            typing = false
            attachments = false
            showHistory.toggle()
        }.cxID("assistant.history")
    }
    @ViewBuilder private var conversation: some View {
        let online = [.plan,.compatible].contains(app.studioOptions.provider)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                control("chevron.left","返回") { interruptSpeech(); app.hideAssistant() }.cxID("assistant.close")
                Text("叠应").cx(17,.semibold)
                Button {
                    typing = false
                    attachments = false
                    showService = true
                } label: {
                    Text(app.studioOptions.provider.rawValue).cx(13, .medium)
                    .foregroundStyle(online ? Color.auxiliary : Color.muted)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(online ? Color.auxiliary.opacity(0.11) : Color.surfaceControl, in: Capsule())
                }.frame(minHeight:44).cxID("assistant.service").disabled(importing || recording || app.assistantBusy)
                Spacer(minLength: 0)
                if app.assistantContext.selection?.nonempty != nil {
                    Button { include.toggle() } label: {
                        HStack(spacing: 4) {
                            if include { Mark("check", 11, .sky) }
                            Text(include ? "已引用" : "引用正文").cx(11, include ? .semibold : .medium)
                                .foregroundStyle(include ? Color.sky : Color.muted)
                        }
                        .padding(.horizontal, 9).frame(minHeight: 26)
                        .background(include ? Color.surfaceTint : Color.surfaceControl, in: Capsule())
                        .hitArea(48, 38)
                    }.disabled(app.assistantBusy || recording)
                }
                historyToggle.disabled(importing || recording || app.assistantBusy)
            }
            if !voiceReport.isEmpty {
                HStack(spacing: 8) {
                    Text(voiceReport).cx(13).foregroundStyle(Color.muted).flexStart()
                    if VoiceInput.denied {
                        Button("系统设置") {
                            if let url = URL(string:UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }.foregroundStyle(Color.action)
                    } else if !app.prefs.useSpeech || !VoiceInput.granted {
                        Button("启用听写") {
                            authorizing = true
                            Task { @MainActor in
                                defer { authorizing = false }
                                if await VoiceInput.authorize() {
                                    app.change { $0.useSpeech = true }
                                    voiceReport = "已开启，请点麦克风或连续语音"
                                } else { voiceReport = VoiceInput.permissionStatus }
                            }
                        }.disabled(authorizing).foregroundStyle(Color.action)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
            }
            if app.isLocked && (showHistory || app.studio.cards.contains(where: { $0.kind.financial || $0.securityCard })) {
                Button("解锁后查看会话和账务草稿") {
                    if app.prefs.useBiometrics {
                        if let request = app.beginAuthentication() { Task { _ = await app.authorizeFunds(request) } }
                    } else { app.revealFigures() }
                }.padding(.vertical,12)
                Spacer()
            } else if showHistory {
                if !app.assistantSession.isEmpty {
                    HStack {
                        Text("会话记录 · \(app.assistantSession.count)").cx(12, .medium).monospacedDigit()
                            .foregroundStyle(Color.muted)
                        Spacer()
                        Button("清空会话") {
                            app.clearStudio()
                            showHistory = false
                        }.cx(12, .medium).foregroundStyle(Color.danger).hitArea(56, 30)
                    }.padding(.bottom, 2)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(app.assistantSession) { m in
                            let isUser = m.role == "user"
                            HStack(spacing: 0) {
                                if isUser { Spacer(minLength: 36) }
                                Text(m.text).cx(14).lineSpacing(3)
                                    .foregroundStyle(isUser ? Color.action : Color.deep)
                                    .textSelection(.enabled)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(
                                        isUser ? Color.surfaceTint : Color.surfaceSoft,
                                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                if !isUser { Spacer(minLength: 24) }
                            }
                        }
                        if app.assistantSession.isEmpty { NoRows(title: "暂无会话") }
                    }.flexStart()
                }.frame(maxHeight: .infinity).defaultScrollAnchor(.bottom)
            } else {
                AssistantDeck(attachments:$attachments,working:$importing,menuInset:entryMargin + 6)
                    .disabled(recording)
            }
            if !attachments, let failure = app.studioFailure {
                HStack {
                    Text(failure).cx(13).foregroundStyle(Color.warn).flexStart()
                    Button("重试") { submit() }.foregroundStyle(Color.action)
                        .disabled(app.assistantInput.nonempty == nil).cxID("assistant.retry")
                }
            }
            assistantEntry.disabled(importing)
        }.padding(.horizontal, 14).padding(.vertical, 6)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .sheet(isPresented:Binding(get:{ referencePrompt != nil },set:{ if !$0 { referencePrompt = nil } })) {
                NavigationStack {
                    ScrollView { Text(referencePrompt ?? "").textSelection(.enabled).padding() }
                        .navigationTitle("核对本次引用")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement:.cancellationAction) { Button("取消") { referencePrompt = nil } }
                            ToolbarItem(placement:.confirmationAction) {
                                Button("确认发送") {
                                    let saved = referencePrompt
                                    referencePrompt = nil
                                    guard let saved, saved == outboundReferences, app.assistantOpen, !app.assistantBusy,
                                          !app.chatRequiresUnlock, !app.isLocked else { return }
                                    sendReviewedInput()
                                }
                            }
                        }
                }
            }
            .onChange(of:app.assistantBusy) { _, busy in
                if !busy && app.studioFailure == nil { include = false }
            }
            .onChange(of:app.studioGeneration) { _,_ in referencePrompt = nil; spokenTurns = [] }
            .onChange(of:continuous) { _, live in if !live { spokenTurns = [] } }
    }
}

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

struct ActionDock: View {
    @Environment(AppStore.self) var app
    let voice: VoiceInput
    let dock: DockLayout
    let viewportHeight: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionMotion
    @State private var waiting: Task<Void, Never>?
    @GestureState private var touching = false
    @State private var tracking = false
    @State private var ignoreUntilLift = false
    @State private var moved = false
    @Environment(\.scenePhase) private var scene
    @State private var pending = VoiceDraft()
    @State private var cancelled = false
    @State private var include = false
    @State private var referencePrompt: String?
    private var outboundReferences: String {
        guard [.plan,.compatible].contains(app.studioOptions.provider) else { return "" }
        var lines: [String] = []
        if include, let text = app.assistantContext.selection?.nonempty { lines.append("当前页面\n" + text) }
        if app.studio.consumed != true, let text = app.studio.material.nonempty { lines.append("材料\n" + text) }
        for card in app.revisionCards {
            let values = card.values.keys.sorted().map { $0 + " " + card[$0] }
            lines.append(card.kind.rawValue + " · " + values.joined(separator:"，"))
        }
        guard !lines.isEmpty else { return "" }
        let service = app.studioOptions.provider == .compatible ? app.prefs.endpoint : "ChatGPT"
        return ([service,app.assistantInput] + lines).joined(separator:"\n\n")
    }
    @State private var showHistory = false
    @State private var verifying = false
    @State private var unlockAttempt: UUID?
    @State private var voiceReport = ""
    @FocusState private var typing: Bool
    var left: Bool { app.workspace.local.leftHanded }
    var holding: Bool { app.voicePhase == .held || app.voicePhase == .recording }
    var typingNow: Bool { app.voicePhase == .typing }
    var body: some View {
        let spacing: CGFloat = app.showMenu ? DockLayout.menuGap : (holding ? VoiceHold.gap : 8)
        VStack(alignment: left ? .leading : .trailing, spacing: spacing) {
            if app.showMenu {
                ActivationMenu()
                    .transition(
                        .scale(scale: 0.72, anchor: left ? .bottomLeading : .bottomTrailing)
                            .combined(with: .offset(y: 10)).combined(with: .opacity))
            }
            if holding {
                VoicePill(voice: voice, cancelling: cancelled)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .allowsHitTesting(false)
            }
            if typingNow {
                conversation.padding(.horizontal,-DockLayout.sideInset).transition(.opacity)
                    .onChange(of:app.studioExpanded) { _, expanded in if expanded { typing = false } }
            }
            DockGlassGroup {
                ZStack(alignment: left ? .bottomLeading : .bottomTrailing) {
                    if typingNow || (holding && app.voiceResumesEditor) {
                        assistantEntry.padding(left ? .leading : .trailing, DockLayout.actionSpace)
                            .opacity(holding ? 0 : 1).allowsHitTesting(!holding).accessibilityHidden(holding)
                    }
                    if !typingNow && app.drag?.source == .insert {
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
                        tabs.padding(left ? .leading : .trailing, DockLayout.actionSpace)
                            .opacity(app.showMenu ? 0.55 : 1)
                            .allowsHitTesting(!app.showMenu && !holding).accessibilityHidden(app.showMenu || holding)
                            .transition(.opacity)
                    } else {
                        Color.clear.frame(height: 1).allowsHitTesting(false)
                    }
                    plusButton.targetFrame("dock.plus")
                }.frame(maxWidth: .infinity)
                    .frame(height: app.isRoot ? dock.homeHeight : DockLayout.height, alignment: .bottom)
            }
        }
        .onDisappear {
            unlockAttempt = nil
            abortTouch(closing: true)
        }
        .onChange(of: scene) { _, phase in
            if phase == .background { unlockAttempt = nil }
            if phase != .active { abortTouch(closing: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: RunLoop.main)) { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            if holding { voice.interrupt() } else { abandonResult() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification).receive(on: RunLoop.main)) { _ in
            abortTouch()
        }
        .onChange(of: typing) { _, focused in
            if !focused && pending.ticket != nil { abandonResult() }
        }
        .onChange(of: voice.live) { _, live in
            if holding { app.voicePhase = live ? .recording : .held }
        }
        .onChange(of: app.voicePhase, initial: true) { _, phase in
            if phase == .typing { typing = true }
            if phase == .inactive {
                // An external close must not rearm the same finger before lift.
                abortTouch()
                typing = false
                cancelled = false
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
    private var plusButton: some View {
        ZStack {
            if holding {
                let tint = cancelled ? Color.danger : Color.sky
                Circle().fill(
                    LinearGradient(colors: [cancelled ? tint : Color.progressLead, tint],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .overlay { Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1) }
                .shadow(color: tint.opacity(0.17), radius: 7, y: 4)
                .background {
                    Circle().fill(tint.opacity(0.12)).padding(-5).allowsHitTesting(false)
                }
                Mark(cancelled ? "X" : "MicFilled", 25, .white)
            } else {
                Mark(typingNow ? "MicFilled" : "plus", 26, app.showMenu ? .pressedAction : .action)
                    .frame(width: DockLayout.height, height: DockLayout.height)
                    .background(Color.action.opacity(app.showMenu ? 0.12 : 0), in: Circle())
                    .dockGlass(in: Circle())
            }
        }.frame(width: DockLayout.height, height: DockLayout.height).contentShape(Circle())
            .opacity(app.drag?.source == .insert ? 0.32 : 1)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($touching) { _, value, _ in value = true }
                    .onChanged { value in dragChanged(value) }.onEnded { value in released(value) }
            )
            .onChange(of: touching) { _, down in
                // A system cancellation can reset GestureState without delivering onEnded.
                if !down && tracking { abortTouch() }
                if !down { ignoreUntilLift = false }
            }
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel(holding ? (cancelled ? "松开取消" : voice.hint) : (app.showMenu ? "收起新建菜单" : "添加"))
            .accessibilityHint(app.showMenu ? "轻点收起" : "轻点新增，长按输入，上滑后松开取消")
            .accessibilityAction { if !holding { addItem() } }
            .accessibilityAction(named: "打开助手") {
                guard !holding else { return }
                app.showMenu = false
                if typingNow || !verifySharedChat() { activateKeyboard() }
            }
            .accessibilityAction(.escape) {
                if typingNow { app.hideAssistant() } else { abortTouch() }
            }
            .cxID("add")
    }
    private func addItem() {
        guard !app.assistantBusy else { return }
        if typingNow { abandonResult(); typing = true; return }
        app.newItem()
    }
    private func abandonResult() {
        pending.invalidate()
        voice.cancel()
    }
    private func abortTouch(closing: Bool = false) {
        if tracking && touching { ignoreUntilLift = true }
        waiting?.cancel()
        tracking = false
        if moved && app.drag?.source == .insert { app.drag = nil }
        abandonResult()
        if holding {
            if closing || scene != .active { app.hideAssistant() } else { app.cancelVoiceHold() }
        }
        cancelled = false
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
        guard !verifying, !ignoreUntilLift, scene == .active else { return }
        if !tracking {
            tracking = true
            moved = false
            cancelled = false
            if app.assistantBusy { tracking = false; return }
            if app.showMenu { return }
            waiting?.cancel()
            waiting = Task { @MainActor in
                do { try await Task.sleep(for: VoiceHold.delay) } catch { return }
                guard !Task.isCancelled, tracking, !moved, scene == .active,
                    !app.showMenu, app.drag == nil, !app.assistantBusy else { return }
                if !typingNow && verifySharedChat() { return }
                abandonResult()
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                app.voicePhase = .held
                app.assistantOpen = true
                // Publish the button change before starting the audio session.
                await Task.yield()
                guard !Task.isCancelled, tracking, holding, scene == .active else { return }
                voice.begin(enabled: app.prefs.useSpeech)
            }
        }
        if app.showMenu || app.assistantBusy { return }
        if holding {
            cancelled = VoiceHold.cancelling(data.translation)
            return
        }
        if !moved && VoiceHold.moved(data.translation) {
            waiting?.cancel()
            moved = true
            if typingNow { return }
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
        guard holding else { addItem(); return }
        if VoiceHold.cancelling(data.translation) { abortTouch(); return }

        // With dictation disabled there is no recognition result to await.
        // Focus can settle after release, so don't gate this hint on that callback.
        if !app.prefs.useSpeech {
            abandonResult()
            showHistory = false
            voiceReport = "未启用听写，松开打字"
            activateKeyboard()
            return
        }
        let wasLive = voice.live
        let hint = voice.releaseHint
        let token = voice.endCapture()
        app.assistantInput = pending.release(app.assistantInput, partial: voice.transcript)
        voiceReport = ""
        showHistory = false
        activateKeyboard()
        guard let ticket = pending.ticket else { return }
        Task { @MainActor in
            guard let output = await voice.finish(token), pending.ticket == ticket else { return }
            let current = app.assistantInput
            let auto = pending.maySend(final:output.final,text:output.text)
            guard let result = pending.finish(ticket, current: current, result: output.text, focused: typing && !showHistory),
                typingNow, scene == .active else { return }
            if result != current { app.assistantInput = result }
            if app.studioOptions.immediate && auto && !include && app.studio.material.isEmpty && app.studio.cards.isEmpty { submit() }
            if !output.final && !output.text.isEmpty { voiceReport = "未收到完整听写，请核对后发送" }
            if output.text.isEmpty { voiceReport = wasLive ? "没听清，请再试一次" : hint }
        }
    }
    private func activateKeyboard() {
        app.assistantOpen = true
        app.voicePhase = .typing
        typing = true
    }
    private func submit() {
        abandonResult()
        if app.assistantBusy || app.assistantInput.nonempty == nil {
            app.hideAssistant()
            return
        }
        let references = outboundReferences
        if !references.isEmpty {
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
        app.submitStudio(include: include)
        include = false
    }
    @ViewBuilder private var assistantEntry: some View {
        HStack(spacing: 2) {
            if left { sendButton } else { historyToggle }
            TextField(app.studio.cards.isEmpty ? "问助手，或说说你的计划" : "继续补充…", text: Binding(
                get: { app.assistantInput },
                set: { value in
                    guard typingNow else { return }
                    if pending.ticket != nil { abandonResult() }
                    app.assistantInput = value
                }))
                .cx(15).focused($typing).submitLabel(.send).onSubmit { if typingNow { submit() } }
                .disabled(app.assistantBusy).cxID("assistant.input")
            if left { historyToggle } else { sendButton }
        }.padding(.horizontal, 6).frame(height: DockLayout.height).glassBar()
    }
    @ViewBuilder private var sendButton: some View {
        let empty = app.assistantInput.nonempty == nil
        if empty && !app.assistantBusy && pending.ticket == nil {
            Color.clear.frame(width: 44, height: 44).allowsHitTesting(false).accessibilityHidden(true)
        } else {
            Button(action: submit) {
                Group {
                    if app.assistantBusy { ProgressView() }
                    else { Mark(empty ? "X" : "send", 21, empty ? .muted : .sky) }
                }.frame(width: 44, height: 44).contentShape(Circle())
            }.accessibilityLabel(empty ? "收起助手" : "发送").cxID("assistant.send")
        }
    }
    private var historyToggle: some View {
        IconTap("History", "会话记录", size: 19, color: showHistory ? .sky : .muted) {
            abandonResult()
            typing = false
            showHistory.toggle()
        }.cxID("assistant.history")
    }
    @ViewBuilder private var conversation: some View {
        let online = [.plan,.compatible].contains(app.studioOptions.provider)
        VStack(alignment: .leading, spacing: 7) {
            Capsule().fill(Color.fog.opacity(0.7)).frame(width:38,height:4).frame(maxWidth:.infinity)
                .contentShape(Rectangle().inset(by:-10))
                .gesture(DragGesture(minimumDistance:12).onEnded { value in
                    if value.translation.height < -18 { typing = false; app.studioExpanded = true }
                    if value.translation.height > 18 {
                        if app.studioExpanded { app.studioExpanded = false } else { app.hideAssistant() }
                    }
                })
            HStack(spacing: 6) {
                Image(systemName:"waveform").foregroundStyle(Color.action)
                Text("叠应助手").cx(13, .semibold).foregroundStyle(Color.ink).lineLimit(1)
                Text(app.studioOptions.provider.rawValue).cx(10, .semibold)
                    .foregroundStyle(online ? Color.auxiliary : Color.muted)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(online ? Color.auxiliary.opacity(0.11) : Color.surfaceControl, in: Capsule())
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
                    }
                }
                if !app.studio.cards.isEmpty {
                    Button {
                        typing = false
                        app.studioExpanded.toggle()
                    } label: {
                        Image(systemName:app.studioExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .frame(width:30,height:32)
                    }.accessibilityLabel("切换全屏").cxID("studio.expand").accessibilityValue(app.studioExpanded ? "全屏" : "半屏")
                }
                IconTap("ChevronDown", "关闭助手", size: 17, color: .fog, width: 36) { app.hideAssistant() }.cxID("assistant.close")
            }.frame(height: 34).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:24).onEnded { value in
                    if value.translation.height < -30 { typing = false; app.studioExpanded = true }
                    if value.translation.height > 30 {
                        if app.studioExpanded { app.studioExpanded = false } else { app.hideAssistant() }
                    }
                })
            if pending.ticket != nil {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在整理语音…").cx(13).foregroundStyle(Color.muted)
                }.flexStart().padding(.vertical, 4)
            } else if !voiceReport.isEmpty {
                HStack(spacing: 8) {
                    Text(voiceReport).cx(13).foregroundStyle(Color.muted).flexStart()
                    if !app.prefs.useSpeech {
                        Button {
                            Task {
                                if await VoiceInput.authorize() {
                                    app.change { $0.useSpeech = true }
                                    voiceReport = "已开启，下次长按即可听写"
                                } else {
                                    voiceReport = "请在系统设置开启麦克风和语音识别"
                                }
                            }
                        } label: {
                            Text("启用听写").cx(12, .semibold).foregroundStyle(Color.action)
                                .padding(.horizontal, 10).frame(minHeight: 30)
                                .background(Color.surfaceTint, in: Capsule())
                        }.hitArea(50, 38)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
            }
            if app.isLocked && (showHistory || app.studio.cards.contains(where: { $0.kind.financial })) {
                Button("解锁后查看会话和账务草稿") {
                    if app.prefs.useBiometrics {
                        if let request = app.beginAuthentication() { Task { _ = await app.authorizeFunds(request) } }
                    } else { app.revealFigures() }
                }.padding(.vertical,12)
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
                }.frame(maxHeight: 175).defaultScrollAnchor(.bottom)
            } else {
                AssistantDeck(viewportHeight:viewportHeight - (voiceReport.isEmpty ? 0 : 60)
                    - ((app.toast != nil || app.undo != nil) ? 60 : 0))
            }
        }.padding(.horizontal, 18).padding(.vertical, 10)
            .dockGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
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
            .onChange(of:app.studioGeneration) { _,_ in referencePrompt = nil }
    }
}
private struct VoicePill: View {
    let voice: VoiceInput
    let cancelling: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        // Keep the current status in layout during a slide so the pill never
        // contracts or shifts when switching to and from the cancel message.
        ZStack {
            status.opacity(cancelling ? 0 : 1).accessibilityHidden(cancelling)
            if cancelling {
                HStack(spacing: 9) {
                    Mark("X", 16, .danger)
                    Text("松开取消").cx(13, .semibold).foregroundStyle(Color.danger)
                }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .padding(.horizontal, 14).padding(.vertical, 5)
        .frame(minWidth: VoiceHold.minimumWidth, minHeight: VoiceHold.minimumHeight)
        .glassBar()
        .accessibilityElement(children: .combine)
        .cxID(cancelling ? "voice.cancel" : (voice.live ? "voice.live" : "voice.unavailable"))
    }

    private var status: some View {
        HStack(spacing: 9) {
            if let meter = voice.meter {
                HStack(spacing: 2) {
                    ForEach(meter.levels.indices, id: \.self) { index in
                        Capsule().fill(Color.sky)
                            .frame(width: 2.5, height: meter.height(at: index, reducedMotion: reduced))
                    }
                }
                .animation(reduced ? nil : .easeOut(duration: 0.09), value: meter.levels)
                .frame(height: 22).accessibilityHidden(true)
                Text("正在听").cx(13, .semibold)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(meter.elapsed(at: .now)).cx(12, .medium).monospacedDigit().foregroundStyle(Color.muted)
                }
            } else {
                Mark("info18", 15, .muted)
                Text(voice.hint).cx(13, .medium).foregroundStyle(Color.deep)
            }
        }
    }
}

struct ActivationMenu: View {
    @Environment(AppStore.self) var app
    var body: some View {
        ViewThatFits(in: .vertical) {
            entries.fixedSize(horizontal: false, vertical: true)
            ScrollView { entries }.scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: 320).plate(CXRadius.sheet)
        .accessibilityElement(children: .contain).cxID("new.menu")
        .accessibilityAction(.escape) { app.showMenu = false }
    }
    private var entries: some View {
        VStack(spacing: 0) {
            if app.tab == .tasks {
                let target = app.workspace.preferredScope
                row("task", "plus", "新建待办事项", "快速记录到" + app.workspace.title(for: target), .sky, primary: true) {
                    app.openList(target, adding: true)
                }.thinLine()
                row("project", "project13", "新建项目", "设定目标，分步完成", Color.auxiliary) {
                    app.editor = .group(.projects)
                }.thinLine()
                row("area", "area13", "新建区域", "把相关项目与待办归在一起", Color.auxiliary) {
                    app.editor = .group(.areas)
                }
            } else {
                if app.stockID == nil && app.path.last != .allRecords {
                    row("stock", "stock", "添加公司或 ETF", "加入我的投资", .sky) { app.editor = .newCompany }.thinLine()
                }
                row("trade", "chart", "记交易", "记录已成交的买入或卖出", .rise) {
                    app.editor = .journal(.trades, app.stockID)
                }.thinLine()
                row("review", "journal", "写复盘", "回看判断与结果", Color.auxiliary) {
                    app.editor = .journal(.reviews, app.stockID)
                }.thinLine()
                row("idea", "pen", "记想法", "留下一条观察", .action) { app.editor = .journal(.ideas, app.stockID) }
                    .thinLine()
                row("article", "bookmark", "收藏文章", "保存链接或摘录", Color.auxiliary) {
                    app.editor = .journal(.articles, app.stockID)
                }
            }
        }.padding(.vertical, 7).padding(.horizontal, 12)
    }
    private func row(
        _ key: String, _ icon: String, _ title: String, _ hint: String, _ tint: Color, primary: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            app.showMenu = false
            action()
        } label: {
            HStack(spacing: 12) {
                Mark(icon, CXIcon.row, primary ? .white : tint).frame(width: 35, height: 35)
                    .background {
                        RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous)
                            .fill(primary ? tint : tint.opacity(0.1))
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).cx(15, .semibold)
                    Text(hint).cx(12).foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.76)
                }
                Spacer(minLength: 0)
                Mark("ChevronRight", 13, .fog)
            }.padding(.horizontal, 6).frame(minHeight: 62).contentShape(Rectangle())
        }.cxID("new." + key)
    }
}

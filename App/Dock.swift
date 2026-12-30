import AVFoundation
import Combine
import SwiftUI
import UIKit

struct DockGlassGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    @ViewBuilder var body: some View {
        #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                // Keep the 3-Tab floating capsule and dual circular orbs inside one GlassEffectContainer.
                GlassEffectContainer(spacing: DockLayout.orbSpacing) { content() }
            } else {
                content()
            }
        #else
            content()
        #endif
    }
}

private struct ComposerGlass: ViewModifier {
    @Environment(\.cxReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        Group {
            if opaque {
                content.background(Color.surfaceCardSolid, in: shape)
            } else {
                #if compiler(>=6.2)
                if #available(iOS 26.0, *) {
                    content.glassEffect(.regular.interactive(!still), in: shape)
                } else {
                    content.background(.ultraThinMaterial, in: shape)
                }
                #else
                content.background(.ultraThinMaterial, in: shape)
                #endif
            }
        }.overlay {
            if opaque {
                shape.stroke(Color.borderInput, lineWidth: 1).allowsHitTesting(false)
            } else {
                shape.strokeBorder(LinearGradient(colors: [
                    .white.opacity(scheme == .dark ? 0.32 : 0.9),
                    .primary.opacity(0.11),
                ], startPoint: .top, endPoint: .bottom), lineWidth: 0.7).allowsHitTesting(false)
            }
        }
    }
}

// A SwiftUI task can run while the new navigation stack is still mounting.
// Deliver one request per presentation, after UIKit has attached the composer
// to the key window. Returning from a picker must not steal focus again.
private struct ComposerPresentation: UIViewControllerRepresentable {
    let onReady: () -> Void

    final class Controller: UIViewController {
        var onReady: (() -> Void)?
        private var delivered = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.delivered, self.viewIfLoaded?.window?.isKeyWindow == true else { return }
                self.delivered = true
                self.onReady?()
                self.onReady = nil
            }
        }

        func prepare(_ action: @escaping () -> Void) {
            if !delivered { onReady = action }
        }
    }

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.view.backgroundColor = .clear
        controller.prepare(onReady)
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.prepare(onReady)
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var selectionMotion
    @State private var waiting: Task<Void, Never>?
    @GestureState private var touching = false
    @State private var tracking = false
    @State private var ignoreUntilLift = false
    @State private var moved = false
    @State private var cancelledShift: CGSize = .zero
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
        let selection = include ? app.assistantContext.selection : nil
        let material = app.studio.outboundMaterial(selection: selection)
        if !material.isEmpty { lines.append("引用内容\n" + material) }
        for card in app.revisionCards {
            let values = card.values.keys.sorted().map { $0 + " " + card[$0] }
            lines.append(card.kind.rawValue + " · " + values.joined(separator:"，"))
        }
        guard !lines.isEmpty else { return "" }
        let service = app.studioOptions.provider == .compatible ? app.prefs.endpoint : "ChatGPT"
        return ([service,app.assistantInput] + lines).joined(separator:"\n\n")
    }
    @State private var authorizing = false
    @State private var showHistory = false
    @State private var confirmClearHistory = false
    @State private var verifying = false
    @State private var unlockAttempt: UUID?
    @State private var voiceReport = ""
    @FocusState private var typing: Bool
    @Environment(\.cxReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    private var orbDiameter: CGFloat { DockLayout.orbDiameter(for: viewportWidth) }
    private var sideInset: CGFloat { DockLayout.horizontalInset(for: viewportWidth) }
    var left: Bool { app.workspace.local.leftHanded }
    var typingNow: Bool { app.voicePhase == .typing }
    private var holdingVoice: Bool {
        app.voicePhase == .held || app.voicePhase == .recording || app.voicePhase == .cancelled
    }
    var body: some View {
        VStack(alignment: left ? .leading : .trailing, spacing: 0) {
            if typingNow {
                conversation
                    .accessibilityHidden(continuous).allowsHitTesting(!continuous)
                    .overlay { if continuous { livePanel } }
                    .background { Horizon(tab: app.tab, detail: true) }
                    .padding(.horizontal, -sideInset)
            } else {
                // Zero-shrink stable floating Liquid Glass 3-Tab capsule + solid sparkles AI orb + prominent + orb.
                HStack(spacing: DockLayout.orbSpacing) {
                    if left {
                        orbPair
                    }
                    if app.drag?.source == .insert {
                        HStack(spacing: 5) {
                            Mark("bag", 17)
                            Text("收件箱").cx(13.5, .semibold, capped: true).foregroundStyle(Color.action)
                        }
                        .padding(.horizontal, 15)
                        .frame(height: orbDiameter)
                        .glassBar()
                        .targetFrame("inboxDrop")
                        .frame(maxWidth: .infinity, alignment: left ? .trailing : .leading)
                    } else if !app.assistantReservesSpace && app.isRoot {
                        threeTabGlassCapsule
                            .opacity(app.showMenu ? 0.55 : 1)
                            .allowsHitTesting(!app.showMenu)
                            .accessibilityHidden(app.showMenu)
                            .transition(.opacity)
                    } else {
                        Spacer(minLength: 0)
                    }
                    if !left {
                        orbPair
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: app.isRoot ? dock.homeHeight : orbDiameter, alignment: .center)
            }
        }
        .overlay(alignment: .bottom) {
            if holdingVoice {
                let cancelled = app.voicePhase == .cancelled
                Label(cancelled ? "松开取消听写" : recording ? "本机听写 · 上滑取消" : "松开打字 · 上滑取消",
                      systemImage: cancelled ? "xmark.circle" : "mic.fill")
                    .cx(14, .medium).foregroundStyle(cancelled ? Color.danger : Color.ink)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .symbolEffect(.pulse, isActive: recording && !cancelled && !reduceMotion)
                    .toolbarGlass(in: Capsule()).chromeIdentity("fabOrb")
                    .padding(.bottom, dock.homeHeight + 13)
                    .allowsHitTesting(false).cxID("speech.hold")
            }
        }
        .animation(reduceMotion ? LayoMotion.reducedFade : LayoMotion.glassMorph, value: holdingVoice)
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.65), trigger: recording && !continuous) { _, active in active }
        .sensoryFeedback(.warning, trigger: confirmClearHistory) { _, opening in opening }
        .onDisappear {
            unlockAttempt = nil
            abortTouch()
        }
        .onChange(of: scene) { _, phase in
            if phase == .background { unlockAttempt = nil }
            if phase == .active && voiceReport.contains("语音识别") { voiceReport = VoiceInput.permissionStatus }
            if phase != .active {
                if !holdingVoice { interruptSpeech() }
                abortTouch()
            }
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
            if token != nil && typingNow && recording && !finishing { finishSpeech(send:continuous) }
        }
        .onChange(of: app.voicePhase, initial: true) { _, phase in
            if phase == .inactive {
                // An external close must not rearm the same finger before lift.
                continuous = false
                attachments = false
                abortTouch()
                dismissKeyboard()
                showHistory = false
                include = false
                voiceReport = ""
            }
        }
        .onChange(of: recording) { _, active in
            if !active && !typing { dismissKeyboard() }
        }
        .onChange(of: app.studio.cards.isEmpty) { _, empty in
            if !empty && !typing { dismissKeyboard() }
        }
    }
    private func dismissKeyboard() {
        typing = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
    @ViewBuilder private var orbPair: some View {
        HStack(spacing: DockLayout.orbSpacing) {
            if left { plusButton.targetFrame("dock.plus") }
            if app.drag == nil {
                Button {
                    if !verifySharedChat() { activateKeyboard() }
                } label: {
                    starlightAiOrb
                }
                .buttonStyle(.plain)
                .accessibilityLabel("星光 AI 助手")
                .accessibilityShowsLargeContentViewer { Label("助手", systemImage: "sparkles") }
                .targetFrame("dock.ai")
                .cxID("assistant.open")
            }
            if !left { plusButton.targetFrame("dock.plus") }
        }
    }

    private var threeTabGlassCapsule: some View {
        let activeFg: Color = reduceTransparency ? .action : .dockIconActive
        let idleFg: Color = reduceTransparency ? .inkSecondary : .dockIcon
        let lensFill: Color = reduceTransparency ? .surfaceTint : .dockActiveHalo
        let innerHeight = max(40, dock.homeHeight - DockLayout.capsulePadding * 2)
        return HStack(spacing: 0) {
            ForEach(AppTab.allCases) { tab in
                let selected = app.tab == tab
                Button {
                    guard app.isRoot, !app.showMenu, !app.assistantOpen, app.drag == nil else { return }
                    app.switchTab(tab)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: tab.symbol)
                            .accessibilityHidden(true)
                            .font(.system(size: 16, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? activeFg : idleFg)
                        Text(tab.rawValue)
                            .cx(11, selected ? .semibold : .medium, capped: true)
                            .foregroundStyle(selected ? activeFg : idleFg)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: innerHeight, maxHeight: innerHeight)
                    .background {
                        if selected {
                            let lens = Capsule()
                                .fill(lensFill)
                                .overlay {
                                    if reduceTransparency {
                                        Capsule().stroke(Color.action, lineWidth: 1)
                                    } else {
                                        Capsule().stroke(Color.white.opacity(colorScheme == .dark ? 0.34 : 0.92), lineWidth: 0.7)
                                    }
                                }
                            if reduceMotion { lens.transition(.opacity) }
                            else { lens.matchedGeometryEffect(id: "selection", in: selectionMotion) }
                        }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityShowsLargeContentViewer { Label(tab.rawValue, systemImage: tab.symbol) }
                // The decorative checkmark.circle in the Tasks tab must not
                // announce a selection when a different tab is active.
                .accessibilityLabel(tab.rawValue)
                .cxID("tab." + tab.testID)
                .accessibilityRemoveTraits(selected ? [] : .isSelected)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(DockLayout.capsulePadding)
        .frame(maxWidth: .infinity).frame(height: dock.homeHeight)
        .dockGlass(in: Capsule())
        .chromeIdentity("bottomChrome")
        .animation(reduceMotion ? LayoMotion.reducedFade : LayoMotion.tabLens, value: app.tab)
        .sensoryFeedback(.selection, trigger: app.tab)
    }

    // Solid full SF Symbols `sparkles` multi-star cluster (19-20pt, WCAG AA >= 4.5:1 across all presets & modes).
    private var starlightAiOrb: some View {
        Image(systemName: "sparkles")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(Color.starlightAiOrbFg(reduceTransparency: reduceTransparency))
            .frame(width: orbDiameter, height: orbDiameter)
            .dockGlass(in: Circle())
            .chromeIdentity("aiOrb")
            .contentShape(Circle())
    }

    private var plusOrbGraphic: some View {
        Image(systemName: "plus")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(Color.btnStrongFg)
            .offset(reduceMotion ? .zero : cancelledShift)
            .frame(width: orbDiameter, height: orbDiameter)
            .dockGlass(in: Circle(), prominent: true)
            .chromeIdentity(holdingVoice ? "voiceTrigger" : "fabOrb")
            .contentShape(Circle())
    }

    private var plusButton: some View {
        plusOrbGraphic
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
            .accessibilityHint("轻点新建，长按单次听写，向上滑动取消")
            .accessibilityAction { addItem() }
            .accessibilityAction(named:"单次听写") {
                if !verifySharedChat() { activateKeyboard(); beginSpeech() }
            }
            .accessibilityShowsLargeContentViewer { Label("添加", systemImage: "plus") }
            .cxID("add")
    }
    private func addItem() {
        guard !app.assistantBusy else { return }
        withAnimation(reduceMotion ? nil : LayoMotion.glassMorph) { app.newItem() }
    }
    private func abandonResult() {
        take.cancel(mute:continuous && muted)
        silence?.cancel()
        recording = false
        finishing = false
        voice.cancel()
    }
    private func abortTouch() {
        cancelledShift = .zero
        if tracking && touching { ignoreUntilLift = true }
        waiting?.cancel()
        tracking = false
        if moved && app.drag?.source == .insert { app.drag = nil }
        if holdingVoice { app.cancelVoiceHold() }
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
        if holdingVoice {
            let next: AppStore.VoicePhase = VoiceHold.cancelling(data.translation) ? .cancelled : (recording ? .recording : .held)
            if next != app.voicePhase { app.voicePhase = next }
            return
        }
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
                // Keep the original gesture mounted until lift. A cancelled take must never
                // open an editor, replace a saved draft, or dispatch a message.
                app.voicePhase = .held
                beginSpeech()
                if recording { app.voicePhase = .recording }
            }
        }
        if app.showMenu || app.assistantBusy { return }
        let canInsert = (app.activeScope != nil && app.activeScope != .list(.logbook)) || (app.isRoot && app.tab != .journal)
        let threshold = canInsert ? VoiceHold.moveLimit : 20
        if !moved && hypot(data.translation.width, data.translation.height) > threshold {
            waiting?.cancel()
            moved = true
            if canInsert {
                app.lift(.insert, label: "新建待办事项", at: data.startLocation)
            }
        }
        if moved && app.drag?.source == .insert {
            app.shiftLift(data.location)
        } else if moved && !canInsert && !reduceMotion {
            // Only the glyph follows a cancelled pull. The circle and its hit rectangle stay fixed.
            let amount = min(1, 5 / max(1, hypot(data.translation.width, data.translation.height)))
            cancelledShift = CGSize(width: data.translation.width * amount, height: data.translation.height * amount)
        }
    }
    private func released(_ data: DragGesture.Value) {
        if cancelledShift != .zero {
            withAnimation(reduceMotion ? nil : LayoMotion.gestureSettle) { cancelledShift = .zero }
        }
        ignoreUntilLift = false
        guard tracking else { return }
        tracking = false
        waiting?.cancel()
        waiting = nil
        if holdingVoice {
            guard scene == .active, !VoiceHold.cancelling(data.translation) else {
                abortTouch()
                return
            }
            activateKeyboard()
            if recording { finishSpeech(send: false) }
            return
        }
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
    }
    private func submit() {
        attachments = false
        abandonResult()
        guard !importing, !app.assistantBusy, app.assistantInput.nonempty != nil else { return }
        let references = outboundReferences
        if !references.isEmpty {
            if continuous { leaveLive(focusInput: false) }
            referencePrompt = references
            dismissKeyboard()
            return
        }
        sendReviewedInput()
    }
    private func swapFailedInput() {
        let current = app.assistantInput
        app.assistantInput = app.failedText
        app.failedText = current
        if !current.isEmpty { app.studioFailure = "已切换输入，另一条仍保留。" }
        typing = true
    }
    private func sendReviewedInput() {
        voiceReport = ""
        dismissKeyboard()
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
                else { leaveLive(focusInput: app.studio.cards.isEmpty) }
            }
        }
    }
    private func beginSpeech() {
        guard typingNow || holdingVoice, !importing, !app.assistantBusy, !finishing, !authorizing, scene == .active else { continuous = false; return }
        showHistory = false
        attachments = false
        voiceReport = ""
        dismissKeyboard()
        voice.begin(enabled:app.prefs.useSpeech)
        guard voice.live else {
            voiceReport = VoiceInput.denied ? VoiceInput.permissionStatus :
                (app.prefs.useSpeech ? voice.hint : "听写未开启，可继续打字")
            continuous = false
            typing = typingNow
            return
        }
        take.begin(live:continuous)
        recording = true
        dismissKeyboard()
    }
    private func interruptSpeech() {
        if holdingVoice { abortTouch(); return }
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
    private func leaveLive(focusInput: Bool = true) {
        if recording { app.assistantInput += voice.transcript }
        abandonResult()
        continuous = false
        muted = false
        if focusInput { typing = true } else { dismissKeyboard() }
    }
    private var composerGemColor: Color { Color.btnStrongBg }
    private func control(_ symbol:String, _ label:String, blue:Bool = false, action:@escaping () -> Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:18,weight:.medium))
                .foregroundStyle(blue ? Color.btnStrongFg : Color.ink)
                .frame(width:36,height:36).background(blue ? composerGemColor : Color.clear,in:Circle())
                .frame(width:44,height:44).contentShape(Rectangle())
        }.accessibilityLabel(label)
    }
    private var assistantEntry: some View {
        HStack(spacing:0) {
            if recording { control("xmark","取消本次听写") { abandonResult(); typing = true }.cxID("speech.cancel") }
            else { control("plus","添加附件") { showHistory = false
                voiceReport = ""
                withAnimation(reduceMotion ? nil : LayoMotion.glassMorph) { attachments.toggle() } }.disabled(app.assistantBusy).cxID("assistant.attach") }
            ZStack {
                TextField(inputHint: typeSize.isAccessibilitySize && viewportWidth <= 360 ? "输入…" : "告诉叠应…",text:Binding(get:{ app.assistantInput },set:{ if !recording { if app.failedText.isEmpty { app.studioFailure = nil }; app.assistantInput = $0 } }),axis:.vertical)
                    .textFieldStyle(.plain).lineLimit(1...5).cx(17).focused($typing)
                    .fixedSize(horizontal:false,vertical:true).frame(minHeight:44,alignment:.center)
                    .onChange(of:app.assistantInput) { _, _ in if attachments { attachments = false } }
                    .disabled(recording).opacity(recording ? 0 : 1)
                    .accessibilityLabel("告诉叠应").cxID("assistant.input")
                    .background {
                        ComposerPresentation {
                            guard typingNow, !typing, app.studio.cards.isEmpty,
                                  !continuous, !recording, !finishing, !app.assistantBusy,
                                  !showHistory, !attachments, !importing, scene == .active else { return }
                            typing = true
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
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
            .modifier(ComposerGlass()).chromeIdentity("aiOrb")
            .padding(.horizontal,entryMargin)
            .layoutPriority(1)
    }
    private var livePanel: some View {
        VStack(spacing:22) {
            Spacer()
            Text(app.studioOptions.provider == .local ? "本机听写 · 仅在本机整理" :
                 "连续听写 · 停顿后发送至 " + (app.studioOptions.provider == .plan ? "ChatGPT" : "兼容接口"))
                .cx(13, .medium).foregroundStyle(Color.inkSecondary).multilineTextAlignment(.center)
            TimelineView(.animation(minimumInterval:1/30,paused:reduceMotion || muted)) { tick in
                let phase = reduceMotion || muted ? 0 : sin(tick.date.timeIntervalSinceReferenceDate * 2)
                let level = reduceMotion ? 0 : voice.meter?.levels.last ?? 0
                Circle().fill(LinearGradient(colors:[composerGemColor,composerGemColor.opacity(0.64),.white,composerGemColor.opacity(0.32)],
                    startPoint:.topLeading,endPoint:.bottomTrailing))
                    .frame(width:188,height:188).scaleEffect(CGFloat(1 + phase * 0.05 + level * 0.13))
                    .saturation(muted ? 0 : 1).shadow(color:composerGemColor.opacity(0.18),radius:24)
            }
            Text(muted ? "已静音" : app.assistantBusy ? app.studioProgress : voice.transcript.nonempty ?? app.assistantReply?.reply ?? "正在听…")
                .lineLimit(5).multilineTextAlignment(.center).padding(.horizontal)
            Spacer()
            HStack {
                if app.assistantBusy {
                    Button("停止") { app.stopStudio("已停止，输入已保留。"); leaveLive() }
                }
                Button("切换文字") { leaveLive() }.padding().frame(maxWidth:.infinity).toolbarGlass(in: Capsule(), clear: true)
                control(muted ? "mic.slash" : "mic",muted ? "恢复" : "静音") {
                    muted.toggle()
                    if muted { app.assistantInput += voice.transcript; abandonResult() }
                    else if app.assistantInput.nonempty != nil { leaveLive() }
                    else { beginSpeech() }
                }.disabled(app.assistantBusy)
                control("xmark","返回聊天") { leaveLive() }.cxID("speech.close")
            }.padding()
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background { Horizon(tab: app.tab, detail: true) }
    }
    private var historyToggle: some View {
        Button {
            abandonResult()
            dismissKeyboard()
            attachments = false
            showHistory.toggle()
        } label: {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(showHistory ? Color.action : Color.ink)
        }
        .accessibilityLabel("会话记录")
        .cxID("assistant.history")
    }
    @ViewBuilder private var conversation: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 7) {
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
                if !app.assistantSession.isEmpty || !app.studio.cards.isEmpty {
                    HStack {
                        Text("会话记录 · \(app.assistantSession.count)").cx(12, .medium).monospacedDigit()
                            .foregroundStyle(Color.muted)
                        Spacer()
                        Button("清空会话") {
                            confirmClearHistory = true
                        }.cx(12.5, .medium).foregroundStyle(Color.danger).hitArea(64, 44).cxID("assistant.history.clear")
                    }.padding(.bottom, 2)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(app.assistantSession) { m in
                            ConversationBubble(text:m.text,mine:m.role == "user").textSelection(.enabled)
                        }
                        if app.assistantSession.isEmpty { NoRows(title: "暂无会话") }
                    }.flexStart()
                }.frame(maxHeight: .infinity).defaultScrollAnchor(.bottom).softScrollEdge(bottomSoft: false)
            } else {
                AssistantDeck(attachments:$attachments,working:$importing,menuInset:entryMargin + 6)
                    .disabled(recording)
            }
            if !attachments && !app.assistantBusy && app.studioFailure == nil && !app.failedText.isEmpty {
                Button("恢复暂存输入") { swapFailedInput() }.cxID("assistant.restore")
            }
            if !attachments, let failure = app.studioFailure {
                HStack {
                    Text(failure).cx(13).foregroundStyle(Color.warn).flexStart()
                    if !app.failedText.isEmpty {
                        Button("恢复上条") {
                            swapFailedInput()
                        }.foregroundStyle(Color.action).cxID("assistant.restore")
                    } else {
                        Button("重试") { submit() }.foregroundStyle(Color.action)
                            .disabled(app.assistantInput.nonempty == nil).cxID("assistant.retry")
                    }
                }
            }
            if !showHistory {
                if app.assistantContext.selection?.nonempty != nil {
                    Button { include.toggle() } label: {
                        HStack(spacing: 4) {
                            if include { Mark("check", 11, .sky) }
                            Text(include ? "已引用" : "引用正文").cx(11, include ? .semibold : .medium)
                                .foregroundStyle(include ? Color.sky : Color.muted)
                        }
                        .padding(.horizontal, 9).frame(minHeight: 26)
                        .background(include ? Color.surfaceTint : Color.surfaceControl, in: Capsule())
                        .hitArea(48)
                    }.disabled(app.assistantBusy || recording)
                }
            }
            assistantEntry.disabled(importing)
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { Horizon(tab: app.tab, detail: true) }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NativeBackButton(label: "返回", id: "assistant.close") {
                        interruptSpeech()
                        app.hideAssistant()
                    }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text("叠应").cx(16, .semibold, capped: true).foregroundStyle(Color.ink)
                        if app.studioOptions.provider == .plan {
                            Text("ChatGPT 套餐").cx(11, .regular, capped: true).foregroundStyle(Color.muted)
                        } else if app.studioOptions.provider == .compatible && !app.prefs.endpoint.isEmpty {
                            Text("兼容接口").cx(11, .regular, capped: true).foregroundStyle(Color.muted)
                        } else {
                            Text("本机整理").cx(11, .regular, capped: true).foregroundStyle(Color.muted)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    historyToggle.disabled(importing || recording || app.assistantBusy)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert("清除本机的助手会话与草稿？", isPresented: $confirmClearHistory) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) {
                app.clearStudio()
                showHistory = false
            }
        } message: {
            Text("清除后无法恢复当前设备上的助手对话、暂存草稿与使用记录，已保存的待办和投资记录不受影响。")
        }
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

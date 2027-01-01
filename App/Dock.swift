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

struct ActionDock: View {
    @Environment(AppStore.self) var app
    let voice: VoiceInput
    let dock: DockLayout
    let viewportHeight: CGFloat
    let viewportWidth: CGFloat
    private var entryMargin: CGFloat { max(0,min(42,viewportWidth * 0.08) - 14) }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @GestureState private var tabContact: DockTrack.Contact?
    @State private var waiting: Task<Void, Never>?
    @GestureState private var touching = false
    @State private var tracking = false
    @State private var ignoreUntilLift = false
    @State private var moved = false
    @State private var cancelledShift: CGSize = .zero
    @Environment(\.scenePhase) private var scene
    @State private var recording = false
    @State private var returningFromSpeech = false
    @State private var finishing = false
    @State private var attachmentReader = AssistantAttachmentReader()
    @AccessibilityFocusState private var composerFocused: Bool
    @State private var attachments = false
    @State private var importing = false
    @State private var take = ConversationTake()
    @State private var include = false
    @State private var referencePrompt: String?
    @State private var reviewedDraft: StudioDraft?
    private var canSend: Bool { app.assistantInput.nonempty != nil || !app.studio.pendingAttachments.isEmpty }
    private var outboundReferences: String {
        guard [.plan,.compatible].contains(app.studioOptions.provider) else { return "" }
        var lines: [String] = []
        let selection = include ? app.assistantContext.selection : nil
        let plan = app.studio.materialPlan(selection: selection)
        for (index,item) in plan.items.enumerated() {
            let detail = item.kind == .link ? item.source : item.kind == .quotation ? item.text : "原件 · \(item.bytes?.count ?? 0) 字节"
            lines.append("\(index+1). \(item.name)\n" + detail)
        }
        if let dialog = app.outgoingDialog { lines.append("续接本次问题\n" + dialog.preview) }
        for card in app.outboundCards {
            let values = card.values.keys.sorted().map { $0 + " " + card[$0] }
            lines.append(card.kind.rawValue + " · " + values.joined(separator:"，"))
        }
        guard !lines.isEmpty else { return "" }
        let service = app.studioOptions.provider == .compatible ? app.prefs.endpoint : "ChatGPT"
        return ([service,app.assistantInput] + lines).joined(separator:"\n\n")
    }
    @State private var permissionAttempt: UUID?
    private var authorizing: Bool { permissionAttempt != nil }
    @State private var showHistory = false
    @State private var confirmClearHistory = false
    private var verifying: Bool { unlockAttempt != nil }
    @State private var unlockAttempt: UUID?
    @State private var voiceReport = ""
    @FocusState private var typing: Bool
    @State private var focusedChat: UUID?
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
                Group {
                    if let speech = app.spokenConversation {
                        // The text hierarchy is removed, including its keyboard,
                        // attachment controls and all VoiceOver targets.
                        AssistantVoicePage(id: speech.id, voice: voice) {
                            returningFromSpeech = true
                            voiceReport = ""
                        }.id(speech.id)
                    } else {
                        conversation.id(app.assistantID)
                            .accessibilityHidden(app.spokenConversation != nil)
                            .allowsHitTesting(app.spokenConversation == nil)
                    }
                }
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
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.65), trigger: recording) { _, active in active }
        .sensoryFeedback(.warning, trigger: confirmClearHistory) { _, opening in opening }
        .onDisappear {
            unlockAttempt = nil
            abortTouch()
        }
        .onChange(of: scene) { _, phase in
            if phase == .background { unlockAttempt = nil }
            if phase == .active && voiceReport.contains("语音识别") { voiceReport = VoiceInput.permissionStatus }
            if phase != .active && app.spokenConversation == nil {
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
        .onChange(of:voice.completedToken) { _, token in
            if token != nil && typingNow && recording && !finishing { finishDictation() }
        }
        .onChange(of: app.studioGeneration) { _, _ in
            attachmentReader.reset()
            if app.assistantOpen { app.studio.suspendReads() }
            permissionAttempt = nil
            attachments = false
            importing = false
            referencePrompt = nil
            reviewedDraft = nil
        }
        .onChange(of: app.chatRequiresUnlock) { _, locked in
            guard locked, app.assistantOpen else { return }
            attachmentReader.reset()
            app.studio.suspendReads()
            if app.assistantBusy { app.stopStudio() }
            referencePrompt = nil
            reviewedDraft = nil
            confirmClearHistory = false
            permissionAttempt = nil
            abandonResult()
            dismissKeyboard()
        }
        .onChange(of: app.assistantID) { _, _ in
            // Selection sheets, alerts and unsent take state belong to the prior chat.
            abandonResult()
            referencePrompt = nil
            reviewedDraft = nil
            showHistory = false
            attachments = false
            importing = false
            confirmClearHistory = false
            include = false
            returningFromSpeech = false
            voiceReport = ""
            unlockAttempt = nil
        }
        .onChange(of: app.voicePhase, initial: true) { _, phase in
            if phase == .inactive {
                // An external close must not rearm the same finger before lift.
                focusedChat = nil
                returningFromSpeech = false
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
                    if !verifySharedChat(fromStar: true) { app.openAssistantFromStar() }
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
        GeometryReader { proxy in
            let track = DockTrack(size: proxy.size)
            ZStack(alignment: .leading) {
                dockLens(track)
                HStack(spacing: 0) {
                    ForEach(AppTab.allCases) { tab in
                        tabButton(tab, track: track)
                    }
                }
                .padding(.horizontal, DockLayout.capsulePadding)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Capsule())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .updating($tabContact) { value, contact, _ in
                        contact = track.contact(start: value.startLocation, current: value.location, previous: contact)
                    }
                    .onEnded { value in
                        let final = track.contact(start: value.startLocation, current: value.location, previous: tabContact)
                        if let destination = final?.destination { chooseTab(destination) }
                    }
            )
        }
        .frame(maxWidth: .infinity).frame(height: dock.homeHeight)
        .dockGlass(in: Capsule())
        .chromeIdentity("bottomChrome")
        .sensoryFeedback(.selection, trigger: app.tab)
        .sensoryFeedback(.selection, trigger: tabContact?.candidate) { old, new in
            tabContact?.dragging == true && old != nil && new != nil && old != new
        }
    }

    private func chooseTab(_ tab: AppTab) {
        guard app.isRoot, !app.showMenu, !app.assistantOpen, app.drag == nil, app.tab != tab else { return }
        app.switchTab(tab)
    }

    private func dockLens(_ track: DockTrack) -> some View {
        let dragging = tabContact?.dragging == true
        let pressed = tabContact?.origin == app.tab && tabContact?.candidate == app.tab
        let lifted = (dragging || pressed) && !reduceMotion
        let x = dragging ? (tabContact?.center ?? track.center(app.tab)) : track.center(app.tab)
        let lensFill: Color = reduceTransparency ? .opaqueDockHalo : .dockActiveHalo
        return Capsule()
            .fill(lensFill)
            .overlay {
                if reduceTransparency {
                    Capsule().strokeBorder(Color.opaqueDockHaloBorder, lineWidth: 1)
                } else {
                    Capsule().strokeBorder(Color.dockActiveHaloRim, lineWidth: lifted ? 1.2 : 0.7)
                    if lifted, let point = tabContact?.highlight {
                        // Keep the same outer Liquid Glass surface. A second
                        // overlapping glass shape could merge with the track.
                        Capsule().fill(RadialGradient(colors: [.white.opacity(0.26), .white.opacity(0.08), .clear],
                                                       center: UnitPoint(x: point.x, y: point.y),
                                                       startRadius: 0, endRadius: track.slot * 0.75))
                    }
                }
            }
            .frame(width: track.slot, height: track.innerHeight)
            .scaleEffect(lifted ? (dragging ? 1.07 : 1.04) : 1)
            .animation(reduceMotion ? nil : LayoMotion.microTap, value: lifted)
            .offset(x: x - track.slot / 2)
            .frame(width: track.size.width, height: track.size.height, alignment: .leading)
            .clipShape(Capsule())
            .animation(reduceMotion ? .easeOut(duration: 0.14) : LayoMotion.tabLens, value: app.tab)
            .animation(dragging ? nil : (reduceMotion ? .easeOut(duration: 0.14) : LayoMotion.tabLens), value: dragging)
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func tabButton(_ tab: AppTab, track: DockTrack) -> some View {
        let selected = app.tab == tab
        let pointed = tabContact?.candidate == tab
        let dragging = tabContact?.dragging == true
        let focused = pointed && dragging
        let pressed = pointed && tabContact?.origin == tab && !dragging
        let scale: CGFloat = focused ? 1.04 : (pressed ? (selected ? 1.04 : 0.94) : 1)
        let foreground: Color = selected || focused ? .dockIconActive : (reduceTransparency ? .inkSecondary : .dockIcon)
        return Button { chooseTab(tab) } label: {
            VStack(spacing: 2) {
                Image(systemName: tab.symbol)
                    .accessibilityHidden(true)
                    .font(.system(size: 16, weight: selected ? .semibold : .regular))
                Text(tab.rawValue)
                    .cx(11, selected ? .semibold : .medium, capped: true)
                    .lineLimit(1)
            }
            .foregroundStyle(foreground)
            .scaleEffect(reduceMotion ? 1 : scale)
            .animation(reduceMotion ? nil : LayoMotion.microTap, value: scale)
            .frame(width: track.slot, height: max(44, track.innerHeight))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer { Label(tab.rawValue, systemImage: tab.symbol) }
        .accessibilityLabel(tab.rawValue)
        .cxID("tab." + tab.testID)
        .accessibilityRemoveTraits(selected ? [] : .isSelected)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
        take.cancel()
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
    private func verifySharedChat(fromStar: Bool = false) -> Bool {
        guard app.chatRequiresUnlock else { return false }
        guard !verifying, let request = app.beginAuthentication() else { return true }
        tracking = false
        let attempt = UUID(), generation = app.studioGeneration
        unlockAttempt = attempt
        Task { @MainActor in
            defer { if unlockAttempt == attempt { unlockAttempt = nil } }
            guard await app.authorizeFunds(request), unlockAttempt == attempt,
                scene != .background, !app.chatRequiresUnlock, generation == app.studioGeneration else { return }
            if fromStar { app.openAssistantFromStar() } else { activateKeyboard() }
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
            if recording { finishDictation() }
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
        guard !importing, !app.assistantBusy, canSend else { return }
        do { try app.studio.materialPlan(selection:include ? app.assistantContext.selection : nil).validate(app.studioOptions.provider) }
        catch { app.studioFailure = error.localizedDescription; return }
        let references = outboundReferences
        if !references.isEmpty {
            guard !app.isLocked else {
                app.notice("请先解锁，再核对引用内容。")
                return
            }
            reviewedDraft = app.studio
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
        app.submitStudio(include: include)
    }
    private func enterConversationVoice() {
        guard !recording, !importing, !authorizing, scene == .active else { return }
        abandonResult()
        voiceReport = ""
        dismissKeyboard()
        composerFocused = false
        app.enterSpeech()
    }
    private func beginSpeech() {
        guard typingNow || holdingVoice, app.spokenConversation == nil, !importing,
              !app.assistantBusy, !finishing, !authorizing, scene == .active else { return }
        showHistory = false
        attachments = false
        voiceReport = ""
        dismissKeyboard()
        voice.begin(enabled:app.prefs.useSpeech)
        guard voice.live else {
            voiceReport = VoiceInput.denied ? VoiceInput.permissionStatus :
                (app.prefs.useSpeech ? voice.hint : "听写未开启，可继续打字")
            typing = typingNow
            return
        }
        take.begin(live:false)
        recording = true
        dismissKeyboard()
    }
    private func interruptSpeech() {
        if holdingVoice { abortTouch(); return }
        guard recording else { return }
        app.assistantInput += voice.transcript
        abandonResult()
        voiceReport = "听写中断，已保留文字"
    }
    private func finishDictation() {
        guard recording, !finishing else { return }
        finishing = true
        let id = take.id, generation = app.studioGeneration
        let token = voice.endCapture()
        Task { @MainActor in
            guard let result = await voice.finish(token), typingNow, app.spokenConversation == nil,
                  generation == app.studioGeneration else {
                if id == take.id { abandonResult() }
                return
            }
            guard let completed = take.finish(id, draft: app.assistantInput, text: result.text,
                                              final: result.final, send: false) else { return }
            recording = false
            finishing = false
            app.assistantInput = completed.draft
            if let error = result.failure { voiceReport = error }
            else if result.text.isEmpty { voiceReport = "没听清，请重试" }
            typing = true
            composerFocused = true
        }
    }
    private var composerGemColor: Color { Color.btnStrongBg }
    private func control(_ symbol:String, _ label:String, blue:Bool = false, action:@escaping () -> Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:18,weight:.medium))
                .foregroundStyle(blue ? Color.btnStrongFg : Color.ink)
                .frame(width:34,height:34).background(blue ? composerGemColor : Color.clear,in:Circle())
                .frame(width:44,height:44).contentShape(Rectangle())
        }.accessibilityLabel(label)
    }
    private var shouldFocusComposer: Bool {
        app.assistantOpen && typingNow && !typing && (returningFromSpeech || (app.assistantID != focusedChat && app.studio.cards.isEmpty))
            && app.spokenConversation == nil && !recording && !finishing && !app.assistantBusy
            && !showHistory && !attachments && !importing && scene == .active
    }

    private var assistantEntry: some View {
        AssistantComposer(reader: attachmentReader, recording: recording, include: $include, presented: $attachments,
                          focusInput: { typing = true; composerFocused = true }) {
            if recording { control("xmark","取消本次听写") { abandonResult(); typing = true }.cxID("speech.cancel") }
            ZStack {
                TextField(inputHint: typeSize.isAccessibilitySize && viewportWidth <= 360 ? "输入…" : "告诉叠应…",text:Binding(get:{ app.assistantInput },set:{ if !recording { if app.failedText.isEmpty { app.studioFailure = nil }; app.assistantInput = $0 } }),axis:.vertical)
                    .textFieldStyle(.plain).lineLimit(1...5).cx(17).focused($typing)
                    .fixedSize(horizontal:false,vertical:true).frame(minHeight:44,alignment:.center)
                    .accessibilityFocused($composerFocused)
                    .disabled(recording).opacity(recording ? 0 : 1)
                    .accessibilityHidden(recording)
                    .accessibilityLabel("告诉叠应").cxID("assistant.input")
                    .task { @MainActor in
                        // Keep draft reviews keyboard-free. For text entry, wait out the
                        // dock morph (or reduced fade) before handing focus to the field.
                        guard shouldFocusComposer else { return }
                        let session = app.studioGeneration
                        do { try await Task.sleep(for: .milliseconds(reduceMotion ? 160 : 380)) }
                        catch { return }
                        guard !Task.isCancelled, app.studioGeneration == session, shouldFocusComposer else { return }
                        focusedChat = app.assistantID
                        returningFromSpeech = false
                        typing = true
                        composerFocused = true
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
                control("checkmark","停止并编辑",blue:true) { finishDictation() }.cxID("speech.edit")
            } else {
                control("mic","听写") { beginSpeech() }.cxID("assistant.mic")
                if canSend {
                    control("arrow.up","发送",blue:true) { submit() }
                        .disabled(app.studio.pendingAttachments.contains { $0.phase.processing }).cxID("assistant.send")
                } else {
                    control("waveform","语音对话",blue:true) { enterConversationVoice() }.cxID("assistant.live")
                }
            }
        }.modifier(ComposerGlass()).chromeIdentity("aiOrb")
            .padding(.horizontal,entryMargin)
            .layoutPriority(1)
    }
    private var assistantMore: some View {
        Menu {
            Text("服务 · " + (app.studioOptions.provider == .plan ? "ChatGPT 套餐 " + app.studioOptions.model : app.studioOptions.provider.rawValue))
            if canSend { Button("语音对话") { enterConversationVoice() }.cxID("assistant.live.more") }
            if app.outgoingDialog != nil {
                Button("结束本次追问") { app.studio.dialog = nil; app.persistAttachments() }
            }
            if let message = app.assistantSession.last(where: { $0.role == "assistant" }),
               let answer = message.text.nonempty {
                Button("整理为手记草稿") {
                    guard !app.isLocked, !app.assistantBusy, app.studio.cards.isEmpty else { return }
                    let used = app.studio.suppliedMaterial(to: message)
                    app.studio.cards = [AssistantCard(kind: .note,
                        values: ["标题": String(answer.prefix(30)), "正文": answer,
                                 "来源": used ? app.studio.attachmentSource : ""],
                        original: used ? app.studio.reviewedMaterial : "", external: true)]
                    app.persistAttachments()
                }.disabled(!app.studio.cards.isEmpty || app.isLocked).cxID("assistant.more.note")
            }
            if app.studio.consumed == true && app.studio.hasMaterial {
                Button("再次附带上次材料") {
                    app.studio.consumed = nil
                    app.persistAttachments()
                }.disabled(app.isLocked).cxID("assistant.more.reuse")
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 17, weight: .medium)).frame(minWidth: 44, minHeight: 44)
        }.accessibilityLabel("更多操作").cxID("assistant.more")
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
    @ViewBuilder private var conversationHistory: some View {
        let saved = app.savedConversations
        let past = saved.filter { !$0.isDraft }
        let drafts = saved.filter(\.isDraft)
        let active = !app.assistantSession.isEmpty
        let canClear = active || app.studio != StudioDraft() || !saved.isEmpty ||
            app.assistantInput.nonempty != nil || app.workspace.local.assistantLog?.isEmpty == false
        HStack {
            Text("会话记录 · \(past.count + (active ? 1 : 0))").cx(14, .medium).monospacedDigit()
            Spacer()
            if canClear {
                Button("清空会话", role: .destructive) { confirmClearHistory = true }
                    .hitArea(64, 44).cxID("assistant.history.clear")
            }
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if active {
                    Button("返回当前对话") { showHistory = false }.hitArea(80, 44)
                }
                ForEach(past) { item in historyEntry(item) }
                if !active && past.isEmpty { NoRows(title: "暂无会话") }
                if !drafts.isEmpty {
                    Text("未发送的草稿").cx(13, .semibold).foregroundStyle(Color.muted)
                    ForEach(drafts) { item in historyEntry(item) }
                }
            }.flexStart()
        }.frame(maxHeight: .infinity).scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
    }
    private func historyEntry(_ item: AssistantThread) -> some View {
        Button {
            if app.openConversation(item.id) { focusedChat = item.id; showHistory = false }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).lineLimit(2).cx(16, .medium)
                if let last = item.messages.last {
                    Text(last.date.formatted(date: .abbreviated, time: .shortened))
                        .cx(12).foregroundStyle(Color.muted)
                }
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }.accessibilityHint(item.isDraft ? "恢复未发送的草稿" : "打开并继续此对话")
            .cxID(item.isDraft ? "assistant.history.draft" : "assistant.history.open")
    }

    private var conversationLocked: Bool {
        app.chatRequiresUnlock || (app.isLocked &&
            (showHistory || app.studio.cards.contains { $0.kind.financial || $0.securityCard }))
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
                            let attempt = UUID(), generation = app.studioGeneration
                            permissionAttempt = attempt
                            Task { @MainActor in
                                defer { if permissionAttempt == attempt { permissionAttempt = nil } }
                                let authorized = await VoiceInput.authorize()
                                guard permissionAttempt == attempt, generation == app.studioGeneration,
                                      app.assistantOpen, !app.chatRequiresUnlock else { return }
                                if authorized {
                                    app.change { $0.useSpeech = true }
                                    voiceReport = "已开启，请点听写或语音对话"
                                } else { voiceReport = VoiceInput.permissionStatus }
                            }
                        }.disabled(authorizing).foregroundStyle(Color.action)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
            }
            if conversationLocked {
                Button("解锁后查看会话和账务草稿") {
                    if app.prefs.useBiometrics {
                        if let request = app.beginAuthentication() { Task { _ = await app.authorizeFunds(request) } }
                    } else { app.revealFigures() }
                }.padding(.vertical,12)
                Spacer()
            } else if showHistory {
                conversationHistory
            } else {
                AssistantDeck(working: $importing, hasPageReference: include, attachmentReader: attachmentReader)
                    .disabled(recording)
            }
            if !conversationLocked && !attachments && !app.assistantBusy && app.studioFailure == nil && !app.failedText.isEmpty {
                Button("恢复暂存输入") { swapFailedInput() }.cxID("assistant.restore")
            }
            if !conversationLocked, !attachments, let failure = app.studioFailure {
                HStack {
                    Text(failure).cx(13).foregroundStyle(Color.warn).flexStart()
                    if !app.failedText.isEmpty {
                        Button("恢复上条") {
                            swapFailedInput()
                        }.foregroundStyle(Color.action).cxID("assistant.restore")
                    } else {
                        Button("重试") { submit() }.foregroundStyle(Color.action)
                            .disabled(!canSend).cxID("assistant.retry")
                    }
                }
            }
            if !conversationLocked && !showHistory {
                if let answer = app.assistantSession.last, app.studio.suppliedMaterial(to:answer),
                   app.studio.cards.isEmpty && app.studio.audience == app.studioOptions.audience && !app.isLocked {
                    Button("继续附上本次原件") {
                        app.studio.consumed = nil
                        app.persistAttachments()
                    }.hitArea(96,44).disabled(app.assistantBusy || recording || importing).cxID("assistant.followup.attach")
                }
                if app.assistantContext.selection?.nonempty != nil && !include {
                    Button { include = true } label: {
                        Label("引用正文", systemImage: "text.quote").cx(13, .medium)
                            .padding(.horizontal, 9).frame(minHeight: 32)
                            .background(Color.surfaceControl, in: Capsule()).hitArea(64, 44)
                    }.disabled(app.assistantBusy || recording || app.isLocked)
                }
            }
            if !conversationLocked && !showHistory { assistantEntry.disabled(importing) }
            }
            .padding(.horizontal, 14).padding(.top, 4)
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
                    Text(app.assistantSession.first(where:{ $0.role == "user" })?.text.nonempty ?? "叠应")
                        .cx(16, .semibold, capped: true).lineLimit(1).foregroundStyle(Color.ink)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !showHistory {
                        assistantMore.disabled(importing || recording || app.assistantBusy || app.isLocked)
                    }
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
            .sheet(isPresented:Binding(get:{ referencePrompt != nil },set:{ if !$0 { referencePrompt = nil; reviewedDraft = nil } })) {
                NavigationStack {
                    ScrollView { Text(referencePrompt ?? "").textSelection(.enabled).padding() }
                        .navigationTitle("核对本次引用")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement:.cancellationAction) { Button("取消") { referencePrompt = nil; reviewedDraft = nil } }
                            ToolbarItem(placement:.confirmationAction) {
                                Button("确认发送") {
                                    let saved = referencePrompt
                                    referencePrompt = nil
                                    defer { reviewedDraft = nil }
                                    guard let saved, saved == outboundReferences, reviewedDraft == app.studio, app.assistantOpen, !app.assistantBusy,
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
    }
}

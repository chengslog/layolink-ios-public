import AVFoundation
import Combine
import SwiftUI
import UIKit

/// Each synthesizer and delegate serve a single playback ticket. The delegate
/// may finish after an explicit stop or a route change, even on the same phrase.
private final class AssistantSpeechDelegate: NSObject, AVSpeechSynthesizerDelegate {
    enum Event { case began, finished, cancelled }
    let receive: @MainActor (Event) -> Void
    init(receive: @escaping @MainActor (Event) -> Void) { self.receive = receive }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        Task { @MainActor [receive] in receive(.began) }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [receive] in receive(.finished) }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [receive] in receive(.cancelled) }
    }
}

@MainActor private final class AssistantSpeechPlayer {
    private var synthesizer: AVSpeechSynthesizer?
    private var delegate: AssistantSpeechDelegate?
    private var active: UUID?
    private var activated = false
    private var began = false
    private var watchdog: Task<Void, Never>?
    private var completion: ((String?) -> Void)?

    func play(_ output: SpokenConversation.Playback, completion: @escaping (String?) -> Void) {
        stop()
        guard let voice = AVSpeechSynthesisVoice(language: "zh-CN") else {
            completion("本机没有可用的普通话声音，请查看字幕或重试。")
            return
        }
        active = output.id
        self.completion = completion
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playback, mode: .spokenAudio, options: [])
            try audio.setActive(true)
            activated = true
            guard !audio.currentRoute.outputs.isEmpty else { finish("当前没有音频输出，请检查设备后重试。"); return }
            guard audio.outputVolume > 0 else { finish("当前音量为零，可查看字幕或调整音量后重试。"); return }
        } catch {
            finish("无法启动播报，请检查音频设备后重试。")
            return
        }
        let speaker = AVSpeechSynthesizer()
        speaker.usesApplicationAudioSession = true
        let phrase = AVSpeechUtterance(string: output.text)
        phrase.voice = voice
        phrase.rate = AVSpeechUtteranceDefaultSpeechRate
        let callbacks = AssistantSpeechDelegate { [weak self] event in
            guard let self, self.active == output.id else { return }
            switch event {
            case .began:
                self.began = true
                self.armTimeout(output.id, seconds: max(30, output.text.count * 2 + 10))
            case .finished: self.finish(self.began ? nil : "未能开始播报，请重试。")
            case .cancelled: self.finish("播报已中断，请重试或查看字幕。")
            }
        }
        delegate = callbacks
        speaker.delegate = callbacks
        synthesizer = speaker
        armTimeout(output.id, seconds: 8)
        speaker.speak(phrase)
    }
    private func armTimeout(_ id: UUID, seconds: Int) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self, self.active == id else { return }
            self.finish("播报没有响应，可重试或查看字幕。")
        }
    }
    private func finish(_ error: String?) {
        let deliver = completion
        stop()
        deliver?(error)
    }
    func stop() {
        active = nil
        completion = nil
        watchdog?.cancel()
        watchdog = nil
        synthesizer?.delegate = nil
        delegate = nil
        if let synthesizer { _ = synthesizer.stopSpeaking(at: .immediate) }
        synthesizer = nil
        began = false
        if activated {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            activated = false
        }
    }
}

/// Work changes in response to actual recognizer, provider and AVSpeech
/// callbacks. There is no simulated playback clock or transcript-driven audio.
struct AssistantVoicePage: View {
    @Environment(AppStore.self) private var app
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.cxReduceTransparency) private var opaque
    @Environment(\.dynamicTypeSize) private var typeSize
    let id: UUID
    let voice: VoiceInput
    let returnToText: () -> Void
    @State private var output = AssistantSpeechPlayer()
    @State private var activeTake: UUID?
    @State private var captureGeneration: UUID?
    @State private var finishing: UUID?
    @State private var silence: Task<Void, Never>?
    @State private var recognition: Task<Void, Never>?
    @State private var authorization: Task<Void, Never>?
    @State private var leaving = false
    @AccessibilityFocusState private var statusFocus: Bool

    private var state: SpokenConversation? {
        guard app.spokenConversation?.id == id else { return nil }
        return app.spokenConversation
    }
    private var current: Bool { !leaving && state != nil && app.validSpeechSession }
    var body: some View {
        Group {
            if let session = state {
                VStack(spacing: 10) {
                    header(session)
                    stage(session)
                    controls(session)
                }.padding(.horizontal, 14).padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Horizon(tab: app.tab, detail: true).ignoresSafeArea() }
        .accessibilityElement(children: .contain).cxID("speech.page")
        .onChange(of: state?.active, initial: true) { _, work in drive(work) }
        .onChange(of: state?.phase, initial: true) { _, phase in
            guard let phase, current else { return }
            statusFocus = true
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement, argument: phase.rawValue)
            }
        }
        .onChange(of: app.validSpeechSession) { _, valid in
            if !valid && !leaving { exit() }
        }
        .onChange(of: voice.transcript) { _, text in
            silence?.cancel()
            guard current, let take = activeTake, state?.active == .listen(take), text.nonempty != nil else { return }
            silence = Task { @MainActor in
                do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
                finishTake(take)
            }
        }
        .onChange(of: voice.completedToken) { _, token in
            if let token, token == captureGeneration, let take = activeTake { finishTake(take) }
        }
        .onChange(of: scene) { _, phase in
            if phase != .active && authorization == nil { interrupt("语音已暂停，返回后请重试。") }
            if phase == .active, case .listen = state?.active { drive(state?.active) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: RunLoop.main)) { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            interrupt("音频被系统中断，请重试。")
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: RunLoop.main)) { note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                  reason == .oldDeviceUnavailable || reason == .noSuitableRouteForCategory else { return }
            interrupt("音频设备已断开，请检查输出后重试。")
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .receive(on: RunLoop.main)) { _ in interrupt("系统音频已重置，请重试。") }
        .onDisappear {
            if !leaving {
                leaving = true
                stopIO()
                app.endSpeech(id)
            }
        }
    }

    private func drive(_ work: SpokenConversation.Work?) {
        guard current, let work, work == state?.active else { return }
        switch work {
        case .listen(let take):
            guard scene == .active, state?.muted == false, activeTake != take else { return }
            output.stop()
            voice.begin(enabled: app.prefs.useSpeech)
            guard voice.live else {
                let reason = app.prefs.useSpeech ? voice.hint : "本机听写未启用，可授权后重试。"
                app.spokenConversation?.fail(work, reason: reason)
                return
            }
            activeTake = take
            captureGeneration = voice.generation
        case .request(let turn):
            stopCapture()
            app.submitVoice(turn)
        case .speak(let playback):
            stopCapture()
            guard scene == .active else { interrupt("当前无法播报，请回到应用后重试。"); return }
            output.play(playback) { error in
                guard current, state?.active == .speak(playback) else { return }
                if let error { app.spokenConversation?.fail(work, reason: error) }
                else if scene == .active { app.spokenConversation?.played(playback) }
                else { interrupt("语音已暂停，请重试。") }
            }
        case .muted: stopCapture()
        }
    }
    private func finishTake(_ take: UUID) {
        guard current, scene == .active, activeTake == take, finishing == nil,
              captureGeneration == voice.generation, state?.active == .listen(take) else { return }
        silence?.cancel()
        finishing = take
        let token = voice.endCapture()
        recognition = Task { @MainActor in
            let result = await voice.finish(token)
            guard !Task.isCancelled, current, finishing == take, state?.active == .listen(take) else { return }
            finishing = nil
            activeTake = nil
            captureGeneration = nil
            guard let result, result.failure == nil else {
                app.spokenConversation?.fail(.listen(take), reason: result?.failure ?? "没有收到识别结果，请重试。")
                return
            }
            app.spokenConversation?.accept(result.text, final: result.final, take: take)
        }
    }
    private func stopCapture() {
        silence?.cancel()
        silence = nil
        recognition?.cancel()
        recognition = nil
        activeTake = nil
        finishing = nil
        if captureGeneration == voice.generation { voice.cancel() }
        captureGeneration = nil
    }
    private func stopIO() {
        authorization?.cancel()
        authorization = nil
        stopCapture()
        output.stop()
    }
    private func interrupt(_ reason: String) {
        guard current, state?.active != nil, state?.active != .muted else { return }
        stopIO()
        app.interruptSpeechSession(id, reason: reason)
    }
    private func exit() {
        guard !leaving else { return }
        leaving = true
        stopIO()
        guard state != nil else { return }
        app.endSpeech(id)
        returnToText()
    }
    private func retry() {
        guard current, scene == .active, authorization == nil, let state else { return }
        if case .listen = state.work, !app.prefs.useSpeech || !VoiceInput.granted {
            if VoiceInput.denied {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                return
            }
            authorization = Task { @MainActor in
                let allowed = await VoiceInput.authorize()
                guard !Task.isCancelled, current else { return }
                authorization = nil
                if allowed { app.change { $0.useSpeech = true } }
                app.spokenConversation?.retry()
            }
        } else {
            app.spokenConversation?.retry()
        }
    }

    private func header(_ session: SpokenConversation) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("语音对话").cx(17, .semibold)
                Text(session.provider == .local ? "本机整理 · 逐轮播报" :
                     "停顿后发送文字至" + session.provider.rawValue + " · 本机播报")
                    .cx(12).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { app.spokenConversation?.captions.toggle() } label: {
                Image(systemName: session.captions ? "captions.bubble.fill" : "captions.bubble")
                    .font(.system(size: 20)).frame(width: 48, height: 48).toolbarGlass(in: Circle())
            }
            .accessibilityLabel("字幕").accessibilityValue(session.captions ? "开启" : "关闭")
            .cxID("speech.captions")
        }
    }
    private func stage(_ session: SpokenConversation) -> some View {
        GeometryReader { area in
            let diameter = min(216, max(92, min(area.size.width * 0.62, area.size.height * 0.46)))
            ScrollView {
                VStack(spacing: 16) {
                    if case .speak(let ticket) = session.active {
                        Button {
                            guard current, state?.active == .speak(ticket) else { return }
                            output.stop()
                            app.spokenConversation?.played(ticket)
                        } label: {
                            orb(session, diameter: diameter)
                                .overlay {
                                    Text("停止播报").cx(13, .semibold, capped: true).lineLimit(1)
                                        .minimumScaleFactor(0.8).foregroundStyle(Color.ink)
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(Color.surfaceCardSolid, in: Capsule())
                                }
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("停止本次播报")
                        .accessibilityHint(session.muted ? "保持静音" : "回到聆听").cxID("speech.stop")
                    } else {
                        orb(session, diameter: diameter)
                    }
                    Text(session.phase.rawValue).cx(24, .semibold).foregroundStyle(Color.ink)
                        .accessibilityLabel("语音状态，" + session.phase.rawValue)
                        .accessibilityFocused($statusFocus).cxID("speech.state")
                    if session.muted && session.phase != .muted {
                        Label("麦克风已静音", systemImage: "mic.slash.fill").cx(14, .medium)
                    }
                    if let fault = session.failure {
                        Text(fault).cx(15).foregroundStyle(Color.warn).multilineTextAlignment(.center)
                        HStack(spacing: 18) {
                            Button("重试", action: retry).hitArea(56, 44)
                                .disabled(authorization != nil || scene != .active).cxID("speech.retry")
                            if !session.captions {
                                Button("查看字幕") { app.spokenConversation?.captions = true }
                                    .hitArea(80, 44).cxID("speech.read")
                            }
                        }.foregroundStyle(Color.action)
                        if case .listen = session.work, VoiceInput.denied {
                            Button("系统设置") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                            }.hitArea(80, 44)
                        }
                    }
                    if session.captions {
                        let partial = session.phase == .listening ? voice.transcript.nonempty : nil
                        if let mine = partial ?? session.heard.nonempty {
                            ConversationBubble(text: mine, mine: true).cxID("speech.caption.input")
                        }
                        if partial == nil, let text = session.answer.nonempty {
                            ConversationBubble(text: text, mine: false).cxID("speech.caption.output")
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: area.size.height, alignment: .center)
            }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
        }
    }

    private func orb(_ session: SpokenConversation, diameter: CGFloat) -> some View {
        let still = reduced || session.phase == .muted || session.phase == .error
        let swatch = LayoTagSwatch.named("紫罗兰")
        let violet = swatch.map { Color(cx: $0.lightDot) } ?? Color.btnStrongBg
        let lilac = swatch.map { Color(cx: $0.darkDot) } ?? Color.btnSoftPrimaryBg
        return TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: still)) { tick in
            let speed: Double = session.phase == .thinking ? 3.2 : session.phase == .answering ? 2.4 : 1.6
            let angle = still ? 0 : tick.date.timeIntervalSinceReferenceDate * speed
            let wave = still ? 0 : sin(angle)
            let level = !still && session.phase == .listening ? voice.meter?.levels.last ?? 0 : 0
            let center = UnitPoint(x: 0.38 + 0.13 * CGFloat(wave), y: 0.32 + (still ? 0 : 0.12 * CGFloat(cos(angle))))
            Circle()
                .fill(RadialGradient(colors: [Color.white, lilac, violet, violet.opacity(opaque ? 1 : 0.76)],
                                     center: center, startRadius: 0, endRadius: diameter * 0.74))
                .shadow(color: violet.opacity(opaque ? 0 : 0.19), radius: diameter * 0.13, y: 8)
                .frame(width: diameter, height: diameter)
                .scaleEffect(still ? 1 : CGFloat(1 + wave * 0.035 + level * 0.08))
                .overlay {
                    if session.phase == .muted || session.phase == .error {
                        Image(systemName: session.phase == .error ? "exclamationmark.triangle.fill" : "mic.slash.fill")
                            .font(.system(size: diameter * 0.18, weight: .semibold)).foregroundStyle(.white)
                    }
                }
        }.accessibilityHidden(true)
    }
    private func controls(_ session: SpokenConversation) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Button {
                guard current else { return }
                if case .listen = session.work { stopCapture() }
                app.spokenConversation?.toggleMute()
            } label: {
                key(session.muted ? "mic.slash.fill" : "mic.fill", session.muted ? "取消静音" : "静音")
            }.accessibilityLabel("静音").accessibilityValue(session.muted ? "开启" : "关闭")
                .cxID("speech.mute")
            Button(action: exit) { key("keyboard", "切换文字") }.cxID("speech.text")
            Button(action: exit) { key("phone.down.fill", "结束", end: true) }.cxID("speech.close")
        }.frame(maxWidth: .infinity)
    }
    private func key(_ icon: String, _ label: String, end: Bool = false) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 21, weight: .medium))
                .frame(width: 56, height: 56)
                .background(end ? Color.surfaceDanger : Color.clear, in: Circle())
                .toolbarGlass(in: Circle())
            Text(label).cx(typeSize.isAccessibilitySize ? 12 : 14, .medium)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .top)
        .foregroundStyle(end ? Color.danger : Color.ink)
        .contentShape(Rectangle())
    }
}

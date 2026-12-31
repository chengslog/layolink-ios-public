import AVFoundation
import AppIntents
import LocalAuthentication
import Observation
import Security
import Speech
import SwiftUI
import UserNotifications

enum Secret: String {
    case localHost, localRegistration, planSession, linkToken, pairing, modelKey, priceKey
    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "chaoxi") + ".credentials",
            kSecAttrAccount as String: rawValue,
            kSecAttrSynchronizable as String: false,
        ]
    }
    func read() throws -> String {
        var fields = query
        fields[kSecReturnData as String] = true
        fields[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(fields as CFDictionary, &result)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8)
        else {
            throw ChaoXiError.invalid("钥匙串暂不可用，请解锁设备后再试。")
        }
        return value
    }
    func save(_ text: String) throws {
        if text.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw ChaoXiError.invalid("无法移除钥匙串中的授权。")
            }
            return
        }
        let attrs: [String: Any] = [
            kSecValueData as String: Data(text.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item.merge(attrs) { _, b in b }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        if status != errSecSuccess { throw ChaoXiError.invalid("无法把授权保存到本机钥匙串。") }
    }
}

extension Notification.Name {
    static let cxOpenTask = Notification.Name("ChaoXiOpenTask")
}
final class PhoneAlerts: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = PhoneAlerts()
    func attach() {
        UNUserNotificationCenter.current().delegate = self
    }
    func request() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }
    func refresh(_ book: Workspace) async {
        let center = UNUserNotificationCenter.current()
        let ours = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("cx.") }
        if Task.isCancelled { return }
        center.removePendingNotificationRequests(withIdentifiers: ours)
        guard book.sample.source != "preview-only" else { return }
        if book.local.optionsValue.studio?.proactive == true {
            let content = UNMutableNotificationContent()
            content.title = "叠应 · 每日简报"
            content.body = "打开助手，查看今天的待办和复盘。"
            let trigger = UNCalendarNotificationTrigger(dateMatching:DateComponents(hour:8,minute:0),repeats:true)
            try? await center.add(UNNotificationRequest(identifier:"cx.brief",content:content,trigger:trigger))
        }
        guard book.local.optionsValue.alerts else { return }
        let now = DayBoundary.timestamp(Date())
        let rows = book.allTasks.filter { $0.status == "todo" && ($0.reminder ?? 0) > now }.sorted {
            ($0.reminder ?? 0) < ($1.reminder ?? 0)
        }
        for item in rows.prefix(60) {
            guard let time = item.reminder, !Task.isCancelled else { return }
            let content = UNMutableNotificationContent()
            content.title = "叠应 · 待办"
            content.body = item.title
            content.sound = .default
            content.userInfo = ["task": item.id]
            var date = DayBoundary.calendar.dateComponents(
                [.year, .month, .day, .hour, .minute, .second], from: DayBoundary.date(time))
            date.timeZone = DayBoundary.calendar.timeZone
            let trigger = UNCalendarNotificationTrigger(dateMatching: date, repeats: false)
            try? await center.add(
                UNNotificationRequest(identifier: "cx." + item.id, content: content, trigger: trigger))
        }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions
    { [.banner, .sound] }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse)
        async
    {
        if response.notification.request.identifier == "cx.brief" {
            await MainActor.run {
                QuickIntentRoute.brief = true
                QuickIntentRoute.handlePending()
            }
            return
        }
        guard let key = response.notification.request.content.userInfo["task"] as? String else { return }
        await MainActor.run { NotificationCenter.default.post(name: .cxOpenTask, object: key) }
    }
}

@MainActor
@Observable
final class VoiceInput {
    var transcript = ""
    private var capture = VoiceCapture()
    var meter: VoiceMeter? { capture.meter }
    private var activated = false
    private var ended = false
    private var finalReceived = false
    private var status = "正在准备"
    var releaseHint: String { status == "正在准备" ? "没听清，请再试一次" : status }
    var hint: String { live ? "正在听" : status }
    var live: Bool { capture.isActive }
    private(set) var completedToken: UUID?
    private var failure: String?
    @ObservationIgnored private var watchdog: Task<Void,Never>?
    #if DEBUG && targetEnvironment(simulator)
    private var attempt = 0
    #endif
    // A disappearing conversation must never stop a newer dictation that
    // has already acquired this shared input.
    private(set) var generation = UUID()
    // Never retain an audio graph across captures or a media services reset.
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var job: SFSpeechRecognitionTask?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var tappedInput: AVAudioInputNode?

    static var permissionStatus: String {
        let recognition: String
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: recognition = "已允许"
        case .restricted: recognition = "受限"
        case .denied: recognition = "已拒绝"
        default: recognition = "未请求"
        }
        let mic = AVAudioApplication.shared.recordPermission
        return "麦克风" + (mic == .granted ? "已允许" : mic == .denied ? "已拒绝" : "未请求") + " · 语音识别" + recognition
    }
    static var granted: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized && AVAudioApplication.shared.recordPermission == .granted
    }
    static var denied: Bool {
        let speech = SFSpeechRecognizer.authorizationStatus()
        return speech == .denied || speech == .restricted || AVAudioApplication.shared.recordPermission == .denied
    }
    static func authorize() async -> Bool {
        let speech: Bool = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { status in c.resume(returning: status == .authorized) }
        }
        guard speech else { return false }
        let mic: Bool = await withCheckedContinuation { c in
            AVAudioApplication.requestRecordPermission { ok in c.resume(returning: ok) }
        }
        return mic
    }
    func begin(enabled: Bool) {
        cancel()
        status = enabled ? "正在准备" : "未启用听写，松开打字"
        guard enabled else { return }
        #if DEBUG && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-AudioFixture"), args.contains("-ChaoXiScreens"), args.contains("-TestStorage") {
            let token = generation
            startCapture(token)
            attempt += 1
            if attempt > 1 {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for:.milliseconds(350))
                    guard let self, self.generation == token, self.live else { return }
                    self.capture.receive(0.6,from:token,at:.now)
                    self.receive("明天去取件",failed:false,final:false,token:token)
                    // Keep manual takes open for a user action, even on a slow simulator.
                    guard self.attempt == 3 else { return }
                    try? await Task.sleep(for:.milliseconds(1400))
                    self.receive("明天去取件",failed:false,final:true,token:token)
                }
            }
            return
        }
        #endif
        guard Self.granted else {
            status = Self.permissionStatus
            return
        }
        guard let device = SFSpeechRecognizer(locale: Locale(identifier: "zh_CN")), device.isAvailable,
            device.supportsOnDeviceRecognition
        else {
            status = "本机普通话听写不可用"
            return
        }
        let token = generation
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true)
            activated = true
            guard session.isInputAvailable else { throw ChaoXiError.invalid("没有可用的麦克风。") }
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            req.requiresOnDeviceRecognition = true
            request = req
            recognizer = device
            let engine = AVAudioEngine()
            self.engine = engine
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0 && format.sampleRate > 0 else { throw ChaoXiError.invalid("没有可用的麦克风。") }
            job = device.recognitionTask(with: req) { [weak self] value, error in
                let text = value?.bestTranscription.formattedString
                let failed = error != nil
                let final = value?.isFinal == true
                Task { @MainActor in
                    self?.receive(text,failed:failed,final:final,token:token)
                }
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                req.append(buffer)
                guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
                var sum: Float = 0
                for i in stride(from: 0, to: Int(buffer.frameLength), by: 4) { sum += channel[i] * channel[i] }
                let amplitude = min(1, Double((sum * 4 / Float(buffer.frameLength)).squareRoot()) * 15)
                Task { @MainActor in
                    self?.capture.receive(amplitude, from: token, at: .now)
                }
            }
            tappedInput = input
            engine.prepare()
            try engine.start()
            startCapture(token)
        } catch {
            cancel()
            status = "录音暂不可用"
        }
    }
    private func receive(_ text: String?, failed: Bool, final: Bool, token: UUID) {
        guard generation == token, !ended else { return }
        if let value = text?.nonempty { transcript = value }
        guard failed || final else { return }
        ended = true
        finalReceived = final && !failed && text?.nonempty != nil
        if failed { failure = "听写中断，请重试" }
        status = failure ?? "听写结束"
        stopCapture()
        completedToken = token
    }
    private func startCapture(_ token: UUID) {
        capture.start(token)
        watchdog = Task { @MainActor [weak self] in
            for seconds in 1...60 {
                do { try await Task.sleep(for:.seconds(1)) } catch { return }
                guard let self, self.generation == token, self.live else { return }
                if seconds >= 4 && self.meter == nil { self.failure = "未收到麦克风音频，请重试" }
                else if seconds >= 12 && self.transcript.isEmpty { self.failure = "未识别到语音，请重试" }
                else if seconds == 60 { self.failure = "已达录音时限，请核对文字" }
                else { continue }
                self.ended = true
                self.stopCapture()
                self.job?.cancel()
                self.completedToken = token
                return
            }
        }
    }
    private func stopCapture() {
        watchdog?.cancel()
        watchdog = nil
        capture.stop()
        if let engine, engine.isRunning { engine.stop() }
        // Avoid requesting a new input node from an invalidated audio graph.
        tappedInput?.removeTap(onBus: 0)
        tappedInput = nil
        engine = nil
        request?.endAudio()
        request = nil
        if activated {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            activated = false
        }
    }
    func interrupt() {
        guard activated || job != nil else { return }
        let partial = transcript
        cancel()
        transcript = partial
        status = "听写中断"
    }
    // End capture in the release event. Only recognition gets a bounded grace period.
    func endCapture() -> UUID {
        stopCapture()
        return generation
    }
    func finish(_ token: UUID) async -> (text: String, final: Bool, failure: String?)? {
        guard generation == token else { return nil }
        for _ in 0..<20 {
            guard generation == token, !Task.isCancelled else { return nil }
            if job == nil || ended { break }
            try? await Task.sleep(for:.milliseconds(100))
        }
        guard generation == token else { return nil }
        let result = (transcript, finalReceived, failure)
        cancel()
        return result
    }
    func cancel() {
        generation = UUID()
        stopCapture()
        job?.cancel()
        job = nil
        recognizer = nil
        ended = false
        failure = nil
        completedToken = nil
        finalReceived = false
        transcript = ""
        status = "正在准备"
    }
}

extension AppStore {
    func authorizeFunds(_ request: UUID) async -> Bool {
        guard authenticating(request) else { return false }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            finishAuthentication(request, success: false)
            message = "请先在 iPhone 设置设备密码或面容 ID。"
            return false
        }
        do {
            let result = try await context.evaluatePolicy(
                .deviceOwnerAuthentication, localizedReason: "验证身份以打开叠应的投资数据")
            return finishAuthentication(request, success: result && !Task.isCancelled)
        } catch { return finishAuthentication(request, success: false) }
    }
}

@MainActor enum QuickIntentRoute {
    static weak var current: AppStore?
    static var brief = false
    static var materials = [String]()
    static var pending = [String]()

    static func available(_ app: AppStore) -> Bool {
        !app.assistantOpen && !app.assistantBusy && app.editor == nil && app.taskDraft == nil
            && !app.composing && !app.activePanel && !app.isSelecting && !app.inTransfer
            && !app.showMenu && app.drag == nil && app.folderReveal == nil && !app.editingTrade
    }

    static func handlePending() {
        guard let app = current else { return }
        // Do not lose a second intent or replace an active editor. Store task proposals in the existing archive.
        if !pending.isEmpty {
            let rows = pending.reversed().map { Proposal(title: $0, rows: [.init(title: $0)], source: "快捷指令") }
            guard app.update({ w in
                w.pending.insert(contentsOf: rows, at: 0)
                return true
            }) == true else { return }
            pending.removeAll()
            if available(app), let first = rows.first { app.editor = .proposal(first.id) }
            else { app.notice("快捷指令已暂存，可在待办目录核对") }
        }
        guard available(app), !app.chatRequiresUnlock, app.assistantInput.isEmpty, app.studio == StudioDraft() else { return }
        if !materials.isEmpty && !app.isLocked {
            app.assistantOpen = true
            app.voicePhase = .typing
            _ = app.enqueueAttachments([.quote(materials.removeFirst(), name: "快捷指令引用")])
        } else if brief && app.studioOptions.proactive {
            brief = false
            app.assistantInput = "每日简报"
            app.assistantOpen = true
            app.voicePhase = .typing
            app.submitStudio(include:false)
        }
    }
}
struct ShareAssistantIntent: AppIntent {
    static var title: LocalizedStringResource = "用叠应助手分析分享内容"
    static var openAppWhenRun: Bool = true
    @Parameter(title:"分享的文本或链接") var content: String
    @MainActor func perform() async throws -> some IntentResult {
        QuickIntentRoute.materials.append(try content.required("分享内容",limit:12000))
        QuickIntentRoute.handlePending()
        return .result()
    }
}
struct CaptureIntent: AppIntent {
    static var title: LocalizedStringResource = "在叠应中记录待办"
    static var openAppWhenRun: Bool = true
    @Parameter(title: "待办内容") var titleText: String
    @MainActor func perform() async throws -> some IntentResult {
        QuickIntentRoute.pending.append(try titleText.required("待办标题", limit: 1800))
        QuickIntentRoute.handlePending()
        return .result()
    }
}
struct ChaoXiShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CaptureIntent(), phrases: ["在\(.applicationName)里记待办", "用\(.applicationName)记录任务"],
            shortTitle: "记录待办", systemImageName: "checklist")
    }
}

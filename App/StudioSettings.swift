import SwiftUI

struct AssistantSettingsCard<Content: View>: View {
    let title: String
    var footer: String? = nil
    let content: Content

    init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        OptionGroup(title, footer: footer) {
            VStack(alignment: .leading, spacing: 12) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
        }
    }
}

// Only mounted for the selected subscription service. A catalog request
// cannot take ownership of the screen again after a switch or dismissal.
struct StudioSettings: View {
    @Environment(\.accessibilityReduceMotion) private var motionReduced
    private enum ActiveJob { case login, refresh, probe, logout }

    @Environment(AppStore.self) private var app
    @State private var status = ""
    @State private var models: [(String, String)] = []
    @State private var job: Task<Void, Never>?
    @State private var activeJob: ActiveJob?
    @State private var manageOpen = false
    @State private var confirmUnlink = false
    @State private var revoke = false
    @State private var feedback = ""
    @State private var feedbackIsWarning = false

    private var options: StudioOptions { app.studioOptions }
    private var fixture: Bool {
        #if DEBUG && targetEnvironment(simulator)
        return app.testClock != nil && ProcessInfo.processInfo.arguments.contains("-ServiceFixture")
        #else
        return false
        #endif
    }

    private func refreshStatus() {
        #if DEBUG && targetEnvironment(simulator)
        if fixture {
            let args = ProcessInfo.processInfo.arguments
            let suffix = args.contains("-ExpiredPlan") ? "需刷新" : args.contains("-ConsentPlan") ? "未授权套餐" : "已授权"
            status = args.contains("-SignedOutPlan") ? "未登录" : "sample-long-account-for-layout-checks@example.invalid · " + suffix
            return
        }
        #endif
        status = PlanSession.shared.status
    }

    private func run(_ kind: ActiveJob, _ operation: @escaping @MainActor () async throws -> Void) {
        guard job == nil, options.provider == .plan else { return }
        feedback = ""
        feedbackIsWarning = false
        activeJob = kind
        let scope = options.audience
        let profile = app.workspace.local.pairedID
        job = Task { @MainActor in
            defer {
                if !Task.isCancelled {
                    job = nil
                    activeJob = nil
                    if options.provider == .plan && profile == app.workspace.local.pairedID { refreshStatus() }
                }
            }
            guard !Task.isCancelled, options.provider == .plan, options.audience == scope else { return }
            do { try await operation() }
            catch {
                if !Task.isCancelled && options.provider == .plan && profile == app.workspace.local.pairedID {
                    feedback = error.localizedDescription
                    feedbackIsWarning = true
                    models = []
                }
            }
        }
    }

    private func current(_ scope: UUID?, _ profile: String?) -> Bool {
        !Task.isCancelled && options.provider == .plan && options.audience == scope && app.workspace.local.pairedID == profile
    }

    private func fetchModels() async throws {
        let scope = options.audience
        let profile = app.workspace.local.pairedID
        #if DEBUG && targetEnvironment(simulator)
        if fixture {
            try? await Task.sleep(for: .seconds(6))
            guard current(scope, profile) else { return }
            models = [("sample-model", "Example")]
            feedback = "已读取 1 个可用模型"
            feedbackIsWarning = false
            return
        }
        #endif
        let rows = try await PlanSession.shared.models()
        guard current(scope, profile) else { return }
        models = rows
        if !options.model.isEmpty && !rows.contains(where: { $0.0 == options.model }) {
            feedback = "先前选择的模型当前不可用，请重新选择或切回自动。"
            feedbackIsWarning = true
            return
        }
        feedback = "已读取 \(rows.count) 个可用模型"
        feedbackIsWarning = false
    }

    private func login() {
        let scope = options.audience
        let profile = app.workspace.local.pairedID
        run(.login) {
            app.isolateStudio()
            try await PlanSession.shared.login()
            guard current(scope, profile) else { return }
            app.configureStudio { $0.audience = UUID() }
            models = []
            refreshStatus()
            do { try await fetchModels() }
            catch {
                if !Task.isCancelled && options.provider == .plan {
                    feedback = "登录成功，读取模型失败。" + error.localizedDescription
                    feedbackIsWarning = true
                }
            }
        }
    }

    private func logout(local: Bool) {
        let scope = options.audience
        let profile = app.workspace.local.pairedID
        run(.logout) {
            app.isolateStudio()
            try await PlanSession.shared.logout(localOnly: local)
            guard current(scope, profile) else { return }
            models = []
            manageOpen = false
            app.configureStudio { $0.model = ""; $0.context = false; $0.audience = UUID() }
        }
    }

    private var statusParts: (account: String?, state: String, tone: StatusTone) {
        let parts = status.components(separatedBy: " · ")
        let label = parts.count > 1 ? (parts.last ?? status) : (status.isEmpty ? "未登录" : status)
        let acct = parts.count > 1 ? parts.dropLast().joined(separator: " · ") : nil
        let tone: StatusTone
        if label == "已授权" { tone = .success }
        else if label == "需刷新" || label == "未授权套餐" || label == "请重新登录" { tone = .warn }
        else { tone = .neutral }
        return (acct, label, tone)
    }

    private var currentModelTitle: String {
        if options.model.isEmpty { return "自动 · 首个可用" }
        if let matched = models.first(where: { $0.0 == options.model }) { return matched.1 }
        return options.model + (models.isEmpty ? " · 待验证" : " · 不可用")
    }

    var body: some View {
        let info = statusParts
        let ready = status.hasSuffix(" · 已授权") || status.hasSuffix(" · 需刷新")
        OptionGroup(footer: PlanSession.shared.configured ? "账号邮箱已启用隐私敏感保护；令牌仅存于本机钥匙串。" : nil) {
            if !PlanSession.shared.configured {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("ChatGPT 暂不可用").cx(14.5, .semibold).foregroundStyle(Color.ink)
                            .cxID("studio.plan.unavailable")
                        Spacer(minLength: 4)
                        StatusPill(text: "不可用", tone: .neutral)
                    }
                    Text("此版本未配置登录方式，可切换至本机整理。").cx(13).foregroundStyle(Color.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    SettingsButton(title: "仅清除此机的 ChatGPT 登录凭据", role: .danger) {
                        confirmUnlink = true
                    }
                }
                .padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 8) {
                        Text("ChatGPT 套餐").cx(14.5, .semibold).foregroundStyle(Color.ink)
                        Spacer(minLength: 4)
                        StatusPill(text: info.state, tone: info.tone)
                            .accessibilityLabel(info.state)
                            .cxID("studio.authorization")
                    }

                    if let acct = info.account {
                        Text(acct)
                            .cx(13)
                            .foregroundStyle(Color.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .privacySensitive()
                            .cxID("studio.account")
                    } else {
                        Text("ChatGPT · " + info.state)
                            .cx(13)
                            .foregroundStyle(Color.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    AdaptiveButtonPair {
                        if ready {
                            SettingsButton(
                                title: activeJob == .refresh ? "刷新中…" : "刷新授权",
                                role: .primary,
                                icon: "repeat19",
                                loading: activeJob == .refresh
                            ) {
                                guard !fixture else { return }
                                run(.refresh) {
                                    _ = try await PlanSession.shared.token(force: true)
                                    refreshStatus()
                                    try await fetchModels()
                                }
                            }
                            .allowsHitTesting(!fixture)
                            .cxID("studio.refresh")
                        } else {
                            SettingsButton(
                                title: status.hasSuffix(" · 未授权套餐") ? "授权 ChatGPT 套餐" : "使用 ChatGPT 登录",
                                role: .primary,
                                loading: activeJob == .login
                            ) {
                                login()
                            }
                            .disabled(fixture)
                            .cxID("studio.login")
                        }
                    } second: {
                        SettingsButton(
                            title: activeJob == .probe ? "测试中…" : "连接测试",
                            role: .secondary,
                            loading: activeJob == .probe
                        ) {
                            run(.probe) { try await fetchModels() }
                        }
                        .disabled(!ready || job != nil)
                        .cxID("studio.probe")
                    }

                    if !ready && PlanSession.shared.usesLoopback {
                        Text("请在 5 分钟内完成本机回环登录。")
                            .cx(12.5).foregroundStyle(Color.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .cxID("studio.local.registration")
                    }

                    if job != nil {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).tint(.action)
                            Text("正在连接 ChatGPT 服务…").cx(12.5).foregroundStyle(Color.muted)
                        }
                        .cxID("studio.progress")
                    }

                    if !feedback.isEmpty {
                        HStack(alignment: .top, spacing: 7) {
                            Mark(feedbackIsWarning ? "info18" : "CircleCheck", 14, feedbackIsWarning ? .warn : .success)
                                .padding(.top, 1.5)
                            Text(feedback)
                                .cx(12.5)
                                .foregroundStyle(feedbackIsWarning ? Color.warn : Color.success)
                                .fixedSize(horizontal: false, vertical: true)
                                .flexStart()
                                .cxID("studio.feedback")
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(
                            feedbackIsWarning ? Color.surfaceWarn : Color.surfaceSuccess,
                            in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous)
                        )
                    }
                }
                .padding(.vertical, 12)

                SettingsDivider(inset: false)

                SettingRow("", .action, "套餐模型") {
                    InlineSelect(currentModelTitle) {
                        if !options.model.isEmpty && !models.contains(where: { $0.0 == options.model }) {
                            Button(options.model + (models.isEmpty ? " · 待验证" : " · 不可用")) {
                                if options.provider == .plan { app.configureStudio { $0.model = options.model } }
                            }
                        }
                        Button {
                            if options.provider == .plan { app.configureStudio { $0.model = "" } }
                        } label: {
                            if options.model.isEmpty { Label("自动 · 首个可用", systemImage: "checkmark") }
                            else { Text("自动 · 首个可用") }
                        }
                        ForEach(models.indices, id: \.self) { i in
                            let item = models[i]
                            Button {
                                if options.provider == .plan { app.configureStudio { $0.model = item.0 } }
                            } label: {
                                if options.model == item.0 { Label(item.1, systemImage: "checkmark") }
                                else { Text(item.1) }
                            }
                        }
                    }
                    .accessibilityLabel("套餐模型")
                    .accessibilityValue(currentModelTitle)
                    .cxID("studio.model")
                }

                if status.contains(" · ") {
                    SettingsDivider(inset: false)
                    Button {
                        withAnimation(motionReduced ? LayoMotion.reducedFade : LayoMotion.containerLayout) { manageOpen.toggle() }
                    } label: {
                        SettingRow("", .muted, "管理授权") {
                            HStack(spacing: 5) {
                                Text(manageOpen ? "收起" : "解绑或退出").cx(13).foregroundStyle(Color.muted)
                                Mark("ChevronDown", 12, .fog).rotationEffect(.degrees(manageOpen ? 180 : 0))
                            }
                        }
                    }
                    .accessibilityLabel("管理授权")

                    if manageOpen {
                        Group {
                            SettingsDivider(inset: false)
                            Button { confirmUnlink = true } label: {
                                SettingRow("", .muted, "仅解绑本机", "只清除此机凭据，保留远端授权。") {
                                    EmptyView()
                                }
                            }
                            SettingsDivider(inset: false)
                            Button { revoke = true } label: {
                                SettingRow("", .danger, "退出并撤销授权", "撤销远端授权，并清除此机凭据。", destructive: true) {
                                    EmptyView()
                                }
                            }
                        }
                        .disabled(fixture)
                        .cxID("studio.plan.help")
                    }
                }
            }
        }
        .disabled(job != nil)
        .onAppear {
            refreshStatus()
            if !fixture && (status.hasSuffix(" · 已授权") || status.hasSuffix(" · 需刷新")) {
                run(.probe) { try await fetchModels() }
            }
        }
        .onDisappear { job?.cancel(); job = nil; activeJob = nil }
        .confirmationDialog("仅解绑本机，不撤销远端授权？", isPresented: $confirmUnlink, titleVisibility: .visible) {
            Button("仅解绑本机", role: .destructive) { logout(local: true) }
        }
        .confirmationDialog("退出并撤销 ChatGPT 套餐授权？", isPresented: $revoke, titleVisibility: .visible) {
            Button("退出并撤销授权", role: .destructive) { logout(local: false) }
        }
    }
}

struct AssistantGeneralSettings: View {
    @Environment(\.accessibilityReduceMotion) private var motionReduced
    var showAppearance: Bool = false

    @Environment(AppStore.self) private var app
    @Environment(\.scenePhase) private var phase
    @AppStorage(AssistantAppearance.key) private var appearance: AssistantAppearance = .light
    @State private var permissions = ""
    @State private var savingSpeech = false
    @State private var savingReminder = false
    @State private var key = "账户别名"
    @State private var value = ""
    @State private var pendingDeleteKey: String?
    @State private var logsOpen = false
    @State private var clear = false

    private var options: StudioOptions { app.studioOptions }
    private var shareUnavailable: Bool { app.testClock != nil || (try? ShareInbox.shared()) == nil }
    private var preferenceKeys: [String] {
        ["账户别名", "标的别名", "项目别名", "项目", "标签", "提醒", "费用", "风格", "自定义指令"]
            + options.preferences.keys.filter { $0.hasPrefix("指令 · ") }.sorted()
    }

    private func setSpeech(_ enabled: Bool) {
        if !enabled { app.change { $0.useSpeech = false }; return }
        savingSpeech = true
        Task { @MainActor in
            defer { savingSpeech = false; permissions = VoiceInput.permissionStatus }
            if await VoiceInput.authorize() { app.change { $0.useSpeech = true } }
            else { app.message = "请在系统设置中允许麦克风与语音识别。" }
        }
    }

    private func setReminder(_ enabled: Bool) {
        savingReminder = true
        Task { @MainActor in
            defer { savingReminder = false }
            do {
                if enabled {
                    guard try await PhoneAlerts.shared.request() else { throw ChaoXiError.invalid("请先开启通知权限。") }
                }
                app.configureStudio { $0.proactive = enabled }
                await PhoneAlerts.shared.refresh(app.workspace)
            } catch { app.message = error.localizedDescription }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                OptionGroup("语音与提醒") {
                    SettingRow("Mic", .action, "本机语音输入", "本机识别普通话") {
                        if savingSpeech {
                            ProgressView().controlSize(.small).tint(.action).frame(minWidth: 44, minHeight: 44)
                        } else {
                            Toggle("本机语音输入", isOn: Binding(
                                get: { app.prefs.useSpeech && VoiceInput.granted }, set: setSpeech))
                                .labelsHidden().tint(.action)
                                .accessibilityLabel("本机语音输入").cxID("switch.本机语音输入")
                        }
                    }
                    SettingsDivider()
                    SettingRow("lock", .muted, "系统权限", permissions) {
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Text("去设置")
                                .cx(13, .semibold)
                                .foregroundStyle(Color.action)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 34)
                                .background(Color.surfaceTint, in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous))
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("打开系统权限设置")
                        .cxID("service.permissions")
                    }
                    .onChange(of: phase, initial: true) { _, state in
                        if state == .active { permissions = VoiceInput.permissionStatus }
                    }
                    SettingsDivider()
                    SettingRow("bell19", .action, "每日简报提醒", "每天 08:00 提醒，打开后本机查询") {
                        if savingReminder {
                            ProgressView().controlSize(.small).tint(.action).frame(minWidth: 44, minHeight: 44)
                        } else {
                            Toggle("每日简报提醒", isOn: Binding(
                                get: { options.proactive }, set: setReminder))
                                .labelsHidden().tint(.action)
                                .accessibilityLabel("每日简报提醒").cxID("switch.每日简报提醒")
                        }
                    }
                    if showAppearance {
                        SettingsDivider()
                        SettingRow("moon", .action, "外观模式") {
                            InlineSelect(appearance.rawValue) {
                                ForEach(AssistantAppearance.allCases, id: \.self) { mode in
                                    Button {
                                        appearance = mode
                                    } label: {
                                        if appearance == mode { Label(mode.rawValue, systemImage: "checkmark") }
                                        else { Text(mode.rawValue) }
                                    }
                                }
                            }
                            .accessibilityLabel("外观模式").accessibilityValue(appearance.rawValue)
                            .cxID("service.appearance")
                        }
                    }
                }
                .disabled(savingSpeech || savingReminder)

                Footnote("听写后可以编辑。连续语音在停顿后发送文字，交易和资金草稿需逐项确认，助手不能下单。")
                    .cxID("service.speech.help")
                if shareUnavailable {
                    Footnote("系统分享不可用。可在助手内粘贴文字、选择图片或导入文件。")
                        .cxID("service.share.help")
                }
            }

            OptionGroup(
                "显式偏好与别名",
                footer: "使用模型时会附带偏好，账户和标的别名仅本机解析。费用偏好不能代替真实成交凭证。"
            ) {
                let savedKeys = options.preferences.keys.sorted()
                ForEach(savedKeys, id: \.self) { name in
                    let val = options.preferences[name] ?? ""
                    HStack(alignment: .center, spacing: 10) {
                        Button {
                            key = name
                            value = val
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name).cx(14.5, .medium).foregroundStyle(Color.ink)
                                Text(val).cx(13).foregroundStyle(Color.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .flexStart()
                            .padding(.vertical, 8)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        Button {
                            pendingDeleteKey = name
                        } label: {
                            Text("删除")
                                .cx(13, .semibold)
                                .foregroundStyle(Color.danger)
                                .padding(.horizontal, 11)
                                .frame(minHeight: 36)
                                .background(Color.surfaceDanger, in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous))
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("删除偏好 " + name)
                    }
                    SettingsDivider(inset: false)
                }

                SettingRow("", .action, "偏好类型") {
                    InlineSelect(key) {
                        ForEach(preferenceKeys, id: \.self) { item in
                            Button {
                                key = item
                            } label: {
                                if key == item { Label(item, systemImage: "checkmark") }
                                else { Text(item) }
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    if key.hasSuffix("别名") {
                        Text("输入 别名=账户名、项目名或标的代码，多组用分号隔开。历史数据不会自动改名。")
                            .cx(12.5).foregroundStyle(Color.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    TextField("输入偏好，不填密钥或账户号码", text: $value, axis: .vertical)
                        .lineLimit(2...6)
                        .padding(.vertical, 8)
                        .fieldStyle()
                    SettingsButton(title: "保存偏好", role: .secondary) {
                        app.configureStudio { $0.preferences[key] = String(value.prefix(600)) }
                        value = ""
                    }
                    .disabled(value.nonempty == nil)
                }
                .padding(.top, 2)
                .padding(.bottom, 12)
            }

            VStack(alignment: .leading, spacing: 10) {
                let rows = app.workspace.local.assistantLog ?? []
                OptionGroup("使用记录与清理") {
                    Button {
                        withAnimation(motionReduced ? LayoMotion.reducedFade : LayoMotion.containerLayout) { logsOpen.toggle() }
                    } label: {
                        SettingRow("History", .muted, "最近 80 次操作") {
                            HStack(spacing: 5) {
                                Text("\(rows.count) 条").cx(13).monospacedDigit().foregroundStyle(Color.muted)
                                Mark("ChevronDown", 12, .fog).rotationEffect(.degrees(logsOpen ? 180 : 0))
                            }
                        }
                    }
                    if logsOpen {
                        SettingsDivider(inset: false)
                        VStack(alignment: .leading, spacing: 6) {
                            if rows.isEmpty {
                                Text("暂无操作记录").cx(13).foregroundStyle(Color.muted)
                            } else {
                                ForEach(rows.indices, id: \.self) { i in
                                    Text(rows[i]).cx(13).foregroundStyle(Color.muted).monospacedDigit()
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(.vertical, 10)
                    }
                }

                OptionGroup {
                    SettingLink("Trash2", .danger, "清除会话、草稿和使用记录", destructive: true) {
                        clear = true
                    }
                }
            }
        }
        .confirmationDialog(
            "删除偏好「\(pendingDeleteKey ?? "")」？",
            isPresented: Binding(get: { pendingDeleteKey != nil }, set: { if !$0 { pendingDeleteKey = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除偏好", role: .destructive) {
                if let name = pendingDeleteKey {
                    app.configureStudio { $0.preferences[name] = nil }
                }
                pendingDeleteKey = nil
            }
        } message: {
            if let name = pendingDeleteKey, let val = options.preferences[name] {
                Text(val)
            }
        }
        .confirmationDialog("清除后无法恢复，已保存的业务记录不受影响。", isPresented: $clear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { app.clearStudio() }
        }
    }
}

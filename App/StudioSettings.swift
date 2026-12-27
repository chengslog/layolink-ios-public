import SwiftUI

struct AssistantSettingsCard<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }
    var body: some View {
        OptionGroup(title) {
            VStack(alignment:.leading,spacing:12) { content }
                .frame(maxWidth:.infinity,alignment:.leading)
                .padding(.vertical,14)
        }
    }
}

// Only mounted for the selected subscription service. A catalog request
// cannot take ownership of the screen again after a switch or dismissal.
struct StudioSettings: View {
    @Environment(AppStore.self) private var app
    @State private var status = ""
    @State private var models: [(String,String)] = []
    @State private var job: Task<Void,Never>?
    @State private var confirmUnlink = false
    @State private var revoke = false
    @State private var feedback = ""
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
    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard job == nil, options.provider == .plan else { return }
        feedback = ""
        let scope = options.audience
        let profile = app.workspace.local.pairedID
        job = Task { @MainActor in
            defer {
                if !Task.isCancelled {
                    job = nil
                    if options.provider == .plan && profile == app.workspace.local.pairedID { refreshStatus() }
                }
            }
            guard !Task.isCancelled, options.provider == .plan, options.audience == scope else { return }
            do { try await operation() }
            catch {
                if !Task.isCancelled && options.provider == .plan && profile == app.workspace.local.pairedID {
                    feedback = error.localizedDescription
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
            try? await Task.sleep(for:.seconds(6))
            guard current(scope,profile) else { return }
            models = [("sample-model","Example")]
            feedback = "已读取 1 个可用模型"
            return
        }
        #endif
        let rows = try await PlanSession.shared.models()
        guard current(scope,profile) else { return }
        models = rows
        if !options.model.isEmpty && !rows.contains(where:{ $0.0 == options.model }) {
            feedback = "先前选择的模型当前不可用，请重新选择或切回自动。"
            return
        }
        feedback = "已读取 \(rows.count) 个可用模型"
    }
    private func login() {
        let scope = options.audience
        let profile = app.workspace.local.pairedID
        run {
            app.isolateStudio()
            try await PlanSession.shared.login()
            guard current(scope,profile) else { return }
            app.configureStudio { $0.audience = UUID() }
            models = []
            refreshStatus()
            do { try await fetchModels() }
            catch {
                if !Task.isCancelled && options.provider == .plan {
                    feedback = "登录成功，读取模型失败。" + error.localizedDescription
                }
            }
        }
    }
    private func logout(local: Bool) {
        let scope = options.audience
        let profile = app.workspace.local.pairedID
        run {
            app.isolateStudio()
            try await PlanSession.shared.logout(localOnly:local)
            guard current(scope,profile) else { return }
            models = []
            app.configureStudio { $0.model = ""; $0.context = false; $0.audience = UUID() }
        }
    }
    @ViewBuilder private var account: some View {
        let parts = status.components(separatedBy:" · ")
        if parts.count > 1 {
            Text(parts.dropLast().joined(separator:" · ")).cx(15,.medium)
                .fixedSize(horizontal:false,vertical:true).privacySensitive().cxID("studio.account")
            Text(parts.last ?? "").cx(14).foregroundStyle(Color.muted).cxID("studio.authorization")
        } else {
            Text("ChatGPT · " + status).cx(15,.medium).fixedSize(horizontal:false,vertical:true).cxID("studio.authorization")
        }
    }
    var body: some View {
        AssistantSettingsCard("ChatGPT 套餐") {
            if !PlanSession.shared.configured {
                Text("ChatGPT 暂不可用").cx(17,.semibold).cxID("studio.plan.unavailable")
                Text("此版本未配置登录方式，可切换至本机整理。").cx(13)
                Button("仅清除此机的 ChatGPT 登录凭据") { confirmUnlink = true }
            } else {
                account
                let ready = status.hasSuffix(" · 已授权") || status.hasSuffix(" · 需刷新")
                if ready {
                    Button {
                        guard !fixture else { return }
                        run {
                            _ = try await PlanSession.shared.token(force:true)
                            refreshStatus()
                            try await fetchModels()
                        }
                    } label: {
                        Label("刷新授权",systemImage:"arrow.clockwise").frame(maxWidth:.infinity,minHeight:32)
                    }.buttonStyle(.borderedProminent).tint(Color(red:0.10,green:0.28,blue:0.65))
                        .foregroundStyle(.white).allowsHitTesting(!fixture).cxID("studio.refresh")
                } else {
                    Button { login() } label: {
                        Text(status.hasSuffix(" · 未授权套餐") ? "授权 ChatGPT 套餐" : "使用 ChatGPT 登录")
                            .frame(maxWidth:.infinity,minHeight:32)
                    }.buttonStyle(.borderedProminent).cxID("studio.login").disabled(fixture)
                    if PlanSession.shared.usesLoopback {
                        Text("请在 5 分钟内完成本机回环登录。").cx(13).foregroundStyle(Color.muted).cxID("studio.local.registration")
                    }
                }
                Divider()
                Button { run { try await fetchModels() } } label: {
                    Label("连接测试",systemImage:"network").frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                }.foregroundStyle(Color.action).cxID("studio.probe").disabled(!ready)
                if job != nil { ProgressView().cxID("studio.progress") }
                if !feedback.isEmpty { Text(feedback).cx(13).cxID("studio.feedback") }
                Divider()
                Label("套餐模型",systemImage:"cpu").font(.body)
                Picker("套餐模型",selection:Binding(get:{ options.model },set:{ name in
                    if options.provider == .plan { app.configureStudio { $0.model = name } }
                })) {
                    if !options.model.isEmpty && !models.contains(where:{ $0.0 == options.model }) {
                        Text(options.model + (models.isEmpty ? " · 待验证" : " · 不可用")).tag(options.model)
                    }
                    Text("自动 · 首个可用").tag("")
                    ForEach(models.indices,id:\.self) { i in Text(models[i].1).tag(models[i].0) }
                }.labelsHidden().cxID("studio.model")
                if status.contains(" · ") {
                    DisclosureGroup("管理授权") {
                        VStack(alignment:.leading,spacing:6) {
                            signOut.foregroundStyle(Color.danger).frame(minHeight:44)
                            Text("撤销远端授权，并清除此机凭据。").font(.footnote).foregroundStyle(.secondary)
                            Divider()
                            unlink.frame(minHeight:44)
                            Text("只清除此机凭据，保留远端授权。").font(.footnote).foregroundStyle(.secondary)
                        }.disabled(fixture).cxID("studio.plan.help")
                    }.frame(minHeight:44)
                }
            }
        }.cx(15).disabled(job != nil)
            .onAppear {
                refreshStatus()
                if !fixture && (status.hasSuffix(" · 已授权") || status.hasSuffix(" · 需刷新")) {
                    run { try await fetchModels() }
                }
            }
            .onDisappear { job?.cancel(); job = nil }
            .confirmationDialog("仅解绑本机，不撤销远端授权？",isPresented:$confirmUnlink,titleVisibility:.visible) {
                Button("仅解绑本机",role:.destructive) { logout(local:true) }
            }
            .confirmationDialog("退出并撤销 ChatGPT 套餐授权？",isPresented:$revoke,titleVisibility:.visible) {
                Button("退出并撤销授权",role:.destructive) { logout(local:false) }
            }
    }
    private var signOut: some View { Button("退出并撤销授权") { revoke = true } }
    private var unlink: some View { Button("仅解绑本机") { confirmUnlink = true } }
}

struct AssistantGeneralSettings: View {
    @Environment(AppStore.self) private var app
    @Environment(\.scenePhase) private var phase
    @AppStorage(AssistantAppearance.key) private var appearance: AssistantAppearance = .light
    @State private var permissions = ""
    @State private var saving = false
    @State private var key = "账户别名"
    @State private var value = ""
    @State private var clear = false
    private var options: StudioOptions { app.studioOptions }
    private func setSpeech(_ enabled: Bool) {
        if !enabled { app.change { $0.useSpeech = false }; return }
        saving = true
        Task { @MainActor in
            defer { saving = false; permissions = VoiceInput.permissionStatus }
            if await VoiceInput.authorize() { app.change { $0.useSpeech = true } }
            else { app.message = "请在系统设置中允许麦克风与语音识别。" }
        }
    }
    private func setReminder(_ enabled: Bool) {
        saving = true
        Task { @MainActor in
            defer { saving = false }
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
        AssistantSettingsCard("权限与提醒") {
            Text("听写后可以编辑。连续语音在停顿后发送文字，草稿需确认。")
                .cx(14).fixedSize(horizontal:false,vertical:true).cxID("service.speech.help")
            PrefToggle("Mic",.action,"本机语音输入","本机识别普通话",Binding(
                get:{ app.prefs.useSpeech && VoiceInput.granted },set:setSpeech))
            Text(permissions).cx(13).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                .onChange(of:phase,initial:true) { _, state in
                    if state == .active { permissions = VoiceInput.permissionStatus }
                }
            Button("打开系统权限设置") {
                if let url = URL(string:UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }.cxID("service.permissions")
            Divider()
            PrefToggle("ai",.optionSlate,"每日简报提醒","每天 08:00 提醒，打开后本机查询",Binding(
                get:{ options.proactive },set:setReminder))
        }.disabled(saving)
        AssistantSettingsCard("显示与导入") {
            Picker("助手外观",selection:$appearance) {
                ForEach(AssistantAppearance.allCases,id:\.self) { mode in Text(mode.rawValue).tag(mode) }
            }.pickerStyle(.segmented).cxID("service.appearance")
            if app.testClock != nil || (try? ShareInbox.shared()) == nil {
                Text("系统分享不可用。可在助手内粘贴文字、选择图片或导入文件。").cx(13)
                    .fixedSize(horizontal:false,vertical:true).cxID("service.share.help")
            }
        }
        Footnote("本机查询不联网。发送前可核对附件文字。交易和资金需逐项确认，助手不能下单。")
        AssistantSettingsCard("显式偏好") {
            VStack(alignment:.leading,spacing:10) {
                ForEach(options.preferences.keys.sorted(),id:\.self) { name in
                    HStack {
                        Button(name + " · " + (options.preferences[name] ?? "")) {
                            key = name; value = options.preferences[name] ?? ""
                        }
                        Spacer()
                        Button("删除",role:.destructive) { app.configureStudio { $0.preferences[name] = nil } }
                    }
                }
                Picker("偏好",selection:$key) {
                    ForEach((["账户别名","标的别名","项目别名","项目","标签","提醒","费用","风格","自定义指令"] + options.preferences.keys.filter { $0.hasPrefix("指令 · ") }.sorted()),id:\.self) { Text($0).tag($0) }
                }
                if key.hasSuffix("别名") {
                    Text("输入 别名=账户名、项目名或标的代码，多组用分号隔开。历史数据不会自动改名。").cx(13)
                }
                TextField("输入偏好，不填密钥或账户号码",text:$value,axis:.vertical)
                Button("保存偏好") {
                    app.configureStudio { $0.preferences[key] = String(value.prefix(600)) }
                    value = ""
                }.disabled(value.nonempty == nil)
            }
        }
        Footnote("使用模型时会附带偏好，账户和标的别名仅本机解析。费用偏好不能代替真实成交凭证。")
        AssistantSettingsCard("使用记录") {
            DisclosureGroup("最近 80 次操作") {
                let rows = app.workspace.local.assistantLog ?? []
                ForEach(rows.indices,id:\.self) { i in Text(rows[i]).cx(13) }
            }
            Button("清除会话、草稿和使用记录",role:.destructive) { clear = true }
        }.confirmationDialog("清除后无法恢复，已保存的业务记录不受影响。",isPresented:$clear,titleVisibility:.visible) {
            Button("清除",role:.destructive) { app.clearStudio() }
        }
    }
}

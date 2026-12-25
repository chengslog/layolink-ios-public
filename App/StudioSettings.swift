import SwiftUI

struct StudioSettings: View {
    @Environment(AppStore.self) private var app
    @State private var status = ""
    @State private var busy = false
    @State private var models: [(String,String)] = []
    @State private var key = "账户别名"
    @State private var value = ""
    @State private var clear = false
    @State private var confirmUnlink = false
    private var options: StudioOptions { app.studioOptions }
    private func binding<T>(_ path: WritableKeyPath<StudioOptions,T>) -> Binding<T> {
        Binding(get:{ options[keyPath:path] },set:{ value in app.configureStudio { $0[keyPath:path] = value } })
    }
    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task { @MainActor in
            defer { busy = false; status = PlanSession.shared.configured ? PlanSession.shared.status : "" }
            do { try await operation() } catch { app.message = error.localizedDescription }
        }
    }
    var body: some View {
        OptionGroup("叠应助手") {
            SettingRow("Sparkles",.optionViolet,"使用方式","只使用所选服务，不自动切换") {
                Picker("服务",selection:binding(\.provider)) {
                    ForEach(StudioOptions.Provider.allCases,id:\.self) { item in
                        if item != .plan || PlanSession.shared.configured {
                            Text(item.rawValue).tag(item)
                        } else if options.provider == .plan {
                            Text("ChatGPT（不可用）").tag(item).disabled(true)
                        }
                    }
                }.labelsHidden()
            }
            if !PlanSession.shared.configured {
                VStack(alignment:.leading,spacing:8) {
                    Text("ChatGPT 暂不可用").cx(14,.semibold).cxID("studio.plan.unavailable")
                    Text("需要 iOS 17.4 及已配置客户端与关联域名的版本。可使用本机整理；不会自动切换到其他服务。").cx(13)
                    if options.provider == .plan {
                        Button("改用本机整理") { app.configureStudio { $0.provider = .local } }
                    }
                    Button("仅清除此机的 ChatGPT 登录凭据") { confirmUnlink = true }.disabled(busy)
                        .confirmationDialog("仅解绑本机，不撤销远端授权？",isPresented:$confirmUnlink,titleVisibility:.visible) {
                            Button("仅解绑本机",role:.destructive) { logout(true) }
                        }
                }.padding(.vertical,12)
            } else {
                VStack(alignment:.leading,spacing:12) {
                    Text("ChatGPT · " + status).cx(14,.semibold)
                    if PlanSession.shared.usesLoopback {
                        Text("开源项目 · 仅本机回环，5 分钟内完成。取消不会自动切换服务。仅解绑会移除本机账号映射，不撤销远端授权。")
                            .cx(13).cxID("studio.local.registration")
                    }
                    Button(PlanSession.shared.needsConsent ? "授权 ChatGPT 套餐" : "使用 ChatGPT 登录") {
                        run {
                            app.isolateStudio()
                            try await PlanSession.shared.login()
                            app.configureStudio { $0.provider = .plan; $0.model = ""; $0.audience = UUID() }
                            models = try await PlanSession.shared.models()
                        }
                    }.cxID("studio.login")
                    HStack {
                        Button("刷新授权") { run { _ = try await PlanSession.shared.token(force:true) } }
                        Spacer()
                        Button("连接测试") {
                            run {
                                models = try await PlanSession.shared.models()
                                app.notice("已读取 \(models.count) 个可用模型")
                            }
                        }
                    }
                    Picker("套餐模型",selection:binding(\.model)) {
                        Text("自动 · 首个可用").tag("")
                        ForEach(models.indices,id:\.self) { i in Text(models[i].1).tag(models[i].0) }
                    }
                    HStack {
                        Button("退出并撤销授权") { logout(false) }
                        Spacer()
                        Button("仅解绑本机") { logout(true) }
                    }
                    if busy { ProgressView() }
                }.padding(.vertical,12).disabled(busy).onAppear { status = PlanSession.shared.status }
            }
            if (try? ShareInbox.shared()) == nil {
                Text("系统分享不可用。可在助手内粘贴文字、选择照片或导入文件。").cx(13)
            }
        }
        Footnote("套餐授权和额度由 ChatGPT 决定。连接测试仅读取模型列表。仅解绑本机不会撤销远端授权。Apple 智能需受支持的设备、系统与语言。")
        OptionGroup("权限与操作") {
            PrefToggle("ai",.optionViolet,"松手直接分析","默认先编辑转写，再发送",binding(\.immediate))
            PrefToggle("History",.optionSlate,"多轮上下文","仅追改时附当前服务生成的原卡，不外发历史和本机报告",binding(\.context))
            PrefToggle("ai",.optionSlate,"每日简报提醒","每天 08:00 提醒，打开后本机查询",Binding(
                get:{ options.proactive },set:{ enabled in
                    run {
                        if enabled {
                            guard try await PhoneAlerts.shared.request() else { throw ChaoXiError.invalid("请先开启通知权限。") }
                        }
                        app.configureStudio { $0.proactive = enabled }
                        await PhoneAlerts.shared.refresh(app.workspace)
                    }
                }))
            Button("麦克风、听写和通知权限") {
                if let url = URL(string:UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }.padding(.vertical,10)
        }
        Footnote("已识别的业务查询在本机执行，其他问题可能发给所选模型及检索服务。变更先生成草稿，交易、资金和已有待办必须逐项核对。助手不能下单。附件仅发送识别文字，原始成交图片仅存本机。业务档案可参与设备备份。会话、助手草稿和凭证原图保留在本机，换机前请在同步与数据中加密导出凭证。")
        OptionGroup("显式偏好") {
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
                    ForEach(["账户别名","标的别名","项目","标签","提醒","费用","风格","自定义指令"],id:\.self) { Text($0).tag($0) }
                }
                if key.hasSuffix("别名") {
                    Text("用 别名=账户名 或 别名=标的代码，多组用分号隔开。历史数据不会自动改名。").cx(12)
                }
                TextField("输入偏好，不填密钥或账户号码",text:$value,axis:.vertical)
                Button("保存偏好") {
                    app.configureStudio { $0.preferences[key] = String(value.prefix(600)) }
                    value = ""
                }.disabled(value.nonempty == nil)
            }.padding(.vertical,12)
        }
        Footnote("使用模型时会附带偏好，账户和标的别名仅本机解析。费用偏好不能代替真实成交凭证。")
        OptionGroup("使用记录") {
            DisclosureGroup("最近 80 次操作") {
                let rows = app.workspace.local.assistantLog ?? []
                ForEach(rows.indices,id:\.self) { i in Text(rows[i]).cx(12) }
            }.padding(.vertical,10)
            Button("清除会话、草稿和使用记录",role:.destructive) { clear = true }.padding(.vertical,10)
        }.confirmationDialog("清除后无法恢复，已保存的业务记录不受影响。",isPresented:$clear,titleVisibility:.visible) {
            Button("清除",role:.destructive) { app.clearStudio() }
        }
    }
    private func logout(_ local: Bool) {
        run {
            app.isolateStudio()
            try await PlanSession.shared.logout(localOnly:local)
            models = []
            app.configureStudio { $0.model = ""; $0.context = false; $0.audience = UUID() }
        }
    }
}

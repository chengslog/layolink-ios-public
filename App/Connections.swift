import SwiftUI
import UniformTypeIdentifiers

extension AppStore {
    // Keep a token associated with precisely one configured service. On a URL or
    // account change the former credential is never forwarded to a different host.
    func configure(_ items: [(Secret, String)], changes: (inout Preferences) -> Void) throws {
        var previous: [(Secret, String)] = []
        do {
            for (name, value) in items {
                let old = try name.read()
                if old == value { continue }
                try name.save(value)
                previous.append((name, old))
            }
            guard
                update({ w in
                    changes(&w.local.optionsValue)
                    return true
                }) == true
            else {
                throw ChaoXiError.invalid("配置未能保存。")
            }
        } catch {
            for (name, old) in previous.reversed() { try name.save(old) }
            throw error
        }
    }
    var latestRatesNote: String? {
        guard let time = prefs.lastPrices else { return nil }
        return "最近更新 " + DayBoundary.display(DayBoundary.timestamp(time), clock: true)
    }
    func requestPrices(silent: Bool = false) async {
        guard prefs.hasPriceService, !quoteBusy, !inTransfer else { return }
        let usePublic = prefs.publicPrices == true
        let url = prefs.quotesEndpoint
        let profile = workspace.local.pairedID
        let source = workspace.sample.source
        quoteBusy = true
        defer { quoteBusy = false }
        do {
            let feed: PriceFeed
            let warning: String?
            if usePublic {
                (feed, warning) = try await PublicMarket.load(workspace, day: day.iso)
            } else {
                feed = try await PriceFeed.load(from: url, token: Secret.priceKey.read())
                warning = nil
            }
            guard !Task.isCancelled, profile == workspace.local.pairedID, source == workspace.sample.source,
                url == prefs.quotesEndpoint, usePublic == (prefs.publicPrices == true), !inTransfer
            else { return }
            if update({ w in
                try feed.apply(to: &w, now: now)
                return true
            }) == true {
                if !silent { notice(warning ?? "行情已更新") }
                serviceIssue = warning
            }
        } catch {
            serviceIssue = "行情更新失败，已保留旧数据。"
            if !silent { message = error.localizedDescription }
        }
    }
}
struct PasswordEntry: View {
    let label: String
    @Binding var text: String
    let placeholder: String
    init(_ title: String, _ binding: Binding<String>, _ placeholder: String = "留空沿用本机授权") {
        label = title
        _text = binding
        self.placeholder = placeholder
    }
    var body: some View {
        VStack(spacing: 6) {
            FieldCaption(label)
            SecureField(placeholder, text: $text).textInputAutocapitalization(.never).autocorrectionDisabled()
                .privacySensitive().fieldStyle().accessibilityLabel(label)
        }
    }
}
struct ServiceView: View {
    var onBack: (() -> Void)? = nil
    @Environment(AppStore.self) var app
    @State private var endpoint = ""
    @State private var model = ""
    @State private var token = ""
    @State private var search = ""
    @State private var browsing = false
    @State private var loaded = false
    @State private var remove = false
    @State private var testingModels = false
    var unchanged: Bool { app.prefs.endpoint == endpoint.trimmed && !app.prefs.endpoint.isEmpty }
    var body: some View {
        SettingsShell("助手服务",onBack:onBack) {
            StudioSettings()
            OptionGroup("备用接口状态") {
                SettingRow(
                    "Sparkles", .optionViolet, "兼容接口",
                    app.prefs.endpoint.isEmpty ? "可选，需自行配置" : app.prefs.chatModel
                ) {
                    StatusTag(
                        text: app.prefs.endpoint.isEmpty ? "未配置" : "已配置",
                        tint: app.prefs.endpoint.isEmpty ? .muted : .action,
                        background: app.prefs.endpoint.isEmpty ? .surfaceControl : .surfaceTint)
                }
            }
            OptionGroup("兼容 Chat Completions 的服务") {
                VStack(spacing: 13) {
                    Button("填入 DeepSeek 接口") { endpoint = "https://api.deepseek.com/v1"; token = "" }
                    EntryText("HTTPS 服务地址", $endpoint, "https://…/v1", key: "service.address")
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    EntryText("模型名称", $model, "填写服务中的模型名", key: "service.model").textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    PasswordEntry("访问密钥", $token, unchanged ? "留空沿用本机授权" : "按服务要求填写")
                    Rectangle().fill(Color.hair).frame(height: 0.5)
                    PrefToggle("Search", .optionSlate, "联网检索", "将本次输入发送给指定的检索服务", $browsing)
                    if browsing {
                        EntryText("检索接口", $search, "https://…", key: "service.search").textInputAutocapitalization(
                            .never
                        ).autocorrectionDisabled().keyboardType(.URL)
                    }
                }.padding(.vertical, 14)
            }
            Footnote("保存后使用备用接口，可能产生独立费用。OpenAI API 仅通过自行管理的安全服务接入，不在手机保存 OpenAI API 密钥。地址变更请重新填写授权。")
            if unchanged {
                PanelButton("测试已保存的接口 · 仅读取模型目录",primary:false) {
                    let saved = app.prefs
                    testingModels = true
                    Task { @MainActor in
                        defer { testingModels = false }
                        do {
                            guard app.prefs.endpoint == saved.endpoint else { return }
                            let request = try StudioProvider.modelProbe(endpoint:saved.endpoint,key:Secret.modelKey.read())
                            let result = try await HTTPSClient.shared.perform(request)
                            let names = try StudioProvider.modelNames(result)
                            guard app.prefs.endpoint == saved.endpoint else { return }
                            app.notice(names.contains(saved.chatModel) ? "已找到保存的模型" : "目录未列出已保存的模型")
                        } catch { app.message = error.localizedDescription }
                    }
                }.disabled(testingModels)
            }
            PanelButton("保存并使用兼容接口") { save() }.cxID("service.save")
            if !app.prefs.endpoint.isEmpty {
                PanelButton("移除兼容接口并改用本机整理", primary: false) { remove = true }
            }
        }
        .onAppear {
            if loaded { return }
            loaded = true
            endpoint = app.prefs.endpoint
            model = app.prefs.chatModel
            search = app.prefs.searchEndpoint
            browsing = app.prefs.useSearch
        }
        .alert("移除这台设备的助手服务与密钥？", isPresented: $remove) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) { save(clear: true) }
        }
    }
    func save(clear: Bool = false) {
        do {
            if !clear {
                _ = try StudioProvider.compatibleURL(endpoint)
                _ = try model.required("模型名称")
                if browsing { _ = try HTTPSClient.address(search) }
            }
            let auth = clear || !unchanged || !token.isEmpty ? [(Secret.modelKey, clear ? "" : token.trimmed)] : []
            app.isolateStudio()
            try app.configure(auth) {
                var studio = $0.studio ?? StudioOptions()
                studio.provider = clear ? .local : .compatible
                studio.context = false
                studio.audience = UUID()
                $0.studio = studio
                $0.endpoint = clear ? "" : endpoint.trimmed
                $0.chatModel = clear ? "" : model.trimmed
                $0.useSearch = !clear && browsing
                $0.searchEndpoint = !clear && browsing ? search.trimmed : ""
            }
            token = ""
            if let onBack { onBack() } else { app.back() }
            app.notice(clear ? "已切换到本机整理" : "助手服务已保存")
        } catch { app.message = error.localizedDescription }
    }
}
struct QuoteEditor: View {
    @Environment(AppStore.self) var app
    @State private var endpoint = ""
    @State private var token = ""
    @State private var automatic = false
    @State private var minutes = 15
    @State private var usePublic = false
    @State private var importing = false
    @State private var pending: PriceFeed?
    @State private var clear = false
    @State private var ready = false
    var unchanged: Bool {
        usePublic
            ? app.prefs.publicPrices == true
            : app.prefs.quotesEndpoint == endpoint.trimmed && !app.prefs.quotesEndpoint.isEmpty
    }
    private var saveTitle: String {
        if pending != nil { return "确认导入" }
        return !app.prefs.hasPriceService && usePublic ? "启用并刷新" : "保存"
    }
    var body: some View {
        Floating("行情与显示", icon: "chart", sub: app.latestRatesNote ?? "行情独立更新，业务同步不含行情。", width: 364, dismiss: close)
        {
            VStack(alignment: .leading, spacing: 12) {
                if let pending {
                    Text("核对本次导入").cx(17, .semibold)
                    Text(pending.asOf).cx(13).monospacedDigit().foregroundStyle(Color.muted)
                    HStack(spacing: 8) {
                        StatNumber("行情", "\(pending.market.count) 项", align: .center)
                            .padding(.vertical, 10).background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
                        StatNumber("汇率", "\(pending.rates?.count ?? 0) 项", align: .center)
                            .padding(.vertical, 10).background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
                        StatNumber("估值序列", "\(pending.valuations?.count ?? 0) 组", align: .center)
                            .padding(.vertical, 10).background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
                    }
                    Footnote("核对标的、币种与日期后才会更新本机。")
                } else {
                    if !app.isPreview {
                        SwitchBar(
                            titles: ["公开行情", "自定服务"],
                            index: Binding(get: { usePublic ? 0 : 1 }, set: { usePublic = $0 == 0 }),
                            compact: true, key: "quotes.source")
                    }
                    if usePublic {
                        Footnote("向腾讯行情发送持有中和本年交易标的的市场代码，查询现价及未复权日线。向 Frankfurter 请求港元和美元参考汇率，并向沪深交易所查询港股通结算汇率。持仓数量、成交和收益计算留在本机，行情可能延迟。")
                    } else {
                        EntryText("行情 JSON 地址", $endpoint, "https://…", key: "quotes.url")
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        PasswordEntry("访问密钥", $token, unchanged ? "留空沿用本机授权" : "可选")
                    }
                    VStack(spacing: 4) {
                        Toggle("使用时自动更新", isOn: $automatic).cx(14).tint(.sky).frame(minHeight: 42)
                        if automatic {
                            HStack {
                                Text("最短间隔").cx(14)
                                Spacer()
                                InlineSelect("\(minutes) 分钟") {
                                    ForEach([5, 15, 30, 60, 240], id: \.self) { n in Button("\(n) 分钟") { minutes = n } }
                                }
                            }.frame(minHeight: 42).thinLine(true)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
                            .stroke(Color.hair, lineWidth: 0.7)
                    }
                    if let note = app.serviceIssue { Footnote(note) }
                    if unchanged {
                        PanelButton(app.quoteBusy ? "正在更新" : "立即刷新", primary: false) {
                            Task { await app.requestPrices() }
                        }
                        .disabled(app.quoteBusy || !token.isEmpty)
                    }
                    PanelButton("从文件导入行情", primary: false) { importing = true }
                    if app.prefs.hasPriceService {
                        Button("移除行情服务") { clear = true }.cx(14, .medium).foregroundStyle(Color.danger).hitArea()
                    }
                }
            }.padding(.horizontal, 4)
        } footer: {
            HStack {
                PanelButton(pending == nil ? "取消" : "返回", primary: false) {
                    if pending == nil { close() } else { pending = nil }
                }
                PanelButton(saveTitle) {
                    if let pending {
                        if app.perform("已导入行情", { w in try pending.apply(to: &w, now: app.now) }) {
                            self.pending = nil
                            close()
                        }
                    } else {
                        save()
                    }
                }.disabled(
                    (pending == nil && !usePublic && endpoint.trimmed.isEmpty) || app.quoteBusy || app.inTransfer)
            }
        }
        .onChange(of: app.closeRequest) { _, _ in close() }
        .onAppear {
            if ready { return }
            ready = true
            usePublic = !app.isPreview && (!app.prefs.hasPriceService || app.prefs.publicPrices == true)
            endpoint = app.prefs.quotesEndpoint
            automatic = app.prefs.updatePrices
            minutes = app.prefs.refreshInterval ?? 15
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let data = try LocalDocument.read(try result.get(), limit: 16 * 1024 * 1024)
                let quote = try JSONDecoder().decode(PriceFeed.self, from: data)
                var copy = app.workspace
                try quote.apply(to: &copy, now: app.now)
                pending = quote
            } catch { app.message = error.localizedDescription }
        }
        .alert("移除服务与密钥？", isPresented: $clear) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) { save(clear: true) }
        }
    }
    func close() {
        token = ""
        app.editor = nil
    }
    func save(clear: Bool = false) {
        do {
            let firstPublic = usePublic && !app.prefs.hasPriceService
            if !clear && !usePublic { _ = try HTTPSClient.address(endpoint) }
            let items =
                clear || usePublic || !unchanged || !token.isEmpty
                ? [(Secret.priceKey, clear || usePublic ? "" : token.trimmed)] : []
            try app.configure(items) {
                $0.publicPrices = !clear && usePublic
                $0.quotesEndpoint = clear || usePublic ? "" : endpoint.trimmed
                $0.updatePrices = !clear && automatic
                $0.refreshInterval = minutes
            }
            app.serviceIssue = nil
            close()
            app.notice(clear ? "已移除行情服务" : "行情设置已保存")
            if !clear && (automatic || firstPublic) { Task { await app.requestPrices(silent: true) } }
        } catch { app.message = error.localizedDescription }
    }
}

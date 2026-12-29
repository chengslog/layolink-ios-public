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
            let changes = MarketChanges(feed, in: workspace)
            if !changes.removals.isEmpty {
                var copy = workspace
                try feed.apply(to: &copy, now: now)
                priceReview = feed
                serviceIssue = "更新包含移除项，已保留旧数据。请在「行情与显示」核对。"
                if !silent && editor == nil && taskDraft == nil { editor = .quoteSource }
                return
            }
            if update({ w in
                try feed.apply(to: &w, now: now)
                return true
            }) == true {
                if !silent { notice(warning ?? "行情已更新") }
                priceReview = nil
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
            SecureField(inputHint: placeholder, text: $text).textInputAutocapitalization(.never).autocorrectionDisabled()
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
    @State private var probe: Task<Void, Never>?
    @State private var probeFeedback = ""
    @State private var probeWarning = false

    var unchanged: Bool { app.prefs.endpoint == endpoint.trimmed && !app.prefs.endpoint.isEmpty }
    @State private var preview: StudioOptions.Provider?
    @State private var confirmSwitch = false
    private var active: StudioOptions.Provider { app.studioOptions.provider }
    private var provider: StudioOptions.Provider { preview ?? active }
    private var configured: Bool {
        switch provider {
        case .local: return true
        case .plan: return PlanSession.shared.configured
        case .compatible: return app.prefs.endpoint.nonempty != nil && app.prefs.chatModel.nonempty != nil
        }
    }

    private var providerBinding: Binding<StudioOptions.Provider> {
        Binding(
            get: { provider },
            set: { service in
                guard provider != service else { return }
                cancelProbe()
                probeFeedback = ""
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                token = ""
                preview = service
            }
        )
    }

    var body: some View {
        SettingsShell("助手服务", onBack: onBack) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Text("当前生效 · " + active.rawValue).cx(13, .semibold)
                        .foregroundStyle(Color.ink).cxID("service.active")
                    Spacer(minLength: 0)
                    if provider != active { StatusPill(text: "正在查看", tone: .neutral) }
                }.padding(.horizontal, 8).accessibilityAddTraits(.isHeader)
                SettingsSegment(
                    options: StudioOptions.Provider.allCases.map { ($0, $0.rawValue) },
                    selection: providerBinding
                )
                .accessibilityElement(children: .contain)
                .cxID("service.provider")
                if provider != active {
                    HStack {
                        Text(provider.rawValue + (configured ? " · 已配置" : " · 未配置"))
                            .cx(12, .medium).foregroundStyle(Color.muted)
                            .fixedSize(horizontal:false,vertical:true)
                        Spacer(minLength: 2)
                        if provider != .compatible {
                            Button("切换到" + provider.rawValue) { confirmSwitch = true }
                                .cx(13, .medium).foregroundStyle(Color.action).frame(minHeight: 44)
                                .cxID("service.activate")
                        }
                    }.padding(.horizontal, 8)
                }

                Group {
                    switch provider {
                    case .local:
                        OptionGroup(footer: "不联网。图片、文件和链接的内容分析需要选择联网服务。") {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Text("本机整理").cx(14.5, .semibold).foregroundStyle(Color.ink)
                                    Spacer(minLength: 4)
                                    StatusPill(text: "已就绪", tone: .success)
                                }
                                Text("在设备上拆分待办、整理文字和查询简报。")
                                    .cx(13).foregroundStyle(Color.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .cxID("service.local")
                            }
                            .padding(.vertical, 12)
                        }
                    case .plan:
                        StudioSettings().disabled(active != .plan)
                    case .compatible:
                        compatible
                    }
                }
                .id(provider.rawValue)
            }

            if provider != .local && provider == active {
                OptionGroup(
                    "对话行为",
                    footer: "修改时可引用当前草稿，连续语音保留最近四轮，不发送本机报告。"
                ) {
                    PrefToggle(
                        "History", .action, "多轮上下文", "",
                        Binding(
                            get: { app.studioOptions.context },
                            set: { enabled in app.configureStudio { $0.context = enabled } }
                        )
                    )
                }
            }

            AssistantGeneralSettings(showAppearance: onBack != nil)
        }
        .onAppear {
            if loaded { return }
            loaded = true
            endpoint = app.prefs.endpoint
            model = app.prefs.chatModel
            search = app.prefs.searchEndpoint
            browsing = app.prefs.useSearch
        }
        .onDisappear { cancelProbe(); token = "" }
        .confirmationDialog("切换到" + provider.rawValue + "？", isPresented: $confirmSwitch, titleVisibility: .visible) {
            Button("确认切换") {
                if provider == .compatible {
                    save()
                } else {
                    let chosen = provider
                    app.configureStudio { $0.provider = chosen }
                    preview = nil
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("切换后会停止当前请求。本机保留的历史对话和草稿不会自动发送给新服务。")
        }
        .alert("移除这台设备的兼容接口与密钥？", isPresented: $remove) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) { if provider == .compatible { save(clear: true) } }
        }
    }

    @ViewBuilder private var compatible: some View {
        VStack(alignment: .leading, spacing: 10) {
            OptionGroup(footer: "地址变更需重填授权，费用由接口提供方收取。请勿在此保存 OpenAI API 密钥。") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("兼容 Chat Completions").cx(14.5, .semibold).foregroundStyle(Color.ink)
                            if !app.prefs.endpoint.isEmpty && !app.prefs.chatModel.isEmpty {
                                Text(app.prefs.chatModel).cx(13).foregroundStyle(Color.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 4)
                        StatusPill(
                            text: app.prefs.endpoint.isEmpty ? "未配置" : "已配置",
                            tone: app.prefs.endpoint.isEmpty ? .neutral : .success
                        )
                        .cxID("service.compatible")
                    }

                    Button {
                        endpoint = "https://api.deepseek.com/v1"
                        token = ""
                    } label: {
                        Text("填入 DeepSeek 预设")
                            .cx(13, .semibold)
                            .foregroundStyle(Color.action)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(Color.surfaceTint, in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous))
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                }
                .padding(.vertical, 10)

                SettingsDivider(inset: false)

                VStack(alignment: .leading, spacing: 12) {
                    EntryText("HTTPS 服务地址", $endpoint, "https://…/v1", key: "service.address")
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    EntryText("模型名称", $model, "填写服务中的模型名", key: "service.model")
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    PasswordEntry("访问密钥", $token, unchanged ? "留空沿用本机授权" : "按服务要求填写")
                        .onChange(of: endpoint) { _, _ in token = "" }
                }
                .padding(.vertical, 12)

                SettingsDivider(inset: false)

                PrefToggle("Search", .action, "联网检索", "将本次输入发送给指定的检索服务", $browsing)
                if browsing {
                    EntryText("检索接口", $search, "https://…", key: "service.search")
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .padding(.bottom, 12)
                }

                SettingsDivider(inset: false)

                VStack(alignment: .leading, spacing: 10) {
                    if unchanged {
                        AdaptiveButtonPair {
                            SettingsButton(title: "保存并使用兼容接口", role: .primary) {
                                if active == .compatible && unchanged && token.isEmpty { save() } else { confirmSwitch = true }
                            }
                                .cxID("service.save")
                        } second: {
                            SettingsButton(
                                title: probe == nil ? "测试已保存接口" : "读取目录…",
                                role: .secondary,
                                loading: probe != nil
                            ) {
                                testSavedService()
                            }
                            .cxID("service.probe")
                        }
                    } else {
                        SettingsButton(title: "保存并使用兼容接口", role: .primary) {
                                if active == .compatible && unchanged && token.isEmpty { save() } else { confirmSwitch = true }
                            }
                            .cxID("service.save")
                    }

                    if !probeFeedback.isEmpty {
                        HStack(alignment: .top, spacing: 7) {
                            Mark(probeWarning ? "info18" : "CircleCheck", 14, probeWarning ? .warn : .success)
                                .padding(.top, 1.5)
                            Text(probeFeedback)
                                .cx(12.5)
                                .foregroundStyle(probeWarning ? Color.warn : Color.success)
                                .fixedSize(horizontal: false, vertical: true)
                                .flexStart()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(
                            probeWarning ? Color.surfaceWarn : Color.surfaceSuccess,
                            in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous)
                        )
                    }
                }
                .padding(.vertical, 12)
            }

            if !app.prefs.endpoint.isEmpty {
                OptionGroup {
                    SettingLink("Trash2", .danger, "移除兼容接口并改用本机整理", destructive: true) {
                        remove = true
                    }
                }
            }
        }
    }

    private func cancelProbe() {
        probe?.cancel()
        probe = nil
    }

    private func testSavedService() {
        let saved = app.prefs
        let scope = app.studioOptions.audience
        let profile = app.workspace.local.pairedID
        probeFeedback = ""
        probeWarning = false
        probe = Task { @MainActor in
            @MainActor func current() -> Bool {
                !Task.isCancelled && provider == .compatible && scope == app.studioOptions.audience &&
                    profile == app.workspace.local.pairedID && app.prefs.endpoint == saved.endpoint &&
                    app.prefs.chatModel == saved.chatModel && unchanged
            }
            defer { if !Task.isCancelled { probe = nil } }
            do {
                guard current() else { return }
                let request = try StudioProvider.modelProbe(endpoint: saved.endpoint, key: Secret.modelKey.read())
                let result = try await HTTPSClient.shared.perform(request)
                let names = try StudioProvider.modelNames(result)
                guard current() else { return }
                let found = names.contains(saved.chatModel)
                let text = found ? "已找到保存的模型" : "目录未列出已保存的模型"
                probeFeedback = text
                probeWarning = !found
                app.notice(text)
            } catch {
                if current() {
                    probeFeedback = error.localizedDescription
                    probeWarning = true
                    app.message = error.localizedDescription
                }
            }
        }
    }

    func save(clear: Bool = false) {
        guard provider == .compatible else { return }
        cancelProbe()
        do {
            if !clear {
                _ = try StudioProvider.compatibleURL(endpoint)
                _ = try model.required("模型名称")
                if browsing { _ = try HTTPSClient.address(search) }
            }
            let auth = clear || !unchanged || !token.isEmpty ? [(Secret.modelKey, clear ? "" : token.trimmed)] : []
            let keepActive = clear && active != .compatible
            if !keepActive { app.isolateStudio() }
            try app.configure(auth) {
                var studio = $0.studio ?? StudioOptions()
                if !keepActive {
                    studio.provider = clear ? .local : .compatible
                    if clear || !unchanged || !token.isEmpty || active != .compatible { studio.context = false }
                    studio.audience = UUID()
                }
                $0.studio = studio
                $0.endpoint = clear ? "" : endpoint.trimmed
                $0.chatModel = clear ? "" : model.trimmed
                $0.useSearch = !clear && browsing
                $0.searchEndpoint = !clear && browsing ? search.trimmed : ""
            }
            token = ""
            if let onBack { onBack() } else { app.back() }
            app.notice(clear ? (keepActive ? "已移除兼容接口" : "已切换到本机整理") : "助手服务已保存")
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
    @State private var confirmRemoval: MarketChanges?
    @State private var cancelDraft = false
    @Environment(\.cxReduceTransparency) private var opaque
    private var dirty: Bool {
        let initialPublic = !app.isPreview && (!app.prefs.hasPriceService || app.prefs.publicPrices == true)
        return usePublic != initialPublic || endpoint != app.prefs.quotesEndpoint || !token.isEmpty
            || automatic != app.prefs.updatePrices || minutes != (app.prefs.refreshInterval ?? 15) || pending != nil
    }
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
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                Color.surfaceMask
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { close() }
                    .accessibilityHidden(true)

                VStack(spacing: 0) {
                    Capsule()
                        .fill(Color.muted.opacity(0.32))
                        .frame(width: 36, height: 4)
                        .padding(.top, 8)
                        .padding(.bottom, 4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 8).onEnded { value in
                            if value.translation.height > 38 && value.translation.height > abs(value.translation.width) { close() }
                        })
                        .accessibilityHidden(true)

                    ZStack {
                        Text("行情与显示")
                            .cx(16, .semibold)
                            .foregroundStyle(Color.ink)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.horizontal, 78)
                            .accessibilityAddTraits(.isHeader)

                        HStack {
                            Button {
                                if pending == nil { cancel() } else { backToSource() }
                            } label: {
                                Text(pending == nil ? "取消" : "返回")
                                    .cx(13.5, .medium)
                                    .foregroundStyle(Color.action)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 32)
                                    .background(opaque ? Color.surfaceCardSolid : Color.glassPillFill, in: Capsule())
                                    .overlay { Capsule().stroke(Color.hair, lineWidth: 0.5) }
                                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .cxID("panel.close")
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                    }
                    .frame(minHeight: 46)
                    .overlay(alignment: .bottom) { Rectangle().fill(Color.hair).frame(height: 0.5) }

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if let pending {
                                OptionGroup("核对本次导入", badge: pending.asOf, footer: "核对标的、币种与日期后才会更新本机。") {
                                    StatGrid {
                                        StatNumber("行情", "\(pending.market.count) 项", align: .center)
                                            .padding(.vertical, 10)
                                            .background(Color.surfaceInset, in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous))
                                        StatNumber("汇率", "\(pending.rates?.count ?? 0) 项", align: .center)
                                            .padding(.vertical, 10)
                                            .background(Color.surfaceInset, in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous))
                                        StatNumber("估值序列", "\(pending.valuations?.count ?? 0) 组", align: .center)
                                            .padding(.vertical, 10)
                                            .background(Color.surfaceInset, in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous))
                                    }
                                    .padding(.vertical, 12)
                                    MarketChangeList(changes: MarketChanges(pending, in: app.workspace))
                                }
                            } else {
                                if !app.isPreview {
                                    SettingsSegment(
                                        options: [(true, "公开行情"), (false, "自定服务")],
                                        selection: $usePublic,
                                        key: "quotes.source"
                                    )
                                }

                                if usePublic {
                                    Footnote("向腾讯行情发送持有中和本年交易标的的市场代码，查询现价及未复权日线。向 Frankfurter 请求港元和美元参考汇率，并向沪深交易所查询港股通结算汇率。持仓数量、成交和收益计算留在本机，行情可能延迟。")
                                } else {
                                    OptionGroup {
                                        VStack(alignment: .leading, spacing: 12) {
                                            EntryText("行情 JSON 地址", $endpoint, "https://…", key: "quotes.url")
                                                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                                            PasswordEntry("访问密钥", $token, unchanged ? "留空沿用本机授权" : "可选")
                                        }
                                        .padding(.vertical, 12)
                                    }
                                }

                                OptionGroup("刷新策略", badge: app.latestRatesNote ?? "独立更新") {
                                    SettingRow("", .action, "使用时自动更新") {
                                        Toggle("使用时自动更新", isOn: $automatic).labelsHidden().tint(.action)
                                    }
                                    if automatic {
                                        SettingsDivider(inset: false)
                                        SettingRow("", .action, "最短间隔") {
                                            InlineSelect("\(minutes) 分钟") {
                                                ForEach([5, 15, 30, 60, 240], id: \.self) { n in
                                                    Button("\(n) 分钟") { minutes = n }
                                                }
                                            }
                                        }
                                    }
                                    SettingsDivider(inset: false)
                                    Button { importing = true } label: {
                                        SettingRow("import18", .action, "从文件导入行情") {
                                            Mark("ChevronRight", CXIcon.chevron, .fog)
                                        }
                                    }
                                }

                                if let note = app.serviceIssue {
                                    HStack(alignment: .top, spacing: 7) {
                                        Mark("info18", 14, .warn).padding(.top, 1.5)
                                        Text(note).cx(12.5).foregroundStyle(Color.warn)
                                            .fixedSize(horizontal: false, vertical: true).flexStart()
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 8)
                                    .background(Color.surfaceWarn, in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous))
                                }

                                if app.prefs.hasPriceService {
                                    OptionGroup {
                                        SettingLink("Trash2", .danger, "移除行情服务", destructive: true) {
                                            clear = true
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                    }
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.interactively)

                    AdaptiveButtonPair {
                        if pending != nil {
                            SettingsButton(title: "返回", role: .secondary) { backToSource() }
                        } else if unchanged {
                            SettingsButton(
                                title: app.quoteBusy ? "刷新中…" : "立即刷新",
                                role: .secondary,
                                loading: app.quoteBusy
                            ) {
                                Task { await app.requestPrices() }
                            }
                            .disabled(app.quoteBusy || !token.isEmpty)
                        } else {
                            SettingsButton(title: "取消", role: .secondary) { cancel() }
                        }
                    } second: {
                        SettingsButton(title: saveTitle, role: .primary) {
                            if pending != nil {
                                commitFeed()
                            } else {
                                save()
                            }
                        }
                        .disabled((pending == nil && !usePublic && endpoint.trimmed.isEmpty) || app.quoteBusy || app.inTransfer)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, max(16, proxy.safeAreaInsets.bottom + 8))
                    .background(Color.surfaceCardTop)
                    .overlay(alignment: .top) { Rectangle().fill(Color.hair).frame(height: 0.5) }
                }
                .frame(maxWidth: min(460, proxy.size.width), maxHeight: proxy.size.height * 0.86)
                .background(
                    Color.canvasCenter,
                    in: UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous)
                )
                .shadow(color: Color.shadowCool.opacity(0.18), radius: 24, y: -4)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
        .onChange(of: app.closeRequest) { _, _ in close() }
        .onAppear {
            if ready { return }
            ready = true
            usePublic = !app.isPreview && (!app.prefs.hasPriceService || app.prefs.publicPrices == true)
            endpoint = app.prefs.quotesEndpoint
            automatic = app.prefs.updatePrices
            minutes = app.prefs.refreshInterval ?? 15
            if let draft = app.priceDraft {
                endpoint = draft.endpoint
                automatic = draft.automatic
                minutes = draft.minutes
                usePublic = draft.usePublic
                pending = draft.feed
            }
            if pending == nil { pending = app.priceReview }
        }
        .onChange(of: app.priceReview?.asOf) { _, _ in
            if pending == nil { pending = app.priceReview }
        }
        .alert("放弃行情设置？", isPresented: $cancelDraft) {
            Button("继续编辑", role: .cancel) {}
            Button("放弃修改", role: .destructive) { close(preserve: false) }
        }
        .alert("确认移除旧数据？", isPresented: Binding(get: { confirmRemoval != nil },
            set: { if !$0 { confirmRemoval = nil } }), presenting: confirmRemoval) { review in
            Button("返回核对", role: .cancel) {}
            Button("确认移除", role: .destructive) { commitFeed(approved: review) }
        } message: { review in
            Text("本次导入将移除 \(review.removals.count) 项。请确认已核对明细。")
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
        } message: {
            Text("移除后不再自动拉取行情，历史价格保留。")
        }
    }

    private func cancel() {
        if dirty { cancelDraft = true } else { close(preserve: false) }
    }

    private func backToSource() {
        pending = nil
        app.priceReview = nil
    }

    private func commitFeed(approved: MarketChanges? = nil) {
        guard let pending else { return }
        let changes = MarketChanges(pending, in: app.workspace)
        if !changes.removals.isEmpty && approved != changes { confirmRemoval = changes; return }
        if app.perform("已导入行情", { w in try pending.apply(to: &w, now: app.now) }) {
            app.serviceIssue = nil
            backToSource()
            close(preserve: true)
        }
    }

    func close(preserve: Bool = true) {
        if preserve && dirty && app.prefs.keepInput {
            app.priceDraft = .init(endpoint: endpoint, automatic: automatic, minutes: minutes, usePublic: usePublic, feed: pending)
            app.notice(token.isEmpty ? "已暂存本次修改" : "已暂存设置，密钥需重新填写")
        } else { app.priceDraft = nil }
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
            app.priceReview = nil
            close(preserve: false)
            app.notice(clear ? "已移除行情服务" : "行情设置已保存")
            if !clear && (automatic || firstPublic) { Task { await app.requestPrices(silent: true) } }
        } catch { app.message = error.localizedDescription }
    }
}

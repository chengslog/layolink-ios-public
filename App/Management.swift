import SwiftUI

struct PrivacyView: View {
    @Environment(AppStore.self) var app
    @State private var busy = false
    var body: some View {
        SettingsShell("验证方式") {
            OptionGroup("投资手记") {
                PrefToggle(
                    "lock", .optionBlue, "打开投资时验证", "使用面容 ID、触控 ID 或设备密码",
                    Binding(get: { app.prefs.useBiometrics }, set: request)
                )
                .disabled(busy).thinLine()
                let state = app.prefs.privateFigures ? "已开启" : "已关闭"
                Button {
                    app.returnToFigureSetting()
                } label: {
                    SettingRow("eyeOff22", .optionSlate, "隐藏金额", "前往设置中的「投资手记」") {
                        StatusTag(
                            text: state,
                            tint: app.prefs.privateFigures ? .action : .muted,
                            background: app.prefs.privateFigures ? .surfaceTint : .surfaceControl)
                        Mark("ChevronRight", CXIcon.chevron, .fog)
                    }
                }.accessibilityLabel("隐藏金额").accessibilityValue(state)
                    .accessibilityHint("返回设置并定位到隐藏金额开关").cxID("privacy.figures.status")
            }
            Footnote("切到后台会重新锁定。单独开启隐藏金额只遮住数字，开启验证也会保护与待办共用的助手会话。资金总览在真实资料下始终需要验证身份。")
            if app.accessGranted || app.figuresRevealed {
                Button {
                    app.lockFunds()
                    app.notice("已重新锁定")
                } label: {
                    HStack(spacing: 7) {
                        Mark("lock", 16, .action)
                        Text("立即锁定").cx(15, .semibold).foregroundStyle(Color.action)
                    }
                    .frame(maxWidth: .infinity, minHeight: 45)
                    .background(Color.surfaceTint, in: Capsule())
                }
            }
            OptionGroup("本机资料") {
                SettingRow("house", .optionSlate, "当前资料", app.isPreview ? "内置示例和本机改动" : "个人资料，仅使用已配置的服务") {
                    EmptyView()
                }
                .thinLine()
                SettingRow("keys13", .optionBlue, "授权信息", "密码与密钥单独保存在本机钥匙串中") { EmptyView() }
            }
            Footnote("设备密码和面容信息由 iOS 验证。叠应不接收你的设备密码。")
        }
    }
    func request(_ active: Bool) {
        guard !busy, let request = app.beginAuthentication() else { return }
        busy = true
        Task {
            if await app.authorizeFunds(request) {
                app.change { $0.useBiometrics = active }
                app.lockFunds()
            }
            busy = false
        }
    }
}

struct TrackingView: View {
    @Environment(AppStore.self) var app
    @State private var filter = ""
    @State private var showingHidden = false
    @Environment(\.scenePhase) private var phase
    var body: some View {
        let hiddenCount = app.hiddenCompanies(matching: "").count
        let items = showingHidden ? app.hiddenCompanies(matching: filter) : app.workspace.allCompanies.filter {
            $0.hidden != true
                && (filter.trimmed.isEmpty || ($0.name + $0.code).localizedCaseInsensitiveContains(filter.trimmed))
        }
        let empty = items.isEmpty ? NoRows(
            title: showingHidden
                ? (filter.trimmed.isEmpty ? "暂无已隐藏的标的" : "没有匹配的隐藏标的")
                : (filter.trimmed.isEmpty ? "暂无跟踪标的" : "没有匹配的公司"),
            caption: showingHidden || !filter.trimmed.isEmpty ? nil : "轻点加号添加公司或 ETF",
            icon: showingHidden ? "eyeOff22" : "stock") : nil
        SettingsShell("公司管理", empty: empty) {
            if showingHidden {
                HStack(spacing: 10) {
                    Mark("eyeOff22", 18, .action)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已隐藏标的").cx(14, .semibold).foregroundStyle(Color.deep)
                        Text("恢复显示后回到原来的跟踪分组").cx(12).foregroundStyle(Color.muted)
                    }.flexStart()
                    Button {
                        filter = ""
                        showingHidden = false
                    } label: {
                        Text("返回可见").cx(13, .semibold).foregroundStyle(Color.action)
                            .padding(.horizontal, 12).frame(minHeight: 34)
                            .background(Color.surfaceCardTop.opacity(0.92), in: Capsule())
                    }.cxID("track.hidden").disabled(!app.canManageHiddenCompanies)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(
                    Color.surfaceTint.opacity(0.85),
                    in: RoundedRectangle(cornerRadius: CXRadius.card, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: CXRadius.card, style: .continuous)
                        .stroke(Color.borderAccent, lineWidth: 0.8)
                }
            } else {
                OptionGroup {
                    Button {
                        filter = ""
                        showingHidden = true
                    } label: {
                        SettingRow("eyeOff22", .optionSlate, "已隐藏", "查看或恢复从列表隐藏的标的") {
                            if hiddenCount > 0 {
                                StatusTag(text: "\(hiddenCount)", tint: .muted, background: .surfaceControl)
                                    .monospacedDigit()
                            }
                            Mark("ChevronRight", CXIcon.chevron, .fog)
                        }
                    }.cxID("track.hidden").disabled(!app.canManageHiddenCompanies)
                }
            }
            TextField("查找公司、ETF 或代码", text: $filter).textInputAutocapitalization(.never).autocorrectionDisabled()
                .fieldStyle()
            ForEach(HoldingGroup.allCases) { group in
                let companies = items.filter { $0.group == group }
                if !companies.isEmpty {
                    OptionGroup(group.rawValue + " · " + String(companies.count)) {
                        ForEach(Array(companies.enumerated()), id: \.element.id) { i, c in
                            if i > 0 { Rectangle().fill(Color.hair).frame(height: 0.5) }
                            HStack(spacing: 10) {
                                if showingHidden {
                                    Mark("eyeOff22", 17, .fog)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(c.name).cx(15, .medium)
                                        Text(c.market + " · " + c.code).cx(12).monospacedDigit().foregroundStyle(Color.muted)
                                    }.flexStart().frame(minHeight: 60)
                                    Button {
                                        if showingHidden && phase == .active { app.restoreHiddenCompany(c) }
                                    } label: {
                                        Text("恢复显示").cx(13, .semibold).foregroundStyle(Color.action)
                                            .padding(.horizontal, 12).frame(minHeight: 34)
                                            .background(Color.surfaceTint, in: Capsule())
                                    }.hitArea()
                                        .accessibilityLabel("恢复显示" + c.name + "，" + c.code + "，" + group.rawValue)
                                        .cxID("track.restore." + c.id)
                                } else {
                                    Button {
                                        app.editor = .editCompany(c.id)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Mark("stock", 18)
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(c.name).cx(15, .medium)
                                                Text(c.market + " · " + c.code).cx(12).monospacedDigit().foregroundStyle(Color.muted)
                                            }.flexStart()
                                        }.frame(minHeight: 63).contentShape(Rectangle())
                                    }.cxID("track.edit." + c.id)
                                    Button(group == .holding ? "结束跟踪" : "恢复跟踪") { toggle(c) }
                                        .cx(13, .medium).foregroundStyle(Color.action).hitArea().cxID(
                                            "track.toggle." + c.id)
                                }
                            }
                        }
                    }
                }
            }
            if !items.isEmpty {
                Footnote(showingHidden ? "恢复显示后，标的会回到原来的跟踪分组。交易与笔记保持不变。"
                         : "结束跟踪后，原有交易与笔记会保留在已结束列表。点击公司名称可编辑资料。")
            }
        }.onChange(of: phase) { _, next in
            if next == .background && showingHidden {
                filter = ""
                showingHidden = false
            }
        }
    }
    func toggle(_ company: Company) {
        var edited = company
        edited.status = company.group == .holding ? "closed" : "holding"
        app.perform(company.group == .holding ? "已结束跟踪" : "已恢复跟踪") { try $0.saveCompany(edited) }
    }
}

struct RecycleView: View {
    @Environment(AppStore.self) var app
    @State private var empty = false
    @State private var deleting: TrashBatch?
    var body: some View {
        let batches = app.workspace.local.recycle ?? []
        let placeholder = batches.isEmpty ? NoRows(
            title: "最近删除为空", caption: "从这台设备移除的待办和投资记录会出现在这里。", icon: "History") : nil
        SettingsShell("最近删除", empty: placeholder) {
            if !batches.isEmpty {
                ForEach(batches) { item in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(DayBoundary.display(DayBoundary.timestamp(item.date), clock: true, full: true)).cx(
                                12
                            ).monospacedDigit().foregroundStyle(Color.muted)
                            Spacer()
                            Text("\(item.tasks.count+item.records.count) 项").cx(12).monospacedDigit()
                                .foregroundStyle(Color.muted)
                        }
                        ForEach(item.tasks.prefix(4)) { task in
                            HStack(spacing: 7) {
                                Mark("yes", 14, .action)
                                Text(task.title).cx(15, .medium).lineLimit(2).flexStart()
                            }
                        }
                        if item.tasks.count > 4 {
                            Text("还有 \(item.tasks.count - 4) 项待办未展开").cx(12).monospacedDigit()
                                .foregroundStyle(Color.fog)
                        }
                        ForEach(item.records.prefix(4), id: \.key) { row in
                            HStack(spacing: 7) {
                                Mark("journal", 14, .optionViolet)
                                Text(app.visibleHeadline(row)).cx(15, .medium).lineLimit(2).flexStart()
                            }
                        }
                        if item.records.count > 4 {
                            Text("还有 \(item.records.count - 4) 项记录未展开").cx(12).monospacedDigit()
                                .foregroundStyle(Color.fog)
                        }
                        HStack {
                            Button("彻底删除", role: .destructive) { deleting = item }.foregroundStyle(Color.danger)
                                .hitArea()
                            Spacer()
                            Button("恢复") {
                                app.perform("已恢复") { try $0.recover(item.id) }
                            }.foregroundStyle(Color.action).hitArea().cxID("recover." + item.id)
                        }.cx(14, .medium).thinLine(true)
                    }.padding(14).plate(CXRadius.card, shadow: false)
                }
                PanelButton("清空最近删除", primary: false, danger: true) { empty = true }
            }
        }.alert("清空本机最近删除？", isPresented: $empty) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { app.update { $0.local.recycle = [] } }
        } message: {
            Text("清空后无法从这里恢复。")
        }
        .alert(
            "彻底删除这批内容？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { item in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { app.update { w in w.local.recycle?.removeAll { $0.id == item.id } } }
        }
    }
}

struct RatesView: View {
    @Environment(AppStore.self) var app
    @State private var values: [String: String] = [:]
    @State private var issue = ""
    @State private var day = Date()
    @State private var showAll = false
    private var currencies: [String] {
        let stocks = app.workspace.allCompanies.map(\.currency)
        let saved = Array((app.workspace.sample.feeds.rates ?? [:]).keys)
        return Set(stocks + saved + ["HKD", "USD"]).subtracting(["CNY"]).sorted()
    }
    var body: some View {
        let trades = app.workspace.allRecords.filter(\.isTrade)
        let missing = trades.filter {
            $0.isPending
                || ($0.actualAmountCny == nil && $0.priceCurrency != nil && $0.priceCurrency != "CNY"
                    && $0.historicalRate == nil)
        }
        SettingsShell("汇率与费用") {
            OptionGroup("折合人民币 · 每 1 单位外币") {
                DatePicker("汇率日期", selection: $day, in: ...app.now, displayedComponents: .date)
                    .frame(minHeight: 55).cx(14).thinLine()
                ForEach(currencies, id: \.self) { code in
                    HStack {
                        Text(Figures.currency(code) + " · " + code).cx(14)
                        Spacer()
                        TextField("未设置", text: Binding(get: { values[code] ?? "" }, set: { values[code] = $0 }))
                            .multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                            .monospacedDigit().compactFieldStyle()
                            .frame(maxWidth: 132).cxID("rate." + code)
                    }.frame(minHeight: 54).thinLine()
                }
                PanelButton("保存当前汇率") { save() }.padding(.vertical, 14).cxID("rate.save")
            }
            Footnote("当前汇率用于持仓换算。已记录的成交汇率、人民币实际交割金额与费用保留原值。下一次同步行情可能带来更新。")
            SwitchBar(
                titles: ["待核对 \(missing.count)", "全部交易 \(trades.count)"],
                index: Binding(get: { showAll ? 1 : 0 }, set: { showAll = $0 == 1 }), key: "fees")
            if app.isLocked {
                Button("显示交易金额") { app.revealFigures() }.cx(14, .medium).foregroundStyle(Color.action)
                    .hitArea().cxID("rates.reveal")
            }
            let list = showAll ? trades : missing
            if list.isEmpty { NoRows(title: showAll ? "暂无交易" : "没有待核对的交易") }
            LazyVStack(spacing: 8) {
                ForEach(list, id: \.key) { trade in
                    Button {
                        app.editor = .entry(trade.key)
                    } label: {
                        tradeLine(trade)
                    }.cxID("rate.entry." + trade.key)
                }
            }
        }.onAppear {
            day = app.prefs.rateDate.flatMap(DayBoundary.stamp).map(DayBoundary.date) ?? app.now
            values = Dictionary(
                uniqueKeysWithValues: currencies.map { ($0, TransactionForm.text(app.workspace.exchange($0))) })
        }
    }
    func tradeLine(_ row: Record) -> some View {
        let stock = row.stockId.flatMap { app.workspace.company($0) }
        let unit = row.feesCurrency ?? stock?.currency ?? "CNY"
        let missingRate = stock?.currency != "CNY" && row.historicalRate == nil
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text((stock?.visibleName ?? "标的") + " · " + row.direction).cx(15, .semibold)
                Spacer()
                Text(row.date ?? "待核对").cx(12).monospacedDigit().foregroundStyle(Color.muted)
                Mark("ChevronRight", CXIcon.chevron, .fog)
            }
            HStack(spacing: 6) {
                if let ch = row.channelName.nonempty {
                    Text(ch).cx(12).foregroundStyle(Color.muted)
                }
                if row.pendingFees {
                    StatusTag(text: "待补费用", tint: .warn, background: .surfaceWarn)
                } else {
                    Text("费用 " + app.figure(Figures.cash(row.fees, unit))).cx(13).monospacedDigit()
                        .foregroundStyle(Color.muted)
                }
                if missingRate {
                    StatusTag(text: "缺成交汇率", tint: .warn, background: .surfaceWarn)
                }
                Spacer(minLength: 0)
            }
            if stock?.currency != "CNY" {
                Text(
                    "成交汇率 " + app.figure(row.historicalRate.map { Figures.digits($0, 6) } ?? "—") + "    交割 "
                        + app.figure(Figures.cash(row.actualAmountCny))
                )
                .cx(13).monospacedDigit().foregroundStyle(Color.muted)
            }
        }.padding(15).plate(CXRadius.card, shadow: false).contentShape(Rectangle())
    }
    func save() {
        let date = DayBoundary.iso(day)
        app.perform("当前汇率已更新") { w in
            var rates = ["CNY": 1.0]
            for code in currencies {
                if let amount = try TransactionForm.amount(values[code] ?? "", label: code) { rates[code] = amount }
            }
            try w.updateRates(rates, date: date)
        }
    }
}

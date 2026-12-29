import SwiftUI

struct PrivacyView: View {
    @Environment(AppStore.self) var app
    @State private var busy = false

    var body: some View {
        SettingsShell("验证方式") {
            OptionGroup(
                "身份验证与遮罩",
                footer: "切到后台会重新锁定。单独开启隐藏金额只遮住数字，开启验证也会保护与待办共用的助手会话。资金总览在真实资料下始终需要验证身份。"
            ) {
                SettingRow("lock", .action, "打开投资时验证", "面容 ID、触控 ID 或设备密码") {
                    if busy {
                        ProgressView().controlSize(.small).tint(.action).frame(minWidth: 44, minHeight: 44)
                    } else {
                        Toggle("打开投资时验证", isOn: Binding(get: { app.prefs.useBiometrics }, set: request))
                            .labelsHidden().tint(.action)
                            .accessibilityLabel("打开投资时验证").cxID("switch.打开投资时验证")
                    }
                }
                SettingsDivider()
                SettingRow("eyeOff22", .action, "隐藏金额", "遮住盈亏、持仓与交易金额") {
                    Toggle("隐藏金额", isOn: Binding(
                        get: { app.prefs.privateFigures },
                        set: { on in
                            app.lockFunds()
                            app.change { $0.privateFigures = on }
                        }
                    ))
                    .labelsHidden().tint(.action)
                    .accessibilityLabel("隐藏金额").cxID("switch.隐藏金额")
                }
            }

            if app.accessGranted || app.figuresRevealed {
                SettingsButton(title: "立即锁定", role: .secondary, icon: "lock") {
                    app.lockFunds()
                    app.notice("已重新锁定")
                }
            }

            OptionGroup(
                "本机安全说明",
                footer: "设备密码和面容信息由 iOS 验证。叠应不接收你的设备密码。"
            ) {
                SettingRow("", .muted, "当前资料") {
                    Text(app.isPreview ? "内置示例与本机改动" : "个人资料")
                        .cx(13).foregroundStyle(Color.muted)
                        .multilineTextAlignment(.trailing)
                }
                SettingsDivider(inset: false)
                SettingRow("", .muted, "授权信息") {
                    Text("本机系统钥匙串")
                        .cx(13).foregroundStyle(Color.muted)
                        .multilineTextAlignment(.trailing)
                }
            }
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
            caption: showingHidden || !filter.trimmed.isEmpty ? nil : "轻点右上角加号添加公司或 ETF",
            icon: showingHidden ? "eyeOff22" : "stock"
        ) : nil

        SettingsShell("公司管理", empty: empty, trailing: {
            if !showingHidden {
                Button {
                    app.editor = .newCompany
                } label: {
                    Mark("plus", 16, .action)
                        .frame(width: 32, height: 32)
                        .background(Color.glassPillFill, in: Circle())
                        .overlay { Circle().stroke(Color.hair, lineWidth: 0.5) }
                        .frame(width: 44, height: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("添加公司或 ETF")
                .cxID("track.add")
            }
        }) {
            OptionGroup {
                Button {
                    filter = ""
                    showingHidden.toggle()
                } label: {
                    SettingRow(
                        "eyeOff22", showingHidden ? .action : .muted,
                        showingHidden ? "返回可见标的" : "已隐藏标的",
                        showingHidden ? "恢复显示后回到原来的跟踪分组" : "查看或恢复从列表隐藏的标的"
                    ) {
                        HStack(spacing: 6) {
                            if !showingHidden && hiddenCount > 0 {
                                StatusPill(text: "\(hiddenCount)", tone: .neutral, dot: false)
                                    .monospacedDigit()
                            }
                            Mark("ChevronRight", CXIcon.chevron, .fog)
                        }
                    }
                }
                .cxID("track.hidden")
                .disabled(!app.canManageHiddenCompanies)
            }

            SearchBox(placeholder: "查找公司、ETF 或代码", text: $filter)

            ForEach(HoldingGroup.allCases) { group in
                let companies = items.filter { $0.group == group }
                if !companies.isEmpty {
                    OptionGroup(group.rawValue + " · " + String(companies.count)) {
                        ForEach(Array(companies.enumerated()), id: \.element.id) { i, c in
                            if i > 0 { SettingsDivider(inset: false) }
                            HStack(spacing: 10) {
                                if showingHidden {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(c.name).cx(14.5, .medium).foregroundStyle(Color.ink)
                                        Text(c.market + " · " + c.code).cx(12.5).monospacedDigit().foregroundStyle(Color.muted)
                                    }
                                    .flexStart()
                                    .padding(.vertical, 8)
                                    .frame(minHeight: 54)

                                    Button {
                                        if showingHidden && phase == .active { app.restoreHiddenCompany(c) }
                                    } label: {
                                        Text("恢复显示")
                                            .cx(13, .semibold)
                                            .foregroundStyle(Color.action)
                                            .padding(.horizontal, 12)
                                            .frame(minHeight: 36)
                                            .background(Color.surfaceTint, in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous))
                                            .frame(minHeight: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .accessibilityLabel("恢复显示" + c.name + "，" + c.code + "，" + group.rawValue)
                                    .cxID("track.restore." + c.id)
                                } else {
                                    Button {
                                        app.editor = .editCompany(c.id)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(c.name).cx(14.5, .medium).foregroundStyle(Color.ink)
                                            Text(c.market + " · " + c.code).cx(12.5).monospacedDigit().foregroundStyle(Color.muted)
                                        }
                                        .flexStart()
                                        .padding(.vertical, 8)
                                        .frame(minHeight: 54)
                                        .contentShape(Rectangle())
                                    }
                                    .cxID("track.edit." + c.id)

                                    Button {
                                        toggle(c)
                                    } label: {
                                        Text(group == .holding ? "结束跟踪" : "恢复跟踪")
                                            .cx(13, .semibold)
                                            .foregroundStyle(Color.action)
                                            .padding(.horizontal, 12)
                                            .frame(minHeight: 36)
                                            .background(Color.surfaceTint, in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous))
                                            .frame(minHeight: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .cxID("track.toggle." + c.id)
                                }
                            }
                        }
                    }
                }
            }

            if !items.isEmpty {
                Footnote(
                    showingHidden
                        ? "恢复显示后，标的会回到原来的跟踪分组。交易与笔记保持不变。"
                        : "结束跟踪后，原有交易与笔记会保留在已结束列表。点击公司名称可编辑资料。"
                )
            }
        }
        .onChange(of: phase) { _, next in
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
        let total = batches.reduce(0) { $0 + $1.tasks.count + $1.records.count }
        let placeholder = batches.isEmpty ? NoRows(
            title: "最近删除为空", caption: "从这台设备移除的待办和投资记录会出现在这里。", icon: "History"
        ) : nil

        SettingsShell("最近删除", empty: placeholder) {
            if !batches.isEmpty {
                ForEach(batches) { item in
                    OptionGroup(
                        DayBoundary.display(DayBoundary.timestamp(item.date), clock: true, full: true),
                        badge: "\(item.tasks.count + item.records.count) 项"
                    ) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(item.tasks) { task in
                                HStack(spacing: 8) {
                                    Mark("yes", 15, .muted).frame(width: 18, height: 18)
                                    Text(task.title).cx(14.5, .medium).foregroundStyle(Color.ink)
                                        .fixedSize(horizontal: false, vertical: true).flexStart()
                                }
                            }
                            ForEach(item.records, id: \.key) { row in
                                HStack(spacing: 8) {
                                    Mark("journal", 15, .muted).frame(width: 18, height: 18)
                                    Text(app.visibleHeadline(row)).cx(14.5, .medium).foregroundStyle(Color.ink)
                                        .fixedSize(horizontal: false, vertical: true).flexStart()
                                }
                            }
                        }
                        .padding(.vertical, 12)

                        SettingsDivider(edgeToEdge: true)

                        HStack(spacing: 0) {
                            Button(role: .destructive) {
                                deleting = item
                            } label: {
                                Text("彻底删除 \(item.tasks.count + item.records.count) 项")
                                    .cx(14, .semibold)
                                    .foregroundStyle(Color.danger)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .contentShape(Rectangle())
                            }
                            Rectangle().fill(Color.hair).frame(width: 0.5, height: 28)
                            Button {
                                app.perform("已恢复") { try $0.recover(item.id) }
                            } label: {
                                Text("恢复")
                                    .cx(14, .semibold)
                                    .foregroundStyle(Color.action)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .contentShape(Rectangle())
                            }
                            .cxID("recover." + item.id)
                        }
                        .padding(.horizontal, -14)
                    }
                }

                OptionGroup {
                    SettingLink("Trash2", .danger, "清空最近删除", destructive: true) {
                        empty = true
                    }
                }
            }
        }
        .alert("清空本机最近删除？", isPresented: $empty) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { app.update { $0.local.recycle = [] } }
        } message: {
            Text("将永久删除 \(batches.count) 批共 \(total) 项，清空后无法恢复。")
        }
        .alert(
            "彻底删除这批内容？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { item in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { app.update { w in w.local.recycle?.removeAll { $0.id == item.id } } }
        } message: { item in
            Text("将永久删除这批 \(item.tasks.count) 条待办及清单项、\(item.records.count) 条投资记录，共 \(item.tasks.count + item.records.count) 项。删除后无法恢复。")
        }
    }
}

struct MarketChangeList: View {
    let changes: MarketChanges

    var body: some View {
        if !changes.rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(changes.rows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.action + " · " + row.label).cx(14, .medium)
                            .foregroundStyle(row.after == nil ? Color.danger : Color.ink)
                        Text([row.before, row.after].compactMap { $0 }.joined(separator: " → "))
                            .cx(13).monospacedDigit().foregroundStyle(Color.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }.flexStart().accessibilityElement(children: .combine)
                }
            }.padding(.vertical, 10)
        }
    }
}

struct RatesView: View {
    @Environment(AppStore.self) var app
    @State private var values: [String: String] = [:]
    @State private var initialValues: [String: String] = [:]
    @State private var day = Date()
    @State private var initialDayISO = ""
    @State private var showAll = false
    @State private var removal: MarketChanges?

    private var currencies: [String] {
        let stocks = app.workspace.allCompanies.map(\.currency)
        let saved = Array((app.workspace.sample.feeds.rates ?? [:]).keys)
        return Set(stocks + saved + ["HKD", "USD"]).subtracting(["CNY"]).sorted()
    }

    private var isDirty: Bool {
        values != initialValues || DayBoundary.iso(day) != initialDayISO
    }

    var body: some View {
        let trades = app.workspace.allRecords.filter(\.isTrade)
        let missing = trades.filter {
            $0.isPending
                || ($0.actualAmountCny == nil && $0.priceCurrency != nil && $0.priceCurrency != "CNY"
                    && $0.historicalRate == nil)
        }

        SettingsShell("汇率与费用") {
            OptionGroup(
                "折合人民币 · 每 1 单位外币",
                footer: "当前汇率用于持仓换算。已记录的成交汇率、人民币实际交割金额与费用保留原值。下一次同步行情可能带来更新。"
            ) {
                DatePicker("汇率日期", selection: $day, in: ...app.now, displayedComponents: .date)
                    .frame(minHeight: 48)
                    .cx(14.5, .medium)
                ForEach(currencies, id: \.self) { code in
                    SettingsDivider(inset: false)
                    HStack(spacing: 10) {
                        Text(Figures.currency(code) + " · " + code)
                            .cx(14.5, .medium)
                            .foregroundStyle(Color.ink)
                            .lineLimit(1).minimumScaleFactor(0.85)
                        Spacer(minLength: 8)
                        TextField(inputHint: "未设置", text: Binding(get: { values[code] ?? "" }, set: { values[code] = $0 }))
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.decimalPad)
                            .monospacedDigit()
                            .compactFieldStyle()
                            .frame(minWidth: 88, maxWidth: 118)
                            .cxID("rate." + code)
                    }
                    .frame(minHeight: 48)
                }
                SettingsDivider(inset: false)
                if isDirty, let changes = try? changes() { MarketChangeList(changes: changes) }
                SettingsButton(title: "保存当前汇率", role: .primary) { save() }
                    .disabled(!isDirty)
                    .padding(.vertical, 12)
                    .cxID("rate.save")
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("交易费用核对")
                    .cx(12, .semibold)
                    .foregroundStyle(Color.muted)
                    .padding(.horizontal, 14)
                    .accessibilityAddTraits(.isHeader)

                SettingsSegment(
                    options: [(false, "待核对 (\(missing.count))"), (true, "全部交易 (\(trades.count))")],
                    selection: $showAll,
                    key: "fees"
                )

                if app.isLocked {
                    SettingsButton(title: "显示交易金额", role: .secondary) {
                        app.revealFigures()
                    }
                    .cxID("rates.reveal")
                }

                let list = showAll ? trades : missing
                if list.isEmpty {
                    OptionGroup {
                        NoRows(title: showAll ? "暂无交易" : "没有待核对的交易")
                    }
                } else {
                    OptionGroup {
                        ForEach(Array(list.enumerated()), id: \.element.key) { index, trade in
                            if index > 0 { SettingsDivider(inset: false) }
                            Button {
                                app.editor = .entry(trade.key)
                            } label: {
                                tradeLine(trade)
                            }
                            .cxID("rate.entry." + trade.key)
                        }
                    }
                }
            }
        }
        .alert("确认移除汇率？", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
               presenting: removal) { review in
            Button("返回核对", role: .cancel) {}
            Button("确认移除", role: .destructive) { save(approved: review) }
        } message: { review in
            Text("将移除 \(review.removals.count) 项汇率，相关资产可能暂时无法折算。")
        }
        .onAppear {
            let loadedDay = app.prefs.rateDate.flatMap(DayBoundary.stamp).map(DayBoundary.date) ?? app.now
            let loadedValues = Dictionary(
                uniqueKeysWithValues: currencies.map { ($0, TransactionForm.text(app.workspace.exchange($0))) }
            )
            day = loadedDay
            initialDayISO = DayBoundary.iso(loadedDay)
            values = loadedValues
            initialValues = loadedValues
        }
    }

    func tradeLine(_ row: Record) -> some View {
        let stock = row.stockId.flatMap { app.workspace.company($0) }
        let unit = row.feesCurrency ?? stock?.currency ?? "CNY"
        let missingRate = stock?.currency != "CNY" && row.historicalRate == nil
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text((stock?.visibleName ?? "标的") + " · " + row.direction)
                        .cx(14.5, .medium)
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(row.date ?? "待核对").cx(12).monospacedDigit().foregroundStyle(Color.muted)
                }
                HStack(spacing: 6) {
                    if let ch = row.channelName.nonempty {
                        Text(ch).cx(12.5).foregroundStyle(Color.muted)
                    }
                    if row.pendingFees {
                        StatusPill(text: "待补费用", tone: .warn, dot: false)
                    } else {
                        Text("费用 " + app.figure(Figures.cash(row.fees, unit)))
                            .cx(12.5).monospacedDigit().foregroundStyle(Color.muted)
                    }
                    if missingRate {
                        StatusPill(text: "缺成交汇率", tone: .warn, dot: false)
                    }
                    Spacer(minLength: 0)
                }
                if stock?.currency != "CNY" {
                    Text(
                        "成交汇率 " + app.figure(row.historicalRate.map { Figures.digits($0, 6) } ?? "—")
                            + " · 交割 " + app.figure(Figures.cash(row.actualAmountCny))
                    )
                    .cx(12.5).monospacedDigit().foregroundStyle(Color.muted)
                }
            }
            .flexStart()
            Mark("ChevronRight", CXIcon.chevron, .fog)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
    }

    private func rates() throws -> [String: Double] {
        var rates = ["CNY": 1.0]
        for code in currencies {
            if let amount = try TransactionForm.amount(values[code] ?? "", label: code) { rates[code] = amount }
        }
        return rates
    }
    private func changes() throws -> MarketChanges {
        try MarketChanges(previous: app.workspace.sample.feeds.rates ?? [:], proposed: rates())
    }
    private func save(approved: MarketChanges? = nil) {
        do {
            let date = DayBoundary.iso(day)
            let proposed = try rates()
            let review = try changes()
            if !review.removals.isEmpty && review != approved { removal = review; return }
            if app.perform("当前汇率已更新", { w in try w.updateRates(proposed, date: date) }) {
                initialValues = values
                initialDayISO = date
            }
        } catch { app.message = error.localizedDescription }
    }
}

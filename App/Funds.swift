import SwiftUI

struct FundsView: View {
    @Environment(AppStore.self) var app
    @State private var history = 0
    @State private var expanded = false
    @State private var busy = false
    var body: some View {
        VStack(spacing: 0) {
            Heading("资金总览")
            let summary = app.fundsUnlocked ? (try? app.workspace.summary()) : nil
            let empty = app.fundsUnlocked && summary == nil ? NoRows(
                title: "部分交易未能核算", caption: "请先检查交易的数量、日期和币种。", icon: "cash") : nil
            ResultScroll(empty: empty, tail: 16) {
                Group {
                    if !app.fundsUnlocked {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 12) {
                                Mark("lock", 20, .sky)
                                    .frame(width: 44, height: 44)
                                    .background(Color.surfaceTint, in: Circle())
                                    .overlay { Circle().stroke(Color.borderAccent, lineWidth: 0.8) }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("资金总览已受保护").cx(17, .bold).foregroundStyle(Color.ink)
                                    Text(app.isPreview ? "模拟隐私锁 · 请勿输入真实密码" : "验证本机身份后查看现金、持仓与流水。")
                                        .cx(13).foregroundStyle(Color.muted)
                                }.flexStart()
                            }
                            PanelButton(app.isPreview && !app.prefs.useBiometrics ? "使用示例身份查看" : "验证并查看") {
                                guard !busy else { return }
                                if app.isPreview && !app.prefs.useBiometrics {
                                    app.openPreviewFunds()
                                    return
                                }
                                guard let request = app.beginAuthentication() else { return }
                                busy = true
                                Task {
                                    _ = await app.authorizeFunds(request)
                                    busy = false
                                }
                            }.disabled(busy).cxID("funds.unlock")
                        }.padding(18).plate()
                    } else if let summary {
                        report(summary)
                    }
                }
            }
        }
    }
    @ViewBuilder func report(_ state: PortfolioSummary) -> some View {
        let rows = state.details.filter { history == 0 ? $0.1.quantity > 0 : $0.1.quantity <= 0 }
        let flows = app.workspace.local.fundsLog ?? []
        let operations = LedgerOperation.grouped(flows)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text("总资产 · CNY").cx(12, .medium).foregroundStyle(Color.muted).padding(.top, 2)
                Text(Figures.cash(state.equity)).cx(31, .bold).tracking(-0.7).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.49)
                    .padding(.top, 2).padding(.bottom, 14).cxID("funds.total")
                ledger("专款预留", Figures.cash(state.reserve)).thinLine()
                ledger("投资现金", Figures.cash(state.cash)).thinLine()
                ledger("持仓市值", Figures.cash(state.market)).thinLine()
                ledger("持仓成本", Figures.cash(state.heldCost)).thinLine()
                ledger("浮动盈亏", Figures.cash(state.pending == 0 ? state.floating : nil, signed: true)).thinLine()
                ledger("浮动收益率", Figures.percent(state.floatingRate)).thinLine()
                ledger("累计已落袋", Figures.cash(state.gain, signed: true)).thinLine()
                ledger("累计证券收益率", Figures.percent(state.totalRate))
                Text("浮动收益率按剩余持仓成本计算。累计证券收益率为浮动盈亏与累计已落袋之和除以累计买入成本，含费用，不含现金和分红。")
                    .cx(11).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true).flexStart()
                if let percent = state.allocation {
                    GeometryReader { g in
                        Capsule().fill(Color.haze)
                        Capsule().fill(
                            LinearGradient(
                                colors: [Color.progressLead, .sky], startPoint: .leading, endPoint: .trailing)
                        )
                        .frame(width: g.size.width * CGFloat(max(0, min(100, percent))) / 100)
                    }.frame(height: 6).padding(.top, 16)
                    HStack {
                        Text("持仓占投资资金").cx(13).foregroundStyle(Color.muted)
                        Spacer()
                        Text(Figures.digits(percent, 1) + "%").cx(13, .semibold).monospacedDigit()
                            .foregroundStyle(Color.ink)
                    }.padding(.top, 10)
                }
                if state.equity == nil || state.pending > 0 {
                    HStack(spacing: 8) {
                        Mark("info18", 15, .warn)
                        Text(state.pending > 0 ? "有 \(state.pending) 笔待核对的交易，部分金额暂不显示。" : "缺少余额、报价或汇率，请核对后再查看。")
                            .cx(12).foregroundStyle(Color.warn).flexStart()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Color.surfaceWarn, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
                    .padding(.top, 10)
                }
            }.padding(16).plate()

            VStack(alignment: .leading, spacing: 0) {
                SwitchBar(titles: ["现有持仓", "历史持仓"], index: $history, key: "holdings")
                    .padding(.bottom, 10)
                if rows.isEmpty {
                    Text("暂无对应记录").cx(14).foregroundStyle(Color.muted).frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                }
                ForEach(Array(rows.enumerated()), id: \.element.0.id) { n, row in
                    let stock = row.0
                    let position = row.1
                    let detail = history == 1 ? "已实现盈亏" : Figures.units(position.quantity) + (stock.isETF ? " 份" : " 股")
                    let gain = history == 1 ? position.realizedCNY : position.floatingCNY
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(stock.visibleName ?? "已隐藏标的").cx(14, .semibold).foregroundStyle(Color.deep).lineLimit(1)
                            Text(detail).cx(12).monospacedDigit().foregroundStyle(Color.muted).lineLimit(1)
                        }.flexStart()
                        if position.pending > 0 {
                            StatusTag(text: "待结算", tint: .warn, background: .surfaceWarn)
                        } else {
                            Text(Figures.cash(gain, signed: true))
                                .cx(15, .semibold).monospacedDigit()
                                .foregroundStyle(Color.market(gain))
                                .lineLimit(1).minimumScaleFactor(0.58)
                        }
                    }.padding(.vertical, 10).frame(minHeight: 54).overlay(alignment: .top) {
                        if n > 0 { Rectangle().fill(Color.hair).frame(height: 0.5) }
                    }
                }
            }.padding(16).plate()

            AccountReconciliation()
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    app.editor = .cash
                } label: {
                    HStack(spacing: 10) {
                        Mark("pencil22", 16, .action)
                        Text("编辑资金").cx(14, .medium).foregroundStyle(Color.ink)
                        Spacer()
                        Mark("ChevronRight", CXIcon.chevron, .fog)
                    }.frame(minHeight: 46).contentShape(Rectangle())
                }.cxID("funds.edit")
                if app.fundsUnlocked, app.workspace.currentCash() != nil {
                    Button {
                        app.editor = .movement
                    } label: {
                        HStack(spacing: 10) {
                            Mark("cash", 16, .action)
                            Text("记录资金流水").cx(14, .medium).foregroundStyle(Color.ink)
                            Spacer()
                            Mark("ChevronRight", CXIcon.chevron, .fog)
                        }.frame(minHeight: 46).contentShape(Rectangle())
                    }.cxID("funds.movement")
                }
                if !flows.isEmpty {
                    Button {
                        expanded.toggle()
                    } label: {
                        HStack(spacing: 10) {
                            Mark("rows22", 16, .action)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("资金流水").cx(14, .medium).foregroundStyle(Color.ink)
                                Text("\(operations.count) 次操作 · \(flows.count) 条分录").cx(12)
                                    .foregroundStyle(Color.muted).monospacedDigit()
                            }.padding(.vertical, 6)
                            Spacer()
                            Mark(expanded ? "ChevronDown" : "ChevronRight", CXIcon.chevron, .fog)
                        }.frame(minHeight: 46).contentShape(Rectangle())
                    }.thinLine(true).cxID("funds.history")
                    if expanded {
                        ForEach(operations) { operation in
                            LedgerOperationRow(operation: operation).thinLine(true)
                        }
                    }
                }
            }.padding(.horizontal, 16).padding(.vertical, 6).plate()

            PanelButton("锁定并离开", primary: false) {
                app.lockFunds()
                app.switchTab(.today)
            }
            .cxID("funds.lock")
        }
    }
    func ledger(_ label: String, _ number: String) -> some View {
        HStack(spacing: 6) {
            Text(label).cx(13).foregroundStyle(Color.muted).lineLimit(2)
            Spacer(minLength: 1)
            Text(number).cx(15).monospacedDigit().lineLimit(1).minimumScaleFactor(0.56).layoutPriority(1)
        }.frame(minHeight: 41)
    }
}

private struct LedgerOperationRow: View {
    @Environment(AppStore.self) private var app
    let operation: LedgerOperation

    private func account(_ flow: CashFlow) -> String {
        (flow.account?.nonempty ?? LedgerAccount.legacy) + " " + Figures.cash(flow.amount, flow.currency, signed: true)
    }

    private func leg(_ flow: CashFlow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text((flow.amount < 0 ? (operation.credit == nil ? "支出 · " : "转出 · ") : "到账 · ") + account(flow))
                .cx(14, .medium).monospacedDigit().foregroundStyle(Color.ink)
            if let name = flow.linkedStock.flatMap({ app.workspace.company($0)?.visibleName }) {
                Text(name).cx(12).foregroundStyle(Color.muted)
            }
            if let memo = flow.memo.nonempty { Text(memo).cx(12).foregroundStyle(Color.muted) }
        }.flexStart().padding(.vertical, 7)
    }

    var body: some View {
        let flow = operation.debitOrSingle
        VStack(alignment: .leading, spacing: 2) {
            Text(operation.kind + " · " + flow.date).cx(13).monospacedDigit().foregroundStyle(Color.muted)
            if let credit = operation.credit {
                DisclosureGroup {
                    leg(flow)
                    leg(credit)
                } label: {
                    Text(account(flow) + " → " + account(credit)).cx(14, .medium).monospacedDigit()
                        .foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44, alignment: .leading)
                        .accessibilityLabel("转出 " + account(flow) + "，到账 " + account(credit))
                        .accessibilityHint("展开查看两条原始分录")
                }.tint(Color.action).cxID("funds.pair." + operation.id)
            } else {
                leg(flow)
            }
        }.padding(.vertical, 9)
    }
}

struct MoneyDraft: Codable, Equatable {
    var cash = ""
    var reserve = ""
    var account: String?
    var movement = 0
    var date = Date()
    var note = ""
}
struct CashEditor: View {
    @Environment(AppStore.self) var app
    var body: some View {
        let summary = try? app.workspace.summary()
        let initial = MoneyDraft(
            cash: TransactionForm.text(summary?.cash), reserve: TransactionForm.text(summary?.reserve))
        EditDraft(
            "编辑资金", icon: "cash", hint: "按当前人民币余额重新核对，之后的变动会从这里接着计算。", key: "funds-base", value: initial,
            save: { draft in
                guard app.fundsUnlocked, app.path.last == .funds else { return false }
                return app.perform("已确认余额") { w in
                    let cash = try TransactionForm.number(draft.cash, label: "投资现金")
                    let reserve = try TransactionForm.number(draft.reserve, label: "预留金额")
                    guard cash >= 0 else { throw ChaoXiError.invalid("请核对投资现金。") }
                    try w.setFunds(cash: cash, reserve: reserve)
                }
            },
            fields: { draft in
                EntryText("专款预留 · CNY", draft.reserve, "0.00", key: "base.reserve").keyboardType(.decimalPad)
                    .monospacedDigit()
                EntryText("投资现金 · CNY", draft.cash, "0.00", key: "base.cash").keyboardType(.decimalPad)
                    .monospacedDigit()
                Text("此处包含个人资金，仅在本机保留。").cx(12).foregroundStyle(Color.muted)
            })
    }
}
struct FlowEditor: View {
    @Environment(AppStore.self) var app
    let kinds = ["转入", "转出", "利息", "支出"]
    // Keep the manual ledger storage value stable for existing readers and backups.
    var body: some View {
        EditDraft(
            "资金流水", icon: "cash", hint: "仅调整本机投资现金，不发起任何转账。", key: "funds-movement",
            value: MoneyDraft(date: app.now), label: "记入",
            save: { draft in
                guard app.fundsUnlocked, app.path.last == .funds, kinds.indices.contains(draft.movement) else { return false }
                return app.perform("已记入资金流水") { w in
                    let amount = try TransactionForm.number(draft.cash, label: "金额")
                    guard amount > 0 else { throw ChaoXiError.invalid("请输入正数金额。") }
                    guard w.currentCash() != nil else { throw ChaoXiError.invalid("请先核对当前投资现金。") }
                    let flow = CashFlow(
                        date: DayBoundary.iso(draft.date),
                        amount: [1, 3].contains(draft.movement) ? -amount : amount, currency: "CNY",
                        kind: kinds[draft.movement], memo: draft.note.trimmed,account:try LedgerAccount.checked(draft.account))
                    try w.addFlow(flow)
                }
            },
            fields: { draft in
                let outflow = [1, 3].contains(draft.wrappedValue.movement)
                SwitchBar(titles: ["转入", "转出", "利息", "费用"], index: draft.movement, key: "movement")
                DatePicker("发生日期", selection: draft.date, in: ...app.now, displayedComponents: .date).cx(14)
                EntryText(outflow ? "支出金额（−）· CNY" : "入账金额（+）· CNY", draft.cash, "0.00", key: "flow.cash")
                    .keyboardType(.decimalPad).monospacedDigit()
                EntryText("账户别名", draft.account.plain, "留空归入未分配", key:"flow.account")
                EntryText("备注", draft.note, "可选", lines: true, key: "flow.note")
            })
    }
}

private struct AccountReconciliation: View {
    @Environment(AppStore.self) private var app
    @State private var name = ""
    @State private var selected = ""
    @State private var reviewed: [Record] = []
    @State private var cashAccount = ""
    @State private var currency = "CNY"
    @State private var amount = ""
    @State private var confirmBalance = false
    @State private var show = false
    private var legacy: [Record] {
        app.workspace.allRecords.filter { $0.isTrade && $0.tradingAccount == LedgerAccount.legacy }
    }
    private var rows: [Record] { legacy.filter { $0.stockId == selected } }
    var body: some View {
        DisclosureGroup("账户对账与历史归属") {
            VStack(alignment:.leading,spacing:12) {
                ForEach(app.workspace.ledgerAccounts,id:\.self) { key in
                    if let statement = try? app.workspace.statement(key,through:app.day.iso) {
                        Text(key + " · 市值 " + Figures.cash(statement.marketCNY)).cx(14,.semibold)
                        ForEach(statement.movements.keys.sorted(),id:\.self) { currency in
                            Text("已结算净变动 " + Figures.cash(statement.movements[currency],currency)).cx(13)
                        }
                        ForEach(statement.balances.keys.sorted(),id:\.self) { currency in
                            Text("对账后余额 " + Figures.cash(statement.balances[currency],currency)).cx(13,.semibold)
                        }
                        if statement.pending > 0 { Text("待交割 \(statement.pending) 笔").cx(12) }
                    }
                }
                Text("净变动不含期初余额，未分配的现金与持仓不会自动归入其他账户。").cx(12)
                DisclosureGroup("登记账户实有余额") {
                    Text("只建立本机分账起点，后续按该账户成交与流水调整。不会重复增加总现金，总览仍按原资金对账口径计算。").cx(12)
                    EntryText("账户别名", $cashAccount, "例如主账户")
                    EntryText("币种", $currency, "三位币种").textInputAutocapitalization(.characters)
                    EntryText("当前余额", $amount, "0.00").keyboardType(.decimalPad)
                    Button("核对并登记") { confirmBalance = true }
                        .disabled(cashAccount.nonempty == nil || amount.nonempty == nil)
                        .confirmationDialog("将「\(cashAccount)」当前余额设为 \(amount) \(currency)？",isPresented:$confirmBalance,titleVisibility:.visible) {
                            Button("确认登记") {
                                guard app.fundsUnlocked, app.path.last == .funds else { return }
                                if app.perform("已对账",{ w in
                                    try w.reconcileAccount(cashAccount,currency:currency.uppercased(),
                                        amount:TransactionForm.number(amount,label:"余额"),on:app.day)
                                }) { amount = ""; cashAccount = "" }
                            }
                        }
                }
                if !legacy.isEmpty {
                    Picker("历史成交",selection:$selected) {
                        Text("请选择标的").tag("")
                        ForEach(app.workspace.allCompanies.filter { c in
                            c.hidden != true && legacy.contains { $0.stockId == c.id }
                        }) { stock in Text(stock.name + " · " + stock.code).tag(stock.id) }
                    }
                    if !rows.isEmpty {
                        EntryText("归入账户", $name, "核对后输入账户别名")
                        ForEach(rows) { row in
                            Text(row.displayDate + " · " + row.headline + (row.suggestedAccount.map { " · 原备注 " + $0 } ?? ""))
                                .cx(12)
                        }
                        Button("归入账户 · 共 \(rows.count) 笔") { reviewed = rows; show = true }
                            .disabled(name.nonempty == nil)
                    }
                }
            }.padding(.top,12)
        }.padding(16).plate().confirmationDialog("将该标的全部 \(reviewed.count) 笔未分配成交划入「\(name)」？",isPresented:$show,titleVisibility:.visible) {
            Button("确认迁移") {
                guard app.fundsUnlocked, app.path.last == .funds, !reviewed.isEmpty, rows == reviewed else {
                    app.message = "数据已变更，请重新核对。"; return
                }
                if app.perform("已迁移历史成交",{ try $0.assignLegacy(stock:selected,account:name) }) {
                    selected = ""; name = ""
                }
            }
        }
    }
}

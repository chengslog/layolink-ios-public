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
                            .foregroundStyle(Color.action)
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
                if !flows.isEmpty {
                    Button {
                        expanded.toggle()
                    } label: {
                        HStack(spacing: 10) {
                            Mark("rows22", 16, .action)
                            Text("资金流水").cx(14, .medium).foregroundStyle(Color.ink)
                            StatusTag(text: "\(flows.count)", tint: .action, background: .surfaceTint).monospacedDigit()
                            Spacer()
                            Mark(expanded ? "ChevronDown" : "ChevronRight", CXIcon.chevron, .fog)
                        }.frame(minHeight: 46).contentShape(Rectangle())
                    }.thinLine(true).cxID("funds.history")
                    if expanded {
                        ForEach(flows) { flow in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(flow.kind + " · " + flow.date).cx(13).monospacedDigit().foregroundStyle(Color.muted)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(Figures.cash(flow.amount, flow.currency, signed: true))
                                        .cx(14, .semibold).monospacedDigit().foregroundStyle(Color.market(flow.amount))
                                        .lineLimit(1).minimumScaleFactor(0.58)
                                }.frame(minHeight: 38)
                                if !flow.memo.isEmpty {
                                    Text(flow.memo).cx(12).foregroundStyle(Color.muted).padding(.bottom, 6)
                                }
                            }.thinLine(true)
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

struct MoneyDraft: Codable, Equatable {
    var cash = ""
    var reserve = ""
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
                        kind: kinds[draft.movement], memo: draft.note.trimmed)
                    try w.addFlow(flow)
                }
            },
            fields: { draft in
                let outflow = [1, 3].contains(draft.wrappedValue.movement)
                SwitchBar(titles: kinds, index: draft.movement, key: "movement")
                DatePicker("发生日期", selection: draft.date, in: ...app.now, displayedComponents: .date).cx(14)
                EntryText(outflow ? "支出金额（−）· CNY" : "入账金额（+）· CNY", draft.cash, "0.00", key: "flow.cash")
                    .keyboardType(.decimalPad).monospacedDigit()
                EntryText("备注", draft.note, "可选", lines: true, key: "flow.note")
            })
    }
}

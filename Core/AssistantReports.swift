import Foundation

struct StudioOptions: Codable, Equatable {
    enum Provider: String, Codable, CaseIterable {
        case plan = "ChatGPT", local = "本机整理", compatible = "兼容接口"

        init(from decoder: Decoder) throws {
            let name = try decoder.singleValueContainer().decode(String.self)
            // Retired and unknown providers must never opt in to a network service.
            self = Provider(rawValue:name) ?? .local
        }
    }
    var provider: Provider = .local
    var audience: UUID?
    var model = ""
    var immediate = false
    var context = false
    var savedContexts: [String:Bool]?
    var proactive = false
    var preferences: [String:String] = [:]
    func resolveAlias(_ raw: String, key: String) throws -> String {
        let definitions = (preferences[key] ?? "").components(separatedBy:CharacterSet(charactersIn:"\n；;"))
        let matches = definitions.compactMap { rule -> String? in
            let pair = rule.components(separatedBy:"=")
            guard pair.count == 2, pair[0].nonempty == raw.nonempty, raw.nonempty != nil else { return nil }
            return pair[1].nonempty
        }
        guard Set(matches).count <= 1 else { throw ChaoXiError.invalid("别名「\(raw)」对应多个值，请先在偏好里核对。") }
        return matches.first ?? raw
    }
}
// Only prior chats live here. The current chat continues to use the v50 protected
// slots, so existing messages, receipts and unsubmitted work migrate together.
struct AssistantArchive: Codable, Equatable {
    var current: UUID
    var saved: [AssistantThread] = []
    var applied: [UUID]?
}

extension LocalEdits {
    mutating func identifyConversation(_ id: UUID) {
        if conversations == nil { conversations = AssistantArchive(current: id) }
        else { conversations?.current = id }
    }
}

struct AssistantThread: Codable, Equatable, Identifiable {
    var id: UUID
    var messages: [AssistantMessage]
    var input: String
    var studio: StudioDraft
    var isDraft: Bool { messages.isEmpty }
    var hasContent: Bool { !isDraft || input.nonempty != nil || studio != StudioDraft() }
    var title: String {
        let label = messages.first(where: { $0.role == "user" })?.text.nonempty
            ?? input.nonempty ?? studio.cards.first?.title.nonempty
        let material = studio.allAttachments.first?.name.nonempty ?? studio.source.nonempty
        return String((label ?? material ?? (isDraft ? "未发送草稿" : "对话")).prefix(48))
    }
}

struct StudioDraft: Codable, Equatable {
    var cards: [AssistantCard] = []
    var dialog: StudioDialog?
    var material = ""
    var attachments: [StudioAttachment]?
    var reviewedMaterial: String { StudioMaterialPlan(items: allAttachments).text }
    func outboundMaterial(selection: String?) -> String { materialPlan(selection: selection).text }
    var image: Data?
    var source = ""
    var request = ""
    var audience: UUID?
    var parked: [AssistantCard]?
    var earlier: [[AssistantCard]]?
    var parkedScopes: [String:UUID]?
    mutating func parkCurrent() {
        guard !cards.isEmpty else { return }
        if let parked { earlier = (earlier ?? []) + [parked] }
        if let id = cards.first?.id, let audience {
            if parkedScopes == nil { parkedScopes = [:] }
            parkedScopes?[id.uuidString] = audience
        }
        parked = cards
    }
    var remaining: Self {
        var next = Self()
        next.parked = parked
        next.earlier = earlier
        next.parkedScopes = parkedScopes
        // Finishing an older card must not consume the next turn's attachments.
        if consumed != true {
            next.attachments = attachments
            next.material = material
            next.source = source
            next.image = image
        }
        return next
    }
    mutating func recover() {
        guard let saved = parked else { return }
        var next = remaining
        next.cards = saved.map { var row = $0; row.selected = false; row.reviewed = false; row.clearFields = nil; return row }
        if let id = saved.first?.id {
            next.audience = next.parkedScopes?.removeValue(forKey:id.uuidString)
            if next.parkedScopes?.isEmpty == true { next.parkedScopes = nil }
        }
        next.parked = next.earlier?.popLast()
        if next.earlier?.isEmpty == true { next.earlier = nil }
        self = next
    }
    var consumed: Bool?
    // An explicitly re-used old attachment must not become the source of a
    // later unrelated answer when the user makes a note from that answer.
    var materialReplyID: String?
    func suppliedMaterial(to message: AssistantMessage) -> Bool {
        message.role == "assistant" && consumed == true && hasMaterial && materialReplyID == message.id
    }
}
extension AssistantCard {
    // Use the existing record source. Historical and handwritten reviews receive no heuristics.
    static func reportDraft(_ report: String, includeFigures: Bool = false) -> Self {
        let heading = report.split(separator: "\n").first.map(String.init) ?? ""
        let command = String(heading.split(separator: "·").first ?? "").trimmed
        let date = String(heading.suffix(10))
        let stamp = DayBoundary.stamp(date) == nil ? "" : " · " + date
        let category = LocalReport.commands.contains(command) ? command : "本机报告"
        let title = category + "复盘" + stamp
        let subjects = ["资产", "市值", "收益率", "持仓", "成交", "费用", "余额", "投资", "待办", "跟踪"]
            .filter { report.contains($0) }
        let scope = subjects.isEmpty ? category : subjects.joined(separator: "、")
        let summary = "已核对" + scope + "。此摘要不含账户、原文和金额。"
        return Self(kind:.review, values:["标题": title, "正文": includeFigures ? report : summary,
                                          "报告来源": Record.reportSource], selected:true)
    }
    var isReportDraft: Bool { kind == .review && self["报告来源"] == Record.reportSource }
}
struct LocalReport {
    var text = ""
    var bars: [String:Double] = [:]
    var links: [Record] = []
    var suggestions: [AssistantCard] = []
    var series: [MeasurementPoint] = []
    var scale = 0.0
    static func periodStart(_ command: String, _ today: DayBoundary) -> Int64 {
        var calendar = DayBoundary.calendar
        calendar.firstWeekday = 2
        let unit: Calendar.Component = command == "周复盘" ? .weekOfYear : command == "月复盘" ? .month : .day
        let instant = DayBoundary.date(today.start)
        return DayBoundary(calendar.dateInterval(of:unit,for:instant)?.start ?? instant).start
    }
    static let commands = ["每日简报","周复盘","月复盘","投资判断跟踪","持仓对比","交易记录","分红记录","资产收益","账户对账","资金流水","周收益","月收益","季收益","年收益",
                           "查询待办","今天待办","过期待办","重复待办","长期待办","项目进度","排程建议","查手记","对比观点","交易理由"]
    static func read(_ input: String, book: Workspace, today: DayBoundary, locked: Bool) throws -> Self? {
        let aliases = ["今天有什么待办":"今天待办","我有哪些待办":"查询待办","看看我的持仓":"持仓对比",
                       "持仓":"持仓对比","成本":"持仓对比","盈亏":"持仓对比","资产":"资产收益","收益":"资产收益",
                       "交易":"交易记录","分红":"分红记录","周回顾":"周复盘","月回顾":"月复盘","日报":"每日简报",
                       "查看待办":"查询待办","查交易":"交易记录","查持仓":"持仓对比","查分红":"分红记录"]
        let query = input.trimmingCharacters(in:CharacterSet(charactersIn:"？?。 "))
        var input = aliases[query] ?? query
        if let split = query.firstIndex(of:" "), let alias = aliases[String(query[..<split])] {
            input = alias + String(query[split...])
        }
        if !commands.contains(where: { input == $0 || input.hasPrefix($0+" ") }) {
            for start in ["请帮我查询","帮我查询","请查询","查看","看看","查询","查一下","我想看","我的"] where input.hasPrefix(start) {
                let subject = String(input.dropFirst(start.count)).trimmed
                let plain = subject.hasPrefix("我的") ? String(subject.dropFirst(2)) : subject
                if let known = aliases[plain] ?? commands.first(where:{ $0 == plain }) { input = known; break }
            }
        }
        let words = AssistantCard.compact(input)
        let assets = ["账户","帐户","资产","收益","持仓","余额","盈亏","资金","多少钱"].contains(where:words.contains)
        if assets && ["多少","还有","剩下","查一下","看看","查询","查看","怎么样"].contains(where:words.contains)
            && !commands.contains(where:{ input == $0 || input.hasPrefix($0+" ") }) {
            if ["我的账户还有多少钱","我的帐户还有多少钱","账户余额","我的账户余额"].contains(words) { input = "账户对账" }
            else { return Self(text:"本机未能确定查询范围。请选择账户对账、资产收益或持仓对比。没有发送请求。") }
        }
        guard let command = commands.first(where: { input == $0 || input.hasPrefix($0+" ") }) else { return nil }
        let requested = String(input.dropFirst(command.count)).trimmed
        let options = book.local.optionsValue.studio ?? StudioOptions()
        let term = try options.resolveAlias(requested,key:command == "账户对账" ? "账户别名" : "标的别名")
        let tasks = book.allTasks.filter { $0.parentId == nil && ($0.title.contains(term) || term.isEmpty) }
        let open = tasks.filter { !$0.done }
        let late = open.filter { ($0.deadline ?? Int64.max) < today.start }
        let counts = Dictionary(grouping:open,by:{ $0.title.trimmed.lowercased() })
        let cutoff = periodStart(command,today)
        let firstDay = DayBoundary.iso(DayBoundary.date(cutoff))
        let completed = tasks.filter { $0.done && ($0.completedDate ?? 0) >= cutoff && ($0.completedDate ?? 0) < today.next }
        var lines = [command + " · 本机 " + today.iso], result = Self()
        func list(_ items: [TodoItem]) {
            if !["每日简报","周复盘","月复盘"].contains(command) {
                let filter = term.isEmpty ? "" : " · 筛选 " + term
                lines.append("共 \(items.count) 项" + (items.count > 50 ? " · 显示前 50 项" : "") + filter)
            }
            lines += items.prefix(50).map { task in
                let date = task.deadline.map { DayBoundary.iso(DayBoundary.date($0)) } ?? "无截止"
                return task.title + " · " + date
            }
        }
        let digest = ["每日简报","周复盘","月复盘"].contains(command)
        if digest {
            lines.append("\(firstDay) 至 \(today.iso) · 已完成 \(completed.count) · 待办 \(open.count) · 过期 \(late.count)")
            list(Array(late.prefix(6)))
            list(Array(open.filter { today.contains($0.startDate) }.prefix(6)))
        }
        switch command {
        case "过期待办": list(late)
        case "查询待办": list(open)
        case "今天待办": list(book.tasks(.list(.today),on:today).filter { !$0.done && (term.isEmpty || $0.title.contains(term)) })
        case "重复待办": list(open.filter { (counts[$0.title.trimmed.lowercased()]?.count ?? 0) > 1 || $0.repeatRule != nil })
        case "长期待办": list(open.filter { ($0.created ?? today.start) < today.start - 30 * 86_400_000 })
        case "项目进度":
            result.scale = 1
            for project in book.groups(.projects) {
                let rows = tasks.filter { $0.projectId == project.id }
                let done = rows.filter(\.done).count
                lines.append("\(project.name) · \(done)/\(rows.count)")
                if !rows.isEmpty { result.bars[project.name] = Double(done) / Double(rows.count) }
            }
        case "排程建议":
            for (index,row) in open.filter({ $0.startDate == nil && $0.someday != true })
                .sorted(by:{ ($0.deadline ?? .max) < ($1.deadline ?? .max) }).prefix(15).enumerated() {
                let date = min(max(today.start,row.deadline ?? .max),today.start + Int64(index / 3) * 86_400_000)
                result.suggestions.append(AssistantCard(kind:.edit,
                    values:["原题":row.title,"计划":DayBoundary.iso(DayBoundary.date(date))],target:row))
            }
            lines.append("按截止顺序，每天建议三项，临期优先。仅供选择。")
        default:
            if locked {
                guard digest else { throw ChaoXiError.invalid("请先解锁投资信息。") }
                lines.append("投资已锁定")
                break
            }
            func number(_ value: Double?) -> String { value.map { String(format:"%.2f",$0) } ?? "待补" }
            if command == "账户对账" {
                for account in book.ledgerAccounts where term.isEmpty || account == term {
                    let statement = try book.statement(account,through:today.iso)
                    lines.append("\(account) · 市值 ¥\(number(statement.marketCNY)) · 成本 ¥\(number(statement.costCNY)) · 已实现 ¥\(number(statement.realizedCNY))")
                    result.bars[account] = statement.marketCNY
                    for (stock,p) in statement.positions {
                        lines.append("\(stock.name) · \(p.quantity) · 均价 \(number(p.average)) \(stock.currency) · \(book.quote(stock.id)?.asOf ?? "无报价")")
                    }
                    for key in statement.movements.keys.sorted() {
                        lines.append("已结算净变动 \(number(statement.movements[key])) \(key)")
                    }
                    for currency in statement.balances.keys.sorted() {
                        lines.append("对账后余额 \(number(statement.balances[currency])) \(currency)")
                    }
                    if statement.pending > 0 { lines.append("有 \(statement.pending) 笔待交割") }
                }
                lines.append("柱图按人民币市值比较。流水净变动不含期初余额，资金流水仅限本机。")
            }
            if let period = ["周收益","月收益","季收益","年收益"].firstIndex(of:command)
                ?? (command == "周复盘" ? 0 : command == "月复盘" ? 1 : nil) {
                let history = book.investmentReturn(period:period,today:today)
                result.series = zip(history.days,history.values).map { MeasurementPoint(date:$0.0,value:$0.1) }
                if let last = history.values.last { lines.append("本期证券收益率 \(number(last))%") }
                lines.append(history.note)
            }
            if digest || ["持仓对比","资产收益"].contains(command) {
                let summary = try book.summary()
                lines.append("当前快照 · 总资产 ¥\(number(summary.equity)) · 浮盈 ¥\(number(summary.floating)) · 累计收益率 \(number(summary.totalRate))%")
                for company in book.allCompanies where company.hidden != true &&
                    (term.isEmpty || company.code.contains(term) || company.name.contains(term)) {
                    let position = try book.position(company.id)
                    if position.quantity == 0 && term.isEmpty { continue }
                    let stamp = book.quote(company.id)?.asOf ?? "暂无报价"
                    lines.append("\(company.name) · \(stamp) · \(company.currency) 数量 \(position.quantity) 均价 \(number(position.average)) 成本 \(number(position.cost)) 浮盈 \(number(position.floating)) 已实现 \(number(position.realized))")
                    result.bars[company.name + " " + company.code + " · " + company.market] = position.marketCNY
                }
                lines.append("柱图为人民币市值，报价可能延迟。")
            }
            if command == "分红记录" || command == "资金流水" || digest {
                var sums: [String:Double] = [:]
                for flow in book.local.fundsLog ?? [] where flow.date <= today.iso && (!digest || flow.date >= firstDay) {
                    if command == "分红记录" && flow.kind != "分红" { continue }
                    let stock = flow.linkedStock.flatMap { book.company($0) }
                    let detail = [flow.account ?? LedgerAccount.legacy,stock?.name ?? "",stock?.code ?? "",flow.memo].joined(separator:" ")
                    guard term.isEmpty || detail.localizedCaseInsensitiveContains(term) else { continue }
                    sums[flow.currency,default:0] += flow.amount
                    if !digest { lines.append("\(flow.date) \(flow.kind) \(detail) \(flow.amount) \(flow.currency)") }
                }
                for key in sums.keys.sorted() { lines.append("本机流水净额 \(number(sums[key])) \(key)") }
            }
            if digest || ["查手记","对比观点","交易记录","交易理由","投资判断跟踪"].contains(command) {
                let trades = command == "交易记录" || command == "交易理由"
                let records = book.search(term,maskTrades:false).filter {
                    (command != "投资判断跟踪" || $0.layoFollowUpID != nil)
                        && (digest || $0.isTrade == trades) && $0.displayDate <= today.iso && (!digest || $0.displayDate >= firstDay)
                }.sorted { $0.displayDate > $1.displayDate }
                let fills = records.filter(\.isTrade)
                if !fills.isEmpty {
                    let buys = fills.filter { $0.type == "buy" }.count
                    lines.append("成交 \(fills.count) 笔 · 买入 \(buys) · 卖出 \(fills.count - buys)")
                    for account in Set(fills.map(\.tradingAccount)).sorted() {
                        let rows = fills.filter { $0.tradingAccount == account }
                        for currency in Set(rows.compactMap(\.priceCurrency)).sorted() {
                            let amounts = try rows.filter { $0.priceCurrency == currency }.map { try $0.amounts(currency:currency) }
                            let gross = amounts.reduce(0.0) { $0 + $1.gross }
                            let fees = amounts.reduce(0.0 as Double?) { Position.sum($0,$1.fee) }
                            lines.append("\(account) · 成交额 \(number(gross)) · 费用 \(number(fees)) \(currency)")
                        }
                    }
                }
                if records.count > 12 { lines.append("共 \(records.count) 条，以下为近期摘录") }
                result.links = Array(records.prefix(command == "对比观点" ? 2 : 12))
                if command == "对比观点" {
                    if result.links.count == 2 {
                        func statements(_ record: Record) -> [String] {
                            (record.body ?? "").components(separatedBy:CharacterSet(charactersIn:"。！？；\n"))
                                .compactMap { $0.nonempty }.filter { !["本人原文","引用原文","助手整理"].contains($0) }
                        }
                        let newer = statements(result.links[0]), older = statements(result.links[1])
                        for (label,parts) in [("两篇相同原句",newer.filter(older.contains)),("仅新篇出现",newer.filter { !older.contains($0) }),("仅旧篇出现",older.filter { !newer.contains($0) })] {
                            let excerpt = parts.prefix(4).map { String($0.prefix(140)) }.joined(separator:"；")
                            lines.append(label + " · " + (excerpt.nonempty ?? "无"))
                        }
                        lines.append("逐句比对，措辞变化不代表观点反转。")
                    } else { lines.append("至少需要两篇记录才能对比。") }
                }
                for r in result.links {
                    if let follow = r.layoFollowUpID {
                        if let task = book.task(follow) {
                            let state = task.done ? "已完成" : (task.deadline ?? Int64.max) < today.start ? "已过期" : "跟踪中"
                            lines.append("\(state) · \(task.title)")
                        } else { lines.append("关联待办已移除或尚未同步") }
                    }
                    lines.append(r.displayDate + " · " + r.headline + "\n" + String((r.body ?? "").prefix(240)))
                }
            }
        }
        if lines.count == 1 { lines.append("没有匹配项") }
        result.text = lines.joined(separator:"\n")
        return result
    }
}

extension AppStore {
    var studioOptions: StudioOptions { prefs.studio ?? StudioOptions() }
    func stopStudio(_ reason: String? = nil) {
        let spoken = spokenRequest
        if spoken == nil && !sendingText.isEmpty {
            if assistantInput.isEmpty { assistantInput = sendingText }
            else if reason != nil { failedText = sendingText }
        }
        sendingText = ""
        streamingText = ""
        studioProgress = ""
        studioRun = nil
        assistantJob?.cancel()
        assistantBusy = false
        spokenRequest = nil
        if let spoken {
            if let reason { spokenConversation?.fail(.request(spoken), reason: reason) }
        } else { studioFailure = reason }
    }
    func isolateStudio() {
        spokenConversation = nil
        failedText = ""
        studioGeneration = UUID()
        remoteCardIDs = []
        explicitRevision = false
        stopStudio()
    }
    var outboundCards: [AssistantCard] {
        guard studioOptions.provider != .local else { return [] }
        guard mayReauthorize, studioOptions.context || explicitRevision,
              Set(studio.cards.map(\.id)) == remoteCardIDs else { return [] }
        return studio.cards
    }
    var outgoingDialog: StudioDialog? {
        guard studioOptions.provider != .local, studio.audience == studioOptions.audience,
              !chatRequiresUnlock, !isLocked else { return nil }
        return studio.dialog
    }
    var revisionCards: [AssistantCard] {
        let followUp = studio.cards.count == 1 && studio.cards.first?.question != nil
        let link = followUp && studio.cards.first?.kind == .article && assistantInput.hasPrefix("https://")
        guard link || !AssistantCard.deniesWrite(assistantInput),
              (studioOptions.context || mayReauthorize) && (AssistantCard.revising(assistantInput) || explicitRevision || followUp),
              !studio.cards.isEmpty, Set(studio.cards.map(\.id)) == remoteCardIDs else { return [] }
        if let index = AssistantCard.targetIndex(assistantInput,count:studio.cards.count) {
            return studio.cards.indices.contains(index) ? [studio.cards[index]] : []
        }
        let named = studio.cards.filter { !$0.title.isEmpty && assistantInput.contains($0.title) }
        if !named.isEmpty { return named.count == 1 ? named : [] }
        if studio.cards.count > 1 && !["全部","所有","调换","调整顺序","重新排序","换序","重排","交换","调序"].contains(where:assistantInput.contains) {
            return studio.cards.filter(\.selected)
        }
        return studio.cards
    }
    var mayReauthorize: Bool {
        studio.audience != nil && studio.audience == studioOptions.audience && !studio.cards.isEmpty &&
            studioOptions.provider != .local && !chatRequiresUnlock
    }
    func authorizeRevision() {
        guard mayReauthorize else { return }
        configureStudio { $0.context = true }
        remoteCardIDs = Set(studio.cards.map(\.id))
        explicitRevision = true
    }
    func configureStudio(_ edit: (inout StudioOptions) -> Void) {
        var options = studioOptions
        let old = options.provider
        edit(&options)
        if old != options.provider {
            isolateStudio()
            var saved = options.savedContexts ?? [:]
            if old != .local { saved[old.rawValue] = studioOptions.context }
            options.savedContexts = saved
            options.context = options.provider != .local && saved[options.provider.rawValue] == true
            // Never reattach pre-switch cards, even when restoring the user's preference.
            options.audience = UUID()
        }
        if options.audience == nil { options.audience = UUID() }
        change { $0.studio = options }
    }
    func acceptCards(confirmedClears: [AssistantCard] = [], allowing duplicates:[UUID:TodoItem] = [:]) {
        guard !savingCards else { return }
        savingCards = true
        defer { savingCards = false }
        guard !assistantBusy, !chatRequiresUnlock else { return }
        let selected = studio.cards.filter(\.selected)
        let unlocked = !isLocked
        if selected.contains(where:{ $0.proposalGroup != nil }) {
            guard unlocked || !selected.contains(where:{ $0.kind.financial || $0.securityCard || $0.originalCompany != nil }),
                  studio.audience != nil, studio.audience == studioOptions.audience, studioOptions.provider != .local else {
                message = "会话授权已变化，请解锁并重新生成草稿。"
                return
            }
        }
        let receipt = studio.consumed == true ? nil : studio.image
        let today = day
        let ledger = Set(workspace.local.conversations?.applied ?? [])
        if selected.contains(where:{ ledger.contains($0.id) }) {
            message = "这些操作已有回执，没有再次写入。"
            return
        }
        let completed = Set(assistantSession.filter { $0.role == "receipt" }.compactMap(\.context))
        guard !selected.isEmpty, Set(selected.map(\.id)).count == selected.count,
              !selected.contains(where:{ completed.contains($0.id.uuidString) }) else { return }
        var remaining = studio.remaining
        remaining.cards = studio.cards.filter { !$0.selected }
        if !remaining.cards.isEmpty { remaining.audience = studio.audience }
        func action(_ card:AssistantCard) -> String {
            switch card.kind {
            case .edit,.amend,.revise,.directory,.strategy: return "修改"
            case .reopen,.promote,.duplicate: return card.kind.rawValue
            case .finish: return "完成"
            case .delete,.removeTrade: return "删除"
            default: return "添加"
            }
        }
        let receipts = selected.map { card in
            let detail = card.kind == .edit ? "待办 · " + (card["标题"].nonempty ?? card["原题"]) : card.confirmationText
            return AssistantMessage(role:"receipt",text:"已" + action(card) + " · " + detail,context:card.id.uuidString)
        }
        var history = Array((assistantSession + receipts).suffix(80))
        let keep = prefs.keepChat
        let summary = selected.map { $0.kind.rawValue }.joined(separator:"、")
        let operation = selected.count == 1 ? action(selected[0]) : "保存"
        let result = selected.count == 1 ? "已" + operation + (selected[0].kind.taskAction ? "待办" : selected[0].kind.rawValue) : "已保存 \(selected.count) 项"
        guard perform(result, { book in
            try AssistantCard.apply(selected,to:&book,on:today,unlocked:unlocked,receipt:receipt,confirmedClears:confirmedClears,allowing:duplicates,recordLink:{ cardID,key in
                if let i = history.lastIndex(where:{ $0.context == cardID.uuidString }) { history[i].linkedRecord = key }
            }) { cardID, rowID in
                if let index = history.lastIndex(where:{ $0.context == cardID.uuidString }) {
                    if selected.contains(where:{ $0.id == cardID && $0.kind == .promote }) {
                        history[index].linkedGroup = rowID
                        history[index].groupType = Directory.projects.rawValue
                    } else { history[index].linkedTaskID = rowID }
                }
            }
            for card in selected where card.proposalGroup != nil {
                guard let i = history.lastIndex(where:{ $0.context == card.id.uuidString }) else {
                    throw ChaoXiError.invalid("无法生成完整回执。")
                }
                if let key = history[i].linkedTaskID {
                    guard let row = book.task(key) else { throw ChaoXiError.invalid("待办回读失败。") }
                    history[i].text = "已" + action(card) + " · " + row.title
                } else if let key = history[i].linkedRecord {
                    guard let row = book.record(key:key) else { throw ChaoXiError.invalid("记录回读失败。") }
                    history[i].linkedStock = row.stockId
                } else if card.kind == .promote {
                    guard let id = history[i].linkedGroup, book.group(.projects,id:id) != nil else {
                        throw ChaoXiError.invalid("新项目回读失败。")
                    }
                } else if card.kind == .account || card.kind == .flow {
                    let account = card.kind == .flow ? card["账户"] : card["标题"]
                    guard book.ledgerAccounts.contains(account) else { throw ChaoXiError.invalid("账户回读失败。") }
                    history[i].linkedAccount = account
                } else if let dir = Directory(rawValue:card.kind == .directory ? card["类别"] : card.kind.rawValue) {
                    let saved = book.groups(dir).first { item in
                        if let original = card.originalGroup { return original.id == item.id }
                        return item.name == card["标题"]
                    }
                    guard let saved else { throw ChaoXiError.invalid("分类回读失败。") }
                    history[i].linkedGroup = saved.id
                    history[i].groupType = dir.rawValue
                } else if let company = card.originalCompany { history[i].linkedStock = company.id }
                else if card.kind == .company || card.kind == .etf {
                    history[i].linkedStock = book.allCompanies.first(where:{ $0.code == card["代码"] && $0.name == card["标题"] })?.id
                }
                let syncable = ![.account,.flow,.shortcut,.alias].contains(card.kind)
                history[i].storage = book.local.link?.enabled == true && syncable ? "本机已存 · 提交时待同步" : "本机已存"
            }
            if keep {
                book.local.identifyConversation(assistantID)
                let savedIDs = (book.local.conversations?.applied ?? []) + selected.filter { $0.proposalGroup != nil }.map(\.id)
                if !savedIDs.isEmpty { book.local.conversations?.applied = Array(savedIDs.suffix(2048)) }
                book.local.assistant = history
            }
            if keep && (remaining.parked != nil || !remaining.cards.isEmpty || remaining.hasMaterial) {
                if book.local.workInProgress == nil { book.local.workInProgress = [:] }
                book.local.workInProgress?["studio"] = try JSONEncoder().encode(remaining)
            } else { book.local.workInProgress?["studio"] = nil }
            if assistantInput.isEmpty { book.local.workInProgress?["assistant-text"] = nil }
            if keep {
                book.local.assistantLog = Array(([today.iso + " · 确认 " + summary] + (book.local.assistantLog ?? [])).prefix(80))
            }
        }) else {
            message = operation + "失败，草稿已保留。" + (message ?? "")
            return
        }
        studio = remaining
        priorCards = []
        assistantReply = nil
        report = LocalReport()
        remoteCardIDs.formIntersection(remaining.cards.map(\.id))
        assistantSession = history
        explicitRevision = false
    }
}

// One identity per microphone take. Late recognition, cancellation and
// interruption never submit an earlier take or overwrite newly typed text.
struct ConversationTake {
    enum Mode { case text, dictation, continuous, muted }
    var mode: Mode = .text
    private(set) var id = UUID()
    mutating func begin(live: Bool) {
        id = UUID()
        mode = live ? .continuous : .dictation
    }
    mutating func cancel(mute: Bool = false) {
        id = UUID()
        mode = mute ? .muted : .text
    }
    mutating func finish(_ token: UUID, draft: String, text: String, final: Bool, send: Bool) -> (draft:String, send:Bool)? {
        guard id == token, mode == .dictation || mode == .continuous else { return nil }
        let submit = mode == .continuous && send && text.nonempty != nil && draft.nonempty == nil && final
        cancel()
        return (draft + text,submit)
    }
}

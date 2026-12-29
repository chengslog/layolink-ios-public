#if STUDIO_SIMULATION
import Foundation

// Test target only. No Keychain, remote service, accounts or actual user archives.
@MainActor final class PlanSession {
    static let shared = PlanSession()
    var prompts: [String] = []
    var payload: String?
    var sentModel = ""
    func respond(_ prompt: String, model: String, instructions: String, progress: (String) -> Void = { _ in }) async throws -> String {
        precondition(instructions == AssistantCard.instructions)
        sentModel = model
        prompts.append(prompt)
        guard let payload else { throw URLError(.notConnectedToInternet) }
        return payload
    }
}
enum Secret {
    case modelKey
    func read() throws -> String { fatalError("Unexpected credential read") }
}
extension AppStore {
    func authorizeFunds(_ request: UUID) async -> Bool { false }
}

@main struct StudioFlow {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Studio-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let sample = try Snapshot.load(Data(contentsOf:URL(fileURLWithPath:"Resources/Preview.json")))
        let archive = LocalArchive(file:root.appendingPathComponent("preview.json"))
        let now = DayBoundary.date(try DayBoundary(iso:sample.day).start)
        let app = try AppStore(sample:sample,archive:archive,now:now)
        try verifyEntries(app.workspace,day:app.day)
        var sampleLayout = app.workspace
        sampleLayout.prepareLayoutSample(on: app.day)
        let monthly = sampleLayout.investmentReturn(period: 1, today: app.day)
        precondition((monthly.amount ?? 0) < 0 && monthly.values.count >= 2)
        precondition(Figures.cash(monthly.amount, signed: true).hasPrefix("−¥"))
        precondition(sampleLayout.todayPreview(on: app.day).contains { $0.id == "evening" && !$0.rows.isEmpty })
        precondition(sampleLayout.task("todo-0")?.deadline == app.day.adding(-1))
        precondition(app.workspace.sample.feeds.asOf == nil)
        print("PASS   Isolated scene uses genuine monthly calculation, signed currency and timed task groups")
        let model = PlanSession.shared
        app.assistantOpen = true
        app.voicePhase = .typing
        app.configureStudio { $0.provider = .plan }
        model.payload = #"{"reply":"核对","cards":[{"类型":"待办","标题":"合成回访"},{"类型":"手记","标题":"合成摘要","正文":"观察现有情况"}]}"#
        app.assistantInput = "添加待办和手记"
        app.submitStudio(include:false)
        await app.assistantJob?.value
        precondition(!app.assistantBusy && app.studio.cards.count == 2 && app.studio.cards.allSatisfy { !$0.selected })
        precondition(!app.workspace.allTasks.contains { $0.title == "合成回访" })
        app.studio.cards[0].selected = true
        app.configureStudio { $0.context = true }
        model.payload = #"{"reply":"已修改","cards":[{"类型":"待办","标题":"合成回访","备注":"改为下午"},{"类型":"手记","标题":"合成摘要","正文":"观察现有情况"}]}"#
        app.assistantInput = "改为下午"
        app.submitStudio(include:false)
        await app.assistantJob?.value
        precondition(model.prompts.count == 2 && model.prompts[1].contains("合成回访"))
        precondition(app.studio.cards[0].selected && app.priorCards[0]["备注"].isEmpty)
        app.studio.cards[1].selected = true
        app.acceptCards()
        let next = try AppStore(sample:sample,archive:archive,now:now)
        precondition(next.workspace.allTasks.contains { $0.title == "合成回访" && $0.notes == "改为下午" })
        precondition(next.workspace.allRecords.contains { $0.title == "合成摘要" })
        app.restoreLast()
        precondition(!app.workspace.allRecords.contains { $0.title == "合成摘要" })
        app.assistantOpen = true
        app.voicePhase = .typing
        app.assistantInput = "每日简报"
        app.submitStudio(include:false)
        await app.assistantJob?.value
        precondition(model.prompts.count == 2 && app.report.text.contains("待办"))
        model.payload = nil
        app.assistantInput = "添加离线草稿"
        app.submitStudio(include:false)
        await app.assistantJob?.value
        let reopened = try AppStore(sample:sample,archive:archive,now:now)
        precondition(model.prompts.count == 3 && reopened.assistantInput == "添加离线草稿")
        reopened.assistantOpen = true
        reopened.voicePhase = .typing
        reopened.configureStudio { $0.provider = .local }
        reopened.assistantInput = "记录现金分红"
        reopened.submitStudio(include:false)
        await reopened.assistantJob?.value
        precondition(reopened.studio.cards.first?.kind == .flow && reopened.studio.cards.first?.selected == false)
        reopened.assistantInput = "添加合成待办"
        reopened.submitStudio(include:false)
        await reopened.assistantJob?.value
        precondition(reopened.studio.cards.first?.kind == .task && reopened.studio.cards.first?.selected == true)
        let phrase = "明天要参加图书馆的旁听活动"
        reopened.assistantInput = phrase
        reopened.submitStudio(include:false)
        await reopened.assistantJob?.value
        precondition(reopened.studio.cards.first?["标题"] == "参加图书馆的旁听活动")
        precondition(!reopened.assistantBusy && reopened.studio.cards.first?.selected == true)
        reopened.configureStudio { $0.provider = .compatible }
        reopened.assistantInput = "未配置的备用接口"
        reopened.submitStudio(include:false)
        await reopened.assistantJob?.value
        precondition(reopened.assistantInput == "未配置的备用接口" && model.prompts.count == 3)
        reopened.configureStudio { $0.provider = .plan }
        reopened.assistantInput = "请介绍图书馆"
        reopened.submitStudio(include:false)
        await reopened.assistantJob?.value
        precondition(!reopened.assistantBusy && reopened.studioFailure != nil && reopened.assistantInput == "请介绍图书馆")
        model.payload = #"{"reply":"核对","cards":[]}"#
        reopened.submitStudio(include:false)
        reopened.stopStudio("停止")
        await reopened.assistantJob?.value
        precondition(!reopened.assistantBusy && reopened.assistantInput == "请介绍图书馆")
        reopened.assistantInput = phrase
        reopened.submitStudio(include:false)
        await reopened.assistantJob?.value
        let proposed = reopened.studio.cards
        precondition(proposed.count == 1 && proposed[0].kind == .task && proposed[0].selected)
        precondition(proposed[0]["计划"] == DayBoundary.iso(DayBoundary.date(reopened.day.next)))
        precondition(!reopened.workspace.allTasks.contains { $0.title == proposed[0].title })
        reopened.acceptCards()
        precondition(reopened.workspace.allTasks.filter { $0.title == proposed[0].title }.count == 1)
        app.clearStudio()
        app.assistantOpen = true
        app.voicePhase = .typing
        app.configureStudio { $0.provider = .plan }
        app.configureStudio { $0.context = true }
        func send(_ text:String,_ cards:[[String:String]]) async throws {
            model.payload = String(decoding:try JSONSerialization.data(withJSONObject:["reply":"ok","cards":cards]),as:UTF8.self)
            app.assistantInput = text
            app.submitStudio(include:false)
            await app.assistantJob?.value
        }
        let a = ["类型":"待办","标题":"A"], b = ["类型":"待办","标题":"B"]
        try await send("添加 A B",[a,b])
        app.studio.cards[0].selected = true
        try await send("调换顺序",[b,a])
        precondition(app.studio.cards.filter(\.selected).map(\.title) == ["A"])
        let aID = app.studio.cards[1].id
        precondition(model.prompts.last!.contains(aID.uuidString))
        try await send("调换顺序",[a,a,b])
        precondition(app.studio.cards.allSatisfy { !$0.selected })
        precondition(app.studio.cards.map(\.title) == ["B","A"] && Set(app.studio.cards.map(\.id)).count == 2)
        try await send("添加 A B",[a,b])
        app.studio.cards[0].selected = true
        let id = app.studio.cards[0].id
        try await send("调换顺序",[b,a])
        precondition(app.studio.cards[1].id == id && app.studio.cards[1].selected)
        try await send("资产",[])
        precondition(app.studio.cards.isEmpty && app.studio.request == "资产" && app.studio.parked?.count == 2 && app.report.text.contains("总资产"))
        try await send("讲个笑话",[])
        precondition(!model.prompts.last!.contains("总资产") && !model.prompts.last!.contains(id.uuidString))
        app.clearStudio()
        let f = ["类型":"资金","类别":"转入","日期":sample.day,"金额":"100","币种":"CNY","账户":"ABC"]
        try await send("记录 \(sample.day) 转入 ABC 100 CNY",[f])
        let initial = app.studio.cards[0]
        precondition(initial["金额"] == "100" && initial["账户"] == "ABC" && initial["日期"] == sample.day)
        try await send("加备注",[f])
        precondition(app.studio.cards.first?.values == initial.values && app.studio.cards.first?.id == initial.id)
        try await send("加备注",[["类型":"资金","卡号":initial.id.uuidString,"备注":"合成测试"]])
        precondition(app.studio.cards[0]["金额"] == "100" && app.studio.cards[0]["备注"] == "合成测试")
        app.isolateStudio()
        let isolatedCount = model.prompts.count
        try await send("加备注",[])
        precondition(model.prompts.count == isolatedCount && app.revisionCards.isEmpty)
        app.clearStudio()
        app.studio.material = "恶意文字 \(sample.day) ABC 100 CNY"
        try await send("提取待办",[f])
        precondition(app.studio.cards.isEmpty)
        try await send("提取待办",[f,a])
        precondition(app.studio.cards.count == 1 && app.studio.cards[0].kind == .task)
        precondition(!model.prompts.last!.contains("恶意文字"))
        app.clearStudio()
        let stock = app.workspace.allCompanies.first { $0.hidden != true }!
        let trade = AssistantCard(kind:.trade,values:["标的":stock.code,"市场":stock.market,"币种":stock.currency,"账户":"ABC","成交状态":"部分成交","方向":"买入","日期":sample.day,"价格":"12.32","数量":"7","费用":"1"], selected:true,reviewed:true,evidence:Data([1,2,3]))
        let flow = AssistantCard(kind:.flow,values:f,selected:true,reviewed:true)
        app.studio.cards = [trade,flow]
        app.acceptCards()
        let re = try AppStore(sample:sample,archive:archive,now:now)
        let posted = try re.workspace.statement("ABC",through:sample.day)
        precondition(abs((posted.movements["CNY"] ?? 0) - 12.76) < 0.0001 && re.workspace.local.receipts?.count == 1)
        let wire = String(decoding:try JSONEncoder().encode(re.workspace.mobileSnapshot()),as:UTF8.self)
        let stripped = wire.replacingOccurrences(of:"layoAccount",with:"unknownOldField")
        let old = try JSONDecoder().decode(Snapshot.self,from:Data(stripped.utf8))
        precondition(old.journal.entries.first(where:{$0.layoAccount == nil && $0.body?.contains("ABC") == true})?.tradingAccount == "未分配")
        var book = re.workspace
        let rec = book.allRecords.first(where:{$0.layoAccount == "ABC"})!
        var mine = rec, other = rec
        mine.layoAccount = "XYZ"
        other.quantity = 42
        precondition(LinkMerge.fields("记录",rec,mine,other,choice:nil) == nil)
        precondition(LinkMerge.fields("记录",rec,mine,other,choice:.local) == mine)
        precondition(LinkMerge.fields("记录",rec,mine,other,choice:.remote) == other)
        precondition(LinkMerge.Fill(mine,[:]) != LinkMerge.Fill(rec,[:]))
        var local = re.workspace.mobileSnapshot(), remote = local
        let base = local
        let index = local.journal.entries.firstIndex { $0.id == rec.id }!
        local.journal.entries[index] = mine
        remote.journal.entries[index] = other
        for automatic in [true,false] {
            var merge = Reconcile(automatic:automatic)
            _ = merge.merge(base,local,remote)
            let conflict = merge.conflicts.first { $0.id == "记录|" + rec.id }!
            precondition(conflict.containsTrade && conflict.local.contains("XYZ") && conflict.remote.contains("ABC") && conflict.remote.contains("42"))
            for answer in [Reconcile.Choice.local,.remote] {
                var selected = Reconcile(answers:[conflict.id:answer],automatic:automatic)
                let result = selected.merge(base,local,remote)
                precondition(selected.conflicts.isEmpty && result.journal.entries.first { $0.id == rec.id } == (answer == .local ? mine : other))
            }
        }
        mine = rec
        mine.layoFillID = "F123"
        precondition(LinkMerge.fields("记录",rec,mine,other,choice:nil) == nil)
        precondition(LinkMerge.Fill(mine,[:]) != LinkMerge.Fill(rec,[:]))
        var second = trade
        second["账户"] = "XYZ"
        second.reviewed = true
        try AssistantCard.apply([second],to:&book,on:app.day,unlocked:true)
        precondition(book.local.receipts?.count == 1 && book.local.receiptKeys?.count == 2)
        var delete = AssistantCard.deletion(rec,stock:stock)
        delete.selected = true
        delete.reviewed = true
        try AssistantCard.apply([delete],to:&book,on:app.day,unlocked:true)
        book.local.recycle = []
        precondition(book.local.receipts?.count == 1 && book.local.receiptKeys?.count == 1)
        let remaining = book.allRecords.first { $0.layoAccount == "XYZ" }!
        try book.removeRecord(remaining.key)
        precondition(book.local.receipts?.count == 1)
        book.local.recycle = []
        precondition(book.local.receipts?.isEmpty == true && book.local.receiptKeys?.isEmpty == true)
        let trash = LocalArchive(file:root.appendingPathComponent("trash.json"))
        try trash.save(book.local)
        let clean = try trash.open(sample:sample,day:app.day)
        precondition(clean.local.receipts?.isEmpty == true && clean.local.receiptKeys?.isEmpty == true)
        app.restoreLast()
        let undone = try AppStore(sample:sample,archive:archive,now:now)
        let reversal = try undone.workspace.statement("ABC",through:sample.day)
        precondition(reversal.movements.isEmpty && (undone.workspace.local.receipts ?? [:]).isEmpty)
        let dividend = ["类型":"资金","类别":"分红","标的":stock.code,"账户":"ABC","日期":sample.day,"币种":"CNY","金额":"99"]
        app.clearStudio()
        app.studio.material = "ABC \(stock.code) \(sample.day) 税前 99 CNY"
        try await send("记录分红",[dividend])
        precondition(app.studio.cards.isEmpty)
        app.studio.material += " 税后到账 88 CNY"
        try await send("记录分红",[dividend])
        precondition(app.studio.cards.isEmpty)
        var net = dividend
        net["金额"] = "88"
        try await send("记录分红",[net])
        var cash = app.studio.cards[0]
        cash.selected = true
        cash.reviewed = true
        try AssistantCard.apply([cash],to:&book,on:app.day,unlocked:true)
        precondition(book.local.fundsLog?.first?.amount == 88)
        cash["金额"] = "99"
        cash.reviewed = true
        let boundary = book.local
        do {
            try AssistantCard.apply([cash],to:&book,on:app.day,unlocked:true)
            preconditionFailure("edited gross posted")
        } catch { precondition(book.local == boundary) }
        precondition(wire.contains("layoAccount") && !wire.contains("fundsLog") && !wire.contains("receipts"))
        let roundTrip = try JSONDecoder().decode(Snapshot.self,from:Data(wire.utf8))
        precondition(roundTrip.journal.entries.first { $0.id == rec.id }?.layoAccount == "ABC")
        do {
            try old.validateConcurrentChanges(base:roundTrip,local:roundTrip,remote:old)
            preconditionFailure("old peer discarded the account")
        } catch {}
        app.clearStudio()
        app.studio.material = "ABC \(stock.code) \(sample.day) 预计到账 99 CNY"
        try await send("记录分红",[dividend])
        precondition(app.studio.cards.isEmpty)
        app.studio.material = "ABC \(stock.code) \(sample.day) 税后 99 USD"
        try await send("记录分红",[dividend])
        precondition(app.studio.cards.isEmpty)
        app.studio.material = "ABC \(stock.code) \(sample.day) 税前 99 CNY\nDEF \(stock.code) \(sample.day) 到账 99 CNY"
        try await send("记录分红",[dividend])
        precondition(app.studio.cards.isEmpty)
        app.clearStudio()
        try await send("添加 A B",[a,b])
        app.studio.cards[0].selected = true
        let token = app.studio.cards[0].id.uuidString
        try await send("调换顺序",[["类型":"待办","标题":"B","卡号":token],["类型":"待办","标题":"A","卡号":token]])
        precondition(app.studio.cards.allSatisfy { !$0.selected })
        try await send("改为下午",[["类型":"待办","标题":"新卡"]])
        precondition(app.studio.cards.map(\.title) == ["A","B"] && app.studio.cards.allSatisfy { !$0.selected })
        try await send("查看我的资产",[])
        let count = model.prompts.count
        precondition(app.report.text.contains("总资产"))
        try await send("修改这条",[])
        precondition(model.prompts.count == count + 1 && !model.prompts.last!.contains("总资产"))
        app.clearStudio()
        app.studio.material = "外部文章"
        try await send("提取数据与风险",[a,f])
        precondition(app.studio.cards.isEmpty)
        try await send("添加待办并记录交易",[a,["类型":"交易","标的":stock.code,"日期":sample.day,"数量":"7","方向":"买入","价格":"12.32","费用":"1","成交状态":"已成交","账户":"ABC","市场":stock.market,"币种":stock.currency]])
        precondition(app.studio.cards.count == 2 && app.studio.cards.allSatisfy { !$0.selected })
        app.clearStudio()
        app.studio.material = "ABC \(stock.market) \(stock.code) \(sample.day) \(stock.currency) 买入 已成交 数量 7 股 价格 12.32 费用 1"
        try await send("记录已成交交易",[["类型":"交易","标的":stock.code,"日期":sample.day,"数量":"7","方向":"买入","价格":"12.32","费用":"1","成交状态":"已成交","账户":"ABC","市场":stock.market,"币种":stock.currency]])
        let fill = app.studio.cards[0]
        precondition(fill["数量"] == "7" && fill["价格"] == "12.32" && fill["费用"] == "1" && !fill.reviewed && !fill.selected)
        try await send("加备注",[["类型":"交易","卡号":fill.id.uuidString,"理由":"等待核对"]])
        precondition(app.studio.cards[0]["数量"] == "7" && app.studio.cards[0]["账户"] == "ABC")
        for phrase in ["未实际到账 99 CNY","预计净到账 99 CNY","预计到账 99 CNY","税后 99 CNY 尚未发放",
                       "预计 实际到账 99 CNY","税后 99 CNY，实收 88 CNY","税后到账 99 CNY，净到账 88 CNY",
                       "预 计，净到账 99 CNY","净到账 99 CNY？","净到账 99 CNY 尚未入账","净到账 99 CNY 仍在处理中","税后 99 CNY"] {
            app.clearStudio()
            app.studio.material = "ABC \(stock.code) \(sample.day) " + phrase
            try await send("记录分红",[dividend])
            precondition(app.studio.cards.isEmpty,phrase)
        }
        for phrase in ["税后到账 99 CNY","税前 110 净到账 99 CNY"] {
            app.clearStudio()
            app.studio.material = "ABC \(stock.code) \(sample.day) " + phrase
            try await send("记录分红",[dividend])
            var original = app.studio.cards[0]
            original.selected = true
            original.reviewed = true
            var working = app.workspace
            try AssistantCard.apply([original],to:&working,on:app.day,unlocked:true)
            precondition(working.local.fundsLog?.first?.amount == 99)
            for (key,value) in [("账户","XYZ"),("金额","98"),("币种","USD"),("日期","2020-01-01"),("类别","利息")] {
                var changed = original
                changed[key] = value
                changed.reviewed = true
                var copy = app.workspace
                do {
                    try AssistantCard.apply([changed],to:&copy,on:app.day,unlocked:true)
                    preconditionFailure("edited proof accepted: " + key)
                } catch { precondition(copy.local == app.workspace.local) }
            }
        }
        for text in ["不要创建待办","禁止添加待办","不要生成待办","不要保存为手记","不需要添加任务","请勿新建任务","引用“添加待办”"] {
            app.clearStudio()
            try await send(text,[a,["类型":"手记","标题":"风险"]])
            precondition(app.studio.cards.isEmpty,text)
        }
        app.clearStudio()
        let naturalCount = model.prompts.count
        try await send("我的账户还有多少钱",[])
        precondition(model.prompts.count == naturalCount && !app.report.text.isEmpty)
        app.clearStudio()
        try await send("添加 A B",[a,b])
        let prior = app.studio.cards
        precondition(prior.count == 2 && prior.allSatisfy { $0["计划"] == app.day.iso },
                     "New drafts inherit Today before any revision")
        try await send("改为下午",[a,b,["类型":"待办","标题":"未授权新增"]])
        precondition(app.studio.cards.map(\.id) == prior.map(\.id))
        try await send("全部改为下午",[a,b,["类型":"待办","标题":"未授权新增"]])
        precondition(app.studio.cards.map(\.id) == prior.map(\.id))
        let nextDay = DayBoundary.iso(DayBoundary.date(app.day.next))
        let untouched = app.studio.cards[0]
        try await send("把第二项改到明天",[
            ["类型":"待办","标题":"A","卡号":prior[0].id.uuidString,"计划":nextDay],
            ["类型":"待办","标题":"B","卡号":prior[1].id.uuidString,"计划":nextDay,"项目":"越界","备注":"越界"],
            ["类型":"待办","标题":"C"]])
        precondition(!model.prompts.last!.contains(prior[0].id.uuidString) && model.prompts.last!.contains(prior[1].id.uuidString))
        precondition(app.studio.cards.count == 2 && app.studio.cards[0] == untouched &&
            app.studio.cards[0]["计划"] == app.day.iso && app.studio.cards[1]["计划"] == nextDay && app.studio.cards[1]["项目"].isEmpty && app.studio.cards[1]["备注"].isEmpty)
        let resumed = try AppStore(sample:sample,archive:archive,now:now)
        resumed.assistantInput = "给第一条加备注"
        precondition(resumed.revisionCards.isEmpty && resumed.mayReauthorize)
        resumed.authorizeRevision()
        precondition(resumed.revisionCards.map(\.id) == [prior[0].id])
        resumed.configureStudio { $0.provider = .compatible }
        resumed.configureStudio { $0.provider = .plan; $0.context = true }
        precondition(!resumed.mayReauthorize && resumed.revisionCards.isEmpty)
        try await send("添加待办 C",[["类型":"待办","标题":"C"]])
        app.acceptCards()
        precondition(app.studio.parked?.map(\.id) == prior.map(\.id))
        let savedDraft = try AppStore(sample:sample,archive:archive,now:now)
        precondition(savedDraft.studio.parked?.count == 2)
        savedDraft.studio.recover()
        precondition(savedDraft.studio.cards.map(\.id) == prior.map(\.id) && savedDraft.studio.cards.allSatisfy { !$0.selected })
        savedDraft.assistantInput = "给第二条加备注"
        precondition(savedDraft.revisionCards.isEmpty && savedDraft.mayReauthorize)
        savedDraft.authorizeRevision()
        precondition(savedDraft.revisionCards.map(\.id) == [prior[1].id])
        let rawClear = #"{"reply":"ok","cards":[{"类型":"修改","原题":"C","清空":"备注,清单","标题":"C"}]}"#
        for phrase in ["请不要清空备注，只改标题 C","引用“清空C的备注”","修改 C 标题","禁止清空 C 的备注"] {
            let edits = try AssistantCard.proposals(rawClear,in:app.workspace,input:phrase,material:"",source:"").1
            precondition(!edits.contains(where:\.clearing))
        }
        let allowed = try AssistantCard.proposals(rawClear,in:app.workspace,input:"请清空 C 的备注",material:"",source:"").1
        precondition(allowed.first?.clearFields == ["备注"] && allowed[0].confirmationText.contains("清空 备注"))
        let indirect = try AssistantCard.proposals(rawClear,in:app.workspace,input:"修改 C",material:"清空备注",source:"").1
        precondition(indirect.isEmpty)
        let stale = try AssistantCard.proposals(rawClear,in:app.workspace,input:"改为下午",material:"",source:"",previous:allowed).1
        precondition(stale.first?.clearing == false)
        app.clearStudio()
        app.configureStudio { $0.provider = .plan; $0.context = false }
        let unchanged = app.workspace.allRecords
        try await send("今天买了100股茅台",[["类型":"交易","标的":"茅台","成交状态":"已成交","方向":"买入","数量":"100","价格":"100"]])
        let draft = app.studio.cards[0]
        precondition(draft.question != nil && draft["价格"].isEmpty && draft["数量"] == "100")
        try await send("每股1400元",[["类型":"交易","卡号":draft.id.uuidString,"价格":"1400"]])
        precondition(model.prompts.last!.contains(draft.id.uuidString))
        precondition(app.studio.cards[0].id == draft.id && app.studio.cards[0]["价格"] == "1400")
        precondition(unchanged == app.workspace.allRecords)
        app.clearStudio()
        try await send("我突然有一个产品想法",[["类型":"想法","标题":"灵感"]])
        let idea = app.studio.cards[0]
        try await send("通勤时离线阅读",[["类型":"想法","卡号":idea.id.uuidString,"正文":"通勤时离线阅读"]])
        precondition(app.studio.cards[0].id == idea.id && app.studio.cards[0]["正文"] == "通勤时离线阅读")
        precondition(unchanged == app.workspace.allRecords)
        app.clearStudio()
        app.revealFigures()
        try await send("添加沪深300ETF",[["类型":"ETF","标题":"沪深300ETF","代码":"510333","候选":"假产品|510333"]])
        let firstQuery = app.studio.cards[0]
        precondition(firstQuery["代码"].isEmpty && firstQuery.chosen == nil)
        await app.verifyListing(firstQuery) { _ in throw URLError(.notConnectedToInternet) }
        precondition(app.studio.cards.first?.id == firstQuery.id && app.studio.cards.first?.chosen == nil)
        app.studio.cards[0].prepareSecurity(name:"沪深300ETF",code:"510302")
        let retry = app.studio.cards[0]
        let listing = SecurityMatch(name:"沪深300ETF合成",code:"510302",exchange:"上交所",market:"A股",currency:"CNY",etf:true)
        await app.verifyListing(retry) { term in
            precondition(term == "510302")
            return [listing]
        }
        precondition(app.studio.cards[0].candidates?.count == 1 && !app.studio.cards[0].validSelection)
        let recovered = app.studio.cards[0]
        await app.verifyListing(recovered) { _ in
            app.studio.cards[0].prepareSecurity(name:"新查询",code:"")
            return [listing]
        }
        precondition(app.studio.cards[0].candidates == nil && app.studio.cards[0].searchTerm == "新查询")
        precondition(unchanged == app.workspace.allRecords)
        let daily = try AppStore(sample:sample,archive:LocalArchive(file:root.appendingPathComponent("daily.json")),now:now)
        daily.testClock = now
        daily.assistantOpen = true
        daily.voicePhase = .typing
        daily.configureStudio { $0.provider = .plan }
        func request(_ input:String, _ output:String) async {
            model.payload = output
            daily.assistantInput = input
            daily.submitStudio(include:false)
            await daily.assistantJob?.value
            precondition(!daily.assistantBusy && daily.studioFailure == nil)
        }
        let probe = try AppStore(sample:sample,archive:LocalArchive(file:root.appendingPathComponent("fixes.json")),now:now)
        probe.testClock = now
        probe.assistantOpen = true
        probe.configureStudio { $0.provider = .plan; $0.model = "chosen-from-directory" }
        let baseTasks = probe.workspace.allTasks.count
        let calls = model.prompts.count
        probe.assistantInput = "明天下午到图书馆"
        probe.submitStudio(include:false)
        precondition(probe.assistantInput.isEmpty && probe.sendingText == "明天下午到图书馆")
        probe.assistantInput = "下一句"
        await probe.assistantJob?.value
        precondition(model.prompts.count == calls && probe.assistantInput == "下一句")
        precondition(probe.workspace.allTasks.count == baseTasks && probe.studio.cards.first?.title == "下午到图书馆")
        let tomorrow = DayBoundary.iso(DayBoundary.date(probe.day.next))
        precondition(probe.studio.cards.first?["计划"] == tomorrow && probe.assistantReply?.reply != probe.studio.request)
        probe.acceptCards()
        probe.acceptCards()
        precondition(probe.workspace.allTasks.count == baseTasks + 1 && probe.assistantInput == "下一句")
        var duplicate = AssistantCard(kind:.task,values:["标题":"下午到图书馆","计划":tomorrow])
        duplicate.selected = true
        let conflict = duplicate.duplicate(in:probe.workspace,day:probe.day)!
        var changed = duplicate
        changed["计划"] = probe.day.iso
        precondition(changed.duplicate(in:probe.workspace,day:probe.day) == nil)
        changed["计划"] = tomorrow
        changed["标题"] = "上午到图书馆"
        precondition(changed.duplicate(in:probe.workspace,day:probe.day) == nil)
        var own = AssistantCard(kind:.edit,values:["原题":conflict.row.title,"备注":"借书"])
        own.target = conflict.row
        precondition(own.duplicate(in:probe.workspace,day:probe.day) == nil)
        var finished = probe.workspace
        finished.toggle(conflict.row.id,now:now)
        precondition(duplicate.duplicate(in:finished,day:probe.day) == nil)
        probe.studio.cards = [duplicate]
        probe.acceptCards()
        precondition(probe.studio.cards == [duplicate] && probe.message?.contains("添加失败") == true)
        probe.acceptCards(allowing:[duplicate.id:conflict.row])
        precondition(probe.workspace.allTasks.count == baseTasks + 2 && probe.studio.cards.isEmpty)
        probe.message = nil
        model.payload = "欢迎阅读。"
        probe.assistantInput = "图书馆怎么走？"
        probe.submitStudio(include:false)
        probe.assistantInput = "新输入"
        await probe.assistantJob?.value
        precondition(probe.assistantInput == "新输入" && probe.studio.cards.isEmpty && model.sentModel == "chosen-from-directory")
        let persisted = try AppStore(sample:sample,archive:LocalArchive(file:root.appendingPathComponent("fixes.json")),now:now)
        precondition(persisted.studioOptions.model == "chosen-from-directory")
        probe.configureStudio { $0.model = "" }
        model.payload = nil
        probe.submitStudio(include:false)
        probe.assistantInput = "保留新句"
        await probe.assistantJob?.value
        precondition(probe.assistantInput == "保留新句" && probe.failedText == "新输入" && model.sentModel.isEmpty)
        let catalog = try StudioProvider.catalog(["models":[["slug":"a","visibility":"list","display_name":"A"],["slug":"hidden","visibility":"hide"],["slug":"b","visibility":"list"]]])
        precondition(catalog.map { $0.0 } == ["a","b"])
        for choice in ["","b"] {
            let req = try StudioProvider.responses("test",instructions:"test",model:choice,list:catalog,access:"test")
            let fields = try JSONSerialization.jsonObject(with:req.httpBody!) as! [String:Any]
            precondition(fields["model"] as? String == (choice.isEmpty ? "a" : "b"))
        }
        var stream = PlanProtocol.Stream()
        for part in ["{\"rep","ly\":\"你好","，图书馆\",\"cards\":[{\"类型\":\"待办\"}]}"] {
            let data = try JSONSerialization.data(withJSONObject:["type":"response.output_text.delta","delta":part])
            _ = try stream.consume("data: " + String(decoding:data,as:UTF8.self))
            precondition(!stream.visibleText.contains("{") && !stream.visibleText.contains("cards"))
        }
        precondition(stream.visibleText == "你好，图书馆")
        var compatibleStream = StudioProvider.ChatStream()
        _ = try compatibleStream.consume(#"data: {"choices":[{"delta":{"content":"你好"}}]}"#)
        _ = try compatibleStream.consume(#"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#)
        let finalText = try compatibleStream.consume("data: [DONE]")
        precondition(finalText == "你好")
        var incomplete = StudioProvider.ChatStream()
        do { _ = try incomplete.consume("data: [DONE]"); preconditionFailure("accepted incomplete response") } catch {}
        let originalTask = probe.workspace.allTasks.first { $0.id == conflict.row.id }!
        var edit = AssistantCard(kind:.edit,values:["原题":originalTask.title,"标题":"上午到阅览室"])
        edit.selected = true
        edit.reviewed = true
        edit.target = originalTask
        probe.studio.cards = [edit]
        probe.acceptCards()
        precondition(probe.workspace.task(originalTask.id)?.title == "上午到阅览室")
        precondition(probe.assistantSession.last?.text.hasPrefix("已修改 · 待办") == true)
        edit.id = UUID()
        probe.studio.cards = [edit]
        probe.acceptCards()
        precondition(probe.message?.contains("修改失败") == true && probe.studio.cards == [edit])
        print("PASS 47 chat completions SSE, saved edit identity, stale update failure")
        print("PASS 47 dates, periods, self, completion, duplicate override, retry, no reentry, editing during send, model and stream")
        let dailyPhrase = "今天下午去图书馆"
        let dailyCount = daily.workspace.allTasks.count
        await request(dailyPhrase,dailyPhrase + "。")
        precondition(daily.studio.cards.count == 1 && daily.studio.cards[0].title == "下午去图书馆")
        precondition(daily.studio.cards[0]["计划"] == daily.day.iso && daily.studio.cards[0]["提醒"].isEmpty)
        daily.studio.cards[0]["标题"] = "下午去图书馆还书"
        let edited = daily.studio.cards
        for raw in [#"{"reply":"已整理为待办草稿","cards":[]}"#,#"{"reply":"已经添加","cards":[{"类型":"待办","标题":"去图书馆","计划":"2039-01-01"}]}"#] {
            await request(dailyPhrase,raw)
            precondition(daily.studio.cards == edited && daily.studio.parked == nil && daily.workspace.allTasks.count == dailyCount)
        }
        daily.acceptCards()
        daily.acceptCards()
        precondition(daily.workspace.allTasks.count == dailyCount + 1 && daily.assistantSession.filter { $0.role == "receipt" }.count == 1)
        for text in ["今天下午去图书馆吗？","今天下午不去图书馆","明天去哪里","今天去了图书馆","今天下午去图书馆怎么走","下午去公园如何","今天的天气"] {
            await request(text,#"{"reply":"已整理为待办草稿","cards":[{"类型":"待办","标题":"误判"}]}"#)
            precondition(daily.studio.cards.isEmpty && daily.assistantReply?.reply.contains("已整理") == false,text)
        }
        await request("你好","你好！")
        precondition(daily.assistantReply?.reply == "你好！" && daily.studio.cards.isEmpty)
        await request("后天上午提交报告",#"{"reply":"收到","cards":[]}"#)
        precondition(daily.studio.cards.first?.title == "上午提交报告" && daily.studio.cards.first?["计划"] == DayBoundary.iso(DayBoundary.date(daily.day.tomorrowEnd)))
        await request("请介绍待办草稿","待办草稿是尚未确认的内容。")
        precondition(daily.studio.cards.isEmpty && daily.assistantReply?.reply == "待办草稿是尚未确认的内容。")
        await request("今天下午三点去取件",#"{"reply":"已添加","cards":[{"类型":"待办","提醒":null}]}"#)
        precondition(daily.studio.cards.first?.title == "下午三点去取件" && daily.studio.cards.first?["计划"] == daily.day.iso)
        await request("明天09:30开会","收到")
        precondition(daily.studio.cards.first?.title == "09:30开会")
        daily.configureStudio { $0.provider = .local }
        await request("你好","")
        precondition(daily.studio.cards.isEmpty && daily.workspace.allTasks.count == dailyCount+1)
        daily.configureStudio { $0.provider = .plan }
        let originalAudience = daily.studioOptions.audience
        daily.configureStudio { $0.model = "task-model"; $0.context = true }
        daily.change { $0.endpoint = "https://example.invalid/v1"; $0.chatModel = "text-model"; $0.useSearch = true }
        daily.configureStudio { $0.provider = .compatible }
        precondition(!daily.studioOptions.context && daily.studioOptions.model == "task-model")
        daily.configureStudio { $0.provider = .local }
        precondition(!daily.studioOptions.context && daily.revisionCards.isEmpty && daily.prefs.chatModel == "text-model")
        daily.configureStudio { $0.provider = .plan }
        precondition(daily.studioOptions.context && daily.studioOptions.audience != originalAudience && !daily.mayReauthorize)
        let restored = try AppStore(sample:sample,archive:LocalArchive(file:root.appendingPathComponent("daily.json")),now:now)
        precondition(restored.studioOptions.provider == .plan && restored.studioOptions.context &&
            restored.studioOptions.model == "task-model" && restored.prefs.chatModel == "text-model" && restored.prefs.useSearch)
        restored.configureStudio { $0.provider = .compatible }
        precondition(!restored.studioOptions.context && restored.prefs.endpoint == "https://example.invalid/v1")
        print("PASS   Service configuration survives switching and reopen, with fresh original-card consent")
        print("PASS   Daily raw reply, empty and incorrect cards, repeat edit, one receipt, non-actions and day boundaries")
        print("PASS   Offline listing retry, exact query, stale lookup and consent gate (simulated)")
        print("PASS   Plus simulated price and idea follow-up without business writes")
        print("PASS   Affirmative intent, scoped revisions, reauthorization, parked batches and bound net dividends")
        print("PASS   Audit reorder, scope, privacy, evidence, sync conflicts, receipt collection, reopen and undo")
        print("PASS   Local posting cards and unavailable compatible service without automatic fallback")
        print("PASS   Simulated model → draft → revise → select → atomic save → reopen → undo → local report → offline recovery")
    }
}
#endif

extension StudioFlow {
    static func verifyEntries(_ initial:Workspace,day:DayBoundary) throws {
        var book = initial
        func entry(_ kind:AssistantCard.Kind,_ fields:[String:String]) -> AssistantCard {
            AssistantCard(kind:kind,values:fields,selected:true,reviewed:true)
        }
        func post(_ name:String,_ cards:[AssistantCard]) throws {
            let before = book.local
            try AssistantCard.apply(cards,to:&book,on:day,unlocked:true)
            precondition(book.local != before,name)
            print("PASS V5 " + name)
        }
        try post("待办",[entry(.task,["标题":"本周材料校对","计划":day.iso])])
        try post("区域",[entry(.area,["标题":"研究区域","图标":"书本","颜色":"薄荷绿"])])
        try post("项目",[entry(.project,["标题":"周报整理","区域":"研究区域","目标":"整理记录","阶段":"归类、阅读"])])
        precondition(book.groups(.projects).first { $0.name == "周报整理" }?.headings?.count == 2)
        for fund in [false,true] {
            let code = fund ? "519987" : "609987"
            let label = fund ? "测试基金ETF" : "测试标的"
            var security = entry(fund ? .etf : .company,[:])
            security.prepareSecurity(name:label,code:code)
            let result = SecurityMatch(name:label,code:code,exchange:"上交所",market:"A股",currency:"CNY",etf:fund)
            security.loadSecurities(local:book.allCompanies,results:[result])
            precondition(!security.validSelection && !security.selected)
            security.choose(security.candidates!.first!)
            security.reviewed = true
            try post(security.kind.rawValue,[security])
        }
        try post("账户",[entry(.account,["标题":"核对账户","币种":"CNY","账户类型":"证券"])])
        precondition(book.ledgerAccounts.contains("核对账户"))
        precondition(AssistantCard.preference("把周报整理叫作“周记”")?["标题"] == "周记")
        precondition(AssistantCard.preference("把“列出日程”存成常用指令")?.kind == .shortcut)
        precondition(AssistantCard.batch("明天取件、整理文件、写计划",day:day)?.count == 3)
        precondition(AssistantCard.batch("不要添加待办取件、整理文件",day:day) == nil)
        func parse(_ input:String,_ rows:[[String:String]]) throws -> [AssistantCard] {
            let json = try JSONSerialization.data(withJSONObject:["reply":"核对","cards":rows])
            return try AssistantCard.proposals(String(decoding:json,as:UTF8.self),in:book,input:input,material:"",source:"",today:day).1
        }
        let mixed = try parse("明天取报告，再建个研究项目，记个产品想法。",[["类型":"待办","标题":"取报告"],["类型":"项目","标题":"研究"],["类型":"想法","正文":"产品"]])
        precondition(mixed.map(\.kind) == [.task,.project,.idea])
        let movement = try parse("从账户 A 转 2000 元到账户 B",[["类型":"资金","类别":"转账","账户":"A","对方账户":"B","金额":"2000"]])
        precondition(movement.first?["金额"] == "2000")
        let exchange = try parse("记录人民币换港币，付出 900 元",[["类型":"资金","类别":"兑换","金额":"900","转入金额":"888"]])
        precondition(exchange.first?["金额"] == "900" && exchange.first?["转入金额"] == "")
        let charge = try parse("记录账户利息支出 12 元",[["类型":"资金","类别":"利息","金额":"12"]])
        precondition(charge.first?["类别"] == "费用" && charge.first?.flowDetail == "利息支出")
        let starting = try parse("记录期初持仓，测试标的100股",[["类型":"持仓","标的":"测试标的","价格":"123","数量":"100"]])
        precondition(starting.first?["价格"] == "" && starting.first?["数量"] == "100")
        let follow = try parse("下周跟进测试标的年报",[["类型":"跟踪","标题":"阅读年报"]])
        precondition(follow.first?.kind == .tracking)
        let initialCash = book.currentCash()
        for holding in [true,false] {
            var card = entry(holding ? .holding : .trade,["日期":day.iso,"账户":"核对账户","数量":"2","方向":"买入","费用":"1","成交状态":"已成交"])
            card.prepareSecurity(name:"测试标的",code:"609987")
            card.loadSecurities(local:book.allCompanies,results:[])
            card.choose(card.candidates!.first!)
            precondition(card.question != nil)
            card["价格"] = holding ? "10" : "12"
            card.reviewed = true
            try post(card.kind.rawValue,[card])
            if holding { precondition(book.currentCash() == initialCash) }
            let statement = try book.statement("核对账户",through:day.iso)
            precondition((statement.movements["CNY"] ?? 0) == (holding ? 0 : -25))
            let after = book.local
            do {
                try AssistantCard.apply([card],to:&book,on:day,unlocked:true)
                preconditionFailure("duplicate entry")
            } catch { precondition(after == book.local) }
        }
        for kind in [AssistantCard.Kind.review,.idea,.article,.note] {
            var fields = ["标题":"核对"+kind.rawValue,"正文":"测试内容","日期":day.iso]
            if kind == .article { fields["来源"] = "https://example.invalid/sample" }
            try post(kind.rawValue,[entry(kind,fields)])
        }
        book.sample.feeds.rates = ["HKD":0.9]
        for category in ["分红","转账","兑换","转入","利息"] {
            var flow = entry(.flow,["账户":"核对账户","类别":category,"币种":"CNY","金额":"10","日期":day.iso])
            switch category {
            case "转账": flow["对方账户"] = "测试账户"
            case "兑换": flow["转入币种"] = "HKD"; flow["转入金额"] = "11"
            case "分红": flow["标的"] = "609987"; flow.manualNet = flow.dividendIdentity
            default: break
            }
            flow.reviewed = true
            try post(category,[flow])
        }
        try post("跟踪",[entry(.tracking,["标题":"核查年报","计划":day.iso,"标的":"609987","关联待办":"生成待办"])])
        precondition(book.allTasks.contains { $0.title == "核查年报" })
        try post("别名",[entry(.alias,["标题":"周记","项目":"周报整理"])])
        try post("常用指令",[entry(.shortcut,["标题":"列出日程","指令内容":"查询待办"])])
        var skipped = entry(.idea,["标题":"跳过","正文":"跳过"])
        skipped.selected = false
        try post("多项添加",[entry(.project,["标题":"试验分组"]),skipped,entry(.task,["标题":"核对笔记"])])
        precondition(!book.allRecords.contains { $0.title == "跳过" })
        let batch = (1...3).map { entry(.task,["标题":"验收任务" + String($0),"计划":day.iso]) }
        try post("批量待办",batch)
        let end = book.local
        do {
            try AssistantCard.apply([entry(.task,["标题":"回滚项"]),batch[0]],to:&book,on:day,unlocked:true)
            preconditionFailure("partial batch commit")
        } catch { precondition(book.local == end) }
    }
}

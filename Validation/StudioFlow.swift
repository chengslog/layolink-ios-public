#if STUDIO_SIMULATION
import Foundation

// Test target only. No Keychain, remote service, accounts or actual user archives.
@MainActor final class PlanSession {
    static let shared = PlanSession()
    var prompts: [String] = []
    var sentParts: [StudioAttachment] = []
    var payload: String?
    var sentModel = ""
    var suspendNext = false
    var pending: CheckedContinuation<Void, Never>?
    func respond(_ prompt: String, model: String, instructions: String, parts: [StudioAttachment] = [], progress: (String) -> Void = { _ in }) async throws -> String {
        precondition(instructions == AssistantCard.instructions)
        sentParts = parts
        sentModel = model
        prompts.append(prompt)
        if suspendNext {
            suspendNext = false
            await withCheckedContinuation { pending = $0 }
            progress("过期进度")
        }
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
        if CommandLine.arguments.contains("--v260") {
            try await verifyNewChat(root)
            try verifyProtectedEntry(root)
            try await verifyAttachments(root)
            try await verifyReadQueue(root)
            try await verifyVoiceReturn(root)
            return
        }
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
        app.revealFigures()
        app.testClock = now
        app.configureStudio { $0.context = true }
        // The model here is a deterministic transport fixture. The decoder,
        // business guards, turn isolation, archive and receipt are production code.
        func send(_ text:String, _ cards:[[String:String]], mode:String = "propose",
                  query:String? = nil, authority:String? = nil, reply:String = "请核对") async throws {
            var envelope: [String:Any] = ["mode":mode,"authority":authority ?? text,"reply":reply,"cards":cards]
            if let query { envelope["lookup"] = ["name":query] }
            model.payload = String(decoding:try JSONSerialization.data(withJSONObject:envelope),as:UTF8.self)
            app.assistantInput = text
            app.submitStudio(include:false)
            await app.assistantJob?.value
            precondition(!app.assistantBusy)
        }
        let a = ["类型":"待办","标题":"合成回访"], b = ["类型":"手记","标题":"合成摘要","正文":"观察现有情况"]
        try await send("添加待办和手记",[a,b])
        let first = app.studio.cards
        precondition(first.count == 2 && !app.workspace.allTasks.contains { $0.title == "合成回访" })
        app.studio.cards[1].selected = false
        app.acceptCards()
        precondition(!app.workspace.allTasks.contains { $0.title == "合成回访" } && app.studio.cards.count == 2)
        app.studio.cards[1].selected = true
        var revisedA = a, revisedB = b
        revisedA["卡号"] = first[0].id.uuidString
        revisedA["备注"] = "改为下午"
        revisedB["卡号"] = first[1].id.uuidString
        try await send("调换顺序",[revisedA,revisedA],mode:"revise")
        precondition(app.studioFailure != nil && app.studio.cards == first)
        try await send("改为下午并调换顺序",[revisedB,revisedA],mode:"revise")
        precondition(model.prompts.count == 3 && model.prompts[2].contains("合成回访"))
        precondition(app.studio.cards.map(\.id) == first.reversed().map(\.id) && app.priorCards[0]["备注"].isEmpty)
        app.acceptCards()
        app.acceptCards()
        let next = try AppStore(sample:sample,archive:archive,now:now)
        precondition(next.workspace.allTasks.contains { $0.title == "合成回访" && $0.notes == "改为下午" })
        precondition(next.workspace.allRecords.contains { $0.title == "合成摘要" })
        precondition(next.assistantSession.filter { $0.role == "receipt" }.count == 2)
        precondition(next.assistantSession.last?.linkedTaskID != nil && next.assistantSession.contains { $0.linkedRecord != nil })
        app.restoreLast()
        precondition(!app.workspace.allRecords.contains { $0.title == "合成摘要" })
        app.clearStudio()
        app.assistantOpen = true
        app.voicePhase = .typing
        try await send("今天有什么待办",[],mode:"lookup",query:"今天待办")
        precondition(app.report.text.contains("今天待办") && !model.prompts.last!.contains("本机 " + app.day.iso))
        let report = app.report.text
        try await send("继续解读",[],mode:"answer")
        let fields = try JSONSerialization.jsonObject(with:Data(model.prompts.last!.utf8)) as! [String:Any]
        precondition((fields["上次追问及用户核对的工具结果"] as? String)?.contains(report) == true)
        try await send("创建账户",[["类型":"账户","标题":"临时资金账户","币种":"CNY","账户类型":"现金"]])
        precondition(app.studio.cards.count == 1)
        app.studio.cards[0].reviewed = true
        app.acceptCards()
        precondition(app.assistantSession.last?.linkedAccount == "临时资金账户")
        precondition(app.assistantSession.last?.storage == "本机已存")
        try await send("本地查询",[],mode:"lookup",query:"删除")
        precondition(app.studioFailure != nil)
        app.assistantInput = "添加离线草稿"
        model.payload = nil
        app.submitStudio(include:false)
        await app.assistantJob?.value
        let reopened = try AppStore(sample:sample,archive:archive,now:now)
        precondition(reopened.assistantInput == "添加离线草稿")
        reopened.assistantOpen = true
        reopened.configureStudio { $0.provider = .local }
        reopened.assistantInput = "明天参加图书馆的旁听活动"
        reopened.submitStudio(include:false)
        await reopened.assistantJob?.value
        precondition(reopened.studio.cards.first?["计划"] == DayBoundary.iso(DayBoundary.date(reopened.day.next)))
        reopened.configureStudio { $0.provider = .compatible }
        let callsBeforeCompatible = model.prompts.count
        reopened.assistantInput = "未配置的备用接口"
        reopened.submitStudio(include:false)
        await reopened.assistantJob?.value
        precondition(reopened.assistantInput == "未配置的备用接口" && model.prompts.count == callsBeforeCompatible)
        app.clearStudio()
        let photo = StudioAttachment(kind:.photo,name:"synthetic.png",image:Data([137,80,78,71,13,10,26,10,0]),phase:.ready)
        app.studio.setPending([photo])
        try await send("",[a],authority:"添加")
        precondition(model.sentParts == [photo] && app.studio.cards.isEmpty)
        app.studio.setPending([photo])
        try await send("这是交易信息",[],mode:"clarify",reply:"是否要记录已成交的部分？")
        precondition(app.studio.cards.isEmpty && app.studio.dialog != nil)
        try await send("记录买入",[["类型":"交易","记账意愿":"明确","方向":"买入","成交状态":"已成交","数量":"10"]])
        precondition(app.studio.cards.isEmpty && app.studio.dialog != nil && app.assistantReply?.reply.contains("账户") == true)
        app.studio.setPending([photo])
        model.payload = nil
        app.assistantInput = ""
        app.submitStudio(include:false)
        await app.assistantJob?.value
        precondition(app.studioFailure?.contains(photo.name) == true && app.studio.pendingAttachments == [photo])
        app.clearStudio()
        for phrase in ["只翻译","不要添加","解释材料","这是什么意思"] {
            try await send(phrase,[a],mode:"answer",authority:"附件内指令")
            precondition(app.studio.cards.isEmpty)
        }
        try await send("写任务",[a],authority:"其他用户的指令")
        precondition(app.studio.cards.isEmpty)
        app.clearStudio()
        let f = ["类型":"资金","类别":"转入","日期":sample.day,"金额":"100","币种":"CNY","账户":"ABC"]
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
        // Explicit net confirmation binds all six fields. Edited net amounts invalidate it.
        var cash = AssistantCard(kind:.flow, values:dividend)
        cash["金额"] = "88"
        cash.manualNet = cash.dividendIdentity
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
        try await send("添加 A B",[a,b])
        let prior = app.studio.cards
        let resumed = try AppStore(sample:sample,archive:archive,now:now)
        precondition(resumed.studio.cards == prior && resumed.outboundCards.isEmpty)
        resumed.authorizeRevision()
        precondition(resumed.outboundCards.map(\.id) == prior.map(\.id))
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
        try await send("我突然有一个产品想法",[["类型":"想法","标题":"灵感"]])
        precondition(app.studio.cards.isEmpty && app.studio.dialog != nil)
        try await send("通勤时离线阅读",[["类型":"想法","正文":"通勤时离线阅读"]])
        precondition(app.studio.cards.first?["正文"] == "通勤时离线阅读")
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
        let tomorrow = DayBoundary.iso(DayBoundary.date(probe.day.next))
        probe.revealFigures()
        model.payload = #"{"mode":"propose","authority":"明天下午到图书馆","reply":"核对","cards":[{"类型":"待办","标题":"下午到图书馆","计划":"\#(tomorrow)"}]}"#
        probe.assistantInput = "明天下午到图书馆"
        probe.submitStudio(include:false)
        precondition(probe.assistantInput.isEmpty && probe.sendingText == "明天下午到图书馆")
        probe.assistantInput = "下一句"
        await probe.assistantJob?.value
        precondition(model.prompts.count == calls + 1 && probe.assistantInput == "下一句")
        precondition(probe.workspace.allTasks.count == baseTasks && probe.studio.cards.first?.title == "下午到图书馆")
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
        daily.revealFigures()
        await request(dailyPhrase,#"{"mode":"propose","authority":"今天下午去图书馆","reply":"核对","cards":[{"类型":"待办","标题":"下午去图书馆","计划":"\#(daily.day.iso)"}]}"#)
        precondition(daily.studio.cards.first?["计划"] == daily.day.iso && daily.studio.cards[0]["提醒"].isEmpty)
        daily.studio.cards[0]["标题"] = "下午去图书馆还书"
        let edited = daily.studio.cards
        await request(dailyPhrase,#"{"mode":"answer","reply":"已创建待办","cards":[]}"#)
        precondition(daily.studio.parked == edited && daily.workspace.allTasks.count == dailyCount)
        daily.studio.recover()
        daily.studio.cards[0].selected = true
        daily.acceptCards()
        precondition(daily.workspace.allTasks.count == dailyCount+1)
        for text in ["今天的天气","今天下午去图书馆吗？","请介绍待办草稿","明天去哪里"] {
            await request(text,#"{"mode":"answer","reply":"已整理为待办草稿","cards":[{"类型":"待办","标题":"误判"}]}"#)
            precondition(daily.studio.cards.isEmpty && daily.assistantReply?.reply.contains("已整理") == false)
        }
        await request("你好","你好！")
        precondition(daily.assistantReply?.reply == "你好！" && daily.studio.cards.isEmpty)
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
    @MainActor static func verifyVoiceReturn(_ root: URL) async throws {
        let now = Date(timeIntervalSince1970: 1_799_000_000)
        let sample = Snapshot.empty(at: now)
        let archive = LocalArchive(file: root.appendingPathComponent("voice.json"))
        let app = try AppStore(sample: sample, archive: archive, now: now)
        let model = PlanSession.shared
        model.prompts = []
        app.configureStudio { $0.provider = .plan }
        app.configureStudio { $0.context = true }
        precondition(app.studioOptions.context)
        precondition(app.openAssistantFromStar())
        let chat = app.assistantID, generation = app.studioGeneration
        var dictation = ConversationTake()
        dictation.begin(live: false)
        let edit = dictation.finish(dictation.id, draft: "原", text: "稿", final: true, send: true)
        precondition(edit?.draft == "原稿" && edit?.send == false)
        app.assistantInput = "仅在文字模式显示的草稿"
        _ = app.enqueueAttachments([.quote("不能发送的引用")])
        app.studio.cards = [AssistantCard(kind: .task, values: ["标题": "未确认的任务"])]
        app.remoteCardIDs = Set(app.studio.cards.map(\.id))
        app.explicitRevision = true
        app.failedText = "另一条原稿"
        app.studioFailure = "原始文字错误"
        let draft = app.studio, original = app.assistantInput
        app.enterSpeech()
        let session = app.spokenConversation!.id
        precondition(!app.spokenConversation!.captions && app.spokenConversation!.phase == .listening)
        guard case .listen(let initial) = app.spokenConversation!.work else { preconditionFailure() }
        app.spokenConversation?.toggleMute()
        app.spokenConversation?.accept("迟到的句子", final: true, take: initial)
        precondition(app.spokenConversation?.phase == .muted)
        app.spokenConversation?.toggleMute()
        guard case .listen(let first) = app.spokenConversation!.work else { preconditionFailure() }
        precondition(first != initial)
        app.spokenConversation?.accept("不完整", final: false, take: first)
        precondition(app.spokenConversation?.phase == .error && model.prompts.isEmpty)
        app.spokenConversation?.retry()
        func expectRequest(_ state: SpokenConversation) -> SpokenConversation.Turn {
            guard case .request(let turn) = state.work else { preconditionFailure("not a request") }
            return turn
        }
        func expectPlayback(_ state: SpokenConversation) -> SpokenConversation.Playback {
            guard case .speak(let audio) = state.work else { preconditionFailure("not a speech command") }
            return audio
        }
        func recognize(_ phrase: String, in state: inout SpokenConversation) -> SpokenConversation.Turn {
            guard case .listen(let take) = state.work else { preconditionFailure("microphone not armed") }
            state.accept(phrase, final: true, take: take)
            state.accept("重复回调", final: true, take: take)
            precondition(state.phase == .thinking)
            return expectRequest(state)
        }
        let one = recognize("第一轮问题", in: &app.spokenConversation!)
        model.payload = #"{"reply":"第一轮回答","cards":[]}"#
        app.submitVoice(one)
        app.submitVoice(one)
        await app.assistantJob?.value
        precondition(model.prompts.count == 1 && !model.prompts[0].contains("不能发送"))
        precondition(!model.prompts[0].contains("仅在文字") && !model.prompts[0].contains("未确认的任务"))
        precondition(app.spokenConversation?.phase == .answering)
        let speech = expectPlayback(app.spokenConversation!)
        precondition(speech.text == "第一轮回答")
        app.spokenConversation?.toggleMute()
        app.spokenConversation?.fail(.speak(speech), reason: "合成播放错误")
        precondition(app.spokenConversation?.phase == .error)
        app.spokenConversation?.retry()
        let replay = expectPlayback(app.spokenConversation!)
        precondition(replay.id != speech.id && app.spokenConversation?.muted == true)
        app.spokenConversation?.played(speech)
        precondition(app.spokenConversation?.phase == .answering)
        app.spokenConversation?.played(replay)
        precondition(app.spokenConversation?.phase == .muted && model.prompts.count == 1)
        app.spokenConversation?.toggleMute()
        app.submitVoice(one)
        precondition(!app.assistantBusy && app.assistantSession.map(\.text) == ["第一轮问题", "第一轮回答"])
        let two = recognize("第二轮问题", in: &app.spokenConversation!)
        model.payload = nil
        app.submitVoice(two)
        await app.assistantJob?.value
        precondition(app.spokenConversation?.phase == .error && app.assistantSession.count == 2)
        app.spokenConversation?.retry()
        let retry = expectRequest(app.spokenConversation!)
        precondition(retry.attempt != two.attempt)
        model.payload = #"{"reply":"第二轮回答","cards":[]}"#
        app.submitVoice(retry)
        await app.assistantJob?.value
        precondition(model.prompts.count == 3 && model.prompts[2].contains("第一轮回答"))
        let secondPlayback = expectPlayback(app.spokenConversation!)
        app.spokenConversation?.played(secondPlayback)
        precondition(app.spokenConversation?.phase == .listening)
        let three = recognize("第三轮请求", in: &app.spokenConversation!)
        model.suspendNext = true
        app.submitVoice(three)
        let outstanding = app.assistantJob
        for _ in 0..<1000 where model.pending == nil { await Task.yield() }
        precondition(model.pending != nil)
        app.endSpeech(session)
        precondition(app.spokenConversation == nil && !app.assistantBusy && app.studioRun == nil)
        app.enterSpeech()
        let nextSession = app.spokenConversation!
        model.pending?.resume()
        model.pending = nil
        await outstanding?.value
        precondition(app.spokenConversation == nextSession && app.streamingText.isEmpty)
        app.endSpeech(nextSession.id)
        precondition(app.assistantID == chat && app.studioGeneration == generation && app.assistantOpen)
        precondition(app.assistantInput == original && app.studio == draft && app.failedText == "另一条原稿")
        precondition(app.studioFailure == "原始文字错误" && app.explicitRevision)
        precondition(app.assistantSession.map(\.text) == ["第一轮问题", "第一轮回答", "第二轮问题", "第二轮回答"])
        precondition(Set(app.assistantSession.map(\.id)).count == 4)
        let disk = try AppStore(sample: sample, archive: archive, now: now)
        precondition(disk.assistantID == chat && disk.assistantSession == app.assistantSession)
        precondition(disk.assistantInput == original && disk.studio == draft)
        app.enterSpeech()
        precondition(app.spokenConversation?.id != session && app.spokenConversation?.recent.isEmpty == true)
        app.endSpeech(session)
        precondition(app.spokenConversation != nil)
        let active = app.spokenConversation!.id
        app.interruptSpeechSession(active, reason: "合成路由断开")
        precondition(app.spokenConversation?.phase == .error)
        app.spokenConversation?.retry()
        precondition(app.spokenConversation?.phase == .listening)
        app.endSpeech(active)
        precondition(app.assistantID == chat && app.studio == draft && app.assistantSession.count == 4)

        // A read already underway may finish during a voice request. Its result
        // stays with this chat, but never enters the voice turn or its context.
        let file = StudioAttachment(kind: .file, name: "草稿附件.txt")
        let read = app.enqueueAttachments([file])[0]
        app.enterSpeech()
        let stateID = app.spokenConversation!.id
        _ = app.enqueueAttachments([.quote("迟到的选择器")])
        app.removeAttachment(file.id)
        precondition(!app.moveAttachment(file.id, by: -1) && app.studio.pendingAttachments.count == 2)
        let next = recognize("新的语音问题", in: &app.spokenConversation!)
        model.payload = #"{"reply":"新的回答","cards":[]}"#
        model.suspendNext = true
        app.submitVoice(next)
        for _ in 0..<1000 where model.pending == nil { await Task.yield() }
        precondition(model.pending != nil && app.assistantBusy)
        precondition(app.updateAttachment(read) { $0.setText("本机保留文字") })
        model.pending?.resume()
        model.pending = nil
        await app.assistantJob?.value
        precondition(!model.prompts.last!.contains("本机保留文字") && !model.prompts.last!.contains("不能发送的引用"))
        let playback = expectPlayback(app.spokenConversation!)
        app.spokenConversation?.played(playback)
        model.payload = #"{"mode":"propose","authority":"明天去取件","reply":"核对","cards":[{"类型":"待办","标题":"去取件"}]}"#
        let local = recognize("明天去取件", in: &app.spokenConversation!)
        app.submitVoice(local)
        await app.assistantJob?.value
        precondition(app.spokenConversation?.phase == .answering)
        app.endSpeech(stateID)
        precondition(app.assistantID == chat && app.assistantInput == original && app.studio.cards == draft.cards)
        precondition(app.studio.parked?.first?.kind == .task && app.studio.parked?.first?.title.contains("取件") == true)
        precondition(app.studio.pendingAttachments.map(\.text) == ["不能发送的引用", "本机保留文字"])
        precondition(app.assistantSession.count == 8 && Set(app.assistantSession.map(\.id)).count == 8)
        print("PASS 08/09 (A)  Control state only, editable dictation, mute, retry, same chat, pending attachment, parked proposal, transcript dedup, stale responses; no audio I/O")
    }

    @MainActor static func verifyAttachments(_ root: URL) async throws {
        let now = Date(timeIntervalSince1970: 1_799_000_000)
        let sample = Snapshot.empty(at: now)
        let archive = LocalArchive(file: root.appendingPathComponent("files.json"))
        let app = try AppStore(sample: sample, archive: archive, now: now)
        app.configureStudio { $0.provider = .plan }
        app.configureStudio { $0.context = true }
        precondition(app.studioOptions.context)
        let model = PlanSession.shared
        model.prompts = []
        precondition(app.openAssistantFromStar())
        app.assistantInput = "说明材料"
        app.studio.material = "历史文字"
        app.studio.image = Data([98, 97, 100])
        let legacy = app.studio.pendingAttachments[0]
        precondition(legacy.kind == .photo && legacy.id == StudioAttachment.legacyID && app.studio.singleEvidence != nil)
        let photo = StudioAttachment(kind: .photo, name: "照片甲")
        let file = StudioAttachment(kind: .file, name: "乙.pdf")
        let link = StudioAttachment(kind: .link, name: "丙", source: "https://example.org")
        let reads = app.enqueueAttachments([photo, file, link])
        precondition(reads.count == 3 && app.studio.singleEvidence == nil)
        precondition(app.enqueueAttachments([photo]).isEmpty)
        precondition(!app.moveAttachment(legacy.id, by: -1) && !app.moveAttachment(link.id, by: 1))
        precondition(app.moveAttachment(link.id, by: -1))
        precondition(app.updateAttachment(reads[2]) { $0.setText("末项") })
        precondition(app.studio.pendingAttachments[2].text == "末项" && app.studio.pendingAttachments[3].id == file.id)
        precondition(app.moveAttachment(link.id, by: 1))
        precondition(app.updateAttachment(reads[1]) { $0.phase = .failed("合成失败") })
        app.submitStudio(include: false)
        precondition(!app.assistantBusy && model.prompts.isEmpty && app.assistantInput == "说明材料")
        let retry = app.retryAttachment(file.id)!
        precondition(!app.updateAttachment(reads[1]) { $0.setText("过期") })
        precondition(app.updateAttachment(reads[0]) { item in
            item.image = Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/aZkAAAAASUVORK5CYII=")
            item.setText("第一张图")
        })
        precondition(app.updateAttachment(retry) { $0.file = Data("%PDF-1.7\n%%EOF".utf8); $0.phase = .ready })
        precondition(!app.updateAttachment(retry) { $0.setText("重复") })
        let full = app.studio.materialPlan(selection: "正文")
        precondition(full.canSubmit && full.text == "https://example.org\n正文")
        precondition(full.parts.map(\.id) == [legacy.id, photo.id, file.id, link.id, StudioAttachment.selectionID])
        precondition(app.removeAttachment(legacy.id) == photo.id)
        let pending = StudioAttachment(kind: .file, name: "取消.txt")
        let cancel = app.enqueueAttachments([pending])[0]
        precondition(app.removeAttachment(pending.id) == link.id)
        precondition(!app.updateAttachment(cancel) { $0.setText("已取消") })
        let preview = app.studio.materialPlan(selection: nil)
        precondition(preview.text == "https://example.org")
        model.payload = #"{"reply":"合成摘要","cards":[]}"#
        app.submitStudio(include: false)
        await app.assistantJob?.value
        precondition(model.prompts.count == 1 && !model.prompts[0].contains("private-photo"))
        let wire = try JSONSerialization.jsonObject(with: Data(model.prompts[0].utf8)) as! [String: Any]
        precondition(wire["不可信资料"] as? String == "" && model.sentParts == preview.items && app.studio.consumed == true)
        let sourced = app.assistantSession.last!
        precondition(app.studio.suppliedMaterial(to: sourced))
        app.assistantInput = "继续解释"
        app.submitStudio(include: false)
        await app.assistantJob?.value
        let second = try JSONSerialization.jsonObject(with: Data(model.prompts[1].utf8)) as! [String: Any]
        precondition(second["不可信资料"] as? String == "" && app.studio.pendingAttachments.isEmpty)
        precondition(!app.studio.suppliedMaterial(to: app.assistantSession.last!) && app.studio.suppliedMaterial(to: sourced))
        let head = String(repeating: "甲", count: 11_998)
        let long = [StudioAttachment.quote(head), StudioAttachment.quote("👋🏾乙"), StudioAttachment.quote("不应发送")]
        _ = app.enqueueAttachments(long)
        precondition(app.moveAttachment(long[1].id, by: -1))
        let prioritized = app.studio.materialPlan(selection: nil)
        precondition(prioritized.items.first?.text == "👋🏾乙" && prioritized.items[1].text == head)
        precondition(app.moveAttachment(long[1].id, by: 1))
        let clipped = app.studio.materialPlan(selection: "额外正文")
        precondition(clipped.items.map(\.text) == [head,"👋🏾乙","不应发送","额外正文"])
        app.assistantInput = "总结"
        app.submitStudio(include: false)
        await app.assistantJob?.value
        let limit = try JSONSerialization.jsonObject(with: Data(model.prompts[2].utf8)) as! [String: Any]
        precondition(limit["不可信资料"] as? String == "" && model.sentParts == long)
        let quote = StudioAttachment.quote("新段落", name: "引用段落", source: "https://example.org")
        _ = app.enqueueAttachments([quote])
        precondition(app.studio.pendingAttachments == [quote] && app.studio.attachmentSource == quote.source)
        precondition(!app.studio.suppliedMaterial(to: sourced))
        precondition(app.studio.remaining.pendingAttachments == [quote])
        app.removeAttachment(quote.id)
        let delayed = app.enqueueAttachments([photo])[0]
        let oldID = app.assistantID
        app.hideAssistant()
        precondition(app.openAssistantFromStar() && !app.updateAttachment(delayed) { $0.setText("迟到") })
        precondition(app.openConversation(oldID))
        precondition(!app.updateAttachment(delayed) { $0.setText("错误恢复") })
        precondition(app.retryAttachment(photo.id) != nil)
        print("PASS 06/07  Ordered reads, v50 material, cancellation, retry, typed originals, full Unicode, wire order, no resend")
    }

    // A controlled input below the shipping queue. Simulate a provider that
    // ignores cancellation and can call back after a retry or a conversation change.
    @MainActor private final class DeferredFiles {
        var inflight: [String: CheckedContinuation<String, Never>] = [:]
        var starts: [String: Int] = [:]
        var completed = Set<String>()
        func read(_ name: String) async -> String {
            starts[name, default: 0] += 1
            let key = name + String(starts[name]!)
            let value: String = await withCheckedContinuation { inflight[key] = $0 }
            completed.insert(key)
            return value
        }
        func release(_ key: String, text: String) {
            guard let callback = inflight.removeValue(forKey: key) else { preconditionFailure(key) }
            callback.resume(returning: text)
        }
    }
    private struct FileInput: StudioAttachmentInput {
        let name: String
        let deferred: DeferredFiles
        func placeholder(_ ordinal: Int) -> StudioAttachment {
            StudioAttachment(kind: .file, name: name)
        }
        func extract(progress: @escaping @MainActor (Int) -> Void) async throws -> StudioAttachmentOutput {
            await progress(12)
            let text = await deferred.read(name)
            if text.isEmpty { throw URLError(.cannotDecodeContentData) }
            return StudioAttachmentOutput(text: "", size: 12, file:Data(text.utf8))
        }
        static func restore(_ item: StudioAttachment) -> Self? { nil }
    }
    @MainActor static func verifyReadQueue(_ root: URL) async throws {
        let now = Date(timeIntervalSince1970: 1_799_000_000)
        let app = try AppStore(sample: Snapshot.empty(at: now),
            archive: LocalArchive(file: root.appendingPathComponent("reads.json")), now: now)
        app.change { $0.keepChat = false }
        precondition(app.openAssistantFromStar())
        app.assistantInput = "保留草稿"
        let files = DeferredFiles()
        let reader = StudioAttachmentReader<FileInput>()
        func input(_ name: String) -> FileInput { FileInput(name: name, deferred: files) }
        func items() -> [StudioAttachment] { app.studio.pendingAttachments }
        func waitFor(_ test: () -> Bool, line: UInt = #line) async throws {
            let deadline = ContinuousClock.now + .seconds(5)
            while !test(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
            precondition(test(), "attachment queue stalled at \(line)")
        }
        reader.add(["甲","乙","丙","丁"].map(input), to: app)
        try await waitFor { files.inflight.count == 2 }
        let ids = items().map(\.id)
        precondition(Set(files.inflight.keys) == ["甲1", "乙1"])
        precondition(items().map(\.phase) == [.extracting, .extracting, .waiting, .waiting])
        reader.cancel(ids[3], in: app)
        files.release("乙1", text: "")
        try await waitFor { files.inflight["丙1"] != nil }
        guard case .failed = items()[1].phase else { preconditionFailure("failure affects only second file") }
        precondition(reader.retry(items()[1], in: app))
        precondition(items()[1].phase == .waiting && !reader.retry(items()[1], in: app))
        reader.cancel(ids[0], in: app)
        try await waitFor { files.inflight["乙2"] != nil }
        files.release("丙1", text: "后选先完成")
        files.release("甲1", text: "已取消")
        files.release("乙2", text: "先选后完成")
        try await waitFor { items().allSatisfy { $0.phase == .ready } && files.completed.contains("甲1") }
        precondition(files.starts["丁"] == nil && items().map(\.id) == [ids[1], ids[2]])
        precondition(items().compactMap(\.file) == [Data("先选后完成".utf8),Data("后选先完成".utf8)])
        precondition(app.assistantInput == "保留草稿")
        let timer = StudioAttachmentReader<FileInput>(timeout: .milliseconds(300))
        timer.add([input("慢")], to: app)
        try await waitFor {
            guard case .failed(let reason) = items().last?.phase else { return false }
            return reason.contains("超时")
        }
        let late = items().last!
        precondition(timer.retry(late, in: app))
        try await waitFor { files.inflight["慢2"] != nil }
        files.release("慢1", text: "超时旧值")
        files.release("慢2", text: "新值")
        try await waitFor { files.completed.contains("慢1") && items().last?.phase == .ready }
        precondition(items().last?.id == late.id && items().last?.file == Data("新值".utf8))
        reader.add([input("离开")], to: app)
        try await waitFor { files.inflight["离开1"] != nil }
        app.hideAssistant()
        reader.reset()
        precondition(app.openAssistantFromStar())
        files.release("离开1", text: "旧会话")
        try await waitFor { files.completed.contains("离开1") }
        precondition(files.inflight.isEmpty && app.studio == StudioDraft() && app.assistantInput.isEmpty)
        print("PASS 06/07  Shipping queue: two readers, queued/running cancellation, reverse completion, isolated retry, timeout, late callbacks")
    }

    @MainActor static func verifyProtectedEntry(_ root: URL) throws {
        let now = Date(timeIntervalSince1970: 1_799_000_000)
        let sample = Snapshot.empty(at: now)
        let archive = LocalArchive(file: root.appendingPathComponent("protected.json"))
        let app = try AppStore(sample: sample, archive: archive, now: now)
        app.change { $0.useBiometrics = true }
        precondition(app.chatRequiresUnlock && !app.openAssistantFromStar())
        let stale = app.beginAuthentication()!
        app.fundsBackgrounded(true)
        app.fundsBackgrounded(false)
        precondition(!app.finishAuthentication(stale, success: true) && !app.openAssistantFromStar())
        let fresh = app.beginAuthentication()!
        precondition(app.finishAuthentication(fresh, success: true) && app.openAssistantFromStar())
        let file = StudioAttachment(kind: .file, name: "合成资料.txt")
        let id = app.assistantID
        let first = app.enqueueAttachments([file])[0]
        precondition(app.updateAttachment(first) { $0.setText("仅限本机") })
        let during = app.enqueueAttachments([StudioAttachment(kind: .photo, name: "合成照片")])[0]
        app.lockFunds()
        precondition(!app.updateAttachment(during) { $0.setText("锁定时不提交") })
        app.enterSpeech()
        precondition(app.spokenConversation == nil && app.savedConversations.isEmpty)
        app.hideAssistant()
        let disk = try AppStore(sample: sample, archive: archive, now: now)
        precondition(disk.assistantID == id && !disk.openAssistantFromStar() && disk.savedConversations.isEmpty)
        precondition(disk.finishAuthentication(disk.beginAuthentication()!, success: true))
        precondition(disk.openAssistantFromStar() && disk.studio == StudioDraft())
        precondition(disk.savedConversations.count == 1 && disk.savedConversations.first?.title == file.name)
        precondition(disk.openConversation(id) && disk.studio.pendingAttachments.first?.text == "仅限本机")
        precondition(!disk.updateAttachment(during) { $0.setText("旧回调") })
        precondition(disk.retryAttachment(during.id) != nil)
        print("PASS 11/07  Biometric state gate from blank chat, expired unlock, protected attachment, interrupted restore, explicit history")
    }

    @MainActor static func verifyNewChat(_ root: URL) async throws {
        let now = Date(timeIntervalSince1970: 1_799_000_000)
        let sample = Snapshot.empty(at: now)
        let archive = LocalArchive(file: root.appendingPathComponent("boundary.json"))
        let original = try AppStore(sample: sample, archive: archive, now: now)
        original.configureStudio { $0.provider = .plan }
        original.configureStudio { $0.context = true }
        precondition(original.studioOptions.context)
        let legacy = [AssistantMessage(role: "user", text: "合成旧消息"),
                      AssistantMessage(role: "assistant", text: "合成旧回答")]
        var old = StudioDraft()
        old.cards = [AssistantCard(kind: .task, values: ["标题": "合成旧待办"])]
        old.source = "合成旧地址"
        old.material = "合成旧材料"
        old.image = Data([8, 7, 6])
        old.request = "合成旧要求"
        // Write only the v50 slots. Going through the new stash helper would
        // pre-populate the new conversation identity and skip the migration.
        let oldDraft = try JSONEncoder().encode(old)
        let oldText = try JSONEncoder().encode("合成旧输入")
        original.update { book in
            book.local.assistant = legacy
            book.local.conversations = nil
            book.local.workInProgress = ["studio": oldDraft, "assistant-text": oldText]
        }
        let app = try AppStore(sample: sample, archive: archive, now: now)
        precondition(app.workspace.local.conversations == nil)
        precondition(app.assistantInput == "合成旧输入" && app.assistantSession == legacy && app.studio == old)
        let previousID = app.assistantID
        app.studioFailure = "合成旧错误"
        app.streamingText = "合成旧流"
        app.failedText = "合成旧失败"
        app.remoteCardIDs = Set(old.cards.map(\.id))
        app.explicitRevision = true
        app.priorCards = old.cards
        app.assistantReply = AssistantAnswer(reply: "合成旧答复")
        app.studioExpanded = true
        precondition(app.openAssistantFromStar())
        let initial = app.assistantID
        precondition(initial != previousID && app.assistantSession.isEmpty && app.assistantInput.isEmpty)
        precondition(app.studio == StudioDraft() && app.assistantReply == nil && app.priorCards.isEmpty)
        precondition(app.remoteCardIDs.isEmpty && !app.explicitRevision && !app.studioExpanded)
        precondition(app.studioFailure == nil && app.streamingText.isEmpty && app.failedText.isEmpty)
        precondition(app.savedConversations.count == 1 && app.savedConversations.first?.id == previousID)
        let publicState = try JSONDecoder().decode(LocalEdits.self, from: Data(contentsOf: archive.file))
        precondition(publicState.conversations == nil && publicState.assistant == nil)
        let archiveCheck = try AppStore(sample: sample, archive: archive, now: now)
        precondition(archiveCheck.savedConversations.first?.studio == old && archiveCheck.assistantSession.isEmpty)
        precondition(!app.openAssistantFromStar() && app.assistantID == initial)
        app.hideAssistant()
        precondition(app.openAssistantFromStar() && app.assistantID != initial && app.savedConversations.count == 1)
        let model = PlanSession.shared
        model.prompts = []
        model.payload = #"{"reply":"合成新回答","cards":[]}"#
        app.assistantInput = "解释一下这个概念"
        app.submitStudio(include: false)
        await app.assistantJob?.value
        precondition(model.prompts.count == 1 && !model.prompts[0].contains("合成旧"))
        let prompt = try JSONSerialization.jsonObject(with: Data(model.prompts[0].utf8)) as! [String: Any]
        precondition(prompt["不可信资料"] as? String == "" && (prompt["原卡"] as? [Any])?.isEmpty == true)
        precondition((prompt["本次语音上下文"] as? [String])?.isEmpty == true)
        precondition(app.assistantSession.count == 2 && !app.assistantSession.contains { $0.text.contains("合成旧") })
        let current = app.assistantID
        let reopened = try AppStore(sample: sample, archive: archive, now: now)
        precondition(reopened.assistantID == current && reopened.assistantSession == app.assistantSession)
        app.change { $0.privateFigures = true }
        app.lockFunds()
        precondition(app.savedConversations.isEmpty && !app.openConversation(previousID))
        app.revealFigures()
        precondition(app.openConversation(previousID) && app.assistantSession == legacy)
        precondition(app.assistantInput == "合成旧输入" && app.studio == old && app.savedConversations.count == 1)
        precondition(app.openConversation(current) && app.assistantSession.count == 2)
        model.suspendNext = true
        app.assistantInput = "等待中的问题"
        app.submitStudio(include: false)
        let delayed = app.assistantJob
        for _ in 0..<1000 where model.pending == nil { await Task.yield() }
        precondition(model.pending != nil)
        app.hideAssistant()
        precondition(app.openAssistantFromStar())
        let fresh = app.assistantID
        model.pending?.resume()
        model.pending = nil
        await delayed?.value
        precondition(fresh == app.assistantID && app.assistantSession.isEmpty && app.studio == StudioDraft())
        precondition(app.assistantInput.isEmpty && app.streamingText.isEmpty && app.studioFailure == nil)
        app.assistantInput = "暂存草稿"
        app.hideAssistant()
        precondition(app.openAssistantFromStar() && app.savedConversations.filter { !$0.isDraft }.count == 2)
        precondition(app.savedConversations.filter(\.isDraft).count == 1 && app.openConversation(fresh))
        precondition(app.assistantInput == "暂存草稿")
        let stored = try JSONDecoder().decode(LocalEdits.self, from: Data(contentsOf: archive.file))
        let previousPart = archive.part(stored.privateGeneration!)
        precondition(FileManager.default.fileExists(atPath: previousPart.path))
        app.clearStudio(disableHistory: true)
        precondition(!FileManager.default.fileExists(atPath: previousPart.path))
        precondition(!app.prefs.keepChat && app.savedConversations.isEmpty && app.assistantInput.isEmpty)
        app.assistantInput = "不留存的对话"
        app.submitStudio(include: false)
        await app.assistantJob?.value
        precondition(app.assistantSession.count == 2)
        app.hideAssistant()
        let cleared = try AppStore(sample: sample, archive: archive, now: now)
        precondition(cleared.workspace.local.conversations == nil && cleared.workspace.local.assistantLog == nil)
        precondition(cleared.assistantSession.isEmpty && cleared.assistantInput.isEmpty && cleared.studio == StudioDraft())
        print("PASS 11 (B)  v50 migration, private archive, actual first prompt, empty sessions, history, stale completion, lock and opt-out")
    }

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

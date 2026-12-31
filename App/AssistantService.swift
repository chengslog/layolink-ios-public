import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if !STUDIO_SIMULATION
import SwiftUI
import PDFKit
import ImageIO
import Vision
import UniformTypeIdentifiers

enum AssistantImport {
    static func extract(_ data: Data, type: UTType, countBeforeClipping: Bool = false,
                        cancellation: Progress? = nil) throws -> (String,Data?) {
        func extracted(_ text: String) -> String {
            countBeforeClipping ? text : StudioDraft.clippedMaterial(text)
        }
        guard data.count <= 10_000_000 else { throw ChaoXiError.invalid("附件限 10 MB。") }
        if type.conforms(to:.pdf), let pdf = PDFDocument(data:data), let text = pdf.string?.nonempty {
            return (extracted(text),nil)
        }
        if type.conforms(to:.text), let text = String(data:data,encoding:.utf8)?.nonempty {
            return (extracted(text),nil)
        }
        guard type.conforms(to: .image), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = info[kCGImagePropertyPixelHeight] as? NSNumber,
              width.doubleValue * height.doubleValue < 40_000_000 else {
            throw ChaoXiError.invalid("请使用图片、可复制文本的 PDF 或 UTF-8 文档。")
        }
        // Captures often store orientation as EXIF rather than rotating pixels.
        let raw = (info[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: raw) ?? .up
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans","en-US"]
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        cancellation?.cancellationHandler = { request.cancel() }
        defer { cancellation?.cancellationHandler = nil }
        try Task.checkCancellation()
        try VNImageRequestHandler(data: data, orientation: orientation, options: [:]).perform([request])
        try Task.checkCancellation()
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator:"\n")
        guard !text.isEmpty else { throw ChaoXiError.invalid("没有识别出文字。") }
        return (extracted(text),data)
    }
}

#endif

extension AppStore {
    // Search never posts a card. A changed account, draft or lock invalidates the response.
    func verifyListing(_ snapshot: AssistantCard, lookup: (String) async throws -> [SecurityMatch]) async {
        let generation = studioGeneration, profile = workspace.local.pairedID
        guard snapshot.securityCard, !isLocked, !assistantBusy, assistantOpen,
              studio.cards.contains(snapshot), !snapshot.searchTerm.isEmpty else { return }
        var rows: [SecurityMatch] = []
        var offline = false
        do { rows = try await lookup(snapshot.searchTerm) }
        catch { offline = true }
        guard !Task.isCancelled, generation == studioGeneration, profile == workspace.local.pairedID,
              !isLocked, !assistantBusy, assistantOpen,
              let index = studio.cards.firstIndex(of:snapshot) else { return }
        studio.cards[index].loadSecurities(local:workspace.allCompanies,results:rows)
        if offline { notice("联网失败，仅显示本机结果。草稿已保留，可补充代码重试。") }
        else if studio.cards[index].candidates?.isEmpty == true { notice("名称与代码未匹配，请核对后重试。") }
        if prefs.keepChat { stash(studio,key:"studio") }
    }
    private func generatePlan(_ prompt: String, model: String, retrying: Bool, run:UUID) async throws -> String {
        #if DEBUG && targetEnvironment(simulator)
        if testClock != nil && ProcessInfo.processInfo.arguments.contains("-CalendarFixture") {
            if !retrying { try await Task.sleep(for:.seconds(15)) }
            var stream = PlanProtocol.Stream()
            let event = #"data: {"type":"response.output_text.done","text":"{\"reply\":\"请核对\",\"cards\":[{\"类型\":\"待办\",\"标题\":\"参加图书馆的旁听活动\"}]}"}"#
            _ = try stream.consume(event)
            guard let output = try stream.consume(#"data: {"type":"response.completed"}"#) else { throw URLError(.cannotParseResponse) }
            return output
        }
        #endif
        return try await PlanSession.shared.respond(prompt,model:model,instructions:AssistantCard.instructions) { [weak self] text in
            guard let self, self.studioRun == run, !self.chatRequiresUnlock else { return }
            if AssistantCard.honestReply(text,hasCards:false) == text { self.streamingText = text }
        }
    }
    func submitStudio(include: Bool) {
        guard spokenConversation == nil, !assistantBusy, let input = assistantInput.nonempty else { return }
        if chatRequiresUnlock {
            guard let request = beginAuthentication() else { return }
            let generation = studioGeneration
            Task {
                guard await authorizeFunds(request), assistantOpen, generation == studioGeneration,
                      assistantInput.nonempty == input else { return }
                submitStudio(include:include)
            }
            return
        }
        if let expansion = studioOptions.preferences["指令 · " + input]?.nonempty {
            assistantInput = expansion
            notice("已展开常用指令，请核对后发送。")
            return
        }
        startStudio(input: input, include: include, voice: nil)
    }
    func submitVoice(_ turn: SpokenConversation.Turn) {
        guard validSpeechSession, !assistantBusy, spokenConversation?.active == .request(turn),
              !assistantSession.contains(where: { $0.id == turn.messageID }) else { return }
        startStudio(input: turn.text, include: false, voice: turn)
    }
    private func studioMatches(_ before: StudioDraft, voice: SpokenConversation.Turn?) -> Bool {
        if let voice { return validSpeechSession && spokenConversation?.active == .request(voice) }
        return spokenConversation == nil && studio == before
    }
    private func startStudio(input: String, include: Bool, voice: SpokenConversation.Turn?) {
        if studioOptions.provider != .local && studioOptions.audience == nil {
            configureStudio { $0.audience = UUID() }
        }
        // A voice turn has its own input, recent exchanges and cancellation ID.
        // It never borrows text drafts, revisions, attachment data or page excerpts.
        let options = studioOptions, settings = prefs, before = voice == nil ? studio : StudioDraft()
        let spoken = voice?.context ?? []
        let scope = assistantContext, profile = workspace.local.pairedID
        let origin = taskDraft?.item
        let filter = activeScope == nil ? nil : taskFilter
        let plan = before.materialPlan(selection: include ? scope.selection : nil)
        guard plan.canSubmit else {
            studioFailure = "请等待附件处理完成，或重试、移除失败的附件。"
            return
        }
        let material = plan.text
        let previous = voice == nil ? revisionCards : []
        let generation = studioGeneration
        let cards = previous.map { $0.values.merging(["类型":$0.kind.rawValue,"卡号":$0.id.uuidString]) { _,n in n } }
        let preferences = options.preferences.filter { !$0.key.hasSuffix("别名") && !$0.key.hasPrefix("指令 · ") }
        // The prior receipt remains in the thread. Dismiss its temporary banner
        // before laying out the next turn so expiration cannot move a tap target.
        if assistantSession.last?.role == "receipt", toast != nil {
            toast = nil
        }
        let run = UUID()
        studioRun = run
        let retrying = voice == nil && studioFailure != nil
        spokenRequest = voice
        if voice == nil {
            studioFailure = nil
            if failedText == input { failedText = "" }
            assistantInput = ""
        }
        sendingText = input
        streamingText = ""
        studioProgress = "正在整理…"
        assistantBusy = true
        assistantJob = Task { [weak self] in
            guard let self else { return }
            guard self.studioRun == run, !Task.isCancelled else { return }
            let deadline = Task { @MainActor [weak self] in
                do { try await Task.sleep(for:.seconds(45)) } catch { return }
                guard let self, self.studioRun == run else { return }
                self.stopStudio(voice == nil ? "等待回复超时，输入已保留。" : "等待语音回复超时，请重试。")
            }
            var delivered = false
            defer {
                deadline.cancel()
                if self.studioRun == run {
                    self.studioRun = nil
                    self.assistantBusy = false
                    self.sendingText = ""
                    self.streamingText = ""
                    self.studioProgress = ""
                    self.spokenRequest = nil
                    if let voice, !delivered {
                        self.spokenConversation?.fail(.request(voice), reason: "本轮没有收到回复，请重试。")
                    } else if !delivered {
                        if self.assistantInput.isEmpty { self.assistantInput = input }
                        else { self.failedText = input }
                        if self.studioFailure == nil { self.studioFailure = "本轮已中断，请重试。" }
                    }
                }
            }
            do {
                var reply = "", next: [AssistantCard] = [], sources: [String] = []
                var report = LocalReport()
                var route = options.provider.rawValue
                if material.isEmpty, previous.isEmpty, let task = AssistantCard.scheduledTask(input,day:self.day) {
                    route = "本机日程"
                    next = [task]
                    reply = "待办草稿已准备好。"
                } else if material.isEmpty, let preference = AssistantCard.preference(input) {
                    route = "本机偏好"
                    next = [preference]
                    reply = preference.question ?? "请核对偏好，确认后仅在本机保存。"
                } else if material.isEmpty, let local = try LocalReport.read(input,book:self.workspace,today:self.day,locked:self.isLocked) {
                    report = local
                    route = "本机查询"
                    reply = local.text
                    next = local.suggestions
                } else if material.isEmpty && AssistantCard.deniesWrite(input) && ["创建","新建","保存","生成","清空","删除","添加","修改","录入","记录"].contains(where:input.contains) {
                    route = "本机保护"
                    reply = "未获得明确的变更指令，没有生成操作。"
                } else if options.context && !before.cards.isEmpty && (AssistantCard.revising(input) || self.explicitRevision) && previous.isEmpty {
                    throw ChaoXiError.invalid("请说明要修改哪一项。")
                } else if options.provider == .local {
                    guard material.isEmpty else { throw ChaoXiError.invalid("本机整理仅拆分文字。请先选择可分析材料的联网服务。") }
                    try AssistantCard.guardCorporateAction(input)
                    if AssistantCard.conversational(input) {
                        reply = "本机整理可将行动安排拆成草稿。问答请在助手服务中选择联网模型。"
                    } else if let batch = AssistantCard.batch(input,day:self.day) {
                        next = batch
                        reply = "已拆分，请选择要添加的待办。"
                    } else if let kind = AssistantCard.ledgerIntent(input), scope.section == nil || kind != .trade {
                        var fields = [String:String]()
                        if kind == .flow {
                            fields["类别"] = ["分红","利息","转账","转入","转出","兑换","费用"].first(where:input.contains)
                                ?? AssistantCard.flowCategory(input)
                        } else if let side = AssistantEngine.tradeSide(input) {
                            fields["方向"] = side == "buy" ? "买入" : "卖出"
                        }
                        reply = "请逐项填写真实凭证信息。"
                        var ledger = AssistantCard(kind:kind,values:fields,original:input)
                        if ledger.securityCard { ledger.prepareSecurity(name:"",code:"") }
                        next = [ledger]
                    } else {
                        let answer = AssistantEngine.offline(input,context:scope,day:self.day)
                        if answer.action == "plan" || answer.action == "trade" {
                            if let voice {
                                delivered = self.deliverVoice(voice, answer: answer, cards: [], route: route, remote: false)
                                return
                            }
                            self.studio.parkCurrent()
                            self.studio.cards = []
                            self.studio.request = input
                            self.remoteCardIDs = []
                            self.priorCards = []
                            self.report = LocalReport()
                            self.deliverText(input, answer: answer, route: route, withMaterial: false)
                            delivered = true
                            return
                        }
                        reply = answer.reply
                        next = answer.tasks.map { item in
                            var fields = ["标题":item.title]
                            if let date = item.startDate, input.contains("明天") || input.contains("今天") || input.contains("今晚") {
                                fields["计划"] = DayBoundary.iso(DayBoundary.date(date))
                            }
                            return AssistantCard(kind:.task,values:fields)
                        }
                        if next.isEmpty {
                            let kind: AssistantCard.Kind = answer.action == "review" ? .review : answer.action == "article" ? .article : .note
                            let values = ["标题":answer.title ?? input,"正文":input]
                            next = [AssistantCard(kind:kind,values:values,original:input)]
                        }
                    }
                } else {
                    guard !self.isLocked || (cards.isEmpty && !include && material.isEmpty) else {
                        throw ChaoXiError.invalid("请先解锁，再附带上下文。")
                    }
                    var snippets: [String] = []
                    if options.provider == .compatible && settings.useSearch && previous.isEmpty && material.isEmpty {
                        self.studioProgress = "正在检索…"
                        let results = try await Self.searchStudio(input,endpoint:settings.searchEndpoint)
                        snippets = results.map { $0.0 }
                        sources = results.map { $0.1 }
                    }
                    try Task.checkCancellation()
                    guard self.studioGeneration == generation, self.studioMatches(before, voice: voice), self.studioOptions == options,
                          self.workspace.local.pairedID == profile, self.studioRun == run, !self.chatRequiresUnlock else { return }
                    let requestDay = self.day
                    let data = try JSONSerialization.data(withJSONObject:[
                        "本次语音上下文":options.context ? Array(spoken.suffix(4)) : [],
                        "本轮请求":try input.required("输入",limit:12000), "今天":self.day.iso,
                        "当前页面":include && !self.isLocked ? scope.title : (scope.section?.rawValue ?? "待办"),
                        "不可信资料":material, "原卡":cards,
                        "显式偏好":preferences,"不可信搜索资料":snippets] as [String:Any])
                    let prompt = String(decoding:data,as:UTF8.self)
                    let raw: String
                    self.studioProgress = "等待" + route + "回复…"
                    switch options.provider {
                    case .plan:
                        raw = try await self.generatePlan(prompt,model:options.model,retrying:retrying,run:run)
                    case .compatible:
                        raw = try await self.compatible(prompt,preferences:settings,run:run)
                    case .local: return
                    }
                    try Task.checkCancellation()
                    guard self.studioRun == run, generation == self.studioGeneration else { return }
                    self.studioProgress = "正在核对草稿…"
                    (reply,next) = try AssistantCard.proposals(raw,in:self.workspace,input:input,material:material,
                        source:before.consumed == true ? "" : before.attachmentSource,previous:previous,today:requestDay)
                    if previous.isEmpty && !self.isLocked {
                        for i in next.indices where next[i].securityCard {
                            var rows: [SecurityMatch] = []
                            #if !STUDIO_SIMULATION
                            let term = next[i].searchTerm
                            // Trade lookups beyond the local directory require a tap.
                            if [.company,.etf].contains(next[i].kind), self.testClock == nil, input.contains(term),
                               term.range(of:"^[A-Za-z0-9一-龥]{2,32}$",options:.regularExpression) != nil {
                                try Task.checkCancellation()
                                guard self.studioGeneration == generation, !self.isLocked,
                                      profile == self.workspace.local.pairedID else { return }
                                rows = (try? await SecurityMatch.lookup(term)) ?? []
                            }
                            #endif
                            next[i].loadSecurities(local:self.workspace.allCompanies,results:rows)
                        }
                        if let question = next.compactMap(\.question).first { reply = question }
                    }
                    if !snippets.isEmpty { next.removeAll { $0.changesExisting || $0.kind.financial } }
                    if plan.parts.count == 1, let image = before.singleEvidence {
                        for i in next.indices where next[i].kind == .trade { next[i].evidence = image }
                    }
                }
                try Task.checkCancellation()
                guard self.studioRun == run, generation == self.studioGeneration, options == self.studioOptions,
                      profile == self.workspace.local.pairedID, self.studioMatches(before, voice: voice),
                      !self.chatRequiresUnlock else { return }
                let remote = route != "本机日程" && report.text.isEmpty && options.provider != .local && route != "本机偏好"
                let revision = remote && !previous.isEmpty
                if revision {
                    let order = ["调换","调整顺序","重新排序","换序","重排","交换","调序"].contains(where:input.contains)
                    guard Set(next.map(\.id)).count == next.count else { throw ChaoXiError.invalid("无法确定要修改哪一项，请重新选择。") }
                    let updates = Dictionary(uniqueKeysWithValues:next.map { ($0.id,$0) })
                    if !order || Set(next.map(\.id)) != Set(before.cards.map(\.id)) {
                        next = before.cards.map { prior in
                            var card = updates[prior.id] ?? prior
                            if updates[prior.id] == nil && previous.contains(where:{ $0.id == prior.id }) {
                                card.selected = false
                                card.clearFields = nil
                            }
                            card.reviewed = false
                            return card
                        }
                    }
                }
                if remote { reply = AssistantCard.honestReply(reply,hasCards:!next.isEmpty) }
                let repeated = !revision && before.request == input && before.cards.count == 1 &&
                    before.cards[0].kind == .task && next.count == 1 && next[0].kind == .task &&
                    before.cards[0].original == input && next[0].original == input &&
                    before.audience == (remote ? options.audience : nil) && material.isEmpty
                if repeated {
                    next = before.cards
                    reply = "保留了上次编辑的内容。"
                } else if next.count == 1, !next[0].needsCheck, !revision { next[0].selected = true }
                if !revision && !repeated {
                    let instruction = next.count == 1 ? input : ""
                    for index in next.indices where next[index].kind == .task {
                        next[index].inheritTaskContext(scope.scope, filter: filter, current: origin,
                                                       input: instruction, in: self.workspace, day: self.day)
                    }
                }
                AssistantCard.clearDestructiveSelections(&next)
                if let voice {
                    delivered = self.deliverVoice(voice, answer: AssistantAnswer(reply: reply, sources: sources),
                                                  cards: next, route: route, remote: remote)
                    return
                }
                self.priorCards = revision && !next.isEmpty ? before.cards : []
                if !before.cards.isEmpty && !revision && !repeated { self.studio.parkCurrent() }
                self.studio.audience = remote ? options.audience : nil
                self.explicitRevision = false
                self.studio.cards = next
                self.remoteCardIDs = (remote || route == "本机日程") ? Set(next.map(\.id)) : []
                self.studio.request = input
                self.studio.consumed = true
                if !next.isEmpty && next.contains(where:{ $0.kind == .trade }) { self.studio.image = nil }
                self.studioExpanded = next.count > 3 || Set(next.map(\.kind)).count > 1
                self.report = report
                self.deliverText(input, answer: AssistantAnswer(reply: reply, sources: sources),
                                 route: route, withMaterial: !before.pendingAttachments.isEmpty)
                delivered = true
            } catch {
                if !Task.isCancelled, self.studioRun == run, generation == self.studioGeneration,
                   self.workspace.local.pairedID == profile {
                    if let voice {
                        let reason = (error as? URLError)?.code == .timedOut ? "等待回复超时，请重试。" : error.localizedDescription
                        self.spokenConversation?.fail(.request(voice), reason: reason)
                        return
                    }
                    self.studioFailure = (error as? URLError)?.code == .timedOut
                        ? "等待回复超时，输入已保留。" : error.localizedDescription
                    if settings.keepChat {
                        self.stash(self.assistantInput.nonempty ?? input,key:"assistant-text")
                        self.stash(before,key:"studio")
                    }
                }
            }
        }
    }
    private func deliverText(_ input: String, answer: AssistantAnswer, route: String, withMaterial: Bool) {
        let response = AssistantMessage(role: "assistant", text: answer.reply)
        assistantReply = answer
        assistantSession.append(.init(role: "user", text: input))
        assistantSession.append(response)
        assistantSession = Array(assistantSession.suffix(80))
        if withMaterial && studio.hasMaterial { studio.materialReplyID = response.id }
        persistTurn(route)
    }
    private func deliverVoice(_ turn: SpokenConversation.Turn, answer: AssistantAnswer, cards: [AssistantCard],
                              route: String, remote: Bool) -> Bool {
        guard validSpeechSession, spokenRequest == turn, !assistantSession.contains(where: { $0.id == turn.messageID }),
              spokenConversation?.respond(to: turn, text: answer.reply, remember: remote && route == studioOptions.provider.rawValue && studioOptions.context) == true
        else { return false }
        // Commit both sides once, before playback. A replay never resubmits the request.
        assistantSession.append(.init(id: turn.messageID, role: "user", text: turn.text))
        assistantSession.append(.init(id: turn.messageID + "-reply", role: "assistant", text: answer.reply))
        assistantSession = Array(assistantSession.suffix(80))
        assistantReply = nil
        if answer.action != nil && studio.cards.isEmpty && !studio.hasMaterial {
            studio.request = turn.text
            assistantReply = answer
        }
        stageVoiceCards(cards, remote: remote, audience: studioOptions.audience)
        persistTurn(route)
        return true
    }
    private func persistTurn(_ route: String) {
        guard prefs.keepChat else { return }
        // Store the transcript, current identity and remaining input in the same
        // private generation. A failed write cannot publish half of the turn.
        update { book in
            book.local.identifyConversation(assistantID)
            book.local.assistant = assistantSession
            book.local.assistantLog = Array(([day.iso + " · " + route] + (book.local.assistantLog ?? [])).prefix(80))
            if book.local.workInProgress == nil { book.local.workInProgress = [:] }
            book.local.workInProgress?["studio"] = studio == StudioDraft() ? nil : try JSONEncoder().encode(studio)
            book.local.workInProgress?["assistant-text"] = try assistantInput.nonempty.map { _ in
                try JSONEncoder().encode(assistantInput)
            }
        }
    }
    private static func searchStudio(_ input: String, endpoint: String) async throws -> [(String,String)] {
        struct Results: Decodable {
            struct Hit: Decodable { let title, url: String; let content: String? }
            let results: [Hit]
        }
        var request = URLRequest(url:try HTTPSClient.address(endpoint))
        request.httpMethod = "POST"
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.httpBody = try JSONEncoder().encode(["query":String(input.prefix(12000))])
        let response = try await HTTPSClient.shared.perform(request)
        return try JSONDecoder().decode(Results.self,from:response.checked()).results.prefix(5).compactMap { hit in
            guard let url = try? HTTPSClient.address(hit.url,allowQuery:true) else { return nil }
            return (String((hit.title + " " + (hit.content ?? "")).prefix(1000)),url.absoluteString)
        }
    }
    private func compatible(_ prompt: String, preferences: Preferences, run:UUID) async throws -> String {
        _ = try StudioProvider.compatibleURL(preferences.endpoint)
        let request = try StudioProvider.compatible(prompt,preferences:preferences,key:Secret.modelKey.read())
        #if canImport(FoundationNetworking)
        return try StudioProvider.reply(try await HTTPSClient.shared.perform(request))
        #else
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 45
        let session = URLSession(configuration:config,delegate:HTTPSClient.shared,delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let (bytes,response) = try await session.bytes(for:request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw URLError(.badServerResponse) }
        _ = try HTTPResult(data:Data(),status:status).checked()
        if response.mimeType != "text/event-stream" {
            var data = Data()
            for try await byte in bytes {
                guard data.count < 2_000_000 else { throw ChaoXiError.invalid("模型回复过长。") }
                data.append(byte)
            }
            return try StudioProvider.reply(HTTPResult(data:data,status:status))
        }
        var stream = StudioProvider.ChatStream()
        var last = Date.distantPast
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard studioRun == run, !chatRequiresUnlock else { throw CancellationError() }
            if let text = try stream.consume(line) { return text }
            if Date().timeIntervalSince(last) >= 0.065 {
                last = Date()
                let reply = PlanProtocol.Stream.visible(stream.text)
                if AssistantCard.honestReply(reply,hasCards:false) == reply { streamingText = reply }
            }
        }
        throw URLError(.networkConnectionLost)
        #endif
    }
}

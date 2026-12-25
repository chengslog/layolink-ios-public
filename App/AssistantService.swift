import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if !STUDIO_SIMULATION
import SwiftUI
import PDFKit
import Vision
import UniformTypeIdentifiers
#if canImport(FoundationModels)
import FoundationModels
#endif

enum AssistantImport {
    static func extract(_ data: Data, type: UTType) throws -> (String,Data?) {
        guard data.count <= 10_000_000 else { throw ChaoXiError.invalid("附件限 10 MB。") }
        if type.conforms(to:.pdf), let pdf = PDFDocument(data:data), let text = pdf.string?.nonempty {
            return (String(text.prefix(12000)),nil)
        }
        if type.conforms(to:.text), let text = String(data:data,encoding:.utf8)?.nonempty {
            return (String(text.prefix(12000)),nil)
        }
        guard type.conforms(to:.image), let image = UIImage(data:data),
              image.size.width * image.size.height < 40_000_000 else {
            throw ChaoXiError.invalid("请使用图片、可复制文本的 PDF 或 UTF-8 文档。")
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans","en-US"]
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(data:data,options:[:]).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator:"\n")
        guard !text.isEmpty else { throw ChaoXiError.invalid("没有识别出文字。") }
        return (String(text.prefix(12000)),data)
    }
}

#endif

extension AppStore {
    func clearStudio() {
        isolateStudio()
        guard update({ w in
            w.local.assistant = nil
            w.local.assistantLog = nil
            w.local.workInProgress?["studio"] = nil
            w.local.workInProgress?["assistant-text"] = nil
            return true
        }) == true else { return }
        studio = StudioDraft()
        priorCards = []
        report = LocalReport()
        assistantSession = []
        assistantInput = ""
        assistantReply = nil
    }
    func submitStudio(include: Bool) {
        guard !assistantBusy, let input = assistantInput.nonempty else { return }
        if chatRequiresUnlock {
            guard let request = beginAuthentication() else { return }
            Task {
                guard await authorizeFunds(request), assistantOpen, assistantInput.nonempty == input else { return }
                submitStudio(include:include)
            }
            return
        }
        if studioOptions.provider != .local && studioOptions.audience == nil {
            configureStudio { $0.audience = UUID() }
        }
        let options = studioOptions, settings = prefs, before = studio
        let scope = assistantContext, profile = workspace.local.pairedID
        let material = [before.consumed == true ? "" : before.material, include ? (scope.selection ?? "") : ""].joined(separator:"\n").trimmed
        let previous = revisionCards
        let generation = studioGeneration
        let cards = previous.map { $0.values.merging(["类型":$0.kind.rawValue,"卡号":$0.id.uuidString]) { _,n in n } }
        let preferences = options.preferences.filter { !$0.key.hasSuffix("别名") }
        assistantBusy = true
        assistantJob = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.assistantBusy = false } }
            do {
                var reply = "", next: [AssistantCard] = [], sources: [String] = []
                var report = LocalReport()
                var route = options.provider.rawValue
                if let local = try LocalReport.read(input,book:self.workspace,today:self.day,locked:self.isLocked) {
                    report = local
                    route = "本机查询"
                    reply = local.text
                    next = local.suggestions
                } else if AssistantCard.deniesWrite(input) && ["创建","新建","保存","生成","清空","删除","添加","修改","录入","记录"].contains(where:input.contains) {
                    route = "本机保护"
                    reply = "未获得明确的变更指令，没有生成操作。"
                } else if options.context && !before.cards.isEmpty && (AssistantCard.revising(input) || self.explicitRevision) && previous.isEmpty {
                    throw ChaoXiError.invalid("请指定唯一卡片，并核对服务后选择修改当前卡。")
                } else if options.provider == .local {
                    guard material.isEmpty else { throw ChaoXiError.invalid("本机整理仅拆分文字。请选 Apple 智能或已授权的模型分析材料。") }
                    try AssistantCard.guardCorporateAction(input)
                    if let kind = AssistantCard.ledgerIntent(input), scope.section == nil || kind == .flow {
                        var fields = [String:String]()
                        if kind == .flow {
                            fields["类别"] = ["分红","利息","转账","转入","转出","兑换","费用"].first(where:input.contains)
                        } else if let side = AssistantEngine.tradeSide(input) {
                            fields["方向"] = side == "buy" ? "买入" : "卖出"
                        }
                        reply = "请逐项填写真实凭证信息。"
                        next = [AssistantCard(kind:kind,values:fields,original:input)]
                    } else {
                        let answer = AssistantEngine.offline(input,context:scope,day:self.day)
                        if answer.action == "plan" || answer.action == "trade" {
                            self.studio.parkCurrent()
                            self.studio.cards = []
                            self.studio.request = input
                            self.remoteCardIDs = []
                            self.priorCards = []
                            self.report = LocalReport()
                            self.assistantReply = answer
                            self.assistantInput = ""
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
                        let results = try await Self.searchStudio(input,endpoint:settings.searchEndpoint)
                        snippets = results.map { $0.0 }
                        sources = results.map { $0.1 }
                    }
                    try Task.checkCancellation()
                    guard self.studioGeneration == generation, self.studio == before, self.studioOptions == options,
                          self.workspace.local.pairedID == profile, self.assistantInput.nonempty == input, !self.chatRequiresUnlock else { return }
                    let data = try JSONSerialization.data(withJSONObject:[
                        "本轮请求":try input.required("输入",limit:12000), "今天":self.day.iso,
                        "不可信资料":String(material.prefix(12000)), "原卡":cards,
                        "显式偏好":preferences,"不可信搜索资料":snippets] as [String:Any])
                    let prompt = String(decoding:data,as:UTF8.self)
                    let raw: String
                    switch options.provider {
                    case .plan:
                        raw = try await PlanSession.shared.respond(prompt,model:options.model,instructions:AssistantCard.instructions)
                    case .apple:
                        #if canImport(FoundationModels) && !STUDIO_SIMULATION
                        if #available(iOS 26.0,*), SystemLanguageModel.default.availability == .available {
                            let session = LanguageModelSession(instructions:AssistantCard.instructions)
                            raw = try await session.respond(to:prompt).content
                        } else { throw ChaoXiError.invalid("此设备或语言当前无法使用 Apple 智能。") }
                        #else
                        throw ChaoXiError.invalid("此构建不支持 Apple 智能。")
                        #endif
                    case .compatible:
                        raw = try await Self.compatible(prompt,preferences:settings)
                    case .local: return
                    }
                    (reply,next) = try AssistantCard.proposals(raw,in:self.workspace,input:input,material:material,
                        source:before.consumed == true ? "" : before.source,previous:previous)
                    if !snippets.isEmpty { next.removeAll { $0.changesExisting || $0.kind.financial } }
                    if before.consumed != true, let image = before.image {
                        for i in next.indices where next[i].kind == .trade { next[i].evidence = image }
                    }
                }
                try Task.checkCancellation()
                guard generation == self.studioGeneration, options == self.studioOptions, profile == self.workspace.local.pairedID, before == self.studio, !self.chatRequiresUnlock else { return }
                let remote = report.text.isEmpty && options.provider != .local
                let revision = remote && !previous.isEmpty
                if revision {
                    let order = ["调换","调整顺序","重新排序","换序","重排","交换","调序"].contains(where:input.contains)
                    guard Set(next.map(\.id)).count == next.count else { throw ChaoXiError.invalid("原卡身份不唯一，请重新选择。") }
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
                if next.count == 1, !next[0].needsCheck, !revision { next[0].selected = true }
                self.priorCards = revision && !next.isEmpty ? before.cards : []
                if !before.cards.isEmpty && !revision { self.studio.parkCurrent() }
                self.studio.audience = remote ? options.audience : nil
                self.explicitRevision = false
                self.studio.cards = next
                self.remoteCardIDs = remote ? Set(next.map(\.id)) : []
                self.studio.request = input
                self.studio.consumed = true
                if !next.isEmpty && next.contains(where:{ $0.kind == .trade }) { self.studio.image = nil }
                self.studioExpanded = next.count > 3 || Set(next.map(\.kind)).count > 1
                self.report = report
                self.assistantReply = AssistantAnswer(reply:reply,sources:sources)
                self.assistantSession.append(.init(role:"user",text:input))
                self.assistantSession.append(.init(role:"assistant",text:reply))
                self.assistantSession = Array(self.assistantSession.suffix(80))
                self.assistantInput = ""
                self.update { w in
                    w.local.assistantLog = Array(([self.day.iso + " · " + route] + (w.local.assistantLog ?? [])).prefix(80))
                    if settings.keepChat {
                        w.local.assistant = self.assistantSession
                        w.local.workInProgress?["assistant-text"] = nil
                    }
                }
                if settings.keepChat { self.stash(self.studio,key:"studio") }
            } catch {
                if !Task.isCancelled {
                    self.message = error.localizedDescription
                    if settings.keepChat {
                        self.stash(input,key:"assistant-text")
                        self.stash(before,key:"studio")
                    }
                }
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
    private static func compatible(_ prompt: String, preferences: Preferences) async throws -> String {
        _ = try StudioProvider.compatibleURL(preferences.endpoint)
        let request = try StudioProvider.compatible(prompt,preferences:preferences,key:Secret.modelKey.read())
        return try StudioProvider.reply(try await HTTPSClient.shared.perform(request))
    }
}

import SwiftUI
import Charts
import PhotosUI
import UniformTypeIdentifiers

// Ask the system for a private import copy. A provider-backed file may
// otherwise still be downloading or require coordinated in-place access.
private struct AssistantDocumentPicker: UIViewControllerRepresentable {
    let finish: (URL?) -> Void
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private var completion: ((URL?) -> Void)?
        init(_ completion: @escaping (URL?) -> Void) { self.completion = completion }
        private func complete(_ url: URL?) {
            let deliver = completion
            completion = nil
            deliver?(url)
        }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            complete(urls.first)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { complete(nil) }
    }
    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes:[.image,.pdf,.plainText,.text],asCopy:true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}

struct AssistantDeck: View {
    @Binding var attachments: Bool
    @Environment(AppStore.self) private var app
    @State private var file = false
    @State private var photo: PhotosPickerItem?
    @State private var edit: UUID?
    @State private var page = 0
    @State private var plan = ""
    @State private var project = ""
    @State private var confirm = false
    @State private var confirmationCards: [AssistantCard] = []
    @State private var confirmClear = false
    @State private var clear = false
    @Binding var working: Bool
    let menuInset: CGFloat
    @State private var picking = false
    @State private var link = false
    @State private var address = ""
    @State private var readID: UUID?
    @State private var readTask: Task<(String,Data?),Error>?
    @State private var sharedIDs: [UUID] = []
    @State private var removeShare = false
    @Environment(\.scenePhase) private var phase
    private var cards: [AssistantCard] { app.studio.cards }
    private var selected: [AssistantCard] { cards.filter(\.selected) }
    private var stages: [String] {
        cards.reduce(into:[String]()) { list, card in
            if let name = card["分组"].nonempty, !list.contains(name) { list.append(name) }
        }
    }
    private var submitTitle: String {
        if selected.isEmpty { return "勾选要保存的项目" }
        if cards.count == 1 {
            switch cards[0].kind {
            case .task: return "添加待办"
            case .note: return "保存手记"
            case .article: return "保存文章"
            case .review: return "保存复盘"
            case .trade,.flow: return "确认记录"
            default: break
            }
        }
        if cards.allSatisfy({ $0.kind == .task }) { return "添加 \(selected.count) 项待办" }
        return "确认保存 \(selected.count) 项"
    }
    private var thread: [AssistantMessage] {
        guard !app.isLocked else { return [] }
        let messages = app.assistantSession
        if app.assistantReply != nil && messages.last?.role == "assistant" { return Array(messages.dropLast(2)) }
        return messages
    }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            if app.isLocked {
                Button("解锁投资查询和记录") {
                    if app.prefs.useBiometrics {
                        if let request = app.beginAuthentication() { Task { _ = await app.authorizeFunds(request) } }
                    } else { app.revealFigures() }
                }
            }
            if !app.studio.material.isEmpty && cards.isEmpty {
                Button("丢弃材料",role:.destructive) { clear = true }
            }
            if !sharedIDs.isEmpty {
                HStack {
                    Button("导入最早分享 · 待处理 \(sharedIDs.count)") { importShare() }
                        .disabled(working || app.assistantBusy || !cards.isEmpty || !app.studio.material.isEmpty || !app.assistantInput.isEmpty)
                    Spacer()
                    Button("移除",role:.destructive) { removeShare = true }.disabled(working)
                }.cx(13)
            }
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    if thread.isEmpty && cards.isEmpty && app.assistantReply == nil && app.studio.material.isEmpty && !app.assistantBusy {
                        VStack(alignment:.leading,spacing:8) {
                            Text("今天想安排什么？").cx(17,.semibold)
                            Text("输入日程生成待办，或点图表查看本机简报。草稿确认后才会保存。").cx(15)
                                .foregroundStyle(Color.muted)
                        }.padding(.vertical,16)
                    }
                    ForEach(thread) { message in
                        let mine = message.role == "user"
                        let saved = message.role == "receipt"
                        HStack(alignment:.top) {
                            if saved { Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.green) }
                            Text(message.text).cx(15).textSelection(.enabled)
                        }.padding(11)
                            .background(mine || saved ? Color.surfaceTint : Color.clear,in:RoundedRectangle(cornerRadius:18))
                            .frame(maxWidth:.infinity,alignment:mine ? .trailing : .leading)
                    }
                    if !app.studio.material.isEmpty { material.id("material") }
                    if !app.revisionCards.isEmpty {
                        DisclosureGroup("将附带当前原卡 · 点此核对") {
                            ForEach(app.revisionCards) { row in
                                Text(row.kind.rawValue + " · " + row.values.keys.sorted().map { $0 + " " + row[$0] }.joined(separator:"，")).cx(13)
                            }
                            Button("取消附带") {
                                app.remoteCardIDs = []
                                app.explicitRevision = false
                                app.configureStudio { $0.context = false }
                            }
                        }
                    }
                    if cards.isEmpty, app.studio.parked != nil {
                        Button("恢复上次草稿（重新勾选）") {
                            app.studio.recover()
                            app.remoteCardIDs = []
                            app.assistantReply = nil
                            app.report = LocalReport()
                        }.disabled(app.assistantBusy)
                    }
                    if let input = app.studio.request.nonempty, app.assistantReply != nil {
                        Button {
                            if app.assistantInput.isEmpty { app.assistantInput = input }
                        } label: { Text(input).cx(15).padding(10).background(Color.surfaceTint,in:RoundedRectangle(cornerRadius:14)) }
                            .disabled(!app.assistantInput.isEmpty).cxID("assistant.reuse").accessibilityHint("再次填入输入框")
                            .frame(maxWidth:.infinity,alignment:.trailing)
                    }
                    if let answer = app.assistantReply {
                        Text(answer.reply).cx(15).textSelection(.enabled)
                        ForEach(answer.sources.indices,id:\.self) { i in
                            if let url = URL(string:answer.sources[i]) { Link(url.host ?? "查看来源",destination:url) }
                        }
                        if answer.action != nil { Button("核对草稿") { app.actOnAnswer() }.cxID("assistant.review") }
                    }
                    if !app.report.text.isEmpty { report }
                    else if let answer = app.assistantReply, cards.isEmpty && answer.action == nil,
                            app.assistantContext.section != nil || !app.studio.material.isEmpty ||
                            app.studio.request.contains("手记") || app.studio.request.contains("笔记") {
                        Button("整理为手记草稿") {
                            app.studio.cards = [AssistantCard(kind:.note,
                                values:["标题":String(answer.reply.prefix(30)),"正文":answer.reply,"来源":app.studio.source],
                                original:app.studio.material,external:true)]
                        }
                    }
                    if !cards.isEmpty { deck.disabled(app.assistantBusy) }
                    if working {
                        HStack {
                            ProgressView("正在读取材料…")
                            if readID != nil { Button("取消读取") { cancelRead() } }
                        }
                    }
                    if app.assistantBusy {
                        Text(app.assistantInput).cx(15).frame(maxWidth:.infinity,alignment:.trailing)
                        ProgressView(app.studioProgress)
                    }
                    Color.clear.frame(height:1).id("thread.end")
                }.frame(maxWidth:.infinity,alignment:.leading).disabled(app.assistantBusy)
            }.cxID("assistant.thread").defaultScrollAnchor(.bottom).scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
            .onChange(of:app.assistantBusy) { _,_ in proxy.scrollTo("thread.end",anchor:.bottom) }
            .onChange(of:app.studio.material.isEmpty) { _, empty in if !empty { proxy.scrollTo("material",anchor:.center) } }
            .onChange(of:app.assistantSession.count) { _,_ in proxy.scrollTo("thread.end",anchor:.bottom) }
            }
            // Keep the completion action reachable when the keyboard scrolls the card header away.
            if let id = edit, let editing = cards.first(where: { $0.id == id }) {
                Button("完成编辑") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    edit = nil
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .cxID("studio.edit." + editing.title)
                .disabled(app.assistantBusy)
            }
            if !cards.isEmpty && page > 0 {
                Button("返回汇总并核对") { page = 0 }.buttonStyle(CapsuleActionStyle())
            } else if !cards.isEmpty {
                Button(submitTitle) {
                    confirmationCards = selected; confirm = true
                }.buttonStyle(CapsuleActionStyle()).disabled(selected.isEmpty || working || app.assistantBusy || !app.assistantInput.isEmpty || selected.contains { $0.question != nil || ($0.needsCheck && !$0.reviewed) })
                    .cxID("studio.accept")
            }
        }.cx(14).foregroundStyle(Color.ink)
        .overlay(alignment:.bottomLeading) {
            if attachments {
                ZStack(alignment:.bottomLeading) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { attachments = false }
                    tools.padding(.leading,menuInset)
                }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottomLeading)
                    .transition(.scale(scale:0.82,anchor:.bottomLeading).combined(with:.opacity))
            }
        }
        .onDisappear { cancelRead() }
        .photosPicker(isPresented:$picking,selection:$photo,matching:.images)
        .sheet(isPresented:$link) {
            NavigationStack {
                Form {
                    TextField("https://",text:$address).keyboardType(.URL).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().cxID("link.url")
                    Text("读取网页正文，发送给助手前可核对。")
                }.navigationTitle("添加链接").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement:.cancellationAction) { Button("取消") { link = false }.cxID("link.cancel") }
                        ToolbarItem(placement:.confirmationAction) {
                            Button("读取") {
                                let url = address.trimmed
                                link = false
                                load(source:url) {
                                    let article = try await ClippedArticle.read(url)
                                    return (String(article.content.prefix(12000)),nil)
                                }
                            }.disabled(address.trimmed.isEmpty).cxID("link.read")
                        }
                    }
            }.presentationDetents([.medium,.large])
        }
        .onChange(of:app.assistantBusy) { _, busy in if busy { attachments = false } }
        .sheet(isPresented:$file) {
            AssistantDocumentPicker { url in
                file = false
                guard let url else { return }
                load {
                    let properties = try url.resourceValues(forKeys:[.fileSizeKey,.contentTypeKey,.isRegularFileKey])
                    guard properties.isRegularFile == true, let size = properties.fileSize, size <= 10_000_000 else {
                        throw ChaoXiError.invalid("请选择不超过 10 MB 的文件。")
                    }
                    return try AssistantImport.extract(Data(contentsOf:url),type:properties.contentType ?? .data)
                }
            }.ignoresSafeArea()
        }
        .onChange(of:phase,initial:true) { _, state in
            if state == .active { refreshShares() }
        }
        .confirmationDialog("删除收件箱中最早一份分享？",isPresented:$removeShare,titleVisibility:.visible) {
            Button("删除",role:.destructive) {
                if let first = sharedIDs.first {
                    do { try ShareInbox.shared().remove(first); refreshShares() }
                    catch { app.message = error.localizedDescription }
                }
            }
        }
        .onChange(of:photo) { _, item in
            guard let item else { return }
            load {
                guard let data = try await item.loadTransferable(type:Data.self) else { throw URLError(.cannotDecodeContentData) }
                return try AssistantImport.extract(data,type:.image)
            }
            photo = nil
        }
        .onChange(of:cards.map(\.id)) { _,_ in page = 0; edit = nil }
        .confirmationDialog("请核对本次变更",isPresented:$confirm,titleVisibility:.visible) {
            Button("确认写入 \(selected.count) 项",role:selected.contains(where:{ $0.kind == .delete || $0.kind == .removeTrade }) ? .destructive : nil) {
                guard selected == confirmationCards, app.assistantInput.isEmpty else { return }
                if selected.contains(where:\.clearing) {
                    Task { @MainActor in
                        await Task.yield()
                        if selected == confirmationCards { confirmClear = true }
                    }
                }
                else { app.acceptCards() }
            }
        } message: { Text(confirmationCards.map(\.confirmationText).joined(separator:"\n")) }
        .alert("单独确认清空字段",isPresented:$confirmClear) {
            Button("取消",role:.cancel) {}
            Button("确认清空并保存",role:.destructive) {
                guard selected == confirmationCards, app.assistantInput.isEmpty else { return }
                app.acceptCards(confirmedClears:confirmationCards)
            }
        } message: { Text(confirmationCards.filter(\.clearing).map(\.confirmationText).joined(separator:"\n")) }
        .confirmationDialog("丢弃当前草稿？",isPresented:$clear,titleVisibility:.visible) {
            Button("丢弃",role:.destructive) {
                app.isolateStudio()
                app.studio = app.studio.remaining
                app.priorCards = []
                app.report = LocalReport()
                app.assistantReply = nil
                if app.studio.parked != nil && app.prefs.keepChat { app.stash(app.studio,key:"studio") }
                else { app.discard("studio") }
            }
        }
    }
    private func refreshShares() {
        guard app.testClock == nil else { return }
        sharedIDs = (try? ShareInbox.shared().identifiers()) ?? []
    }
    private func importShare() {
        guard let id = sharedIDs.first else { return }
        let generation = UUID()
        app.studioGeneration = generation
        let before = app.studio
        let account = app.workspace.local.pairedID
        working = true
        Task {
            defer { working = false }
            do {
                let inbox = try ShareInbox.shared()
                let (text,image,link) = try await Task.detached(priority:.userInitiated) { () throws -> (String,Data?,Bool) in
                    let capture = try inbox.get(id)
                    switch capture.kind {
                    case .text,.link: return (String(decoding:capture.content,as:UTF8.self),nil,capture.kind == .link)
                    case .photo,.pdf:
                        let value = try AssistantImport.extract(capture.content,type:capture.kind == .photo ? .image : .pdf)
                        return (value.0,value.1,false)
                    }
                }.value
                guard app.studioGeneration == generation, app.studio == before, app.assistantOpen, account == app.workspace.local.pairedID, !app.assistantBusy,
                      app.studio.material.isEmpty, app.assistantInput.isEmpty, cards.isEmpty else { return }
                if link { app.assistantInput = text }
                else { app.studio.consumed = nil; app.studio.material = text; app.studio.image = image }
                if app.prefs.keepChat {
                    let saved: Bool
                    if link {
                        app.stash(text,key:"assistant-text")
                        saved = app.unpack(String.self,key:"assistant-text") == text
                    } else {
                        app.stash(app.studio,key:"studio")
                        saved = app.unpack(StudioDraft.self,key:"studio") == app.studio
                    }
                    if saved { try inbox.remove(id); refreshShares() }
                } else { app.notice("已读取，未开启保稿，请在核对后手动移除分享。") }
            } catch { app.message = error.localizedDescription }
        }
    }
    private func cancelRead() {
        guard readID != nil else { return }
        readTask?.cancel()
        readTask = nil
        readID = nil
        working = false
    }
    private func load(source:String = "", _ operation: @escaping @Sendable () async throws -> (String,Data?)) {
        guard !working, app.assistantOpen, !app.assistantBusy else { return }
        let generation = UUID()
        app.studioGeneration = generation
        let before = app.studio
        let account = app.workspace.local.pairedID
        working = true
        attachments = false
        readID = generation
        let task = Task.detached(priority:.userInitiated,operation:operation)
        readTask = task
        Task {
            try? await Task.sleep(for:.seconds(30))
            guard readID == generation else { return }
            cancelRead()
            if app.assistantOpen { app.message = "读取材料超时，请重试。" }
        }
        Task {
            let result = await task.result
            guard readID == generation else { return }
            cancelRead()
            guard generation == app.studioGeneration, account == app.workspace.local.pairedID,
                  app.assistantOpen, before == app.studio, !app.assistantBusy else { return }
            do {
                let (text,image) = try result.get()
                app.studio.parkCurrent()
                app.studio = app.studio.remaining
                app.remoteCardIDs = []
                app.explicitRevision = false
                app.priorCards = []
                app.report = LocalReport()
                app.assistantReply = nil
                app.studio.image = image
                app.studio.material = text
                app.studio.source = source
                if !source.isEmpty && (app.assistantInput.trimmed == source || app.assistantInput.trimmed.isEmpty) {
                    app.assistantInput = "总结文章，提取关键数据和风险"
                }
            } catch { app.message = error.localizedDescription }
        }
    }
    private func attachment(_ label:String, _ icon:String, _ id:String, action:@escaping () -> Void) -> some View {
        Button {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
            action()
        } label: {
            HStack(spacing:12) {
                Image(systemName:icon).font(.system(size:17,weight:.medium)).frame(width:24)
                Text(label).cx(16)
                Spacer(minLength:0)
            }.padding(.horizontal,14).frame(minHeight:44).contentShape(Rectangle())
        }.cxID(id)
    }
    private var tools: some View {
        VStack(spacing:0) {
            attachment("图片","photo","assistant.photo") { picking = true }
            attachment("文件","doc","assistant.document") { file = true }
            attachment("链接","link","assistant.link") {
                address = app.assistantInput.trimmed.hasPrefix("https://") ? app.assistantInput.trimmed : ""
                link = true
            }
            Divider().padding(.horizontal,12)
            Button { attachments = false } label: {
                Text("完成").cx(15,.medium).frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
            }.cxID("assistant.attach.done")
        }.buttonStyle(.plain).foregroundStyle(Color.primary)
            .frame(width:152).fixedSize(horizontal:false,vertical:true)
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:19,style:.continuous))
            .overlay { RoundedRectangle(cornerRadius:19,style:.continuous).strokeBorder(Color.primary.opacity(0.09)).allowsHitTesting(false) }
            .shadow(color:.black.opacity(0.08),radius:7,y:2)
            .disabled(working || app.assistantBusy)
    }
    private var material: some View {
        @Bindable var app = app
        return DisclosureGroup("引用 \(app.studio.material.count) 字 · 发送前可删改") {
            TextEditor(text:$app.studio.material).frame(height:110)
            if app.studio.consumed == true {
                Button("材料已停用 · 再次附带") { app.studio.consumed = nil }
            }
            if let url = URL(string:app.studio.source), url.scheme == "https" { Link("查看原文",destination:url) }
            HStack {
                Menu("分析方式") {
                    ForEach(["总结","翻译","提取数据与风险","提取待办","记录已成交交易","整理成手记"],id:\.self) { label in
                        Button(label) { app.studio.consumed = nil; app.assistantInput = label }
                    }
                }
                Spacer()
                Button("移除材料") { app.studio.material = ""; app.studio.image = nil; app.studio.source = "" }.disabled(!cards.isEmpty)
            }
        }
    }
    private var report: some View {
        VStack(alignment:.leading) {
            if !app.report.series.isEmpty {
                Chart(app.report.series) { point in
                    LineMark(x:.value("日期",point.date),y:.value("收益率 %",point.value))
                    PointMark(x:.value("日期",point.date),y:.value("收益率 %",point.value))
                }.frame(height:160).foregroundStyle(Color.action)
            }
            let maxValue = max(app.report.scale,app.report.bars.values.max() ?? 0)
            ForEach(app.report.bars.keys.sorted(),id:\.self) { key in
                ProgressView(key,value:max(0,app.report.bars[key] ?? 0),total:max(maxValue,1))
            }
            ForEach(app.report.links,id:\.key) { row in
                if row.isTrade, let id = row.stockId, let company = app.workspace.company(id),
                   !cards.contains(where:{ $0.existingTrade?.key == row.key }) {
                    Button("加入删除核对 · " + row.displayDate + " " + company.name,role:.destructive) {
                        app.studio.cards.append(.deletion(row,stock:company))
                    }
                }
                if let id = row.layoFollowUpID, let task = app.workspace.task(id) {
                    Button("跟踪待办 · " + task.title) {
                        app.hideAssistant()
                        app.openList(.list(task.done ? .logbook : .inbox))
                        app.editTask(id)
                    }
                }
                Button("查看 · " + row.headline) {
                    let records = app.report.links
                    app.hideAssistant()
                    app.presentRecord(row,among:records)
                }
            }
            Button("存为复盘草稿") {
                app.priorCards = cards
                app.studio.cards = [AssistantCard(kind:.review,values:["标题":String(app.report.text.prefix(24)),"正文":app.report.text])]
                app.report = LocalReport()
            }
        }
    }
    @ViewBuilder private var deck: some View {
        HStack {
            if cards.count > 1 {
                Text("已选 \(selected.count) / \(cards.count)").cx(14,.semibold)
            } else if !app.priorCards.isEmpty { Text("已更新原卡").cx(13,.semibold) }
            Button("丢弃",role:.destructive) { clear = true }.cx(12)
            Spacer()
            if !app.priorCards.isEmpty {
                Button("撤销修改") {
                    edit = nil
                    app.studio.cards = app.priorCards
                    app.priorCards = []
                }.cxID("studio.undo")
            }
        }
        if app.mayReauthorize {
            Button(app.explicitRevision ? "取消修改当前卡" : "修改当前卡 · 核对后附给" + app.studioOptions.provider.rawValue) {
                if app.explicitRevision {
                    app.explicitRevision = false
                    app.remoteCardIDs = []
                } else if app.studioOptions.provider == .plan && !PlanSession.shared.hasSession {
                    app.notice("请先核对登录身份，再修改当前卡。")
                } else { app.authorizeRevision() }
            }
        }
        if !stages.isEmpty {
            Picker("阶段",selection:$page) {
                Text("汇总").tag(0)
                ForEach(stages.indices,id:\.self) { i in Text(stages[i]).tag(i+1) }
            }
        }
        if cards.count > 1 && cards.contains(where:{ $0.kind == .task || $0.kind == .edit }) {
            DisclosureGroup("批改所选待办") {
                TextField("计划 yyyy-MM-dd",text:$plan)
                TextField("项目名称",text:$project)
                Button("应用到草稿") {
                    app.priorCards = cards
                    for i in cards.indices where cards[i].selected && [.task,.edit].contains(cards[i].kind) {
                        if !plan.isEmpty { app.studio.cards[i]["计划"] = plan }
                        if !project.isEmpty { app.studio.cards[i]["项目"] = project }
                    }
                }
            }
        }
        ForEach(cards) { card in
            if page == 0 || !stages.indices.contains(page-1) || card["分组"] == stages[page-1] {
                // A disappearing row can still be read during confirmation or a reorder.
                // Resolve its identity every time and ignore edits to a removed draft.
                let binding = Binding<AssistantCard>(
                    get: { app.studio.cards.first(where: { $0.id == card.id }) ?? card },
                    set: { updated in
                        guard updated.id == card.id,
                              let index = app.studio.cards.firstIndex(where: { $0.id == card.id }) else { return }
                        app.studio.cards[index] = updated
                    })
                StudioRow(card:binding,old:app.priorCards.first(where:{ $0.id == card.id }),edit:$edit)
            }
        }
    }
}

private struct StudioRow: View {
    @Environment(AppStore.self) private var app
    @Binding var card: AssistantCard
    @State private var searching = false
    private var securities: some View {
        VStack(alignment:.leading,spacing:8) {
            if !card.validSelection || edit == card.id {
                TextField("证券名称",text:Binding(get:{ card.securityName ?? card["标的"] },set:{
                    card.prepareSecurity(name:$0,code:card.securityCode ?? "")
                })).cxID("studio.security.name")
                TextField("准确代码（可选）",text:Binding(get:{ card.securityCode ?? "" },set:{
                    card.prepareSecurity(name:card.securityName ?? card["标的"],code:$0)
                })).autocorrectionDisabled().cxID("studio.security.code")
                Button(searching ? "检索中…" : "查询本机及东方财富") {
                    let snapshot = card
                    searching = true
                    Task { @MainActor in
                        defer { searching = false }
                        await app.verifyListing(snapshot) { query in
                            guard app.testClock == nil else { throw URLError(.notConnectedToInternet) }
                            return try await SecurityMatch.lookup(query)
                        }
                    }
                }.disabled(searching || app.isLocked || card.searchTerm.isEmpty).cxID("studio.security.lookup")
            }
            if !card.validSelection || edit == card.id {
                ForEach(card.candidates ?? []) { item in
                    Button { card.choose(item) } label: {
                        Label(item.label + " · " + item.source,systemImage:card.chosen == item ? "checkmark.circle.fill" : "circle")
                    }.disabled(searching).cxID("studio.security." + item.id)
                }
            }
            if card.validSelection, let item = card.chosen {
                Text(item.label + " · " + item.source).cx(13,.semibold)
                if card.kind == .trade && item.localID == nil {
                    Toggle("同时添加该标的到本机",isOn:Binding(get:{ card.allowNewStock == true },set:{
                        card.allowNewStock = $0
                        card.reviewed = false
                    }))
                }
            }
        }
    }
    let old: AssistantCard?
    @Binding var edit: UUID?
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                if app.studio.cards.count > 1 || card.needsCheck || !card.selected {
                    Button { card.selected.toggle() } label: {
                        Image(systemName:card.selected ? "checkmark.circle.fill" : "circle").foregroundStyle(Color.action)
                            .frame(width:30,height:34)
                    }.accessibilityLabel(card.selected ? "取消选择" : "选择").cxID("studio.select." + card.title)
                }
                if let index = app.studio.cards.firstIndex(where:{ $0.id == card.id }), index > 0 {
                    Button {
                        guard let current = app.studio.cards.firstIndex(where:{ $0.id == card.id }), current > 0 else { return }
                        app.priorCards = app.studio.cards
                        app.studio.cards.swapAt(current,current-1)
                        for i in app.studio.cards.indices { app.studio.cards[i].reviewed = false }
                    } label: { Image(systemName:"arrow.up") }
                    .accessibilityLabel("上移").cxID("studio.up." + card.title)
                }
                Text(card.kind.rawValue + " · " + card.title).cx(15,.semibold)
                    .foregroundStyle(old != nil && old?.title != card.title ? Color.action : Color.ink)
                Spacer()
                if edit != card.id {
                    Button {
                        app.priorCards = app.studio.cards
                        edit = card.id
                    } label: {
                        Image(systemName:"pencil")
                    }.accessibilityLabel("编辑").cxID("studio.edit." + card.title).disabled(card.kind == .removeTrade)
                }
            }
            if edit == card.id {
                Picker("类型",selection:$card.kind) {
                    ForEach(AssistantCard.Kind.allCases.filter { $0 != .removeTrade },id:\.self) { Text($0.rawValue).tag($0) }
                }.cxID("studio.kind").onChange(of:card.kind) { _,_ in
                    card.selected = false
                    card.reviewed = false
                    card.clearFields = nil
                    if card.securityCard { card.prepareSecurity(name:"",code:"") }
                    card.resolve(in:app.workspace)
                }
            }
            if card.securityCard { securities }
            if let question = card.question { Text(question).foregroundStyle(Color.action) }
            ForEach(card.kind.fields.filter { !card.securityCard || !["标题","代码","标的","市场","币种"].contains($0) },id:\.self) { key in
                if edit == card.id {
                    HStack {
                        Text(key).foregroundStyle(Color.muted)
                        TextField(key,text:Binding(get:{ card[key] },set:{
                            card[key] = $0
                            if key == "原题" { card.resolve(in:app.workspace) }
                        }),axis:.vertical).multilineTextAlignment(.trailing).cxID("studio.field." + key)
                    }.thinLine()
                } else if !card[key].isEmpty && key != "标题" {
                    HStack {
                        Text(key).cx(12).foregroundStyle(Color.muted)
                        Spacer()
                        if let previous = old?[key], previous != card[key] {
                            Text(previous).strikethrough().foregroundStyle(Color.muted)
                            Text(card[key]).foregroundStyle(Color.action).background(Color.surfaceTint)
                        } else { Text(card[key]) }
                    }.thinLine()
                }
            }
            if card.kind == .edit {
                ForEach(["备注","计划","截止","提醒","重复","清单","标签"],id:\.self) { field in
                    if edit == card.id || card.clearFields?.contains(field) == true {
                        Toggle("清空" + field,isOn:Binding(get:{ card.clearFields?.contains(field) == true },set:{ flag in
                            var fields = card.clearFields ?? []
                            if flag { fields.insert(field); card[field] = "" } else { fields.remove(field) }
                            card.clearFields = fields
                            card.reviewed = false
                        }))
                    }
                }
            }
            if card.kind == .removeTrade {
                Text("将移入回收站，持仓与收益会重新计算").foregroundStyle(Color.danger)
            }
            if let source = card["来源"].nonempty, let url = try? HTTPSClient.address(source,allowQuery:true) {
                Link("查看原文",destination:url)
            }
            if card.kind == .flow && card["类别"] == "分红" && card.external == nil {
                Toggle("已按实际到账核实税后净额与归属",isOn:Binding(
                    get:{ card.manualNet == card.dividendIdentity },
                    set:{ card.manualNet = $0 ? card.dividendIdentity : nil; card.reviewed = false }))
                    .disabled(card.dividendIdentity.contains(where:{ $0.isEmpty }))
            }
            if card.kind.financial, !card.original.isEmpty {
                DisclosureGroup("核对本笔来源") { Text(card.original).cx(13).textSelection(.enabled) }
            }
            if card.kind == .trade {
                if let data = card.evidence ?? app.studio.image, let image = UIImage(data:data) {
                    Text("保存后原图仅在本机，换机前请在同步与数据中加密导出。").cx(12).foregroundStyle(Color.muted)
                    DisclosureGroup("对照原始凭证") { Image(uiImage:image).resizable().scaledToFit() }
                }
                if let r = try? card.trade(in:app.workspace), let currency = r.priceCurrency,
                   let amounts = try? r.amounts(currency:currency) {
                    let net = amounts.fee.map { amounts.gross + (r.type == "buy" ? $0 : -$0) }
                    HStack {
                        Text(r.type == "buy" ? "合计支出" : "合计收入")
                        Spacer()
                        Text(Figures.cash(net,currency)).foregroundStyle(Color.action).monospacedDigit()
                    }.cx(15,.semibold)
                    if currency != "CNY" { Text("折合人民币 " + Figures.cash(amounts.netCNY)).cx(12) }
                } else { Text("请补齐实际成交信息，未成交不入账").foregroundStyle(Color.danger) }
            }
            if [.note,.review,.idea,.article].contains(card.kind) {
                if !card.original.isEmpty {
                    Toggle("保留" + card.originalLabel,isOn:$card.keepOriginal)
                    if card.keepOriginal { Text(card.original).cx(13).foregroundStyle(Color.muted).textSelection(.enabled) }
                }
                if card["跟踪待办"].isEmpty {
                    Button("添加跟踪待办") { card["跟踪待办"] = "跟踪 · " + card.title; edit = card.id }
                } else {
                    Button("移除跟踪待办",role:.destructive) { card["跟踪待办"] = "" }
                }
            }
            if [.task,.edit].contains(card.kind) && !card["项目"].isEmpty {
                Toggle("允许新建缺少的项目和分组",isOn:$card.createProject)
                    .onChange(of:card.createProject) { _,_ in card.reviewed = false }
            }
            if card.needsCheck {
                Toggle("已核对这项" + card.kind.rawValue,isOn:$card.reviewed).cxID("studio.review." + card.kind.rawValue)
            }
        }.padding(13).plate(16)
    }
}

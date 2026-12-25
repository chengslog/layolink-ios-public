import SwiftUI
import Charts
import PhotosUI
import UniformTypeIdentifiers

struct AssistantDeck: View {
    let viewportHeight: CGFloat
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
    @State private var working = false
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
    private var height: CGFloat {
        let overhead: CGFloat = 238 + (sharedIDs.isEmpty ? 0 : 34) + (app.isLocked ? 35 : 0)
        let available = max(72,viewportHeight - overhead)
        if app.studioExpanded { return available }
        if cards.isEmpty && app.assistantReply == nil { return min(available,app.studio.material.isEmpty ? 62 : 160) }
        return min(available, min(viewportHeight * 0.48, CGFloat(175 + 80 * cards.count) + (cards.first?.kind.financial == true ? 110 : 0)))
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
            if cards.isEmpty { tools }
            if !sharedIDs.isEmpty {
                HStack {
                    Button("导入最早分享 · 待处理 \(sharedIDs.count)") { importShare() }
                        .disabled(working || app.assistantBusy || !cards.isEmpty || !app.studio.material.isEmpty || !app.assistantInput.isEmpty)
                    Spacer()
                    Button("移除",role:.destructive) { removeShare = true }.disabled(working)
                }.cx(13)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    if !app.studio.material.isEmpty { material }
                    if !app.revisionCards.isEmpty {
                        DisclosureGroup("将附带当前原卡 · 点此核对") {
                            ForEach(app.revisionCards) { row in
                                Text(row.kind.rawValue + " · " + row.values.keys.sorted().map { $0 + " " + row[$0] }.joined(separator:"，")).cx(13)
                            }
                            Button("取消附带") { app.configureStudio { $0.context = false } }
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
                    if !app.priorCards.isEmpty, app.studioOptions.context,
                       let previous = app.assistantSession.dropLast(2).last(where:{ $0.role == "user" }),
                       previous.text != app.studio.request {
                        Text(previous.text).cx(13).padding(9).background(Color.surfaceTint,in:RoundedRectangle(cornerRadius:14))
                            .frame(maxWidth:.infinity,alignment:.trailing)
                    }
                    if let input = app.studio.request.nonempty {
                        Text(input).cx(14).padding(10).background(Color.surfaceTint,in:RoundedRectangle(cornerRadius:14))
                            .frame(maxWidth:.infinity,alignment:.trailing)
                    }
                    if let answer = app.assistantReply {
                        Text(answer.reply).cx(14).textSelection(.enabled)
                        ForEach(answer.sources.indices,id:\.self) { i in
                            if let url = URL(string:answer.sources[i]) { Link(url.host ?? "查看来源",destination:url) }
                        }
                        if answer.action != nil { Button("核对草稿") { app.actOnAnswer() }.cxID("assistant.review") }
                    }
                    if !app.report.text.isEmpty { report }
                    else if let answer = app.assistantReply, cards.isEmpty && answer.action == nil {
                        Button("整理为手记草稿") {
                            app.studio.cards = [AssistantCard(kind:.note,
                                values:["标题":String(answer.reply.prefix(30)),"正文":answer.reply,"来源":app.studio.source],
                                original:app.studio.material,external:true)]
                        }
                    }
                    if !cards.isEmpty { deck.disabled(app.assistantBusy) }
                    if app.assistantBusy || working { ProgressView("正在整理…") }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.frame(height:height).scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
            if !cards.isEmpty && page > 0 {
                Button("返回汇总并核对") { page = 0 }.buttonStyle(CapsuleActionStyle())
            } else if !cards.isEmpty {
                Button(submitTitle) {
                    if cards.count > 1 || selected.contains(where:\.needsCheck) { confirmationCards = selected; confirm = true }
                    else { app.acceptCards() }
                }.buttonStyle(CapsuleActionStyle()).disabled(selected.isEmpty || app.assistantBusy || !app.assistantInput.isEmpty || selected.contains { $0.needsCheck && !$0.reviewed })
                    .cxID("studio.accept")
            }
        }.cx(14).foregroundStyle(Color.ink)
        .fileImporter(isPresented:$file,allowedContentTypes:[.image,.pdf,.plainText,.text]) { result in
            do {
                let url = try result.get()
                load {
                    let ok = url.startAccessingSecurityScopedResource()
                    defer { if ok { url.stopAccessingSecurityScopedResource() } }
                    let properties = try url.resourceValues(forKeys:[.fileSizeKey,.contentTypeKey])
                    guard let size = properties.fileSize, size <= 10_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
                    return try AssistantImport.extract(Data(contentsOf:url),type:properties.contentType ?? .data)
                }
            } catch { app.message = error.localizedDescription }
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
    private func load(_ operation: @escaping @Sendable () async throws -> (String,Data?)) {
        let generation = UUID()
        app.studioGeneration = generation
        let before = app.studio
        let account = app.workspace.local.pairedID
        working = true
        Task {
            defer { working = false }
            do {
                let (text,image) = try await Task.detached(priority:.userInitiated,operation:operation).value
                guard generation == app.studioGeneration, account == app.workspace.local.pairedID, app.assistantOpen, before == app.studio, !app.assistantBusy else { return }
                app.studio.image = image
                app.studio.consumed = nil; app.studio.material = text
                app.studio.source = ""
            } catch { app.message = error.localizedDescription }
        }
    }
    private var tools: some View {
        HStack(spacing:14) {
            Menu {
                ForEach(LocalReport.commands,id:\.self) { command in
                    Button(command) {
                        app.assistantInput = command
                        app.submitStudio(include:false)
                    }
                }
            } label: { Label("查询",systemImage:"chart.bar") }
            PhotosPicker(selection:$photo,matching:.images) { Image(systemName:"photo") }.accessibilityLabel("图片票据").disabled(!cards.isEmpty)
            Button { file = true } label: { Image(systemName:"doc") }.accessibilityLabel("导入文档").disabled(!cards.isEmpty)
            Button {
                let address = app.assistantInput.trimmed
                let generation = UUID()
                app.studioGeneration = generation
                let account = app.workspace.local.pairedID
                let draft = app.studio
                Task {
                    do {
                        let article = try await ClippedArticle.read(address)
                        guard generation == app.studioGeneration, account == app.workspace.local.pairedID, draft == app.studio, app.assistantOpen, !app.assistantBusy, app.assistantInput.trimmed == address else { return }
                        app.studio.image = nil
                        app.studio.source = address
                        app.studio.consumed = nil; app.studio.material = String(article.content.prefix(12000))
                        app.assistantInput = "总结文章，提取关键数据和风险"
                    } catch { app.message = error.localizedDescription }
                }
            } label: { Image(systemName:"link") }.accessibilityLabel("读取输入框里的链接").disabled(!cards.isEmpty)
            Spacer()
            Button { clear = true } label: { Image(systemName:"trash") }.accessibilityLabel("丢弃草稿")
            Button { app.studioExpanded.toggle() } label: {
                Image(systemName:app.studioExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }.accessibilityLabel("切换全屏")
        }.foregroundStyle(Color.action).disabled(working || app.assistantBusy)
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
        @Bindable var app = app
        HStack {
            if cards.count > 1 {
                Text("已选 \(selected.count) / \(cards.count)").cx(14,.semibold)
            } else if !app.priorCards.isEmpty { Text("已更新原卡").cx(13,.semibold) }
            if app.studioOptions.provider != .local {
                Button(app.studioOptions.context ? "追改时附原卡" : "多轮修改") {
                    app.configureStudio { $0.context.toggle() }
                }.cx(12).foregroundStyle(Color.action)
            }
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
        ForEach($app.studio.cards) { $card in
            if page == 0 || !stages.indices.contains(page-1) || card["分组"] == stages[page-1] {
                StudioRow(card:$card,old:app.priorCards.first(where:{ $0.id == card.id }),edit:$edit)
            }
        }
    }
}

private struct StudioRow: View {
    @Environment(AppStore.self) private var app
    @Binding var card: AssistantCard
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
                Button {
                    if edit == card.id { edit = nil }
                    else { app.priorCards = app.studio.cards; edit = card.id }
                } label: {
                    Image(systemName:edit == card.id ? "checkmark" : "pencil")
                }.accessibilityLabel("编辑").cxID("studio.edit." + card.title).disabled(card.kind == .removeTrade)
            }
            if edit == card.id {
                Picker("类型",selection:$card.kind) {
                    ForEach(AssistantCard.Kind.allCases.filter { $0 != .removeTrade },id:\.self) { Text($0.rawValue).tag($0) }
                }.cxID("studio.kind").onChange(of:card.kind) { _,_ in
                    card.selected = false
                    card.reviewed = false
                    card.clearFields = nil
                    card.resolve(in:app.workspace)
                }
            }
            ForEach(card.kind.fields,id:\.self) { key in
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
            if !card.kind.taskAction && !card.kind.financial {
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

import SwiftUI
import Charts
import UniformTypeIdentifiers

// Use resolved colors for text actions instead of a platform opacity
// multiplier. A disabled action still has to read on light and dark glass.
private struct StudioInlineAction: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var danger = false
    func makeBody(configuration: Configuration) -> some View {
        let foreground: Color = !enabled ? .btnStrongDisabledFg : danger ? .danger : .action
        let fill: Color = !enabled ? .btnStrongDisabledBg
            : configuration.isPressed ? (danger ? .surfaceDanger : .surfaceTint) : .clear
        configuration.label.foregroundStyle(foreground)
            .padding(.horizontal, 8).frame(minHeight: 30)
            .background(fill, in: Capsule()).hitArea()
    }
}

struct ConversationBubble: View {
    let text:String
    let mine:Bool
    var body:some View {
        if mine {
            Text(verbatim:text).cx(16).lineSpacing(3).foregroundStyle(Color.ink)
                .padding(.horizontal,14).padding(.vertical,10)
                .background(Color.surfaceTint,in:RoundedRectangle(cornerRadius:19))
                .padding(.leading,32).frame(maxWidth:.infinity,alignment:.trailing)
        } else {
            let blocks = JournalBlock.parse(text)
            VStack(alignment:.leading,spacing:11) {
                ForEach(blocks.indices,id:\.self) { i in
                    if case .picture(let label,_) = blocks[i] {
                        Text(verbatim:label).foregroundStyle(Color.muted)
                    } else {
                        JournalReading(block:blocks[i],size:16)
                    }
                }
            }.padding(.horizontal,4).padding(.vertical,7).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
}

struct AssistantDeck: View {
    @Environment(AppStore.self) private var app
    @State private var awayFromEnd = false
    @State private var lastSave: SavedEntries?
    @State private var reediting: AssistantCard?
    @State private var updating = false
    @State private var reportWithFigures = false
    @State private var edit: UUID?
    @State private var page = 0
    @State private var plan = ""
    @State private var project = ""
    @State private var confirm = false
    @State private var confirmationCards: [AssistantCard] = []
    @State private var confirmClear = false
    @State private var matchingRows: [UUID:TodoItem] = [:]
    @State private var showMatch = false
    @State private var cleared: [AssistantCard] = []
    @State private var clear = false
    @Binding var working: Bool
    let hasPageReference: Bool
    let attachmentReader: AssistantAttachmentReader
    @State private var articleAttachment: UUID?
    @State private var sharedIDs: [UUID] = []
    @State private var removeShare = false
    @Environment(\.scenePhase) private var phase
    private var cards: [AssistantCard] { app.studio.cards }
    private var selected: [AssistantCard] { cards.filter(\.selected) }
    private var needsReview: AssistantCard? {
        selected.first { $0.question != nil || ($0.needsCheck && !$0.reviewed) }
    }
    private var selectedCount: String {
        let dangerous = selected.filter { $0.kind.destructive }.count
        let count = "已选 \(selected.count) / \(cards.count) 项"
        return dangerous == 0 ? count : count + "（含 \(dangerous) 项删除）"
    }
    @Environment(\.accessibilityReduceMotion) private var reduced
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
        if !app.assistantBusy && app.assistantReply != nil && messages.last?.role == "assistant" { return Array(messages.dropLast(2)) }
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
            if !sharedIDs.isEmpty {
                HStack {
                    Button("导入最早分享 · 待处理 \(sharedIDs.count)") { importShare() }
                        .disabled(working || app.assistantBusy || !cards.isEmpty || !app.studio.pendingAttachments.isEmpty || !app.assistantInput.isEmpty)
                    Spacer()
                    Button("移除",role:.destructive) { removeShare = true }.disabled(working)
                }.cx(13)
            }
            GeometryReader { viewport in
            ScrollViewReader { proxy in
            VStack(spacing: 6) {
            if cards.count > 1 { batchControls(proxy) }
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    if app.assistantSession.isEmpty && app.studio == StudioDraft() && app.assistantReply == nil &&
                        app.assistantInput.nonempty == nil && !hasPageReference && !app.assistantBusy && app.studioFailure == nil {
                        VStack(alignment:.leading,spacing:8) {
                            Text("新对话").cx(17, .semibold).accessibilityAddTraits(.isHeader).cxID("assistant.empty")
                            Text("输入日程生成待办，或输入“每日简报”查看本机简报。草稿确认后才会保存。").cx(15)
                                .foregroundStyle(Color.muted)
                        }.padding(.vertical,16)
                    }
                    ForEach(thread) { message in
                        chatRow(message).allowsHitTesting(!app.assistantBusy)
                    }
                    VStack(alignment:.leading,spacing:10) {
                    if app.assistantBusy {
                        if !app.sendingText.isEmpty {
                            ConversationBubble(text:app.sendingText,mine:true).cxID("assistant.pending")
                        }
                        if let text = app.streamingText.nonempty {
                            ConversationBubble(text:text,mine:false).cxID("assistant.streaming")
                        } else {
                            HStack(alignment:.center,spacing:9) {
                                ProgressView().controlSize(.small).frame(width:18,height:20)
                                Text(app.studioProgress).cx(15)
                            }.padding(.horizontal,12).padding(.vertical,9)
                                .background(Color.surfaceSoft,in:RoundedRectangle(cornerRadius:16)).cxID("assistant.loading")
                        }
                    } else {
                    if cards.isEmpty, app.studio.parked != nil {
                        Button("恢复上次草稿（重新勾选）") {
                            app.studio.recover()
                            app.remoteCardIDs = []
                            app.assistantReply = nil
                            app.report = LocalReport()
                        }.disabled(app.assistantBusy)
                    }
                    if let input = app.assistantSession.last(where:{ $0.role == "user" })?.text.nonempty, app.assistantReply != nil {
                        Button {
                            if app.assistantInput.isEmpty { app.assistantInput = app.studio.request }
                        } label: { ConversationBubble(text:input,mine:true) }
                            .buttonStyle(.plain).cxID("assistant.reuse").accessibilityHint("再次填入输入框")
                            .frame(maxWidth:.infinity,alignment:.trailing)
                    }
                    if let answer = app.assistantReply {
                        ConversationBubble(text:answer.reply,mine:false).textSelection(.enabled)
                        ForEach(answer.sources.indices,id:\.self) { i in
                            if let url = URL(string:answer.sources[i]) { Link(url.host ?? "查看来源",destination:url) }
                        }
                        if answer.action != nil { Button("核对草稿") { app.actOnAnswer() }.cxID("assistant.review") }
                    }
                    if !app.report.text.isEmpty {
                        if app.report.text != app.assistantReply?.reply {
                            Text(verbatim:app.report.text).cx(15).lineSpacing(4)
                                .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        }
                        report
                    }
                    if !cards.isEmpty {
                        Color.clear.frame(height:1).id("draft.start")
                        deck.disabled(app.assistantBusy)
                    }
                    if working {
                        HStack {
                            ProgressView("正在读取材料…")
                        }
                    }
                    }
                    }.frame(maxWidth:.infinity,alignment:.topLeading)
                        .id("turn.start")
                    Color.clear.frame(height:18).id("thread.end")
                        .onGeometryChange(for:Bool.self) { proxy in
                            proxy.frame(in:.named("assistant.scroll")).maxY > viewport.size.height + 100
                        } action: { awayFromEnd = $0 }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.cxID("assistant.thread").scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively).softScrollEdge()
                .coordinateSpace(name:"assistant.scroll")
                .overlay(alignment:.bottomTrailing) {
                    if awayFromEnd {
                        Button { proxy.scrollTo("thread.end",anchor:.bottom) } label: {
                            Image(systemName:"arrow.down").frame(width:44,height:44)
                                .background(.regularMaterial,in:Circle()).shadow(color:.black.opacity(0.08),radius:4)
                        }.accessibilityLabel("回到最新消息").cxID("assistant.bottom").padding(6)
                    }
                }
            .onAppear {
                if !thread.isEmpty { proxy.scrollTo(cards.isEmpty && app.assistantReply == nil ? "thread.end" : "turn.start",anchor:cards.isEmpty && app.assistantReply == nil ? .bottom : .top) }
            }
            .onChange(of:viewport.size.height) { old,height in
                if height < old && cards.isEmpty && !app.assistantBusy && app.assistantReply == nil {
                    proxy.scrollTo("thread.end",anchor:.bottom)
                }
            }
            .onChange(of:app.studioRun) { _, run in
                if run != nil { proxy.scrollTo("turn.start",anchor:.top) }
            }
            .onChange(of:app.assistantSession.last?.id) { _,_ in
                if app.assistantSession.last?.role == "receipt" { proxy.scrollTo("thread.end",anchor:.bottom) }
                else if app.assistantReply != nil { proxy.scrollTo("turn.start",anchor:.top) }
            }
            }
            }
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
            }
        }.cx(14).foregroundStyle(Color.ink)
        .onChange(of:app.report.text) { _, _ in reportWithFigures = false }
        .sheet(isPresented:Binding(get:{ articleAttachment != nil },set:{ if !$0 { articleAttachment = nil } })) {
            let generation = articleAttachment
            AssistantDocumentPicker(multiple:true) { urls in
                articleAttachment = nil
                guard generation == app.studioGeneration, !urls.isEmpty, app.assistantOpen,
                      !app.assistantBusy, !app.chatRequiresUnlock, app.spokenConversation == nil else { return }
                attachmentReader.add(urls.map(AssistantAttachmentSource.file),to:app)
                app.notice("原件已放入输入栏。说明希望如何修改文章后再发送。")
            }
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
        .onChange(of:cards.map(\.id)) { _,_ in page = 0; edit = nil }
        .alert("已有相同安排",isPresented:$showMatch) {
            Button("取消",role:.cancel) { matchingRows = [:] }
            Button(confirmationCards.first?.kind == .edit ? "仍然保存" : "仍然添加") {
                guard selected == confirmationCards, !app.assistantBusy else { return }
                saveCards(confirmedClears:cleared,allowing:matchingRows)
                matchingRows = [:]
            }
        } message: {
            Text(matchingRows.values.map { AssistantCard.TaskMatch(row:$0).summary }.sorted().joined(separator:"\n"))
        }
        .confirmationDialog("请核对本次变更",isPresented:$confirm,titleVisibility:.visible) {
            Button("确认写入 \(selected.count) 项",role:selected.contains(where:{ $0.kind == .delete || $0.kind == .removeTrade }) ? .destructive : nil) {
                guard selected == confirmationCards, !app.assistantBusy else { return }
                if selected.contains(where:\.clearing) {
                    let generation = app.studioGeneration
                    Task { @MainActor in
                        await Task.yield()
                        guard app.assistantOpen, generation == app.studioGeneration, !app.chatRequiresUnlock,
                              app.spokenConversation == nil, !app.assistantBusy else { return }
                        if selected == confirmationCards { confirmClear = true }
                    }
                }
                else { saveCards() }
            }
        } message: { Text(confirmationCards.map(\.confirmationText).joined(separator:"\n")) }
        .alert("单独确认清空字段",isPresented:$confirmClear) {
            Button("取消",role:.cancel) {}
            Button("确认清空并保存",role:.destructive) {
                guard selected == confirmationCards, !app.assistantBusy else { return }
                saveCards(confirmedClears:confirmationCards)
            }
        } message: { Text(confirmationCards.filter(\.clearing).map(\.confirmationText).joined(separator:"\n")) }
        .confirmationDialog("丢弃当前草稿？",isPresented:$clear,titleVisibility:.visible) {
            Button("丢弃",role:.destructive) {
                app.isolateStudio()
                app.studio = app.studio.remaining
                app.priorCards = []
                app.report = LocalReport()
                app.assistantReply = nil
                if (app.studio.parked != nil || app.studio.hasMaterial) && app.prefs.keepChat { app.stash(app.studio,key:"studio") }
                else { app.discard("studio") }
            }
        }
    }
    private struct SavedEntries {
        var entries: [AssistantCard]
        let before: LocalEdits
        var after: LocalEdits
        let history: [AssistantMessage]
        let date: String
    }
    private func submitCard() {
        guard !app.assistantBusy, !app.savingCards, !selected.isEmpty else { return }
        confirmationCards = selected
        if selected.count == 1, let card = selected.first, !card.kind.financial,
            !card.clearing, ![.delete,.removeTrade,.finish].contains(card.kind) {
            saveCards()
        } else { confirm = true }
    }
    private func saveCards(confirmedClears:[AssistantCard] = [], allowing duplicates:[UUID:TodoItem] = [:]) {
        guard !app.savingCards, !app.assistantBusy, !selected.isEmpty else { return }
        if duplicates.isEmpty {
            var matches = [UUID:TodoItem]()
            for card in selected {
                matches[card.id] = card.duplicate(in:app.workspace,day:app.day)?.row
            }
            if !matches.isEmpty {
                matchingRows = matches
                cleared = confirmedClears
                confirmationCards = selected
                showMatch = true
                return
            }
        }
        let batch = selected, before = app.workspace.local, history = app.assistantSession
        app.acceptCards(confirmedClears:confirmedClears,allowing:duplicates)
        if !batch.isEmpty && batch.allSatisfy({ entry in app.assistantSession.contains { $0.context == entry.id.uuidString && $0.role == "receipt" } }) {
            lastSave = SavedEntries(entries:batch,before:before,after:app.workspace.local,history:history,date:app.day.iso)
        }
    }
    private func undoBatch(_ saved:SavedEntries) {
        guard saved.after == app.workspace.local, !app.chatRequiresUnlock, !app.assistantBusy else { return }
        if app.perform(saved.entries.first?.kind == .edit ? "已撤销修改" : "已撤销本次添加",{ book in book.local = saved.before }) {
            app.assistantSession = saved.history
            lastSave = nil
            reediting = nil
        }
    }
    private func updateEntry() {
        guard let draft = reediting, var saved = lastSave,
              let index = saved.entries.firstIndex(where:{ $0.id == draft.id }),
              saved.date == app.day.iso, saved.after == app.workspace.local, !app.chatRequiresUnlock,
              !app.assistantBusy, app.studio.cards.isEmpty else { app.message = "修改失败，数据已变化，请从详情重新编辑。"; return }
        saved.entries[index] = draft
        var history = app.assistantSession
        guard let line = history.firstIndex(where:{ $0.context == draft.id.uuidString }) else { return }
        history[line].text = "已修改 · " + draft.confirmationText
        let day = app.day, unlocked = !app.isLocked
        if app.perform("已修改记录",{ book in
            let current = book.local
            book.local = saved.before
            try AssistantCard.apply(saved.entries,to:&book,on:day,unlocked:unlocked)
            book.local.assistantLog = current.assistantLog
            book.local.workInProgress = current.workInProgress
            if current.optionsValue.keepChat { book.local.assistant = history }
        }) {
            saved.after = app.workspace.local
            lastSave = saved
            app.assistantSession = history
            reediting = nil
        } else { app.message = "修改失败，草稿已保留。" + (app.message ?? "") }
    }
    @ViewBuilder private func chatRow(_ message:AssistantMessage) -> some View {
        let mine = message.role == "user"
        if message.role == "receipt" {
            let saved = lastSave
            let entry = saved?.entries.first { $0.id.uuidString == message.context }
            let current = entry != nil && saved?.after == app.workspace.local && !app.assistantBusy
            if let id = message.linkedTaskID, let row = app.workspace.task(id) {
                SavedTaskLine(row:row)
            } else if let draft = reediting, draft.id == entry?.id {
                let binding = Binding(get:{ reediting ?? draft },set:{ reediting = $0 })
                StudioRow(card:binding,old:entry,edit:$edit,disabled:!current,cancel:{ reediting = nil },accept:{ if draft.kind.financial { updating = true } else { updateEntry() } },isUpdate:true)
                    .confirmationDialog("保存对这条记录的更改？",isPresented:$updating,titleVisibility:.visible) {
                        Button("确认保存") { updateEntry() }
                    } message: { Text(draft.confirmationText) }
            } else {
                HStack {
                    Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.success)
                    if current, let entry, entry.proposalGroup == nil, saved?.entries.count == 1, cards.isEmpty, !entry.kind.taskAction, entry.kind != .removeTrade {
                        Button { reediting = entry } label: {
                            VStack(alignment:.leading,spacing:4) {
                                Text(entry.title).font(.body).lineLimit(2)
                                Text(entry.kind.rawValue + " · 已保存").font(.caption).foregroundStyle(Color.muted)
                            }
                        }.cxID("studio.reopen")
                    } else { Text(message.text).cx(15).lineLimit(3) }
                }.padding(11).plate(16)
            }
            if let key = message.linkedRecord, let row = app.workspace.record(key:key) {
                Button("查看记录") { app.hideAssistant(); app.presentRecord(row,among:[row]) }.hitArea(72,44)
            } else if let key = message.linkedGroup, let dir = Directory(rawValue:message.groupType ?? ""),
                      app.workspace.group(dir,id:key) != nil {
                Button("查看" + dir.rawValue) { app.hideAssistant(); app.openList(.directory(dir,key)) }.hitArea(72,44)
            } else if let account = message.linkedAccount, app.workspace.ledgerAccounts.contains(account) {
                Button("查看资金") { app.hideAssistant(); app.go(.funds) }.hitArea(72,44)
            } else if let key = message.linkedStock, app.workspace.company(key) != nil {
                Button("查看标的") { app.hideAssistant(); app.go(.company(key)) }.hitArea(72,44)
            }
            if let status = message.storage { Text(status).cx(12).foregroundStyle(Color.muted) }
            if current, let saved, saved.entries.last?.id == entry?.id, reediting == nil {
                Button(saved.entries.count > 1 ? "撤销本批添加" : "撤销") { undoBatch(saved) }
                    .foregroundStyle(Color.action).cxID("studio.undoSave")
            }
        } else {
            ConversationBubble(text:message.text,mine:mine).textSelection(.enabled)
        }
    }
    private func refreshShares() {
        guard app.testClock == nil else { return }
        sharedIDs = (try? ShareInbox.shared().identifiers()) ?? []
    }
    private func importShare() {
        guard let id = sharedIDs.first else { return }
        let generation = app.studioGeneration
        let before = app.studio
        let account = app.workspace.local.pairedID
        working = true
        Task {
            defer { if generation == app.studioGeneration { working = false } }
            do {
                let inbox = try ShareInbox.shared()
                let capture = try await Task.detached(priority: .userInitiated) { try inbox.get(id) }.value
                guard app.studioGeneration == generation, app.studio == before, app.assistantOpen,
                      account == app.workspace.local.pairedID, !app.assistantBusy, !app.chatRequiresUnlock,
                      app.spokenConversation == nil, app.studio.pendingAttachments.isEmpty,
                      app.assistantInput.isEmpty, cards.isEmpty else { return }
                var item: StudioAttachment
                switch capture.kind {
                case .text: item = .quote(String(decoding:capture.content,as:UTF8.self),name:"分享的文字")
                case .link: item = .init(kind:.link,name:"分享的链接",source:String(decoding:capture.content,as:UTF8.self),phase:.ready)
                case .photo: item = .init(kind:.photo,name:"分享的照片",size:capture.content.count,image:capture.content,phase:.ready)
                case .pdf: item = .init(kind:.file,name:"分享的文档.pdf",size:capture.content.count,file:capture.content,phase:.ready)
                }
                app.studio.setPending([item])
                if app.prefs.keepChat {
                    app.stash(app.studio,key:"studio")
                    let saved = app.unpack(StudioDraft.self,key:"studio") == app.studio
                    if saved { try inbox.remove(id); refreshShares() }
                } else { app.notice("已读取，未开启保稿，请在核对后手动移除分享。") }
            } catch {
                guard generation == app.studioGeneration, account == app.workspace.local.pairedID,
                      app.assistantOpen, !app.chatRequiresUnlock, app.spokenConversation == nil else { return }
                app.message = error.localizedDescription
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
                Button("查看 · " + app.visibleHeadline(row)) {
                    let records = app.report.links
                    app.hideAssistant()
                    app.presentRecord(row,among:records)
                }
            }
            Toggle("保留报告原数", isOn: $reportWithFigures).tint(.action).disabled(app.isLocked)
            Text("默认只保存脱敏摘要。隐藏金额会遮住由报告转存的复盘，历史旧稿与手写内容不变。")
                .cx(12).foregroundStyle(Color.muted)
            Button("存为复盘草稿") {
                app.priorCards = cards
                app.studio.cards = [AssistantCard.reportDraft(app.report.text, includeFigures:reportWithFigures && !app.isLocked)]
                reportWithFigures = false
                app.report = LocalReport()
            }
        }
    }
    private func batchControls(_ proxy: ScrollViewProxy) -> some View {
        let problem = needsReview
        let danger = selected.contains { $0.kind.destructive }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(selectedCount).cx(13,.semibold).financialDigits()
                    .foregroundStyle(danger ? Color.danger : Color.ink)
                    .fixedSize(horizontal: false, vertical: true).cxID("studio.summary")
                Spacer(minLength: 0)
                Button("取消") { clear = true }.foregroundStyle(Color.muted).hitArea().cxID("studio.cancel")
                Button("保存") {
                    confirmationCards = selected
                    confirm = true
                }.buttonStyle(StudioInlineAction(danger: danger)).accessibilityLabel(submitTitle)
                    .disabled(page > 0 || selected.isEmpty || working || app.assistantBusy || app.savingCards || problem != nil)
                    .cxID("studio.accept")
            }
            if let problem {
                Button {
                    page = 0
                    let generation = app.studioGeneration
                    Task { @MainActor in
                        await Task.yield()
                        guard app.assistantOpen, generation == app.studioGeneration,
                              app.spokenConversation == nil, cards.contains(problem) else { return }
                        withAnimation(reduced ? nil : LayoMotion.containerLayout) {
                            if problem.needsCheck && problem.question == nil {
                                proxy.scrollTo("review." + problem.id.uuidString, anchor: .center)
                            } else {
                                proxy.scrollTo(problem.id, anchor: .top)
                            }
                        }
                    }
                } label: {
                    Label(problem.question == nil ? "前往首个未核对项" : "前往首个待补充项", systemImage: "arrow.down.to.line")
                        .cx(12, .medium).foregroundStyle(Color.action).frame(minHeight: 44)
                }.cxID("studio.jump")
            }
        }.buttonStyle(.plain).padding(.horizontal, 12)
            .toolbarGlass(in: RoundedRectangle(cornerRadius: CXRadius.card, style: .continuous))
            .chromeIdentity("bottomChrome")
    }
    @ViewBuilder private var deck: some View {
        if app.mayReauthorize && app.outboundCards.isEmpty {
            Button("用下一条消息修改这组草稿") {
                app.remoteCardIDs = Set(cards.map(\.id))
                app.explicitRevision = true
            }.hitArea(100,44).cxID("studio.revise")
        }
        if !app.priorCards.isEmpty {
                Button("撤销修改") {
                    edit = nil
                    app.studio.cards = app.priorCards
                    app.priorCards = []
                }.cxID("studio.undo")
        }
        if !stages.isEmpty {
            Picker("阶段",selection:$page) {
                Text("汇总").tag(0)
                ForEach(stages.indices,id:\.self) { i in Text(stages[i]).tag(i+1) }
            }
        }
        if cards.count > 1 && cards.contains(where:{ $0.kind == .task || $0.kind == .edit }) {
            DisclosureGroup("批改所选待办") {
                TextField(inputHint: "计划 yyyy-MM-dd",text:$plan)
                TextField(inputHint: "项目名称",text:$project)
                Button("应用到草稿") {
                    app.priorCards = cards
                    for i in cards.indices where cards[i].selected && [.task,.edit].contains(cards[i].kind) {
                        if !plan.isEmpty { app.studio.cards[i]["计划"] = plan }
                        if !project.isEmpty { app.studio.cards[i]["项目"] = project }
                    }
                }
            }
        }
        ForEach(cards) { (card:AssistantCard) in
            if page == 0 || !stages.indices.contains(page-1) || card["分组"] == stages[page-1] {
                // A disappearing row can still be read during confirmation or a reorder.
                // Resolve its identity every time and ignore edits to a removed draft.
                let binding = Binding<AssistantCard>(
                    get: { app.studio.cards.first(where: { $0.id == card.id }) ?? card },
                    set: { updated in
                        guard updated.id == card.id,
                              let index = app.studio.cards.firstIndex(where: { $0.id == card.id }) else { return }
                        if app.priorCards.isEmpty && app.studio.cards[index].values != updated.values {
                            app.priorCards = app.studio.cards
                        }
                        app.studio.cards[index] = updated
                    })
                if card.proposalGroup != nil && edit != card.id && !(card.securityCard && !card.validSelection) {
                    VStack(alignment:.leading,spacing:6) {
                        HStack {
                            if !card.selected {
                                Button("选择") {
                                    for i in app.studio.cards.indices where app.studio.cards[i].proposalGroup == card.proposalGroup {
                                        app.studio.cards[i].selected = true
                                    }
                                }.hitArea(48,44)
                            }
                            Text(card.kind.rawValue).cx(15,.semibold).flexStart()
                            Button("编辑") { edit = card.id }.hitArea(48,44).cxID("studio.edit." + card.title)
                        }
                        Text(card.confirmationText).cx(15).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
                        if card.kind == .trade || card.kind == .amend {
                            Text("仅登记已成交记录，不会下单").cx(13).foregroundStyle(Color.muted)
                        }
                        if card.needsCheck {
                            if card.kind == .flow && card["类别"] == "分红" {
                                Toggle("确认税后实际到账金额与归属",isOn:Binding(get:{ card.reviewed && card.manualNet == card.dividendIdentity },set:{ ok in
                                    var value = binding.wrappedValue
                                    value.manualNet = ok ? value.dividendIdentity : nil
                                    value.reviewed = ok
                                    binding.wrappedValue = value
                                })).cxID("studio.review")
                            } else {
                                Toggle("已逐项核对",isOn:binding.reviewed).cxID("studio.review")
                            }
                        }
                        if cards.count == 1 {
                            HStack {
                                Button("取消") { clear = true }.hitArea(52,44).cxID("studio.cancel")
                                Spacer()
                                Button(card.kind == .trade ? "确认记账" : "确认保存") { submitCard() }
                                    .buttonStyle(CapsuleActionStyle()).cxID("studio.accept")
                                    .disabled(!card.selected || (card.needsCheck && !card.reviewed) || working || app.savingCards)
                            }
                        }
                    }.padding(13).plate(18).id(card.id)
                } else {
                StudioRow(card:binding,old:app.priorCards.first(where:{ $0.id == card.id }),edit:$edit,
                          disabled:working || app.savingCards || page > 0,
                          cancel:{ clear = true },accept:submitCard,attach:{ articleAttachment = app.studioGeneration })
                    .id(card.id)
                }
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
            if card.validSelection && edit != card.id && !app.studio.cards.isEmpty {
                Button("重新选择证券") { edit = card.id }.font(.footnote)
            }
            if !card.validSelection || edit == card.id {
                FieldCaption("证券名称")
                TextField(inputHint: "输入名称",text:Binding(get:{ card.securityName ?? card["标的"] },set:{
                    card.prepareSecurity(name:$0,code:card.securityCode ?? "")
                })).compactFieldStyle().accessibilityLabel("证券名称").cxID("studio.security.name")
                FieldCaption("证券代码（可选）")
                TextField(inputHint: "输入准确代码",text:Binding(get:{ card.securityCode ?? "" },set:{
                    card.prepareSecurity(name:card.securityName ?? card["标的"],code:$0)
                })).autocorrectionDisabled().compactFieldStyle().accessibilityLabel("证券代码").cxID("studio.security.code")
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
                }.hitArea().disabled(searching || app.isLocked || card.searchTerm.isEmpty).cxID("studio.security.lookup")
            }
            if !card.validSelection || edit == card.id {
                ForEach((card.candidates ?? []).filter { card.kind != .holding || $0.localID != nil }) { item in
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
    let disabled: Bool
    let cancel: () -> Void
    let accept: () -> Void
    var isUpdate = false
    var attach: (() -> Void)? = nil
    @FocusState private var taskFocus: TaskField?
    @State private var active = ""
    @State private var choosingOwner = false
    @State private var dateKey = ""
    @State private var chosenDate = Date()
    @Environment(\.dynamicTypeSize) private var size
    private var large: Bool { size.isAccessibilitySize }
    @State private var compactWidth = false
    private var stackActions: Bool { compactWidth || size >= .xxxLarge }
    private var single: Bool { app.studio.cards.count <= 1 }
    private var singleLedger: Bool { single && card.kind.financial && !isUpdate }
    private var heading: String {
        if card.kind == .flow {
            return ["兑换":"换汇","转入":"出入金","转出":"出入金","利息":"利息费用","费用":"利息费用","转账":"资金转账"][card["类别"]] ?? card["类别"].nonempty ?? "资金"
        }
        return ["复盘":"投资复盘","文章":"文章收藏","手记":"投资手记"][card.kind.rawValue] ?? card.kind.rawValue
    }
    private var tone: Color {
        switch card.kind {
        case .area: return Color(tag: LayoTagSwatch.named(card["颜色"])?.lightHex)
        case .review: return .inkSecondary
        case .idea: return .warn
        default: return .auxiliary
        }
    }
    private var symbol: String {
        switch card.kind {
        case .area: return ["公文包":"briefcase","书本":"book","星星":"star"][card["图标"]] ?? "house"
        case .company: return "building.2"
        case .etf,.holding: return "chart.pie"
        case .review: return "chart.bar"
        case .idea: return "lightbulb"
        case .article: return "doc.on.doc"
        case .note: return "book"
        case .project: return "folder"
        case .account: return "wallet.pass"
        case .trade,.flow: return "arrow.left.arrow.right"
        case .alias: return "tag"
        default: return "checklist"
        }
    }
    private var verb: String {
        if isUpdate { return "保存" }
        if app.studio.cards.isEmpty { return "保存" }
        switch card.kind {
        case .trade: return "记账"
        case .article: return "收藏"
        case .edit: return "保存"
        case .finish,.delete,.removeTrade: return "确认"
        default: return "添加"
        }
    }
    @ViewBuilder private var actions: some View {
        if singleLedger {
            Text("仅本机记账，不触发下单").cx(11).foregroundStyle(Color.muted).multilineTextAlignment(.trailing)
        } else if single {
            if !stackActions {
                HStack(spacing:6) {
                    Button(action:cancel) {
                        Text("取消").foregroundStyle(Color.muted).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                    }.cxID("studio.cancel")
                    Button(action:accept) {
                        Text(verb).fontWeight(.semibold)
                    }.buttonStyle(StudioInlineAction(danger: card.kind.destructive))
                        .cxID("studio.accept").disabled(saveDisabled)
                }.font(.subheadline).buttonStyle(.plain).fixedSize(horizontal:true,vertical:false)
            }
        } else if edit != card.id {
            Button { app.priorCards = app.studio.cards; edit = card.id } label: { Image(systemName:"pencil").hitArea() }
                .accessibilityLabel("编辑").cxID("studio.edit." + card.title).disabled(card.kind == .removeTrade)
        }
    }
    private var saveDisabled: Bool {
        disabled || !card.selected || card.question != nil || (card.needsCheck && !card.reviewed)
    }

    private var stackedEditorActions: some View {
        VStack(spacing: 8) {
            Button(action: accept) {
                Text(verb).cx(14, .semibold).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(CapsuleActionStyle(danger: card.kind.destructive))
            .disabled(saveDisabled).cxID("studio.accept")
            Button(action: cancel) {
                Text("取消").cx(14, .medium).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(CapsuleActionStyle(primary: false)).cxID("studio.cancel")
        }.padding(.horizontal, card.kind == .task ? 10 : 0)
    }

    @ViewBuilder private var reviewFooter: some View {
        if card.needsCheck {
            Divider()
            let label = card.kind == .flow ? "已核对方向、金额与账户" : "已核对这项" + card.kind.rawValue
            Button {
                var updated = card
                updated.reviewed.toggle()
                if single { updated.selected = updated.reviewed }
                card = updated
            } label: {
                HStack(spacing: 10) {
                    Text(label).cx(14).foregroundStyle(Color.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Toggle("", isOn: .constant(card.reviewed)).labelsHidden().tint(.action)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(label)
            .accessibilityValue(card.reviewed ? "已开启" : "未开启")
            .accessibilityAddTraits(card.reviewed ? .isSelected : [])
            .sensoryFeedback(.impact(weight: .medium), trigger: card.reviewed) { _, value in value }
            .cxID("studio.review." + card.kind.rawValue).id("review." + card.id.uuidString)
            if singleLedger {
                let layout = stackActions ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Button(action:accept) {
                        Text(card.kind == .removeTrade ? "确认删除" : card.kind == .account ? "确认添加" : "确认记账")
                            .cx(14,.semibold).frame(maxWidth:.infinity,minHeight:44)
                    }.buttonStyle(CapsuleActionStyle(danger:card.kind.destructive))
                        .disabled(disabled || !card.selected || card.question != nil || !card.reviewed)
                        .cxID("studio.accept")
                    Button(action:cancel) {
                        Text("取消").cx(14,.medium).frame(maxWidth:.infinity,minHeight:44)
                    }.buttonStyle(CapsuleActionStyle(primary:false)).cxID("studio.cancel")
                }
                .accessibilityElement(children:.contain).cxID("studio.footer")
            }
        }
    }
    @ViewBuilder private var flowDirection: some View {
        if card.kind == .flow, !card["类别"].isEmpty {
            let amount = Double(card["金额"])
            let sign = card.flowIsDebit ? -1.0 : 1.0
            let value = amount.map { abs($0) * sign }
            let layout = stackActions
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 10))
            VStack(alignment: .leading, spacing: 6) {
                layout {
                    StatusTag(text:card.flowDirection, tint:card.flowIsDebit ? .danger : .success,
                              background:card.flowIsDebit ? .surfaceDanger : .surfaceSuccess)
                        .fixedSize(horizontal: true, vertical: false).cxID("studio.direction")
                    CurrencyText(Figures.cash(value,card["币种"].nonempty ?? "",signed:true), size: 20)
                        .foregroundStyle(Color.ink)
                        .fixedSize(horizontal: false, vertical: true).cxID("studio.signed.amount")
                }
                if ["转账","兑换"].contains(card["类别"]), let summary = card.flowSummary {
                    Text(summary).cx(13,.medium).monospacedDigit().foregroundStyle(Color.inkSecondary)
                        .fixedSize(horizontal:false,vertical:true).cxID("studio.pair")
                }
            }
        }
    }
    private var taskBinding: Binding<TaskDraft> {
        Binding(get:{
            TaskDraft(item:card.taskPreview(in:app.workspace, day:app.day), checks:[], existing:false)
        },set:{ value in
            card["标题"] = value.item.title
            card["备注"] = value.item.notes ?? ""
            card.draftDone = value.item.done
        })
    }
    private func openPanel(_ panel:TaskPanel) {
        switch panel {
        case .time,.repeatRule: active = "计划"
        case .owner: taskFocus = nil; active = ""; choosingOwner = true
        case .tags: active = "标签"
        default: active = "截止"
        }
    }
    private var panelFields: [String] {
        switch active {
        case "计划": return ["计划","提醒","重复"]
        case "项目": return ["区域","项目","分组"]
        default: return [active]
        }
    }
    private var keys: [String] {
        if card.kind == .trade { return ["方向","数量","账户","日期","成交状态","费用","汇率","成交编号","理由"] }
        if card.kind == .holding { return ["数量","账户","日期","汇率"] }
        return card.kind.fields.filter { !(card.securityCard && ["标题","代码"].contains($0)) && ($0 != "跟踪待办" || !card[$0].isEmpty) }
    }
    @ViewBuilder private func pairedFields(_ leading: String, _ trailing: String) -> some View {
        let layout = stackActions
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout {
            field(leading)
            field(trailing)
        }
    }

    @ViewBuilder private var cashFields: some View {
        switch card["类别"] {
        case "兑换":
            pairedFields("账户", "对方账户")
            pairedFields("金额", "币种")
            pairedFields("转入金额", "转入币种")
            field("日期")
        case "转账":
            pairedFields("账户", "对方账户")
            pairedFields("金额", "币种")
            field("日期")
        default:
            if card["类别"] == "分红" { field("标的") }
            else { field("类别") }
            pairedFields("金额", "币种")
            pairedFields("账户", "日期")
        }
        field("备注")
    }

    private func options(_ key:String) -> [String] {
        switch key {
        case "图标": return ["房子","公文包","书本","星星"]
        case "颜色": return LayoTagSwatch.all.map(\.zhName)
        case "方向": return ["买入","卖出"]
        case "成交状态": return ["已成交","部分成交","未成交"]
        case "周期": return ["日复盘","周复盘","月复盘"]
        case "关联待办": return ["生成待办","仅跟踪"]
        case "账户类型": return ["证券","现金","基金"]
        case "币种","转入币种": return ["CNY","HKD","USD"]
        case "账户","对方账户": return app.isLocked ? [] : app.workspace.ledgerAccounts
        case "类别": return ["分红","转账","兑换","转入","转出","利息","费用"]
        case "区域": return app.workspace.groups(.areas).map(\.name)
        case "项目": return app.workspace.groups(.projects).map(\.name)
        case "标的": return app.isLocked ? [] : app.workspace.allCompanies.map(\.code)
        case "归属": return card.kind == .etf ? ["宽基指数","行业主题","其他"] : ["自选","重点关注","研究中"]
        case "分类": return ["产品","生活","投资","未分类"]
        case "保存到": return ["稍后读","投资研究","产品设计"]
        default: return []
        }
    }
    private func value(_ key:String) -> Binding<String> {
        Binding(get:{ card[key] },set:{
            card.updateField(key, value: $0)
            if key == "原题" { card.resolve(in:app.workspace) }
        })
    }
    private func label(_ key:String) -> String {
        if key == "计划" && card.kind == .project { return "截止日期" }
        if key == "数量" { return card.quantityUnit + "数" }
        if key == "价格" { return card.kind == .holding ? "每" + card.quantityUnit + "成本" : "成交价" }
        if key == "来源" { return card.kind == .article ? "文章链接" : "来源" }
        if key == "归属" { return card.kind == .etf ? "分组" : "归属" }
        if key == "备注" && card.kind == .company { return "关注理由" }
        if card.kind == .flow {
            if key == "类别" { return heading == "出入金" ? "方向" : "类型" }
            if card["类别"] == "兑换" { return ["账户":"转出账户","对方账户":"到账账户","金额":"付出金额","转入金额":"到账金额","币种":"付出币种","转入币种":"收到币种"][key] ?? key }
            if card["类别"] == "分红" && key == "金额" { return "净到账" }
            if card["类别"] == "转账" { return ["账户":"转出","对方账户":"转入"][key] ?? key }
        }
        if key == "标题" { return ["别名":"别名","常用指令":"触发短语","项目":"项目名称","区域":"区域名称","账户":"账户名称","跟踪":"跟踪事项"][heading] ?? key }
        if key == "正文" { return ["投资复盘":"复盘内容","文章收藏":"摘录","想法":"想法原文"][heading] ?? key }
        return key
    }
    private func prompt(_ key:String) -> String {
        if key == "来源" { return "粘贴文章链接" }
        if key == "正文" {
            switch card.kind {
            case .review: return "记录今天的操作和判断…"
            case .idea: return "写下刚刚的想法…"
            case .article: return "添加摘录或批注…"
            default: return "写下研究笔记…"
            }
        }
        if key == "标题" && card.kind == .article { return "可以留空" }
        if key == "对方账户" && card["类别"] == "兑换" { return "默认同户" }
        if key == "提醒" { return "yyyy-MM-dd HH:mm" }
        return choicesPrompt(key)
    }
    private func choicesPrompt(_ key:String) -> String {
        if !options(key).isEmpty { return "请选择" }
        return ["目标","备注","下一步","成交编号","理由","阶段","跟踪待办"].contains(key) ? "可选" : "请输入"
    }
    private func number(_ key:String) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(label(key)).font(.footnote).foregroundStyle(Color.muted)
            HStack(spacing:4) {
                TextField(inputHint: "待补充",text:value(key)).font(.body).keyboardType(.decimalPad).cxID("studio.field." + key)
                Text(key == "数量" ? card.quantityUnit : card["币种"]).font(.caption).foregroundStyle(Color.muted)
            }.compactFieldStyle()
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,4)
    }
    @ViewBuilder private func field(_ key:String) -> some View {
        let choices = options(key)
        let icon = ["来源":"link","日期":"calendar","计划":"calendar","截止":"flag","正文":"text.alignleft","账户":"wallet.pass","标题":"pencil","标的":"chart.pie","颜色":"paintpalette","图标":"square.grid.2x2","项目":"folder","备注":"note.text","区域":"square.grid.2x2"][key] ?? "square.and.pencil"
        let memo = ["正文","指令内容","目标"].contains(key)
        let layout = large || memo || card.kind.financial || key == "颜色" || key == "图标" ? AnyLayout(VStackLayout(alignment:.leading,spacing:6)) : AnyLayout(HStackLayout(alignment:.firstTextBaseline,spacing:8))
        layout {
            HStack(alignment:.firstTextBaseline,spacing:6) {
                    Image(systemName:icon).frame(width:19)
                    Text(label(key))
            }.cx(12).foregroundStyle(Color.muted).fixedSize(horizontal:true,vertical:false)
            if card.kind == .removeTrade { Text(card[key]) }
            else if key == "类别" && heading == "出入金" {
                Picker("方向",selection:value(key)) {
                    Text("入金").tag("转入")
                    Text("出金").tag("转出")
                }.pickerStyle(.segmented)
            } else if key == "类别" && heading == "利息费用" {
                Picker("类型",selection:Binding(get:{ card.flowDetail },set:{ card.flowDetail = $0 })) {
                    ForEach(AssistantCard.flowDetails,id:\.self) { Text($0).tag($0) }
                }.labelsHidden().pickerStyle(.menu).frame(minHeight: 44)
                    .cxID("studio.field.类别")
            } else if ["方向","成交状态","周期","关联待办"].contains(key) && !large {
                Picker(label(key),selection:value(key)) {
                    if !choices.contains(card[key]) { Text("请选择").tag(card[key]) }
                    ForEach(choices,id:\.self) { Text($0).tag($0) }
                }.pickerStyle(.segmented)
            } else if key == "图标" {
                HStack(spacing:4) {
                    ForEach(choices.indices,id:\.self) { i in
                        Button { card[key] = choices[i] } label: {
                            Image(systemName:["house","briefcase","book","star"][i])
                                .foregroundStyle(card[key] == choices[i] ? tone : Color.muted)
                                .frame(width:44,height:44)
                                .background(card[key] == choices[i] ? tone.opacity(0.12) : Color.clear,in:RoundedRectangle(cornerRadius:9))
                        }.accessibilityLabel(choices[i]).accessibilityAddTraits(card[key] == choices[i] ? .isSelected : [])
                    }
                }
            } else if ["日期","计划","截止"].contains(key) {
                Button {
                    chosenDate = DayBoundary.date(DayBoundary.stamp(card[key]) ?? app.day.start)
                    dateKey = key
                } label: {
                    HStack {
                        Spacer(minLength:0)
                        Text(card[key] == app.day.iso && card.kind != .flow ? "今天 · " + card[key] : (card[key].nonempty ?? "未设置"))
                            .cx(14).monospacedDigit().foregroundStyle(card[key].isEmpty ? Color.muted : Color.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName:"chevron.right").font(.caption).foregroundStyle(Color.muted)
                    }.frame(minHeight:44).contentShape(Rectangle())
                }.cxID("studio.field." + key)
            } else if key == "颜色" {
                DirectoryColorGrid(current: LayoTagSwatch.named(card[key])?.lightHex) { card[key] = $0.zhName }
            } else {
                HStack(alignment:.center,spacing:3) {
                TextField(inputHint: prompt(key),text:value(key),axis:.vertical)
                    .accessibilityLabel(label(key)).font(.body).lineLimit(memo ? 3...8 : 1...6).multilineTextAlignment(large || memo || card.kind.financial ? .leading : .trailing)
                    .cxID("studio.field." + key)
                if key == "来源", card.kind == .article, let attach {
                    Button(action:attach) { Image(systemName:"paperclip").foregroundStyle(Color.action).frame(width:44,height:44) }
                        .accessibilityLabel("选择附件").cxID("studio.article.attach")
                }
                if !choices.isEmpty {
                    Menu { ForEach(choices,id:\.self) { option in Button(option) { value(key).wrappedValue = option } } } label: { Image(systemName:"chevron.up.chevron.down").hitArea() }.accessibilityLabel("选择" + key)
                }
                }.compactFieldStyle()
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,2)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                if app.studio.cards.count > 1 || (!card.selected && !card.needsCheck) {
                    Button { card.selected.toggle() } label: {
                        Image(systemName:card.selected ? "checkmark.circle.fill" : "circle").foregroundStyle(Color.action)
                            .frame(width:44,height:44).contentShape(Rectangle())
                    }.accessibilityLabel(card.selected ? "取消选择" : "选择")
                        .accessibilityValue(card.selected ? "已选中" : "未选中").accessibilityAddTraits(card.selected ? .isSelected : []).cxID("studio.select." + card.title)
                }
                if let index = app.studio.cards.firstIndex(where:{ $0.id == card.id }), index > 0 {
                    Button {
                        guard let current = app.studio.cards.firstIndex(where:{ $0.id == card.id }), current > 0 else { return }
                        app.priorCards = app.studio.cards
                        app.studio.cards.swapAt(current,current-1)
                        for i in app.studio.cards.indices { app.studio.cards[i].reviewed = false }
                    } label: { Image(systemName:"arrow.up").hitArea() }
                    .accessibilityLabel("上移").cxID("studio.up." + card.title)
                }
                if card.kind != .task {
                    Image(systemName:symbol).foregroundStyle(tone).frame(width:23)
                    Text(heading).font(.headline).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:0)
                    actions
                }
            }
            if card.kind == .task {
                TaskCard(draft:taskBinding,focus:$taskFocus,extra:false,show:openPanel,save:{ taskFocus = nil },
                         assistantActions:AnyView(actions))
                TaskActionRow(draft:taskBinding.wrappedValue,show:openPanel,addCheck:{ active = "清单" })
                Text(card.taskSummary(day:app.day, alerts:app.prefs.alerts))
                    .font(.footnote).foregroundStyle(Color.muted).padding(.horizontal,12)
                    .fixedSize(horizontal:false,vertical:true).cxID("studio.task.summary")
                if !active.isEmpty {
                    if active == "计划" {
                        Button {
                            card["时段"] = card["时段"] == "今晚" ? "" : "今晚"
                            card["计划"] = app.day.iso
                        } label: {
                            Label("安排到今晚组", systemImage:card["时段"] == "今晚" ? "checkmark.circle.fill" : "moon")
                                .cx(14).frame(minHeight:44)
                        }.accessibilityAddTraits(card["时段"] == "今晚" ? .isSelected : [])
                    }
                    ForEach(panelFields,id:\.self) { field($0) }
                }
            }
            if edit == card.id {
                Picker("类型",selection:$card.kind) {
                    ForEach(AssistantCard.Kind.allCases.filter { $0 != .removeTrade },id:\.self) { Text($0.rawValue).tag($0) }
                }.cxID("studio.kind").onChange(of:card.kind) { _,_ in
                    card.selected = false
                    if card.kind == .note && card["正文"].isEmpty { card["正文"] = card["标题"] }
                    card.reviewed = false
                    card.clearFields = nil
                    if card.securityCard { card.prepareSecurity(name:"",code:"") }
                    card.resolve(in:app.workspace)
                }
            }
            if card.securityCard { securities }
            if let question = card.question { Text(question).foregroundStyle(Color.muted) }
            flowDirection
            if card.kind == .flow {
                cashFields
            } else if card.kind != .task {
                ForEach(keys,id:\.self) { key in
                    if key == "数量" && [.trade,.holding].contains(card.kind) {
                        if stackActions { number("数量"); number("价格") }
                        else { HStack(alignment:.top,spacing:12) { number("数量"); number("价格") } }
                    } else { field(key) }
                }
            }
            if card.kind == .flow, card["类别"] == "兑换", let paid = Double(card["金额"]), paid > 0,
               let received = Double(card["转入金额"]), received > 0 {
                Text("折算汇率 " + String(format:"%.4f",received / paid)).font(.footnote)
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
                Text("仅记录，不下单").font(.footnote).foregroundStyle(Color.muted)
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
                        CurrencyText(Figures.cash(net.map { r.type == "buy" ? -abs($0) : abs($0) },currency,signed:true),
                                     size: 15, weight: .semibold).foregroundStyle(Color.ink)
                    }.cx(15,.semibold)
                    if currency != "CNY" {
                        CurrencyText("折合人民币 " + Figures.cash(amounts.netCNY.map { r.type == "buy" ? -abs($0) : abs($0) }, signed:true),
                                     size: 12, weight: .regular)
                    }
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
            if card.kind == .holding { Text("期初持仓按含费成本记入，不扣现金。").font(.footnote) }
            reviewFooter
            if single && !singleLedger && stackActions { stackedEditorActions }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal,card.kind == .task ? 3 : 14).padding(.vertical,10).plate(CXRadius.card)
            .onGeometryChange(for: Bool.self) { $0.size.width < 310 } action: { compactWidth = $0 }
            .sheet(isPresented:$choosingOwner) {
                TaskOwnerBoard(item:Binding(get:{ taskBinding.wrappedValue.item },set:{ row in
                    card.assignOwner(row, in:app.workspace)
                }), closeBoard:{ choosingOwner = false })
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented:Binding(get:{ !dateKey.isEmpty },set:{ if !$0 { dateKey = "" } })) {
                NavigationStack {
                    DatePicker(dateKey,selection:$chosenDate,displayedComponents:.date)
                        .datePickerStyle(.graphical).environment(\.timeZone,DayBoundary.calendar.timeZone)
                        .navigationTitle(dateKey).navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement:.cancellationAction) { Button("取消") { dateKey = "" } }
                            ToolbarItem(placement:.confirmationAction) {
                                Button("完成") { if !dateKey.isEmpty { card[dateKey] = DayBoundary.iso(chosenDate); if dateKey == "计划" { card["时段"] = "" } }; dateKey = "" }
                            }
                            ToolbarItem(placement:.bottomBar) {
                                Button("清除日期") { if !dateKey.isEmpty { card[dateKey] = ""; if dateKey == "计划" { card["时段"] = "" } }; dateKey = "" }
                            }
                        }
                }.presentationDetents([.medium,.large])
            }
    }
}

private struct SavedTaskLine: View {
    @Environment(AppStore.self) private var app
    let row: TodoItem
    @State private var editing: TaskDraft?
    @State private var expanded = false
    private func collapse() {
        focus = nil
        panel = nil
        expanded = false
        editing = nil
        original = nil
    }
    @State private var original: TodoItem?
    @State private var panel: TaskPanel?
    private func open(_ next:TaskPanel) { focus = nil; panel = next }
    private func close() { panel = nil }
    @ViewBuilder private var board: some View {
        switch panel {
        case .time:
            ScheduleBoard(item:editing?.item,dismiss:close) { timing in
                if var draft = editing { timing.apply(&draft.item); editing = draft }
                close()
            }
        case .deadline:
            DeadlineBoard(current:editing?.item.deadline,dismiss:close) { editing?.item.deadline = $0; close() }
        case .tags:
            TagBoard(initial:Set(editing?.item.tags ?? []),batch:false,dismiss:close) { tags in
                editing?.item.tags = app.workspace.groups(.tags).map(\.id).filter(tags.contains)
                close()
            }
        case .owner:
            TaskOwnerBoard(item:Binding(get:{ editing?.item ?? row },set:{ editing?.item = $0 }),closeBoard:close)
        case .repeatRule:
            Floating("重复",icon:"repeat19",dismiss:close) {
                Choice("不重复") { editing?.item.repeatRule = nil; close() }
                ForEach(["daily","weekdays","weekly","monthly","yearly"],id:\.self) { key in
                    Choice(Workspace.recurrenceNames[key] ?? key,checked:editing?.item.repeatRule == key) {
                        editing?.item.repeatRule = key; close()
                    }
                }
            }
        case .check(let key):
            Floating("检查清单",icon:"list13",dismiss:close) {
                Choice("在下方插入") { let id = editing?.newCheck(after:key); close(); if let id { focus = .check(id) } }
                Choice("移除这一项",color:.danger) { editing?.checks.removeAll { $0.id == key }; close() }
            }
        default: EmptyView()
        }
    }
    @FocusState private var focus: TaskField?
    @State private var duplicate: AssistantCard.TaskMatch?
    private func commit() { saveEdit(allowing:nil) }
    private func saveEdit(allowing approved:TodoItem?) {
        guard let draft = editing, original == app.workspace.task(row.id), !app.chatRequiresUnlock, !app.assistantBusy else {
            app.message = "修改失败，待办已变化，请重新打开。"; return
        }
        if let conflict = AssistantCard.match(for:draft.item,in:app.workspace), conflict.row != approved {
            duplicate = conflict
            return
        }
        let day = app.day
        var history = app.assistantSession
        if let index = history.lastIndex(where:{ $0.linkedTaskID == row.id }) {
            history[index].text = "已修改 · 待办 · " + draft.item.title
        }
        if app.perform("已修改待办",{ book in
            _ = try book.save(draft,scope:.list(.inbox),on:day)
            if book.local.optionsValue.keepChat { book.local.assistant = history }
        }) {
            app.assistantSession = history
            collapse()
        } else { app.message = "修改失败，草稿已保留。" + (app.message ?? "") }
    }
    var body: some View {
        if expanded, let initial = editing {
            // Ignore any final field writeback after the editor has been dismissed.
            let draft = Binding(get:{ editing ?? initial },set:{ if expanded { editing = $0 } })
            VStack(spacing:0) {
                TaskCard(draft:draft,focus:$focus,extra:false,show:open,save:commit,
                     assistantActions:AnyView(HStack {
                         Button(action:collapse) {
                             Text("取消").foregroundStyle(Color.muted).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                         }.cxID("studio.saved.cancel")
                         Button(action:commit) {
                             Text("保存").foregroundStyle(Color.action).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                         }
                     }.buttonStyle(.plain).fixedSize()))
                TaskActionRow(draft:draft.wrappedValue,show:open) {
                    if let id = editing?.newCheck(after:nil) { focus = .check(id) }
                }
            }.plate(18)
                .alert("已有相同安排",isPresented:Binding(get:{ duplicate != nil },set:{ if !$0 { duplicate = nil } }),presenting:duplicate) { match in
                    Button("取消",role:.cancel) {}
                    Button("仍然保存") { saveEdit(allowing:match.row) }
                } message: { match in Text(match.summary) }
                .sheet(isPresented:Binding(get:{ panel != nil },set:{ if !$0 { close() } })) { board }
        } else {
            TaskLine(row:row,scope:.list(.inbox),simple:true,selecting:false,showStar:true,context:"",
                     onEdit:{ original = row; editing = app.workspace.draft(for:row.id); expanded = true },onSchedule:nil,onSelect:nil)
                .padding(.horizontal,12).accessibilityElement(children:.contain).cxID("studio.saved.task")
        }
    }
}

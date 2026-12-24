import SwiftUI

struct SourceCapture: View {
    @Environment(AppStore.self) var app
    @State private var source = ""
    @State private var title = ""
    @State private var text = ""
    @State private var selection: String?
    @State private var split = false
    @State private var preview: Proposal?
    private let key = "source-input"
    var body: some View {
        VStack(spacing: 0) {
            Heading("从思源块创建")
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let preview {
                        HStack(spacing: 8) {
                            Text("预览待办").cx(17, .bold)
                            Spacer()
                            StatusTag(text: "来自思源 · 共 \(preview.rows.count) 条", tint: .action, background: .surfaceTint)
                                .monospacedDigit()
                        }
                        ForEach(preview.rows) { row in
                            HStack(spacing: 10) {
                                TaskTick(done: false)
                                Text(row.title).cx(15).flexStart()
                            }
                            .padding(.vertical, 8).thinLine()
                            if let notes = row.notes { Text(notes).cx(13).foregroundStyle(Color.muted) }
                        }
                        PanelButton("继续核对") {
                            if app.update({ w in
                                w.pending.insert(preview, at: 0)
                                w.local.workInProgress?[key] = nil
                                return true
                            }) == true {
                                source = ""
                                title = ""
                                text = ""
                                self.preview = nil
                                app.editor = .proposal(preview.id)
                            }
                        }.cxID("source.review")
                        PanelButton("返回修改", primary: false) { self.preview = nil }
                    } else {
                        Text(app.isPreview ? "以示例标题新建任务，未读取思源数据。" : "可选择已同步的思源块，或粘贴块链接和文字。")
                            .cx(13).foregroundStyle(Color.muted).padding(.vertical, 12)
                        if let sources = app.workspace.local.contacts, !sources.isEmpty {
                            Menu {
                                ForEach(sources) { row in
                                    Button(row.title) {
                                        source = row.id
                                        title = row.title
                                        text = row.text
                                        selection = row.id
                                    }
                                }
                            } label: {
                                HStack {
                                    Text(sources.first { $0.id == selection }?.title ?? "选择思源块")
                                    Spacer()
                                    Mark("ChevronDown", 15)
                                }.fieldStyle()
                            }
                        }
                        EntryText(app.isPreview ? "示例块" : "待办标题", $title, "输入标题", key: "source.title")
                        if !app.isPreview || !text.isEmpty || !source.isEmpty {
                            EntryText("思源块链接", $source, "可选，siyuan://blocks/…", key: "source.url")
                            EntryText("原文", $text, "可选，支持多行", lines: true, key: "source.text")
                            if text.contains("\n") { Toggle("逐行生成多项待办", isOn: $split).cx(14).tint(.sky) }
                        } else {
                            DisclosureGroup("关联思源块") {
                                EntryText("块链接", $source, "可选，siyuan://blocks/…")
                            }.cx(13)
                        }
                        PanelButton("预览任务", action: prepare).cxID("source.preview")
                    }
                }.padding(15).plate(CXRadius.card).pageMargins().padding(.vertical, PageSpacing.detailCard)
                if preview == nil && !app.workspace.pending.isEmpty {
                    TextLink("待办草稿 · \(app.workspace.pending.count) 份") { app.go(.proposals) }
                        .cxID("source.drafts")
                }
                Color.clear.frame(height: 0).scrollTail(0).accessibilityHidden(true)
            }.scrollTopFeather()
        }.onAppear {
            let last = app.unpack([String].self, key: key)
            if let last, last.count == 3 {
                title = last[0]
                source = last[1]
                text = last[2]
            } else if app.isPreview {
                title = "整理调研纪要"
            }
        }.onDisappear {
            if app.prefs.keepInput && (title.nonempty != nil || source.nonempty != nil || text.nonempty != nil) {
                app.stash([title, source, text], key: key)
            }
        }
    }
    private func prepare() {
        let ref = source.blockReference
        if source.nonempty != nil && ref == nil {
            app.message = "请使用有效的思源块链接或块 ID。"
            return
        }
        let lines = text.components(separatedBy: .newlines).compactMap(\.nonempty)
        guard let task = title.nonempty ?? lines.first else {
            app.message = "请填写待办内容。"
            return
        }
        let items: [Proposal.Item] =
            split && !lines.isEmpty
            ? lines.map { Proposal.Item(title: $0, blockId: ref) }
            : [Proposal.Item(title: task, notes: text.nonempty, blockId: ref)]
        preview = Proposal(title: task, rows: items, source: "思源")
    }
}

struct ProposalList: View {
    @Environment(AppStore.self) var app
    var body: some View {
        VStack(spacing: 0) {
            Heading("待办草稿")
            let empty = app.workspace.pending.isEmpty ? NoRows(
                title: "没有待确认的草稿", caption: "思源或助手整理的待办会显示在这里。", icon: "layers13") : nil
            ResultScroll(empty: empty, tail: 13) {
                LazyVStack(alignment: .leading, spacing: 19) {
                    if empty == nil {
                        Text("外部草稿 · 仅确认后加入待办").cx(13).foregroundStyle(Color.muted).frame(height: 32)
                    }
                    ForEach(app.workspace.pending) { p in
                        ProposalForm(input: p, embedded: true).id(p.id)
                    }
                }
            }
        }.accessibilityElement(children: .contain).cxID("proposals")
    }
}

struct ReviewProposal: View {
    let input: Proposal
    @Environment(AppStore.self) var app
    var body: some View {
        Floating("核对待办", icon: "check", sub: input.source, dismiss: { app.editor = nil }) {
            ProposalForm(input: input, embedded: false)
        }.onChange(of: app.closeRequest) { _, _ in app.editor = nil }
    }
}
struct ChecklistState: Codable, Equatable {
    var ids = Set<String>()
    var page = 0
    var summary = false
}
struct ProposalForm: View {
    @Environment(AppStore.self) var app
    @State private var draft: Proposal
    @State private var state = ChecklistState()
    @State private var active: String?
    let embedded: Bool
    init(input: Proposal, embedded: Bool) {
        _draft = State(initialValue: input)
        self.embedded = embedded
    }
    var single: Bool { draft.rows.count == 1 }
    var key: String { "choices:" + draft.id }
    var phases: [String] {
        var seen = Set<String>()
        return draft.rows.map { $0.phase?.nonempty ?? draft.title }.filter { seen.insert($0).inserted }
    }
    var phase: String { phases.indices.contains(state.page) ? phases[state.page] : draft.title }
    var visible: [Proposal.Item] {
        if state.summary { return draft.rows.filter { state.ids.contains($0.id) } }
        return draft.rows.filter { ($0.phase?.nonempty ?? draft.title) == phase }
    }
    var heading: String {
        guard !state.summary else { return "确认添加 \(state.ids.count) 项" }
        let project = visible.first?.projectId.flatMap { app.workspace.group(.projects, id: $0)?.name }
        if let project, project != phase { return project + " · " + phase }
        return phase
    }
    var body: some View {
        Group {
            if single {
                VStack(alignment: .leading, spacing: 10) {
                    Text("单条待办").cx(18, .semibold)
                    if let row = draft.rows.first {
                        TextField("待办标题", text: $draft.rows[0].title, axis: .vertical).cx(16, .semibold).lineLimit(
                            1...4
                        ).cxID("draft.title")
                        if let notes = row.notes { Text(notes).cx(13).foregroundStyle(Color.muted).lineLimit(4) }
                        if let location = location(row).nonempty {
                            Text(location).cx(13).foregroundStyle(Color.muted)
                        }
                        schedule(row)
                        if row.deadline != nil { DateLine(title: "截止日期", value: $draft.rows[0].deadline) }
                        if let block = row.blockId?.blockReference,
                            let link = URL(string: "siyuan://blocks/" + block)
                        {
                            Link("思源原文", destination: link).cx(13).foregroundStyle(Color.action)
                        }
                        PanelButton("确认添加本条") { commit([row.id]) }.disabled(row.title.nonempty == nil).cxID(
                            "draft.confirm." + draft.id)
                        Button("本次跳过", action: skip).cx(14).foregroundStyle(Color.action).hitArea().frame(
                            maxWidth: .infinity)
                    }
                }.padding(embedded ? 14 : 4).modifier(EmbeddedPlate(embedded: embedded))
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(heading).cx(17, .bold).lineLimit(2)
                        Spacer(minLength: 4)
                        if !state.summary {
                            StatusTag(
                                text: "第 \(state.page + 1)/\(max(1, phases.count)) 步 · 已选 \(state.ids.count)",
                                tint: .action, background: .surfaceTint
                            ).monospacedDigit()
                        }
                    }
                    VStack(spacing: 0) {
                        ForEach(visible) { row in
                            let selected = state.ids.contains(row.id)
                            HStack(spacing: 9) {
                                Button {
                                    state.ids.toggleValue(row.id)
                                    if state.summary && state.ids.isEmpty { state.summary = false }
                                } label: {
                                    HStack(spacing: 10) {
                                        Mark(selected ? "CircleCheck" : "circle", 21, selected ? .sky : .fog)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(row.title).cx(14).lineLimit(3).multilineTextAlignment(.leading)
                                            if state.summary, let phase = row.phase {
                                                Text(phase).cx(12).foregroundStyle(Color.muted)
                                            }
                                            if let t = row.startDate {
                                                Text(app.day.label(t)).cx(12).foregroundStyle(Color.muted)
                                            }
                                        }
                                        Spacer(minLength: 0)
                                    }.frame(minHeight: 50).contentShape(Rectangle())
                                }.accessibilityAddTraits(selected ? .isSelected : []).cxID("choose." + row.id)
                                if !state.summary {
                                    IconTap("pencil22", "编辑这条草稿", size: 14, color: .faint, width: 30) {
                                        active = active == row.id ? nil : row.id
                                    }
                                }
                            }.thinLine()
                            if active == row.id, let index = draft.rows.firstIndex(where: { $0.id == row.id }) {
                                EntryText("待办标题", $draft.rows[index].title, lines: true)
                            }
                        }
                    }.padding(.horizontal, 14).plate(CXRadius.card, shadow: false)
                    if state.summary {
                        PanelButton("确认添加所选待办") { commit(state.ids) }.disabled(state.ids.isEmpty).cxID(
                            "draft.commit")
                        PanelButton("返回修改", primary: false) { state.summary = false }
                    } else {
                        let last = state.page + 1 >= phases.count
                        PanelButton(last ? "查看汇总" : "暂存", primary: last) {
                            if last { state.summary = true } else { state.page += 1 }
                            active = nil
                            preserve()
                        }.disabled(last && state.ids.isEmpty).cxID("draft.next." + draft.id)
                        HStack(spacing: 8) {
                            if state.page > 0 {
                                PanelButton("上一页", primary: false) {
                                    state.page -= 1
                                    active = nil
                                    preserve()
                                }
                            }
                            PanelButton("先不加", primary: false) {
                                state.ids.subtract(visible.map(\.id))
                                if !last {
                                    state.page += 1
                                    preserve()
                                } else if !state.ids.isEmpty {
                                    state.summary = true
                                    preserve()
                                } else {
                                    skip()
                                }
                            }
                        }
                    }
                }
            }
        }
        .onAppear { if let saved = app.unpack(ChecklistState.self, key: key) { state = saved } }
        .onChange(of: state) { _, _ in preserve() }
        .onChange(of: draft) { _, _ in preserve() }
    }
    private func preserve() {
        guard let i = app.workspace.pending.firstIndex(where: { $0.id == draft.id }) else { return }
        if app.workspace.pending[i] != draft { app.update { $0.pending[i] = draft } }
        if !single { app.stash(state, key: key) }
    }
    private func location(_ row: Proposal.Item) -> String {
        if let pid = row.projectId, let p = app.workspace.group(.projects, id: pid) {
            return [p.name, row.headingId.map(p.groupTitle)].compactMap { $0 }.joined(separator: " · ")
        }
        if let aid = row.areaId, let area = app.workspace.group(.areas, id: aid) { return area.name }
        return ""
    }
    private func schedule(_ row: Proposal.Item) -> some View {
        Menu {
            ForEach(Schedule.allCases) { option in
                Button(option.rawValue) {
                    draft.rows[0].schedule = option.rawValue
                    draft.rows[0].startDate = option.start(in: app.day)
                }
            }
        } label: {
            HStack {
                Text(row.schedule ?? row.startDate.map { app.day.label($0) } ?? "不排期")
                Spacer()
                Mark("ChevronDown", 14, .muted)
            }.fieldStyle()
        }
    }
    private func commit(_ ids: Set<String>) {
        let ok = app.perform("已添加 \(ids.count) 条待办") { w in
            _ = try w.accept(draft, selected: ids, day: app.day)
            w.local.workInProgress?[key] = nil
        }
        if ok && !embedded { app.editor = nil }
    }
    private func skip() {
        if app.perform(
            "已跳过草稿",
            { w in
                w.pending.removeAll { $0.id == draft.id }
                w.local.workInProgress?[key] = nil
                w.local.rejected = (w.local.rejected ?? []) + [draft.id]
            }) && !embedded
        {
            app.editor = nil
        }
    }
}
private struct EmbeddedPlate: ViewModifier {
    let embedded: Bool
    func body(content: Content) -> some View {
        if embedded { content.plate(CXRadius.card, shadow: false) } else { content }
    }
}

import SwiftUI

struct EditorScene: View {
    @Environment(AppStore.self) private var app
    var editor: Editor
    var body: some View {
        Group {
            switch editor {
            case .group(let kind): GroupEditor(kind: kind, original: nil, dismiss: close)
            case .folderAction(let kind, let id, let action):
                if let item = app.workspace.group(kind, id: id) {
                    if action == .delete {
                        Floating("删除" + kind.rawValue, icon: "trash13", dismiss: close) {
                            Text("删除「" + app.workspace.directoryLabel(kind, item) + "」？" + kind.removalImpact)
                                .cx(15).lineSpacing(4).padding(8)
                        } footer: {
                            HStack {
                                PanelButton("取消", primary: false, action: close).cxID("folder.cancel")
                                PanelButton("删除", danger: true) {
                                    if app.perform(kind.rawValue + "已删除", { try $0.removeGroup(kind, id: id) }) {
                                        if var draft = app.taskDraft {
                                            draft.unlink(kind, id: id)
                                            app.taskDraft = draft
                                        }
                                        close()
                                        app.repairRoutes()
                                    }
                                }.cxID("folder.confirm")
                            }
                        }.onChange(of: app.closeRequest) { _, _ in close() }
                    } else {
                        GroupEditor(kind: kind, original: item, dismiss: close, deadline: true)
                    }
                } else { missing }
            case .editGroup(let kind, let id):
                if let item = app.workspace.group(kind, id: id) {
                    GroupEditor(kind: kind, original: item, dismiss: close)
                } else {
                    missing
                }
            case .newCompany: CompanyEditor(company: nil)
            case .deleteCompany(let id):
                if let stock = app.workspace.company(id) {
                    CompanyRemoval(stock: stock, close: close)
                } else { missing }
            case .editCompany(let id):
                if let company = app.workspace.company(id) { CompanyEditor(company: company) } else { missing }
            case .journal(let type, let id):
                RecordEditor(section: type, owner: id, record: nil, seed: app.actionSeed)
            case .entry(let key):
                if let record = app.workspace.record(key: key) {
                    RecordEditor(section: record.section, owner: record.stockId, record: record, seed: nil)
                } else {
                    missing
                }
            case .plan(let id): PlanEditor(stockID: id)
            case .proposal(let id):
                if let proposal = app.workspace.pending.first(where: { $0.id == id }) {
                    ReviewProposal(input: proposal)
                } else {
                    missing
                }
            case .cash:
                if app.fundsUnlocked && app.path.last == .funds { CashEditor() } else { missing }
            case .movement:
                if app.fundsUnlocked && app.path.last == .funds { FlowEditor() } else { missing }
            case .study(let id): MetricEditor(studyID: id)
            case .quoteSource: QuoteEditor()
            case .dates(let id): PeriodEditor(studyID: id)
            }
        }
        // Give the modal its own container. Its full-screen backdrop must not
        // become the accessibility frame of the inset editor card.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
    private func close() {
        app.editor = nil
        app.actionSeed = nil
    }
    private var missing: some View {
        Color.clear.onAppear {
            close()
            app.notice("原记录已移除")
        }
    }
}

extension View {
    func discardDraftAlert(_ confirm: Binding<Bool>, discard: @escaping () -> Void) -> some View {
        alert("放弃本次修改？", isPresented: confirm) {
            Button("继续编辑", role: .cancel) {}
            Button("放弃修改", role: .destructive, action: discard)
        } message: {
            Text("尚未保存的内容将丢失。")
        }
    }
}

struct EditDraft<Value: Codable & Equatable, Fields: View>: View {
    @Environment(AppStore.self) var app
    @Environment(\.scenePhase) private var phase
    var title: String
    var icon: String
    var hint: String?
    var key: String
    var commitLabel: String
    var original: Value
    var restore: Bool
    var valid: (Value) -> Bool
    var save: (Value) -> Bool
    @ViewBuilder var fields: (Binding<Value>) -> Fields
    @State private var value: Value
    @State private var discarding = false
    init(
        _ title: String, icon: String, hint: String? = nil, key: String, value: Value, label: String = "保存",
        restore: Bool = true, valid: @escaping (Value) -> Bool = { _ in true }, save: @escaping (Value) -> Bool,
        @ViewBuilder fields: @escaping (Binding<Value>) -> Fields
    ) {
        self.title = title
        self.icon = icon
        self.hint = hint
        self.key = key
        commitLabel = label
        original = value
        self.valid = valid
        self.save = save
        self.fields = fields
        self.restore = restore
        _value = State(initialValue: value)
    }
    var body: some View {
        Floating(title, icon: icon, sub: hint, width: 364, dismiss: outside) {
            VStack(alignment: .leading, spacing: 10) {
                fields($value)
            }.padding(.horizontal, 4).padding(.top, 6)
        } footer: {
            HStack(spacing: 9) {
                PanelButton("取消", primary: false) {
                    if value != original { discarding = true } else { close() }
                }.cxID("editor.cancel")
                PanelButton(commitLabel) {
                    if save(value) {
                        app.discard(key)
                        close()
                    }
                }.disabled(!valid(value)).cxID("editor.save")
            }
        }
        .discardDraftAlert($discarding) {
            app.discard(key)
            close()
        }
        .onAppear { if restore, let prior = app.unpack(Value.self, key: key) { value = prior } }
        .onChange(of: app.closeRequest) { _, _ in outside() }
        .onChange(of: phase) { _, p in if p == .background { keep() } }
    }
    private func keep() { if app.prefs.keepInput && value != original { app.stash(value, key: key) } }
    private func close() {
        app.editor = nil
        app.actionSeed = nil
    }
    private func outside() {
        keep()
        close()
    }
}

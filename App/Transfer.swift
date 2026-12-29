import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

extension AppStore {
    func requestTransferAccess() {
        if prefs.useBiometrics {
            guard let request = beginAuthentication() else { return }
            Task { _ = await authorizeFunds(request) }
        } else { revealFigures() }
    }
}

struct TransferView: View {
    @Environment(\.accessibilityReduceMotion) private var motionReduced
    @Environment(AppStore.self) var app
    @State private var fileKey = ""
    @State private var showFiles = false
    @State private var preview: TransferPreview?
    @State private var file = false
    @State private var export = false
    @State private var document: LocalDocument?
    @State private var command: Command?

    enum Command: String, Identifiable {
        case linkRecovery = "恢复上次自动同步删除前的副本并断开自动同步？"
        case restore = "切回上一次替换前的备份？"
        case empty = "从空白资料开始？"
        case archive = "封存旧版待确认批次？"
        case forget = "移除本机的离线文件密钥？"
        var id: String { rawValue }
        var description: String {
            switch self {
            case .restore, .linkRecovery: return "当前资料会保留为新的备份。连接需要重新核对。"
            case .empty: return "仅切换这台 iPhone，不清除 NAS。当前资料会替换上一次本机备份。已有个人资料可直接配对，无需清空。"
            case .archive: return "请先核对电脑上是否已收到这些修改，特别是交易。原资料和待传文件会单独保存在手机上。本机修改保留，旧批次不再自动重发。"
            case .forget: return "请确认另有密钥副本。原加密文件不会删除，NAS 设备授权不受影响。"
            }
        }
    }

    private var book: Workspace { app.workspace }
    private var paired: Bool { book.local.origin != nil }
    private var waiting: Bool { app.hasUnconfirmedExchange }
    private var busy: Bool { app.inTransfer || app.quoteBusy || app.linkBusy }
    private var linkLocked: Bool { book.local.link?.enabled == true || book.local.link?.pending != nil }

    var body: some View {
        SettingsShell("同步与数据") {
            LinkSettings()
            current
            ReceiptTransfer().disabled(busy)
            localFiles.disabled(linkLocked || busy)
            recoveryAndResetSection
        }
        .allowsHitTesting(preview == nil)
        .accessibilityHidden(preview != nil)
        .overlay { if let preview { TransferDialog(proposal: preview, dismiss: dismiss, submit: proceed) } }
        .onChange(of: app.closeRequest) { _, _ in if preview != nil && !busy { dismiss() } }
        .onChange(of: preview?.id) { _, id in app.activePanel = id != nil }
        .onAppear { showFiles = waiting }
        .onDisappear {
            fileKey = ""
            app.inTransfer = false
            app.activePanel = false
        }
        .alert(item: $command) { item in
            Alert(
                title: Text(item.rawValue), message: Text(item.description), primaryButton: .cancel(Text("取消")),
                secondaryButton: .destructive(Text("继续"), action: { execute(item) }))
        }
        .fileImporter(isPresented: $file, allowedContentTypes: [.data]) { result in
            do {
                guard !linkLocked, !busy else { throw ChaoXiError.invalid("同步状态已变化，请重新选择文件。") }
                let data = try LocalDocument.read(try result.get(), limit: 32 * 1024 * 1024 + 31)
                let pairing = try keyOnly()
                preview = try app.incoming(pairing.decode(data, direction: ExchangeFile.fromPC))
            } catch { app.message = error.localizedDescription }
        }
        .fileExporter(isPresented: $export, document: document, contentType: .data, defaultFilename: "phone.cx") {
            result in
            if case .failure(let error) = result {
                app.message = error.localizedDescription
            } else {
                app.notice("已导出加密文件，尚未写入电脑")
            }
            document = nil
        }
    }

    private var batchBadge: String? {
        if let state = book.local.link {
            return state.waitingForFirst ? (state.pending == nil ? "NAS · 等待资料" : "NAS · 首次同步中") : "NAS · 第 \(state.rev) 批"
        }
        if let base = book.local.origin {
            return "第 \(base.seq) 批"
        }
        return nil
    }

    var current: some View {
        let last = app.prefs.lastSync.map {
            DayBoundary.display(DayBoundary.timestamp($0), clock: true, full: true)
        }
        let status = app.isPreview ? "示例资料" : book.local.link != nil ? "本机资料" : paired ? "已关联离线文件" : "本机独立资料"
        let stats: [(String, Int)] = [
            ("待办", book.allTasks.count),
            ("项目", book.groups(.projects).count),
            ("标的", book.allCompanies.filter { $0.hidden != true }.count),
            ("记录", book.allRecords.count),
        ]
        let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return OptionGroup(
            "本机资料概览",
            badge: batchBadge,
            footer: "待办、交易、待传批次和恢复副本可随设备备份。原图、助手草稿和会话仅在本机，换机前请另行导出原图。手工备份及同步删除副本各保留最近一次，离线封存长期保留。"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Mark("layers13", 18, .action).frame(width: 22, height: 22)
                    Text(status).cx(14.5, .semibold).foregroundStyle(Color.ink)
                    Spacer(minLength: 4)
                    if busy { ProgressView().controlSize(.small).tint(.action) }
                }

                LazyVGrid(columns: cols, spacing: 8) {
                    ForEach(stats, id: \.0) { label, count in
                        HStack(alignment: .firstTextBaseline) {
                            Text(label).cx(12.5).foregroundStyle(Color.muted)
                            Spacer(minLength: 4)
                            Text("\(count)").cx(15.5, .semibold).monospacedDigit().foregroundStyle(Color.ink)
                        }
                        .padding(.horizontal, 11).padding(.vertical, 9)
                        .background(Color.surfaceInset, in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous))
                    }
                }

                if book.local.link == nil, let last {
                    Text("上次导入 · " + last).cx(12.5).foregroundStyle(Color.muted)
                }
                if book.local.link == nil && paired && !waiting && book.hasUnsyncedChanges {
                    Text("有本机修改待回传").cx(12.5, .medium).foregroundStyle(Color.muted)
                }
            }
            .padding(.vertical, 12)
        }
    }

    private var localFiles: some View {
        OptionGroup("离线文件交换", badge: linkLocked ? "NAS 同步中已暂停" : nil) {
            Button {
                withAnimation(motionReduced ? LayoMotion.reducedFade : LayoMotion.containerLayout) { showFiles.toggle() }
            } label: {
                SettingRow("keys13", .muted, "加密文件交换（.cx）", waiting ? "有旧版待确认批次" : "可选，用于手工导入和导出") {
                    HStack(spacing: 5) {
                        Text(linkLocked ? "已暂停" : (showFiles ? "收起" : "展开")).cx(13).foregroundStyle(Color.muted)
                        Mark("ChevronDown", 12, .fog).rotationEffect(.degrees(showFiles ? 180 : 0))
                    }
                }
            }
            .cxID("sync.files")

            if showFiles {
                SettingsDivider(inset: false)
                VStack(alignment: .leading, spacing: 12) {
                    PasswordEntry("电脑生成的离线密钥", $fileKey, "64 位十六进制，已保存可留空")
                    AdaptiveButtonPair {
                        SettingsButton(title: "保存密钥", role: .secondary) { saveKey() }
                            .disabled(fileKey.trimmed.isEmpty)
                    } second: {
                        SettingsButton(title: "移除密钥", role: .danger) { command = .forget }
                    }
                }
                .padding(.vertical, 12)

                SettingsDivider(inset: false)
                SettingLink("import18", .action, "导入电脑文件", "选择电脑导出的加密 .cx 文件") { file = true }

                if paired && (!waiting || app.disk.outboxExists) {
                    SettingsDivider()
                    SettingLink(
                        "share19", .action,
                        waiting ? "导出旧版待传文件" : "导出手机修改",
                        "保存为 phone.cx，仍需电脑端核对"
                    ) { exportFile() }
                }
                if waiting {
                    SettingsDivider(inset: false)
                    SettingsButton(title: "核对后封存旧版待传批次", role: .secondary) { command = .archive }
                        .padding(.vertical, 10)
                }
            }
        }
    }

    @ViewBuilder private var recoveryAndResetSection: some View {
        if !waiting && !linkLocked {
            VStack(alignment: .leading, spacing: 10) {
                if app.disk.hasBackup || app.disk.hasLinkRecovery {
                    OptionGroup("恢复与备份") {
                        if app.disk.hasBackup {
                            SettingLink("History", .action, "恢复上次备份", "切换前保留当前资料") { command = .restore }
                                .disabled(busy)
                        }
                        if app.disk.hasBackup && app.disk.hasLinkRecovery {
                            SettingsDivider()
                        }
                        if app.disk.hasLinkRecovery {
                            SettingLink("History", .action, "恢复自动删除前的副本", "自动同步保持关闭，当前资料另存为备份") { command = .linkRecovery }
                                .disabled(busy)
                        }
                    }
                }

                OptionGroup(
                    app.disk.hasBackup || app.disk.hasLinkRecovery ? "" : "资料重置",
                    footer: "「从空白开始」仅切换这台 iPhone 为空白独立资料，不清除 NAS；当前资料会先保存为备份。"
                ) {
                    SettingLink("info18", .danger, "从空白开始", "只在这台 iPhone 上建立独立资料", destructive: true) {
                        command = .empty
                    }
                    .disabled(busy)
                }
            }
        } else {
            Footnote(waiting ? "请先核对旧版待传批次。已收到电脑回执可在离线文件中导入。" : "暂停 NAS 同步并完成待传批次后，才能使用离线交换或切换资料。")
        }
    }

    private func keyOnly() throws -> Pairing {
        let key = fileKey.trimmed.isEmpty ? try Secret.pairing.read() : fileKey
        _ = try Pairing.material(key)
        return Pairing(key: key)
    }

    private func saveKey() {
        do {
            let key = try keyOnly().key
            try Secret.pairing.save(key)
            fileKey = ""
            app.notice("离线密钥已保存到本机")
        } catch { app.message = error.localizedDescription }
    }

    private func exportFile() {
        do {
            guard !linkLocked && !busy else { return }
            let packet = try app.disk.outbox() ?? book.outgoing()
            guard packet.profile == book.local.pairedID, packet.sender == book.local.phoneID else {
                throw ChaoXiError.invalid("待传文件与本机工作区不符，已保留原文件。")
            }
            document = LocalDocument(try keyOnly().seal(packet))
            export = true
        } catch { app.message = error.localizedDescription }
    }

    func dismiss() {
        preview = nil
        app.activePanel = false
    }

    func proceed(_ choices: [String: Reconcile.Choice]) {
        guard let preview, !busy, !linkLocked else { return }
        do {
            app.inTransfer = true
            defer { app.inTransfer = false }
            try app.applyTransfer(preview, choices: choices)
            dismiss()
        } catch { app.message = error.localizedDescription }
    }

    func execute(_ action: Command) {
        guard !busy && !linkLocked else { return }
        guard !waiting || action == .archive || action == .forget else { return }
        do {
            switch action {
            case .linkRecovery: app.restoreBackup(linkRecovery: true)
            case .restore: app.restoreBackup()
            case .empty:
                if app.alreadyBlankWithBackup {
                    app.message = "本机已是空白，原备份仍在。可直接配对，或选择「恢复上次备份」查看原资料。"
                    return
                }
                var state = book
                try state.resetToEmpty(now: app.now)
                try app.replaceData(state, backUp: true)
                app.reportLink("本机已切换为空白资料，原资料已备份。现在可直接配对。")
                app.notice("空白资料已就绪，原资料已备份")
            case .archive:
                try app.archiveUnconfirmedExchange()
                showFiles = false
                app.notice("旧批次已单独封存，本机资料保留")
            case .forget:
                try Secret.pairing.save("")
                fileKey = ""
                app.notice("离线密钥已移除")
            }
        } catch { app.message = error.localizedDescription }
    }
}

struct TransferDialog: View {
    @Environment(AppStore.self) var app
    let proposal: TransferPreview
    let dismiss: () -> Void
    let submit: ([String: Reconcile.Choice]) -> Void
    @State private var choices: [String: Reconcile.Choice] = [:]
    @State private var showRows = false
    var title: String {
        proposal.first ? "首次读取" : "核对思源更新"
    }
    var label: String { proposal.first ? "备份并切换" : "确认读取" }
    var body: some View {
        let file = proposal.file
        let data = file.snapshot
        Floating(
            title, icon: "layers13", sub: "思源 · 第 \(data.seq) 批", width: 368,
            dismiss: { if !app.inTransfer { dismiss() } },
            content: {
                VStack(alignment: .leading, spacing: 12) {
                    if proposal.first {
                        Text("将备份本机现有资料，切换到思源中的内容。不会合并示例资料。").cx(14, .medium).lineSpacing(3)
                        let unassigned = data.journal.entries.filter { $0.isTrade && $0.layoAccount == nil }
                        if !unassigned.isEmpty {
                            Text("有 \(unassigned.count) 笔成交缺账户，其中 \(unassigned.filter { $0.layoFillID == nil }.count) 笔同时缺成交编号。将标为未分配，请在资金页核对，切勿按备注推断。").cx(13).foregroundStyle(Color.warn)
                        }
                        let stats: [(String, Int)] = [
                            ("待办", data.things.tasks.count),
                            ("项目", data.things.projects.count),
                            ("区域", data.things.areas.count),
                            ("标签", data.things.tags.count),
                            ("标的", data.journal.stocks.count),
                            ("手记", data.journal.entries.count + data.journal.articles.count),
                        ]
                        let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
                        LazyVGrid(columns: cols, spacing: 8) {
                            ForEach(stats, id: \.0) { label, count in
                                VStack(spacing: 3) {
                                    Text(label).cx(11).foregroundStyle(Color.muted)
                                    Text("\(count)").cx(16, .bold).monospacedDigit().foregroundStyle(Color.ink)
                                }
                                .frame(maxWidth: .infinity).padding(.vertical, 9)
                                .background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous)
                                        .stroke(Color.hair, lineWidth: 0.7)
                                }
                            }
                        }
                    } else {
                        if let summary = proposal.summary {
                            Button {
                                showRows.toggle()
                            } label: {
                                HStack {
                                    Text(summary.caption).cx(14, .medium).foregroundStyle(Color.action)
                                    Spacer()
                                    Mark(showRows ? "ChevronDown" : "ChevronRight", 14)
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }
                            if showRows {
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    ForEach(summary.rows) { row in
                                        let style = changeBadgeStyle(row.action)
                                        HStack(spacing: 6) {
                                            StatusTag(text: row.action, tint: style.0, background: style.1)
                                            Text(row.kind).cx(12).foregroundStyle(Color.muted)
                                            if row.containsTrade && app.isLocked {
                                                Button("显示交易金额") { app.requestTransferAccess() }.cx(14).hitArea()
                                            } else {
                                                Text(row.title).cx(14).lineLimit(3)
                                            }
                                        }.padding(.vertical, 9).flexStart().thinLine()
                                    }
                                }
                            }
                        }
                        if proposal.orderChanged { Text("包含公司顺序调整").cx(13).foregroundStyle(Color.muted) }
                    }
                    if !proposal.conflicts.isEmpty {
                        FieldCaption("双端都有修改 · 已选择 \(choices.count) / \(proposal.conflicts.count)")
                        if hiddenTradeConflict {
                            Button("显示金额并核对交易冲突") { app.requestTransferAccess() }.cx(14).hitArea()
                        }
                        ForEach(proposal.conflicts.filter { !app.isLocked || !$0.containsTrade }) { row in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.group + " · " + row.title).cx(14, .semibold).lineLimit(3)
                                conflict(row, .local, row.local)
                                conflict(row, .remote, row.remote)
                            }.padding(12).background(
                                Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
                            ).overlay {
                                RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
                                    .stroke(Color.hair, lineWidth: 0.7)
                            }
                        }
                    }
                    if app.inTransfer { ProgressView().frame(maxWidth: .infinity) }
                }.padding(.horizontal, 4)
            },
            footer: {
                AdaptiveButtonPair {
                    SettingsButton(title: "取消", role: .secondary) { dismiss() }.disabled(app.inTransfer)
                } second: {
                    SettingsButton(title: label, role: .primary) { submit(choices) }
                        .disabled(app.inTransfer || hiddenTradeConflict || choices.count != proposal.conflicts.count)
                        .cxID("sync.confirm")
                }
            })
    }
    private var hiddenTradeConflict: Bool {
        app.isLocked && proposal.conflicts.contains(where: { $0.containsTrade })
    }
    private func changeBadgeStyle(_ action: String) -> (Color, Color) {
        if action == "删除" { return (.danger, .surfaceDanger) }
        if action == "修改" { return (Color.auxiliary, Color.auxiliary.opacity(0.11)) }
        return (.action, .surfaceTint)
    }
    func conflict(_ row: Reconcile.Difference, _ pick: Reconcile.Choice, _ value: String) -> some View {
        let selected = choices[row.id] == pick
        return Button {
            choices[row.id] = pick
        } label: {
            HStack(spacing: 8) {
                Mark(selected ? "CircleCheck" : "circle", 18, selected ? .sky : .fog)
                Text((pick == .local ? "手机　" : "思源　") + value).cx(13, selected ? .medium : .regular)
                    .foregroundStyle(selected ? Color.ink : Color.deep).flexStart()
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 10).padding(.vertical, 8).frame(minHeight: 44)
            .background(
                selected ? Color.surfaceTint : Color.surfaceCardTop.opacity(0.75),
                in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous)
                    .stroke(selected ? Color.borderAccent : Color.hair, lineWidth: 0.8)
            }
            .contentShape(Rectangle())
        }
    }
}

private struct ReceiptTransfer: View {
    @Environment(AppStore.self) private var app
    @State private var key = ""
    @State private var generated = ""
    @State private var output: LocalDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var purge = false
    @State private var pending: ReceiptPackage?
    @State private var previewingImages = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            OptionGroup(
                "凭证与恢复范围",
                footer: "请把独立密钥与导出文件分开保管。密钥丢失将无法还原原图。"
            ) {
                if app.isLocked {
                    SettingLink("lock", .action, "解锁后管理成交凭证") {
                        app.requestTransferAccess()
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .center, spacing: 8) {
                            Text("成交凭证独立密钥（64 位）").cx(12.5, .medium).foregroundStyle(Color.muted)
                            Spacer(minLength: 4)
                            Button {
                                generated = SymmetricKey(size: .bits256).withUnsafeBytes { raw in
                                    raw.map { String(format: "%02x", $0) }.joined()
                                }
                                key = generated
                            } label: {
                                Text("生成密钥")
                                    .cx(13, .semibold)
                                    .foregroundStyle(Color.action)
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 32)
                                    .background(Color.surfaceTint, in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous))
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                        }

                        if !generated.isEmpty {
                            Text(generated)
                                .cx(12)
                                .monospacedDigit()
                                .foregroundStyle(Color.muted)
                                .textSelection(.enabled)
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.surfaceInset, in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous))
                        }

                        SecureField(inputHint: "64 位独立密钥", text: $key)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .privacySensitive()
                            .fieldStyle()
                    }
                    .padding(.vertical, 10)

                    SettingsDivider(inset: false)

                    SettingLink("share19", .action, "加密导出当前凭证", key.isEmpty || key != generated ? "请先生成独立密钥" : "") {
                        do {
                            let pack = try ReceiptPackage(app.workspace.local)
                            let sealed = try pack.seal(key)
                            guard try ReceiptPackage.read(sealed, key: key) == pack else {
                                throw ChaoXiError.invalid("加密复核失败。")
                            }
                            output = LocalDocument(sealed)
                            exporting = true
                        } catch { app.message = error.localizedDescription }
                    }
                    .disabled(key.isEmpty || key != generated)
                    .opacity(key.isEmpty || key != generated ? 0.48 : 1)

                    SettingsDivider()

                    SettingLink("import18", .action, "验证并导入凭证", key.isEmpty ? "请先输入 64 位独立密钥" : "") {
                        importing = true
                    }
                    .disabled(key.isEmpty)
                    .opacity(key.isEmpty ? 0.48 : 1)
                }

                SettingsDivider()

                SettingLink("CircleCheck", .muted, "复核业务备份资格") {
                    do {
                        try app.disk.migrate()
                        app.notice("分离及备份标记已复核，系统备份进度请在设备设置中查看")
                    } catch { app.message = "未能完成分离或标记复核，资料仍保留。请释放空间后再试。" }
                }
            }

            if !app.isLocked {
                OptionGroup {
                    SettingLink("Trash2", .danger, "清除恢复副本中的已保存原图", destructive: true) {
                        purge = true
                    }
                }
            }
        }
        .onDisappear { key = ""; generated = ""; pending = nil; output = nil }
        .onChange(of: app.isLocked) { _, locked in
            if locked { key = ""; generated = ""; pending = nil; output = nil }
        }
        .fileExporter(isPresented: $exporting, document: output, contentType: .data, defaultFilename: "receipts.cxmedia") { result in
            output = nil
            if case .failure(let error) = result { app.message = error.localizedDescription }
            else { app.notice("已导出，请单独保管密钥") }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            do {
                guard !app.isLocked else { return }
                let bytes = try LocalDocument.read(try result.get(), limit: ReceiptPackage.limit)
                let pack = try ReceiptPackage.read(bytes, key: key)
                var copy = app.workspace.local
                try pack.restore(into: &copy)
                pending = pack
                previewingImages = true
            } catch { app.message = "密钥、文件或对应交易不匹配，未导入。" }
        }
        .alert("已验证 \(pending?.bindings.count ?? 0) 笔成交，导入原图？", isPresented: $previewingImages) {
            Button("取消", role: .cancel) { pending = nil }
            Button("确认导入") {
                guard !app.isLocked, let pack = pending else { return }
                _ = app.perform("已导入凭证") { try pack.restore(into: &$0.local) }
                pending = nil
            }
        }
        .alert("移除手工、自动和离线恢复副本中的成交图片？", isPresented: $purge) {
            Button("取消", role: .cancel) {}
            Button("清除副本图片", role: .destructive) {
                guard !app.isLocked else { return }
                do { try app.disk.clearRecoveryImages(); app.notice("已处理恢复副本，当前账本未改动") }
                catch { app.message = "部分副本未能处理，请检查本机存储后重试。" }
            }
        } message: { Text("保留当前账本、待传内容和未保存的草稿。此前导出的副本不会改变。") }
    }
}

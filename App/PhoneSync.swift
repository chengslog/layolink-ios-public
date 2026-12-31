import SwiftUI
import UIKit

@MainActor
private final class LinkFinish {
    weak var owner: AppStore?
    var ticket: UIBackgroundTaskIdentifier = .invalid
    var work: Task<Void, Never>?
    var limit: Task<Void, Never>?

    func end() {
        guard ticket != .invalid else { return }
        limit?.cancel()
        if let owner, !owner.linkActive { owner.linkOperation?.cancel() }
        work?.cancel()
        UIApplication.shared.endBackgroundTask(ticket)
        ticket = .invalid
    }

    func start(_ app: AppStore) {
        owner = app
        ticket = UIApplication.shared.beginBackgroundTask(withName: "保存同步进度") { [weak self] in
            Task { @MainActor in self?.end() }
        }
        guard ticket != .invalid else { return }
        limit = Task {
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            end()
        }
        work = Task {
            defer { end() }
            await app.linkOperation?.value
            guard !Task.isCancelled, !app.linkActive, app.workspace.local.link?.dirty == true else { return }
            await app.syncLink(finishing: true)
        }
    }
}

extension AppStore {
    var canRefresh: Bool {
        isRoot && editor == nil && taskDraft == nil && !composing && !activePanel && !isSelecting && !showMenu
            && !assistantOpen && drag == nil && !protectedRequest && !inTransfer && !quoteBusy
            && (!prefs.useBiometrics || accessGranted)
    }
    func refreshServices() async {
        if prefs.alerts { scheduleReminders() }
        guard canRefresh else { return }
        let interval = TimeInterval(min(1440, max(5, prefs.refreshInterval ?? 15)) * 60)
        if prefs.updatePrices && prefs.hasPriceService
            && now.timeIntervalSince(prefs.lastPrices ?? .distantPast) > interval
            && now.timeIntervalSince(lastPriceAttempt ?? .distantPast) > 60
        {
            lastPriceAttempt = now
            await requestPrices(silent: true)
        }
    }
    func stopLinkWatch() {
        linkSession = UUID()
        linkWatch?.cancel()
        linkWatch = nil
        linkTimer?.cancel()
        linkTimer = nil
        linkProgress = nil
        linkTransport = ""
    }

    func finishLink() {
        linkActive = false
        stopLinkWatch()
        guard testClock == nil, workspace.local.link?.enabled == true,
              workspace.local.link?.dirty == true || linkOperation != nil else { return }
        LinkFinish().start(self)
    }

    func resumeLink() {
        linkActive = true
        legacyWatch = false
        legacyReceipts = false
        scheduleLink(immediate: true)
    }

    func scheduleLink(immediate: Bool = false) {
        guard testClock == nil, linkActive, !authorizationStopped, workspace.local.link?.enabled == true else { return }
        linkTimer?.cancel()
        linkTimer = Task { [weak self] in
            if !immediate { try? await Task.sleep(for: .milliseconds(1200)) }
            guard !Task.isCancelled, let self, self.linkActive else { return }
            self.linkTimer = nil
            await self.syncLink()
        }
    }

    private func stopAuthorization(_ reset: Bool) {
        authorizationStopped = true
        Task { await JournalImageCache.shared.clear() }
        stopLinkWatch()
        reportLink(reset ? "NAS 资料库已变更，待传资料已保留。请暂停后核对原库并重新配对。"
                         : "设备授权失效，已停止自动同步。请核对配对令牌。", issue: true)
    }

    private func progress(_ api: LinkAPI, confirm: Bool) async {
        guard !legacyReceipts, !authorizationStopped, linkActive, !Task.isCancelled else { return }
        let session = linkSession
        do { try await readProgress(api, confirm: confirm) }
        catch {
            guard session == linkSession, !Task.isCancelled else { return }
            linkProgress = nil
            switch error {
            case LinkExtensionError.advanced: scheduleLink()
            case LinkExtensionError.legacy: legacyReceipts = true
            case LinkExtensionError.unauthorized: stopAuthorization(false)
            case LinkExtensionError.reset: stopAuthorization(true)
            default: break
            }
        }
    }

    private func subscribe(_ api: LinkAPI) {
        guard linkActive, !authorizationStopped, linkWatch == nil, !legacyWatch, testClock == nil else { return }
        let session = linkSession
        linkWatch = Task {
            defer { if session == linkSession { linkWatch = nil } }
            var delay = 1
            while !Task.isCancelled, session == linkSession, linkActive,
                  let state = workspace.local.link, state.enabled {
                if prefs.useBiometrics && !accessGranted { return }
                do {
                    let head = try await api.watch(state)
                    guard session == linkSession, !Task.isCancelled else { return }
                    linkTransport = "在线通知 · 定期复查"
                    delay = 1
                    if head > (workspace.local.link?.rev ?? 0) {
                        await syncLink()
                        if head > (workspace.local.link?.rev ?? 0) {
                            try await Task.sleep(for: .seconds(3))
                        }
                    } else { await progress(api, confirm: false) }
                } catch {
                    guard session == linkSession, !Task.isCancelled else { return }
                    switch error {
                    case LinkExtensionError.legacy:
                        legacyWatch = true
                        linkTransport = "兼容轮询"
                        return
                    case LinkExtensionError.unauthorized: stopAuthorization(false); return
                    case LinkExtensionError.reset: stopAuthorization(true); return
                    default:
                        linkTransport = "通知重连中 · 定期复查"
                        linkProgress = nil
                        try? await Task.sleep(for: .milliseconds(delay * 1000 + Int.random(in: 0...500)))
                        delay = min(32, delay * 2)
                        guard !Task.isCancelled, session == linkSession else { return }
                        await syncLink()
                    }
                }
            }
        }
    }

    func syncLink(_ answers: [String: Reconcile.Choice] = [:], userInitiated: Bool = false, finishing: Bool = false) async {
        guard linkActive || finishing else { return }
        if userInitiated { authorizationStopped = false }
        guard !authorizationStopped else { return }
        if let running = linkOperation {
            await running.value
            guard !Task.isCancelled, linkActive || finishing else { return }
            if authorizationStopped || (!userInitiated && workspace.local.link?.dirty != true) { return }
        }
        guard linkOperation == nil else { return }
        let operation = Task {
            defer { linkOperation = nil }
            await exchange(answers, userInitiated: userInitiated)
        }
        linkOperation = operation
        await withTaskCancellationHandler(operation: { await operation.value }, onCancel: { operation.cancel() })
    }

    private func exchange(_ answers: [String: Reconcile.Choice], userInitiated: Bool) async {
        guard let link = workspace.local.link, link.enabled, !linkBusy, !inTransfer,
              !quoteBusy, editor == nil, taskDraft == nil, drag == nil, !prefs.useBiometrics || accessGranted else {
            if userInitiated {
                reportLink("同步暂未开始。请先解锁、结束编辑或等待其他操作完成，再点「立即重试」。", issue: true)
            }
            return
        }
        do {
            let api = try LinkAPI.secure(link.address, token: Secret.linkToken.read())
            defer { if !Task.isCancelled { subscribe(api) } }
            do { try await runLink(api, answers: answers) }
            catch {
                if !linkConflicts.isEmpty { await progress(api, confirm: false) }
                throw error
            }
            await progress(api, confirm: true)
        } catch LinkExtensionError.unauthorized {
            stopAuthorization(false)
        } catch LinkExtensionError.reset {
            stopAuthorization(true)
        } catch is CancellationError where !userInitiated {
            // Opening an editor or pausing can interrupt a poll without a network error.
            return
        } catch {
            let reason = (error as? ChaoXiError)?.localizedDescription ?? "同步未完成，请检查网络并重试。待传资料已保留。"
            reportLink(reason, issue: true)
            if userInitiated && linkConflicts.isEmpty { message = reason }
        }
    }
}

extension HomeSyncStatus {
    func badge(on day: DayBoundary) -> (String, StatusTone) {
        if case .synced = self { return ("已同步", .success) }
        return (title(on: day), tone)
    }
    var tone: StatusTone {
        switch self {
        case .synced: return .success
        case .problem, .conflict: return .danger
        case .pending, .paused: return .warn
        case .syncing: return .accent
        case .waiting: return .neutral
        }
    }
}

struct HomeSyncButton: View {
    @Environment(AppStore.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduced
    let status: HomeSyncStatus
    var body: some View {
        let text = status.title(on: app.day)
        Button { app.go(.transfer) } label: {
            HStack(spacing: 4) {
                if status == .syncing {
                    if #available(iOS 18.0, *) {
                        Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 11, weight: .medium))
                            .foregroundStyle(status.tone.foreground).symbolEffect(.rotate, isActive: !reduced)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 11, weight: .medium))
                            .foregroundStyle(status.tone.foreground)
                    }
                } else { Circle().fill(status.tone.foreground).frame(width: 6, height: 6) }
                ViewThatFits(in: .horizontal) {
                    Text(text).fixedSize()
                    Text(status.compactCaption ?? (text.hasPrefix("已同步") ? "已同步" : "上次同步"))
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                .cx(11, .medium, capped: true).monospacedDigit()
                .foregroundStyle(status.tone.foreground)
            }
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(status.tone.background, in: Capsule()).hitArea()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("NAS 同步，" + text)
        .accessibilityHint("打开同步与数据")
        .accessibilityShowsLargeContentViewer { Text(text) }
        .cxID("home.sync")
    }
}

struct LinkSettings: View {
    @Environment(AppStore.self) private var app
    @AppStorage("layolink.testedEndpoint") private var testedAddress = ""
    @State private var address = LinkAPI.defaultAddress
    @State private var token = ""
    @State private var testing = false
    @State private var confirm = false
    @State private var archive = false
    @State private var decisions: [String: Reconcile.Choice] = [:]
    @State private var reviewLegacy = false
    @State private var legacyCount = 0
    @State private var legacySnapshot: LinkState?
    private var state: LinkState? { app.workspace.local.link }
    var body: some View {
        let enabled = state?.enabled == true
        let hasPending = state?.dirty == true || state?.pending != nil
        let hasConflict = !app.linkConflicts.isEmpty || state?.unresolved == true
        let isIssue = app.linkIssue
        let pill = app.homeSyncStatus()?.badge(on: app.day) ?? ("未启用", StatusTone.neutral)
        let footerText = enabled
            ? "暂停后会保留未上传修改，重新启用时自动合并。"
            : "使用这台 iPhone 的编辑令牌（editor）。手机或电脑都能先配对，已有资料会合并。"

        VStack(alignment: .leading, spacing: 10) {
            OptionGroup("云端与 NAS 同步", footer: footerText) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text("叠应 NAS 同步").cx(14.5, .semibold).foregroundStyle(Color.ink)
                        if let device = state?.device.nonempty {
                            StatusPill(text: device, tone: .neutral, dot: false)
                        }
                        Spacer(minLength: 4)
                        StatusPill(text: pill.0, tone: pill.1)
                    }
                    if enabled && (hasConflict || isIssue) {
                        if hasConflict && isIssue {
                            Text("连接异常，请检查网络或访问凭证。").cx(12).foregroundStyle(Color.muted)
                        }
                        if hasPending {
                            Text("本机还有待上传的修改，已保留。").cx(12).foregroundStyle(Color.muted)
                        }
                    }
                    if enabled, let link = state {
                        LinkProgressView(link: link, progress: app.linkProgress, transport: app.linkTransport)
                    }
                    if let last = state?.success {
                        Text("最近成功 · " + last.formatted()).cx(12.5).monospacedDigit().foregroundStyle(Color.muted)
                    }
                    if app.isPreview {
                        Text("示例不会上传。仅有示例时可在下方选择「从空白开始」。已有自己的内容请先核对备份。")
                            .cx(12.5).foregroundStyle(Color.muted).lineSpacing(3)
                            .padding(.horizontal, 11).padding(.vertical, 9).flexStart()
                            .background(Color.surfaceInset, in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous))
                    }
                    if !enabled {
                        if app.hasUnconfirmedExchange {
                            Text("有旧版待确认批次，请在下方导入电脑回执或核对后封存。").cx(13).foregroundStyle(Color.warn)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        EntryText("HTTPS 服务根地址", field($address), "https://域名:端口", key: "link.address")
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        if state?.restored == true {
                            Text("设备还原后已暂停同步。请核对工作区和未确认批次，重新输入本机令牌。若旧批次状态不明，请封存后重新配对。")
                                .cx(13).foregroundStyle(Color.warn)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        PasswordEntry("本机令牌", field($token), state?.restored == true ? "请重新输入" : "已保存可留空")
                        AdaptiveButtonPair {
                            SettingsButton(title: "配对并启用", role: .primary) {
                                if let reason = app.pairingBlocker { showIssue(reason) }
                                else { confirm = true }
                            }
                            .cxID("link.enable")
                        } second: {
                            SettingsButton(
                                title: testing ? "测试中…" : "测试连接",
                                role: .secondary,
                                loading: testing
                            ) {
                                connect(false)
                            }
                            .cxID("link.test")
                        }
                    } else {
                        AdaptiveButtonPair {
                            SettingsButton(
                                title: app.linkBusy ? "同步中…" : "立即同步",
                                role: .primary,
                                loading: app.linkBusy
                            ) {
                                Task { await app.syncLink(userInitiated: true) }
                            }
                        } second: {
                            SettingsButton(title: "暂停同步", role: .secondary) {
                                app.update { $0.local.link?.enabled = false }
                                if state?.enabled == false { app.reportLink("已暂停，待传资料保留在本机。") }
                            }
                        }
                    }
                    if testing || app.linkBusy || app.inTransfer {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).tint(.action)
                            Text(app.linkBusy ? "正在同步…" : testing ? "正在连接 NAS…" : "正在处理离线文件…")
                                .cx(13).foregroundStyle(Color.muted)
                        }
                    } else if !app.linkMessage.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Mark(isIssue ? "info18" : "CircleCheck", 14, isIssue ? .warn : .success)
                                .padding(.top, 1.5)
                            Text(app.linkMessage)
                                .cx(12.5)
                                .foregroundStyle(isIssue ? Color.warn : Color.success)
                                .fixedSize(horizontal: false, vertical: true)
                                .flexStart()
                                .cxID("link.feedback")
                        }
                        .padding(.horizontal, 11).padding(.vertical, 8)
                        .background(
                            isIssue ? Color.surfaceWarn : Color.surfaceSuccess,
                            in: RoundedRectangle(cornerRadius: CXRadius.button, style: .continuous))
                    }
                    if app.isLocked && app.linkConflicts.contains(where: { $0.containsTrade }) {
                        SettingsButton(title: "显示金额并核对交易冲突", role: .secondary) {
                            app.requestTransferAccess()
                        }
                    }
                    ForEach(app.linkConflicts.filter { !app.isLocked || !$0.containsTrade }) { row in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                StatusPill(text: row.group, tone: .accent, dot: false)
                                Text(row.title).cx(14, .semibold).foregroundStyle(Color.ink).lineLimit(3)
                            }
                            if row.group == "成交复核" {
                                Text("请核对成交单。保留两笔会新增本机这笔，不会替换 NAS 记录。").cx(12).foregroundStyle(Color.muted)
                                linkChoice(row, .local, "确为多笔，全部保留", row.local)
                                linkChoice(row, .remote, "重复，只留 NAS 成交", row.remote)
                            } else if row.group == "来账复核" {
                                linkChoice(row, .remote, "确为多笔，保留来账", row.remote)
                                linkChoice(row, .local, "重复，从 NAS 删除来账", row.remote)
                            } else if row.group == "重复" {
                                Text("服务端仅接受一个后继。本机分支将保留在备份，按需另建待办。")
                                    .cx(12).foregroundStyle(Color.muted).lineSpacing(3)
                                Text("本机 · " + row.local).cx(13).foregroundStyle(Color.ink)
                            } else if row.localAllowed {
                                linkChoice(row, .local, row.localLabel, row.local)
                            } else {
                                Text("本机 · " + row.local).cx(13).foregroundStyle(Color.ink)
                                Text("关联项不能直接复活。可暂留核对，或备份后接受删除。").cx(12).foregroundStyle(Color.muted)
                            }
                            if row.group != "成交复核" && row.group != "来账复核" {
                                linkChoice(row, .remote, "服务端", row.remote)
                            }
                        }
                        .padding(12).flexStart()
                        .background(Color.surfaceInset, in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
                                .stroke(Color.hair, lineWidth: 0.5)
                        }
                    }
                    if !app.linkConflicts.isEmpty {
                        Text("可先处理已选项，其余保留待核对。请核对成交单后再处理相似交易。")
                            .cx(12).foregroundStyle(Color.muted)
                        SettingsButton(title: "备份并应用已选项（替换上次备份）", role: .primary) {
                            let allowed = app.linkConflicts.filter { !app.isLocked || !$0.containsTrade }.map(\.id)
                            let choices = decisions.filter { allowed.contains($0.key) }
                            decisions = [:]
                            Task { await app.syncLink(choices, userInitiated: true) }
                        }
                        .disabled(!app.linkConflicts.contains(where: { decisions[$0.id] != nil && (!app.isLocked || !$0.containsTrade) }))
                    }
                }
                .padding(.vertical, 12)
                .disabled(testing || app.linkBusy || app.inTransfer)
            }

            if !enabled && state != nil {
                OptionGroup {
                    SettingLink("Trash2", .danger, "封存并断开本机连接", destructive: true) {
                        archive = true
                    }
                    .disabled(testing || app.linkBusy || app.inTransfer)
                }
            }
        }
        .onAppear { address = LinkAPI.initialAddress(state, tested: testedAddress) }
        .onChange(of: app.linkConflicts) { _, _ in decisions = [:] }
        .onChange(of: state?.cursor) { _, _ in decisions = [:] }
        .onDisappear { token = "" }
        .alert("封存旧队列并移除设备授权？", isPresented: $archive) {
            Button("取消", role: .cancel) {}
            Button("封存", role: .destructive) {
                do {
                    guard state?.enabled == false, !testing, !app.linkBusy, !app.inTransfer else {
                        throw ChaoXiError.invalid("请先暂停同步并等待当前操作完成。")
                    }
                    var saved = app.workspace.local
                    saved.edition = app.workspace.sample
                    let previous = try Secret.linkToken.read()
                    try app.disk.fallback.save(saved)
                    try Secret.linkToken.save("")
                    guard app.update({ workspace in
                        workspace.local.link = nil
                        return true
                    }) == true else {
                        try Secret.linkToken.save(previous)
                        throw ChaoXiError.invalid("未保存断开设置，请检查本机存储。")
                    }
                    app.linkConflicts = []
                    app.linkReview = nil
                    Task { await JournalImageCache.shared.clear() }
                    app.reportLink("已断开，原资料和队列保存在备份中。")
                } catch {
                    showIssue((error as? ChaoXiError)?.localizedDescription ?? "未完成断开，请检查本机存储。")
                }
            }
        } message: {
            Text("将替换上一次手工备份。请先核对待传和已入账交易，重新配对时不会重放原队列。")
        }
        .alert("首次接入有 \(legacyCount) 笔成交缺少账户",isPresented:$reviewLegacy) {
            Button("取消",role:.cancel) { legacySnapshot = nil }
            Button("按未分配接入") {
                let checked = legacySnapshot
                legacySnapshot = nil
                if let checked { connect(true,reviewed:checked) }
            }
        } message: {
            Text("这些交易会以未分配显示。涉及两端相似成交时仍需单独核对，可在资金页按凭证分配账户。")
        }
        .alert("启用自动双向同步？", isPresented: $confirm) {
            Button("取消", role: .cancel) {}
            Button("启用") { connect(true) }
        } message: {
            Text("待办、标签、项目和投资手记（含正文与交易）将与此 NAS 合并。首次只补齐资料，双方都为空时等待新增。之后的修改和删除也会同步。请核对地址和备份。")
        }
    }
    private func linkChoice(_ row: Reconcile.Difference, _ pick: Reconcile.Choice, _ label: String, _ value: String) -> some View {
        let on = decisions[row.id] == pick
        return Button {
            decisions[row.id] = on ? nil : pick
        } label: {
            HStack(spacing: 8) {
                Mark(on ? "CircleCheck" : "circle", 18, on ? .sky : .fog)
                Text(label + " · " + value).cx(13, on ? .medium : .regular).foregroundStyle(on ? Color.ink : Color.deep)
                    .multilineTextAlignment(.leading).flexStart()
            }
            .padding(.horizontal, 10).padding(.vertical, 8).frame(minHeight: 44)
            .background(on ? Color.surfaceTint : Color.surfaceCardTop.opacity(0.72), in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous)
                    .stroke(on ? Color.borderAccent : Color.hair, lineWidth: 0.8)
            }
        }
    }
    private func field(_ value: Binding<String>) -> Binding<String> {
        Binding(get: { value.wrappedValue }, set: { text in
            if text != value.wrappedValue { app.reportLink("") }
            value.wrappedValue = text
        })
    }
    private func showIssue(_ reason: String) {
        app.reportLink(reason, issue: true)
        app.message = reason
    }
    private func connect(_ enable: Bool, reviewed: LinkState? = nil) {
        if enable, let reason = app.pairingBlocker { showIssue(reason); return }
        let url = address.trimmed
        let entered = token.trimmed
        testing = true
        Task {
            defer { testing = false }
            do {
                if state?.restored == true && entered.isEmpty { throw ChaoXiError.invalid("请重新输入本机令牌。") }
                let key = try entered.isEmpty && state?.address == url ? Secret.linkToken.read() : entered
                let api = try LinkAPI.secure(url, token: key)
                let fresh = try await api.connect(url)
                guard address.trimmed == url, token.trimmed == entered else {
                    throw ChaoXiError.invalid("地址或令牌已变化，请重新连接。")
                }
                try LinkAPI.checkPairing(fresh, previous: state, profile: app.workspace.local.pairedID)
                testedAddress = url
                guard enable else {
                    if let reason = app.pairingBlocker {
                        app.reportLink(fresh.connectionSummary + "。暂不能启用。" + reason, issue: true)
                    } else {
                        app.reportLink(fresh.connectionSummary + (fresh.waitingForFirst ? "，可以直接配对。" : ""))
                    }
                    return
                }
                if let reason = app.pairingBlocker { throw ChaoXiError.invalid(reason) }
                guard state?.enabled != true else { throw ChaoXiError.invalid("连接状态已变化，请重新核对。") }
                if state == nil && !fresh.waitingForFirst {
                    let remote = try LinkAPI.packet(fresh)
                    let count = remote.snapshot.journal.entries.filter { $0.isTrade && $0.layoAccount == nil }.count
                    if count > 0 && (reviewed?.view != fresh.view || reviewed?.device != fresh.device ||
                        reviewed?.epoch != fresh.epoch || reviewed?.address != fresh.address) {
                        legacyCount = count
                        legacySnapshot = fresh
                        reviewLegacy = true
                        return
                    }
                }
                var link = state ?? fresh
                if link.restored == true && link.pending != nil {
                    throw ChaoXiError.invalid("请先核对上次未确认批次，封存并断开旧连接后重新配对。不会自动重放。")
                }
                link.restored = nil
                link.enabled = true
                let previous = try Secret.linkToken.read()
                try Secret.linkToken.save(key)
                guard app.update({ workspace in
                    workspace.local.link = link
                    return true
                }) == true else {
                    try Secret.linkToken.save(previous)
                    throw ChaoXiError.invalid("未保存自动同步连接，请检查本机存储。")
                }
                token = ""
                app.authorizationStopped = false
                app.reportLink("已配对，正在核对资料…")
                await app.syncLink(userInitiated: true)
            } catch {
                showIssue((error as? ChaoXiError)?.localizedDescription ?? "连接失败，请核对网络、地址和设备令牌。")
            }
        }
    }
}

private struct LinkProgressView: View {
    let link: LinkState
    let progress: LinkProgress?
    let transport: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("本机已拉取第 \(link.rev) 批 · " + (link.verified.map { "上次核对第 \($0) 批" } ?? "尚未核对"))
                .cx(13, .medium).foregroundStyle(Color.ink)
            if !transport.isEmpty { Text(transport).cx(12).foregroundStyle(Color.muted) }
            if let progress {
                Text("NAS 第 \(progress.rev) 批 · 最近一次查询").cx(12).foregroundStyle(Color.muted)
                ForEach(progress.devices.filter { $0.role == "writer" || $0.id == link.device }) { peer in
                    VStack(alignment: .leading, spacing: 2) {
                        Text((peer.id == link.device ? "本机 · " : "电脑 · ") + peer.id).cx(13, .medium)
                        Text(peer.summary(at: progress.rev)).cx(12).foregroundStyle(Color.muted)
                    }
                }
                Text("在线仅表示最近有连接。确认批次不包含设备尚未上传的修改。")
                    .cx(12).foregroundStyle(Color.muted)
            } else {
                Text("其他设备的确认进度未知").cx(12).foregroundStyle(Color.muted)
            }
        }
    }
}

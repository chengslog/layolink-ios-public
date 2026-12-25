import SwiftUI

extension Color {
    static var optionBlue: Color { .action }
    static var optionSlate: Color { .muted }
    static var optionViolet: Color { .auxiliary }
    static var optionOrange: Color { .progressLead }
    static var optionPink: Color { .auxiliary }
}
struct SettingsShell<Content: View>: View {
    var title: String
    let content: Content
    let empty: NoRows?
    init(_ title: String, empty: NoRows? = nil, @ViewBuilder content: () -> Content) {
        self.empty = empty
        self.title = title
        self.content = content()
    }
    var body: some View {
        VStack(spacing: 0) {
            Heading(title)
            ResultScroll(empty: empty, tail: 42) {
                VStack(alignment: .leading, spacing: 17) { content }
            }.scrollDismissesKeyboard(.interactively)
        }
    }
}
struct OptionGroup<Content: View>: View {
    var label: String
    var badge: String?
    let content: Content
    init(_ label: String = "", badge: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label
        self.badge = badge
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !label.isEmpty || badge != nil {
                HStack(spacing: 8) {
                    if !label.isEmpty {
                        Text(label).cx(13, .medium).foregroundStyle(Color.muted)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Spacer(minLength: 4)
                    if let badge {
                        StatusTag(text: badge, tint: .muted, background: .surfaceControl)
                    }
                }.padding(.horizontal, 12)
            }
            let shape = RoundedRectangle(cornerRadius: CXRadius.card, style: .continuous)
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.surfaceGroup, in: shape)
                .overlay { shape.stroke(Color.borderHighlight, lineWidth: 1) }
                .shadow(color: Color.shadowCool.opacity(0.05), radius: 10, y: 4)
                .shadow(color: Color.shadowCool.opacity(0.03), radius: 1, y: 1)
        }
    }
}
struct SettingRow<Control: View>: View {
    let icon: String, tint: Color, title: String, hint: String
    let control: Control
    init(_ icon: String, _ tint: Color, _ title: String, _ hint: String = "", @ViewBuilder control: () -> Control) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.hint = hint
        self.control = control()
    }
    var body: some View {
        HStack(spacing: 10) {
            Mark(icon, 17, .white).frame(width: 30, height: 30)
                .background(tint, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).cx(14, .medium).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                if !hint.isEmpty {
                    Text(hint).cx(11).foregroundStyle(Color.muted).lineSpacing(1).fixedSize(
                        horizontal: false, vertical: true)
                }
            }.flexStart()
            control
        }.padding(.vertical, 8).frame(minHeight: 56).contentShape(Rectangle())
    }
}
struct PrefToggle: View {
    let icon: String, tint: Color, title: String, hint: String
    @Binding var value: Bool
    init(_ icon: String, _ tint: Color, _ title: String, _ hint: String, _ value: Binding<Bool>) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.hint = hint
        _value = value
    }
    var body: some View {
        SettingRow(icon, tint, title, hint) {
            Toggle(title, isOn: $value).labelsHidden().tint(.sky).scaleEffect(0.87, anchor: .trailing)
                .hitArea().accessibilityLabel(title).cxID("switch." + title)
        }
    }
}
struct SettingLink: View {
    let icon: String, tint: Color, title: String, hint: String
    let action: () -> Void
    init(_ icon: String, _ tint: Color, _ title: String, _ hint: String = "", _ action: @escaping () -> Void) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.hint = hint
        self.action = action
    }
    var body: some View {
        Button(action: action) { SettingRow(icon, tint, title, hint) { Mark("ChevronRight", CXIcon.chevron, .fog) } }
            .accessibilityLabel(title).accessibilityHint(hint).cxID("settings." + title)
    }
}
struct InlineSelect<Content: View>: View {
    var title: String
    let content: Content
    init(_ title: String, @ViewBuilder items: () -> Content) {
        self.title = title
        self.content = items()
    }
    var body: some View {
        Menu {
            content
        } label: {
            HStack(spacing: 4) {
                Text(title).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: 103, alignment: .trailing)
                    .cx(13, .medium).foregroundStyle(Color.action)
                Mark("ChevronDown", 11, .action)
            }.fixedSize(horizontal: false, vertical: true).hitArea()
        }
    }
}
struct Footnote: View {
    var note: String
    init(_ note: String) { self.note = note }
    var body: some View {
        Text(note).cx(12).foregroundStyle(Color.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            .flexStart()
            .padding(.horizontal, 8)
    }
}
extension AppStore {
    func option<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(get: { self.prefs[keyPath: key] }, set: { value in self.change { $0[keyPath: key] = value } })
    }
}
private struct AppearancePicker: View {
    @State private var expanded = false

    var body: some View {
        let current = Appearance.shared.theme
        Button { expanded.toggle() } label: {
            SettingRow("sun", .action, "主题") {
                HStack(spacing: 7) {
                    Circle().fill(Color.action).frame(width: 15, height: 15)
                    Text(current.palette.name).cx(13, .medium).foregroundStyle(Color.action)
                        .fixedSize(horizontal: false, vertical: true)
                    Mark("ChevronDown", 13, .action).rotationEffect(.degrees(expanded ? 180 : 0))
                }
            }
        }
        .accessibilityLabel("主题").accessibilityValue(current.palette.name)
        .accessibilityHint(expanded ? "收起主题选项" : "展开五种浅色主题")
        .cxID("settings.theme")
        if expanded {
            ForEach(AppTheme.allCases) { option in
                let selected = option == current
                let colors = option.palette
                Button { Appearance.shared.select(option) } label: {
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 9)
                            .fill(Color(cx: colors.selected)).frame(width: 37, height: 29)
                            .overlay { Circle().fill(Color(cx: colors.action)).frame(width: 17, height: 17) }
                        Text(colors.name).cx(14, selected ? .semibold : .regular)
                            .foregroundStyle(selected ? Color.action : Color.ink)
                        Spacer(minLength: 4)
                        if selected { Mark("check", 19, .action) }
                    }.padding(.horizontal, 10).frame(minHeight: 48)
                        .background(selected ? Color.surfaceTint : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                }.accessibilityLabel(colors.name).accessibilityAddTraits(selected ? .isSelected : [])
                    .cxID("theme." + option.rawValue)
            }
            Color.clear.frame(height: 8).accessibilityHidden(true)
        }
    }
}

struct PreferenceView: View {
    @Environment(AppStore.self) var app
    @Environment(PhoneUpdates.self) private var updates
    @State private var advanced = false
    @State private var askHistory = false
    @AccessibilityFocusState private var focusFigures: Bool
    var body: some View {
        ScrollViewReader { scroll in
            SettingsShell("设置") {
                basics
                assistant
                tasksAndInvestment
                OptionGroup {
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) { advanced.toggle() }
                        if advanced {
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(140))
                                withAnimation { scroll.scrollTo("more", anchor: .top) }
                            }
                        }
                    } label: {
                        SettingRow("gear", .optionSlate, "高级选项", "同步、隐私与投资管理") {
                            Mark("ChevronRight", CXIcon.chevron, .fog)
                                .rotationEffect(.degrees(advanced ? 90 : 0))
                                .animation(.easeInOut(duration: 0.22), value: advanced)
                        }
                    }.cxID("settings.advanced")
                }.id("more")
                if advanced { AdvancedList() }
                if app.isPreview { Footnote("正在使用示例数据。你的修改会保存在本机。") }
                VStack(spacing: 0) {
                    HStack(alignment: .center, spacing: 8) {
                        Image("LayoLinkSignature").renderingMode(.original).resizable().scaledToFit()
                            .frame(height: 17).fixedSize().accessibilityLabel("叠应 LayoLink")
                        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
                            Text("版本 " + version + (build.map { "（" + $0 + "）" } ?? ""))
                                .cx(11, .medium).monospacedDigit().foregroundStyle(Color.muted)
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color.surfaceControl, in: Capsule())
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine).cxID("settings.brand")
                    Button(updates.checking ? "正在检查…" : "检查更新") {
                        Task { await updates.check(app, manual: true) }
                    }.disabled(updates.checking).foregroundStyle(Color.action).hitArea().cxID("updates.check")
                    if !updates.status.isEmpty { Footnote(updates.status) }
                }.padding(.top, 10)
            }
            .task(id: app.scrollRequest) {
                guard app.scrollRequest == "settings.figures", app.path.last == .settings else { return }
                scroll.scrollTo("settings.figures", anchor: .center)
                // Wait for the returning page to become the active accessibility container.
                do { try await Task.sleep(for: .milliseconds(260)) } catch { return }
                guard app.path.last == .settings else { return }
                focusFigures = true
                app.scrollRequest = nil
            }
        }.alert("清除本机的助手会话与草稿？", isPresented: $askHistory) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) {
                if app.update({ book in
                    book.local.optionsValue.keepChat = false
                    book.local.assistant = nil
                    book.local.assistantLog = nil
                    book.local.workInProgress?["studio"] = nil
                    book.local.workInProgress?["assistant-text"] = nil
                    return true
                }) == true {
                    app.studio = StudioDraft()
                    app.priorCards = []
                    app.report = LocalReport()
                    app.assistantSession = []
                    app.assistantInput = ""
                    app.assistantReply = nil
                }
            }
        }
    }
    var basics: some View {
        let left = app.workspace.local.leftHanded
        let size = app.prefs.largerText ? "大号" : app.prefs.smallerText == true ? "小号" : "标准"
        return OptionGroup("界面与操作") {
            VStack(spacing: 0) { AppearancePicker() }.thinLine()
            SettingRow("plus", Color.action, "加号位置", left ? "按住向右展开" : "按住向左展开") {
                SwitchBar(
                    titles: ["左下", "右下"],
                    index: Binding(
                        get: { left ? 0 : 1 }, set: { n in app.update { $0.local.leftHanded = n == 0 } }),
                    compact: true, key: "side"
                ).frame(minWidth: 116).fixedSize(horizontal: true, vertical: false)
            }.thinLine()
            SettingRow("date", .optionBlue, "日期格式", "今天和待办的日期显示") {
                InlineSelect(app.prefs.shortDate ? "数字" : "中文") {
                    Button("中文") { app.change { $0.shortDate = false } }
                    Button("数字") { app.change { $0.shortDate = true } }
                }
            }.thinLine()
            SettingRow("log", .optionViolet, "文字大小", "调整列表与记录正文") {
                InlineSelect(size) {
                    ForEach(["小号", "标准", "大号"], id: \.self) { label in
                        Button(label) {
                            app.change {
                                $0.smallerText = label == "小号"
                                $0.largerText = label == "大号"
                            }
                        }
                    }
                }
            }
        }
    }
    var assistant: some View {
        OptionGroup("助手与输入") {
            SettingLink("ai", .optionViolet, "助手服务", "待办与投资共用会话") { app.go(.service) }.thinLine()
            PrefToggle(
                "pen", .optionViolet, "保留未完成的草稿", "中断输入时保留草稿，点待办卡片外会保存", app.option(\.keepInput)
            ).thinLine()
            PrefToggle(
                "ai", .optionSlate, "保留助手会话", "关闭后清除对话与助手草稿",
                Binding(
                    get: { app.prefs.keepChat },
                    set: { on in if on { app.change { $0.keepChat = true } } else { askHistory = true } })
            ).thinLine()
            PrefToggle(
                "Mic", Color.action, "本机语音输入", "仅在本机识别普通话，需要语音和麦克风授权。关闭时长按加号可打字。",
                Binding(get: { app.prefs.useSpeech }, set: voice)
            ).thinLine()
            SettingLink("Sparkles", Color.auxiliary, "打开助手", "也可长按加号输入") {
                let request = app.chatRequiresUnlock ? app.beginAuthentication() : nil
                Task {
                    if let request {
                        guard await app.authorizeFunds(request) else { return }
                    }
                    guard !app.chatRequiresUnlock, app.path.last == .settings else { return }
                    app.assistantOpen = true
                    app.voicePhase = .typing
                }
            }
        }
    }
    func voice(_ on: Bool) {
        if !on {
            app.change { $0.useSpeech = false }
            return
        }
        Task {
            if await VoiceInput.authorize() {
                app.change { $0.useSpeech = true }
            } else {
                app.message = "请在系统设置中开启语音识别和麦克风权限，并确认已下载本机普通话识别资源。"
            }
        }
    }
    func setAlerts(_ on: Bool) {
        if !on {
            app.change { $0.alerts = false }
            return
        }
        Task {
            do {
                if try await PhoneAlerts.shared.request() {
                    app.change { $0.alerts = true }
                    app.scheduleReminders()
                } else {
                    app.message = "请在系统设置中打开叠应的通知。"
                }
            } catch { app.message = error.localizedDescription }
        }
    }
    var tasksAndInvestment: some View {
        OptionGroup("待办与投资") {
            SettingRow("box", .optionBlue, "新任务默认归属", "项目内添加时沿用当前项目") {
                InlineSelect(app.workspace.title(for: app.workspace.preferredScope)) {
                    Button("收件箱") { app.change { $0.defaultScope = "inbox" } }
                    Button("今天") { app.change { $0.defaultScope = "today" } }
                    ForEach([Directory.projects, .areas]) { kind in
                        Section(kind.rawValue) {
                            ForEach(
                                app.workspace.groups(kind).filter {
                                    !["completed", "canceled"].contains($0.status ?? "")
                                }
                            ) { row in
                                Button(row.name) {
                                    app.change { $0.defaultScope = TaskScope.directory(kind, row.id).key }
                                }
                            }
                        }
                    }
                }
            }.thinLine()
            PrefToggle(
                "yes", .optionOrange, "今日进度", "在待办顶部显示完成数",
                Binding(get: { !app.prefs.hideProgress }, set: { on in app.change { $0.hideProgress = !on } })
            ).thinLine()
            PrefToggle(
                "bell19", .optionOrange, "待办提醒", "允许本机在你指定的时间发送通知",
                Binding(get: { app.prefs.alerts }, set: setAlerts)
            ).thinLine()
            PrefToggle(
                "chart", .optionPink, "显示涨跌幅", "在公司列表显示百分比",
                Binding(get: { !app.prefs.hideChanges }, set: { on in app.change { $0.hideChanges = !on } })
            ).thinLine()
            SettingRow("lock", .optionBlue, "隐藏金额", "遮住盈亏、持仓与交易金额") {
                Toggle("隐藏金额", isOn: Binding(
                    get: { app.prefs.privateFigures },
                    set: { on in
                        app.lockFunds()
                        app.change { $0.privateFigures = on }
                    }))
                    .labelsHidden().tint(.sky).scaleEffect(0.87, anchor: .trailing).hitArea()
                    .accessibilityLabel("隐藏金额").accessibilityFocused($focusFigures).cxID("switch.隐藏金额")
            }.id("settings.figures")
        }
    }
}

struct AdvancedView: View {
    var body: some View { SettingsShell("高级选项") { AdvancedList() } }
}
struct AdvancedList: View {
    @Environment(AppStore.self) var app
    var body: some View {
        OptionGroup("投资管理") {
            SettingLink("fx", .optionBlue, "汇率与费用", "币种换算、费用核对与补录交割") { app.go(.rates) }.thinLine()
            SettingLink("chart", .optionBlue, "行情与显示", !app.prefs.hasPriceService ? "配置行情来源、刷新间隔" : "刷新间隔和上次更新") {
                app.editor = .quoteSource
            }.thinLine()
            SettingLink("tool", .optionViolet, "投资工具", "估值、周期与自定义观测") { app.go(.studies) }.thinLine()
            SettingLink("bag", .optionBlue, "公司管理", "结束或恢复跟踪") { app.go(.tracking) }
        }
        OptionGroup("数据与隐私") {
            SettingLink("lock", .optionSlate, "验证方式", "面容 ID、设备密码与隐私遮罩") { app.go(.privacy) }.thinLine()
            SettingLink("gear", .optionSlate, "同步与数据", "连接 NAS 同步服务、离线文件与备份") { app.go(.transfer) }.thinLine()
            SettingLink("History", .optionOrange, "最近删除", "恢复本机移除的待办和投资记录") { app.go(.recycle) }
        }
    }
}

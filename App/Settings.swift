import SwiftUI

enum StatusTone {
    case success, warn, danger, accent, neutral

    var foreground: Color {
        switch self {
        case .success: return .success
        case .warn: return .warn
        case .danger: return .danger
        case .accent: return .action
        case .neutral: return .muted
        }
    }

    var background: Color {
        switch self {
        case .success: return .surfaceSuccess
        case .warn: return .surfaceWarn
        case .danger: return .surfaceDanger
        case .accent: return .surfaceTint
        case .neutral: return .surfaceControl
        }
    }
}

struct StatusPill: View {
    let text: String
    var tone: StatusTone = .neutral
    var dot: Bool = true

    var body: some View {
        HStack(spacing: 5) {
            if dot {
                Circle().fill(tone.foreground).frame(width: 6, height: 6)
            }
            Text(text).cx(12, .semibold).foregroundStyle(tone.foreground).lineLimit(1)
        }
        .padding(.horizontal, 8.5).padding(.vertical, 3.5)
        .background(tone.background, in: Capsule())
    }
}

enum SettingsActionRole {
    case primary, secondary, danger
}

struct SettingsActionStyle: ButtonStyle {
    let role: SettingsActionRole
    var loading = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let foreground: Color = loading ? .btnStrongLoadingFg : !enabled ? .btnStrongDisabledFg :
            role == .danger ? .danger : role == .primary ? .btnStrongFg : .btnSoftPrimaryFg
        let fill: Color = loading ? .btnStrongLoadingBg : !enabled ? .btnStrongDisabledBg :
            role == .danger ? .surfaceDanger : role != .primary ? .btnSoftPrimaryBg :
            configuration.isPressed ? .pressedAction : .btnStrongBg
        return configuration.label
            .foregroundStyle(foreground)
            .background(fill, in: Capsule())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
}

struct SettingsButton: View {
    let title: String
    var role: SettingsActionRole = .primary
    var icon: String? = nil
    var loading: Bool = false
    var action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if loading {
                    ProgressView().controlSize(.small).tint(Color.btnStrongLoadingFg)
                } else if let icon {
                    Mark(icon, 15, !enabled ? .btnStrongDisabledFg :
                        role == .primary ? .btnStrongFg : role == .danger ? .danger : .btnSoftPrimaryFg)
                }
                Text(title).cx(13, .medium).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 38)
        }
        .buttonStyle(SettingsActionStyle(role: role, loading: loading))
        .disabled(loading)
    }
}

private struct AdaptivePairLayout: Layout {
    let spacing: CGFloat
    let stackThreshold: CGFloat
    let forceVertical: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 340
        let vertical = shouldStack(width: width, subviews: subviews)
        if vertical {
            let childProposal = ProposedViewSize(width: width, height: nil)
            let heights = subviews.map { $0.sizeThatFits(childProposal).height }
            let total = heights.reduce(0, +) + spacing * CGFloat(max(0, subviews.count - 1))
            return CGSize(width: width, height: total)
        }
        let colWidth = max(1, (width - spacing * CGFloat(max(0, subviews.count - 1))) / CGFloat(subviews.count))
        let childProposal = ProposedViewSize(width: colWidth, height: nil)
        let maxHeight = subviews.map { $0.sizeThatFits(childProposal).height }.max() ?? 44
        return CGSize(width: width, height: maxHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let vertical = shouldStack(width: bounds.width, subviews: subviews)
        if vertical {
            var y = bounds.minY
            let childProposal = ProposedViewSize(width: bounds.width, height: nil)
            for subview in subviews {
                let size = subview.sizeThatFits(childProposal)
                subview.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: childProposal)
                y += size.height + spacing
            }
        } else {
            let colWidth = max(1, (bounds.width - spacing * CGFloat(max(0, subviews.count - 1))) / CGFloat(subviews.count))
            let childProposal = ProposedViewSize(width: colWidth, height: bounds.height)
            var x = bounds.minX
            for subview in subviews {
                subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: childProposal)
                x += colWidth + spacing
            }
        }
    }

    private func shouldStack(width: CGFloat, subviews: Subviews) -> Bool {
        if forceVertical || width < stackThreshold || subviews.count != 2 { return true }
        let colWidth = (width - spacing) / 2
        return subviews.contains { $0.sizeThatFits(.unspecified).width > colWidth }
    }
}

struct AdaptiveButtonPair<First: View, Second: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let first: First
    let second: Second

    init(@ViewBuilder first: () -> First, @ViewBuilder second: () -> Second) {
        self.first = first()
        self.second = second()
    }

    var body: some View {
        AdaptivePairLayout(spacing: 8, stackThreshold: 292, forceVertical: dynamicTypeSize >= .xxLarge) {
            first
            second
        }
    }
}

struct SettingsSegment<Option: Hashable>: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var dynamicSize
    let options: [(Option, String)]
    @Binding var selection: Option
    var key: String? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let layout = dynamicSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(Array(options.enumerated()), id: \.offset) { index, item in
                let selected = selection == item.0
                Button {
                    withAnimation(reduced ? LayoMotion.reducedFade : LayoMotion.microTap) { selection = item.0 }
                } label: {
                    Text(item.1)
                        .cx(13, selected ? .semibold : .medium)
                        .foregroundStyle(selected ? Color.ink : Color.muted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .fill(Color.selectedSurface)
                                    .shadow(color: Color.shadowCool.opacity(0.08), radius: 3, y: 1)
                            }
                        }
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(item.1)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .cxID(key.map { "\($0).\(index)" } ?? "segment.\(item.1)")
            }
        }
        .padding(.horizontal, 3)
        .background { shape.fill(Color.surfaceControl).padding(.vertical, dynamicSize.isAccessibilitySize ? 0 : 4) }
    }
}

struct SettingsDivider: View {
    var inset: Bool = true
    var edgeToEdge: Bool = false

    var body: some View {
        Rectangle()
            .fill(Color.hair)
            .frame(height: 0.5)
            .padding(.leading, edgeToEdge ? -14 : (inset ? 32 : 0))
            .padding(.trailing, -14)
    }
}

struct SettingsNavBar<Trailing: View>: View {
    @Environment(AppStore.self) private var app
    @Environment(\.cxActivePage) private var active
    let title: String
    let backTitle: String?
    let onBack: (() -> Void)?
    let trailing: Trailing

    init(
        _ title: String,
        backTitle: String? = nil,
        onBack: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.backTitle = backTitle
        self.onBack = onBack
        self.trailing = trailing()
    }

    private var resolvedBackTitle: String {
        if let backTitle { return backTitle }
        if onBack != nil { return "对话" }
        return app.path.count <= 1 ? app.tab.rawValue : "设置"
    }

    var body: some View {
        ZStack {
            Text(title)
                .cx(16, .medium, capped: true)
                .foregroundStyle(Color.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 88)
                .accessibilityAddTraits(.isHeader)

            HStack(spacing: 8) {
                Button {
                    if let onBack { onBack() } else { app.back() }
                } label: {
                    HStack(spacing: 3) {
                        Mark("left", 15, .action)
                        Text(resolvedBackTitle)
                            .cx(13, .medium, capped: true)
                            .foregroundStyle(Color.action)
                            .lineLimit(1)
                    }
                    .padding(.leading, 8).padding(.trailing, 11)
                    .frame(minHeight: 32)
                    .toolbarGlass(in: Capsule())
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(onBack != nil ? "返回对话" : "返回")
                .cxID(onBack != nil ? "assistant.service.back" : (active ? "back" : "back.inactive"))
                .accessibilityHidden(onBack == nil && !active)

                Spacer(minLength: 4)
                trailing
            }
            .padding(.horizontal, 14)
        }
        .frame(minHeight: 48)
        .background { TopBarSurface() }
    }
}

struct SettingsShell<Trailing: View, Content: View>: View {
    var title: String
    let content: Content
    let empty: NoRows?
    private let backTitle: String?
    private let onBack: (() -> Void)?
    private let trailing: Trailing

    init(
        _ title: String,
        empty: NoRows? = nil,
        backTitle: String? = nil,
        onBack: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.empty = empty
        self.backTitle = backTitle
        self.onBack = onBack
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsNavBar(title, backTitle: backTitle, onBack: onBack) { trailing }
            ResultScroll(empty: empty, tail: 32, feather: false) {
                VStack(alignment: .leading, spacing: 15) { content }
            }
            .scrollDismissesKeyboard(.interactively)
            .softScrollEdge()
        }
    }
}

extension SettingsShell where Trailing == EmptyView {
    init(
        _ title: String,
        empty: NoRows? = nil,
        backTitle: String? = nil,
        onBack: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title, empty: empty, backTitle: backTitle, onBack: onBack, trailing: { EmptyView() }, content: content)
    }
}

struct OptionGroup<Content: View>: View {
    var label: String
    var badge: String?
    var footer: String?
    let content: Content

    init(_ label: String = "", badge: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label
        self.badge = badge
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !label.isEmpty {
                Text(label).cx(12, .medium).foregroundStyle(Color.muted)
                    .padding(.horizontal, 6)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .plate(CXRadius.group)
            if let note = [badge, footer].compactMap({ $0?.nonempty }).joined(separator: " · ").nonempty {
                Footnote(note)
            }
        }
    }
}

struct SettingRow<Control: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicSize
    let icon: String, tint: Color, title: String, hint: String
    var destructive: Bool = false
    let control: Control

    init(
        _ icon: String,
        _ tint: Color,
        _ title: String,
        _ hint: String = "",
        destructive: Bool = false,
        @ViewBuilder control: () -> Control
    ) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.hint = hint
        self.destructive = destructive
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 10) {
            if !icon.isEmpty {
                Mark(icon, 18, destructive ? .danger : tint)
                    .frame(width: 22, height: 22)
            }
            let layout = dynamicSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) :
                AnyLayout(HStackLayout(spacing: 8))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .cx(14.5, .medium)
                    .foregroundStyle(destructive ? Color.danger : Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if !hint.isEmpty {
                    Text(hint)
                        .cx(13)
                        .foregroundStyle(Color.muted)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
                .flexStart()
                control
            }
        }
        .padding(.vertical, 2)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

struct PrefToggle: View {
    let icon: String, tint: Color, title: String, hint: String
    @Binding var value: Bool

    init(_ icon: String, _ tint: Color, _ title: String, _ hint: String = "", _ value: Binding<Bool>) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.hint = hint
        _value = value
    }

    var body: some View {
        SettingRow(icon, tint, title, hint) {
            Toggle(title, isOn: $value)
                .labelsHidden()
                .tint(.action)
                .accessibilityLabel(title)
                .cxID("switch." + title)
        }
    }
}

struct SettingLink<Trailing: View>: View {
    let icon: String, tint: Color, title: String, hint: String
    let destructive: Bool
    let showChevron: Bool
    let value: String
    let trailing: Trailing
    let action: () -> Void

    init(
        _ icon: String,
        _ tint: Color,
        _ title: String,
        _ hint: String = "",
        destructive: Bool = false,
        showChevron: Bool = true,
        value: String = "",
        @ViewBuilder trailing: () -> Trailing,
        action: @escaping () -> Void
    ) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.hint = hint
        self.destructive = destructive
        self.showChevron = showChevron
        self.value = value
        self.trailing = trailing()
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            SettingRow(icon, tint, title, hint, destructive: destructive) {
                HStack(spacing: 6) {
                    trailing
                    if showChevron && !destructive {
                        Mark("ChevronRight", CXIcon.chevron, .fog)
                    }
                }
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityHint(hint)
        .cxID("settings." + title)
    }
}

extension SettingLink where Trailing == EmptyView {
    init(
        _ icon: String,
        _ tint: Color,
        _ title: String,
        _ hint: String = "",
        destructive: Bool = false,
        showChevron: Bool = true,
        _ action: @escaping () -> Void
    ) {
        self.init(icon, tint, title, hint, destructive: destructive, showChevron: showChevron, trailing: { EmptyView() }, action: action)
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
                Text(title)
                    .cx(13, .medium)
                    .foregroundStyle(Color.action)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Mark("ChevronDown", 11, .action)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }
}

struct Footnote: View {
    var note: String
    init(_ note: String) { self.note = note }

    var body: some View {
        Text(note)
            .cx(12)
            .foregroundStyle(Color.muted)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .flexStart()
            .padding(.horizontal, 14)
    }
}

extension AppStore {
    func option<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(get: { self.prefs[keyPath: key] }, set: { value in self.change { $0[keyPath: key] = value } })
    }
}

private struct ThemeBadge: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Color.action).frame(width: 6, height: 6)
            Text(Appearance.shared.theme.shortName + (scheme == .dark ? " · 深" : " · 浅"))
                .cx(11, .medium, capped: true).foregroundStyle(Color.inkSecondary)
        }
        .padding(.horizontal, 9).frame(height: 32)
        .toolbarGlass(in: Capsule())
        .accessibilityHidden(true)
    }
}

private struct AppearancePicker: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicSize
    @Environment(\.cxReduceTransparency) private var opaque

    var body: some View {
        let layout = dynamicSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            ForEach(AppTheme.allCases) { option in
                let selected = Appearance.shared.theme == option
                let swatch = scheme == .dark ? option.darkPalette : option.palette
                let previewInset: CGFloat = 8
                let previewRadius = CXRadius.inner(CXRadius.field, padding: previewInset)
                let frame = RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
                Button { Appearance.shared.select(option) } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color(cx: swatch.bgHeroEffective)).frame(height: 19)
                            HStack(spacing: 4) {
                                Capsule().fill(Color(cx: swatch.bgHeroEffective)).frame(height: 8)
                                    .frame(maxWidth: 74)
                                Spacer(minLength: 0)
                                Circle().fill(Color(cx: swatch.dockBgEffective)).frame(width: 8, height: 8)
                                Circle().fill(Color(cx: swatch.btnStrongPrimaryBg)).frame(width: 8, height: 8)
                            }
                        }
                        .padding(7)
                        .background(Color(cx: swatch.bgCanvas), in: RoundedRectangle(cornerRadius: previewRadius, style: .continuous))
                        HStack(spacing: 3) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(option.displayName).cx(13, .semibold).foregroundStyle(Color.ink)
                                Text(option.englishSubtitle).cx(11).foregroundStyle(Color.inkSecondary)
                            }
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(selected ? Color.action : Color.muted)
                        }
                    }
                    .padding(previewInset).frame(maxWidth: .infinity)
                    .background(selected ? Color.surfaceTint : Color.selectedSurface, in: frame)
                    .overlay { frame.stroke(selected ? Color.action : opaque ? Color.borderInput : Color.hair,
                                             lineWidth: selected ? 1.5 : 0.85) }
                    .contentShape(frame)
                }
                .accessibilityLabel(option.displayName)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .cxID("theme." + option.rawValue)
            }
        }
    }
}

struct AppearanceSettingsView: View {
    @Environment(AppStore.self) private var app
    @AppStorage(AssistantAppearance.key) private var mode: AssistantAppearance = .light

    private var size: Binding<String> {
        Binding(
            get: { app.prefs.largerText ? "大号" : app.prefs.smallerText == true ? "小号" : "标准" },
            set: { label in app.change { $0.largerText = label == "大号"; $0.smallerText = label == "小号" } }
        )
    }

    private var handedness: Binding<Bool> {
        Binding(get: { app.workspace.local.leftHanded }, set: { left in app.update { $0.local.leftHanded = left } })
    }

    var body: some View {
        SettingsShell("外观与显示", trailing: { ThemeBadge() }) {
            OptionGroup("外观与主题", footer: "明暗模式应用于所有页面、弹层与输入框。旧版的五种风景主题已迁移到晨雾玻璃，原有明暗偏好保持不变。") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("风格预设").cx(14.5, .medium)
                    AppearancePicker()
                }.padding(.vertical, 12)
                SettingsDivider(inset: false)
                VStack(alignment: .leading, spacing: 4) {
                    Text("外观模式").cx(14.5, .medium)
                    SettingsSegment(options: AssistantAppearance.allCases.map { ($0, $0.rawValue) },
                                    selection: $mode, key: "appearance.mode")
                }.padding(.top, 12).padding(.bottom, 8)
            }
            OptionGroup("文字与布局", footer: "文字和金额会随系统字号缩放。选择左手后，底部导航和两个操作按钮会一起换边。") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("文字大小").cx(14.5, .medium)
                        Spacer()
                        Text(app.prefs.largerText ? "1.10×" : app.prefs.smallerText == true ? "0.93×" : "1.00×")
                            .cx(12).monospacedDigit().foregroundStyle(Color.muted)
                    }
                    SettingsSegment(options: ["小号", "标准", "大号"].map { ($0, $0) },
                                    selection: size, key: "appearance.size")
                }.padding(.top, 12).padding(.bottom, 8)
                SettingsDivider(inset: false)
                VStack(alignment: .leading, spacing: 4) {
                    Text("底部操作球位置").cx(14.5, .medium)
                    SettingsSegment(options: [(false, "右手"), (true, "左手")],
                                    selection: handedness, key: "appearance.hand")
                }.padding(.top, 12).padding(.bottom, 8)
                SettingsDivider(inset: false)
                SettingRow("date", .action, "日期格式") {
                    InlineSelect(app.prefs.shortDate ? "数字日期" : "中文日期") {
                        Button("中文日期") { app.change { $0.shortDate = false } }
                        Button("数字日期") { app.change { $0.shortDate = true } }
                    }
                    .accessibilityLabel("日期格式")
                    .accessibilityValue(app.prefs.shortDate ? "数字日期" : "中文日期")
                }
            }
        }
    }
}

struct PreferenceView: View {
    @Environment(AppStore.self) var app
    @Environment(PhoneUpdates.self) private var updates
    @AppStorage(AssistantAppearance.key) private var assistantAppearance: AssistantAppearance = .light
    @State private var askHistory = false
    @State private var requestingAlerts = false
    @AccessibilityFocusState private var focusFigures: Bool

    private var nasStatusPill: (String, StatusTone) {
        app.homeSyncStatus()?.badge(on: app.day) ?? ("未启用", .neutral)
    }

    private var assistantStatusPill: (String, StatusTone) {
        switch app.studioOptions.provider {
        case .local: return ("本机整理", .neutral)
        case .compatible: return app.prefs.endpoint.isEmpty ? ("未配置", .neutral) : ("兼容接口", .neutral)
        case .plan:
            let status = PlanSession.shared.status
            if status.hasSuffix(" · 已授权") { return ("ChatGPT", .success) }
            if status.hasSuffix(" · 需刷新") { return ("需刷新", .warn) }
            if status.hasSuffix(" · 未授权套餐") { return ("未授权", .warn) }
            return ("未登录", .neutral)
        }
    }

    private var quoteStatusText: String {
        guard app.prefs.hasPriceService else { return "未配置" }
        let minutes = app.prefs.refreshInterval ?? 15
        if app.prefs.publicPrices == true {
            return app.prefs.updatePrices ? "公开 · \(minutes) 分钟" : "公开行情"
        }
        return app.prefs.updatePrices ? "自定 · \(minutes) 分钟" : "自定服务"
    }

    private var pendingRatesCount: Int {
        app.workspace.allRecords.filter {
            $0.isTrade && ($0.isPending || ($0.actualAmountCny == nil && $0.priceCurrency != nil && $0.priceCurrency != "CNY" && $0.historicalRate == nil))
        }.count
    }

    private var studyCount: Int {
        let saved = app.workspace.local.metrics ?? []
        let savedIDs = Set(saved.map(\.id))
        return saved.count + app.workspace.valuations.filter { $0.id.hasPrefix("valuation:") && !savedIDs.contains($0.id) }.count
    }

    private var trackingCount: Int {
        app.workspace.allCompanies.filter { $0.hidden != true && $0.group == .holding }.count
    }

    var body: some View {
        ScrollViewReader { scroll in
            SettingsShell("设置", trailing: { ThemeBadge() }) {
                coreServicesSection
                appearanceSection
                tasksSection
                investmentSection
                securityAndUpdatesSection
                if app.isPreview { Footnote("正在使用示例数据。你的修改会保存在本机。") }
                brandFooter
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
        }
        .alert("清除本机的助手会话与草稿？", isPresented: $askHistory) {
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
        } message: {
            Text("关闭后会立即清除当前设备上的助手对话和草稿，待办与投资记录不受影响。")
        }
    }

    var coreServicesSection: some View {
        let nas = nasStatusPill
        let ai = assistantStatusPill
        return OptionGroup("核心状态与服务") {
            SettingLink("layers13", .action, "同步与数据", value: nas.0, trailing: {
                StatusPill(text: nas.0, tone: nas.1)
            }) { app.go(.transfer) }
            SettingsDivider()
            SettingLink("Sparkles", .action, "助手服务", value: ai.0, trailing: {
                StatusPill(text: ai.0, tone: ai.1)
            }) { app.go(.service) }
            SettingsDivider()
            SettingLink("chart", .action, "行情与显示", value: quoteStatusText, trailing: {
                Text(quoteStatusText).cx(13).foregroundStyle(Color.muted).lineLimit(1)
            }) { app.editor = .quoteSource }
        }
    }

    var tasksSection: some View {
        OptionGroup("待办") {
            SettingRow("box", .action, "新任务默认归属") {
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
            }
            SettingsDivider()
            PrefToggle(
                "yes", .action, "今日进度", "",
                Binding(get: { !app.prefs.hideProgress }, set: { on in app.change { $0.hideProgress = !on } })
            )
            SettingsDivider()
            SettingRow("bell19", .action, "待办提醒") {
                if requestingAlerts {
                    ProgressView().controlSize(.small).tint(.action).frame(minWidth: 44, minHeight: 44)
                } else {
                    Toggle("待办提醒", isOn: Binding(get: { app.prefs.alerts }, set: setAlerts))
                        .labelsHidden().tint(.action)
                        .accessibilityLabel("待办提醒").cxID("switch.待办提醒")
                }
            }
            SettingsDivider()
            PrefToggle("pen", .action, "保留未完成的草稿", "", app.option(\.keepInput))
        }
    }

    var investmentSection: some View {
        let pendingRates = pendingRatesCount
        let studies = studyCount
        let tracking = trackingCount
        return OptionGroup("投资手记") {
            SettingRow("eyeOff22", .action, "隐藏金额", "遮住收益、曲线与报告转存的复盘。旧稿和手写内容不变") {
                Toggle("隐藏金额", isOn: Binding(
                    get: { app.prefs.privateFigures },
                    set: { on in
                        app.lockFunds()
                        app.change { $0.privateFigures = on }
                    }))
                    .labelsHidden().tint(.action)
                    .accessibilityLabel("隐藏金额").accessibilityFocused($focusFigures).cxID("switch.隐藏金额")
            }.id("settings.figures")
            SettingsDivider()
            PrefToggle(
                "chart", .action, "显示涨跌幅", "",
                Binding(get: { !app.prefs.hideChanges }, set: { on in app.change { $0.hideChanges = !on } })
            )
            SettingsDivider()
            SettingLink("fx", .action, "汇率与费用", value: pendingRates == 0 ? "已核对" : "\(pendingRates) 笔待核对", trailing: {
                if pendingRates > 0 {
                    StatusPill(text: "\(pendingRates) 待核对", tone: .warn, dot: false)
                }
            }) { app.go(.rates) }
            SettingsDivider()
            SettingLink("tool", .action, "投资工具", value: "\(studies) 组指标", trailing: {
                if studies > 0 {
                    Text("\(studies) 组指标").cx(13).foregroundStyle(Color.muted).monospacedDigit()
                }
            }) { app.go(.studies) }
            SettingsDivider()
            SettingLink("bag", .action, "公司管理", value: "\(tracking) 家跟踪", trailing: {
                Text("\(tracking) 家跟踪").cx(13).foregroundStyle(Color.muted).monospacedDigit()
            }) { app.go(.tracking) }
        }
    }

    var appearanceSection: some View {
        let theme = Appearance.shared.theme.displayName + " · " + assistantAppearance.rawValue
        let size = app.prefs.largerText ? "大号" : app.prefs.smallerText == true ? "小号" : "标准"
        let layout = size + (app.workspace.local.leftHanded ? " · 左手" : " · 右手")
        return OptionGroup("外观与显示") {
            SettingLink("moon", .action, "外观与主题", value: theme, trailing: {
                Text(theme).cx(13).foregroundStyle(Color.inkSecondary)
            }) { app.go(.appearance) }
            SettingsDivider()
            SettingLink("log", .action, "文字与布局", value: layout, trailing: {
                Text(layout).cx(13).foregroundStyle(Color.inkSecondary)
            }) { app.go(.appearance) }
        }
    }

    var securityAndUpdatesSection: some View {
        let batches = app.workspace.local.recycle ?? []
        return VStack(alignment: .leading, spacing: 6) {
            OptionGroup("安全、维护与更新", footer: "关闭「保留助手会话」将清除本机对话与草稿，不影响待办与投资记录。") {
                SettingLink("lock", .muted, "验证方式", value: app.prefs.useBiometrics ? DeviceVerification.name : "未开启", trailing: {
                    StatusPill(text: app.prefs.useBiometrics ? DeviceVerification.name : "未开启",
                               tone: app.prefs.useBiometrics ? .success : .neutral, dot: false)
                }) { app.go(.privacy) }
                SettingsDivider()
                SettingLink("Trash2", .muted, "最近删除", value: batches.isEmpty ? "为空" : "\(batches.count) 批", trailing: {
                    Text(batches.isEmpty ? "为空" : "\(batches.count) 批")
                        .cx(13).foregroundStyle(Color.muted).monospacedDigit()
                }) { app.go(.recycle) }
                SettingsDivider()
                PrefToggle(
                    "ai", .muted, "保留助手会话", "",
                    Binding(
                        get: { app.prefs.keepChat },
                        set: { on in if on { app.change { $0.keepChat = true } } else { askHistory = true } })
                )
                SettingsDivider()
                Button {
                    Task { await updates.check(app, manual: true) }
                } label: {
                    SettingRow("repeat19", .muted, updates.checking ? "正在检查更新…" : "检查更新") {
                        if updates.checking {
                            ProgressView().controlSize(.small).tint(.action)
                        } else {
                            HStack(spacing: 6) {
                                Text(updates.summary).cx(13).foregroundStyle(Color.inkSecondary)
                                Mark("ChevronRight", CXIcon.chevron, .fog)
                            }
                        }
                    }
                }
                .disabled(updates.checking)
                .accessibilityLabel("检查更新")
                .accessibilityValue(updates.summary)
                .cxID("updates.check")
            }
            if !updates.status.isEmpty && updates.status != "已是最新版本。" {
                Footnote(updates.status)
            }
        }
    }

    private var brandFooter: some View {
        VStack(spacing: 4) {
            LayoBrandMark(height: 32).accessibilityHidden(true)
            Text("叠应 LayoLink").cx(14.5, .medium).foregroundStyle(Color.ink)
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
               let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                Text("版本 \(version) (\(build))").cx(12).monospacedDigit().foregroundStyle(Color.muted)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .cxID("settings.brand")
    }

    func setAlerts(_ on: Bool) {
        if !on {
            app.change { $0.alerts = false }
            return
        }
        guard !requestingAlerts else { return }
        requestingAlerts = true
        Task { @MainActor in
            defer { requestingAlerts = false }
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
}

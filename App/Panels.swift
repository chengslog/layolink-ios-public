import SwiftUI

extension Binding where Value == String? {
    var plain: Binding<String> {
        Binding<String>(get: { wrappedValue ?? "" }, set: { wrappedValue = $0.isEmpty ? nil : $0 })
    }
}
extension Binding where Value == Int64? {
    func day(default fallback: Date) -> Binding<Date> {
        Binding<Date>(
            get: { wrappedValue.map(DayBoundary.date) ?? fallback },
            set: { wrappedValue = DayBoundary.timestamp($0) })
    }
}
extension View {
    func subdued(_ isMuted: Bool = true) -> some View { foregroundStyle(isMuted ? Color.muted : Color.ink) }
    func circleButton() -> some View {
        frame(width: ToolbarMetrics.diameter, height: ToolbarMetrics.diameter)
            .toolbarGlass(in: Circle()).contentShape(Circle())
    }
    func searchStyle() -> some View {
        self.cx(15).padding(.vertical, 11).padding(.horizontal, 12)
            .background(Color.surfaceTint.opacity(0.75), in: Capsule())
    }
}
/// Native-size controls for floating forms that do not have a navigation bar.
struct PanelDismissButton: View {
    var back = false
    var label = "取消"
    var id = "panel.close"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: back ? "chevron.backward" : "xmark")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.ink)
                .circleButton()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(back ? "返回" : label)
        .cxID(id)
    }
}
struct PanelButton: View {
    var text: String
    var primary: Bool
    var danger: Bool
    var action: () -> Void
    init(_ text: String, primary: Bool = true, danger: Bool = false, action: @escaping () -> Void) {
        self.text = text
        self.primary = primary
        self.danger = danger
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Text(text).cx(15, .semibold).lineLimit(1).minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity, minHeight: 45)
        }.buttonStyle(CapsuleActionStyle(primary: primary, danger: danger))
    }
}
struct Choice: View {
    var text: String
    var icon: String?
    var color: Color
    var hint: String?
    var checked: Bool?
    var action: () -> Void
    init(
        _ text: String, icon: String? = nil, color: Color = .sky, hint: String? = nil, checked: Bool? = nil,
        action: @escaping () -> Void
    ) {
        self.text = text
        self.icon = icon
        self.color = color
        self.hint = hint
        self.checked = checked
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon {
                    Mark(icon, CXIcon.row, color).frame(width: 32, height: 32).background(
                        color.opacity(0.10), in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(text).cx(15, .medium).foregroundStyle(color == Color.danger ? Color.danger : Color.ink)
                        .lineLimit(2)
                    if let hint { Text(hint).cx(12).foregroundStyle(Color.muted).lineLimit(3) }
                }
                Spacer(minLength: 4)
                if let checked {
                    if checked { Mark("check", CXIcon.row) }
                } else {
                    Mark("ChevronRight", CXIcon.chevron, .faint)
                }
            }.padding(.horizontal, 6).padding(.vertical, hint == nil ? 4 : 9)
                .frame(minHeight: 48).contentShape(Rectangle())
        }.accessibilityAddTraits(checked == true ? .isSelected : [])
    }
}
struct FieldCaption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).cx(13, .semibold).foregroundStyle(Color.muted).flexStart().padding(.leading, 3).padding(.top, 3)
    }
}
struct EntryText: View {
    let title: String
    @Binding var value: String
    var hint: String
    var multiline: Bool
    var key: String?
    init(_ title: String, _ value: Binding<String>, _ hint: String = "", lines: Bool = false, key: String? = nil) {
        self.title = title
        _value = value
        self.hint = hint
        multiline = lines
        self.key = key
    }
    var body: some View {
        VStack(spacing: 6) {
            if !title.isEmpty { FieldCaption(title) }
            TextField(inputHint: hint.isEmpty ? title : hint, text: $value, axis: multiline ? .vertical : .horizontal)
                .lineLimit(multiline ? 2...10 : 1...1).padding(.vertical, multiline ? 9 : 0).fieldStyle()
                .accessibilityLabel(title)
                .cxID(key ?? "field." + title)
        }
    }
}
struct Floating<Contents: View, Footer: View>: View {
    let title: String
    var icon: String?
    var sub: String?
    var width: CGFloat
    var dismiss: () -> Void
    var contents: Contents
    var footer: Footer
    private var hasFooter: Bool { Footer.self != EmptyView.self }
    @Environment(\.cxBottom) private var bottom
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var contentSize: CGFloat = 310
    init(
        _ title: String, icon: String? = nil, sub: String? = nil, width: CGFloat = 350,
        dismiss: @escaping () -> Void, @ViewBuilder content: () -> Contents, @ViewBuilder footer: () -> Footer
    ) {
        self.title = title
        self.icon = icon
        self.sub = sub
        self.width = width
        self.dismiss = dismiss
        contents = content()
        self.footer = footer()
    }
    var body: some View {
        GeometryReader { proxy in
            let calendar = icon == "date" || icon == "flag13"
            let margin: CGFloat = calendar ? 4 : (proxy.size.width < 355 ? 12 : 20)
            let cap = proxy.size.height - bottom - (hasFooter ? 133 : 86) - (sub == nil ? 0 : 20)
            ZStack {
                Color.surfaceMask.ignoresSafeArea().contentShape(Rectangle()).onTapGesture {
                    dismiss()
                }.accessibilityHidden(true)
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        if let icon {
                            let tint: Color =
                                icon == "flag13" ? .danger : icon == "tag13" ? Color.auxiliary : .sky
                            Mark(icon, 18, tint).frame(width: 34, height: 34).background(
                                tint.opacity(0.09), in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
                        }
                        let inline = (sub?.count ?? 0) <= 8 && title.count <= 6 && proxy.size.width > 344
                        let layout =
                            inline
                            ? AnyLayout(HStackLayout(spacing: 10))
                            : AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                        layout {
                            Text(title).cx(17, .bold).lineLimit(1).minimumScaleFactor(0.66).accessibilityAddTraits(
                                .isHeader)
                            if let sub { Text(sub).cx(12).foregroundStyle(Color.muted).lineLimit(1) }
                        }.flexStart()
                        PanelDismissButton(label: "收起", action: dismiss)
                    }.padding(.leading, calendar ? 12 : 7).padding(.trailing, calendar ? 4 : -4).frame(minHeight: sub == nil ? 48 : 64)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            contents
                        }.flexStart().padding(.bottom, 5)
                            .background {
                                GeometryReader { g in
                                    Color.clear.onChange(of: g.size.height, initial: true) { _, n in
                                        if abs(contentSize - n) > 0.45 { contentSize = n }
                                    }
                                }
                            }
                    }.scrollIndicators(.automatic).scrollBounceBehavior(.basedOnSize)
                        .scrollDismissesKeyboard(.interactively)
                        .frame(height: max(1, min(contentSize, max(40, cap))))
                    if hasFooter { footer.padding(.horizontal, calendar ? 8 : 0).padding(.top, 7) }
                }.padding(.horizontal, calendar ? 4 : 14).padding(.top, 10).padding(.bottom, hasFooter ? 14 : 9)
                    .frame(width: max(1, min(width, proxy.size.width - 2 * margin))).plate(CXRadius.sheet)
                    .shadow(color: Color.shadowCool.opacity(0.12), radius: 24, y: 12)
                    .transition(reduced ? .opacity : .scale(scale: 0.965).combined(with: .opacity))
            }.frame(width: proxy.size.width, height: proxy.size.height)
        }.accessibilityAddTraits(.isModal).accessibilityAction(.escape) { dismiss() }
    }
}
extension Floating where Footer == EmptyView {
    init(
        _ title: String, icon: String? = nil, sub: String? = nil, width: CGFloat = 350,
        dismiss: @escaping () -> Void, @ViewBuilder content: () -> Contents
    ) {
        self.init(title, icon: icon, sub: sub, width: width, dismiss: dismiss, content: content) { EmptyView() }
    }
}

struct DateLine: View {
    var title: String
    @Binding var value: Int64?
    var withTime = false
    var fallback: Date = Date()
    var body: some View {
        HStack {
            Text(title).cx(14, .medium)
            Spacer(minLength: 0)
            if value != nil {
                DatePicker(
                    title, selection: $value.day(default: fallback),
                    displayedComponents: withTime ? [.date, .hourAndMinute] : [.date]
                )
                .labelsHidden().datePickerStyle(.compact).fixedSize()
                IconTap("X", "清除" + title, size: 13, color: .muted, width: 32) { value = nil }
            } else {
                Button("设置") { value = DayBoundary(fallback).start }.cx(14, .medium).foregroundStyle(Color.sky)
                    .hitArea()
            }
        }.frame(minHeight: 46)
    }
}

struct SearchBox: View {
    let placeholder: String
    @Binding var text: String
    var id: String?
    var body: some View {
        HStack(spacing: 8) {
            Mark("Search", 15, .muted)
            TextField(inputHint: placeholder, text: $text).cx(15).submitLabel(.search)
                .modifier(OptionalID(id: id))
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Mark("X", 12, .muted)
                        .frame(width: 22, height: 22)
                        .background(Color.surfaceCardTop, in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("清空搜索")
            }
        }
        .padding(.leading, 12).padding(.trailing, text.isEmpty ? 12 : 2)
        .frame(minHeight: 44)
        .background(Color.surfaceCardSolid, in: Capsule())
        .overlay { FieldOutline(shape: Capsule()) }
    }
}
private struct OptionalID: ViewModifier {
    let id: String?
    func body(content: Content) -> some View {
        if let id { content.cxID(id) } else { content }
    }
}

struct FolderBadge: View {
    var kind: Directory
    var item: GroupItem
    var body: some View {
        let tint: Color = kind == .tags ? Color(tag: item.color).opacity(0.14) : Color.sky.opacity(0.06)
        FolderIcon(kind: kind, item: item).frame(width: 36, height: 36)
            .background(tint, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
            .overlay {
                if kind == .tags {
                    RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous)
                        .stroke(Color(tag: item.color).opacity(0.20), lineWidth: 0.7)
                }
            }
    }
}

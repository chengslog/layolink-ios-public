import SwiftUI

extension Color {
    init(cx value: UInt32) {
        self.init(
            .sRGB, red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
            blue: Double(value & 255) / 255, opacity: 1)
    }
    init(tag value: String?) {
        let string = (value ?? "").replacingOccurrences(of: "#", with: "")
        self.init(cx: string.count == 6 ? UInt32(string, radix: 16) ?? 0x6c83a8 : 0x6c83a8)
    }
    // Resolve during each view's body evaluation so Observation can invalidate that view in place.
    private static var palette: AppTheme.Palette { Appearance.shared.theme.palette }
    private static var darkPalette: AppTheme.Palette { Appearance.shared.theme.darkPalette }
    private static func adaptive(_ light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        let lightColor = UIColor(
            red: CGFloat((light >> 16) & 255) / 255,
            green: CGFloat((light >> 8) & 255) / 255,
            blue: CGFloat(light & 255) / 255, alpha: lightAlpha)
        let darkColor = UIColor(
            red: CGFloat((dark >> 16) & 255) / 255,
            green: CGFloat((dark >> 8) & 255) / 255,
            blue: CGFloat(dark & 255) / 255, alpha: darkAlpha)
        return Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? darkColor : lightColor })
    }
    static var ink: Color { adaptive(palette.ink, dark: darkPalette.ink) }
    static var deep: Color { ink }
    static var sky: Color { adaptive(palette.action, dark: darkPalette.action) }
    static var action: Color { sky }
    static var pressedAction: Color { adaptive(palette.pressed, dark: darkPalette.pressed) }
    static var auxiliary: Color { adaptive(palette.secondary, dark: darkPalette.secondary) }
    static var progressLead: Color { adaptive(palette.accent, dark: darkPalette.accent) }
    static var muted: Color { adaptive(palette.muted, dark: darkPalette.muted) }
    static var fog: Color { muted.opacity(0.88) }
    static var faint: Color { muted.opacity(0.76) }
    static var hair: Color { muted.opacity(0.17) }
    static var haze: Color { surfaceSoft }
    static var canvasEdge: Color { adaptive(palette.edge, dark: darkPalette.edge) }
    static var canvasCenter: Color { adaptive(palette.center, dark: darkPalette.center) }
    static var surfaceCardTop: Color { adaptive(palette.paper, dark: darkPalette.paper) }
    static var surfaceCardBottom: Color { adaptive(palette.paper, dark: darkPalette.paper) }
    static var surfaceGroup: Color { surfaceCardTop.opacity(0.72) }
    static var surfaceInset: Color { adaptive(palette.soft, dark: darkPalette.soft, lightAlpha: 0.72, darkAlpha: 0.92) }
    static var surfaceSoft: Color { adaptive(palette.soft, dark: darkPalette.soft) }
    static var surfaceControl: Color { surfaceSoft }
    static var surfaceTint: Color { adaptive(palette.selected, dark: darkPalette.selected) }
    static var surfaceMask: Color { ink.opacity(0.22) }
    static var borderHighlight: Color { adaptive(0xffffff, dark: darkPalette.ink, lightAlpha: 0.80, darkAlpha: 0.10) }
    static var borderAccent: Color { sky.opacity(0.22) }
    static var glassBarFill: Color { adaptive(palette.center, dark: darkPalette.edge, lightAlpha: 0.82, darkAlpha: 0.86) }
    static var glassPillFill: Color { adaptive(palette.paper, dark: darkPalette.soft, lightAlpha: 0.84, darkAlpha: 0.88) }
    static var shadowCool: Color { adaptive(palette.ink, dark: 0x000000) }
    static var bodyText: Color { ink }
    static var sectionHeader: Color { muted }

    // Data, warning and destructive roles are independent of the user's appearance.
    static let solar = Color(cx: 0xffbf24)
    static let rise = Color(cx: 0xd33a45)
    static let fall = Color(cx: 0x2263cd)
    static var success: Color { adaptive(0x1b8a5a, dark: 0x38d69d) }
    static var surfaceSuccess: Color { adaptive(0x1b8a5a, dark: 0x38d69d, lightAlpha: 0.12, darkAlpha: 0.16) }
    static var danger: Color { adaptive(0xdb334d, dark: 0xff6278) }
    static var warn: Color { adaptive(0xb66518, dark: 0xf5a54a) }
    static var surfaceDanger: Color { adaptive(0xffecf0, dark: 0xff6278, lightAlpha: 1, darkAlpha: 0.16) }
    static let surfaceRise = Color(cx: 0xd33a45).opacity(0.10)
    static let surfaceFall = Color(cx: 0x2263cd).opacity(0.10)
    static var surfaceWarn: Color { adaptive(0xdf873a, dark: 0xf5a54a, lightAlpha: 0.14, darkAlpha: 0.16) }
    static func market(_ value: Double?) -> Color {
        guard let value else { return .fog }
        if value > 0.000001 { return .rise }
        if value < -0.000001 { return .fall }
        return Color(cx: 0x727986)
    }
}

struct CapsuleActionStyle: ButtonStyle {
    let primary: Bool
    let danger: Bool
    @Environment(\.isEnabled) private var enabled

    init(primary: Bool = true, danger: Bool = false) {
        self.primary = primary
        self.danger = danger
    }

    func makeBody(configuration: Configuration) -> some View {
        let foreground: Color = !enabled ? .faint : danger ? .danger : primary ? .white : .action
        let fill: Color = !enabled ? .surfaceSoft : danger ? .surfaceDanger :
            primary ? (configuration.isPressed ? .pressedAction : .action) : .surfaceTint
        return configuration.label.foregroundStyle(foreground)
            .background(fill, in: Capsule())
            .opacity(configuration.isPressed && (danger || !primary) ? 0.72 : 1)
            .frame(minHeight: 44).contentShape(Rectangle())
    }
}

private struct FieldOutline: View {
    @Environment(\.isFocused) private var focused
    let shape: RoundedRectangle
    init(shape: RoundedRectangle) { self.shape = shape }
    var body: some View {
        shape.stroke(focused ? Color.action : Color.hair, lineWidth: focused ? 1.5 : 0.7)
            .allowsHitTesting(false)
    }
}

enum CXRadius {
    static let badge: CGFloat = 10
    static let button: CGFloat = 10
    static let field: CGFloat = 14
    static let group: CGFloat = 15
    static let card: CGFloat = 20
    static let sheet: CGFloat = 26
}

enum CXIcon {
    static let chevron: CGFloat = 12
    static let meta: CGFloat = 14
    static let row: CGFloat = 19
    static let nav: CGFloat = 22
}

private struct ReadingSize: ViewModifier {
    @Environment(\.dynamicTypeSize) var size
    @Environment(\.cxLargerText) var large
    @Environment(\.cxSmallerText) var small
    let points: CGFloat
    let weight: Font.Weight
    private var factor: CGFloat {
        switch size {
        case .xLarge: return 1.07
        case .xxLarge: return 1.14
        case .xxxLarge: return 1.21
        case .accessibility1: return 1.28
        case .accessibility2: return 1.34
        case .accessibility3: return 1.40
        case .accessibility4, .accessibility5: return 1.46
        default: return 1
        }
    }
    func body(content: Content) -> some View {
        content.font(
            .system(
                size: points * factor
                    * (large && points < 20
                        ? 1.10 : small && points > 12 && points < 20 && !size.isAccessibilitySize ? 0.93 : 1),
                weight: weight))
    }
}
private struct SmallerKey: EnvironmentKey { static let defaultValue = false }
private struct LargerKey: EnvironmentKey { static let defaultValue = false }
private struct BottomKey: EnvironmentKey { static let defaultValue: CGFloat = 12 }
private struct PageMarginKey: EnvironmentKey { static let defaultValue = PageSpacing.standardMargin }
private struct ScrollTailKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
private struct BackSwipeKey: EnvironmentKey { static let defaultValue = false }
private struct ActivePageKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var cxActivePage: Bool {
        get { self[ActivePageKey.self] }
        set { self[ActivePageKey.self] = newValue }
    }
    var cxPageMargin: CGFloat {
        get { self[PageMarginKey.self] }
        set { self[PageMarginKey.self] = newValue }
    }
    var cxCanReturn: Bool {
        get { self[BackSwipeKey.self] }
        set { self[BackSwipeKey.self] = newValue }
    }
    var cxScrollTail: CGFloat {
        get { self[ScrollTailKey.self] }
        set { self[ScrollTailKey.self] = newValue }
    }
    var cxSmallerText: Bool {
        get { self[SmallerKey.self] }
        set { self[SmallerKey.self] = newValue }
    }
    var cxLargerText: Bool {
        get { self[LargerKey.self] }
        set { self[LargerKey.self] = newValue }
    }
    var cxBottom: CGFloat {
        get { self[BottomKey.self] }
        set { self[BottomKey.self] = newValue }
    }
}

private struct PageMargins: ViewModifier {
    @Environment(\.cxPageMargin) private var margin
    func body(content: Content) -> some View {
        content.padding(.horizontal, margin)
    }
}

private struct ScrollTail: ViewModifier {
    @Environment(\.cxScrollTail) private var minimum
    let regular: CGFloat
    func body(content: Content) -> some View {
        content.padding(.bottom, max(regular, minimum))
    }
}

extension View {
    func pageMargins() -> some View { modifier(PageMargins()) }
    func scrollTail(_ regular: CGFloat) -> some View {
        modifier(ScrollTail(regular: regular))
    }
    func cx(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        modifier(ReadingSize(points: size, weight: weight))
    }
    func plate(_ radius: CGFloat = CXRadius.card, shadow: Bool = true) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self.background {
            shape.fill(Color.surfaceCardTop)
                .shadow(color: Color.shadowCool.opacity(shadow ? 0.085 : 0.03), radius: 10, y: 4)
                .shadow(color: Color.shadowCool.opacity(0.045), radius: 1, y: 1)
                .overlay { shape.stroke(Color.borderHighlight, lineWidth: 1) }
        }
    }
    func fieldStyle() -> some View {
        let shape = RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
        return self.cx(15).padding(.horizontal, 12).frame(minHeight: 45)
            .background(Color.surfaceInset, in: shape)
            .overlay { FieldOutline(shape: shape) }
    }
    func compactFieldStyle() -> some View {
        let shape = RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous)
        return self.cx(14).padding(.horizontal, 10).frame(minHeight: 36)
            .background(Color.surfaceInset, in: shape)
            .overlay { FieldOutline(shape: shape) }
    }
    // The navigation and add button float directly over the feed. Avoid adding
    // another solid capsule or a tinted underlay to the system glass.
    @ViewBuilder func dockGlass<S: Shape>(in shape: S) -> some View {
        #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                self.glassEffect(.regular.interactive(), in: shape)
            } else {
                self.background(.ultraThinMaterial, in: shape)
            }
        #else
            self.background(.ultraThinMaterial, in: shape)
        #endif
    }
    @ViewBuilder func glassBar() -> some View {
        #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                self.background(Color.surfaceCardTop.opacity(0.16), in: Capsule())
                    .glassEffect(.regular.tint(Color.surfaceSoft.opacity(0.20)), in: Capsule())
                    .overlay { Capsule().stroke(.white.opacity(0.82), lineWidth: 1).allowsHitTesting(false) }
                    .shadow(color: Color.shadowCool.opacity(0.08), radius: 9, y: 3)
            } else {
                self.softGlass()
            }
        #else
            self.softGlass()
        #endif
    }
    func softGlass() -> some View {
        background(.ultraThinMaterial, in: Capsule())
            .background(Color.surfaceCardTop.opacity(0.66), in: Capsule())
            .overlay { Capsule().stroke(.white.opacity(0.84), lineWidth: 1) }
            .shadow(color: Color.shadowCool.opacity(0.12), radius: 12, y: 5)
    }
    func hitArea(_ width: CGFloat = 44, _ height: CGFloat = 44) -> some View {
        frame(minWidth: width, minHeight: height).contentShape(Rectangle())
    }
    func flexStart() -> some View { frame(maxWidth: .infinity, alignment: .leading) }
    func thinLine(_ top: Bool = false) -> some View {
        overlay(alignment: top ? .top : .bottom) { Rectangle().fill(Color.hair).frame(height: 0.5) }
    }
    func scrollTopFeather(_ enabled: Bool = true) -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: enabled ? PageSpacing.fade : 0)
                Color.black
            }
        }
    }
    func cxID(_ key: String) -> some View { accessibilityIdentifier(key) }
}

struct Mark: View {
    let name: String
    let size: CGFloat
    let color: Color
    init(_ name: String, _ size: CGFloat = 20, _ color: Color = .sky) {
        self.name = name
        self.size = size
        self.color = color
    }
    var body: some View {
        Image("cx-" + name).renderingMode(.template).resizable().scaledToFit().foregroundStyle(color)
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}
struct IconTap: View {
    let name: String
    let label: String
    var size: CGFloat = 20
    var color: Color = .sky
    var width: CGFloat = 44
    var bodyAction: () -> Void
    init(
        _ name: String, _ label: String, size: CGFloat = 20, color: Color = .sky, width: CGFloat = 44,
        _ action: @escaping () -> Void
    ) {
        self.name = name
        self.label = label
        self.size = size
        self.color = color
        self.width = width
        bodyAction = action
    }
    var body: some View {
        Button(action: bodyAction) { Mark(name, size, color).hitArea(width) }.accessibilityLabel(label)
    }
}
struct TaskTick: View {
    var done: Bool
    var muted = false
    var checklist = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let size: CGFloat = checklist ? TaskCardLayout.checkMark : 18
        let shape = RoundedRectangle(cornerRadius: checklist ? 3.85 : 5, style: .continuous)
        ZStack {
            if done {
                shape.fill(muted ? Color.fog : Color.sky).frame(width: size, height: size)
                Mark("check", checklist ? 10.6 : 12, .white)
            } else {
                shape.strokeBorder(Color.progressLead, lineWidth: checklist ? 1.15 : 1.4)
                    .frame(width: size, height: size)
            }
        }
        .scaleEffect(done || checklist ? 1 : 0.96)
        .animation(reduced ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: done)
        .frame(width: 22, height: 22)
    }
}
struct Ring: View {
    let ratio: Double
    var size: CGFloat = 30
    var label = false
    var body: some View {
        ZStack {
            Circle().stroke(Color.surfaceTint, lineWidth: max(1.5, size * 0.098))
            Circle().trim(from: 0, to: CGFloat(min(1, max(0, ratio))))
                .stroke(Color.action, style: StrokeStyle(lineWidth: max(1.5, size * 0.098), lineCap: .round))
                .rotationEffect(.degrees(-90))
            if label {
                Text("\(Int((ratio*100).rounded()))%").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(Color.sky).minimumScaleFactor(0.7)
            } else if ratio >= 1 {
                Mark("check", size * 0.84)
            }
        }.frame(width: size * 0.89, height: size * 0.89).frame(width: size, height: size)
            .accessibilityLabel("已完成 \(Int((ratio*100).rounded()))%")
    }
}

struct Horizon: View {
    @Environment(\.colorScheme) private var colorScheme
    var tab: AppTab
    var detail = false
    var body: some View {
        let theme = Appearance.shared.theme
        let palette = colorScheme == .dark ? theme.darkPalette : theme.palette
        let edge = Color(cx: palette.edge)
        return ZStack(alignment: .top) {
            LinearGradient(colors: [edge, Color(cx: palette.center), edge],
                           startPoint: UnitPoint(x: 0.32, y: 0), endPoint: UnitPoint(x: 0.68, y: 1))
            if colorScheme != .dark {
                if detail {
                    if theme == .dawn {
                        morningLight.frame(height: 205)
                            .mask(LinearGradient(
                                stops: [.init(color: .black, location: 0.52), .init(color: .clear, location: 0.98)],
                                startPoint: .top, endPoint: .bottom))
                    } else {
                        Image("Scene-" + theme.rawValue).resizable().frame(height: 190)
                            .opacity(0.43)
                            .mask(LinearGradient(
                                stops: [.init(color: .black, location: 0.47),
                                        .init(color: .black.opacity(0.73), location: 0.57),
                                        .init(color: .clear, location: 0.82)],
                                startPoint: .top, endPoint: .bottom))
                    }
                } else {
                    homeScene(theme)
                }
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }

    // Leave both the title and the fine lines of the original artwork on a quiet background.
    private func homeScene(_ theme: AppTheme) -> some View {
        ZStack(alignment: .top) {
            RadialGradient(
                colors: [theme == .dawn ? Color(cx: 0xfff3df).opacity(0.62) : Color.surfaceCardTop.opacity(0.55), .clear],
                center: UnitPoint(x: 0.56, y: 0.5), startRadius: 0, endRadius: 145)
            GeometryReader { proxy in
                let width = proxy.size.width
                Group {
                    if theme == .dawn {
                        morningLight
                    } else {
                        Image("Scene-" + theme.rawValue).resizable().scaledToFill()
                    }
                }
                .frame(width: width, height: 190).clipped().opacity(theme == .dawn ? 1 : 0.85)
                .mask(LinearGradient(
                    stops: [.init(color: .clear, location: 0.09), .init(color: .black, location: 0.43),
                            .init(color: .black, location: 0.65), .init(color: .clear, location: 0.98)],
                    startPoint: .leading, endPoint: .trailing))
                .mask(LinearGradient(
                    stops: [.init(color: .clear, location: 0.03), .init(color: .black, location: 0.30),
                            .init(color: .black, location: 0.56), .init(color: .clear, location: 0.75)],
                    startPoint: .top, endPoint: .bottom))
                .frame(maxWidth: .infinity).padding(.top, 12)
            }
        }.frame(height: 202)
    }

    private var morningLight: some View {
        let home = !detail
        return ZStack {
            RadialGradient(
                colors: [Color(cx: 0xc9dcef).opacity(home ? 0.20 : 0.39), .clear],
                center: UnitPoint(x: 0.2, y: 0.48), startRadius: 0, endRadius: 210)
            RadialGradient(
                colors: [Color(cx: home ? 0xfff3df : 0xfbf6ec).opacity(0.58), .clear],
                center: UnitPoint(x: home ? 0.66 : 0.69, y: 0.38), startRadius: 0, endRadius: home ? 105 : 140)
            if home {
                Canvas { context, size in
                    context.addFilter(.blur(radius: 2.2))
                    context.fill(
                        Path(ellipseIn: CGRect(x: size.width * 0.66 - 9, y: 71, width: 18, height: 18)),
                        with: .color(Color(cx: 0xfff9eb).opacity(0.69)))
                    // Keep the ridge line near the title on every screen height.
                    let mist = Gradient(colors: [Color(cx: 0x8caacc).opacity(0.23), .clear])
                    let sx = size.width / 430
                    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * sx, y: y) }
                    for layer in 0..<3 {
                        var ridge = Path()
                        ridge.move(to: point(-12, 113))
                        switch layer {
                        case 0:
                            ridge.addCurve(to: point(142, 83), control1: point(50, 109), control2: point(92, 88))
                            ridge.addCurve(to: point(242, 94), control1: point(161, 81), control2: point(191, 107))
                            ridge.addCurve(to: point(316, 91), control1: point(288, 111), control2: point(298, 86))
                            ridge.addCurve(to: point(446, 95), control1: point(372, 113), control2: point(393, 91))
                        case 1:
                            ridge.addCurve(to: point(109, 101), control1: point(28, 100), control2: point(64, 112))
                            ridge.addCurve(to: point(247, 105), control1: point(147, 96), control2: point(168, 117))
                            ridge.addCurve(to: point(446, 85), control1: point(331, 115), control2: point(355, 92))
                        default:
                            ridge.addCurve(to: point(164, 113), control1: point(58, 87), control2: point(100, 120))
                            ridge.addCurve(to: point(324, 111), control1: point(228, 106), control2: point(282, 94))
                            ridge.addCurve(to: point(446, 98), control1: point(366, 128), control2: point(397, 102))
                        }
                        ridge.addLine(to: point(446, 174))
                        ridge.addLine(to: point(-12, 174))
                        ridge.closeSubpath()
                        context.opacity = [1.0, 0.78, 0.58][layer]
                        context.fill(
                            ridge, with: .linearGradient(mist, startPoint: point(0, 84), endPoint: point(0, 160)))
                    }
                }
            }
        }
    }
}

struct HomeFeed<Content: View>: View {
    @Environment(\.cxScrollTail) private var tail
    @ViewBuilder var content: (CGSize) -> Content

    var body: some View {
        GeometryReader { proxy in
            #if compiler(>=6.2)
                if #available(iOS 26.0, *) {
                    feed(proxy.size)
                        .scrollEdgeEffectStyle(.soft, for: .bottom)
                } else {
                    feed(proxy.size)
                }
            #else
                feed(proxy.size)
            #endif
        }
    }

    private func feed(_ size: CGSize) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PageSpacing.groups) {
                content(CGSize(width: size.width, height: max(0, size.height - tail)))
            }
            .pageMargins()
            .padding(.bottom, PageSpacing.homeEnd + tail)
            .background(alignment: .topLeading) {
                if DockLayout.hasSystemGlass {
                    HomeScrollSource().frame(width: 1, height: 1)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
        .scrollIndicators(.hidden)
    }
}

struct HomeGroup<Content: View>: View {
    var topInset: CGFloat = 7
    var corner: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PageSpacing.homeInset).padding(.top, topInset).padding(.bottom, 7)
            .background(Color.surfaceCardTop.opacity(0.66), in: RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

// Only the content gets a backing. The heading is aligned to the outside of the card.
struct HomeLeadGroup<Header: View, Content: View>: View {
    @ViewBuilder var heading: () -> Header
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: PageSpacing.HomeHeading.separation) {
            heading()
            HomeGroup(topInset: PageSpacing.HomeHeading.contentInset, corner: PageSpacing.HomeHeading.corner) {
                content()
            }
        }
    }
}

struct MainHeading: View {
    @Environment(AppStore.self) var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showPoll = false
    let title: String
    let viewport: CGSize
    var hint: String?

    private var subtitle: String {
        if let hint { return hint }
        let day = DayBoundary.date(app.day.start)
        let calendar = DayBoundary.calendar
        let date = app.prefs.shortDate
            ? String(format: "%02d / %02d", calendar.component(.month, from: day), calendar.component(.day, from: day))
            : DayBoundary.display(app.day.start)
        return date + "  " + app.day.weekday
    }

    private var caption: some View {
        Text(subtitle).cx(13, .medium).monospacedDigit().foregroundStyle(Color.muted)
            .fixedSize(horizontal: false, vertical: true).cxID("home.subtitle")
    }

    @ViewBuilder private var metadata: some View {
        if let status = app.homeSyncStatus(showPoll: showPoll) {
            let button = HomeSyncButton(status: status)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    caption
                    button
                }.fixedSize(horizontal: true, vertical: true)
                VStack(alignment: .leading, spacing: 6) {
                    caption
                    button
                }
            }
        } else {
            caption
        }
    }

    var body: some View {
        let layout = PageSpacing.HomeHeading(viewport: viewport, largeText: typeSize.isAccessibilitySize)
        HStack(alignment: .center, spacing: PageSpacing.HomeHeading.gap) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).cx(layout.titleSize, .bold).tracking(-0.7).foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader).cxID("home.title")
                metadata
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                app.go(.settings)
            } label: {
                Image("LayoLinkMark").renderingMode(.original).resizable().scaledToFit()
                    .frame(width: layout.markWidth, height: layout.markHeight)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("设置")
            .accessibilityHint("打开应用设置")
            .cxID("settings")
        }
        .frame(minHeight: layout.minimumHeight)
        .padding(.top, layout.topInset)
        .task(id: app.linkBusy) {
            showPoll = false
            guard app.linkBusy else { return }
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled && app.linkBusy { showPoll = true }
        }
    }
}
struct Back: View {
    @Environment(AppStore.self) var app
    @Environment(\.cxActivePage) private var active
    var body: some View {
        IconTap("left", "返回", size: 23) { app.back() }
            .cxID(active ? "back" : "back.inactive").accessibilityHidden(!active)
    }
}
struct Heading<Actions: View>: View {
    let title: String
    var icon: String?
    let actions: Actions
    init(_ title: String, icon: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.icon = icon
        self.actions = actions()
    }
    var body: some View {
        HStack(spacing: 4) {
            Back()
            if let icon { Mark(icon, 22, icon == "star13" ? .solar : .sky) }
            Text(title).cx(21, .bold).tracking(-0.4).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(
                0.68
            ).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 2)
            actions
        }.padding(.leading, 6).padding(.trailing, 14).frame(minHeight: 44)
    }
}
extension Heading where Actions == EmptyView {
    init(_ title: String, icon: String? = nil) { self.init(title, icon: icon) { EmptyView() } }
}

struct SwitchBar: View {
    let titles: [String]
    @Binding var index: Int
    var compact = false
    var key = "segment"
    var body: some View {
        HStack(spacing: 0) {
            ForEach(titles.indices, id: \.self) { i in
                Button {
                    withAnimation(.snappy(duration: 0.18)) { index = i }
                } label: {
                    Text(titles[i]).cx(compact ? 13 : 14, index == i ? .semibold : .medium)
                        .lineLimit(1).minimumScaleFactor(0.72)
                        .padding(.horizontal, compact ? 8 : 6)
                        .foregroundStyle(index == i ? Color.action : Color.muted)
                        .frame(maxWidth: .infinity, minHeight: compact ? 28 : 44)
                        .background {
                            if index == i {
                                Capsule().fill(Color.surfaceTint).shadow(
                                    color: Color.shadowCool.opacity(0.10), radius: 5, y: 2)
                            }
                        }
                        .contentShape(Rectangle())
                }.cxID(key + "." + String(i)).accessibilityAddTraits(index == i ? .isSelected : [])
            }
        }.padding(3).background(Color.surfaceControl.opacity(0.92), in: Capsule())
            .frame(minHeight: compact ? 44 : 50)
    }
}

struct StatusTag: View {
    let text: String
    var tint: Color = .action
    var background: Color = .surfaceTint
    var icon: String?
    var body: some View {
        HStack(spacing: 4) {
            if let icon { Mark(icon, 11, tint) }
            Text(text).cx(11, .semibold).foregroundStyle(tint).lineLimit(1)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(background, in: Capsule())
    }
}
struct ProgressLine: View {
    var completed: Int
    var total: Int
    var body: some View {
        GeometryReader { g in
            Capsule().fill(Color.action.opacity(0.18))
            Capsule().fill(
                LinearGradient(
                    colors: [Color.progressLead, Color.action], startPoint: .leading, endPoint: .trailing)
            )
            .frame(width: g.size.width * CGFloat(completed) / CGFloat(max(total, 1)))
        }.frame(height: 4).accessibilityHidden(true)
    }
}
// Keep any notes, search fields or filters at their natural height. The message
// is centered in the remaining page, and the whole stack scrolls on small screens.
private struct EmptyListLayout: Layout {
    let available: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let row = ProposedViewSize(width: width, height: nil)
        let sizes = subviews.map { $0.sizeThatFits(row) }
        let top = sizes.dropLast().contains { $0.height > 0 } ? PageSpacing.detailCard : 0
        return CGSize(width: width ?? sizes.map(\.width).max() ?? 0,
                      height: max(available, sizes.reduce(top) { $0 + $1.height }))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let row = ProposedViewSize(width: bounds.width, height: nil)
        var y = bounds.minY
        for index in subviews.indices {
            let h = subviews[index].sizeThatFits(row).height
            if index == subviews.count - 1 {
                y += PageSpacing.emptyInset(available: bounds.height, controls: y - bounds.minY, message: h)
            } else if y == bounds.minY && h > 0 {
                y += PageSpacing.detailCard
            }
            subviews[index].place(at: CGPoint(x: bounds.midX, y: y), anchor: .top, proposal: row)
            y += h
        }
    }
}

struct ResultScroll<Content: View>: View {
    @Environment(\.cxScrollTail) private var minimum
    let empty: NoRows?
    let tail: CGFloat
    var feather = true
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            let margin = max(minimum, tail)
            let layout = empty == nil ? AnyLayout(VStackLayout(spacing: 0))
                : AnyLayout(EmptyListLayout(available: max(0, proxy.size.height - margin)))
            ScrollView {
                layout {
                    // Once per scroll surface, below any fixed header or tab bar.
                    // EmptyListLayout inserts the same gap only if controls remain.
                    content().pageMargins().padding(.top, empty == nil ? PageSpacing.detailCard : 0)
                    if let empty {
                        empty.pageMessage.padding(.horizontal, 28)
                    }
                }.padding(.bottom, margin)
            }.scrollIndicators(.hidden).scrollTopFeather(feather)
        }
    }
}

struct NoRows: View {
    var title: String
    var caption: String?
    var icon: String?
    var actionTitle: String?
    var action: (() -> Void)?
    var body: some View { message(page: false) }
    var pageMessage: some View {
        message(page: true).accessibilityElement(children: .contain).cxID("page.empty")
    }
    private func message(page: Bool) -> some View {
        VStack(spacing: page ? 12 : 9) {
            if let icon {
                Mark(icon, page ? 34 : 20, page ? .action : .muted)
                    .frame(width: page ? 76 : 42, height: page ? 76 : 42)
                    .background(Color.surfaceTint.opacity(page ? 0.58 : 0.85), in: Circle())
                    .overlay {
                        if page { Circle().stroke(Color.borderHighlight, lineWidth: 1) }
                    }
                    .padding(.bottom, page ? 5 : 0)
            }
            Text(title).cx(page ? 17 : 15, .semibold).foregroundStyle(Color.deep).multilineTextAlignment(.center)
            if let caption {
                Text(caption).cx(13).lineSpacing(3).foregroundStyle(Color.muted).multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle).cx(13, .semibold).foregroundStyle(Color.action)
                        .padding(.horizontal, 14).frame(minHeight: 34)
                        .background(Color.surfaceTint, in: Capsule())
                }.padding(.top, 3)
            }
        }.frame(maxWidth: .infinity).padding(.vertical, 32).fixedSize(horizontal: false, vertical: true)
    }
}

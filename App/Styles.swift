import SwiftUI
import UIKit

extension EnvironmentValues {
    var cxReduceTransparency: Bool {
        #if DEBUG && targetEnvironment(simulator)
        if Self.opaqueFixture { return true }
        #endif
        return accessibilityReduceTransparency
    }
    #if DEBUG && targetEnvironment(simulator)
    private static let opaqueFixture: Bool = {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-ChaoXiScreens"), args.contains("-OpaqueFixture"),
              let k = args.firstIndex(of: "-TestStorage"), args.indices.contains(k+1) else { return false }
        return UUID(uuidString: args[k+1]) != nil
    }()
    #endif
}

enum LayoMotion {
    static let microTap = Animation.spring(duration: 0.22, bounce: 0.15)
    static let tabLens = Animation.spring(duration: 0.34, bounce: 0.18)
    static let glassMorph = Animation.spring(duration: 0.38, bounce: 0.20)
    static let containerLayout = Animation.spring(duration: 0.40, bounce: 0.08)
    static let zoomNavigation = Animation.spring(duration: 0.44, bounce: 0.10)
    static let gestureSettle = Animation.interactiveSpring(response: 0.28, dampingFraction: 0.86, blendDuration: 0.12)
    static let reducedFade = Animation.easeOut(duration: 0.16)
}

private struct FinancialDigits: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func body(content: Content) -> some View {
        content.monospacedDigit().contentTransition(reduced ? .opacity : .numericText())
    }
}

extension View {
    func financialDigits() -> some View { modifier(FinancialDigits()) }
}

extension Color {
    init(cx value: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((value >> 16) & 255) / 255,
            green: Double((value >> 8) & 255) / 255,
            blue: Double(value & 255) / 255,
            opacity: alpha
        )
    }

    init(tag value: String?) {
        if let swatch = LayoTagSwatch.match(value) {
            self = Color.adaptive(swatch.lightDot, dark: swatch.darkDot)
            return
        }
        let string = (value ?? "").replacingOccurrences(of: "#", with: "")
        self.init(cx: string.count == 6 ? UInt32(string, radix: 16) ?? 0x4E617C : 0x4E617C)
    }

    // Resolve during each view's body evaluation so Observation can invalidate that view in place.
    static var palette: AppTheme.Palette { Appearance.shared.theme.palette }
    static var darkPalette: AppTheme.Palette { Appearance.shared.theme.darkPalette }

    static func adaptive(_ light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        let lightColor = UIColor(
            red: CGFloat((light >> 16) & 255) / 255,
            green: CGFloat((light >> 8) & 255) / 255,
            blue: CGFloat(light & 255) / 255,
            alpha: lightAlpha
        )
        let darkColor = UIColor(
            red: CGFloat((dark >> 16) & 255) / 255,
            green: CGFloat((dark >> 8) & 255) / 255,
            blue: CGFloat(dark & 255) / 255,
            alpha: darkAlpha
        )
        return Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? darkColor : lightColor })
    }

    // Inks
    static var ink: Color { adaptive(palette.inkPrimary, dark: darkPalette.inkPrimary) }
    static var deep: Color { ink }
    static var bodyText: Color { ink }
    static var inkSecondary: Color { adaptive(palette.inkSecondary, dark: darkPalette.inkSecondary) }
    static var muted: Color { adaptive(palette.inkMuted, dark: darkPalette.inkMuted) }
    static var placeholderInk: Color { adaptive(palette.inkPlaceholder, dark: darkPalette.inkPlaceholder) }
    static var disabledInk: Color { adaptive(palette.disabledRowTitleFg, dark: darkPalette.disabledRowTitleFg) }
    static var disabledHint: Color { adaptive(palette.disabledRowSubtitleFg, dark: darkPalette.disabledRowSubtitleFg) }
    static var disabledIcon: Color { adaptive(palette.disabledRowIconFg, dark: darkPalette.disabledRowIconFg) }
    static var fog: Color { muted }
    static var faint: Color { muted }
    static var sectionHeader: Color { muted }

    // Brand & interactive accent (strictly for tappable controls, links, and active states)
    static var sky: Color { adaptive(palette.accentSignal, dark: darkPalette.accentSignal) }
    static var action: Color { sky }
    static var auxiliary: Color { adaptive(palette.inkSecondary, dark: darkPalette.inkSecondary) }
    static var progressLead: Color { adaptive(palette.accentSignal, dark: darkPalette.accentSignal) }

    // 4-state buttons (C01 WCAG AA verified across all presets & modes)
    static var btnStrongBg: Color { adaptive(palette.btnStrongPrimaryBg, dark: darkPalette.btnStrongPrimaryBg) }
    static var btnStrongFg: Color { adaptive(palette.btnStrongPrimaryFg, dark: darkPalette.btnStrongPrimaryFg) }
    static var pressedAction: Color { adaptive(palette.btnStrongPressedBg, dark: darkPalette.btnStrongPressedBg) }
    static var btnStrongLoadingBg: Color { adaptive(palette.btnStrongLoadingBg, dark: darkPalette.btnStrongLoadingBg) }
    static var btnStrongLoadingFg: Color { adaptive(palette.btnStrongLoadingFg, dark: darkPalette.btnStrongLoadingFg) }
    static var btnStrongDisabledBg: Color { adaptive(palette.btnStrongDisabledBg, dark: darkPalette.btnStrongDisabledBg) }
    static var btnStrongDisabledFg: Color { adaptive(palette.btnStrongDisabledFg, dark: darkPalette.btnStrongDisabledFg) }
    static var btnSoftPrimaryBg: Color { adaptive(palette.btnPrimaryBg, dark: darkPalette.btnPrimaryBg) }
    static var btnSoftPrimaryFg: Color { adaptive(palette.btnPrimaryFg, dark: darkPalette.btnPrimaryFg) }
    static var btnSecondaryBg: Color { adaptive(palette.btnSecondaryBg, dark: darkPalette.btnSecondaryBg) }
    static var btnSecondaryFg: Color { adaptive(palette.btnSecondaryFg, dark: darkPalette.btnSecondaryFg) }

    // Canvas & Surfaces
    static var canvasEdge: Color { adaptive(palette.bgCanvas, dark: darkPalette.bgCanvas) }
    static var canvasCenter: Color { adaptive(palette.bgCanvasTail, dark: darkPalette.bgCanvasTail) }
    static var canvasGlow: Color { adaptive(palette.bgCanvasGlow, dark: darkPalette.bgCanvasGlow) }
    static var surfaceCardTop: Color { adaptive(palette.bgCardEffective, dark: darkPalette.bgCardEffective) }
    static var translucentReadingSurface: Color {
        adaptive(
            palette.bgCardTint, dark: darkPalette.bgCardTint,
            lightAlpha: CGFloat(palette.bgCardAlpha), darkAlpha: CGFloat(darkPalette.bgCardAlpha)
        )
    }
    static var surfaceCardSolid: Color { adaptive(palette.reduceTransparencyCardBg, dark: darkPalette.reduceTransparencyCardBg) }
    static var surfaceCardBottom: Color { surfaceCardTop }
    static var surfaceGroup: Color { surfaceCardTop }
    static var surfaceInset: Color { surfaceSoft }
    static var surfaceSoft: Color { adaptive(palette.subtleEffective, dark: darkPalette.subtleEffective) }
    static var surfaceControl: Color { adaptive(palette.btnStrongDisabledBg, dark: darkPalette.btnStrongDisabledBg) }
    static var selectedSurface: Color { adaptive(palette.reduceTransparencyCardBg, dark: darkPalette.btnSecondaryBg) }
    static var dockActiveHalo: Color {
        adaptive(palette.dockActiveHalo, dark: darkPalette.dockActiveHalo,
                 lightAlpha: CGFloat(palette.dockActiveHaloAlpha), darkAlpha: CGFloat(darkPalette.dockActiveHaloAlpha))
    }
    static var dockActiveHaloRim: Color {
        adaptive(palette.dockActiveHaloRim, dark: darkPalette.dockActiveHaloRim,
                 lightAlpha: CGFloat(palette.dockActiveHaloRimAlpha), darkAlpha: CGFloat(darkPalette.dockActiveHaloRimAlpha))
    }
    static var opaqueDockHalo: Color {
        adaptive(palette.dockActiveHaloReduceTransparencyBg, dark: darkPalette.dockActiveHaloReduceTransparencyBg)
    }
    static var opaqueDockHaloBorder: Color {
        adaptive(palette.dockActiveHaloReduceTransparencyBorder, dark: darkPalette.dockActiveHaloReduceTransparencyBorder)
    }
    static var surfaceTint: Color { adaptive(palette.accentSoftBg, dark: darkPalette.accentSoftBg) }
    static var surfaceMask: Color { adaptive(0x0F1115, dark: 0x000000, lightAlpha: 0.22, darkAlpha: 0.54) }

    // Lines & input borders
    static var hair: Color {
        adaptive(
            palette.hairlineDivider, dark: darkPalette.hairlineDivider,
            lightAlpha: CGFloat(palette.hairlineAlpha), darkAlpha: CGFloat(darkPalette.hairlineAlpha)
        )
    }
    static var haze: Color { surfaceSoft }
    static var borderInput: Color { adaptive(palette.borderInput, dark: darkPalette.borderInput) }
    static var borderHighlight: Color {
        adaptive(palette.dockRim, dark: darkPalette.dockRim,
                 lightAlpha: CGFloat(palette.dockRimAlpha), darkAlpha: CGFloat(darkPalette.dockRimAlpha))
    }
    static var cardHairlineStroke: Color {
        adaptive(palette.cardHairlineStroke, dark: darkPalette.cardHairlineStroke,
                 lightAlpha: CGFloat(palette.cardHairlineAlpha), darkAlpha: CGFloat(darkPalette.cardHairlineAlpha))
    }
    static var cardEditingFocusStroke: Color {
        adaptive(palette.cardEditingFocusStroke, dark: darkPalette.cardEditingFocusStroke,
                 lightAlpha: CGFloat(palette.cardEditingFocusAlpha), darkAlpha: CGFloat(darkPalette.cardEditingFocusAlpha))
    }
    static var cardShadow: Color {
        adaptive(palette.cardShadow, dark: darkPalette.cardShadow,
                 lightAlpha: CGFloat(palette.cardShadowAlpha), darkAlpha: CGFloat(darkPalette.cardShadowAlpha))
    }
    static var borderAccent: Color { sky.opacity(0.28) }
    static var glassBarFill: Color { adaptive(palette.bgCanvas, dark: darkPalette.bgCanvas, lightAlpha: 0.88, darkAlpha: 0.90) }
    static var glassPillFill: Color { adaptive(palette.bgCardEffective, dark: darkPalette.bgSubtle, lightAlpha: 0.78, darkAlpha: 0.84) }
    static var shadowCool: Color { adaptive(0x0F172A, dark: 0x000000) }
    static var ringTrack: Color {
        adaptive(palette.ringTrack, dark: darkPalette.ringTrack,
                 lightAlpha: CGFloat(palette.ringTrackAlpha), darkAlpha: CGFloat(darkPalette.ringTrackAlpha))
    }

    // Hero card semantic tokens (handles Soft Monolith Light Obsidian #171920 hero automatically)
    static var heroSurface: Color {
        adaptive(
            palette.bgHeroTint, dark: darkPalette.bgHeroTint,
            lightAlpha: CGFloat(palette.bgHeroAlpha), darkAlpha: CGFloat(darkPalette.bgHeroAlpha)
        )
    }
    static var heroInkPrimary: Color { adaptive(palette.heroInkPrimary, dark: darkPalette.heroInkPrimary) }
    static var heroInkSecondary: Color { adaptive(palette.heroInkSecondary, dark: darkPalette.heroInkSecondary) }
    static var heroMarketUpBg: Color { adaptive(palette.heroMarketUpBg, dark: darkPalette.heroMarketUpBg) }
    static var heroMarketUpFg: Color { adaptive(palette.heroMarketUpFg, dark: darkPalette.heroMarketUpFg) }
    static var heroMarketDownBg: Color { adaptive(palette.heroMarketDownBg, dark: darkPalette.heroMarketDownBg) }
    static var heroMarketDownFg: Color { adaptive(palette.heroMarketDownFg, dark: darkPalette.heroMarketDownFg) }
    static var heroChartUp: Color { adaptive(palette.heroChartUp, dark: darkPalette.heroChartUp) }
    static var heroChartDown: Color { adaptive(palette.heroChartDown, dark: darkPalette.heroChartDown) }

    // System status semantics (green success strictly decoupled from market red/blue per C02)
    static var success: Color { adaptive(palette.statusUpFg, dark: darkPalette.statusUpFg) }
    static var surfaceSuccess: Color { adaptive(palette.statusUpBg, dark: darkPalette.statusUpBg) }
    static var warn: Color { adaptive(palette.statusWarnFg, dark: darkPalette.statusWarnFg) }
    static var surfaceWarn: Color { adaptive(palette.statusWarnBg, dark: darkPalette.statusWarnBg) }
    static var danger: Color { adaptive(palette.statusAlertFg, dark: darkPalette.statusAlertFg) }
    static var surfaceDanger: Color { adaptive(palette.statusAlertBg, dark: darkPalette.statusAlertBg) }

    // Market & chart semantics (red up / blue down per C02 & C03)
    static var rise: Color { adaptive(palette.marketUpFg, dark: darkPalette.marketUpFg) }
    static var fall: Color { adaptive(palette.marketDownFg, dark: darkPalette.marketDownFg) }
    static var surfaceRise: Color { adaptive(palette.marketUpBg, dark: darkPalette.marketUpBg) }
    static var surfaceFall: Color { adaptive(palette.marketDownBg, dark: darkPalette.marketDownBg) }
    static var chartUp: Color { adaptive(palette.chartTrendUp, dark: darkPalette.chartTrendUp) }
    static var chartDown: Color { adaptive(palette.chartTrendDown, dark: darkPalette.chartTrendDown) }
    static func chartTrend(_ value: Double?) -> Color {
        guard let value, value.isFinite, value != 0 else { return .chartFlat }
        return value > 0 ? .chartUp : .chartDown
    }
    static var chartFlat: Color { adaptive(palette.chartTrendFlat, dark: darkPalette.chartTrendFlat) }
    static var chartPercentileLine: Color { adaptive(palette.chartPercentileLine, dark: darkPalette.chartPercentileLine) }
    static var chartPercentileLabel: Color { adaptive(palette.chartPercentileLabel, dark: darkPalette.chartPercentileLabel) }
    static var chartEtfLow: Color { adaptive(palette.chartEtfLow, dark: darkPalette.chartEtfLow) }
    static var chartEtfHigh: Color { adaptive(palette.chartEtfHigh, dark: darkPalette.chartEtfHigh) }

    // Task smart list accent icons
    static var solar: Color { adaptive(0xB07212, dark: 0xF0B856) }
    static var planTint: Color { adaptive(0xC22737, dark: 0xFF8E9A) }
    static var anytimeTint: Color { adaptive(0x187A56, dark: 0x58D6A4) }
    static var somedayTint: Color { adaptive(0x4E617C, dark: 0x9BB0CC) }

    // Dock & Starlight AI orb foreground
    static var dockIcon: Color { adaptive(palette.dockIcon, dark: darkPalette.dockIcon) }
    static var dockIconActive: Color { adaptive(palette.dockIconActive, dark: darkPalette.dockIconActive) }
    static func starlightAiOrbFg(reduceTransparency: Bool) -> Color {
        if reduceTransparency {
            return adaptive(palette.starlightAiOrbReduceTransparencyFg, dark: darkPalette.starlightAiOrbReduceTransparencyFg)
        }
        return adaptive(palette.starlightAiOrbFg, dark: darkPalette.starlightAiOrbFg)
    }

    static func market(_ value: Double?) -> Color {
        guard let value else { return .muted }
        if value > 0.000001 { return .rise }
        if value < -0.000001 { return .fall }
        return .chartFlat
    }
    static func marketBackground(_ value: Double?) -> Color {
        guard let value else { return .surfaceSoft }
        if value > 0.000001 { return .surfaceRise }
        if value < -0.000001 { return .surfaceFall }
        return .surfaceSoft
    }
    static func heroMarket(_ value: Double?) -> Color {
        guard let value else { return .heroInkSecondary }
        if value > 0.000001 { return .heroMarketUpFg }
        if value < -0.000001 { return .heroMarketDownFg }
        return .heroInkSecondary
    }
    static func heroMarketBackground(_ value: Double?) -> Color {
        guard let value else { return .surfaceSoft.opacity(0.22) }
        if value > 0.000001 { return .heroMarketUpBg }
        if value < -0.000001 { return .heroMarketDownBg }
        return .surfaceSoft.opacity(0.22)
    }
}

struct CapsuleActionStyle: ButtonStyle {
    let primary: Bool
    let danger: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced

    init(primary: Bool = true, danger: Bool = false) {
        self.primary = primary
        self.danger = danger
    }

    func makeBody(configuration: Configuration) -> some View {
        let foreground: Color = !enabled ? .btnStrongDisabledFg
            : danger ? .danger
            : primary ? .btnStrongFg : .btnSoftPrimaryFg
        let fill: Color = !enabled ? .btnStrongDisabledBg
            : danger ? .surfaceDanger
            : primary ? (configuration.isPressed ? .pressedAction : .btnStrongBg) : .btnSoftPrimaryBg
        return configuration.label
            .foregroundStyle(foreground)
            .background(fill, in: Capsule())
            .overlay {
                if configuration.isPressed && (danger || !primary) {
                    Capsule().stroke(foreground, lineWidth: 1).allowsHitTesting(false)
                }
            }
            .scaleEffect(configuration.isPressed && !reduced ? 0.985 : 1)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

struct FieldOutline<Outline: Shape>: View {
    @Environment(\.isFocused) private var focused
    let shape: Outline
    init(shape: Outline) { self.shape = shape }
    var body: some View {
        shape.stroke(focused ? Color.action : Color.borderInput, lineWidth: focused ? 1.5 : 0.85)
            .allowsHitTesting(false)
    }
}

enum CXRadius {
    static func inner(_ outer: CGFloat, padding: CGFloat) -> CGFloat { max(0, outer - padding) }
    static let badge: CGFloat = 10
    static let button: CGFloat = 12
    static let field: CGFloat = 14
    static let kpi: CGFloat = 18
    static let insight: CGFloat = 22
    static let alert: CGFloat = 22
    static let group: CGFloat = 20
    static let card: CGFloat = 20
    static let hero: CGFloat = 24
    static let sheet: CGFloat = 26
}

enum CXIcon {
    static let chevron: CGFloat = 12
    static let meta: CGFloat = 14
    static let row: CGFloat = 17
    static let nav: CGFloat = 20
}

private struct ReadingSize: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var dynamicScale: CGFloat = 1
    @Environment(\.cxLargerText) var large
    @Environment(\.cxSmallerText) var small
    let points: CGFloat
    let weight: Font.Weight
    let cappedChrome: Bool

    func body(content: Content) -> some View {
        let scale = dynamicScale * (large ? 1.10 : small ? 0.93 : 1)
        let multiplier = cappedChrome ? min(scale, 1.35) : scale
        content.font(.system(size: max(11, points * multiplier), weight: weight))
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

private struct AirSurfaceModifier: ViewModifier {
    @Environment(\.cxReduceTransparency) private var reduceTransparency
    let radius: CGFloat
    let shadow: Bool
    var solid = false
    var hero = false
    var editing = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let fill: Color = (reduceTransparency || solid) ? .surfaceCardSolid
            : (hero ? .heroSurface : .translucentReadingSurface)
        let border: Color = reduceTransparency ? .borderInput : (editing ? .cardEditingFocusStroke : .cardHairlineStroke)
        // Clip only the contents. The one background silhouette casts the shadow outside the clip.
        return content.clipShape(shape)
            .background {
                shape.fill(fill)
                    .shadow(color: shadow && !reduceTransparency ? Color.cardShadow : .clear, radius: 16, y: 4)
                    .allowsHitTesting(false)
            }
            .overlay {
                shape.strokeBorder(border, lineWidth: (reduceTransparency || editing) ? 1 : 0.5)
                    .allowsHitTesting(false)
            }
    }
}

// The bar and status area share a single backing. The scroll edge softens only its lower boundary.
struct TopBarSurface: View {
    @Environment(\.cxReduceTransparency) private var opaque
    var body: some View {
        Color.canvasEdge.ignoresSafeArea(edges: .top)
            .overlay(alignment: .bottom) {
                if opaque { Rectangle().fill(Color.borderInput).frame(height: 0.75) }
            }
            .allowsHitTesting(false)
    }
}

// SwiftUI's soft scroll edge diffuses content but an opaque native bar
// still ends in a hard color step over the canvas glow. Continue only its
// lower edge. Disable the fade for the solid high-contrast presentation.
private struct TopBarFade: View {
    @Environment(\.cxReduceTransparency) private var opaque
    var compact = false
    var body: some View {
        if !opaque {
            // The native compact bar extends through its 10pt scroll edge.
            let overlap: CGFloat = compact ? PageSpacing.fade : 0
            let height: CGFloat = overlap + (compact ? 18 : 14)
            LinearGradient(stops: [
                .init(color: .canvasEdge, location: 0),
                .init(color: .canvasEdge, location: overlap / height),
                .init(color: .canvasEdge.opacity(0), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: height).offset(y: height)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

extension View {
    func fixedTopBar() -> some View {
        background { TopBarSurface() }
            .overlay(alignment: .bottom) { TopBarFade() }
            .zIndex(1)
    }
}

private struct ChromeGlass<S: Shape>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.cxReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var still
    let shape: S
    var prominent = false
    var clear = false

    @ViewBuilder func body(content: Content) -> some View {
        if opaque {
            content.background(prominent ? Color.btnStrongBg : Color.surfaceCardSolid, in: shape)
                .overlay { shape.stroke(Color.borderInput, lineWidth: 1).allowsHitTesting(false) }
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                let glass = clear ? Glass.clear : Glass.regular
                let tint: Color? = prominent ? .btnStrongBg : nil
                content.glassEffect(glass.tint(tint).interactive(!still), in: shape)
            } else {
                fallback(content)
            }
            #else
            fallback(content)
            #endif
        }
    }

    private func fallback(_ content: Content) -> some View {
        content.background {
            shape.fill(.thinMaterial)
                .overlay { shape.fill(prominent ? Color.btnStrongBg : Color.clear) }
                .overlay { shape.stroke(Color.borderHighlight, lineWidth: 0.85) }
                .shadow(color: scheme == .light ? Color.shadowCool.opacity(0.08) : .clear, radius: 10, y: 4)
                .allowsHitTesting(false)
        }
    }
}

private enum ChromeNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var cxChromeNamespace: Namespace.ID? {
        get { self[ChromeNamespaceKey.self] }
        set { self[ChromeNamespaceKey.self] = newValue }
    }
}

// The root owns the transition group, including controls that outlive ActionDock.
// Text and cards are not glass surfaces. Only controls opt in to the material.
struct FloatingChrome: ViewModifier {
    @Namespace private var namespace
    func body(content: Content) -> some View {
        DockGlassGroup { content.environment(\.cxChromeNamespace, namespace) }
    }
}

private struct ChromeIdentity: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.cxReduceTransparency) private var opaque
    @Environment(\.cxChromeNamespace) private var namespace
    let id: String
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !opaque, !still, let namespace {
            content.glassEffectID(id, in: namespace)
        } else { content }
        #else
        content
        #endif
    }
}

extension View {
    func chromeIdentity(_ id: String) -> some View {
        modifier(ChromeIdentity(id: id))
    }
    func toolbarGlass<S: Shape>(in shape: S, clear: Bool = false) -> some View {
        modifier(ChromeGlass(shape: shape, clear: clear))
    }
    func floatingButton(prominent: Bool) -> some View {
        modifier(NativeFloatingAction(prominent: prominent))
    }
}

private struct NativeFloatingAction: ViewModifier {
    @Environment(\.cxReduceTransparency) private var opaque
    let prominent: Bool
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *), !opaque {
            if prominent { content.buttonStyle(.glassProminent).tint(Color.btnStrongBg) }
            else { content.buttonStyle(.glass) }
        } else { content.buttonStyle(CapsuleActionStyle(primary: prominent)) }
        #else
        content.buttonStyle(CapsuleActionStyle(primary: prominent))
        #endif
    }
}

// Keep the original field label for VoiceOver and keyboard focus. Supplying the
// prompt separately ensures regular weight and contrast-tested ink on tinted surfaces.
extension TextField where Label == Text {
    init(inputHint title: String, text: Binding<String>, axis: Axis = .horizontal) {
        self.init(
            title,
            text: text,
            prompt: Text(verbatim: title).fontWeight(.regular).foregroundStyle(Color.placeholderInk),
            axis: axis
        )
    }
}

extension SecureField where Label == Text {
    init(inputHint title: String, text: Binding<String>) {
        self.init(
            title,
            text: text,
            prompt: Text(verbatim: title).fontWeight(.regular).foregroundStyle(Color.placeholderInk)
        )
    }
}

extension View {
    func pageMargins() -> some View { modifier(PageMargins()) }
    func scrollTail(_ regular: CGFloat) -> some View { modifier(ScrollTail(regular: regular)) }
    func cx(_ size: CGFloat, _ weight: Font.Weight = .regular, capped: Bool = false) -> some View {
        modifier(ReadingSize(points: size, weight: weight, cappedChrome: capped))
    }
    func plate(_ radius: CGFloat = CXRadius.card, shadow: Bool = true, editing: Bool = false) -> some View {
        modifier(AirSurfaceModifier(radius: radius, shadow: shadow, editing: editing))
    }
    // A floating form may cover text and graphs. Its reading surface must
    // fully occlude them, independently of the glass controls above it.
    func panelSurface() -> some View {
        modifier(AirSurfaceModifier(radius: CXRadius.sheet, shadow: false, solid: true))
    }
    func fieldStyle() -> some View {
        let shape = RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
        return self.cx(15).padding(.horizontal, 12).frame(minHeight: 44)
            .foregroundStyle(Color.ink)
            .background(Color.surfaceCardSolid, in: shape)
            .overlay { FieldOutline(shape: shape) }
    }
    func compactFieldStyle() -> some View {
        let shape = RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous)
        return self.cx(14).padding(.horizontal, 10).frame(minHeight: 44)
            .foregroundStyle(Color.ink)
            .background(Color.surfaceCardSolid, in: shape)
            .overlay { FieldOutline(shape: shape) }
    }
    func dockGlass<S: Shape>(in shape: S, prominent: Bool = false) -> some View {
        modifier(ChromeGlass(shape: shape, prominent: prominent))
    }
    func glassBar() -> some View {
        toolbarGlass(in: Capsule())
    }
    func softGlass() -> some View {
        toolbarGlass(in: Capsule())
    }
    func hitArea(_ width: CGFloat = 44, _ height: CGFloat = 44) -> some View {
        frame(minWidth: max(44, width), minHeight: max(44, height)).contentShape(Rectangle())
    }
    func flexStart() -> some View { frame(maxWidth: .infinity, alignment: .leading) }
    func thinLine(_ top: Bool = false) -> some View {
        overlay(alignment: top ? .top : .bottom) { Rectangle().fill(Color.hair).frame(height: 0.5) }
    }
    @ViewBuilder func softScrollEdge(bottomSoft: Bool = true) -> some View {
        #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                if bottomSoft {
                    self.scrollEdgeEffectStyle(.soft, for: .top)
                        .scrollEdgeEffectStyle(.soft, for: .bottom)
                } else {
                    self.scrollEdgeEffectStyle(.soft, for: .top)
                }
            } else {
                self
            }
        #else
            self
        #endif
    }
    func cxID(_ key: String) -> some View { accessibilityIdentifier(key) }
}

// Official network-L brand mark rendered as crisp black (#000) on light / pure white (#FFF) on dark.
// Never enclosed in a circular stroke ring (IOS-BRD-002).
struct LayoBrandMark: View {
    @Environment(\.colorScheme) private var colorScheme
    var height: CGFloat = 32
    var body: some View {
        let canvas = BrandMarkGeometry.canvas(for: height)
        Image("LayoLinkMark")
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
            .frame(width: canvas.width, height: canvas.height)
            .padding(max(2, height / 8))
    }
}

struct Mark: View {
    let name: String
    let size: CGFloat
    let color: Color

    private static let symbols = [
        "arrow.up.right": "arrow.up.right", "arrow.down.right": "arrow.down.right", "minus": "minus",
        "left": "chevron.left", "ChevronRight": "chevron.right", "ChevronDown": "chevron.down",
        "sun": "sun.max", "yes": "checkmark.circle", "chart": "chart.line.uptrend.xyaxis",
        "star13": "star", "box": "tray", "layers13": "square.3.layers.3d", "date": "calendar",
        "History": "clock.arrow.circlepath", "log": "book.closed", "moon": "circle.lefthalf.filled",
        "moon19": "moon", "Search": "magnifyingglass", "repeat19": "arrow.triangle.2.circlepath",
        "Sparkles": "sparkles", "bell19": "bell", "eyeOff22": "eye.slash", "eye22": "eye",
        "flag13": "flag", "cash": "wallet.pass", "lock": "lock", "journal": "book.closed",
        "pen": "square.and.pencil", "Trash2": "trash", "bag": "briefcase", "check": "checkmark",
        "plus": "plus", "CircleCheck": "checkmark.circle", "tool": "wrench.and.screwdriver"
    ]
    init(_ name: String, _ size: CGFloat = 20, _ color: Color = .sky) {
        self.name = name
        self.size = size
        self.color = color
    }
    var body: some View {
        Group {
            if let symbol = Self.symbols[name] {
                Image(systemName: symbol).font(.system(size: size, weight: .light))
            } else {
                Image("cx-" + name).renderingMode(.template).resizable().scaledToFit()
            }
        }
        .foregroundStyle(color).frame(width: size, height: size).accessibilityHidden(true)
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
    var overdue = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let size: CGFloat = checklist ? TaskCardLayout.checkMark : 18
        let shape = RoundedRectangle(cornerRadius: checklist ? 4 : 5.5, style: .continuous)
        ZStack {
            if done {
                shape.fill(muted ? Color.fog : Color.action).frame(width: size, height: size)
                Image(systemName: "checkmark").font(.system(size: checklist ? 10.6 : 12, weight: .semibold))
                    .foregroundStyle(Color.surfaceCardSolid).symbolEffect(.bounce, value: reduced ? false : done)
            } else {
                shape.strokeBorder(overdue ? Color.danger : Color.borderInput, lineWidth: checklist ? 1.2 : 1.45)
                    .frame(width: size, height: size)
            }
        }
        .scaleEffect(done || checklist ? 1 : 0.96)
        .animation(reduced ? nil : LayoMotion.microTap, value: done)
        .frame(width: 22, height: 22)
    }
}

struct Ring: View {
    let ratio: Double
    var size: CGFloat = 30
    var label = false
    var body: some View {
        let complete = ratio >= 1 && !label
        ZStack {
            if complete {
                Circle().fill(Color.action)
                Image(systemName: "checkmark")
                    .font(.system(size: max(10, size * 0.48), weight: .bold))
                    .foregroundStyle(Color.btnStrongFg)
            } else {
                Circle().stroke(Color.ringTrack, lineWidth: max(1.8, size * 0.105))
                Circle().trim(from: 0, to: CGFloat(min(1, max(0, ratio))))
                    .stroke(Color.action, style: StrokeStyle(lineWidth: max(1.8, size * 0.105), lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if label {
                    Text("\(Int((ratio * 100).rounded()))%").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(Color.action).minimumScaleFactor(0.7)
                }
            }
        }
        .frame(width: size * 0.89, height: size * 0.89)
        .frame(width: size, height: size)
        .accessibilityLabel("已完成 \(Int((ratio * 100).rounded()))%")
    }
}

// The canvas is drawn once behind the active page, including its safe areas.
struct Horizon: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cxReduceTransparency) private var reduceTransparency
    var tab: AppTab
    var detail = false

    var body: some View {
        let theme = Appearance.shared.theme
        let p = colorScheme == .dark ? theme.darkPalette : theme.palette
        ZStack(alignment: .topLeading) {
            Color(cx: p.bgCanvas)
            if !reduceTransparency && theme == .airGlass {
                RadialGradient(
                    colors: [Color(cx: p.bgCanvasGlow), Color(cx: p.bgCanvas), Color(cx: p.bgCanvasTail)],
                    center: UnitPoint(x: colorScheme == .dark ? 0.18 : 0.14, y: 0.04),
                    startRadius: 12,
                    endRadius: 560
                )
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// Single Hero Card surface (24pt radius; Obsidian #171920 in Soft Monolith Light).
struct AirHeroCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.cxReduceTransparency) private var reduceTransparency
    @ViewBuilder var content: () -> Content

    var body: some View {
        let isObsidian = !reduceTransparency && scheme == .light && Appearance.shared.theme == .softMonolith
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .environment(\.colorScheme, isObsidian ? .dark : scheme)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .modifier(AirSurfaceModifier(radius: CXRadius.hero, shadow: true, hero: true))
    }
}

private struct HomeTitle: View {
    let title: String
    let size: CGFloat
    var body: some View {
        Text(title).cx(size, .bold, capped: true).tracking(-0.6)
            .foregroundStyle(Color.ink).lineLimit(1)
            .accessibilityAddTraits(.isHeader).cxID("home.title")
    }
}

// 44x44pt lifted native Liquid Glass button housing the official 22pt net-height network-L mark.
private struct HomeSettings: View {
    @Environment(AppStore.self) private var app
    @Environment(\.cxReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Button { app.go(.settings) } label: {
            LayoBrandMark(height: ToolbarMetrics.brandHeight)
                .frame(width: ToolbarMetrics.diameter, height: ToolbarMetrics.diameter)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: ToolbarMetrics.diameter, height: ToolbarMetrics.diameter)
        .modifier(HomeSettingsGlass(opaque: opaque, still: still))
        .accessibilityLabel("设置").accessibilityHint("打开设置")
        .accessibilityShowsLargeContentViewer { Label("设置", systemImage: "slider.horizontal.3") }
        .cxID("settings")
    }
}

private struct HomeSettingsGlass: ViewModifier {
    let opaque: Bool
    let still: Bool
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder func body(content: Content) -> some View {
        if opaque {
            content
                .background(Color.surfaceCardSolid, in: Circle())
                .overlay { Circle().stroke(Color.borderInput, lineWidth: 1).allowsHitTesting(false) }
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                content.glassEffect(.regular.interactive(!still), in: .circle)
            } else {
                content.background(.thinMaterial, in: Circle())
                    .shadow(color: scheme == .light ? Color.shadowCool.opacity(0.08) : .clear, radius: 8, y: 3)
            }
            #else
            content.background(.thinMaterial, in: Circle())
                .shadow(color: scheme == .light ? Color.shadowCool.opacity(0.08) : .clear, radius: 8, y: 3)
            #endif
        }
    }
}

@MainActor private func homeDate(_ app: AppStore) -> String {
    let day = DayBoundary.date(app.day.start), calendar = DayBoundary.calendar
    let date = app.prefs.shortDate
        ? String(format: "%02d / %02d", calendar.component(.month, from: day), calendar.component(.day, from: day))
        : DayBoundary.display(app.day.start)
    return date + " · " + app.day.weekday
}

private struct HomeMetadata: View {
    @Environment(AppStore.self) private var app
    let hint: String?
    @State private var showPoll = false

    private var subtitle: String { hint ?? homeDate(app) }

    var body: some View {
        let caption = Text(subtitle).cx(12, capped: true).monospacedDigit().foregroundStyle(Color.inkSecondary)
            .fixedSize(horizontal: false, vertical: true).cxID("home.subtitle")
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                caption.fixedSize()
                if let status = app.homeSyncStatus(showPoll: showPoll) {
                    HomeSyncButton(status: status).fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                caption
                if let status = app.homeSyncStatus(showPoll: showPoll) {
                    HomeSyncButton(status: status)
                }
            }
        }
        .task(id: app.linkBusy) {
            showPoll = false
            guard app.linkBusy else { return }
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            showPoll = app.linkBusy
        }
    }
}

private struct CompactSync: View {
    @Environment(AppStore.self) private var app
    var body: some View {
        if let status = app.homeSyncStatus() {
            Button { app.go(.transfer) } label: {
                Circle().fill(status.tone.foreground).frame(width: 8, height: 8)
                    .padding(4).background(status.tone.background, in: Circle()).hitArea()
            }
            .accessibilityLabel("同步状态，" + status.title(on: app.day)).cxID("home.compact.sync")
        }
    }
}

struct IsolatedToolbarItem<Content: View>: ToolbarContent {
    let placement: ToolbarItemPlacement
    @ViewBuilder let content: () -> Content

    var body: some ToolbarContent {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: placement) { content() }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement) { content() }
        }
        #else
        ToolbarItem(placement: placement) { content() }
        #endif
    }
}

/// The large native title scrolls under the trailing toolbar. Only Today needs a
/// single title on the same axis as a fixed mark and a prescribed 48pt travel.
private struct TodayHeading: View {
    @Environment(AppStore.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var showPoll = false
    @State private var retained: HomeSyncStatus?
    @Environment(\.cxReduceTransparency) private var opaque
    @State private var hasShownCaption = false
    @State private var captionOpacity = 1.0
    @State private var headingOpacity = 1.0
    @State private var reducedCompact = false
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1
    @Environment(\.cxLargerText) private var large
    let title: String
    let progress: CGFloat
    let showActions: Bool
    let leading: CGFloat

    private var status: HomeSyncStatus? { app.homeSyncStatus(showPoll: showPoll) }
    private var caption: HomeSyncStatus? { HomeSyncStatus.caption(for: status, retaining: retained) }

    var body: some View {
        let position = reduced ? (reducedCompact ? CGFloat(1) : 0) : progress
        let compact = position >= 0.5
        let size = 30 - 13 * position
        let extra = max(0, min(1.35, textScale * (large ? 1.10 : 1)) - 1) * 18
        ZStack(alignment: .topLeading) {
            Text(title).cx(size, compact ? .semibold : .bold, capped: true)
                .tracking(-0.6 * (1 - position))
                .foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader).cxID("home.title")
                .frame(height: 44 - 22 * position).offset(y: 2 + 3 * position)
            Group {
                if compact {
                    compactSubtitle
                } else {
                    HStack(spacing: 8) {
                        date
                        if showActions, let caption { HomeSyncButton(status: caption).layoutPriority(1) }
                    }
                }
            }
            .frame(height: 44)
            .offset(y: 32 - 19 * position + extra * (1 - position))
            .opacity(reduced ? captionOpacity : min(captionOpacity, Double(abs(position - 0.5) * 7)))
            .transition(.identity)
        }
        .opacity(headingOpacity)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, leading).padding(.trailing, 76)
        .frame(height: 70 - 22 * position, alignment: .top)
        .overlay(alignment: .topTrailing) {
            if showActions { HomeSettings().padding(.trailing, 20).padding(.top, 2) }
        }
        .background {
            if opaque { TopBarSurface() }
            else {
                // An opaque status-bar edge, a softly diffused reading area
                // and the same canvas color as the fade into the feed.
                Rectangle().fill(.regularMaterial)
                    .overlay {
                        LinearGradient(stops: [.init(color: .canvasEdge, location: 0),
                                               .init(color: .canvasEdge.opacity(0.75), location: 0.60),
                                               .init(color: .canvasEdge, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .ignoresSafeArea(edges: .top).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottom) { TopBarFade() }
        .zIndex(1)
        .taskAnchor(.header)
        .task(id: app.linkBusy) {
            showPoll = false
            guard app.linkBusy else { return }
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            showPoll = app.linkBusy
        }
        .task(id: status) {
            let current = status
            if case .synced? = current, retained?.isPendingCaption == true {
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            }
            guard !Task.isCancelled, status == current else { return }
            retained = current?.isPendingCaption == true ? current : nil
        }
        .task(id: reduced ? (progress >= 0.5 ? 1 : 0) : -1) {
            let target = progress >= 0.5
            guard reduced, reducedCompact != target else {
                headingOpacity = 1
                reducedCompact = target
                return
            }
            // Two mutually exclusive fades. Changing both opacity values in
            // one transaction would be coalesced, losing the reduced-motion cue.
            withAnimation(.easeIn(duration: 0.06)) { headingOpacity = 0 }
            do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
            reducedCompact = target
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.07)) { headingOpacity = 1 }
        }
        .task(id: caption?.compactCaption) {
            guard showActions, hasShownCaption else {
                hasShownCaption = showActions
                captionOpacity = 1
                return
            }
            let value = caption?.compactCaption
            captionOpacity = 0
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.12)) { captionOpacity = 1 }
            if let value, UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement, argument: value)
            }
        }
    }

    private var date: some View {
        Text(homeDate(app)).cx(12, capped: true).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(Color.inkSecondary)
            .frame(maxHeight: 18).cxID("home.subtitle")
    }

    @ViewBuilder private var compactSubtitle: some View {
        if showActions, let caption {
            Button { app.go(.transfer) } label: {
                HStack(spacing: 5) {
                    if let text = caption.compactCaption {
                        Circle().fill(caption.tone.foreground).frame(width: 6, height: 6)
                        Text(text).cx(12, .medium, capped: true)
                            .foregroundStyle(caption.tone.foreground).lineLimit(1).minimumScaleFactor(0.75).frame(maxHeight: 18)
                    } else {
                        date
                    }
                }.padding(.top, 20).hitArea()
            }
            .offset(y: -10)
            .buttonStyle(.plain)
            .accessibilityLabel(caption.compactCaption ?? homeDate(app))
            .accessibilityHint("打开同步与数据").cxID("home.compact.sync")
        } else { date }
    }
}

private struct TodayFeed<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.cxScrollTail) private var tail
    @State private var motion = TodayHeadingMotion()
    let size: CGSize
    let title: String
    let showActions: Bool
    let content: (CGSize) -> Content

    var body: some View {
        let margin = PageSpacing.sideMargin(width: size.width)
        scrolling
            .coordinateSpace(name: "today-feed")
            .scrollIndicators(.hidden)
            .softScrollEdge(bottomSoft: true)
            .overlay(alignment: .top) {
                TodayHeading(title: title, progress: motion.progress, showActions: showActions, leading: margin)
            }
            .background { Horizon(tab: .today) }
            .onChange(of: reduced) { _, _ in track(motion.offset) }
            .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder private var scrolling: some View {
        if #available(iOS 18.0, *) {
            feed
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    min(60, max(0, geometry.contentOffset.y + geometry.contentInsets.top))
                } action: { _, offset in track(offset) }
                .onScrollPhaseChange { _, next in
                    if next == .idle { settle() }
                }
        } else {
            feed.simultaneousGesture(DragGesture().onEnded { value in
                if abs(value.predictedEndTranslation.height - value.translation.height) < 16 { settle() }
            })
        }
    }

    private var feed: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PageSpacing.groups) {
                // Only the overlay changes size. Never alter the content offset when the header settles.
                Color.clear.frame(height: 70).accessibilityHidden(true)
                    .onGeometryChange(for: CGFloat.self) { geometry in
                        if #available(iOS 18.0, *) { return 0 }
                        return min(60, max(0, -geometry.frame(in: .named("today-feed")).minY))
                    } action: { track($0) }
                content(CGSize(width: size.width, height: max(0, size.height - tail)))
            }
            .padding(.horizontal, PageSpacing.sideMargin(width: size.width))
            .padding(.bottom, tail)
        }
    }

    private func track(_ offset: CGFloat) {
        motion.track(offset, reduced: reduced)
    }

    private func settle() {
        guard !reduced else { return }
        withAnimation(LayoMotion.gestureSettle) { motion.settle(reduced: false) }
    }
}

struct HomeFeed<Content: View>: View {
    @Environment(AppStore.self) private var app
    @Environment(\.cxScrollTail) private var tail
    @Environment(\.accessibilityReduceMotion) private var reduced
    let title: String
    var hint: String? = nil
    var coupledToday = false
    @State private var compact = false
    @ViewBuilder var content: (CGSize) -> Content

    // Native bar items live outside the content's z-order and accessibility group.
    private var showsHomeActions: Bool {
        app.path.isEmpty && !app.assistantOpen && app.editor == nil && !app.showMenu
            && !app.activePanel && app.folderReveal == nil && !app.composing && app.taskDraft == nil
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            if coupledToday {
                TodayFeed(size: size, title: title, showActions: showsHomeActions, content: content)
            } else {
                standardFeed(size)
            }
        }
    }

    @ViewBuilder private func standardFeed(_ size: CGSize) -> some View {
        let layout = PageSpacing.HomeHeading(viewport: size)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            feed(size, layout: layout, customHeader: false)
                .onScrollGeometryChange(for: Bool.self) { position in
                    (position.contentOffset.y + position.contentInsets.top) > 36
                } action: { _, collapsed in
                    if compact != collapsed { compact = collapsed }
                }
                .background { Horizon(tab: app.tab) }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    if showsHomeActions {
                        if compact && app.homeSyncStatus() != nil {
                            ToolbarItem(placement: .topBarLeading) {
                                CompactSync()
                            }
                        }
                        IsolatedToolbarItem(placement: .topBarTrailing) {
                            HomeSettings()
                        }
                    }
                }
        } else {
            classicFeed(size, layout: layout)
        }
        #else
        classicFeed(size, layout: layout)
        #endif
    }

    private func feed(
        _ size: CGSize, layout: PageSpacing.HomeHeading, customHeader: Bool, margin: CGFloat? = nil
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PageSpacing.groups) {
                if customHeader {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            HomeTitle(title: title, size: layout.titleSize)
                            HomeMetadata(hint: hint)
                        }
                        Spacer(minLength: 4)
                        if showsHomeActions && !compact { HomeSettings() }
                    }
                    .frame(minHeight: layout.minimumHeight)
                    .padding(.top, layout.topInset)
                    .onGeometryChange(for: Bool.self) { geo in
                        geo.frame(in: .named("root-feed")).minY < -40
                    } action: { compact = $0 }
                    .accessibilityHidden(compact)
                } else {
                    HomeMetadata(hint: hint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                content(CGSize(width: size.width, height: max(0, size.height - tail)))
            }
            .padding(.horizontal, margin ?? PageSpacing.sideMargin(width: size.width))
            .padding(.bottom, tail)
        }
        .coordinateSpace(name: "root-feed")
        .scrollIndicators(.hidden)
        .softScrollEdge(bottomSoft: true)
    }

    private func classicFeed(_ size: CGSize, layout: PageSpacing.HomeHeading) -> some View {
        feed(size, layout: layout, customHeader: true)
            .overlay(alignment: .top) {
                if compact {
                    ZStack {
                        Text(title).cx(16, .medium, capped: true).accessibilityAddTraits(.isHeader)
                        HStack {
                            if showsHomeActions {
                                CompactSync()
                                Spacer()
                                HomeSettings()
                            }
                        }.pageMargins()
                    }
                    .frame(height: 44)
                    .fixedTopBar().transition(.opacity)
                } else {
                    TopBarSurface().frame(height: 0.5)
                }
            }
            .animation(reduced ? LayoMotion.reducedFade : LayoMotion.microTap, value: compact)
            .toolbar(.hidden, for: .navigationBar)
    }
}

struct HomeGroup<Content: View>: View {
    var topInset: CGFloat = 14
    var bottomInset: CGFloat = 14
    var corner: CGFloat = CXRadius.card
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, topInset)
            .padding(.bottom, bottomInset)
            .plate(corner)
    }
}

// Only for dismissing a local overlay or draft. NavigationStack owns all route pops.
struct NativeBackButton: View {
    @Environment(AppStore.self) private var app
    @Environment(\.cxActivePage) private var active
    var label: String = "返回"
    var id: String = "back"
    var action: (() -> Void)? = nil

    var body: some View {
        Button {
            if let action { action() } else { app.back() }
        } label: {
            Image(systemName: "chevron.backward")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.ink)
        }
        .accessibilityLabel(label)
        .cxID(action != nil ? id : (active ? id : id + ".inactive"))
        .accessibilityHidden(action == nil && !active)
    }
}

struct NativeSecondaryBar<Trailing: View>: ViewModifier {
    @Environment(AppStore.self) private var app
    let title: String
    var icon: String? = nil
    var onBack: (() -> Void)? = nil
    var backLabel: String = "返回"
    var backID: String = "back"
    var hideBack: Bool = false
    @ViewBuilder let trailing: () -> Trailing

    func body(content: Content) -> some View {
        // A sheet, row action or confirmation should close first, without popping its parent.
        let dismissLocally = onBack != nil || app.activePanel || app.folderReveal != nil || app.showMenu
        return content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(hideBack || dismissLocally)
            .toolbar {
                if !hideBack && dismissLocally {
                    ToolbarItem(placement: .topBarLeading) {
                        NativeBackButton(label: backLabel, id: backID, action: onBack)
                    }
                }
                if let icon {
                    ToolbarItem(placement: .principal) {
                        HStack(spacing: 5) {
                            Mark(icon, 16, icon == "star13" ? .solar : .action)
                            Text(title)
                                .cx(17, .semibold, capped: true)
                                .foregroundStyle(Color.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                    }
                }
                if Trailing.self != EmptyView.self && app.editor == nil && !app.assistantOpen {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        trailing()
                    }
                }
            }
    }
}

extension View {
    func secondaryNavigation<Trailing: View>(
        _ title: String,
        icon: String? = nil,
        onBack: (() -> Void)? = nil,
        backLabel: String = "返回",
        backID: String = "back",
        hideBack: Bool = false,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) -> some View {
        modifier(NativeSecondaryBar(
            title: title, icon: icon, onBack: onBack, backLabel: backLabel, backID: backID, hideBack: hideBack, trailing: trailing
        ))
    }

    func secondaryNavigation(
        _ title: String,
        icon: String? = nil,
        onBack: (() -> Void)? = nil,
        backLabel: String = "返回",
        backID: String = "back",
        hideBack: Bool = false
    ) -> some View {
        modifier(NativeSecondaryBar(
            title: title, icon: icon, onBack: onBack, backLabel: backLabel, backID: backID, hideBack: hideBack, trailing: { EmptyView() }
        ))
    }
}

/// Dark control and card fills can be nearly identical. Keep the distinction
/// inside the selected thumb so neither its size nor its hit target changes.
struct SegmentThumb<S: InsettableShape>: View {
    @Environment(\.colorScheme) private var scheme
    let shape: S
    var fill: Color = .selectedSurface
    var obsidian = false

    var body: some View {
        shape.fill(fill).overlay {
            if scheme == .dark || obsidian {
                shape.strokeBorder(obsidian ? Color.heroInkSecondary : Color.muted, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct SwitchBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    let titles: [String]
    @Binding var index: Int
    var compact = false
    var key = "segment"
    var identifierKeys: [String] = []
    var selectedColors: [Color] = []

    private func labelColor(_ i: Int) -> Color {
        guard index == i else { return .muted }
        return selectedColors.indices.contains(i) ? selectedColors[i] : .ink
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(titles.indices, id: \.self) { i in
                Button {
                    withAnimation(reduced ? LayoMotion.reducedFade : LayoMotion.tabLens) { index = i }
                } label: {
                    Text(titles[i])
                        .cx(compact ? 13 : 13.5, index == i ? .semibold : .medium, capped: true)
                        .lineLimit(1).allowsTightening(true).minimumScaleFactor(0.76)
                        .padding(.horizontal, compact ? 4 : 8)
                        .foregroundStyle(labelColor(i))
                        .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
                        .background {
                            if index == i {
                                SegmentThumb(shape: Capsule())
                                    .shadow(color: Color.shadowCool.opacity(0.08), radius: 3, y: 1)
                            }
                        }
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(titles[i])
                .cxID(key + "." + (identifierKeys.indices.contains(i) ? identifierKeys[i] : String(i)))
                .accessibilityAddTraits(index == i ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3)
        .background {
            Capsule()
                .fill(Color.surfaceControl)
                .overlay { Capsule().stroke(Color.hair, lineWidth: 0.5) }
                .frame(height: 38)
        }
        .frame(minHeight: 44)
    }
}

struct StatusTag: View {
    let text: String
    var tint: Color = .inkSecondary
    var background: Color = .surfaceSoft
    var icon: String?
    var body: some View {
        HStack(spacing: 4) {
            if let icon { Mark(icon, 11, tint) }
            Text(text).cx(11, .semibold).foregroundStyle(tint).lineLimit(1)
        }
        .padding(.horizontal, 8).padding(.vertical, 3.5)
        .background(background, in: Capsule())
    }
}

struct ProgressLine: View {
    var completed: Int
    var total: Int
    var track: Color = .ringTrack
    var fill: Color = .action
    var body: some View {
        GeometryReader { g in
            Capsule().fill(track)
            Capsule().fill(fill)
                .frame(width: g.size.width * CGFloat(completed) / CGFloat(max(total, 1)))
        }
        .frame(height: 5)
        .accessibilityHidden(true)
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
        return CGSize(
            width: width ?? sizes.map(\.width).max() ?? 0,
            height: max(available, sizes.reduce(top) { $0 + $1.height })
        )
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
    var top: CGFloat = PageSpacing.detailCard
    var bottomSoft = true
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            let margin = max(minimum, tail)
            let layout = empty == nil ? AnyLayout(VStackLayout(spacing: 0))
                : AnyLayout(EmptyListLayout(available: max(0, proxy.size.height - margin)))
            ScrollView {
                layout {
                    content().pageMargins().padding(.top, empty == nil ? top : 0)
                    if let empty {
                        empty.pageMessage.padding(.horizontal, 28)
                    }
                }.padding(.bottom, margin)
            }
            .scrollIndicators(.hidden)
            // Even a fully opaque SwiftUI mask clips the scroll extension at
            // the safe-area boundary before the native bar can diffuse it.
            .softScrollEdge(bottomSoft: bottomSoft)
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
                Mark(icon, page ? 32 : 20, page ? .action : .muted)
                    .frame(width: page ? 72 : 42, height: page ? 72 : 42)
                    .background(Color.surfaceTint.opacity(page ? 0.62 : 0.85), in: Circle())
                    .overlay {
                        if page { Circle().stroke(Color.borderHighlight, lineWidth: 1) }
                    }
                    .padding(.bottom, page ? 4 : 0)
            }
            Text(title).cx(page ? 17 : 15, .semibold).foregroundStyle(Color.deep).multilineTextAlignment(.center)
            if let caption {
                Text(caption).cx(13).lineSpacing(3).foregroundStyle(Color.muted).multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle).cx(13, .semibold).foregroundStyle(Color.btnSoftPrimaryFg)
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .background(Color.btnSoftPrimaryBg, in: Capsule())
                }.padding(.top, 3)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .fixedSize(horizontal: false, vertical: true)
    }
}

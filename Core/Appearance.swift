import Foundation
import Observation

enum LayoUndoDuration {
    static let inlineTaskTapOutsideSaveMs = 2000
    static let standardActionMs = 5000
    static let plainNoticeMs = 3000
}

struct LayoTagSwatch: Equatable, Identifiable {
    let id: String
    let zhName: String
    let lightHex: String
    let lightDot: UInt32
    let lightCheckFg: UInt32
    let darkDot: UInt32
    let darkCheckFg: UInt32

    static let all: [LayoTagSwatch] = [
        .init(id: "coral", zhName: "珊瑚橙", lightHex: "#D4582A", lightDot: 0xD4582A, lightCheckFg: 0xFFFFFF, darkDot: 0xFF8B60, darkCheckFg: 0x111827),
        .init(id: "violet", zhName: "靛蓝紫", lightHex: "#5B4CE0", lightDot: 0x5B4CE0, lightCheckFg: 0xFFFFFF, darkDot: 0xA69BFF, darkCheckFg: 0x111827),
        .init(id: "azure", zhName: "晴空蓝", lightHex: "#1E6FD9", lightDot: 0x1E6FD9, lightCheckFg: 0xFFFFFF, darkDot: 0x6CB2FF, darkCheckFg: 0x111827),
        .init(id: "amber", zhName: "琥珀金", lightHex: "#B07212", lightDot: 0xB07212, lightCheckFg: 0xFFFFFF, darkDot: 0xF0B856, darkCheckFg: 0x111827),
        .init(id: "rose", zhName: "玫瑰粉", lightHex: "#C23B72", lightDot: 0xC23B72, lightCheckFg: 0xFFFFFF, darkDot: 0xF487B2, darkCheckFg: 0x111827),
        .init(id: "slate", zhName: "石板灰", lightHex: "#4E617C", lightDot: 0x4E617C, lightCheckFg: 0xFFFFFF, darkDot: 0x9BB0CC, darkCheckFg: 0x111827),
        .init(id: "terracotta", zhName: "陶土红", lightHex: "#B54635", lightDot: 0xB54635, lightCheckFg: 0xFFFFFF, darkDot: 0xEE8A7A, darkCheckFg: 0x111827),
        .init(id: "emerald", zhName: "青苔绿", lightHex: "#187A56", lightDot: 0x187A56, lightCheckFg: 0xFFFFFF, darkDot: 0x58D6A4, darkCheckFg: 0x111827),
    ]

    static func named(_ name: String) -> LayoTagSwatch? {
        let legacy = ["雾蓝": "azure", "薄荷绿": "emerald", "琥珀": "amber", "紫罗兰": "violet"]
        return all.first { $0.zhName == name || $0.id == legacy[name] }
    }

    static func match(_ raw: String?) -> LayoTagSwatch? {
        guard let raw else { return nil }
        let upper = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let hit = all.first(where: { $0.lightHex == upper }) { return hit }
        // Legacy tag hex mapping to nearest semantic swatch so dark mode gains high contrast.
        let legacyMap: [String: String] = [
            "#F07C50": "coral",
            "#8970DA": "violet",
            "#4786E4": "azure",
            "#EBAD42": "amber",
            "#D96493": "rose",
            "#657C9D": "slate",
            "#C66753": "terracotta",
            "#377EF6": "azure",
            "#567DC4": "azure", "#309782": "emerald", "#C48A2D": "amber", "#8D6BC6": "violet",
        ]
        guard let id = legacyMap[upper] else { return nil }
        return all.first { $0.id == id }
    }
}

enum AppTheme: String, CaseIterable, Identifiable {
    case airGlass = "air_glass"
    case softMonolith = "soft_monolith"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .airGlass: return "晨雾玻璃"
        case .softMonolith: return "柔雾静奢"
        }
    }

    var shortName: String {
        switch self {
        case .airGlass: return "晨雾"
        case .softMonolith: return "柔雾"
        }
    }

    var englishSubtitle: String {
        switch self {
        case .airGlass: return "Air Glass · 默认"
        case .softMonolith: return "Soft Monolith"
        }
    }

    static let legacyPresets: Set<String> = ["dawn", "forest", "sea", "sand", "dusk"]

    // Seamless upgrade migration from legacy 5 scenic themes (dawn/forest/sea/sand/dusk) to Air Glass.
    static func migrated(from rawValue: String?) -> AppTheme {
        guard let rawValue else { return .airGlass }
        if let current = AppTheme(rawValue: rawValue) { return current }
        return .airGlass
    }

    struct Palette: Equatable {
        let name: String
        // Canvas
        let bgCanvas: UInt32
        let bgCanvasGlow: UInt32
        let bgCanvasTail: UInt32
        // Reading & Hero surfaces
        let bgCardEffective: UInt32
        let bgCardTint: UInt32
        let bgCardAlpha: Double
        let bgHeroEffective: UInt32
        let bgHeroTint: UInt32
        let bgHeroAlpha: Double
        let bgSubtle: UInt32
        let bgSubtleAlpha: Double
        let bgFocusRow: UInt32
        let bgFocusAlpha: Double
        let reduceTransparencyCardBg: UInt32
        // Hero ink & market overrides (Obsidian Hero in Soft Monolith Light)
        let heroInkPrimary: UInt32
        let heroInkSecondary: UInt32
        let heroInkMuted: UInt32
        let heroInkIcon: UInt32
        let heroDivider: UInt32
        let heroDividerAlpha: Double
        let heroStatusUpBg: UInt32
        let heroStatusUpFg: UInt32
        let heroMarketUpBg: UInt32
        let heroMarketUpFg: UInt32
        let heroMarketDownBg: UInt32
        let heroMarketDownFg: UInt32
        let heroChartUp: UInt32
        let heroChartDown: UInt32
        // Lines & borders
        let cardHairlineStroke: UInt32
        let cardHairlineAlpha: Double
        let cardEditingFocusStroke: UInt32
        let cardEditingFocusAlpha: Double
        let cardShadow: UInt32
        let cardShadowAlpha: Double
        let hairlineDivider: UInt32
        let hairlineAlpha: Double
        let borderInput: UInt32
        // Text inks
        let inkPrimary: UInt32
        let inkSecondary: UInt32
        let inkMuted: UInt32
        let inkPlaceholder: UInt32
        let disabledRowTitleFg: UInt32
        let disabledRowSubtitleFg: UInt32
        let disabledRowIconFg: UInt32
        // Brand & 4-state buttons
        let accentSignal: UInt32
        let accentSoftBg: UInt32
        let btnStrongPrimaryBg: UInt32
        let btnStrongPrimaryFg: UInt32
        let btnStrongPressedBg: UInt32
        let btnStrongPressedFg: UInt32
        let btnStrongLoadingBg: UInt32
        let btnStrongLoadingFg: UInt32
        let btnStrongDisabledBg: UInt32
        let btnStrongDisabledFg: UInt32
        let btnPrimaryBg: UInt32
        let btnPrimaryFg: UInt32
        let btnSecondaryBg: UInt32
        let btnSecondaryFg: UInt32
        // System status semantics (decoupled from market red/blue)
        let statusUpBg: UInt32
        let statusUpFg: UInt32
        let statusWarnBg: UInt32
        let statusWarnFg: UInt32
        let statusAlertBg: UInt32
        let statusAlertFg: UInt32
        // Market semantics (red up / blue down)
        let marketUpBg: UInt32
        let marketUpFg: UInt32
        let marketDownBg: UInt32
        let marketDownFg: UInt32
        // Chart tokens
        let chartTrendUp: UInt32
        let chartTrendDown: UInt32
        let chartTrendFlat: UInt32
        let chartPercentileLine: UInt32
        let chartPercentileLabel: UInt32
        let chartEtfLow: UInt32
        let chartEtfHigh: UInt32
        // Dock & Starlight AI orb
        let chartSelectionBand: UInt32
        let chartSelectionAlpha: Double
        let ringTrack: UInt32
        let ringTrackAlpha: Double
        let dockBgTint: UInt32
        let dockBgAlpha: Double
        let dockBgEffective: UInt32
        let dockRim: UInt32
        let dockRimAlpha: Double
        let dockIcon: UInt32
        let dockIconActive: UInt32
        let dockActiveHalo: UInt32
        let dockActiveHaloAlpha: Double
        let dockActiveHaloEffective: UInt32
        let dockActiveHaloRim: UInt32
        let dockActiveHaloRimAlpha: Double
        let dockActiveHaloReduceTransparencyBg: UInt32
        let dockActiveHaloReduceTransparencyBorder: UInt32
        let starlightAiOrbFg: UInt32
        let starlightAiOrbReduceTransparencyFg: UInt32

        // Backward-compatible semantic aliases used across App views and domain checks.
        var action: UInt32 { accentSignal }
        var pressed: UInt32 { btnStrongPressedBg }
        var secondary: UInt32 { inkSecondary }
        var ink: UInt32 { inkPrimary }
        var muted: UInt32 { inkMuted }
        var selected: UInt32 { accentSoftBg }
        // Pre-composite neutral wells so text fields and controls stay solid when transparency is reduced.
        var subtleEffective: UInt32 {
            var rgb: UInt32 = 0
            for shift in [16, 8, 0] {
                let fg = Double((bgSubtle >> shift) & 255), bg = Double((bgCanvas >> shift) & 255)
                rgb |= UInt32((fg * bgSubtleAlpha + bg * (1 - bgSubtleAlpha)).rounded()) << shift
            }
            return rgb
        }
        var soft: UInt32 { subtleEffective }
        var paper: UInt32 { bgCardEffective }
        var accent: UInt32 { accentSignal }
        var edge: UInt32 { bgCanvas }
        var center: UInt32 { bgCanvasTail }
    }

    var palette: Palette { self == .airGlass ? Self.airLight : Self.softLight }
    var darkPalette: Palette { self == .airGlass ? Self.airDark : Self.softDark }

    // Cached values keep repeated role lookups in rows independent of scroll position.
    private static let airLight = Palette(
        name: "晨雾玻璃",
        bgCanvas: 0xEEF3FA, bgCanvasGlow: 0xDFE9FA, bgCanvasTail: 0xF6F8FC,
        bgCardEffective: 0xFAFCFE, bgCardTint: 0xFFFFFF, bgCardAlpha: 0.78,
        bgHeroEffective: 0xFBFDFE, bgHeroTint: 0xFFFFFF, bgHeroAlpha: 0.82,
        bgSubtle: 0xFFFFFF, bgSubtleAlpha: 0.62, bgFocusRow: 0xFFFFFF, bgFocusAlpha: 0.78, reduceTransparencyCardBg: 0xFFFFFF,
        heroInkPrimary: 0x111827, heroInkSecondary: 0x4B5565, heroInkMuted: 0x596374, heroInkIcon: 0x596374,
        heroDivider: 0x111827, heroDividerAlpha: 0.08,
        heroStatusUpBg: 0xDCFCE7, heroStatusUpFg: 0x146C35,
        heroMarketUpBg: 0xFDE8EA, heroMarketUpFg: 0xB41D2D,
        heroMarketDownBg: 0xE6F0FD, heroMarketDownFg: 0x1850B2,
        heroChartUp: 0xC22737, heroChartDown: 0x1D5BC4,
        cardHairlineStroke: 0x111827, cardHairlineAlpha: 0.08,
        cardEditingFocusStroke: 0x4A41D9, cardEditingFocusAlpha: 0.34,
        cardShadow: 0x0F172A, cardShadowAlpha: 0.04,
        hairlineDivider: 0x111827, hairlineAlpha: 0.08,
        borderInput: 0x7A8496,
        inkPrimary: 0x111827, inkSecondary: 0x4B5565, inkMuted: 0x596374, inkPlaceholder: 0x5E687A,
        disabledRowTitleFg: 0x697282, disabledRowSubtitleFg: 0x757E8E, disabledRowIconFg: 0x848D9D,
        accentSignal: 0x4A41D9, accentSoftBg: 0xE6E4FA,
        btnStrongPrimaryBg: 0x463DD4, btnStrongPrimaryFg: 0xFFFFFF,
        btnStrongPressedBg: 0x372FB5, btnStrongPressedFg: 0xFFFFFF,
        btnStrongLoadingBg: 0xE6E4FA, btnStrongLoadingFg: 0x382EC4,
        btnStrongDisabledBg: 0xE4E7EE, btnStrongDisabledFg: 0x555E6E,
        btnPrimaryBg: 0xE6E4FA, btnPrimaryFg: 0x382EC4,
        btnSecondaryBg: 0xF7F9FC, btnSecondaryFg: 0x111827,
        statusUpBg: 0xDCFCE7, statusUpFg: 0x146C35,
        statusWarnBg: 0xFEF3C7, statusWarnFg: 0x92400E,
        statusAlertBg: 0xFDE8E8, statusAlertFg: 0xB42323,
        marketUpBg: 0xFDE8EA, marketUpFg: 0xB41D2D,
        marketDownBg: 0xE6F0FD, marketDownFg: 0x1850B2,
        chartTrendUp: 0xC22737, chartTrendDown: 0x1D5BC4, chartTrendFlat: 0x576273,
        chartPercentileLine: 0x6D798E, chartPercentileLabel: 0x4B5565,
        chartEtfLow: 0x147551, chartEtfHigh: 0xB24D0D,
        chartSelectionBand: 0x4A41D9, chartSelectionAlpha: 0.14,
        ringTrack: 0x111827, ringTrackAlpha: 0.10,
        dockBgTint: 0xFFFFFF, dockBgAlpha: 0.36, dockBgEffective: 0xF4F7FC,
        dockRim: 0xFFFFFF, dockRimAlpha: 0.94,
        dockIcon: 0x455063, dockIconActive: 0x111827,
        dockActiveHalo: 0x111827, dockActiveHaloAlpha: 0.095,
        dockActiveHaloEffective: 0xDEE2E8,
        dockActiveHaloRim: 0xFFFFFF, dockActiveHaloRimAlpha: 0.86,
        dockActiveHaloReduceTransparencyBg: 0xE4E7F2,
        dockActiveHaloReduceTransparencyBorder: 0x7A8496,
        starlightAiOrbFg: 0x463DD4, starlightAiOrbReduceTransparencyFg: 0x463DD4
    )

    private static let softLight = Palette(
        name: "柔雾静奢",
        bgCanvas: 0xF3F4F7, bgCanvasGlow: 0xF3F4F7, bgCanvasTail: 0xF3F4F7,
        bgCardEffective: 0xFFFFFF, bgCardTint: 0xFFFFFF, bgCardAlpha: 1.0,
        bgHeroEffective: 0x171920, bgHeroTint: 0x171920, bgHeroAlpha: 1.0,
        bgSubtle: 0xEAECEF, bgSubtleAlpha: 1.0, bgFocusRow: 0xFFFFFF, bgFocusAlpha: 1.0, reduceTransparencyCardBg: 0xFFFFFF,
        heroInkPrimary: 0xF8FAFC, heroInkSecondary: 0xA6AEBC, heroInkMuted: 0x939CAB, heroInkIcon: 0x98A1B0,
        heroDivider: 0xFFFFFF, heroDividerAlpha: 0.14,
        heroStatusUpBg: 0x193329, heroStatusUpFg: 0x5CD6A0,
        heroMarketUpBg: 0x3B1F27, heroMarketUpFg: 0xFF8E9A,
        heroMarketDownBg: 0x1B2D47, heroMarketDownFg: 0x7CC0FF,
        heroChartUp: 0xFF7B89, heroChartDown: 0x6CB4FF,
        cardHairlineStroke: 0x13151B, cardHairlineAlpha: 0.075,
        cardEditingFocusStroke: 0x5248E8, cardEditingFocusAlpha: 0.34,
        cardShadow: 0x0F172A, cardShadowAlpha: 0.035,
        hairlineDivider: 0x13151B, hairlineAlpha: 0.07,
        borderInput: 0x828894,
        inkPrimary: 0x13151B, inkSecondary: 0x4E5461, inkMuted: 0x5D6472, inkPlaceholder: 0x646B7A,
        disabledRowTitleFg: 0x6B7280, disabledRowSubtitleFg: 0x787F8D, disabledRowIconFg: 0x878E9C,
        accentSignal: 0x5248E8, accentSoftBg: 0xECEBFF,
        btnStrongPrimaryBg: 0x1B1E26, btnStrongPrimaryFg: 0xFFFFFF,
        btnStrongPressedBg: 0x0F1117, btnStrongPressedFg: 0xFFFFFF,
        btnStrongLoadingBg: 0xE5E7EE, btnStrongLoadingFg: 0x1B1E26,
        btnStrongDisabledBg: 0xE6E8EE, btnStrongDisabledFg: 0x575E6C,
        btnPrimaryBg: 0xECEBFF, btnPrimaryFg: 0x3D33CC,
        btnSecondaryBg: 0xE9EBEF, btnSecondaryFg: 0x1D2028,
        statusUpBg: 0xDCFCE7, statusUpFg: 0x146C35,
        statusWarnBg: 0xFEF3C7, statusWarnFg: 0x92400E,
        statusAlertBg: 0xFDE8E8, statusAlertFg: 0xB42323,
        marketUpBg: 0xFDE8EA, marketUpFg: 0xB41D2D,
        marketDownBg: 0xE6F0FD, marketDownFg: 0x1850B2,
        chartTrendUp: 0xC22737, chartTrendDown: 0x1D5BC4, chartTrendFlat: 0x5B6370,
        chartPercentileLine: 0x737A88, chartPercentileLabel: 0x4E5461,
        chartEtfLow: 0x147551, chartEtfHigh: 0xB24D0D,
        chartSelectionBand: 0x5248E8, chartSelectionAlpha: 0.13,
        ringTrack: 0x13151B, ringTrackAlpha: 0.09,
        dockBgTint: 0xFFFFFF, dockBgAlpha: 0.54, dockBgEffective: 0xF2F4F8,
        dockRim: 0xFFFFFF, dockRimAlpha: 0.96,
        dockIcon: 0x4E5461, dockIconActive: 0x13151B,
        dockActiveHalo: 0x111827, dockActiveHaloAlpha: 0.10,
        dockActiveHaloEffective: 0xDCDEE3,
        dockActiveHaloRim: 0xFFFFFF, dockActiveHaloRimAlpha: 0.88,
        dockActiveHaloReduceTransparencyBg: 0xE4E7F2,
        dockActiveHaloReduceTransparencyBorder: 0x828894,
        starlightAiOrbFg: 0x463DD4, starlightAiOrbReduceTransparencyFg: 0x463DD4
    )


    private static let airDark = Palette(
        name: "晨雾玻璃",
        bgCanvas: 0x0E131D, bgCanvasGlow: 0x1A2438, bgCanvasTail: 0x0B0F17,
        bgCardEffective: 0x1B202A, bgCardTint: 0xFFFFFF, bgCardAlpha: 0.055,
        bgHeroEffective: 0x202530, bgHeroTint: 0xFFFFFF, bgHeroAlpha: 0.075,
        bgSubtle: 0xFFFFFF, bgSubtleAlpha: 0.045, bgFocusRow: 0xFFFFFF, bgFocusAlpha: 0.08, reduceTransparencyCardBg: 0x171C26,
        heroInkPrimary: 0xF1F5FC, heroInkSecondary: 0xA8B4C8, heroInkMuted: 0x909DB3, heroInkIcon: 0x8B98AE,
        heroDivider: 0xFFFFFF, heroDividerAlpha: 0.10,
        heroStatusUpBg: 0x16302B, heroStatusUpFg: 0x5CE0A6,
        heroMarketUpBg: 0x3B1F27, heroMarketUpFg: 0xFF8E9A,
        heroMarketDownBg: 0x1B2D47, heroMarketDownFg: 0x7CC0FF,
        heroChartUp: 0xFF7B89, heroChartDown: 0x6CB4FF,
        cardHairlineStroke: 0xFFFFFF, cardHairlineAlpha: 0.10,
        cardEditingFocusStroke: 0xA59EFF, cardEditingFocusAlpha: 0.42,
        cardShadow: 0x000000, cardShadowAlpha: 0.18,
        hairlineDivider: 0xFFFFFF, hairlineAlpha: 0.08,
        borderInput: 0x687285,
        inkPrimary: 0xF1F5FC, inkSecondary: 0xA8B4C8, inkMuted: 0x8B98AE, inkPlaceholder: 0x8D9AB0,
        disabledRowTitleFg: 0x808CA1, disabledRowSubtitleFg: 0x737F94, disabledRowIconFg: 0x657186,
        accentSignal: 0xA59EFF, accentSoftBg: 0x272A45,
        btnStrongPrimaryBg: 0x5B52E8, btnStrongPrimaryFg: 0xFFFFFF,
        btnStrongPressedBg: 0x4B42D4, btnStrongPressedFg: 0xFFFFFF,
        btnStrongLoadingBg: 0x2D2E54, btnStrongLoadingFg: 0xEDECFF,
        btnStrongDisabledBg: 0x252B38, btnStrongDisabledFg: 0x8C97AB,
        btnPrimaryBg: 0x2D2E54, btnPrimaryFg: 0xEDECFF,
        btnSecondaryBg: 0x212735, btnSecondaryFg: 0xF1F5FC,
        statusUpBg: 0x16302B, statusUpFg: 0x5CE0A6,
        statusWarnBg: 0x382A18, statusWarnFg: 0xF7BC63,
        statusAlertBg: 0x3A2028, statusAlertFg: 0xFCA5A5,
        marketUpBg: 0x3B1F27, marketUpFg: 0xFF8E9A,
        marketDownBg: 0x1B2D47, marketDownFg: 0x7CC0FF,
        chartTrendUp: 0xFF7B89, chartTrendDown: 0x6CB4FF, chartTrendFlat: 0x9AA6BC,
        chartPercentileLine: 0x738099, chartPercentileLabel: 0xA8B4C8,
        chartEtfLow: 0x54DAA4, chartEtfHigh: 0xF7AD63,
        chartSelectionBand: 0xA59EFF, chartSelectionAlpha: 0.18,
        ringTrack: 0xFFFFFF, ringTrackAlpha: 0.12,
        dockBgTint: 0x283042, dockBgAlpha: 0.44, dockBgEffective: 0x19202D,
        dockRim: 0xFFFFFF, dockRimAlpha: 0.38,
        dockIcon: 0xA4B1C6, dockIconActive: 0xFFFFFF,
        dockActiveHalo: 0xFFFFFF, dockActiveHaloAlpha: 0.19,
        dockActiveHaloEffective: 0x454A55,
        dockActiveHaloRim: 0xFFFFFF, dockActiveHaloRimAlpha: 0.42,
        dockActiveHaloReduceTransparencyBg: 0x31394D,
        dockActiveHaloReduceTransparencyBorder: 0x687285,
        starlightAiOrbFg: 0xFFFFFF, starlightAiOrbReduceTransparencyFg: 0xFFFFFF
    )

    private static let softDark = Palette(
        name: "柔雾静奢",
        bgCanvas: 0x191C22, bgCanvasGlow: 0x191C22, bgCanvasTail: 0x191C22,
        bgCardEffective: 0x21252D, bgCardTint: 0x21252D, bgCardAlpha: 1.0,
        bgHeroEffective: 0x21252D, bgHeroTint: 0x21252D, bgHeroAlpha: 1.0,
        bgSubtle: 0x262B34, bgSubtleAlpha: 1.0, bgFocusRow: 0x262B34, bgFocusAlpha: 1.0, reduceTransparencyCardBg: 0x21252D,
        heroInkPrimary: 0xECEFF4, heroInkSecondary: 0xAEB5C2, heroInkMuted: 0x959DAC, heroInkIcon: 0x959DAC,
        heroDivider: 0xFFFFFF, heroDividerAlpha: 0.10,
        heroStatusUpBg: 0x1E342D, heroStatusUpFg: 0x67DDA7,
        heroMarketUpBg: 0x3B1F27, heroMarketUpFg: 0xFF8E9A,
        heroMarketDownBg: 0x1B2D47, heroMarketDownFg: 0x7CC0FF,
        heroChartUp: 0xFF808E, heroChartDown: 0x74B8FF,
        cardHairlineStroke: 0xFFFFFF, cardHairlineAlpha: 0.08,
        cardEditingFocusStroke: 0xACA6FF, cardEditingFocusAlpha: 0.42,
        cardShadow: 0x000000, cardShadowAlpha: 0.20,
        hairlineDivider: 0xFFFFFF, hairlineAlpha: 0.06,
        borderInput: 0x747B89,
        inkPrimary: 0xECEFF4, inkSecondary: 0xAEB5C2, inkMuted: 0x959DAC, inkPlaceholder: 0x98A0AF,
        disabledRowTitleFg: 0x8890A0, disabledRowSubtitleFg: 0x7B8393, disabledRowIconFg: 0x6E7686,
        accentSignal: 0xACA6FF, accentSoftBg: 0x2D2E48,
        btnStrongPrimaryBg: 0x5B52E8, btnStrongPrimaryFg: 0xFFFFFF,
        btnStrongPressedBg: 0x4B42D4, btnStrongPressedFg: 0xFFFFFF,
        btnStrongLoadingBg: 0x30304F, btnStrongLoadingFg: 0xE6E4FF,
        btnStrongDisabledBg: 0x292E38, btnStrongDisabledFg: 0x919AA9,
        btnPrimaryBg: 0x30304F, btnPrimaryFg: 0xE6E4FF,
        btnSecondaryBg: 0x2B303B, btnSecondaryFg: 0xE4E8F0,
        statusUpBg: 0x1E342D, statusUpFg: 0x67DDA7,
        statusWarnBg: 0x3A2E1D, statusWarnFg: 0xF8C16A,
        statusAlertBg: 0x3C252B, statusAlertFg: 0xFCA5A5,
        marketUpBg: 0x3B1F27, marketUpFg: 0xFF8E9A,
        marketDownBg: 0x1B2D47, marketDownFg: 0x7CC0FF,
        chartTrendUp: 0xFF808E, chartTrendDown: 0x74B8FF, chartTrendFlat: 0x9FA7B5,
        chartPercentileLine: 0x7D8696, chartPercentileLabel: 0xAEB5C2,
        chartEtfLow: 0x5ADCA8, chartEtfHigh: 0xF8B26A,
        chartSelectionBand: 0xACA6FF, chartSelectionAlpha: 0.16,
        ringTrack: 0xFFFFFF, ringTrackAlpha: 0.11,
        dockBgTint: 0x2C3240, dockBgAlpha: 0.44, dockBgEffective: 0x21262F,
        dockRim: 0xFFFFFF, dockRimAlpha: 0.38,
        dockIcon: 0xA4ACB9, dockIconActive: 0xFFFFFF,
        dockActiveHalo: 0xFFFFFF, dockActiveHaloAlpha: 0.18,
        dockActiveHaloEffective: 0x494D54,
        dockActiveHaloRim: 0xFFFFFF, dockActiveHaloRimAlpha: 0.40,
        dockActiveHaloReduceTransparencyBg: 0x31394D,
        dockActiveHaloReduceTransparencyBorder: 0x747B89,
        starlightAiOrbFg: 0xFFFFFF, starlightAiOrbReduceTransparencyFg: 0xFFFFFF
    )

}

// Deliberately outside Workspace and Preferences: this device's appearance never travels with a book.
@Observable final class Appearance {
    static let shared: Appearance = {
        #if DEBUG && targetEnvironment(simulator)
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-ChaoXiScreens"), let i = args.firstIndex(of: "-TestStorage"),
                args.indices.contains(i + 1), let id = UUID(uuidString: args[i + 1])
            {
                return Appearance(key: "test.theme." + id.uuidString)
            }
        #endif
        return Appearance()
    }()

    private let defaults: UserDefaults
    private let key: String
    private(set) var theme: AppTheme

    init(defaults: UserDefaults = .standard, key: String = "layolink.local.theme") {
        self.defaults = defaults
        self.key = key
        let stored = defaults.string(forKey: key)
        let resolved = AppTheme.migrated(from: stored)
        theme = resolved
        if let stored, AppTheme.legacyPresets.contains(stored) {
            defaults.set(resolved.rawValue, forKey: key)
        }
    }

    func select(_ value: AppTheme) {
        defaults.set(value.rawValue, forKey: key)
        theme = value
    }
}

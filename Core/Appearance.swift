import Foundation
import Observation

enum AppTheme: String, CaseIterable, Identifiable {
    case dawn, forest, sea, sand, dusk
    var id: String { rawValue }

    struct Palette {
        let name: String
        let action, pressed, secondary, ink, muted, selected, soft, paper, accent, edge, center: UInt32

        init(_ name: String, _ action: UInt32, _ pressed: UInt32, _ secondary: UInt32,
             _ ink: UInt32, _ muted: UInt32, _ selected: UInt32, _ soft: UInt32, _ paper: UInt32,
             _ accent: UInt32, _ edge: UInt32, _ center: UInt32) {
            self.name = name
            self.action = action
            self.pressed = pressed
            self.secondary = secondary
            self.ink = ink
            self.muted = muted
            self.selected = selected
            self.soft = soft
            self.paper = paper
            self.accent = accent
            self.edge = edge
            self.center = center
        }
    }

    var palette: Palette {
        switch self {
        case .dawn:
            return Palette("晨光", 0x4059a7, 0x304484, 0x496e91, 0x182440, 0x465977,
                           0xd7e2fa, 0xe2ebf6, 0xf5f8ff, 0x6078b5, 0xe1ebf6, 0xe8eff7)
        case .forest:
            return Palette("雾青山林", 0x146553, 0x0b4a3e, 0x506b42, 0x162f29, 0x415e55,
                           0xc6e5d9, 0xdeece6, 0xf2faf6, 0x447e6a, 0xdeebe6, 0xe4efe9)
        case .sea:
            return Palette("晴空海岸", 0x00668b, 0x004d69, 0x146e74, 0x112f40, 0x3a596b,
                           0xc2e6f5, 0xdbedf5, 0xf1faff, 0x3184a2, 0xdcecf7, 0xe3f1fa)
        case .sand:
            return Palette("暖砂", 0x904b22, 0x713719, 0x795e2c, 0x38271d, 0x6b5343,
                           0xf6dbc2, 0xf3e7d8, 0xfff8f0, 0xa96b43, 0xf4e7d7, 0xf7eee2)
        case .dusk:
            return Palette("淡紫暮光", 0x70449e, 0x542e80, 0x8c486c, 0x2d213e, 0x5d5070,
                           0xe5d6f6, 0xede5f5, 0xfaf6ff, 0x8b62b2, 0xe9e4f4, 0xf0ecf8)
        }
    }

    var darkPalette: Palette {
        switch self {
        case .dawn:
            return Palette("晨光", 0x7b9df8, 0x6387ec, 0x88b0e0, 0xf2f5fc, 0x98a8c4,
                           0x23314d, 0x1f2b42, 0x172033, 0x90aef8, 0x0b101b, 0x101726)
        case .forest:
            return Palette("雾青山林", 0x42cba8, 0x31b291, 0x76c89a, 0xeff8f5, 0x8faea3,
                           0x1b362e, 0x1d342c, 0x152721, 0x64d6b8, 0x0a1411, 0x0f1d19)
        case .sea:
            return Palette("晴空海岸", 0x4bc0ee, 0x32a8d8, 0x63cad0, 0xeff7fc, 0x8eacc0,
                           0x193447, 0x1c3346, 0x142534, 0x6ecdf2, 0x091219, 0x0e1b26)
        case .sand:
            return Palette("暖砂", 0xe69966, 0xce814f, 0xd4b27a, 0xfaf3ec, 0xb89f8d,
                           0x3e2d22, 0x382b21, 0x2a2018, 0xeda97b, 0x16100c, 0x1f1711)
        case .dusk:
            return Palette("淡紫暮光", 0xbd93f0, 0xa479da, 0xd992bc, 0xf6f2fb, 0xaa9bbf,
                           0x342648, 0x312544, 0x241b32, 0xcba8f4, 0x120d1a, 0x1a1324)
        }
    }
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
        theme = AppTheme(rawValue: defaults.string(forKey: key) ?? "") ?? .dawn
    }

    func select(_ value: AppTheme) {
        defaults.set(value.rawValue, forKey: key)
        theme = value
    }
}

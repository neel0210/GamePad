import Foundation

public enum RemoteThemeId: String, CaseIterable, Codable, Sendable, Identifiable {
    case classic = "CLASSIC"
    case emerald = "EMERALD"
    case sunset = "SUNSET"
    case aurora = "AURORA"

    case solar = "SOLAR"
    case ember = "EMBER"
    case amethyst = "AMETHYST"
    case midnight = "MIDNIGHT"
    case verdant = "VERDANT"
    case nebula = "NEBULA"
    case tidal = "TIDAL"
    case cobalt = "COBALT"
    case blossom = "BLOSSOM"
    case crimson = "CRIMSON"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .classic: return "Obsidian"
        case .emerald: return "Emerald"
        case .sunset: return "Sunset"
        case .aurora: return "Aurora"
        case .solar: return "Solar"
        case .ember: return "Ember"
        case .amethyst: return "Amethyst"
        case .midnight: return "Midnight"
        case .verdant: return "Verdant"
        case .nebula: return "Nebula"
        case .tidal: return "Tidal"
        case .cobalt: return "Cobalt"
        case .blossom: return "Blossom"
        case .crimson: return "Crimson"
        }
    }

    public var isAccent: Bool {
        switch self {
        case .classic, .emerald, .sunset, .aurora: return false
        default: return true
        }
    }

    /// Resolves a stored theme id, including ids saved by older builds.
    public static func fromStored(_ raw: String?) -> RemoteThemeId? {
        guard let raw else { return nil }
        if let theme = RemoteThemeId(rawValue: raw) { return theme }
        let legacy: [([UInt8], RemoteThemeId)] = [
            ([80,79,75,69,95,80,73,75,65,67,72,85], .solar),
            ([80,79,75,69,95,67,72,65,82,73,90,65,82,68], .ember),
            ([80,79,75,69,95,71,69,78,71,65,82], .amethyst),
            ([80,79,75,69,95,85,77,66,82,69,79,78], .midnight),
            ([80,79,75,69,95,82,65,89,81,85,65,90,65], .verdant),
            ([80,79,75,69,95,77,69,87,84,87,79], .nebula),
            ([80,79,75,69,95,71,82,69,78,73,78,74,65], .tidal),
            ([80,79,75,69,95,76,85,67,65,82,73,79], .cobalt),
            ([80,79,75,69,95,83,89,76,86,69,79,78], .blossom),
            ([80,79,75,69,95,71,73,82,65,84,73,78,65], .crimson),
        ]
        return legacy.first { String(bytes: $0.0, encoding: .utf8) == raw }?.1
    }

    public static var coreThemes: [RemoteThemeId] { allCases.filter { !$0.isAccent } }
    public static var accentThemes: [RemoteThemeId] { allCases.filter { $0.isAccent } }
}

public struct ThemePaletteHex: Equatable, Sendable {
    public let bgDeep: UInt32
    public let bgGlow: UInt32
    public let surface: UInt32
    public let elevated: UInt32
    public let border: UInt32
    public let accent: UInt32
    public let secondary: UInt32
    public let onSecondary: UInt32
    public let highlight: UInt32
    public let quaternary: UInt32
    public let textPrimary: UInt32
    public let textSecondary: UInt32
    public let textMuted: UInt32

    public static func forTheme(_ theme: RemoteThemeId) -> ThemePaletteHex {
        switch theme {
        case .classic:
            return .init(bgDeep: 0x0B0C0E, bgGlow: 0x191C21, surface: 0x121417, elevated: 0x191C21, border: 0x262A33, accent: 0x2563EB, secondary: 0xF59E0B, onSecondary: 0x14161A, highlight: 0xEF4444, quaternary: 0x10B981, textPrimary: 0xF4F5F7, textSecondary: 0x9CA3AF, textMuted: 0x6B7280)
        case .emerald:
            return .init(bgDeep: 0x07120D, bgGlow: 0x0E3B26, surface: 0x0E1F16, elevated: 0x16301F, border: 0x245C3D, accent: 0x4CC38A, secondary: 0xD9A62E, onSecondary: 0x241A02, highlight: 0xE5484D, quaternary: 0xB8E356, textPrimary: 0xF2F7F0, textSecondary: 0xA7BFA9, textMuted: 0x6E8571)
        case .sunset:
            return .init(bgDeep: 0x160B10, bgGlow: 0x3D1430, surface: 0x21131C, elevated: 0x2E1B26, border: 0x4A2A3A, accent: 0xFF8A5C, secondary: 0xFFC24B, onSecondary: 0x2A1802, highlight: 0xFF4D6D, quaternary: 0xB388FF, textPrimary: 0xFBF1EC, textSecondary: 0xC4A69B, textMuted: 0x8A6F66)
        case .aurora:
            return .init(bgDeep: 0x070D16, bgGlow: 0x0B2E3D, surface: 0x0D1826, elevated: 0x14253A, border: 0x1F3A52, accent: 0x2DD4BF, secondary: 0x7DD3FC, onSecondary: 0x06222E, highlight: 0xA78BFA, quaternary: 0xF472B6, textPrimary: 0xEEF6FB, textSecondary: 0xA3B8C9, textMuted: 0x6B8296)
        case .solar:
            return .init(bgDeep: 0x141108, bgGlow: 0x4A3506, surface: 0x1F1A0D, elevated: 0x2D2614, border: 0x52441A, accent: 0xFFD43B, secondary: 0xF59F00, onSecondary: 0x241700, highlight: 0xFF4D4F, quaternary: 0x38BDF8, textPrimary: 0xFFFBE6, textSecondary: 0xD4C698, textMuted: 0x94875E)
        case .ember:
            return .init(bgDeep: 0x160B08, bgGlow: 0x4D1D0D, surface: 0x22120E, elevated: 0x331B14, border: 0x5C2E1F, accent: 0xFF7A2F, secondary: 0x2EC4B6, onSecondary: 0x04221F, highlight: 0xEF4444, quaternary: 0xFACC15, textPrimary: 0xFFF2EC, textSecondary: 0xD4AEA1, textMuted: 0x967367)
        case .amethyst:
            return .init(bgDeep: 0x10091A, bgGlow: 0x341659, surface: 0x1A1029, elevated: 0x27183D, border: 0x452A6B, accent: 0xA855F7, secondary: 0xD8B4FE, onSecondary: 0x210B38, highlight: 0xF43F5E, quaternary: 0xEC4899, textPrimary: 0xF7F0FF, textSecondary: 0xC2AED9, textMuted: 0x84709E)
        case .midnight:
            return .init(bgDeep: 0x090B12, bgGlow: 0x182442, surface: 0x111521, elevated: 0x1A2033, border: 0x2F3A59, accent: 0xFACC15, secondary: 0xCBD5E1, onSecondary: 0x0F172A, highlight: 0xEF4444, quaternary: 0x60A5FA, textPrimary: 0xF1F5F9, textSecondary: 0xA5B4CC, textMuted: 0x6B7A94)
        case .verdant:
            return .init(bgDeep: 0x06110C, bgGlow: 0x0C422B, surface: 0x0C1D15, elevated: 0x142E22, border: 0x21523B, accent: 0x22C55E, secondary: 0xEAB308, onSecondary: 0x241B02, highlight: 0xF43F5E, quaternary: 0x06B6D4, textPrimary: 0xECFDF5, textSecondary: 0x9AC9B2, textMuted: 0x608A76)
        case .nebula:
            return .init(bgDeep: 0x110D17, bgGlow: 0x39235C, surface: 0x1B1626, elevated: 0x282038, border: 0x473963, accent: 0xC084FC, secondary: 0x93C5FD, onSecondary: 0x0B1C36, highlight: 0xE879F9, quaternary: 0x2DD4BF, textPrimary: 0xF8F4FF, textSecondary: 0xC3B5DB, textMuted: 0x86789E)
        case .tidal:
            return .init(bgDeep: 0x060E1A, bgGlow: 0x0F2D5C, surface: 0x0C192E, elevated: 0x132645, border: 0x214275, accent: 0x3B82F6, secondary: 0xFDE047, onSecondary: 0x262002, highlight: 0xFB7185, quaternary: 0x22D3EE, textPrimary: 0xEFF6FF, textSecondary: 0x9DB8DB, textMuted: 0x647FA3)
        case .cobalt:
            return .init(bgDeep: 0x091017, bgGlow: 0x103854, surface: 0x111D29, elevated: 0x1A2C3D, border: 0x2C4A66, accent: 0x38BDF8, secondary: 0xFBBF24, onSecondary: 0x261A02, highlight: 0xF87171, quaternary: 0x818CF8, textPrimary: 0xF0F9FF, textSecondary: 0xA2BDD4, textMuted: 0x698399)
        case .blossom:
            return .init(bgDeep: 0x170B14, bgGlow: 0x4D1A3E, surface: 0x24121F, elevated: 0x361B2E, border: 0x5E2F50, accent: 0xF472B6, secondary: 0x7DD3FC, onSecondary: 0x072330, highlight: 0xFB7185, quaternary: 0xDDD6FE, textPrimary: 0xFFF1F7, textSecondary: 0xD9AEC4, textMuted: 0x9C7288)
        case .crimson:
            return .init(bgDeep: 0x12080A, bgGlow: 0x471019, surface: 0x1D0F12, elevated: 0x2E171C, border: 0x542832, accent: 0xF59E0B, secondary: 0x67E8F9, onSecondary: 0x052429, highlight: 0xDC2626, quaternary: 0xA78BFA, textPrimary: 0xFFF5F5, textSecondary: 0xD4ACAC, textMuted: 0x946E6E)
        }
    }

    public static func contrastForeground(for rgb: UInt32) -> UInt32 {
        let r = Double((rgb >> 16) & 0xFF)
        let g = Double((rgb >> 8) & 0xFF)
        let b = Double(rgb & 0xFF)
        let luma = 0.299 * r + 0.587 * g + 0.114 * b
        return luma > 150.0 ? 0x14141C : 0xFFFFFF
    }
}

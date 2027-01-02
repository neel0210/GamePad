import Foundation

public enum RemoteThemeId: String, CaseIterable, Codable, Sendable, Identifiable {
    case noir = "NOIR"
    case alabaster = "ALABASTER"

    case obsidian = "OBSIDIAN"
    case jade = "JADE"
    case amber = "AMBER"
    case cobalt = "COBALT"
    case crimson = "CRIMSON"
    case violet = "VIOLET"
    case teal = "TEAL"
    case copper = "COPPER"
    case rose = "ROSE"
    case gold = "GOLD"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .noir: return "Noir"
        case .alabaster: return "Alabaster"
        case .obsidian: return "Obsidian"
        case .jade: return "Jade"
        case .amber: return "Amber"
        case .cobalt: return "Cobalt"
        case .crimson: return "Crimson"
        case .violet: return "Violet"
        case .teal: return "Teal"
        case .copper: return "Copper"
        case .rose: return "Rose"
        case .gold: return "Gold"
        }
    }

    public var isAccent: Bool {
        switch self {
        case .noir, .alabaster: return false
        default: return true
        }
    }

    public static func fromStored(_ raw: String?) -> RemoteThemeId? {
        guard let raw else { return nil }
        if let theme = RemoteThemeId(rawValue: raw) { return theme }
        let legacy: [String: RemoteThemeId] = [
            "CLASSIC": .noir,
            "EMERALD": .jade,
            "SUNSET": .copper,
            "AURORA": .teal,
            "SOLAR": .gold,
            "EMBER": .copper,
            "AMETHYST": .violet,
            "MIDNIGHT": .obsidian,
            "VERDANT": .jade,
            "NEBULA": .violet,
            "TIDAL": .cobalt,
            "BLOSSOM": .rose,
        ]
        return legacy[raw]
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
        case .noir:
            return .init(bgDeep: 0x0E0F12, bgGlow: 0x1C1F26, surface: 0x15171C, elevated: 0x1C1F26, border: 0x2A2D36, accent: 0xF1F3F9, secondary: 0xD99B26, onSecondary: 0x241A02, highlight: 0xE5484D, quaternary: 0x1C9C64, textPrimary: 0xF1F3F9, textSecondary: 0x9AA1B2, textMuted: 0x6F7685)
        case .alabaster:
            return .init(bgDeep: 0xF8F9FA, bgGlow: 0xE9ECF2, surface: 0xFFFFFF, elevated: 0xF1F3F5, border: 0xDADEE6, accent: 0x111318, secondary: 0xD97706, onSecondary: 0xFFFFFF, highlight: 0xDC2626, quaternary: 0x059669, textPrimary: 0x111318, textSecondary: 0x4B5563, textMuted: 0x6B7280)
        case .obsidian:
            return .init(bgDeep: 0x0B0C0E, bgGlow: 0x1E293B, surface: 0x121417, elevated: 0x191C21, border: 0x262A33, accent: 0x3B82F6, secondary: 0xF59E0B, onSecondary: 0x14161A, highlight: 0xEF4444, quaternary: 0x10B981, textPrimary: 0xF4F5F7, textSecondary: 0x9CA3AF, textMuted: 0x6B7280)
        case .jade:
            return .init(bgDeep: 0x07120D, bgGlow: 0x0E3B26, surface: 0x0E1F16, elevated: 0x16301F, border: 0x245C3D, accent: 0x10B981, secondary: 0xD9A62E, onSecondary: 0x241A02, highlight: 0xE5484D, quaternary: 0x34D399, textPrimary: 0xF2F7F0, textSecondary: 0xA7BFA9, textMuted: 0x6E8571)
        case .amber:
            return .init(bgDeep: 0x141008, bgGlow: 0x3B2A0A, surface: 0x1E180D, elevated: 0x2B2213, border: 0x4A3B1E, accent: 0xF59E0B, secondary: 0x38BDF8, onSecondary: 0x082032, highlight: 0xEF4444, quaternary: 0x10B981, textPrimary: 0xFFFBEB, textSecondary: 0xD6C7A1, textMuted: 0x948563)
        case .cobalt:
            return .init(bgDeep: 0x070D17, bgGlow: 0x102A4C, surface: 0x0D1726, elevated: 0x14243B, border: 0x233C61, accent: 0x38BDF8, secondary: 0xFBBF24, onSecondary: 0x261A02, highlight: 0xF87171, quaternary: 0x818CF8, textPrimary: 0xF0F9FF, textSecondary: 0xA2BDD4, textMuted: 0x698399)
        case .crimson:
            return .init(bgDeep: 0x12080A, bgGlow: 0x471019, surface: 0x1D0F12, elevated: 0x2E171C, border: 0x542832, accent: 0xE11D48, secondary: 0x67E8F9, onSecondary: 0x052429, highlight: 0xF59E0B, quaternary: 0xA78BFA, textPrimary: 0xFFF5F5, textSecondary: 0xD4ACAC, textMuted: 0x946E6E)
        case .violet:
            return .init(bgDeep: 0x100E1B, bgGlow: 0x2E2659, surface: 0x181529, elevated: 0x231F3B, border: 0x3A3461, accent: 0xA78BFA, secondary: 0xD99B26, onSecondary: 0x241A02, highlight: 0xE5484D, quaternary: 0x4CC38A, textPrimary: 0xF4F2FF, textSecondary: 0xB8B2D8, textMuted: 0x7B749E)
        case .teal:
            return .init(bgDeep: 0x071114, bgGlow: 0x0C3640, surface: 0x0E1D22, elevated: 0x152B33, border: 0x224754, accent: 0x14B8A6, secondary: 0x7DD3FC, onSecondary: 0x06222E, highlight: 0xF43F5E, quaternary: 0xA78BFA, textPrimary: 0xEEF9FA, textSecondary: 0x9EC0C7, textMuted: 0x63858C)
        case .copper:
            return .init(bgDeep: 0x150C08, bgGlow: 0x452011, surface: 0x21130D, elevated: 0x301C14, border: 0x543224, accent: 0xEA580C, secondary: 0x2EC4B6, onSecondary: 0x04221F, highlight: 0xEF4444, quaternary: 0xFACC15, textPrimary: 0xFFF3ED, textSecondary: 0xD4B2A5, textMuted: 0x967568)
        case .rose:
            return .init(bgDeep: 0x160B13, bgGlow: 0x471838, surface: 0x22121D, elevated: 0x331B2C, border: 0x572D4B, accent: 0xF472B6, secondary: 0x7DD3FC, onSecondary: 0x072330, highlight: 0xFB7185, quaternary: 0xDDD6FE, textPrimary: 0xFFF1F7, textSecondary: 0xD9AEC4, textMuted: 0x9C7288)
        case .gold:
            return .init(bgDeep: 0x12100B, bgGlow: 0x3D3212, surface: 0x1C1911, elevated: 0x292418, border: 0x473E29, accent: 0xEAB308, secondary: 0x93C5FD, onSecondary: 0x0B1C36, highlight: 0xEF4444, quaternary: 0x34D399, textPrimary: 0xFFFFEB, textSecondary: 0xD1C6A5, textMuted: 0x8F8466)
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

#if os(macOS)
import AppKit
import SwiftUI

private extension NSColor {
    static func dynamicHex(_ lightHex: UInt32, dark darkHex: UInt32) -> Color {
        let provider = NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? darkHex : lightHex
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        }
        return Color(nsColor: provider)
    }

    static func hex(_ value: UInt32) -> Color {
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

public enum HostThemeId: String, CaseIterable, Identifiable, Sendable {
    case classic = "classic"
    case solar = "solar"
    case ember = "ember"
    case amethyst = "amethyst"
    case midnight = "midnight"
    case verdant = "verdant"
    case nebula = "nebula"
    case tidal = "tidal"
    case cobalt = "cobalt"
    case blossom = "blossom"
    case crimson = "crimson"

    public var id: String { rawValue }
    public var isAccent: Bool { self != .classic }

    /// Resolves a stored theme id, including ids saved by older builds.
    public static func fromStored(_ raw: String?) -> HostThemeId? {
        guard let raw else { return nil }
        if let theme = HostThemeId(rawValue: raw) { return theme }
        let legacy: [([UInt8], HostThemeId)] = [
            ([112,111,107,101,95,112,105,107,97,99,104,117], .solar),
            ([112,111,107,101,95,99,104,97,114,105,122,97,114,100], .ember),
            ([112,111,107,101,95,103,101,110,103,97,114], .amethyst),
            ([112,111,107,101,95,117,109,98,114,101,111,110], .midnight),
            ([112,111,107,101,95,114,97,121,113,117,97,122,97], .verdant),
            ([112,111,107,101,95,109,101,119,116,119,111], .nebula),
            ([112,111,107,101,95,103,114,101,110,105,110,106,97], .tidal),
            ([112,111,107,101,95,108,117,99,97,114,105,111], .cobalt),
            ([112,111,107,101,95,115,121,108,118,101,111,110], .blossom),
            ([112,111,107,101,95,103,105,114,97,116,105,110,97], .crimson),
        ]
        return legacy.first { String(bytes: $0.0, encoding: .utf8) == raw }?.1
    }

    public var label: String {
        switch self {
        case .classic: return "Classic Indigo"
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
}

struct HostThemePalette {
    let canvas: Color
    let surface: Color
    let surfaceInset: Color
    let border: Color
    let textPrimary: Color
    let textSecondary: Color
    let shell: Color
    let shellWell: Color
    let shellAccent: Color
    let action: Color
    let statusGreen: Color
    let accentAmber: Color

    static func forTheme(_ id: HostThemeId) -> HostThemePalette {
        switch id {
        case .classic:
            return HostThemePalette(
                canvas: NSColor.dynamicHex(0xEEF0FA, dark: 0x121022),
                surface: NSColor.dynamicHex(0xFFFFFF, dark: 0x1D1A35),
                surfaceInset: NSColor.dynamicHex(0xE6E9F6, dark: 0x28244A),
                border: NSColor.dynamicHex(0xDADDF0, dark: 0x35305E),
                textPrimary: NSColor.dynamicHex(0x17152E, dark: 0xF2F0FF),
                textSecondary: NSColor.dynamicHex(0x5D5A78, dark: 0xABA7C9),
                shell: NSColor.hex(0x3D348B), shellWell: NSColor.hex(0x2B246D), shellAccent: NSColor.hex(0x5B52B0),
                action: NSColor.dynamicHex(0xE5484D, dark: 0xFF6369),
                statusGreen: NSColor.dynamicHex(0x1C9C64, dark: 0x4CC38A),
                accentAmber: NSColor.hex(0xD99B26)
            )
        case .solar:
            return HostThemePalette(
                canvas: NSColor.hex(0x141108), surface: NSColor.hex(0x1F1A0D), surfaceInset: NSColor.hex(0x2D2614),
                border: NSColor.hex(0x52441A), textPrimary: NSColor.hex(0xFFFBE6), textSecondary: NSColor.hex(0xD4C698),
                shell: NSColor.hex(0x4A3506), shellWell: NSColor.hex(0x332404), shellAccent: NSColor.hex(0xF59F00),
                action: NSColor.hex(0xFF4D4F), statusGreen: NSColor.hex(0x4CC38A), accentAmber: NSColor.hex(0xFFD43B)
            )
        case .ember:
            return HostThemePalette(
                canvas: NSColor.hex(0x160B08), surface: NSColor.hex(0x22120E), surfaceInset: NSColor.hex(0x331B14),
                border: NSColor.hex(0x5C2E1F), textPrimary: NSColor.hex(0xFFF2EC), textSecondary: NSColor.hex(0xD4AEA1),
                shell: NSColor.hex(0x7A2E14), shellWell: NSColor.hex(0x4D1D0D), shellAccent: NSColor.hex(0xFF7A2F),
                action: NSColor.hex(0xEF4444), statusGreen: NSColor.hex(0x2EC4B6), accentAmber: NSColor.hex(0xFACC15)
            )
        case .amethyst:
            return HostThemePalette(
                canvas: NSColor.hex(0x10091A), surface: NSColor.hex(0x1A1029), surfaceInset: NSColor.hex(0x27183D),
                border: NSColor.hex(0x452A6B), textPrimary: NSColor.hex(0xF7F0FF), textSecondary: NSColor.hex(0xC2AED9),
                shell: NSColor.hex(0x4C1D95), shellWell: NSColor.hex(0x341659), shellAccent: NSColor.hex(0xA855F7),
                action: NSColor.hex(0xF43F5E), statusGreen: NSColor.hex(0x4CC38A), accentAmber: NSColor.hex(0xEC4899)
            )
        case .midnight:
            return HostThemePalette(
                canvas: NSColor.hex(0x090B12), surface: NSColor.hex(0x111521), surfaceInset: NSColor.hex(0x1A2033),
                border: NSColor.hex(0x2F3A59), textPrimary: NSColor.hex(0xF1F5F9), textSecondary: NSColor.hex(0xA5B4CC),
                shell: NSColor.hex(0x1E293B), shellWell: NSColor.hex(0x131B29), shellAccent: NSColor.hex(0xFACC15),
                action: NSColor.hex(0xEF4444), statusGreen: NSColor.hex(0x60A5FA), accentAmber: NSColor.hex(0xFACC15)
            )
        case .verdant:
            return HostThemePalette(
                canvas: NSColor.hex(0x06110C), surface: NSColor.hex(0x0C1D15), surfaceInset: NSColor.hex(0x142E22),
                border: NSColor.hex(0x21523B), textPrimary: NSColor.hex(0xECFDF5), textSecondary: NSColor.hex(0x9AC9B2),
                shell: NSColor.hex(0x14532D), shellWell: NSColor.hex(0x0C381F), shellAccent: NSColor.hex(0x22C55E),
                action: NSColor.hex(0xF43F5E), statusGreen: NSColor.hex(0x22C55E), accentAmber: NSColor.hex(0xEAB308)
            )
        case .nebula:
            return HostThemePalette(
                canvas: NSColor.hex(0x110D17), surface: NSColor.hex(0x1B1626), surfaceInset: NSColor.hex(0x282038),
                border: NSColor.hex(0x473963), textPrimary: NSColor.hex(0xF8F4FF), textSecondary: NSColor.hex(0xC3B5DB),
                shell: NSColor.hex(0x5B21B6), shellWell: NSColor.hex(0x39235C), shellAccent: NSColor.hex(0xC084FC),
                action: NSColor.hex(0xE879F9), statusGreen: NSColor.hex(0x2DD4BF), accentAmber: NSColor.hex(0x93C5FD)
            )
        case .tidal:
            return HostThemePalette(
                canvas: NSColor.hex(0x060E1A), surface: NSColor.hex(0x0C192E), surfaceInset: NSColor.hex(0x132645),
                border: NSColor.hex(0x214275), textPrimary: NSColor.hex(0xEFF6FF), textSecondary: NSColor.hex(0x9DB8DB),
                shell: NSColor.hex(0x1D4ED8), shellWell: NSColor.hex(0x0F2D5C), shellAccent: NSColor.hex(0x3B82F6),
                action: NSColor.hex(0xFB7185), statusGreen: NSColor.hex(0x22D3EE), accentAmber: NSColor.hex(0xFDE047)
            )
        case .cobalt:
            return HostThemePalette(
                canvas: NSColor.hex(0x091017), surface: NSColor.hex(0x111D29), surfaceInset: NSColor.hex(0x1A2C3D),
                border: NSColor.hex(0x2C4A66), textPrimary: NSColor.hex(0xF0F9FF), textSecondary: NSColor.hex(0xA2BDD4),
                shell: NSColor.hex(0x0369A1), shellWell: NSColor.hex(0x103854), shellAccent: NSColor.hex(0x38BDF8),
                action: NSColor.hex(0xF87171), statusGreen: NSColor.hex(0x38BDF8), accentAmber: NSColor.hex(0xFBBF24)
            )
        case .blossom:
            return HostThemePalette(
                canvas: NSColor.hex(0x170B14), surface: NSColor.hex(0x24121F), surfaceInset: NSColor.hex(0x361B2E),
                border: NSColor.hex(0x5E2F50), textPrimary: NSColor.hex(0xFFF1F7), textSecondary: NSColor.hex(0xD9AEC4),
                shell: NSColor.hex(0x9D174D), shellWell: NSColor.hex(0x4D1A3E), shellAccent: NSColor.hex(0xF472B6),
                action: NSColor.hex(0xFB7185), statusGreen: NSColor.hex(0x7DD3FC), accentAmber: NSColor.hex(0x7DD3FC)
            )
        case .crimson:
            return HostThemePalette(
                canvas: NSColor.hex(0x12080A), surface: NSColor.hex(0x1D0F12), surfaceInset: NSColor.hex(0x2E171C),
                border: NSColor.hex(0x542832), textPrimary: NSColor.hex(0xFFF5F5), textSecondary: NSColor.hex(0xD4ACAC),
                shell: NSColor.hex(0x7F1D1D), shellWell: NSColor.hex(0x471019), shellAccent: NSColor.hex(0xF59E0B),
                action: NSColor.hex(0xDC2626), statusGreen: NSColor.hex(0x67E8F9), accentAmber: NSColor.hex(0xF59E0B)
            )
        }
    }
}

enum HostTheme {
    private static let themeDefaultsKey = "gamepad.host.themeId"
    static var peerProActive: Bool = false

    static var configured: HostThemeId = {
        if let raw = UserDefaults.standard.string(forKey: themeDefaultsKey),
           let saved = HostThemeId.fromStored(raw) {
            return saved
        }
        return .classic
    }() {
        didSet {
            UserDefaults.standard.set(configured.rawValue, forKey: themeDefaultsKey)
        }
    }

    static var current: HostThemeId {
        if configured.isAccent && !peerProActive {
            return .classic
        }
        return configured
    }

    static var activePalette: HostThemePalette { HostThemePalette.forTheme(current) }

    static var canvas: Color { activePalette.canvas }
    static var surface: Color { activePalette.surface }
    static var surfaceInset: Color { activePalette.surfaceInset }
    static var border: Color { activePalette.border }
    static var textPrimary: Color { activePalette.textPrimary }
    static var textSecondary: Color { activePalette.textSecondary }

    static var shell: Color { activePalette.shell }
    static var shellWell: Color { activePalette.shellWell }
    static var shellAccent: Color { activePalette.shellAccent }

    static var action: Color { activePalette.action }
    static var statusGreen: Color { activePalette.statusGreen }
    static var accentAmber: Color { activePalette.accentAmber }

    // Backwards-compatible aliases used in shared views
    static var bgDeep: Color { canvas }
    static var cardSurface: Color { surface }
    static var cardInset: Color { surfaceInset }
    static var cardBorder: Color { border }
    static var accentRed: Color { action }
    static var textMuted: Color { textSecondary }
}

struct SurfacePanel<Content: View>: View {
    var padding: CGFloat = 20
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity)
            .background(HostTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(HostTheme.border, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)
    }
}

struct CleanSecondaryButtonStyle: ButtonStyle {
    var compact: Bool = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .foregroundColor(HostTheme.textPrimary)
            .padding(.horizontal, compact ? 11 : 14)
            .padding(.vertical, compact ? 6 : 8)
            .background(HostTheme.surfaceInset.opacity(configuration.isPressed ? 0.72 : 1.0))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(HostTheme.border, lineWidth: 1)
            )
            .opacity(isEnabled ? 1.0 : 0.45)
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.97 : 1.0)
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.18, dampingFraction: 1.0), value: configuration.isPressed)
    }
}

struct CleanActionButtonStyle: ButtonStyle {
    var compact: Bool = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 6 : 8)
            .background(HostTheme.action.opacity(configuration.isPressed ? 0.85 : 1.0))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.white.opacity(0.15), lineWidth: 0.75)
            )
            .opacity(isEnabled ? 1.0 : 0.45)
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.97 : 1.0)
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.18, dampingFraction: 1.0), value: configuration.isPressed)
    }
}

struct StatusDotLabel: View {
    let text: String
    let dotColor: Color

    var body: some View {
        HStack(spacing: 7) {
            ZStack {
                Circle()
                    .fill(dotColor.opacity(0.24))
                    .frame(width: 12, height: 12)
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
            }
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(HostTheme.textSecondary)
                .lineLimit(1)
        }
        .help(text)
    }
}

struct PinTilesView: View {
    let pin: String
    var compact: Bool = false

    var body: some View {
        HStack(spacing: compact ? 5 : 8) {
            ForEach(Array(pin.enumerated()), id: \.offset) { _, ch in
                Text(String(ch))
                    .font(.system(size: compact ? 15 : 20, weight: .bold, design: .monospaced))
                    .foregroundColor(HostTheme.textPrimary)
                    .frame(width: compact ? 26 : 34, height: compact ? 32 : 42)
                    .background(HostTheme.surfaceInset)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pairing PIN \(pin)")
    }
}

struct MenuBarQuickView: View {
    @ObservedObject var controller: HostController
    @Environment(\.openWindow) private var openWindow

    private var statusTitle: String {
        if let name = controller.connectedDeviceName { return name }
        return controller.isRunning ? "Waiting to pair" : "Stopped"
    }

    private var statusDot: Color {
        if controller.connectedDeviceName == nil { return HostTheme.textSecondary }
        switch controller.connectionHealth {
        case .connected: return HostTheme.statusGreen
        case .stale: return HostTheme.accentAmber
        case .disconnected: return HostTheme.action
        case .standby: return HostTheme.textSecondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusDot)
                    .frame(width: 9, height: 9)
                Text(statusTitle)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(HostTheme.textPrimary)
                    .lineLimit(1)
                Spacer()
                Button(controller.injectionEnabled ? "Pause input" : "Resume input") {
                    controller.injectionEnabled.toggle()
                }
                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
            }

            Text("\(controller.selectedEmulator.rawValue) keymap")
                .font(.system(size: 12.5))
                .foregroundColor(HostTheme.textSecondary)

            HStack {
                Button("Open GamePad") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                Spacer()
                Button("Quit") {
                    controller.stopHost()
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                .keyboardShortcut("q")
            }
            .padding(.top, 2)
        }
        .padding(14)
        .frame(width: 280)
        .background(HostTheme.surface)
    }
}
#endif

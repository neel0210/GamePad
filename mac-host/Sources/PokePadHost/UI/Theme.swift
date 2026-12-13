import AppKit
import SwiftUI

enum HostTab: String, CaseIterable, Identifiable {
    case play = "Play"
    case controls = "Controls"
    case library = "Library"
    case devices = "Devices"

    var id: String { rawValue }
}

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

enum PokeTheme {
    static let canvas = NSColor.dynamicHex(0xEEF0FA, dark: 0x121022)
    static let surface = NSColor.dynamicHex(0xFFFFFF, dark: 0x1D1A35)
    static let surfaceInset = NSColor.dynamicHex(0xE6E9F6, dark: 0x28244A)
    static let border = NSColor.dynamicHex(0xDADDF0, dark: 0x35305E)
    static let textPrimary = NSColor.dynamicHex(0x17152E, dark: 0xF2F0FF)
    static let textSecondary = NSColor.dynamicHex(0x5D5A78, dark: 0xABA7C9)

    static let shell = NSColor.hex(0x3D348B)
    static let shellWell = NSColor.hex(0x2B246D)
    static let shellAccent = NSColor.hex(0x5B52B0)
    static let shellCard = NSColor.hex(0x312978)

    static let action = NSColor.dynamicHex(0xE5484D, dark: 0xFF6369)
    static let statusGreen = NSColor.dynamicHex(0x1C9C64, dark: 0x4CC38A)
    static let pokeAmber = NSColor.hex(0xD99B26)

    // Aliases kept for shared views
    static let bgDeep = canvas
    static let cardSurface = surface
    static let cardInset = surfaceInset
    static let cardBorder = border
    static let pokeRed = action
    static let textMuted = textSecondary
}

struct SurfacePanel<Content: View>: View {
    var padding: CGFloat = 24
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity)
            .background(PokeTheme.surface)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(PokeTheme.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct CleanSecondaryButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .foregroundColor(PokeTheme.textPrimary)
            .padding(.horizontal, compact ? 12 : 14)
            .padding(.vertical, compact ? 6 : 8)
            .background(PokeTheme.surface.opacity(configuration.isPressed ? 0.75 : 1.0))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(PokeTheme.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct CleanActionButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 6 : 8)
            .background(PokeTheme.action.opacity(configuration.isPressed ? 0.85 : 1.0))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct SidebarNavView: View {
    @ObservedObject var controller: HostController
    @Binding var selectedTab: HostTab

    private var statusTitle: String {
        if let name = controller.connectedDeviceName { return name }
        return "No phone yet"
    }

    private var statusSubtitle: String {
        if controller.connectedDeviceName != nil {
            return controller.injectionEnabled ? "Input on" : "Input paused"
        }
        return controller.isRunning ? "Waiting to pair" : "Host stopped"
    }

    private var dotColor: Color {
        if controller.connectedDeviceName != nil {
            switch controller.connectionHealth {
            case .connected: return .white
            case .stale: return PokeTheme.pokeAmber
            case .disconnected: return PokeTheme.action
            case .standby: return .white.opacity(0.7)
            }
        }
        return .white.opacity(0.9)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Spacer().frame(height: 28)

            ForEach(HostTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    selectedTab = tab
                } label: {
                    HStack {
                        Text(tab.rawValue)
                            .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                            .foregroundColor(isSelected ? PokeTheme.shell : .white.opacity(0.92))
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(isSelected ? Color.white : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Spacer()

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 8, height: 8)
                    Text(statusTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                }
                Text(statusSubtitle)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.82))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PokeTheme.shellCard)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
        .frame(width: 196)
        .frame(maxHeight: .infinity)
        .background(PokeTheme.shell.ignoresSafeArea())
    }
}

struct StatusDotLabel: View {
    let text: String
    let dotColor: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 12))
                .foregroundColor(PokeTheme.textSecondary)
                .lineLimit(1)
        }
    }
}

struct PinTilesView: View {
    let pin: String

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(pin.enumerated()), id: \.offset) { _, ch in
                Text(String(ch))
                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                    .foregroundColor(PokeTheme.textPrimary)
                    .frame(width: 34, height: 42)
                    .background(PokeTheme.surfaceInset)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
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
        if controller.connectedDeviceName == nil { return PokeTheme.textSecondary }
        switch controller.connectionHealth {
        case .connected: return PokeTheme.textPrimary
        case .stale: return PokeTheme.pokeAmber
        case .disconnected: return PokeTheme.action
        case .standby: return PokeTheme.textSecondary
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
                    .foregroundColor(PokeTheme.textPrimary)
                    .lineLimit(1)
                Spacer()
                Button(controller.injectionEnabled ? "Pause input" : "Resume input") {
                    controller.injectionEnabled.toggle()
                }
                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
            }

            Text("\(controller.selectedEmulator.rawValue) keymap")
                .font(.system(size: 12.5))
                .foregroundColor(PokeTheme.textSecondary)

            HStack {
                Button("Open PokePad") {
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
        .background(PokeTheme.surface)
    }
}

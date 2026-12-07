import AppKit
import SwiftUI

enum HostTab: String, CaseIterable {
    case dashboard = "Dashboard"
    case settings = "Settings"
    case launcher = "Emulators"
}

private enum PokeTheme {
    static let bgDeep = Color(red: 11/255, green: 14/255, blue: 20/255)
    static let cardSurface = Color(red: 19/255, green: 24/255, blue: 34/255)
    static let cardInset = Color(red: 13/255, green: 17/255, blue: 25/255)
    static let cardBorder = Color(red: 35/255, green: 43/255, blue: 59/255)
    static let pokeRed = Color(red: 239/255, green: 83/255, blue: 80/255)
    static let pokeGold = Color(red: 255/255, green: 202/255, blue: 40/255)
    static let statusGreen = Color(red: 52/255, green: 211/255, blue: 153/255)
    static let textPrimary = Color(red: 241/255, green: 245/255, blue: 249/255)
    static let textMuted = Color(red: 139/255, green: 149/255, blue: 170/255)
}

private let dpadButtons: [(UInt32, String)] = [(11, "UP"), (12, "DN"), (13, "LT"), (14, "RT")]
private let faceButtons: [(UInt32, String)] = [(0, "A"), (1, "B"), (2, "X"), (3, "Y")]
private let shoulderButtons: [(UInt32, String)] = [(4, "L"), (5, "R"), (6, "ZL"), (7, "ZR")]
private let systemButtons: [(UInt32, String)] = [(8, "START"), (9, "SELECT"), (17, "SAVE"), (18, "LOAD"), (19, "SHOT")]

private let buttonLabels: [(UInt32, String)] = [
    (0, "A"), (1, "B"), (2, "X"), (3, "Y"),
    (4, "L"), (5, "R"), (6, "ZL"), (7, "ZR"),
    (8, "START"), (9, "SELECT"),
    (11, "UP"), (12, "DOWN"), (13, "LEFT"), (14, "RIGHT"),
    (17, "SAVE"), (18, "LOAD"), (19, "SHOT"),
]

@main
struct PokePadHostApp: App {
    @StateObject private var controller = HostController()
    @State private var selectedTab: HostTab = .dashboard

    var body: some Scene {
        Window("PokePad Host", id: "main") {
            MainHostWindowView(controller: controller, selectedTab: $selectedTab)
                .frame(minWidth: 480, minHeight: 400)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 900, height: 640)

        MenuBarExtra(
            "PokePad Host",
            systemImage: controller.isRemoteControlActive
                ? "dot.radiowaves.left.and.right"
                : (controller.isRunning ? "gamecontroller.fill" : "gamecontroller")
        ) {
            MenuBarQuickView(controller: controller)
                .frame(width: 340)
                .preferredColorScheme(.dark)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MainHostWindowView: View {
    @ObservedObject var controller: HostController
    @Binding var selectedTab: HostTab

    var body: some View {
        VStack(spacing: 0) {
            HeaderBarView(controller: controller, selectedTab: $selectedTab)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .background(PokeTheme.cardInset)
                .overlay(Rectangle().frame(height: 1).foregroundColor(PokeTheme.cardBorder), alignment: .bottom)

            VStack(spacing: 12) {
                if !controller.permissions.hasAccessibility {
                    PermissionsBannerView(permissions: controller.permissions)
                }

                switch selectedTab {
                case .dashboard:
                    DashboardTwoColumnView(
                        controller: controller,
                        advertiser: controller.advertiser,
                        logger: HostLogger.shared
                    )
                case .settings:
                    SettingsTabView(
                        controller: controller,
                        captureService: controller.captureService,
                        powerLogin: controller.powerLogin
                    )
                        .padding(14)
                        .background(PokeTheme.cardSurface)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(PokeTheme.cardBorder, lineWidth: 1))
                        .cornerRadius(14)
                case .launcher:
                    LauncherTabView(launcher: controller.emulatorLauncher)
                        .padding(14)
                        .background(PokeTheme.cardSurface)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(PokeTheme.cardBorder, lineWidth: 1))
                        .cornerRadius(14)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            DeveloperFooterView()
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(PokeTheme.cardInset)
                .overlay(Rectangle().frame(height: 1).foregroundColor(PokeTheme.cardBorder), alignment: .top)
        }
        .background(PokeTheme.bgDeep)
    }
}

struct HeaderBarView: View {
    @ObservedObject var controller: HostController
    @Binding var selectedTab: HostTab

    var body: some View {
        HStack(spacing: 8) {
            MiniPokeballBadge()
                .frame(width: 24, height: 24)

            Text("PokePad Host")
                .font(.system(size: 19, weight: .bold))
                .foregroundColor(PokeTheme.textPrimary)

            PillBadge(text: "v0.1.0", fg: PokeTheme.textMuted, bg: PokeTheme.cardSurface)
            PillBadge(text: "macOS", fg: PokeTheme.pokeGold, bg: PokeTheme.cardSurface)
            PillBadge(
                text: Host.current().localizedName ?? "Mac",
                fg: PokeTheme.textMuted,
                bg: PokeTheme.cardSurface
            )

            Spacer()

            Picker("", selection: $selectedTab) {
                ForEach(HostTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 220)

            let name = controller.connectedDeviceName ?? "Device"
            let (statusText, statusColor): (String, Color) = {
                switch controller.connectionHealth {
                case .connected: return ("● \(name)", PokeTheme.statusGreen)
                case .stale: return ("● \(name) (Idle)", PokeTheme.pokeGold)
                case .disconnected: return ("● \(name) (Lost)", PokeTheme.pokeRed)
                case .standby: return ("● Standby", PokeTheme.pokeGold)
                }
            }()
            PillBadge(text: statusText, fg: statusColor, bg: PokeTheme.cardSurface)
            PillBadge(text: "\(controller.packetCount) pkts · \(Int(controller.packetsPerSecond))/s", fg: PokeTheme.textPrimary, bg: PokeTheme.cardSurface)
        }
    }
}

struct DashboardTwoColumnView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var advertiser: HostDiscoveryAdvertiser
    @ObservedObject var logger: HostLogger
    @State private var copied = false

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 640
            let qrSide: CGFloat = wide
                ? min(240, max(170, (geo.size.width - 52) * 0.34))
                : min(230, max(170, geo.size.width - 64))
            ScrollView {
                Group {
                    if wide {
                        HStack(alignment: .top, spacing: 14) {
                            beaconCard(qrSide: qrSide)
                            rightColumnCards
                        }
                    } else {
                        VStack(spacing: 14) {
                            beaconCard(qrSide: qrSide)
                            rightColumnCards
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func beaconCard(qrSide: CGFloat) -> some View {
        VStack(spacing: 10) {
            Text("PAIRING BEACON")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(PokeTheme.pokeGold)

            OuterPokeballFrameView(
                qrImage: advertiser.qrImage,
                connected: controller.connectionHealth == .connected
            )
            .frame(width: qrSide, height: qrSide)

            PinTilesView(pin: advertiser.currentPin)

            HStack(spacing: 6) {
                let port = advertiser.listeningPort == 0 ? 47890 : advertiser.listeningPort
                PillBadge(
                    text: "WiFi \(advertiser.lanIp):\(port)",
                    fg: PokeTheme.textPrimary,
                    bg: PokeTheme.cardInset
                )
                Button(copied ? "Copied" : "Copy URI") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(advertiser.qrPayload, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                }
                Button("New PIN") {
                    advertiser.regeneratePairingCode()
                    HostLogger.shared.log("Regenerated pairing PIN & QR")
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(14)
        .background(PokeTheme.cardSurface)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(PokeTheme.cardBorder, lineWidth: 1))
        .cornerRadius(14)
    }

    @ViewBuilder
    private var rightColumnCards: some View {
        // Right: Session, Live Input Telemetry & Activity Log
        VStack(spacing: 10) {
                // Session & Connection Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("SESSION & CONNECTION")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(PokeTheme.pokeGold)
                        Spacer()
                        PillBadge(
                            text: controller.connectionHealth == .connected ? "Encrypted" : "Standby",
                            fg: controller.connectionHealth == .connected ? PokeTheme.statusGreen : PokeTheme.textMuted,
                            bg: PokeTheme.cardInset
                        )
                    }

                    let devName = controller.connectedDeviceName ?? "device"
                    let (connText, connColor): (String, Color) = {
                        switch controller.connectionHealth {
                        case .connected: return ("Connected to \(devName) (live)", PokeTheme.statusGreen)
                        case .stale: return ("Signal idle (\(devName))", PokeTheme.pokeGold)
                        case .disconnected: return ("Disconnected (\(devName) timed out)", PokeTheme.pokeRed)
                        case .standby:
                            return (
                                controller.isRunning ? "Waiting for QR scan on same WiFi..." : "Host idle — click Start Host",
                                PokeTheme.pokeGold
                            )
                        }
                    }()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(connColor)
                            .frame(width: 8, height: 8)
                        Text(connText)
                            .font(.subheadline.bold())
                            .foregroundColor(connColor)
                    }

                    let upMin = controller.uptimeSeconds / 60
                    let upSec = controller.uptimeSeconds % 60
                    let upStr = controller.connectedDeviceId != nil ? String(format: "%02d:%02d", upMin, upSec) : "--:--"
                    let ageStr: String = {
                        guard let lp = controller.lastPacketAt else { return "--" }
                        let s = Date().timeIntervalSince(lp)
                        return s < 1.0 ? "live" : String(format: "%.0fs", s)
                    }()

                    HStack(spacing: 6) {
                        MetricTileView(title: "RATE", value: "\(Int(controller.packetsPerSecond))/s", sub: "\(controller.packetCount) pkts")
                        MetricTileView(title: "UPTIME", value: upStr, sub: controller.isRunning ? "Active" : "Idle")
                        MetricTileView(title: "LAST PKT", value: ageStr, sub: "Touch \(controller.mouseEventCount)")
                        MetricTileView(title: "STREAM", value: "\(controller.videoFramesEncoded)f", sub: "Aud \(controller.audioSamplesEncoded)")
                    }

                    Toggle("Enable Keyboard / Mouse Input", isOn: $controller.injectionEnabled)
                        .font(.callout)

                    HStack(spacing: 8) {
                        Text("Keymap:")
                            .font(.caption)
                            .foregroundColor(PokeTheme.textMuted)
                        Picker("", selection: $controller.selectedEmulator) {
                            ForEach(EmulatorId.allCases) { emu in
                                Text(emu.rawValue).tag(emu)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 140)
                        Button("Test Key") {
                            controller.testInjectKey()
                        }
                    }

                    HStack(spacing: 8) {
                        Button(controller.isRunning ? "Stop Host" : "Start Host") {
                            controller.isRunning ? controller.stopHost() : controller.startHost()
                        }
                        Button("Disconnect") {
                            controller.disconnectSession()
                        }
                        .disabled(controller.connectedDeviceName == nil)
                    }

                    HStack(spacing: 6) {
                        PillBadge(
                            text: controller.permissions.hasAccessibility ? "✓ Accessibility OK" : "⚠ Accessibility Off",
                            fg: controller.permissions.hasAccessibility ? PokeTheme.statusGreen : PokeTheme.pokeRed,
                            bg: PokeTheme.cardInset
                        )
                        Button("↻ Refresh") { controller.permissions.refresh(logResult: true) }
                            .font(.caption)
                        Button("Reset Old Entries") { controller.permissions.resetOldAccessibilityEntries() }
                            .font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(PokeTheme.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(PokeTheme.cardBorder, lineWidth: 1))
                .cornerRadius(12)

                // Live Input Telemetry Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("LIVE INPUT TELEMETRY")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(PokeTheme.pokeGold)
                        let summary = activeButtonsSummary(controller.lastButtons)
                        Text(summary.isEmpty ? "Idle" : summary)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(summary.isEmpty ? PokeTheme.textMuted : PokeTheme.statusGreen)
                            .lineLimit(1)
                        Spacer()
                        Text(String(format: "0x%08X", controller.lastButtons))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(PokeTheme.textMuted)
                    }
                    LiveControllerTelemetryView(
                        gamepad: controller.lastGamepad,
                        mouseDx: controller.lastMouseDx,
                        mouseDy: controller.lastMouseDy,
                        mouseActive: controller.lastMouseAt.map { Date().timeIntervalSince($0) < 0.8 } ?? false
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(PokeTheme.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(PokeTheme.cardBorder, lineWidth: 1))
                .cornerRadius(12)

                // Activity Log Card
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("ACTIVITY LOG")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(PokeTheme.pokeGold)
                        Spacer()
                        Button("Clear") { logger.clear() }
                            .font(.caption)
                    }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(logger.entries.reversed()) { entry in
                                Text("[\(entry.level.rawValue)] \(entry.message)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(logColor(entry))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 110)
                    .padding(8)
                    .background(PokeTheme.cardInset)
                    .cornerRadius(8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(PokeTheme.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(PokeTheme.cardBorder, lineWidth: 1))
                .cornerRadius(14)
            }
            .frame(maxWidth: .infinity)
    }

    private func logColor(_ entry: LogEntry) -> Color {
        let lower = entry.message.lowercased()
        if lower.contains("started") || lower.contains("authenticated") {
            return PokeTheme.statusGreen
        }
        if entry.level == .error || lower.contains("disconnect") {
            return PokeTheme.pokeRed
        }
        if entry.level == .warn || lower.contains("regenerated") {
            return PokeTheme.pokeGold
        }
        return PokeTheme.textMuted
    }
}

struct OuterPokeballFrameView: View {
    let qrImage: NSImage?
    let connected: Bool

    var body: some View {
        ZStack {
            // Outer Pokeball silhouette
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height)
                let center = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
                let outerR = side * 0.48
                let nodeColor = connected ? PokeTheme.statusGreen : PokeTheme.pokeGold

                ZStack {
                    Circle()
                        .fill((connected ? PokeTheme.statusGreen : PokeTheme.pokeRed).opacity(0.14))
                        .frame(width: outerR * 2 + 12, height: outerR * 2 + 12)

                    Circle()
                        .fill(Color(red: 232/255, green: 236/255, blue: 242/255))
                        .frame(width: outerR * 2, height: outerR * 2)
                        .overlay(
                            VStack(spacing: 0) {
                                Color(red: 229/255, green: 57/255, blue: 53/255)
                                Color.clear
                            }
                            .clipShape(Circle())
                        )

                    Rectangle()
                        .fill(Color(red: 20/255, green: 22/255, blue: 29/255))
                        .frame(width: outerR * 2 - 4, height: 16)

                    Circle()
                        .stroke(Color(red: 20/255, green: 22/255, blue: 29/255), lineWidth: 4.5)
                        .frame(width: outerR * 2, height: outerR * 2)

                    HStack {
                        Circle()
                            .fill(nodeColor)
                            .frame(width: 7, height: 7)
                            .padding(3)
                            .background(Color(red: 20/255, green: 22/255, blue: 29/255))
                            .clipShape(Circle())
                        Spacer()
                        Circle()
                            .fill(nodeColor)
                            .frame(width: 7, height: 7)
                            .padding(3)
                            .background(Color(red: 20/255, green: 22/255, blue: 29/255))
                            .clipShape(Circle())
                    }
                    .frame(width: outerR * 2 - 14)
                }
                .position(center)
            }

            if let qr = qrImage {
                Image(nsImage: qr)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 192, height: 192)
                    .background(Color.white)
                    .cornerRadius(10)
                    .padding(3)
                    .background(Color(red: 20/255, green: 22/255, blue: 29/255))
                    .cornerRadius(13)
            }
        }
    }
}

struct MiniPokeballBadge: View {
    var body: some View {
        ZStack {
            Circle().fill(PokeTheme.pokeRed)
            VStack(spacing: 0) {
                Color.clear
                Color(red: 240/255, green: 244/255, blue: 248/255)
            }
            .clipShape(Circle())
            Rectangle().fill(PokeTheme.bgDeep).frame(height: 2.5)
            Circle().stroke(PokeTheme.bgDeep, lineWidth: 2)
            Circle().fill(PokeTheme.bgDeep).frame(width: 8, height: 8)
            Circle().fill(Color.white).frame(width: 4, height: 4)
        }
    }
}

struct PinTilesView: View {
    let pin: String

    var body: some View {
        HStack(spacing: 5) {
            Text("PIN")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(PokeTheme.textMuted)
            ForEach(Array(pin.enumerated()), id: \.offset) { _, ch in
                Text(String(ch))
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .foregroundColor(PokeTheme.pokeRed)
                    .frame(width: 24, height: 28)
                    .background(PokeTheme.cardInset)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(PokeTheme.pokeRed, lineWidth: 1))
                    .cornerRadius(7)
            }
        }
    }
}

private func activeButtonsSummary(_ mask: UInt32) -> String {
    if mask == 0 { return "" }
    return buttonLabels
        .filter { (mask & (1 << $0.0)) != 0 }
        .map { $0.1 }
        .joined(separator: " + ")
}

struct MetricTileView: View {
    let title: String
    let value: String
    let sub: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundColor(PokeTheme.textMuted)
            Text(value)
                .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                .foregroundColor(PokeTheme.textPrimary)
                .lineLimit(1)
            Text(sub)
                .font(.system(size: 10))
                .foregroundColor(PokeTheme.textMuted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(PokeTheme.cardInset)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.cardBorder, lineWidth: 1))
        .cornerRadius(8)
    }
}

struct LiveControllerTelemetryView: View {
    let gamepad: GamepadState
    let mouseDx: Int16
    let mouseDy: Int16
    let mouseActive: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    ButtonGroupRowView(title: "D-PAD", items: dpadButtons, mask: gamepad.buttons)
                    ButtonGroupRowView(title: "SHOULDERS", items: shoulderButtons, mask: gamepad.buttons)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 6) {
                    ButtonGroupRowView(title: "FACE", items: faceButtons, mask: gamepad.buttons)
                    ButtonGroupRowView(title: "SYSTEM", items: systemButtons, mask: gamepad.buttons)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 12) {
                StickIndicatorView(label: "L-STK", x: gamepad.leftStickX, y: gamepad.leftStickY)
                StickIndicatorView(label: "R-STK", x: gamepad.rightStickX, y: gamepad.rightStickY)
                TriggerBarView(label: "LT", value: gamepad.leftTrigger)
                TriggerBarView(label: "RT", value: gamepad.rightTrigger)
                Spacer()
                Text(mouseActive ? String(format: "Touch %+d,%+d", mouseDx, mouseDy) : "Touch idle")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(mouseActive ? PokeTheme.statusGreen : PokeTheme.textMuted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(PokeTheme.cardInset)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(8)
        }
    }
}

struct DeveloperFooterView: View {
    var body: some View {
        HStack {
            Text("PokePad Remote Host v0.1.0  •  E2E X25519 + ChaCha20-Poly1305")
                .font(.system(size: 11))
                .foregroundColor(PokeTheme.textMuted)
            Spacer()
            Text("Made by Neel0210  •")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(PokeTheme.textPrimary)
            if let url = URL(string: "https://github.com/neel0210/PokePad") {
                Link("github.com/neel0210/PokePad", destination: url)
                    .font(.system(size: 11))
                    .foregroundColor(PokeTheme.pokeGold)
            }
        }
    }
}

struct ButtonGroupRowView: View {
    let title: String
    let items: [(UInt32, String)]
    let mask: UInt32

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundColor(PokeTheme.textMuted)
            HStack(spacing: 4) {
                ForEach(items, id: \.0) { bit, label in
                    let active = (mask & (1 << bit)) != 0
                    Text(label)
                        .font(.system(size: 10.5, weight: .bold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundColor(active ? PokeTheme.bgDeep : PokeTheme.textMuted)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(active ? PokeTheme.pokeGold : PokeTheme.cardInset)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? PokeTheme.pokeGold : PokeTheme.cardBorder, lineWidth: 1))
                        .cornerRadius(6)
                }
            }
        }
    }
}

struct StickIndicatorView: View {
    let label: String
    let x: Int16
    let y: Int16

    var body: some View {
        let nx = max(-1.0, min(1.0, Double(x) / 32767.0))
        let ny = max(-1.0, min(1.0, Double(y) / 32767.0))
        let moved = abs(nx) > 0.08 || abs(ny) > 0.08
        HStack(spacing: 5) {
            ZStack {
                Circle()
                    .stroke(moved ? PokeTheme.pokeGold : PokeTheme.cardBorder, lineWidth: 1)
                    .frame(width: 20, height: 20)
                Circle()
                    .fill(moved ? PokeTheme.pokeGold : PokeTheme.textMuted)
                    .frame(width: 6, height: 6)
                    .offset(x: nx * 6.0, y: ny * 6.0)
            }
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(moved ? PokeTheme.textPrimary : PokeTheme.textMuted)
        }
    }
}

struct TriggerBarView: View {
    let label: String
    let value: UInt8

    var body: some View {
        let frac = CGFloat(value) / 255.0
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(value > 10 ? PokeTheme.pokeGold : PokeTheme.textMuted)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(PokeTheme.cardSurface)
                    .frame(width: 30, height: 7)
                RoundedRectangle(cornerRadius: 3)
                    .fill(PokeTheme.pokeGold)
                    .frame(width: max(0, 30 * frac), height: 7)
            }
        }
    }
}

struct PillBadge: View {
    let text: String
    let fg: Color
    let bg: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundColor(fg)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(bg)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(10)
    }
}

struct PermissionsBannerView: View {
    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        HStack(spacing: 10) {
            Text("Accessibility permission needed for keyboard/mouse input:")
                .font(.caption.bold())
                .foregroundColor(PokeTheme.pokeGold)
            if !permissions.hasAccessibility {
                Button("Grant Accessibility") { permissions.requestAccessibility() }
                    .font(.caption)
            }
            Spacer()
            Button("Reset Old Entries") { permissions.resetOldAccessibilityEntries() }
                .font(.caption)
            Button("↻ Refresh") { permissions.refresh(logResult: true) }
                .font(.caption)
        }
        .padding(8)
        .background(PokeTheme.cardSurface)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(PokeTheme.pokeGold.opacity(0.6), lineWidth: 1))
        .cornerRadius(10)
    }
}

struct MenuBarQuickView: View {
    @ObservedObject var controller: HostController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                MiniPokeballBadge().frame(width: 18, height: 18)
                Text("PokePad Host")
                    .font(.headline)
                Spacer()
                PillBadge(
                    text: controller.connectedDeviceName ?? (controller.isRunning ? "Listening" : "Idle"),
                    fg: controller.connectedDeviceName != nil ? PokeTheme.statusGreen : PokeTheme.pokeGold,
                    bg: PokeTheme.cardSurface
                )
            }

            PinTilesView(pin: controller.advertiser.currentPin)

            HStack {
                Button("Open Window") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Button(controller.isRunning ? "Stop Host" : "Start Host") {
                    controller.isRunning ? controller.stopHost() : controller.startHost()
                }
                Spacer()
                Button("Quit") {
                    controller.stopHost()
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
            }
        }
        .padding(12)
        .background(PokeTheme.bgDeep)
    }
}

struct SettingsTabView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var captureService: ScreenCaptureService
    @ObservedObject var powerLogin: PowerAndLoginManager

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CAPTURE & STREAMING")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(PokeTheme.pokeGold)
            Picker("Capture", selection: $captureService.selectedMode) {
                ForEach(CaptureMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            Toggle("720p (Off = 1080p)", isOn: $controller.resolution720p)
            Toggle("Stream Audio (Opus)", isOn: $controller.audioEnabled)
            HStack {
                Text("Bitrate: \(Int(controller.bitrateMbps)) Mbps")
                Slider(value: $controller.bitrateMbps, in: 2...20, step: 1)
            }
            Toggle("Keep Mac awake while connected", isOn: $powerLogin.keepAwakeWhileConnected)
            Toggle("Launch at login", isOn: $powerLogin.launchAtLogin)
            Spacer()
        }
    }
}

struct LauncherTabView: View {
    @ObservedObject var launcher: EmulatorLauncher

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Installed Emulators (\(launcher.installedEmulators.count))")
                    .font(.subheadline.bold())
                Spacer()
                Button("Pick Games Folder") { launcher.pickGamesFolder() }
            }
            if launcher.installedEmulators.isEmpty {
                Text("No supported emulators found in /Applications.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                ForEach(launcher.installedEmulators) { emu in
                    HStack {
                        Text(emu.name)
                        Spacer()
                        Button("Launch") { launcher.launch(emulator: emu) }
                    }
                }
            }
            if !launcher.games.isEmpty {
                Divider()
                Text("Games (\(launcher.games.count))").font(.caption.bold())
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(launcher.games.prefix(15)) { game in
                            HStack {
                                Text("\(game.title) [\(game.ext)]").lineLimit(1)
                                Spacer()
                                if let firstEmu = launcher.installedEmulators.first {
                                    Button("Play") { launcher.launch(emulator: firstEmu, game: game) }
                                }
                            }
                            .font(.caption)
                        }
                    }
                }
            }
            Spacer()
        }
    }
}

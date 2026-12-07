import AppKit
import SwiftUI

enum HostTab: String, CaseIterable {
    case dashboard = "Dashboard"
    case settings = "Settings"
    case launcher = "Emulators"
}

private enum PokeTheme {
    static let bgDeep = Color(red: 13/255, green: 15/255, blue: 20/255)
    static let cardSurface = Color(red: 22/255, green: 26/255, blue: 35/255)
    static let cardInset = Color(red: 15/255, green: 18/255, blue: 25/255)
    static let cardBorder = Color(red: 44/255, green: 50/255, blue: 66/255)
    static let pokeRed = Color(red: 239/255, green: 83/255, blue: 80/255)
    static let pokeGold = Color(red: 255/255, green: 202/255, blue: 40/255)
    static let statusGreen = Color(red: 102/255, green: 187/255, blue: 106/255)
    static let textPrimary = Color(red: 236/255, green: 240/255, blue: 246/255)
    static let textMuted = Color(red: 150/255, green: 160/255, blue: 180/255)
}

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
                .frame(minWidth: 480, minHeight: 380)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 860, height: 560)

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
        VStack(spacing: 12) {
            HeaderBarView(controller: controller, selectedTab: $selectedTab)

            if !controller.permissions.hasScreenRecording || !controller.permissions.hasAccessibility {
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
        .padding(18)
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
                ? min(268, max(170, (geo.size.width - 52) * 0.36))
                : min(240, max(170, geo.size.width - 64))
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
                Button("New PIN & QR") {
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
                // Session & Input Card
                VStack(alignment: .leading, spacing: 8) {
                    Text("SESSION & INPUT")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(PokeTheme.pokeGold)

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
                    Text(connText)
                        .font(.subheadline.bold())
                        .foregroundColor(connColor)

                    let upMin = controller.uptimeSeconds / 60
                    let upSec = controller.uptimeSeconds % 60
                    let upStr = controller.connectedDeviceId != nil ? String(format: "%02d:%02d", upMin, upSec) : "--:--"
                    let ageStr: String = {
                        guard let lp = controller.lastPacketAt else { return "--" }
                        let s = Date().timeIntervalSince(lp)
                        return s < 1.0 ? "live" : String(format: "%.0fs ago", s)
                    }()
                    Text("Rate: \(Int(controller.packetsPerSecond)) pkt/s  |  Uptime: \(upStr)  |  Last pkt: \(ageStr)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(PokeTheme.textMuted)
                    Text("Video: \(controller.videoFramesEncoded) frames  |  Audio: \(controller.audioSamplesEncoded) samples")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(PokeTheme.textMuted)

                    Toggle("Enable Keyboard / Mouse Input", isOn: $controller.injectionEnabled)
                        .font(.callout)

                    HStack(spacing: 8) {
                        Button(controller.isRunning ? "Stop Host" : "Start Host") {
                            controller.isRunning ? controller.stopHost() : controller.startHost()
                        }
                        Button("Disconnect / Clear Session") {
                            controller.disconnectSession()
                        }
                        .disabled(controller.connectedDeviceName == nil)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(PokeTheme.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(PokeTheme.cardBorder, lineWidth: 1))
                .cornerRadius(14)

                // Live Input Telemetry Card
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("LIVE INPUT TELEMETRY")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(PokeTheme.pokeGold)
                        Spacer()
                        Text(String(format: "0x%08X", controller.lastButtons))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(PokeTheme.textMuted)
                    }
                    LiveButtonPillsView(mask: controller.lastButtons)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(PokeTheme.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(PokeTheme.cardBorder, lineWidth: 1))
                .cornerRadius(14)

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

struct LiveButtonPillsView: View {
    let mask: UInt32

    private let columns = [GridItem(.adaptive(minimum: 60), spacing: 5)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 5) {
            ForEach(buttonLabels, id: \.0) { bit, label in
                let active = (mask & (1 << bit)) != 0
                PillBadge(
                    text: label,
                    fg: active ? PokeTheme.bgDeep : PokeTheme.textMuted,
                    bg: active ? PokeTheme.pokeGold : PokeTheme.cardInset
                )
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
            Text("Permissions needed:")
                .font(.caption.bold())
                .foregroundColor(PokeTheme.pokeGold)
            if !permissions.hasScreenRecording {
                Button("Grant Screen Recording") { permissions.requestScreenRecording() }
                    .font(.caption)
            }
            if !permissions.hasAccessibility {
                Button("Grant Accessibility") { permissions.requestAccessibility() }
                    .font(.caption)
            }
            Spacer()
            Button("Refresh") { permissions.refresh() }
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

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
        .defaultSize(width: 980, height: 680)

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
    @State private var logsCopied = false
    @State private var logErrorsOnly = false
    @State private var showQrZoom = false

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 720
            let leftRailWidth: CGFloat = wide ? min(336, max(296, geo.size.width * 0.34)) : geo.size.width
            let qrSide: CGFloat = wide ? min(226, leftRailWidth - 48) : min(226, max(170, geo.size.width - 64))
            ScrollView {
                Group {
                    if wide {
                        HStack(alignment: .top, spacing: 16) {
                            leftRail(qrSide: qrSide)
                                .frame(width: leftRailWidth)
                            rightColumnCards
                                .frame(maxWidth: .infinity)
                        }
                    } else {
                        VStack(spacing: 14) {
                            leftRail(qrSide: qrSide)
                            rightColumnCards
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func leftRail(qrSide: CGFloat) -> some View {
        VStack(spacing: 14) {
            beaconCard(qrSide: qrSide)
            deviceConnectionCard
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
                connected: controller.connectionHealth == .connected,
                qrInnerSide: floor(qrSide * 0.72)
            )
            .frame(width: qrSide, height: qrSide)
            .onTapGesture { showQrZoom = true }
            .help("Click QR to enlarge")
            .sheet(isPresented: $showQrZoom) {
                VStack(spacing: 14) {
                    Text("PAIRING QR ZOOM")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(PokeTheme.pokeGold)
                    OuterPokeballFrameView(
                        qrImage: advertiser.qrImage,
                        connected: controller.connectionHealth == .connected,
                        qrInnerSide: 256
                    )
                    .frame(width: 330, height: 330)
                    PinTilesView(pin: advertiser.currentPin)
                    Button("Done") { showQrZoom = false }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(20)
                .background(PokeTheme.bgDeep)
            }

            PinTilesView(pin: advertiser.currentPin)

            let port = advertiser.listeningPort == 0 ? 47890 : advertiser.listeningPort
            PillBadge(
                text: "WiFi \(advertiser.lanIp):\(port)",
                fg: PokeTheme.textPrimary,
                bg: PokeTheme.cardInset
            )

            HStack(spacing: 8) {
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
                .buttonStyle(.borderedProminent)
                .tint(PokeTheme.pokeRed)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(14)
        .background(PokeTheme.cardSurface)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(PokeTheme.cardBorder, lineWidth: 1))
        .cornerRadius(14)
    }

    @ViewBuilder
    private var deviceConnectionCard: some View {
        let devName = controller.connectedDeviceName
        let (badgeLabel, badgeColor): (String, Color) = {
            switch controller.connectionHealth {
            case .connected: return ("Live", PokeTheme.statusGreen)
            case .stale: return ("Idle", PokeTheme.pokeGold)
            case .disconnected: return ("Lost", PokeTheme.pokeRed)
            case .standby: return ("Standby", PokeTheme.pokeGold)
            }
        }()
        let upMin = controller.uptimeSeconds / 60
        let upSec = controller.uptimeSeconds % 60
        let upStr = controller.connectedDeviceId != nil ? String(format: "%02d:%02d", upMin, upSec) : "--:--"
        let ageStr: String = {
            guard let lp = controller.lastPacketAt else { return "--" }
            let s = Date().timeIntervalSince(lp)
            return s < 1.0 ? "live" : String(format: "%.0fs", s)
        }()

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("DEVICE CONNECTION")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(PokeTheme.pokeGold)
                Spacer()
                PillBadge(text: badgeLabel, fg: badgeColor, bg: PokeTheme.cardInset)
            }

            Text(devName ?? (controller.isRunning ? "Waiting for device..." : "Host stopped"))
                .font(.system(size: 14.5, weight: .bold))
                .foregroundColor(devName != nil ? badgeColor : PokeTheme.textMuted)
                .lineLimit(1)

            VStack(spacing: 6) {
                ConnectionKeyValueRow(label: "Endpoint", value: controller.connectedPeerEndpoint ?? "—")
                ConnectionKeyValueRow(label: "Transport", value: "WiFi UDP · ChaCha20")
                ConnectionKeyValueRow(label: "Uptime", value: upStr)
                ConnectionKeyValueRow(label: "Rate / Pkts", value: "\(Int(controller.packetsPerSecond))/s · \(controller.packetCount) pkts")
                ConnectionKeyValueRow(label: "Last Packet", value: "\(ageStr) · Touch \(controller.mouseEventCount)")
            }
            .padding(10)
            .background(PokeTheme.cardInset)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(10)

            Button("Disconnect / Clear Session") {
                controller.disconnectSession()
            }
            .frame(maxWidth: .infinity)
            .disabled(controller.connectedDeviceName == nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(PokeTheme.cardSurface)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(PokeTheme.cardBorder, lineWidth: 1))
        .cornerRadius(14)
    }

    @ViewBuilder
    private var rightColumnCards: some View {
        VStack(spacing: 14) {
            // 1. SESSION & INPUT CONTROLS
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("SESSION & INPUT")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(PokeTheme.pokeGold)
                    Spacer()
                    PillBadge(
                        text: controller.injectionEnabled ? "INPUT ACTIVE" : "INPUT PAUSED",
                        fg: controller.injectionEnabled ? PokeTheme.statusGreen : PokeTheme.pokeRed,
                        bg: PokeTheme.cardInset
                    )
                }

                HStack(spacing: 10) {
                    Toggle("Enable Keyboard / Mouse Injection", isOn: $controller.injectionEnabled)
                        .font(.callout)
                    Spacer()
                    Button(controller.isRunning ? "Stop Host" : "Start Host") {
                        controller.isRunning ? controller.stopHost() : controller.startHost()
                    }
                }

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
                    .frame(width: 155)
                    Button("Test Key (2s)") {
                        controller.testInjectKey()
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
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
            .padding(14)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(14)

            // 2. DEDICATED SECTION: KEYMAP BINDINGS & PACKET HEALTH
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("KEYMAP & PACKET HEALTH")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(PokeTheme.pokeGold)
                    Spacer()
                    PillBadge(
                        text: controller.selectedEmulator.rawValue,
                        fg: PokeTheme.textPrimary,
                        bg: PokeTheme.cardInset
                    )
                }

                let tokens = controller.selectedEmulator.hint
                    .split(separator: " ")
                    .map(String.init)
                    .filter { $0 != "+" }
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 68), spacing: 6)],
                    alignment: .leading,
                    spacing: 6
                ) {
                    ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                        PillBadge(text: token, fg: PokeTheme.textPrimary, bg: PokeTheme.cardSurface)
                    }
                }
                .padding(10)
                .background(PokeTheme.cardInset)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(PokeTheme.cardBorder, lineWidth: 1))
                .cornerRadius(10)

                if controller.decryptErrors > 0 {
                    HStack {
                        Text("⚠ \(controller.decryptErrors) rejected packet(s) — re-scan QR if host restarted")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(PokeTheme.pokeRed)
                        Spacer()
                        Button("Dismiss") {
                            controller.resetDecryptErrors()
                        }
                        .font(.caption)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(red: 38/255, green: 16/255, blue: 20/255))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(PokeTheme.pokeRed, lineWidth: 1))
                    .cornerRadius(10)
                } else {
                    HStack(spacing: 8) {
                        PillBadge(
                            text: "✓ 0 rejected packets · Key integrity OK",
                            fg: PokeTheme.statusGreen,
                            bg: PokeTheme.cardInset
                        )
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(14)

            // 3. LIVE INPUT TELEMETRY
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("LIVE INPUT TELEMETRY")
                        .font(.system(size: 11, weight: .bold))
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
                VisualControllerDiagramView(
                    mask: controller.lastButtons,
                    gamepad: controller.lastGamepad
                )
                .frame(width: 250, height: 74)

                LiveControllerTelemetryView(
                    gamepad: controller.lastGamepad,
                    mouseDx: controller.lastMouseDx,
                    mouseDy: controller.lastMouseDy,
                    mouseActive: controller.lastMouseAt.map { Date().timeIntervalSince($0) < 0.8 } ?? false
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(14)

            // 4. DEDICATED LOGS SECTION
            VStack(alignment: .leading, spacing: 8) {
                let filteredEntries = logger.entries.reversed().filter { entry in
                    !logErrorsOnly || entry.level == .warn || entry.level == .error
                }
                HStack {
                    Text("LOGS")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(PokeTheme.pokeGold)
                    PillBadge(text: "\(filteredEntries.count)", fg: PokeTheme.textMuted, bg: PokeTheme.cardInset)
                    Spacer()
                    Button(logErrorsOnly ? "Warn/Err" : "All") { logErrorsOnly.toggle() }
                        .font(.caption)
                    Button(logsCopied ? "Copied!" : "Copy") {
                        let text = logger.entries.map { "[\($0.level.rawValue)] \($0.message)" }.joined(separator: "\n")
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        logsCopied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { logsCopied = false }
                    }
                    .font(.caption)
                    Button("Clear") { logger.clear() }
                        .font(.caption)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if filteredEntries.isEmpty {
                            Text("No matching logs")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(PokeTheme.textMuted)
                        } else {
                            ForEach(filteredEntries) { entry in
                                Text("[\(entry.level.rawValue)] \(entry.message)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(logColor(entry))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 125)
                .padding(10)
                .background(PokeTheme.cardInset)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(PokeTheme.cardBorder, lineWidth: 1))
                .cornerRadius(10)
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
        if lower.contains("started") || lower.contains("authenticated") || lower.contains("paired") {
            return PokeTheme.statusGreen
        }
        if entry.level == .error || lower.contains("disconnect") || lower.contains("rejected") {
            return PokeTheme.pokeRed
        }
        if entry.level == .warn || lower.contains("regenerated") {
            return PokeTheme.pokeGold
        }
        return PokeTheme.textMuted
    }
}

struct ConnectionKeyValueRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(PokeTheme.textMuted)
            Spacer()
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundColor(PokeTheme.textPrimary)
                .lineLimit(1)
        }
    }
}

struct OuterPokeballFrameView: View {
    let qrImage: NSImage?
    let connected: Bool
    var qrInnerSide: CGFloat = 172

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
                    .frame(width: qrInnerSide, height: qrInnerSide)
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

struct VisualControllerDiagramView: View {
    let mask: UInt32
    let gamepad: GamepadState

    private func isOn(_ bit: UInt32) -> Bool { (mask & (1 << bit)) != 0 }

    var body: some View {
        Canvas { ctx, size in
            let bg = RoundedRectangle(cornerRadius: 14).path(in: CGRect(origin: .zero, size: size))
            ctx.fill(bg, with: .color(PokeTheme.cardInset))
            ctx.stroke(bg, with: .color(PokeTheme.cardBorder), lineWidth: 1)

            func fillRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ active: Bool) {
                let p = RoundedRectangle(cornerRadius: r).path(in: CGRect(x: x, y: y, width: w, height: h))
                ctx.fill(p, with: .color(active ? PokeTheme.pokeGold : PokeTheme.cardBorder))
            }
            func fillDot(_ cx: CGFloat, _ cy: CGFloat, _ rad: CGFloat, _ active: Bool) {
                let p = Circle().path(in: CGRect(x: cx - rad, y: cy - rad, width: rad * 2, height: rad * 2))
                ctx.fill(p, with: .color(active ? PokeTheme.pokeGold : PokeTheme.cardBorder))
            }

            fillRect(14, 6, 38, 8, 4, isOn(4) || isOn(6))
            fillRect(size.width - 52, 6, 38, 8, 4, isOn(5) || isOn(7))

            let dc = CGPoint(x: 42, y: 38)
            fillRect(dc.x - 4.5, dc.y - 14.5, 9, 9, 2, isOn(11))
            fillRect(dc.x - 4.5, dc.y + 5.5, 9, 9, 2, isOn(12))
            fillRect(dc.x - 14.5, dc.y - 4.5, 9, 9, 2, isOn(13))
            fillRect(dc.x + 5.5, dc.y - 4.5, 9, 9, 2, isOn(14))

            let midX = size.width * 0.5
            fillRect(midX - 25, size.height * 0.5 + 7, 18, 6, 3, isOn(9))
            fillRect(midX + 7, size.height * 0.5 + 7, 18, 6, 3, isOn(8))

            for (cx, sx, sy) in [(midX - 32, gamepad.leftStickX, gamepad.leftStickY), (midX + 32, gamepad.rightStickX, gamepad.rightStickY)] {
                let cy = size.height * 0.5 - 6
                let ring = Circle().path(in: CGRect(x: cx - 10, y: cy - 10, width: 20, height: 20))
                ctx.stroke(ring, with: .color(PokeTheme.cardBorder), lineWidth: 1.2)
                let nx = max(-1.0, min(1.0, Double(sx) / 32767.0)) * 6.0
                let ny = max(-1.0, min(1.0, Double(sy) / 32767.0)) * 6.0
                let moved = abs(nx) > 0.5 || abs(ny) > 0.5
                let dot = Circle().path(in: CGRect(x: cx + nx - 4, y: cy + ny - 4, width: 8, height: 8))
                ctx.fill(dot, with: .color(moved ? PokeTheme.pokeGold : PokeTheme.textMuted))
            }

            let fc = CGPoint(x: size.width - 42, y: 38)
            fillDot(fc.x + 11, fc.y, 5, isOn(0))
            fillDot(fc.x, fc.y + 11, 5, isOn(1))
            fillDot(fc.x, fc.y - 11, 5, isOn(2))
            fillDot(fc.x - 11, fc.y, 5, isOn(3))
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
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("CAPTURE & STREAMING")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(PokeTheme.pokeGold)
                Picker("Capture", selection: $captureService.selectedMode) {
                    ForEach(CaptureMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                if captureService.selectedMode == .window {
                    HStack(spacing: 8) {
                        Picker("Target Window", selection: $captureService.selectedWindowID) {
                            Text("Auto (First Emulator)").tag(Optional<CGWindowID>.none)
                            ForEach(captureService.availableWindows) { win in
                                Text("\(win.appName) — \(win.title) (\(win.width)x\(win.height))")
                                    .tag(Optional(win.id))
                            }
                        }
                        Button("Refresh") {
                            Task { await captureService.refreshAvailableWindows() }
                        }
                        .font(.caption)
                    }
                }
                Toggle("Input-Only Mode (0% Capture CPU/GPU)", isOn: $controller.inputOnlyMode)
                Toggle("720p (Off = 1080p)", isOn: $controller.resolution720p)
                HStack(spacing: 8) {
                    Toggle("Stream Audio (Opus)", isOn: $controller.audioEnabled)
                    Spacer()
                    PillBadge(
                        text: controller.audioEncoder.isOpusAvailable ? "Opus Ready" : "Opus Missing (brew install opus)",
                        fg: controller.audioEncoder.isOpusAvailable ? PokeTheme.statusGreen : PokeTheme.pokeGold,
                        bg: PokeTheme.cardInset
                    )
                }
                HStack {
                    Text("Bitrate: \(Int(controller.bitrateMbps)) Mbps")
                    Slider(value: $controller.bitrateMbps, in: 2...20, step: 1)
                }
                Toggle("Keep Mac awake while connected", isOn: $powerLogin.keepAwakeWhileConnected)
                Toggle("Launch at login", isOn: $powerLogin.launchAtLogin)

                Divider()
                HStack {
                    Text("KEYMAP PRESET & CUSTOM BINDINGS")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(PokeTheme.pokeGold)
                    Spacer()
                    Button("Reset Defaults") { controller.resetKeyMap() }
                        .font(.caption)
                }
                Picker("Emulator", selection: $controller.selectedEmulator) {
                    ForEach(EmulatorId.allCases) { emu in
                        Text(emu.rawValue).tag(emu)
                    }
                }
                Text(controller.selectedEmulator.hint)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(PokeTheme.textMuted)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(GamepadButton.editableButtons, id: \.rawValue) { btn in
                        let currentCode = controller.activeKeyMap.bindings[btn.rawValue] ?? KeyMapProfile.selectableKeys[0].code
                        HStack {
                            Text(btn.label)
                                .font(.caption.bold())
                                .frame(width: 78, alignment: .leading)
                            Picker("", selection: Binding(
                                get: { currentCode },
                                set: { controller.updateKeyBinding(button: btn, keyCode: $0) }
                            )) {
                                ForEach(KeyMapProfile.selectableKeys, id: \.code) { key in
                                    Text(key.label).tag(key.code)
                                }
                            }
                            .labelsHidden()
                        }
                        .padding(6)
                        .background(PokeTheme.cardInset)
                        .cornerRadius(6)
                    }
                }

                Divider()
                HStack {
                    Text("TRUSTED DEVICES (\(controller.pairedDevices.count))")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(PokeTheme.pokeGold)
                    Spacer()
                    Button("Refresh") { controller.refreshPairedDevices() }
                        .font(.caption)
                }
                if controller.pairedDevices.isEmpty {
                    Text("No paired phones saved in Keychain.")
                        .font(.caption)
                        .foregroundColor(PokeTheme.textMuted)
                } else {
                    ForEach(controller.pairedDevices) { dev in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(dev.name).font(.caption.bold()).foregroundColor(PokeTheme.textPrimary)
                                Text(dev.id).font(.system(size: 10, design: .monospaced)).foregroundColor(PokeTheme.textMuted)
                            }
                            Spacer()
                            Button("Revoke") { controller.revokeDevice(id: dev.id) }
                                .font(.caption)
                        }
                        .padding(6)
                        .background(PokeTheme.cardInset)
                        .cornerRadius(6)
                    }
                }

                Divider()
                Text("MACOS PERMISSIONS")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(PokeTheme.pokeGold)
                HStack(spacing: 8) {
                    PillBadge(
                        text: controller.permissions.hasAccessibility ? "Accessibility: Granted" : "Accessibility: Required",
                        fg: controller.permissions.hasAccessibility ? PokeTheme.statusGreen : PokeTheme.pokeRed,
                        bg: PokeTheme.cardInset
                    )
                    Button("Request") { controller.permissions.requestAccessibility() }
                        .font(.caption)
                    Button("Verify") { controller.permissions.refresh(logResult: true) }
                        .font(.caption)
                    Button("Local Network") { controller.permissions.openLocalNetworkPane() }
                        .font(.caption)
                }
                Spacer(minLength: 4)
            }
        }
        .task {
            await captureService.refreshAvailableWindows()
        }
    }
}

struct LauncherTabView: View {
    @ObservedObject var launcher: EmulatorLauncher
    @State private var nxTitleId: String = "01008F6008C5E000" // Pokemon Violet (NX)
    @State private var nxBuildId: String = "709BFD6611529864" // v3.0.1 / v4.0.0
    @State private var nxCheatText: String = "[Game Speed (L3+Up/Down)]\n; Paste v3.0.1/4.0.0 hex for 709BFD6611529864\n"
    @State private var gameSearch: String = ""

    private let violetVerifiedCheats: [(String, String)] = [
        ("Game Speed (L3+Up/Down)", "v3.0.1/4.0.0 • Speed up/slow down via L3 + Up/Down"),
        ("990x Item Use / Max Money (Sell)", "v3.0.1/4.0.0 • Items don't decrease; sell to max cash"),
        ("Infinite HP", "v3.0.1/4.0.0 • Keep party HP full in battle"),
        ("100% Capture Rate", "v3.0.1/4.0.0 • Guaranteed Pokeball catch"),
        ("Max BP / LP", "v3.0.1/4.0.0 • Max Blueberry Points & League Points"),
    ]

    private var filteredGames: [LocalGameFile] {
        let query = gameSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return launcher.games }
        return launcher.games.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.ext.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Installed Emulators (\(launcher.installedEmulators.count))")
                        .font(.subheadline.bold())
                    Spacer()
                    Button("Refresh") { launcher.scanEmulators() }
                        .font(.caption)
                    Button("Pick Games Folder") { launcher.pickGamesFolder() }
                }
                if let folder = launcher.gamesFolderURL {
                    Text("Games Dir: \(folder.path)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(PokeTheme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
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
                    HStack {
                        Text("Games (\(filteredGames.count)/\(launcher.games.count))").font(.caption.bold())
                        Spacer()
                        TextField("Search games...", text: $gameSearch)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .frame(width: 180)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(filteredGames.prefix(50)) { game in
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

                Divider()
                HStack {
                    Text("NX POKÉMON VIOLET CHEATS & PATCH INSTALLER")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(PokeTheme.pokeGold)
                    Spacer()
                    if let url = URL(string: "https://www.cheatslips.com/game/pokemon-violet") {
                        Link("CheatSlips", destination: url)
                            .font(.caption)
                            .foregroundColor(PokeTheme.pokeGold)
                    }
                }

                HStack(spacing: 8) {
                    PillBadge(text: "TID: 01008F6008C5E000", fg: PokeTheme.textPrimary, bg: PokeTheme.cardInset)
                    PillBadge(text: "BID: 709BFD6611529864 (v3.0.1/4.0.0)", fg: PokeTheme.pokeGold, bg: PokeTheme.cardInset)
                    Spacer()
                    Button("Pick NX Mods Dir") { launcher.pickNxModsRoot() }
                        .font(.caption)
                    Button("Open Folder") { launcher.openNxModsFolder(titleId: nxTitleId) }
                        .font(.caption)
                }

                if let modsRoot = launcher.nxModsRootURL {
                    Text("NX Mods: \(modsRoot.path)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(PokeTheme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("VERIFIED AVAILABLE CHEATS (POKÉMON VIOLET NX)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(PokeTheme.textMuted)
                    ForEach(violetVerifiedCheats, id: \.0) { name, desc in
                        let alreadyAdded = nxCheatText.contains("[\(name)]")
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(name).font(.caption.bold()).foregroundColor(PokeTheme.textPrimary)
                                Text(desc).font(.system(size: 10)).foregroundColor(PokeTheme.textMuted)
                            }
                            Spacer()
                            Button(alreadyAdded ? "Added" : "Insert") {
                                nxCheatText += "\n[\(name)]\n; paste hex for \(nxBuildId)\n"
                            }
                            .font(.caption)
                            .disabled(alreadyAdded)
                        }
                        .padding(6)
                        .background(PokeTheme.cardInset)
                        .cornerRadius(6)
                    }
                }

                HStack(spacing: 8) {
                    TextField("Title ID", text: $nxTitleId)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                    TextField("Build ID (e.g. 709BFD6611529864)", text: $nxBuildId)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                }

                TextEditor(text: $nxCheatText)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(height: 85)
                    .padding(4)
                    .background(PokeTheme.cardInset)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.cardBorder, lineWidth: 1))
                    .cornerRadius(8)

                HStack(spacing: 8) {
                    Button("Write Cheat .txt to NX") {
                        launcher.installNxCheatFile(titleId: nxTitleId, buildId: nxBuildId, content: nxCheatText)
                    }
                    Button("Load Existing") {
                        if let loaded = launcher.loadNxCheatFile(titleId: nxTitleId, buildId: nxBuildId) {
                            nxCheatText = loaded
                        }
                    }
                    Button("Install .txt / Patch Folder...") {
                        launcher.installNxPatchFromPicker(titleId: nxTitleId)
                    }
                    Spacer()
                    Button("Clear") { nxCheatText = "" }
                        .font(.caption)
                    Button("Delete .txt") {
                        launcher.deleteNxCheatFile(titleId: nxTitleId, buildId: nxBuildId)
                    }
                    .font(.caption)
                }

                if !launcher.nxPatchStatus.isEmpty {
                    Text(launcher.nxPatchStatus)
                        .font(.caption)
                        .foregroundColor(launcher.nxPatchIsError ? PokeTheme.pokeRed : PokeTheme.statusGreen)
                }
            }
        }
    }
}

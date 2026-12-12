import AppKit
import SwiftUI

enum HostTab: String, CaseIterable {
    case dashboard = "Dashboard"
    case settings = "Settings"
    case launcher = "Emulators"
}

private enum PokeTheme {
    static let bgDeep = Color(red: 14/255, green: 15/255, blue: 18/255)
    static let headerBg = Color(red: 17/255, green: 18/255, blue: 22/255)
    static let cardSurface = Color(red: 21/255, green: 23/255, blue: 28/255)
    static let cardInset = Color(red: 28/255, green: 31/255, blue: 38/255)
    static let cardBorder = Color(red: 42/255, green: 45/255, blue: 54/255)
    static let pokeRed = Color(red: 229/255, green: 72/255, blue: 77/255)
    static let pokeAmber = Color(red: 217/255, green: 155/255, blue: 38/255)
    static let statusGreen = Color(red: 76/255, green: 195/255, blue: 138/255)
    static let textPrimary = Color(red: 238/255, green: 240/255, blue: 245/255)
    static let textSecondary = Color(red: 161/255, green: 166/255, blue: 179/255)
    static let textMuted = Color(red: 111/255, green: 118/255, blue: 133/255)
}

private let dpadButtons: [(UInt32, String)] = [(11, "UP"), (12, "DN"), (13, "LT"), (14, "RT")]
private let faceButtons: [(UInt32, String)] = [(0, "A"), (1, "B"), (2, "X"), (3, "Y")]
private let shoulderButtons: [(UInt32, String)] = [(4, "L"), (5, "R"), (6, "ZL"), (7, "ZR")]
private let systemButtons: [(UInt32, String)] = [(8, "START"), (9, "SELECT"), (17, "SAVE"), (18, "LOAD"), (19, "SHOT")]

private let buttonLabels: [(UInt32, String)] = [
    (0, "A"), (1, "B"), (2, "X"), (3, "Y"),
    (4, "L"), (5, "R"), (6, "ZL"), (7, "ZR"),
    (8, "START"), (9, "SELECT"), (10, "HOME"),
    (11, "UP"), (12, "DOWN"), (13, "LEFT"), (14, "RIGHT"),
    (15, "L3"), (16, "R3"),
    (17, "SAVE"), (18, "LOAD"), (19, "SHOT"),
]

@main
struct PokePadHostApp: App {
    @StateObject private var controller = HostController()
    @State private var selectedTab: HostTab = .dashboard

    var body: some Scene {
        Window("PokePad Host", id: "main") {
            MainHostWindowView(
                controller: controller,
                permissions: controller.permissions,
                selectedTab: $selectedTab
            )
                .frame(minWidth: 400, minHeight: 480)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 940, height: 640)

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
    @ObservedObject var permissions: PermissionsManager
    @Binding var selectedTab: HostTab

    var body: some View {
        VStack(spacing: 0) {
            HeaderBarView(controller: controller, selectedTab: $selectedTab)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(PokeTheme.headerBg)
                .overlay(Rectangle().frame(height: 1).foregroundColor(PokeTheme.cardBorder), alignment: .bottom)

            VStack(spacing: 16) {
                if !permissions.hasAccessibility {
                    PermissionsBannerView(permissions: permissions)
                }
                UpdateBannerView(updater: controller.updater)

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
                        powerLogin: controller.powerLogin,
                        updater: controller.updater
                    )
                    .padding(16)
                    .background(PokeTheme.cardSurface)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(PokeTheme.cardBorder, lineWidth: 1))
                    .cornerRadius(12)
                case .launcher:
                    LauncherTabView(launcher: controller.emulatorLauncher)
                        .padding(16)
                        .background(PokeTheme.cardSurface)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(PokeTheme.cardBorder, lineWidth: 1))
                        .cornerRadius(12)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(PokeTheme.bgDeep)
    }
}

struct HeaderBarView: View {
    @ObservedObject var controller: HostController
    @Binding var selectedTab: HostTab

    private var statusInfo: (String, Color) {
        let name = controller.connectedDeviceName ?? "Device"
        switch controller.connectionHealth {
        case .connected: return (name, PokeTheme.statusGreen)
        case .stale: return ("\(name) (Idle)", PokeTheme.pokeAmber)
        case .disconnected: return ("\(name) (Lost)", PokeTheme.pokeRed)
        case .standby: return ("Standby", PokeTheme.textMuted)
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                brandView
                Spacer()
                tabPicker.frame(width: 220)
                StatusDotLabel(text: statusInfo.0, dotColor: statusInfo.1)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    brandView
                    Spacer()
                    StatusDotLabel(text: statusInfo.0, dotColor: statusInfo.1)
                }
                tabPicker
            }
        }
    }

    private var brandView: some View {
        HStack(spacing: 8) {
            MiniPokeballBadge().frame(width: 20, height: 20)
            Text("PokePad Host")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(PokeTheme.textPrimary)
        }
    }

    private var tabPicker: some View {
        Picker("", selection: $selectedTab) {
            ForEach(HostTab.allCases, id: \.self) { tab in
                Text(tab.rawValue).tag(tab)
            }
        }
        .pickerStyle(.segmented)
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
            let wide = geo.size.width >= 700
            let leftRailWidth: CGFloat = wide ? min(324, max(272, geo.size.width * 0.34)) : geo.size.width
            let qrSide: CGFloat = wide ? min(208, leftRailWidth - 44) : min(208, max(160, geo.size.width - 64))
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
                        VStack(spacing: 16) {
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
        VStack(spacing: 16) {
            beaconCard(qrSide: qrSide)
            deviceConnectionCard
        }
    }

    @ViewBuilder
    private func beaconCard(qrSide: CGFloat) -> some View {
        VStack(spacing: 12) {
            Text("Pairing")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(PokeTheme.textPrimary)

            OuterPokeballFrameView(
                qrImage: advertiser.qrImage,
                connected: controller.connectionHealth == .connected,
                qrInnerSide: floor(qrSide * 0.74)
            )
            .frame(width: qrSide, height: qrSide)
            .onTapGesture { showQrZoom = true }
            .help("Click to enlarge")
            .sheet(isPresented: $showQrZoom) {
                VStack(spacing: 16) {
                    Text("Pairing QR")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(PokeTheme.textPrimary)
                    OuterPokeballFrameView(
                        qrImage: advertiser.qrImage,
                        connected: controller.connectionHealth == .connected,
                        qrInnerSide: 248
                    )
                    .frame(width: 320, height: 320)
                    PinTilesView(pin: advertiser.currentPin)
                    Button("Close") { showQrZoom = false }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(20)
                .background(PokeTheme.bgDeep)
            }

            PinTilesView(pin: advertiser.currentPin)

            let port = advertiser.listeningPort == 0 ? 47890 : advertiser.listeningPort
            Text("\(advertiser.lanIp):\(port)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(PokeTheme.textSecondary)

            HStack(spacing: 8) {
                Button(copied ? "Copied" : "Copy URI") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(advertiser.qrPayload, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                }
                Button("New PIN") {
                    advertiser.regeneratePairingCode()
                    HostLogger.shared.log("Regenerated pairing PIN")
                }
                .buttonStyle(.borderedProminent)
                .tint(PokeTheme.pokeRed)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(PokeTheme.cardSurface)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(PokeTheme.cardBorder, lineWidth: 1))
        .cornerRadius(12)
    }

    @ViewBuilder
    private var deviceConnectionCard: some View {
        let devName = controller.connectedDeviceName
        let (badgeLabel, badgeColor): (String, Color) = {
            switch controller.connectionHealth {
            case .connected: return ("Connected", PokeTheme.statusGreen)
            case .stale: return ("Idle", PokeTheme.pokeAmber)
            case .disconnected: return ("Disconnected", PokeTheme.pokeRed)
            case .standby: return ("Standby", PokeTheme.textMuted)
            }
        }()
        let upMin = controller.uptimeSeconds / 60
        let upSec = controller.uptimeSeconds % 60
        let upStr = controller.connectedDeviceId != nil ? String(format: "%02d:%02d", upMin, upSec) : "00:00"
        let ageStr: String = {
            guard let lp = controller.lastPacketAt else { return "—" }
            let s = Date().timeIntervalSince(lp)
            return s < 1.0 ? "Live" : String(format: "%.0fs", s)
        }()

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Connection")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(PokeTheme.textPrimary)
                Spacer()
                StatusDotLabel(text: badgeLabel, dotColor: badgeColor)
            }

            Text(devName ?? (controller.isRunning ? "No device" : "Host stopped"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(devName != nil ? PokeTheme.textPrimary : PokeTheme.textMuted)
                .lineLimit(1)

            VStack(spacing: 8) {
                ConnectionKeyValueRow(label: "Endpoint", value: controller.connectedPeerEndpoint ?? "—")
                ConnectionKeyValueRow(label: "Transport", value: "Wi-Fi UDP")
                ConnectionKeyValueRow(label: "Uptime", value: upStr)
                ConnectionKeyValueRow(label: "Packets", value: "\(controller.packetCount) (\(Int(controller.packetsPerSecond))/s)")
                ConnectionKeyValueRow(label: "Last packet", value: ageStr)
            }
            .padding(12)
            .background(PokeTheme.cardInset)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(8)

            Button("Disconnect") {
                controller.disconnectSession()
            }
            .frame(maxWidth: .infinity)
            .disabled(controller.connectedDeviceName == nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(PokeTheme.cardSurface)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(PokeTheme.cardBorder, lineWidth: 1))
        .cornerRadius(12)
    }

    @ViewBuilder
    private var rightColumnCards: some View {
        VStack(spacing: 16) {
            // 1. Session controls
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Session")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(PokeTheme.textPrimary)
                    Spacer()
                    StatusDotLabel(
                        text: controller.injectionEnabled ? "Enabled" : "Paused",
                        dotColor: controller.injectionEnabled ? PokeTheme.statusGreen : PokeTheme.pokeRed
                    )
                }

                HStack(spacing: 12) {
                    Toggle("Enable input", isOn: $controller.injectionEnabled)
                        .font(.callout)
                    Spacer()
                    Button(controller.isRunning ? "Stop host" : "Start host") {
                        controller.isRunning ? controller.stopHost() : controller.startHost()
                    }
                }

                HStack(spacing: 8) {
                    Text("Keymap")
                        .font(.caption)
                        .foregroundColor(PokeTheme.textMuted)
                    Picker("", selection: $controller.selectedEmulator) {
                        ForEach(EmulatorId.allCases) { emu in
                            Text(emu.rawValue).tag(emu)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 156)
                    Button("Test key") {
                        controller.testInjectKey()
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    StatusDotLabel(
                        text: controller.permissions.hasAccessibility ? "Accessibility ready" : "Accessibility off",
                        dotColor: controller.permissions.hasAccessibility ? PokeTheme.statusGreen : PokeTheme.pokeRed
                    )
                    Spacer()
                    Button("Refresh") { controller.permissions.refresh(logResult: true) }
                        .font(.caption)
                    Button("Reset entries") { controller.permissions.resetOldAccessibilityEntries() }
                        .font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(12)

            // 2. Dedicated key bindings & rejected packets section
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Key bindings")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(PokeTheme.textPrimary)
                    Spacer()
                    Text(controller.selectedEmulator.rawValue)
                        .font(.system(size: 12))
                        .foregroundColor(PokeTheme.textMuted)
                }

                let tokens = controller.selectedEmulator.hint
                    .split(separator: " ")
                    .map(String.init)
                    .filter { $0 != "+" }
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 68), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                        KeycapBadge(text: token)
                    }
                }
                .padding(12)
                .background(PokeTheme.cardInset)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.cardBorder, lineWidth: 1))
                .cornerRadius(8)

                if controller.decryptErrors > 0 {
                    HStack {
                        Text("\(controller.decryptErrors) rejected packets — re-scan QR if host restarted")
                            .font(.system(size: 12))
                            .foregroundColor(PokeTheme.pokeRed)
                        Spacer()
                        Button("Dismiss") {
                            controller.resetDecryptErrors()
                        }
                        .font(.caption)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(red: 36/255, green: 18/255, blue: 21/255))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.pokeRed, lineWidth: 1))
                    .cornerRadius(8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(12)

            // 3. Live input telemetry
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Live input")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(PokeTheme.textPrimary)
                    let summary = activeButtonsSummary(controller.lastButtons)
                    if !summary.isEmpty {
                        Text(summary)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(PokeTheme.statusGreen)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(String(format: "0x%08X", controller.lastButtons))
                        .font(.system(size: 11.5, design: .monospaced))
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
            .padding(16)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(12)

            // 4. Dedicated activity log section
            VStack(alignment: .leading, spacing: 10) {
                let filteredEntries = logger.entries.reversed().filter { entry in
                    !logErrorsOnly || entry.level == .warn || entry.level == .error
                }
                HStack {
                    Text("Activity log")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(PokeTheme.textPrimary)
                    Text("(\(filteredEntries.count))")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(PokeTheme.textMuted)
                    Spacer()
                    Button(logErrorsOnly ? "Errors" : "All") { logErrorsOnly.toggle() }
                        .font(.caption)
                    Button(logsCopied ? "Copied" : "Copy") {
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
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if filteredEntries.isEmpty {
                            Text("Empty")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundColor(PokeTheme.textMuted)
                        } else {
                            ForEach(filteredEntries) { entry in
                                Text("[\(entry.level.rawValue)] \(entry.message)")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundColor(logColor(entry))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 128)
                .padding(12)
                .background(PokeTheme.cardInset)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.cardBorder, lineWidth: 1))
                .cornerRadius(8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(12)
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
            return PokeTheme.pokeAmber
        }
        return PokeTheme.textMuted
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

struct KeycapBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, design: .monospaced))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundColor(PokeTheme.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(PokeTheme.cardInset)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(6)
    }
}

struct ConnectionKeyValueRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(PokeTheme.textMuted)
            Spacer()
            Text(value)
                .font(.system(size: 12, design: .monospaced))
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
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height)
                let center = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
                let outerR = side * 0.48
                let nodeColor = connected ? PokeTheme.statusGreen : PokeTheme.pokeAmber

                ZStack {
                    Circle()
                        .stroke(connected ? PokeTheme.statusGreen : PokeTheme.cardBorder, lineWidth: 1.5)
                        .frame(width: outerR * 2 + 5, height: outerR * 2 + 5)

                    Circle()
                        .fill(Color(red: 232/255, green: 236/255, blue: 242/255))
                        .frame(width: outerR * 2, height: outerR * 2)
                        .overlay(
                            VStack(spacing: 0) {
                                Color(red: 214/255, green: 60/255, blue: 64/255)
                                Color.clear
                            }
                            .clipShape(Circle())
                        )

                    Rectangle()
                        .fill(PokeTheme.bgDeep)
                        .frame(width: outerR * 2 - 4, height: 14)

                    Circle()
                        .stroke(PokeTheme.bgDeep, lineWidth: 4)
                        .frame(width: outerR * 2, height: outerR * 2)

                    HStack {
                        Circle()
                            .fill(nodeColor)
                            .frame(width: 6, height: 6)
                            .padding(3)
                            .background(PokeTheme.bgDeep)
                            .clipShape(Circle())
                        Spacer()
                        Circle()
                            .fill(nodeColor)
                            .frame(width: 6, height: 6)
                            .padding(3)
                            .background(PokeTheme.bgDeep)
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
                    .cornerRadius(8)
                    .padding(3)
                    .background(PokeTheme.bgDeep)
                    .cornerRadius(11)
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
                Color(red: 238/255, green: 240/255, blue: 245/255)
            }
            .clipShape(Circle())
            Rectangle().fill(PokeTheme.bgDeep).frame(height: 2)
            Circle().stroke(PokeTheme.bgDeep, lineWidth: 1.5)
            Circle().fill(PokeTheme.bgDeep).frame(width: 7, height: 7)
            Circle().fill(Color.white).frame(width: 3.5, height: 3.5)
        }
    }
}

struct PinTilesView: View {
    let pin: String

    var body: some View {
        HStack(spacing: 6) {
            Text("PIN")
                .font(.system(size: 12))
                .foregroundColor(PokeTheme.textMuted)
            ForEach(Array(pin.enumerated()), id: \.offset) { _, ch in
                Text(String(ch))
                    .font(.system(size: 16, weight: .semibold, design: .monospaced))
                    .foregroundColor(PokeTheme.textPrimary)
                    .frame(width: 24, height: 28)
                    .background(PokeTheme.cardInset)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(PokeTheme.cardBorder, lineWidth: 1))
                    .cornerRadius(6)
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
                ctx.fill(p, with: .color(active ? PokeTheme.pokeRed : PokeTheme.cardBorder))
            }
            func fillDot(_ cx: CGFloat, _ cy: CGFloat, _ rad: CGFloat, _ active: Bool) {
                let p = Circle().path(in: CGRect(x: cx - rad, y: cy - rad, width: rad * 2, height: rad * 2))
                ctx.fill(p, with: .color(active ? PokeTheme.pokeRed : PokeTheme.cardBorder))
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
                    ctx.fill(dot, with: .color(moved ? PokeTheme.pokeRed : PokeTheme.textMuted))
                }

                let fc = CGPoint(x: size.width - 42, y: 38)
                fillDot(fc.x + 11, fc.y, 5, isOn(0))
                fillDot(fc.x, fc.y + 11, 5, isOn(1))
                fillDot(fc.x, fc.y - 11, 5, isOn(2))
                fillDot(fc.x - 11, fc.y, 5, isOn(3))
        }
    }
}

struct ButtonGroupRowView: View {
    let title: String
    let items: [(UInt32, String)]
    let mask: UInt32

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(PokeTheme.textMuted)
            HStack(spacing: 4) {
                ForEach(items, id: \.0) { bit, label in
                    let active = (mask & (1 << bit)) != 0
                    Text(label)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundColor(active ? .white : PokeTheme.textMuted)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(active ? PokeTheme.pokeRed : PokeTheme.cardInset)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? PokeTheme.pokeRed : PokeTheme.cardBorder, lineWidth: 1))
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
                    .stroke(moved ? PokeTheme.pokeRed : PokeTheme.cardBorder, lineWidth: 1)
                    .frame(width: 20, height: 20)
                Circle()
                    .fill(moved ? PokeTheme.pokeRed : PokeTheme.textMuted)
                    .frame(width: 6, height: 6)
                    .offset(x: nx * 6.0, y: ny * 6.0)
            }
            Text(label)
                .font(.system(size: 10.5, design: .monospaced))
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
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(value > 10 ? PokeTheme.pokeRed : PokeTheme.textMuted)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(PokeTheme.cardSurface)
                    .frame(width: 30, height: 7)
                RoundedRectangle(cornerRadius: 3)
                    .fill(PokeTheme.pokeRed)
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
            .font(.system(size: 11.5, weight: .medium))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundColor(fg)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(bg)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(6)
    }
}

struct UpdateBannerView: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        switch updater.status {
        case .available(let version, _, let url):
            HStack(spacing: 10) {
                Text("Update available: \(version)")
                    .font(.caption)
                    .foregroundColor(PokeTheme.pokeAmber)
                Spacer()
                Button("Install update") { updater.downloadAndInstall(from: url) }
                    .font(.caption)
                    .buttonStyle(.borderedProminent)
                    .tint(PokeTheme.pokeRed)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.pokeAmber.opacity(0.6), lineWidth: 1))
            .cornerRadius(8)
        case .downloading(let progress):
            HStack(spacing: 10) {
                Text("Downloading update (\(Int(progress * 100))%)…")
                    .font(.caption)
                    .foregroundColor(PokeTheme.textSecondary)
                ProgressView(value: progress)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(8)
        case .readyToRelaunch:
            HStack(spacing: 10) {
                Text("Update staged, relaunching…")
                    .font(.caption)
                    .foregroundColor(PokeTheme.statusGreen)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.statusGreen.opacity(0.6), lineWidth: 1))
            .cornerRadius(8)
        default:
            EmptyView()
        }
    }
}

struct PermissionsBannerView: View {
    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        if !permissions.hasAccessibility {
            HStack(spacing: 10) {
                Text("Accessibility permission required for input.")
                    .font(.caption)
                    .foregroundColor(PokeTheme.pokeAmber)
                Button("Grant access") { permissions.requestAccessibility() }
                    .font(.caption)
                Spacer()
                Button("Reset entries") { permissions.resetOldAccessibilityEntries() }
                    .font(.caption)
                Button("Refresh") { permissions.refresh(logResult: true) }
                    .font(.caption)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.pokeAmber.opacity(0.6), lineWidth: 1))
            .cornerRadius(8)
        }
    }
}

struct MenuBarQuickView: View {
    @ObservedObject var controller: HostController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                MiniPokeballBadge().frame(width: 18, height: 18)
                Text("PokePad Host")
                    .font(.headline)
                Spacer()
                StatusDotLabel(
                    text: controller.connectedDeviceName ?? (controller.isRunning ? "Standby" : "Stopped"),
                    dotColor: controller.connectedDeviceName != nil ? PokeTheme.statusGreen : PokeTheme.textMuted
                )
            }

            PinTilesView(pin: controller.advertiser.currentPin)

            HStack {
                Button("Open Window") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Button(controller.isRunning ? "Stop host" : "Start host") {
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
    @ObservedObject var updater: AppUpdater

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Streaming")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(PokeTheme.textPrimary)
                Picker("Capture", selection: $captureService.selectedMode) {
                    ForEach(CaptureMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                Toggle("Input-only mode", isOn: $controller.inputOnlyMode)
                Toggle("720p (Off = 1080p)", isOn: $controller.resolution720p)
                HStack(spacing: 8) {
                    Toggle("Stream audio (Opus)", isOn: $controller.audioEnabled)
                    Spacer()
                    StatusDotLabel(
                        text: controller.audioEncoder.isOpusAvailable ? "Opus ready" : "Opus missing",
                        dotColor: controller.audioEncoder.isOpusAvailable ? PokeTheme.statusGreen : PokeTheme.pokeAmber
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
                    Text("Keymap")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(PokeTheme.textPrimary)
                    Spacer()
                    Button("Reset defaults") { controller.resetKeyMap() }
                        .font(.caption)
                }
                Picker("Emulator", selection: $controller.selectedEmulator) {
                    ForEach(EmulatorId.allCases) { emu in
                        Text(emu.rawValue).tag(emu)
                    }
                }
                Text(controller.selectedEmulator.hint)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(PokeTheme.textSecondary)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 8)], spacing: 8) {
                    ForEach(GamepadButton.editableButtons, id: \.rawValue) { btn in
                        let currentCode = controller.activeKeyMap.bindings[btn.rawValue] ?? KeyMapProfile.selectableKeys[0].code
                        HStack {
                            Text(btn.label)
                                .font(.caption.weight(.medium))
                                .frame(width: 72, alignment: .leading)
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
                        .padding(8)
                        .background(PokeTheme.cardInset)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(PokeTheme.cardBorder, lineWidth: 1))
                        .cornerRadius(6)
                    }
                }

                Divider()
                HStack {
                    Text("Trusted devices (\(controller.pairedDevices.count))")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(PokeTheme.textPrimary)
                    Spacer()
                    Button("Refresh") { controller.refreshPairedDevices() }
                        .font(.caption)
                }
                if controller.pairedDevices.isEmpty {
                    Text("No paired devices saved.")
                        .font(.caption)
                        .foregroundColor(PokeTheme.textMuted)
                } else {
                    ForEach(controller.pairedDevices) { dev in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(dev.name).font(.caption.weight(.medium)).foregroundColor(PokeTheme.textPrimary)
                                Text(dev.id).font(.system(size: 10.5, design: .monospaced)).foregroundColor(PokeTheme.textMuted)
                            }
                            Spacer()
                            Button("Revoke") { controller.revokeDevice(id: dev.id) }
                                .font(.caption)
                        }
                        .padding(8)
                        .background(PokeTheme.cardInset)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(PokeTheme.cardBorder, lineWidth: 1))
                        .cornerRadius(6)
                    }
                }

                Divider()
                Text("Permissions")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(PokeTheme.textPrimary)
                HStack(spacing: 8) {
                    StatusDotLabel(
                        text: controller.permissions.hasAccessibility ? "Accessibility ready" : "Accessibility required",
                        dotColor: controller.permissions.hasAccessibility ? PokeTheme.statusGreen : PokeTheme.pokeRed
                    )
                    Spacer()
                    Button("Grant access") { controller.permissions.requestAccessibility() }
                        .font(.caption)
                    Button("Refresh") { controller.permissions.refresh(logResult: true) }
                        .font(.caption)
                    Button("Local Network") { controller.permissions.openLocalNetworkPane() }
                        .font(.caption)
                }
                Divider()
                Text("Updates")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(PokeTheme.textPrimary)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("PokePad Host \(updater.currentVersion) (\(updater.currentBuildSha))")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(PokeTheme.textPrimary)
                        Text(updateStatusLabel)
                            .font(.caption)
                            .foregroundColor(updateStatusColor)
                    }
                    Spacer()
                    switch updater.status {
                    case .checking, .downloading:
                        ProgressView()
                            .controlSize(.small)
                    case .available(_, _, let url):
                        Button("Install update") { updater.downloadAndInstall(from: url) }
                            .buttonStyle(.borderedProminent)
                            .tint(PokeTheme.pokeRed)
                    default:
                        Button("Check for updates") { updater.checkForUpdates() }
                            .font(.caption)
                    }
                }
                .padding(10)
                .background(PokeTheme.cardInset)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.cardBorder, lineWidth: 1))
                .cornerRadius(8)

                Spacer(minLength: 4)
            }
        }
        .task {
            await captureService.refreshAvailableWindows()
        }
    }

    private var updateStatusLabel: String {
        switch updater.status {
        case .idle: return "Ready to check GitHub releases"
        case .checking: return "Checking GitHub..."
        case .upToDate(let ref): return "Up to date (\(ref))"
        case .available(let ver, _, _): return "Update available: \(ver)"
        case .downloading(let p): return "Downloading (\(Int(p * 100))%)"
        case .readyToRelaunch: return "Relaunching..."
        case .error(let msg): return msg
        }
    }

    private var updateStatusColor: Color {
        switch updater.status {
        case .available: return PokeTheme.pokeAmber
        case .upToDate: return PokeTheme.statusGreen
        case .error: return PokeTheme.pokeRed
        default: return PokeTheme.textMuted
        }
    }
}

struct LauncherTabView: View {
    @ObservedObject var launcher: EmulatorLauncher
    @State private var gameSearch: String = ""

    private var filteredGames: [LocalGameFile] {
        let query = gameSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return launcher.games }
        return launcher.games.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.ext.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Emulators (\(launcher.installedEmulators.count))")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(PokeTheme.textPrimary)
                    Spacer()
                    Button("Refresh") { launcher.scanEmulators() }
                        .font(.caption)
                    Button("Pick folder") { launcher.pickGamesFolder() }
                }
                if let folder = launcher.gamesFolderURL {
                    Text(folder.path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(PokeTheme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if launcher.installedEmulators.isEmpty {
                    Text("No supported emulators found in /Applications.")
                        .font(.caption)
                        .foregroundColor(PokeTheme.textMuted)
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
                        Text("Games (\(filteredGames.count)/\(launcher.games.count))")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        TextField("Search", text: $gameSearch)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .frame(width: 180)
                    }
                    VStack(alignment: .leading, spacing: 6) {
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
                Spacer()
            }
        }
    }
}

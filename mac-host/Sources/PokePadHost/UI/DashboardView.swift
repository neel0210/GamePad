import AppKit
import SwiftUI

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

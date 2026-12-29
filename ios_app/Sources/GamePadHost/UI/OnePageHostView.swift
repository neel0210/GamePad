#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftUI

struct OnePageHostView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var advertiser: HostDiscoveryAdvertiser
    @ObservedObject var permissions: PermissionsManager

    @State private var showSettingsSheet = false
    @State private var settingsInitialTab: MacSettingsTab = .general
    @State private var selectedTarget: MapperTarget?
    @State private var pendingConflict: (keyCode: UInt16, conflictingLabel: String)?
    @State private var keyMonitor: Any?

    private var isPaired: Bool {
        controller.connectedDeviceName != nil
    }

    private var showQrInHero: Bool {
        !isPaired || controller.forcePairMode
    }

    private var statusInfo: (text: String, color: Color) {
        if !controller.isRunning {
            return ("Host stopped", HostTheme.textSecondary)
        }
        guard let name = controller.connectedDeviceName else {
            return ("Waiting to pair", HostTheme.textSecondary)
        }
        switch controller.connectionHealth {
        case .connected:
            return ("\(name) · Connected", HostTheme.statusGreen)
        case .stale:
            return ("\(name) · Quiet", HostTheme.accentAmber)
        case .disconnected:
            return ("\(name) · Lost", HostTheme.action)
        case .standby:
            return ("\(name) · Standby", HostTheme.textSecondary)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                topBar
                if let err = controller.lastError {
                    SurfacePanel(padding: 12) {
                        HStack {
                            StatusDotLabel(text: err, dotColor: HostTheme.action)
                            Spacer()
                            Button("Dismiss") { controller.lastError = nil }
                                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                        }
                    }
                }
                UpdateBannerView(updater: controller.updater)

                if let peerNotice = controller.peerVersionNotice {
                    peerVersionBanner(peerNotice)
                }

                if !permissions.hardCheckReport.allPassed {
                    accessibilityBanner
                }

                if showQrInHero {
                    qrHeroCard
                } else {
                    controllerHeroCard
                }

                if controller.isProUnlocked {
                    playersCard
                }

                bottomCardsRow
            }
            .padding(24)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HostTheme.canvas.ignoresSafeArea())
        .sheet(isPresented: $showSettingsSheet) {
            SettingsSheetView(
                controller: controller,
                powerLogin: controller.powerLogin,
                updater: controller.updater,
                permissions: permissions,
                logger: HostLogger.shared,
                initialTab: settingsInitialTab
            )
            .id(settingsInitialTab)
        }
        .onAppear { installKeyCapture() }
        .onDisappear { removeKeyCapture() }
        .onReceive(controller.licenseStore.$pendingDeepLinkKey) { pending in
            if pending != nil {
                settingsInitialTab = .general
                showSettingsSheet = true
            }
        }
    }

    // MARK: - Top Bar
    private var topBar: some View {
        HStack(spacing: 12) {
            Text("GamePad Host")
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(HostTheme.textPrimary)

            if controller.isProUnlocked {
                Text("PRO")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.8)
                    .foregroundColor(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(HostTheme.shell)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(HostTheme.shellAccent, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            StatusDotLabel(text: statusInfo.text, dotColor: statusInfo.color)
                .padding(.leading, 4)

            Spacer()

            Button(controller.injectionEnabled ? "Pause input" : "Resume input") {
                controller.injectionEnabled.toggle()
            }
            .buttonStyle(CleanSecondaryButtonStyle())

            Button {
                settingsInitialTab = .general
                showSettingsSheet = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(CleanSecondaryButtonStyle())
            .help("Settings")
            .accessibilityLabel("Settings")
        }
    }

    @ViewBuilder
    private func peerVersionBanner(_ notice: PeerVersionNotice) -> some View {
        let msg = notice.hostIsOlder
            ? "Host v\(notice.hostVersion) is older than Remote v\(notice.remoteVersion) — update GamePad Host"
            : "Remote app v\(notice.remoteVersion) is older than Host v\(notice.hostVersion) — update phone/tablet app"
        SurfacePanel(padding: 12) {
            HStack(spacing: 10) {
                StatusDotLabel(text: msg, dotColor: HostTheme.accentAmber)
                Spacer(minLength: 8)
                if notice.hostIsOlder {
                    if case .available(_, _, let url, let sigUrl) = controller.updater.status {
                        Button("Install Update") { controller.updater.downloadAndInstall(from: url, sigUrl: sigUrl) }
                            .buttonStyle(CleanActionButtonStyle(compact: true))
                    } else {
                        Button("Check Update") { controller.updater.checkForUpdates() }
                            .buttonStyle(CleanActionButtonStyle(compact: true))
                    }
                }
                Button("Dismiss") { controller.peerVersionNotice = nil }
                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
            }
        }
    }

    private var accessibilityBanner: some View {
        let missing = permissions.shortMissingNames
        let label = missing.isEmpty ? "Permissions check pending" : "Permissions needed: \(missing.joined(separator: ", "))"
        return SurfacePanel(padding: 12) {
            HStack(spacing: 10) {
                StatusDotLabel(text: label, dotColor: HostTheme.action)
                Spacer(minLength: 8)
                Button("Grant Access") { permissions.fixFirstMissing() }
                    .buttonStyle(CleanActionButtonStyle(compact: true))
                Button(permissions.isRunningHardCheck ? "Checking…" : "Check") {
                    permissions.runHardCheck(interactive: true)
                }
                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                .disabled(permissions.isRunningHardCheck)
                Button("Settings") {
                    settingsInitialTab = .permissions
                    showSettingsSheet = true
                }
                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
            }
        }
    }

    // MARK: - Hero Area
    private var qrHeroCard: some View {
        SurfacePanel(padding: 24) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 28) {
                    qrCodeTile(size: 196)
                    qrPairingDetails
                    Spacer(minLength: 0)
                }
                VStack(alignment: .center, spacing: 18) {
                    qrCodeTile(size: 180)
                    qrPairingDetails
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func qrCodeTile(size: CGFloat) -> some View {
        if let qr = advertiser.qrImage {
            Image(nsImage: qr)
                .resizable()
                .interpolation(.none)
                .frame(width: size, height: size)
                .padding(10)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 12)
                .fill(HostTheme.surfaceInset)
                .frame(width: size + 20, height: size + 20)
        }
    }

    private var qrPairingDetails: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Pair your phone")
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(HostTheme.textPrimary)

            Text("Open GamePad on iPhone, iPad, or Android and scan this code, or enter the PIN:")
                .font(.system(size: 13))
                .foregroundColor(HostTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            PinTilesView(pin: advertiser.currentPin)

            let port = advertiser.listeningPort == 0 ? 47890 : advertiser.listeningPort
            Text("\(advertiser.lanIp):\(String(port)) · Same Wi-Fi required")
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(HostTheme.textSecondary)

            HStack(spacing: 10) {
                Button("New PIN") {
                    advertiser.regeneratePairingCode()
                    HostLogger.shared.log("Regenerated pairing PIN")
                }
                .buttonStyle(CleanSecondaryButtonStyle())

                if isPaired {
                    Button("Show controller") {
                        controller.forcePairMode = false
                    }
                    .buttonStyle(CleanSecondaryButtonStyle())
                }
            }
        }
    }

    private var controllerHeroCard: some View {
        SurfacePanel(padding: 24) {
            VStack(spacing: 16) {
                HandheldControllerView(
                    mask: controller.lastButtons,
                    gamepad: controller.lastGamepad,
                    keyMap: controller.activeKeyMap,
                    selected: selectedTarget,
                    onSelect: { target in
                        pendingConflict = nil
                        selectedTarget = (selectedTarget == target) ? nil : target
                    }
                )

                Divider().overlay(HostTheme.border)

                if let target = selectedTarget {
                    remapBar(for: target)
                } else {
                    liveTelemetryBar
                }
            }
        }
    }

    private var liveTelemetryBar: some View {
        let upMin = controller.uptimeSeconds / 60
        let upSec = controller.uptimeSeconds % 60
        let session = String(format: "%02d:%02d", upMin, upSec)
        return HStack(spacing: 24) {
            Text("\(Int(controller.packetsPerSecond))/s · \(session)")
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundColor(HostTheme.textSecondary)
            Spacer()
            Text("Click any button to remap")
                .font(.system(size: 12.5))
                .foregroundColor(HostTheme.textSecondary)
        }
    }

    @ViewBuilder
    private func remapBar(for target: MapperTarget) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                let code = currentBindingCode(for: target)
                let keyLabel = code.map { KeyMapProfile.keyGlyph(for: $0).full } ?? "Unassigned"
                (Text("\(target.displayName) sends \(keyLabel)")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(HostTheme.textPrimary)
                + Text(" — Press a key to bind, or Esc to finish.")
                    .font(.system(size: 12.5))
                    .foregroundColor(HostTheme.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Done") {
                    pendingConflict = nil
                    selectedTarget = nil
                }
                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
            }

            if controller.selectedEmulator.supportsAnalogSticks {
                let stickChoices = stickOptions(for: target)
                if !stickChoices.isEmpty {
                    HStack(spacing: 8) {
                        Text("Stick:")
                            .font(.caption)
                            .foregroundColor(HostTheme.textSecondary)
                        ForEach(stickChoices, id: \.bit) { opt in
                            Button(opt.title) {
                                pendingConflict = nil
                                if opt.bit == GamepadButton.l3.rawValue { selectedTarget = .button(.l3) }
                                else if opt.bit == GamepadButton.r3.rawValue { selectedTarget = .button(.r3) }
                                else if (21...24).contains(opt.bit) { selectedTarget = .leftStickDirection(opt.bit) }
                                else { selectedTarget = .rightStickDirection(opt.bit) }
                            }
                            .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(target.rawBit == opt.bit ? HostTheme.action : .clear, lineWidth: 1.5)
                            )
                        }
                    }
                }
            }

            if let conflict = pendingConflict {
                let keyName = KeyMapProfile.keyGlyph(for: conflict.keyCode).full
                HStack(spacing: 10) {
                    Text("\(keyName) is already used by \(conflict.conflictingLabel). Assign anyway?")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(HostTheme.accentAmber)
                    Spacer()
                    Button("Assign anyway") {
                        controller.updateKeyBinding(rawBit: target.rawBit, keyCode: conflict.keyCode)
                        pendingConflict = nil
                    }
                    .buttonStyle(CleanActionButtonStyle(compact: true))
                    Button("Cancel") { pendingConflict = nil }
                        .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                }
            }
        }
    }

    // MARK: - Compact Bottom Row (Phone, Controls)
    private var bottomCardsRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                phoneCard.frame(minWidth: 280)
                controlsCard.frame(minWidth: 280)
            }
            VStack(spacing: 16) {
                phoneCard
                controlsCard
            }
        }
    }

    /// Phase 4 pairing screen: connected phones with player slot,
    /// transport, per-player keymap picker and kick. macOS has no
    /// virtual gamepad API, so players route via keymaps (stated
    /// in the card, not hidden).
    private var playersCard: some View {
        SurfacePanel(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Players (\(controller.connectedDevices.count)/\(controller.maxAllowedPlayers))")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(HostTheme.textPrimary)
                    Spacer()
                    Button("Add player") {
                        controller.forcePairMode = true
                    }
                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                    .disabled(controller.connectedDevices.count >= controller.maxAllowedPlayers)
                    .help("Open pairing for the next player (P1–P4)")
                }
                if controller.connectedDevices.isEmpty {
                    Text("No phones connected. Pair up to 4 phones (P1–P4) — each gets its own player slot.")
                        .font(.system(size: 12))
                        .foregroundColor(HostTheme.textSecondary)
                }
                ForEach(controller.connectedDevices) { dev in
                    HStack(spacing: 8) {
                        Text("P\(dev.slot) \(dev.name) · \(dev.peerIp) · \(dev.transport.rawValue)")
                            .font(.system(size: 12.5))
                            .foregroundColor(HostTheme.textPrimary)
                        Spacer()
                        Picker("", selection: Binding(
                            get: { dev.emulator },
                            set: { controller.setPlayerEmulator(slot: dev.slot, emulator: $0) }
                        )) {
                            ForEach(EmulatorId.allCases) { emu in
                                Text(emu.shortLabel).tag(emu)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 130)
                        Button("Kick") {
                            controller.disconnectDevice(id: dev.deviceId, reason: "Kicked from host")
                        }
                        .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                    }
                }
                Text("macOS has no virtual gamepad API — each player uses their own keymap above. Virtual Xbox pads are Windows + ViGEmBus only.")
                    .font(.system(size: 11))
                    .foregroundColor(HostTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var phoneCard: some View {
        SurfacePanel(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Phone")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(HostTheme.textPrimary)
                    Spacer()
                    if let endpoint = controller.connectedPeerEndpoint {
                        Text(endpoint)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(HostTheme.textSecondary)
                    }
                }

                PinTilesView(pin: advertiser.currentPin, compact: true)

                HStack(spacing: 8) {
                    Button("New PIN") {
                        advertiser.regeneratePairingCode()
                        HostLogger.shared.log("Regenerated pairing PIN")
                    }
                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))

                    Button("USB") {
                        advertiser.setupAdbUsbBridge { result in
                            if case .failure(let err) = result {
                                DispatchQueue.main.async {
                                    controller.lastError = err.localizedDescription
                                }
                            } else {
                                DispatchQueue.main.async {
                                    controller.lastError = nil
                                }
                            }
                        }
                    }
                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))

                    if isPaired && !controller.forcePairMode {
                        Button("Show QR") { controller.forcePairMode = true }
                            .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                    }

                    Spacer()

                    Button("Disconnect") { controller.disconnectSession() }
                        .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                        .disabled(!isPaired)
                }

                StatusDotLabel(
                    text: advertiser.usbStatus,
                    dotColor: advertiser.usbStatusIsReady ? HostTheme.statusGreen : HostTheme.accentAmber
                )
                Text("macOS: USB tethering needs a driver for most Android phones, so the ADB tunnel is the main wired path. If a tethering interface appears, it is used automatically.")
                    .font(.system(size: 11))
                    .foregroundColor(HostTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var controlsCard: some View {
        SurfacePanel(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Controls")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(HostTheme.textPrimary)
                    Spacer()
                    Button("Reset") {
                        pendingConflict = nil
                        controller.resetKeyMap()
                    }
                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                }

                Picker("", selection: $controller.selectedEmulator) {
                    ForEach(EmulatorId.allCases) { emu in
                        Text(emu.rawValue).tag(emu)
                    }
                }
                .labelsHidden()

                HStack(spacing: 8) {
                    let allReady = permissions.hardCheckReport.allPassed
                    let missingCount = permissions.shortMissingNames.count
                    let cardLabel = allReady
                        ? (permissions.hardCheckReport.loopbackLatencyMs.map { String(format: "HID ready (%.0f ms)", $0) } ?? "HID ready")
                        : "Missing \(missingCount) perm\(missingCount == 1 ? "" : "s")"
                    StatusDotLabel(
                        text: cardLabel,
                        dotColor: allReady ? HostTheme.statusGreen : HostTheme.action
                    )
                    Spacer()
                    if !allReady {
                        Button("Fix") {
                            settingsInitialTab = .permissions
                            showSettingsSheet = true
                        }
                        .buttonStyle(CleanActionButtonStyle(compact: true))
                    } else {
                        Button("Test key") { controller.testInjectKey() }
                            .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                        Button(permissions.isRunningHardCheck ? "…" : "Check") {
                            permissions.runHardCheck(interactive: true)
                        }
                        .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                        .disabled(permissions.isRunningHardCheck)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Key capture helpers
    private func stickOptions(for target: MapperTarget) -> [(bit: Int, title: String)] {
        switch target {
        case .button(.l3), .leftStickDirection:
            return [(GamepadButton.l3.rawValue, "Click L3"), (21, "Up"), (22, "Down"), (23, "Left"), (24, "Right")]
        case .button(.r3), .rightStickDirection:
            return [(GamepadButton.r3.rawValue, "Click R3"), (25, "Up"), (26, "Down"), (27, "Left"), (28, "Right")]
        default:
            return []
        }
    }

    private func currentBindingCode(for target: MapperTarget) -> UInt16? {
        controller.activeKeyMap.bindings[target.rawBit]
    }

    private func installKeyCapture() {
        removeKeyCapture()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let target = selectedTarget else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if mods.contains(.command) || mods.contains(.control) || mods.contains(.option) {
                return event
            }
            if let firstResp = NSApp.keyWindow?.firstResponder,
               firstResp is NSTextView || firstResp is NSTextField {
                return event
            }
            let code = UInt16(event.keyCode)
            if Int(code) == kVK_Escape {
                pendingConflict = nil
                selectedTarget = nil
                return nil
            }
            if let conflicting = findConflict(for: code, excludingRawBit: target.rawBit) {
                pendingConflict = (code, conflicting)
            } else {
                pendingConflict = nil
                controller.updateKeyBinding(rawBit: target.rawBit, keyCode: code)
            }
            return nil
        }
    }

    private func removeKeyCapture() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func findConflict(for keyCode: UInt16, excludingRawBit: Int) -> String? {
        for (bit, assigned) in controller.activeKeyMap.bindings where bit != excludingRawBit && assigned == keyCode {
            if let btn = GamepadButton(rawValue: bit) { return btn.label }
            if (25...28).contains(bit) {
                return MapperTarget.rightStickDirection(bit).displayName
            }
            return MapperTarget.leftStickDirection(bit).displayName
        }
        return nil
    }
}
#endif

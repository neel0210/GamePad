import AppKit
import Carbon.HIToolbox
import SwiftUI

struct OnePageHostView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var advertiser: HostDiscoveryAdvertiser
    @ObservedObject var permissions: PermissionsManager
    @ObservedObject var launcher: EmulatorLauncher

    @State private var showSettingsSheet = false
    @State private var settingsInitialTab: MacSettingsTab = .general
    @State private var selectedTarget: MapperTarget?
    @State private var pendingConflict: (keyCode: UInt16, conflictingLabel: String)?
    @State private var keyMonitor: Any?
    @State private var gameSearch = ""
    @State private var showSearch = false
    @FocusState private var searchFocused: Bool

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

    private var filteredGames: [LocalGameFile] {
        let q = gameSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return launcher.games }
        return launcher.games.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.ext.localizedCaseInsensitiveContains(q)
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
        .background(
            Button("") {
                showSearch = true
                searchFocused = true
            }
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0)
        )
    }

    // MARK: - Top Bar
    private var topBar: some View {
        HStack(spacing: 12) {
            Text("GamePad Host")
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(HostTheme.textPrimary)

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
            : "Android Remote v\(notice.remoteVersion) is older than Host v\(notice.hostVersion) — update phone app"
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

            Text("Open GamePad on Android and scan this code, or enter the PIN:")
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

    // MARK: - Compact Bottom Row (Phone, Games, Controls)
    private var bottomCardsRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                phoneCard.frame(minWidth: 230)
                gamesCard.frame(minWidth: 230)
                controlsCard.frame(minWidth: 230)
            }
            VStack(spacing: 16) {
                phoneCard
                gamesCard
                controlsCard
            }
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
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var gamesCard: some View {
        SurfacePanel(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Games")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(HostTheme.textPrimary)
                    Spacer()
                    Button("Choose folder") { launcher.pickGamesFolder() }
                        .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                }

                if showSearch || !gameSearch.isEmpty {
                    TextField("Search", text: $gameSearch)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .focused($searchFocused)
                }

                if launcher.games.isEmpty {
                    Text("Switch, 3DS, DS, GBA, GC/Wii, PS1–PS3, PSP & retro ROMs.")
                        .font(.caption)
                        .foregroundColor(HostTheme.textSecondary)
                } else {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(filteredGames.prefix(20)) { game in
                                let chosen = launcher.emulatorChoice(for: game)
                                HStack(spacing: 8) {
                                    Text(game.title)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(HostTheme.textPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    Picker("", selection: Binding(
                                        get: { chosen },
                                        set: { launcher.setEmulatorChoice($0, for: game) }
                                    )) {
                                        ForEach(EmulatorId.allCases) { emu in
                                            Text(emu.shortLabel).tag(emu)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 86)

                                    Button("Play") {
                                        controller.selectedEmulator = chosen
                                        if let app = launcher.installedApp(for: chosen) {
                                            launcher.launch(emulator: app, game: game)
                                        } else {
                                            controller.lastError = "\(chosen.shortLabel) is not installed on this Mac"
                                        }
                                    }
                                    .buttonStyle(CleanActionButtonStyle(compact: true))
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 112)
                }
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

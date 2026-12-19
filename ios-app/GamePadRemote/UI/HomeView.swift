import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var model: AppModel

    var onPairHost: (DiscoveredHost) -> Void
    var onOpenScanner: () -> Void
    var onOpenRemote: () -> Void

    @State private var showPinChooser = false
    @State private var manualIp = ""
    @State private var manualPort = "47890"
    @State private var showLayoutEditor = false
    @State private var presetName = ""
    @State private var showSavePreset = false
    @State private var pendingPairHost: DiscoveredHost?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GamePadHeader(
                    title: "GamePad Remote",
                    subtitle: "Wi-Fi gamepad for your Mac or PC"
                )
                connectionCard
                if let notice = model.peerVersionNotice {
                    peerVersionCard(notice)
                }
                if let error = model.connectionError {
                    errorCard(error)
                }
                startPlayingCard
                hostsCard
                layoutCard
                gameProfileCard
                presetsCard
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(16)
        }
        .background(AppPalette.bgDeep)
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            model.discovery.startDiscovery()
            model.attemptAutoReconnect()
        }
        .sheet(isPresented: $showPinChooser, onDismiss: {
            if let host = pendingPairHost {
                pendingPairHost = nil
                onPairHost(host)
            }
        }) {
            pinChooserSheet
        }
        .sheet(isPresented: $showLayoutEditor) {
            LayoutEditorView()
                .environmentObject(model)
        }
        .alert("Save preset", isPresented: $showSavePreset) {
            TextField("Preset name", text: $presetName)
            Button("Save") {
                model.savePreset(rawName: presetName)
                presetName = ""
            }
            Button("Cancel", role: .cancel) { presetName = "" }
        } message: {
            Text("Save the current layout, dead zone, sensitivity, and theme as a preset.")
        }
    }

    private var activeDiscovery: HostDiscoveryManager { model.discovery }

    private var connectionCard: some View {
        SectionCard {
            HStack(spacing: 12) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 12, height: 12)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusTitle)
                        .font(.headline)
                        .foregroundColor(AppPalette.textPrimary)
                    Text(statusSubtitle)
                        .font(.subheadline)
                        .foregroundColor(AppPalette.textSecondary)
                }
                Spacer()
                if model.connectionState == .connected {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(String(format: "%.0f ms", model.latencyMs))
                            .font(.headline.monospacedDigit())
                            .foregroundColor(AppPalette.emerald)
                        Text("round trip")
                            .font(.caption)
                            .foregroundColor(AppPalette.textMuted)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(16)
        }
    }

    private var statusColor: Color {
        switch model.connectionState {
        case .connected: return AppPalette.emerald
        case .connecting, .reconnecting: return .orange
        case .disconnected: return AppPalette.textMuted
        }
    }

    private var statusTitle: String {
        switch model.connectionState {
        case .connected: return "Connected"
        case .connecting: return "Connecting…"
        case .reconnecting: return "Reconnecting…"
        case .disconnected: return model.trustedHosts.isEmpty ? "Not paired yet" : "Disconnected"
        }
    }

    private var statusSubtitle: String {
        if let name = model.activeHostName, model.connectionState != .disconnected {
            return name
        }
        if let ip = activeDiscovery.localWifiIp {
            return "This device: \(ip) · same Wi-Fi as your computer"
        }
        return "Keep this device and your computer on the same Wi-Fi network."
    }

    private func peerVersionCard(_ notice: PeerVersionNotice) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(notice.localIsOlder ? "Update GamePad Remote" : "Update GamePad Host")
                    .font(.headline)
                    .foregroundColor(AppPalette.textPrimary)
                Text(
                    notice.localIsOlder
                        ? "Host is v\(notice.peerVersion), this app is v\(notice.localVersion). Rebuild the iOS app from the latest source to update."
                        : "This app is v\(notice.localVersion), host is v\(notice.peerVersion). Update GamePad Host on your computer."
                )
                .font(.subheadline)
                .foregroundColor(AppPalette.textSecondary)
                Button("Dismiss") { model.dismissPeerVersionNotice() }
            }
            .padding(16)
        }
    }

    private func errorCard(_ error: String) -> some View {
        SectionCard {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(AppPalette.accentRed)
                    .accessibilityHidden(true)
                Text(error)
                    .font(.subheadline)
                    .foregroundColor(AppPalette.textPrimary)
                Spacer()
                Button("Dismiss") { model.connectionError = nil }
                    .font(.subheadline)
            }
            .padding(16)
        }
    }

    private var startPlayingCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Start playing")
                    .font(.headline)
                    .foregroundColor(AppPalette.textPrimary)
                Text("1. Open GamePad Host on your Mac or PC.\n2. Keep both devices on the same Wi-Fi network.\n3. Scan the QR code or enter the 6-digit PIN.")
                    .font(.subheadline)
                    .foregroundColor(AppPalette.textSecondary)
                HStack(spacing: 12) {
                    Button {
                        onOpenScanner()
                    } label: {
                        Label("Scan QR code", systemImage: "qrcode.viewfinder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppPalette.accentRed)
                    Button {
                        showPinChooser = true
                    } label: {
                        Label("Enter 6-digit PIN", systemImage: "number")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                if model.connectionState == .connected {
                    Button {
                        onOpenRemote()
                    } label: {
                        Label("Open controller", systemImage: "gamecontroller.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppPalette.emerald)
                    Button(role: .destructive) {
                        model.disconnect()
                    } label: {
                        Text("Disconnect")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(16)
        }
    }

    private var hostsCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Computers")
                        .font(.headline)
                        .foregroundColor(AppPalette.textPrimary)
                    Spacer()
                    if activeDiscovery.isScanning {
                        ProgressView()
                            .accessibilityLabel("Scanning")
                    }
                    Button {
                        model.discovery.rescan()
                    } label: {
                        Label("Rescan", systemImage: "arrow.clockwise")
                            .font(.subheadline)
                    }
                }

                if !model.trustedHosts.isEmpty {
                    Text("Paired")
                        .font(.subheadline.bold())
                        .foregroundColor(AppPalette.textSecondary)
                    ForEach(model.trustedHosts) { trusted in
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.shield.fill")
                                .foregroundColor(AppPalette.emerald)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(trusted.name)
                                    .foregroundColor(AppPalette.textPrimary)
                                Text("\(trusted.address):\(trusted.port)")
                                    .font(.caption)
                                    .foregroundColor(AppPalette.textMuted)
                            }
                            Spacer()
                            Button("Connect") {
                                model.connect(to: DiscoveredHost(
                                    name: trusted.name,
                                    address: trusted.address,
                                    port: trusted.port
                                ))
                                onOpenRemote()
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.connectionState == .connecting)
                            Button(role: .destructive) {
                                model.forgetTrustedHost(id: trusted.id)
                            } label: {
                                Text("Forget")
                                    .font(.subheadline)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Text("Discovered on Wi-Fi")
                    .font(.subheadline.bold())
                    .foregroundColor(AppPalette.textSecondary)
                if activeDiscovery.hosts.isEmpty {
                    Text("Scanning via Bonjour (_gamepad._tcp)… Make sure GamePad Host is running, or tap Rescan to probe the subnet.")
                        .font(.subheadline)
                        .foregroundColor(AppPalette.textSecondary)
                } else {
                    ForEach(activeDiscovery.hosts) { host in
                        HStack(spacing: 10) {
                            Image(systemName: "desktopcomputer")
                                .foregroundColor(AppPalette.textSecondary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(host.name)
                                    .foregroundColor(AppPalette.textPrimary)
                                Text("\(host.address):\(host.port)")
                                    .font(.caption)
                                    .foregroundColor(AppPalette.textMuted)
                            }
                            Spacer()
                            if model.trustedHost(for: host) != nil {
                                Button("Connect") {
                                    model.connect(to: host)
                                    onOpenRemote()
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(AppPalette.emerald)
                            } else {
                                Button("Pair ›") { onPairHost(host) }
                                    .buttonStyle(.bordered)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .padding(16)
        }
    }

    private var layoutCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Controller")
                    .font(.headline)
                    .foregroundColor(AppPalette.textPrimary)
                Picker("Console", selection: Binding(
                    get: { model.profile.consoleType },
                    set: { model.setConsoleLayout($0) }
                )) {
                    ForEach(ConsoleLayoutType.allCases) { type in
                        Text(type.label).tag(type)
                    }
                }
                .pickerStyle(.menu)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Button layout")
                            .foregroundColor(AppPalette.textPrimary)
                        Text("Drag controls, adjust size and opacity")
                            .font(.caption)
                            .foregroundColor(AppPalette.textMuted)
                    }
                    Spacer()
                    Button("Edit") { showLayoutEditor = true }
                        .buttonStyle(.bordered)
                }
                if let controller = model.physicalController.connectedControllerName {
                    Label("Physical controller: \(controller)", systemImage: "gamecontroller")
                        .font(.subheadline)
                        .foregroundColor(AppPalette.emerald)
                }
            }
            .padding(16)
        }
    }

    private var gameProfileCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Game profile")
                    .font(.headline)
                    .foregroundColor(AppPalette.textPrimary)
                Text("Sets the layout and the Bag / Party / Index / Map shortcuts in the macro bar.")
                    .font(.subheadline)
                    .foregroundColor(AppPalette.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(GameProfileCatalog.allProfiles) { game in
                            let selected = model.activeGameProfile?.id == game.id
                            Button(game.title) {
                                model.selectGameProfile(game)
                            }
                            .buttonStyle(.bordered)
                            .tint(selected ? AppPalette.accentRed : AppPalette.textSecondary)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private var presetsCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Saved presets")
                        .font(.headline)
                        .foregroundColor(AppPalette.textPrimary)
                    Spacer()
                    Button("Save preset") { showSavePreset = true }
                        .font(.subheadline)
                    Button("Reset layout") { model.resetLayout() }
                        .font(.subheadline)
                }
                if model.savedPresets.isEmpty {
                    Text("No presets yet. Arrange the layout, then save it here.")
                        .font(.subheadline)
                        .foregroundColor(AppPalette.textSecondary)
                } else {
                    ForEach(model.savedPresets) { preset in
                        HStack {
                            Button(preset.name) {
                                model.applyPreset(name: preset.name)
                            }
                            .buttonStyle(.bordered)
                            Text(preset.consoleType.label)
                                .font(.caption)
                                .foregroundColor(AppPalette.textMuted)
                            Spacer()
                            Button(role: .destructive) {
                                model.deletePreset(name: preset.name)
                            } label: {
                                Image(systemName: "trash")
                                    .accessibilityLabel("Delete preset \(preset.name)")
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private var pinChooserSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Pick the computer showing the PIN, or enter its address manually. Open pairing on the host first (New PIN).")
                        .font(.subheadline)
                        .foregroundColor(AppPalette.textSecondary)
                    if activeDiscovery.hosts.isEmpty {
                        Text("No hosts discovered yet.")
                            .foregroundColor(AppPalette.textSecondary)
                    }
                    ForEach(activeDiscovery.hosts) { host in
                        Button {
                            pendingPairHost = host
                            showPinChooser = false
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(host.name)
                                        .foregroundColor(AppPalette.textPrimary)
                                    Text("\(host.address):\(host.port)")
                                        .font(.caption)
                                        .foregroundColor(AppPalette.textMuted)
                                }
                                Spacer()
                                Text("Pair ›")
                                    .foregroundColor(AppPalette.accentRed)
                            }
                            .padding(14)
                            .background(AppPalette.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    Divider()
                    Text("Manual address")
                        .font(.headline)
                        .foregroundColor(AppPalette.textPrimary)
                    TextField("Host IP", text: $manualIp)
                        .keyboardType(.asciiCapable)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                    TextField("Port", text: $manualPort)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                    Button("Continue") {
                        let ip = manualIp.trimmingCharacters(in: .whitespaces)
                        let port = Int(manualPort) ?? Int(ProtocolConstants.defaultPort)
                        guard QrPairingParser.isValidIpOrHost(ip), (1...65535).contains(port) else {
                            model.connectionError = "Enter a valid host IP address and port."
                            showPinChooser = false
                            return
                        }
                        pendingPairHost = DiscoveredHost(name: "Host (\(ip))", address: ip, port: port)
                        showPinChooser = false
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppPalette.accentRed)
                    .disabled(manualIp.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .background(AppPalette.bgDeep)
            .navigationTitle("Enter 6-digit PIN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showPinChooser = false }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Refresh") { model.discovery.rescan() }
                }
            }
        }
    }
}

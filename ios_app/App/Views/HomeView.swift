#if os(iOS)
import SwiftUI
import Network
import GamePadCore
#if canImport(UIKit)
import UIKit
#endif

struct HomeView: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject var discovery: HostDiscovery
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL

    @State private var showScanner = false
    @State private var showSettings = false
    @State private var showAbout = false
    @State private var showPinChooser = false
    @State private var showConsoleSheet = false
    @State private var showLayoutEditor = false
    @State private var manualTarget: ManualPairTarget?
    @State private var hostToForget: TrustedHostRecord?

    private var isWide: Bool { sizeClass == .regular }
    private var isPaired: Bool { !appState.trustedHosts.isEmpty }
    private var displayedError: String? { appState.errorMessage ?? discovery.lastError }

    var body: some View {
        ZStack {
            AppPalette.bgDeep.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 16) {
                    topBar

                    HomeUpdateBanner(updater: appState.updater)

                    if let notice = appState.peerVersionNotice {
                        PeerVersionNoticeCard(notice: notice, updater: appState.updater) {
                            appState.dismissPeerVersionNotice()
                        }
                        .transition(.opacity)
                    }

                    if let err = displayedError {
                        errorCard(err, isAppError: appState.errorMessage != nil)
                            .transition(.opacity)
                    }

                    if isWide {
                        HStack(alignment: .top, spacing: 16) {
                            VStack(spacing: 16) {
                                if isPaired {
                                    pairedComputerCard
                                }
                                pairComputerCard
                            }
                            .frame(maxWidth: .infinity)

                            controllerCard
                                .frame(maxWidth: .infinity)
                        }
                    } else {
                        if isPaired {
                            pairedComputerCard
                        }
                        pairComputerCard
                        controllerCard
                    }
                }
                .padding(.horizontal, isWide ? 28 : 20)
                .padding(.vertical, 18)
                .frame(maxWidth: isWide ? 960 : 540)
                .frame(maxWidth: .infinity)
                .animation(.easeInOut(duration: 0.2), value: displayedError)
            }
            .refreshable {
                await refreshDiscovery()
            }

            if appState.isConnecting {
                connectingOverlay
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: appState.isConnecting)
        .onAppear {
            appState.attemptAutoReconnectIfNeeded()
        }
        .onChange(of: discovery.hosts) { _ in
            appState.attemptAutoReconnectIfNeeded()
        }
        .sheet(isPresented: $showScanner) {
            QrScannerView(
                onScanned: { payload in
                    showScanner = false
                    handleQr(payload)
                },
                onEnterPinInstead: {
                    showScanner = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        showPinChooser = true
                    }
                }
            )
            .environmentObject(appState)
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(onOpenHelpAndAbout: {
                showSettings = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    showAbout = true
                }
            })
            .environmentObject(appState)
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAbout) {
            AboutView()
                .environmentObject(appState)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showPinChooser) {
            PinHostChooserSheet(discovery: discovery) { target in
                showPinChooser = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    manualTarget = target
                }
            }
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $manualTarget) { target in
            PairingView(hostName: target.name, hostAddress: target.address, port: target.port, endpoint: target.endpoint)
                .environmentObject(appState)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showConsoleSheet) {
            ConsoleLayoutSheet()
                .environmentObject(appState)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showLayoutEditor) {
            InlineLayoutEditorSheet()
                .environmentObject(appState)
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            "Forget \"\(hostToForget?.name ?? "Host")\"?",
            isPresented: Binding(
                get: { hostToForget != nil },
                set: { if !$0 { hostToForget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Forget", role: .destructive) {
                if let h = hostToForget {
                    withAnimation { appState.forget(record: h) }
                }
                hostToForget = nil
            }
            Button("Cancel", role: .cancel) { hostToForget = nil }
        } message: {
            Text("You'll need to pair again with a QR code or PIN to reconnect.")
        }
    }

    // MARK: - Top Bar (exact Android HomeScreen top bar: "GamePad" + PRO badge, gear with update badge)

    private var topBar: some View {
        HStack {
            HStack(spacing: 10) {
                Text("GamePad")
                    .font(.system(size: 24, weight: .bold))
                    .tracking(-0.3)
                    .foregroundColor(AppPalette.textPrimary)
                if appState.isProUnlocked {
                    ProBadge()
                }
            }
            Spacer()
            SettingsGearButton(updater: appState.updater) {
                showSettings = true
            }
            .keyboardShortcut(",", modifiers: .command)
        }
    }

    // MARK: - Error Card

    private func errorCard(_ message: String, isAppError: Bool) -> some View {
        let needsLocalNetworkSettings = message.localizedCaseInsensitiveContains("Local Network")
        return SectionCard(borderColor: AppPalette.accentRed.opacity(0.6), padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Text(message)
                        .font(.system(size: 13))
                        .foregroundColor(AppPalette.accentRed)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if isAppError {
                        Button("Dismiss") {
                            appState.errorMessage = nil
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(AppPalette.indigoBright)
                    } else {
                        Button("Rescan") {
                            discovery.refresh()
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(AppPalette.indigoBright)
                    }
                }
                if needsLocalNetworkSettings {
                    #if canImport(UIKit)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(AppPalette.indigoBright)
                    )
                    .buttonStyle(.plain)
                    #endif
                }
            }
        }
    }

    // MARK: - Paired Computer Card

    private var pairedComputerCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 12) {
                if let primary = appState.trustedHosts.first {
                    HStack {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(appState.isConnecting ? AppPalette.appGold : AppPalette.textSecondary)
                                .frame(width: 10, height: 10)
                            Text(primary.name)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(AppPalette.textPrimary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button("Forget") {
                            hostToForget = primary
                        }
                        .font(.system(size: 13))
                        .foregroundColor(AppPalette.textSecondary)
                    }

                    Text("Saved · \(primary.lastAddress):\(String(primary.port))")
                        .font(.system(size: 13))
                        .foregroundColor(AppPalette.textSecondary)

                    if appState.isConnecting {
                        ProgressView()
                            .progressViewStyle(.linear)
                            .tint(AppPalette.indigoBright)
                    }

                    Button {
                        Task { await appState.connect(record: primary) }
                    } label: {
                        Text("Start playing")
                            .font(.system(size: 14, weight: .bold))
                    }
                    .buttonStyle(AndroidFillButtonStyle(background: AppPalette.accentRed, foreground: .white))
                    .disabled(appState.isConnecting)

                    if appState.trustedHosts.count > 1 {
                        Divider().background(AppPalette.cardBorder)
                            .padding(.vertical, 2)
                        ForEach(appState.trustedHosts.dropFirst()) { host in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(host.name)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(AppPalette.textPrimary)
                                        .lineLimit(1)
                                    Text("\(host.lastAddress):\(String(host.port))")
                                        .font(.system(size: 12).monospaced())
                                        .foregroundColor(AppPalette.textSecondary)
                                }
                                Spacer()
                                Button("Forget") {
                                    hostToForget = host
                                }
                                .font(.system(size: 12))
                                .foregroundColor(AppPalette.textMuted)
                                Button("Connect ›") {
                                    Task { await appState.connect(record: host) }
                                }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(AppPalette.indigoBright)
                                .disabled(appState.isConnecting)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Pair a Computer Card

    private var pairComputerCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Pair a computer")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(AppPalette.textPrimary)

                Button {
                    showScanner = true
                } label: {
                    Text("Scan QR code")
                }
                .buttonStyle(
                    AndroidFillButtonStyle(
                        background: isPaired ? AppPalette.indigoShell : AppPalette.accentRed,
                        foreground: .white
                    )
                )
                .keyboardShortcut("k", modifiers: .command)
                .disabled(appState.isConnecting)

                Button {
                    showPinChooser = true
                } label: {
                    Text("Enter 6-digit PIN")
                }
                .buttonStyle(
                    AndroidFillButtonStyle(
                        background: AppPalette.cardSurfaceElevated,
                        foreground: AppPalette.textPrimary
                    )
                )
                .keyboardShortcut("p", modifiers: .command)
                .disabled(appState.isConnecting)

                // Compact Wi-Fi discovery status row (tapping opens PinHostChooserSheet)
                HStack {
                    Button {
                        showPinChooser = true
                    } label: {
                        Text(discovery.isScanning && discovery.hosts.isEmpty
                             ? "Scanning Wi-Fi…"
                             : "\(discovery.hosts.count) host(s) on Wi-Fi")
                            .font(.system(size: 13))
                            .foregroundColor(AppPalette.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button("Rescan") {
                        discovery.refresh()
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AppPalette.indigoBright)
                    .keyboardShortcut("r", modifiers: .command)
                }
                .padding(.top, 2)

                if discovery.isScanning && discovery.hosts.isEmpty {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(AppPalette.indigoBright)
                }

                if !discovery.hosts.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(discovery.hosts) { host in
                            Button {
                                manualTarget = ManualPairTarget(
                                    name: host.name,
                                    address: host.address,
                                    port: host.port,
                                    endpoint: host.endpoint
                                )
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(host.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(AppPalette.textPrimary)
                                            .lineLimit(1)
                                        Text(host.address.isEmpty ? "Bonjour · Wi-Fi / Peer-to-Peer" : "\(host.address):\(String(host.port))")
                                            .font(.system(size: 12).monospaced())
                                            .foregroundColor(AppPalette.textSecondary)
                                    }
                                    Spacer()
                                    Text("Pair ›")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(AppPalette.indigoBright)
                                }
                                .padding(12)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(AppPalette.cardSurfaceElevated)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(appState.isConnecting)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Controller Card

    private var controllerCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 0) {
                Text("Controller")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(AppPalette.textPrimary)
                    .padding(.bottom, 10)

                Button {
                    showConsoleSheet = true
                } label: {
                    HStack {
                        Text("Console")
                            .font(.system(size: 14))
                            .foregroundColor(AppPalette.textPrimary)
                        Spacer()
                        Text("\(appState.consoleLayout.shortLabel) ›")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.indigoBright)
                    }
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider().background(AppPalette.cardBorder)

                Button {
                    showLayoutEditor = true
                } label: {
                    HStack {
                        Text("Button layout")
                            .font(.system(size: 14))
                            .foregroundColor(AppPalette.textPrimary)
                        Spacer()
                        Text("Edit ›")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.indigoBright)
                    }
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let controllerName = appState.connectedPhysicalControllerName {
                    Divider().background(AppPalette.cardBorder)
                    HStack {
                        Text("Hardware controller")
                            .font(.system(size: 14))
                            .foregroundColor(AppPalette.textPrimary)
                        Spacer()
                        Text(controllerName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(AppPalette.appEmeraldBright)
                            .lineLimit(1)
                    }
                    .frame(minHeight: 48)
                }
            }
        }
    }

    // MARK: - Connecting Overlay

    private var connectingOverlay: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                    .tint(AppPalette.indigoBright)
                Text("Connecting…")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(AppPalette.textPrimary)
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 24)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(AppPalette.cardSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
            )
        }
    }

    // MARK: - Actions

    @MainActor
    private func refreshDiscovery() async {
        discovery.refresh()
        try? await Task.sleep(nanoseconds: 900_000_000)
    }

    private func handleQr(_ payload: QrPairingPayload) {
        guard let secret = payload.secretBytes() else {
            appState.errorMessage = "Invalid QR secret"
            return
        }
        let discoveredMatch = discovery.hosts.first(where: {
            $0.name.caseInsensitiveCompare(payload.name) == .orderedSame
        }) ?? discovery.hosts.first
        let primaryHost = payload.host ?? discoveredMatch?.address ?? ""
        guard !primaryHost.isEmpty || discoveredMatch?.endpoint != nil else {
            appState.errorMessage = "Could not resolve host address from QR code"
            return
        }
        Task {
            let ok = await appState.pair(
                host: primaryHost,
                port: payload.port,
                hostName: payload.name,
                secret: secret,
                authMode: ProtocolConstants.authModeQrSecret,
                endpoint: discoveredMatch?.endpoint
            )
            if !ok, let qrIp = payload.host, !qrIp.isEmpty, discoveredMatch?.endpoint != nil {
                _ = await appState.pair(
                    host: qrIp,
                    port: payload.port,
                    hostName: payload.name,
                    secret: secret,
                    authMode: ProtocolConstants.authModeQrSecret,
                    endpoint: nil
                )
            }
        }
    }
}

private struct SettingsGearButton: View {
    @ObservedObject var updater: AppUpdateChecker
    let action: () -> Void

    private var hasUpdate: Bool {
        if case .available = updater.status { return true }
        return false
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundColor(AppPalette.textPrimary)
                    .frame(width: 48, height: 48)
                if hasUpdate {
                    Circle()
                        .fill(AppPalette.accentRed)
                        .frame(width: 9, height: 9)
                        .offset(x: -10, y: 10)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
    }
}

private struct PeerVersionNoticeCard: View {
    let notice: PeerVersionNotice
    @ObservedObject var updater: AppUpdateChecker
    @Environment(\.openURL) private var openURL
    let onDismiss: () -> Void

    var body: some View {
        SectionCard(borderColor: AppPalette.appGold.opacity(0.7), padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text(notice.localIsOlder ? "Remote update recommended" : "Host version mismatch")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(AppPalette.appGold)
                Text("Remote is v\(notice.localVersion), Host is v\(notice.peerVersion). Update for best compatibility.")
                    .font(.system(size: 13))
                    .foregroundColor(AppPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    if notice.localIsOlder {
                        if case let .available(_, releaseUrl, ipaUrl) = updater.status {
                            Button("Update Remote") {
                                openURL(ipaUrl ?? releaseUrl)
                            }
                            .buttonStyle(AndroidFillButtonStyle(background: AppPalette.accentRed, foreground: .white, minHeight: 40))
                        } else {
                            Button("Check Update") {
                                updater.checkForUpdates()
                            }
                            .buttonStyle(AndroidFillButtonStyle(background: AppPalette.indigoPill, foreground: .white, minHeight: 40))
                        }
                    }

                    Button("Later", action: onDismiss)
                        .buttonStyle(AndroidOutlineButtonStyle(minHeight: 40))
                }
            }
        }
    }
}

private struct ManualPairTarget: Identifiable {
    let id = UUID()
    let name: String
    let address: String
    let port: Int
    var endpoint: NWEndpoint? = nil
}

// MARK: - Android PIN Host Chooser Sheet

private struct PinHostChooserSheet: View {
    @ObservedObject var discovery: HostDiscovery
    @Environment(\.dismiss) private var dismiss
    let onSelect: (ManualPairTarget) -> Void

    @State private var manualIp = ""
    @State private var manualPort = String(ProtocolConstants.defaultHostPort)

    private var trimmedIp: String { manualIp.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ZStack {
                AppPalette.bgDeep.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text(LocalNetworkInfo.wifiIPAddress().map { "Wi-Fi · \($0)" } ?? "Local Wi-Fi")
                                .font(.system(size: 13))
                                .foregroundColor(AppPalette.textSecondary)
                            Spacer()
                            Button("Refresh") { discovery.refresh() }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(AppPalette.indigoBright)
                        }

                        if !discovery.hosts.isEmpty {
                            VStack(spacing: 8) {
                                ForEach(discovery.hosts) { host in
                                    Button {
                                        onSelect(ManualPairTarget(
                                            name: host.name,
                                            address: host.address,
                                            port: host.port,
                                            endpoint: host.endpoint
                                        ))
                                    } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(host.name)
                                                    .font(.system(size: 14, weight: .semibold))
                                                    .foregroundColor(AppPalette.textPrimary)
                                                Text(host.address.isEmpty ? "Bonjour · Wi-Fi / Peer-to-Peer" : "\(host.address):\(String(host.port))")
                                                    .font(.system(size: 12).monospaced())
                                                    .foregroundColor(AppPalette.textSecondary)
                                            }
                                            Spacer()
                                            Text("Pair ›")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundColor(AppPalette.indigoBright)
                                        }
                                        .padding(12)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(AppPalette.cardSurfaceElevated)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        SectionCard(padding: 16) {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Host IP")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundColor(AppPalette.textSecondary)
                                        TextField("192.168.1.100", text: $manualIp)
                                            .textInputAutocapitalization(.never)
                                            .autocorrectionDisabled()
                                            .keyboardType(.URL)
                                            .padding(.horizontal, 12)
                                            .frame(height: 46)
                                            .background(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .fill(AppPalette.cardInset)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
                                            )
                                            .foregroundColor(AppPalette.textPrimary)
                                    }
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Port")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundColor(AppPalette.textSecondary)
                                        TextField("47890", text: $manualPort)
                                            .keyboardType(.numberPad)
                                            .padding(.horizontal, 12)
                                            .frame(width: 92, height: 46)
                                            .background(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .fill(AppPalette.cardInset)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
                                            )
                                            .foregroundColor(AppPalette.textPrimary)
                                    }
                                }

                                HStack(spacing: 10) {
                                    Button("Cancel") { dismiss() }
                                        .buttonStyle(AndroidOutlineButtonStyle(minHeight: 44))
                                    Button("Continue") {
                                        let p = min(65535, max(1, Int(manualPort) ?? ProtocolConstants.defaultHostPort))
                                        onSelect(ManualPairTarget(name: trimmedIp, address: trimmedIp, port: p))
                                    }
                                    .buttonStyle(AndroidFillButtonStyle(background: AppPalette.indigoBright, foreground: .white, minHeight: 44))
                                    .disabled(trimmedIp.isEmpty)
                                }
                            }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Enter 6-digit PIN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundColor(AppPalette.indigoBright)
                }
            }
        }
    }
}

// MARK: - Android Console Layout Sheet (FlowLayout FilterChips)

private struct ConsoleLayoutSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                AppPalette.bgDeep.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 14) {
                    FlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(ConsoleLayoutType.allCases) { layout in
                            let selected = appState.consoleLayout == layout
                            Button {
                                appState.consoleLayout = layout
                                appState.tapHaptic(.light)
                                dismiss()
                            } label: {
                                HStack(spacing: 6) {
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .bold))
                                    }
                                    Text(layout.shortLabel)
                                        .font(.system(size: 13.5, weight: .semibold))
                                }
                                .foregroundColor(selected ? .white : AppPalette.textPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(selected ? AppPalette.indigoShell : AppPalette.cardSurfaceElevated)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? AppPalette.indigoBright : AppPalette.cardBorder, lineWidth: selected ? 1.5 : 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Spacer()
                }
                .padding(20)
            }
            .navigationTitle("Console layout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                        .foregroundColor(AppPalette.indigoBright)
                }
            }
        }
    }
}

// MARK: - Android Inline Button Layout Editor Sheet (with Presets & Grid Snap)

private struct InlineLayoutEditorSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var selectedId: ControlElementId?
    @State private var dragOrigins: [ControlElementId: CGPoint] = [:]
    @State private var showSavePreset = false

    private let gridStep: Double = 1.0 / 40.0

    var body: some View {
        NavigationStack {
            ZStack {
                AppPalette.bgDeep.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        GeometryReader { geo in
                            let size = geo.size
                            let shown = appState.displayPlacements
                            ZStack {
                                ControllerThemeBackdrop(theme: appState.effectiveTheme, palette: appState.palette)
                                    .frame(width: size.width, height: size.height)
                                    .clipped()
                                ForEach(shown) { p in
                                    let selected = selectedId == p.id
                                    let scale = CGFloat(p.scale) * min(size.width / 720.0, size.height / 360.0) * 1.08
                                    ControllerElementVisual(
                                        id: p.id,
                                        scale: max(0.38, scale),
                                        palette: appState.palette,
                                        isPressed: selected,
                                        pressedDpadMask: 0,
                                        stickOffset: .zero
                                    )
                                    .opacity(p.opacity)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(selected ? AppPalette.accentRed : Color.white.opacity(0.35), lineWidth: selected ? 2 : 1)
                                            .padding(-3)
                                    )
                                    .position(x: p.xNorm * size.width, y: p.yNorm * size.height)
                                    .gesture(
                                        DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                            .onChanged { value in
                                                guard size.width > 0, size.height > 0,
                                                      let idx = appState.placements.firstIndex(where: { $0.id == p.id }) else { return }
                                                selectedId = p.id
                                                let origin = dragOrigins[p.id] ?? CGPoint(x: p.xNorm, y: p.yNorm)
                                                if dragOrigins[p.id] == nil { dragOrigins[p.id] = origin }
                                                let rawVisX = min(0.95, max(0.05, origin.x + value.translation.width / size.width))
                                                let rawVisY = min(0.94, max(0.08, origin.y + value.translation.height / size.height))
                                                let snappedX = (rawVisX / gridStep).rounded() * gridStep
                                                let snappedY = (rawVisY / gridStep).rounded() * gridStep
                                                let storedX = appState.leftHanded ? (1.0 - snappedX) : snappedX
                                                appState.placements[idx].xNorm = min(0.95, max(0.05, storedX))
                                                appState.placements[idx].yNorm = min(0.94, max(0.08, snappedY))
                                            }
                                            .onEnded { _ in
                                                dragOrigins[p.id] = nil
                                                appState.savePlacements()
                                            }
                                    )
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
                            )
                        }
                        .frame(height: 220)

                        if let id = selectedId,
                           let idx = appState.placements.firstIndex(where: { $0.id == id }) {
                            SectionCard(padding: 16) {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("\(id.label) · Scale \(String(format: "%.1f", appState.placements[idx].scale)) · Opacity \(Int(appState.placements[idx].opacity * 100))%")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(AppPalette.textPrimary)
                                    Slider(value: $appState.placements[idx].scale, in: 0.6...1.6)
                                        .tint(AppPalette.indigoBright)
                                    Slider(value: $appState.placements[idx].opacity, in: 0.2...1.0)
                                        .tint(AppPalette.indigoBright)
                                }
                            }
                        } else {
                            Text("Tap or drag any control to move, resize, or adjust opacity.")
                                .font(.system(size: 13))
                                .foregroundColor(AppPalette.textSecondary)
                        }

                        LayoutPresetControlsView(
                            onSaveClick: { showSavePreset = true },
                            onResetClick: {
                                withAnimation { appState.resetPlacements() }
                                selectedId = nil
                            }
                        )
                    }
                    .padding(20)
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Button layout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        appState.savePlacements()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundColor(AppPalette.accentRed)
                }
            }
            .sheet(isPresented: $showSavePreset) {
                SavePresetSheet { name, game in
                    appState.savePreset(name: name, gameTitle: game)
                }
                .presentationDetents([.height(340)])
                .presentationDragIndicator(.visible)
            }
        }
    }
}

// MARK: - Exact Android HomeUpdateBanner

private struct HomeUpdateBanner: View {
    @ObservedObject var updater: AppUpdateChecker
    @Environment(\.openURL) private var openURL

    var body: some View {
        if case let .available(version, releaseUrl, ipaUrl) = updater.status {
            SectionCard(borderColor: AppPalette.appBlue.opacity(0.65), padding: 16) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Remote update available (\(version))")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(AppPalette.textPrimary)
                        Text("Install the latest verified GamePad Remote build.")
                            .font(.system(size: 12.5))
                            .foregroundColor(AppPalette.textSecondary)
                    }
                    Spacer(minLength: 8)
                    Button("Update") {
                        openURL(ipaUrl ?? releaseUrl)
                    }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AppPalette.accentRed)
                    )
                    .buttonStyle(.plain)
                }
            }
            .transition(.opacity)
        }
    }
}
#endif

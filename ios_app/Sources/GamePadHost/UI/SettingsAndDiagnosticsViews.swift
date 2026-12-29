#if os(macOS)
import AppKit
import SwiftUI

enum MacSettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case permissions = "Permissions"
    case devices = "Devices"
    case updatesLogs = "Updates & Logs"
    case developer = "Developer"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .permissions: return "hand.raised"
        case .devices: return "iphone"
        case .updatesLogs: return "arrow.triangle.2.circlepath"
        case .developer: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

struct SettingsSheetView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var licenseStore: LicenseStore
    @ObservedObject var powerLogin: PowerAndLoginManager
    @ObservedObject var updater: AppUpdater
    @ObservedObject var permissions: PermissionsManager
    @ObservedObject var logger: HostLogger
    var showDoneButton: Bool = true
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: MacSettingsTab
    @State private var deviceToRevoke: TrustedDevice?
    @State private var logErrorsOnly = false
    @State private var logsCopied = false
    @State private var licenseInput = ""
    @State private var showDeactivateLicenseConfirm = false

    init(
        controller: HostController,
        powerLogin: PowerAndLoginManager,
        updater: AppUpdater,
        permissions: PermissionsManager,
        logger: HostLogger,
        showDoneButton: Bool = true,
        initialTab: MacSettingsTab = .general
    ) {
        self.controller = controller
        self.licenseStore = controller.licenseStore
        self.powerLogin = powerLogin
        self.updater = updater
        self.permissions = permissions
        self.logger = logger
        self.showDoneButton = showDoneButton
        _selectedTab = State(initialValue: initialTab)
    }

    private var displayedDevices: [TrustedDevice] {
        var list = controller.pairedDevices
        if let activeId = controller.connectedDeviceId,
           !list.contains(where: { $0.id == activeId }) {
            list.insert(
                TrustedDevice(
                    id: activeId,
                    name: controller.connectedDeviceName ?? activeId,
                    publicKeyBase64: "",
                    pairedAt: controller.sessionStartedAt ?? Date(),
                    lastIp: controller.connectedPeerEndpoint
                ),
                at: 0
            )
        }
        return list
    }

    private var updateAvailable: Bool {
        if case .available = updater.status { return true }
        return false
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebarRail
            Divider().overlay(HostTheme.border)
            VStack(spacing: 0) {
                detailHeader
                Divider().overlay(HostTheme.border)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch selectedTab {
                        case .general:
                            generalPane
                        case .permissions:
                            permissionsPane
                        case .devices:
                            devicesPane
                        case .updatesLogs:
                            updatesAndLogsPane
                        case .developer:
                            MacDeveloperPane(controller: controller, updater: updater)
                        }
                    }
                    .padding(20)
                }
                .background(HostTheme.canvas)
            }
        }
        .frame(minWidth: 640, idealWidth: 700, minHeight: 500, idealHeight: 560)
        .confirmationDialog(
            "Revoke \(deviceToRevoke?.name ?? "device")?",
            isPresented: Binding(
                get: { deviceToRevoke != nil },
                set: { if !$0 { deviceToRevoke = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Revoke", role: .destructive) {
                if let dev = deviceToRevoke {
                    controller.revokeDevice(id: dev.id)
                }
                deviceToRevoke = nil
            }
            Button("Cancel", role: .cancel) {
                deviceToRevoke = nil
            }
        } message: {
            Text("The phone will need to scan the QR code or enter the PIN again to reconnect.")
        }
        .confirmationDialog(
            "Deactivate license on this Mac?",
            isPresented: $showDeactivateLicenseConfirm,
            titleVisibility: .visible
        ) {
            Button("Deactivate", role: .destructive) {
                Task { @MainActor in
                    controller.deactivateLicense()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Pro features will be hidden until you activate a license again.")
        }
        .onAppear { consumePendingDeepLink() }
        .onChange(of: licenseStore.pendingDeepLinkKey) { _ in consumePendingDeepLink() }
    }

    private func consumePendingDeepLink() {
        guard let pending = licenseStore.pendingDeepLinkKey else { return }
        selectedTab = .general
        licenseInput = pending
        licenseStore.error = nil
        licenseStore.pendingDeepLinkKey = nil
    }

    // MARK: - Sidebar Rail

    private var sidebarRail: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text("GamePad Host")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(HostTheme.textPrimary)
                Text("v\(updater.currentVersion) · \(String(updater.currentBuildSha.prefix(7)))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(HostTheme.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.top, 16)
            .padding(.bottom, 10)

            ForEach(MacSettingsTab.allCases) { tab in
                sidebarButton(for: tab)
            }

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(controller.isRunning ? HostTheme.statusGreen : HostTheme.textSecondary)
                    .frame(width: 7, height: 7)
                Text(controller.isRunning ? "Host active" : "Host paused")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(HostTheme.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 14)
        }
        .padding(.horizontal, 10)
        .frame(width: 184)
        .frame(maxHeight: .infinity)
        .background(HostTheme.surface)
    }

    private func sidebarButton(for tab: MacSettingsTab) -> some View {
        let active = selectedTab == tab
        let badgeColor: Color? = switch tab {
        case .permissions: permissions.hardCheckReport.allPassed ? nil : HostTheme.action
        case .updatesLogs: updateAvailable ? HostTheme.action : nil
        default: nil
        }
        return Button {
            selectedTab = tab
        } label: {
            HStack(spacing: 9) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(width: 16)
                Text(tab.rawValue)
                    .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                Spacer()
                if tab == .devices && !displayedDevices.isEmpty {
                    Text("\(displayedDevices.count)")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(active ? .white : HostTheme.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(active ? Color.white.opacity(0.22) : HostTheme.surfaceInset)
                        .clipShape(Capsule())
                } else if let badgeColor {
                    Circle()
                        .fill(badgeColor)
                        .frame(width: 7, height: 7)
                }
            }
            .foregroundColor(active ? .white : HostTheme.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(active ? HostTheme.shell : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Detail Header

    private var detailHeader: some View {
        HStack {
            Text(selectedTab.rawValue)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(HostTheme.textPrimary)
            Spacer()
            if showDoneButton {
                Button("Done") { dismiss() }
                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(HostTheme.surface)
    }

    // MARK: - Panes

    private var generalPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Behavior & Power")
            SurfacePanel(padding: 0) {
                VStack(spacing: 0) {
                    settingToggleRow(
                        title: "Launch at login",
                        subtitle: "Start GamePad Host automatically when signing in",
                        isOn: $powerLogin.launchAtLogin
                    )
                    Divider().overlay(HostTheme.border)
                    settingToggleRow(
                        title: "Keep Mac awake while connected",
                        subtitle: "Prevent display and idle sleep during active sessions",
                        isOn: $powerLogin.keepAwakeWhileConnected
                    )
                    Divider().overlay(HostTheme.border)
                    settingToggleRow(
                        title: "Mute key press sound",
                        subtitle: "Silence macOS alert beep while playing (keeps game audio)",
                        isOn: $powerLogin.muteKeyPressSound
                    )
                    Divider().overlay(HostTheme.border)
                    settingToggleRow(
                        title: "Phone clipboard sync",
                        subtitle: "Allow trusted phones to paste up to 4 KB text",
                        isOn: $controller.clipboardSyncEnabled
                    )
                }
            }

            if controller.hasAccentThemes {
                sectionTitle("Theme & Accent Editions")
                SurfacePanel(padding: 14) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 115), spacing: 8)], spacing: 8) {
                        ForEach(HostThemeId.allCases) { theme in
                            let pal = HostThemePalette.forTheme(theme)
                            let selected = controller.effectiveTheme == theme
                            Button {
                                controller.selectedTheme = theme
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(pal.shellAccent)
                                        .frame(width: 10, height: 10)
                                    Text(theme.label)
                                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                        .foregroundColor(selected ? .white : pal.textPrimary)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(selected ? pal.shell : pal.surfaceInset)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(selected ? pal.accentAmber : pal.border, lineWidth: selected ? 1.5 : 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            sectionTitle("GamePad Pro")
            licensePanel

            sectionTitle("Input & Listener")
            SurfacePanel(padding: 0) {
                VStack(spacing: 0) {
                    settingToggleRow(
                        title: "Forward gamepad & key input",
                        subtitle: "Pause temporarily without disconnecting the paired phone",
                        isOn: $controller.injectionEnabled
                    )
                    Divider().overlay(HostTheme.border)
                    settingToggleRow(
                        title: "Auto-switch keymap by active app",
                        subtitle: "Match focused emulator automatically",
                        isOn: $controller.autoSwitchKeymap
                    )
                    Divider().overlay(HostTheme.border)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Keymap JSON")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(HostTheme.textPrimary)
                            Text("Export or import bindings for \(controller.selectedEmulator.rawValue)")
                                .font(.system(size: 11.5))
                                .foregroundColor(HostTheme.textSecondary)
                        }
                        Spacer()
                        Button("Export") { controller.exportKeyMapJSON() }
                            .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                        Button("Import") { controller.importKeyMapJSON() }
                            .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    Divider().overlay(HostTheme.border)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Host listener")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(HostTheme.textPrimary)
                            Text("UDP/TCP port \(String(controller.advertiser.listeningPort == 0 ? 47890 : controller.advertiser.listeningPort)) · Bonjour discovery (_gamepad._tcp)")
                                .font(.system(size: 11.5))
                                .foregroundColor(HostTheme.textSecondary)
                        }
                        Spacer()
                        Button(controller.isRunning ? "Stop host" : "Start host") {
                            controller.isRunning ? controller.stopHost() : controller.startHost()
                        }
                        .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
        }
    }

    private var licensePanel: some View {
        SurfacePanel(padding: 14) {
            if controller.isLocalPro, let lic = licenseStore.payload {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 20))
                        .foregroundColor(HostTheme.statusGreen)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lic.isLifetime ? "Lifetime Pro Active" : "Pro Active")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(HostTheme.textPrimary)
                        Text("License ID: \(lic.licenseIdHex)")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(HostTheme.textSecondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button("Deactivate") {
                        showDeactivateLicenseConfirm = true
                    }
                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if !controller.isPeerPro {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("What you get with GamePad Pro")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(HostTheme.textPrimary)
                            macProFeatureRow(icon: "person.3.fill", title: "P1–P4 Local Multiplayer", subtitle: "Connect up to 4 phones or tablets to this Mac")
                            macProFeatureRow(icon: "paintpalette.fill", title: "10 Custom Accent Themes", subtitle: "Exclusive skins & artwork on phone and host")
                            macProFeatureRow(icon: "laptopcomputer.and.iphone", title: "One Key, Every Device", subtitle: "Unlocks iOS, iPadOS, Android, Windows & macOS")
                            macProFeatureRow(icon: "arrow.triangle.2.circlepath", title: "Seamless Updates", subtitle: "Keep your license & paired devices across updates")
                            Text("Free mode supports P1 single-player.")
                                .font(.system(size: 11))
                                .foregroundColor(HostTheme.textSecondary)
                        }
                        Divider().overlay(HostTheme.border)
                    }
                    if controller.isPeerPro {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 16))
                                .foregroundColor(HostTheme.statusGreen)
                            Text("Pro active via connected device")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(HostTheme.statusGreen)
                            Spacer()
                        }
                    }
                    TextField("GPP1-XXXX-XXXX-…", text: $licenseInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(HostTheme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(HostTheme.surfaceInset)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(licenseStore.error != nil ? HostTheme.action : HostTheme.border, lineWidth: 1)
                        )
                        .onSubmit {
                            activateLicenseKey()
                        }

                    if let err = licenseStore.error {
                        Text(err)
                            .font(.system(size: 11.5))
                            .foregroundColor(HostTheme.action)
                    }

                    HStack(spacing: 8) {
                        Button("Paste") {
                            if let str = NSPasteboard.general.string(forType: .string) {
                                licenseInput = str.trimmingCharacters(in: .whitespacesAndNewlines)
                                licenseStore.error = nil
                            }
                        }
                        .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                        .disabled(licenseStore.isBusy)

                        Spacer()

                        Button(licenseStore.isBusy ? "Verifying…" : "Activate License") {
                            activateLicenseKey()
                        }
                        .buttonStyle(CleanActionButtonStyle(compact: true))
                        .disabled(licenseStore.isBusy || licenseInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    private func macProFeatureRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(HostTheme.shellAccent)
                .frame(width: 20, alignment: .center)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(HostTheme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(HostTheme.textSecondary)
            }
        }
    }

    private func activateLicenseKey() {
        let key = licenseInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        Task { @MainActor in
            if await controller.activateLicense(key) {
                licenseInput = ""
            }
        }
    }

    private var permissionsPane: some View {
        let report = permissions.hardCheckReport
        let okCount = report.checks.filter(\.status.isOk).count
        let totalCount = report.checks.count
        return VStack(alignment: .leading, spacing: 12) {
            SurfacePanel(padding: 14) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(report.allPassed ? HostTheme.statusGreen : HostTheme.action)
                                .frame(width: 8, height: 8)
                            Text(report.allPassed ? "Ready for game input" : "Setup incomplete (\(okCount)/\(totalCount) passed)")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(HostTheme.textPrimary)
                        }
                        Text(report.allPassed
                             ? report.loopbackDetail
                             : "Grant pending permissions below.")
                            .font(.system(size: 11.5))
                            .foregroundColor(HostTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if !report.allPassed {
                        Button("Fix Next") { permissions.fixFirstMissing() }
                            .buttonStyle(CleanActionButtonStyle(compact: true))
                    }
                    Button(permissions.isRunningHardCheck ? "Checking…" : "Run Check") {
                        permissions.runHardCheck(interactive: true)
                    }
                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                    .disabled(permissions.isRunningHardCheck)
                }
            }

            sectionTitle("System Checks (\(okCount)/\(totalCount))")

            SurfacePanel(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(report.checks.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 {
                            Divider().overlay(HostTheme.border)
                        }
                        HStack(spacing: 12) {
                            Circle()
                                .fill(permissionDotColor(item.status))
                                .frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(HostTheme.textPrimary)
                                Text(item.detail)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(HostTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            if item.status.isOk {
                                Label(item.status.badgeLabel, systemImage: "checkmark.circle.fill")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(HostTheme.statusGreen)
                            } else if let fixLabel = item.fixLabel, let action = item.action {
                                Button(fixLabel) {
                                    permissions.performFix(action)
                                }
                                .buttonStyle(CleanActionButtonStyle(compact: true))
                            } else {
                                Text(item.status.badgeLabel)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(HostTheme.accentAmber)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                    }
                }
            }

            HStack {
                Text("Replaced the app or upgraded? Reset stale TCC entries before re-enabling.")
                    .font(.system(size: 11))
                    .foregroundColor(HostTheme.textSecondary)
                Spacer()
                Button("Reset TCC") { permissions.resetOldAccessibilityEntries() }
                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
            }
            .padding(.top, 2)
        }
    }

    private func permissionDotColor(_ status: PermissionStatus) -> Color {
        switch status {
        case .granted: return HostTheme.statusGreen
        case .waiting: return HostTheme.accentAmber
        case .missing, .blocked: return HostTheme.action
        }
    }

    private var devicesPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Paired Phones (\(displayedDevices.count))")
            SurfacePanel(padding: 0) {
                if displayedDevices.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "iphone.slash")
                            .font(.system(size: 20))
                            .foregroundColor(HostTheme.textSecondary)
                        Text("No trusted phones paired yet")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(HostTheme.textPrimary)
                        Text("Scan the QR code or enter the 6-digit PIN from your iPhone, iPad, or Android device.")
                            .font(.system(size: 11.5))
                            .foregroundColor(HostTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(24)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(displayedDevices.enumerated()), id: \.element.id) { idx, dev in
                            if idx > 0 {
                                Divider().overlay(HostTheme.border)
                            }
                            let connectedInfo = controller.connectedDevices.first { $0.deviceId == dev.id }
                            let isConnected = connectedInfo != nil
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(isConnected ? HostTheme.statusGreen : HostTheme.border)
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(dev.name)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(HostTheme.textPrimary)
                                    Text(connectedInfo.map { "Player \($0.slot) · \($0.transport.rawValue)" } ?? dev.id)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundColor(isConnected ? HostTheme.statusGreen : HostTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if isConnected {
                                    Button("Disconnect") { controller.disconnectDevice(id: dev.id) }
                                        .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                                }
                                Button("Revoke") { deviceToRevoke = dev }
                                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        }
                    }
                }
            }

            if controller.decryptErrors > 0 {
                SurfacePanel(padding: 14) {
                    HStack {
                        StatusDotLabel(
                            text: "\(controller.decryptErrors) rejected packet(s) — re-pair if a phone kept stale keys",
                            dotColor: HostTheme.action
                        )
                        Spacer()
                    }
                }
            }
        }
    }

    private var updatesAndLogsPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("App Updates")
            SurfacePanel(padding: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("GamePad Host \(updater.currentVersion)")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(HostTheme.textPrimary)
                            HStack(spacing: 6) {
                                Circle().fill(updateStatusColor).frame(width: 7, height: 7)
                                Text(updateStatusLabel)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundColor(updateStatusColor)
                            }
                        }
                        Spacer()
                        switch updater.status {
                        case .checking, .downloading, .installing:
                            ProgressView().controlSize(.small)
                        case .available(_, _, let url, let sigUrl):
                            Button("Install & Relaunch") { updater.downloadAndInstall(from: url, sigUrl: sigUrl) }
                                .buttonStyle(CleanActionButtonStyle(compact: true))
                        default:
                            Button("Check for updates") { updater.checkForUpdates() }
                                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                        }
                    }
                    .padding(16)

                    Divider().overlay(HostTheme.border)

                    settingToggleRow(
                        title: "Automatic seamless updates",
                        subtitle: "Download, verify, and apply signed updates in the background when no controller is connected",
                        isOn: $updater.autoInstallUpdates
                    )

                    if updater.isRunningOutsideApplications {
                        Divider().overlay(HostTheme.border)
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Install to Applications")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(HostTheme.textPrimary)
                                Text("Move GamePad Host into /Applications so updates apply in place")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(HostTheme.textSecondary)
                            }
                            Spacer()
                            Button("Install") { updater.installToApplications() }
                                .buttonStyle(CleanActionButtonStyle(compact: true))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                    }
                }
            }

            let filtered = logger.entries.reversed().filter { !logErrorsOnly || $0.level == .warn || $0.level == .error }
            HStack {
                sectionTitle("Diagnostics & Logs (\(filtered.count))")
                Spacer()
                Button(logErrorsOnly ? "Warnings & Errors" : "All entries") { logErrorsOnly.toggle() }
                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                Button(logsCopied ? "Copied" : "Copy") {
                    let text = logger.entries.map { "[\($0.level.rawValue)] \($0.message)" }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    logsCopied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { logsCopied = false }
                }
                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                .disabled(logger.entries.isEmpty)
                Button("Export diagnostics") { controller.exportDiagnostics() }
                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                Button("Clear") { logger.clear() }
                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
            }

            SurfacePanel(padding: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        if filtered.isEmpty {
                            Text("No log entries")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundColor(HostTheme.textSecondary)
                        } else {
                            ForEach(filtered) { entry in
                                Text("[\(entry.level.rawValue)] \(entry.message)")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundColor(logColor(entry))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
                .frame(height: 185)
                .background(HostTheme.surfaceInset)
            }
        }
    }

    // MARK: - Helpers

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .bold))
            .textCase(.uppercase)
            .foregroundColor(HostTheme.textSecondary)
    }

    private func settingToggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(HostTheme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(HostTheme.textSecondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private var updateStatusLabel: String {
        switch updater.status {
        case .idle: return "Ready (\(updater.currentBuildSha))"
        case .checking: return "Checking…"
        case .upToDate(let ref): return "Up to date (\(ref))"
        case .available(let ver, _, _, _): return "Available: \(ver)"
        case .downloading(let p): return "Downloading \(Int(p * 100))%"
        case .installing: return "Installing…"
        case .readyToRelaunch: return "Relaunching…"
        case .error(let msg): return msg
        }
    }

    private var updateStatusColor: Color {
        switch updater.status {
        case .available: return HostTheme.accentAmber
        case .upToDate: return HostTheme.statusGreen
        case .error: return HostTheme.action
        default: return HostTheme.textSecondary
        }
    }

    private func logColor(_ entry: LogEntry) -> Color {
        switch entry.level {
        case .error: return HostTheme.action
        case .warn: return HostTheme.accentAmber
        case .info: return HostTheme.textPrimary
        }
    }
}
#endif

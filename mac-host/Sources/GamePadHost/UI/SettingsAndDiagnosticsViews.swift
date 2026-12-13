import AppKit
import SwiftUI

struct SettingsSheetView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var powerLogin: PowerAndLoginManager
    @ObservedObject var updater: AppUpdater
    @ObservedObject var permissions: PermissionsManager
    @ObservedObject var logger: HostLogger
    var showDoneButton: Bool = true
    @Environment(\.dismiss) private var dismiss

    @State private var deviceToRevoke: TrustedDevice?
    @State private var logErrorsOnly = false
    @State private var logsCopied = false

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
                    lastIp: activeId
                ),
                at: 0
            )
        }
        return list
    }

    var body: some View {
        VStack(spacing: 0) {
            if showDoneButton {
                HStack {
                    Text("Settings")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(PokeTheme.textPrimary)
                    Spacer()
                    Button("Done") { dismiss() }
                        .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(PokeTheme.surface)
                Divider().overlay(PokeTheme.border)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Startup & Keep awake
                    SurfacePanel(padding: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Startup & power")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(PokeTheme.textPrimary)
                            Toggle("Launch at login", isOn: $powerLogin.launchAtLogin)
                            Toggle("Keep Mac awake while connected", isOn: $powerLogin.keepAwakeWhileConnected)
                            Toggle("Allow phone clipboard sync (4 KB max)", isOn: $controller.clipboardSyncEnabled)
                            HStack {
                                Toggle("Enable input forwarding", isOn: $controller.injectionEnabled)
                                Spacer()
                                Button(controller.isRunning ? "Stop host" : "Start host") {
                                    controller.isRunning ? controller.stopHost() : controller.startHost()
                                }
                                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                            }
                        }
                    }

                    // Permissions
                    SurfacePanel(padding: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Permissions")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(PokeTheme.textPrimary)
                            HStack(spacing: 8) {
                                StatusDotLabel(
                                    text: permissions.hasAccessibility ? "Accessibility granted" : "Accessibility required",
                                    dotColor: permissions.hasAccessibility ? PokeTheme.statusGreen : PokeTheme.action
                                )
                                Spacer()
                                Button("Grant access") { permissions.requestAccessibility() }
                                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                                Button("Reset") { permissions.resetOldAccessibilityEntries() }
                                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                                Button("Refresh") { permissions.refresh(logResult: true) }
                                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                            }
                            HStack {
                                Text("Local Network access")
                                    .font(.system(size: 12.5))
                                    .foregroundColor(PokeTheme.textSecondary)
                                Spacer()
                                Button("Open System Settings") { permissions.openLocalNetworkPane() }
                                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                            }
                        }
                    }

                    // Trusted devices
                    SurfacePanel(padding: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Trusted devices (\(displayedDevices.count))")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(PokeTheme.textPrimary)
                            if displayedDevices.isEmpty {
                                Text("No paired phones saved.")
                                    .font(.caption)
                                    .foregroundColor(PokeTheme.textSecondary)
                            } else {
                                ForEach(displayedDevices) { dev in
                                    let isConnected = controller.connectedDeviceId == dev.id
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(dev.name)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundColor(PokeTheme.textPrimary)
                                            Text(isConnected ? "Connected now" : dev.id)
                                                .font(.system(size: 11.5, design: .monospaced))
                                                .foregroundColor(PokeTheme.textSecondary)
                                        }
                                        Spacer()
                                        if isConnected {
                                            Button("Disconnect") { controller.disconnectSession() }
                                                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                                        }
                                        Button("Revoke") { deviceToRevoke = dev }
                                            .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                                    }
                                }
                            }
                        }
                    }

                    // Updates
                    SurfacePanel(padding: 16) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Updates")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(PokeTheme.textPrimary)
                                Text("GamePad Host \(updater.currentVersion) (\(updater.currentBuildSha)) · \(updateStatusLabel)")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundColor(updateStatusColor)
                            }
                            Spacer()
                            switch updater.status {
                            case .checking, .downloading:
                                ProgressView().controlSize(.small)
                            case .available(_, _, let url, let sigUrl):
                                Button("Install update") { updater.downloadAndInstall(from: url, sigUrl: sigUrl) }
                                    .buttonStyle(CleanActionButtonStyle(compact: true))
                            default:
                                Button("Check for updates") { updater.checkForUpdates() }
                                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                            }
                        }
                    }

                    // Logs
                    SurfacePanel(padding: 16) {
                        let filtered = logger.entries.reversed().filter { !logErrorsOnly || $0.level == .warn || $0.level == .error }
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Logs (\(filtered.count))")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(PokeTheme.textPrimary)
                                if controller.decryptErrors > 0 {
                                    Text("· \(controller.decryptErrors) rejected")
                                        .font(.caption)
                                        .foregroundColor(PokeTheme.action)
                                }
                                Spacer()
                                Button(logErrorsOnly ? "Errors" : "All") { logErrorsOnly.toggle() }
                                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                                Button(logsCopied ? "Copied" : "Copy") {
                                    let text = logger.entries.map { "[\($0.level.rawValue)] \($0.message)" }.joined(separator: "\n")
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(text, forType: .string)
                                    logsCopied = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { logsCopied = false }
                                }
                                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                                Button("Clear") { logger.clear() }
                                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                            }

                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 4) {
                                    if filtered.isEmpty {
                                        Text("Empty")
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundColor(PokeTheme.textSecondary)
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
                                .padding(10)
                            }
                            .frame(height: 140)
                            .background(PokeTheme.surfaceInset)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
                .padding(20)
            }
            .background(PokeTheme.canvas)
        }
        .frame(width: 560, height: 600)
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
    }

    private var updateStatusLabel: String {
        switch updater.status {
        case .idle: return "Idle"
        case .checking: return "Checking…"
        case .upToDate(let ref): return "Up to date (\(ref))"
        case .available(let ver, _, _, _): return "Available: \(ver)"
        case .downloading(let p): return "Downloading \(Int(p * 100))%"
        case .readyToRelaunch: return "Relaunching…"
        case .error(let msg): return msg
        }
    }

    private var updateStatusColor: Color {
        switch updater.status {
        case .available: return PokeTheme.pokeAmber
        case .upToDate: return PokeTheme.statusGreen
        case .error: return PokeTheme.action
        default: return PokeTheme.textSecondary
        }
    }

    private func logColor(_ entry: LogEntry) -> Color {
        switch entry.level {
        case .error: return PokeTheme.action
        case .warn: return PokeTheme.pokeAmber
        case .info: return PokeTheme.textPrimary
        }
    }
}

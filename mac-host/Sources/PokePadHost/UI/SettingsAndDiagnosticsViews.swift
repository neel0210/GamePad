import AppKit
import SwiftUI

struct SettingsWindowView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var powerLogin: PowerAndLoginManager
    @ObservedObject var updater: AppUpdater
    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        Form {
            Section("Behavior") {
                Toggle("Keep Mac awake while connected", isOn: $powerLogin.keepAwakeWhileConnected)
                Toggle("Launch at login", isOn: $powerLogin.launchAtLogin)
                Toggle("Enable input forwarding", isOn: $controller.injectionEnabled)
            }

            Section("Permissions") {
                HStack {
                    StatusDotLabel(
                        text: permissions.hasAccessibility ? "Accessibility granted" : "Accessibility required",
                        dotColor: permissions.hasAccessibility ? PokeTheme.statusGreen : PokeTheme.action
                    )
                    Spacer()
                    Button("Grant access") { permissions.requestAccessibility() }
                    Button("Reset") { permissions.resetOldAccessibilityEntries() }
                    Button("Refresh") { permissions.refresh(logResult: true) }
                }
                HStack {
                    Text("Local Network")
                        .foregroundColor(PokeTheme.textSecondary)
                    Spacer()
                    Button("Open System Settings") { permissions.openLocalNetworkPane() }
                }
            }

            Section("Updates") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("PokePad Host \(updater.currentVersion) (\(updater.currentBuildSha))")
                            .font(.system(size: 12, design: .monospaced))
                        Text(updateStatusLabel)
                            .font(.caption)
                            .foregroundColor(updateStatusColor)
                    }
                    Spacer()
                    switch updater.status {
                    case .checking, .downloading:
                        ProgressView().controlSize(.small)
                    case .available(_, _, let url):
                        Button("Install update") { updater.downloadAndInstall(from: url) }
                    default:
                        Button("Check for updates") { updater.checkForUpdates() }
                    }
                }
            }

            Section("Emulators") {
                HStack {
                    Text("Detected: \(controller.emulatorLauncher.installedEmulators.map(\.name).joined(separator: ", ").nilIfEmpty ?? "None")")
                        .font(.caption)
                        .foregroundColor(PokeTheme.textSecondary)
                    Spacer()
                    Button("Rescan") { controller.emulatorLauncher.scanEmulators() }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 380)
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
        case .error: return PokeTheme.action
        default: return PokeTheme.textSecondary
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

struct DiagnosticsView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var advertiser: HostDiscoveryAdvertiser
    @ObservedObject var logger: HostLogger
    @State private var logErrorsOnly = false
    @State private var logsCopied = false

    private var portText: String {
        let p = advertiser.listeningPort == 0 ? 47890 : advertiser.listeningPort
        return "\(advertiser.lanIp):\(p)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Diagnostics")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(PokeTheme.textPrimary)
                    Text("Host endpoint \(portText) · \(controller.packetCount) packets · \(controller.decryptErrors) rejected")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(PokeTheme.textSecondary)
                }
                Spacer()
                Button("Test key") { controller.testInjectKey() }
                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                Button(controller.isRunning ? "Stop host" : "Start host") {
                    controller.isRunning ? controller.stopHost() : controller.startHost()
                }
                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
            }

            if controller.decryptErrors > 0 {
                HStack {
                    Text("\(controller.decryptErrors) rejected packets — re-scan QR on your phone if the host restarted.")
                        .font(.caption)
                        .foregroundColor(PokeTheme.action)
                    Spacer()
                    Button("Dismiss") { controller.resetDecryptErrors() }
                        .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                }
                .padding(10)
                .background(PokeTheme.surface)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.action, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            let filtered = logger.entries.reversed().filter { !logErrorsOnly || $0.level == .warn || $0.level == .error }
            HStack {
                Text("Activity log (\(filtered.count))")
                    .font(.system(size: 13, weight: .semibold))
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
                        Text("No log entries.")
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
                .padding(12)
            }
            .background(PokeTheme.surface)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(PokeTheme.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .padding(20)
        .frame(minWidth: 520, minHeight: 360)
        .background(PokeTheme.canvas)
    }

    private func logColor(_ entry: LogEntry) -> Color {
        switch entry.level {
        case .error: return PokeTheme.action
        case .warn: return PokeTheme.pokeAmber
        case .info: return PokeTheme.textPrimary
        }
    }
}

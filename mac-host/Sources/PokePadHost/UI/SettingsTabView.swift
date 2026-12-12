import SwiftUI

struct SettingsTabView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var powerLogin: PowerAndLoginManager
    @ObservedObject var updater: AppUpdater

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Power & Startup")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(PokeTheme.textPrimary)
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

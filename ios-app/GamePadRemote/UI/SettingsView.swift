import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    @State private var showClipboardSheet = false
    @State private var clipboardText = ""
    @State private var clipboardResult: String?
    @State private var confirmClearTrusted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GamePadHeader(title: "Settings")

                SectionCard {
                    VStack(alignment: .leading, spacing: 14) {
                        groupHeader("Controller")
                        toggleRow(
                            title: "Haptic feedback",
                            subtitle: model.settings.vibrationDisabled ? "Disabled" : "Vibrate on button press",
                            isOn: Binding(
                                get: { !model.settings.vibrationDisabled },
                                set: { enabled in model.updateSettings { $0.vibrationDisabled = !enabled } }
                            )
                        )
                        sliderRow(
                            label: "Vibration strength",
                            value: Binding(
                                get: { model.settings.hapticStrength },
                                set: { value in model.updateSettings { $0.hapticStrength = value } }
                            ),
                            range: 0...1,
                            format: { String(format: "%.0f%%", $0 * 100) }
                        )
                        sliderRow(
                            label: "Stick & D-Pad dead zone",
                            value: Binding(
                                get: { model.profile.deadZone },
                                set: { model.setDeadZone($0) }
                            ),
                            range: 0...0.35,
                            format: { String(format: "%.2f", $0) }
                        )
                        sliderRow(
                            label: "Stick sensitivity",
                            value: Binding(
                                get: { model.settings.stickSensitivity },
                                set: { value in
                                    model.updateSettings {
                                        $0.stickSensitivity = min(2, max(0.5, value))
                                    }
                                }
                            ),
                            range: 0.5...2,
                            format: { String(format: "%.1fx", $0) }
                        )
                        toggleRow(
                            title: "Left-handed layout",
                            subtitle: "Mirror D-Pad and face buttons horizontally",
                            isOn: Binding(
                                get: { model.profile.leftHanded },
                                set: { model.setLeftHanded($0) }
                            )
                        )
                        toggleRow(
                            title: "Mirrored layout",
                            subtitle: "Flip the whole control layout",
                            isOn: Binding(
                                get: { model.profile.mirrored },
                                set: { model.setMirrored($0) }
                            )
                        )
                        Picker("Remote theme", selection: Binding(
                            get: { model.settings.remoteTheme },
                            set: { theme in model.updateSettings { $0.remoteTheme = theme } }
                        )) {
                            ForEach(RemoteTheme.allCases) { theme in
                                Text(theme.label).tag(theme)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    .padding(16)
                }

                SectionCard {
                    VStack(alignment: .leading, spacing: 14) {
                        groupHeader("Session")
                        toggleRow(
                            title: "Keep screen on",
                            subtitle: "Prevent sleep while controller is open",
                            isOn: Binding(
                                get: { model.settings.keepScreenOn },
                                set: { value in model.updateSettings { $0.keepScreenOn = value } }
                            )
                        )
                        toggleRow(
                            title: "Immersive fullscreen",
                            subtitle: "Hide system bars while playing",
                            isOn: Binding(
                                get: { model.settings.immersiveFullscreen },
                                set: { value in model.updateSettings { $0.immersiveFullscreen = value } }
                            )
                        )
                        toggleRow(
                            title: "Show FPS counter",
                            subtitle: "Display live frame rate in remote HUD",
                            isOn: Binding(
                                get: { model.settings.showFpsBadge },
                                set: { value in model.updateSettings { $0.showFpsBadge = value } }
                            )
                        )
                        toggleRow(
                            title: "Auto-reconnect",
                            subtitle: "Resume session automatically when host wakes",
                            isOn: Binding(
                                get: { model.settings.autoReconnect },
                                set: { value in model.updateSettings { $0.autoReconnect = value } }
                            )
                        )
                    }
                    .padding(16)
                }

                SectionCard {
                    VStack(alignment: .leading, spacing: 14) {
                        groupHeader("Clipboard")
                        toggleRow(
                            title: "Clipboard sync",
                            subtitle: "Opt-in text sharing to paired computer (2 KB max)",
                            isOn: Binding(
                                get: { model.settings.clipboardSyncEnabled },
                                set: { value in model.updateSettings { $0.clipboardSyncEnabled = value } }
                            )
                        )
                        if model.settings.clipboardSyncEnabled {
                            Button {
                                clipboardText = UIPasteboard.general.string ?? ""
                                clipboardResult = nil
                                showClipboardSheet = true
                            } label: {
                                HStack {
                                    Text("Send clipboard now")
                                        .foregroundColor(AppPalette.textPrimary)
                                    Spacer()
                                    Text("Send ›")
                                        .foregroundColor(AppPalette.accentRed)
                                }
                            }
                            .disabled(model.connectionState != .connected)
                            if model.connectionState != .connected {
                                Text("Connect to a host first. Clipboard sync must also be enabled on the host.")
                                    .font(.caption)
                                    .foregroundColor(AppPalette.textMuted)
                            }
                        }
                    }
                    .padding(16)
                }

                SectionCard {
                    VStack(alignment: .leading, spacing: 14) {
                        groupHeader("Paired computers")
                        if model.trustedHosts.isEmpty {
                            Text("No paired computers. Trust records are stored only in the iOS Keychain.")
                                .font(.subheadline)
                                .foregroundColor(AppPalette.textSecondary)
                        } else {
                            ForEach(model.trustedHosts) { host in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(host.name)
                                            .foregroundColor(AppPalette.textPrimary)
                                        Text("\(host.address):\(host.port)")
                                            .font(.caption)
                                            .foregroundColor(AppPalette.textMuted)
                                    }
                                    Spacer()
                                    Button(role: .destructive) {
                                        model.forgetTrustedHost(id: host.id)
                                    } label: {
                                        Text("Forget")
                                    }
                                }
                            }
                            Button(role: .destructive) {
                                confirmClearTrusted = true
                            } label: {
                                Text("Clear all trusted hosts")
                            }
                        }
                    }
                    .padding(16)
                }

                Text("Updates install through Xcode, TestFlight, or the App Store — iOS apps cannot self-update like the Android APK. Version \(model.appVersion).")
                    .font(.footnote)
                    .foregroundColor(AppPalette.textMuted)
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(16)
        }
        .background(AppPalette.bgDeep)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showClipboardSheet) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Text is sent encrypted to the paired computer and placed on its clipboard. Maximum \(ProtocolConstants.maxClipboardBytes) bytes.")
                        .font(.subheadline)
                        .foregroundColor(AppPalette.textSecondary)
                    TextEditor(text: $clipboardText)
                        .frame(minHeight: 160)
                        .padding(8)
                        .background(AppPalette.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityLabel("Clipboard text")
                    Text("\(clipboardText.utf8.count) / \(ProtocolConstants.maxClipboardBytes) bytes")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(
                            clipboardText.utf8.count > ProtocolConstants.maxClipboardBytes
                                ? AppPalette.accentRed
                                : AppPalette.textMuted
                        )
                    if let clipboardResult {
                        Text(clipboardResult)
                            .font(.subheadline)
                            .foregroundColor(AppPalette.emerald)
                    }
                    Spacer()
                }
                .padding(16)
                .background(AppPalette.bgDeep)
                .navigationTitle("Send clipboard")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showClipboardSheet = false }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Send") {
                            if model.sendClipboard(clipboardText) {
                                clipboardResult = "Sent to computer."
                                showClipboardSheet = false
                            } else {
                                clipboardResult = "Not sent: enable clipboard sync, connect, and keep text within the size limit."
                            }
                        }
                        .disabled(clipboardText.isEmpty)
                    }
                }
            }
        }
        .confirmationDialog(
            "Clear all trusted hosts?",
            isPresented: $confirmClearTrusted,
            titleVisibility: .visible
        ) {
            Button("Clear all", role: .destructive) {
                model.clearTrustedHosts()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You will need to pair again with the QR code or PIN for every computer.")
        }
    }

    private func groupHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption.bold())
            .foregroundColor(AppPalette.textMuted)
            .accessibilityAddTraits(.isHeader)
    }

    private func toggleRow(
        title: String,
        subtitle: String,
        isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundColor(AppPalette.textPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(AppPalette.textMuted)
            }
        }
        .tint(AppPalette.accentRed)
    }

    private func sliderRow(
        label: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        format: @escaping (Double) -> String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label)
                    .foregroundColor(AppPalette.textPrimary)
                Spacer()
                Text(format(value.wrappedValue))
                    .font(.subheadline.monospacedDigit())
                    .foregroundColor(AppPalette.textSecondary)
            }
            Slider(value: value, in: range)
                .tint(AppPalette.accentRed)
                .accessibilityLabel(label)
                .accessibilityValue(format(value.wrappedValue))
        }
    }
}

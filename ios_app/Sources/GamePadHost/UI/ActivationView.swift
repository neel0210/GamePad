#if os(macOS)
import AppKit
import SwiftUI

struct ActivationView: View {
    @ObservedObject var licenseStore: LicenseStore
    @State private var keyInput: String = ""

    private var looksLikeKey: Bool {
        let upper = keyInput.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return (upper.hasPrefix("GPP1-") && upper.count >= 24) || upper.hasPrefix("GPP://ACTIVATE")
    }

    var body: some View {
        VStack(spacing: 18) {
            Spacer()

            Text("GAMEPAD PRO")
                .font(.system(size: 11, weight: .bold))
                .tracking(1.1)
                .foregroundColor(HostTheme.shellAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(HostTheme.surfaceInset)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            Text("Activate GamePad Pro")
                .font(.system(size: 24, weight: .bold))
                .foregroundColor(HostTheme.textPrimary)

            Text("Paste your license key to unlock Windows, macOS, and Android.")
                .font(.system(size: 13))
                .foregroundColor(HostTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)

            SurfacePanel(padding: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("License Key")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(HostTheme.textPrimary)
                        Spacer()
                        Text(looksLikeKey ? "Key detected" : "GPP1 format")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(looksLikeKey ? HostTheme.statusGreen : HostTheme.textSecondary)
                    }

                    TextEditor(text: $keyInput)
                        .font(.system(size: 12, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .frame(height: 80)
                        .padding(6)
                        .background(HostTheme.surfaceInset)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(HostTheme.border, lineWidth: 1)
                        )

                    if let err = licenseStore.error {
                        Text(err)
                            .font(.system(size: 12))
                            .foregroundColor(HostTheme.action)
                    }

                    HStack(spacing: 10) {
                        Button("Paste from Clipboard") {
                            if let str = NSPasteboard.general.string(forType: .string) {
                                keyInput = str.trimmingCharacters(in: .whitespacesAndNewlines)
                                licenseStore.error = nil
                            }
                        }
                        .buttonStyle(CleanSecondaryButtonStyle())
                        .disabled(licenseStore.isBusy)

                        if !keyInput.isEmpty {
                            Button("Clear") {
                                keyInput = ""
                                licenseStore.error = nil
                            }
                            .buttonStyle(CleanSecondaryButtonStyle())
                            .disabled(licenseStore.isBusy)
                        }

                        Spacer()

                        Button(licenseStore.isBusy ? "Verifying…" : "Activate License") {
                            Task {
                                if await licenseStore.activate(keyInput) {
                                    keyInput = ""
                                }
                            }
                        }
                        .buttonStyle(CleanActionButtonStyle())
                        .disabled(licenseStore.isBusy || keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .frame(maxWidth: 520)

            Spacer()
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HostTheme.canvas.ignoresSafeArea())
    }
}
#endif

import SwiftUI

struct AboutView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GamePadHeader(title: "Help & About")

                SectionCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("GamePad Remote \(model.appVersion)")
                            .font(.headline)
                            .foregroundColor(AppPalette.textPrimary)
                        Text("Open-source, non-profit Wi-Fi gamepad remote encrypted with SPAKE2-P256 and ChaCha20-Poly1305. Zero ads, telemetry, or accounts.")
                            .font(.subheadline)
                            .foregroundColor(AppPalette.textSecondary)
                        Text("Developer: Neel (Neel0210)")
                            .font(.subheadline)
                            .foregroundColor(AppPalette.textPrimary)
                        Link(
                            "GitHub: github.com/neel0210/GamePad",
                            destination: URL(string: "https://github.com/neel0210/GamePad")!
                        )
                        .font(.subheadline)
                    }
                    .padding(16)
                }

                SectionCard {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Troubleshooting")
                            .font(.headline)
                            .foregroundColor(AppPalette.textPrimary)
                        trouble(
                            question: "Can't find my computer",
                            answer: "Confirm both devices are on the same Wi-Fi subnet, grant Local Network access when iOS asks, allow the host through the computer firewall, or use Manual IP. Guest/AP isolation on the router will block discovery and pairing."
                        )
                        trouble(
                            question: "Buttons not working in game",
                            answer: "Grant Accessibility permission to GamePad Host on macOS (or focus the game window on Windows) and make sure input is not paused on the host."
                        )
                        trouble(
                            question: "Pairing code rejected",
                            answer: "Pairing is closed by default. Click New PIN on the host, then scan or enter the fresh code within 300 seconds. Five failed attempts close pairing until you reopen it."
                        )
                        trouble(
                            question: "Clipboard does not arrive",
                            answer: "Enable Clipboard sync in this app's Settings and on the host. Text is capped at 2 KB on the wire."
                        )
                    }
                    .padding(16)
                }

                SectionCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Privacy")
                            .font(.headline)
                            .foregroundColor(AppPalette.textPrimary)
                        Text("Input only: this app forwards controller, touch, and mouse input over your local network. It does not capture or stream screen video or audio. Camera access is used only to scan pairing QR codes. Pairing keys stay in the iOS Keychain on this device.")
                            .font(.subheadline)
                            .foregroundColor(AppPalette.textSecondary)
                    }
                    .padding(16)
                }
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(16)
        }
        .background(AppPalette.bgDeep)
        .navigationTitle("Help & About")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func trouble(question: String, answer: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(question)
                .font(.subheadline.bold())
                .foregroundColor(AppPalette.textPrimary)
            Text(answer)
                .font(.subheadline)
                .foregroundColor(AppPalette.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

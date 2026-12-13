import SwiftUI

struct PlayTabView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var advertiser: HostDiscoveryAdvertiser
    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                UpdateBannerView(updater: controller.updater)

                if !permissions.hasAccessibility {
                    grantAccessView
                } else if controller.connectedDeviceName == nil || controller.forcePairMode {
                    pairView
                } else {
                    connectedPlayView
                }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var grantAccessView: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Grant Accessibility access")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(PokeTheme.textPrimary)
                Text("PokePad needs Accessibility permission to forward button presses to your Mac.")
                    .font(.system(size: 13))
                    .foregroundColor(PokeTheme.textSecondary)
            }

            SurfacePanel(padding: 28) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Enable PokePad Host in System Settings -> Privacy & Security -> Accessibility.")
                        .font(.system(size: 13))
                        .foregroundColor(PokeTheme.textPrimary)

                    HStack(spacing: 10) {
                        Button("Grant access") {
                            permissions.requestAccessibility()
                        }
                        .buttonStyle(CleanActionButtonStyle())

                        Button("Reset entries") {
                            permissions.resetOldAccessibilityEntries()
                        }
                        .buttonStyle(CleanSecondaryButtonStyle())

                        Button("Refresh") {
                            permissions.refresh(logResult: true)
                        }
                        .buttonStyle(CleanSecondaryButtonStyle())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var pairView: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pair your phone")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundColor(PokeTheme.textPrimary)
                    Text("Open PokePad on Android and scan this code.")
                        .font(.system(size: 13))
                        .foregroundColor(PokeTheme.textSecondary)
                }
                Spacer()
                if controller.connectedDeviceName != nil {
                    Button("Back to Play") {
                        controller.forcePairMode = false
                    }
                    .buttonStyle(CleanSecondaryButtonStyle())
                }
            }

            SurfacePanel(padding: 32) {
                HStack(alignment: .center, spacing: 36) {
                    Group {
                        if let qr = advertiser.qrImage {
                            Image(nsImage: qr)
                                .resizable()
                                .interpolation(.none)
                                .frame(width: 210, height: 210)
                                .padding(10)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        } else {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(PokeTheme.surfaceInset)
                                .frame(width: 230, height: 230)
                        }
                    }

                    VStack(alignment: .leading, spacing: 16) {
                        Text("Or type this PIN")
                            .font(.system(size: 13))
                            .foregroundColor(PokeTheme.textSecondary)

                        PinTilesView(pin: advertiser.currentPin)

                        HStack(spacing: 10) {
                            Button("New PIN") {
                                advertiser.regeneratePairingCode()
                                HostLogger.shared.log("Regenerated pairing PIN")
                            }
                            .buttonStyle(CleanSecondaryButtonStyle())
                        }

                        Text("Both devices need the same Wi-Fi.")
                            .font(.system(size: 13))
                            .foregroundColor(PokeTheme.textSecondary)
                            .padding(.top, 4)

                        let port = advertiser.listeningPort == 0 ? 47890 : advertiser.listeningPort
                        Text("\(advertiser.lanIp):\(port)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(PokeTheme.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var isQuiet: Bool {
        controller.connectionHealth == .stale || controller.connectionHealth == .disconnected
    }

    private var signalTitle: String {
        switch controller.connectionHealth {
        case .connected: return "Live"
        case .stale: return "Quiet"
        case .disconnected: return "Lost"
        case .standby: return "Standby"
        }
    }

    private var sessionString: String {
        let upMin = controller.uptimeSeconds / 60
        let upSec = controller.uptimeSeconds % 60
        return String(format: "%02d:%02d", upMin, upSec)
    }

    private var connectedPlayView: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(isQuiet ? "Phone went quiet" : "Ready to play")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundColor(PokeTheme.textPrimary)
                    Text(isQuiet
                         ? "No packets received recently. Tap Play on your phone to reconnect."
                         : "Press anything on your phone to see it here.")
                        .font(.system(size: 13))
                        .foregroundColor(PokeTheme.textSecondary)
                }
                Spacer()
                Button(controller.injectionEnabled ? "Pause input" : "Resume input") {
                    controller.injectionEnabled.toggle()
                }
                .buttonStyle(CleanSecondaryButtonStyle())
            }

            SurfacePanel(padding: 28) {
                HandheldControllerView(
                    mode: .live(
                        mask: controller.lastButtons,
                        gamepad: controller.lastGamepad
                    )
                )
            }

            HStack(spacing: 40) {
                MetricReadoutView(value: signalTitle, label: "Signal")
                MetricReadoutView(value: "\(Int(controller.packetsPerSecond))/s", label: "Packets")
                MetricReadoutView(value: sessionString, label: "Session")
                MetricReadoutView(value: controller.selectedEmulator.shortLabel, label: "Keymap")
                Spacer()
            }
            .padding(.top, 2)
        }
    }
}

private struct MetricReadoutView: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(PokeTheme.textPrimary)
            Text(label)
                .font(.system(size: 12.5))
                .foregroundColor(PokeTheme.textSecondary)
        }
    }
}

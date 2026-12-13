import SwiftUI

struct DevicesTabView: View {
    @ObservedObject var controller: HostController
    @Binding var selectedTab: HostTab
    @State private var deviceToRevoke: TrustedDevice?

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
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Devices")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundColor(PokeTheme.textPrimary)
                        Text("Phones allowed to control this Mac.")
                            .font(.system(size: 13))
                            .foregroundColor(PokeTheme.textSecondary)
                    }
                    Spacer()
                    Button("Pair a phone") {
                        controller.forcePairMode = true
                        selectedTab = .play
                    }
                    .buttonStyle(CleanActionButtonStyle())
                }

                if displayedDevices.isEmpty {
                    SurfacePanel(padding: 32) {
                        Text("No phones paired yet. Use Pair a phone to connect an Android device.")
                            .font(.system(size: 13))
                            .foregroundColor(PokeTheme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    SurfacePanel(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(displayedDevices.enumerated()), id: \.element.id) { idx, dev in
                                let isConnected = controller.connectedDeviceId == dev.id
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(dev.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(PokeTheme.textPrimary)
                                        Text(isConnected ? "Connected now" : "Paired \(dev.pairedAt.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.system(size: 12.5))
                                            .foregroundColor(PokeTheme.textSecondary)
                                    }
                                    Spacer()
                                    if isConnected {
                                        Button("Disconnect") {
                                            controller.disconnectSession()
                                        }
                                        .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                                    }
                                    Button("Revoke") {
                                        deviceToRevoke = dev
                                    }
                                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                                }
                                .padding(.horizontal, 20)
                                .padding(.vertical, 16)

                                if idx < displayedDevices.count - 1 {
                                    Divider()
                                        .overlay(PokeTheme.border)
                                        .padding(.horizontal, 20)
                                }
                            }
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
}

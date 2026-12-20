import SwiftUI

public struct HomeView: View {
    @ObservedObject var viewModel: GamePadViewModel
    @Binding var openPinChooserSignal: Bool
    let onPairHost: (DiscoveredHost) -> Void
    let onOpenQrScanner: () -> Void
    let onOpenRemote: () -> Void

    @State private var showSettings = false
    @State private var showPinChooser = false
    @State private var showConsoleSheet = false
    @State private var showLayoutEditor = false
    @State private var manualIp = ""
    @State private var manualPort = "47890"

    public var body: some View {
        let primarySaved = viewModel.trustedHosts.first
        let isPaired = !viewModel.trustedHosts.isEmpty || viewModel.connectionState != .disconnected

        ZStack(alignment: .top) {
            AppPalette.bgDeep.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 16) {
                    // Header
                    HStack {
                        HStack(spacing: 10) {
                            LogoBadgeView(size: 30)
                            Text("GamePad")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(AppPalette.textPrimary)
                        }
                        Spacer()
                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(AppPalette.textPrimary)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Settings")
                    }

                    // Connection error banner
                    if let err = viewModel.connectionError {
                        SectionCard(borderColor: AppPalette.accentRed.opacity(0.65)) {
                            HStack(spacing: 12) {
                                Text(err)
                                    .font(.footnote)
                                    .foregroundStyle(AppPalette.accentRed)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button("Dismiss") {
                                    viewModel.clearConnectionError()
                                }
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(AppPalette.indigoBright)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        }
                    }

                    // Version mismatch banner
                    if let notice = viewModel.peerVersionNotice {
                        SectionCard(borderColor: AppPalette.appGold.opacity(0.75)) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(notice.localIsOlder
                                     ? "Update iOS Remote (v\(notice.localVersion) < Host v\(notice.peerVersion))"
                                     : "Host app is older (Host v\(notice.peerVersion) < Remote v\(notice.localVersion))")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppPalette.textPrimary)
                                HStack {
                                    Text(notice.localIsOlder
                                         ? "Install the latest GamePad Remote build."
                                         : "Update GamePad Host on your computer to match.")
                                        .font(.caption)
                                        .foregroundStyle(AppPalette.textSecondary)
                                    Spacer()
                                    Button("Later") {
                                        viewModel.dismissPeerVersionNotice()
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppPalette.indigoBright)
                                }
                            }
                            .padding(16)
                        }
                    }

                    // Paired / connected computer card
                    if isPaired {
                        let computerName = viewModel.activeHostName ?? primarySaved?.name ?? "Computer"
                        let dotColor: Color = {
                            switch viewModel.connectionState {
                            case .connected: return AppPalette.appEmeraldBright
                            case .connecting, .reconnecting: return AppPalette.appGold
                            case .disconnected: return AppPalette.textSecondary
                            }
                        }()
                        let subtitle: String = {
                            switch viewModel.connectionState {
                            case .connected:
                                return "Ready · Wi-Fi · \(Int(viewModel.wifiRttMs.rounded())) ms"
                            case .connecting:
                                return "Connecting over Wi-Fi…"
                            case .reconnecting:
                                return "Reconnecting…"
                            case .disconnected:
                                if let s = primarySaved {
                                    return "Saved · \(s.address):\(s.port)"
                                }
                                return "Standby"
                            }
                        }()

                        SectionCard {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    HStack(spacing: 8) {
                                        Circle()
                                            .fill(dotColor)
                                            .frame(width: 10, height: 10)
                                        Text(computerName)
                                            .font(.headline)
                                            .foregroundStyle(viewModel.connectionState == .connected ? AppPalette.appEmeraldBright : AppPalette.textPrimary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if let primarySaved {
                                        Button("Forget") {
                                            viewModel.forgetTrustedHost(primarySaved.id)
                                        }
                                        .font(.footnote.weight(.medium))
                                        .foregroundStyle(AppPalette.textSecondary)
                                    }
                                }

                                Text(subtitle)
                                    .font(.footnote)
                                    .foregroundStyle(AppPalette.textSecondary)

                                if viewModel.connectionState == .connecting || viewModel.connectionState == .reconnecting {
                                    ProgressView()
                                        .tint(AppPalette.indigoBright)
                                }

                                Button {
                                    if viewModel.connectionState != .connected, let s = primarySaved {
                                        viewModel.connect(to: DiscoveredHost(id: s.id, name: s.name, address: s.address, port: s.port))
                                    }
                                    onOpenRemote()
                                } label: {
                                    Text("Start playing")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity, minHeight: 48)
                                        .background(AppPalette.accentRed)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            }
                            .padding(18)
                        }
                    }

                    // Pair a computer card
                    SectionCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Pair a computer")
                                .font(.headline)
                                .foregroundStyle(AppPalette.textPrimary)

                            Button(action: onOpenQrScanner) {
                                HStack(spacing: 8) {
                                    Image(systemName: "qrcode.viewfinder")
                                    Text("Scan QR code")
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(isPaired ? AppPalette.indigoShell : AppPalette.accentRed)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }

                            Button {
                                showPinChooser = true
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "key.fill")
                                    Text("Enter 6-digit PIN")
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppPalette.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(AppPalette.cardSurfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(AppPalette.cardBorder, lineWidth: 1)
                                )
                            }

                            HStack {
                                Text(viewModel.isScanningHosts ? "Scanning Wi-Fi…" : "\(viewModel.hosts.count) host(s) on Wi-Fi")
                                    .font(.footnote)
                                    .foregroundStyle(AppPalette.textSecondary)
                                Spacer()
                                Button("Rescan") {
                                    viewModel.refreshWifiDevices()
                                }
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(AppPalette.indigoBright)
                            }

                            if viewModel.isScanningHosts {
                                ProgressView()
                                    .tint(AppPalette.indigoBright)
                            }
                        }
                        .padding(18)
                    }

                    // Controller card
                    SectionCard {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Controller")
                                .font(.headline)
                                .foregroundStyle(AppPalette.textPrimary)
                                .padding(.bottom, 10)

                            Button {
                                showConsoleSheet = true
                            } label: {
                                HStack {
                                    Text("Console")
                                        .font(.subheadline)
                                        .foregroundStyle(AppPalette.textPrimary)
                                    Spacer()
                                    Text("\(viewModel.controllerProfile.consoleType.label) ›")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppPalette.indigoBright)
                                }
                                .frame(minHeight: 48)
                            }

                            Divider().background(AppPalette.cardBorder)

                            Button {
                                showLayoutEditor = true
                            } label: {
                                HStack {
                                    Text("Button layout")
                                        .font(.subheadline)
                                        .foregroundStyle(AppPalette.textPrimary)
                                    Spacer()
                                    Text("Edit ›")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppPalette.indigoBright)
                                }
                                .frame(minHeight: 48)
                            }
                        }
                        .padding(18)
                    }

                    if viewModel.isPad {
                        Text("Optimized for iPad · Full-screen multi-touch controller")
                            .font(.caption)
                            .foregroundStyle(AppPalette.textMuted)
                            .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            viewModel.startDiscovery()
            viewModel.attemptAutoReconnect()
        }
        .onDisappear {
            viewModel.stopDiscovery()
        }
        .onChange(of: openPinChooserSignal) { trigger in
            if trigger {
                openPinChooserSignal = false
                showPinChooser = true
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheetView(viewModel: viewModel)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showPinChooser) {
            PinHostChooserSheet(
                viewModel: viewModel,
                manualIp: $manualIp,
                manualPort: $manualPort,
                onSelectHost: { host in
                    showPinChooser = false
                    onPairHost(host)
                },
                onCancel: { showPinChooser = false }
            )
            .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showConsoleSheet) {
            ConsolePickerSheet(viewModel: viewModel)
                .presentationDetents([.medium])
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showLayoutEditor) {
            LayoutEditorSheet(viewModel: viewModel)
                .preferredColorScheme(.dark)
        }
    }
}

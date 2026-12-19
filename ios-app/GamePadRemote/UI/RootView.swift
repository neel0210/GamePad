import SwiftUI

enum RootSection: String, CaseIterable, Identifiable {
    case home = "Home"
    case settings = "Settings"
    case about = "Help & About"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .home: return "gamecontroller.fill"
        case .settings: return "gearshape.fill"
        case .about: return "questionmark.circle.fill"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase

    @State private var section: RootSection? = .home
    @State private var pairingHost: DiscoveredHost?
    @State private var showScanner = false
    @State private var showRemote = false
    @State private var pendingOpenRemote = false
    @State private var showQrConsent = false

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                NavigationSplitView {
                    List(RootSection.allCases, selection: $section) { item in
                        Label(item.rawValue, systemImage: item.systemImage)
                            .tag(item as RootSection?)
                    }
                    .navigationTitle("GamePad Remote")
                } detail: {
                    detailView
                }
            } else {
                NavigationStack {
                    detailView
                        .toolbar {
                            ToolbarItem(placement: .navigationBarTrailing) {
                                Menu {
                                    ForEach(RootSection.allCases) { item in
                                        Button {
                                            section = item
                                        } label: {
                                            Label(item.rawValue, systemImage: item.systemImage)
                                        }
                                    }
                                } label: {
                                    Image(systemName: "line.3.horizontal")
                                        .accessibilityLabel("Menu")
                                }
                            }
                        }
                }
            }
        }
        .background(AppPalette.bgDeep)
        .onAppear {
            model.start()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                model.start()
            } else if phase == .background {
                model.handleBackground()
            }
        }
        .onChange(of: model.connectionState) { state in
            if pendingOpenRemote && state == .connected && pairingHost == nil && !showScanner {
                pendingOpenRemote = false
                showRemote = true
            } else if state == .disconnected {
                pendingOpenRemote = false
            }
        }
        .onChange(of: showRemote) { shown in
            if !shown && model.pendingQrPairing != nil && pairingHost == nil && !showScanner {
                showQrConsent = true
            }
        }
        .onOpenURL { url in
            // Deep-linked pairing codes get the same consent sheet as scans:
            // never pair straight from a link.
            if let payload = QrPairingParser.parse(url.absoluteString) {
                model.pendingQrPairing = payload
                if !showRemote && pairingHost == nil && !showScanner {
                    showQrConsent = true
                }
            } else {
                model.connectionError = "That pairing link is not a valid GamePad v2 code."
            }
        }
        .sheet(item: $pairingHost, onDismiss: {
            if pendingOpenRemote && model.connectionState == .connected {
                pendingOpenRemote = false
                showRemote = true
            } else if model.pendingQrPairing != nil && !showRemote {
                showQrConsent = true
            }
        }) { host in
            PairingView(host: host) { success in
                pairingHost = nil
                if success {
                    pendingOpenRemote = true
                }
            }
            .environmentObject(model)
        }
        .sheet(isPresented: $showScanner, onDismiss: {
            if model.pendingQrPairing != nil && !showRemote {
                showQrConsent = true
            }
        }) {
            QRScannerView(
                onScanned: { payload in
                    model.pendingQrPairing = payload
                    showScanner = false
                },
                onCancel: { showScanner = false }
            )
        }
        .fullScreenCover(isPresented: $showRemote) {
            RemoteView(onExit: { showRemote = false })
                .environmentObject(model)
        }
        .alert(
            "Pair with this host?",
            isPresented: Binding(
                get: { showQrConsent && model.pendingQrPairing != nil },
                set: { if !$0 { showQrConsent = false; model.pendingQrPairing = nil } }
            ),
            presenting: model.pendingQrPairing
        ) { payload in
            Button("Pair") {
                model.pendingQrPairing = nil
                showQrConsent = false
                pendingOpenRemote = true
                model.pairWithQr(payload) { success in
                    if !success {
                        pendingOpenRemote = false
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                showQrConsent = false
                model.pendingQrPairing = nil
            }
        } message: { payload in
            Text(
                "\"\(payload.name)\" at \(payload.host):\(payload.port)\n\n"
                    + "Pairing lets this host receive keyboard, mouse, and "
                    + "gamepad input from your device. Only continue if you "
                    + "scanned the code shown on your own computer."
            )
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch section ?? .home {
        case .home:
            HomeView(
                onPairHost: { pairingHost = $0 },
                onOpenScanner: { showScanner = true },
                onOpenRemote: {
                    if model.connectionState == .connected {
                        showRemote = true
                    } else {
                        pendingOpenRemote = true
                        model.attemptAutoReconnect()
                    }
                }
            )
        case .settings:
            SettingsView()
        case .about:
            AboutView()
        }
    }
}

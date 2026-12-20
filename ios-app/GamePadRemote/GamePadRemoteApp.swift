import SwiftUI

@main
struct GamePadRemoteApp: App {
    @UIApplicationDelegateAdaptor(GamePadAppDelegate.self) private var appDelegate
    @StateObject private var viewModel = GamePadViewModel()

    enum Route: Identifiable, Equatable {
        case home
        case pairing(DiscoveredHost)
        case qrScanner
        case remote

        var id: String {
            switch self {
            case .home: return "home"
            case .pairing(let h): return "pair:\(h.id)"
            case .qrScanner: return "qr"
            case .remote: return "remote"
            }
        }
    }

    @State private var activeModal: Route?
    @State private var openPinChooserSignal = false

    var body: some Scene {
        WindowGroup {
            HomeView(
                viewModel: viewModel,
                openPinChooserSignal: $openPinChooserSignal,
                onPairHost: { host in
                    activeModal = .pairing(host)
                },
                onOpenQrScanner: {
                    activeModal = .qrScanner
                },
                onOpenRemote: {
                    activeModal = .remote
                }
            )
            .preferredColorScheme(.dark)
            .fullScreenCover(item: $activeModal) { route in
                switch route {
                case .home:
                    EmptyView()
                case .pairing(let host):
                    PairingView(viewModel: viewModel, host: host) {
                        activeModal = viewModel.connectionState == .connected ? .remote : nil
                    }
                    .preferredColorScheme(.dark)
                case .qrScanner:
                    QrScannerView(
                        onScanned: { payload in
                            Task {
                                let res = await viewModel.pairWithQr(payload)
                                await MainActor.run {
                                    switch res {
                                    case .success:
                                        activeModal = .remote
                                    case .failure:
                                        activeModal = nil
                                    }
                                }
                            }
                        },
                        onCancel: {
                            activeModal = nil
                        },
                        onFallbackPin: {
                            activeModal = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                openPinChooserSignal = true
                            }
                        }
                    )
                    .preferredColorScheme(.dark)
                case .remote:
                    RemoteView(viewModel: viewModel) {
                        activeModal = nil
                    }
                    .preferredColorScheme(.dark)
                }
            }
            .onOpenURL { url in
                if let payload = QrPairingParser.parse(url.absoluteString) {
                    Task {
                        let res = await viewModel.pairWithQr(payload)
                        await MainActor.run {
                            if case .success = res {
                                activeModal = .remote
                            }
                        }
                    }
                }
            }
        }
    }
}

import SwiftUI
#if os(iOS)
import UIKit
#endif
#if os(macOS)
import GamePadHost
#endif

#if os(iOS)
final class GamePadAppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .allButUpsideDown

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        Self.orientationLock
    }

    static func setOrientation(_ mask: UIInterfaceOrientationMask, preferred: UIInterfaceOrientationMask? = nil) {
        orientationLock = mask
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else { return }
        for window in scene.windows {
            window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        if #available(iOS 16.0, *) {
            let target = preferred ?? mask
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: target)) { _ in }
        } else {
            let targetOrientation: UIInterfaceOrientation
            if mask == .landscape {
                targetOrientation = .landscapeRight
            } else if mask == .portrait {
                targetOrientation = .portrait
            } else {
                targetOrientation = .unknown
            }
            if targetOrientation != .unknown {
                UIDevice.current.setValue(targetOrientation.rawValue, forKey: "orientation")
            }
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }
}
#endif

@main
struct GamePadApp: App {
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @UIApplicationDelegateAdaptor(GamePadAppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()
    #endif

    var body: some Scene {
        #if os(macOS)
        GamePadHostMainScene()
        #else
        WindowGroup {
            ZStack {
                AppPalette.bgDeep.ignoresSafeArea()
                switch appState.screen {
                case .home:
                    HomeView(discovery: appState.discovery)
                        .transition(.opacity)
                case .remote:
                    GamepadView()
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: appState.screen)
            .environmentObject(appState)
            .tint(AppPalette.indigoBright)
            .preferredColorScheme(.dark)
            .onAppear {
                appState.updateIdleTimer()
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    appState.updateIdleTimer()
                } else if phase == .background {
                    UIApplication.shared.isIdleTimerDisabled = false
                }
            }
            .onOpenURL { url in
                appState.handleIncomingURL(url)
            }
            .sheet(isPresented: $appState.showActivationSheet) {
                ActivationView()
                    .environmentObject(appState)
                    .presentationDragIndicator(.visible)
            }
        }
        #endif
    }
}

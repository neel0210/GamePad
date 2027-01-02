import SwiftUI
#if os(macOS)
import GamePadHost
#endif

@main
struct GamePadApp: App {
    #if os(iOS)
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

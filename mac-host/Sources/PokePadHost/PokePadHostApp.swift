import AppKit
import SwiftUI

@main
struct PokePadHostApp: App {
    @StateObject private var controller = HostController()
    @State private var selectedTab: HostTab = .play
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("PokePad Host", id: "main") {
            MainHostWindowView(
                controller: controller,
                permissions: controller.permissions,
                selectedTab: $selectedTab
            )
            .frame(minWidth: 740, minHeight: 500)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 920, height: 610)
        .commands {
            CommandGroup(replacing: .help) {
                Button("Diagnostics…") {
                    openWindow(id: "diagnostics")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra(
            "PokePad Host",
            systemImage: controller.isRemoteControlActive
                ? "dot.radiowaves.left.and.right"
                : (controller.isRunning ? "gamecontroller.fill" : "gamecontroller")
        ) {
            MenuBarQuickView(controller: controller)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsWindowView(
                controller: controller,
                powerLogin: controller.powerLogin,
                updater: controller.updater,
                permissions: controller.permissions
            )
        }

        Window("Diagnostics", id: "diagnostics") {
            DiagnosticsView(
                controller: controller,
                advertiser: controller.advertiser,
                logger: HostLogger.shared
            )
        }
        .defaultSize(width: 600, height: 420)
    }
}

struct MainHostWindowView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var permissions: PermissionsManager
    @Binding var selectedTab: HostTab

    var body: some View {
        HStack(spacing: 0) {
            SidebarNavView(controller: controller, selectedTab: $selectedTab)

            Group {
                switch selectedTab {
                case .play:
                    PlayTabView(
                        controller: controller,
                        advertiser: controller.advertiser,
                        permissions: permissions
                    )
                case .controls:
                    ControlsTabView(controller: controller)
                case .library:
                    LibraryTabView(
                        controller: controller,
                        launcher: controller.emulatorLauncher,
                        selectedTab: $selectedTab
                    )
                case .devices:
                    DevicesTabView(
                        controller: controller,
                        selectedTab: $selectedTab
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(PokeTheme.canvas.ignoresSafeArea())
        }
    }
}

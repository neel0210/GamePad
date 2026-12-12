import AppKit
import SwiftUI

@main
struct PokePadHostApp: App {
    @StateObject private var controller = HostController()
    @State private var selectedTab: HostTab = .dashboard

    var body: some Scene {
        Window("PokePad Host", id: "main") {
            MainHostWindowView(
                controller: controller,
                permissions: controller.permissions,
                selectedTab: $selectedTab
            )
            .frame(minWidth: 400, minHeight: 480)
            .preferredColorScheme(.dark)
        }
        .defaultSize(width: 940, height: 640)

        MenuBarExtra(
            "PokePad Host",
            systemImage: controller.isRemoteControlActive
                ? "dot.radiowaves.left.and.right"
                : (controller.isRunning ? "gamecontroller.fill" : "gamecontroller")
        ) {
            MenuBarQuickView(controller: controller)
                .frame(width: 340)
                .preferredColorScheme(.dark)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MainHostWindowView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var permissions: PermissionsManager
    @Binding var selectedTab: HostTab

    var body: some View {
        VStack(spacing: 0) {
            HeaderBarView(controller: controller, selectedTab: $selectedTab)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(PokeTheme.headerBg)
                .overlay(Rectangle().frame(height: 1).foregroundColor(PokeTheme.cardBorder), alignment: .bottom)

            VStack(spacing: 16) {
                if !permissions.hasAccessibility {
                    PermissionsBannerView(permissions: permissions)
                }
                UpdateBannerView(updater: controller.updater)

                switch selectedTab {
                case .dashboard:
                    DashboardTwoColumnView(
                        controller: controller,
                        advertiser: controller.advertiser,
                        logger: HostLogger.shared
                    )
                case .settings:
                    SettingsTabView(
                        controller: controller,
                        powerLogin: controller.powerLogin,
                        updater: controller.updater
                    )
                    .padding(16)
                    .background(PokeTheme.cardSurface)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(PokeTheme.cardBorder, lineWidth: 1))
                    .cornerRadius(12)
                case .launcher:
                    LauncherTabView(launcher: controller.emulatorLauncher)
                        .padding(16)
                        .background(PokeTheme.cardSurface)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(PokeTheme.cardBorder, lineWidth: 1))
                        .cornerRadius(12)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(PokeTheme.bgDeep)
    }
}

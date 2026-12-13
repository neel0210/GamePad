import AppKit
import SwiftUI

@main
struct GamePadHostApp: App {
    @StateObject private var controller = HostController()

    var body: some Scene {
        Window("GamePad Host", id: "main") {
            OnePageHostView(
                controller: controller,
                advertiser: controller.advertiser,
                permissions: controller.permissions,
                launcher: controller.emulatorLauncher
            )
            .frame(minWidth: 720, minHeight: 560)
        }
        .defaultSize(width: 900, height: 680)

        MenuBarExtra(
            "GamePad Host",
            systemImage: controller.isRemoteControlActive
                ? "dot.radiowaves.left.and.right"
                : (controller.isRunning ? "gamecontroller.fill" : "gamecontroller")
        ) {
            MenuBarQuickView(controller: controller)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsSheetView(
                controller: controller,
                powerLogin: controller.powerLogin,
                updater: controller.updater,
                permissions: controller.permissions,
                logger: HostLogger.shared,
                showDoneButton: false
            )
        }
    }
}

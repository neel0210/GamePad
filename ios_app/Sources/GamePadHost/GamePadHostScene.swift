#if os(macOS)
import AppKit
import SwiftUI

public struct GamePadHostMainScene: Scene {
    @StateObject private var controller = HostController()

    public init() {}

    public var body: some Scene {
        Window("GamePad Host", id: "main") {
            OnePageHostView(
                controller: controller,
                advertiser: controller.advertiser,
                permissions: controller.permissions
            )
            .frame(minWidth: 720, minHeight: 560)
            .onOpenURL { url in
                guard url.scheme?.lowercased() == "gpp" else { return }
                Task { @MainActor in
                    _ = await controller.activateLicense(url.absoluteString)
                }
            }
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
#endif

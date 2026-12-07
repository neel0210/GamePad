import Foundation
import IOKit.pwr_mgt
import ServiceManagement

public final class PowerAndLoginManager: ObservableObject {
    @Published public var launchAtLogin: Bool = false {
        didSet { updateLaunchAtLogin(launchAtLogin) }
    }
    @Published public var keepAwakeWhileConnected: Bool = true

    private var sleepAssertionID: IOPMAssertionID = 0
    private var isAssertionActive = false

    public init() {
        if #available(macOS 13.0, *) {
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        guard #available(macOS 13.0, *) else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            HostLogger.shared.log("Launch-at-login update failed: \(error.localizedDescription)", level: .warn)
        }
    }

    public func setConnected(_ connected: Bool) {
        if connected && keepAwakeWhileConnected {
            enableKeepAwake()
        } else {
            disableKeepAwake()
        }
    }

    private func enableKeepAwake() {
        guard !isAssertionActive else { return }
        let reason = "PokePad Remote active streaming session" as CFString
        let res = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &sleepAssertionID
        )
        if res == kIOReturnSuccess {
            isAssertionActive = true
            HostLogger.shared.log("Keep-awake assertion active")
        }
    }

    private func disableKeepAwake() {
        guard isAssertionActive else { return }
        IOPMAssertionRelease(sleepAssertionID)
        isAssertionActive = false
        HostLogger.shared.log("Keep-awake assertion released")
    }

    deinit {
        disableKeepAwake()
    }
}

import Foundation
import IOKit.pwr_mgt
import ServiceManagement

public final class PowerAndLoginManager: ObservableObject {
    @Published public var launchAtLogin: Bool = false {
        didSet {
            if !isInitializing {
                updateLaunchAtLogin(launchAtLogin)
            }
        }
    }
    @Published public var keepAwakeWhileConnected: Bool = true {
        didSet {
            lock.withLock {
                if isConnected && keepAwakeWhileConnected {
                    enableKeepAwakeLocked()
                } else {
                    disableKeepAwakeLocked()
                }
            }
        }
    }

    private let lock = NSLock()
    private var isInitializing = true
    private var isConnected = false
    private var sleepAssertionID: IOPMAssertionID = 0
    private var isAssertionActive = false

    public init() {
        if #available(macOS 13.0, *) {
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
        isInitializing = false
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        guard #available(macOS 13.0, *) else { return }
        let current = SMAppService.mainApp.status
        if enabled && current == .enabled { return }
        if !enabled && current == .notRegistered { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            let status = SMAppService.mainApp.status
            if status == .requiresApproval {
                HostLogger.shared.log("Launch at login requires approval in System Settings -> Login Items", level: .warn)
            } else {
                HostLogger.shared.log("Launch-at-login update failed: \(error.localizedDescription)", level: .warn)
            }
            isInitializing = true
            launchAtLogin = (status == .enabled)
            isInitializing = false
        }
    }

    public func setConnected(_ connected: Bool) {
        lock.withLock {
            isConnected = connected
            if connected && keepAwakeWhileConnected {
                enableKeepAwakeLocked()
            } else {
                disableKeepAwakeLocked()
            }
        }
    }

    private func enableKeepAwakeLocked() {
        guard !isAssertionActive else { return }
        let reason = "GamePad Remote active streaming session" as CFString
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

    private func disableKeepAwakeLocked() {
        guard isAssertionActive else { return }
        IOPMAssertionRelease(sleepAssertionID)
        isAssertionActive = false
        HostLogger.shared.log("Keep-awake assertion released")
    }

    deinit {
        lock.withLock {
            disableKeepAwakeLocked()
        }
    }
}

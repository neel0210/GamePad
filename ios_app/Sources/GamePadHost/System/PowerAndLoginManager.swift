#if os(macOS)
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
    private static let muteKeySoundKey = "gamepad.muteKeyPressSound"
    @Published public var muteKeyPressSound: Bool = UserDefaults.standard.bool(forKey: muteKeySoundKey) {
        didSet {
            UserDefaults.standard.set(muteKeyPressSound, forKey: Self.muteKeySoundKey)
            let shouldMute = lock.withLock { isConnected && muteKeyPressSound }
            applyAlertMute(shouldMute)
        }
    }

    private let lock = NSLock()
    private var isInitializing = true
    private var isConnected = false
    private var sleepAssertionID: IOPMAssertionID = 0
    private var isAssertionActive = false
    private var savedAlertVolume: Int?
    private let soundQueue = DispatchQueue(label: "com.gamepad.host.sound")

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
        let transition: Bool? = lock.withLock {
            let changed = (isConnected != connected)
            isConnected = connected
            if connected && keepAwakeWhileConnected {
                enableKeepAwakeLocked()
            } else {
                disableKeepAwakeLocked()
            }
            return changed ? (connected && muteKeyPressSound) : nil
        }
        if let shouldMute = transition {
            applyAlertMute(shouldMute)
        }
    }

    private func applyAlertMute(_ mute: Bool) {
        soundQueue.async { [weak self] in
            guard let self else { return }
            if mute {
                if self.savedAlertVolume == nil {
                    self.savedAlertVolume = Self.readAlertVolume() ?? 100
                }
                Self.writeAlertVolume(0)
            } else if let prev = self.savedAlertVolume {
                Self.writeAlertVolume(prev)
                self.savedAlertVolume = nil
            }
        }
    }

    private static func readAlertVolume() -> Int? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", "alert volume of (get volume settings)"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return nil }
        proc.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return out.flatMap(Int.init)
    }

    private static func writeAlertVolume(_ level: Int) {
        let clamped = max(0, min(100, level))
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", "set volume alert volume \(clamped)"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
        proc.waitUntilExit()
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
        if let prev = savedAlertVolume {
            Self.writeAlertVolume(prev)
        }
    }
}
#endif

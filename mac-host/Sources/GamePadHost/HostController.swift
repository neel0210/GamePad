import AppKit
import Carbon.HIToolbox
import Foundation
import UniformTypeIdentifiers

public enum ConnectionHealth: String {
    case standby = "Standby"
    case connected = "Connected"
    case stale = "Idle"
    case disconnected = "Lost"
}

public struct PeerVersionNotice: Equatable, Sendable {
    public let hostVersion: String
    public let remoteVersion: String
    public let hostIsOlder: Bool
}

@available(macOS 13.0, *)
public final class HostController: ObservableObject {
    @Published public private(set) var isRunning = false
    @Published public private(set) var isRemoteControlActive = false
    @Published public private(set) var connectedDeviceId: String?
    @Published public private(set) var connectedDeviceName: String?
    @Published public private(set) var connectedPeerEndpoint: String?
    @Published public private(set) var connectionHealth: ConnectionHealth = .standby
    @Published public private(set) var decryptErrors: UInt64 = 0
    @Published public private(set) var sessionStartedAt: Date?
    @Published public private(set) var lastPacketAt: Date?
    @Published public private(set) var packetsPerSecond: Double = 0
    @Published public private(set) var uptimeSeconds: Int = 0
    @Published public private(set) var lastGamepad = GamepadState()
    @Published public private(set) var mouseEventCount: UInt64 = 0
    @Published public private(set) var lastMouseDx: Int16 = 0
    @Published public private(set) var lastMouseDy: Int16 = 0
    @Published public private(set) var lastMouseAt: Date?
    @Published public private(set) var pairedDevices: [TrustedDevice] = []
    @Published public var lastError: String?
    @Published public var peerVersionNotice: PeerVersionNotice?
    @Published public var clipboardSyncEnabled: Bool = UserDefaults.standard.bool(forKey: "gamepad.clipboard.optin") {
        didSet {
            UserDefaults.standard.set(clipboardSyncEnabled, forKey: "gamepad.clipboard.optin")
        }
    }
    @Published public var forcePairMode = false {
        didSet {
            if forcePairMode {
                advertiser.regeneratePairingCode(openPairing: true)
            } else {
                advertiser.setPairingOpen(false)
            }
        }
    }
    @Published public private(set) var lastButtons: UInt32 = 0
    @Published public private(set) var packetCount: UInt64 = 0
    @Published public var injectionEnabled: Bool = true {
        didSet {
            inputInjector.isInjectionEnabled = injectionEnabled
            if !injectionEnabled {
                inputInjector.releaseAllKeys()
            }
        }
    }
    private static let selectedEmulatorKey = "gamepad.selectedEmulator"
    @Published public var selectedEmulator: EmulatorId = {
        if let raw = UserDefaults.standard.string(forKey: selectedEmulatorKey),
           let saved = EmulatorId.fromSaved(raw) {
            return saved
        }
        return .ryujinx
    }() {
        didSet {
            UserDefaults.standard.set(selectedEmulator.rawValue, forKey: Self.selectedEmulatorKey)
            let loaded = KeyMapProfile.loadSaved(for: selectedEmulator)
            activeKeyMap = loaded
            inputInjector.activeProfile = loaded
            HostLogger.shared.log("Keymap switched to \(selectedEmulator.rawValue)")
        }
    }
    private static let autoSwitchKey = "gamepad.autoSwitchKeymap"
    @Published public var autoSwitchKeymap: Bool = {
        UserDefaults.standard.object(forKey: autoSwitchKey) as? Bool ?? true
    }() {
        didSet {
            UserDefaults.standard.set(autoSwitchKeymap, forKey: Self.autoSwitchKey)
        }
    }
    @Published public var activeKeyMap: KeyMapProfile = {
        let initial: EmulatorId = UserDefaults.standard.string(forKey: selectedEmulatorKey)
            .flatMap(EmulatorId.fromSaved) ?? .ryujinx
        return .loadSaved(for: initial)
    }()

    public let advertiser = HostDiscoveryAdvertiser()
    public let inputInjector = InputInjector()
    public let permissions = PermissionsManager()
    public let powerLogin = PowerAndLoginManager()
    public let emulatorLauncher = EmulatorLauncher()
    public let trustedStore = TrustedDeviceStore()
    public let updater = AppUpdater()

    private let lifecycleQueue = DispatchQueue(label: "com.gamepad.host.lifecycle")
    private var globalHotkeyMonitor: Any?
    private var localHotkeyMonitor: Any?
    private var termObserver: NSObjectProtocol?
    private var appSwitchObserver: NSObjectProtocol?
    private var healthTimer: Timer?
    private var prevPacketCount: UInt64 = 0
    private var lastUiGamepadPush: CFAbsoluteTime = 0
    private var lastInputAt: Date?
    private var timedOutLogged: Bool = false
    private var lastVersionInfoUpdateCheck: Date?
    private var unpairedWarned: Bool = false

    public init() {
        inputInjector.activeProfile = activeKeyMap
        inputInjector.isAuthenticatedSessionActive = false
        advertiser.localAppVersion = updater.currentVersion
        refreshPairedDevices()
        installEmergencyHotkey()
        installAppSwitchObserver()
        startHealthTimer()
        wireNetworkCallbacks()
        permissions.onAccessibilityGranted = { [weak self] in
            guard let self else { return }
            self.inputInjector.resetEventSource()
            self.inputInjector.isAuthenticatedSessionActive = (self.connectedDeviceId != nil)
        }
        permissions.onAllPermissionsReady = { [weak self] in
            guard let self else { return }
            self.inputInjector.resetEventSource()
            DispatchQueue.main.async {
                if let err = self.lastError,
                   err.contains("Accessibility") || err.contains("Post Event") || err.contains("Secure Keyboard") {
                    self.lastError = nil
                }
            }
        }
        inputInjector.onInjectionBlocked = { [weak self] reason in
            guard let self else { return }
            DispatchQueue.main.async {
                self.lastError = reason
            }
            self.permissions.refresh(logResult: false, runHardProbe: true)
        }
        termObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.advertiser.sendDisconnectNotice()
            self?.advertiser.stop()
        }
        startHost()
        Task { @MainActor [weak self] in
            self?.updater.checkForUpdates()
        }
    }

    private func wireNetworkCallbacks() {
        advertiser.trustedDeviceLookup = { [weak self] deviceId in
            self?.trustedStore.device(for: deviceId)
        }
        advertiser.onPaired = { [weak self] devId, resolvedName, peerIp, rootPskData in
            guard let self else { return }
            if let rootPskData {
                let pskB64 = rootPskData.base64EncodedString()
                do {
                    try self.trustedStore.saveDevice(
                        TrustedDevice(
                            id: devId,
                            name: resolvedName,
                            publicKeyBase64: devId,
                            pairedAt: Date(),
                            sessionKeyBase64: pskB64,
                            lastIp: peerIp
                        )
                    )
                } catch {
                    DispatchQueue.main.async { self.lastError = error.localizedDescription }
                    HostLogger.shared.log(error.localizedDescription, level: .error)
                }
            }
            self.refreshPairedDevices()
            self.inputInjector.isAuthenticatedSessionActive = true
            self.powerLogin.setConnected(true)
            self.permissions.refresh(logResult: true, runHardProbe: true)
            DispatchQueue.main.async {
                let now = Date()
                let defPort = self.advertiser.listeningPort == 0 ? 47890 : self.advertiser.listeningPort
                self.connectedDeviceId = devId
                self.connectedDeviceName = resolvedName
                self.connectedPeerEndpoint = "\(peerIp):\(defPort)"
                self.forcePairMode = false
                self.isRemoteControlActive = true
                self.connectionHealth = .connected
                self.sessionStartedAt = now
                self.lastPacketAt = now
                self.lastInputAt = nil
                self.lastButtons = 0
                self.lastGamepad = GamepadState()
                self.decryptErrors = 0
                self.timedOutLogged = false
                self.unpairedWarned = false
                HostLogger.shared.log("Authenticated session with \(resolvedName) (\(peerIp))")
            }
        }
        advertiser.onGamepadInput = { [weak self] state, _, peerIp, peerPort in
            guard let self else { return }
            self.inputInjector.applyGamepadState(state)
            self.powerLogin.setConnected(true)
            DispatchQueue.main.async {
                let now = Date()
                let mono = CFAbsoluteTimeGetCurrent()
                let pt = peerPort > 0 ? peerPort : (self.advertiser.listeningPort == 0 ? 47890 : self.advertiser.listeningPort)
                let ep = "\(peerIp):\(pt)"
                if self.connectedPeerEndpoint != ep {
                    self.connectedPeerEndpoint = ep
                }
                let buttonsChanged = self.lastButtons != state.buttons
                if buttonsChanged || mono - self.lastUiGamepadPush >= 0.033 {
                    self.lastUiGamepadPush = mono
                    self.lastButtons = state.buttons
                    self.lastGamepad = state
                }
                self.packetCount &+= 1
                self.lastPacketAt = now
                self.lastInputAt = now
                if self.sessionStartedAt == nil { self.sessionStartedAt = now }
                if self.timedOutLogged {
                    self.timedOutLogged = false
                    HostLogger.shared.log("Connection resumed from \(self.connectedDeviceName ?? peerIp)")
                }
                if self.connectionHealth != .connected {
                    self.connectionHealth = .connected
                }
            }
        }
        advertiser.onMouseInput = { [weak self] action, button, dx, dy, sx, sy, peerIp, peerPort in
            guard let self else { return }
            self.inputInjector.postMouseEvent(action: action, button: button, dx: dx, dy: dy, scrollX: sx, scrollY: sy)
            self.powerLogin.setConnected(true)
            DispatchQueue.main.async {
                let now = Date()
                let pt = peerPort > 0 ? peerPort : (self.advertiser.listeningPort == 0 ? 47890 : self.advertiser.listeningPort)
                let ep = "\(peerIp):\(pt)"
                if self.connectedPeerEndpoint != ep {
                    self.connectedPeerEndpoint = ep
                }
                self.mouseEventCount &+= 1
                self.packetCount &+= 1
                self.lastMouseDx = dx
                self.lastMouseDy = dy
                self.lastMouseAt = now
                self.lastPacketAt = now
                self.connectionHealth = .connected
            }
        }
        advertiser.onClockPing = { [weak self] peerIp, peerPort in
            guard let self else { return }
            self.powerLogin.setConnected(true)
            DispatchQueue.main.async {
                let now = Date()
                self.lastPacketAt = now
                self.packetCount &+= 1
                let pt = peerPort > 0 ? peerPort : (self.advertiser.listeningPort == 0 ? 47890 : self.advertiser.listeningPort)
                let ep = "\(peerIp):\(pt)"
                if self.connectedPeerEndpoint != ep {
                    self.connectedPeerEndpoint = ep
                }
                if self.timedOutLogged {
                    self.timedOutLogged = false
                    HostLogger.shared.log("Connection resumed from \(self.connectedDeviceName ?? peerIp)")
                }
                if self.connectionHealth != .connected {
                    self.connectionHealth = .connected
                }
            }
        }
        advertiser.onClipboardSync = { [weak self] text in
            DispatchQueue.main.async {
                guard let self, self.clipboardSyncEnabled else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                HostLogger.shared.log("Synced \(text.count) chars to Mac clipboard")
            }
        }
        advertiser.onPeerDisconnected = { [weak self] in
            self?.disconnectSession(sendNotice: false, reason: "Remote device disconnected")
        }
        advertiser.onDecryptError = { [weak self] peerIp in
            guard let self else { return }
            DispatchQueue.main.async {
                self.decryptErrors &+= 1
                if !self.unpairedWarned {
                    self.unpairedWarned = true
                    HostLogger.shared.log("Rejected packet from \(peerIp) — pair or reconnect", level: .warn)
                }
            }
        }
        advertiser.onNetworkHealthChanged = { [weak self] bonjourReady, udpBound, issue in
            self?.permissions.updateNetworkHealth(bonjourReady: bonjourReady, udpBound: udpBound, issue: issue)
        }
        advertiser.onPeerVersion = { [weak self] remoteVer in
            guard let self else { return }
            let hostVer = self.updater.currentVersion
            guard let cmp = AppUpdater.compareVersions(hostVer, remoteVer) else { return }
            DispatchQueue.main.async {
                if cmp < 0 {
                    self.peerVersionNotice = PeerVersionNotice(hostVersion: hostVer, remoteVersion: remoteVer, hostIsOlder: true)
                    HostLogger.shared.log("Host v\(hostVer) is older than Remote v\(remoteVer) — checking for update", level: .warn)
                    // VERSION_INFO arrives per session; a peer must not be
                    // able to drive update checks more than once an hour.
                    let now = Date()
                    if self.lastVersionInfoUpdateCheck.map({ now.timeIntervalSince($0) >= 3600 }) ?? true {
                        self.lastVersionInfoUpdateCheck = now
                        self.updater.checkForUpdates()
                    }
                } else if cmp > 0 {
                    self.peerVersionNotice = PeerVersionNotice(hostVersion: hostVer, remoteVersion: remoteVer, hostIsOlder: false)
                    HostLogger.shared.log("Remote v\(remoteVer) is older than Host v\(hostVer) — update Android Remote", level: .warn)
                } else {
                    self.peerVersionNotice = nil
                }
            }
        }
    }

    public func resetDecryptErrors() {
        decryptErrors = 0
        unpairedWarned = false
    }

    public func testInjectKey() {
        HostLogger.shared.log("Test Key armed — focus your game window within 2s!")
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self else { return }
            let ok = self.inputInjector.tapTestKey()
            if ok {
                HostLogger.shared.log("Sent test key for \(self.selectedEmulator.rawValue)")
            }
        }
    }

    public func refreshPairedDevices() {
        do {
            let list = try trustedStore.loadDevicesChecked()
            DispatchQueue.main.async { self.pairedDevices = list }
        } catch {
            DispatchQueue.main.async { self.lastError = error.localizedDescription }
            HostLogger.shared.log(error.localizedDescription, level: .error)
        }
    }

    public func updateKeyBinding(button: GamepadButton, keyCode: UInt16) {
        updateKeyBinding(rawBit: button.rawValue, keyCode: keyCode)
    }

    public func updateKeyBinding(rawBit: Int, keyCode: UInt16) {
        var next = activeKeyMap
        next.bindings[rawBit] = keyCode
        activeKeyMap = next
        inputInjector.activeProfile = next
        KeyMapProfile.save(next)
    }

    public func resetKeyMap() {
        let reset = KeyMapProfile.reset(for: selectedEmulator)
        activeKeyMap = reset
        inputInjector.activeProfile = reset
        HostLogger.shared.log("Reset keymap for \(selectedEmulator.rawValue)")
    }

    public func exportKeyMapJSON() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "gamepad-keymap-\(selectedEmulator.shortLabel.lowercased()).json"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url,
           let data = try? JSONEncoder().encode(activeKeyMap) {
            try? data.write(to: url, options: .atomic)
            HostLogger.shared.log("Exported keymap to \(url.lastPathComponent)")
        }
    }

    public func importKeyMapJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url,
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(KeyMapProfile.self, from: data) {
            KeyMapProfile.save(decoded)
            selectedEmulator = decoded.emulator
            activeKeyMap = decoded
            inputInjector.activeProfile = decoded
            HostLogger.shared.log("Imported keymap for \(decoded.emulator.rawValue)")
        }
    }

    private func installAppSwitchObserver() {
        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, self.autoSwitchKeymap,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let name = app.localizedName,
                  let detected = EmulatorId.fromAppName(name),
                  self.selectedEmulator != detected else { return }
            self.selectedEmulator = detected
            HostLogger.shared.log("Auto-switched keymap → \(detected.rawValue) (\(name))")
        }
    }

    public func revokeDevice(id: String) {
        do {
            try trustedStore.revokeDevice(id: id)
        } catch {
            DispatchQueue.main.async { self.lastError = error.localizedDescription }
            HostLogger.shared.log(error.localizedDescription, level: .error)
        }
        refreshPairedDevices()
        if connectedDeviceId == id || advertiser.activeSessionMatches(deviceId: id) {
            disconnectSession(sendNotice: true, reason: "Revoked paired device \(id)")
        } else {
            HostLogger.shared.log("Revoked paired device \(id)")
        }
    }

    public func disconnectSession(sendNotice: Bool = true, reason: String = "Session disconnected") {
        if sendNotice {
            advertiser.sendDisconnectNotice()
        }
        advertiser.clearSessionKey()
        // Rotate PIN/QR and stay closed; pairing reopens only from the UI.
        advertiser.regeneratePairingCode(openPairing: false)
        forcePairMode = false
        inputInjector.isAuthenticatedSessionActive = false
        inputInjector.releaseAllKeys()
        powerLogin.setConnected(false)
        DispatchQueue.main.async {
            self.isRemoteControlActive = false
            self.connectedDeviceId = nil
            self.connectedDeviceName = nil
            self.connectedPeerEndpoint = nil
            self.connectionHealth = .standby
            self.sessionStartedAt = nil
            self.lastPacketAt = nil
            self.lastInputAt = nil
            self.packetsPerSecond = 0
            self.uptimeSeconds = 0
            self.lastButtons = 0
            self.lastGamepad = GamepadState()
            self.lastMouseDx = 0
            self.lastMouseDy = 0
            self.lastMouseAt = nil
            self.peerVersionNotice = nil
            self.timedOutLogged = false
            self.unpairedWarned = false
        }
        HostLogger.shared.log(reason)
    }

    public func emergencyDisconnect() {
        advertiser.sendDisconnectNotice()
        advertiser.clearSessionKey()
        advertiser.regeneratePairingCode(openPairing: false)
        forcePairMode = false
        inputInjector.isAuthenticatedSessionActive = false
        inputInjector.releaseAllKeys()
        powerLogin.setConnected(false)
        DispatchQueue.main.async {
            self.isRemoteControlActive = false
            self.connectedDeviceId = nil
            self.connectedDeviceName = nil
            self.connectedPeerEndpoint = nil
            self.connectionHealth = .standby
            self.sessionStartedAt = nil
            self.lastPacketAt = nil
            self.packetsPerSecond = 0
            self.uptimeSeconds = 0
            self.lastButtons = 0
            self.lastGamepad = GamepadState()
            self.peerVersionNotice = nil
            self.timedOutLogged = false
            self.unpairedWarned = false
        }
        stopHost()
        HostLogger.shared.log("EMERGENCY DISCONNECT triggered", level: .warn)
    }

    private func startHealthTimer() {
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let delta = Double(self.packetCount &- self.prevPacketCount)
            self.prevPacketCount = self.packetCount
            if self.packetsPerSecond != delta {
                self.packetsPerSecond = delta
            }
            guard self.connectedDeviceId != nil else {
                if self.uptimeSeconds != 0 { self.uptimeSeconds = 0 }
                if self.connectionHealth != .standby { self.connectionHealth = .standby }
                return
            }
            let newUptime = self.sessionStartedAt.map { max(0, Int(Date().timeIntervalSince($0))) } ?? 0
            if self.uptimeSeconds != newUptime {
                self.uptimeSeconds = newUptime
            }
            let age = self.lastPacketAt.map { Date().timeIntervalSince($0) } ?? 999
            if age <= 5.0 {
                if self.connectionHealth != .connected { self.connectionHealth = .connected }
            } else if age < 20.0 {
                if self.connectionHealth != .stale { self.connectionHealth = .stale }
            } else {
                if self.connectionHealth != .disconnected { self.connectionHealth = .disconnected }
                if !self.timedOutLogged {
                    self.timedOutLogged = true
                    self.lastButtons = 0
                    self.lastGamepad = GamepadState()
                    self.inputInjector.releaseAllKeys()
                    self.powerLogin.setConnected(false)
                    HostLogger.shared.log("Connection timed out (\(self.connectedDeviceName ?? "device") silent >20s)", level: .warn)
                }
            }
            if self.lastButtons != 0, let li = self.lastInputAt, Date().timeIntervalSince(li) > 2.0 {
                self.lastButtons = 0
                self.lastGamepad = GamepadState()
                self.inputInjector.releaseAllKeys()
            }
        }
        timer.tolerance = 0.25
        healthTimer = timer
    }

    private func installEmergencyHotkey() {
        globalHotkeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == UInt16(kVK_Escape) && flags.contains([.command, .option]) {
                self?.emergencyDisconnect()
            }
        }
        localHotkeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == UInt16(kVK_Escape) && flags.contains([.command, .option]) {
                self?.emergencyDisconnect()
                return nil
            }
            return event
        }
    }

    deinit {
        healthTimer?.invalidate()
        if let globalHotkeyMonitor {
            NSEvent.removeMonitor(globalHotkeyMonitor)
        }
        if let localHotkeyMonitor {
            NSEvent.removeMonitor(localHotkeyMonitor)
        }
        if let termObserver {
            NotificationCenter.default.removeObserver(termObserver)
        }
    }

    public func startHost() {
        lifecycleQueue.async { [weak self] in
            guard let self else { return }
            self.advertiser.start()
            self.inputInjector.isAuthenticatedSessionActive = false
            DispatchQueue.main.async {
                self.isRunning = true
            }
            HostLogger.shared.log("GamePad Host started (Protocol v2, awaiting fresh handshake)")
        }
    }

    public func stopHost() {
        lifecycleQueue.async { [weak self] in
            guard let self else { return }
            self.advertiser.sendDisconnectNotice()
            self.advertiser.stop()
            self.inputInjector.isAuthenticatedSessionActive = false
            self.inputInjector.releaseAllKeys()
            self.powerLogin.setConnected(false)
            DispatchQueue.main.async {
                self.isRunning = false
                self.connectedDeviceId = nil
                self.connectedDeviceName = nil
                self.connectedPeerEndpoint = nil
                self.connectionHealth = .standby
                self.sessionStartedAt = nil
                self.lastPacketAt = nil
                self.packetsPerSecond = 0
                self.uptimeSeconds = 0
                self.peerVersionNotice = nil
            }
            HostLogger.shared.log("GamePad Host stopped")
        }
    }
}

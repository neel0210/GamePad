import AppKit
import Carbon.HIToolbox
import CoreMedia
import Foundation

public enum ConnectionHealth: String {
    case standby = "Standby"
    case connected = "Connected"
    case stale = "Idle"
    case disconnected = "Lost"
}

@available(macOS 13.0, *)
public final class HostController: ObservableObject, ScreenCaptureDelegate {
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
    @Published public private(set) var videoFramesEncoded: UInt64 = 0
    @Published public private(set) var audioSamplesEncoded: UInt64 = 0
    @Published public private(set) var lastGamepad = GamepadState()
    @Published public private(set) var mouseEventCount: UInt64 = 0
    @Published public private(set) var lastMouseDx: Int16 = 0
    @Published public private(set) var lastMouseDy: Int16 = 0
    @Published public private(set) var lastMouseAt: Date?
    @Published public private(set) var pairedDevices: [TrustedDevice] = []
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
    @Published public var bitrateMbps: Double = 6.0 {
        didSet {
            videoEncoder.updateBitrate(Int(bitrateMbps * 1_000_000))
        }
    }
    @Published public var resolution720p: Bool = true
    @Published public var audioEnabled: Bool = true
    @Published public var inputOnlyMode: Bool = true {
        didSet {
            if inputOnlyMode {
                Task { await captureService.stopCapture() }
            }
        }
    }
    @Published public var selectedEmulator: EmulatorId = .nxplay {
        didSet {
            let loaded = KeyMapProfile.loadSaved(for: selectedEmulator)
            activeKeyMap = loaded
            inputInjector.activeProfile = loaded
            HostLogger.shared.log("Keymap switched to \(selectedEmulator.rawValue)")
        }
    }
    @Published public var activeKeyMap: KeyMapProfile = .loadSaved(for: .nxplay)

    public let advertiser = HostDiscoveryAdvertiser()
    public let captureService = ScreenCaptureService()
    public let videoEncoder = VideoToolboxEncoder()
    public let audioEncoder = OpusAudioEncoder()
    public let inputInjector = InputInjector()
    public let permissions = PermissionsManager()
    public let powerLogin = PowerAndLoginManager()
    public let emulatorLauncher = EmulatorLauncher()
    public let trustedStore = TrustedDeviceStore()
    public let updater = AppUpdater()

    private var hotkeyMonitor: Any?
    private var termObserver: NSObjectProtocol?
    private var healthTimer: Timer?
    private var prevPacketCount: UInt64 = 0
    private var lastInputSeq: UInt64 = 0
    private var lastInputAt: Date?
    private var timedOutLogged: Bool = false
    private var unpairedWarned: Bool = false
    private var peerDeviceNames: [String: String] = [:]

    public init() {
        captureService.delegate = self
        inputInjector.activeProfile = activeKeyMap
        refreshPairedDevices()
        installEmergencyHotkey()
        startHealthTimer()
        wireNetworkCallbacks()
        permissions.onAccessibilityGranted = { [weak self] in
            guard let self else { return }
            self.inputInjector.isAuthenticatedSessionActive = (self.connectedDeviceId != nil)
        }
        termObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.advertiser.sendDisconnectNotice()
        }
        startHost()
        Task { @MainActor [weak self] in
            self?.updater.checkForUpdates()
        }
    }

    private func wireNetworkCallbacks() {
        advertiser.onPaired = { [weak self] _, peerIp, rawDeviceName in
            guard let self else { return }
            self.inputInjector.isAuthenticatedSessionActive = true
            let resolvedName = rawDeviceName ?? "Android (\(peerIp))"
            self.powerLogin.setConnected(true)
            DispatchQueue.main.async {
                let now = Date()
                let defPort = self.advertiser.listeningPort == 0 ? 47890 : self.advertiser.listeningPort
                self.peerDeviceNames[peerIp] = resolvedName
                self.connectedDeviceId = peerIp
                self.connectedDeviceName = resolvedName
                self.connectedPeerEndpoint = "\(peerIp):\(defPort)"
                self.isRemoteControlActive = true
                self.connectionHealth = .connected
                self.sessionStartedAt = now
                self.lastPacketAt = now
                self.lastInputAt = nil
                self.lastInputSeq = 0
                self.lastButtons = 0
                self.lastGamepad = GamepadState()
                self.decryptErrors = 0
                self.timedOutLogged = false
                self.unpairedWarned = false
                HostLogger.shared.log("Paired with \(resolvedName) (\(peerIp))")
            }
        }
        advertiser.onGamepadInput = { [weak self] state, seq, peerIp, peerPort in
            guard let self else { return }
            self.inputInjector.isAuthenticatedSessionActive = true
            self.powerLogin.setConnected(true)
            DispatchQueue.main.async {
                if self.connectedDeviceId == nil {
                    self.connectedDeviceId = peerIp
                    self.connectedDeviceName = self.peerDeviceNames[peerIp] ?? peerIp
                    self.isRemoteControlActive = true
                }
                let pt = peerPort > 0 ? peerPort : (self.advertiser.listeningPort == 0 ? 47890 : self.advertiser.listeningPort)
                let ep = "\(peerIp):\(pt)"
                if self.connectedPeerEndpoint != ep {
                    self.connectedPeerEndpoint = ep
                }
            }
            self.recordGamepadInput(state, sequence: seq)
        }
        advertiser.onMouseInput = { [weak self] action, button, dx, dy, sx, sy, peerIp, peerPort in
            guard let self else { return }
            self.inputInjector.isAuthenticatedSessionActive = true
            self.powerLogin.setConnected(true)
            self.inputInjector.postMouseEvent(action: action, button: button, dx: dx, dy: dy, scrollX: sx, scrollY: sy)
            self.recordMouseInput(dx: dx, dy: dy)
            DispatchQueue.main.async {
                if self.connectedDeviceId == nil {
                    self.connectedDeviceId = peerIp
                    self.connectedDeviceName = self.peerDeviceNames[peerIp] ?? peerIp
                    self.isRemoteControlActive = true
                }
                let pt = peerPort > 0 ? peerPort : (self.advertiser.listeningPort == 0 ? 47890 : self.advertiser.listeningPort)
                let ep = "\(peerIp):\(pt)"
                if self.connectedPeerEndpoint != ep {
                    self.connectedPeerEndpoint = ep
                }
            }
        }
        advertiser.onClockPing = { [weak self] peerIp, peerPort in
            guard let self else { return }
            self.powerLogin.setConnected(true)
            DispatchQueue.main.async {
                let now = Date()
                self.lastPacketAt = now
                self.packetCount &+= 1
                if self.connectedDeviceId == nil {
                    self.connectedDeviceId = peerIp
                    self.connectedDeviceName = self.peerDeviceNames[peerIp] ?? peerIp
                    self.isRemoteControlActive = true
                }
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
        advertiser.onClipboardSync = { text in
            DispatchQueue.main.async {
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
                    HostLogger.shared.log("Rejected encrypted packet from \(peerIp) — scan QR again", level: .warn)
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
        let list = trustedStore.loadDevices()
        DispatchQueue.main.async { self.pairedDevices = list }
    }

    public func authenticateSession(deviceId: String, deviceName: String) -> Bool {
        guard trustedStore.isTrusted(deviceId: deviceId) else {
            HostLogger.shared.log("Rejected unpaired device: \(deviceName) (\(deviceId))", level: .warn)
            return false
        }
        inputInjector.isAuthenticatedSessionActive = true
        DispatchQueue.main.async {
            let now = Date()
            self.connectedDeviceId = deviceId
            self.connectedDeviceName = deviceName
            self.isRemoteControlActive = true
            self.connectionHealth = .connected
            self.sessionStartedAt = now
            self.lastPacketAt = now
            self.lastInputAt = nil
            self.lastInputSeq = 0
            self.lastButtons = 0
            self.lastGamepad = GamepadState()
            self.lastMouseDx = 0
            self.lastMouseDy = 0
            self.lastMouseAt = nil
            self.timedOutLogged = false
        }
        HostLogger.shared.log("Authenticated session started for \(deviceName)")
        return true
    }

    public func updateKeyBinding(button: GamepadButton, keyCode: UInt16) {
        var next = activeKeyMap
        next.bindings[button.rawValue] = keyCode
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

    public func revokeDevice(id: String) {
        trustedStore.revokeDevice(id: id)
        refreshPairedDevices()
        if connectedDeviceId == id {
            emergencyDisconnect()
        }
        HostLogger.shared.log("Revoked paired device \(id)")
    }

    public func disconnectSession(sendNotice: Bool = true, reason: String = "Session disconnected") {
        if sendNotice {
            advertiser.sendDisconnectNotice()
        }
        advertiser.clearSessionKey()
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
            self.lastInputSeq = 0
            self.packetsPerSecond = 0
            self.uptimeSeconds = 0
            self.lastButtons = 0
            self.lastGamepad = GamepadState()
            self.lastMouseDx = 0
            self.lastMouseDy = 0
            self.lastMouseAt = nil
            self.timedOutLogged = false
            self.unpairedWarned = false
        }
        HostLogger.shared.log(reason)
    }

    public func recordGamepadInput(_ state: GamepadState, sequence: UInt64 = 0) {
        DispatchQueue.main.async {
            if sequence > 1 && sequence <= self.lastInputSeq {
                return
            }
            if sequence > 0 {
                self.lastInputSeq = sequence
            }
            self.inputInjector.applyGamepadState(state)
            let now = Date()
            self.lastButtons = state.buttons
            self.lastGamepad = state
            self.packetCount &+= 1
            self.lastPacketAt = now
            self.lastInputAt = now
            if self.sessionStartedAt == nil {
                self.sessionStartedAt = now
            }
            if self.timedOutLogged {
                self.timedOutLogged = false
                HostLogger.shared.log("Connection resumed from \(self.connectedDeviceName ?? "device")")
            }
            self.connectionHealth = .connected
        }
    }

    public func recordMouseInput(action: UInt8 = 0, button: UInt8 = 1, dx: Int16, dy: Int16, scrollX: Int16 = 0, scrollY: Int16 = 0) {
        inputInjector.postMouseEvent(action: action, button: button, dx: dx, dy: dy, scrollX: scrollX, scrollY: scrollY)
        DispatchQueue.main.async {
            let now = Date()
            self.mouseEventCount &+= 1
            self.packetCount &+= 1
            self.lastMouseDx = dx
            self.lastMouseDy = dy
            self.lastMouseAt = now
            self.lastPacketAt = now
            self.connectionHealth = .connected
        }
    }

    public func emergencyDisconnect() {
        advertiser.sendDisconnectNotice()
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
        hotkeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == UInt16(kVK_Escape) && flags.contains([.command, .option]) {
                self?.emergencyDisconnect()
            }
        }
    }

        deinit {
        healthTimer?.invalidate()
        if let hotkeyMonitor {
            NSEvent.removeMonitor(hotkeyMonitor)
        }
        if let termObserver {
            NotificationCenter.default.removeObserver(termObserver)
        }
    }

    public func startHost() {
        Task {
            advertiser.start()
            await MainActor.run {
                self.isRunning = true
            }
            HostLogger.shared.log("PokePad Host started (input-only, battery-optimized)")
        }
    }

    public func stopHost() {
        advertiser.sendDisconnectNotice()
        Task {
            await captureService.stopCapture()
            videoEncoder.teardown()
            advertiser.stop()
            inputInjector.isAuthenticatedSessionActive = false
            inputInjector.releaseAllKeys()
            powerLogin.setConnected(false)
            await MainActor.run {
                self.isRunning = false
                self.connectedDeviceId = nil
                self.connectedDeviceName = nil
                self.connectedPeerEndpoint = nil
                self.connectionHealth = .standby
                self.sessionStartedAt = nil
                self.lastPacketAt = nil
                self.packetsPerSecond = 0
                self.uptimeSeconds = 0
            }
            HostLogger.shared.log("PokePad Host stopped")
        }
    }

    public func didCaptureVideoFrame(_ sampleBuffer: CMSampleBuffer) {
        videoEncoder.encode(sampleBuffer: sampleBuffer)
        DispatchQueue.main.async { self.videoFramesEncoded &+= 1 }
    }

    public func didCaptureAudioSample(_ sampleBuffer: CMSampleBuffer) {
        audioEncoder.encode(sampleBuffer: sampleBuffer)
        DispatchQueue.main.async { self.audioSamplesEncoded &+= 1 }
    }
}

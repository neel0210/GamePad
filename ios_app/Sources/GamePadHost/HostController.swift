#if os(macOS)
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
    /// Phase 4 pairing screen model: every connected phone with its
    /// player slot, sorted by slot. connectedDevice* above mirror the
    /// lowest-slot (primary) device for the existing hero UI.
    @Published public private(set) var connectedDevices: [ConnectedDeviceInfo] = []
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
    @Published public private(set) var isLocalPro: Bool = false
    @Published public private(set) var isPeerPro: Bool = false
    /// Verified peer lease claims (expiry unix + accent flag) by pairing device id.
    private var peerProClaimsByDevice: [String: (expiry: Int64, accent: Bool)] = [:]

    /// Peer status counts only while a verified lease is unexpired under monotonic clock.
    private var peerProActiveNow: Bool {
        let now = LicenseVerifier.effectiveNowUnix()
        return peerProClaimsByDevice.values.contains { now < $0.expiry }
    }

    private var peerAccentActiveNow: Bool {
        let now = LicenseVerifier.effectiveNowUnix()
        return peerProClaimsByDevice.values.contains { now < $0.expiry && $0.accent }
    }

    public var isProUnlocked: Bool { isLocalPro || peerProActiveNow }

    public var hasAccentThemes: Bool {
        (isLocalPro && licenseStore.hasAccentThemes) || peerAccentActiveNow
    }

    /// Effective simultaneous player limit (Free: P1 only, Pro: P1–P4).
    public var maxAllowedPlayers: Int {
        PlayerSlots.maxPlayers(isPro: isProUnlocked)
    }
    @Published public var selectedTheme: HostThemeId = HostTheme.configured {
        didSet {
            HostTheme.configured = selectedTheme
        }
    }
    public var effectiveTheme: HostThemeId {
        if selectedTheme.isAccent && !hasAccentThemes { return .classic }
        return selectedTheme
    }
    @Published public var forcePairMode = false {
        didSet {
            if forcePairMode {
                advertiser.regeneratePairingCode(openPairing: true)
            } else {
                advertiser.setPairingOpen(connectedDeviceId == nil)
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
            playerProfileLock.lock()
            playerProfiles[1] = loaded
            playerProfileLock.unlock()
            activeKeyMap = loaded
            inputInjector.activeProfile = loaded
            if let idx = connectedDevices.firstIndex(where: { $0.slot == 1 }) {
                let d = connectedDevices[idx]
                connectedDevices[idx] = ConnectedDeviceInfo(
                    deviceId: d.deviceId,
                    name: d.name,
                    slot: d.slot,
                    peerIp: d.peerIp,
                    transport: d.transport,
                    emulator: selectedEmulator
                )
            }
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
    public let licenseStore = LicenseStore()
    public let updater = AppUpdater()

    private let lifecycleQueue = DispatchQueue(label: "com.gamepad.host.lifecycle")
    private var globalHotkeyMonitor: Any?
    private var localHotkeyMonitor: Any?
    private var termObserver: NSObjectProtocol?
    private var appSwitchObserver: NSObjectProtocol?
    private var healthTimer: Timer?
    private let statsLock = NSLock()
    private var livePacketCount: UInt64 = 0
    private var liveLastPacketAt: Date?
    private var liveLastInputAtBySlot: [Int: Date] = [:]
    private var liveLastButtonsBySlot: [Int: UInt32] = [:]
    private var liveEndpointByDevice: [String: (ip: String, transport: SessionTransport)] = [:]
    private var liveLastButtons: UInt32 = 0
    private var liveLastUiGamepadPush: CFAbsoluteTime = 0
    private var liveLastMouseUiPush: CFAbsoluteTime = 0
    private var liveMouseEventCount: UInt64 = 0
    private var prevPacketCount: UInt64 = 0
    private var timedOutLogged: Bool = false
    private var unpairedWarned: Bool = false
    /// Per-slot keymap profiles (keyboard path; macOS has no virtual
    /// gamepad). Slot 1 follows selectedEmulator/activeKeyMap.
    private let playerProfileLock = NSLock()
    private var playerProfiles: [Int: KeyMapProfile] = [:]

    private func profileForSlot(_ slot: Int) -> KeyMapProfile {
        playerProfileLock.lock()
        defer { playerProfileLock.unlock() }
        if let cached = playerProfiles[slot] { return cached }
        let profile = KeyMapProfile.loadSaved(for: selectedEmulator)
        playerProfiles[slot] = profile
        return profile
    }

    /// Change one player's keymap (pairing-screen picker).
    public func setPlayerEmulator(slot: Int, emulator: EmulatorId) {
        if slot == 1 {
            selectedEmulator = emulator
        } else {
            playerProfileLock.lock()
            playerProfiles[slot] = KeyMapProfile.loadSaved(for: emulator)
            playerProfileLock.unlock()
        }
        DispatchQueue.main.async {
            if let idx = self.connectedDevices.firstIndex(where: { $0.slot == slot }) {
                self.connectedDevices[idx].emulator = emulator
            }
        }
        HostLogger.shared.log("Player \(slot) keymap \u{2192} \(emulator.rawValue)")
    }

    private func upsertConnectedDevice(_ info: ConnectedDeviceInfo) {
        DispatchQueue.main.async {
            if let idx = self.connectedDevices.firstIndex(where: { $0.deviceId == info.deviceId }) {
                var next = info
                next.emulator = self.connectedDevices[idx].emulator
                self.connectedDevices[idx] = next
            } else {
                self.connectedDevices.append(info)
            }
            self.connectedDevices.sort { $0.slot < $1.slot }
            self.syncPrimaryMirror()
        }
    }

    private func touchConnectedDevice(deviceId: String, peerIp: String, transport: SessionTransport) {
        statsLock.lock()
        let prev = liveEndpointByDevice[deviceId]
        let changed = prev?.ip != peerIp || prev?.transport != transport
        if changed {
            liveEndpointByDevice[deviceId] = (peerIp, transport)
        }
        statsLock.unlock()
        guard changed else { return }
        DispatchQueue.main.async {
            guard let idx = self.connectedDevices.firstIndex(where: { $0.deviceId == deviceId }) else { return }
            if self.connectedDevices[idx].peerIp != peerIp {
                self.connectedDevices[idx].peerIp = peerIp
            }
            if self.connectedDevices[idx].transport != transport {
                self.connectedDevices[idx].transport = transport
            }
            if self.connectedDevices[idx].slot == self.connectedDevices.first?.slot {
                self.syncPrimaryMirror()
            }
        }
    }

    /// Mirror lowest-slot device into the legacy single-device fields.
    private func syncPrimaryMirror() {
        let primary = connectedDevices.first
        if connectedDeviceId != primary?.deviceId {
            connectedDeviceId = primary?.deviceId
        }
        if connectedDeviceName != primary?.name {
            connectedDeviceName = primary?.name
        }
        let nextEndpoint: String?
        if let primary {
            let defPort = advertiser.listeningPort == 0 ? 47890 : advertiser.listeningPort
            nextEndpoint = "\(primary.peerIp):\(defPort)"
        } else {
            nextEndpoint = nil
        }
        if connectedPeerEndpoint != nextEndpoint {
            connectedPeerEndpoint = nextEndpoint
        }
    }

    /// Prunes expired peer leases and republishes `isPeerPro`.
    /// Call on the main queue (it mutates published state).
    private func refreshPeerProState() {
        let now = LicenseVerifier.effectiveNowUnix()
        peerProClaimsByDevice = peerProClaimsByDevice.filter { now < $0.value.expiry }
        let anyPro = !peerProClaimsByDevice.isEmpty
        if isPeerPro != anyPro {
            isPeerPro = anyPro
        }
        syncProState()
    }

    private func syncProState() {
        let accentOk = hasAccentThemes
        HostTheme.peerProActive = accentOk
        advertiser.setLocalPro(isLocalPro)
        if !accentOk && selectedTheme.isAccent {
            selectedTheme = .classic
        }
    }

    @MainActor
    public func activateLicense(_ rawKey: String) async -> Bool {
        let ok = await licenseStore.activate(rawKey)
        isLocalPro = licenseStore.isActivated
        syncProState()
        return ok
    }

    @MainActor
    public func deactivateLicense() {
        licenseStore.deactivate()
        isLocalPro = false
        syncProState()
    }

    public init() {
        inputInjector.activeProfile = activeKeyMap
        inputInjector.isAuthenticatedSessionActive = false
        advertiser.localAppVersion = updater.currentVersion
        isLocalPro = licenseStore.isActivated
        syncProState()
        licenseStore.onActivationChanged = { [weak self] active in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLocalPro = active
                self.syncProState()
            }
        }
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
            guard let self else { return }
            self.updater.canAutoInstallProvider = { [weak self] in
                self?.connectedDevices.isEmpty ?? false
            }
            self.updater.startPeriodicChecks()
        }
    }

    private func wireNetworkCallbacks() {
        advertiser.trustedDeviceLookup = { [weak self] deviceId in
            self?.trustedStore.device(for: deviceId)
        }
        advertiser.onPaired = { [weak self] devId, resolvedName, peerIp, rootPskData, slot in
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
            self.statsLock.lock()
            self.liveLastPacketAt = Date()
            self.liveEndpointByDevice.removeValue(forKey: devId)
            self.statsLock.unlock()
            self.upsertConnectedDevice(ConnectedDeviceInfo(
                deviceId: devId,
                name: resolvedName,
                slot: slot,
                peerIp: peerIp,
                emulator: self.selectedEmulator
            ))
            DispatchQueue.main.async {
                let now = Date()
                self.forcePairMode = false
                self.isRemoteControlActive = true
                self.connectionHealth = .connected
                if self.sessionStartedAt == nil { self.sessionStartedAt = now }
                self.lastPacketAt = now
                self.decryptErrors = 0
                self.timedOutLogged = false
                self.unpairedWarned = false
                HostLogger.shared.log("Authenticated session with \(resolvedName) (\(peerIp)) as player \(slot)")
            }
        }
        advertiser.onGamepadInput = { [weak self] state, _, peerIp, peerPort, deviceId, slot in
            guard let self else { return }
            self.inputInjector.applyGamepadState(state, slot: slot, profile: self.profileForSlot(slot))
            self.powerLogin.setConnected(true)
            self.touchConnectedDevice(deviceId: deviceId, peerIp: peerIp, transport: peerPort == 0 ? .tcpUsb : .udp)

            let now = Date()
            let mono = CFAbsoluteTimeGetCurrent()
            let stickOrTriggerActive: UInt32 =
                (state.leftTrigger > 64 || state.rightTrigger > 64 ||
                 abs(Int(state.leftStickX)) > 6000 || abs(Int(state.leftStickY)) > 6000 ||
                 abs(Int(state.rightStickX)) > 6000 || abs(Int(state.rightStickY)) > 6000) ? 0x8000_0000 : 0

            self.statsLock.lock()
            self.livePacketCount &+= 1
            self.liveLastPacketAt = now
            self.liveLastInputAtBySlot[slot] = now
            self.liveLastButtonsBySlot[slot] = state.buttons | stickOrTriggerActive
            let buttonsChanged = self.liveLastButtons != state.buttons
            let shouldPushUi = buttonsChanged || (mono - self.liveLastUiGamepadPush >= 0.033)
            if shouldPushUi {
                self.liveLastUiGamepadPush = mono
                self.liveLastButtons = state.buttons
            }
            self.statsLock.unlock()

            guard shouldPushUi else { return }
            DispatchQueue.main.async {
                let isPrimary = self.connectedDevices.first?.slot == slot
                if isPrimary {
                    if self.lastButtons != state.buttons {
                        self.lastButtons = state.buttons
                    }
                    if self.lastGamepad != state {
                        self.lastGamepad = state
                    }
                }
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
        advertiser.onMouseInput = { [weak self] action, button, dx, dy, sx, sy, peerIp, peerPort, deviceId in
            guard let self else { return }
            // One shared mouse: last writer wins, any player may drive.
            self.inputInjector.postMouseEvent(action: action, button: button, dx: dx, dy: dy, scrollX: sx, scrollY: sy)
            self.powerLogin.setConnected(true)
            self.touchConnectedDevice(deviceId: deviceId, peerIp: peerIp, transport: peerPort == 0 ? .tcpUsb : .udp)
            let now = Date()
            let mono = CFAbsoluteTimeGetCurrent()
            self.statsLock.lock()
            self.liveMouseEventCount &+= 1
            self.livePacketCount &+= 1
            self.liveLastPacketAt = now
            let mouseCount = self.liveMouseEventCount
            let shouldPushUi = (mono - self.liveLastMouseUiPush) >= 0.05
            if shouldPushUi {
                self.liveLastMouseUiPush = mono
            }
            self.statsLock.unlock()
            guard shouldPushUi else { return }
            DispatchQueue.main.async {
                self.mouseEventCount = mouseCount
                self.lastMouseDx = dx
                self.lastMouseDy = dy
                self.lastMouseAt = now
                if self.connectionHealth != .connected {
                    self.connectionHealth = .connected
                }
            }
        }
        advertiser.onClockPing = { [weak self] peerIp, peerPort, deviceId in
            guard let self else { return }
            self.powerLogin.setConnected(true)
            self.touchConnectedDevice(deviceId: deviceId, peerIp: peerIp, transport: peerPort == 0 ? .tcpUsb : .udp)
            let now = Date()
            self.statsLock.lock()
            self.livePacketCount &+= 1
            self.liveLastPacketAt = now
            self.statsLock.unlock()
            DispatchQueue.main.async {
                if self.timedOutLogged {
                    self.timedOutLogged = false
                    HostLogger.shared.log("Connection resumed from \(self.connectedDeviceName ?? peerIp)")
                }
                if self.connectionHealth != .connected {
                    self.connectionHealth = .connected
                }
            }
        }
        advertiser.onClipboardSync = { [weak self] text, _ in
            DispatchQueue.main.async {
                guard let self, self.clipboardSyncEnabled else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                HostLogger.shared.log("Synced \(text.count) chars to Mac clipboard")
            }
        }
        advertiser.onPeerDisconnected = { [weak self] deviceId in
            self?.disconnectDevice(id: deviceId, sendNotice: false, reason: "Remote device disconnected")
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
        advertiser.onPeerEntitlement = { [weak self] deviceId, claims in
            guard let self else { return }
            DispatchQueue.main.async {
                if let claims {
                    let accent = (claims.flags & Int(LicenseVerifier.flagAccentThemes)) != 0
                    self.peerProClaimsByDevice[deviceId] = (claims.leasedUntilUnix, accent)
                } else {
                    self.peerProClaimsByDevice.removeValue(forKey: deviceId)
                }
                self.refreshPeerProState()
            }
        }
        advertiser.onUsbTunnelClosed = { [weak self] deviceId in
            guard let self else { return }
            DispatchQueue.main.async {
                if let dev = self.connectedDevices.first(where: { $0.deviceId == deviceId }) {
                    self.inputInjector.releaseKeys(slot: dev.slot)
                    self.statsLock.lock()
                    self.liveLastButtonsBySlot[dev.slot] = 0
                    self.statsLock.unlock()
                    if dev.slot == self.connectedDevices.first?.slot {
                        self.lastButtons = 0
                        self.lastGamepad = GamepadState()
                    }
                }
            }
        }
        advertiser.onPeerVersion = { [weak self] rawRemote, _ in
            guard let self else { return }
            // A trailing "|pro" tag may still arrive from older clients;
            // it is stripped for the version comparison and otherwise
            // ignored. Peer status comes from the entitlement lease.
            let parts = rawRemote.split(separator: "|", maxSplits: 1).map(String.init)
            let remoteVer = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? rawRemote
            let hostVer = self.updater.currentVersion
            guard let cmp = AppUpdater.compareVersions(hostVer, remoteVer) else { return }
            DispatchQueue.main.async {
                if cmp < 0 {
                    self.peerVersionNotice = PeerVersionNotice(hostVersion: hostVer, remoteVersion: remoteVer, hostIsOlder: true)
                    HostLogger.shared.log("Host v\(hostVer) is older than Remote v\(remoteVer) — checking for update", level: .warn)
                    self.updater.checkForUpdates()
                } else if cmp > 0 {
                    self.peerVersionNotice = PeerVersionNotice(hostVersion: hostVer, remoteVersion: remoteVer, hostIsOlder: false)
                    HostLogger.shared.log("Remote v\(remoteVer) is older than Host v\(hostVer) — update mobile Remote app", level: .warn)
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
        if advertiser.activeSessionMatches(deviceId: id) {
            disconnectDevice(id: id, sendNotice: true, reason: "Revoked paired device \(id)")
        } else {
            HostLogger.shared.log("Revoked paired device \(id)")
        }
    }

    /// Diagnostics export (§4c): advertiser/USB state plus recent logs to
    /// ~/Library/Application Support/GamePad/diagnostics.txt, bounded.
    /// Never contains the PIN or pairing secret.
    public func exportDiagnostics() {
        var text = advertiser.diagnosticsText()
        text += "\nlogs:\n"
        for entry in HostLogger.shared.entries.suffix(80) {
            text += "  [\(entry.level.rawValue)] \(entry.message)\n"
        }
        if text.count > 65_536 {
            text = String(text.prefix(65_536)) + "\n[truncated]\n"
        }
        do {
            let dir = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true
            ).appendingPathComponent("GamePad", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let path = dir.appendingPathComponent("diagnostics.txt")
            try text.write(to: path, atomically: true, encoding: .utf8)
            HostLogger.shared.log("Diagnostics written to \(path.path)")
        } catch {
            HostLogger.shared.log("Diagnostics export failed: \(error.localizedDescription)", level: .error)
        }
    }

    /// Disconnect one phone, freeing its slot; other players keep
    /// playing. Used by Kick, revoke and remote disconnect.
    public func disconnectDevice(id: String, sendNotice: Bool = true, reason: String = "Device disconnected") {
        if sendNotice {
            advertiser.sendDisconnectNotice(deviceId: id)
        }
        advertiser.clearSession(deviceId: id)
        self.statsLock.lock()
        self.liveEndpointByDevice.removeValue(forKey: id)
        self.statsLock.unlock()
        DispatchQueue.main.async {
            if let dev = self.connectedDevices.first(where: { $0.deviceId == id }) {
                self.inputInjector.releaseKeys(slot: dev.slot)
                self.statsLock.lock()
                self.liveLastButtonsBySlot[dev.slot] = 0
                self.liveLastInputAtBySlot[dev.slot] = nil
                self.statsLock.unlock()
                HostLogger.shared.log("\(reason) (\(dev.name) was player \(dev.slot))")
            } else {
                HostLogger.shared.log(reason)
            }
            self.connectedDevices.removeAll { $0.deviceId == id }
            self.peerProClaimsByDevice.removeValue(forKey: id)
            self.refreshPeerProState()
            self.syncPrimaryMirror()
            if self.connectedDevices.isEmpty {
                self.statsLock.lock()
                self.liveLastPacketAt = nil
                self.liveLastButtons = 0
                self.liveLastButtonsBySlot.removeAll()
                self.liveLastInputAtBySlot.removeAll()
                self.liveEndpointByDevice.removeAll()
                self.statsLock.unlock()
                self.advertiser.setPairingOpen(true)
                self.inputInjector.isAuthenticatedSessionActive = false
                self.powerLogin.setConnected(false)
                self.isRemoteControlActive = false
                self.connectionHealth = .standby
                self.sessionStartedAt = nil
                self.lastPacketAt = nil
                self.packetsPerSecond = 0
                self.uptimeSeconds = 0
                self.lastButtons = 0
                self.lastGamepad = GamepadState()
                self.lastMouseDx = 0
                self.lastMouseDy = 0
                self.lastMouseAt = nil
                self.peerVersionNotice = nil
                self.peerProClaimsByDevice.removeAll()
                self.refreshPeerProState()
                self.timedOutLogged = false
                self.unpairedWarned = false
            }
        }
    }

    /// Disconnect every phone (legacy Disconnect button).
    public func disconnectSession(sendNotice: Bool = true, reason: String = "Session disconnected") {
        if sendNotice {
            advertiser.sendDisconnectNotice()
        }
        advertiser.clearSessionKey()
        advertiser.setPairingOpen(true)
        inputInjector.isAuthenticatedSessionActive = false
        inputInjector.releaseAllKeys()
        powerLogin.setConnected(false)
        statsLock.lock()
        liveLastPacketAt = nil
        liveLastButtons = 0
        liveLastButtonsBySlot.removeAll()
        liveLastInputAtBySlot.removeAll()
        liveEndpointByDevice.removeAll()
        statsLock.unlock()
        DispatchQueue.main.async {
            self.connectedDevices = []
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
            self.lastMouseDx = 0
            self.lastMouseDy = 0
            self.lastMouseAt = nil
            self.peerVersionNotice = nil
            self.peerProClaimsByDevice.removeAll()
            self.refreshPeerProState()
            self.timedOutLogged = false
            self.unpairedWarned = false
        }
        HostLogger.shared.log(reason)
    }

    public func emergencyDisconnect() {
        advertiser.sendDisconnectNotice()
        advertiser.clearSessionKey()
        inputInjector.isAuthenticatedSessionActive = false
        inputInjector.releaseAllKeys()
        powerLogin.setConnected(false)
        statsLock.lock()
        liveLastPacketAt = nil
        liveLastButtons = 0
        liveLastButtonsBySlot.removeAll()
        liveLastInputAtBySlot.removeAll()
        liveEndpointByDevice.removeAll()
        statsLock.unlock()
        DispatchQueue.main.async {
            self.connectedDevices = []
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
            self.peerProClaimsByDevice.removeAll()
            self.refreshPeerProState()
            self.timedOutLogged = false
            self.unpairedWarned = false
        }
        stopHost()
        HostLogger.shared.log("EMERGENCY DISCONNECT triggered", level: .warn)
    }

    private func startHealthTimer() {
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.refreshPeerProState()
            self.statsLock.lock()
            let totalPackets = self.livePacketCount
            let latestPacketAt = self.liveLastPacketAt
            let slotInputs = self.liveLastInputAtBySlot
            let slotButtons = self.liveLastButtonsBySlot
            self.statsLock.unlock()

            if self.packetCount != totalPackets {
                self.packetCount = totalPackets
            }
            if let latestPacketAt, self.lastPacketAt != latestPacketAt {
                self.lastPacketAt = latestPacketAt
            }
            let delta = Double(totalPackets &- self.prevPacketCount)
            self.prevPacketCount = totalPackets
            if self.packetsPerSecond != delta {
                self.packetsPerSecond = delta
            }
            guard !self.connectedDevices.isEmpty else {
                if self.uptimeSeconds != 0 { self.uptimeSeconds = 0 }
                if self.connectionHealth != .standby { self.connectionHealth = .standby }
                return
            }
            let newUptime = self.sessionStartedAt.map { max(0, Int(Date().timeIntervalSince($0))) } ?? 0
            if self.uptimeSeconds != newUptime {
                self.uptimeSeconds = newUptime
            }
            let effectiveLastAt = latestPacketAt ?? self.lastPacketAt
            let age = effectiveLastAt.map { Date().timeIntervalSince($0) } ?? 999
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
                    if let primary = self.connectedDevices.first {
                        self.inputInjector.releaseKeys(slot: primary.slot)
                    }
                    self.powerLogin.setConnected(false)
                    HostLogger.shared.log("Connection timed out (\(self.connectedDeviceName ?? "device") silent >20s)", level: .warn)
                }
            }
            // Per-player stuck-key guard: a phone silent >2s with
            // buttons held releases only its own keys; its slot is
            // kept so a brief Wi-Fi drop doesn't lose the slot.
            for dev in self.connectedDevices {
                let buttons = slotButtons[dev.slot] ?? 0
                if buttons != 0,
                   let li = slotInputs[dev.slot],
                   Date().timeIntervalSince(li) > 2.0 {
                    self.statsLock.lock()
                    self.liveLastButtonsBySlot[dev.slot] = 0
                    self.statsLock.unlock()
                    self.inputInjector.releaseKeys(slot: dev.slot)
                    if dev.slot == self.connectedDevices.first?.slot {
                        self.lastButtons = 0
                        self.lastGamepad = GamepadState()
                    }
                }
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
        if let appSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appSwitchObserver)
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
            self.statsLock.lock()
            self.liveLastPacketAt = nil
            self.liveLastButtons = 0
            self.liveLastButtonsBySlot.removeAll()
            self.liveLastInputAtBySlot.removeAll()
            self.liveEndpointByDevice.removeAll()
            self.statsLock.unlock()
            DispatchQueue.main.async {
                self.isRunning = false
                self.connectedDevices = []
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
#endif

#if os(iOS)
import SwiftUI
import UIKit
import Network
import GamePadCore

public enum AppScreen: Equatable {
    case home
    case remote
}

private struct LicenseServerResponse: Decodable {
    let ok: Bool
    let error: String?
    let lease: String?
    let lease_sig: String?
}

@MainActor
final class AppState: ObservableObject {
    @Published var screen: AppScreen = .home
    @Published var trustedHosts: [TrustedHostRecord] = []
    @Published var connectedHostName: String = ""
    @Published var rttMs: Int?
    @Published var isConnecting = false
    @Published var errorMessage: String?

    @Published var selectedTheme: RemoteThemeId {
        didSet { UserDefaults.standard.set(selectedTheme.rawValue, forKey: "selected_theme") }
    }
    @Published var consoleLayout: ConsoleLayoutType {
        didSet {
            UserDefaults.standard.set(consoleLayout.rawValue, forKey: "console_layout")
            loadPlacements()
        }
    }
    @Published var hapticsEnabled: Bool {
        didSet { UserDefaults.standard.set(hapticsEnabled, forKey: "haptics_enabled") }
    }
    @Published var gyroEnabled: Bool {
        didSet {
            UserDefaults.standard.set(gyroEnabled, forKey: "gyro_enabled")
            updateGyroState()
        }
    }
    @Published var gyroSensitivity: Double {
        didSet { UserDefaults.standard.set(gyroSensitivity, forKey: "gyro_sensitivity") }
    }
    @Published var deadZone: Double {
        didSet { UserDefaults.standard.set(deadZone, forKey: "dead_zone") }
    }
    @Published var keepScreenAwake: Bool {
        didSet {
            UserDefaults.standard.set(keepScreenAwake, forKey: "keep_screen_awake")
            UIApplication.shared.isIdleTimerDisabled = keepScreenAwake && screen == .remote
        }
    }
    @Published var clipboardSyncEnabled: Bool {
        didSet { UserDefaults.standard.set(clipboardSyncEnabled, forKey: "clipboard_sync") }
    }

    @Published var licensePayload: LicensePayload?
    private var licenseLease: SignedLease?
    private var licenseHeartbeatTask: Task<Void, Never>?
    private var licenseHeartbeatGeneration = 0
    @Published var showActivationSheet = false
    @Published var placements: [ControlPlacement] = []
    @Published var connectedPhysicalControllerName: String?
    @Published var touchOverlayHidden = false
    private(set) var layoutIsPortrait = false

    let discovery = HostDiscovery()
    let session = RemoteSessionClient()
    let haptics = HapticsManager()
    let gyro = GyroAimController()
    let physical = PhysicalControllerBridge()
    let updater = AppUpdateChecker()
    let deviceId: Data

    // Combined live input state (touch + gyro + physical controller)
    private var touchButtons: UInt32 = 0
    private var touchDpad: UInt32 = 0
    private var touchLX: Double = 0
    private var touchLY: Double = 0
    private var touchRX: Double = 0
    private var touchRY: Double = 0
    private var gyroRX: Double = 0
    private var gyroRY: Double = 0
    private var physicalState = GamepadState()
    private var lastSentState: GamepadState?
    private var lastSentTime: CFAbsoluteTime = 0
    private var holdKeepaliveTask: Task<Void, Never>?
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var isProUnlocked: Bool { licensePayload != nil }

    var effectiveTheme: RemoteThemeId {
        if selectedTheme.isAccent && !isProUnlocked {
            return .emerald
        }
        return selectedTheme
    }

    var palette: ThemePaletteHex {
        ThemePaletteHex.forTheme(effectiveTheme)
    }

    private var appVersionString: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.91"
    }

    init() {
        self.deviceId = KeychainStore.deviceId()
        let savedTheme = UserDefaults.standard.string(forKey: "selected_theme")
            .flatMap { RemoteThemeId.fromStored($0) } ?? .emerald
        self.selectedTheme = savedTheme
        let savedLayout = UserDefaults.standard.string(forKey: "console_layout")
            .flatMap { ConsoleLayoutType(rawValue: $0) } ?? .switch
        self.consoleLayout = savedLayout
        self.hapticsEnabled = UserDefaults.standard.object(forKey: "haptics_enabled") as? Bool ?? true
        self.gyroEnabled = UserDefaults.standard.bool(forKey: "gyro_enabled")
        let sens = UserDefaults.standard.double(forKey: "gyro_sensitivity")
        self.gyroSensitivity = sens > 0 ? sens : 1.0
        let dz = UserDefaults.standard.double(forKey: "dead_zone")
        self.deadZone = dz > 0 ? dz : 0.14
        self.keepScreenAwake = UserDefaults.standard.object(forKey: "keep_screen_awake") as? Bool ?? true
        self.clipboardSyncEnabled = UserDefaults.standard.bool(forKey: "clipboard_sync")

        self.trustedHosts = KeychainStore.loadTrustedHosts()
        if let verified = KeychainStore.loadVerifiedLicense() {
            self.licensePayload = verified.payload
            if let stored = KeychainStore.loadLicenseLease(),
               LicenseVerifier.verifyLease(
                   leaseBody: stored.body,
                   leaseSigHex: stored.sigHex,
                   expectedLicenseId: verified.payload.licenseIdHex,
                   expectedDeviceId: "ios-\(deviceId.hexEncodedString())"
               ) {
                self.licenseLease = stored
            } else {
                KeychainStore.saveLicenseLease(nil)
            }
        } else {
            KeychainStore.saveLicenseLease(nil)
        }

        loadPlacements()
        wireCallbacks()
        connectedPhysicalControllerName = physical.connectedControllerName
        discovery.start()
        updater.checkIfNeeded()
        startLicenseHeartbeatIfNeeded()
    }

    private func wireCallbacks() {
        session.onRttUpdated = { [weak self] ms in
            Task { @MainActor in
                guard let self, self.rttMs != ms else { return }
                self.rttMs = ms
            }
        }
        session.onClipboardReceived = { [weak self] text in
            Task { @MainActor in
                guard let self, self.clipboardSyncEnabled else { return }
                UIPasteboard.general.string = text
            }
        }
        session.onDisconnected = { [weak self] reason in
            Task { @MainActor in
                guard let self else { return }
                self.exitRemote(errorMessage: reason)
            }
        }
        gyro.onDelta = { [weak self] rx, ry in
            guard let self, self.screen == .remote, self.gyroEnabled else { return }
            self.gyroRX = max(-1.0, min(1.0, rx * self.gyroSensitivity))
            self.gyroRY = max(-1.0, min(1.0, ry * self.gyroSensitivity))
            self.flushGamepadState()
        }
        physical.onStateChanged = { [weak self] state in
            Task { @MainActor in
                guard let self, self.screen == .remote else { return }
                self.physicalState = state
                self.flushGamepadState()
            }
        }
        physical.onControllerChanged = { [weak self] name in
            Task { @MainActor in
                guard let self else { return }
                self.connectedPhysicalControllerName = name
                if name == nil {
                    self.touchOverlayHidden = false
                }
            }
        }
    }

    func pair(
        host: String,
        port: Int,
        hostName: String,
        secret: Data,
        authMode: UInt8,
        endpoint: NWEndpoint? = nil
    ) async -> Bool {
        isConnecting = true
        errorMessage = nil
        defer { isConnecting = false }
        let matchedEndpoint = endpoint ?? discovery.hosts.first(where: {
            (!hostName.isEmpty && $0.name.caseInsensitiveCompare(hostName) == .orderedSame)
                || (!host.isEmpty && !$0.address.isEmpty && $0.address == host)
        })?.endpoint
        do {
            var record = try await session.pair(
                host: host,
                port: port,
                deviceName: UIDevice.current.name,
                secret: secret,
                authMode: authMode,
                deviceId: deviceId,
                endpoint: matchedEndpoint
            )
            record.name = hostName.isEmpty ? record.lastAddress : hostName
            KeychainStore.upsertTrustedHost(record)
            trustedHosts = KeychainStore.loadTrustedHosts()
            enterRemote(hostName: record.name)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func connect(record: TrustedHostRecord) async {
        isConnecting = true
        errorMessage = nil
        defer { isConnecting = false }

        // Build ordered candidate targets: prefer live Bonjour service endpoint (works over IPv4, IPv6, and AWDL)
        // and freshly resolved DHCP IP before falling back to the saved static address.
        let discovered = discovery.hosts.first(where: {
            $0.name.caseInsensitiveCompare(record.name) == .orderedSame
                || (!$0.address.isEmpty && $0.address == record.lastAddress)
        })
        var candidates: [(TrustedHostRecord, NWEndpoint?)] = []
        if let discovered {
            var fresh = record
            if !discovered.address.isEmpty {
                fresh.lastAddress = discovered.address
                fresh.port = discovered.port
            }
            candidates.append((fresh, discovered.endpoint))
        }
        if candidates.isEmpty || candidates.first?.0.lastAddress != record.lastAddress || candidates.first?.0.port != record.port {
            candidates.append((record, nil))
        }

        var lastError: Error?
        for (candidate, endpoint) in candidates {
            do {
                try await session.reconnect(
                    record: candidate,
                    deviceId: deviceId,
                    deviceName: UIDevice.current.name,
                    endpoint: endpoint
                )
                var updated = candidate
                updated.lastConnected = Date()
                KeychainStore.upsertTrustedHost(updated)
                trustedHosts = KeychainStore.loadTrustedHosts()
                enterRemote(hostName: updated.name)
                return
            } catch {
                lastError = error
                // Don't retry alternative IP if the host explicitly rejected auth/revocation.
                if case SessionError.rejected = error { break }
                if case SessionError.cryptoFailure = error { break }
            }
        }
        errorMessage = lastError?.localizedDescription ?? "Connection failed"
    }

    func forget(record: TrustedHostRecord) {
        KeychainStore.removeTrustedHost(hostIdHex: record.hostIdHex)
        trustedHosts = KeychainStore.loadTrustedHosts()
    }

    func disconnect() {
        session.disconnect()
        exitRemote(errorMessage: nil)
    }

    private func enterRemote(hostName: String) {
        connectedHostName = hostName
        rttMs = nil
        lastSentState = nil
        lastSentTime = 0
        screen = .remote
        // Pause Bonjour/AWDL browsing during active gameplay to avoid Apple Wi-Fi scan jitter.
        discovery.stop()
        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
        updateGyroState()
        physical.start()
        sendVersionAndEntitlement()
        startHoldKeepalive()
        haptics.tap(.medium)
    }

    private func exitRemote(errorMessage: String?) {
        holdKeepaliveTask?.cancel()
        holdKeepaliveTask = nil
        resetInputs()
        screen = .home
        rttMs = nil
        touchOverlayHidden = false
        if let errorMessage {
            self.errorMessage = errorMessage
        }
        UIApplication.shared.isIdleTimerDisabled = false
        updateGyroState()
        physical.stop()
        discovery.start()
    }

    private func startHoldKeepalive() {
        holdKeepaliveTask?.cancel()
        holdKeepaliveTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self, self.screen == .remote else { break }
                // Refresh non-neutral held input so host stuck-key watchdog never drops held buttons.
                if let last = self.lastSentState, !Self.isNeutral(last) {
                    let now = CFAbsoluteTimeGetCurrent()
                    if now - self.lastSentTime >= 0.45 {
                        self.lastSentTime = now
                        self.session.sendGamepadState(last)
                    }
                }
            }
        }
    }

    private func updateGyroState() {
        if screen == .remote && gyroEnabled {
            gyro.start()
        } else {
            gyro.stop()
            gyroRX = 0
            gyroRY = 0
        }
    }

    // MARK: - Touch input routing

    func setButton(_ mask: UInt32, pressed: Bool) {
        if pressed {
            if (touchButtons & mask) == 0 && hapticsEnabled { haptics.tap(.light) }
            touchButtons |= mask
        } else {
            touchButtons &= ~mask
        }
        flushGamepadState()
    }

    func setDpad(dx: Double, dy: Double) {
        let mask = ControllerLayoutEngine.resolveDpadMask(dx: dx, dy: dy, deadZone: 0.20)
        if mask != touchDpad {
            if mask != 0 && hapticsEnabled { haptics.tap(.soft) }
            touchDpad = mask
            flushGamepadState()
        }
    }

    func setLeftStick(x: Double, y: Double) {
        touchLX = ControllerLayoutEngine.applyDeadZone(x, deadZone: deadZone)
        touchLY = ControllerLayoutEngine.applyDeadZone(y, deadZone: deadZone)
        flushGamepadState()
    }

    func setRightStick(x: Double, y: Double) {
        touchRX = ControllerLayoutEngine.applyDeadZone(x, deadZone: deadZone)
        touchRY = ControllerLayoutEngine.applyDeadZone(y, deadZone: deadZone)
        flushGamepadState()
    }

    /// Releases every on-screen touch input (buttons, D-pad, sticks) and pushes the neutral
    /// state immediately. Used when entering layout edit mode or when the app leaves the
    /// foreground so no control can remain "stuck" on the host.
    func releaseTouchInputs() {
        touchButtons = 0
        touchDpad = 0
        touchLX = 0
        touchLY = 0
        touchRX = 0
        touchRY = 0
        gyroRX = 0
        gyroRY = 0
        guard screen == .remote else { return }
        flushGamepadState(force: true)
    }

    private func resetInputs() {
        touchButtons = 0
        touchDpad = 0
        touchLX = 0
        touchLY = 0
        touchRX = 0
        touchRY = 0
        gyroRX = 0
        gyroRY = 0
        physicalState = GamepadState()
        lastSentState = nil
        lastSentTime = 0
    }

    private func flushGamepadState(force: Bool = false) {
        let buttons = touchButtons | touchDpad | physicalState.buttons
        let lx = abs(touchLX) > 0.01 ? touchLX : Double(physicalState.leftStickX) / 32767.0
        let ly = abs(touchLY) > 0.01 ? touchLY : Double(physicalState.leftStickY) / 32767.0
        let rxBase = abs(touchRX) > 0.01 ? touchRX : Double(physicalState.rightStickX) / 32767.0
        let ryBase = abs(touchRY) > 0.01 ? touchRY : Double(physicalState.rightStickY) / 32767.0
        let rx = max(-1.0, min(1.0, rxBase + gyroRX))
        let ry = max(-1.0, min(1.0, ryBase + gyroRY))
        let lt: UInt8 = (buttons & ButtonMask.zl) != 0 ? 255 : physicalState.leftTrigger
        let rt: UInt8 = (buttons & ButtonMask.zr) != 0 ? 255 : physicalState.rightTrigger

        let state = GamepadState(
            buttons: buttons,
            leftStickX: ControllerLayoutEngine.toAxisInt16(lx),
            leftStickY: ControllerLayoutEngine.toAxisInt16(ly),
            rightStickX: ControllerLayoutEngine.toAxisInt16(rx),
            rightStickY: ControllerLayoutEngine.toAxisInt16(ry),
            leftTrigger: lt,
            rightTrigger: rt
        )
        let now = CFAbsoluteTimeGetCurrent()
        if !force, let prev = lastSentState, prev == state {
            if Self.isNeutral(state) || (now - lastSentTime) < 0.45 {
                return
            }
        }
        lastSentState = state
        lastSentTime = now
        session.sendGamepadState(state)
    }

    private static func isNeutral(_ state: GamepadState) -> Bool {
        state.buttons == 0
            && state.leftStickX == 0 && state.leftStickY == 0
            && state.rightStickX == 0 && state.rightStickY == 0
            && state.leftTrigger == 0 && state.rightTrigger == 0
    }

    // MARK: - License

    /// License server base URL from Info.plist (`GAMEPAD_LICENSE_URL`
    /// build setting). Empty in builds without a configured endpoint;
    /// activation then stays offline and no lease is presented to hosts.
    private var licenseServerUrl: String {
        let raw = Bundle.main.object(forInfoDictionaryKey: "GamePadLicenseURL") as? String ?? ""
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private var leaseDeviceId: String {
        "ios-\(deviceId.hexEncodedString())"
    }

    /// The stored lease if it still verifies for the active license;
    /// expired or mismatched leases are dropped rather than presented.
    private func currentValidLease() -> SignedLease? {
        guard let payload = licensePayload, let lease = licenseLease else { return nil }
        guard LicenseVerifier.verifyLease(
            leaseBody: lease.body,
            leaseSigHex: lease.sigHex,
            expectedLicenseId: payload.licenseIdHex,
            expectedDeviceId: leaseDeviceId
        ) else {
            licenseLease = nil
            KeychainStore.saveLicenseLease(nil)
            return nil
        }
        return lease
    }

    private func sendVersionAndEntitlement() {
        guard screen == .remote else { return }
        let lease = currentValidLease()
        session.sendVersionInfo(version: appVersionString, isPro: isProUnlocked, lease: lease)
        if lease == nil {
            // Clear any lease the host may still hold for this session.
            session.sendEntitlement(nil)
        }
    }

    func activateLicense(_ rawKey: String) async -> String? {
        let nowDay = LicenseVerifier.currentDay()
        let highWater = max(nowDay, KeychainStore.licenseHighWaterDay())
        switch LicenseVerifier.verify(keyStr: rawKey, nowDay: nowDay, highWaterDay: highWater) {
        case let .valid(payload, normalized):
            if !licenseServerUrl.isEmpty,
               let resp = await postLicenseServer(path: "/api/v1/activate", key: normalized) {
                if !resp.ok {
                    // Server rejected this key; any existing activation
                    // on this device is left untouched.
                    return resp.error ?? "License rejected by server"
                }
                storeLeaseIfValid(resp, payload: payload)
            } else {
                // No endpoint configured, or server unreachable: keep
                // the offline unlock. Retain a stored lease only if it
                // still verifies for this key; otherwise there is no
                // lease to present until a heartbeat succeeds.
                if let stored = KeychainStore.loadLicenseLease(),
                   LicenseVerifier.verifyLease(
                       leaseBody: stored.body,
                       leaseSigHex: stored.sigHex,
                       expectedLicenseId: payload.licenseIdHex,
                       expectedDeviceId: leaseDeviceId
                   ) {
                    licenseLease = stored
                } else {
                    licenseLease = nil
                    KeychainStore.saveLicenseLease(nil)
                }
            }
            KeychainStore.recordLicenseHighWaterDay(highWater)
            KeychainStore.saveLicenseKey(normalized)
            licensePayload = payload
            startLicenseHeartbeatIfNeeded()
            sendVersionAndEntitlement()
            haptics.tap(.medium)
            return nil
        case let .invalid(reason):
            return reason
        }
    }

    func deactivateLicense() {
        let storedKey = KeychainStore.loadLicenseKey()
        licenseHeartbeatGeneration += 1
        licenseHeartbeatTask?.cancel()
        licenseHeartbeatTask = nil
        KeychainStore.saveLicenseKey(nil)
        KeychainStore.saveLicenseLease(nil)
        licenseLease = nil
        licensePayload = nil
        if selectedTheme.isAccent {
            selectedTheme = .emerald
        }
        sendVersionAndEntitlement()
        if let storedKey, !licenseServerUrl.isEmpty {
            Task { _ = await self.postLicenseServer(path: "/api/v1/deactivate", key: storedKey) }
        }
    }

    func handleIncomingURL(_ url: URL) {
        let raw = url.absoluteString
        guard raw.lowercased().hasPrefix("gpp://") else { return }
        Task {
            if let err = await self.activateLicense(raw) {
                self.errorMessage = err
            }
        }
    }

    private func storeLeaseIfValid(_ resp: LicenseServerResponse, payload: LicensePayload) {
        if let body = resp.lease, let sig = resp.lease_sig,
           LicenseVerifier.verifyLease(
               leaseBody: body,
               leaseSigHex: sig,
               expectedLicenseId: payload.licenseIdHex,
               expectedDeviceId: leaseDeviceId
           ) {
            let lease = SignedLease(body: body, sigHex: sig)
            licenseLease = lease
            KeychainStore.saveLicenseLease(lease)
        } else {
            licenseLease = nil
            KeychainStore.saveLicenseLease(nil)
        }
    }

    private func startLicenseHeartbeatIfNeeded() {
        guard licenseHeartbeatTask == nil,
              licensePayload != nil,
              !licenseServerUrl.isEmpty else { return }
        licenseHeartbeatGeneration += 1
        let generation = licenseHeartbeatGeneration
        licenseHeartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.licensePayload != nil else { break }
                await self.heartbeatLicense()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
            if let self, self.licenseHeartbeatGeneration == generation {
                self.licenseHeartbeatTask = nil
            }
        }
    }

    private func heartbeatLicense() async {
        guard let payload = licensePayload,
              !licenseServerUrl.isEmpty,
              let key = KeychainStore.loadLicenseKey() else { return }
        guard let resp = await postLicenseServer(path: "/api/v1/heartbeat", key: key) else {
            return // Unreachable: keep current state; lease expiry still applies.
        }
        // Activation may have changed while the request was in flight.
        guard licensePayload?.licenseIdHex == payload.licenseIdHex else { return }
        if !resp.ok {
            KeychainStore.saveLicenseKey(nil)
            KeychainStore.saveLicenseLease(nil)
            licenseLease = nil
            licensePayload = nil
            if selectedTheme.isAccent {
                selectedTheme = .emerald
            }
            sendVersionAndEntitlement()
            errorMessage = resp.error ?? "License revoked or suspended by administrator"
            return
        }
        storeLeaseIfValid(resp, payload: payload)
        if screen == .remote {
            session.sendEntitlement(currentValidLease())
        }
    }

    /// Returns nil when no endpoint is configured or the server cannot
    /// be reached / its reply cannot be decoded.
    private func postLicenseServer(path: String, key: String) async -> LicenseServerResponse? {
        let base = licenseServerUrl
        guard !base.isEmpty, let url = URL(string: "\(base)\(path)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 8.0)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "key": key,
            "device_id": leaseDeviceId,
            "platform": "ios",
            "device_name": UIDevice.current.name,
            "app_version": appVersionString
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return try? JSONDecoder().decode(LicenseServerResponse.self, from: data)
    }

    // MARK: - Layout persistence

    private var layoutStorageKey: String {
        if isPad {
            return "layout_\(consoleLayout.rawValue)_\(layoutIsPortrait ? "pad_port" : "pad")"
        }
        return "layout_\(consoleLayout.rawValue)_phone"
    }

    func setLayoutOrientation(isPortrait: Bool) {
        let targetPortrait = isPad && isPortrait
        guard targetPortrait != layoutIsPortrait else { return }
        layoutIsPortrait = targetPortrait
        loadPlacements()
    }

    func loadPlacements() {
        let defaults = ControllerLayoutEngine.defaultPlacements(
            for: consoleLayout,
            isPad: isPad,
            isPortrait: layoutIsPortrait
        )
        if let data = UserDefaults.standard.data(forKey: layoutStorageKey),
           let saved = try? JSONDecoder().decode([ControlPlacement].self, from: data) {
            placements = ControllerLayoutEngine.mergePlacements(defaults: defaults, saved: saved)
        } else {
            placements = defaults
        }
    }

    func savePlacements() {
        if let data = try? JSONEncoder().encode(placements) {
            UserDefaults.standard.set(data, forKey: layoutStorageKey)
        }
    }

    func resetPlacements() {
        UserDefaults.standard.removeObject(forKey: layoutStorageKey)
        placements = ControllerLayoutEngine.defaultPlacements(
            for: consoleLayout,
            isPad: isPad,
            isPortrait: layoutIsPortrait
        )
    }
}
#endif

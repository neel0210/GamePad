import Combine
import Foundation
import UIKit

public enum ConnectionState: Equatable {
    case disconnected
    case connecting
    case connected
    case reconnecting
}

public struct LayoutPreset: Codable, Equatable, Identifiable {
    public var name: String
    public var consoleType: ConsoleLayoutType
    public var leftHanded: Bool
    public var mirrored: Bool
    public var deadZone: Double
    public var stickSensitivity: Double
    public var remoteTheme: RemoteTheme
    public var placements: [ControlPlacement]

    public var id: String { name }
}

public struct PeerVersionNotice: Equatable {
    public var localVersion: String
    public var peerVersion: String
    public var localIsOlder: Bool
}

/// Central app state, mirroring the Android `MainViewModel`: discovery,
/// pairing, trusted hosts, layout/profile/presets, settings, input
/// composition (touch + D-pad + sticks + physical controller + macros),
/// auto-reconnect with backoff, haptics, and clipboard.
@MainActor
public final class AppModel: ObservableObject {
    public let settingsStore = SettingsStore()
    public let discovery = HostDiscoveryManager()
    public let macroEngine = MacroEngine()
    public let physicalController = PhysicalControllerManager()

    private let trustedStore = TrustedHostStore()
    private let session = RemoteSessionClient()
    private let defaults = UserDefaults.standard

    @Published public private(set) var trustedHosts: [TrustedHost] = []
    @Published public private(set) var connectionState: ConnectionState = .disconnected
    @Published public private(set) var activeHostName: String?
    @Published public var connectionError: String?
    @Published public private(set) var latencyMs: Double = 0
    @Published public private(set) var peerVersionNotice: PeerVersionNotice?
    @Published public var pendingQrPairing: QrPairingPayload?

    @Published public private(set) var profile: ControllerProfileConfig
    @Published public private(set) var savedPresets: [LayoutPreset] = []
    @Published public private(set) var activeGameProfile: GameProfile?

    public var settings: AppSettings { settingsStore.settings }

    public var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.03"
    }

    // Live input composition.
    private var touchButtonsMask: UInt32 = 0
    private var dpadMask: UInt32 = 0
    private var leftStick: (x: Int16, y: Int16) = (0, 0)
    private var rightStick: (x: Int16, y: Int16) = (0, 0)
    private var physicalState = GamepadState()
    private var lastSentState: GamepadState?

    private var pairingTask: Task<Void, Never>?
    private var pairingGeneration = 0
    private var connectTask: Task<Void, Never>?

    // Auto-reconnect backoff, same budget as Android: 6 attempts,
    // 5s/10s/20s/40s/80s/160s (capped at 5 minutes).
    private var autoReconnectAttempts = 0
    private var autoReconnectNextAt = Date.distantPast
    private var autoReconnectTask: Task<Void, Never>?
    private var autoReconnectHostSet: Set<String> = []

    private var cancellables: Set<AnyCancellable> = []
    private let profileKey = "gamepad_layout_v2"
    private let presetsKey = "gamepad_saved_presets_v1"
    private let gameProfileKey = "gamepad_active_game_profile"

    public init() {
        if let data = UserDefaults.standard.data(forKey: "gamepad_layout_v2"),
           let decoded = try? JSONDecoder().decode(ControllerProfileConfig.self, from: data),
           !decoded.placements.isEmpty {
            var cleaned = decoded
            var seen: Set<ControlElementId> = []
            cleaned.placements = decoded.placements.filter { seen.insert($0.id).inserted }
            profile = cleaned
        } else {
            profile = ControllerProfileConfig(
                consoleType: .switchLayout,
                placements: ControllerLayoutEngine.defaultPlacements(type: .switchLayout)
            )
        }
        if let data = defaults.data(forKey: presetsKey),
           let decoded = try? JSONDecoder().decode([LayoutPreset].self, from: data) {
            savedPresets = decoded
        }
        let savedGameId = defaults.string(forKey: gameProfileKey)
        activeGameProfile = GameProfileCatalog.allProfiles.first { $0.id == savedGameId }
            ?? GameProfileCatalog.allProfiles.first

        session.localAppVersion = appVersion
        session.onHostDisconnected = { [weak self] reason in
            Task { @MainActor in self?.handleRemoteDisconnect(reason) }
        }
        session.onHostVersionReceived = { [weak self] version in
            Task { @MainActor in self?.handleHostVersion(version) }
        }
        session.onLatencyMs = { [weak self] ms in
            Task { @MainActor in self?.latencyMs = ms }
        }

        macroEngine.onMacroMaskChanged = { [weak self] _ in
            self?.sendComposedState()
        }
        macroEngine.onAssistChanged = { [weak self] in
            self?.sendComposedState()
        }

        physicalController.deadZone = profile.deadZone
        physicalController.onStateChanged = { [weak self] state in
            guard let self else { return }
            self.physicalState = state
            self.sendComposedState()
        }

        // Forward child observable changes so views observing the model
        // refresh when discovery/settings/macro/controller state changes.
        for publisher in [
            discovery.objectWillChange,
            settingsStore.objectWillChange,
            macroEngine.objectWillChange,
            physicalController.objectWillChange
        ] {
            publisher
                .sink { [weak self] _ in Task { @MainActor in self?.objectWillChange.send() } }
                .store(in: &cancellables)
        }

        reloadTrustedHosts()
        if let error = trustedStore.storageError {
            connectionError = error
        }
    }

    public func start() {
        discovery.startDiscovery()
        physicalController.start()
        attemptAutoReconnect()
    }

    public func stop() {
        discovery.stopDiscovery()
        physicalController.stop()
    }

    public func handleBackground() {
        macroEngine.stopAll()
        resetInputState(sendZero: connectionState == .connected)
        stop()
    }

    // MARK: - Trusted hosts

    public func reloadTrustedHosts() {
        trustedHosts = trustedStore.trustedHostsOrEmpty()
    }

    public func forgetTrustedHost(id: String) {
        if connectionState != .disconnected {
            disconnect()
        }
        do {
            try trustedStore.removeTrustedHost(id: id)
        } catch {
            connectionError = error.localizedDescription
        }
        reloadTrustedHosts()
    }

    public func clearTrustedHosts() {
        if connectionState != .disconnected {
            disconnect()
        }
        do {
            try trustedStore.clearAllTrustedHosts()
        } catch {
            connectionError = error.localizedDescription
        }
        reloadTrustedHosts()
    }

    public func trustedHost(for host: DiscoveredHost) -> TrustedHost? {
        trustedHosts.first {
            $0.id == host.id || ($0.address == host.address && $0.port == host.port)
        }
    }

    // MARK: - Pairing and connecting

    public func pairWithPin(host: DiscoveredHost, pin: String, onDone: @escaping (Bool) -> Void) {
        pairingGeneration += 1
        let gen = pairingGeneration
        pairingTask?.cancel()
        connectionState = .connecting
        activeHostName = host.name
        pairingTask = Task { [weak self] in
            guard let self else { return }
            do {
                let trusted = try await session.pairWithPin(
                    address: host.address, port: host.port, pin: pin, hostName: host.name
                )
                self.finalizePairing(gen: gen, trusted: trusted, onDone: onDone)
            } catch {
                self.failPairing(gen: gen, error: error, onDone: onDone)
            }
        }
    }

    public func pairWithQr(_ payload: QrPairingPayload, onDone: @escaping (Bool) -> Void) {
        pairingGeneration += 1
        let gen = pairingGeneration
        pairingTask?.cancel()
        connectionState = .connecting
        activeHostName = payload.name
        pairingTask = Task { [weak self] in
            guard let self else { return }
            do {
                let trusted = try await session.pairWithQrSecret(
                    address: payload.host,
                    port: payload.port,
                    secretHex: payload.secretHex,
                    hostName: payload.name
                )
                self.finalizePairing(gen: gen, trusted: trusted, onDone: onDone)
            } catch {
                self.failPairing(gen: gen, error: error, onDone: onDone)
            }
        }
    }

    private func finalizePairing(gen: Int, trusted: TrustedHost, onDone: (Bool) -> Void) {
        guard gen == pairingGeneration else {
            session.stopSession(sendNotice: false)
            return
        }
        do {
            try trustedStore.saveTrustedHost(trusted)
        reloadTrustedHosts()
            connectionState = .connected
            activeHostName = trusted.name
            connectionError = nil
            resetAutoReconnectBudget()
            onDone(true)
        } catch {
            session.stopSession(sendNotice: false)
            connectionState = .disconnected
            activeHostName = nil
            connectionError = error.localizedDescription
            onDone(false)
        }
    }

    private func failPairing(gen: Int, error: Error, onDone: (Bool) -> Void) {
        guard gen == pairingGeneration else { return }
        connectionState = .disconnected
        activeHostName = nil
        if !(error is CancellationError) {
            connectionError = error.localizedDescription
        }
        onDone(false)
    }

    public func cancelPairing() {
        pairingGeneration += 1
        pairingTask?.cancel()
        pairingTask = nil
        session.cancelHandshake()
        if connectionState == .connecting {
            connectionState = .disconnected
            activeHostName = nil
        }
    }

    public func connect(to host: DiscoveredHost) {
        connectionError = nil
        guard let trusted = trustedHost(for: host) else {
            connectionError = trustedStore.storageError
                ?? "Not paired with \(host.name). Pair using QR code or PIN first."
            return
        }
        connectionState = .connecting
        activeHostName = host.name
        connectTask?.cancel()
        connectTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await session.reconnectAndStartSession(host: host, trusted: trusted)
                if Task.isCancelled {
                    self.session.stopSession(sendNotice: false)
                    return
                }
                self.connectionState = .connected
                self.activeHostName = host.name
                self.resetAutoReconnectBudget()
                self.sendComposedState(force: true)
            } catch {
                if Task.isCancelled { return }
                self.connectionState = .disconnected
                self.activeHostName = nil
                self.connectionError = error.localizedDescription
                self.scheduleAutoReconnectRetry()
            }
        }
    }

    public func disconnect() {
        autoReconnectTask?.cancel()
        autoReconnectTask = nil
        connectTask?.cancel()
        connectTask = nil
        cancelPairing()
        macroEngine.stopAll()
        resetInputState(sendZero: false)
        session.stopSession(sendNotice: true)
        connectionState = .disconnected
        activeHostName = nil
        peerVersionNotice = nil
        latencyMs = 0
    }

    private func handleRemoteDisconnect(_ reason: String) {
        connectionState = .disconnected
        activeHostName = nil
        peerVersionNotice = nil
        resetInputState(sendZero: false)
        connectionError = reason
        scheduleAutoReconnectRetry()
    }

    private func handleHostVersion(_ hostVersion: String) {
        guard let cmp = Self.compareVersions(appVersion, hostVersion) else { return }
        if cmp < 0 {
            peerVersionNotice = PeerVersionNotice(
                localVersion: appVersion, peerVersion: hostVersion, localIsOlder: true
            )
        } else if cmp > 0 {
            peerVersionNotice = PeerVersionNotice(
                localVersion: appVersion, peerVersion: hostVersion, localIsOlder: false
            )
        } else {
            peerVersionNotice = nil
        }
    }

    public func dismissPeerVersionNotice() {
        peerVersionNotice = nil
    }

    public nonisolated static func compareVersions(_ a: String, _ b: String) -> Int? {
        func tuple(_ version: String) -> [Int]? {
            let cleaned = version.trimmingCharacters(in: .whitespaces)
                .drop(while: { $0 == "v" || $0 == "V" })
            let parts = cleaned.split(separator: ".")
            guard !parts.isEmpty else { return nil }
            var values: [Int] = []
            for part in parts {
                let digits = part.prefix(while: { $0.isNumber })
                guard !digits.isEmpty, let value = Int(digits) else { return nil }
                values.append(value)
            }
            return values
        }
        guard let va = tuple(a), let vb = tuple(b) else { return nil }
        for i in 0..<max(va.count, vb.count) {
            let x = i < va.count ? va[i] : 0
            let y = i < vb.count ? vb[i] : 0
            if x > y { return 1 }
            if x < y { return -1 }
        }
        return 0
    }

    // MARK: - Auto-reconnect

    private func resetAutoReconnectBudget() {
        autoReconnectAttempts = 0
        autoReconnectNextAt = .distantPast
        autoReconnectTask?.cancel()
        autoReconnectTask = nil
    }

    private func scheduleAutoReconnectRetry() {
        guard settings.autoReconnect, autoReconnectAttempts < 6 else { return }
        let wait = max(5, autoReconnectNextAt.timeIntervalSinceNow)
        autoReconnectTask?.cancel()
        autoReconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            if Task.isCancelled { return }
            self?.attemptAutoReconnect()
        }
    }

    public func attemptAutoReconnect() {
        guard settings.autoReconnect, connectionState == .disconnected else { return }
        let hostSet = Set(discovery.hosts.map { "\($0.address):\($0.port)" })
        if hostSet != autoReconnectHostSet {
            autoReconnectHostSet = hostSet
            autoReconnectAttempts = 0
            autoReconnectNextAt = .distantPast
        }
        let discovered = discovery.hosts.first(where: { trustedHost(for: $0) != nil })
        let direct: DiscoveredHost? = discovered == nil
            ? trustedHosts.first.map {
                DiscoveredHost(name: $0.name, address: $0.address, port: $0.port)
            }
            : nil
        guard let match = discovered ?? direct else {
            return
        }
        let now = Date()
        guard autoReconnectAttempts < 6 else { return }
        if now < autoReconnectNextAt {
            scheduleAutoReconnectRetry()
            return
        }
        autoReconnectAttempts += 1
        let delay = min(5.0 * pow(2.0, Double(autoReconnectAttempts - 1)), 300)
        autoReconnectNextAt = now.addingTimeInterval(delay)
        connect(to: match)
    }

    // MARK: - Input composition

    public func setTouchButtonsMask(_ mask: UInt32) {
        touchButtonsMask = mask
        macroEngine.recordInputSample(buttonMask: mask | dpadMask)
        sendComposedState()
    }

    public func setDpadMask(_ mask: UInt32) {
        dpadMask = mask
        macroEngine.recordInputSample(buttonMask: touchButtonsMask | mask)
        sendComposedState()
    }

    public func setSticks(left: (x: Int16, y: Int16), right: (x: Int16, y: Int16)) {
        let s = settings
        leftStick = ControllerLayoutEngine.applyRadialDeadZone(
            x: Double(left.x) / 32767, y: Double(left.y) / 32767,
            deadZone: profile.deadZone, sensitivity: s.stickSensitivity
        )
        rightStick = ControllerLayoutEngine.applyRadialDeadZone(
            x: Double(right.x) / 32767, y: Double(right.y) / 32767,
            deadZone: profile.deadZone, sensitivity: s.stickSensitivity
        )
        sendComposedState()
    }

    public func resetInputState(sendZero: Bool) {
        touchButtonsMask = 0
        dpadMask = 0
        leftStick = (0, 0)
        rightStick = (0, 0)
        physicalState = GamepadState()
        if sendZero {
            sendComposedState(force: true)
        } else {
            lastSentState = nil
        }
    }

    private func sendComposedState(force: Bool = false) {
        guard connectionState == .connected else { return }
        let liveMask = touchButtonsMask | dpadMask | physicalState.buttons
        let buttons = macroEngine.composeEffectiveMask(liveMask: liveMask)
        let usePhysicalLeft = physicalState.leftStickX != 0 || physicalState.leftStickY != 0
        let usePhysicalRight = physicalState.rightStickX != 0 || physicalState.rightStickY != 0
        let state = GamepadState(
            buttons: buttons,
            leftStickX: usePhysicalLeft ? physicalState.leftStickX : leftStick.x,
            leftStickY: usePhysicalLeft ? physicalState.leftStickY : leftStick.y,
            rightStickX: usePhysicalRight ? physicalState.rightStickX : rightStick.x,
            rightStickY: usePhysicalRight ? physicalState.rightStickY : rightStick.y,
            leftTrigger: physicalState.leftTrigger,
            rightTrigger: physicalState.rightTrigger
        )
        if force || state != lastSentState {
            lastSentState = state
            session.sendGamepad(state)
        }
    }

    public func sendTouch(_ touch: TouchEventPayload) {
        guard connectionState == .connected else { return }
        session.sendTouch(touch)
    }

    public func sendMouseMove(dx: Int16, dy: Int16) {
        guard connectionState == .connected else { return }
        session.sendMouse(MouseEventPayload(
            action: MouseEventPayload.actionMove, button: MouseEventPayload.buttonLeft,
            dx: dx, dy: dy, scrollX: 0, scrollY: 0
        ))
    }

    public func sendMouseClick(button: UInt8 = MouseEventPayload.buttonLeft) {
        guard connectionState == .connected else { return }
        session.sendMouse(MouseEventPayload(
            action: MouseEventPayload.actionClick, button: button,
            dx: 0, dy: 0, scrollX: 0, scrollY: 0
        ))
    }

    public func sendMouseScroll(dx: Int16, dy: Int16) {
        guard connectionState == .connected else { return }
        session.sendMouse(MouseEventPayload(
            action: MouseEventPayload.actionScroll, button: MouseEventPayload.buttonLeft,
            dx: 0, dy: 0, scrollX: dx, scrollY: dy
        ))
    }

    @discardableResult
    public func sendClipboard(_ text: String) -> Bool {
        guard settings.clipboardSyncEnabled, connectionState == .connected else { return false }
        return session.sendClipboard(text)
    }

    // MARK: - Haptics

    public enum HapticKind {
        case face, trigger, dpad
    }

    public func triggerHaptic(_ kind: HapticKind = .face) {
        let s = settings
        guard !s.vibrationDisabled, profile.hapticsEnabled, s.hapticStrength > 0.01 else {
            return
        }
        let style: UIImpactFeedbackGenerator.FeedbackStyle
        switch kind {
        case .face:
            style = s.hapticStrength >= 0.45 ? .medium : .light
        case .trigger:
            style = .heavy
        case .dpad:
            style = .light
        }
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred(intensity: CGFloat(min(1, max(0, s.hapticStrength))))
    }

    // MARK: - Layout, presets, game profiles

    private func saveProfile() {
        if let data = try? JSONEncoder().encode(profile) {
            defaults.set(data, forKey: profileKey)
        }
    }

    public func setConsoleLayout(_ type: ConsoleLayoutType) {
        profile.consoleType = type
        profile.placements = ControllerLayoutEngine.defaultPlacements(type: type)
        saveProfile()
    }

    public func setLeftHanded(_ enabled: Bool) {
        profile.leftHanded = enabled
        saveProfile()
    }

    public func setMirrored(_ enabled: Bool) {
        profile.mirrored = enabled
        saveProfile()
    }

    public func setDeadZone(_ value: Double) {
        profile.deadZone = min(0.35, max(0, value))
        physicalController.deadZone = profile.deadZone
        settingsStore.update { $0.stickDeadzone = profile.deadZone }
        saveProfile()
    }

    public func moveControlPlacement(id: ControlElementId, xNorm: Double, yNorm: Double) {
        guard let index = profile.placements.firstIndex(where: { $0.id == id }) else { return }
        profile.placements[index].xNorm = min(0.95, max(0.05, xNorm))
        profile.placements[index].yNorm = min(0.95, max(0.05, yNorm))
        saveProfile()
    }

    public func updateControlScaleAndOpacity(id: ControlElementId, scale: Double, opacity: Double) {
        guard let index = profile.placements.firstIndex(where: { $0.id == id }) else { return }
        profile.placements[index].scale = min(1.6, max(0.5, scale))
        profile.placements[index].opacity = min(1, max(0.2, opacity))
        saveProfile()
    }

    public func resetLayout() {
        profile.placements = ControllerLayoutEngine.defaultPlacements(type: profile.consoleType)
        saveProfile()
    }

    public func savePreset(rawName: String) {
        let name = String(rawName.trimmingCharacters(in: .whitespaces).prefix(32))
        let finalName = name.isEmpty ? "Preset \(savedPresets.count + 1)" : name
        let preset = LayoutPreset(
            name: finalName,
            consoleType: profile.consoleType,
            leftHanded: profile.leftHanded,
            mirrored: profile.mirrored,
            deadZone: profile.deadZone,
            stickSensitivity: settings.stickSensitivity,
            remoteTheme: settings.remoteTheme,
            placements: profile.placements
        )
        savedPresets.removeAll { $0.name.caseInsensitiveCompare(finalName) == .orderedSame }
        savedPresets.append(preset)
        persistPresets()
    }

    public func applyPreset(name: String) {
        guard let preset = savedPresets.first(where: { $0.name == name }) else { return }
        var seen: Set<ControlElementId> = []
        profile = ControllerProfileConfig(
            consoleType: preset.consoleType,
            leftHanded: preset.leftHanded,
            mirrored: preset.mirrored,
            deadZone: preset.deadZone,
            hapticsEnabled: profile.hapticsEnabled,
            placements: preset.placements.filter { seen.insert($0.id).inserted }
        )
        physicalController.deadZone = preset.deadZone
        saveProfile()
        settingsStore.update {
            $0.stickSensitivity = preset.stickSensitivity
            $0.remoteTheme = preset.remoteTheme
        }
    }

    public func deletePreset(name: String) {
        savedPresets.removeAll { $0.name == name }
        persistPresets()
    }

    private func persistPresets() {
        if let data = try? JSONEncoder().encode(savedPresets) {
            defaults.set(data, forKey: presetsKey)
        }
    }

    public func selectGameProfile(_ gameProfile: GameProfile?) {
        activeGameProfile = gameProfile
        if let gameProfile {
            defaults.set(gameProfile.id, forKey: gameProfileKey)
            if gameProfile.consoleType != profile.consoleType {
                setConsoleLayout(gameProfile.consoleType)
            }
        } else {
            defaults.removeObject(forKey: gameProfileKey)
        }
    }

    public func selectGame(title: String) {
        if let detected = GameProfileCatalog.detect(forGameTitle: title) {
            selectGameProfile(detected)
        }
    }

    public func triggerShortcut(_ shortcut: GameShortcut) {
        let steps = activeGameProfile?.shortcuts[shortcut] ?? []
        macroEngine.playSteps(steps, loop: false)
    }

    // MARK: - Settings passthrough

    public func updateSettings(_ transform: (inout AppSettings) -> Void) {
        settingsStore.update(transform)
        if !settings.autoReconnect {
            autoReconnectTask?.cancel()
            autoReconnectTask = nil
        }
    }
}

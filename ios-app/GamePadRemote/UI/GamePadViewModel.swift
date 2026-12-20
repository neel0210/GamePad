import Combine
import Foundation
import SwiftUI
import UIKit

public enum ConnectionState: String, Sendable {
    case disconnected
    case connecting
    case reconnecting
    case connected
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var vibrationDisabled: Bool = false
    public var hapticStrength: Double = 0.7
    public var keepScreenOn: Bool = true
    public var showFpsBadge: Bool = false
    public var autoReconnect: Bool = true
    public var clipboardSyncEnabled: Bool = false
    public var stickDeadzone: Double = 0.10
    public var stickSensitivity: Double = 1.0
}

public struct PeerVersionNotice: Equatable, Identifiable {
    public let id = UUID()
    public let localVersion: String
    public let peerVersion: String
    public let localIsOlder: Bool
}

@MainActor
public final class OrientationCoordinator: ObservableObject {
    public static let shared = OrientationCoordinator()
    @Published public var lockLandscape = false {
        didSet {
            guard oldValue != lockLandscape else { return }
            applyOrientationUpdate()
        }
    }

    public func supportedMask() -> UIInterfaceOrientationMask {
        if lockLandscape {
            return .landscape
        }
        if UIDevice.current.userInterfaceIdiom == .pad {
            return .all
        }
        return [.portrait, .landscapeLeft, .landscapeRight]
    }

    private func applyOrientationUpdate() {
        guard let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene else {
            return
        }
        if #available(iOS 16.0, *) {
            scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            let preferred: UIInterfaceOrientationMask = lockLandscape ? .landscapeRight : (UIDevice.current.userInterfaceIdiom == .pad ? supportedMask() : .portrait)
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: preferred)) { _ in }
        }
    }
}

public final class GamePadAppDelegate: NSObject, UIApplicationDelegate {
    public func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationCoordinator.shared.supportedMask()
    }
}

@MainActor
public final class GamePadViewModel: ObservableObject {
    private static let settingsKey = "gamepad.ios.settings.v1"
    private static let profileKey = "gamepad.ios.profile.v2"
    private static let presetsKey = "gamepad.ios.presets.v1"

    public let discovery = HostDiscoveryManager()
    public let sessionClient = RemoteSessionClient()
    public let macroEngine = MacroEngine()
    private let trustedStore = TrustedHostStore()
    private var cancellables = Set<AnyCancellable>()
    private var autoReconnectAttempted = false

    @Published public private(set) var hosts: [DiscoveredHost] = []
    @Published public private(set) var localWifiIp: String?
    @Published public private(set) var isScanningHosts = false
    @Published public private(set) var trustedHosts: [TrustedHost] = []
    @Published public private(set) var connectionState: ConnectionState = .disconnected
    @Published public private(set) var activeHostName: String?
    @Published public private(set) var connectionError: String?
    @Published public private(set) var wifiRttMs: Double = 0
    @Published public private(set) var hostAlive = true
    @Published public private(set) var liveFps: Int = 60
    @Published public var peerVersionNotice: PeerVersionNotice?

    @Published public var settings: AppSettings {
        didSet { saveSettings() }
    }

    @Published public var controllerProfile: ControllerProfileConfig {
        didSet { saveProfile() }
    }

    @Published public private(set) var savedPresets: [SavedLayoutPreset] = []
    @Published public var activeGameProfile: GameProfile? = GameProfileCatalog.allProfiles.first

    // Last sent state for clean diffing
    private var lastButtons: UInt32 = 0
    private var lastLx: Int16 = 0
    private var lastLy: Int16 = 0
    private var lastRx: Int16 = 0
    private var lastRy: Int16 = 0
    private var lastHostPongTime: Date?
    private var healthTimer: Timer?

    public var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    public var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.03"
    }

    public init() {
        let isPadDevice = UIDevice.current.userInterfaceIdiom == .pad
        self.settings = Self.loadSettings()
        self.controllerProfile = Self.loadProfile(isPad: isPadDevice)
        self.savedPresets = Self.loadPresets()
        self.trustedHosts = trustedStore.loadAll()

        sessionClient.localAppVersion = appVersion
        sessionClient.onRttSample = { [weak self] rtt in
            guard let self else { return }
            self.wifiRttMs = rtt
            self.hostAlive = true
            self.lastHostPongTime = Date()
        }
        sessionClient.onHostDisconnected = { [weak self] msg in
            guard let self else { return }
            self.connectionState = .disconnected
            self.hostAlive = false
            self.connectionError = msg
        }
        sessionClient.onHostVersionReceived = { [weak self] peerVer in
            guard let self else { return }
            self.evaluatePeerVersion(peerVer)
        }

        discovery.$hosts.receive(on: DispatchQueue.main).assign(to: &$hosts)
        discovery.$localWifiIp.receive(on: DispatchQueue.main).assign(to: &$localWifiIp)
        discovery.$isScanning.receive(on: DispatchQueue.main).assign(to: &$isScanningHosts)

        HapticManager.prepare()

        healthTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkLinkHealth()
            }
        }
    }

    deinit {
        healthTimer?.invalidate()
    }

    public func startDiscovery() {
        discovery.startDiscovery()
    }

    public func stopDiscovery() {
        discovery.stopDiscovery()
    }

    public func refreshWifiDevices() {
        discovery.scanWifiSubnet()
    }

    public func clearConnectionError() {
        connectionError = nil
    }

    public func dismissPeerVersionNotice() {
        peerVersionNotice = nil
    }

    public func triggerHaptic() {
        HapticManager.trigger(disabled: settings.vibrationDisabled, strength: settings.hapticStrength)
    }

    public func updateLiveFps(_ fps: Int) {
        liveFps = max(1, fps)
    }

    // MARK: - Pairing & Connection

    public func pairWithPin(address: String, port: UInt16, pin: String, hostName: String) async -> Result<TrustedHost, Error> {
        connectionState = .connecting
        connectionError = nil
        do {
            let trusted = try await sessionClient.pairWithPin(address: address, port: port, pin: pin, hostName: hostName)
            finishSuccessfulPair(trusted)
            return .success(trusted)
        } catch {
            connectionState = .disconnected
            connectionError = error.localizedDescription
            return .failure(error)
        }
    }

    public func pairWithQr(_ payload: QrPairingPayload) async -> Result<TrustedHost, Error> {
        connectionState = .connecting
        connectionError = nil
        do {
            let trusted = try await sessionClient.pairWithQrSecret(
                address: payload.host,
                port: payload.port,
                secretHex: payload.secretHex,
                hostName: payload.name
            )
            finishSuccessfulPair(trusted)
            return .success(trusted)
        } catch {
            connectionState = .disconnected
            connectionError = error.localizedDescription
            return .failure(error)
        }
    }

    public func cancelPairing() {
        sessionClient.cancelHandshake()
        if connectionState == .connecting || connectionState == .reconnecting {
            connectionState = .disconnected
        }
    }

    public func connect(to host: DiscoveredHost) {
        guard let trusted = trustedHosts.first(where: { $0.id == host.id }) ?? trustedHosts.first(where: { $0.address == host.address && $0.port == host.port }) else {
            return
        }
        connectionState = .connecting
        connectionError = nil
        activeHostName = trusted.name
        Task {
            do {
                try await sessionClient.reconnect(to: host, trusted: trusted)
                var updated = trusted
                updated.address = host.address
                updated.port = host.port
                updated.lastConnectedMs = Int64(Date().timeIntervalSince1970 * 1000)
                trustedStore.upsert(updated)
                self.trustedHosts = trustedStore.loadAll()
                self.activeHostName = updated.name
                self.connectionState = .connected
                self.hostAlive = true
                self.lastHostPongTime = Date()
            } catch {
                self.connectionState = .disconnected
                self.hostAlive = false
                self.connectionError = error.localizedDescription
            }
        }
    }

    public func attemptAutoReconnect() {
        guard settings.autoReconnect,
              !autoReconnectAttempted,
              connectionState == .disconnected,
              let primary = trustedHosts.first else { return }
        autoReconnectAttempted = true
        let target = hosts.first(where: { $0.address == primary.address && $0.port == primary.port })
            ?? DiscoveredHost(id: primary.id, name: primary.name, address: primary.address, port: primary.port)
        connect(to: target)
    }

    public func disconnect() {
        sessionClient.cancelHandshake()
        sessionClient.stopSession(sendNotice: true)
        connectionState = .disconnected
        hostAlive = false
        lastButtons = 0
        lastLx = 0
        lastLy = 0
        lastRx = 0
        lastRy = 0
    }

    public func forgetTrustedHost(_ id: String) {
        if activeHostName != nil {
            disconnect()
        }
        trustedStore.remove(hostId: id)
        trustedHosts = trustedStore.loadAll()
        if trustedHosts.isEmpty {
            activeHostName = nil
        }
    }

    public func sendClipboard(_ text: String) {
        guard settings.clipboardSyncEnabled else { return }
        sessionClient.sendClipboard(text)
    }

    private func finishSuccessfulPair(_ trusted: TrustedHost) {
        trustedStore.upsert(trusted)
        trustedHosts = trustedStore.loadAll()
        activeHostName = trusted.name
        connectionState = .connected
        hostAlive = true
        lastHostPongTime = Date()
        connectionError = nil
        triggerHaptic()
    }

    private func checkLinkHealth() {
        guard connectionState == .connected else { return }
        if let lastPong = lastHostPongTime, Date().timeIntervalSince(lastPong) > 6.5 {
            hostAlive = false
        }
    }

    private func evaluatePeerVersion(_ peerVer: String) {
        let local = appVersion
        guard let cmp = compareVersions(local, peerVer), cmp != 0 else { return }
        peerVersionNotice = PeerVersionNotice(
            localVersion: local,
            peerVersion: peerVer,
            localIsOlder: cmp < 0
        )
    }

    private func compareVersions(_ a: String, _ b: String) -> Int? {
        let pa = a.split(separator: ".").compactMap { Int($0) }
        let pb = b.split(separator: ".").compactMap { Int($0) }
        guard !pa.isEmpty, !pb.isEmpty else { return nil }
        for i in 0..<max(pa.count, pb.count) {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va != vb { return va < vb ? -1 : 1 }
        }
        return 0
    }

    // MARK: - Input Dispatch

    public func sendButtonMask(_ mask: UInt32) {
        lastButtons = mask
        pushGamepadState()
    }

    public func sendStickAxes(lx: Int16, ly: Int16, rx: Int16, ry: Int16) {
        lastLx = lx
        lastLy = ly
        lastRx = rx
        lastRy = ry
        pushGamepadState()
    }

    public func sendNdsTouch(_ touch: TouchEventPayload) {
        sessionClient.sendNdsTouch(touch)
    }

    private func pushGamepadState() {
        let state = GamepadState(
            buttons: lastButtons,
            leftStickX: lastLx,
            leftStickY: lastLy,
            rightStickX: lastRx,
            rightStickY: lastRy
        )
        sessionClient.sendGamepad(state)
    }

    // MARK: - Layout & Presets

    public func setConsoleLayout(_ type: ConsoleLayoutType) {
        var next = controllerProfile
        next.consoleType = type
        next.placements = ControllerLayoutEngine.defaultPlacements(for: type, portrait: false, isPad: isPad)
        controllerProfile = next
    }

    public func moveControlPlacement(_ id: ControlElementId, xNorm: CGFloat, yNorm: CGFloat) {
        guard let idx = controllerProfile.placements.firstIndex(where: { $0.id == id }) else { return }
        var next = controllerProfile
        next.placements[idx].xNorm = max(0.05, min(0.95, xNorm))
        next.placements[idx].yNorm = max(0.05, min(0.95, yNorm))
        controllerProfile = next
    }

    public func updateControlScaleAndOpacity(_ id: ControlElementId, scale: CGFloat, opacity: CGFloat) {
        guard let idx = controllerProfile.placements.firstIndex(where: { $0.id == id }) else { return }
        var next = controllerProfile
        next.placements[idx].scale = max(0.6, min(1.6, scale))
        next.placements[idx].opacity = max(0.2, min(1.0, opacity))
        controllerProfile = next
    }

    public func resetLayout() {
        var next = controllerProfile
        next.placements = ControllerLayoutEngine.defaultPlacements(for: next.consoleType, portrait: false, isPad: isPad)
        controllerProfile = next
    }

    public func savePreset(name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let preset = SavedLayoutPreset(
            id: UUID().uuidString,
            name: String(clean.prefix(32)),
            consoleType: controllerProfile.consoleType,
            placements: controllerProfile.placements
        )
        savedPresets.insert(preset, at: 0)
        Self.savePresets(savedPresets)
    }

    public func applyPreset(_ preset: SavedLayoutPreset) {
        var next = controllerProfile
        next.consoleType = preset.consoleType
        next.placements = preset.placements
        controllerProfile = next
    }

    public func deletePreset(_ id: String) {
        savedPresets.removeAll { $0.id == id }
        Self.savePresets(savedPresets)
    }

    public func selectGameProfile(_ profile: GameProfile) {
        activeGameProfile = profile
        if controllerProfile.consoleType != profile.consoleType {
            setConsoleLayout(profile.consoleType)
        }
    }

    // MARK: - Persistence

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.settingsKey)
        }
    }

    private func saveProfile() {
        if let data = try? JSONEncoder().encode(controllerProfile) {
            UserDefaults.standard.set(data, forKey: Self.profileKey)
        }
    }

    private static func loadSettings() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: settingsKey),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    private static func loadProfile(isPad: Bool) -> ControllerProfileConfig {
        guard let data = UserDefaults.standard.data(forKey: profileKey),
              let decoded = try? JSONDecoder().decode(ControllerProfileConfig.self, from: data),
              !decoded.placements.isEmpty else {
            return ControllerProfileConfig(
                consoleType: .switch,
                placements: ControllerLayoutEngine.defaultPlacements(for: .switch, portrait: false, isPad: isPad)
            )
        }
        return decoded
    }

    private static func savePresets(_ presets: [SavedLayoutPreset]) {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: presetsKey)
        }
    }

    private static func loadPresets() -> [SavedLayoutPreset] {
        guard let data = UserDefaults.standard.data(forKey: presetsKey),
              let decoded = try? JSONDecoder().decode([SavedLayoutPreset].self, from: data) else {
            return []
        }
        return decoded
    }
}

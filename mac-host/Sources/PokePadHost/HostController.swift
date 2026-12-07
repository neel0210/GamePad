import AppKit
import Carbon.HIToolbox
import CoreMedia
import Foundation

@available(macOS 13.0, *)
public final class HostController: ObservableObject, ScreenCaptureDelegate {
    @Published public private(set) var isRunning = false
    @Published public private(set) var isRemoteControlActive = false
    @Published public private(set) var connectedDeviceId: String?
    @Published public private(set) var connectedDeviceName: String?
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

    public let advertiser = HostDiscoveryAdvertiser()
    public let captureService = ScreenCaptureService()
    public let videoEncoder = VideoToolboxEncoder()
    public let audioEncoder = OpusAudioEncoder()
    public let inputInjector = InputInjector()
    public let permissions = PermissionsManager()
    public let powerLogin = PowerAndLoginManager()
    public let emulatorLauncher = EmulatorLauncher()
    public let trustedStore = TrustedDeviceStore()

    private var hotkeyMonitor: Any?

    public init() {
        captureService.delegate = self
        refreshPairedDevices()
        installEmergencyHotkey()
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
            self.connectedDeviceId = deviceId
            self.connectedDeviceName = deviceName
            self.isRemoteControlActive = true
        }
        HostLogger.shared.log("Authenticated session started for \(deviceName)")
        return true
    }

    public func revokeDevice(id: String) {
        trustedStore.revokeDevice(id: id)
        refreshPairedDevices()
        if connectedDeviceId == id {
            emergencyDisconnect()
        }
        HostLogger.shared.log("Revoked paired device \(id)")
    }

    public func disconnectSession() {
        inputInjector.isAuthenticatedSessionActive = false
        inputInjector.releaseAllKeys()
        DispatchQueue.main.async {
            self.isRemoteControlActive = false
            self.connectedDeviceId = nil
            self.connectedDeviceName = nil
            self.lastButtons = 0
        }
        HostLogger.shared.log("Session disconnected")
    }

    public func recordGamepadInput(_ state: GamepadState) {
        inputInjector.applyGamepadState(state)
        DispatchQueue.main.async {
            self.lastButtons = state.buttons
            self.packetCount &+= 1
        }
    }

    public func emergencyDisconnect() {
        inputInjector.isAuthenticatedSessionActive = false
        inputInjector.releaseAllKeys()
        DispatchQueue.main.async {
            self.isRemoteControlActive = false
            self.connectedDeviceId = nil
            self.connectedDeviceName = nil
        }
        stopHost()
        HostLogger.shared.log("EMERGENCY DISCONNECT triggered", level: .warn)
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
        if let hotkeyMonitor {
            NSEvent.removeMonitor(hotkeyMonitor)
        }
    }

    public func startHost() {
        Task {
            do {
                let w = resolution720p ? 1280 : 1920
                let h = resolution720p ? 720 : 1080
                await MainActor.run {
                    captureService.targetWidth = w
                    captureService.targetHeight = h
                }
                try videoEncoder.configure(width: w, height: h, fps: 60, bitrateBps: Int(bitrateMbps * 1_000_000))
                await captureService.refreshAvailableWindows()
                try await captureService.startCapture(audioEnabled: audioEnabled)
                advertiser.start()
                powerLogin.setConnected(true)
                await MainActor.run {
                    self.isRunning = true
                }
                HostLogger.shared.log("PokePad Host started (\(w)x\(h) @ 60fps)")
            } catch {
                HostLogger.shared.log("Failed to start host: \(error.localizedDescription)", level: .error)
            }
        }
    }

    public func stopHost() {
        Task {
            await captureService.stopCapture()
            videoEncoder.teardown()
            advertiser.stop()
            inputInjector.isAuthenticatedSessionActive = false
            inputInjector.releaseAllKeys()
            powerLogin.setConnected(false)
            await MainActor.run {
                self.isRunning = false
                self.connectedDeviceName = nil
            }
            HostLogger.shared.log("PokePad Host stopped")
        }
    }

    public func didCaptureVideoFrame(_ sampleBuffer: CMSampleBuffer) {
        videoEncoder.encode(sampleBuffer: sampleBuffer)
    }

    public func didCaptureAudioSample(_ sampleBuffer: CMSampleBuffer) {
        audioEncoder.encode(sampleBuffer: sampleBuffer)
    }
}

#if os(iOS)
import CoreMotion
import Darwin
import GameController
import UIKit
import GamePadCore

@MainActor
final class HapticsManager {
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let soft = UIImpactFeedbackGenerator(style: .soft)

    init() {
        light.prepare()
        medium.prepare()
        soft.prepare()
    }

    func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle, intensity: Double = 0.7) {
        let clamped = CGFloat(max(0.1, min(1.0, intensity)))
        switch style {
        case .light:
            light.impactOccurred(intensity: clamped)
            light.prepare()
        case .medium:
            medium.impactOccurred(intensity: clamped)
            medium.prepare()
        default:
            soft.impactOccurred(intensity: clamped)
            soft.prepare()
        }
    }
}

@MainActor
final class GyroAimController {
    private let motion = CMMotionManager()
    private var cachedOrientation: UIInterfaceOrientation = .landscapeRight
    private var lastOrientationCheck: CFAbsoluteTime = 0
    private var lastSampleTime: CFAbsoluteTime = 0
    private var smoothX: Double = 0
    private var smoothY: Double = 0
    private var biasX: Double = 0
    private var biasY: Double = 0
    private var lastRawX: Double = 0
    private var lastRawY: Double = 0
    private var mouseRemX: Double = 0
    private var mouseRemY: Double = 0

    var sensitivity: Double = 1.0
    var deadzoneRadPerSec: Double = 0.03
    var smoothing: Double = 0.35
    var invertX: Bool = false
    var invertY: Bool = false
    var activation: GyroActivation = .zl
    var target: GyroTarget = .rightStick
    var activeButtonsProvider: (() -> UInt32)?

    /// Emits `(stickX, stickY, mouseDx, mouseDy)`.
    var onOutput: ((Double, Double, Int16, Int16) -> Void)?

    var isGyroAvailable: Bool {
        motion.isGyroAvailable
    }

    func recenter() {
        biasX = lastRawX
        biasY = lastRawY
        smoothX = 0
        smoothY = 0
        mouseRemX = 0
        mouseRemY = 0
    }

    func start() {
        guard motion.isGyroAvailable, !motion.isGyroActive else { return }
        cachedOrientation = Self.currentInterfaceOrientation()
        lastOrientationCheck = CFAbsoluteTimeGetCurrent()
        lastSampleTime = lastOrientationCheck
        smoothX = 0
        smoothY = 0
        mouseRemX = 0
        mouseRemY = 0
        motion.gyroUpdateInterval = 1.0 / Double(min(100, DisplayRefreshRate.maxFramesPerSecond))
        motion.startGyroUpdates(to: .main) { [weak self] data, _ in
            guard let self, let rate = data?.rotationRate else { return }
            let now = CFAbsoluteTimeGetCurrent()
            let dt = max(0.001, min(0.05, now - self.lastSampleTime))
            self.lastSampleTime = now

            if now - self.lastOrientationCheck >= 0.5 {
                self.cachedOrientation = Self.currentInterfaceOrientation()
                self.lastOrientationCheck = now
            }

            let (rawYaw, rawPitch): (Double, Double)
            switch self.cachedOrientation {
            case .landscapeLeft:
                rawYaw = -rate.x
                rawPitch = -rate.y
            case .landscapeRight:
                rawYaw = rate.x
                rawPitch = rate.y
            case .portraitUpsideDown:
                rawYaw = rate.z
                rawPitch = rate.x
            default:
                rawYaw = -rate.z
                rawPitch = -rate.x
            }
            self.lastRawX = rawYaw
            self.lastRawY = rawPitch

            let activeButtons = self.activeButtonsProvider?() ?? 0
            let gateOpen: Bool
            switch self.activation {
            case .always:
                gateOpen = true
            case .zl:
                gateOpen = (activeButtons & ButtonMask.zl) != 0
            case .zr:
                gateOpen = (activeButtons & ButtonMask.zr) != 0
            }

            guard gateOpen else {
                if self.smoothX != 0 || self.smoothY != 0 {
                    self.smoothX = 0
                    self.smoothY = 0
                    self.onOutput?(0, 0, 0, 0)
                }
                return
            }

            var ax = rawYaw - self.biasX
            var ay = rawPitch - self.biasY
            if self.invertX { ax = -ax }
            if self.invertY { ay = -ay }

            let mag = hypot(ax, ay)
            if mag <= self.deadzoneRadPerSec {
                ax = 0
                ay = 0
            } else {
                let scale = (mag - self.deadzoneRadPerSec) / mag
                ax *= scale
                ay *= scale
            }

            let alpha = max(0.05, min(1.0, 1.0 - self.smoothing))
            self.smoothX += (ax - self.smoothX) * alpha
            self.smoothY += (ay - self.smoothY) * alpha

            switch self.target {
            case .rightStick:
                // Exact Android GyroMath.STICK_DEFLECTION_PER_RAD_PER_SEC = 0.40
                let rx = max(-1.0, min(1.0, self.smoothX * 0.40 * self.sensitivity))
                let ry = max(-1.0, min(1.0, self.smoothY * 0.40 * self.sensitivity))
                self.onOutput?(rx, ry, 0, 0)
            case .mouse:
                // Exact Android GyroMath.MOUSE_PIXELS_PER_RAD = 900
                let pxX = self.smoothX * dt * 900.0 * self.sensitivity + self.mouseRemX
                let pxY = self.smoothY * dt * 900.0 * self.sensitivity + self.mouseRemY
                let dx = max(-512, min(512, Int(pxX.rounded(.towardZero))))
                let dy = max(-512, min(512, Int(pxY.rounded(.towardZero))))
                self.mouseRemX = pxX - Double(dx)
                self.mouseRemY = pxY - Double(dy)
                self.onOutput?(0, 0, Int16(dx), Int16(dy))
            }
        }
    }

    func stop() {
        if motion.isGyroActive {
            motion.stopGyroUpdates()
        }
        smoothX = 0
        smoothY = 0
        mouseRemX = 0
        mouseRemY = 0
    }

    private static func currentInterfaceOrientation() -> UIInterfaceOrientation {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        return active?.interfaceOrientation ?? .landscapeRight
    }
}

/// Exact Android `MacroEngine`: turbo, toggle-hold, macro recording/playback/loop, and game shortcuts.
@MainActor
final class MacroEngine: ObservableObject {
    @Published private(set) var assistState = AssistState()

    private(set) var recordedSteps: [MacroStep] = []
    private var lastRecordedMask: UInt32 = 0
    private var lastRecordTime: CFAbsoluteTime = 0
    private var macroOverrideMask: UInt32 = 0
    private var playbackTask: Task<Void, Never>?
    private var turboTask: Task<Void, Never>?
    private var turboPhaseHigh = false
    private let storageKey = "gamepad_macro_assist_v1"

    var onMaskDirty: (() -> Void)?

    init() {
        loadPersisted()
    }

    func composeEffectiveMask(_ liveMask: UInt32) -> UInt32 {
        var mask = liveMask
        for held in assistState.heldButtons {
            mask |= held
        }
        if assistState.turboEnabled {
            for tb in assistState.turboButtons {
                if turboPhaseHigh {
                    mask |= tb
                } else {
                    mask &= ~tb
                }
            }
        }
        mask |= macroOverrideMask
        return mask
    }

    func toggleDashL3() {
        toggleHeldButton(ButtonMask.l3)
    }

    func toggleAutoRun() {
        toggleHeldButton(ButtonMask.b)
    }

    func toggleHeldButton(_ buttonMask: UInt32) {
        if assistState.heldButtons.contains(buttonMask) {
            assistState.heldButtons.remove(buttonMask)
        } else {
            assistState.heldButtons.insert(buttonMask)
        }
        onMaskDirty?()
    }

    func toggleTurbo() {
        assistState.turboEnabled.toggle()
        updateTurboLoop()
        onMaskDirty?()
    }

    func toggleTurboButton(_ buttonMask: UInt32) {
        if assistState.turboButtons.contains(buttonMask) {
            if assistState.turboButtons.count > 1 {
                assistState.turboButtons.remove(buttonMask)
            }
        } else {
            assistState.turboButtons.insert(buttonMask)
        }
        persist()
        onMaskDirty?()
    }

    func cycleTurboRate() {
        let presets = AssistState.turboRatePresetsHz
        let idx = presets.firstIndex(of: assistState.turboRateHz) ?? 1
        assistState.turboRateHz = presets[(idx + 1) % presets.count]
        persist()
        if assistState.turboEnabled {
            updateTurboLoop()
        }
    }

    func toggleMacroLoop() {
        assistState.macroLoop.toggle()
        persist()
    }

    func setMacroBind(_ buttonMask: UInt32) {
        assistState.macroBindMask = buttonMask
        persist()
    }

    func toggleFastForward() {
        assistState.fastForward.toggle()
        onMaskDirty?()
    }

    func startRecording() {
        stopPlayback()
        recordedSteps.removeAll()
        lastRecordedMask = 0
        lastRecordTime = CFAbsoluteTimeGetCurrent()
        assistState.isRecordingMacro = true
        assistState.recordedStepCount = 0
    }

    func stopRecording() {
        guard assistState.isRecordingMacro else { return }
        let now = CFAbsoluteTimeGetCurrent()
        if lastRecordedMask != 0 {
            let dur = Int(((now - lastRecordTime) * 1000.0).rounded())
            recordedSteps.append(MacroStep(buttonMask: lastRecordedMask, durationMs: max(16, dur)))
        }
        assistState.isRecordingMacro = false
        assistState.recordedStepCount = recordedSteps.count
        persist()
    }

    func recordInputSample(_ mask: UInt32) {
        guard assistState.isRecordingMacro else { return }
        guard mask != lastRecordedMask else { return }
        let now = CFAbsoluteTimeGetCurrent()
        let dur = Int(((now - lastRecordTime) * 1000.0).rounded())
        if !recordedSteps.isEmpty || lastRecordedMask != 0 {
            if recordedSteps.count < 512 {
                recordedSteps.append(MacroStep(buttonMask: lastRecordedMask, durationMs: max(16, dur)))
                assistState.recordedStepCount = recordedSteps.count
            }
        }
        lastRecordedMask = mask
        lastRecordTime = now
    }

    func loadRecordedSteps(_ steps: [MacroStep]) {
        stopPlayback()
        recordedSteps = Array(steps.prefix(512))
        assistState.recordedStepCount = recordedSteps.count
        persist()
    }

    func playRecorded() {
        guard !recordedSteps.isEmpty else { return }
        playSteps(recordedSteps, loop: assistState.macroLoop)
    }

    func playSteps(_ steps: [MacroStep], loop: Bool) {
        stopPlayback()
        guard !steps.isEmpty else { return }
        assistState.isPlayingMacro = true
        playbackTask = Task { @MainActor [weak self] in
            guard let self else { return }
            repeat {
                for step in steps {
                    if Task.isCancelled { break }
                    self.macroOverrideMask = step.buttonMask
                    self.onMaskDirty?()
                    try? await Task.sleep(nanoseconds: UInt64(max(16, step.durationMs)) * 1_000_000)
                }
            } while loop && !Task.isCancelled
            self.macroOverrideMask = 0
            self.assistState.isPlayingMacro = false
            self.onMaskDirty?()
        }
    }

    func stopPlayback() {
        playbackTask?.cancel()
        playbackTask = nil
        if macroOverrideMask != 0 || assistState.isPlayingMacro {
            macroOverrideMask = 0
            assistState.isPlayingMacro = false
            onMaskDirty?()
        }
    }

    func stopSessionAssists() {
        stopPlayback()
        turboTask?.cancel()
        turboTask = nil
        turboPhaseHigh = false
        assistState.turboEnabled = false
        assistState.heldButtons.removeAll()
        assistState.fastForward = false
        assistState.isRecordingMacro = false
    }

    private func updateTurboLoop() {
        turboTask?.cancel()
        turboTask = nil
        turboPhaseHigh = false
        guard assistState.turboEnabled else { return }
        let halfPeriodMs = max(16, Int((500.0 / Double(max(1, assistState.turboRateHz))).rounded()))
        turboTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.assistState.turboEnabled else { break }
                self.turboPhaseHigh.toggle()
                self.onMaskDirty?()
                try? await Task.sleep(nanoseconds: UInt64(halfPeriodMs) * 1_000_000)
            }
        }
    }

    private struct StoredAssist: Codable {
        let turboButtons: [UInt32]
        let turboRateHz: Int
        let macroLoop: Bool
        let macroBindMask: UInt32
        let steps: [MacroStep]
    }

    private func persist() {
        let payload = StoredAssist(
            turboButtons: Array(assistState.turboButtons),
            turboRateHz: assistState.turboRateHz,
            macroLoop: assistState.macroLoop,
            macroBindMask: assistState.macroBindMask,
            steps: recordedSteps
        )
        if let data = try? JSONEncoder().encode(payload) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private func loadPersisted() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode(StoredAssist.self, from: data) else {
            return
        }
        recordedSteps = Array(saved.steps.prefix(512))
        assistState.turboButtons = saved.turboButtons.isEmpty ? [ButtonMask.a] : Set(saved.turboButtons)
        assistState.turboRateHz = max(1, min(30, saved.turboRateHz))
        assistState.macroLoop = saved.macroLoop
        assistState.macroBindMask = saved.macroBindMask
        assistState.recordedStepCount = recordedSteps.count
    }
}

/// Detects the active display's maximum refresh rate (60 / 90 / 120 Hz) for ProMotion & high-Hz panels.
@MainActor
enum DisplayRefreshRate {
    static var maxFramesPerSecond: Int {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let detected = active?.screen.maximumFramesPerSecond ?? 60
        if detected >= 120 { return 120 }
        if detected >= 90 { return 90 }
        return max(60, detected)
    }

    @available(iOS 15.0, *)
    static var preferredRange: CAFrameRateRange {
        let maxHz = Float(maxFramesPerSecond)
        let minHz: Float = maxHz >= 90 ? 60 : maxHz
        return CAFrameRateRange(minimum: minHz, maximum: maxHz, preferred: maxHz)
    }
}

/// Measures live display frame rate using `CADisplayLink` (matches Android `Choreographer.FrameCallback`).
@MainActor
final class DisplayFpsTracker {
    private var link: CADisplayLink?
    private var frameCount = 0
    private var lastWindowTime: CFTimeInterval = 0
    private var appliedMaxHz = 0
    var onFps: ((Int) -> Void)?

    func start() {
        guard link == nil else {
            applyRefreshRateIfNeeded()
            return
        }
        frameCount = 0
        lastWindowTime = CACurrentMediaTime()
        let dl = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link = dl
        applyRefreshRateIfNeeded()
        onFps?(DisplayRefreshRate.maxFramesPerSecond)
        dl.add(to: .main, forMode: .common)
    }

    func stop() {
        link?.invalidate()
        link = nil
        appliedMaxHz = 0
    }

    private func applyRefreshRateIfNeeded() {
        guard let link else { return }
        let maxHz = DisplayRefreshRate.maxFramesPerSecond
        guard maxHz != appliedMaxHz else { return }
        appliedMaxHz = maxHz
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = DisplayRefreshRate.preferredRange
        } else {
            link.preferredFramesPerSecond = maxHz
        }
    }

    @objc private func tick(_ sender: CADisplayLink) {
        frameCount += 1
        let now = sender.timestamp
        let elapsed = now - lastWindowTime
        if elapsed >= 0.5 {
            applyRefreshRateIfNeeded()
            let fps = max(1, Int((Double(frameCount) / elapsed).rounded()))
            onFps?(fps)
            frameCount = 0
            lastWindowTime = now
        }
    }
}

/// Resolves the device's local Wi-Fi IPv4 address (`en0`) for the PIN chooser header.
enum LocalNetworkInfo {
    static func wifiIPAddress() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp, !isLoopback,
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: current.pointee.ifa_name)
                if name == "en0" {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        return String(cString: host)
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return nil
    }
}

/// Forwards connected MFi / Xbox / PlayStation Bluetooth & USB controllers on iPhone & iPad.
final class PhysicalControllerBridge {
    var onStateChanged: ((GamepadState) -> Void)?
    var onControllerChanged: ((String?) -> Void)?
    private var observers: [NSObjectProtocol] = []

    var connectedControllerName: String? {
        GCController.controllers()
            .first(where: { $0.extendedGamepad != nil })
            .map { $0.vendorName ?? "Game Controller" }
    }

    func start() {
        stop()
        let center = NotificationCenter.default
        let c1 = center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
            self?.attachAll()
        }
        let c2 = center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            self?.attachAll()
        }
        observers = [c1, c2]
        attachAll()
    }

    func stop() {
        for obs in observers {
            NotificationCenter.default.removeObserver(obs)
        }
        observers.removeAll()
        for controller in GCController.controllers() {
            controller.extendedGamepad?.valueChangedHandler = nil
        }
        onControllerChanged?(nil)
    }

    private func attachAll() {
        onControllerChanged?(connectedControllerName)
        for controller in GCController.controllers() {
            guard let pad = controller.extendedGamepad else { continue }
            pad.valueChangedHandler = { [weak self] gp, _ in
                var buttons: UInt32 = 0
                if gp.buttonA.isPressed { buttons |= ButtonMask.a }
                if gp.buttonB.isPressed { buttons |= ButtonMask.b }
                if gp.buttonX.isPressed { buttons |= ButtonMask.x }
                if gp.buttonY.isPressed { buttons |= ButtonMask.y }
                if gp.leftShoulder.isPressed { buttons |= ButtonMask.l }
                if gp.rightShoulder.isPressed { buttons |= ButtonMask.r }
                if gp.leftTrigger.value > 0.25 { buttons |= ButtonMask.zl }
                if gp.rightTrigger.value > 0.25 { buttons |= ButtonMask.zr }
                if gp.buttonMenu.isPressed { buttons |= ButtonMask.start }
                if gp.buttonOptions?.isPressed == true { buttons |= ButtonMask.select }
                if gp.buttonHome?.isPressed == true { buttons |= ButtonMask.home }
                if gp.dpad.up.isPressed { buttons |= ButtonMask.dpadUp }
                if gp.dpad.down.isPressed { buttons |= ButtonMask.dpadDown }
                if gp.dpad.left.isPressed { buttons |= ButtonMask.dpadLeft }
                if gp.dpad.right.isPressed { buttons |= ButtonMask.dpadRight }
                if gp.leftThumbstickButton?.isPressed == true { buttons |= ButtonMask.l3 }
                if gp.rightThumbstickButton?.isPressed == true { buttons |= ButtonMask.r3 }

                let state = GamepadState(
                    buttons: buttons,
                    leftStickX: ControllerLayoutEngine.toAxisInt16(Double(gp.leftThumbstick.xAxis.value)),
                    leftStickY: ControllerLayoutEngine.toAxisInt16(Double(-gp.leftThumbstick.yAxis.value)),
                    rightStickX: ControllerLayoutEngine.toAxisInt16(Double(gp.rightThumbstick.xAxis.value)),
                    rightStickY: ControllerLayoutEngine.toAxisInt16(Double(-gp.rightThumbstick.yAxis.value)),
                    leftTrigger: UInt8(min(255, max(0, Int(gp.leftTrigger.value * 255)))),
                    rightTrigger: UInt8(min(255, max(0, Int(gp.rightTrigger.value * 255))))
                )
                self?.onStateChanged?(state)
            }
        }
    }
}
#endif

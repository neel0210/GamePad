#if os(iOS)
import CoreMotion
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

    func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        switch style {
        case .light:
            light.impactOccurred()
            light.prepare()
        case .medium:
            medium.impactOccurred()
            medium.prepare()
        default:
            soft.impactOccurred()
            soft.prepare()
        }
    }
}

@MainActor
final class GyroAimController {
    private let motion = CMMotionManager()
    private var cachedOrientation: UIInterfaceOrientation = .landscapeRight
    private var lastOrientationCheck: CFAbsoluteTime = 0
    var onDelta: ((Double, Double) -> Void)?

    func start() {
        guard motion.isGyroAvailable, !motion.isGyroActive else { return }
        cachedOrientation = Self.currentInterfaceOrientation()
        lastOrientationCheck = CFAbsoluteTimeGetCurrent()
        motion.gyroUpdateInterval = 1.0 / 60.0
        motion.startGyroUpdates(to: .main) { [weak self] data, _ in
            guard let self, let rate = data?.rotationRate else { return }
            let now = CFAbsoluteTimeGetCurrent()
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
            let rx = max(-1.0, min(1.0, rawYaw * 0.25))
            let ry = max(-1.0, min(1.0, rawPitch * 0.25))
            self.onDelta?(rx, ry)
        }
    }

    func stop() {
        if motion.isGyroActive {
            motion.stopGyroUpdates()
        }
    }

    private static func currentInterfaceOrientation() -> UIInterfaceOrientation {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        return active?.interfaceOrientation ?? .landscapeRight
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

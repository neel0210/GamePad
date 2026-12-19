import Foundation
import GameController

/// Physical Bluetooth/USB controller support via the GameController
/// framework — the iOS counterpart of the Android `PhysicalControllerMapper`.
/// State changes are reported as a full `GamepadState` for the owner to
/// merge with touch input.
@MainActor
public final class PhysicalControllerManager: ObservableObject {
    @Published public private(set) var connectedControllerName: String?

    public var onStateChanged: ((GamepadState) -> Void)?
    public var deadZone: Double = 0.15

    private var observers: [NSObjectProtocol] = []
    private weak var activeController: GCController?

    public init() {}

    public func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .GCControllerDidConnect, object: nil, queue: .main
        ) { [weak self] note in
            guard let controller = note.object as? GCController else { return }
            Task { @MainActor in self?.attach(controller) }
        })
        observers.append(center.addObserver(
            forName: .GCControllerDidDisconnect, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.activeController?.extendedGamepad?.valueChangedHandler = nil
                self.activeController = nil
                self.onStateChanged?(GamepadState())
                if let next = GCController.controllers().first {
                    self.attach(next)
                } else {
                    self.connectedControllerName = nil
                }
            }
        })
        GCController.startWirelessControllerDiscovery(completionHandler: nil)
        if let controller = GCController.controllers().first {
            attach(controller)
        }
    }

    public func stop() {
        activeController?.extendedGamepad?.valueChangedHandler = nil
        activeController = nil
        connectedControllerName = nil
        onStateChanged?(GamepadState())
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
        GCController.stopWirelessControllerDiscovery()
    }

    private func attach(_ controller: GCController) {
        if let previous = activeController, previous !== controller {
            previous.extendedGamepad?.valueChangedHandler = nil
        }
        activeController = controller
        connectedControllerName = controller.vendorName ?? "Controller"
        guard let pad = controller.extendedGamepad else { return }
        pad.valueChangedHandler = { [weak self] pad, _ in
            Task { @MainActor in
                guard let self else { return }
                self.onStateChanged?(self.snapshot(from: pad))
            }
        }
        onStateChanged?(snapshot(from: pad))
    }

    private func snapshot(from pad: GCExtendedGamepad) -> GamepadState {
        var buttons: UInt32 = 0
        if pad.buttonA.isPressed { buttons |= ButtonMask.a }
        if pad.buttonB.isPressed { buttons |= ButtonMask.b }
        if pad.buttonX.isPressed { buttons |= ButtonMask.x }
        if pad.buttonY.isPressed { buttons |= ButtonMask.y }
        if pad.leftShoulder.isPressed { buttons |= ButtonMask.l }
        if pad.rightShoulder.isPressed { buttons |= ButtonMask.r }
        if pad.leftTrigger.isPressed { buttons |= ButtonMask.zl }
        if pad.rightTrigger.isPressed { buttons |= ButtonMask.zr }
        if pad.buttonMenu.isPressed { buttons |= ButtonMask.start }
        if pad.buttonOptions?.isPressed == true { buttons |= ButtonMask.select }
        if pad.buttonHome?.isPressed == true { buttons |= ButtonMask.home }
        if pad.dpad.up.isPressed { buttons |= ButtonMask.dpadUp }
        if pad.dpad.down.isPressed { buttons |= ButtonMask.dpadDown }
        if pad.dpad.left.isPressed { buttons |= ButtonMask.dpadLeft }
        if pad.dpad.right.isPressed { buttons |= ButtonMask.dpadRight }
        if pad.leftThumbstickButton?.isPressed == true { buttons |= ButtonMask.l3 }
        if pad.rightThumbstickButton?.isPressed == true { buttons |= ButtonMask.r3 }

        // GameController Y axes point up; the wire protocol (and Android)
        // use +Y down, so invert Y.
        let left = ControllerLayoutEngine.applyRadialDeadZone(
            x: Double(pad.leftThumbstick.xAxis.value),
            y: Double(-pad.leftThumbstick.yAxis.value),
            deadZone: deadZone
        )
        let right = ControllerLayoutEngine.applyRadialDeadZone(
            x: Double(pad.rightThumbstick.xAxis.value),
            y: Double(-pad.rightThumbstick.yAxis.value),
            deadZone: deadZone
        )
        return GamepadState(
            buttons: buttons,
            leftStickX: left.x,
            leftStickY: left.y,
            rightStickX: right.x,
            rightStickY: right.y,
            leftTrigger: UInt8(clamping: Int((pad.leftTrigger.value * 255).rounded())),
            rightTrigger: UInt8(clamping: Int((pad.rightTrigger.value * 255).rounded()))
        )
    }
}

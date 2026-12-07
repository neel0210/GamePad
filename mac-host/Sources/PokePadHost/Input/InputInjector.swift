import Carbon.HIToolbox
import ApplicationServices
import CoreGraphics
import Foundation

public struct KeyTransition: Equatable, Sendable {
    public let keyCode: UInt16
    public let isDown: Bool
}

public final class InputInjector {
    private let queue = DispatchQueue(label: "com.pokepad.host.input", qos: .userInteractive)
    private let eventSource = CGEventSource(stateID: .hidSystemState)
    private var previousButtons: UInt32 = 0
    private var warnedAccessibility = false

    public var isAuthenticatedSessionActive = false
    public var isInjectionEnabled = true
    public var activeProfile: KeyMapProfile = .defaultProfile(for: .nxplay)

    public init() {}

    /// Computes exact key transitions between previous and next button bitmasks.
    public func computeTransitions(from oldMask: UInt32, to newMask: UInt32) -> [KeyTransition] {
        let changed = oldMask ^ newMask
        guard changed != 0 else { return [] }
        var out: [KeyTransition] = []
        for button in GamepadButton.allCases {
            let mask = button.bitMask
            if (changed & mask) != 0, let keyCode = activeProfile.bindings[button.rawValue] {
                let isDown = (newMask & mask) != 0
                out.append(KeyTransition(keyCode: keyCode, isDown: isDown))
            }
        }
        return out
    }

    public func applyGamepadState(_ state: GamepadState) {
        guard isAuthenticatedSessionActive, isInjectionEnabled else {
            releaseAllKeys()
            return
        }
        queue.async { [weak self] in
            guard let self else { return }
            var effectiveButtons = state.buttons
            let stickThresh: Int16 = 8000
            if state.leftStickY < -stickThresh { effectiveButtons |= GamepadButton.dpadUp.bitMask }
            else if state.leftStickY > stickThresh { effectiveButtons |= GamepadButton.dpadDown.bitMask }
            if state.leftStickX < -stickThresh { effectiveButtons |= GamepadButton.dpadLeft.bitMask }
            else if state.leftStickX > stickThresh { effectiveButtons |= GamepadButton.dpadRight.bitMask }
            if state.leftTrigger > 64 { effectiveButtons |= GamepadButton.zl.bitMask }
            if state.rightTrigger > 64 { effectiveButtons |= GamepadButton.zr.bitMask }

            let transitions = self.computeTransitions(from: self.previousButtons, to: effectiveButtons)
            self.previousButtons = effectiveButtons
            for t in transitions {
                self.postKeyEvent(keyCode: CGKeyCode(t.keyCode), keyDown: t.isDown)
            }
        }
    }

    public func releaseAllKeys() {
        queue.async { [weak self] in
            guard let self else { return }
            let transitions = self.computeTransitions(from: self.previousButtons, to: 0)
            self.previousButtons = 0
            for t in transitions {
                self.postKeyEvent(keyCode: CGKeyCode(t.keyCode), keyDown: false)
            }
        }
    }

    public func postKeyEvent(keyCode: CGKeyCode, keyDown: Bool, flags: CGEventFlags = []) {
        guard isAuthenticatedSessionActive, isInjectionEnabled else { return }
        guard AXIsProcessTrusted() else {
            if !warnedAccessibility {
                warnedAccessibility = true
                HostLogger.shared.log("Accessibility permission required for key injection", level: .warn)
            }
            return
        }
        guard let ev = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: keyDown) else { return }
        var effectiveFlags = flags
        if (123...126).contains(keyCode) {
            effectiveFlags.insert(.maskSecondaryFn)
            effectiveFlags.insert(.maskNumericPad)
        } else if keyCode == UInt16(kVK_Shift) && keyDown {
            effectiveFlags.insert(.maskShift)
        }
        ev.flags = effectiveFlags
        ev.post(tap: .cghidEventTap)
    }

    public func tapTestKey() -> Bool {
        guard AXIsProcessTrusted() else {
            HostLogger.shared.log("Test key blocked — grant Accessibility in System Settings", level: .warn)
            return false
        }
        guard let keyCode = activeProfile.bindings[GamepadButton.a.rawValue] else { return false }
        let code = CGKeyCode(keyCode)
        if let down = CGEvent(keyboardEventSource: eventSource, virtualKey: code, keyDown: true) {
            down.flags = []
            down.post(tap: .cghidEventTap)
        }
        usleep(45_000)
        if let up = CGEvent(keyboardEventSource: eventSource, virtualKey: code, keyDown: false) {
            up.flags = []
            up.post(tap: .cghidEventTap)
        }
        return true
    }

    public func postMouseMove(dx: Int16, dy: Int16) {
        guard isAuthenticatedSessionActive, isInjectionEnabled, AXIsProcessTrusted() else { return }
        let current = CGEvent(source: eventSource)?.location ?? .zero
        var rawTarget = CGPoint(x: current.x + CGFloat(dx), y: current.y + CGFloat(dy))
        let clamped = clampToDisplays(rawTarget)
        rawTarget = clamped
        CGEvent(mouseEventSource: eventSource, mouseType: .mouseMoved, mouseCursorPosition: rawTarget, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    private func clampToDisplays(_ pt: CGPoint) -> CGPoint {
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)
        guard displayCount > 0 else {
            let bounds = CGDisplayBounds(CGMainDisplayID())
            return CGPoint(
                x: min(max(pt.x, bounds.minX), bounds.maxX - 1),
                y: min(max(pt.y, bounds.minY), bounds.maxY - 1)
            )
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &displays, &displayCount)
        let union = displays.prefix(Int(displayCount)).reduce(CGRect.null) { acc, id in
            acc.union(CGDisplayBounds(id))
        }
        guard !union.isNull else { return pt }
        return CGPoint(
            x: min(max(pt.x, union.minX), union.maxX - 1),
            y: min(max(pt.y, union.minY), union.maxY - 1)
        )
    }

    public func postMouseButton(button: UInt8, isDown: Bool) {
        guard isAuthenticatedSessionActive, isInjectionEnabled, AXIsProcessTrusted() else { return }
        let pos = CGEvent(source: eventSource)?.location ?? .zero
        let (type, btn): (CGEventType, CGMouseButton) = switch button {
        case 2: (isDown ? .rightMouseDown : .rightMouseUp, .right)
        case 3: (isDown ? .otherMouseDown : .otherMouseUp, .center)
        default: (isDown ? .leftMouseDown : .leftMouseUp, .left)
        }
        CGEvent(mouseEventSource: eventSource, mouseType: type, mouseCursorPosition: pos, mouseButton: btn)?
            .post(tap: .cghidEventTap)
    }

    public func postMouseEvent(action: UInt8, button: UInt8, dx: Int16, dy: Int16, scrollX: Int16 = 0, scrollY: Int16 = 0) {
        guard isAuthenticatedSessionActive, isInjectionEnabled, AXIsProcessTrusted() else { return }
        if dx != 0 || dy != 0 {
            postMouseMove(dx: dx, dy: dy)
        }
        switch action {
        case 1:
            postMouseButton(button: button, isDown: true)
        case 2:
            postMouseButton(button: button, isDown: false)
        case 3:
            postMouseButton(button: button, isDown: true)
            usleep(12_000)
            postMouseButton(button: button, isDown: false)
        case 4:
            if scrollX != 0 || scrollY != 0 {
                CGEvent(scrollWheelEvent2Source: eventSource, units: .pixel, wheelCount: 2, wheel1: Int32(scrollY), wheel2: Int32(scrollX), wheel3: 0)?
                    .post(tap: .cghidEventTap)
            }
        default:
            break
        }
    }
}

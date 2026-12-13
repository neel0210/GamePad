import Carbon.HIToolbox
import ApplicationServices
import CoreGraphics
import Foundation

public struct KeyTransition: Equatable, Sendable {
    public let keyCode: UInt16
    public let isDown: Bool
    public let shiftHeld: Bool

    public init(keyCode: UInt16, isDown: Bool, shiftHeld: Bool = false) {
        self.keyCode = keyCode
        self.isDown = isDown
        self.shiftHeld = shiftHeld
    }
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

    private static let lStickUpBit: UInt32 = 1 << 21
    private static let lStickDownBit: UInt32 = 1 << 22
    private static let lStickLeftBit: UInt32 = 1 << 23
    private static let lStickRightBit: UInt32 = 1 << 24
    private static let rStickUpBit: UInt32 = 1 << 25
    private static let rStickDownBit: UInt32 = 1 << 26
    private static let rStickLeftBit: UInt32 = 1 << 27
    private static let rStickRightBit: UInt32 = 1 << 28

    /// Computes exact key transitions between previous and next button/stick bitmasks.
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
        if activeProfile.emulator == .nxplay {
            let stickMap: [(Int, UInt32, UInt16, Bool)] = [
                (21, Self.lStickUpBit, UInt16(kVK_ANSI_W), false),
                (22, Self.lStickDownBit, UInt16(kVK_ANSI_S), false),
                (23, Self.lStickLeftBit, UInt16(kVK_ANSI_A), false),
                (24, Self.lStickRightBit, UInt16(kVK_ANSI_D), false),
                (25, Self.rStickUpBit, UInt16(kVK_UpArrow), true),
                (26, Self.rStickDownBit, UInt16(kVK_DownArrow), true),
                (27, Self.rStickLeftBit, UInt16(kVK_LeftArrow), true),
                (28, Self.rStickRightBit, UInt16(kVK_RightArrow), true),
            ]
            for (bindKey, bit, fallback, defaultShift) in stickMap where (changed & bit) != 0 {
                let code = activeProfile.bindings[bindKey] ?? fallback
                let useShift = activeProfile.bindings[bindKey] == nil ? defaultShift : false
                out.append(KeyTransition(keyCode: code, isDown: (newMask & bit) != 0, shiftHeld: useShift))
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
            if self.activeProfile.emulator == .nxplay {
                if state.leftStickY < -stickThresh { effectiveButtons |= Self.lStickUpBit }
                else if state.leftStickY > stickThresh { effectiveButtons |= Self.lStickDownBit }
                if state.leftStickX < -stickThresh { effectiveButtons |= Self.lStickLeftBit }
                else if state.leftStickX > stickThresh { effectiveButtons |= Self.lStickRightBit }

                if state.rightStickY < -stickThresh { effectiveButtons |= Self.rStickUpBit }
                else if state.rightStickY > stickThresh { effectiveButtons |= Self.rStickDownBit }
                if state.rightStickX < -stickThresh { effectiveButtons |= Self.rStickLeftBit }
                else if state.rightStickX > stickThresh { effectiveButtons |= Self.rStickRightBit }
            } else {
                if state.leftStickY < -stickThresh { effectiveButtons |= GamepadButton.dpadUp.bitMask }
                else if state.leftStickY > stickThresh { effectiveButtons |= GamepadButton.dpadDown.bitMask }
                if state.leftStickX < -stickThresh { effectiveButtons |= GamepadButton.dpadLeft.bitMask }
                else if state.leftStickX > stickThresh { effectiveButtons |= GamepadButton.dpadRight.bitMask }
            }
            if state.leftTrigger > 64 { effectiveButtons |= GamepadButton.zl.bitMask }
            if state.rightTrigger > 64 { effectiveButtons |= GamepadButton.zr.bitMask }

            let transitions = self.computeTransitions(from: self.previousButtons, to: effectiveButtons)
            self.previousButtons = effectiveButtons
            for t in transitions {
                let flags: CGEventFlags = t.shiftHeld ? [.maskShift] : []
                self.postKeyEvent(keyCode: CGKeyCode(t.keyCode), keyDown: t.isDown, flags: flags)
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

    private static func isAccessibilityTrustedNow() -> Bool {
        let noPrompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary
        return AXIsProcessTrustedWithOptions(noPrompt) || AXIsProcessTrusted()
    }

    public func postKeyEvent(keyCode: CGKeyCode, keyDown: Bool, flags: CGEventFlags = []) {
        guard isAuthenticatedSessionActive, isInjectionEnabled else { return }
        guard Self.isAccessibilityTrustedNow() else {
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
        guard Self.isAccessibilityTrustedNow() else {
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

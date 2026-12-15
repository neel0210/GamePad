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
    private let queue = DispatchQueue(label: "com.gamepad.host.input", qos: .userInteractive)
    private let stateLock = NSLock()
    private var eventSource = CGEventSource(stateID: .hidSystemState)
    private var previousButtons: UInt32 = 0
    private var warnedAccessibility = false
    private var cachedDisplayUnion: CGRect = .null
    private var cachedDisplayUnionAt: CFAbsoluteTime = 0

    private var _isAuthenticatedSessionActive = false
    private var _isInjectionEnabled = true
    private var _activeProfile: KeyMapProfile = .defaultProfile(for: .nxplay)
    private var _onInjectionBlocked: ((String) -> Void)?

    public var isAuthenticatedSessionActive: Bool {
        get { stateLock.withLock { _isAuthenticatedSessionActive } }
        set { stateLock.withLock { _isAuthenticatedSessionActive = newValue } }
    }
    public var isInjectionEnabled: Bool {
        get { stateLock.withLock { _isInjectionEnabled } }
        set { stateLock.withLock { _isInjectionEnabled = newValue } }
    }
    public var activeProfile: KeyMapProfile {
        get { stateLock.withLock { _activeProfile } }
        set { stateLock.withLock { _activeProfile = newValue } }
    }
    public var onInjectionBlocked: ((String) -> Void)? {
        get { stateLock.withLock { _onInjectionBlocked } }
        set { stateLock.withLock { _onInjectionBlocked = newValue } }
    }

    private static let noPromptOptions: CFDictionary = [
        kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false
    ] as CFDictionary

    public init() {}

    public func resetEventSource() {
        queue.async { [weak self] in
            self?.eventSource = CGEventSource(stateID: .hidSystemState)
            self?.warnedAccessibility = false
        }
    }

    private func ensureEventSource() -> CGEventSource? {
        if eventSource == nil {
            eventSource = CGEventSource(stateID: .hidSystemState)
        }
        return eventSource
    }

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
        if activeProfile.emulator.supportsAnalogSticks {
            let stickBits: [(Int, UInt32)] = [
                (21, Self.lStickUpBit),
                (22, Self.lStickDownBit),
                (23, Self.lStickLeftBit),
                (24, Self.lStickRightBit),
                (25, Self.rStickUpBit),
                (26, Self.rStickDownBit),
                (27, Self.rStickLeftBit),
                (28, Self.rStickRightBit),
            ]
            let defaults = KeyMapProfile.defaultProfile(for: activeProfile.emulator)
            let useRsShift = activeProfile.emulator.usesRightStickShift
            for (bindKey, bit) in stickBits where (changed & bit) != 0 {
                if let code = activeProfile.bindings[bindKey] {
                    let isDefaultArrow = (25...28).contains(bindKey) && defaults.bindings[bindKey] == code
                    out.append(KeyTransition(keyCode: code, isDown: (newMask & bit) != 0, shiftHeld: useRsShift && isDefaultArrow))
                }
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
            let stickThresh: Int16 = 4500
            if self.activeProfile.emulator.supportsAnalogSticks {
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

            guard Self.canPostEventsNow() else {
                if !self.warnedAccessibility {
                    self.warnedAccessibility = true
                    let reason = Self.missingPostEventReason()
                    HostLogger.shared.log(reason, level: .warn)
                    self.onInjectionBlocked?(reason)
                }
                self.previousButtons = 0
                return
            }
            if self.warnedAccessibility {
                self.warnedAccessibility = false
            }
            let transitions = self.computeTransitions(from: self.previousButtons, to: effectiveButtons)
            self.previousButtons = effectiveButtons
            for t in transitions {
                let flags: CGEventFlags = t.shiftHeld ? [.maskShift] : []
                self.postKeyEvent(keyCode: CGKeyCode(t.keyCode), keyDown: t.isDown, flags: flags)
            }
        }
    }

    /// Mouse buttons currently held down (queue-confined), released on
    /// disconnect so a session drop cannot leave a stuck button.
    private var heldMouseButtons: Set<UInt8> = []

    public func releaseAllKeys() {
        queue.async { [weak self] in
            guard let self else { return }
            for button in self.heldMouseButtons {
                self.postMouseButtonInternal(button: button, isDown: false)
            }
            self.heldMouseButtons.removeAll()
            let transitions = self.computeTransitions(from: self.previousButtons, to: 0)
            self.previousButtons = 0
            for t in transitions {
                self.postKeyEventInternal(keyCode: CGKeyCode(t.keyCode), keyDown: false, requireActiveSession: false)
            }
        }
    }

    private static func canPostEventsNow() -> Bool {
        return AXIsProcessTrustedWithOptions(noPromptOptions) && AXIsProcessTrusted() && CGPreflightPostEventAccess()
    }

    private static func missingPostEventReason() -> String {
        let ax = AXIsProcessTrustedWithOptions(noPromptOptions) && AXIsProcessTrusted()
        let post = CGPreflightPostEventAccess()
        if !ax {
            return "Accessibility permission required for key injection"
        }
        if !post {
            return "Post Event (HID) permission missing — toggle Accessibility or Reset TCC"
        }
        if IsSecureEventInputEnabled() {
            return "Secure Keyboard Entry active in another app — synthetic keys blocked"
        }
        return "macOS rejected synthetic HID event creation"
    }

    public func postKeyEvent(keyCode: CGKeyCode, keyDown: Bool, flags: CGEventFlags = []) {
        postKeyEventInternal(keyCode: keyCode, keyDown: keyDown, flags: flags, requireActiveSession: true)
    }

    private func postKeyEventInternal(
        keyCode: CGKeyCode,
        keyDown: Bool,
        flags: CGEventFlags = [],
        requireActiveSession: Bool
    ) {
        if requireActiveSession {
            guard isAuthenticatedSessionActive, isInjectionEnabled else { return }
        }
        guard Self.canPostEventsNow(), let src = ensureEventSource() else {
            if !warnedAccessibility {
                warnedAccessibility = true
                let reason = Self.missingPostEventReason()
                HostLogger.shared.log(reason, level: .warn)
                onInjectionBlocked?(reason)
            }
            return
        }
        guard let ev = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: keyDown) else {
            if !warnedAccessibility {
                warnedAccessibility = true
                let reason = "CGEvent keyboard creation failed"
                HostLogger.shared.log(reason, level: .warn)
                onInjectionBlocked?(reason)
            }
            return
        }
        warnedAccessibility = false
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
        guard Self.canPostEventsNow(), let src = ensureEventSource() else {
            let reason = Self.missingPostEventReason()
            HostLogger.shared.log("Test key blocked — \(reason)", level: .warn)
            onInjectionBlocked?(reason)
            return false
        }
        if IsSecureEventInputEnabled() {
            let reason = "Secure Keyboard Entry is active — close password prompts and retry"
            HostLogger.shared.log(reason, level: .warn)
            onInjectionBlocked?(reason)
            return false
        }
        guard let keyCode = activeProfile.bindings[GamepadButton.a.rawValue] else { return false }
        let code = CGKeyCode(keyCode)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false) else {
            let reason = "Test key blocked — CGEvent creation failed"
            HostLogger.shared.log(reason, level: .warn)
            onInjectionBlocked?(reason)
            return false
        }
        down.flags = []
        down.post(tap: .cghidEventTap)
        usleep(45_000)
        up.flags = []
        up.post(tap: .cghidEventTap)
        return true
    }

    public func postMouseMove(dx: Int16, dy: Int16) {
        guard isAuthenticatedSessionActive, isInjectionEnabled, Self.canPostEventsNow(), let src = ensureEventSource() else { return }
        let current = CGEvent(source: src)?.location ?? .zero
        var rawTarget = CGPoint(x: current.x + CGFloat(dx), y: current.y + CGFloat(dy))
        let clamped = clampToDisplays(rawTarget)
        rawTarget = clamped
        CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: rawTarget, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    private func clampToDisplays(_ pt: CGPoint) -> CGPoint {
        let now = CFAbsoluteTimeGetCurrent()
        if cachedDisplayUnion.isNull || now - cachedDisplayUnionAt > 2.0 {
            var displayCount: UInt32 = 0
            CGGetActiveDisplayList(0, nil, &displayCount)
            if displayCount > 0 {
                var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
                CGGetActiveDisplayList(displayCount, &displays, &displayCount)
                cachedDisplayUnion = displays.prefix(Int(displayCount)).reduce(CGRect.null) { acc, id in
                    acc.union(CGDisplayBounds(id))
                }
            } else {
                cachedDisplayUnion = CGDisplayBounds(CGMainDisplayID())
            }
            cachedDisplayUnionAt = now
        }
        let union = cachedDisplayUnion
        guard !union.isNull else { return pt }
        return CGPoint(
            x: min(max(pt.x, union.minX), union.maxX - 1),
            y: min(max(pt.y, union.minY), union.maxY - 1)
        )
    }

    public func postMouseButton(button: UInt8, isDown: Bool) {
        guard isAuthenticatedSessionActive, isInjectionEnabled else { return }
        postMouseButtonInternal(button: button, isDown: isDown)
    }

    private func postMouseButtonInternal(button: UInt8, isDown: Bool) {
        guard Self.canPostEventsNow(), let src = ensureEventSource() else { return }
        let pos = CGEvent(source: src)?.location ?? .zero
        let (type, btn): (CGEventType, CGMouseButton) = switch button {
        case 2: (isDown ? .rightMouseDown : .rightMouseUp, .right)
        case 3: (isDown ? .otherMouseDown : .otherMouseUp, .center)
        default: (isDown ? .leftMouseDown : .leftMouseUp, .left)
        }
        CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: pos, mouseButton: btn)?
            .post(tap: .cghidEventTap)
    }

    public func postMouseEvent(action: UInt8, button: UInt8, dx: Int16, dy: Int16, scrollX: Int16 = 0, scrollY: Int16 = 0) {
        guard isAuthenticatedSessionActive, isInjectionEnabled else { return }
        queue.async { [weak self] in
            guard let self, self.isAuthenticatedSessionActive, self.isInjectionEnabled,
                  Self.canPostEventsNow(), let src = self.ensureEventSource() else { return }
            if dx != 0 || dy != 0 {
                self.postMouseMove(dx: dx, dy: dy)
            }
            switch action {
            case 1:
                self.heldMouseButtons.insert(button)
                self.postMouseButton(button: button, isDown: true)
            case 2:
                self.heldMouseButtons.remove(button)
                self.postMouseButton(button: button, isDown: false)
            case 3:
                self.postMouseButton(button: button, isDown: true)
                self.queue.asyncAfter(deadline: .now() + .milliseconds(12)) { [weak self] in
                    self?.postMouseButton(button: button, isDown: false)
                }
            case 4:
                if scrollX != 0 || scrollY != 0 {
                    CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 2, wheel1: Int32(scrollY), wheel2: Int32(scrollX), wheel3: 0)?
                        .post(tap: .cghidEventTap)
                }
            default:
                break
            }
        }
    }
}

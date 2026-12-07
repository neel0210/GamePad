import CoreGraphics
import Foundation

public struct KeyTransition: Equatable, Sendable {
    public let keyCode: UInt16
    public let isDown: Bool
}

public final class InputInjector {
    private let queue = DispatchQueue(label: "com.pokepad.host.input", qos: .userInteractive)
    private var previousButtons: UInt32 = 0

    public var isAuthenticatedSessionActive = false
    public var isInjectionEnabled = true
    public var activeProfile: KeyMapProfile = .defaultProfile(for: .mgba)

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
            let transitions = self.computeTransitions(from: self.previousButtons, to: state.buttons)
            self.previousButtons = state.buttons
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
        guard let ev = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: keyDown) else { return }
        if !flags.isEmpty {
            ev.flags = flags
        }
        ev.post(tap: .cghidEventTap)
    }

    public func postMouseMove(dx: Int16, dy: Int16) {
        guard isAuthenticatedSessionActive else { return }
        let current = CGEvent(source: nil)?.location ?? .zero
        let target = CGPoint(x: current.x + CGFloat(dx), y: current.y + CGFloat(dy))
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    public func postMouseButton(button: UInt8, isDown: Bool) {
        guard isAuthenticatedSessionActive else { return }
        let pos = CGEvent(source: nil)?.location ?? .zero
        let (type, btn): (CGEventType, CGMouseButton) = switch button {
        case 2: (isDown ? .rightMouseDown : .rightMouseUp, .right)
        case 3: (isDown ? .otherMouseDown : .otherMouseUp, .center)
        default: (isDown ? .leftMouseDown : .leftMouseUp, .left)
        }
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: pos, mouseButton: btn)?
            .post(tap: .cghidEventTap)
    }
}

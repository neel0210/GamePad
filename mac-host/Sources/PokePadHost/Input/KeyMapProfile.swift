import Carbon.HIToolbox
import Foundation

public enum EmulatorId: String, CaseIterable, Codable, Identifiable, Sendable {
    case nxplay = "Switch / NX Play"
    case mgba = "mGBA"
    case melonds = "melonDS"
    case openemu = "OpenEmu"
    case ryujinx = "Ryujinx"
    case citra = "Citra / Azahar"

    public var id: String { rawValue }

    public var hint: String {
        switch self {
        case .nxplay: return "WASD + J(A) K(B) U(X) I(Y) Q(L) E(R) Z(ZL) C(ZR) Enter(+) Tab(-)"
        case .openemu: return "Arrows + K(A) J(B) S(X) A(Y) Q(L) W(R) 1(ZL) 2(ZR) Enter Shift"
        case .mgba, .melonds, .ryujinx, .citra:
            return "Arrows + X(A) Z(B) S(X) A(Y) Q(L) W(R) 1(ZL) 2(ZR) Enter Shift"
        }
    }
}

public enum GamepadButton: Int, CaseIterable, Codable, Sendable {
    case a = 0, b = 1, x = 2, y = 3
    case l = 4, r = 5, zl = 6, zr = 7
    case start = 8, select = 9, home = 10
    case dpadUp = 11, dpadDown = 12, dpadLeft = 13, dpadRight = 14
    case l3 = 15, r3 = 16
    case saveState = 17, loadState = 18, screenshot = 19, menu = 20

    public var bitMask: UInt32 { UInt32(1) << UInt32(rawValue) }
}

public struct KeyMapProfile: Codable, Equatable, Sendable {
    public var emulator: EmulatorId
    public var bindings: [Int: UInt16] // GamepadButton.rawValue -> CGKeyCode

    public init(emulator: EmulatorId, bindings: [Int: UInt16]) {
        self.emulator = emulator
        self.bindings = bindings
    }

    public static func defaultProfile(for emulator: EmulatorId) -> KeyMapProfile {
        // Standard macOS virtual key codes (Carbon HIToolbox)
        var map: [Int: UInt16] = [
            GamepadButton.a.rawValue: UInt16(kVK_ANSI_X),
            GamepadButton.b.rawValue: UInt16(kVK_ANSI_Z),
            GamepadButton.x.rawValue: UInt16(kVK_ANSI_S),
            GamepadButton.y.rawValue: UInt16(kVK_ANSI_A),
            GamepadButton.l.rawValue: UInt16(kVK_ANSI_Q),
            GamepadButton.r.rawValue: UInt16(kVK_ANSI_W),
            GamepadButton.zl.rawValue: UInt16(kVK_ANSI_1),
            GamepadButton.zr.rawValue: UInt16(kVK_ANSI_2),
            GamepadButton.start.rawValue: UInt16(kVK_Return),
            GamepadButton.select.rawValue: UInt16(kVK_Shift),
            GamepadButton.dpadUp.rawValue: UInt16(kVK_UpArrow),
            GamepadButton.dpadDown.rawValue: UInt16(kVK_DownArrow),
            GamepadButton.dpadLeft.rawValue: UInt16(kVK_LeftArrow),
            GamepadButton.dpadRight.rawValue: UInt16(kVK_RightArrow),
            GamepadButton.saveState.rawValue: UInt16(kVK_F1),
            GamepadButton.loadState.rawValue: UInt16(kVK_F2),
            GamepadButton.screenshot.rawValue: UInt16(kVK_F12)
        ]
        if emulator == .nxplay {
            map[GamepadButton.a.rawValue] = UInt16(kVK_ANSI_J)
            map[GamepadButton.b.rawValue] = UInt16(kVK_ANSI_K)
            map[GamepadButton.x.rawValue] = UInt16(kVK_ANSI_U)
            map[GamepadButton.y.rawValue] = UInt16(kVK_ANSI_I)
            map[GamepadButton.l.rawValue] = UInt16(kVK_ANSI_Q)
            map[GamepadButton.r.rawValue] = UInt16(kVK_ANSI_E)
            map[GamepadButton.zl.rawValue] = UInt16(kVK_ANSI_Z)
            map[GamepadButton.zr.rawValue] = UInt16(kVK_ANSI_C)
            map[GamepadButton.start.rawValue] = UInt16(kVK_Return)
            map[GamepadButton.select.rawValue] = UInt16(kVK_Tab)
            map[GamepadButton.dpadUp.rawValue] = UInt16(kVK_ANSI_W)
            map[GamepadButton.dpadDown.rawValue] = UInt16(kVK_ANSI_S)
            map[GamepadButton.dpadLeft.rawValue] = UInt16(kVK_ANSI_A)
            map[GamepadButton.dpadRight.rawValue] = UInt16(kVK_ANSI_D)
            map[GamepadButton.l3.rawValue] = UInt16(kVK_ANSI_F)
            map[GamepadButton.r3.rawValue] = UInt16(kVK_ANSI_G)
        } else if emulator == .openemu {
            map[GamepadButton.a.rawValue] = UInt16(kVK_ANSI_K)
            map[GamepadButton.b.rawValue] = UInt16(kVK_ANSI_J)
        }
        return KeyMapProfile(emulator: emulator, bindings: map)
    }
}

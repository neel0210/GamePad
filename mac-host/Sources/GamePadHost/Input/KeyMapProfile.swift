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

    public var shortLabel: String {
        switch self {
        case .nxplay: return "Switch"
        case .mgba: return "mGBA"
        case .melonds: return "melonDS"
        case .openemu: return "OpenEmu"
        case .ryujinx: return "Ryujinx"
        case .citra: return "Citra"
        }
    }

    public var supportsAnalogSticks: Bool {
        switch self {
        case .nxplay, .ryujinx, .citra: return true
        case .mgba, .melonds, .openemu: return false
        }
    }

    public var hint: String {
        switch self {
        case .nxplay, .ryujinx:
            return "WASD(L-Stick) Arrows(D-Pad) Shift+Arrows(R-Stick) + J(A) K(B) U(X) I(Y) F(L3) G(R3) Q(L) E(R) Z(ZL) C(ZR) Return(+) Tab(-)"
        case .citra:
            return "WASD(Circle Pad) Arrows(D-Pad) + J(A) K(B) U(X) I(Y) Q(L) E(R) Z(ZL) C(ZR) Return(Start) Tab(Select)"
        case .openemu: return "Arrows + K(A) J(B) I(X) U(Y) Q(L) E(R) 1(ZL) 2(ZR) Return Space"
        case .mgba, .melonds:
            return "Arrows + X(A) Z(B) S(X) A(Y) Q(L) W(R) 1(ZL) 2(ZR) Return Shift"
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

    public var label: String {
        switch self {
        case .a: return "A"
        case .b: return "B"
        case .x: return "X"
        case .y: return "Y"
        case .l: return "L"
        case .r: return "R"
        case .zl: return "ZL"
        case .zr: return "ZR"
        case .start: return "Start (+)"
        case .select: return "Select (-)"
        case .home: return "Home"
        case .dpadUp: return "D-Pad Up"
        case .dpadDown: return "D-Pad Down"
        case .dpadLeft: return "D-Pad Left"
        case .dpadRight: return "D-Pad Right"
        case .l3: return "L3"
        case .r3: return "R3"
        case .saveState: return "Save State"
        case .loadState: return "Load State"
        case .screenshot: return "Screenshot"
        case .menu: return "Menu"
        }
    }

    public static let editableButtons: [GamepadButton] = [
        .a, .b, .x, .y, .l, .r, .zl, .zr, .l3, .r3, .start, .select,
        .dpadUp, .dpadDown, .dpadLeft, .dpadRight
    ]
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
            GamepadButton.l3.rawValue: UInt16(kVK_ANSI_F),
            GamepadButton.r3.rawValue: UInt16(kVK_ANSI_G),
            GamepadButton.home.rawValue: UInt16(kVK_ANSI_H),
            GamepadButton.saveState.rawValue: UInt16(kVK_F1),
            GamepadButton.loadState.rawValue: UInt16(kVK_F2),
            GamepadButton.screenshot.rawValue: UInt16(kVK_F12)
        ]
        if emulator == .nxplay || emulator == .ryujinx || emulator == .citra {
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
            map[GamepadButton.dpadUp.rawValue] = UInt16(kVK_UpArrow)
            map[GamepadButton.dpadDown.rawValue] = UInt16(kVK_DownArrow)
            map[GamepadButton.dpadLeft.rawValue] = UInt16(kVK_LeftArrow)
            map[GamepadButton.dpadRight.rawValue] = UInt16(kVK_RightArrow)
            map[GamepadButton.l3.rawValue] = UInt16(kVK_ANSI_F)
            map[GamepadButton.r3.rawValue] = UInt16(kVK_ANSI_G)
            map[GamepadButton.home.rawValue] = UInt16(kVK_ANSI_H)
        } else if emulator == .openemu {
            map[GamepadButton.a.rawValue] = UInt16(kVK_ANSI_K)
            map[GamepadButton.b.rawValue] = UInt16(kVK_ANSI_J)
            map[GamepadButton.x.rawValue] = UInt16(kVK_ANSI_I)
            map[GamepadButton.y.rawValue] = UInt16(kVK_ANSI_U)
            map[GamepadButton.r.rawValue] = UInt16(kVK_ANSI_E)
            map[GamepadButton.select.rawValue] = UInt16(kVK_Space)
        }
        return KeyMapProfile(emulator: emulator, bindings: map)
    }

    private static func storageKey(for emulator: EmulatorId) -> String {
        "gamepad.keymap.\(emulator.rawValue)"
    }

    public static func loadSaved(for emulator: EmulatorId) -> KeyMapProfile {
        if let data = UserDefaults.standard.data(forKey: storageKey(for: emulator)),
           var decoded = try? JSONDecoder().decode(KeyMapProfile.self, from: data),
           decoded.emulator == emulator {
            let defaults = defaultProfile(for: emulator)
            for (k, v) in defaults.bindings where decoded.bindings[k] == nil {
                decoded.bindings[k] = v
            }
            if emulator == .nxplay &&
                decoded.bindings[GamepadButton.dpadUp.rawValue] == UInt16(kVK_ANSI_W) &&
                decoded.bindings[GamepadButton.dpadDown.rawValue] == UInt16(kVK_ANSI_S) {
                decoded.bindings[GamepadButton.dpadUp.rawValue] = UInt16(kVK_UpArrow)
                decoded.bindings[GamepadButton.dpadDown.rawValue] = UInt16(kVK_DownArrow)
                decoded.bindings[GamepadButton.dpadLeft.rawValue] = UInt16(kVK_LeftArrow)
                decoded.bindings[GamepadButton.dpadRight.rawValue] = UInt16(kVK_RightArrow)
                save(decoded)
            }
            return decoded
        }
        return defaultProfile(for: emulator)
    }

    public static func save(_ profile: KeyMapProfile) {
        if let data = try? JSONEncoder().encode(profile) {
            UserDefaults.standard.set(data, forKey: storageKey(for: profile.emulator))
        }
    }

    public static func reset(for emulator: EmulatorId) -> KeyMapProfile {
        UserDefaults.standard.removeObject(forKey: storageKey(for: emulator))
        return defaultProfile(for: emulator)
    }

    public static let selectableKeys: [(label: String, code: UInt16)] = [
        ("A", UInt16(kVK_ANSI_A)), ("B", UInt16(kVK_ANSI_B)), ("C", UInt16(kVK_ANSI_C)),
        ("D", UInt16(kVK_ANSI_D)), ("E", UInt16(kVK_ANSI_E)), ("F", UInt16(kVK_ANSI_F)),
        ("G", UInt16(kVK_ANSI_G)), ("H", UInt16(kVK_ANSI_H)), ("I", UInt16(kVK_ANSI_I)),
        ("J", UInt16(kVK_ANSI_J)), ("K", UInt16(kVK_ANSI_K)), ("L", UInt16(kVK_ANSI_L)),
        ("M", UInt16(kVK_ANSI_M)), ("N", UInt16(kVK_ANSI_N)), ("O", UInt16(kVK_ANSI_O)),
        ("P", UInt16(kVK_ANSI_P)), ("Q", UInt16(kVK_ANSI_Q)), ("R", UInt16(kVK_ANSI_R)),
        ("S", UInt16(kVK_ANSI_S)), ("T", UInt16(kVK_ANSI_T)), ("U", UInt16(kVK_ANSI_U)),
        ("V", UInt16(kVK_ANSI_V)), ("W", UInt16(kVK_ANSI_W)), ("X", UInt16(kVK_ANSI_X)),
        ("Y", UInt16(kVK_ANSI_Y)), ("Z", UInt16(kVK_ANSI_Z)),
        ("1", UInt16(kVK_ANSI_1)), ("2", UInt16(kVK_ANSI_2)), ("3", UInt16(kVK_ANSI_3)),
        ("4", UInt16(kVK_ANSI_4)),
        ("Up", UInt16(kVK_UpArrow)), ("Down", UInt16(kVK_DownArrow)),
        ("Left", UInt16(kVK_LeftArrow)), ("Right", UInt16(kVK_RightArrow)),
        ("Return", UInt16(kVK_Return)), ("Tab", UInt16(kVK_Tab)),
        ("Shift", UInt16(kVK_Shift)), ("Space", UInt16(kVK_Space)),
        ("F1", UInt16(kVK_F1)), ("F2", UInt16(kVK_F2)), ("F12", UInt16(kVK_F12))
    ]

    public static func keyGlyph(for keyCode: UInt16) -> (short: String, full: String) {
        switch Int(keyCode) {
        case kVK_Return: return ("↵", "Return")
        case kVK_Tab: return ("⇥", "Tab")
        case kVK_Space: return ("␣", "Space")
        case kVK_Shift, kVK_RightShift: return ("⇧", "Shift")
        case kVK_UpArrow: return ("↑", "Up Arrow")
        case kVK_DownArrow: return ("↓", "Down Arrow")
        case kVK_LeftArrow: return ("←", "Left Arrow")
        case kVK_RightArrow: return ("→", "Right Arrow")
        case kVK_Escape: return ("⎋", "Escape")
        case kVK_Delete: return ("⌫", "Delete")
        case kVK_ANSI_0: return ("0", "0")
        case kVK_ANSI_5: return ("5", "5")
        case kVK_ANSI_6: return ("6", "6")
        case kVK_ANSI_7: return ("7", "7")
        case kVK_ANSI_8: return ("8", "8")
        case kVK_ANSI_9: return ("9", "9")
        default:
            if let match = selectableKeys.first(where: { $0.code == keyCode }) {
                return (match.label, match.label)
            }
            return ("#\(keyCode)", "Key \(keyCode)")
        }
    }
}

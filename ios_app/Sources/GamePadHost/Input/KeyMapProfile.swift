#if os(macOS)
import Carbon.HIToolbox
import Foundation

public enum EmulatorId: String, CaseIterable, Codable, Identifiable, Sendable {
    case nxplay = "NX Play"
    case ryujinx = "Ryujinx"
    case yuzu = "Eden / Citron / Sudachi"
    case citra = "Azahar / Citra"
    case melonds = "melonDS"
    case mgba = "mGBA"
    case retroarch = "RetroArch"
    case openemu = "OpenEmu"
    case dolphin = "Dolphin"
    case pcsx2 = "PCSX2"
    case duckstation = "DuckStation"
    case ppsspp = "PPSSPP"
    case rpcs3 = "RPCS3"
    case wasd = "PC Games"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .nxplay: return "NX Play"
        case .ryujinx: return "Ryujinx"
        case .yuzu: return "Eden"
        case .citra: return "Azahar"
        case .melonds: return "melonDS"
        case .mgba: return "mGBA"
        case .retroarch: return "RetroArch"
        case .openemu: return "OpenEmu"
        case .dolphin: return "Dolphin"
        case .pcsx2: return "PCSX2"
        case .duckstation: return "DuckStation"
        case .ppsspp: return "PPSSPP"
        case .rpcs3: return "RPCS3"
        case .wasd: return "PC"
        }
    }

    public var supportsAnalogSticks: Bool {
        switch self {
        case .nxplay, .ryujinx, .yuzu, .citra, .dolphin, .pcsx2, .ppsspp, .rpcs3:
            return true
        case .melonds, .mgba, .retroarch, .openemu, .duckstation, .wasd:
            return false
        }
    }

    public var usesRightStickShift: Bool {
        self == .nxplay
    }

    public static func fromSaved(_ raw: String) -> EmulatorId? {
        if let exact = EmulatorId(rawValue: raw) { return exact }
        switch raw {
        case "Switch / NX Play", "Switch / NX": return .nxplay
        case "Citra / Azahar": return .citra
        case "mGBA / RetroArch": return .mgba
        case "WASD / PC": return .wasd
        default: return nil
        }
    }

    public static func fromAppName(_ appName: String) -> EmulatorId? {
        let low = appName.lowercased()
        if low.contains("ryujinx") { return .ryujinx }
        if low.contains("eden") || low.contains("citron") || low.contains("sudachi") || low.contains("yuzu") { return .yuzu }
        if low.contains("nx play") || low == "nx" { return .nxplay }
        if low.contains("azahar") || low.contains("citra") || low.contains("lime3ds") { return .citra }
        if low.contains("melonds") { return .melonds }
        if low.contains("mgba") { return .mgba }
        if low.contains("retroarch") { return .retroarch }
        if low.contains("openemu") { return .openemu }
        if low.contains("dolphin") { return .dolphin }
        if low.contains("pcsx2") { return .pcsx2 }
        if low.contains("duckstation") { return .duckstation }
        if low.contains("ppsspp") { return .ppsspp }
        if low.contains("rpcs3") { return .rpcs3 }
        return nil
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
    public var bindings: [Int: UInt16] // GamepadButton.rawValue (0..20) & stick bits (21..28) -> CGKeyCode

    public init(emulator: EmulatorId, bindings: [Int: UInt16]) {
        self.emulator = emulator
        self.bindings = bindings
    }

    public static func defaultProfile(for emulator: EmulatorId) -> KeyMapProfile {
        let map: [Int: UInt16]
        switch emulator {
        case .nxplay:
            map = [
                GamepadButton.a.rawValue: UInt16(kVK_ANSI_J),
                GamepadButton.b.rawValue: UInt16(kVK_ANSI_K),
                GamepadButton.x.rawValue: UInt16(kVK_ANSI_U),
                GamepadButton.y.rawValue: UInt16(kVK_ANSI_I),
                GamepadButton.l.rawValue: UInt16(kVK_ANSI_Q),
                GamepadButton.r.rawValue: UInt16(kVK_ANSI_E),
                GamepadButton.zl.rawValue: UInt16(kVK_ANSI_Z),
                GamepadButton.zr.rawValue: UInt16(kVK_ANSI_C),
                GamepadButton.start.rawValue: UInt16(kVK_Return),
                GamepadButton.select.rawValue: UInt16(kVK_Tab),
                GamepadButton.home.rawValue: UInt16(kVK_ANSI_H),
                GamepadButton.dpadUp.rawValue: UInt16(kVK_UpArrow),
                GamepadButton.dpadDown.rawValue: UInt16(kVK_DownArrow),
                GamepadButton.dpadLeft.rawValue: UInt16(kVK_LeftArrow),
                GamepadButton.dpadRight.rawValue: UInt16(kVK_RightArrow),
                GamepadButton.l3.rawValue: UInt16(kVK_ANSI_F),
                GamepadButton.r3.rawValue: UInt16(kVK_ANSI_G),
                GamepadButton.saveState.rawValue: UInt16(kVK_F1),
                GamepadButton.loadState.rawValue: UInt16(kVK_F2),
                GamepadButton.screenshot.rawValue: UInt16(kVK_F12),
                GamepadButton.menu.rawValue: UInt16(kVK_Escape),
                21: UInt16(kVK_ANSI_W), 22: UInt16(kVK_ANSI_S),
                23: UInt16(kVK_ANSI_A), 24: UInt16(kVK_ANSI_D),
                25: UInt16(kVK_UpArrow), 26: UInt16(kVK_DownArrow),
                27: UInt16(kVK_LeftArrow), 28: UInt16(kVK_RightArrow)
            ]
        case .ryujinx:
            map = [
                GamepadButton.a.rawValue: UInt16(kVK_ANSI_Z),
                GamepadButton.b.rawValue: UInt16(kVK_ANSI_X),
                GamepadButton.x.rawValue: UInt16(kVK_ANSI_C),
                GamepadButton.y.rawValue: UInt16(kVK_ANSI_V),
                GamepadButton.l.rawValue: UInt16(kVK_ANSI_E),
                GamepadButton.r.rawValue: UInt16(kVK_ANSI_U),
                GamepadButton.zl.rawValue: UInt16(kVK_ANSI_Q),
                GamepadButton.zr.rawValue: UInt16(kVK_ANSI_O),
                GamepadButton.start.rawValue: UInt16(kVK_ANSI_Equal),
                GamepadButton.select.rawValue: UInt16(kVK_ANSI_Minus),
                GamepadButton.dpadUp.rawValue: UInt16(kVK_UpArrow),
                GamepadButton.dpadDown.rawValue: UInt16(kVK_DownArrow),
                GamepadButton.dpadLeft.rawValue: UInt16(kVK_LeftArrow),
                GamepadButton.dpadRight.rawValue: UInt16(kVK_RightArrow),
                GamepadButton.l3.rawValue: UInt16(kVK_ANSI_F),
                GamepadButton.r3.rawValue: UInt16(kVK_ANSI_H),
                21: UInt16(kVK_ANSI_W), 22: UInt16(kVK_ANSI_S),
                23: UInt16(kVK_ANSI_A), 24: UInt16(kVK_ANSI_D),
                25: UInt16(kVK_ANSI_I), 26: UInt16(kVK_ANSI_K),
                27: UInt16(kVK_ANSI_J), 28: UInt16(kVK_ANSI_L)
            ]
        case .yuzu:
            map = [
                GamepadButton.a.rawValue: UInt16(kVK_ANSI_C),
                GamepadButton.b.rawValue: UInt16(kVK_ANSI_X),
                GamepadButton.x.rawValue: UInt16(kVK_ANSI_V),
                GamepadButton.y.rawValue: UInt16(kVK_ANSI_Z),
                GamepadButton.l.rawValue: UInt16(kVK_ANSI_Q),
                GamepadButton.r.rawValue: UInt16(kVK_ANSI_E),
                GamepadButton.zl.rawValue: UInt16(kVK_ANSI_R),
                GamepadButton.zr.rawValue: UInt16(kVK_ANSI_T),
                GamepadButton.start.rawValue: UInt16(kVK_ANSI_M),
                GamepadButton.select.rawValue: UInt16(kVK_ANSI_N),
                GamepadButton.dpadUp.rawValue: UInt16(kVK_UpArrow),
                GamepadButton.dpadDown.rawValue: UInt16(kVK_DownArrow),
                GamepadButton.dpadLeft.rawValue: UInt16(kVK_LeftArrow),
                GamepadButton.dpadRight.rawValue: UInt16(kVK_RightArrow),
                GamepadButton.l3.rawValue: UInt16(kVK_ANSI_F),
                GamepadButton.r3.rawValue: UInt16(kVK_ANSI_G),
                21: UInt16(kVK_ANSI_W), 22: UInt16(kVK_ANSI_S),
                23: UInt16(kVK_ANSI_A), 24: UInt16(kVK_ANSI_D),
                25: UInt16(kVK_ANSI_I), 26: UInt16(kVK_ANSI_K),
                27: UInt16(kVK_ANSI_J), 28: UInt16(kVK_ANSI_L)
            ]
        case .citra:
            map = [
                GamepadButton.a.rawValue: UInt16(kVK_ANSI_A),
                GamepadButton.b.rawValue: UInt16(kVK_ANSI_S),
                GamepadButton.x.rawValue: UInt16(kVK_ANSI_Z),
                GamepadButton.y.rawValue: UInt16(kVK_ANSI_X),
                GamepadButton.l.rawValue: UInt16(kVK_ANSI_Q),
                GamepadButton.r.rawValue: UInt16(kVK_ANSI_W),
                GamepadButton.zl.rawValue: UInt16(kVK_ANSI_1),
                GamepadButton.zr.rawValue: UInt16(kVK_ANSI_2),
                GamepadButton.start.rawValue: UInt16(kVK_ANSI_M),
                GamepadButton.select.rawValue: UInt16(kVK_ANSI_N),
                GamepadButton.home.rawValue: UInt16(kVK_ANSI_B),
                GamepadButton.dpadUp.rawValue: UInt16(kVK_ANSI_T),
                GamepadButton.dpadDown.rawValue: UInt16(kVK_ANSI_G),
                GamepadButton.dpadLeft.rawValue: UInt16(kVK_ANSI_F),
                GamepadButton.dpadRight.rawValue: UInt16(kVK_ANSI_H),
                21: UInt16(kVK_UpArrow), 22: UInt16(kVK_DownArrow),
                23: UInt16(kVK_LeftArrow), 24: UInt16(kVK_RightArrow),
                25: UInt16(kVK_ANSI_I), 26: UInt16(kVK_ANSI_K),
                27: UInt16(kVK_ANSI_J), 28: UInt16(kVK_ANSI_L)
            ]
        case .melonds:
            map = [
                GamepadButton.a.rawValue: UInt16(kVK_ANSI_X),
                GamepadButton.b.rawValue: UInt16(kVK_ANSI_Z),
                GamepadButton.x.rawValue: UInt16(kVK_ANSI_S),
                GamepadButton.y.rawValue: UInt16(kVK_ANSI_A),
                GamepadButton.l.rawValue: UInt16(kVK_ANSI_Q),
                GamepadButton.r.rawValue: UInt16(kVK_ANSI_W),
                GamepadButton.start.rawValue: UInt16(kVK_Return),
                GamepadButton.select.rawValue: UInt16(kVK_Delete),
                GamepadButton.dpadUp.rawValue: UInt16(kVK_UpArrow),
                GamepadButton.dpadDown.rawValue: UInt16(kVK_DownArrow),
                GamepadButton.dpadLeft.rawValue: UInt16(kVK_LeftArrow),
                GamepadButton.dpadRight.rawValue: UInt16(kVK_RightArrow)
            ]
        case .mgba:
            map = [
                GamepadButton.a.rawValue: UInt16(kVK_ANSI_X),
                GamepadButton.b.rawValue: UInt16(kVK_ANSI_Z),
                GamepadButton.l.rawValue: UInt16(kVK_ANSI_A),
                GamepadButton.r.rawValue: UInt16(kVK_ANSI_S),
                GamepadButton.start.rawValue: UInt16(kVK_Return),
                GamepadButton.select.rawValue: UInt16(kVK_Delete),
                GamepadButton.dpadUp.rawValue: UInt16(kVK_UpArrow),
                GamepadButton.dpadDown.rawValue: UInt16(kVK_DownArrow),
                GamepadButton.dpadLeft.rawValue: UInt16(kVK_LeftArrow),
                GamepadButton.dpadRight.rawValue: UInt16(kVK_RightArrow)
            ]
        case .retroarch:
            map = [
                GamepadButton.a.rawValue: UInt16(kVK_ANSI_X),
                GamepadButton.b.rawValue: UInt16(kVK_ANSI_Z),
                GamepadButton.x.rawValue: UInt16(kVK_ANSI_S),
                GamepadButton.y.rawValue: UInt16(kVK_ANSI_A),
                GamepadButton.l.rawValue: UInt16(kVK_ANSI_Q),
                GamepadButton.r.rawValue: UInt16(kVK_ANSI_W),
                GamepadButton.start.rawValue: UInt16(kVK_Return),
                GamepadButton.select.rawValue: UInt16(kVK_RightShift),
                GamepadButton.dpadUp.rawValue: UInt16(kVK_UpArrow),
                GamepadButton.dpadDown.rawValue: UInt16(kVK_DownArrow),
                GamepadButton.dpadLeft.rawValue: UInt16(kVK_LeftArrow),
                GamepadButton.dpadRight.rawValue: UInt16(kVK_RightArrow),
                GamepadButton.saveState.rawValue: UInt16(kVK_F2),
                GamepadButton.loadState.rawValue: UInt16(kVK_F4),
                GamepadButton.screenshot.rawValue: UInt16(kVK_F8),
                GamepadButton.menu.rawValue: UInt16(kVK_F1)
            ]
        case .openemu:
            map = [
                GamepadButton.a.rawValue: UInt16(kVK_ANSI_K),
                GamepadButton.b.rawValue: UInt16(kVK_ANSI_J),
                GamepadButton.x.rawValue: UInt16(kVK_ANSI_I),
                GamepadButton.y.rawValue: UInt16(kVK_ANSI_U),
                GamepadButton.l.rawValue: UInt16(kVK_ANSI_Q),
                GamepadButton.r.rawValue: UInt16(kVK_ANSI_E),
                GamepadButton.zl.rawValue: UInt16(kVK_ANSI_1),
                GamepadButton.zr.rawValue: UInt16(kVK_ANSI_2),
                GamepadButton.start.rawValue: UInt16(kVK_Return),
                GamepadButton.select.rawValue: UInt16(kVK_Space),
                GamepadButton.dpadUp.rawValue: UInt16(kVK_UpArrow),
                GamepadButton.dpadDown.rawValue: UInt16(kVK_DownArrow),
                GamepadButton.dpadLeft.rawValue: UInt16(kVK_LeftArrow),
                GamepadButton.dpadRight.rawValue: UInt16(kVK_RightArrow)
            ]
        case .dolphin:
            map = [
                GamepadButton.a.rawValue: UInt16(kVK_ANSI_X),
                GamepadButton.b.rawValue: UInt16(kVK_ANSI_Z),
                GamepadButton.x.rawValue: UInt16(kVK_ANSI_C),
                GamepadButton.y.rawValue: UInt16(kVK_ANSI_S),
                GamepadButton.r.rawValue: UInt16(kVK_ANSI_D),
                GamepadButton.zl.rawValue: UInt16(kVK_ANSI_Q),
                GamepadButton.zr.rawValue: UInt16(kVK_ANSI_W),
                GamepadButton.start.rawValue: UInt16(kVK_Return),
                GamepadButton.dpadUp.rawValue: UInt16(kVK_ANSI_T),
                GamepadButton.dpadDown.rawValue: UInt16(kVK_ANSI_G),
                GamepadButton.dpadLeft.rawValue: UInt16(kVK_ANSI_F),
                GamepadButton.dpadRight.rawValue: UInt16(kVK_ANSI_H),
                21: UInt16(kVK_UpArrow), 22: UInt16(kVK_DownArrow),
                23: UInt16(kVK_LeftArrow), 24: UInt16(kVK_RightArrow),
                25: UInt16(kVK_ANSI_I), 26: UInt16(kVK_ANSI_K),
                27: UInt16(kVK_ANSI_J), 28: UInt16(kVK_ANSI_L)
            ]
        case .pcsx2:
            map = [
                GamepadButton.a.rawValue: UInt16(kVK_ANSI_L),
                GamepadButton.b.rawValue: UInt16(kVK_ANSI_K),
                GamepadButton.x.rawValue: UInt16(kVK_ANSI_I),
                GamepadButton.y.rawValue: UInt16(kVK_ANSI_J),
                GamepadButton.l.rawValue: UInt16(kVK_ANSI_Q),
                GamepadButton.r.rawValue: UInt16(kVK_ANSI_E),
                GamepadButton.zl.rawValue: UInt16(kVK_ANSI_1),
                GamepadButton.zr.rawValue: UInt16(kVK_ANSI_3),
                GamepadButton.start.rawValue: UInt16(kVK_Return),
                GamepadButton.select.rawValue: UInt16(kVK_Delete),
                GamepadButton.dpadUp.rawValue: UInt16(kVK_UpArrow),
                GamepadButton.dpadDown.rawValue: UInt16(kVK_DownArrow),
                GamepadButton.dpadLeft.rawValue: UInt16(kVK_LeftArrow),
                GamepadButton.dpadRight.rawValue: UInt16(kVK_RightArrow),
                GamepadButton.l3.rawValue: UInt16(kVK_ANSI_2),
                GamepadButton.r3.rawValue: UInt16(kVK_ANSI_4),
                21: UInt16(kVK_ANSI_W), 22: UInt16(kVK_ANSI_S),
                23: UInt16(kVK_ANSI_A), 24: UInt16(kVK_ANSI_D),
                25: UInt16(kVK_ANSI_T), 26: UInt16(kVK_ANSI_G),
                27: UInt16(kVK_ANSI_F), 28: UInt16(kVK_ANSI_H)
            ]
        case .duckstation:
            map = [
                GamepadButton.a.rawValue: UInt16(kVK_ANSI_L),
                GamepadButton.b.rawValue: UInt16(kVK_ANSI_K),
                GamepadButton.x.rawValue: UInt16(kVK_ANSI_I),
                GamepadButton.y.rawValue: UInt16(kVK_ANSI_J),
                GamepadButton.l.rawValue: UInt16(kVK_ANSI_Q),
                GamepadButton.r.rawValue: UInt16(kVK_ANSI_E),
                GamepadButton.zl.rawValue: UInt16(kVK_ANSI_1),
                GamepadButton.zr.rawValue: UInt16(kVK_ANSI_3),
                GamepadButton.start.rawValue: UInt16(kVK_Return),
                GamepadButton.select.rawValue: UInt16(kVK_Delete),
                GamepadButton.dpadUp.rawValue: UInt16(kVK_ANSI_W),
                GamepadButton.dpadDown.rawValue: UInt16(kVK_ANSI_S),
                GamepadButton.dpadLeft.rawValue: UInt16(kVK_ANSI_A),
                GamepadButton.dpadRight.rawValue: UInt16(kVK_ANSI_D),
                GamepadButton.l3.rawValue: UInt16(kVK_ANSI_2),
                GamepadButton.r3.rawValue: UInt16(kVK_ANSI_4)
            ]
        case .ppsspp:
            map = [
                GamepadButton.a.rawValue: UInt16(kVK_ANSI_X),
                GamepadButton.b.rawValue: UInt16(kVK_ANSI_Z),
                GamepadButton.x.rawValue: UInt16(kVK_ANSI_S),
                GamepadButton.y.rawValue: UInt16(kVK_ANSI_A),
                GamepadButton.l.rawValue: UInt16(kVK_ANSI_Q),
                GamepadButton.r.rawValue: UInt16(kVK_ANSI_W),
                GamepadButton.start.rawValue: UInt16(kVK_Space),
                GamepadButton.select.rawValue: UInt16(kVK_ANSI_V),
                GamepadButton.dpadUp.rawValue: UInt16(kVK_UpArrow),
                GamepadButton.dpadDown.rawValue: UInt16(kVK_DownArrow),
                GamepadButton.dpadLeft.rawValue: UInt16(kVK_LeftArrow),
                GamepadButton.dpadRight.rawValue: UInt16(kVK_RightArrow),
                21: UInt16(kVK_ANSI_I), 22: UInt16(kVK_ANSI_K),
                23: UInt16(kVK_ANSI_J), 24: UInt16(kVK_ANSI_L)
            ]
        case .rpcs3:
            map = [
                GamepadButton.a.rawValue: UInt16(kVK_ANSI_C),
                GamepadButton.b.rawValue: UInt16(kVK_ANSI_X),
                GamepadButton.x.rawValue: UInt16(kVK_ANSI_V),
                GamepadButton.y.rawValue: UInt16(kVK_ANSI_Z),
                GamepadButton.l.rawValue: UInt16(kVK_ANSI_Q),
                GamepadButton.r.rawValue: UInt16(kVK_ANSI_E),
                GamepadButton.zl.rawValue: UInt16(kVK_ANSI_R),
                GamepadButton.zr.rawValue: UInt16(kVK_ANSI_T),
                GamepadButton.start.rawValue: UInt16(kVK_Return),
                GamepadButton.select.rawValue: UInt16(kVK_Space),
                GamepadButton.home.rawValue: UInt16(kVK_Delete),
                GamepadButton.dpadUp.rawValue: UInt16(kVK_UpArrow),
                GamepadButton.dpadDown.rawValue: UInt16(kVK_DownArrow),
                GamepadButton.dpadLeft.rawValue: UInt16(kVK_LeftArrow),
                GamepadButton.dpadRight.rawValue: UInt16(kVK_RightArrow),
                GamepadButton.l3.rawValue: UInt16(kVK_ANSI_F),
                GamepadButton.r3.rawValue: UInt16(kVK_ANSI_G),
                21: UInt16(kVK_ANSI_W), 22: UInt16(kVK_ANSI_S),
                23: UInt16(kVK_ANSI_A), 24: UInt16(kVK_ANSI_D),
                25: UInt16(kVK_PageUp), 26: UInt16(kVK_PageDown),
                27: UInt16(kVK_Home), 28: UInt16(kVK_End)
            ]
        case .wasd:
            map = [
                GamepadButton.a.rawValue: UInt16(kVK_Space),
                GamepadButton.b.rawValue: UInt16(kVK_Escape),
                GamepadButton.x.rawValue: UInt16(kVK_ANSI_E),
                GamepadButton.y.rawValue: UInt16(kVK_ANSI_Q),
                GamepadButton.l.rawValue: UInt16(kVK_ANSI_1),
                GamepadButton.r.rawValue: UInt16(kVK_ANSI_2),
                GamepadButton.zl.rawValue: UInt16(kVK_ANSI_Z),
                GamepadButton.zr.rawValue: UInt16(kVK_ANSI_X),
                GamepadButton.start.rawValue: UInt16(kVK_Return),
                GamepadButton.select.rawValue: UInt16(kVK_Tab),
                GamepadButton.dpadUp.rawValue: UInt16(kVK_ANSI_W),
                GamepadButton.dpadDown.rawValue: UInt16(kVK_ANSI_S),
                GamepadButton.dpadLeft.rawValue: UInt16(kVK_ANSI_A),
                GamepadButton.dpadRight.rawValue: UInt16(kVK_ANSI_D),
                GamepadButton.l3.rawValue: UInt16(kVK_Shift),
                GamepadButton.r3.rawValue: UInt16(kVK_ANSI_C),
                GamepadButton.menu.rawValue: UInt16(kVK_Escape)
            ]
        }
        return KeyMapProfile(emulator: emulator, bindings: map)
    }

    private static func storageKey(for emulator: EmulatorId) -> String {
        "gamepad.keymap.v2.\(emulator.rawValue)"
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
        ("0", UInt16(kVK_ANSI_0)), ("1", UInt16(kVK_ANSI_1)), ("2", UInt16(kVK_ANSI_2)),
        ("3", UInt16(kVK_ANSI_3)), ("4", UInt16(kVK_ANSI_4)), ("5", UInt16(kVK_ANSI_5)),
        ("6", UInt16(kVK_ANSI_6)), ("7", UInt16(kVK_ANSI_7)), ("8", UInt16(kVK_ANSI_8)),
        ("9", UInt16(kVK_ANSI_9)),
        ("Up", UInt16(kVK_UpArrow)), ("Down", UInt16(kVK_DownArrow)),
        ("Left", UInt16(kVK_LeftArrow)), ("Right", UInt16(kVK_RightArrow)),
        ("Return", UInt16(kVK_Return)), ("Tab", UInt16(kVK_Tab)),
        ("Shift", UInt16(kVK_Shift)), ("RShift", UInt16(kVK_RightShift)),
        ("Space", UInt16(kVK_Space)), ("Backspace", UInt16(kVK_Delete)),
        ("Delete", UInt16(kVK_ForwardDelete)), ("Escape", UInt16(kVK_Escape)),
        ("Home", UInt16(kVK_Home)), ("End", UInt16(kVK_End)),
        ("PageUp", UInt16(kVK_PageUp)), ("PageDown", UInt16(kVK_PageDown)),
        ("-", UInt16(kVK_ANSI_Minus)), ("=", UInt16(kVK_ANSI_Equal)),
        ("F1", UInt16(kVK_F1)), ("F2", UInt16(kVK_F2)), ("F3", UInt16(kVK_F3)),
        ("F4", UInt16(kVK_F4)), ("F5", UInt16(kVK_F5)), ("F6", UInt16(kVK_F6)),
        ("F7", UInt16(kVK_F7)), ("F8", UInt16(kVK_F8)), ("F9", UInt16(kVK_F9)),
        ("F10", UInt16(kVK_F10)), ("F11", UInt16(kVK_F11)), ("F12", UInt16(kVK_F12))
    ]

    public static func keyGlyph(for keyCode: UInt16) -> (short: String, full: String) {
        switch Int(keyCode) {
        case kVK_Return: return ("↵", "Return")
        case kVK_Tab: return ("⇥", "Tab")
        case kVK_Space: return ("␣", "Space")
        case kVK_Shift: return ("⇧", "Shift")
        case kVK_RightShift: return ("R⇧", "Right Shift")
        case kVK_Control: return ("⌃", "Control")
        case kVK_Option: return ("⌥", "Option")
        case kVK_UpArrow: return ("↑", "Up Arrow")
        case kVK_DownArrow: return ("↓", "Down Arrow")
        case kVK_LeftArrow: return ("←", "Left Arrow")
        case kVK_RightArrow: return ("→", "Right Arrow")
        case kVK_Escape: return ("⎋", "Escape")
        case kVK_Delete: return ("⌫", "Backspace")
        case kVK_ForwardDelete: return ("⌦", "Delete")
        case kVK_Home: return ("↖", "Home")
        case kVK_End: return ("↘", "End")
        case kVK_PageUp: return ("⇞", "Page Up")
        case kVK_PageDown: return ("⇟", "Page Down")
        case kVK_ANSI_Minus: return ("-", "Minus")
        case kVK_ANSI_Equal: return ("=", "Equal")
        case kVK_ANSI_LeftBracket: return ("[", "[")
        case kVK_ANSI_RightBracket: return ("]", "]")
        case kVK_ANSI_Semicolon: return (";", ";")
        case kVK_ANSI_Quote: return ("'", "'")
        case kVK_ANSI_Comma: return (",", ",")
        case kVK_ANSI_Period: return (".", ".")
        case kVK_ANSI_Slash: return ("/", "/")
        case kVK_ANSI_Backslash: return ("\\", "\\")
        case kVK_ANSI_Grave: return ("`", "`")
        default:
            if let match = selectableKeys.first(where: { $0.code == keyCode }) {
                return (match.label, match.label)
            }
            return ("#\(keyCode)", "Key \(keyCode)")
        }
    }
}
#endif

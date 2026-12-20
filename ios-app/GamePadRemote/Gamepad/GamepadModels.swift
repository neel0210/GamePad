import Foundation
import CoreGraphics

public enum ConsoleLayoutType: String, CaseIterable, Codable, Identifiable, Sendable {
    case `switch` = "SWITCH"
    case playstation = "PLAYSTATION"
    case pcXbox = "PC_XBOX"
    case nds = "NDS"
    case gba = "GBA"
    case gbGbc = "GB_GBC"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .switch: return "Switch"
        case .playstation: return "PlayStation"
        case .pcXbox: return "PC / Xbox"
        case .nds: return "DS / 3DS"
        case .gba: return "GBA"
        case .gbGbc: return "GB / GBC"
        }
    }
}

public enum ControlElementId: String, CaseIterable, Codable, Identifiable, Sendable {
    case dpad = "DPAD"
    case leftStick = "LEFT_STICK"
    case rightStick = "RIGHT_STICK"
    case a = "A"
    case b = "B"
    case x = "X"
    case y = "Y"
    case l = "L"
    case r = "R"
    case zl = "ZL"
    case zr = "ZR"
    case start = "START"
    case select = "SELECT"
    case l3 = "L3"
    case r3 = "R3"
    case home = "HOME"
    case ndsTouch = "NDS_TOUCH"
    case fastForward = "FAST_FORWARD"
    case saveState = "SAVE_STATE"
    case loadState = "LOAD_STATE"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .dpad: return "D-Pad"
        case .leftStick: return "L-Stick"
        case .rightStick: return "R-Stick"
        case .a: return "A"
        case .b: return "B"
        case .x: return "X"
        case .y: return "Y"
        case .l: return "L"
        case .r: return "R"
        case .zl: return "ZL"
        case .zr: return "ZR"
        case .start: return "START"
        case .select: return "SELECT"
        case .l3: return "L3"
        case .r3: return "R3"
        case .home: return "HOME"
        case .ndsTouch: return "Touch"
        case .fastForward: return "FF"
        case .saveState: return "Save"
        case .loadState: return "Load"
        }
    }

    public var buttonMask: UInt32 {
        switch self {
        case .a: return ButtonMask.a
        case .b: return ButtonMask.b
        case .x: return ButtonMask.x
        case .y: return ButtonMask.y
        case .l: return ButtonMask.l
        case .r: return ButtonMask.r
        case .zl: return ButtonMask.zl
        case .zr: return ButtonMask.zr
        case .start: return ButtonMask.start
        case .select: return ButtonMask.select
        case .home: return ButtonMask.home
        case .l3: return ButtonMask.l3
        case .r3: return ButtonMask.r3
        case .saveState: return ButtonMask.saveState
        case .loadState: return ButtonMask.loadState
        default: return 0
        }
    }

    public var isPill: Bool {
        switch self {
        case .start, .select, .l, .r, .zl, .zr: return true
        default: return false
        }
    }

    public var isStick: Bool {
        self == .leftStick || self == .rightStick
    }
}

public struct ControlPlacement: Codable, Equatable, Identifiable, Sendable {
    public let id: ControlElementId
    public var xNorm: CGFloat
    public var yNorm: CGFloat
    public var scale: CGFloat
    public var opacity: CGFloat

    public init(id: ControlElementId, xNorm: CGFloat, yNorm: CGFloat, scale: CGFloat = 1.0, opacity: CGFloat = 0.85) {
        self.id = id
        self.xNorm = xNorm
        self.yNorm = yNorm
        self.scale = scale
        self.opacity = opacity
    }
}

public struct SavedLayoutPreset: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let consoleType: ConsoleLayoutType
    public let placements: [ControlPlacement]
}

public struct ControllerProfileConfig: Codable, Equatable, Sendable {
    public var consoleType: ConsoleLayoutType
    public var leftHanded: Bool
    public var mirrored: Bool
    public var deadZone: CGFloat
    public var hapticsEnabled: Bool
    public var placements: [ControlPlacement]

    public init(
        consoleType: ConsoleLayoutType,
        leftHanded: Bool = false,
        mirrored: Bool = false,
        deadZone: CGFloat = 0.15,
        hapticsEnabled: Bool = true,
        placements: [ControlPlacement]
    ) {
        self.consoleType = consoleType
        self.leftHanded = leftHanded
        self.mirrored = mirrored
        self.deadZone = deadZone
        self.hapticsEnabled = hapticsEnabled
        self.placements = placements
    }
}

public enum ControllerLayoutEngine {
    public static func defaultPlacements(for type: ConsoleLayoutType, portrait: Bool = false, isPad: Bool = false) -> [ControlPlacement] {
        // On iPad landscape, keep controls comfortably inside thumb reach along the sides
        let stickLX: CGFloat = isPad ? 0.11 : (portrait ? 0.18 : 0.13)
        let dpadDualX: CGFloat = isPad ? 0.21 : (portrait ? 0.24 : 0.24)
        let rightStickX: CGFloat = isPad ? 0.79 : (portrait ? 0.71 : 0.71)
        let faceScale: CGFloat = isPad ? 1.12 : 1.0

        var base: [ControlPlacement] = [
            ControlPlacement(id: .dpad, xNorm: portrait ? 0.24 : (isPad ? 0.12 : 0.14), yNorm: portrait ? 0.77 : 0.66, scale: portrait ? 0.88 : faceScale),
            ControlPlacement(id: .a, xNorm: portrait ? 0.89 : (isPad ? 0.93 : 0.92), yNorm: portrait ? 0.58 : 0.52, scale: faceScale),
            ControlPlacement(id: .b, xNorm: portrait ? 0.78 : (isPad ? 0.86 : 0.84), yNorm: portrait ? 0.68 : 0.64, scale: faceScale),
            ControlPlacement(id: .select, xNorm: 0.42, yNorm: portrait ? 0.90 : 0.89, scale: 0.88),
            ControlPlacement(id: .start, xNorm: 0.58, yNorm: portrait ? 0.90 : 0.89, scale: 0.88),
            ControlPlacement(id: .saveState, xNorm: 0.38, yNorm: 0.18, scale: 0.80),
            ControlPlacement(id: .fastForward, xNorm: 0.48, yNorm: 0.18, scale: 0.80),
            ControlPlacement(id: .loadState, xNorm: 0.58, yNorm: 0.18, scale: 0.80)
        ]

        let isDualStick = type == .switch || type == .playstation || type == .pcXbox
        if type == .gba || type == .nds || isDualStick {
            base.append(ControlPlacement(id: .l, xNorm: portrait ? 0.10 : 0.09, yNorm: portrait ? 0.27 : 0.20, scale: 0.92))
            base.append(ControlPlacement(id: .r, xNorm: portrait ? 0.90 : 0.91, yNorm: portrait ? 0.27 : 0.20, scale: 0.92))
        }
        if type == .nds || isDualStick {
            base.append(ControlPlacement(id: .x, xNorm: portrait ? 0.78 : (isPad ? 0.86 : 0.84), yNorm: portrait ? 0.48 : 0.40, scale: faceScale))
            base.append(ControlPlacement(id: .y, xNorm: portrait ? 0.67 : (isPad ? 0.79 : 0.76), yNorm: portrait ? 0.58 : 0.52, scale: faceScale))
        }
        if type == .nds {
            base.append(ControlPlacement(id: .ndsTouch, xNorm: 0.50, yNorm: portrait ? 0.42 : 0.52, scale: isPad ? 1.25 : 1.0, opacity: 0.55))
        }
        if isDualStick {
            base.removeAll { $0.id == .dpad }
            if type == .playstation {
                base.append(ControlPlacement(id: .dpad, xNorm: stickLX, yNorm: portrait ? 0.54 : 0.48, scale: portrait ? 0.92 : faceScale))
                base.append(ControlPlacement(id: .leftStick, xNorm: dpadDualX, yNorm: portrait ? 0.78 : 0.75, scale: portrait ? 0.92 : faceScale))
            } else {
                base.append(ControlPlacement(id: .leftStick, xNorm: stickLX, yNorm: portrait ? 0.54 : 0.48, scale: portrait ? 1.0 : (isPad ? 1.15 : 1.05)))
                base.append(ControlPlacement(id: .dpad, xNorm: dpadDualX, yNorm: portrait ? 0.77 : 0.74, scale: isPad ? 0.98 : 0.88))
            }
            base.append(ControlPlacement(id: .rightStick, xNorm: rightStickX, yNorm: portrait ? 0.78 : 0.75, scale: portrait ? 0.88 : (isPad ? 1.05 : 0.92)))
            base.append(ControlPlacement(id: .zl, xNorm: portrait ? 0.23 : 0.21, yNorm: portrait ? 0.27 : 0.20, scale: 0.88))
            base.append(ControlPlacement(id: .zr, xNorm: portrait ? 0.77 : 0.79, yNorm: portrait ? 0.27 : 0.20, scale: 0.88))
            base.append(ControlPlacement(id: .home, xNorm: 0.50, yNorm: portrait ? 0.90 : 0.89, scale: 0.78))
            base.append(ControlPlacement(id: .l3, xNorm: isPad ? 0.34 : 0.36, yNorm: portrait ? 0.77 : 0.75, scale: 0.74))
            base.append(ControlPlacement(id: .r3, xNorm: isPad ? 0.66 : 0.59, yNorm: portrait ? 0.77 : 0.75, scale: 0.74))
        }
        return base
    }

    public static func responsiveControlScale(widthPt: CGFloat, layoutHeightPt: CGFloat) -> CGFloat {
        let s = min(1.0, min(layoutHeightPt / 360.0, widthPt / 760.0))
        return max(0.55, s)
    }

    public static func controlSizePt(id: ControlElementId, placementScale: CGFloat, sizeScale: CGFloat) -> CGSize {
        let base: CGFloat
        switch id {
        case .dpad: base = 118
        case .leftStick, .rightStick: base = 88
        case .ndsTouch: base = 210
        case .start, .select, .l3, .r3, .home, .fastForward, .saveState, .loadState: base = 48
        default: base = 58
        }
        let effective = placementScale * sizeScale
        let minSize = 48 * sizeScale
        let width = max(minSize, id.isPill ? base * effective * 1.45 : base * effective)
        let height: CGFloat
        if id == .ndsTouch {
            height = max(minSize, 155 * effective)
        } else if id.isPill {
            height = max(minSize, base * effective * 0.68)
        } else {
            height = width
        }
        return CGSize(width: width, height: height)
    }

    public static func applyMirrorOrLeftHanded(_ placements: [ControlPlacement], leftHanded: Bool, mirrored: Bool) -> [ControlPlacement] {
        guard leftHanded != mirrored else { return placements }
        return placements.map { p in
            var copy = p
            copy.xNorm = max(0.05, min(0.95, 1.0 - p.xNorm))
            return copy
        }
    }

    public static func resolveDpadMask(dx: CGFloat, dy: CGFloat, deadZone: CGFloat = 0.20) -> UInt32 {
        let mag = hypot(dx, dy)
        if mag < deadZone { return 0 }
        let angleDeg = atan2(Double(dy), Double(dx)) * 180.0 / .pi
        var mask: UInt32 = 0
        if angleDeg >= -67.5 && angleDeg <= 67.5 { mask |= ButtonMask.dpadRight }
        if angleDeg > 112.5 || angleDeg < -112.5 { mask |= ButtonMask.dpadLeft }
        if angleDeg >= 22.5 && angleDeg <= 157.5 { mask |= ButtonMask.dpadDown }
        if angleDeg >= -157.5 && angleDeg <= -22.5 { mask |= ButtonMask.dpadUp }
        return mask
    }

    public static func applyRadialDeadZone(x: CGFloat, y: CGFloat, deadZone: CGFloat, sensitivity: CGFloat = 1.0) -> (Int16, Int16) {
        let dz = max(0, min(0.9, deadZone))
        let mag = hypot(x, y)
        if mag <= dz || mag < 1e-5 { return (0, 0) }
        let scaled = max(0, min(1, ((mag - dz) / (1.0 - dz)) * sensitivity))
        let nx = (x / mag) * scaled
        let ny = (y / mag) * scaled
        let sx = Int16(max(Int(Int16.min), min(Int(Int16.max), Int((nx * CGFloat(Int16.max)).rounded()))))
        let sy = Int16(max(Int(Int16.min), min(Int(Int16.max), Int((ny * CGFloat(Int16.max)).rounded()))))
        return (sx, sy)
    }
}

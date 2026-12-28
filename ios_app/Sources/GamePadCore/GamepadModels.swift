import Foundation

public enum ConsoleLayoutType: String, CaseIterable, Codable, Sendable, Identifiable {
    case `switch` = "SWITCH"
    case playstation = "PLAYSTATION"
    case pcXbox = "PC_XBOX"
    case nds = "NDS"
    case gba = "GBA"
    case gbGbc = "GB_GBC"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .switch: return "Switch / Dual Stick"
        case .playstation: return "PlayStation"
        case .pcXbox: return "PC / Xbox"
        case .nds: return "DS / 3DS"
        case .gba: return "GBA"
        case .gbGbc: return "GB / GBC"
        }
    }
}

public enum ControlElementId: String, CaseIterable, Codable, Sendable, Identifiable {
    case dpad, leftStick, rightStick
    case a, b, x, y
    case l, r, zl, zr
    case start, select, home
    case l3, r3
    case saveState, loadState, screenshot, menu

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .dpad: return "D-Pad"
        case .leftStick: return "L"
        case .rightStick: return "R"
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
        case .home: return "HOME"
        case .l3: return "L3"
        case .r3: return "R3"
        case .saveState: return "Save"
        case .loadState: return "Load"
        case .screenshot: return "Shot"
        case .menu: return "Menu"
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
        case .screenshot: return ButtonMask.screenshot
        case .menu: return ButtonMask.menu
        case .dpad, .leftStick, .rightStick: return 0
        }
    }
}

public struct ControlPlacement: Codable, Equatable, Sendable, Identifiable {
    public let id: ControlElementId
    public var xNorm: Double
    public var yNorm: Double
    public var scale: Double
    public var opacity: Double

    public init(id: ControlElementId, xNorm: Double, yNorm: Double, scale: Double = 1.0, opacity: Double = 0.85) {
        self.id = id
        self.xNorm = xNorm
        self.yNorm = yNorm
        self.scale = scale
        self.opacity = opacity
    }
}

public enum ControllerLayoutEngine {
    public static func defaultPlacements(
        for type: ConsoleLayoutType,
        isPad: Bool = false,
        isPortrait: Bool = false
    ) -> [ControlPlacement] {
        if isPad {
            return isPortrait
                ? padPortraitPlacements(for: type)
                : padLandscapePlacements(for: type)
        }
        return phoneLandscapePlacements(for: type)
    }

    /// Ergonomic iPhone landscape placements tuned so controls never overlap on SE through Pro Max.
    private static func phoneLandscapePlacements(for type: ConsoleLayoutType) -> [ControlPlacement] {
        let isDual = (type == .switch || type == .playstation || type == .pcXbox)

        var base: [ControlPlacement] = [
            ControlPlacement(id: .a, xNorm: 0.915, yNorm: 0.56, scale: 0.96),
            ControlPlacement(id: .b, xNorm: 0.835, yNorm: 0.70, scale: 0.96),
            ControlPlacement(id: .select, xNorm: 0.39, yNorm: 0.89, scale: 0.84),
            ControlPlacement(id: .start, xNorm: 0.61, yNorm: 0.89, scale: 0.84),
            ControlPlacement(id: .saveState, xNorm: 0.41, yNorm: 0.21, scale: 0.74),
            ControlPlacement(id: .loadState, xNorm: 0.59, yNorm: 0.21, scale: 0.74),
        ]

        if type == .gba || type == .nds || isDual {
            base.append(ControlPlacement(id: .l, xNorm: 0.09, yNorm: 0.21, scale: 0.90))
            base.append(ControlPlacement(id: .r, xNorm: 0.91, yNorm: 0.21, scale: 0.90))
        }
        if type == .nds || isDual {
            base.append(ControlPlacement(id: .x, xNorm: 0.835, yNorm: 0.42, scale: 0.96))
            base.append(ControlPlacement(id: .y, xNorm: 0.755, yNorm: 0.56, scale: 0.96))
        }
        if isDual {
            if type == .playstation {
                base.append(ControlPlacement(id: .dpad, xNorm: 0.125, yNorm: 0.47, scale: 0.92))
                base.append(ControlPlacement(id: .leftStick, xNorm: 0.255, yNorm: 0.75, scale: 0.92))
            } else {
                base.append(ControlPlacement(id: .leftStick, xNorm: 0.125, yNorm: 0.47, scale: 0.94))
                base.append(ControlPlacement(id: .dpad, xNorm: 0.255, yNorm: 0.75, scale: 0.88))
            }
            base.append(ControlPlacement(id: .rightStick, xNorm: 0.695, yNorm: 0.78, scale: 0.90))
            base.append(ControlPlacement(id: .zl, xNorm: 0.22, yNorm: 0.21, scale: 0.86))
            base.append(ControlPlacement(id: .zr, xNorm: 0.78, yNorm: 0.21, scale: 0.86))
            base.append(ControlPlacement(id: .home, xNorm: 0.50, yNorm: 0.89, scale: 0.76))
            base.append(ControlPlacement(id: .l3, xNorm: 0.42, yNorm: 0.66, scale: 0.74))
            base.append(ControlPlacement(id: .r3, xNorm: 0.58, yNorm: 0.66, scale: 0.74))
        } else {
            base.append(ControlPlacement(id: .dpad, xNorm: 0.14, yNorm: 0.61, scale: 0.96))
        }
        return base
    }

    /// Ergonomic iPad landscape placements clustered in the lower-left and lower-right thumb zones
    /// so face clusters and sticks stay within natural reach on 8.3" through 13" screens.
    private static func padLandscapePlacements(for type: ConsoleLayoutType) -> [ControlPlacement] {
        let isDual = (type == .switch || type == .playstation || type == .pcXbox)

        var base: [ControlPlacement] = [
            ControlPlacement(id: .a, xNorm: 0.92, yNorm: 0.62, scale: 1.0),
            ControlPlacement(id: .b, xNorm: 0.86, yNorm: 0.71, scale: 1.0),
            ControlPlacement(id: .select, xNorm: 0.41, yNorm: 0.90, scale: 0.86),
            ControlPlacement(id: .start, xNorm: 0.59, yNorm: 0.90, scale: 0.86),
            ControlPlacement(id: .saveState, xNorm: 0.43, yNorm: 0.19, scale: 0.80),
            ControlPlacement(id: .loadState, xNorm: 0.57, yNorm: 0.19, scale: 0.80),
        ]

        if type == .gba || type == .nds || isDual {
            base.append(ControlPlacement(id: .l, xNorm: 0.09, yNorm: 0.34, scale: 0.96))
            base.append(ControlPlacement(id: .r, xNorm: 0.91, yNorm: 0.34, scale: 0.96))
        }
        if type == .nds || isDual {
            base.append(ControlPlacement(id: .x, xNorm: 0.86, yNorm: 0.53, scale: 1.0))
            base.append(ControlPlacement(id: .y, xNorm: 0.80, yNorm: 0.62, scale: 1.0))
        }
        if isDual {
            if type == .playstation {
                base.append(ControlPlacement(id: .dpad, xNorm: 0.12, yNorm: 0.57, scale: 0.98))
                base.append(ControlPlacement(id: .leftStick, xNorm: 0.23, yNorm: 0.78, scale: 0.98))
            } else {
                base.append(ControlPlacement(id: .leftStick, xNorm: 0.12, yNorm: 0.57, scale: 1.0))
                base.append(ControlPlacement(id: .dpad, xNorm: 0.23, yNorm: 0.78, scale: 0.94))
            }
            base.append(ControlPlacement(id: .rightStick, xNorm: 0.74, yNorm: 0.80, scale: 0.98))
            base.append(ControlPlacement(id: .zl, xNorm: 0.19, yNorm: 0.34, scale: 0.92))
            base.append(ControlPlacement(id: .zr, xNorm: 0.81, yNorm: 0.34, scale: 0.92))
            base.append(ControlPlacement(id: .home, xNorm: 0.50, yNorm: 0.90, scale: 0.82))
            base.append(ControlPlacement(id: .l3, xNorm: 0.43, yNorm: 0.76, scale: 0.78))
            base.append(ControlPlacement(id: .r3, xNorm: 0.57, yNorm: 0.76, scale: 0.78))
        } else {
            base.append(ControlPlacement(id: .dpad, xNorm: 0.14, yNorm: 0.66, scale: 1.04))
        }
        return base
    }

    /// Ergonomic iPad portrait placements anchored to the lower half of the display.
    private static func padPortraitPlacements(for type: ConsoleLayoutType) -> [ControlPlacement] {
        let isDual = (type == .switch || type == .playstation || type == .pcXbox)

        var base: [ControlPlacement] = [
            ControlPlacement(id: .a, xNorm: 0.90, yNorm: 0.72, scale: 0.96),
            ControlPlacement(id: .b, xNorm: 0.82, yNorm: 0.78, scale: 0.96),
            ControlPlacement(id: .select, xNorm: 0.38, yNorm: 0.92, scale: 0.82),
            ControlPlacement(id: .start, xNorm: 0.62, yNorm: 0.92, scale: 0.82),
            ControlPlacement(id: .saveState, xNorm: 0.40, yNorm: 0.48, scale: 0.76),
            ControlPlacement(id: .loadState, xNorm: 0.60, yNorm: 0.48, scale: 0.76),
        ]

        if type == .gba || type == .nds || isDual {
            base.append(ControlPlacement(id: .l, xNorm: 0.11, yNorm: 0.55, scale: 0.92))
            base.append(ControlPlacement(id: .r, xNorm: 0.89, yNorm: 0.55, scale: 0.92))
        }
        if type == .nds || isDual {
            base.append(ControlPlacement(id: .x, xNorm: 0.82, yNorm: 0.66, scale: 0.96))
            base.append(ControlPlacement(id: .y, xNorm: 0.74, yNorm: 0.72, scale: 0.96))
        }
        if isDual {
            if type == .playstation {
                base.append(ControlPlacement(id: .dpad, xNorm: 0.15, yNorm: 0.69, scale: 0.94))
                base.append(ControlPlacement(id: .leftStick, xNorm: 0.28, yNorm: 0.83, scale: 0.94))
            } else {
                base.append(ControlPlacement(id: .leftStick, xNorm: 0.15, yNorm: 0.69, scale: 0.96))
                base.append(ControlPlacement(id: .dpad, xNorm: 0.28, yNorm: 0.83, scale: 0.90))
            }
            base.append(ControlPlacement(id: .rightStick, xNorm: 0.71, yNorm: 0.84, scale: 0.94))
            base.append(ControlPlacement(id: .zl, xNorm: 0.24, yNorm: 0.55, scale: 0.88))
            base.append(ControlPlacement(id: .zr, xNorm: 0.76, yNorm: 0.55, scale: 0.88))
            base.append(ControlPlacement(id: .home, xNorm: 0.50, yNorm: 0.92, scale: 0.78))
            base.append(ControlPlacement(id: .l3, xNorm: 0.42, yNorm: 0.83, scale: 0.74))
            base.append(ControlPlacement(id: .r3, xNorm: 0.58, yNorm: 0.83, scale: 0.74))
        } else {
            base.append(ControlPlacement(id: .dpad, xNorm: 0.16, yNorm: 0.74, scale: 1.0))
        }
        return base
    }

    public static func mergePlacements(
        defaults: [ControlPlacement],
        saved: [ControlPlacement]
    ) -> [ControlPlacement] {
        guard !saved.isEmpty else { return defaults }
        let byId = Dictionary(uniqueKeysWithValues: saved.map { ($0.id, $0) })
        return defaults.map { byId[$0.id] ?? $0 }
    }

    public static func resolveDpadMask(dx: Double, dy: Double, deadZone: Double = 0.20) -> UInt32 {
        let mag = hypot(dx, dy)
        if mag < deadZone { return 0 }
        let deg = atan2(dy, dx) * 180.0 / .pi
        var mask: UInt32 = 0
        if deg >= -67.5 && deg <= 67.5 { mask |= ButtonMask.dpadRight }
        if deg > 112.5 || deg < -112.5 { mask |= ButtonMask.dpadLeft }
        if deg >= 22.5 && deg <= 157.5 { mask |= ButtonMask.dpadDown }
        if deg <= -22.5 && deg >= -157.5 { mask |= ButtonMask.dpadUp }
        return mask
    }

    public static func applyDeadZone(_ value: Double, deadZone: Double) -> Double {
        let clamped = max(-1.0, min(1.0, value))
        let dz = max(0.0, min(0.5, deadZone))
        let absV = abs(clamped)
        if absV < dz { return 0.0 }
        let scaled = (absV - dz) / (1.0 - dz)
        return clamped < 0 ? -scaled : scaled
    }

    public static func toAxisInt16(_ value: Double) -> Int16 {
        let clamped = max(-1.0, min(1.0, value))
        return Int16((clamped * 32767.0).rounded())
    }
}

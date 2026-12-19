import CoreGraphics
import Foundation

/// Layout/profile model ported from the Android client
/// (`GamepadModels.kt`, `GameProfiles.kt`) so both clients present the same
/// consoles, controls, placements, and macro shortcuts.

public enum ConsoleLayoutType: String, CaseIterable, Codable, Identifiable {
    case switchLayout = "SWITCH"
    case playStation = "PLAYSTATION"
    case pcXbox = "PC_XBOX"
    case nds = "NDS"
    case gba = "GBA"
    case gbGbc = "GB_GBC"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .switchLayout: return "Switch / Dual Stick"
        case .playStation: return "PlayStation"
        case .pcXbox: return "PC / Xbox"
        case .nds: return "DS / 3DS"
        case .gba: return "GBA"
        case .gbGbc: return "GB / GBC"
        }
    }

    public var isDualStick: Bool {
        self == .switchLayout || self == .playStation || self == .pcXbox
    }
}

public enum ControlElementId: String, CaseIterable, Codable, Identifiable {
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
    case screenshot = "SCREENSHOT"
    case menu = "MENU"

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
        case .ndsTouch: return "Touch Screen"
        case .fastForward: return "FF"
        case .saveState: return "Save"
        case .loadState: return "Load"
        case .screenshot: return "Shot"
        case .menu: return "Menu"
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .dpad: return "Directional pad"
        case .leftStick: return "Left stick"
        case .rightStick: return "Right stick"
        case .ndsTouch: return "DS touch screen"
        case .fastForward: return "Fast forward"
        case .saveState: return "Save state"
        case .loadState: return "Load state"
        case .screenshot: return "Screenshot"
        default: return label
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
        case .l3: return ButtonMask.l3
        case .r3: return ButtonMask.r3
        case .home: return ButtonMask.home
        case .saveState: return ButtonMask.saveState
        case .loadState: return ButtonMask.loadState
        case .screenshot: return ButtonMask.screenshot
        case .menu: return ButtonMask.menu
        case .dpad, .leftStick, .rightStick, .ndsTouch, .fastForward:
            return 0
        }
    }

    public var isPill: Bool {
        switch self {
        case .start, .select, .l, .r, .zl, .zr: return true
        default: return false
        }
    }

    public var isTrigger: Bool {
        self == .l || self == .r || self == .zl || self == .zr
    }
}

public struct ControlPlacement: Codable, Equatable, Identifiable {
    public var id: ControlElementId
    /// Center position, normalized 0...1 across the layout area.
    public var xNorm: Double
    public var yNorm: Double
    public var scale: Double
    public var opacity: Double

    public init(
        id: ControlElementId,
        xNorm: Double,
        yNorm: Double,
        scale: Double = 1.0,
        opacity: Double = 0.75
    ) {
        self.id = id
        self.xNorm = xNorm
        self.yNorm = yNorm
        self.scale = scale
        self.opacity = opacity
    }
}

public struct ControllerProfileConfig: Codable, Equatable {
    public var consoleType: ConsoleLayoutType
    public var leftHanded: Bool = false
    public var mirrored: Bool = false
    public var deadZone: Double = 0.15
    public var hapticsEnabled: Bool = true
    public var placements: [ControlPlacement]

    public init(
        consoleType: ConsoleLayoutType,
        leftHanded: Bool = false,
        mirrored: Bool = false,
        deadZone: Double = 0.15,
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
    public static func defaultPlacements(
        type: ConsoleLayoutType,
        portrait: Bool = false
    ) -> [ControlPlacement] {
        var base: [ControlPlacement] = [
            ControlPlacement(id: .dpad, xNorm: portrait ? 0.24 : 0.14, yNorm: portrait ? 0.77 : 0.66, scale: portrait ? 0.88 : 1.0),
            ControlPlacement(id: .a, xNorm: portrait ? 0.89 : 0.92, yNorm: portrait ? 0.58 : 0.52),
            ControlPlacement(id: .b, xNorm: portrait ? 0.78 : 0.84, yNorm: portrait ? 0.68 : 0.64),
            ControlPlacement(id: .select, xNorm: 0.42, yNorm: portrait ? 0.90 : 0.89, scale: 0.85),
            ControlPlacement(id: .start, xNorm: 0.58, yNorm: portrait ? 0.90 : 0.89, scale: 0.85),
            ControlPlacement(id: .saveState, xNorm: 0.38, yNorm: 0.18, scale: 0.78),
            ControlPlacement(id: .fastForward, xNorm: 0.48, yNorm: 0.18, scale: 0.78),
            ControlPlacement(id: .loadState, xNorm: 0.58, yNorm: 0.18, scale: 0.78)
        ]
        let dual = type.isDualStick
        if type == .gba || type == .nds || dual {
            base.append(ControlPlacement(id: .l, xNorm: portrait ? 0.10 : 0.09, yNorm: portrait ? 0.27 : 0.20, scale: 0.9))
            base.append(ControlPlacement(id: .r, xNorm: portrait ? 0.90 : 0.91, yNorm: portrait ? 0.27 : 0.20, scale: 0.9))
        }
        if type == .nds || dual {
            base.append(ControlPlacement(id: .x, xNorm: portrait ? 0.78 : 0.84, yNorm: portrait ? 0.48 : 0.40))
            base.append(ControlPlacement(id: .y, xNorm: portrait ? 0.67 : 0.76, yNorm: portrait ? 0.58 : 0.52))
        }
        if type == .nds {
            base.append(ControlPlacement(id: .ndsTouch, xNorm: 0.50, yNorm: portrait ? 0.42 : 0.52, opacity: 0.35))
        }
        if dual {
            base.removeAll { $0.id == .dpad }
            if type == .playStation {
                base.append(ControlPlacement(id: .dpad, xNorm: portrait ? 0.18 : 0.13, yNorm: portrait ? 0.54 : 0.48, scale: portrait ? 0.92 : 0.98))
                base.append(ControlPlacement(id: .leftStick, xNorm: portrait ? 0.28 : 0.27, yNorm: portrait ? 0.78 : 0.75, scale: portrait ? 0.92 : 0.95))
            } else {
                base.append(ControlPlacement(id: .leftStick, xNorm: portrait ? 0.18 : 0.13, yNorm: portrait ? 0.54 : 0.48, scale: portrait ? 1.0 : 1.05))
                base.append(ControlPlacement(id: .dpad, xNorm: 0.24, yNorm: portrait ? 0.77 : 0.74, scale: 0.88))
            }
            base.append(ControlPlacement(id: .rightStick, xNorm: 0.71, yNorm: portrait ? 0.78 : 0.75, scale: portrait ? 0.88 : 0.92))
            base.append(ControlPlacement(id: .zl, xNorm: portrait ? 0.23 : 0.21, yNorm: portrait ? 0.27 : 0.20, scale: 0.85))
            base.append(ControlPlacement(id: .zr, xNorm: portrait ? 0.77 : 0.79, yNorm: portrait ? 0.27 : 0.20, scale: 0.85))
            base.append(ControlPlacement(id: .home, xNorm: 0.50, yNorm: portrait ? 0.90 : 0.89, scale: 0.75))
            base.append(ControlPlacement(id: .l3, xNorm: portrait ? 0.38 : 0.36, yNorm: portrait ? 0.77 : 0.75, scale: 0.72))
            base.append(ControlPlacement(id: .r3, xNorm: portrait ? 0.58 : 0.59, yNorm: portrait ? 0.77 : 0.75, scale: 0.72))
        }
        return base
    }

    /// Scale applied to every control so normalized placements with fixed
    /// point sizes stay overlap-free on shorter/narrower screens. Never
    /// scales up beyond the designed sizes on large (iPad) screens, where a
    /// modest upscale keeps controls thumb-sized in split view and full
    /// screen alike.
    public static func responsiveControlScale(width: CGFloat, layoutHeight: CGFloat) -> CGFloat {
        let fit = min(layoutHeight / 360, width / 560)
        return min(1.25, max(0.55, fit))
    }

    public static func controlSize(
        id: ControlElementId,
        placementScale: Double,
        sizeScale: CGFloat
    ) -> CGSize {
        let base: CGFloat
        switch id {
        case .dpad: base = 118
        case .leftStick, .rightStick: base = 88
        case .ndsTouch: base = 210
        case .start, .select, .l3, .r3, .home, .fastForward, .saveState, .loadState:
            base = 48
        default: base = 58
        }
        let effective = CGFloat(placementScale) * sizeScale
        let minSize = 48 * sizeScale
        let width = max(id.isPill ? base * effective * 1.45 : base * effective, minSize)
        let height: CGFloat
        if id == .ndsTouch {
            height = max(155 * effective, minSize)
        } else if id.isPill {
            height = max(base * effective * 0.68, minSize)
        } else {
            height = width
        }
        return CGSize(width: width, height: height)
    }

    public static func applyMirrorOrLeftHanded(
        placements: [ControlPlacement],
        leftHanded: Bool,
        mirrored: Bool
    ) -> [ControlPlacement] {
        guard leftHanded != mirrored else { return placements }
        return placements.map { placement in
            var copy = placement
            copy.xNorm = min(0.95, max(0.05, 1 - placement.xNorm))
            return copy
        }
    }

    /// 8-way D-pad direction bitmask from a normalized offset (+Y down),
    /// supporting diagonal sliding and a configurable dead zone.
    public static func resolveDpadMask(dx: Double, dy: Double, deadZone: Double = 0.20) -> UInt32 {
        let magnitude = (dx * dx + dy * dy).squareRoot()
        if magnitude < deadZone { return 0 }
        let angleDeg = atan2(dy, dx) * 180 / Double.pi
        var mask: UInt32 = 0
        if angleDeg >= -67.5 && angleDeg <= 67.5 { mask |= ButtonMask.dpadRight }
        if angleDeg > 112.5 || angleDeg < -112.5 { mask |= ButtonMask.dpadLeft }
        if angleDeg >= 22.5 && angleDeg <= 157.5 { mask |= ButtonMask.dpadDown }
        if angleDeg >= -157.5 && angleDeg <= -22.5 { mask |= ButtonMask.dpadUp }
        return mask
    }

    /// Radial dead zone for an analog stick axis pair (-1...1).
    public static func applyRadialDeadZone(
        x: Double,
        y: Double,
        deadZone: Double,
        sensitivity: Double = 1.0
    ) -> (x: Int16, y: Int16) {
        let dz = min(0.9, max(0, deadZone))
        let magnitude = (x * x + y * y).squareRoot()
        if magnitude <= dz || magnitude < 1e-5 { return (0, 0) }
        let scaled = min(1, max(0, ((magnitude - dz) / (1 - dz)) * sensitivity))
        let nx = (x / magnitude) * scaled
        let ny = (y / magnitude) * scaled
        let sx = Int16(clamping: Int((nx * 32767).rounded()))
        let sy = Int16(clamping: Int((ny * 32767).rounded()))
        return (sx, sy)
    }
}

public enum GameShortcut: String, CaseIterable, Identifiable {
    case bag, party, index, map

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .bag: return "Bag"
        case .party: return "Party"
        case .index: return "Index"
        case .map: return "Map"
        }
    }
}

public struct MacroStep: Codable, Equatable {
    public var buttonMask: UInt32
    public var durationMs: UInt64

    public init(buttonMask: UInt32, durationMs: UInt64) {
        self.buttonMask = buttonMask
        self.durationMs = durationMs
    }
}

public struct GameProfile: Identifiable {
    public var id: String
    public var title: String
    public var matchKeywords: [String]
    public var consoleType: ConsoleLayoutType
    public var fastForwardDefaultToggle: Bool = true
    public var shortcuts: [GameShortcut: [MacroStep]]
}

public enum GameProfileCatalog {
    public static let allProfiles: [GameProfile] = [
        GameProfile(id: "standard", title: "Universal / Standard", matchKeywords: [], consoleType: .switchLayout, shortcuts: [:]),
        GameProfile(
            id: "gen9_sv", title: "Scarlet / Violet",
            matchKeywords: ["scarlet", "violet", "violate", "gen 9", "gen9", "paldea", "sv"],
            consoleType: .switchLayout, shortcuts: switchOpenWorldShortcuts()
        ),
        GameProfile(
            id: "gen8_pla", title: "Legends: Arceus",
            matchKeywords: ["arceus", "arcues", "legends arceus"],
            consoleType: .switchLayout,
            shortcuts: [
                .bag: [MacroStep(buttonMask: ButtonMask.dpadUp, durationMs: 60)],
                .party: [
                    MacroStep(buttonMask: ButtonMask.dpadUp, durationMs: 60),
                    MacroStep(buttonMask: ButtonMask.zr, durationMs: 60)
                ],
                .index: [MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60)],
                .map: [MacroStep(buttonMask: ButtonMask.select, durationMs: 60)]
            ]
        ),
        GameProfile(
            id: "gen9_plza", title: "Legends: Z-A",
            matchKeywords: ["z-a", "za", "legends z-a"],
            consoleType: .switchLayout, shortcuts: switchOpenWorldShortcuts()
        ),
        GameProfile(
            id: "gen8_swsh", title: "Sword / Shield",
            matchKeywords: ["sword", "shield"],
            consoleType: .switchLayout, shortcuts: switchMenuShortcuts()
        ),
        GameProfile(
            id: "gen8_bdsp", title: "Brilliant Diamond / Shining Pearl",
            matchKeywords: ["brilliant diamond", "shining pearl", "bdsp"],
            consoleType: .switchLayout, shortcuts: switchMenuShortcuts()
        ),
        GameProfile(
            id: "gen7_usum", title: "Ultra Sun / Ultra Moon",
            matchKeywords: ["ultra sun", "ultra moon", "usum"],
            consoleType: .nds, shortcuts: ds3dsShortcuts()
        ),
        GameProfile(
            id: "gen7_sm", title: "Sun / Moon",
            matchKeywords: ["sun", "moon"],
            consoleType: .nds, shortcuts: ds3dsShortcuts()
        )
    ]

    public static func detect(forGameTitle title: String) -> GameProfile? {
        let lower = title.lowercased()
        var best: (profile: GameProfile, keywordLength: Int)?
        for profile in allProfiles {
            for keyword in profile.matchKeywords where lower.contains(keyword) {
                if best == nil || keyword.count > best!.keywordLength {
                    best = (profile, keyword.count)
                }
            }
        }
        return best?.profile
    }

    private static func switchOpenWorldShortcuts() -> [GameShortcut: [MacroStep]] {
        [
            .bag: [
                MacroStep(buttonMask: ButtonMask.x, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.a, durationMs: 60)
            ],
            .party: [
                MacroStep(buttonMask: ButtonMask.x, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.dpadLeft, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.a, durationMs: 60)
            ],
            .index: [MacroStep(buttonMask: ButtonMask.select, durationMs: 60)],
            .map: [MacroStep(buttonMask: ButtonMask.y, durationMs: 60)]
        ]
    }

    private static func switchMenuShortcuts() -> [GameShortcut: [MacroStep]] {
        [
            .index: [
                MacroStep(buttonMask: ButtonMask.x, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.a, durationMs: 60)
            ],
            .party: [
                MacroStep(buttonMask: ButtonMask.x, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.dpadRight, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.a, durationMs: 60)
            ],
            .bag: [
                MacroStep(buttonMask: ButtonMask.x, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.a, durationMs: 60)
            ],
            .map: [
                MacroStep(buttonMask: ButtonMask.x, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.dpadRight, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.a, durationMs: 60)
            ]
        ]
    }

    private static func ds3dsShortcuts() -> [GameShortcut: [MacroStep]] {
        [
            .index: [
                MacroStep(buttonMask: ButtonMask.x, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.a, durationMs: 60)
            ],
            .party: [
                MacroStep(buttonMask: ButtonMask.x, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.dpadRight, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.a, durationMs: 60)
            ],
            .bag: [
                MacroStep(buttonMask: ButtonMask.x, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60),
                MacroStep(buttonMask: ButtonMask.a, durationMs: 60)
            ],
            .map: [MacroStep(buttonMask: ButtonMask.y, durationMs: 60)]
        ]
    }
}


extension ControlPlacement {
    private enum CodingKeys: String, CodingKey { case id, xNorm, yNorm, scale, opacity }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(ControlElementId.self, forKey: .id)
        xNorm = try c.decodeIfPresent(Double.self, forKey: .xNorm) ?? 0.5
        yNorm = try c.decodeIfPresent(Double.self, forKey: .yNorm) ?? 0.5
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1.0
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.75
    }
}

extension ControllerProfileConfig {
    private enum CodingKeys: String, CodingKey {
        case consoleType, leftHanded, mirrored, deadZone, hapticsEnabled, placements
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        consoleType = try c.decodeIfPresent(ConsoleLayoutType.self, forKey: .consoleType) ?? .switchLayout
        leftHanded = try c.decodeIfPresent(Bool.self, forKey: .leftHanded) ?? false
        mirrored = try c.decodeIfPresent(Bool.self, forKey: .mirrored) ?? false
        deadZone = try c.decodeIfPresent(Double.self, forKey: .deadZone) ?? 0.15
        hapticsEnabled = try c.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? true
        placements = try c.decodeIfPresent([ControlPlacement].self, forKey: .placements) ?? []
    }
}

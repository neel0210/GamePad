import Foundation

// MARK: - Gyro Enums (exact Android `GyroMath.kt`)

public enum GyroActivation: String, CaseIterable, Codable, Sendable, Identifiable {
    case always = "ALWAYS"
    case zl = "ZL"
    case zr = "ZR"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .always: return "Always"
        case .zl: return "ZL held"
        case .zr: return "ZR held"
        }
    }
}

public enum GyroTarget: String, CaseIterable, Codable, Sendable, Identifiable {
    case rightStick = "RIGHT_STICK"
    case mouse = "MOUSE"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .rightStick: return "Right stick"
        case .mouse: return "Mouse"
        }
    }
}

// MARK: - Game Profiles & Shortcuts (exact Android `GameProfiles.kt`)

public enum GameShortcut: String, CaseIterable, Codable, Sendable, Identifiable {
    case bag = "BAG"
    case party = "PARTY"
    case index = "INDEX"
    case map = "MAP"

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

public struct MacroStep: Codable, Equatable, Sendable {
    public let buttonMask: UInt32
    public let durationMs: Int

    public init(buttonMask: UInt32, durationMs: Int) {
        self.buttonMask = buttonMask
        self.durationMs = max(16, min(60_000, durationMs))
    }
}

public struct GameProfile: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let matchKeywords: [String]
    public let consoleType: ConsoleLayoutType
    public let shortcuts: [GameShortcut: [MacroStep]]

    public init(
        id: String,
        title: String,
        matchKeywords: [String],
        consoleType: ConsoleLayoutType,
        shortcuts: [GameShortcut: [MacroStep]]
    ) {
        self.id = id
        self.title = title
        self.matchKeywords = matchKeywords
        self.consoleType = consoleType
        self.shortcuts = shortcuts
    }
}

public enum GameProfileCatalog {
    public static let allProfiles: [GameProfile] = [
        GameProfile(
            id: "standard",
            title: "Universal / Standard",
            matchKeywords: [],
            consoleType: .switch,
            shortcuts: [:]
        ),
        GameProfile(
            id: "gen9_sv",
            title: "Scarlet / Violet",
            matchKeywords: ["scarlet", "violet", "gen 9", "gen9", "sv"],
            consoleType: .switch,
            shortcuts: switchOpenWorldShortcuts()
        ),
        GameProfile(
            id: "gen8_pla",
            title: "Legends",
            matchKeywords: ["legends"],
            consoleType: .switch,
            shortcuts: [
                .bag: [MacroStep(buttonMask: ButtonMask.dpadUp, durationMs: 60)],
                .party: [MacroStep(buttonMask: ButtonMask.dpadUp, durationMs: 60), MacroStep(buttonMask: ButtonMask.zr, durationMs: 60)],
                .index: [MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60)],
                .map: [MacroStep(buttonMask: ButtonMask.select, durationMs: 60)]
            ]
        ),
        GameProfile(
            id: "gen9_plza",
            title: "Legends: Z-A",
            matchKeywords: ["z-a", "za", "legends z-a"],
            consoleType: .switch,
            shortcuts: switchOpenWorldShortcuts()
        ),
        GameProfile(
            id: "gen8_swsh",
            title: "Sword / Shield",
            matchKeywords: ["sword", "shield"],
            consoleType: .switch,
            shortcuts: switchMenuShortcuts()
        ),
        GameProfile(
            id: "gen8_bdsp",
            title: "Brilliant Diamond / Shining Pearl",
            matchKeywords: ["brilliant diamond", "shining pearl", "bdsp"],
            consoleType: .switch,
            shortcuts: switchMenuShortcuts()
        ),
        GameProfile(
            id: "gen7_usum",
            title: "Ultra Sun / Ultra Moon",
            matchKeywords: ["ultra sun", "ultra moon", "usum"],
            consoleType: .nds,
            shortcuts: ds3dsShortcuts()
        ),
        GameProfile(
            id: "gen7_sm",
            title: "Sun / Moon",
            matchKeywords: ["sun", "moon"],
            consoleType: .nds,
            shortcuts: ds3dsShortcuts()
        )
    ]

    public static func detectForGameTitle(_ title: String) -> GameProfile? {
        let lower = title.lowercased()
        var best: (GameProfile, Int)?
        for profile in allProfiles {
            for kw in profile.matchKeywords where lower.contains(kw) {
                if best == nil || kw.count > best!.1 {
                    best = (profile, kw.count)
                }
            }
        }
        return best?.0
    }

    private static func switchOpenWorldShortcuts() -> [GameShortcut: [MacroStep]] {
        [
            .bag: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
            .party: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadLeft, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
            .index: [MacroStep(buttonMask: ButtonMask.select, durationMs: 60)],
            .map: [MacroStep(buttonMask: ButtonMask.y, durationMs: 60)]
        ]
    }

    private static func switchMenuShortcuts() -> [GameShortcut: [MacroStep]] {
        [
            .index: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
            .party: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadRight, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
            .bag: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
            .map: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadRight, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)]
        ]
    }

    private static func ds3dsShortcuts() -> [GameShortcut: [MacroStep]] {
        [
            .index: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
            .party: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadRight, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
            .bag: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
            .map: [MacroStep(buttonMask: ButtonMask.y, durationMs: 60)]
        ]
    }
}

// MARK: - Layout Preset & Cross-Platform JSON Codec (exact Android `LayoutPreset.kt` + `PresetCodec.kt`)

public struct LayoutPreset: Codable, Equatable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let consoleType: ConsoleLayoutType
    public let leftHanded: Bool
    public let mirrored: Bool
    public let deadZone: Double
    public let stickSensitivity: Double
    public let remoteTheme: RemoteThemeId
    public let placements: [ControlPlacement]
    public let gameTitle: String?
    public let macroSteps: [MacroStep]

    public init(
        name: String,
        consoleType: ConsoleLayoutType,
        leftHanded: Bool,
        mirrored: Bool = false,
        deadZone: Double,
        stickSensitivity: Double,
        remoteTheme: RemoteThemeId,
        placements: [ControlPlacement],
        gameTitle: String? = nil,
        macroSteps: [MacroStep] = []
    ) {
        self.name = name
        self.consoleType = consoleType
        self.leftHanded = leftHanded
        self.mirrored = mirrored
        self.deadZone = deadZone
        self.stickSensitivity = stickSensitivity
        self.remoteTheme = remoteTheme
        self.placements = placements
        self.gameTitle = gameTitle
        self.macroSteps = macroSteps
    }
}

public enum PresetCodecError: LocalizedError, Sendable {
    case invalidJson(String)

    public var errorDescription: String? {
        switch self {
        case .invalidJson(let msg): return msg
        }
    }
}

public enum PresetCodec {
    public static let schemaVersion = 1

    public static func exportFileName(for name: String) -> String {
        let slug = name.lowercased().map { ch -> Character in
            (ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_")) ? ch : "-"
        }
        let clean = String(slug).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return "gamepad-preset-\(clean.isEmpty ? "custom" : clean).json"
    }

    public static func encode(_ preset: LayoutPreset) throws -> Data {
        var root: [String: Any] = [
            "schemaVersion": schemaVersion,
            "name": preset.name,
            "consoleType": preset.consoleType.rawValue,
            "leftHanded": preset.leftHanded,
            "mirrored": preset.mirrored,
            "deadZone": preset.deadZone,
            "stickSensitivity": preset.stickSensitivity,
            "remoteTheme": preset.remoteTheme.rawValue,
            "placements": preset.placements.map { p -> [String: Any] in
                [
                    "id": p.id.androidKey,
                    "x": p.xNorm,
                    "y": p.yNorm,
                    "scale": p.scale,
                    "opacity": p.opacity
                ]
            },
            "macroSteps": preset.macroSteps.map { s -> [String: Any] in
                [
                    "buttonMask": Int(s.buttonMask),
                    "durationMs": s.durationMs
                ]
            }
        ]
        if let game = preset.gameTitle, !game.isEmpty {
            root["gameTitle"] = game
        }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    public static func decode(_ data: Data) throws -> LayoutPreset {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PresetCodecError.invalidJson("Not a valid preset JSON file.")
        }
        if let ver = obj["schemaVersion"] as? Int, ver > schemaVersion {
            throw PresetCodecError.invalidJson("Preset version \(ver) is newer than supported (\(schemaVersion)).")
        }
        let rawName = (obj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = String(rawName.prefix(40))
        guard !name.isEmpty else {
            throw PresetCodecError.invalidJson("Preset is missing a name.")
        }
        let consoleType = (obj["consoleType"] as? String).flatMap { ConsoleLayoutType(rawValue: $0) } ?? .switch
        let leftHanded = obj["leftHanded"] as? Bool ?? false
        let mirrored = obj["mirrored"] as? Bool ?? false
        let deadZone = max(0.05, min(0.35, (obj["deadZone"] as? NSNumber)?.doubleValue ?? 0.14))
        let stickSens = max(0.5, min(2.0, (obj["stickSensitivity"] as? NSNumber)?.doubleValue ?? 1.0))
        let theme = RemoteThemeId.fromStored(obj["remoteTheme"] as? String) ?? .emerald
        let rawGame = (obj["gameTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let gameTitle = rawGame.flatMap { $0.isEmpty ? nil : String($0.prefix(64)) }

        var parsedPlacements: [ControlPlacement] = []
        if let arr = obj["placements"] as? [[String: Any]] {
            for item in arr {
                guard let idStr = item["id"] as? String,
                      let id = ControlElementId.fromAndroidKey(idStr) else { continue }
                let x = max(0.0, min(1.0, (item["x"] as? NSNumber)?.doubleValue ?? 0.5))
                let y = max(0.0, min(1.0, (item["y"] as? NSNumber)?.doubleValue ?? 0.5))
                let sc = max(0.6, min(1.6, (item["scale"] as? NSNumber)?.doubleValue ?? 1.0))
                let op = max(0.2, min(1.0, (item["opacity"] as? NSNumber)?.doubleValue ?? 0.75))
                parsedPlacements.append(ControlPlacement(id: id, xNorm: x, yNorm: y, scale: sc, opacity: op))
            }
        }
        let defaults = ControllerLayoutEngine.defaultPlacements(for: consoleType)
        let merged = ControllerLayoutEngine.mergePlacements(defaults: defaults, saved: parsedPlacements)

        var macroSteps: [MacroStep] = []
        if let arr = obj["macroSteps"] as? [[String: Any]] {
            for item in arr.prefix(512) {
                guard let mask = (item["buttonMask"] as? NSNumber)?.intValue, mask >= 0 else { continue }
                let dur = (item["durationMs"] as? NSNumber)?.intValue ?? 60
                macroSteps.append(MacroStep(buttonMask: UInt32(mask), durationMs: dur))
            }
        }

        return LayoutPreset(
            name: name,
            consoleType: consoleType,
            leftHanded: leftHanded,
            mirrored: mirrored,
            deadZone: deadZone,
            stickSensitivity: stickSens,
            remoteTheme: theme,
            placements: merged,
            gameTitle: gameTitle,
            macroSteps: macroSteps
        )
    }

    public static func findBoundPreset(
        presets: [LayoutPreset],
        selectedTitle: String,
        detected: GameProfile?
    ) -> LayoutPreset? {
        let candidates = Set(
            [selectedTitle, detected?.title, detected?.id]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        )
        guard !candidates.isEmpty else { return nil }
        return presets.first { preset in
            guard let bound = preset.gameTitle?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !bound.isEmpty else { return false }
            return candidates.contains(bound)
        }
    }
}

// MARK: - Assist State & Macro Engine (exact Android `MacroEngine.kt`)

public struct AssistState: Equatable, Sendable {
    public static let defaultTurboRateHz = 6
    public static let turboRatePresetsHz = [4, 6, 8, 10, 12]

    public var turboEnabled: Bool = false
    public var turboButtons: Set<UInt32> = [ButtonMask.a]
    public var turboRateHz: Int = defaultTurboRateHz
    public var heldButtons: Set<UInt32> = []
    public var macroLoop: Bool = true
    public var macroBindMask: UInt32 = 0
    public var fastForward: Bool = false
    public var isRecordingMacro: Bool = false
    public var isPlayingMacro: Bool = false
    public var recordedStepCount: Int = 0

    public var autoRunHoldB: Bool { heldButtons.contains(ButtonMask.b) }
    public var autoDashHoldL3: Bool { heldButtons.contains(ButtonMask.l3) }

    public init() {}
}

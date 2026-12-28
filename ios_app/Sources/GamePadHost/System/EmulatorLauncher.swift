#if os(macOS)
import AppKit
import Foundation

public struct InstalledEmulator: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let appURL: URL
}

public struct LocalGameFile: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let ext: String
    public let fileURL: URL
}

public final class EmulatorLauncher: ObservableObject {
    @Published public private(set) var installedEmulators: [InstalledEmulator] = []
    @Published public private(set) var games: [LocalGameFile] = []
    @Published public var gamesFolderURL: URL?

    private let gamesFolderKey = "gamepad.gamesFolderPath"
    private let gameEmulatorsKey = "gamepad.gameEmulatorOverrides"
    @Published public private(set) var gameEmulatorOverrides: [String: String] = [:]
    private let supportedApps = [
        "NX", "Ryujinx", "Eden", "Citron", "Sudachi", "Yuzu",
        "Azahar", "Citra", "Lime3DS", "melonDS", "mGBA",
        "RetroArch", "OpenEmu", "Dolphin", "PCSX2", "DuckStation", "PPSSPP", "RPCS3"
    ]
    private let supportedExtensions: Set<String> = [
        "gb", "gbc", "gba", "nds", "3ds", "cia", "nsp", "xci",
        "iso", "gcm", "rvz", "wbfs", "cso", "pbp", "chd", "bin", "cue",
        "sfc", "smc", "nes", "n64", "z64"
    ]

    public init() {
        gameEmulatorOverrides = (UserDefaults.standard.dictionary(forKey: gameEmulatorsKey) as? [String: String]) ?? [:]
        scanEmulators()
        if let savedGames = UserDefaults.standard.string(forKey: gamesFolderKey),
           FileManager.default.fileExists(atPath: savedGames) {
            let url = URL(fileURLWithPath: savedGames)
            gamesFolderURL = url
            scanGames(in: url)
        }
    }

    public func scanEmulators() {
        let roots = [
            URL(fileURLWithPath: "/Applications"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        ]
        var seen = Set<String>()
        var found: [InstalledEmulator] = []
        for root in roots {
            for name in supportedApps {
                let appURL = root.appendingPathComponent("\(name).app").standardizedFileURL
                if FileManager.default.fileExists(atPath: appURL.path), seen.insert(appURL.path).inserted {
                    found.append(InstalledEmulator(id: appURL.path, name: name, appURL: appURL))
                }
            }
        }
        found.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        DispatchQueue.main.async {
            self.installedEmulators = found
        }
    }

    public func pickGamesFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Games Folder"
        if panel.runModal() == .OK, let url = panel.url {
            gamesFolderURL = url
            UserDefaults.standard.set(url.path, forKey: gamesFolderKey)
            scanGames(in: url)
        }
    }

    public func scanGames(in folder: URL) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return
        }
        var found: [LocalGameFile] = []
        for case let fileURL as URL in enumerator {
            let ext = fileURL.pathExtension.lowercased()
            if supportedExtensions.contains(ext) {
                found.append(
                    LocalGameFile(
                        id: fileURL.path,
                        title: fileURL.deletingPathExtension().lastPathComponent,
                        ext: ext.uppercased(),
                        fileURL: fileURL
                    )
                )
            }
        }
        found.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        DispatchQueue.main.async {
            self.games = found
        }
    }

    public func emulatorChoice(for game: LocalGameFile) -> EmulatorId {
        if let raw = gameEmulatorOverrides[game.id], let found = EmulatorId.fromSaved(raw) {
            return found
        }
        switch game.ext.uppercased() {
        case "GB", "GBC", "GBA": return .mgba
        case "NDS": return .melonds
        case "3DS", "CIA": return .citra
        case "NSP", "XCI": return .ryujinx
        case "GCM", "RVZ", "WBFS": return .dolphin
        case "CSO", "PBP": return .ppsspp
        case "CHD", "BIN", "CUE": return .duckstation
        case "ISO": return .pcsx2
        default: return .retroarch
        }
    }

    public func setEmulatorChoice(_ emu: EmulatorId, for game: LocalGameFile) {
        gameEmulatorOverrides[game.id] = emu.rawValue
        UserDefaults.standard.set(gameEmulatorOverrides, forKey: gameEmulatorsKey)
    }

    public func installedApp(for emulator: EmulatorId) -> InstalledEmulator? {
        let keywords: [String] = switch emulator {
        case .nxplay: ["NX", "Ryujinx", "Eden", "Citron", "Sudachi", "Yuzu"]
        case .ryujinx: ["Ryujinx", "NX", "Eden", "Citron", "Sudachi"]
        case .yuzu: ["Eden", "Citron", "Sudachi", "Yuzu", "Ryujinx"]
        case .citra: ["Azahar", "Citra", "Lime3DS"]
        case .melonds: ["melonDS", "OpenEmu", "RetroArch"]
        case .mgba: ["mGBA", "OpenEmu", "RetroArch"]
        case .retroarch: ["RetroArch", "OpenEmu"]
        case .openemu: ["OpenEmu", "RetroArch"]
        case .dolphin: ["Dolphin"]
        case .pcsx2: ["PCSX2"]
        case .duckstation: ["DuckStation", "RetroArch"]
        case .ppsspp: ["PPSSPP", "RetroArch"]
        case .rpcs3: ["RPCS3"]
        case .wasd: []
        }
        for kw in keywords {
            if let match = installedEmulators.first(where: { $0.name.localizedCaseInsensitiveContains(kw) }) {
                return match
            }
        }
        return installedEmulators.first
    }

    public func launch(emulator: InstalledEmulator, game: LocalGameFile? = nil) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if let game {
            NSWorkspace.shared.open([game.fileURL], withApplicationAt: emulator.appURL, configuration: config)
            HostLogger.shared.log("Launched \(emulator.name) with \(game.title)")
        } else {
            NSWorkspace.shared.openApplication(at: emulator.appURL, configuration: config)
            HostLogger.shared.log("Launched \(emulator.name)")
        }
    }
}
#endif

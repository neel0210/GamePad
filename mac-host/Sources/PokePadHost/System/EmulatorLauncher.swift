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
    @Published public var nxModsRootURL: URL?
    @Published public private(set) var nxPatchStatus: String = ""
    @Published public private(set) var nxPatchIsError: Bool = false

    private let gamesFolderKey = "pokepad.gamesFolderPath"
    private let nxModsRootKey = "pokepad.nxModsRootPath"
    private let gameEmulatorsKey = "pokepad.gameEmulatorOverrides"
    @Published public private(set) var gameEmulatorOverrides: [String: String] = [:]
    private let supportedApps = ["NX", "Ryujinx", "Sudachi", "Yuzu", "mGBA", "melonDS", "OpenEmu", "Citra", "Azahar", "Lime3DS"]
    private let supportedExtensions: Set<String> = ["gb", "gbc", "gba", "nds", "3ds", "cia", "nsp", "xci"]

    public init() {
        gameEmulatorOverrides = (UserDefaults.standard.dictionary(forKey: gameEmulatorsKey) as? [String: String]) ?? [:]
        scanEmulators()
        if let savedMods = UserDefaults.standard.string(forKey: nxModsRootKey),
           FileManager.default.fileExists(atPath: savedMods) {
            nxModsRootURL = URL(fileURLWithPath: savedMods)
        } else {
            nxModsRootURL = detectNxModsRoot()
        }
        if let savedGames = UserDefaults.standard.string(forKey: gamesFolderKey),
           FileManager.default.fileExists(atPath: savedGames) {
            let url = URL(fileURLWithPath: savedGames)
            gamesFolderURL = url
            scanGames(in: url)
        }
    }

    public func detectNxModsRoot() -> URL {
        let fm = FileManager.default
        let appSupport = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let candidates = [
            appSupport.appendingPathComponent("NX/mods/contents"),
            appSupport.appendingPathComponent("Ryujinx/mods/contents"),
            appSupport.appendingPathComponent("sudachi/load"),
            appSupport.appendingPathComponent("yuzu/load"),
        ]
        for url in candidates where fm.fileExists(atPath: url.path) {
            return url
        }
        return candidates[1] // Default Ryujinx/NX standard mods/contents path
    }

    public func pickNxModsRoot() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Select NX Mods / Contents Folder"
        if panel.runModal() == .OK, let url = panel.url {
            nxModsRootURL = url
            UserDefaults.standard.set(url.path, forKey: nxModsRootKey)
            nxPatchIsError = false
            nxPatchStatus = "NX Mods: \(url.path)"
        }
    }

    public func nxCheatFileURL(titleId: String, buildId: String) -> URL? {
        let cleanTid = titleId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let cleanBid = buildId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleanTid.isEmpty, !cleanBid.isEmpty else { return nil }
        let base = nxModsRootURL ?? detectNxModsRoot()
        let cheatsDir = base.appendingPathComponent(cleanTid).appendingPathComponent("cheats")
        let fileName = cleanBid.hasSuffix(".TXT") ? String(cleanBid.dropLast(4)) + ".txt" : "\(cleanBid).txt"
        return cheatsDir.appendingPathComponent(fileName)
    }

    public func openNxModsFolder(titleId: String) {
        let cleanTid = titleId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let base = nxModsRootURL ?? detectNxModsRoot()
        let target = cleanTid.isEmpty ? base : base.appendingPathComponent(cleanTid)
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        NSWorkspace.shared.open(target)
    }

    public func loadNxCheatFile(titleId: String, buildId: String) -> String? {
        guard let src = nxCheatFileURL(titleId: titleId, buildId: buildId) else {
            nxPatchIsError = true
            nxPatchStatus = "Enter Title ID and Build ID first."
            return nil
        }
        guard FileManager.default.fileExists(atPath: src.path) else {
            nxPatchIsError = true
            nxPatchStatus = "No existing cheat file at \(src.lastPathComponent)"
            return nil
        }
        do {
            let text = try String(contentsOf: src, encoding: .utf8)
            nxPatchIsError = false
            nxPatchStatus = "Loaded \(src.lastPathComponent)"
            return text
        } catch {
            nxPatchIsError = true
            nxPatchStatus = "Load failed: \(error.localizedDescription)"
            return nil
        }
    }

    public func deleteNxCheatFile(titleId: String, buildId: String) {
        guard let target = nxCheatFileURL(titleId: titleId, buildId: buildId) else {
            nxPatchIsError = true
            nxPatchStatus = "Enter Title ID and Build ID first."
            return
        }
        guard FileManager.default.fileExists(atPath: target.path) else {
            nxPatchIsError = true
            nxPatchStatus = "Nothing to delete: \(target.lastPathComponent) not found."
            return
        }
        do {
            try FileManager.default.removeItem(at: target)
            nxPatchIsError = false
            nxPatchStatus = "Removed \(target.lastPathComponent)"
            HostLogger.shared.log("Removed NX cheat file \(target.path)")
        } catch {
            nxPatchIsError = true
            nxPatchStatus = "Delete failed: \(error.localizedDescription)"
            HostLogger.shared.log("NX cheat delete failed: \(error.localizedDescription)", level: .error)
        }
    }

    public func installNxCheatFile(titleId: String, buildId: String, content: String) {
        guard let dst = nxCheatFileURL(titleId: titleId, buildId: buildId),
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            nxPatchIsError = true
            nxPatchStatus = "Enter Title ID, Build ID, and cheat text."
            return
        }
        do {
            try FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: dst, atomically: true, encoding: .utf8)
            nxPatchIsError = false
            nxPatchStatus = "Installed cheat: \(dst.path)"
            HostLogger.shared.log("Installed NX cheat to \(dst.path)")
        } catch {
            nxPatchIsError = true
            nxPatchStatus = "Failed: \(error.localizedDescription)"
            HostLogger.shared.log("NX cheat install failed: \(error.localizedDescription)", level: .error)
        }
    }

    public func installNxPatchFromPicker(titleId: String) {
        let cleanTid = titleId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleanTid.isEmpty else {
            nxPatchIsError = true
            nxPatchStatus = "Select or enter a Title ID first."
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Install Cheat .txt or Mod/Patch Folder"
        if panel.runModal() == .OK, let src = panel.url {
            let fm = FileManager.default
            let base = nxModsRootURL ?? detectNxModsRoot()
            let tidDir = base.appendingPathComponent(cleanTid)
            do {
                var isDir: ObjCBool = false
                fm.fileExists(atPath: src.path, isDirectory: &isDir)
                let dst: URL
                if isDir.boolValue {
                    dst = tidDir.appendingPathComponent(src.lastPathComponent)
                } else if src.pathExtension.lowercased() == "txt" {
                    let cheatsDir = tidDir.appendingPathComponent("cheats")
                    try fm.createDirectory(at: cheatsDir, withIntermediateDirectories: true)
                    dst = cheatsDir.appendingPathComponent(src.lastPathComponent)
                } else {
                    try fm.createDirectory(at: tidDir, withIntermediateDirectories: true)
                    dst = tidDir.appendingPathComponent(src.lastPathComponent)
                }
                if fm.fileExists(atPath: dst.path) {
                    try fm.removeItem(at: dst)
                }
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: src, to: dst)
                nxPatchIsError = false
                nxPatchStatus = "Installed patch: \(dst.path)"
                HostLogger.shared.log("Installed NX patch: \(dst.path)")
            } catch {
                nxPatchIsError = true
                nxPatchStatus = "Install failed: \(error.localizedDescription)"
                HostLogger.shared.log("NX patch install failed: \(error.localizedDescription)", level: .error)
            }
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
        if let raw = gameEmulatorOverrides[game.id], let found = EmulatorId(rawValue: raw) {
            return found
        }
        switch game.ext.uppercased() {
        case "GB", "GBC", "GBA": return .mgba
        case "NDS": return .melonds
        case "3DS", "CIA": return .citra
        case "NSP", "XCI": return .nxplay
        default: return .openemu
        }
    }

    public func setEmulatorChoice(_ emu: EmulatorId, for game: LocalGameFile) {
        gameEmulatorOverrides[game.id] = emu.rawValue
        UserDefaults.standard.set(gameEmulatorOverrides, forKey: gameEmulatorsKey)
    }

    public func installedApp(for emulator: EmulatorId) -> InstalledEmulator? {
        let keywords: [String] = switch emulator {
        case .nxplay: ["NX", "Sudachi", "Yuzu", "Ryujinx"]
        case .mgba: ["mGBA", "OpenEmu"]
        case .melonds: ["melonDS", "OpenEmu"]
        case .openemu: ["OpenEmu"]
        case .ryujinx: ["Ryujinx", "NX"]
        case .citra: ["Citra", "Azahar", "Lime3DS"]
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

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

    private let supportedApps = ["NX", "Ryujinx", "Sudachi", "Yuzu", "mGBA", "melonDS", "OpenEmu", "Citra", "Azahar", "Lime3DS"]
    private let supportedExtensions: Set<String> = ["gb", "gbc", "gba", "nds", "3ds", "cia", "nsp", "xci"]

    public init() {
        scanEmulators()
        nxModsRootURL = detectNxModsRoot()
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
            nxPatchStatus = "NX Mods: \(url.path)"
        }
    }

    public func openNxModsFolder(titleId: String) {
        let base = nxModsRootURL ?? detectNxModsRoot()
        let target = base.appendingPathComponent(titleId.trimmingCharacters(in: .whitespacesAndNewlines))
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        NSWorkspace.shared.open(target)
    }

    public func installNxCheatFile(titleId: String, buildId: String, content: String) {
        let cleanTid = titleId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let cleanBid = buildId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleanTid.isEmpty, !cleanBid.isEmpty, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            nxPatchStatus = "Enter Title ID, Build ID, and cheat text."
            return
        }
        let base = nxModsRootURL ?? detectNxModsRoot()
        let cheatsDir = base.appendingPathComponent(cleanTid).appendingPathComponent("cheats")
        let fileName = cleanBid.hasSuffix(".TXT") ? cleanBid : "\(cleanBid).txt"
        let dst = cheatsDir.appendingPathComponent(fileName)
        do {
            try FileManager.default.createDirectory(at: cheatsDir, withIntermediateDirectories: true)
            try content.write(to: dst, atomically: true, encoding: .utf8)
            nxPatchStatus = "Installed cheat: \(dst.path)"
            HostLogger.shared.log("Installed NX cheat to \(dst.path)")
        } catch {
            nxPatchStatus = "Failed: \(error.localizedDescription)"
            HostLogger.shared.log("NX cheat install failed: \(error.localizedDescription)", level: .error)
        }
    }

    public func installNxPatchFromPicker(titleId: String) {
        let cleanTid = titleId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleanTid.isEmpty else {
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
                nxPatchStatus = "Installed patch: \(dst.path)"
                HostLogger.shared.log("Installed NX patch: \(dst.path)")
            } catch {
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
        var found: [InstalledEmulator] = []
        for root in roots {
            for name in supportedApps {
                let appURL = root.appendingPathComponent("\(name).app")
                if FileManager.default.fileExists(atPath: appURL.path) {
                    found.append(InstalledEmulator(id: appURL.path, name: name, appURL: appURL))
                }
            }
        }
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

import AppKit
import Foundation

public enum UpdateCheckStatus: Equatable {
    case idle
    case checking
    case upToDate(String)
    case available(version: String, sha: String, downloadUrl: URL)
    case downloading(Double)
    case readyToRelaunch
    case error(String)
}

@MainActor
public final class AppUpdater: ObservableObject {
    @Published public private(set) var status: UpdateCheckStatus = .idle

    public let currentVersion: String
    public let currentBuildSha: String

    private static let releasesEndpoint = URL(string: "https://api.github.com/repos/neel0210/PokePad/releases")!

    nonisolated public init() {
        let info = Bundle.main.infoDictionary
        self.currentVersion = (info?["CFBundleShortVersionString"] as? String) ?? "0.1.0"
        self.currentBuildSha = (info?["PokePadBuildSHA"] as? String) ?? "dev"
    }

    public func checkForUpdates() {
        guard status != .checking else { return }
        status = .checking

        Task {
            do {
                var req = URLRequest(url: Self.releasesEndpoint)
                req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                req.setValue("PokePadHost/\(currentVersion)", forHTTPHeaderField: "User-Agent")
                req.timeoutInterval = 15

                let (data, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                    status = http.statusCode == 404
                        ? .error("No public release (HTTP 404)")
                        : .error("HTTP \(http.statusCode)")
                    return
                }
                guard let releases = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                    status = .error("Invalid response")
                    return
                }
                guard let picked = pickReleaseAsset(releases: releases) else {
                    status = .upToDate(currentBuildSha)
                    return
                }
                let localShort = String(currentBuildSha.prefix(7))
                if !picked.sha.isEmpty && picked.sha.hasPrefix(localShort) && localShort != "dev" {
                    status = .upToDate(picked.label)
                } else {
                    status = .available(version: picked.label, sha: picked.sha, downloadUrl: picked.url)
                }
            } catch {
                status = .error(error.localizedDescription)
            }
        }
    }

    public func downloadAndInstall(from url: URL) {
        status = .downloading(0.1)
        let currentBundle = Bundle.main.bundleURL
        Task { [weak self] in
            guard let self else { return }
            do {
                let outcome = try await Self.downloadAndStage(from: url, currentBundle: currentBundle) { [weak self] prog in
                    Task { @MainActor in self?.status = .downloading(prog) }
                }
                switch outcome {
                case .openedDmg:
                    status = .upToDate("Opened DMG")
                case .savedToDownloads:
                    status = .upToDate("Saved to Downloads")
                case .relaunch(let appUrl):
                    status = .readyToRelaunch
                    let relaunch = Process()
                    relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
                    relaunch.arguments = [
                        "-c",
                        "sleep 0.6; /usr/bin/xattr -cr \"$1\" 2>/dev/null || true; /usr/bin/open -n \"$1\"",
                        "_",
                        appUrl.path
                    ]
                    try? relaunch.run()
                    NSApplication.shared.terminate(nil)
                }
            } catch {
                HostLogger.shared.log("Update failed: \(error.localizedDescription)", level: .error)
                status = .error(error.localizedDescription)
            }
        }
    }

    private enum InstallOutcome {
        case openedDmg
        case savedToDownloads
        case relaunch(URL)
    }

    nonisolated private static func downloadAndStage(
        from url: URL,
        currentBundle: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> InstallOutcome {
        let (tmpFile, resp) = try await URLSession.shared.download(from: url)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(domain: "AppUpdater", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Download HTTP \(http.statusCode)"])
        }
        onProgress(0.75)

        let fm = FileManager.default
        let stageDir = fm.temporaryDirectory.appendingPathComponent("pokepad-update-\(UUID().uuidString)")
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)

        let filename = url.lastPathComponent.lowercased()
        if filename.hasSuffix(".dmg") {
            let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? stageDir
            let dstDmg = downloads.appendingPathComponent(url.lastPathComponent)
            try? fm.removeItem(at: dstDmg)
            try fm.copyItem(at: tmpFile, to: dstDmg)
            _ = await MainActor.run { NSWorkspace.shared.open(dstDmg) }
            return .openedDmg
        }

        let zipPath = stageDir.appendingPathComponent("update.zip")
        try fm.moveItem(at: tmpFile, to: zipPath)

        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zipPath.path, stageDir.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else {
            throw NSError(domain: "AppUpdater", code: Int(unzip.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "Failed to extract archive"])
        }

        let extractedApp = stageDir.appendingPathComponent("PokePadHost.app")
        guard fm.fileExists(atPath: extractedApp.path) else {
            throw NSError(domain: "AppUpdater", code: 2, userInfo: [NSLocalizedDescriptionKey: "PokePadHost.app missing in archive"])
        }

        Self.clearQuarantine(at: extractedApp)

        if currentBundle.path.hasSuffix(".app"),
           !currentBundle.path.contains("/AppTranslocation/"),
           fm.isWritableFile(atPath: currentBundle.deletingLastPathComponent().path) {
            let parentDir = currentBundle.deletingLastPathComponent()
            let stagedNew = parentDir.appendingPathComponent(".PokePadHost.app.new")
            let backupUrl = parentDir.appendingPathComponent("PokePadHost.app.old")
            try? fm.removeItem(at: stagedNew)
            try? fm.removeItem(at: backupUrl)
            try fm.copyItem(at: extractedApp, to: stagedNew)
            Self.clearQuarantine(at: stagedNew)
            do {
                try fm.moveItem(at: currentBundle, to: backupUrl)
                try fm.moveItem(at: stagedNew, to: currentBundle)
                try? fm.removeItem(at: backupUrl)
            } catch {
                if !fm.fileExists(atPath: currentBundle.path), fm.fileExists(atPath: backupUrl.path) {
                    try? fm.moveItem(at: backupUrl, to: currentBundle)
                }
                try? fm.removeItem(at: stagedNew)
                try? fm.removeItem(at: stageDir)
                throw error
            }
            try? fm.removeItem(at: stageDir)
            return .relaunch(currentBundle)
        } else {
            let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
            let dstApp = downloads.appendingPathComponent("PokePadHost.app")
            try? fm.removeItem(at: dstApp)
            try fm.moveItem(at: extractedApp, to: dstApp)
            Self.clearQuarantine(at: dstApp)
            try? fm.removeItem(at: stageDir)
            _ = await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([dstApp]) }
            return .savedToDownloads
        }
    }

    nonisolated private static func clearQuarantine(at url: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        p.arguments = ["-cr", url.path]
        try? p.run()
        p.waitUntilExit()
    }

    private func pickReleaseAsset(releases: [[String: Any]]) -> (label: String, sha: String, url: URL)? {
        for rel in releases {
            if (rel["draft"] as? Bool) == true { continue }
            guard let assets = rel["assets"] as? [[String: Any]] else { continue }
            let zipAsset = assets.first { ($0["name"] as? String) == "PokePadHost-macOS.zip" }
            let dmgAsset = assets.first { ($0["name"] as? String) == "PokePadHost.dmg" }
            guard let chosen = zipAsset ?? dmgAsset,
                  let urlStr = chosen["browser_download_url"] as? String,
                  let url = URL(string: urlStr) else { continue }
            let tag = (rel["tag_name"] as? String) ?? "latest"
            let body = (rel["body"] as? String) ?? ""
            let sha = Self.extractCommitSha(from: body)
            let label = tag == "latest" && !sha.isEmpty ? String(sha.prefix(7)) : tag
            return (label, sha, url)
        }
        return nil
    }

    nonisolated internal static func extractCommitSha(from body: String) -> String {
        for line in body.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix("commit:") {
                return trimmed.dropFirst("commit:".count).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return ""
    }
}

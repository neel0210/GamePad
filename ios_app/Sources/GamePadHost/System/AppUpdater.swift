#if os(macOS)
import AppKit
import Foundation

public enum UpdateCheckStatus: Equatable {
    case idle
    case checking
    case upToDate(String)
    case available(version: String, sha: String, downloadUrl: URL, sigUrl: URL)
    case downloading(Double)
    case installing
    case readyToRelaunch
    case error(String)
}

@MainActor
public final class AppUpdater: ObservableObject {
    @Published public private(set) var status: UpdateCheckStatus = .idle
    @Published public var autoInstallUpdates: Bool = AppUpdater.loadAutoInstallDefault() {
        didSet {
            UserDefaults.standard.set(autoInstallUpdates, forKey: Self.autoInstallKey)
        }
    }

    public let currentVersion: String
    public let currentBuildSha: String
    public var canAutoInstallProvider: (() -> Bool)?

    private var periodicTask: Task<Void, Never>?
    private nonisolated static let releasesEndpoint = URL(string: "https://api.github.com/repos/neel0210/GamePad/releases")!
    private nonisolated static let autoInstallKey = "gamepad.updater.autoInstall"

    private nonisolated static func loadAutoInstallDefault() -> Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: autoInstallKey) == nil {
            return true
        }
        return defaults.bool(forKey: autoInstallKey)
    }

    nonisolated public init() {
        let info = Bundle.main.infoDictionary
        self.currentVersion = (info?["CFBundleShortVersionString"] as? String) ?? "0.97.4"
        self.currentBuildSha = (info?["GamePadBuildSHA"] as? String) ?? "dev"
    }

    deinit {
        periodicTask?.cancel()
    }

    /// True when launched from a mounted DMG, AppTranslocation, or Downloads
    /// so we can offer one-click move to /Applications for seamless updates.
    public var isRunningOutsideApplications: Bool {
        Self.shouldOfferInstallToApplications(bundleURL: Bundle.main.bundleURL)
    }

    public var isInstalledInApplications: Bool {
        Self.isInstalledBundle(Bundle.main.bundleURL)
    }

    public func startPeriodicChecks(intervalSeconds: TimeInterval = 6 * 3600) {
        periodicTask?.cancel()
        periodicTask = Task { [weak self] in
            self?.checkForUpdates(isAutomatic: true)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(max(300, intervalSeconds) * 1_000_000_000))
                guard !Task.isCancelled else { break }
                self?.checkForUpdates(isAutomatic: true)
            }
        }
    }

    public func checkForUpdates(isAutomatic: Bool = false) {
        switch status {
        case .checking, .downloading, .installing, .readyToRelaunch:
            return
        default:
            break
        }
        status = .checking

        Task { [weak self] in
            guard let self else { return }
            do {
                var data: Data?
                var resp: URLResponse?
                if let gw = Self.gatewayReleasesURL() {
                    var greq = URLRequest(url: gw)
                    greq.setValue("application/json", forHTTPHeaderField: "Accept")
                    greq.setValue("GamePadHost/\(currentVersion)", forHTTPHeaderField: "User-Agent")
                    greq.timeoutInterval = 15
                    if let (d, r) = try? await URLSession.shared.data(for: greq),
                       let h = r as? HTTPURLResponse, h.statusCode == 200 {
                        data = d
                        resp = r
                    }
                }
                if data == nil {
                    var req = URLRequest(url: Self.releasesEndpoint)
                    req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                    req.setValue("GamePadHost/\(currentVersion)", forHTTPHeaderField: "User-Agent")
                    req.timeoutInterval = 15
                    (data, resp) = try await URLSession.shared.data(for: req)
                }
                guard let data else { return }
                if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                    if isAutomatic {
                        status = .idle
                    } else {
                        status = http.statusCode == 404
                            ? .error("No public release (HTTP 404)")
                            : .error("HTTP \(http.statusCode)")
                    }
                    return
                }
                guard let releases = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                    status = isAutomatic ? .idle : .error("Invalid response")
                    return
                }
                guard let picked = pickReleaseAsset(releases: releases) else {
                    status = .upToDate(currentVersion)
                    return
                }
                guard Self.allowReleaseVersion(picked.rawTag, localVersion: currentVersion) else {
                    status = .upToDate(currentVersion)
                    return
                }
                let cmp = Self.compareVersions(picked.rawTag, currentVersion)
                let localShort = String(currentBuildSha.prefix(7))
                let sameBuildOrDev = localShort == "dev" || picked.sha.isEmpty || picked.sha.hasPrefix(localShort)
                if (cmp == 0 && sameBuildOrDev) || (picked.rawTag == "latest" && sameBuildOrDev) {
                    status = .upToDate(currentVersion)
                } else {
                    status = .available(
                        version: picked.label,
                        sha: picked.sha,
                        downloadUrl: picked.url,
                        sigUrl: picked.sigUrl
                    )
                    let idleForUpdate = canAutoInstallProvider?() ?? false
                    if isAutomatic, autoInstallUpdates, isInstalledInApplications, localShort != "dev", idleForUpdate {
                        HostLogger.shared.log("Auto-installing verified update \(picked.label)")
                        downloadAndInstall(from: picked.url, sigUrl: picked.sigUrl)
                    }
                }
            } catch {
                status = isAutomatic ? .idle : .error(error.localizedDescription)
            }
        }
    }

    public func installToApplications() {
        let currentBundle = Bundle.main.bundleURL
        guard currentBundle.path.hasSuffix(".app") else { return }
        status = .installing
        Task { [weak self] in
            guard let self else { return }
            do {
                let targetApp = Self.preferredApplicationsTarget()
                let installedUrl = try Self.installAppBundle(extractedApp: currentBundle, targetApp: targetApp)
                status = .readyToRelaunch
                try Self.launchDetachedRelaunch(
                    oldPid: ProcessInfo.processInfo.processIdentifier,
                    appUrl: installedUrl
                )
                for window in NSApplication.shared.windows {
                    window.close()
                }
                NSApplication.shared.terminate(nil)
            } catch {
                HostLogger.shared.log("Install to Applications failed: \(error.localizedDescription)", level: .error)
                status = .error(error.localizedDescription)
            }
        }
    }

    public func downloadAndInstall(from url: URL, sigUrl: URL) {
        status = .downloading(0.05)
        let currentBundle = Bundle.main.bundleURL
        Task { [weak self] in
            guard let self else { return }
            do {
                let outcome = try await Self.downloadVerifyAndStage(
                    from: url,
                    sigUrl: sigUrl,
                    currentBundle: currentBundle
                ) { [weak self] prog in
                    Task { @MainActor in self?.status = .downloading(prog) }
                }
                switch outcome {
                case .savedToDownloads:
                    status = .upToDate("Saved verified app to Downloads")
                case .relaunch(let appUrl):
                    status = .readyToRelaunch
                    try Self.launchDetachedRelaunch(
                        oldPid: ProcessInfo.processInfo.processIdentifier,
                        appUrl: appUrl
                    )
                    for window in NSApplication.shared.windows {
                        window.close()
                    }
                    NSApplication.shared.terminate(nil)
                }
            } catch {
                HostLogger.shared.log("Update failed: \(error.localizedDescription)", level: .error)
                status = .error(error.localizedDescription)
            }
        }
    }

    private enum InstallOutcome {
        case savedToDownloads
        case relaunch(URL)
    }

    nonisolated internal static func shouldOfferInstallToApplications(bundleURL: URL) -> Bool {
        let path = bundleURL.standardizedFileURL.path
        guard path.hasSuffix(".app") else { return false }
        if path.contains("/DerivedData/") || path.contains("/.build/") { return false }
        if isInstalledBundle(bundleURL) { return false }
        return path.hasPrefix("/Volumes/")
            || path.contains("/AppTranslocation/")
            || path.contains("/Downloads/")
            || path.contains("/Desktop/")
    }

    nonisolated internal static func isInstalledBundle(_ bundleURL: URL) -> Bool {
        let path = bundleURL.standardizedFileURL.path
        guard path.hasSuffix(".app") else { return false }
        let userApps = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/").path
        return path.hasPrefix("/Applications/") || path.hasPrefix(userApps)
    }

    nonisolated private static func preferredApplicationsTarget() -> URL {
        let sysApp = URL(fileURLWithPath: "/Applications/GamePadHost.app")
        let fm = FileManager.default
        if fm.fileExists(atPath: sysApp.path) || fm.isWritableFile(atPath: "/Applications") {
            return sysApp
        }
        return fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/GamePadHost.app")
    }

    nonisolated private static func gatewayBaseURL() -> URL? {
        let raw = (Bundle.main.object(forInfoDictionaryKey: "GamePadLicenseURL") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.lowercased().hasPrefix("https://"), let url = URL(string: raw) else { return nil }
        return url
    }

    nonisolated private static func gatewayReleasesURL() -> URL? {
        gatewayBaseURL()?.appendingPathComponent("api/v1/releases")
    }

    nonisolated private static func isAllowedDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            return false
        }
        if let gwHost = gatewayBaseURL()?.host?.lowercased(), !gwHost.isEmpty, host == gwHost {
            return true
        }
        return host == "github.com"
            || host == "objects.githubusercontent.com"
            || host == "release-assets.githubusercontent.com"
            || host.hasSuffix(".githubusercontent.com")
    }

    nonisolated private static func downloadVerifyAndStage(
        from url: URL,
        sigUrl: URL,
        currentBundle: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> InstallOutcome {
        guard isAllowedDownloadURL(url), isAllowedDownloadURL(sigUrl) else {
            throw NSError(domain: "AppUpdater", code: 400, userInfo: [NSLocalizedDescriptionKey: "Untrusted update download URL"])
        }
        let (sigTmp, sigResp) = try await URLSession.shared.download(from: sigUrl)
        if let http = sigResp as? HTTPURLResponse, http.statusCode != 200 {
            try? FileManager.default.removeItem(at: sigTmp)
            throw NSError(domain: "AppUpdater", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Signature HTTP \(http.statusCode)"])
        }
        let sigSize = (try? FileManager.default.attributesOfItem(atPath: sigTmp.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard sigSize > 0 && sigSize <= 1024 else {
            try? FileManager.default.removeItem(at: sigTmp)
            throw NSError(domain: "AppUpdater", code: 403, userInfo: [NSLocalizedDescriptionKey: "Invalid signature file size"])
        }
        let sigBytes = try Data(contentsOf: sigTmp)
        try? FileManager.default.removeItem(at: sigTmp)
        onProgress(0.15)

        let tmpFile = try await DownloadProgressFetcher.download(from: url) { fraction in
            onProgress(0.15 + fraction * 0.70)
        }

        let maxArtifactBytes: Int64 = 150 * 1024 * 1024
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: tmpFile.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard fileSize > 0 && fileSize <= maxArtifactBytes else {
            try? FileManager.default.removeItem(at: tmpFile)
            throw NSError(domain: "AppUpdater", code: 413, userInfo: [NSLocalizedDescriptionKey: "Update archive exceeds size limit"])
        }
        let artifactData = try Data(contentsOf: tmpFile)
        guard CryptoEngine.verifyReleaseEd25519(payload: artifactData, signature: sigBytes) else {
            try? FileManager.default.removeItem(at: tmpFile)
            throw NSError(domain: "AppUpdater", code: 403, userInfo: [NSLocalizedDescriptionKey: "Update signature verification failed"])
        }
        onProgress(0.90)

        let fm = FileManager.default
        let stageDir = fm.temporaryDirectory.appendingPathComponent("gamepad-update-\(UUID().uuidString)")
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)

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

        guard let extractedApp = findAppBundle(named: "GamePadHost.app", in: stageDir) else {
            try? fm.removeItem(at: stageDir)
            throw NSError(domain: "AppUpdater", code: 2, userInfo: [NSLocalizedDescriptionKey: "GamePadHost.app missing in archive"])
        }

        clearQuarantine(at: extractedApp)
        try verifyBundleSignatureIfPresent(extractedApp)
        onProgress(0.96)

        let targetApp = resolveInstallTarget(currentBundle: currentBundle)
        if let installed = try? installAppBundle(extractedApp: extractedApp, targetApp: targetApp) {
            try? fm.removeItem(at: stageDir)
            return .relaunch(installed)
        }

        let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let dstApp = downloads.appendingPathComponent("GamePadHost.app")
        try? fm.removeItem(at: dstApp)
        try runDitto(from: extractedApp, to: dstApp)
        clearQuarantine(at: dstApp)
        try? fm.removeItem(at: stageDir)
        _ = await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([dstApp]) }
        return .savedToDownloads
    }

    nonisolated private static func installAppBundle(extractedApp: URL, targetApp: URL) throws -> URL {
        let fm = FileManager.default
        let targetDir = targetApp.deletingLastPathComponent()
        let isWritableTarget = ensureDirectoryAndCheckWritable(targetDir) &&
            (!fm.fileExists(atPath: targetApp.path) || fm.isWritableFile(atPath: targetApp.path))

        if isWritableTarget {
            do {
                try replaceBundleDirectly(extractedApp: extractedApp, targetApp: targetApp)
                clearQuarantine(at: targetApp)
                removeStaleSiblingCopies(installedAt: targetApp)
                return targetApp
            } catch {
                HostLogger.shared.log("Direct app replacement failed, requesting authorization: \(error.localizedDescription)", level: .warn)
            }
        }

        if replaceBundleWithAdminPrompt(extractedApp: extractedApp, targetApp: targetApp) {
            clearQuarantine(at: targetApp)
            removeStaleSiblingCopies(installedAt: targetApp)
            return targetApp
        }

        throw NSError(
            domain: "AppUpdater",
            code: 5,
            userInfo: [NSLocalizedDescriptionKey: "Could not install GamePadHost.app to \(targetApp.path)"]
        )
    }

    nonisolated private static func clearQuarantine(at appUrl: URL) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        proc.arguments = ["-dr", "com.apple.quarantine", appUrl.path]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
        proc.waitUntilExit()
    }

    nonisolated private static func launchDetachedRelaunch(oldPid: Int32, appUrl: URL) throws {
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.standardInput = FileHandle.nullDevice
        relaunch.standardOutput = FileHandle.nullDevice
        relaunch.standardError = FileHandle.nullDevice
        relaunch.arguments = [
            "-c",
            """
            old_pid="$1"
            app_path="$2"
            i=0
            while /bin/kill -0 "$old_pid" 2>/dev/null && [ "$i" -lt 50 ]; do
              /bin/sleep 0.1
              i=$((i + 1))
            done
            if /bin/kill -0 "$old_pid" 2>/dev/null; then
              /bin/kill -9 "$old_pid" 2>/dev/null || true
              /bin/sleep 0.2
            fi
            /usr/bin/xattr -dr com.apple.quarantine "$app_path" >/dev/null 2>&1 || true
            lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
            [ -x "$lsregister" ] && "$lsregister" -f "$app_path" >/dev/null 2>&1 || true
            /usr/bin/open -n "$app_path" >/dev/null 2>&1 || /usr/bin/open "$app_path"
            """,
            "_",
            String(oldPid),
            appUrl.path
        ]
        try relaunch.run()
    }

    nonisolated private static func findAppBundle(named name: String, in directory: URL) -> URL? {
        let fm = FileManager.default
        let direct = directory.appendingPathComponent(name)
        if fm.fileExists(atPath: direct.path) {
            return direct
        }
        guard let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return nil
        }
        for entry in entries {
            if entry.lastPathComponent == name { return entry }
            let nested = entry.appendingPathComponent(name)
            if fm.fileExists(atPath: nested.path) { return nested }
        }
        return nil
    }

    nonisolated private static func verifyBundleSignatureIfPresent(_ appUrl: URL) throws {
        let fm = FileManager.default
        let codeSig = appUrl.appendingPathComponent("Contents/_CodeSignature")
        guard fm.fileExists(atPath: codeSig.path) else { return }
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        check.arguments = ["--verify", "--deep", "--strict", appUrl.path]
        check.standardOutput = FileHandle.nullDevice
        check.standardError = FileHandle.nullDevice
        try check.run()
        check.waitUntilExit()
        guard check.terminationStatus == 0 else {
            throw NSError(domain: "AppUpdater", code: 403, userInfo: [NSLocalizedDescriptionKey: "Downloaded app bundle code signature check failed"])
        }
    }

    nonisolated private static func resolveInstallTarget(currentBundle: URL) -> URL {
        let path = currentBundle.path
        if path.hasSuffix(".app"),
           !path.contains("/AppTranslocation/"),
           !path.hasPrefix("/Volumes/") {
            return currentBundle
        }
        return preferredApplicationsTarget()
    }

    nonisolated private static func ensureDirectoryAndCheckWritable(_ dir: URL) -> Bool {
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return fm.isWritableFile(atPath: dir.path)
    }

    nonisolated private static func runDitto(from src: URL, to dst: URL) throws {
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = [src.path, dst.path]
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            throw NSError(domain: "AppUpdater", code: Int(ditto.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "Failed to install GamePadHost.app"])
        }
    }

    nonisolated private static func replaceBundleDirectly(extractedApp: URL, targetApp: URL) throws {
        let fm = FileManager.default
        let parentDir = targetApp.deletingLastPathComponent()
        let pid = ProcessInfo.processInfo.processIdentifier
        let stagedNew = parentDir.appendingPathComponent(".GamePadHost.app.new-\(pid)")
        let backupUrl = parentDir.appendingPathComponent(".GamePadHost.app.old-\(pid)")
        let legacyBackup = parentDir.appendingPathComponent("GamePadHost.app.old")
        try? fm.removeItem(at: stagedNew)
        try? fm.removeItem(at: backupUrl)
        try? fm.removeItem(at: legacyBackup)

        try runDitto(from: extractedApp, to: stagedNew)
        do {
            if fm.fileExists(atPath: targetApp.path) {
                try fm.moveItem(at: targetApp, to: backupUrl)
            }
            try fm.moveItem(at: stagedNew, to: targetApp)
            try? fm.removeItem(at: backupUrl)
        } catch {
            if !fm.fileExists(atPath: targetApp.path), fm.fileExists(atPath: backupUrl.path) {
                try? fm.moveItem(at: backupUrl, to: targetApp)
            }
            try? fm.removeItem(at: stagedNew)
            throw error
        }
    }

    nonisolated private static func replaceBundleWithAdminPrompt(extractedApp: URL, targetApp: URL) -> Bool {
        let pid = ProcessInfo.processInfo.processIdentifier
        let parentDir = targetApp.deletingLastPathComponent().path
        let stagedNew = "\(parentDir)/.GamePadHost.app.new-\(pid)"
        let backupOld = "\(parentDir)/.GamePadHost.app.old-\(pid)"
        let esc: (String) -> String = { $0.replacingOccurrences(of: "'", with: "'\\''") }
        let shellCmd = """
            /bin/rm -rf '\(esc(stagedNew))' '\(esc(backupOld))' && \
            /usr/bin/ditto '\(esc(extractedApp.path))' '\(esc(stagedNew))' && \
            /usr/bin/xattr -dr com.apple.quarantine '\(esc(stagedNew))' 2>/dev/null || true; \
            ([ ! -e '\(esc(targetApp.path))' ] || /bin/mv '\(esc(targetApp.path))' '\(esc(backupOld))') && \
            if /bin/mv '\(esc(stagedNew))' '\(esc(targetApp.path))'; then \
              /bin/rm -rf '\(esc(backupOld))'; \
            else \
              [ -e '\(esc(backupOld))' ] && /bin/mv '\(esc(backupOld))' '\(esc(targetApp.path))'; \
              /bin/rm -rf '\(esc(stagedNew))'; \
              exit 1; \
            fi
            """
        let appleScriptSource = "do shell script \"\(shellCmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", appleScriptSource]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return false }
        proc.waitUntilExit()
        return proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: targetApp.appendingPathComponent("Contents/Info.plist").path)
    }

    nonisolated private static func removeStaleSiblingCopies(installedAt targetApp: URL) {
        let fm = FileManager.default
        let candidates = [
            URL(fileURLWithPath: "/Applications/GamePadHost.app"),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/GamePadHost.app")
        ]
        let canonicalTarget = targetApp.standardizedFileURL.path
        for candidate in candidates where candidate.standardizedFileURL.path != canonicalTarget {
            if fm.fileExists(atPath: candidate.path), fm.isDeletableFile(atPath: candidate.path) {
                try? fm.removeItem(at: candidate)
            }
        }
    }

    nonisolated internal static func parseVersionTuple(_ raw: String) -> (Int, Int, Int)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let noPrefix = trimmed.hasPrefix("v") || trimmed.hasPrefix("V") ? String(trimmed.dropFirst()) : trimmed
        let clean = noPrefix.split(separator: "-", maxSplits: 1).first.map(String.init) ?? noPrefix
        let parts = clean.split(separator: ".")
        guard parts.count >= 2, let major = Int(parts[0]), let minor = Int(parts[1]) else {
            return nil
        }
        let patch = parts.count >= 3 ? (Int(parts[2]) ?? 0) : 0
        return (major, minor, patch)
    }

    nonisolated public static func compareVersions(_ a: String, _ b: String) -> Int? {
        guard let va = parseVersionTuple(a), let vb = parseVersionTuple(b) else { return nil }
        if va.0 != vb.0 { return va.0 < vb.0 ? -1 : 1 }
        if va.1 != vb.1 { return va.1 < vb.1 ? -1 : 1 }
        if va.2 != vb.2 { return va.2 < vb.2 ? -1 : 1 }
        return 0
    }

    nonisolated internal static func allowReleaseVersion(_ tag: String, localVersion: String) -> Bool {
        if let cmp = compareVersions(tag, localVersion) {
            return cmp >= 0
        }
        return tag == "latest"
    }

    private func pickReleaseAsset(releases: [[String: Any]]) -> (rawTag: String, label: String, sha: String, url: URL, sigUrl: URL)? {
        for rel in releases {
            if (rel["draft"] as? Bool) == true { continue }
            guard let assets = rel["assets"] as? [[String: Any]] else { continue }
            guard let zipAsset = assets.first(where: { ($0["name"] as? String) == "GamePadHost-macOS.zip" }),
                  let sigAsset = assets.first(where: { ($0["name"] as? String) == "GamePadHost-macOS.zip.sig" }),
                  let urlStr = zipAsset["browser_download_url"] as? String,
                  let sigStr = sigAsset["browser_download_url"] as? String,
                  let url = URL(string: urlStr),
                  let sigUrl = URL(string: sigStr) else { continue }
            let tag = (rel["tag_name"] as? String) ?? "latest"
            let body = (rel["body"] as? String) ?? ""
            let sha = Self.extractCommitSha(from: body)
            let label = tag == "latest" && !sha.isEmpty ? String(sha.prefix(7)) : tag
            return (tag, label, sha, url, sigUrl)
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

private final class DownloadProgressFetcher: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?
    private let lock = NSLock()
    private var finished = false

    private init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    static func download(
        from url: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            let fetcher = DownloadProgressFetcher(onProgress: onProgress)
            fetcher.continuation = cont
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 300
            let session = URLSession(configuration: config, delegate: fetcher, delegateQueue: nil)
            fetcher.session = session
            session.downloadTask(with: url).resume()
        }
    }

    private func complete(_ result: Result<URL, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let cont = continuation
        continuation = nil
        let sess = session
        session = nil
        lock.unlock()
        sess?.finishTasksAndInvalidate()
        switch result {
        case .success(let url): cont?.resume(returning: url)
        case .failure(let err): cont?.resume(throwing: err)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress(fraction)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            complete(.failure(NSError(
                domain: "AppUpdater",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "Download HTTP \(http.statusCode)"]
            )))
            return
        }
        let fm = FileManager.default
        let staged = fm.temporaryDirectory.appendingPathComponent("gamepad-dl-\(UUID().uuidString).zip")
        do {
            try fm.moveItem(at: location, to: staged)
            complete(.success(staged))
        } catch {
            complete(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            complete(.failure(error))
        }
    }
}
#endif

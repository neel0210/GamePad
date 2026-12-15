import AppKit
import Foundation

public enum UpdateCheckStatus: Equatable {
    case idle
    case checking
    case upToDate(String)
    case available(version: String, sha: String, downloadUrl: URL, sigUrl: URL)
    case downloading(Double)
    case readyToRelaunch
    case error(String)
}

@MainActor
public final class AppUpdater: ObservableObject {
    @Published public private(set) var status: UpdateCheckStatus = .idle

    public let currentVersion: String
    public let currentBuildSha: String

    private static let releasesEndpoint = URL(string: "https://api.github.com/repos/neel0210/GamePad/releases")!

    nonisolated public init() {
        let info = Bundle.main.infoDictionary
        self.currentVersion = (info?["CFBundleShortVersionString"] as? String) ?? "0.10"
        self.currentBuildSha = (info?["GamePadBuildSHA"] as? String) ?? "dev"
    }

    public func checkForUpdates() {
        guard status != .checking else { return }
        status = .checking

        Task {
            do {
                var req = URLRequest(url: Self.releasesEndpoint)
                req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                req.setValue("GamePadHost/\(currentVersion)", forHTTPHeaderField: "User-Agent")
                req.timeoutInterval = 15

                let (data, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                    status = http.statusCode == 404
                        ? .error("No public release (HTTP 404)")
                        : .error("HTTP \(http.statusCode)")
                    return
                }
                guard data.count <= 2 * 1024 * 1024 else {
                    status = .error("Releases payload too large")
                    return
                }
                guard let releases = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                    status = .error("Invalid response")
                    return
                }
                guard let picked = pickReleaseAsset(releases: releases) else {
                    status = .upToDate(currentVersion)
                    return
                }
                guard Self.allowReleaseVersion(picked.label, localVersion: currentVersion) else {
                    status = .upToDate(currentVersion)
                    return
                }
                let localShort = String(currentBuildSha.prefix(7))
                if !picked.sha.isEmpty && picked.sha.hasPrefix(localShort) && localShort != "dev" {
                    status = .upToDate(picked.label)
                } else {
                    status = .available(
                        version: picked.label,
                        sha: picked.sha,
                        downloadUrl: picked.url,
                        sigUrl: picked.sigUrl
                    )
                }
            } catch {
                status = .error(error.localizedDescription)
            }
        }
    }

    public func downloadAndInstall(from url: URL, sigUrl: URL) {
        status = .downloading(0.1)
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

    nonisolated private static func isAllowedDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            return false
        }
        return host == "github.com"
            || host == "objects.githubusercontent.com"
            || host == "release-assets.githubusercontent.com"
            || host.hasSuffix(".githubusercontent.com")
    }

    /// URLSession download delegate that aborts the transfer as soon as
    /// the received (or declared) size exceeds the cap, instead of
    /// downloading an unbounded payload and checking afterwards.
    private final class CappedDownloadDelegate: NSObject, URLSessionDownloadDelegate {
        let maxBytes: Int64
        private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
        private var finished = false

        init(maxBytes: Int64) {
            self.maxBytes = maxBytes
        }

        func start(session: URLSession, url: URL) async throws -> (URL, URLResponse) {
            try await withCheckedThrowingContinuation { cont in
                continuation = cont
                session.downloadTask(with: url).resume()
            }
        }

        private func finish(_ result: Result<(URL, URLResponse), Error>) {
            guard !finished else { return }
            finished = true
            continuation?.resume(with: result)
            continuation = nil
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didWriteData bytesWritten: Int64,
            totalBytesWritten: Int64,
            totalBytesExpectedToWrite: Int64
        ) {
            if totalBytesWritten > maxBytes
                || (totalBytesExpectedToWrite > 0 && totalBytesExpectedToWrite > maxBytes) {
                downloadTask.cancel()
                finish(.failure(NSError(
                    domain: "AppUpdater", code: 413,
                    userInfo: [NSLocalizedDescriptionKey: "Update download exceeds size limit"])))
            }
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didFinishDownloadingTo location: URL
        ) {
            // The temp file is deleted when this returns; move it aside.
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("gamepad-dl-\(UUID().uuidString)")
            do {
                try FileManager.default.moveItem(at: location, to: dest)
                let response = downloadTask.response
                    ?? URLResponse(url: dest, mimeType: nil, expectedContentLength: -1, textEncodingName: nil)
                finish(.success((dest, response)))
            } catch {
                finish(.failure(error))
            }
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didCompleteWithError error: Error?
        ) {
            if let error {
                finish(.failure(error))
            }
        }
    }

    nonisolated private static func cappedDownload(
        from url: URL, maxBytes: Int64
    ) async throws -> (URL, URLResponse) {
        let delegate = CappedDownloadDelegate(maxBytes: maxBytes)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (file, response) = try await delegate.start(session: session, url: url)
        // Re-validate where redirects actually landed.
        if let finalUrl = response.url, !isAllowedDownloadURL(finalUrl) {
            try? FileManager.default.removeItem(at: file)
            throw NSError(
                domain: "AppUpdater", code: 400,
                userInfo: [NSLocalizedDescriptionKey: "Update download redirected to an untrusted host"])
        }
        return (file, response)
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
        let (sigTmp, sigResp) = try await cappedDownload(from: sigUrl, maxBytes: 1024)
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
        onProgress(0.35)

        let (tmpFile, resp) = try await cappedDownload(from: url, maxBytes: 150 * 1024 * 1024)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            try? FileManager.default.removeItem(at: tmpFile)
            throw NSError(domain: "AppUpdater", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Download HTTP \(http.statusCode)"])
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
        onProgress(0.75)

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

        try verifyBundleSignatureIfPresent(extractedApp)

        let targetApp = resolveInstallTarget(currentBundle: currentBundle)
        let targetDir = targetApp.deletingLastPathComponent()
        let isWritableTarget = ensureDirectoryAndCheckWritable(targetDir) &&
            (!fm.fileExists(atPath: targetApp.path) || fm.isWritableFile(atPath: targetApp.path))

        if isWritableTarget {
            do {
                try replaceBundleDirectly(extractedApp: extractedApp, targetApp: targetApp)
                removeStaleSiblingCopies(installedAt: targetApp)
                try? fm.removeItem(at: stageDir)
                return .relaunch(targetApp)
            } catch {
                HostLogger.shared.log("Direct app replacement failed, requesting authorization: \(error.localizedDescription)", level: .warn)
            }
        }

        if replaceBundleWithAdminPrompt(extractedApp: extractedApp, targetApp: targetApp) {
            removeStaleSiblingCopies(installedAt: targetApp)
            try? fm.removeItem(at: stageDir)
            return .relaunch(targetApp)
        }

        let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let dstApp = downloads.appendingPathComponent("GamePadHost.app")
        try? fm.removeItem(at: dstApp)
        try runDitto(from: extractedApp, to: dstApp)
        try? fm.removeItem(at: stageDir)
        _ = await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([dstApp]) }
        return .savedToDownloads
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
        if path.hasSuffix(".app"), !path.contains("/AppTranslocation/") {
            return currentBundle
        }
        let sysApp = URL(fileURLWithPath: "/Applications/GamePadHost.app")
        let fm = FileManager.default
        if fm.fileExists(atPath: sysApp.path) || fm.isWritableFile(atPath: "/Applications") {
            return sysApp
        }
        return fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/GamePadHost.app")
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

    nonisolated internal static func parseVersionTuple(_ raw: String) -> (Int, Int)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let noPrefix = trimmed.hasPrefix("v") ? String(trimmed.dropFirst()) : trimmed
        let parts = noPrefix.split(separator: ".")
        guard parts.count >= 2, let major = Int(parts[0]), let minor = Int(parts[1]) else {
            return nil
        }
        return (major, minor)
    }

    nonisolated public static func compareVersions(_ a: String, _ b: String) -> Int? {
        guard let va = parseVersionTuple(a), let vb = parseVersionTuple(b) else { return nil }
        if va.0 != vb.0 { return va.0 < vb.0 ? -1 : 1 }
        if va.1 != vb.1 { return va.1 < vb.1 ? -1 : 1 }
        return 0
    }

    /// Only a strictly greater version may replace the installed build:
    /// equal versions, downgrades, and unversioned tags (e.g. "latest")
    /// are never offered as updates.
    nonisolated internal static func allowReleaseVersion(_ tag: String, localVersion: String) -> Bool {
        compareVersions(tag, localVersion) == 1
    }

    private func pickReleaseAsset(releases: [[String: Any]]) -> (label: String, sha: String, url: URL, sigUrl: URL)? {
        // Pick the highest versioned, non-prerelease release carrying a
        // signed asset — never the first match or an unversioned tag.
        var best: (label: String, sha: String, url: URL, sigUrl: URL)?
        for rel in releases {
            if (rel["draft"] as? Bool) == true { continue }
            if (rel["prerelease"] as? Bool) == true { continue }
            guard let tag = rel["tag_name"] as? String,
                  Self.parseVersionTuple(tag) != nil,
                  let assets = rel["assets"] as? [[String: Any]],
                  let zipAsset = assets.first(where: { ($0["name"] as? String) == "GamePadHost-macOS.zip" }),
                  let sigAsset = assets.first(where: { ($0["name"] as? String) == "GamePadHost-macOS.zip.sig" }),
                  let urlStr = zipAsset["browser_download_url"] as? String,
                  let sigStr = sigAsset["browser_download_url"] as? String,
                  let url = URL(string: urlStr),
                  let sigUrl = URL(string: sigStr) else { continue }
            if let current = best,
               Self.compareVersions(tag, current.label) != 1 {
                continue
            }
            let body = (rel["body"] as? String) ?? ""
            best = (tag, Self.extractCommitSha(from: body), url, sigUrl)
        }
        return best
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

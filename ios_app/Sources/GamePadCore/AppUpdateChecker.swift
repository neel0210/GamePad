import Foundation

public enum AppUpdateStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate(String)
    case available(version: String, releaseUrl: URL, ipaUrl: URL?)
    case error(String)
}

public struct ReleaseCandidate: Equatable, Sendable {
    public let version: String
    public let sha: String
    public let releaseUrl: URL
    public let ipaUrl: URL?

    public init(version: String, sha: String, releaseUrl: URL, ipaUrl: URL?) {
        self.version = version
        self.sha = sha
        self.releaseUrl = releaseUrl
        self.ipaUrl = ipaUrl
    }
}

@MainActor
public final class AppUpdateChecker: ObservableObject {
    @Published public private(set) var status: AppUpdateStatus = .idle

    public let currentVersion: String
    public let currentBuildSha: String

    private static let releasesEndpoint = URL(string: "https://api.github.com/repos/neel0210/GamePad/releases")!
    private static let lastCheckKey = "gamepad.ios.updater.lastCheckTs"

    nonisolated public init(bundle: Bundle = .main) {
        let info = bundle.infoDictionary
        self.currentVersion = (info?["CFBundleShortVersionString"] as? String) ?? "0.97.4"
        self.currentBuildSha = (info?["GamePadBuildSHA"] as? String) ?? "dev"
    }

    public func checkIfNeeded(minIntervalSeconds: TimeInterval = 6 * 3600) {
        let now = Date().timeIntervalSince1970
        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        guard last == 0 || (now - last) >= minIntervalSeconds else { return }
        checkForUpdates(silentErrors: true)
    }

    public func checkForUpdates(silentErrors: Bool = false) {
        guard status != .checking else { return }
        status = .checking

        Task { [weak self] in
            guard let self else { return }
            do {
                var data: Data?
                var resp: URLResponse?
                if let gw = Self.gatewayReleasesURL() {
                    var greq = URLRequest(url: gw)
                    greq.setValue("application/json", forHTTPHeaderField: "Accept")
                    greq.setValue("GamePadRemote/\(currentVersion)", forHTTPHeaderField: "User-Agent")
                    greq.timeoutInterval = 12
                    if let (d, r) = try? await URLSession.shared.data(for: greq),
                       let h = r as? HTTPURLResponse, h.statusCode == 200 {
                        data = d
                        resp = r
                    }
                }
                if data == nil {
                    var req = URLRequest(url: Self.releasesEndpoint)
                    req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                    req.setValue("GamePadRemote/\(currentVersion)", forHTTPHeaderField: "User-Agent")
                    req.timeoutInterval = 12
                    (data, resp) = try await URLSession.shared.data(for: req)
                }
                guard let data else { return }
                if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                    if silentErrors {
                        status = .idle
                    } else {
                        status = http.statusCode == 404
                            ? .upToDate(currentVersion)
                            : .error("HTTP \(http.statusCode)")
                    }
                    return
                }
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)
                guard let releases = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                    status = silentErrors ? .idle : .error("Invalid response")
                    return
                }
                if let candidate = Self.pickAvailableUpdate(
                    from: releases,
                    localVersion: currentVersion,
                    localSha: currentBuildSha
                ) {
                    status = .available(
                        version: candidate.version,
                        releaseUrl: candidate.releaseUrl,
                        ipaUrl: candidate.ipaUrl
                    )
                } else {
                    status = .upToDate(currentVersion)
                }
            } catch {
                status = silentErrors ? .idle : .error(error.localizedDescription)
            }
        }
    }

    // MARK: - Pure version / release parsing

    nonisolated public static func parseVersion(_ raw: String) -> (Int, Int, Int)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("v") || trimmed.hasPrefix("V")
            ? String(trimmed.dropFirst())
            : trimmed
        let clean = stripped.split(separator: "-", maxSplits: 1).first.map(String.init) ?? stripped
        let parts = clean.split(separator: ".")
        guard parts.count >= 2,
              let major = Int(parts[0]),
              let minor = Int(parts[1]) else {
            return nil
        }
        let patch = parts.count >= 3 ? (Int(parts[2]) ?? 0) : 0
        return (major, minor, patch)
    }

    nonisolated public static func compareVersions(_ a: String, _ b: String) -> Int? {
        guard let va = parseVersion(a), let vb = parseVersion(b) else { return nil }
        if va.0 != vb.0 { return va.0 < vb.0 ? -1 : 1 }
        if va.1 != vb.1 { return va.1 < vb.1 ? -1 : 1 }
        if va.2 != vb.2 { return va.2 < vb.2 ? -1 : 1 }
        return 0
    }

    nonisolated public static func extractCommitSha(from body: String) -> String {
        for line in body.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix("commit:") {
                return trimmed.dropFirst("commit:".count).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return ""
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

    nonisolated public static func isAllowedURL(_ url: URL) -> Bool {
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

    nonisolated public static func pickAvailableUpdate(
        from releases: [[String: Any]],
        localVersion: String,
        localSha: String
    ) -> ReleaseCandidate? {
        let localShort = String(localSha.prefix(7))
        for rel in releases {
            if (rel["draft"] as? Bool) == true { continue }
            guard let htmlStr = rel["html_url"] as? String,
                  let releaseUrl = URL(string: htmlStr),
                  isAllowedURL(releaseUrl) else { continue }
            let tag = (rel["tag_name"] as? String) ?? ""
            let body = (rel["body"] as? String) ?? ""
            let sha = extractCommitSha(from: body)
            let assets = (rel["assets"] as? [[String: Any]]) ?? []
            let ipaUrl: URL? = assets.first(where: { asset in
                guard let name = (asset["name"] as? String)?.lowercased() else { return false }
                return name.hasSuffix(".ipa")
            }).flatMap { asset in
                guard let urlStr = asset["browser_download_url"] as? String,
                      let url = URL(string: urlStr),
                      isAllowedURL(url) else { return nil }
                return url
            }

            if let cmp = compareVersions(tag, localVersion) {
                if cmp > 0 {
                    return ReleaseCandidate(version: tag, sha: sha, releaseUrl: releaseUrl, ipaUrl: ipaUrl)
                }
                if cmp == 0, !sha.isEmpty, localShort != "dev", !sha.hasPrefix(localShort), ipaUrl != nil {
                    return ReleaseCandidate(version: "\(tag) (\(String(sha.prefix(7))))", sha: sha, releaseUrl: releaseUrl, ipaUrl: ipaUrl)
                }
                continue
            }

            if tag == "latest", ipaUrl != nil, !sha.isEmpty, localShort != "dev", !sha.hasPrefix(localShort) {
                return ReleaseCandidate(version: String(sha.prefix(7)), sha: sha, releaseUrl: releaseUrl, ipaUrl: ipaUrl)
            }
        }
        return nil
    }
}

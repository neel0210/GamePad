import Foundation
import Network

public struct DiscoveredHost: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let address: String
    public let port: Int
    public let endpoint: NWEndpoint?

    public init(id: String, name: String, address: String, port: Int, endpoint: NWEndpoint? = nil) {
        self.id = id
        self.name = name
        self.address = address
        self.port = port
        self.endpoint = endpoint
    }

    public static func == (lhs: DiscoveredHost, rhs: DiscoveredHost) -> Bool {
        lhs.id == rhs.id
            && lhs.name == rhs.name
            && lhs.address == rhs.address
            && lhs.port == rhs.port
    }
}

/// Discovers GamePad Desktop Hosts advertising `_gamepad._tcp.` over Bonjour/mDNS.
@MainActor
public final class HostDiscovery: ObservableObject {
    @Published public private(set) var hosts: [DiscoveredHost] = []
    @Published public private(set) var isScanning = false
    @Published public private(set) var lastError: String?

    private var browser: NWBrowser?
    private var resolvers: [String: NWConnection] = [:]
    private var resolverTimeouts: [String: DispatchWorkItem] = [:]
    private var serviceEndpoints: [String: NWEndpoint] = [:]

    public init() {}

    public func start() {
        stop()
        lastError = nil
        let params = NWParameters()
        params.includePeerToPeer = true
        let desc = NWBrowser.Descriptor.bonjour(type: "_gamepad._tcp", domain: nil)
        let browser = NWBrowser(for: desc, using: params)
        self.browser = browser

        browser.stateUpdateHandler = { [weak self] state in
            Self.debugLog("NWBrowser state: \(state)")
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .ready:
                    self.isScanning = true
                    self.lastError = nil
                case .waiting(let err):
                    self.isScanning = false
                    if Self.isLocalNetworkDeniedError(err) {
                        self.lastError = "Local Network permission denied — enable GamePad in iOS Settings → Privacy & Security → Local Network"
                    } else {
                        self.lastError = "Wi-Fi discovery waiting: \(err.localizedDescription)"
                    }
                case .failed(let err):
                    self.isScanning = false
                    if Self.isLocalNetworkDeniedError(err) {
                        self.lastError = "Local Network permission denied — enable GamePad in iOS Settings → Privacy & Security → Local Network"
                    } else {
                        self.lastError = "Wi-Fi discovery failed: \(err.localizedDescription)"
                    }
                case .cancelled:
                    self.isScanning = false
                default:
                    break
                }
            }
        }

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Self.debugLog("NWBrowser results count=\(results.count): \(results.map { "\($0.endpoint)" })")
            Task { @MainActor in
                self?.handleResults(results)
            }
        }

        browser.start(queue: .main)
        isScanning = true
    }

    public func stop() {
        browser?.cancel()
        browser = nil
        for work in resolverTimeouts.values { work.cancel() }
        resolverTimeouts.removeAll()
        for conn in resolvers.values { conn.cancel() }
        resolvers.removeAll()
        serviceEndpoints.removeAll()
        isScanning = false
    }

    public func refresh() {
        hosts.removeAll()
        start()
    }

    private func handleResults(_ results: Set<NWBrowser.Result>) {
        var found: [DiscoveredHost] = []
        var activeIds = Set<String>()

        for result in results {
            guard case let .service(name, _, _, _) = result.endpoint else { continue }
            let id = name
            activeIds.insert(id)
            serviceEndpoints[id] = result.endpoint

            if let existing = hosts.first(where: { $0.id == id }) {
                let updated = DiscoveredHost(
                    id: existing.id,
                    name: existing.name,
                    address: existing.address,
                    port: existing.port,
                    endpoint: result.endpoint
                )
                found.append(updated)
                if existing.address.isEmpty {
                    resolve(endpoint: result.endpoint, id: id, displayName: name, preferIPv4: true)
                }
                continue
            }

            // Surface the Bonjour host immediately so users can connect via NWEndpoint.service
            // even while IPv4/IPv6 display address resolution completes in the background.
            found.append(DiscoveredHost(
                id: id,
                name: name,
                address: "",
                port: ProtocolConstants.defaultHostPort,
                endpoint: result.endpoint
            ))
            resolve(endpoint: result.endpoint, id: id, displayName: name, preferIPv4: true)
        }

        // Remove stale resolvers & endpoints
        for (k, conn) in resolvers where !activeIds.contains(k) {
            resolverTimeouts.removeValue(forKey: k)?.cancel()
            conn.cancel()
            resolvers.removeValue(forKey: k)
        }
        serviceEndpoints = serviceEndpoints.filter { activeIds.contains($0.key) }
        hosts = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func resolve(endpoint: NWEndpoint, id: String, displayName: String, preferIPv4: Bool) {
        if resolvers[id] != nil { return }

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.connectionTimeout = 3
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        params.includePeerToPeer = true
        if preferIPv4,
           let ipOptions = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOptions.version = .v4
        }

        let conn = NWConnection(to: endpoint, using: params)
        resolvers[id] = conn
        Self.debugLog("Resolving \(id) preferIPv4=\(preferIPv4)")

        let timeout = DispatchWorkItem { [weak self, weak conn] in
            guard let self, let conn else { return }
            if self.resolvers[id] === conn {
                Self.debugLog("Resolve timeout \(id) preferIPv4=\(preferIPv4) path=\(String(describing: conn.currentPath?.status))")
                self.resolvers.removeValue(forKey: id)
                self.resolverTimeouts.removeValue(forKey: id)
                conn.cancel()
                if preferIPv4 {
                    self.resolve(endpoint: endpoint, id: id, displayName: displayName, preferIPv4: false)
                }
            }
        }
        resolverTimeouts[id] = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: timeout)

        conn.stateUpdateHandler = { [weak self, weak conn] state in
            guard let conn else { return }
            Self.debugLog("Resolve[\(id), v4=\(preferIPv4)] state=\(state) remote=\(String(describing: conn.currentPath?.remoteEndpoint))")
            switch state {
            case .ready:
                if let remote = conn.currentPath?.remoteEndpoint,
                   case let .hostPort(host, port) = remote {
                    let ip = Self.cleanHostString("\(host)")
                    let portInt = Int(port.rawValue)
                    Task { @MainActor in
                        guard let self else { return }
                        self.resolverTimeouts.removeValue(forKey: id)?.cancel()
                        let liveEndpoint = self.serviceEndpoints[id] ?? endpoint
                        let item = DiscoveredHost(
                            id: id,
                            name: displayName,
                            address: ip,
                            port: portInt,
                            endpoint: liveEndpoint
                        )
                        if let idx = self.hosts.firstIndex(where: { $0.id == id }) {
                            self.hosts[idx] = item
                        } else {
                            self.hosts.append(item)
                        }
                        self.hosts.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                        self.resolvers.removeValue(forKey: id)?.cancel()
                    }
                } else {
                    conn.cancel()
                }
            case .waiting(let err):
                if Self.isLocalNetworkDeniedError(err) {
                    Task { @MainActor [weak self] in
                        self?.lastError = "Local Network permission denied — enable GamePad in iOS Settings → Privacy & Security → Local Network"
                    }
                }
            case .failed:
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.resolverTimeouts.removeValue(forKey: id)?.cancel()
                    if self.resolvers[id] === conn {
                        self.resolvers.removeValue(forKey: id)
                    }
                    if preferIPv4 {
                        self.resolve(endpoint: endpoint, id: id, displayName: displayName, preferIPv4: false)
                    }
                }
            case .cancelled:
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.resolverTimeouts.removeValue(forKey: id)?.cancel()
                    if self.resolvers[id] === conn {
                        self.resolvers.removeValue(forKey: id)
                    }
                }
            default:
                break
            }
        }
        conn.start(queue: .global(qos: .utility))
    }

    nonisolated private static func debugLog(_ message: @autoclosure () -> String) {
        #if DEBUG
        print("[GamePadNet] \(message())")
        #endif
    }

    nonisolated private static func isLocalNetworkDeniedError(_ err: NWError) -> Bool {
        switch err {
        case .dns(let code):
            if code == -65570 || code == -65555 { return true }
        case .posix(let code):
            if code == .EPERM || code == .EACCES { return true }
        default:
            break
        }
        let desc = "\(err) \(err.localizedDescription)"
        return desc.contains("65555")
            || desc.contains("65570")
            || desc.localizedCaseInsensitiveContains("policy")
            || desc.localizedCaseInsensitiveContains("not permitted")
    }

    nonisolated internal static func cleanHostString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        // Normalize IPv4-mapped IPv6 addresses (e.g. ::ffff:192.168.1.5%en0 -> 192.168.1.5)
        if lower.hasPrefix("::ffff:") {
            let v4Part = trimmed.dropFirst(7)
            return v4Part.split(separator: "%").first.map(String.init) ?? String(v4Part)
        }
        // Preserve interface scope ID on IPv6 link-local addresses (fe80::...%en0)
        // because stripping %en0 makes link-local connections fail on Apple platforms.
        if lower.hasPrefix("fe80:") {
            return trimmed
        }
        return trimmed.split(separator: "%").first.map(String.init) ?? trimmed
    }
}

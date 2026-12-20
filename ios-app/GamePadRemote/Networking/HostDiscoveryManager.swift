import Foundation
import Darwin

public struct DiscoveredHost: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var address: String
    public var port: UInt16

    public init(id: String, name: String, address: String, port: UInt16) {
        self.id = id
        self.name = name
        self.address = address
        self.port = port
    }
}

public final class HostDiscoveryManager: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    public static let serviceType = "_gamepad._tcp."

    @Published public private(set) var hosts: [DiscoveredHost] = []
    @Published public private(set) var localWifiIp: String?
    @Published public private(set) var isScanning = false

    private var browser: NetServiceBrowser?
    private var resolvingServices: [NetService] = []
    private var scanTask: Task<Void, Never>?
    private let lock = NSLock()

    public func startDiscovery() {
        localWifiIp = Self.findLocalWifiIpv4()
        startBonjour()
        scanWifiSubnet()
    }

    public func stopDiscovery() {
        scanTask?.cancel()
        scanTask = nil
        stopBonjour()
        DispatchQueue.main.async {
            self.isScanning = false
        }
    }

    public func scanWifiSubnet(port: UInt16 = 47890) {
        scanTask?.cancel()
        let currentIp = Self.findLocalWifiIpv4()
        DispatchQueue.main.async {
            self.localWifiIp = currentIp
            self.isScanning = true
        }
        guard let currentIp, let dotIdx = currentIp.lastIndex(of: ".") else {
            DispatchQueue.main.async { self.isScanning = false }
            return
        }
        let prefix = String(currentIp[..<dotIdx])

        scanTask = Task.detached(priority: .utility) { [weak self] in
            defer {
                DispatchQueue.main.async { [weak self] in
                    self?.isScanning = false
                }
            }
            let batchSize = 32
            for start in stride(from: 1, through: 254, by: batchSize) {
                if Task.isCancelled { break }
                let end = min(start + batchSize - 1, 254)
                await withTaskGroup(of: DiscoveredHost?.self) { group in
                    for lastOctet in start...end {
                        let candidate = "\(prefix).\(lastOctet)"
                        if candidate == currentIp { continue }
                        group.addTask {
                            if Self.tcpProbe(ip: candidate, port: port, timeoutMs: 180) {
                                return DiscoveredHost(
                                    id: "wifi:\(candidate):\(port)",
                                    name: "Wi-Fi Host (\(candidate))",
                                    address: candidate,
                                    port: port
                                )
                            }
                            return nil
                        }
                    }
                    for await found in group {
                        if let found {
                            self?.upsertHost(found, preferExistingName: true)
                        }
                    }
                }
            }
        }
    }

    private func startBonjour() {
        guard browser == nil else { return }
        let b = NetServiceBrowser()
        b.delegate = self
        b.searchForServices(ofType: Self.serviceType, inDomain: "local.")
        browser = b
    }

    private func stopBonjour() {
        browser?.stop()
        browser = nil
        lock.lock()
        let services = resolvingServices
        resolvingServices.removeAll()
        lock.unlock()
        for s in services {
            s.stop()
        }
    }

    public func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        lock.lock()
        resolvingServices.append(service)
        lock.unlock()
        service.delegate = self
        service.resolve(withTimeout: 4.0)
    }

    public func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        let name = service.name
        DispatchQueue.main.async {
            self.hosts.removeAll { $0.name == name }
        }
    }

    public func netServiceDidResolveAddress(_ sender: NetService) {
        defer {
            lock.lock()
            resolvingServices.removeAll { $0 === sender }
            lock.unlock()
        }
        guard sender.port > 0, let ipv4 = Self.extractIPv4(from: sender.addresses) else { return }
        let port = UInt16(sender.port)
        let host = DiscoveredHost(
            id: "wifi:\(ipv4):\(port)",
            name: QrPairingParser.sanitizeName(sender.name),
            address: ipv4,
            port: port
        )
        upsertHost(host, preferExistingName: false)
    }

    public func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        lock.lock()
        resolvingServices.removeAll { $0 === sender }
        lock.unlock()
    }

    private func upsertHost(_ host: DiscoveredHost, preferExistingName: Bool) {
        DispatchQueue.main.async {
            if let idx = self.hosts.firstIndex(where: { $0.id == host.id }) {
                if preferExistingName && !self.hosts[idx].name.hasPrefix("Wi-Fi Host (") {
                    return
                }
                self.hosts[idx] = host
            } else {
                self.hosts.append(host)
            }
        }
    }

    private static func extractIPv4(from addresses: [Data]?) -> String? {
        guard let addresses else { return nil }
        for data in addresses {
            let ip = data.withUnsafeBytes { raw -> String? in
                guard let sa = raw.bindMemory(to: sockaddr.self).baseAddress,
                      sa.pointee.sa_family == UInt8(AF_INET) else { return nil }
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let rc = getnameinfo(
                    sa,
                    socklen_t(data.count),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                return rc == 0 ? String(cString: hostname) : nil
            }
            if let ip, QrPairingParser.isPrivateOrLinkLocalHost(ip) {
                return ip
            }
        }
        return nil
    }

    public static func findLocalWifiIpv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var fallback: String?
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let iface = ptr.pointee
            guard let sa = iface.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let flags = Int32(iface.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            let name = String(cString: iface.ifa_name)
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                sa,
                socklen_t(sa.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            ) == 0 else { continue }
            let ip = String(cString: hostname)
            if name == "en0" || name == "en1" {
                return ip
            }
            if fallback == nil && !ip.hasPrefix("169.254.") {
                fallback = ip
            }
        }
        return fallback
    }

    private static func tcpProbe(ip: String, port: UInt16, timeoutMs: Int32) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else { return false }

        let oldFlags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, oldFlags | O_NONBLOCK)

        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc == 0 { return true }
        guard errno == EINPROGRESS else { return false }

        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let pollRc = poll(&pfd, 1, timeoutMs)
        guard pollRc > 0, (pfd.revents & Int16(POLLOUT)) != 0 else { return false }

        var soErr: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &len)
        return soErr == 0
    }
}

import AppKit
import CoreBluetooth
import CoreImage
import Foundation
import Network

public final class HostDiscoveryAdvertiser: NSObject, ObservableObject {
    public static let bonjourServiceType = "_pokepad._tcp"
    public static let bleServiceUUID = CBUUID(string: "706F6B65-7061-6401-0000-000000000001")

    @Published public private(set) var isBonjourAdvertising = false
    @Published public private(set) var isBleAdvertising = false
    @Published public private(set) var currentPin: String = ""
    @Published public private(set) var qrImage: NSImage?
    @Published public private(set) var qrPayload: String = ""
    @Published public private(set) var lanIp: String = "127.0.0.1"
    @Published public private(set) var listeningPort: UInt16 = 47890

    public override init() {
        super.init()
        regeneratePairingCode()
    }

    private var tcpListener: NWListener?
    private var peripheralManager: CBPeripheralManager?
    private let bleQueue = DispatchQueue(label: "com.pokepad.host.ble", qos: .userInitiated)
    private let netQueue = DispatchQueue(label: "com.pokepad.host.net", qos: .userInitiated)

    public func start(port: UInt16 = 47890, hostName: String = Host.current().localizedName ?? "Mac") {
        startBonjour(port: port, hostName: hostName)
        startBle(hostName: hostName)
        regeneratePairingCode(hostName: hostName)
    }

    public func stop() {
        tcpListener?.cancel()
        tcpListener = nil
        isBonjourAdvertising = false

        peripheralManager?.stopAdvertising()
        isBleAdvertising = false
    }

    public func regeneratePairingCode(hostName: String = Host.current().localizedName ?? "Mac") {
        let pin = String(format: "%06d", Int.random(in: 0...999_999))
        let localIp = Self.localWifiIpv4() ?? "127.0.0.1"
        DispatchQueue.main.async {
            self.currentPin = pin
            self.lanIp = localIp
            let encodedName = hostName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "Mac"
            let port = self.listeningPort == 0 ? 47890 : self.listeningPort
            let payload = "pokepad://pair?name=\(encodedName)&host=\(localIp)&port=\(port)&pin=\(pin)"
            self.qrPayload = payload
            self.qrImage = Self.generateQRCode(from: payload)
        }
    }

    public static func localWifiIpv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let iface = ptr.pointee
            let addrFamily = iface.ifa_addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: iface.ifa_name)
                if name == "en0" || name == "en1" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(iface.ifa_addr, socklen_t(iface.ifa_addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                    return String(cString: hostname)
                }
            }
        }
        return nil
    }

    private func startBonjour(port: UInt16, hostName: String) {
        do {
            let nwPort = NWEndpoint.Port(rawValue: port) ?? .any
            let listener = try NWListener(using: .tcp, on: nwPort)
            listener.service = NWListener.Service(name: hostName, type: Self.bonjourServiceType)
            listener.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async {
                    switch state {
                    case .ready:
                        self?.isBonjourAdvertising = true
                        self?.listeningPort = listener.port?.rawValue ?? port
                    case .failed, .cancelled:
                        self?.isBonjourAdvertising = false
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { connection in
                connection.start(queue: self.netQueue)
            }
            listener.start(queue: netQueue)
            tcpListener = listener
        } catch {
            DispatchQueue.main.async {
                self.isBonjourAdvertising = false
            }
        }
    }

    private func startBle(hostName: String) {
        if peripheralManager == nil {
            peripheralManager = CBPeripheralManager(delegate: self, queue: bleQueue)
        } else if peripheralManager?.state == .poweredOn {
            peripheralManager?.startAdvertising([
                CBAdvertisementDataServiceUUIDsKey: [Self.bleServiceUUID],
                CBAdvertisementDataLocalNameKey: "PokePad-\(hostName.prefix(12))"
            ])
        }
    }

    public static func generateQRCode(from string: String) -> NSImage? {
        guard let data = string.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else {
            return nil
        }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("H", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let ciContext = CIContext()
        let extent = output.extent.integral
        let w = Int(extent.width)
        guard w > 0, let cgMatrix = ciContext.createCGImage(output, from: extent) else { return nil }

        let bytesPerRow = w * 4
        var raw = [UInt8](repeating: 255, count: w * bytesPerRow)
        guard let sampleCtx = CGContext(
            data: &raw,
            width: w,
            height: w,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        sampleCtx.interpolationQuality = .none
        sampleCtx.draw(cgMatrix, in: CGRect(x: 0, y: 0, width: w, height: w))

        let quiet = 3
        let total = w + quiet * 2
        let scale: CGFloat = 10.0
        let pxW = Int(CGFloat(total) * scale)

        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxW,
            bitsPerComponent: 8,
            bytesPerRow: pxW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        // Flip to top-left coordinates to match module grid
        ctx.translateBy(x: 0, y: CGFloat(pxW))
        ctx.scaleBy(x: 1, y: -1)

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: pxW, height: pxW))

        let center = CGFloat(pxW) * 0.5
        let rBall = CGFloat(w) * 0.115 * scale
        let rHalo = rBall + scale * 0.55

        let obsidian = CGColor(red: 20/255, green: 22/255, blue: 29/255, alpha: 1)
        let redTop = CGColor(red: 183/255, green: 28/255, blue: 28/255, alpha: 1)
        let redEye = CGColor(red: 211/255, green: 47/255, blue: 47/255, alpha: 1)
        let redBright = CGColor(red: 229/255, green: 57/255, blue: 53/255, alpha: 1)
        let pearlWhite = CGColor(red: 248/255, green: 250/255, blue: 252/255, alpha: 1)
        let pokeGold = CGColor(red: 1, green: 202/255, blue: 40/255, alpha: 1)

        for my in 0..<w {
            for mx in 0..<w {
                let lum = raw[(my * w + mx) * 4]
                if lum >= 128 { continue }
                let cx = (CGFloat(mx + quiet) + 0.5) * scale
                let cy = (CGFloat(my + quiet) + 0.5) * scale
                if hypot(cx - center, cy - center) < rHalo + scale * 0.45 { continue }

                let isFinder = (mx < 7 && my < 7) || (mx >= w - 7 && my < 7) || (mx < 7 && my >= w - 7)
                if isFinder {
                    let isCore = ((2...4).contains(mx) && (2...4).contains(my))
                        || ((w - 5...w - 3).contains(mx) && (2...4).contains(my))
                        || ((2...4).contains(mx) && (w - 5...w - 3).contains(my))
                    ctx.setFillColor(isCore ? redEye : obsidian)
                    ctx.fill(CGRect(x: CGFloat(mx + quiet) * scale, y: CGFloat(my + quiet) * scale, width: scale, height: scale))
                } else {
                    ctx.setFillColor(my < w / 2 ? redTop : obsidian)
                    let r = scale * 0.43
                    ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
                }
            }
        }

        // White halo + inner Pokeball emblem
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: center - rHalo, y: center - rHalo, width: rHalo * 2, height: rHalo * 2))

        ctx.setFillColor(obsidian)
        ctx.fillEllipse(in: CGRect(x: center - rBall, y: center - rBall, width: rBall * 2, height: rBall * 2))

        let rInner = rBall * 0.85
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: center - rInner, y: center - rInner, width: rInner * 2, height: rInner * 2))
        ctx.clip()
        ctx.setFillColor(redBright)
        ctx.fill(CGRect(x: center - rInner, y: center - rInner, width: rInner * 2, height: rInner))
        ctx.setFillColor(pearlWhite)
        ctx.fill(CGRect(x: center - rInner, y: center, width: rInner * 2, height: rInner))
        ctx.setFillColor(obsidian)
        let beltH = rBall * 0.26
        ctx.fill(CGRect(x: center - rInner, y: center - beltH * 0.5, width: rInner * 2, height: beltH))
        ctx.restoreGState()

        let btnOuter = rBall * 0.34
        let btnMid = rBall * 0.22
        let btnCore = rBall * 0.12
        ctx.setFillColor(obsidian)
        ctx.fillEllipse(in: CGRect(x: center - btnOuter, y: center - btnOuter, width: btnOuter * 2, height: btnOuter * 2))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: center - btnMid, y: center - btnMid, width: btnMid * 2, height: btnMid * 2))
        ctx.setFillColor(pokeGold)
        ctx.fillEllipse(in: CGRect(x: center - btnCore, y: center - btnCore, width: btnCore * 2, height: btnCore * 2))

        guard let finalCG = ctx.makeImage() else { return nil }
        return NSImage(cgImage: finalCG, size: NSSize(width: pxW, height: pxW))
    }
}

extension HostDiscoveryAdvertiser: CBPeripheralManagerDelegate {
    public func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        if peripheral.state == .poweredOn {
            peripheral.startAdvertising([
                CBAdvertisementDataServiceUUIDsKey: [Self.bleServiceUUID],
                CBAdvertisementDataLocalNameKey: "PokePad-Mac"
            ])
            DispatchQueue.main.async {
                self.isBleAdvertising = true
            }
        } else {
            DispatchQueue.main.async {
                self.isBleAdvertising = false
            }
        }
    }
}

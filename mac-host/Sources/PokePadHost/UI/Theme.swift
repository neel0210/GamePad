import SwiftUI

enum HostTab: String, CaseIterable {
    case dashboard = "Dashboard"
    case settings = "Settings"
    case launcher = "Emulators"
}

enum PokeTheme {
    static let bgDeep = Color(red: 14/255, green: 15/255, blue: 18/255)
    static let headerBg = Color(red: 17/255, green: 18/255, blue: 22/255)
    static let cardSurface = Color(red: 21/255, green: 23/255, blue: 28/255)
    static let cardInset = Color(red: 28/255, green: 31/255, blue: 38/255)
    static let cardBorder = Color(red: 42/255, green: 45/255, blue: 54/255)
    static let pokeRed = Color(red: 229/255, green: 72/255, blue: 77/255)
    static let pokeAmber = Color(red: 217/255, green: 155/255, blue: 38/255)
    static let statusGreen = Color(red: 76/255, green: 195/255, blue: 138/255)
    static let textPrimary = Color(red: 238/255, green: 240/255, blue: 245/255)
    static let textSecondary = Color(red: 161/255, green: 166/255, blue: 179/255)
    static let textMuted = Color(red: 111/255, green: 118/255, blue: 133/255)
}

let dpadButtons: [(UInt32, String)] = [(11, "UP"), (12, "DN"), (13, "LT"), (14, "RT")]
let faceButtons: [(UInt32, String)] = [(0, "A"), (1, "B"), (2, "X"), (3, "Y")]
let shoulderButtons: [(UInt32, String)] = [(4, "L"), (5, "R"), (6, "ZL"), (7, "ZR")]
let systemButtons: [(UInt32, String)] = [(8, "START"), (9, "SELECT"), (15, "L3"), (16, "R3"), (17, "SAVE"), (18, "LOAD"), (19, "SHOT")]

let allButtonLabels: [(UInt32, String)] = [
    (0, "A"), (1, "B"), (2, "X"), (3, "Y"),
    (4, "L"), (5, "R"), (6, "ZL"), (7, "ZR"),
    (8, "START"), (9, "SELECT"), (10, "HOME"),
    (11, "UP"), (12, "DOWN"), (13, "LEFT"), (14, "RIGHT"),
    (15, "L3"), (16, "R3"),
    (17, "SAVE"), (18, "LOAD"), (19, "SHOT"),
]

func activeButtonsSummary(_ mask: UInt32) -> String {
    if mask == 0 { return "" }
    return allButtonLabels
        .filter { (mask & (1 << $0.0)) != 0 }
        .map { $0.1 }
        .joined(separator: " + ")
}

struct HeaderBarView: View {
    @ObservedObject var controller: HostController
    @Binding var selectedTab: HostTab

    private var statusInfo: (String, Color) {
        let name = controller.connectedDeviceName ?? "Device"
        switch controller.connectionHealth {
        case .connected: return (name, PokeTheme.statusGreen)
        case .stale: return ("\(name) (Idle)", PokeTheme.pokeAmber)
        case .disconnected: return ("\(name) (Lost)", PokeTheme.pokeRed)
        case .standby: return ("Standby", PokeTheme.textMuted)
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                brandView
                Spacer()
                tabPicker.frame(width: 220)
                StatusDotLabel(text: statusInfo.0, dotColor: statusInfo.1)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    brandView
                    Spacer()
                    StatusDotLabel(text: statusInfo.0, dotColor: statusInfo.1)
                }
                tabPicker
            }
        }
    }

    private var brandView: some View {
        HStack(spacing: 8) {
            MiniPokeballBadge().frame(width: 20, height: 20)
            Text("PokePad Host")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(PokeTheme.textPrimary)
        }
    }

    private var tabPicker: some View {
        Picker("", selection: $selectedTab) {
            ForEach(HostTab.allCases, id: \.self) { tab in
                Text(tab.rawValue).tag(tab)
            }
        }
        .pickerStyle(.segmented)
    }
}

struct StatusDotLabel: View {
    let text: String
    let dotColor: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 12))
                .foregroundColor(PokeTheme.textSecondary)
                .lineLimit(1)
        }
    }
}

struct KeycapBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, design: .monospaced))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundColor(PokeTheme.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(PokeTheme.cardInset)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(6)
    }
}

struct ConnectionKeyValueRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(PokeTheme.textMuted)
            Spacer()
            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(PokeTheme.textPrimary)
                .lineLimit(1)
        }
    }
}

struct OuterPokeballFrameView: View {
    let qrImage: NSImage?
    let connected: Bool
    var qrInnerSide: CGFloat = 172

    var body: some View {
        ZStack {
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height)
                let center = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
                let outerR = side * 0.48
                let nodeColor = connected ? PokeTheme.statusGreen : PokeTheme.pokeAmber

                ZStack {
                    Circle()
                        .stroke(connected ? PokeTheme.statusGreen : PokeTheme.cardBorder, lineWidth: 1.5)
                        .frame(width: outerR * 2 + 5, height: outerR * 2 + 5)

                    Circle()
                        .fill(Color(red: 232/255, green: 236/255, blue: 242/255))
                        .frame(width: outerR * 2, height: outerR * 2)
                        .overlay(
                            VStack(spacing: 0) {
                                Color(red: 214/255, green: 60/255, blue: 64/255)
                                Color.clear
                            }
                            .clipShape(Circle())
                        )

                    Rectangle()
                        .fill(PokeTheme.bgDeep)
                        .frame(width: outerR * 2 - 4, height: 14)

                    Circle()
                        .stroke(PokeTheme.bgDeep, lineWidth: 4)
                        .frame(width: outerR * 2, height: outerR * 2)

                    HStack {
                        Circle()
                            .fill(nodeColor)
                            .frame(width: 6, height: 6)
                            .padding(3)
                            .background(PokeTheme.bgDeep)
                            .clipShape(Circle())
                        Spacer()
                        Circle()
                            .fill(nodeColor)
                            .frame(width: 6, height: 6)
                            .padding(3)
                            .background(PokeTheme.bgDeep)
                            .clipShape(Circle())
                    }
                    .frame(width: outerR * 2 - 14)
                }
                .position(center)
            }

            if let qr = qrImage {
                Image(nsImage: qr)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: qrInnerSide, height: qrInnerSide)
                    .background(Color.white)
                    .cornerRadius(8)
                    .padding(3)
                    .background(PokeTheme.bgDeep)
                    .cornerRadius(11)
            }
        }
    }
}

struct MiniPokeballBadge: View {
    var body: some View {
        ZStack {
            Circle().fill(PokeTheme.pokeRed)
            VStack(spacing: 0) {
                Color.clear
                Color(red: 238/255, green: 240/255, blue: 245/255)
            }
            .clipShape(Circle())
            Rectangle().fill(PokeTheme.bgDeep).frame(height: 2)
            Circle().stroke(PokeTheme.bgDeep, lineWidth: 1.5)
            Circle().fill(PokeTheme.bgDeep).frame(width: 7, height: 7)
            Circle().fill(Color.white).frame(width: 3.5, height: 3.5)
        }
    }
}

struct PinTilesView: View {
    let pin: String

    var body: some View {
        HStack(spacing: 6) {
            Text("PIN")
                .font(.system(size: 12))
                .foregroundColor(PokeTheme.textMuted)
            ForEach(Array(pin.enumerated()), id: \.offset) { _, ch in
                Text(String(ch))
                    .font(.system(size: 16, weight: .semibold, design: .monospaced))
                    .foregroundColor(PokeTheme.textPrimary)
                    .frame(width: 24, height: 28)
                    .background(PokeTheme.cardInset)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(PokeTheme.cardBorder, lineWidth: 1))
                    .cornerRadius(6)
            }
        }
    }
}

struct MenuBarQuickView: View {
    @ObservedObject var controller: HostController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                MiniPokeballBadge().frame(width: 18, height: 18)
                Text("PokePad Host")
                    .font(.headline)
                Spacer()
                StatusDotLabel(
                    text: controller.connectedDeviceName ?? (controller.isRunning ? "Standby" : "Stopped"),
                    dotColor: controller.connectedDeviceName != nil ? PokeTheme.statusGreen : PokeTheme.textMuted
                )
            }

            PinTilesView(pin: controller.advertiser.currentPin)

            HStack {
                Button("Open Window") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Button(controller.isRunning ? "Stop host" : "Start host") {
                    controller.isRunning ? controller.stopHost() : controller.startHost()
                }
                Spacer()
                Button("Quit") {
                    controller.stopHost()
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
            }
        }
        .padding(12)
        .background(PokeTheme.bgDeep)
    }
}

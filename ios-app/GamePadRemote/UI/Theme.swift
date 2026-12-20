import SwiftUI

public enum AppPalette {
    public static let indigoShell = Color(hex: 0x3D348B)
    public static let indigoWell = Color(hex: 0x2B246D)
    public static let indigoPill = Color(hex: 0x5B52B0)
    public static let indigoBright = Color(hex: 0x8E87F7)

    public static let bgDeep = Color(hex: 0x0E0F12)
    public static let headerBg = Color(hex: 0x111216)
    public static let cardSurface = Color(hex: 0x15171C)
    public static let cardSurfaceElevated = Color(hex: 0x1C1F26)
    public static let cardBorder = Color(hex: 0x2A2D36)
    public static let accentRed = Color(hex: 0xE5484D)
    public static let appGold = Color(hex: 0xD99B26)
    public static let appBlue = Color(hex: 0x5B9BD5)
    public static let appEmerald = Color(hex: 0x1C9C64)
    public static let appEmeraldBright = Color(hex: 0x4CC38A)
    public static let textPrimary = Color(hex: 0xF1F3F9)
    public static let textSecondary = Color(hex: 0x9AA1B2)
    public static let textMuted = Color(hex: 0x6F7685)
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

public struct SectionCard<Content: View>: View {
    public var borderColor: Color = AppPalette.cardBorder
    @ViewBuilder public let content: () -> Content

    public init(borderColor: Color = AppPalette.cardBorder, @ViewBuilder content: @escaping () -> Content) {
        self.borderColor = borderColor
        self.content = content
    }

    public var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppPalette.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
    }
}

public struct LogoBadgeView: View {
    public var size: CGFloat = 28

    public init(size: CGFloat = 28) {
        self.size = size
    }

    public var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height)
            let rect = CGRect(x: 0, y: 0, width: s, height: s)
            ctx.fill(Path(roundedRect: rect, cornerRadius: s * 0.24), with: .color(AppPalette.indigoShell))
            ctx.fill(Path(CGRect(x: s * 0.19, y: s * 0.43, width: s * 0.42, height: s * 0.14)), with: .color(.white))
            ctx.fill(Path(CGRect(x: s * 0.33, y: s * 0.29, width: s * 0.14, height: s * 0.42)), with: .color(.white))
            let dot = CGRect(x: s * 0.67, y: s * 0.41, width: s * 0.18, height: s * 0.18)
            ctx.fill(Path(ellipseIn: dot), with: .color(AppPalette.accentRed))
        }
        .frame(width: size, height: size)
    }
}

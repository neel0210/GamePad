#if os(iOS)
import SwiftUI
import GamePadCore

extension Color {
    init(hexRgb: UInt32, opacity: Double = 1.0) {
        let r = Double((hexRgb >> 16) & 0xFF) / 255.0
        let g = Double((hexRgb >> 8) & 0xFF) / 255.0
        let b = Double(hexRgb & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

/// Exact Android APK `AppPalette` & `ClassicDarkColors` tokens (`Theme.kt`).
enum AppPalette {
    static let indigoShell = Color(hexRgb: 0x3D348B)
    static let indigoWell = Color(hexRgb: 0x2B246D)
    static let indigoPill = Color(hexRgb: 0x5B52B0)
    static let indigoBright = Color(hexRgb: 0x8E87F7)

    static let bgDeep = Color(hexRgb: 0x0E0F12)
    static let headerBg = Color(hexRgb: 0x111216)
    static let cardSurface = Color(hexRgb: 0x15171C)
    static let cardSurfaceElevated = Color(hexRgb: 0x1C1F26)
    static let cardInset = Color(hexRgb: 0x1C1F26)
    static let cardBorder = Color(hexRgb: 0x2A2D36)
    static let surfaceContainerHighest = Color(hexRgb: 0x252933)

    static let accentRed = Color(hexRgb: 0xE5484D)
    static let accentRedBtn = Color(hexRgb: 0xE5484D)
    static let appGold = Color(hexRgb: 0xD99B26)
    static let appBlue = Color(hexRgb: 0x5B9BD5)
    static let appEmerald = Color(hexRgb: 0x1C9C64)
    static let appEmeraldBright = Color(hexRgb: 0x4CC38A)

    static let textPrimary = Color(hexRgb: 0xF1F3F9)
    static let textSecondary = Color(hexRgb: 0x9AA1B2)
    static let textMuted = Color(hexRgb: 0x6F7685)

    static let errorContainer = Color(hexRgb: 0x2B1418)
    static let errorTextSoft = Color(hexRgb: 0xFFB4B8)
}

extension ThemePaletteHex {
    var bgDeepColor: Color { Color(hexRgb: bgDeep) }
    var bgGlowColor: Color { Color(hexRgb: bgGlow) }
    var surfaceColor: Color { Color(hexRgb: surface) }
    var elevatedColor: Color { Color(hexRgb: elevated) }
    var borderColor: Color { Color(hexRgb: border) }
    var accentColor: Color { Color(hexRgb: accent) }
    var accentFgColor: Color { Color(hexRgb: Self.contrastForeground(for: accent)) }
    var secondaryColor: Color { Color(hexRgb: secondary) }
    var onSecondaryColor: Color { Color(hexRgb: onSecondary) }
    var highlightColor: Color { Color(hexRgb: highlight) }
    var quaternaryColor: Color { Color(hexRgb: quaternary) }
    var textPrimaryColor: Color { Color(hexRgb: textPrimary) }
    var textSecondaryColor: Color { Color(hexRgb: textSecondary) }
    var textMutedColor: Color { Color(hexRgb: textMuted) }
}

extension RemoteThemeId {
    /// Asset name matching Android's `accentBackdropRes` drawables.
    var accentBackdropAsset: String? {
        switch self {
        case .solar: return "bg_solar"
        case .ember: return "bg_ember"
        case .amethyst: return "bg_amethyst"
        case .midnight: return "bg_midnight"
        case .verdant: return "bg_verdant"
        case .nebula: return "bg_nebula"
        case .tidal: return "bg_tidal"
        case .cobalt: return "bg_cobalt"
        case .blossom: return "bg_blossom"
        case .crimson: return "bg_crimson"
        default: return nil
        }
    }
}

extension ConsoleLayoutType {
    /// Exact short console names used in Android HomeScreen & dialogs.
    var shortLabel: String {
        switch self {
        case .switch: return "Switch"
        case .playstation: return "PlayStation"
        case .pcXbox: return "PC / Xbox"
        case .nds: return "DS / 3DS"
        case .gba: return "GBA"
        case .gbGbc: return "GB / GBC"
        }
    }
}

// MARK: - Shared Android Components

/// Exact replica of Android `LogoBadge`: `#3D348B` rounded square + white D-pad + `#E5484D` button dot.
struct LogoBadge: View {
    var size: CGFloat = 28

    var body: some View {
        Canvas { ctx, canvasSize in
            let s = min(canvasSize.width, canvasSize.height)
            let bgRect = CGRect(x: 0, y: 0, width: s, height: s)
            ctx.fill(
                Path(roundedRect: bgRect, cornerRadius: s * 0.24),
                with: .color(AppPalette.indigoShell)
            )
            // White D-pad cross
            ctx.fill(
                Path(CGRect(x: s * 0.19, y: s * 0.43, width: s * 0.42, height: s * 0.14)),
                with: .color(.white)
            )
            ctx.fill(
                Path(CGRect(x: s * 0.33, y: s * 0.29, width: s * 0.14, height: s * 0.42)),
                with: .color(.white)
            )
            // Red action dot
            let dotR = s * 0.09
            let dotRect = CGRect(x: s * 0.76 - dotR, y: s * 0.50 - dotR, width: dotR * 2, height: dotR * 2)
            ctx.fill(Path(ellipseIn: dotRect), with: .color(AppPalette.accentRed))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Exact replica of Android `SectionCard` (`#15171C` surface, `18pt` radius, `1pt #2A2D36` border).
struct SectionCard<Content: View>: View {
    var elevated: Bool = false
    var borderColor: Color? = nil
    var padding: CGFloat = 18
    @ViewBuilder var content: () -> Content

    var body: some View {
        let fill = elevated ? AppPalette.cardSurfaceElevated : AppPalette.cardSurface
        let stroke = borderColor ?? (elevated ? AppPalette.indigoPill.opacity(0.65) : AppPalette.cardBorder)
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(fill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(stroke, lineWidth: 1)
        )
    }
}

/// Exact replica of Android `GamePadHeader` (`#111216` header card with `LogoBadge`, title, optional status).
struct GamePadHeader: View {
    let title: String
    var statusText: String? = nil
    var connected: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            LogoBadge(size: 28)
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(AppPalette.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let statusText, !statusText.isEmpty {
                Text(statusText)
                    .font(.system(size: 13))
                    .foregroundColor(connected ? AppPalette.appEmeraldBright : AppPalette.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppPalette.headerBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
        )
    }
}

/// Android `PRO` badge (`#3D348B` fill, `1pt #5B52B0` border, `6pt` radius).
struct ProBadge: View {
    var body: some View {
        Text("PRO")
            .font(.system(size: 10.5, weight: .bold))
            .tracking(0.8)
            .foregroundColor(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(AppPalette.indigoShell)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(AppPalette.indigoPill, lineWidth: 1)
            )
    }
}

// MARK: - Button Styles (exact Android shapes & fills)

struct AndroidFillButtonStyle: ButtonStyle {
    var background: Color = AppPalette.accentRed
    var foreground: Color = .white
    var cornerRadius: CGFloat = 12
    var minHeight: CGFloat = 48
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(foreground)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .padding(.horizontal, 16)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(background)
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? Motion.pressScale : 1)
            .animation(reduceMotion ? Motion.reducedFade : Motion.press, value: configuration.isPressed)
    }
}

struct AndroidOutlineButtonStyle: ButtonStyle {
    var borderColor: Color = AppPalette.cardBorder
    var foreground: Color = AppPalette.textPrimary
    var cornerRadius: CGFloat = 12
    var minHeight: CGFloat = 44
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(foreground)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(configuration.isPressed ? AppPalette.cardSurfaceElevated : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
            .opacity(isEnabled ? (configuration.isPressed && reduceMotion ? 0.72 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? Motion.pressScale : 1)
            .animation(reduceMotion ? Motion.reducedFade : Motion.press, value: configuration.isPressed)
    }
}

/// Android Material `ThemeSwatch`: backdrop tone + optional Accent artwork + 3 colour dots + label.
struct ThemeSwatchView: View {
    let theme: RemoteThemeId
    let selected: Bool
    let unlocked: Bool
    let onSelect: () -> Void

    var body: some View {
        let p = ThemePaletteHex.forTheme(theme)
        Button(action: onSelect) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(p.bgGlowColor.opacity(unlocked ? 1.0 : 0.55))

                if let asset = theme.accentBackdropAsset {
                    Image(asset)
                        .resizable()
                        .scaledToFill()
                        .opacity(unlocked ? 0.52 : 0.25)
                        .clipped()
                    p.bgDeepColor.opacity(0.52)
                }

                VStack(spacing: 7) {
                    HStack(spacing: 5) {
                        Circle().fill(p.accentColor.opacity(unlocked ? 1.0 : 0.45)).frame(width: 11, height: 11)
                        Circle().fill(p.secondaryColor.opacity(unlocked ? 1.0 : 0.45)).frame(width: 11, height: 11)
                        Circle().fill(p.highlightColor.opacity(unlocked ? 1.0 : 0.45)).frame(width: 11, height: 11)
                    }
                    HStack(spacing: 4) {
                        if !unlocked {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(p.textPrimaryColor.opacity(0.75))
                        }
                        Text(theme.label)
                            .font(.system(size: 13, weight: selected ? .bold : .semibold))
                            .foregroundColor(p.textPrimaryColor.opacity(unlocked ? 1.0 : 0.72))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        selected
                            ? AppPalette.indigoBright
                            : AppPalette.cardBorder.opacity(unlocked ? 0.9 : 0.45),
                        lineWidth: selected ? 2 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(theme.label) theme")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
#endif

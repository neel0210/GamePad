import SwiftUI

/// Palette matching the Android client's dark indigo/emerald theme.
public enum AppPalette {
    public static let bgDeep = Color(red: 0.043, green: 0.063, blue: 0.125)
    public static let cardSurface = Color(red: 0.086, green: 0.114, blue: 0.196)
    public static let cardSurfaceElevated = Color(red: 0.122, green: 0.161, blue: 0.267)
    public static let cardBorder = Color.white.opacity(0.14)
    public static let accentRed = Color(red: 0.898, green: 0.227, blue: 0.322)
    public static let emerald = Color(red: 0.063, green: 0.725, blue: 0.506)
    public static let textPrimary = Color(red: 0.945, green: 0.961, blue: 0.976)
    public static let textSecondary = Color(red: 0.580, green: 0.639, blue: 0.722)
    public static let textMuted = Color(red: 0.420, green: 0.478, blue: 0.565)
}

public struct SectionCard<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppPalette.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(AppPalette.cardBorder, lineWidth: 1)
            )
    }
}

public struct GamePadHeader: View {
    public var title: String
    public var subtitle: String?

    public init(title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title2.bold())
                .foregroundColor(AppPalette.textPrimary)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundColor(AppPalette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

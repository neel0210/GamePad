#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers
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

// MARK: - Wrapping Flow Layout (Android Compose `FlowRow` parity)

struct FlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        var totalW: CGFloat = 0

        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW {
                x = 0
                y += rowH + verticalSpacing
                rowH = 0
            }
            x += sz.width + horizontalSpacing
            totalW = max(totalW, x - horizontalSpacing)
            rowH = max(rowH, sz.height)
        }
        return CGSize(width: min(maxW, totalW), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowH: CGFloat = 0

        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX {
                x = bounds.minX
                y += rowH + verticalSpacing
                rowH = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + horizontalSpacing
            rowH = max(rowH, sz.height)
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
    var borderColor: Color = AppPalette.cardBorder
    var padding: CGFloat = 18
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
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
    var cornerRadius: CGFloat = 6

    var body: some View {
        Text("PRO")
            .font(.system(size: 10.5, weight: .bold))
            .tracking(0.8)
            .foregroundColor(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(AppPalette.indigoShell)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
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
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct AndroidOutlineButtonStyle: ButtonStyle {
    var borderColor: Color = AppPalette.cardBorder
    var foreground: Color = AppPalette.textPrimary
    var cornerRadius: CGFloat = 12
    var minHeight: CGFloat = 44
    @Environment(\.isEnabled) private var isEnabled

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
            .opacity(isEnabled ? 1 : 0.45)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Off-main thumbnail decoder & in-memory cache so theme grids scroll smoothly at 60/90/120 Hz.
@MainActor
private final class ThemeSwatchThumbnailCache {
    static let shared = ThemeSwatchThumbnailCache()
    private let cache = NSCache<NSString, UIImage>()
    private var pending: [String: [(UIImage?) -> Void]] = [:]

    func cachedImage(named name: String) -> UIImage? {
        cache.object(forKey: name as NSString)
    }

    func loadThumbnail(named name: String, maxPixelSize: CGFloat = 480, completion: @escaping (UIImage?) -> Void) {
        if let hit = cachedImage(named: name) {
            completion(hit)
            return
        }
        if pending[name] != nil {
            pending[name]?.append(completion)
            return
        }
        pending[name] = [completion]
        Task.detached(priority: .userInitiated) {
            let thumb: UIImage? = {
                guard let full = UIImage(named: name) else { return nil }
                if #available(iOS 15.0, *) {
                    let size = full.size
                    let maxSide = max(size.width, size.height)
                    if maxSide > maxPixelSize, maxSide > 0 {
                        let scale = maxPixelSize / maxSide
                        let target = CGSize(
                            width: max(1, (size.width * scale).rounded()),
                            height: max(1, (size.height * scale).rounded())
                        )
                        return full.preparingThumbnail(of: target) ?? full
                    }
                }
                return full.preparingForDisplay() ?? full
            }()
            await MainActor.run {
                if let thumb {
                    self.cache.setObject(thumb, forKey: name as NSString)
                }
                let callbacks = self.pending.removeValue(forKey: name) ?? []
                for cb in callbacks { cb(thumb) }
            }
        }
    }
}

/// Android Material `ThemeSwatch`: backdrop tone + optional Accent artwork + 3 colour dots + label.
struct ThemeSwatchView: View {
    let theme: RemoteThemeId
    let selected: Bool
    let unlocked: Bool
    let onSelect: () -> Void
    @State private var thumbnail: UIImage?

    init(theme: RemoteThemeId, selected: Bool, unlocked: Bool, onSelect: @escaping () -> Void) {
        self.theme = theme
        self.selected = selected
        self.unlocked = unlocked
        self.onSelect = onSelect
        _thumbnail = State(initialValue: theme.accentBackdropAsset.flatMap {
            ThemeSwatchThumbnailCache.shared.cachedImage(named: $0)
        })
    }

    var body: some View {
        let p = ThemePaletteHex.forTheme(theme)
        Button(action: onSelect) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(p.bgGlowColor.opacity(unlocked ? 1.0 : 0.55))
                    .overlay {
                        if let thumb = thumbnail {
                            Image(uiImage: thumb)
                                .resizable()
                                .scaledToFill()
                                .opacity(unlocked ? 0.94 : 0.40)
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay {
                        if theme.accentBackdropAsset != nil {
                            LinearGradient(
                                colors: [
                                    p.bgDeepColor.opacity(0.28),
                                    p.bgDeepColor.opacity(0.10),
                                    p.bgDeepColor.opacity(0.32)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .allowsHitTesting(false)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(spacing: 7) {
                    HStack(spacing: 5) {
                        Circle().fill(p.accentColor.opacity(unlocked ? 1.0 : 0.45)).frame(width: 11, height: 11)
                        Circle().fill(p.secondaryColor.opacity(unlocked ? 1.0 : 0.45)).frame(width: 11, height: 11)
                        Circle().fill(p.highlightColor.opacity(unlocked ? 1.0 : 0.45)).frame(width: 11, height: 11)
                    }
                    Text(theme.label)
                        .font(.system(size: 12.5, weight: selected ? .bold : .semibold))
                        .foregroundColor(p.textPrimaryColor.opacity(unlocked ? 1.0 : 0.72))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .shadow(color: .black.opacity(0.70), radius: 3, x: 0, y: 1)
                .padding(.horizontal, 6)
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
        .task(id: theme.accentBackdropAsset) {
            guard let asset = theme.accentBackdropAsset, thumbnail == nil else { return }
            ThemeSwatchThumbnailCache.shared.loadThumbnail(named: asset) { img in
                if thumbnail == nil { thumbnail = img }
            }
        }
        .accessibilityLabel("\(theme.label) theme")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Android `LayoutPresetControls` & `SavePresetSheet`

struct LayoutPresetDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct LayoutPresetControlsView: View {
    @EnvironmentObject var appState: AppState
    let onSaveClick: () -> Void
    let onResetClick: () -> Void

    @State private var exportDoc: LayoutPresetDocument?
    @State private var exportFileName = "gamepad-preset.json"
    @State private var showExporter = false
    @State private var showImporter = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button("Save preset", action: onSaveClick)
                    .buttonStyle(AndroidOutlineButtonStyle(minHeight: 40))
                Button("Reset layout", action: onResetClick)
                    .buttonStyle(AndroidOutlineButtonStyle(minHeight: 40))
            }

            Button("Import preset (JSON)") {
                showImporter = true
            }
            .buttonStyle(AndroidOutlineButtonStyle(minHeight: 40))

            if let msg = appState.presetMessage, !msg.isEmpty {
                HStack(spacing: 8) {
                    Text(msg)
                        .font(.system(size: 12.5))
                        .foregroundColor(AppPalette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        appState.clearPresetMessage()
                    } label: {
                        Text("×")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(AppPalette.accentRed)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                }
            }

            if !appState.savedPresets.isEmpty {
                Text("Saved presets")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppPalette.textPrimary)
                    .padding(.top, 2)

                FlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(appState.savedPresets) { preset in
                        HStack(spacing: 4) {
                            Button {
                                appState.applyPreset(preset.name)
                            } label: {
                                Text(preset.gameTitle.map { "\(preset.name) · \($0)" } ?? preset.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(AppPalette.textPrimary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(AppPalette.cardSurfaceElevated)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)

                            Button("Export") {
                                if let data = appState.exportPresetData(preset.name) {
                                    exportDoc = LayoutPresetDocument(data: data)
                                    exportFileName = PresetCodec.exportFileName(for: preset.name)
                                    showExporter = true
                                }
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(AppPalette.indigoBright)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
                            )
                            .buttonStyle(.plain)

                            Button {
                                appState.deletePreset(preset.name)
                            } label: {
                                Text("×")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundColor(AppPalette.accentRed)
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDoc ?? LayoutPresetDocument(),
            contentType: .json,
            defaultFilename: exportFileName
        ) { result in
            if case .failure(let err) = result {
                appState.presetMessage = err.localizedDescription
            } else {
                appState.presetMessage = "Exported \(exportFileName)."
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json, .item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    appState.importPresetData(data)
                } else {
                    appState.presetMessage = "Could not read preset file."
                }
            case .failure(let err):
                appState.presetMessage = err.localizedDescription
            }
        }
    }
}

struct SavePresetSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var nameInput = ""
    @State private var gameInput = ""
    let onSave: (String, String) -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                AppPalette.bgDeep.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Preset name")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(AppPalette.textSecondary)
                        TextField("My Layout", text: $nameInput)
                            .padding(.horizontal, 12)
                            .frame(height: 46)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppPalette.cardInset))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AppPalette.cardBorder, lineWidth: 1))
                            .foregroundColor(AppPalette.textPrimary)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Bind to game (optional)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(AppPalette.textSecondary)
                        TextField("Scarlet / Violet", text: $gameInput)
                            .padding(.horizontal, 12)
                            .frame(height: 46)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppPalette.cardInset))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AppPalette.cardBorder, lineWidth: 1))
                            .foregroundColor(AppPalette.textPrimary)
                        Text("Auto-applies when this game is selected")
                            .font(.system(size: 11.5))
                            .foregroundColor(AppPalette.textSecondary)
                    }

                    HStack(spacing: 10) {
                        Button("Cancel") { dismiss() }
                            .buttonStyle(AndroidOutlineButtonStyle(minHeight: 44))
                        Button("Save") {
                            onSave(nameInput, gameInput)
                            dismiss()
                        }
                        .buttonStyle(AndroidFillButtonStyle(background: AppPalette.indigoBright, foreground: .white, minHeight: 44))
                    }
                    .padding(.top, 4)

                    Spacer()
                }
                .padding(20)
            }
            .navigationTitle("Save preset")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
#endif

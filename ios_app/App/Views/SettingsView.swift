#if os(iOS)
import SwiftUI
import UIKit
import GamePadCore

private enum SettingsCategory: String, CaseIterable, Identifiable {
    case controller
    case soundHaptics
    case display
    case connection
    case pro
    case updates

    var id: String { rawValue }

    var title: String {
        switch self {
        case .controller: return "Controller"
        case .soundHaptics: return "Sound & Haptics"
        case .display: return "Display"
        case .connection: return "Connection"
        case .pro: return "GamePad Pro"
        case .updates: return "Updates"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass

    var onOpenHelpAndAbout: (() -> Void)? = nil

    @State private var activeCategory: SettingsCategory? = nil
    @State private var showActivation = false
    @State private var showInlineAbout = false
    @State private var showDeactivateConfirm = false
    @State private var showClipboardAlert = false
    @State private var clipboardInput = ""

    private var isWide: Bool { sizeClass == .regular }

    var body: some View {
        ZStack {
            AppPalette.bgDeep.ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                    .padding(.horizontal, isWide ? 24 : 18)
                    .padding(.top, 16)
                    .padding(.bottom, 12)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let category = activeCategory {
                            categoryBody(for: category)
                        } else {
                            rootCategoriesCard
                        }
                    }
                    .padding(.horizontal, isWide ? 24 : 18)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .animation(.easeInOut(duration: 0.16), value: activeCategory)
        .tint(AppPalette.indigoBright)
        .sheet(isPresented: $showActivation) {
            ActivationView()
                .environmentObject(appState)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showInlineAbout) {
            AboutView()
                .environmentObject(appState)
                .presentationDragIndicator(.visible)
        }
        .alert("Send clipboard to host", isPresented: $showClipboardAlert) {
            TextField("Text to send", text: $clipboardInput)
            Button("Send") {
                appState.sendClipboard(clipboardInput)
                clipboardInput = ""
            }
            Button("Cancel", role: .cancel) {
                clipboardInput = ""
            }
        } message: {
            Text("Send text (up to 4 KB) to your connected computer's clipboard.")
        }
        .confirmationDialog(
            "Deactivate license on this device?",
            isPresented: $showDeactivateConfirm,
            titleVisibility: .visible
        ) {
            Button("Deactivate", role: .destructive) { appState.deactivateLicense() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Pro features will be hidden until you activate a license again.")
        }
        .onAppear {
            if appState.pendingDeepLinkKey != nil {
                showActivation = true
            }
        }
    }

    // MARK: - Persistent Android Settings Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            if activeCategory != nil {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        activeCategory = nil
                    }
                } label: {
                    Text("‹ Back")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(AppPalette.indigoBright)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(AppPalette.cardSurfaceElevated)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }

            Text(activeCategory?.title ?? "Settings")
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(AppPalette.textPrimary)
                .lineLimit(1)

            if activeCategory == nil {
                Text("v\(appState.appVersionString)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundColor(AppPalette.textSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(AppPalette.cardSurfaceElevated))
                    .overlay(Capsule().strokeBorder(AppPalette.cardBorder, lineWidth: 1))
            }

            Spacer(minLength: 8)

            Button {
                dismiss()
            } label: {
                Text("Done")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AppPalette.indigoBright)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AppPalette.cardSurfaceElevated)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Root 7-Category List

    private var rootCategoriesCard: some View {
        SectionCard(padding: 0) {
            VStack(spacing: 0) {
                categoryRow(
                    title: "Controller",
                    subtitle: "Feel, dead zone, gyro aiming, skins",
                    isPro: true
                ) { activeCategory = .controller }

                Divider().background(AppPalette.cardBorder).padding(.horizontal, 16)

                categoryRow(
                    title: "Sound & Haptics",
                    subtitle: "Vibration feedback and strength"
                ) { activeCategory = .soundHaptics }

                Divider().background(AppPalette.cardBorder).padding(.horizontal, 16)

                categoryRow(
                    title: "Display",
                    subtitle: "Keep screen on, FPS counter, left-handed"
                ) { activeCategory = .display }

                Divider().background(AppPalette.cardBorder).padding(.horizontal, 16)

                categoryRow(
                    title: "Connection",
                    subtitle: "Auto-reconnect, clipboard sync"
                ) { activeCategory = .connection }

                Divider().background(AppPalette.cardBorder).padding(.horizontal, 16)

                categoryRow(
                    title: "GamePad Pro",
                    subtitle: "License status and Pro features"
                ) { activeCategory = .pro }

                Divider().background(AppPalette.cardBorder).padding(.horizontal, 16)

                categoryRow(
                    title: "Updates",
                    subtitle: "Check for new releases"
                ) { activeCategory = .updates }

                Divider().background(AppPalette.cardBorder).padding(.horizontal, 16)

                categoryRow(
                    title: "Help",
                    subtitle: "About, troubleshooting & licenses"
                ) {
                    if let onOpenHelpAndAbout {
                        onOpenHelpAndAbout()
                    } else {
                        showInlineAbout = true
                    }
                }
            }
        }
    }

    private func categoryRow(
        title: String,
        subtitle: String,
        isPro: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                action()
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(AppPalette.textPrimary)
                        if isPro {
                            ProBadge()
                        }
                    }
                    Text(subtitle)
                        .font(.system(size: 12.5))
                        .foregroundColor(AppPalette.textSecondary)
                }
                Spacer()
                Text("›")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundColor(AppPalette.textSecondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Subpage Router

    @ViewBuilder
    private func categoryBody(for category: SettingsCategory) -> some View {
        switch category {
        case .controller:
            groupHeader("Controller Feel")
            controllerFeelCard
            groupHeader("Gyro Aiming", isPro: true)
            gyroCard
            groupHeader("Controller Skin")
            skinCard

        case .soundHaptics:
            groupHeader("Sound & Haptics")
            hapticsCard

        case .display:
            groupHeader("Display & Layout")
            displayCard

        case .connection:
            groupHeader("Connection")
            connectionCard

        case .pro:
            groupHeader("GamePad Pro")
            licenseCard

        case .updates:
            groupHeader("Updates")
            updatesCard
        }
    }

    // MARK: - Category Cards

    private var controllerFeelCard: some View {
        SectionCard(padding: 16) {
            VStack(spacing: 0) {
                sliderRow(
                    label: "Stick & D-Pad dead zone",
                    valueText: "\(Int((appState.deadZone * 100).rounded()))%",
                    value: $appState.deadZone,
                    range: 0.05...0.35
                )

                Divider().background(AppPalette.cardBorder)

                sliderRow(
                    label: "Stick sensitivity",
                    valueText: String(format: "%.1f×", appState.stickSensitivity),
                    value: $appState.stickSensitivity,
                    range: 0.5...2.0
                )
            }
        }
    }

    private var gyroCard: some View {
        SectionCard(padding: 16) {
            if !appState.gyroAvailable {
                Text("No gyroscope sensor detected on this device.")
                    .font(.system(size: 13))
                    .foregroundColor(AppPalette.textSecondary)
            } else if !appState.isProUnlocked {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Gyro aiming is a GamePad Pro feature.")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppPalette.textPrimary)
                    Text("Tilt and aim smoothly as a right stick or mouse cursor with configurable activation and smoothing.")
                        .font(.system(size: 12.5))
                        .foregroundColor(AppPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Activate Pro") {
                        showActivation = true
                    }
                    .buttonStyle(AndroidFillButtonStyle(background: AppPalette.indigoPill, foreground: .white, minHeight: 42))
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    toggleRow(
                        title: "Gyro aiming",
                        subtitle: appState.gyroEnabled ? "On — active while connected" : "Tilt and turn the device to aim",
                        isOn: $appState.gyroEnabled
                    )

                    if appState.gyroEnabled {
                        Divider().background(AppPalette.cardBorder)

                        choiceRow(
                            title: "Gyro controls",
                            options: GyroTarget.allCases,
                            selection: $appState.gyroTarget,
                            label: \.label
                        )

                        Divider().background(AppPalette.cardBorder)

                        choiceRow(
                            title: "Active",
                            options: GyroActivation.allCases,
                            selection: $appState.gyroActivation,
                            label: \.label
                        )

                        Divider().background(AppPalette.cardBorder)

                        sliderRow(
                            label: "Gyro sensitivity",
                            valueText: String(format: "%.1f×", appState.gyroSensitivity),
                            value: $appState.gyroSensitivity,
                            range: 0.2...3.0
                        )

                        Divider().background(AppPalette.cardBorder)

                        sliderRow(
                            label: "Gyro dead zone",
                            valueText: "\(Int((appState.gyroDeadzone * 180.0 / .pi).rounded()))°/s",
                            value: $appState.gyroDeadzone,
                            range: 0.0...(9.0 * .pi / 180.0)
                        )

                        Divider().background(AppPalette.cardBorder)

                        sliderRow(
                            label: "Gyro smoothing",
                            valueText: "\(Int((appState.gyroSmoothing * 100).rounded()))%",
                            value: $appState.gyroSmoothing,
                            range: 0.0...0.9
                        )

                        Divider().background(AppPalette.cardBorder)

                        toggleRow(
                            title: "Invert gyro X",
                            subtitle: "Flip horizontal aiming direction",
                            isOn: $appState.gyroInvertX
                        )

                        Divider().background(AppPalette.cardBorder)

                        toggleRow(
                            title: "Invert gyro Y",
                            subtitle: "Flip vertical aiming direction",
                            isOn: $appState.gyroInvertY
                        )

                        Divider().background(AppPalette.cardBorder)

                        Button {
                            appState.recenterGyro()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Recenter gyro")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(AppPalette.textPrimary)
                                    Text("Zero out sensor drift at current angle")
                                        .font(.system(size: 12))
                                        .foregroundColor(AppPalette.textSecondary)
                                }
                                Spacer()
                                Text("Recenter ›")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundColor(AppPalette.indigoBright)
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var skinCard: some View {
        SectionCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Core Skins")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AppPalette.textSecondary)

                let coreCols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
                LazyVGrid(columns: coreCols, spacing: 8) {
                    ForEach(RemoteThemeId.coreThemes) { theme in
                        ThemeSwatchView(
                            theme: theme,
                            selected: appState.selectedTheme == theme,
                            unlocked: true
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                appState.selectedTheme = theme
                            }
                            appState.tapHaptic(.light)
                        }
                    }
                }

                if appState.hasAccentThemes {
                    Divider().background(AppPalette.cardBorder)

                    HStack(spacing: 8) {
                        Text("Pokémon Editions (10)")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.textPrimary)
                        ProBadge()
                        Spacer()
                    }

                    let accentCols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)
                    LazyVGrid(columns: accentCols, spacing: 8) {
                        ForEach(RemoteThemeId.accentThemes) { theme in
                            ThemeSwatchView(
                                theme: theme,
                                selected: appState.selectedTheme == theme,
                                unlocked: true
                            ) {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    appState.selectedTheme = theme
                                }
                                appState.tapHaptic(.light)
                            }
                        }
                    }
                }

                Text("Applies to the controller overlay and is saved with layout presets.")
                    .font(.system(size: 12))
                    .foregroundColor(AppPalette.textSecondary)
            }
        }
    }

    private var hapticsCard: some View {
        SectionCard(padding: 16) {
            VStack(spacing: 0) {
                toggleRow(
                    title: "Haptic feedback",
                    subtitle: appState.hapticsEnabled ? "Vibrate on button press" : "Disabled",
                    isOn: $appState.hapticsEnabled
                )
                if appState.hapticsEnabled {
                    Divider().background(AppPalette.cardBorder)
                    sliderRow(
                        label: "Vibration strength",
                        valueText: "\(Int((appState.hapticStrength * 100).rounded()))%",
                        value: $appState.hapticStrength,
                        range: 0.1...1.0
                    )
                }
            }
        }
    }

    private var displayCard: some View {
        SectionCard(padding: 16) {
            VStack(spacing: 0) {
                toggleRow(
                    title: "Keep screen on",
                    subtitle: "Prevent dimming and auto-lock while app is open",
                    isOn: $appState.keepScreenAwake
                )
                Divider().background(AppPalette.cardBorder)
                toggleRow(
                    title: "Show live latency (ms)",
                    subtitle: "Display live RTT in the HUD pill",
                    isOn: $appState.showLatencyBadge
                )
                Divider().background(AppPalette.cardBorder)
                toggleRow(
                    title: "Show FPS counter",
                    subtitle: "Display live frame rate in the HUD pill",
                    isOn: $appState.showFpsBadge
                )
                Divider().background(AppPalette.cardBorder)
                toggleRow(
                    title: "Left-handed layout",
                    subtitle: "Mirror touch controls horizontally",
                    isOn: $appState.leftHanded
                )
            }
        }
    }

    private var connectionCard: some View {
        SectionCard(padding: 16) {
            VStack(spacing: 0) {
                toggleRow(
                    title: "Auto-reconnect",
                    subtitle: "Reconnect to last paired host automatically on launch",
                    isOn: $appState.autoReconnect
                )
                Divider().background(AppPalette.cardBorder)
                toggleRow(
                    title: "Clipboard sync",
                    subtitle: "Opt-in text sharing to paired PC (4 KB max)",
                    isOn: $appState.clipboardSyncEnabled
                )
                if appState.clipboardSyncEnabled {
                    Divider().background(AppPalette.cardBorder)
                    Button {
                        clipboardInput = UIPasteboard.general.string ?? ""
                        showClipboardAlert = true
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Send clipboard now")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(AppPalette.textPrimary)
                                Text("Push text to connected host")
                                    .font(.system(size: 12))
                                    .foregroundColor(AppPalette.textSecondary)
                            }
                            Spacer()
                            Text("Send ›")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(AppPalette.indigoBright)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var licenseCard: some View {
        SectionCard(padding: 16) {
            if appState.isProUnlocked, let lic = appState.licensePayload {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 22))
                            .foregroundColor(AppPalette.appEmeraldBright)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lic.isLifetime ? "Activated · LIFETIME" : "Activated · PRO")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(AppPalette.appEmeraldBright)
                            Text("ID: \(lic.licenseIdHex)")
                                .font(.system(size: 12).monospaced())
                                .foregroundColor(AppPalette.textSecondary)
                                .textSelection(.enabled)
                        }
                    }
                    Button("Deactivate") {
                        showDeactivateConfirm = true
                    }
                    .buttonStyle(AndroidOutlineButtonStyle(borderColor: AppPalette.accentRed.opacity(0.6), foreground: AppPalette.accentRed))
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("What you get with GamePad Pro")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(AppPalette.textPrimary)

                    proFeatureRow(icon: "person.3.fill", title: "P1–P4 Local Multiplayer", subtitle: "Connect up to 4 phones or tablets to one host")
                    proFeatureRow(icon: "paintpalette.fill", title: "10 Custom Pokémon Themes", subtitle: "Exclusive skins & artwork on phone, tablet, and host")
                    proFeatureRow(icon: "laptopcomputer.and.iphone", title: "One Key, Every Device", subtitle: "Unlocks iOS, iPadOS, Android, Windows & macOS")
                    proFeatureRow(icon: "gyroscope", title: "Gyro Aiming & Presets", subtitle: "Motion aiming and seamless updates across devices")

                    Text("Free mode: P1 single-player")
                        .font(.system(size: 12))
                        .foregroundColor(AppPalette.textSecondary)

                    Button("Activate Pro") {
                        showActivation = true
                    }
                    .buttonStyle(AndroidFillButtonStyle(background: AppPalette.indigoPill, foreground: .white, minHeight: 46))
                }
            }
        }
    }

    private var updatesCard: some View {
        SectionCard(padding: 16) {
            IOSUpdateStatusRow(updater: appState.updater)
        }
    }

    // MARK: - Reusable Rows

    private func groupHeader(_ title: String, isPro: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(0.6)
                .foregroundColor(AppPalette.textSecondary)
            if isPro {
                ProBadge()
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }

    private func proFeatureRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(AppPalette.indigoBright)
                .frame(width: 22, alignment: .center)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AppPalette.textPrimary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(AppPalette.textSecondary)
            }
        }
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppPalette.textPrimary)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(AppPalette.textSecondary)
            }
        }
        .tint(AppPalette.indigoBright)
        .padding(.vertical, 6)
    }

    private func choiceRow<T: Identifiable & Equatable>(
        title: String,
        options: [T],
        selection: Binding<T>,
        label: KeyPath<T, String>
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(AppPalette.textPrimary)
            FlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(options) { opt in
                    let isSelected = selection.wrappedValue == opt
                    Button {
                        selection.wrappedValue = opt
                        appState.tapHaptic(.light)
                    } label: {
                        Text(opt[keyPath: label])
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(isSelected ? .white : AppPalette.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isSelected ? AppPalette.indigoShell : AppPalette.cardSurfaceElevated)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(isSelected ? AppPalette.indigoBright : AppPalette.cardBorder, lineWidth: isSelected ? 1.5 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func sliderRow(
        label: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppPalette.textPrimary)
                Spacer()
                Text(valueText)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundColor(AppPalette.indigoBright)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(AppPalette.cardSurfaceElevated)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
                    )
            }
            Slider(value: value, in: range)
                .tint(AppPalette.indigoBright)
        }
        .padding(.vertical, 6)
    }
}

private struct IOSUpdateStatusRow: View {
    @ObservedObject var updater: AppUpdateChecker
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("App updates")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppPalette.textPrimary)
                    Text("v\(updater.currentVersion) · \(updater.currentBuildSha)")
                        .font(.system(size: 11).monospaced())
                        .foregroundColor(AppPalette.textMuted)
                }
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundColor(subtitleColor)
            }
            Spacer()
            switch updater.status {
            case .checking:
                ProgressView()
                    .tint(AppPalette.indigoBright)
            case let .available(_, releaseUrl, ipaUrl):
                Button("Install") {
                    openURL(ipaUrl ?? releaseUrl)
                }
                .font(.system(size: 12.5, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(AppPalette.accentRed)
                )
                .buttonStyle(.plain)
            default:
                Button("Check") {
                    updater.checkForUpdates()
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(AppPalette.indigoBright)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(AppPalette.cardSurfaceElevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
                )
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }

    private var subtitle: String {
        switch updater.status {
        case .idle: return "Check GitHub Releases for newer builds"
        case .checking: return "Checking…"
        case .upToDate(let v): return "Up to date (v\(v))"
        case .available(let v, _, _): return "Update available: \(v)"
        case .error(let msg): return msg
        }
    }

    private var subtitleColor: Color {
        switch updater.status {
        case .upToDate: return AppPalette.appEmeraldBright
        case .available: return AppPalette.appGold
        case .error: return AppPalette.accentRed
        default: return AppPalette.textSecondary
        }
    }
}

// MARK: - Exact Android ActivationScreen (`ActivationScreen.kt`)

struct ActivationView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var initialKey: String? = nil
    var onActivated: (() -> Void)? = nil

    @State private var keyText = ""
    @State private var errorMsg: String?
    @State private var isActivating = false
    @State private var showQrScanner = false
    @FocusState private var keyFocused: Bool

    private var trimmedKey: String {
        keyText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var keyDetected: Bool {
        let extracted = LicenseVerifier.extractKey(from: trimmedKey)
        return extracted.uppercased().hasPrefix("GPP1") && extracted.count >= 16
    }

    var body: some View {
        ZStack {
            AppPalette.bgDeep.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        Spacer()
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(AppPalette.textSecondary)
                                .frame(width: 36, height: 36)
                                .background(AppPalette.cardSurfaceElevated, in: Circle())
                                .overlay(Circle().strokeBorder(AppPalette.cardBorder, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close")
                    }

                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            LogoBadge(size: 40)
                            ProBadge(cornerRadius: 8)
                        }

                        Text("Activate GamePad Pro")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundColor(AppPalette.textPrimary)
                            .multilineTextAlignment(.center)

                        Text("Enter or scan your GPP1 license key to unlock Pro features on this device.")
                            .font(.system(size: 13.5))
                            .foregroundColor(AppPalette.textSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 340)
                    }
                    .padding(.bottom, 4)

                    SectionCard(padding: 18) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("License Key")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(AppPalette.textPrimary)
                                Spacer()
                                Text(keyDetected ? "Key detected" : "GPP1 format")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(keyDetected ? AppPalette.appEmeraldBright : AppPalette.textSecondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(
                                        Capsule().fill(
                                            keyDetected
                                                ? AppPalette.appEmerald.opacity(0.22)
                                                : AppPalette.cardSurfaceElevated
                                        )
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(
                                            keyDetected
                                                ? AppPalette.appEmeraldBright.opacity(0.55)
                                                : AppPalette.cardBorder,
                                            lineWidth: 1
                                        )
                                    )
                            }

                            ZStack(alignment: .topTrailing) {
                                TextField("GPP1-XXXX-XXXX-XXXX…", text: $keyText, axis: .vertical)
                                    .lineLimit(2...4)
                                    .textInputAutocapitalization(.characters)
                                    .autocorrectionDisabled()
                                    .font(.system(size: 13).monospaced())
                                    .foregroundColor(AppPalette.textPrimary)
                                    .focused($keyFocused)
                                    .padding(.leading, 12)
                                    .padding(.trailing, keyText.isEmpty ? 12 : 36)
                                    .padding(.vertical, 12)
                                    .frame(minHeight: 74, alignment: .topLeading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(AppPalette.cardInset)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(
                                                errorMsg != nil
                                                    ? AppPalette.accentRed
                                                    : (keyFocused ? AppPalette.indigoBright : AppPalette.cardBorder),
                                                lineWidth: keyFocused ? 1.5 : 1
                                            )
                                    )
                                    .onChange(of: keyText) { _ in
                                        if errorMsg != nil { errorMsg = nil }
                                    }

                                if !keyText.isEmpty {
                                    Button {
                                        keyText = ""
                                        errorMsg = nil
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 16))
                                            .foregroundColor(AppPalette.textMuted)
                                            .padding(10)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Clear key")
                                }
                            }

                            if let errorMsg {
                                Text(errorMsg)
                                    .font(.system(size: 13))
                                    .foregroundColor(AppPalette.errorTextSoft)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(AppPalette.errorContainer)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(AppPalette.accentRed.opacity(0.55), lineWidth: 1)
                                    )
                            }

                            HStack(spacing: 10) {
                                Button {
                                    if let clip = UIPasteboard.general.string {
                                        keyText = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                                        errorMsg = nil
                                    }
                                } label: {
                                    Label("Paste", systemImage: "doc.on.clipboard")
                                }
                                .buttonStyle(AndroidOutlineButtonStyle(minHeight: 44))

                                Button {
                                    showQrScanner = true
                                } label: {
                                    Label("Scan QR", systemImage: "qrcode.viewfinder")
                                }
                                .buttonStyle(AndroidOutlineButtonStyle(minHeight: 44))
                            }

                            Button {
                                activate()
                            } label: {
                                HStack(spacing: 8) {
                                    if isActivating {
                                        ProgressView()
                                            .tint(.white)
                                    }
                                    Text(isActivating ? "Activating…" : "Activate License")
                                        .font(.system(size: 15, weight: .bold))
                                }
                            }
                            .buttonStyle(
                                AndroidFillButtonStyle(
                                    background: AppPalette.indigoPill,
                                    foreground: .white,
                                    minHeight: 50
                                )
                            )
                            .disabled(isActivating || trimmedKey.isEmpty)
                        }
                    }

                    SectionCard(padding: 18) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("What's included in GamePad Pro")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(AppPalette.textPrimary)

                            featureRow(
                                icon: "person.3.fill",
                                title: "P1–P4 Local Multiplayer",
                                subtitle: "Connect up to 4 phones or tablets to one host"
                            )
                            featureRow(
                                icon: "laptopcomputer.and.iphone",
                                title: "One Key, Every Device",
                                subtitle: "Unlocks iOS, iPadOS, Android, Windows & macOS"
                            )
                            featureRow(
                                icon: "paintpalette.fill",
                                title: "All Themes & Layouts",
                                subtitle: "10 Custom Pokémon Themes, gyro aiming & presets"
                            )
                            featureRow(
                                icon: "lock.shield.fill",
                                title: "Hardware-Backed Keystore",
                                subtitle: "Securely verified & bound on your device"
                            )
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: 500)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .sheet(isPresented: $showQrScanner) {
            QrScannerView(
                onScanned: { _ in },
                onRawText: { raw in
                    let extracted = LicenseVerifier.extractKey(from: raw).trimmingCharacters(in: .whitespacesAndNewlines)
                    if extracted.uppercased().hasPrefix("GPP1") && extracted.count >= 16 {
                        keyText = extracted
                        errorMsg = nil
                        showQrScanner = false
                        return true
                    }
                    return false
                },
                rawErrorHint: "Not a valid GPP1 license QR code."
            )
            .environmentObject(appState)
        }
        .onAppear {
            if let initialKey, !initialKey.isEmpty {
                keyText = initialKey
            } else {
                consumePendingKey()
            }
        }
        .onChange(of: appState.pendingDeepLinkKey) { _ in
            consumePendingKey()
        }
    }

    private func featureRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(AppPalette.indigoBright)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(AppPalette.indigoShell.opacity(0.45))
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(AppPalette.textPrimary)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(AppPalette.textSecondary)
            }
        }
    }

    private func consumePendingKey() {
        guard let pending = appState.pendingDeepLinkKey, !pending.isEmpty else { return }
        keyText = pending
        errorMsg = nil
        appState.pendingDeepLinkKey = nil
    }

    private func activate() {
        let raw = trimmedKey
        guard !raw.isEmpty, !isActivating else { return }
        isActivating = true
        keyFocused = false
        Task {
            let err = await appState.activateLicense(raw)
            withAnimation {
                errorMsg = err
            }
            isActivating = false
            if err == nil {
                onActivated?()
                dismiss()
            }
        }
    }
}
#endif

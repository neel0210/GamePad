#if os(iOS)
import SwiftUI
import UIKit
import GamePadCore

struct SettingsView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var licenseInput = ""
    @State private var licenseError: String?
    @State private var isActivatingLicense = false
    @State private var showDeactivateConfirm = false
    @FocusState private var licenseFieldFocused: Bool

    private var isWide: Bool { sizeClass == .regular }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.91"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppPalette.bgDeep.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        headerBar

                        SectionCard(padding: 0) {
                            VStack(spacing: 0) {
                                settingsNavRow(
                                    title: "Controller",
                                    subtitle: "Feel, dead zone, gyro aiming, skins",
                                    isPro: true
                                ) {
                                    settingsSubpage("Controller") {
                                        groupHeader("Controller Feel")
                                        controllerFeelCard
                                        groupHeader("Gyro Aiming", isPro: true)
                                        gyroCard
                                        groupHeader("Controller Skin")
                                        skinCard
                                    }
                                }
                                Divider().background(AppPalette.cardBorder).padding(.horizontal, 16)
                                settingsNavRow(
                                    title: "Sound & Haptics",
                                    subtitle: "Vibration feedback and strength"
                                ) {
                                    settingsSubpage("Sound & Haptics") {
                                        hapticsCard
                                    }
                                }
                                Divider().background(AppPalette.cardBorder).padding(.horizontal, 16)
                                settingsNavRow(
                                    title: "Display",
                                    subtitle: "Keep screen on, FPS counter, left-handed"
                                ) {
                                    settingsSubpage("Display") {
                                        displayCard
                                    }
                                }
                                Divider().background(AppPalette.cardBorder).padding(.horizontal, 16)
                                settingsNavRow(
                                    title: "Connection",
                                    subtitle: "Auto-reconnect, clipboard sync"
                                ) {
                                    settingsSubpage("Connection") {
                                        connectionCard
                                    }
                                }
                                Divider().background(AppPalette.cardBorder).padding(.horizontal, 16)
                                settingsNavRow(
                                    title: "GamePad Pro",
                                    subtitle: "License status and Pro features"
                                ) {
                                    settingsSubpage("GamePad Pro") {
                                        licenseCard
                                    }
                                }
                                Divider().background(AppPalette.cardBorder).padding(.horizontal, 16)
                                settingsNavRow(
                                    title: "Updates",
                                    subtitle: "Check for new releases"
                                ) {
                                    settingsSubpage("Updates") {
                                        updatesCard
                                    }
                                }
                                Divider().background(AppPalette.cardBorder).padding(.horizontal, 16)
                                settingsNavRow(
                                    title: "Help",
                                    subtitle: "FAQ, license & repository"
                                ) {
                                    settingsSubpage("Help") {
                                        aboutCard
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, isWide ? 24 : 18)
                    .padding(.vertical, 18)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Settings")
            .toolbar(.hidden, for: .navigationBar)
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
                consumePendingDeepLinkKey()
            }
            .onChange(of: appState.pendingDeepLinkKey) { _ in
                consumePendingDeepLinkKey()
            }
        }
        .tint(AppPalette.indigoBright)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack {
            Text("Settings")
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(AppPalette.textPrimary)
            Spacer()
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
        .padding(.bottom, 4)
    }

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

    private func settingsNavRow<Dest: View>(
        title: String,
        subtitle: String,
        isPro: Bool = false,
        @ViewBuilder destination: () -> Dest
    ) -> some View {
        NavigationLink(destination: destination) {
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

    private func settingsSubpage<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ZStack {
            AppPalette.bgDeep.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    content()
                }
                .padding(.horizontal, isWide ? 24 : 18)
                .padding(.vertical, 18)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Cards

    private var hapticsCard: some View {
        SectionCard(padding: 16) {
            toggleRow(
                title: "Haptic feedback",
                subtitle: appState.hapticsEnabled ? "Vibrate on button press" : "Disabled",
                isOn: $appState.hapticsEnabled
            )
        }
    }

    private var controllerFeelCard: some View {
        SectionCard(padding: 16) {
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Console layout")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.textPrimary)
                        Text(isPad ? "Saves separate landscape & portrait layouts" : "Active controller layout")
                            .font(.system(size: 12))
                            .foregroundColor(AppPalette.textSecondary)
                    }
                    Spacer()
                    Picker("Console", selection: $appState.consoleLayout) {
                        ForEach(ConsoleLayoutType.allCases) { layout in
                            Text(layout.shortLabel).tag(layout)
                        }
                    }
                    .labelsHidden()
                    .tint(AppPalette.indigoBright)
                }
                .padding(.vertical, 6)

                Divider().background(AppPalette.cardBorder)

                sliderRow(
                    label: "Stick & D-Pad dead zone",
                    valueText: "\(Int(appState.deadZone * 100))%",
                    value: $appState.deadZone,
                    range: 0.05...0.35
                )
            }
        }
    }

    private var updatesCard: some View {
        SectionCard(padding: 16) {
            IOSUpdateStatusRow(updater: appState.updater)
        }
    }

    private var controllerCard: some View {
        SectionCard(padding: 16) {
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Console layout")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.textPrimary)
                        Text(isPad ? "Saves separate landscape & portrait layouts" : "Active controller layout")
                            .font(.system(size: 12))
                            .foregroundColor(AppPalette.textSecondary)
                    }
                    Spacer()
                    Picker("Console", selection: $appState.consoleLayout) {
                        ForEach(ConsoleLayoutType.allCases) { layout in
                            Text(layout.shortLabel).tag(layout)
                        }
                    }
                    .labelsHidden()
                    .tint(AppPalette.indigoBright)
                }
                .padding(.vertical, 6)

                Divider().background(AppPalette.cardBorder)

                toggleRow(
                    title: "Haptic feedback",
                    subtitle: appState.hapticsEnabled ? "Vibrate on button press" : "Disabled",
                    isOn: $appState.hapticsEnabled
                )

                Divider().background(AppPalette.cardBorder)

                sliderRow(
                    label: "Stick & D-Pad dead zone",
                    valueText: "\(Int(appState.deadZone * 100))%",
                    value: $appState.deadZone,
                    range: 0.05...0.35
                )

                if let controllerName = appState.connectedPhysicalControllerName {
                    Divider().background(AppPalette.cardBorder)
                    HStack {
                        Text("Hardware controller")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.textPrimary)
                        Spacer()
                        Text(controllerName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(AppPalette.appEmeraldBright)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private var gyroCard: some View {
        SectionCard(padding: 16) {
            VStack(spacing: 0) {
                toggleRow(
                    title: "Gyro aiming",
                    subtitle: appState.gyroEnabled ? "On — active while connected" : "Tilt and turn the device to aim",
                    isOn: $appState.gyroEnabled
                )
                if appState.gyroEnabled {
                    Divider().background(AppPalette.cardBorder)
                    sliderRow(
                        label: "Gyro sensitivity",
                        valueText: String(format: "%.1f×", appState.gyroSensitivity),
                        value: $appState.gyroSensitivity,
                        range: 0.2...3.0
                    )
                }
            }
        }
    }

    private var skinCard: some View {
        SectionCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                let coreCols = Array(repeating: GridItem(.flexible(), spacing: 8), count: isWide ? 4 : 2)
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
                            if appState.hapticsEnabled { appState.haptics.tap(.light) }
                        }
                    }
                }

                if appState.hasAccentThemes {
                    Divider().background(AppPalette.cardBorder)

                    HStack(spacing: 8) {
                        Text("Accent Edition")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.textPrimary)
                        ProBadge()
                        Spacer()
                    }

                    let accentCols = Array(repeating: GridItem(.flexible(), spacing: 8), count: isWide ? 3 : 2)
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
                                if appState.hapticsEnabled { appState.haptics.tap(.light) }
                            }
                        }
                    }
                }
            }
        }
    }

    private var licenseCard: some View {
        SectionCard(padding: 16) {
            if appState.isProUnlocked, let lic = appState.licensePayload {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 22))
                            .foregroundColor(AppPalette.appEmeraldBright)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lic.isLifetime ? "Lifetime Pro Active" : "Pro Active")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(AppPalette.textPrimary)
                            Text("License ID: \(lic.licenseIdHex)")
                                .font(.system(size: 12).monospaced())
                                .foregroundColor(AppPalette.textSecondary)
                                .textSelection(.enabled)
                        }
                    }
                    Button("Deactivate License") {
                        showDeactivateConfirm = true
                    }
                    .buttonStyle(AndroidOutlineButtonStyle(borderColor: AppPalette.accentRed.opacity(0.6), foreground: AppPalette.accentRed))
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    proShowcaseBlock

                    Divider().background(AppPalette.cardBorder)

                    TextField("GPP1-XXXX-XXXX-…", text: $licenseInput)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.system(size: 13).monospaced())
                        .focused($licenseFieldFocused)
                        .submitLabel(.done)
                        .onSubmit(activate)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 48)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(AppPalette.cardInset)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(
                                    licenseError != nil
                                        ? AppPalette.accentRed
                                        : (licenseFieldFocused ? AppPalette.indigoBright : AppPalette.cardBorder),
                                    lineWidth: licenseFieldFocused ? 1.5 : 1
                                )
                        )
                        .foregroundColor(AppPalette.textPrimary)

                    if let licenseError {
                        Text(licenseError)
                            .font(.system(size: 13))
                            .foregroundColor(AppPalette.errorTextSoft)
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
                            if let raw = UIPasteboard.general.string {
                                licenseInput = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                                licenseError = nil
                            }
                        } label: {
                            Label("Paste", systemImage: "doc.on.clipboard")
                        }
                        .buttonStyle(AndroidOutlineButtonStyle(minHeight: 46))
                        .frame(maxWidth: 130)

                        Button(isActivatingLicense ? "Activating…" : "Activate License", action: activate)
                            .buttonStyle(
                                AndroidFillButtonStyle(
                                    background: AppPalette.indigoPill,
                                    foreground: .white,
                                    minHeight: 46
                                )
                            )
                            .disabled(isActivatingLicense || licenseInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    private var proShowcaseBlock: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("What you get with GamePad Pro")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(AppPalette.textPrimary)
            proFeatureRow(icon: "person.3.fill", title: "P1–P4 Local Multiplayer", subtitle: "Connect up to 4 phones or tablets to one host")
            proFeatureRow(icon: "paintpalette.fill", title: "10 Custom Accent Themes", subtitle: "Exclusive skins & artwork on phone, tablet, and host")
            proFeatureRow(icon: "laptopcomputer.and.iphone", title: "One Key, Every Device", subtitle: "Unlocks iOS, iPadOS, Android, Windows & macOS")
            proFeatureRow(icon: "arrow.triangle.2.circlepath", title: "Seamless Updates", subtitle: "Keep your license & paired hosts across updates")
            Text("Free mode supports P1 single-player.")
                .font(.system(size: 11.5))
                .foregroundColor(AppPalette.textSecondary)
                .padding(.top, 2)
        }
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

    private var displayCard: some View {
        SectionCard(padding: 16) {
            toggleRow(
                title: "Keep screen on",
                subtitle: "Prevent sleep while controller is open",
                isOn: $appState.keepScreenAwake
            )
        }
    }

    private var connectionCard: some View {
        SectionCard(padding: 16) {
            toggleRow(
                title: "Clipboard sync",
                subtitle: "Opt-in text sharing to paired PC (4 KB max)",
                isOn: $appState.clipboardSyncEnabled
            )
        }
    }

    private var aboutCard: some View {
        SectionCard(padding: 16) {
            VStack(spacing: 0) {
                HStack {
                    Text("GamePad Remote")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppPalette.textPrimary)
                    Spacer()
                    Text("v\(appVersion)")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundColor(AppPalette.textSecondary)
                }
                .padding(.vertical, 6)

                Divider().background(AppPalette.cardBorder)

                IOSUpdateStatusRow(updater: appState.updater)

                Divider().background(AppPalette.cardBorder)

                NavigationLink {
                    DeveloperView()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Developer")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(AppPalette.textPrimary)
                            Text("Creator info & links")
                                .font(.system(size: 12))
                                .foregroundColor(AppPalette.textSecondary)
                        }
                        Spacer()
                        Text("neel0210 ›")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.indigoBright)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Reusable rows (exact Android SettingsScreen rows)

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

    private func consumePendingDeepLinkKey() {
        guard let pending = appState.pendingDeepLinkKey else { return }
        licenseInput = pending
        licenseError = nil
        appState.pendingDeepLinkKey = nil
    }

    private func activate() {
        let key = licenseInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !isActivatingLicense else { return }
        isActivatingLicense = true
        Task {
            let error = await appState.activateLicense(key)
            withAnimation {
                licenseError = error
            }
            isActivatingLicense = false
            if error == nil {
                licenseInput = ""
                licenseFieldFocused = false
            }
        }
    }
}

private struct IOSUpdateStatusRow: View {
    @ObservedObject var updater: AppUpdateChecker
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("App Updates")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppPalette.textPrimary)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(subtitleColor)
            }
            Spacer()
            switch updater.status {
            case .checking:
                ProgressView()
                    .tint(AppPalette.indigoBright)
            case let .available(_, releaseUrl, ipaUrl):
                Button("Update") {
                    openURL(ipaUrl ?? releaseUrl)
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(AppPalette.indigoBright)
                )
                .buttonStyle(.plain)
            default:
                Button("Check") {
                    updater.checkForUpdates()
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(AppPalette.indigoBright)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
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
        .padding(.vertical, 8)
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
        case .available: return AppPalette.indigoBright
        case .error: return AppPalette.accentRed
        default: return AppPalette.textSecondary
        }
    }
}
#endif

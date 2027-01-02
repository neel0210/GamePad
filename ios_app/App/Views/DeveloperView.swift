#if os(iOS)
import SwiftUI
import UIKit
import GamePadCore

struct DeveloperView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL

    @State private var copiedHandle = false
    @State private var copyResetTask: Task<Void, Never>?

    private var isWide: Bool { sizeClass == .regular }

    private let developerHandle = "neel0210"
    private let avatarURLString = "https://github.com/neel0210.png?size=256"
    private let githubProfileURLString = "https://github.com/neel0210"
    private let repositoryURLString = "https://github.com/neel0210/GamePad"
    private let issuesURLString = "https://github.com/neel0210/GamePad/issues"

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.97.4"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    private var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "com.gamepad.remote.ios"
    }

    var body: some View {
        ZStack {
            AppPalette.bgDeep.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    profileCard

                    groupHeader("Links")
                    linksCard

                    groupHeader("Project Info")
                    projectInfoCard

                    footerNote
                }
                .padding(.horizontal, isWide ? 24 : 18)
                .padding(.vertical, 18)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Developer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(AppPalette.bgDeep, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .tint(AppPalette.indigoBright)
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    // MARK: - Sections

    private var profileAvatar: some View {
        AsyncImage(url: URL(string: avatarURLString)) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            default:
                LogoBadge(size: 56)
            }
        }
        .frame(width: 56, height: 56)
        .background(AppPalette.indigoShell)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(AppPalette.indigoBright.opacity(0.55), lineWidth: 1.2)
        )
        .accessibilityLabel("\(developerHandle) profile avatar")
    }

    private var profileCard: some View {
        SectionCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    profileAvatar

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(developerHandle)
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(AppPalette.textPrimary)
                                .textSelection(.enabled)

                            Text("DEV")
                                .font(.system(size: 10.5, weight: .bold))
                                .tracking(0.8)
                                .foregroundColor(AppPalette.indigoBright)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(AppPalette.indigoWell)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(AppPalette.indigoPill, lineWidth: 1)
                                )
                        }

                        Text("Creator & Maintainer")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(AppPalette.textSecondary)
                    }

                    Spacer(minLength: 0)
                }

                Text(
                    appState.isProUnlocked
                        ? "Creator of GamePad Pro — a low-latency wireless controller app built for iOS, iPadOS, Android, Windows, and macOS."
                        : "Creator of GamePad — a low-latency wireless controller app built for iOS, iPadOS, Android, Windows, and macOS."
                )
                    .font(.system(size: 13))
                    .foregroundColor(AppPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    copyHandle()
                } label: {
                    Label(
                        copiedHandle ? "Copied @\(developerHandle)" : "Copy @\(developerHandle)",
                        systemImage: copiedHandle ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(
                    AndroidOutlineButtonStyle(
                        borderColor: copiedHandle ? AppPalette.appEmeraldBright.opacity(0.6) : AppPalette.cardBorder,
                        foreground: copiedHandle ? AppPalette.appEmeraldBright : AppPalette.textPrimary,
                        minHeight: 42
                    )
                )
            }
        }
    }

    private var linksCard: some View {
        SectionCard(padding: 16) {
            VStack(spacing: 0) {
                linkRow(
                    icon: "person.crop.circle.fill",
                    title: "GitHub Profile",
                    subtitle: "github.com/\(developerHandle)",
                    urlString: githubProfileURLString
                )

                Divider().background(AppPalette.cardBorder)

                linkRow(
                    icon: "shippingbox.fill",
                    title: "GamePad Repository",
                    subtitle: "github.com/\(developerHandle)/GamePad",
                    urlString: repositoryURLString
                )

                Divider().background(AppPalette.cardBorder)

                linkRow(
                    icon: "exclamationmark.bubble.fill",
                    title: "Issues & Feedback",
                    subtitle: "Report bugs or request features",
                    urlString: issuesURLString
                )
            }
        }
    }

    private var projectInfoCard: some View {
        SectionCard(padding: 16) {
            VStack(spacing: 0) {
                infoRow(label: "Developer", value: developerHandle, monospaced: true)
                Divider().background(AppPalette.cardBorder)
                infoRow(label: "App Version", value: "v\(appVersion)", monospaced: true)
                Divider().background(AppPalette.cardBorder)
                infoRow(label: "Bundle ID", value: bundleIdentifier, monospaced: true)
                Divider().background(AppPalette.cardBorder)
                infoRow(label: "Protocol", value: "v2 (SPAKE2-P256 / ChaCha20)", monospaced: false)
                if appState.isProUnlocked {
                    Divider().background(AppPalette.cardBorder)
                    infoRow(
                        label: "License",
                        value: "Pro Active",
                        valueColor: AppPalette.appEmeraldBright
                    )
                }
            }
        }
    }

    private var footerNote: some View {
        HStack(spacing: 6) {
            LogoBadge(size: 16)
            Text("Built by \(developerHandle)")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(AppPalette.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    // MARK: - Helpers

    private func groupHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .bold))
            .tracking(0.6)
            .foregroundColor(AppPalette.textSecondary)
            .padding(.horizontal, 4)
            .padding(.top, 4)
    }

    private func linkRow(icon: String, title: String, subtitle: String, urlString: String) -> some View {
        Button {
            if let url = URL(string: urlString) {
                openURL(url)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(AppPalette.indigoBright)
                    .frame(width: 34, height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(AppPalette.cardSurfaceElevated)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppPalette.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(AppPalette.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(AppPalette.indigoBright)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func infoRow(
        label: String,
        value: String,
        monospaced: Bool = false,
        valueColor: Color = AppPalette.textSecondary
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(AppPalette.textPrimary)
            Spacer(minLength: 8)
            Text(value)
                .font(monospaced ? .system(size: 13).monospaced() : .system(size: 13))
                .foregroundColor(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .textSelection(.enabled)
        }
        .padding(.vertical, 9)
    }

    @MainActor
    private func copyHandle() {
        UIPasteboard.general.string = developerHandle
        if appState.hapticsEnabled {
            appState.haptics.tap(.light)
        }
        withAnimation(.easeInOut(duration: 0.15)) {
            copiedHandle = true
        }
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.15)) {
                copiedHandle = false
            }
        }
    }
}

// MARK: - Exact Android AboutScreen & TroubleshootingScreen (`AboutAndHelpScreens.kt`)

struct AboutView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var onClose: (() -> Void)? = nil

    @State private var showTroubleshooting = false
    @State private var showDeveloper = false

    private let githubURL = URL(string: "https://github.com/neel0210/GamePad")!

    var body: some View {
        ZStack {
            AppPalette.bgDeep.ignoresSafeArea()

            if showTroubleshooting {
                TroubleshootingView {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showTroubleshooting = false
                    }
                }
                .transition(.opacity)
            } else if showDeveloper {
                NavigationStack {
                    DeveloperView()
                        .environmentObject(appState)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Back") {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        showDeveloper = false
                                    }
                                }
                                .foregroundColor(AppPalette.indigoBright)
                            }
                        }
                }
                .transition(.opacity)
            } else {
                aboutContent
                    .transition(.opacity)
            }
        }
    }

    private var aboutContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GamePadHeader(
                    title: "About",
                    statusText: "v\(appState.appVersionString)"
                )

                SectionCard(padding: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text(appState.isProUnlocked ? "GamePad Pro" : "GamePad")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(AppPalette.textPrimary)
                            if appState.isProUnlocked {
                                ProBadge()
                            }
                        }

                        Text(
                            appState.isProUnlocked
                                ? "Low-latency wireless controller for PC and Mac with encrypted SPAKE2-P256 pairing, customizable console layouts, gyro aiming, macros, and P1–P4 local multiplayer."
                                : "Low-latency wireless controller for PC and Mac with encrypted SPAKE2-P256 pairing and customizable console layouts. Upgrade to GamePad Pro for gyro aiming, 10 Pokémon themes, and P1–P4 multiplayer."
                        )
                        .font(.system(size: 13))
                        .foregroundColor(AppPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                        Text("Developer: Neel (Neel0210)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(AppPalette.textPrimary)
                            .padding(.top, 2)

                        HStack(spacing: 10) {
                            Button("GitHub") {
                                openURL(githubURL)
                            }
                            .buttonStyle(AndroidOutlineButtonStyle(minHeight: 42))

                            Button("Developer ›") {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    showDeveloper = true
                                }
                            }
                            .buttonStyle(AndroidOutlineButtonStyle(foreground: AppPalette.indigoBright, minHeight: 42))
                        }
                        .padding(.top, 2)
                    }
                }

                SectionCard(padding: 18) {
                    AboutUpdatesSection(updater: appState.updater)
                }

                SectionCard(padding: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Open-source licenses")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(AppPalette.textPrimary)
                        Text("Built with SwiftUI, Network.framework, CryptoKit, CoreMotion, AVFoundation, and GameController. Protocol and third-party license notices are published in the GamePad GitHub repository.")
                            .font(.system(size: 13))
                            .foregroundColor(AppPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showTroubleshooting = true
                    }
                } label: {
                    HStack {
                        Text("Troubleshooting")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.textPrimary)
                        Spacer()
                        Text("›")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundColor(AppPalette.textSecondary)
                    }
                }
                .buttonStyle(AndroidOutlineButtonStyle(minHeight: 46))

                Button("Back") {
                    if let onClose {
                        onClose()
                    } else {
                        dismiss()
                    }
                }
                .buttonStyle(AndroidOutlineButtonStyle(minHeight: 44))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 18)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct AboutUpdatesSection: View {
    @ObservedObject var updater: AppUpdateChecker
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Updates")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(AppPalette.textPrimary)
                    Text("v\(updater.currentVersion) · \(updater.currentBuildSha)")
                        .font(.system(size: 12).monospaced())
                        .foregroundColor(AppPalette.textMuted)
                }
                Spacer()
                if case .checking = updater.status {
                    ProgressView().tint(AppPalette.indigoBright)
                }
            }

            Text(statusText)
                .font(.system(size: 13))
                .foregroundColor(statusColor)

            switch updater.status {
            case let .available(_, releaseUrl, ipaUrl):
                HStack(spacing: 10) {
                    Button("Install update") {
                        openURL(ipaUrl ?? releaseUrl)
                    }
                    .buttonStyle(AndroidFillButtonStyle(background: AppPalette.accentRed, foreground: .white, minHeight: 42))

                    Button("Check again") {
                        updater.checkForUpdates()
                    }
                    .buttonStyle(AndroidOutlineButtonStyle(minHeight: 42))
                }
            default:
                Button("Check for updates") {
                    updater.checkForUpdates()
                }
                .buttonStyle(AndroidOutlineButtonStyle(minHeight: 42))
                .disabled(updater.status == .checking)
            }
        }
    }

    private var statusText: String {
        switch updater.status {
        case .idle: return "Check GitHub Releases for newer verified builds."
        case .checking: return "Checking for updates…"
        case .upToDate(let v): return "Up to date (v\(v))."
        case .available(let v, _, _): return "Update available: \(v)"
        case .error(let msg): return msg
        }
    }

    private var statusColor: Color {
        switch updater.status {
        case .upToDate: return AppPalette.appEmeraldBright
        case .available: return AppPalette.appGold
        case .error: return AppPalette.accentRed
        default: return AppPalette.textSecondary
        }
    }
}

struct TroubleshootingView: View {
    let onBack: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GamePadHeader(title: "Troubleshooting")

                troubleCard(
                    title: "Host not discovered on Wi-Fi",
                    body: "Make sure both your phone and computer are on the same Wi-Fi network with AP isolation disabled, GamePad Host is running, and Local Network permission is enabled in iOS Settings. You can always pair manually using the host's IP address and 6-digit PIN."
                )

                troubleCard(
                    title: "Input lag or disconnects",
                    body: "Use a 5 GHz Wi-Fi network when possible, keep Low Power Mode off while playing, and enable Keep screen on in Display settings. If the host changes IP address, rescan on the home screen to reconnect."
                )

                Button("Back", action: onBack)
                    .buttonStyle(AndroidOutlineButtonStyle(minHeight: 44))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 18)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
    }

    private func troubleCard(title: String, body: String) -> some View {
        SectionCard(padding: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(AppPalette.textPrimary)
                Text(body)
                    .font(.system(size: 13))
                    .foregroundColor(AppPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
#endif

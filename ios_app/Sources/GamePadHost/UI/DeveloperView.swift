#if os(macOS)
import AppKit
import SwiftUI

struct MacDeveloperPane: View {
    @ObservedObject var controller: HostController
    @ObservedObject var updater: AppUpdater
    @Environment(\.openURL) private var openURL

    @State private var copiedHandle = false
    @State private var copyResetTask: Task<Void, Never>?

    private let developerHandle = "neel0210"
    private let avatarURLString = "https://github.com/neel0210.png?size=256"
    private let githubProfileURLString = "https://github.com/neel0210"
    private let repositoryURLString = "https://github.com/neel0210/GamePad"
    private let releasesURLString = "https://github.com/neel0210/GamePad/releases"
    private let issuesURLString = "https://github.com/neel0210/GamePad/issues"

    private var buildShaShort: String {
        String(updater.currentBuildSha.prefix(7))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Developer")
            profileCard

            sectionTitle("Links")
            linksCard

            sectionTitle("Project Info")
            projectInfoCard

            Text("Built by \(developerHandle)")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(HostTheme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 4)
        }
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    // MARK: - Cards

    private var profileAvatar: some View {
        AsyncImage(url: URL(string: avatarURLString)) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            default:
                ZStack {
                    LinearGradient(
                        colors: [HostTheme.shell, HostTheme.shellAccent],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white)
                }
            }
        }
        .frame(width: 50, height: 50)
        .background(HostTheme.shell)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(HostTheme.shellAccent.opacity(0.65), lineWidth: 1.2)
        )
        .accessibilityLabel("\(developerHandle) profile avatar")
    }

    private var profileCard: some View {
        SurfacePanel(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    profileAvatar

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(developerHandle)
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(HostTheme.textPrimary)
                                .textSelection(.enabled)

                            Text("DEV")
                                .font(.system(size: 10, weight: .bold))
                                .tracking(0.8)
                                .foregroundColor(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(HostTheme.shell)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .stroke(HostTheme.shellAccent, lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }

                        Text("Creator & Maintainer")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(HostTheme.textSecondary)
                    }

                    Spacer()

                    Button {
                        copyHandle()
                    } label: {
                        Label(
                            copiedHandle ? "Copied" : "Copy @\(developerHandle)",
                            systemImage: copiedHandle ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                }

                Text(
                    controller.isProUnlocked
                        ? "Creator of GamePad Pro — a low-latency encrypted wireless controller suite for macOS, Windows, iOS, iPadOS, and Android."
                        : "Creator of GamePad — a low-latency encrypted wireless controller suite for macOS, Windows, iOS, iPadOS, and Android."
                )
                    .font(.system(size: 12.5))
                    .foregroundColor(HostTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var linksCard: some View {
        SurfacePanel(padding: 0) {
            VStack(spacing: 0) {
                linkRow(
                    icon: "person.crop.circle.fill",
                    title: "GitHub Profile",
                    subtitle: "github.com/\(developerHandle)",
                    urlString: githubProfileURLString
                )
                Divider().overlay(HostTheme.border)
                linkRow(
                    icon: "shippingbox.fill",
                    title: "GamePad Repository",
                    subtitle: "github.com/\(developerHandle)/GamePad",
                    urlString: repositoryURLString
                )
                Divider().overlay(HostTheme.border)
                linkRow(
                    icon: "arrow.down.circle.fill",
                    title: "Releases",
                    subtitle: "Download signed desktop & mobile builds",
                    urlString: releasesURLString
                )
                Divider().overlay(HostTheme.border)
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
        SurfacePanel(padding: 0) {
            VStack(spacing: 0) {
                infoRow(label: "Developer", value: developerHandle, monospaced: true)
                Divider().overlay(HostTheme.border)
                infoRow(label: "Host Version", value: "v\(updater.currentVersion) (\(buildShaShort))", monospaced: true)
                Divider().overlay(HostTheme.border)
                infoRow(label: "Platform", value: "macOS (SwiftUI)")
                Divider().overlay(HostTheme.border)
                infoRow(label: "Protocol", value: "v2 (SPAKE2-P256 / ChaCha20)")
                Divider().overlay(HostTheme.border)
                infoRow(label: "Discovery", value: "Bonjour (_gamepad._tcp)", monospaced: true)
                if controller.isProUnlocked {
                    Divider().overlay(HostTheme.border)
                    infoRow(
                        label: "License",
                        value: controller.isLocalPro ? "Pro Active" : "Pro Connected",
                        valueColor: HostTheme.statusGreen
                    )
                }
            }
        }
    }

    // MARK: - Helpers

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .bold))
            .textCase(.uppercase)
            .foregroundColor(HostTheme.textSecondary)
    }

    private func linkRow(icon: String, title: String, subtitle: String, urlString: String) -> some View {
        Button {
            if let url = URL(string: urlString) {
                openURL(url)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(HostTheme.shellAccent)
                    .frame(width: 30, height: 30)
                    .background(HostTheme.surfaceInset)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(HostTheme.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(HostTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(HostTheme.textSecondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func infoRow(
        label: String,
        value: String,
        monospaced: Bool = false,
        valueColor: Color = HostTheme.textSecondary
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(HostTheme.textPrimary)
            Spacer(minLength: 8)
            Text(value)
                .font(monospaced ? .system(size: 12, design: .monospaced) : .system(size: 12.5))
                .foregroundColor(valueColor)
                .lineLimit(1)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @MainActor
    private func copyHandle() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(developerHandle, forType: .string)
        copiedHandle = true
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            copiedHandle = false
        }
    }
}
#endif

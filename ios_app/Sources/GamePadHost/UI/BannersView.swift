#if os(macOS)
import SwiftUI

struct UpdateBannerView: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        VStack(spacing: 8) {
            if updater.isRunningOutsideApplications {
                HStack(spacing: 10) {
                    Text("Install GamePad Host to Applications for automatic seamless updates")
                        .font(.caption)
                        .foregroundColor(HostTheme.textPrimary)
                    Spacer()
                    Button("Install to Applications") { updater.installToApplications() }
                        .font(.caption)
                        .buttonStyle(.borderedProminent)
                        .tint(HostTheme.action)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(HostTheme.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(HostTheme.cardBorder, lineWidth: 1))
                .cornerRadius(8)
            }

            switch updater.status {
            case .available(let version, _, let url, let sigUrl):
                HStack(spacing: 10) {
                    Text("Update available: \(version)")
                        .font(.caption)
                        .foregroundColor(HostTheme.accentAmber)
                    Spacer()
                    Button("Install & Relaunch") { updater.downloadAndInstall(from: url, sigUrl: sigUrl) }
                        .font(.caption)
                        .buttonStyle(.borderedProminent)
                        .tint(HostTheme.accentRed)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(HostTheme.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(HostTheme.accentAmber.opacity(0.6), lineWidth: 1))
                .cornerRadius(8)
            case .downloading(let progress):
                HStack(spacing: 10) {
                    Text("Downloading update (\(Int(progress * 100))%)…")
                        .font(.caption)
                        .foregroundColor(HostTheme.textSecondary)
                    ProgressView(value: progress)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(HostTheme.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(HostTheme.cardBorder, lineWidth: 1))
                .cornerRadius(8)
            case .installing:
                HStack(spacing: 10) {
                    Text("Installing to Applications…")
                        .font(.caption)
                        .foregroundColor(HostTheme.textSecondary)
                    Spacer()
                    ProgressView().controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(HostTheme.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(HostTheme.cardBorder, lineWidth: 1))
                .cornerRadius(8)
            case .readyToRelaunch:
                HStack(spacing: 10) {
                    Text("Update staged, relaunching…")
                        .font(.caption)
                        .foregroundColor(HostTheme.statusGreen)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(HostTheme.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(HostTheme.statusGreen.opacity(0.6), lineWidth: 1))
                .cornerRadius(8)
            case .error(let message):
                HStack(spacing: 10) {
                    Text("Update error: \(message)")
                        .font(.caption)
                        .foregroundColor(HostTheme.accentRed)
                        .lineLimit(2)
                    Spacer()
                    Button("Retry") { updater.checkForUpdates() }
                        .font(.caption)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(HostTheme.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(HostTheme.accentRed.opacity(0.6), lineWidth: 1))
                .cornerRadius(8)
            default:
                EmptyView()
            }
        }
    }
}
#endif

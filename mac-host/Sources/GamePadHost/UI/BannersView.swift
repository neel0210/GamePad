import SwiftUI

struct UpdateBannerView: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        switch updater.status {
        case .available(let version, _, let url, let sigUrl):
            HStack(spacing: 10) {
                Text("Update available: \(version)")
                    .font(.caption)
                    .foregroundColor(HostTheme.accentAmber)
                Spacer()
                Button("Install update") { updater.downloadAndInstall(from: url, sigUrl: sigUrl) }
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

struct PermissionsBannerView: View {
    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        if !permissions.hardCheckReport.allPassed {
            HStack(spacing: 10) {
                Text(permissions.summaryText)
                    .font(.caption)
                    .foregroundColor(HostTheme.accentAmber)
                Button("Fix Missing") { permissions.fixFirstMissing() }
                    .font(.caption)
                Spacer()
                Button("Reset TCC") { permissions.resetOldAccessibilityEntries() }
                    .font(.caption)
                Button("Hard Check") { permissions.runHardCheck(interactive: true) }
                    .font(.caption)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(HostTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(HostTheme.accentAmber.opacity(0.6), lineWidth: 1))
            .cornerRadius(8)
        }
    }
}

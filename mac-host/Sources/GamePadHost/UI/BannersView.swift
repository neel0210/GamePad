import SwiftUI

struct UpdateBannerView: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        switch updater.status {
        case .available(let version, _, let url, let sigUrl):
            HStack(spacing: 10) {
                Text("Update available: \(version)")
                    .font(.caption)
                    .foregroundColor(PokeTheme.pokeAmber)
                Spacer()
                Button("Install update") { updater.downloadAndInstall(from: url, sigUrl: sigUrl) }
                    .font(.caption)
                    .buttonStyle(.borderedProminent)
                    .tint(PokeTheme.pokeRed)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.pokeAmber.opacity(0.6), lineWidth: 1))
            .cornerRadius(8)
        case .downloading(let progress):
            HStack(spacing: 10) {
                Text("Downloading update (\(Int(progress * 100))%)…")
                    .font(.caption)
                    .foregroundColor(PokeTheme.textSecondary)
                ProgressView(value: progress)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.cardBorder, lineWidth: 1))
            .cornerRadius(8)
        case .readyToRelaunch:
            HStack(spacing: 10) {
                Text("Update staged, relaunching…")
                    .font(.caption)
                    .foregroundColor(PokeTheme.statusGreen)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.statusGreen.opacity(0.6), lineWidth: 1))
            .cornerRadius(8)
        case .error(let message):
            HStack(spacing: 10) {
                Text("Update error: \(message)")
                    .font(.caption)
                    .foregroundColor(PokeTheme.pokeRed)
                    .lineLimit(2)
                Spacer()
                Button("Retry") { updater.checkForUpdates() }
                    .font(.caption)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.pokeRed.opacity(0.6), lineWidth: 1))
            .cornerRadius(8)
        default:
            EmptyView()
        }
    }
}

struct PermissionsBannerView: View {
    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        if !permissions.hasAccessibility {
            HStack(spacing: 10) {
                Text("Accessibility permission required for input.")
                    .font(.caption)
                    .foregroundColor(PokeTheme.pokeAmber)
                Button("Grant access") { permissions.requestAccessibility() }
                    .font(.caption)
                Spacer()
                Button("Reset entries") { permissions.resetOldAccessibilityEntries() }
                    .font(.caption)
                Button("Refresh") { permissions.refresh(logResult: true) }
                    .font(.caption)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(PokeTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(PokeTheme.pokeAmber.opacity(0.6), lineWidth: 1))
            .cornerRadius(8)
        }
    }
}

import SwiftUI

struct LauncherTabView: View {
    @ObservedObject var launcher: EmulatorLauncher
    @State private var gameSearch: String = ""

    private var filteredGames: [LocalGameFile] {
        let query = gameSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return launcher.games }
        return launcher.games.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.ext.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Emulators (\(launcher.installedEmulators.count))")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(PokeTheme.textPrimary)
                    Spacer()
                    Button("Refresh") { launcher.scanEmulators() }
                        .font(.caption)
                    Button("Pick folder") { launcher.pickGamesFolder() }
                }
                if let folder = launcher.gamesFolderURL {
                    Text(folder.path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(PokeTheme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if launcher.installedEmulators.isEmpty {
                    Text("No supported emulators found in /Applications.")
                        .font(.caption)
                        .foregroundColor(PokeTheme.textMuted)
                } else {
                    ForEach(launcher.installedEmulators) { emu in
                        HStack {
                            Text(emu.name)
                            Spacer()
                            Button("Launch") { launcher.launch(emulator: emu) }
                        }
                    }
                }
                if !launcher.games.isEmpty {
                    Divider()
                    HStack {
                        Text("Games (\(filteredGames.count)/\(launcher.games.count))")
                            .font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        TextField("Search", text: $gameSearch)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .frame(width: 180)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(filteredGames.prefix(50)) { game in
                            HStack {
                                Text("\(game.title) [\(game.ext)]").lineLimit(1)
                                Spacer()
                                if let firstEmu = launcher.installedEmulators.first {
                                    Button("Play") { launcher.launch(emulator: firstEmu, game: game) }
                                }
                            }
                            .font(.caption)
                        }
                    }
                }
                Spacer()
            }
        }
    }
}

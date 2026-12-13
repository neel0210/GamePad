import SwiftUI

struct LibraryTabView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var launcher: EmulatorLauncher
    @Binding var selectedTab: HostTab
    @State private var searchQuery = ""
    @State private var showSearchBar = false
    @FocusState private var searchFocused: Bool

    private var filteredGames: [LocalGameFile] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return launcher.games }
        return launcher.games.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.ext.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Library")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundColor(PokeTheme.textPrimary)
                        Text(launcher.gamesFolderURL?.path ?? "No games folder selected")
                            .font(.system(size: 13))
                            .foregroundColor(PokeTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    if showSearchBar || !searchQuery.isEmpty {
                        TextField("Search", text: $searchQuery)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                            .focused($searchFocused)
                    }
                    Button("Choose folder") {
                        launcher.pickGamesFolder()
                    }
                    .buttonStyle(CleanSecondaryButtonStyle())
                }

                // Hidden ⌘F trigger per design spec
                Button("") {
                    showSearchBar = true
                    searchFocused = true
                }
                .keyboardShortcut("f", modifiers: .command)
                .frame(width: 0, height: 0)
                .opacity(0)

                if launcher.games.isEmpty {
                    SurfacePanel(padding: 36) {
                        VStack(spacing: 12) {
                            Button("Choose folder") {
                                launcher.pickGamesFolder()
                            }
                            .buttonStyle(CleanActionButtonStyle())
                            Text("Supports .gb, .gbc, .gba, .nds, .3ds, .cia, .nsp, and .xci files.")
                                .font(.system(size: 13))
                                .foregroundColor(PokeTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    SurfacePanel(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(filteredGames.enumerated()), id: \.element.id) { idx, game in
                                LibraryGameRowView(
                                    game: game,
                                    selectedEmulator: launcher.emulatorChoice(for: game),
                                    onSelectEmulator: { launcher.setEmulatorChoice($0, for: game) },
                                    onPlay: { chosen in
                                        controller.selectedEmulator = chosen
                                        if let app = launcher.installedApp(for: chosen) {
                                            launcher.launch(emulator: app, game: game)
                                        }
                                        selectedTab = .play
                                    }
                                )
                                if idx < filteredGames.count - 1 {
                                    Divider()
                                        .overlay(PokeTheme.border)
                                        .padding(.horizontal, 20)
                                }
                            }
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct LibraryGameRowView: View {
    let game: LocalGameFile
    let selectedEmulator: EmulatorId
    let onSelectEmulator: (EmulatorId) -> Void
    let onPlay: (EmulatorId) -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(game.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(PokeTheme.textPrimary)
                    .lineLimit(1)
            }
            Spacer()
            Picker("", selection: Binding(
                get: { selectedEmulator },
                set: { onSelectEmulator($0) }
            )) {
                ForEach(EmulatorId.allCases) { emu in
                    Text(emu.shortLabel).tag(emu)
                }
            }
            .labelsHidden()
            .frame(width: 112)

            Button("Play") {
                onPlay(selectedEmulator)
            }
            .buttonStyle(CleanActionButtonStyle(compact: true))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}

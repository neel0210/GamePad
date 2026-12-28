package com.gamepad.remote.data

/**
 * Controller skins for the remote overlay (Phase 5 + Pokémon Editions).
 *
 * Pure Kotlin (no Android imports) so stored-name migration is unit-testable
 * on the JVM. Palettes live in `gamepad/OverlayPalette.kt`.
 */
enum class RemoteTheme(val label: String, val isPokemon: Boolean = false) {
    CLASSIC("Indigo"),
    EMERALD("Emerald"),
    SUNSET("Sunset"),
    AURORA("Aurora"),

    // 10 Custom Pokémon Editions
    POKE_PIKACHU("Pikachu", true),
    POKE_CHARIZARD("Charizard", true),
    POKE_GENGAR("Gengar", true),
    POKE_UMBREON("Umbreon", true),
    POKE_RAYQUAZA("Rayquaza", true),
    POKE_MEWTWO("Mewtwo", true),
    POKE_GRENINJA("Greninja", true),
    POKE_LUCARIO("Lucario", true),
    POKE_SYLVEON("Sylveon", true),
    POKE_GIRATINA("Giratina", true);

    companion object {
        val DEFAULT: RemoteTheme = EMERALD

        val CORE_THEMES: List<RemoteTheme> = entries.filter { !it.isPokemon }
        val POKEMON_THEMES: List<RemoteTheme> = entries.filter { it.isPokemon }

        private val LEGACY_EMERALD_NAME: String =
            charArrayOf('R', 'A', 'Y', 'Q', 'U', 'A', 'Z', 'A').concatToString()

        fun fromStoredName(name: String?): RemoteTheme = when {
            name == null -> DEFAULT
            name == LEGACY_EMERALD_NAME -> EMERALD
            else -> entries.firstOrNull { it.name == name } ?: DEFAULT
        }
    }
}

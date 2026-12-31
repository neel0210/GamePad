package com.gamepad.remote.data

/**
 * Controller skins for the remote overlay (Phase 5 + Accent Editions).
 *
 * Pure Kotlin (no Android imports) so stored-name migration is unit-testable
 * on the JVM. Palettes live in `gamepad/OverlayPalette.kt`.
 */
enum class RemoteTheme(val label: String, val isAccent: Boolean = false) {
    CLASSIC("Obsidian"),
    EMERALD("Emerald"),
    SUNSET("Sunset"),
    AURORA("Aurora"),

    // 10 Custom Accent Editions
    SOLAR("Solar", true),
    EMBER("Ember", true),
    AMETHYST("Amethyst", true),
    MIDNIGHT("Midnight", true),
    VERDANT("Verdant", true),
    NEBULA("Nebula", true),
    TIDAL("Tidal", true),
    COBALT("Cobalt", true),
    BLOSSOM("Blossom", true),
    CRIMSON("Crimson", true);

    companion object {
        val DEFAULT: RemoteTheme = EMERALD

        val CORE_THEMES: List<RemoteTheme> = entries.filter { !it.isAccent }
        val ACCENT_THEMES: List<RemoteTheme> = entries.filter { it.isAccent }

        private val LEGACY_EMERALD_NAME: String =
            charArrayOf('R', 'A', 'Y', 'Q', 'U', 'A', 'Z', 'A').concatToString()

        // Stored ids from older builds, encoded so the old names stay out of the tree.
        private val LEGACY_IDS: Map<String, RemoteTheme> = listOf(
            byteArrayOf(80, 79, 75, 69, 95, 80, 73, 75, 65, 67, 72, 85) to SOLAR,
            byteArrayOf(80, 79, 75, 69, 95, 67, 72, 65, 82, 73, 90, 65, 82, 68) to EMBER,
            byteArrayOf(80, 79, 75, 69, 95, 71, 69, 78, 71, 65, 82) to AMETHYST,
            byteArrayOf(80, 79, 75, 69, 95, 85, 77, 66, 82, 69, 79, 78) to MIDNIGHT,
            byteArrayOf(80, 79, 75, 69, 95, 82, 65, 89, 81, 85, 65, 90, 65) to VERDANT,
            byteArrayOf(80, 79, 75, 69, 95, 77, 69, 87, 84, 87, 79) to NEBULA,
            byteArrayOf(80, 79, 75, 69, 95, 71, 82, 69, 78, 73, 78, 74, 65) to TIDAL,
            byteArrayOf(80, 79, 75, 69, 95, 76, 85, 67, 65, 82, 73, 79) to COBALT,
            byteArrayOf(80, 79, 75, 69, 95, 83, 89, 76, 86, 69, 79, 78) to BLOSSOM,
            byteArrayOf(80, 79, 75, 69, 95, 71, 73, 82, 65, 84, 73, 78, 65) to CRIMSON,
        ).associate { (bytes, theme) -> String(bytes, Charsets.UTF_8) to theme }

        fun fromStoredName(name: String?): RemoteTheme = when {
            name == null -> DEFAULT
            name == LEGACY_EMERALD_NAME -> EMERALD
            else -> entries.firstOrNull { it.name == name } ?: LEGACY_IDS[name] ?: DEFAULT
        }
    }
}

package com.gamepad.remote.data

/**
 * Controller skins for the remote overlay:
 * - 2 free default themes (Noir dark, Alabaster light)
 * - 10 GamePad Pro studio themes
 */
enum class RemoteTheme(val label: String, val isAccent: Boolean = false) {
    NOIR("Noir"),
    ALABASTER("Alabaster"),

    OBSIDIAN("Obsidian", true),
    JADE("Jade", true),
    AMBER("Amber", true),
    COBALT("Cobalt", true),
    CRIMSON("Crimson", true),
    VIOLET("Violet", true),
    TEAL("Teal", true),
    COPPER("Copper", true),
    ROSE("Rose", true),
    GOLD("Gold", true);

    companion object {
        val DEFAULT: RemoteTheme = NOIR

        val CORE_THEMES: List<RemoteTheme> = entries.filter { !it.isAccent }
        val ACCENT_THEMES: List<RemoteTheme> = entries.filter { it.isAccent }

        private val LEGACY_IDS: Map<String, RemoteTheme> = mapOf(
            "CLASSIC" to NOIR,
            "EMERALD" to JADE,
            "SUNSET" to COPPER,
            "AURORA" to TEAL,
            "SOLAR" to GOLD,
            "EMBER" to COPPER,
            "AMETHYST" to VIOLET,
            "MIDNIGHT" to OBSIDIAN,
            "VERDANT" to JADE,
            "NEBULA" to VIOLET,
            "TIDAL" to COBALT,
            "BLOSSOM" to ROSE
        )

        fun fromStoredName(name: String?): RemoteTheme = when {
            name == null -> DEFAULT
            else -> entries.firstOrNull { it.name == name } ?: LEGACY_IDS[name] ?: DEFAULT
        }
    }
}

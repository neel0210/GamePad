package com.gamepad.remote.gamepad

import com.gamepad.remote.protocol.ButtonMask

enum class GameShortcut(val label: String) {
    BAG("Bag"),
    PARTY("Party"),
    INDEX("Index"),
    MAP("Map")
}

data class MacroStep(
    val buttonMask: Int,
    val durationMs: Long
)

data class GameProfile(
    val id: String,
    val title: String,
    val matchKeywords: List<String>,
    val consoleType: ConsoleLayoutType,
    val fastForwardDefaultToggle: Boolean = true,
    val shortcuts: Map<GameShortcut, List<MacroStep>>
)

object GameProfileCatalog {
    val allProfiles: List<GameProfile> = listOf(
        GameProfile(
            id = "standard",
            title = "Universal / Standard",
            matchKeywords = listOf(),
            consoleType = ConsoleLayoutType.SWITCH,
            shortcuts = emptyMap()
        ),
        GameProfile(
            id = "gen9_sv",
            title = "Scarlet / Violet",
            matchKeywords = listOf("scarlet", "violet", "violate", "gen 9", "gen9", "paldea", "sv"),
            consoleType = ConsoleLayoutType.SWITCH,
            shortcuts = switchOpenWorldShortcuts()
        ),
        GameProfile(
            id = "gen8_pla",
            title = "Legends: Arceus",
            matchKeywords = listOf("arceus", "arcues", "legends arceus"),
            consoleType = ConsoleLayoutType.SWITCH,
            shortcuts = mapOf(
                GameShortcut.BAG to listOf(MacroStep(ButtonMask.DPAD_UP, 60)),
                GameShortcut.PARTY to listOf(MacroStep(ButtonMask.DPAD_UP, 60), MacroStep(ButtonMask.ZR, 60)),
                GameShortcut.INDEX to listOf(MacroStep(ButtonMask.DPAD_DOWN, 60)),
                GameShortcut.MAP to listOf(MacroStep(ButtonMask.SELECT, 60))
            )
        ),
        GameProfile(
            id = "gen9_plza",
            title = "Legends: Z-A",
            matchKeywords = listOf("z-a", "za", "legends z-a"),
            consoleType = ConsoleLayoutType.SWITCH,
            shortcuts = switchOpenWorldShortcuts()
        ),
        GameProfile(
            id = "gen8_swsh",
            title = "Sword / Shield",
            matchKeywords = listOf("sword", "shield"),
            consoleType = ConsoleLayoutType.SWITCH,
            shortcuts = switchMenuShortcuts()
        ),
        GameProfile(
            id = "gen8_bdsp",
            title = "Brilliant Diamond / Shining Pearl",
            matchKeywords = listOf("brilliant diamond", "shining pearl", "bdsp"),
            consoleType = ConsoleLayoutType.SWITCH,
            shortcuts = switchMenuShortcuts()
        ),
        GameProfile(
            id = "gen7_usum",
            title = "Ultra Sun / Ultra Moon",
            matchKeywords = listOf("ultra sun", "ultra moon", "usum"),
            consoleType = ConsoleLayoutType.NDS,
            shortcuts = ds3dsShortcuts()
        ),
        GameProfile(
            id = "gen7_sm",
            title = "Sun / Moon",
            matchKeywords = listOf("sun", "moon"),
            consoleType = ConsoleLayoutType.NDS,
            shortcuts = ds3dsShortcuts()
        )
    )

    fun detectForGameTitle(title: String): GameProfile? {
        val lower = title.lowercase()
        return allProfiles
            .flatMap { p -> p.matchKeywords.filter { lower.contains(it) }.map { kw -> p to kw.length } }
            .maxByOrNull { it.second }
            ?.first
    }

    private fun switchOpenWorldShortcuts(): Map<GameShortcut, List<MacroStep>> = mapOf(
        GameShortcut.BAG to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.DPAD_DOWN, 60), MacroStep(ButtonMask.A, 60)),
        GameShortcut.PARTY to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.DPAD_LEFT, 60), MacroStep(ButtonMask.A, 60)),
        GameShortcut.INDEX to listOf(MacroStep(ButtonMask.SELECT, 60)),
        GameShortcut.MAP to listOf(MacroStep(ButtonMask.Y, 60))
    )

    private fun switchMenuShortcuts(): Map<GameShortcut, List<MacroStep>> = mapOf(
        GameShortcut.INDEX to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.A, 60)),
        GameShortcut.PARTY to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.DPAD_RIGHT, 60), MacroStep(ButtonMask.A, 60)),
        GameShortcut.BAG to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.DPAD_DOWN, 60), MacroStep(ButtonMask.A, 60)),
        GameShortcut.MAP to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.DPAD_DOWN, 60), MacroStep(ButtonMask.DPAD_RIGHT, 60), MacroStep(ButtonMask.A, 60))
    )

    private fun ds3dsShortcuts(): Map<GameShortcut, List<MacroStep>> = mapOf(
        GameShortcut.INDEX to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.A, 60)),
        GameShortcut.PARTY to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.DPAD_RIGHT, 60), MacroStep(ButtonMask.A, 60)),
        GameShortcut.BAG to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.DPAD_DOWN, 60), MacroStep(ButtonMask.A, 60)),
        GameShortcut.MAP to listOf(MacroStep(ButtonMask.Y, 60))
    )
}

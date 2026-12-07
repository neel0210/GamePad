package com.pokepad.remote.gamepad

import com.pokepad.remote.protocol.ButtonMask

enum class PokemonShortcut(val label: String) {
    BAG("Bag"),
    PARTY("Party"),
    POKEDEX("Pokédex"),
    MAP("Map")
}

data class MacroStep(
    val buttonMask: Int,
    val durationMs: Long
)

data class PokemonGameProfile(
    val id: String,
    val title: String,
    val matchKeywords: List<String>,
    val consoleType: ConsoleLayoutType,
    val fastForwardDefaultToggle: Boolean = true,
    val shortcuts: Map<PokemonShortcut, List<MacroStep>>
)

object PokemonProfileCatalog {
    val allProfiles: List<PokemonGameProfile> = listOf(
        PokemonGameProfile(
            id = "gen9_sv",
            title = "Scarlet / Violet",
            matchKeywords = listOf("scarlet", "violet", "violate"),
            consoleType = ConsoleLayoutType.SWITCH,
            shortcuts = switchOpenWorldShortcuts()
        ),
        PokemonGameProfile(
            id = "gen8_pla",
            title = "Legends: Arceus",
            matchKeywords = listOf("arceus", "arcues", "legends arceus"),
            consoleType = ConsoleLayoutType.SWITCH,
            shortcuts = mapOf(
                PokemonShortcut.BAG to listOf(MacroStep(ButtonMask.DPAD_UP, 60)),
                PokemonShortcut.PARTY to listOf(MacroStep(ButtonMask.DPAD_UP, 60), MacroStep(ButtonMask.ZR, 60)),
                PokemonShortcut.POKEDEX to listOf(MacroStep(ButtonMask.DPAD_DOWN, 60)),
                PokemonShortcut.MAP to listOf(MacroStep(ButtonMask.SELECT, 60))
            )
        ),
        PokemonGameProfile(
            id = "gen9_plza",
            title = "Legends: Z-A",
            matchKeywords = listOf("z-a", "za", "legends z-a"),
            consoleType = ConsoleLayoutType.SWITCH,
            shortcuts = switchOpenWorldShortcuts()
        ),
        PokemonGameProfile(
            id = "gen8_swsh",
            title = "Sword / Shield",
            matchKeywords = listOf("sword", "shield"),
            consoleType = ConsoleLayoutType.SWITCH,
            shortcuts = switchMenuShortcuts()
        ),
        PokemonGameProfile(
            id = "gen8_bdsp",
            title = "Brilliant Diamond / Shining Pearl",
            matchKeywords = listOf("brilliant diamond", "shining pearl", "bdsp"),
            consoleType = ConsoleLayoutType.SWITCH,
            shortcuts = switchMenuShortcuts()
        ),
        PokemonGameProfile(
            id = "gen7_usum",
            title = "Ultra Sun / Ultra Moon",
            matchKeywords = listOf("ultra sun", "ultra moon", "usum"),
            consoleType = ConsoleLayoutType.NDS,
            shortcuts = ds3dsShortcuts()
        ),
        PokemonGameProfile(
            id = "gen7_sm",
            title = "Sun / Moon",
            matchKeywords = listOf("sun", "moon"),
            consoleType = ConsoleLayoutType.NDS,
            shortcuts = ds3dsShortcuts()
        )
    )

    fun detectForGameTitle(title: String): PokemonGameProfile? {
        val lower = title.lowercase()
        return allProfiles
            .flatMap { p -> p.matchKeywords.filter { lower.contains(it) }.map { kw -> p to kw.length } }
            .maxByOrNull { it.second }
            ?.first
    }

    private fun switchOpenWorldShortcuts(): Map<PokemonShortcut, List<MacroStep>> = mapOf(
        PokemonShortcut.BAG to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.DPAD_DOWN, 60), MacroStep(ButtonMask.A, 60)),
        PokemonShortcut.PARTY to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.DPAD_LEFT, 60), MacroStep(ButtonMask.A, 60)),
        PokemonShortcut.POKEDEX to listOf(MacroStep(ButtonMask.SELECT, 60)),
        PokemonShortcut.MAP to listOf(MacroStep(ButtonMask.Y, 60))
    )

    private fun switchMenuShortcuts(): Map<PokemonShortcut, List<MacroStep>> = mapOf(
        PokemonShortcut.POKEDEX to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.A, 60)),
        PokemonShortcut.PARTY to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.DPAD_RIGHT, 60), MacroStep(ButtonMask.A, 60)),
        PokemonShortcut.BAG to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.DPAD_DOWN, 60), MacroStep(ButtonMask.A, 60)),
        PokemonShortcut.MAP to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.DPAD_DOWN, 60), MacroStep(ButtonMask.DPAD_RIGHT, 60), MacroStep(ButtonMask.A, 60))
    )

    private fun ds3dsShortcuts(): Map<PokemonShortcut, List<MacroStep>> = mapOf(
        PokemonShortcut.POKEDEX to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.A, 60)),
        PokemonShortcut.PARTY to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.DPAD_RIGHT, 60), MacroStep(ButtonMask.A, 60)),
        PokemonShortcut.BAG to listOf(MacroStep(ButtonMask.X, 60), MacroStep(ButtonMask.DPAD_DOWN, 60), MacroStep(ButtonMask.A, 60)),
        PokemonShortcut.MAP to listOf(MacroStep(ButtonMask.Y, 60))
    )
}

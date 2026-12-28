package com.gamepad.remote.gamepad

import com.gamepad.remote.data.RemoteTheme

/**
 * A user-saved controller profile: console layout + placements, handedness,
 * dead zone, stick sensitivity, theme, an optional recorded macro, and an
 * optional game binding. When [gameTitle] is set, selecting that game (see
 * [findBoundPreset]) applies this preset automatically.
 *
 * There are no key mappings to store yet: control actions are fixed by
 * [ControlElementId.buttonMask], so a preset cannot rebind them.
 */
data class LayoutPreset(
    val name: String,
    val consoleType: ConsoleLayoutType,
    val leftHanded: Boolean,
    val mirrored: Boolean,
    val deadZone: Float,
    val stickSensitivity: Float,
    val remoteTheme: RemoteTheme,
    val placements: List<ControlPlacement>,
    val gameTitle: String? = null,
    val macroSteps: List<MacroStep> = emptyList()
)

/**
 * Finds the preset bound to a game the user just selected. A binding matches
 * (case/whitespace-insensitively) the title as typed, the detected catalog
 * profile's title, or its id — so binding to "Scarlet / Violet", "gen9_sv",
 * or the exact game title all work. First matching preset wins.
 */
fun findBoundPreset(
    presets: List<LayoutPreset>,
    selectedTitle: String,
    detected: GameProfile?
): LayoutPreset? {
    val candidates = listOfNotNull(selectedTitle, detected?.title, detected?.id)
        .map { it.trim().lowercase() }
        .filter { it.isNotEmpty() }
        .toSet()
    if (candidates.isEmpty()) return null
    return presets.firstOrNull { preset ->
        val bound = preset.gameTitle?.trim()?.lowercase()
        !bound.isNullOrEmpty() && bound in candidates
    }
}

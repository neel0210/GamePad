package com.gamepad.remote.gamepad

import com.gamepad.remote.data.RemoteTheme
import com.gamepad.remote.protocol.ButtonMask
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class PresetCodecTest {

    private fun samplePreset(): LayoutPreset {
        val placements = ControllerLayoutEngine.defaultPlacements(ConsoleLayoutType.SWITCH).map {
            when (it.id) {
                ControlElementId.A -> it.copy(xNorm = 0.88f, yNorm = 0.47f, scale = 1.25f, opacity = 0.6f)
                ControlElementId.DPAD -> it.copy(xNorm = 0.2f, yNorm = 0.7f)
                else -> it
            }
        }
        return LayoutPreset(
            name = "My \"SV\" layout \\ test",
            consoleType = ConsoleLayoutType.SWITCH,
            leftHanded = true,
            mirrored = false,
            deadZone = 0.18f,
            stickSensitivity = 1.4f,
            remoteTheme = RemoteTheme.CLASSIC,
            placements = placements,
            gameTitle = "Scarlet / Violet",
            macroSteps = listOf(
                MacroStep(ButtonMask.X, 60),
                MacroStep(ButtonMask.DPAD_DOWN, 120),
                MacroStep(ButtonMask.A, 60)
            )
        )
    }

    @Test
    fun exportImport_roundTripsExactly() {
        val preset = samplePreset()
        val json = PresetCodec.encode(preset)
        assertTrue(json.contains("\"schemaVersion\": 1"))
        assertTrue(json.contains("\"type\": \"gamepad-pro-layout-preset\""))
        assertEquals(preset, PresetCodec.decode(json))
    }

    @Test
    fun exportImport_roundTripsWithoutGameBindingOrMacro() {
        val preset = samplePreset().copy(gameTitle = null, macroSteps = emptyList())
        assertEquals(preset, PresetCodec.decode(PresetCodec.encode(preset)))
    }

    @Test
    fun decode_rejectsNewerMajorSchemaWithClearMessage() {
        val json = PresetCodec.encode(samplePreset())
            .replace("\"schemaVersion\": 1", "\"schemaVersion\": 2")
        val error = expectFormatError(json)
        assertTrue(error.message!!.contains("schema version 2"))
        assertTrue(error.message!!.contains("Update the app"))
    }

    @Test
    fun decode_ignoresUnknownFieldsAndUnknownControlsAndTheme() {
        // Forward compatibility: fields/controls/themes from a newer minor
        // version must not break import on this version.
        val json = PresetCodec.encode(samplePreset())
            .replace("\"remoteTheme\": \"CLASSIC\"", "\"remoteTheme\": \"NEON_FUTURE\"")
            .replace(
                "\"placements\": [",
                "\"futureSetting\": {\"nested\": [1, 2, 3]},\n  \"placements\": [\n" +
                    "    {\"id\": \"FUTURE_BUTTON\", \"x\": 0.5, \"y\": 0.5, \"scale\": 1.0, \"opacity\": 0.5},"
            )
        val decoded = PresetCodec.decode(json)
        assertEquals(RemoteTheme.EMERALD, decoded.remoteTheme) // fallback to default skin
        assertEquals(samplePreset().placements, decoded.placements)
        assertEquals(samplePreset().name, decoded.name)
    }

    @Test
    fun decode_migratesPreRenameDefaultThemeToEmerald() {
        // Presets exported before the Phase 5 rename carry the old default
        // skin's stored name; it must decode as EMERALD, not the fallback
        // path for unknown themes. Built from char codes so the retired
        // third-party name does not re-enter the source tree.
        val legacyName = charArrayOf('R', 'A', 'Y', 'Q', 'U', 'A', 'Z', 'A').concatToString()
        val json = PresetCodec.encode(samplePreset())
            .replace("\"remoteTheme\": \"CLASSIC\"", "\"remoteTheme\": \"$legacyName\"")
        assertEquals(RemoteTheme.EMERALD, PresetCodec.decode(json).remoteTheme)
        // Re-export writes the new name.
        assertTrue(PresetCodec.encode(PresetCodec.decode(json)).contains("\"remoteTheme\": \"EMERALD\""))
    }

    @Test
    fun decode_rejectsForeignAndMalformedFiles() {
        // Not JSON at all
        expectFormatError("this is not json")
        expectFormatError("")
        // JSON but not a preset (foreign file)
        expectFormatError("""{"type": "something-else", "schemaVersion": 1, "name": "x"}""")
        expectFormatError("""{"name": "x", "consoleType": "SWITCH"}""") // no type marker
        expectFormatError("""[1, 2, 3]""") // root not an object
        // Truncated / trailing garbage
        expectFormatError(PresetCodec.encode(samplePreset()).dropLast(20))
        expectFormatError(PresetCodec.encode(samplePreset()) + "garbage")
        // Missing/invalid core fields
        expectFormatError(
            PresetCodec.encode(samplePreset()).replace("\"schemaVersion\": 1,\n", "")
        )
        expectFormatError(
            PresetCodec.encode(samplePreset())
                .replace("\"consoleType\": \"SWITCH\"", "\"consoleType\": \"SEGA\"")
        )
        expectFormatError(
            PresetCodec.encode(samplePreset()).replace(Regex("\"name\": \".*\""), "\"name\": \"  \"")
        )
    }

    @Test
    fun decode_clampsOutOfRangeValuesAndFillsMissingPlacements() {
        val json = """
            {
              "type": "gamepad-pro-layout-preset",
              "schemaVersion": 1,
              "name": "Sparse",
              "consoleType": "GBA",
              "deadZone": 9.0,
              "stickSensitivity": 0.01,
              "placements": [
                {"id": "A", "x": 1.7, "y": -0.4, "scale": 99.0, "opacity": 0.0}
              ]
            }
        """.trimIndent()
        val decoded = PresetCodec.decode(json)
        assertEquals(0.5f, decoded.deadZone, 0.0001f)
        assertEquals(0.5f, decoded.stickSensitivity, 0.0001f)
        val a = decoded.placements.first { it.id == ControlElementId.A }
        assertEquals(1f, a.xNorm, 0.0001f)
        assertEquals(0f, a.yNorm, 0.0001f)
        assertEquals(1.6f, a.scale, 0.0001f)
        assertEquals(0.2f, a.opacity, 0.0001f)
        // Elements missing from the file get this console's defaults.
        val defaults = ControllerLayoutEngine.defaultPlacements(ConsoleLayoutType.GBA)
        assertEquals(defaults.map { it.id }, decoded.placements.map { it.id })
        assertNull(decoded.gameTitle)
        assertTrue(decoded.macroSteps.isEmpty())
    }

    @Test
    fun mergePlacements_preservesUserEditsAcrossLayoutSwitch() {
        // User moved A and the D-pad on SWITCH, then switches to GBA:
        // matching elements keep the user's spots, GBA-only defaults stay,
        // and SWITCH-only elements (sticks) are absent from the GBA result.
        val userSwitch = ControllerLayoutEngine.defaultPlacements(ConsoleLayoutType.SWITCH).map {
            when (it.id) {
                ControlElementId.A -> it.copy(xNorm = 0.8f, yNorm = 0.4f, scale = 1.3f, opacity = 0.5f)
                ControlElementId.DPAD -> it.copy(xNorm = 0.18f, yNorm = 0.62f)
                ControlElementId.LEFT_STICK -> it.copy(xNorm = 0.11f, yNorm = 0.44f)
                else -> it
            }
        }
        val gbaDefaults = ControllerLayoutEngine.defaultPlacements(ConsoleLayoutType.GBA)
        val merged = ControllerLayoutEngine.mergePlacements(gbaDefaults, userSwitch)

        val a = merged.first { it.id == ControlElementId.A }
        assertEquals(0.8f, a.xNorm, 0.0001f)
        assertEquals(1.3f, a.scale, 0.0001f)
        assertEquals(0.5f, a.opacity, 0.0001f)
        val dpad = merged.first { it.id == ControlElementId.DPAD }
        assertEquals(0.18f, dpad.xNorm, 0.0001f)
        assertTrue(merged.none { it.id == ControlElementId.LEFT_STICK })
        // Untouched elements keep GBA defaults, not SWITCH positions.
        val gbaB = gbaDefaults.first { it.id == ControlElementId.B }
        val mergedB = merged.first { it.id == ControlElementId.B }
        assertEquals(gbaB, mergedB)

        // Switching back with the SWITCH snapshot restores stick edits too.
        val backToSwitch = ControllerLayoutEngine.mergePlacements(
            ControllerLayoutEngine.defaultPlacements(ConsoleLayoutType.SWITCH),
            userSwitch
        )
        val stick = backToSwitch.first { it.id == ControlElementId.LEFT_STICK }
        assertEquals(0.11f, stick.xNorm, 0.0001f)
        assertEquals(0.44f, stick.yNorm, 0.0001f)
    }

    @Test
    fun findBoundPreset_matchesTitleCatalogTitleAndId() {
        val bound = samplePreset() // gameTitle = "Scarlet / Violet"
        val unbound = samplePreset().copy(name = "Plain", gameTitle = null)
        val presets = listOf(unbound, bound)
        val detected = GameProfileCatalog.detectForGameTitle("Pokemon Scarlet")

        assertEquals(bound, findBoundPreset(presets, "Pokemon Scarlet", detected))
        assertEquals(bound, findBoundPreset(presets, "scarlet / violet", null))

        val byId = bound.copy(gameTitle = "gen9_sv")
        assertEquals(byId, findBoundPreset(listOf(byId), "Pokemon Violet", detected))

        assertNull(findBoundPreset(presets, "Pokemon Sword", GameProfileCatalog.detectForGameTitle("Sword")))
        assertNull(findBoundPreset(listOf(unbound), "Pokemon Scarlet", detected))
        assertNull(findBoundPreset(presets, "", null))
    }

    private fun expectFormatError(json: String): PresetCodec.PresetFormatException {
        try {
            PresetCodec.decode(json)
        } catch (e: PresetCodec.PresetFormatException) {
            assertTrue("error message must not be blank", !e.message.isNullOrBlank())
            return e
        }
        fail("Expected PresetFormatException for input: ${json.take(80)}")
        throw AssertionError("unreachable")
    }
}

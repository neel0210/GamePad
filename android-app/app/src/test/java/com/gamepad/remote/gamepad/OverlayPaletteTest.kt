package com.gamepad.remote.gamepad

import com.gamepad.remote.data.RemoteTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class OverlayPaletteTest {

    @Test
    fun everyThemeHasADistinctPalette() {
        val palettes = RemoteTheme.entries.map { paletteForTheme(it) }
        assertEquals(RemoteTheme.entries.size, palettes.toSet().size)
        // The skin-defining tones must differ per theme, not just one field.
        assertEquals(palettes.size, palettes.map { it.bgGlow }.toSet().size)
        assertEquals(palettes.size, palettes.map { it.accent }.toSet().size)
        assertEquals(palettes.size, palettes.map { it.surface }.toSet().size)
    }

    @Test
    fun palettesAreOpaqueAndDarkShelledWithLightText() {
        RemoteTheme.entries.forEach { theme ->
            val p = paletteForTheme(theme)
            val colors = listOf(
                p.bgDeep, p.bgGlow, p.surface, p.elevated, p.border,
                p.accent, p.secondary, p.onSecondary, p.highlight,
                p.quaternary, p.textPrimary, p.textSecondary, p.textMuted
            )
            colors.forEach { argb ->
                assertEquals("$theme color must be opaque", 0xFFL, argb ushr 24)
            }
            if (theme == RemoteTheme.ALABASTER) {
                assertTrue("$theme bgDeep too dark", luminance(p.bgDeep) > 0.85)
                assertTrue("$theme surface too dark", luminance(p.surface) > 0.90)
                assertTrue("$theme textPrimary too light", luminance(p.textPrimary) < 0.15)
            } else {
                assertTrue("$theme bgDeep too light", luminance(p.bgDeep) < 0.10)
                assertTrue("$theme surface too light", luminance(p.surface) < 0.15)
                assertTrue("$theme textPrimary too dark", luminance(p.textPrimary) > 0.75)
                assertTrue("$theme onSecondary too light", luminance(p.onSecondary) < 0.25)
            }
        }
    }

    @Test
    fun faceButtonAccentsAreDistinctWithinEachSkin() {
        RemoteTheme.entries.forEach { theme ->
            val p = paletteForTheme(theme)
            val face = setOf(p.highlight, p.secondary, p.accent, p.quaternary) // A, B, X, Y
            assertEquals("$theme face accents must differ", 4, face.size)
        }
    }

    /** Rec. 601 luma in 0..1, good enough for dark/light invariants. */
    private fun luminance(argb: Long): Double {
        val r = (argb shr 16) and 0xFF
        val g = (argb shr 8) and 0xFF
        val b = argb and 0xFF
        return (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
    }
}

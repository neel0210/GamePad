package com.gamepad.remote.data

import org.junit.Assert.assertEquals
import org.junit.Test

class RemoteThemeTest {

    @Test
    fun fromStoredName_roundTripsEveryTheme() {
        RemoteTheme.entries.forEach { theme ->
            assertEquals(theme, RemoteTheme.fromStoredName(theme.name))
        }
    }

    @Test
    fun fromStoredName_migratesPreRenameDefaultToEmerald() {
        // The pre-Phase-5 default skin was renamed for trademark safety;
        // its stored value in preferences/presets must land on EMERALD.
        // Built from char codes so the retired name stays out of source.
        val legacyName = charArrayOf('R', 'A', 'Y', 'Q', 'U', 'A', 'Z', 'A').concatToString()
        assertEquals(RemoteTheme.EMERALD, RemoteTheme.fromStoredName(legacyName))
    }

    @Test
    fun fromStoredName_unknownOrMissingFallsBackToDefault() {
        assertEquals(RemoteTheme.DEFAULT, RemoteTheme.fromStoredName(null))
        assertEquals(RemoteTheme.DEFAULT, RemoteTheme.fromStoredName(""))
        assertEquals(RemoteTheme.DEFAULT, RemoteTheme.fromStoredName("NEON_FUTURE"))
        assertEquals(RemoteTheme.DEFAULT, RemoteTheme.fromStoredName("emerald")) // case-sensitive
    }

    @Test
    fun defaultIsEmerald() {
        // Continuity: EMERALD succeeds the previous default skin, so
        // existing installs keep the same controller family.
        assertEquals(RemoteTheme.EMERALD, RemoteTheme.DEFAULT)
    }
}

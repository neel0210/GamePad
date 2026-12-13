package com.pokepad.remote.update

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AppUpdaterTest {
    @Test
    fun extractCommitSha_parsesLowercase7CharSha() {
        val body = "Rolling build\ncommit:ABCDEF1234567890\nDone"
        assertEquals("abcdef1", AppUpdater.extractCommitSha(body))
    }

    @Test
    fun extractCommitSha_returnsNullWhenMissing() {
        assertNull(AppUpdater.extractCommitSha("No commit line"))
    }

    @Test
    fun selectApkAssetUrl_skipsUnsignedAndPrefersRelease() {
        val assets = listOf(
            "app-release-unsigned.apk" to "https://x/unsigned.apk",
            "app-debug.apk" to "https://x/debug.apk",
            "app-release.apk" to "https://x/release.apk"
        )
        assertEquals("https://x/release.apk", AppUpdater.selectApkAssetUrl(assets))
    }

    @Test
    fun selectApkAssetUrl_fallsBackToDebugWhenOnlyUnsignedReleasePresent() {
        val assets = listOf(
            "app-release-unsigned.apk" to "https://x/unsigned.apk",
            "app-debug.apk" to "https://x/debug.apk"
        )
        assertEquals("https://x/debug.apk", AppUpdater.selectApkAssetUrl(assets))
    }
}

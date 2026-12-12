package com.pokepad.remote.update

import org.json.JSONArray
import org.json.JSONObject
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
        val arr = JSONArray(
            listOf(
                JSONObject(mapOf("name" to "app-release-unsigned.apk", "browser_download_url" to "https://x/unsigned.apk")),
                JSONObject(mapOf("name" to "app-debug.apk", "browser_download_url" to "https://x/debug.apk")),
                JSONObject(mapOf("name" to "app-release.apk", "browser_download_url" to "https://x/release.apk"))
            )
        )
        assertEquals("https://x/release.apk", AppUpdater.selectApkAssetUrl(arr))
    }

    @Test
    fun selectApkAssetUrl_fallsBackToDebugWhenOnlyUnsignedReleasePresent() {
        val arr = JSONArray(
            listOf(
                JSONObject(mapOf("name" to "app-release-unsigned.apk", "browser_download_url" to "https://x/unsigned.apk")),
                JSONObject(mapOf("name" to "app-debug.apk", "browser_download_url" to "https://x/debug.apk"))
            )
        )
        assertEquals("https://x/debug.apk", AppUpdater.selectApkAssetUrl(arr))
    }
}

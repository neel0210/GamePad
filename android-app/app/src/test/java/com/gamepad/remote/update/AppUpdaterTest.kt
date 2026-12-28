package com.gamepad.remote.update

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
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
    fun selectSignedApkAssets_requiresReleaseAndSig_skipsDebugAndUnsigned() {
        val noSig = listOf(
            "app-debug.apk" to "https://x/debug.apk",
            "app-debug.apk.sig" to "https://x/debug.apk.sig",
            "app-release.apk" to "https://x/release.apk"
        )
        assertNull(AppUpdater.selectSignedApkAssets(noSig))

        val signed = listOf(
            "app-release-unsigned.apk" to "https://x/unsigned.apk",
            "app-release.apk" to "https://x/release.apk",
            "app-release.apk.sig" to "https://x/release.apk.sig"
        )
        assertEquals(
            "https://x/release.apk" to "https://x/release.apk.sig",
            AppUpdater.selectSignedApkAssets(signed)
        )
    }

    @Test
    fun selfUpdateEnabled_freeOnly_neverPro() {
        assertTrue(AppUpdater.selfUpdateEnabled(isPro = false))
        assertFalse(AppUpdater.selfUpdateEnabled(isPro = true))
    }

    @Test
    fun selectSignedApkAssets_neverOffersProApkToFreeUpdater() {
        val assets = listOf(
            "app-pro-release.apk" to "https://x/pro.apk",
            "app-pro-release.apk.sig" to "https://x/pro.apk.sig",
            "app-free-release.apk" to "https://x/free.apk",
            "app-free-release.apk.sig" to "https://x/free.apk.sig"
        )
        assertEquals(
            "https://x/free.apk" to "https://x/free.apk.sig",
            AppUpdater.selectSignedApkAssets(assets)
        )
        assertNull(AppUpdater.selectSignedApkAssets(assets.take(2)))
    }

    @Test
    fun allowReleaseVersion_preventsDowngrade() {
        assertTrue(AppUpdater.allowReleaseVersion("v0.11", "0.10"))
        assertTrue(AppUpdater.allowReleaseVersion("v0.10", "0.10"))
        assertFalse(AppUpdater.allowReleaseVersion("v0.9", "0.10"))
        assertTrue(AppUpdater.allowReleaseVersion("latest", "0.10"))
    }

    @Test
    fun compareVersions_detectsOlderAndNewerPeers() {
        assertEquals(-1, AppUpdater.compareVersions("0.19", "0.21"))
        assertEquals(1, AppUpdater.compareVersions("0.22", "0.21"))
        assertEquals(0, AppUpdater.compareVersions("v0.21", "0.21"))
    }
}

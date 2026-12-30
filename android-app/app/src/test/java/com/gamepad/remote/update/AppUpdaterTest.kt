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

    @Test
    fun isAllowedDownloadUrl_allowsGithubAndRejectsUntrusted() {
        assertTrue(AppUpdater.isAllowedDownloadUrlHost("github.com"))
        assertTrue(AppUpdater.isAllowedDownloadUrlHost("objects.githubusercontent.com"))
        assertFalse(AppUpdater.isAllowedDownloadUrlHost("evil.example.com"))
    }
}

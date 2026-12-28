package com.gamepad.remote.update

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import com.gamepad.remote.BuildConfig
import com.gamepad.remote.R
import com.gamepad.remote.crypto.CryptoEngine
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import org.json.JSONArray
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import javax.inject.Inject
import javax.inject.Singleton

sealed interface UpdateState {
    data object Idle : UpdateState
    data object Checking : UpdateState
    data class UpToDate(val message: String) : UpdateState
    data class Available(val label: String, val downloadUrl: String) : UpdateState
    data class Downloading(val progress: Float) : UpdateState
    data class InstallPrompted(val message: String) : UpdateState
    data class Error(val message: String) : UpdateState
}

@Singleton
class AppUpdater @Inject constructor(
    @ApplicationContext private val context: Context
) {
    private val _state = MutableStateFlow<UpdateState>(UpdateState.Idle)
    val state: StateFlow<UpdateState> = _state.asStateFlow()

    private val pendingSigUrls = ConcurrentHashMap<String, String>()

    fun currentBuildSha(): String =
        runCatching { context.getString(R.string.gamepad_build_sha) }.getOrDefault("dev")

    fun currentVersionName(): String =
        runCatching {
            context.packageManager.getPackageInfo(context.packageName, 0).versionName ?: "0.21"
        }.getOrDefault("0.21")

    suspend fun checkForUpdates() {
        // Pro flavor: Google Play delivers updates; never self-update
        // (also REQUEST_INSTALL_PACKAGES is removed from the pro manifest).
        if (!selfUpdateEnabled(BuildConfig.IS_PRO)) {
            _state.value = UpdateState.UpToDate("Updates are delivered by Google Play.")
            return
        }
        if (_state.value is UpdateState.Checking || _state.value is UpdateState.Downloading) return
        _state.value = UpdateState.Checking

        val next = withContext(Dispatchers.IO) {
            runCatching { queryReleases() }.getOrElse { err ->
                UpdateState.Error(err.message ?: "Update check failed")
            }
        }
        _state.value = next
    }

    suspend fun downloadAndInstall(downloadUrl: String) {
        if (!selfUpdateEnabled(BuildConfig.IS_PRO)) {
            _state.value = UpdateState.Error("Self-update is disabled in GamePad Pro; use Google Play.")
            return
        }
        if (_state.value is UpdateState.Downloading) return
        val sigUrl = pendingSigUrls[downloadUrl]
        if (sigUrl.isNullOrBlank()) {
            _state.value = UpdateState.Error("Missing Ed25519 signature metadata for update")
            return
        }
        _state.value = UpdateState.Downloading(0f)

        val result = withContext(Dispatchers.IO) {
            runCatching {
                require(isAllowedDownloadUrl(downloadUrl) && isAllowedDownloadUrl(sigUrl)) {
                    "Untrusted update download URL"
                }
                val sigBytes = downloadBytes(sigUrl, maxBytes = 128)
                require(sigBytes.size == 64) { "Invalid signature length" }

                val updatesDir = File(context.cacheDir, "updates").apply { mkdirs() }
                val tmpFile = File(updatesDir, "gamepad-update.apk.part")
                val apkFile = File(updatesDir, "gamepad-update.apk")
                tmpFile.delete()

                val maxApkBytes = 100L * 1024L * 1024L
                val signer = org.bouncycastle.crypto.signers.Ed25519Signer().apply {
                    init(false, org.bouncycastle.crypto.params.Ed25519PublicKeyParameters(CryptoEngine.RELEASE_PUBKEY, 0))
                }
                val conn = (URL(downloadUrl).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 15_000
                    readTimeout = 30_000
                    instanceFollowRedirects = true
                    setRequestProperty("User-Agent", "GamePad-Android")
                }
                try {
                    val code = conn.responseCode
                    if (code !in 200..299) error("HTTP $code")
                    val total = conn.contentLengthLong.coerceAtLeast(0L)
                    if (total > maxApkBytes) error("Update APK exceeds size limit")
                    var readTotal = 0L
                    val buf = ByteArray(16 * 1024)
                    conn.inputStream.use { input ->
                        tmpFile.outputStream().use { output ->
                            while (true) {
                                val n = input.read(buf)
                                if (n <= 0) break
                                readTotal += n
                                if (readTotal > maxApkBytes) error("Update APK exceeds size limit")
                                output.write(buf, 0, n)
                                signer.update(buf, 0, n)
                                if (total > 0L) {
                                    _state.value = UpdateState.Downloading(
                                        (readTotal.toFloat() / total.toFloat()).coerceIn(0f, 1f)
                                    )
                                }
                            }
                        }
                    }
                } finally {
                    conn.disconnect()
                }

                if (!signer.verifySignature(sigBytes)) {
                    tmpFile.delete()
                    error("Update signature verification failed")
                }
                if (apkFile.exists()) apkFile.delete()
                check(tmpFile.renameTo(apkFile)) { "Failed to finalize verified update" }
                apkFile
            }
        }

        result.fold(
            onSuccess = { apkFile -> launchApkInstaller(apkFile) },
            onFailure = { err -> _state.value = UpdateState.Error(err.message ?: "Download failed") }
        )
    }

    private fun isAllowedDownloadUrl(urlStr: String): Boolean {
        val u = runCatching { URL(urlStr) }.getOrNull() ?: return false
        if (!u.protocol.equals("https", ignoreCase = true)) return false
        val host = u.host.lowercase()
        return host == "github.com" ||
            host == "objects.githubusercontent.com" ||
            host == "release-assets.githubusercontent.com" ||
            host.endsWith(".githubusercontent.com")
    }

    private fun downloadBytes(urlStr: String, maxBytes: Int): ByteArray {
        require(isAllowedDownloadUrl(urlStr)) { "Untrusted update download URL" }
        val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            connectTimeout = 15_000
            readTimeout = 15_000
            instanceFollowRedirects = true
            setRequestProperty("User-Agent", "GamePad-Android")
        }
        return try {
            val code = conn.responseCode
            if (code !in 200..299) error("Signature download HTTP $code")
            conn.inputStream.use { input ->
                val out = ByteArrayOutputStream()
                val buf = ByteArray(512)
                while (true) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    if (out.size() + n > maxBytes) error("Signature payload too large")
                    out.write(buf, 0, n)
                }
                out.toByteArray()
            }
        } finally {
            conn.disconnect()
        }
    }

    private fun launchApkInstaller(apkFile: File) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !context.packageManager.canRequestPackageInstalls()
        ) {
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${context.packageName}")
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(settingsIntent)
            _state.value = UpdateState.InstallPrompted(
                "Allow install permission, then tap Install update again."
            )
            return
        }

        val uri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            apkFile
        )
        val installIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(installIntent)
        _state.value = UpdateState.InstallPrompted("Installer launched.")
    }

    private fun queryReleases(): UpdateState {
        val conn = (URL(RELEASES_API).openConnection() as HttpURLConnection).apply {
            connectTimeout = 10_000
            readTimeout = 15_000
            setRequestProperty("Accept", "application/vnd.github+json")
            setRequestProperty("User-Agent", "GamePad-Android")
        }
        val body = try {
            val code = conn.responseCode
            if (code == 404) error("No public release (HTTP 404)")
            if (code !in 200..299) error("HTTP $code")
            conn.inputStream.bufferedReader().use { it.readText() }
        } finally {
            conn.disconnect()
        }

        val releases = JSONArray(body)
        val localSha = currentBuildSha().lowercase()
        val versionName = runCatching {
            context.packageManager.getPackageInfo(context.packageName, 0).versionName ?: "0.10"
        }.getOrDefault("0.10")

        for (i in 0 until releases.length()) {
            val rel = releases.optJSONObject(i) ?: continue
            if (rel.optBoolean("draft", false)) continue

            val assets = rel.optJSONArray("assets") ?: continue
            val pairs = buildList {
                for (j in 0 until assets.length()) {
                    val asset = assets.optJSONObject(j) ?: continue
                    add(asset.optString("name", "") to asset.optString("browser_download_url", ""))
                }
            }
            val (apkUrl, sigUrl) = selectSignedApkAssets(pairs) ?: continue

            val tag = rel.optString("tag_name", "")
            val remoteSha = extractCommitSha(rel.optString("body", ""))
            if (!allowReleaseVersion(tag, versionName)) {
                return UpdateState.UpToDate("Up to date ($versionName)")
            }
            if (tag == "latest" && !remoteSha.isNullOrEmpty()) {
                return if (remoteSha == localSha) {
                    UpdateState.UpToDate("Up to date ($localSha)")
                } else {
                    pendingSigUrls[apkUrl] = sigUrl
                    UpdateState.Available("Build $remoteSha", apkUrl)
                }
            }

            if (tag.isNotEmpty() && tag.removePrefix("v") == versionName &&
                (remoteSha == null || remoteSha == localSha)
            ) {
                return UpdateState.UpToDate("Up to date ($versionName)")
            }
            val label = tag.ifEmpty { remoteSha ?: "Update" }
            pendingSigUrls[apkUrl] = sigUrl
            return UpdateState.Available(label, apkUrl)
        }

        return UpdateState.UpToDate("No signed APK releases published yet.")
    }

    companion object {
        /** Self-update is a free-edition feature only; Pro updates via Play. */
        internal fun selfUpdateEnabled(isPro: Boolean): Boolean = !isPro

        private const val RELEASES_API =
            "https://api.github.com/repos/neel0210/GamePad/releases?per_page=10"

        internal fun extractCommitSha(body: String): String? {
            val regex = Regex("""commit:([0-9a-fA-F]{7,40})""")
            return regex.find(body)?.groupValues?.getOrNull(1)?.take(7)?.lowercase()
        }

        internal fun parseVersionTuple(tagOrVer: String): List<Int>? {
            val clean = tagOrVer.trim().removePrefix("v")
            if (clean.isEmpty()) return null
            val parts = clean.split('.')
            if (parts.size < 2) return null
            return parts.map { it.toIntOrNull() ?: return null }
        }

        internal fun compareVersions(a: String, b: String): Int? {
            val va = parseVersionTuple(a) ?: return null
            val vb = parseVersionTuple(b) ?: return null
            val maxLen = maxOf(va.size, vb.size)
            for (i in 0 until maxLen) {
                val x = va.getOrElse(i) { 0 }
                val y = vb.getOrElse(i) { 0 }
                if (x > y) return 1
                if (x < y) return -1
            }
            return 0
        }

        internal fun allowReleaseVersion(tag: String, localVersion: String): Boolean {
            if (tag == "latest") return true
            val cmp = compareVersions(tag, localVersion) ?: return false
            return cmp >= 0
        }

        internal fun selectSignedApkAssets(assets: List<Pair<String, String>>): Pair<String, String>? {
            val assetMap = assets.filter { it.first.isNotEmpty() && it.second.isNotEmpty() }.toMap()
            for ((name, url) in assets) {
                if (!name.endsWith(".apk", ignoreCase = true)) continue
                if (name.contains("unsigned", ignoreCase = true)) continue
                if (name.contains("debug", ignoreCase = true)) continue
                // The free self-updater must never offer the Pro APK
                // (different applicationId; Play delivers Pro updates).
                if (name.contains("-pro", ignoreCase = true)) continue
                val sigUrl = assetMap["$name.sig"] ?: continue
                return url to sigUrl
            }
            return null
        }
    }
}

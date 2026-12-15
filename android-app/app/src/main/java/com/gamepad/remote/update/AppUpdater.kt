package com.gamepad.remote.update

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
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
                val apkBaos = ByteArrayOutputStream()
                val conn = openCheckedConnection(downloadUrl)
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
                                apkBaos.write(buf, 0, n)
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

                if (!CryptoEngine.verifyReleaseEd25519(apkBaos.toByteArray(), sigBytes)) {
                    tmpFile.delete()
                    error("Update signature verification failed")
                }
                // The signed bytes must also be this app at a strictly
                // greater versionCode — never install a different package
                // or a rollback, even with a valid release signature.
                val archiveInfo = context.packageManager.getPackageArchiveInfo(tmpFile.absolutePath, 0)
                val installedInfo = context.packageManager.getPackageInfo(context.packageName, 0)
                @Suppress("DEPRECATION")
                val archiveCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    archiveInfo?.longVersionCode ?: -1L
                } else {
                    (archiveInfo?.versionCode ?: -1).toLong()
                }
                @Suppress("DEPRECATION")
                val installedCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    installedInfo.longVersionCode
                } else {
                    installedInfo.versionCode.toLong()
                }
                if (archiveInfo == null || archiveInfo.packageName != context.packageName ||
                    archiveCode <= installedCode
                ) {
                    tmpFile.delete()
                    error("Downloaded APK is not a newer build of this app")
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

    /**
     * Opens a connection following redirects manually (max 5), re-checking
     * [isAllowed] for every hop so a redirect cannot escape the host
     * allowlist the way automatic redirect following could.
     */
    private fun openCheckedConnection(
        urlStr: String,
        headers: Map<String, String> = emptyMap(),
        isAllowed: (String) -> Boolean = { isAllowedDownloadUrl(it) }
    ): HttpURLConnection {
        var current = urlStr
        repeat(6) {
            require(isAllowed(current)) { "Untrusted update download URL" }
            val conn = (URL(current).openConnection() as HttpURLConnection).apply {
                connectTimeout = 15_000
                readTimeout = 30_000
                instanceFollowRedirects = false
                setRequestProperty("User-Agent", "GamePad-Android")
                headers.forEach { (k, v) -> setRequestProperty(k, v) }
            }
            val code = conn.responseCode
            if (code in intArrayOf(301, 302, 303, 307, 308)) {
                val location = conn.getHeaderField("Location")
                conn.disconnect()
                if (location.isNullOrBlank()) error("Redirect without Location (HTTP $code)")
                current = URL(URL(current), location).toString()
            } else {
                return conn
            }
        }
        error("Too many redirects")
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
        val conn = openCheckedConnection(urlStr)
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
        val conn = openCheckedConnection(
            RELEASES_API,
            headers = mapOf("Accept" to "application/vnd.github+json")
        ) { url ->
            val u = runCatching { URL(url) }.getOrNull()
            u != null && u.protocol.equals("https", ignoreCase = true) &&
                u.host.lowercase() == "api.github.com"
        }
        val body = try {
            val code = conn.responseCode
            if (code == 404) error("No public release (HTTP 404)")
            if (code !in 200..299) error("HTTP $code")
            // Cap the releases payload so a hostile/broken endpoint cannot
            // exhaust memory before parsing.
            val maxJsonBytes = 2 * 1024 * 1024
            conn.inputStream.use { input ->
                val out = ByteArrayOutputStream()
                val buf = ByteArray(16 * 1024)
                while (true) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    if (out.size() + n > maxJsonBytes) error("Releases payload too large")
                    out.write(buf, 0, n)
                }
                out.toString(Charsets.UTF_8.name())
            }
        } finally {
            conn.disconnect()
        }

        val releases = JSONArray(body)
        val versionName = runCatching {
            context.packageManager.getPackageInfo(context.packageName, 0).versionName ?: "0.10"
        }.getOrDefault("0.10")

        // Pick the highest versioned, non-prerelease release carrying a
        // signed APK — never the first match or an unversioned tag.
        var bestTag: String? = null
        var bestApkUrl: String? = null
        var bestSigUrl: String? = null
        for (i in 0 until releases.length()) {
            val rel = releases.optJSONObject(i) ?: continue
            if (rel.optBoolean("draft", false)) continue
            if (rel.optBoolean("prerelease", false)) continue
            val tag = rel.optString("tag_name", "")
            if (parseVersionTuple(tag) == null) continue

            val assets = rel.optJSONArray("assets") ?: continue
            val pairs = buildList {
                for (j in 0 until assets.length()) {
                    val asset = assets.optJSONObject(j) ?: continue
                    add(asset.optString("name", "") to asset.optString("browser_download_url", ""))
                }
            }
            val (apkUrl, sigUrl) = selectSignedApkAssets(pairs) ?: continue
            val currentBest = bestTag
            if (currentBest == null || (compareVersions(tag, currentBest) ?: 0) > 0) {
                bestTag = tag
                bestApkUrl = apkUrl
                bestSigUrl = sigUrl
            }
        }

        val tag = bestTag ?: return UpdateState.UpToDate("No signed APK releases published yet.")
        if (!allowReleaseVersion(tag, versionName)) {
            return UpdateState.UpToDate("Up to date ($versionName)")
        }
        pendingSigUrls[bestApkUrl!!] = bestSigUrl!!
        return UpdateState.Available(tag, bestApkUrl)
    }

    companion object {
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

        /**
         * Only a strictly greater version may replace the installed build:
         * equal versions, downgrades, and unversioned tags (e.g. "latest")
         * are never offered as updates.
         */
        internal fun allowReleaseVersion(tag: String, localVersion: String): Boolean {
            val cmp = compareVersions(tag, localVersion) ?: return false
            return cmp > 0
        }

        internal fun selectSignedApkAssets(assets: List<Pair<String, String>>): Pair<String, String>? {
            val assetMap = assets.filter { it.first.isNotEmpty() && it.second.isNotEmpty() }.toMap()
            for ((name, url) in assets) {
                if (!name.endsWith(".apk", ignoreCase = true)) continue
                if (name.contains("unsigned", ignoreCase = true)) continue
                if (name.contains("debug", ignoreCase = true)) continue
                val sigUrl = assetMap["$name.sig"] ?: continue
                return url to sigUrl
            }
            return null
        }
    }
}

package com.gamepad.remote.ui

import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.gamepad.remote.data.AppSettings
import com.gamepad.remote.data.RemoteTheme
import com.gamepad.remote.data.SettingsRepository
import com.gamepad.remote.discovery.DiscoveredHost
import com.gamepad.remote.discovery.HostDiscoveryManager
import com.gamepad.remote.discovery.TransportType
import com.gamepad.remote.net.RemoteSessionClient
import com.gamepad.remote.net.TransportLatencyTracker
import com.gamepad.remote.net.TransportStats
import com.gamepad.remote.protocol.GamepadState
import com.gamepad.remote.protocol.MouseEventPayload
import com.gamepad.remote.protocol.TouchEventPayload
import com.gamepad.remote.gamepad.ConsoleLayoutType
import com.gamepad.remote.gamepad.ControlElementId
import com.gamepad.remote.gamepad.ControlPlacement
import com.gamepad.remote.gamepad.ControllerLayoutEngine
import com.gamepad.remote.gamepad.ControllerProfileConfig
import com.gamepad.remote.gamepad.MacroEngine
import com.gamepad.remote.gamepad.PhysicalControllerMapper
import com.gamepad.remote.gamepad.GameProfile
import com.gamepad.remote.gamepad.GameProfileCatalog
import com.gamepad.remote.input.HapticFeedbackManager
import com.gamepad.remote.input.HapticType
import com.gamepad.remote.security.TrustedHost
import com.gamepad.remote.security.TrustedHostStore
import com.gamepad.remote.service.ConnectionState
import com.gamepad.remote.service.RemoteSessionService
import com.gamepad.remote.BuildConfig
import com.gamepad.remote.update.AppUpdater
import com.gamepad.remote.update.UpdateState
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import javax.inject.Inject

@HiltViewModel
class MainViewModel @Inject constructor(
    @ApplicationContext private val context: Context,
    private val discoveryManager: HostDiscoveryManager,
    private val trustedHostStore: TrustedHostStore,
    private val settingsRepository: SettingsRepository,
    private val latencyTracker: TransportLatencyTracker,
    private val sessionClient: RemoteSessionClient,
    private val haptics: HapticFeedbackManager,
    private val appUpdater: AppUpdater
) : ViewModel() {

    val hosts: StateFlow<List<DiscoveredHost>> = discoveryManager.hosts
    val localWifiIp: StateFlow<String?> = discoveryManager.localWifiIp
    val isScanningHosts: StateFlow<Boolean> = discoveryManager.isScanning
    val settings: StateFlow<AppSettings> = settingsRepository.settings
    val connectionState: StateFlow<ConnectionState> = RemoteSessionService.state
    val activeHostName: StateFlow<String?> = RemoteSessionService.activeHostName
    val transportStats: StateFlow<TransportStats> = latencyTracker.stats
    val updateState: StateFlow<UpdateState> = appUpdater.state

    val updaterEnabled: Boolean = BuildConfig.UPDATER_ENABLED

    fun currentBuildSha(): String = appUpdater.currentBuildSha()
    fun checkForUpdates() {
        if (!updaterEnabled) return
        viewModelScope.launch { appUpdater.checkForUpdates() }
    }
    fun installUpdate(url: String) {
        if (!updaterEnabled) return
        viewModelScope.launch { appUpdater.downloadAndInstall(url) }
    }

    val macroEngine = MacroEngine()
    val physicalMapper = PhysicalControllerMapper()

    private val layoutPrefs = context.getSharedPreferences("gamepad_layout", Context.MODE_PRIVATE)
    private val _controllerProfile = MutableStateFlow(loadLayoutConfig())
    val controllerProfile: StateFlow<ControllerProfileConfig> = _controllerProfile.asStateFlow()

    data class LayoutPreset(
        val name: String,
        val consoleType: ConsoleLayoutType,
        val leftHanded: Boolean,
        val mirrored: Boolean,
        val deadZone: Float,
        val stickSensitivity: Float,
        val remoteTheme: RemoteTheme,
        val placements: List<ControlPlacement>
    )

    private val _savedPresets = MutableStateFlow(loadPresetsList())
    val savedPresets: StateFlow<List<LayoutPreset>> = _savedPresets.asStateFlow()

    private var latestButtonsMask: Int = 0
    private var latestLx: Short = 0
    private var latestLy: Short = 0
    private var latestRx: Short = 0
    private var latestRy: Short = 0

    private val _activeGameProfile = MutableStateFlow<GameProfile?>(
        GameProfileCatalog.allProfiles.first() // Default: Scarlet / Violet
    )
    val activeGameProfile: StateFlow<GameProfile?> = _activeGameProfile.asStateFlow()

    data class PeerVersionNotice(
        val localVersion: String,
        val peerVersion: String,
        val localIsOlder: Boolean
    )

    private val _peerVersionNotice = MutableStateFlow<PeerVersionNotice?>(null)
    val peerVersionNotice: StateFlow<PeerVersionNotice?> = _peerVersionNotice.asStateFlow()

    private val _trustedHosts = MutableStateFlow(trustedHostStore.getTrustedHosts())
    val trustedHosts: StateFlow<List<TrustedHost>> = _trustedHosts.asStateFlow()

    private val _connectionError = MutableStateFlow<String?>(null)
    val connectionError: StateFlow<String?> = _connectionError.asStateFlow()

    init {
        sessionClient.localAppVersion = appUpdater.currentVersionName()
        sessionClient.onHostDisconnected = { reason ->
            handleRemoteDisconnect(reason)
        }
        sessionClient.onHostVersionReceived = { hostVer ->
            handleHostVersion(hostVer)
        }
        physicalMapper.onStateChanged = { state ->
            if (connectionState.value == ConnectionState.CONNECTED) {
                latestButtonsMask = state.buttons
                latestLx = state.leftStickX
                latestLy = state.leftStickY
                latestRx = state.rightStickX
                latestRy = state.rightStickY
                sessionClient.sendGamepad(state)
            }
        }
        trustedHostStore.storageError?.let { _connectionError.value = it }
        // No network ping on launch unless the user opted in (Settings).
        if (settingsRepository.settings.value.autoUpdateCheck) {
            checkForUpdates()
        }
    }

    fun refreshWifiDevices() = discoveryManager.scanWifiSubnet()

    fun forgetTrustedHost(id: String) {
        if (connectionState.value != ConnectionState.DISCONNECTED) {
            disconnect()
        }
        runCatching { trustedHostStore.removeTrustedHost(id) }
            .onFailure { _connectionError.value = it.message }
        _trustedHosts.value = trustedHostStore.getTrustedHosts()
    }

    fun reportConnectionFailed(message: String) {
        _connectionError.value = message
    }

    fun clearConnectionError() {
        _connectionError.value = null
    }

    fun dismissPeerVersionNotice() {
        _peerVersionNotice.value = null
    }

    private fun handleHostVersion(hostVer: String) {
        val localVer = appUpdater.currentVersionName()
        val cmp = AppUpdater.compareVersions(localVer, hostVer) ?: return
        if (cmp < 0) {
            _peerVersionNotice.value = PeerVersionNotice(localVer, hostVer, localIsOlder = true)
            if (settingsRepository.settings.value.autoUpdateCheck) {
                checkForUpdates()
            }
        } else if (cmp > 0) {
            _peerVersionNotice.value = PeerVersionNotice(localVer, hostVer, localIsOlder = false)
        } else {
            _peerVersionNotice.value = null
        }
    }

    fun setConsoleLayout(type: ConsoleLayoutType) {
        val next = _controllerProfile.value.copy(
            consoleType = type,
            placements = ControllerLayoutEngine.defaultPlacements(type)
        )
        _controllerProfile.value = next
        saveLayoutConfig(next)
    }

    fun setLeftHanded(enabled: Boolean) {
        val next = _controllerProfile.value.copy(leftHanded = enabled)
        _controllerProfile.value = next
        saveLayoutConfig(next)
    }

    fun setMirrored(enabled: Boolean) {
        val next = _controllerProfile.value.copy(mirrored = enabled)
        _controllerProfile.value = next
        saveLayoutConfig(next)
    }

    fun setDeadZone(dz: Float) {
        physicalMapper.deadZone = dz
        val next = _controllerProfile.value.copy(deadZone = dz)
        _controllerProfile.value = next
        saveLayoutConfig(next)
    }

    fun moveControlPlacement(id: ControlElementId, xNorm: Float, yNorm: Float) {
        val updated = _controllerProfile.value.placements.map {
            if (it.id == id) it.copy(xNorm = xNorm, yNorm = yNorm) else it
        }
        val next = _controllerProfile.value.copy(placements = updated)
        _controllerProfile.value = next
        saveLayoutConfig(next)
    }

    fun resetLayout() {
        val type = _controllerProfile.value.consoleType
        val next = ControllerProfileConfig(
            consoleType = type,
            placements = ControllerLayoutEngine.defaultPlacements(type)
        )
        physicalMapper.deadZone = next.deadZone
        _controllerProfile.value = next
        layoutPrefs.edit().remove("placements").apply()
    }

    fun updateControlScaleAndOpacity(id: ControlElementId, scale: Float, opacity: Float) {
        val updated = _controllerProfile.value.placements.map {
            if (it.id == id) it.copy(scale = scale, opacity = opacity) else it
        }
        val next = _controllerProfile.value.copy(placements = updated)
        _controllerProfile.value = next
        saveLayoutConfig(next)
    }

    fun savePreset(rawName: String) {
        val name = rawName.trim().take(32).ifEmpty {
            "Preset ${_savedPresets.value.size + 1}"
        }
        val cfg = _controllerProfile.value
        val curSettings = settings.value
        val preset = LayoutPreset(
            name = name,
            consoleType = cfg.consoleType,
            leftHanded = cfg.leftHanded,
            mirrored = cfg.mirrored,
            deadZone = cfg.deadZone,
            stickSensitivity = curSettings.stickSensitivity,
            remoteTheme = curSettings.remoteTheme,
            placements = cfg.placements
        )
        val updated = _savedPresets.value.filterNot { it.name.equals(name, ignoreCase = true) } + preset
        _savedPresets.value = updated
        persistPresetsList(updated)
    }

    fun applyPreset(name: String) {
        val preset = _savedPresets.value.firstOrNull { it.name == name } ?: return
        val nextCfg = ControllerProfileConfig(
            consoleType = preset.consoleType,
            leftHanded = preset.leftHanded,
            mirrored = preset.mirrored,
            deadZone = preset.deadZone,
            placements = preset.placements
        )
        physicalMapper.deadZone = preset.deadZone
        _controllerProfile.value = nextCfg
        saveLayoutConfig(nextCfg)
        settingsRepository.update {
            it.copy(
                stickSensitivity = preset.stickSensitivity,
                remoteTheme = preset.remoteTheme
            )
        }
    }

    fun deletePreset(name: String) {
        val updated = _savedPresets.value.filterNot { it.name == name }
        _savedPresets.value = updated
        persistPresetsList(updated)
    }

    fun selectGame(title: String) {
        val detected = GameProfileCatalog.detectForGameTitle(title)
        _activeGameProfile.value = detected
        if (detected != null) {
            setConsoleLayout(detected.consoleType)
        }
    }

    fun startDiscovery() = discoveryManager.startDiscovery()
    fun stopDiscovery() = discoveryManager.stopDiscovery()

    fun getTrustedHosts(): List<TrustedHost> = trustedHostStore.getTrustedHosts()

    fun pairWithHost(
        address: String,
        port: Int,
        pin: String,
        hostName: String,
        onResult: (Result<TrustedHost>) -> Unit
    ) {
        val gen = ++pairingGeneration
        pairingJob?.cancel()
        pairingJob = viewModelScope.launch {
            val res = sessionClient.pairWithPin(address, port, pin, hostName)
            finalizePairing(gen, hostName, res, onResult)
        }
    }

    private var pairingJob: Job? = null
    private var pairingGeneration = 0

    /** Cancels an in-flight pairing attempt (screen exit / Cancel button). */
    fun cancelPairing() {
        pairingGeneration++
        pairingJob?.cancel()
        pairingJob = null
        // Coroutine cancellation alone cannot unblock socket I/O.
        sessionClient.cancelHandshake()
    }

    fun pairWithQrSecret(
        address: String,
        port: Int,
        secretHex: String,
        hostName: String,
        onResult: (Result<TrustedHost>) -> Unit
    ) {
        val gen = ++pairingGeneration
        pairingJob?.cancel()
        pairingJob = viewModelScope.launch {
            val res = sessionClient.pairWithQrSecret(address, port, secretHex, hostName)
            finalizePairing(gen, hostName, res, onResult)
        }
    }

    private fun finalizePairing(
        gen: Int,
        hostName: String,
        res: Result<TrustedHost>,
        onResult: (Result<TrustedHost>) -> Unit
    ) {
        // A cancelled/superseded attempt must not save trust, start the
        // foreground service, stop a newer session, or report a result.
        if (gen != pairingGeneration) return
        val checked = res.mapCatching { trusted ->
            trustedHostStore.saveTrustedHost(trusted)
            _trustedHosts.value = trustedHostStore.getTrustedHosts()
            trusted
        }.onSuccess { trusted ->
            startForegroundSessionService(trusted.name.ifBlank { hostName })
        }.onFailure { err ->
            sessionClient.stopSession(sendNotice = false)
            _connectionError.value = err.message ?: "Pairing failed"
        }
        onResult(checked)
    }

    fun connectToHost(host: DiscoveredHost) {
        _connectionError.value = null
        latencyTracker.setActiveTransport(host.transport)
        val trusted = trustedHostStore.getTrustedHosts().firstOrNull {
            it.id == host.id || (it.address == host.address && (host.port <= 0 || it.port == host.port))
        }
        if (trusted == null) {
            _connectionError.value = trustedHostStore.storageError
                ?: "Not paired with ${host.name}. Pair using QR code or PIN first."
            return
        }
        RemoteSessionService.markConnecting(host.name)
        viewModelScope.launch {
            sessionClient.reconnectAndStartSession(host, trusted)
                .onSuccess {
                    // A successful connect earns a fresh auto-reconnect
                    // budget; without this the attempt cap is lifetime.
                    resetAutoReconnectBudget()
                    startForegroundSessionService(host.name)
                }
                .onFailure { err ->
                    RemoteSessionService.markDisconnected()
                    _connectionError.value = err.message ?: "Could not reconnect to ${host.name}"
                    scheduleAutoReconnectRetry()
                }
        }
    }

    private fun startForegroundSessionService(hostName: String) {
        val intent = Intent(context, RemoteSessionService::class.java).apply {
            action = RemoteSessionService.ACTION_START
            putExtra(RemoteSessionService.EXTRA_HOST_NAME, hostName)
        }
        ContextCompat.startForegroundService(context, intent)
    }

    fun sendButtonMask(mask: Int) {
        latestButtonsMask = mask
        sessionClient.sendGamepad(
            GamepadState(
                buttons = mask,
                leftStickX = latestLx,
                leftStickY = latestLy,
                rightStickX = latestRx,
                rightStickY = latestRy
            )
        )
    }

    fun sendStickAxes(lx: Short, ly: Short, rx: Short, ry: Short) {
        val s = settings.value
        val (slx, sly) = ControllerLayoutEngine.applyRadialDeadZone(
            lx / 32767f,
            ly / 32767f,
            s.stickDeadzone,
            s.stickSensitivity
        )
        val (srx, sry) = ControllerLayoutEngine.applyRadialDeadZone(
            rx / 32767f,
            ry / 32767f,
            s.stickDeadzone,
            s.stickSensitivity
        )
        latestLx = slx
        latestLy = sly
        latestRx = srx
        latestRy = sry
        sessionClient.sendGamepad(
            GamepadState(
                buttons = latestButtonsMask,
                leftStickX = latestLx,
                leftStickY = latestLy,
                rightStickX = latestRx,
                rightStickY = latestRy
            )
        )
    }

    fun sendMouseMove(dx: Short, dy: Short) {
        sessionClient.sendMouse(MouseEventPayload(action = 0, button = 1, dx = dx, dy = dy, scrollX = 0, scrollY = 0))
    }

    fun sendMouseClick() {
        sessionClient.sendMouse(MouseEventPayload(action = 3, button = 1, dx = 0, dy = 0, scrollX = 0, scrollY = 0))
    }

    fun sendNdsTouch(touch: TouchEventPayload) {
        sessionClient.sendNdsTouch(touch)
    }

    fun sendClipboard(text: String) {
        if (!settings.value.clipboardSyncEnabled) return
        sessionClient.sendClipboard(text)
    }

    // Auto-reconnect backoff state: exponential delay with an attempt cap
    // per discovered-host set, so a flapping/unreachable host is not
    // retried on every discovery emission.
    private var autoReconnectHostSet: Set<String> = emptySet()
    private var autoReconnectAttempts = 0
    private var autoReconnectNextAtMs = 0L
    private var autoReconnectJob: Job? = null

    private fun resetAutoReconnectBudget() {
        autoReconnectAttempts = 0
        autoReconnectNextAtMs = 0L
        autoReconnectJob?.cancel()
        autoReconnectJob = null
    }

    /**
     * Retries must not depend on discovery re-emitting: arm a timer for
     * the next backoff slot so a failed attempt is retried even when the
     * discovered-host list never changes.
     */
    private fun scheduleAutoReconnectRetry() {
        if (!settings.value.autoReconnect) return
        if (autoReconnectAttempts >= MAX_AUTO_RECONNECT_ATTEMPTS) return
        val waitMs = (autoReconnectNextAtMs - System.currentTimeMillis())
            .coerceAtLeast(AUTO_RECONNECT_BASE_DELAY_MS)
        autoReconnectJob?.cancel()
        autoReconnectJob = viewModelScope.launch {
            delay(waitMs)
            attemptAutoReconnect()
        }
    }

    fun attemptAutoReconnect() {
        if (!settings.value.autoReconnect || connectionState.value != ConnectionState.DISCONNECTED) return
        val hostSet = hosts.value.map { "${it.address}:${it.port}" }.toSet()
        if (hostSet != autoReconnectHostSet) {
            // Host set changed: fresh budget for the new set.
            autoReconnectHostSet = hostSet
            autoReconnectAttempts = 0
            autoReconnectNextAtMs = 0L
        }
        val trusted = _trustedHosts.value
        val match = hosts.value.firstOrNull { d ->
            trusted.any { t -> t.address == d.address && (d.port <= 0 || t.port == d.port) }
        } ?: return
        val now = System.currentTimeMillis()
        if (autoReconnectAttempts >= MAX_AUTO_RECONNECT_ATTEMPTS) return
        if (now < autoReconnectNextAtMs) {
            scheduleAutoReconnectRetry()
            return
        }
        autoReconnectAttempts += 1
        // 5s, 10s, 20s, 40s, 80s, 160s (capped at 5 minutes).
        val delayMs = minOf(
            AUTO_RECONNECT_BASE_DELAY_MS shl (autoReconnectAttempts - 1),
            AUTO_RECONNECT_MAX_DELAY_MS
        )
        autoReconnectNextAtMs = now + delayMs
        connectToHost(match)
    }

    private companion object {
        const val MAX_AUTO_RECONNECT_ATTEMPTS = 6
        const val AUTO_RECONNECT_BASE_DELAY_MS = 5_000L
        const val AUTO_RECONNECT_MAX_DELAY_MS = 300_000L
    }

    private fun handleRemoteDisconnect(reason: String) {
        RemoteSessionService.markDisconnected()
        _peerVersionNotice.value = null
        runCatching { context.stopService(Intent(context, RemoteSessionService::class.java)) }
        _connectionError.value = reason
        // A dropped session may not change the discovered-host list, so
        // arm the retry timer instead of waiting for a discovery emission.
        scheduleAutoReconnectRetry()
    }

    fun disconnect() {
        // Explicit user disconnect: no pending auto-reconnect, and any
        // in-flight handshake is aborted so it cannot revive a session.
        autoReconnectJob?.cancel()
        autoReconnectJob = null
        cancelPairing()
        RemoteSessionService.markDisconnected()
        _peerVersionNotice.value = null
        viewModelScope.launch(Dispatchers.IO) {
            sessionClient.stopSession(sendNotice = true)
        }
        runCatching { context.stopService(Intent(context, RemoteSessionService::class.java)) }
    }

    fun triggerHaptic(type: HapticType = HapticType.FACE) {
        val s = settings.value
        if (!s.vibrationDisabled) {
            haptics.triggerButtonPress(s.hapticStrength, type)
        }
    }

    fun updateLiveFps(fps: Int) = latencyTracker.updateLiveFps(fps)

    fun setVibrationDisabled(disabled: Boolean) = settingsRepository.update { it.copy(vibrationDisabled = disabled) }
    fun setHapticStrength(value: Float) = settingsRepository.update { it.copy(hapticStrength = value) }
    fun setKeepScreenOn(value: Boolean) = settingsRepository.update { it.copy(keepScreenOn = value) }
    fun setImmersiveFullscreen(value: Boolean) = settingsRepository.update { it.copy(immersiveFullscreen = value) }
    fun setShowFpsBadge(value: Boolean) = settingsRepository.update { it.copy(showFpsBadge = value) }
    fun setClipboardSyncEnabled(value: Boolean) = settingsRepository.update { it.copy(clipboardSyncEnabled = value) }
    fun setAutoUpdateCheck(value: Boolean) = settingsRepository.update { it.copy(autoUpdateCheck = value) }
    fun setAutoReconnect(value: Boolean) {
        trustedHostStore.autoReconnect = value
        settingsRepository.update { it.copy(autoReconnect = value) }
        if (!value) {
            autoReconnectJob?.cancel()
            autoReconnectJob = null
        }
    }
    fun setDynamicColor(value: Boolean) = settingsRepository.update { it.copy(dynamicColor = value) }
    fun setRemoteTheme(theme: RemoteTheme) = settingsRepository.update { it.copy(remoteTheme = theme) }
    fun setStickDeadzone(value: Float) = settingsRepository.update { it.copy(stickDeadzone = value.coerceIn(0f, 0.35f)) }
    fun setStickSensitivity(value: Float) = settingsRepository.update { it.copy(stickSensitivity = value.coerceIn(0.5f, 2.0f)) }

    private fun loadLayoutConfig(): ControllerProfileConfig {
        val savedType = layoutPrefs.getString("console_type", ConsoleLayoutType.SWITCH.name)
        val consoleType = ConsoleLayoutType.entries.firstOrNull { it.name == savedType } ?: ConsoleLayoutType.SWITCH
        val leftHanded = layoutPrefs.getBoolean("left_handed", false)
        val mirrored = layoutPrefs.getBoolean("mirrored", false)
        val deadZone = layoutPrefs.getFloat("dead_zone", 0.12f)
        physicalMapper.deadZone = deadZone

        val defaults = ControllerLayoutEngine.defaultPlacements(consoleType)
        val layoutVersion = layoutPrefs.getInt("layout_version", 1)
        if (layoutVersion < 2) {
            layoutPrefs.edit()
                .putInt("layout_version", 2)
                .remove("placements")
                .apply()
            return ControllerProfileConfig(
                consoleType = consoleType,
                leftHanded = leftHanded,
                mirrored = mirrored,
                deadZone = deadZone,
                placements = defaults
            )
        }
        val raw = layoutPrefs.getString("placements", null)
            ?: return ControllerProfileConfig(
                consoleType = consoleType,
                leftHanded = leftHanded,
                mirrored = mirrored,
                deadZone = deadZone,
                placements = defaults
            )
        val parsed = runCatching {
            val arr = JSONArray(raw)
            val map = mutableMapOf<ControlElementId, ControlPlacement>()
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val id = ControlElementId.entries.firstOrNull { it.name == obj.optString("id") } ?: continue
                map[id] = ControlPlacement(
                    id = id,
                    xNorm = obj.optDouble("x", 0.5).toFloat(),
                    yNorm = obj.optDouble("y", 0.5).toFloat(),
                    scale = obj.optDouble("scale", 1.0).toFloat(),
                    opacity = obj.optDouble("opacity", 0.75).toFloat()
                )
            }
            defaults.map { p ->
                map[p.id]?.let { saved ->
                    p.copy(
                        xNorm = saved.xNorm,
                        yNorm = saved.yNorm,
                        scale = saved.scale,
                        opacity = saved.opacity
                    )
                } ?: p
            }
        }.getOrDefault(defaults)
        return ControllerProfileConfig(
            consoleType = consoleType,
            leftHanded = leftHanded,
            mirrored = mirrored,
            deadZone = deadZone,
            placements = parsed
        )
    }

    private fun saveLayoutConfig(cfg: ControllerProfileConfig) {
        layoutPrefs.edit()
            .putInt("layout_version", 2)
            .putString("console_type", cfg.consoleType.name)
            .putBoolean("left_handed", cfg.leftHanded)
            .putBoolean("mirrored", cfg.mirrored)
            .putFloat("dead_zone", cfg.deadZone)
            .putString("placements", encodePlacements(cfg.placements).toString())
            .apply()
    }

    private fun encodePlacements(placements: List<ControlPlacement>): JSONArray {
        val arr = JSONArray()
        placements.forEach { p ->
            arr.put(
                JSONObject().apply {
                    put("id", p.id.name)
                    put("x", p.xNorm.toDouble())
                    put("y", p.yNorm.toDouble())
                    put("scale", p.scale.toDouble())
                    put("opacity", p.opacity.toDouble())
                }
            )
        }
        return arr
    }

    private fun decodePlacements(arr: JSONArray?, type: ConsoleLayoutType): List<ControlPlacement> {
        val defaults = ControllerLayoutEngine.defaultPlacements(type)
        if (arr == null) return defaults
        val map = mutableMapOf<ControlElementId, ControlPlacement>()
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            val id = ControlElementId.entries.firstOrNull { it.name == obj.optString("id") } ?: continue
            map[id] = ControlPlacement(
                id = id,
                xNorm = obj.optDouble("x", 0.5).toFloat(),
                yNorm = obj.optDouble("y", 0.5).toFloat(),
                scale = obj.optDouble("scale", 1.0).toFloat(),
                opacity = obj.optDouble("opacity", 0.75).toFloat()
            )
        }
        return defaults.map { p -> map[p.id] ?: p }
    }

    private fun loadPresetsList(): List<LayoutPreset> {
        val raw = layoutPrefs.getString("saved_presets_json", null) ?: return emptyList()
        return runCatching {
            val arr = JSONArray(raw)
            buildList {
                for (i in 0 until arr.length()) {
                    val obj = arr.optJSONObject(i) ?: continue
                    val name = obj.optString("name").trim()
                    if (name.isEmpty()) continue
                    val console = ConsoleLayoutType.entries.firstOrNull {
                        it.name == obj.optString("consoleType")
                    } ?: ConsoleLayoutType.SWITCH
                    val theme = RemoteTheme.entries.firstOrNull {
                        it.name == obj.optString("remoteTheme")
                    } ?: RemoteTheme.RAYQUAZA
                    add(
                        LayoutPreset(
                            name = name,
                            consoleType = console,
                            leftHanded = obj.optBoolean("leftHanded", false),
                            mirrored = obj.optBoolean("mirrored", false),
                            deadZone = obj.optDouble("deadZone", 0.15).toFloat(),
                            stickSensitivity = obj.optDouble("stickSensitivity", 1.0).toFloat(),
                            remoteTheme = theme,
                            placements = decodePlacements(obj.optJSONArray("placements"), console)
                        )
                    )
                }
            }
        }.getOrDefault(emptyList())
    }

    private fun persistPresetsList(list: List<LayoutPreset>) {
        val arr = JSONArray()
        list.forEach { p ->
            arr.put(
                JSONObject().apply {
                    put("name", p.name)
                    put("consoleType", p.consoleType.name)
                    put("leftHanded", p.leftHanded)
                    put("mirrored", p.mirrored)
                    put("deadZone", p.deadZone.toDouble())
                    put("stickSensitivity", p.stickSensitivity.toDouble())
                    put("remoteTheme", p.remoteTheme.name)
                    put("placements", encodePlacements(p.placements))
                }
            )
        }
        layoutPrefs.edit().putString("saved_presets_json", arr.toString()).apply()
    }
}

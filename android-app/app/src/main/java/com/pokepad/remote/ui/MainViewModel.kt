package com.pokepad.remote.ui

import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pokepad.remote.data.AppSettings
import com.pokepad.remote.data.RemoteTheme
import com.pokepad.remote.data.SettingsRepository
import com.pokepad.remote.discovery.DiscoveredHost
import com.pokepad.remote.discovery.HostDiscoveryManager
import com.pokepad.remote.discovery.TransportType
import com.pokepad.remote.net.RemoteSessionClient
import com.pokepad.remote.net.TransportLatencyTracker
import com.pokepad.remote.net.TransportStats
import com.pokepad.remote.protocol.GamepadState
import com.pokepad.remote.protocol.MouseEventPayload
import com.pokepad.remote.protocol.TouchEventPayload
import com.pokepad.remote.gamepad.ConsoleLayoutType
import com.pokepad.remote.gamepad.ControlElementId
import com.pokepad.remote.gamepad.ControlPlacement
import com.pokepad.remote.gamepad.ControllerLayoutEngine
import com.pokepad.remote.gamepad.ControllerProfileConfig
import com.pokepad.remote.gamepad.MacroEngine
import com.pokepad.remote.gamepad.PhysicalControllerMapper
import com.pokepad.remote.gamepad.PokemonGameProfile
import com.pokepad.remote.gamepad.PokemonProfileCatalog
import com.pokepad.remote.input.HapticFeedbackManager
import com.pokepad.remote.input.HapticType
import com.pokepad.remote.security.TrustedHost
import com.pokepad.remote.security.TrustedHostStore
import com.pokepad.remote.service.ConnectionState
import com.pokepad.remote.service.RemoteSessionService
import com.pokepad.remote.update.AppUpdater
import com.pokepad.remote.update.UpdateState
import com.pokepad.remote.video.ConsoleAspectPreset
import com.pokepad.remote.video.ScalingMode
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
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
    val settings: StateFlow<AppSettings> = settingsRepository.settings
    val connectionState: StateFlow<ConnectionState> = RemoteSessionService.state
    val activeHostName: StateFlow<String?> = RemoteSessionService.activeHostName
    val transportStats: StateFlow<TransportStats> = latencyTracker.stats
    val updateState: StateFlow<UpdateState> = appUpdater.state

    fun currentBuildSha(): String = appUpdater.currentBuildSha()
    fun checkForUpdates() {
        viewModelScope.launch { appUpdater.checkForUpdates() }
    }
    fun installUpdate(url: String) {
        viewModelScope.launch { appUpdater.downloadAndInstall(url) }
    }

    val macroEngine = MacroEngine()
    val physicalMapper = PhysicalControllerMapper()

    private val layoutPrefs = context.getSharedPreferences("pokepad_layout", Context.MODE_PRIVATE)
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

    private val _activePokemonProfile = MutableStateFlow<PokemonGameProfile?>(
        PokemonProfileCatalog.allProfiles.first() // Default: Scarlet / Violet
    )
    val activePokemonProfile: StateFlow<PokemonGameProfile?> = _activePokemonProfile.asStateFlow()

    private val _trustedHosts = MutableStateFlow(trustedHostStore.getTrustedHosts())
    val trustedHosts: StateFlow<List<TrustedHost>> = _trustedHosts.asStateFlow()

    private val _connectionError = MutableStateFlow<String?>(null)
    val connectionError: StateFlow<String?> = _connectionError.asStateFlow()

    init {
        sessionClient.onHostDisconnected = { reason ->
            handleRemoteDisconnect(reason)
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
        checkForUpdates()
    }

    fun refreshWifiDevices() = discoveryManager.scanWifiSubnet()

    fun forgetTrustedHost(id: String) {
        trustedHostStore.removeTrustedHost(id)
        _trustedHosts.value = trustedHostStore.getTrustedHosts()
    }

    fun reportConnectionFailed(message: String) {
        _connectionError.value = message
    }

    fun clearConnectionError() {
        _connectionError.value = null
    }

    fun setConsoleLayout(type: ConsoleLayoutType) {
        _controllerProfile.value = _controllerProfile.value.copy(
            consoleType = type,
            placements = ControllerLayoutEngine.defaultPlacements(type)
        )
    }

    fun setLeftHanded(enabled: Boolean) {
        _controllerProfile.value = _controllerProfile.value.copy(leftHanded = enabled)
    }

    fun setMirrored(enabled: Boolean) {
        _controllerProfile.value = _controllerProfile.value.copy(mirrored = enabled)
    }

    fun setDeadZone(dz: Float) {
        physicalMapper.deadZone = dz
        _controllerProfile.value = _controllerProfile.value.copy(deadZone = dz)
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

    fun selectPokemonGame(title: String) {
        val detected = PokemonProfileCatalog.detectForGameTitle(title)
        _activePokemonProfile.value = detected
        if (detected != null) {
            setConsoleLayout(detected.consoleType)
        }
    }

    fun startDiscovery() = discoveryManager.startDiscovery()
    fun stopDiscovery() = discoveryManager.stopDiscovery()

    fun getTrustedHosts(): List<TrustedHost> = trustedHostStore.getTrustedHosts()

    private var activeVideoCallback: ((ByteArray, Long, Boolean) -> Unit)? = null

    fun setVideoFrameConsumer(consumer: ((ByteArray, Long, Boolean) -> Unit)?) {
        activeVideoCallback = consumer
    }

    fun pairWithHost(
        address: String,
        port: Int,
        pin: String,
        hostName: String,
        onResult: (Result<TrustedHost>) -> Unit
    ) {
        viewModelScope.launch {
            val res = sessionClient.pairWithHost(address, port, pin, hostName)
            res.onSuccess { trusted ->
                trustedHostStore.saveTrustedHost(trusted)
                _trustedHosts.value = trustedHostStore.getTrustedHosts()
            }
            onResult(res)
        }
    }

    fun connectToHost(host: DiscoveredHost) {
        _connectionError.value = null
        latencyTracker.setActiveTransport(host.transport)
        val trusted = trustedHostStore.getTrustedHosts().firstOrNull {
            it.address == host.address && (host.port <= 0 || it.port == host.port)
        }
        sessionClient.startUdpSession(host, trusted?.sessionKeyBase64) { data, ptsUs, isKf ->
            activeVideoCallback?.invoke(data, ptsUs, isKf)
        }
        val intent = Intent(context, RemoteSessionService::class.java).apply {
            action = RemoteSessionService.ACTION_START
            putExtra(RemoteSessionService.EXTRA_HOST_NAME, host.name)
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

    private fun shapeAxis(raw: Short, deadzone: Float, sensitivity: Float): Short {
        val norm = raw / 32767f
        if (kotlin.math.abs(norm) < deadzone) return 0
        val scaled = (norm * sensitivity).coerceIn(-1f, 1f)
        return (scaled * 32767f).toInt().toShort()
    }

    fun sendStickAxes(lx: Short, ly: Short, rx: Short, ry: Short) {
        val s = settings.value
        latestLx = shapeAxis(lx, s.stickDeadzone, s.stickSensitivity)
        latestLy = shapeAxis(ly, s.stickDeadzone, s.stickSensitivity)
        latestRx = shapeAxis(rx, s.stickDeadzone, s.stickSensitivity)
        latestRy = shapeAxis(ry, s.stickDeadzone, s.stickSensitivity)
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
        sessionClient.sendClipboard(text)
    }

    fun attemptAutoReconnect() {
        if (!settings.value.autoReconnect || connectionState.value != ConnectionState.DISCONNECTED) return
        val trusted = _trustedHosts.value
        val match = hosts.value.firstOrNull { d ->
            trusted.any { t -> t.address == d.address && (d.port <= 0 || t.port == d.port) }
        } ?: return
        connectToHost(match)
    }

    private fun handleRemoteDisconnect(reason: String) {
        RemoteSessionService.markDisconnected()
        val intent = Intent(context, RemoteSessionService::class.java).apply {
            action = RemoteSessionService.ACTION_STOP
        }
        runCatching { context.startService(intent) }
        _connectionError.value = reason
    }

    fun disconnect() {
        RemoteSessionService.markDisconnected()
        sessionClient.stopSession(sendNotice = true)
        val intent = Intent(context, RemoteSessionService::class.java).apply {
            action = RemoteSessionService.ACTION_STOP
        }
        runCatching { context.startService(intent) }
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
    fun setScalingMode(mode: ScalingMode) = settingsRepository.update { it.copy(scalingMode = mode) }
    fun setAspectPreset(preset: ConsoleAspectPreset) = settingsRepository.update { it.copy(aspectPreset = preset) }
    fun setAutoReconnect(value: Boolean) {
        trustedHostStore.autoReconnect = value
        settingsRepository.update { it.copy(autoReconnect = value) }
    }
    fun setDynamicColor(value: Boolean) = settingsRepository.update { it.copy(dynamicColor = value) }
    fun setRemoteTheme(theme: RemoteTheme) = settingsRepository.update { it.copy(remoteTheme = theme) }
    fun setStickDeadzone(value: Float) = settingsRepository.update { it.copy(stickDeadzone = value.coerceIn(0f, 0.35f)) }
    fun setStickSensitivity(value: Float) = settingsRepository.update { it.copy(stickSensitivity = value.coerceIn(0.5f, 2.0f)) }

    private fun loadLayoutConfig(): ControllerProfileConfig {
        val defaults = ControllerLayoutEngine.defaultPlacements(ConsoleLayoutType.SWITCH)
        val raw = layoutPrefs.getString("placements", null)
            ?: return ControllerProfileConfig(consoleType = ConsoleLayoutType.SWITCH, placements = defaults)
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
        return ControllerProfileConfig(consoleType = ConsoleLayoutType.SWITCH, placements = parsed)
    }

    private fun saveLayoutConfig(cfg: ControllerProfileConfig) {
        layoutPrefs.edit().putString("placements", encodePlacements(cfg.placements).toString()).apply()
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

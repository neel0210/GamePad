package com.pokepad.remote.ui

import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pokepad.remote.data.AppSettings
import com.pokepad.remote.data.SettingsRepository
import com.pokepad.remote.discovery.DiscoveredHost
import com.pokepad.remote.discovery.HostDiscoveryManager
import com.pokepad.remote.discovery.TransportType
import com.pokepad.remote.net.RemoteSessionClient
import com.pokepad.remote.net.TransportLatencyTracker
import com.pokepad.remote.net.TransportStats
import com.pokepad.remote.protocol.GamepadState
import com.pokepad.remote.protocol.TouchEventPayload
import com.pokepad.remote.gamepad.CheatCode
import com.pokepad.remote.gamepad.ConsoleLayoutType
import com.pokepad.remote.gamepad.ControlElementId
import com.pokepad.remote.gamepad.ControllerLayoutEngine
import com.pokepad.remote.gamepad.ControllerProfileConfig
import com.pokepad.remote.gamepad.MacroEngine
import com.pokepad.remote.gamepad.PhysicalControllerMapper
import com.pokepad.remote.gamepad.PokemonGameProfile
import com.pokepad.remote.gamepad.PokemonProfileCatalog
import com.pokepad.remote.input.HapticFeedbackManager
import com.pokepad.remote.security.TrustedHost
import com.pokepad.remote.security.TrustedHostStore
import com.pokepad.remote.service.ConnectionState
import com.pokepad.remote.service.RemoteSessionService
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
    private val haptics: HapticFeedbackManager
) : ViewModel() {

    val hosts: StateFlow<List<DiscoveredHost>> = discoveryManager.hosts
    val localWifiIp: StateFlow<String?> = discoveryManager.localWifiIp
    val settings: StateFlow<AppSettings> = settingsRepository.settings
    val connectionState: StateFlow<ConnectionState> = RemoteSessionService.state
    val activeHostName: StateFlow<String?> = RemoteSessionService.activeHostName
    val transportStats: StateFlow<TransportStats> = latencyTracker.stats

    val macroEngine = MacroEngine()
    val physicalMapper = PhysicalControllerMapper()

    private val _controllerProfile = MutableStateFlow(
        ControllerProfileConfig(
            consoleType = ConsoleLayoutType.SWITCH,
            placements = ControllerLayoutEngine.defaultPlacements(ConsoleLayoutType.SWITCH)
        )
    )
    val controllerProfile: StateFlow<ControllerProfileConfig> = _controllerProfile.asStateFlow()

    private val _activePokemonProfile = MutableStateFlow<PokemonGameProfile?>(
        PokemonProfileCatalog.allProfiles.first() // Default: Scarlet / Violet
    )
    val activePokemonProfile: StateFlow<PokemonGameProfile?> = _activePokemonProfile.asStateFlow()

    private val cheatPrefs = context.getSharedPreferences("pokepad_cheats", Context.MODE_PRIVATE)
    private val _cheatCodes = MutableStateFlow<List<CheatCode>>(loadCheats())
    val cheatCodes: StateFlow<List<CheatCode>> = _cheatCodes.asStateFlow()

    fun refreshWifiDevices() = discoveryManager.scanWifiSubnet()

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
        _controllerProfile.value = _controllerProfile.value.copy(placements = updated)
    }

    fun updateControlScaleAndOpacity(id: ControlElementId, scale: Float, opacity: Float) {
        val updated = _controllerProfile.value.placements.map {
            if (it.id == id) it.copy(scale = scale, opacity = opacity) else it
        }
        _controllerProfile.value = _controllerProfile.value.copy(placements = updated)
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
            }
            onResult(res)
        }
    }

    fun connectToHost(host: DiscoveredHost) {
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
        sessionClient.sendGamepad(GamepadState(buttons = mask))
    }

    fun sendNdsTouch(touch: TouchEventPayload) {
        sessionClient.sendNdsTouch(touch)
    }

    fun switchToWifiIfAvailable(): Boolean {
        val wifiHost = hosts.value.firstOrNull { it.transport == TransportType.WIFI } ?: return false
        connectToHost(wifiHost)
        return true
    }

    fun disconnect() {
        sessionClient.stopSession()
        val intent = Intent(context, RemoteSessionService::class.java).apply {
            action = RemoteSessionService.ACTION_STOP
        }
        context.startService(intent)
    }

    fun triggerHaptic() {
        val s = settings.value
        if (!s.vibrationDisabled) {
            haptics.triggerButtonPress(s.hapticStrength)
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

    fun addCheatCode(name: String, code: String) {
        val cleanName = name.trim()
        val cleanCode = code.trim()
        if (cleanName.isEmpty() || cleanCode.isEmpty()) return
        val item = CheatCode(
            id = UUID.randomUUID().toString(),
            name = cleanName,
            code = cleanCode,
            active = true
        )
        val updated = listOf(item) + _cheatCodes.value
        _cheatCodes.value = updated
        saveCheats(updated)
        triggerHaptic()
    }

    fun toggleCheatCode(id: String) {
        val updated = _cheatCodes.value.map { c ->
            if (c.id == id) c.copy(active = !c.active) else c
        }
        _cheatCodes.value = updated
        saveCheats(updated)
        triggerHaptic()
    }

    fun removeCheatCode(id: String) {
        val updated = _cheatCodes.value.filterNot { it.id == id }
        _cheatCodes.value = updated
        saveCheats(updated)
    }

    private fun loadCheats(): List<CheatCode> {
        val raw = cheatPrefs.getString("items", null) ?: return emptyList()
        return runCatching {
            val arr = JSONArray(raw)
            (0 until arr.length()).mapNotNull { i ->
                val obj = arr.optJSONObject(i) ?: return@mapNotNull null
                val id = obj.optString("id")
                val name = obj.optString("name")
                val code = obj.optString("code")
                if (id.isBlank() || name.isBlank() || code.isBlank()) null
                else CheatCode(id = id, name = name, code = code, active = obj.optBoolean("active", true))
            }
        }.getOrDefault(emptyList())
    }

    private fun saveCheats(list: List<CheatCode>) {
        val arr = JSONArray()
        list.forEach { c ->
            arr.put(
                JSONObject().apply {
                    put("id", c.id)
                    put("name", c.name)
                    put("code", c.code)
                    put("active", c.active)
                }
            )
        }
        cheatPrefs.edit().putString("items", arr.toString()).apply()
    }
}

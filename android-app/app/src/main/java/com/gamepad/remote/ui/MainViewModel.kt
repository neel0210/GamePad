package com.gamepad.remote.ui

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.content.ContextCompat
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.gamepad.remote.data.AppSettings
import com.gamepad.remote.data.RemoteTheme
import com.gamepad.remote.data.SettingsRepository
import com.gamepad.remote.diagnostics.DiagnosticsLog
import com.gamepad.remote.diagnostics.UsbDiagnosticsReport
import com.gamepad.remote.discovery.DiscoveredHost
import com.gamepad.remote.discovery.HostDiscoveryManager
import com.gamepad.remote.discovery.ProbeResult
import com.gamepad.remote.discovery.QrHostMatcher
import com.gamepad.remote.discovery.QrPairingPayload
import com.gamepad.remote.discovery.TransportType
import com.gamepad.remote.discovery.UsbErrorClassifier
import com.gamepad.remote.discovery.UsbErrorKind
import com.gamepad.remote.discovery.UsbStatus
import com.gamepad.remote.discovery.UsbTetherDiscovery
import com.gamepad.remote.net.RemoteSessionClient
import com.gamepad.remote.net.TransportLatencyTracker
import com.gamepad.remote.net.TransportStats
import com.gamepad.remote.protocol.GamepadState
import com.gamepad.remote.protocol.MouseEventPayload
import com.gamepad.remote.protocol.ProtocolConstants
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
import com.gamepad.remote.gamepad.LayoutPreset
import com.gamepad.remote.gamepad.MacroStep
import com.gamepad.remote.gamepad.PresetCodec
import com.gamepad.remote.gamepad.findBoundPreset
import com.gamepad.remote.input.GyroActivation
import com.gamepad.remote.input.GyroAimController
import com.gamepad.remote.input.GyroConfig
import com.gamepad.remote.input.GyroMath
import com.gamepad.remote.input.GyroOutput
import com.gamepad.remote.input.GyroTarget
import com.gamepad.remote.input.HapticFeedbackManager
import com.gamepad.remote.input.HapticType
import com.gamepad.remote.protocol.ButtonMask
import com.gamepad.remote.security.LicenseResult
import com.gamepad.remote.security.LicenseState
import com.gamepad.remote.security.LicenseStore
import com.gamepad.remote.security.TrustedHost
import com.gamepad.remote.security.TrustedHostStore
import com.gamepad.remote.service.ConnectionState
import com.gamepad.remote.service.ReconnectPolicy
import com.gamepad.remote.service.RemoteSessionService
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
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.isActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import javax.inject.Inject
import kotlin.math.roundToInt

@HiltViewModel
class MainViewModel @Inject constructor(
    @ApplicationContext private val context: Context,
    private val discoveryManager: HostDiscoveryManager,
    private val trustedHostStore: TrustedHostStore,
    private val licenseStore: LicenseStore,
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
    val licenseState: StateFlow<LicenseState> = licenseStore.state
    val connectionState: StateFlow<ConnectionState> = RemoteSessionService.state

    fun licenseServerUrl(): String = licenseStore.serverUrl

    fun activateLicense(rawKey: String, onResult: (LicenseResult) -> Unit = {}) {
        viewModelScope.launch(Dispatchers.IO) {
            val res = licenseStore.activate(rawKey)
            kotlinx.coroutines.withContext(Dispatchers.Main) { onResult(res) }
        }
    }

    fun refreshLicenseHeartbeat() {
        viewModelScope.launch(Dispatchers.IO) {
            heartbeatAndSendEntitlement()
        }
    }

    /**
     * Heartbeat, then present the refreshed lease to the connected host.
     * Sent explicitly because a refresh that only extends the lease may not
     * change [LicenseState], so the state collector would not fire.
     */
    private fun heartbeatAndSendEntitlement() {
        licenseStore.heartbeatAndReverify()
        sendEntitlementIfConnected()
    }

    private fun sendEntitlementIfConnected() {
        if (connectionState.value != ConnectionState.CONNECTED) return
        val pair = licenseStore.currentLease()
        if (pair != null) {
            sessionClient.sendEntitlement(pair.first, pair.second)
        } else {
            sessionClient.clearEntitlement()
        }
    }

    fun deactivateLicense() {
        viewModelScope.launch(Dispatchers.IO) {
            licenseStore.deactivate()
        }
    }
    val activeHostName: StateFlow<String?> = RemoteSessionService.activeHostName
    val transportStats: StateFlow<TransportStats> = latencyTracker.stats
    val updateState: StateFlow<UpdateState> = appUpdater.state

    fun currentBuildSha(): String = appUpdater.currentBuildSha()
    fun currentVersionName(): String = appUpdater.currentVersionName()
    fun checkForUpdates() {
        viewModelScope.launch { appUpdater.checkForUpdates() }
    }
    fun installUpdate(url: String) {
        viewModelScope.launch { appUpdater.downloadAndInstall(url) }
    }

    val macroEngine = MacroEngine(store = com.gamepad.remote.gamepad.SharedPrefsMacroStore(context))
    val physicalMapper = PhysicalControllerMapper()

    private val layoutPrefs = context.getSharedPreferences("gamepad_layout", Context.MODE_PRIVATE)
    private val _controllerProfile = MutableStateFlow(loadLayoutConfig())
    val controllerProfile: StateFlow<ControllerProfileConfig> = _controllerProfile.asStateFlow()

    // Last placements used per console type, so switching console/game layout
    // restores that layout's own edits instead of resetting to defaults (and
    // elements a layout lacks, e.g. sticks on GBA, survive a round trip).
    private val placementsByConsole: MutableMap<ConsoleLayoutType, List<ControlPlacement>> =
        loadPlacementsByConsole()

    private val _savedPresets = MutableStateFlow(loadPresetsList())
    val savedPresets: StateFlow<List<LayoutPreset>> = _savedPresets.asStateFlow()

    /** One-line result of the last preset save/import/export, shown in the preset controls. */
    private val _presetMessage = MutableStateFlow<String?>(null)
    val presetMessage: StateFlow<String?> = _presetMessage.asStateFlow()

    fun clearPresetMessage() {
        _presetMessage.value = null
    }

    // Written from the UI thread, the physical-controller callback and the
    // gyro sensor thread; read when composing each outbound gamepad state.
    @Volatile private var latestButtonsMask: Int = 0
    @Volatile private var latestLx: Short = 0
    @Volatile private var latestLy: Short = 0
    /** Physical right stick only; gyro deflection is added at send time. */
    @Volatile private var latestRx: Short = 0
    @Volatile private var latestRy: Short = 0
    @Volatile private var latestLt: Int = 0
    @Volatile private var latestRt: Int = 0

    // Gyro aiming (Phase 2). Runs only while connected and enabled; see
    // updateGyroRunning. Output arrives on the sensor thread.
    private val gyroController = GyroAimController(context) { output -> onGyroOutput(output) }
    /** False when the phone has neither a gyroscope nor a rotation-vector sensor. */
    val gyroAvailable: Boolean get() = gyroController.isAvailable
    /** True when gyro aiming runs on the rotation-vector fallback. */
    val gyroUsesRotationVectorFallback: Boolean get() = gyroController.usesRotationVectorFallback

    @Volatile private var gyroStickX: Float = 0f
    @Volatile private var gyroStickY: Float = 0f
    private val gyroSendLock = Any()
    private var lastSentGamepadState: GamepadState? = null
    private var lastGyroFlushMs: Long = 0L
    private var pendingMouseDx: Int = 0
    private var pendingMouseDy: Int = 0

    private val _activeGameProfile = MutableStateFlow<GameProfile?>(
        GameProfileCatalog.allProfiles.first() // Default: Universal / Standard (first catalog entry)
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

    private val tetherDiscovery = UsbTetherDiscovery(context)
    private val diagnosticsLog = DiagnosticsLog()

    private val _usbStatus = MutableStateFlow<UsbStatus>(UsbStatus.Idle)
    val usbStatus: StateFlow<UsbStatus> = _usbStatus.asStateFlow()

    // Last successful session, for auto-reconnect after a link drop.
    @Volatile private var lastSessionHost: DiscoveredHost? = null
    @Volatile private var lastSessionTrusted: TrustedHost? = null
    private var wifiReconnectJob: Job? = null
    private val reconnectMutex = Mutex()

    private var usbConnectJob: Job? = null
    private var usbReconnectJob: Job? = null
    private var lastUsbHost: DiscoveredHost? = null
    private var lastUsbTrusted: TrustedHost? = null
    private var lastProbeResults: List<ProbeResult> = emptyList()
    private var lastTetherInterface: String? = null

    private fun logUsb(message: String) = diagnosticsLog.add(message)

    init {
        sessionClient.localAppVersion = appUpdater.currentVersionName()
        // Method reference captures only the singleton store, so the client
        // can present the lease at session start without holding the ViewModel.
        sessionClient.entitlementProvider = licenseStore::currentLease
        sessionClient.onHostDisconnected = { reason ->
            viewModelScope.launch(Dispatchers.Main) {
                handleRemoteDisconnect(reason)
            }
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
                latestLt = state.leftTrigger
                latestRt = state.rightTrigger
                sendCombinedGamepad(force = true)
            }
        }
        // Gyro activation gate reads the live button mask per sensor sample.
        gyroController.activationHeld = {
            GyroMath.isActivationHeld(
                activation = settings.value.gyroActivation,
                mask = latestButtonsMask,
                zlMask = ButtonMask.ZL,
                zrMask = ButtonMask.ZR
            )
        }
        // Start/stop gyro with the session lifecycle and push tuning changes
        // (sliders included) into the processor as they happen.
        viewModelScope.launch {
            combine(settings, connectionState) { _, _ -> Unit }
                .collect { updateGyroRunning() }
        }
        trustedHostStore.storageError?.let { _connectionError.value = it }
        // The foreground service drives reconnect backoff on network loss;
        // it calls back here because the session client + last host live
        // in the ViewModel. Without this the service loop was a no-op.
        // Sync Pro status to overlay & connected host in real time (non-blocking:
        // Free users stay connected as non-pro; Pro unlock adapts both phone & host).
        viewModelScope.launch {
            licenseState.collect { st ->
                val accentOk = st.isActivated && st.payload?.hasAccentThemesFlag == true
                if (!accentOk && settings.value.remoteTheme.isAccent) {
                    settingsRepository.update { it.copy(remoteTheme = RemoteTheme.DEFAULT) }
                }
                if (!isGyroEntitled(st) && settings.value.gyroEnabled) {
                    settingsRepository.update { it.copy(gyroEnabled = false) }
                }
                updateGyroRunning()
                if (connectionState.value == ConnectionState.CONNECTED) {
                    sessionClient.sendVersionInfo()
                    sendEntitlementIfConnected()
                }
            }
        }
        viewModelScope.launch(Dispatchers.IO) {
            while (isActive) {
                val st = licenseStore.state.value
                if (st.isActivated && st.payload != null) {
                    licenseStore.listenRevokeStreamOnce(st.payload.licenseIdHex) {
                        isActive && licenseStore.state.value.isActivated
                    }
                    if (licenseStore.state.value.isActivated) {
                        heartbeatAndSendEntitlement()
                    }
                }
                delay(30_000L)
                if (licenseStore.state.value.isActivated) {
                    heartbeatAndSendEntitlement()
                }
            }
        }
        RemoteSessionService.reconnectHandler = { attemptReconnectOnce() }
        checkForUpdates()
    }

    override fun onCleared() {
        RemoteSessionService.reconnectHandler = null
        sessionClient.onHostDisconnected = null
        sessionClient.onHostVersionReceived = null
        gyroController.stop()
        super.onCleared()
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
            checkForUpdates()
        } else if (cmp > 0) {
            _peerVersionNotice.value = PeerVersionNotice(localVer, hostVer, localIsOlder = false)
        } else {
            _peerVersionNotice.value = null
        }
    }

    fun setConsoleLayout(type: ConsoleLayoutType) {
        val current = _controllerProfile.value
        val defaults = ControllerLayoutEngine.defaultPlacements(type)
        // Restore this console's own snapshot if it has one; otherwise carry
        // the user's placements for matching elements onto the new layout.
        // Never reset to defaults — that wiped user edits on every game switch.
        val placements = placementsByConsole[type]
            ?.let { ControllerLayoutEngine.mergePlacements(defaults, it) }
            ?: ControllerLayoutEngine.mergePlacements(defaults, current.placements)
        val next = current.copy(consoleType = type, placements = placements)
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
        placementsByConsole.remove(type)
        persistPlacementsByConsole()
        saveLayoutConfig(next)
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

    fun savePreset(rawName: String, rawGameTitle: String = "") {
        val name = rawName.trim().take(32).ifEmpty {
            "Preset ${_savedPresets.value.size + 1}"
        }
        val cfg = _controllerProfile.value
        val curSettings = settings.value
        // Blank game field keeps an existing same-name binding; delete the
        // preset and re-save to unbind.
        val existing = _savedPresets.value.firstOrNull { it.name.equals(name, ignoreCase = true) }
        val preset = LayoutPreset(
            name = name,
            consoleType = cfg.consoleType,
            leftHanded = cfg.leftHanded,
            mirrored = cfg.mirrored,
            deadZone = cfg.deadZone,
            stickSensitivity = curSettings.stickSensitivity,
            remoteTheme = curSettings.remoteTheme,
            placements = cfg.placements,
            gameTitle = rawGameTitle.trim().take(64).ifEmpty { existing?.gameTitle },
            macroSteps = macroEngine.getRecordedSteps()
        )
        val updated = _savedPresets.value.filterNot { it.name.equals(name, ignoreCase = true) } + preset
        _savedPresets.value = updated
        persistPresetsList(updated)
    }

    fun applyPreset(name: String) {
        val preset = _savedPresets.value.firstOrNull { it.name == name } ?: return
        applyPreset(preset)
    }

    private fun applyPreset(preset: LayoutPreset) {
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
        val effectiveTheme = if (
            preset.remoteTheme.isAccent &&
            licenseState.value.payload?.hasAccentThemesFlag != true
        ) {
            RemoteTheme.DEFAULT
        } else {
            preset.remoteTheme
        }
        settingsRepository.update {
            it.copy(
                stickSensitivity = preset.stickSensitivity,
                remoteTheme = effectiveTheme
            )
        }
        if (preset.macroSteps.isNotEmpty()) {
            macroEngine.setRecordedSteps(preset.macroSteps)
        }
    }

    /** Suggested export file name for [presetName], e.g. "gamepad-preset-my-layout.json". */
    fun presetExportFileName(presetName: String): String {
        val slug = presetName.lowercase()
            .replace(Regex("[^a-z0-9]+"), "-")
            .trim('-')
            .ifEmpty { "preset" }
        return "gamepad-preset-$slug.json"
    }

    /** Writes the named preset as a single JSON file to a SAF-picked [uri]. */
    fun exportPreset(presetName: String, uri: Uri) {
        val preset = _savedPresets.value.firstOrNull { it.name == presetName } ?: return
        viewModelScope.launch(Dispatchers.IO) {
            val result = runCatching {
                val stream = context.contentResolver.openOutputStream(uri, "wt")
                    ?: error("Could not open the chosen file for writing.")
                stream.use { it.write(PresetCodec.encode(preset).toByteArray(Charsets.UTF_8)) }
            }
            _presetMessage.value = result.fold(
                onSuccess = { "Exported preset \"${preset.name}\" as JSON." },
                onFailure = { "Export failed: ${it.message ?: "unknown error"}" }
            )
        }
    }

    /** Imports a preset JSON file from a SAF-picked [uri]; same-name presets are replaced. */
    fun importPreset(uri: Uri) {
        viewModelScope.launch(Dispatchers.IO) {
            val result = runCatching {
                val bytes = context.contentResolver.openInputStream(uri)?.use { stream ->
                    val baos = java.io.ByteArrayOutputStream()
                    val buf = ByteArray(8192)
                    var total = 0
                    while (true) {
                        val n = stream.read(buf)
                        if (n <= 0) break
                        total += n
                        if (total > MAX_PRESET_FILE_BYTES) {
                            error("That file is too large to be a preset (max ${MAX_PRESET_FILE_BYTES / 1024} KB).")
                        }
                        baos.write(buf, 0, n)
                    }
                    baos.toByteArray()
                } ?: error("Could not open the chosen file.")
                val text = runCatching {
                    Charsets.UTF_8.newDecoder()
                        .onMalformedInput(java.nio.charset.CodingErrorAction.REPORT)
                        .decode(java.nio.ByteBuffer.wrap(bytes)).toString()
                }.getOrElse { error("That file is not UTF-8 text, so it is not a preset file.") }
                PresetCodec.decode(text)
            }
            kotlinx.coroutines.withContext(Dispatchers.Main) {
                result.onSuccess { preset ->
                    val replaced = _savedPresets.value.any { it.name.equals(preset.name, ignoreCase = true) }
                    val updated = _savedPresets.value.filterNot {
                        it.name.equals(preset.name, ignoreCase = true)
                    } + preset
                    _savedPresets.value = updated
                    persistPresetsList(updated)
                    _presetMessage.value =
                        if (replaced) "Imported preset \"${preset.name}\" (replaced existing) — tap it to apply."
                        else "Imported preset \"${preset.name}\" — tap it to apply."
                }.onFailure { err ->
                    _presetMessage.value = "Import failed: ${err.message ?: "not a valid preset file."}"
                }
            }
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
        val bound = findBoundPreset(_savedPresets.value, title, detected)
        when {
            bound != null -> {
                applyPreset(bound)
                _presetMessage.value = "Applied preset \"${bound.name}\" bound to ${bound.gameTitle}."
            }
            detected != null -> setConsoleLayout(detected.consoleType)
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
        viewModelScope.launch {
            val res = sessionClient.pairWithPin(address, port, pin, hostName)
            finalizePairing(hostName, res, onResult)
        }
    }

    fun pairWithQrSecret(
        address: String,
        port: Int,
        secretHex: String,
        hostName: String,
        onResult: (Result<TrustedHost>) -> Unit
    ) {
        viewModelScope.launch {
            val res = sessionClient.pairWithQrSecret(address, port, secretHex, hostName)
            finalizePairing(hostName, res, onResult)
        }
    }

    /**
     * Pair from a scanned QR. Codes without host= used to silently pop
     * back to Home; now match against discovered hosts (starting discovery
     * if needed) and only fail with an explanation when no unambiguous
     * host answers. Pairing secrets are attempt-limited, so ambiguous
     * matches are never guessed (see QrHostMatcher).
     */
    fun pairWithQr(qr: QrPairingPayload, onResult: (Result<TrustedHost>) -> Unit) {
        val hostIp = qr.host
        if (!hostIp.isNullOrBlank()) {
            pairWithQrSecret(hostIp, qr.port, qr.secretHex, qr.name, onResult)
            return
        }
        viewModelScope.launch {
            _connectionError.value = null
            startDiscovery()
            val match = withTimeoutOrNull(QR_HOST_SEARCH_MS) {
                var found = QrHostMatcher.match(qr.name, hosts.value)
                while (found == null && isActive) {
                    delay(500L)
                    found = QrHostMatcher.match(qr.name, hosts.value)
                }
                found
            }
            stopDiscovery()
            if (match == null) {
                val message = "This QR code has no host address and no matching " +
                    "computer was found on your Wi-Fi. Open GamePad Host on your " +
                    "computer, then scan again or pick it from the list on Home."
                _connectionError.value = message
                onResult(Result.failure(IllegalStateException(message)))
                return@launch
            }
            val port = if (qr.port != ProtocolConstants.DEFAULT_HOST_PORT) qr.port else match.port
            pairWithQrSecret(match.address, port, qr.secretHex, qr.name, onResult)
        }
    }

    private fun finalizePairing(
        hostName: String,
        res: Result<TrustedHost>,
        onResult: (Result<TrustedHost>) -> Unit
    ) {
        val checked = res.mapCatching { trusted ->
            trustedHostStore.saveTrustedHost(trusted)
            _trustedHosts.value = trustedHostStore.getTrustedHosts()
            trusted
        }.onSuccess { trusted ->
            val usbHost = lastUsbHost
            if (usbHost != null && trusted.address == usbHost.address) {
                lastUsbTrusted = trusted
                sessionClient.setActiveTransportHint(usbHost.transport)
                latencyTracker.setActiveTransport(usbHost.transport)
                _usbStatus.value = UsbStatus.Connected(
                    usbHost.transport,
                    "Paired and connected over USB to ${usbHost.address}"
                )
                logUsb("USB pairing completed via ${usbHost.transport} ${usbHost.address}")
            }
            lastSessionHost = DiscoveredHost(
                id = trusted.id,
                name = trusted.name.ifBlank { hostName },
                address = trusted.address,
                port = trusted.port,
                transport = if (usbHost != null && trusted.address == usbHost.address) usbHost.transport else TransportType.WIFI
            )
            lastSessionTrusted = trusted
            latencyTracker.setHostAlive(true)
            startForegroundSessionService(trusted.name.ifBlank { hostName })
        }.onFailure { err ->
            sessionClient.stopSession(sendNotice = false)
            _connectionError.value = err.message ?: "Pairing failed"
        }
        onResult(checked)
    }

    /**
     * Zero-ADB USB first: detect the tethering interface, probe its subnet for
     * the host, and connect over the cable network. Falls back to the legacy
     * ADB loopback tunnel when no tether host answers.
     */
    fun connectViaUsb(
        onConnected: () -> Unit,
        onNeedPairing: (DiscoveredHost) -> Unit
    ) {
        _connectionError.value = null
        usbReconnectJob?.cancel()
        usbConnectJob?.cancel()
        usbConnectJob = viewModelScope.launch {
            _usbStatus.value = UsbStatus.Searching("Looking for USB tethering…")
            logUsb("Connect via USB tapped")
            val tether = runCatching {
                tetherDiscovery.discover(log = ::logUsb)
            }.onFailure { logUsb("Tether discovery failed: ${it.javaClass.simpleName}: ${it.message}") }
                .getOrNull()
            if (!isActive) return@launch
            lastProbeResults = tether?.probes ?: emptyList()
            lastTetherInterface = tether?.interfaceInfo?.let {
                "${it.name} ${it.address}/${it.prefixLength} gateway=${it.gateway ?: "none"}"
            }
            val trustedList = trustedHostStore.getTrustedHosts()
            val tetherHost = tether?.host
            if (tetherHost != null) {
                _usbStatus.value = UsbStatus.HostFound(tetherHost.address)
                logUsb("USB tether host found at ${tetherHost.address}:${tetherHost.port}")
                connectUsbHost(tetherHost, trustedList, onConnected, onNeedPairing)
                return@launch
            }
            _usbStatus.value = UsbStatus.Searching(
                if (tether?.interfaceInfo == null) {
                    "USB tethering not detected — trying USB debugging (ADB) tunnel…"
                } else {
                    "No host answered over USB tethering — trying USB debugging (ADB) tunnel…"
                }
            )
            logUsb("Falling back to ADB loopback tunnel")
            val adbHost = DiscoveredHost(
                id = "usb:127.0.0.1:${ProtocolConstants.DEFAULT_HOST_PORT}",
                name = "USB Host",
                address = "127.0.0.1",
                port = ProtocolConstants.DEFAULT_HOST_PORT,
                transport = TransportType.USB_ADB
            )
            connectUsbHost(adbHost, trustedList, onConnected, onNeedPairing)
        }
    }

    private suspend fun connectUsbHost(
        host: DiscoveredHost,
        trustedList: List<TrustedHost>,
        onConnected: () -> Unit,
        onNeedPairing: (DiscoveredHost) -> Unit
    ) {
        lastUsbHost = host
        if (trustedList.isEmpty()) {
            _usbStatus.value = UsbStatus.PairingNeeded(
                "Pair first — this phone is not paired with any computer yet."
            )
            logUsb("No trusted hosts; routing to pairing for ${host.address}:${host.port} (${host.transport})")
            onNeedPairing(host)
            return
        }
        latencyTracker.setActiveTransport(host.transport)
        RemoteSessionService.markConnecting(host.name)
        var lastErr: Throwable? = null
        for (trusted in trustedList) {
            val res = sessionClient.reconnectAndStartSession(host, trusted)
            if (res.isSuccess) {
                onUsbConnected(host, trusted)
                onConnected()
                return
            }
            lastErr = res.exceptionOrNull()
            val kind = UsbErrorClassifier.classify(lastErr)
            logUsb("USB connect to ${host.address} as ${trusted.name} failed [$kind]: ${lastErr?.message}")
            if (UsbErrorClassifier.isNetworkFailure(kind)) break
        }
        RemoteSessionService.markDisconnected()
        val kind = UsbErrorClassifier.classify(lastErr)
        val detail = UsbErrorClassifier.describe(lastErr, kind, host.transport)
        if (UsbErrorClassifier.needsPairing(kind)) {
            _usbStatus.value = UsbStatus.PairingNeeded(detail)
            onNeedPairing(host)
        } else {
            _usbStatus.value = UsbStatus.Error(kind, detail, UsbErrorClassifier.fixHint(kind, host.transport))
            _connectionError.value = detail
        }
    }

    private fun onUsbConnected(host: DiscoveredHost, trusted: TrustedHost) {
        lastUsbHost = host
        lastUsbTrusted = trusted
        lastSessionHost = host
        lastSessionTrusted = trusted
        latencyTracker.setHostAlive(true)
        latencyTracker.setActiveTransport(host.transport)
        _connectionError.value = null
        _usbStatus.value = UsbStatus.Connected(
            host.transport,
            when (host.transport) {
                TransportType.USB_TETHER -> "Connected over USB tethering to ${host.address}"
                TransportType.USB_ADB -> "Connected over USB (ADB tunnel)"
                TransportType.WIFI -> "Connected"
            }
        )
        logUsb("USB connected via ${host.transport} to ${host.address}:${host.port}")
        startForegroundSessionService("${trusted.name} (USB)")
    }

    /**
     * After a USB session drops, retry every 2 s for up to 30 s. Tether
     * sessions rediscover from scratch each attempt, so a replugged cable with
     * a new interface address is picked up instead of reusing the stale one.
     */
    private fun startUsbReconnect(previousHost: DiscoveredHost) {
        if (usbReconnectJob?.isActive == true) return
        sessionClient.stopSession(sendNotice = false)
        RemoteSessionService.markReconnecting(previousHost.name)
        _connectionError.value = null
        usbReconnectJob = viewModelScope.launch {
            val deadlineMs = System.currentTimeMillis() + USB_RECONNECT_WINDOW_MS
            var attempt = 0
            while (isActive && System.currentTimeMillis() < deadlineMs) {
                attempt++
                val secondsLeft = ((deadlineMs - System.currentTimeMillis()) / 1000L)
                    .toInt().coerceAtLeast(0)
                _usbStatus.value = UsbStatus.Reconnecting(attempt, secondsLeft)
                val host = rediscoverUsbHost(previousHost)
                if (host != null) {
                    val trustedList = listOfNotNull(lastUsbTrusted) +
                        trustedHostStore.getTrustedHosts().filter { it.id != lastUsbTrusted?.id }
                    for (trusted in trustedList) {
                        val res = sessionClient.reconnectAndStartSession(host, trusted)
                        if (res.isSuccess) {
                            logUsb("USB reconnected on attempt $attempt via ${host.transport} ${host.address}")
                            onUsbConnected(host, trusted)
                            return@launch
                        }
                        val err = res.exceptionOrNull()
                        logUsb(
                            "USB reconnect attempt $attempt failed " +
                                "[${UsbErrorClassifier.classify(err)}]: ${err?.message}"
                        )
                        if (UsbErrorClassifier.isNetworkFailure(UsbErrorClassifier.classify(err))) break
                    }
                } else {
                    logUsb("USB reconnect attempt $attempt: tether host not found yet")
                }
                delay(USB_RECONNECT_INTERVAL_MS)
            }
            if (!isActive) return@launch
            sessionClient.stopSession(sendNotice = false)
            RemoteSessionService.markDisconnected()
            runCatching { context.stopService(Intent(context, RemoteSessionService::class.java)) }
            val detail = "USB connection closed — could not reconnect within 30 seconds."
            _usbStatus.value = UsbStatus.Error(
                UsbErrorKind.UNREACHABLE,
                detail,
                UsbErrorClassifier.fixHint(UsbErrorKind.UNREACHABLE, previousHost.transport)
            )
            _connectionError.value = detail
            logUsb("USB reconnect gave up after 30s")
            lastUsbHost = null
            lastUsbTrusted = null
        }
    }

    private suspend fun rediscoverUsbHost(previousHost: DiscoveredHost): DiscoveredHost? {
        if (previousHost.transport != TransportType.USB_TETHER) return previousHost
        val tether = runCatching { tetherDiscovery.discover(log = ::logUsb) }.getOrNull()
        lastProbeResults = tether?.probes ?: lastProbeResults
        lastTetherInterface = tether?.interfaceInfo?.let {
            "${it.name} ${it.address}/${it.prefixLength} gateway=${it.gateway ?: "none"}"
        } ?: lastTetherInterface
        return tether?.host
    }

    /** Writes the diagnostics report to app storage and opens the share sheet. */
    fun shareUsbDiagnostics() {
        val report = UsbDiagnosticsReport.build(
            generatedAt = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date()),
            appVersion = appUpdater.currentVersionName(),
            interfaces = tetherDiscovery.listInterfaceSummaries() +
                listOf("Last tether interface: ${lastTetherInterface ?: "none detected"}"),
            usbStatus = _usbStatus.value.message.ifBlank { "Idle" },
            chosenTransport = (lastUsbHost?.transport ?: transportStats.value.activeTransport).name,
            probeResults = lastProbeResults.map { probe ->
                "${probe.address}:${probe.port} " +
                    if (probe.reachable) "reachable" else "no answer (${probe.error ?: "timeout"})"
            },
            logEntries = diagnosticsLog.entries()
        )
        runCatching {
            File(context.filesDir, "gamepad-usb-diagnostics.txt").writeText(report)
        }.onFailure { logUsb("Diagnostics file write failed: ${it.message}") }
        val sendIntent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_SUBJECT, "GamePad USB diagnostics")
            putExtra(Intent.EXTRA_TEXT, report)
        }
        runCatching {
            context.startActivity(
                Intent.createChooser(sendIntent, "Share USB diagnostics")
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        }.onFailure { _connectionError.value = "Could not open share sheet: ${it.message}" }
    }

    fun connectToHost(host: DiscoveredHost) {
        _connectionError.value = null
        usbConnectJob?.cancel()
        usbReconnectJob?.cancel()
        if (host.transport == TransportType.WIFI) {
            lastUsbHost = null
            lastUsbTrusted = null
            _usbStatus.value = UsbStatus.Idle
        }
        wifiReconnectJob?.cancel()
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
                    lastSessionHost = host
                    lastSessionTrusted = trusted
                    latencyTracker.setHostAlive(true)
                    startForegroundSessionService(host.name)
                }
                .onFailure { err ->
                    RemoteSessionService.markDisconnected()
                    _connectionError.value = err.message ?: "Could not reconnect to ${host.name}"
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
        sendCombinedGamepad(force = true)
    }

    /**
     * Sends the current gamepad state with gyro deflection added to the
     * physical right stick (clamped to full deflection). UI/physical sends
     * pass [force] = true and always go out, as before; gyro-driven sends
     * pass false and are deduped against the last state actually sent, so a
     * still phone does not flood the session at sensor rate.
     */
    private fun sendCombinedGamepad(force: Boolean) {
        synchronized(gyroSendLock) {
            val rx = ((latestRx / 32767f + gyroStickX).coerceIn(-1f, 1f) * 32767f)
                .roundToInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
            val ry = ((latestRy / 32767f + gyroStickY).coerceIn(-1f, 1f) * 32767f)
                .roundToInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
            val state = GamepadState(
                buttons = latestButtonsMask,
                leftStickX = latestLx,
                leftStickY = latestLy,
                rightStickX = rx,
                rightStickY = ry,
                leftTrigger = latestLt,
                rightTrigger = latestRt
            )
            if (!force && state == lastSentGamepadState) return
            lastSentGamepadState = state
            sessionClient.sendGamepad(state)
        }
    }

    private fun isGyroEntitled(st: LicenseState = licenseState.value): Boolean =
        st.isActivated && st.payload != null

    /** Starts gyro only while connected + Pro-licensed + enabled; stops and zeroes it otherwise. */
    private fun updateGyroRunning() {
        val s = settings.value
        gyroController.updateConfig(s.toGyroConfig())
        if (s.gyroEnabled && isGyroEntitled() && connectionState.value == ConnectionState.CONNECTED) {
            if (!gyroController.isRunning && gyroController.start()) {
                // Forget the dedupe baseline so the first gyro state of the
                // session is sent even if it matches the pre-connect one.
                synchronized(gyroSendLock) { lastSentGamepadState = null }
            }
        } else if (gyroController.isRunning) {
            gyroController.stop()
            clearGyroOutput()
        }
    }

    /** Zeroes gyro contribution and, if connected, sends the corrected state. */
    private fun clearGyroOutput() {
        gyroStickX = 0f
        gyroStickY = 0f
        synchronized(gyroSendLock) {
            pendingMouseDx = 0
            pendingMouseDy = 0
        }
        if (connectionState.value == ConnectionState.CONNECTED) {
            sendCombinedGamepad(force = false)
        }
    }

    /**
     * Gyro sample sink (sensor thread). Stick deflection is stored for the
     * combined send; mouse deltas accumulate so none are lost to the flush
     * cap. Sends are capped at ~125 Hz and deduped — sensor rate at
     * SENSOR_DELAY_FASTEST can be several hundred Hz.
     */
    private fun adaptiveGyroFlushIntervalMs(): Long {
        val pm = getApplication<Application>().getSystemService(android.content.Context.POWER_SERVICE) as? android.os.PowerManager
        val thermalHot = android.os.Build.VERSION.SDK_INT >= 29 &&
            (pm?.currentThermalStatus ?: 0) >= android.os.PowerManager.THERMAL_STATUS_MODERATE
        if (thermalHot || pm?.isPowerSaveMode == true) return 24L
        val rtt = sessionClient.stats.value.wifiRttMs
        return if (rtt in 0.1f..12f) 8L else GYRO_FLUSH_INTERVAL_MS
    }

    private fun onGyroOutput(output: GyroOutput) {
        if (connectionState.value != ConnectionState.CONNECTED) return
        gyroStickX = output.stickX
        gyroStickY = output.stickY
        val nowMs = System.nanoTime() / 1_000_000L
        synchronized(gyroSendLock) {
            pendingMouseDx += output.mouseDx
            pendingMouseDy += output.mouseDy
            if (nowMs - lastGyroFlushMs < adaptiveGyroFlushIntervalMs()) return
            lastGyroFlushMs = nowMs
            val dx = pendingMouseDx
            val dy = pendingMouseDy
            pendingMouseDx = 0
            pendingMouseDy = 0
            if (dx != 0 || dy != 0) {
                sendMouseMove(
                    dx.coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort(),
                    dy.coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
                )
            }
        }
        sendCombinedGamepad(force = false)
    }

    /** Zeroes gyro drift against the current rate; hold the phone still. */
    fun recenterGyro() {
        if (!isGyroEntitled()) return
        gyroController.recenter()
        clearGyroOutput()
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
        sendCombinedGamepad(force = true)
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

    fun attemptAutoReconnect() {
        if (!settings.value.autoReconnect || connectionState.value != ConnectionState.DISCONNECTED) return
        val trusted = _trustedHosts.value
        val match = hosts.value.firstOrNull { d ->
            trusted.any { t -> t.address == d.address && (d.port <= 0 || t.port == d.port) }
        } ?: return
        connectToHost(match)
    }

    /**
     * One reconnect attempt against the last session host. Called by the
     * service backoff loop (network loss) and by the fallback loop below.
     * Serialized so overlapping triggers cannot double-connect.
     */
    private suspend fun attemptReconnectOnce(): Boolean {
        if (connectionState.value == ConnectionState.CONNECTED) return true
        val host = lastSessionHost
        val trusted = lastSessionTrusted
        if (!settings.value.autoReconnect || host == null || trusted == null) {
            // Nothing to reconnect to: end the service loop now instead of
            // sitting in RECONNECTING for the whole backoff schedule.
            RemoteSessionService.markDisconnected()
            latencyTracker.setHostAlive(false)
            runCatching { context.stopService(Intent(context, RemoteSessionService::class.java)) }
            return false
        }
        if (!reconnectMutex.tryLock()) return false
        return try {
            sessionClient.stopSession(sendNotice = false)
            val res = sessionClient.reconnectAndStartSession(host, trusted)
            if (res.isSuccess) {
                latencyTracker.setActiveTransport(host.transport)
                latencyTracker.setHostAlive(true)
                _connectionError.value = null
                startForegroundSessionService(host.name)
                true
            } else {
                logUsb("Reconnect attempt failed: ${res.exceptionOrNull()?.message}")
                false
            }
        } finally {
            reconnectMutex.unlock()
        }
    }

    /** Fallback backoff loop when the foreground service is not running. */
    private fun startWifiReconnect() {
        if (wifiReconnectJob?.isActive == true) return
        val host = lastSessionHost ?: return
        RemoteSessionService.markReconnecting(host.name)
        wifiReconnectJob = viewModelScope.launch {
            var attempt = 0
            while (isActive && connectionState.value == ConnectionState.RECONNECTING) {
                attempt++
                if (!ReconnectPolicy.shouldRetry(attempt)) break
                delay(ReconnectPolicy.delayForAttempt(attempt))
                if (attemptReconnectOnce()) return@launch
            }
            if (isActive && connectionState.value == ConnectionState.RECONNECTING) {
                RemoteSessionService.markDisconnected()
                latencyTracker.setHostAlive(false)
                _connectionError.value =
                    "Connection to ${host.name} lost — could not reconnect."
            }
        }
    }

    private fun handleRemoteDisconnect(reason: String) {
        logUsb("Session disconnected: $reason")
        latencyTracker.setHostAlive(false)
        val usbHost = lastUsbHost
        if (reason == "USB connection closed" && usbHost != null) {
            _peerVersionNotice.value = null
            if (settings.value.autoReconnect) {
                startUsbReconnect(usbHost)
                return
            }
            _usbStatus.value = UsbStatus.Error(
                UsbErrorKind.UNREACHABLE,
                reason,
                UsbErrorClassifier.fixHint(UsbErrorKind.UNREACHABLE, usbHost.transport)
            )
            lastUsbHost = null
            lastUsbTrusted = null
        }
        // Wi-Fi/Ethernet session drop: actually try to reconnect (service
        // backoff loop, or the ViewModel fallback if it is not running)
        // instead of dropping straight to DISCONNECTED.
        val lastHost = lastSessionHost
        if (settings.value.autoReconnect && lastHost != null &&
            lastHost.transport == TransportType.WIFI && lastSessionTrusted != null
        ) {
            _peerVersionNotice.value = null
            _connectionError.value = null
            RemoteSessionService.markReconnecting(lastHost.name)
            if (!RemoteSessionService.requestReconnect()) startWifiReconnect()
            return
        }
        RemoteSessionService.markDisconnected()
        _peerVersionNotice.value = null
        runCatching { context.stopService(Intent(context, RemoteSessionService::class.java)) }
        _connectionError.value = reason
    }

    fun disconnect() {
        usbConnectJob?.cancel()
        usbReconnectJob?.cancel()
        wifiReconnectJob?.cancel()
        lastSessionHost = null
        lastSessionTrusted = null
        latencyTracker.setHostAlive(false)
        lastUsbHost = null
        lastUsbTrusted = null
        _usbStatus.value = UsbStatus.Idle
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
    fun setAutoReconnect(value: Boolean) {
        trustedHostStore.autoReconnect = value
        settingsRepository.update { it.copy(autoReconnect = value) }
    }
    fun setDynamicColor(value: Boolean) = settingsRepository.update { it.copy(dynamicColor = value) }
    fun setRemoteTheme(theme: RemoteTheme) {
        if (theme.isAccent && licenseState.value.payload?.hasAccentThemesFlag != true) return
        settingsRepository.update { it.copy(remoteTheme = theme) }
    }
    fun setStickDeadzone(value: Float) = settingsRepository.update { it.copy(stickDeadzone = value.coerceIn(0f, 0.35f)) }
    fun setStickSensitivity(value: Float) = settingsRepository.update { it.copy(stickSensitivity = value.coerceIn(0.5f, 2.0f)) }
    fun setGyroEnabled(value: Boolean) {
        if (value && !isGyroEntitled()) return
        settingsRepository.update { it.copy(gyroEnabled = value) }
    }
    fun setGyroSensitivity(value: Float) = settingsRepository.update { it.copy(gyroSensitivity = value.coerceIn(0.2f, 3.0f)) }
    fun setGyroDeadzone(value: Float) = settingsRepository.update { it.copy(gyroDeadzone = value.coerceIn(0f, 0.15f)) }
    fun setGyroSmoothing(value: Float) = settingsRepository.update { it.copy(gyroSmoothing = value.coerceIn(0f, 0.9f)) }
    fun setGyroInvertX(value: Boolean) = settingsRepository.update { it.copy(gyroInvertX = value) }
    fun setGyroInvertY(value: Boolean) = settingsRepository.update { it.copy(gyroInvertY = value) }
    fun setGyroActivation(value: GyroActivation) = settingsRepository.update { it.copy(gyroActivation = value) }
    fun setGyroTarget(value: GyroTarget) = settingsRepository.update { it.copy(gyroTarget = value) }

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
        placementsByConsole[cfg.consoleType] = cfg.placements
        persistPlacementsByConsole()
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
        return ControllerLayoutEngine.mergePlacements(defaults, map.values.toList())
    }

    private fun loadPlacementsByConsole(): MutableMap<ConsoleLayoutType, List<ControlPlacement>> {
        val raw = layoutPrefs.getString("placements_by_console", null) ?: return mutableMapOf()
        return runCatching {
            val obj = JSONObject(raw)
            val map = mutableMapOf<ConsoleLayoutType, List<ControlPlacement>>()
            for (type in ConsoleLayoutType.entries) {
                val arr = obj.optJSONArray(type.name) ?: continue
                map[type] = decodePlacements(arr, type)
            }
            map
        }.getOrDefault(mutableMapOf())
    }

    private fun persistPlacementsByConsole() {
        val obj = JSONObject()
        placementsByConsole.forEach { (type, placements) ->
            obj.put(type.name, encodePlacements(placements))
        }
        layoutPrefs.edit().putString("placements_by_console", obj.toString()).apply()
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
                    // Migrates the pre-rename default skin to EMERALD;
                    // unknown names fall back to the default.
                    val theme = RemoteTheme.fromStoredName(
                        obj.optString("remoteTheme").ifEmpty { null }
                    )
                    add(
                        LayoutPreset(
                            name = name,
                            consoleType = console,
                            leftHanded = obj.optBoolean("leftHanded", false),
                            mirrored = obj.optBoolean("mirrored", false),
                            deadZone = obj.optDouble("deadZone", 0.15).toFloat(),
                            stickSensitivity = obj.optDouble("stickSensitivity", 1.0).toFloat(),
                            remoteTheme = theme,
                            placements = decodePlacements(obj.optJSONArray("placements"), console),
                            gameTitle = obj.optString("gameTitle").trim().ifEmpty { null },
                            macroSteps = decodeMacroSteps(obj.optJSONArray("macroSteps"))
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
                    p.gameTitle?.let { put("gameTitle", it) }
                    if (p.macroSteps.isNotEmpty()) {
                        put("macroSteps", JSONArray().apply {
                            p.macroSteps.forEach { step ->
                                put(JSONObject().apply {
                                    put("buttonMask", step.buttonMask)
                                    put("durationMs", step.durationMs)
                                })
                            }
                        })
                    }
                }
            )
        }
        layoutPrefs.edit().putString("saved_presets_json", arr.toString()).apply()
    }

    private fun decodeMacroSteps(arr: JSONArray?): List<MacroStep> {
        if (arr == null) return emptyList()
        return buildList {
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val mask = obj.optInt("buttonMask", -1)
                if (mask < 0) continue
                add(MacroStep(mask, obj.optLong("durationMs", 60L).coerceIn(16L, 60_000L)))
            }
        }
    }

    private companion object {
        const val MAX_PRESET_FILE_BYTES = 256 * 1024
        const val USB_RECONNECT_INTERVAL_MS = 2_000L
        const val USB_RECONNECT_WINDOW_MS = 30_000L
        /** How long a host-less QR waits for discovery to find its host. */
        const val QR_HOST_SEARCH_MS = 8_000L

        /** Gyro-driven send cap: ~125 Hz, well above stick/mouse feel needs. */
        const val GYRO_FLUSH_INTERVAL_MS = 8L
    }
}

private fun AppSettings.toGyroConfig(): GyroConfig = GyroConfig(
    sensitivity = gyroSensitivity,
    deadzoneRadPerSec = gyroDeadzone,
    smoothing = gyroSmoothing,
    invertX = gyroInvertX,
    invertY = gyroInvertY,
    activation = gyroActivation,
    target = gyroTarget
)

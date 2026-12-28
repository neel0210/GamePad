package com.gamepad.remote.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

enum class ConnectionState {
    DISCONNECTED, CONNECTING, CONNECTED, RECONNECTING
}

/**
 * Pure auto-reconnect backoff policy (unit-tested): 1s, 2s, 4s, 8s, then
 * capped at 16s, for at most [MAX_ATTEMPTS] attempts (~2 minutes total)
 * before giving up and reporting DISCONNECTED.
 */
object ReconnectPolicy {
    const val MAX_ATTEMPTS = 10
    const val INITIAL_DELAY_MS = 1_000L
    const val MAX_DELAY_MS = 16_000L

    fun delayForAttempt(attempt: Int): Long {
        require(attempt >= 1) { "attempt is 1-based" }
        var delayMs = INITIAL_DELAY_MS
        repeat(attempt - 1) { delayMs = (delayMs * 2L).coerceAtMost(MAX_DELAY_MS) }
        return delayMs
    }

    fun shouldRetry(attempt: Int): Boolean = attempt in 1..MAX_ATTEMPTS
}

class RemoteSessionService : Service() {
    companion object {
        const val CHANNEL_ID = "gamepad_session"
        const val NOTIFICATION_ID = 1001
        const val ACTION_START = "com.gamepad.remote.START"
        const val ACTION_STOP = "com.gamepad.remote.STOP"
        const val EXTRA_HOST_NAME = "host_name"

        private val _state = MutableStateFlow(ConnectionState.DISCONNECTED)
        val state: StateFlow<ConnectionState> = _state.asStateFlow()

        private val _activeHostName = MutableStateFlow<String?>(null)
        val activeHostName: StateFlow<String?> = _activeHostName.asStateFlow()

        fun markConnecting(hostName: String) {
            _activeHostName.value = hostName
            _state.value = ConnectionState.CONNECTING
        }

        fun markReconnecting(hostName: String) {
            _activeHostName.value = hostName
            _state.value = ConnectionState.RECONNECTING
        }

        fun markDisconnected() {
            _state.value = ConnectionState.DISCONNECTED
            _activeHostName.value = null
        }

        /**
         * Callback seam into the session owner (MainViewModel), which holds
         * the last host/trusted-host and the RemoteSessionClient. The service
         * cannot reconnect on its own; it drives the backoff loop and calls
         * this once per attempt. Returns true when the session is back.
         * Registered by the ViewModel; null when no UI/session owner exists,
         * in which case the loop gives up immediately instead of spinning.
         */
        @Volatile
        var reconnectHandler: (suspend () -> Boolean)? = null

        @Volatile
        private var instance: RemoteSessionService? = null

        /**
         * Ask the running service to drive reconnect attempts (used when the
         * session drops for a non-network reason). False if not running.
         */
        fun requestReconnect(): Boolean {
            val svc = instance ?: return false
            svc.scheduleReconnectWithBackoff()
            return true
        }
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var reconnectJob: Job? = null
    private var connectivityManager: ConnectivityManager? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        createNotificationChannel()
        registerNetworkWatcher()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        when (intent.action) {
            ACTION_STOP -> {
                synchronized(this) { reconnectJob?.cancel(); reconnectJob = null }
                releaseLocks()
                _state.value = ConnectionState.DISCONNECTED
                _activeHostName.value = null
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
            else -> {
                synchronized(this) { reconnectJob?.cancel(); reconnectJob = null }
                val hostName = intent.getStringExtra(EXTRA_HOST_NAME) ?: "Host"
                _activeHostName.value = hostName
                _state.value = ConnectionState.CONNECTED
                acquireLocks()
                startForeground(NOTIFICATION_ID, buildNotification("Connected to $hostName (Wi-Fi)"))
            }
        }
        return START_NOT_STICKY
    }

    @Suppress("DEPRECATION")
    private fun acquireLocks() {
        if (wifiLock == null) {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                WifiManager.WIFI_MODE_FULL_LOW_LATENCY
            } else {
                WifiManager.WIFI_MODE_FULL_HIGH_PERF
            }
            wifiLock = wm?.createWifiLock(mode, "GamePad:LowLatencyWifi")?.apply {
                setReferenceCounted(false)
            }
        }
        runCatching { if (wifiLock?.isHeld == false) wifiLock?.acquire() }

        if (wakeLock == null) {
            val pm = applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
            wakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "GamePad:RemoteSession")?.apply {
                setReferenceCounted(false)
            }
        }
        runCatching { if (wakeLock?.isHeld == false) wakeLock?.acquire(4 * 60 * 60 * 1000L) }
    }

    private fun releaseLocks() {
        runCatching { if (wifiLock?.isHeld == true) wifiLock?.release() }
        runCatching { if (wakeLock?.isHeld == true) wakeLock?.release() }
    }

    private fun registerNetworkWatcher() {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        connectivityManager = cm
        // Wi-Fi plus Ethernet: USB tethering presents as TRANSPORT_ETHERNET,
        // so a cable replug must wake the reconnect loop too. Multiple
        // transport types in one request match any of them.
        val req = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
            .build()
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onLost(network: Network) {
                if (_state.value != ConnectionState.CONNECTED) return
                // Another usable link (e.g. tether still up while Wi-Fi
                // dropped) means the session may be unaffected.
                if (hasUsableLink(cm, exclude = network)) return
                scheduleReconnectWithBackoff()
            }

            override fun onAvailable(network: Network) {
                if (_state.value == ConnectionState.RECONNECTING) {
                    // Link is back: retry now instead of waiting out the
                    // current backoff delay. The handler decides whether
                    // the session actually recovered; only then do we
                    // return to CONNECTED (never assume it).
                    scheduleReconnectWithBackoff(immediateFirstAttempt = true)
                }
            }
        }
        networkCallback = cb
        runCatching { cm.registerNetworkCallback(req, cb) }
    }

    @Suppress("DEPRECATION")
    private fun hasUsableLink(cm: ConnectivityManager, exclude: Network? = null): Boolean =
        runCatching {
            cm.allNetworks.any { network ->
                if (network == exclude) return@any false
                val caps = cm.getNetworkCapabilities(network) ?: return@any false
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
            }
        }.getOrDefault(false)

    /**
     * Drives real reconnect attempts through [reconnectHandler] with
     * [ReconnectPolicy] backoff. On success restores CONNECTED; after the
     * policy is exhausted (or with no handler registered) reports
     * DISCONNECTED and stops the foreground service instead of looping
     * forever in RECONNECTING.
     */
    private fun scheduleReconnectWithBackoff(immediateFirstAttempt: Boolean = false) {
        reconnectJob?.cancel()
        _state.value = ConnectionState.RECONNECTING
        val hostName = _activeHostName.value ?: "Host"
        runCatching {
            val nm = getSystemService(NotificationManager::class.java)
            nm?.notify(NOTIFICATION_ID, buildNotification("Reconnecting to $hostName…"))
        }
        reconnectJob = scope.launch {
            var attempt = 0
            while (isActive && _state.value == ConnectionState.RECONNECTING) {
                attempt++
                if (!ReconnectPolicy.shouldRetry(attempt)) break
                if (!(immediateFirstAttempt && attempt == 1)) {
                    delay(ReconnectPolicy.delayForAttempt(attempt))
                }
                if (!isActive || _state.value != ConnectionState.RECONNECTING) return@launch
                val handler = reconnectHandler ?: break
                val recovered = runCatching { handler() }.getOrDefault(false)
                if (recovered) {
                    _state.value = ConnectionState.CONNECTED
                    runCatching {
                        val nm = getSystemService(NotificationManager::class.java)
                        nm?.notify(
                            NOTIFICATION_ID,
                            buildNotification("Connected to ${_activeHostName.value ?: hostName}")
                        )
                    }
                    return@launch
                }
            }
            if (isActive && _state.value == ConnectionState.RECONNECTING) {
                _state.value = ConnectionState.DISCONNECTED
                _activeHostName.value = null
                releaseLocks()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
    }

    private fun createNotificationChannel() {
        val nm = getSystemService(NotificationManager::class.java) ?: return
        val ch = NotificationChannel(
            CHANNEL_ID,
            "GamePad Remote Session",
            NotificationManager.IMPORTANCE_LOW
        )
        nm.createNotificationChannel(ch)
    }

    private fun buildNotification(text: String): Notification {
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(getString(com.gamepad.remote.R.string.app_name))
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_menu_compass)
            .setOngoing(true)
            .build()
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        reconnectJob?.cancel()
        releaseLocks()
        networkCallback?.let { cb -> runCatching { connectivityManager?.unregisterNetworkCallback(cb) } }
        scope.cancel()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}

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

        fun markDisconnected() {
            _state.value = ConnectionState.DISCONNECTED
            _activeHostName.value = null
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
                reconnectJob?.cancel()
                releaseLocks()
                _state.value = ConnectionState.DISCONNECTED
                _activeHostName.value = null
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
            else -> {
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
        val req = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .build()
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onLost(network: Network) {
                if (_state.value == ConnectionState.CONNECTED) {
                    scheduleReconnectWithBackoff()
                }
            }

            override fun onAvailable(network: Network) {
                if (_state.value == ConnectionState.RECONNECTING) {
                    reconnectJob?.cancel()
                }
            }
        }
        networkCallback = cb
        runCatching { cm.registerNetworkCallback(req, cb) }
    }

    private fun scheduleReconnectWithBackoff() {
        reconnectJob?.cancel()
        _state.value = ConnectionState.RECONNECTING
        reconnectJob = scope.launch {
            var delayMs = 1_000L
            while (isActive && _state.value == ConnectionState.RECONNECTING) {
                delay(delayMs)
                delayMs = (delayMs * 2L).coerceAtMost(16_000L)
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
            .setContentTitle("GamePad Remote")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_menu_compass)
            .setOngoing(true)
            .build()
    }

    override fun onDestroy() {
        releaseLocks()
        networkCallback?.let { cb -> runCatching { connectivityManager?.unregisterNetworkCallback(cb) } }
        scope.cancel()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}

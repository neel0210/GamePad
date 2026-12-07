package com.pokepad.remote.service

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
import android.os.IBinder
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
        const val CHANNEL_ID = "pokepad_session"
        const val NOTIFICATION_ID = 1001
        const val ACTION_START = "com.pokepad.remote.START"
        const val ACTION_STOP = "com.pokepad.remote.STOP"
        const val EXTRA_HOST_NAME = "host_name"

        private val _state = MutableStateFlow(ConnectionState.DISCONNECTED)
        val state: StateFlow<ConnectionState> = _state.asStateFlow()

        private val _activeHostName = MutableStateFlow<String?>(null)
        val activeHostName: StateFlow<String?> = _activeHostName.asStateFlow()
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var reconnectJob: Job? = null
    private var connectivityManager: ConnectivityManager? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
        registerNetworkWatcher()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                reconnectJob?.cancel()
                _state.value = ConnectionState.DISCONNECTED
                _activeHostName.value = null
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
            else -> {
                val hostName = intent?.getStringExtra(EXTRA_HOST_NAME) ?: "Mac Host"
                _activeHostName.value = hostName
                _state.value = ConnectionState.CONNECTED
                startForeground(NOTIFICATION_ID, buildNotification("Connected to $hostName"))
            }
        }
        return START_STICKY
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
                    _state.value = ConnectionState.CONNECTED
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
            "PokePad Remote Session",
            NotificationManager.IMPORTANCE_LOW
        )
        nm.createNotificationChannel(ch)
    }

    private fun buildNotification(text: String): Notification {
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("PokePad Remote")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setOngoing(true)
            .build()
    }

    override fun onDestroy() {
        networkCallback?.let { cb -> runCatching { connectivityManager?.unregisterNetworkCallback(cb) } }
        scope.cancel()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}

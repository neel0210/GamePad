package com.gamepad.remote.net

import com.gamepad.remote.discovery.TransportType
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import javax.inject.Inject
import javax.inject.Singleton

data class TransportStats(
    val activeTransport: TransportType = TransportType.WIFI,
    val wifiRttMs: Float = 0f,
    val usbRttMs: Float = 0f,
    val btRttMs: Float = 0f,
    // Zero until measured: no video stream exists yet, so claiming 60 fps /
    // 6 Mbps / etc. would be inventing numbers. fps is fed live from the
    // RemoteScreen Choreographer callback when the badge is enabled.
    val fps: Int = 0,
    val bitrateMbps: Float = 0f,
    val decodeTimeMs: Float = 0f,
    val inputLatencyMs: Float = 0f,
    val packetLossPct: Float = 0.0f,
    val hostAlive: Boolean = true
)

@Singleton
class TransportLatencyTracker @Inject constructor() {
    private val _stats = MutableStateFlow(TransportStats())
    val stats: StateFlow<TransportStats> = _stats.asStateFlow()

    fun setActiveTransport(type: TransportType) {
        _stats.update { it.copy(activeTransport = type, hostAlive = true) }
    }

    fun setHostAlive(alive: Boolean) {
        _stats.update { if (it.hostAlive != alive) it.copy(hostAlive = alive) else it }
    }

    fun recordRtt(type: TransportType, rttMs: Float) {
        _stats.update {
            when (type) {
                TransportType.WIFI -> it.copy(wifiRttMs = rttMs)
                TransportType.USB_TETHER, TransportType.USB_ADB -> it.copy(usbRttMs = rttMs)
            }
        }
    }

    fun updateLiveFps(fps: Int) {
        _stats.update { it.copy(fps = fps) }
    }

    fun updateVideoMetrics(fps: Int, bitrateMbps: Float, decodeTimeMs: Float, packetLossPct: Float) {
        _stats.update {
            it.copy(
                fps = fps,
                bitrateMbps = bitrateMbps,
                decodeTimeMs = decodeTimeMs,
                packetLossPct = packetLossPct
            )
        }
    }
}

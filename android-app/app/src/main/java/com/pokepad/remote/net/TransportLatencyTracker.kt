package com.pokepad.remote.net

import com.pokepad.remote.discovery.TransportType
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import javax.inject.Inject
import javax.inject.Singleton

data class TransportStats(
    val activeTransport: TransportType = TransportType.WIFI,
    val wifiRttMs: Float = 0f,
    val btRttMs: Float = 0f,
    val fps: Int = 60,
    val bitrateMbps: Float = 6.0f,
    val decodeTimeMs: Float = 4.2f,
    val inputLatencyMs: Float = 12.0f,
    val packetLossPct: Float = 0.0f,
    val hostAlive: Boolean = true
)

@Singleton
class TransportLatencyTracker @Inject constructor() {
    private val _stats = MutableStateFlow(TransportStats())
    val stats: StateFlow<TransportStats> = _stats.asStateFlow()

    fun setActiveTransport(type: TransportType) {
        _stats.value = _stats.value.copy(activeTransport = type, hostAlive = true)
    }

    fun setHostAlive(alive: Boolean) {
        if (_stats.value.hostAlive != alive) {
            _stats.value = _stats.value.copy(hostAlive = alive)
        }
    }

    fun recordRtt(type: TransportType, rttMs: Float) {
        _stats.value = when (type) {
            TransportType.WIFI -> _stats.value.copy(wifiRttMs = rttMs)
            TransportType.BLUETOOTH -> _stats.value.copy(btRttMs = rttMs)
        }
    }

    fun updateLiveFps(fps: Int) {
        _stats.value = _stats.value.copy(fps = fps)
    }

    fun updateVideoMetrics(fps: Int, bitrateMbps: Float, decodeTimeMs: Float, packetLossPct: Float) {
        _stats.value = _stats.value.copy(
            fps = fps,
            bitrateMbps = bitrateMbps,
            decodeTimeMs = decodeTimeMs,
            packetLossPct = packetLossPct
        )
    }
}

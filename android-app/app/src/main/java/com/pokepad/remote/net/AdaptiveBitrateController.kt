package com.pokepad.remote.net

data class StreamQualityTarget(
    val bitrateKbps: Int,
    val width: Int,
    val height: Int,
    val requestKeyframe: Boolean
)

/**
 * AIMD (Additive Increase, Multiplicative Decrease) controller for adaptive
 * video bitrate & resolution based on packet loss and RTT.
 */
class AdaptiveBitrateController(
    private val minBitrateKbps: Int = 2_000,
    private val maxBitrateKbps: Int = 20_000,
    initialBitrateKbps: Int = 6_000
) {
    private var currentBitrateKbps = initialBitrateKbps.coerceIn(minBitrateKbps, maxBitrateKbps)

    fun evaluate(packetLossPct: Float, rttMs: Float, prefer1080p: Boolean): StreamQualityTarget {
        val severeLoss = packetLossPct >= 3.0f || rttMs >= 60.0f
        val mildLoss = packetLossPct >= 1.0f || rttMs >= 35.0f

        var requestKeyframe = false
        currentBitrateKbps = when {
            severeLoss -> {
                requestKeyframe = true
                (currentBitrateKbps * 0.65f).toInt().coerceAtLeast(minBitrateKbps)
            }
            mildLoss -> {
                (currentBitrateKbps * 0.85f).toInt().coerceAtLeast(minBitrateKbps)
            }
            else -> {
                (currentBitrateKbps + 500).coerceAtMost(maxBitrateKbps)
            }
        }

        val use1080p = prefer1080p && currentBitrateKbps >= 8_000 && !severeLoss
        return StreamQualityTarget(
            bitrateKbps = currentBitrateKbps,
            width = if (use1080p) 1920 else 1280,
            height = if (use1080p) 1080 else 720,
            requestKeyframe = requestKeyframe
        )
    }
}

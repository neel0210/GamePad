package com.pokepad.remote.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AdaptiveBitrateControllerTest {

    @Test
    fun severeLoss_dropsBitrateDownscalesAndRequestsKeyframe() {
        val ctrl = AdaptiveBitrateController(initialBitrateKbps = 10_000)
        val target = ctrl.evaluate(packetLossPct = 5.0f, rttMs = 70.0f, prefer1080p = true)
        assertTrue(target.bitrateKbps < 10_000)
        assertTrue(target.requestKeyframe)
        assertEquals(1280, target.width)
        assertEquals(720, target.height)
    }

    @Test
    fun healthyLink_rampsUpTo1080pWhenPreferred() {
        val ctrl = AdaptiveBitrateController(initialBitrateKbps = 8_000)
        val target = ctrl.evaluate(packetLossPct = 0.0f, rttMs = 8.0f, prefer1080p = true)
        assertEquals(8_500, target.bitrateKbps)
        assertEquals(1920, target.width)
        assertEquals(1080, target.height)
    }
}

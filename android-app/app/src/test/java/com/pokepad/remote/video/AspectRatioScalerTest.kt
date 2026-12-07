package com.pokepad.remote.video

import org.junit.Assert.assertEquals
import org.junit.Test

class AspectRatioScalerTest {

    @Test
    fun integerScaling_scalesGbaCleanlyInside1080p() {
        val result = AspectRatioScaler.computeTargetSize(
            containerW = 1920,
            containerH = 1080,
            sourceW = 240,
            sourceH = 160,
            mode = ScalingMode.INTEGER
        )
        // floor(min(1920/240=8, 1080/160=6.75)) = 6x -> 1440x960
        assertEquals(ScaledRect(1440, 960), result)
    }

    @Test
    fun fitScaling_preservesGbAspectRatio() {
        val result = AspectRatioScaler.computeTargetSize(
            containerW = 1920,
            containerH = 1080,
            sourceW = 160,
            sourceH = 144,
            mode = ScalingMode.FIT
        )
        assertEquals(1200, result.width)
        assertEquals(1080, result.height)
    }
}

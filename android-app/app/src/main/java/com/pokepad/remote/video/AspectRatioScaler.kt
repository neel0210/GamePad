package com.pokepad.remote.video

import kotlin.math.floor
import kotlin.math.min

enum class ScalingMode(val label: String) {
    FIT("Fit (Aspect-Correct)"),
    INTEGER("Integer Pixel Scale"),
    STRETCH("Fill Screen")
}

enum class ConsoleAspectPreset(val label: String, val nativeW: Int, val nativeH: Int) {
    AUTO("Stream Native", 1280, 720),
    GB("GB / GBC (10:9)", 160, 144),
    GBA("GBA (3:2)", 240, 160),
    NDS_SINGLE("NDS Single (4:3)", 256, 192),
    NDS_DUAL("NDS Dual (2:3)", 256, 384)
}

data class ScaledRect(val width: Int, val height: Int)

object AspectRatioScaler {
    fun computeTargetSize(
        containerW: Int,
        containerH: Int,
        sourceW: Int,
        sourceH: Int,
        mode: ScalingMode
    ): ScaledRect {
        if (containerW <= 0 || containerH <= 0 || sourceW <= 0 || sourceH <= 0) {
            return ScaledRect(containerW.coerceAtLeast(1), containerH.coerceAtLeast(1))
        }
        return when (mode) {
            ScalingMode.STRETCH -> ScaledRect(containerW, containerH)
            ScalingMode.FIT -> {
                val scale = min(
                    containerW.toFloat() / sourceW.toFloat(),
                    containerH.toFloat() / sourceH.toFloat()
                )
                ScaledRect(
                    width = (sourceW * scale).toInt().coerceAtLeast(1),
                    height = (sourceH * scale).toInt().coerceAtLeast(1)
                )
            }
            ScalingMode.INTEGER -> {
                val maxScale = floor(
                    min(
                        containerW.toFloat() / sourceW.toFloat(),
                        containerH.toFloat() / sourceH.toFloat()
                    ).toDouble()
                ).toInt()
                if (maxScale >= 1) {
                    ScaledRect(sourceW * maxScale, sourceH * maxScale)
                } else {
                    // Fallback to FIT if container is smaller than 1x native resolution
                    computeTargetSize(containerW, containerH, sourceW, sourceH, ScalingMode.FIT)
                }
            }
        }
    }
}

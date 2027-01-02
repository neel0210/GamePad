package com.gamepad.remote.gamepad

import com.gamepad.remote.data.RemoteTheme

/**
 * Controller-skin palettes (2 free Noir/Alabaster + 10 Pro studio themes), as opaque ARGB values.
 * Pure Kotlin with no Compose/Android dependency so palette distinctness and contrast invariants
 * are JVM-unit-testable.
 */
data class OverlayPalette(
    val bgDeep: Long,
    val bgGlow: Long,
    val surface: Long,
    val elevated: Long,
    val border: Long,
    val accent: Long,
    val secondary: Long,
    val onSecondary: Long,
    val highlight: Long,
    val quaternary: Long,
    val textPrimary: Long,
    val textSecondary: Long,
    val textMuted: Long
)

fun paletteForTheme(theme: RemoteTheme): OverlayPalette = when (theme) {
    RemoteTheme.NOIR -> OverlayPalette(
        bgDeep = 0xFF0E0F12,
        bgGlow = 0xFF1C1F26,
        surface = 0xFF15171C,
        elevated = 0xFF1C1F26,
        border = 0xFF2A2D36,
        accent = 0xFFF1F3F9,
        secondary = 0xFFD99B26,
        onSecondary = 0xFF241A02,
        highlight = 0xFFE5484D,
        quaternary = 0xFF1C9C64,
        textPrimary = 0xFFF1F3F9,
        textSecondary = 0xFF9AA1B2,
        textMuted = 0xFF6F7685
    )
    RemoteTheme.ALABASTER -> OverlayPalette(
        bgDeep = 0xFFF8F9FA,
        bgGlow = 0xFFE9ECF2,
        surface = 0xFFFFFFFF,
        elevated = 0xFFF1F3F5,
        border = 0xFFDADEE6,
        accent = 0xFF111318,
        secondary = 0xFFD97706,
        onSecondary = 0xFFFFFFFF,
        highlight = 0xFFDC2626,
        quaternary = 0xFF059669,
        textPrimary = 0xFF111318,
        textSecondary = 0xFF4B5563,
        textMuted = 0xFF6B7280
    )
    RemoteTheme.OBSIDIAN -> OverlayPalette(
        bgDeep = 0xFF0B0C0E,
        bgGlow = 0xFF1E293B,
        surface = 0xFF121417,
        elevated = 0xFF191C21,
        border = 0xFF262A33,
        accent = 0xFF3B82F6,
        secondary = 0xFFF59E0B,
        onSecondary = 0xFF14161A,
        highlight = 0xFFEF4444,
        quaternary = 0xFF10B981,
        textPrimary = 0xFFF4F5F7,
        textSecondary = 0xFF9CA3AF,
        textMuted = 0xFF6B7280
    )
    RemoteTheme.JADE -> OverlayPalette(
        bgDeep = 0xFF07120D,
        bgGlow = 0xFF0E3B26,
        surface = 0xFF0E1F16,
        elevated = 0xFF16301F,
        border = 0xFF245C3D,
        accent = 0xFF10B981,
        secondary = 0xFFD9A62E,
        onSecondary = 0xFF241A02,
        highlight = 0xFFE5484D,
        quaternary = 0xFF34D399,
        textPrimary = 0xFFF2F7F0,
        textSecondary = 0xFFA7BFA9,
        textMuted = 0xFF6E8571
    )
    RemoteTheme.AMBER -> OverlayPalette(
        bgDeep = 0xFF141008,
        bgGlow = 0xFF3B2A0A,
        surface = 0xFF1E180D,
        elevated = 0xFF2B2213,
        border = 0xFF4A3B1E,
        accent = 0xFFF59E0B,
        secondary = 0xFF38BDF8,
        onSecondary = 0xFF082032,
        highlight = 0xFFEF4444,
        quaternary = 0xFF10B981,
        textPrimary = 0xFFFFFBEB,
        textSecondary = 0xFFD6C7A1,
        textMuted = 0xFF948563
    )
    RemoteTheme.COBALT -> OverlayPalette(
        bgDeep = 0xFF070D17,
        bgGlow = 0xFF102A4C,
        surface = 0xFF0D1726,
        elevated = 0xFF14243B,
        border = 0xFF233C61,
        accent = 0xFF38BDF8,
        secondary = 0xFFFBBF24,
        onSecondary = 0xFF261A02,
        highlight = 0xFFF87171,
        quaternary = 0xFF818CF8,
        textPrimary = 0xFFF0F9FF,
        textSecondary = 0xFFA2BDD4,
        textMuted = 0xFF698399
    )
    RemoteTheme.CRIMSON -> OverlayPalette(
        bgDeep = 0xFF12080A,
        bgGlow = 0xFF471019,
        surface = 0xFF1D0F12,
        elevated = 0xFF2E171C,
        border = 0xFF542832,
        accent = 0xFFE11D48,
        secondary = 0xFF67E8F9,
        onSecondary = 0xFF052429,
        highlight = 0xFFF59E0B,
        quaternary = 0xFFA78BFA,
        textPrimary = 0xFFFFF5F5,
        textSecondary = 0xFFD4ACAC,
        textMuted = 0xFF946E6E
    )
    RemoteTheme.VIOLET -> OverlayPalette(
        bgDeep = 0xFF100E1B,
        bgGlow = 0xFF2E2659,
        surface = 0xFF181529,
        elevated = 0xFF231F3B,
        border = 0xFF3A3461,
        accent = 0xFFA78BFA,
        secondary = 0xFFD99B26,
        onSecondary = 0xFF241A02,
        highlight = 0xFFE5484D,
        quaternary = 0xFF4CC38A,
        textPrimary = 0xFFF4F2FF,
        textSecondary = 0xFFB8B2D8,
        textMuted = 0xFF7B749E
    )
    RemoteTheme.TEAL -> OverlayPalette(
        bgDeep = 0xFF071114,
        bgGlow = 0xFF0C3640,
        surface = 0xFF0E1D22,
        elevated = 0xFF152B33,
        border = 0xFF224754,
        accent = 0xFF14B8A6,
        secondary = 0xFF7DD3FC,
        onSecondary = 0xFF06222E,
        highlight = 0xFFF43F5E,
        quaternary = 0xFFA78BFA,
        textPrimary = 0xFFEEF9FA,
        textSecondary = 0xFF9EC0C7,
        textMuted = 0xFF63858C
    )
    RemoteTheme.COPPER -> OverlayPalette(
        bgDeep = 0xFF150C08,
        bgGlow = 0xFF452011,
        surface = 0xFF21130D,
        elevated = 0xFF301C14,
        border = 0xFF543224,
        accent = 0xFFEA580C,
        secondary = 0xFF2EC4B6,
        onSecondary = 0xFF04221F,
        highlight = 0xFFEF4444,
        quaternary = 0xFFFACC15,
        textPrimary = 0xFFFFF3ED,
        textSecondary = 0xFFD4B2A5,
        textMuted = 0xFF967568
    )
    RemoteTheme.ROSE -> OverlayPalette(
        bgDeep = 0xFF160B13,
        bgGlow = 0xFF471838,
        surface = 0xFF22121D,
        elevated = 0xFF331B2C,
        border = 0xFF572D4B,
        accent = 0xFFF472B6,
        secondary = 0xFF7DD3FC,
        onSecondary = 0xFF072330,
        highlight = 0xFFFB7185,
        quaternary = 0xFFDDD6FE,
        textPrimary = 0xFFFFF1F7,
        textSecondary = 0xFFD9AEC4,
        textMuted = 0xFF9C7288
    )
    RemoteTheme.GOLD -> OverlayPalette(
        bgDeep = 0xFF12100B,
        bgGlow = 0xFF3D3212,
        surface = 0xFF1C1911,
        elevated = 0xFF292418,
        border = 0xFF473E29,
        accent = 0xFFEAB308,
        secondary = 0xFF93C5FD,
        onSecondary = 0xFF0B1C36,
        highlight = 0xFFEF4444,
        quaternary = 0xFF34D399,
        textPrimary = 0xFFFFFBEB,
        textSecondary = 0xFFD1C6A5,
        textMuted = 0xFF8F8466
    )
}

package com.gamepad.remote.gamepad

import com.gamepad.remote.data.RemoteTheme

/**
 * Controller-skin palettes (Phase 5 + 10 Pokémon Editions), as opaque ARGB values.
 *
 * Pure Kotlin with no Compose/Android dependency so palette distinctness and
 * contrast-critical invariants are JVM-unit-testable; `GamepadOverlay` maps
 * these to Compose `Color`s (applying translucency to surfaces there).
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
    RemoteTheme.CLASSIC -> OverlayPalette(
        bgDeep = 0xFF0E0F12,
        bgGlow = 0xFF2B246D,
        surface = 0xFF15171C,
        elevated = 0xFF1C1F26,
        border = 0xFF2A2D36,
        accent = 0xFF8E87F7,
        secondary = 0xFFD99B26,
        onSecondary = 0xFF241A02,
        highlight = 0xFFE5484D,
        quaternary = 0xFF1C9C64,
        textPrimary = 0xFFF1F3F9,
        textSecondary = 0xFF9AA1B2,
        textMuted = 0xFF6F7685
    )
    RemoteTheme.EMERALD -> OverlayPalette(
        bgDeep = 0xFF07120D,
        bgGlow = 0xFF0E3B26,
        surface = 0xFF0E1F16,
        elevated = 0xFF16301F,
        border = 0xFF245C3D,
        accent = 0xFF4CC38A,
        secondary = 0xFFD9A62E,
        onSecondary = 0xFF241A02,
        highlight = 0xFFE5484D,
        quaternary = 0xFFB8E356,
        textPrimary = 0xFFF2F7F0,
        textSecondary = 0xFFA7BFA9,
        textMuted = 0xFF6E8571
    )
    RemoteTheme.SUNSET -> OverlayPalette(
        bgDeep = 0xFF160B10,
        bgGlow = 0xFF3D1430,
        surface = 0xFF21131C,
        elevated = 0xFF2E1B26,
        border = 0xFF4A2A3A,
        accent = 0xFFFF8A5C,
        secondary = 0xFFFFC24B,
        onSecondary = 0xFF2A1802,
        highlight = 0xFFFF4D6D,
        quaternary = 0xFFB388FF,
        textPrimary = 0xFFFBF1EC,
        textSecondary = 0xFFC4A69B,
        textMuted = 0xFF8A6F66
    )
    RemoteTheme.AURORA -> OverlayPalette(
        bgDeep = 0xFF070D16,
        bgGlow = 0xFF0B2E3D,
        surface = 0xFF0D1826,
        elevated = 0xFF14253A,
        border = 0xFF1F3A52,
        accent = 0xFF2DD4BF,
        secondary = 0xFF7DD3FC,
        onSecondary = 0xFF06222E,
        highlight = 0xFFA78BFA,
        quaternary = 0xFFF472B6,
        textPrimary = 0xFFEEF6FB,
        textSecondary = 0xFFA3B8C9,
        textMuted = 0xFF6B8296
    )
    // 1. Pikachu — Electric charcoal, warm amber glow, lightning yellow & cheek red
    RemoteTheme.POKE_PIKACHU -> OverlayPalette(
        bgDeep = 0xFF141108,
        bgGlow = 0xFF4A3506,
        surface = 0xFF1F1A0D,
        elevated = 0xFF2D2614,
        border = 0xFF52441A,
        accent = 0xFFFFD43B,
        secondary = 0xFFF59F00,
        onSecondary = 0xFF241700,
        highlight = 0xFFFF4D4F,
        quaternary = 0xFF38BDF8,
        textPrimary = 0xFFFFFBE6,
        textSecondary = 0xFFD4C698,
        textMuted = 0xFF94875E
    )
    // 2. Charizard — Volcanic soot, ember glow, flame orange & wing teal
    RemoteTheme.POKE_CHARIZARD -> OverlayPalette(
        bgDeep = 0xFF160B08,
        bgGlow = 0xFF4D1D0D,
        surface = 0xFF22120E,
        elevated = 0xFF331B14,
        border = 0xFF5C2E1F,
        accent = 0xFFFF7A2F,
        secondary = 0xFF2EC4B6,
        onSecondary = 0xFF04221F,
        highlight = 0xFFEF4444,
        quaternary = 0xFFFACC15,
        textPrimary = 0xFFFFF2EC,
        textSecondary = 0xFFD4AEA1,
        textMuted = 0xFF967367
    )
    // 3. Gengar — Abyssal shadow, royal violet glow, spectral purple & eye crimson
    RemoteTheme.POKE_GENGAR -> OverlayPalette(
        bgDeep = 0xFF10091A,
        bgGlow = 0xFF341659,
        surface = 0xFF1A1029,
        elevated = 0xFF27183D,
        border = 0xFF452A6B,
        accent = 0xFFA855F7,
        secondary = 0xFFD8B4FE,
        onSecondary = 0xFF210B38,
        highlight = 0xFFF43F5E,
        quaternary = 0xFFEC4899,
        textPrimary = 0xFFF7F0FF,
        textSecondary = 0xFFC2AED9,
        textMuted = 0xFF84709E
    )
    // 4. Umbreon — Midnight obsidian, lunar navy glow, ring gold & moon silver
    RemoteTheme.POKE_UMBREON -> OverlayPalette(
        bgDeep = 0xFF090B12,
        bgGlow = 0xFF182442,
        surface = 0xFF111521,
        elevated = 0xFF1A2033,
        border = 0xFF2F3A59,
        accent = 0xFFFACC15,
        secondary = 0xFFCBD5E1,
        onSecondary = 0xFF0F172A,
        highlight = 0xFFEF4444,
        quaternary = 0xFF60A5FA,
        textPrimary = 0xFFF1F5F9,
        textSecondary = 0xFFA5B4CC,
        textMuted = 0xFF6B7A94
    )
    // 5. Rayquaza — Mega obsidian-green, ozone glow, delta jade & orbital gold
    RemoteTheme.POKE_RAYQUAZA -> OverlayPalette(
        bgDeep = 0xFF06110C,
        bgGlow = 0xFF0C422B,
        surface = 0xFF0C1D15,
        elevated = 0xFF142E22,
        border = 0xFF21523B,
        accent = 0xFF22C55E,
        secondary = 0xFFEAB308,
        onSecondary = 0xFF241B02,
        highlight = 0xFFF43F5E,
        quaternary = 0xFF06B6D4,
        textPrimary = 0xFFECFDF5,
        textSecondary = 0xFF9AC9B2,
        textMuted = 0xFF608A76
    )
    // 6. Mewtwo — Lab slate, psychic violet glow, lavender & tail magenta
    RemoteTheme.POKE_MEWTWO -> OverlayPalette(
        bgDeep = 0xFF110D17,
        bgGlow = 0xFF39235C,
        surface = 0xFF1B1626,
        elevated = 0xFF282038,
        border = 0xFF473963,
        accent = 0xFFC084FC,
        secondary = 0xFF93C5FD,
        onSecondary = 0xFF0B1C36,
        highlight = 0xFFE879F9,
        quaternary = 0xFF2DD4BF,
        textPrimary = 0xFFF8F4FF,
        textSecondary = 0xFFC3B5DB,
        textMuted = 0xFF86789E
    )
    // 7. Greninja — Deep trench navy, shuriken cobalt glow, hydro blue & scarf pink
    RemoteTheme.POKE_GRENINJA -> OverlayPalette(
        bgDeep = 0xFF060E1A,
        bgGlow = 0xFF0F2D5C,
        surface = 0xFF0C192E,
        elevated = 0xFF132645,
        border = 0xFF214275,
        accent = 0xFF3B82F6,
        secondary = 0xFFFDE047,
        onSecondary = 0xFF262002,
        highlight = 0xFFFB7185,
        quaternary = 0xFF22D3EE,
        textPrimary = 0xFFEFF6FF,
        textSecondary = 0xFF9DB8DB,
        textMuted = 0xFF647FA3
    )
    // 8. Lucario — Steel midnight, aura blue glow, aura cyan & chest gold
    RemoteTheme.POKE_LUCARIO -> OverlayPalette(
        bgDeep = 0xFF091017,
        bgGlow = 0xFF103854,
        surface = 0xFF111D29,
        elevated = 0xFF1A2C3D,
        border = 0xFF2C4A66,
        accent = 0xFF38BDF8,
        secondary = 0xFFFBBF24,
        onSecondary = 0xFF261A02,
        highlight = 0xFFF87171,
        quaternary = 0xFF818CF8,
        textPrimary = 0xFFF0F9FF,
        textSecondary = 0xFFA2BDD4,
        textMuted = 0xFF698399
    )
    // 9. Sylveon — Deep plum, rose mist glow, ribbon pink & sky ribbon
    RemoteTheme.POKE_SYLVEON -> OverlayPalette(
        bgDeep = 0xFF170B14,
        bgGlow = 0xFF4D1A3E,
        surface = 0xFF24121F,
        elevated = 0xFF361B2E,
        border = 0xFF5E2F50,
        accent = 0xFFF472B6,
        secondary = 0xFF7DD3FC,
        onSecondary = 0xFF072330,
        highlight = 0xFFFB7185,
        quaternary = 0xFFDDD6FE,
        textPrimary = 0xFFFFF1F7,
        textSecondary = 0xFFD9AEC4,
        textMuted = 0xFF9C7288
    )
    // 10. Giratina — Void black, distortion crimson glow, abyss gold & ghost cyan
    RemoteTheme.POKE_GIRATINA -> OverlayPalette(
        bgDeep = 0xFF12080A,
        bgGlow = 0xFF471019,
        surface = 0xFF1D0F12,
        elevated = 0xFF2E171C,
        border = 0xFF542832,
        accent = 0xFFF59E0B,
        secondary = 0xFF67E8F9,
        onSecondary = 0xFF052429,
        highlight = 0xFFDC2626,
        quaternary = 0xFFA78BFA,
        textPrimary = 0xFFFFF5F5,
        textSecondary = 0xFFD4ACAC,
        textMuted = 0xFF946E6E
    )
}

package com.gamepad.remote.ui.theme

import android.os.Build
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

object AppPalette {
    val IndigoShell = Color(0xFF3D348B)
    val IndigoWell = Color(0xFF2B246D)
    val IndigoPill = Color(0xFF5B52B0)
    val IndigoBright = Color(0xFF8E87F7)

    val BgDeep = Color(0xFF0E0F12)
    val HeaderBg = Color(0xFF111216)
    val CardSurface = Color(0xFF15171C)
    val CardSurfaceElevated = Color(0xFF1C1F26)
    val CardInset = Color(0xFF1C1F26)
    val CardBorder = Color(0xFF2A2D36)
    val AccentRed = Color(0xFFE5484D)
    val AccentRedBtn = Color(0xFFE5484D)
    val AppGold = Color(0xFFD99B26)
    val AppBlue = Color(0xFF5B9BD5)
    val AppEmerald = Color(0xFF1C9C64)
    val AppEmeraldBright = Color(0xFF4CC38A)
    val TextPrimary = Color(0xFFF1F3F9)
    val TextSecondary = Color(0xFF9AA1B2)
    val TextMuted = Color(0xFF6F7685)
}

private val ClassicDarkColors = darkColorScheme(
    primary = AppPalette.IndigoBright,
    onPrimary = Color(0xFFFFFFFF),
    primaryContainer = AppPalette.IndigoShell,
    onPrimaryContainer = Color(0xFFECEBFF),
    secondary = AppPalette.AccentRed,
    onSecondary = Color(0xFFFFFFFF),
    secondaryContainer = Color(0xFF44161A),
    onSecondaryContainer = Color(0xFFFFDADF),
    tertiary = AppPalette.AppEmeraldBright,
    onTertiary = Color(0xFF062617),
    tertiaryContainer = Color(0xFF123826),
    onTertiaryContainer = Color(0xFFC8F7DF),
    error = AppPalette.AccentRed,
    onError = Color(0xFFFFFFFF),
    errorContainer = Color(0xFF44161A),
    onErrorContainer = Color(0xFFFFDADF),
    background = AppPalette.BgDeep,
    onBackground = AppPalette.TextPrimary,
    surface = AppPalette.CardSurface,
    onSurface = AppPalette.TextPrimary,
    surfaceVariant = AppPalette.CardSurfaceElevated,
    onSurfaceVariant = AppPalette.TextSecondary,
    surfaceContainerLowest = Color(0xFF0A0B0E),
    surfaceContainerLow = AppPalette.CardSurface,
    surfaceContainer = AppPalette.HeaderBg,
    surfaceContainerHigh = AppPalette.CardSurfaceElevated,
    surfaceContainerHighest = Color(0xFF252933),
    outline = AppPalette.CardBorder,
    outlineVariant = Color(0xFF20232B)
)

private val GamePadShapes = Shapes(
    extraSmall = RoundedCornerShape(6.dp),
    small = RoundedCornerShape(10.dp),
    medium = RoundedCornerShape(12.dp),
    large = RoundedCornerShape(18.dp),
    extraLarge = RoundedCornerShape(22.dp)
)

private val GamePadTypography = Typography(
    titleLarge = TextStyle(
        fontWeight = FontWeight.Bold,
        fontSize = 24.sp,
        lineHeight = 30.sp,
        letterSpacing = (-0.3).sp
    ),
    titleMedium = TextStyle(
        fontWeight = FontWeight.Bold,
        fontSize = 16.sp,
        lineHeight = 22.sp,
        letterSpacing = 0.sp
    ),
    titleSmall = TextStyle(
        fontWeight = FontWeight.SemiBold,
        fontSize = 14.sp,
        lineHeight = 20.sp
    ),
    bodyMedium = TextStyle(
        fontSize = 14.sp,
        lineHeight = 20.sp
    ),
    bodySmall = TextStyle(
        fontSize = 13.sp,
        lineHeight = 18.sp
    )
)

@Composable
fun LogoBadge(
    modifier: Modifier = Modifier,
    size: Dp = 28.dp,
    alpha: Float = 1f,
    topColor: Color = AppPalette.AccentRed,
    bottomColor: Color = AppPalette.TextPrimary,
    bandColor: Color = AppPalette.BgDeep
) {
    Canvas(modifier = modifier.size(size)) {
        val s = this.size.minDimension
        drawRoundRect(Color(0xFF3D348B), cornerRadius = androidx.compose.ui.geometry.CornerRadius(s * 0.24f))
        drawRect(Color.White, Offset(s * 0.19f, s * 0.43f), androidx.compose.ui.geometry.Size(s * 0.42f, s * 0.14f))
        drawRect(Color.White, Offset(s * 0.33f, s * 0.29f), androidx.compose.ui.geometry.Size(s * 0.14f, s * 0.42f))
        drawCircle(Color(0xFFE5484D), s * 0.09f, Offset(s * 0.76f, s * 0.5f))
    }
}

/**
 * Dark-only by design (Phase 5 decision): the controller overlay floats over
 * streamed video and every screen is built on the dark [AppPalette] surfaces
 * with near-white text hardcoded in places, so a light scheme here alone
 * would leave dark-on-dark cards and overlay controls. Light mode needs a
 * palette-token pass over Home/Remote/Settings/overlay first; controller
 * skins (RemoteTheme) provide the Phase 5 theming instead.
 */
@Composable
fun GamePadTheme(
    dynamicColor: Boolean = false,
    content: @Composable () -> Unit
) {
    val colorScheme = if (dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        dynamicDarkColorScheme(LocalContext.current)
    } else {
        ClassicDarkColors
    }
    MaterialTheme(
        colorScheme = colorScheme,
        shapes = GamePadShapes,
        typography = GamePadTypography,
        content = content
    )
}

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
    val IndigoShell = Color(0xFF191C21)
    val IndigoWell = Color(0xFF121417)
    val IndigoPill = Color(0xFF3B82F6)
    val IndigoBright = Color(0xFF3B82F6)

    val BgDeep = Color(0xFF0B0C0E)
    val HeaderBg = Color(0xFF0B0C0E)
    val CardSurface = Color(0xFF121417)
    val CardSurfaceElevated = Color(0xFF191C21)
    val CardInset = Color(0xFF191C21)
    val CardBorder = Color(0xFF262A33)
    val AccentRed = Color(0xFFEF4444)
    val AccentRedBtn = Color(0xFFEF4444)
    val AppGold = Color(0xFFF59E0B)
    val AppBlue = Color(0xFF3B82F6)
    val AppEmerald = Color(0xFF10B981)
    val AppEmeraldBright = Color(0xFF10B981)
    val TextPrimary = Color(0xFFF4F5F7)
    val TextSecondary = Color(0xFF9CA3AF)
    val TextMuted = Color(0xFF6B7280)
}

private val ClassicDarkColors = darkColorScheme(
    primary = AppPalette.TextPrimary,
    onPrimary = AppPalette.BgDeep,
    primaryContainer = AppPalette.CardInset,
    onPrimaryContainer = AppPalette.TextPrimary,
    secondary = AppPalette.AppBlue,
    onSecondary = Color(0xFFFFFFFF),
    secondaryContainer = Color(0xFF172554),
    onSecondaryContainer = Color(0xFFDBEAFE),
    tertiary = AppPalette.AppEmerald,
    onTertiary = Color(0xFF052E16),
    tertiaryContainer = Color(0xFF064E3B),
    onTertiaryContainer = Color(0xFFD1FAE5),
    error = AppPalette.AccentRed,
    onError = Color(0xFFFFFFFF),
    errorContainer = Color(0xFF450A0A),
    onErrorContainer = Color(0xFFFEE2E2),
    background = AppPalette.BgDeep,
    onBackground = AppPalette.TextPrimary,
    surface = AppPalette.CardSurface,
    onSurface = AppPalette.TextPrimary,
    surfaceVariant = AppPalette.CardSurfaceElevated,
    onSurfaceVariant = AppPalette.TextSecondary,
    surfaceContainerLowest = Color(0xFF0B0C0E),
    surfaceContainerLow = AppPalette.CardSurface,
    surfaceContainer = AppPalette.HeaderBg,
    surfaceContainerHigh = AppPalette.CardSurfaceElevated,
    surfaceContainerHighest = Color(0xFF21252C),
    outline = AppPalette.CardBorder,
    outlineVariant = Color(0xFF1F232B)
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
        drawRoundRect(Color(0xFF191C21), cornerRadius = androidx.compose.ui.geometry.CornerRadius(s * 0.24f))
        drawRoundRect(
            Color(0xFF3A414E),
            cornerRadius = androidx.compose.ui.geometry.CornerRadius(s * 0.24f),
            style = Stroke(width = (s * 0.05f).coerceAtLeast(1f))
        )
        drawRect(Color(0xFFF4F5F7), Offset(s * 0.19f, s * 0.43f), androidx.compose.ui.geometry.Size(s * 0.42f, s * 0.14f))
        drawRect(Color(0xFFF4F5F7), Offset(s * 0.33f, s * 0.29f), androidx.compose.ui.geometry.Size(s * 0.14f, s * 0.42f))
        drawCircle(Color(0xFF3B82F6), s * 0.09f, Offset(s * 0.76f, s * 0.5f))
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

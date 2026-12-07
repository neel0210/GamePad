package com.pokepad.remote.ui.theme

import android.os.Build
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

object PokePalette {
    val BgDeep = Color(0xFF0B0E14)
    val HeaderBg = Color(0xFF111520)
    val CardSurface = Color(0xFF131822)
    val CardSurfaceElevated = Color(0xFF1A202E)
    val CardInset = Color(0xFF0D1119)
    val CardBorder = Color(0xFF232B3B)
    val PokeRed = Color(0xFFEF5350)
    val PokeRedBtn = Color(0xFFD32F2F)
    val PokeGold = Color(0xFFFFCA28)
    val PokeBlue = Color(0xFF42A5F5)
    val PokeEmerald = Color(0xFF34D399)
    val PokeEmeraldBright = Color(0xFF4ADE80)
    val TextPrimary = Color(0xFFE6EDF3)
    val TextMuted = Color(0xFF8B949E)
}

private val PokePadDarkColors = darkColorScheme(
    primary = PokePalette.PokeRed,
    onPrimary = Color(0xFFFFFFFF),
    primaryContainer = Color(0xFF7F1D1D),
    onPrimaryContainer = Color(0xFFFFDAD6),
    secondary = PokePalette.PokeGold,
    onSecondary = Color(0xFF1F1600),
    secondaryContainer = Color(0xFF4A3800),
    onSecondaryContainer = Color(0xFFFFE082),
    tertiary = PokePalette.PokeEmerald,
    onTertiary = Color(0xFF04261B),
    tertiaryContainer = Color(0xFF064E3B),
    onTertiaryContainer = Color(0xFFA7F3D0),
    error = Color(0xFFFFB4AB),
    onError = Color(0xFF690005),
    errorContainer = Color(0xFF93000A),
    onErrorContainer = Color(0xFFFFDAD6),
    background = PokePalette.BgDeep,
    onBackground = PokePalette.TextPrimary,
    surface = PokePalette.CardSurface,
    onSurface = PokePalette.TextPrimary,
    surfaceVariant = PokePalette.CardSurfaceElevated,
    onSurfaceVariant = PokePalette.TextMuted,
    surfaceContainerLowest = Color(0xFF080A0F),
    surfaceContainerLow = PokePalette.CardSurface,
    surfaceContainer = PokePalette.HeaderBg,
    surfaceContainerHigh = PokePalette.CardSurfaceElevated,
    surfaceContainerHighest = Color(0xFF22293B),
    outline = PokePalette.CardBorder,
    outlineVariant = Color(0xFF1B2230)
)

private val PokePadShapes = Shapes(
    extraSmall = RoundedCornerShape(6.dp),
    small = RoundedCornerShape(10.dp),
    medium = RoundedCornerShape(14.dp),
    large = RoundedCornerShape(18.dp),
    extraLarge = RoundedCornerShape(24.dp)
)

private val PokePadTypography = Typography(
    titleLarge = TextStyle(
        fontWeight = FontWeight.Bold,
        fontSize = 22.sp,
        lineHeight = 28.sp,
        letterSpacing = (-0.2).sp
    ),
    titleMedium = TextStyle(
        fontWeight = FontWeight.SemiBold,
        fontSize = 16.sp,
        lineHeight = 24.sp,
        letterSpacing = 0.1.sp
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
        fontSize = 12.sp,
        lineHeight = 16.sp
    )
)

@Composable
fun PokeballBadge(
    modifier: Modifier = Modifier,
    size: Dp = 36.dp,
    alpha: Float = 1f,
    topColor: Color = PokePalette.PokeRed,
    bottomColor: Color = Color(0xFFE6EDF3),
    bandColor: Color = Color(0xFF0B0E14)
) {
    Canvas(modifier = modifier.size(size)) {
        val diameter = this.size.minDimension
        val radius = diameter / 2f
        val strokeWidth = (diameter * 0.085f).coerceAtLeast(1.5f)
        val center = Offset(this.size.width / 2f, this.size.height / 2f)
        val arcTopLeft = Offset(center.x - radius, center.y - radius)
        val arcSize = Size(diameter, diameter)

        drawArc(
            color = topColor.copy(alpha = alpha),
            startAngle = 180f,
            sweepAngle = 180f,
            useCenter = true,
            topLeft = arcTopLeft,
            size = arcSize
        )
        drawArc(
            color = bottomColor.copy(alpha = alpha),
            startAngle = 0f,
            sweepAngle = 180f,
            useCenter = true,
            topLeft = arcTopLeft,
            size = arcSize
        )
        drawLine(
            color = bandColor.copy(alpha = alpha),
            start = Offset(center.x - radius, center.y),
            end = Offset(center.x + radius, center.y),
            strokeWidth = strokeWidth
        )
        drawCircle(
            color = bandColor.copy(alpha = alpha),
            radius = radius,
            center = center,
            style = Stroke(width = strokeWidth * 0.85f)
        )
        drawCircle(
            color = bandColor.copy(alpha = alpha),
            radius = radius * 0.34f,
            center = center
        )
        drawCircle(
            color = bottomColor.copy(alpha = alpha),
            radius = radius * 0.21f,
            center = center
        )
        drawCircle(
            color = bandColor.copy(alpha = alpha * 0.55f),
            radius = radius * 0.11f,
            center = center,
            style = Stroke(width = strokeWidth * 0.35f)
        )
    }
}

@Composable
fun PokedexHeaderDots(
    modifier: Modifier = Modifier,
    connected: Boolean = false
) {
    Row(
        modifier = modifier,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(
            modifier = Modifier
                .size(16.dp)
                .clip(CircleShape)
                .background(
                    Brush.radialGradient(
                        colors = listOf(
                            Color(0xFF7DD3FC),
                            if (connected) PokePalette.PokeEmerald else PokePalette.PokeBlue
                        )
                    )
                )
                .border(1.5.dp, Color.White.copy(alpha = 0.7f), CircleShape)
        )
        Box(
            modifier = Modifier
                .size(7.dp)
                .clip(CircleShape)
                .background(PokePalette.PokeRed)
        )
        Box(
            modifier = Modifier
                .size(7.dp)
                .clip(CircleShape)
                .background(PokePalette.PokeGold)
        )
        Box(
            modifier = Modifier
                .size(7.dp)
                .clip(CircleShape)
                .background(PokePalette.PokeEmerald)
        )
    }
}

@Composable
fun PokePadTheme(
    dynamicColor: Boolean = false,
    content: @Composable () -> Unit
) {
    val colorScheme = if (dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        dynamicDarkColorScheme(LocalContext.current)
    } else {
        PokePadDarkColors
    }
    MaterialTheme(
        colorScheme = colorScheme,
        shapes = PokePadShapes,
        typography = PokePadTypography,
        content = content
    )
}

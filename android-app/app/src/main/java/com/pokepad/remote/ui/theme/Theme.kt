package com.pokepad.remote.ui.theme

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
import com.pokepad.remote.data.RemoteTheme

object PokePalette {
    val BgDeep = Color(0xFF0E0F12)
    val HeaderBg = Color(0xFF111216)
    val CardSurface = Color(0xFF15171C)
    val CardSurfaceElevated = Color(0xFF1C1F26)
    val CardInset = Color(0xFF1C1F26)
    val CardBorder = Color(0xFF2A2D36)
    val PokeRed = Color(0xFFE5484D)
    val PokeRedBtn = Color(0xFFD13A3F)
    val PokeGold = Color(0xFFD99B26)
    val PokeBlue = Color(0xFF5B9BD5)
    val PokeEmerald = Color(0xFF4CC38A)
    val PokeEmeraldBright = Color(0xFF4CC38A)
    val TextPrimary = Color(0xFFEEF0F5)
    val TextSecondary = Color(0xFFA1A6B3)
    val TextMuted = Color(0xFF6F7685)
}

object RayquazaPalette {
    val BgDeep = Color(0xFF06130E)
    val HeaderBg = Color(0xFF0A1B14)
    val CardSurface = Color(0xFF0D2118)
    val CardSurfaceElevated = Color(0xFF132E22)
    val CardBorder = Color(0xFF1E4B39)
    val EmeraldGlow = Color(0xFF2ECC71)
    val EmeraldDeep = Color(0xFF1B8A50)
    val GoldRing = Color(0xFFF2C94C)
    val CrimsonFin = Color(0xFFE63946)
    val OzoneTeal = Color(0xFF38D9A9)
    val TextPrimary = Color(0xFFECFDF5)
    val TextSecondary = Color(0xFF9AC2B0)
    val TextMuted = Color(0xFF5D8775)
}

private val RayquazaDarkColors = darkColorScheme(
    primary = RayquazaPalette.EmeraldGlow,
    onPrimary = Color(0xFF032112),
    primaryContainer = Color(0xFF11422A),
    onPrimaryContainer = Color(0xFFC5F9DC),
    secondary = RayquazaPalette.GoldRing,
    onSecondary = Color(0xFF261D00),
    secondaryContainer = Color(0xFF3E300A),
    onSecondaryContainer = Color(0xFFFCE49D),
    tertiary = RayquazaPalette.CrimsonFin,
    onTertiary = Color(0xFFFFFFFF),
    tertiaryContainer = Color(0xFF4A181E),
    onTertiaryContainer = Color(0xFFFFDAD6),
    error = RayquazaPalette.CrimsonFin,
    onError = Color(0xFFFFFFFF),
    errorContainer = Color(0xFF45161B),
    onErrorContainer = Color(0xFFFFDAD6),
    background = RayquazaPalette.BgDeep,
    onBackground = RayquazaPalette.TextPrimary,
    surface = RayquazaPalette.CardSurface,
    onSurface = RayquazaPalette.TextPrimary,
    surfaceVariant = RayquazaPalette.CardSurfaceElevated,
    onSurfaceVariant = RayquazaPalette.TextSecondary,
    surfaceContainerLowest = Color(0xFF040D09),
    surfaceContainerLow = RayquazaPalette.CardSurface,
    surfaceContainer = RayquazaPalette.HeaderBg,
    surfaceContainerHigh = RayquazaPalette.CardSurfaceElevated,
    surfaceContainerHighest = Color(0xFF193C2D),
    outline = RayquazaPalette.CardBorder,
    outlineVariant = Color(0xFF16382A)
)

private val PokePadDarkColors = darkColorScheme(
    primary = PokePalette.PokeRed,
    onPrimary = Color(0xFFFFFFFF),
    primaryContainer = Color(0xFF5C1E22),
    onPrimaryContainer = Color(0xFFFFDAD6),
    secondary = PokePalette.PokeGold,
    onSecondary = Color(0xFF1F1600),
    secondaryContainer = Color(0xFF3A2D12),
    onSecondaryContainer = Color(0xFFF6D992),
    tertiary = PokePalette.PokeEmerald,
    onTertiary = Color(0xFF072116),
    tertiaryContainer = Color(0xFF153829),
    onTertiaryContainer = Color(0xFFB7EAD2),
    error = PokePalette.PokeRed,
    onError = Color(0xFFFFFFFF),
    errorContainer = Color(0xFF38191D),
    onErrorContainer = Color(0xFFFFDAD6),
    background = PokePalette.BgDeep,
    onBackground = PokePalette.TextPrimary,
    surface = PokePalette.CardSurface,
    onSurface = PokePalette.TextPrimary,
    surfaceVariant = PokePalette.CardSurfaceElevated,
    onSurfaceVariant = PokePalette.TextSecondary,
    surfaceContainerLowest = Color(0xFF0A0B0D),
    surfaceContainerLow = PokePalette.CardSurface,
    surfaceContainer = PokePalette.HeaderBg,
    surfaceContainerHigh = PokePalette.CardSurfaceElevated,
    surfaceContainerHighest = Color(0xFF242832),
    outline = PokePalette.CardBorder,
    outlineVariant = Color(0xFF21242D)
)

private val PokePadShapes = Shapes(
    extraSmall = RoundedCornerShape(4.dp),
    small = RoundedCornerShape(8.dp),
    medium = RoundedCornerShape(10.dp),
    large = RoundedCornerShape(12.dp),
    extraLarge = RoundedCornerShape(16.dp)
)

private val PokePadTypography = Typography(
    titleLarge = TextStyle(
        fontWeight = FontWeight.SemiBold,
        fontSize = 20.sp,
        lineHeight = 28.sp,
        letterSpacing = 0.sp
    ),
    titleMedium = TextStyle(
        fontWeight = FontWeight.SemiBold,
        fontSize = 15.sp,
        lineHeight = 22.sp,
        letterSpacing = 0.sp
    ),
    titleSmall = TextStyle(
        fontWeight = FontWeight.Medium,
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
    size: Dp = 28.dp,
    alpha: Float = 1f,
    topColor: Color = PokePalette.PokeRed,
    bottomColor: Color = PokePalette.TextPrimary,
    bandColor: Color = PokePalette.BgDeep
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
    }
}

@Composable
fun PokePadTheme(
    dynamicColor: Boolean = false,
    remoteTheme: RemoteTheme = RemoteTheme.RAYQUAZA,
    content: @Composable () -> Unit
) {
    val colorScheme = if (dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        dynamicDarkColorScheme(LocalContext.current)
    } else if (remoteTheme == RemoteTheme.RAYQUAZA) {
        RayquazaDarkColors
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

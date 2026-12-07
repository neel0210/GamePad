package com.pokepad.remote.ui.theme

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

private val PokePadDarkColors = darkColorScheme(
    primary = Color(0xFFEF5350),
    onPrimary = Color(0xFF1A0606),
    primaryContainer = Color(0xFF8E1B1B),
    onPrimaryContainer = Color(0xFFFFDAD6),
    secondary = Color(0xFFFFCA28),
    onSecondary = Color(0xFF1F1600),
    secondaryContainer = Color(0xFF4A3800),
    onSecondaryContainer = Color(0xFFFFE082),
    background = Color(0xFF101216),
    onBackground = Color(0xFFE6E8EC),
    surface = Color(0xFF171A20),
    onSurface = Color(0xFFE6E8EC),
    surfaceVariant = Color(0xFF232832),
    onSurfaceVariant = Color(0xFFB4BCC8)
)

@Composable
fun PokePadTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = PokePadDarkColors,
        content = content
    )
}

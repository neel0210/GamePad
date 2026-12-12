package com.pokepad.remote.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import com.pokepad.remote.discovery.DiscoveredHost
import com.pokepad.remote.ui.theme.PokePalette
import com.pokepad.remote.ui.theme.PokeballBadge

sealed class NavRoute(val route: String, val label: String) {
    data object Home : NavRoute("home", "Home")
    data object Pairing : NavRoute("pairing/{hostName}/{address}/{port}", "Pairing") {
        fun create(host: DiscoveredHost) = "pairing/${host.name}/${host.address}/${host.port}"
    }
    data object QrScanner : NavRoute("qr_scanner", "Scan QR")
    data object Remote : NavRoute("remote", "Remote")
    data object Settings : NavRoute("settings", "Settings")
    data object About : NavRoute("about", "About")
    data object Troubleshooting : NavRoute("troubleshooting", "Help")
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun LayoutPresetControls(
    savedPresets: List<MainViewModel.LayoutPreset>,
    onSaveClick: () -> Unit,
    onResetClick: () -> Unit,
    onApplyPreset: (String) -> Unit,
    onDeletePreset: (String) -> Unit
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = onSaveClick, modifier = Modifier.weight(1f)) {
                Text("Save preset", maxLines = 1)
            }
            OutlinedButton(onClick = onResetClick, modifier = Modifier.weight(1f)) {
                Text("Reset layout", maxLines = 1)
            }
        }
        if (savedPresets.isNotEmpty()) {
            Text("Saved presets", style = MaterialTheme.typography.titleSmall)
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                savedPresets.forEach { preset ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        FilterChip(
                            selected = false,
                            onClick = { onApplyPreset(preset.name) },
                            label = { Text(preset.name, maxLines = 1) }
                        )
                        IconButton(
                            onClick = { onDeletePreset(preset.name) },
                            modifier = Modifier.size(28.dp)
                        ) {
                            Text("×", color = MaterialTheme.colorScheme.error)
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun PokePadHeader(
    title: String,
    statusText: String? = null,
    connected: Boolean = false
) {
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        color = MaterialTheme.colorScheme.surfaceContainer,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 12.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Row(
                modifier = Modifier.weight(1f),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                PokeballBadge(size = 28.dp)
                Text(
                    text = title,
                    style = MaterialTheme.typography.titleLarge,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 1
                )
            }
            if (!statusText.isNullOrBlank()) {
                Spacer(Modifier.width(8.dp))
                Text(
                    text = statusText,
                    style = MaterialTheme.typography.bodySmall,
                    color = if (connected) PokePalette.PokeEmerald else MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1
                )
            }
        }
    }
}

@Composable
internal fun SectionCard(
    modifier: Modifier = Modifier,
    borderColor: Color = MaterialTheme.colorScheme.outline,
    content: @Composable ColumnScope.() -> Unit
) {
    Card(
        modifier = modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow),
        elevation = CardDefaults.cardElevation(defaultElevation = 0.dp),
        border = BorderStroke(1.dp, borderColor),
        content = content
    )
}

package com.gamepad.remote.ui

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import com.gamepad.remote.discovery.DiscoveredHost
import com.gamepad.remote.gamepad.LayoutPreset
import com.gamepad.remote.ui.theme.AppPalette
import com.gamepad.remote.ui.theme.LogoBadge

sealed class NavRoute(val route: String, val label: String) {
    data object Home : NavRoute("home", "Home")
    data object Pairing : NavRoute("pairing/{hostName}/{address}/{port}", "Pairing") {
        fun create(host: DiscoveredHost) =
            "pairing/${Uri.encode(host.name.ifBlank { "Host" })}/${Uri.encode(host.address)}/${host.port}"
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
    savedPresets: List<LayoutPreset>,
    onSaveClick: () -> Unit,
    onResetClick: () -> Unit,
    onApplyPreset: (String) -> Unit,
    onDeletePreset: (String) -> Unit,
    presetMessage: String? = null,
    onDismissPresetMessage: () -> Unit = {},
    exportFileName: (String) -> String = { "gamepad-preset.json" },
    onExportPreset: (String, Uri) -> Unit = { _, _ -> },
    onImportPreset: (Uri) -> Unit = {}
) {
    // Storage Access Framework: user picks the file, no storage permission needed.
    var pendingExportName by remember { mutableStateOf<String?>(null) }
    val exportLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("application/json")
    ) { uri ->
        val name = pendingExportName
        pendingExportName = null
        if (uri != null && name != null) onExportPreset(name, uri)
    }
    val importLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument()
    ) { uri ->
        if (uri != null) onImportPreset(uri)
    }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = onSaveClick, modifier = Modifier.weight(1f)) {
                Text("Save preset", maxLines = 1)
            }
            OutlinedButton(onClick = onResetClick, modifier = Modifier.weight(1f)) {
                Text("Reset layout", maxLines = 1)
            }
        }
        OutlinedButton(
            onClick = { importLauncher.launch(arrayOf("*/*")) },
            modifier = Modifier.fillMaxWidth()
        ) {
            Text("Import preset (JSON)", maxLines = 1)
        }
        if (!presetMessage.isNullOrBlank()) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    presetMessage,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.weight(1f)
                )
                IconButton(onClick = onDismissPresetMessage, modifier = Modifier.size(28.dp)) {
                    Text("×", color = MaterialTheme.colorScheme.error)
                }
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
                            label = {
                                Text(
                                    if (preset.gameTitle.isNullOrBlank()) preset.name
                                    else "${preset.name} · ${preset.gameTitle}",
                                    maxLines = 1,
                                    overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis
                                )
                            }
                        )
                        OutlinedButton(
                            onClick = {
                                pendingExportName = preset.name
                                exportLauncher.launch(exportFileName(preset.name))
                            },
                            contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 10.dp, vertical = 2.dp),
                            modifier = Modifier.defaultMinSize(minWidth = 56.dp, minHeight = 32.dp)
                        ) {
                            Text("Export", maxLines = 1, style = MaterialTheme.typography.labelSmall)
                        }
                        IconButton(
                            onClick = { onDeletePreset(preset.name) },
                            modifier = Modifier.size(36.dp)
                        ) {
                            Text("×", color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.titleMedium)
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun GamePadHeader(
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
                LogoBadge(size = 28.dp)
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
                    color = if (connected) AppPalette.AppEmeraldBright else MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1
                )
            }
        }
    }
}

@Composable
internal fun SectionCard(
    modifier: Modifier = Modifier,
    elevated: Boolean = false,
    borderColor: Color = if (elevated) AppPalette.IndigoPill.copy(alpha = 0.65f) else MaterialTheme.colorScheme.outline,
    content: @Composable ColumnScope.() -> Unit
) {
    Card(
        modifier = modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        colors = CardDefaults.cardColors(
            containerColor = if (elevated) AppPalette.CardSurfaceElevated else MaterialTheme.colorScheme.surfaceContainerLow
        ),
        elevation = CardDefaults.cardElevation(defaultElevation = 0.dp),
        border = BorderStroke(1.dp, borderColor),
        content = content
    )
}

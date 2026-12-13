package com.gamepad.remote.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.gamepad.remote.ui.theme.AppPalette
import com.gamepad.remote.update.UpdateState
import kotlin.math.roundToInt

@Composable
fun SettingsScreen(viewModel: MainViewModel) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(vertical = 8.dp)
    ) {
        SettingsBottomSheetContent(viewModel = viewModel)
    }
}

@Composable
fun SettingsBottomSheetContent(
    viewModel: MainViewModel,
    onDone: (() -> Unit)? = null,
    onOpenHelpAndAbout: (() -> Unit)? = null
) {
    val settings by viewModel.settings.collectAsState()
    val profile by viewModel.controllerProfile.collectAsState()
    val updateState by viewModel.updateState.collectAsState()

    var expandedSection by remember { mutableStateOf<String?>(null) }
    var showClipboardDialog by remember { mutableStateOf(false) }
    var clipboardInput by remember { mutableStateOf("") }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp, vertical = 12.dp)
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                "Settings",
                style = MaterialTheme.typography.titleLarge,
                color = MaterialTheme.colorScheme.onSurface
            )
            if (onDone != null) {
                TextButton(onClick = onDone) {
                    Text(
                        "Done",
                        color = AppPalette.AccentRed,
                        fontWeight = FontWeight.SemiBold,
                        style = MaterialTheme.typography.titleSmall
                    )
                }
            }
        }

        Spacer(Modifier.height(10.dp))
        SheetSectionTitle("Feel")
        SheetValueRow(
            label = "Vibration",
            value = if (settings.vibrationDisabled) "Off" else "${(settings.hapticStrength * 100).roundToInt()}%",
            onClick = { expandedSection = if (expandedSection == "vib") null else "vib" }
        )
        if (expandedSection == "vib") {
            Row(
                modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Switch(
                    checked = !settings.vibrationDisabled,
                    onCheckedChange = { viewModel.setVibrationDisabled(!it) }
                )
                Slider(
                    value = settings.hapticStrength,
                    onValueChange = viewModel::setHapticStrength,
                    enabled = !settings.vibrationDisabled,
                    valueRange = 0f..1f,
                    modifier = Modifier.weight(1f)
                )
            }
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outline)

        SheetValueRow(
            label = "Stick dead zone",
            value = "${(settings.stickDeadzone * 100).roundToInt()}%",
            onClick = { expandedSection = if (expandedSection == "dz") null else "dz" }
        )
        if (expandedSection == "dz") {
            Slider(
                value = settings.stickDeadzone,
                onValueChange = {
                    viewModel.setStickDeadzone(it)
                    viewModel.setDeadZone(it)
                },
                valueRange = 0.05f..0.35f,
                modifier = Modifier.padding(bottom = 8.dp)
            )
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outline)

        SheetValueRow(
            label = "Stick sensitivity",
            value = "${"%.1f".format(settings.stickSensitivity)}×",
            onClick = { expandedSection = if (expandedSection == "sens") null else "sens" }
        )
        if (expandedSection == "sens") {
            Slider(
                value = settings.stickSensitivity,
                onValueChange = viewModel::setStickSensitivity,
                valueRange = 0.5f..2.0f,
                modifier = Modifier.padding(bottom = 8.dp)
            )
        }

        Spacer(Modifier.height(14.dp))
        SheetSectionTitle("Screen")
        SheetValueRow(
            label = "Keep screen on",
            value = if (settings.keepScreenOn) "On" else "Off",
            onClick = { viewModel.setKeepScreenOn(!settings.keepScreenOn) }
        )
        HorizontalDivider(color = MaterialTheme.colorScheme.outline)
        SheetValueRow(
            label = "Show FPS",
            value = if (settings.showFpsBadge) "On" else "Off",
            onClick = { viewModel.setShowFpsBadge(!settings.showFpsBadge) }
        )
        HorizontalDivider(color = MaterialTheme.colorScheme.outline)
        SheetValueRow(
            label = "Left-handed layout",
            value = if (profile.leftHanded) "On" else "Off",
            onClick = { viewModel.setLeftHanded(!profile.leftHanded) }
        )

        Spacer(Modifier.height(14.dp))
        SheetSectionTitle("Connection")
        SheetValueRow(
            label = "Auto-reconnect",
            value = if (settings.autoReconnect) "On" else "Off",
            onClick = { viewModel.setAutoReconnect(!settings.autoReconnect) }
        )
        HorizontalDivider(color = MaterialTheme.colorScheme.outline)
        SheetValueRow(
            label = "Clipboard sync (opt-in)",
            value = if (settings.clipboardSyncEnabled) "On" else "Off",
            onClick = { viewModel.setClipboardSyncEnabled(!settings.clipboardSyncEnabled) }
        )
        if (settings.clipboardSyncEnabled) {
            HorizontalDivider(color = MaterialTheme.colorScheme.outline)
            SheetValueRow(
                label = "Send clipboard now",
                value = "›",
                onClick = { showClipboardDialog = true }
            )
        }

        Spacer(Modifier.height(14.dp))
        SheetSectionTitle("App")
        val updateLabel = when (val st = updateState) {
            is UpdateState.Checking -> "Checking…"
            is UpdateState.Available -> "Install ${st.label} ›"
            is UpdateState.Downloading -> "${(st.progress * 100).roundToInt()}%"
            is UpdateState.UpToDate -> "Up to date ›"
            else -> "›"
        }
        SheetValueRow(
            label = "Check updates",
            value = updateLabel,
            onClick = {
                val st = updateState
                if (st is UpdateState.Available) {
                    viewModel.installUpdate(st.downloadUrl)
                } else {
                    viewModel.checkForUpdates()
                }
            }
        )
        HorizontalDivider(color = MaterialTheme.colorScheme.outline)
        SheetValueRow(
            label = "Help and about",
            value = "›",
            onClick = { onOpenHelpAndAbout?.invoke() }
        )

        Spacer(Modifier.height(16.dp))
    }

    if (showClipboardDialog) {
        AlertDialog(
            onDismissRequest = { showClipboardDialog = false },
            title = { Text("Send clipboard to computer") },
            text = {
                OutlinedTextField(
                    value = clipboardInput,
                    onValueChange = { clipboardInput = it },
                    label = { Text("Text") },
                    modifier = Modifier.fillMaxWidth()
                )
            },
            confirmButton = {
                Button(
                    enabled = clipboardInput.isNotBlank(),
                    onClick = {
                        viewModel.sendClipboard(clipboardInput)
                        clipboardInput = ""
                        showClipboardDialog = false
                    }
                ) { Text("Send") }
            },
            dismissButton = {
                TextButton(onClick = { showClipboardDialog = false }) { Text("Cancel") }
            }
        )
    }
}

@Composable
private fun SheetSectionTitle(title: String) {
    Text(
        text = title,
        style = MaterialTheme.typography.titleSmall,
        fontWeight = FontWeight.Bold,
        color = MaterialTheme.colorScheme.onSurface,
        modifier = Modifier.padding(vertical = 6.dp)
    )
}

@Composable
private fun SheetValueRow(
    label: String,
    value: String,
    onClick: () -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 48.dp)
            .clickable(onClick = onClick),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(label, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
        Text(
            text = value,
            style = MaterialTheme.typography.bodyMedium,
            fontWeight = FontWeight.SemiBold,
            color = AppPalette.IndigoShell
        )
    }
}

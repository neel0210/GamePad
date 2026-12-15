package com.gamepad.remote.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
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
            .background(MaterialTheme.colorScheme.background)
            .padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Box(modifier = Modifier.widthIn(max = 560.dp)) {
            SettingsBottomSheetContent(viewModel = viewModel)
        }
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
    val buildSha = remember { viewModel.currentBuildSha() }
    val ctx = LocalContext.current
    val versionName = remember(ctx) {
        runCatching { ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName }.getOrNull() ?: "0.10"
    }

    var showClipboardDialog by remember { mutableStateOf(false) }
    var clipboardInput by remember { mutableStateOf("") }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 18.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        // Header row
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    "Settings",
                    style = MaterialTheme.typography.titleLarge,
                    color = MaterialTheme.colorScheme.onSurface
                )
                Surface(
                    shape = CircleShape,
                    color = MaterialTheme.colorScheme.surfaceContainerHigh,
                    border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline)
                ) {
                    Text(
                        text = "v$versionName",
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp)
                    )
                }
            }
            if (onDone != null) {
                Surface(
                    shape = RoundedCornerShape(10.dp),
                    color = MaterialTheme.colorScheme.surfaceContainerHigh,
                    border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
                    modifier = Modifier.clickable(onClick = onDone)
                ) {
                    Text(
                        "Done",
                        color = MaterialTheme.colorScheme.primary,
                        fontWeight = FontWeight.SemiBold,
                        style = MaterialTheme.typography.titleSmall,
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 7.dp)
                    )
                }
            }
        }

        // Feel & Tuning
        SettingsGroupHeader("Controller Feel")
        SectionCard {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                SettingToggleRow(
                    title = "Haptic feedback",
                    subtitle = if (settings.vibrationDisabled) "Disabled" else "Vibrate on button press",
                    checked = !settings.vibrationDisabled,
                    onCheckedChange = { viewModel.setVibrationDisabled(!it) }
                )
                if (!settings.vibrationDisabled) {
                    SettingSliderRow(
                        label = "Vibration strength",
                        valueText = "${(settings.hapticStrength * 100).roundToInt()}%",
                        value = settings.hapticStrength,
                        onValueChange = viewModel::setHapticStrength,
                        range = 0.1f..1f
                    )
                }
                HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                SettingSliderRow(
                    label = "Stick & D-Pad dead zone",
                    valueText = "${(settings.stickDeadzone * 100).roundToInt()}%",
                    value = settings.stickDeadzone,
                    onValueChange = {
                        viewModel.setStickDeadzone(it)
                        viewModel.setDeadZone(it)
                    },
                    range = 0.05f..0.35f
                )
                HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                SettingSliderRow(
                    label = "Stick sensitivity",
                    valueText = "${"%.1f".format(settings.stickSensitivity)}×",
                    value = settings.stickSensitivity,
                    onValueChange = viewModel::setStickSensitivity,
                    range = 0.5f..2.0f
                )
            }
        }

        // Screen & Layout
        SettingsGroupHeader("Display & Layout")
        SectionCard {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) {
                SettingToggleRow(
                    title = "Keep screen on",
                    subtitle = "Prevent sleep while controller is open",
                    checked = settings.keepScreenOn,
                    onCheckedChange = viewModel::setKeepScreenOn
                )
                HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                SettingToggleRow(
                    title = "Show FPS counter",
                    subtitle = "Display live frame rate in remote HUD",
                    checked = settings.showFpsBadge,
                    onCheckedChange = viewModel::setShowFpsBadge
                )
                HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                SettingToggleRow(
                    title = "Left-handed layout",
                    subtitle = "Mirror D-Pad and face buttons horizontally",
                    checked = profile.leftHanded,
                    onCheckedChange = viewModel::setLeftHanded
                )
            }
        }

        // Connection
        SettingsGroupHeader("Connection")
        SectionCard {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) {
                SettingToggleRow(
                    title = "Auto-reconnect",
                    subtitle = "Resume session automatically when host wakes",
                    checked = settings.autoReconnect,
                    onCheckedChange = viewModel::setAutoReconnect
                )
                HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                SettingToggleRow(
                    title = "Clipboard sync",
                    subtitle = "Opt-in text sharing to paired PC (4 KB max)",
                    checked = settings.clipboardSyncEnabled,
                    onCheckedChange = viewModel::setClipboardSyncEnabled
                )
                if (settings.clipboardSyncEnabled) {
                    HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .defaultMinSize(minHeight = 48.dp)
                            .clickable { showClipboardDialog = true },
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Send clipboard now", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
                        Text("Send ›", style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.primary)
                    }
                }
            }
        }

        // App & Updates
        SettingsGroupHeader("Updates & Info")
        SectionCard {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                if (!viewModel.updaterEnabled) {
                    Text(
                        "Updates are handled by your app store.",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(vertical = 8.dp)
                    )
                }
                if (viewModel.updaterEnabled) {
                SettingToggleRow(
                    title = "Check for updates automatically",
                    subtitle = "Off by default; no network check on launch",
                    checked = settings.autoUpdateCheck,
                    onCheckedChange = viewModel::setAutoUpdateCheck
                )
                HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .defaultMinSize(minHeight = 52.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            "App updates",
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                        val stText = when (val st = updateState) {
                            is UpdateState.Idle -> "Build $buildSha · GitHub Releases"
                            is UpdateState.Checking -> "Checking GitHub Releases…"
                            is UpdateState.UpToDate -> st.message
                            is UpdateState.Available -> "New version ready: ${st.label}"
                            is UpdateState.Downloading -> "Downloading APK (${(st.progress * 100).roundToInt()}%)…"
                            is UpdateState.InstallPrompted -> st.message
                            is UpdateState.Error -> st.message
                        }
                        val stColor = when (updateState) {
                            is UpdateState.UpToDate, is UpdateState.InstallPrompted -> AppPalette.AppEmeraldBright
                            is UpdateState.Available -> AppPalette.AppGold
                            is UpdateState.Error -> AppPalette.AccentRed
                            else -> MaterialTheme.colorScheme.onSurfaceVariant
                        }
                        Text(stText, style = MaterialTheme.typography.bodySmall, color = stColor)
                    }
                    when (val st = updateState) {
                        is UpdateState.Available -> {
                            Button(
                                onClick = { viewModel.installUpdate(st.downloadUrl) },
                                colors = ButtonDefaults.buttonColors(containerColor = AppPalette.AccentRed, contentColor = Color.White),
                                shape = RoundedCornerShape(10.dp)
                            ) {
                                Text("Install", maxLines = 1)
                            }
                        }
                        is UpdateState.Checking, is UpdateState.Downloading -> Unit
                        else -> {
                            Surface(
                                shape = RoundedCornerShape(10.dp),
                                color = MaterialTheme.colorScheme.surfaceContainerHigh,
                                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
                                modifier = Modifier.clickable { viewModel.checkForUpdates() }
                            ) {
                                Text(
                                    "Check",
                                    style = MaterialTheme.typography.bodySmall,
                                    fontWeight = FontWeight.SemiBold,
                                    color = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp)
                                )
                            }
                        }
                    }
                }
                if (updateState is UpdateState.Downloading) {
                    val prog = (updateState as UpdateState.Downloading).progress
                    LinearProgressIndicator(
                        progress = { prog },
                        modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp)
                    )
                }
                }
                if (onOpenHelpAndAbout != null) {
                    HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .defaultMinSize(minHeight = 48.dp)
                            .clickable(onClick = onOpenHelpAndAbout),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column {
                            Text("Help & About", style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface)
                            Text("FAQ, license & developer repository", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        Text("Open ›", style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.primary)
                    }
                }
            }
        }

        Spacer(Modifier.height(12.dp))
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
private fun SettingsGroupHeader(title: String) {
    Text(
        text = title.uppercase(),
        style = MaterialTheme.typography.labelSmall,
        fontWeight = FontWeight.Bold,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 4.dp)
    )
}

@Composable
private fun SettingToggleRow(
    title: String,
    subtitle: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 56.dp)
            .clickable { onCheckedChange(!checked) }
            .padding(vertical = 8.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(modifier = Modifier.weight(1f).padding(end = 12.dp)) {
            Text(
                text = title,
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurface
            )
            Text(
                text = subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        Switch(checked = checked, onCheckedChange = onCheckedChange)
    }
}

@Composable
private fun SettingSliderRow(
    label: String,
    valueText: String,
    value: Float,
    onValueChange: (Float) -> Unit,
    range: ClosedFloatingPointRange<Float>
) {
    Column(modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                text = label,
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurface
            )
            Surface(
                shape = RoundedCornerShape(8.dp),
                color = MaterialTheme.colorScheme.surfaceContainerHigh,
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline)
            ) {
                Text(
                    text = valueText,
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp)
                )
            }
        }
        Slider(
            value = value,
            onValueChange = onValueChange,
            valueRange = range
        )
    }
}

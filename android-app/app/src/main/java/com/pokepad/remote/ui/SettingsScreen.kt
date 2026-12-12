package com.pokepad.remote.ui

import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.pokepad.remote.data.RemoteTheme
import com.pokepad.remote.gamepad.ConsoleLayoutType
import com.pokepad.remote.gamepad.ControlElementId
import com.pokepad.remote.gamepad.GamepadOverlay
import com.pokepad.remote.gamepad.PokemonProfileCatalog
import com.pokepad.remote.ui.theme.PokePalette
import com.pokepad.remote.ui.theme.RayquazaPalette
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SettingsScreen(viewModel: MainViewModel) {
    val settings by viewModel.settings.collectAsState()
    val profile by viewModel.controllerProfile.collectAsState()
    val activeProfile by viewModel.activePokemonProfile.collectAsState()
    val savedPresets by viewModel.savedPresets.collectAsState()
    var selectedControl by remember { mutableStateOf<ControlElementId?>(null) }
    var showSavePresetDialog by remember { mutableStateOf(false) }
    var presetNameInput by remember { mutableStateOf("") }
    var confirmResetLayout by remember { mutableStateOf(false) }

    BoxWithConstraints(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        val wide = maxWidth >= 640.dp
        val scroll = rememberScrollState()

        @Composable
        fun displayAndBehaviorCard() {
            SectionCard {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("Behavior", style = MaterialTheme.typography.titleSmall)
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Disable vibration")
                        Switch(checked = settings.vibrationDisabled, onCheckedChange = viewModel::setVibrationDisabled)
                    }
                    if (!settings.vibrationDisabled) {
                        Text("Vibration strength: ${(settings.hapticStrength * 100).toInt()}%", style = MaterialTheme.typography.bodySmall)
                        Slider(
                            value = settings.hapticStrength,
                            onValueChange = { viewModel.setHapticStrength(it) },
                            valueRange = 0f..1f
                        )
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Keep screen on")
                        Switch(checked = settings.keepScreenOn, onCheckedChange = viewModel::setKeepScreenOn)
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Fullscreen")
                        Switch(checked = settings.immersiveFullscreen, onCheckedChange = viewModel::setImmersiveFullscreen)
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Show FPS")
                        Switch(checked = settings.showFpsBadge, onCheckedChange = viewModel::setShowFpsBadge)
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Auto-reconnect")
                        Switch(checked = settings.autoReconnect, onCheckedChange = viewModel::setAutoReconnect)
                    }
                    Text("Theme", style = MaterialTheme.typography.titleSmall)
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        RemoteTheme.entries.forEach { t ->
                            FilterChip(
                                selected = settings.remoteTheme == t,
                                onClick = { viewModel.setRemoteTheme(t) },
                                label = { Text(t.label, maxLines = 1) }
                            )
                        }
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("Dynamic color")
                            Switch(checked = settings.dynamicColor, onCheckedChange = viewModel::setDynamicColor)
                        }
                    }
                }
            }
        }

        @Composable
        fun layoutAndProfileCard() {
            SectionCard {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("Layout", style = MaterialTheme.typography.titleSmall)
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        val shortNames = mapOf(
                            ConsoleLayoutType.GB_GBC to "GB / GBC",
                            ConsoleLayoutType.GBA to "GBA",
                            ConsoleLayoutType.NDS to "NDS / 3DS",
                            ConsoleLayoutType.SWITCH to "Switch"
                        )
                        ConsoleLayoutType.entries.forEach { layout ->
                            FilterChip(
                                selected = profile.consoleType == layout,
                                onClick = { viewModel.setConsoleLayout(layout) },
                                label = { Text(shortNames[layout] ?: layout.name, maxLines = 1) }
                            )
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Left-handed")
                        Switch(checked = profile.leftHanded, onCheckedChange = viewModel::setLeftHanded)
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Mirrored")
                        Switch(checked = profile.mirrored, onCheckedChange = viewModel::setMirrored)
                    }

                    Text("Dead zone: ${(profile.deadZone * 100).toInt()}%", style = MaterialTheme.typography.bodySmall)
                    Slider(
                        value = profile.deadZone,
                        onValueChange = viewModel::setDeadZone,
                        valueRange = 0.05f..0.40f
                    )
                    Text("Stick sensitivity: ${"%.2f".format(settings.stickSensitivity)}x", style = MaterialTheme.typography.bodySmall)
                    Slider(
                        value = settings.stickSensitivity,
                        onValueChange = viewModel::setStickSensitivity,
                        valueRange = 0.5f..2.0f
                    )

                    Text("Game profile", style = MaterialTheme.typography.titleSmall)
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        PokemonProfileCatalog.allProfiles.forEach { gp ->
                            FilterChip(
                                selected = activeProfile?.id == gp.id,
                                onClick = { viewModel.selectPokemonGame(gp.title) },
                                label = { Text(gp.title, maxLines = 1) }
                            )
                        }
                    }
                }
            }
        }

        @Composable
        fun layoutEditorBlock() {
            Text("Button positions", style = MaterialTheme.typography.titleSmall)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(220.dp)
                    .background(
                        if (settings.remoteTheme == RemoteTheme.RAYQUAZA) RayquazaPalette.BgDeep else PokePalette.BgDeep,
                        RoundedCornerShape(12.dp)
                    )
                    .border(
                        1.dp,
                        if (settings.remoteTheme == RemoteTheme.RAYQUAZA) RayquazaPalette.CardBorder else PokePalette.CardBorder,
                        RoundedCornerShape(12.dp)
                    )
            ) {
                GamepadOverlay(
                    profile = profile,
                    macroEngine = viewModel.macroEngine,
                    activeGameProfile = activeProfile,
                    remoteTheme = settings.remoteTheme,
                    editMode = true,
                    onPlacementMoved = viewModel::moveControlPlacement,
                    onControlSelected = { selectedControl = it }
                )
            }

            selectedControl?.let { id ->
                val current = profile.placements.firstOrNull { it.id == id }
                if (current != null) {
                    Text(
                        "${id.label} · Scale ${"%.1f".format(current.scale)} · Opacity ${(current.opacity * 100).toInt()}%",
                        style = MaterialTheme.typography.bodySmall
                    )
                    Slider(
                        value = current.scale,
                        onValueChange = { viewModel.updateControlScaleAndOpacity(id, it, current.opacity) },
                        valueRange = 0.6f..1.6f
                    )
                    Slider(
                        value = current.opacity,
                        onValueChange = { viewModel.updateControlScaleAndOpacity(id, current.scale, it) },
                        valueRange = 0.2f..1.0f
                    )
                }
            }
            LayoutPresetControls(
                savedPresets = savedPresets,
                onSaveClick = { showSavePresetDialog = true },
                onResetClick = { confirmResetLayout = true },
                onApplyPreset = viewModel::applyPreset,
                onDeletePreset = viewModel::deletePreset
            )
        }

        if (showSavePresetDialog) {
            AlertDialog(
                onDismissRequest = { showSavePresetDialog = false },
                title = { Text("Save preset") },
                text = {
                    OutlinedTextField(
                        value = presetNameInput,
                        onValueChange = { presetNameInput = it },
                        label = { Text("Preset name") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                },
                confirmButton = {
                    Button(onClick = {
                        viewModel.savePreset(presetNameInput)
                        presetNameInput = ""
                        showSavePresetDialog = false
                    }) { Text("Save", maxLines = 1) }
                },
                dismissButton = {
                    OutlinedButton(onClick = { showSavePresetDialog = false }) { Text("Cancel", maxLines = 1) }
                }
            )
        }

        if (confirmResetLayout) {
            AlertDialog(
                onDismissRequest = { confirmResetLayout = false },
                title = { Text("Reset Button Layout?") },
                text = { Text("Restore default control positions and sizes for the active layout.") },
                confirmButton = {
                    Button(onClick = {
                        viewModel.resetLayout()
                        confirmResetLayout = false
                    }) { Text("Reset", maxLines = 1) }
                },
                dismissButton = {
                    OutlinedButton(onClick = { confirmResetLayout = false }) { Text("Cancel", maxLines = 1) }
                }
            )
        }

        if (wide) {
            Column(
                modifier = Modifier
                    .widthIn(max = 960.dp)
                    .fillMaxSize()
                    .verticalScroll(scroll)
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                PokePadHeader(title = "Settings", statusText = activeProfile?.title)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                    verticalAlignment = Alignment.Top
                ) {
                    Column(
                        modifier = Modifier.weight(0.48f),
                        verticalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        displayAndBehaviorCard()
                    }
                    Column(
                        modifier = Modifier.weight(0.52f),
                        verticalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        layoutAndProfileCard()
                        layoutEditorBlock()
                    }
                }
            }
        } else {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(scroll)
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                PokePadHeader(title = "Settings", statusText = activeProfile?.title)
                displayAndBehaviorCard()
                layoutAndProfileCard()
                layoutEditorBlock()
            }
        }
    }
}

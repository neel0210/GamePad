package com.pokepad.remote.ui

import android.app.Activity
import android.content.pm.ActivityInfo
import android.view.Choreographer
import android.view.WindowManager
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.pokepad.remote.data.RemoteTheme
import com.pokepad.remote.gamepad.GamepadOverlay
import com.pokepad.remote.gamepad.PokemonProfileCatalog
import com.pokepad.remote.ui.theme.PokePalette
import com.pokepad.remote.ui.theme.RayquazaPalette
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun RemoteViewScreen(
    viewModel: MainViewModel,
    onExit: () -> Unit
) {
    val settings by viewModel.settings.collectAsState()
    val context = LocalContext.current
    val activity = context as? Activity

    DisposableEffect(settings.showFpsBadge) {
        if (!settings.showFpsBadge) return@DisposableEffect onDispose {}
        var frameCount = 0
        var lastWindowNs = System.nanoTime()
        val choreographer = Choreographer.getInstance()
        val callback = object : Choreographer.FrameCallback {
            override fun doFrame(frameTimeNanos: Long) {
                frameCount++
                val elapsedNs = frameTimeNanos - lastWindowNs
                if (elapsedNs >= 500_000_000L) {
                    val liveFps = ((frameCount * 1_000_000_000.0) / elapsedNs).toInt().coerceAtLeast(1)
                    viewModel.updateLiveFps(liveFps)
                    frameCount = 0
                    lastWindowNs = frameTimeNanos
                }
                choreographer.postFrameCallback(this)
            }
        }
        choreographer.postFrameCallback(callback)
        onDispose {
            choreographer.removeFrameCallback(callback)
        }
    }

    DisposableEffect(settings.keepScreenOn, settings.immersiveFullscreen) {
        val prevOrientation = activity?.requestedOrientation
        activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        val window = activity?.window
        if (window != null) {
            if (settings.keepScreenOn) {
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
            if (settings.immersiveFullscreen) {
                val controller = WindowCompat.getInsetsController(window, window.decorView)
                controller.systemBarsBehavior =
                    WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                controller.hide(WindowInsetsCompat.Type.systemBars())
            }
        }
        onDispose {
            if (prevOrientation != null) {
                activity?.requestedOrientation = prevOrientation
            } else {
                activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            }
            if (window != null) {
                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                WindowCompat.getInsetsController(window, window.decorView)
                    .show(WindowInsetsCompat.Type.systemBars())
            }
        }
    }

    val isRayquaza = settings.remoteTheme == RemoteTheme.RAYQUAZA
    val remoteBg = if (isRayquaza) RayquazaPalette.BgDeep else PokePalette.BgDeep
    val hudBg = if (isRayquaza) RayquazaPalette.HeaderBg else PokePalette.HeaderBg
    val hudBorder = if (isRayquaza) RayquazaPalette.CardBorder else PokePalette.CardBorder
    val hudText = if (isRayquaza) RayquazaPalette.TextPrimary else PokePalette.TextPrimary
    val fpsColor = if (isRayquaza) RayquazaPalette.GoldRing else PokePalette.PokeEmeraldBright
    val exitBg = if (isRayquaza) RayquazaPalette.CrimsonFin else PokePalette.PokeRedBtn

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(remoteBg)
    ) {
        val controllerProfile by viewModel.controllerProfile.collectAsState()
        val pokemonProfile by viewModel.activePokemonProfile.collectAsState()
        val savedPresets by viewModel.savedPresets.collectAsState()
        var editLayoutMode by remember { mutableStateOf(false) }
        var showSavePresetDialog by remember { mutableStateOf(false) }
        var presetNameInput by remember { mutableStateOf("") }
        GamepadOverlay(
            profile = controllerProfile,
            macroEngine = viewModel.macroEngine,
            activeGameProfile = pokemonProfile,
            remoteTheme = settings.remoteTheme,
            editMode = editLayoutMode,
            onPlacementMoved = viewModel::moveControlPlacement,
            onButtonMaskChanged = viewModel::sendButtonMask,
            onStickChanged = viewModel::sendStickAxes,
            onMouseMove = viewModel::sendMouseMove,
            onMouseClick = viewModel::sendMouseClick,
            onNdsTouch = viewModel::sendNdsTouch,
            onHaptic = { viewModel.triggerHaptic() }
        )

        val stats by viewModel.transportStats.collectAsState()
        var showDebugOverlay by remember { mutableStateOf(false) }
        var showRemoteSettings by remember { mutableStateOf(false) }
        var confirmResetLayout by remember { mutableStateOf(false) }

        if (editLayoutMode) {
            Row(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(12.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Button(
                    onClick = { editLayoutMode = false },
                    colors = ButtonDefaults.buttonColors(containerColor = fpsColor, contentColor = Color(0xFF0A1B14))
                ) {
                    Text("Done", fontWeight = FontWeight.Bold, maxLines = 1)
                }
                OutlinedButton(
                    onClick = { showSavePresetDialog = true },
                    border = BorderStroke(1.dp, hudBorder)
                ) {
                    Text("Save preset", maxLines = 1, color = hudText)
                }
                OutlinedButton(
                    onClick = { confirmResetLayout = true },
                    border = BorderStroke(1.dp, exitBg.copy(alpha = 0.7f))
                ) {
                    Text("Reset", maxLines = 1, color = hudText)
                }
            }
        }

        if (!stats.hostAlive) {
            Row(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 12.dp)
                    .background(PokePalette.PokeRedBtn.copy(alpha = 0.92f), RoundedCornerShape(10.dp))
                    .border(1.dp, PokePalette.PokeGold.copy(alpha = 0.45f), RoundedCornerShape(10.dp))
                    .padding(horizontal = 12.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    "Host not responding — re-scan QR if host restarted",
                    color = Color.White,
                    style = MaterialTheme.typography.labelMedium
                )
            }
        }

        if (showDebugOverlay) {
            Column(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 12.dp)
                    .background(hudBg.copy(alpha = 0.90f), RoundedCornerShape(10.dp))
                    .border(1.dp, hudBorder, RoundedCornerShape(10.dp))
                    .padding(horizontal = 12.dp, vertical = 6.dp)
            ) {
                Text(
                    text = "Transport: Wi-Fi UDP | RTT: ${"%.1f".format(stats.wifiRttMs)} ms",
                    color = fpsColor,
                    style = MaterialTheme.typography.labelSmall
                )
                Text(
                    text = "Display: ${stats.fps} FPS | Link: ${if (stats.hostAlive) "Live" else "Lost"}",
                    color = hudText,
                    style = MaterialTheme.typography.labelSmall
                )
            }
        }

        Row(
            modifier = Modifier
                .align(Alignment.TopEnd)
                .padding(12.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            if (settings.showFpsBadge) {
                Text(
                    text = "${stats.fps} FPS",
                    color = fpsColor,
                    style = MaterialTheme.typography.labelMedium,
                    modifier = Modifier
                        .background(hudBg.copy(alpha = 0.88f), RoundedCornerShape(50))
                        .border(1.dp, hudBorder, RoundedCornerShape(50))
                        .padding(horizontal = 10.dp, vertical = 6.dp)
                )
            }
            IconButton(
                onClick = { showRemoteSettings = true },
                modifier = Modifier
                    .clip(CircleShape)
                    .background(hudBg.copy(alpha = 0.85f))
                    .border(1.dp, hudBorder, CircleShape)
            ) {
                Icon(
                    imageVector = Icons.Default.Settings,
                    contentDescription = "Remote Settings",
                    tint = hudText
                )
            }
            OutlinedButton(
                onClick = { showDebugOverlay = !showDebugOverlay },
                border = BorderStroke(1.dp, hudBorder)
            ) {
                Text(if (showDebugOverlay) "Hide Stats" else "Stats", maxLines = 1, color = hudText)
            }
            Button(
                onClick = {
                    viewModel.disconnect()
                    onExit()
                },
                colors = ButtonDefaults.buttonColors(containerColor = exitBg, contentColor = Color.White)
            ) {
                Text("Exit", maxLines = 1)
            }
        }

        if (showRemoteSettings) {
            AlertDialog(
                onDismissRequest = { showRemoteSettings = false },
                containerColor = if (isRayquaza) RayquazaPalette.CardSurface else PokePalette.CardSurface,
                title = {
                    Text(
                        "Remote settings",
                        color = hudText,
                        fontWeight = FontWeight.SemiBold
                    )
                },
                text = {
                    Column(
                        modifier = Modifier.verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("Disable vibration")
                            Switch(
                                checked = settings.vibrationDisabled,
                                onCheckedChange = viewModel::setVibrationDisabled
                            )
                        }
                        if (!settings.vibrationDisabled) {
                            Text("Vibration strength: ${(settings.hapticStrength * 100).toInt()}%")
                            Slider(
                                value = settings.hapticStrength,
                                onValueChange = viewModel::setHapticStrength,
                                valueRange = 0f..1f
                            )
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("Keep screen on")
                            Switch(
                                checked = settings.keepScreenOn,
                                onCheckedChange = viewModel::setKeepScreenOn
                            )
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("Show FPS on remote")
                            Switch(
                                checked = settings.showFpsBadge,
                                onCheckedChange = viewModel::setShowFpsBadge
                            )
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("Edit button layout")
                            Switch(
                                checked = editLayoutMode,
                                onCheckedChange = {
                                    editLayoutMode = it
                                    if (it) showRemoteSettings = false
                                }
                            )
                        }
                        Text("Remote theme", style = MaterialTheme.typography.labelMedium)
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            RemoteTheme.entries.forEach { t ->
                                FilterChip(
                                    selected = settings.remoteTheme == t,
                                    onClick = { viewModel.setRemoteTheme(t) },
                                    label = { Text(t.label, maxLines = 1) }
                                )
                            }
                        }
                        Text("Stick Deadzone: ${(settings.stickDeadzone * 100).toInt()}%")
                        Slider(
                            value = settings.stickDeadzone,
                            onValueChange = viewModel::setStickDeadzone,
                            valueRange = 0f..0.35f
                        )
                        Text("Stick Sensitivity: ${"%.2f".format(settings.stickSensitivity)}x")
                        Slider(
                            value = settings.stickSensitivity,
                            onValueChange = viewModel::setStickSensitivity,
                            valueRange = 0.5f..2.0f
                        )
                        OutlinedButton(
                            onClick = {
                                val cm = context.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as? android.content.ClipboardManager
                                val clip = cm?.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString().orEmpty()
                                if (clip.isNotBlank()) viewModel.sendClipboard(clip)
                            },
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text("Sync Clipboard to Host", maxLines = 1)
                        }
                        LayoutPresetControls(
                            savedPresets = savedPresets,
                            onSaveClick = { showSavePresetDialog = true },
                            onResetClick = { confirmResetLayout = true },
                            onApplyPreset = viewModel::applyPreset,
                            onDeletePreset = viewModel::deletePreset
                        )
                        val uriHandler = LocalUriHandler.current
                        val buildSha = remember { viewModel.currentBuildSha() }
                        Text("Game Profile", style = MaterialTheme.typography.titleSmall)
                        FlowRow(
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                            verticalArrangement = Arrangement.spacedBy(4.dp)
                        ) {
                            PokemonProfileCatalog.allProfiles.forEach { gp ->
                                FilterChip(
                                    selected = pokemonProfile?.id == gp.id,
                                    onClick = { viewModel.selectPokemonGame(gp.title) },
                                    label = { Text(gp.title, maxLines = 1) }
                                )
                            }
                        }
                        Text("About", style = MaterialTheme.typography.titleSmall)
                        Text(
                            "PokePad Remote 0.1.0 ($buildSha) · By Neel (Neel0210)",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        OutlinedButton(
                            onClick = { uriHandler.openUri(POKEPAD_REPO_URL) },
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text("GitHub: neel0210/GamePad", maxLines = 1)
                        }
                    }
                },
                confirmButton = {
                    Button(onClick = { showRemoteSettings = false }) { Text("Done", maxLines = 1) }
                }
            )
        }

        if (showSavePresetDialog) {
            AlertDialog(
                onDismissRequest = { showSavePresetDialog = false },
                containerColor = if (isRayquaza) RayquazaPalette.CardSurface else PokePalette.CardSurface,
                title = { Text("Save preset", color = hudText) },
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
                    }) {
                        Text("Save", maxLines = 1)
                    }
                },
                dismissButton = {
                    OutlinedButton(onClick = { showSavePresetDialog = false }) {
                        Text("Cancel", maxLines = 1)
                    }
                }
            )
        }

        if (confirmResetLayout) {
            AlertDialog(
                onDismissRequest = { confirmResetLayout = false },
                title = { Text("Reset Button Layout?") },
                text = { Text("Restore default control positions for the active console layout.") },
                confirmButton = {
                    Button(onClick = {
                        viewModel.resetLayout()
                        confirmResetLayout = false
                    }) { Text("Reset") }
                },
                dismissButton = {
                    OutlinedButton(onClick = { confirmResetLayout = false }) { Text("Cancel") }
                }
            )
        }
    }
}

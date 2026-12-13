package com.pokepad.remote.ui

import android.app.Activity
import android.content.pm.ActivityInfo
import android.view.Choreographer
import android.view.WindowManager
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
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
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.pokepad.remote.data.RemoteTheme
import com.pokepad.remote.gamepad.GamepadOverlay
import com.pokepad.remote.gamepad.PokemonProfileCatalog
import com.pokepad.remote.service.ConnectionState
import com.pokepad.remote.ui.theme.PokePalette
import com.pokepad.remote.ui.theme.RayquazaPalette
import kotlin.math.roundToInt

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun RemoteViewScreen(
    viewModel: MainViewModel,
    onExit: () -> Unit
) {
    val settings by viewModel.settings.collectAsState()
    val connState by viewModel.connectionState.collectAsState()
    val stats by viewModel.transportStats.collectAsState()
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
        onDispose { choreographer.removeFrameCallback(callback) }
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
            activity?.requestedOrientation = prevOrientation ?: ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            if (window != null) {
                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                WindowCompat.getInsetsController(window, window.decorView)
                    .show(WindowInsetsCompat.Type.systemBars())
            }
        }
    }

    val isRayquaza = settings.remoteTheme == RemoteTheme.RAYQUAZA
    val remoteBg = if (isRayquaza) RayquazaPalette.BgDeep else PokePalette.IndigoShell
    val pillBg = if (isRayquaza) RayquazaPalette.CardSurfaceElevated else PokePalette.IndigoWell
    val exitBg = if (isRayquaza) RayquazaPalette.CrimsonFin else PokePalette.PokeRedBtn
    val linkLost = !stats.hostAlive || connState != ConnectionState.CONNECTED

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(remoteBg)
    ) {
        val controllerProfile by viewModel.controllerProfile.collectAsState()
        val pokemonProfile by viewModel.activePokemonProfile.collectAsState()
        val savedPresets by viewModel.savedPresets.collectAsState()
        var editLayoutMode by remember { mutableStateOf(false) }
        var showAssistBar by remember { mutableStateOf(false) }
        var showRemoteSettings by remember { mutableStateOf(false) }
        var showSavePresetDialog by remember { mutableStateOf(false) }
        var presetNameInput by remember { mutableStateOf("") }
        var confirmResetLayout by remember { mutableStateOf(false) }

        GamepadOverlay(
            profile = controllerProfile,
            macroEngine = viewModel.macroEngine,
            activeGameProfile = pokemonProfile,
            remoteTheme = settings.remoteTheme,
            editMode = editLayoutMode,
            linkLost = linkLost,
            showAssistBar = showAssistBar,
            onPlacementMoved = viewModel::moveControlPlacement,
            onButtonMaskChanged = viewModel::sendButtonMask,
            onStickChanged = viewModel::sendStickAxes,
            onMouseMove = viewModel::sendMouseMove,
            onMouseClick = viewModel::sendMouseClick,
            onNdsTouch = viewModel::sendNdsTouch,
            onHaptic = { viewModel.triggerHaptic() }
        )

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
                    colors = ButtonDefaults.buttonColors(containerColor = PokePalette.PokeRed, contentColor = Color.White)
                ) {
                    Text("Done", fontWeight = FontWeight.Bold, maxLines = 1)
                }
                OutlinedButton(
                    onClick = { showSavePresetDialog = true },
                    border = BorderStroke(1.dp, Color.White.copy(alpha = 0.4f))
                ) {
                    Text("Save preset", maxLines = 1, color = Color.White)
                }
                OutlinedButton(
                    onClick = { confirmResetLayout = true },
                    border = BorderStroke(1.dp, exitBg.copy(alpha = 0.7f))
                ) {
                    Text("Reset", maxLines = 1, color = Color.White)
                }
            }
        }

        // Top center: live latency pill (taps open quick controller options) or reconnecting banner
        Box(
            modifier = Modifier
                .align(Alignment.TopCenter)
                .padding(top = 12.dp)
                .defaultMinSize(minWidth = 88.dp, minHeight = 48.dp)
                .clickable { showRemoteSettings = true },
            contentAlignment = Alignment.Center
        ) {
            if (linkLost) {
                Row(
                    modifier = Modifier
                        .background(PokePalette.PokeRed, RoundedCornerShape(50))
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Box(modifier = Modifier.size(8.dp).clip(CircleShape).background(Color.White))
                    Text(
                        text = "Reconnecting…",
                        color = Color.White,
                        style = MaterialTheme.typography.labelLarge,
                        fontWeight = FontWeight.SemiBold
                    )
                }
            } else {
                Row(
                    modifier = Modifier
                        .background(pillBg, RoundedCornerShape(50))
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Box(modifier = Modifier.size(8.dp).clip(CircleShape).background(Color.White))
                    val fpsSuffix = if (settings.showFpsBadge) " · ${stats.fps} fps" else ""
                    Text(
                        text = "${stats.wifiRttMs.roundToInt()} ms$fpsSuffix",
                        color = Color.White,
                        style = MaterialTheme.typography.labelLarge,
                        fontWeight = FontWeight.SemiBold
                    )
                }
            }
        }

        // Bottom center: Exit capsule (>= 48dp touch height)
        Box(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = 14.dp)
                .defaultMinSize(minWidth = 88.dp, minHeight = 48.dp)
                .clip(RoundedCornerShape(50))
                .clickable {
                    viewModel.disconnect()
                    onExit()
                },
            contentAlignment = Alignment.Center
        ) {
            Surface(
                color = pillBg,
                shape = RoundedCornerShape(50)
            ) {
                Text(
                    text = "Exit",
                    color = Color.White,
                    fontWeight = FontWeight.SemiBold,
                    style = MaterialTheme.typography.labelLarge,
                    modifier = Modifier.padding(horizontal = 24.dp, vertical = 10.dp)
                )
            }
        }

        if (showRemoteSettings) {
            AlertDialog(
                onDismissRequest = { showRemoteSettings = false },
                containerColor = MaterialTheme.colorScheme.surface,
                title = { Text("Controller options", fontWeight = FontWeight.Bold) },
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
                            Text("Show macro & turbo bar")
                            Switch(checked = showAssistBar, onCheckedChange = { showAssistBar = it })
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
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("Disable vibration")
                            Switch(checked = settings.vibrationDisabled, onCheckedChange = viewModel::setVibrationDisabled)
                        }
                        if (!settings.vibrationDisabled) {
                            Text("Vibration strength: ${(settings.hapticStrength * 100).roundToInt()}%")
                            Slider(value = settings.hapticStrength, onValueChange = viewModel::setHapticStrength, valueRange = 0f..1f)
                        }
                        Text("Theme", style = MaterialTheme.typography.labelMedium)
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            RemoteTheme.entries.forEach { t ->
                                FilterChip(
                                    selected = settings.remoteTheme == t,
                                    onClick = { viewModel.setRemoteTheme(t) },
                                    label = { Text(t.label, maxLines = 1) }
                                )
                            }
                        }
                        Text("Game profile", style = MaterialTheme.typography.labelMedium)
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
                        LayoutPresetControls(
                            savedPresets = savedPresets,
                            onSaveClick = { showSavePresetDialog = true },
                            onResetClick = { confirmResetLayout = true },
                            onApplyPreset = viewModel::applyPreset,
                            onDeletePreset = viewModel::deletePreset
                        )
                        val uriHandler = LocalUriHandler.current
                        val buildSha = remember { viewModel.currentBuildSha() }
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

package com.gamepad.remote.ui

import android.app.Activity
import android.content.pm.ActivityInfo
import android.view.Choreographer
import android.view.WindowManager
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.displayCutoutPadding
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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.ui.window.Dialog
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
import com.gamepad.remote.gamepad.GamepadOverlay
import com.gamepad.remote.gamepad.GameProfileCatalog
import com.gamepad.remote.service.ConnectionState
import com.gamepad.remote.ui.theme.AppPalette
import com.gamepad.remote.update.UpdateState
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
    val updateState by viewModel.updateState.collectAsState()
    val peerVersionNotice by viewModel.peerVersionNotice.collectAsState()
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

    val remoteBg = AppPalette.BgDeep
    val pillBg = AppPalette.CardSurfaceElevated
    val hudBorder = AppPalette.CardBorder
    val exitBg = AppPalette.AccentRedBtn
    val linkLost = !stats.hostAlive || connState != ConnectionState.CONNECTED

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(remoteBg)
            .displayCutoutPadding()
    ) {
        val controllerProfile by viewModel.controllerProfile.collectAsState()
        val licenseState by viewModel.licenseState.collectAsState()
        val accentAllowed = licenseState.isActivated && licenseState.payload?.hasAccentThemesFlag == true
        val effectiveRemoteTheme =
            if (settings.remoteTheme.isAccent && !accentAllowed) com.gamepad.remote.data.RemoteTheme.DEFAULT
            else settings.remoteTheme
        val gameProfile by viewModel.activeGameProfile.collectAsState()
        val savedPresets by viewModel.savedPresets.collectAsState()
        val presetMessage by viewModel.presetMessage.collectAsState()
        var editLayoutMode by remember { mutableStateOf(false) }
        var showAssistBar by remember { mutableStateOf(false) }
        var showRemoteSettings by remember { mutableStateOf(false) }
        var showSavePresetDialog by remember { mutableStateOf(false) }
        var presetNameInput by remember { mutableStateOf("") }
        var presetGameInput by remember { mutableStateOf("") }
        var confirmResetLayout by remember { mutableStateOf(false) }
        var dismissedRemoteUpdateDialog by remember { mutableStateOf(false) }

        androidx.activity.compose.BackHandler {
            if (editLayoutMode) {
                editLayoutMode = false
            } else {
                viewModel.disconnect()
                onExit()
            }
        }

        GamepadOverlay(
            profile = controllerProfile,
            macroEngine = viewModel.macroEngine,
            activeGameProfile = gameProfile,
            remoteTheme = effectiveRemoteTheme,
            editMode = editLayoutMode,
            linkLost = linkLost,
            showAssistBar = showAssistBar,
            onPlacementMoved = viewModel::moveControlPlacement,
            onButtonMaskChanged = viewModel::sendButtonMask,
            onStickChanged = viewModel::sendStickAxes,
            onMouseMove = viewModel::sendMouseMove,
            onMouseClick = viewModel::sendMouseClick,
            onNdsTouch = viewModel::sendNdsTouch,
            onHaptic = viewModel::triggerHaptic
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
                    colors = ButtonDefaults.buttonColors(containerColor = AppPalette.AccentRed, contentColor = Color.White)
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

        // Top-right HUD: live latency pill + Settings + Exit (keeps bottom SELECT/HOME/START unobstructed)
        Row(
            modifier = Modifier
                .align(Alignment.TopEnd)
                .padding(horizontal = 12.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            val dotCol = if (linkLost) AppPalette.AccentRed else AppPalette.AppEmeraldBright
            val fpsSuffix = if (settings.showFpsBadge) " · ${stats.fps} fps" else ""
            Row(
                modifier = Modifier
                    .defaultMinSize(minHeight = 32.dp)
                    .clip(RoundedCornerShape(50))
                    .background(pillBg.copy(alpha = 0.90f))
                    .border(1.dp, hudBorder, RoundedCornerShape(50))
                    .padding(horizontal = 10.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(modifier = Modifier.size(8.dp).clip(CircleShape).background(dotCol))
                val activeRtt = if (stats.activeTransport == com.gamepad.remote.discovery.TransportType.WIFI) {
                    stats.wifiRttMs
                } else {
                    stats.usbRttMs
                }
                Text(
                    text = if (linkLost) "Reconnecting…" else "${activeRtt.roundToInt()} ms$fpsSuffix",
                    color = Color.White,
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.SemiBold
                )
            }
            OutlinedButton(
                onClick = { editLayoutMode = !editLayoutMode },
                contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                modifier = Modifier.defaultMinSize(minWidth = 1.dp, minHeight = 32.dp),
                border = BorderStroke(1.dp, if (editLayoutMode) AppPalette.AccentRed else hudBorder),
                colors = ButtonDefaults.outlinedButtonColors(
                    containerColor = pillBg.copy(alpha = 0.90f),
                    contentColor = Color.White
                )
            ) {
                Text(if (editLayoutMode) "Editing" else "Layout", maxLines = 1, style = MaterialTheme.typography.labelMedium)
            }
            IconButton(
                onClick = { showRemoteSettings = true },
                modifier = Modifier
                    .size(34.dp)
                    .clip(CircleShape)
                    .background(pillBg.copy(alpha = 0.90f))
                    .border(1.dp, hudBorder, CircleShape)
            ) {
                Icon(
                    imageVector = Icons.Default.Settings,
                    contentDescription = "Remote Settings",
                    tint = Color.White,
                    modifier = Modifier.size(18.dp)
                )
            }
            Button(
                onClick = {
                    viewModel.disconnect()
                    onExit()
                },
                contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 12.dp, vertical = 4.dp),
                modifier = Modifier.defaultMinSize(minWidth = 1.dp, minHeight = 32.dp),
                colors = ButtonDefaults.buttonColors(containerColor = exitBg, contentColor = Color.White)
            ) {
                Text("Exit", maxLines = 1, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.labelMedium)
            }
        }

        if (showRemoteSettings) {
            var activeTab by remember { mutableStateOf(0) }
            val tabs = listOf("Controls", "Layout", "Profile")
            Dialog(onDismissRequest = { showRemoteSettings = false }) {
                Surface(
                    shape = RoundedCornerShape(20.dp),
                    color = MaterialTheme.colorScheme.surface,
                    border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
                    modifier = Modifier
                        .fillMaxWidth()
                        .widthIn(max = 520.dp)
                ) {
                    Column(
                        modifier = Modifier.padding(18.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text(
                                "Remote Settings",
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.Bold,
                                color = MaterialTheme.colorScheme.onSurface
                            )
                            Surface(
                                shape = RoundedCornerShape(10.dp),
                                color = MaterialTheme.colorScheme.surfaceContainerHigh,
                                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
                                modifier = Modifier.clickable { showRemoteSettings = false }
                            ) {
                                Text(
                                    "Done",
                                    style = MaterialTheme.typography.labelMedium,
                                    fontWeight = FontWeight.SemiBold,
                                    color = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp)
                                )
                            }
                        }

                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            tabs.forEachIndexed { idx, label ->
                                val selected = activeTab == idx
                                Surface(
                                    modifier = Modifier
                                        .weight(1f)
                                        .clip(RoundedCornerShape(10.dp))
                                        .clickable { activeTab = idx },
                                    shape = RoundedCornerShape(10.dp),
                                    color = if (selected) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainerHigh,
                                    border = BorderStroke(
                                        1.dp,
                                        if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline
                                    )
                                ) {
                                    Text(
                                        text = label,
                                        style = MaterialTheme.typography.labelMedium,
                                        fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                                        color = MaterialTheme.colorScheme.onSurface,
                                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp)
                                    )
                                }
                            }
                        }

                        HorizontalDivider(color = MaterialTheme.colorScheme.outline)

                        Column(
                            modifier = Modifier
                                .height(220.dp)
                                .verticalScroll(rememberScrollState()),
                            verticalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            when (activeTab) {
                                0 -> {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Text("Macro & turbo bar", style = MaterialTheme.typography.bodyMedium)
                                        Switch(checked = showAssistBar, onCheckedChange = { showAssistBar = it })
                                    }
                                    HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Text("Haptic vibration", style = MaterialTheme.typography.bodyMedium)
                                        Switch(
                                            checked = !settings.vibrationDisabled,
                                            onCheckedChange = { viewModel.setVibrationDisabled(!it) }
                                        )
                                    }
                                    if (!settings.vibrationDisabled) {
                                        Text(
                                            "Strength: ${(settings.hapticStrength * 100).roundToInt()}%",
                                            style = MaterialTheme.typography.bodySmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant
                                        )
                                        Slider(
                                            value = settings.hapticStrength,
                                            onValueChange = viewModel::setHapticStrength,
                                            valueRange = 0.1f..1f
                                        )
                                    }
                                }
                                1 -> {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Text("Edit button positions", style = MaterialTheme.typography.bodyMedium)
                                        Switch(
                                            checked = editLayoutMode,
                                            onCheckedChange = {
                                                editLayoutMode = it
                                                if (it) showRemoteSettings = false
                                            }
                                        )
                                    }
                                    HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                                    LayoutPresetControls(
                                        savedPresets = savedPresets,
                                        onSaveClick = { showSavePresetDialog = true },
                                        onResetClick = { confirmResetLayout = true },
                                        onApplyPreset = viewModel::applyPreset,
                                        onDeletePreset = viewModel::deletePreset,
                                        presetMessage = presetMessage,
                                        onDismissPresetMessage = viewModel::clearPresetMessage,
                                        exportFileName = viewModel::presetExportFileName,
                                        onExportPreset = viewModel::exportPreset,
                                        onImportPreset = viewModel::importPreset
                                    )
                                }
                                else -> {
                                    Text("Game profile", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    FlowRow(
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                        verticalArrangement = Arrangement.spacedBy(4.dp)
                                    ) {
                                        GameProfileCatalog.allProfiles.forEach { gp ->
                                            FilterChip(
                                                selected = gameProfile?.id == gp.id,
                                                onClick = { viewModel.selectGame(gp.title) },
                                                label = { Text(gp.title, maxLines = 1) }
                                            )
                                        }
                                    }
                                    HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                                    val uriHandler = LocalUriHandler.current
                                    val buildSha = remember { viewModel.currentBuildSha() }
                                    Text(
                                        "GamePad Remote ($buildSha) · By Neel (Neel0210)",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                    OutlinedButton(
                                        onClick = { uriHandler.openUri(GAMEPAD_REPO_URL) },
                                        modifier = Modifier.fillMaxWidth()
                                    ) {
                                        Text("GitHub: neel0210/GamePad", maxLines = 1)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        if (showSavePresetDialog) {
            AlertDialog(
                onDismissRequest = { showSavePresetDialog = false },
                title = { Text("Save preset") },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(
                            value = presetNameInput,
                            onValueChange = { presetNameInput = it },
                            label = { Text("Preset name") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                        OutlinedTextField(
                            value = presetGameInput,
                            onValueChange = { presetGameInput = it },
                            label = { Text("Bind to game (optional)") },
                            supportingText = { Text("Auto-applies when this game is selected") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                    }
                },
                confirmButton = {
                    Button(onClick = {
                        viewModel.savePreset(presetNameInput, presetGameInput)
                        presetNameInput = ""
                        presetGameInput = ""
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

        val activeUpdate = updateState as? UpdateState.Available
        val showPeerAlert = peerVersionNotice != null
        val showSelfUpdateAlert = !dismissedRemoteUpdateDialog && activeUpdate != null && !showPeerAlert
        if (showPeerAlert) {
            val notice = peerVersionNotice!!
            AlertDialog(
                onDismissRequest = { viewModel.dismissPeerVersionNotice() },
                title = {
                    Text(if (notice.localIsOlder) "Update Remote App?" else "Update Computer Host?")
                },
                text = {
                    Text(
                        if (notice.localIsOlder) {
                            "Remote is v${notice.localVersion}, while Host is v${notice.peerVersion}. Update Remote to stay in sync."
                        } else {
                            "Host app is v${notice.peerVersion}, while Remote is v${notice.localVersion}. Update GamePad Host on your computer."
                        }
                    )
                },
                confirmButton = {
                    if (notice.localIsOlder) {
                        Button(onClick = {
                            if (activeUpdate != null) viewModel.installUpdate(activeUpdate.downloadUrl)
                            else viewModel.checkForUpdates()
                            viewModel.dismissPeerVersionNotice()
                        }) { Text(if (activeUpdate != null) "Update" else "Check") }
                    } else {
                        Button(onClick = { viewModel.dismissPeerVersionNotice() }) { Text("OK") }
                    }
                },
                dismissButton = {
                    if (notice.localIsOlder) {
                        OutlinedButton(onClick = { viewModel.dismissPeerVersionNotice() }) { Text("Later") }
                    }
                }
            )
        } else if (showSelfUpdateAlert) {
            AlertDialog(
                onDismissRequest = { dismissedRemoteUpdateDialog = true },
                title = { Text("Update Available (${activeUpdate!!.label})") },
                text = { Text("A newer version of GamePad Remote is available. Install now?") },
                confirmButton = {
                    Button(onClick = {
                        viewModel.installUpdate(activeUpdate.downloadUrl)
                        dismissedRemoteUpdateDialog = true
                    }) { Text("Update") }
                },
                dismissButton = {
                    OutlinedButton(onClick = { dismissedRemoteUpdateDialog = true }) { Text("Later") }
                }
            )
        }
    }
}

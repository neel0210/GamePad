package com.pokepad.remote.gamepad

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AssistChip
import androidx.compose.material3.AssistChipDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.PointerId
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.pokepad.remote.protocol.TouchEventPayload
import kotlin.math.hypot
import kotlin.math.roundToInt

@Composable
fun GamepadOverlay(
    profile: ControllerProfileConfig,
    macroEngine: MacroEngine,
    activeGameProfile: PokemonGameProfile?,
    editMode: Boolean = false,
    onPlacementMoved: (ControlElementId, Float, Float) -> Unit = { _, _, _ -> },
    onControlSelected: (ControlElementId) -> Unit = {},
    onButtonMaskChanged: (Int) -> Unit = {},
    onNdsTouch: (TouchEventPayload) -> Unit = {},
    onHaptic: () -> Unit = {}
) {
    val placements = remember(profile) {
        ControllerLayoutEngine.applyMirrorOrLeftHanded(
            profile.placements,
            leftHanded = profile.leftHanded,
            mirrored = profile.mirrored
        )
    }
    val pointerAssignments = remember { mutableStateMapOf<PointerId, ControlElementId>() }
    var dpadMask by remember { mutableIntStateOf(0) }
    var buttonsMask by remember { mutableIntStateOf(0) }
    var lastSentMask by remember { mutableIntStateOf(0) }
    var showShortcutWheel by remember { mutableStateOf(false) }
    var lastTouchMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
    var isDimmed by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    LaunchedEffect(lastTouchMs, editMode) {
        if (editMode) {
            isDimmed = false
            return@LaunchedEffect
        }
        isDimmed = false
        kotlinx.coroutines.delay(6_000L)
        isDimmed = true
    }

    BoxWithConstraints(modifier = Modifier.fillMaxSize().clipToBounds()) {
        val density = LocalDensity.current
        val widthPx = with(density) { maxWidth.toPx() }
        val heightPx = with(density) { maxHeight.toPx() }
        val previewScale = if (editMode) (maxHeight.value / 380f).coerceIn(0.45f, 1f) else 1f

        // Multi-touch input surface (handles 5+ simultaneous pointers with no ghost presses)
        Box(
            modifier = Modifier
                .fillMaxSize()
                .pointerInput(placements, editMode, profile.deadZone) {
                    awaitPointerEventScope {
                        while (true) {
                            val event = awaitPointerEvent()
                            lastTouchMs = System.currentTimeMillis()
                            isDimmed = false
                            var nextDpad = 0
                            var nextButtons = 0

                            for (change in event.changes) {
                                if (change.pressed) {
                                    val assigned = pointerAssignments[change.id] ?: run {
                                        val hit = findHitControl(change.position, placements, widthPx, heightPx, density.density)
                                        if (hit != null) {
                                            pointerAssignments[change.id] = hit
                                            if (editMode) onControlSelected(hit) else onHaptic()
                                        }
                                        hit
                                    }

                                    if (assigned != null) {
                                        if (editMode) {
                                            change.consume()
                                            val nx = (change.position.x / widthPx).coerceIn(0.05f, 0.95f)
                                            val ny = (change.position.y / heightPx).coerceIn(0.05f, 0.95f)
                                            onPlacementMoved(assigned, nx, ny)
                                        } else {
                                            val placement = placements.firstOrNull { it.id == assigned }
                                            if (assigned == ControlElementId.DPAD && placement != null) {
                                                val cx = placement.xNorm * widthPx
                                                val cy = placement.yNorm * heightPx
                                                val radius = 64f * placement.scale * density.density
                                                val dx = ((change.position.x - cx) / radius).coerceIn(-1f, 1f)
                                                val dy = ((change.position.y - cy) / radius).coerceIn(-1f, 1f)
                                                nextDpad = nextDpad or ControllerLayoutEngine.resolveDpadMask(dx, dy, profile.deadZone)
                                            } else if (assigned == ControlElementId.NDS_TOUCH && placement != null) {
                                                val boxW = 220f * placement.scale * density.density
                                                val boxH = 165f * placement.scale * density.density
                                                val left = placement.xNorm * widthPx - boxW / 2f
                                                val top = placement.yNorm * heightPx - boxH / 2f
                                                val xNorm = (((change.position.x - left) / boxW).coerceIn(0f, 1f) * 65535f).toInt()
                                                val yNorm = (((change.position.y - top) / boxH).coerceIn(0f, 1f) * 65535f).toInt()
                                                val action = if (!change.previousPressed) TouchEventPayload.ACTION_DOWN else TouchEventPayload.ACTION_MOVE
                                                onNdsTouch(TouchEventPayload(action, change.id.value.toByte(), xNorm, yNorm))
                                            } else if (assigned == ControlElementId.FAST_FORWARD) {
                                                if (!change.previousPressed) macroEngine.toggleFastForward()
                                            } else {
                                                nextButtons = nextButtons or assigned.buttonMask
                                            }
                                        }
                                    }
                                } else {
                                    val prev = pointerAssignments.remove(change.id)
                                    if (!editMode && prev == ControlElementId.NDS_TOUCH) {
                                        onNdsTouch(TouchEventPayload(TouchEventPayload.ACTION_UP, change.id.value.toByte(), 0, 0))
                                    }
                                }
                            }

                            if (!editMode) {
                                dpadMask = nextDpad
                                buttonsMask = nextButtons
                                val combined = macroEngine.composeEffectiveMask(dpadMask or buttonsMask)
                                macroEngine.recordInputSample(dpadMask or buttonsMask)
                                if (combined != lastSentMask) {
                                    lastSentMask = combined
                                    onButtonMaskChanged(combined)
                                }
                            }
                        }
                    }
                }
        ) {
            placements.forEach { p ->
                val baseSizeDp = when (p.id) {
                    ControlElementId.DPAD -> 124.dp
                    ControlElementId.NDS_TOUCH -> 210.dp
                    ControlElementId.START, ControlElementId.SELECT,
                    ControlElementId.FAST_FORWARD, ControlElementId.SAVE_STATE,
                    ControlElementId.LOAD_STATE -> 50.dp
                    else -> 60.dp
                }
                val effectiveScale = p.scale * previewScale
                val isPill = p.id == ControlElementId.START ||
                    p.id == ControlElementId.SELECT ||
                    p.id == ControlElementId.L ||
                    p.id == ControlElementId.R ||
                    p.id == ControlElementId.ZL ||
                    p.id == ControlElementId.ZR
                val itemW = if (isPill) baseSizeDp * effectiveScale * 1.45f else baseSizeDp * effectiveScale
                val itemH = when {
                    p.id == ControlElementId.NDS_TOUCH -> 155.dp * effectiveScale
                    isPill -> baseSizeDp * effectiveScale * 0.68f
                    else -> itemW
                }
                val xPx = (p.xNorm * widthPx - with(density) { itemW.toPx() } / 2f).roundToInt()
                val yPx = (p.yNorm * heightPx - with(density) { itemH.toPx() } / 2f).roundToInt()

                ControlVisual(
                    placement = p,
                    compact = previewScale < 0.75f,
                    modifier = Modifier
                        .offset { IntOffset(xPx, yPx) }
                        .size(itemW, itemH)
                        .alpha(if (isDimmed && !editMode) (p.opacity * 0.45f) else p.opacity)
                )
            }
        }

        if (!editMode) {
            PokemonAssistBar(
                macroEngine = macroEngine,
                activeGameTitle = activeGameProfile?.title,
                showWheel = showShortcutWheel,
                onToggleWheel = { showShortcutWheel = !showShortcutWheel },
                onPlayMacro = {
                    macroEngine.playSteps(scope, macroEngine.getRecordedSteps(), loop = true, onMaskUpdated = onButtonMaskChanged)
                },
                onTriggerShortcut = { shortcut ->
                    val steps = activeGameProfile?.shortcuts?.get(shortcut)
                        ?: PokemonProfileCatalog.allProfiles.first().shortcuts[shortcut].orEmpty()
                    macroEngine.playSteps(scope, steps, loop = false, onMaskUpdated = onButtonMaskChanged)
                    showShortcutWheel = false
                },
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(10.dp)
            )
        }
    }
}

private fun findHitControl(
    pos: Offset,
    placements: List<ControlPlacement>,
    widthPx: Float,
    heightPx: Float,
    density: Float
): ControlElementId? {
    for (p in placements.asReversed()) {
        val cx = p.xNorm * widthPx
        val cy = p.yNorm * heightPx
        if (p.id == ControlElementId.NDS_TOUCH) {
            val halfW = 110f * p.scale * density
            val halfH = 82.5f * p.scale * density
            if (pos.x in (cx - halfW)..(cx + halfW) && pos.y in (cy - halfH)..(cy + halfH)) {
                return p.id
            }
        } else {
            val radius = (if (p.id == ControlElementId.DPAD) 70f else 36f) * p.scale * density
            if (hypot(pos.x - cx, pos.y - cy) <= radius) {
                return p.id
            }
        }
    }
    return null
}

@Composable
private fun ControlVisual(placement: ControlPlacement, compact: Boolean = false, modifier: Modifier = Modifier) {
    when (placement.id) {
        ControlElementId.DPAD -> {
            Canvas(modifier = modifier) {
                val r = size.minDimension / 2f
                // Frosted dark circular well
                drawCircle(
                    brush = Brush.radialGradient(
                        colors = listOf(Color(0xCC1E222A), Color(0x9912151B))
                    )
                )
                drawCircle(
                    color = Color.White.copy(alpha = 0.14f),
                    style = Stroke(width = 1.5f)
                )
                // Unified sculpted cross path (no overlapping center square artifact)
                val cx = size.width / 2f
                val cy = size.height / 2f
                val armHalfW = size.width * 0.145f
                val armHalfL = size.width * 0.39f
                val cross = Path().apply {
                    moveTo(cx - armHalfW, cy - armHalfL)
                    lineTo(cx + armHalfW, cy - armHalfL)
                    lineTo(cx + armHalfW, cy - armHalfW)
                    lineTo(cx + armHalfL, cy - armHalfW)
                    lineTo(cx + armHalfL, cy + armHalfW)
                    lineTo(cx + armHalfW, cy + armHalfW)
                    lineTo(cx + armHalfW, cy + armHalfL)
                    lineTo(cx - armHalfW, cy + armHalfL)
                    lineTo(cx - armHalfW, cy + armHalfW)
                    lineTo(cx - armHalfL, cy + armHalfW)
                    lineTo(cx - armHalfL, cy - armHalfW)
                    lineTo(cx - armHalfW, cy - armHalfW)
                    close()
                }
                drawPath(
                    path = cross,
                    brush = Brush.verticalGradient(
                        colors = listOf(Color(0xFF3A404D), Color(0xFF232730))
                    )
                )
                drawPath(
                    path = cross,
                    color = Color.White.copy(alpha = 0.25f),
                    style = Stroke(width = 1.2f)
                )
                // Subtle center pivot dimple
                drawCircle(
                    color = Color(0xFF171A21),
                    radius = r * 0.16f,
                    center = Offset(cx, cy)
                )
            }
        }
        ControlElementId.NDS_TOUCH -> {
            Box(
                modifier = modifier
                    .background(Color(0x331E293B), RoundedCornerShape(12.dp))
                    .border(1.dp, Color.Cyan.copy(alpha = 0.45f), RoundedCornerShape(12.dp)),
                contentAlignment = Alignment.Center
            ) {
                Text("NDS Touch", color = Color.White.copy(alpha = 0.75f), fontSize = 11.sp)
            }
        }
        else -> {
            val isPill = placement.id == ControlElementId.START ||
                placement.id == ControlElementId.SELECT ||
                placement.id == ControlElementId.L ||
                placement.id == ControlElementId.R ||
                placement.id == ControlElementId.ZL ||
                placement.id == ControlElementId.ZR
            val shape = if (isPill) RoundedCornerShape(50) else CircleShape
            val accentColor = when (placement.id) {
                ControlElementId.A -> Color(0xFFEF5350)
                ControlElementId.B -> Color(0xFFFFCA28)
                ControlElementId.X -> Color(0xFF42A5F5)
                ControlElementId.Y -> Color(0xFF66BB6A)
                else -> Color.White
            }
            Box(
                modifier = modifier
                    .clip(shape)
                    .background(
                        Brush.verticalGradient(
                            colors = listOf(Color(0xCC2C313D), Color(0xCC191C24))
                        )
                    )
                    .border(
                        width = 1.dp,
                        brush = Brush.verticalGradient(
                            colors = listOf(accentColor.copy(alpha = 0.55f), Color.White.copy(alpha = 0.12f))
                        ),
                        shape = shape
                    ),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    text = placement.id.label,
                    color = if (placement.id == ControlElementId.A || placement.id == ControlElementId.B) {
                        accentColor.copy(alpha = 0.95f)
                    } else {
                        Color.White.copy(alpha = 0.90f)
                    },
                    fontSize = if (compact) 8.sp else 12.sp,
                    maxLines = 1,
                    fontWeight = FontWeight.SemiBold,
                    letterSpacing = 0.4.sp
                )
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PokemonAssistBar(
    macroEngine: MacroEngine,
    activeGameTitle: String?,
    showWheel: Boolean,
    onToggleWheel: () -> Unit,
    onPlayMacro: () -> Unit,
    onTriggerShortcut: (PokemonShortcut) -> Unit,
    modifier: Modifier = Modifier
) {
    val assist by macroEngine.assistState.collectAsState()

    Column(modifier = modifier.padding(end = 160.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            activeGameTitle?.let {
                HudPillButton(it, active = true, activeColor = Color(0xFF37474F)) {}
            }
            HudPillButton("Run(B)", active = assist.autoRunHoldB) { macroEngine.toggleAutoRun() }
            HudPillButton("Turbo A", active = assist.turboA) { macroEngine.toggleTurboA() }
            HudPillButton("Shortcuts", active = showWheel) { onToggleWheel() }
            HudPillButton(
                label = if (assist.isRecordingMacro) "Stop Rec" else "Rec",
                active = assist.isRecordingMacro,
                activeColor = Color(0xFFD32F2F)
            ) {
                if (assist.isRecordingMacro) macroEngine.stopRecording() else macroEngine.startRecording()
            }
            if (assist.isPlayingMacro) {
                HudPillButton("Stop Macro", active = true, activeColor = Color(0xFFD32F2F)) {
                    macroEngine.stopPlayback()
                }
            } else if (assist.recordedStepCount > 0 && !assist.isRecordingMacro) {
                HudPillButton("Play (${assist.recordedStepCount})", active = false) { onPlayMacro() }
            }
        }

        if (showWheel) {
            Surface(
                shape = RoundedCornerShape(12.dp),
                color = Color(0xDD171A21)
            ) {
                Row(
                    modifier = Modifier.padding(8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    PokemonShortcut.entries.forEach { sc ->
                        Text(
                            text = sc.label,
                            color = Color.White,
                            modifier = Modifier
                                .background(MaterialTheme.colorScheme.secondaryContainer, RoundedCornerShape(8.dp))
                                .clickable { onTriggerShortcut(sc) }
                                .padding(horizontal = 10.dp, vertical = 6.dp),
                            fontSize = 12.sp
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun HudPillButton(
    label: String,
    active: Boolean,
    activeColor: Color = MaterialTheme.colorScheme.primary,
    onClick: () -> Unit
) {
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(50))
            .background(if (active) activeColor.copy(alpha = 0.90f) else Color(0xBB181B22))
            .border(
                width = 1.dp,
                color = if (active) Color.White.copy(alpha = 0.35f) else Color.White.copy(alpha = 0.16f),
                shape = RoundedCornerShape(50)
            )
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 6.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = label,
            color = Color.White,
            fontSize = 11.sp,
            fontWeight = FontWeight.Medium,
            maxLines = 1
        )
    }
}

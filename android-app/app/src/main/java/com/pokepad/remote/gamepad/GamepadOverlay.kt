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
import androidx.compose.runtime.DisposableEffect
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
import com.pokepad.remote.protocol.ButtonMask
import com.pokepad.remote.protocol.TouchEventPayload
import com.pokepad.remote.ui.theme.PokePalette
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
    onStickChanged: (Short, Short, Short, Short) -> Unit = { _, _, _, _ -> },
    onMouseMove: (Short, Short) -> Unit = { _, _ -> },
    onMouseClick: () -> Unit = {},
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
    var leftStickX by remember { mutableIntStateOf(0) }
    var leftStickY by remember { mutableIntStateOf(0) }
    var rightStickX by remember { mutableIntStateOf(0) }
    var rightStickY by remember { mutableIntStateOf(0) }
    var showShortcutWheel by remember { mutableStateOf(false) }
    var lastTouchMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
    var isDimmed by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    DisposableEffect(Unit) {
        onDispose {
            pointerAssignments.clear()
            if (lastSentMask != 0) {
                lastSentMask = 0
                onButtonMaskChanged(0)
            }
        }
    }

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
                            var nextLx = 0
                            var nextLy = 0
                            var nextRx = 0
                            var nextRy = 0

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
                                            } else if (assigned == ControlElementId.LEFT_STICK && placement != null) {
                                                val cx = placement.xNorm * widthPx
                                                val cy = placement.yNorm * heightPx
                                                val radius = 44f * placement.scale * density.density
                                                val dx = ((change.position.x - cx) / radius).coerceIn(-1f, 1f)
                                                val dy = ((change.position.y - cy) / radius).coerceIn(-1f, 1f)
                                                nextLx = (dx * 32767f).roundToInt().coerceIn(-32767, 32767)
                                                nextLy = (dy * 32767f).roundToInt().coerceIn(-32767, 32767)
                                            } else if (assigned == ControlElementId.RIGHT_STICK && placement != null) {
                                                val cx = placement.xNorm * widthPx
                                                val cy = placement.yNorm * heightPx
                                                val radius = 44f * placement.scale * density.density
                                                val dx = ((change.position.x - cx) / radius).coerceIn(-1f, 1f)
                                                val dy = ((change.position.y - cy) / radius).coerceIn(-1f, 1f)
                                                nextRx = (dx * 32767f).roundToInt().coerceIn(-32767, 32767)
                                                nextRy = (dy * 32767f).roundToInt().coerceIn(-32767, 32767)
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
                                if (nextLx != leftStickX || nextLy != leftStickY || nextRx != rightStickX || nextRy != rightStickY) {
                                    leftStickX = nextLx
                                    leftStickY = nextLy
                                    rightStickX = nextRx
                                    rightStickY = nextRy
                                    onStickChanged(nextLx.toShort(), nextLy.toShort(), nextRx.toShort(), nextRy.toShort())
                                }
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
                    ControlElementId.DPAD -> 118.dp
                    ControlElementId.LEFT_STICK, ControlElementId.RIGHT_STICK -> 88.dp
                    ControlElementId.NDS_TOUCH -> 210.dp
                    ControlElementId.START, ControlElementId.SELECT,
                    ControlElementId.L3, ControlElementId.R3,
                    ControlElementId.HOME,
                    ControlElementId.FAST_FORWARD, ControlElementId.SAVE_STATE,
                    ControlElementId.LOAD_STATE -> 48.dp
                    else -> 58.dp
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
                val isControlPressed = when (p.id) {
                    ControlElementId.DPAD -> dpadMask != 0
                    ControlElementId.LEFT_STICK -> leftStickX != 0 || leftStickY != 0
                    ControlElementId.RIGHT_STICK -> rightStickX != 0 || rightStickY != 0
                    else -> p.id.buttonMask != 0 && (buttonsMask and p.id.buttonMask) != 0
                }
                val stickNorm = when (p.id) {
                    ControlElementId.LEFT_STICK -> Offset(leftStickX / 32767f, leftStickY / 32767f)
                    ControlElementId.RIGHT_STICK -> Offset(rightStickX / 32767f, rightStickY / 32767f)
                    else -> Offset.Zero
                }

                ControlVisual(
                    placement = p,
                    isSwitch = profile.consoleType == ConsoleLayoutType.SWITCH,
                    compact = previewScale < 0.75f,
                    isPressed = isControlPressed,
                    pressedDpadMask = if (p.id == ControlElementId.DPAD) dpadMask else 0,
                    stickOffset = stickNorm,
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
    var bestId: ControlElementId? = null
    var bestScore = Float.MAX_VALUE

    for (p in placements) {
        val cx = p.xNorm * widthPx
        val cy = p.yNorm * heightPx
        val isStick = p.id == ControlElementId.LEFT_STICK || p.id == ControlElementId.RIGHT_STICK
        val isPill = p.id == ControlElementId.START ||
            p.id == ControlElementId.SELECT ||
            p.id == ControlElementId.L ||
            p.id == ControlElementId.R ||
            p.id == ControlElementId.ZL ||
            p.id == ControlElementId.ZR

        val normDist: Float? = when {
            p.id == ControlElementId.NDS_TOUCH -> {
                val halfW = 110f * p.scale * density
                val halfH = 82.5f * p.scale * density
                if (pos.x in (cx - halfW)..(cx + halfW) && pos.y in (cy - halfH)..(cy + halfH)) {
                    maxOf(kotlin.math.abs(pos.x - cx) / halfW, kotlin.math.abs(pos.y - cy) / halfH)
                } else null
            }
            isPill -> {
                val baseDp = if (p.id == ControlElementId.START || p.id == ControlElementId.SELECT) 50f else 60f
                val halfW = (baseDp * 1.45f * 0.5f + 10f) * p.scale * density
                val halfH = (baseDp * 0.68f * 0.5f + 12f) * p.scale * density
                if (pos.x in (cx - halfW)..(cx + halfW) && pos.y in (cy - halfH)..(cy + halfH)) {
                    hypot((pos.x - cx) / halfW, (pos.y - cy) / halfH)
                } else null
            }
            else -> {
                val radius = when {
                    p.id == ControlElementId.DPAD -> 64f
                    isStick -> 50f
                    else -> 40f
                } * p.scale * density
                val d = hypot(pos.x - cx, pos.y - cy)
                if (d <= radius) d / radius else null
            }
        }

        if (normDist != null) {
            // Face/action buttons & D-Pad take priority over analog stick visuals
            val priorityPenalty = if (isStick) 2.0f else 0f
            val score = normDist + priorityPenalty
            if (score < bestScore) {
                bestScore = score
                bestId = p.id
            }
        }
    }
    return bestId
}

@Composable
private fun ControlVisual(
    placement: ControlPlacement,
    isSwitch: Boolean = false,
    compact: Boolean = false,
    isPressed: Boolean = false,
    pressedDpadMask: Int = 0,
    stickOffset: Offset = Offset.Zero,
    modifier: Modifier = Modifier
) {
    when (placement.id) {
        ControlElementId.LEFT_STICK, ControlElementId.RIGHT_STICK -> {
            Canvas(modifier = modifier) {
                val r = size.minDimension / 2f
                val cx = size.width / 2f
                val cy = size.height / 2f
                drawCircle(color = PokePalette.CardSurface.copy(alpha = 0.82f))
                drawCircle(
                    color = if (isPressed) PokePalette.PokeRed.copy(alpha = 0.85f) else PokePalette.CardBorder,
                    style = Stroke(width = if (isPressed) 2f else 1.5f)
                )
                val maxTravel = r * 0.42f
                val kx = cx + stickOffset.x.coerceIn(-1f, 1f) * maxTravel
                val ky = cy + stickOffset.y.coerceIn(-1f, 1f) * maxTravel
                drawCircle(
                    color = if (isPressed) PokePalette.PokeRed.copy(alpha = 0.35f) else PokePalette.CardSurfaceElevated,
                    radius = r * 0.48f,
                    center = Offset(kx, ky)
                )
                drawCircle(
                    color = if (isPressed) PokePalette.PokeRed else PokePalette.TextSecondary.copy(alpha = 0.6f),
                    radius = r * 0.48f,
                    center = Offset(kx, ky),
                    style = Stroke(width = 1.5f)
                )
            }
        }
        ControlElementId.DPAD -> {
            Canvas(modifier = modifier) {
                val r = size.minDimension / 2f
                drawCircle(color = PokePalette.CardSurface.copy(alpha = 0.85f))
                drawCircle(
                    color = if (isPressed) PokePalette.PokeRed.copy(alpha = 0.7f) else PokePalette.CardBorder,
                    style = Stroke(width = if (isPressed) 2f else 1.5f)
                )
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
                drawPath(path = cross, color = PokePalette.CardSurfaceElevated)
                drawPath(
                    path = cross,
                    color = PokePalette.TextPrimary.copy(alpha = 0.14f),
                    style = Stroke(width = 1.2f)
                )
                val pipRadius = r * 0.055f
                val pipDist = armHalfL * 0.72f
                drawCircle(
                    color = if ((pressedDpadMask and ButtonMask.DPAD_UP) != 0) PokePalette.PokeRed else Color.White.copy(alpha = 0.2f),
                    radius = pipRadius,
                    center = Offset(cx, cy - pipDist)
                )
                drawCircle(
                    color = if ((pressedDpadMask and ButtonMask.DPAD_DOWN) != 0) PokePalette.PokeRed else Color.White.copy(alpha = 0.2f),
                    radius = pipRadius,
                    center = Offset(cx, cy + pipDist)
                )
                drawCircle(
                    color = if ((pressedDpadMask and ButtonMask.DPAD_LEFT) != 0) PokePalette.PokeRed else Color.White.copy(alpha = 0.2f),
                    radius = pipRadius,
                    center = Offset(cx - pipDist, cy)
                )
                drawCircle(
                    color = if ((pressedDpadMask and ButtonMask.DPAD_RIGHT) != 0) PokePalette.PokeRed else Color.White.copy(alpha = 0.2f),
                    radius = pipRadius,
                    center = Offset(cx + pipDist, cy)
                )
                drawCircle(
                    color = PokePalette.BgDeep,
                    radius = r * 0.12f,
                    center = Offset(cx, cy)
                )
            }
        }
        ControlElementId.NDS_TOUCH -> {
            Box(
                modifier = modifier
                    .background(PokePalette.CardSurface.copy(alpha = 0.78f), RoundedCornerShape(12.dp))
                    .border(
                        width = 1.dp,
                        color = PokePalette.CardBorder,
                        shape = RoundedCornerShape(12.dp)
                    ),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    "Touch",
                    color = PokePalette.TextMuted,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Medium
                )
            }
        }
        else -> {
            val isPill = placement.id == ControlElementId.START ||
                placement.id == ControlElementId.SELECT ||
                placement.id == ControlElementId.L ||
                placement.id == ControlElementId.R ||
                placement.id == ControlElementId.ZL ||
                placement.id == ControlElementId.ZR
            val shape = if (isPill) RoundedCornerShape(8.dp) else CircleShape
            val accentColor = when (placement.id) {
                ControlElementId.A -> PokePalette.PokeRed
                ControlElementId.B -> PokePalette.PokeGold
                ControlElementId.X -> PokePalette.PokeBlue
                ControlElementId.Y -> PokePalette.PokeEmerald
                else -> PokePalette.TextPrimary
            }
            val fillCol = if (isPressed) {
                accentColor.copy(alpha = 0.28f)
            } else {
                PokePalette.CardSurfaceElevated.copy(alpha = 0.88f)
            }
            val borderCol = if (isPressed) {
                accentColor.copy(alpha = 0.9f)
            } else {
                PokePalette.CardBorder
            }

            val displayLabel = if (isSwitch) {
                when (placement.id) {
                    ControlElementId.START -> "+"
                    ControlElementId.SELECT -> "-"
                    else -> placement.id.label
                }
            } else {
                placement.id.label
            }

            Box(
                modifier = modifier
                    .clip(shape)
                    .background(fillCol)
                    .border(width = if (isPressed) 1.5.dp else 1.dp, color = borderCol, shape = shape),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    text = displayLabel,
                    color = when {
                        isPressed -> Color.White
                        placement.id in listOf(ControlElementId.A, ControlElementId.B, ControlElementId.X, ControlElementId.Y) -> accentColor
                        else -> PokePalette.TextPrimary
                    },
                    fontSize = if (compact) 8.sp else 12.sp,
                    maxLines = 1,
                    fontWeight = FontWeight.SemiBold,
                    letterSpacing = 0.2.sp
                )
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PokemonAssistBar(
    macroEngine: MacroEngine,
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
            HudPillButton(
                label = "Run(B)",
                active = assist.autoRunHoldB,
                activeColor = PokePalette.PokeEmerald
            ) { macroEngine.toggleAutoRun() }
            HudPillButton(
                label = "Turbo A",
                active = assist.turboA,
                activeColor = PokePalette.PokeGold
            ) { macroEngine.toggleTurboA() }
            HudPillButton(
                label = "Shortcuts",
                active = showWheel,
                activeColor = PokePalette.PokeBlue
            ) { onToggleWheel() }
            HudPillButton(
                label = if (assist.isRecordingMacro) "Stop Rec" else "Rec",
                active = assist.isRecordingMacro,
                activeColor = PokePalette.PokeRedBtn
            ) {
                if (assist.isRecordingMacro) macroEngine.stopRecording() else macroEngine.startRecording()
            }
            if (assist.isPlayingMacro) {
                HudPillButton("Stop Macro", active = true, activeColor = PokePalette.PokeRedBtn) {
                    macroEngine.stopPlayback()
                }
            } else if (assist.recordedStepCount > 0 && !assist.isRecordingMacro) {
                HudPillButton("Play (${assist.recordedStepCount})", active = false) { onPlayMacro() }
            }
        }

        if (showWheel) {
            Surface(
                shape = RoundedCornerShape(10.dp),
                color = PokePalette.CardSurface.copy(alpha = 0.96f),
                modifier = Modifier.border(1.dp, PokePalette.CardBorder, RoundedCornerShape(10.dp))
            ) {
                Row(
                    modifier = Modifier.padding(8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    PokemonShortcut.entries.forEach { sc ->
                        Text(
                            text = sc.label,
                            color = PokePalette.TextPrimary,
                            modifier = Modifier
                                .background(PokePalette.CardSurfaceElevated, RoundedCornerShape(6.dp))
                                .border(1.dp, PokePalette.CardBorder, RoundedCornerShape(6.dp))
                                .clickable { onTriggerShortcut(sc) }
                                .padding(horizontal = 10.dp, vertical = 6.dp),
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium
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
    activeColor: Color = PokePalette.PokeRed,
    onClick: () -> Unit
) {
    val textColor = if (active && activeColor == PokePalette.PokeGold) Color(0xFF1F1600) else PokePalette.TextPrimary
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .background(if (active) activeColor else PokePalette.CardSurface.copy(alpha = 0.90f))
            .border(
                width = 1.dp,
                color = if (active) Color.Transparent else PokePalette.CardBorder,
                shape = RoundedCornerShape(8.dp)
            )
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 6.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = label,
            color = textColor,
            fontSize = 11.5.sp,
            fontWeight = FontWeight.Medium,
            maxLines = 1
        )
    }
}

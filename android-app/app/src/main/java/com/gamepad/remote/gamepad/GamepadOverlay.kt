package com.gamepad.remote.gamepad

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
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
import androidx.compose.runtime.rememberUpdatedState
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
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.gamepad.remote.R
import com.gamepad.remote.data.RemoteTheme
import com.gamepad.remote.input.HapticType
import com.gamepad.remote.protocol.ButtonMask
import com.gamepad.remote.protocol.TouchEventPayload
import kotlin.math.hypot
import kotlin.math.roundToInt

private data class OverlayStyle(
    val bgDeep: Color,
    val bgGlow: Color,
    val surface: Color,
    val elevated: Color,
    val border: Color,
    val accent: Color,
    val secondary: Color,
    val onSecondary: Color,
    val highlight: Color,
    val quaternary: Color,
    val textPrimary: Color,
    val textSecondary: Color,
    val textMuted: Color
)

/** Map the skin's pure ARGB palette (see OverlayPalette.kt) to Compose colors. */
private fun styleForTheme(theme: RemoteTheme): OverlayStyle {
    val palette = paletteForTheme(theme)
    return OverlayStyle(
        bgDeep = Color(palette.bgDeep),
        bgGlow = Color(palette.bgGlow),
        surface = Color(palette.surface).copy(alpha = 0.85f),
        elevated = Color(palette.elevated).copy(alpha = 0.86f),
        border = Color(palette.border),
        accent = Color(palette.accent),
        secondary = Color(palette.secondary),
        onSecondary = Color(palette.onSecondary),
        highlight = Color(palette.highlight),
        quaternary = Color(palette.quaternary),
        textPrimary = Color(palette.textPrimary),
        textSecondary = Color(palette.textSecondary),
        textMuted = Color(palette.textMuted)
    )
}

@Composable
fun GamepadOverlay(
    profile: ControllerProfileConfig,
    macroEngine: MacroEngine,
    activeGameProfile: GameProfile?,
    remoteTheme: RemoteTheme = RemoteTheme.DEFAULT,
    editMode: Boolean = false,
    linkLost: Boolean = false,
    showAssistBar: Boolean = false,
    onPlacementMoved: (ControlElementId, Float, Float) -> Unit = { _, _, _ -> },
    onControlSelected: (ControlElementId) -> Unit = {},
    onButtonMaskChanged: (Int) -> Unit = {},
    onStickChanged: (Short, Short, Short, Short) -> Unit = { _, _, _, _ -> },
    onMouseMove: (Short, Short) -> Unit = { _, _ -> },
    onMouseClick: () -> Unit = {},
    onNdsTouch: (TouchEventPayload) -> Unit = {},
    onHaptic: (HapticType) -> Unit = {}
) {
    val style = remember(remoteTheme) { styleForTheme(remoteTheme) }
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
    val assistState by macroEngine.assistState.collectAsState()
    val scope = rememberCoroutineScope()

    // Recompose the effective mask (live + held + turbo + macro) and send it
    // if it changed. Macro playback calls this on every step so playback
    // composes with live input instead of clobbering it with the raw step mask.
    val resyncMask: () -> Unit = {
        val combined = macroEngine.composeEffectiveMask(dpadMask or buttonsMask)
        if (combined != lastSentMask) {
            lastSentMask = combined
            onButtonMaskChanged(combined)
        }
    }

    LaunchedEffect(linkLost) {
        if (linkLost) {
            pointerAssignments.clear()
            dpadMask = 0
            buttonsMask = 0
            leftStickX = 0
            leftStickY = 0
            rightStickX = 0
            rightStickY = 0
            macroEngine.stopPlayback()
            if (lastSentMask != 0) {
                lastSentMask = 0
                onButtonMaskChanged(0)
            }
            onStickChanged(0, 0, 0, 0)
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            pointerAssignments.clear()
            macroEngine.stopPlayback()
            if (lastSentMask != 0) {
                lastSentMask = 0
                onButtonMaskChanged(0)
            }
        }
    }

    LaunchedEffect(assistState.heldButtons, editMode) {
        if (editMode) return@LaunchedEffect
        resyncMask()
    }

    LaunchedEffect(assistState.turboEnabled, assistState.turboButtons, assistState.turboRateHz, editMode) {
        if (editMode) return@LaunchedEffect
        resyncMask()
        if (!assistState.turboEnabled) return@LaunchedEffect
        while (true) {
            kotlinx.coroutines.delay(macroEngine.turboHalfPeriodMs())
            resyncMask()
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
        val viewportScale = ControllerLayoutEngine.viewportScale(maxWidth.value, maxHeight.value, editMode)

        ThemeBackdrop(theme = remoteTheme, style = style, modifier = Modifier.fillMaxSize())

        val latestPlacements by rememberUpdatedState(placements)
        val latestEditMode by rememberUpdatedState(editMode)
        val latestDeadZone by rememberUpdatedState(profile.deadZone)
        val latestMirrorFlip by rememberUpdatedState(profile.leftHanded xor profile.mirrored)
        val latestAssistState by rememberUpdatedState(assistState)
        val latestResyncMask by rememberUpdatedState(resyncMask)
        val latestViewportScale by rememberUpdatedState(viewportScale)

        // Multi-touch input surface (handles 5+ simultaneous pointers with no ghost presses)
        Box(
            modifier = Modifier
                .fillMaxSize()
                .pointerInput(widthPx, heightPx) {
                    awaitPointerEventScope {
                        while (true) {
                            val event = awaitPointerEvent()
                            val currentPlacements = latestPlacements
                            val isEditing = latestEditMode
                            val deadZone = latestDeadZone
                            val activeScale = latestViewportScale
                            val nowMs = System.currentTimeMillis()
                            if (isDimmed || nowMs - lastTouchMs > 1000L) {
                                lastTouchMs = nowMs
                                isDimmed = false
                            }
                            var nextDpad = 0
                            var nextButtons = 0
                            var nextLx = 0
                            var nextLy = 0
                            var nextRx = 0
                            var nextRy = 0

                            for (change in event.changes) {
                                if (change.pressed) {
                                    val assigned = pointerAssignments[change.id] ?: run {
                                        val hit = findHitControl(
                                            change.position,
                                            currentPlacements,
                                            widthPx,
                                            heightPx,
                                            density.density,
                                            activeScale
                                        )
                                        if (hit != null) {
                                            pointerAssignments[change.id] = hit
                                            if (isEditing) onControlSelected(hit) else onHaptic(hapticTypeFor(hit))
                                        }
                                        hit
                                    }

                                    if (assigned != null) {
                                        if (isEditing) {
                                            change.consume()
                                            val rawX = (change.position.x / widthPx).coerceIn(0.05f, 0.95f)
                                            val rawY = (change.position.y / heightPx).coerceIn(0.05f, 0.95f)
                                            val snappedX = (kotlin.math.round(rawX * 40f) / 40f).coerceIn(0.05f, 0.95f)
                                            val nx = if (latestMirrorFlip) (1f - snappedX).coerceIn(0.05f, 0.95f) else snappedX
                                            val ny = (kotlin.math.round(rawY * 40f) / 40f).coerceIn(0.05f, 0.95f)
                                            onPlacementMoved(assigned, nx, ny)
                                        } else {
                                            val placement = currentPlacements.firstOrNull { it.id == assigned }
                                            if (assigned == ControlElementId.DPAD && placement != null) {
                                                val cx = placement.xNorm * widthPx
                                                val cy = placement.yNorm * heightPx
                                                val radius = 64f * placement.scale * activeScale * density.density
                                                val dx = ((change.position.x - cx) / radius).coerceIn(-1f, 1f)
                                                val dy = ((change.position.y - cy) / radius).coerceIn(-1f, 1f)
                                                nextDpad = nextDpad or ControllerLayoutEngine.resolveDpadMask(dx, dy, deadZone)
                                            } else if (assigned == ControlElementId.LEFT_STICK && placement != null) {
                                                val (sx, sy) = resolveStickAxes(
                                                    change.position.x,
                                                    change.position.y,
                                                    placement.xNorm * widthPx,
                                                    placement.yNorm * heightPx,
                                                    48f * placement.scale * activeScale * density.density
                                                )
                                                nextLx = sx
                                                nextLy = sy
                                            } else if (assigned == ControlElementId.RIGHT_STICK && placement != null) {
                                                val (sx, sy) = resolveStickAxes(
                                                    change.position.x,
                                                    change.position.y,
                                                    placement.xNorm * widthPx,
                                                    placement.yNorm * heightPx,
                                                    48f * placement.scale * activeScale * density.density
                                                )
                                                nextRx = sx
                                                nextRy = sy
                                            } else if (assigned == ControlElementId.NDS_TOUCH && placement != null) {
                                                val (boxWDp, boxHDp) = ControllerLayoutEngine.controlSizeDp(
                                                    ControlElementId.NDS_TOUCH,
                                                    placement.scale,
                                                    activeScale
                                                )
                                                val boxW = boxWDp * density.density
                                                val boxH = boxHDp * density.density
                                                val left = placement.xNorm * widthPx - boxW / 2f
                                                val top = placement.yNorm * heightPx - boxH / 2f
                                                val xNorm = (((change.position.x - left) / boxW).coerceIn(0f, 1f) * 65535f).toInt()
                                                val yNorm = (((change.position.y - top) / boxH).coerceIn(0f, 1f) * 65535f).toInt()
                                                val action = if (!change.previousPressed) TouchEventPayload.ACTION_DOWN else TouchEventPayload.ACTION_MOVE
                                                onNdsTouch(TouchEventPayload(action, change.id.value.toByte(), xNorm, yNorm))
                                            } else if (assigned == ControlElementId.FAST_FORWARD) {
                                                if (!change.previousPressed) macroEngine.toggleFastForward()
                                            } else if (assigned.buttonMask != 0 &&
                                                assigned.buttonMask == latestAssistState.macroBindMask
                                            ) {
                                                // Bound macro button: press toggles playback
                                                // (press again to cancel) and does not send
                                                // its own button mask.
                                                if (!change.previousPressed) {
                                                    if (latestAssistState.isPlayingMacro) {
                                                        macroEngine.stopPlayback()
                                                        latestResyncMask()
                                                    } else {
                                                        macroEngine.playRecorded(scope) { latestResyncMask() }
                                                    }
                                                }
                                            } else {
                                                nextButtons = nextButtons or assigned.buttonMask
                                            }
                                        }
                                    }
                                } else {
                                    val prev = pointerAssignments.remove(change.id)
                                    if (!isEditing && prev == ControlElementId.NDS_TOUCH) {
                                        onNdsTouch(TouchEventPayload(TouchEventPayload.ACTION_UP, change.id.value.toByte(), 0, 0))
                                    }
                                }
                            }

                            if (!isEditing) {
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
            val compact = viewportScale < 0.78f
            placements.forEach { p ->
                val (wDp, hDp) = ControllerLayoutEngine.controlSizeDp(p.id, p.scale, viewportScale)
                val itemW = wDp.dp
                val itemH = hDp.dp
                val itemWPx = with(density) { itemW.toPx() }
                val itemHPx = with(density) { itemH.toPx() }
                val xPx = (p.xNorm * widthPx - itemWPx / 2f)
                    .roundToInt()
                    .coerceIn(0, (widthPx - itemWPx).roundToInt().coerceAtLeast(0))
                val yPx = (p.yNorm * heightPx - itemHPx / 2f)
                    .roundToInt()
                    .coerceIn(0, (heightPx - itemHPx).roundToInt().coerceAtLeast(0))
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
                    style = style,
                    compact = compact,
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

        if (!editMode && showAssistBar) {
            GameAssistBar(
                macroEngine = macroEngine,
                style = style,
                showWheel = showShortcutWheel,
                onToggleWheel = { showShortcutWheel = !showShortcutWheel },
                onPlayMacro = {
                    macroEngine.playRecorded(scope) { resyncMask() }
                },
                onStopMacro = {
                    macroEngine.stopPlayback()
                    resyncMask()
                },
                onTriggerShortcut = { shortcut ->
                    val steps = activeGameProfile?.shortcuts?.get(shortcut)
                        ?: GameProfileCatalog.allProfiles.first().shortcuts[shortcut].orEmpty()
                    macroEngine.playSteps(scope, steps, loop = false) { resyncMask() }
                    showShortcutWheel = false
                },
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(10.dp)
            )
        }
    }
}

private fun hapticTypeFor(id: ControlElementId): HapticType = when (id) {
    ControlElementId.L, ControlElementId.R,
    ControlElementId.ZL, ControlElementId.ZR -> HapticType.TRIGGER
    ControlElementId.DPAD -> HapticType.DPAD
    ControlElementId.L3, ControlElementId.R3 -> HapticType.STICK_CLICK
    else -> HapticType.FACE
}

private fun resolveStickAxes(
    posX: Float,
    posY: Float,
    cx: Float,
    cy: Float,
    radius: Float
): Pair<Int, Int> {
    if (radius <= 0f) return 0 to 0
    val rawDx = (posX - cx) / radius
    val rawDy = (posY - cy) / radius
    val mag = hypot(rawDx, rawDy)
    val dx = if (mag > 1f) rawDx / mag else rawDx
    val dy = if (mag > 1f) rawDy / mag else rawDy
    return (dx * 32767f).roundToInt().coerceIn(-32767, 32767) to
        (dy * 32767f).roundToInt().coerceIn(-32767, 32767)
}

private fun findHitControl(
    pos: Offset,
    placements: List<ControlPlacement>,
    widthPx: Float,
    heightPx: Float,
    density: Float,
    viewportScale: Float
): ControlElementId? {
    var bestId: ControlElementId? = null
    var bestScore = Float.MAX_VALUE

    for (p in placements) {
        val (wDp, hDp) = ControllerLayoutEngine.controlSizeDp(p.id, p.scale, viewportScale)
        val wPx = wDp * density
        val hPx = hDp * density
        val cx = (p.xNorm * widthPx).coerceIn(wPx / 2f, (widthPx - wPx / 2f).coerceAtLeast(wPx / 2f))
        val cy = (p.yNorm * heightPx).coerceIn(hPx / 2f, (heightPx - hPx / 2f).coerceAtLeast(hPx / 2f))
        val isStick = p.id == ControlElementId.LEFT_STICK || p.id == ControlElementId.RIGHT_STICK
        val isPill = p.id == ControlElementId.START ||
            p.id == ControlElementId.SELECT ||
            p.id == ControlElementId.L ||
            p.id == ControlElementId.R ||
            p.id == ControlElementId.ZL ||
            p.id == ControlElementId.ZR

        val normDist: Float? = when {
            p.id == ControlElementId.NDS_TOUCH -> {
                val halfW = wPx / 2f
                val halfH = hPx / 2f
                if (pos.x in (cx - halfW)..(cx + halfW) && pos.y in (cy - halfH)..(cy + halfH)) {
                    maxOf(kotlin.math.abs(pos.x - cx) / halfW, kotlin.math.abs(pos.y - cy) / halfH)
                } else null
            }
            isPill -> {
                val halfW = wPx / 2f + 6f * density
                val halfH = hPx / 2f + 8f * density
                if (pos.x in (cx - halfW)..(cx + halfW) && pos.y in (cy - halfH)..(cy + halfH)) {
                    hypot((pos.x - cx) / halfW, (pos.y - cy) / halfH)
                } else null
            }
            else -> {
                val radius = (maxOf(wPx, hPx) / 2f) + (if (isStick) 10f else 6f) * density
                val d = hypot(pos.x - cx, pos.y - cy)
                if (d <= radius) d / radius else null
            }
        }

        if (normDist != null) {
            val priorityPenalty = if (isStick) 0.12f else 0f
            val score = normDist + priorityPenalty
            if (score < bestScore) {
                bestScore = score
                bestId = p.id
            }
        }
    }
    return bestId
}

internal fun pokemonBackdropRes(theme: RemoteTheme): Int? = when (theme) {
    RemoteTheme.POKE_PIKACHU -> R.drawable.bg_poke_pikachu
    RemoteTheme.POKE_CHARIZARD -> R.drawable.bg_poke_charizard
    RemoteTheme.POKE_GENGAR -> R.drawable.bg_poke_gengar
    RemoteTheme.POKE_UMBREON -> R.drawable.bg_poke_umbreon
    RemoteTheme.POKE_RAYQUAZA -> R.drawable.bg_poke_rayquaza
    RemoteTheme.POKE_MEWTWO -> R.drawable.bg_poke_mewtwo
    RemoteTheme.POKE_GRENINJA -> R.drawable.bg_poke_greninja
    RemoteTheme.POKE_LUCARIO -> R.drawable.bg_poke_lucario
    RemoteTheme.POKE_SYLVEON -> R.drawable.bg_poke_sylveon
    RemoteTheme.POKE_GIRATINA -> R.drawable.bg_poke_giratina
    else -> null
}

/**
 * Skin backdrop: Pokémon Edition themes render full-bleed dark-vignetted artwork
 * behind the remote controls; core themes draw gradient + accent glows + dot grid.
 */
@Composable
private fun ThemeBackdrop(
    theme: RemoteTheme,
    style: OverlayStyle,
    modifier: Modifier = Modifier
) {
    val bgRes = pokemonBackdropRes(theme)
    if (bgRes != null) {
        Box(modifier = modifier.background(style.bgDeep)) {
            Image(
                painter = painterResource(id = bgRes),
                contentDescription = theme.label,
                contentScale = ContentScale.Crop,
                modifier = Modifier
                    .fillMaxSize()
                    .alpha(0.84f)
            )
            // Edge darkening + subtle bottom scrim keeps translucent controls legible.
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(
                        Brush.verticalGradient(
                            colors = listOf(
                                style.bgDeep.copy(alpha = 0.42f),
                                style.bgDeep.copy(alpha = 0.14f),
                                style.bgDeep.copy(alpha = 0.50f)
                            )
                        )
                    )
            )
        }
        return
    }
    Canvas(modifier = modifier.background(style.bgDeep)) {
        // Vertical wash: deep base rising to the skin's glow tone, then back
        // down so controls at both edges sit on the darkest tone.
        drawRect(
            brush = Brush.verticalGradient(
                colors = listOf(style.bgDeep, style.bgGlow, style.bgDeep)
            )
        )
        // Soft accent glows in opposite corners.
        val glowRadius = size.maxDimension * 0.55f
        drawCircle(
            brush = Brush.radialGradient(
                colors = listOf(style.accent.copy(alpha = 0.16f), Color.Transparent),
                center = Offset(size.width * 0.12f, size.height * 0.08f),
                radius = glowRadius
            ),
            radius = glowRadius,
            center = Offset(size.width * 0.12f, size.height * 0.08f)
        )
        drawCircle(
            brush = Brush.radialGradient(
                colors = listOf(style.secondary.copy(alpha = 0.12f), Color.Transparent),
                center = Offset(size.width * 0.92f, size.height * 0.95f),
                radius = glowRadius
            ),
            radius = glowRadius,
            center = Offset(size.width * 0.92f, size.height * 0.95f)
        )
        // Subtle dot grid for texture under the controls.
        val spacing = 36f
        val dotColor = style.textPrimary.copy(alpha = 0.05f)
        var y = spacing / 2f
        while (y < size.height) {
            var x = spacing / 2f
            while (x < size.width) {
                drawCircle(color = dotColor, radius = 1.6f, center = Offset(x, y))
                x += spacing
            }
            y += spacing
        }
    }
}

@Composable
private fun ControlVisual(
    placement: ControlPlacement,
    style: OverlayStyle,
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
                drawCircle(color = style.surface.copy(alpha = 0.86f))
                drawCircle(
                    color = if (isPressed) style.secondary.copy(alpha = 0.9f) else style.border,
                    style = Stroke(width = if (isPressed) 2f else 1.5f)
                )
                val maxTravel = r * 0.42f
                val kx = cx + stickOffset.x.coerceIn(-1f, 1f) * maxTravel
                val ky = cy + stickOffset.y.coerceIn(-1f, 1f) * maxTravel
                drawCircle(
                    color = if (isPressed) style.accent.copy(alpha = 0.35f) else style.elevated,
                    radius = r * 0.48f,
                    center = Offset(kx, ky)
                )
                drawCircle(
                    color = if (isPressed) style.secondary else style.textSecondary.copy(alpha = 0.65f),
                    radius = r * 0.48f,
                    center = Offset(kx, ky),
                    style = Stroke(width = 1.6f)
                )
            }
        }
        ControlElementId.DPAD -> {
            val cross = remember { Path() }
            Canvas(modifier = modifier) {
                val r = size.minDimension / 2f
                drawCircle(color = style.surface.copy(alpha = 0.86f))
                drawCircle(
                    color = if (isPressed) style.secondary.copy(alpha = 0.85f) else style.border,
                    style = Stroke(width = if (isPressed) 2f else 1.5f)
                )
                val cx = size.width / 2f
                val cy = size.height / 2f
                val armHalfW = size.width * 0.145f
                val armHalfL = size.width * 0.39f
                cross.reset()
                cross.apply {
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
                drawPath(path = cross, color = style.elevated)
                drawPath(
                    path = cross,
                    color = style.textPrimary.copy(alpha = 0.16f),
                    style = Stroke(width = 1.2f)
                )
                val pipRadius = r * 0.055f
                val pipDist = armHalfL * 0.72f
                drawCircle(
                    color = if ((pressedDpadMask and ButtonMask.DPAD_UP) != 0) style.secondary else Color.White.copy(alpha = 0.22f),
                    radius = pipRadius,
                    center = Offset(cx, cy - pipDist)
                )
                drawCircle(
                    color = if ((pressedDpadMask and ButtonMask.DPAD_DOWN) != 0) style.secondary else Color.White.copy(alpha = 0.22f),
                    radius = pipRadius,
                    center = Offset(cx, cy + pipDist)
                )
                drawCircle(
                    color = if ((pressedDpadMask and ButtonMask.DPAD_LEFT) != 0) style.secondary else Color.White.copy(alpha = 0.22f),
                    radius = pipRadius,
                    center = Offset(cx - pipDist, cy)
                )
                drawCircle(
                    color = if ((pressedDpadMask and ButtonMask.DPAD_RIGHT) != 0) style.secondary else Color.White.copy(alpha = 0.22f),
                    radius = pipRadius,
                    center = Offset(cx + pipDist, cy)
                )
                drawCircle(
                    color = style.bgDeep,
                    radius = r * 0.12f,
                    center = Offset(cx, cy)
                )
            }
        }
        ControlElementId.NDS_TOUCH -> {
            Box(
                modifier = modifier
                    .background(style.surface.copy(alpha = 0.78f), RoundedCornerShape(12.dp))
                    .border(
                        width = 1.dp,
                        color = style.border,
                        shape = RoundedCornerShape(12.dp)
                    ),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    "Touch",
                    color = style.textMuted,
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
                ControlElementId.A -> style.highlight
                ControlElementId.B -> style.secondary
                ControlElementId.X -> style.accent
                ControlElementId.Y -> style.quaternary
                ControlElementId.L3, ControlElementId.R3 -> style.secondary
                else -> style.textPrimary
            }
            val fillCol = if (isPressed) {
                accentColor.copy(alpha = 0.30f)
            } else {
                style.elevated.copy(alpha = 0.90f)
            }
            val borderCol = when {
                isPressed -> accentColor.copy(alpha = 0.95f)
                placement.id in listOf(
                    ControlElementId.A,
                    ControlElementId.B,
                    ControlElementId.X,
                    ControlElementId.Y,
                    ControlElementId.L3,
                    ControlElementId.R3
                ) -> accentColor.copy(alpha = 0.55f)
                else -> style.border
            }

            Box(
                modifier = modifier
                    .clip(shape)
                    .background(fillCol)
                    .border(width = if (isPressed) 1.5.dp else 1.dp, color = borderCol, shape = shape),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    text = placement.id.label,
                    color = when {
                        isPressed -> Color.White
                        placement.id in listOf(
                            ControlElementId.A,
                            ControlElementId.B,
                            ControlElementId.X,
                            ControlElementId.Y,
                            ControlElementId.L3,
                            ControlElementId.R3
                        ) -> accentColor
                        else -> style.textPrimary
                    },
                    fontSize = if (compact) 7.5.sp else 10.5.sp,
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
private fun GameAssistBar(
    macroEngine: MacroEngine,
    style: OverlayStyle,
    showWheel: Boolean,
    onToggleWheel: () -> Unit,
    onPlayMacro: () -> Unit,
    onStopMacro: () -> Unit,
    onTriggerShortcut: (GameShortcut) -> Unit,
    modifier: Modifier = Modifier
) {
    val assist by macroEngine.assistState.collectAsState()
    var showConfig by remember { mutableStateOf(false) }

    Column(modifier = modifier.padding(end = 160.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            HudPillButton(
                label = "Dash(L3)",
                active = assist.autoDashHoldL3,
                activeColor = style.quaternary,
                style = style
            ) { macroEngine.toggleDashL3() }
            HudPillButton(
                label = "Run(B)",
                active = assist.autoRunHoldB,
                activeColor = style.accent,
                style = style
            ) { macroEngine.toggleAutoRun() }
            HudPillButton(
                label = if (assist.turboButtons == setOf(ButtonMask.A)) "Turbo A" else "Turbo",
                active = assist.turboEnabled,
                activeColor = style.secondary,
                style = style
            ) { macroEngine.toggleTurbo() }
            HudPillButton(
                label = "Config",
                active = showConfig,
                activeColor = style.accent,
                style = style
            ) { showConfig = !showConfig }
            HudPillButton(
                label = "Shortcuts",
                active = showWheel,
                activeColor = style.accent,
                style = style
            ) { onToggleWheel() }
            HudPillButton(
                label = if (assist.isRecordingMacro) "Stop Rec" else "Rec",
                active = assist.isRecordingMacro,
                activeColor = style.highlight,
                style = style
            ) {
                if (assist.isRecordingMacro) macroEngine.stopRecording() else macroEngine.startRecording()
            }
            if (assist.isPlayingMacro) {
                HudPillButton("Stop Macro", active = true, activeColor = style.highlight, style = style) {
                    onStopMacro()
                }
            } else if (assist.recordedStepCount > 0 && !assist.isRecordingMacro) {
                HudPillButton("Play (${assist.recordedStepCount})", active = false, style = style) { onPlayMacro() }
                HudPillButton(
                    label = "Loop",
                    active = assist.macroLoop,
                    activeColor = style.quaternary,
                    style = style
                ) { macroEngine.toggleMacroLoop() }
            }
        }

        if (showWheel) {
            Surface(
                shape = RoundedCornerShape(10.dp),
                color = style.surface.copy(alpha = 0.96f),
                modifier = Modifier.border(1.dp, style.border, RoundedCornerShape(10.dp))
            ) {
                Row(
                    modifier = Modifier.padding(8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    GameShortcut.entries.forEach { sc ->
                        Text(
                            text = sc.label,
                            color = style.textPrimary,
                            modifier = Modifier
                                .background(style.elevated, RoundedCornerShape(6.dp))
                                .border(1.dp, style.border, RoundedCornerShape(6.dp))
                                .clickable { onTriggerShortcut(sc) }
                                .padding(horizontal = 10.dp, vertical = 6.dp),
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium
                        )
                    }
                }
            }
        }

        if (showConfig) {
            AssistConfigPanel(macroEngine = macroEngine, style = style)
        }
    }
}

private val ASSIST_BUTTONS: List<Pair<String, Int>> = listOf(
    "A" to ButtonMask.A, "B" to ButtonMask.B, "X" to ButtonMask.X, "Y" to ButtonMask.Y,
    "L" to ButtonMask.L, "R" to ButtonMask.R, "ZL" to ButtonMask.ZL, "ZR" to ButtonMask.ZR,
    "L3" to ButtonMask.L3, "R3" to ButtonMask.R3
)

/**
 * Per-button turbo / toggle-hold / macro-bind configuration. Turbo set and
 * rate, macro loop and bind persist via [MacroEngine]'s store; toggle-held
 * buttons are session-only.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun AssistConfigPanel(macroEngine: MacroEngine, style: OverlayStyle) {
    val assist by macroEngine.assistState.collectAsState()
    Surface(
        shape = RoundedCornerShape(10.dp),
        color = style.surface.copy(alpha = 0.96f),
        modifier = Modifier.border(1.dp, style.border, RoundedCornerShape(10.dp))
    ) {
        Column(modifier = Modifier.padding(8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            AssistConfigRow(label = "Turbo", style = style) {
                ASSIST_BUTTONS.forEach { (label, mask) ->
                    HudPillButton(label, active = mask in assist.turboButtons, activeColor = style.secondary, style = style) {
                        macroEngine.toggleTurboButton(mask)
                    }
                }
                HudPillButton("${assist.turboRateHz} Hz", active = false, style = style) {
                    macroEngine.cycleTurboRate()
                }
            }
            AssistConfigRow(label = "Hold", style = style) {
                ASSIST_BUTTONS.forEach { (label, mask) ->
                    HudPillButton(label, active = mask in assist.heldButtons, activeColor = style.accent, style = style) {
                        macroEngine.toggleHeldButton(mask)
                    }
                }
            }
            AssistConfigRow(label = "Macro key", style = style) {
                HudPillButton("None", active = assist.macroBindMask == 0, activeColor = style.quaternary, style = style) {
                    macroEngine.setMacroBind(0)
                }
                ASSIST_BUTTONS.forEach { (label, mask) ->
                    HudPillButton(label, active = assist.macroBindMask == mask, activeColor = style.quaternary, style = style) {
                        macroEngine.setMacroBind(mask)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun AssistConfigRow(
    label: String,
    style: OverlayStyle,
    content: @Composable () -> Unit
) {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(
            text = label,
            color = style.textSecondary,
            fontSize = 11.sp,
            fontWeight = FontWeight.Medium,
            modifier = Modifier.size(width = 62.dp, height = 20.dp)
        )
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp)
        ) { content() }
    }
}

@Composable
private fun HudPillButton(
    label: String,
    active: Boolean,
    style: OverlayStyle,
    activeColor: Color = style.accent,
    onClick: () -> Unit
) {
    // Secondary fills (gold/amber/sky) are light in every skin, so they
    // take the palette's dark onSecondary text instead of near-white.
    val textColor = if (active && activeColor == style.secondary) {
        style.onSecondary
    } else {
        style.textPrimary
    }
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .background(if (active) activeColor else style.surface.copy(alpha = 0.90f))
            .border(
                width = 1.dp,
                color = if (active) Color.Transparent else style.border,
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

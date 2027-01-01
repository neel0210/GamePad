package com.gamepad.remote.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableFloatState
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.ContentTransform
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.TextButton
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import com.gamepad.remote.ui.theme.AppPalette
import com.gamepad.remote.ui.theme.Motion
import com.gamepad.remote.ui.theme.rememberReducedMotion
import androidx.compose.ui.graphics.graphicsLayer
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Shared mobile UI patterns (tab bar, speed dial, skeleton, toast, stepper,
 * swipe actions) in the jet-black / gradient-glass visual direction.
 * Pure presentation: every action is wired by the caller to real state.
 */

/** Staggered entrance: fade (+ tiny scale), [Motion.STAGGER_MS] per index. Reduced motion: fade only. */
@Composable
internal fun Modifier.entrance(index: Int): Modifier {
    val reduced = rememberReducedMotion()
    var visible by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        delay(index * Motion.STAGGER_MS.toLong())
        visible = true
    }
    val alpha by animateFloatAsState(
        targetValue = if (visible) 1f else 0f,
        animationSpec = Motion.fade(reduced),
        label = "entranceAlpha"
    )
    val scale by animateFloatAsState(
        targetValue = if (visible || reduced) 1f else 0.98f,
        animationSpec = Motion.large(),
        label = "entranceScale"
    )
    return this.graphicsLayer { this.alpha = alpha; scaleX = scale; scaleY = scale }
}

/**
 * Press feedback: shrinks to [Motion.PRESS_SCALE] the moment the finger goes down
 * (not on release) and springs back; interruptible from the current value.
 */
@Composable
internal fun Modifier.pressScale(interactionSource: MutableInteractionSource): Modifier {
    val reduced = rememberReducedMotion()
    val pressed by interactionSource.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed && !reduced) Motion.PRESS_SCALE else 1f,
        animationSpec = Motion.press(),
        label = "pressScale"
    )
    val alpha by animateFloatAsState(
        targetValue = if (pressed && reduced) 0.7f else 1f,
        animationSpec = Motion.fade(true),
        label = "pressAlpha"
    )
    return this.graphicsLayer { scaleX = scale; scaleY = scale; this.alpha = alpha }
}

/** Flat brand icon tile (no AI-slop gradient): uses the first brand colour fill + clean 1 dp border. */
@Composable
internal fun GradientIconTile(
    icon: ImageVector,
    colors: List<Color>,
    contentDescription: String?,
    modifier: Modifier = Modifier,
    tileSize: Dp = 44.dp,
    iconSize: Dp = 22.dp
) {
    val fill = colors.firstOrNull() ?: AppPalette.IndigoShell
    val border = if (fill == AppPalette.IndigoShell) AppPalette.IndigoPill else fill.copy(alpha = 0.55f)
    Box(
        modifier = modifier
            .size(tileSize)
            .clip(RoundedCornerShape(tileSize * 0.30f))
            .background(fill)
            .border(1.dp, border, RoundedCornerShape(tileSize * 0.30f)),
        contentAlignment = Alignment.Center
    ) {
        Icon(
            imageVector = icon,
            contentDescription = contentDescription,
            tint = Color.White,
            modifier = Modifier.size(iconSize)
        )
    }
}

internal data class TabItem(val label: String, val icon: ImageVector)

/**
 * Floating tab bar with a ~300 ms spring-gliding brand pill indicator.
 * Interruptible: rapid taps retarget the spring from its live position with zero jump.
 */
@Composable
internal fun GlassTabBar(
    tabs: List<TabItem>,
    selectedIndex: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier
) {
    val reduced = rememberReducedMotion()
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp, vertical = 12.dp),
        shape = RoundedCornerShape(28.dp),
        color = AppPalette.CardSurface,
        border = androidx.compose.foundation.BorderStroke(1.dp, AppPalette.CardBorder),
        shadowElevation = 12.dp
    ) {
        BoxWithConstraints(modifier = Modifier.padding(6.dp)) {
            val tabWidth = maxWidth / tabs.size
            val indicatorFraction by animateFloatAsState(
                targetValue = selectedIndex.coerceAtLeast(0).toFloat(),
                animationSpec = if (reduced) Motion.fade(true) else Motion.small(),
                label = "tabIndicatorFraction"
            )
            if (selectedIndex >= 0) {
                Box(
                    modifier = Modifier
                        .width(tabWidth)
                        .height(52.dp)
                        .graphicsLayer { translationX = tabWidth.toPx() * indicatorFraction }
                        .clip(RoundedCornerShape(22.dp))
                        .background(AppPalette.IndigoShell)
                        .border(1.dp, AppPalette.IndigoPill, RoundedCornerShape(22.dp))
                )
            }
            Row(modifier = Modifier.fillMaxWidth()) {
                tabs.forEachIndexed { index, tab ->
                    val interaction = remember { MutableInteractionSource() }
                    val selected = index == selectedIndex
                    Column(
                        modifier = Modifier
                            .width(tabWidth)
                            .height(52.dp)
                            .pressScale(interaction)
                            .clip(RoundedCornerShape(22.dp))
                            .clickable(interactionSource = interaction, indication = null) { onSelect(index) },
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center
                    ) {
                        Icon(
                            imageVector = tab.icon,
                            contentDescription = tab.label,
                            tint = if (selected) Color.White else AppPalette.TextSecondary,
                            modifier = Modifier.size(22.dp)
                        )
                        Text(
                            text = tab.label,
                            style = MaterialTheme.typography.labelSmall,
                            fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                            color = if (selected) Color.White else AppPalette.TextSecondary
                        )
                    }
                }
            }
        }
    }
}

internal data class SpeedDialAction(
    val label: String,
    val icon: ImageVector,
    val colors: List<Color>,
    val onClick: () -> Unit
)

/** Expanding FAB: main button rotates to a close affordance, actions stagger in. */
@Composable
internal fun SpeedDial(
    actions: List<SpeedDialAction>,
    modifier: Modifier = Modifier
) {
    var expanded by remember { mutableStateOf(false) }
    val rotation by animateFloatAsState(
        targetValue = if (expanded) 45f else 0f,
        animationSpec = spring(dampingRatio = 0.65f, stiffness = Spring.StiffnessMedium),
        label = "speedDialRotation"
    )
    Column(
        modifier = modifier,
        horizontalAlignment = Alignment.End,
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        actions.forEachIndexed { index, action ->
            AnimatedVisibility(
                visible = expanded,
                enter = fadeIn(tween(200, delayMillis = index * 55)) +
                    scaleIn(
                        initialScale = 0.6f,
                        animationSpec = spring(
                            dampingRatio = 0.6f,
                            stiffness = Spring.StiffnessMedium,
                            visibilityThreshold = 0.01f
                        )
                    ) +
                    slideInVertically(
                        initialOffsetY = { it / 2 },
                        animationSpec = tween(240, delayMillis = index * 55)
                    ),
                exit = fadeOut(tween(140)) + slideOutVertically(targetOffsetY = { it / 2 }, animationSpec = tween(160))
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Surface(
                        shape = RoundedCornerShape(12.dp),
                        color = Color(0xE614161C),
                        border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.10f))
                    ) {
                        Text(
                            text = action.label,
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = Color.White,
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp)
                        )
                    }
                    val interaction = remember { MutableInteractionSource() }
                    GradientIconTile(
                        icon = action.icon,
                        colors = action.colors,
                        contentDescription = action.label,
                        tileSize = 48.dp,
                        iconSize = 23.dp,
                        modifier = Modifier
                            .pressScale(interaction)
                            .clickable(interactionSource = interaction, indication = null) {
                                expanded = false
                                action.onClick()
                            }
                    )
                }
            }
        }
        val fabInteraction = remember { MutableInteractionSource() }
        Box(
            modifier = Modifier
                .size(56.dp)
                .pressScale(fabInteraction)
                .clip(CircleShape)
                .background(AppPalette.IndigoShell)
                .border(1.dp, AppPalette.IndigoPill, CircleShape)
                .clickable(interactionSource = fabInteraction, indication = null) { expanded = !expanded },
            contentAlignment = Alignment.Center
        ) {
            Icon(
                imageVector = Icons.Rounded.Add,
                contentDescription = if (expanded) "Close quick actions" else "Quick actions",
                tint = Color.White,
                modifier = Modifier
                    .size(28.dp)
                    .rotate(rotation)
            )
        }
    }
}

/** Shimmering placeholder block for skeleton loading states. Static grey when reduced motion is active. */
@Composable
internal fun SkeletonBox(modifier: Modifier = Modifier, cornerRadius: Dp = 10.dp) {
    val reduced = rememberReducedMotion()
    if (reduced) {
        Box(
            modifier = modifier
                .clip(RoundedCornerShape(cornerRadius))
                .background(Color.White.copy(alpha = 0.08f))
        )
        return
    }
    val transition = rememberInfiniteTransition(label = "skeleton")
    val offset by transition.animateFloat(
        initialValue = -1f,
        targetValue = 2f,
        animationSpec = infiniteRepeatable(tween(1200)),
        label = "skeletonShimmer"
    )
    Box(
        modifier = modifier
            .clip(RoundedCornerShape(cornerRadius))
            .background(
                Brush.linearGradient(
                    colors = listOf(
                        Color.White.copy(alpha = 0.05f),
                        Color.White.copy(alpha = 0.13f),
                        Color.White.copy(alpha = 0.05f)
                    ),
                    start = androidx.compose.ui.geometry.Offset(offset * 300f, 0f),
                    end = androidx.compose.ui.geometry.Offset(offset * 300f + 300f, 0f)
                )
            )
    )
}

/** Exact-height (62 dp) skeleton row matching a discovered Wi-Fi host card. */
@Composable
internal fun HostSkeletonRow(modifier: Modifier = Modifier) {
    Surface(
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        shape = RoundedCornerShape(10.dp),
        border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
        modifier = modifier.fillMaxWidth().height(62.dp)
    ) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(7.dp), modifier = Modifier.weight(1f)) {
                SkeletonBox(modifier = Modifier.fillMaxWidth(0.52f).height(14.dp), cornerRadius = 5.dp)
                SkeletonBox(modifier = Modifier.fillMaxWidth(0.36f).height(11.dp), cornerRadius = 4.dp)
            }
            SkeletonBox(modifier = Modifier.width(46.dp).height(16.dp), cornerRadius = 5.dp)
        }
    }
}

/**
 * 200 ms gated skeleton handoff for host discovery:
 * - No skeleton at all if hosts arrive within [Motion.SKELETON_GATE_MS].
 * - Exact-height placeholder rows crossfade into real host rows in ~200 ms,
 *   staggered 50 ms per row via opacity + graphicsLayer (zero layout shift).
 */
@Composable
internal fun DiscoveredHostsHandoff(
    hosts: List<com.gamepad.remote.discovery.DiscoveredHost>,
    isScanning: Boolean,
    onSelectHost: (com.gamepad.remote.discovery.DiscoveredHost) -> Unit,
    modifier: Modifier = Modifier
) {
    val reduced = rememberReducedMotion()
    var showSkeleton by remember { mutableStateOf(false) }
    LaunchedEffect(isScanning, hosts.isEmpty()) {
        if (isScanning && hosts.isEmpty()) {
            delay(Motion.SKELETON_GATE_MS)
            if (hosts.isEmpty()) showSkeleton = true
        } else {
            showSkeleton = false
        }
    }
    androidx.compose.animation.AnimatedContent(
        targetState = when {
            hosts.isNotEmpty() -> 1
            showSkeleton -> 0
            else -> -1
        },
        transitionSpec = {
            androidx.compose.animation.ContentTransform(
                targetContentEnter = fadeIn(tween(if (reduced) Motion.REDUCED_FADE_MS else Motion.FADE_MS)),
                initialContentExit = fadeOut(tween(if (reduced) Motion.REDUCED_FADE_MS else Motion.FADE_MS)),
                sizeTransform = null
            )
        },
        label = "hostDiscoveryHandoff",
        modifier = modifier.fillMaxWidth()
    ) { phase ->
        when (phase) {
            0 -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                HostSkeletonRow()
                HostSkeletonRow()
            }
            1 -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                hosts.forEachIndexed { idx, host ->
                    var shown by remember(host.id) { mutableStateOf(false) }
                    LaunchedEffect(host.id) {
                        delay(idx * Motion.STAGGER_MS.toLong())
                        shown = true
                    }
                    val rowAlpha by animateFloatAsState(
                        targetValue = if (shown) 1f else 0f,
                        animationSpec = Motion.fade(reduced),
                        label = "hostRowAlpha"
                    )
                    val interaction = remember { MutableInteractionSource() }
                    Surface(
                        color = MaterialTheme.colorScheme.surfaceContainerHigh,
                        shape = RoundedCornerShape(10.dp),
                        border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(62.dp)
                            .graphicsLayer { alpha = rowAlpha }
                            .pressScale(interaction)
                            .clickable(interactionSource = interaction, indication = null) { onSelectHost(host) }
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(host.name, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                Text(
                                    "${host.address}:${host.port}",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    maxLines = 1
                                )
                            }
                            Text(
                                "Pair ›",
                                color = AppPalette.IndigoBright,
                                fontWeight = FontWeight.SemiBold,
                                style = MaterialTheme.typography.bodyMedium
                            )
                        }
                    }
                }
            }
            else -> Spacer(Modifier.height(0.dp))
        }
    }
}

/**
 * Item #9 — Hold to confirm (1 s fill).
 * - Quick tap never confirms; releasing early springs the fill back to 0.
 * - Keyboard (Enter/Space) and TalkBack (`semantics { onClick }`) open a standard confirm dialog.
 * - Minimum 44x44 dp touch target.
 */
@Composable
internal fun HoldToConfirmButton(
    label: String,
    confirmTitle: String,
    confirmBody: String,
    onConfirmed: () -> Unit,
    modifier: Modifier = Modifier,
    compact: Boolean = false,
    fillColor: Color = AppPalette.AccentRed,
    holdDurationMs: Int = 1000
) {
    val reduced = rememberReducedMotion()
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val progress = remember { Animatable(0f) }
    var holding by remember { mutableStateOf(false) }
    var showAccessibleConfirm by remember { mutableStateOf(false) }

    val scale by animateFloatAsState(
        targetValue = if (holding && !reduced) Motion.PRESS_SCALE else 1f,
        animationSpec = Motion.press(),
        label = "holdScale"
    )

    if (showAccessibleConfirm) {
        AlertDialog(
            onDismissRequest = { showAccessibleConfirm = false },
            title = { Text(confirmTitle) },
            text = { Text(confirmBody) },
            confirmButton = {
                TextButton(onClick = {
                    showAccessibleConfirm = false
                    onConfirmed()
                }) {
                    Text(label, color = fillColor, fontWeight = FontWeight.Bold)
                }
            },
            dismissButton = {
                TextButton(onClick = { showAccessibleConfirm = false }) {
                    Text("Cancel")
                }
            }
        )
    }

    Surface(
        shape = RoundedCornerShape(if (compact) 9.dp else 12.dp),
        color = Color.Transparent,
        border = androidx.compose.foundation.BorderStroke(
            1.dp,
            if (holding) fillColor else MaterialTheme.colorScheme.outline
        ),
        modifier = modifier
            .defaultMinSize(minWidth = 44.dp, minHeight = 44.dp)
            .graphicsLayer { scaleX = scale; scaleY = scale }
            .clip(RoundedCornerShape(if (compact) 9.dp else 12.dp))
            .semantics(mergeDescendants = true) {
                role = Role.Button
                onClick(label = confirmTitle) {
                    showAccessibleConfirm = true
                    true
                }
            }
            .onKeyEvent { ev ->
                if (ev.type == KeyEventType.KeyUp && (ev.key == Key.Enter || ev.key == Key.Spacebar)) {
                    showAccessibleConfirm = true
                    true
                } else false
            }
            .pointerInput(onConfirmed, holdDurationMs) {
                detectTapGestures(
                    onPress = {
                        holding = true
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        val job = scope.launch {
                            progress.animateTo(
                                targetValue = 1f,
                                animationSpec = tween(durationMillis = holdDurationMs, easing = LinearEasing)
                            )
                        }
                        val released = tryAwaitRelease()
                        holding = false
                        if (progress.value >= 0.99f && released) {
                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                            progress.snapTo(0f)
                            onConfirmed()
                        } else {
                            job.cancel()
                            scope.launch {
                                progress.animateTo(0f, Motion.small())
                            }
                        }
                    }
                )
            }
    ) {
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .drawWithContent {
                    val p = progress.value.coerceIn(0f, 1f)
                    if (p > 0f) {
                        drawRect(
                            color = fillColor.copy(alpha = 0.28f),
                            topLeft = Offset.Zero,
                            size = Size(size.width * p, size.height)
                        )
                    }
                    drawContent()
                }
                .padding(horizontal = if (compact) 12.dp else 16.dp, vertical = if (compact) 8.dp else 10.dp)
        ) {
            Text(
                text = if (holding) "Hold…" else label,
                style = if (compact) MaterialTheme.typography.bodySmall else MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.SemiBold,
                color = if (holding) fillColor else MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}

internal enum class ProgressBtnPhase { Idle, Working, Done, Failed }

/**
 * Item #10 — Button to progress → drawn checkmark.
 * - Ignores repeated taps while [ProgressBtnPhase.Working] or [ProgressBtnPhase.Done] (5 taps = 1 request).
 * - Shows animated progress ring inside the fixed-height button, draws a checkmark ONLY after
 *   server confirms [ProgressBtnPhase.Done], or reverts with message on [ProgressBtnPhase.Failed].
 */
@Composable
internal fun ProgressActionButton(
    idleLabel: String,
    workingLabel: String,
    phase: ProgressBtnPhase,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    containerColor: Color = AppPalette.AccentRed,
    doneLabel: String = "Done"
) {
    val reduced = rememberReducedMotion()
    val interaction = remember { MutableInteractionSource() }
    val busy = phase == ProgressBtnPhase.Working || phase == ProgressBtnPhase.Done
    val effectiveColor = when (phase) {
        ProgressBtnPhase.Done -> AppPalette.AppEmerald
        else -> containerColor
    }
    val checkTrim = remember { Animatable(0f) }
    LaunchedEffect(phase) {
        if (phase == ProgressBtnPhase.Done) {
            checkTrim.snapTo(if (reduced) 1f else 0f)
            if (!reduced) checkTrim.animateTo(1f, tween(260))
        } else {
            checkTrim.snapTo(0f)
        }
    }

    Button(
        onClick = { if (!busy && enabled) onClick() },
        enabled = enabled,
        interactionSource = interaction,
        shape = RoundedCornerShape(12.dp),
        colors = ButtonDefaults.buttonColors(
            containerColor = effectiveColor,
            contentColor = Color.White,
            disabledContainerColor = effectiveColor.copy(alpha = 0.45f),
            disabledContentColor = Color.White.copy(alpha = 0.7f)
        ),
        modifier = modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 48.dp)
            .pressScale(interaction)
    ) {
        AnimatedContent(
            targetState = phase,
            transitionSpec = {
                ContentTransform(
                    targetContentEnter = fadeIn(tween(if (reduced) Motion.REDUCED_FADE_MS else Motion.FADE_MS)),
                    initialContentExit = fadeOut(tween(if (reduced) Motion.REDUCED_FADE_MS else Motion.FADE_MS)),
                    sizeTransform = null
                )
            },
            label = "progressBtnContent"
        ) { st ->
            when (st) {
                ProgressBtnPhase.Working -> {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        val spin = rememberInfiniteTransition(label = "btnArc")
                        val angle by spin.animateFloat(
                            initialValue = 0f,
                            targetValue = 360f,
                            animationSpec = infiniteRepeatable(tween(750, easing = LinearEasing)),
                            label = "btnArcAngle"
                        )
                        Canvas(modifier = Modifier.size(18.dp)) {
                            drawArc(
                                color = Color.White.copy(alpha = 0.28f),
                                startAngle = 0f,
                                sweepAngle = 360f,
                                useCenter = false,
                                style = Stroke(width = 2.2.dp.toPx(), cap = StrokeCap.Round)
                            )
                            drawArc(
                                color = Color.White,
                                startAngle = if (reduced) -90f else angle,
                                sweepAngle = 110f,
                                useCenter = false,
                                style = Stroke(width = 2.2.dp.toPx(), cap = StrokeCap.Round)
                            )
                        }
                        Text(workingLabel, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                    }
                }
                ProgressBtnPhase.Done -> {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Canvas(modifier = Modifier.size(18.dp)) {
                            val full = Path().apply {
                                moveTo(size.width * 0.18f, size.height * 0.54f)
                                lineTo(size.width * 0.43f, size.height * 0.78f)
                                lineTo(size.width * 0.84f, size.height * 0.24f)
                            }
                            val pm = PathMeasure().apply { setPath(full, false) }
                            val sub = Path()
                            pm.getSegment(0f, pm.length * checkTrim.value, sub, true)
                            drawPath(
                                path = sub,
                                color = Color.White,
                                style = Stroke(width = 2.4.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round)
                            )
                        }
                        Text(doneLabel, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold)
                    }
                }
                ProgressBtnPhase.Idle, ProgressBtnPhase.Failed -> {
                    Text(idleLabel, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold)
                }
            }
        }
    }
}

/**
 * Item #7 — Number roll with tabular digits (`tnum`).
 * - Rolls only the characters/digits that changed; unchanged digits stay completely still.
 * - Tabular figures keep every digit the exact same width so nothing beside it shifts.
 * - Single merged `contentDescription` so TalkBack reads the new value once, never per digit step.
 */
@Composable
internal fun RollingNumberText(
    text: String,
    modifier: Modifier = Modifier,
    style: TextStyle = MaterialTheme.typography.labelMedium,
    fontWeight: FontWeight = FontWeight.SemiBold,
    color: Color = MaterialTheme.colorScheme.primary
) {
    val reduced = rememberReducedMotion()
    val tabularStyle = remember(style) { style.copy(fontFeatureSettings = "tnum") }
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = modifier.semantics(mergeDescendants = true) {
            contentDescription = text
        }
    ) {
        text.forEachIndexed { idx, ch ->
            if (ch.isDigit()) {
                val digitVal = ch.digitToInt()
                AnimatedContent(
                    targetState = digitVal,
                    transitionSpec = {
                        if (reduced) {
                            ContentTransform(
                                fadeIn(tween(Motion.REDUCED_FADE_MS)),
                                fadeOut(tween(Motion.REDUCED_FADE_MS)),
                                sizeTransform = null
                            )
                        } else {
                            val up = targetState > initialState
                            ContentTransform(
                                targetContentEnter = slideInVertically(Motion.small()) { h -> if (up) h else -h } +
                                    fadeIn(tween(150)),
                                initialContentExit = slideOutVertically(Motion.small()) { h -> if (up) -h else h } +
                                    fadeOut(tween(150)),
                                sizeTransform = null
                            )
                        }
                    },
                    label = "digitRoll_$idx"
                ) { d ->
                    Text(
                        text = d.toString(),
                        style = tabularStyle,
                        fontWeight = fontWeight,
                        color = color,
                        textAlign = TextAlign.Center
                    )
                }
            } else {
                Text(
                    text = ch.toString(),
                    style = tabularStyle,
                    fontWeight = fontWeight,
                    color = color
                )
            }
        }
    }
}

/** Non-blocking confirmation toast pill, animated in/out above the tab bar. */
@Composable
internal fun AppToast(message: String?, modifier: Modifier = Modifier) {
    AnimatedVisibility(
        visible = message != null,
        enter = fadeIn(tween(220)) + slideInVertically(initialOffsetY = { it }, animationSpec = spring(dampingRatio = 0.75f, stiffness = Spring.StiffnessMediumLow)),
        exit = fadeOut(tween(180)) + slideOutVertically(targetOffsetY = { it }, animationSpec = tween(200)),
        modifier = modifier
    ) {
        Surface(
            shape = RoundedCornerShape(999.dp),
            color = Color(0xF01C1F26),
            border = androidx.compose.foundation.BorderStroke(1.dp, AppPalette.AppEmeraldBright.copy(alpha = 0.55f)),
            shadowElevation = 10.dp
        ) {
            Row(
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 11.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(9.dp)
            ) {
                Box(
                    modifier = Modifier
                        .size(20.dp)
                        .clip(CircleShape)
                        .background(AppPalette.AppEmerald),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Check,
                        contentDescription = null,
                        tint = Color.White,
                        modifier = Modifier.size(13.dp)
                    )
                }
                Text(
                    text = message.orEmpty(),
                    style = MaterialTheme.typography.bodySmall,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White
                )
            }
        }
    }
}

/** Horizontal stepper: completed steps get a check, current step pulses. */
@Composable
internal fun StepperIndicator(
    steps: List<String>,
    currentStep: Int,
    modifier: Modifier = Modifier
) {
    val pulse = rememberInfiniteTransition(label = "stepPulse")
    val pulseAlpha by pulse.animateFloat(
        initialValue = 0.25f,
        targetValue = 0.65f,
        animationSpec = infiniteRepeatable(
            animation = tween(800),
            repeatMode = androidx.compose.animation.core.RepeatMode.Reverse
        ),
        label = "stepPulseAlpha"
    )
    Row(
        modifier = modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically
    ) {
        steps.forEachIndexed { index, label ->
            val done = index < currentStep
            val current = index == currentStep
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Box(contentAlignment = Alignment.Center) {
                    if (current) {
                        Box(
                            modifier = Modifier
                                .size(38.dp)
                                .clip(CircleShape)
                                .background(AppPalette.IndigoBright.copy(alpha = pulseAlpha * 0.45f))
                        )
                    }
                    Box(
                        modifier = Modifier
                            .size(28.dp)
                            .clip(CircleShape)
                            .background(
                                when {
                                    done -> AppPalette.AppEmerald
                                    current -> AppPalette.IndigoShell
                                    else -> Color.White.copy(alpha = 0.10f)
                                }
                            )
                            .border(
                                1.dp,
                                if (current || done) Color.White.copy(alpha = 0.35f)
                                else Color.White.copy(alpha = 0.14f),
                                CircleShape
                            ),
                        contentAlignment = Alignment.Center
                    ) {
                        if (done) {
                            Icon(
                                imageVector = Icons.Rounded.Check,
                                contentDescription = null,
                                tint = Color.White,
                                modifier = Modifier.size(15.dp)
                            )
                        } else {
                            Text(
                                text = "${index + 1}",
                                style = MaterialTheme.typography.labelMedium,
                                fontWeight = FontWeight.Bold,
                                color = if (current) Color.White else AppPalette.TextSecondary
                            )
                        }
                    }
                }
                Spacer(Modifier.height(6.dp))
                Text(
                    text = label,
                    style = MaterialTheme.typography.labelSmall,
                    fontWeight = if (current) FontWeight.Bold else FontWeight.Medium,
                    color = if (current || done) Color.White else AppPalette.TextSecondary
                )
            }
            if (index < steps.lastIndex) {
                val lineProgress by animateFloatAsState(
                    targetValue = if (done) 1f else 0f,
                    animationSpec = tween(450),
                    label = "stepLine"
                )
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .padding(horizontal = 8.dp)
                        .height(3.dp)
                        .clip(RoundedCornerShape(2.dp))
                        .background(Color.White.copy(alpha = 0.10f))
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth(lineProgress)
                            .fillMaxHeight()
                            .background(AppPalette.AppEmeraldBright)
                    )
                }
            }
        }
    }
}

/**
 * Swipe actions row: swipe right for [onSwipeRight], left for [onSwipeLeft].
 * The row always snaps back; the caller mutates the underlying list.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SwipeActionRow(
    rightLabel: String,
    rightIcon: ImageVector,
    rightColor: Color,
    onSwipeRight: (() -> Unit)?,
    leftLabel: String,
    leftIcon: ImageVector,
    leftColor: Color,
    onSwipeLeft: (() -> Unit)?,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit
) {
    val state = rememberSwipeToDismissBoxState(
        confirmValueChange = { value ->
            when (value) {
                SwipeToDismissBoxValue.StartToEnd -> onSwipeRight?.invoke()
                SwipeToDismissBoxValue.EndToStart -> onSwipeLeft?.invoke()
                SwipeToDismissBoxValue.Settled -> Unit
            }
            false
        }
    )
    SwipeToDismissBox(
        state = state,
        modifier = modifier,
        enableDismissFromStartToEnd = onSwipeRight != null,
        enableDismissFromEndToStart = onSwipeLeft != null,
        backgroundContent = {
            val direction = state.dismissDirection
            val isRight = direction == SwipeToDismissBoxValue.StartToEnd
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .fillMaxHeight()
                    .clip(RoundedCornerShape(16.dp))
                    .background(if (isRight) rightColor else leftColor)
                    .padding(horizontal = 18.dp),
                contentAlignment = if (isRight) Alignment.CenterStart else Alignment.CenterEnd
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Icon(
                        imageVector = if (isRight) rightIcon else leftIcon,
                        contentDescription = null,
                        tint = Color.White,
                        modifier = Modifier.size(20.dp)
                    )
                    Text(
                        text = if (isRight) rightLabel else leftLabel,
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.Bold,
                        color = Color.White
                    )
                }
            }
        },
        content = { content() }
    )
}

/**
 * Live 0..1 open progress of any active [AppBottomSheet], consumed by [MainActivity]
 * to recede the background screen (`scale = lerp(1f, 0.92f, p)`, rounded corners, dim).
 */
internal val LocalSheetRecede = compositionLocalOf<MutableFloatState?> { null }

/**
 * Item #8 — Stack-receding bottom sheet:
 * - Background screen recedes continuously to scale 0.92 with 18 dp rounded corners and dims.
 * - Dragging the sheet down brings the background back with the finger in real time via
 *   `sheetState.requireOffset()`; releasing halfway settles open or closed by fling velocity.
 * - System back button closes the sheet cleanly (`ModalBottomSheet` built-in back handler).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AppBottomSheet(
    onDismiss: () -> Unit,
    content: @Composable () -> Unit
) {
    val reduced = rememberReducedMotion()
    val recedeSlot = LocalSheetRecede.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val density = LocalDensity.current
    val screenHeightPx = with(density) { LocalConfiguration.current.screenHeightDp.dp.toPx().coerceAtLeast(1f) }

    LaunchedEffect(sheetState, screenHeightPx, reduced) {
        if (reduced) {
            recedeSlot?.floatValue = 0f
            return@LaunchedEffect
        }
        snapshotFlow {
            runCatching { sheetState.requireOffset() }.getOrNull()
        }.collect { offsetPx ->
            val progress = if (offsetPx == null) {
                if (sheetState.isVisible) 1f else 0f
            } else {
                val range = (screenHeightPx * 0.55f).coerceAtLeast(1f)
                (1f - ((offsetPx - screenHeightPx * 0.25f).coerceAtLeast(0f) / range)).coerceIn(0f, 1f)
            }
            recedeSlot?.floatValue = progress
        }
    }
    DisposableEffect(Unit) {
        onDispose { recedeSlot?.floatValue = 0f }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        shape = RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp),
        containerColor = AppPalette.CardSurface,
        contentColor = AppPalette.TextPrimary,
        scrimColor = Color.Black.copy(alpha = 0.58f),
        dragHandle = {
            Box(
                modifier = Modifier
                    .padding(top = 12.dp, bottom = 6.dp)
                    .size(width = 40.dp, height = 4.dp)
                    .clip(RoundedCornerShape(2.dp))
                    .background(AppPalette.CardBorder)
            )
        }
    ) {
        content()
    }
}

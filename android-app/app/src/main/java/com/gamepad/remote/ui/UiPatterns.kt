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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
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
import com.gamepad.remote.ui.theme.AppPalette
import com.gamepad.remote.ui.theme.Motion
import com.gamepad.remote.ui.theme.rememberReducedMotion
import androidx.compose.ui.graphics.graphicsLayer
import kotlinx.coroutines.delay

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

/** Gradient glass icon tile used for pair actions and quick actions. */
@Composable
internal fun GradientIconTile(
    icon: ImageVector,
    colors: List<Color>,
    contentDescription: String?,
    modifier: Modifier = Modifier,
    tileSize: Dp = 44.dp,
    iconSize: Dp = 22.dp
) {
    Box(
        modifier = modifier
            .size(tileSize)
            .clip(RoundedCornerShape(tileSize * 0.32f))
            .background(Brush.linearGradient(colors))
            .border(1.dp, Color.White.copy(alpha = 0.22f), RoundedCornerShape(tileSize * 0.32f)),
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
 * Floating glass tab bar with a spring-sliding gradient indicator.
 * [selectedIndex] of -1 means no tab is active (indicator hidden).
 */
@Composable
internal fun GlassTabBar(
    tabs: List<TabItem>,
    selectedIndex: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier
) {
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp, vertical = 12.dp),
        shape = RoundedCornerShape(28.dp),
        color = Color(0xE614161C),
        border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.10f)),
        shadowElevation = 12.dp
    ) {
        BoxWithConstraints(modifier = Modifier.padding(6.dp)) {
            val tabWidth = maxWidth / tabs.size
            val indicatorOffset by animateDpAsState(
                targetValue = tabWidth * selectedIndex.coerceAtLeast(0),
                animationSpec = spring(dampingRatio = 0.72f, stiffness = Spring.StiffnessMediumLow),
                label = "tabIndicator"
            )
            if (selectedIndex >= 0) {
                Box(
                    modifier = Modifier
                        .offset(x = indicatorOffset)
                        .width(tabWidth)
                        .height(52.dp)
                        .clip(RoundedCornerShape(22.dp))
                        .background(
                            Brush.linearGradient(
                                listOf(AppPalette.IndigoShell, AppPalette.AccentRed.copy(alpha = 0.85f))
                            )
                        )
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
                .size(58.dp)
                .pressScale(fabInteraction)
                .clip(CircleShape)
                .background(
                    Brush.linearGradient(listOf(AppPalette.AccentRed, AppPalette.IndigoShell))
                )
                .border(1.dp, Color.White.copy(alpha = 0.25f), CircleShape)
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
 * First-class bottom sheet: glass-dark surface, rounded top corners, drag
 * handle, dimmed scrim, smooth slide-up (Material3 sheet animation).
 * Used for pair options, controller options, theme picker and settings.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AppBottomSheet(
    onDismiss: () -> Unit,
    content: @Composable () -> Unit
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
        containerColor = Color(0xF2111116),
        contentColor = Color.White,
        scrimColor = Color.Black.copy(alpha = 0.62f),
        dragHandle = {
            Box(
                modifier = Modifier
                    .padding(top = 12.dp, bottom = 6.dp)
                    .size(width = 44.dp, height = 5.dp)
                    .clip(RoundedCornerShape(3.dp))
                    .background(
                        Brush.horizontalGradient(
                            listOf(AppPalette.IndigoBright, AppPalette.AccentRed)
                        )
                    )
            )
        }
    ) {
        content()
    }
}

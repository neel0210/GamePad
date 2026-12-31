package com.gamepad.remote.discovery

import android.Manifest
import android.content.pm.PackageManager
import android.hardware.camera2.CaptureRequest
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.OptIn
import androidx.camera.camera2.interop.Camera2Interop
import androidx.camera.camera2.interop.ExperimentalCamera2Interop
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import java.util.concurrent.TimeUnit
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CameraAlt
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.FlashOff
import androidx.compose.material.icons.rounded.FlashOn
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.GlobalHistogramBinarizer
import com.google.zxing.common.HybridBinarizer
import java.util.concurrent.Executors
import kotlinx.coroutines.delay

private val AccentRed = Color(0xFFEF5350)
private val AppGold = Color(0xFFFFCA28)
private val AppPearl = Color(0xFFF1F5F9)
private val AppDark = Color(0xFF101216)
private val AppCard = Color(0xD9161A23)
private val AppBorder = Color(0xFF2C3344)
private val AppGreen = Color(0xFF66BB6A)

@OptIn(ExperimentalCamera2Interop::class)
@Composable
fun QrScannerScreen(
    onQrScanned: (QrPairingPayload) -> Unit,
    onCancel: () -> Unit,
    onRawText: ((String) -> Boolean)? = null,
    rawErrorHint: String = "Not a valid QR code"
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val haptic = LocalHapticFeedback.current
    var hasCameraPerm by remember {
        mutableStateOf(
            ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        )
    }
    var scanError by remember { mutableStateOf<String?>(null) }
    var torchEnabled by remember { mutableStateOf(false) }
    var captured by remember { mutableStateOf(false) }
    var boundCamera by remember { mutableStateOf<Camera?>(null) }
    var currentZoomRatio by remember { mutableStateOf(1.0f) }
    var focusTapOffset by remember { mutableStateOf<Offset?>(null) }
    var focusLocked by remember { mutableStateOf(false) }

    val permLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        hasCameraPerm = granted
    }

    LaunchedEffect(Unit) {
        if (!hasCameraPerm) {
            permLauncher.launch(Manifest.permission.CAMERA)
        }
    }

    LaunchedEffect(scanError) {
        if (scanError != null) {
            delay(2200)
            scanError = null
        }
    }

    LaunchedEffect(focusTapOffset) {
        if (focusTapOffset != null) {
            delay(1100)
            focusTapOffset = null
            focusLocked = false
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(AppDark)
    ) {
        if (hasCameraPerm) {
            val analyzerExecutor = remember { Executors.newSingleThreadExecutor() }
            val qrReader = remember {
                MultiFormatReader().apply {
                    setHints(
                        mapOf(
                            DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE),
                            DecodeHintType.TRY_HARDER to true,
                            DecodeHintType.ALSO_INVERTED to true
                        )
                    )
                }
            }
            val handled = remember { java.util.concurrent.atomic.AtomicBoolean(false) }
            val disposed = remember { java.util.concurrent.atomic.AtomicBoolean(false) }
            var boundProvider by remember { mutableStateOf<ProcessCameraProvider?>(null) }

            DisposableEffect(Unit) {
                onDispose {
                    disposed.set(true)
                    runCatching { boundCamera?.cameraControl?.enableTorch(false) }
                    runCatching { boundProvider?.unbindAll() }
                    analyzerExecutor.shutdown()
                }
            }

            AndroidView(
                modifier = Modifier.fillMaxSize(),
                factory = { ctx ->
                    val previewView = PreviewView(ctx).apply {
                        implementationMode = PreviewView.ImplementationMode.PERFORMANCE
                        scaleType = PreviewView.ScaleType.FILL_CENTER
                    }
                    val scaleDetector = ScaleGestureDetector(
                        ctx,
                        object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
                            override fun onScale(detector: ScaleGestureDetector): Boolean {
                                val cam = boundCamera ?: return false
                                val zoomState = cam.cameraInfo.zoomState.value ?: return false
                                val nextZoom = (zoomState.zoomRatio * detector.scaleFactor)
                                    .coerceIn(zoomState.minZoomRatio, zoomState.maxZoomRatio.coerceAtMost(4.0f))
                                currentZoomRatio = nextZoom
                                cam.cameraControl.setZoomRatio(nextZoom)
                                return true
                            }
                        }
                    )
                    previewView.setOnTouchListener { v, event ->
                        scaleDetector.onTouchEvent(event)
                        if (event.action == MotionEvent.ACTION_UP && !scaleDetector.isInProgress) {
                            focusTapOffset = Offset(event.x, event.y)
                            focusLocked = false
                            val pt = previewView.meteringPointFactory.createPoint(event.x, event.y, 0.15f)
                            val action = FocusMeteringAction.Builder(
                                pt,
                                FocusMeteringAction.FLAG_AF or FocusMeteringAction.FLAG_AE
                            )
                                .setAutoCancelDuration(5, TimeUnit.SECONDS)
                                .build()
                            val future = boundCamera?.cameraControl?.startFocusAndMetering(action)
                            future?.addListener({
                                val ok = runCatching { future.get().isFocusSuccessful }.getOrDefault(false)
                                focusLocked = ok
                            }, ContextCompat.getMainExecutor(ctx))
                            v.performClick()
                        }
                        true
                    }
                    val cameraProviderFuture = ProcessCameraProvider.getInstance(ctx)
                    cameraProviderFuture.addListener({
                        if (disposed.get()) return@addListener
                        val provider = runCatching { cameraProviderFuture.get() }.getOrElse {
                            scanError = "Camera unavailable"
                            return@addListener
                        }
                        if (disposed.get()) {
                            runCatching { provider.unbindAll() }
                            return@addListener
                        }
                        // Native 4:3 sensor aspect avoids cropping/scaling blur from 16:9.
                        val previewResolutionSelector = ResolutionSelector.Builder()
                            .setAspectRatioStrategy(AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY)
                            .setResolutionStrategy(
                                ResolutionStrategy(
                                    android.util.Size(1920, 1440),
                                    ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER
                                )
                            )
                            .build()
                        val previewBuilder = Preview.Builder()
                            .setResolutionSelector(previewResolutionSelector)
                        Camera2Interop.Extender(previewBuilder).apply {
                            setCaptureRequestOption(
                                CaptureRequest.CONTROL_AF_MODE,
                                CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE
                            )
                            setCaptureRequestOption(
                                CaptureRequest.CONTROL_AE_MODE,
                                CaptureRequest.CONTROL_AE_MODE_ON
                            )
                            setCaptureRequestOption(
                                CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE,
                                CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE_OFF
                            )
                            setCaptureRequestOption(
                                CaptureRequest.LENS_OPTICAL_STABILIZATION_MODE,
                                CaptureRequest.LENS_OPTICAL_STABILIZATION_MODE_ON
                            )
                        }
                        val preview = previewBuilder.build().also {
                            it.surfaceProvider = previewView.surfaceProvider
                        }

                        val analysisResolutionSelector = ResolutionSelector.Builder()
                            .setAspectRatioStrategy(AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY)
                            .setResolutionStrategy(
                                ResolutionStrategy(
                                    android.util.Size(1280, 960),
                                    ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER
                                )
                            )
                            .build()
                        val analysisBuilder = ImageAnalysis.Builder()
                            .setResolutionSelector(analysisResolutionSelector)
                            .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                        Camera2Interop.Extender(analysisBuilder).apply {
                            setCaptureRequestOption(
                                CaptureRequest.CONTROL_AF_MODE,
                                CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE
                            )
                            setCaptureRequestOption(
                                CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE,
                                CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE_OFF
                            )
                        }
                        val analysis = analysisBuilder.build()
                            .also { imgAnalysis ->
                                imgAnalysis.setAnalyzer(analyzerExecutor) { image ->
                                    if (!handled.get()) {
                                        decodeQr(image, qrReader)?.let { raw ->
                                            if (onRawText != null) {
                                                if (handled.compareAndSet(false, true)) {
                                                    ContextCompat.getMainExecutor(ctx).execute {
                                                        val accepted = onRawText(raw)
                                                        if (accepted) {
                                                            captured = true
                                                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                                        } else {
                                                            handled.set(false)
                                                            scanError = rawErrorHint
                                                        }
                                                    }
                                                }
                                            } else {
                                                val parsed = QrPairingParser.parse(raw)
                                                if (parsed != null && handled.compareAndSet(false, true)) {
                                                    ContextCompat.getMainExecutor(ctx).execute {
                                                        captured = true
                                                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                                        onQrScanned(parsed)
                                                    }
                                                } else {
                                                    ContextCompat.getMainExecutor(ctx).execute {
                                                        scanError = "Not a GamePad Host QR"
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    image.close()
                                }
                            }
                        runCatching {
                            provider.unbindAll()
                            boundProvider = provider
                            val cam = provider.bindToLifecycle(
                                lifecycleOwner,
                                CameraSelector.DEFAULT_BACK_CAMERA,
                                preview,
                                analysis
                            )
                            boundCamera = cam
                            val zs = cam.cameraInfo.zoomState.value
                            if (zs != null) {
                                val initZoom = 1.0f.coerceIn(zs.minZoomRatio, zs.maxZoomRatio)
                                currentZoomRatio = initZoom
                                cam.cameraControl.setZoomRatio(initZoom)
                            }
                        }
                    }, ContextCompat.getMainExecutor(ctx))
                    previewView
                }
            )

            // logo Reticle Overlay with circular transparent cutout
            LogoScannerOverlay(
                captured = captured,
                hasError = scanError != null,
                focusTapOffset = focusTapOffset,
                focusLocked = focusLocked,
                modifier = Modifier.fillMaxSize()
            )
        } else {
            // Styled Camera Permission Card
            Surface(
                modifier = Modifier
                    .align(Alignment.Center)
                    .padding(24.dp)
                    .fillMaxWidth(),
                shape = RoundedCornerShape(20.dp),
                color = Color(0xFF171A20),
                border = BorderStroke(1.dp, AppBorder)
            ) {
                Column(
                    modifier = Modifier.padding(24.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Surface(
                        shape = CircleShape,
                        color = AccentRed.copy(alpha = 0.16f),
                        modifier = Modifier.size(64.dp)
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            Icon(
                                imageVector = Icons.Rounded.CameraAlt,
                                contentDescription = null,
                                tint = AccentRed,
                                modifier = Modifier.size(32.dp)
                            )
                        }
                    }
                    Text(
                        text = "Camera Access Needed",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = AppPearl
                    )
                    Text(
                        text = "Allow camera permission to scan the Host QR code on your GamePad Host.",
                        style = MaterialTheme.typography.bodyMedium,
                        color = Color(0xFFB4BCC8),
                        textAlign = TextAlign.Center
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        OutlinedButton(onClick = onCancel) {
                            Text("Enter PIN instead")
                        }
                        Button(
                            onClick = { permLauncher.launch(Manifest.permission.CAMERA) },
                            colors = ButtonDefaults.buttonColors(containerColor = AccentRed)
                        ) {
                            Text("Grant Camera", color = Color.White, fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }
        }

        // Top Index HUD Bar
        Row(
            modifier = Modifier
                .align(Alignment.TopCenter)
                .fillMaxWidth()
                .statusBarsPadding()
                .padding(horizontal = 16.dp, vertical = 14.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Surface(
                shape = RoundedCornerShape(16.dp),
                color = AppCard,
                border = BorderStroke(1.dp, if (scanError != null) AccentRed else AppBorder)
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    MiniLogoDot(sizeDp = 18)
                    Spacer(Modifier.width(10.dp))
                    Column {
                        Text(
                            text = "GAMEPAD SCANNER",
                            style = MaterialTheme.typography.labelSmall,
                            fontWeight = FontWeight.Bold,
                            color = AppGold
                        )
                        Text(
                            text = scanError ?: if (captured) "Host locked!" else "Align Host QR inside logo",
                            style = MaterialTheme.typography.bodySmall,
                            color = if (scanError != null) AccentRed else AppPearl
                        )
                    }
                }
            }

            Surface(
                shape = CircleShape,
                color = AppCard,
                border = BorderStroke(1.dp, AppBorder)
            ) {
                IconButton(onClick = onCancel) {
                    Icon(
                        imageVector = Icons.Rounded.Close,
                        contentDescription = "Close scanner",
                        tint = AppPearl
                    )
                }
            }
        }

        // Bottom Control Deck
        if (hasCameraPerm) {
            Surface(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .navigationBarsPadding()
                    .padding(horizontal = 20.dp, vertical = 20.dp),
                shape = RoundedCornerShape(24.dp),
                color = AppCard,
                border = BorderStroke(1.dp, AppBorder)
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(14.dp)
                ) {
                    val hasFlash = boundCamera?.cameraInfo?.hasFlashUnit() == true
                    IconButton(
                        enabled = hasFlash,
                        onClick = {
                            val next = !torchEnabled
                            torchEnabled = next
                            boundCamera?.cameraControl?.enableTorch(next)
                        }
                    ) {
                        Icon(
                            imageVector = if (torchEnabled) Icons.Rounded.FlashOn else Icons.Rounded.FlashOff,
                            contentDescription = "Toggle flash",
                            tint = if (torchEnabled) AppGold else Color(0xFFB4BCC8)
                        )
                    }

                    val zs = boundCamera?.cameraInfo?.zoomState?.value
                    if (zs != null) {
                        val zoomSteps = buildList {
                            if (zs.minZoomRatio <= 0.7f) add(0.6f)
                            add(1.0f)
                            if (zs.maxZoomRatio >= 2.0f) add(2.0f)
                        }.filter { it in zs.minZoomRatio..zs.maxZoomRatio }
                        zoomSteps.forEach { targetZoom ->
                            val selected = kotlin.math.abs(currentZoomRatio - targetZoom) < 0.2f
                            Surface(
                                onClick = {
                                    currentZoomRatio = targetZoom
                                    boundCamera?.cameraControl?.setZoomRatio(targetZoom)
                                },
                                shape = RoundedCornerShape(12.dp),
                                color = if (selected) AppGold.copy(alpha = 0.22f) else Color.Transparent,
                                border = BorderStroke(1.dp, if (selected) AppGold else AppBorder)
                            ) {
                                Text(
                                    text = when {
                                        targetZoom < 0.8f -> "0.6x"
                                        targetZoom == 1.0f -> "1x"
                                        else -> "${targetZoom.toInt()}x"
                                    },
                                    style = MaterialTheme.typography.labelSmall,
                                    fontWeight = FontWeight.Bold,
                                    color = if (selected) AppGold else AppPearl,
                                    modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp)
                                )
                            }
                        }
                    }

                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(
                            modifier = Modifier
                                .size(8.dp)
                                .background(
                                    color = if (captured) AppGreen else AppGold,
                                    shape = CircleShape
                                )
                        )
                        Spacer(Modifier.width(8.dp))
                        Text(
                            text = if (captured) "PAIRED" else "SCANNING",
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = FontWeight.Bold,
                            color = if (captured) AppGreen else AppPearl
                        )
                    }

                    OutlinedButton(
                        onClick = onCancel,
                        shape = RoundedCornerShape(16.dp),
                        border = BorderStroke(1.dp, AppBorder)
                    ) {
                        Text("Cancel", color = AppPearl)
                    }
                }
            }
        }
    }
}

@Composable
private fun LogoScannerOverlay(
    captured: Boolean,
    hasError: Boolean,
    focusTapOffset: Offset?,
    focusLocked: Boolean,
    modifier: Modifier = Modifier
) {
    val transition = rememberInfiniteTransition(label = "logo_scan")
    val sweepProgress by transition.animateFloat(
        initialValue = -0.82f,
        targetValue = 0.82f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1900, easing = LinearEasing),
            repeatMode = RepeatMode.Reverse
        ),
        label = "sweep"
    )
    val pulseAlpha by transition.animateFloat(
        initialValue = 0.45f,
        targetValue = 0.95f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1100, easing = LinearEasing),
            repeatMode = RepeatMode.Reverse
        ),
        label = "pulse"
    )

    Canvas(
        modifier = modifier.graphicsLayer {
            compositingStrategy = CompositingStrategy.Offscreen
        }
    ) {
        val minDim = size.minDimension
        val radius = minDim * 0.36f
        val cx = size.width * 0.5f
        val cy = size.height * 0.48f
        val topLeft = Offset(cx - radius, cy - radius)
        val diameter = Size(radius * 2f, radius * 2f)

        // Scrim with a rounded square viewport
        val corner = androidx.compose.ui.geometry.CornerRadius(24.dp.toPx())
        drawRect(color = Color(0xBA090B10))
        drawRoundRect(color = Color.Transparent, topLeft = topLeft, size = diameter, cornerRadius = corner, blendMode = BlendMode.Clear)
        drawRoundRect(
            color = (if (captured) AppGreen else if (hasError) AccentRed else Color.White).copy(alpha = pulseAlpha),
            topLeft = topLeft,
            size = diameter,
            cornerRadius = corner,
            style = Stroke(width = 4.dp.toPx())
        )

        // Animated scanline sweep inside logo viewport
        if (!captured) {
            val scanY = cy + radius * sweepProgress
            val halfChord = radius * 0.86f
            drawLine(
                brush = Brush.horizontalGradient(
                    colors = listOf(Color.Transparent, AppGold.copy(alpha = 0.9f), Color.Transparent),
                    startX = cx - halfChord,
                    endX = cx + halfChord
                ),
                start = Offset(cx - halfChord, scanY),
                end = Offset(cx + halfChord, scanY),
                strokeWidth = 3.dp.toPx(),
                cap = StrokeCap.Round
            )
        }

        // Inner square QR target corner brackets
        val boxHalf = radius * 0.56f
        val cornerLen = 18.dp.toPx()
        val bracketCol = if (captured) AppGreen else AppGold.copy(alpha = 0.9f)
        val bStroke = 3.dp.toPx()
        for (sx in listOf(-1f, 1f)) {
            for (sy in listOf(-1f, 1f)) {
                val bx = cx + sx * boxHalf
                val by = cy + sy * boxHalf
                drawLine(bracketCol, Offset(bx, by), Offset(bx - sx * cornerLen, by), bStroke, StrokeCap.Round)
                drawLine(bracketCol, Offset(bx, by), Offset(bx, by - sy * cornerLen), bStroke, StrokeCap.Round)
            }
        }

        // Subtle inner logo ring hint at center
        drawRoundRect(
            color = Color.Transparent,
            topLeft = Offset(cx - 10.dp.toPx(), cy - 10.dp.toPx()),
            size = Size(20.dp.toPx(), 20.dp.toPx()),
            cornerRadius = CornerRadius(10.dp.toPx())
        )
        if (focusTapOffset != null) {
            drawCircle(
                color = (if (focusLocked) AppGreen else AppGold).copy(alpha = 0.92f),
                radius = 24.dp.toPx(),
                center = focusTapOffset,
                style = Stroke(width = 2.dp.toPx())
            )
        }
    }
}

@Composable
private fun MiniLogoDot(sizeDp: Int) {
    Canvas(modifier = Modifier.size(sizeDp.dp)) {
        val s = this.size.minDimension
        drawRoundRect(Color(0xFF191C21), cornerRadius = androidx.compose.ui.geometry.CornerRadius(s * 0.24f))
        drawRect(Color(0xFFF4F5F7), Offset(s * 0.19f, s * 0.43f), androidx.compose.ui.geometry.Size(s * 0.42f, s * 0.14f))
        drawRect(Color(0xFFF4F5F7), Offset(s * 0.33f, s * 0.29f), androidx.compose.ui.geometry.Size(s * 0.14f, s * 0.42f))
        drawCircle(Color(0xFF3B82F6), s * 0.09f, Offset(s * 0.76f, s * 0.5f))
    }
}

private fun decodeQr(image: ImageProxy, reader: MultiFormatReader): String? {
    val plane = image.planes.firstOrNull() ?: return null
    val width = image.width
    val height = image.height
    val rowStride = plane.rowStride
    val buffer = plane.buffer
    val data: ByteArray
    if (rowStride == width) {
        data = ByteArray(buffer.remaining())
        buffer.get(data)
    } else {
        data = ByteArray(width * height)
        val rowBuf = ByteArray(rowStride)
        for (row in 0 until height) {
            val remaining = buffer.remaining()
            if (remaining <= 0) break
            val toRead = minOf(rowStride, remaining)
            buffer.get(rowBuf, 0, toRead)
            System.arraycopy(rowBuf, 0, data, row * width, minOf(width, toRead))
        }
    }

    // 1. Center crop (matches reticle, cuts screen glare/bezel noise, much faster)
    val cropSide = (minOf(width, height) * 0.72f).toInt().coerceAtLeast(1)
    val cropLeft = (width - cropSide) / 2
    val cropTop = (height - cropSide) / 2
    val centerSource = PlanarYUVLuminanceSource(
        data, width, height, cropLeft, cropTop, cropSide, cropSide, false
    )
    decodeWithBinarizers(centerSource, reader)?.let { return it }

    // 2. Fallback: full frame
    val fullSource = PlanarYUVLuminanceSource(
        data, width, height, 0, 0, width, height, false
    )
    return decodeWithBinarizers(fullSource, reader)
}

private fun decodeWithBinarizers(
    source: PlanarYUVLuminanceSource,
    reader: MultiFormatReader
): String? {
    runCatching { reader.decodeWithState(BinaryBitmap(HybridBinarizer(source))).text }
        .also { reader.reset() }
        .getOrNull()
        ?.let { return it }
    return runCatching { reader.decodeWithState(BinaryBitmap(GlobalHistogramBinarizer(source))).text }
        .also { reader.reset() }
        .getOrNull()
}

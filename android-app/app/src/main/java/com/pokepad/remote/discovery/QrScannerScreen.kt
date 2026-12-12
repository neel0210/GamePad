package com.pokepad.remote.discovery

import android.Manifest
import android.content.pm.PackageManager
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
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
import com.google.zxing.common.HybridBinarizer
import java.util.concurrent.Executors
import kotlinx.coroutines.delay

private val PokeRed = Color(0xFFEF5350)
private val PokeGold = Color(0xFFFFCA28)
private val PokePearl = Color(0xFFF1F5F9)
private val PokeDark = Color(0xFF101216)
private val PokeCard = Color(0xD9161A23)
private val PokeBorder = Color(0xFF2C3344)
private val PokeGreen = Color(0xFF66BB6A)

@Composable
fun QrScannerScreen(
    onQrScanned: (QrPairingPayload) -> Unit,
    onCancel: () -> Unit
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

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(PokeDark)
    ) {
        if (hasCameraPerm) {
            val analyzerExecutor = remember { Executors.newSingleThreadExecutor() }
            val qrReader = remember {
                MultiFormatReader().apply {
                    setHints(
                        mapOf(
                            DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE),
                            DecodeHintType.TRY_HARDER to true
                        )
                    )
                }
            }
            var handled by remember { mutableStateOf(false) }
            var boundProvider by remember { mutableStateOf<ProcessCameraProvider?>(null) }

            DisposableEffect(Unit) {
                onDispose {
                    runCatching { boundCamera?.cameraControl?.enableTorch(false) }
                    runCatching { boundProvider?.unbindAll() }
                    analyzerExecutor.shutdown()
                }
            }

            AndroidView(
                modifier = Modifier.fillMaxSize(),
                factory = { ctx ->
                    val previewView = PreviewView(ctx).apply {
                        scaleType = PreviewView.ScaleType.FILL_CENTER
                    }
                    val scaleDetector = ScaleGestureDetector(
                        ctx,
                        object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
                            override fun onScale(detector: ScaleGestureDetector): Boolean {
                                val cam = boundCamera ?: return false
                                val zoomState = cam.cameraInfo.zoomState.value ?: return false
                                val nextZoom = (zoomState.zoomRatio * detector.scaleFactor)
                                    .coerceIn(zoomState.minZoomRatio, zoomState.maxZoomRatio)
                                cam.cameraControl.setZoomRatio(nextZoom)
                                return true
                            }
                        }
                    )
                    previewView.setOnTouchListener { v, event ->
                        scaleDetector.onTouchEvent(event)
                        if (event.action == MotionEvent.ACTION_UP && !scaleDetector.isInProgress) {
                            val pt = previewView.meteringPointFactory.createPoint(event.x, event.y)
                            val action = FocusMeteringAction.Builder(pt).build()
                            boundCamera?.cameraControl?.startFocusAndMetering(action)
                            v.performClick()
                        }
                        true
                    }
                    val cameraProviderFuture = ProcessCameraProvider.getInstance(ctx)
                    cameraProviderFuture.addListener({
                        val provider = cameraProviderFuture.get()
                        val preview = Preview.Builder().build().also {
                            it.surfaceProvider = previewView.surfaceProvider
                        }
                        val analysis = ImageAnalysis.Builder()
                            .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                            .build()
                            .also { imgAnalysis ->
                                imgAnalysis.setAnalyzer(analyzerExecutor) { image ->
                                    if (!handled) {
                                        decodeQr(image, qrReader)?.let { raw ->
                                            val parsed = QrPairingParser.parse(raw)
                                            if (parsed != null) {
                                                handled = true
                                                ContextCompat.getMainExecutor(ctx).execute {
                                                    captured = true
                                                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                                    onQrScanned(parsed)
                                                }
                                            } else {
                                                ContextCompat.getMainExecutor(ctx).execute {
                                                    scanError = "Not a PokePad Host QR"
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
                            boundCamera = provider.bindToLifecycle(
                                lifecycleOwner,
                                CameraSelector.DEFAULT_BACK_CAMERA,
                                preview,
                                analysis
                            )
                        }
                    }, ContextCompat.getMainExecutor(ctx))
                    previewView
                }
            )

            // Pokéball Reticle Overlay with circular transparent cutout
            PokeballScannerOverlay(
                captured = captured,
                hasError = scanError != null,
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
                border = BorderStroke(1.dp, PokeBorder)
            ) {
                Column(
                    modifier = Modifier.padding(24.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Surface(
                        shape = CircleShape,
                        color = PokeRed.copy(alpha = 0.16f),
                        modifier = Modifier.size(64.dp)
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            Icon(
                                imageVector = Icons.Rounded.CameraAlt,
                                contentDescription = null,
                                tint = PokeRed,
                                modifier = Modifier.size(32.dp)
                            )
                        }
                    }
                    Text(
                        text = "Camera Access Needed",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = PokePearl
                    )
                    Text(
                        text = "Allow camera permission to scan the Pokéball QR code on your PokePad Host.",
                        style = MaterialTheme.typography.bodyMedium,
                        color = Color(0xFFB4BCC8),
                        textAlign = TextAlign.Center
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        OutlinedButton(onClick = onCancel) {
                            Text("Back")
                        }
                        Button(
                            onClick = { permLauncher.launch(Manifest.permission.CAMERA) },
                            colors = ButtonDefaults.buttonColors(containerColor = PokeRed)
                        ) {
                            Text("Grant Camera", color = Color.White, fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }
        }

        // Top Pokédex HUD Bar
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
                color = PokeCard,
                border = BorderStroke(1.dp, if (scanError != null) PokeRed else PokeBorder)
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    MiniPokeballDot(sizeDp = 18)
                    Spacer(Modifier.width(10.dp))
                    Column {
                        Text(
                            text = "POKÉPAD SCANNER",
                            style = MaterialTheme.typography.labelSmall,
                            fontWeight = FontWeight.Bold,
                            color = PokeGold
                        )
                        Text(
                            text = scanError ?: if (captured) "Host locked!" else "Align Host QR inside Pokéball",
                            style = MaterialTheme.typography.bodySmall,
                            color = if (scanError != null) PokeRed else PokePearl
                        )
                    }
                }
            }

            Surface(
                shape = CircleShape,
                color = PokeCard,
                border = BorderStroke(1.dp, PokeBorder)
            ) {
                IconButton(onClick = onCancel) {
                    Icon(
                        imageVector = Icons.Rounded.Close,
                        contentDescription = "Close scanner",
                        tint = PokePearl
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
                color = PokeCard,
                border = BorderStroke(1.dp, PokeBorder)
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
                            tint = if (torchEnabled) PokeGold else Color(0xFFB4BCC8)
                        )
                    }

                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(
                            modifier = Modifier
                                .size(8.dp)
                                .background(
                                    color = if (captured) PokeGreen else PokeGold,
                                    shape = CircleShape
                                )
                        )
                        Spacer(Modifier.width(8.dp))
                        Text(
                            text = if (captured) "PAIRED" else "SCANNING",
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = FontWeight.Bold,
                            color = if (captured) PokeGreen else PokePearl
                        )
                    }

                    OutlinedButton(
                        onClick = onCancel,
                        shape = RoundedCornerShape(16.dp),
                        border = BorderStroke(1.dp, PokeBorder)
                    ) {
                        Text("Cancel", color = PokePearl)
                    }
                }
            }
        }
    }
}

@Composable
private fun PokeballScannerOverlay(
    captured: Boolean,
    hasError: Boolean,
    modifier: Modifier = Modifier
) {
    val transition = rememberInfiniteTransition(label = "pokeball_scan")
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

        // Dark vignette scrim with crisp circular Pokéball viewport cutout
        drawRect(color = Color(0xBA090B10))
        drawCircle(
            color = Color.Transparent,
            radius = radius,
            center = Offset(cx, cy),
            blendMode = BlendMode.Clear
        )

        val topArcColor = when {
            captured -> PokeGreen
            hasError -> PokeRed
            else -> PokeRed
        }
        val bottomArcColor = if (captured) PokeGreen else PokePearl
        val rimStroke = 7.dp.toPx()

        // Outer ambient Pokéball glow
        drawCircle(
            color = topArcColor.copy(alpha = 0.22f * pulseAlpha),
            radius = radius + 12.dp.toPx(),
            center = Offset(cx, cy),
            style = Stroke(width = 10.dp.toPx())
        )

        // Top Crimson Hemisphere Rim & Bottom Pearl Hemisphere Rim
        drawArc(
            color = topArcColor,
            startAngle = 186f,
            sweepAngle = 168f,
            useCenter = false,
            topLeft = topLeft,
            size = diameter,
            style = Stroke(width = rimStroke, cap = StrokeCap.Round)
        )
        drawArc(
            color = bottomArcColor,
            startAngle = 6f,
            sweepAngle = 168f,
            useCenter = false,
            topLeft = topLeft,
            size = diameter,
            style = Stroke(width = rimStroke, cap = StrokeCap.Round)
        )

        // Left & Right Pokéball Equator Belt Notches
        val notchLen = 22.dp.toPx()
        val beltStroke = 6.dp.toPx()
        drawLine(
            color = Color(0xFF14161D),
            start = Offset(cx - radius - notchLen, cy),
            end = Offset(cx - radius + 6.dp.toPx(), cy),
            strokeWidth = beltStroke + 4.dp.toPx(),
            cap = StrokeCap.Round
        )
        drawLine(
            color = Color(0xFF14161D),
            start = Offset(cx + radius - 6.dp.toPx(), cy),
            end = Offset(cx + radius + notchLen, cy),
            strokeWidth = beltStroke + 4.dp.toPx(),
            cap = StrokeCap.Round
        )
        val nodeColor = if (captured) PokeGreen else PokeGold
        drawCircle(color = nodeColor, radius = 4.5.dp.toPx(), center = Offset(cx - radius - 8.dp.toPx(), cy))
        drawCircle(color = nodeColor, radius = 4.5.dp.toPx(), center = Offset(cx + radius + 8.dp.toPx(), cy))

        // Subtle dashed equator guide inside viewport (keeps QR unobstructed)
        drawLine(
            color = PokePearl.copy(alpha = 0.25f),
            start = Offset(cx - radius * 0.85f, cy),
            end = Offset(cx + radius * 0.85f, cy),
            strokeWidth = 1.5.dp.toPx(),
            pathEffect = PathEffect.dashPathEffect(floatArrayOf(12f, 12f))
        )

        // Animated scanline sweep inside Pokéball viewport
        if (!captured) {
            val scanY = cy + radius * sweepProgress
            val halfChord = kotlin.math.sqrt((radius * radius - (scanY - cy) * (scanY - cy)).coerceAtLeast(0f)) * 0.86f
            drawLine(
                brush = Brush.horizontalGradient(
                    colors = listOf(Color.Transparent, PokeGold.copy(alpha = 0.9f), Color.Transparent),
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
        val bracketCol = if (captured) PokeGreen else PokeGold.copy(alpha = 0.9f)
        val bStroke = 3.dp.toPx()
        for (sx in listOf(-1f, 1f)) {
            for (sy in listOf(-1f, 1f)) {
                val bx = cx + sx * boxHalf
                val by = cy + sy * boxHalf
                drawLine(bracketCol, Offset(bx, by), Offset(bx - sx * cornerLen, by), bStroke, StrokeCap.Round)
                drawLine(bracketCol, Offset(bx, by), Offset(bx, by - sy * cornerLen), bStroke, StrokeCap.Round)
            }
        }

        // Subtle inner Pokéball ring hint at center
        drawRoundRect(
            color = Color.Transparent,
            topLeft = Offset(cx - 10.dp.toPx(), cy - 10.dp.toPx()),
            size = Size(20.dp.toPx(), 20.dp.toPx()),
            cornerRadius = CornerRadius(10.dp.toPx())
        )
    }
}

@Composable
private fun MiniPokeballDot(sizeDp: Int) {
    Canvas(modifier = Modifier.size(sizeDp.dp)) {
        val r = size.minDimension * 0.5f
        drawArc(PokeRed, 180f, 180f, true)
        drawArc(PokePearl, 0f, 180f, true)
        drawCircle(PokeDark, radius = r, style = Stroke(width = 1.6.dp.toPx()))
        drawLine(PokeDark, Offset(0f, r), Offset(size.width, r), strokeWidth = 2.dp.toPx())
        drawCircle(PokeDark, radius = r * 0.34f)
        drawCircle(Color.White, radius = r * 0.18f)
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
    val source = PlanarYUVLuminanceSource(
        data,
        width,
        height,
        0,
        0,
        width,
        height,
        false
    )
    val bitmap = BinaryBitmap(HybridBinarizer(source))
    return runCatching { reader.decodeWithState(bitmap).text }.also {
        reader.reset()
    }.getOrNull()
}

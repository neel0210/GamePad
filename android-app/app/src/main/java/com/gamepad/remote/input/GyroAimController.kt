package com.gamepad.remote.input

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.display.DisplayManager
import android.view.Display
import android.view.Surface

/**
 * Thin Android sensor glue around [GyroProcessor]: registers for the
 * gyroscope at the fastest delay, remaps device rates into aim rates for the
 * current display rotation, and forwards processed output. All signal
 * processing lives in the pure [GyroProcessor] so it is unit-testable.
 *
 * If the device has no gyroscope, falls back to the rotation-vector sensor
 * and differentiates orientation into equivalent rates (noisier; the
 * processor's smoothing/dead zone absorb most of it). If neither exists,
 * [isAvailable] is false and [start] is a no-op returning false.
 *
 * Output is delivered on the sensor thread; the owner must be thread-safe.
 */
class GyroAimController(
    context: Context,
    private val onOutput: (GyroOutput) -> Unit
) : SensorEventListener {

    private val appContext = context.applicationContext
    private val sensorManager =
        appContext.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private val gyroSensor: Sensor? = sensorManager?.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
    private val rotationVectorSensor: Sensor? =
        if (gyroSensor == null) sensorManager?.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR) else null
    private val activeSensor: Sensor? = gyroSensor ?: rotationVectorSensor

    /** True when a gyroscope or (fallback) rotation-vector sensor exists. */
    val isAvailable: Boolean get() = activeSensor != null

    /** True when running on the rotation-vector fallback (no real gyroscope). */
    val usesRotationVectorFallback: Boolean get() = gyroSensor == null && rotationVectorSensor != null

    var isRunning: Boolean = false
        private set

    /**
     * Activation gate, polled per sample (reads the current button mask in
     * the ViewModel). Defaults to always-on; the ViewModel installs the real
     * gate from settings.
     */
    @Volatile
    var activationHeld: () -> Boolean = { true }

    private val processor = GyroProcessor()

    private var lastTimestampNs: Long = 0L
    private var displayRotationDegrees: Int = 0
    private var lastRotationCheckNs: Long = 0L

    // Rotation-vector fallback state: previous azimuth/pitch in radians.
    private var prevAzimuth: Float? = null
    private var prevPitch: Float? = null
    private val rotationMatrix = FloatArray(9)
    private val orientation = FloatArray(3)

    fun updateConfig(config: GyroConfig) = processor.updateConfig(config)

    /**
     * Starts sensor delivery. Returns false (and does nothing) when the
     * device has no usable sensor. Safe to call while already running.
     */
    fun start(): Boolean {
        if (isRunning) return true
        val manager = sensorManager ?: return false
        val sensor = activeSensor ?: return false
        processor.reset()
        lastTimestampNs = 0L
        prevAzimuth = null
        prevPitch = null
        refreshDisplayRotation()
        val registered = manager.registerListener(this, sensor, SensorManager.SENSOR_DELAY_FASTEST)
        isRunning = registered
        return registered
    }

    /** Stops sensor delivery and clears processor state. Safe when not running. */
    fun stop() {
        if (!isRunning) return
        sensorManager?.unregisterListener(this)
        isRunning = false
        processor.reset()
        prevAzimuth = null
        prevPitch = null
    }

    /**
     * Zeroes gyro drift against the current rate (hold the phone still).
     * Also drops the rotation-vector reference so the fallback does not jump.
     */
    fun recenter() {
        processor.recenter()
        prevAzimuth = null
        prevPitch = null
    }

    override fun onSensorChanged(event: SensorEvent) {
        val dtSeconds = if (lastTimestampNs == 0L) {
            0f
        } else {
            (event.timestamp - lastTimestampNs) / 1_000_000_000f
        }
        lastTimestampNs = event.timestamp

        // Display rotation changes rarely; re-check at most twice a second
        // instead of hitting WindowManager on every sample.
        if (event.timestamp - lastRotationCheckNs > ROTATION_CHECK_INTERVAL_NS) {
            lastRotationCheckNs = event.timestamp
            refreshDisplayRotation()
        }

        val rates: Pair<Float, Float> = when (event.sensor.type) {
            Sensor.TYPE_GYROSCOPE -> GyroMath.mapDeviceRates(
                omegaX = event.values[0],
                omegaY = event.values[1],
                displayRotationDegrees = displayRotationDegrees
            )
            Sensor.TYPE_ROTATION_VECTOR -> rotationVectorRates(event, dtSeconds) ?: return
            else -> return
        }

        onOutput(
            processor.process(
                rateX = rates.first,
                rateY = rates.second,
                dtSeconds = dtSeconds,
                active = activationHeld()
            )
        )
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    /**
     * Differentiates rotation-vector orientation into aim rates. Azimuth
     * increases clockwise seen from above (turning right), matching aim-x;
     * pitch is taken as aim-y directly. Both signs are unverified on
     * hardware — the invert settings cover a flipped axis. Returns null for
     * the first sample after start/recenter (no previous orientation).
     */
    private fun rotationVectorRates(event: SensorEvent, dtSeconds: Float): Pair<Float, Float>? {
        SensorManager.getRotationMatrixFromVector(rotationMatrix, event.values)
        SensorManager.getOrientation(rotationMatrix, orientation)
        val azimuth = orientation[0]
        val pitch = orientation[1]
        val prevAz = prevAzimuth
        val prevPi = prevPitch
        prevAzimuth = azimuth
        prevPitch = pitch
        if (prevAz == null || prevPi == null || dtSeconds <= 0f) return null
        val dt = dtSeconds.coerceAtLeast(MIN_FALLBACK_DT_SECONDS)
        return GyroMath.wrapAngleDelta(prevAz, azimuth) / dt to
            GyroMath.wrapAngleDelta(prevPi, pitch) / dt
    }

    private fun refreshDisplayRotation() {
        val dm = appContext.getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
        val rotation = runCatching { dm?.getDisplay(Display.DEFAULT_DISPLAY)?.rotation }.getOrNull()
        displayRotationDegrees = when (rotation) {
            Surface.ROTATION_90 -> 90
            Surface.ROTATION_180 -> 180
            Surface.ROTATION_270 -> 270
            else -> 0
        }
    }

    companion object {
        private const val ROTATION_CHECK_INTERVAL_NS = 500_000_000L
        private const val MIN_FALLBACK_DT_SECONDS = 0.004f

        /** True when the device has a gyroscope or rotation-vector sensor. */
        fun isGyroAvailable(context: Context): Boolean {
            val manager = context.applicationContext
                .getSystemService(Context.SENSOR_SERVICE) as? SensorManager ?: return false
            return manager.getDefaultSensor(Sensor.TYPE_GYROSCOPE) != null ||
                manager.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR) != null
        }
    }
}

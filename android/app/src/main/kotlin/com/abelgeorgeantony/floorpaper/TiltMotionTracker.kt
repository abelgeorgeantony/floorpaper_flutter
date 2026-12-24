package com.abelgeorgeantony.floorpaper

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Handler
import android.os.Looper
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.sqrt
import kotlin.math.tanh

/**
 * Tracks gentle phone tilt and converts it into smooth normalized motion
 * offsets `(x, y)` in `[-1f, +1f]`.
 *
 * Uses [Sensor.TYPE_GAME_ROTATION_VECTOR] (gyro + accelerometer fusion without
 * magnetometer jitter) and computes relative quaternion rotation against a
 * slowly recentering reference pose. That avoids gimbal lock at every holding
 * posture (upright, tilted, flat, or lying down) and naturally recenters if the
 * user turns around or changes posture.
 *
 * In [gravityMode], baseline recentering uses a much slower time constant
 * (`30s` vs `3.5s`) so holding a slight tilt sustains steady gravity-steered
 * drift while still relaxing gracefully across major posture changes.
 *
 * Falls back automatically to [Sensor.TYPE_ROTATION_VECTOR],
 * [Sensor.TYPE_GRAVITY], or [Sensor.TYPE_ACCELEROMETER] on devices without a
 * gyroscope.
 */
class TiltMotionTracker(
    context: Context,
    gravityMode: Boolean = false,
    private val onTiltChanged: (x: Float, y: Float) -> Unit,
) : SensorEventListener {

    private val sensorManager =
        context.applicationContext.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private val mainHandler = Handler(Looper.getMainLooper())

    private var gravityMode: Boolean = gravityMode
    private var activeSensor: Sensor? = null
    private var usingQuaternion = false
    private var running = false

    // Quaternion baseline (w, x, y, z) and scratch buffer.
    private var hasBaseline = false
    private val qRef = FloatArray(4)
    private val qNow = FloatArray(4)

    // Gravity/accelerometer fallback state.
    private var gravX = 0f
    private var gravY = 0f
    private var gravZ = 0f
    private var gRefX = 0f
    private var gRefY = 0f
    private var gRefZ = 0f

    private var lastTimestampNs = 0L
    private var smoothX = 0f
    private var smoothY = 0f
    private var lastEmittedX = 0f
    private var lastEmittedY = 0f

    val isSupported: Boolean
        get() = pickBestSensor() != null

    val currentX: Float
        get() = smoothX

    val currentY: Float
        get() = smoothY

    fun setGravityMode(enabled: Boolean) {
        if (this.gravityMode == enabled) return
        this.gravityMode = enabled
        if (running) {
            // Re-anchor cleanly to the current posture when switching physics mode.
            resetState()
        }
    }

    fun start(): Boolean {
        if (running) return true
        val sm = sensorManager ?: return false
        val sensor = pickBestSensor() ?: return false

        resetState()
        activeSensor = sensor
        usingQuaternion =
            sensor.type == Sensor.TYPE_GAME_ROTATION_VECTOR ||
            sensor.type == Sensor.TYPE_ROTATION_VECTOR

        val registered = try {
            sm.registerListener(this, sensor, SAMPLING_PERIOD_US, mainHandler)
        } catch (_: Exception) {
            false
        }
        running = registered
        if (!registered) {
            activeSensor = null
        }
        return registered
    }

    fun stop() {
        if (!running) return
        running = false
        try {
            sensorManager?.unregisterListener(this)
        } catch (_: Exception) {
        }
        activeSensor = null
        resetState()
    }

    private fun resetState() {
        hasBaseline = false
        lastTimestampNs = 0L
        smoothX = 0f
        smoothY = 0f
        lastEmittedX = 0f
        lastEmittedY = 0f
    }

    private fun pickBestSensor(): Sensor? {
        val sm = sensorManager ?: return null
        return sm.getDefaultSensor(Sensor.TYPE_GAME_ROTATION_VECTOR)
            ?: sm.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
            ?: sm.getDefaultSensor(Sensor.TYPE_GRAVITY)
            ?: sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
        // No-op.
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (!running) return

        val ts = event.timestamp
        val dtSec = if (lastTimestampNs > 0L) {
            ((ts - lastTimestampNs) / 1_000_000_000f).coerceIn(0.001f, 0.2f)
        } else {
            0.033f
        }
        lastTimestampNs = ts

        val recenterTau = if (gravityMode) GRAVITY_RECENTER_TAU_SEC else RECENTER_TAU_SEC
        val recenterAlpha = 1f - exp(-dtSec / recenterTau)

        val targetX: Float
        val targetY: Float

        if (usingQuaternion) {
            SensorManager.getQuaternionFromVector(qNow, event.values)
            normalizeQuaternion(qNow)

            if (!hasBaseline) {
                qNow.copyInto(qRef)
                hasBaseline = true
                return
            }

            // Ensure shortest-arc hemisphere before blending baseline.
            val dot = qRef[0] * qNow[0] +
                qRef[1] * qNow[1] +
                qRef[2] * qNow[2] +
                qRef[3] * qNow[3]
            if (dot < 0f) {
                qNow[0] = -qNow[0]
                qNow[1] = -qNow[1]
                qNow[2] = -qNow[2]
                qNow[3] = -qNow[3]
            }

            // Gently recenter baseline toward current holding posture.
            qRef[0] += (qNow[0] - qRef[0]) * recenterAlpha
            qRef[1] += (qNow[1] - qRef[1]) * recenterAlpha
            qRef[2] += (qNow[2] - qRef[2]) * recenterAlpha
            qRef[3] += (qNow[3] - qRef[3]) * recenterAlpha
            normalizeQuaternion(qRef)

            // Relative rotation in device frame: qRel = conjugate(qRef) * qNow.
            val pw = qRef[0]
            val px = -qRef[1]
            val py = -qRef[2]
            val pz = -qRef[3]

            val qw = qNow[0]
            val qx = qNow[1]
            val qy = qNow[2]
            val qz = qNow[3]

            var rw = pw * qw - px * qx - py * qy - pz * qz
            var rx = pw * qx + px * qw + py * qz - pz * qy
            var ry = pw * qy - px * qz + py * qw + pz * qx
            if (rw < 0f) {
                rw = -rw
                rx = -rx
                ry = -ry
            }

            val angleX = 2f * atan2(rx, rw)
            val angleY = 2f * atan2(ry, rw)

            // Optical behind-the-glass depth direction in screen pixel coords:
            // Dropping right edge (angleY > 0) -> targetX < 0
            // Dropping bottom edge (angleX > 0) -> targetY < 0
            targetX = -tanh((angleY / MAX_TILT_RAD).toDouble()).toFloat()
            targetY = -tanh((angleX / MAX_TILT_RAD).toDouble()).toFloat()
        } else {
            // Gravity / accelerometer fallback for phones without a gyroscope.
            val ax = event.values[0]
            val ay = event.values[1]
            val az = event.values[2]
            if (!hasBaseline) {
                gravX = ax
                gravY = ay
                gravZ = az
                val norm = sqrt(ax * ax + ay * ay + az * az).coerceAtLeast(1e-4f)
                gRefX = ax / norm
                gRefY = ay / norm
                gRefZ = az / norm
                hasBaseline = true
                return
            }

            val gravAlpha = 1f - exp(-dtSec / GRAVITY_LPF_TAU_SEC)
            gravX += (ax - gravX) * gravAlpha
            gravY += (ay - gravY) * gravAlpha
            gravZ += (az - gravZ) * gravAlpha

            val norm = sqrt(gravX * gravX + gravY * gravY + gravZ * gravZ).coerceAtLeast(1e-4f)
            val gx = gravX / norm
            val gy = gravY / norm
            val gz = gravZ / norm

            gRefX += (gx - gRefX) * recenterAlpha
            gRefY += (gy - gRefY) * recenterAlpha
            gRefZ += (gz - gRefZ) * recenterAlpha
            val refNorm = sqrt(gRefX * gRefX + gRefY * gRefY + gRefZ * gRefZ).coerceAtLeast(1e-4f)
            gRefX /= refNorm
            gRefY /= refNorm
            gRefZ /= refNorm

            val roll = atan2(gx, hypot(gy, gz))
            val rollRef = atan2(gRefX, hypot(gRefY, gRefZ))
            val pitch = atan2(gz, gy)
            val pitchRef = atan2(gRefZ, gRefY)

            val dRoll = wrapPi(roll - rollRef)
            val dPitch = wrapPi(pitch - pitchRef)

            targetX = tanh((dRoll / MAX_TILT_RAD).toDouble()).toFloat()
            targetY = tanh((dPitch / MAX_TILT_RAD).toDouble()).toFloat()
        }

        val smoothAlpha = 1f - exp(-dtSec / SMOOTH_TAU_SEC)
        smoothX += (targetX - smoothX) * smoothAlpha
        smoothY += (targetY - smoothY) * smoothAlpha

        if (abs(smoothX - lastEmittedX) >= EMIT_EPSILON ||
            abs(smoothY - lastEmittedY) >= EMIT_EPSILON
        ) {
            lastEmittedX = smoothX
            lastEmittedY = smoothY
            onTiltChanged(smoothX, smoothY)
        }
    }

    private fun normalizeQuaternion(q: FloatArray) {
        val norm = sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3])
        if (norm > 1e-6f) {
            q[0] /= norm
            q[1] /= norm
            q[2] /= norm
            q[3] /= norm
        } else {
            q[0] = 1f
            q[1] = 0f
            q[2] = 0f
            q[3] = 0f
        }
    }

    private fun wrapPi(angle: Float): Float {
        var a = angle
        val pi = PI.toFloat()
        while (a > pi) a -= 2f * pi
        while (a < -pi) a += 2f * pi
        return a
    }

    companion object {
        /** ~30 Hz sampling balances silky responsiveness with low battery draw. */
        private const val SAMPLING_PERIOD_US = 33_333

        /** Tilt angle (~20°) where tanh reaches ~76% of max shift. */
        private const val MAX_TILT_RAD = 0.35f

        /** Time constant (seconds) for baseline posture recentering in Tilt mode. */
        private const val RECENTER_TAU_SEC = 3.5f

        /** Much slower recentering in Gravity mode so holding a tilt sustains flow. */
        private const val GRAVITY_RECENTER_TAU_SEC = 30.0f

        /** Low-pass smoothing time constant (seconds) to kill hand micro-jitter. */
        private const val SMOOTH_TAU_SEC = 0.06f

        /** Extra gravity isolation filter for accelerometer-only fallback. */
        private const val GRAVITY_LPF_TAU_SEC = 0.08f

        /** Minimum normalized delta before requesting a redraw. */
        private const val EMIT_EPSILON = 0.0015f
    }
}

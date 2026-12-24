package com.abelgeorgeantony.floorpaper

import android.content.Context
import android.content.SharedPreferences

/**
 * Persisted configuration read by [FloorpaperLiveWallpaperService] and written
 * by [MainActivity] when the user applies or updates a live wallpaper.
 */
data class LiveWallpaperConfig(
    val tilePath: String,
    val columns: Int = 8,
    val backgroundColor: Int = 0xFF000000.toInt(),
    val offsetX: Float = 0f,
    val offsetY: Float = 0f,
    val rotationDegrees: Int = 0,
    val speed: Float = 1.0f,
    val crispPixels: Boolean = false,
    val patternMode: String = "grid",
    val tintColor: Int? = null,
    val movementMode: String = MODE_NONE,
    val tiltDepth: Float = DEFAULT_TILT_DEPTH,
    val flowSpeed: Float = DEFAULT_DRIFT_SPEED,
    val driftAngle: Int = 0,
    val swipeShiftEnabled: Boolean = false,
    val frozenFrameIndex: Int? = null,
    val version: Long = 0L,
) {
    companion object {
        const val PREFS_NAME = "floorpaper_live_wallpaper"
        const val KEY_VERSION = "version"

        const val MODE_NONE = "none"
        const val MODE_TILT = "tilt"
        const val MODE_DRIFT = "drift"
        const val MODE_GRAVITY = "gravity"

        const val MIN_TILT_DEPTH = 0.04f
        const val MAX_TILT_DEPTH = 0.14f
        const val DEFAULT_TILT_DEPTH = 0.08f

        const val MIN_FLOW_SPEED = 0.05f
        const val MAX_FLOW_SPEED = 1.0f
        const val DEFAULT_DRIFT_SPEED = 0.25f
        const val DEFAULT_GRAVITY_SPEED = 0.45f

        private val VALID_MODES = setOf(MODE_NONE, MODE_TILT, MODE_DRIFT, MODE_GRAVITY)

        private const val KEY_TILE_PATH = "tile_path"
        private const val KEY_COLUMNS = "columns"
        private const val KEY_BG_COLOR = "background_color"
        private const val KEY_OFFSET_X = "offset_x"
        private const val KEY_OFFSET_Y = "offset_y"
        private const val KEY_ROTATION = "rotation_degrees"
        private const val KEY_SPEED = "speed"
        private const val KEY_CRISP_PIXELS = "crisp_pixels"
        private const val KEY_PATTERN_MODE = "pattern_mode"
        private const val KEY_HAS_TINT = "has_tint"
        private const val KEY_TINT_COLOR = "tint_color"
        private const val KEY_MOVEMENT_MODE = "movement_mode"
        private const val KEY_TILT_DEPTH = "tilt_depth"
        private const val KEY_FLOW_SPEED = "flow_speed"
        private const val KEY_DRIFT_ANGLE = "drift_angle"
        private const val KEY_SWIPE_SHIFT = "swipe_shift_enabled"
        private const val KEY_HAS_FROZEN_FRAME = "has_frozen_frame"
        private const val KEY_FROZEN_FRAME_INDEX = "frozen_frame_index"

        // Legacy keys for backward-compatible migration.
        private const val LEGACY_KEY_DRIFT_SPEED = "drift_speed"
        private const val LEGACY_KEY_TILT_MOTION = "tilt_motion_enabled"

        fun normalizeMovementMode(raw: String?): String = when {
            raw == "still" -> MODE_NONE
            raw != null && raw in VALID_MODES -> raw
            else -> MODE_NONE
        }

        private fun normalizeRotation(degrees: Int): Int =
            ((degrees % 360) + 360) % 360

        fun prefs(context: Context): SharedPreferences =
            context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

        fun load(context: Context): LiveWallpaperConfig? {
            val p = prefs(context)
            val path = p.getString(KEY_TILE_PATH, null) ?: return null
            if (path.isBlank()) return null

            val hasTint = p.getBoolean(KEY_HAS_TINT, false)
            val hasFrozenFrame = p.getBoolean(KEY_HAS_FROZEN_FRAME, false)
            val frozenFrameIndex = if (hasFrozenFrame) {
                p.getInt(KEY_FROZEN_FRAME_INDEX, 0).coerceAtLeast(0)
            } else {
                null
            }

            val movementMode: String
            val flowSpeed: Float
            val swipeShiftEnabled: Boolean

            if (p.contains(KEY_MOVEMENT_MODE)) {
                movementMode = normalizeMovementMode(p.getString(KEY_MOVEMENT_MODE, MODE_NONE))
                val defaultFlow = if (movementMode == MODE_GRAVITY) {
                    DEFAULT_GRAVITY_SPEED
                } else {
                    DEFAULT_DRIFT_SPEED
                }
                flowSpeed = p.getFloat(KEY_FLOW_SPEED, defaultFlow)
                    .coerceIn(MIN_FLOW_SPEED, MAX_FLOW_SPEED)
                swipeShiftEnabled = p.getBoolean(KEY_SWIPE_SHIFT, movementMode == MODE_TILT)
            } else {
                // Backward-compatible migration from legacy drift_speed / tilt_motion_enabled.
                val legacyDrift = p.getFloat(LEGACY_KEY_DRIFT_SPEED, 0f)
                val legacyTilt = p.getBoolean(LEGACY_KEY_TILT_MOTION, false)
                when {
                    legacyDrift > 0.001f -> {
                        movementMode = MODE_DRIFT
                        flowSpeed = legacyDrift.coerceIn(MIN_FLOW_SPEED, MAX_FLOW_SPEED)
                        swipeShiftEnabled = false
                    }
                    legacyTilt -> {
                        movementMode = MODE_TILT
                        flowSpeed = DEFAULT_DRIFT_SPEED
                        swipeShiftEnabled = true
                    }
                    else -> {
                        movementMode = MODE_NONE
                        flowSpeed = DEFAULT_DRIFT_SPEED
                        swipeShiftEnabled = false
                    }
                }
            }

            return LiveWallpaperConfig(
                tilePath = path,
                columns = p.getInt(KEY_COLUMNS, 8).coerceIn(1, 40),
                backgroundColor = p.getInt(KEY_BG_COLOR, 0xFF000000.toInt()),
                offsetX = p.getFloat(KEY_OFFSET_X, 0f).coerceIn(-0.5f, 0.5f),
                offsetY = p.getFloat(KEY_OFFSET_Y, 0f).coerceIn(-0.5f, 0.5f),
                rotationDegrees = normalizeRotation(p.getInt(KEY_ROTATION, 0)),
                speed = p.getFloat(KEY_SPEED, 1.0f).coerceIn(0.25f, 2.0f),
                crispPixels = p.getBoolean(KEY_CRISP_PIXELS, false),
                patternMode = p.getString(KEY_PATTERN_MODE, "grid") ?: "grid",
                tintColor = if (hasTint) p.getInt(KEY_TINT_COLOR, 0xFFFFFFFF.toInt()) else null,
                movementMode = movementMode,
                tiltDepth = p.getFloat(KEY_TILT_DEPTH, DEFAULT_TILT_DEPTH)
                    .coerceIn(MIN_TILT_DEPTH, MAX_TILT_DEPTH),
                flowSpeed = flowSpeed,
                driftAngle = ((p.getInt(KEY_DRIFT_ANGLE, 0) % 360) + 360) % 360,
                swipeShiftEnabled = swipeShiftEnabled,
                frozenFrameIndex = frozenFrameIndex,
                version = p.getLong(KEY_VERSION, 0L),
            )
        }

        fun save(context: Context, config: LiveWallpaperConfig): Long {
            val p = prefs(context)
            val nextVersion = p.getLong(KEY_VERSION, 0L) + 1L
            val normalizedMode = normalizeMovementMode(config.movementMode)
            val frozen = config.frozenFrameIndex?.coerceAtLeast(0)
            val editor = p.edit()
                .putString(KEY_TILE_PATH, config.tilePath)
                .putInt(KEY_COLUMNS, config.columns.coerceIn(1, 40))
                .putInt(KEY_BG_COLOR, config.backgroundColor)
                .putFloat(KEY_OFFSET_X, config.offsetX.coerceIn(-0.5f, 0.5f))
                .putFloat(KEY_OFFSET_Y, config.offsetY.coerceIn(-0.5f, 0.5f))
                .putInt(KEY_ROTATION, normalizeRotation(config.rotationDegrees))
                .putFloat(KEY_SPEED, config.speed.coerceIn(0.25f, 2.0f))
                .putBoolean(KEY_CRISP_PIXELS, config.crispPixels)
                .putString(KEY_PATTERN_MODE, config.patternMode)
                .putBoolean(KEY_HAS_TINT, config.tintColor != null)
                .putString(KEY_MOVEMENT_MODE, normalizedMode)
                .putFloat(KEY_TILT_DEPTH, config.tiltDepth.coerceIn(MIN_TILT_DEPTH, MAX_TILT_DEPTH))
                .putFloat(KEY_FLOW_SPEED, config.flowSpeed.coerceIn(MIN_FLOW_SPEED, MAX_FLOW_SPEED))
                .putInt(KEY_DRIFT_ANGLE, ((config.driftAngle % 360) + 360) % 360)
                .putBoolean(KEY_SWIPE_SHIFT, config.swipeShiftEnabled)
                .putBoolean(KEY_HAS_FROZEN_FRAME, frozen != null)
                .putLong(KEY_VERSION, nextVersion)
                .remove(LEGACY_KEY_DRIFT_SPEED)
                .remove(LEGACY_KEY_TILT_MOTION)
            if (config.tintColor != null) {
                editor.putInt(KEY_TINT_COLOR, config.tintColor)
            } else {
                editor.remove(KEY_TINT_COLOR)
            }
            if (frozen != null) {
                editor.putInt(KEY_FROZEN_FRAME_INDEX, frozen)
            } else {
                editor.remove(KEY_FROZEN_FRAME_INDEX)
            }
            editor.apply()
            return nextVersion
        }

        fun clear(context: Context) {
            val p = prefs(context)
            val nextVersion = p.getLong(KEY_VERSION, 0L) + 1L
            p.edit().clear().putLong(KEY_VERSION, nextVersion).apply()
        }
    }
}

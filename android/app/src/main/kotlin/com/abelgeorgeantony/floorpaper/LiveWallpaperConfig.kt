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
    val driftSpeed: Float = 0f,
    val driftAngle: Int = 0,
    val tiltMotionEnabled: Boolean = false,
    val version: Long = 0L,
) {
    companion object {
        const val PREFS_NAME = "floorpaper_live_wallpaper"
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
        private const val KEY_DRIFT_SPEED = "drift_speed"
        private const val KEY_DRIFT_ANGLE = "drift_angle"
        private const val KEY_TILT_MOTION = "tilt_motion_enabled"
        const val KEY_VERSION = "version"

        fun prefs(context: Context): SharedPreferences =
            context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

        fun load(context: Context): LiveWallpaperConfig? {
            val p = prefs(context)
            val path = p.getString(KEY_TILE_PATH, null) ?: return null
            if (path.isBlank()) return null
            val hasTint = p.getBoolean(KEY_HAS_TINT, false)
            return LiveWallpaperConfig(
                tilePath = path,
                columns = p.getInt(KEY_COLUMNS, 8).coerceIn(1, 40),
                backgroundColor = p.getInt(KEY_BG_COLOR, 0xFF000000.toInt()),
                offsetX = p.getFloat(KEY_OFFSET_X, 0f).coerceIn(-0.5f, 0.5f),
                offsetY = p.getFloat(KEY_OFFSET_Y, 0f).coerceIn(-0.5f, 0.5f),
                rotationDegrees = p.getInt(KEY_ROTATION, 0).coerceIn(-180, 180),
                speed = p.getFloat(KEY_SPEED, 1.0f).coerceIn(0.25f, 2.0f),
                crispPixels = p.getBoolean(KEY_CRISP_PIXELS, false),
                patternMode = p.getString(KEY_PATTERN_MODE, "grid") ?: "grid",
                tintColor = if (hasTint) p.getInt(KEY_TINT_COLOR, 0xFFFFFFFF.toInt()) else null,
                driftSpeed = p.getFloat(KEY_DRIFT_SPEED, 0f).coerceIn(0f, 1.5f),
                driftAngle = ((p.getInt(KEY_DRIFT_ANGLE, 0) % 360) + 360) % 360,
                tiltMotionEnabled = p.getBoolean(KEY_TILT_MOTION, false),
                version = p.getLong(KEY_VERSION, 0L),
            )
        }

        fun save(context: Context, config: LiveWallpaperConfig): Long {
            val p = prefs(context)
            val nextVersion = p.getLong(KEY_VERSION, 0L) + 1L
            val editor = p.edit()
                .putString(KEY_TILE_PATH, config.tilePath)
                .putInt(KEY_COLUMNS, config.columns.coerceIn(1, 40))
                .putInt(KEY_BG_COLOR, config.backgroundColor)
                .putFloat(KEY_OFFSET_X, config.offsetX.coerceIn(-0.5f, 0.5f))
                .putFloat(KEY_OFFSET_Y, config.offsetY.coerceIn(-0.5f, 0.5f))
                .putInt(KEY_ROTATION, config.rotationDegrees.coerceIn(-180, 180))
                .putFloat(KEY_SPEED, config.speed.coerceIn(0.25f, 2.0f))
                .putBoolean(KEY_CRISP_PIXELS, config.crispPixels)
                .putString(KEY_PATTERN_MODE, config.patternMode)
                .putBoolean(KEY_HAS_TINT, config.tintColor != null)
                .putFloat(KEY_DRIFT_SPEED, config.driftSpeed.coerceIn(0f, 1.5f))
                .putInt(KEY_DRIFT_ANGLE, ((config.driftAngle % 360) + 360) % 360)
                .putBoolean(KEY_TILT_MOTION, config.tiltMotionEnabled)
                .putLong(KEY_VERSION, nextVersion)
            if (config.tintColor != null) {
                editor.putInt(KEY_TINT_COLOR, config.tintColor)
            } else {
                editor.remove(KEY_TINT_COLOR)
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

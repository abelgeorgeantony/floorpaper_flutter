package com.abelgeorgeantony.floorpaper

import android.app.WallpaperColors
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.Shader
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.service.wallpaper.WallpaperService
import android.view.SurfaceHolder
import androidx.annotation.RequiresApi
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Native Android live wallpaper engine that tiles animated GIFs (or moving
 * static images) across the screen using GPU-accelerated [BitmapShader] tiling.
 *
 * Supports four mutually exclusive spatial movement modes (`none`, `tilt`,
 * `drift`, `gravity`), decoupled launcher swipe shift (`swipeShiftEnabled`),
 * real GIF frame freezing (`frozenFrameIndex`), and Battery Saver auto-pause.
 */
class FloorpaperLiveWallpaperService : WallpaperService() {

    override fun onCreateEngine(): Engine = FloorpaperEngine()

    private class PreparedFrame(
        val bitmap: Bitmap,
        val shader: BitmapShader,
        val delayMs: Int,
    )

    private class LoadedTile(
        val tilePath: String,
        val tileLastModified: Long,
        val rotationDegrees: Int,
        val patternMode: String,
        val contentWidth: Int,
        val contentHeight: Int,
        val frames: List<PreparedFrame>,
    ) {
        fun recycle() {
            for (frame in frames) {
                if (!frame.bitmap.isRecycled) {
                    frame.bitmap.recycle()
                }
            }
        }
    }

    private inner class FloorpaperEngine : Engine() {

        private val mainHandler = Handler(Looper.getMainLooper())
        private val loader = Executors.newSingleThreadExecutor()
        private val loadGeneration = AtomicInteger(0)

        private val tilePaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        private val shaderMatrix = Matrix()

        private var config: LiveWallpaperConfig? = null
        private var loadedTile: LoadedTile? = null
        private var frameIndex = 0

        private var visible = false
        private var surfaceReady = false
        private var surfaceWidth = 0
        private var surfaceHeight = 0
        private var hardwareCanvasFailed = false
        private var powerSaveMode = false

        // Launcher horizontal scroll offset (0.0 .. 1.0, center = 0.5).
        private var launcherXOffset = 0.5f

        // Phone-tilt motion offset (-1.0 .. +1.0) from TiltMotionTracker.
        private var tiltX = 0f
        private var tiltY = 0f
        private var singleRedrawPending = false
        private var loopScheduled = false

        private val singleRedrawRunnable = Runnable {
            singleRedrawPending = false
            if (visible && surfaceReady) {
                drawCurrentFrameOnce()
            }
        }

        private val tiltTracker = TiltMotionTracker(applicationContext) { x, y ->
            tiltX = x
            tiltY = y
            val cfg = config ?: return@TiltMotionTracker
            if (!visible || !surfaceReady || powerSaveMode) return@TiltMotionTracker

            when (cfg.movementMode) {
                LiveWallpaperConfig.MODE_TILT -> requestSingleRedraw()
                LiveWallpaperConfig.MODE_GRAVITY -> {
                    if (!loopScheduled && hypot(x, y) > GRAVITY_DEADZONE) {
                        startLoop()
                    }
                }
            }
        }

        // Smooth continuous drift & gravity-flow state (in fractional tile units).
        private var driftOffsetX = 0f
        private var driftOffsetY = 0f
        private var velX = 0f
        private var velY = 0f
        private var lastTickUptimeMs = 0L
        private var frameElapsedMs = 0L

        private val drawRunnable = Runnable {
            loopScheduled = false
            drawAndScheduleNext()
        }

        private val prefsListener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == LiveWallpaperConfig.KEY_VERSION || key == null) {
                mainHandler.post { onConfigUpdated() }
            }
        }

        private val powerSaveReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                val pm = applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
                val next = pm?.isPowerSaveMode == true
                if (next != powerSaveMode) {
                    powerSaveMode = next
                    syncTiltSensor()
                    if (powerSaveMode) {
                        stopLoop()
                        drawCurrentFrameOnce()
                    } else if (visible) {
                        startLoop()
                    }
                }
            }
        }

        override fun onCreate(surfaceHolder: SurfaceHolder) {
            super.onCreate(surfaceHolder)
            setOffsetNotificationsEnabled(true)
            val pm = applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
            powerSaveMode = pm?.isPowerSaveMode == true
            val filter = IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                applicationContext.registerReceiver(powerSaveReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("UnspecifiedRegisterReceiverFlag")
                applicationContext.registerReceiver(powerSaveReceiver, filter)
            }

            LiveWallpaperConfig.prefs(applicationContext)
                .registerOnSharedPreferenceChangeListener(prefsListener)
            config = LiveWallpaperConfig.load(applicationContext)
            reloadTileIfNeeded()
        }

        override fun onSurfaceCreated(holder: SurfaceHolder) {
            super.onSurfaceCreated(holder)
            surfaceReady = true
            syncTiltSensor()
            if (visible) {
                startLoop()
            } else {
                drawCurrentFrameOnce()
            }
        }

        override fun onSurfaceChanged(
            holder: SurfaceHolder,
            format: Int,
            width: Int,
            height: Int,
        ) {
            super.onSurfaceChanged(holder, format, width, height)
            surfaceWidth = width
            surfaceHeight = height
            surfaceReady = width > 0 && height > 0
            syncTiltSensor()
            if (visible) {
                startLoop()
            } else {
                drawCurrentFrameOnce()
            }
        }

        override fun onOffsetsChanged(
            xOffset: Float,
            yOffset: Float,
            xOffsetStep: Float,
            yOffsetStep: Float,
            xPixelOffset: Int,
            yPixelOffset: Int,
        ) {
            super.onOffsetsChanged(xOffset, yOffset, xOffsetStep, yOffsetStep, xPixelOffset, yPixelOffset)
            if (abs(xOffset - launcherXOffset) < 0.0005f) return
            launcherXOffset = xOffset
            if (config?.swipeShiftEnabled == true) {
                requestSingleRedraw()
            }
        }

        override fun onVisibilityChanged(visible: Boolean) {
            super.onVisibilityChanged(visible)
            this.visible = visible
            if (visible) {
                lastTickUptimeMs = SystemClock.uptimeMillis()
                // Re-check config in case prefs changed while hidden; this also
                // triggers startLoop() or reloadTileIfNeeded() cleanly once.
                onConfigUpdated()
            } else {
                stopLoop()
                syncTiltSensor()
            }
        }

        override fun onSurfaceDestroyed(holder: SurfaceHolder) {
            super.onSurfaceDestroyed(holder)
            surfaceReady = false
            stopLoop()
            syncTiltSensor()
        }

        override fun onDestroy() {
            stopLoop()
            tiltTracker.stop()
            mainHandler.removeCallbacks(singleRedrawRunnable)
            singleRedrawPending = false
            loadGeneration.incrementAndGet()
            try {
                applicationContext.unregisterReceiver(powerSaveReceiver)
            } catch (_: Exception) {
            }
            LiveWallpaperConfig.prefs(applicationContext)
                .unregisterOnSharedPreferenceChangeListener(prefsListener)
            loader.shutdownNow()
            tilePaint.shader = null
            loadedTile?.recycle()
            loadedTile = null
            super.onDestroy()
        }

        /**
         * Run [TiltMotionTracker] ONLY when visible, surfaceReady, not in
         * Battery Saver, and movementMode is `"tilt"` or `"gravity"`.
         * [LiveWallpaperConfig.swipeShiftEnabled] operates with zero sensor overhead.
         */
        private fun syncTiltSensor() {
            val mode = config?.movementMode
            val shouldTrack = visible && surfaceReady && !powerSaveMode &&
                (mode == LiveWallpaperConfig.MODE_TILT || mode == LiveWallpaperConfig.MODE_GRAVITY)
            if (shouldTrack) {
                tiltTracker.setGravityMode(mode == LiveWallpaperConfig.MODE_GRAVITY)
                tiltTracker.start()
            } else {
                tiltTracker.stop()
                tiltX = 0f
                tiltY = 0f
                velX = 0f
                velY = 0f
            }
        }

        private fun requestSingleRedraw() {
            if (!visible || !surfaceReady) return
            // Skip redundant single redraw if continuous 30fps loop is active.
            if (loopScheduled && !powerSaveMode) {
                val mode = config?.movementMode
                if (mode == LiveWallpaperConfig.MODE_DRIFT || mode == LiveWallpaperConfig.MODE_GRAVITY) {
                    return
                }
            }
            if (!singleRedrawPending) {
                singleRedrawPending = true
                mainHandler.post(singleRedrawRunnable)
            }
        }

        @RequiresApi(Build.VERSION_CODES.O_MR1)
        override fun onComputeColors(): WallpaperColors? {
            val cfg = config ?: return null
            val bgColor = cfg.backgroundColor
            val tile = loadedTile
            if (tile == null || tile.frames.isEmpty()) {
                return WallpaperColors(Color.valueOf(bgColor), null, null)
            }
            val idx = cfg.frozenFrameIndex?.coerceIn(0, tile.frames.lastIndex)
                ?: (frameIndex % tile.frames.size)
            val frame = tile.frames[idx]
            if (frame.bitmap.isRecycled) {
                return WallpaperColors(Color.valueOf(bgColor), null, null)
            }

            // Render a small 128x128 composite sample combining background,
            // tile artwork, and optional foreground tint so Android's Material
            // You palette accurately reflects the live wallpaper.
            val sampleSize = 128
            val sample = Bitmap.createBitmap(sampleSize, sampleSize, Bitmap.Config.ARGB_8888)
            return try {
                val c = Canvas(sample)
                c.drawColor(bgColor)
                val p = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
                if (cfg.tintColor != null) {
                    p.colorFilter = PorterDuffColorFilter(cfg.tintColor, PorterDuff.Mode.SRC_IN)
                }
                val dst = android.graphics.Rect(0, 0, sampleSize, sampleSize)
                c.drawBitmap(frame.bitmap, null, dst, p)
                WallpaperColors.fromBitmap(sample)
            } catch (_: Exception) {
                WallpaperColors(Color.valueOf(bgColor), null, null)
            } finally {
                sample.recycle()
            }
        }

        private fun notifyMaterialYouColorsChanged() {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                try {
                    notifyColorsChanged()
                } catch (_: Exception) {
                }
            }
        }

        private fun onConfigUpdated() {
            val previousMode = config?.movementMode
            val latest = LiveWallpaperConfig.load(applicationContext)
            config = latest
            syncTiltSensor()
            val current = loadedTile
            if (latest == null) {
                stopLoop()
                tilePaint.shader = null
                current?.recycle()
                loadedTile = null
                drawCurrentFrameOnce()
                notifyMaterialYouColorsChanged()
                return
            }

            if (previousMode != latest.movementMode) {
                if (latest.movementMode != LiveWallpaperConfig.MODE_DRIFT &&
                    latest.movementMode != LiveWallpaperConfig.MODE_GRAVITY
                ) {
                    driftOffsetX = 0f
                    driftOffsetY = 0f
                }
                velX = 0f
                velY = 0f
            }

            val fileMod = File(latest.tilePath).lastModified()
            val needsDecode = current == null ||
                current.tilePath != latest.tilePath ||
                current.tileLastModified != fileMod ||
                current.rotationDegrees != latest.rotationDegrees ||
                current.patternMode != latest.patternMode

            if (needsDecode) {
                reloadTileIfNeeded()
            } else {
                // Clamp frameIndex immediately if frozenFrameIndex was set.
                val frozen = latest.frozenFrameIndex
                if (frozen != null && current.frames.isNotEmpty()) {
                    frameIndex = frozen.coerceIn(0, current.frames.lastIndex)
                }
                if (visible) {
                    startLoop()
                } else {
                    drawCurrentFrameOnce()
                }
                notifyMaterialYouColorsChanged()
            }
        }

        private fun reloadTileIfNeeded() {
            val targetConfig = config ?: return
            val gen = loadGeneration.incrementAndGet()

            loader.execute {
                val decoded = loadAndPrepareTile(targetConfig)
                mainHandler.post {
                    if (gen != loadGeneration.get()) {
                        decoded?.recycle()
                        return@post
                    }
                    tilePaint.shader = null
                    loadedTile?.recycle()
                    loadedTile = decoded
                    val frozen = config?.frozenFrameIndex
                    frameIndex = if (frozen != null && decoded != null && decoded.frames.isNotEmpty()) {
                        frozen.coerceIn(0, decoded.frames.lastIndex)
                    } else {
                        0
                    }
                    frameElapsedMs = 0L
                    driftOffsetX = 0f
                    driftOffsetY = 0f
                    velX = 0f
                    velY = 0f
                    lastTickUptimeMs = SystemClock.uptimeMillis()
                    if (visible) {
                        startLoop()
                    } else {
                        drawCurrentFrameOnce()
                    }
                    notifyMaterialYouColorsChanged()
                }
            }
        }

        private fun startLoop() {
            stopLoop()
            if (!visible || !surfaceReady) return
            lastTickUptimeMs = SystemClock.uptimeMillis()
            loopScheduled = true
            mainHandler.post(drawRunnable)
        }

        private fun stopLoop() {
            loopScheduled = false
            mainHandler.removeCallbacks(drawRunnable)
            mainHandler.removeCallbacks(singleRedrawRunnable)
            singleRedrawPending = false
        }

        private fun drawCurrentFrameOnce() {
            if (!surfaceReady || surfaceWidth <= 0 || surfaceHeight <= 0) return
            drawFrame()
        }

        private fun wrapOffset(value: Float, period: Float): Float =
            ((value % period) + period) % period

        private fun drawAndScheduleNext() {
            if (!visible || !surfaceReady || surfaceWidth <= 0 || surfaceHeight <= 0) return
            val tile = loadedTile
            val cfg = config
            if (tile == null || cfg == null || tile.frames.isEmpty()) {
                drawFrame()
                return
            }

            val now = SystemClock.uptimeMillis()
            val dtMs = if (lastTickUptimeMs > 0L) (now - lastTickUptimeMs).coerceIn(0L, 250L) else 0L
            lastTickUptimeMs = now

            // Lock to frozenFrameIndex when requested.
            val frozen = cfg.frozenFrameIndex
            if (frozen != null) {
                frameIndex = frozen.coerceIn(0, tile.frames.lastIndex)
            }
            val isTileAnimating = tile.frames.size > 1 && frozen == null

            if (powerSaveMode) {
                drawFrame()
                return
            }

            val dtSec = dtMs / 1000f
            val wrapPeriod = if (cfg.patternMode == "mirror") 2f else 1f
            var gravityActive = false

            when (cfg.movementMode) {
                LiveWallpaperConfig.MODE_DRIFT -> {
                    velX = 0f
                    velY = 0f
                    if (dtMs > 0L) {
                        val rad = Math.toRadians(cfg.driftAngle.toDouble())
                        val step = cfg.flowSpeed * dtSec
                        // tx = -(offsetX + driftOffsetX) * cellW, so subtracting cos/sin moves
                        // the visible pattern in the direction of driftAngle (0° = right, 90° = down).
                        driftOffsetX = wrapOffset(driftOffsetX - (cos(rad) * step).toFloat(), wrapPeriod)
                        driftOffsetY = wrapOffset(driftOffsetY - (sin(rad) * step).toFloat(), wrapPeriod)
                    }
                }

                LiveWallpaperConfig.MODE_GRAVITY -> {
                    // Negate tiltX/tiltY to get physical downhill screen direction
                    // (+X right when right edge drops, +Y down when bottom edge drops).
                    val gx = -tiltX
                    val gy = -tiltY
                    val r = hypot(gx, gy)
                    val targetVx: Float
                    val targetVy: Float
                    if (r > GRAVITY_DEADZONE) {
                        val t = ((r - GRAVITY_DEADZONE) / (1f - GRAVITY_DEADZONE)).coerceIn(0f, 1f)
                        val mag = t * t * (3f - 2f * t) * cfg.flowSpeed
                        targetVx = (gx / r) * mag
                        targetVy = (gy / r) * mag
                    } else {
                        targetVx = 0f
                        targetVy = 0f
                    }

                    if (dtMs > 0L) {
                        val damp = 1f - exp(-dtSec / GRAVITY_DAMP_TAU_SEC)
                        velX += (targetVx - velX) * damp
                        velY += (targetVy - velY) * damp
                        if (abs(velX) < VELOCITY_EPSILON && targetVx == 0f) velX = 0f
                        if (abs(velY) < VELOCITY_EPSILON && targetVy == 0f) velY = 0f
                        // tx = -(offsetX + driftOffsetX) * cellW, so subtracting vel * dtSec
                        // moves the pattern right when velX > 0 and down when velY > 0.
                        driftOffsetX = wrapOffset(driftOffsetX - velX * dtSec, wrapPeriod)
                        driftOffsetY = wrapOffset(driftOffsetY - velY * dtSec, wrapPeriod)
                    }
                    gravityActive = hypot(velX, velY) >= VELOCITY_EPSILON || r > GRAVITY_DEADZONE
                }

                else -> {
                    velX = 0f
                    velY = 0f
                }
            }

            val currentFrame = tile.frames[frameIndex % tile.frames.size]
            val speed = cfg.speed.coerceIn(0.25f, 2.0f)
            val frameDurationMs = max(MIN_EFFECTIVE_DELAY_MS, (currentFrame.delayMs / speed).toLong())

            drawFrame()

            val needsContinuousTick = (cfg.movementMode == LiveWallpaperConfig.MODE_DRIFT) || gravityActive
            if (needsContinuousTick) {
                if (isTileAnimating) {
                    frameElapsedMs += dtMs
                    if (frameElapsedMs >= frameDurationMs) {
                        frameElapsedMs %= frameDurationMs
                        frameIndex = (frameIndex + 1) % tile.frames.size
                    }
                }
                loopScheduled = true
                mainHandler.postDelayed(drawRunnable, FLOW_TICK_MS)
            } else if (isTileAnimating) {
                frameIndex = (frameIndex + 1) % tile.frames.size
                loopScheduled = true
                mainHandler.postDelayed(drawRunnable, frameDurationMs)
            }
        }

        private fun lockBestCanvas(holder: SurfaceHolder): Canvas? {
            if (!hardwareCanvasFailed && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                try {
                    return holder.lockHardwareCanvas()
                } catch (_: Exception) {
                    hardwareCanvasFailed = true
                }
            }
            return try {
                holder.lockCanvas()
            } catch (_: Exception) {
                null
            }
        }

        private fun drawFrame() {
            val holder = surfaceHolder
            var canvas: Canvas? = null
            try {
                canvas = lockBestCanvas(holder)
                if (canvas == null) return

                val cfg = config
                val tile = loadedTile
                val bgColor = cfg?.backgroundColor ?: 0xFF000000.toInt()
                canvas.drawColor(bgColor)

                if (cfg != null && tile != null && tile.frames.isNotEmpty()) {
                    val idx = cfg.frozenFrameIndex?.coerceIn(0, tile.frames.lastIndex)
                        ?: (frameIndex % tile.frames.size)
                    val frame = tile.frames[idx]
                    val sourceW = frame.bitmap.width.toFloat()
                    val sourceH = frame.bitmap.height.toFloat()
                    val contentW = tile.contentWidth.toFloat()

                    if (sourceW > 0f && sourceH > 0f && contentW > 0f && cfg.columns > 0) {
                        val canvasW = canvas.width.toFloat()
                        val scale = (canvasW / cfg.columns.toFloat()) / contentW
                        val tileW = max(1f, sourceW * scale)
                        val tileH = max(1f, sourceH * scale)

                        // Unit cell dimensions for fractional offset & flow.
                        val cellW = if (cfg.patternMode == "halfDrop") tileW / 2f else tileW
                        val cellH = if (cfg.patternMode == "brick") tileH / 2f else tileH

                        var tx: Float
                        var ty: Float
                        when (cfg.movementMode) {
                            LiveWallpaperConfig.MODE_TILT -> {
                                val maxTiltShift = canvasW * cfg.tiltDepth
                                tx = -cfg.offsetX * cellW + tiltX * maxTiltShift
                                ty = -cfg.offsetY * cellH + tiltY * maxTiltShift
                            }
                            LiveWallpaperConfig.MODE_DRIFT,
                            LiveWallpaperConfig.MODE_GRAVITY -> {
                                tx = -(cfg.offsetX + driftOffsetX) * cellW
                                ty = -(cfg.offsetY + driftOffsetY) * cellH
                            }
                            else -> {
                                tx = -cfg.offsetX * cellW
                                ty = -cfg.offsetY * cellH
                            }
                        }

                        if (cfg.swipeShiftEnabled) {
                            tx -= (launcherXOffset - 0.5f) * canvasW * LAUNCHER_SCROLL_FACTOR
                        }

                        shaderMatrix.reset()
                        shaderMatrix.setScale(tileW / sourceW, tileH / sourceH)
                        shaderMatrix.postTranslate(tx, ty)
                        frame.shader.setLocalMatrix(shaderMatrix)

                        tilePaint.isFilterBitmap = !cfg.crispPixels
                        tilePaint.isAntiAlias = !cfg.crispPixels
                        tilePaint.colorFilter = cfg.tintColor?.let {
                            PorterDuffColorFilter(it, PorterDuff.Mode.SRC_IN)
                        }
                        tilePaint.shader = frame.shader
                        canvas.drawPaint(tilePaint)
                    }
                }
            } catch (_: Exception) {
                // Surface may have been torn down mid-draw; ignore safely.
            } finally {
                if (canvas != null) {
                    try {
                        holder.unlockCanvasAndPost(canvas)
                    } catch (_: Exception) {
                    }
                }
            }
        }

        private fun loadAndPrepareTile(cfg: LiveWallpaperConfig): LoadedTile? {
            val file = File(cfg.tilePath)
            if (!file.isFile) return null
            val lastMod = file.lastModified()

            val rawFrames: List<GifFrameDecoder.Frame>
            val contentW: Int
            val contentH: Int

            val decodedGif = if (GifFrameDecoder.isGif(file)) {
                GifFrameDecoder.decode(file)
            } else {
                null
            }

            if (decodedGif != null && decodedGif.frames.isNotEmpty()) {
                contentW = decodedGif.width
                contentH = decodedGif.height
                rawFrames = decodedGif.frames
            } else {
                val bmp = BitmapFactory.decodeFile(file.absolutePath) ?: return null
                contentW = bmp.width
                contentH = bmp.height
                rawFrames = listOf(GifFrameDecoder.Frame(bmp, GifFrameDecoder.DEFAULT_DELAY_MS))
            }

            val normalizedDeg = ((cfg.rotationDegrees % 360) + 360) % 360
            val needsFill = normalizedDeg != 0 && normalizedDeg % 90 != 0
            val tileMode = if (cfg.patternMode == "mirror") {
                Shader.TileMode.MIRROR
            } else {
                Shader.TileMode.REPEAT
            }
            val prepared = ArrayList<PreparedFrame>(rawFrames.size)

            for (raw in rawFrames) {
                val rotatedBmp = if (normalizedDeg == 0) {
                    raw.bitmap
                } else {
                    val rotated = rotateTileBitmap(raw.bitmap, normalizedDeg, fillCorners = needsFill)
                    if (rotated !== raw.bitmap) {
                        raw.bitmap.recycle()
                    }
                    rotated
                }

                val finalBmp = applyPatternComposite(rotatedBmp, cfg.patternMode)
                if (finalBmp !== rotatedBmp) {
                    rotatedBmp.recycle()
                }

                val shader = BitmapShader(finalBmp, tileMode, tileMode)
                prepared.add(PreparedFrame(finalBmp, shader, raw.delayMs))
            }

            return LoadedTile(
                tilePath = cfg.tilePath,
                tileLastModified = lastMod,
                rotationDegrees = cfg.rotationDegrees,
                patternMode = cfg.patternMode,
                contentWidth = contentW,
                contentHeight = contentH,
                frames = prepared,
            )
        }

        /**
         * Builds a seamless 2-row (`brick`) or 2-column (`halfDrop`) periodic
         * tile so it renders in a single GPU [BitmapShader] draw call.
         */
        private fun applyPatternComposite(source: Bitmap, patternMode: String): Bitmap {
            val w = source.width
            val h = source.height
            if (w <= 0 || h <= 0) return source
            return when (patternMode) {
                "brick" -> {
                    val out = Bitmap.createBitmap(w, h * 2, Bitmap.Config.ARGB_8888)
                    val c = Canvas(out)
                    val halfW = w / 2f
                    c.drawBitmap(source, 0f, 0f, null)
                    c.drawBitmap(source, halfW, h.toFloat(), null)
                    c.drawBitmap(source, halfW - w, h.toFloat(), null)
                    out
                }
                "halfDrop" -> {
                    val out = Bitmap.createBitmap(w * 2, h, Bitmap.Config.ARGB_8888)
                    val c = Canvas(out)
                    val halfH = h / 2f
                    c.drawBitmap(source, 0f, 0f, null)
                    c.drawBitmap(source, w.toFloat(), halfH, null)
                    c.drawBitmap(source, w.toFloat(), halfH - h, null)
                    out
                }
                else -> source
            }
        }

        /**
         * Rotates [source] around its center by [degrees] (0..359), matching
         * `rotateTileImage` in Flutter's `tiler.dart`:
         * - 90°/180°/270°: exact pixel rotation (supersample = 1).
         * - 45°/135° (when [fillCorners] is true): fills the expanded rotated
         *   bounding box with a repeated [BitmapShader] at 2× supersample,
         *   then downsamples cleanly.
         */
        private fun rotateTileBitmap(
            source: Bitmap,
            degrees: Int,
            fillCorners: Boolean,
            maxDimension: Int = 1024,
        ): Bitmap {
            val normalized = ((degrees % 360) + 360) % 360
            if (normalized == 0) return source

            val isRightAngle = normalized % 90 == 0
            val rad = Math.toRadians(normalized.toDouble())
            val cosT = abs(cos(rad))
            val sinT = abs(sin(rad))

            val srcW = source.width.toDouble()
            val srcH = source.height.toDouble()
            val bboxW = srcW * cosT + srcH * sinT
            val bboxH = srcW * sinT + srcH * cosT

            var scale = 1.0
            val longest = max(bboxW, bboxH)
            if (longest > maxDimension) {
                scale = maxDimension / longest
            }

            val outW = max(1, (bboxW * scale).roundToInt())
            val outH = max(1, (bboxH * scale).roundToInt())

            var ss = if (isRightAngle) 1 else 2
            if (ss > 1) {
                val longestOut = max(outW, outH)
                if (longestOut * ss > maxDimension) {
                    ss = max(1, floor(maxDimension.toDouble() / longestOut).toInt())
                }
            }

            val ssW = outW * ss
            val ssH = outH * ss
            val intermediate = Bitmap.createBitmap(ssW, ssH, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(intermediate)

            if (ss > 1) {
                canvas.scale(ss.toFloat(), ss.toFloat())
            }
            canvas.translate(outW / 2f, outH / 2f)
            canvas.rotate(normalized.toFloat())
            canvas.scale(scale.toFloat(), scale.toFloat())

            val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            if (fillCorners) {
                val shader = BitmapShader(source, Shader.TileMode.REPEAT, Shader.TileMode.REPEAT)
                val m = Matrix()
                m.setTranslate(-source.width / 2f, -source.height / 2f)
                shader.setLocalMatrix(m)
                paint.shader = shader
                val extentW = (outW + source.width).toFloat()
                val extentH = (outH + source.height).toFloat()
                canvas.drawRect(-extentW, -extentH, extentW, extentH, paint)
            } else {
                canvas.drawBitmap(source, -source.width / 2f, -source.height / 2f, paint)
            }

            if (ss == 1) return intermediate

            val result = Bitmap.createScaledBitmap(intermediate, outW, outH, true)
            if (result !== intermediate) {
                intermediate.recycle()
            }
            return result
        }
    }

    companion object {
        /** Floor (~40 FPS max) to protect battery even at 2x speed on fast GIFs. */
        private const val MIN_EFFECTIVE_DELAY_MS = 25L

        /** Smooth ~30 FPS tick interval for drift and gravity flow. */
        private const val FLOW_TICK_MS = 33L

        /** Max horizontal shift from multi-page launcher swipe (fraction of screen width). */
        private const val LAUNCHER_SCROLL_FACTOR = 0.35f

        /** Radial deadzone (~4° in normalized tanh(angle / 0.35) space) for Gravity mode. */
        private const val GRAVITY_DEADZONE = 0.20f

        /** Velocity damping time constant (seconds) for Gravity mode inertia. */
        private const val GRAVITY_DAMP_TAU_SEC = 0.18f

        /** Velocity threshold below which Gravity mode coasts to rest and sleeps. */
        private const val VELOCITY_EPSILON = 0.002f
    }
}

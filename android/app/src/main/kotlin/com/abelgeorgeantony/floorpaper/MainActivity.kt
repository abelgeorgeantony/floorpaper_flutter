package com.abelgeorgeantony.floorpaper

import android.app.Activity
import android.app.WallpaperManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.ContentValues
import android.content.Intent
import android.graphics.BitmapFactory
import android.graphics.Rect
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.DisplayMetrics
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {

    private val channelName = "floorpaper/wallpaper"
    private val tiltChannelName = "floorpaper/tilt_motion"
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var tiltEventSink: EventChannel.EventSink? = null
    private var previewTiltTracker: TiltMotionTracker? = null

    private var pendingLivePickerResult: MethodChannel.Result? = null
    private var pendingPickImageResult: MethodChannel.Result? = null

    // Snapshot used to roll back safely if the user cancels the live picker.
    private var wasLiveActiveBeforePicker = false
    private var stagedPreviousConfig: LiveWallpaperConfig? = null
    private var stagedPreviousBackupPath: String? = null

    private var pendingLaunchAction: String? = null

    private companion object {
        private const val REQ_LIVE_WALLPAPER = 4091
        private const val REQ_PICK_IMAGE = 4092
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        captureLaunchAction(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        captureLaunchAction(intent)
    }

    private fun captureLaunchAction(intent: Intent?) {
        val component = intent?.component?.className ?: ""
        if (component.endsWith("LiveWallpaperSettingsActivity")) {
            pendingLaunchAction = "live_settings"
        }
    }

    override fun onPause() {
        previewTiltTracker?.stop()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        if (tiltEventSink != null) {
            previewTiltTracker?.start()
        }
    }

    override fun onDestroy() {
        previewTiltTracker?.stop()
        previewTiltTracker = null
        tiltEventSink = null
        pendingLivePickerResult?.success(false)
        pendingLivePickerResult = null
        pendingPickImageResult?.success(null)
        pendingPickImageResult = null
        executor.shutdownNow()
        super.onDestroy()
    }

    // Real display size, including the area behind the status/nav bars.
    private fun realScreenSize(): Pair<Int, Int> {
        val width: Int
        val height: Int
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val bounds = windowManager.maximumWindowMetrics.bounds
            width = bounds.width()
            height = bounds.height()
        } else {
            val metrics = DisplayMetrics()
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay.getRealMetrics(metrics)
            width = metrics.widthPixels
            height = metrics.heightPixels
        }
        // Wallpapers are portrait, even if the app is open in landscape.
        return if (width > height) Pair(height, width) else Pair(width, height)
    }

    private fun isLiveWallpaperActive(): Boolean {
        return try {
            val wm = WallpaperManager.getInstance(applicationContext)
            val info = wm.wallpaperInfo ?: return false
            info.packageName == packageName &&
                info.serviceName == FloorpaperLiveWallpaperService::class.java.name
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Copies [sourceFile] into a dedicated protected directory inside app files
     * so deleting tiles from the library can never break an active live wallpaper.
     */
    private fun copyToProtectedLiveSlot(sourceFile: File): File {
        val dir = File(applicationContext.filesDir, "active_live_wallpaper")
        if (!dir.exists()) dir.mkdirs()
        val ext = sourceFile.extension.lowercase().ifEmpty { "png" }
        val dest = File(dir, "live_${System.currentTimeMillis()}.$ext")
        sourceFile.copyTo(dest, overwrite = true)

        // Clean up older live-slot files other than the current & rollback backup.
        val keep = setOf(dest.absolutePath, stagedPreviousBackupPath)
        dir.listFiles()?.forEach { f ->
            if (f.absolutePath !in keep) {
                try {
                    f.delete()
                } catch (_: Exception) {
                }
            }
        }
        return dest
    }

    private fun rollbackStagedConfigIfNeeded() {
        val prev = stagedPreviousConfig
        stagedPreviousConfig = null
        stagedPreviousBackupPath = null
        if (prev != null) {
            LiveWallpaperConfig.save(applicationContext, prev)
        }
    }

    private fun clearStagedRollback() {
        val oldBackup = stagedPreviousBackupPath
        stagedPreviousConfig = null
        stagedPreviousBackupPath = null
        if (oldBackup != null) {
            val activePath = LiveWallpaperConfig.load(applicationContext)?.tilePath
            if (oldBackup != activePath) {
                try {
                    File(oldBackup).delete()
                } catch (_: Exception) {
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_LIVE_WALLPAPER) {
            val pending = pendingLivePickerResult
            pendingLivePickerResult = null
            // If our live service was ALREADY active before opening the picker,
            // only RESULT_OK means confirmed — otherwise pressing Back/Cancel
            // would falsely look active and overwrite the previous wallpaper!
            val applied = if (wasLiveActiveBeforePicker) {
                resultCode == Activity.RESULT_OK
            } else {
                (resultCode == Activity.RESULT_OK) || isLiveWallpaperActive()
            }
            if (applied) {
                clearStagedRollback()
            } else {
                rollbackStagedConfigIfNeeded()
            }
            pending?.success(applied)
            return
        }

        if (requestCode == REQ_PICK_IMAGE) {
            val pending = pendingPickImageResult
            pendingPickImageResult = null
            val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
            if (uri == null) {
                pending?.success(null)
                return
            }
            executor.execute {
                try {
                    val copied = copyUriToTempFile(uri)
                    mainHandler.post { pending?.success(copied) }
                } catch (e: Exception) {
                    mainHandler.post {
                        pending?.error("IMPORT_FAILED", e.message ?: "Could not read selected image", null)
                    }
                }
            }
            return
        }

        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun copyUriToTempFile(uri: Uri): Map<String, String> {
        val cr = applicationContext.contentResolver
        var displayName = "Custom Tile"
        cr.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) {
                    val raw = cursor.getString(idx)
                    if (!raw.isNullOrBlank()) displayName = raw
                }
            }
        }

        val mime = cr.getType(uri) ?: ""
        val extFromName = displayName.substringAfterLast('.', "").lowercase()
        val ext = when {
            extFromName in setOf("png", "jpg", "jpeg", "webp", "gif") -> extFromName
            mime.contains("gif") -> "gif"
            mime.contains("webp") -> "webp"
            mime.contains("jpeg") || mime.contains("jpg") -> "jpg"
            else -> "png"
        }

        val baseName = displayName.substringBeforeLast('.').ifBlank { "Custom Tile" }
        val tempFile = File(applicationContext.cacheDir, "imported_${System.currentTimeMillis()}.$ext")
        cr.openInputStream(uri)?.use { input ->
            FileOutputStream(tempFile).use { output ->
                input.copyTo(output)
            }
        } ?: throw IllegalStateException("Could not open selected image.")

        return mapOf(
            "path" to tempFile.absolutePath,
            "displayName" to baseName,
        )
    }

    private fun savePngToGallery(sourceFile: File, displayName: String): String {
        val safeName = displayName.replace(Regex("[^A-Za-z0-9 _-]"), "_").trim().ifEmpty { "floorpaper" }
        val fileName = "${safeName}_${System.currentTimeMillis()}.png"

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/Floorpaper")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val resolver = applicationContext.contentResolver
            val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Could not create MediaStore entry")
            try {
                resolver.openOutputStream(uri)?.use { out ->
                    FileInputStream(sourceFile).use { input -> input.copyTo(out) }
                } ?: throw IllegalStateException("Could not open gallery output stream")
                values.clear()
                values.put(MediaStore.Images.Media.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                return fileName
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        } else {
            @Suppress("DEPRECATION")
            val dir = File(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
                "Floorpaper",
            )
            if (!dir.exists()) dir.mkdirs()
            val outFile = File(dir, fileName)
            sourceFile.copyTo(outFile, overwrite = true)
            return outFile.name
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            tiltChannelName,
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                val gravityMode = (arguments as? Map<*, *>)?.get("gravityMode") as? Boolean ?: false
                tiltEventSink = events
                previewTiltTracker?.stop()
                previewTiltTracker = TiltMotionTracker(
                    context = applicationContext,
                    gravityMode = gravityMode,
                ) { x, y ->
                    tiltEventSink?.success(doubleArrayOf(x.toDouble(), y.toDouble()))
                }.also { it.start() }
            }

            override fun onCancel(arguments: Any?) {
                previewTiltTracker?.stop()
                previewTiltTracker = null
                tiltEventSink = null
            }
        })

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeLaunchAction" -> {
                    val action = pendingLaunchAction
                    pendingLaunchAction = null
                    result.success(action)
                }

                "getWallpaperInfo" -> {
                    try {
                        val (screenW, screenH) = realScreenSize()
                        val wm = WallpaperManager.getInstance(applicationContext)
                        result.success(
                            mapOf(
                                "screenWidth" to screenW,
                                "screenHeight" to screenH,
                                "suggestedWidth" to wm.desiredMinimumWidth,
                                "suggestedHeight" to wm.desiredMinimumHeight
                            )
                        )
                    } catch (e: Exception) {
                        result.error("WALLPAPER_INFO_ERROR", e.message, null)
                    }
                }

                "isLiveWallpaperActive" -> {
                    result.success(isLiveWallpaperActive())
                }

                "setLiveWallpaperConfig" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_ARGUMENTS", "path is required", null)
                        return@setMethodCallHandler
                    }
                    val file = File(path)
                    if (!file.exists()) {
                        result.error("FILE_NOT_FOUND", "Tile file does not exist", null)
                        return@setMethodCallHandler
                    }

                    val columns = call.argument<Int>("columns") ?: 8
                    val bgColor = (call.argument<Number>("backgroundColor")?.toLong() ?: 0xFF000000L).toInt()
                    val offsetX = call.argument<Number>("offsetX")?.toFloat() ?: 0f
                    val offsetY = call.argument<Number>("offsetY")?.toFloat() ?: 0f
                    val rotationDegrees = call.argument<Int>("rotationDegrees") ?: 0
                    val speed = call.argument<Number>("speed")?.toFloat() ?: 1.0f
                    val crispPixels = call.argument<Boolean>("crispPixels") ?: false
                    val patternMode = call.argument<String>("patternMode") ?: "grid"
                    val tintColor = call.argument<Number>("tintColor")?.toLong()?.toInt()
                    val movementMode = LiveWallpaperConfig.normalizeMovementMode(
                        call.argument<String>("movementMode"),
                    )
                    val tiltDepth = call.argument<Number>("tiltDepth")?.toFloat()
                        ?: LiveWallpaperConfig.DEFAULT_TILT_DEPTH
                    val defaultFlow = if (movementMode == LiveWallpaperConfig.MODE_GRAVITY) {
                        LiveWallpaperConfig.DEFAULT_GRAVITY_SPEED
                    } else {
                        LiveWallpaperConfig.DEFAULT_DRIFT_SPEED
                    }
                    val flowSpeed = call.argument<Number>("flowSpeed")?.toFloat() ?: defaultFlow
                    val driftAngle = call.argument<Int>("driftAngle") ?: 0
                    val swipeShiftEnabled = call.argument<Boolean>("swipeShiftEnabled") ?: false
                    val frozenFrameIndex = call.argument<Number>("frozenFrameIndex")?.toInt()
                        ?.takeIf { it >= 0 }
                    val stageForPicker = call.argument<Boolean>("stageForPicker") ?: false

                    executor.execute {
                        try {
                            if (stageForPicker) {
                                val prev = LiveWallpaperConfig.load(applicationContext)
                                stagedPreviousConfig = prev
                                stagedPreviousBackupPath = prev?.tilePath
                            } else {
                                stagedPreviousConfig = null
                                stagedPreviousBackupPath = null
                            }

                            val protectedFile = copyToProtectedLiveSlot(file)
                            LiveWallpaperConfig.save(
                                applicationContext,
                                LiveWallpaperConfig(
                                    tilePath = protectedFile.absolutePath,
                                    columns = columns,
                                    backgroundColor = bgColor,
                                    offsetX = offsetX,
                                    offsetY = offsetY,
                                    rotationDegrees = rotationDegrees,
                                    speed = speed,
                                    crispPixels = crispPixels,
                                    patternMode = patternMode,
                                    tintColor = tintColor,
                                    movementMode = movementMode,
                                    tiltDepth = tiltDepth,
                                    flowSpeed = flowSpeed,
                                    driftAngle = driftAngle,
                                    swipeShiftEnabled = swipeShiftEnabled,
                                    frozenFrameIndex = frozenFrameIndex,
                                ),
                            )
                            val active = isLiveWallpaperActive()
                            mainHandler.post { result.success(active) }
                        } catch (e: Exception) {
                            mainHandler.post {
                                result.error("LIVE_CONFIG_ERROR", e.message, null)
                            }
                        }
                    }
                }

                "openLiveWallpaperPicker" -> {
                    if (pendingLivePickerResult != null) {
                        result.error("PICKER_ALREADY_OPEN", "Live wallpaper picker is already open", null)
                        return@setMethodCallHandler
                    }
                    wasLiveActiveBeforePicker = isLiveWallpaperActive()
                    pendingLivePickerResult = result
                    try {
                        val intent = Intent(WallpaperManager.ACTION_CHANGE_LIVE_WALLPAPER).apply {
                            putExtra(
                                WallpaperManager.EXTRA_LIVE_WALLPAPER_COMPONENT,
                                ComponentName(this@MainActivity, FloorpaperLiveWallpaperService::class.java),
                            )
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_LIVE_WALLPAPER)
                    } catch (_: ActivityNotFoundException) {
                        try {
                            val fallback = Intent(WallpaperManager.ACTION_LIVE_WALLPAPER_CHOOSER)
                            @Suppress("DEPRECATION")
                            startActivityForResult(fallback, REQ_LIVE_WALLPAPER)
                        } catch (e: Exception) {
                            pendingLivePickerResult = null
                            rollbackStagedConfigIfNeeded()
                            result.error(
                                "LIVE_WALLPAPER_UNSUPPORTED",
                                "This device does not support live wallpapers.",
                                e.message,
                            )
                        }
                    } catch (e: Exception) {
                        pendingLivePickerResult = null
                        rollbackStagedConfigIfNeeded()
                        result.error("LIVE_WALLPAPER_ERROR", e.message, null)
                    }
                }

                "pickImageFromDevice" -> {
                    if (pendingPickImageResult != null) {
                        result.error("PICKER_ALREADY_OPEN", "Image picker is already open", null)
                        return@setMethodCallHandler
                    }
                    pendingPickImageResult = result
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "image/*"
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_PICK_IMAGE)
                    } catch (e: Exception) {
                        pendingPickImageResult = null
                        result.error("PICK_IMAGE_ERROR", e.message, null)
                    }
                }

                "saveImageToGallery" -> {
                    val path = call.argument<String>("path")
                    val displayName = call.argument<String>("displayName") ?: "Floorpaper"
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_ARGUMENTS", "path is required", null)
                        return@setMethodCallHandler
                    }
                    executor.execute {
                        try {
                            val file = File(path)
                            if (!file.exists()) throw IllegalStateException("Rendered file does not exist")
                            val savedName = savePngToGallery(file, displayName)
                            mainHandler.post { result.success(savedName) }
                        } catch (e: Exception) {
                            mainHandler.post {
                                result.error("SAVE_GALLERY_FAILED", e.message, null)
                            }
                        }
                    }
                }

                "shareImageFile" -> {
                    val path = call.argument<String>("path")
                    val subject = call.argument<String>("subject") ?: "Floorpaper Wallpaper"
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_ARGUMENTS", "path is required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val src = File(path)
                        if (!src.exists()) {
                            result.error("FILE_NOT_FOUND", "Share file does not exist", null)
                            return@setMethodCallHandler
                        }
                        val shareDir = File(applicationContext.cacheDir, "shared_wallpapers")
                        if (!shareDir.exists()) shareDir.mkdirs()
                        val shareFile = File(shareDir, "floorpaper_share.png")
                        src.copyTo(shareFile, overwrite = true)

                        val uri = FileProvider.getUriForFile(
                            applicationContext,
                            "${applicationContext.packageName}.fileprovider",
                            shareFile,
                        )
                        val shareIntent = Intent(Intent.ACTION_SEND).apply {
                            type = "image/png"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            putExtra(Intent.EXTRA_SUBJECT, subject)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(Intent.createChooser(shareIntent, "Share wallpaper"))
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SHARE_FAILED", e.message, null)
                    }
                }

                "setWallpaperFromFile" -> {
                    val path = call.argument<String>("path")
                    val target = call.argument<String>("target")
                    val hintWidth = call.argument<Int>("hintWidth")
                    val hintHeight = call.argument<Int>("hintHeight")

                    if (path == null || target == null) {
                        result.error("INVALID_ARGUMENTS", "path and target are required", null)
                        return@setMethodCallHandler
                    }

                    executor.execute {
                        try {
                            val file = File(path)
                            if (!file.exists()) {
                                throw IllegalStateException("Wallpaper file does not exist")
                            }

                            // Full-quality decode (RGB_565 caused colour banding).
                            val bitmap = BitmapFactory.decodeFile(file.absolutePath)
                                ?: throw IllegalStateException("Could not decode wallpaper bitmap")

                            val wm = WallpaperManager.getInstance(applicationContext)

                            if (hintWidth != null && hintHeight != null) {
                                wm.suggestDesiredDimensions(hintWidth, hintHeight)
                            }

                            val flags = when (target) {
                                "home" -> WallpaperManager.FLAG_SYSTEM
                                "lock" -> WallpaperManager.FLAG_LOCK
                                "both" -> WallpaperManager.FLAG_SYSTEM or WallpaperManager.FLAG_LOCK
                                else -> {
                                    bitmap.recycle()
                                    throw IllegalArgumentException("Unknown wallpaper target")
                                }
                            }

                            // Crop hint = the whole image, so Android doesn't pick its own crop.
                            wm.setBitmap(bitmap, Rect(0, 0, bitmap.width, bitmap.height), true, flags)
                            bitmap.recycle()

                            mainHandler.post { result.success(true) }
                        } catch (e: SecurityException) {
                            mainHandler.post { result.error("PERMISSION_DENIED", e.message, null) }
                        } catch (e: Exception) {
                            mainHandler.post { result.error("SET_WALLPAPER_FAILED", e.message, null) }
                        }
                    }
                }

                else -> {
                    result.notImplemented()
                }
            }
        }
    }
}

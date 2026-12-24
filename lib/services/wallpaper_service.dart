import 'package:flutter/services.dart';

import '../models/current_wallpaper.dart';
import '../models/screen_info.dart';
import '../models/tiling_config.dart';
import '../models/wallpaper_target.dart';

class PickedDeviceImage {
  final String path;
  final String displayName;

  const PickedDeviceImage({required this.path, required this.displayName});
}

class LiveWallpaperState {
  final bool active;
  final bool coversLock;
  final String? tilePath;

  const LiveWallpaperState({
    required this.active,
    required this.coversLock,
    this.tilePath,
  });
}

class WallpaperService {
  static const MethodChannel _channel =
      MethodChannel('floorpaper/wallpaper');
  static const EventChannel _tiltChannel =
      EventChannel('floorpaper/tilt_motion');

  /// Registers a callback invoked when Android delivers an `ACTION_SEND` image
  /// intent while the app is already running.
  void setSharedImagesHandler(VoidCallback? onReady) {
    if (onReady == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedImagesReady') {
        onReady();
      }
    });
  }

  /// Streams normalized phone-tilt motion offsets `(-1.0 .. +1.0)` from the
  /// native [TiltMotionTracker] so the Preview screen mirrors the live
  /// wallpaper's exact tilt physics.
  Stream<({double x, double y})> tiltMotionStream({bool gravityMode = false}) {
    return _tiltChannel
        .receiveBroadcastStream({'gravityMode': gravityMode}).map((event) {
      if (event is List && event.length >= 2) {
        final x = (event[0] as num).toDouble();
        final y = (event[1] as num).toDouble();
        return (x: x, y: y);
      }
      return (x: 0.0, y: 0.0);
    });
  }

  Future<ScreenInfo> getScreenInfo() async {
    final result = await _channel.invokeMethod<Map<Object?, Object?>>(
      'getWallpaperInfo',
    );
    if (result == null) throw StateError('Could not read screen info.');

    int read(String key) {
      final value = result[key];
      if (value is! int) throw StateError('Invalid value for $key.');
      return value;
    }

    return ScreenInfo(
      screenWidth: read('screenWidth'),
      screenHeight: read('screenHeight'),
      suggestedWidth: read('suggestedWidth'),
      suggestedHeight: read('suggestedHeight'),
    );
  }

  Future<void> setWallpaperFromFile({
    required String filePath,
    required WallpaperTarget target,
    int? hintWidth,
    int? hintHeight,
  }) async {
    await _channel.invokeMethod<void>('setWallpaperFromFile', {
      'path': filePath,
      'target': target.platformName,
      'hintWidth': hintWidth,
      'hintHeight': hintHeight,
    });
  }

  /// Returns true if Floorpaper's native live wallpaper service is currently
  /// set as the active system wallpaper.
  Future<bool> isLiveWallpaperActive() async {
    final active = await _channel.invokeMethod<bool>('isLiveWallpaperActive');
    return active ?? false;
  }

  /// Returns live wallpaper active status, whether it also covers the lock
  /// screen, and the protected live tile file path on disk.
  Future<LiveWallpaperState> getLiveWallpaperState() async {
    try {
      final map = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getLiveWallpaperState',
      );
      if (map == null) {
        return const LiveWallpaperState(active: false, coversLock: false);
      }
      return LiveWallpaperState(
        active: map['active'] as bool? ?? false,
        coversLock: map['coversLock'] as bool? ?? false,
        tilePath: map['tilePath'] as String?,
      );
    } catch (_) {
      return const LiveWallpaperState(active: false, coversLock: false);
    }
  }

  /// Persists the live wallpaper configuration for the native service.
  ///
  /// Copies the tile file into a protected live-wallpaper slot so deleting
  /// tiles in the library cannot break the active wallpaper.
  ///
  /// When [stageForPicker] is true, the previous config is snapshotted so
  /// [openLiveWallpaperPicker] can roll back cleanly if the user cancels.
  Future<bool> setLiveWallpaperConfig({
    required String filePath,
    required int columns,
    required int backgroundColor,
    required double offsetX,
    required double offsetY,
    required int rotationDegrees,
    required double speed,
    bool crispPixels = false,
    TilePatternMode patternMode = TilePatternMode.grid,
    int? tintColor,
    MovementMode movementMode = MovementMode.none,
    double tiltDepth = CurrentWallpaper.defaultTiltDepth,
    double flowSpeed = CurrentWallpaper.defaultDriftSpeed,
    int driftAngle = 0,
    bool swipeShiftEnabled = false,
    int? frozenFrameIndex,
    bool stageForPicker = false,
  }) async {
    final active = await _channel.invokeMethod<bool>('setLiveWallpaperConfig', {
      'path': filePath,
      'columns': columns,
      'backgroundColor': backgroundColor,
      'offsetX': offsetX,
      'offsetY': offsetY,
      'rotationDegrees': rotationDegrees,
      'speed': speed,
      'crispPixels': crispPixels,
      'patternMode': patternMode.name,
      'tintColor': tintColor,
      'movementMode': movementMode.name,
      'tiltDepth': tiltDepth,
      'flowSpeed': flowSpeed,
      'driftAngle': driftAngle,
      'swipeShiftEnabled': swipeShiftEnabled,
      'frozenFrameIndex': frozenFrameIndex,
      'stageForPicker': stageForPicker,
    });
    return active ?? false;
  }

  /// Opens Android's live wallpaper confirmation screen targeting Floorpaper.
  ///
  /// Returns `true` if the user confirmed and activated the live wallpaper.
  /// If cancelled while a previous config was staged, native restores it.
  Future<bool> openLiveWallpaperPicker() async {
    final applied =
        await _channel.invokeMethod<bool>('openLiveWallpaperPicker');
    return applied ?? false;
  }

  /// Opens Android's document picker (`ACTION_OPEN_DOCUMENT`) for one or more
  /// images/GIFs and copies the selected files into temporary readable paths.
  Future<List<PickedDeviceImage>> pickImagesFromDevice() async {
    final result = await _channel.invokeMethod<List<Object?>>(
      'pickImagesFromDevice',
    );
    return _parsePickedList(result);
  }

  /// Single-image picker retained for compatibility.
  Future<PickedDeviceImage?> pickImageFromDevice() async {
    final result = await _channel.invokeMethod<Map<Object?, Object?>>(
      'pickImageFromDevice',
    );
    if (result == null) return null;
    final path = result['path'] as String?;
    if (path == null || path.isEmpty) return null;
    final name = result['displayName'] as String? ?? 'Custom Tile';
    return PickedDeviceImage(path: path, displayName: name);
  }

  /// Consumes any image(s) shared to Floorpaper via Android `ACTION_SEND`.
  Future<List<PickedDeviceImage>> consumeSharedImages() async {
    try {
      final result = await _channel.invokeMethod<List<Object?>>(
        'consumeSharedImages',
      );
      return _parsePickedList(result);
    } catch (_) {
      return const [];
    }
  }

  List<PickedDeviceImage> _parsePickedList(List<Object?>? raw) {
    if (raw == null || raw.isEmpty) return const [];
    final items = <PickedDeviceImage>[];
    for (final entry in raw) {
      if (entry is Map<Object?, Object?>) {
        final path = entry['path'] as String?;
        if (path != null && path.isNotEmpty) {
          final name = entry['displayName'] as String? ?? 'Custom Tile';
          items.add(PickedDeviceImage(path: path, displayName: name));
        }
      }
    }
    return items;
  }

  /// Opens an `http` or `https` URL in the user's browser via `ACTION_VIEW`.
  Future<bool> openUrl(String url) async {
    try {
      final opened = await _channel.invokeMethod<bool>('openUrl', {'url': url});
      return opened ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Saves a rendered wallpaper PNG to `Pictures/Floorpaper` via MediaStore
  /// (or external Pictures directory with runtime permission on API 24–28).
  Future<String?> saveImageToGallery({
    required String filePath,
    required String displayName,
  }) async {
    return _channel.invokeMethod<String>('saveImageToGallery', {
      'path': filePath,
      'displayName': displayName,
    });
  }

  /// Opens Android's share sheet for a rendered wallpaper PNG via FileProvider.
  Future<void> shareImageFile({
    required String filePath,
    String? subject,
  }) async {
    await _channel.invokeMethod<void>('shareImageFile', {
      'path': filePath,
      'subject': subject,
    });
  }

  /// Returns `'live_settings'` if the app was launched from Android's live
  /// wallpaper picker Settings button, consuming the flag once read.
  Future<String?> consumeLaunchAction() async {
    try {
      return await _channel.invokeMethod<String>('consumeLaunchAction');
    } catch (_) {
      return null;
    }
  }
}

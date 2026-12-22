import 'tiling_config.dart';
import 'wallpaper_mode.dart';
import 'wallpaper_target.dart';

class CurrentWallpaper {
  final String tileId;
  final int columns;

  /// Kept for backward compatibility when loading older saved records.
  final int pages;

  /// Kept for backward compatibility when loading older saved records.
  final WallpaperMode mode;

  final WallpaperTarget target;
  final DateTime appliedAt;

  /// ARGB int (e.g. 0xFFFFFFFF for white). Backwards-compatible default
  /// is opaque black.
  final int backgroundColor;

  /// Pattern alignment, fraction of a tile. Range [-0.5, 0.5].
  final double offsetX;
  final double offsetY;

  /// Applied tile rotation in whole degrees. Range [-180, 180].
  /// Defaults to 0 so older saved records load without rotation.
  final int rotationDegrees;

  /// True when applied via the native Android live wallpaper service.
  final bool isLive;

  /// Playback speed multiplier for live wallpapers (range [0.25, 2.0]).
  final double animationSpeed;

  /// Nearest-neighbor pixel sampling for crisp retro/monochrome tiles.
  final bool crispPixels;

  /// Repetition pattern mode (grid / brick / halfDrop / mirror).
  final TilePatternMode patternMode;

  /// Optional ARGB foreground tint applied to transparent/monochrome tiles.
  final int? tintColor;

  /// Optional continuous drift speed (tiles/sec, 0.0 = off) for live wallpaper.
  final double driftSpeed;

  /// Drift direction angle in degrees (0..359) when [driftSpeed] > 0.
  final int driftAngle;

  /// Whether phone-tilt motion (plus home-screen swipe shift) is enabled for live mode.
  final bool tiltMotionEnabled;

  const CurrentWallpaper({
    required this.tileId,
    required this.columns,
    required this.pages,
    required this.mode,
    required this.target,
    required this.appliedAt,
    this.backgroundColor = 0xFF000000,
    this.offsetX = 0.0,
    this.offsetY = 0.0,
    this.rotationDegrees = 0,
    this.isLive = false,
    this.animationSpeed = 1.0,
    this.crispPixels = false,
    this.patternMode = TilePatternMode.grid,
    this.tintColor,
    this.driftSpeed = 0.0,
    this.driftAngle = 0,
    this.tiltMotionEnabled = false,
  });

  String get configSummary {
    final parts = <String>[];
    if (isLive) {
      parts.add(driftSpeed > 0.001 ? 'Live Drift' : 'Live');
    }
    parts.add('Columns: $columns');
    if (patternMode != TilePatternMode.grid) {
      parts.add(patternMode.label);
    }
    if (isLive && (animationSpeed - 1.0).abs() > 0.01) {
      final s =
          animationSpeed.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
      parts.add('$s×');
    }
    return parts.join(' · ');
  }

  String get targetLabel {
    switch (target) {
      case WallpaperTarget.home:
        return 'Home';
      case WallpaperTarget.lock:
        return 'Lock';
      case WallpaperTarget.both:
        return 'Both';
    }
  }

  Map<String, dynamic> toJson() {
    return {
      'tileId': tileId,
      'columns': columns,
      'pages': pages,
      'mode': mode.name,
      'target': target.name,
      'appliedAt': appliedAt.toIso8601String(),
      'backgroundColor': backgroundColor,
      'offsetX': offsetX,
      'offsetY': offsetY,
      'rotationDegrees': rotationDegrees,
      if (isLive) 'isLive': true,
      if (isLive) 'animationSpeed': animationSpeed,
      if (crispPixels) 'crispPixels': true,
      if (patternMode != TilePatternMode.grid) 'patternMode': patternMode.name,
      if (tintColor != null) 'tintColor': tintColor,
      if (driftSpeed > 0.001) 'driftSpeed': driftSpeed,
      if (driftSpeed > 0.001) 'driftAngle': driftAngle,
      if (tiltMotionEnabled) 'tiltMotionEnabled': true,
    };
  }

  factory CurrentWallpaper.fromJson(Map<String, dynamic> json) {
    return CurrentWallpaper(
      tileId: json['tileId'] as String? ?? '',
      columns: json['columns'] as int? ?? 8,
      pages: json['pages'] as int? ?? 1,
      mode: WallpaperMode.values.firstWhere(
        (e) => e.name == json['mode'],
        orElse: () => WallpaperMode.singlePage,
      ),
      target: WallpaperTarget.values.firstWhere(
        (e) => e.name == json['target'],
        orElse: () => WallpaperTarget.home,
      ),
      appliedAt: DateTime.tryParse(json['appliedAt'] as String? ?? '') ??
          DateTime.now(),
      backgroundColor: json['backgroundColor'] as int? ?? 0xFF000000,
      offsetX: (json['offsetX'] as num?)?.toDouble() ?? 0.0,
      offsetY: (json['offsetY'] as num?)?.toDouble() ?? 0.0,
      rotationDegrees: (json['rotationDegrees'] as num?)?.toInt() ?? 0,
      isLive: json['isLive'] as bool? ?? false,
      animationSpeed: (json['animationSpeed'] as num?)?.toDouble() ?? 1.0,
      crispPixels: json['crispPixels'] as bool? ?? false,
      patternMode: TilePatternMode.fromName(json['patternMode'] as String?),
      tintColor: (json['tintColor'] as num?)?.toInt(),
      driftSpeed: (json['driftSpeed'] as num?)?.toDouble() ?? 0.0,
      driftAngle: (json['driftAngle'] as num?)?.toInt() ?? 0,
      tiltMotionEnabled: json['tiltMotionEnabled'] as bool? ?? false,
    );
  }
}

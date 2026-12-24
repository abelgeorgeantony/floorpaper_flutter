import 'tiling_config.dart';
import 'wallpaper_mode.dart';
import 'wallpaper_target.dart';

/// Mutually exclusive spatial movement modes for live wallpapers.
enum MovementMode {
  none,
  tilt,
  drift,
  gravity;

  String get label {
    switch (this) {
      case MovementMode.none:
        return 'None';
      case MovementMode.tilt:
        return 'Tilt';
      case MovementMode.drift:
        return 'Drift';
      case MovementMode.gravity:
        return 'Gravity';
    }
  }

  static MovementMode fromName(String? name) {
    if (name == 'still') return MovementMode.none;
    for (final mode in values) {
      if (mode.name == name) return mode;
    }
    return MovementMode.none;
  }
}

class CurrentWallpaper {
  static const double defaultTiltDepth = 0.08;
  static const double minTiltDepth = 0.04;
  static const double maxTiltDepth = 0.14;

  static const double defaultDriftSpeed = 0.25;
  static const double defaultGravitySpeed = 0.45;
  static const double minFlowSpeed = 0.05;
  static const double minGravityFlowSpeed = 0.10;
  static const double maxFlowSpeed = 1.0;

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

  /// Applied tile rotation in whole degrees, normalized to [0, 360) in 45° steps.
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

  /// Mutually exclusive spatial movement mode when [isLive] is true.
  final MovementMode movementMode;

  /// Max horizontal/vertical depth shift fraction of screen width in [MovementMode.tilt].
  /// Range [0.04, 0.14], default 0.08.
  final double tiltDepth;

  /// Fixed speed in [MovementMode.drift] or max speed in [MovementMode.gravity]
  /// (tiles/sec, range [0.05, 1.0]).
  final double flowSpeed;

  /// Drift direction angle in degrees (0..315 in 45° steps) when [movementMode] is [MovementMode.drift].
  final int driftAngle;

  /// Controls launcher horizontal scroll shift (`LAUNCHER_SCROLL_FACTOR`) independently
  /// of gyroscope/tilt sensors.
  final bool swipeShiftEnabled;

  /// Optional 0-based frame index to freeze an animated tile on, in BOTH static PNG
  /// export/apply and the Android live wallpaper engine. `null` = play normally.
  final int? frozenFrameIndex;

  /// Snapshot metadata kept alongside the saved wallpaper record so the Home/Lock
  /// carousel card stays accurate even if the original tile is later deleted or hidden.
  final String? tileName;
  final String? tileSnapshotPath;
  final bool tileAnimated;
  final int tileFrameCount;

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
    this.movementMode = MovementMode.none,
    this.tiltDepth = defaultTiltDepth,
    this.flowSpeed = defaultDriftSpeed,
    this.driftAngle = 0,
    this.swipeShiftEnabled = false,
    this.frozenFrameIndex,
    this.tileName,
    this.tileSnapshotPath,
    this.tileAnimated = false,
    this.tileFrameCount = 1,
  });

  CurrentWallpaper copyWith({
    WallpaperTarget? target,
    String? tileName,
    String? tileSnapshotPath,
  }) =>
      CurrentWallpaper(
        tileId: tileId,
        columns: columns,
        pages: pages,
        mode: mode,
        target: target ?? this.target,
        appliedAt: appliedAt,
        backgroundColor: backgroundColor,
        offsetX: offsetX,
        offsetY: offsetY,
        rotationDegrees: rotationDegrees,
        isLive: isLive,
        animationSpeed: animationSpeed,
        crispPixels: crispPixels,
        patternMode: patternMode,
        tintColor: tintColor,
        movementMode: movementMode,
        tiltDepth: tiltDepth,
        flowSpeed: flowSpeed,
        driftAngle: driftAngle,
        swipeShiftEnabled: swipeShiftEnabled,
        frozenFrameIndex: frozenFrameIndex,
        tileName: tileName ?? this.tileName,
        tileSnapshotPath: tileSnapshotPath ?? this.tileSnapshotPath,
        tileAnimated: tileAnimated,
        tileFrameCount: tileFrameCount,
      );

  String get configSummary {
    final parts = <String>[];
    if (isLive) {
      switch (movementMode) {
        case MovementMode.none:
          parts.add('Live');
        case MovementMode.tilt:
          parts.add('Live Tilt');
        case MovementMode.drift:
          parts.add('Live Drift');
        case MovementMode.gravity:
          parts.add('Live Gravity');
      }
    }
    parts.add('Columns: $columns');
    if (patternMode != TilePatternMode.grid) {
      parts.add(patternMode.label);
    }
    if (frozenFrameIndex != null) {
      parts.add('Frame ${frozenFrameIndex! + 1}');
    } else if (isLive && (animationSpeed - 1.0).abs() > 0.01) {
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
      if (isLive) 'movementMode': movementMode.name,
      if (isLive && movementMode == MovementMode.tilt) 'tiltDepth': tiltDepth,
      if (isLive &&
          (movementMode == MovementMode.drift ||
              movementMode == MovementMode.gravity))
        'flowSpeed': flowSpeed,
      if (isLive && movementMode == MovementMode.drift)
        'driftAngle': driftAngle,
      if (isLive && swipeShiftEnabled) 'swipeShiftEnabled': true,
      if (frozenFrameIndex != null && frozenFrameIndex! >= 0)
        'frozenFrameIndex': frozenFrameIndex,
      if (tileName != null && tileName!.isNotEmpty) 'tileName': tileName,
      if (tileSnapshotPath != null && tileSnapshotPath!.isNotEmpty)
        'tileSnapshotPath': tileSnapshotPath,
      if (tileAnimated) 'tileAnimated': true,
      if (tileFrameCount > 1) 'tileFrameCount': tileFrameCount,
    };
  }

  factory CurrentWallpaper.fromJson(Map<String, dynamic> json) {
    final rawMovementMode = json['movementMode'] as String?;
    final legacyDriftSpeed = (json['driftSpeed'] as num?)?.toDouble() ?? 0.0;
    final legacyTiltMotion = json['tiltMotionEnabled'] as bool? ?? false;

    final MovementMode movementMode;
    final double flowSpeed;
    final bool swipeShiftEnabled;

    if (rawMovementMode != null) {
      movementMode = MovementMode.fromName(rawMovementMode);
      final defaultFlow = movementMode == MovementMode.gravity
          ? defaultGravitySpeed
          : defaultDriftSpeed;
      flowSpeed = ((json['flowSpeed'] as num?)?.toDouble() ?? defaultFlow)
          .clamp(minFlowSpeed, maxFlowSpeed);
      swipeShiftEnabled = json['swipeShiftEnabled'] as bool? ??
          (movementMode == MovementMode.tilt);
    } else if (legacyDriftSpeed > 0.001) {
      movementMode = MovementMode.drift;
      flowSpeed = legacyDriftSpeed.clamp(minFlowSpeed, maxFlowSpeed);
      swipeShiftEnabled = json['swipeShiftEnabled'] as bool? ?? false;
    } else if (legacyTiltMotion) {
      movementMode = MovementMode.tilt;
      flowSpeed = defaultDriftSpeed;
      swipeShiftEnabled = true;
    } else {
      movementMode = MovementMode.none;
      flowSpeed = defaultDriftSpeed;
      swipeShiftEnabled = false;
    }

    final tiltDepth =
        ((json['tiltDepth'] as num?)?.toDouble() ?? defaultTiltDepth)
            .clamp(minTiltDepth, maxTiltDepth);
    final rawRotation = (json['rotationDegrees'] as num?)?.toInt() ?? 0;
    final normalizedRotation = ((rawRotation % 360) + 360) % 360;
    final rawAngle = (json['driftAngle'] as num?)?.toInt() ?? 0;
    final normalizedAngle = ((rawAngle % 360) + 360) % 360;
    final rawFrozen = (json['frozenFrameIndex'] as num?)?.toInt();
    final frozenFrameIndex =
        (rawFrozen != null && rawFrozen >= 0) ? rawFrozen : null;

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
      rotationDegrees: normalizedRotation,
      isLive: json['isLive'] as bool? ?? false,
      animationSpeed: (json['animationSpeed'] as num?)?.toDouble() ?? 1.0,
      crispPixels: json['crispPixels'] as bool? ?? false,
      patternMode: TilePatternMode.fromName(json['patternMode'] as String?),
      tintColor: (json['tintColor'] as num?)?.toInt(),
      movementMode: movementMode,
      tiltDepth: tiltDepth,
      flowSpeed: flowSpeed,
      driftAngle: normalizedAngle,
      swipeShiftEnabled: swipeShiftEnabled,
      frozenFrameIndex: frozenFrameIndex,
      tileName: json['tileName'] as String?,
      tileSnapshotPath: json['tileSnapshotPath'] as String?,
      tileAnimated: json['tileAnimated'] as bool? ?? false,
      tileFrameCount: (json['tileFrameCount'] as num?)?.toInt() ?? 1,
    );
  }
}

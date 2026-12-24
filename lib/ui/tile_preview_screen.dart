import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../config/app_config.dart';
import '../models/current_wallpaper.dart';
import '../models/remote_catalog.dart';
import '../models/screen_info.dart';
import '../models/tile.dart';
import '../models/tiling_config.dart';
import '../models/wallpaper_mode.dart';
import '../models/wallpaper_target.dart';
import '../services/app_settings_store.dart';
import '../services/current_wallpaper_store.dart';
import '../services/download_manager.dart';
import '../services/tiler.dart';
import '../services/wallpaper_service.dart';
import '../utils/image_utils.dart';
import 'theme/app_theme.dart';
import 'widgets/background_color_picker.dart';

part 'preview/preview_apply_sheet.dart';
part 'preview/preview_layout_tab.dart';
part 'preview/preview_motion_tab.dart';
part 'preview/preview_style_tab.dart';
part 'preview/preview_painters.dart';

class TilePreviewScreen extends StatefulWidget {
  final Tile? tile;

  /// Optional remote tile preview before downloading from the Store.
  final RemoteCatalog? remoteCatalog;
  final RemoteTile? remoteTile;

  final int? initialColumns;

  /// When reopening a saved wallpaper, pass the previously-chosen background
  /// color so we don't override the user's choice with an auto-suggestion.
  final Color? initialBackgroundColor;

  /// Previously-saved pattern alignment. Fraction of a tile, range [-0.5, 0.5).
  final double? initialOffsetX;
  final double? initialOffsetY;

  /// Previously-saved tile rotation in whole degrees (normalized to 0..315 in 45° steps).
  final int? initialRotationDegrees;

  /// Previously-saved animation playback speed for live wallpapers (0.25–2.0).
  final double? initialSpeed;

  /// Previously-saved crisp-pixel filtering flag.
  final bool? initialCrispPixels;

  /// Previously-saved repetition pattern mode.
  final TilePatternMode? initialPatternMode;

  /// Previously-saved optional foreground tint color.
  final Color? initialTintColor;

  /// Previously-saved live wallpaper movement mode and parameters.
  final MovementMode? initialMovementMode;
  final double? initialTiltDepth;
  final double? initialFlowSpeed;
  final int? initialDriftAngle;
  final bool? initialSwipeShiftEnabled;

  /// Previously-saved frozen frame index for animated tiles (both static & live).
  final int? initialFrozenFrameIndex;

  /// True when editing a saved wallpaper that was applied in live mode.
  final bool initialIsLive;

  /// Non-null when this screen was opened to edit an already-applied
  /// wallpaper. Shows target context in the top bar and tracks dirty state
  /// against the saved configuration.
  final WallpaperTarget? editingTarget;

  const TilePreviewScreen({
    super.key,
    this.tile,
    this.remoteCatalog,
    this.remoteTile,
    this.initialColumns,
    this.initialBackgroundColor,
    this.initialOffsetX,
    this.initialOffsetY,
    this.initialRotationDegrees,
    this.initialSpeed,
    this.initialCrispPixels,
    this.initialPatternMode,
    this.initialTintColor,
    this.initialMovementMode,
    this.initialTiltDepth,
    this.initialFlowSpeed,
    this.initialDriftAngle,
    this.initialSwipeShiftEnabled,
    this.initialFrozenFrameIndex,
    this.initialIsLive = false,
    this.editingTarget,
  }) : assert(
          tile != null || (remoteCatalog != null && remoteTile != null),
          'Provide either a local tile or remoteCatalog + remoteTile.',
        );

  @override
  State<TilePreviewScreen> createState() => _TilePreviewScreenState();
}

class _EditorSnapshot {
  final int columns;
  final TilePatternMode patternMode;
  final int rotationDegrees;
  final double offsetX;
  final double offsetY;
  final bool crispPixels;
  final int backgroundColor;
  final int? tintColor;
  final bool outputLive;
  final MovementMode movementMode;
  final double tiltDepth;
  final double driftFlowSpeed;
  final double gravityFlowSpeed;
  final int driftAngle;
  final bool swipeShiftEnabled;
  final bool tileAnimationEnabled;
  final int frozenFrameIndex;
  final double speed;

  const _EditorSnapshot({
    required this.columns,
    required this.patternMode,
    required this.rotationDegrees,
    required this.offsetX,
    required this.offsetY,
    required this.crispPixels,
    required this.backgroundColor,
    required this.tintColor,
    required this.outputLive,
    required this.movementMode,
    required this.tiltDepth,
    required this.driftFlowSpeed,
    required this.gravityFlowSpeed,
    required this.driftAngle,
    required this.swipeShiftEnabled,
    required this.tileAnimationEnabled,
    required this.frozenFrameIndex,
    required this.speed,
  });
}

const int _minColumns = 1;
const int _maxColumns = 40;

const int _rotationStep = 45;

const double _minSpeed = 0.25;
const double _maxSpeed = 2.0;
const int _speedDivisions = 7;

const double _minTiltDepth = CurrentWallpaper.minTiltDepth;
const double _maxTiltDepth = CurrentWallpaper.maxTiltDepth;

const double _minDriftSpeed = CurrentWallpaper.minFlowSpeed;
const double _minGravitySpeed = CurrentWallpaper.minGravityFlowSpeed;
const double _maxFlowSpeed = CurrentWallpaper.maxFlowSpeed;

const double _gravityDeadzone = 0.20;
const double _gravityDampTauSec = 0.18;
const double _gravityVelocityEpsilon = 0.002;

const List<({int angle, String shortLabel, String label})> _driftDirections = [
  // Row 1: Cardinals (N, E, S, W)
  (angle: 270, shortLabel: 'N', label: 'Up'),
  (angle: 0, shortLabel: 'E', label: 'Right'),
  (angle: 90, shortLabel: 'S', label: 'Down'),
  (angle: 180, shortLabel: 'W', label: 'Left'),
  // Row 2: Diagonals (NE, SE, SW, NW)
  (angle: 315, shortLabel: 'NE', label: 'Up-right'),
  (angle: 45, shortLabel: 'SE', label: 'Down-right'),
  (angle: 135, shortLabel: 'SW', label: 'Down-left'),
  (angle: 225, shortLabel: 'NW', label: 'Up-left'),
];

/// Normalizes any angle (including legacy negative angles like -45°/-90°)
/// into wrapping 45° steps in `[0, 315]`.
int _normalizeRotation(int degrees) {
  final positive = ((degrees % 360) + 360) % 360;
  return (((positive / _rotationStep).round() * _rotationStep) % 360);
}

/// Wraps a fractional tile offset continuously into `[-0.5, 0.5)`.
double _wrapSignedOffset(double value) {
  final wrapped = (((value + 0.5) % 1.0) + 1.0) % 1.0 - 0.5;
  return wrapped.abs() < 0.0005 ? 0.0 : wrapped;
}

double _snapSpeed(double speed) =>
    ((speed.clamp(_minSpeed, _maxSpeed) / 0.25).round() * 0.25)
        .clamp(_minSpeed, _maxSpeed);

class _TilePreviewScreenState extends State<TilePreviewScreen> {
  final WallpaperService _wallpaperService = WallpaperService();
  final CurrentWallpaperStore _currentWallpaperStore = CurrentWallpaperStore();
  final DownloadManager _downloadManager = DownloadManager.instance;
  final AppSettings _settings = AppSettings.instance;

  final ScrollController _dockScrollController = ScrollController();
  bool _dockCanScrollDown = false;

  Tile? _resolvedTile;
  double? _remoteDownloadProgress;

  void _updateState(VoidCallback fn) => setState(fn);

  ui.Image? _sourceImage;
  List<ui.Image> _sourceFrames = const [];
  List<Duration> _frameDelays = const [];
  int _frameIndex = 0;
  Timer? _frameTimer;
  Timer? _motionTimer;
  double _speed = 1.0;
  bool _liveWallpaperActive = false;
  bool _isActiveLiveTile = false;

  // Explicit Static vs Live output mode & unified motion state.
  bool _outputLive = false;
  bool _userTouchedOutputMode = false;
  MovementMode _movementMode = MovementMode.none;
  double _tiltDepth = CurrentWallpaper.defaultTiltDepth;
  double _driftFlowSpeed = CurrentWallpaper.defaultDriftSpeed;
  double _gravityFlowSpeed = CurrentWallpaper.defaultGravitySpeed;
  int _driftAngle = 0;
  bool _swipeShiftEnabled = false;
  bool _userTouchedSwipeShift = false;

  // Real tile animation playback toggle & frozen frame index (WYSIWYG).
  bool _tileAnimationEnabled = true;
  int _frozenFrameIndex = 0;

  // Preview motion physics state (mirrors native FloorpaperLiveWallpaperService).
  double _previewDriftX = 0.0;
  double _previewDriftY = 0.0;
  double _previewVelX = 0.0;
  double _previewVelY = 0.0;
  double _previewTiltX = 0.0;
  double _previewTiltY = 0.0;
  StreamSubscription<({double x, double y})>? _tiltSub;
  bool? _tiltSubGravityMode;
  DateTime? _lastMotionTick;

  ScreenInfo? _screen;
  String? _error;

  String? _status;
  bool _statusIsError = false;
  Timer? _statusTimer;

  int _columns = 8;
  bool _crispPixels = false;
  TilePatternMode _patternMode = TilePatternMode.grid;

  bool _hasTransparency = false;
  Color _backgroundColor = const Color(0xFF000000);
  Color? _tintColor;
  List<Color> _dominantColors = const [];

  double _offsetX = 0.0;
  double _offsetY = 0.0;
  int _rotationDegrees = 0;

  // Pre-rotated / pre-staggered frames matching `_rotationDegrees` & `_patternMode`.
  List<ui.Image> _preparedFrames = const [];
  Timer? _prepareDebounce;
  int _prepareGeneration = 0;

  // Initial config snapshot captured once `_load()` completes.
  _EditorSnapshot? _initialSnapshot;
  bool _bypassPopConfirm = false;

  bool _applying = false;
  bool _downloadingRemote = false;

  // HUD visibility & transient hint timers.
  bool _hudHidden = false;
  bool _showHiddenHudHint = false;
  Timer? _hiddenHudHintTimer;

  bool _motionHudDismissed = false;
  bool _motionHudAutoFaded = false;
  Timer? _motionHudFadeTimer;

  _EditorTab _activeTab = _EditorTab.layout;

  bool get _isRemotePreviewOnly => _resolvedTile == null;
  String get _tileId => _resolvedTile?.id ?? widget.remoteTile!.id;
  String get _tileName => _resolvedTile?.name ?? widget.remoteTile!.name;

  bool get _isAnimated => _sourceFrames.length > 1;
  bool get _isTileAnimatingNow =>
      _outputLive && _isAnimated && _tileAnimationEnabled;

  bool get _isContinuousFlowActive =>
      _outputLive &&
      (_movementMode == MovementMode.drift ||
          _movementMode == MovementMode.gravity);

  bool get _canAct =>
      !_applying &&
      _sourceImage != null &&
      _screen != null &&
      _error == null;

  int get _clampedFrozenFrameIndex {
    if (_sourceFrames.isEmpty) return 0;
    return _frozenFrameIndex.clamp(0, _sourceFrames.length - 1);
  }

  int get _activeFrameIndex {
    if (_sourceFrames.isEmpty) return 0;
    if (!_outputLive || !_tileAnimationEnabled) {
      return _clampedFrozenFrameIndex;
    }
    return _frameIndex % _sourceFrames.length;
  }

  double get _activeFlowSpeed => _movementMode == MovementMode.gravity
      ? _gravityFlowSpeed
      : _driftFlowSpeed;

  bool get _hasOffset => _offsetX.abs() > 0.001 || _offsetY.abs() > 0.001;

  int get _initialColumns => _initialSnapshot?.columns ?? widget.initialColumns ?? 8;
  int get _initialRotation =>
      _initialSnapshot?.rotationDegrees ??
      _normalizeRotation(widget.initialRotationDegrees ?? 0);
  double get _initialSpeed =>
      _initialSnapshot?.speed ?? _snapSpeed(widget.initialSpeed ?? 1.0);
  double get _initialTiltDepth =>
      _initialSnapshot?.tiltDepth ?? CurrentWallpaper.defaultTiltDepth;
  double get _initialDriftSpeed =>
      _initialSnapshot?.driftFlowSpeed ?? CurrentWallpaper.defaultDriftSpeed;
  double get _initialGravitySpeed =>
      _initialSnapshot?.gravityFlowSpeed ??
      CurrentWallpaper.defaultGravitySpeed;

  bool get _hasColumnsChanged => _columns != _initialColumns;
  bool get _hasRotationChanged => _rotationDegrees != _initialRotation;
  bool get _hasSpeedChanged => (_speed - _initialSpeed).abs() > 0.01;
  bool get _hasTiltDepthChanged =>
      (_tiltDepth - _initialTiltDepth).abs() > 0.001;
  bool get _hasDriftSpeedChanged =>
      (_driftFlowSpeed - _initialDriftSpeed).abs() > 0.005;
  bool get _hasGravitySpeedChanged =>
      (_gravityFlowSpeed - _initialGravitySpeed).abs() > 0.005;

  bool get _hasUnsavedChanges {
    final init = _initialSnapshot;
    if (init == null) return false;

    if (_columns != init.columns) return true;
    if (_patternMode != init.patternMode) return true;
    if (_rotationDegrees != init.rotationDegrees) return true;
    if ((_offsetX - init.offsetX).abs() > 0.001) return true;
    if ((_offsetY - init.offsetY).abs() > 0.001) return true;
    if (_crispPixels != init.crispPixels) return true;
    if (_backgroundColor.toARGB32() != init.backgroundColor) return true;
    if (_tintColor?.toARGB32() != init.tintColor) return true;
    if (_outputLive != init.outputLive) return true;

    if (_outputLive) {
      if (_movementMode != init.movementMode) return true;
      if (_swipeShiftEnabled != init.swipeShiftEnabled) return true;
      if (_movementMode == MovementMode.tilt &&
          (_tiltDepth - init.tiltDepth).abs() > 0.001) {
        return true;
      }
      if (_movementMode == MovementMode.drift) {
        if ((_driftFlowSpeed - init.driftFlowSpeed).abs() > 0.005) return true;
        if (_driftAngle != init.driftAngle) return true;
      }
      if (_movementMode == MovementMode.gravity &&
          (_gravityFlowSpeed - init.gravityFlowSpeed).abs() > 0.005) {
        return true;
      }
    }

    if (_isAnimated) {
      if (_outputLive) {
        if (_tileAnimationEnabled != init.tileAnimationEnabled) return true;
        if (_tileAnimationEnabled && (_speed - init.speed).abs() > 0.01) {
          return true;
        }
        if (!_tileAnimationEnabled &&
            _clampedFrozenFrameIndex != init.frozenFrameIndex) {
          return true;
        }
      } else {
        if (_clampedFrozenFrameIndex != init.frozenFrameIndex) return true;
      }
    }

    return false;
  }

  ui.Image? get _currentSourceFrame {
    if (_sourceFrames.isEmpty) return _sourceImage;
    return _sourceFrames[_activeFrameIndex];
  }

  ui.Image? get _currentDisplayFrame {
    if (_preparedFrames.isNotEmpty) {
      return _preparedFrames[_activeFrameIndex % _preparedFrames.length];
    }
    return _currentSourceFrame;
  }

  _EditorSnapshot _captureSnapshot() => _EditorSnapshot(
        columns: _columns,
        patternMode: _patternMode,
        rotationDegrees: _rotationDegrees,
        offsetX: _offsetX,
        offsetY: _offsetY,
        crispPixels: _crispPixels,
        backgroundColor: _backgroundColor.toARGB32(),
        tintColor: _tintColor?.toARGB32(),
        outputLive: _outputLive,
        movementMode: _movementMode,
        tiltDepth: _tiltDepth,
        driftFlowSpeed: _driftFlowSpeed,
        gravityFlowSpeed: _gravityFlowSpeed,
        driftAngle: _driftAngle,
        swipeShiftEnabled: _swipeShiftEnabled,
        tileAnimationEnabled: _tileAnimationEnabled,
        frozenFrameIndex: _clampedFrozenFrameIndex,
        speed: _speed,
      );

  @override
  void initState() {
    super.initState();
    _resolvedTile = widget.tile;

    _columns =
        (widget.initialColumns ?? _columns).clamp(_minColumns, _maxColumns);
    _offsetX = _wrapSignedOffset(widget.initialOffsetX ?? 0.0);
    _offsetY = _wrapSignedOffset(widget.initialOffsetY ?? 0.0);
    _rotationDegrees = _normalizeRotation(widget.initialRotationDegrees ?? 0);
    _speed = _snapSpeed(widget.initialSpeed ?? 1.0);
    _patternMode = widget.initialPatternMode ?? TilePatternMode.grid;
    _tintColor = widget.initialTintColor;

    _movementMode = widget.initialMovementMode ?? MovementMode.none;
    _tiltDepth = (widget.initialTiltDepth ?? CurrentWallpaper.defaultTiltDepth)
        .clamp(_minTiltDepth, _maxTiltDepth);
    if (_movementMode == MovementMode.drift &&
        widget.initialFlowSpeed != null) {
      _driftFlowSpeed =
          widget.initialFlowSpeed!.clamp(_minDriftSpeed, _maxFlowSpeed);
    }
    if (_movementMode == MovementMode.gravity &&
        widget.initialFlowSpeed != null) {
      _gravityFlowSpeed =
          widget.initialFlowSpeed!.clamp(_minGravitySpeed, _maxFlowSpeed);
    }
    _driftAngle = ((widget.initialDriftAngle ?? 0) % 360 + 360) % 360;
    _userTouchedSwipeShift = widget.initialSwipeShiftEnabled != null;
    _swipeShiftEnabled =
        widget.initialSwipeShiftEnabled ?? (_movementMode == MovementMode.tilt);

    _tileAnimationEnabled = widget.initialFrozenFrameIndex == null;
    _frozenFrameIndex = (widget.initialFrozenFrameIndex ?? 0).clamp(0, 100000);

    final initialAnimHint = (widget.tile?.isAnimated ?? false) ||
        (widget.remoteTile?.animated ?? false);
    if (widget.editingTarget != null) {
      _outputLive = widget.initialIsLive;
    } else {
      _outputLive = widget.initialIsLive || initialAnimHint;
    }

    if (widget.initialCrispPixels != null) {
      _crispPixels = widget.initialCrispPixels!;
    } else if (_resolvedTile != null) {
      _crispPixels = _resolvedTile!.suggestsCrispPixels;
    } else if (widget.remoteTile != null) {
      final rt = widget.remoteTile!;
      final maxSide = rt.width > rt.height ? rt.width : rt.height;
      _crispPixels = rt.category == 'monochrome' ||
          rt.category == 'icons' ||
          (maxSide > 0 && maxSide <= 64);
    }

    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

    _load();
  }

  void _scheduleDockScrollCheck() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_dockScrollController.hasClients) return;
      final pos = _dockScrollController.position;
      final canScroll =
          pos.maxScrollExtent > 6 && pos.pixels < pos.maxScrollExtent - 6;
      if (canScroll != _dockCanScrollDown) {
        setState(() => _dockCanScrollDown = canScroll);
      }
    });
  }

  void _setStatus(String? message, {bool isError = false}) {
    _statusTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _status = message;
      _statusIsError = isError;
    });
    if (message != null && !isError) {
      _statusTimer = Timer(const Duration(milliseconds: 3500), () {
        if (mounted && _status == message) {
          setState(() => _status = null);
        }
      });
    }
  }

  void _clearStatus() {
    if (_status == null) return;
    _statusTimer?.cancel();
    _status = null;
    _statusIsError = false;
  }

  void _enterHiddenHud() {
    _hiddenHudHintTimer?.cancel();
    setState(() {
      _hudHidden = true;
      _showHiddenHudHint = true;
    });
    _hiddenHudHintTimer = Timer(const Duration(seconds: 2), () {
      if (mounted && _hudHidden) {
        setState(() => _showHiddenHudHint = false);
      }
    });
  }

  void _exitHiddenHud() {
    _hiddenHudHintTimer?.cancel();
    if (!_hudHidden) return;
    setState(() {
      _hudHidden = false;
      _showHiddenHudHint = false;
    });
  }

  void _bumpMotionHudVisibility() {
    _motionHudFadeTimer?.cancel();
    if (_motionHudAutoFaded && mounted) {
      setState(() => _motionHudAutoFaded = false);
    }
    // In Drift mode the direction arrow is static once chosen; fade it gently
    // after 3.5s so it does not obstruct the center preview.
    if (_activeTab == _EditorTab.motion &&
        _outputLive &&
        _movementMode == MovementMode.drift &&
        !_motionHudDismissed) {
      _motionHudFadeTimer = Timer(const Duration(milliseconds: 3500), () {
        if (mounted &&
            _activeTab == _EditorTab.motion &&
            _movementMode == MovementMode.drift) {
          setState(() => _motionHudAutoFaded = true);
        }
      });
    }
  }

  void _syncPreviewMotion() {
    if (!mounted) return;

    if (!_outputLive) {
      _frameTimer?.cancel();
      _motionTimer?.cancel();
      _stopTiltPreview();
      _previewDriftX = 0.0;
      _previewDriftY = 0.0;
      _previewVelX = 0.0;
      _previewVelY = 0.0;
      return;
    }

    // 1. Tile frame playback timer.
    if (_isTileAnimatingNow) {
      if (_frameTimer == null || !_frameTimer!.isActive) {
        _scheduleNextFrame();
      }
    } else {
      _frameTimer?.cancel();
    }

    // 2. Tilt sensor stream (ONLY for Tilt or Gravity modes).
    final needsSensor = _movementMode == MovementMode.tilt ||
        _movementMode == MovementMode.gravity;
    if (needsSensor) {
      final wantGravity = _movementMode == MovementMode.gravity;
      if (_tiltSub == null || _tiltSubGravityMode != wantGravity) {
        _startTiltPreview(gravityMode: wantGravity);
      }
    } else {
      _stopTiltPreview();
    }

    // 3. Continuous 33ms flow loop (ONLY for Drift or Gravity modes).
    final needsFlowTimer = _movementMode == MovementMode.drift ||
        _movementMode == MovementMode.gravity;
    if (needsFlowTimer) {
      if (_motionTimer == null || !_motionTimer!.isActive) {
        _startMotionTimer();
      }
    } else {
      _motionTimer?.cancel();
      _previewDriftX = 0.0;
      _previewDriftY = 0.0;
      _previewVelX = 0.0;
      _previewVelY = 0.0;
    }
  }

  void _startTiltPreview({required bool gravityMode}) {
    _tiltSub?.cancel();
    _tiltSubGravityMode = gravityMode;
    _tiltSub =
        _wallpaperService.tiltMotionStream(gravityMode: gravityMode).listen(
      (tilt) {
        if (!mounted || !_outputLive) return;
        if (_movementMode != MovementMode.tilt &&
            _movementMode != MovementMode.gravity) {
          return;
        }
        setState(() {
          _previewTiltX = tilt.x;
          _previewTiltY = tilt.y;
        });
      },
      onError: (_) {
        // Ignore on platforms/tests without native tilt sensor channel.
      },
    );
  }

  void _stopTiltPreview() {
    _tiltSub?.cancel();
    _tiltSub = null;
    _tiltSubGravityMode = null;
    _previewTiltX = 0.0;
    _previewTiltY = 0.0;
  }

  @override
  void dispose() {
    _dockScrollController.dispose();
    _statusTimer?.cancel();
    _hiddenHudHintTimer?.cancel();
    _motionHudFadeTimer?.cancel();
    _tiltSub?.cancel();
    _tiltSub = null;
    _frameTimer?.cancel();
    _motionTimer?.cancel();
    _prepareDebounce?.cancel();
    _prepareGeneration++;
    _disposePrepared();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const []);
    for (final img in _sourceFrames) {
      img.dispose();
    }
    _sourceFrames = const [];
    _sourceImage = null;
    super.dispose();
  }

  Future<void> _load() async {
    if (_error != null && mounted) {
      setState(() => _error = null);
    }
    try {
      final AnimatedTileFrames decoded;
      if (_resolvedTile != null) {
        decoded = await loadTileFramesForTile(_resolvedTile!);
      } else {
        final rt = widget.remoteTile!;
        final cat = widget.remoteCatalog!;
        if (_downloadManager.isDownloaded(rt.id)) {
          final locals = await _downloadManager.repository.store.loadTiles();
          Tile? match;
          for (final t in locals) {
            if (t.id == rt.id) {
              match = t;
              break;
            }
          }
          if (match != null) {
            _resolvedTile = match;
            decoded = await loadTileFramesForTile(match);
          } else {
            final bytes = await _downloadManager.repository
                .downloadBytes(cat.fileUrl(rt));
            decoded = await loadTileFramesFromBytes(bytes);
          }
        } else {
          final bytes = await _downloadManager.repository
              .downloadBytes(cat.fileUrl(rt));
          decoded = await loadTileFramesFromBytes(bytes);
        }
      }

      final firstFrame = decoded.first;

      final screenFuture = _wallpaperService.getScreenInfo();
      final transparencyFuture = framesHaveTransparency(decoded.frames);
      final dominantFuture = extractDominantColors(firstFrame);
      final liveActiveFuture = _wallpaperService
          .isLiveWallpaperActive()
          .catchError((_) => false);
      final currentHomeFuture = _currentWallpaperStore
          .loadFor(WallpaperTarget.home)
          .catchError((_) => null);

      final screen = await screenFuture;
      final hasTransparency = await transparencyFuture;
      final dominant = await dominantFuture;
      final liveActive = await liveActiveFuture;
      final currentHome = await currentHomeFuture;

      if (!mounted) {
        decoded.dispose();
        return;
      }

      Color initialBg = const Color(0xFF000000);
      if (widget.initialBackgroundColor != null) {
        initialBg = widget.initialBackgroundColor!;
      } else if (hasTransparency) {
        final suggested = await suggestBackgroundColorForFrames(decoded.frames);
        initialBg = Color(suggested);
        if (!mounted) {
          decoded.dispose();
          return;
        }
      }

      final isActiveLiveTile = liveActive &&
          currentHome?.isLive == true &&
          currentHome?.tileId == _tileId;

      setState(() {
        _sourceFrames = decoded.frames;
        _frameDelays = decoded.delays;
        _frozenFrameIndex = decoded.frames.isEmpty
            ? 0
            : _frozenFrameIndex.clamp(0, decoded.frames.length - 1);
        _frameIndex = _tileAnimationEnabled ? 0 : _frozenFrameIndex;
        _sourceImage = firstFrame;
        _screen = screen;
        _hasTransparency = hasTransparency;
        _dominantColors = dominant;
        _backgroundColor = initialBg;
        _liveWallpaperActive = liveActive;
        _isActiveLiveTile = isActiveLiveTile;
        if (!_userTouchedOutputMode) {
          if (widget.editingTarget != null) {
            _outputLive = widget.initialIsLive;
          } else {
            _outputLive = widget.initialIsLive ||
                liveActive ||
                decoded.frames.length > 1;
          }
        }
        _initialSnapshot = _captureSnapshot();
      });

      _syncPreviewMotion();
      _scheduleDockScrollCheck();

      if (_rotationDegrees != 0 ||
          _patternMode == TilePatternMode.brick ||
          _patternMode == TilePatternMode.halfDrop) {
        _rebuildPreparedFrames();
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  void _scheduleNextFrame() {
    _frameTimer?.cancel();
    if (!_isTileAnimatingNow || !mounted) return;
    final rawMs = _frameDelays[_frameIndex % _frameDelays.length].inMilliseconds;
    final effectiveMs = (rawMs / _speed).round().clamp(25, 10000);
    _frameTimer = Timer(Duration(milliseconds: effectiveMs), () {
      if (!mounted || !_isTileAnimatingNow) return;
      setState(() {
        _frameIndex = (_frameIndex + 1) % _sourceFrames.length;
      });
      _scheduleNextFrame();
    });
  }

  double _wrapOffset(double value, double period) =>
      ((value % period) + period) % period;

  void _startMotionTimer() {
    _motionTimer?.cancel();
    if (!_outputLive || !mounted) return;
    if (_movementMode != MovementMode.drift &&
        _movementMode != MovementMode.gravity) {
      return;
    }
    _lastMotionTick = DateTime.now();
    _motionTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      if (!mounted ||
          !_outputLive ||
          (_movementMode != MovementMode.drift &&
              _movementMode != MovementMode.gravity)) {
        _motionTimer?.cancel();
        return;
      }
      final now = DateTime.now();
      final dt = now
              .difference(_lastMotionTick ?? now)
              .inMilliseconds
              .clamp(0, 200) /
          1000.0;
      _lastMotionTick = now;
      if (dt <= 0) return;

      final wrap = _patternMode == TilePatternMode.mirror ? 2.0 : 1.0;

      if (_movementMode == MovementMode.drift) {
        final rad = _driftAngle * math.pi / 180.0;
        final step = _driftFlowSpeed * dt;
        // tx = -(offsetX + extraOffsetX) * cellW, so subtracting cos/sin moves
        // the visible pattern in the direction of _driftAngle (0° = right, 90° = down).
        setState(() {
          _previewDriftX =
              _wrapOffset(_previewDriftX - math.cos(rad) * step, wrap);
          _previewDriftY =
              _wrapOffset(_previewDriftY - math.sin(rad) * step, wrap);
        });
      } else if (_movementMode == MovementMode.gravity) {
        final gx = -_previewTiltX;
        final gy = -_previewTiltY;
        final r = math.sqrt(gx * gx + gy * gy);
        double targetVx = 0.0;
        double targetVy = 0.0;
        if (r > _gravityDeadzone) {
          final t = ((r - _gravityDeadzone) / (1.0 - _gravityDeadzone))
              .clamp(0.0, 1.0);
          final mag = t * t * (3.0 - 2.0 * t) * _gravityFlowSpeed;
          targetVx = (gx / r) * mag;
          targetVy = (gy / r) * mag;
        }
        final damp = 1.0 - math.exp(-dt / _gravityDampTauSec);
        _previewVelX += (targetVx - _previewVelX) * damp;
        _previewVelY += (targetVy - _previewVelY) * damp;
        if (_previewVelX.abs() < _gravityVelocityEpsilon && targetVx == 0.0) {
          _previewVelX = 0.0;
        }
        if (_previewVelY.abs() < _gravityVelocityEpsilon && targetVy == 0.0) {
          _previewVelY = 0.0;
        }
        if (_previewVelX != 0.0 || _previewVelY != 0.0) {
          setState(() {
            _previewDriftX =
                _wrapOffset(_previewDriftX - _previewVelX * dt, wrap);
            _previewDriftY =
                _wrapOffset(_previewDriftY - _previewVelY * dt, wrap);
          });
        }
      }
    });
  }

  void _setOutputLive(bool live) {
    if (_outputLive == live) return;
    HapticFeedback.selectionClick();
    setState(() {
      _clearStatus();
      _userTouchedOutputMode = true;
      if (!live && _isAnimated && _tileAnimationEnabled) {
        _frozenFrameIndex = _frameIndex % _sourceFrames.length;
      }
      _outputLive = live;
    });
    _syncPreviewMotion();
    _bumpMotionHudVisibility();
    _scheduleDockScrollCheck();
  }

  void _setMovementMode(MovementMode mode) {
    if (_movementMode == mode) return;
    HapticFeedback.selectionClick();
    setState(() {
      _clearStatus();
      _movementMode = mode;
      if (!_userTouchedSwipeShift) {
        _swipeShiftEnabled = mode == MovementMode.tilt;
      }
      if (mode != MovementMode.drift && mode != MovementMode.gravity) {
        _previewDriftX = 0.0;
        _previewDriftY = 0.0;
      }
      _previewVelX = 0.0;
      _previewVelY = 0.0;
    });
    _syncPreviewMotion();
    _bumpMotionHudVisibility();
    _scheduleDockScrollCheck();
  }

  void _setTileAnimationEnabled(bool enabled) {
    if (_tileAnimationEnabled == enabled) return;
    HapticFeedback.selectionClick();
    setState(() {
      _clearStatus();
      if (!enabled && _isAnimated) {
        _frozenFrameIndex = _frameIndex % _sourceFrames.length;
      } else if (enabled && _isAnimated) {
        _frameIndex = _clampedFrozenFrameIndex;
      }
      _tileAnimationEnabled = enabled;
    });
    _syncPreviewMotion();
    _scheduleDockScrollCheck();
  }

  void _setFrozenFrameIndex(int index) {
    if (_sourceFrames.isEmpty) return;
    final clamped = index.clamp(0, _sourceFrames.length - 1);
    if (clamped == _clampedFrozenFrameIndex) return;
    setState(() {
      _clearStatus();
      _frozenFrameIndex = clamped;
      _frameIndex = clamped;
    });
  }

  void _stepFrozenFrame(int delta) {
    if (_sourceFrames.isEmpty) return;
    final next =
        (_clampedFrozenFrameIndex + delta).clamp(0, _sourceFrames.length - 1);
    if (next == _clampedFrozenFrameIndex) return;
    HapticFeedback.selectionClick();
    _setFrozenFrameIndex(next);
  }

  void _onSpeedChanged(double value) {
    final snapped = _snapSpeed(value);
    if ((snapped - _speed).abs() < 0.001) return;
    setState(() {
      _clearStatus();
      _speed = snapped;
    });
    if (_isTileAnimatingNow) _scheduleNextFrame();
  }

  void _resetSpeed() {
    if (!_hasSpeedChanged) return;
    HapticFeedback.selectionClick();
    _onSpeedChanged(_initialSpeed);
  }

  void _resetTiltDepth() {
    if (!_hasTiltDepthChanged) return;
    HapticFeedback.selectionClick();
    setState(() {
      _clearStatus();
      _tiltDepth = _initialTiltDepth;
    });
  }

  void _resetDriftSpeed() {
    if (!_hasDriftSpeedChanged) return;
    HapticFeedback.selectionClick();
    setState(() {
      _clearStatus();
      _driftFlowSpeed = _initialDriftSpeed;
    });
    _bumpMotionHudVisibility();
  }

  void _resetGravitySpeed() {
    if (!_hasGravitySpeedChanged) return;
    HapticFeedback.selectionClick();
    setState(() {
      _clearStatus();
      _gravityFlowSpeed = _initialGravitySpeed;
    });
  }

  String _formatSpeed(double speed) {
    final s = speed.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
    return '$s×';
  }

  void _onColumnsChanged(int value) {
    if (value < _minColumns || value > _maxColumns) return;
    if (value == _columns) return;
    setState(() {
      _clearStatus();
      _columns = value;
    });
  }

  void _resetColumns() {
    if (!_hasColumnsChanged) return;
    HapticFeedback.selectionClick();
    _onColumnsChanged(_initialColumns);
  }

  void _onBackgroundChanged(Color? color) {
    if (color == null) return;
    if (color.toARGB32() == _backgroundColor.toARGB32()) return;
    setState(() {
      _clearStatus();
      _backgroundColor = color;
    });
  }

  void _onTintChanged(Color? color) {
    if (color?.toARGB32() == _tintColor?.toARGB32()) return;
    setState(() {
      _clearStatus();
      _tintColor = color;
    });
  }

  void _onPatternModeChanged(TilePatternMode mode) {
    if (mode == _patternMode) return;
    HapticFeedback.selectionClick();
    setState(() {
      _clearStatus();
      _patternMode = mode;
    });
    _schedulePreparedRebuild();
  }

  void _resetAllChanges() {
    final init = _initialSnapshot;
    if (init == null || !_hasUnsavedChanges) return;
    HapticFeedback.mediumImpact();
    final needsPrepareRebuild = _rotationDegrees != init.rotationDegrees ||
        _patternMode != init.patternMode;
    setState(() {
      _columns = init.columns;
      _patternMode = init.patternMode;
      _rotationDegrees = init.rotationDegrees;
      _offsetX = init.offsetX;
      _offsetY = init.offsetY;
      _crispPixels = init.crispPixels;
      _backgroundColor = Color(init.backgroundColor);
      _tintColor = init.tintColor != null ? Color(init.tintColor!) : null;
      _outputLive = init.outputLive;
      _movementMode = init.movementMode;
      _tiltDepth = init.tiltDepth;
      _driftFlowSpeed = init.driftFlowSpeed;
      _gravityFlowSpeed = init.gravityFlowSpeed;
      _driftAngle = init.driftAngle;
      _swipeShiftEnabled = init.swipeShiftEnabled;
      _tileAnimationEnabled = init.tileAnimationEnabled;
      _frozenFrameIndex = init.frozenFrameIndex;
      _frameIndex = init.tileAnimationEnabled ? 0 : init.frozenFrameIndex;
      _speed = init.speed;
      _previewDriftX = 0.0;
      _previewDriftY = 0.0;
      _previewVelX = 0.0;
      _previewVelY = 0.0;
    });
    _syncPreviewMotion();
    if (needsPrepareRebuild) {
      _schedulePreparedRebuild();
    }
    _scheduleDockScrollCheck();
    _setStatus('Changes reset.');
  }

  Future<void> _confirmDiscardAndPop() async {
    if (!_hasUnsavedChanges || _applying) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text(
          'You have unsaved wallpaper edits. Leaving now will discard them.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      setState(() => _bypassPopConfirm = true);
      Navigator.of(context).pop();
    }
  }

  // ---------------------------------------------------------------------------
  // Drag-to-align (continuous wrapping in [-0.5, 0.5), paused during flow)
  // ---------------------------------------------------------------------------
  void _onPreviewDragUpdate(DragUpdateDetails details) {
    if (_isContinuousFlowActive) return;
    final content = _sourceImage;
    if (content == null) return;

    final display = MediaQuery.sizeOf(context);
    if (display.width <= 0) return;

    final tiledSource = _currentDisplayFrame ?? content;
    final contentW = content.width.toDouble();
    final sourceW = tiledSource.width.toDouble();
    final sourceH = tiledSource.height.toDouble();
    if (contentW <= 0 || sourceW <= 0 || sourceH <= 0) return;

    final rawDisplayW = (display.width / _columns) * (sourceW / contentW);
    final rawDisplayH = rawDisplayW * (sourceH / sourceW);
    final cellDisplayW = _patternMode == TilePatternMode.halfDrop
        ? rawDisplayW / 2.0
        : rawDisplayW;
    final cellDisplayH =
        _patternMode == TilePatternMode.brick ? rawDisplayH / 2.0 : rawDisplayH;
    if (cellDisplayW <= 0 || cellDisplayH <= 0) return;

    final nextX = _wrapSignedOffset(_offsetX - details.delta.dx / cellDisplayW);
    final nextY = _wrapSignedOffset(_offsetY - details.delta.dy / cellDisplayH);

    if ((nextX - _offsetX).abs() < 0.0005 &&
        (nextY - _offsetY).abs() < 0.0005) {
      return;
    }

    setState(() {
      _clearStatus();
      _offsetX = nextX;
      _offsetY = nextY;
    });
  }

  void _resetAlignment() {
    if (!_hasOffset) return;
    HapticFeedback.selectionClick();
    setState(() {
      _clearStatus();
      _offsetX = 0;
      _offsetY = 0;
    });
  }

  void _onRotationChanged(int value) {
    final normalized = _normalizeRotation(value);
    if (normalized == _rotationDegrees) return;
    setState(() {
      _clearStatus();
      _rotationDegrees = normalized;
    });
    _schedulePreparedRebuild();
  }

  void _resetRotation() {
    if (!_hasRotationChanged) return;
    HapticFeedback.selectionClick();
    _onRotationChanged(_initialRotation);
  }

  void _schedulePreparedRebuild() {
    _prepareDebounce?.cancel();
    _prepareDebounce = Timer(const Duration(milliseconds: 60), () {
      _rebuildPreparedFrames();
    });
  }

  Future<void> _rebuildPreparedFrames() async {
    final frames = _sourceFrames;
    if (frames.isEmpty) return;

    final gen = ++_prepareGeneration;
    final needsStagger = _patternMode == TilePatternMode.brick ||
        _patternMode == TilePatternMode.halfDrop;

    if (_rotationDegrees == 0 && !needsStagger) {
      _disposePrepared();
      if (mounted) setState(() {});
      return;
    }

    final requestedDeg = _rotationDegrees;
    final requestedMode = _patternMode;
    try {
      final needsFill = requestedDeg != 0 && requestedDeg % 90 != 0;
      final maxDim = _isAnimated ? 1024 : 4096;
      final prepared = await prepareTileFrames(
        frames,
        degrees: requestedDeg,
        patternMode: requestedMode,
        maxDimension: maxDim,
        fillCorners: needsFill,
      );

      if (!mounted ||
          _rotationDegrees != requestedDeg ||
          _patternMode != requestedMode ||
          gen != _prepareGeneration) {
        for (final img in prepared) {
          if (!frames.contains(img)) img.dispose();
        }
        return;
      }
      _disposePrepared();
      setState(() => _preparedFrames = prepared);
    } catch (e) {
      debugPrint('Could not prepare tile frames: $e');
    }
  }

  void _disposePrepared() {
    for (final img in _preparedFrames) {
      if (!_sourceFrames.contains(img)) {
        img.dispose();
      }
    }
    _preparedFrames = const [];
  }

  Future<void> _downloadRemoteAndUnlock() async {
    final cat = widget.remoteCatalog;
    final rt = widget.remoteTile;
    if (cat == null || rt == null || _downloadingRemote) return;

    setState(() {
      _downloadingRemote = true;
      _remoteDownloadProgress = 0.0;
      _clearStatus();
    });

    try {
      await _downloadManager.repository.downloadTile(
        cat,
        rt,
        onProgress: (p) {
          if (mounted) setState(() => _remoteDownloadProgress = p);
        },
      );
      await _downloadManager.refreshDownloadedIds(bumpVersion: true);
      final locals = await _downloadManager.repository.store.loadTiles();
      Tile? match;
      for (final t in locals) {
        if (t.id == rt.id) {
          match = t;
          break;
        }
      }
      if (!mounted) return;
      setState(() => _resolvedTile = match);
      _setStatus('${rt.name} saved to your library.');
    } catch (e) {
      _setStatus('Could not download: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _downloadingRemote = false;
          _remoteDownloadProgress = null;
        });
      }
    }
  }

  Future<void> _saveCurrentWallpaper(
    WallpaperTarget target, {
    bool isLive = false,
  }) async {
    try {
      final frozenForSave = !_isAnimated
          ? null
          : (isLive
              ? (_tileAnimationEnabled ? null : _clampedFrozenFrameIndex)
              : _activeFrameIndex);
      final tile = _resolvedTile;
      final snapshotPath = tile != null
          ? await _currentWallpaperStore.saveTileSnapshot(
              target: target,
              tile: tile,
            )
          : null;
      final wallpaper = CurrentWallpaper(
        tileId: _tileId,
        columns: _columns,
        pages: 1,
        mode: WallpaperMode.singlePage,
        target: target,
        appliedAt: DateTime.now(),
        backgroundColor: _backgroundColor.toARGB32(),
        offsetX: _offsetX,
        offsetY: _offsetY,
        rotationDegrees: _rotationDegrees,
        isLive: isLive,
        animationSpeed: isLive ? _speed : 1.0,
        crispPixels: _crispPixels,
        patternMode: _patternMode,
        tintColor: _tintColor?.toARGB32(),
        movementMode: isLive ? _movementMode : MovementMode.none,
        tiltDepth: _tiltDepth,
        flowSpeed: _activeFlowSpeed,
        driftAngle: _driftAngle,
        swipeShiftEnabled: isLive ? _swipeShiftEnabled : false,
        frozenFrameIndex: frozenForSave,
        tileName: _tileName,
        tileSnapshotPath: snapshotPath,
        tileAnimated: _isAnimated,
        tileFrameCount: _sourceFrames.length,
      );

      await _currentWallpaperStore.save(wallpaper);
    } catch (e) {
      debugPrint('Could not save current wallpaper: $e');
    }
  }

  String _resolveLiveTileFilePath() {
    final tile = _resolvedTile;
    if (tile == null) {
      throw StateError('Download this tile first to set it as live wallpaper.');
    }
    return tile.path;
  }

  Future<void> _applyLiveWallpaper({bool forcePicker = false}) async {
    if (!_canAct || _sourceFrames.isEmpty) return;

    setState(() {
      _applying = true;
      _clearStatus();
    });

    var success = false;
    try {
      final filePath = _resolveLiveTileFilePath();
      final currentlyActive = await _wallpaperService.isLiveWallpaperActive();
      final needsPicker = !currentlyActive || forcePicker;

      final frozenForLive = (_isAnimated && !_tileAnimationEnabled)
          ? _clampedFrozenFrameIndex
          : null;

      await _wallpaperService.setLiveWallpaperConfig(
        filePath: filePath,
        columns: _columns,
        backgroundColor: _backgroundColor.toARGB32(),
        offsetX: _offsetX,
        offsetY: _offsetY,
        rotationDegrees: _rotationDegrees,
        speed: _speed,
        crispPixels: _crispPixels,
        patternMode: _patternMode,
        tintColor: _tintColor?.toARGB32(),
        movementMode: _movementMode,
        tiltDepth: _tiltDepth,
        flowSpeed: _activeFlowSpeed,
        driftAngle: _driftAngle,
        swipeShiftEnabled: _swipeShiftEnabled,
        frozenFrameIndex: frozenForLive,
        stageForPicker: needsPicker,
      );

      if (!needsPicker) {
        final state = await _wallpaperService.getLiveWallpaperState();
        await _saveCurrentWallpaper(WallpaperTarget.home, isLive: true);
        if (state.coversLock) {
          await _saveCurrentWallpaper(WallpaperTarget.lock, isLive: true);
        }
        success = true;
      } else {
        final confirmed = await _wallpaperService.openLiveWallpaperPicker();
        if (confirmed) {
          final state = await _wallpaperService.getLiveWallpaperState();
          await _saveCurrentWallpaper(WallpaperTarget.home, isLive: true);
          if (state.coversLock) {
            await _saveCurrentWallpaper(WallpaperTarget.lock, isLive: true);
          }
          if (mounted) {
            setState(() {
              _liveWallpaperActive = true;
              _isActiveLiveTile = true;
            });
          }
          success = true;
        }
      }
    } catch (e) {
      _setStatus('Could not apply live wallpaper: $e', isError: true);
    } finally {
      if (mounted) setState(() => _applying = false);
    }

    if (success && mounted) {
      HapticFeedback.mediumImpact();
      setState(() => _bypassPopConfirm = true);
      Navigator.of(context).pop();
    }
  }

  Future<File> _renderCurrentToTempPng(String suffix) async {
    final source = _currentSourceFrame;
    final screen = _screen;
    if (source == null || screen == null) {
      throw StateError('Tile is still loading.');
    }
    final (width, height) = _capWallpaperSize(
      screen.screenWidth,
      screen.screenHeight,
    );

    final image = await renderTiledImage(
      source: source,
      canvasWidth: width,
      canvasHeight: height,
      config: TilingConfig(
        columns: _columns,
        backgroundColor: _backgroundColor,
        offsetX: _offsetX,
        offsetY: _offsetY,
        rotationDegrees: _rotationDegrees,
        crispPixels: _crispPixels,
        patternMode: _patternMode,
        tintColor: _tintColor,
      ),
    );

    try {
      final tempDir = await getTemporaryDirectory();
      final file = File('${tempDir.path}/floorpaper_$suffix.png');
      return await writeUiImageToFile(image, file);
    } finally {
      image.dispose();
    }
  }

  Future<void> _applyWallpaper(WallpaperTarget target) async {
    final screen = _screen;
    if (!_canAct || _currentSourceFrame == null || screen == null) return;

    setState(() {
      _applying = true;
      _clearStatus();
    });

    var success = false;
    try {
      final file = await _renderCurrentToTempPng(target.platformName);
      final sendHints = target != WallpaperTarget.lock;
      await _wallpaperService.setWallpaperFromFile(
        filePath: file.path,
        target: target,
        hintWidth: sendHints ? screen.screenWidth : null,
        hintHeight: sendHints ? screen.screenHeight : null,
      );

      if (target == WallpaperTarget.both) {
        await _saveCurrentWallpaper(WallpaperTarget.home);
        await _saveCurrentWallpaper(WallpaperTarget.lock);
      } else {
        await _saveCurrentWallpaper(target);
      }
      success = true;
    } catch (e) {
      _setStatus('Could not apply wallpaper: $e', isError: true);
    } finally {
      if (mounted) setState(() => _applying = false);
    }

    if (success && mounted) {
      HapticFeedback.mediumImpact();
      setState(() => _bypassPopConfirm = true);
      Navigator.of(context).pop();
    }
  }

  Future<void> _saveToGallery() async {
    if (!_canAct) return;
    setState(() {
      _applying = true;
      _clearStatus();
    });
    try {
      final file = await _renderCurrentToTempPng('gallery');
      await _wallpaperService.saveImageToGallery(
        filePath: file.path,
        displayName: _tileName,
      );
      if (mounted) {
        HapticFeedback.mediumImpact();
        _setStatus('Saved to Pictures/Floorpaper.');
      }
    } catch (e) {
      _setStatus('Could not save to gallery: $e', isError: true);
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  Future<void> _shareWallpaper() async {
    if (!_canAct) return;
    setState(() {
      _applying = true;
      _clearStatus();
    });
    try {
      final file = await _renderCurrentToTempPng('share');
      await _wallpaperService.shareImageFile(
        filePath: file.path,
        subject: _tileName,
      );
    } catch (e) {
      _setStatus('Could not share wallpaper: $e', isError: true);
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  String _targetDisplayName(WallpaperTarget target) {
    switch (target) {
      case WallpaperTarget.home:
        return 'Home screen';
      case WallpaperTarget.lock:
        return 'Lock screen';
      case WallpaperTarget.both:
        return 'Both screens';
    }
  }

  IconData _targetIcon(WallpaperTarget target) {
    switch (target) {
      case WallpaperTarget.home:
        return Icons.wallpaper;
      case WallpaperTarget.lock:
        return Icons.lock;
      case WallpaperTarget.both:
        return Icons.smartphone;
    }
  }

  (int, int) _capWallpaperSize(int width, int height) {
    const maxSide = AppConfig.maxWallpaperSide;
    final largest = width > height ? width : height;
    if (largest <= maxSide) return (width, height);
    final scale = maxSide / largest;
    return ((width * scale).round(), (height * scale).round());
  }

  String _targetShortName(WallpaperTarget target) {
    switch (target) {
      case WallpaperTarget.home:
        return 'Home';
      case WallpaperTarget.lock:
        return 'Lock';
      case WallpaperTarget.both:
        return 'Both';
    }
  }

  String _tileSizeLabel(int columns) {
    if (columns <= 1) return 'Full';
    if (columns <= 3) return 'Large';
    if (columns <= 8) return 'Medium';
    if (columns <= 18) return 'Small';
    return 'Tiny';
  }

  String _driftDirectionLabel(int angle) {
    final normalized = ((angle % 360) + 360) % 360;
    final snapped = ((normalized / 45.0).round() * 45) % 360;
    for (final d in _driftDirections) {
      if (d.angle == snapped) return d.label;
    }
    return 'Right';
  }

  Widget _buildDirectionArrowIcon(
    int angle, {
    double size = 18,
    required Color color,
  }) {
    return Transform.rotate(
      angle: angle * math.pi / 180.0,
      child: Icon(
        Icons.arrow_forward_rounded,
        size: size,
        color: color,
      ),
    );
  }

  String _formatHex(Color color) {
    final rgb = color.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).toUpperCase().padLeft(6, '0')}';
  }

  Future<void> _openColorPickerSheet({required bool isTint}) async {
    HapticFeedback.selectionClick();
    final initial = isTint ? _tintColor : _backgroundColor;
    await showColorPickerSheet(
      context: context,
      title: isTint ? 'Tile tint' : 'Background color',
      initialColor: initial,
      allowNone: isTint,
      suggestedColors: _dominantColors,
      recentColors: _settings.recentColors,
      onPreviewChanged: (color) {
        if (isTint) {
          _onTintChanged(color);
        } else if (color != null) {
          _onBackgroundChanged(color);
        }
      },
      onCommitted: (color) {
        if (color != null) {
          _settings.addRecentColor(color);
        }
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Visuals
  // ---------------------------------------------------------------------------

  Widget _buildPreview() {
    final scheme = Theme.of(context).colorScheme;
    if (_error != null) {
      return ColoredBox(
        color: scheme.surface,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.broken_image_outlined,
                  size: 40,
                  color: scheme.error,
                ),
                const SizedBox(height: 12),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurface),
                ),
                const SizedBox(height: 14),
                FilledButton.tonalIcon(
                  onPressed: _load,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final source = _currentSourceFrame;
    if (source == null) {
      return ColoredBox(
        color: scheme.surface,
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    final displaySource = _currentDisplayFrame ?? source;
    final contentSize = Size(
      source.width.toDouble(),
      source.height.toDouble(),
    );

    final isTiltMode = _outputLive && _movementMode == MovementMode.tilt;
    final isFlowMode = _outputLive &&
        (_movementMode == MovementMode.drift ||
            _movementMode == MovementMode.gravity);

    return SizedBox.expand(
      child: CustomPaint(
        painter: _PreviewPainter(
          source: displaySource,
          contentSize: contentSize,
          columns: _columns,
          backgroundColor: _backgroundColor,
          offsetX: _offsetX,
          offsetY: _offsetY,
          extraOffsetX: isFlowMode ? _previewDriftX : 0.0,
          extraOffsetY: isFlowMode ? _previewDriftY : 0.0,
          tiltX: isTiltMode ? _previewTiltX : 0.0,
          tiltY: isTiltMode ? _previewTiltY : 0.0,
          tiltDepth: _tiltDepth,
          crispPixels: _crispPixels,
          patternMode: _patternMode,
          tintColor: _tintColor,
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // HUD
  // ---------------------------------------------------------------------------

  bool get _hasActiveMotionHud =>
      _activeTab == _EditorTab.motion &&
      _outputLive &&
      _movementMode != MovementMode.none;

  bool get _showMotionCanvasHud =>
      _hasActiveMotionHud && !_motionHudDismissed && !_motionHudAutoFaded;

  Widget _buildHud() {
    final topInset = MediaQuery.viewPaddingOf(context).top;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Top gradient scrim --------------------------------------------------
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: topInset + 96,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.0, 0.65, 1.0],
                  colors: [
                    Colors.black.withValues(alpha: 0.85),
                    Colors.black.withValues(alpha: 0.44),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),

        // Full-screen foreground column: Top App Bar, Canvas HUD, Bottom Dock -
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SafeArea(
              bottom: false,
              child: _buildTopBar(),
            ),
            Expanded(
              child: Stack(
                children: [
                  if (_hasActiveMotionHud) ...[
                    // Center dismissible Motion HUD
                    Positioned.fill(
                      child: Center(
                        child: AnimatedOpacity(
                          opacity: _showMotionCanvasHud ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 220),
                          child: IgnorePointer(
                            ignoring: !_showMotionCanvasHud,
                            child: _buildMotionCanvasHud(),
                          ),
                        ),
                      ),
                    ),
                    // Subtle restore indicator chip when dismissed/auto-faded
                    if (!_showMotionCanvasHud)
                      Positioned(
                        right: 12,
                        bottom: 10,
                        child: _buildRestoreMotionHudChip(),
                      ),
                  ] else if (!_isContinuousFlowActive)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 10,
                      child: Center(child: _buildDragHintPill()),
                    ),
                ],
              ),
            ),
            _buildBottomDock(),
          ],
        ),
      ],
    );
  }

  Widget _buildMotionCanvasHud() {
    final scheme = Theme.of(context).colorScheme;
    final String caption;
    switch (_movementMode) {
      case MovementMode.tilt:
        caption = 'Spring window shift · recenters smoothly';
      case MovementMode.drift:
        caption =
            'Steady flow · ${_driftFlowSpeed.toStringAsFixed(2)} t/s ${_driftDirectionLabel(_driftAngle)} ($_driftAngle°)';
      case MovementMode.gravity:
        caption = 'Tilt phone to steer flow · level to coast';
      case MovementMode.none:
        return const SizedBox.shrink();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IgnorePointer(
          child: Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: scheme.surface.withValues(alpha: 0.72),
              border: Border.all(
                color: scheme.primary.withValues(alpha: 0.30),
              ),
            ),
            child: CustomPaint(
              painter: _MotionHudPainter(
                mode: _movementMode,
                tiltX: _previewTiltX,
                tiltY: _previewTiltY,
                driftAngle: _driftAngle,
                primaryColor: scheme.primary,
                onPrimaryContainer: scheme.onPrimaryContainer,
                outlineColor: scheme.outline,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Material(
          color: scheme.surface.withValues(alpha: 0.86),
          shape: StadiumBorder(
            side: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _motionHudDismissed = true);
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    caption,
                    style: TextStyle(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.close,
                    size: 14,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRestoreMotionHudChip() {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface.withValues(alpha: 0.84),
      shape: StadiumBorder(
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.7),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() {
            _motionHudDismissed = false;
            _motionHudAutoFaded = false;
          });
          _bumpMotionHudVisibility();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.radar_rounded,
                size: 14,
                color: scheme.primary,
              ),
              const SizedBox(width: 5),
              Text(
                'Indicator',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    // Styled coherently for the dark translucent gradient scrim in both
    // Light and Dark themes.
    const barFg = Color(0xFFF3F1F8);
    final scheme = Theme.of(context).colorScheme;

    // Issue 2.2: Omit Lock/target suffix whenever Live mode is active.
    final bool showStaticTarget =
        !_outputLive && widget.editingTarget != null && !widget.initialIsLive;
    final String badgeText = _outputLive
        ? 'Live'
        : (showStaticTarget
            ? 'Static · ${_targetShortName(widget.editingTarget!)}'
            : 'Static');

    final Color badgeBg = _outputLive
        ? Color.alphaBlend(
            scheme.primary.withValues(alpha: 0.42),
            Colors.black.withValues(alpha: 0.55),
          )
        : Colors.black.withValues(alpha: 0.48);
    final Color badgeBorder = _outputLive
        ? scheme.primary.withValues(alpha: 0.65)
        : Colors.white.withValues(alpha: 0.24);

    return SizedBox(
      height: 54,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 6, 0),
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.arrow_back, color: barFg, size: 22),
              tooltip: 'Back',
              onPressed: _confirmDiscardAndPop,
            ),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      _tileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: barFg,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.1,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: badgeBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_outputLive) ...[
                          const Icon(
                            Icons.motion_photos_on_outlined,
                            size: 11,
                            color: barFg,
                          ),
                          const SizedBox(width: 4),
                        ] else if (showStaticTarget) ...[
                          Icon(
                            _targetIcon(widget.editingTarget!),
                            size: 11,
                            color: barFg,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          badgeText,
                          style: const TextStyle(
                            color: barFg,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (_hasUnsavedChanges)
              IconButton(
                tooltip: 'Reset all changes',
                icon: const Icon(
                  Icons.restart_alt_rounded,
                  size: 21,
                  color: barFg,
                ),
                onPressed: _resetAllChanges,
              ),
            if (!_isRemotePreviewOnly)
              ListenableBuilder(
                listenable: _settings,
                builder: (_, __) {
                  final fav = _settings.isFavorite(_tileId);
                  return IconButton(
                    tooltip: fav ? 'Remove favorite' : 'Add to favorites',
                    icon: Icon(
                      fav ? Icons.favorite : Icons.favorite_border,
                      size: 21,
                      color: fav ? Colors.redAccent : barFg,
                    ),
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      _settings.toggleFavorite(_tileId);
                    },
                  );
                },
              ),
            IconButton(
              tooltip: 'Hide controls',
              icon: const Icon(
                Icons.visibility_off_outlined,
                size: 21,
                color: barFg,
              ),
              onPressed: _enterHiddenHud,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDragHintPill() {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IgnorePointer(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: scheme.surface.withValues(alpha: 0.82),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.65),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.open_with,
                  size: 13,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Text(
                  _hasOffset
                      ? 'Offset (${(_offsetX * 100).round()}%, ${(_offsetY * 100).round()}%)'
                      : 'Drag preview to align pattern',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_hasOffset) ...[
          const SizedBox(width: 6),
          Material(
            color: AppTheme.activeFill(scheme),
            shape: StadiumBorder(side: AppTheme.activeBorder(scheme)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _resetAlignment,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.replay_rounded,
                      size: 13,
                      color: AppTheme.activeForeground(scheme),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Reset',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.activeForeground(scheme),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildBottomDock() {
    final scheme = Theme.of(context).colorScheme;
    final screenH = MediaQuery.sizeOf(context).height;
    final dockBg = scheme.surfaceContainer.withValues(alpha: 0.97);

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      child: Container(
        decoration: BoxDecoration(
          color: dockBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          border: Border(
            top: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.55),
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Flush full-width Material 3 Navigation Tab Header -------------
              _buildNavTabHeader(),

              if (_applying || _downloadingRemote)
                const LinearProgressIndicator(minHeight: 2),

              // Dock body -----------------------------------------------------
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AnimatedSize(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: screenH * 0.44),
                        child: Stack(
                          children: [
                            NotificationListener<ScrollNotification>(
                              onNotification: (notification) {
                                final m = notification.metrics;
                                final canScroll = m.maxScrollExtent > 6 &&
                                    m.pixels < m.maxScrollExtent - 6;
                                if (canScroll != _dockCanScrollDown) {
                                  setState(
                                    () => _dockCanScrollDown = canScroll,
                                  );
                                }
                                return false;
                              },
                              child: Scrollbar(
                                controller: _dockScrollController,
                                radius: const Radius.circular(4),
                                thickness: 3,
                                child: SingleChildScrollView(
                                  controller: _dockScrollController,
                                  child: _buildActiveTabPanel(),
                                ),
                              ),
                            ),
                            if (_dockCanScrollDown)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                height: 26,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          dockBg.withValues(alpha: 0.0),
                                          dockBg,
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildBottomActionRow(),
                    if (_status != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _status!,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: _statusIsError
                                  ? scheme.error
                                  : scheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNavTabHeader() {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: scheme.outlineVariant, width: 1),
        ),
      ),
      child: Row(
        children: [
          _buildNavTabItem(
            tab: _EditorTab.layout,
            icon: Icons.grid_view_rounded,
            label: 'Layout',
          ),
          _buildNavTabItem(
            tab: _EditorTab.motion,
            icon: Icons.waves_rounded,
            label: 'Motion',
          ),
          _buildNavTabItem(
            tab: _EditorTab.style,
            icon: Icons.palette_outlined,
            label: 'Style',
          ),
        ],
      ),
    );
  }

  Widget _buildNavTabItem({
    required _EditorTab tab,
    required IconData icon,
    required String label,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final active = _activeTab == tab;
    final color = active ? scheme.primary : scheme.onSurfaceVariant;

    return Expanded(
      child: InkWell(
        onTap: () {
          if (_activeTab == tab) return;
          HapticFeedback.selectionClick();
          setState(() {
            _clearStatus();
            _activeTab = tab;
          });
          if (_dockScrollController.hasClients) {
            _dockScrollController.jumpTo(0);
          }
          _bumpMotionHudVisibility();
          _scheduleDockScrollCheck();
        },
        child: SizedBox(
          height: 48,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 17, color: color),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      letterSpacing: 0.2,
                      color: color,
                    ),
                  ),
                ],
              ),
              if (active)
                Positioned(
                  left: 22,
                  right: 22,
                  bottom: 0,
                  child: Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(3),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveTabPanel() {
    switch (_activeTab) {
      case _EditorTab.layout:
        return _buildLayoutTab();
      case _EditorTab.motion:
        return _buildMotionTab();
      case _EditorTab.style:
        return _buildStyleTab();
    }
  }

  // ---------------------------------------------------------------------------
  // Bottom Action Row
  // ---------------------------------------------------------------------------

  Widget _buildBottomActionRow() {
    final scheme = Theme.of(context).colorScheme;
    final editingStaticTarget =
        widget.editingTarget != null && !widget.initialIsLive;
    final editingActiveLiveTile =
        widget.editingTarget != null &&
        widget.initialIsLive &&
        _isActiveLiveTile;

    if (_isRemotePreviewOnly) {
      final progress = _remoteDownloadProgress;
      final pct = progress != null && progress > 0
          ? (progress * 100).round().clamp(1, 100)
          : null;
      return SizedBox(
        height: 48,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            shape: const StadiumBorder(),
            textStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
          onPressed: _downloadingRemote ? null : _downloadRemoteAndUnlock,
          icon: _downloadingRemote
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: progress != null && progress > 0 ? progress : null,
                  ),
                )
              : const Icon(Icons.download, size: 18),
          label: Text(
            _downloadingRemote
                ? (pct != null ? 'Downloading $pct%...' : 'Downloading...')
                : 'Download to apply',
          ),
        ),
      );
    }

    final VoidCallback? primaryAction;
    final IconData primaryIcon;
    final String primaryLabel;

    if (_outputLive) {
      if (editingActiveLiveTile && !_hasUnsavedChanges) {
        primaryAction = null;
        primaryIcon = Icons.check_circle_outline;
        primaryLabel = 'Up to date';
      } else if (_isActiveLiveTile) {
        primaryAction = _canAct ? () => _applyLiveWallpaper() : null;
        primaryIcon = Icons.motion_photos_on;
        primaryLabel = 'Update live wallpaper';
      } else if (_liveWallpaperActive) {
        primaryAction = _canAct ? () => _applyLiveWallpaper() : null;
        primaryIcon = Icons.motion_photos_on;
        primaryLabel = 'Switch live wallpaper';
      } else {
        primaryAction = _canAct ? () => _applyLiveWallpaper() : null;
        primaryIcon = Icons.motion_photos_on;
        primaryLabel = 'Set as live wallpaper';
      }
    } else if (editingStaticTarget) {
      if (!_hasUnsavedChanges) {
        primaryAction = null;
        primaryIcon = Icons.check_circle_outline;
        primaryLabel = 'Up to date';
      } else {
        primaryAction =
            _canAct ? () => _applyWallpaper(widget.editingTarget!) : null;
        primaryIcon = Icons.save_outlined;
        primaryLabel = 'Update ${_targetDisplayName(widget.editingTarget!)}';
      }
    } else {
      primaryAction =
          _canAct ? () => _applyWallpaper(WallpaperTarget.home) : null;
      primaryIcon = Icons.wallpaper;
      primaryLabel = 'Apply to Home screen';
    }

    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 48,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                shape: const StadiumBorder(),
                textStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: primaryAction,
              icon: Icon(primaryIcon, size: 18),
              label: Text(
                primaryLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: 48,
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              backgroundColor: scheme.surfaceContainerHigh,
              foregroundColor: scheme.onSurface,
              side: BorderSide(color: scheme.outlineVariant),
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              textStyle: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: _canAct ? _onApplyPressed : null,
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('More'),
                SizedBox(width: 4),
                Icon(Icons.keyboard_arrow_down_rounded, size: 18),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Shared small UI helpers
  // ---------------------------------------------------------------------------

  Widget _buildSettingCard({
    required Widget child,
    EdgeInsets padding =
        const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: padding,
      child: child,
    );
  }

  Widget _buildValuePill({
    required Widget child,
    VoidCallback? onReset,
    String? resetTooltip,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final pill = Material(
      color: AppTheme.activeFill(scheme),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.pillRadius),
        side: BorderSide(
          color: scheme.primary.withValues(alpha: onReset != null ? 0.55 : 0.24),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onReset,
        child: Padding(
          padding: EdgeInsets.fromLTRB(9, 4, onReset != null ? 7 : 9, 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              child,
              if (onReset != null) ...[
                const SizedBox(width: 5),
                Icon(
                  Icons.replay_rounded,
                  size: 13,
                  color: AppTheme.activeForeground(scheme),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (onReset != null) {
      return Tooltip(
        message: resetTooltip ?? 'Tap to reset',
        child: pill,
      );
    }
    return pill;
  }

  SliderThemeData _compactSliderTheme(
    BuildContext context, {
    bool showTicks = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return SliderTheme.of(context).copyWith(
      trackHeight: 5,
      activeTrackColor: scheme.primary,
      inactiveTrackColor: scheme.surfaceContainerHighest,
      thumbColor: scheme.primary,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8.5),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
      tickMarkShape: showTicks
          ? const RoundSliderTickMarkShape(tickMarkRadius: 1.5)
          : SliderTickMarkShape.noTickMark,
      activeTickMarkColor: scheme.onPrimary.withValues(alpha: 0.45),
      inactiveTickMarkColor: scheme.onSurface.withValues(alpha: 0.24),
      showValueIndicator: ShowValueIndicator.never,
    );
  }

  // ---------------------------------------------------------------------------
  // Root
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final allowDirectPop = _bypassPopConfirm || !_hasUnsavedChanges;

    return PopScope(
      canPop: allowDirectPop && !_applying,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _applying) return;
        _confirmDiscardAndPop();
      },
      child: Scaffold(
        backgroundColor: scheme.surface,
        resizeToAvoidBottomInset: false,
        body: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                FocusScope.of(context).unfocus();
                if (_hudHidden) _exitHiddenHud();
              },
              onPanUpdate: _onPreviewDragUpdate,
              child: RepaintBoundary(child: _buildPreview()),
            ),
            AnimatedOpacity(
              opacity: _hudHidden ? 0 : 1,
              duration: const Duration(milliseconds: 150),
              child: IgnorePointer(
                ignoring: _hudHidden,
                child: Padding(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.viewInsetsOf(context).bottom,
                  ),
                  child: _buildHud(),
                ),
              ),
            ),
            if (_hudHidden)
              Positioned(
                left: 0,
                right: 0,
                bottom: MediaQuery.viewPaddingOf(context).bottom + 20,
                child: Center(
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _showHiddenHudHint ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 300),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text(
                          'Tap anywhere to show controls',
                          style: TextStyle(color: Colors.white, fontSize: 12),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

enum _EditorTab { layout, motion, style }


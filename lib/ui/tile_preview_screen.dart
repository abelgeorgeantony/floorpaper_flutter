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

class _TilePreviewScreenState extends State<TilePreviewScreen> {
  static const int _minColumns = 1;
  static const int _maxColumns = 40;

  static const int _rotationStep = 45;

  static const double _minSpeed = 0.25;
  static const double _maxSpeed = 2.0;
  static const int _speedDivisions = 7;

  static const double _minTiltDepth = CurrentWallpaper.minTiltDepth;
  static const double _maxTiltDepth = CurrentWallpaper.maxTiltDepth;

  static const double _minDriftSpeed = CurrentWallpaper.minFlowSpeed;
  static const double _minGravitySpeed = CurrentWallpaper.minGravityFlowSpeed;
  static const double _maxFlowSpeed = CurrentWallpaper.maxFlowSpeed;

  static const double _gravityDeadzone = 0.20;
  static const double _gravityDampTauSec = 0.18;
  static const double _gravityVelocityEpsilon = 0.002;

  /// Normalizes any angle (including legacy negative angles like -45°/-90°)
  /// into wrapping 45° steps in `[0, 315]`.
  static int _normalizeRotation(int degrees) {
    final positive = ((degrees % 360) + 360) % 360;
    return (((positive / _rotationStep).round() * _rotationStep) % 360);
  }

  /// Wraps a fractional tile offset continuously into `[-0.5, 0.5)`.
  static double _wrapSignedOffset(double value) {
    final wrapped = (((value + 0.5) % 1.0) + 1.0) % 1.0 - 0.5;
    return wrapped.abs() < 0.0005 ? 0.0 : wrapped;
  }

  static double _snapSpeed(double speed) =>
      ((speed.clamp(_minSpeed, _maxSpeed) / 0.25).round() * 0.25)
          .clamp(_minSpeed, _maxSpeed);

  final WallpaperService _wallpaperService = WallpaperService();
  final CurrentWallpaperStore _currentWallpaperStore = CurrentWallpaperStore();
  final DownloadManager _downloadManager = DownloadManager.instance;
  final AppSettings _settings = AppSettings.instance;

  final ScrollController _dockScrollController = ScrollController();
  bool _dockCanScrollDown = false;

  Tile? _resolvedTile;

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

  static const List<({int angle, String arrow, String label})>
      _driftDirections = [
    (angle: 0, arrow: '→', label: 'Right'),
    (angle: 45, arrow: '↘', label: 'Down-right'),
    (angle: 90, arrow: '↓', label: 'Down'),
    (angle: 135, arrow: '↙', label: 'Down-left'),
    (angle: 180, arrow: '←', label: 'Left'),
    (angle: 225, arrow: '↖', label: 'Up-left'),
    (angle: 270, arrow: '↑', label: 'Up'),
    (angle: 315, arrow: '↗', label: 'Up-right'),
  ];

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
        setState(() {
          _previewDriftX =
              _wrapOffset(_previewDriftX + math.cos(rad) * step, wrap);
          _previewDriftY =
              _wrapOffset(_previewDriftY + math.sin(rad) * step, wrap);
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
      _clearStatus();
    });

    try {
      await _downloadManager.repository.downloadTile(cat, rt);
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
      if (mounted) setState(() => _downloadingRemote = false);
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
      );

      await _currentWallpaperStore.save(wallpaper);
    } catch (e) {
      debugPrint('Could not save current wallpaper: $e');
    }
  }

  Future<String> _resolveLiveTileFilePath() async {
    final tile = _resolvedTile;
    if (tile == null) {
      throw StateError('Download this tile first to set it as live wallpaper.');
    }
    if (tile.source == TileSource.downloaded) {
      return tile.path;
    }
    final supportDir = await getApplicationSupportDirectory();
    final cacheDir = Directory('${supportDir.path}/live_tile_cache');
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
    final safeId = tile.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final dot = tile.path.lastIndexOf('.');
    final ext = dot == -1 ? '.png' : tile.path.substring(dot);
    final file = File('${cacheDir.path}/$safeId$ext');
    final data = await rootBundle.load(tile.path);
    await file.writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      flush: true,
    );
    return file.path;
  }

  Future<void> _applyLiveWallpaper({bool forcePicker = false}) async {
    if (!_canAct || _sourceFrames.isEmpty) return;

    setState(() {
      _applying = true;
      _clearStatus();
    });

    var success = false;
    try {
      final filePath = await _resolveLiveTileFilePath();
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
        await _saveCurrentWallpaper(WallpaperTarget.home, isLive: true);
        success = true;
      } else {
        final confirmed = await _wallpaperService.openLiveWallpaperPicker();
        if (confirmed) {
          await _saveCurrentWallpaper(WallpaperTarget.home, isLive: true);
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

  String _driftDirectionArrow(int angle) {
    final normalized = ((angle % 360) + 360) % 360;
    final snapped = ((normalized / 45.0).round() * 45) % 360;
    for (final d in _driftDirections) {
      if (d.angle == snapped) return d.arrow;
    }
    return '→';
  }

  String _formatHex(Color color) {
    final rgb = color.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).toUpperCase().padLeft(6, '0')}';
  }

  Future<void> _onApplyPressed() async {
    if (!_canAct) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: false,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final scheme = theme.colorScheme;
        return Container(
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppTheme.sheetRadius),
            ),
            border: Border(
              top: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Apply & export',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                      _buildCloseCircleButton(
                        ctx,
                        onTap: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // Live wallpaper section -----------------------------------
                  _buildSheetSectionLabel(ctx, 'Live wallpaper'),
                  const SizedBox(height: 8),
                  if (_liveWallpaperActive)
                    _buildSheetActionRow(
                      ctx,
                      icon: Icons.tune,
                      iconColor: scheme.primary,
                      title: 'Open Android live wallpaper picker',
                      subtitle: 'Switch between Home and Home & Lock',
                      showChevron: true,
                      onTap: () => Navigator.pop(ctx, 'live_picker'),
                    )
                  else
                    _buildSheetActionRow(
                      ctx,
                      icon: Icons.motion_photos_on_outlined,
                      iconColor: scheme.primary,
                      title: 'Set as live wallpaper',
                      subtitle:
                          'Choose Home or Home & Lock in Android’s picker',
                      showChevron: true,
                      onTap: () => Navigator.pop(ctx, 'live'),
                    ),

                  const SizedBox(height: 16),

                  // Static wallpaper section ---------------------------------
                  _buildSheetSectionLabel(ctx, 'Set as static wallpaper'),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _buildStaticTargetCard(
                          ctx,
                          icon: Icons.home_outlined,
                          label: 'Home screen',
                          onTap: () => Navigator.pop(ctx, 'static_home'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildStaticTargetCard(
                          ctx,
                          icon: Icons.lock_outline,
                          label: 'Lock screen',
                          onTap: () => Navigator.pop(ctx, 'static_lock'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildStaticTargetCard(
                          ctx,
                          icon: Icons.smartphone_outlined,
                          label: 'Both screens',
                          onTap: () => Navigator.pop(ctx, 'static_both'),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 16),

                  // Export section -------------------------------------------
                  _buildSheetSectionLabel(ctx, 'Export'),
                  const SizedBox(height: 8),
                  _buildSheetActionRow(
                    ctx,
                    icon: Icons.save_alt,
                    iconColor: scheme.onSurface,
                    title: 'Save rendered image to Gallery',
                    subtitle: 'Exports PNG to Pictures/Floorpaper',
                    onTap: () => Navigator.pop(ctx, 'gallery'),
                  ),
                  const SizedBox(height: 8),
                  _buildSheetActionRow(
                    ctx,
                    icon: Icons.share_outlined,
                    iconColor: scheme.onSurface,
                    title: 'Share rendered wallpaper',
                    subtitle: 'Send rendered PNG via another app',
                    onTap: () => Navigator.pop(ctx, 'share'),
                  ),

                  if (_hasUnsavedChanges) ...[
                    const SizedBox(height: 16),
                    _buildSheetSectionLabel(ctx, 'Editor'),
                    const SizedBox(height: 8),
                    _buildSheetActionRow(
                      ctx,
                      icon: Icons.restart_alt_rounded,
                      iconColor: scheme.error,
                      title: 'Reset all changes',
                      subtitle: 'Revert every setting back to when opened',
                      onTap: () => Navigator.pop(ctx, 'reset_all'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );

    if (choice == null || !mounted) return;
    switch (choice) {
      case 'live':
        await _applyLiveWallpaper();
      case 'live_picker':
        await _applyLiveWallpaper(forcePicker: true);
      case 'static_home':
        await _applyWallpaper(WallpaperTarget.home);
      case 'static_lock':
        await _applyWallpaper(WallpaperTarget.lock);
      case 'static_both':
        await _applyWallpaper(WallpaperTarget.both);
      case 'gallery':
        await _saveToGallery();
      case 'share':
        await _shareWallpaper();
      case 'reset_all':
        _resetAllChanges();
    }
  }

  Widget _buildCloseCircleButton(
    BuildContext context, {
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'Close',
      child: InkResponse(
        onTap: onTap,
        radius: 24,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Icon(Icons.close, size: 18, color: scheme.onSurface),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSheetSectionLabel(BuildContext context, String text) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.7,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _buildSheetActionRow(
    BuildContext context, {
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool showChevron = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        side: AppTheme.inactiveBorder(scheme),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(AppTheme.controlRadius),
                ),
                child: Icon(icon, size: 19, color: iconColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppTheme.cardTitleStyle(scheme),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: AppTheme.cardSubtitleStyle(scheme),
                    ),
                  ],
                ),
              ),
              if (showChevron) ...[
                const SizedBox(width: 8),
                Icon(Icons.chevron_right, size: 18, color: scheme.outline),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStaticTargetCard(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        side: AppTheme.inactiveBorder(scheme),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 13, 6, 11),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22, color: scheme.onSurface),
              const SizedBox(height: 7),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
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
  // Tab 1: Layout
  // ---------------------------------------------------------------------------

  Widget _buildLayoutTab() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildTileSizeControl(),
        const SizedBox(height: 12),
        _buildPatternCards(),
        const SizedBox(height: 12),
        _buildRotationCard(),
        const SizedBox(height: 12),
        _buildAlignmentCard(),
      ],
    );
  }

  Widget _buildTileSizeControl() {
    final scheme = Theme.of(context).colorScheme;
    final sliderValue = (_maxColumns + _minColumns - _columns).toDouble();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Tile size', style: AppTheme.cardTitleStyle(scheme)),
            _buildValuePill(
              onReset: _hasColumnsChanged ? _resetColumns : null,
              resetTooltip: 'Reset tile size',
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: _tileSizeLabel(_columns),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.activeForeground(scheme),
                      ),
                    ),
                    TextSpan(
                      text: ' · $_columns across',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w400,
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            _buildStepperCircleButton(
              icon: Icons.remove,
              tooltip: 'Smaller tiles',
              onTap: _columns < _maxColumns
                  ? () {
                      HapticFeedback.selectionClick();
                      _onColumnsChanged(_columns + 1);
                    }
                  : null,
            ),
            Expanded(
              child: SliderTheme(
                data: _compactSliderTheme(context),
                child: Slider(
                  value: sliderValue.clamp(
                    _minColumns.toDouble(),
                    _maxColumns.toDouble(),
                  ),
                  min: _minColumns.toDouble(),
                  max: _maxColumns.toDouble(),
                  divisions: _maxColumns - _minColumns,
                  semanticFormatterCallback: (v) {
                    final cols = _maxColumns + _minColumns - v.round();
                    return '${_tileSizeLabel(cols)}, $cols across';
                  },
                  onChanged: (v) {
                    final nextCols = _maxColumns + _minColumns - v.round();
                    if (nextCols != _columns) _onColumnsChanged(nextCols);
                  },
                  onChangeEnd: (_) => HapticFeedback.selectionClick(),
                ),
              ),
            ),
            _buildStepperCircleButton(
              icon: Icons.add,
              tooltip: 'Larger tiles',
              onTap: _columns > _minColumns
                  ? () {
                      HapticFeedback.selectionClick();
                      _onColumnsChanged(_columns - 1);
                    }
                  : null,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 46),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Tiny ($_maxColumns)',
                style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
              ),
              Text(
                'Full ($_minColumns)',
                style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStepperCircleButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 24,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh.withValues(
                  alpha: enabled ? 1.0 : 0.45,
                ),
                shape: BoxShape.circle,
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Icon(
                icon,
                size: 18,
                color: enabled
                    ? scheme.onSurface
                    : scheme.onSurface.withValues(alpha: 0.35),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPatternCards() {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (var i = 0; i < TilePatternMode.values.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: Builder(
              builder: (_) {
                final mode = TilePatternMode.values[i];
                final selected = _patternMode == mode;
                final fg = selected
                    ? AppTheme.activeForeground(scheme)
                    : scheme.onSurfaceVariant;
                return Material(
                  color: selected
                      ? AppTheme.activeFill(scheme)
                      : scheme.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                    side: selected
                        ? AppTheme.activeBorder(scheme)
                        : AppTheme.inactiveBorder(scheme),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _onPatternModeChanged(mode),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(4, 10, 4, 9),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 26,
                            height: 26,
                            child: CustomPaint(
                              painter: _PatternDiagramPainter(
                                mode: mode,
                                color: fg,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            mode.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight:
                                  selected ? FontWeight.w600 : FontWeight.w500,
                              color: fg,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildRotationCard() {
    final scheme = Theme.of(context).colorScheme;
    const quickAngles = [0, 45, 90, 180];

    return _buildSettingCard(
      padding: const EdgeInsets.fromLTRB(13, 10, 13, 11),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Rotation', style: AppTheme.cardTitleStyle(scheme)),
              _buildValuePill(
                onReset: _hasRotationChanged ? _resetRotation : null,
                resetTooltip: 'Reset rotation',
                child: Text(
                  '$_rotationDegrees°',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.activeForeground(scheme),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              _buildRotationIconButton(
                icon: Icons.rotate_left,
                tooltip: 'Rotate -45°',
                onTap: () {
                  HapticFeedback.selectionClick();
                  _onRotationChanged(_rotationDegrees - _rotationStep);
                },
              ),
              const SizedBox(width: 6),
              for (var i = 0; i < quickAngles.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _buildRotationSnapButton(quickAngles[i]),
                ),
              ],
              const SizedBox(width: 6),
              _buildRotationIconButton(
                icon: Icons.rotate_right,
                tooltip: 'Rotate +45°',
                onTap: () {
                  HapticFeedback.selectionClick();
                  _onRotationChanged(_rotationDegrees + _rotationStep);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRotationIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.controlRadius),
          side: AppTheme.inactiveBorder(scheme),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(icon, size: 18, color: scheme.onSurface),
          ),
        ),
      ),
    );
  }

  Widget _buildRotationSnapButton(int angle) {
    final scheme = Theme.of(context).colorScheme;
    final active = _rotationDegrees == angle;
    return Material(
      color: active ? AppTheme.activeFill(scheme) : scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.controlRadius),
        side: active
            ? AppTheme.activeBorder(scheme)
            : AppTheme.inactiveBorder(scheme),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          _onRotationChanged(angle);
        },
        child: SizedBox(
          height: 40,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  '$angle°',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active
                        ? AppTheme.activeForeground(scheme)
                        : scheme.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAlignmentCard() {
    final scheme = Theme.of(context).colorScheme;
    final String statusText;
    if (_isContinuousFlowActive) {
      statusText = _hasOffset
          ? 'Offset (${(_offsetX * 100).round()}%, ${(_offsetY * 100).round()}%) · locked during ${_movementMode.label}'
          : 'Drag-to-align paused while ${_movementMode.label} is active';
    } else if (_hasOffset) {
      statusText =
          'Shifted (${(_offsetX * 100).round()}%, ${(_offsetY * 100).round()}%) · drag preview';
    } else {
      statusText = 'Centered (0, 0) · drag preview to shift';
    }

    return _buildSettingCard(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Pattern alignment',
                  style: AppTheme.cardTitleStyle(scheme),
                ),
                const SizedBox(height: 2),
                Text(
                  statusText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.cardSubtitleStyle(scheme).copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Material(
            color: _hasOffset
                ? AppTheme.activeFill(scheme)
                : scheme.surfaceContainerHigh,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.controlRadius),
              side: _hasOffset
                  ? AppTheme.activeBorder(scheme)
                  : AppTheme.inactiveBorder(scheme),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _hasOffset ? _resetAlignment : null,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 68, minHeight: 40),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Center(
                    child: Text(
                      'Reset',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight:
                            _hasOffset ? FontWeight.w600 : FontWeight.w500,
                        color: _hasOffset
                            ? AppTheme.activeForeground(scheme)
                            : scheme.onSurfaceVariant.withValues(alpha: 0.55),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 2: Motion
  // ---------------------------------------------------------------------------

  Widget _buildMotionTab() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildOutputModeSwitch(),
        const SizedBox(height: 10),
        if (_outputLive) ...[
          _buildUnifiedMovementCard(),
          const SizedBox(height: 10),
          _buildSharedSwipeShiftCard(),
          if (_isAnimated) ...[
            const SizedBox(height: 10),
            _buildTileAnimationCard(),
          ],
        ] else ...[
          if (_isAnimated) ...[
            _buildStaticFrozenFrameCard(),
            const SizedBox(height: 10),
          ],
          _buildStaticModeInfoBanner(),
        ],
      ],
    );
  }

  Widget _buildOutputModeSwitch() {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildOutputModeSegment(
              selected: !_outputLive,
              isLiveStyle: false,
              icon: Icons.image_outlined,
              label: 'Static image',
              onTap: () => _setOutputLive(false),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _buildOutputModeSegment(
              selected: _outputLive,
              isLiveStyle: true,
              icon: Icons.motion_photos_on_outlined,
              label: 'Live wallpaper',
              onTap: () => _setOutputLive(true),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOutputModeSegment({
    required bool selected,
    required bool isLiveStyle,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final Color bg;
    final BorderSide border;
    final Color fg;

    if (selected && isLiveStyle) {
      bg = AppTheme.activeFill(scheme);
      border = AppTheme.activeBorder(scheme);
      fg = AppTheme.activeForeground(scheme);
    } else if (selected && !isLiveStyle) {
      bg = scheme.surfaceContainerHigh;
      border = BorderSide(color: scheme.outline, width: 1.5);
      fg = scheme.onSurface;
    } else {
      bg = Colors.transparent;
      border = BorderSide.none;
      fg = scheme.onSurfaceVariant;
    }

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.controlRadius),
        side: border,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 42,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Unified tabbed movement card: flush 4-column top tab strip
  /// (`None | Tilt | Drift | Gravity`) seamlessly joined to the active mode's
  /// control body below.
  Widget _buildUnifiedMovementCard() {
    final scheme = Theme.of(context).colorScheme;
    const modes = MovementMode.values;

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Flush top tab strip
          Container(
            decoration: BoxDecoration(
              color: scheme.surface.withValues(alpha: 0.45),
              border: Border(
                bottom: BorderSide(color: scheme.outlineVariant, width: 1),
              ),
            ),
            child: Row(
              children: [
                for (var i = 0; i < modes.length; i++)
                  Expanded(
                    child: _buildMovementTabButton(
                      mode: modes[i],
                      isFirst: i == 0,
                    ),
                  ),
              ],
            ),
          ),

          // Connected detail body (no redundant repeated title)
          Padding(
            padding: const EdgeInsets.fromLTRB(13, 10, 13, 11),
            child: _buildMovementDetailBody(),
          ),
        ],
      ),
    );
  }

  Widget _buildMovementTabButton({
    required MovementMode mode,
    required bool isFirst,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _movementMode == mode;
    final fg = selected
        ? AppTheme.activeForeground(scheme)
        : scheme.onSurfaceVariant;

    return Material(
      color: selected ? AppTheme.activeFill(scheme) : Colors.transparent,
      child: InkWell(
        onTap: () => _setMovementMode(mode),
        child: Container(
          height: 54,
          decoration: BoxDecoration(
            border: Border(
              left: isFirst
                  ? BorderSide.none
                  : BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.45),
                      width: 0.5,
                    ),
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CustomPaint(
                      painter: _MovementModeIconPainter(
                        mode: mode,
                        color: fg,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    mode.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ],
              ),
              if (selected)
                Positioned(
                  left: 10,
                  right: 10,
                  bottom: 0,
                  child: Container(
                    height: 2.5,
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

  Widget _buildMovementDetailBody() {
    switch (_movementMode) {
      case MovementMode.none:
        return _buildNoneDetailBody();
      case MovementMode.tilt:
        return _buildTiltDetailBody();
      case MovementMode.drift:
        return _buildDriftDetailBody();
      case MovementMode.gravity:
        return _buildGravityDetailBody();
    }
  }

  Widget _buildNoneDetailBody() {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(
          Icons.pause_circle_outline_rounded,
          size: 16,
          color: scheme.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'No spatial movement · gyroscope sensors stay off',
            style: AppTheme.cardSubtitleStyle(scheme),
          ),
        ),
      ],
    );
  }

  Widget _buildTiltDetailBody() {
    final scheme = Theme.of(context).colorScheme;
    final pct = (_tiltDepth * 100).round();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Bounded depth shift as you angle your phone',
                style: AppTheme.cardSubtitleStyle(scheme),
              ),
            ),
            const SizedBox(width: 8),
            _buildValuePill(
              onReset: _hasTiltDepthChanged ? _resetTiltDepth : null,
              resetTooltip: 'Reset tilt depth',
              child: Text(
                '$pct% shift',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.activeForeground(scheme),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            SizedBox(
              width: 44,
              child: Text(
                'Depth',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: _compactSliderTheme(context),
                child: Slider(
                  value: _tiltDepth.clamp(_minTiltDepth, _maxTiltDepth),
                  min: _minTiltDepth,
                  max: _maxTiltDepth,
                  divisions: 10,
                  semanticFormatterCallback: (v) =>
                      '${(v * 100).round()} percent shift',
                  onChanged: (v) => setState(() {
                    _clearStatus();
                    _tiltDepth = ((v * 100).round() / 100.0)
                        .clamp(_minTiltDepth, _maxTiltDepth);
                  }),
                  onChangeEnd: (_) => HapticFeedback.selectionClick(),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDriftDetailBody() {
    final scheme = Theme.of(context).colorScheme;
    final topRow = _driftDirections.sublist(0, 4);
    final bottomRow = _driftDirections.sublist(4, 8);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Steady linear pan in a fixed direction',
                style: AppTheme.cardSubtitleStyle(scheme),
              ),
            ),
            const SizedBox(width: 8),
            _buildValuePill(
              onReset: _hasDriftSpeedChanged ? _resetDriftSpeed : null,
              resetTooltip: 'Reset drift speed',
              child: Text(
                '${_driftFlowSpeed.toStringAsFixed(2)} t/s · ${_driftDirectionArrow(_driftAngle)}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.activeForeground(scheme),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            SizedBox(
              width: 44,
              child: Text(
                'Speed',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: _compactSliderTheme(context),
                child: Slider(
                  value: _driftFlowSpeed.clamp(_minDriftSpeed, _maxFlowSpeed),
                  min: _minDriftSpeed,
                  max: _maxFlowSpeed,
                  divisions: 19,
                  semanticFormatterCallback: (v) =>
                      '${v.toStringAsFixed(2)} tiles per second',
                  onChanged: (v) {
                    setState(() {
                      _clearStatus();
                      _driftFlowSpeed = ((v / 0.05).round() * 0.05)
                          .clamp(_minDriftSpeed, _maxFlowSpeed);
                    });
                    _bumpMotionHudVisibility();
                  },
                  onChangeEnd: (_) => HapticFeedback.selectionClick(),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        // 2x4 comfortable touch-target compass grid (40dp tall × ~75dp wide)
        Row(
          children: [
            for (var i = 0; i < topRow.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(child: _buildCompassButton(topRow[i])),
            ],
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (var i = 0; i < bottomRow.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(child: _buildCompassButton(bottomRow[i])),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildGravityDetailBody() {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Phone tilt steers drift direction & speed',
                style: AppTheme.cardSubtitleStyle(scheme),
              ),
            ),
            const SizedBox(width: 8),
            _buildValuePill(
              onReset: _hasGravitySpeedChanged ? _resetGravitySpeed : null,
              resetTooltip: 'Reset max flow speed',
              child: Text(
                '${_gravityFlowSpeed.toStringAsFixed(2)} t/s max',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.activeForeground(scheme),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            SizedBox(
              width: 44,
              child: Text(
                'Flow',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: _compactSliderTheme(context),
                child: Slider(
                  value:
                      _gravityFlowSpeed.clamp(_minGravitySpeed, _maxFlowSpeed),
                  min: _minGravitySpeed,
                  max: _maxFlowSpeed,
                  divisions: 18,
                  semanticFormatterCallback: (v) =>
                      '${v.toStringAsFixed(2)} tiles per second maximum',
                  onChanged: (v) => setState(() {
                    _clearStatus();
                    _gravityFlowSpeed = ((v / 0.05).round() * 0.05)
                        .clamp(_minGravitySpeed, _maxFlowSpeed);
                  }),
                  onChangeEnd: (_) => HapticFeedback.selectionClick(),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Single shared Home-screen swipe shift card decoupled from movement modes.
  Widget _buildSharedSwipeShiftCard() {
    final scheme = Theme.of(context).colorScheme;
    return _buildSettingCard(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Home-screen swipe shift',
                  style: AppTheme.cardTitleStyle(scheme),
                ),
                const SizedBox(height: 2),
                Text(
                  'Pan horizontally as you swipe launcher pages',
                  style: AppTheme.cardSubtitleStyle(scheme),
                ),
              ],
            ),
          ),
          Switch(
            value: _swipeShiftEnabled,
            onChanged: (v) {
              HapticFeedback.selectionClick();
              setState(() {
                _clearStatus();
                _userTouchedSwipeShift = true;
                _swipeShiftEnabled = v;
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _buildTileAnimationCard() {
    final scheme = Theme.of(context).colorScheme;
    final totalFrames = _sourceFrames.length;
    final frameIdx = _clampedFrozenFrameIndex;

    return _buildSettingCard(
      padding: const EdgeInsets.fromLTRB(13, 8, 13, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Tile animation',
                      style: AppTheme.cardTitleStyle(scheme),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'GIF playback · turn off to freeze on a frame',
                      style: AppTheme.cardSubtitleStyle(scheme),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _tileAnimationEnabled,
                onChanged: _setTileAnimationEnabled,
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (_tileAnimationEnabled)
            Row(
              children: [
                SizedBox(
                  width: 44,
                  child: Text(
                    'Speed',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: _compactSliderTheme(context, showTicks: true),
                    child: Slider(
                      value: _speed.clamp(_minSpeed, _maxSpeed),
                      min: _minSpeed,
                      max: _maxSpeed,
                      divisions: _speedDivisions,
                      semanticFormatterCallback: (v) =>
                          '${_formatSpeed(v)} speed',
                      onChanged: _onSpeedChanged,
                      onChangeEnd: (_) => HapticFeedback.selectionClick(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _buildValuePill(
                  onReset: _hasSpeedChanged ? _resetSpeed : null,
                  resetTooltip: 'Reset playback speed',
                  child: Text(
                    _formatSpeed(_speed),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.activeForeground(scheme),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            )
          else
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Frozen frame',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    _buildValuePill(
                      child: Text(
                        'Frame ${frameIdx + 1} / $totalFrames',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.activeForeground(scheme),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                _buildFrameScrubberRow(),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildStaticFrozenFrameCard() {
    final scheme = Theme.of(context).colorScheme;
    final totalFrames = _sourceFrames.length;
    final frameIdx = _clampedFrozenFrameIndex;

    return _buildSettingCard(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Frozen frame',
                      style: AppTheme.cardTitleStyle(scheme),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Pick the exact GIF frame to render as PNG',
                      style: AppTheme.cardSubtitleStyle(scheme),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _buildValuePill(
                child: Text(
                  'Frame ${frameIdx + 1} / $totalFrames',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.activeForeground(scheme),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          _buildFrameScrubberRow(),
        ],
      ),
    );
  }

  Widget _buildFrameScrubberRow() {
    final maxIdx = math.max(1, _sourceFrames.length - 1);
    final frameIdx = _clampedFrozenFrameIndex;
    return Row(
      children: [
        _buildFrameStepperButton(
          icon: Icons.chevron_left_rounded,
          tooltip: 'Previous frame',
          onTap: frameIdx > 0 ? () => _stepFrozenFrame(-1) : null,
        ),
        Expanded(
          child: SliderTheme(
            data: _compactSliderTheme(context),
            child: Slider(
              value: frameIdx.toDouble().clamp(0.0, maxIdx.toDouble()),
              min: 0.0,
              max: maxIdx.toDouble(),
              divisions: maxIdx,
              semanticFormatterCallback: (v) =>
                  'Frame ${v.round() + 1} of ${_sourceFrames.length}',
              onChanged: (v) => _setFrozenFrameIndex(v.round()),
              onChangeEnd: (_) => HapticFeedback.selectionClick(),
            ),
          ),
        ),
        _buildFrameStepperButton(
          icon: Icons.chevron_right_rounded,
          tooltip: 'Next frame',
          onTap: frameIdx < _sourceFrames.length - 1
              ? () => _stepFrozenFrame(1)
              : null,
        ),
      ],
    );
  }

  Widget _buildFrameStepperButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 24,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh.withValues(
                  alpha: enabled ? 1.0 : 0.45,
                ),
                borderRadius: BorderRadius.circular(AppTheme.controlRadius),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Icon(
                icon,
                size: 20,
                color: enabled
                    ? scheme.onSurface
                    : scheme.onSurface.withValues(alpha: 0.35),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStaticModeInfoBanner() {
    final scheme = Theme.of(context).colorScheme;
    final accent = scheme.tertiary;
    final bodyCopy = _liveWallpaperActive
        ? 'Live motion and sensors are off. Applying replaces your current live wallpaper with a zero-battery PNG.'
        : 'Live motion and sensors are off. Renders a zero-battery static PNG.';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(Icons.info_outline_rounded, size: 18, color: accent),
          const SizedBox(width: 9),
          Expanded(
            child: Text.rich(
              TextSpan(
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: scheme.onSurfaceVariant,
                ),
                children: [
                  TextSpan(
                    text: 'Static mode active. ',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                  TextSpan(text: bodyCopy),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompassButton(
    ({int angle, String arrow, String label}) direction,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final active = _driftAngle == direction.angle;

    return Tooltip(
      message: '${direction.angle}° · ${direction.label}',
      child: Material(
        color: active ? AppTheme.activeFill(scheme) : scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.controlRadius),
          side: active
              ? AppTheme.activeBorder(scheme)
              : AppTheme.inactiveBorder(scheme),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            if (_driftAngle == direction.angle) return;
            HapticFeedback.selectionClick();
            setState(() {
              _clearStatus();
              _driftAngle = direction.angle;
            });
            _bumpMotionHudVisibility();
          },
          child: SizedBox(
            height: 40,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  direction.arrow,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active
                        ? AppTheme.activeForeground(scheme)
                        : scheme.onSurface,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  '${direction.angle}°',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    color: active
                        ? AppTheme.activeForeground(scheme)
                        : scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 3: Style
  // ---------------------------------------------------------------------------

  Widget _buildStyleTab() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildCrispPixelsCard(),
        const SizedBox(height: 12),
        _buildColorsCard(),
      ],
    );
  }

  Widget _buildCrispPixelsCard() {
    final scheme = Theme.of(context).colorScheme;
    return _buildSettingCard(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Crisp pixels', style: AppTheme.cardTitleStyle(scheme)),
                const SizedBox(height: 2),
                Text(
                  'Nearest-neighbor sampling for pixel art',
                  style: AppTheme.cardSubtitleStyle(scheme),
                ),
              ],
            ),
          ),
          Switch(
            value: _crispPixels,
            onChanged: (v) {
              HapticFeedback.selectionClick();
              setState(() {
                _clearStatus();
                _crispPixels = v;
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _buildColorsCard() {
    final scheme = Theme.of(context).colorScheme;
    final enabled = _hasTransparency;

    if (!enabled) {
      return CustomPaint(
        painter: _DashedRRectPainter(
          radius: AppTheme.cardRadius,
          color: scheme.outline.withValues(alpha: 0.65),
        ),
        child: Material(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              _setStatus(
                'This tile is opaque — background and tint colors only apply to tiles with transparency.',
              );
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(
                        AppTheme.controlRadius,
                      ),
                    ),
                    child: Icon(
                      Icons.palette_outlined,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Colors unavailable',
                          style: AppTheme.cardTitleStyle(scheme).copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Tile has no transparent areas · tap for details',
                          style: AppTheme.cardSubtitleStyle(scheme),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.info_outline_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return _buildSettingCard(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Colors', style: AppTheme.cardTitleStyle(scheme)),
              Text(
                'Tap swatch to edit',
                style: AppTheme.cardSubtitleStyle(scheme),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Expanded(
                child: _buildColorSwatchItem(
                  title: 'Background',
                  subtitle: _formatHex(_backgroundColor),
                  color: _backgroundColor,
                  onTap: () => _openColorPickerSheet(isTint: false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildColorSwatchItem(
                  title: 'Tile tint',
                  subtitle: _tintColor == null
                      ? 'Original'
                      : _formatHex(_tintColor!),
                  color: _tintColor,
                  onTap: () => _openColorPickerSheet(isTint: true),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildColorSwatchItem({
    required String title,
    required String subtitle,
    required Color? color,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.controlRadius),
        side: AppTheme.inactiveBorder(scheme),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppTheme.pillRadius),
                  color: color ?? scheme.surfaceContainerHighest,
                  border: Border.all(
                    color: scheme.onSurface.withValues(alpha: 0.25),
                    width: 1.5,
                  ),
                ),
                child: color == null
                    ? Icon(
                        Icons.block,
                        size: 14,
                        color: scheme.onSurfaceVariant,
                      )
                    : null,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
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
          icon: const Icon(Icons.download, size: 18),
          label: Text(
            _downloadingRemote ? 'Downloading...' : 'Download to apply',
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

class _PatternDiagramPainter extends CustomPainter {
  final TilePatternMode mode;
  final Color color;

  const _PatternDiagramPainter({
    required this.mode,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 28.0;
    final sy = size.height / 28.0;
    canvas.save();
    canvas.scale(sx, sy);

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.75
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (mode) {
      case TilePatternMode.grid:
        for (final pos in const [
          Rect.fromLTWH(3, 3, 10, 10),
          Rect.fromLTWH(15, 3, 10, 10),
          Rect.fromLTWH(3, 15, 10, 10),
          Rect.fromLTWH(15, 15, 10, 10),
        ]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(pos, const Radius.circular(1.5)),
            paint,
          );
        }
      case TilePatternMode.brick:
        for (final pos in const [
          Rect.fromLTWH(3, 4, 10, 6),
          Rect.fromLTWH(15, 4, 10, 6),
          Rect.fromLTWH(8, 12, 12, 6),
          Rect.fromLTWH(3, 20, 10, 5),
          Rect.fromLTWH(15, 20, 10, 5),
        ]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(pos, const Radius.circular(1.0)),
            paint,
          );
        }
        final leftEdge = Path()
          ..moveTo(3, 12)
          ..lineTo(6, 12)
          ..lineTo(6, 18)
          ..lineTo(3, 18);
        final rightEdge = Path()
          ..moveTo(25, 12)
          ..lineTo(22, 12)
          ..lineTo(22, 18)
          ..lineTo(25, 18);
        canvas.drawPath(leftEdge, paint);
        canvas.drawPath(rightEdge, paint);
      case TilePatternMode.halfDrop:
        for (final pos in const [
          Rect.fromLTWH(4, 3, 8, 10),
          Rect.fromLTWH(4, 15, 8, 10),
          Rect.fromLTWH(16, 8, 8, 10),
        ]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(pos, const Radius.circular(1.2)),
            paint,
          );
        }
        final topEdge = Path()
          ..moveTo(16, 3)
          ..lineTo(16, 6)
          ..lineTo(24, 6)
          ..lineTo(24, 3);
        final bottomEdge = Path()
          ..moveTo(16, 25)
          ..lineTo(16, 20)
          ..lineTo(24, 20)
          ..lineTo(24, 25);
        canvas.drawPath(topEdge, paint);
        canvas.drawPath(bottomEdge, paint);
      case TilePatternMode.mirror:
        const dash = 2.5;
        const gap = 2.0;
        var y = 3.0;
        while (y < 25.0) {
          final endY = math.min(y + dash, 25.0);
          canvas.drawLine(Offset(14, y), Offset(14, endY), paint);
          y += dash + gap;
        }
        final leftTri = Path()
          ..moveTo(11, 6)
          ..lineTo(4, 14)
          ..lineTo(11, 22)
          ..close();
        final rightTri = Path()
          ..moveTo(17, 6)
          ..lineTo(24, 14)
          ..lineTo(17, 22)
          ..close();
        canvas.drawPath(leftTri, paint);
        canvas.drawPath(rightTri, paint);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_PatternDiagramPainter old) =>
      old.mode != mode || old.color != color;
}

class _DashedRRectPainter extends CustomPainter {
  final double radius;
  final Color color;

  const _DashedRRectPainter({
    required this.radius,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1),
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    const dashLen = 5.0;
    const gapLen = 4.0;

    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final next = math.min(dist + dashLen, metric.length);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist = next + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedRRectPainter old) =>
      old.radius != radius || old.color != color;
}

class _MovementModeIconPainter extends CustomPainter {
  final MovementMode mode;
  final Color color;

  const _MovementModeIconPainter({
    required this.mode,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 24.0;
    final sy = size.height / 24.0;
    canvas.save();
    canvas.scale(sx, sy);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (mode) {
      case MovementMode.none:
        canvas.drawCircle(const Offset(12, 12), 8, stroke);
        canvas.drawLine(const Offset(6.5, 6.5), const Offset(17.5, 17.5), stroke);

      case MovementMode.tilt:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(4, 5, 12, 12),
            const Radius.circular(2),
          ),
          stroke,
        );
        final backRect = RRect.fromRectAndRadius(
          const Rect.fromLTWH(8, 8, 12, 12),
          const Radius.circular(2),
        );
        final dashed = Paint()
          ..color = color.withValues(alpha: 0.72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6;
        final path = Path()..addRRect(backRect);
        for (final metric in path.computeMetrics()) {
          var d = 0.0;
          while (d < metric.length) {
            final end = math.min(d + 2.5, metric.length);
            canvas.drawPath(metric.extractPath(d, end), dashed);
            d += 4.5;
          }
        }

      case MovementMode.drift:
        canvas.drawLine(const Offset(4, 12), const Offset(19, 12), stroke);
        final head = Path()
          ..moveTo(14, 7)
          ..lineTo(19, 12)
          ..lineTo(14, 17);
        canvas.drawPath(head, stroke);

      case MovementMode.gravity:
        canvas.drawCircle(const Offset(12, 12), 9, stroke);
        canvas.drawLine(const Offset(12, 12), const Offset(17, 16), stroke);
        final tip = Path()
          ..moveTo(18.5, 17)
          ..lineTo(14.0, 17)
          ..lineTo(16.5, 13)
          ..close();
        canvas.drawPath(
          tip,
          Paint()
            ..color = color
            ..style = PaintingStyle.fill,
        );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_MovementModeIconPainter old) =>
      old.mode != mode || old.color != color;
}

class _MotionHudPainter extends CustomPainter {
  final MovementMode mode;
  final double tiltX;
  final double tiltY;
  final int driftAngle;
  final Color primaryColor;
  final Color onPrimaryContainer;
  final Color outlineColor;

  const _MotionHudPainter({
    required this.mode,
    required this.tiltX,
    required this.tiltY,
    required this.driftAngle,
    required this.primaryColor,
    required this.onPrimaryContainer,
    required this.outlineColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);

    switch (mode) {
      case MovementMode.tilt:
        final refRect = Rect.fromCenter(center: center, width: 34, height: 34);
        final refPath = Path()
          ..addRRect(
              RRect.fromRectAndRadius(refRect, const Radius.circular(5)));
        final dashPaint = Paint()
          ..color = outlineColor.withValues(alpha: 0.75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3;
        for (final m in refPath.computeMetrics()) {
          var d = 0.0;
          while (d < m.length) {
            canvas.drawPath(
              m.extractPath(d, math.min(d + 3.0, m.length)),
              dashPaint,
            );
            d += 6.0;
          }
        }
        final shift = Offset(
          (tiltX * 12.0).clamp(-12.0, 12.0),
          (tiltY * 12.0).clamp(-12.0, 12.0),
        );
        final shifted = RRect.fromRectAndRadius(
          refRect.shift(shift),
          const Radius.circular(5),
        );
        canvas.drawRRect(
          shifted,
          Paint()
            ..color = primaryColor.withValues(alpha: 0.14)
            ..style = PaintingStyle.fill,
        );
        canvas.drawRRect(
          shifted,
          Paint()
            ..color = primaryColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8,
        );

      case MovementMode.drift:
        canvas.save();
        canvas.translate(center.dx, center.dy);
        canvas.rotate(driftAngle * math.pi / 180.0);
        final arrowPaint = Paint()
          ..color = primaryColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        canvas.drawLine(const Offset(-18, 0), const Offset(16, 0), arrowPaint);
        final head = Path()
          ..moveTo(7, -9)
          ..lineTo(16, 0)
          ..lineTo(7, 9);
        canvas.drawPath(head, arrowPaint);
        canvas.restore();

      case MovementMode.gravity:
        const outerR = 32.0;
        const deadzoneR = outerR * 0.34;
        final outerPath = Path()
          ..addOval(Rect.fromCircle(center: center, radius: outerR));
        final outerPaint = Paint()
          ..color = primaryColor.withValues(alpha: 0.25)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2;
        for (final m in outerPath.computeMetrics()) {
          var d = 0.0;
          while (d < m.length) {
            canvas.drawPath(
              m.extractPath(d, math.min(d + 3.0, m.length)),
              outerPaint,
            );
            d += 6.0;
          }
        }
        canvas.drawCircle(
          center,
          deadzoneR,
          Paint()
            ..color = primaryColor.withValues(alpha: 0.10)
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          center,
          deadzoneR,
          Paint()
            ..color = outlineColor.withValues(alpha: 0.55)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
        final gx = -tiltX;
        final gy = -tiltY;
        final r = math.sqrt(gx * gx + gy * gy);
        final clampedR = r.clamp(0.0, 1.0);
        if (clampedR > 0.04) {
          final active = r > 0.20;
          final len = clampedR * (outerR - 4.0);
          final dirX = gx / r;
          final dirY = gy / r;
          final tip = Offset(center.dx + dirX * len, center.dy + dirY * len);
          final vecColor =
              active ? primaryColor : outlineColor.withValues(alpha: 0.7);
          canvas.drawLine(
            center,
            tip,
            Paint()
              ..color = vecColor
              ..strokeWidth = 2.5
              ..strokeCap = StrokeCap.round,
          );
          if (active) {
            final angle = math.atan2(dirY, dirX);
            final tri = Path()
              ..moveTo(
                tip.dx + math.cos(angle) * 4,
                tip.dy + math.sin(angle) * 4,
              )
              ..lineTo(
                tip.dx + math.cos(angle + 2.4) * 7,
                tip.dy + math.sin(angle + 2.4) * 7,
              )
              ..lineTo(
                tip.dx + math.cos(angle - 2.4) * 7,
                tip.dy + math.sin(angle - 2.4) * 7,
              )
              ..close();
            canvas.drawPath(
              tri,
              Paint()
                ..color = primaryColor
                ..style = PaintingStyle.fill,
            );
          }
        }
        canvas.drawCircle(
          center,
          3.0,
          Paint()
            ..color = onPrimaryContainer
            ..style = PaintingStyle.fill,
        );

      case MovementMode.none:
        break;
    }
  }

  @override
  bool shouldRepaint(_MotionHudPainter old) =>
      old.mode != mode ||
      old.tiltX != tiltX ||
      old.tiltY != tiltY ||
      old.driftAngle != driftAngle ||
      old.primaryColor != primaryColor;
}

class _PreviewPainter extends CustomPainter {
  final ui.Image source;
  final ui.Size contentSize;
  final int columns;
  final Color backgroundColor;
  final double offsetX;
  final double offsetY;
  final double extraOffsetX;
  final double extraOffsetY;
  final double tiltX;
  final double tiltY;
  final double tiltDepth;
  final bool crispPixels;
  final TilePatternMode patternMode;
  final Color? tintColor;

  _PreviewPainter({
    required this.source,
    required this.contentSize,
    required this.columns,
    required this.backgroundColor,
    required this.offsetX,
    required this.offsetY,
    required this.extraOffsetX,
    required this.extraOffsetY,
    required this.tiltX,
    required this.tiltY,
    required this.tiltDepth,
    required this.crispPixels,
    required this.patternMode,
    required this.tintColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || columns <= 0) return;

    final config = TilingConfig(
      columns: columns,
      backgroundColor: backgroundColor,
      offsetX: offsetX,
      offsetY: offsetY,
      crispPixels: crispPixels,
      patternMode: patternMode,
      tintColor: tintColor,
    );

    final maxTiltShift = size.width * tiltDepth;
    final matrix = buildTilingMatrix(
      sourceSize: Size(
        source.width.toDouble(),
        source.height.toDouble(),
      ),
      canvasSize: size,
      config: config,
      contentSize: contentSize,
      extraOffsetX: extraOffsetX,
      extraOffsetY: extraOffsetY,
      pixelShiftX: tiltX * maxTiltShift,
      pixelShiftY: tiltY * maxTiltShift,
    );

    final tileMode = patternMode == TilePatternMode.mirror
        ? ui.TileMode.mirror
        : ui.TileMode.repeated;
    final filterQuality =
        crispPixels ? ui.FilterQuality.none : ui.FilterQuality.high;

    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = backgroundColor,
    );

    final paint = Paint()
      ..filterQuality = filterQuality
      ..shader = ui.ImageShader(
        source,
        tileMode,
        tileMode,
        matrix,
        filterQuality: filterQuality,
      );
    if (tintColor != null) {
      paint.colorFilter = ui.ColorFilter.mode(tintColor!, ui.BlendMode.srcIn);
    }

    canvas.drawPaint(paint);
  }

  @override
  bool shouldRepaint(_PreviewPainter old) =>
      old.source != source ||
      old.contentSize != contentSize ||
      old.columns != columns ||
      old.backgroundColor != backgroundColor ||
      old.offsetX != offsetX ||
      old.offsetY != offsetY ||
      old.extraOffsetX != extraOffsetX ||
      old.extraOffsetY != extraOffsetY ||
      old.tiltX != tiltX ||
      old.tiltY != tiltY ||
      old.tiltDepth != tiltDepth ||
      old.crispPixels != crispPixels ||
      old.patternMode != patternMode ||
      old.tintColor != tintColor;
}

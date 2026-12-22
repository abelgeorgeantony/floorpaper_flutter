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

  /// Previously-saved pattern alignment. Fraction of a tile, range [-0.5, 0.5].
  final double? initialOffsetX;
  final double? initialOffsetY;

  /// Previously-saved tile rotation in whole degrees, range [-180, 180].
  final int? initialRotationDegrees;

  /// Previously-saved animation playback speed for live wallpapers (0.25–2.0).
  final double? initialSpeed;

  /// Previously-saved crisp-pixel filtering flag.
  final bool? initialCrispPixels;

  /// Previously-saved repetition pattern mode.
  final TilePatternMode? initialPatternMode;

  /// Previously-saved optional foreground tint color.
  final Color? initialTintColor;

  /// Previously-saved live wallpaper drift speed / angle / tilt motion.
  final double? initialDriftSpeed;
  final int? initialDriftAngle;
  final bool? initialTiltMotionEnabled;

  /// True when editing a saved wallpaper that was applied in live mode.
  final bool initialIsLive;

  /// Non-null when this screen was opened to edit an already-applied
  /// wallpaper. Shows an "Editing ..." badge under the top bar and a
  /// prominent "Update target" button above "Apply wallpaper to".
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
    this.initialDriftSpeed,
    this.initialDriftAngle,
    this.initialTiltMotionEnabled,
    this.initialIsLive = false,
    this.editingTarget,
  }) : assert(
          tile != null || (remoteCatalog != null && remoteTile != null),
          'Provide either a local tile or remoteCatalog + remoteTile.',
        );

  @override
  State<TilePreviewScreen> createState() => _TilePreviewScreenState();
}

class _TilePreviewScreenState extends State<TilePreviewScreen> {
  static const int _minColumns = 1;
  static const int _maxColumns = 40;
  static const double _maxOffset = 0.5;

  /// 8 divisions × 45° steps = 9 allowed angles: 0, ±45, ±90, ±135, ±180.
  static const int _maxRotation = 180;
  static const int _rotationDivisions = 8;

  static const double _minSpeed = 0.25;
  static const double _maxSpeed = 2.0;
  static const int _speedDivisions = 7;

  static const double _minDriftSpeed = 0.05;
  static const double _maxDriftSpeed = 1.0;

  static int _snapRotation(int degrees) =>
      ((degrees.clamp(-_maxRotation, _maxRotation) / 45.0).round() * 45)
          .clamp(-_maxRotation, _maxRotation);

  static double _snapSpeed(double speed) =>
      ((speed.clamp(_minSpeed, _maxSpeed) / 0.25).round() * 0.25)
          .clamp(_minSpeed, _maxSpeed);

  final WallpaperService _wallpaperService = WallpaperService();
  final CurrentWallpaperStore _currentWallpaperStore = CurrentWallpaperStore();
  final DownloadManager _downloadManager = DownloadManager.instance;
  final AppSettings _settings = AppSettings.instance;

  Tile? _resolvedTile;

  ui.Image? _sourceImage;
  List<ui.Image> _sourceFrames = const [];
  List<Duration> _frameDelays = const [];
  int _frameIndex = 0;
  Timer? _frameTimer;
  Timer? _driftTimer;
  bool _animationPaused = false;
  double _speed = 1.0;
  bool _liveWallpaperActive = false;

  // Continuous drift & tilt-motion preview state.
  double _driftSpeed = 0.0;
  int _driftAngle = 0;
  bool _tiltMotionEnabled = false;
  double _previewDriftX = 0.0;
  double _previewDriftY = 0.0;
  double _previewTiltX = 0.0;
  double _previewTiltY = 0.0;
  StreamSubscription<({double x, double y})>? _tiltSub;
  DateTime? _lastDriftTick;

  ScreenInfo? _screen;
  String? _error;
  String? _status;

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

  bool _applying = false;
  bool _downloadingRemote = false;
  bool _hudHidden = false;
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
  bool get _hasDrift => _driftSpeed > 0.001;
  bool get _wantsLiveMode => _isAnimated || _hasDrift || _tiltMotionEnabled;
  bool get _hasMotion => _isAnimated || _hasDrift;

  bool get _hasOffset => _offsetX.abs() > 0.001 || _offsetY.abs() > 0.001;
  int get _defaultColumns => widget.initialColumns ?? 8;
  bool get _hasColumnsChanged => _columns != _defaultColumns;
  bool get _hasSpeedChanged => (_speed - 1.0).abs() > 0.01;

  ui.Image? get _currentSourceFrame {
    if (_sourceFrames.isEmpty) return _sourceImage;
    return _sourceFrames[_frameIndex % _sourceFrames.length];
  }

  ui.Image? get _currentDisplayFrame {
    if (_preparedFrames.isNotEmpty) {
      return _preparedFrames[_frameIndex % _preparedFrames.length];
    }
    return _currentSourceFrame;
  }

  @override
  void initState() {
    super.initState();
    _resolvedTile = widget.tile;

    _columns = (widget.initialColumns ?? _columns).clamp(_minColumns, _maxColumns);
    _offsetX = (widget.initialOffsetX ?? 0.0).clamp(-_maxOffset, _maxOffset);
    _offsetY = (widget.initialOffsetY ?? 0.0).clamp(-_maxOffset, _maxOffset);
    _rotationDegrees = _snapRotation(widget.initialRotationDegrees ?? 0);
    _speed = _snapSpeed(widget.initialSpeed ?? 1.0);
    _patternMode = widget.initialPatternMode ?? TilePatternMode.grid;
    _tintColor = widget.initialTintColor;
    _driftSpeed = (widget.initialDriftSpeed ?? 0.0).clamp(0.0, _maxDriftSpeed);
    _driftAngle = ((widget.initialDriftAngle ?? 0) % 360 + 360) % 360;
    _tiltMotionEnabled = widget.initialTiltMotionEnabled ?? false;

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

    if (_tiltMotionEnabled) {
      _startTiltPreview();
    }

    _load();
  }

  void _startTiltPreview() {
    _tiltSub?.cancel();
    _tiltSub = _wallpaperService.tiltMotionStream().listen(
      (tilt) {
        if (!mounted || !_tiltMotionEnabled) return;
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
    _previewTiltX = 0.0;
    _previewTiltY = 0.0;
  }

  @override
  void dispose() {
    _tiltSub?.cancel();
    _tiltSub = null;
    _frameTimer?.cancel();
    _driftTimer?.cancel();
    _prepareDebounce?.cancel();
    _prepareGeneration++;
    _disposePrepared();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    // Restore default system orientation behavior without forcing upside-down.
    SystemChrome.setPreferredOrientations(const []);
    for (final img in _sourceFrames) {
      img.dispose();
    }
    _sourceFrames = const [];
    _sourceImage = null;
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final AnimatedTileFrames decoded;
      if (_resolvedTile != null) {
        decoded = await loadTileFramesForTile(_resolvedTile!);
      } else {
        final rt = widget.remoteTile!;
        final cat = widget.remoteCatalog!;
        // If already downloaded locally, load from disk.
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

      final screen = await screenFuture;
      final hasTransparency = await transparencyFuture;
      final dominant = await dominantFuture;
      final liveActive = await liveActiveFuture;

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

      setState(() {
        _sourceFrames = decoded.frames;
        _frameDelays = decoded.delays;
        _frameIndex = 0;
        _sourceImage = firstFrame;
        _screen = screen;
        _hasTransparency = hasTransparency;
        _dominantColors = dominant;
        _backgroundColor = initialBg;
        _liveWallpaperActive = liveActive;
      });

      if (_isAnimated) {
        _scheduleNextFrame();
      }
      if (_hasDrift) {
        _startDriftTimer();
      }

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
    if (!_isAnimated || _animationPaused || !mounted) return;
    final rawMs = _frameDelays[_frameIndex % _frameDelays.length].inMilliseconds;
    final effectiveMs = (rawMs / _speed).round().clamp(25, 10000);
    _frameTimer = Timer(Duration(milliseconds: effectiveMs), () {
      if (!mounted || !_isAnimated || _animationPaused) return;
      setState(() {
        _frameIndex = (_frameIndex + 1) % _sourceFrames.length;
      });
      _scheduleNextFrame();
    });
  }

  void _startDriftTimer() {
    _driftTimer?.cancel();
    if (!_hasDrift || _animationPaused || !mounted) return;
    _lastDriftTick = DateTime.now();
    _driftTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      if (!mounted || !_hasDrift || _animationPaused) {
        _driftTimer?.cancel();
        return;
      }
      final now = DateTime.now();
      final dt = now
          .difference(_lastDriftTick ?? now)
          .inMilliseconds
          .clamp(0, 200) /
          1000.0;
      _lastDriftTick = now;
      final rad = _driftAngle * math.pi / 180.0;
      final step = _driftSpeed * dt;
      final wrap = _patternMode == TilePatternMode.mirror ? 2.0 : 1.0;
      setState(() {
        _previewDriftX = ((_previewDriftX + math.cos(rad) * step) % wrap + wrap) % wrap;
        _previewDriftY = ((_previewDriftY + math.sin(rad) * step) % wrap + wrap) % wrap;
      });
    });
  }

  void _toggleAnimationPlayback() {
    if (!_hasMotion) return;
    HapticFeedback.selectionClick();
    setState(() => _animationPaused = !_animationPaused);
    if (_animationPaused) {
      _frameTimer?.cancel();
      _driftTimer?.cancel();
    } else {
      if (_isAnimated) _scheduleNextFrame();
      if (_hasDrift) _startDriftTimer();
    }
  }

  void _onSpeedChanged(double value) {
    final snapped = _snapSpeed(value);
    if ((snapped - _speed).abs() < 0.001) return;
    setState(() => _speed = snapped);
    if (!_animationPaused) _scheduleNextFrame();
  }

  void _resetSpeed() {
    if (!_hasSpeedChanged) return;
    HapticFeedback.selectionClick();
    _onSpeedChanged(1.0);
  }

  String _formatSpeed(double speed) {
    final s = speed.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
    return '$s×';
  }

  void _onColumnsChanged(int value) {
    if (value < _minColumns || value > _maxColumns) return;
    if (value == _columns) return;
    setState(() => _columns = value);
  }

  void _resetColumns() {
    if (!_hasColumnsChanged) return;
    HapticFeedback.selectionClick();
    _onColumnsChanged(_defaultColumns);
  }

  void _onBackgroundChanged(Color? color) {
    if (color == null) return;
    if (color.toARGB32() == _backgroundColor.toARGB32()) return;
    HapticFeedback.selectionClick();
    setState(() => _backgroundColor = color);
  }

  void _onTintChanged(Color? color) {
    if (color?.toARGB32() == _tintColor?.toARGB32()) return;
    HapticFeedback.selectionClick();
    setState(() => _tintColor = color);
  }

  void _onPatternModeChanged(TilePatternMode mode) {
    if (mode == _patternMode) return;
    HapticFeedback.selectionClick();
    setState(() => _patternMode = mode);
    _schedulePreparedRebuild();
  }

  void _toggleDrift(bool enabled) {
    HapticFeedback.selectionClick();
    setState(() {
      _driftSpeed = enabled ? (_driftSpeed > 0.001 ? _driftSpeed : 0.25) : 0.0;
      if (!enabled) {
        _previewDriftX = 0.0;
        _previewDriftY = 0.0;
      }
    });
    if (_hasDrift && !_animationPaused) {
      _startDriftTimer();
    } else {
      _driftTimer?.cancel();
    }
  }

  // ---------------------------------------------------------------------------
  // Drag-to-align
  // ---------------------------------------------------------------------------
  void _onPreviewDragUpdate(DragUpdateDetails details) {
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

    final nextX = (_offsetX - details.delta.dx / cellDisplayW)
        .clamp(-_maxOffset, _maxOffset);
    final nextY = (_offsetY - details.delta.dy / cellDisplayH)
        .clamp(-_maxOffset, _maxOffset);

    if ((nextX - _offsetX).abs() < 0.0005 &&
        (nextY - _offsetY).abs() < 0.0005) {
      return;
    }

    setState(() {
      _offsetX = nextX;
      _offsetY = nextY;
    });
  }

  void _resetAlignment() {
    if (!_hasOffset) return;
    HapticFeedback.selectionClick();
    setState(() {
      _offsetX = 0;
      _offsetY = 0;
    });
  }

  void _onRotationChanged(int value) {
    final snapped = _snapRotation(value);
    if (snapped == _rotationDegrees) return;
    setState(() => _rotationDegrees = snapped);
    _schedulePreparedRebuild();
  }

  void _resetRotation() {
    if (_rotationDegrees == 0) return;
    HapticFeedback.selectionClick();
    setState(() => _rotationDegrees = 0);
    _schedulePreparedRebuild();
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
      _status = null;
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
      setState(() {
        _resolvedTile = match;
        _status = '${rt.name} saved to your library.';
      });
    } catch (e) {
      if (mounted) {
        setState(() => _status = 'Could not download: $e');
      }
    } finally {
      if (mounted) setState(() => _downloadingRemote = false);
    }
  }

  Future<void> _saveCurrentWallpaper(
    WallpaperTarget target, {
    bool isLive = false,
  }) async {
    try {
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
        driftSpeed: isLive ? _driftSpeed : 0.0,
        driftAngle: isLive ? _driftAngle : 0,
        tiltMotionEnabled: isLive ? _tiltMotionEnabled : false,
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
    if (_sourceFrames.isEmpty) return;

    setState(() {
      _applying = true;
      _status = null;
    });

    var success = false;
    try {
      final filePath = await _resolveLiveTileFilePath();
      final currentlyActive = await _wallpaperService.isLiveWallpaperActive();
      final needsPicker = !currentlyActive || forcePicker;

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
        driftSpeed: _driftSpeed,
        driftAngle: _driftAngle,
        tiltMotionEnabled: _tiltMotionEnabled,
        stageForPicker: needsPicker,
      );

      if (!needsPicker) {
        await _saveCurrentWallpaper(WallpaperTarget.home, isLive: true);
        success = true;
      } else {
        final confirmed = await _wallpaperService.openLiveWallpaperPicker();
        if (confirmed) {
          await _saveCurrentWallpaper(WallpaperTarget.home, isLive: true);
          if (mounted) setState(() => _liveWallpaperActive = true);
          success = true;
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _status = 'Could not apply live wallpaper: $e');
      }
    } finally {
      if (mounted) setState(() => _applying = false);
    }

    if (success && mounted) {
      HapticFeedback.mediumImpact();
      Navigator.of(context).maybePop();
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
    if (_currentSourceFrame == null || screen == null) return;

    setState(() {
      _applying = true;
      _status = null;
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
      if (mounted) {
        setState(() => _status = 'Could not apply wallpaper: $e');
      }
    } finally {
      if (mounted) setState(() => _applying = false);
    }

    if (success && mounted) {
      HapticFeedback.mediumImpact();
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _saveToGallery() async {
    setState(() {
      _applying = true;
      _status = null;
    });
    try {
      final file = await _renderCurrentToTempPng('gallery');
      await _wallpaperService.saveImageToGallery(
        filePath: file.path,
        displayName: _tileName,
      );
      if (mounted) {
        HapticFeedback.mediumImpact();
        setState(() => _status = 'Saved to Pictures/Floorpaper.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _status = 'Could not save to gallery: $e');
      }
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  Future<void> _shareWallpaper() async {
    setState(() {
      _applying = true;
      _status = null;
    });
    try {
      final file = await _renderCurrentToTempPng('share');
      await _wallpaperService.shareImageFile(
        filePath: file.path,
        subject: _tileName,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _status = 'Could not share wallpaper: $e');
      }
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

  String _formatHex(Color color) {
    final rgb = color.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).toUpperCase().padLeft(6, '0')}';
  }

  Future<void> _onApplyPressed() async {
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
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border(
              top: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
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
                  const SizedBox(height: 16),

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
                      subtitle: _wantsLiveMode
                          ? 'Choose Home or Home & Lock in Android’s picker'
                          : 'Enables live mode (tip: turn on Drift or Tilt motion)',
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
    }
  }

  Widget _buildCloseCircleButton(
    BuildContext context, {
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      shape: CircleBorder(
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 32,
          height: 32,
          child: Icon(Icons.close, size: 16, color: scheme.onSurface),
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
          color: scheme.outline,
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
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: iconColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.outline,
                      ),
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
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 12, 6, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: scheme.onSurface),
              const SizedBox(height: 7),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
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

  Future<void> _openColorPickerSheet({required bool isTint}) async {
    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final scheme = theme.colorScheme;
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Container(
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
                border: Border(
                  top: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            isTint ? 'Tile tint color' : 'Background color',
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
                      BackgroundColorPicker(
                        value: isTint ? _tintColor : _backgroundColor,
                        allowNone: isTint,
                        suggestedColors: _dominantColors,
                        dialogTitle:
                            isTint ? 'Tile tint color' : 'Background color',
                        onChanged: (color) {
                          if (isTint) {
                            _onTintChanged(color);
                          } else {
                            _onBackgroundChanged(color);
                          }
                          setSheetState(() {});
                        },
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Visuals
  // ---------------------------------------------------------------------------

  Widget _buildPreview() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    }

    final source = _currentSourceFrame;
    if (source == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final displaySource = _currentDisplayFrame ?? source;
    final contentSize = Size(
      source.width.toDouble(),
      source.height.toDouble(),
    );

    return SizedBox.expand(
      child: CustomPaint(
        painter: _PreviewPainter(
          source: displaySource,
          contentSize: contentSize,
          columns: _columns,
          backgroundColor: _backgroundColor,
          offsetX: _offsetX,
          offsetY: _offsetY,
          extraOffsetX: _previewDriftX,
          extraOffsetY: _previewDriftY,
          tiltX: _tiltMotionEnabled ? _previewTiltX : 0.0,
          tiltY: _tiltMotionEnabled ? _previewTiltY : 0.0,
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
                    Colors.black.withValues(alpha: 0.88),
                    Colors.black.withValues(alpha: 0.48),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),

        // Top App Bar ---------------------------------------------------------
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: _buildTopBar(),
          ),
        ),

        // Floating drag hint + Fixed bottom dock ------------------------------
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IgnorePointer(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _buildDragHintPill(),
                ),
              ),
              _buildBottomDock(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTopBar() {
    final scheme = Theme.of(context).colorScheme;
    const barIconColor = Color(0xFFE4E2EA);

    return SizedBox(
      height: 54,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 8, 0),
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.arrow_back, color: barIconColor, size: 22),
              tooltip: 'Back',
              onPressed: () => Navigator.of(context).maybePop(),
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
                        color: barIconColor,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.1,
                      ),
                    ),
                  ),
                  if (widget.editingTarget != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: scheme.primary.withValues(alpha: 0.34),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _targetIcon(widget.editingTarget!),
                            size: 12,
                            color: scheme.onPrimaryContainer,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _targetShortName(widget.editingTarget!),
                            style: TextStyle(
                              color: scheme.onPrimaryContainer,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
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
                      color: fav ? Colors.redAccent : barIconColor,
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
                color: barIconColor,
              ),
              onPressed: () => setState(() => _hudHidden = true),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDragHintPill() {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 5),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: 0.78),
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
            'Drag preview to align pattern',
            style: TextStyle(
              fontSize: 11.5,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomDock() {
    final scheme = Theme.of(context).colorScheme;
    final screenH = MediaQuery.sizeOf(context).height;

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainer.withValues(alpha: 0.97),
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
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: screenH * 0.42),
                      child: SingleChildScrollView(
                        child: _buildActiveTabPanel(),
                      ),
                    ),
                    const SizedBox(height: 14),
                    _buildBottomActionRow(),
                    if (_status != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _status!,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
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
    final color = active ? scheme.primary : scheme.outline;

    return Expanded(
      child: InkWell(
        onTap: () {
          if (_activeTab == tab) return;
          HapticFeedback.selectionClick();
          setState(() => _activeTab = tab);
        },
        child: SizedBox(
          height: 46,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: color),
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
        const SizedBox(height: 13),
        _buildPatternCards(),
        const SizedBox(height: 13),
        _buildRotationRow(),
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
            Text(
              'Tile size',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: scheme.onSurface,
              ),
            ),
            GestureDetector(
              onDoubleTap: _hasColumnsChanged ? _resetColumns : null,
              child: _buildValuePill(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: _tileSizeLabel(_columns),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: scheme.onPrimaryContainer,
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
            ),
          ],
        ),
        const SizedBox(height: 4),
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
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Tiny ($_maxColumns)',
                style: TextStyle(fontSize: 10.5, color: scheme.outline),
              ),
              Text(
                'Full ($_minColumns)',
                style: TextStyle(fontSize: 10.5, color: scheme.outline),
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
      child: Material(
        color: scheme.surfaceContainerHigh.withValues(
          alpha: enabled ? 1.0 : 0.45,
        ),
        shape: CircleBorder(
          side: BorderSide(color: scheme.outlineVariant),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 30,
            height: 30,
            child: Icon(
              icon,
              size: 16,
              color: enabled
                  ? scheme.onSurface
                  : scheme.onSurface.withValues(alpha: 0.35),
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
                    ? scheme.onPrimaryContainer
                    : scheme.onSurfaceVariant;
                return Material(
                  color: selected
                      ? scheme.primaryContainer.withValues(alpha: 0.42)
                      : scheme.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: selected ? scheme.primary : scheme.outlineVariant,
                      width: 1.5,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _onPatternModeChanged(mode),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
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
                              fontWeight: FontWeight.w500,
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

  Widget _buildRotationRow() {
    final scheme = Theme.of(context).colorScheme;
    final step = (_maxRotation * 2) ~/ _rotationDivisions;
    const quickAngles = [0, 45, 90, 180];
    final isOffPreset = !quickAngles.contains(_rotationDegrees);

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      child: Row(
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 58),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Rotation',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurface,
                  ),
                ),
                if (isOffPreset)
                  Text(
                    '$_rotationDegrees°',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _buildRotationIconButton(
            icon: Icons.rotate_left,
            tooltip: 'Rotate -45°',
            onTap: _rotationDegrees > -_maxRotation
                ? () {
                    HapticFeedback.selectionClick();
                    _onRotationChanged(_rotationDegrees - step);
                  }
                : null,
          ),
          const SizedBox(width: 5),
          for (var i = 0; i < quickAngles.length; i++) ...[
            if (i > 0) const SizedBox(width: 5),
            Expanded(
              child: _buildRotationSnapButton(quickAngles[i]),
            ),
          ],
          const SizedBox(width: 5),
          _buildRotationIconButton(
            icon: Icons.rotate_right,
            tooltip: 'Rotate +45°',
            onTap: _rotationDegrees < _maxRotation
                ? () {
                    HapticFeedback.selectionClick();
                    _onRotationChanged(_rotationDegrees + step);
                  }
                : null,
          ),
        ],
      ),
    );
  }

  Widget _buildRotationIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: scheme.surfaceContainerHigh.withValues(
          alpha: enabled ? 1.0 : 0.45,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 32,
            height: 32,
            child: Icon(
              icon,
              size: 16,
              color: enabled
                  ? scheme.onSurface
                  : scheme.onSurface.withValues(alpha: 0.35),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRotationSnapButton(int angle) {
    final scheme = Theme.of(context).colorScheme;
    final active = _rotationDegrees == angle;
    return Material(
      color: active ? scheme.primaryContainer : scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(9),
        side: BorderSide(
          color: active ? scheme.primary : scheme.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          if (angle == 0) {
            _resetRotation();
          } else {
            HapticFeedback.selectionClick();
            _onRotationChanged(angle);
          }
        },
        child: SizedBox(
          height: 32,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Text(
                  '$angle°',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active
                        ? scheme.onPrimaryContainer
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

  // ---------------------------------------------------------------------------
  // Tab 2: Motion
  // ---------------------------------------------------------------------------

  Widget _buildMotionTab() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_isAnimated) ...[
          _buildAnimationSpeedCard(),
          const SizedBox(height: 12),
        ],
        _buildDriftCard(),
        const SizedBox(height: 12),
        _buildTiltMotionCard(),
      ],
    );
  }

  Widget _buildAnimationSpeedCard() {
    final scheme = Theme.of(context).colorScheme;
    return _buildSettingCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Animation speed',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurface,
                ),
              ),
              GestureDetector(
                onDoubleTap: _hasSpeedChanged ? _resetSpeed : null,
                child: _buildValuePill(
                  child: Text(
                    _formatSpeed(_speed),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onPrimaryContainer,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Tooltip(
                message: _animationPaused ? 'Play' : 'Pause',
                child: Material(
                  color: scheme.primaryContainer,
                  shape: CircleBorder(
                    side: BorderSide(
                      color: scheme.primary.withValues(alpha: 0.35),
                    ),
                  ),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: _hasMotion ? _toggleAnimationPlayback : null,
                    child: SizedBox(
                      width: 34,
                      height: 34,
                      child: Icon(
                        _animationPaused
                            ? Icons.play_arrow_rounded
                            : Icons.pause_rounded,
                        size: 18,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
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
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDriftCard() {
    final scheme = Theme.of(context).colorScheme;
    return _buildSettingCard(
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
                      'Drift',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Continuous pan in live wallpaper',
                      style: TextStyle(fontSize: 11, color: scheme.outline),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _hasDrift,
                onChanged: _toggleDrift,
              ),
            ],
          ),
          if (_hasDrift) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Drift speed',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                _buildValuePill(
                  child: Text(
                    '${_driftSpeed.toStringAsFixed(2)} t/s',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onPrimaryContainer,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
            SliderTheme(
              data: _compactSliderTheme(context),
              child: Slider(
                value: _driftSpeed.clamp(_minDriftSpeed, _maxDriftSpeed),
                min: _minDriftSpeed,
                max: _maxDriftSpeed,
                divisions: 19,
                semanticFormatterCallback: (v) =>
                    '${v.toStringAsFixed(2)} tiles per second',
                onChanged: (v) => setState(() => _driftSpeed = v),
                onChangeEnd: (_) => HapticFeedback.selectionClick(),
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Drift direction',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                _buildValuePill(
                  child: Text(
                    '$_driftAngle° · ${_driftDirectionLabel(_driftAngle)}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onPrimaryContainer,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (var i = 0; i < _driftDirections.length; i++) ...[
                  if (i > 0) const SizedBox(width: 4),
                  Expanded(
                    child: _buildCompassButton(_driftDirections[i]),
                  ),
                ],
              ],
            ),
          ],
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
        color: active ? scheme.primary : scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: active ? scheme.primary : scheme.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            if (_driftAngle == direction.angle) return;
            HapticFeedback.selectionClick();
            setState(() => _driftAngle = direction.angle);
          },
          child: SizedBox(
            height: 32,
            child: Center(
              child: Text(
                direction.arrow,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? scheme.onPrimary : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTiltMotionCard() {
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
                  'Tilt motion',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Shift smoothly with phone tilt and swipes',
                  style: TextStyle(fontSize: 11, color: scheme.outline),
                ),
              ],
            ),
          ),
          Switch(
            value: _tiltMotionEnabled,
            onChanged: (v) {
              HapticFeedback.selectionClick();
              setState(() {
                _tiltMotionEnabled = v;
                if (v) {
                  _startTiltPreview();
                } else {
                  _stopTiltPreview();
                }
              });
            },
          ),
        ],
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
        const SizedBox(height: 12),
        _buildAlignmentCard(),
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
                Text(
                  'Crisp pixels',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Nearest-neighbor sampling for pixel art',
                  style: TextStyle(fontSize: 11, color: scheme.outline),
                ),
              ],
            ),
          ),
          Switch(
            value: _crispPixels,
            onChanged: (v) {
              HapticFeedback.selectionClick();
              setState(() => _crispPixels = v);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildColorsCard() {
    final scheme = Theme.of(context).colorScheme;
    final enabled = _hasTransparency;

    final innerContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Colors',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurface,
                ),
              ),
              Text(
                enabled ? 'Tap swatch to edit' : 'Unavailable · tile is opaque',
                style: TextStyle(fontSize: 11, color: scheme.outline),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Expanded(
                child: _buildColorSwatchItem(
                  title: 'Background',
                  subtitle: enabled ? _formatHex(_backgroundColor) : 'Disabled',
                  color: enabled ? _backgroundColor : null,
                  disabled: !enabled,
                  onTap: enabled
                      ? () => _openColorPickerSheet(isTint: false)
                      : null,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildColorSwatchItem(
                  title: 'Tile tint',
                  subtitle: !enabled
                      ? 'Disabled'
                      : (_tintColor == null
                          ? 'Original'
                          : _formatHex(_tintColor!)),
                  color: enabled ? _tintColor : null,
                  disabled: !enabled,
                  onTap: enabled
                      ? () => _openColorPickerSheet(isTint: true)
                      : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );

    if (!enabled) {
      return IgnorePointer(
        child: Opacity(
          opacity: 0.42,
          child: CustomPaint(
            painter: _DashedRRectPainter(
              radius: 16,
              color: scheme.outlineVariant,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: ColoredBox(
                color: scheme.surfaceContainerLow,
                child: innerContent,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: innerContent,
    );
  }

  Widget _buildColorSwatchItem({
    required String title,
    required String subtitle,
    required Color? color,
    required bool disabled,
    required VoidCallback? onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color ?? scheme.surfaceContainerHighest,
                  border: Border.all(
                    color: scheme.onSurface.withValues(alpha: 0.25),
                    width: 1.5,
                  ),
                ),
                child: color == null
                    ? Icon(
                        disabled ? Icons.not_interested : Icons.block,
                        size: 13,
                        color: scheme.outline,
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
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurface,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.outline,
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

  Widget _buildAlignmentCard() {
    final scheme = Theme.of(context).colorScheme;
    final statusText = _hasOffset
        ? 'Shifted (${(_offsetX * 100).round()}%, ${(_offsetY * 100).round()}%) · drag preview'
        : 'Centered (0, 0) · drag preview to shift';

    return _buildSettingCard(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Pattern alignment',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  statusText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.outline,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Opacity(
            opacity: _hasOffset ? 1.0 : 0.55,
            child: Material(
              color: _hasOffset
                  ? scheme.primaryContainer
                  : scheme.surfaceContainerHigh,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
                side: BorderSide(
                  color: _hasOffset ? scheme.primary : scheme.outlineVariant,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _hasOffset ? _resetAlignment : null,
                child: SizedBox(
                  height: 30,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Center(
                      child: Text(
                        'Reset',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight:
                              _hasOffset ? FontWeight.w600 : FontWeight.w500,
                          color: _hasOffset
                              ? scheme.onPrimaryContainer
                              : scheme.outline,
                        ),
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
  // Bottom Action Row
  // ---------------------------------------------------------------------------

  Widget _buildBottomActionRow() {
    final scheme = Theme.of(context).colorScheme;
    final editingStaticTarget =
        widget.editingTarget != null && !widget.initialIsLive;

    if (_isRemotePreviewOnly) {
      return SizedBox(
        height: 46,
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

    if (editingStaticTarget) {
      primaryAction =
          _applying ? null : () => _applyWallpaper(widget.editingTarget!);
      primaryIcon = Icons.save_outlined;
      primaryLabel = 'Update ${_targetDisplayName(widget.editingTarget!)}';
    } else if (_wantsLiveMode &&
        (_liveWallpaperActive || widget.initialIsLive)) {
      primaryAction = _applying ? null : () => _applyLiveWallpaper();
      primaryIcon = Icons.motion_photos_on;
      primaryLabel = _liveWallpaperActive
          ? 'Update live wallpaper'
          : 'Set as live wallpaper';
    } else {
      primaryAction = _applying ? null : _onApplyPressed;
      primaryIcon =
          _wantsLiveMode ? Icons.motion_photos_on : Icons.arrow_forward;
      primaryLabel =
          _wantsLiveMode ? 'Apply live wallpaper' : 'Apply wallpaper to';
    }

    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 46,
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
          height: 46,
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              backgroundColor: scheme.surfaceContainerHigh,
              foregroundColor: scheme.onSurface,
              side: BorderSide(color: scheme.outlineVariant),
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              textStyle: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
            ),
            onPressed: _applying ? null : _onApplyPressed,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: const [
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
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: padding,
      child: child,
    );
  }

  Widget _buildValuePill({required Widget child}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2.5),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: scheme.primary.withValues(alpha: 0.24),
        ),
      ),
      child: child,
    );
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
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              FocusScope.of(context).unfocus();
              if (_hudHidden) {
                setState(() => _hudHidden = false);
              }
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
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text(
                      'Tap anywhere to show controls',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                ),
              ),
            ),
        ],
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
        // Dashed vertical center axis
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
      ..strokeWidth = 1.1;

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
  final bool crispPixels;
  final TilePatternMode patternMode;
  final Color? tintColor;

  /// Matches `TILT_MOTION_FACTOR` in `FloorpaperLiveWallpaperService.kt`.
  static const double _tiltMotionFactor = 0.08;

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

    final maxTiltShift = size.width * _tiltMotionFactor;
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
      old.crispPixels != crispPixels ||
      old.patternMode != patternMode ||
      old.tintColor != tintColor;
}

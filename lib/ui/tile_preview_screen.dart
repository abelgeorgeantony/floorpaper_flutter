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

  /// Previously-saved live wallpaper drift speed / angle / parallax.
  final double? initialDriftSpeed;
  final int? initialDriftAngle;
  final bool? initialParallaxEnabled;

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
    this.initialParallaxEnabled,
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
  static const double _hudRadius = 10;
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

  // Continuous drift preview state (in fractional tile units).
  double _driftSpeed = 0.0;
  int _driftAngle = 0;
  bool _parallaxEnabled = false;
  double _previewDriftX = 0.0;
  double _previewDriftY = 0.0;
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

  bool get _isRemotePreviewOnly => _resolvedTile == null;
  String get _tileId => _resolvedTile?.id ?? widget.remoteTile!.id;
  String get _tileName => _resolvedTile?.name ?? widget.remoteTile!.name;

  bool get _isAnimated => _sourceFrames.length > 1;
  bool get _hasDrift => _driftSpeed > 0.001;
  bool get _wantsLiveMode => _isAnimated || _hasDrift || _parallaxEnabled;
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
    _parallaxEnabled = widget.initialParallaxEnabled ?? false;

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

  @override
  void dispose() {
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
        parallaxEnabled: isLive ? _parallaxEnabled : false,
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
        parallaxEnabled: _parallaxEnabled,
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

  Future<void> _onApplyPressed() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _wantsLiveMode ? 'Apply live tile' : 'Apply wallpaper',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ),
                if (_wantsLiveMode) ...[
                  ListTile(
                    leading: const Icon(Icons.motion_photos_on),
                    title: Text(
                      _liveWallpaperActive
                          ? 'Update live wallpaper'
                          : 'Set as live wallpaper',
                    ),
                    subtitle: Text(
                      _liveWallpaperActive
                          ? 'Applies immediately to your active live wallpaper'
                          : 'Choose Home or Home & Lock in Android’s picker',
                    ),
                    onTap: () => Navigator.pop(ctx, 'live'),
                  ),
                  if (_liveWallpaperActive)
                    ListTile(
                      leading: const Icon(Icons.tune),
                      title: const Text('Open Android live wallpaper picker'),
                      subtitle:
                          const Text('Switch between Home and Home & Lock'),
                      onTap: () => Navigator.pop(ctx, 'live_picker'),
                    ),
                  const Divider(height: 16),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _isAnimated
                            ? 'Or apply current frame as static'
                            : 'Or apply as static wallpaper',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ],
                ListTile(
                  leading: const Icon(Icons.wallpaper),
                  title: Text(
                    _wantsLiveMode ? 'Home screen (static)' : 'Home screen',
                  ),
                  onTap: () => Navigator.pop(ctx, 'static_home'),
                ),
                ListTile(
                  leading: const Icon(Icons.lock),
                  title: Text(
                    _wantsLiveMode ? 'Lock screen (static)' : 'Lock screen',
                  ),
                  onTap: () => Navigator.pop(ctx, 'static_lock'),
                ),
                ListTile(
                  leading: const Icon(Icons.smartphone),
                  title: Text(
                    _wantsLiveMode ? 'Both screens (static)' : 'Both screens',
                  ),
                  onTap: () => Navigator.pop(ctx, 'static_both'),
                ),
                if (!_wantsLiveMode)
                  ListTile(
                    leading: const Icon(Icons.motion_photos_on_outlined),
                    title: const Text('Set as live wallpaper'),
                    subtitle: const Text(
                        'Enables live mode (tip: turn on Drift or Parallax)'),
                    onTap: () => Navigator.pop(ctx, 'live'),
                  ),
                const Divider(height: 16),
                ListTile(
                  leading: const Icon(Icons.save_alt),
                  title: const Text('Save rendered image to Gallery'),
                  subtitle: const Text('Exports PNG to Pictures/Floorpaper'),
                  onTap: () => Navigator.pop(ctx, 'gallery'),
                ),
                ListTile(
                  leading: const Icon(Icons.share_outlined),
                  title: const Text('Share rendered wallpaper'),
                  onTap: () => Navigator.pop(ctx, 'share'),
                ),
                const SizedBox(height: 8),
              ],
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

  // ---------------------------------------------------------------------------
  // Visuals
  // ---------------------------------------------------------------------------

  Widget _glass({
    required Widget child,
    EdgeInsets padding = const EdgeInsets.all(12),
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(_hudRadius),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          padding: padding,
          color: Colors.black.withValues(alpha: 0.62),
          child: Theme(
            data: ThemeData.dark(useMaterial3: true).copyWith(
              colorScheme: ColorScheme.fromSeed(
                seedColor: const Color(0xFF5B6ABF),
                brightness: Brightness.dark,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }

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
    final screenH = MediaQuery.sizeOf(context).height;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          _buildTopBar(),
          const Spacer(),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: screenH * 0.56),
            child: _buildControlsPanel(),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _glass(
              padding: EdgeInsets.zero,
              child: IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _glass(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Text(
                  _tileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (_hasMotion) ...[
              const SizedBox(width: 8),
              _glass(
                padding: EdgeInsets.zero,
                child: IconButton(
                  tooltip: _animationPaused ? 'Play' : 'Pause',
                  icon: Icon(
                    _animationPaused
                        ? Icons.play_arrow_rounded
                        : Icons.pause_rounded,
                  ),
                  onPressed: _toggleAnimationPlayback,
                ),
              ),
            ],
            if (!_isRemotePreviewOnly) ...[
              const SizedBox(width: 8),
              ListenableBuilder(
                listenable: _settings,
                builder: (_, __) {
                  final fav = _settings.isFavorite(_tileId);
                  return _glass(
                    padding: EdgeInsets.zero,
                    child: IconButton(
                      tooltip: fav ? 'Remove favorite' : 'Add to favorites',
                      icon: Icon(
                        fav ? Icons.favorite : Icons.favorite_border,
                        color: fav ? Colors.redAccent : null,
                      ),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        _settings.toggleFavorite(_tileId);
                      },
                    ),
                  );
                },
              ),
            ],
            const SizedBox(width: 8),
            _glass(
              padding: EdgeInsets.zero,
              child: IconButton(
                tooltip: 'Hide controls',
                icon: const Icon(Icons.visibility_off_outlined),
                onPressed: () => setState(() => _hudHidden = true),
              ),
            ),
          ],
        ),
        if (widget.editingTarget != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Flexible(
                child: _glass(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(_targetIcon(widget.editingTarget!), size: 14),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'Editing '
                          '${_targetDisplayName(widget.editingTarget!)} '
                          'wallpaper',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildControlsPanel() {
    return _glass(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final editingStaticTarget =
              widget.editingTarget != null && !widget.initialIsLive;

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_applying || _downloadingRemote) ...[
                const LinearProgressIndicator(minHeight: 2),
                const SizedBox(height: 8),
              ],
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Columns ----------------------------------------------
                      _controlLabelRow(
                        context,
                        label: 'Columns',
                        value: '$_columns',
                        onReset: _hasColumnsChanged ? _resetColumns : null,
                      ),
                      _columnsSlider(context),

                      // Rotation (per-tile 45° steps) -------------------------
                      const SizedBox(height: 4),
                      _controlLabelRow(
                        context,
                        label: 'Rotation',
                        value: '$_rotationDegrees°',
                        onReset: _rotationDegrees != 0 ? _resetRotation : null,
                      ),
                      _rotationSlider(context),

                      // Pattern mode -----------------------------------------
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final mode in TilePatternMode.values)
                            ChoiceChip(
                              label: Text(mode.label),
                              selected: _patternMode == mode,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) => _onPatternModeChanged(mode),
                            ),
                        ],
                      ),

                      // Rendering & live-motion toggles ----------------------
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          FilterChip(
                            label: const Text('Crisp pixels'),
                            selected: _crispPixels,
                            visualDensity: VisualDensity.compact,
                            onSelected: (v) {
                              HapticFeedback.selectionClick();
                              setState(() => _crispPixels = v);
                            },
                          ),
                          FilterChip(
                            label: const Text('Drift'),
                            selected: _hasDrift,
                            visualDensity: VisualDensity.compact,
                            onSelected: _toggleDrift,
                          ),
                          FilterChip(
                            label: const Text('Parallax'),
                            selected: _parallaxEnabled,
                            visualDensity: VisualDensity.compact,
                            onSelected: (v) {
                              HapticFeedback.selectionClick();
                              setState(() => _parallaxEnabled = v);
                            },
                          ),
                        ],
                      ),

                      // GIF playback speed -----------------------------------
                      if (_isAnimated) ...[
                        const SizedBox(height: 6),
                        _controlLabelRow(
                          context,
                          label: 'Animation speed',
                          value: _formatSpeed(_speed),
                          onReset: _hasSpeedChanged ? _resetSpeed : null,
                        ),
                        _speedSlider(context),
                      ],

                      // Drift speed & angle ----------------------------------
                      if (_hasDrift) ...[
                        const SizedBox(height: 6),
                        _controlLabelRow(
                          context,
                          label: 'Drift speed',
                          value: '${_driftSpeed.toStringAsFixed(2)} t/s',
                          onReset: (_driftSpeed - 0.25).abs() > 0.01
                              ? () => setState(() => _driftSpeed = 0.25)
                              : null,
                        ),
                        _plainSlider(
                          context,
                          value: _driftSpeed.clamp(_minDriftSpeed, _maxDriftSpeed),
                          min: _minDriftSpeed,
                          max: _maxDriftSpeed,
                          divisions: 19,
                          semanticLabel: 'tiles per second',
                          onChanged: (v) => setState(() => _driftSpeed = v),
                        ),
                        _controlLabelRow(
                          context,
                          label: 'Drift angle',
                          value: '$_driftAngle°',
                          onReset: _driftAngle != 0
                              ? () => setState(() => _driftAngle = 0)
                              : null,
                        ),
                        _plainSlider(
                          context,
                          value: _driftAngle.toDouble().clamp(0, 315),
                          min: 0,
                          max: 315,
                          divisions: 7,
                          semanticLabel: 'drift degrees',
                          onChanged: (v) =>
                              setState(() => _driftAngle = (v / 45).round() * 45),
                        ),
                      ],

                      // Alignment hint ---------------------------------------
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(
                            Icons.open_with,
                            size: 14,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _hasOffset
                                  ? 'Pattern aligned · drag preview to fine-tune'
                                  : 'Drag preview to align the pattern',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          Visibility(
                            visible: _hasOffset,
                            maintainSize: true,
                            maintainAnimation: true,
                            maintainState: true,
                            child: TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                minimumSize: const Size(0, 32),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: _resetAlignment,
                              child: const Text('Reset'),
                            ),
                          ),
                        ],
                      ),

                      // Background & optional Foreground Tint ----------------
                      if (_hasTransparency) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Icon(
                              Icons.palette_outlined,
                              size: 14,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                            Text('Background',
                                style: theme.textTheme.labelMedium),
                          ],
                        ),
                        const SizedBox(height: 6),
                        BackgroundColorPicker(
                          value: _backgroundColor,
                          suggestedColors: _dominantColors,
                          onChanged: _onBackgroundChanged,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Icon(
                              Icons.format_color_fill,
                              size: 14,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                            Text('Tile tint',
                                style: theme.textTheme.labelMedium),
                          ],
                        ),
                        const SizedBox(height: 6),
                        BackgroundColorPicker(
                          value: _tintColor,
                          allowNone: true,
                          suggestedColors: _dominantColors,
                          dialogTitle: 'Tile tint color',
                          onChanged: _onTintChanged,
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // Primary CTA --------------------------------------------------
              const SizedBox(height: 12),
              if (_isRemotePreviewOnly)
                SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed:
                        _downloadingRemote ? null : _downloadRemoteAndUnlock,
                    icon: const Icon(Icons.download),
                    label: Text(
                      _downloadingRemote
                          ? 'Downloading...'
                          : 'Download to apply',
                    ),
                  ),
                )
              else if (editingStaticTarget) ...[
                SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: _applying
                        ? null
                        : () => _applyWallpaper(widget.editingTarget!),
                    icon: const Icon(Icons.save_outlined),
                    label: Text(
                      'Update ${_targetDisplayName(widget.editingTarget!)}',
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 44,
                  child: OutlinedButton.icon(
                    onPressed: _applying ? null : _onApplyPressed,
                    icon: const Icon(Icons.arrow_forward),
                    label: const Text('More apply & export options'),
                  ),
                ),
              ] else if (_wantsLiveMode &&
                  (_liveWallpaperActive || widget.initialIsLive)) ...[
                SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: _applying ? null : () => _applyLiveWallpaper(),
                    icon: const Icon(Icons.motion_photos_on),
                    label: Text(
                      _liveWallpaperActive
                          ? 'Update live wallpaper'
                          : 'Set as live wallpaper',
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 44,
                  child: OutlinedButton.icon(
                    onPressed: _applying ? null : _onApplyPressed,
                    icon: const Icon(Icons.arrow_forward),
                    label: const Text('More apply & export options'),
                  ),
                ),
              ] else
                SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: _applying ? null : _onApplyPressed,
                    icon: Icon(
                      _wantsLiveMode
                          ? Icons.motion_photos_on
                          : Icons.arrow_forward,
                    ),
                    label: Text(
                      _wantsLiveMode
                          ? 'Apply live wallpaper'
                          : 'Apply wallpaper to',
                    ),
                  ),
                ),

              if (_status != null) ...[
                const SizedBox(height: 6),
                Text(
                  _status!,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _controlLabelRow(
    BuildContext context, {
    required String label,
    required String value,
    VoidCallback? onReset,
  }) {
    final theme = Theme.of(context);
    final showReset = onReset != null;

    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(label, style: theme.textTheme.labelMedium),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            value,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurface,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: Visibility(
              visible: showReset,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: onReset,
                child: const Text('Reset'),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _columnsSlider(BuildContext context) {
    return Row(
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: 'Fewer columns',
          icon: const Icon(Icons.remove),
          onPressed: _columns > _minColumns
              ? () {
                  HapticFeedback.selectionClick();
                  _onColumnsChanged(_columns - 1);
                }
              : null,
        ),
        Expanded(
          child: _plainSlider(
            context,
            value: _columns.toDouble(),
            min: _minColumns.toDouble(),
            max: _maxColumns.toDouble(),
            divisions: _maxColumns - _minColumns,
            semanticLabel: 'columns',
            onChanged: (v) {
              final next = v.round();
              if (next != _columns) _onColumnsChanged(next);
            },
          ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: 'More columns',
          icon: const Icon(Icons.add),
          onPressed: _columns < _maxColumns
              ? () {
                  HapticFeedback.selectionClick();
                  _onColumnsChanged(_columns + 1);
                }
              : null,
        ),
      ],
    );
  }

  Widget _rotationSlider(BuildContext context) {
    final step = (_maxRotation * 2) ~/ _rotationDivisions;
    return Row(
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: 'Rotate counter-clockwise',
          icon: const Icon(Icons.remove),
          onPressed: _rotationDegrees > -_maxRotation
              ? () {
                  HapticFeedback.selectionClick();
                  _onRotationChanged(_rotationDegrees - step);
                }
              : null,
        ),
        Expanded(
          child: _plainSlider(
            context,
            value: _rotationDegrees
                .clamp(-_maxRotation, _maxRotation)
                .toDouble(),
            min: -_maxRotation.toDouble(),
            max: _maxRotation.toDouble(),
            divisions: _rotationDivisions,
            semanticLabel: 'degrees',
            onChanged: (v) {
              final next = v.round();
              if (next != _rotationDegrees) _onRotationChanged(next);
            },
          ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: 'Rotate clockwise',
          icon: const Icon(Icons.add),
          onPressed: _rotationDegrees < _maxRotation
              ? () {
                  HapticFeedback.selectionClick();
                  _onRotationChanged(_rotationDegrees + step);
                }
              : null,
        ),
      ],
    );
  }

  Widget _speedSlider(BuildContext context) {
    const step = 0.25;
    return Row(
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: 'Slower animation',
          icon: const Icon(Icons.remove),
          onPressed: _speed > _minSpeed
              ? () {
                  HapticFeedback.selectionClick();
                  _onSpeedChanged(_speed - step);
                }
              : null,
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              tickMarkShape: SliderTickMarkShape.noTickMark,
              showValueIndicator: ShowValueIndicator.never,
            ),
            child: Slider(
              value: _speed.clamp(_minSpeed, _maxSpeed),
              min: _minSpeed,
              max: _maxSpeed,
              divisions: _speedDivisions,
              semanticFormatterCallback: (v) => '${_formatSpeed(v)} speed',
              onChanged: _onSpeedChanged,
              onChangeEnd: (_) => HapticFeedback.selectionClick(),
            ),
          ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: 'Faster animation',
          icon: const Icon(Icons.add),
          onPressed: _speed < _maxSpeed
              ? () {
                  HapticFeedback.selectionClick();
                  _onSpeedChanged(_speed + step);
                }
              : null,
        ),
      ],
    );
  }

  Widget _plainSlider(
    BuildContext context, {
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String semanticLabel,
    required ValueChanged<double> onChanged,
  }) {
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        tickMarkShape: SliderTickMarkShape.noTickMark,
        showValueIndicator: ShowValueIndicator.never,
      ),
      child: Slider(
        value: value,
        min: min,
        max: max,
        divisions: divisions,
        semanticFormatterCallback: (v) => '${v.round()} $semanticLabel',
        onChanged: onChanged,
        onChangeEnd: (_) => HapticFeedback.selectionClick(),
      ),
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
                child: SafeArea(child: _buildHud()),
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

class _PreviewPainter extends CustomPainter {
  final ui.Image source;
  final ui.Size contentSize;
  final int columns;
  final Color backgroundColor;
  final double offsetX;
  final double offsetY;
  final double extraOffsetX;
  final double extraOffsetY;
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
      old.crispPixels != crispPixels ||
      old.patternMode != patternMode ||
      old.tintColor != tintColor;
}

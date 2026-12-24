import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../models/current_wallpaper.dart';
import '../models/tile.dart';
import '../models/tile_sort.dart';
import '../models/wallpaper_target.dart';
import '../services/app_settings_store.dart';
import '../services/current_wallpaper_store.dart';
import '../services/download_manager.dart';
import '../services/tile_repository.dart';
import '../services/tiler.dart';
import '../services/wallpaper_service.dart';
import 'tile_preview_screen.dart';
import 'tile_store_screen.dart';

class TileGridScreen extends StatefulWidget {
  const TileGridScreen({
    super.key,
    this.repository,
    this.currentWallpaperStore,
  });

  final TileRepository? repository;
  final CurrentWallpaperStore? currentWallpaperStore;

  @override
  State<TileGridScreen> createState() => _TileGridScreenState();
}

class _TileGridScreenState extends State<TileGridScreen>
    with WidgetsBindingObserver {
  static const String _websiteUrl =
      'https://abelgeorgeantony.github.io/floorpaper_flutter';
  static const String _privacyPolicyUrl =
      'https://abelgeorgeantony.github.io/floorpaper_flutter/privacy_policy/';
  static const String _githubRepoUrl =
      'https://github.com/abelgeorgeantony/floorpaper_flutter';
  static const String _appVersion = '1.1.0';

  static const int _gridColumns = 3;
  static const double _gridPaddingHorizontal = 8.0;
  static const double _gridSpacing = 8.0;
  static const double _edgeScrollZone = 64.0;
  static const double _edgeScrollMaxDelta = 14.0;

  late final TileRepository _repository = widget.repository ?? TileRepository();
  late final CurrentWallpaperStore _currentWallpaperStore =
      widget.currentWallpaperStore ?? CurrentWallpaperStore();
  final WallpaperService _wallpaperService = WallpaperService();
  final DownloadManager _downloadManager = DownloadManager.instance;
  final AppSettings _settings = AppSettings.instance;

  final ScrollController _scrollController = ScrollController();
  final GlobalKey _scrollViewKey = GlobalKey();
  final GlobalKey _gridSliverKey = GlobalKey();
  PageController? _carouselController;

  bool _initialLoading = true;
  String? _error;

  List<Tile> _tiles = [];
  CurrentWallpaper? _homeWallpaper;
  CurrentWallpaper? _lockWallpaper;
  LiveWallpaperState _liveState =
      const LiveWallpaperState(active: false, coversLock: false);

  int _lastLibraryVersion = -1;

  // Search & filter state (sort mode is persisted in AppSettings).
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _searchActive = false;
  String _searchQuery = '';
  String _selectedFilter = 'all'; // 'all' | 'favorites' | categoryId

  // Multi-select & drag-to-select state.
  final Set<String> _selectedIds = {};
  bool get _selectionMode => _selectedIds.isNotEmpty;
  int? _dragAnchorIndex;
  int? _dragCurrentIndex;
  bool _dragSelecting = true;
  Set<String> _preDragSelectedIds = const {};
  Offset? _lastDragGlobalPosition;
  Timer? _autoScrollTimer;

  int _carouselIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastLibraryVersion = _downloadManager.libraryVersion;
    _downloadManager.addListener(_onDownloadManagerChanged);
    _settings.addListener(_onSettingsChanged);
    _wallpaperService.setSharedImagesHandler(_handlePendingSharedImages);
    _loadInitial();
  }

  @override
  void dispose() {
    _stopAutoScroll();
    _wallpaperService.setSharedImagesHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    _downloadManager.removeListener(_onDownloadManagerChanged);
    _settings.removeListener(_onSettingsChanged);
    _scrollController.dispose();
    _carouselController?.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshCurrentOnly();
      _handlePendingLaunchAction();
      _handlePendingSharedImages();
    }
  }

  void _onDownloadManagerChanged() {
    if (!mounted) return;
    if (_downloadManager.libraryVersion != _lastLibraryVersion) {
      _lastLibraryVersion = _downloadManager.libraryVersion;
      _refreshAll();
    }
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _handlePendingLaunchAction() async {
    final action = await _wallpaperService.consumeLaunchAction();
    if (action != 'live_settings' || !mounted) return;
    final current = _homeWallpaper;
    if (current == null) return;
    final tile = _resolveCarouselTile(current);
    if (tile == null) return;
    _openCurrentWallpaper(tile, current);
  }

  Future<void> _handlePendingSharedImages() async {
    final shared = await _wallpaperService.consumeSharedImages();
    if (shared.isEmpty || !mounted) return;
    await _importPickedImages(shared);
  }

  Future<void> _loadInitial() async {
    setState(() {
      _initialLoading = true;
      _error = null;
    });

    try {
      final results = await Future.wait<Object?>([
        _repository.loadAllLocalTiles(),
        _currentWallpaperStore.loadFor(WallpaperTarget.home),
        _currentWallpaperStore.loadFor(WallpaperTarget.lock),
        _wallpaperService.getLiveWallpaperState().catchError(
              (_) => const LiveWallpaperState(active: false, coversLock: false),
            ),
      ]);

      if (!mounted) return;

      setState(() {
        _tiles = results[0] as List<Tile>;
        _homeWallpaper = results[1] as CurrentWallpaper?;
        _lockWallpaper = results[2] as CurrentWallpaper?;
        _liveState = results[3] as LiveWallpaperState;
        _initialLoading = false;
      });

      _handlePendingLaunchAction();
      _handlePendingSharedImages();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _initialLoading = false;
      });
    }
  }

  Future<void> _refreshAll() async {
    try {
      final results = await Future.wait<Object?>([
        _repository.loadAllLocalTiles(),
        _currentWallpaperStore.loadFor(WallpaperTarget.home),
        _currentWallpaperStore.loadFor(WallpaperTarget.lock),
        _wallpaperService.getLiveWallpaperState().catchError(
              (_) => const LiveWallpaperState(active: false, coversLock: false),
            ),
      ]);

      if (!mounted) return;

      setState(() {
        _tiles = results[0] as List<Tile>;
        _homeWallpaper = results[1] as CurrentWallpaper?;
        _lockWallpaper = results[2] as CurrentWallpaper?;
        _liveState = results[3] as LiveWallpaperState;
        _selectedIds.removeWhere((id) => !_tiles.any((t) => t.id == id));
        if (_tiles.isEmpty) {
          _searchActive = false;
          _searchQuery = '';
          _searchController.clear();
          _selectedFilter = 'all';
        } else if (_selectedFilter != 'all' &&
            _selectedFilter != 'favorites' &&
            !_availableCategories.contains(_selectedFilter)) {
          _selectedFilter = 'all';
        }
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      if (_tiles.isEmpty) {
        setState(() => _error = '$e');
      }
    }
  }

  Future<void> _refreshCurrentOnly() async {
    try {
      final results = await Future.wait<Object?>([
        _currentWallpaperStore.loadFor(WallpaperTarget.home),
        _currentWallpaperStore.loadFor(WallpaperTarget.lock),
        _wallpaperService.getLiveWallpaperState().catchError(
              (_) => const LiveWallpaperState(active: false, coversLock: false),
            ),
      ]);
      if (!mounted) return;
      setState(() {
        _homeWallpaper = results[0] as CurrentWallpaper?;
        _lockWallpaper = results[1] as CurrentWallpaper?;
        _liveState = results[2] as LiveWallpaperState;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _homeWallpaper = null;
        _lockWallpaper = null;
      });
    }
  }

  List<String> get _availableCategories => availableTileCategories(_tiles);

  String _prettyCategory(String raw) => raw
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .split(' ')
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');

  List<Tile> get _filteredTiles => filterAndSortTiles(
        tiles: _tiles,
        filter: _selectedFilter,
        query: _searchQuery,
        sort: _settings.tileSort,
        isFavorite: _settings.isFavorite,
      );

  void _closeSearch() {
    if (!_searchActive) return;
    _searchController.clear();
    _searchFocus.unfocus();
    setState(() {
      _searchActive = false;
      _searchQuery = '';
    });
  }

  void _toggleSearch() {
    if (_searchActive) {
      _closeSearch();
    } else {
      setState(() => _searchActive = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
      if (_scrollController.hasClients && _scrollController.offset > 0) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  Future<void> _importFromDevice() async {
    _searchFocus.unfocus();
    try {
      final picked = await _wallpaperService.pickImagesFromDevice();
      if (picked.isEmpty || !mounted) return;
      await _importPickedImages(picked);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not import image: $e')),
      );
    }
  }

  Future<void> _importPickedImages(List<PickedDeviceImage> items) async {
    final importedTiles = <Tile>[];
    var failedCount = 0;

    for (final picked in items) {
      final file = File(picked.path);
      try {
        final bytes = await file.readAsBytes();
        final decoded = await loadTileFramesFromBytes(bytes);
        final width = decoded.first.width;
        final height = decoded.first.height;
        final frameCount = decoded.frames.length;
        final animated = frameCount > 1;
        decoded.dispose();

        final imported =
            await _downloadManager.repository.store.importCustomTile(
          sourceFile: file,
          name: picked.displayName,
          width: width,
          height: height,
          animated: animated,
          frameCount: frameCount,
        );
        importedTiles.add(imported);
      } catch (_) {
        failedCount++;
      } finally {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
    }

    if (importedTiles.isNotEmpty) {
      await _downloadManager.refreshDownloadedIds(bumpVersion: true);
      await _refreshAll();
    }
    if (!mounted) return;

    if (importedTiles.length == 1 && failedCount == 0) {
      final single = importedTiles.first;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Imported "${single.name}".')),
      );
      await _openTilePreview(single);
    } else if (importedTiles.isNotEmpty) {
      final suffix = failedCount > 0 ? ' ($failedCount failed)' : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Imported ${importedTiles.length} images$suffix.'),
        ),
      );
    } else if (failedCount > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not import selected image(s).')),
      );
    }
  }

  void _toggleSelection(Tile tile) {
    _searchFocus.unfocus();
    HapticFeedback.selectionClick();
    setState(() {
      if (!_selectedIds.remove(tile.id)) {
        _selectedIds.add(tile.id);
      }
    });
  }

  void _toggleSelectAll(List<Tile> filtered) {
    if (filtered.isEmpty) return;
    HapticFeedback.selectionClick();
    final filteredIds = filtered.map((t) => t.id).toSet();
    final allSelected = filteredIds.every(_selectedIds.contains);
    setState(() {
      if (allSelected) {
        _selectedIds.removeAll(filteredIds);
      } else {
        _selectedIds.addAll(filteredIds);
      }
    });
  }

  Future<void> _renameCustomTile(Tile tile) async {
    final controller = TextEditingController(text: tile.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename custom tile'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(hintText: 'Tile name'),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (newName == null || newName.isEmpty || newName == tile.name || !mounted) {
      return;
    }
    final ok = await _downloadManager.renameTile(tile.id, newName);
    if (!mounted) return;
    setState(() => _selectedIds.clear());
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Renamed to "$newName".')),
      );
    }
  }

  Future<void> _deleteSelectedTiles() async {
    if (_selectedIds.isEmpty) return;
    final ids = _tiles
        .where((t) => _selectedIds.contains(t.id))
        .map((t) => t.id)
        .toList();
    if (ids.isEmpty) return;

    final count = ids.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete $count tile${count == 1 ? '' : 's'}?'),
        content: const Text(
          'Archive tiles can be re-downloaded anytime. '
          'Your active wallpaper stays protected.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _selectedIds.clear());
    await _downloadManager.deleteTiles(ids);
    await _settings.removeFavorites(ids);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Deleted $count tile${count == 1 ? '' : 's'}.'),
        ),
      );
    }
  }

  void _openRandomTile() {
    _searchFocus.unfocus();
    final pool = _filteredTiles.isNotEmpty ? _filteredTiles : _tiles;
    if (pool.isEmpty) return;
    final picked = pool[math.Random().nextInt(pool.length)];
    _openTilePreview(picked);
  }

  // ---------------------------------------------------------------------------
  // Drag-to-multi-select with edge auto-scrolling
  // ---------------------------------------------------------------------------

  int? _hitTestGridIndex(Offset globalPosition, int itemCount) {
    if (itemCount <= 0) return null;
    final scrollBox =
        _scrollViewKey.currentContext?.findRenderObject() as RenderBox?;
    final sliverObj = _gridSliverKey.currentContext?.findRenderObject();
    if (scrollBox == null || sliverObj is! RenderSliver) return null;

    final local = scrollBox.globalToLocal(globalPosition);
    final gridTopInViewport =
        sliverObj.constraints.precedingScrollExtent - _scrollController.offset;
    final localY = local.dy - gridTopInViewport;
    if (localY < 0) return null;

    final gridWidth = scrollBox.size.width - _gridPaddingHorizontal * 2;
    if (gridWidth <= 0) return null;

    final cellSize =
        (gridWidth - (_gridColumns - 1) * _gridSpacing) / _gridColumns;
    final stride = cellSize + _gridSpacing;
    final localX = local.dx - _gridPaddingHorizontal;
    if (localX < -_gridPaddingHorizontal || localX > gridWidth + _gridPaddingHorizontal) {
      return null;
    }

    final col = (localX / stride).floor().clamp(0, _gridColumns - 1);
    final row = (localY / stride).floor();
    final totalRows = (itemCount + _gridColumns - 1) ~/ _gridColumns;
    if (row < 0 || row >= totalRows) return null;

    final idx = row * _gridColumns + col;
    if (idx >= itemCount) return itemCount - 1;
    return idx;
  }

  int _clampedGridIndexForDrag(Offset globalPosition, int itemCount) {
    final scrollBox =
        _scrollViewKey.currentContext?.findRenderObject() as RenderBox?;
    final sliverObj = _gridSliverKey.currentContext?.findRenderObject();
    if (scrollBox == null || sliverObj is! RenderSliver || itemCount <= 0) {
      return _dragCurrentIndex ?? 0;
    }

    final local = scrollBox.globalToLocal(globalPosition);
    final gridTopInViewport =
        sliverObj.constraints.precedingScrollExtent - _scrollController.offset;
    final localY = local.dy - gridTopInViewport;
    if (localY < 0) return 0;

    final gridWidth = scrollBox.size.width - _gridPaddingHorizontal * 2;
    if (gridWidth <= 0) return _dragCurrentIndex ?? 0;

    final cellSize =
        (gridWidth - (_gridColumns - 1) * _gridSpacing) / _gridColumns;
    final stride = cellSize + _gridSpacing;
    final localX = local.dx - _gridPaddingHorizontal;

    final col = (localX / stride).floor().clamp(0, _gridColumns - 1);
    final row = (localY / stride).floor().clamp(0, 100000);
    return (row * _gridColumns + col).clamp(0, itemCount - 1);
  }

  void _applyDragRange(List<Tile> filtered, int targetIndex) {
    final anchor = _dragAnchorIndex;
    if (anchor == null || filtered.isEmpty) return;
    if (_dragCurrentIndex == targetIndex) return;

    final start = math.min(anchor, targetIndex).clamp(0, filtered.length - 1);
    final end = math.max(anchor, targetIndex).clamp(0, filtered.length - 1);

    final updated = Set<String>.from(_preDragSelectedIds);
    for (var i = start; i <= end; i++) {
      final id = filtered[i].id;
      if (_dragSelecting) {
        updated.add(id);
      } else {
        updated.remove(id);
      }
    }

    HapticFeedback.selectionClick();
    setState(() {
      _dragCurrentIndex = targetIndex;
      _selectedIds
        ..clear()
        ..addAll(updated);
    });
  }

  void _onGridLongPressStart(
    LongPressStartDetails details,
    List<Tile> filtered,
  ) {
    final idx = _hitTestGridIndex(details.globalPosition, filtered.length);
    if (idx == null) return;
    _searchFocus.unfocus();
    _dragAnchorIndex = idx;
    _dragCurrentIndex = null;
    _dragSelecting = !_selectedIds.contains(filtered[idx].id);
    _preDragSelectedIds = Set<String>.from(_selectedIds);
    _lastDragGlobalPosition = details.globalPosition;
    _applyDragRange(filtered, idx);
  }

  void _onGridLongPressMoveUpdate(
    LongPressMoveUpdateDetails details,
    List<Tile> filtered,
  ) {
    if (_dragAnchorIndex == null) return;
    _lastDragGlobalPosition = details.globalPosition;
    final idx = _clampedGridIndexForDrag(details.globalPosition, filtered.length);
    _applyDragRange(filtered, idx);
    _updateEdgeAutoScroll(details.globalPosition);
  }

  void _onGridLongPressEnd() {
    _stopAutoScroll();
    _dragAnchorIndex = null;
    _dragCurrentIndex = null;
    _preDragSelectedIds = const {};
    _lastDragGlobalPosition = null;
  }

  void _updateEdgeAutoScroll(Offset globalPosition) {
    final scrollBox =
        _scrollViewKey.currentContext?.findRenderObject() as RenderBox?;
    if (scrollBox == null || !_scrollController.hasClients) {
      _stopAutoScroll();
      return;
    }
    final localY = scrollBox.globalToLocal(globalPosition).dy;
    final height = scrollBox.size.height;

    final inTopZone = localY < _edgeScrollZone;
    final inBottomZone = localY > height - _edgeScrollZone;
    if (!inTopZone && !inBottomZone) {
      _stopAutoScroll();
      return;
    }

    _autoScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: 24),
      (_) => _tickEdgeAutoScroll(),
    );
  }

  void _tickEdgeAutoScroll() {
    final pos = _lastDragGlobalPosition;
    final scrollBox =
        _scrollViewKey.currentContext?.findRenderObject() as RenderBox?;
    if (_dragAnchorIndex == null ||
        pos == null ||
        scrollBox == null ||
        !_scrollController.hasClients) {
      _stopAutoScroll();
      return;
    }

    final localY = scrollBox.globalToLocal(pos).dy;
    final height = scrollBox.size.height;
    double delta = 0;

    if (localY < _edgeScrollZone) {
      final frac = ((_edgeScrollZone - localY) / _edgeScrollZone).clamp(0.0, 1.0);
      delta = -_edgeScrollMaxDelta * frac;
    } else if (localY > height - _edgeScrollZone) {
      final frac = ((localY - (height - _edgeScrollZone)) / _edgeScrollZone)
          .clamp(0.0, 1.0);
      delta = _edgeScrollMaxDelta * frac;
    } else {
      _stopAutoScroll();
      return;
    }

    final position = _scrollController.position;
    final nextOffset =
        (_scrollController.offset + delta).clamp(0.0, position.maxScrollExtent);
    if ((nextOffset - _scrollController.offset).abs() < 0.5) return;

    _scrollController.jumpTo(nextOffset);
    final filtered = _filteredTiles;
    final idx = _clampedGridIndexForDrag(pos, filtered.length);
    _applyDragRange(filtered, idx);
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
  }

  // ---------------------------------------------------------------------------
  // Bottom sheets: Sort, Appearance, About
  // ---------------------------------------------------------------------------

  void _showSortPicker() {
    _searchFocus.unfocus();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Sort tiles',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
              ),
            ),
            for (final option in [
              (TileSort.recent, Icons.schedule_outlined),
              (TileSort.nameAsc, Icons.sort_by_alpha),
              (TileSort.category, Icons.category_outlined),
              (TileSort.animatedFirst, Icons.play_arrow_rounded),
            ])
              ListTile(
                leading: Icon(option.$2),
                title: Text(option.$1.label),
                trailing: _settings.tileSort == option.$1
                    ? const Icon(Icons.check)
                    : null,
                onTap: () {
                  _settings.setTileSort(option.$1);
                  Navigator.pop(ctx);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _showThemePicker() {
    _searchFocus.unfocus();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Appearance',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
              ),
            ),
            for (final mode in [
              (ThemeMode.system, 'System default', Icons.brightness_auto),
              (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
              (ThemeMode.light, 'Light', Icons.light_mode_outlined),
            ])
              ListTile(
                leading: Icon(mode.$3),
                title: Text(mode.$2),
                trailing: _settings.themeMode == mode.$1
                    ? const Icon(Icons.check)
                    : null,
                onTap: () {
                  _settings.setThemeMode(mode.$1);
                  Navigator.pop(ctx);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _openExternalUrl(String url) async {
    final opened = await _wallpaperService.openUrl(url);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No browser app found to open this link.')),
      );
    }
  }

  void _showAboutSheet() {
    _searchFocus.unfocus();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final scheme = theme.colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: const SizedBox(
                        width: 48,
                        height: 48,
                        child: CustomPaint(painter: _TsugiteMarkPainter()),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Floorpaper',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Version $_appVersion · by Abel George Antony',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Seamless tiled static and live wallpapers for Android.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _openExternalUrl(_websiteUrl);
                  },
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('Project website'),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _openExternalUrl(_privacyPolicyUrl);
                        },
                        child: const Text('Privacy policy'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _openExternalUrl(_githubRepoUrl);
                        },
                        child: const Text('GitHub'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Search & Filter slivers
  // ---------------------------------------------------------------------------

  Widget _buildSearchSliver() {
    if (_tiles.isEmpty) return const SliverToBoxAdapter(child: SizedBox.shrink());
    return SliverToBoxAdapter(
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        clipBehavior: Clip.hardEdge,
        child: _searchActive
            ? Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: TextField(
                  controller: _searchController,
                  focusNode: _searchFocus,
                  textInputAction: TextInputAction.search,
                  onTapOutside: (_) => _searchFocus.unfocus(),
                  onSubmitted: (_) => _searchFocus.unfocus(),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: 'Search tiles',
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            tooltip: 'Clear',
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                              _searchFocus.requestFocus();
                            },
                          )
                        : null,
                  ),
                  onChanged: (v) => setState(() => _searchQuery = v),
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }

  Widget _buildFilterSliver() {
    if (_tiles.isEmpty) return const SliverToBoxAdapter(child: SizedBox.shrink());
    final categories = _availableCategories;
    final favCount = _tiles.where((t) => _settings.isFavorite(t.id)).length;
    final animatedCount =
        _tiles.where((t) => t.category == 'animated' || t.isAnimated).length;

    return SliverToBoxAdapter(
      child: SizedBox(
        height: 50,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
          children: [
            _filterChip('all', 'All (${_tiles.length})'),
            if (favCount > 0 || _selectedFilter == 'favorites')
              _filterChip('favorites', 'Favorites ($favCount)',
                  icon: Icons.favorite),
            for (final c in categories)
              c == 'animated'
                  ? _filterChip(
                      'animated',
                      'Animated ($animatedCount)',
                      icon: Icons.play_arrow_rounded,
                    )
                  : _filterChip(c, _prettyCategory(c)),
          ],
        ),
      ),
    );
  }

  Widget _filterChip(String id, String label, {IconData? icon}) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FilterChip(
        avatar: icon != null ? Icon(icon, size: 15) : null,
        label: Text(label),
        visualDensity: VisualDensity.compact,
        selected: _selectedFilter == id,
        onSelected: (_) {
          _searchFocus.unfocus();
          setState(() => _selectedFilter = id);
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Navigation & Carousel
  // ---------------------------------------------------------------------------

  void _revealAppliedWallpaper({
    DateTime? previousHomeAppliedAt,
    DateTime? previousLockAppliedAt,
  }) {
    final homeChanged = _homeWallpaper != null &&
        _homeWallpaper!.appliedAt != previousHomeAppliedAt;
    final lockChanged = _lockWallpaper != null &&
        _lockWallpaper!.appliedAt != previousLockAppliedAt;

    if (!homeChanged && !lockChanged) return;

    final target = homeChanged ? WallpaperTarget.home : WallpaperTarget.lock;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      _focusCarouselOn(target);

      if (!_scrollController.hasClients) return;
      if (_scrollController.offset <= 0) return;

      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _focusCarouselOn(WallpaperTarget target) {
    final controller = _carouselController;
    if (controller == null || !controller.hasClients) return;

    final entries = _buildCarouselEntries();
    final targetIndex = entries.indexWhere((e) => e.target == target);
    if (targetIndex < 0) return;

    final currentPage =
        (controller.page ?? controller.initialPage.toDouble()).round();
    final currentMod = currentPage % entries.length;
    if (currentMod == targetIndex) return;

    var delta = targetIndex - currentMod;
    if (delta > entries.length / 2) delta -= entries.length;
    if (delta < -entries.length / 2) delta += entries.length;

    controller.animateToPage(
      currentPage + delta,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _openTileStore() async {
    _searchFocus.unfocus();
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const TileStoreScreen()),
    );
    if (mounted) await _refreshAll();
  }

  Future<void> _openTilePreview(Tile tile) async {
    _searchFocus.unfocus();
    final prevHome = _homeWallpaper?.appliedAt;
    final prevLock = _lockWallpaper?.appliedAt;

    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => TilePreviewScreen(tile: tile)),
    );
    if (!mounted) return;

    await _refreshCurrentOnly();
    _revealAppliedWallpaper(
      previousHomeAppliedAt: prevHome,
      previousLockAppliedAt: prevLock,
    );
  }

  Future<void> _openCurrentWallpaper(
    Tile tile,
    CurrentWallpaper current,
  ) async {
    _searchFocus.unfocus();
    final prevHome = _homeWallpaper?.appliedAt;
    final prevLock = _lockWallpaper?.appliedAt;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TilePreviewScreen(
          tile: tile,
          initialColumns: current.columns,
          initialBackgroundColor: Color(current.backgroundColor),
          initialOffsetX: current.offsetX,
          initialOffsetY: current.offsetY,
          initialRotationDegrees: current.rotationDegrees,
          initialSpeed: current.isLive ? current.animationSpeed : null,
          initialCrispPixels: current.crispPixels,
          initialPatternMode: current.patternMode,
          initialTintColor:
              current.tintColor != null ? Color(current.tintColor!) : null,
          initialMovementMode: current.movementMode,
          initialTiltDepth: current.tiltDepth,
          initialFlowSpeed: current.flowSpeed,
          initialDriftAngle: current.driftAngle,
          initialSwipeShiftEnabled: current.swipeShiftEnabled,
          initialFrozenFrameIndex: current.frozenFrameIndex,
          initialIsLive: current.isLive,
          editingTarget: current.target,
        ),
      ),
    );
    if (!mounted) return;

    await _refreshCurrentOnly();
    _revealAppliedWallpaper(
      previousHomeAppliedAt: prevHome,
      previousLockAppliedAt: prevLock,
    );
  }

  Widget _buildTileImage(Tile tile) {
    final cacheW = tile.isAnimated ? null : 360;
    final filterQuality =
        tile.suggestsCrispPixels ? FilterQuality.none : FilterQuality.low;
    return Image.file(
      File(tile.path),
      fit: BoxFit.cover,
      cacheWidth: cacheW,
      filterQuality: filterQuality,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.black26),
    );
  }

  Tile? _findTile(String id) {
    for (final tile in _tiles) {
      if (tile.id == id) return tile;
    }
    return null;
  }

  String _fallbackTitleFor(CurrentWallpaper current) {
    final explicit = current.tileName?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final pretty = _prettyCategory(current.tileId);
    return pretty.isNotEmpty ? pretty : 'Wallpaper';
  }

  /// Resolves a [Tile] for a saved [CurrentWallpaper], falling back to the
  /// protected snapshot or live wallpaper file when the original tile has been
  /// deleted from the library.
  Tile? _resolveCarouselTile(CurrentWallpaper current) {
    final inLibrary = _findTile(current.tileId);
    if (inLibrary != null) return inLibrary;

    final candidatePaths = <String?>[
      current.tileSnapshotPath,
      if (current.isLive) _liveState.tilePath,
    ];
    for (final path in candidatePaths) {
      if (path != null && path.isNotEmpty && File(path).existsSync()) {
        return Tile(
          id: current.tileId,
          name: _fallbackTitleFor(current),
          path: path,
          width: 0,
          height: 0,
          animated: current.tileAnimated,
          frameCount: current.tileFrameCount,
        );
      }
    }
    return null;
  }

  List<_CarouselEntry> _buildCarouselEntries() {
    final home = _homeWallpaper;
    final homeTile = home != null ? _resolveCarouselTile(home) : null;

    // When Android's live wallpaper covers both Home and Lock screens, reflect
    // the active live wallpaper on the Lock card instead of stale static state.
    CurrentWallpaper? lock = _lockWallpaper;
    if (_liveState.active &&
        _liveState.coversLock &&
        home != null &&
        home.isLive &&
        (lock == null || !lock.isLive || lock.tileId != home.tileId)) {
      lock = home.copyWith(target: WallpaperTarget.lock);
    }
    final lockTile = lock != null ? _resolveCarouselTile(lock) : null;

    return [
      _CarouselEntry(
        target: WallpaperTarget.home,
        tile: homeTile,
        current: home,
      ),
      _CarouselEntry(
        target: WallpaperTarget.lock,
        tile: lockTile,
        current: lock,
      ),
    ];
  }

  Widget _buildCarouselCard(_CarouselEntry entry) {
    final tile = entry.tile;
    final current = entry.current;

    if (current != null) {
      final liveInactive = current.isLive && !_liveState.active;
      return _CurrentWallpaperCard(
        tile: tile,
        fallbackTitle: _fallbackTitleFor(current),
        current: current,
        liveInactive: liveInactive,
        imageBuilder: _buildTileImage,
        onTap: tile != null ? () => _openCurrentWallpaper(tile, current) : null,
      );
    }

    return _PlaceholderWallpaperCard(
      target: entry.target,
      hasTiles: _tiles.isNotEmpty,
      onTap: _tiles.isEmpty ? _openTileStore : null,
    );
  }

  Widget _buildCurrentWallpaperSliver() {
    if (_tiles.isEmpty && _homeWallpaper == null && _lockWallpaper == null) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final entries = _buildCarouselEntries();

    _carouselController ??= PageController(initialPage: 1000);

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      sliver: SliverToBoxAdapter(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 120,
              child: PageView.builder(
                controller: _carouselController,
                onPageChanged: (index) {
                  final mod = index % entries.length;
                  if (mod != _carouselIndex) {
                    setState(() => _carouselIndex = mod);
                  }
                },
                itemBuilder: (context, index) {
                  return _buildCarouselCard(entries[index % entries.length]);
                },
              ),
            ),
            const SizedBox(height: 8),
            _buildCarouselDots(entries.length),
          ],
        ),
      ),
    );
  }

  Widget _buildCarouselDots(int count) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: i == _carouselIndex ? 16 : 6,
            height: 6,
            decoration: BoxDecoration(
              color: i == _carouselIndex
                  ? scheme.primary
                  : scheme.onSurfaceVariant.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredTiles;
    final allFilteredSelected = filtered.isNotEmpty &&
        filtered.every((t) => _selectedIds.contains(t.id));
    final Tile? singleCustomSelected = _selectedIds.length == 1
        ? _tiles.cast<Tile?>().firstWhere(
              (t) => t != null && t.id == _selectedIds.first && t.isCustom,
              orElse: () => null,
            )
        : null;

    return PopScope(
      canPop: !_selectionMode && !_searchActive,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selectionMode) {
          setState(() => _selectedIds.clear());
        } else if (_searchActive) {
          _closeSearch();
        }
      },
      child: Scaffold(
        appBar: _selectionMode
            ? AppBar(
                leading: IconButton(
                  tooltip: 'Cancel selection',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _selectedIds.clear()),
                ),
                title: Text('${_selectedIds.length} selected'),
                actions: [
                  if (singleCustomSelected != null)
                    IconButton(
                      tooltip: 'Rename tile',
                      icon: const Icon(Icons.drive_file_rename_outline),
                      onPressed: () => _renameCustomTile(singleCustomSelected),
                    ),
                  if (filtered.isNotEmpty)
                    IconButton(
                      tooltip: allFilteredSelected
                          ? 'Deselect all'
                          : 'Select all',
                      icon: Icon(
                        allFilteredSelected
                            ? Icons.deselect
                            : Icons.select_all,
                      ),
                      onPressed: () => _toggleSelectAll(filtered),
                    ),
                  IconButton(
                    tooltip: 'Delete selected',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: _deleteSelectedTiles,
                  ),
                ],
              )
            : AppBar(
                title: const Text('Floorpaper'),
                actions: [
                  if (_tiles.isNotEmpty)
                    IconButton(
                      tooltip: _searchActive ? 'Close search' : 'Search tiles',
                      icon: Icon(_searchActive ? Icons.close : Icons.search),
                      onPressed: _toggleSearch,
                    ),
                  IconButton(
                    tooltip: 'Import image from device',
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    onPressed: _importFromDevice,
                  ),
                  IconButton(
                    tooltip: 'Download more tiles',
                    icon: const Icon(Icons.cloud_download_outlined),
                    onPressed: _openTileStore,
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'More options',
                    onSelected: (value) {
                      switch (value) {
                        case 'sort':
                          _showSortPicker();
                        case 'random':
                          _openRandomTile();
                        case 'theme':
                          _showThemePicker();
                        case 'about':
                          _showAboutSheet();
                      }
                    },
                    itemBuilder: (ctx) {
                      final subtleColor =
                          Theme.of(ctx).colorScheme.onSurfaceVariant;
                      return [
                        if (_tiles.isNotEmpty)
                          PopupMenuItem(
                            value: 'sort',
                            child: Row(
                              children: [
                                const Icon(Icons.sort, size: 18),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Text('Sort'),
                                      Text(
                                        _settings.tileSort.label,
                                        style: Theme.of(ctx)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(color: subtleColor),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (_tiles.isNotEmpty)
                          const PopupMenuItem(
                            value: 'random',
                            child: Row(
                              children: [
                                Icon(Icons.shuffle, size: 18),
                                SizedBox(width: 10),
                                Text('Random tile'),
                              ],
                            ),
                          ),
                        const PopupMenuItem(
                          value: 'theme',
                          child: Row(
                            children: [
                              Icon(Icons.brightness_6_outlined, size: 18),
                              SizedBox(width: 10),
                              Text('Appearance'),
                            ],
                          ),
                        ),
                        const PopupMenuDivider(),
                        const PopupMenuItem(
                          value: 'about',
                          child: Row(
                            children: [
                              Icon(Icons.info_outline, size: 18),
                              SizedBox(width: 10),
                              Text('About'),
                            ],
                          ),
                        ),
                      ];
                    },
                  ),
                ],
              ),
        body: _buildBody(filtered),
      ),
    );
  }

  Widget _buildBody(List<Tile> filtered) {
    if (_initialLoading) return const _SkeletonGrid();

    if (_error != null) {
      return _ErrorView(message: _error!, onRetry: _loadInitial);
    }

    final query = _searchQuery.trim();
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final bottomPadding = 16.0 + bottomInset;

    return RefreshIndicator(
      onRefresh: _refreshAll,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPressStart: (details) => _onGridLongPressStart(details, filtered),
        onLongPressMoveUpdate: (details) =>
            _onGridLongPressMoveUpdate(details, filtered),
        onLongPressEnd: (_) => _onGridLongPressEnd(),
        onLongPressCancel: _onGridLongPressEnd,
        child: CustomScrollView(
          key: _scrollViewKey,
          controller: _scrollController,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            _buildSearchSliver(),
            _buildCurrentWallpaperSliver(),
            _buildFilterSliver(),
            if (_tiles.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _EmptyView(
                  onBrowse: _openTileStore,
                  onImport: _importFromDevice,
                ),
              )
            else if (filtered.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      query.isNotEmpty
                          ? 'No tiles match "$query".'
                          : 'No tiles in this filter yet.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  _gridPaddingHorizontal,
                  6,
                  _gridPaddingHorizontal,
                  bottomPadding,
                ),
                sliver: SliverGrid(
                  key: _gridSliverKey,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: _gridColumns,
                    mainAxisSpacing: _gridSpacing,
                    crossAxisSpacing: _gridSpacing,
                    childAspectRatio: 1.0,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final tile = filtered[index];
                      final selected = _selectedIds.contains(tile.id);
                      return _TileGridItem(
                        tile: tile,
                        isFavorite: _settings.isFavorite(tile.id),
                        selected: selected,
                        imageBuilder: _buildTileImage,
                        onTap: () => _selectionMode
                            ? _toggleSelection(tile)
                            : _openTilePreview(tile),
                      );
                    },
                    childCount: filtered.length,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CarouselEntry {
  final WallpaperTarget target;
  final Tile? tile;
  final CurrentWallpaper? current;

  const _CarouselEntry({
    required this.target,
    this.tile,
    this.current,
  });
}

// -----------------------------------------------------------------------------
// Sub-widgets
// -----------------------------------------------------------------------------

class _TileGridItem extends StatelessWidget {
  final Tile tile;
  final bool isFavorite;
  final bool selected;
  final Widget Function(Tile) imageBuilder;
  final VoidCallback onTap;

  const _TileGridItem({
    required this.tile,
    required this.isFavorite,
    required this.selected,
    required this.imageBuilder,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: Container(
        decoration: selected
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: scheme.primary, width: 2.5),
              )
            : null,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            fit: StackFit.expand,
            children: [
              imageBuilder(tile),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.center,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black54],
                  ),
                ),
              ),
              if (selected)
                ColoredBox(
                  color: scheme.primary.withValues(alpha: 0.25),
                ),
              Positioned(
                left: 8,
                right: 8,
                bottom: 6,
                child: Text(
                  tile.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: Colors.white),
                ),
              ),
              if (tile.isAnimated)
                Positioned(
                  top: 4,
                  left: 4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.play_arrow_rounded,
                          size: 11,
                          color: Colors.white,
                        ),
                        SizedBox(width: 1),
                        Text(
                          'GIF',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (selected)
                Positioned(
                  top: 4,
                  right: 4,
                  child: Icon(
                    Icons.check_circle,
                    size: 18,
                    color: scheme.primary,
                  ),
                )
              else if (isFavorite)
                const Positioned(
                  top: 4,
                  right: 4,
                  child: Icon(
                    Icons.favorite,
                    size: 14,
                    color: Colors.redAccent,
                    shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
                  ),
                )
              else if (tile.isCustom)
                const Positioned(
                  top: 4,
                  right: 4,
                  child: Icon(
                    Icons.photo_library,
                    size: 14,
                    color: Colors.white,
                    shadows: [
                      Shadow(color: Colors.black54, blurRadius: 4),
                    ],
                  ),
                ),
              Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: onTap,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CurrentWallpaperCard extends StatelessWidget {
  final Tile? tile;
  final String fallbackTitle;
  final CurrentWallpaper current;
  final bool liveInactive;
  final Widget Function(Tile) imageBuilder;
  final VoidCallback? onTap;

  const _CurrentWallpaperCard({
    required this.tile,
    required this.fallbackTitle,
    required this.current,
    required this.liveInactive,
    required this.imageBuilder,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = current.target == WallpaperTarget.lock
        ? 'Lock screen wallpaper'
        : 'Home screen wallpaper';
    final summary = liveInactive
        ? '${current.configSummary} (paused/replaced)'
        : current.configSummary;
    final title = tile?.name ?? fallbackTitle;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: theme.colorScheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 120,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        summary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: 120,
                child: ColoredBox(
                  color: Color(current.backgroundColor),
                  child: tile != null
                      ? imageBuilder(tile!)
                      : Center(
                          child: Icon(
                            current.isLive
                                ? Icons.motion_photos_on_outlined
                                : Icons.wallpaper_outlined,
                            size: 36,
                            color: Colors.white70,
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
}

class _PlaceholderWallpaperCard extends StatelessWidget {
  final WallpaperTarget target;
  final bool hasTiles;
  final VoidCallback? onTap;

  const _PlaceholderWallpaperCard({
    required this.target,
    required this.hasTiles,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isLock = target == WallpaperTarget.lock;

    final label = isLock ? 'Lock screen wallpaper' : 'Home screen wallpaper';
    final targetIcon = isLock ? Icons.lock_outline : Icons.wallpaper_outlined;

    final subtitle = hasTiles
        ? 'Select a tile below to preview'
        : 'Download tiles to get started';

    final previewIcon = hasTiles ? targetIcon : Icons.cloud_download_outlined;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: theme.colorScheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 120,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Not set',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: 120,
                child: ColoredBox(
                  color: theme.colorScheme.surfaceContainerHighest,
                  child: Center(
                    child: Icon(
                      previewIcon,
                      size: 40,
                      color: theme.colorScheme.onSurfaceVariant
                          .withValues(alpha: 0.6),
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
}

class _EmptyView extends StatelessWidget {
  final VoidCallback onBrowse;
  final VoidCallback onImport;

  const _EmptyView({
    required this.onBrowse,
    required this.onImport,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.grid_view_outlined,
                size: 48,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
              const SizedBox(height: 16),
              Text(
                'Your library is empty',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                'Download tiles from the archive or import an image from your device.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: onBrowse,
                  icon: const Icon(Icons.cloud_download_outlined),
                  label: const Text('Browse archive'),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: onImport,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: const Text('Import image'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorView({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48),
            const SizedBox(height: 12),
            Text(
              'Could not load tiles.\n$message',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SkeletonGrid extends StatelessWidget {
  const _SkeletonGrid();

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.surfaceContainerHighest;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(8, 8, 8, 16 + bottomInset),
      child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 1.0,
        ),
        itemCount: 12,
        itemBuilder: (_, __) => DecoratedBox(
          decoration: BoxDecoration(
            color: base.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
    );
  }
}

/// Vector renderer for the Floorpaper Tsugite mark used in the About sheet.
class _TsugiteMarkPainter extends CustomPainter {
  const _TsugiteMarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFFF3F0E8),
    );
    final sx = size.width / 1000.0;
    final sy = size.height / 1000.0;

    // Centered at 78% scale inside the 1000x1000 viewBox.
    canvas.save();
    canvas.scale(sx, sy);
    canvas.translate(500, 500);
    canvas.scale(0.78, 0.78);
    canvas.translate(-500, -500);

    final charcoal = Path()
      ..moveTo(24, 24)
      ..lineTo(976, 24)
      ..lineTo(976, 260)
      ..lineTo(760, 260)
      ..lineTo(760, 476)
      ..lineTo(524, 476)
      ..lineTo(524, 712)
      ..lineTo(288, 712)
      ..lineTo(288, 976)
      ..lineTo(24, 976)
      ..close();

    final vermilion = Path()
      ..moveTo(976, 308)
      ..lineTo(976, 976)
      ..lineTo(336, 976)
      ..lineTo(336, 760)
      ..lineTo(572, 760)
      ..lineTo(572, 524)
      ..lineTo(808, 524)
      ..lineTo(808, 308)
      ..close();

    canvas.drawPath(charcoal, Paint()..color = const Color(0xFF141514));
    canvas.drawPath(vermilion, Paint()..color = const Color(0xFFD94322));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/current_wallpaper.dart';
import '../models/tile.dart';
import '../models/wallpaper_target.dart';
import '../services/app_settings_store.dart';
import '../services/current_wallpaper_store.dart';
import '../services/download_manager.dart';
import '../services/tile_repository.dart';
import '../services/tiler.dart';
import '../services/wallpaper_service.dart';
import 'tile_preview_screen.dart';
import 'tile_store_screen.dart';

enum _TileSort { recent, nameAsc, category, liveFirst }

class TileGridScreen extends StatefulWidget {
  const TileGridScreen({super.key});

  @override
  State<TileGridScreen> createState() => _TileGridScreenState();
}

class _TileGridScreenState extends State<TileGridScreen>
    with WidgetsBindingObserver {
  final TileRepository _repository = TileRepository();
  final CurrentWallpaperStore _currentWallpaperStore = CurrentWallpaperStore();
  final WallpaperService _wallpaperService = WallpaperService();
  final DownloadManager _downloadManager = DownloadManager.instance;
  final AppSettings _settings = AppSettings.instance;

  final ScrollController _scrollController = ScrollController();
  PageController? _carouselController;

  bool _initialLoading = true;
  String? _error;

  List<Tile> _tiles = [];
  CurrentWallpaper? _homeWallpaper;
  CurrentWallpaper? _lockWallpaper;
  bool _liveServiceActive = false;

  int _lastLibraryVersion = -1;

  // Search, filter & sort state.
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _searchActive = false;
  String _searchQuery = '';
  String _selectedFilter = 'all'; // 'all' | 'favorites' | 'live' | categoryId
  _TileSort _sort = _TileSort.recent;

  // Multi-select deletion for downloaded/custom tiles.
  final Set<String> _selectedIds = {};
  bool get _selectionMode => _selectedIds.isNotEmpty;

  int _carouselIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastLibraryVersion = _downloadManager.libraryVersion;
    _downloadManager.addListener(_onDownloadManagerChanged);
    _settings.addListener(_onSettingsChanged);
    _loadInitial();
  }

  @override
  void dispose() {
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
    final tile = _findTile(current.tileId);
    if (tile == null) return;
    _openCurrentWallpaper(tile, current);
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
        _wallpaperService.isLiveWallpaperActive().catchError((_) => false),
      ]);

      if (!mounted) return;

      setState(() {
        _tiles = results[0] as List<Tile>;
        _homeWallpaper = results[1] as CurrentWallpaper?;
        _lockWallpaper = results[2] as CurrentWallpaper?;
        _liveServiceActive = results[3] as bool;
        _initialLoading = false;
      });

      _handlePendingLaunchAction();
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
        _wallpaperService.isLiveWallpaperActive().catchError((_) => false),
      ]);

      if (!mounted) return;

      setState(() {
        _tiles = results[0] as List<Tile>;
        _homeWallpaper = results[1] as CurrentWallpaper?;
        _lockWallpaper = results[2] as CurrentWallpaper?;
        _liveServiceActive = results[3] as bool;
        _selectedIds.removeWhere((id) => !_tiles.any((t) => t.id == id));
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
        _wallpaperService.isLiveWallpaperActive().catchError((_) => false),
      ]);
      if (!mounted) return;
      setState(() {
        _homeWallpaper = results[0] as CurrentWallpaper?;
        _lockWallpaper = results[1] as CurrentWallpaper?;
        _liveServiceActive = results[2] as bool;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _homeWallpaper = null;
        _lockWallpaper = null;
      });
    }
  }

  List<String> get _availableCategories {
    final cats = <String>{};
    for (final t in _tiles) {
      final c = t.category;
      if (c != null && c.isNotEmpty) cats.add(c);
    }
    final list = cats.toList()..sort();
    // Keep 'custom' and 'bundled' easy to find near the front.
    list.sort((a, b) {
      if (a == 'custom') return -1;
      if (b == 'custom') return 1;
      if (a == 'bundled') return -1;
      if (b == 'bundled') return 1;
      return a.compareTo(b);
    });
    return list;
  }

  String _prettyCategory(String raw) => raw
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .split(' ')
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');

  List<Tile> get _filteredTiles {
    Iterable<Tile> result = _tiles;

    switch (_selectedFilter) {
      case 'all':
        break;
      case 'favorites':
        result = result.where((t) => _settings.isFavorite(t.id));
      case 'live':
        result = result.where((t) => t.isAnimated);
      default:
        result = result.where((t) => t.category == _selectedFilter);
    }

    final q = _searchQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      result = result.where((t) => t.name.toLowerCase().contains(q));
    }

    final list = result.toList();
    switch (_sort) {
      case _TileSort.recent:
        break;
      case _TileSort.nameAsc:
        list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      case _TileSort.category:
        list.sort((a, b) {
          final c = (a.category ?? '').compareTo(b.category ?? '');
          return c != 0
              ? c
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
      case _TileSort.liveFirst:
        list.sort((a, b) {
          if (a.isAnimated != b.isAnimated) return a.isAnimated ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
    }
    return list;
  }

  void _toggleSearch() {
    if (_searchActive) {
      _searchController.clear();
      _searchFocus.unfocus();
      setState(() {
        _searchActive = false;
        _searchQuery = '';
      });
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
    try {
      final picked = await _wallpaperService.pickImageFromDevice();
      if (picked == null || !mounted) return;

      final file = File(picked.path);
      final bytes = await file.readAsBytes();
      final decoded = await loadTileFramesFromBytes(bytes);
      final width = decoded.first.width;
      final height = decoded.first.height;
      final frameCount = decoded.frames.length;
      final animated = frameCount > 1;
      decoded.dispose();

      final imported = await _downloadManager.repository.store.importCustomTile(
        sourceFile: file,
        name: picked.displayName,
        width: width,
        height: height,
        animated: animated,
        frameCount: frameCount,
      );

      // Clean up temporary picked copy.
      try {
        await file.delete();
      } catch (_) {}

      await _downloadManager.refreshDownloadedIds(bumpVersion: true);
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Imported "${imported.name}".')),
      );
      await _openTilePreview(imported);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not import image: $e')),
      );
    }
  }

  void _toggleSelection(Tile tile) {
    if (tile.source == TileSource.bundled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bundled starter tiles cannot be deleted.')),
      );
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      if (!_selectedIds.remove(tile.id)) {
        _selectedIds.add(tile.id);
      }
    });
  }

  Future<void> _deleteSelectedTiles() async {
    if (_selectedIds.isEmpty) return;
    final count = _selectedIds.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete $count tile${count == 1 ? '' : 's'}?'),
        content: const Text(
          'Downloaded tiles can always be re-downloaded from the store. '
          'Your active live wallpaper stays protected.',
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

    final toDelete = _selectedIds.toList();
    setState(() => _selectedIds.clear());
    await _downloadManager.deleteTiles(toDelete);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Deleted $count tile${count == 1 ? '' : 's'}.'),
        ),
      );
    }
  }

  void _showThemePicker() {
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

  Widget _buildSearchSliver() {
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
    final liveCount = _tiles.where((t) => t.isAnimated).length;
    final favCount = _tiles.where((t) => _settings.isFavorite(t.id)).length;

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
            if (liveCount > 0 || _selectedFilter == 'live')
              _filterChip('live', 'Live ($liveCount)',
                  icon: Icons.play_arrow_rounded),
            for (final c in categories)
              _filterChip(c, _prettyCategory(c)),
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
        onSelected: (_) => setState(() => _selectedFilter = id),
      ),
    );
  }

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
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const TileStoreScreen()),
    );
    if (mounted) await _refreshAll();
  }

  Future<void> _openTilePreview(Tile tile) async {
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
    if (tile.source == TileSource.downloaded) {
      return Image.file(
        File(tile.path),
        fit: BoxFit.cover,
        cacheWidth: cacheW,
        filterQuality: filterQuality,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.black26),
      );
    }
    return Image.asset(
      tile.path,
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

  List<_CarouselEntry> _buildCarouselEntries() {
    final home = _homeWallpaper;
    final homeTile = home != null ? _findTile(home.tileId) : null;

    final lock = _lockWallpaper;
    final lockTile = lock != null ? _findTile(lock.tileId) : null;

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

    if (tile != null && current != null) {
      final liveInactive = current.isLive && !_liveServiceActive;
      return _CurrentWallpaperCard(
        tile: tile,
        current: current,
        liveInactive: liveInactive,
        imageBuilder: _buildTileImage,
        onTap: () => _openCurrentWallpaper(tile, current),
      );
    }

    return _PlaceholderWallpaperCard(
      target: entry.target,
      hasTiles: _tiles.isNotEmpty,
      onTap: _tiles.isEmpty ? _openTileStore : null,
    );
  }

  Widget _buildCurrentWallpaperSliver() {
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
    return PopScope(
      canPop: !_selectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectionMode) {
          setState(() => _selectedIds.clear());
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
                        case 'sort_recent':
                          setState(() => _sort = _TileSort.recent);
                        case 'sort_name':
                          setState(() => _sort = _TileSort.nameAsc);
                        case 'sort_category':
                          setState(() => _sort = _TileSort.category);
                        case 'sort_live':
                          setState(() => _sort = _TileSort.liveFirst);
                        case 'theme':
                          _showThemePicker();
                      }
                    },
                    itemBuilder: (_) => [
                      CheckedPopupMenuItem(
                        value: 'sort_recent',
                        checked: _sort == _TileSort.recent,
                        child: const Text('Sort: Default'),
                      ),
                      CheckedPopupMenuItem(
                        value: 'sort_name',
                        checked: _sort == _TileSort.nameAsc,
                        child: const Text('Sort: Name (A–Z)'),
                      ),
                      CheckedPopupMenuItem(
                        value: 'sort_category',
                        checked: _sort == _TileSort.category,
                        child: const Text('Sort: Category'),
                      ),
                      CheckedPopupMenuItem(
                        value: 'sort_live',
                        checked: _sort == _TileSort.liveFirst,
                        child: const Text('Sort: Live first'),
                      ),
                      const PopupMenuDivider(),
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
                    ],
                  ),
                ],
              ),
        body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_initialLoading) return const _SkeletonGrid();

    if (_error != null) {
      return _ErrorView(message: _error!, onRetry: _loadInitial);
    }

    final filtered = _filteredTiles;
    final query = _searchQuery.trim();

    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final bottomPadding = 16.0 + bottomInset;

    return RefreshIndicator(
      onRefresh: _refreshAll,
      child: CustomScrollView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          _buildSearchSliver(),
          _buildCurrentWallpaperSliver(),
          _buildFilterSliver(),
          if (_tiles.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _EmptyView(onBrowse: _openTileStore),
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
              padding: EdgeInsets.fromLTRB(8, 6, 8, bottomPadding),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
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
                      onLongPress: () => _toggleSelection(tile),
                    );
                  },
                  childCount: filtered.length,
                ),
              ),
            ),
        ],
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
  final VoidCallback onLongPress;

  const _TileGridItem({
    required this.tile,
    required this.isFavorite,
    required this.selected,
    required this.imageBuilder,
    required this.onTap,
    required this.onLongPress,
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
                          'LIVE',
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
              else if (tile.source == TileSource.downloaded)
                Positioned(
                  top: 4,
                  right: 4,
                  child: Icon(
                    tile.isCustom ? Icons.photo_library : Icons.cloud_done,
                    size: 14,
                    color: Colors.white,
                    shadows: const [
                      Shadow(color: Colors.black54, blurRadius: 4),
                    ],
                  ),
                ),
              Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: onTap,
                  onLongPress: onLongPress,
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
  final Tile tile;
  final CurrentWallpaper current;
  final bool liveInactive;
  final Widget Function(Tile) imageBuilder;
  final VoidCallback onTap;

  const _CurrentWallpaperCard({
    required this.tile,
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
                        tile.name,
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
                  child: imageBuilder(tile),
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
  const _EmptyView({required this.onBrowse});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.grid_view_outlined,
              size: 56,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text('No tiles yet', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Download a pack to get started.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onBrowse,
              icon: const Icon(Icons.cloud_download_outlined),
              label: const Text('Browse tiles'),
            ),
          ],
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

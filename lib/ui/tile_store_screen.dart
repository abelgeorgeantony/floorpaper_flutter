import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/remote_catalog.dart';
import '../services/download_manager.dart';
import 'tile_preview_screen.dart';

class TileStoreScreen extends StatefulWidget {
  const TileStoreScreen({super.key});

  @override
  State<TileStoreScreen> createState() => _TileStoreScreenState();
}

class _TileStoreScreenState extends State<TileStoreScreen> {
  final DownloadManager _manager = DownloadManager.instance;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  late Future<RemoteCatalog> _catalogFuture = _loadCatalog();
  String? _selectedCategory;
  String _query = '';

  final Set<String> _reportedTasks = {};

  @override
  void initState() {
    super.initState();
    _manager.addListener(_onManagerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onManagerChanged());
  }

  @override
  void dispose() {
    _manager.removeListener(_onManagerChanged);
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onManagerChanged() {
    if (!mounted) return;

    setState(() {});

    // Collect all newly finished tasks and coalesce into a single snackbar
    // so multiple background downloads never flood the user with 20 toasts.
    final finishedKeys = <String>[];
    final messages = <String>[];
    var successCount = 0;
    var failedCount = 0;

    for (final task in _manager.tasks.values.toList()) {
      if (task.isActive) continue;
      if (_reportedTasks.contains(task.key)) continue;
      _reportedTasks.add(task.key);
      finishedKeys.add(task.key);

      if (task.status == DownloadStatus.cancelled) continue;
      if (task.status == DownloadStatus.success) {
        successCount++;
        if (task.message != null) messages.add(task.message!);
      } else if (task.status == DownloadStatus.failed) {
        failedCount++;
        if (task.message != null) messages.add(task.message!);
      }
    }

    if (finishedKeys.isEmpty) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final key in finishedKeys) {
        _reportedTasks.remove(key);
        _manager.clearTask(key);
      }

      if (messages.length == 1) {
        _toast(messages.first);
      } else if (successCount > 0 || failedCount > 0) {
        final summary = <String>[
          if (successCount > 0) '$successCount download(s) finished',
          if (failedCount > 0) '$failedCount failed',
        ].join(', ');
        _toast('$summary.');
      }
    });
  }

  Future<RemoteCatalog> _loadCatalog({bool forceRefresh = false}) async {
    final catalog =
        await _manager.repository.fetchCatalog(forceRefresh: forceRefresh);
    await _manager.refreshDownloadedIds();
    return catalog;
  }

  void _refresh() {
    _searchFocus.unfocus();
    _searchController.clear();
    setState(() {
      _selectedCategory = null;
      _query = '';
      _catalogFuture = _loadCatalog(forceRefresh: true);
    });
  }

  Future<void> _pullRefresh() async {
    _searchFocus.unfocus();
    final future = _loadCatalog(forceRefresh: true);
    setState(() => _catalogFuture = future);
    try {
      await future;
    } catch (_) {
      // Handled by FutureBuilder error state.
    }
  }

  void _toast(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  void _download(RemoteCatalog catalog, RemoteTile tile) {
    _manager.downloadTile(catalog, tile);
  }

  void _downloadPack(RemoteCatalog catalog, RemoteCategory category) {
    _manager.downloadPack(catalog, category);
  }

  Future<void> _deleteTile(RemoteTile tile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${tile.name}?'),
        content: const Text(
          'Delete this downloaded tile from your device? You can re-download it anytime.',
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
    await _manager.deleteTile(tile.id);
    if (mounted) _toast('Removed ${tile.name}.');
  }

  Future<void> _deletePack(RemoteCategory category, int downloadedCount) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${category.name} pack?'),
        content: Text(
          'Delete $downloadedCount downloaded tile(s) in ${category.name} from your device?',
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
    final removed = await _manager.deleteCategory(category.id);
    if (mounted && removed > 0) {
      _toast('Removed $removed tile(s) from ${category.name}.');
    }
  }

  void _previewRemoteTile(RemoteCatalog catalog, RemoteTile tile) {
    _searchFocus.unfocus();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TilePreviewScreen(
          remoteCatalog: catalog,
          remoteTile: tile,
        ),
      ),
    );
  }

  String _formatSize(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  List<RemoteTile> _filterTiles(RemoteCatalog catalog) {
    final selected = _selectedCategory;
    final base = selected == null ? catalog.tiles : catalog.tilesIn(selected);
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return base;
    return base.where((t) => t.name.toLowerCase().contains(q)).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Download tiles'),
        actions: [
          IconButton(
            tooltip: 'Refresh catalog',
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
          ),
        ],
      ),
      body: FutureBuilder<RemoteCatalog>(
        future: _catalogFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.cloud_off, size: 48),
                    const SizedBox(height: 12),
                    Text('${snapshot.error}', textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _refresh,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            );
          }
          return _buildCatalog(snapshot.data!);
        },
      ),
    );
  }

  Widget _buildCatalog(RemoteCatalog catalog) {
    final selected = _selectedCategory;
    final tiles = _filterTiles(catalog);
    final category = selected == null ? null : catalog.categoryById(selected);

    final bottomPadding = 16.0 + MediaQuery.viewPaddingOf(context).bottom;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            controller: _searchController,
            focusNode: _searchFocus,
            textInputAction: TextInputAction.search,
            onTapOutside: (_) => _searchFocus.unfocus(),
            onSubmitted: (_) => _searchFocus.unfocus(),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'Search ${catalog.tiles.length} tiles',
              suffixIcon: _query.isNotEmpty
                  ? IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                        _searchFocus.requestFocus();
                      },
                    )
                  : null,
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        if (catalog.categories.isNotEmpty)
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    label: Text('All (${catalog.tiles.length})'),
                    selected: selected == null,
                    onSelected: (_) {
                      _searchFocus.unfocus();
                      setState(() => _selectedCategory = null);
                    },
                  ),
                ),
                for (final c in catalog.categories)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      // Uses precomputed c.count instead of scanning all tiles on rebuild.
                      label: Text('${c.name} (${c.count})'),
                      selected: selected == c.id,
                      onSelected: (_) {
                        _searchFocus.unfocus();
                        setState(() => _selectedCategory = c.id);
                      },
                    ),
                  ),
              ],
            ),
          ),
        if (category != null) _packBar(catalog, category),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _pullRefresh,
            child: tiles.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(24, 48, 24, bottomPadding),
                    children: [
                      Center(
                        child: Text(
                          _query.isNotEmpty
                              ? 'No tiles match "${_query.trim()}".'
                              : 'No tiles in this category.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                  )
                : GridView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(8, 8, 8, bottomPadding),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      childAspectRatio: 0.62,
                    ),
                    itemCount: tiles.length,
                    itemBuilder: (context, index) =>
                        _tileCard(catalog, tiles[index]),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _packBar(RemoteCatalog catalog, RemoteCategory category) {
    final pack = category.pack;
    if (pack == null) return const SizedBox.shrink();

    final tiles = catalog.tilesIn(category.id);
    final downloaded =
        tiles.where((t) => _manager.isDownloaded(t.id)).length;
    final missing = tiles.length - downloaded;
    final key = 'pack:${category.id}';
    final task = _manager.taskFor(key);

    final Widget action;
    if (task != null && task.isActive) {
      action = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              value: task.progress > 0 ? task.progress : null,
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Cancel download',
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => _manager.cancelTask(key),
          ),
        ],
      );
    } else if (missing == 0) {
      action = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.check_circle_outline, color: Colors.green),
          const SizedBox(width: 4),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Remove pack',
            icon: const Icon(Icons.delete_outline, size: 20),
            onPressed: () => _deletePack(category, downloaded),
          ),
        ],
      );
    } else {
      action = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (downloaded > 0)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Remove downloaded in ${category.name}',
              icon: const Icon(Icons.delete_outline, size: 20),
              onPressed: () => _deletePack(category, downloaded),
            ),
          FilledButton.tonalIcon(
            onPressed: () => _downloadPack(catalog, category),
            icon: const Icon(Icons.download),
            label: const Text('Download all'),
          ),
        ],
      );
    }

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${category.name} pack',
                      style: Theme.of(context).textTheme.titleSmall),
                  Text(
                    '${category.count} tiles · ${_formatSize(pack.sizeBytes)}'
                    '${downloaded > 0 ? ' · $downloaded saved' : ''}',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
            ),
            action,
          ],
        ),
      ),
    );
  }

  Widget _tileCard(RemoteCatalog catalog, RemoteTile tile) {
    final thumbnail = catalog.thumbnailUrl(tile);

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: InkWell(
              onTap: () => _previewRemoteTile(catalog, tile),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  thumbnail == null
                      ? Container(
                          color: Colors.white10,
                          child: const Icon(Icons.image_outlined),
                        )
                      : CachedNetworkImage(
                          imageUrl: thumbnail.toString(),
                          fit: BoxFit.cover,
                          memCacheWidth: 300,
                          placeholder: (_, __) =>
                              Container(color: Colors.white10),
                          errorWidget: (_, __, ___) => Container(
                            color: Colors.white10,
                            child: const Icon(Icons.broken_image_outlined),
                          ),
                        ),
                  if (tile.animated)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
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
                              size: 12,
                              color: Colors.white,
                            ),
                            SizedBox(width: 2),
                            Text(
                              'LIVE',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tile.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                Text(
                  _formatSize(tile.sizeBytes),
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: _buildAction(catalog, tile),
          ),
        ],
      ),
    );
  }

  Widget _buildAction(RemoteCatalog catalog, RemoteTile tile) {
    final task = _manager.taskFor(tile.id);

    if (task != null && task.isActive) {
      return SizedBox(
        height: 36,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                value: task.progress > 0 ? task.progress : null,
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
              tooltip: 'Cancel',
              icon: const Icon(Icons.close, size: 16),
              onPressed: () => _manager.cancelTask(tile.id),
            ),
          ],
        ),
      );
    }

    if (_manager.isDownloaded(tile.id)) {
      return SizedBox(
        height: 36,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Icon(Icons.check_circle_outline,
                size: 18, color: Colors.green),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Delete download',
              icon: const Icon(Icons.delete_outline, size: 18),
              onPressed: () => _deleteTile(tile),
            ),
          ],
        ),
      );
    }

    return SizedBox(
      height: 36,
      child: OutlinedButton(
        onPressed: () => _download(catalog, tile),
        child: const Icon(Icons.download, size: 18),
      ),
    );
  }
}

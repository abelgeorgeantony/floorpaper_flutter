import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../models/remote_catalog.dart';
import 'app_settings_store.dart';
import 'remote_tile_repository.dart';

enum DownloadStatus { queued, running, success, failed, cancelled }

class DownloadTask {
  final String key;
  final String label;
  final CancelToken cancelToken;
  double progress;
  DownloadStatus status;
  String? message;

  DownloadTask({
    required this.key,
    required this.label,
    CancelToken? cancelToken,
    this.progress = 0,
    this.status = DownloadStatus.queued,
    this.message,
  }) : cancelToken = cancelToken ?? CancelToken();

  bool get isActive =>
      status == DownloadStatus.queued || status == DownloadStatus.running;
}

/// Application-wide, persistent download manager with bounded concurrency,
/// cancellation, and library-change notifications for the home screen.
class DownloadManager extends ChangeNotifier {
  DownloadManager._();
  static final DownloadManager instance = DownloadManager._();

  static const int _maxConcurrentTiles = 3;

  final RemoteTileRepository _repository = RemoteTileRepository();
  final Map<String, DownloadTask> _tasks = {};
  final Queue<Future<void> Function()> _tileQueue = Queue();
  final Queue<Future<void> Function()> _packQueue = Queue();

  int _activeTileDownloads = 0;
  bool _packDownloadActive = false;

  Set<String> _downloadedIds = {};
  int _libraryVersion = 0;
  bool _disposed = false;

  RemoteTileRepository get repository => _repository;
  Map<String, DownloadTask> get tasks => Map.unmodifiable(_tasks);
  Set<String> get downloadedIds => Set.unmodifiable(_downloadedIds);

  /// Incremented whenever the local downloaded/custom library changes (tile or
  /// pack added, imported, or deleted). Home screen observes this to reload
  /// automatically when background downloads land.
  int get libraryVersion => _libraryVersion;

  DownloadTask? taskFor(String key) => _tasks[key];

  bool isDownloading(String key) => _tasks[key]?.isActive ?? false;

  bool isDownloaded(String tileId) => _downloadedIds.contains(tileId);

  void bumpLibraryVersion() {
    _libraryVersion++;
    _notify();
  }

  Future<void> refreshDownloadedIds({bool bumpVersion = false}) async {
    _downloadedIds = await _repository.store.downloadedIds();
    if (bumpVersion) _libraryVersion++;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> downloadTile(RemoteCatalog catalog, RemoteTile tile) {
    if (isDownloading(tile.id)) return Future.value();
    final task = DownloadTask(key: tile.id, label: tile.name);
    _tasks[tile.id] = task;
    _notify();

    _tileQueue.add(() => _runTileDownload(catalog, tile, task));
    _pumpTileQueue();
    return Future.value();
  }

  void _pumpTileQueue() {
    while (_activeTileDownloads < _maxConcurrentTiles && _tileQueue.isNotEmpty) {
      final job = _tileQueue.removeFirst();
      _activeTileDownloads++;
      job().whenComplete(() {
        _activeTileDownloads--;
        _pumpTileQueue();
      });
    }
  }

  Future<void> _runTileDownload(
    RemoteCatalog catalog,
    RemoteTile tile,
    DownloadTask task,
  ) async {
    if (task.cancelToken.isCancelled) {
      task.status = DownloadStatus.cancelled;
      _notify();
      return;
    }
    task.status = DownloadStatus.running;
    _notify();

    try {
      await _repository.downloadTile(
        catalog,
        tile,
        onProgress: (p) => _updateProgress(tile.id, p),
        cancelToken: task.cancelToken,
      );
      task.status = DownloadStatus.success;
      task.progress = 1;
      task.message = '${tile.name} downloaded.';
      await refreshDownloadedIds(bumpVersion: true);
    } on DownloadCancelledException {
      task.status = DownloadStatus.cancelled;
      task.message = null;
    } catch (e) {
      task.status = DownloadStatus.failed;
      task.message = 'Could not download ${tile.name}: $e';
    }
    _notify();
  }

  Future<void> downloadPack(RemoteCatalog catalog, RemoteCategory category) {
    final key = 'pack:${category.id}';
    if (isDownloading(key)) return Future.value();
    final task = DownloadTask(key: key, label: category.name);
    _tasks[key] = task;
    _notify();

    _packQueue.add(() => _runPackDownload(catalog, category, key, task));
    _pumpPackQueue();
    return Future.value();
  }

  void _pumpPackQueue() {
    if (_packDownloadActive || _packQueue.isEmpty) return;
    final job = _packQueue.removeFirst();
    _packDownloadActive = true;
    job().whenComplete(() {
      _packDownloadActive = false;
      _pumpPackQueue();
    });
  }

  Future<void> _runPackDownload(
    RemoteCatalog catalog,
    RemoteCategory category,
    String key,
    DownloadTask task,
  ) async {
    if (task.cancelToken.isCancelled) {
      task.status = DownloadStatus.cancelled;
      _notify();
      return;
    }
    task.status = DownloadStatus.running;
    _notify();

    try {
      final result = await _repository.downloadPack(
        catalog,
        category,
        onProgress: (p) => _updateProgress(key, p),
        cancelToken: task.cancelToken,
      );
      task.status = DownloadStatus.success;
      task.progress = 1;
      if (result.failed.isEmpty) {
        task.message = '${result.saved} tiles added from ${category.name}.';
      } else if (result.saved == 0) {
        task.message =
            'Download failed for ${result.failed.length} tiles. Try again.';
      } else {
        task.message = '${result.saved} added, ${result.failed.length} failed.';
      }
      await refreshDownloadedIds(bumpVersion: true);
    } on DownloadCancelledException {
      task.status = DownloadStatus.cancelled;
      task.message = null;
    } catch (e) {
      task.status = DownloadStatus.failed;
      task.message = 'Could not download ${category.name}: $e';
    }
    _notify();
  }

  void cancelTask(String key) {
    final task = _tasks[key];
    if (task == null || !task.isActive) return;
    task.cancelToken.cancel();
    task.status = DownloadStatus.cancelled;
    task.message = null;
    _notify();
  }

  Future<bool> renameTile(String id, String newName) async {
    final ok = await _repository.store.renameTile(id, newName);
    if (ok) bumpLibraryVersion();
    return ok;
  }

  Future<void> deleteTile(String id) => deleteTiles([id]);

  Future<void> deleteTiles(Iterable<String> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    await _repository.store.deleteMany(list);
    await AppSettings.instance.removeFavorites(list);
    await refreshDownloadedIds(bumpVersion: true);
  }

  Future<int> deleteCategory(String category) async {
    final tiles = await _repository.store.loadTiles();
    final ids = tiles
        .where((t) => t.category == category)
        .map((t) => t.id)
        .toList();
    final removed = await _repository.store.deleteCategory(category);
    if (ids.isNotEmpty) {
      await AppSettings.instance.removeFavorites(ids);
    }
    if (removed > 0) {
      await refreshDownloadedIds(bumpVersion: true);
    }
    return removed;
  }

  void _updateProgress(String key, double progress) {
    final task = _tasks[key];
    if (task == null || task.status != DownloadStatus.running) return;
    if (progress >= 1 || progress - task.progress >= 0.02 || progress == 0) {
      task.progress = progress;
      _notify();
    }
  }

  void clearTask(String key) {
    if (_tasks.remove(key) != null) _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _repository.dispose();
    super.dispose();
  }
}

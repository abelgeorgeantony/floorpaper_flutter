import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../models/remote_catalog.dart';
import '../models/tile.dart';

/// Files live in `<app support>/remote_tiles/files/` and are listed in
/// `<app support>/remote_tiles/downloaded_manifest.json`.
class DownloadedTileStore {
  DownloadedTileStore({Future<Directory> Function()? supportDirProvider})
      : _supportDirProvider =
            supportDirProvider ?? getApplicationSupportDirectory;

  static const String _manifestName = 'downloaded_manifest.json';

  final Future<Directory> Function() _supportDirProvider;

  // Every read-modify-write of the manifest goes through this one queue, so
  // two downloads finishing at the same time can't overwrite each other.
  static Future<void> _queue = Future.value();

  static Future<T> _exclusive<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<Directory> _filesDir() async {
    final support = await _supportDirProvider();
    final dir = Directory('${support.path}/remote_tiles/files');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<String> filesDirPath() async => (await _filesDir()).path;

  Future<File> _manifestFile() async {
    final support = await _supportDirProvider();
    return File('${support.path}/remote_tiles/$_manifestName');
  }

  Future<List<Map<String, dynamic>>> _readManifest() async {
    final file = await _manifestFile();
    if (!await file.exists()) return [];
    try {
      final decoded = jsonDecode(await file.readAsString());
      final list =
          (decoded as Map<String, dynamic>)['tiles'] as List<dynamic>? ?? [];
      return list.cast<Map<String, dynamic>>();
    } catch (_) {
      return []; // corrupt manifest: start fresh instead of crashing
    }
  }

  // Write to a temp file, then rename, so a crash can't leave half a manifest.
  Future<void> _writeManifest(List<Map<String, dynamic>> entries) async {
    final file = await _manifestFile();
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode({'schemaVersion': 1, 'tiles': entries}),
      flush: true,
    );
    await tmp.rename(file.path);
  }

  Tile _tileFromEntry(Map<String, dynamic> entry, String filesPath) {
    final fileName = entry['file'] as String;
    final frameCount = (entry['frameCount'] as num?)?.toInt() ?? 1;
    final isAnimated = (entry['animated'] as bool?) ??
        (frameCount > 1 || fileName.toLowerCase().endsWith('.gif'));
    return Tile(
      id: entry['id'] as String,
      name: entry['name'] as String? ?? entry['id'] as String,
      path: '$filesPath/$fileName',
      width: entry['width'] as int? ?? 0,
      height: entry['height'] as int? ?? 0,
      category: entry['category'] as String?,
      animated: isAnimated,
      frameCount: frameCount,
      downloadedAt: DateTime.tryParse(entry['downloadedAt'] as String? ?? ''),
    );
  }

  /// Loads all locally downloaded / imported tiles.
  ///
  /// Reads the files directory in one `list()` pass instead of issuing N
  /// sequential `File.exists()` syscalls.
  Future<List<Tile>> loadTiles() async {
    final entries = await _readManifest();
    if (entries.isEmpty) return const [];
    final dir = await _filesDir();
    final filesPath = dir.path;

    final existingNames = <String>{};
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) {
        final sep = entity.path.lastIndexOf(Platform.pathSeparator);
        existingNames.add(sep == -1 ? entity.path : entity.path.substring(sep + 1));
      }
    }

    final tiles = <Tile>[];
    for (final entry in entries) {
      final fileName = entry['file'] as String?;
      if (fileName == null || !existingNames.contains(fileName)) continue;
      tiles.add(_tileFromEntry(entry, filesPath));
    }
    return tiles;
  }

  Future<Set<String>> downloadedIds() async {
    final tiles = await loadTiles();
    return tiles.map((t) => t.id).toSet();
  }

  String fileNameFor(RemoteTile tile) {
    final safeId = tile.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final dot = tile.file.lastIndexOf('.');
    final ext = dot == -1 ? '.png' : tile.file.substring(dot).toLowerCase();
    return '$safeId$ext';
  }

  Map<String, dynamic> _manifestEntryFor(
    RemoteTile tile,
    String fileName,
    String timestamp,
  ) =>
      {
        'id': tile.id,
        'name': tile.name,
        'file': fileName,
        'width': tile.width,
        'height': tile.height,
        'category': tile.category,
        if (tile.animated) 'animated': true,
        if (tile.frameCount > 1) 'frameCount': tile.frameCount,
        'downloadedAt': timestamp,
      };

  /// Saves any number of in-memory tiles and updates the manifest once.
  ///
  /// Uses bounded parallel writes without per-file `fsync` and O(1) map upsert
  /// so large batches remain fast and never stall the UI isolate.
  Future<void> saveTiles(List<(RemoteTile, Uint8List)> items) {
    return _exclusive(() async {
      final filesDir = await _filesDir();
      final entries = await _readManifest();
      final byId = <String, Map<String, dynamic>>{
        for (final e in entries) e['id'] as String: e,
      };

      final now = DateTime.now().toUtc().toIso8601String();
      const batchSize = 16;

      for (var i = 0; i < items.length; i += batchSize) {
        final end = (i + batchSize < items.length) ? i + batchSize : items.length;
        final slice = items.sublist(i, end);
        await Future.wait([
          for (final (tile, bytes) in slice)
            File('${filesDir.path}/${fileNameFor(tile)}')
                .writeAsBytes(bytes, flush: false),
        ]);
        for (final (tile, _) in slice) {
          byId[tile.id] = _manifestEntryFor(tile, fileNameFor(tile), now);
        }
      }
      await _writeManifest(byId.values.toList());
    });
  }

  /// Records tiles whose files were already extracted directly into
  /// [filesDirPath] by a streaming background isolate.
  Future<void> savePreExtractedTiles(List<RemoteTile> tiles) {
    if (tiles.isEmpty) return Future.value();
    return _exclusive(() async {
      final entries = await _readManifest();
      final byId = <String, Map<String, dynamic>>{
        for (final e in entries) e['id'] as String: e,
      };
      final now = DateTime.now().toUtc().toIso8601String();
      for (final tile in tiles) {
        byId[tile.id] = _manifestEntryFor(tile, fileNameFor(tile), now);
      }
      await _writeManifest(byId.values.toList());
    });
  }

  /// Imports a user-selected image/GIF file into the local tile library under
  /// category `custom`.
  Future<Tile> importCustomTile({
    required File sourceFile,
    required String name,
    required int width,
    required int height,
    required bool animated,
    required int frameCount,
  }) {
    return _exclusive(() async {
      final filesDir = await _filesDir();
      final entries = await _readManifest();

      final slug = name
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      final base = slug.isEmpty ? 'tile' : slug;
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final id = 'custom__${base}_$stamp';

      final dot = sourceFile.path.lastIndexOf('.');
      final rawExt = dot == -1 ? '.png' : sourceFile.path.substring(dot).toLowerCase();
      final ext = const {'.png', '.jpg', '.jpeg', '.webp', '.gif'}.contains(rawExt)
          ? rawExt
          : (animated ? '.gif' : '.png');
      final fileName = '$id$ext';
      final dest = File('${filesDir.path}/$fileName');
      await sourceFile.copy(dest.path);

      final prettyName = name.trim().isEmpty ? 'Custom Tile' : name.trim();
      final entry = <String, dynamic>{
        'id': id,
        'name': prettyName,
        'file': fileName,
        'width': width,
        'height': height,
        'category': 'custom',
        if (animated) 'animated': true,
        if (frameCount > 1) 'frameCount': frameCount,
        'downloadedAt': DateTime.now().toUtc().toIso8601String(),
      };
      entries.add(entry);
      await _writeManifest(entries);
      return _tileFromEntry(entry, filesDir.path);
    });
  }

  /// Updates the display name of a downloaded or custom tile in the manifest.
  Future<bool> renameTile(String id, String newName) {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return Future.value(false);
    return _exclusive(() async {
      final entries = await _readManifest();
      var updated = false;
      for (final entry in entries) {
        if (entry['id'] == id) {
          entry['name'] = trimmed;
          updated = true;
          break;
        }
      }
      if (updated) {
        await _writeManifest(entries);
      }
      return updated;
    });
  }

  Future<void> delete(String id) => deleteMany([id]);

  Future<void> deleteMany(Iterable<String> ids) {
    final targetIds = ids.toSet();
    if (targetIds.isEmpty) return Future.value();
    return _exclusive(() async {
      final entries = await _readManifest();
      final filesPath = (await _filesDir()).path;
      final kept = <Map<String, dynamic>>[];

      for (final entry in entries) {
        if (targetIds.contains(entry['id'])) {
          final file = File('$filesPath/${entry['file']}');
          if (await file.exists()) {
            try {
              await file.delete();
            } catch (_) {}
          }
        } else {
          kept.add(entry);
        }
      }
      await _writeManifest(kept);
    });
  }

  Future<int> deleteCategory(String category) {
    return _exclusive(() async {
      final entries = await _readManifest();
      final filesPath = (await _filesDir()).path;
      final kept = <Map<String, dynamic>>[];
      var removed = 0;

      for (final entry in entries) {
        if (entry['category'] == category) {
          final file = File('$filesPath/${entry['file']}');
          if (await file.exists()) {
            try {
              await file.delete();
            } catch (_) {}
          }
          removed++;
        } else {
          kept.add(entry);
        }
      }
      if (removed > 0) {
        await _writeManifest(kept);
      }
      return removed;
    });
  }
}

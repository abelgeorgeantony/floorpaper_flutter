import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/current_wallpaper.dart';
import '../models/tile.dart';
import '../models/wallpaper_target.dart';

class CurrentWallpaperStore {
  CurrentWallpaperStore({Future<Directory> Function()? supportDirProvider})
      : _supportDirProvider =
            supportDirProvider ?? getApplicationSupportDirectory;

  static const String _legacyFileName = 'current_wallpaper.json';

  final Future<Directory> Function() _supportDirProvider;

  Future<File> _fileFor(WallpaperTarget target) async {
    final support = await _supportDirProvider();
    return File(
      '${support.path}/current_wallpaper_${target.platformName}.json',
    );
  }

  Future<File> _legacyFile() async {
    final support = await _supportDirProvider();
    return File('${support.path}/$_legacyFileName');
  }

  /// Copies the tile source file into a dedicated per-target snapshot so the
  /// Home/Lock carousel card and editor remain intact if the user later
  /// deletes the tile from their library.
  Future<String?> saveTileSnapshot({
    required WallpaperTarget target,
    required Tile tile,
  }) async {
    try {
      final support = await _supportDirProvider();
      final dir = Directory('${support.path}/wallpaper_snapshots');
      if (!await dir.exists()) await dir.create(recursive: true);

      final dot = tile.path.lastIndexOf('.');
      final ext = dot == -1 ? '.png' : tile.path.substring(dot).toLowerCase();
      final prefix = '${target.platformName}_snapshot';
      final dest = File('${dir.path}/$prefix$ext');

      // Remove stale snapshot for the same target if extension changed.
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          final name = entity.path.split(Platform.pathSeparator).last;
          if (name.startsWith(prefix) && entity.path != dest.path) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }

      final src = File(tile.path);
      if (!await src.exists()) return null;
      await src.copy(dest.path);
      return dest.path;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(CurrentWallpaper wallpaper) async {
    final file = await _fileFor(wallpaper.target);

    await file.parent.create(recursive: true);

    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode(wallpaper.toJson()),
      flush: true,
    );

    await tmp.rename(file.path);
  }

  Future<void> clearFor(WallpaperTarget target) async {
    try {
      final file = await _fileFor(target);
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Best-effort cleanup.
    }
  }

  Future<CurrentWallpaper?> loadFor(WallpaperTarget target) async {
    try {
      final file = await _fileFor(target);
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        return CurrentWallpaper.fromJson(decoded as Map<String, dynamic>);
      }

      // Legacy single-file record (pre home/lock split). Surfaced for the
      // target it was actually applied to — or for both, if it was applied
      // to both — so upgrading users keep seeing their wallpaper.
      final legacy = await _legacyFile();
      if (!await legacy.exists()) return null;

      final decoded = jsonDecode(await legacy.readAsString());
      final record =
          CurrentWallpaper.fromJson(decoded as Map<String, dynamic>);

      if (record.target == target || record.target == WallpaperTarget.both) {
        return record;
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}

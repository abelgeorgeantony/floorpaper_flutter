import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../models/tile_sort.dart';

/// App-wide user preferences persisted to `<app support>/app_settings.json`.
///
/// Stores the chosen [ThemeMode], home grid [TileSort], favorite tile IDs,
/// and recent color picker swatches.
class AppSettings extends ChangeNotifier {
  AppSettings._({Future<Directory> Function()? supportDirProvider})
      : _supportDirProvider =
            supportDirProvider ?? getApplicationSupportDirectory;

  static final AppSettings instance = AppSettings._();

  @visibleForTesting
  factory AppSettings.forTesting({
    required Future<Directory> Function() supportDirProvider,
  }) =>
      AppSettings._(supportDirProvider: supportDirProvider);

  static const int maxRecentColors = 8;

  final Future<Directory> Function() _supportDirProvider;

  ThemeMode _themeMode = ThemeMode.dark;
  TileSort _tileSort = TileSort.recent;
  final Set<String> _favorites = <String>{};
  final List<int> _recentColors = <int>[];
  bool _loaded = false;

  ThemeMode get themeMode => _themeMode;
  TileSort get tileSort => _tileSort;
  Set<String> get favorites => Set.unmodifiable(_favorites);
  List<Color> get recentColors =>
      List.unmodifiable(_recentColors.map(Color.new));

  bool isFavorite(String tileId) => _favorites.contains(tileId);

  Future<File> _file() async {
    final support = await _supportDirProvider();
    return File('${support.path}/app_settings.json');
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final decoded = jsonDecode(await f.readAsString());
      if (decoded is! Map<String, dynamic>) return;
      final modeName = decoded['themeMode'] as String?;
      _themeMode = ThemeMode.values.firstWhere(
        (m) => m.name == modeName,
        orElse: () => ThemeMode.dark,
      );
      _tileSort = TileSort.fromName(decoded['tileSort'] as String?);
      final favs = decoded['favorites'];
      if (favs is List) {
        _favorites
          ..clear()
          ..addAll(favs.whereType<String>());
      }
      final recents = decoded['recentColors'];
      if (recents is List) {
        _recentColors
          ..clear()
          ..addAll(
            recents
                .whereType<num>()
                .map((n) => n.toInt())
                .take(maxRecentColors),
          );
      }
      notifyListeners();
    } catch (_) {
      // Corrupt or unreadable settings fall back to defaults.
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    await _save();
  }

  Future<void> setTileSort(TileSort sort) async {
    if (_tileSort == sort) return;
    _tileSort = sort;
    notifyListeners();
    await _save();
  }

  Future<void> toggleFavorite(String tileId) async {
    if (!_favorites.remove(tileId)) {
      _favorites.add(tileId);
    }
    notifyListeners();
    await _save();
  }

  Future<void> removeFavorites(Iterable<String> tileIds) async {
    var changed = false;
    for (final id in tileIds) {
      if (_favorites.remove(id)) changed = true;
    }
    if (!changed) return;
    notifyListeners();
    await _save();
  }

  Future<void> addRecentColor(Color color) async {
    final argb = color.toARGB32();
    _recentColors.remove(argb);
    _recentColors.insert(0, argb);
    if (_recentColors.length > maxRecentColors) {
      _recentColors.removeRange(maxRecentColors, _recentColors.length);
    }
    notifyListeners();
    await _save();
  }

  Future<void> _save() async {
    try {
      final f = await _file();
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(
        jsonEncode({
          'themeMode': _themeMode.name,
          'tileSort': _tileSort.name,
          'favorites': _favorites.toList()..sort(),
          'recentColors': _recentColors,
        }),
        flush: true,
      );
      await tmp.rename(f.path);
    } catch (_) {
      // Best-effort persistence.
    }
  }
}

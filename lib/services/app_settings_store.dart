import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

/// App-wide user preferences persisted to `<app support>/app_settings.json`.
///
/// Stores the chosen [ThemeMode] (dark / light / system) and favorite tile IDs.
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  ThemeMode _themeMode = ThemeMode.dark;
  final Set<String> _favorites = <String>{};
  bool _loaded = false;

  ThemeMode get themeMode => _themeMode;
  Set<String> get favorites => Set.unmodifiable(_favorites);

  bool isFavorite(String tileId) => _favorites.contains(tileId);

  Future<File> _file() async {
    final support = await getApplicationSupportDirectory();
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
      final favs = decoded['favorites'];
      if (favs is List) {
        _favorites
          ..clear()
          ..addAll(favs.whereType<String>());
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

  Future<void> _save() async {
    try {
      final f = await _file();
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(
        jsonEncode({
          'themeMode': _themeMode.name,
          'favorites': _favorites.toList()..sort(),
        }),
        flush: true,
      );
      await tmp.rename(f.path);
    } catch (_) {
      // Best-effort persistence.
    }
  }
}

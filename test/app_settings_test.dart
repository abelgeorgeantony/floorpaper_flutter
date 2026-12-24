import 'dart:io';

import 'package:floorpaper/models/tile_sort.dart';
import 'package:floorpaper/services/app_settings_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppSettings persistence', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('floorpaper_settings_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('persists themeMode, tileSort, favorites, and recentColors', () async {
      final settings = AppSettings.forTesting(
        supportDirProvider: () async => tempDir,
      );
      await settings.load();

      await settings.setThemeMode(ThemeMode.light);
      await settings.setTileSort(TileSort.animatedFirst);
      await settings.toggleFavorite('tile_a');
      await settings.toggleFavorite('tile_b');
      await settings.addRecentColor(const Color(0xFFD94322));
      await settings.addRecentColor(const Color(0xFFF3F0E8));

      // Reload from disk into a fresh instance.
      final reloaded = AppSettings.forTesting(
        supportDirProvider: () async => tempDir,
      );
      await reloaded.load();

      expect(reloaded.themeMode, ThemeMode.light);
      expect(reloaded.tileSort, TileSort.animatedFirst);
      expect(reloaded.favorites, {'tile_a', 'tile_b'});
      expect(reloaded.recentColors.first.toARGB32(), 0xFFF3F0E8);
      expect(reloaded.recentColors.last.toARGB32(), 0xFFD94322);

      // Remove a favorite and verify persistence.
      await reloaded.removeFavorites(['tile_a']);

      final reloaded2 = AppSettings.forTesting(
        supportDirProvider: () async => tempDir,
      );
      await reloaded2.load();
      expect(reloaded2.favorites, {'tile_b'});
    });

    test('maps legacy liveFirst sort name to animatedFirst', () {
      expect(TileSort.fromName('liveFirst'), TileSort.animatedFirst);
      expect(TileSort.fromName('unknown_value'), TileSort.recent);
    });
  });
}

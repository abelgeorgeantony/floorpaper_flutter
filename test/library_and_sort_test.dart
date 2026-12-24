import 'dart:io';
import 'dart:typed_data';

import 'package:floorpaper/models/remote_catalog.dart';
import 'package:floorpaper/models/tile.dart';
import 'package:floorpaper/models/tile_sort.dart';
import 'package:floorpaper/services/downloaded_tile_store.dart';
import 'package:floorpaper/services/tile_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TileRepository & DownloadedTileStore', () {
    late Directory tempDir;
    late DownloadedTileStore store;
    late TileRepository repository;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('floorpaper_store_');
      store = DownloadedTileStore(supportDirProvider: () async => tempDir);
      repository = TileRepository(downloadedStore: store);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('loadAllLocalTiles starts empty and returns only downloaded/custom tiles',
        () async {
      expect(await repository.loadAllLocalTiles(), isEmpty);

      const rt = RemoteTile(
        id: 'geometry__argyle',
        name: 'Argyle',
        category: 'geometry',
        file: 'tiles/geometry/argyle.png',
        thumbnail: 'thumbs/geometry__argyle.webp',
        width: 64,
        height: 64,
        sizeBytes: 4,
        sha256: '',
      );

      await store.saveTiles([(rt, Uint8List.fromList([1, 2, 3, 4]))]);
      var loaded = await repository.loadAllLocalTiles();
      expect(loaded.length, 1);
      expect(loaded.first.name, 'Argyle');
      expect(loaded.first.downloadedAt, isNotNull);

      final renamed = await store.renameTile('geometry__argyle', 'Argyle Blue');
      expect(renamed, isTrue);

      loaded = await repository.loadAllLocalTiles();
      expect(loaded.first.name, 'Argyle Blue');

      await store.delete('geometry__argyle');
      expect(await repository.loadAllLocalTiles(), isEmpty);
    });

    test('imports custom tile and deletes by category', () async {
      final src = File('${tempDir.path}/sample.gif');
      await src.writeAsBytes([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]);

      final imported = await store.importCustomTile(
        sourceFile: src,
        name: 'My Loop',
        width: 128,
        height: 128,
        animated: true,
        frameCount: 12,
      );

      expect(imported.isCustom, isTrue);
      expect(imported.isAnimated, isTrue);
      expect(imported.downloadedAt, isNotNull);

      final removed = await store.deleteCategory('custom');
      expect(removed, 1);
      expect(await repository.loadAllLocalTiles(), isEmpty);
    });
  });

  group('Grid filtering & sorting', () {
    final sameTime = DateTime.utc(2026, 12, 20, 10, 0);

    final tNullTimeZebra = const Tile(
      id: 'null_time_zebra',
      name: 'Zebra',
      path: '/tmp/zebra.png',
      width: 100,
      height: 100,
      category: null,
    );
    final tNullTimeAlpha = const Tile(
      id: 'null_time_alpha',
      name: 'alpha',
      path: '/tmp/alpha.png',
      width: 100,
      height: 100,
      category: '',
    );
    final tEarlierBeta = Tile(
      id: 'geo_beta',
      name: 'beta',
      path: '/tmp/beta.png',
      width: 64,
      height: 64,
      category: 'geometry',
      downloadedAt: sameTime,
    );
    final tEarlierArgyle = Tile(
      id: 'geo_argyle',
      name: 'Argyle',
      path: '/tmp/argyle.png',
      width: 64,
      height: 64,
      category: 'geometry',
      downloadedAt: sameTime,
    );
    final tNewestCustomGif = Tile(
      id: 'custom_gif',
      name: 'Bouncing Cat',
      path: '/tmp/cat.gif',
      width: 128,
      height: 128,
      category: 'custom',
      animated: true,
      frameCount: 24,
      downloadedAt: DateTime.utc(2026, 12, 24, 15, 0),
    );
    final tAbstract = Tile(
      id: 'abs_wave',
      name: 'Wave',
      path: '/tmp/wave.png',
      width: 64,
      height: 64,
      category: 'abstract',
      downloadedAt: DateTime.utc(2026, 12, 18, 9, 0),
    );

    final allTiles = [
      tNullTimeZebra,
      tEarlierBeta,
      tNullTimeAlpha,
      tAbstract,
      tEarlierArgyle,
      tNewestCustomGif,
    ];

    test('availableTileCategories exposes animated for custom GIFs without duplicate live', () {
      final cats = availableTileCategories(allTiles);
      expect(cats, contains('animated'));
      expect(cats, isNot(contains('live')));
      expect(cats, isNot(contains('bundled')));
      expect(cats.first, 'animated');
      expect(cats[1], 'custom');
    });

    test('animated filter catches custom animated GIFs', () {
      final anim = filterAndSortTiles(
        tiles: allTiles,
        filter: 'animated',
        query: '',
        sort: TileSort.recent,
        isFavorite: (_) => false,
      );
      expect(anim.map((t) => t.id), ['custom_gif']);
    });

    test('recent sort orders downloadedAt descending, null last, name ascending tiebreaker', () {
      final sorted = filterAndSortTiles(
        tiles: allTiles,
        filter: 'all',
        query: '',
        sort: TileSort.recent,
        isFavorite: (_) => false,
      );
      expect(sorted.map((t) => t.id), [
        'custom_gif',
        'geo_argyle',
        'geo_beta',
        'abs_wave',
        'null_time_alpha',
        'null_time_zebra',
      ]);
    });

    test('category sort places null and empty categories last with case-insensitive name tiebreaker', () {
      final sorted = filterAndSortTiles(
        tiles: allTiles,
        filter: 'all',
        query: '',
        sort: TileSort.category,
        isFavorite: (_) => false,
      );
      expect(sorted.map((t) => t.id), [
        'abs_wave',
        'custom_gif',
        'geo_argyle',
        'geo_beta',
        'null_time_alpha',
        'null_time_zebra',
      ]);
    });

    test('nameAsc and animatedFirst sort accurately with search query', () {
      final byName = filterAndSortTiles(
        tiles: allTiles,
        filter: 'all',
        query: '',
        sort: TileSort.nameAsc,
        isFavorite: (_) => false,
      );
      expect(byName.map((t) => t.id), [
        'null_time_alpha',
        'geo_argyle',
        'geo_beta',
        'custom_gif',
        'abs_wave',
        'null_time_zebra',
      ]);

      final animFirst = filterAndSortTiles(
        tiles: allTiles,
        filter: 'all',
        query: '',
        sort: TileSort.animatedFirst,
        isFavorite: (_) => false,
      );
      expect(animFirst.first.id, 'custom_gif');

      final searched = filterAndSortTiles(
        tiles: allTiles,
        filter: 'all',
        query: 'cat',
        sort: TileSort.recent,
        isFavorite: (_) => false,
      );
      expect(searched.map((t) => t.id), ['custom_gif']);
    });
  });
}

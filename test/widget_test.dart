import 'dart:io';

import 'package:floorpaper/models/current_wallpaper.dart';
import 'package:floorpaper/models/tile.dart';
import 'package:floorpaper/models/wallpaper_mode.dart';
import 'package:floorpaper/models/wallpaper_target.dart';
import 'package:floorpaper/services/current_wallpaper_store.dart';
import 'package:floorpaper/services/tile_repository.dart';
import 'package:floorpaper/ui/tile_grid_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTileRepository extends TileRepository {
  _FakeTileRepository(this._tiles);
  final List<Tile> _tiles;

  @override
  Future<List<Tile>> loadAllLocalTiles() async => _tiles;
}

class _FakeCurrentWallpaperStore extends CurrentWallpaperStore {
  _FakeCurrentWallpaperStore({this.home});
  final CurrentWallpaper? home;

  @override
  Future<CurrentWallpaper?> loadFor(WallpaperTarget target) async {
    if (target == WallpaperTarget.home) return home;
    return null;
  }
}

void main() {
  const wallpaperChannel = MethodChannel('floorpaper/wallpaper');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(wallpaperChannel, (call) async {
      switch (call.method) {
        case 'getLiveWallpaperState':
          return <String, Object?>{
            'active': false,
            'coversLock': false,
            'tilePath': null,
          };
        case 'consumeLaunchAction':
          return null;
        case 'consumeSharedImages':
          return <Object?>[];
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(wallpaperChannel, null);
  });

  testWidgets(
      'Empty library shows minimal empty state and hides filter/sort clutter',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TileGridScreen(
          repository: _FakeTileRepository(const []),
          currentWallpaperStore: _FakeCurrentWallpaperStore(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Floorpaper'), findsOneWidget);
    expect(find.text('Your library is empty'), findsOneWidget);
    expect(find.text('Browse archive'), findsOneWidget);
    expect(find.text('Import image'), findsOneWidget);

    // Search, filter chips, and Sort menu item are hidden when empty.
    expect(find.byIcon(Icons.search), findsNothing);
    expect(find.byType(FilterChip), findsNothing);

    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    expect(find.text('Sort'), findsNothing);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('About'), findsOneWidget);
  });

  testWidgets(
      'Populated library shows filter chips, Sort menu, and no-matches search state',
      (WidgetTester tester) async {
    final tiles = [
      Tile(
        id: 'geometry__argyle',
        name: 'Argyle',
        path: '${Directory.systemTemp.path}/does_not_exist_argyle.png',
        width: 64,
        height: 64,
        category: 'geometry',
        downloadedAt: DateTime.utc(2026, 12, 24),
      ),
      Tile(
        id: 'custom__sunset',
        name: 'Sunset',
        path: '${Directory.systemTemp.path}/does_not_exist_sunset.png',
        width: 128,
        height: 128,
        category: 'custom',
        downloadedAt: DateTime.utc(2026, 12, 23),
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: TileGridScreen(
          repository: _FakeTileRepository(tiles),
          currentWallpaperStore: _FakeCurrentWallpaperStore(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Your library is empty'), findsNothing);
    expect(find.text('All (2)'), findsOneWidget);
    expect(find.byIcon(Icons.search), findsOneWidget);

    // Overflow menu exposes combined Sort entry + About.
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    expect(find.text('Sort'), findsOneWidget);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('About'), findsOneWidget);
    expect(find.text('Sort: Default'), findsNothing);
    expect(find.text('Restore starter tiles'), findsNothing);

    // Close menu and trigger a no-matches search.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'zzzzzz');
    await tester.pumpAndSettle();

    expect(find.text('No tiles match "zzzzzz".'), findsOneWidget);
    expect(find.text('Your library is empty'), findsNothing);
  });

  testWidgets(
      'Missing saved CurrentWallpaper tileId (legacy bundled tile) renders safely',
      (WidgetTester tester) async {
    final legacyHome = CurrentWallpaper(
      tileId: 'karakusa_vine_1',
      columns: 4,
      pages: 1,
      mode: WallpaperMode.singlePage,
      target: WallpaperTarget.home,
      appliedAt: DateTime.utc(2026, 12, 1),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TileGridScreen(
          repository: _FakeTileRepository(const []),
          currentWallpaperStore: _FakeCurrentWallpaperStore(home: legacyHome),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Home screen wallpaper'), findsOneWidget);
    expect(find.text('Karakusa Vine 1'), findsOneWidget);
    expect(find.text('Your library is empty'), findsOneWidget);
  });
}

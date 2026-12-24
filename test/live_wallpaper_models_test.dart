import 'package:floorpaper/models/current_wallpaper.dart';
import 'package:floorpaper/models/remote_catalog.dart';
import 'package:floorpaper/models/tile.dart';
import 'package:floorpaper/models/tiling_config.dart';
import 'package:floorpaper/models/wallpaper_mode.dart';
import 'package:floorpaper/models/wallpaper_target.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RemoteTile animated metadata', () {
    test('parses animated and frameCount fields', () {
      final tile = RemoteTile.fromJson({
        'id': 'animated__pixel_orange_lava',
        'name': 'Pixel Orange Lava',
        'category': 'animated',
        'file': 'tiles/animated/pixel_orange_lava.gif',
        'thumbnail': 'thumbs/animated__pixel_orange_lava.webp',
        'width': 128,
        'height': 128,
        'sizeBytes': 340000,
        'sha256': 'abc123',
        'animated': true,
        'frameCount': 76,
      });

      expect(tile.animated, isTrue);
      expect(tile.frameCount, 76);
      final encoded = tile.toJson();
      expect(encoded['animated'], isTrue);
      expect(encoded['frameCount'], 76);
    });

    test('defaults static tiles cleanly without emitting animated keys', () {
      final tile = RemoteTile.fromJson({
        'id': 'geometry__argyle',
        'name': 'Argyle',
        'category': 'geometry',
        'file': 'tiles/geometry/argyle.webp',
        'thumbnail': 'thumbs/geometry__argyle.webp',
        'width': 64,
        'height': 64,
      });

      expect(tile.animated, isFalse);
      expect(tile.frameCount, 1);
      final encoded = tile.toJson();
      expect(encoded.containsKey('animated'), isFalse);
      expect(encoded.containsKey('frameCount'), isFalse);
    });
  });

  group('Tile helpers', () {
    test('isAnimated, isCustom, and suggestsCrispPixels behave accurately', () {
      const anim = Tile(
        id: 't1',
        name: 'Lava',
        path: '/tmp/lava.gif',
        width: 128,
        height: 128,
        category: 'animated',
        animated: true,
        frameCount: 76,
      );
      const tiny = Tile(
        id: 't2',
        name: 'Checker',
        path: '/tmp/checker.png',
        width: 16,
        height: 16,
        category: 'monochrome',
      );
      const photo = Tile(
        id: 't3',
        name: 'Custom Photo',
        path: '/tmp/photo.jpg',
        width: 1080,
        height: 1080,
        category: 'custom',
      );
      expect(anim.isAnimated, isTrue);
      expect(anim.suggestsCrispPixels, isFalse);
      expect(tiny.isAnimated, isFalse);
      expect(tiny.suggestsCrispPixels, isTrue);
      expect(photo.isCustom, isTrue);
      expect(photo.suggestsCrispPixels, isFalse);
    });
  });

  group('CurrentWallpaper live & rendering fields', () {
    test('round-trips Drift mode and formats configSummary', () {
      final original = CurrentWallpaper(
        tileId: 'animated__pixel_orange_lava',
        columns: 6,
        pages: 1,
        mode: WallpaperMode.singlePage,
        target: WallpaperTarget.home,
        appliedAt: DateTime.utc(2026, 12, 17, 10, 0, 0),
        backgroundColor: 0xFF112233,
        offsetX: 0.25,
        offsetY: -0.1,
        rotationDegrees: 45,
        isLive: true,
        animationSpeed: 1.5,
        crispPixels: true,
        patternMode: TilePatternMode.brick,
        tintColor: 0xFFFF00AA,
        movementMode: MovementMode.drift,
        flowSpeed: 0.35,
        driftAngle: 135,
        swipeShiftEnabled: true,
      );

      final roundTripped = CurrentWallpaper.fromJson(original.toJson());
      expect(roundTripped.isLive, isTrue);
      expect(roundTripped.animationSpeed, 1.5);
      expect(roundTripped.crispPixels, isTrue);
      expect(roundTripped.patternMode, TilePatternMode.brick);
      expect(roundTripped.tintColor, 0xFFFF00AA);
      expect(roundTripped.movementMode, MovementMode.drift);
      expect(roundTripped.flowSpeed, closeTo(0.35, 0.001));
      expect(roundTripped.driftAngle, 135);
      expect(roundTripped.swipeShiftEnabled, isTrue);
      expect(roundTripped.frozenFrameIndex, isNull);
      expect(
        roundTripped.configSummary,
        'Live Drift · Columns: 6 · Brick · 1.5×',
      );
    });

    test('round-trips Gravity mode with frozen frame index', () {
      final original = CurrentWallpaper(
        tileId: 'animated__stars',
        columns: 4,
        pages: 1,
        mode: WallpaperMode.singlePage,
        target: WallpaperTarget.home,
        appliedAt: DateTime.utc(2026, 12, 22, 12, 0, 0),
        isLive: true,
        movementMode: MovementMode.gravity,
        flowSpeed: 0.6,
        swipeShiftEnabled: false,
        frozenFrameIndex: 13,
      );

      final roundTripped = CurrentWallpaper.fromJson(original.toJson());
      expect(roundTripped.movementMode, MovementMode.gravity);
      expect(roundTripped.flowSpeed, closeTo(0.6, 0.001));
      expect(roundTripped.swipeShiftEnabled, isFalse);
      expect(roundTripped.frozenFrameIndex, 13);
      expect(
        roundTripped.configSummary,
        'Live Gravity · Columns: 4 · Frame 14',
      );
    });

    test('round-trips Tilt mode with custom tiltDepth', () {
      final original = CurrentWallpaper(
        tileId: 'space__nebula',
        columns: 3,
        pages: 1,
        mode: WallpaperMode.singlePage,
        target: WallpaperTarget.home,
        appliedAt: DateTime.utc(2026, 12, 22, 12, 0, 0),
        isLive: true,
        movementMode: MovementMode.tilt,
        tiltDepth: 0.12,
        swipeShiftEnabled: true,
      );

      final roundTripped = CurrentWallpaper.fromJson(original.toJson());
      expect(roundTripped.movementMode, MovementMode.tilt);
      expect(roundTripped.tiltDepth, closeTo(0.12, 0.001));
      expect(roundTripped.swipeShiftEnabled, isTrue);
      expect(roundTripped.configSummary, 'Live Tilt · Columns: 3');
    });

    test('round-trips Static wallpaper with frozenFrameIndex', () {
      final original = CurrentWallpaper(
        tileId: 'animated__stars',
        columns: 5,
        pages: 1,
        mode: WallpaperMode.singlePage,
        target: WallpaperTarget.lock,
        appliedAt: DateTime.utc(2026, 12, 22, 12, 0, 0),
        isLive: false,
        frozenFrameIndex: 13,
      );

      final roundTripped = CurrentWallpaper.fromJson(original.toJson());
      expect(roundTripped.isLive, isFalse);
      expect(roundTripped.movementMode, MovementMode.none);
      expect(roundTripped.frozenFrameIndex, 13);
      expect(roundTripped.configSummary, 'Columns: 5 · Frame 14');
    });

    test('backward-compatible deserialization maps legacy "still" to none and wraps negative rotation', () {
      final migrated = CurrentWallpaper.fromJson({
        'tileId': 'geometry__argyle',
        'columns': 8,
        'pages': 1,
        'mode': 'singlePage',
        'target': 'home',
        'appliedAt': '2026-10-11T05:45:06Z',
        'isLive': true,
        'movementMode': 'still',
        'rotationDegrees': -45,
      });

      expect(migrated.movementMode, MovementMode.none);
      expect(migrated.rotationDegrees, 315);
      expect(migrated.configSummary, 'Live · Columns: 8');
    });

    test('backward-compatible deserialization migrates legacy driftSpeed', () {
      final migrated = CurrentWallpaper.fromJson({
        'tileId': 'geometry__argyle',
        'columns': 8,
        'pages': 1,
        'mode': 'singlePage',
        'target': 'home',
        'appliedAt': '2026-10-11T05:45:06Z',
        'isLive': true,
        'driftSpeed': 0.4,
        'driftAngle': 90,
        'tiltMotionEnabled': true,
      });

      expect(migrated.movementMode, MovementMode.drift);
      expect(migrated.flowSpeed, closeTo(0.4, 0.001));
      expect(migrated.driftAngle, 90);
      expect(migrated.swipeShiftEnabled, isFalse);
    });

    test('backward-compatible deserialization migrates legacy tiltMotionEnabled', () {
      final migrated = CurrentWallpaper.fromJson({
        'tileId': 'geometry__argyle',
        'columns': 8,
        'pages': 1,
        'mode': 'singlePage',
        'target': 'home',
        'appliedAt': '2026-10-11T05:45:06Z',
        'isLive': true,
        'tiltMotionEnabled': true,
      });

      expect(migrated.movementMode, MovementMode.tilt);
      expect(migrated.tiltDepth, closeTo(0.08, 0.001));
      expect(migrated.swipeShiftEnabled, isTrue);
    });

    test('legacy JSON without motion fields defaults cleanly to none', () {
      final legacy = CurrentWallpaper.fromJson({
        'tileId': 'geometry__argyle',
        'columns': 8,
        'pages': 1,
        'mode': 'singlePage',
        'target': 'home',
        'appliedAt': '2026-10-11T05:45:06Z',
      });

      expect(legacy.isLive, isFalse);
      expect(legacy.animationSpeed, 1.0);
      expect(legacy.crispPixels, isFalse);
      expect(legacy.patternMode, TilePatternMode.grid);
      expect(legacy.tintColor, isNull);
      expect(legacy.movementMode, MovementMode.none);
      expect(legacy.tiltDepth, closeTo(0.08, 0.001));
      expect(legacy.flowSpeed, closeTo(0.25, 0.001));
      expect(legacy.swipeShiftEnabled, isFalse);
      expect(legacy.frozenFrameIndex, isNull);
      expect(legacy.configSummary, 'Columns: 8');
    });

    test('round-trips snapshot metadata and copyWith target', () {
      final original = CurrentWallpaper(
        tileId: 'custom__sunset',
        columns: 4,
        pages: 1,
        mode: WallpaperMode.singlePage,
        target: WallpaperTarget.home,
        appliedAt: DateTime.utc(2026, 12, 24, 16, 0),
        isLive: true,
        tileName: 'Sunset Loop',
        tileSnapshotPath: '/data/snapshots/home_snapshot.gif',
        tileAnimated: true,
        tileFrameCount: 30,
      );

      final roundTripped = CurrentWallpaper.fromJson(original.toJson());
      expect(roundTripped.tileName, 'Sunset Loop');
      expect(roundTripped.tileSnapshotPath, '/data/snapshots/home_snapshot.gif');
      expect(roundTripped.tileAnimated, isTrue);
      expect(roundTripped.tileFrameCount, 30);

      final lockCopy = roundTripped.copyWith(target: WallpaperTarget.lock);
      expect(lockCopy.target, WallpaperTarget.lock);
      expect(lockCopy.tileName, 'Sunset Loop');
    });
  });
}

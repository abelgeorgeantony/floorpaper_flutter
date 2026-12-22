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
    test('round-trips all new fields and formats configSummary', () {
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
        driftSpeed: 0.35,
        driftAngle: 135,
        tiltMotionEnabled: true,
      );

      final roundTripped = CurrentWallpaper.fromJson(original.toJson());
      expect(roundTripped.isLive, isTrue);
      expect(roundTripped.animationSpeed, 1.5);
      expect(roundTripped.crispPixels, isTrue);
      expect(roundTripped.patternMode, TilePatternMode.brick);
      expect(roundTripped.tintColor, 0xFFFF00AA);
      expect(roundTripped.driftSpeed, closeTo(0.35, 0.001));
      expect(roundTripped.driftAngle, 135);
      expect(roundTripped.tiltMotionEnabled, isTrue);
      expect(roundTripped.configSummary, 'Live Drift · Columns: 6 · Brick · 1.5×');
    });

    test('legacy JSON without new fields defaults cleanly', () {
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
      expect(legacy.driftSpeed, 0.0);
      expect(legacy.tiltMotionEnabled, isFalse);
      expect(legacy.configSummary, 'Columns: 8');
    });
  });
}

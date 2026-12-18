import 'dart:ui';

/// How tiles repeat across the wallpaper canvas.
enum TilePatternMode {
  /// Standard rectangular repeat (`TileMode.repeated`).
  grid,

  /// Alternate rows shifted horizontally by 50% (running bond / brick).
  brick,

  /// Alternate columns shifted vertically by 50% (half-drop).
  halfDrop,

  /// Alternating mirrored repeat (`TileMode.mirror`) — hides edges on
  /// non-seamless images and photos.
  mirror;

  String get label {
    switch (this) {
      case TilePatternMode.grid:
        return 'Grid';
      case TilePatternMode.brick:
        return 'Brick';
      case TilePatternMode.halfDrop:
        return 'Half-drop';
      case TilePatternMode.mirror:
        return 'Mirror';
    }
  }

  static TilePatternMode fromName(String? raw) {
    return TilePatternMode.values.firstWhere(
      (m) => m.name == raw,
      orElse: () => TilePatternMode.grid,
    );
  }
}

class TilingConfig {
  final int? columns;
  final int? rows;
  final Size? tileSize;

  /// Filled behind the tile shader. Transparent tiles reveal this color.
  final Color backgroundColor;

  /// Pattern shift as a fraction of one tile's width.
  /// Range [-0.5, 0.5]. Positive shifts the pattern right.
  /// Fractional (not absolute px) so the alignment survives column changes.
  final double offsetX;

  /// Pattern shift as a fraction of one tile's height.
  /// Range [-0.5, 0.5]. Positive shifts the pattern down.
  final double offsetY;

  /// Applied tile rotation in whole degrees. Range [-180, 180]. 0 = no rotation.
  ///
  /// This is the angle that the *tile image itself* is rotated by. The tiler
  /// rotates the source tile around its center with [rotateTileImage] and
  /// then tiles the rotated image with an axis-aligned matrix — so the grid
  /// stays rectangular while each tile appears rotated. Positive values
  /// rotate the tile clockwise on screen; negative counter-clockwise.
  final int rotationDegrees;

  /// When true, uses nearest-neighbor sampling (`FilterQuality.none`) to keep
  /// pixel-art and 1-bit monochrome tiles razor-sharp when scaled up.
  final bool crispPixels;

  /// Repetition layout mode (standard grid, brick stagger, half-drop, mirror).
  final TilePatternMode patternMode;

  /// Optional foreground tint applied via `BlendMode.srcIn` (ideal for 1-bit
  /// transparent monochrome patterns paired with any background color).
  final Color? tintColor;

  const TilingConfig({
    this.columns,
    this.rows,
    this.tileSize,
    this.backgroundColor = const Color(0xFF000000),
    this.offsetX = 0.0,
    this.offsetY = 0.0,
    this.rotationDegrees = 0,
    this.crispPixels = false,
    this.patternMode = TilePatternMode.grid,
    this.tintColor,
  });
}

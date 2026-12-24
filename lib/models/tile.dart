class Tile {
  final String id;
  final String name;

  /// On-disk file path for this local tile.
  final String path;
  final int width;
  final int height;
  final String? category;
  final bool animated;
  final int frameCount;
  final DateTime? downloadedAt;

  const Tile({
    required this.id,
    required this.name,
    required this.path,
    required this.width,
    required this.height,
    this.category,
    this.animated = false,
    this.frameCount = 1,
    this.downloadedAt,
  });

  Tile copyWith({String? name}) => Tile(
        id: id,
        name: name ?? this.name,
        path: path,
        width: width,
        height: height,
        category: category,
        animated: animated,
        frameCount: frameCount,
        downloadedAt: downloadedAt,
      );

  bool get isAnimated => animated || frameCount > 1;
  bool get isCustom => category == 'custom';

  /// True for small pixel-art / 1-bit tiles where nearest-neighbor filtering
  /// preserves crisp edges instead of blurring.
  bool get suggestsCrispPixels {
    if (category == 'monochrome' || category == 'icons') return true;
    final maxSide = width > height ? width : height;
    return maxSide > 0 && maxSide <= 64;
  }
}

enum TileSource { bundled, downloaded }

class Tile {
  final String id;
  final String name;

  /// bundled: asset path (assets/tiles/x.png). downloaded: file path on the phone.
  final String path;
  final int width;
  final int height;
  final TileSource source;
  final String? category;
  final bool animated;
  final int frameCount;

  const Tile({
    required this.id,
    required this.name,
    required this.path,
    required this.width,
    required this.height,
    this.source = TileSource.bundled,
    this.category,
    this.animated = false,
    this.frameCount = 1,
  });

  bool get isAnimated => animated || frameCount > 1;
  bool get isCustom => category == 'custom';

  /// True for small pixel-art / 1-bit tiles where nearest-neighbor filtering
  /// preserves crisp edges instead of blurring.
  bool get suggestsCrispPixels {
    if (category == 'monochrome' || category == 'icons') return true;
    final maxSide = width > height ? width : height;
    return maxSide > 0 && maxSide <= 64;
  }

  /// Entry from the bundled assets/tiles.json (that file still says "asset").
  factory Tile.fromJson(Map<String, dynamic> json) {
    final frames = (json['frameCount'] as num?)?.toInt() ?? 1;
    final isAnim = (json['animated'] as bool?) ?? (frames > 1);
    return Tile(
      id: json['id'] as String,
      name: json['name'] as String,
      path: json['asset'] as String,
      width: json['width'] as int,
      height: json['height'] as int,
      category: json['category'] as String? ?? 'bundled',
      animated: isAnim,
      frameCount: frames,
    );
  }
}

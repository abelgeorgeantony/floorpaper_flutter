class ScreenInfo {
  final int screenWidth;
  final int screenHeight;
  final int suggestedWidth;
  final int suggestedHeight;

  const ScreenInfo({
    required this.screenWidth,
    required this.screenHeight,
    required this.suggestedWidth,
    required this.suggestedHeight,
  });

  /// Number of screens wide Android's suggested wallpaper dimensions span.
  int get suggestedPages => (suggestedWidth / screenWidth).round().clamp(1, 8);
}

/// Central place for compile-time-overridable config.
///
/// Override at build time, e.g.:
///   flutter build appbundle \
///     --dart-define=TILE_METADATA_URL=https://example.com/test.json
class AppConfig {
  AppConfig._();

  /// Where the remote catalogue lives.
  static const String metadataUrl = String.fromEnvironment(
    'TILE_METADATA_URL',
    defaultValue:
        'https://raw.githubusercontent.com/abelgeorgeantony/tiles-archive/main/metadata.json',
  );

  /// How long a cached metadata.json is considered fresh.
  static const Duration catalogCacheTtl = Duration(hours: 24);

  /// Timeout for the initial catalogue request.
  static const Duration catalogTimeout = Duration(seconds: 20);

  /// Timeout for establishing a download response (headers).
  static const Duration downloadTimeout = Duration(seconds: 30);

  /// Idle timeout between incoming chunks while streaming a download.
  static const Duration streamIdleTimeout = Duration(seconds: 25);

  /// Maximum wallpaper side length before downscaling. Prevents OOM
  /// on phones when rendering very high-DPI screens.
  static const int maxWallpaperSide = 4096;
}

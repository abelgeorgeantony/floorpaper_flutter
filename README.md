# Floorpaper

Tiled static and live wallpaper maker for Android built with Flutter and Kotlin.

- **Website:** https://abelgeorgeantony.github.io/floorpaper_flutter
- **Privacy Policy:** https://abelgeorgeantony.github.io/floorpaper_flutter/privacy_policy/
- **Tile Catalog:** https://github.com/abelgeorgeantony/tiles-archive

## Features

- **Tiling Editor:** Adjustable tile size (1–40 columns), repetition patterns (Grid, Brick, Half-drop, Mirror), 45° per-tile rotation, drag-to-align pattern offset, nearest-neighbor crisp pixel mode, and background/tint color pickers for transparent tiles.
- **Static & Live Wallpapers:** Apply tiled PNGs to Home, Lock, or Both screens, or run GPU-accelerated Android live wallpapers (`WallpaperService`) supporting animated GIFs, `None` / `Tilt` / `Drift` / `Gravity` motion modes, launcher home-screen swipe shift, frame freezing, Battery Saver auto-pause, and Material You `onComputeColors()`.
- **Library & Catalog:** Browse an online catalog of downloadable packs/tiles (`tiles-archive`), import images from your device or Android Share-to-Floorpaper (`ACTION_SEND`), and organize with favorites, search, sorting, and drag-to-multi-select management.
- **Export:** Save rendered wallpapers to `Pictures/Floorpaper` or share directly via `FileProvider`.

## Architecture

- `lib/models/` — Tile, catalog, sorting, tiling configuration, and saved wallpaper models.
- `lib/services/` — Local & remote tile repositories, streaming ZIP download manager, persisted app settings (`AppSettings`), tiling renderer (`tiler.dart`), and native platform channel bridge (`WallpaperService`).
- `lib/ui/` — Home library (`TileGridScreen`), catalog browser (`TileStoreScreen`), modular preview editor (`TilePreviewScreen` + `lib/ui/preview/`), and custom HSV/HEX/RGB color picker.
- `android/app/src/main/kotlin/com/abelgeorgeantony/floorpaper/` — `MainActivity.kt`, `FloorpaperLiveWallpaperService.kt`, `LiveWallpaperConfig.kt`, `TiltMotionTracker.kt`, and `GifFrameDecoder.kt`.

## Development

Requires Flutter SDK (`>=3.4.0`), Android SDK (minSdk `24` / Android 7.0+), and JDK 17.

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

For Play Store releases:

```bash
flutter build appbundle --release
```

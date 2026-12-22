import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import '../models/tile.dart';
import '../models/tiling_config.dart';

/// Safety cap (~48 MB of decoded RGBA frames) to avoid OOM on oversized GIFs.
const int _maxDecodedFrameBytes = 48 * 1024 * 1024;

ui.Size computeTileSize({
  required ui.Size sourceSize,
  required ui.Size canvasSize,
  required TilingConfig config,
  ui.Size? contentSize,
}) {
  if (sourceSize.width <= 0 || sourceSize.height <= 0) {
    return const ui.Size(1, 1);
  }
  if (config.tileSize != null) return config.tileSize!;

  final canvasW = canvasSize.width;
  final canvasH = canvasSize.height;
  final sourceW = sourceSize.width;
  final sourceH = sourceSize.height;

  // "contentSize" is the *un-rotated*, *un-staggered* source size.
  // At 45°/135° (or brick/halfDrop 2× composites), sourceSize is bigger;
  // scaling by contentSize keeps each individual tile cell at the exact
  // requested column width.
  final contentW = contentSize?.width ?? sourceW;
  final contentH = contentSize?.height ?? sourceH;

  double tileW;
  double tileH;

  if (config.columns != null && config.rows != null) {
    tileW = canvasW / config.columns!;
    tileH = canvasH / config.rows!;
  } else if (config.columns != null) {
    final scale = (canvasW / config.columns!) / contentW;
    tileW = sourceW * scale;
    tileH = sourceH * scale;
  } else if (config.rows != null) {
    final scale = (canvasH / config.rows!) / contentH;
    tileW = sourceW * scale;
    tileH = sourceH * scale;
  } else {
    return sourceSize;
  }

  if (tileW < 1) tileW = 1;
  if (tileH < 1) tileH = 1;
  return ui.Size(tileW, tileH);
}

/// Builds the 4×4 column-major matrix passed to [ui.ImageShader].
///
/// Maps **image space → canvas space** with scale + offset only.
/// Rotation is pre-baked into the tile image via [rotateTileImage] so the
/// tiling grid stays axis-aligned while each tile appears rotated.
Float64List buildTilingMatrix({
  required ui.Size sourceSize,
  required ui.Size canvasSize,
  required TilingConfig config,
  ui.Size? contentSize,
  double extraOffsetX = 0.0,
  double extraOffsetY = 0.0,
  double pixelShiftX = 0.0,
  double pixelShiftY = 0.0,
}) {
  final tileSize = computeTileSize(
    sourceSize: sourceSize,
    canvasSize: canvasSize,
    config: config,
    contentSize: contentSize,
  );

  // Brick doubles height (2 rows) and half-drop doubles width (2 columns),
  // so use single-cell dimensions when applying fractional tile offsets.
  final cellW = config.patternMode == TilePatternMode.halfDrop
      ? tileSize.width / 2.0
      : tileSize.width;
  final cellH = config.patternMode == TilePatternMode.brick
      ? tileSize.height / 2.0
      : tileSize.height;

  final tx = -(config.offsetX + extraOffsetX) * cellW + pixelShiftX;
  final ty = -(config.offsetY + extraOffsetY) * cellH + pixelShiftY;

  return Float64List.fromList([
    tileSize.width / sourceSize.width,
    0,
    0,
    0,
    0,
    tileSize.height / sourceSize.height,
    0,
    0,
    0,
    0,
    1,
    0,
    tx,
    ty,
    0,
    1,
  ]);
}

/// Rotates [source] around its center by [degrees] (whole, wrapped into
/// [0, 360)) and returns a new [ui.Image] containing the rotated content.
///
/// - `0°` returns [source] unchanged (no allocation — the caller must
///   check for reference equality before disposing).
/// - `90°` / `180°` / `270°` are **pure pixel permutations** (`supersample = 1`).
/// - Non-90° angles (45° / 135°) expand to the rotated bounding box and
///   optionally fill corners with the wrapped source pattern.
Future<ui.Image> rotateTileImage(
  ui.Image source,
  int degrees, {
  int maxDimension = 4096,
  bool fillCorners = false,
  int supersample = 2,
}) async {
  final normalized = ((degrees % 360) + 360) % 360;
  if (normalized == 0) return source;

  final isRightAngle = normalized % 90 == 0;

  final radians = normalized * math.pi / 180.0;
  final cosT = math.cos(radians).abs();
  final sinT = math.sin(radians).abs();

  final srcW = source.width.toDouble();
  final srcH = source.height.toDouble();

  final bboxW = srcW * cosT + srcH * sinT;
  final bboxH = srcW * sinT + srcH * cosT;

  var scale = 1.0;
  final longest = math.max(bboxW, bboxH);
  if (longest > maxDimension) {
    scale = maxDimension / longest;
  }

  final outW = (bboxW * scale).round().clamp(1, 1 << 20);
  final outH = (bboxH * scale).round().clamp(1, 1 << 20);

  int ss = isRightAngle ? 1 : (supersample < 1 ? 1 : supersample);
  if (ss > 1) {
    final longestOut = outW > outH ? outW : outH;
    if (longestOut * ss > maxDimension) {
      ss = (maxDimension / longestOut).floor();
      if (ss < 1) ss = 1;
    }
  }
  final ssW = outW * ss;
  final ssH = outH * ss;

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);

  if (ss > 1) canvas.scale(ss.toDouble());
  canvas.translate(outW / 2, outH / 2);
  canvas.rotate(normalized * math.pi / 180.0);
  canvas.scale(scale, scale);

  if (fillCorners) {
    canvas.drawRect(
      ui.Rect.fromLTWH(
        -outW.toDouble() - srcW,
        -outH.toDouble() - srcH,
        (outW + srcW) * 2.0,
        (outH + srcH) * 2.0,
      ),
      ui.Paint()
        ..filterQuality = ui.FilterQuality.high
        ..shader = ui.ImageShader(
          source,
          ui.TileMode.repeated,
          ui.TileMode.repeated,
          Float64List.fromList([
            1, 0, 0, 0,
            0, 1, 0, 0,
            0, 0, 1, 0,
            -srcW / 2, -srcH / 2, 0, 1,
          ]),
          filterQuality: ui.FilterQuality.high,
        ),
    );
  } else {
    canvas.drawImage(
      source,
      ui.Offset(-srcW / 2, -srcH / 2),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
  }

  final picture = recorder.endRecording();
  final intermediate = await picture.toImage(ssW, ssH);
  picture.dispose();

  if (ss == 1) return intermediate;

  final finalRecorder = ui.PictureRecorder();
  final finalCanvas = ui.Canvas(finalRecorder);
  finalCanvas.drawImageRect(
    intermediate,
    ui.Rect.fromLTWH(0, 0, ssW.toDouble(), ssH.toDouble()),
    ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );
  final finalPicture = finalRecorder.endRecording();
  final result = await finalPicture.toImage(outW, outH);
  finalPicture.dispose();
  intermediate.dispose();
  return result;
}

/// Builds a seamless 2-row (`brick`) or 2-column (`halfDrop`) periodic tile
/// so staggered patterns still render in one GPU [ui.ImageShader] draw call.
///
/// Returns [source] unchanged for [TilePatternMode.grid] and
/// [TilePatternMode.mirror] (caller must check identity before disposing).
Future<ui.Image> preparePatternImage(
  ui.Image source,
  TilePatternMode mode,
) async {
  if (mode != TilePatternMode.brick && mode != TilePatternMode.halfDrop) {
    return source;
  }

  final w = source.width;
  final h = source.height;
  if (w <= 0 || h <= 0) return source;

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final paint = ui.Paint();

  if (mode == TilePatternMode.brick) {
    final halfW = w / 2.0;
    canvas.drawImage(source, ui.Offset.zero, paint);
    canvas.drawImage(source, ui.Offset(halfW, h.toDouble()), paint);
    canvas.drawImage(source, ui.Offset(halfW - w, h.toDouble()), paint);
    final pic = recorder.endRecording();
    final out = await pic.toImage(w, h * 2);
    pic.dispose();
    return out;
  } else {
    final halfH = h / 2.0;
    canvas.drawImage(source, ui.Offset.zero, paint);
    canvas.drawImage(source, ui.Offset(w.toDouble(), halfH), paint);
    canvas.drawImage(source, ui.Offset(w.toDouble(), halfH - h), paint);
    final pic = recorder.endRecording();
    final out = await pic.toImage(w * 2, h);
    pic.dispose();
    return out;
  }
}

/// Pre-rotates and/or staggers every frame in [frames] for real-time preview.
Future<List<ui.Image>> prepareTileFrames(
  List<ui.Image> frames, {
  required int degrees,
  required TilePatternMode patternMode,
  int maxDimension = 1024,
  bool fillCorners = false,
}) async {
  final prepared = <ui.Image>[];
  try {
    for (final frame in frames) {
      final rotated = degrees == 0
          ? frame
          : await rotateTileImage(
              frame,
              degrees,
              maxDimension: maxDimension,
              fillCorners: fillCorners,
            );
      try {
        final patterned = await preparePatternImage(rotated, patternMode);
        if (patterned != rotated && rotated != frame) {
          rotated.dispose();
        }
        prepared.add(patterned);
      } catch (_) {
        if (rotated != frame) rotated.dispose();
        rethrow;
      }
    }
    return prepared;
  } catch (_) {
    for (final img in prepared) {
      if (!frames.contains(img)) img.dispose();
    }
    rethrow;
  }
}

/// Renders a tiled image suitable for setting as a static Android wallpaper,
/// saving to gallery, or sharing.
Future<ui.Image> renderTiledImage({
  required ui.Image source,
  required int canvasWidth,
  required int canvasHeight,
  required TilingConfig config,
}) async {
  final needsFill =
      config.rotationDegrees != 0 && config.rotationDegrees % 90 != 0;

  final rotatedSource = config.rotationDegrees == 0
      ? source
      : await rotateTileImage(
          source,
          config.rotationDegrees,
          fillCorners: needsFill,
        );

  ui.Image? patternSource;
  try {
    patternSource =
        await preparePatternImage(rotatedSource, config.patternMode);

    final outputSize = ui.Size(canvasWidth.toDouble(), canvasHeight.toDouble());
    final sourceSize = ui.Size(
      patternSource.width.toDouble(),
      patternSource.height.toDouble(),
    );
    final contentSize = ui.Size(
      source.width.toDouble(),
      source.height.toDouble(),
    );

    final matrix = buildTilingMatrix(
      sourceSize: sourceSize,
      canvasSize: outputSize,
      config: config,
      contentSize: contentSize,
    );

    final tileMode = config.patternMode == TilePatternMode.mirror
        ? ui.TileMode.mirror
        : ui.TileMode.repeated;
    final filterQuality =
        config.crispPixels ? ui.FilterQuality.none : ui.FilterQuality.high;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder, ui.Offset.zero & outputSize);

    canvas.drawRect(
      ui.Offset.zero & outputSize,
      ui.Paint()..color = config.backgroundColor,
    );

    final paint = ui.Paint()
      ..filterQuality = filterQuality
      ..shader = ui.ImageShader(
        patternSource,
        tileMode,
        tileMode,
        matrix,
        filterQuality: filterQuality,
      );
    if (config.tintColor != null) {
      paint.colorFilter = ui.ColorFilter.mode(
        config.tintColor!,
        ui.BlendMode.srcIn,
      );
    }

    canvas.drawPaint(paint);

    final picture = recorder.endRecording();
    final output = await picture.toImage(canvasWidth, canvasHeight);
    picture.dispose();
    return output;
  } finally {
    if (patternSource != null &&
        patternSource != rotatedSource &&
        patternSource != source) {
      patternSource.dispose();
    }
    if (rotatedSource != source) {
      rotatedSource.dispose();
    }
  }
}

Future<File> writeUiImageToFile(
  ui.Image image,
  File file,
) async {
  final byteData = await image.toByteData(
    format: ui.ImageByteFormat.png,
  );

  if (byteData == null) {
    throw StateError('Could not encode wallpaper image.');
  }

  await file.writeAsBytes(
    byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    ),
    flush: true,
  );

  return file;
}

/// Decoded frame sequence for a static (1 frame) or animated (>1 frames) tile.
class AnimatedTileFrames {
  final List<ui.Image> frames;
  final List<Duration> delays;

  const AnimatedTileFrames({
    required this.frames,
    required this.delays,
  });

  bool get isAnimated => frames.length > 1;
  ui.Image get first => frames.first;

  void dispose() {
    for (final img in frames) {
      img.dispose();
    }
  }
}

Duration _normalizeFrameDelay(Duration raw) {
  // Match browser / Android GIF timing: 0ms or <=15ms defaults to 100ms.
  if (raw.inMilliseconds < 16) {
    return const Duration(milliseconds: 100);
  }
  return raw;
}

/// Decodes every frame from raw encoded image/GIF bytes with a 48 MB RAM cap.
Future<AnimatedTileFrames> loadTileFramesFromBytes(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final count = codec.frameCount < 1 ? 1 : codec.frameCount;
    final frames = <ui.Image>[];
    final delays = <Duration>[];
    var totalBytes = 0;

    try {
      for (var i = 0; i < count; i++) {
        final info = await codec.getNextFrame();
        final frameBytes = info.image.width * info.image.height * 4;
        if (frames.isNotEmpty && totalBytes + frameBytes > _maxDecodedFrameBytes) {
          info.image.dispose();
          break;
        }
        frames.add(info.image);
        delays.add(_normalizeFrameDelay(info.duration));
        totalBytes += frameBytes;
      }
    } catch (_) {
      for (final img in frames) {
        img.dispose();
      }
      rethrow;
    }
    return AnimatedTileFrames(frames: frames, delays: delays);
  } finally {
    codec.dispose();
  }
}

/// Decodes every frame of [tile] (1 frame for static images, all frames for
/// animated GIFs/WebPs).
Future<AnimatedTileFrames> loadTileFramesForTile(Tile tile) async {
  final Uint8List bytes;
  if (tile.source == TileSource.bundled) {
    final data = await rootBundle.load(tile.path);
    bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } else {
    bytes = await File(tile.path).readAsBytes();
  }
  return loadTileFramesFromBytes(bytes);
}

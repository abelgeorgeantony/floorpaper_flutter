import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

Future<Uint8List?> _sampleRgba(ui.Image image, int sampleSize) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawImageRect(
    image,
    ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    ui.Rect.fromLTWH(0, 0, sampleSize.toDouble(), sampleSize.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );

  final picture = recorder.endRecording();
  final scaled = await picture.toImage(sampleSize, sampleSize);
  picture.dispose();
  final byteData = await scaled.toByteData(format: ui.ImageByteFormat.rawRgba);
  scaled.dispose();
  if (byteData == null) return null;
  return byteData.buffer.asUint8List(
    byteData.offsetInBytes,
    byteData.lengthInBytes,
  );
}

List<ui.Image> _pickSampleFrames(List<ui.Image> frames, {int maxSamples = 5}) {
  if (frames.length <= maxSamples) return frames;
  final out = <ui.Image>[];
  for (var i = 0; i < maxSamples; i++) {
    final idx = ((i * (frames.length - 1)) / (maxSamples - 1)).round();
    out.add(frames[idx]);
  }
  return out;
}

/// True if the image contains any pixel with meaningful translucency.
Future<bool> imageHasTransparency(ui.Image image) async {
  final bytes = await _sampleRgba(image, 64);
  if (bytes == null) return false;
  for (var i = 3; i < bytes.length; i += 4) {
    if (bytes[i] < 250) return true;
  }
  return false;
}

/// True if any sampled frame across [frames] contains meaningful translucency.
/// Prevents missing transparency on animated GIFs whose frame 0 is opaque.
Future<bool> framesHaveTransparency(List<ui.Image> frames) async {
  for (final frame in _pickSampleFrames(frames)) {
    if (await imageHasTransparency(frame)) return true;
  }
  return false;
}

/// Suggests a background color (black or white) that contrasts with the
/// non-transparent pixels across [frames].
Future<int> suggestBackgroundColorForFrames(List<ui.Image> frames) async {
  var lumaSum = 0.0;
  var counted = 0;

  for (final frame in _pickSampleFrames(frames)) {
    final bytes = await _sampleRgba(frame, 32);
    if (bytes == null) continue;
    for (var i = 0; i < bytes.length; i += 4) {
      final a = bytes[i + 3];
      if (a < 32) continue;
      final r = bytes[i];
      final g = bytes[i + 1];
      final b = bytes[i + 2];
      lumaSum += 0.2126 * r + 0.7152 * g + 0.0722 * b;
      counted++;
    }
  }

  if (counted == 0) return 0xFF000000;
  final avgLuma = lumaSum / counted;
  return avgLuma < 128 ? 0xFFFFFFFF : 0xFF000000;
}

/// Extracts up to [maxColors] distinct dominant opaque colors from [image]
/// for quick background/tint palette suggestions.
Future<List<Color>> extractDominantColors(
  ui.Image image, {
  int maxColors = 5,
}) async {
  final bytes = await _sampleRgba(image, 32);
  if (bytes == null) return const [];

  // Quantize to 5-bit buckets per channel (32 levels) to cluster similar colors.
  final counts = <int, int>{};
  final rSums = <int, int>{};
  final gSums = <int, int>{};
  final bSums = <int, int>{};

  for (var i = 0; i < bytes.length; i += 4) {
    if (bytes[i + 3] < 128) continue;
    final r = bytes[i];
    final g = bytes[i + 1];
    final b = bytes[i + 2];
    final key = ((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3);
    counts[key] = (counts[key] ?? 0) + 1;
    rSums[key] = (rSums[key] ?? 0) + r;
    gSums[key] = (gSums[key] ?? 0) + g;
    bSums[key] = (bSums[key] ?? 0) + b;
  }

  if (counts.isEmpty) return const [];

  final sortedKeys = counts.keys.toList()
    ..sort((a, b) => counts[b]!.compareTo(counts[a]!));

  final result = <Color>[];
  for (final key in sortedKeys) {
    final c = counts[key]!;
    final r = (rSums[key]! / c).round().clamp(0, 255);
    final g = (gSums[key]! / c).round().clamp(0, 255);
    final b = (bSums[key]! / c).round().clamp(0, 255);
    final candidate = Color.fromARGB(255, r, g, b);

    // Require perceptual separation so suggestions aren't near-duplicates.
    final tooClose = result.any((existing) {
      final dr = (existing.r * 255 - r).abs();
      final dg = (existing.g * 255 - g).abs();
      final db = (existing.b * 255 - b).abs();
      return (dr + dg + db) < 75;
    });
    if (tooClose) continue;

    result.add(candidate);
    if (result.length >= maxColors) break;
  }

  return result;
}

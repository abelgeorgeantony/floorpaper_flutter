part of '../tile_preview_screen.dart';

class _PatternDiagramPainter extends CustomPainter {
  final TilePatternMode mode;
  final Color color;

  const _PatternDiagramPainter({
    required this.mode,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 28.0;
    final sy = size.height / 28.0;
    canvas.save();
    canvas.scale(sx, sy);

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.75
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (mode) {
      case TilePatternMode.grid:
        for (final pos in const [
          Rect.fromLTWH(3, 3, 10, 10),
          Rect.fromLTWH(15, 3, 10, 10),
          Rect.fromLTWH(3, 15, 10, 10),
          Rect.fromLTWH(15, 15, 10, 10),
        ]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(pos, const Radius.circular(1.5)),
            paint,
          );
        }
      case TilePatternMode.brick:
        for (final pos in const [
          Rect.fromLTWH(3, 4, 10, 6),
          Rect.fromLTWH(15, 4, 10, 6),
          Rect.fromLTWH(8, 12, 12, 6),
          Rect.fromLTWH(3, 20, 10, 5),
          Rect.fromLTWH(15, 20, 10, 5),
        ]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(pos, const Radius.circular(1.0)),
            paint,
          );
        }
        final leftEdge = Path()
          ..moveTo(3, 12)
          ..lineTo(6, 12)
          ..lineTo(6, 18)
          ..lineTo(3, 18);
        final rightEdge = Path()
          ..moveTo(25, 12)
          ..lineTo(22, 12)
          ..lineTo(22, 18)
          ..lineTo(25, 18);
        canvas.drawPath(leftEdge, paint);
        canvas.drawPath(rightEdge, paint);
      case TilePatternMode.halfDrop:
        for (final pos in const [
          Rect.fromLTWH(4, 3, 8, 10),
          Rect.fromLTWH(4, 15, 8, 10),
          Rect.fromLTWH(16, 8, 8, 10),
        ]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(pos, const Radius.circular(1.2)),
            paint,
          );
        }
        final topEdge = Path()
          ..moveTo(16, 3)
          ..lineTo(16, 6)
          ..lineTo(24, 6)
          ..lineTo(24, 3);
        final bottomEdge = Path()
          ..moveTo(16, 25)
          ..lineTo(16, 20)
          ..lineTo(24, 20)
          ..lineTo(24, 25);
        canvas.drawPath(topEdge, paint);
        canvas.drawPath(bottomEdge, paint);
      case TilePatternMode.mirror:
        const dash = 2.5;
        const gap = 2.0;
        var y = 3.0;
        while (y < 25.0) {
          final endY = math.min(y + dash, 25.0);
          canvas.drawLine(Offset(14, y), Offset(14, endY), paint);
          y += dash + gap;
        }
        final leftTri = Path()
          ..moveTo(11, 6)
          ..lineTo(4, 14)
          ..lineTo(11, 22)
          ..close();
        final rightTri = Path()
          ..moveTo(17, 6)
          ..lineTo(24, 14)
          ..lineTo(17, 22)
          ..close();
        canvas.drawPath(leftTri, paint);
        canvas.drawPath(rightTri, paint);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_PatternDiagramPainter old) =>
      old.mode != mode || old.color != color;
}

class _DashedRRectPainter extends CustomPainter {
  final double radius;
  final Color color;

  const _DashedRRectPainter({
    required this.radius,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1),
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    const dashLen = 5.0;
    const gapLen = 4.0;

    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final next = math.min(dist + dashLen, metric.length);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist = next + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedRRectPainter old) =>
      old.radius != radius || old.color != color;
}

class _MovementModeIconPainter extends CustomPainter {
  final MovementMode mode;
  final Color color;

  const _MovementModeIconPainter({
    required this.mode,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 24.0;
    final sy = size.height / 24.0;
    canvas.save();
    canvas.scale(sx, sy);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (mode) {
      case MovementMode.none:
        canvas.drawCircle(const Offset(12, 12), 8, stroke);
        canvas.drawLine(const Offset(6.5, 6.5), const Offset(17.5, 17.5), stroke);

      case MovementMode.tilt:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(4, 5, 12, 12),
            const Radius.circular(2),
          ),
          stroke,
        );
        final backRect = RRect.fromRectAndRadius(
          const Rect.fromLTWH(8, 8, 12, 12),
          const Radius.circular(2),
        );
        final dashed = Paint()
          ..color = color.withValues(alpha: 0.72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6;
        final path = Path()..addRRect(backRect);
        for (final metric in path.computeMetrics()) {
          var d = 0.0;
          while (d < metric.length) {
            final end = math.min(d + 2.5, metric.length);
            canvas.drawPath(metric.extractPath(d, end), dashed);
            d += 4.5;
          }
        }

      case MovementMode.drift:
        canvas.drawLine(const Offset(4, 12), const Offset(19, 12), stroke);
        final head = Path()
          ..moveTo(14, 7)
          ..lineTo(19, 12)
          ..lineTo(14, 17);
        canvas.drawPath(head, stroke);

      case MovementMode.gravity:
        canvas.drawCircle(const Offset(12, 12), 9, stroke);
        canvas.drawLine(const Offset(12, 12), const Offset(17, 16), stroke);
        final tip = Path()
          ..moveTo(18.5, 17)
          ..lineTo(14.0, 17)
          ..lineTo(16.5, 13)
          ..close();
        canvas.drawPath(
          tip,
          Paint()
            ..color = color
            ..style = PaintingStyle.fill,
        );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_MovementModeIconPainter old) =>
      old.mode != mode || old.color != color;
}

class _MotionHudPainter extends CustomPainter {
  final MovementMode mode;
  final double tiltX;
  final double tiltY;
  final int driftAngle;
  final Color primaryColor;
  final Color onPrimaryContainer;
  final Color outlineColor;

  const _MotionHudPainter({
    required this.mode,
    required this.tiltX,
    required this.tiltY,
    required this.driftAngle,
    required this.primaryColor,
    required this.onPrimaryContainer,
    required this.outlineColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);

    switch (mode) {
      case MovementMode.tilt:
        final refRect = Rect.fromCenter(center: center, width: 34, height: 34);
        final refPath = Path()
          ..addRRect(
              RRect.fromRectAndRadius(refRect, const Radius.circular(5)));
        final dashPaint = Paint()
          ..color = outlineColor.withValues(alpha: 0.75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3;
        for (final m in refPath.computeMetrics()) {
          var d = 0.0;
          while (d < m.length) {
            canvas.drawPath(
              m.extractPath(d, math.min(d + 3.0, m.length)),
              dashPaint,
            );
            d += 6.0;
          }
        }
        final shift = Offset(
          (tiltX * 12.0).clamp(-12.0, 12.0),
          (tiltY * 12.0).clamp(-12.0, 12.0),
        );
        final shifted = RRect.fromRectAndRadius(
          refRect.shift(shift),
          const Radius.circular(5),
        );
        canvas.drawRRect(
          shifted,
          Paint()
            ..color = primaryColor.withValues(alpha: 0.14)
            ..style = PaintingStyle.fill,
        );
        canvas.drawRRect(
          shifted,
          Paint()
            ..color = primaryColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8,
        );

      case MovementMode.drift:
        canvas.save();
        canvas.translate(center.dx, center.dy);
        canvas.rotate(driftAngle * math.pi / 180.0);
        final arrowPaint = Paint()
          ..color = primaryColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        canvas.drawLine(const Offset(-18, 0), const Offset(16, 0), arrowPaint);
        final head = Path()
          ..moveTo(7, -9)
          ..lineTo(16, 0)
          ..lineTo(7, 9);
        canvas.drawPath(head, arrowPaint);
        canvas.restore();

      case MovementMode.gravity:
        const outerR = 32.0;
        const deadzoneR = outerR * 0.34;
        final outerPath = Path()
          ..addOval(Rect.fromCircle(center: center, radius: outerR));
        final outerPaint = Paint()
          ..color = primaryColor.withValues(alpha: 0.25)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2;
        for (final m in outerPath.computeMetrics()) {
          var d = 0.0;
          while (d < m.length) {
            canvas.drawPath(
              m.extractPath(d, math.min(d + 3.0, m.length)),
              outerPaint,
            );
            d += 6.0;
          }
        }
        canvas.drawCircle(
          center,
          deadzoneR,
          Paint()
            ..color = primaryColor.withValues(alpha: 0.10)
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          center,
          deadzoneR,
          Paint()
            ..color = outlineColor.withValues(alpha: 0.55)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
        final gx = -tiltX;
        final gy = -tiltY;
        final r = math.sqrt(gx * gx + gy * gy);
        final clampedR = r.clamp(0.0, 1.0);
        if (clampedR > 0.04) {
          final active = r > 0.20;
          final len = clampedR * (outerR - 4.0);
          final dirX = gx / r;
          final dirY = gy / r;
          final tip = Offset(center.dx + dirX * len, center.dy + dirY * len);
          final vecColor =
              active ? primaryColor : outlineColor.withValues(alpha: 0.7);
          canvas.drawLine(
            center,
            tip,
            Paint()
              ..color = vecColor
              ..strokeWidth = 2.5
              ..strokeCap = StrokeCap.round,
          );
          if (active) {
            final angle = math.atan2(dirY, dirX);
            final tri = Path()
              ..moveTo(
                tip.dx + math.cos(angle) * 4,
                tip.dy + math.sin(angle) * 4,
              )
              ..lineTo(
                tip.dx + math.cos(angle + 2.4) * 7,
                tip.dy + math.sin(angle + 2.4) * 7,
              )
              ..lineTo(
                tip.dx + math.cos(angle - 2.4) * 7,
                tip.dy + math.sin(angle - 2.4) * 7,
              )
              ..close();
            canvas.drawPath(
              tri,
              Paint()
                ..color = primaryColor
                ..style = PaintingStyle.fill,
            );
          }
        }
        canvas.drawCircle(
          center,
          3.0,
          Paint()
            ..color = onPrimaryContainer
            ..style = PaintingStyle.fill,
        );

      case MovementMode.none:
        break;
    }
  }

  @override
  bool shouldRepaint(_MotionHudPainter old) =>
      old.mode != mode ||
      old.tiltX != tiltX ||
      old.tiltY != tiltY ||
      old.driftAngle != driftAngle ||
      old.primaryColor != primaryColor;
}

class _PreviewPainter extends CustomPainter {
  final ui.Image source;
  final ui.Size contentSize;
  final int columns;
  final Color backgroundColor;
  final double offsetX;
  final double offsetY;
  final double extraOffsetX;
  final double extraOffsetY;
  final double tiltX;
  final double tiltY;
  final double tiltDepth;
  final bool crispPixels;
  final TilePatternMode patternMode;
  final Color? tintColor;

  _PreviewPainter({
    required this.source,
    required this.contentSize,
    required this.columns,
    required this.backgroundColor,
    required this.offsetX,
    required this.offsetY,
    required this.extraOffsetX,
    required this.extraOffsetY,
    required this.tiltX,
    required this.tiltY,
    required this.tiltDepth,
    required this.crispPixels,
    required this.patternMode,
    required this.tintColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || columns <= 0) return;

    final config = TilingConfig(
      columns: columns,
      backgroundColor: backgroundColor,
      offsetX: offsetX,
      offsetY: offsetY,
      crispPixels: crispPixels,
      patternMode: patternMode,
      tintColor: tintColor,
    );

    final maxTiltShift = size.width * tiltDepth;
    final matrix = buildTilingMatrix(
      sourceSize: Size(
        source.width.toDouble(),
        source.height.toDouble(),
      ),
      canvasSize: size,
      config: config,
      contentSize: contentSize,
      extraOffsetX: extraOffsetX,
      extraOffsetY: extraOffsetY,
      pixelShiftX: tiltX * maxTiltShift,
      pixelShiftY: tiltY * maxTiltShift,
    );

    final tileMode = patternMode == TilePatternMode.mirror
        ? ui.TileMode.mirror
        : ui.TileMode.repeated;
    final filterQuality =
        crispPixels ? ui.FilterQuality.none : ui.FilterQuality.high;

    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = backgroundColor,
    );

    final paint = Paint()
      ..filterQuality = filterQuality
      ..shader = ui.ImageShader(
        source,
        tileMode,
        tileMode,
        matrix,
        filterQuality: filterQuality,
      );
    if (tintColor != null) {
      paint.colorFilter = ui.ColorFilter.mode(tintColor!, ui.BlendMode.srcIn);
    }

    canvas.drawPaint(paint);
  }

  @override
  bool shouldRepaint(_PreviewPainter old) =>
      old.source != source ||
      old.contentSize != contentSize ||
      old.columns != columns ||
      old.backgroundColor != backgroundColor ||
      old.offsetX != offsetX ||
      old.offsetY != offsetY ||
      old.extraOffsetX != extraOffsetX ||
      old.extraOffsetY != extraOffsetY ||
      old.tiltX != tiltX ||
      old.tiltY != tiltY ||
      old.tiltDepth != tiltDepth ||
      old.crispPixels != crispPixels ||
      old.patternMode != patternMode ||
      old.tintColor != tintColor;
}

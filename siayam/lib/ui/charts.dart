import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/format.dart';

// ponytail: minimal native CustomPaint line chart (zero extra dependencies);
// ceiling: static chart without interactive touch tooltips or zoom; swap in fl_chart if interactive inspection is needed.

class ChartSeries {
  const ChartSeries({
    required this.values,
    required this.color,
    this.strokeWidth = 2.0,
    this.fillArea = false,
    this.dashed = false,
  });

  final List<int> values;
  final Color color;
  final double strokeWidth;
  final bool fillArea;
  final bool dashed;
}

class TrendLineChart extends StatelessWidget {
  const TrendLineChart({
    super.key,
    required this.labels,
    required this.series,
    this.height = 145,
    this.emptyText = 'Belum ada data.',
  });

  final List<String> labels;
  final List<ChartSeries> series;
  final double height;
  final String emptyText;

  @override
  Widget build(BuildContext context) {
    final hasData = labels.isNotEmpty &&
        series.any((s) => s.values.any((v) => v != 0));
    return SizedBox(
      height: height,
      child: hasData
          ? CustomPaint(
              painter: _TrendLineChartPainter(
                labels: labels,
                series: series,
                textColor: Theme.of(context).colorScheme.onSurfaceVariant,
                gridColor: Colors.grey.shade200,
              ),
            )
          : Center(
              child: Text(
                emptyText,
                style: const TextStyle(color: Colors.grey, fontSize: 12),
                textAlign: TextAlign.center,
              ),
            ),
    );
  }
}

class _TrendLineChartPainter extends CustomPainter {
  const _TrendLineChartPainter({
    required this.labels,
    required this.series,
    required this.textColor,
    required this.gridColor,
  });

  final List<String> labels;
  final List<ChartSeries> series;
  final Color textColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final count = labels.length;
    if (count == 0 || series.isEmpty) return;

    const leftPad = 42.0;
    const rightPad = 10.0;
    const topPad = 10.0;
    const bottomPad = 22.0;

    final chartW = math.max(1.0, size.width - leftPad - rightPad);
    final chartH = math.max(1.0, size.height - topPad - bottomPad);

    var minVal = 0;
    var maxVal = 0;
    for (final s in series) {
      for (var i = 0; i < count && i < s.values.length; i++) {
        final v = s.values[i];
        if (v < minVal) minVal = v;
        if (v > maxVal) maxVal = v;
      }
    }
    if (maxVal <= minVal) maxVal = minVal + 1;
    final range = (maxVal - minVal).toDouble();

    double xOf(int i) => count == 1
        ? leftPad + chartW / 2
        : leftPad + (chartW * i / (count - 1));
    double yOf(int v) => topPad + chartH * (1 - (v - minVal) / range);

    final labelStyle = TextStyle(fontSize: 10, color: textColor);
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;

    // Minimal 3-level grid (min, mid, max)
    const ticks = 2;
    for (var i = 0; i <= ticks; i++) {
      final frac = i / ticks;
      final val = (minVal + range * frac).round();
      final y = topPad + chartH * (1 - frac);
      canvas.drawLine(
        Offset(leftPad, y),
        Offset(size.width - rightPad, y),
        gridPaint,
      );
      final tp = TextPainter(
        text: TextSpan(text: formatCompactRp(val), style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: leftPad - 6);
      tp.paint(canvas, Offset(leftPad - tp.width - 6, y - tp.height / 2));
    }

    final zeroY = yOf(0);
    for (final s in series) {
      final n = math.min(count, s.values.length);
      if (n == 0) continue;
      final pts = [for (var i = 0; i < n; i++) Offset(xOf(i), yOf(s.values[i]))];

      if (s.fillArea && pts.length >= 2) {
        final area = Path()
          ..moveTo(pts.first.dx, zeroY)
          ..lineTo(pts.first.dx, pts.first.dy);
        for (var i = 1; i < pts.length; i++) {
          area.lineTo(pts[i].dx, pts[i].dy);
        }
        area
          ..lineTo(pts.last.dx, zeroY)
          ..close();

        canvas.drawPath(
          area,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                s.color.withValues(alpha: 0.14),
                s.color.withValues(alpha: 0.0),
              ],
            ).createShader(Rect.fromLTWH(leftPad, topPad, chartW, chartH)),
        );
      }

      if (pts.length >= 2) {
        final linePaint = Paint()
          ..color = s.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = s.strokeWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;

        if (s.dashed) {
          _drawDashedPolyline(canvas, pts, linePaint);
        } else {
          final path = Path()..moveTo(pts.first.dx, pts.first.dy);
          for (var i = 1; i < pts.length; i++) {
            path.lineTo(pts[i].dx, pts[i].dy);
          }
          canvas.drawPath(path, linePaint);
        }
      }

      if (pts.length <= 8 && !s.dashed) {
        final dotPaint = Paint()..color = s.color;
        for (final pt in pts) {
          canvas.drawCircle(pt, 2.6, dotPaint);
        }
      }
    }

    // Sparse X-axis labels (at most ~4 labels for clean readability)
    final step = math.max(1, (count / 4).ceil());
    for (var i = 0; i < count; i++) {
      final isLast = i == count - 1;
      if (i % step != 0 && !isLast) continue;
      if (!isLast && (count - 1 - i) < (step / 2).ceil()) continue;

      final tp = TextPainter(
        text: TextSpan(text: labels[i], style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = (xOf(i) - tp.width / 2)
          .clamp(leftPad - 4, size.width - rightPad - tp.width);
      tp.paint(canvas, Offset(dx, topPad + chartH + 5));
    }
  }

  void _drawDashedPolyline(Canvas canvas, List<Offset> pts, Paint paint) {
    const dashLen = 5.0;
    const gapLen = 4.0;
    for (var i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      final dist = (b - a).distance;
      if (dist <= 0) continue;
      final dir = (b - a) / dist;
      var pos = 0.0;
      while (pos < dist) {
        final end = math.min(pos + dashLen, dist);
        canvas.drawLine(a + dir * pos, a + dir * end, paint);
        pos += dashLen + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TrendLineChartPainter old) =>
      old.labels != labels ||
      old.series != series ||
      old.textColor != textColor ||
      old.gridColor != gridColor;
}

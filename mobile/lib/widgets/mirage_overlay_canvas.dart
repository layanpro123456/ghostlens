import 'package:flutter/material.dart';

import '../models/mirage_models.dart';

/// Interactive Canvas overlay rendering Mirage 0-1000 bboxes, OCR boxes,
/// and segmentation mask polygons over the captured scene image.
class MirageOverlayCanvas extends StatelessWidget {
  const MirageOverlayCanvas({
    super.key,
    required this.payload,
    this.showOcr = true,
    this.showPolygons = true,
  });

  final MiragePayload payload;
  final bool showOcr;
  final bool showPolygons;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: MirageOverlayPainter(
        payload: payload,
        showOcr: showOcr,
        showPolygons: showPolygons,
      ),
      child: const SizedBox.expand(),
    );
  }
}

class MirageOverlayPainter extends CustomPainter {
  const MirageOverlayPainter({
    required this.payload,
    required this.showOcr,
    required this.showPolygons,
  });

  final MiragePayload payload;
  final bool showOcr;
  final bool showPolygons;

  Rect _scaleBBox(NormBBox bbox, Size size) {
    final left = (bbox.xMin / 1000.0) * size.width;
    final top = (bbox.yMin / 1000.0) * size.height;
    final right = (bbox.xMax / 1000.0) * size.width;
    final bottom = (bbox.yMax / 1000.0) * size.height;
    return Rect.fromLTRB(left, top, right, bottom);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final sensitivePaint = Paint()
      ..color = const Color(0xFFFF4D6D)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    final objectPaint = Paint()
      ..color = const Color(0xFF00F5D4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    final ocrPaint = Paint()
      ..color = const Color(0xFFFFD166)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    for (final obj in payload.objects) {
      final strokePaint =
          obj.isSensitiveRedactionTarget ? sensitivePaint : objectPaint;

      if (showPolygons && obj.polygon != null && obj.polygon!.length >= 3) {
        final path = Path();
        for (var i = 0; i < obj.polygon!.length; i++) {
          final pt = obj.polygon![i];
          final dx = (pt.x / 1000.0) * size.width;
          final dy = (pt.y / 1000.0) * size.height;
          if (i == 0) {
            path.moveTo(dx, dy);
          } else {
            path.lineTo(dx, dy);
          }
        }
        path.close();

        final fillPaint = Paint()
          ..color = strokePaint.color.withValues(alpha: 0.20)
          ..style = PaintingStyle.fill;
        canvas.drawPath(path, fillPaint);
        canvas.drawPath(path, strokePaint);
      }

      final rect = _scaleBBox(obj.bbox, size);
      canvas.drawRect(rect, strokePaint);

      final confLabel = obj.confidence != null
          ? ' ${(obj.confidence! * 100).toStringAsFixed(0)}%'
          : '';
      _drawBadge(
        canvas,
        '${obj.label}$confLabel',
        rect.topLeft,
        strokePaint.color,
      );
    }

    if (showOcr) {
      for (final region in payload.ocr) {
        if (region.bbox == null) continue;
        final rect = _scaleBBox(region.bbox!, size);
        canvas.drawRect(rect, ocrPaint);
        _drawBadge(canvas, region.text, rect.bottomLeft, ocrPaint.color);
      }
    }
  }

  void _drawBadge(Canvas canvas, String text, Offset anchor, Color color) {
    final textPainter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          color: Colors.black,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 220);

    final bgRect = Rect.fromLTWH(
      anchor.dx,
      (anchor.dy - textPainter.height - 4).clamp(0.0, double.infinity),
      textPainter.width + 8,
      textPainter.height + 4,
    );
    canvas.drawRect(bgRect, Paint()..color = color);
    textPainter.paint(canvas, Offset(bgRect.left + 4, bgRect.top + 2));
  }

  @override
  bool shouldRepaint(covariant MirageOverlayPainter oldDelegate) {
    return oldDelegate.payload != payload ||
        oldDelegate.showOcr != showOcr ||
        oldDelegate.showPolygons != showPolygons;
  }
}

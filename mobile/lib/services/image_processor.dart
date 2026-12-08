import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../models/mirage_models.dart';

class FaceCropResult {
  const FaceCropResult({
    required this.index,
    required this.bboxNorm,
    required this.jpegBytes,
    this.filePath,
  });

  final int index;
  final NormBBox bboxNorm;
  final Uint8List jpegBytes;
  final String? filePath;
}

class ProcessedEvidenceMedia {
  const ProcessedEvidenceMedia({
    required this.sha256Hash,
    required this.redactedImagePath,
    required this.faceCropPaths,
  });

  final String sha256Hash;
  final String redactedImagePath;
  final List<String> faceCropPaths;
}

/// Pure-Dart on-device image processor for Gaussian blur redaction and 15%
/// padded face ROI cropping using Mirage bounding boxes and polygon masks.
class OnDeviceImageProcessor {
  const OnDeviceImageProcessor();

  String computeSha256Hex(Uint8List bytes) {
    return sha256.convert(bytes).toString().toLowerCase();
  }

  /// Apply Gaussian blur over bystander faces and license plates.
  /// When a polygon mask is provided, only pixels inside the polygon are blurred.
  img.Image redactSensitiveRegions(
    img.Image source,
    MiragePayload payload, {
    int blurRadius = 18,
  }) {
    final output = source.clone();

    for (final obj in payload.objects) {
      if (!obj.isSensitiveRedactionTarget) continue;

      final rect = _toPixelRect(obj.bbox, output.width, output.height);
      final w = rect.right - rect.left;
      final h = rect.bottom - rect.top;
      if (w <= 0 || h <= 0) continue;

      final patch = img.copyCrop(output, x: rect.left, y: rect.top, width: w, height: h);
      final blurred = img.gaussianBlur(patch, radius: blurRadius);

      final poly = obj.polygon;
      if (poly != null && poly.length >= 3) {
        final scaledPoly = poly
            .map(
              (pt) => _Point(
                (pt.x / 1000.0) * output.width,
                (pt.y / 1000.0) * output.height,
              ),
            )
            .toList(growable: false);

        for (var py = 0; py < h; py++) {
          for (var px = 0; px < w; px++) {
            final absX = rect.left + px + 0.5;
            final absY = rect.top + py + 0.5;
            if (_pointInPolygon(absX, absY, scaledPoly)) {
              output.setPixel(rect.left + px, rect.top + py, blurred.getPixel(px, py));
            }
          }
        }
      } else {
        img.compositeImage(output, blurred, dstX: rect.left, dstY: rect.top);
      }
    }

    return output;
  }

  /// Crop detected face ROIs with 15% padding around each bbox, encoded as JPEG.
  List<FaceCropResult> cropFaceRois(
    img.Image source,
    MiragePayload payload, {
    double paddingRatio = 0.15,
    int jpegQuality = 92,
  }) {
    final results = <FaceCropResult>[];
    var faceIdx = 0;

    for (final obj in payload.objects) {
      if (!obj.isFace) continue;

      final rect = _toPixelRect(obj.bbox, source.width, source.height);
      final rawW = rect.right - rect.left;
      final rawH = rect.bottom - rect.top;
      if (rawW <= 0 || rawH <= 0) continue;

      final padX = (rawW * paddingRatio).round();
      final padY = (rawH * paddingRatio).round();

      final x1 = (rect.left - padX).clamp(0, source.width);
      final y1 = (rect.top - padY).clamp(0, source.height);
      final x2 = (rect.right + padX).clamp(0, source.width);
      final y2 = (rect.bottom + padY).clamp(0, source.height);

      final cropW = x2 - x1;
      final cropH = y2 - y1;
      if (cropW <= 0 || cropH <= 0) continue;

      final crop = img.copyCrop(source, x: x1, y: y1, width: cropW, height: cropH);
      final jpegBytes = Uint8List.fromList(img.encodeJpg(crop, quality: jpegQuality));
      results.add(
        FaceCropResult(
          index: faceIdx++,
          bboxNorm: obj.bbox,
          jpegBytes: jpegBytes,
        ),
      );
    }

    return results;
  }

  /// Process an image file on-device: compute SHA-256, crop faces, redact scene,
  /// and persist outputs into `outputDir`.
  Future<ProcessedEvidenceMedia> processAndSave({
    required String sourceImagePath,
    required MiragePayload payload,
    required Directory outputDir,
  }) async {
    final rawBytes = await File(sourceImagePath).readAsBytes();
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) {
      throw FormatException('Unable to decode image at $sourceImagePath');
    }

    final sha = computeSha256Hex(rawBytes);
    final itemDir = Directory(p.join(outputDir.path, sha));
    await itemDir.create(recursive: true);

    final faceCrops = cropFaceRois(decoded, payload);
    final cropPaths = <String>[];
    for (final crop in faceCrops) {
      final cropFile = File(p.join(itemDir.path, 'face_${crop.index}.jpg'));
      await cropFile.writeAsBytes(crop.jpegBytes, flush: true);
      cropPaths.add(cropFile.path);
    }

    final redacted = redactSensitiveRegions(decoded, payload);
    final redactedBytes = Uint8List.fromList(img.encodeJpg(redacted, quality: 90));
    final redactedFile = File(p.join(itemDir.path, 'redacted.jpg'));
    await redactedFile.writeAsBytes(redactedBytes, flush: true);

    return ProcessedEvidenceMedia(
      sha256Hash: sha,
      redactedImagePath: redactedFile.path,
      faceCropPaths: cropPaths,
    );
  }

  _PixelRect _toPixelRect(NormBBox bbox, int width, int height) {
    final left = ((bbox.xMin / 1000.0) * width).round().clamp(0, width);
    final top = ((bbox.yMin / 1000.0) * height).round().clamp(0, height);
    final right = ((bbox.xMax / 1000.0) * width).round().clamp(0, width);
    final bottom = ((bbox.yMax / 1000.0) * height).round().clamp(0, height);
    return _PixelRect(left, top, right, bottom);
  }

  bool _pointInPolygon(double x, double y, List<_Point> poly) {
    var inside = false;
    for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final xi = poly[i].x;
      final yi = poly[i].y;
      final xj = poly[j].x;
      final yj = poly[j].y;

      final intersect =
          ((yi > y) != (yj > y)) && (x < (xj - xi) * (y - yi) / (yj - yi) + xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }
}

class _PixelRect {
  const _PixelRect(this.left, this.top, this.right, this.bottom);
  final int left;
  final int top;
  final int right;
  final int bottom;
}

class _Point {
  const _Point(this.x, this.y);
  final double x;
  final double y;
}

import 'dart:convert';

/// Sanitizes non-standard JSON tokens (-nan, NaN, Infinity) emitted by Mirage
/// while preserving JSON string literals (e.g. OCR text containing "NaN").
class MirageJsonSanitizer {
  static final RegExp _tokenPattern = RegExp(
    r'("(?:\\.|[^"\\])*")|(?<![\w."])[-+]?(?:nan|NaN|Infinity|inf)(?![\w."])',
  );

  static String sanitize(String rawJson) {
    return rawJson.replaceAllMapped(_tokenPattern, (match) {
      if (match.group(1) != null) {
        return match.group(1)!;
      }
      return 'null';
    });
  }

  static Map<String, dynamic> decode(String rawJson) {
    final cleaned = sanitize(rawJson);
    final decoded = jsonDecode(cleaned);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Expected a JSON object from Mirage output');
    }
    return decoded;
  }
}

/// Normalized 0..1000 bounding box [xMin, yMin, xMax, yMax].
class NormBBox {
  const NormBBox({
    required this.xMin,
    required this.yMin,
    required this.xMax,
    required this.yMax,
  });

  final int xMin;
  final int yMin;
  final int xMax;
  final int yMax;

  factory NormBBox.fromList(List<dynamic> coords) {
    if (coords.length != 4) {
      throw FormatException('Expected 4 bbox coordinates, got ${coords.length}');
    }
    int clampNorm(dynamic v) {
      final n = (v as num).round();
      return n.clamp(0, 1000);
    }

    return NormBBox(
      xMin: clampNorm(coords[0]),
      yMin: clampNorm(coords[1]),
      xMax: clampNorm(coords[2]),
      yMax: clampNorm(coords[3]),
    );
  }

  List<int> toJson() => [xMin, yMin, xMax, yMax];
}

class NormPoint {
  const NormPoint(this.x, this.y);

  final int x;
  final int y;

  factory NormPoint.fromList(List<dynamic> coords) {
    if (coords.length != 2) {
      throw FormatException('Expected 2 point coordinates, got ${coords.length}');
    }
    return NormPoint(
      (coords[0] as num).round().clamp(0, 1000),
      (coords[1] as num).round().clamp(0, 1000),
    );
  }

  List<int> toJson() => [x, y];
}

class MirageObject {
  const MirageObject({
    required this.label,
    required this.bbox,
    this.confidence,
    this.polygon,
  });

  final String label;
  final double? confidence;
  final NormBBox bbox;
  final List<NormPoint>? polygon;

  bool get isFace =>
      label.toLowerCase() == 'face' || label.toLowerCase() == 'person_face';

  bool get isSensitiveRedactionTarget {
    final lower = label.toLowerCase();
    return lower == 'face' ||
        lower == 'person_face' ||
        lower == 'license_plate' ||
        lower == 'plate';
  }

  factory MirageObject.fromJson(Map<String, dynamic> json) {
    final rawPoly = json['polygon'] as List<dynamic>?;
    return MirageObject(
      label: (json['label'] as String? ?? 'unknown').trim(),
      confidence: _parseConfidence(json['confidence']),
      bbox: NormBBox.fromList(json['bbox'] as List<dynamic>),
      polygon: rawPoly
          ?.map((p) => NormPoint.fromList(p as List<dynamic>))
          .toList(growable: false),
    );
  }

  Map<String, dynamic> toJson() => {
        'label': label,
        'confidence': confidence,
        'bbox': bbox.toJson(),
        if (polygon != null)
          'polygon': polygon!.map((p) => p.toJson()).toList(growable: false),
      };
}

class MirageOcrRegion {
  const MirageOcrRegion({
    required this.text,
    this.confidence,
    this.bbox,
  });

  final String text;
  final double? confidence;
  final NormBBox? bbox;

  factory MirageOcrRegion.fromJson(Map<String, dynamic> json) {
    final rawBbox = json['bbox'] as List<dynamic>?;
    return MirageOcrRegion(
      text: json['text'] as String? ?? '',
      confidence: _parseConfidence(json['confidence']),
      bbox: rawBbox != null ? NormBBox.fromList(rawBbox) : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'text': text,
        'confidence': confidence,
        if (bbox != null) 'bbox': bbox!.toJson(),
      };
}

class MirageRelation {
  const MirageRelation({
    required this.subject,
    required this.predicate,
    required this.object,
    this.confidence,
  });

  final String subject;
  final String predicate;
  final String object;
  final double? confidence;

  factory MirageRelation.fromJson(Map<String, dynamic> json) {
    return MirageRelation(
      subject: json['subject'] as String? ?? '',
      predicate: json['predicate'] as String? ?? '',
      object: json['object'] as String? ?? '',
      confidence: _parseConfidence(json['confidence']),
    );
  }

  Map<String, dynamic> toJson() => {
        'subject': subject,
        'predicate': predicate,
        'object': object,
        'confidence': confidence,
      };
}

class MiragePayload {
  const MiragePayload({
    required this.description,
    required this.objects,
    required this.ocr,
    required this.relations,
  });

  final String description;
  final List<MirageObject> objects;
  final List<MirageOcrRegion> ocr;
  final List<MirageRelation> relations;

  String get ocrConcat =>
      ocr.map((r) => r.text.trim()).where((t) => t.isNotEmpty).join(' ');

  factory MiragePayload.fromRawJson(String rawJson) {
    return MiragePayload.fromJson(MirageJsonSanitizer.decode(rawJson));
  }

  factory MiragePayload.fromJson(Map<String, dynamic> json) {
    final rawObjects = json['objects'] as List<dynamic>? ?? const [];
    final rawOcr = json['ocr'] as List<dynamic>? ?? const [];
    final rawRelations = json['relations'] as List<dynamic>? ?? const [];
    return MiragePayload(
      description: json['description'] as String? ?? '',
      objects: rawObjects
          .map((e) => MirageObject.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      ocr: rawOcr
          .map((e) => MirageOcrRegion.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      relations: rawRelations
          .map((e) => MirageRelation.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
    );
  }

  Map<String, dynamic> toJson() => {
        'description': description,
        'objects': objects.map((o) => o.toJson()).toList(growable: false),
        'ocr': ocr.map((r) => r.toJson()).toList(growable: false),
        'relations': relations.map((r) => r.toJson()).toList(growable: false),
        'ocr_concat': ocrConcat,
      };
}

double? _parseConfidence(dynamic value) {
  if (value == null) return null;
  if (value is num) {
    final d = value.toDouble();
    return d.isFinite ? d : null;
  }
  return null;
}

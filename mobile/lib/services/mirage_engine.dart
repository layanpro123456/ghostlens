import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/mirage_models.dart';

/// Contract for on-device Cactus Mirage inference.
abstract class MirageEngine {
  Future<void> initialize();
  Future<MiragePayload> analyzeImage(String imagePath);
}

/// Production on-device CPU inference bridge for `mirage.cact` (22 MB).
///
/// Uses a native MethodChannel (`io.ghostlens.app/mirage`) backed by Cactus
/// Compute's C/C++ runtime with `CACTUS_TELEMETRY=0` enforced.
class CactusMirageEngine implements MirageEngine {
  CactusMirageEngine({
    MethodChannel? channel,
    this.assetPath = 'assets/models/mirage.cact',
  }) : _channel = channel ?? const MethodChannel('io.ghostlens.app/mirage');

  final MethodChannel _channel;
  final String assetPath;
  String? _modelFilePath;

  @override
  Future<void> initialize() async {
    if (_modelFilePath != null) return;
    final docsDir = await getApplicationDocumentsDirectory();
    final targetFile = File(p.join(docsDir.path, 'mirage.cact'));
    if (!await targetFile.exists()) {
      final byteData = await rootBundle.load(assetPath);
      await targetFile.writeAsBytes(
        byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        ),
        flush: true,
      );
    }

    await _channel.invokeMethod<void>('initModel', {
      'modelPath': targetFile.path,
      'telemetry': 0,
      'backend': 'cpu',
    });
    _modelFilePath = targetFile.path;
  }

  @override
  Future<MiragePayload> analyzeImage(String imagePath) async {
    if (_modelFilePath == null) {
      await initialize();
    }
    final rawJson = await _channel.invokeMethod<String>('inferImage', {
      'imagePath': imagePath,
    });
    if (rawJson == null || rawJson.isEmpty) {
      throw StateError('Mirage returned an empty inference payload');
    }
    return MiragePayload.fromRawJson(rawJson);
  }
}

/// Deterministic offline fallback engine for UI development and unit tests
/// when the native `mirage.cact` runtime is not attached.
class StubMirageEngine implements MirageEngine {
  StubMirageEngine({this.rawResponse});

  final String? rawResponse;

  @override
  Future<void> initialize() async {}

  @override
  Future<MiragePayload> analyzeImage(String imagePath) async {
    final sample = rawResponse ??
        '''
        {
          "description": "Outdoor cafe storefront with pedestrian",
          "objects": [
            {
              "label": "face",
              "confidence": 0.94,
              "bbox": [320, 180, 440, 320],
              "polygon": [[320, 180], [440, 180], [440, 320], [320, 320]]
            },
            {
              "label": "license_plate",
              "confidence": -nan,
              "bbox": [610, 720, 740, 780]
            }
          ],
          "ocr": [
            {"text": "CAFE LUNA", "confidence": 0.89, "bbox": [120, 90, 390, 150]}
          ],
          "relations": [
            {"subject": "face", "predicate": "near", "object": "CAFE LUNA", "confidence": 0.81}
          ]
        }
        ''';
    return MiragePayload.fromRawJson(sample);
  }
}

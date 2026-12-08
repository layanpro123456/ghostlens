import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghostlens/models/mirage_models.dart';
import 'package:ghostlens/services/ghostlens_api_client.dart';
import 'package:ghostlens/services/image_processor.dart';
import 'package:ghostlens/services/local_queue_db.dart';
import 'package:ghostlens/services/sync_worker.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;

class InMemoryQueueStore implements UploadQueueStore {
  final Map<String, PendingUpload> _items = {};

  @override
  Future<int> enqueue(PendingUpload item) async {
    final key = item.sha256Hash.toLowerCase();
    if (_items.containsKey(key)) return 0;
    _items[key] = item;
    return 1;
  }

  @override
  Future<List<PendingUpload>> listPending({int limit = 20}) async {
    return _items.values
        .where((e) => e.status == 'pending')
        .take(limit)
        .toList(growable: false);
  }

  @override
  Future<void> markFailed(String sha256Hash, String error) async {
    final existing = _items[sha256Hash.toLowerCase()];
    if (existing == null) return;
    _items[sha256Hash.toLowerCase()] = PendingUpload(
      sha256Hash: existing.sha256Hash,
      redactedImagePath: existing.redactedImagePath,
      faceCropPaths: existing.faceCropPaths,
      mirageJson: existing.mirageJson,
      status: 'pending',
      retryCount: existing.retryCount + 1,
      lastError: error,
    );
  }

  @override
  Future<void> markSynced(String sha256Hash) async {
    final existing = _items[sha256Hash.toLowerCase()];
    if (existing == null) return;
    _items[sha256Hash.toLowerCase()] = PendingUpload(
      sha256Hash: existing.sha256Hash,
      redactedImagePath: existing.redactedImagePath,
      faceCropPaths: existing.faceCropPaths,
      mirageJson: existing.mirageJson,
      status: 'synced',
    );
  }
}

void main() {
  test('MirageJsonSanitizer replaces unquoted NaN/Infinity but keeps strings', () {
    const raw =
        '{"description":"NaN Cafe","objects":[{"label":"face","confidence":-nan,"bbox":[100,100,300,300]}],"ocr":[{"text":"EXIT","confidence":Infinity}],"relations":[]}';
    final payload = MiragePayload.fromRawJson(raw);

    expect(payload.description, 'NaN Cafe');
    expect(payload.objects.first.confidence, isNull);
    expect(payload.ocr.first.confidence, isNull);
    expect(payload.ocrConcat, 'EXIT');
  });

  test('OnDeviceImageProcessor crops face ROIs with 15% padding and redacts bystanders', () {
    final source = img.Image(width: 200, height: 200);
    img.fill(source, color: img.ColorRgb8(20, 40, 60));
    // Paint a high-contrast checkerboard inside the face region [200..400] -> [40..80 px]
    for (var y = 40; y < 80; y++) {
      for (var x = 40; x < 80; x++) {
        final v = ((x + y) % 2 == 0) ? 255 : 0;
        source.setPixelRgb(x, y, v, v, v);
      }
    }

    final payload = MiragePayload.fromJson({
      'description': 'Test scene',
      'objects': [
        {
          'label': 'face',
          'confidence': 0.95,
          'bbox': [200, 200, 400, 400],
        },
      ],
      'ocr': const [],
      'relations': const [],
    });

    const processor = OnDeviceImageProcessor();
    final crops = processor.cropFaceRois(source, payload);
    expect(crops.length, 1);

    final decodedCrop = img.decodeJpg(crops.first.jpegBytes)!;
    // 40px box + 15% padding on each side (6px * 2 = 12px) => 52x52
    expect(decodedCrop.width, 52);
    expect(decodedCrop.height, 52);

    final redacted = processor.redactSensitiveRegions(source, payload, blurRadius: 8);
    // Background pixel outside face remains untouched
    expect(redacted.getPixel(5, 5).r, 20);
    // Checkerboard inside face is smoothed by Gaussian blur (no longer pure 255/0)
    final centerPixel = redacted.getPixel(60, 60).r;
    expect(centerPixel, greaterThan(20));
    expect(centerPixel, lessThan(240));
  });

  test('SyncRunner presigns, uploads to R2, and submits evidence idempotently', () async {
    final sha = 'b' * 64;
    final store = InMemoryQueueStore();
    await store.enqueue(
      PendingUpload(
        sha256Hash: sha,
        redactedImagePath: '/tmp/redacted.jpg',
        faceCropPaths: ['/tmp/face_0.jpg'],
        mirageJson: '{"description":"Plaza","objects":[],"ocr":[],"relations":[]}',
      ),
    );

    final calls = <String>[];
    final mockHttp = MockClient((request) async {
      calls.add('${request.method} ${request.url.path}');
      if (request.url.path == '/api/v1/uploads/presign') {
        return http.Response(
          jsonEncode({
            'uploads': [
              {
                'key': 'evidence/$sha/redacted/redacted.jpg',
                'upload_url': 'https://r2.example.invalid/redacted.jpg',
                'content_type': 'image/jpeg',
                'expires_in': 300,
              },
              {
                'key': 'evidence/$sha/crops/face_0.jpg',
                'upload_url': 'https://r2.example.invalid/face_0.jpg',
                'content_type': 'image/jpeg',
                'expires_in': 300,
              },
            ],
          }),
          200,
        );
      }
      if (request.method == 'PUT') {
        return http.Response('', 200);
      }
      if (request.url.path == '/api/v1/evidence') {
        return http.Response(
          jsonEncode({'id': '00000000-0000-0000-0000-000000000001', 'created': true}),
          201,
        );
      }
      return http.Response('Not found', 404);
    });

    final runner = SyncRunner(
      queueStore: store,
      apiClient: GhostLensApiClient(baseUrl: 'https://api.example.invalid', httpClient: mockHttp),
      readFileBytes: (_) async => Uint8List.fromList([1, 2, 3, 4]),
    );

    final synced = await runner.syncPending();
    expect(synced, 1);
    expect(await store.listPending(), isEmpty);
    expect(calls, [
      'POST /api/v1/uploads/presign',
      'PUT /redacted.jpg',
      'PUT /face_0.jpg',
      'POST /api/v1/evidence',
    ]);
  });
}

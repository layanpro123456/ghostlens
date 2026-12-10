import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../models/mirage_models.dart';
import 'local_queue_db.dart';

class PresignedUploadTarget {
  const PresignedUploadTarget({
    required this.key,
    required this.uploadUrl,
    required this.contentType,
  });

  final String key;
  final String uploadUrl;
  final String contentType;

  factory PresignedUploadTarget.fromJson(Map<String, dynamic> json) {
    return PresignedUploadTarget(
      key: json['key'] as String,
      uploadUrl: json['upload_url'] as String,
      contentType: json['content_type'] as String? ?? 'image/jpeg',
    );
  }
}

/// HTTP client connecting GhostLens mobile to FastAPI + Cloudflare R2.
class GhostLensApiClient {
  GhostLensApiClient({
    required this.baseUrl,
    http.Client? httpClient,
  }) : _client = httpClient ?? http.Client();

  final String baseUrl;
  final http.Client _client;

  Future<List<PresignedUploadTarget>> requestPresignedUrls({
    required String sha256Hash,
    required String redactedFilename,
    required List<String> faceCropFilenames,
  }) async {
    final files = <Map<String, String>>[
      {
        'filename': redactedFilename,
        'content_type': 'image/jpeg',
        'kind': 'redacted_image',
      },
      for (final cropName in faceCropFilenames)
        {
          'filename': cropName,
          'content_type': 'image/jpeg',
          'kind': 'face_crop',
        },
    ];

    final uri = Uri.parse('$baseUrl/api/v1/uploads/presign');
    final resp = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'sha256_hash': sha256Hash,
        'files': files,
      }),
    );

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpExceptionWithStatus(resp.statusCode, resp.body);
    }

    final body = jsonDecode(resp.body) as Map<String, dynamic>;
    final uploads = body['uploads'] as List<dynamic>;
    return uploads
        .map((e) => PresignedUploadTarget.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<void> uploadBytesToPresignedUrl({
    required String uploadUrl,
    required String contentType,
    required Uint8List bytes,
  }) async {
    final resp = await _client.put(
      Uri.parse(uploadUrl),
      headers: {'Content-Type': contentType},
      body: bytes,
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpExceptionWithStatus(resp.statusCode, resp.body);
    }
  }

  Future<Map<String, dynamic>> submitEvidence({
    required PendingUpload item,
    required String r2RedactedKey,
    required List<String> r2FaceCropKeys,
  }) async {
    final sanitizedMirage = MiragePayload.fromRawJson(item.mirageJson).toJson();
    final exifJson = item.exifJson;
    final exif = exifJson != null
        ? jsonDecode(MirageJsonSanitizer.sanitize(exifJson))
        : null;

    final body = <String, dynamic>{
      'sha256_hash': item.sha256Hash,
      'r2_redacted_key': r2RedactedKey,
      'r2_face_crop_keys': r2FaceCropKeys,
      if (item.capturedAtIso != null) 'captured_at': item.capturedAtIso,
      if (item.latitude != null && item.longitude != null)
        'location': {'lat': item.latitude, 'lon': item.longitude},
      'mirage_payload': sanitizedMirage,
      if (exif != null) 'exif_metadata': exif,
    };

    final uri = Uri.parse('$baseUrl/api/v1/evidence');
    final resp = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpExceptionWithStatus(resp.statusCode, resp.body);
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  static String basenameOf(String filePath) => p.basename(filePath);
}

class HttpExceptionWithStatus implements Exception {
  const HttpExceptionWithStatus(this.statusCode, this.body);
  final int statusCode;
  final String body;

  @override
  String toString() => 'HTTP $statusCode: $body';
}

import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class PendingUpload {
  const PendingUpload({
    this.id,
    required this.sha256Hash,
    required this.redactedImagePath,
    required this.faceCropPaths,
    required this.mirageJson,
    this.exifJson,
    this.capturedAtIso,
    this.latitude,
    this.longitude,
    this.status = 'pending',
    this.retryCount = 0,
    this.lastError,
  });

  final int? id;
  final String sha256Hash;
  final String redactedImagePath;
  final List<String> faceCropPaths;
  final String mirageJson;
  final String? exifJson;
  final String? capturedAtIso;
  final double? latitude;
  final double? longitude;
  final String status;
  final int retryCount;
  final String? lastError;

  Map<String, dynamic> toRow() => {
        if (id != null) 'id': id,
        'sha256_hash': sha256Hash.toLowerCase(),
        'redacted_image_path': redactedImagePath,
        'face_crop_paths_json': jsonEncode(faceCropPaths),
        'mirage_json': mirageJson,
        'exif_json': exifJson,
        'captured_at': capturedAtIso,
        'latitude': latitude,
        'longitude': longitude,
        'status': status,
        'retry_count': retryCount,
        'last_error': lastError,
      };

  factory PendingUpload.fromRow(Map<String, dynamic> row) {
    final cropsRaw = row['face_crop_paths_json'] as String? ?? '[]';
    final crops = (jsonDecode(cropsRaw) as List<dynamic>).cast<String>();
    return PendingUpload(
      id: row['id'] as int?,
      sha256Hash: row['sha256_hash'] as String,
      redactedImagePath: row['redacted_image_path'] as String,
      faceCropPaths: crops,
      mirageJson: row['mirage_json'] as String,
      exifJson: row['exif_json'] as String?,
      capturedAtIso: row['captured_at'] as String?,
      latitude: (row['latitude'] as num?)?.toDouble(),
      longitude: (row['longitude'] as num?)?.toDouble(),
      status: row['status'] as String? ?? 'pending',
      retryCount: row['retry_count'] as int? ?? 0,
      lastError: row['last_error'] as String?,
    );
  }
}

/// Abstract queue store so WorkManager & UI can be tested without native SQLite.
abstract class UploadQueueStore {
  Future<int> enqueue(PendingUpload item);
  Future<List<PendingUpload>> listPending({int limit = 20});
  Future<void> markSynced(String sha256Hash);
  Future<void> markFailed(String sha256Hash, String error);
}

class LocalQueueDatabase implements UploadQueueStore {
  LocalQueueDatabase._(this._db);

  final Database _db;

  static Future<LocalQueueDatabase> open({String? dbPath}) async {
    final resolvedPath = dbPath ?? p.join(await getDatabasesPath(), 'ghostlens_queue.db');
    final db = await openDatabase(
      resolvedPath,
      version: 1,
      onCreate: (database, version) async {
        await database.execute('''
          CREATE TABLE pending_uploads (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            sha256_hash TEXT UNIQUE NOT NULL,
            redacted_image_path TEXT NOT NULL,
            face_crop_paths_json TEXT NOT NULL,
            mirage_json TEXT NOT NULL,
            exif_json TEXT,
            captured_at TEXT,
            latitude REAL,
            longitude REAL,
            status TEXT NOT NULL DEFAULT 'pending',
            retry_count INTEGER NOT NULL DEFAULT 0,
            last_error TEXT,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
          )
        ''');
        await database.execute(
          'CREATE INDEX idx_pending_status ON pending_uploads (status, created_at)',
        );
      },
    );
    return LocalQueueDatabase._(db);
  }

  @override
  Future<int> enqueue(PendingUpload item) async {
    return _db.insert(
      'pending_uploads',
      item.toRow(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  @override
  Future<List<PendingUpload>> listPending({int limit = 20}) async {
    final rows = await _db.query(
      'pending_uploads',
      where: 'status = ?',
      whereArgs: ['pending'],
      orderBy: 'created_at ASC',
      limit: limit,
    );
    return rows.map(PendingUpload.fromRow).toList(growable: false);
  }

  @override
  Future<void> markSynced(String sha256Hash) async {
    await _db.update(
      'pending_uploads',
      {'status': 'synced', 'last_error': null},
      where: 'sha256_hash = ?',
      whereArgs: [sha256Hash.toLowerCase()],
    );
  }

  @override
  Future<void> markFailed(String sha256Hash, String error) async {
    await _db.rawUpdate(
      '''
      UPDATE pending_uploads
      SET retry_count = retry_count + 1,
          last_error = ?
      WHERE sha256_hash = ?
      ''',
      [error, sha256Hash.toLowerCase()],
    );
  }

  Future<void> close() => _db.close();
}

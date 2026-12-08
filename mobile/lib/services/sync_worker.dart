import 'dart:io';
import 'dart:typed_data';

import 'package:workmanager/workmanager.dart';

import 'ghostlens_api_client.dart';
import 'local_queue_db.dart';

const String ghostLensSyncTaskName = 'io.ghostlens.syncPendingEvidence';

typedef FileBytesLoader = Future<Uint8List> Function(String path);

/// Drains `pending_uploads` by requesting pre-signed R2 URLs, uploading
/// redacted media + face crops directly to R2, and registering evidence metadata.
class SyncRunner {
  SyncRunner({
    required this.queueStore,
    required this.apiClient,
    FileBytesLoader? readFileBytes,
  }) : _readFileBytes = readFileBytes ?? ((path) => File(path).readAsBytes());

  final UploadQueueStore queueStore;
  final GhostLensApiClient apiClient;
  final FileBytesLoader _readFileBytes;

  Future<int> syncPending({int limit = 20}) async {
    final pending = await queueStore.listPending(limit: limit);
    var syncedCount = 0;

    for (final item in pending) {
      try {
        final redactedName = GhostLensApiClient.basenameOf(item.redactedImagePath);
        final cropNames = item.faceCropPaths
            .map(GhostLensApiClient.basenameOf)
            .toList(growable: false);

        final targets = await apiClient.requestPresignedUrls(
          sha256Hash: item.sha256Hash,
          redactedFilename: redactedName,
          faceCropFilenames: cropNames,
        );

        if (targets.length != 1 + item.faceCropPaths.length) {
          throw StateError(
            'Expected ${1 + item.faceCropPaths.length} presigned URLs, got ${targets.length}',
          );
        }

        final redactedBytes = await _readFileBytes(item.redactedImagePath);
        await apiClient.uploadBytesToPresignedUrl(
          uploadUrl: targets.first.uploadUrl,
          contentType: targets.first.contentType,
          bytes: redactedBytes,
        );

        final r2CropKeys = <String>[];
        for (var i = 0; i < item.faceCropPaths.length; i++) {
          final target = targets[i + 1];
          final cropBytes = await _readFileBytes(item.faceCropPaths[i]);
          await apiClient.uploadBytesToPresignedUrl(
            uploadUrl: target.uploadUrl,
            contentType: target.contentType,
            bytes: cropBytes,
          );
          r2CropKeys.add(target.key);
        }

        await apiClient.submitEvidence(
          item: item,
          r2RedactedKey: targets.first.key,
          r2FaceCropKeys: r2CropKeys,
        );

        await queueStore.markSynced(item.sha256Hash);
        syncedCount++;
      } catch (err) {
        await queueStore.markFailed(item.sha256Hash, err.toString());
      }
    }

    return syncedCount;
  }
}

@pragma('vm:entry-point')
void ghostLensWorkmanagerDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task != ghostLensSyncTaskName) return true;
    final baseUrl = inputData?['baseUrl'] as String? ?? 'http://10.0.2.2:8000';
    final db = await LocalQueueDatabase.open();
    try {
      final runner = SyncRunner(
        queueStore: db,
        apiClient: GhostLensApiClient(baseUrl: baseUrl),
      );
      await runner.syncPending();
      return true;
    } finally {
      await db.close();
    }
  });
}

Future<void> scheduleBackgroundSync({required String apiBaseUrl}) async {
  await Workmanager().initialize(ghostLensWorkmanagerDispatcher);
  await Workmanager().registerOneOffTask(
    'ghostlens-sync-once',
    ghostLensSyncTaskName,
    constraints: Constraints(networkType: NetworkType.connected),
    backoffPolicy: BackoffPolicy.exponential,
    backoffPolicyDelay: const Duration(seconds: 15),
    inputData: {'baseUrl': apiBaseUrl},
  );
}

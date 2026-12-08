import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../models/mirage_models.dart';
import '../services/image_processor.dart';
import '../services/local_queue_db.dart';
import '../services/mirage_engine.dart';
import '../services/sync_worker.dart';
import '../widgets/mirage_overlay_canvas.dart';

class CaptureScreen extends StatefulWidget {
  const CaptureScreen({
    super.key,
    required this.mirageEngine,
    required this.queueStore,
    required this.apiBaseUrl,
  });

  final MirageEngine mirageEngine;
  final UploadQueueStore queueStore;
  final String apiBaseUrl;

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  final ImagePicker _picker = ImagePicker();
  final OnDeviceImageProcessor _processor = const OnDeviceImageProcessor();

  String? _imagePath;
  MiragePayload? _payload;
  bool _busy = false;
  String _status = 'Ready (offline-first)';

  Future<void> _pickAndAnalyze(ImageSource source) async {
    final picked = await _picker.pickImage(source: source);
    if (picked == null) return;

    setState(() {
      _busy = true;
      _imagePath = picked.path;
      _payload = null;
      _status = 'Running Mirage on-device CPU...';
    });

    try {
      final payload = await widget.mirageEngine.analyzeImage(picked.path);
      final appDir = await getApplicationDocumentsDirectory();
      final processed = await _processor.processAndSave(
        sourceImagePath: picked.path,
        payload: payload,
        outputDir: appDir,
      );

      await widget.queueStore.enqueue(
        PendingUpload(
          sha256Hash: processed.sha256Hash,
          redactedImagePath: processed.redactedImagePath,
          faceCropPaths: processed.faceCropPaths,
          mirageJson: jsonEncode(payload.toJson()),
          capturedAtIso: DateTime.now().toUtc().toIso8601String(),
        ),
      );

      await scheduleBackgroundSync(apiBaseUrl: widget.apiBaseUrl);

      if (!mounted) return;
      setState(() {
        _payload = payload;
        _status =
            'Queued (${processed.faceCropPaths.length} face crops, redacted)';
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _status = 'Error: $err';
      });
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ghostlens'),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
            child: Text(
              _status,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _imagePath == null
                ? const Center(
                    child: Text('Capture or import an image to analyze offline.'),
                  )
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.file(File(_imagePath!), fit: BoxFit.contain),
                      if (_payload != null) MirageOverlayCanvas(payload: _payload!),
                      if (_busy)
                        const ColoredBox(
                          color: Colors.black45,
                          child: Center(child: CircularProgressIndicator()),
                        ),
                    ],
                  ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _pickAndAnalyze(ImageSource.camera),
                      icon: const Icon(Icons.camera_alt_outlined),
                      label: const Text('Camera'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _pickAndAnalyze(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('Gallery'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

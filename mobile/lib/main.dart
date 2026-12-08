import 'package:flutter/material.dart';

import 'screens/capture_screen.dart';
import 'services/local_queue_db.dart';
import 'services/mirage_engine.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final queueStore = await LocalQueueDatabase.open();
  final mirageEngine = CactusMirageEngine();

  const apiBaseUrl = String.fromEnvironment(
    'GHOSTLENS_API_URL',
    defaultValue: 'http://10.0.2.2:8000',
  );

  runApp(
    GhostLensApp(
      mirageEngine: mirageEngine,
      queueStore: queueStore,
      apiBaseUrl: apiBaseUrl,
    ),
  );
}

class GhostLensApp extends StatelessWidget {
  const GhostLensApp({
    super.key,
    required this.mirageEngine,
    required this.queueStore,
    required this.apiBaseUrl,
  });

  final MirageEngine mirageEngine;
  final UploadQueueStore queueStore;
  final String apiBaseUrl;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GhostLens',
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF00F5D4),
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: CaptureScreen(
        mirageEngine: mirageEngine,
        queueStore: queueStore,
        apiBaseUrl: apiBaseUrl,
      ),
    );
  }
}

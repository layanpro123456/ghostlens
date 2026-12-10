import 'package:flutter_test/flutter_test.dart';
import 'package:ghostlens/main.dart';
import 'package:ghostlens/services/local_queue_db.dart';
import 'package:ghostlens/services/mirage_engine.dart';

class _EmptyQueueStore implements UploadQueueStore {
  @override
  Future<int> enqueue(PendingUpload item) async => 1;

  @override
  Future<List<PendingUpload>> listPending({int limit = 20}) async => const [];

  @override
  Future<void> markFailed(String sha256Hash, String error) async {}

  @override
  Future<void> markSynced(String sha256Hash) async {}
}

void main() {
  testWidgets('GhostLensApp renders capture screen controls', (tester) async {
    await tester.pumpWidget(
      GhostLensApp(
        mirageEngine: StubMirageEngine(),
        queueStore: _EmptyQueueStore(),
        apiBaseUrl: 'http://localhost:8000',
      ),
    );

    expect(find.text('ghostlens'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Gallery'), findsOneWidget);
  });
}

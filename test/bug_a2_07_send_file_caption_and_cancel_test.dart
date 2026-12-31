import 'dart:async';
import 'dart:io';

import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _MediaQueueFakeMatrixService extends FakeMatrixService {
  final StreamController<SendQueueEvent> _sqCtrl =
      StreamController<SendQueueEvent>.broadcast();

  final List<String> detachedTextBodies = [];
  final List<({String roomId, String filename, String? caption})> fileCalls = [];
  final List<({String roomId, String transactionId})> cancelCalls = [];

  Completer<String>? nextFileSendCompleter;
  int _txnCounter = 0;

  @override
  Stream<SendQueueEvent> get sendQueueStream => _sqCtrl.stream;

  void emitSendQueue(SendQueueEvent ev) => _sqCtrl.add(ev);

  @override
  Future<String> sendTextMessage({
    required String roomId,
    required String body,
  }) async {
    detachedTextBodies.add(body);
    return 'text-txn-${++_txnCounter}';
  }

  @override
  Future<String> sendFileAttachment({
    required String roomId,
    required String filePath,
    required String filename,
    required String mimeType,
    String? caption,
  }) async {
    fileCalls.add((roomId: roomId, filename: filename, caption: caption));
    if (nextFileSendCompleter != null) {
      final c = nextFileSendCompleter!;
      nextFileSendCompleter = null;
      return c.future;
    }
    return 'media-txn-${++_txnCounter}';
  }

  @override
  Future<bool> cancelPendingSend({
    required String roomId,
    required String transactionId,
  }) async {
    cancelCalls.add((roomId: roomId, transactionId: transactionId));
    return true;
  }

  @override
  Future<void> dispose() async {
    await _sqCtrl.close();
    await super.dispose();
  }
}

Future<AppController> _buildController(_MediaQueueFakeMatrixService matrix) async {
  final dir = Directory.systemTemp.createTempSync('brisk_a2_07_test_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    storePathResolver: () async => dir.path,
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
  );
  await ctrl.initialize();
  await ctrl.login(
    homeserverUrl: 'https://example.com',
    username: 'alice',
    password: 'pw',
  );
  await ctrl.selectRoom('!dm:example.org');
  return ctrl;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('BUG-A2-07: sendFile passes caption inline, tracks txnId until confirmed, and cancelUpload calls cancelPendingSend', () async {
    final matrix = _MediaQueueFakeMatrixService();
    final ctrl = await _buildController(matrix);
    addTearDown(ctrl.dispose);

    await ctrl.sendFile(
      filePath: '/tmp/photo.jpg',
      filename: 'photo.jpg',
      mimeType: 'image/jpeg',
      caption: '  Sunset at the pier  ',
    );

    // Inline caption passed directly to sendFileAttachment; NO detached sendTextMessage.
    expect(matrix.fileCalls.length, 1);
    expect(matrix.fileCalls.single.caption, 'Sunset at the pier');
    expect(
      matrix.detachedTextBodies,
      isEmpty,
      reason: 'Caption must be sent inline with attachment, not as a detached sendTextMessage',
    );

    // Tracks returned txnId in currentPending and keeps the optimistic bubble keyed to txnId
    // until confirmed by sent_event / real event.
    expect(
      ctrl.currentPending.any((p) => p.localId == 'media-txn-1' && p.isMedia),
      isTrue,
      reason: 'sendFile must track the returned txnId in pending queue',
    );
    expect(
      ctrl.currentMessages.any(
        (m) => m.id == 'media-txn-1' && m.deliveryStatus == DeliveryStatus.sending,
      ),
      isTrue,
      reason: 'Optimistic upload bubble must remain visible keyed by txnId until confirmed',
    );

    // Cancelling after txnId is known must call cancelPendingSend(roomId, txnId).
    ctrl.cancelUpload('media-txn-1');
    await Future<void>.delayed(Duration.zero);
    expect(
      matrix.cancelCalls,
      contains((roomId: '!dm:example.org', transactionId: 'media-txn-1')),
      reason: 'cancelUpload must invoke matrixService.cancelPendingSend with the tracked txnId',
    );
    expect(ctrl.currentPending.any((p) => p.localId == 'media-txn-1'), isFalse);
    expect(ctrl.currentMessages.any((m) => m.id == 'media-txn-1'), isFalse);
  });

  test('BUG-A2-07: cancelUpload by original localId after sendFile completes still calls cancelPendingSend with mapped txnId', () async {
    final matrix = _MediaQueueFakeMatrixService();
    final ctrl = await _buildController(matrix);
    addTearDown(ctrl.dispose);

    final completer = Completer<String>();
    matrix.nextFileSendCompleter = completer;

    final uploadFuture = ctrl.sendFile(
      filePath: '/tmp/doc.pdf',
      filename: 'doc.pdf',
      mimeType: 'application/pdf',
    );
    final originalLocalId =
        ctrl.currentMessages.lastWhere((m) => m.id.startsWith('local-file-')).id;

    completer.complete('media-txn-mapped');
    await uploadFuture;

    // Even if a caller still holds originalLocalId, cancelUpload resolves it to media-txn-mapped.
    ctrl.cancelUpload(originalLocalId);
    await Future<void>.delayed(Duration.zero);
    expect(
      matrix.cancelCalls,
      contains((roomId: '!dm:example.org', transactionId: 'media-txn-mapped')),
    );
    expect(ctrl.currentMessages.any((m) => m.id == 'media-txn-mapped'), isFalse);
  });

  test('BUG-A2-07: cancelUpload while sendFileAttachment is in-flight immediately cancels returned txnId', () async {
    final matrix = _MediaQueueFakeMatrixService();
    final ctrl = await _buildController(matrix);
    addTearDown(ctrl.dispose);

    final completer = Completer<String>();
    matrix.nextFileSendCompleter = completer;

    final uploadFuture = ctrl.sendFile(
      filePath: '/tmp/video.mp4',
      filename: 'video.mp4',
      mimeType: 'video/mp4',
    );

    final localBubble = ctrl.currentMessages.lastWhere((m) => m.id.startsWith('local-file-'));
    // User taps cancel while sendFileAttachment is still in-flight.
    ctrl.cancelUpload(localBubble.id);

    // Now the in-flight sendFileAttachment resolves with a txnId.
    completer.complete('media-txn-inflight');
    await uploadFuture;
    await Future<void>.delayed(Duration.zero);

    expect(
      matrix.cancelCalls,
      contains((roomId: '!dm:example.org', transactionId: 'media-txn-inflight')),
      reason: 'In-flight sendFile cancelled before returning must immediately cancel the returned txnId',
    );
    expect(
      ctrl.currentMessages.any((m) => m.id == 'media-txn-inflight' || m.id == localBubble.id),
      isFalse,
    );
  });

  test('BUG-A2-07: send_event clears tracked upload bubble and sendMediaBatch attaches caption inline', () async {
    final matrix = _MediaQueueFakeMatrixService();
    final ctrl = await _buildController(matrix);
    addTearDown(ctrl.dispose);

    await ctrl.sendMediaBatch(
      items: const [
        (filePath: '/tmp/a.jpg', filename: 'a.jpg', mimeType: 'image/jpeg'),
        (filePath: '/tmp/b.jpg', filename: 'b.jpg', mimeType: 'image/jpeg'),
      ],
      caption: 'Album caption',
    );

    expect(matrix.detachedTextBodies, isEmpty);
    expect(matrix.fileCalls.length, 2);
    expect(matrix.fileCalls[0].caption, 'Album caption');
    expect(matrix.fileCalls[1].caption, isNull);
    expect(ctrl.currentMessages.any((m) => m.id == 'media-txn-1'), isTrue);
    expect(ctrl.currentMessages.any((m) => m.id == 'media-txn-2'), isTrue);

    matrix.emitSendQueue(const SendQueueEvent(
      kind: 'sent_event',
      roomId: '!dm:example.org',
      transactionId: 'media-txn-1',
      eventId: r'$media-ev-1',
    ));
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.currentMessages.any((m) => m.id == 'media-txn-1'), isFalse);
    expect(ctrl.currentPending.any((p) => p.localId == 'media-txn-1'), isFalse);
    expect(ctrl.currentMessages.any((m) => m.id == 'media-txn-2'), isTrue);
  });
}

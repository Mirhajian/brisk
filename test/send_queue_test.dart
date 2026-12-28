import 'dart:async';
import 'dart:io';

import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _SendQueueFakeMatrixService extends FakeMatrixService {
  final StreamController<SendQueueEvent> _sqCtrl =
      StreamController<SendQueueEvent>.broadcast();
  final Map<String, Map<String, List<PendingOutgoing>>> pendingByAccountAndRoom = {};
  String activeAccount = '';
  final List<String> sendTextCalls = [];
  final List<String> sendReplyCalls = [];
  final List<String> retryCalls = [];
  final List<String> cancelCalls = [];
  int _txnSeq = 0;

  @override
  Stream<SendQueueEvent> get sendQueueStream => _sqCtrl.stream;

  void emitSendQueue(SendQueueEvent ev) {
    if (ev.kind == 'sent_event' || ev.kind == 'cancelled_local_event') {
      pendingByAccountAndRoom[activeAccount]?[ev.roomId]
          ?.removeWhere((p) => p.localId == ev.transactionId);
    }
    _sqCtrl.add(ev);
  }

  @override
  Future<String> sendTextMessage({
    required String roomId,
    required String body,
  }) async {
    sendTextCalls.add('$roomId:$body');
    final txnId = 'txn-${++_txnSeq}';
    pendingByAccountAndRoom
        .putIfAbsent(activeAccount, () => {})
        .putIfAbsent(roomId, () => [])
        .add(
          PendingOutgoing(
            localId: txnId,
            roomId: roomId,
            body: body,
            status: PendingSendStatus.sending,
            error: '',
          ),
        );
    return txnId;
  }

  @override
  Future<String> sendReplyMessage({
    required String roomId,
    required String replyToEventId,
    required String body,
  }) async {
    sendReplyCalls.add('$roomId:$replyToEventId:$body');
    return sendTextMessage(roomId: roomId, body: body);
  }

  @override
  Future<List<PendingOutgoing>> listPendingSends(String roomId) async =>
      List<PendingOutgoing>.of(
        pendingByAccountAndRoom[activeAccount]?[roomId] ?? const [],
      );

  @override
  Future<void> retryPendingSend({
    required String roomId,
    required String transactionId,
  }) async {
    retryCalls.add('$roomId:$transactionId');
  }

  @override
  Future<bool> cancelPendingSend({
    required String roomId,
    required String transactionId,
  }) async {
    cancelCalls.add('$roomId:$transactionId');
    pendingByAccountAndRoom[activeAccount]?[roomId]
        ?.removeWhere((p) => p.localId == transactionId);
    return true;
  }

  @override
  Future<void> restoreSession({
    required SessionInfo session,
    required String storePath,
    String? storePassphrase,
  }) async {
    activeAccount = session.userId;
  }

  @override
  Future<List<RoomSummary>> loadRooms() async => const [
        RoomSummary(
          id: '!room1:example.com',
          displayName: 'Room 1',
          lastMessage: '',
          unreadCount: 0,
          isDirect: true,
          isEncrypted: true,
          isAdminRoom: false,
          isPinned: false,
          memberCount: 2,
        ),
      ];

  @override
  Future<void> dispose() async {
    await _sqCtrl.close();
    await super.dispose();
  }
}

SessionInfo _session(String userId) => SessionInfo(
      userId: userId,
      deviceId: 'DEV_${userId.hashCode}',
      homeserverUrl: 'https://example.com',
      serverName: 'example.com',
      accessToken: 'tok_${userId.hashCode}',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('single send path: retry calls retryPendingSend and never re-calls sendTextMessage', () async {
    final matrix = _SendQueueFakeMatrixService();
    final tempDir = await Directory.systemTemp.createTemp('brisk_sq_test_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });
    final storage = InMemorySecureStorage();
    await storage.saveAccount(_session('@alice:example.com'));
    await storage.setActiveAccount('@alice:example.com');

    final ctrl = AppController(
      matrixService: matrix,
      secureStorage: storage,
      appLockService: AppLockService(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
        canEvaluateBiometrics: () async => false,
      ),
      storePathResolver: () async => tempDir.path,
    );
    addTearDown(ctrl.dispose);

    await ctrl.initialize();
    await ctrl.sendMessage('hello durable queue');
    expect(matrix.sendTextCalls.length, equals(1));
    expect(ctrl.currentPending.length, equals(1));
    final pending = ctrl.currentPending.first;
    expect(pending.localId, equals('txn-1'));
    expect(pending.status, equals(PendingSendStatus.sending));

    // Transient recoverable error pauses the queue item.
    matrix.emitSendQueue(const SendQueueEvent(
      kind: 'send_error',
      roomId: '!room1:example.com',
      transactionId: 'txn-1',
      isRecoverable: true,
      status: PendingSendStatus.pausedTransient,
      error: 'connection timed out',
    ));
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.currentPending.first.status, equals(PendingSendStatus.pausedTransient));

    // Retry must use retryPendingSend with the SDK TransactionId — never re-send!
    await ctrl.retryPending(ctrl.currentPending.first);
    expect(matrix.retryCalls, equals(['!room1:example.com:txn-1']));
    expect(matrix.sendTextCalls.length, equals(1));
    expect(ctrl.currentPending.first.status, equals(PendingSendStatus.sending));

    // Permanent wedged error -> failedPermanent -> cancel calls cancelPendingSend.
    matrix.emitSendQueue(const SendQueueEvent(
      kind: 'send_error',
      roomId: '!room1:example.com',
      transactionId: 'txn-1',
      isRecoverable: false,
      status: PendingSendStatus.failedPermanent,
      error: 'M_FORBIDDEN',
    ));
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.currentPending.first.status, equals(PendingSendStatus.failedPermanent));

    ctrl.dismissPending('txn-1');
    await Future<void>.delayed(Duration.zero);
    expect(matrix.cancelCalls, equals(['!room1:example.com:txn-1']));
    expect(ctrl.currentPending, isEmpty);
  });

  test('sent_event clears pending echo and account switch clears queue', () async {
    final matrix = _SendQueueFakeMatrixService();
    final tempDir = await Directory.systemTemp.createTemp('brisk_sq_switch_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });
    final storage = InMemorySecureStorage();
    await storage.saveAccount(_session('@alice:example.com'));
    await storage.saveAccount(_session('@bob:example.com'));
    await storage.setActiveAccount('@alice:example.com');

    final ctrl = AppController(
      matrixService: matrix,
      secureStorage: storage,
      appLockService: AppLockService(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
        canEvaluateBiometrics: () async => false,
      ),
      storePathResolver: () async => tempDir.path,
    );
    addTearDown(ctrl.dispose);

    await ctrl.initialize();
    await ctrl.sendMessage('msg-a');
    expect(ctrl.currentPending.length, equals(1));

    matrix.emitSendQueue(const SendQueueEvent(
      kind: 'sent_event',
      roomId: '!room1:example.com',
      transactionId: 'txn-1',
      eventId: '\$ev1',
    ));
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.currentPending, isEmpty);

    await ctrl.sendMessage('msg-alice-unsent');
    expect(ctrl.currentPending.length, equals(1));

    // Switching to @bob clears @alice's pending queue view (no cross-account leak).
    await ctrl.switchAccount('@bob:example.com');
    expect(ctrl.currentPending, isEmpty);
  });
}

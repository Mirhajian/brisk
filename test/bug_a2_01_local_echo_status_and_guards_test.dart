import 'dart:async';
import 'dart:io';

import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/rust_matrix_service.dart';
import 'package:brisk/src/rust/api/matrix_api.dart' as rust_api;
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _RecordingMatrixService extends FakeMatrixService {
  final List<String> reactedIds = [];
  final List<String> pinnedIds = [];
  final List<String> deletedIds = [];
  final List<String> cancelledTxnIds = [];
  final List<String> markedReadIds = [];

  List<ChatMessage> seededMessages = const [];

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      seededMessages;

  @override
  Future<void> sendReaction({
    required String roomId,
    required String eventId,
    required String emoji,
  }) async {
    reactedIds.add(eventId);
  }

  @override
  Future<void> pinMessage({
    required String roomId,
    required String eventId,
  }) async {
    pinnedIds.add(eventId);
  }

  @override
  Future<void> deleteMessage({
    required String roomId,
    required String eventId,
  }) async {
    deletedIds.add(eventId);
  }

  @override
  Future<bool> cancelPendingSend({
    required String roomId,
    required String transactionId,
  }) async {
    cancelledTxnIds.add(transactionId);
    return true;
  }

  @override
  Future<void> markRead({
    required String roomId,
    required String eventId,
  }) async {
    markedReadIds.add(eventId);
  }

  @override
  Future<void> markReadUpTo({
    required String roomId,
    required String eventId,
  }) async {
    markedReadIds.add(eventId);
  }
}

rust_api.ChatMessageDto _makeDto({
  required String id,
  bool isOwn = true,
  bool isReadByOther = false,
  String? deliveryStatus,
  bool isLocalEcho = false,
  String? sendError,
}) =>
    rust_api.ChatMessageDto(
      id: id,
      roomId: '!dm:example.org',
      senderId: '@me:example.org',
      senderName: 'me',
      body: 'msg $id',
      timestampMs: 1735130200000,
      isOwn: isOwn,
      isReadByOther: isReadByOther,
      isNotice: false,
      isEdited: false,
      reactions: const [],
      readReceipts: const [],
      deliveryStatus: deliveryStatus,
      isLocalEcho: isLocalEcho,
      sendError: sendError,
    );

Future<AppController> _buildController(_RecordingMatrixService matrix) async {
  final dir = Directory.systemTemp.createTempSync('brisk_a2_01_test_');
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

  test('BUG-A2-01: isPendingMessageId classifies local-* and non-\$ txnIds accurately', () {
    expect(isPendingMessageId(''), isTrue);
    expect(isPendingMessageId('local-12345'), isTrue);
    expect(isPendingMessageId('txn-abc-123'), isTrue);
    expect(isPendingMessageId('m1234567890.0'), isTrue);
    expect(isPendingMessageId(r'$serverEvent123'), isFalse);
  });

  test('BUG-A2-01: RustMatrixService.mapMessageDto preserves sending/failed echo status and never fakes sent', () {
    final sendingMsg = RustMatrixService.mapMessageDto(_makeDto(
      id: 'txn-abc-123',
      deliveryStatus: 'sending',
      isLocalEcho: true,
    ));
    expect(sendingMsg.deliveryStatus, DeliveryStatus.sending);
    expect(sendingMsg.isLocalEcho, isTrue);
    expect(sendingMsg.isPendingLocal, isTrue);
    expect(sendingMsg.hasServerEventId, isFalse);

    final failedMsg = RustMatrixService.mapMessageDto(_makeDto(
      id: 'm1234567890.0',
      deliveryStatus: 'failed',
      isLocalEcho: true,
      sendError: 'network down',
    ));
    expect(failedMsg.deliveryStatus, DeliveryStatus.failed);
    expect(failedMsg.isLocalEcho, isTrue);
    expect(failedMsg.sendError, 'network down');
    expect(failedMsg.isPendingLocal, isTrue);

    // Defensive fallback: non-$ txnId without deliveryStatus must NEVER map to DeliveryStatus.sent.
    final fallbackEcho = RustMatrixService.mapMessageDto(_makeDto(
      id: 'txn-no-status',
      deliveryStatus: null,
      isLocalEcho: false,
    ));
    expect(fallbackEcho.deliveryStatus, DeliveryStatus.sending);
    expect(fallbackEcho.isPendingLocal, isTrue);

    // Confirmed server events still map to sent and read cleanly.
    final sentMsg = RustMatrixService.mapMessageDto(_makeDto(
      id: r'$confirmed-1',
      deliveryStatus: 'sent',
      isLocalEcho: false,
    ));
    expect(sentMsg.deliveryStatus, DeliveryStatus.sent);
    expect(sentMsg.hasServerEventId, isTrue);

    final readMsg = RustMatrixService.mapMessageDto(_makeDto(
      id: r'$confirmed-2',
      deliveryStatus: 'sent',
      isReadByOther: true,
      isLocalEcho: false,
    ));
    expect(readMsg.deliveryStatus, DeliveryStatus.read);
    expect(readMsg.hasServerEventId, isTrue);
  });

  test('BUG-A2-01: non-\$ SDK txnId echoes are blocked from reply/edit/react/pin/markRead/server-delete', () async {
    final matrix = _RecordingMatrixService();
    const echoTxn1 = ChatMessage(
      id: 'txn-abc-123',
      roomId: '!dm:example.org',
      senderId: '@me:example.org',
      senderName: 'me',
      body: 'pending sdk echo',
      timestampMs: 1735130200000,
      isOwn: true,
      deliveryStatus: DeliveryStatus.sending,
      isLocalEcho: true,
    );
    const echoTxn2 = ChatMessage(
      id: 'm1234567890.0',
      roomId: '!dm:example.org',
      senderId: '@me:example.org',
      senderName: 'me',
      body: 'failed sdk echo',
      timestampMs: 1735130201000,
      isOwn: true,
      deliveryStatus: DeliveryStatus.failed,
      isLocalEcho: true,
    );
    const confirmedMsg = ChatMessage(
      id: r'$confirmed-ev',
      roomId: '!dm:example.org',
      senderId: '@me:example.org',
      senderName: 'me',
      body: 'confirmed message',
      timestampMs: 1735130199000,
      isOwn: true,
      deliveryStatus: DeliveryStatus.sent,
    );
    matrix.seededMessages = const [confirmedMsg, echoTxn1, echoTxn2];

    final ctrl = await _buildController(matrix);
    addTearDown(ctrl.dispose);
    final room = ctrl.selectedRoom!;

    // 1. Reply & edit must be blocked on non-$ txnId local echoes.
    ctrl.startReply(echoTxn1);
    expect(ctrl.replyingTo, isNull, reason: 'Cannot reply to unsent SDK txnId');

    ctrl.startEdit(echoTxn2);
    expect(ctrl.editingMessage, isNull, reason: 'Cannot edit unsent SDK txnId');

    // 2. React & pin must NOT hit server for non-$ txnId local echoes.
    await ctrl.reactToMessage(echoTxn1, '👍');
    expect(matrix.reactedIds, isEmpty, reason: 'Cannot react to unsent SDK txnId');

    await ctrl.togglePin(room, echoTxn1);
    expect(matrix.pinnedIds, isEmpty, reason: 'Cannot pin unsent SDK txnId');

    // 3. markVisibleMessageRead must ignore non-$ txnId.
    matrix.markedReadIds.clear();
    await ctrl.markVisibleMessageRead(
      roomId: room.id,
      eventId: echoTxn1.id,
      reachedLatest: true,
    );
    expect(matrix.markedReadIds, isEmpty, reason: 'Cannot markRead non-\$ txnId');

    // 4. deleteMessage on a non-$ SDK txnId must cancel the local echo instead of
    //    sending a server redaction request.
    await ctrl.deleteMessage(echoTxn2);
    expect(
      matrix.deletedIds,
      isEmpty,
      reason: 'Deleting an unsent SDK echo must not call server deleteMessage',
    );
    expect(
      matrix.cancelledTxnIds,
      contains('m1234567890.0'),
      reason: 'Deleting an unsent SDK echo must cancel the pending send via cancelPendingSend',
    );

    // 5. Confirmed $eventId messages continue working normally.
    ctrl.startReply(confirmedMsg);
    expect(ctrl.replyingTo?.id, r'$confirmed-ev');
    await ctrl.reactToMessage(confirmedMsg, '🔥');
    expect(matrix.reactedIds, [r'$confirmed-ev']);
    await ctrl.togglePin(room, confirmedMsg);
    expect(matrix.pinnedIds, [r'$confirmed-ev']);
  });
}

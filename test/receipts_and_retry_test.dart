import 'dart:async';
import 'dart:io';

import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _RetryMatrixService extends FakeMatrixService {
  final StreamController<SendQueueEvent> _sqCtrl =
      StreamController<SendQueueEvent>.broadcast();
  bool throwOnSend = false;
  bool throwOnRetry = false;
  int sendCalls = 0;
  int retryCalls = 0;
  int cancelCalls = 0;
  String nextTxnId = 'txn-1';

  @override
  Stream<SendQueueEvent> get sendQueueStream => _sqCtrl.stream;

  void emitSendQueue(SendQueueEvent ev) => _sqCtrl.add(ev);

  @override
  Future<String> sendTextMessage({
    required String roomId,
    required String body,
  }) async {
    sendCalls++;
    if (throwOnSend) {
      throw Exception('offline send error');
    }
    return nextTxnId;
  }

  @override
  Future<void> retryPendingSend({
    required String roomId,
    required String transactionId,
  }) async {
    retryCalls++;
    if (throwOnRetry) {
      throw Exception('still offline');
    }
  }

  @override
  Future<bool> cancelPendingSend({
    required String roomId,
    required String transactionId,
  }) async {
    cancelCalls++;
    return true;
  }

  @override
  Future<void> dispose() async {
    await _sqCtrl.close();
    await super.dispose();
  }
}

Future<AppController> _loggedInController(_RetryMatrixService matrix) async {
  final dir = Directory.systemTemp.createTempSync('brisk_rr_test_');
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

  test('BUG-003: retryPending clears ghost failed bubble and retry_event updates bubble', () async {
    final matrix = _RetryMatrixService();
    final ctrl = await _loggedInController(matrix);
    addTearDown(ctrl.dispose);

    await ctrl.sendMessage('hello retry');
    expect(ctrl.currentPending.length, 1);

    // Server marks it permanently failed.
    matrix.emitSendQueue(const SendQueueEvent(
      kind: 'send_error',
      roomId: '!dm:example.org',
      transactionId: 'txn-1',
      status: PendingSendStatus.failedPermanent,
      error: 'network down',
      isRecoverable: false,
    ));
    await Future<void>.delayed(Duration.zero);
    expect(
      ctrl.currentMessages.lastWhere((m) => m.id == 'txn-1').deliveryStatus,
      DeliveryStatus.failed,
    );

    // User retries: bubble MUST immediately transition back to sending (no ghost failed bubble).
    await ctrl.retryPending(ctrl.currentPending.first);
    expect(matrix.retryCalls, 1);
    expect(
      ctrl.currentMessages.lastWhere((m) => m.id == 'txn-1').deliveryStatus,
      DeliveryStatus.sending,
    );

    // If it fails again and SDK emits retry_event, bubble MUST also clear failed status.
    matrix.emitSendQueue(const SendQueueEvent(
      kind: 'send_error',
      roomId: '!dm:example.org',
      transactionId: 'txn-1',
      status: PendingSendStatus.failedPermanent,
      error: 'still down',
      isRecoverable: false,
    ));
    await Future<void>.delayed(Duration.zero);
    expect(
      ctrl.currentMessages.lastWhere((m) => m.id == 'txn-1').deliveryStatus,
      DeliveryStatus.failed,
    );
    matrix.emitSendQueue(const SendQueueEvent(
      kind: 'retry_event',
      roomId: '!dm:example.org',
      transactionId: 'txn-1',
    ));
    await Future<void>.delayed(Duration.zero);
    expect(
      ctrl.currentMessages.lastWhere((m) => m.id == 'txn-1').deliveryStatus,
      DeliveryStatus.sending,
    );

    // Cancel removes both pending item and optimistic bubble.
    ctrl.dismissPending('txn-1');
    expect(ctrl.currentPending, isEmpty);
    expect(ctrl.currentMessages.any((m) => m.id == 'txn-1'), isFalse);
  });

  test('BUG-003: synchronous send failure inserts into pending queue with failedPermanent', () async {
    final matrix = _RetryMatrixService()..throwOnSend = true;
    final ctrl = await _loggedInController(matrix);
    addTearDown(ctrl.dispose);

    await ctrl.sendMessage('sync fail');
    final pending = ctrl.currentPending;
    expect(pending.length, 1);
    expect(pending.first.status, PendingSendStatus.failedPermanent);
    final bubble = ctrl.currentMessages.lastWhere((m) => m.body == 'sync fail');
    expect(bubble.deliveryStatus, DeliveryStatus.failed);
    expect(pending.first.localId, bubble.id);

    // Dismissing it removes both queue item and bubble (zero ghosts).
    ctrl.dismissPending(pending.first.localId);
    expect(ctrl.currentPending, isEmpty);
    expect(ctrl.currentMessages.any((m) => m.id == bubble.id), isFalse);
  });

  testWidgets('BUG-003: MobileTimelineView renders Retry and Cancel for failed pending send',
      (tester) async {
    final matrix = _RetryMatrixService()..throwOnSend = true;
    final dir = Directory.systemTemp.createTempSync('brisk_rr_widget_');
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
    ctrl.animationsEnabled = false;
    addTearDown(ctrl.dispose);

    await tester.runAsync(() async {
      await ctrl.login(
        homeserverUrl: 'https://example.com',
        username: 'alice',
        password: 'pw',
      );
      await ctrl.selectRoom('!dm:example.org');
      await ctrl.sendMessage('mobile fail test');
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: BriskTheme.build(
          Brightness.dark,
          BriskAccent.azure,
          preset: BriskThemePreset.nightBlue,
        ),
        home: Scaffold(
          body: MobileTimelineView(
            controller: ctrl,
            onBack: () {},
            onOpenProfile: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Retry'), findsOneWidget);
    // Retrying a synchronous local-* failure re-submits once to get a real SDK txnId
    // rather than calling retryPendingSend on a synthetic ID.
    matrix.throwOnSend = false;
    matrix.nextTxnId = 'txn-requeued';
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(matrix.sendCalls, 2);
    expect(matrix.retryCalls, 0);
    expect(ctrl.currentPending.single.localId, 'txn-requeued');
    expect(
      ctrl.currentMessages.lastWhere((m) => m.id == 'txn-requeued').deliveryStatus,
      DeliveryStatus.sending,
    );

    // Dismiss removes pending bar completely and cancels real SDK txnId.
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump();
    expect(ctrl.currentPending, isEmpty);
    expect(matrix.cancelCalls, 1);
  });

  test('BUG-004: DeliveryStatus never emits dead delivered state from backend mapping', () async {
    final matrix = _RetryMatrixService();
    final ctrl = await _loggedInController(matrix);
    addTearDown(ctrl.dispose);

    expect(
      ctrl.currentMessages.every((m) => m.deliveryStatus != DeliveryStatus.delivered),
      isTrue,
    );
  });
}

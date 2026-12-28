import 'dart:async';
import 'dart:io';

import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _SwitchFakeMatrix extends FakeMatrixService {
  final List<({String roomId, bool typing})> typingCalls = [];
  final List<String> restoreCalls = [];
  final List<({String state, String? statusMsg})> myPresenceCalls = [];
  Completer<void>? restoreGate;
  Object? throwOnRestoreForUser;
  int loadRoomsDelayMs = 0;

  @override
  Future<void> sendTyping({required String roomId, required bool typing}) async {
    typingCalls.add((roomId: roomId, typing: typing));
  }

  @override
  Future<void> setMyPresence({required String state, String? statusMsg}) async {
    myPresenceCalls.add((state: state, statusMsg: statusMsg));
  }

  @override
  Future<void> restoreSession({
    required SessionInfo session,
    required String storePath,
    required String storePassphrase,
  }) async {
    restoreCalls.add(session.userId);
    if (throwOnRestoreForUser == session.userId) {
      throw Exception('temporary network error');
    }
    if (restoreGate != null) {
      await restoreGate!.future;
    }
  }

  @override
  Future<List<RoomSummary>> loadRooms() async {
    if (loadRoomsDelayMs > 0) {
      await Future<void>.delayed(Duration(milliseconds: loadRoomsDelayMs));
    }
    return super.loadRooms();
  }
}

Future<AppController> _makeTwoAccountCtrl(_SwitchFakeMatrix matrix) async {
  final dir = Directory.systemTemp.createTempSync('brisk_switch_test_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  final storage = InMemorySecureStorage();
  const alice = SessionInfo(
    userId: '@alice:example.com',
    deviceId: 'ALICE_DEV',
    homeserverUrl: 'https://example.com',
    serverName: 'example.com',
    accessToken: 'alice-tok',
  );
  const bob = SessionInfo(
    userId: '@bob:example.com',
    deviceId: 'BOB_DEV',
    homeserverUrl: 'https://example.com',
    serverName: 'example.com',
    accessToken: 'bob-tok',
  );
  await storage.saveSession(alice);
  await storage.saveSession(bob);
  await storage.setActiveAccount(alice.userId);

  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: storage,
    storePathResolver: () async => dir.path,
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
  );
  ctrl.animationsEnabled = false;
  await ctrl.initialize();
  return ctrl;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('BUG-020: switching accounts stops typing on old account and clears bot timestamps',
      () async {
    final matrix = _SwitchFakeMatrix();
    final ctrl = await _makeTwoAccountCtrl(matrix);
    addTearDown(ctrl.dispose);

    ctrl.markBotThreadSeen('!admin:example.com', 99999);
    ctrl.updateDraft('!dm:example.com', 'half typed draft');
    matrix.typingCalls.clear();
    matrix.restoreCalls.clear();

    await ctrl.switchAccount('@bob:example.com');

    // typing: false MUST fire BEFORE restoring Bob's session.
    expect(
      matrix.typingCalls.any((c) => c.roomId == '!dm:example.com' && c.typing == false),
      isTrue,
    );
    expect(ctrl.lastSeenBotTsForRoom('!admin:example.com'), 0);
    expect(ctrl.session?.userId, '@bob:example.com');
    expect(ctrl.authPhase, AuthPhase.loggedIn);
  });

  test('BUG-020: transient restoreSession failure rolls back cleanly to previous account',
      () async {
    final matrix = _SwitchFakeMatrix()..throwOnRestoreForUser = '@bob:example.com';
    final ctrl = await _makeTwoAccountCtrl(matrix);
    addTearDown(ctrl.dispose);

    expect(ctrl.session?.userId, '@alice:example.com');
    expect(ctrl.authPhase, AuthPhase.loggedIn);

    await ctrl.switchAccount('@bob:example.com');

    // Must NOT drop user to loggedOut login screen on transient switch failure!
    expect(ctrl.authPhase, AuthPhase.loggedIn);
    expect(ctrl.session?.userId, '@alice:example.com');
    expect(ctrl.isSwitchingAccount, isFalse);
    expect(ctrl.sendError, isNotNull);
  });

  test('BUG-020: rapid A -> B -> A switch drops stale completion cleanly', () async {
    final matrix = _SwitchFakeMatrix();
    final ctrl = await _makeTwoAccountCtrl(matrix);
    addTearDown(ctrl.dispose);

    final gate = Completer<void>();
    matrix.restoreGate = gate;

    final firstSwitch = ctrl.switchAccount('@bob:example.com');
    await Future<void>.delayed(const Duration(milliseconds: 5));

    // User immediately switches back to Alice before Bob finishes restoring.
    matrix.restoreGate = null;
    final secondSwitch = ctrl.switchAccount('@alice:example.com');
    gate.complete();
    await Future.wait([firstSwitch, secondSwitch]);

    expect(ctrl.session?.userId, '@alice:example.com');
    expect(ctrl.authPhase, AuthPhase.loggedIn);
    expect(ctrl.isSwitchingAccount, isFalse);
  });
}

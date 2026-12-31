import 'dart:io';

import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/presence_store.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _PresenceSpyMatrix extends FakeMatrixService {
  final List<({String state, String? statusMsg})> presenceCalls = [];
  final List<({String roomId, bool typing})> typingCalls = [];
  bool throwPresenceUnsupported = false;

  @override
  Future<void> setMyPresence({required String state, String? statusMsg}) async {
    presenceCalls.add((state: state, statusMsg: statusMsg));
    if (throwPresenceUnsupported) {
      throw Exception('M_UNRECOGNIZED: 404 presence disabled');
    }
  }

  @override
  Future<void> sendTyping({required String roomId, required bool typing}) async {
    typingCalls.add((roomId: roomId, typing: typing));
  }
}

Future<AppController> _makeTwoAccountCtrl(_PresenceSpyMatrix matrix) async {
  final dir = Directory.systemTemp.createTempSync('brisk_a2_19_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  final storage = InMemorySecureStorage();
  const alice = SessionInfo(
    userId: '@alice:example.org',
    deviceId: 'ALICE_DEV',
    homeserverUrl: 'https://example.com',
    serverName: 'example.org',
    accessToken: 'alice-tok',
  );
  const bob = SessionInfo(
    userId: '@bob:example.org',
    deviceId: 'BOB_DEV',
    homeserverUrl: 'https://example.com',
    serverName: 'example.org',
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
  addTearDown(ctrl.dispose);
  return ctrl;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'BUG-A2-19: updateMyStatus honors LastSeenPrivacy.nobody and never broadcasts online',
    () async {
      final matrix = _PresenceSpyMatrix();
      final ctrl = await _makeTwoAccountCtrl(matrix);

      await ctrl.updateLastSeenPrivacy(LastSeenPrivacy.nobody);
      expect(ctrl.presenceStore.lastSeenPrivacy, LastSeenPrivacy.nobody);
      matrix.presenceCalls.clear();

      await ctrl.updateMyStatus('☕', 'Focus');
      await Future<void>.delayed(Duration.zero);

      expect(
        matrix.presenceCalls.any((c) => c.state == 'online'),
        isFalse,
        reason: 'updateMyStatus must NOT broadcast state: online when LastSeenPrivacy.nobody is active',
      );
      expect(matrix.presenceCalls, isNotEmpty);
      expect(matrix.presenceCalls.last.state, 'offline');
      expect(matrix.presenceCalls.last.statusMsg, '☕ Focus');
    },
  );

  test(
    'BUG-A2-19: updateMyStatus broadcasts online when LastSeenPrivacy is everybody',
    () async {
      final matrix = _PresenceSpyMatrix();
      final ctrl = await _makeTwoAccountCtrl(matrix);

      await ctrl.updateLastSeenPrivacy(LastSeenPrivacy.everybody);
      matrix.presenceCalls.clear();

      await ctrl.updateMyStatus('☕', 'Focus');
      await Future<void>.delayed(Duration.zero);

      expect(matrix.presenceCalls.length, 1);
      expect(matrix.presenceCalls.single.state, 'online');
      expect(matrix.presenceCalls.single.statusMsg, '☕ Focus');
    },
  );

  test(
    'BUG-A2-19: updateMyStatus suppresses presence broadcast if account switched mid-call',
    () async {
      final matrix = _PresenceSpyMatrix();
      final ctrl = await _makeTwoAccountCtrl(matrix);
      matrix.presenceCalls.clear();

      // Start updateMyStatus and immediately switch account before setMyStatus finishes.
      final statusFuture = ctrl.updateMyStatus('☕', 'Focus');
      final switchFuture = ctrl.switchAccount('@bob:example.org');
      await Future.wait([statusFuture, switchFuture]);

      // Must NOT send Alice's statusMsg to Bob's session!
      expect(
        matrix.presenceCalls.any((c) => c.statusMsg == '☕ Focus'),
        isFalse,
        reason: 'Stale updateMyStatus must not broadcast statusMsg after account switch',
      );
    },
  );
}

import 'dart:async';
import 'dart:io';

import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/matrix_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _OfflineMarkReadMatrix extends FakeMatrixService {
  final StreamController<SyncConnectionState> _syncCtrl =
      StreamController<SyncConnectionState>.broadcast();
  final StreamController<List<RoomSummary>> _roomsCtrl =
      StreamController<List<RoomSummary>>.broadcast();
  final StreamController<List<ChatMessage>> _msgsCtrl =
      StreamController<List<ChatMessage>>.broadcast();

  bool offline = false;
  final List<({String roomId, String eventId})> markReadAttempts = [];
  final List<({String roomId, String eventId})> markReadSuccesses = [];

  List<RoomSummary> currentRooms = [
    const RoomSummary(
      id: '!other:example.org',
      displayName: 'General',
      lastMessage: 'welcome',
      unreadCount: 0,
      isDirect: false,
      isEncrypted: false,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 3,
      lastTimestampMs: 1735400005000,
    ),
    const RoomSummary(
      id: '!dm:example.org',
      displayName: 'Bob',
      lastMessage: 'hello',
      unreadCount: 2,
      isDirect: true,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 2,
      lastTimestampMs: 1735400000000,
    ),
  ];

  List<ChatMessage> roomMessages = const [
    ChatMessage(
      id: r'$ev1',
      roomId: '!dm:example.org',
      senderId: '@bob:example.org',
      senderName: 'Bob',
      body: 'first',
      timestampMs: 1735400000000,
      isOwn: false,
    ),
    ChatMessage(
      id: r'$ev2',
      roomId: '!dm:example.org',
      senderId: '@bob:example.org',
      senderName: 'Bob',
      body: 'second',
      timestampMs: 1735400001000,
      isOwn: false,
    ),
  ];

  @override
  Stream<SyncConnectionState> get syncStateStream => _syncCtrl.stream;

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) => _msgsCtrl.stream;

  void emitSyncState(SyncConnectionState state) => _syncCtrl.add(state);

  void emitMessages(List<ChatMessage> msgs) {
    roomMessages = msgs;
    _msgsCtrl.add(msgs);
  }

  @override
  Future<void> startSync() async {
    _syncCtrl.add(SyncConnectionState.syncing);
    _roomsCtrl.add(currentRooms);
  }

  @override
  Future<List<RoomSummary>> loadRooms() async => currentRooms;

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      roomMessages;

  @override
  Future<void> markRead({required String roomId, required String eventId}) async {
    markReadAttempts.add((roomId: roomId, eventId: eventId));
    if (offline) {
      throw Exception('network is unreachable');
    }
    markReadSuccesses.add((roomId: roomId, eventId: eventId));
    currentRooms = [
      for (final r in currentRooms)
        if (r.id == roomId)
          r.copyWith(unreadCount: 0, ownLastReadEventId: eventId)
        else
          r,
    ];
  }

  @override
  Future<void> dispose() async {
    await _syncCtrl.close();
    await _roomsCtrl.close();
    await _msgsCtrl.close();
    await super.dispose();
  }
}

Future<AppController> _makeController(_OfflineMarkReadMatrix matrix) async {
  final dir = Directory.systemTemp.createTempSync('brisk_a2_06_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  final storage = InMemorySecureStorage();
  const alice = SessionInfo(
    userId: '@alice:example.org',
    deviceId: 'ALICE_DEV',
    homeserverUrl: 'https://example.org',
    serverName: 'example.org',
    accessToken: 'alice-tok',
  );
  const bob = SessionInfo(
    userId: '@bob:example.org',
    deviceId: 'BOB_DEV',
    homeserverUrl: 'https://example.org',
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
    'BUG-A2-06: failed offline markRead queues and automatically retries when sync reconnects',
    () async {
      final matrix = _OfflineMarkReadMatrix();
      final ctrl = await _makeController(matrix);
      ctrl.deselectRoom();
      matrix.markReadAttempts.clear();
      matrix.markReadSuccesses.clear();

      // Go offline before reading the room.
      matrix.offline = true;
      matrix.emitSyncState(SyncConnectionState.connecting);
      await Future<void>.delayed(Duration.zero);

      await ctrl.selectRoom('!dm:example.org');
      await ctrl.markVisibleMessageRead(
        roomId: '!dm:example.org',
        eventId: r'$ev2',
        reachedLatest: true,
      );
      expect(matrix.markReadAttempts, isNotEmpty);
      expect(matrix.markReadSuccesses, isEmpty);

      // User leaves the room while still offline.
      ctrl.deselectRoom();
      matrix.markReadAttempts.clear();

      // Network comes back and sync reconnects -> queued markRead MUST auto-flush!
      matrix.offline = false;
      matrix.emitSyncState(SyncConnectionState.syncing);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(matrix.markReadSuccesses.length, 1,
          reason: 'Queued offline markRead must automatically retry on sync reconnect');
      expect(matrix.markReadSuccesses.single.roomId, '!dm:example.org');
      expect(matrix.markReadSuccesses.single.eventId, r'$ev2');
      expect(ctrl.filteredRooms.firstWhere((r) => r.id == '!dm:example.org').unreadCount, 0);
    },
  );

  test(
    'BUG-A2-06: multiple offline markRead failures in same room coalesce to latest eventId on reconnect',
    () async {
      final matrix = _OfflineMarkReadMatrix();
      final ctrl = await _makeController(matrix);

      matrix.offline = true;
      matrix.emitSyncState(SyncConnectionState.error);
      await Future<void>.delayed(Duration.zero);

      await ctrl.selectRoom('!dm:example.org');
      await Future<void>.delayed(Duration.zero);
      // Explicitly read $ev1 while offline -> fails & queues $ev1.
      await ctrl.markVisibleMessageRead(
        roomId: '!dm:example.org',
        eventId: r'$ev1',
        reachedLatest: true,
      );
      // Then read newer $ev2 while offline -> fails & coalesces to $ev2.
      await ctrl.markVisibleMessageRead(
        roomId: '!dm:example.org',
        eventId: r'$ev2',
        reachedLatest: true,
      );
      // Now a third message $ev3 arrives and user reads it offline -> coalesces to $ev3.
      matrix.emitMessages([
        ...matrix.roomMessages,
        const ChatMessage(
          id: r'$ev3',
          roomId: '!dm:example.org',
          senderId: '@bob:example.org',
          senderName: 'Bob',
          body: 'third',
          timestampMs: 1735400002000,
          isOwn: false,
        ),
      ]);
      await Future<void>.delayed(Duration.zero);
      await ctrl.markVisibleMessageRead(
        roomId: '!dm:example.org',
        eventId: r'$ev3',
        reachedLatest: true,
      );

      ctrl.deselectRoom();
      matrix.markReadAttempts.clear();
      matrix.markReadSuccesses.clear();

      // Reconnect -> ONLY the latest coalesced eventId ($ev3) should be flushed!
      matrix.offline = false;
      matrix.emitSyncState(SyncConnectionState.syncing);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(matrix.markReadAttempts.length, 1);
      expect(matrix.markReadSuccesses.length, 1);
      expect(matrix.markReadSuccesses.single.roomId, '!dm:example.org');
      expect(matrix.markReadSuccesses.single.eventId, r'$ev3');
    },
  );

  test(
    'BUG-A2-06: pending markRead queue is isolated per account on switch and cleared on logout',
    () async {
      final matrix = _OfflineMarkReadMatrix();
      final ctrl = await _makeController(matrix);

      // Queue offline markRead on Alice.
      ctrl.deselectRoom();
      matrix.markReadAttempts.clear();
      matrix.markReadSuccesses.clear();
      matrix.offline = true;
      await ctrl.selectRoom('!dm:example.org');
      await ctrl.markVisibleMessageRead(
        roomId: '!dm:example.org',
        eventId: r'$ev2',
        reachedLatest: true,
      );
      expect(matrix.markReadAttempts, isNotEmpty);
      expect(matrix.markReadSuccesses, isEmpty);
      ctrl.deselectRoom();
      matrix.markReadAttempts.clear();
      matrix.markReadSuccesses.clear();

      // Switch to Bob while network recovers: Alice's pending markRead must NOT run on Bob!
      matrix.offline = false;
      // Bob has no unread rooms; avoid auto-selecting !dm on Bob.
      final savedRooms = List<RoomSummary>.of(matrix.currentRooms);
      matrix.currentRooms = [savedRooms.first];
      await ctrl.switchAccount('@bob:example.org');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        matrix.markReadSuccesses.where((c) => c.roomId == '!dm:example.org'),
        isEmpty,
        reason: 'Alice pending markRead must not flush under Bob account',
      );

      // Switch back to Alice -> Alice's queued markRead restores and flushes on Alice's sync!
      matrix.currentRooms = savedRooms;
      matrix.markReadSuccesses.clear();
      await ctrl.switchAccount('@alice:example.org');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        matrix.markReadSuccesses.where((c) => c.roomId == '!dm:example.org').length,
        1,
      );
      expect(
        matrix.markReadSuccesses.firstWhere((c) => c.roomId == '!dm:example.org').eventId,
        r'$ev2',
      );

      // Verify logout clears any queued markRead so it does not leak after sign-out.
      ctrl.deselectRoom();
      matrix.offline = true;
      await ctrl.markRoomRead('!dm:example.org');
      await ctrl.logout();
      matrix.offline = false;
      matrix.markReadSuccesses.clear();
      matrix.emitSyncState(SyncConnectionState.syncing);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        matrix.markReadSuccesses.where((c) => c.roomId == '!dm:example.org'),
        isEmpty,
      );
    },
  );
}

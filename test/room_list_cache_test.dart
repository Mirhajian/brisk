import 'dart:async';
import 'dart:io';

import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _RoomCacheMatrixService extends FakeMatrixService {
  final Map<String, List<RoomSummary>> roomsByAccount = {};
  String? activeAccountId;
  final StreamController<List<RoomSummary>> _roomsStreamCtrl =
      StreamController<List<RoomSummary>>.broadcast();

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsStreamCtrl.stream;

  void pushRooms(List<RoomSummary> rooms) {
    if (activeAccountId != null) {
      roomsByAccount[activeAccountId!] = rooms;
    }
    _roomsStreamCtrl.add(rooms);
  }

  @override
  Future<void> restoreSession({
    required SessionInfo session,
    required String storePath,
    String? storePassphrase,
  }) async {
    activeAccountId = session.userId;
  }

  @override
  Future<List<RoomSummary>> loadRooms() async =>
      List<RoomSummary>.of(roomsByAccount[activeAccountId] ?? const []);

  @override
  Future<void> dispose() async {
    await _roomsStreamCtrl.close();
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

RoomSummary _room({
  required String id,
  required String displayName,
  String lastMessage = '',
  int unreadCount = 0,
  bool isDirect = false,
  bool isEncrypted = true,
  bool isInvite = false,
  int? lastTimestampMs,
  String? directPeerUserId,
}) =>
    RoomSummary(
      id: id,
      displayName: displayName,
      lastMessage: lastMessage,
      unreadCount: unreadCount,
      isDirect: isDirect,
      isEncrypted: isEncrypted,
      isAdminRoom: false,
      isPinned: false,
      isInvite: isInvite,
      memberCount: 2,
      lastTimestampMs: lastTimestampMs,
      directPeerUserId: directPeerUserId,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('BUG-006: AppController.directPeerUserId prefers RoomSummary.directPeerUserId without loaded members', () async {
    final matrix = _RoomCacheMatrixService();
    const alice = '@alice:example.com';
    const peer = '@charlie:example.com';
    matrix.roomsByAccount[alice] = [
      _room(
        id: '!dm1:example.com',
        displayName: 'Charlie',
        isDirect: true,
        directPeerUserId: peer,
        lastTimestampMs: 200,
      ),
      _room(
        id: '!grp1:example.com',
        displayName: 'Team',
        isDirect: false,
        directPeerUserId: peer,
        lastTimestampMs: 100,
      ),
    ];

    final tempDir = await Directory.systemTemp.createTemp('brisk_room_cache_test_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });
    final storage = InMemorySecureStorage();
    await storage.saveAccount(_session(alice));
    await storage.setActiveAccount(alice);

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

    final dm = ctrl.allRooms.firstWhere((r) => r.id == '!dm1:example.com');
    final grp = ctrl.allRooms.firstWhere((r) => r.id == '!grp1:example.com');
    expect(ctrl.directPeerUserId(dm), equals(peer));
    // Groups never return a direct peer ID even if populated.
    expect(ctrl.directPeerUserId(grp), isNull);
  });

  test('handles new/left rooms, unread counts, deterministic ordering, and account switching isolation', () async {
    final matrix = _RoomCacheMatrixService();
    const alice = '@alice:example.com';
    const bob = '@bob:example.com';
    matrix.roomsByAccount[alice] = [
      _room(
        id: '!a1:example.com',
        displayName: 'Alice Older',
        lastMessage: 'old',
        unreadCount: 2,
        lastTimestampMs: 100,
      ),
      _room(
        id: '!a2:example.com',
        displayName: 'Alice Newer',
        lastMessage: 'new',
        unreadCount: 0,
        lastTimestampMs: 300,
      ),
    ];
    matrix.roomsByAccount[bob] = [
      _room(
        id: '!b1:example.com',
        displayName: 'Bob Invite',
        lastMessage: 'Wants to chat with you',
        unreadCount: 1,
        isDirect: true,
        isInvite: true,
        directPeerUserId: '@dana:example.com',
        lastTimestampMs: 50,
      ),
    ];

    final tempDir = await Directory.systemTemp.createTemp('brisk_room_cache_switch_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });
    final storage = InMemorySecureStorage();
    await storage.saveAccount(_session(alice));
    await storage.saveAccount(_session(bob));
    await storage.setActiveAccount(alice);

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
    expect(ctrl.filteredRooms.map((r) => r.id).toList(), equals(['!a2:example.com', '!a1:example.com']));
    expect(ctrl.totalUnreadCount, equals(2));

    // Push a room update: !a1 gets newer message & unread=5, !a3 added, !a2 left.
    matrix.pushRooms([
      _room(
        id: '!a1:example.com',
        displayName: 'Alice Older',
        lastMessage: 'latest',
        unreadCount: 5,
        lastTimestampMs: 900,
      ),
      _room(
        id: '!a3:example.com',
        displayName: 'Alice Newest',
        lastMessage: 'hi',
        unreadCount: 1,
        lastTimestampMs: 500,
      ),
    ]);
    await Future<void>.delayed(Duration.zero);

    expect(ctrl.filteredRooms.map((r) => r.id).toList(), equals(['!a1:example.com', '!a3:example.com']));
    expect(ctrl.totalUnreadCount, equals(6));

    // Switch to @bob — @alice's rooms must never leak into @bob.
    await ctrl.switchAccount(bob);
    expect(ctrl.filteredRooms.map((r) => r.id).toList(), equals(['!b1:example.com']));
    expect(ctrl.totalUnreadCount, equals(1));
    expect(ctrl.directPeerUserId(ctrl.allRooms.first), equals('@dana:example.com'));
  });
}

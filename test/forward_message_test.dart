import 'dart:async';
import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _ForwardFaultMatrixService extends FakeMatrixService {
  final _roomsCtrl = StreamController<List<RoomSummary>>.broadcast();
  List<RoomSummary> _rooms = const [];
  final Set<String> failingRoomIds = {};
  final List<({String targetRoomId, String body, String sourceSender})>
      forwardCalls = [];
  final List<({String roomId, String body})> textCalls = [];

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Future<List<RoomSummary>> loadRooms() async => _rooms;

  void emitRooms(List<RoomSummary> rooms) {
    _rooms = rooms;
    _roomsCtrl.add(rooms);
  }

  @override
  Future<String> sendTextMessage({
    required String roomId,
    required String body,
    String? replyToEventId,
  }) async {
    if (failingRoomIds.contains(roomId)) {
      throw Exception('sendTextMessage failed for $roomId');
    }
    textCalls.add((roomId: roomId, body: body));
    return '\$txt_${textCalls.length}';
  }

  @override
  Future<String> forwardMessage({
    required String targetRoomId,
    required String body,
    required String sourceSender,
    String? sourceRoom,
    String? mediaKind,
    String? mediaFilename,
    String? mediaSourceJson,
  }) async {
    if (failingRoomIds.contains(targetRoomId)) {
      throw Exception('forwardMessage failed for $targetRoomId');
    }
    forwardCalls.add((
      targetRoomId: targetRoomId,
      body: body,
      sourceSender: sourceSender,
    ));
    return '\$fwd_${forwardCalls.length}';
  }

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async {
    return SessionInfo(
      userId: '@$username:example.org',
      deviceId: 'DEV1',
      homeserverUrl: homeserverUrl,
      serverName: 'example.org',
      accessToken: 'tok_$username',
    );
  }
}

AppController _makeController(_ForwardFaultMatrixService matrix) =>
    AppController(
      matrixService: matrix,
      secureStorage: InMemorySecureStorage(),
      storePathResolver: () async =>
          '${Directory.systemTemp.path}/brisk_forward_fault_test',
      appLockService: AppLockService(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
        canEvaluateBiometrics: () async => false,
      ),
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('BUG-A2-09: partial target failure does not abort remaining forward targets',
      () async {
    final matrix = _ForwardFaultMatrixService();
    matrix.failingRoomIds.add('!room1:example.org');

    final ctrl = _makeController(matrix);
    addTearDown(ctrl.dispose);

    await ctrl.initialize();
    await ctrl.login(
      homeserverUrl: 'https://example.org',
      username: 'alice',
      password: 'pw',
    );

    matrix.emitRooms(const [
      RoomSummary(
        id: '!src:example.org',
        displayName: 'Source Room',
        lastMessage: 'Hi',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 3,
      ),
      RoomSummary(
        id: '!room1:example.org',
        displayName: 'Broken Target',
        lastMessage: '',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
      ),
      RoomSummary(
        id: '!room2:example.org',
        displayName: 'Healthy Target A',
        lastMessage: '',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
      ),
      RoomSummary(
        id: '!room3:example.org',
        displayName: 'Healthy Target B',
        lastMessage: '',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
      ),
    ]);
    await Future<void>.delayed(Duration.zero);

    const msg = ChatMessage(
      id: '\$m1',
      roomId: '!src:example.org',
      senderId: '@bob:example.org',
      senderName: 'Bob',
      body: 'Forward me everywhere',
      timestampMs: 1735130400000,
      isOwn: false,
    );

    final failed = await ctrl.forwardMessageToTargets(
      message: msg,
      targetRoomIds: const [
        '!room1:example.org',
        '!room2:example.org',
        '!room3:example.org',
      ],
    );

    // Target #1 failed, but targets #2 and #3 MUST still receive the message.
    expect(failed, ['!room1:example.org']);
    expect(
      matrix.forwardCalls.map((c) => c.targetRoomId).toList(),
      ['!room2:example.org', '!room3:example.org'],
    );
    expect(ctrl.sendError, isNotNull);
    expect(ctrl.sendError, contains('Broken Target'));

    // Subsequent clean forward clears sendError.
    matrix.failingRoomIds.clear();
    final failedSecond = await ctrl.forwardMessageToTargets(
      message: msg,
      targetRoomIds: const ['!room2:example.org'],
    );
    expect(failedSecond, isEmpty);
    expect(ctrl.sendError, isNull);
  });

  test('BUG-A2-09: hideSender media forward passes empty sourceSender and isolates failures',
      () async {
    final matrix = _ForwardFaultMatrixService();
    matrix.failingRoomIds.add('!room2:example.org');

    final ctrl = _makeController(matrix);
    addTearDown(ctrl.dispose);

    await ctrl.initialize();
    await ctrl.login(
      homeserverUrl: 'https://example.org',
      username: 'alice',
      password: 'pw',
    );
    ctrl.setLanguage(AppLanguage.fa);

    matrix.emitRooms(const [
      RoomSummary(
        id: '!room1:example.org',
        displayName: 'اتاق اول',
        lastMessage: '',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
      ),
      RoomSummary(
        id: '!room2:example.org',
        displayName: 'اتاق خراب',
        lastMessage: '',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
      ),
      RoomSummary(
        id: '!room3:example.org',
        displayName: 'اتاق سوم',
        lastMessage: '',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
      ),
    ]);
    await Future<void>.delayed(Duration.zero);

    const mediaMsg = ChatMessage(
      id: '\$m2',
      roomId: '!src:example.org',
      senderId: '@bob:example.org',
      senderName: 'Bob',
      body: 'secret.png',
      timestampMs: 1735130400000,
      isOwn: false,
      mediaKind: 'image',
      mediaFilename: 'secret.png',
      mediaSourceJson: '{"url":"mxc://example.org/abc"}',
    );

    final failed = await ctrl.forwardMessageToTargets(
      message: mediaMsg,
      targetRoomIds: const [
        '!room1:example.org',
        '!room2:example.org',
        '!room3:example.org',
      ],
      hideSender: true,
    );

    expect(failed, ['!room2:example.org']);
    expect(
      matrix.forwardCalls.map((c) => c.targetRoomId).toList(),
      ['!room1:example.org', '!room3:example.org'],
    );
    expect(
      matrix.forwardCalls.every((c) => c.sourceSender.isEmpty),
      isTrue,
    );
    expect(ctrl.sendError, isNotNull);
    expect(ctrl.sendError, contains('اتاق خراب'));
    expect(ctrl.sendError, contains('ناموفق'));
  });
}

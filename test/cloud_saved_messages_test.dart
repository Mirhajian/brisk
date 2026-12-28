import 'dart:async';
import 'dart:io';

import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/legacy_saved_messages_cleanup.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _CloudSavedMatrixService extends FakeMatrixService {
  final _cloudRoomsCtrl = StreamController<List<RoomSummary>>.broadcast();
  List<RoomSummary> _cloudRooms = const [];
  final Map<String, String> savedRoomByAccount = {};
  final List<({String targetRoomId, String body, String sourceSender})>
      forwardCalls = [];
  String activeAccount = '@alice:example.org';
  int ensureCalls = 0;

  @override
  Stream<List<RoomSummary>> get roomsStream => _cloudRoomsCtrl.stream;

  @override
  Future<List<RoomSummary>> loadRooms() async => _cloudRooms;

  void emitRooms(List<RoomSummary> rooms) {
    _cloudRooms = rooms;
    _cloudRoomsCtrl.add(rooms);
  }

  @override
  Future<String?> getSavedMessagesRoomId() async =>
      savedRoomByAccount[activeAccount];

  @override
  Future<String> ensureSavedMessagesRoom() async {
    ensureCalls++;
    return savedRoomByAccount.putIfAbsent(
      activeAccount,
      () => '!saved_${activeAccount.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_')}',
    );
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
    activeAccount = '@$username:example.org';
    return SessionInfo(
      userId: activeAccount,
      deviceId: 'DEV1',
      homeserverUrl: homeserverUrl,
      serverName: 'example.org',
      accessToken: 'tok_$username',
    );
  }

  @override
  Future<void> restoreSession({
    required SessionInfo session,
    required String storePath,
    required String storePassphrase,
  }) async {
    activeAccount = session.userId;
  }
}

AppController _makeController(_CloudSavedMatrixService matrix) => AppController(
      matrixService: matrix,
      secureStorage: InMemorySecureStorage(),
      storePathResolver: () async =>
          '${Directory.systemTemp.path}/brisk_cloud_saved_test',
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

  group('Cloud Saved Messages', () {
    test('resolves cloud room, hides duplicate row, and opens it directly',
        () async {
      final matrix = _CloudSavedMatrixService();
      final ctrl = _makeController(matrix);
      addTearDown(ctrl.dispose);

      await ctrl.initialize();
      await ctrl.login(
        homeserverUrl: 'https://example.org',
        username: 'alice',
        password: 'pw',
      );
      final savedId = await ctrl.ensureSavedMessagesRoom();
      expect(savedId, isNotNull);
      expect(matrix.ensureCalls, 1);

      // Emit a room list containing both the cloud Saved Messages room and a normal DM.
      matrix.emitRooms([
        RoomSummary(
          id: savedId!,
          displayName: 'Saved Messages',
          lastMessage: 'My encrypted note',
          unreadCount: 0,
          isDirect: true,
          isEncrypted: true,
          isAdminRoom: false,
          isPinned: false,
          memberCount: 1,
        ),
        const RoomSummary(
          id: '!dm:example.org',
          displayName: 'Bob',
          lastMessage: 'Hi',
          unreadCount: 0,
          isDirect: true,
          isEncrypted: true,
          isAdminRoom: false,
          isPinned: false,
          memberCount: 2,
        ),
      ]);
      await Future<void>.delayed(Duration.zero);

      // Regular filteredRooms must NOT duplicate the Saved Messages room.
      expect(ctrl.filteredRooms.map((r) => r.id), ['!dm:example.org']);
      expect(ctrl.savedMessagesRoom?.id, savedId);
      expect(ctrl.savedMessagesRoom?.lastMessage, 'My encrypted note');

      final opened = await ctrl.openSavedMessages();
      expect(opened, isTrue);
      expect(ctrl.selectedRoomId, savedId);
      expect(ctrl.showingSavedMessages, isTrue);
    });

    test('forwards message to cloud Saved Messages room', () async {
      final matrix = _CloudSavedMatrixService();
      final ctrl = _makeController(matrix);
      addTearDown(ctrl.dispose);

      await ctrl.initialize();
      await ctrl.login(
        homeserverUrl: 'https://example.org',
        username: 'alice',
        password: 'pw',
      );

      const msg = ChatMessage(
        id: '\$m1',
        roomId: '!dm:example.org',
        senderId: '@bob:example.org',
        senderName: 'Bob',
        body: 'Important link',
        timestampMs: 1735130400000,
        isOwn: false,
      );

      await ctrl.forwardMessageToTargets(
        message: msg,
        targetRoomIds: const [],
        includeSavedMessages: true,
      );

      expect(matrix.forwardCalls.length, 1);
      expect(matrix.forwardCalls.first.targetRoomId, ctrl.savedMessagesRoomId);
      expect(matrix.forwardCalls.first.body, 'Important link');
      expect(matrix.forwardCalls.first.sourceSender, 'Bob');
    });

    test('isolates savedMessagesRoomId cleanly across account switches',
        () async {
      final matrix = _CloudSavedMatrixService();
      final ctrl = _makeController(matrix);
      addTearDown(ctrl.dispose);

      await ctrl.initialize();
      await ctrl.login(
        homeserverUrl: 'https://example.org',
        username: 'alice',
        password: 'pw',
      );
      final aliceSaved = await ctrl.ensureSavedMessagesRoom();

      await ctrl.login(
        homeserverUrl: 'https://example.org',
        username: 'bob',
        password: 'pw',
      );
      expect(ctrl.savedMessagesRoomId, isNull);
      final bobSaved = await ctrl.ensureSavedMessagesRoom();
      expect(bobSaved, isNot(equals(aliceSaved)));

      await ctrl.switchAccount('@alice:example.org');
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.savedMessagesRoomId, aliceSaved);
    });
  });

  group('Legacy local Saved Messages cleanup allowlist', () {
    test('deletes ONLY saved_messages*.json(.tmp) and preserves sibling files',
        () async {
      final dir = await Directory.systemTemp.createTemp('brisk_legacy_saved_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final sep = Platform.pathSeparator;
      final legacyFiles = [
        File('${dir.path}${sep}saved_messages.json'),
        File('${dir.path}${sep}saved_messages.json.tmp'),
        File('${dir.path}${sep}saved_messages_alice_example_org.json'),
        File('${dir.path}${sep}saved_messages_alice_example_org.json.tmp'),
      ];
      final protectedFiles = [
        File('${dir.path}${sep}call_history.json'),
        File('${dir.path}${sep}call_history_alice.json'),
        File('${dir.path}${sep}matrix_store_keys.json'),
        File('${dir.path}${sep}saved_messages_notes.txt'),
        File('${dir.path}${sep}other_saved_messages.json'),
      ];
      final subDir = Directory('${dir.path}${sep}sub');
      await subDir.create();
      final nestedLegacy = File('${subDir.path}${sep}saved_messages.json');

      for (final f in [...legacyFiles, ...protectedFiles, nestedLegacy]) {
        await f.writeAsString('{}');
      }

      final deleted =
          await deleteLegacyLocalSavedMessagesFiles(documentsDir: dir);
      expect(deleted.length, legacyFiles.length);

      for (final f in legacyFiles) {
        expect(await f.exists(), isFalse, reason: '${f.path} should be deleted');
      }
      for (final f in [...protectedFiles, nestedLegacy]) {
        expect(await f.exists(), isTrue, reason: '${f.path} must NOT be deleted');
      }
    });
  });
}

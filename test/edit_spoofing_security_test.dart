import 'dart:async';

import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/background_account_watcher.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _ConfigurableMatrixService extends FakeMatrixService {
  EncryptionStatus nextStatus = const EncryptionStatus(
    userId: '@me:example.com',
    deviceId: 'DEV1',
    recoveryState: 'Disabled',
    backupState: 'Disabled',
    isCrossSigningReady: false,
    backupExistsOnServer: false,
  );

  final roomsCtrl = StreamController<List<RoomSummary>>.broadcast();
  List<RoomSummary> customRooms = const [];
  Map<String, List<ChatMessage>> customMessages = const {};

  @override
  Stream<List<RoomSummary>> get roomsStream => roomsCtrl.stream;

  @override
  Future<List<RoomSummary>> loadRooms() async => customRooms;

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 120}) async =>
      customMessages[roomId] ?? const [];

  @override
  Future<EncryptionStatus> getEncryptionStatus() async => nextStatus;

  @override
  Future<void> dispose() async {
    await roomsCtrl.close();
    await super.dispose();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BUG-014 Dart surface regression checks', () {
    test('reply quote lookup and search operate only on verified message bodies',
        () async {
      final matrix = _ConfigurableMatrixService()
        ..customRooms = const [
          RoomSummary(
            id: '!room:example.com',
            displayName: 'Team',
            lastMessage: 'alice: Meet at 5pm',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 3,
            lastTimestampMs: 2000,
          ),
        ]
        ..customMessages = const {
          '!room:example.com': [
            ChatMessage(
              id: r'$orig',
              roomId: '!room:example.com',
              senderId: '@alice:example.com',
              senderName: 'alice',
              body: 'Meet at 5pm',
              timestampMs: 1000,
              isOwn: false,
            ),
            ChatMessage(
              id: r'$reply',
              roomId: '!room:example.com',
              senderId: '@bob:example.com',
              senderName: 'bob',
              body: 'On my way',
              timestampMs: 2000,
              isOwn: false,
              replyToEventId: r'$orig',
            ),
          ],
        };

      final controller = AppController(
        matrixService: matrix,
        secureStorage: InMemorySecureStorage(),
        appLockService: AppLockService(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
          canEvaluateBiometrics: () async => false,
        ),
        storePathResolver: () async => '/tmp/brisk_bug014_dart_test',
      );
      controller.soundEnabled = false;
      addTearDown(controller.dispose);

      await controller.login(
        homeserverUrl: 'https://example.com',
        username: 'me',
        password: 'pw',
      );
      await controller.selectRoom('!room:example.com');

      // Surface (e): reply quote target body comes from verified loaded message.
      final quoted = controller.findMessageById('!room:example.com', r'$orig');
      expect(quoted, isNotNull);
      expect(quoted!.body, 'Meet at 5pm');

      // Surface (f): in-chat search matches verified message only.
      controller.setInChatSearchQuery('midnight');
      expect(controller.currentMessages, isEmpty);
      controller.setInChatSearchQuery('5pm');
      expect(controller.currentMessages.map((m) => m.id), [r'$orig']);

      // Surface (f): global search matches verified room preview / message only.
      controller.setSearchQuery('midnight');
      expect(controller.filteredRooms, isEmpty);
      controller.setSearchQuery('5pm');
      expect(controller.filteredRooms.map((r) => r.id), ['!room:example.com']);
    });

    test('BackgroundAccountWatcher skips m.replace edits and masks encrypted events',
        () {
      // Surface (g): standard typed Map m.replace payload is skipped.
      expect(
        BackgroundAccountWatcher.isReplacementEvent('m.room.message', {
          'msgtype': 'm.text',
          'body': '* forged body',
          'm.relates_to': {
            'rel_type': 'm.replace',
            'event_id': r'$alice_msg',
          },
          'm.new_content': {
            'msgtype': 'm.text',
            'body': 'forged body',
          },
        }),
        isTrue,
      );

      // Surface (g): dynamic/untyped Map payload is still skipped safely.
      final untyped = <Object?, Object?>{
        'msgtype': 'm.text',
        'body': '* forged',
        'm.relates_to': <Object?, Object?>{
          'rel_type': 'm.replace',
          'event_id': r'$alice_msg',
        },
      };
      expect(
        BackgroundAccountWatcher.isReplacementEvent('m.room.message', untyped),
        isTrue,
      );

      // Regular non-replacement message is NOT skipped.
      expect(
        BackgroundAccountWatcher.isReplacementEvent('m.room.message', {
          'msgtype': 'm.text',
          'body': 'hello',
          'm.relates_to': {
            'm.in_reply_to': {'event_id': r'$alice_msg'},
          },
        }),
        isFalse,
      );

      // Encrypted events never expose inner replacement content in watcher alerts.
      expect(
        BackgroundAccountWatcher.extractNotificationBody('m.room.encrypted', {
          'ciphertext': 'deadbeef',
          'm.relates_to': {
            'rel_type': 'm.replace',
            'event_id': r'$alice_msg',
          },
        }),
        'Encrypted message',
      );
    });
  });

  group('BUG-015 EncryptionStatus wiring', () {
    test('backupExistsOnServer defaults to false and notifies on change',
        () async {
      const defaults = EncryptionStatus(
        userId: '@me:example.com',
        deviceId: 'DEV1',
        recoveryState: 'Disabled',
        backupState: 'Disabled',
        isCrossSigningReady: false,
      );
      expect(defaults.backupExistsOnServer, isFalse);

      final matrix = _ConfigurableMatrixService();
      final controller = AppController(
        matrixService: matrix,
        secureStorage: InMemorySecureStorage(),
        appLockService: AppLockService(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
          canEvaluateBiometrics: () async => false,
        ),
        storePathResolver: () async => '/tmp/brisk_bug015_dart_test',
      );
      addTearDown(controller.dispose);

      var notifications = 0;
      controller.addListener(() => notifications++);

      await controller.refreshEncryptionStatus();
      expect(controller.encryptionStatus?.isCrossSigningReady, isFalse);
      expect(controller.encryptionStatus?.backupExistsOnServer, isFalse);
      expect(notifications, 1);

      // Unchanged status should not spuriously notify.
      await controller.refreshEncryptionStatus();
      expect(notifications, 1);

      // Changing backupExistsOnServer must notify listeners.
      matrix.nextStatus = const EncryptionStatus(
        userId: '@me:example.com',
        deviceId: 'DEV1',
        recoveryState: 'Disabled',
        backupState: 'Disabled',
        isCrossSigningReady: false,
        backupExistsOnServer: true,
      );
      await controller.refreshEncryptionStatus();
      expect(controller.encryptionStatus?.backupExistsOnServer, isTrue);
      expect(notifications, 2);

      // Changing isCrossSigningReady must notify listeners.
      matrix.nextStatus = const EncryptionStatus(
        userId: '@me:example.com',
        deviceId: 'DEV1',
        recoveryState: 'Enabled',
        backupState: 'Enabled',
        isCrossSigningReady: true,
        backupExistsOnServer: true,
      );
      await controller.refreshEncryptionStatus();
      expect(controller.encryptionStatus?.isCrossSigningReady, isTrue);
      expect(notifications, 3);
    });
  });
}

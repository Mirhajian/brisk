import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:brisk/platform/notification_service.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/platform/sound_service.dart';
import 'package:brisk/services/account_prefs_store.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/background_account_watcher.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _RecordedNotif {
  const _RecordedNotif({
    required this.id,
    required this.roomId,
    required this.accountUserId,
    required this.body,
  });

  final String id;
  final String? roomId;
  final String? accountUserId;
  final String body;
}

class _SpyNotifService extends NotificationService {
  final List<_RecordedNotif> shown = [];

  @override
  Future<void> showMessageNotification({
    required String id,
    required String title,
    required String accountLabel,
    required String body,
    required BriskNotifSound sound,
    Uint8List? avatarBytes,
    bool isLocked = false,
    bool isGroup = false,
    String? senderName,
    String? roomId,
    String? accountUserId,
  }) async {
    shown.add(_RecordedNotif(
      id: id,
      roomId: roomId,
      accountUserId: accountUserId,
      body: body,
    ));
  }
}

class _NoopSoundService extends SoundService {
  @override
  Future<void> playNotification(BriskNotifSound sound) async {}
}

class _AccountIsolationMatrix extends FakeMatrixService {
  String activeUser = '@alice:example.org';
  final Map<String, String?> savedRoomByUser = {
    '@alice:example.org': '!saved-alice:example.org',
    '@bob:example.org': null,
  };
  final Map<String, Map<String, List<String>>> tagsByRoom = {};

  @override
  Future<void> restoreSession({
    required SessionInfo session,
    required String storePath,
    required String storePassphrase,
  }) async {
    activeUser = session.userId;
  }

  @override
  Future<String?> getSavedMessagesRoomId() async => savedRoomByUser[activeUser];

  @override
  Future<String> ensureSavedMessagesRoom() async {
    final existing = savedRoomByUser[activeUser];
    if (existing != null) return existing;
    final created = activeUser == '@alice:example.org'
        ? '!saved-alice:example.org'
        : '!saved-bob:example.org';
    savedRoomByUser[activeUser] = created;
    return created;
  }

  @override
  Future<Map<String, List<String>>> loadSavedMessageTags(String roomId) async {
    final roomTags = tagsByRoom[roomId] ?? const {};
    return {
      for (final e in roomTags.entries) e.key: List<String>.of(e.value),
    };
  }

  @override
  Future<List<String>> setSavedMessageTags({
    required String roomId,
    required String targetEventId,
    required List<String> tags,
  }) async {
    final roomTags = tagsByRoom.putIfAbsent(roomId, () => {});
    roomTags[targetEventId] = List<String>.of(tags);
    return List<String>.of(tags);
  }
}

Future<({AppController ctrl, _SpyNotifService notifs, _AccountIsolationMatrix matrix})>
    _buildTwoAccountHarness() async {
  final dir = Directory.systemTemp.createTempSync('brisk_a2_03_');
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

  final matrix = _AccountIsolationMatrix();
  final notifs = _SpyNotifService();
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: storage,
    notificationService: notifs,
    soundService: _NoopSoundService(),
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
  return (ctrl: ctrl, notifs: notifs, matrix: matrix);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'BUG-A2-03: switching accounts isolates savedMessagesRoomId, _savedTagsOverrides, and clears inChatSearchQuery',
    () async {
      final h = await _buildTwoAccountHarness();
      final ctrl = h.ctrl;

      // Populate Alice's Saved Messages room, tag overrides, tag filter, and in-chat search.
      final aliceSaved = await ctrl.ensureSavedMessagesRoom();
      expect(aliceSaved, '!saved-alice:example.org');
      final updated = await ctrl.updateSavedMessageTags(r'$alice-ev-1', ['work']);
      expect(updated, isTrue);
      ctrl.setSavedTagFilter('work');
      ctrl.toggleInChatSearch();
      ctrl.setInChatSearchQuery('confidential-alice-query');

      expect(ctrl.savedMessagesRoomId, '!saved-alice:example.org');
      expect(ctrl.savedTagsOverrides[r'$alice-ev-1'], ['work']);
      expect(ctrl.showInChatSearch, isTrue);
      expect(ctrl.inChatSearchQuery, 'confidential-alice-query');

      // Switch to Bob (Bob has NO saved messages room yet).
      await ctrl.switchAccount('@bob:example.org');

      expect(ctrl.session?.userId, '@bob:example.org');
      expect(ctrl.savedMessagesRoomId, isNull,
          reason: 'Account A savedMessagesRoomId must not leak into Account B');
      expect(ctrl.savedTagsOverrides, isEmpty,
          reason: 'Account A savedTagsOverrides must not leak into Account B');
      expect(ctrl.activeSavedTagFilter, isNull);
      expect(ctrl.inChatSearchQuery, isEmpty,
          reason: 'Account A inChatSearchQuery must be cleared on account switch');
      expect(ctrl.showInChatSearch, isFalse);

      // Give Bob his own search query, then switch back to Alice.
      ctrl.toggleInChatSearch();
      ctrl.setInChatSearchQuery('bob-query');
      await ctrl.switchAccount('@alice:example.org');

      // Alice's savedMessagesRoomId & savedTagsOverrides are restored; Bob's search is cleared.
      expect(ctrl.savedMessagesRoomId, '!saved-alice:example.org');
      expect(ctrl.savedTagsOverrides[r'$alice-ev-1'], ['work']);
      expect(ctrl.inChatSearchQuery, isEmpty);
      expect(ctrl.showInChatSearch, isFalse);
    },
  );

  test(
    'BUG-A2-03: muting room R on Account A only does not suppress background alert for Account B in room R',
    () async {
      final h = await _buildTwoAccountHarness();
      final ctrl = h.ctrl;
      final notifs = h.notifs;

      // Active account is Alice. Alice mutes !shared:example.org; Bob has NOT muted it.
      await ctrl.toggleMute('!shared:example.org');
      expect(ctrl.isMuted('!shared:example.org'), isTrue);

      ctrl.handleBackgroundAlertForTest(
        const BackgroundMessageAlert(
          accountUserId: '@bob:example.org',
          accountDisplayName: 'Bob',
          homeserverUrl: 'https://example.com',
          roomId: '!shared:example.org',
          roomName: 'Shared Chat',
          senderName: 'Carol',
          body: 'Hey Bob!',
          isGroup: true,
          eventId: r'$ev-bob-1',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(notifs.shown.length, 1,
          reason: 'Muting room R on Account A must NOT suppress Account B alert');
      expect(notifs.shown.single.accountUserId, '@bob:example.org');
      expect(notifs.shown.single.roomId, '!shared:example.org');
    },
  );

  test(
    'BUG-A2-03: muting room R on Account B only suppresses background alert for Account B while Account A is active',
    () async {
      // Pre-persist mute for Bob in SharedPreferences using AccountPrefsStore key.
      SharedPreferences.setMockInitialValues({
        AccountPrefsStore.mutedRoomsKeyFor('@bob:example.org'): ['!shared:example.org'],
      });

      final h = await _buildTwoAccountHarness();
      final ctrl = h.ctrl;
      final notifs = h.notifs;

      // Active account is Alice; Alice has NOT muted !shared:example.org.
      expect(ctrl.session?.userId, '@alice:example.org');
      expect(ctrl.isMuted('!shared:example.org'), isFalse);

      ctrl.handleBackgroundAlertForTest(
        const BackgroundMessageAlert(
          accountUserId: '@bob:example.org',
          accountDisplayName: 'Bob',
          homeserverUrl: 'https://example.com',
          roomId: '!shared:example.org',
          roomName: 'Shared Chat',
          senderName: 'Carol',
          body: 'Muted for Bob',
          isGroup: true,
          eventId: r'$ev-bob-muted',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(notifs.shown, isEmpty,
          reason: 'Muting room R on Account B must suppress Account B alert while Account A is active');

      // An unmuted room for Bob should still notify.
      ctrl.handleBackgroundAlertForTest(
        const BackgroundMessageAlert(
          accountUserId: '@bob:example.org',
          accountDisplayName: 'Bob',
          homeserverUrl: 'https://example.com',
          roomId: '!unmuted-for-bob:example.org',
          roomName: 'Other Chat',
          senderName: 'Dave',
          body: 'Hello Bob!',
          isGroup: false,
          eventId: r'$ev-bob-unmuted',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(notifs.shown.length, 1);
      expect(notifs.shown.single.roomId, '!unmuted-for-bob:example.org');
    },
  );
}

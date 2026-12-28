import 'dart:io';

import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/account_prefs_store.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

SessionInfo _session(String userId) => SessionInfo(
      userId: userId,
      deviceId: 'DEV_${userId.hashCode}',
      homeserverUrl: 'https://example.com',
      serverName: 'example.com',
      accessToken: 'tok_${userId.hashCode}',
    );

RoomSummary _room(String id, String displayName) => RoomSummary(
      id: id,
      displayName: displayName,
      lastMessage: '',
      unreadCount: 0,
      isDirect: true,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 2,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const alice = '@alice:example.com';
  const bob = '@bob:example.com';
  const carol = '@carol:example.com';
  const dave = '@dave:example.com';

  const legacyMuted = ['!m1:example.com', '!m2:example.com'];
  const legacyPinned = ['!p1:example.com'];
  const legacyFolders = ['all', 'dms', 'admin'];

  group('AccountPrefsStore', () {
    test('1. migrates legacy global keys to existing accounts; new account starts default', () async {
      SharedPreferences.setMockInitialValues({
        AccountPrefsStore.legacyMutedRoomsKey: legacyMuted,
        AccountPrefsStore.legacyPinnedRoomsKey: legacyPinned,
        AccountPrefsStore.legacyVisibleFoldersKey: legacyFolders,
      });
      final store = AccountPrefsStore();

      await store.migrateLegacyIfNeeded(existingAccountIds: [alice, bob]);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(AccountPrefsStore.migrationDoneKey), isTrue);

      for (final userId in [alice, bob]) {
        final loaded = await store.loadForAccount(userId);
        expect(loaded.mutedRoomIds, equals(legacyMuted.toSet()));
        expect(loaded.pinnedRoomIds, equals(legacyPinned.toSet()));
        expect(
          loaded.visibleFolders,
          equals({ChatFolder.all, ChatFolder.dms, ChatFolder.admin}),
        );
      }

      // Legacy global keys remain intact.
      expect(prefs.getStringList(AccountPrefsStore.legacyMutedRoomsKey), equals(legacyMuted));
      expect(prefs.getStringList(AccountPrefsStore.legacyPinnedRoomsKey), equals(legacyPinned));
      expect(prefs.getStringList(AccountPrefsStore.legacyVisibleFoldersKey), equals(legacyFolders));

      // Third new account added afterwards starts empty/default.
      final carolPrefs = await store.loadForAccount(carol);
      expect(carolPrefs.mutedRoomIds, isEmpty);
      expect(carolPrefs.pinnedRoomIds, isEmpty);
      expect(carolPrefs.visibleFolders, equals(ChatFolder.values.toSet()));
    });

    test('2. interrupted migration preserves partial edits; repeated migration is a no-op', () async {
      // Simulate a previous run that wrote @alice's keys (subsequently edited)
      // and was interrupted before writing @bob or setting the sentinel.
      SharedPreferences.setMockInitialValues({
        AccountPrefsStore.legacyMutedRoomsKey: legacyMuted,
        AccountPrefsStore.legacyPinnedRoomsKey: legacyPinned,
        AccountPrefsStore.legacyVisibleFoldersKey: legacyFolders,
        AccountPrefsStore.mutedRoomsKeyFor(alice): ['!alice-only-mute:example.com'],
        AccountPrefsStore.pinnedRoomsKeyFor(alice): <String>[],
        AccountPrefsStore.visibleFoldersKeyFor(alice): ['all', 'groups'],
      });
      final store = AccountPrefsStore();

      await store.migrateLegacyIfNeeded(existingAccountIds: [alice, bob]);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(AccountPrefsStore.migrationDoneKey), isTrue);

      // @alice's edited values were preserved, not overwritten by legacy globals.
      final aliceLoaded = await store.loadForAccount(alice);
      expect(aliceLoaded.mutedRoomIds, equals({'!alice-only-mute:example.com'}));
      expect(aliceLoaded.pinnedRoomIds, isEmpty);
      expect(aliceLoaded.visibleFolders, equals({ChatFolder.all, ChatFolder.groups}));

      // @bob received the legacy global copies.
      final bobLoaded = await store.loadForAccount(bob);
      expect(bobLoaded.mutedRoomIds, equals(legacyMuted.toSet()));
      expect(bobLoaded.pinnedRoomIds, equals(legacyPinned.toSet()));
      expect(
        bobLoaded.visibleFolders,
        equals({ChatFolder.all, ChatFolder.dms, ChatFolder.admin}),
      );

      // Repeating migration after sentinel is true is a complete no-op even for new @dave.
      await store.migrateLegacyIfNeeded(existingAccountIds: [alice, bob, dave]);
      final daveLoaded = await store.loadForAccount(dave);
      expect(daveLoaded.mutedRoomIds, isEmpty);
      expect(daveLoaded.pinnedRoomIds, isEmpty);
      expect(daveLoaded.visibleFolders, equals(ChatFolder.values.toSet()));
      expect(prefs.containsKey(AccountPrefsStore.mutedRoomsKeyFor(dave)), isFalse);
      expect(prefs.containsKey(AccountPrefsStore.pinnedRoomsKeyFor(dave)), isFalse);
      expect(prefs.containsKey(AccountPrefsStore.visibleFoldersKeyFor(dave)), isFalse);
    });

    test('3. isolates pins, mutes, and visible folders across AccountPrefsStore and AppController switching', () async {
      SharedPreferences.setMockInitialValues({});
      final store = AccountPrefsStore();

      // Store-level isolation.
      await store.savePinnedRooms(alice, ['!a-pin:example.com']);
      await store.saveMutedRooms(alice, ['!a-mute:example.com']);
      await store.saveVisibleFolders(alice, {ChatFolder.all, ChatFolder.dms});

      await store.savePinnedRooms(bob, ['!b-pin:example.com']);
      await store.saveMutedRooms(bob, ['!b-mute:example.com']);
      await store.saveVisibleFolders(bob, {ChatFolder.all, ChatFolder.groups});

      final alicePrefs = await store.loadForAccount(alice);
      final bobPrefs = await store.loadForAccount(bob);
      expect(alicePrefs.pinnedRoomIds, equals({'!a-pin:example.com'}));
      expect(alicePrefs.mutedRoomIds, equals({'!a-mute:example.com'}));
      expect(alicePrefs.visibleFolders, equals({ChatFolder.all, ChatFolder.dms}));
      expect(bobPrefs.pinnedRoomIds, equals({'!b-pin:example.com'}));
      expect(bobPrefs.mutedRoomIds, equals({'!b-mute:example.com'}));
      expect(bobPrefs.visibleFolders, equals({ChatFolder.all, ChatFolder.groups}));

      // AppController switching isolation.
      final tempDir = await Directory.systemTemp.createTemp('brisk_acct_prefs_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final storage = InMemorySecureStorage();
      await storage.saveAccount(_session(alice));
      await storage.saveAccount(_session(bob));
      await storage.setActiveAccount(alice);

      final controller = AppController(
        matrixService: FakeMatrixService(),
        secureStorage: storage,
        appLockService: AppLockService(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
          canEvaluateBiometrics: () async => false,
        ),
        accountPrefsStore: store,
        storePathResolver: () async => tempDir.path,
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      expect(controller.session?.userId, equals(alice));
      expect(controller.isRoomPinned(_room('!a-pin:example.com', 'A')), isTrue);
      expect(controller.isMuted('!a-mute:example.com'), isTrue);
      expect(controller.isMuted('!b-mute:example.com'), isFalse);
      expect(controller.visibleFolders, equals({ChatFolder.all, ChatFolder.dms}));

      controller.setFolder(ChatFolder.dms);
      expect(controller.activeFolder, equals(ChatFolder.dms));

      // Toggle a pin while on @alice — must not affect @bob or legacy globals.
      await controller.togglePinRoom('!a-pin-2:example.com');
      await controller.switchAccount(bob);

      expect(controller.session?.userId, equals(bob));
      expect(controller.isMuted('!b-mute:example.com'), isTrue);
      expect(controller.isMuted('!a-mute:example.com'), isFalse);
      expect(controller.isRoomPinned(_room('!b-pin:example.com', 'B')), isTrue);
      expect(controller.isRoomPinned(_room('!a-pin-2:example.com', 'A2')), isFalse);
      expect(controller.visibleFolders, equals({ChatFolder.all, ChatFolder.groups}));
      // Active folder fell back to ChatFolder.all because dms is hidden for @bob.
      expect(controller.activeFolder, equals(ChatFolder.all));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(AccountPrefsStore.legacyMutedRoomsKey), isFalse);
      expect(prefs.containsKey(AccountPrefsStore.legacyPinnedRoomsKey), isFalse);
      expect(prefs.containsKey(AccountPrefsStore.legacyVisibleFoldersKey), isFalse);
    });

    test('4. removeAccount deletes only removed account keys; re-login starts empty', () async {
      SharedPreferences.setMockInitialValues({
        AccountPrefsStore.legacyMutedRoomsKey: legacyMuted,
        AccountPrefsStore.legacyPinnedRoomsKey: legacyPinned,
        AccountPrefsStore.legacyVisibleFoldersKey: legacyFolders,
      });
      final store = AccountPrefsStore();
      await store.migrateLegacyIfNeeded(existingAccountIds: [alice, bob]);

      await store.removeAccount(alice);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(AccountPrefsStore.mutedRoomsKeyFor(alice)), isFalse);
      expect(prefs.containsKey(AccountPrefsStore.pinnedRoomsKeyFor(alice)), isFalse);
      expect(prefs.containsKey(AccountPrefsStore.visibleFoldersKeyFor(alice)), isFalse);

      // @bob and legacy global keys remain untouched.
      final bobLoaded = await store.loadForAccount(bob);
      expect(bobLoaded.mutedRoomIds, equals(legacyMuted.toSet()));
      expect(bobLoaded.pinnedRoomIds, equals(legacyPinned.toSet()));
      expect(prefs.getStringList(AccountPrefsStore.legacyMutedRoomsKey), equals(legacyMuted));
      expect(prefs.getStringList(AccountPrefsStore.legacyPinnedRoomsKey), equals(legacyPinned));
      expect(prefs.getStringList(AccountPrefsStore.legacyVisibleFoldersKey), equals(legacyFolders));

      // Re-login of @alice starts empty/default (sentinel stays true).
      await store.migrateLegacyIfNeeded(existingAccountIds: [alice, bob]);
      final aliceReLogin = await store.loadForAccount(alice);
      expect(aliceReLogin.mutedRoomIds, isEmpty);
      expect(aliceReLogin.pinnedRoomIds, isEmpty);
      expect(aliceReLogin.visibleFolders, equals(ChatFolder.values.toSet()));
    });

    test('5. reverting to old build keeps legacy global keys byte-for-byte intact', () async {
      SharedPreferences.setMockInitialValues({
        AccountPrefsStore.legacyMutedRoomsKey: legacyMuted,
        AccountPrefsStore.legacyPinnedRoomsKey: legacyPinned,
        AccountPrefsStore.legacyVisibleFoldersKey: legacyFolders,
      });
      final store = AccountPrefsStore();

      await store.migrateLegacyIfNeeded(existingAccountIds: [alice, bob]);
      await store.saveMutedRooms(alice, ['!new-mute:example.com']);
      await store.savePinnedRooms(alice, ['!new-pin:example.com']);
      await store.saveVisibleFolders(alice, {ChatFolder.all, ChatFolder.unread});
      await store.removeAccount(bob);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(AccountPrefsStore.legacyMutedRoomsKey), equals(legacyMuted));
      expect(prefs.getStringList(AccountPrefsStore.legacyPinnedRoomsKey), equals(legacyPinned));
      expect(prefs.getStringList(AccountPrefsStore.legacyVisibleFoldersKey), equals(legacyFolders));
    });
  });
}

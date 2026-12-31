import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/core/wallpapers.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/devices_service.dart';
import 'package:brisk/services/link_preview_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/server_capabilities_service.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/chat_list_pane.dart';
import 'package:brisk/ui/info_panel.dart';
import 'package:brisk/ui/mobile/mobile_chat_list_view.dart';
import 'package:brisk/ui/settings/sections/security_section.dart';
import 'package:brisk/ui/widgets/peer_profile_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _NoopDevicesService extends DevicesService {
  @override
  Future<List<MatrixDeviceSession>> listDevices({
    required SessionInfo session,
  }) async =>
      const <MatrixDeviceSession>[];
}

class _StageDMatrixService extends FakeMatrixService {
  _StageDMatrixService({
    List<RoomSummary>? initialRooms,
    Map<String, List<ChatMessage>>? initialMessages,
    List<String>? initialIgnoredUsers,
  })  : _rooms = List<RoomSummary>.from(initialRooms ?? const []),
        _messagesByRoom = {
          for (final e in (initialMessages ?? const <String, List<ChatMessage>>{})
              .entries)
            e.key: List<ChatMessage>.from(e.value),
        },
        _ignoredUsers = Set<String>.from(initialIgnoredUsers ?? const []);

  final List<RoomSummary> _rooms;
  final Map<String, List<ChatMessage>> _messagesByRoom;
  final Set<String> _ignoredUsers;

  bool failNextMarkUnread = false;
  bool failNextArchive = false;
  bool failNextBlock = false;

  final List<({String roomId, bool unread})> markUnreadCalls = [];
  final List<({String roomId, bool archived})> archiveCalls = [];
  final List<String> ignoredCalls = [];
  final List<String> unignoredCalls = [];

  final List<({String roomId, String body, String? replyTo})> silentCalls = [];
  final List<({String roomId, double lat, double lon, String label})>
      locationCalls = [];
  final List<({String roomId, String userId, String displayName})>
      contactCalls = [];
  final List<
      ({
        String roomId,
        String filePath,
        String body,
        String mimeType,
        int? width,
        int? height,
      })> stickerCalls = [];

  // SAS spies
  final List<({String userId, String? deviceId})> sasStartCalls = [];
  final List<({String userId, String flowId})> sasPollCalls = [];
  final List<({String userId, String flowId})> sasAcceptCalls = [];
  final List<({String userId, String flowId})> sasConfirmCalls = [];
  final List<({String userId, String flowId, bool mismatch})> sasCancelCalls =
      [];
  List<SasVerificationState> pendingVerifications = const [];
  SasVerificationState? nextSasStartState;
  SasVerificationState? nextSasPollState;
  SasVerificationState? nextSasConfirmState;

  @override
  Future<List<RoomSummary>> loadRooms() async =>
      List<RoomSummary>.unmodifiable(_rooms);

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      List<ChatMessage>.unmodifiable(_messagesByRoom[roomId] ?? const []);

  @override
  Future<void> setRoomMarkedUnread({
    required String roomId,
    required bool unread,
  }) async {
    markUnreadCalls.add((roomId: roomId, unread: unread));
    if (failNextMarkUnread) {
      failNextMarkUnread = false;
      throw Exception('mark_unread_failed');
    }
    final idx = _rooms.indexWhere((r) => r.id == roomId);
    if (idx != -1) {
      _rooms[idx] = _rooms[idx].copyWith(isMarkedUnread: unread);
    }
  }

  @override
  Future<void> setRoomArchived({
    required String roomId,
    required bool archived,
  }) async {
    archiveCalls.add((roomId: roomId, archived: archived));
    if (failNextArchive) {
      failNextArchive = false;
      throw Exception('archive_failed');
    }
    final idx = _rooms.indexWhere((r) => r.id == roomId);
    if (idx != -1) {
      _rooms[idx] = _rooms[idx].copyWith(isArchived: archived);
    }
  }

  @override
  Future<List<String>> getIgnoredUsers() async =>
      _ignoredUsers.toList(growable: false);

  @override
  Future<void> ignoreUser(String userId) async {
    ignoredCalls.add(userId);
    if (failNextBlock) {
      failNextBlock = false;
      throw Exception('block_failed');
    }
    _ignoredUsers.add(userId);
  }

  @override
  Future<void> unignoreUser(String userId) async {
    unignoredCalls.add(userId);
    _ignoredUsers.remove(userId);
  }

  @override
  Future<SasVerificationState> startSasVerification({
    required String userId,
    String? deviceId,
  }) async {
    sasStartCalls.add((userId: userId, deviceId: deviceId));
    return nextSasStartState ??
        SasVerificationState(
          flowId: 'flow-sas-1',
          otherUserId: userId,
          otherDeviceId: deviceId,
          phase: 'emojis',
          emojis: const <SasEmoji>[
            SasEmoji(symbol: '🐶', description: 'Dog'),
            SasEmoji(symbol: '🚀', description: 'Rocket'),
            SasEmoji(symbol: '🔑', description: 'Key'),
            SasEmoji(symbol: '🌙', description: 'Moon'),
            SasEmoji(symbol: '🍕', description: 'Pizza'),
            SasEmoji(symbol: '🎸', description: 'Guitar'),
            SasEmoji(symbol: '⚓', description: 'Anchor'),
          ],
        );
  }

  @override
  Future<SasVerificationState?> getSasVerificationState({
    required String userId,
    required String flowId,
  }) async {
    sasPollCalls.add((userId: userId, flowId: flowId));
    return nextSasPollState ??
        SasVerificationState(
          flowId: flowId,
          otherUserId: userId,
          phase: 'emojis',
          emojis: const <SasEmoji>[
            SasEmoji(symbol: '🐶', description: 'Dog'),
            SasEmoji(symbol: '🚀', description: 'Rocket'),
            SasEmoji(symbol: '🔑', description: 'Key'),
            SasEmoji(symbol: '🌙', description: 'Moon'),
            SasEmoji(symbol: '🍕', description: 'Pizza'),
            SasEmoji(symbol: '🎸', description: 'Guitar'),
            SasEmoji(symbol: '⚓', description: 'Anchor'),
          ],
        );
  }

  @override
  Future<SasVerificationState> acceptSasVerification({
    required String userId,
    required String flowId,
  }) async {
    sasAcceptCalls.add((userId: userId, flowId: flowId));
    return SasVerificationState(
      flowId: flowId,
      otherUserId: userId,
      phase: 'emojis',
      isIncoming: true,
      emojis: const <SasEmoji>[
        SasEmoji(symbol: '🐶', description: 'Dog'),
        SasEmoji(symbol: '🚀', description: 'Rocket'),
        SasEmoji(symbol: '🔑', description: 'Key'),
        SasEmoji(symbol: '🌙', description: 'Moon'),
        SasEmoji(symbol: '🍕', description: 'Pizza'),
        SasEmoji(symbol: '🎸', description: 'Guitar'),
        SasEmoji(symbol: '⚓', description: 'Anchor'),
      ],
    );
  }

  @override
  Future<SasVerificationState> confirmSasVerification({
    required String userId,
    required String flowId,
  }) async {
    sasConfirmCalls.add((userId: userId, flowId: flowId));
    return nextSasConfirmState ??
        SasVerificationState(
          flowId: flowId,
          otherUserId: userId,
          phase: 'done',
        );
  }

  @override
  Future<void> cancelSasVerification({
    required String userId,
    required String flowId,
    bool mismatch = false,
  }) async {
    sasCancelCalls.add((userId: userId, flowId: flowId, mismatch: mismatch));
  }

  @override
  Future<List<SasVerificationState>> listPendingVerifications() async =>
      pendingVerifications;

  @override
  Future<String> sendSilentTextMessage({
    required String roomId,
    required String body,
    String? replyToEventId,
  }) async {
    silentCalls.add((roomId: roomId, body: body, replyTo: replyToEventId));
    return 'txn-silent-1';
  }

  @override
  Future<String> sendLocationMessage({
    required String roomId,
    required double latitude,
    required double longitude,
    required String label,
  }) async {
    locationCalls.add(
      (roomId: roomId, lat: latitude, lon: longitude, label: label),
    );
    return 'txn-loc-1';
  }

  @override
  Future<String> sendContactCard({
    required String roomId,
    required String contactUserId,
    required String displayName,
  }) async {
    contactCalls.add(
      (roomId: roomId, userId: contactUserId, displayName: displayName),
    );
    return 'txn-contact-1';
  }

  @override
  Future<String> sendStickerAttachment({
    required String roomId,
    required String filePath,
    required String body,
    required String mimeType,
    int? width,
    int? height,
  }) async {
    stickerCalls.add((
      roomId: roomId,
      filePath: filePath,
      body: body,
      mimeType: mimeType,
      width: width,
      height: height,
    ));
    return 'txn-sticker-1';
  }
}

SessionInfo _session(String userId) => SessionInfo(
      userId: userId,
      deviceId: 'DEV_${userId.hashCode.abs() % 1000}',
      accessToken: 'tok_$userId',
      homeserverUrl: 'https://matrix.example.org',
      serverName: 'example.org',
    );

Future<AppController> _bootController({
  required _StageDMatrixService matrix,
  List<SessionInfo>? accounts,
  LinkPreviewService? linkPreviewService,
}) async {
  final dir = Directory.systemTemp.createTempSync('brisk_stage_d_wiring_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  final storage = InMemorySecureStorage();
  final accts = accounts ?? <SessionInfo>[_session('@alice:example.org')];
  for (var i = 0; i < accts.length; i++) {
    await storage.saveAccount(accts[i]);
  }
  await storage.setActiveAccount(accts.first.userId);
  final lock = AppLockService(
    read: (_) async => null,
    write: (_, _) async {},
    delete: (_) async {},
    canEvaluateBiometrics: () async => false,
  );
  final controller = AppController(
    matrixService: matrix,
    secureStorage: storage,
    appLockService: lock,
    linkPreviewService: linkPreviewService,
    storePathResolver: () async => dir.path,
    initialServerCapabilities: const ServerCapabilities(
      supportsKeyBackup: true,
      supportsDevicesApi: true,
      supportsPresence: true,
    ),
  );
  controller.animationsEnabled = false;
  await controller.initialize();
  return controller;
}

Widget _wrapApp(Widget child) {
  return MaterialApp(
    theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
    home: Scaffold(body: child),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('AppController Stage D features', () {
    test('Mark Unread toggles optimistically, updates Unread filter, and rolls back on failure', () async {
      final matrix = _StageDMatrixService(
        initialRooms: [
          const RoomSummary(
            id: '!dm1:example.org',
            displayName: 'Bob',
            lastMessage: 'Hello',
            unreadCount: 0,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
          ),
          const RoomSummary(
            id: '!grp1:example.org',
            displayName: 'Team',
            lastMessage: 'Standup',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
          ),
        ],
      );
      final c = await _bootController(matrix: matrix);
      addTearDown(c.dispose);

      expect(c.allRooms.first.isMarkedUnread, isFalse);

      // Mark unread succeeds
      await c.toggleMarkRoomUnread('!dm1:example.org');
      expect(matrix.markUnreadCalls.last, (roomId: '!dm1:example.org', unread: true));
      expect(
        c.allRooms.firstWhere((r) => r.id == '!dm1:example.org').isMarkedUnread,
        isTrue,
      );

      // Unread folder includes manually marked-unread room
      c.setFolder(ChatFolder.unread);
      expect(c.visibleRooms.map((r) => r.id), ['!dm1:example.org']);

      // Failure rolls back and surfaces friendly sendError
      matrix.failNextMarkUnread = true;
      await c.toggleMarkRoomUnread('!dm1:example.org');
      expect(
        c.allRooms.firstWhere((r) => r.id == '!dm1:example.org').isMarkedUnread,
        isTrue,
      );
      expect(c.sendError, isNotNull);
      expect(c.sendError, isNotEmpty);
    });

    test('Archive hides room from main list, shows only in Archived folder, and rolls back on failure', () async {
      final matrix = _StageDMatrixService(
        initialRooms: [
          const RoomSummary(
            id: '!dm1:example.org',
            displayName: 'Bob',
            lastMessage: 'Hello',
            unreadCount: 0,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
          ),
          const RoomSummary(
            id: '!grp1:example.org',
            displayName: 'Team',
            lastMessage: 'Standup',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
          ),
        ],
      );
      final c = await _bootController(matrix: matrix);
      addTearDown(c.dispose);

      expect(c.hasArchivedRooms, isFalse);
      expect(c.visibleRooms.map((r) => r.id), containsAll(['!dm1:example.org', '!grp1:example.org']));

      await c.toggleArchiveRoom('!grp1:example.org');
      expect(matrix.archiveCalls.last, (roomId: '!grp1:example.org', archived: true));
      expect(c.hasArchivedRooms, isTrue);
      expect(c.visibleRooms.map((r) => r.id), ['!dm1:example.org']);

      // Switching to Archived folder reveals archived room only
      c.setFolder(ChatFolder.archived);
      expect(c.visibleRooms.map((r) => r.id), ['!grp1:example.org']);

      // Rollback on failure
      matrix.failNextArchive = true;
      await c.toggleArchiveRoom('!grp1:example.org');
      expect(
        c.allRooms.firstWhere((r) => r.id == '!grp1:example.org').isArchived,
        isTrue,
      );
      expect(c.sendError, isNotNull);

      // Unarchiving last archived room exits Archive folder back to All
      await c.toggleArchiveRoom('!grp1:example.org');
      expect(c.hasArchivedRooms, isFalse);
      expect(c.activeFolder, ChatFolder.all);
      expect(c.visibleRooms.length, 2);
    });

    test('Custom Folders CRUD filters visibleRooms cleanly and isolates per account', () async {
      final matrix = _StageDMatrixService(
        initialRooms: [
          const RoomSummary(
            id: '!r1:example.org',
            displayName: 'Work Chat',
            lastMessage: 'Spec',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
          ),
          const RoomSummary(
            id: '!r2:example.org',
            displayName: 'Family',
            lastMessage: 'Dinner',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
          ),
        ],
      );
      final c = await _bootController(
        matrix: matrix,
        accounts: [
          _session('@alice:example.org'),
          _session('@carol:example.org'),
        ],
      );
      addTearDown(c.dispose);

      final created = await c.saveCustomFolder(
        name: 'Work',
        iconKey: 'work',
        roomIds: {'!r1:example.org'},
      );
      expect(created, isNotNull);
      expect(c.customFolders.length, 1);

      c.selectCustomFolder(created!.id);
      expect(c.activeCustomFolderId, created.id);
      expect(c.visibleRooms.map((r) => r.id), ['!r1:example.org']);

      // Update folder membership
      await c.saveCustomFolder(
        id: created.id,
        name: 'Work + Family',
        iconKey: 'star',
        roomIds: {'!r1:example.org', '!r2:example.org'},
      );
      expect(c.visibleRooms.length, 2);

      // Switching account loads that account's isolated folders (empty)
      await c.switchAccount('@carol:example.org');
      expect(c.customFolders, isEmpty);
      expect(c.activeCustomFolderId, isNull);

      // Switching back restores Alice's folder
      await c.switchAccount('@alice:example.org');
      expect(c.customFolders.length, 1);
      expect(c.customFolders.first.name, 'Work + Family');

      // Delete folder
      final deleted = await c.deleteCustomFolder(created.id);
      expect(deleted, isTrue);
      expect(c.customFolders, isEmpty);
    });

    test('User Blocking filters blocked user messages from currentMessages and unblock restores them', () async {
      final matrix = _StageDMatrixService(
        initialRooms: const [
          RoomSummary(
            id: '!grp:example.org',
            displayName: 'Project',
            lastMessage: 'hi',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
          ),
        ],
        initialMessages: {
          '!grp:example.org': [
            const ChatMessage(
              id: r'$m1',
              roomId: '!grp:example.org',
              senderId: '@alice:example.org',
              senderName: 'Alice',
              body: 'My own message',
              timestampMs: 1000,
              isOwn: true,
            ),
            const ChatMessage(
              id: r'$m2',
              roomId: '!grp:example.org',
              senderId: '@spammer:example.org',
              senderName: 'Spammer',
              body: 'Blocked noise',
              timestampMs: 2000,
              isOwn: false,
            ),
            const ChatMessage(
              id: r'$m3',
              roomId: '!grp:example.org',
              senderId: '@bob:example.org',
              senderName: 'Bob',
              body: 'Hello team',
              timestampMs: 3000,
              isOwn: false,
            ),
          ],
        },
        initialIgnoredUsers: const ['@preblocked:example.org'],
      );
      final c = await _bootController(matrix: matrix);
      addTearDown(c.dispose);

      // Allow unawaited refreshIgnoredUsers in _afterLogin to complete
      await Future<void>.delayed(Duration.zero);
      expect(c.isUserBlocked('@preblocked:example.org'), isTrue);

      await c.selectRoom('!grp:example.org');
      expect(c.currentMessages.length, 3);

      // Block spammer -> hides their message immediately
      final blocked = await c.blockUser('@spammer:example.org');
      expect(blocked, isTrue);
      expect(c.isUserBlocked('@spammer:example.org'), isTrue);
      expect(matrix.ignoredCalls, contains('@spammer:example.org'));
      expect(
        c.currentMessages.map((m) => m.id),
        [r'$m1', r'$m3'],
      );

      // Unblock restores messages
      final unblocked = await c.unblockUser('@spammer:example.org');
      expect(unblocked, isTrue);
      expect(c.isUserBlocked('@spammer:example.org'), isFalse);
      expect(matrix.unignoredCalls, contains('@spammer:example.org'));
      expect(c.currentMessages.length, 3);
    });

    test('SAS verification methods delegate cleanly to MatrixService', () async {
      final matrix = _StageDMatrixService();
      matrix.pendingVerifications = const [
        SasVerificationState(
          flowId: 'flow-in-9',
          otherUserId: '@bob:example.org',
          phase: 'requested',
          isIncoming: true,
        ),
      ];
      final c = await _bootController(matrix: matrix);
      addTearDown(c.dispose);

      final pending = await c.listPendingVerifications();
      expect(pending.length, 1);
      expect(pending.first.flowId, 'flow-in-9');

      final started = await c.startSasVerification(
        userId: '@bob:example.org',
        deviceId: 'BOB_DEV',
      );
      expect(started.flowId, 'flow-sas-1');
      expect(matrix.sasStartCalls.single, (userId: '@bob:example.org', deviceId: 'BOB_DEV'));

      final polled = await c.getSasVerificationState(
        userId: '@bob:example.org',
        flowId: 'flow-sas-1',
      );
      expect(polled?.emojis.length, 7);

      final accepted = await c.acceptSasVerification(
        userId: '@bob:example.org',
        flowId: 'flow-in-9',
      );
      expect(accepted.phase, 'emojis');

      final confirmed = await c.confirmSasVerification(
        userId: '@bob:example.org',
        flowId: 'flow-sas-1',
      );
      expect(confirmed.isDone, isTrue);

      await c.cancelSasVerification(
        userId: '@bob:example.org',
        flowId: 'flow-sas-1',
        mismatch: true,
      );
      expect(
        matrix.sasCancelCalls.single,
        (userId: '@bob:example.org', flowId: 'flow-sas-1', mismatch: true),
      );
    });

    test('Link previews are strictly OFF by default, E2EE gated, and reset on logout', () async {
      var networkFetches = 0;
      final previewService = LinkPreviewService(
        dnsResolver: (_) async => <InternetAddress>[
          InternetAddress('93.184.216.34'),
        ],
        fetcher: (uri, {required maxBytes, required timeout, required headers}) async {
          networkFetches++;
          return LinkPreviewHttpResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(
              utf8.encode(
                '<html><head><meta property="og:title" content="Brisk Docs"/></head></html>',
              ),
            ),
            contentType: 'text/html',
          );
        },
      );
      final matrix = _StageDMatrixService();
      final c = await _bootController(
        matrix: matrix,
        linkPreviewService: previewService,
      );
      addTearDown(c.dispose);

      expect(c.linkPreviewsEnabled, isFalse);
      expect(c.linkPreviewsInEncryptedRooms, isFalse);
      expect(
        await c.fetchLinkPreview('https://example.com', isEncryptedRoom: false),
        isNull,
      );
      expect(networkFetches, 0);

      // Enable general previews -> unencrypted works, encrypted stays blocked
      await c.setLinkPreviewsEnabled(true);
      expect(c.linkPreviewsEnabled, isTrue);
      expect(
        await c.fetchLinkPreview('https://example.com', isEncryptedRoom: true),
        isNull,
      );
      expect(networkFetches, 0);

      final unenc = await c.fetchLinkPreview(
        'https://example.com',
        isEncryptedRoom: false,
      );
      expect(unenc?.title, 'Brisk Docs');
      expect(networkFetches, 1);

      // Explicit opt-in enables encrypted room previews
      await c.setLinkPreviewsInEncryptedRooms(true);
      final enc = await c.fetchLinkPreview(
        'https://example.org',
        isEncryptedRoom: true,
      );
      expect(enc?.title, 'Brisk Docs');
      expect(networkFetches, 2);

      // Logout clears active link preview state back to OFF defaults
      await c.logout();
      expect(c.linkPreviewsEnabled, isFalse);
      expect(c.linkPreviewsInEncryptedRooms, isFalse);
    });

    test('Per-chat wallpaper override persists per room and falls back to global default', () async {
      final matrix = _StageDMatrixService();
      final c = await _bootController(matrix: matrix);
      addTearDown(c.dispose);

      expect(c.wallpaperIdForRoom('!r1:example.org'), isNull);
      expect(c.effectiveWallpaperForRoom('!r1:example.org'), c.wallpaper);

      await c.setRoomWallpaper('!r1:example.org', ChatWallpaper.aurora.name);
      expect(c.wallpaperIdForRoom('!r1:example.org'), 'aurora');
      expect(c.effectiveWallpaperForRoom('!r1:example.org'), ChatWallpaper.aurora);
      expect(c.wallpaperIdForRoom('!r2:example.org'), isNull);

      await c.setRoomWallpaper('!r1:example.org', null);
      expect(c.wallpaperIdForRoom('!r1:example.org'), isNull);
    });

    test('Silent send, Location, Contact card, and Sticker APIs create optimistic items and call MatrixService', () async {
      final matrix = _StageDMatrixService(
        initialRooms: const [
          RoomSummary(
            id: '!room:example.org',
            displayName: 'General',
            lastMessage: '',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
          ),
        ],
      );
      final c = await _bootController(matrix: matrix);
      addTearDown(c.dispose);
      await c.selectRoom('!room:example.org');

      await c.sendSilentMessage('Quiet note');
      expect(matrix.silentCalls.length, 1);
      expect(matrix.silentCalls.single.body, 'Quiet note');
      expect(c.currentMessages.any((m) => m.isSilent && m.body == 'Quiet note'), isTrue);

      await c.sendLocationMessage(
        latitude: 35.6892,
        longitude: 51.3890,
        label: 'Tehran',
      );
      expect(matrix.locationCalls.length, 1);
      expect(matrix.locationCalls.single.label, 'Tehran');
      expect(
        c.currentMessages.any((m) => m.locationGeoUri == 'geo:35.6892,51.389'),
        isTrue,
      );

      await c.sendContactCard(
        contactUserId: '@bob:example.org',
        displayName: 'Bob',
      );
      expect(matrix.contactCalls.length, 1);
      expect(matrix.contactCalls.single.userId, '@bob:example.org');
      expect(
        c.currentMessages.any(
          (m) => m.contactCardJson != null && m.contactCardJson!.contains('@bob:example.org'),
        ),
        isTrue,
      );

      final stickerTxn = await c.sendStickerAttachment(
        filePath: '/tmp/wave.webp',
        body: 'Wave',
        mimeType: 'image/webp',
        width: 256,
        height: 256,
      );
      expect(stickerTxn, 'txn-sticker-1');
      expect(matrix.stickerCalls.length, 1);
      expect(matrix.stickerCalls.single.mimeType, 'image/webp');
      expect(
        c.currentMessages.any((m) => m.mediaKind == 'sticker' && m.body == 'Wave'),
        isTrue,
      );
    });
  });

  group('UI Wiring: Chat Lists, InfoPanel, PeerProfileView, SecuritySettingsSection', () {
    testWidgets('ChatListPane shows marked-unread dot, context menu Mark Unread / Archive, Archive chip & custom folders', (tester) async {
      final matrix = _StageDMatrixService(
        initialRooms: const [
          RoomSummary(
            id: '!dm1:example.org',
            displayName: 'Bob',
            lastMessage: 'Hey',
            unreadCount: 0,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
          ),
          RoomSummary(
            id: '!grp1:example.org',
            displayName: 'Project',
            lastMessage: 'Done',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
          ),
        ],
      );
      final c = await _bootController(matrix: matrix);
      addTearDown(c.dispose);

      await tester.pumpWidget(
        _wrapApp(
          ListenableBuilder(
            listenable: c,
            builder: (_, _) => ChatListPane(
              controller: c,
              widthOverride: 520,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially no Archived chip
      expect(find.byKey(const ValueKey<String>('chat-folder-chip-archived')), findsNothing);
      expect(find.byKey(const ValueKey<String>('chat-list-add-folder-chip')), findsOneWidget);

      // Right-click Bob -> Mark as unread
      final bobCenter = tester.getCenter(find.text('Bob'));
      await tester.tapAt(bobCenter, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(find.text('Mark as unread'), findsOneWidget);
      expect(find.text('Archive'), findsOneWidget);

      await tester.tap(find.text('Mark as unread'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('marked-unread-dot-!dm1:example.org')),
        findsOneWidget,
      );

      // Right-click Project -> Archive
      final projCenter = tester.getCenter(find.text('Project'));
      await tester.tapAt(projCenter, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Archive'));
      await tester.pumpAndSettle();

      // Project disappears from main list and Archived chip appears
      expect(find.text('Project'), findsNothing);
      expect(find.byKey(const ValueKey<String>('chat-folder-chip-archived')), findsOneWidget);

      // Tap Archived chip -> Project appears
      await tester.tap(find.byKey(const ValueKey<String>('chat-folder-chip-archived')));
      await tester.pumpAndSettle();
      expect(find.text('Project'), findsOneWidget);

      // Tap '+' chip -> create custom folder via dialog
      final addFolderChip = find.byKey(
        const ValueKey<String>('chat-list-add-folder-chip'),
      );
      await tester.ensureVisible(addFolderChip);
      await tester.pumpAndSettle();
      await tester.tap(addFolderChip);
      await tester.pumpAndSettle();
      expect(find.text('New chat folder'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'VIP');
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(c.customFolders.map((f) => f.name), ['VIP']);
      expect(find.text('VIP'), findsOneWidget);
    });

    testWidgets('MobileChatListView shows marked-unread dot, long-press Mark Unread / Archive, Archive chip & + folder', (tester) async {
      final matrix = _StageDMatrixService(
        initialRooms: const [
          RoomSummary(
            id: '!dm1:example.org',
            displayName: 'Bob',
            lastMessage: 'Hey',
            unreadCount: 0,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
            isMarkedUnread: true,
          ),
          RoomSummary(
            id: '!arch1:example.org',
            displayName: 'Old Chat',
            lastMessage: 'Bye',
            unreadCount: 0,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
            isArchived: true,
          ),
        ],
      );
      final c = await _bootController(matrix: matrix);
      addTearDown(c.dispose);

      await tester.pumpWidget(
        _wrapApp(
          MobileChatListView(
            controller: c,
            onOpenNewChat: () {},
            onSelectRoom: (_) {},
            onOpenSavedMessages: () {},
            onOpenAccountSwitcher: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('mobile-marked-unread-dot-!dm1:example.org')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey<String>('mobile-folder-chip-archived')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('mobile-chat-list-add-folder-chip')), findsOneWidget);
      expect(find.text('Old Chat'), findsNothing);

      // Long-press Bob opens action sheet with Mark as read & Archive
      await tester.longPress(find.text('Bob'));
      await tester.pumpAndSettle();
      expect(find.text('Mark as read'), findsOneWidget);
      expect(find.text('Archive'), findsOneWidget);
    });

    testWidgets('InfoPanel wires Chat wallpaper, Verify with emojis, and Block/Unblock user with confirmation', (tester) async {
      String? pickedWallpaper;
      var sasStartedFor = '';
      var blockedUser = '';
      var unblockedUser = '';

      const dmRoom = RoomSummary(
        id: '!dm:example.org',
        displayName: 'Bob',
        lastMessage: 'Hi',
        unreadCount: 0,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
      );

      await tester.pumpWidget(
        _wrapApp(
          InfoPanel(
            room: dmRoom,
            members: const [
              RoomMember(
                userId: '@alice:example.org',
                displayName: 'Alice',
                powerLevel: 0,
                role: 'Member',
              ),
              RoomMember(
                userId: '@bob:example.org',
                displayName: 'Bob',
                powerLevel: 0,
                role: 'Member',
              ),
            ],
            messages: const [],
            isMuted: false,
            onToggleMute: () {},
            currentUserId: '@alice:example.org',
            strings: AppStrings(AppLanguage.en),
            onClose: () {},
            onSetRoomWallpaper: (wp) async => pickedWallpaper = wp,
            onStartSasVerification: (uid) async {
              sasStartedFor = uid;
              return const SasVerificationState(
                flowId: 'flow-info-1',
                otherUserId: '@bob:example.org',
                phase: 'emojis',
                emojis: [
                  SasEmoji(symbol: '🐶', description: 'Dog'),
                  SasEmoji(symbol: '🚀', description: 'Rocket'),
                  SasEmoji(symbol: '🔑', description: 'Key'),
                  SasEmoji(symbol: '🌙', description: 'Moon'),
                  SasEmoji(symbol: '🍕', description: 'Pizza'),
                  SasEmoji(symbol: '🎸', description: 'Guitar'),
                  SasEmoji(symbol: '⚓', description: 'Anchor'),
                ],
              );
            },
            onConfirmSasVerification: (uid, flowId) async =>
                SasVerificationState(
              flowId: flowId,
              otherUserId: uid,
              phase: 'done',
            ),
            onBlockUser: (uid) async {
              blockedUser = uid;
              return true;
            },
            onUnblockUser: (uid) async {
              unblockedUser = uid;
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Chat wallpaper picker
      await tester.tap(find.byKey(const ValueKey<String>('info-panel-wallpaper-btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cobalt Mist'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(pickedWallpaper, ChatWallpaper.aurora.name);

      // 2. Verify with emojis (SAS)
      await tester.tap(find.byKey(const ValueKey<String>('info-panel-verify-sas-btn')));
      await tester.pumpAndSettle();
      expect(sasStartedFor, '@bob:example.org');
      expect(find.text('🐶'), findsOneWidget);
      await tester.tap(find.text('They match'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      // 3. Block user with confirmation -> flips to Unblock user
      await tester.tap(find.byKey(const ValueKey<String>('info-panel-block-user-btn')));
      await tester.pumpAndSettle();
      expect(find.text('Block user?'), findsOneWidget);
      await tester.tap(find.text('Block'));
      await tester.pumpAndSettle();
      expect(blockedUser, '@bob:example.org');
      expect(find.text('Unblock user'), findsOneWidget);

      // 4. Unblock user with confirmation
      await tester.tap(find.byKey(const ValueKey<String>('info-panel-block-user-btn')));
      await tester.pumpAndSettle();
      expect(find.text('Unblock user?'), findsOneWidget);
      await tester.tap(find.text('Unblock'));
      await tester.pumpAndSettle();
      expect(unblockedUser, '@bob:example.org');
    });

    testWidgets('PeerProfileView wires Chat wallpaper, Verify with emojis, and Block user confirmation', (tester) async {
      String? pickedWallpaper;
      var sasStarted = false;
      var blockedUid = '';

      const dmRoom = RoomSummary(
        id: '!dm:example.org',
        displayName: 'Bob',
        lastMessage: 'Hi',
        unreadCount: 0,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
      );

      await tester.pumpWidget(
        _wrapApp(
          PeerProfileView(
            room: dmRoom,
            members: const [
              RoomMember(
                userId: '@alice:example.org',
                displayName: 'Alice',
                powerLevel: 0,
                role: 'Member',
              ),
              RoomMember(
                userId: '@bob:example.org',
                displayName: 'Bob',
                powerLevel: 0,
                role: 'Member',
              ),
            ],
            messages: const [],
            isMuted: false,
            currentUserId: '@alice:example.org',
            strings: AppStrings(AppLanguage.en),
            onBack: () {},
            onToggleMute: () {},
            onSetRoomWallpaper: (wp) async => pickedWallpaper = wp,
            onStartSasVerification: (uid) async {
              sasStarted = true;
              return SasVerificationState(
                flowId: 'flow-peer-1',
                otherUserId: uid,
                phase: 'emojis',
                emojis: const [
                  SasEmoji(symbol: '🐶', description: 'Dog'),
                  SasEmoji(symbol: '🚀', description: 'Rocket'),
                  SasEmoji(symbol: '🔑', description: 'Key'),
                  SasEmoji(symbol: '🌙', description: 'Moon'),
                  SasEmoji(symbol: '🍕', description: 'Pizza'),
                  SasEmoji(symbol: '🎸', description: 'Guitar'),
                  SasEmoji(symbol: '⚓', description: 'Anchor'),
                ],
              );
            },
            onCancelSasVerification: (_, _, {required mismatch}) async {},
            onBlockUser: (uid) async {
              blockedUid = uid;
              return true;
            },
            onUnblockUser: (_) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('peer-profile-wallpaper-btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fine Dots'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(pickedWallpaper, ChatWallpaper.minimalDots.name);

      await tester.tap(find.byKey(const ValueKey<String>('peer-profile-verify-sas-btn')));
      await tester.pumpAndSettle();
      expect(sasStarted, isTrue);
      await tester.tap(find.text("They don't match"));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('peer-profile-block-user-btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Block'));
      await tester.pumpAndSettle();
      expect(blockedUid, '@bob:example.org');
    });

    testWidgets('SecuritySettingsSection gates encrypted Link Previews behind warning dialog, lists Blocked Users with Unblock, and launches SAS verification', (tester) async {
      final matrix = _StageDMatrixService(
        initialIgnoredUsers: const ['@troll:example.org'],
      );
      final c = await _bootController(matrix: matrix);
      addTearDown(c.dispose);
      await c.refreshIgnoredUsers();

      await tester.pumpWidget(
        _wrapApp(
          SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SecuritySettingsSection(
              controller: c,
              devicesService: _NoopDevicesService(),
              onShowToast: (_, {isError = false}) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Verify device with emojis (SAS)
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('settings_verify_sas_row')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('settings_verify_sas_row')),
      );
      await tester.pumpAndSettle();
      expect(matrix.sasStartCalls.length, 1);
      expect(find.text('🐶'), findsOneWidget);
      await tester.tap(find.text('They match'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      // 2. Link Previews OFF by default -> enable general toggle
      expect(c.linkPreviewsEnabled, isFalse);
      expect(c.linkPreviewsInEncryptedRooms, isFalse);

      final generalToggle = find.byKey(
        const ValueKey<String>('settings_link_previews_toggle'),
      );
      await tester.ensureVisible(generalToggle);
      await tester.tap(generalToggle);
      await tester.pumpAndSettle();
      expect(c.linkPreviewsEnabled, isTrue);
      expect(c.linkPreviewsInEncryptedRooms, isFalse);

      // 3. Tapping "Allow in encrypted chats" shows privacy warning; dismissing keeps it OFF
      final encToggle = find.byKey(
        const ValueKey<String>('settings_link_previews_encrypted_toggle'),
      );
      await tester.ensureVisible(encToggle);
      await tester.tap(encToggle);
      await tester.pumpAndSettle();
      expect(
        find.text('Privacy warning: Encrypted room link previews'),
        findsOneWidget,
      );
      await tester.tap(find.text('Keep disabled'));
      await tester.pumpAndSettle();
      expect(c.linkPreviewsInEncryptedRooms, isFalse);

      // Accepting privacy warning enables encrypted room previews
      await tester.tap(encToggle);
      await tester.pumpAndSettle();
      await tester.tap(find.text('I understand, enable'));
      await tester.pumpAndSettle();
      expect(c.linkPreviewsInEncryptedRooms, isTrue);

      // 4. Blocked users list displays @troll:example.org and Unblock button removes them
      final unblockBtn = find.byKey(
        const ValueKey<String>('settings_unblock_user_@troll:example.org'),
      );
      await tester.ensureVisible(unblockBtn);
      expect(find.text('@troll:example.org'), findsOneWidget);
      await tester.tap(unblockBtn);
      await tester.pumpAndSettle();
      expect(c.isUserBlocked('@troll:example.org'), isFalse);
      expect(matrix.unignoredCalls, contains('@troll:example.org'));
      expect(
        find.byKey(const ValueKey<String>('settings_blocked_users_empty')),
        findsOneWidget,
      );
    });
  });
}

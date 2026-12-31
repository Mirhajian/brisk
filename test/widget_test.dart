import 'dart:async';
import 'dart:typed_data';

import 'package:brisk/app.dart';
import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/mini_window_service.dart';
import 'package:brisk/platform/notification_service.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/platform/sound_service.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/call_controller.dart';
import 'package:brisk/services/call_models.dart';
import 'package:brisk/services/group_call_layout.dart';
import 'package:brisk/services/matrix_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/admin_console_view.dart';
import 'package:brisk/ui/group_call_stage.dart';
import 'package:brisk/ui/message_bubble.dart';
import 'package:brisk/ui/widgets/brisk_icons.dart';
import 'package:brisk/ui/widgets/expression_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeMatrixService implements MatrixService {
  final _syncCtrl = StreamController<SyncConnectionState>.broadcast();
  final _roomsCtrl = StreamController<List<RoomSummary>>.broadcast();
  final _msgCtrl = StreamController<List<ChatMessage>>.broadcast();

  final List<String> sentMessages = [];
  final List<String> reactionsSent = [];
  final List<String> editedMessages = [];
  final List<String> deletedMessages = [];

  @override
  bool get useSdkTimeline => true;

  @override
  Future<void> setUseSdkTimeline(bool enabled) async {}

  @override
  Future<bool> getUseSdkTimeline() async => true;

  @override
  Future<bool> paginateSdkTimelineBackwards(String roomId, {int limit = 80}) async => false;

  final _rooms = <RoomSummary>[
    const RoomSummary(
      id: '!admin:example.org',
      displayName: 'Conduit Admin',
      lastMessage: 'Type help for commands',
      unreadCount: 1,
      isDirect: false,
      isEncrypted: false,
      isAdminRoom: true,
      isPinned: true,
      memberCount: 2,
      lastTimestampMs: 1735130000000,
      canonicalAlias: '#admins:example.org',
    ),
    const RoomSummary(
      id: '!dm:example.org',
      displayName: 'Sara',
      lastMessage: 'سلام، حالت چطوره؟',
      unreadCount: 0,
      isDirect: true,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 2,
      lastTimestampMs: 1735129000000,
    ),
  ];

  final _msgs = <String, List<ChatMessage>>{
    '!admin:example.org': [
      const ChatMessage(
        id: '\$1',
        roomId: '!admin:example.org',
        senderId: '@conduit:example.org',
        senderName: 'conduit',
        body: 'Conduit status:\n```text\nuptime: 198d\nram: 158MB\n```',
        timestampMs: 1735130000000,
        isOwn: false,
        isNotice: true,
      ),
    ],
    '!dm:example.org': [
      const ChatMessage(
        id: '\$2',
        roomId: '!dm:example.org',
        senderId: '@sara:example.org',
        senderName: 'sara',
        body: 'سلام، حالت چطوره؟',
        timestampMs: 1735129000000,
        isOwn: false,
      ),
    ],
  };

  @override
  String? get lastSyncError => null;

  @override
  Stream<SyncConnectionState> get syncStateStream => _syncCtrl.stream;

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Stream<CallSignalEvent> get callSignalStream => const Stream.empty();

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) => _msgCtrl.stream;

  String? activeRoomId;

  @override
  void setActiveRoom(String? roomId) {
    activeRoomId = roomId;
  }

  @override
  void clearActiveRoom() => setActiveRoom(null);

  final Set<String> ignoredUsers = <String>{};

  @override
  Future<void> setRoomMarkedUnread({
    required String roomId,
    required bool unread,
  }) async {}

  @override
  Future<void> setRoomArchived({
    required String roomId,
    required bool archived,
  }) async {}

  @override
  Future<List<String>> getIgnoredUsers() async =>
      ignoredUsers.toList(growable: false);

  @override
  Future<void> ignoreUser(String userId) async {
    ignoredUsers.add(userId);
  }

  @override
  Future<void> unignoreUser(String userId) async {
    ignoredUsers.remove(userId);
  }

  @override
  Future<String> sendSilentTextMessage({
    required String roomId,
    required String body,
    String? replyToEventId,
  }) =>
      sendTextMessage(roomId: roomId, body: body);

  @override
  Future<String> sendLocationMessage({
    required String roomId,
    required double latitude,
    required double longitude,
    required String label,
  }) =>
      sendTextMessage(roomId: roomId, body: label);

  @override
  Future<String> sendContactCard({
    required String roomId,
    required String contactUserId,
    required String displayName,
  }) =>
      sendTextMessage(
        roomId: roomId,
        body: 'Contact: $displayName ($contactUserId)',
      );

  @override
  Future<String> sendStickerAttachment({
    required String roomId,
    required String filePath,
    required String body,
    required String mimeType,
    int? width,
    int? height,
  }) =>
      sendFileAttachment(
        roomId: roomId,
        filePath: filePath,
        filename: body,
        mimeType: mimeType,
      );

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
      deviceId: 'TESTDEV',
      homeserverUrl: homeserverUrl,
      serverName: 'example.org',
      accessToken: 'dummy-token',
    );
  }

  @override
  Future<SessionInfo> registerAccount({
    required String homeserverUrl,
    required String username,
    required String password,
    String? registrationToken,
    required String storePath,
    required String storePassphrase,
  }) async {
    return SessionInfo(
      userId: '@$username:example.org',
      deviceId: 'NEWDEV',
      homeserverUrl: homeserverUrl,
      serverName: 'example.org',
      accessToken: 'dummy-token',
    );
  }

  @override
  Future<void> restoreSession({
    required SessionInfo session,
    required String storePath,
    required String storePassphrase,
  }) async {}

  int changePasswordCalls = 0;
  bool? lastChangePasswordLogoutDevices;
  Object? changePasswordError;

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
    required bool logoutDevices,
  }) async {
    changePasswordCalls++;
    lastChangePasswordLogoutDevices = logoutDevices;
    if (changePasswordError != null) {
      throw changePasswordError!;
    }
  }

  @override
  Future<void> startSync() async => _syncCtrl.add(SyncConnectionState.syncing);

  @override
  Future<void> stopSync() async => _syncCtrl.add(SyncConnectionState.disconnected);

  @override
  Future<bool> saveDraftsJson(String draftsJson) async => false;

  @override
  Future<String?> loadDraftsJson() async => null;

  @override
  Future<void> indexMessagesForSearch({
    required String roomId,
    required List<ChatMessage> messages,
  }) async {}

  @override
  Future<List<GlobalSearchHit>> searchGlobalMessages(
    String query, {
    String? roomId,
    int limit = 50,
  }) async =>
      const [];

  @override
  Future<void> clearGlobalSearchIndex() async {}

  @override
  Future<void> setRoomName({
    required String roomId,
    required String name,
  }) async {}

  @override
  Future<void> setRoomTopic({
    required String roomId,
    required String topic,
  }) async {}

  @override
  Future<void> setRoomAvatar({
    required String roomId,
    required Uint8List bytes,
    required String mimeType,
  }) async {}

  @override
  Future<void> inviteUserToRoom({
    required String roomId,
    required String userId,
  }) async {}

  @override
  Future<void> kickUserFromRoom({
    required String roomId,
    required String userId,
    String? reason,
  }) async {}

  @override
  Future<void> banUserFromRoom({
    required String roomId,
    required String userId,
    String? reason,
  }) async {}

  @override
  Future<void> setMemberPowerLevel({
    required String roomId,
    required String userId,
    required int powerLevel,
  }) async {}

  @override
  Future<String> getRoomInviteLink(String roomId) async =>
      'https://matrix.to/#/$roomId';

  @override
  Future<RoomPermissions> getRoomPermissions(String roomId) async =>
      RoomPermissions.none;

  @override
  Future<String> sendMediaAttachment({
    required String roomId,
    required String filePath,
    required String filename,
    required String mimeType,
    String? caption,
    int? width,
    int? height,
    String? blurhash,
    int? durationMs,
    bool isVoice = false,
    List<int>? waveform,
  }) =>
      sendFileAttachment(
        roomId: roomId,
        filePath: filePath,
        filename: filename,
        mimeType: mimeType,
        caption: caption,
      );

  @override
  Future<String> sendFormattedMessage({
    required String roomId,
    required String body,
    required String formattedBody,
    String? replyToEventId,
  }) =>
      sendTextMessage(roomId: roomId, body: body);

  @override
  Future<void> setRoomNotificationMode({
    required String roomId,
    required String mode,
  }) async {}

  @override
  Future<String> sendPollStart({
    required String roomId,
    required String question,
    required List<String> options,
    bool disclosed = true,
  }) =>
      sendTextMessage(roomId: roomId, body: question);

  @override
  Future<String> sendPollResponse({
    required String roomId,
    required String pollStartEventId,
    required List<String> optionIds,
  }) async =>
      'poll-vote-txn';

  @override
  Future<String> sendPollEnd({
    required String roomId,
    required String pollStartEventId,
    required String fallbackText,
  }) async =>
      'poll-end-txn';

  @override
  Future<ChatMessage?> fetchRoomEvent(String roomId, String eventId) async {
    for (final m in _msgs[roomId] ?? const <ChatMessage>[]) {
      if (m.id == eventId) return m;
    }
    return null;
  }

  @override
  Future<List<RoomSummary>> loadRooms() async => _rooms;

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      _msgs[roomId] ?? const [];

  @override
  Future<String> sendTextMessage({required String roomId, required String body}) async {
    sentMessages.add(body);
    final txnId = '\$sent-${sentMessages.length}';
    final list = List<ChatMessage>.from(_msgs[roomId] ?? const [])
      ..add(ChatMessage(
        id: txnId,
        roomId: roomId,
        senderId: '@me:example.org',
        senderName: 'me',
        body: body,
        timestampMs: 1735130100000,
        isOwn: true,
      ));
    _msgs[roomId] = list;
    _msgCtrl.add(list);
    return txnId;
  }

  @override
  Future<String> sendReplyMessage({
    required String roomId,
    required String replyToEventId,
    required String body,
  }) =>
      sendTextMessage(roomId: roomId, body: body);

  @override
  Future<String> editMessage({
    required String roomId,
    required String eventId,
    required String newBody,
  }) async {
    editedMessages.add('$eventId:$newBody');
    return 'edit-txn-${editedMessages.length}';
  }

  @override
  Future<void> deleteMessage({required String roomId, required String eventId}) async {
    deletedMessages.add(eventId);
  }

  @override
  Future<void> sendReaction({
    required String roomId,
    required String eventId,
    required String emoji,
  }) async {
    reactionsSent.add('$eventId:$emoji');
  }

  @override
  Future<void> pinMessage({required String roomId, required String eventId}) async {}

  @override
  Future<void> unpinMessage({required String roomId, required String eventId}) async {}

  @override
  Future<void> setRoomPinned({
    required String roomId,
    required bool pinned,
    double? order,
  }) async {}

  @override
  Future<void> sendTyping({required String roomId, required bool typing}) async {}

  @override
  Future<void> markRead({required String roomId, required String eventId}) async {}

  @override
  Future<void> markReadUpTo({required String roomId, required String eventId}) =>
      markRead(roomId: roomId, eventId: eventId);

  @override
  Future<String> sendFileAttachment({
    required String roomId,
    required String filePath,
    required String filename,
    required String mimeType,
    String? caption,
  }) async =>
      'file-txn-1';

  @override
  Future<Uint8List> downloadMediaBytes(
    String mediaSourceJson, {
    String? roomId,
    String? mediaKind,
  }) async =>
      Uint8List(0);

  @override
  Future<Uint8List?> downloadAvatarBytes(
    String mxcUrl, {
    String? roomId,
  }) async =>
      null;

  @override
  Future<MyProfile?> getMyProfile() async => const MyProfile(
        userId: '@me:example.org',
        displayName: 'Me',
      );

  @override
  Future<void> setMyDisplayName(String displayName) async {}

  @override
  Future<String?> setMyAvatar({required String filePath, required String mimeType}) async => null;

  @override
  Future<void> removeMyAvatar() async {}

  @override
  Future<String> createDm(String userId) async => '!dm-$userId:example.org';

  String? fakeSavedMessagesRoomId;
  final Map<String, Map<String, List<String>>> fakeSavedMessageTags = {};

  @override
  Future<String?> getSavedMessagesRoomId() async => fakeSavedMessagesRoomId;

  @override
  Future<String> ensureSavedMessagesRoom() async {
    fakeSavedMessagesRoomId ??= '!saved-self:example.org';
    final hasRoom = _rooms.any((r) => r.id == fakeSavedMessagesRoomId);
    if (!hasRoom) {
      _rooms.add(
        RoomSummary(
          id: fakeSavedMessagesRoomId!,
          displayName: 'Saved Messages',
          lastMessage: '',
          unreadCount: 0,
          isDirect: true,
          isEncrypted: true,
          isAdminRoom: false,
          isPinned: false,
          memberCount: 1,
        ),
      );
      _roomsCtrl.add(List<RoomSummary>.from(_rooms));
    }
    return fakeSavedMessagesRoomId!;
  }

  @override
  Future<Map<String, List<String>>> loadSavedMessageTags(String roomId) async {
    final map = fakeSavedMessageTags[roomId];
    if (map == null) return const {};
    return {
      for (final e in map.entries) e.key: List<String>.unmodifiable(e.value),
    };
  }

  @override
  Future<List<String>> setSavedMessageTags({
    required String roomId,
    required String targetEventId,
    required List<String> tags,
  }) async {
    final map = fakeSavedMessageTags.putIfAbsent(roomId, () => {});
    final clean = List<String>.unmodifiable(tags);
    map[targetEventId] = clean;
    return clean;
  }

  @override
  Future<String> createGroup({
    required String name,
    String? topic,
    bool encrypted = true,
    List<String> inviteUsers = const [],
  }) async =>
      '!grp-$name:example.org';

  @override
  Future<String> joinRoom(String roomIdOrAlias) async => roomIdOrAlias;

  @override
  Future<void> acceptInvite(String roomId) async {}

  @override
  Future<void> declineInvite(String roomId) async {}

  @override
  Stream<TypingUpdateEvent> get typingStream => const Stream.empty();

  @override
  Stream<PresenceUpdateEvent> get presenceStream => const Stream.empty();

  @override
  Stream<SendQueueEvent> get sendQueueStream => const Stream.empty();

  @override
  Future<List<PendingOutgoing>> listPendingSends(String roomId) async => const [];

  @override
  Future<void> retryPendingSend({
    required String roomId,
    required String transactionId,
  }) async {}

  @override
  Future<bool> cancelPendingSend({
    required String roomId,
    required String transactionId,
  }) async =>
      false;

  @override
  Future<int> countPendingSends() async => 0;

  @override
  Future<bool> activateAccount(String userId) async => false;

  @override
  Future<List<UserDirectoryEntry>> searchUsers(String query, {int limit = 12}) async => const [];

  @override
  Future<UserProfileLookup> getUserProfile(String userId) async =>
      UserProfileLookup(userId: userId, exists: false);

  @override
  Future<PresenceUpdateEvent?> getUserPresence(String userId) async => null;

  @override
  Future<void> setMyPresence({required String state, String? statusMsg}) async {}

  @override
  Future<String> forwardMessage({
    required String targetRoomId,
    required String body,
    required String sourceSender,
    String? sourceRoom,
    String? mediaKind,
    String? mediaFilename,
    String? mediaSourceJson,
  }) =>
      sendTextMessage(roomId: targetRoomId, body: body);

  @override
  Future<List<RoomMember>> loadRoomMembers(String roomId) async => const [
        RoomMember(userId: '@me:example.org', displayName: 'me', powerLevel: 100, role: 'Admin'),
        RoomMember(userId: '@conduit:example.org', displayName: 'conduit', powerLevel: 50, role: 'Mod'),
      ];

  @override
  Future<String> enableKeyBackup({String? passphrase}) async => '';

  @override
  Future<String> resetRecoveryKey() async => '';

  @override
  Future<bool> restoreKeyBackup(String recoveryKey) async => false;

  @override
  Future<void> exportRoomKeys({
    required String path,
    required String passphrase,
  }) async {}

  @override
  Future<int> importRoomKeys({
    required String path,
    required String passphrase,
  }) async =>
      0;

  @override
  Future<void> downloadRoomKeys(String roomId) async {}

  @override
  Future<SasVerificationState> startSasVerification({
    required String userId,
    String? deviceId,
  }) async =>
      SasVerificationState(
        flowId: 'fake-flow-1',
        otherUserId: userId,
        otherDeviceId: deviceId,
        phase: 'requested',
      );

  @override
  Future<SasVerificationState?> getSasVerificationState({
    required String userId,
    required String flowId,
  }) async =>
      null;

  @override
  Future<SasVerificationState> acceptSasVerification({
    required String userId,
    required String flowId,
  }) async =>
      SasVerificationState(
        flowId: flowId,
        otherUserId: userId,
        phase: 'started',
        isIncoming: true,
      );

  @override
  Future<SasVerificationState> confirmSasVerification({
    required String userId,
    required String flowId,
  }) async =>
      SasVerificationState(
        flowId: flowId,
        otherUserId: userId,
        phase: 'confirmed',
      );

  @override
  Future<void> cancelSasVerification({
    required String userId,
    required String flowId,
    bool mismatch = false,
  }) async {}

  @override
  Future<List<SasVerificationState>> listPendingVerifications() async =>
      const [];

  @override
  Future<EncryptionStatus> getEncryptionStatus() async => const EncryptionStatus(
        userId: '@me:example.org',
        deviceId: 'TESTDEV',
        recoveryState: 'Disabled',
        backupState: 'Disabling',
        isCrossSigningReady: true,
      );

  @override
  Future<TurnServerInfo> fetchTurnServer() async => const TurnServerInfo(
        username: 'test',
        password: 'pw',
        uris: ['turn:example.org:3478?transport=udp', 'stun:example.org:3478'],
        ttlSeconds: 3600,
      );

  @override
  Future<void> sendCallEvent({
    required String roomId,
    required String eventType,
    required String contentJson,
  }) async {}

  @override
  Future<MatrixRtcDiscovery> checkMatrixRtcSupport() async => const MatrixRtcDiscovery(
        supported: false,
        source: 'none',
        detail: 'Fake backend: no MatrixRTC',
      );

  @override
  Future<void> logout() async {}

  @override
  Future<void> closeAccountClient(String userId) async {}

  @override
  Future<CacheUsage> getCacheUsage() async => CacheUsage.empty;

  @override
  Future<CacheUsage> setCachePolicy({
    required int maxCacheSizeMb,
    required int expiryDays,
  }) async =>
      CacheUsage(
        totalBytes: 0,
        messagesBytes: 0,
        imagesBytes: 0,
        videosBytes: 0,
        audioBytes: 0,
        filesBytes: 0,
        avatarsBytes: 0,
        otherMediaBytes: 0,
        maxCacheSizeMb: maxCacheSizeMb,
        expiryDays: expiryDays,
      );

  @override
  Future<CacheUsage> clearCache({
    bool clearMedia = true,
    bool clearMessages = false,
    String? roomId,
  }) async =>
      CacheUsage.empty;

  @override
  Future<void> dispose() async {
    await _syncCtrl.close();
    await _roomsCtrl.close();
    await _msgCtrl.close();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Brisk login -> chat list -> admin room code block & destructive warning', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final fake = FakeMatrixService();
    final ctrl = AppController(
      matrixService: fake,
      secureStorage: InMemorySecureStorage(),
      defaultHomeserverUrl: 'https://matrix.example.org',
      storePathResolver: () async => '/tmp/brisk_test_store',
    );
    ctrl.authPhase = AuthPhase.loggedOut;

    await tester.pumpWidget(BriskApp(controller: ctrl));
    await tester.pumpAndSettle();

    expect(find.text('Brisk'), findsOneWidget);
    expect(find.text('Sign in'), findsWidgets);

    await tester.enterText(find.byType(TextField).at(1), 'alice');
    await tester.enterText(find.byType(TextField).at(2), 'password123');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Conduit Admin'), findsWidgets);
    expect(find.text('ADMIN'), findsWidgets);
    // Admin room opens directly on the graphical Console dashboard.
    expect(find.text('Console'), findsOneWidget);
    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('Server Memory'), findsOneWidget);
    // Only ONE chat switcher button should exist (the header Console | Chat pill).
    expect(find.text('Open Admin Chat'), findsNothing);

    // Switch to Bot segment in the 3-segment switcher (Console | Chat | Bot) to inspect bot replies.
    expect(find.text('Chat'), findsOneWidget);
    expect(find.text('Bot'), findsOneWidget);
    await tester.tap(find.text('Bot'));
    await tester.pumpAndSettle();
    expect(find.textContaining('uptime: 198d'), findsOneWidget);

    // Right ExpressionPanel starts closed by default and opens on demand via composer emoji button;
    // clicking the top chat header opens center PeerProfileView.
    expect(find.text('Stickers'), findsNothing);
    await tester.tap(find.byTooltip('Emoji'));
    await tester.pumpAndSettle();
    expect(find.text('Emoji'), findsOneWidget);
    expect(find.text('Stickers'), findsOneWidget);
    await tester.tap(find.text('Conduit Admin').last);
    await tester.pumpAndSettle();
    expect(find.text('Admin'), findsWidgets);
    expect(find.text('Moderator'), findsOneWidget);

    // Switch to Profile Security tab and confirm E2EE metadata renders
    await tester.tap(find.text('Security'));
    await tester.pumpAndSettle();
    expect(find.text('Encryption & security'), findsOneWidget);

    // Return to timeline cleanly via Back button (opens Console), switch directly to Bot
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    // Close the wide ExpressionPanel so the Admin Console/Chat/Bot header pill
    // has full desktop width with text labels visible.
    if (find.byTooltip('Close').evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip('Close').first);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Bot'));
    await tester.pumpAndSettle();

    // Send destructive command -> confirmation dialog appears
    final composer = find.byWidgetPredicate(
      (w) => w is TextField && (w.decoration?.hintText?.contains('Admin command') ?? false),
    );
    await tester.enterText(composer, 'users deactivate @bob:example.org');
    await tester.tap(find.byIcon(LucideIcons.sendHorizontal));
    await tester.pumpAndSettle();
    expect(find.text('Confirm Destructive Admin Command'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(fake.sentMessages, isEmpty);

    // Tap read-only shortcut and send
    await tester.tap(find.text('help'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(LucideIcons.sendHorizontal));
    await tester.pumpAndSettle();
    expect(fake.sentMessages, ['@conduit:example.org: --help']);

    // Switch to Chat segment to send a plain message to fellow admins without bot prefix
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    final plainComposer = find.byWidgetPredicate(
      (w) => w is TextField && (w.decoration?.hintText?.toLowerCase().contains('message') ?? false),
    );
    await tester.enterText(plainComposer, 'Hey admins, coturn looks green');
    await tester.tap(find.byIcon(LucideIcons.sendHorizontal));
    await tester.pumpAndSettle();
    expect(fake.sentMessages.last, 'Hey admins, coturn looks green');
  });

  testWidgets('Create account tab validates password match and registers', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final fake = FakeMatrixService();
    final ctrl = AppController(
      matrixService: fake,
      secureStorage: InMemorySecureStorage(),
      defaultHomeserverUrl: 'https://matrix.example.org',
      storePathResolver: () async => '/tmp/brisk_test_store_reg',
    );
    ctrl.authPhase = AuthPhase.loggedOut;

    await tester.pumpWidget(BriskApp(controller: ctrl));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(1), 'newuser');
    await tester.enterText(find.byType(TextField).at(2), 'secret123');
    await tester.enterText(find.byType(TextField).at(3), 'mismatch');
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await tester.pumpAndSettle();
    expect(find.text('Passwords do not match.'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(3), 'secret123');
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await tester.pumpAndSettle();
    expect(ctrl.authPhase, AuthPhase.loggedIn);
    expect(ctrl.session?.userId, '@newuser:example.org');
  });

  testWidgets('Theme presets and sidebar width clamp cleanly', (tester) async {
    final fake = FakeMatrixService();
    final ctrl = AppController(
      matrixService: fake,
      secureStorage: InMemorySecureStorage(),
      storePathResolver: () async => '/tmp/brisk_test_store_theme',
    );
    ctrl.setSidebarWidth(999);
    expect(ctrl.sidebarWidth, AppController.maxSidebarWidth);
    ctrl.setSidebarWidth(100);
    expect(ctrl.sidebarWidth, AppController.minSidebarWidth);

    ctrl.setThemePreset(BriskThemePreset.tintedSlate);
    expect(ctrl.themePreset, BriskThemePreset.tintedSlate);
    expect(ctrl.brightness, Brightness.dark);

    ctrl.setThemePreset(BriskThemePreset.dayClassic);
    expect(ctrl.themePreset, BriskThemePreset.dayClassic);
    expect(ctrl.brightness, Brightness.light);

    ctrl.setMessageFontSize(16.0);
    expect(ctrl.messageFontSize, 16.0);
    ctrl.setBubbleRadius(20.0);
    expect(ctrl.bubbleRadius, 20.0);
    ctrl.setCompactRows(true);
    expect(ctrl.compactRows, isTrue);
    ctrl.setAnimationsEnabled(false);
    expect(ctrl.animationsEnabled, isFalse);
    ctrl.setSendOnEnter(false);
    expect(ctrl.sendOnEnter, isFalse);
    ctrl.dispose();
  });

  testWidgets('Responsive window tiers and Settings dialog open cleanly', (tester) async {
    final fake = FakeMatrixService();
    final ctrl = AppController(
      matrixService: fake,
      secureStorage: InMemorySecureStorage(),
      defaultHomeserverUrl: 'https://matrix.example.org',
      storePathResolver: () async => '/tmp/brisk_test_store_resp',
    );
    ctrl.authPhase = AuthPhase.loggedOut;

    // Compact window (< 720px)
    tester.view.physicalSize = const Size(560, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(BriskApp(controller: ctrl));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), 'alice');
    await tester.enterText(find.byType(TextField).at(2), 'password123');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    // Tap chat in compact mode -> switches to timeline with back button
    await tester.tap(find.text('Conduit Admin').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Back'), findsOneWidget);

    // Go back to list and open inline Settings via the Account & Settings nav pill
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message?.contains('Settings') ?? false),
      ).first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Appearance & Language'), findsWidgets);

    // Wide window (>= 1120px) shows FolderRail + Settings sidebar + right detail page
    tester.view.physicalSize = const Size(1280, 800);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Appearance & Language'), findsWidgets);
    expect(find.text('Chat & Calls'), findsOneWidget);
    expect(find.text('Privacy & Security'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('Reaction dedupe/toggle-off model & DeliveryStatus sending/read ticks', (tester) async {
    // Model sanity: deduplicate senders per emoji key and toggle off when reacting again.
    final byKey = <String, Set<String>>{};
    void applyReaction(String key, String senderId, {required bool toggle}) {
      final senders = byKey.putIfAbsent(key, () => <String>{});
      if (toggle && senders.contains(senderId)) {
        senders.remove(senderId);
        if (senders.isEmpty) byKey.remove(key);
      } else {
        senders.add(senderId);
      }
    }

    applyReaction('👍', '@alice:example.org', toggle: false);
    applyReaction('👍', '@alice:example.org', toggle: false); // duplicate sender ignored
    applyReaction('👍', '@bob:example.org', toggle: false);
    expect(byKey['👍']!.length, 2);

    applyReaction('👍', '@alice:example.org', toggle: true); // toggle off
    expect(byKey['👍']!.length, 1);
    expect(byKey['👍']!.contains('@alice:example.org'), isFalse);

    final reactedEvents = <String>[];
    const sendingMsg = ChatMessage(
      id: '\$sending',
      roomId: '!dm:example.org',
      senderId: '@me:example.org',
      senderName: 'Me',
      body: 'Sending message',
      timestampMs: 1735130000000,
      isOwn: true,
      deliveryStatus: DeliveryStatus.sending,
      reactions: [
        ReactionCount(key: '👍', count: 1, reactedByMe: true),
      ],
    );
    const readMsg = ChatMessage(
      id: '\$read',
      roomId: '!dm:example.org',
      senderId: '@me:example.org',
      senderName: 'Me',
      body: 'Read message',
      timestampMs: 1735130060000,
      isOwn: true,
      deliveryStatus: DeliveryStatus.read,
    );

    const strings = AppStrings(AppLanguage.en);
    await tester.pumpWidget(
      MaterialApp(
        theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
        home: Scaffold(
          body: Column(
            children: [
              MessageBubble(
                message: sendingMsg,
                showSender: false,
                groupedWithPrev: false,
                strings: strings,
                animationsEnabled: false,
                onReact: (emoji) => reactedEvents.add(emoji),
              ),
              MessageBubble(
                message: readMsg,
                showSender: false,
                groupedWithPrev: false,
                strings: strings,
                animationsEnabled: false,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(BriskDeliveryTick), findsNWidgets(2));
    expect(find.byKey(const ValueKey('sending')), findsOneWidget);
    expect(find.byKey(const ValueKey('double')), findsOneWidget);

    await tester.tap(find.text('1'));
    await tester.pump();
    expect(reactedEvents, ['👍']);
  });

  test('CallController defaults miniWindowEnabled, isGroupCall, and remoteMuted to false', () async {
    final fake = FakeMatrixService();
    final callCtrl = CallController(
      matrixService: fake,
      miniWindowService: NoopMiniWindowService(),
    );

    expect(callCtrl.miniWindowEnabled, isFalse);
    expect(callCtrl.isGroupCall, isFalse);
    expect(callCtrl.remoteMuted, isFalse);

    callCtrl.dispose();
    await fake.dispose();
  });

  testWidgets('GroupCallStage renders Admin controls button and Muted badge on muted tiles', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final layoutCtrl = GroupCallLayoutController(
      initialTiles: const [
        CallTile(
          id: 'host',
          participantId: '@me:example.org',
          displayName: 'Host',
          isLocal: true,
          isMuted: false,
        ),
        CallTile(
          id: 'bob',
          participantId: '@bob:example.org',
          displayName: 'Bob',
          isMuted: true,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
        home: GroupCallStage(
          roomName: 'Standup',
          discovery: const MatrixRtcDiscovery(
            supported: false,
            source: 'none',
            detail: 'No MatrixRTC yet',
          ),
          layoutController: layoutCtrl,
          isHost: true,
          onClose: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Admin'), findsOneWidget);
    expect(find.text('Muted'), findsOneWidget);

    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(find.text('Admin Controls'), findsOneWidget);
    expect(find.text('Mute all participants'), findsOneWidget);
  });

  testWidgets('ExpressionPanel Stickers tab shows clean reserved empty state', (tester) async {
    tester.view.physicalSize = const Size(480, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
        home: Scaffold(
          body: ExpressionPanel(
            onSelectEmoji: (_) {},
            animationsEnabled: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Stickers'));
    await tester.pumpAndSettle();

    expect(find.text('Stickers coming later'), findsOneWidget);
    expect(find.text('Import .zip'), findsNothing);
    expect(find.text('Import files'), findsNothing);
    expect(find.text('Import folder'), findsNothing);
  });

  testWidgets('MessageBubble renders extensionless sticker filenames frameless without caption', (tester) async {
    final transparentPng = Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
      0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
      0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
      0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ]);

    const stickerMsg = ChatMessage(
      id: '\$stk1',
      roomId: '!dm:example.org',
      senderId: '@me:example.org',
      senderName: 'me',
      body: '003_AgAD5VUAAiPtGUg',
      timestampMs: 1735130000000,
      isOwn: true,
      deliveryStatus: DeliveryStatus.read,
      mediaKind: 'image',
      mediaFilename: '003_AgAD5VUAAiPtGUg',
      mediaSourceJson: '{"url":"mxc://example.org/test1"}',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
        home: Scaffold(
          body: MessageBubble(
            message: stickerMsg,
            showSender: false,
            groupedWithPrev: false,
            strings: AppStrings(AppLanguage.en),
            animationsEnabled: false,
            mediaLoader: (_) async => transparentPng,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('003_AgAD5VUAAiPtGUg'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(BriskBubbleTail), findsNothing);
  });

  test('Optimistic message and sticker persist across sync updates with sending status', () async {
    final fake = _ControlledMatrixService();
    final ctrl = AppController(
      matrixService: fake,
      secureStorage: InMemorySecureStorage(),
      storePathResolver: () async => '/tmp/brisk-test-opt',
    );
    await ctrl.login(
      homeserverUrl: 'https://example.org',
      username: 'me',
      password: 'pw',
    );
    await ctrl.selectRoom('!dm:example.org');

    final sendCompleter = Completer<void>();
    fake.pendingSend = sendCompleter.future;

    // Kick off sending a text message (stays in flight).
    final sendFuture = ctrl.sendMessage('Still uploading…');
    expect(
      ctrl.currentMessages.any(
        (m) => m.body == 'Still uploading…' && m.deliveryStatus == DeliveryStatus.sending,
      ),
      isTrue,
    );

    // Simulate a background sync pushing the old server timeline without the new message.
    fake.emitRoomMessages('!dm:example.org', const []);
    await Future<void>.delayed(Duration.zero);

    // Optimistic message MUST remain visible with clock icon (sending).
    expect(
      ctrl.currentMessages.any(
        (m) => m.body == 'Still uploading…' && m.deliveryStatus == DeliveryStatus.sending,
      ),
      isTrue,
    );

    // Finish upload -> server message arrives and optimistic copy clears.
    sendCompleter.complete();
    await sendFuture;
    expect(ctrl.currentMessages.where((m) => m.body == 'Still uploading…').length, 1);
    expect(
      ctrl.currentMessages.firstWhere((m) => m.body == 'Still uploading…').deliveryStatus,
      DeliveryStatus.sent,
    );

    // Repeat for a sticker file upload.
    final stickerCompleter = Completer<void>();
    fake.pendingFileSend = stickerCompleter.future;
    final stickerFuture = ctrl.sendFile(
      filePath: '/tmp/001_AgADw1EAAtjhKUg.webp',
      filename: '001_AgADw1EAAtjhKUg.webp',
      mimeType: 'image/webp',
    );
    expect(
      ctrl.currentMessages.any(
        (m) => m.mediaKind == 'sticker' && m.deliveryStatus == DeliveryStatus.sending,
      ),
      isTrue,
    );

    // Sync arrives while sticker is still uploading — sticker must NOT disappear.
    fake.emitRoomMessages(
      '!dm:example.org',
      ctrl.currentMessages.where((m) => !m.id.startsWith('local-')).toList(),
    );
    await Future<void>.delayed(Duration.zero);
    expect(
      ctrl.currentMessages.any(
        (m) => m.mediaKind == 'sticker' && m.deliveryStatus == DeliveryStatus.sending,
      ),
      isTrue,
    );

    stickerCompleter.complete();
    await stickerFuture;
    expect(
      ctrl.currentMessages.any((m) => m.id.startsWith('local-')),
      isFalse,
    );
    ctrl.dispose();
  });

  testWidgets('Switching to an uncached chat shows skeleton loading without flickering previous messages', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final fake = _ControlledMatrixService();
    final ctrl = AppController(
      matrixService: fake,
      secureStorage: InMemorySecureStorage(),
      storePathResolver: () async => '/tmp/brisk-test-skel',
    );
    await ctrl.login(
      homeserverUrl: 'https://example.org',
      username: 'me',
      password: 'pw',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
        home: Scaffold(
          body: AnimatedBuilder(
            animation: ctrl,
            builder: (_, _) => BriskApp(controller: ctrl),
          ),
        ),
      ),
    );
    await tester.pump();

    // Hold loadMessages for !dm:example.org in flight so we can observe the skeleton.
    final dmLoadCompleter = Completer<List<ChatMessage>>();
    fake.roomLoadOverrides['!dm:example.org'] = dmLoadCompleter.future;

    unawaited(ctrl.selectRoom('!dm:example.org'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(ctrl.isLoadingCurrentRoom, isTrue);
    expect(find.byKey(const ValueKey('timeline-skeleton-!dm:example.org')), findsOneWidget);
    expect(find.byKey(const ValueKey('timeline-list-!dm:example.org')), findsNothing);

    dmLoadCompleter.complete(const [
      ChatMessage(
        id: '\$dm-1',
        roomId: '!dm:example.org',
        senderId: '@sara:example.org',
        senderName: 'sara',
        body: 'Loaded cleanly!',
        timestampMs: 1735129000000,
        isOwn: false,
      ),
    ]);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(ctrl.isLoadingCurrentRoom, isFalse);
    expect(find.byKey(const ValueKey('timeline-skeleton-!dm:example.org')), findsNothing);
    expect(find.byKey(const ValueKey('timeline-list-!dm:example.org')), findsOneWidget);
    expect(find.text('Loaded cleanly!'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    ctrl.dispose();
  });

  testWidgets('AdminConsoleView renders parsed KPIs, charts, tables, and triggers bot actions', (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final sent = <String>[];
    final messages = <ChatMessage>[
      const ChatMessage(
        id: '\$b1',
        roomId: '!admin:example.org',
        senderId: '@conduit:example.org',
        senderName: 'conduit',
        body: 'Conduit 0.10.12',
        timestampMs: 1735130001000,
        isOwn: false,
        isNotice: true,
      ),
      const ChatMessage(
        id: '\$b2',
        roomId: '!admin:example.org',
        senderId: '@conduit:example.org',
        senderName: 'conduit',
        body: 'Uptime: 198d 4h 12m',
        timestampMs: 1735130002000,
        isOwn: false,
        isNotice: true,
      ),
      const ChatMessage(
        id: '\$b3',
        roomId: '!admin:example.org',
        senderId: '@conduit:example.org',
        senderName: 'conduit',
        body: 'jemalloc allocated: 142.5 MiB\nrocksdb_memtable: 18 MiB\nauth_chain_cache: 12 MiB',
        timestampMs: 1735130003000,
        isOwn: false,
        isNotice: true,
      ),
      const ChatMessage(
        id: '\$b4',
        roomId: '!admin:example.org',
        senderId: '@conduit:example.org',
        senderName: 'conduit',
        body: '- @kurosh:example.org\n- @zagros:example.org',
        timestampMs: 1735130004000,
        isOwn: false,
        isNotice: true,
      ),
      const ChatMessage(
        id: '\$b5',
        roomId: '!admin:example.org',
        senderId: '@conduit:example.org',
        senderName: 'conduit',
        body: '!room1:example.org | Members: 14 | Name: Lounge\n!room2:example.org | Members: 4 | Name: Ops',
        timestampMs: 1735130005000,
        isOwn: false,
        isNotice: true,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
        home: Scaffold(
          body: AdminConsoleView(
            serverName: 'example.org',
            messages: messages,
            strings: AppStrings(AppLanguage.en),
            animationsEnabled: false,
            onSendCommand: (cmd) async => sent.add(cmd),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('0.10.12'), findsOneWidget);
    expect(find.text('198d 4h 12m'), findsOneWidget);
    expect(find.text('Server Memory'), findsOneWidget);

    await tester.tap(find.text('Users'));
    await tester.pumpAndSettle();
    expect(find.text('@kurosh:example.org'), findsOneWidget);
    expect(find.text('@zagros:example.org'), findsOneWidget);

    await tester.tap(find.text('Rooms'));
    await tester.pumpAndSettle();
    expect(find.text('Lounge'), findsWidgets);

    await tester.tap(find.text('Federation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Commands'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Logs'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Overview'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('List Users'));
    await tester.pumpAndSettle();
    expect(sent, ['list-local-users']);
  });

  test('unfocused window suppresses markRead and notifies for active chat', () async {
    SharedPreferences.setMockInitialValues({});
    final matrix = _ControlledMatrixService();
    final notif = _FakeNotificationService();
    final controller = AppController(
      matrixService: matrix,
      secureStorage: InMemorySecureStorage(),
      notificationService: notif,
      appLockService: AppLockService(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
        canEvaluateBiometrics: () async => false,
      ),
      storePathResolver: () async => '/tmp/brisk-test-focus',
    );
    controller.soundEnabled = false;
    addTearDown(controller.dispose);
    await controller.initialize();
    await controller.login(
      homeserverUrl: 'https://example.org',
      username: 'kurosh',
      password: 'secret',
    );
    await controller.selectRoom('!dm:example.org');
    matrix.markReadCalls.clear();

    // Seed baseline unread counts.
    matrix.emitRooms([
      const RoomSummary(
        id: '!dm:example.org',
        displayName: 'Sara',
        lastMessage: 'hi',
        unreadCount: 0,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
      ),
    ]);
    await Future<void>.delayed(Duration.zero);

    // Lose window focus: incoming message in active chat must NOT mark read and MUST notify.
    controller.setWindowFocused(false);
    matrix.emitRoomMessages('!dm:example.org', [
      const ChatMessage(
        id: '\$new-1',
        roomId: '!dm:example.org',
        senderId: '@sara:example.org',
        senderName: 'Sara',
        body: 'ping while unfocused',
        timestampMs: 1735130300000,
        isOwn: false,
      ),
    ]);
    matrix.emitRooms([
      const RoomSummary(
        id: '!dm:example.org',
        displayName: 'Sara',
        lastMessage: 'ping while unfocused',
        unreadCount: 1,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
      ),
    ]);
    await Future<void>.delayed(Duration.zero);

    expect(matrix.markReadCalls, isEmpty);
    expect(notif.titles, ['Sara']);
    expect(notif.bodies, ['ping while unfocused']);

    // Regain focus: now the latest message is marked read once.
    controller.setWindowFocused(true);
    await Future<void>.delayed(Duration.zero);
    expect(matrix.markReadCalls, ['!dm:example.org:\$new-1']);

    // On Saved Messages, incoming message in background room (!dm:example.org) notifies & skips markRead.
    await controller.openSavedMessages();
    matrix.markReadCalls.clear();
    notif.titles.clear();
    notif.bodies.clear();
    matrix.emitRooms([
      const RoomSummary(
        id: '!dm:example.org',
        displayName: 'Sara',
        lastMessage: 'ping while in saved messages',
        unreadCount: 2,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
      ),
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(matrix.markReadCalls, isEmpty);
    expect(notif.bodies, ['ping while in saved messages']);
  });

  testWidgets('Saved Messages persists across Settings and left rail has no bookmark button',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = AppController(
      matrixService: FakeMatrixService(),
      secureStorage: InMemorySecureStorage(),
      storePathResolver: () async => '/tmp/brisk-test-saved-persist',
    );
    controller.setAnimationsEnabled(false);
    addTearDown(controller.dispose);
    await controller.login(
      homeserverUrl: 'https://example.org',
      username: 'kurosh',
      password: 'secret',
    );

    await tester.pumpWidget(BriskApp(controller: controller));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    // Left rail no longer has the Saved Messages bookmark icon (only the pinned chat-list row has one).
    expect(find.byIcon(Icons.bookmark_outline_rounded), findsNothing);
    expect(find.byTooltip('Saved Messages'), findsNothing);

    // Open Saved Messages from the pinned chat list row.
    await tester.tap(find.text('Saved Messages'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 250));
    expect(controller.showingSavedMessages, isTrue);
    expect(find.text('Saved Messages'), findsWidgets);

    // Navigate to Settings and return to Chats -> Saved Messages stays open.
    controller.setSidebarSection(AppSidebarSection.settings);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(controller.sidebarSection, AppSidebarSection.settings);
    expect(controller.showingSavedMessages, isTrue);

    controller.setSidebarSection(AppSidebarSection.chats);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(controller.showingSavedMessages, isTrue);
    expect(find.text('Saved Messages'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _FakeNotificationService extends NotificationService {
  final List<String> titles = [];
  final List<String> bodies = [];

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
    titles.add(title);
    bodies.add(body);
  }
}

class _ControlledMatrixService extends FakeMatrixService {
  Future<void>? pendingSend;
  Future<void>? pendingFileSend;
  final List<String> markReadCalls = [];
  final Map<String, Future<List<ChatMessage>>> roomLoadOverrides = {};

  void emitRoomMessages(String roomId, List<ChatMessage> msgs) {
    _msgs[roomId] = msgs;
    _msgCtrl.add(msgs);
  }

  void emitRooms(List<RoomSummary> rooms) {
    _roomsCtrl.add(rooms);
  }

  @override
  Future<void> markRead({required String roomId, required String eventId}) async {
    markReadCalls.add('$roomId:$eventId');
  }

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) {
    final override = roomLoadOverrides.remove(roomId);
    if (override != null) return override;
    return super.loadMessages(roomId, limit: limit);
  }

  @override
  Future<String> sendTextMessage({required String roomId, required String body}) async {
    if (pendingSend != null) {
      await pendingSend;
      pendingSend = null;
    }
    return super.sendTextMessage(roomId: roomId, body: body);
  }

  @override
  Future<String> sendFileAttachment({
    required String roomId,
    required String filePath,
    required String filename,
    required String mimeType,
    String? caption,
  }) async {
    if (pendingFileSend != null) {
      await pendingFileSend;
      pendingFileSend = null;
    }
    final list = List<ChatMessage>.from(_msgs[roomId] ?? const [])
      ..add(ChatMessage(
        id: '\$file-1',
        roomId: roomId,
        senderId: '@me:example.org',
        senderName: 'me',
        body: filename,
        timestampMs: 1735130200000,
        isOwn: true,
        mediaKind: 'image',
        mediaFilename: filename,
        mediaSourceJson: '{"url":"mxc://example.org/file1"}',
      ));
    _msgs[roomId] = list;
    _msgCtrl.add(list);
    return 'file-txn-1';
  }
}

import 'dart:async';
import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/info_panel.dart';
import 'package:brisk/ui/new_chat_dialog.dart';
import 'package:brisk/ui/widgets/peer_profile_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _GroupSpyMatrixService extends FakeMatrixService {
  final _roomsCtrl = StreamController<List<RoomSummary>>.broadcast();

  List<RoomSummary> rooms = [
    const RoomSummary(
      id: '!grp:example.org',
      displayName: 'Core Team',
      lastMessage: 'Welcome',
      unreadCount: 0,
      isDirect: false,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 3,
      topic: 'Initial topic',
    ),
  ];

  Map<String, List<RoomMember>> membersByRoom = {
    '!grp:example.org': const [
      RoomMember(
        userId: '@alice:example.org',
        displayName: 'Alice Admin',
        powerLevel: 100,
        role: 'Admin',
      ),
      RoomMember(
        userId: '@bob:example.org',
        displayName: 'Bob Member',
        powerLevel: 0,
        role: 'Member',
      ),
      RoomMember(
        userId: '@carol:example.org',
        displayName: 'Carol Mod',
        powerLevel: 50,
        role: 'Moderator',
      ),
    ],
  };

  RoomPermissions permissions = const RoomPermissions(
    ownPowerLevel: 100,
    canChangeName: true,
    canChangeTopic: true,
    canChangeAvatar: true,
    canInvite: true,
    canKick: true,
    canBan: true,
    canChangePowerLevels: true,
    canRedactOthers: true,
    canPin: true,
  );

  int getPermissionsCalls = 0;
  int loadRoomsCalls = 0;
  int loadMembersCalls = 0;

  String? lastRenamedRoomId;
  String? lastRenamedName;
  String? lastTopicRoomId;
  String? lastTopic;
  String? lastAvatarRoomId;
  Uint8List? lastAvatarBytes;
  String? lastAvatarMime;
  String? lastInvitedRoomId;
  String? lastInvitedUserId;
  String? lastKickedUserId;
  String? lastKickReason;
  String? lastBannedUserId;
  String? lastBanReason;
  String? lastRoleUserId;
  int? lastRolePowerLevel;

  String? lastCreatedGroupName;
  List<String>? lastCreatedGroupInvites;
  final List<String> searchedQueries = [];

  List<UserDirectoryEntry> directoryUsers = const [
    UserDirectoryEntry(
      userId: '@dave:example.org',
      displayName: 'Dave Designer',
    ),
    UserDirectoryEntry(
      userId: '@elena:example.org',
      displayName: 'Elena Engineer',
    ),
  ];

  Object? renameError;

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async =>
      SessionInfo(
        userId: '@$username:example.org',
        deviceId: 'DEV1',
        homeserverUrl: homeserverUrl,
        serverName: 'example.org',
        accessToken: 'tok_$username',
      );

  @override
  Future<void> restoreSession({
    required SessionInfo session,
    required String storePath,
    required String storePassphrase,
  }) async {}

  @override
  Future<List<RoomSummary>> loadRooms() async {
    loadRoomsCalls++;
    return List<RoomSummary>.of(rooms);
  }

  @override
  Future<List<RoomMember>> loadRoomMembers(String roomId) async {
    loadMembersCalls++;
    return List<RoomMember>.of(membersByRoom[roomId] ?? const []);
  }

  @override
  Future<RoomPermissions> getRoomPermissions(String roomId) async {
    getPermissionsCalls++;
    return permissions;
  }

  @override
  Future<void> setRoomName({
    required String roomId,
    required String name,
  }) async {
    if (renameError != null) throw renameError!;
    lastRenamedRoomId = roomId;
    lastRenamedName = name;
    rooms = [
      for (final r in rooms)
        if (r.id == roomId) r.copyWith(displayName: name) else r,
    ];
  }

  @override
  Future<void> setRoomTopic({
    required String roomId,
    required String topic,
  }) async {
    lastTopicRoomId = roomId;
    lastTopic = topic;
    rooms = [
      for (final r in rooms)
        if (r.id == roomId) r.copyWith(topic: topic) else r,
    ];
  }

  @override
  Future<void> setRoomAvatar({
    required String roomId,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    lastAvatarRoomId = roomId;
    lastAvatarBytes = bytes;
    lastAvatarMime = mimeType;
  }

  @override
  Future<void> inviteUserToRoom({
    required String roomId,
    required String userId,
  }) async {
    lastInvitedRoomId = roomId;
    lastInvitedUserId = userId;
  }

  @override
  Future<void> kickUserFromRoom({
    required String roomId,
    required String userId,
    String? reason,
  }) async {
    lastKickedUserId = userId;
    lastKickReason = reason;
    membersByRoom[roomId] = (membersByRoom[roomId] ?? const [])
        .where((m) => m.userId != userId)
        .toList();
  }

  @override
  Future<void> banUserFromRoom({
    required String roomId,
    required String userId,
    String? reason,
  }) async {
    lastBannedUserId = userId;
    lastBanReason = reason;
    membersByRoom[roomId] = (membersByRoom[roomId] ?? const [])
        .where((m) => m.userId != userId)
        .toList();
  }

  @override
  Future<void> setMemberPowerLevel({
    required String roomId,
    required String userId,
    required int powerLevel,
  }) async {
    lastRoleUserId = userId;
    lastRolePowerLevel = powerLevel;
    final roleLabel = powerLevel >= 100
        ? 'Admin'
        : (powerLevel >= 50 ? 'Moderator' : 'Member');
    membersByRoom[roomId] = [
      for (final m in membersByRoom[roomId] ?? const <RoomMember>[])
        if (m.userId == userId)
          RoomMember(
            userId: m.userId,
            displayName: m.displayName,
            powerLevel: powerLevel,
            role: roleLabel,
          )
        else
          m,
    ];
  }

  @override
  Future<String> getRoomInviteLink(String roomId) async =>
      'https://matrix.to/#/$roomId';

  @override
  Future<List<UserDirectoryEntry>> searchUsers(
    String query, {
    int limit = 12,
  }) async {
    searchedQueries.add(query);
    final q = query.toLowerCase();
    return directoryUsers
        .where(
          (u) =>
              u.userId.toLowerCase().contains(q) ||
              (u.displayName?.toLowerCase().contains(q) ?? false),
        )
        .take(limit)
        .toList();
  }

  @override
  Future<String> createGroup({
    required String name,
    String? topic,
    bool encrypted = true,
    List<String> inviteUsers = const [],
  }) async {
    lastCreatedGroupName = name;
    lastCreatedGroupInvites = List<String>.of(inviteUsers);
    return '!created:example.org';
  }
}

AppController _makeController(
  _GroupSpyMatrixService matrix, {
  InMemorySecureStorage? storage,
}) =>
    AppController(
      matrixService: matrix,
      secureStorage: storage ?? InMemorySecureStorage(),
      storePathResolver: () async =>
          '${Directory.systemTemp.path}/brisk_stage_c_groups_test',
      appLockService: AppLockService(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
        canEvaluateBiometrics: () async => false,
      ),
    );

Widget _wrap(Widget child, {TextDirection direction = TextDirection.ltr}) {
  return MaterialApp(
    theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
    home: Directionality(
      textDirection: direction,
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('AppController group management APIs', () {
    test(
      'caches loadRoomPermissions per room and clears cache on switchAccount and logout',
      () async {
        final storage = InMemorySecureStorage();
        const alice = SessionInfo(
          userId: '@alice:example.org',
          deviceId: 'D1',
          homeserverUrl: 'https://example.org',
          serverName: 'example.org',
          accessToken: 'tok_a',
        );
        const bob = SessionInfo(
          userId: '@bob:example.org',
          deviceId: 'D2',
          homeserverUrl: 'https://example.org',
          serverName: 'example.org',
          accessToken: 'tok_b',
        );
        await storage.saveSession(alice);
        await storage.saveSession(bob);
        await storage.setActiveAccount(alice.userId);

        final matrix = _GroupSpyMatrixService();
        final ctrl = _makeController(matrix, storage: storage);
        addTearDown(ctrl.dispose);

        await ctrl.initialize();
        final first = await ctrl.loadRoomPermissions('!grp:example.org');
        final second = await ctrl.loadRoomPermissions('!grp:example.org');
        expect(first.canKick, isTrue);
        expect(second.canKick, isTrue);
        expect(matrix.getPermissionsCalls, 1, reason: 'Result should be cached');

        await ctrl.switchAccount('@bob:example.org');
        expect(
          ctrl.roomPermissionsFor('!grp:example.org').ownPowerLevel,
          0,
          reason: 'Permissions cache must clear on account switch',
        );

        matrix.permissions = RoomPermissions.none;
        final bobPerms = await ctrl.loadRoomPermissions('!grp:example.org');
        expect(bobPerms.canKick, isFalse);
        expect(matrix.getPermissionsCalls, 2);

        await ctrl.logout();
        expect(ctrl.roomPermissionsFor('!grp:example.org').ownPowerLevel, 0);
      },
    );

    test(
      'controller update/invite/kick/ban/role/inviteLink invoke MatrixService and format errors cleanly',
      () async {
        final matrix = _GroupSpyMatrixService();
        final ctrl = _makeController(matrix);
        ctrl.animationsEnabled = false;
        addTearDown(ctrl.dispose);

        await ctrl.login(
          homeserverUrl: 'https://example.org',
          username: 'alice',
          password: 'pw',
        );
        expect(ctrl.selectedRoomId, '!grp:example.org');

        expect(await ctrl.updateRoomName('!grp:example.org', 'Brisk Core'), isTrue);
        expect(matrix.lastRenamedName, 'Brisk Core');
        expect(ctrl.selectedRoom?.displayName, 'Brisk Core');

        expect(
          await ctrl.updateRoomTopic('!grp:example.org', 'Release tracking'),
          isTrue,
        );
        expect(matrix.lastTopic, 'Release tracking');

        final avatarBytes = Uint8List.fromList([1, 2, 3, 4]);
        expect(
          await ctrl.updateRoomAvatar('!grp:example.org', avatarBytes, 'image/png'),
          isTrue,
        );
        expect(matrix.lastAvatarBytes, avatarBytes);
        expect(matrix.lastAvatarMime, 'image/png');

        expect(await ctrl.inviteUserToRoom('!grp:example.org', 'dave'), isTrue);
        expect(matrix.lastInvitedUserId, '@dave:example.org');

        expect(
          await ctrl.setMemberRole('!grp:example.org', '@bob:example.org', 50),
          isTrue,
        );
        expect(matrix.lastRoleUserId, '@bob:example.org');
        expect(matrix.lastRolePowerLevel, 50);

        expect(
          await ctrl.kickUserFromRoom(
            '!grp:example.org',
            '@bob:example.org',
            reason: 'off-topic',
          ),
          isTrue,
        );
        expect(matrix.lastKickedUserId, '@bob:example.org');
        expect(matrix.lastKickReason, 'off-topic');

        expect(
          await ctrl.banUserFromRoom(
            '!grp:example.org',
            '@carol:example.org',
            reason: 'spam',
          ),
          isTrue,
        );
        expect(matrix.lastBannedUserId, '@carol:example.org');
        expect(matrix.lastBanReason, 'spam');

        expect(
          await ctrl.getRoomInviteLink('!grp:example.org'),
          'https://matrix.to/#/!grp:example.org',
        );

        // Friendly error check on failure (never leaks AnyhowException or URL)
        matrix.renameError = AnyhowException(
          'M_FORBIDDEN: power level too low at https://internal.example.org/_matrix/client',
        );
        expect(await ctrl.updateRoomName('!grp:example.org', 'Blocked'), isFalse);
        expect(ctrl.sendError, isNotNull);
        expect(ctrl.sendError, isNot(contains('AnyhowException')));
        expect(ctrl.sendError, isNot(contains('https://')));
        expect(ctrl.sendError!.toLowerCase(), contains('permission'));
      },
    );
  });

  group('InfoPanel & PeerProfileView permission gating and actions', () {
    const groupRoom = RoomSummary(
      id: '!grp:example.org',
      displayName: 'Core Team',
      lastMessage: 'Hi',
      unreadCount: 0,
      isDirect: false,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 3,
      topic: 'Roadmap',
    );
    const members = [
      RoomMember(
        userId: '@alice:example.org',
        displayName: 'Alice Admin',
        powerLevel: 100,
        role: 'Admin',
      ),
      RoomMember(
        userId: '@bob:example.org',
        displayName: 'Bob Member',
        powerLevel: 0,
        role: 'Member',
      ),
      RoomMember(
        userId: '@carol:example.org',
        displayName: 'Carol Mod',
        powerLevel: 50,
        role: 'Moderator',
      ),
    ];

    testWidgets(
      'Admin sees Edit Name/Topic, Avatar, Invite, Copy Invite Link, and Member actions; PL 0 member does not',
      (tester) async {
        const adminPerms = RoomPermissions(
          ownPowerLevel: 100,
          canChangeName: true,
          canChangeTopic: true,
          canChangeAvatar: true,
          canInvite: true,
          canKick: true,
          canBan: true,
          canChangePowerLevels: true,
        );

        await tester.pumpWidget(
          _wrap(
            InfoPanel(
              room: groupRoom,
              members: members,
              messages: const [],
              isMuted: false,
              onToggleMute: () {},
              strings: const AppStrings(AppLanguage.en),
              onClose: () {},
              roomPermissions: adminPerms,
              currentUserId: '@alice:example.org',
              onUpdateRoomName: (_) async => true,
              onUpdateRoomTopic: (_) async => true,
              onUpdateRoomAvatar: (_, _) async => true,
              onGetInviteLink: () async => 'https://matrix.to/#/!grp:example.org',
              onInviteUser: (_) async => true,
              onKickMember: (_, {reason}) async => true,
              onBanMember: (_, {reason}) async => true,
              onSetMemberRole: (_, _) async => true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byKey(const ValueKey<String>('group-edit-name-btn')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('group-edit-topic-btn')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('group-change-avatar-btn')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('group-invite-member-btn')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('group-copy-invite-link-btn')), findsOneWidget);
        // Outranks Bob (0) and Carol (50), never self (Alice)
        expect(find.byKey(const ValueKey<String>('member-actions-@alice:example.org')), findsNothing);
        expect(find.byKey(const ValueKey<String>('member-actions-@bob:example.org')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('member-actions-@carol:example.org')), findsOneWidget);

        // Now render as regular PL 0 member -> NO admin controls or dead overflow menus!
        await tester.pumpWidget(
          _wrap(
            InfoPanel(
              room: groupRoom,
              members: members,
              messages: const [],
              isMuted: false,
              onToggleMute: () {},
              strings: const AppStrings(AppLanguage.en),
              onClose: () {},
              roomPermissions: RoomPermissions.none,
              currentUserId: '@bob:example.org',
              onUpdateRoomName: (_) async => true,
              onUpdateRoomTopic: (_) async => true,
              onUpdateRoomAvatar: (_, _) async => true,
              onGetInviteLink: () async => 'https://matrix.to/#/!grp:example.org',
              onInviteUser: (_) async => true,
              onKickMember: (_, {reason}) async => true,
              onBanMember: (_, {reason}) async => true,
              onSetMemberRole: (_, _) async => true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey<String>('group-edit-name-btn')), findsNothing);
        expect(find.byKey(const ValueKey<String>('group-edit-topic-btn')), findsNothing);
        expect(find.byKey(const ValueKey<String>('group-change-avatar-btn')), findsNothing);
        expect(find.byKey(const ValueKey<String>('group-invite-member-btn')), findsNothing);
        expect(find.byKey(const ValueKey<String>('member-actions-@alice:example.org')), findsNothing);
        expect(find.byKey(const ValueKey<String>('member-actions-@bob:example.org')), findsNothing);
        expect(find.byKey(const ValueKey<String>('member-actions-@carol:example.org')), findsNothing);
        // Copy invite link remains available for group members
        expect(find.byKey(const ValueKey<String>('group-copy-invite-link-btn')), findsOneWidget);
      },
    );

    testWidgets(
      'PeerProfileView end-to-end rename, topic, invite, copy link, role, kick, and ban invoke MatrixService',
      (tester) async {
        String? clipboardText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<Object?, Object?>;
            clipboardText = args['text'] as String?;
          }
          return null;
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final matrix = _GroupSpyMatrixService();
        final ctrl = _makeController(matrix);
        ctrl.animationsEnabled = false;
        addTearDown(ctrl.dispose);

        await ctrl.login(
          homeserverUrl: 'https://example.org',
          username: 'alice',
          password: 'pw',
        );
        expect(ctrl.selectedRoomId, '!grp:example.org');

        await tester.pumpWidget(
          _wrap(
            ListenableBuilder(
              listenable: ctrl,
              builder: (_, _) {
                final room = ctrl.selectedRoom ?? groupRoom;
                return PeerProfileView(
                  room: room,
                  members: ctrl.currentMembers,
                  messages: const [],
                  isMuted: false,
                  strings: const AppStrings(AppLanguage.en),
                  onBack: () {},
                  onToggleMute: () {},
                  roomPermissions: ctrl.roomPermissionsFor(room.id),
                  onLoadRoomPermissions: () => ctrl.loadRoomPermissions(room.id),
                  currentUserId: ctrl.session?.userId,
                  serverName: ctrl.session?.serverName,
                  onUpdateRoomName: (n) => ctrl.updateRoomName(room.id, n),
                  onUpdateRoomTopic: (t) => ctrl.updateRoomTopic(room.id, t),
                  onUpdateRoomAvatar: (b, m) =>
                      ctrl.updateRoomAvatar(room.id, b, m),
                  onGetInviteLink: () => ctrl.getRoomInviteLink(room.id),
                  onInviteUser: (u) => ctrl.inviteUserToRoom(room.id, u),
                  onSearchUsers: ctrl.searchUsersForInvite,
                  onKickMember: (u, {reason}) =>
                      ctrl.kickUserFromRoom(room.id, u, reason: reason),
                  onBanMember: (u, {reason}) =>
                      ctrl.banUserFromRoom(room.id, u, reason: reason),
                  onSetMemberRole: (u, pl) =>
                      ctrl.setMemberRole(room.id, u, pl),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Copy Invite Link
        await tester.tap(find.byKey(const ValueKey<String>('group-copy-invite-link-btn')));
        await tester.pumpAndSettle();
        expect(clipboardText, 'https://matrix.to/#/!grp:example.org');

        // 2. Edit Group Name
        await tester.tap(find.byKey(const ValueKey<String>('group-edit-name-btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey<String>('group-edit-text-field')),
          'Design Guild',
        );
        await tester.tap(find.byKey(const ValueKey<String>('group-edit-save-btn')));
        await tester.pumpAndSettle();
        expect(matrix.lastRenamedName, 'Design Guild');

        // 3. Edit Group Topic
        await tester.tap(find.byKey(const ValueKey<String>('group-edit-topic-btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey<String>('group-edit-text-field')),
          'Weekly reviews',
        );
        await tester.tap(find.byKey(const ValueKey<String>('group-edit-save-btn')));
        await tester.pumpAndSettle();
        expect(matrix.lastTopic, 'Weekly reviews');

        // 4. Invite Member via directory lookup
        await tester.tap(find.byKey(const ValueKey<String>('group-invite-member-btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey<String>('invite-member-search-field')),
          'dave',
        );
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('invite-result-@dave:example.org')),
        );
        await tester.pumpAndSettle();
        expect(matrix.lastInvitedUserId, '@dave:example.org');

        // 5. Set Role on Bob -> Moderator (50)
        final bobMenu = find.byKey(const ValueKey<String>('member-actions-@bob:example.org'));
        await tester.ensureVisible(bobMenu);
        await tester.tap(bobMenu);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Set role: Moderator'));
        await tester.pumpAndSettle();
        expect(matrix.lastRoleUserId, '@bob:example.org');
        expect(matrix.lastRolePowerLevel, 50);

        // 6. Kick Bob with confirmation dialog
        await tester.ensureVisible(bobMenu);
        await tester.tap(bobMenu);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Kick'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey<String>('moderation-reason-field')),
          'Inactive',
        );
        await tester.tap(find.byKey(const ValueKey<String>('confirm-kick-btn')));
        await tester.pumpAndSettle();
        expect(matrix.lastKickedUserId, '@bob:example.org');
        expect(matrix.lastKickReason, 'Inactive');

        // 7. Ban Carol with confirmation dialog
        final carolMenu =
            find.byKey(const ValueKey<String>('member-actions-@carol:example.org'));
        await tester.ensureVisible(carolMenu);
        await tester.tap(carolMenu);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ban'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey<String>('confirm-ban-btn')));
        await tester.pumpAndSettle();
        expect(matrix.lastBannedUserId, '@carol:example.org');
      },
    );
  });

  group('NewChatDialog searchable member picker', () {
    testWidgets(
      'searches directory via controller.searchUsersDirectory, adds chips, and creates group with selected users',
      (tester) async {
        final matrix = _GroupSpyMatrixService();
        final ctrl = _makeController(matrix);
        ctrl.animationsEnabled = false;
        addTearDown(ctrl.dispose);

        await ctrl.login(
          homeserverUrl: 'https://example.org',
          username: 'alice',
          password: 'pw',
        );

        await tester.pumpWidget(
          _wrap(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showNewChatDialog(context, ctrl),
                child: const Text('Open New Chat'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open New Chat'));
        await tester.pumpAndSettle();

        // Switch to Group tab
        await tester.tap(find.text('Group'));
        await tester.pumpAndSettle();

        // Enter group name
        final groupNameField = find.byType(TextField).first;
        await tester.enterText(groupNameField, 'Product Squad');

        // Search for Dave in searchable member picker
        final memberSearch =
            find.byKey(const ValueKey<String>('group-member-search-field'));
        await tester.enterText(memberSearch, 'da');
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        expect(matrix.searchedQueries, contains('da'));
        expect(
          find.byKey(const ValueKey<String>('group-picker-user-@dave:example.org')),
          findsOneWidget,
        );

        // Select Dave -> appears as selected chip
        await tester.tap(
          find.byKey(const ValueKey<String>('group-picker-user-@dave:example.org')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('selected-member-@dave:example.org')),
          findsOneWidget,
        );

        // Search for Elena and add her too
        await tester.enterText(memberSearch, 'el');
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('group-picker-user-@elena:example.org')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('selected-member-@elena:example.org')),
          findsOneWidget,
        );

        // Submit Create Group
        await tester.tap(find.text('Create'));
        await tester.pumpAndSettle();

        expect(matrix.lastCreatedGroupName, 'Product Squad');
        expect(
          matrix.lastCreatedGroupInvites,
          orderedEquals(['@dave:example.org', '@elena:example.org']),
        );
      },
    );
  });
}

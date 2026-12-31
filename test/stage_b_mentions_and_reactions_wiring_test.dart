import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:brisk/ui/timeline_pane.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _NoopLock extends AppLockService {
  @override
  Future<void> initialize() async {}

  @override
  bool get isLocked => false;

  @override
  bool get isEnabled => false;
}

class _StageBMentionReactionMatrix extends FakeMatrixService {
  _StageBMentionReactionMatrix({
    required this.roomsFixture,
    required this.messagesByRoom,
    required this.membersFixture,
  });

  final List<RoomSummary> roomsFixture;
  final Map<String, List<ChatMessage>> messagesByRoom;
  final List<RoomMember> membersFixture;
  final List<String> sentBodies = [];

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async {
    return const SessionInfo(
      userId: '@me:example.org',
      deviceId: 'DEV1',
      homeserverUrl: 'https://example.org',
      serverName: 'example.org',
      accessToken: 'tok',
    );
  }

  @override
  Future<List<RoomSummary>> loadRooms() async => List.from(roomsFixture);

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      List.from(messagesByRoom[roomId] ?? const <ChatMessage>[]);

  @override
  Future<List<RoomMember>> loadRoomMembers(String roomId) async =>
      List.from(membersFixture);

  @override
  Future<String> sendTextMessage({
    required String roomId,
    required String body,
  }) async {
    sentBodies.add(body);
    return '\$sent_${sentBodies.length}';
  }
}

const _sampleMembers = <RoomMember>[
  RoomMember(
    userId: '@me:example.org',
    displayName: 'Current User',
    powerLevel: 100,
    role: 'admin',
  ),
  RoomMember(
    userId: '@sara:example.org',
    displayName: 'Sara Ahmadi',
    powerLevel: 50,
    role: 'moderator',
  ),
  RoomMember(
    userId: '@ali:example.org',
    displayName: 'Ali Rezaei',
    powerLevel: 0,
    role: 'member',
  ),
];

Future<({AppController ctrl, _StageBMentionReactionMatrix matrix})>
    _makeController(
  WidgetTester tester, {
  required List<RoomSummary> rooms,
  required Map<String, List<ChatMessage>> messagesByRoom,
  required String selectRoomId,
  AppLanguage language = AppLanguage.en,
}) async {
  final dir = Directory.systemTemp.createTempSync('brisk_stage_b_mention_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  final matrix = _StageBMentionReactionMatrix(
    roomsFixture: rooms,
    messagesByRoom: messagesByRoom,
    membersFixture: _sampleMembers,
  );
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    appLockService: _NoopLock(),
    storePathResolver: () async => dir.path,
  );
  ctrl.animationsEnabled = false;
  ctrl.language = language;
  ctrl.isWindowFocused = true;
  await tester.runAsync(() async {
    await ctrl.login(
      homeserverUrl: 'https://example.org',
      username: 'me',
      password: 'pw',
    );
    await ctrl.selectRoom(selectRoomId);
  });
  addTearDown(ctrl.dispose);
  return (ctrl: ctrl, matrix: matrix);
}

Widget _wrapDesktop(AppController ctrl) {
  return MaterialApp(
    theme: BriskTheme.build(
      Brightness.dark,
      BriskAccent.azure,
      preset: BriskThemePreset.nightBlue,
    ),
    home: ListenableBuilder(
      listenable: ctrl,
      builder: (_, _) => Directionality(
        textDirection: ctrl.strings.direction,
        child: Scaffold(body: TimelinePane(controller: ctrl)),
      ),
    ),
  );
}

Widget _wrapMobile(AppController ctrl) {
  return MaterialApp(
    theme: BriskTheme.build(
      Brightness.dark,
      BriskAccent.azure,
      preset: BriskThemePreset.nightBlue,
    ),
    home: MobileTimelineView(
      controller: ctrl,
      onBack: () {},
      onOpenProfile: () {},
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
  });

  testWidgets(
    'Desktop composer: typing @sa shows Sara Ahmadi, Enter picks mention without sending, Escape dismisses without cancelling reply',
    (tester) async {
      tester.view.physicalSize = const Size(960, 680);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!deskmention:example.org';
      const ownMsg = ChatMessage(
        id: r'$own_1',
        roomId: roomId,
        senderId: '@me:example.org',
        senderName: 'Current User',
        body: 'Previous message',
        timestampMs: 1700000000000,
        isOwn: true,
      );
      const room = RoomSummary(
        id: roomId,
        displayName: 'Team Chat',
        lastMessage: 'Previous message',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 3,
      );

      final env = await _makeController(
        tester,
        rooms: [room],
        messagesByRoom: {roomId: [ownMsg]},
        selectRoomId: roomId,
      );

      await tester.pumpWidget(_wrapDesktop(env.ctrl));
      await tester.pumpAndSettle();

      final composerFinder = find.byType(TextField).last;
      await tester.tap(composerFinder);
      await tester.enterText(composerFinder, 'Hello @sa');
      await tester.pumpAndSettle();

      // Mention card appears with Sara Ahmadi.
      expect(
        find.byKey(const ValueKey('mention-suggestions-card')),
        findsOneWidget,
      );
      expect(find.text('Sara Ahmadi'), findsOneWidget);

      // Press Enter -> inserts `@sara ` and does NOT send prematurely.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      final composerWidget = tester.widget<TextField>(composerFinder);
      expect(composerWidget.controller?.text, 'Hello @sara ');
      expect(env.matrix.sentBodies, isEmpty);
      expect(
        find.byKey(const ValueKey('mention-suggestions-card')),
        findsNothing,
      );

      // Start replying, open mention popup, press ArrowUp + Escape -> does NOT start edit or cancel reply.
      env.ctrl.startReply(ownMsg);
      await tester.pumpAndSettle();
      await tester.enterText(composerFinder, 'Hello @sara @');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mention-suggestions-card')),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(env.ctrl.editingMessage, isNull);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mention-suggestions-card')),
        findsNothing,
      );
      expect(env.ctrl.replyingTo?.id, r'$own_1');
    },
  );

  testWidgets(
    'Mobile composer: typing @sa displays Sara Ahmadi and tapping inserts @sara ',
    (tester) async {
      tester.view.physicalSize = const Size(412, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!mobmention:example.org';
      const msg = ChatMessage(
        id: r'$m1',
        roomId: roomId,
        senderId: '@sara:example.org',
        senderName: 'Sara Ahmadi',
        body: 'Hello team',
        timestampMs: 1700000000000,
        isOwn: false,
      );
      const room = RoomSummary(
        id: roomId,
        displayName: 'Mobile Team',
        lastMessage: 'Hello team',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 3,
      );

      final env = await _makeController(
        tester,
        rooms: [room],
        messagesByRoom: {roomId: [msg]},
        selectRoomId: roomId,
      );

      await tester.pumpWidget(_wrapMobile(env.ctrl));
      await tester.pumpAndSettle();

      final composerFinder = find.byType(TextField).last;
      await tester.tap(composerFinder);
      await tester.enterText(composerFinder, 'Ping @sa');
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('mention-suggestions-card')),
        findsOneWidget,
      );
      final saraOption = find.byKey(
        const ValueKey('mention-option-@sara:example.org'),
      );
      expect(saraOption, findsOneWidget);

      await tester.tap(saraOption);
      await tester.pumpAndSettle();

      final composerWidget = tester.widget<TextField>(composerFinder);
      expect(composerWidget.controller?.text, 'Ping @sara ');
      expect(
        find.byKey(const ValueKey('mention-suggestions-card')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Desktop reaction pill inspection opens who-reacted breakdown showing member names',
    (tester) async {
      tester.view.physicalSize = const Size(960, 680);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!reactroom:example.org';
      const msg = ChatMessage(
        id: r'$r1',
        roomId: roomId,
        senderId: '@ali:example.org',
        senderName: 'Ali Rezaei',
        body: 'Launch is live!',
        timestampMs: 1700000000000,
        isOwn: false,
        reactions: [
          ReactionCount(
            key: '🔥',
            count: 2,
            reactedByMe: true,
            senders: ['@me:example.org', '@sara:example.org'],
          ),
        ],
      );
      const room = RoomSummary(
        id: roomId,
        displayName: 'Releases',
        lastMessage: 'Launch is live!',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 3,
      );

      final desktopEnv = await _makeController(
        tester,
        rooms: [room],
        messagesByRoom: {roomId: [msg]},
        selectRoomId: roomId,
      );

      await tester.pumpWidget(_wrapDesktop(desktopEnv.ctrl));
      await tester.pumpAndSettle();

      final desktopPill = find.text('2');
      expect(desktopPill, findsOneWidget);
      await tester.tapAt(
        tester.getCenter(desktopPill),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('reaction-details-popover')),
        findsOneWidget,
      );
      expect(find.text('Sara Ahmadi'), findsOneWidget);
      expect(find.text('(You)'), findsOneWidget);
    },
  );

  testWidgets(
    'Mobile reaction pill long-press opens who-reacted breakdown showing member names',
    (tester) async {
      tester.view.physicalSize = const Size(412, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!mobreactroom:example.org';
      const msg = ChatMessage(
        id: r'$r1',
        roomId: roomId,
        senderId: '@ali:example.org',
        senderName: 'Ali Rezaei',
        body: 'Launch is live!',
        timestampMs: 1700000000000,
        isOwn: false,
        reactions: [
          ReactionCount(
            key: '🔥',
            count: 2,
            reactedByMe: true,
            senders: ['@me:example.org', '@sara:example.org'],
          ),
        ],
      );
      const room = RoomSummary(
        id: roomId,
        displayName: 'Releases',
        lastMessage: 'Launch is live!',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 3,
      );

      final mobileEnv = await _makeController(
        tester,
        rooms: [room],
        messagesByRoom: {roomId: [msg]},
        selectRoomId: roomId,
      );

      await tester.pumpWidget(_wrapMobile(mobileEnv.ctrl));
      await tester.pumpAndSettle();

      final mobilePill = find.byKey(
        const ValueKey(r'mobile-reaction-pill-$r1-🔥'),
      );
      expect(mobilePill, findsOneWidget);
      await tester.longPress(mobilePill);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('reaction-details-popover')),
        findsOneWidget,
      );
      expect(find.text('Sara Ahmadi'), findsOneWidget);
      expect(find.text('(You)'), findsOneWidget);
    },
  );
}

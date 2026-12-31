import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/message_bubble.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:brisk/ui/timeline_pane.dart';
import 'package:brisk/ui/widgets/motion.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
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

class _StageBJumpFakeMatrix extends FakeMatrixService {
  _StageBJumpFakeMatrix({
    required this.roomsFixture,
    required this.messagesByRoom,
    this.remoteEvents = const {},
  });

  final List<RoomSummary> roomsFixture;
  final Map<String, List<ChatMessage>> messagesByRoom;
  final Map<String, ChatMessage> remoteEvents;

  int fetchRoomEventCalls = 0;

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
  Future<List<RoomMember>> loadRoomMembers(String roomId) async => const [
        RoomMember(
          userId: '@me:example.org',
          displayName: 'Me',
          powerLevel: 50,
          role: 'moderator',
        ),
        RoomMember(
          userId: '@alice:example.org',
          displayName: 'Alice',
          powerLevel: 0,
          role: 'member',
        ),
      ];

  @override
  Future<ChatMessage?> fetchRoomEvent(String roomId, String eventId) async {
    fetchRoomEventCalls++;
    return remoteEvents[eventId];
  }
}

Future<({AppController ctrl, _StageBJumpFakeMatrix matrix})> _makeController(
  WidgetTester tester, {
  required List<RoomSummary> rooms,
  required Map<String, List<ChatMessage>> messagesByRoom,
  required String selectRoomId,
  Map<String, ChatMessage> remoteEvents = const {},
  AppLanguage language = AppLanguage.en,
}) async {
  final dir = Directory.systemTemp.createTempSync('brisk_stage_b_jump_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  final matrix = _StageBJumpFakeMatrix(
    roomsFixture: rooms,
    messagesByRoom: messagesByRoom,
    remoteEvents: remoteEvents,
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

List<ChatMessage> _buildLongReplyConversation(String roomId, {int count = 65}) {
  final baseTs = DateTime(2025, 1, 1, 12, 0).millisecondsSinceEpoch;
  final msgs = <ChatMessage>[];
  for (var i = 0; i < count; i++) {
    final isLast = i == count - 1;
    msgs.add(
      ChatMessage(
        id: '\$ev_$i',
        roomId: roomId,
        senderId: i.isEven ? '@alice:example.org' : '@me:example.org',
        senderName: i.isEven ? 'Alice' : 'Me',
        body: i == 2
            ? 'TARGET_OFFSCREEN_PARENT_MESSAGE'
            : (isLast
                ? 'Replying to the old parent'
                : 'Filler timeline message #$i with enough content'),
        timestampMs: baseTs + i * 60 * 1000,
        isOwn: i.isOdd,
        replyToEventId: isLast ? r'$ev_2' : null,
      ),
    );
  }
  return msgs;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
  });

  testWidgets(
    'Desktop: tapping reply quote jumps to an off-screen parent 60+ messages away and highlights it',
    (tester) async {
      tester.view.physicalSize = const Size(960, 620);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!deskjump:example.org';
      final msgs = _buildLongReplyConversation(roomId, count: 65);
      final room = const RoomSummary(
        id: roomId,
        displayName: 'Jump Room',
        lastMessage: 'Replying to the old parent',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
      );

      final env = await _makeController(
        tester,
        rooms: [room],
        messagesByRoom: {roomId: msgs},
        selectRoomId: roomId,
      );

      await tester.pumpWidget(_wrapDesktop(env.ctrl));
      await tester.pumpAndSettle();

      // Confirm parent row ($ev_2) is initially off-screen and not mounted.
      expect(find.byKey(const ValueKey(r'msg-row-$ev_2')), findsNothing);

      // Tap the reply quote card on the newest message ($ev_64).
      final quoteFinder = find.byKey(const ValueKey(r'reply-quote-$ev_64'));
      expect(quoteFinder, findsOneWidget);
      await tester.tap(quoteFinder);
      // Allow outer double-tap recognizer timeout to resolve single-tap on quote.
      await tester.pump(const Duration(milliseconds: 350));

      // Let async index jump refinement frames settle, without advancing past the 650ms highlight timer.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 25));
      }

      // Target parent row is now mounted and visible, with highlighted == true.
      final targetRow = find.byKey(const ValueKey(r'msg-row-$ev_2'));
      expect(targetRow, findsOneWidget);
      final targetBubble = tester.widget<MessageBubble>(
        find.descendant(of: targetRow, matching: find.byType(MessageBubble)),
      );
      expect(targetBubble.highlighted, isTrue);

      // Drain highlight timer so no pending timers remain.
      await tester.pump(const Duration(milliseconds: 800));
    },
  );

  testWidgets(
    'Mobile: tapping reply quote jumps to an off-screen parent 60+ messages away and highlights it',
    (tester) async {
      tester.view.physicalSize = const Size(412, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!mobjump:example.org';
      final msgs = _buildLongReplyConversation(roomId, count: 65);
      final room = const RoomSummary(
        id: roomId,
        displayName: 'Mobile Jump Room',
        lastMessage: 'Replying to the old parent',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
      );

      final env = await _makeController(
        tester,
        rooms: [room],
        messagesByRoom: {roomId: msgs},
        selectRoomId: roomId,
      );

      await tester.pumpWidget(_wrapMobile(env.ctrl));
      await tester.pumpAndSettle();

      // Confirm parent message is initially off-screen.
      expect(find.text('TARGET_OFFSCREEN_PARENT_MESSAGE'), findsOneWidget);
      // The one match right now is inside the reply quote preview on $ev_64.
      // Confirm the parent's BriskJumpHighlight is not yet built.
      final initialHighlights = tester
          .widgetList<BriskJumpHighlight>(find.byType(BriskJumpHighlight))
          .where((h) => h.highlighted)
          .toList();
      expect(initialHighlights, isEmpty);

      final quoteFinder =
          find.byKey(const ValueKey(r'mobile-reply-quote-$ev_64'));
      expect(quoteFinder, findsOneWidget);
      await tester.tap(quoteFinder);

      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 25));
      }

      // After jumping, the parent bubble itself is rendered and highlighted.
      final highlightedWidgets = tester
          .widgetList<BriskJumpHighlight>(find.byType(BriskJumpHighlight))
          .where((h) => h.highlighted)
          .toList();
      expect(highlightedWidgets, isNotEmpty);
      expect(find.text('TARGET_OFFSCREEN_PARENT_MESSAGE'), findsWidgets);

      await tester.pump(const Duration(milliseconds: 800));
    },
  );

  testWidgets(
    'Desktop & Mobile pinned banners fetch unloaded pinned event via ensureEventLoaded and show real text',
    (tester) async {
      tester.view.physicalSize = const Size(960, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!unloadedpin:example.org';
      const ancientPin = ChatMessage(
        id: r'$ancient_pin',
        roomId: roomId,
        senderId: '@alice:example.org',
        senderName: 'Alice',
        body: 'Fetched ancient pinned announcement',
        timestampMs: 1700000000000,
        isOwn: false,
      );
      final recentMsg = ChatMessage(
        id: r'$recent_1',
        roomId: roomId,
        senderId: '@alice:example.org',
        senderName: 'Alice',
        body: 'Recent message',
        timestampMs: 1700100000000,
        isOwn: false,
      );
      const room = RoomSummary(
        id: roomId,
        displayName: 'Pinned Room',
        lastMessage: 'Recent message',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        pinnedEventIds: [r'$ancient_pin'],
      );

      // Desktop verification
      final desktopEnv = await _makeController(
        tester,
        rooms: [room],
        messagesByRoom: {roomId: [recentMsg]},
        remoteEvents: {r'$ancient_pin': ancientPin},
        selectRoomId: roomId,
      );

      await tester.pumpWidget(_wrapDesktop(desktopEnv.ctrl));
      await tester.pumpAndSettle();

      expect(desktopEnv.matrix.fetchRoomEventCalls, 1);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('pinned-banner-$roomId')),
          matching: find.text('Fetched ancient pinned announcement'),
        ),
        findsOneWidget,
      );

      // Mobile verification
      tester.view.physicalSize = const Size(412, 740);
      final mobileEnv = await _makeController(
        tester,
        rooms: [room],
        messagesByRoom: {roomId: [recentMsg]},
        remoteEvents: {r'$ancient_pin': ancientPin},
        selectRoomId: roomId,
      );

      await tester.pumpWidget(_wrapMobile(mobileEnv.ctrl));
      await tester.pumpAndSettle();

      expect(mobileEnv.matrix.fetchRoomEventCalls, 1);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('mobile-pinned-strip')),
          matching: find.text('Fetched ancient pinned announcement'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Desktop moderator with canRedactOthers sees Delete in right-click menu on another user message',
    (tester) async {
      tester.view.physicalSize = const Size(960, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!modroom:example.org';
      const otherMsg = ChatMessage(
        id: r'$other_1',
        roomId: roomId,
        senderId: '@alice:example.org',
        senderName: 'Alice',
        body: 'Message from another member',
        timestampMs: 1700000000000,
        isOwn: false,
      );
      const room = RoomSummary(
        id: roomId,
        displayName: 'Moderated Group',
        lastMessage: 'Message from another member',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 3,
        canRedactOthers: true,
      );

      final env = await _makeController(
        tester,
        rooms: [room],
        messagesByRoom: {roomId: [otherMsg]},
        selectRoomId: roomId,
      );

      await tester.pumpWidget(_wrapDesktop(env.ctrl));
      await tester.pumpAndSettle();

      final bubbleFinder = find.byType(MessageBubble);
      expect(bubbleFinder, findsOneWidget);
      final bubbleRect = tester.getRect(bubbleFinder);
      final rightClickPos = Offset(
        bubbleRect.left + 8,
        bubbleRect.top + bubbleRect.height / 2,
      );
      final gesture = await tester.startGesture(
        rightClickPos,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.up();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('desktop-message-context-menu')),
        findsOneWidget,
      );
      expect(find.text('Delete'), findsOneWidget);
    },
  );

  testWidgets(
    'Desktop partial quote action inserts > <snippet> into composer and sets replyingTo without wiping existing reply state',
    (tester) async {
      tester.view.physicalSize = const Size(960, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!quoteroom:example.org';
      const msg1 = ChatMessage(
        id: r'$q1',
        roomId: roomId,
        senderId: '@alice:example.org',
        senderName: 'Alice',
        body: 'First important sentence to quote partially',
        timestampMs: 1700000000000,
        isOwn: false,
      );
      const msg2 = ChatMessage(
        id: r'$q2',
        roomId: roomId,
        senderId: '@alice:example.org',
        senderName: 'Alice',
        body: 'Second message snippet here',
        timestampMs: 1700000060000,
        isOwn: false,
      );
      const room = RoomSummary(
        id: roomId,
        displayName: 'Quote Room',
        lastMessage: 'Second message snippet here',
        unreadCount: 0,
        isDirect: true,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
      );

      final env = await _makeController(
        tester,
        rooms: [room],
        messagesByRoom: {roomId: [msg1, msg2]},
        selectRoomId: roomId,
      );

      await tester.pumpWidget(_wrapDesktop(env.ctrl));
      await tester.pumpAndSettle();

      // Find the first message's SelectableText and trigger its selection + context menu.
      final firstRow = find.byKey(const ValueKey(r'msg-row-$q1'));
      final selectableFinder = find.descendant(
        of: firstRow,
        matching: find.byType(SelectableText),
      );
      expect(selectableFinder, findsOneWidget);

      final editableFinder = find.descendant(
        of: selectableFinder,
        matching: find.byType(EditableText),
      );
      final editableState = tester.state<EditableTextState>(editableFinder);
      editableState.userUpdateTextEditingValue(
        editableState.textEditingValue.copyWith(
          selection: const TextSelection(baseOffset: 6, extentOffset: 24),
        ),
        SelectionChangedCause.drag,
      );
      editableState.showToolbar();
      await tester.pumpAndSettle();

      // Context menu offers "Quote".
      final quoteBtn = find.text('Quote');
      expect(quoteBtn, findsOneWidget);
      await tester.tap(quoteBtn);
      await tester.pumpAndSettle();

      // Sets replyingTo to msg1 and inserts `> important sentence\n` into composer.
      expect(env.ctrl.replyingTo?.id, r'$q1');
      final composerField = tester.widget<TextField>(find.byType(TextField).last);
      expect(composerField.controller?.text, '> important sentence\n');

      // Quoting a second snippet while already replying keeps existing replyingTo ($q1) and appends the new quote.
      final secondRow = find.byKey(const ValueKey(r'msg-row-$q2'));
      final secondBubble = tester.widget<MessageBubble>(
        find.descendant(of: secondRow, matching: find.byType(MessageBubble)),
      );
      secondBubble.onQuoteSelection?.call(msg2, 'snippet here');
      await tester.pumpAndSettle();

      expect(env.ctrl.replyingTo?.id, r'$q1');
      expect(
        composerField.controller?.text,
        '> important sentence\n> snippet here\n',
      );
    },
  );
}

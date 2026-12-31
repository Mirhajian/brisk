import 'dart:async';
import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/call_history_store.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/design/design_system.dart';
import 'package:brisk/ui/message_bubble.dart';
import 'package:brisk/ui/timeline_pane.dart';
import 'package:brisk/ui/widgets/brisk_icons.dart';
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

class _FeaturesMatrixService extends FakeMatrixService {
  _FeaturesMatrixService({
    required this.roomsFixture,
    required this.messagesByRoom,
  });

  List<RoomSummary> roomsFixture;
  final Map<String, List<ChatMessage>> messagesByRoom;

  final List<({String roomId, String eventId})> markReadCalls = [];
  final List<({String roomId, String eventId})> markReadUpToCalls = [];
  final List<({String roomId, String eventId})> pinCalls = [];
  final List<({String roomId, String eventId})> unpinCalls = [];

  final _roomsCtrl = StreamController<List<RoomSummary>>.broadcast();
  final _msgCtrls = <String, StreamController<List<ChatMessage>>>{};

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) =>
      (_msgCtrls[roomId] ??= StreamController<List<ChatMessage>>.broadcast())
          .stream;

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
      List.from(messagesByRoom[roomId] ?? const []);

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
  Future<void> markRead({
    required String roomId,
    required String eventId,
  }) async {
    markReadCalls.add((roomId: roomId, eventId: eventId));
    roomsFixture = [
      for (final r in roomsFixture)
        if (r.id == roomId)
          r.copyWith(unreadCount: 0, ownLastReadEventId: eventId)
        else
          r,
    ];
  }

  @override
  Future<void> markReadUpTo({
    required String roomId,
    required String eventId,
  }) async {
    markReadUpToCalls.add((roomId: roomId, eventId: eventId));
  }

  @override
  Future<void> pinMessage({
    required String roomId,
    required String eventId,
  }) async {
    pinCalls.add((roomId: roomId, eventId: eventId));
    roomsFixture = [
      for (final r in roomsFixture)
        if (r.id == roomId)
          r.copyWith(
            pinnedEventIds: r.pinnedEventIds.contains(eventId)
                ? r.pinnedEventIds
                : [...r.pinnedEventIds, eventId],
          )
        else
          r,
    ];
  }

  @override
  Future<void> unpinMessage({
    required String roomId,
    required String eventId,
  }) async {
    unpinCalls.add((roomId: roomId, eventId: eventId));
    roomsFixture = [
      for (final r in roomsFixture)
        if (r.id == roomId)
          r.copyWith(
            pinnedEventIds:
                r.pinnedEventIds.where((id) => id != eventId).toList(),
          )
        else
          r,
    ];
  }

  @override
  Future<void> dispose() async {
    await _roomsCtrl.close();
    for (final c in _msgCtrls.values) {
      await c.close();
    }
    await super.dispose();
  }
}

Future<({AppController ctrl, _FeaturesMatrixService matrix})> _makeController(
  WidgetTester tester, {
  required List<RoomSummary> rooms,
  required Map<String, List<ChatMessage>> messagesByRoom,
  required String selectRoomId,
  AppLanguage language = AppLanguage.en,
  bool windowFocused = true,
}) async {
  final dir = Directory.systemTemp.createTempSync('brisk_f78913_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  final matrix = _FeaturesMatrixService(
    roomsFixture: rooms,
    messagesByRoom: messagesByRoom,
  );
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    appLockService: _NoopLock(),
    storePathResolver: () async => dir.path,
  );
  ctrl.animationsEnabled = false;
  ctrl.language = language;
  ctrl.isWindowFocused = windowFocused;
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

Widget _wrapTimeline(
  AppController ctrl, {
  Key? appKey,
  void Function(RoomSummary room)? onStartVoiceCall,
  void Function(RoomSummary room)? onStartVideoCall,
}) {
  return MaterialApp(
    key: appKey,
    theme: BriskTheme.build(
      Brightness.dark,
      BriskAccent.azure,
      preset: BriskThemePreset.nightBlue,
    ),
    home: ListenableBuilder(
      listenable: ctrl,
      builder: (_, _) => Directionality(
        textDirection: ctrl.strings.direction,
        child: Scaffold(
          body: TimelinePane(
            controller: ctrl,
            onStartVoiceCall: onStartVoiceCall,
            onStartVideoCall: onStartVideoCall,
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Feature 7 — Unread divider & viewport-visible read marking', () {
    testWidgets('renders localized unread divider above firstUnreadEventId in EN and FA',
        (tester) async {
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      const roomId = '!u:example.org';
      final msgs = <ChatMessage>[
        ChatMessage(
          id: '\$m1',
          roomId: roomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'Already read',
          timestampMs: nowMs - 40000,
          isOwn: false,
        ),
        ChatMessage(
          id: '\$m2',
          roomId: roomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'First unread',
          timestampMs: nowMs - 30000,
          isOwn: false,
        ),
        ChatMessage(
          id: '\$m3',
          roomId: roomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'Second unread',
          timestampMs: nowMs - 20000,
          isOwn: false,
        ),
        ChatMessage(
          id: '\$m4',
          roomId: roomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'Third unread',
          timestampMs: nowMs - 10000,
          isOwn: false,
        ),
      ];
      final room = RoomSummary(
        id: roomId,
        displayName: 'Alice',
        lastMessage: 'Third unread',
        unreadCount: 3,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: nowMs - 10000,
        ownLastReadEventId: '\$m1',
      );

      for (final lang in [AppLanguage.en, AppLanguage.fa]) {
        // Keep unfocused so divider remains visible & unread isn't cleared yet.
        final env = await _makeController(
          tester,
          rooms: [room],
          messagesByRoom: {roomId: msgs},
          selectRoomId: roomId,
          language: lang,
          windowFocused: false,
        );
        await tester.pumpWidget(
          _wrapTimeline(env.ctrl, appKey: ValueKey('f7-div-${lang.name}')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(
          find.byKey(const ValueKey('unread-messages-divider-$roomId')),
          findsOneWidget,
        );
        if (lang == AppLanguage.en) {
          expect(find.text('Unread messages · 3'), findsOneWidget);
        } else {
          expect(find.text('پیام‌های خوانده‌نشده · ۳'), findsOneWidget);
        }

        // Divider sits above "First unread" (smaller dy) and below "Already read".
        final readRect = tester.getRect(find.text('Already read'));
        final divRect = tester.getRect(
          find.byKey(const ValueKey('unread-messages-divider-$roomId')),
        );
        final firstUnreadRect = tester.getRect(find.text('First unread'));
        expect(divRect.top, greaterThan(readRect.top));
        expect(divRect.top, lessThan(firstUnreadRect.top));

        // Unfocused window MUST NOT mark read.
        expect(env.matrix.markReadCalls, isEmpty);
        expect(env.matrix.markReadUpToCalls, isEmpty);
      }
    });

    testWidgets(
        'long room jumps to unread divider and marks only visible messages read without clearing unread below viewport',
        (tester) async {
      tester.view.physicalSize = const Size(900, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      const roomId = '!long:example.org';
      // 30 messages: $m1..$m10 read, $m11..$m30 unread (20 unread).
      final msgs = <ChatMessage>[
        for (var i = 1; i <= 30; i++)
          ChatMessage(
            id: '\$m$i',
            roomId: roomId,
            senderId: '@alice:example.org',
            senderName: 'Alice',
            body: 'Line message number $i with extra text to fill height cleanly',
            timestampMs: nowMs - (31 - i) * 60000,
            isOwn: false,
          ),
      ];
      final room = RoomSummary(
        id: roomId,
        displayName: 'Long Chat',
        lastMessage: msgs.last.body,
        unreadCount: 20,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: msgs.last.timestampMs,
        ownLastReadEventId: '\$m10',
      );

      final env = await _makeController(
        tester,
        rooms: [room],
        messagesByRoom: {roomId: msgs},
        selectRoomId: roomId,
        windowFocused: false,
      );
      await tester.pumpWidget(_wrapTimeline(env.ctrl));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // Focus once TimelinePane is mounted so viewport visibility drives read marking.
      env.ctrl.isWindowFocused = true;
      env.ctrl.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Divider should be scrolled into view near top.
      expect(
        find.byKey(const ValueKey('unread-messages-divider-$roomId')),
        findsOneWidget,
      );
      // Should NOT have called markRead (latest $m30 is below the viewport).
      expect(
        env.matrix.markReadCalls.where((c) => c.eventId == '\$m30'),
        isEmpty,
      );
      // Should have called partial markReadUpTo on a visible message earlier than $m30.
      expect(env.matrix.markReadUpToCalls, isNotEmpty);
      final lastPartialId = env.matrix.markReadUpToCalls.last.eventId;
      final lastPartialNum = int.parse(lastPartialId.substring(2));
      expect(lastPartialNum, greaterThanOrEqualTo(11));
      expect(lastPartialNum, lessThan(30));
    });

    testWidgets(
        'short room marks latest read immediately once window regains focus',
        (tester) async {
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      const roomId = '!short:example.org';
      final msgs = <ChatMessage>[
        ChatMessage(
          id: '\$s1',
          roomId: roomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'Old message',
          timestampMs: nowMs - 20000,
          isOwn: false,
        ),
        ChatMessage(
          id: '\$s2',
          roomId: roomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'Newest unread',
          timestampMs: nowMs - 5000,
          isOwn: false,
        ),
      ];
      final room = RoomSummary(
        id: roomId,
        displayName: 'Alice',
        lastMessage: 'Newest unread',
        unreadCount: 1,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: nowMs - 5000,
        ownLastReadEventId: '\$s1',
      );

      final env = await _makeController(
        tester,
        rooms: [room],
        messagesByRoom: {roomId: msgs},
        selectRoomId: roomId,
        windowFocused: false,
      );
      await tester.pumpWidget(_wrapTimeline(env.ctrl));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(env.matrix.markReadCalls, isEmpty);

      // Regain focus -> triggers visibility read check -> clears unread.
      await tester.runAsync(() async {
        env.ctrl.setWindowFocused(true);
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        env.matrix.markReadCalls.any((c) => c.eventId == '\$s2'),
        isTrue,
      );
      expect(env.ctrl.selectedRoom?.unreadCount, 0);
    });
  });

  group('Feature 8 — Context menu Seen with real receipt timestamps', () {
    Future<void> openBubbleContextMenu(WidgetTester tester) async {
      final bubbleRect = tester.getRect(find.byType(MessageBubble));
      final gesture = await tester.startGesture(
        Offset(bubbleRect.left + 6, bubbleRect.top + bubbleRect.height / 2),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.up();
      await tester.pumpAndSettle();
    }

    testWidgets('DM shows Seen · HH:mm when timestampMs != null and plain Seen when null',
        (tester) async {
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now();
      final sentDt = DateTime(now.year, now.month, now.day, 10, 15);
      final seenDt = DateTime(now.year, now.month, now.day, 10, 42);
      final expectedClock = BriskDateFormatter.formatMessageTime(
        seenDt,
        isPersian: false,
      );

      final msgWithTime = ChatMessage(
        id: '\$d1',
        roomId: '!dm:example.org',
        senderId: '@me:example.org',
        senderName: 'Me',
        body: 'Hello Alice',
        timestampMs: sentDt.millisecondsSinceEpoch,
        isOwn: true,
        deliveryStatus: DeliveryStatus.read,
        readReceipts: [
          MessageReadReceipt(
            userId: '@alice:example.org',
            displayName: 'Alice',
            timestampMs: seenDt.millisecondsSinceEpoch,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(
            body: MessageBubble(
              message: msgWithTime,
              groupedWithPrev: false,
              isDirect: true,
              strings: AppStrings(AppLanguage.en),
              animationsEnabled: false,
              onReply: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openBubbleContextMenu(tester);

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byKey(const ValueKey('context-menu-sent-row')), findsOneWidget);
      expect(find.byKey(const ValueKey('context-menu-seen-row')), findsOneWidget);
      expect(find.textContaining('Sent ·'), findsOneWidget);
      expect(find.text('Seen · $expectedClock'), findsOneWidget);

      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();

      // Null timestamp: MUST show plain "Seen" without fabricated time.
      final msgNoTime = msgWithTime.copyWith(
        readReceipts: const [
          MessageReadReceipt(
            userId: '@alice:example.org',
            displayName: 'Alice',
            timestampMs: null,
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(
            body: MessageBubble(
              message: msgNoTime,
              groupedWithPrev: false,
              isDirect: true,
              strings: AppStrings(AppLanguage.en),
              animationsEnabled: false,
              onReply: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openBubbleContextMenu(tester);

      expect(find.text('Seen'), findsOneWidget);
      expect(find.textContaining('Seen ·'), findsNothing);
    });

    testWidgets('Group shows Seen by N and opens per-person reader dialog with real times',
        (tester) async {
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now();
      final seenAlice = DateTime(now.year, now.month, now.day, 14, 05);
      final aliceClock = BriskDateFormatter.formatMessageTime(
        seenAlice,
        isPersian: false,
      );

      final msg = ChatMessage(
        id: '\$g1',
        roomId: '!grp:example.org',
        senderId: '@me:example.org',
        senderName: 'Me',
        body: 'Team update',
        timestampMs: now.millisecondsSinceEpoch - 60000,
        isOwn: true,
        deliveryStatus: DeliveryStatus.read,
        readReceipts: [
          MessageReadReceipt(
            userId: '@alice:example.org',
            displayName: 'Alice',
            timestampMs: seenAlice.millisecondsSinceEpoch,
          ),
          const MessageReadReceipt(
            userId: '@bob:example.org',
            displayName: 'Bob',
            timestampMs: null,
          ),
          MessageReadReceipt(
            userId: '@carol:example.org',
            displayName: 'Carol',
            timestampMs: seenAlice.millisecondsSinceEpoch,
          ),
          const MessageReadReceipt(
            userId: '@dave:example.org',
            displayName: 'Dave',
            timestampMs: null,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(
            body: MessageBubble(
              message: msg,
              groupedWithPrev: false,
              isDirect: false,
              strings: AppStrings(AppLanguage.en),
              animationsEnabled: false,
              onReply: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openBubbleContextMenu(tester);

      final seenByRow = find.byKey(const ValueKey('context-menu-seen-by-row'));
      expect(seenByRow, findsOneWidget);
      expect(find.text('Seen by 4'), findsOneWidget);

      await tester.tap(seenByRow);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('desktop-seen-by-dialog')), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text(aliceClock), findsNWidgets(2));
      expect(find.text('Seen'), findsNWidgets(2));
    });
  });

  group('Feature 9 — Call entries as normal messages & deduplication', () {
    testWidgets(
        'renders incoming/outgoing/missed call ChatMessages as left/right bubbles with tick, callback, and deduplicates CallHistoryStore',
        (tester) async {
      tester.view.physicalSize = const Size(960, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      const roomId = '!calls:example.org';
      var voiceCallBackTapped = 0;
      var videoCallBackTapped = 0;

      final msgs = <ChatMessage>[
        ChatMessage(
          id: '\$c1',
          roomId: roomId,
          senderId: '@me:example.org',
          senderName: 'Me',
          body: '',
          timestampMs: nowMs - 30000,
          isOwn: true,
          deliveryStatus: DeliveryStatus.read,
          callId: 'call-id-1',
          callKind: 'outgoing',
          callVideo: true,
          callDurationMs: 83000,
        ),
        ChatMessage(
          id: '\$c2',
          roomId: roomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: '',
          timestampMs: nowMs - 20000,
          isOwn: false,
          callId: 'call-id-2',
          callKind: 'missed',
          callVideo: false,
        ),
      ];
      final room = RoomSummary(
        id: roomId,
        displayName: 'Alice',
        lastMessage: 'Missed voice call',
        unreadCount: 0,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: nowMs - 20000,
      );

      final env = await _makeController(
        tester,
        rooms: [room],
        messagesByRoom: {roomId: msgs},
        selectRoomId: roomId,
      );

      // Seed CallHistoryStore with duplicates (one by callId, one by ±5s time)
      // plus one genuinely separate older call entry.
      await tester.runAsync(() async {
        await env.ctrl.callHistoryStore.recordEntry(
          CallHistoryEntry(
            id: 'call-id-1',
            roomId: roomId,
            peerName: 'Alice',
            peerUserId: '@alice:example.org',
            isVideo: true,
            direction: CallDirection.outgoing,
            outcome: CallOutcome.answered,
            timestampMs: nowMs - 30000,
            durationSeconds: 83,
          ),
        );
        await env.ctrl.callHistoryStore.recordEntry(
          CallHistoryEntry(
            id: 'other-local-id',
            roomId: roomId,
            peerName: 'Alice',
            peerUserId: '@alice:example.org',
            isVideo: false,
            direction: CallDirection.incoming,
            outcome: CallOutcome.missed,
            timestampMs: nowMs - 17500, // within ±5s of $c2
          ),
        );
        await env.ctrl.callHistoryStore.recordEntry(
          CallHistoryEntry(
            id: 'unique-older-call',
            roomId: roomId,
            peerName: 'Alice',
            peerUserId: '@alice:example.org',
            isVideo: false,
            direction: CallDirection.incoming,
            outcome: CallOutcome.answered,
            timestampMs: nowMs - 90000,
            durationSeconds: 45,
          ),
        );
      });

      await tester.pumpWidget(
        _wrapTimeline(
          env.ctrl,
          onStartVoiceCall: (_) => voiceCallBackTapped++,
          onStartVideoCall: (_) => videoCallBackTapped++,
        ),
      );
      await tester.pumpAndSettle();

      // Store remains intact (3 records).
      expect(env.ctrl.callHistoryStore.entriesForRoom(roomId).length, 3);

      // Outgoing video call rendered ONCE (deduplicated against call-id-1).
      expect(find.text('Outgoing video call'), findsOneWidget);
      expect(find.text('1:23'), findsOneWidget);
      // Missed voice call rendered ONCE (deduplicated against ±5s match).
      expect(find.text('Missed voice call'), findsOneWidget);
      // Unique older call still rendered from CallHistoryStore.
      expect(find.textContaining('Incoming voice call'), findsOneWidget);

      // Outgoing call has delivery tick.
      expect(find.byType(BriskDeliveryTick), findsOneWidget);

      // Outgoing call sits right of incoming missed call (physical alignment).
      final outRect = tester.getRect(find.text('Outgoing video call'));
      final missedRect = tester.getRect(find.text('Missed voice call'));
      expect(outRect.center.dx, greaterThan(missedRect.center.dx));

      // Call back buttons work.
      await tester.tap(find.byKey(const ValueKey('call-msg-callback-\$c1')));
      await tester.tap(find.byKey(const ValueKey('call-msg-callback-\$c2')));
      expect(videoCallBackTapped, 1);
      expect(voiceCallBackTapped, 1);
    });
  });

  group('Feature 13 — Multi-pin bar, notices, hover quick-pin & permissions', () {
    testWidgets(
        'multi-pin bar steps up/down (1 / 3 -> 2 / 3), opens pinned list, renders pin notices',
        (tester) async {
      tester.view.physicalSize = const Size(960, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      const roomId = '!pins:example.org';
      final msgs = <ChatMessage>[
        ChatMessage(
          id: '\$p1',
          roomId: roomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'First pinned note',
          timestampMs: nowMs - 40000,
          isOwn: false,
        ),
        ChatMessage(
          id: '\$p2',
          roomId: roomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'Second pinned note',
          timestampMs: nowMs - 30000,
          isOwn: false,
        ),
        ChatMessage(
          id: '\$p3',
          roomId: roomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'Newest pinned note',
          timestampMs: nowMs - 20000,
          isOwn: false,
        ),
        ChatMessage(
          id: '\$sys1',
          roomId: roomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: '',
          timestampMs: nowMs - 10000,
          isOwn: false,
          systemEventKind: 'pinned_added',
          systemTargetEventId: '\$p3',
        ),
      ];
      final room = RoomSummary(
        id: roomId,
        displayName: 'Pinned Room',
        lastMessage: 'Newest pinned note',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 3,
        lastTimestampMs: nowMs - 10000,
        pinnedEventIds: const ['\$p1', '\$p2', '\$p3'],
        canPinMessages: true,
      );

      final env = await _makeController(
        tester,
        rooms: [room],
        messagesByRoom: {roomId: msgs},
        selectRoomId: roomId,
      );
      await tester.pumpWidget(_wrapTimeline(env.ctrl));
      await tester.pumpAndSettle();

      // Multi-pin bar starts at newest pinned (1 / 3).
      expect(find.text('Pinned message · 1 / 3'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('pinned-banner-$roomId')),
          matching: find.text('Newest pinned note'),
        ),
        findsOneWidget,
      );

      // Step down -> 2 / 3.
      await tester.tap(find.byKey(const ValueKey('pinned-bar-next')));
      await tester.pumpAndSettle();
      expect(find.text('Pinned message · 2 / 3'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('pinned-banner-$roomId')),
          matching: find.text('Second pinned note'),
        ),
        findsOneWidget,
      );

      // Step up -> back to 1 / 3.
      await tester.tap(find.byKey(const ValueKey('pinned-bar-prev')));
      await tester.pumpAndSettle();
      expect(find.text('Pinned message · 1 / 3'), findsOneWidget);

      // Timeline pin notice pill renders cleanly.
      expect(find.byKey(const ValueKey('pin-system-notice-\$sys1')), findsOneWidget);
      expect(find.text('Alice pinned a message'), findsOneWidget);

      // Open Pinned Messages dialog.
      await tester.tap(find.byKey(const ValueKey('pinned-bar-list')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pinned-messages-dialog')), findsOneWidget);
      expect(find.text('Pinned messages (3)'), findsOneWidget);
      expect(find.byKey(const ValueKey('pinned-dialog-unpin-0')), findsOneWidget);
    });

    testWidgets('Persian pin notice renders localized text', (tester) async {
      final msg = ChatMessage(
        id: '\$sys_fa',
        roomId: '!r:example.org',
        senderId: '@ali:example.org',
        senderName: 'علی',
        body: '',
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        isOwn: false,
        systemEventKind: 'pinned_added',
        systemTargetEventId: '\$p1',
      );
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: MessageBubble(
                message: msg,
                groupedWithPrev: false,
                strings: AppStrings(AppLanguage.fa),
                animationsEnabled: false,
                onTapSystemTarget: () => tapped = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('علی پیامی را سنجاق کرد'), findsOneWidget);
      await tester.tap(find.text('علی پیامی را سنجاق کرد'));
      expect(tapped, isTrue);
    });

    testWidgets(
        'hover quick-pin appears when canPinMessages == true and is hidden/disabled when false',
        (tester) async {
      final msg = ChatMessage(
        id: '\$hp1',
        roomId: '!r:example.org',
        senderId: '@me:example.org',
        senderName: 'Me',
        body: 'Hover pin target',
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        isOwn: true,
      );
      var pinToggled = 0;

      // canPinMessages == true: hovering shows quick-pin button.
      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(
            body: MessageBubble(
              message: msg,
              groupedWithPrev: false,
              canPinMessages: true,
              strings: AppStrings(AppLanguage.en),
              animationsEnabled: false,
              onTogglePin: () => pinToggled++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(MessageBubble)));
      await tester.pumpAndSettle();

      final quickPin = find.byKey(const ValueKey('quick-pin-btn-\$hp1'));
      expect(quickPin, findsOneWidget);
      await tester.tap(quickPin);
      expect(pinToggled, 1);

      // canPinMessages == false: no quick-pin button, context menu explains permission.
      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(
            body: MessageBubble(
              message: msg,
              groupedWithPrev: false,
              canPinMessages: false,
              strings: AppStrings(AppLanguage.en),
              animationsEnabled: false,
              onTogglePin: () => pinToggled++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('quick-pin-btn-\$hp1')), findsNothing);

      final rect = tester.getRect(find.byType(MessageBubble));
      final rclick = await tester.startGesture(
        Offset(rect.left + 6, rect.top + rect.height / 2),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await rclick.up();
      await tester.pumpAndSettle();

      expect(
        find.text("You don't have permission to pin messages"),
        findsOneWidget,
      );
      // Tapping the disabled row must NOT invoke onTogglePin.
      await tester.tap(find.text("You don't have permission to pin messages"));
      await tester.pumpAndSettle();
      expect(pinToggled, 1);
    });
  });
}

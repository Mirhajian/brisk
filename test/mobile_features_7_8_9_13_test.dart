import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/mini_window_service.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/call_controller.dart';
import 'package:brisk/services/call_history_store.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/design/design_system.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:brisk/ui/widgets/brisk_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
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

class _RecordingCallController extends CallController {
  _RecordingCallController()
      : super(
          matrixService: FakeMatrixService(),
          miniWindowService: NoopMiniWindowService(),
          enablePlatformAudioSession: false,
          bindMediaDeviceChanges: false,
        );

  final List<({String roomId, String peerName, bool video, bool isGroup})>
      startedCalls = [];

  @override
  Future<void> startCall({
    required String targetRoomId,
    required String targetPeerName,
    String? targetPeerUserId,
    required bool video,
    bool isGroupCall = false,
  }) async {
    startedCalls.add((
      roomId: targetRoomId,
      peerName: targetPeerName,
      video: video,
      isGroup: isGroupCall,
    ));
  }
}

class _MobileFeaturesMatrix extends FakeMatrixService {
  _MobileFeaturesMatrix({
    required List<RoomSummary> rooms,
    required Map<String, List<ChatMessage>> messagesByRoom,
  })  : _rooms = List<RoomSummary>.from(rooms),
        _messagesByRoom = {
          for (final e in messagesByRoom.entries)
            e.key: List<ChatMessage>.from(e.value),
        };

  final List<RoomSummary> _rooms;
  final Map<String, List<ChatMessage>> _messagesByRoom;
  final List<({String roomId, String eventId})> markReadCalls = [];
  final List<({String roomId, String eventId})> markReadUpToCalls = [];
  final List<({String roomId, String eventId})> pinCalls = [];
  final List<({String roomId, String eventId})> unpinCalls = [];

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async {
    return const SessionInfo(
      userId: '@me:matrix.example.org',
      deviceId: 'MOBILEDEV',
      homeserverUrl: 'https://matrix.example.org',
      serverName: 'matrix.example.org',
      accessToken: 'test-token',
    );
  }

  @override
  Future<List<RoomSummary>> loadRooms() async => List<RoomSummary>.from(_rooms);

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      List<ChatMessage>.from(_messagesByRoom[roomId] ?? const <ChatMessage>[]);

  @override
  Future<List<RoomMember>> loadRoomMembers(String roomId) async => const [
        RoomMember(
          userId: '@me:matrix.example.org',
          displayName: 'Alex',
          powerLevel: 50,
          role: 'moderator',
        ),
        RoomMember(
          userId: '@alice:matrix.example.org',
          displayName: 'Alice',
          powerLevel: 0,
          role: 'member',
        ),
      ];

  @override
  Future<void> markRead({required String roomId, required String eventId}) async {
    markReadCalls.add((roomId: roomId, eventId: eventId));
    final idx = _rooms.indexWhere((r) => r.id == roomId);
    if (idx != -1) {
      _rooms[idx] = _rooms[idx].copyWith(
        unreadCount: 0,
        ownLastReadEventId: eventId,
      );
    }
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
    final idx = _rooms.indexWhere((r) => r.id == roomId);
    if (idx != -1) {
      final nextPins = List<String>.from(_rooms[idx].pinnedEventIds);
      if (!nextPins.contains(eventId)) nextPins.add(eventId);
      _rooms[idx] = _rooms[idx].copyWith(pinnedEventIds: nextPins);
    }
  }

  @override
  Future<void> unpinMessage({
    required String roomId,
    required String eventId,
  }) async {
    unpinCalls.add((roomId: roomId, eventId: eventId));
    final idx = _rooms.indexWhere((r) => r.id == roomId);
    if (idx != -1) {
      final nextPins = _rooms[idx]
          .pinnedEventIds
          .where((id) => id != eventId)
          .toList(growable: false);
      _rooms[idx] = _rooms[idx].copyWith(pinnedEventIds: nextPins);
    }
  }
}

Future<({AppController ctrl, _MobileFeaturesMatrix matrix})> _createController(
  WidgetTester tester, {
  required List<RoomSummary> rooms,
  required Map<String, List<ChatMessage>> messagesByRoom,
  required String selectRoomId,
  AppLanguage language = AppLanguage.en,
  bool startTimelineHidden = false,
}) async {
  final matrix = _MobileFeaturesMatrix(
    rooms: rooms,
    messagesByRoom: messagesByRoom,
  );
  final dir = Directory.systemTemp.createTempSync('brisk_mobile_f78913_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));

  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    appLockService: _NoopLock(),
    storePathResolver: () async => dir.path,
  );
  ctrl.animationsEnabled = false;
  ctrl.language = language;
  if (startTimelineHidden) {
    ctrl.setTimelineVisible(false);
  }
  await tester.runAsync(() async {
    await ctrl.login(
      homeserverUrl: 'https://matrix.example.org',
      username: 'alex',
      password: 'password123',
    );
    await ctrl.selectRoom(selectRoomId);
  });
  return (ctrl: ctrl, matrix: matrix);
}

Future<void> _pumpMobileTimeline(
  WidgetTester tester, {
  required AppController controller,
  CallController? callController,
  Size viewport = const Size(390, 844),
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: Directionality(
        textDirection: controller.strings.direction,
        child: MobileTimelineView(
          controller: controller,
          callController: callController,
          onBack: () {},
          onOpenProfile: () {},
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Feature 7 — Unread messages divider & scroll-visible read marking', () {
    testWidgets(
      'renders localized unread divider above firstUnreadEventId (EN & FA) and clears unread when all messages fit (Bug 9)',
      (tester) async {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        const roomId = '!dm7:matrix.example.org';
        final rooms = [
          RoomSummary(
            id: roomId,
            displayName: 'Alice',
            lastMessage: 'Unread 2',
            unreadCount: 2,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
            lastTimestampMs: nowMs,
            ownLastReadEventId: r'$m1',
          ),
        ];
        final messages = [
          ChatMessage(
            id: r'$m1',
            roomId: roomId,
            senderId: '@alice:matrix.example.org',
            senderName: 'Alice',
            body: 'Already read',
            timestampMs: nowMs - 30000,
            isOwn: false,
          ),
          ChatMessage(
            id: r'$m2',
            roomId: roomId,
            senderId: '@alice:matrix.example.org',
            senderName: 'Alice',
            body: 'Unread 1',
            timestampMs: nowMs - 20000,
            isOwn: false,
          ),
          ChatMessage(
            id: r'$m3',
            roomId: roomId,
            senderId: '@alice:matrix.example.org',
            senderName: 'Alice',
            body: 'Unread 2',
            timestampMs: nowMs - 10000,
            isOwn: false,
          ),
        ];

        for (final lang in [AppLanguage.en, AppLanguage.fa]) {
          final h = await _createController(
            tester,
            rooms: rooms,
            messagesByRoom: {roomId: messages},
            selectRoomId: roomId,
            language: lang,
            startTimelineHidden: true,
          );
          addTearDown(h.ctrl.dispose);

          expect(h.ctrl.unreadDividerForRoom(roomId)?.firstUnreadEventId, r'$m2');
          expect(h.matrix.markReadCalls, isEmpty);

          await _pumpMobileTimeline(tester, controller: h.ctrl);
          // Divider should appear above $m2.
          expect(
            find.byKey(const ValueKey('unread-messages-divider')),
            findsOneWidget,
          );
          if (lang == AppLanguage.en) {
            expect(find.text('Unread messages'), findsOneWidget);
            expect(find.text('· 2'), findsOneWidget);
          } else {
            expect(find.text('پیام‌های خوانده‌نشده'), findsOneWidget);
            expect(find.text('· ۲'), findsOneWidget);
          }

          final dividerRect = tester.getRect(
            find.byKey(const ValueKey('unread-messages-divider')),
          );
          final firstUnreadRect = tester.getRect(find.text('Unread 1'));
          final readRect = tester.getRect(find.text('Already read'));
          expect(dividerRect.top, greaterThan(readRect.top));
          expect(dividerRect.bottom, lessThanOrEqualTo(firstUnreadRect.top + 4));

          // Now reveal the timeline -> all 3 messages fit, so Bug 9 clears unread immediately!
          h.ctrl.setTimelineVisible(true);
          // Rebuild widget frame so viewport read check triggers.
          await tester.pumpWidget(
            MaterialApp(
              theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
              home: Directionality(
                textDirection: h.ctrl.strings.direction,
                child: MobileTimelineView(
                  controller: h.ctrl,
                  onBack: () {},
                  onOpenProfile: () {},
                ),
              ),
            ),
          );
          // Trigger controller listener manually since setTimelineVisible doesn't notify.
          h.ctrl.setWindowFocused(false);
          h.ctrl.setWindowFocused(true);
          await tester.pumpAndSettle();

          expect(
            h.matrix.markReadCalls.any(
              (c) => c.roomId == roomId && c.eventId == r'$m3',
            ),
            isTrue,
          );
          expect(h.ctrl.selectedRoom?.unreadCount, 0);

          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );

    testWidgets(
      'partial viewport scrolls to unread divider above the fold, calls markReadUpTo, and clears unread only on reaching bottom',
      (tester) async {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        const roomId = '!dm7long:matrix.example.org';
        const totalMessages = 30;
        final messages = <ChatMessage>[
          for (var i = 1; i <= totalMessages; i++)
            ChatMessage(
              id: '\$msg$i',
              roomId: roomId,
              senderId: '@alice:matrix.example.org',
              senderName: 'Alice',
              body: 'Message number $i with extra text to fill vertical space cleanly',
              timestampMs: nowMs - (totalMessages - i) * 60000,
              isOwn: false,
            ),
        ];
        final rooms = [
          RoomSummary(
            id: roomId,
            displayName: 'Alice',
            lastMessage: messages.last.body,
            unreadCount: 25,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
            lastTimestampMs: nowMs,
            ownLastReadEventId: r'$msg5',
          ),
        ];

        final h = await _createController(
          tester,
          rooms: rooms,
          messagesByRoom: {roomId: messages},
          selectRoomId: roomId,
          startTimelineHidden: true,
        );
        addTearDown(h.ctrl.dispose);

        expect(h.ctrl.unreadDividerForRoom(roomId)?.firstUnreadEventId, r'$msg6');
        // Keep scrolled-up latched BEFORE revealing timeline so AppController
        // doesn't eagerly mark $msg30 read before MobileTimelineView mounts.
        h.ctrl.setTimelineScrolledUp(roomId, true);
        h.ctrl.setTimelineVisible(true);

        await _pumpMobileTimeline(
          tester,
          controller: h.ctrl,
          viewport: const Size(390, 640),
        );
        // Allow post-frame initial unread scroll refinement callbacks to settle.
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 30));
        }

        // Must NOT blindly mark the newest message ($msg30) read!
        expect(
          h.matrix.markReadCalls.any((c) => c.eventId == r'$msg30'),
          isFalse,
        );
        // Partial read MUST have fired with markReadUpTo!
        expect(h.matrix.markReadUpToCalls, isNotEmpty);
        expect(h.matrix.markReadUpToCalls.last.eventId, isNot(r'$msg30'));
        // Unread count remains > 0 since newest message is below the fold.
        expect(h.ctrl.selectedRoom?.unreadCount, greaterThan(0));
        // Unread divider itself should be visible on screen.
        expect(
          find.byKey(const ValueKey('unread-messages-divider')),
          findsOneWidget,
        );

        // Now scroll all the way to the bottom (offset 0 in reverse ListView).
        final listView = find.byKey(const ValueKey('mobile-timeline-$roomId'));
        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: listView, matching: find.byType(Scrollable)),
        );
        scrollable.position.jumpTo(0.0);
        await tester.pumpAndSettle();

        expect(
          h.matrix.markReadCalls.any(
            (c) => c.roomId == roomId && c.eventId == r'$msg30',
          ),
          isTrue,
        );
        expect(h.ctrl.selectedRoom?.unreadCount, 0);
      },
    );
  });

  group('Feature 8 — Context menu Seen with real receipt timestamps', () {
    testWidgets(
      'DM shows Sent separated from Seen · <time> (real ts) and plain Seen (null ts) in EN & FA without blur',
      (tester) async {
        final now = DateTime.now();
        final sentDt = DateTime(now.year, now.month, now.day, 10, 15);
        final seenDt = DateTime(now.year, now.month, now.day, 10, 42);
        const roomId = '!dm8:matrix.example.org';
        final rooms = [
          RoomSummary(
            id: roomId,
            displayName: 'Sara',
            lastMessage: 'Second',
            unreadCount: 0,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
            lastTimestampMs: sentDt.millisecondsSinceEpoch + 5000,
          ),
        ];
        final messages = [
          ChatMessage(
            id: r'$seenWithTs',
            roomId: roomId,
            senderId: '@me:matrix.example.org',
            senderName: 'Alex',
            body: 'Has real seen time',
            timestampMs: sentDt.millisecondsSinceEpoch,
            isOwn: true,
            deliveryStatus: DeliveryStatus.read,
            readReceipts: [
              MessageReadReceipt(
                userId: '@sara:matrix.example.org',
                displayName: 'Sara',
                timestampMs: seenDt.millisecondsSinceEpoch,
              ),
            ],
          ),
          ChatMessage(
            id: r'$seenNoTs',
            roomId: roomId,
            senderId: '@me:matrix.example.org',
            senderName: 'Alex',
            body: 'Seen without timestamp',
            timestampMs: sentDt.millisecondsSinceEpoch + 5000,
            isOwn: true,
            deliveryStatus: DeliveryStatus.read,
            readReceipts: const [
              MessageReadReceipt(
                userId: '@sara:matrix.example.org',
                displayName: 'Sara',
                timestampMs: null,
              ),
            ],
          ),
        ];

        for (final lang in [AppLanguage.en, AppLanguage.fa]) {
          final isRtl = lang == AppLanguage.fa;
          final h = await _createController(
            tester,
            rooms: rooms,
            messagesByRoom: {roomId: messages},
            selectRoomId: roomId,
            language: lang,
          );
          addTearDown(h.ctrl.dispose);

          await _pumpMobileTimeline(tester, controller: h.ctrl);

          // 1. Real timestamp receipt.
          await tester.longPress(find.text('Has real seen time'));
          await tester.pumpAndSettle();

          expect(find.byType(BackdropFilter), findsNothing);
          expect(
            find.byKey(const ValueKey('mobile-context-menu-sent-row')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('mobile-context-menu-seen-row')),
            findsOneWidget,
          );
          final expectedSent =
              BriskDateFormatter.formatMessageTime(sentDt, isPersian: isRtl);
          final expectedSeen =
              BriskDateFormatter.formatMessageTime(seenDt, isPersian: isRtl);
          expect(
            find.text(isRtl ? 'ارسال · $expectedSent' : 'Sent · $expectedSent'),
            findsOneWidget,
          );
          expect(
            find.text(
              isRtl ? 'دیده‌شده · $expectedSeen' : 'Seen · $expectedSeen',
            ),
            findsOneWidget,
          );

          await tester.tapAt(const Offset(5, 5));
          await tester.pumpAndSettle();

          // 2. Null timestamp receipt -> MUST NOT fabricate a time!
          await tester.longPress(find.text('Seen without timestamp'));
          await tester.pumpAndSettle();

          expect(
            find.text(isRtl ? 'دیده‌شده' : 'Seen'),
            findsOneWidget,
          );
          expect(
            find.textContaining(isRtl ? 'دیده‌شده ·' : 'Seen ·'),
            findsNothing,
          );

          await tester.tapAt(const Offset(5, 5));
          await tester.pumpAndSettle();
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );

    testWidgets(
      'Group shows tappable Seen by N with overlapping avatars and opens reader bottom sheet',
      (tester) async {
        final now = DateTime.now();
        final sentDt = DateTime(now.year, now.month, now.day, 9, 0);
        final seenAlice = DateTime(now.year, now.month, now.day, 9, 12);
        const roomId = '!grp8:matrix.example.org';
        final rooms = [
          RoomSummary(
            id: roomId,
            displayName: 'Core Team',
            lastMessage: 'Hello group',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 5,
            lastTimestampMs: sentDt.millisecondsSinceEpoch,
          ),
        ];
        final messages = [
          ChatMessage(
            id: r'$gmsg1',
            roomId: roomId,
            senderId: '@me:matrix.example.org',
            senderName: 'Alex',
            body: 'Hello group',
            timestampMs: sentDt.millisecondsSinceEpoch,
            isOwn: true,
            deliveryStatus: DeliveryStatus.read,
            readReceipts: [
              MessageReadReceipt(
                userId: '@alice:matrix.example.org',
                displayName: 'Alice',
                timestampMs: seenAlice.millisecondsSinceEpoch,
              ),
              const MessageReadReceipt(
                userId: '@bob:matrix.example.org',
                displayName: 'Bob',
                timestampMs: null,
              ),
              const MessageReadReceipt(
                userId: '@carol:matrix.example.org',
                displayName: 'Carol',
                timestampMs: null,
              ),
              const MessageReadReceipt(
                userId: '@dave:matrix.example.org',
                displayName: 'Dave',
                timestampMs: null,
              ),
            ],
          ),
        ];

        final h = await _createController(
          tester,
          rooms: rooms,
          messagesByRoom: {roomId: messages},
          selectRoomId: roomId,
        );
        addTearDown(h.ctrl.dispose);

        await _pumpMobileTimeline(tester, controller: h.ctrl);
        await tester.longPress(find.text('Hello group'));
        await tester.pumpAndSettle();

        final seenRow = find.byKey(const ValueKey('mobile-context-menu-seen-row'));
        expect(seenRow, findsOneWidget);
        expect(find.text('Seen by 4'), findsOneWidget);
        // Up to 3 overlapping mini avatars rendered inside the Seen row.
        expect(
          find.descendant(of: seenRow, matching: find.byType(BriskAvatar)),
          findsNWidgets(3),
        );

        await tester.tap(seenRow);
        await tester.pumpAndSettle();

        final sheet = find.byKey(const ValueKey('mobile-read-receipts-sheet'));
        expect(sheet, findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(
          find.descendant(of: sheet, matching: find.text('Alice')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: sheet,
            matching: find.text(
              BriskDateFormatter.formatMessageTime(seenAlice, isPersian: false),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: sheet, matching: find.text('Bob')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: sheet, matching: find.text('Seen')),
          findsWidgets,
        );
        expect(
          find.descendant(of: sheet, matching: find.text('Dave')),
          findsOneWidget,
        );
      },
    );
  });

  group('Feature 9 — Call entries as normal mobile bubbles & dedup', () {
    testWidgets(
      'renders incoming/outgoing/missed call messages left/right with seen tick, call-back, reactions, context menu, and deduplicates CallHistoryStore',
      (tester) async {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        const roomId = '!dm9:matrix.example.org';
        final callCtrl = _RecordingCallController();
        addTearDown(callCtrl.dispose);

        final rooms = [
          RoomSummary(
            id: roomId,
            displayName: 'Sara',
            lastMessage: 'Call',
            unreadCount: 0,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
            lastTimestampMs: nowMs,
          ),
        ];
        final messages = [
          ChatMessage(
            id: r'$callOut',
            roomId: roomId,
            senderId: '@me:matrix.example.org',
            senderName: 'Alex',
            body: '',
            timestampMs: nowMs - 60000,
            isOwn: true,
            deliveryStatus: DeliveryStatus.read,
            callId: 'call-out-1',
            callKind: 'outgoing',
            callVideo: false,
            callDurationMs: 125000,
            readReceipts: [
              MessageReadReceipt(
                userId: '@sara:matrix.example.org',
                displayName: 'Sara',
                timestampMs: nowMs - 55000,
              ),
            ],
            reactions: const [
              ReactionCount(key: '👍', count: 1, reactedByMe: true),
            ],
          ),
          ChatMessage(
            id: r'$callMissed',
            roomId: roomId,
            senderId: '@sara:matrix.example.org',
            senderName: 'Sara',
            body: '',
            timestampMs: nowMs - 30000,
            isOwn: false,
            callId: 'call-missed-2',
            callKind: 'missed',
            callVideo: true,
          ),
        ];

        final h = await _createController(
          tester,
          rooms: rooms,
          messagesByRoom: {roomId: messages},
          selectRoomId: roomId,
        );
        addTearDown(h.ctrl.dispose);

        // Seed CallHistoryStore with:
        // 1) exact callId match (should dedup)
        // 2) ±3s timestamp match with different ID (should dedup)
        // 3) distinct call 2 minutes earlier (should remain visible)
        await tester.runAsync(() async {
          await h.ctrl.callHistoryStore.recordEntry(
            CallHistoryEntry(
              id: 'call-out-1',
              roomId: roomId,
              peerName: 'Sara',
              peerUserId: '@sara:matrix.example.org',
              isVideo: false,
              direction: CallDirection.outgoing,
              outcome: CallOutcome.answered,
              timestampMs: nowMs - 60000,
              durationSeconds: 125,
            ),
          );
          await h.ctrl.callHistoryStore.recordEntry(
            CallHistoryEntry(
              id: 'different-local-id',
              roomId: roomId,
              peerName: 'Sara',
              peerUserId: '@sara:matrix.example.org',
              isVideo: true,
              direction: CallDirection.incoming,
              outcome: CallOutcome.missed,
              timestampMs: nowMs - 27000, // within ±5s of $callMissed
            ),
          );
          await h.ctrl.callHistoryStore.recordEntry(
            CallHistoryEntry(
              id: 'distinct-older-call',
              roomId: roomId,
              peerName: 'Sara',
              peerUserId: '@sara:matrix.example.org',
              isVideo: false,
              direction: CallDirection.incoming,
              outcome: CallOutcome.answered,
              timestampMs: nowMs - 180000,
              durationSeconds: 45,
            ),
          );
        });

        await _pumpMobileTimeline(
          tester,
          controller: h.ctrl,
          callController: callCtrl,
        );

        // Outgoing call is on the RIGHT; missed incoming call is on the LEFT.
        final outRect = tester.getRect(
          find.byKey(const ValueKey(r'mobile-call-bubble-$callOut')),
        );
        final missedRect = tester.getRect(
          find.byKey(const ValueKey(r'mobile-call-bubble-$callMissed')),
        );
        expect(outRect.center.dx, greaterThan(390 / 2));
        expect(missedRect.center.dx, lessThan(390 / 2));

        // Labels & duration appear ONCE each (deduplicated against store!).
        expect(find.text('Outgoing voice call'), findsOneWidget);
        expect(find.text('2:05'), findsOneWidget);
        expect(find.text('Missed video call'), findsOneWidget);
        // Non-matching CallHistoryStore entry still renders!
        expect(find.textContaining('Incoming voice call · 0:45'), findsOneWidget);
        // CallHistoryStore itself was NOT mutated!
        expect(h.ctrl.callHistoryStore.entries.length, 3);

        // Outgoing call bubble has real BriskDeliveryTick.
        expect(
          find.descendant(
            of: find.byKey(const ValueKey(r'mobile-call-bubble-$callOut')),
            matching: find.byType(BriskDeliveryTick),
          ),
          findsOneWidget,
        );

        // Call back button triggers startCall with right video flag.
        await tester.tap(
          find.byKey(const ValueKey(r'mobile-call-callback-$callMissed')),
        );
        await tester.pump();
        expect(callCtrl.startedCalls.length, 1);
        expect(callCtrl.startedCalls.first.video, isTrue);
        expect(callCtrl.startedCalls.first.roomId, roomId);

        // Long-press outgoing call bubble opens normal context menu with Call back, Reply, Seen, Delete.
        await tester.longPress(
          find.byKey(const ValueKey(r'mobile-call-bubble-$callOut')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Call back'), findsWidgets);
        expect(find.text('Reply'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('mobile-context-menu-seen-row')),
          findsOneWidget,
        );
        expect(find.text('Delete'), findsOneWidget);
      },
    );

    testWidgets('call duration uses Persian digits in FA locale', (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      const roomId = '!dm9fa:matrix.example.org';
      final h = await _createController(
        tester,
        rooms: [
          RoomSummary(
            id: roomId,
            displayName: 'سارا',
            lastMessage: 'تماس',
            unreadCount: 0,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
            lastTimestampMs: nowMs,
          ),
        ],
        messagesByRoom: {
          roomId: [
            ChatMessage(
              id: r'$cFa',
              roomId: roomId,
              senderId: '@me:matrix.example.org',
              senderName: 'علی',
              body: '',
              timestampMs: nowMs,
              isOwn: true,
              callId: 'c-fa-1',
              callKind: 'outgoing',
              callVideo: false,
              callDurationMs: 65000,
            ),
          ],
        },
        selectRoomId: roomId,
        language: AppLanguage.fa,
      );
      addTearDown(h.ctrl.dispose);

      await _pumpMobileTimeline(tester, controller: h.ctrl);
      expect(find.text('تماس صوتی خروجی'), findsOneWidget);
      expect(find.text('۱:۰۵'), findsOneWidget);
    });
  });

  group('Feature 13 — Multi-pin bar, pin notices & room permissions', () {
    testWidgets(
      'multi-pin strip steps 1/3 -> 2/3 -> 1/3, opens pinned sheet, and renders pin system event pills (EN & FA)',
      (tester) async {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        const roomId = '!grp13:matrix.example.org';
        final messages = [
          ChatMessage(
            id: r'$p1',
            roomId: roomId,
            senderId: '@alice:matrix.example.org',
            senderName: 'Alice',
            body: 'First pinned text',
            timestampMs: nowMs - 50000,
            isOwn: false,
          ),
          ChatMessage(
            id: r'$p2',
            roomId: roomId,
            senderId: '@alice:matrix.example.org',
            senderName: 'Alice',
            body: 'Second pinned text',
            timestampMs: nowMs - 40000,
            isOwn: false,
          ),
          ChatMessage(
            id: r'$p3',
            roomId: roomId,
            senderId: '@me:matrix.example.org',
            senderName: 'Alex',
            body: 'Third newest pinned',
            timestampMs: nowMs - 30000,
            isOwn: true,
          ),
          ChatMessage(
            id: r'$sysPinAdd',
            roomId: roomId,
            senderId: '@alice:matrix.example.org',
            senderName: 'Alice',
            body: '',
            timestampMs: nowMs - 20000,
            isOwn: false,
            systemEventKind: 'pinned_added',
            systemTargetEventId: r'$p1',
          ),
          ChatMessage(
            id: r'$sysPinUnpin',
            roomId: roomId,
            senderId: '@alice:matrix.example.org',
            senderName: 'Alice',
            body: '',
            timestampMs: nowMs - 10000,
            isOwn: false,
            systemEventKind: 'pinned_removed',
          ),
        ];
        final rooms = [
          RoomSummary(
            id: roomId,
            displayName: 'Project',
            lastMessage: 'Latest',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 4,
            lastTimestampMs: nowMs,
            pinnedEventIds: const [r'$p1', r'$p2', r'$p3'],
            canPinMessages: true,
          ),
        ];

        final h = await _createController(
          tester,
          rooms: rooms,
          messagesByRoom: {roomId: messages},
          selectRoomId: roomId,
        );
        addTearDown(h.ctrl.dispose);

        await _pumpMobileTimeline(tester, controller: h.ctrl);

        // Pin bar defaults to newest pinned ($p3 = 1 / 3).
        expect(find.text('Pinned message · 1 / 3'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('mobile-pinned-strip')),
            matching: find.text('Third newest pinned'),
          ),
          findsOneWidget,
        );

        // Step buttons have >= 40dp comfortable tap targets.
        final prevSize =
            tester.getSize(find.byKey(const ValueKey('pinned-strip-prev')));
        final nextSize =
            tester.getSize(find.byKey(const ValueKey('pinned-strip-next')));
        expect(prevSize.width, greaterThanOrEqualTo(40));
        expect(prevSize.height, greaterThanOrEqualTo(40));
        expect(nextSize.width, greaterThanOrEqualTo(40));
        expect(nextSize.height, greaterThanOrEqualTo(40));

        // Step down: 1 / 3 -> 2 / 3 ($p2).
        await tester.tap(find.byKey(const ValueKey('pinned-strip-next')));
        await tester.pump();
        expect(find.text('Pinned message · 2 / 3'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('mobile-pinned-strip')),
            matching: find.text('Second pinned text'),
          ),
          findsOneWidget,
        );

        // Step up: 2 / 3 -> 1 / 3 ($p3).
        await tester.tap(find.byKey(const ValueKey('pinned-strip-prev')));
        await tester.pump();
        expect(find.text('Pinned message · 1 / 3'), findsOneWidget);

        // Pin system event pills render centered and excluded from grouping.
        expect(find.text('Alice pinned a message'), findsOneWidget);
        expect(find.text('Alice unpinned a message'), findsOneWidget);
        final pillRect = tester.getRect(
          find.byKey(const ValueKey(r'pin-system-event-$sysPinAdd')),
        );
        expect(pillRect.center.dx, closeTo(390 / 2, 1.0));

        // Open pinned messages bottom sheet -> lists all 3 + Unpin enabled.
        await tester.tap(find.byKey(const ValueKey('pinned-strip-list')));
        await tester.pumpAndSettle();

        final sheet = find.byKey(const ValueKey('mobile-pinned-messages-sheet'));
        expect(sheet, findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(
          find.descendant(of: sheet, matching: find.text('Pinned messages (3)')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: sheet, matching: find.byIcon(LucideIcons.pinOff)),
          findsNWidgets(3),
        );

        // Tapping Unpin on first item invokes matrix.unpinMessage for $p3.
        await tester.tap(
          find
              .descendant(of: sheet, matching: find.byIcon(LucideIcons.pinOff))
              .first,
        );
        await tester.pumpAndSettle();
        expect(h.matrix.unpinCalls.length, 1);
        expect(h.matrix.unpinCalls.first.eventId, r'$p3');
      },
    );

    testWidgets(
      'FA locale renders Persian pin counter, Persian pin notice, and handles canPinMessages == false clearly at 320px & 2.0x textScale',
      (tester) async {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        const roomId = '!grp13fa:matrix.example.org';
        final messages = [
          ChatMessage(
            id: r'$pf1',
            roomId: roomId,
            senderId: '@ali:matrix.example.org',
            senderName: 'علی',
            body: 'پیام اول سنجاق‌شده',
            timestampMs: nowMs - 30000,
            isOwn: false,
          ),
          ChatMessage(
            id: r'$pf2',
            roomId: roomId,
            senderId: '@ali:matrix.example.org',
            senderName: 'علی',
            body: 'پیام دوم سنجاق‌شده',
            timestampMs: nowMs - 20000,
            isOwn: false,
          ),
          ChatMessage(
            id: r'$sysFa',
            roomId: roomId,
            senderId: '@ali:matrix.example.org',
            senderName: 'علی',
            body: '',
            timestampMs: nowMs - 10000,
            isOwn: false,
            systemEventKind: 'pinned_added',
            systemTargetEventId: r'$pf1',
          ),
        ];
        final rooms = [
          RoomSummary(
            id: roomId,
            displayName: 'تیم محصول',
            lastMessage: 'آخرین پیام',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 4,
            lastTimestampMs: nowMs,
            pinnedEventIds: const [r'$pf1', r'$pf2'],
            canPinMessages: false,
          ),
        ];

        final h = await _createController(
          tester,
          rooms: rooms,
          messagesByRoom: {roomId: messages},
          selectRoomId: roomId,
          language: AppLanguage.fa,
        );
        addTearDown(h.ctrl.dispose);

        await _pumpMobileTimeline(
          tester,
          controller: h.ctrl,
          viewport: const Size(320, 568),
          textScale: 2.0,
        );
        expect(tester.takeException(), isNull);

        expect(find.text('پیام سنجاق‌شده · ۱ از ۲'), findsOneWidget);
        expect(find.text('علی پیامی را سنجاق کرد'), findsOneWidget);

        // Long-press a visible message inside the timeline (not the pinned strip preview)
        // -> disabled permission message row shown, tapping does NOT pin!
        // Note: at 320x568 with 2.0x textScale under Ahem font metrics, scroll
        // $pf2 into view inside the timeline if the system pill fills the bottom.
        final timelineList =
            find.byKey(const ValueKey('mobile-timeline-$roomId'));
        final timelineBubble = find.descendant(
          of: timelineList,
          matching: find.text('پیام دوم سنجاق‌شده'),
        );
        if (timelineBubble.evaluate().isEmpty) {
          final scrollable = find.descendant(
            of: timelineList,
            matching: find.byType(Scrollable),
          );
          await tester.scrollUntilVisible(
            timelineBubble,
            120.0,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
        }
        await Scrollable.ensureVisible(
          tester.element(timelineBubble),
          alignment: 0.5,
          duration: Duration.zero,
        );
        await tester.pumpAndSettle();
        await tester.longPress(timelineBubble);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final deniedRow = find.text('اجازه سنجاق کردن پیام را ندارید');
        expect(deniedRow, findsOneWidget);
        await tester.tap(deniedRow);
        await tester.pump();
        expect(h.matrix.pinCalls, isEmpty);
        expect(h.matrix.unpinCalls, isEmpty);

        // Dismiss menu and open pinned messages sheet -> shows permission banner, 0 unpin buttons.
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('pinned-strip-list')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final sheet = find.byKey(const ValueKey('mobile-pinned-messages-sheet'));
        expect(
          find.descendant(
            of: sheet,
            matching: find.text('اجازه سنجاق کردن پیام را ندارید'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: sheet, matching: find.byIcon(LucideIcons.pinOff)),
          findsNothing,
        );
      },
    );
  });
}

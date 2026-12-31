import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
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

class _InChatSearchMatrix extends FakeMatrixService {
  _InChatSearchMatrix({
    required List<RoomSummary> rooms,
    required Map<String, List<ChatMessage>> messagesByRoom,
  })  : _rooms = List<RoomSummary>.from(rooms),
        _messagesByRoom = {
          for (final e in messagesByRoom.entries)
            e.key: List<ChatMessage>.from(e.value),
        };

  final List<RoomSummary> _rooms;
  final Map<String, List<ChatMessage>> _messagesByRoom;

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async =>
      const SessionInfo(
        userId: '@me:matrix.example.org',
        deviceId: 'MOBSRCH',
        homeserverUrl: 'https://matrix.example.org',
        serverName: 'matrix.example.org',
        accessToken: 'tok',
      );

  @override
  Future<List<RoomSummary>> loadRooms() async => List<RoomSummary>.from(_rooms);

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      List<ChatMessage>.from(_messagesByRoom[roomId] ?? const <ChatMessage>[]);

  @override
  Future<List<RoomMember>> loadRoomMembers(String roomId) async => const [
        RoomMember(
          userId: '@me:matrix.example.org',
          displayName: 'Me',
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
}

RoomSummary _room(String id, String name) => RoomSummary(
      id: id,
      displayName: name,
      lastMessage: '',
      unreadCount: 0,
      isDirect: true,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 2,
      lastTimestampMs: 1700000000000,
    );

ChatMessage _msg({
  required String id,
  required String roomId,
  required String body,
  required int ts,
  bool isOwn = false,
}) =>
    ChatMessage(
      id: id,
      roomId: roomId,
      senderId: isOwn ? '@me:matrix.example.org' : '@alice:matrix.example.org',
      senderName: isOwn ? 'Me' : 'Alice',
      body: body,
      timestampMs: ts,
      isOwn: isOwn,
    );

Future<AppController> _createController(
  WidgetTester tester, {
  required List<RoomSummary> rooms,
  required Map<String, List<ChatMessage>> messagesByRoom,
  required String selectRoomId,
  AppLanguage language = AppLanguage.en,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final matrix = _InChatSearchMatrix(
    rooms: rooms,
    messagesByRoom: messagesByRoom,
  );
  final dir = Directory.systemTemp.createTempSync('brisk_mob_search_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));

  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    appLockService: _NoopLock(),
    storePathResolver: () async => dir.path,
  );
  ctrl.animationsEnabled = false;
  ctrl.language = language;
  await tester.runAsync(() async {
    await ctrl.login(
      homeserverUrl: 'https://matrix.example.org',
      username: 'me',
      password: 'password123',
    );
    await ctrl.selectRoom(selectRoomId);
  });
  return ctrl;
}

Future<void> _pumpMobile(
  WidgetTester tester,
  AppController ctrl, {
  Size viewport = const Size(390, 844),
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
      home: Directionality(
        textDirection: ctrl.strings.direction,
        child: MobileTimelineView(
          controller: ctrl,
          onBack: () {},
          onOpenProfile: () {},
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// Collects all [TextSpan] leaves inside visible [RichText] widgets that have
/// a non-null [TextStyle.backgroundColor] matching [substring] (case-insensitive).
List<TextSpan> _findHighlightedSpans(WidgetTester tester, String substring) {
  final hits = <TextSpan>[];
  final target = substring.toLowerCase();

  void visit(InlineSpan span) {
    if (span is TextSpan) {
      if (span.text != null &&
          span.text!.toLowerCase() == target &&
          span.style?.backgroundColor != null) {
        hits.add(span);
      }
      final children = span.children;
      if (children != null) {
        for (final child in children) {
          visit(child);
        }
      }
    }
  }

  for (final widget in tester.widgetList<RichText>(find.byType(RichText))) {
    visit(widget.text);
  }
  return hits;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Stage C #9a Mobile In-Chat Search', () {
    testWidgets(
      'opens from mobile header, highlights matching text inside bubbles, steps up/down with EN counts, shows No matches, and closes cleanly with zero BackdropFilter',
      (tester) async {
        const room1 = '!search1:matrix.example.org';
        const room2 = '!search2:matrix.example.org';
        final ctrl = await _createController(
          tester,
          rooms: <RoomSummary>[_room(room1, 'Alice'), _room(room2, 'Bob')],
          messagesByRoom: <String, List<ChatMessage>>{
            room1: <ChatMessage>[
              _msg(
                id: r'$m1',
                roomId: room1,
                body: 'First Release candidate is ready',
                ts: 1700000001000,
              ),
              _msg(
                id: r'$m2',
                roomId: room1,
                body: 'Unrelated chatter here',
                ts: 1700000002000,
                isOwn: true,
              ),
              _msg(
                id: r'$m3',
                roomId: room1,
                body: 'Checking release notes now',
                ts: 1700000003000,
                isOwn: true,
              ),
              _msg(
                id: r'$m4',
                roomId: room1,
                body: 'Final RELEASE sign-off',
                ts: 1700000004000,
              ),
            ],
            room2: <ChatMessage>[
              _msg(
                id: r'$b1',
                roomId: room2,
                body: 'Hello from room 2',
                ts: 1700000005000,
              ),
            ],
          },
          selectRoomId: room1,
        );

        await _pumpMobile(tester, ctrl);

        // Search icon button present in header; search bar not open yet.
        expect(find.byKey(const ValueKey('mobile-chat-search-btn')), findsOneWidget);
        expect(find.byKey(const ValueKey('mobile-inchat-search-bar')), findsNothing);
        expect(find.byType(BackdropFilter), findsNothing);

        // Tap search icon button -> opens inline search bar with auto-focus.
        await tester.tap(find.byKey(const ValueKey('mobile-chat-search-btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('mobile-inchat-search-bar')), findsOneWidget);
        expect(find.byKey(const ValueKey('mobile-inchat-search-input')), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);

        // Type query -> shows 1 / 3 and highlights all 3 case-insensitive matches.
        await tester.enterText(
          find.byKey(const ValueKey('mobile-inchat-search-input')),
          'release',
        );
        await tester.pumpAndSettle();

        expect(find.text('1 / 3'), findsOneWidget);
        final highlighted = _findHighlightedSpans(tester, 'release');
        expect(highlighted.length, 3);
        expect(find.byType(BackdropFilter), findsNothing);

        // Step down (next) -> 2 / 3 -> 3 / 3 -> wraps to 1 / 3.
        await tester.tap(find.byKey(const ValueKey('mobile-search-next')));
        await tester.pumpAndSettle();
        expect(find.text('2 / 3'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('mobile-search-next')));
        await tester.pumpAndSettle();
        expect(find.text('3 / 3'), findsOneWidget);

        // Step up (prev) -> 2 / 3 -> 1 / 3.
        await tester.tap(find.byKey(const ValueKey('mobile-search-prev')));
        await tester.pumpAndSettle();
        expect(find.text('2 / 3'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('mobile-search-prev')));
        await tester.pumpAndSettle();
        expect(find.text('1 / 3'), findsOneWidget);

        // Non-matching query -> "No matches" & zero highlighted spans.
        await tester.enterText(
          find.byKey(const ValueKey('mobile-inchat-search-input')),
          'zzznomatch',
        );
        await tester.pumpAndSettle();
        expect(find.text('No matches'), findsOneWidget);
        expect(_findHighlightedSpans(tester, 'zzznomatch'), isEmpty);

        // Close button restores normal header and clears query.
        await tester.tap(find.byKey(const ValueKey('mobile-search-close')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('mobile-inchat-search-bar')), findsNothing);
        expect(find.byKey(const ValueKey('mobile-chat-search-btn')), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);

        // Re-open search, switch rooms -> search resets cleanly.
        await tester.tap(find.byKey(const ValueKey('mobile-chat-search-btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('mobile-inchat-search-bar')), findsOneWidget);
        await tester.runAsync(() => ctrl.selectRoom(room2));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('mobile-inchat-search-bar')), findsNothing);
        expect(find.byKey(const ValueKey('mobile-chat-search-btn')), findsOneWidget);
      },
    );

    testWidgets(
      'FA locale renders Persian digits in match counter, Persian empty state, and jumps to off-screen older matched message',
      (tester) async {
        const roomId = '!search-fa:matrix.example.org';
        final msgs = <ChatMessage>[
          _msg(
            id: r'$old-hit',
            roomId: roomId,
            body: 'گزارش پروژه قدیمی آماده است',
            ts: 1700000000000,
          ),
          for (var i = 1; i <= 36; i++)
            _msg(
              id: '\$filler-$i',
              roomId: roomId,
              body: 'پیام معمولی شماره $i در گفتگو برای تست اسکرول',
              ts: 1700000000000 + i * 1000,
              isOwn: i.isEven,
            ),
          _msg(
            id: r'$new-hit',
            roomId: roomId,
            body: 'گزارش نهایی ارسال شد',
            ts: 1700000090000,
            isOwn: true,
          ),
        ];

        final ctrl = await _createController(
          tester,
          rooms: <RoomSummary>[_room(roomId, 'سارا')],
          messagesByRoom: <String, List<ChatMessage>>{roomId: msgs},
          selectRoomId: roomId,
          language: AppLanguage.fa,
        );

        await _pumpMobile(tester, ctrl);

        // Open search bar in FA.
        await tester.tap(find.byKey(const ValueKey('mobile-chat-search-btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('mobile-inchat-search-bar')), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);

        // Search for "گزارش" -> 2 matches (`۱ / ۲`) and jumps straight to oldest match `$old-hit`!
        await tester.enterText(
          find.byKey(const ValueKey('mobile-inchat-search-input')),
          'گزارش',
        );
        await tester.pumpAndSettle();

        expect(find.text('۱ / ۲'), findsOneWidget);
        // The off-screen older message `$old-hit` was jumped into view & highlighted!
        expect(find.textContaining('گزارش پروژه قدیمی'), findsOneWidget);
        expect(_findHighlightedSpans(tester, 'گزارش'), isNotEmpty);

        // Step next (`↓`) -> `۲ / ۲`, jumps to newest match `$new-hit`.
        await tester.tap(find.byKey(const ValueKey('mobile-search-next')));
        await tester.pumpAndSettle();
        expect(find.text('۲ / ۲'), findsOneWidget);
        expect(find.textContaining('گزارش نهایی'), findsOneWidget);
        expect(_findHighlightedSpans(tester, 'گزارش'), isNotEmpty);

        // Non-matching query in FA -> "نتیجه‌ای یافت نشد".
        await tester.enterText(
          find.byKey(const ValueKey('mobile-inchat-search-input')),
          'عبارت‌ناموجود',
        );
        await tester.pumpAndSettle();
        expect(find.text('نتیجه‌ای یافت نشد'), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
      },
    );
  });
}

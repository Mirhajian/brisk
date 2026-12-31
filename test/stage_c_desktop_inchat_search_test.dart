import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/message_bubble.dart';
import 'package:brisk/ui/timeline_pane.dart';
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

class _SearchMatrixService extends FakeMatrixService {
  _SearchMatrixService({
    required this.roomsFixture,
    required this.messagesByRoom,
  });

  final List<RoomSummary> roomsFixture;
  final Map<String, List<ChatMessage>> messagesByRoom;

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
}

Future<AppController> _makeController(
  WidgetTester tester, {
  required List<ChatMessage> messages,
  AppLanguage language = AppLanguage.en,
}) async {
  final dir = Directory.systemTemp.createTempSync('brisk_inchat_search_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  const room = RoomSummary(
    id: '!search:example.org',
    displayName: 'Search Room',
    lastMessage: '',
    unreadCount: 0,
    isDirect: false,
    isEncrypted: false,
    isAdminRoom: false,
    isPinned: false,
    memberCount: 2,
  );
  final matrix = _SearchMatrixService(
    roomsFixture: const [room],
    messagesByRoom: {'!search:example.org': messages},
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
    await ctrl.selectRoom(room.id);
  });
  addTearDown(ctrl.dispose);
  return ctrl;
}

Widget _wrapTimeline(AppController ctrl) {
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
        child: Scaffold(
          body: TimelinePane(controller: ctrl),
        ),
      ),
    ),
  );
}

List<TextSpan> _collectTextSpans(InlineSpan span) {
  final result = <TextSpan>[];
  if (span is TextSpan) {
    if (span.text != null && span.text!.isNotEmpty) {
      result.add(span);
    }
    if (span.children != null) {
      for (final child in span.children!) {
        result.addAll(_collectTextSpans(child));
      }
    }
  }
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
  });

  List<ChatMessage> buildSampleMessages() {
    final baseTs = DateTime(2026, 2, 1, 10, 0).millisecondsSinceEpoch;
    return <ChatMessage>[
      ChatMessage(
        id: r'$m1',
        roomId: '!search:example.org',
        senderId: '@alice:example.org',
        senderName: 'Alice',
        body: 'First Glacier release notes are ready',
        timestampMs: baseTs,
        isOwn: false,
      ),
      ChatMessage(
        id: r'$m2',
        roomId: '!search:example.org',
        senderId: '@me:example.org',
        senderName: 'Me',
        body: 'Unrelated coffee chat',
        timestampMs: baseTs + 60000,
        isOwn: true,
      ),
      ChatMessage(
        id: r'$m3',
        roomId: '!search:example.org',
        senderId: '@me:example.org',
        senderName: 'Me',
        body: 'Second glacier checkpoint passed',
        timestampMs: baseTs + 120000,
        isOwn: true,
      ),
      ChatMessage(
        id: r'$m4',
        roomId: '!search:example.org',
        senderId: '@alice:example.org',
        senderName: 'Alice',
        body: 'Third GLACIER build shipped!',
        timestampMs: baseTs + 180000,
        isOwn: false,
      ),
    ];
  }

  testWidgets(
    'Desktop in-chat search shows 1 / 3 -> 2 / 3 counter, steps with up/down buttons & Enter/Shift+Enter, jumps/highlights target bubble, and highlights matching substrings',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final ctrl = await _makeController(
        tester,
        messages: buildSampleMessages(),
        language: AppLanguage.en,
      );

      await tester.pumpWidget(_wrapTimeline(ctrl));
      await tester.pumpAndSettle();

      ctrl.toggleInChatSearch();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('desktop-inchat-search-input')),
        findsOneWidget,
      );
      expect(find.byType(BackdropFilter), findsNothing);

      // Type query matching 3 messages case-insensitively.
      await tester.enterText(
        find.byKey(const ValueKey('desktop-inchat-search-input')),
        'glacier',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byKey(const ValueKey('desktop-search-count')), findsOneWidget);
      expect(find.text('1 / 3'), findsOneWidget);

      // First match ($m1) is automatically jumped to and highlighted.
      final bubble1 = tester.widget<MessageBubble>(
        find.descendant(
          of: find.byKey(const ValueKey(r'msg-row-$m1')),
          matching: find.byType(MessageBubble),
        ),
      );
      expect(bubble1.highlighted, isTrue);
      expect(bubble1.highlightQuery, 'glacier');

      // Inspect in-bubble TextSpan tree for highlighted substring span.
      final selectable1 = tester.widget<SelectableText>(
        find.descendant(
          of: find.byKey(const ValueKey(r'msg-row-$m1')),
          matching: find.byType(SelectableText),
        ),
      );
      final spans1 = _collectTextSpans(selectable1.textSpan!);
      final highlightedSpans1 = spans1
          .where(
            (s) =>
                s.text!.toLowerCase() == 'glacier' &&
                s.style?.backgroundColor != null &&
                s.style?.fontWeight == FontWeight.w700,
          )
          .toList();
      expect(highlightedSpans1, hasLength(1));
      expect(highlightedSpans1.single.text, 'Glacier');
      // Non-matching spans do not carry a highlight background color.
      final plainSpans1 = spans1
          .where((s) => s.text!.contains('First'))
          .toList();
      expect(plainSpans1, isNotEmpty);
      expect(plainSpans1.first.style?.backgroundColor, isNull);

      // Step down (next match): 1 / 3 -> 2 / 3 ($m3).
      await tester.tap(find.byKey(const ValueKey('desktop-search-next')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('2 / 3'), findsOneWidget);
      final bubble3 = tester.widget<MessageBubble>(
        find.descendant(
          of: find.byKey(const ValueKey(r'msg-row-$m3')),
          matching: find.byType(MessageBubble),
        ),
      );
      expect(bubble3.highlighted, isTrue);

      // Step down via Enter keyboard shortcut: 2 / 3 -> 3 / 3 ($m4).
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('3 / 3'), findsOneWidget);
      final bubble4 = tester.widget<MessageBubble>(
        find.descendant(
          of: find.byKey(const ValueKey(r'msg-row-$m4')),
          matching: find.byType(MessageBubble),
        ),
      );
      expect(bubble4.highlighted, isTrue);

      // Step up via previous button: 3 / 3 -> 2 / 3 ($m3).
      await tester.tap(find.byKey(const ValueKey('desktop-search-prev')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('2 / 3'), findsOneWidget);

      // Step up via Shift+Enter: 2 / 3 -> 1 / 3 ($m1).
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('1 / 3'), findsOneWidget);

      // Query with 0 matches shows "No matches".
      await tester.enterText(
        find.byKey(const ValueKey('desktop-inchat-search-input')),
        'nonexistent_token_xyz',
      );
      await tester.pump();
      expect(find.text('No matches'), findsOneWidget);

      // Drain highlight timer cleanly.
      await tester.pump(const Duration(milliseconds: 900));
    },
  );

  testWidgets(
    'Desktop in-chat search renders Persian digits (۱ / ۳ -> ۲ / ۳) and localized empty state in FA',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final ctrl = await _makeController(
        tester,
        messages: buildSampleMessages(),
        language: AppLanguage.fa,
      );

      await tester.pumpWidget(_wrapTimeline(ctrl));
      await tester.pumpAndSettle();

      ctrl.toggleInChatSearch();
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('desktop-inchat-search-input')),
        'glacier',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('۱ / ۳'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('desktop-search-next')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('۲ / ۳'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('desktop-inchat-search-input')),
        'هیچ‌نتیجه‌ای',
      );
      await tester.pump();
      expect(find.text('نتیجه‌ای یافت نشد'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      // Drain highlight timer cleanly.
      await tester.pump(const Duration(milliseconds: 900));
    },
  );
}

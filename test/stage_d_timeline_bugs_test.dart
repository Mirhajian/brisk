import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/call_history_store.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/message_bubble.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:brisk/ui/timeline_pane.dart';
import 'package:brisk/ui/widgets/motion.dart';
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

class _BugMatrixService extends FakeMatrixService {
  _BugMatrixService({
    required this.roomsFixture,
    required this.messagesByRoom,
  });

  final List<RoomSummary> roomsFixture;
  final Map<String, List<ChatMessage>> messagesByRoom;
  final List<String> sentTexts = [];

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
      deviceId: 'BUGDEV',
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
  Future<String> sendTextMessage({
    required String roomId,
    required String body,
  }) async {
    sentTexts.add(body);
    return '\$sent-${sentTexts.length}';
  }
}

Future<({AppController ctrl, _BugMatrixService matrix})> _setupController(
  WidgetTester tester, {
  required List<RoomSummary> rooms,
  required Map<String, List<ChatMessage>> messagesByRoom,
  String? selectRoomId,
  AppLanguage language = AppLanguage.en,
  bool animationsEnabled = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final matrix = _BugMatrixService(
    roomsFixture: rooms,
    messagesByRoom: messagesByRoom,
  );
  final dir = Directory.systemTemp.createTempSync('brisk_stage_d_bugs_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));

  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    appLockService: _NoopLock(),
    storePathResolver: () async => dir.path,
  );
  ctrl.animationsEnabled = animationsEnabled;
  ctrl.language = language;
  await tester.runAsync(() async {
    await ctrl.login(
      homeserverUrl: 'https://example.org',
      username: 'me',
      password: 'password123',
    );
    if (selectRoomId != null) {
      await ctrl.selectRoom(selectRoomId);
    }
  });
  return (ctrl: ctrl, matrix: matrix);
}

RoomSummary _room(String id, {String name = 'Alice', bool isDirect = true}) {
  return RoomSummary(
    id: id,
    displayName: name,
    lastMessage: 'hi',
    lastTimestampMs: 1735130000000,
    unreadCount: 0,
    isDirect: isDirect,
    isEncrypted: true,
    isPinned: false,
    isAdminRoom: false,
    memberCount: 2,
    directPeerUserId: isDirect ? '@alice:example.org' : null,
  );
}

ChatMessage _msg(
  String id,
  String body, {
  String roomId = '!r1:example.org',
  bool isOwn = false,
  int tsOffsetMs = 0,
  String? replyToEventId,
  String? mediaKind,
  String? mediaFilename,
  String? mediaSourceJson,
  List<ReactionCount> reactions = const [],
}) {
  return ChatMessage(
    id: id,
    roomId: roomId,
    senderId: isOwn ? '@me:example.org' : '@alice:example.org',
    senderName: isOwn ? 'Me' : 'Alice',
    body: body,
    timestampMs: 1735130000000 + tsOffsetMs,
    isOwn: isOwn,
    replyToEventId: replyToEventId,
    mediaKind: mediaKind,
    mediaFilename: mediaFilename,
    mediaSourceJson: mediaSourceJson,
    reactions: reactions,
  );
}

void main() {
  group('Stage D Timeline Polish Bugs', () {
    testWidgets('BUG-A2-22: Enter during active IME composition does NOT send',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!ime:example.org';
      final env = await _setupController(
        tester,
        rooms: [_room(roomId)],
        messagesByRoom: {
          roomId: [_msg('\$m1', 'hello', roomId: roomId)],
        },
        selectRoomId: roomId,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(body: TimelinePane(controller: env.ctrl)),
        ),
      );
      await tester.pumpAndSettle();

      final textFieldFinder = find.byType(TextField).last;
      final textField = tester.widget<TextField>(textFieldFinder);
      final ctrl = textField.controller!;
      await tester.tap(textFieldFinder);
      await tester.pump();

      // Simulate active IME composition (e.g. CJK / Persian / dead-key).
      ctrl.value = const TextEditingValue(
        text: 'nihao',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(
        env.matrix.sentTexts,
        isEmpty,
        reason: 'Enter while IME composing range is active must not send',
      );
      expect(ctrl.text, 'nihao');
    });

    testWidgets(
        'BUG-A2-22: Cmd/Ctrl+V with clipboard image opens MediaSendDialog without double-pasting text',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tmpDir = Directory.systemTemp.createTempSync('brisk_clip_');
      addTearDown(() => tmpDir.delete(recursive: true).catchError((_) => tmpDir));
      final imgFile = File('${tmpDir.path}/clipboard.png')
        ..writeAsBytesSync(<int>[137, 80, 78, 71, 13, 10, 26, 10]);

      const nativeChannel = MethodChannel('io.github.mirhajian.brisk/native');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
        if (call.method == 'readClipboardImage') {
          return <String, dynamic>{
            'path': imgFile.path,
            'filename': 'clipboard.png',
            'mimeType': 'image/png',
          };
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
      });

      const roomId = '!paste:example.org';
      final env = await _setupController(
        tester,
        rooms: [_room(roomId)],
        messagesByRoom: {
          roomId: [_msg('\$m1', 'hello', roomId: roomId)],
        },
        selectRoomId: roomId,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(body: TimelinePane(controller: env.ctrl)),
        ),
      );
      await tester.pumpAndSettle();

      // Put filename text in system clipboard to reproduce double-paste.
      await tester.runAsync(() async {
        await Clipboard.setData(const ClipboardData(text: 'clipboard.png'));
      });

      final textFieldFinder = find.byType(TextField).last;
      final textField = tester.widget<TextField>(textFieldFinder);
      final ctrl = textField.controller!;
      await tester.tap(textFieldFinder);
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(
        find.text('Send Media'),
        findsOneWidget,
        reason: 'Clipboard image paste must open MediaSendDialog',
      );
      expect(
        ctrl.text,
        isEmpty,
        reason: 'Media paste must not double-paste filename into composer',
      );
    });

    testWidgets(
        'BUG-A2-21: desktop MessageBubble extracts URL outside fenced code block',
        (tester) async {
      final msg = _msg(
        '\$code-url',
        'Check snippet:\n```dart\nfinal inside = "https://inside-code.example.com";\n```\nDocs: https://outside-docs.example.com/guide',
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(
            body: MessageBubble(
              message: msg,
              groupedWithPrev: false,
              strings: const AppStrings(AppLanguage.en),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('outside-docs.example.com'),
        findsWidgets,
        reason: 'URL outside fenced code block must be extracted and shown',
      );
      // Link preview chip specifically displays the host of extracted URLs.
      expect(
        find.text('outside-docs.example.com'),
        findsOneWidget,
        reason: 'Link card/chip for outside URL must render',
      );
      expect(
        find.text('inside-code.example.com'),
        findsNothing,
        reason: 'URL inside fenced code block must NOT produce a link chip',
      );
    });

    testWidgets(
        'BUG-A2-21: mobile timeline extracts URL outside code block & wraps inline code in LRI/PDI',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!mob-code:example.org';
      final env = await _setupController(
        tester,
        rooms: [_room(roomId)],
        messagesByRoom: {
          roomId: [
            _msg(
              '\$m-code',
              'Use `foo_bar()` then see:\n```sh\ncurl https://inside.example.com\n```\nhttps://outside.example.com/docs',
              roomId: roomId,
            ),
          ],
        },
        selectRoomId: roomId,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(
            body: MobileTimelineView(
              controller: env.ctrl,
              onBack: () {},
              onOpenProfile: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('outside.example.com'),
        findsOneWidget,
        reason: 'Mobile must extract URL outside fenced code block',
      );
      expect(
        find.text('inside.example.com'),
        findsNothing,
        reason: 'Mobile must NOT extract URL inside fenced code block',
      );

      // Verify inline code span is wrapped in \u2066...\u2069 (LRI/PDI).
      var foundIsolatedInlineCode = false;
      void visit(InlineSpan span) {
        if (span is TextSpan) {
          if ((span.text ?? '').contains('\u2066foo_bar()\u2069')) {
            foundIsolatedInlineCode = true;
          }
          for (final child in span.children ?? const <InlineSpan>[]) {
            visit(child);
          }
        }
      }

      for (final el in find.byType(RichText).evaluate()) {
        visit((el.widget as RichText).text);
      }
      expect(
        foundIsolatedInlineCode,
        isTrue,
        reason: 'Mobile inline code span must be wrapped in LRI/PDI isolates',
      );
    });

    testWidgets(
        'BUG-A2-21: desktop MessageBubble mentions remain selectable without onQuoteSelection',
        (tester) async {
      final msg = _msg('\$mention', 'Hey @alice:example.org please check this');
      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(
            body: MessageBubble(
              message: msg,
              groupedWithPrev: false,
              strings: const AppStrings(AppLanguage.en),
              // Explicitly null onQuoteSelection
              onQuoteSelection: null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byType(SelectionArea),
        findsAtLeastNWidgets(1),
        reason: 'Mentions block must stay inside SelectionArea even without onQuoteSelection',
      );
    });

    testWidgets(
        'BUG-A2-21 & BUG-A2-24: desktop media album reply quote applies bidi & Persian digits + localized album time',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!album-fa:example.org';
      final env = await _setupController(
        tester,
        rooms: [_room(roomId)],
        language: AppLanguage.fa,
        messagesByRoom: {
          roomId: [
            _msg(
              '\$reply-src',
              'گزارش شماره 123 آماده است',
              roomId: roomId,
              tsOffsetMs: 0,
            ),
            _msg(
              '\$img1',
              'photo1.jpg',
              roomId: roomId,
              tsOffsetMs: 1000,
              replyToEventId: '\$reply-src',
              mediaKind: 'image',
              mediaFilename: 'photo1.jpg',
              mediaSourceJson: '{"url":"mxc://example.org/1"}',
            ),
            _msg(
              '\$img2',
              'photo2.jpg',
              roomId: roomId,
              tsOffsetMs: 2000,
              mediaKind: 'image',
              mediaFilename: 'photo2.jpg',
              mediaSourceJson: '{"url":"mxc://example.org/2"}',
            ),
          ],
        },
        selectRoomId: roomId,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(body: TimelinePane(controller: env.ctrl)),
        ),
      );
      await tester.pumpAndSettle();

      // Reply body inside album must localize digits (123 -> ۱۲۳) and use RTL.
      final replyBodyFinder = find.text('گزارش شماره ۱۲۳ آماده است');
      expect(
        replyBodyFinder,
        findsOneWidget,
        reason: 'Desktop album reply quote must localize Persian digits',
      );
      final replyBodyText = tester.widget<Text>(replyBodyFinder);
      expect(replyBodyText.textDirection, TextDirection.rtl);

      // Album timestamp must use Persian digits (not raw ASCII HH:mm).
      final localDt =
          DateTime.fromMillisecondsSinceEpoch(1735130002000).toLocal();
      final asciiClock =
          '${localDt.hour.toString().padLeft(2, '0')}:${localDt.minute.toString().padLeft(2, '0')}';
      expect(
        find.text(asciiClock),
        findsNothing,
        reason: 'Desktop album timestamp must not use raw ASCII HH:mm in FA',
      );
    });

    testWidgets(
        'BUG-A2-15: desktop _scrollToBottom honors MediaQuery.disableAnimations',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!rm-scroll:example.org';
      final msgs = List<ChatMessage>.generate(
        60,
        (i) => _msg('\$m$i', 'Message line $i', roomId: roomId, tsOffsetMs: i * 1000),
      );
      final env = await _setupController(
        tester,
        rooms: [_room(roomId)],
        messagesByRoom: {roomId: msgs},
        selectRoomId: roomId,
        animationsEnabled: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(1280, 800),
              disableAnimations: true,
            ),
            child: Scaffold(body: TimelinePane(controller: env.ctrl)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll up far enough to show the scroll-to-bottom button.
      final listFinder = find.byType(ListView).first;
      await tester.drag(listFinder, const Offset(0, 600));
      await tester.pumpAndSettle();

      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: listFinder, matching: find.byType(Scrollable)).first,
      );
      expect(scrollable.position.pixels, greaterThan(120));

      final fabFinder = find.byType(ScrollToBottomFab);
      expect(fabFinder, findsOneWidget);
      await tester.tap(fabFinder);
      // With disableAnimations: true, a single pump must jump immediately to 0!
      await tester.pump();
      expect(
        scrollable.position.pixels,
        equals(0.0),
        reason: 'disableAnimations must jumpTo(0) immediately without animateTo',
      );
    });

    testWidgets(
        'BUG-A2-16: jump highlight timer stays active past BriskDurations.jump (650ms) and clears by 950ms',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!jump-hl:example.org';
      final env = await _setupController(
        tester,
        rooms: [_room(roomId)],
        messagesByRoom: {
          roomId: [
            _msg('\$orig', 'Original message', roomId: roomId, tsOffsetMs: 0),
            _msg(
              '\$reply',
              'Replying here',
              roomId: roomId,
              tsOffsetMs: 1000,
              replyToEventId: '\$orig',
            ),
          ],
        },
        selectRoomId: roomId,
        animationsEnabled: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(body: TimelinePane(controller: env.ctrl)),
        ),
      );
      await tester.pumpAndSettle();

      // Tap the reply quote to jump & highlight $orig.
      await tester.tap(find.text('Original message').first);
      await tester.pump();
      // Wait for scrollToTimelineIndex animation to finish and highlight to start.
      await tester.pump(const Duration(milliseconds: 250));
      // Now advance 700ms (past BriskDurations.jump = 650ms); highlight must remain active.
      await tester.pump(const Duration(milliseconds: 700));

      final highlightedAt700 = find
          .byType(BriskJumpHighlight)
          .evaluate()
          .map((e) => e.widget as BriskJumpHighlight)
          .any((w) => w.highlighted);
      expect(
        highlightedAt700,
        isTrue,
        reason: 'Highlight must still be active at 700ms so 650ms pulse finishes cleanly',
      );

      // Advance past the 900ms highlight clear delay.
      await tester.pump(const Duration(milliseconds: 400));
      final highlightedAfterClear = find
          .byType(BriskJumpHighlight)
          .evaluate()
          .map((e) => e.widget as BriskJumpHighlight)
          .any((w) => w.highlighted);
      expect(highlightedAfterClear, isFalse);
    });

    testWidgets(
        'BUG-A2-17: typing indicator rebuilds via typingNotifier without full controller notifyListeners',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!typing-scoped:example.org';
      final env = await _setupController(
        tester,
        rooms: [_room(roomId)],
        messagesByRoom: {
          roomId: [_msg('\$m1', 'hello', roomId: roomId)],
        },
        selectRoomId: roomId,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(body: TimelinePane(controller: env.ctrl)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('typing…'), findsNothing);

      // Update presenceStore & emit ONLY typingNotifier (NOT controller.notifyListeners).
      env.ctrl.presenceStore.setTypingUsers(roomId, const ['@alice:example.org']);
      env.ctrl.typingNotifier.emit();
      await tester.pump();

      expect(
        find.text('typing…'),
        findsAtLeastNWidgets(1),
        reason: 'Desktop header typing indicator must listen to typingNotifier',
      );

      // Clear typing state to cancel PresenceStore's expiry timer cleanly.
      env.ctrl.presenceStore.setTypingUsers(roomId, const []);
      env.ctrl.typingNotifier.emit();
      await tester.pump();
    });

    testWidgets(
        'BUG-A2-18: mobile landscape keyboard height does not clobber portrait emoji drawer pref',
        (tester) async {
      tester.view.physicalSize = const Size(844, 390); // Landscape!
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!land-kb:example.org';
      final env = await _setupController(
        tester,
        rooms: [_room(roomId)],
        messagesByRoom: {
          roomId: [_msg('\$m1', 'hi', roomId: roomId)],
        },
        selectRoomId: roomId,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(844, 390),
              viewInsets: EdgeInsets.only(bottom: 210),
            ),
            child: Scaffold(
              body: MobileTimelineView(
              controller: env.ctrl,
              onBack: () {},
              onOpenProfile: () {},
            ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getDouble('brisk_mobile_kb_height'),
        isNull,
        reason: 'Landscape keyboard height must not be saved as portrait keyboard height',
      );
    });

    testWidgets(
        'BUG-A2-18: mobile dispose unconditionally resets timeline scrolled-up state',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!mob-disp:example.org';
      final msgs = List<ChatMessage>.generate(
        50,
        (i) => _msg('\$m$i', 'Mobile msg $i', roomId: roomId, tsOffsetMs: i * 1000),
      );
      final env = await _setupController(
        tester,
        rooms: [_room(roomId)],
        messagesByRoom: {roomId: msgs},
        selectRoomId: roomId,
      );
      env.ctrl.isTimelineVisible = true;

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(
            body: MobileTimelineView(
              controller: env.ctrl,
              onBack: () {},
              onOpenProfile: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll up to mark room as scrolled up.
      await tester.drag(find.byType(ListView).first, const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(env.ctrl.isTimelineScrolledUp(roomId), isTrue);

      // Dispose MobileTimelineView while isTimelineVisible is STILL true.
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pumpAndSettle();

      expect(
        env.ctrl.isTimelineScrolledUp(roomId),
        isFalse,
        reason: 'MobileTimelineView.dispose must unconditionally reset scrolled-up state',
      );
    });

    testWidgets(
        'BUG-A2-24: mobile reactions use ReactionPop and FA call cards use Persian digits',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!mob-polish:example.org';
      final env = await _setupController(
        tester,
        rooms: [_room(roomId)],
        language: AppLanguage.fa,
        animationsEnabled: true,
        messagesByRoom: {
          roomId: [
            _msg(
              '\$m-react',
              'سلام',
              roomId: roomId,
              reactions: const [
                ReactionCount(key: '👍', count: 2, reactedByMe: true),
              ],
            ),
          ],
        },
        selectRoomId: roomId,
      );

      await tester.runAsync(() async {
        await env.ctrl.callHistoryStore.recordEntry(
          CallHistoryEntry(
            id: 'call-fa-1',
            roomId: roomId,
            peerName: 'Alice',
            peerUserId: '@alice:example.org',
            isVideo: false,
            direction: CallDirection.incoming,
            outcome: CallOutcome.answered,
            timestampMs: 1735130005000,
            durationSeconds: 65,
          ),
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(
            body: MobileTimelineView(
              controller: env.ctrl,
              onBack: () {},
              onOpenProfile: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byType(ReactionPop),
        findsAtLeastNWidgets(1),
        reason: 'Mobile reaction pills must be wrapped in ReactionPop',
      );
      expect(
        find.textContaining('۱:۰۵'),
        findsOneWidget,
        reason: 'Mobile call card duration must use Persian digits in FA',
      );
      expect(
        find.textContaining('1:05'),
        findsNothing,
        reason: 'Mobile call card duration must not show ASCII digits in FA',
      );
    });

    testWidgets(
        'BUG-A2-24: desktop call history card in FA uses Persian digits for duration & time',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!desk-call-fa:example.org';
      final env = await _setupController(
        tester,
        rooms: [_room(roomId)],
        language: AppLanguage.fa,
        messagesByRoom: {
          roomId: [_msg('\$m1', 'سلام', roomId: roomId)],
        },
        selectRoomId: roomId,
      );

      await tester.runAsync(() async {
        await env.ctrl.callHistoryStore.recordEntry(
          CallHistoryEntry(
            id: 'desk-call-fa-1',
            roomId: roomId,
            peerName: 'Alice',
            peerUserId: '@alice:example.org',
            isVideo: true,
            direction: CallDirection.outgoing,
            outcome: CallOutcome.answered,
            timestampMs: 1735130005000,
            durationSeconds: 125,
          ),
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(body: TimelinePane(controller: env.ctrl)),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('۲:۰۵'),
        findsOneWidget,
        reason: 'Desktop call card duration must use Persian digits in FA',
      );
      expect(find.textContaining('2:05'), findsNothing);
    });
  });
}

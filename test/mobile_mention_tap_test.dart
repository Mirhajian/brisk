import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/call_history_store.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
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

class _MentionMatrixService extends FakeMatrixService {
  _MentionMatrixService({
    required this.rooms,
    required this.messagesByRoom,
  });

  final List<RoomSummary> rooms;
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
  Future<List<RoomSummary>> loadRooms() async => List.from(rooms);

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
          userId: '@sara:example.org',
          displayName: 'Sara',
          powerLevel: 0,
          role: 'member',
        ),
      ];
}

Future<AppController> _createController(
  WidgetTester tester, {
  required List<ChatMessage> messages,
  AppLanguage language = AppLanguage.en,
}) async {
  SharedPreferences.setMockInitialValues({});
  const roomId = '!mentions:example.org';
  final matrix = _MentionMatrixService(
    rooms: const [
      RoomSummary(
        id: roomId,
        displayName: 'Design Team',
        lastMessage: '',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: 1000,
      ),
    ],
    messagesByRoom: {roomId: messages},
  );
  final dir = Directory.systemTemp.createTempSync('brisk_mention_tap_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));

  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    appLockService: _NoopLock(),
    callHistoryStore: CallHistoryStore(),
    storePathResolver: () async => dir.path,
  );
  ctrl.animationsEnabled = false;
  ctrl.language = language;
  await tester.runAsync(() async {
    await ctrl.login(
      homeserverUrl: 'https://example.org',
      username: 'me',
      password: 'password123',
    );
    await ctrl.selectRoom(roomId);
  });
  return ctrl;
}

ChatMessage _msg(String id, String body, {bool isOwn = false, int ts = 1000}) {
  return ChatMessage(
    id: id,
    roomId: '!mentions:example.org',
    senderId: isOwn ? '@me:example.org' : '@sara:example.org',
    senderName: isOwn ? 'Me' : 'Sara',
    body: body,
    timestampMs: 1700000000000 + ts,
    isOwn: isOwn,
    deliveryStatus: DeliveryStatus.sent,
  );
}

List<TextSpan> _collectTappableSpans(WidgetTester tester) {
  final out = <TextSpan>[];
  void visit(InlineSpan span) {
    if (span is TextSpan) {
      if (span.recognizer is TapGestureRecognizer) {
        out.add(span);
      }
      final children = span.children;
      if (children != null) {
        for (final child in children) {
          visit(child);
        }
      }
    }
  }

  for (final element in find.byType(RichText).evaluate()) {
    final richText = element.widget as RichText;
    visit(richText.text);
  }
  return out;
}

Future<void> _pumpMobile(
  WidgetTester tester,
  AppController ctrl, {
  ValueChanged<String>? onOpenUserProfile,
}) async {
  tester.view.physicalSize = const Size(390, 844);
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
          onOpenUserProfile: onOpenUserProfile,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BUG-A2-13 — Mobile @mention span tap wiring', () {
    testWidgets('tapping @sara and @sara:example.org invokes onOpenUserProfile',
        (tester) async {
      final opened = <String>[];
      final ctrl = await _createController(
        tester,
        messages: [
          _msg(r'$m1', 'Hey @sara please review this', ts: 1000),
          _msg(r'$m2', 'CC @sara:example.org on the spec', isOwn: true, ts: 2000),
        ],
      );
      await _pumpMobile(tester, ctrl, onOpenUserProfile: opened.add);

      final spans = _collectTappableSpans(tester);
      final shortMention = spans.where((s) => s.text == '@sara').toList();
      final fullMention =
          spans.where((s) => s.text == '@sara:example.org').toList();

      expect(shortMention, hasLength(1));
      expect(fullMention, hasLength(1));

      (shortMention.single.recognizer! as TapGestureRecognizer).onTap!();
      (fullMention.single.recognizer! as TapGestureRecognizer).onTap!();
      await tester.pumpAndSettle();

      expect(opened, ['@sara', '@sara:example.org']);
    });

    testWidgets(
        'Persian RTL mention strips isolate chars, multi-block and link coexistence work, emails/code ignored',
        (tester) async {
      final opened = <String>[];
      final ctrl = await _createController(
        tester,
        language: AppLanguage.fa,
        messages: [
          _msg(r'$m1', 'سلام @sara خوبی؟', ts: 1000),
          _msg(
            r'$m2',
            'Visit https://example.org/@notmention or mail sara@example.org or `@code` and ping @sara:example.org',
            ts: 2000,
          ),
          _msg(
            r'$m3',
            '```dart\nfinal x = "@inblock";\n```\nDone @sara',
            ts: 3000,
          ),
        ],
      );
      await _pumpMobile(tester, ctrl, onOpenUserProfile: opened.add);

      final spans = _collectTappableSpans(tester);
      // RTL isolate-wrapped @sara
      final rtlSara = spans
          .where((s) => (s.text ?? '').contains('@sara') && !(s.text ?? '').contains('example.org'))
          .toList();
      expect(rtlSara, hasLength(2)); // $m1 (RTL) + $m3 (multi-block)

      // Full mention alongside link/email/inline-code
      final fullMention = spans
          .where((s) => (s.text ?? '').contains('@sara:example.org'))
          .toList();
      expect(fullMention, hasLength(1));

      // Email, inline code, and code block mentions must NOT be tappable mentions
      expect(
        spans.where((s) => (s.text ?? '').contains('@code')),
        isEmpty,
      );
      expect(
        spans.where((s) => (s.text ?? '').contains('@inblock')),
        isEmpty,
      );

      for (final span in [...rtlSara, ...fullMention]) {
        (span.recognizer! as TapGestureRecognizer).onTap!();
      }
      await tester.pumpAndSettle();

      // Raw mention callbacks must NOT contain Unicode isolate characters
      expect(opened, ['@sara', '@sara', '@sara:example.org']);
      for (final raw in opened) {
        expect(raw.contains('\u2066'), isFalse);
        expect(raw.contains('\u2069'), isFalse);
      }
    });

    testWidgets('does not attach mention recognizers when onOpenUserProfile is null',
        (tester) async {
      final ctrl = await _createController(
        tester,
        messages: [
          _msg(r'$m1', 'Hello @sara', ts: 1000),
        ],
      );
      await _pumpMobile(tester, ctrl, onOpenUserProfile: null);

      final spans = _collectTappableSpans(tester);
      expect(spans.where((s) => (s.text ?? '').contains('@sara')), isEmpty);
    });
  });
}

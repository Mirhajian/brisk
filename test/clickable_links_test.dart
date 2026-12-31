import 'dart:io';

import 'package:brisk/core/link_launcher.dart';
import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/message_bubble.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'widget_test.dart' show FakeMatrixService;

class _NoopLock extends AppLockService {
  @override
  Future<void> initialize() async {}

  @override
  bool get isLocked => false;

  @override
  bool get isEnabled => false;
}

class _LinksMatrixService extends FakeMatrixService {
  _LinksMatrixService({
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
      userId: '@me:matrix.example.org',
      deviceId: 'LINKDEV',
      homeserverUrl: 'https://matrix.example.org',
      serverName: 'matrix.example.org',
      accessToken: 'test-token',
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

ChatMessage _msg(
  String id,
  String body, {
  bool isOwn = false,
  int tsOffsetMs = 0,
}) {
  return ChatMessage(
    id: id,
    roomId: '!links:matrix.example.org',
    senderId: isOwn ? '@me:matrix.example.org' : '@alice:matrix.example.org',
    senderName: isOwn ? 'Me' : 'Alice',
    body: body,
    timestampMs: 1700000000000 + tsOffsetMs,
    isOwn: isOwn,
    deliveryStatus: isOwn ? DeliveryStatus.sent : DeliveryStatus.read,
  );
}

List<TextSpan> _collectLinkSpans(WidgetTester tester) {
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

Future<AppController> _createMobileController(
  WidgetTester tester, {
  required List<ChatMessage> messages,
  required AppLanguage language,
}) async {
  const roomId = '!links:matrix.example.org';
  final matrix = _LinksMatrixService(
    rooms: [
      RoomSummary(
        id: roomId,
        displayName: 'Alice',
        lastMessage: messages.last.body,
        lastTimestampMs: messages.last.timestampMs,
        unreadCount: 0,
        isDirect: true,
        isEncrypted: true,
        isPinned: false,
        isAdminRoom: false,
        memberCount: 2,
      ),
    ],
    messagesByRoom: {roomId: messages},
  );
  final dir = Directory.systemTemp.createTempSync('brisk_links_');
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
    await ctrl.selectRoom(roomId);
  });
  return ctrl;
}

Widget _wrapDesktop(
  Widget child, {
  Brightness brightness = Brightness.light,
  AppStrings strings = const AppStrings(AppLanguage.en),
}) {
  return MaterialApp(
    theme: BriskTheme.build(brightness, BriskAccent.azure),
    home: Scaffold(
      body: Directionality(
        textDirection: strings.direction,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: child,
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<({Uri uri, LaunchMode mode})> launched;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    launched = [];
    BriskLinkLauncher.urlLauncherOverride = (uri, mode) async {
      launched.add((uri: uri, mode: mode));
      return true;
    };
  });

  tearDown(() {
    BriskLinkLauncher.urlLauncherOverride = null;
  });

  group('BriskLinkLauncher unit tests', () {
    test('parses and normalizes valid http, https, and bare www URLs', () {
      expect(
        BriskLinkLauncher.parseSafeUri('https://example.com/path?a=1&b=2#frag')
            .toString(),
        'https://example.com/path?a=1&b=2#frag',
      );
      expect(
        BriskLinkLauncher.parseSafeUri('http://example.org:8080/test')
            .toString(),
        'http://example.org:8080/test',
      );
      expect(
        BriskLinkLauncher.parseSafeUri('HTTPS://Example.COM/Path')?.scheme,
        'https',
      );
      expect(
        BriskLinkLauncher.parseSafeUri('www.example.com').toString(),
        'https://www.example.com',
      );
      expect(
        BriskLinkLauncher.parseSafeUri('www.example.com/docs?lang=fa')
            .toString(),
        'https://www.example.com/docs?lang=fa',
      );
    });

    test('preserves balanced parentheses and trims trailing punctuation', () {
      final matches = BriskLinkLauncher.findLinkMatches(
        'Wiki https://en.wikipedia.org/wiki/Matrix_(protocol). '
        'Also (see https://en.wikipedia.org/wiki/Matrix_(protocol)) and '
        'https://example.com/a, https://example.com/b; https://example.com/c! '
        'https://example.com/d? https://example.com/e] www.example.org/f،',
      );
      expect(
        matches.map((m) => m.normalizedUrl).toList(),
        [
          'https://en.wikipedia.org/wiki/Matrix_(protocol)',
          'https://en.wikipedia.org/wiki/Matrix_(protocol)',
          'https://example.com/a',
          'https://example.com/b',
          'https://example.com/c',
          'https://example.com/d',
          'https://example.com/e',
          'https://www.example.org/f',
        ],
      );
    });

    test('strictly rejects unsafe schemes and malformed URLs', () async {
      const unsafeInputs = [
        'javascript:alert(1)',
        'JAVASCRIPT:alert(1)',
        'file:///etc/passwd',
        'data:text/html,<script>alert(1)</script>',
        'tel:+15551234567',
        'intent://scan/#Intent;scheme=zxing;end',
        'mailto:alice@example.org',
        'ftp://example.com/file',
        'vbscript:msgbox(1)',
        'https:no-authority',
        'www.invalid',
        'https://example.com/has space',
        'https://example.com/\nnewline',
        '',
      ];
      for (final input in unsafeInputs) {
        expect(
          BriskLinkLauncher.parseSafeUri(input),
          isNull,
          reason: 'Expected parseSafeUri to reject "$input"',
        );
        expect(
          await BriskLinkLauncher.openExternal(input),
          isFalse,
          reason: 'Expected openExternal to reject "$input"',
        );
      }
      expect(launched, isEmpty);
    });

    test('does not match scheme-prefixed tricks or email domains', () {
      expect(
        BriskLinkLauncher.findLinkMatches('javascript:https://evil.example'),
        isEmpty,
      );
      expect(
        BriskLinkLauncher.findLinkMatches('data:https://evil.example'),
        isEmpty,
      );
      expect(
        BriskLinkLauncher.findLinkMatches('contact user@www.example.com'),
        isEmpty,
      );
    });

    test('openExternal launches with LaunchMode.externalApplication', () async {
      expect(await BriskLinkLauncher.openExternal('www.example.com/hi.'), isTrue);
      expect(launched, hasLength(1));
      expect(launched.single.uri.toString(), 'https://www.example.com/hi');
      expect(launched.single.mode, LaunchMode.externalApplication);
    });

    test('openExternal returns false when platform launcher throws', () async {
      BriskLinkLauncher.urlLauncherOverride = (uri, mode) async {
        throw StateError('launcher failed');
      };
      expect(await BriskLinkLauncher.openExternal('https://example.com'), isFalse);
    });

    test('matrix.to URL containing @ stays one match', () {
      final matches = BriskLinkLauncher.findLinkMatches(
        'Ping https://matrix.to/#/@alice:example.org please.',
      );
      expect(matches, hasLength(1));
      expect(
        matches.single.normalizedUrl,
        'https://matrix.to/#/@alice:example.org',
      );
    });
  });

  group('Desktop MessageBubble clickable links', () {
    testWidgets('EN: renders styled clickable links with click cursor and opens exact URIs',
        (tester) async {
      final msg = _msg(
        'm1',
        'Check https://en.wikipedia.org/wiki/Matrix_(protocol). '
        'Also http://example.org/docs, and www.example.com! '
        'Code `https://code.example` stays plain.',
        isOwn: false,
      );
      await tester.pumpWidget(
        _wrapDesktop(
          MessageBubble(
            message: msg,
            groupedWithPrev: false,
            strings: const AppStrings(AppLanguage.en),
          ),
          brightness: Brightness.light,
        ),
      );
      await tester.pump();

      final spans = _collectLinkSpans(tester);
      expect(spans, hasLength(3));
      expect(
        spans.map((s) => s.text).toList(),
        [
          'https://en.wikipedia.org/wiki/Matrix_(protocol)',
          'http://example.org/docs',
          'www.example.com',
        ],
      );
      for (final span in spans) {
        expect(span.mouseCursor, SystemMouseCursors.click);
        expect(span.style?.decoration, TextDecoration.underline);
        expect(span.style?.color, isNotNull);
        (span.recognizer! as TapGestureRecognizer).onTap!();
      }
      await tester.pump();

      expect(
        launched.map((e) => e.uri.toString()).toList(),
        [
          'https://en.wikipedia.org/wiki/Matrix_(protocol)',
          'http://example.org/docs',
          'https://www.example.com',
        ],
      );
      expect(
        launched.every((e) => e.mode == LaunchMode.externalApplication),
        isTrue,
      );

      // Real hit-test tap on the rendered inline URL span.
      launched.clear();
      await tester.tapOnText(find.textRange.ofSubstring('http://example.org/docs'));
      await tester.pump();
      expect(launched.single.uri.toString(), 'http://example.org/docs');

      // Tapping the link chip also opens the external browser.
      launched.clear();
      await tester.tap(find.text('en.wikipedia.org'));
      await tester.pump();
      expect(
        launched.single.uri.toString(),
        'https://en.wikipedia.org/wiki/Matrix_(protocol)',
      );
    });

    testWidgets('FA (RTL) dark own bubble: opens exact normalized URI and strips trailing punctuation',
        (tester) async {
      final msg = _msg(
        'm-fa',
        'این صفحه را ببین https://en.wikipedia.org/wiki/Matrix_(protocol)، و همچنین www.example.com.',
        isOwn: true,
      );
      await tester.pumpWidget(
        _wrapDesktop(
          MessageBubble(
            message: msg,
            groupedWithPrev: false,
            strings: const AppStrings(AppLanguage.fa),
          ),
          brightness: Brightness.dark,
          strings: const AppStrings(AppLanguage.fa),
        ),
      );
      await tester.pump();

      final spans = _collectLinkSpans(tester);
      expect(spans, hasLength(2));
      expect(
        spans[0].text,
        '\u2066https://en.wikipedia.org/wiki/Matrix_(protocol)\u2069',
      );
      expect(spans[1].text, '\u2066www.example.com\u2069');
      expect(spans[0].mouseCursor, SystemMouseCursors.click);
      expect(spans[0].style?.decoration, TextDecoration.underline);

      for (final span in spans) {
        (span.recognizer! as TapGestureRecognizer).onTap!();
      }
      await tester.pump();

      expect(
        launched.map((e) => e.uri.toString()).toList(),
        [
          'https://en.wikipedia.org/wiki/Matrix_(protocol)',
          'https://www.example.com',
        ],
      );
    });

    testWidgets('unsafe schemes are never clickable on desktop', (tester) async {
      final msg = _msg(
        'm-unsafe',
        'javascript:alert(1) file:///etc/passwd data:text/html,<p>x</p>',
      );
      await tester.pumpWidget(
        _wrapDesktop(
          MessageBubble(
            message: msg,
            groupedWithPrev: false,
            strings: const AppStrings(AppLanguage.en),
          ),
        ),
      );
      await tester.pump();

      expect(_collectLinkSpans(tester), isEmpty);
      expect(launched, isEmpty);
    });

    testWidgets('rebuilding with updated link disposes previous recognizer safely',
        (tester) async {
      await tester.pumpWidget(
        _wrapDesktop(
          MessageBubble(
            message: _msg('m-upd', 'First https://first.example'),
            groupedWithPrev: false,
            strings: const AppStrings(AppLanguage.en),
          ),
        ),
      );
      await tester.pump();
      expect(_collectLinkSpans(tester).single.text, 'https://first.example');

      await tester.pumpWidget(
        _wrapDesktop(
          MessageBubble(
            message: _msg('m-upd', 'Second https://second.example'),
            groupedWithPrev: false,
            strings: const AppStrings(AppLanguage.en),
          ),
        ),
      );
      await tester.pump();

      final span = _collectLinkSpans(tester).single;
      expect(span.text, 'https://second.example');
      (span.recognizer! as TapGestureRecognizer).onTap!();
      await tester.pump();
      expect(launched.single.uri.toString(), 'https://second.example');
    });

    testWidgets('matrix.to URL containing @ renders as single clickable link',
        (tester) async {
      final msg = _msg(
        'm-matrix',
        'Open https://matrix.to/#/@alice:example.org now.',
      );
      await tester.pumpWidget(
        _wrapDesktop(
          MessageBubble(
            message: msg,
            groupedWithPrev: false,
            strings: const AppStrings(AppLanguage.en),
          ),
        ),
      );
      await tester.pump();

      final spans = _collectLinkSpans(tester);
      expect(spans, hasLength(1));
      expect(spans.single.text, 'https://matrix.to/#/@alice:example.org');
      (spans.single.recognizer! as TapGestureRecognizer).onTap!();
      await tester.pump();
      expect(
        launched.single.uri.toString(),
        'https://matrix.to/#/@alice:example.org',
      );
    });
  });

  group('MobileTimelineView clickable links', () {
    testWidgets('EN: tapping inline links and link chip invokes launcher with normalized URIs',
        (tester) async {
      final ctrl = await _createMobileController(
        tester,
        language: AppLanguage.en,
        messages: [
          _msg(
            'mob-1',
            'Visit https://en.wikipedia.org/wiki/Matrix_(protocol). '
            'Also www.example.com, and javascript:alert(1) file:///etc/passwd data:text/html,hi',
            tsOffsetMs: 1000,
          ),
        ],
      );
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
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final spans = _collectLinkSpans(tester);
      expect(spans, hasLength(2));
      expect(
        spans.map((s) => s.text).toList(),
        [
          'https://en.wikipedia.org/wiki/Matrix_(protocol)',
          'www.example.com',
        ],
      );
      for (final span in spans) {
        expect(span.mouseCursor, SystemMouseCursors.click);
        expect(span.style?.decoration, TextDecoration.underline);
        (span.recognizer! as TapGestureRecognizer).onTap!();
      }
      await tester.pump();

      expect(
        launched.map((e) => e.uri.toString()).toList(),
        [
          'https://en.wikipedia.org/wiki/Matrix_(protocol)',
          'https://www.example.com',
        ],
      );
      expect(
        launched.every((e) => e.mode == LaunchMode.externalApplication),
        isTrue,
      );

      // Real hit-test tap on the rendered inline URL span.
      launched.clear();
      await tester.tapOnText(
        find.textRange.ofSubstring('https://en.wikipedia.org/wiki/Matrix_(protocol)'),
      );
      await tester.pump();
      expect(
        launched.single.uri.toString(),
        'https://en.wikipedia.org/wiki/Matrix_(protocol)',
      );

      launched.clear();
      await tester.tap(find.text('en.wikipedia.org'));
      await tester.pump();
      expect(
        launched.single.uri.toString(),
        'https://en.wikipedia.org/wiki/Matrix_(protocol)',
      );
    });

    testWidgets('FA (RTL): tapping inline links inside Persian message launches exact normalized URI',
        (tester) async {
      final ctrl = await _createMobileController(
        tester,
        language: AppLanguage.fa,
        messages: [
          _msg(
            'mob-fa',
            'سلام https://en.wikipedia.org/wiki/Matrix_(protocol). و www.example.com، ببین.',
            isOwn: true,
            tsOffsetMs: 2000,
          ),
        ],
      );
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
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

      final spans = _collectLinkSpans(tester);
      expect(spans, hasLength(2));
      expect(
        spans[0].text,
        '\u2066https://en.wikipedia.org/wiki/Matrix_(protocol)\u2069',
      );
      expect(spans[1].text, '\u2066www.example.com\u2069');
      for (final span in spans) {
        (span.recognizer! as TapGestureRecognizer).onTap!();
      }
      await tester.pump();

      expect(
        launched.map((e) => e.uri.toString()).toList(),
        [
          'https://en.wikipedia.org/wiki/Matrix_(protocol)',
          'https://www.example.com',
        ],
      );
    });
  });
}

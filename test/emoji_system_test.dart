import 'dart:async';
import 'dart:io';

import 'package:brisk/core/emoji/brisk_emoji.dart';
import 'package:brisk/core/emoji/emoji_catalog.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/mini_window_service.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/call_controller.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:brisk/ui/widgets/expression_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

const String _kTestManifest = '''
{
  "c": [
    ["Smileys & Emotion", "Smileys", "لبخند و احساسات"],
    ["People & Body", "People", "افراد و بدن"],
    ["Animals & Nature", "Nature", "طبیعت و حیوانات"],
    ["Food & Drink", "Food", "خوراک و نوشیدنی"],
    ["Travel & Places", "Travel", "سفر و مکان‌ها"],
    ["Activities", "Activities", "فعالیت‌ها"],
    ["Objects", "Objects", "اشیا"],
    ["Symbols", "Symbols", "نمادها"],
    ["Flags", "Flags", "پرچم‌ها"]
  ],
  "e": [
    ["😀", "1f600", "grinning face", "face grin happy", 0, null],
    ["❤️", "2764", "red heart", "heart love", 7, null],
    ["👍", "1f44d", "thumbs up", "hand ok like", 1, ["👍", "👍🏻", "👍🏼", "👍🏽", "👍🏾", "👍🏿"]],
    ["🚀", "1f680", "rocket", "space launch fast", 4, null]
  ]
}
''';

Widget _wrap({
  required Widget child,
  ThemeMode mode = ThemeMode.light,
  bool isRtl = false,
  Size size = const Size(390, 844),
  EdgeInsets viewInsets = EdgeInsets.zero,
}) {
  return MaterialApp(
    theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
    darkTheme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
    themeMode: mode,
    home: MediaQuery(
      data: MediaQueryData(size: size, viewInsets: viewInsets),
      child: Directionality(
        textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
        child: Scaffold(body: child),
      ),
    ),
  );
}

class _EmojiFakeMatrix extends FakeMatrixService {
  final _customRoomsCtrl = StreamController<List<RoomSummary>>.broadcast();
  List<RoomSummary> _customRooms = const [];

  void seedRooms(List<RoomSummary> rooms) {
    _customRooms = List<RoomSummary>.from(rooms);
    _customRoomsCtrl.add(_customRooms);
  }

  @override
  Stream<List<RoomSummary>> get roomsStream => _customRoomsCtrl.stream;

  @override
  Future<List<RoomSummary>> loadRooms() async => _customRooms;

  @override
  Future<void> startSync() async {}

  @override
  Future<void> dispose() async {
    await _customRoomsCtrl.close();
    await super.dispose();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BriskEmojiCatalog.instance.loadFromManifestJson(_kTestManifest);
    BriskEmoji.debugForceFluentEmoji = null;
  });

  tearDown(() {
    BriskEmoji.debugForceFluentEmoji = null;
  });

  group('BriskEmojiCatalog & canonicalization', () {
    test('strips FE0F variation selector and matches base + skin-tone glyphs', () {
      expect(canonicalizeEmojiKey('❤️'), '2764');
      expect(canonicalizeEmojiKey('👍🏽'), '1f44d-1f3fd');
      expect(
        BriskEmojiCatalog.instance.assetPathForGlyph('❤️'),
        'assets/emoji/2764.webp',
      );
      expect(
        BriskEmojiCatalog.instance.assetPathForGlyph('👍🏿'),
        'assets/emoji/1f44d-1f3ff.webp',
      );
    });

    test('supports English and Persian keyword search', () {
      final enHits = BriskEmojiCatalog.instance.search('rocket');
      expect(enHits.map((e) => e.unicode), contains('🚀'));

      final faHits = BriskEmojiCatalog.instance.search('قلب');
      expect(faHits.map((e) => e.unicode), contains('❤️'));

      final faSmile = BriskEmojiCatalog.instance.search('لبخند');
      expect(faSmile.map((e) => e.unicode), contains('😀'));
    });

    test('skin-tone helper always returns standard Unicode strings', () {
      final entry = BriskEmojiCatalog.instance.entryForGlyph('👍')!;
      expect(entry.supportsSkinTone, isTrue);
      expect(entry.forSkinTone(0), '👍');
      expect(entry.forSkinTone(3), '👍🏽');
      expect(entry.forSkinTone(5), '👍🏿');
    });
  });

  group('Apple native vs non-Apple Fluent emoji rendering', () {
    testWidgets('Apple path renders native Text with zero Image.asset widgets', (tester) async {
      BriskEmoji.debugForceFluentEmoji = false;
      await tester.pumpWidget(
        _wrap(child: const BriskEmojiText('Hello 😀❤️ world')),
      );
      expect(find.byType(Image), findsNothing);
      expect(find.text('Hello 😀❤️ world'), findsOneWidget);
    });

    testWidgets('Non-Apple path renders Fluent Image.asset glyphs inline', (tester) async {
      BriskEmoji.debugForceFluentEmoji = true;
      final spans = BriskEmojiSpanBuilder.buildSpans('Hi 😀 and ❤️!');
      expect(spans.whereType<WidgetSpan>().length, 2);

      // Plain emoji-free text takes fast single-span path.
      final plain = BriskEmojiSpanBuilder.buildSpans('Plain English و فارسی');
      expect(plain.length, 1);
      expect(plain.first, isA<TextSpan>());

      await tester.pumpWidget(
        _wrap(child: const BriskEmojiText('Hi 🚀!')),
      );
      expect(find.byType(Image), findsOneWidget);
    });
  });

  group('ExpressionPanel (Emoji + reserved Stickers empty state)', () {
    testWidgets('search, skin tones, recents, and standard Unicode output', (tester) async {
      BriskEmoji.debugForceFluentEmoji = false;
      final picked = <String>[];
      await tester.pumpWidget(
        _wrap(
          size: const Size(348, 520),
          child: ExpressionPanel(
            onSelectEmoji: picked.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open skin tone selector and pick Medium (index 3).
      await tester.tap(find.byKey(const ValueKey('emoji_skin_tone_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('emoji_skin_tone_bar')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('skin-tone-3')));
      await tester.pumpAndSettle();

      // Search "thumbs up" and pick it — must emit standard Unicode Medium tone!
      await tester.enterText(
        find.byKey(const ValueKey('emoji_search_input')),
        'thumbs',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('👍🏽'));
      await tester.pumpAndSettle();
      expect(picked, ['👍🏽']);

      // Recent tab shows the picked emoji.
      await tester.tap(find.byKey(const ValueKey('emoji_cat_recent')));
      await tester.pumpAndSettle();
      expect(find.text('👍🏽'), findsOneWidget);

      // Stickers tab mounts StickerPackStore with clean empty state when no packs are installed.
      await tester.tap(find.byKey(const ValueKey('expression_tab_btn_stickers')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('expression_tab_stickers')), findsOneWidget);
      expect(find.text('Stickers coming later'), findsOneWidget);
      expect(find.text('Import sticker pack'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
    });
  });

  group('Mobile emoji drawer sizing, small screens & landscape', () {
    Future<({AppController ctrl, _EmojiFakeMatrix matrix, CallController calls})>
        bootMobile(
      WidgetTester tester, {
      String roomId = '!dm1:example.org',
      bool isSaved = false,
    }) async {
      final matrix = _EmojiFakeMatrix();
      if (isSaved) {
        matrix.fakeSavedMessagesRoomId = roomId;
      }
      matrix.seedRooms([
        RoomSummary(
          id: roomId,
          displayName: isSaved ? 'Saved Messages' : 'Alice',
          lastMessage: '',
          unreadCount: 0,
          isDirect: true,
          isEncrypted: true,
          encryptionState: RoomEncryptionState.encrypted,
          isAdminRoom: false,
          isPinned: false,
          memberCount: isSaved ? 1 : 2,
        ),
      ]);
      final storage = InMemorySecureStorage();
      final ctrl = AppController(
        matrixService: matrix,
        secureStorage: storage,
        storePathResolver: () async =>
            '${Directory.systemTemp.path}/brisk_emoji_mobile_test',
        appLockService: AppLockService(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
          canEvaluateBiometrics: () async => false,
        ),
      );
      ctrl.animationsEnabled = false;
      await tester.runAsync(() async {
        await storage.saveSession(
          const SessionInfo(
            userId: '@me:example.org',
            deviceId: 'DEV1',
            homeserverUrl: 'https://example.org',
            serverName: 'example.org',
            accessToken: 'tok-emoji',
          ),
        );
        await ctrl.initialize();
        await ctrl.selectRoom(roomId);
      });
      final calls = CallController(
        matrixService: matrix,
        miniWindowService: NoopMiniWindowService(),
      );
      return (ctrl: ctrl, matrix: matrix, calls: calls);
    }

    testWidgets('portrait matches keyboard height (>= 320px) and expands on upward drag', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = await bootMobile(tester);
      addTearDown(() {
        env.calls.dispose();
        env.ctrl.dispose();
      });

      await tester.pumpWidget(
        _wrap(
          size: const Size(390, 844),
          child: MobileTimelineView(
            controller: env.ctrl,
            callController: env.calls,
            onBack: () {},
            onOpenProfile: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('mobile-emoji-btn')));
      await tester.pumpAndSettle();
      final drawer = find.byKey(const ValueKey('mobile-expression-drawer'));
      expect(drawer, findsOneWidget);
      final initialH = tester.getSize(drawer).height;
      expect(initialH, greaterThanOrEqualTo(320.0));

      // Drag upward on the handle to expand taller.
      final handleFinder = find.byKey(const ValueKey('expression_drag_handle'));
      await tester.drag(handleFinder, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(tester.getSize(drawer).height, greaterThan(initialH));
      expect(tester.takeException(), isNull);
    });

    testWidgets('zero overflow on small portrait (320x568) and landscape (844x390)', (tester) async {
      final env = await bootMobile(tester, roomId: '!saved-e:example.org', isSaved: true);
      addTearDown(() {
        env.calls.dispose();
        env.ctrl.dispose();
      });

      for (final sz in [const Size(320, 568), const Size(844, 390)]) {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          _wrap(
            size: sz,
            child: MobileTimelineView(
              controller: env.ctrl,
              callController: env.calls,
              onBack: () {},
              onOpenProfile: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('mobile-emoji-btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('mobile-expression-drawer')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'overflow at $sz');
        // Close before next size.
        await tester.tap(find.byKey(const ValueKey('mobile-emoji-btn')));
        await tester.pumpAndSettle();
      }
      tester.view.reset();
    });
  });
}

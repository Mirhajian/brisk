import 'dart:async';
import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/mini_window_service.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/call_controller.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/saved_messages_helpers.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:brisk/ui/timeline_pane.dart';
import 'package:brisk/ui/widgets/expression_panel.dart';
import 'package:brisk/ui/widgets/saved_messages_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

const _kSavedRoomId = '!saved-self:example.org';
const _kDmRoomId = '!dm-alice:example.org';
const _kGroupRoomId = '!grp-team:example.org';

class _SavedUiFakeMatrix extends FakeMatrixService {
  final _customRoomsCtrl = StreamController<List<RoomSummary>>.broadcast();
  final Map<String, StreamController<List<ChatMessage>>> _customMsgCtrls = {};
  List<RoomSummary> _customRooms = const [];
  final Map<String, List<ChatMessage>> _customMessages = {};

  void seedRooms(List<RoomSummary> rooms) {
    _customRooms = List<RoomSummary>.from(rooms);
    _customRoomsCtrl.add(_customRooms);
  }

  @override
  Future<void> startSync() async {}

  void seedMessages(String roomId, List<ChatMessage> messages) {
    _customMessages[roomId] = List<ChatMessage>.from(messages);
    _customMsgCtrls[roomId]?.add(_customMessages[roomId]!);
  }

  @override
  Stream<List<RoomSummary>> get roomsStream => _customRoomsCtrl.stream;

  @override
  Future<List<RoomSummary>> loadRooms() async => _customRooms;

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) =>
      (_customMsgCtrls[roomId] ??=
              StreamController<List<ChatMessage>>.broadcast())
          .stream;

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 120}) async =>
      _customMessages[roomId] ?? const [];

  @override
  Future<void> dispose() async {
    await _customRoomsCtrl.close();
    for (final c in _customMsgCtrls.values) {
      await c.close();
    }
    await super.dispose();
  }
}

RoomSummary _makeSavedRoom({List<String> pinnedIds = const []}) => RoomSummary(
      id: _kSavedRoomId,
      displayName: 'Saved Messages',
      lastMessage: 'Design note',
      unreadCount: 0,
      isDirect: true,
      isEncrypted: true,
      encryptionState: RoomEncryptionState.encrypted,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 1,
      pinnedEventIds: pinnedIds,
    );

RoomSummary _makeDmRoom() => RoomSummary(
      id: _kDmRoomId,
      displayName: 'Alice',
      lastMessage: 'Hello',
      unreadCount: 0,
      isDirect: true,
      isEncrypted: true,
      encryptionState: RoomEncryptionState.encrypted,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 2,
      directPeerUserId: '@alice:example.org',
    );

RoomSummary _makeGroupRoom() => RoomSummary(
      id: _kGroupRoomId,
      displayName: 'Design Team',
      lastMessage: 'Updated mockup',
      unreadCount: 0,
      isDirect: false,
      isEncrypted: true,
      encryptionState: RoomEncryptionState.encrypted,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 5,
    );

ChatMessage _msg({
  required String id,
  required String roomId,
  required String body,
  int ts = 1735130400000,
  bool isOwn = true,
  String? mediaKind,
  String? mediaFilename,
  String? mediaSourceJson,
}) =>
    ChatMessage(
      id: id,
      roomId: roomId,
      senderId: isOwn ? '@me:example.org' : '@alice:example.org',
      senderName: isOwn ? 'Me' : 'Alice',
      body: body,
      timestampMs: ts,
      isOwn: isOwn,
      isNotice: false,
      mediaKind: mediaKind,
      mediaFilename: mediaFilename,
      mediaSourceJson: mediaSourceJson,
    );

Widget _wrap({
  required Widget child,
  ThemeMode mode = ThemeMode.light,
  bool isRtl = false,
  Size size = const Size(1280, 800),
}) {
  return MaterialApp(
    theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
    darkTheme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
    themeMode: mode,
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: Directionality(
        textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
        child: Scaffold(body: child),
      ),
    ),
  );
}

Future<({AppController controller, _SavedUiFakeMatrix matrix, CallController calls})>
    _bootLoggedIn({
  required WidgetTester tester,
  required List<RoomSummary> rooms,
  required Map<String, List<ChatMessage>> messagesByRoom,
  String? savedRoomId = _kSavedRoomId,
  AppLanguage language = AppLanguage.en,
}) async {
  SharedPreferences.setMockInitialValues({});
  final matrix = _SavedUiFakeMatrix();
  final storage = InMemorySecureStorage();
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: storage,
    storePathResolver: () async =>
        '${Directory.systemTemp.path}/brisk_saved_ui_test',
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
  );
  ctrl.animationsEnabled = false;
  matrix.fakeSavedMessagesRoomId = savedRoomId;
  matrix.seedRooms(rooms);
  for (final e in messagesByRoom.entries) {
    matrix.seedMessages(e.key, e.value);
  }
  await tester.runAsync(() async {
    await storage.saveSession(
      const SessionInfo(
        userId: '@me:example.org',
        deviceId: 'DEV1',
        homeserverUrl: 'https://example.org',
        serverName: 'example.org',
        accessToken: 'tok-test',
      ),
    );
    await ctrl.initialize();
  });
  ctrl.language = language;
  final calls = CallController(
    matrixService: matrix,
    miniWindowService: NoopMiniWindowService(),
  );
  return (controller: ctrl, matrix: matrix, calls: calls);
}

void main() {
  group('saved_messages_helpers', () {
    test('normalizeSavedTag strips hashes, lowercases, trims, caps at 48', () {
      expect(normalizeSavedTag('  #Design '), 'design');
      expect(normalizeSavedTag('##  پروژه '), 'پروژه');
      expect(normalizeSavedTag('   ###  '), '');
      expect(normalizeSavedTag('#${'a' * 80}').length, maxSavedTagChars);
    });

    test('normalizeSavedTags deduplicates and caps at 20', () {
      final list = normalizeSavedTags(['#Work', 'work', 'design', '']);
      expect(list, ['work', 'design']);
      final many = List.generate(30, (i) => 't$i');
      expect(normalizeSavedTags(many).length, maxSavedTagsPerMessage);
    });

    test('extractSavedHashtags supports Latin & Persian and ignores URL fragments', () {
      final tags = extractSavedHashtags(
        'Check https://example.org/docs#section and #Design plus #برنامه_نویسی',
      );
      expect(tags, ['design', 'برنامه_نویسی']);
      expect(tags.contains('section'), isFalse);
    });

    test('extractSavedUrls strips trailing punctuation and deduplicates', () {
      final urls = extractSavedUrls(
        'See https://brisk.app/guide, and https://example.org/a. Also https://brisk.app/guide!',
      );
      expect(urls, ['https://brisk.app/guide', 'https://example.org/a']);
    });

    test('effectiveTagsForSavedMessage respects empty tombstone override', () {
      final msg = _msg(id: '\$m1', roomId: _kSavedRoomId, body: 'Hello #inline');
      expect(effectiveTagsForSavedMessage(msg, const {}), ['inline']);
      expect(
        effectiveTagsForSavedMessage(msg, const {'\$m1': []}),
        isEmpty,
        reason: 'Explicit empty tombstone must suppress inline #hashtags',
      );
      expect(
        effectiveTagsForSavedMessage(msg, const {'\$m1': ['encrypted']}),
        ['encrypted'],
      );
    });
  });

  group('SavedMessagesPanel', () {
    testWidgets('shows 5 tabs, zero call/member/invite/leave/block actions, jumps to pinned', (tester) async {
      String? jumpedId;
      String? filteredTag;
      ChatMessage? unpinned;

      final notePinned = _msg(
        id: '\$pin1',
        roomId: _kSavedRoomId,
        body: 'Important architecture link https://brisk.app/spec.',
        ts: 1735130500000,
      );
      final fileMsg = _msg(
        id: '\$file1',
        roomId: _kSavedRoomId,
        body: 'contract.pdf',
        mediaKind: 'file',
        mediaFilename: 'contract.pdf',
        ts: 1735130400000,
      );
      final mediaMsg = _msg(
        id: '\$img1',
        roomId: _kSavedRoomId,
        body: 'sketch.png',
        mediaKind: 'image',
        mediaFilename: 'sketch.png',
        ts: 1735130300000,
      );

      await tester.pumpWidget(
        _wrap(
          child: SavedMessagesPanel(
            room: _makeSavedRoom(pinnedIds: const ['\$pin1']),
            messages: [notePinned, fileMsg, mediaMsg],
            tagOverrides: const {'\$pin1': ['work', 'طراحی']},
            activeTagFilter: null,
            strings: const AppStrings(AppLanguage.en),
            onBack: () {},
            onJumpToEvent: (id) => jumpedId = id,
            onFilterByTag: (t) => filteredTag = t,
            onClearTagFilter: () {},
            onUnpinMessage: (m) => unpinned = m,
          ),
        ),
      );

      expect(find.byKey(const ValueKey('saved-tab-media')), findsOneWidget);
      expect(find.byKey(const ValueKey('saved-tab-files')), findsOneWidget);
      expect(find.byKey(const ValueKey('saved-tab-links')), findsOneWidget);
      expect(find.byKey(const ValueKey('saved-tab-tags')), findsOneWidget);
      expect(find.byKey(const ValueKey('saved-tab-pinned')), findsOneWidget);

      // Zero call, member, invite, leave, block, or mute controls.
      expect(find.byIcon(LucideIcons.phone), findsNothing);
      expect(find.byIcon(LucideIcons.video), findsNothing);
      expect(find.textContaining('member'), findsNothing);
      expect(find.textContaining('Invite'), findsNothing);
      expect(find.textContaining('Leave'), findsNothing);
      expect(find.textContaining('Block'), findsNothing);
      expect(find.textContaining('Mute'), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);

      // Links tab extracts URL cleanly.
      await tester.tap(find.byKey(const ValueKey('saved-tab-links')));
      await tester.pumpAndSettle();
      expect(find.text('https://brisk.app/spec'), findsOneWidget);

      // Files tab lists contract.pdf.
      await tester.tap(find.byKey(const ValueKey('saved-tab-files')));
      await tester.pumpAndSettle();
      expect(find.text('contract.pdf'), findsOneWidget);

      // Tags tab shows encrypted tag chips and triggers filter.
      await tester.tap(find.byKey(const ValueKey('saved-tab-tags')));
      await tester.pumpAndSettle();
      expect(find.text('#work'), findsOneWidget);
      expect(find.text('#طراحی'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('saved-tag-chip-work')));
      expect(filteredTag, 'work');

      // Pinned tab jumps to message and supports unpin.
      await tester.tap(find.byKey(const ValueKey('saved-tab-pinned')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('saved-pinned-item-\$pin1')));
      expect(jumpedId, '\$pin1');
      await tester.tap(find.byIcon(LucideIcons.pinOff));
      expect(unpinned?.id, '\$pin1');
    });

    testWidgets('FA RTL dark mode uses Persian digits and zero blur/overflow', (tester) async {
      await tester.pumpWidget(
        _wrap(
          mode: ThemeMode.dark,
          isRtl: true,
          size: const Size(390, 844),
          child: SavedMessagesPanel(
            room: _makeSavedRoom(pinnedIds: const ['\$p1']),
            messages: [
              _msg(id: '\$p1', roomId: _kSavedRoomId, body: 'یادداشت #مهم'),
            ],
            tagOverrides: const {},
            activeTagFilter: 'مهم',
            strings: const AppStrings(AppLanguage.fa),
            onBack: () {},
            onJumpToEvent: (_) {},
            onFilterByTag: (_) {},
            onClearTagFilter: () {},
            onUnpinMessage: (_) {},
            initialTab: SavedMessagesTab.tags,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('فضای شخصی رمزنگاری‌شده'), findsOneWidget);
      expect(find.text('#مهم'), findsOneWidget);
      expect(find.text('۱'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('showSavedTagsEditorDialog adds, removes, and returns normalized tags', (tester) async {
      List<String>? result;
      await tester.pumpWidget(
        _wrap(
          child: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                result = await showSavedTagsEditorDialog(
                  ctx,
                  initialTags: const ['old'],
                  suggestions: const ['design', 'work'],
                  isRtl: false,
                  previewText: 'Sample note',
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('saved-tag-input')), ' #Ideas ');
      await tester.tap(find.byKey(const ValueKey('saved-tag-add-btn')));
      await tester.pumpAndSettle();

      // Remove initial 'old' tag.
      final oldChip = tester.widget<InputChip>(
        find.byKey(const ValueKey('saved-editor-chip-old')),
      );
      oldChip.onDeleted?.call();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('saved-tag-save-btn')));
      await tester.pumpAndSettle();
      expect(result, ['ideas']);
    });
  });

  group('Desktop TimelinePane & Normal Chat Regression', () {
    testWidgets('Saved Messages hides calls/members, shows subtitle & tag filter', (tester) async {
      final saved = _makeSavedRoom(pinnedIds: const ['\$s1']);
      final dm = _makeDmRoom();
      final m1 = _msg(id: '\$s1', roomId: _kSavedRoomId, body: 'Alpha #alpha', ts: 1735130400000);
      final m2 = _msg(id: '\$s2', roomId: _kSavedRoomId, body: 'Beta note', ts: 1735130500000);
      final env = await _bootLoggedIn(
        tester: tester,
        rooms: [saved, dm],
        messagesByRoom: {
          _kSavedRoomId: [m1, m2],
          _kDmRoomId: [_msg(id: '\$d1', roomId: _kDmRoomId, body: 'Hi!', isOwn: false)],
        },
      );
      await tester.runAsync(() async {
        await env.controller.selectRoom(_kSavedRoomId);
        await env.controller.updateSavedMessageTags('\$s2', ['beta']);
      });

      await tester.pumpWidget(
        _wrap(
          child: ListenableBuilder(
            listenable: env.controller,
            builder: (_, _) => TimelinePane(
              controller: env.controller,
              callController: env.calls,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Encrypted personal space'), findsOneWidget);
      expect(find.textContaining('Private chat'), findsNothing);
      expect(find.byIcon(LucideIcons.phone), findsNothing);
      expect(find.byIcon(LucideIcons.video), findsNothing);
      expect(find.byIcon(LucideIcons.smile), findsOneWidget);

      // Filter by #alpha hides 'Beta note'.
      env.controller.setSavedTagFilter('alpha');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('saved-active-tag-bar')), findsOneWidget);
      expect(find.text('Alpha #alpha'), findsWidgets);
      expect(find.text('Beta note'), findsNothing);

      // Clear filter restores 'Beta note'.
      await tester.tap(find.byKey(const ValueKey('saved-clear-tag-filter')));
      await tester.pumpAndSettle();
      expect(find.text('Beta note'), findsOneWidget);

      env.calls.dispose();
      env.controller.dispose();
      await env.matrix.dispose();
    });

    testWidgets('Normal DM & Group keep call buttons and member count', (tester) async {
      final env = await _bootLoggedIn(
        tester: tester,
        rooms: [_makeSavedRoom(), _makeDmRoom(), _makeGroupRoom()],
        messagesByRoom: {
          _kDmRoomId: [_msg(id: '\$d1', roomId: _kDmRoomId, body: 'Hey!', isOwn: false)],
          _kGroupRoomId: [_msg(id: '\$g1', roomId: _kGroupRoomId, body: 'Group hi', isOwn: false)],
        },
      );
      await tester.runAsync(() => env.controller.selectRoom(_kDmRoomId));

      await tester.pumpWidget(
        _wrap(
          child: ListenableBuilder(
            listenable: env.controller,
            builder: (_, _) => TimelinePane(
              controller: env.controller,
              callController: env.calls,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(LucideIcons.phone), findsOneWidget);
      expect(find.byIcon(LucideIcons.video), findsOneWidget);
      expect(find.text('Private chat'), findsOneWidget);

      await tester.runAsync(() => env.controller.selectRoom(_kGroupRoomId));
      await tester.pumpAndSettle();
      expect(find.text('5 Members'), findsOneWidget);
      expect(find.byIcon(LucideIcons.phone), findsOneWidget);

      env.calls.dispose();
      env.controller.dispose();
      await env.matrix.dispose();
    });
  });

  group('MobileTimelineView Saved Messages & Emoji Drawer', () {
    testWidgets('Saved Messages shows encrypted space subtitle, no calls, opens ExpressionPanel', (tester) async {
      final env = await _bootLoggedIn(
        tester: tester,
        rooms: [_makeSavedRoom(pinnedIds: const ['\$s1']), _makeDmRoom()],
        messagesByRoom: {
          _kSavedRoomId: [
            _msg(id: '\$s1', roomId: _kSavedRoomId, body: 'Saved mobile note #idea'),
          ],
        },
      );
      await tester.runAsync(() => env.controller.selectRoom(_kSavedRoomId));

      await tester.pumpWidget(
        _wrap(
          size: const Size(390, 844),
          child: MobileTimelineView(
            controller: env.controller,
            callController: env.calls,
            onBack: () {},
            onOpenProfile: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Encrypted personal space'), findsOneWidget);
      expect(find.text('1 member'), findsNothing);
      expect(find.byIcon(LucideIcons.phone), findsNothing);
      expect(find.byIcon(LucideIcons.video), findsNothing);

      // Emoji/sticker button opens ExpressionPanel cleanly with zero overflow.
      await tester.tap(find.byKey(const ValueKey('mobile-emoji-btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-expression-drawer')), findsOneWidget);
      expect(find.byType(ExpressionPanel), findsOneWidget);
      expect(tester.takeException(), isNull);

      env.calls.dispose();
      env.controller.dispose();
      await env.matrix.dispose();
    });

    testWidgets('Mobile Saved Messages in FA RTL dark mode never shows ۱ عضو', (tester) async {
      final env = await _bootLoggedIn(
        tester: tester,
        rooms: [_makeSavedRoom()],
        messagesByRoom: {
          _kSavedRoomId: [
            _msg(id: '\$s1', roomId: _kSavedRoomId, body: 'یادداشت تستی #کار'),
          ],
        },
        language: AppLanguage.fa,
      );
      await tester.runAsync(() => env.controller.selectRoom(_kSavedRoomId));

      await tester.pumpWidget(
        _wrap(
          mode: ThemeMode.dark,
          isRtl: true,
          size: const Size(390, 844),
          child: MobileTimelineView(
            controller: env.controller,
            callController: env.calls,
            onBack: () {},
            onOpenProfile: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('فضای شخصی رمزنگاری‌شده'), findsOneWidget);
      expect(find.text('۱ عضو'), findsNothing);
      expect(find.byKey(const ValueKey('mobile-emoji-btn')), findsOneWidget);
      expect(find.byIcon(LucideIcons.phone), findsNothing);
      expect(tester.takeException(), isNull);

      env.calls.dispose();
      env.controller.dispose();
      await env.matrix.dispose();
    });
  });
}

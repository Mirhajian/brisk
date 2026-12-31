import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:brisk/ui/timeline_pane.dart';
import 'package:brisk/ui/widgets/brisk_icons.dart';
import 'package:brisk/ui/widgets/location_contact_widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

final Uint8List _transparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class _FakeOfflineTileProvider extends TileProvider {
  _FakeOfflineTileProvider();

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return MemoryImage(_transparentPng);
  }
}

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

  final List<RoomSummary> roomsFixture;
  final Map<String, List<ChatMessage>> messagesByRoom;

  final List<String> createdDmUserIds = [];
  final List<({String roomId, String body, String? replyTo})> sentSilentTexts =
      [];
  final List<({String roomId, double lat, double lon, String label})>
      sentLocations = [];
  final List<({String roomId, String contactUserId, String displayName})>
      sentContacts = [];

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
      deviceId: 'FEATDEV',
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
        RoomMember(
          userId: '@sara:example.org',
          displayName: 'Sara',
          powerLevel: 0,
          role: 'member',
        ),
      ];

  @override
  Future<String> createDm(String userId) async {
    createdDmUserIds.add(userId);
    final dmRoomId = '!dm-${createdDmUserIds.length}:example.org';
    roomsFixture.add(
      RoomSummary(
        id: dmRoomId,
        displayName: userId,
        lastMessage: '',
        unreadCount: 0,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        directPeerUserId: userId,
      ),
    );
    return dmRoomId;
  }

  @override
  Future<String> sendSilentTextMessage({
    required String roomId,
    required String body,
    String? replyToEventId,
  }) async {
    sentSilentTexts.add((roomId: roomId, body: body, replyTo: replyToEventId));
    return '\$silent-${sentSilentTexts.length}';
  }

  @override
  Future<String> sendLocationMessage({
    required String roomId,
    required double latitude,
    required double longitude,
    required String label,
  }) async {
    sentLocations.add(
      (roomId: roomId, lat: latitude, lon: longitude, label: label),
    );
    return '\$loc-${sentLocations.length}';
  }

  @override
  Future<String> sendContactCard({
    required String roomId,
    required String contactUserId,
    required String displayName,
  }) async {
    sentContacts.add(
      (roomId: roomId, contactUserId: contactUserId, displayName: displayName),
    );
    return '\$contact-${sentContacts.length}';
  }
}

Future<({AppController ctrl, _FeaturesMatrixService matrix})> _setupEnv(
  WidgetTester tester, {
  required List<RoomSummary> rooms,
  required Map<String, List<ChatMessage>> messagesByRoom,
  String? selectRoomId,
  AppLanguage language = AppLanguage.en,
  bool animationsEnabled = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final matrix = _FeaturesMatrixService(
    roomsFixture: List<RoomSummary>.from(rooms),
    messagesByRoom: messagesByRoom,
  );
  final dir = Directory.systemTemp.createTempSync('brisk_stage_d_feats_');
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

RoomSummary _room(
  String id, {
  String name = 'Design Team',
  bool isDirect = false,
  int unreadCount = 0,
  String? ownLastReadEventId,
}) {
  return RoomSummary(
    id: id,
    displayName: name,
    lastMessage: 'hi',
    lastTimestampMs: 1735130000000,
    unreadCount: unreadCount,
    isDirect: isDirect,
    isEncrypted: true,
    isPinned: false,
    isAdminRoom: false,
    memberCount: isDirect ? 2 : 3,
    directPeerUserId: isDirect ? '@alice:example.org' : null,
    ownLastReadEventId: ownLastReadEventId,
  );
}

ChatMessage _msg(
  String id,
  String body, {
  String roomId = '!r1:example.org',
  String senderId = '@alice:example.org',
  String senderName = 'Alice',
  bool isOwn = false,
  int tsOffsetMs = 0,
  String? systemEventKind,
  bool isSilent = false,
  String? locationGeoUri,
  String? contactCardJson,
}) {
  return ChatMessage(
    id: id,
    roomId: roomId,
    senderId: isOwn ? '@me:example.org' : senderId,
    senderName: isOwn ? 'Me' : senderName,
    body: body,
    timestampMs: 1735130000000 + tsOffsetMs,
    isOwn: isOwn,
    systemEventKind: systemEventKind,
    isSilent: isSilent,
    locationGeoUri: locationGeoUri,
    contactCardJson: contactCardJson,
  );
}

List<ChatMessage> _fiveLifecycleNotices(String roomId) => [
      _msg(
        '\$lc1',
        'Sara',
        roomId: roomId,
        senderName: 'Sara',
        tsOffsetMs: 1000,
        systemEventKind: 'member_joined',
      ),
      _msg(
        '\$lc2',
        'Bob',
        roomId: roomId,
        senderName: 'Bob',
        tsOffsetMs: 2000,
        systemEventKind: 'member_left',
      ),
      _msg(
        '\$lc3',
        'Core Squad',
        roomId: roomId,
        senderName: 'Alice',
        tsOffsetMs: 3000,
        systemEventKind: 'room_renamed',
      ),
      _msg(
        '\$lc4',
        '',
        roomId: roomId,
        senderName: 'Alice',
        tsOffsetMs: 4000,
        systemEventKind: 'room_avatar_changed',
      ),
      _msg(
        '\$lc5',
        '',
        roomId: roomId,
        senderName: 'Alice',
        tsOffsetMs: 5000,
        systemEventKind: 'room_encryption_enabled',
      ),
    ];

void main() {
  group('Stage D Timeline Features — Desktop', () {
    testWidgets(
        '#16: renders all 5 lifecycle notices in EN and FA with zero BackdropFilter',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!desk-lc:example.org';
      final env = await _setupEnv(
        tester,
        rooms: [_room(roomId)],
        messagesByRoom: {roomId: _fiveLifecycleNotices(roomId)},
        selectRoomId: roomId,
        language: AppLanguage.en,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(body: TimelinePane(controller: env.ctrl)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byKey(const ValueKey('lifecycle-notice-\$lc1')), findsOneWidget);
      expect(find.byKey(const ValueKey('lifecycle-notice-\$lc2')), findsOneWidget);
      expect(find.byKey(const ValueKey('lifecycle-notice-\$lc3')), findsOneWidget);
      expect(find.byKey(const ValueKey('lifecycle-notice-\$lc4')), findsOneWidget);
      expect(find.byKey(const ValueKey('lifecycle-notice-\$lc5')), findsOneWidget);
      expect(find.text('Sara joined the room'), findsOneWidget);
      expect(find.text('Bob left the room'), findsOneWidget);
      expect(find.text('Alice renamed the room to "Core Squad"'), findsOneWidget);
      expect(find.text('Alice changed the room photo'), findsOneWidget);
      expect(find.text('End-to-end encryption enabled'), findsOneWidget);

      // Switch to FA and verify localized notices + zero BackdropFilter.
      env.ctrl.language = AppLanguage.fa;
      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(body: TimelinePane(controller: env.ctrl)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('Sara به گفتگو پیوست'), findsOneWidget);
      expect(find.text('Bob گفتگو را ترک کرد'), findsOneWidget);
      expect(find.text('Alice نام گفتگو را به «Core Squad» تغییر داد'), findsOneWidget);
      expect(find.text('Alice تصویر گفتگو را تغییر داد'), findsOneWidget);
      expect(find.text('رمزنگاری سرتاسری فعال شد'), findsOneWidget);
    });

    testWidgets(
        '#20a: desktop in-stream typing indicator reacts to typingNotifier and honors Reduce Motion',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!desk-typing:example.org';
      final env = await _setupEnv(
        tester,
        rooms: [_room(roomId)],
        messagesByRoom: {
          roomId: [_msg('\$m1', 'hello', roomId: roomId)],
        },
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

      expect(find.byKey(const ValueKey('desktop-instream-typing')), findsNothing);

      env.ctrl.presenceStore.setTypingUsers(roomId, const ['@alice:example.org']);
      env.ctrl.typingNotifier.emit();
      // With disableAnimations: true, pumpAndSettle must complete immediately (no repeat ticker).
      await tester.pumpAndSettle();

      final pillFinder = find.byKey(const ValueKey('desktop-instream-typing'));
      expect(pillFinder, findsOneWidget);
      expect(
        find.descendant(of: pillFinder, matching: find.byType(BriskTypingDots)),
        findsOneWidget,
        reason: 'Reduced motion must render static BriskTypingDots',
      );
      expect(find.text('Alice is typing…'), findsAtLeastNWidgets(1));
      expect(find.byType(BackdropFilter), findsNothing);

      // Clear typing to clean up PresenceStore expiry timer.
      env.ctrl.presenceStore.setTypingUsers(roomId, const []);
      env.ctrl.typingNotifier.emit();
      await tester.pumpAndSettle();
      expect(pillFinder, findsNothing);
    });

    testWidgets(
        '#20a: desktop unread @mention FAB shows localized count (EN/FA) and jumps to mention',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!desk-mention:example.org';
      final msgs = <ChatMessage>[
        _msg('\$m0', 'Earlier message', roomId: roomId, tsOffsetMs: 0),
        _msg('\$m1', 'Hey @me please review PR 1', roomId: roomId, tsOffsetMs: 1000),
        _msg('\$m2', 'Normal chatter', roomId: roomId, tsOffsetMs: 2000),
        _msg('\$m3', 'Ping @me:example.org again', roomId: roomId, tsOffsetMs: 3000),
      ];
      final env = await _setupEnv(
        tester,
        rooms: [
          _room(
            roomId,
            unreadCount: 3,
            ownLastReadEventId: '\$m0',
          ),
        ],
        messagesByRoom: {roomId: msgs},
        selectRoomId: roomId,
        language: AppLanguage.fa,
        animationsEnabled: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(body: TimelinePane(controller: env.ctrl)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final fabFinder = find.byKey(const ValueKey('desktop-unread-mention-fab'));
      expect(fabFinder, findsOneWidget);
      expect(
        find.descendant(of: fabFinder, matching: find.text('۲')),
        findsOneWidget,
        reason: 'Badge count must localize 2 -> ۲ in Persian',
      );
      expect(find.byType(BackdropFilter), findsNothing);

      // Tap once -> jumps to first mention and decrements badge to ۱.
      await tester.tap(fabFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        find.descendant(of: fabFinder, matching: find.text('۱')),
        findsOneWidget,
      );

      // Tap second time -> visits last mention and hides FAB.
      await tester.tap(fabFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1100));
      expect(fabFinder, findsNothing);
    });

    testWidgets(
        '#21 & #22a: desktop Location & Contact bubbles, DM callback, silent indicator, attach & silent send',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!desk-rich:example.org';
      const contactJson =
          '{"userId":"@sara:example.org","displayName":"Sara Ahmadi"}';
      final env = await _setupEnv(
        tester,
        rooms: [_room(roomId)],
        messagesByRoom: {
          roomId: [
            _msg(
              '\$loc1',
              'Azadi Tower',
              roomId: roomId,
              tsOffsetMs: 1000,
              locationGeoUri: 'geo:35.6997,51.3380',
            ),
            _msg(
              '\$cnt1',
              'Sara Ahmadi (@sara:example.org)',
              roomId: roomId,
              tsOffsetMs: 2000,
              contactCardJson: contactJson,
            ),
            _msg(
              '\$sil1',
              'Quiet heads-up',
              roomId: roomId,
              tsOffsetMs: 3000,
              isOwn: true,
              isSilent: true,
            ),
          ],
        },
        selectRoomId: roomId,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(
            body: TimelinePane(
              controller: env.ctrl,
              mapTileProvider: _FakeOfflineTileProvider(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(BriskLocationBubble), findsOneWidget);
      expect(find.text('Azadi Tower'), findsOneWidget);
      expect(find.byType(BriskContactCardBubble), findsOneWidget);
      expect(find.text('Sara Ahmadi'), findsOneWidget);

      // Silent indicator icon + tooltip.
      final silentIcon = find.byKey(const ValueKey('silent-indicator-\$sil1'));
      expect(silentIcon, findsOneWidget);
      expect(tester.widget<Icon>(silentIcon).icon, LucideIcons.bellOff);
      expect(find.byTooltip('Sent silently'), findsOneWidget);

      // Attachment menu contains Share location & Share contact.
      await tester.tap(find.byKey(const ValueKey('desktop-attach-menu-btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('desktop-attach-location-menu-item')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('desktop-attach-contact-menu-item')),
        findsOneWidget,
      );
      expect(find.text('Share location'), findsOneWidget);
      expect(find.text('Share contact'), findsOneWidget);
      // Dismiss popup menu.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Type text and secondary-click Send button -> "Send silently" calls sendSilentTextMessage.
      await tester.enterText(find.byType(TextField).last, 'Midnight update');
      await tester.pump();
      final sendBtn = find.byKey(const ValueKey('btn-send'));
      expect(sendBtn, findsOneWidget);
      await tester.tap(sendBtn, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      final sendSilentItem =
          find.byKey(const ValueKey('desktop-send-silently-item'));
      expect(sendSilentItem, findsOneWidget);
      await tester.tap(sendSilentItem);
      await tester.pumpAndSettle();
      expect(env.matrix.sentSilentTexts.length, 1);
      expect(env.matrix.sentSilentTexts.first.body, 'Midnight update');

      // Tap Contact Card "Message" button -> triggers DM creation for @sara:example.org.
      await tester.tap(find.text('Message'));
      await tester.pumpAndSettle();
      expect(env.matrix.createdDmUserIds, ['@sara:example.org']);
    });
  });

  group('Stage D Timeline Features — Mobile', () {
    testWidgets(
        '#16: mobile renders all 5 lifecycle notices in EN and FA with zero BackdropFilter',
        (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!mob-lc:example.org';
      final env = await _setupEnv(
        tester,
        rooms: [_room(roomId)],
        messagesByRoom: {roomId: _fiveLifecycleNotices(roomId)},
        selectRoomId: roomId,
        language: AppLanguage.en,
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

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byKey(const ValueKey('mobile-lifecycle-notice-\$lc1')), findsOneWidget);
      expect(find.byKey(const ValueKey('mobile-lifecycle-notice-\$lc2')), findsOneWidget);
      expect(find.byKey(const ValueKey('mobile-lifecycle-notice-\$lc3')), findsOneWidget);
      expect(find.byKey(const ValueKey('mobile-lifecycle-notice-\$lc4')), findsOneWidget);
      expect(find.byKey(const ValueKey('mobile-lifecycle-notice-\$lc5')), findsOneWidget);
      expect(find.text('Sara joined the room'), findsOneWidget);
      expect(find.text('Bob left the room'), findsOneWidget);
      expect(find.text('Alice renamed the room to "Core Squad"'), findsOneWidget);
      expect(find.text('Alice changed the room photo'), findsOneWidget);
      expect(find.text('End-to-end encryption enabled'), findsOneWidget);

      env.ctrl.language = AppLanguage.fa;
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

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('Sara به گفتگو پیوست'), findsOneWidget);
      expect(find.text('Bob گفتگو را ترک کرد'), findsOneWidget);
      expect(find.text('Alice نام گفتگو را به «Core Squad» تغییر داد'), findsOneWidget);
      expect(find.text('Alice تصویر گفتگو را تغییر داد'), findsOneWidget);
      expect(find.text('رمزنگاری سرتاسری فعال شد'), findsOneWidget);
    });

    testWidgets(
        '#20a: mobile in-stream typing indicator reacts to typingNotifier and honors Reduce Motion',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!mob-typing:example.org';
      final env = await _setupEnv(
        tester,
        rooms: [_room(roomId)],
        messagesByRoom: {
          roomId: [_msg('\$m1', 'hello', roomId: roomId)],
        },
        selectRoomId: roomId,
        animationsEnabled: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              disableAnimations: true,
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
      expect(find.byKey(const ValueKey('mobile-instream-typing')), findsNothing);

      env.ctrl.presenceStore.setTypingUsers(roomId, const ['@alice:example.org']);
      env.ctrl.typingNotifier.emit();
      await tester.pumpAndSettle();

      final pillFinder = find.byKey(const ValueKey('mobile-instream-typing'));
      expect(pillFinder, findsOneWidget);
      expect(
        find.descendant(of: pillFinder, matching: find.byType(BriskTypingDots)),
        findsOneWidget,
      );
      expect(find.byType(BackdropFilter), findsNothing);

      env.ctrl.presenceStore.setTypingUsers(roomId, const []);
      env.ctrl.typingNotifier.emit();
      await tester.pumpAndSettle();
      expect(pillFinder, findsNothing);
    });

    testWidgets(
        '#20a: mobile unread @mention FAB displays Persian badge count and jumps on tap',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!mob-mention:example.org';
      final msgs = <ChatMessage>[
        _msg('\$m0', 'Old message', roomId: roomId, tsOffsetMs: 0),
        _msg('\$m1', 'Hi @me check this', roomId: roomId, tsOffsetMs: 1000),
        _msg('\$m2', 'Also @room notice', roomId: roomId, tsOffsetMs: 2000),
      ];
      final env = await _setupEnv(
        tester,
        rooms: [
          _room(roomId, unreadCount: 2, ownLastReadEventId: '\$m0'),
        ],
        messagesByRoom: {roomId: msgs},
        selectRoomId: roomId,
        language: AppLanguage.fa,
        animationsEnabled: true,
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
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final fabFinder = find.byKey(const ValueKey('mobile-unread-mention-fab'));
      expect(fabFinder, findsOneWidget);
      expect(
        find.descendant(of: fabFinder, matching: find.text('۲')),
        findsOneWidget,
      );
      expect(find.byType(BackdropFilter), findsNothing);

      await tester.tap(fabFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        find.descendant(of: fabFinder, matching: find.text('۱')),
        findsOneWidget,
      );

      await tester.tap(fabFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1100));
      expect(fabFinder, findsNothing);
    });

    testWidgets(
        '#21 & #22a: mobile Location & Contact bubbles, DM callback, silent indicator, attach sheet & silent send',
        (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const roomId = '!mob-rich:example.org';
      const contactJson =
          '{"userId":"@sara:example.org","displayName":"Sara Ahmadi"}';
      final env = await _setupEnv(
        tester,
        rooms: [_room(roomId)],
        messagesByRoom: {
          roomId: [
            _msg(
              '\$mloc1',
              'Milad Tower',
              roomId: roomId,
              tsOffsetMs: 1000,
              locationGeoUri: 'geo:35.7448,51.3753',
            ),
            _msg(
              '\$mcnt1',
              'Sara Ahmadi (@sara:example.org)',
              roomId: roomId,
              tsOffsetMs: 2000,
              contactCardJson: contactJson,
            ),
            _msg(
              '\$msil1',
              'Quiet mobile note',
              roomId: roomId,
              tsOffsetMs: 3000,
              isOwn: true,
              isSilent: true,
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
              mapTileProvider: _FakeOfflineTileProvider(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(BriskLocationBubble), findsOneWidget);
      expect(find.text('Milad Tower'), findsOneWidget);
      expect(find.byType(BriskContactCardBubble), findsOneWidget);
      expect(find.text('Sara Ahmadi'), findsOneWidget);

      final silentIcon =
          find.byKey(const ValueKey('mobile-silent-indicator-\$msil1'));
      expect(silentIcon, findsOneWidget);
      expect(tester.widget<Icon>(silentIcon).icon, LucideIcons.bellOff);
      expect(find.byTooltip('Sent silently'), findsOneWidget);

      // Attachment sheet contains Share location & Share contact.
      await tester.tap(find.byKey(const ValueKey('mobile-attach-btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mobile-attach-location')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('mobile-attach-contact')),
        findsOneWidget,
      );
      expect(find.text('Share location'), findsOneWidget);
      expect(find.text('Share contact'), findsOneWidget);
      // Dismiss bottom sheet.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Enter text and long-press mobile send button -> "Send silently" calls sendSilentTextMessage.
      await tester.enterText(find.byType(TextField).last, 'Quiet mobile ping');
      await tester.pump();
      final sendBtn = find.byKey(const ValueKey('mobile-btn-send'));
      expect(sendBtn, findsOneWidget);
      await tester.longPress(sendBtn);
      await tester.pumpAndSettle();
      final silentMenu = find.byKey(const ValueKey('mobile-send-silently-item'));
      expect(silentMenu, findsOneWidget);
      await tester.tap(silentMenu);
      await tester.pumpAndSettle();
      expect(env.matrix.sentSilentTexts.length, 1);
      expect(env.matrix.sentSilentTexts.first.body, 'Quiet mobile ping');

      // Tap Contact Card "Message" button -> opens DM for @sara:example.org.
      await tester.tap(find.text('Message'));
      await tester.pumpAndSettle();
      expect(env.matrix.createdDmUserIds, ['@sara:example.org']);
    });
  });
}

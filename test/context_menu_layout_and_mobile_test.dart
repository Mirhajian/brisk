import 'dart:math' as math;

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/chat_list_pane.dart';
import 'package:brisk/ui/design/design_system.dart';
import 'package:brisk/ui/message_bubble.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:brisk/ui/timeline_pane.dart';
import 'package:brisk/ui/widgets/account_switcher_popover.dart';
import 'package:brisk/ui/widgets/mention_hover_card.dart';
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

class _MenuTestMatrix extends FakeMatrixService {
  _MenuTestMatrix({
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
      userId: '@me:matrix.example.org',
      deviceId: 'TESTDEV',
      homeserverUrl: 'https://matrix.example.org',
      serverName: 'matrix.example.org',
      accessToken: 'test-token',
    );
  }

  @override
  Future<List<RoomSummary>> loadRooms() async => roomsFixture;

  @override
  Future<List<ChatMessage>> loadMessages(
    String roomId, {
    int limit = 80,
  }) async =>
      messagesByRoom[roomId] ?? const <ChatMessage>[];

  @override
  Future<List<RoomMember>> loadRoomMembers(String roomId) async => const [
        RoomMember(
          userId: '@me:matrix.example.org',
          displayName: 'Alex',
          powerLevel: 50,
          role: 'moderator',
        ),
        RoomMember(
          userId: '@sara:matrix.example.org',
          displayName: 'Sara Ahmadi',
          powerLevel: 0,
          role: 'member',
        ),
        RoomMember(
          userId: '@amir:matrix.example.org',
          displayName: 'Amir Karimi',
          powerLevel: 0,
          role: 'member',
        ),
      ];
}

Future<AppController> _buildController(
  WidgetTester tester, {
  required List<RoomSummary> rooms,
  required Map<String, List<ChatMessage>> messagesByRoom,
  required String selectRoomId,
  AppLanguage language = AppLanguage.en,
}) async {
  final matrix = _MenuTestMatrix(
    roomsFixture: rooms,
    messagesByRoom: messagesByRoom,
  );
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    appLockService: _NoopLock(),
    storePathResolver: () async => '/tmp/brisk_ctx_menu_test',
  );
  ctrl.animationsEnabled = false;
  ctrl.language = language;
  await tester.runAsync(() async {
    await ctrl.login(
      homeserverUrl: 'https://matrix.example.org',
      username: 'alex',
      password: 'password123',
    );
    await ctrl.selectRoom(selectRoomId);
  });
  return ctrl;
}

void _expectRectInsideSafeBounds(
  Rect rect,
  Size viewport, {
  EdgeInsets safePadding = const EdgeInsets.all(12.0),
  String? reason,
}) {
  const eps = 0.5;
  expect(
    rect.left,
    greaterThanOrEqualTo(safePadding.left - eps),
    reason: '${reason ?? ''} left ${rect.left} < ${safePadding.left}',
  );
  expect(
    rect.top,
    greaterThanOrEqualTo(safePadding.top - eps),
    reason: '${reason ?? ''} top ${rect.top} < ${safePadding.top}',
  );
  expect(
    rect.right,
    lessThanOrEqualTo(viewport.width - safePadding.right + eps),
    reason:
        '${reason ?? ''} right ${rect.right} > ${viewport.width - safePadding.right}',
  );
  expect(
    rect.bottom,
    lessThanOrEqualTo(viewport.height - safePadding.bottom + eps),
    reason:
        '${reason ?? ''} bottom ${rect.bottom} > ${viewport.height - safePadding.bottom}',
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('BUG 5 — BriskAnchoredOverlayLayoutDelegate & Desktop Menus', () {
    test('delegate flips and clamps strictly inside safe bounds at all 4 corners',
        () {
      const viewport = Size(600, 480);
      const safe = EdgeInsets.fromLTRB(12, 24, 12, 48);
      const child = Size(260, 320);

      final anchors = <Offset>[
        const Offset(0, 0),
        const Offset(600, 0),
        const Offset(0, 480),
        const Offset(600, 480),
        const Offset(590, 470),
      ];

      for (final anchor in anchors) {
        final d = BriskAnchoredOverlayLayoutDelegate(
          anchor: anchor,
          safePadding: safe,
        );
        final pos = d.getPositionForChild(viewport, child);
        final rect = pos & child;
        _expectRectInsideSafeBounds(
          rect,
          viewport,
          safePadding: safe,
          reason: 'anchor=$anchor',
        );
      }

      // preferAbove places above anchor when room exists, flips below near top.
      const aboveDelegate = BriskAnchoredOverlayLayoutDelegate(
        anchor: Offset(120, 400),
        safePadding: EdgeInsets.all(12),
        preferAbove: true,
      );
      final abovePos = aboveDelegate.getPositionForChild(
        viewport,
        const Size(200, 180),
      );
      expect(abovePos.dy, closeTo(220.0, 0.01));

      const nearTopDelegate = BriskAnchoredOverlayLayoutDelegate(
        anchor: Offset(120, 40),
        safePadding: EdgeInsets.all(12),
        preferAbove: true,
      );
      final nearTopPos = nearTopDelegate.getPositionForChild(
        viewport,
        const Size(200, 180),
      );
      expect(nearTopPos.dy, closeTo(40.0, 0.01));
    });

    testWidgets(
      'MessageBubble context menu stays on-screen across all 4 corners, 600x480, textScale 1.0/1.5/2.0, EN & FA',
      (tester) async {
        const viewport = Size(600, 480);
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final msg = ChatMessage(
          id: '\$m1',
          roomId: '!r:example.org',
          senderId: '@me:example.org',
          senderName: 'Alex',
          body: 'Context menu test message',
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          isOwn: true,
          deliveryStatus: DeliveryStatus.read,
        );

        final corners = <(String, Alignment)>[
          ('topLeft', Alignment.topLeft),
          ('topRight', Alignment.topRight),
          ('bottomLeft', Alignment.bottomLeft),
          ('bottomRight', Alignment.bottomRight),
        ];

        for (final lang in [AppLanguage.en, AppLanguage.fa]) {
          final strings = AppStrings(lang);
          for (final textScale in [1.0, 1.5, 2.0]) {
            for (final (cornerName, alignment) in corners) {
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
                    textDirection: strings.direction,
                    child: Scaffold(
                      body: Align(
                        alignment: alignment,
                        child: SizedBox(
                          width: 240,
                          child: MessageBubble(
                            message: msg,
                            groupedWithPrev: false,
                            strings: strings,
                            animationsEnabled: false,
                            onReply: () {},
                            onEdit: () {},
                            onDelete: () {},
                            onTogglePin: () {},
                            onEditTags: () {},
                            onSave: () {},
                            onForward: () {},
                            onSelectStart: () {},
                            onReact: (_) {},
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
              await tester.pumpAndSettle();

              // Open via desktop right-click on the bubble's outer padding edge
              // (so SelectableText doesn't swallow the pointer event).
              final bubbleRect = tester.getRect(find.byType(MessageBubble));
              final tapPos = Offset(
                bubbleRect.left + 6,
                bubbleRect.top + bubbleRect.height / 2,
              );
              final gesture = await tester.startGesture(
                tapPos,
                kind: PointerDeviceKind.mouse,
                buttons: kSecondaryMouseButton,
              );
              await gesture.up();
              await tester.pumpAndSettle();

              final menuFinder =
                  find.byKey(const ValueKey('desktop-message-context-menu'));
              expect(
                menuFinder,
                findsOneWidget,
                reason:
                    'menu missing for ${lang.name} scale=$textScale $cornerName',
              );
              expect(find.byType(BackdropFilter), findsNothing);
              expect(tester.takeException(), isNull);

              final rect = tester.getRect(menuFinder);
              _expectRectInsideSafeBounds(
                rect,
                viewport,
                reason: 'MessageBubble ${lang.name} scale=$textScale $cornerName',
              );

              // Dismiss dialog before next matrix cell.
              await tester.tapAt(const Offset(2, 2));
              await tester.pumpAndSettle();
            }
          }
        }
      },
    );

    testWidgets(
      '_MediaAlbumBubble context menu in TimelinePane stays on-screen on 600x480 at textScale 1.0/1.5/2.0 in EN & FA',
      (tester) async {
        const viewport = Size(600, 480);
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final nowMs = DateTime.now().millisecondsSinceEpoch;
        const roomId = '!album:matrix.example.org';
        final rooms = <RoomSummary>[
          RoomSummary(
            id: roomId,
            displayName: 'Album Room',
            lastMessage: 'Photo',
            unreadCount: 0,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
            lastTimestampMs: nowMs,
            directPeerUserId: '@sara:matrix.example.org',
          ),
        ];
        final messages = <ChatMessage>[
          ChatMessage(
            id: '\$a1',
            roomId: roomId,
            senderId: '@me:matrix.example.org',
            senderName: 'Alex',
            body: 'img1.jpg',
            timestampMs: nowMs - 2000,
            isOwn: true,
            mediaKind: 'image',
            mediaFilename: 'img1.jpg',
            mediaSourceJson: '{"url":"mxc://example/1"}',
          ),
          ChatMessage(
            id: '\$a2',
            roomId: roomId,
            senderId: '@me:matrix.example.org',
            senderName: 'Alex',
            body: 'img2.jpg',
            timestampMs: nowMs - 1000,
            isOwn: true,
            mediaKind: 'image',
            mediaFilename: 'img2.jpg',
            mediaSourceJson: '{"url":"mxc://example/2"}',
          ),
        ];

        for (final lang in [AppLanguage.en, AppLanguage.fa]) {
          for (final textScale in [1.0, 1.5, 2.0]) {
            final ctrl = await _buildController(
              tester,
              rooms: rooms,
              messagesByRoom: {roomId: messages},
              selectRoomId: roomId,
              language: lang,
            );
            addTearDown(ctrl.dispose);

            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey('album-${lang.name}-$textScale'),
                theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: child!,
                ),
                home: Directionality(
                  textDirection: ctrl.strings.direction,
                  child: Scaffold(
                    body: TimelinePane(controller: ctrl),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            // Album items render inside TimelinePane; right-click near its bottom-right.
            final albumGesture = find.byWidgetPredicate(
              (w) =>
                  w is GestureDetector &&
                  w.onSecondaryTapDown != null &&
                  w.onLongPressStart != null,
            );
            expect(albumGesture, findsWidgets);
            final albumRect = tester.getRect(albumGesture.last);
            final tapPos = Offset(
              albumRect.right - 8,
              albumRect.bottom - 8,
            );
            final g = await tester.startGesture(
              tapPos,
              kind: PointerDeviceKind.mouse,
              buttons: kSecondaryMouseButton,
            );
            await g.up();
            await tester.pumpAndSettle();

            final albumMenu =
                find.byKey(const ValueKey('desktop-album-context-menu'));
            expect(albumMenu, findsOneWidget);
            expect(find.byType(BackdropFilter), findsNothing);
            expect(tester.takeException(), isNull);

            final menuRect = tester.getRect(albumMenu);
            _expectRectInsideSafeBounds(
              menuRect,
              viewport,
              reason: 'Album ${lang.name} scale=$textScale',
            );

            await tester.tapAt(const Offset(2, 2));
            await tester.pumpAndSettle();
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
          }
        }
      },
    );

    testWidgets(
      'ChatListPane room context menu uses correct RelativeRect near bottom-right and never overflows at 2.0x textScale',
      (tester) async {
        const viewport = Size(600, 480);
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final rooms = <RoomSummary>[
          for (var i = 0; i < 10; i++)
            RoomSummary(
              id: '!r$i:matrix.example.org',
              displayName: 'Room Number $i',
              lastMessage: 'Latest message $i',
              unreadCount: i == 4 ? 3 : 0,
              isDirect: true,
              isEncrypted: true,
              isAdminRoom: false,
              isPinned: false,
              memberCount: 2,
              lastTimestampMs: nowMs - i * 60000,
              directPeerUserId: '@u$i:matrix.example.org',
            ),
        ];

        for (final textScale in [1.0, 2.0]) {
          final ctrl = await _buildController(
            tester,
            rooms: rooms,
            messagesByRoom: const {},
            selectRoomId: '!r0:matrix.example.org',
          );
          addTearDown(ctrl.dispose);

          await tester.pumpWidget(
            MaterialApp(
              theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(textScale),
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.centerRight,
                  child: SizedBox(
                    width: 300,
                    child: ChatListPane(
                      controller: ctrl,
                      onStartVoiceCall: (_) {},
                      onStartVideoCall: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Secondary-click a room near the bottom-right corner of the viewport.
          final targetRoom = find.text('Room Number 4');
          await tester.scrollUntilVisible(
            targetRoom,
            100,
            scrollable: find.byType(Scrollable).last,
          );
          await tester.pumpAndSettle();

          final roomRect = tester.getRect(targetRoom);
          final nearBottomRight = Offset(
            math.min(viewport.width - 10, roomRect.right + 40),
            roomRect.center.dy,
          );
          final g = await tester.startGesture(
            nearBottomRight,
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
          await g.up();
          await tester.pumpAndSettle();

          expect(find.text('Open chat'), findsOneWidget);
          expect(find.text('Leave chat'), findsOneWidget);
          expect(tester.takeException(), isNull);

          final menuSurface = find
              .ancestor(
                of: find.text('Open chat'),
                matching: find.byType(Material),
              )
              .first;
          final menuRect = tester.getRect(menuSurface);
          expect(menuRect.left, greaterThanOrEqualTo(0));
          expect(menuRect.top, greaterThanOrEqualTo(0));
          expect(menuRect.right, lessThanOrEqualTo(viewport.width));
          expect(menuRect.bottom, lessThanOrEqualTo(viewport.height));

          if (textScale == 1.0) {
            final openRect = tester.getRect(find.text('Open chat'));
            final leaveRect = tester.getRect(find.text('Leave chat'));
            expect(openRect.top, greaterThanOrEqualTo(0));
            expect(leaveRect.bottom, lessThanOrEqualTo(viewport.height));
          }

          await tester.tapAt(const Offset(5, 5));
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets(
      'AccountSwitcherPopover never throws ArgumentError on narrow 280px screen and MentionHoverCard clamps horizontally',
      (tester) async {
        const narrowViewport = Size(280, 400);
        tester.view.physicalSize = narrowViewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ctrl = await _buildController(
          tester,
          rooms: const [
            RoomSummary(
              id: '!r0:matrix.example.org',
              displayName: 'Sara',
              lastMessage: 'Hi',
              unreadCount: 0,
              isDirect: true,
              isEncrypted: true,
              isAdminRoom: false,
              isPinned: false,
              memberCount: 2,
              lastTimestampMs: 1735130000000,
            ),
          ],
          messagesByRoom: const {},
          selectRoomId: '!r0:matrix.example.org',
        );
        addTearDown(ctrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
            home: Scaffold(
              body: Stack(
                children: [
                  Builder(
                    builder: (ctx) => Positioned(
                      right: 8,
                      bottom: 8,
                      child: ElevatedButton(
                        onPressed: () => showAccountSwitcherPopover(
                          context: ctx,
                          anchor: const Offset(260, 380),
                          controller: ctrl,
                        ),
                        child: const Text('Switch'),
                      ),
                    ),
                  ),
                  const Positioned(
                    right: 4,
                    top: 100,
                    child: MentionHoverTarget(
                      displayName: 'Very Long Mention Display Name',
                      username: '@verylongusername:matrix.example.org',
                      showDelay: Duration.zero,
                      animate: false,
                      child: Text('@mention'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. AccountSwitcherPopover on 280px viewport (would throw ArgumentError before fix).
        await tester.tap(find.text('Switch'));
        await tester.pumpAndSettle();

        final popFinder = find.byKey(const ValueKey('account-switcher-popover'));
        expect(popFinder, findsOneWidget);
        expect(tester.takeException(), isNull);
        _expectRectInsideSafeBounds(
          tester.getRect(popFinder),
          narrowViewport,
          reason: 'AccountSwitcherPopover 280px',
        );

        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();

        // 2. MentionHoverTarget near right edge stays inside viewport horizontally.
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(find.text('@mention')));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        expect(find.byType(MentionHoverCard), findsOneWidget);
        final cardRect = tester.getRect(find.byType(MentionHoverCard));
        _expectRectInsideSafeBounds(
          cardRect,
          narrowViewport,
          safePadding: const EdgeInsets.all(8.0),
          reason: 'MentionHoverCard right edge',
        );
      },
    );
  });

  group('BUG 6 — Android MobileTimelineView Context Menu Visual Overhaul', () {
    Future<void> pumpMobileTimeline(
      WidgetTester tester, {
      required AppController controller,
      required Brightness brightness,
      required Size viewport,
      double textScale = 1.0,
      EdgeInsets viewPadding = EdgeInsets.zero,
      EdgeInsets viewInsets = EdgeInsets.zero,
    }) async {
      tester.view.physicalSize = viewport;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(brightness, BriskAccent.azure),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              viewPadding: viewPadding,
              padding: viewPadding,
              viewInsets: viewInsets,
            ),
            child: child!,
          ),
          home: Directionality(
            textDirection: controller.strings.direction,
            child: MobileTimelineView(
              controller: controller,
              onBack: () {},
              onOpenProfile: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'Incoming DM, outgoing message, active reactions, and destructive divider align flush within 1px in EN & FA',
      (tester) async {
        const viewport = Size(390, 844);
        const dmRoomId = '!dm:matrix.example.org';
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final rooms = <RoomSummary>[
          RoomSummary(
            id: dmRoomId,
            displayName: 'Sara Ahmadi',
            lastMessage: 'Hello',
            unreadCount: 0,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
            lastTimestampMs: nowMs,
            directPeerUserId: '@sara:matrix.example.org',
          ),
        ];
        final messages = <ChatMessage>[
          ChatMessage(
            id: '\$in1',
            roomId: dmRoomId,
            senderId: '@sara:matrix.example.org',
            senderName: 'Sara Ahmadi',
            body: 'Incoming DM message from Sara',
            timestampMs: nowMs - 10000,
            isOwn: false,
            reactions: const [
              ReactionCount(key: '❤️', count: 2, reactedByMe: true),
              ReactionCount(key: '🔥', count: 1, reactedByMe: false),
            ],
          ),
          ChatMessage(
            id: '\$out1',
            roomId: dmRoomId,
            senderId: '@me:matrix.example.org',
            senderName: 'Alex',
            body: 'Outgoing reply from me',
            timestampMs: nowMs - 5000,
            isOwn: true,
            deliveryStatus: DeliveryStatus.read,
          ),
        ];

        for (final lang in [AppLanguage.en, AppLanguage.fa]) {
          final ctrl = await _buildController(
            tester,
            rooms: rooms,
            messagesByRoom: {dmRoomId: messages},
            selectRoomId: dmRoomId,
            language: lang,
          );
          addTearDown(ctrl.dispose);

          await pumpMobileTimeline(
            tester,
            controller: ctrl,
            brightness: Brightness.dark,
            viewport: viewport,
          );

          // 1. Open context menu on INCOMING DM message.
          await tester.longPress(find.text('Incoming DM message from Sara'));
          await tester.pumpAndSettle();

          expect(find.byType(BackdropFilter), findsNothing);
          expect(tester.takeException(), isNull);

          final reactRect = tester.getRect(
            find.byKey(const ValueKey('mobile-context-menu-reactions')),
          );
          final bubbleRect = tester.getRect(
            find.byKey(const ValueKey('mobile-context-menu-preview-bubble')),
          );
          final actionsRect = tester.getRect(
            find.byKey(const ValueKey('mobile-context-menu-actions')),
          );

          // All 3 share the EXACT physical LEFT edge within 1px in both EN & FA!
          expect(
            (reactRect.left - bubbleRect.left).abs(),
            lessThanOrEqualTo(1.0),
            reason: 'incoming ${lang.name}: reactLeft=${reactRect.left} vs bubbleLeft=${bubbleRect.left}',
          );
          expect(
            (actionsRect.left - bubbleRect.left).abs(),
            lessThanOrEqualTo(1.0),
            reason: 'incoming ${lang.name}: actionsLeft=${actionsRect.left} vs bubbleLeft=${bubbleRect.left}',
          );
          // No inflated Align gap between preview bubble and actions card.
          expect(
            (actionsRect.top - bubbleRect.bottom).abs(),
            lessThanOrEqualTo(24.0),
            reason:
                'incoming ${lang.name}: gap=${actionsRect.top - bubbleRect.bottom} (bubbleBottom=${bubbleRect.bottom}, actionsTop=${actionsRect.top})',
          );

          // Active reaction '❤️' is highlighted with brandSubtle + 1px borderSelected!
          final activeEmojiFinder =
              find.byKey(const ValueKey('mobile-reaction-active-❤️'));
          expect(activeEmojiFinder, findsOneWidget);
          final activeBox =
              tester.widget<DecoratedBox>(activeEmojiFinder).decoration
                  as BoxDecoration;
          expect(activeBox.color, BriskColors.dark.brandSubtle);
          expect(activeBox.border, isA<Border>());
          expect(
            (activeBox.border as Border).top.color,
            BriskColors.dark.borderSelected,
          );

          // Unreacted '🔥' is NOT highlighted.
          expect(
            find.byKey(const ValueKey('mobile-reaction-active-🔥')),
            findsNothing,
          );

          // No duplicate reaction count chips inside the preview bubble.
          final previewScope = find.byKey(
            const ValueKey('mobile-context-menu-preview'),
          );
          expect(
            find.descendant(of: previewScope, matching: find.text('2')),
            findsNothing,
          );

          // Dismiss.
          await tester.tapAt(const Offset(5, 5));
          await tester.pumpAndSettle();

          // 2. Open context menu on OUTGOING message.
          await tester.longPress(find.text('Outgoing reply from me'));
          await tester.pumpAndSettle();

          final outReactRect = tester.getRect(
            find.byKey(const ValueKey('mobile-context-menu-reactions')),
          );
          final outBubbleRect = tester.getRect(
            find.byKey(const ValueKey('mobile-context-menu-preview-bubble')),
          );
          final outActionsRect = tester.getRect(
            find.byKey(const ValueKey('mobile-context-menu-actions')),
          );

          // All 3 share the EXACT physical RIGHT edge within 1px in both EN & FA!
          expect(
            (outReactRect.right - outBubbleRect.right).abs(),
            lessThanOrEqualTo(1.0),
            reason: 'outgoing ${lang.name}: reactRight=${outReactRect.right} vs bubbleRight=${outBubbleRect.right}',
          );
          expect(
            (outActionsRect.right - outBubbleRect.right).abs(),
            lessThanOrEqualTo(1.0),
            reason: 'outgoing ${lang.name}: actionsRight=${outActionsRect.right} vs bubbleRight=${outBubbleRect.right}',
          );

          // Destructive Delete has the 6px surface2 divider band.
          final dividerFinder = find.byKey(
            const ValueKey('mobile-context-menu-destructive-divider'),
          );
          expect(dividerFinder, findsOneWidget);
          expect(tester.getSize(dividerFinder).height, 6.0);

          await tester.tapAt(const Offset(5, 5));
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets(
      'Incoming Group message (groupedWithNext: true) omits 36px avatar gap, shows senderName inside preview, aligns flush',
      (tester) async {
        const viewport = Size(360, 800);
        const groupRoomId = '!group:matrix.example.org';
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final rooms = <RoomSummary>[
          RoomSummary(
            id: groupRoomId,
            displayName: 'Engineering Team',
            lastMessage: 'Second grouped msg',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 5,
            lastTimestampMs: nowMs,
          ),
        ];
        // Two consecutive messages from Sara -> first has groupedWithNext: true!
        final messages = <ChatMessage>[
          ChatMessage(
            id: '\$g1',
            roomId: groupRoomId,
            senderId: '@sara:matrix.example.org',
            senderName: 'Sara Ahmadi',
            body: 'First grouped incoming message',
            timestampMs: nowMs - 20000,
            isOwn: false,
          ),
          ChatMessage(
            id: '\$g2',
            roomId: groupRoomId,
            senderId: '@sara:matrix.example.org',
            senderName: 'Sara Ahmadi',
            body: 'Second grouped incoming message',
            timestampMs: nowMs - 10000,
            isOwn: false,
          ),
        ];

        final ctrl = await _buildController(
          tester,
          rooms: rooms,
          messagesByRoom: {groupRoomId: messages},
          selectRoomId: groupRoomId,
        );
        addTearDown(ctrl.dispose);

        await pumpMobileTimeline(
          tester,
          controller: ctrl,
          brightness: Brightness.dark,
          viewport: viewport,
        );

        // Long-press the FIRST message (groupedWithNext: true) AND the SECOND (groupedWithPrev: true).
        for (final bodyText in [
          'First grouped incoming message',
          'Second grouped incoming message',
        ]) {
          await tester.longPress(find.text(bodyText));
          await tester.pumpAndSettle();

          final reactRect = tester.getRect(
            find.byKey(const ValueKey('mobile-context-menu-reactions')),
          );
          final bubbleRect = tester.getRect(
            find.byKey(const ValueKey('mobile-context-menu-preview-bubble')),
          );
          final actionsRect = tester.getRect(
            find.byKey(const ValueKey('mobile-context-menu-actions')),
          );
          final previewScope = find.byKey(
            const ValueKey('mobile-context-menu-preview'),
          );

          // ZERO 36px avatar/void gap: bubble left edge matches reaction bar & action card flush (within 1px)!
          expect(
            (bubbleRect.left - reactRect.left).abs(),
            lessThanOrEqualTo(1.0),
            reason: '$bodyText: bubbleLeft=${bubbleRect.left} vs reactLeft=${reactRect.left}',
          );
          expect(
            (bubbleRect.left - actionsRect.left).abs(),
            lessThanOrEqualTo(1.0),
            reason: '$bodyText: bubbleLeft=${bubbleRect.left} vs actionsLeft=${actionsRect.left}',
          );
          expect(bubbleRect.left, closeTo(16.0, 1.0));

          // Reaction capsule fits 360dp phone without clipping (316px <= 328px).
          expect(reactRect.right, lessThanOrEqualTo(viewport.width - 16.0 + 0.5));

          // Sender name is shown cleanly inside the preview bubble even on groupedWithPrev messages.
          expect(
            find.descendant(
              of: previewScope,
              matching: find.text('Sara Ahmadi'),
            ),
            findsOneWidget,
          );
          // No detached BriskAvatar inside preview.
          expect(
            find.descendant(
              of: previewScope,
              matching: find.byType(BriskAvatar),
            ),
            findsNothing,
          );

          await tester.tapAt(const Offset(5, 5));
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets(
      '30-line long message + Persian RTL + textScale 1.8 + non-zero viewPadding & viewInsets keeps all 3 parts simultaneously visible with 0 overflows and unfocuses keyboard',
      (tester) async {
        const viewport = Size(390, 844);
        const viewPadding = EdgeInsets.only(top: 44, bottom: 34);
        const viewInsets = EdgeInsets.only(bottom: 220);
        const dmRoomId = '!long:matrix.example.org';
        final nowMs = DateTime.now().millisecondsSinceEpoch;

        final longBody = List<String>.generate(
          30,
          (i) => 'خط شماره ${i + 1}: این یک پیام بسیار طولانی برای بررسی منوی زمینه اندروید است.',
        ).join('\n');

        final rooms = <RoomSummary>[
          RoomSummary(
            id: dmRoomId,
            displayName: 'سارا احمدی',
            lastMessage: 'پیام طولانی',
            unreadCount: 0,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
            lastTimestampMs: nowMs,
            directPeerUserId: '@sara:matrix.example.org',
          ),
        ];
        final messages = <ChatMessage>[
          ChatMessage(
            id: '\$long1',
            roomId: dmRoomId,
            senderId: '@sara:matrix.example.org',
            senderName: 'سارا احمدی',
            body: longBody,
            timestampMs: nowMs - 5000,
            isOwn: false,
          ),
        ];

        final ctrl = await _buildController(
          tester,
          rooms: rooms,
          messagesByRoom: {dmRoomId: messages},
          selectRoomId: dmRoomId,
          language: AppLanguage.fa,
        );
        addTearDown(ctrl.dispose);

        await pumpMobileTimeline(
          tester,
          controller: ctrl,
          brightness: Brightness.dark,
          viewport: viewport,
          textScale: 1.8,
          viewPadding: viewPadding,
          viewInsets: viewInsets,
        );

        // Focus composer TextField first to verify context menu unfocuses keyboard!
        final composerField = find.byType(TextField).first;
        await tester.tap(composerField);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.hasPrimaryFocus, isTrue);

        // Long-press the visible portion of the 30-line message bubble.
        final longTextRect =
            tester.getRect(find.textContaining('خط شماره 1:').first);
        final visiblePressPoint = Offset(
          longTextRect.center.dx.clamp(40.0, viewport.width - 40.0),
          (longTextRect.bottom - 36.0).clamp(140.0, viewport.height - 300.0),
        );
        await tester.longPressAt(visiblePressPoint);
        await tester.pumpAndSettle();

        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.takeException(), isNull);

        // Soft keyboard focus was cleared.
        expect(
          FocusManager.instance.primaryFocus is FocusScopeNode ||
              FocusManager.instance.primaryFocus == null,
          isTrue,
        );

        final safeBounds = EdgeInsets.fromLTRB(
          16.0,
          viewPadding.top + 16.0,
          16.0,
          math.max(viewPadding.bottom, viewInsets.bottom) + 16.0,
        );
        final availH = viewport.height - safeBounds.vertical;
        final maxPreviewH = math.min(availH * 0.34, 240.0);

        final reactRect = tester.getRect(
          find.byKey(const ValueKey('mobile-context-menu-reactions')),
        );
        final previewRect = tester.getRect(
          find.byKey(const ValueKey('mobile-context-menu-preview')),
        );
        final bubbleRect = tester.getRect(
          find.byKey(const ValueKey('mobile-context-menu-preview-bubble')),
        );
        final actionsRect = tester.getRect(
          find.byKey(const ValueKey('mobile-context-menu-actions')),
        );

        // All 3 remain strictly inside visible safe bounds (above keyboard & below status bar)!
        _expectRectInsideSafeBounds(
          reactRect,
          viewport,
          safePadding: safeBounds,
          reason: 'long FA 1.8x reactions',
        );
        _expectRectInsideSafeBounds(
          previewRect,
          viewport,
          safePadding: safeBounds,
          reason: 'long FA 1.8x preview',
        );
        _expectRectInsideSafeBounds(
          actionsRect,
          viewport,
          safePadding: safeBounds,
          reason: 'long FA 1.8x actions',
        );

        // Preview height is capped at min(availH * 0.34, 240.0) so action menu is visible simultaneously!
        expect(previewRect.height, lessThanOrEqualTo(maxPreviewH + 0.5));
        expect(actionsRect.height, greaterThan(48.0));

        // All 3 share the exact physical LEFT edge (within 1px) even in Persian RTL!
        expect(
          (reactRect.left - bubbleRect.left).abs(),
          lessThanOrEqualTo(1.0),
        );
        expect(
          (actionsRect.left - bubbleRect.left).abs(),
          lessThanOrEqualTo(1.0),
        );
      },
    );
  });
}

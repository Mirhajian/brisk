import 'dart:async';
import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/chat_list_pane.dart';
import 'package:brisk/ui/mobile/mobile_chat_list_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _SearchSpyMatrixService extends FakeMatrixService {
  final List<RoomSummary> rooms = const [
    RoomSummary(
      id: '!eng:example.org',
      displayName: 'Engineering',
      lastMessage: 'Deployed build 42',
      unreadCount: 0,
      isDirect: false,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 5,
      lastTimestampMs: 1735130000000,
    ),
    RoomSummary(
      id: '!design:example.org',
      displayName: 'Design Studio',
      lastMessage: 'Updated tokens',
      unreadCount: 0,
      isDirect: false,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 3,
      lastTimestampMs: 1735129000000,
    ),
  ];

  final Map<String, List<ChatMessage>> messagesByRoom = const {
    '!eng:example.org': [
      ChatMessage(
        id: r'$ev-eng-1',
        roomId: '!eng:example.org',
        senderId: '@sara:example.org',
        senderName: 'Sara',
        body: 'Encrypted FTS5 release 42 is ready',
        timestampMs: 1735130000000,
        isOwn: false,
      ),
    ],
    '!design:example.org': [
      ChatMessage(
        id: r'$ev-des-99',
        roomId: '!design:example.org',
        senderId: '@reza:example.org',
        senderName: 'Reza',
        body: 'Typography spec 2026 finalized',
        timestampMs: 1735129500000,
        isOwn: false,
      ),
    ],
  };

  List<GlobalSearchHit> cannedHits = const [
    GlobalSearchHit(
      roomId: '!design:example.org',
      eventId: r'$ev-des-99',
      senderId: '@reza:example.org',
      senderName: 'Reza',
      body: 'Typography spec 2026 finalized',
      snippet: 'Typography spec 2026 finalized',
      timestampMs: 1735129500000,
    ),
  ];

  Future<List<GlobalSearchHit>> Function(String query)? customSearchHandler;
  final List<String> searchedQueries = [];

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async =>
      SessionInfo(
        userId: '@$username:example.org',
        deviceId: 'DEV1',
        homeserverUrl: homeserverUrl,
        serverName: 'example.org',
        accessToken: 'tok_$username',
      );

  @override
  Future<void> restoreSession({
    required SessionInfo session,
    required String storePath,
    required String storePassphrase,
  }) async {}

  @override
  Future<List<RoomSummary>> loadRooms() async => rooms;

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      messagesByRoom[roomId] ?? const [];

  @override
  Future<List<GlobalSearchHit>> searchGlobalMessages(
    String query, {
    String? roomId,
    int limit = 50,
  }) async {
    searchedQueries.add(query);
    if (customSearchHandler != null) {
      return customSearchHandler!(query);
    }
    return cannedHits;
  }
}

AppController _makeController(
  _SearchSpyMatrixService matrix, {
  InMemorySecureStorage? storage,
}) =>
    AppController(
      matrixService: matrix,
      secureStorage: storage ?? InMemorySecureStorage(),
      storePathResolver: () async =>
          '${Directory.systemTemp.path}/brisk_stage_c_search_test',
      appLockService: AppLockService(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
        canEvaluateBiometrics: () async => false,
      ),
    );

Widget _wrap(
  Widget child, {
  TextDirection direction = TextDirection.ltr,
}) {
  return MaterialApp(
    theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
    home: Directionality(
      textDirection: direction,
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('AppController global FTS5 search state', () {
    test(
      'generation guard prevents stale results overwriting newer query and switchAccount clears globalSearchHits',
      () async {
        final storage = InMemorySecureStorage();
        const alice = SessionInfo(
          userId: '@alice:example.org',
          deviceId: 'D1',
          homeserverUrl: 'https://example.org',
          serverName: 'example.org',
          accessToken: 'tok_a',
        );
        const bob = SessionInfo(
          userId: '@bob:example.org',
          deviceId: 'D2',
          homeserverUrl: 'https://example.org',
          serverName: 'example.org',
          accessToken: 'tok_b',
        );
        await storage.saveSession(alice);
        await storage.saveSession(bob);
        await storage.setActiveAccount(alice.userId);

        final matrix = _SearchSpyMatrixService();
        final slowFirst = Completer<List<GlobalSearchHit>>();
        matrix.customSearchHandler = (q) async {
          if (q == 'first') return slowFirst.future;
          return const [
            GlobalSearchHit(
              roomId: '!eng:example.org',
              eventId: r'$ev-eng-1',
              senderId: '@sara:example.org',
              senderName: 'Sara',
              body: 'Second result',
              snippet: 'Second result',
              timestampMs: 1735130000000,
            ),
          ];
        };

        final ctrl = _makeController(matrix, storage: storage);
        addTearDown(ctrl.dispose);
        await ctrl.initialize();

        final f1 = ctrl.searchGlobalMessages('first');
        final f2 = ctrl.searchGlobalMessages('second');
        await f2;
        expect(ctrl.globalSearchHits.length, 1);
        expect(ctrl.globalSearchHits.single.eventId, r'$ev-eng-1');

        // Resolve stale first query AFTER second query completed -> must be ignored!
        slowFirst.complete(const [
          GlobalSearchHit(
            roomId: '!design:example.org',
            eventId: r'$stale-event',
            senderId: '@old:example.org',
            senderName: 'Old',
            body: 'Stale',
            snippet: 'Stale',
            timestampMs: 1735100000000,
          ),
        ]);
        await f1;
        expect(ctrl.globalSearchHits.single.eventId, r'$ev-eng-1');
        expect(ctrl.globalSearchQuery, 'second');

        // Switching accounts MUST clear globalSearchHits & query immediately
        await ctrl.switchAccount('@bob:example.org');
        expect(ctrl.globalSearchHits, isEmpty);
        expect(ctrl.globalSearchQuery, isEmpty);
        expect(ctrl.isSearchingGlobalMessages, isFalse);
      },
    );
  });

  group('Desktop ChatListPane FTS5 global message search', () {
    testWidgets(
      'EN & FA: displays Messages / پیام‌ها hits with Persian digits and tapping opens room + jumps to event',
      (tester) async {
        final matrix = _SearchSpyMatrixService();
        final ctrl = _makeController(matrix);
        ctrl.animationsEnabled = false;
        addTearDown(ctrl.dispose);

        await tester.runAsync(() async {
          await ctrl.login(
            homeserverUrl: 'https://example.org',
            username: 'alice',
            password: 'pw',
          );
        });
        expect(ctrl.selectedRoomId, '!eng:example.org');

        var roomTappedCalls = 0;
        await tester.pumpWidget(
          _wrap(
            ListenableBuilder(
              listenable: ctrl.roomsNotifier,
              builder: (_, _) => ChatListPane(
                controller: ctrl,
                widthOverride: 340,
                onRoomTapped: () => roomTappedCalls++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final searchField = find.byType(TextField).first;
        await tester.enterText(searchField, 'spec');
        await tester.pump(const Duration(milliseconds: 220));
        await tester.pumpAndSettle();

        expect(matrix.searchedQueries, contains('spec'));
        expect(find.text('Messages'), findsOneWidget);
        expect(find.text('Design Studio'), findsWidgets);
        expect(find.text('Reza'), findsOneWidget);
        expect(find.text('Typography spec 2026 finalized'), findsOneWidget);

        // Switch to Persian RTL -> section title is پیام‌ها and digits are Persian!
        ctrl.setLanguage(AppLanguage.fa);
        await tester.pumpAndSettle();
        expect(find.text('پیام‌ها'), findsOneWidget);
        expect(find.text('Typography spec ۲۰۲۶ finalized'), findsOneWidget);

        // Tap hit -> selects !design:example.org and jumps to $ev-des-99!
        final hitTile = find.byKey(
          const ValueKey<String>('global-msg-hit-!design:example.org-\$ev-des-99'),
        );
        await tester.tap(hitTile);
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();

        expect(roomTappedCalls, 1);
        expect(ctrl.selectedRoomId, '!design:example.org');
        expect(ctrl.pendingJumpToEventId, r'$ev-des-99');
      },
    );
  });

  group('Mobile MobileChatListView FTS5 global message search', () {
    testWidgets(
      'EN & FA: displays FTS5 hits on mobile and tapping selects room + jumps to event',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final matrix = _SearchSpyMatrixService();
        final ctrl = _makeController(matrix);
        ctrl.animationsEnabled = false;
        addTearDown(ctrl.dispose);

        await tester.runAsync(() async {
          await ctrl.login(
            homeserverUrl: 'https://example.org',
            username: 'alice',
            password: 'pw',
          );
        });

        String? mobileOpenedRoomId;
        await tester.pumpWidget(
          _wrap(
            MobileChatListView(
              controller: ctrl,
              onOpenNewChat: () {},
              onSelectRoom: (roomId) => mobileOpenedRoomId = roomId,
              onOpenSavedMessages: () {},
              onOpenAccountSwitcher: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap the search button in the mobile top bar to reveal search input
        await tester.tap(find.byIcon(LucideIcons.search).first);
        await tester.pumpAndSettle();

        final searchField = find.byType(TextField).first;
        await tester.enterText(searchField, 'spec');
        await tester.pump(const Duration(milliseconds: 220));
        await tester.pumpAndSettle();

        expect(find.text('Messages'), findsOneWidget);
        expect(find.text('Typography spec 2026 finalized'), findsOneWidget);

        // Verify Persian localization + digits
        ctrl.setLanguage(AppLanguage.fa);
        await tester.pumpAndSettle();
        expect(find.text('پیام‌ها'), findsOneWidget);
        expect(find.text('Typography spec ۲۰۲۶ finalized'), findsOneWidget);

        // Tap mobile message hit -> invokes onSelectRoom and openSearchHit
        final hitRow = find.byKey(
          const ValueKey<String>(
            'mobile-global-msg-hit-!design:example.org-\$ev-des-99',
          ),
        );
        await tester.ensureVisible(hitRow);
        await tester.tap(hitRow);
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();

        expect(mobileOpenedRoomId, '!design:example.org');
        expect(ctrl.selectedRoomId, '!design:example.org');
        expect(ctrl.pendingJumpToEventId, r'$ev-des-99');
      },
    );
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/rust_matrix_service.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/timeline_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _PaginatingFakeMatrixService extends FakeMatrixService {
  _PaginatingFakeMatrixService({
    required this.totalServerMessages,
    this.initialLoadedCount = 120,
    this.rooms = const [],
  }) : _cachedCount = initialLoadedCount.clamp(0, totalServerMessages);

  final int totalServerMessages;
  final int initialLoadedCount;
  final List<RoomSummary> rooms;
  int _cachedCount;

  final List<int> loadMessageLimits = [];
  final List<int> paginateLimits = [];
  int paginateCalls = 0;

  final _msgCtrls = <String, StreamController<List<ChatMessage>>>{};
  final _roomsCtrl = StreamController<List<RoomSummary>>.broadcast();

  List<ChatMessage> _allServerMessages(String roomId) => List.generate(
        totalServerMessages,
        (i) => ChatMessage(
          id: '\$ev_${i + 1}',
          roomId: roomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'Message #${i + 1}',
          timestampMs: 1735130000000 + i * 1000,
          isOwn: i.isEven,
        ),
      );

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) =>
      (_msgCtrls[roomId] ??= StreamController<List<ChatMessage>>.broadcast())
          .stream;

  @override
  Future<List<RoomSummary>> loadRooms() async => List.of(rooms);

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async {
    loadMessageLimits.add(limit);
    final all = _allServerMessages(roomId);
    final available = _cachedCount.clamp(0, all.length);
    final take = limit.clamp(0, available);
    return all.sublist(all.length - take);
  }

  @override
  Future<bool> paginateSdkTimelineBackwards(
    String roomId, {
    int limit = 80,
  }) async {
    paginateCalls++;
    paginateLimits.add(limit);
    _cachedCount = (_cachedCount + limit).clamp(0, totalServerMessages);
    return _cachedCount >= totalServerMessages;
  }

  @override
  Future<CacheUsage> clearCache({
    bool clearMedia = true,
    bool clearMessages = false,
    String? roomId,
  }) async {
    if (clearMessages) {
      _cachedCount = initialLoadedCount.clamp(0, totalServerMessages);
    }
    return CacheUsage.empty;
  }

  @override
  Future<void> dispose() async {
    await _roomsCtrl.close();
    for (final c in _msgCtrls.values) {
      await c.close();
    }
    await super.dispose();
  }
}

Future<AppController> _createLoggedInController(
  _PaginatingFakeMatrixService matrix,
) async {
  final dir = Directory.systemTemp.createTempSync('brisk_a2_02_test_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    storePathResolver: () async => dir.path,
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
  );
  addTearDown(ctrl.dispose);
  await ctrl.initialize();
  await ctrl.login(
    homeserverUrl: 'https://example.org',
    username: 'alice',
    password: 'pw',
  );
  return ctrl;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'BUG-A2-02(a): re-selecting or refreshing a paginated room does not truncate back to 120',
    () async {
      const r1 = RoomSummary(
        id: '!r1:example.org',
        displayName: 'Room 1',
        lastMessage: 'latest',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        isInvite: false,
        memberCount: 2,
      );
      const r2 = RoomSummary(
        id: '!r2:example.org',
        displayName: 'Room 2',
        lastMessage: 'other',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        isInvite: false,
        memberCount: 2,
      );

      final matrix = _PaginatingFakeMatrixService(
        totalServerMessages: 300,
        initialLoadedCount: 120,
        rooms: const [r1, r2],
      );
      final ctrl = await _createLoggedInController(matrix);

      await ctrl.selectRoom(r1.id);
      expect(ctrl.currentMessages.length, 120);

      // Paginate beyond 120 messages (at least 200 loaded).
      await ctrl.loadOlderMessages(r1.id);
      expect(ctrl.currentMessages.length, greaterThanOrEqualTo(200));
      final loadedBeforeSwitch = ctrl.currentMessages.length;

      // Switching away and back to r1 must preserve the paginated window, NOT shrink to 120.
      await ctrl.selectRoom(r2.id);
      await ctrl.selectRoom(r1.id);
      expect(
        ctrl.currentMessages.length,
        greaterThanOrEqualTo(loadedBeforeSwitch),
        reason: 'Re-entering room must not overwrite paginated history back to 120',
      );
    },
  );

  test(
    'BUG-A2-02(b): paginating past 500 messages is not artificially capped at 500',
    () async {
      const r1 = RoomSummary(
        id: '!r1:example.org',
        displayName: 'Deep History',
        lastMessage: 'latest',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        isInvite: false,
        memberCount: 2,
      );
      final matrix = _PaginatingFakeMatrixService(
        totalServerMessages: 650,
        initialLoadedCount: 120,
        rooms: const [r1],
      );
      final ctrl = await _createLoggedInController(matrix);
      await ctrl.selectRoom(r1.id);

      // Paginate repeatedly until all 650 messages are loaded.
      for (var i = 0; i < 12; i++) {
        if (ctrl.currentMessages.length >= 650) break;
        await ctrl.loadOlderMessages(r1.id);
      }

      expect(
        ctrl.currentMessages.length,
        650,
        reason: 'Must be able to paginate past the old 500 hard cap',
      );
      expect(ctrl.currentMessages.first.id, r'$ev_1');
      expect(ctrl.currentMessages.last.id, r'$ev_650');
    },
  );

  test(
    'BUG-A2-02(c): reachedStart == true stops further pagination calls',
    () async {
      const r1 = RoomSummary(
        id: '!r1:example.org',
        displayName: 'Short History',
        lastMessage: 'latest',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        isInvite: false,
        memberCount: 2,
      );
      final matrix = _PaginatingFakeMatrixService(
        totalServerMessages: 160,
        initialLoadedCount: 120,
        rooms: const [r1],
      );
      final ctrl = await _createLoggedInController(matrix);
      await ctrl.selectRoom(r1.id);

      // First pagination reaches start of room (120 -> 160, returns reachedStart == true).
      final added = await ctrl.loadOlderMessages(r1.id);
      expect(added, 40);
      expect(ctrl.currentMessages.length, 160);
      expect(matrix.paginateCalls, 1);

      // Calling loadOlderMessages again after reachedStart must be a no-op.
      final secondAdded = await ctrl.loadOlderMessages(r1.id);
      expect(secondAdded, 0);
      expect(
        matrix.paginateCalls,
        1,
        reason: 'Must not re-paginate after reachedStart == true',
      );
    },
  );

  testWidgets(
    'BUG-A2-02(c-ui): TimelinePane stops firing loadOlderMessages on top scroll after reachedStart',
    (tester) async {
      const r1 = RoomSummary(
        id: '!r1:example.org',
        displayName: 'Short Scroll Room',
        lastMessage: 'latest',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        isInvite: false,
        memberCount: 2,
      );
      final matrix = _PaginatingFakeMatrixService(
        totalServerMessages: 60,
        initialLoadedCount: 40,
        rooms: const [r1],
      );
      final ctrl = await tester.runAsync(() async {
        final c = await _createLoggedInController(matrix);
        await c.selectRoom(r1.id);
        return c;
      });
      final controller = ctrl!;

      tester.view.physicalSize = const Size(900, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      controller.animationsEnabled = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(
            Brightness.dark,
            BriskAccent.azure,
            preset: BriskThemePreset.nightBlue,
          ),
          home: ListenableBuilder(
            listenable: controller,
            builder: (_, _) => Directionality(
              textDirection: controller.strings.direction,
              child: Scaffold(
                body: TimelinePane(controller: controller),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // Scroll toward top (in reverse: true ListView, maxScrollExtent is top).
      final listFinder = find.byType(ListView);
      expect(listFinder, findsOneWidget);
      final scrollable = tester.widget<ListView>(listFinder).controller!;
      scrollable.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));

      expect(matrix.paginateCalls, 1);
      expect(controller.currentMessages.length, 60);

      // Scroll away slightly and back to top edge: must NOT trigger pagination again.
      scrollable.jumpTo((scrollable.position.maxScrollExtent - 400).clamp(0.0, double.infinity));
      await tester.pump();
      scrollable.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        matrix.paginateCalls,
        1,
        reason: 'TimelinePane must not re-fire loadOlderMessages once reachedStart is true',
      );
    },
  );

  test(
    'BUG-A2-02(a-rust-service): RustMatrixService sync and sent_event refreshes preserve paginated >120 window and reset on clearCache/logout/switch',
    () async {
      const roomId = '!paginated:example.org';
      const room = RoomSummary(
        id: roomId,
        displayName: 'Paginated Room',
        lastMessage: 'latest',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        isInvite: false,
        memberCount: 2,
      );

      final allMsgs = List.generate(
        260,
        (i) => ChatMessage(
          id: '\$m_${i + 1}',
          roomId: roomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'Message ${i + 1}',
          timestampMs: 1735130000000 + i * 1000,
          isOwn: true,
        ),
      );

      final syncCtrl = StreamController<String>.broadcast();
      final recordedLoadLimits = <int>[];
      var cachedCount = 120;

      final service = RustMatrixService(
        startSyncStreamOverride: () => syncCtrl.stream,
        loadRoomsOverride: () async => const [room],
        paginateBackwardsOverride: (rid, limit) async {
          cachedCount = (cachedCount + limit).clamp(0, allMsgs.length);
          return cachedCount >= allMsgs.length;
        },
        loadMessagesOverride: (rid, limit) async {
          recordedLoadLimits.add(limit);
          final take = limit.clamp(0, cachedCount);
          return allMsgs.sublist(allMsgs.length - take);
        },
        clearCacheOverride: ({
          bool clearMedia = true,
          bool clearMessages = false,
          String? roomId,
        }) async {
          if (clearMessages) cachedCount = 120;
          return CacheUsage.empty;
        },
        activateAccountOverride: (_) async => true,
        logoutOverride: () async {},
      );
      addTearDown(() async {
        await syncCtrl.close();
        await service.dispose();
      });

      final streamedBatches = <List<ChatMessage>>[];
      final sub = service.roomMessagesStream(roomId).listen(streamedBatches.add);
      addTearDown(sub.cancel);
      await service.startSync();

      // Paginate once (+80 => 200 messages loaded).
      final reached = await service.paginateSdkTimelineBackwards(roomId, limit: 80);
      expect(reached, isFalse);
      final afterPaginate = await service.loadMessages(roomId, limit: 200);
      expect(afterPaginate.length, 200);
      expect(service.loadedLimitForRoom(roomId), greaterThanOrEqualTo(200));

      // Simulate send_queue sent_event refresh (previously hardcoded limit: 120!).
      allMsgs.add(
        const ChatMessage(
          id: r'$m_261',
          roomId: roomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'Newly sent',
          timestampMs: 1735130300000,
          isOwn: true,
        ),
      );
      cachedCount++;
      syncCtrl.add(
        'send_queue:${jsonEncode({'kind': 'sent_event', 'room_id': roomId, 'transaction_id': 'txn-1', 'event_id': r'$m_261'})}',
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(streamedBatches, isNotEmpty);
      expect(
        streamedBatches.last.length,
        greaterThanOrEqualTo(201),
        reason: 'sent_event refresh must preserve all paginated messages + new message',
      );

      // Simulate sync tick refresh (previously hardcoded limit: 120!).
      syncCtrl.add('syncing');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(
        streamedBatches.last.length,
        greaterThanOrEqualTo(201),
        reason: 'sync refresh must preserve paginated history depth',
      );

      // clearCache(clearMessages: true) resets the room's tracked window back to default (120).
      await service.clearCache(clearMessages: true, roomId: roomId);
      expect(service.loadedLimitForRoom(roomId), RustMatrixService.defaultRoomWindowLimit);

      // Bump again and verify activateAccount + logout also reset tracked windows.
      await service.paginateSdkTimelineBackwards(roomId, limit: 80);
      expect(service.loadedLimitForRoom(roomId), 200);
      await service.activateAccount('@bob:example.org');
      expect(service.loadedLimitForRoom(roomId), RustMatrixService.defaultRoomWindowLimit);

      await service.paginateSdkTimelineBackwards(roomId, limit: 80);
      expect(service.loadedLimitForRoom(roomId), 200);
      await service.logout();
      expect(service.loadedLimitForRoom(roomId), RustMatrixService.defaultRoomWindowLimit);
    },
  );

  test(
    'BUG-A2-02(d): clearDiskCache(clearMessages: true) and logout reset hasReachedHistoryStart',
    () async {
      const r1 = RoomSummary(
        id: '!r1:example.org',
        displayName: 'Room 1',
        lastMessage: 'latest',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        isInvite: false,
        memberCount: 2,
      );
      final matrix = _PaginatingFakeMatrixService(
        totalServerMessages: 160,
        initialLoadedCount: 120,
        rooms: const [r1],
      );
      final ctrl = await _createLoggedInController(matrix);
      await ctrl.selectRoom(r1.id);

      await ctrl.loadOlderMessages(r1.id);
      expect(ctrl.hasReachedHistoryStart(r1.id), isTrue);

      await ctrl.clearDiskCache(clearMedia: false, clearMessages: true, roomId: r1.id);
      expect(ctrl.hasReachedHistoryStart(r1.id), isFalse);

      await ctrl.loadOlderMessages(r1.id);
      expect(ctrl.hasReachedHistoryStart(r1.id), isTrue);

      await ctrl.logout();
      expect(ctrl.hasReachedHistoryStart(r1.id), isFalse);
    },
  );
}

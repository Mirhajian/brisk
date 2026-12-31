import 'dart:async';

import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/matrix_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/widgets/timeline_jump_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PaginatingFakeMatrixService extends MatrixService {
  _PaginatingFakeMatrixService({
    required this.fullHistory,
    this.remoteEvents = const {},
  });

  /// Chronological full history (index 0 = oldest, last = newest).
  final List<ChatMessage> fullHistory;
  final Map<String, ChatMessage> remoteEvents;

  final _syncCtrl = StreamController<SyncConnectionState>.broadcast();
  final _roomsCtrl = StreamController<List<RoomSummary>>.broadcast();
  final _msgCtrls = <String, StreamController<List<ChatMessage>>>{};

  int sdkLoadedCount = 10;
  int fetchRoomEventCalls = 0;
  int paginateCalls = 0;
  Completer<ChatMessage?>? pendingFetchCompleter;

  static const String roomId = '!room:example.org';

  @override
  bool get useSdkTimeline => true;

  @override
  Stream<SyncConnectionState> get syncStateStream => _syncCtrl.stream;

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) =>
      _msgCtrls.putIfAbsent(
        roomId,
        () => StreamController<List<ChatMessage>>.broadcast(),
      ).stream;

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
        accessToken: 'tok',
      );

  @override
  Future<void> startSync() async {}

  @override
  Future<void> stopSync() async {}

  @override
  Future<List<RoomSummary>> loadRooms() async => const [
        RoomSummary(
          id: roomId,
          displayName: 'Test Room',
          lastMessage: 'latest',
          unreadCount: 0,
          isDirect: true,
          isEncrypted: false,
          isAdminRoom: false,
          isPinned: false,
          memberCount: 2,
        ),
      ];

  @override
  Future<List<RoomMember>> loadRoomMembers(String roomId) async => const [];

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async {
    final take = sdkLoadedCount;
    if (take >= fullHistory.length) return List<ChatMessage>.from(fullHistory);
    return fullHistory.sublist(fullHistory.length - take);
  }

  @override
  Future<bool> paginateSdkTimelineBackwards(
    String roomId, {
    int limit = 80,
  }) async {
    paginateCalls++;
    sdkLoadedCount = (sdkLoadedCount + 10).clamp(0, fullHistory.length);
    return sdkLoadedCount >= fullHistory.length;
  }

  @override
  Future<ChatMessage?> fetchRoomEvent(String roomId, String eventId) async {
    fetchRoomEventCalls++;
    if (pendingFetchCompleter != null) {
      return pendingFetchCompleter!.future;
    }
    return remoteEvents[eventId];
  }

  @override
  Future<void> logout() async {}

  @override
  Future<void> dispose() async {
    await _syncCtrl.close();
    await _roomsCtrl.close();
    for (final c in _msgCtrls.values) {
      await c.close();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

List<ChatMessage> _makeHistory(int count) {
  return List<ChatMessage>.generate(
    count,
    (i) => ChatMessage(
      id: '\$ev_$i:example.org',
      roomId: _PaginatingFakeMatrixService.roomId,
      senderId: '@alice:example.org',
      senderName: 'Alice',
      body: 'Message #$i',
      timestampMs: 1700000000000 + i * 1000,
      isOwn: i.isEven,
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
  });

  group('AppController.ensureEventLoaded', () {
    test('returns already loaded message without calling fetchRoomEvent', () async {
      final history = _makeHistory(15);
      final fake = _PaginatingFakeMatrixService(fullHistory: history);
      final ctrl = AppController(
        matrixService: fake,
        secureStorage: InMemorySecureStorage(),
      );
      addTearDown(ctrl.dispose);

      await ctrl.selectRoom(_PaginatingFakeMatrixService.roomId);

      final loaded = await ctrl.ensureEventLoaded(
        _PaginatingFakeMatrixService.roomId,
        r'$ev_14:example.org',
      );
      expect(loaded?.id, r'$ev_14:example.org');
      expect(fake.fetchRoomEventCalls, 0);
    });

    test('fetches unloaded event once, caches it, deduplicates in-flight, and clears on logout', () async {
      final history = _makeHistory(10);
      const oldParent = ChatMessage(
        id: r'$ev_ancient:example.org',
        roomId: _PaginatingFakeMatrixService.roomId,
        senderId: '@bob:example.org',
        senderName: 'Bob',
        body: 'Ancient pinned message',
        timestampMs: 1690000000000,
        isOwn: false,
      );
      final fake = _PaginatingFakeMatrixService(
        fullHistory: history,
        remoteEvents: const {r'$ev_ancient:example.org': oldParent},
      );
      final ctrl = AppController(
        matrixService: fake,
        secureStorage: InMemorySecureStorage(),
      );
      addTearDown(ctrl.dispose);

      await ctrl.selectRoom(_PaginatingFakeMatrixService.roomId);
      expect(
        ctrl.findMessageById(
          _PaginatingFakeMatrixService.roomId,
          r'$ev_ancient:example.org',
        ),
        isNull,
      );

      // Concurrent calls deduplicate to a single backend RPC.
      final completer = Completer<ChatMessage?>();
      fake.pendingFetchCompleter = completer;
      final f1 = ctrl.ensureEventLoaded(
        _PaginatingFakeMatrixService.roomId,
        r'$ev_ancient:example.org',
      );
      final f2 = ctrl.ensureEventLoaded(
        _PaginatingFakeMatrixService.roomId,
        r'$ev_ancient:example.org',
      );
      completer.complete(oldParent);
      final results = await Future.wait<ChatMessage?>([f1, f2]);
      fake.pendingFetchCompleter = null;

      expect(results[0]?.body, 'Ancient pinned message');
      expect(results[1]?.body, 'Ancient pinned message');
      expect(fake.fetchRoomEventCalls, 1);

      // Subsequent lookup hits cache and findMessageById resolves it.
      final cached = await ctrl.ensureEventLoaded(
        _PaginatingFakeMatrixService.roomId,
        r'$ev_ancient:example.org',
      );
      expect(cached?.id, r'$ev_ancient:example.org');
      expect(fake.fetchRoomEventCalls, 1);
      expect(
        ctrl.findMessageById(
          _PaginatingFakeMatrixService.roomId,
          r'$ev_ancient:example.org',
        )?.body,
        'Ancient pinned message',
      );

      // Missing/redacted event returns null cleanly.
      final missing = await ctrl.ensureEventLoaded(
        _PaginatingFakeMatrixService.roomId,
        r'$ev_404:example.org',
      );
      expect(missing, isNull);

      // Logout clears _fetchedEventCache.
      await ctrl.logout();
      expect(
        ctrl.findMessageById(
          _PaginatingFakeMatrixService.roomId,
          r'$ev_ancient:example.org',
        ),
        isNull,
      );
    });
  });

  group('AppController.jumpToEventOrPaginate', () {
    test('paginates backwards until target is found and updates jump nonce', () async {
      // 35 total messages; initial page loads newest 10 ($ev_25..$ev_34).
      // Target $ev_7 requires 2 backward pagination pages (10 -> 20 -> 30).
      final history = _makeHistory(35);
      final fake = _PaginatingFakeMatrixService(fullHistory: history);
      final ctrl = AppController(
        matrixService: fake,
        secureStorage: InMemorySecureStorage(),
      );
      addTearDown(ctrl.dispose);

      await ctrl.selectRoom(_PaginatingFakeMatrixService.roomId);
      final nonceBefore = ctrl.jumpToEventNonce;

      final ok = await ctrl.jumpToEventOrPaginate(
        _PaginatingFakeMatrixService.roomId,
        r'$ev_7:example.org',
        maxPages: 6,
      );
      expect(ok, isTrue);
      expect(fake.paginateCalls, 2);
      expect(ctrl.pendingJumpToEventId, r'$ev_7:example.org');
      expect(ctrl.jumpToEventNonce, nonceBefore + 1);
      expect(ctrl.pendingJumpNonce, ctrl.jumpToEventNonce);
    });

    test('stops at history start and returns false when event does not exist', () async {
      final history = _makeHistory(25);
      final fake = _PaginatingFakeMatrixService(fullHistory: history);
      final ctrl = AppController(
        matrixService: fake,
        secureStorage: InMemorySecureStorage(),
      );
      addTearDown(ctrl.dispose);

      await ctrl.selectRoom(_PaginatingFakeMatrixService.roomId);
      final nonceBefore = ctrl.jumpToEventNonce;

      final ok = await ctrl.jumpToEventOrPaginate(
        _PaginatingFakeMatrixService.roomId,
        r'$ev_nonexistent:example.org',
        maxPages: 6,
      );
      expect(ok, isFalse);
      expect(ctrl.hasReachedHistoryStart(_PaginatingFakeMatrixService.roomId), isTrue);
      expect(fake.paginateCalls, 2); // 10 -> 20 -> 25 (reached start)
      expect(ctrl.pendingJumpToEventId, isNull);
      expect(ctrl.jumpToEventNonce, nonceBefore);
    });

    test('respects maxPages budget when history is deeper than allowed pages', () async {
      final history = _makeHistory(100);
      final fake = _PaginatingFakeMatrixService(fullHistory: history);
      final ctrl = AppController(
        matrixService: fake,
        secureStorage: InMemorySecureStorage(),
      );
      addTearDown(ctrl.dispose);

      await ctrl.selectRoom(_PaginatingFakeMatrixService.roomId);

      final ok = await ctrl.jumpToEventOrPaginate(
        _PaginatingFakeMatrixService.roomId,
        r'$ev_0:example.org',
        maxPages: 2,
      );
      expect(ok, isFalse);
      expect(fake.paginateCalls, 2);
    });
  });

  group('estimateOffsetForIndex', () {
    test('produces monotonic clamped offsets for forward and reversed lists', () {
      final o0 = estimateOffsetForIndex(
        targetIndex: 0,
        itemCount: 100,
        maxScrollExtent: 7400,
        viewportExtent: 600,
      );
      final o50 = estimateOffsetForIndex(
        targetIndex: 50,
        itemCount: 100,
        maxScrollExtent: 7400,
        viewportExtent: 600,
      );
      final o99 = estimateOffsetForIndex(
        targetIndex: 99,
        itemCount: 100,
        maxScrollExtent: 7400,
        viewportExtent: 600,
      );
      expect(o0, 0.0);
      expect(o50, greaterThan(o0));
      expect(o50, lessThan(o99));
      expect(o99, 7400.0);

      // Reversed chronological index: oldest (0) is at maxScrollExtent, newest (99) is at 0.
      final rOldest = estimateOffsetForIndex(
        targetIndex: 0,
        itemCount: 100,
        maxScrollExtent: 7400,
        viewportExtent: 600,
        reverse: true,
      );
      final rNewest = estimateOffsetForIndex(
        targetIndex: 99,
        itemCount: 100,
        maxScrollExtent: 7400,
        viewportExtent: 600,
        reverse: true,
      );
      expect(rOldest, 7400.0);
      expect(rNewest, 0.0);
    });
  });

  group('scrollToTimelineIndex', () {
    testWidgets(
      'scrolls an off-screen item in a reversed variable-height ListView.builder into view',
      (tester) async {
        const count = 120;
        const targetChronologicalIdx = 15; // far off-screen near top of reversed list
        final scrollCtrl = ScrollController();
        addTearDown(scrollCtrl.dispose);
        final keys = List<GlobalKey>.generate(count, (_) => GlobalKey());

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                height: 400,
                child: ListView.builder(
                  controller: scrollCtrl,
                  reverse: true,
                  itemCount: count,
                  itemBuilder: (_, reverseIndex) {
                    final chronIdx = count - 1 - reverseIndex;
                    final rowHeight = 48.0 + (chronIdx % 4) * 24.0;
                    return Container(
                      key: keys[chronIdx],
                      height: rowHeight,
                      alignment: Alignment.centerLeft,
                      child: Text('Row $chronIdx'),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Confirm target is initially unmounted / off-screen.
        expect(keys[targetChronologicalIdx].currentContext, isNull);

        final future = scrollToTimelineIndex(
          scrollController: scrollCtrl,
          targetIndex: targetChronologicalIdx,
          itemCount: count,
          reverse: true,
          animate: false,
          resolveTargetContext: () => keys[targetChronologicalIdx].currentContext,
        );
        await tester.pumpAndSettle();
        final found = await future;

        expect(found, isTrue);
        expect(keys[targetChronologicalIdx].currentContext, isNotNull);
        expect(find.text('Row $targetChronologicalIdx'), findsOneWidget);
      },
    );
  });
}

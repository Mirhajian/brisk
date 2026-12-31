import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:brisk/core/localization.dart';
import 'package:brisk/platform/notification_service.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/platform/sound_service.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _RecordingNotificationService extends NotificationService {
  final List<({String id, String title, String body, String? roomId})> shown = [];

  @override
  Future<void> showMessageNotification({
    required String id,
    required String title,
    required String accountLabel,
    required String body,
    required BriskNotifSound sound,
    Uint8List? avatarBytes,
    bool isLocked = false,
    bool isGroup = false,
    String? senderName,
    String? roomId,
    String? accountUserId,
  }) async {
    shown.add((id: id, title: title, body: body, roomId: roomId));
  }
}

class _CoreFeaturesMatrixService extends FakeMatrixService {
  final StreamController<List<RoomSummary>> _roomsCtrl =
      StreamController<List<RoomSummary>>.broadcast();
  final Map<String, StreamController<List<ChatMessage>>> _msgCtrls = {};

  List<RoomSummary> stubRooms = const [];
  final Map<String, List<ChatMessage>> stubMessages = {};

  final List<({String roomId, String eventId})> markReadCalls = [];
  final List<({String roomId, String eventId})> markReadUpToCalls = [];
  final List<({String roomId, String eventId})> pinCalls = [];
  final List<({String roomId, String eventId})> unpinCalls = [];

  Object? throwOnPin;
  Object? throwOnUnpin;

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) =>
      (_msgCtrls[roomId] ??= StreamController<List<ChatMessage>>.broadcast())
          .stream;

  @override
  Future<List<RoomSummary>> loadRooms() async => List<RoomSummary>.from(stubRooms);

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      List<ChatMessage>.from(stubMessages[roomId] ?? const []);

  @override
  Future<void> markRead({required String roomId, required String eventId}) async {
    markReadCalls.add((roomId: roomId, eventId: eventId));
  }

  @override
  Future<void> markReadUpTo({
    required String roomId,
    required String eventId,
  }) async {
    markReadUpToCalls.add((roomId: roomId, eventId: eventId));
  }

  @override
  Future<void> pinMessage({required String roomId, required String eventId}) async {
    pinCalls.add((roomId: roomId, eventId: eventId));
    if (throwOnPin != null) throw throwOnPin!;
  }

  @override
  Future<void> unpinMessage({
    required String roomId,
    required String eventId,
  }) async {
    unpinCalls.add((roomId: roomId, eventId: eventId));
    if (throwOnUnpin != null) throw throwOnUnpin!;
  }

  void pushMessages(String roomId, List<ChatMessage> msgs) {
    stubMessages[roomId] = List<ChatMessage>.from(msgs);
    (_msgCtrls[roomId] ??= StreamController<List<ChatMessage>>.broadcast())
        .add(List<ChatMessage>.from(msgs));
  }

  void pushRooms(List<RoomSummary> rooms) {
    stubRooms = List<RoomSummary>.from(rooms);
    _roomsCtrl.add(List<RoomSummary>.from(rooms));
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

Future<({
  AppController ctrl,
  _CoreFeaturesMatrixService matrix,
  _RecordingNotificationService notifs,
  AppLockService lockService,
})> _createHarness({
  required List<RoomSummary> rooms,
  required Map<String, List<ChatMessage>> messages,
}) async {
  final matrix = _CoreFeaturesMatrixService()
    ..stubRooms = rooms
    ..stubMessages.addAll(messages);
  final notifs = _RecordingNotificationService();
  final lockService = AppLockService(
    read: (_) async => null,
    write: (_, _) async {},
    delete: (_) async {},
    canEvaluateBiometrics: () async => false,
  );
  final dir = Directory.systemTemp.createTempSync('brisk_f78913_test_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));

  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    notificationService: notifs,
    appLockService: lockService,
    storePathResolver: () async => dir.path,
  );
  addTearDown(ctrl.dispose);

  await ctrl.initialize();
  await ctrl.login(
    homeserverUrl: 'https://example.com',
    username: 'me',
    password: 'pw',
  );
  return (ctrl: ctrl, matrix: matrix, notifs: notifs, lockService: lockService);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Feature 7: Unread divider capture & monotonic scroll-visible read marking', () {
    test('captures unread divider once from ownLastReadEventId and clears on switch/send', () async {
      const room = RoomSummary(
        id: '!chat:example.com',
        displayName: 'Alice',
        lastMessage: 'third',
        unreadCount: 2,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: 4000,
        ownLastReadEventId: r'$m1',
      );
      const otherRoom = RoomSummary(
        id: '!other:example.com',
        displayName: 'Bob',
        lastMessage: 'hi',
        unreadCount: 0,
        isDirect: true,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: 1000,
      );
      final msgs = <ChatMessage>[
        const ChatMessage(
          id: r'$m1',
          roomId: '!chat:example.com',
          senderId: '@alice:example.com',
          senderName: 'Alice',
          body: 'already read',
          timestampMs: 1000,
          isOwn: false,
        ),
        const ChatMessage(
          id: r'$m2',
          roomId: '!chat:example.com',
          senderId: '@me:example.com',
          senderName: 'Me',
          body: 'my own reply',
          timestampMs: 2000,
          isOwn: true,
        ),
        const ChatMessage(
          id: r'$m3',
          roomId: '!chat:example.com',
          senderId: '@alice:example.com',
          senderName: 'Alice',
          body: 'first unread',
          timestampMs: 3000,
          isOwn: false,
        ),
        const ChatMessage(
          id: r'$m4',
          roomId: '!chat:example.com',
          senderId: '@alice:example.com',
          senderName: 'Alice',
          body: 'second unread',
          timestampMs: 4000,
          isOwn: false,
        ),
      ];

      final h = await _createHarness(
        rooms: const [room, otherRoom],
        messages: {'!chat:example.com': msgs, '!other:example.com': const []},
      );

      // Keep scrolled up so opening does not immediately auto-clear unread.
      h.ctrl.setTimelineScrolledUp('!chat:example.com', true);
      await h.ctrl.selectRoom('!chat:example.com');

      final divider = h.ctrl.unreadDividerForRoom('!chat:example.com');
      expect(divider, isNotNull);
      expect(divider!.firstUnreadEventId, r'$m3');
      expect(divider.initialUnreadCount, 2);

      // Subsequent message updates during the same visit keep the divider pinned.
      h.matrix.pushMessages('!chat:example.com', [
        ...msgs,
        const ChatMessage(
          id: r'$m5',
          roomId: '!chat:example.com',
          senderId: '@alice:example.com',
          senderName: 'Alice',
          body: 'third unread',
          timestampMs: 5000,
          isOwn: false,
        ),
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(
        h.ctrl.unreadDividerForRoom('!chat:example.com')?.firstUnreadEventId,
        r'$m3',
      );

      // Sending a message clears the visit divider.
      await h.ctrl.sendMessage('got it');
      expect(h.ctrl.unreadDividerForRoom('!chat:example.com'), isNull);

      // Re-open room with fallback unreadCount (no ownLastReadEventId), then switch away clears it.
      h.matrix.pushRooms([
        room.copyWith(unreadCount: 2, ownLastReadEventId: ''),
        otherRoom,
      ]);
      await h.ctrl.selectRoom('!other:example.com');
      h.ctrl.setTimelineScrolledUp('!chat:example.com', true);
      await h.ctrl.selectRoom('!chat:example.com');
      expect(
        h.ctrl.unreadDividerForRoom('!chat:example.com')?.firstUnreadEventId,
        r'$m4',
      );

      await h.ctrl.selectRoom('!other:example.com');
      expect(h.ctrl.unreadDividerForRoom('!chat:example.com'), isNull);
    });

    test(
      'markVisibleMessageRead enforces focus/lock gate, monotonic partial markReadUpTo, and Bug 9 bottom markRead',
      () async {
        const room = RoomSummary(
          id: '!chat:example.com',
          displayName: 'Alice',
          lastMessage: 'm4',
          unreadCount: 3,
          isDirect: true,
          isEncrypted: true,
          isAdminRoom: false,
          isPinned: false,
          memberCount: 2,
          lastTimestampMs: 4000,
          ownLastReadEventId: r'$m1',
        );
        final msgs = <ChatMessage>[
          const ChatMessage(
            id: r'$m1',
            roomId: '!chat:example.com',
            senderId: '@alice:example.com',
            senderName: 'Alice',
            body: 'm1',
            timestampMs: 1000,
            isOwn: false,
          ),
          const ChatMessage(
            id: r'$m2',
            roomId: '!chat:example.com',
            senderId: '@alice:example.com',
            senderName: 'Alice',
            body: 'm2',
            timestampMs: 2000,
            isOwn: false,
          ),
          const ChatMessage(
            id: r'$m3',
            roomId: '!chat:example.com',
            senderId: '@alice:example.com',
            senderName: 'Alice',
            body: 'm3',
            timestampMs: 3000,
            isOwn: false,
          ),
          const ChatMessage(
            id: r'$m4',
            roomId: '!chat:example.com',
            senderId: '@alice:example.com',
            senderName: 'Alice',
            body: 'm4',
            timestampMs: 4000,
            isOwn: false,
          ),
        ];

        final h = await _createHarness(
          rooms: const [room],
          messages: {'!chat:example.com': msgs},
        );
        h.ctrl.setTimelineScrolledUp('!chat:example.com', true);
        await h.ctrl.selectRoom('!chat:example.com');
        h.matrix.markReadCalls.clear();
        h.matrix.markReadUpToCalls.clear();

        // 1. Focus gate: unfocused window must NOT send any read receipt.
        h.ctrl.setWindowFocused(false);
        await h.ctrl.markVisibleMessageRead(
          roomId: '!chat:example.com',
          eventId: r'$m2',
          reachedLatest: false,
        );
        expect(h.matrix.markReadUpToCalls, isEmpty);
        expect(h.matrix.markReadCalls, isEmpty);

        // 2. Focus restored while scrolled up: partial read calls markReadUpTo (NOT markRead)
        // and updates local unreadCount to remaining non-own messages strictly after $m2 (2 left: $m3, $m4).
        h.ctrl.setWindowFocused(true);
        await h.ctrl.markVisibleMessageRead(
          roomId: '!chat:example.com',
          eventId: r'$m2',
          reachedLatest: false,
        );
        expect(h.matrix.markReadCalls, isEmpty);
        expect(h.matrix.markReadUpToCalls, [
          (roomId: '!chat:example.com', eventId: r'$m2'),
        ]);
        expect(h.ctrl.selectedRoom?.unreadCount, 2);

        // 3. Monotonicity: scrolling back up to $m1 must NOT move read marker backwards.
        await h.ctrl.markVisibleMessageRead(
          roomId: '!chat:example.com',
          eventId: r'$m1',
          reachedLatest: false,
        );
        expect(h.matrix.markReadUpToCalls.length, 1);

        // 4. Scrolling down to $m3 advances monotonically to 1 remaining unread.
        await h.ctrl.markVisibleMessageRead(
          roomId: '!chat:example.com',
          eventId: r'$m3',
          reachedLatest: false,
        );
        expect(h.matrix.markReadUpToCalls.length, 2);
        expect(h.matrix.markReadUpToCalls.last.eventId, r'$m3');
        expect(h.ctrl.selectedRoom?.unreadCount, 1);

        // 5. Reaching latest ($m4, reachedLatest: true): preserves Bug 9 by calling full
        // markRead and optimistically zeroing unreadCount!
        h.matrix.stubRooms = [room.copyWith(unreadCount: 0, ownLastReadEventId: r'$m4')];
        await h.ctrl.markVisibleMessageRead(
          roomId: '!chat:example.com',
          eventId: r'$m4',
          reachedLatest: true,
        );
        expect(h.matrix.markReadCalls, [
          (roomId: '!chat:example.com', eventId: r'$m4'),
        ]);
        expect(h.ctrl.selectedRoom?.unreadCount, 0);
      },
    );
  });

  group('Feature 8 & 9: Receipts equality and call/pin notification suppression', () {
    test('readReceipts changes trigger controller notification and preserve null timestamps', () async {
      const room = RoomSummary(
        id: '!grp:example.com',
        displayName: 'Team',
        lastMessage: 'hi',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 3,
        lastTimestampMs: 1000,
      );
      const baseMsg = ChatMessage(
        id: r'$own1',
        roomId: '!grp:example.com',
        senderId: '@me:example.com',
        senderName: 'Me',
        body: 'hi team',
        timestampMs: 1000,
        isOwn: true,
      );

      final h = await _createHarness(
        rooms: const [room],
        messages: {'!grp:example.com': const [baseMsg]},
      );
      await h.ctrl.selectRoom('!grp:example.com');

      var notified = 0;
      h.ctrl.addListener(() => notified++);

      // Push receipt update with one real timestamp and one null timestamp.
      h.matrix.pushMessages('!grp:example.com', [
        baseMsg.copyWith(
          deliveryStatus: DeliveryStatus.read,
          readReceipts: const [
            MessageReadReceipt(
              userId: '@bob:example.com',
              displayName: 'Bob',
              timestampMs: 5500,
            ),
            MessageReadReceipt(
              userId: '@carol:example.com',
              displayName: 'Carol',
              timestampMs: null,
            ),
          ],
        ),
      ]);
      await Future<void>.delayed(Duration.zero);

      expect(notified, greaterThan(0));
      final updated = h.ctrl.currentMessages.single;
      expect(updated.readReceipts.length, 2);
      expect(updated.readReceipts[0].timestampMs, 5500);
      expect(updated.readReceipts[1].timestampMs, isNull);
    });

    test('incoming call messages and pin system events skip _msgSub notifications', () async {
      const room = RoomSummary(
        id: '!dm:example.com',
        displayName: 'Alice',
        lastMessage: 'hello',
        unreadCount: 0,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: 1000,
      );
      const seedMsg = ChatMessage(
        id: r'$seed',
        roomId: '!dm:example.com',
        senderId: '@alice:example.com',
        senderName: 'Alice',
        body: 'hello',
        timestampMs: 1000,
        isOwn: false,
      );

      final h = await _createHarness(
        rooms: const [room],
        messages: {'!dm:example.com': const [seedMsg]},
      );
      await h.ctrl.selectRoom('!dm:example.com');
      h.ctrl.setWindowFocused(false);
      h.notifs.shown.clear();

      const callMsg = ChatMessage(
        id: r'$call_inv',
        roomId: '!dm:example.com',
        senderId: '@alice:example.com',
        senderName: 'Alice',
        body: 'Incoming voice call',
        timestampMs: 2000,
        isOwn: false,
        callId: 'c-1',
        callKind: 'incoming',
        callVideo: false,
      );
      const pinMsg = ChatMessage(
        id: r'$pin_ev',
        roomId: '!dm:example.com',
        senderId: '@alice:example.com',
        senderName: 'Alice',
        body: 'Alice pinned a message',
        timestampMs: 3000,
        isOwn: false,
        isNotice: true,
        systemEventKind: 'pinned_added',
        systemTargetEventId: r'$seed',
      );
      expect(callMsg.isCall, isTrue);
      expect(callMsg.isPinSystemEvent, isFalse);
      expect(pinMsg.isPinSystemEvent, isTrue);
      expect(pinMsg.isCall, isFalse);

      h.matrix.pushMessages('!dm:example.com', const [seedMsg, callMsg, pinMsg]);
      await Future<void>.delayed(Duration.zero);
      expect(h.notifs.shown, isEmpty);

      // Normal incoming text message still triggers notification when unfocused.
      const normalMsg = ChatMessage(
        id: r'$normal1',
        roomId: '!dm:example.com',
        senderId: '@alice:example.com',
        senderName: 'Alice',
        body: 'real chat message',
        timestampMs: 4000,
        isOwn: false,
      );
      h.matrix.pushMessages(
        '!dm:example.com',
        const [seedMsg, callMsg, pinMsg, normalMsg],
      );
      await Future<void>.delayed(Duration.zero);
      expect(h.notifs.shown.length, 1);
      expect(h.notifs.shown.single.body, 'real chat message');
    });
  });

  group('Feature 13: Pin permissions & localized EN/FA errors', () {
    test('togglePin blocks when canPinMessages is false and maps server M_FORBIDDEN cleanly in EN & FA', () async {
      const restrictedRoom = RoomSummary(
        id: '!grp:example.com',
        displayName: 'Announcements',
        lastMessage: 'hello',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 10,
        lastTimestampMs: 1000,
        canPinMessages: false,
      );
      const stalePermRoom = RoomSummary(
        id: '!grp2:example.com',
        displayName: 'General',
        lastMessage: 'hello',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 10,
        lastTimestampMs: 1000,
        canPinMessages: true,
      );
      const msg = ChatMessage(
        id: r'$m1',
        roomId: '!grp:example.com',
        senderId: '@alice:example.com',
        senderName: 'Alice',
        body: 'hello',
        timestampMs: 1000,
        isOwn: false,
      );

      final h = await _createHarness(
        rooms: const [restrictedRoom, stalePermRoom],
        messages: {
          '!grp:example.com': const [msg],
          '!grp2:example.com': const [msg],
        },
      );

      // English pre-check block.
      h.ctrl.setLanguage(AppLanguage.en);
      await h.ctrl.togglePin(restrictedRoom, msg);
      expect(h.matrix.pinCalls, isEmpty);
      expect(
        h.ctrl.sendError,
        "You don't have permission to pin messages in this room.",
      );

      // Persian pre-check block.
      h.ctrl.setLanguage(AppLanguage.fa);
      await h.ctrl.togglePin(restrictedRoom, msg);
      expect(h.matrix.pinCalls, isEmpty);
      expect(
        h.ctrl.sendError,
        'شما اجازه سنجاق کردن پیام در این گفتگو را ندارید.',
      );

      // Server M_FORBIDDEN: pin_permission_denied fallback (never leaks raw exception text).
      h.matrix.throwOnPin = Exception('AnyhowException(M_FORBIDDEN: pin_permission_denied)');
      h.ctrl.setLanguage(AppLanguage.en);
      await h.ctrl.togglePin(stalePermRoom, msg);
      expect(h.matrix.pinCalls.length, 1);
      expect(
        h.ctrl.sendError,
        "You don't have permission to pin messages in this room.",
      );
      expect(h.ctrl.sendError!.contains('AnyhowException'), isFalse);

      h.ctrl.setLanguage(AppLanguage.fa);
      await h.ctrl.togglePin(stalePermRoom, msg);
      expect(
        h.ctrl.sendError,
        'شما اجازه سنجاق کردن پیام در این گفتگو را ندارید.',
      );
    });
  });
}

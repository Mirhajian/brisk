import 'dart:async';

import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/shell_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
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

class _TrackingDesktopMatrixService extends FakeMatrixService {
  _TrackingDesktopMatrixService({
    required List<RoomSummary> initialRooms,
    required Map<String, List<ChatMessage>> initialMessages,
  })  : _rooms = List<RoomSummary>.from(initialRooms),
        _messagesByRoom = {
          for (final e in initialMessages.entries)
            e.key: List<ChatMessage>.from(e.value),
        };

  final List<RoomSummary> _rooms;
  final Map<String, List<ChatMessage>> _messagesByRoom;
  final _roomsCtrl = StreamController<List<RoomSummary>>.broadcast();
  final _msgCtrls = <String, StreamController<List<ChatMessage>>>{};

  final List<({String roomId, String eventId})> markReadCalls = [];
  final Set<String> _locallyReadRooms = <String>{};

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) =>
      (_msgCtrls[roomId] ??= StreamController<List<ChatMessage>>.broadcast())
          .stream;

  List<RoomSummary> _effectiveRooms() => _rooms
      .map(
        (r) => (!r.isInvite && _locallyReadRooms.contains(r.id))
            ? r.copyWith(unreadCount: 0)
            : r,
      )
      .toList();

  @override
  Future<List<RoomSummary>> loadRooms() async => _effectiveRooms();

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      List<ChatMessage>.from(_messagesByRoom[roomId] ?? const []);

  @override
  Future<void> markRead({
    required String roomId,
    required String eventId,
  }) async {
    markReadCalls.add((roomId: roomId, eventId: eventId));
    _locallyReadRooms.add(roomId);
  }

  void pushIncomingMessage({
    required String roomId,
    required ChatMessage message,
    required int newUnreadCount,
  }) {
    _locallyReadRooms.remove(roomId);
    final list = List<ChatMessage>.from(_messagesByRoom[roomId] ?? const [])
      ..add(message);
    _messagesByRoom[roomId] = list;
    final idx = _rooms.indexWhere((r) => r.id == roomId);
    if (idx != -1) {
      _rooms[idx] = _rooms[idx].copyWith(
        lastMessage: message.body,
        lastTimestampMs: message.timestampMs,
        unreadCount: newUnreadCount,
      );
    }
    (_msgCtrls[roomId] ??= StreamController<List<ChatMessage>>.broadcast())
        .add(list);
    _roomsCtrl.add(_effectiveRooms());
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

List<RoomSummary> _sampleRooms({int saraUnread = 3, int adminUnread = 1}) => [
      RoomSummary(
        id: '!dm:example.org',
        displayName: 'Sara',
        lastMessage: 'Are you free?',
        unreadCount: saraUnread,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: 1735130000000,
      ),
      RoomSummary(
        id: '!admin:example.org',
        displayName: 'Conduit Admin',
        lastMessage: 'Server ready',
        unreadCount: adminUnread,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: true,
        isPinned: true,
        memberCount: 2,
        lastTimestampMs: 1735129000000,
        canonicalAlias: '#admins:example.org',
      ),
    ];

Map<String, List<ChatMessage>> _sampleMessages() => {
      '!dm:example.org': const [
        ChatMessage(
          id: r'$sara1',
          roomId: '!dm:example.org',
          senderId: '@sara:example.org',
          senderName: 'Sara',
          body: 'Are you free?',
          timestampMs: 1735130000000,
          isOwn: false,
        ),
      ],
      '!admin:example.org': const [
        ChatMessage(
          id: r'$admin1',
          roomId: '!admin:example.org',
          senderId: '@conduit:example.org',
          senderName: 'conduit',
          body: 'Server ready',
          timestampMs: 1735129000000,
          isOwn: false,
          isNotice: true,
        ),
      ],
    };

Widget _wrapShell(AppController ctrl, {GlobalKey<NavigatorState>? navKey}) {
  return MaterialApp(
    navigatorKey: navKey,
    theme: BriskTheme.build(
      Brightness.dark,
      BriskAccent.azure,
      preset: BriskThemePreset.nightBlue,
    ),
    home: ShellScreen(controller: ctrl),
  );
}

Future<void> _pumpFrames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 250));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BUG-A2-05: Desktop ShellScreen timeline visibility sync', () {
    testWidgets(
      'compact mode showing chat list sets isTimelineVisible=false so hidden chats are not silently marked read',
      timeout: const Timeout(Duration(seconds: 20)),
      (tester) async {
        tester.view.physicalSize = const Size(500, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final matrix = _TrackingDesktopMatrixService(
          initialRooms: _sampleRooms(saraUnread: 3, adminUnread: 1),
          initialMessages: _sampleMessages(),
        );
        final ctrl = AppController(
          matrixService: matrix,
          secureStorage: InMemorySecureStorage(),
          appLockService: _NoopLock(),
          storePathResolver: () async => '/tmp/brisk_bug_a2_05_compact',
        );
        ctrl.animationsEnabled = false;
        ctrl.soundEnabled = false;
        addTearDown(ctrl.dispose);

        await tester.runAsync(() async {
          await ctrl.initialize();
          ctrl.setTimelineVisible(false);
          await ctrl.login(
            homeserverUrl: 'https://example.org',
            username: 'alice',
            password: 'password123',
          );
          // Simulate a room already selected before entering compact ShellScreen,
          // without opening the compact timeline view (_compactShowTimeline=false).
          await ctrl.selectRoom('!dm:example.org');
          ctrl.setTimelineVisible(true); // Simulate default desktop state before fix.
          matrix.markReadCalls.clear();
        });

        await tester.pumpWidget(_wrapShell(ctrl));
        await _pumpFrames(tester);

        // Compact mode starts on the chat list, NOT the timeline.
        expect(ctrl.isTimelineVisible, isFalse);
        expect(ctrl.isRoomViewportVisible('!dm:example.org'), isFalse);

        // Incoming message while viewing the compact chat list must NOT be marked read.
        matrix.pushIncomingMessage(
          roomId: '!dm:example.org',
          message: const ChatMessage(
            id: r'$sara2',
            roomId: '!dm:example.org',
            senderId: '@sara:example.org',
            senderName: 'Sara',
            body: 'Ping while on chat list',
            timestampMs: 1735130010000,
            isOwn: false,
          ),
          newUnreadCount: 4,
        );
        await _pumpFrames(tester);

        expect(matrix.markReadCalls, isEmpty);
        expect(
          ctrl.allRooms.firstWhere((r) => r.id == '!dm:example.org').unreadCount,
          4,
        );

        // Tap Sara in the compact chat list -> opens timeline and marks read.
        await tester.tap(
          find.byKey(const ValueKey('chat-row-@alice:example.org-!dm:example.org')),
        );
        await _pumpFrames(tester);

        expect(ctrl.isTimelineVisible, isTrue);
        expect(ctrl.isRoomViewportVisible('!dm:example.org'), isTrue);
        expect(
          ctrl.isRoomActivelyVisible('!dm:example.org'),
          isTrue,
          reason:
              'scrolledUp=${ctrl.isTimelineScrolledUp('!dm:example.org')} msgs=${ctrl.currentMessages.map((m) => m.id).toList()} unread=${ctrl.selectedRoom?.unreadCount} calls=${matrix.markReadCalls}',
        );
        expect(
          matrix.markReadCalls.any((c) => c.roomId == '!dm:example.org'),
          isTrue,
          reason:
              'scrolledUp=${ctrl.isTimelineScrolledUp('!dm:example.org')} msgs=${ctrl.currentMessages.map((m) => m.id).toList()} unread=${ctrl.selectedRoom?.unreadCount} calls=${matrix.markReadCalls}',
        );
        expect(
          ctrl.allRooms.firstWhere((r) => r.id == '!dm:example.org').unreadCount,
          0,
        );

        // Tap Back to return to compact chat list -> timeline becomes hidden again.
        matrix.markReadCalls.clear();
        await tester.tap(find.byIcon(LucideIcons.chevronLeftDir).first);
        await _pumpFrames(tester);

        expect(ctrl.isTimelineVisible, isFalse);
        expect(ctrl.isRoomViewportVisible('!dm:example.org'), isFalse);

        // Another incoming message while back on chat list must NOT be marked read.
        matrix.pushIncomingMessage(
          roomId: '!dm:example.org',
          message: const ChatMessage(
            id: r'$sara3',
            roomId: '!dm:example.org',
            senderId: '@sara:example.org',
            senderName: 'Sara',
            body: 'Second ping while hidden',
            timestampMs: 1735130020000,
            isOwn: false,
          ),
          newUnreadCount: 1,
        );
        await _pumpFrames(tester);

        expect(matrix.markReadCalls, isEmpty);
        expect(
          ctrl.allRooms.firstWhere((r) => r.id == '!dm:example.org').unreadCount,
          1,
        );
      },
    );

    testWidgets(
      'wide desktop syncs isTimelineVisible across Settings, Calls, Peer Profile, Admin Console, modal route, resize, and dispose',
      timeout: const Timeout(Duration(seconds: 20)),
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final matrix = _TrackingDesktopMatrixService(
          initialRooms: _sampleRooms(saraUnread: 2, adminUnread: 1),
          initialMessages: _sampleMessages(),
        );
        final ctrl = AppController(
          matrixService: matrix,
          secureStorage: InMemorySecureStorage(),
          appLockService: _NoopLock(),
          storePathResolver: () async => '/tmp/brisk_bug_a2_05_wide',
        );
        ctrl.animationsEnabled = false;
        ctrl.soundEnabled = false;
        addTearDown(ctrl.dispose);

        await tester.runAsync(() async {
          await ctrl.initialize();
          await ctrl.login(
            homeserverUrl: 'https://example.org',
            username: 'alice',
            password: 'password123',
          );
          await ctrl.selectRoom('!dm:example.org');
        });

        final navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(_wrapShell(ctrl, navKey: navKey));
        await _pumpFrames(tester);

        // Wide desktop with selected room -> timeline is visible.
        expect(ctrl.isTimelineVisible, isTrue);
        expect(ctrl.isRoomViewportVisible('!dm:example.org'), isTrue);

        // 1. Resize wide -> compact (chat list shown since _compactShowTimeline is false) -> timeline hidden.
        tester.view.physicalSize = const Size(500, 800);
        await _pumpFrames(tester);
        expect(ctrl.isTimelineVisible, isFalse);

        // Resize back to wide -> timeline visible.
        tester.view.physicalSize = const Size(1280, 800);
        await _pumpFrames(tester);
        expect(ctrl.isTimelineVisible, isTrue);

        // 2. Switch to Settings -> timeline hidden; incoming msg stays unread.
        matrix.markReadCalls.clear();
        ctrl.setSidebarSection(AppSidebarSection.settings);
        await _pumpFrames(tester);

        expect(ctrl.isTimelineVisible, isFalse);
        expect(ctrl.isRoomViewportVisible('!dm:example.org'), isFalse);

        matrix.pushIncomingMessage(
          roomId: '!dm:example.org',
          message: const ChatMessage(
            id: r'$sara_settings',
            roomId: '!dm:example.org',
            senderId: '@sara:example.org',
            senderName: 'Sara',
            body: 'Sent while in settings',
            timestampMs: 1735130030000,
            isOwn: false,
          ),
          newUnreadCount: 1,
        );
        await _pumpFrames(tester);
        expect(matrix.markReadCalls, isEmpty);
        expect(
          ctrl.allRooms.firstWhere((r) => r.id == '!dm:example.org').unreadCount,
          1,
        );

        // Return to Chats -> timeline visible again & unread clears cleanly.
        ctrl.setSidebarSection(AppSidebarSection.chats);
        await _pumpFrames(tester);
        expect(ctrl.isTimelineVisible, isTrue);
        expect(ctrl.isRoomViewportVisible('!dm:example.org'), isTrue);
        expect(
          ctrl.isRoomActivelyVisible('!dm:example.org'),
          isTrue,
          reason:
              'scrolledUp=${ctrl.isTimelineScrolledUp('!dm:example.org')} msgs=${ctrl.currentMessages.map((m) => m.id).toList()} unread=${ctrl.selectedRoom?.unreadCount} calls=${matrix.markReadCalls}',
        );
        expect(
          matrix.markReadCalls.any((c) => c.roomId == '!dm:example.org'),
          isTrue,
          reason:
              'scrolledUp=${ctrl.isTimelineScrolledUp('!dm:example.org')} msgs=${ctrl.currentMessages.map((m) => m.id).toList()} unread=${ctrl.selectedRoom?.unreadCount} calls=${matrix.markReadCalls}',
        );
        expect(
          ctrl.allRooms.firstWhere((r) => r.id == '!dm:example.org').unreadCount,
          0,
        );

        // 2. Switch to Calls tab -> timeline hidden.
        ctrl.setSidebarSection(AppSidebarSection.calls);
        await _pumpFrames(tester);
        expect(ctrl.isTimelineVisible, isFalse);
        expect(ctrl.isRoomViewportVisible('!dm:example.org'), isFalse);

        ctrl.setSidebarSection(AppSidebarSection.chats);
        await _pumpFrames(tester);
        expect(ctrl.isTimelineVisible, isTrue);

        // 3. Open Peer Profile (Ctrl+I shortcut) -> replaces TimelinePane.
        matrix.markReadCalls.clear();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await _pumpFrames(tester);
        expect(ctrl.isTimelineVisible, isFalse);
        expect(ctrl.isRoomViewportVisible('!dm:example.org'), isFalse);

        matrix.pushIncomingMessage(
          roomId: '!dm:example.org',
          message: const ChatMessage(
            id: r'$sara_profile',
            roomId: '!dm:example.org',
            senderId: '@sara:example.org',
            senderName: 'Sara',
            body: 'Sent while viewing profile',
            timestampMs: 1735130040000,
            isOwn: false,
          ),
          newUnreadCount: 1,
        );
        await _pumpFrames(tester);
        expect(matrix.markReadCalls, isEmpty);

        // Close Peer Profile (Escape) -> timeline visible again & marks read.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _pumpFrames(tester);
        expect(ctrl.isTimelineVisible, isTrue);
        expect(
          matrix.markReadCalls.any((c) => c.roomId == '!dm:example.org'),
          isTrue,
        );

        // 4. Full-screen modal route pushed over ShellScreen -> timeline hidden.
        unawaited(
          showDialog<void>(
            context: navKey.currentContext!,
            builder: (_) => const AlertDialog(title: Text('Blocking modal')),
          ),
        );
        await _pumpFrames(tester);
        expect(ctrl.isTimelineVisible, isFalse);
        expect(ctrl.isRoomViewportVisible('!dm:example.org'), isFalse);

        navKey.currentState!.pop();
        await _pumpFrames(tester);
        expect(ctrl.isTimelineVisible, isTrue);

        // 5. Admin console mode hides regular chat timeline.
        await tester.runAsync(() => ctrl.selectRoom('!admin:example.org'));
        ctrl.setAdminConsoleMode(true);
        await _pumpFrames(tester);
        expect(ctrl.isTimelineVisible, isFalse);

        ctrl.setAdminConsoleMode(false);
        await _pumpFrames(tester);
        expect(ctrl.isTimelineVisible, isTrue);

        // 6. Disposing ShellScreen sets isTimelineVisible=false.
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await _pumpFrames(tester);
        expect(ctrl.isTimelineVisible, isFalse);
      },
    );
  });
}

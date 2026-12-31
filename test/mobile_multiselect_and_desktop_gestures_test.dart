import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/call_history_store.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/message_bubble.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:brisk/ui/timeline_pane.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

class _TestMatrixService extends FakeMatrixService {
  _TestMatrixService({
    required List<RoomSummary> rooms,
    required Map<String, List<ChatMessage>> messagesByRoom,
  })  : _rooms = List<RoomSummary>.from(rooms),
        _messagesByRoom = {
          for (final e in messagesByRoom.entries)
            e.key: List<ChatMessage>.from(e.value),
        };

  final List<RoomSummary> _rooms;
  final Map<String, List<ChatMessage>> _messagesByRoom;
  final List<({String roomId, String eventId})> deletedCalls = [];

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
      deviceId: 'DEV1',
      homeserverUrl: 'https://example.org',
      serverName: 'example.org',
      accessToken: 'tok',
    );
  }

  @override
  Future<List<RoomSummary>> loadRooms() async => List<RoomSummary>.from(_rooms);

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      List<ChatMessage>.from(_messagesByRoom[roomId] ?? const <ChatMessage>[]);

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
      ];

  @override
  Future<void> deleteMessage({
    required String roomId,
    required String eventId,
  }) async {
    deletedCalls.add((roomId: roomId, eventId: eventId));
    _messagesByRoom[roomId]?.removeWhere((m) => m.id == eventId);
  }
}

Future<({AppController ctrl, _TestMatrixService matrix})> _createController(
  WidgetTester tester, {
  required List<RoomSummary> rooms,
  required Map<String, List<ChatMessage>> messagesByRoom,
  required String selectRoomId,
  AppLanguage language = AppLanguage.en,
}) async {
  SharedPreferences.setMockInitialValues({});
  final matrix = _TestMatrixService(
    rooms: rooms,
    messagesByRoom: messagesByRoom,
  );
  final dir = Directory.systemTemp.createTempSync('brisk_b7_gestures_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));

  final callHistory = CallHistoryStore();
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    appLockService: _NoopLock(),
    callHistoryStore: callHistory,
    storePathResolver: () async => dir.path,
  );
  ctrl.animationsEnabled = false;
  ctrl.language = language;
  await tester.runAsync(() async {
    await ctrl.login(
      homeserverUrl: 'https://example.org',
      username: 'me',
      password: 'password123',
    );
    await ctrl.selectRoom(selectRoomId);
  });
  return (ctrl: ctrl, matrix: matrix);
}

Future<void> _pumpMobile(
  WidgetTester tester,
  AppController ctrl,
) async {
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
  await tester.pumpAndSettle();
}

Future<void> _pumpDesktop(
  WidgetTester tester,
  AppController ctrl,
) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
      home: ListenableBuilder(
        listenable: ctrl,
        builder: (_, _) => Scaffold(
          body: Directionality(
            textDirection: ctrl.strings.direction,
            child: TimelinePane(controller: ctrl),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

RoomSummary _room({
  String id = '!room:example.org',
  String name = 'Team Room',
  bool canRedactOthers = false,
}) =>
    RoomSummary(
      id: id,
      displayName: name,
      lastMessage: '',
      unreadCount: 0,
      isDirect: false,
      isEncrypted: false,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 2,
      lastTimestampMs: 1000,
      canRedactOthers: canRedactOthers,
    );

ChatMessage _msg({
  required String id,
  required String body,
  String roomId = '!room:example.org',
  bool isOwn = false,
  String? mediaKind,
  int ts = 1700000001000,
  DeliveryStatus deliveryStatus = DeliveryStatus.sent,
  bool isLocalEcho = false,
}) =>
    ChatMessage(
      id: id,
      roomId: roomId,
      senderId: isOwn ? '@me:example.org' : '@alice:example.org',
      senderName: isOwn ? 'Me' : 'Alice',
      body: body,
      timestampMs: ts,
      isOwn: isOwn,
      mediaKind: mediaKind,
      deliveryStatus: deliveryStatus,
      isLocalEcho: isLocalEcho,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Mobile multi-select & canRedactOthers (Stage B #12 / BUG-A2-20)', () {
    testWidgets('long-press Select, tap second bubble, Copy joined text, Close',
        (tester) async {
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final env = await _createController(
        tester,
        rooms: [_room()],
        messagesByRoom: {
          '!room:example.org': [
            _msg(id: r'$m1', body: 'First message', isOwn: true, ts: 1000000),
            _msg(id: r'$m2', body: 'Second message', isOwn: true, ts: 1001000),
          ],
        },
        selectRoomId: '!room:example.org',
      );
      await _pumpMobile(tester, env.ctrl);

      // Long-press first message to open context menu -> tap Select.
      await tester.longPress(find.text('First message'));
      await tester.pumpAndSettle();
      expect(find.text('Select'), findsOneWidget);

      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('mobile-selection-bar')), findsOneWidget);
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      // Tap second bubble row to add it to selection.
      await tester.tap(find.byKey(const ValueKey(r'mobile-select-row-$m2')));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      // Tapping an already-selected row deselects it.
      await tester.tap(find.byKey(const ValueKey(r'mobile-select-row-$m2')));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);

      // Re-select second row and copy joined text.
      await tester.tap(find.byKey(const ValueKey(r'mobile-select-row-$m2')));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);

      // Copy joins text with newline and clears selection.
      await tester.tap(find.byKey(const ValueKey('mobile-selection-copy')));
      await tester.pumpAndSettle();
      expect(copiedText, 'First message\nSecond message');
      expect(find.byKey(const ValueKey('mobile-selection-bar')), findsNothing);

      // Re-enter selection mode and verify Close exits cleanly.
      await tester.longPress(find.text('First message'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-selection-bar')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('mobile-selection-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-selection-bar')), findsNothing);
    });

    testWidgets('FA selection bar renders Persian digits', (tester) async {
      final env = await _createController(
        tester,
        rooms: [_room()],
        messagesByRoom: {
          '!room:example.org': [
            _msg(id: r'$m1', body: 'پیام اول', isOwn: true, ts: 1000000),
            _msg(id: r'$m2', body: 'پیام دوم', isOwn: true, ts: 1001000),
          ],
        },
        selectRoomId: '!room:example.org',
        language: AppLanguage.fa,
      );
      await _pumpMobile(tester, env.ctrl);

      await tester.longPress(find.text('پیام اول'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('انتخاب'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey(r'mobile-select-row-$m2')));
      await tester.pumpAndSettle();

      expect(find.text('۲ انتخاب‌شده'), findsOneWidget);
    });

    testWidgets(
        'non-moderator cannot delete others message in menu or selection bar',
        (tester) async {
      final env = await _createController(
        tester,
        rooms: [_room(canRedactOthers: false)],
        messagesByRoom: {
          '!room:example.org': [
            _msg(id: r'$o1', body: 'Alice says hi', isOwn: false, ts: 1000000),
            _msg(id: r'$m1', body: 'My own msg', isOwn: true, ts: 1001000),
          ],
        },
        selectRoomId: '!room:example.org',
      );
      await _pumpMobile(tester, env.ctrl);

      // Single-message context menu hides Delete for Alice's message.
      await tester.longPress(find.text('Alice says hi'));
      await tester.pumpAndSettle();
      expect(find.text('Delete'), findsNothing);

      // Enter selection mode on Alice's message -> Delete button disabled.
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      final deleteBtn = tester.widget<IconButton>(
        find.byKey(const ValueKey('mobile-selection-delete')),
      );
      expect(deleteBtn.onPressed, isNull);
    });

    testWidgets(
        'moderator with canRedactOthers can delete others message on mobile',
        (tester) async {
      final env = await _createController(
        tester,
        rooms: [_room(canRedactOthers: true)],
        messagesByRoom: {
          '!room:example.org': [
            _msg(id: r'$o1', body: 'Alice spam', isOwn: false, ts: 1000000),
          ],
        },
        selectRoomId: '!room:example.org',
      );
      await _pumpMobile(tester, env.ctrl);

      await tester.longPress(find.text('Alice spam'));
      await tester.pumpAndSettle();
      expect(find.text('Delete'), findsOneWidget);

      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      final deleteBtn = tester.widget<IconButton>(
        find.byKey(const ValueKey('mobile-selection-delete')),
      );
      expect(deleteBtn.onPressed, isNotNull);

      await tester.tap(find.byKey(const ValueKey('mobile-selection-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();

      expect(env.matrix.deletedCalls, hasLength(1));
      expect(env.matrix.deletedCalls.first.eventId, r'$o1');
    });

    testWidgets('switching rooms clears mobile selection mode', (tester) async {
      final env = await _createController(
        tester,
        rooms: [
          _room(id: '!r1:example.org', name: 'Room 1'),
          _room(id: '!r2:example.org', name: 'Room 2'),
        ],
        messagesByRoom: {
          '!r1:example.org': [
            _msg(
              id: r'$m1',
              roomId: '!r1:example.org',
              body: 'Room 1 message',
              isOwn: true,
              ts: 1000000,
            ),
          ],
          '!r2:example.org': [
            _msg(
              id: r'$m2',
              roomId: '!r2:example.org',
              body: 'Room 2 message',
              isOwn: true,
              ts: 1001000,
            ),
          ],
        },
        selectRoomId: '!r1:example.org',
      );
      await _pumpMobile(tester, env.ctrl);

      await tester.longPress(find.text('Room 1 message'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-selection-bar')), findsOneWidget);

      await tester.runAsync(() => env.ctrl.selectRoom('!r2:example.org'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-selection-bar')), findsNothing);
    });
  });

  group('Desktop power gestures & moderator delete (Stage B #12 / BUG-A2-20)',
      () {
    testWidgets(
        'ArrowUp with empty composer edits last own text message; ignored when non-empty',
        (tester) async {
      final env = await _createController(
        tester,
        rooms: [_room()],
        messagesByRoom: {
          '!room:example.org': [
            _msg(id: r'$m1', body: 'Older own', isOwn: true, ts: 1000000),
            _msg(id: r'$m2', body: 'Latest own text', isOwn: true, ts: 1001000),
            _msg(
              id: r'$m3',
              body: 'Photo caption',
              isOwn: true,
              mediaKind: 'image',
              ts: 1002000,
            ),
            _msg(id: r'$o1', body: 'Alice reply', isOwn: false, ts: 1003000),
          ],
        },
        selectRoomId: '!room:example.org',
      );
      await _pumpDesktop(tester, env.ctrl);

      final composer = find.byType(TextField).first;
      await tester.tap(composer);
      await tester.pumpAndSettle();

      // Non-empty composer should NOT trigger Up-to-edit.
      await tester.enterText(composer, 'draft text');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(env.ctrl.editingMessage, isNull);

      // Clear composer and press ArrowUp while replying -> ignored.
      await tester.enterText(composer, '');
      await tester.pumpAndSettle();
      env.ctrl.startReply(
        _msg(id: r'$o1', body: 'Alice reply', isOwn: false, ts: 1003000),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(env.ctrl.editingMessage, isNull);

      // Cancel reply and press ArrowUp -> edits latest own text message ($m2).
      env.ctrl.cancelReply();
      await tester.pumpAndSettle();
      await tester.tap(composer);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(env.ctrl.editingMessage?.id, r'$m2');
      expect(
        tester.widget<TextField>(composer).controller?.text,
        'Latest own text',
      );
    });

    testWidgets(
        'double-clicking a desktop bubble starts replying and focuses composer',
        (tester) async {
      final env = await _createController(
        tester,
        rooms: [_room()],
        messagesByRoom: {
          '!room:example.org': [
            _msg(id: r'$o1', body: 'Reply target text', isOwn: false, ts: 1000000),
          ],
        },
        selectRoomId: '!room:example.org',
      );
      await _pumpDesktop(tester, env.ctrl);

      final bubble = find.byType(MessageBubble).first;
      final center = tester.getCenter(bubble);
      await tester.tapAt(center);
      await tester.pump(kDoubleTapMinTime + const Duration(milliseconds: 20));
      await tester.tapAt(center);
      await tester.pumpAndSettle();

      expect(env.ctrl.replyingTo?.id, r'$o1');
      final composerField = tester.widget<TextField>(find.byType(TextField).first);
      expect(composerField.focusNode?.hasFocus, isTrue);
    });

    testWidgets(
        'desktop moderator with canRedactOthers can delete another user message',
        (tester) async {
      final env = await _createController(
        tester,
        rooms: [_room(canRedactOthers: true)],
        messagesByRoom: {
          '!room:example.org': [
            _msg(id: r'$o1', body: 'Alice rule break', isOwn: false, ts: 1000000),
          ],
        },
        selectRoomId: '!room:example.org',
      );
      await _pumpDesktop(tester, env.ctrl);

      final bubble = tester.widget<MessageBubble>(find.byType(MessageBubble).first);
      expect(bubble.onDelete, isNotNull);

      bubble.onDelete!.call();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();

      expect(env.matrix.deletedCalls, hasLength(1));
      expect(env.matrix.deletedCalls.first.eventId, r'$o1');
    });

    testWidgets(
        'desktop non-moderator has null onDelete for another user message',
        (tester) async {
      final env = await _createController(
        tester,
        rooms: [_room(canRedactOthers: false)],
        messagesByRoom: {
          '!room:example.org': [
            _msg(id: r'$o1', body: 'Alice normal msg', isOwn: false, ts: 1000000),
          ],
        },
        selectRoomId: '!room:example.org',
      );
      await _pumpDesktop(tester, env.ctrl);

      final bubble = tester.widget<MessageBubble>(find.byType(MessageBubble).first);
      expect(bubble.onDelete, isNull);
    });

    testWidgets(
        'desktop multi-select respects canRedactOthers and disables double-click reply',
        (tester) async {
      final env = await _createController(
        tester,
        rooms: [_room(canRedactOthers: true)],
        messagesByRoom: {
          '!room:example.org': [
            _msg(id: r'$o1', body: 'Alice mod target', isOwn: false, ts: 1000000),
          ],
        },
        selectRoomId: '!room:example.org',
      );
      await _pumpDesktop(tester, env.ctrl);

      // Enter desktop selection mode via MessageBubble.onSelectStart.
      final bubble = tester.widget<MessageBubble>(find.byType(MessageBubble).first);
      bubble.onSelectStart?.call();
      await tester.pumpAndSettle();

      // Double-tapping while in selection mode should NOT start replying.
      final center = tester.getCenter(find.byType(MessageBubble).first);
      await tester.tapAt(center);
      await tester.pump(kDoubleTapMinTime + const Duration(milliseconds: 20));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(env.ctrl.replyingTo, isNull);

      // Re-select via onSelectStart if toggle cleared it, then verify Delete button is visible for moderator.
      if (find.text('1 selected').evaluate().isEmpty) {
        tester.widget<MessageBubble>(find.byType(MessageBubble).first).onSelectStart?.call();
        await tester.pumpAndSettle();
      }
      expect(find.text('Delete'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();

      expect(env.matrix.deletedCalls, hasLength(1));
      expect(env.matrix.deletedCalls.first.eventId, r'$o1');
    });
  });
}

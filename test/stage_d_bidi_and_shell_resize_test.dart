import 'dart:async';

import 'package:brisk/core/text_direction.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/saved_messages_helpers.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/shell_screen.dart';
import 'package:flutter/material.dart';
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

class _ResizeMatrixService extends FakeMatrixService {
  _ResizeMatrixService({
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

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) =>
      (_msgCtrls[roomId] ??= StreamController<List<ChatMessage>>.broadcast())
          .stream;

  @override
  Future<List<RoomSummary>> loadRooms() async => List<RoomSummary>.from(_rooms);

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      List<ChatMessage>.from(_messagesByRoom[roomId] ?? const []);

  @override
  Future<void> dispose() async {
    await _roomsCtrl.close();
    for (final c in _msgCtrls.values) {
      await c.close();
    }
    await super.dispose();
  }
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

  group('BUG-A2-21: BidiDetector inline code stripping', () {
    test('strips inline backtick code spans before detecting RTL text', () {
      expect(BidiDetector.detect('`foo` سلام'), TextDirection.rtl);
      expect(
        BidiDetector.detect('`git commit -m "fix"` این یک پیام فارسی است'),
        TextDirection.rtl,
      );
      expect(BidiDetector.detect('`foo` hello'), TextDirection.ltr);
      expect(
        BidiDetector.detect('`only_code`', fallback: TextDirection.rtl),
        TextDirection.rtl,
      );
    });
  });

  group('BUG-A2-21: saved_messages_helpers unified URL extraction', () {
    test('preserves balanced Wikipedia parens and trims trailing punctuation', () {
      final urls = extractSavedUrls(
        'Read https://en.wikipedia.org/wiki/Matrix_(protocol). '
        'Also (https://en.wikipedia.org/wiki/End-to-end_encryption)!',
      );
      expect(urls, [
        'https://en.wikipedia.org/wiki/Matrix_(protocol)',
        'https://en.wikipedia.org/wiki/End-to-end_encryption',
      ]);
    });

    test('strips Persian trailing punctuation and ignores blocked schemes', () {
      final urls = extractSavedUrls(
        'لینک https://example.org/a، و https://example.org/b؟ '
        'و javascript:https://evil.example',
      );
      expect(urls, ['https://example.org/a', 'https://example.org/b']);
    });

    test('extractSavedHashtags ignores fragments inside balanced-paren URLs', () {
      final tags = extractSavedHashtags(
        'See https://en.wikipedia.org/wiki/Matrix_(protocol)#History #matrix #پروژه',
      );
      expect(tags, ['matrix', 'پروژه']);
    });
  });

  group('BUG-A2-18: ShellScreen preserves selected chat on compact resize', () {
    testWidgets(
      'tapping a room in wide mode keeps timeline open when resized to 500x800',
      timeout: const Timeout(Duration(seconds: 20)),
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const rooms = [
          RoomSummary(
            id: '!dm:example.org',
            displayName: 'Sara',
            lastMessage: 'Hello from wide mode',
            unreadCount: 0,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
            lastTimestampMs: 1735130000000,
          ),
          RoomSummary(
            id: '!team:example.org',
            displayName: 'Design Team',
            lastMessage: 'Mockups ready',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 5,
            lastTimestampMs: 1735129000000,
          ),
        ];

        final matrix = _ResizeMatrixService(
          initialRooms: rooms,
          initialMessages: const {
            '!dm:example.org': [
              ChatMessage(
                id: r'$m1',
                roomId: '!dm:example.org',
                senderId: '@sara:example.org',
                senderName: 'Sara',
                body: 'Hello from wide mode',
                timestampMs: 1735130000000,
                isOwn: false,
              ),
            ],
            '!team:example.org': [
              ChatMessage(
                id: r'$m2',
                roomId: '!team:example.org',
                senderId: '@bob:example.org',
                senderName: 'Bob',
                body: 'Mockups ready',
                timestampMs: 1735129000000,
                isOwn: false,
              ),
            ],
          },
        );
        final ctrl = AppController(
          matrixService: matrix,
          secureStorage: InMemorySecureStorage(),
          appLockService: _NoopLock(),
          storePathResolver: () async => '/tmp/brisk_bug_a2_18_resize',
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
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(
              Brightness.dark,
              BriskAccent.azure,
              preset: BriskThemePreset.nightBlue,
            ),
            home: ShellScreen(controller: ctrl),
          ),
        );
        await _pumpFrames(tester);

        // User selects Sara in wide desktop mode.
        await tester.tap(
          find.byKey(const ValueKey('chat-row-@alice:example.org-!dm:example.org')),
        );
        await _pumpFrames(tester);

        expect(ctrl.selectedRoomId, '!dm:example.org');
        expect(ctrl.isTimelineVisible, isTrue);

        // Resize window from wide (1280x800) to compact (500x800).
        tester.view.physicalSize = const Size(500, 800);
        await _pumpFrames(tester);

        // Open chat must remain visible instead of snapping back to the list.
        expect(ctrl.isTimelineVisible, isTrue);
        expect(find.byIcon(LucideIcons.chevronLeftDir), findsWidgets);

        // Pressing Back in compact mode returns to the chat list cleanly.
        await tester.tap(find.byIcon(LucideIcons.chevronLeftDir).first);
        await _pumpFrames(tester);
        expect(ctrl.isTimelineVisible, isFalse);
      },
    );
  });
}

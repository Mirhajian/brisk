import 'dart:async';

import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _SdkTimelineFakeMatrix extends FakeMatrixService {
  final StreamController<TypingUpdateEvent> _typingCtrl =
      StreamController<TypingUpdateEvent>.broadcast();
  final StreamController<List<RoomSummary>> _roomsCtrl =
      StreamController<List<RoomSummary>>.broadcast();
  final Map<String, StreamController<List<ChatMessage>>> _msgCtrls = {};

  bool _sdkEnabled = true;
  int paginateCalls = 0;
  int loadMessagesCalls = 0;
  List<ChatMessage> stubMessages = const [];

  @override
  bool get useSdkTimeline => _sdkEnabled;

  @override
  Future<void> setUseSdkTimeline(bool enabled) async {
    _sdkEnabled = enabled;
  }

  @override
  Future<bool> getUseSdkTimeline() async => _sdkEnabled;

  @override
  Future<bool> paginateSdkTimelineBackwards(String roomId, {int limit = 80}) async {
    if (!_sdkEnabled) return false;
    paginateCalls++;
    return false;
  }

  @override
  Stream<TypingUpdateEvent> get typingStream => _typingCtrl.stream;

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) =>
      (_msgCtrls[roomId] ??= StreamController<List<ChatMessage>>.broadcast()).stream;

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async {
    loadMessagesCalls++;
    return stubMessages;
  }

  void pushTyping(String roomId, List<String> userIds) {
    _typingCtrl.add(TypingUpdateEvent(roomId: roomId, userIds: userIds));
  }

  void pushRooms(List<RoomSummary> rooms) {
    _roomsCtrl.add(rooms);
  }

  void pushMessages(String roomId, List<ChatMessage> msgs) {
    (_msgCtrls[roomId] ??= StreamController<List<ChatMessage>>.broadcast()).add(msgs);
  }

  @override
  Future<void> dispose() async {
    await _typingCtrl.close();
    await _roomsCtrl.close();
    for (final c in _msgCtrls.values) {
      await c.close();
    }
    await super.dispose();
  }
}

AppController _makeController(_SdkTimelineFakeMatrix matrix) => AppController(
      matrixService: matrix,
      secureStorage: InMemorySecureStorage(),
      appLockService: AppLockService(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
        canEvaluateBiometrics: () async => false,
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('themeNotifier ignores typing, room, and message ticks', () async {
    final matrix = _SdkTimelineFakeMatrix();
    final ctrl = _makeController(matrix);
    addTearDown(ctrl.dispose);

    ctrl.selectedRoomId = '!r1:example.com';
    // Prime snapshots once.
    ctrl.notifyListeners();

    var themeTicks = 0;
    var roomsTicks = 0;
    var typingTicks = 0;
    var timelineTicks = 0;
    ctrl.themeNotifier.addListener(() => themeTicks++);
    ctrl.roomsNotifier.addListener(() => roomsTicks++);
    ctrl.typingNotifier.addListener(() => typingTicks++);
    ctrl.timelineNotifier.addListener(() => timelineTicks++);

    // 1. Typing update via PresenceStore wakes typingNotifier (BUG-009) but NOT theme/rooms.
    ctrl.presenceStore.setTypingUsers('!r1:example.com', const ['@bob:example.com']);
    ctrl.notifyListeners();
    expect(typingTicks, 1);
    expect(themeTicks, 0);
    expect(roomsTicks, 0);

    // 2. Message-only mutation (empty searchQuery).
    ctrl.emitTimelineChanged();
    expect(themeTicks, 0);
    expect(roomsTicks, 0);
    expect(timelineTicks, 1);
    expect(typingTicks, 1);

    // 3. Room mutation updates roomsNotifier, NOT themeNotifier or typingNotifier.
    ctrl.emitRoomsChanged();
    expect(themeTicks, 0);
    expect(roomsTicks, 1);
    expect(typingTicks, 1);

    // 4. Actual theme change wakes themeNotifier, NOT typingNotifier.
    ctrl.setThemePreset(BriskThemePreset.nightBlue);
    expect(themeTicks, 1);
    expect(typingTicks, 1);
  });

  test('useSdkTimeline defaults true and loadOlderMessages falls back cleanly', () async {
    final matrix = _SdkTimelineFakeMatrix()
      ..stubMessages = [
        ChatMessage(
          id: '\$m1',
          roomId: '!r1:example.com',
          senderId: '@alice:example.com',
          senderName: 'alice',
          body: 'hello',
          timestampMs: 1000,
          isOwn: true,
        ),
      ];
    final ctrl = _makeController(matrix);
    addTearDown(ctrl.dispose);

    expect(ctrl.useSdkTimeline, isTrue);
    expect(await ctrl.getUseSdkTimeline(), isTrue);

    await ctrl.loadOlderMessages('!r1:example.com');
    expect(matrix.paginateCalls, 1);
    expect(matrix.loadMessagesCalls, 1);

    // Roll back to legacy path.
    await ctrl.setUseSdkTimeline(false);
    expect(ctrl.useSdkTimeline, isFalse);
    expect(await ctrl.getUseSdkTimeline(), isFalse);

    await ctrl.loadOlderMessages('!r1:example.com');
    expect(matrix.paginateCalls, 1); // legacy fallback skips SDK pagination
    expect(matrix.loadMessagesCalls, 2);
  });

  test('markChatListVisible invokes reportFullyDrawn exactly once', () async {
    final calls = <String>[];
    const channel = MethodChannel('io.github.mirhajian.brisk/native');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return true;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final matrix = _SdkTimelineFakeMatrix();
    final ctrl = _makeController(matrix);
    addTearDown(ctrl.dispose);

    ctrl.markChatListVisible();
    ctrl.markChatListVisible();
    await Future<void>.delayed(Duration.zero);

    expect(calls, equals(['reportFullyDrawn']));
  });
}

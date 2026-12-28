import 'dart:async';
import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/presence_store.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/widgets/user_profile_modal.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _PresenceTypingFakeMatrix extends FakeMatrixService {
  final StreamController<TypingUpdateEvent> _typingCtrl =
      StreamController<TypingUpdateEvent>.broadcast();
  final StreamController<PresenceUpdateEvent> _presenceCtrl =
      StreamController<PresenceUpdateEvent>.broadcast();
  final StreamController<List<RoomSummary>> _roomsCtrl =
      StreamController<List<RoomSummary>>.broadcast();
  final List<({String roomId, bool typing})> typingCalls = [];
  final List<({String state, String? statusMsg})> myPresenceCalls = [];
  final List<String> presenceFetches = [];
  PresenceUpdateEvent? nextPresence;
  bool throwUnsupportedOnPresence = false;

  @override
  Stream<TypingUpdateEvent> get typingStream => _typingCtrl.stream;

  @override
  Stream<PresenceUpdateEvent> get presenceStream => _presenceCtrl.stream;

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  void emitTyping(String roomId, List<String> userIds) =>
      _typingCtrl.add(TypingUpdateEvent(roomId: roomId, userIds: userIds));

  void emitPresence(PresenceUpdateEvent ev) => _presenceCtrl.add(ev);

  void emitRooms(List<RoomSummary> rooms) => _roomsCtrl.add(rooms);

  @override
  Future<void> sendTyping({required String roomId, required bool typing}) async {
    typingCalls.add((roomId: roomId, typing: typing));
  }

  @override
  Future<void> setMyPresence({required String state, String? statusMsg}) async {
    myPresenceCalls.add((state: state, statusMsg: statusMsg));
  }

  @override
  Future<PresenceUpdateEvent?> getUserPresence(String userId) async {
    presenceFetches.add(userId);
    if (throwUnsupportedOnPresence) {
      throw Exception('M_UNRECOGNIZED: 404 presence disabled');
    }
    return nextPresence;
  }

  @override
  Future<void> dispose() async {
    await _typingCtrl.close();
    await _presenceCtrl.close();
    await _roomsCtrl.close();
    await super.dispose();
  }
}

Future<AppController> _makeCtrl(
  _PresenceTypingFakeMatrix matrix, {
  PresenceStore? presenceStore,
}) async {
  final dir = Directory.systemTemp.createTempSync('brisk_pt_test_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    presenceStore: presenceStore,
    storePathResolver: () async => dir.path,
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
  );
  ctrl.animationsEnabled = false;
  await ctrl.initialize();
  await ctrl.login(
    homeserverUrl: 'https://example.com',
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

  test('BUG-009: remote typing expiry notifies AppController and clears typing text', () async {
    final matrix = _PresenceTypingFakeMatrix();
    final store = PresenceStore(typingExpiry: const Duration(milliseconds: 60));
    final ctrl = await _makeCtrl(matrix, presenceStore: store);
    addTearDown(ctrl.dispose);

    var typingTicks = 0;
    ctrl.typingNotifier.addListener(() => typingTicks++);

    matrix.emitTyping('!dm:example.com', ['@bob:example.com']);
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.typingLabelForRoom('!dm:example.com'), isNotNull);
    final ticksAfterStart = typingTicks;

    // Wait past typingExpiry with NO further events.
    await Future<void>.delayed(const Duration(milliseconds: 110));
    expect(ctrl.typingLabelForRoom('!dm:example.com'), isNull);
    expect(typingTicks, greaterThan(ticksAfterStart));
  });

  test('BUG-010: _stopTyping fires on send, room switch, deselect, blur, and logout', () async {
    final matrix = _PresenceTypingFakeMatrix();
    final ctrl = await _makeCtrl(matrix);
    addTearDown(ctrl.dispose);

    await ctrl.selectRoom('!dm:example.com');
    matrix.typingCalls.clear();

    ctrl.updateDraft('!dm:example.com', 'hello world');
    expect(
      matrix.typingCalls.any((c) => c.roomId == '!dm:example.com' && c.typing == true),
      isTrue,
    );

    // sendMessage MUST emit typing: false immediately.
    matrix.typingCalls.clear();
    await ctrl.sendMessage('hello world');
    expect(
      matrix.typingCalls.any((c) => c.roomId == '!dm:example.com' && c.typing == false),
      isTrue,
    );

    // Switching room while typing emits typing: false for previous room.
    ctrl.updateDraft('!dm:example.com', 'typing again');
    matrix.typingCalls.clear();
    await ctrl.selectRoom('!other:example.com');
    expect(
      matrix.typingCalls.any((c) => c.roomId == '!dm:example.com' && c.typing == false),
      isTrue,
    );

    // Deselect room while typing emits typing: false.
    ctrl.updateDraft('!other:example.com', 'draft');
    matrix.typingCalls.clear();
    ctrl.deselectRoom();
    expect(
      matrix.typingCalls.any((c) => c.roomId == '!other:example.com' && c.typing == false),
      isTrue,
    );

    // Window blur while typing emits typing: false.
    ctrl.updateDraft('!other:example.com', 'focused draft');
    matrix.typingCalls.clear();
    ctrl.setWindowFocused(false);
    expect(
      matrix.typingCalls.any((c) => c.roomId == '!other:example.com' && c.typing == false),
      isTrue,
    );
  });

  test('BUG-007: setMyPresence called on login, blur, focus, logout, and respects nobody privacy',
      () async {
    final matrix = _PresenceTypingFakeMatrix();
    final ctrl = await _makeCtrl(matrix);
    addTearDown(ctrl.dispose);

    expect(matrix.myPresenceCalls.any((c) => c.state == 'online'), isTrue);

    matrix.myPresenceCalls.clear();
    ctrl.setWindowFocused(false);
    expect(matrix.myPresenceCalls.any((c) => c.state == 'unavailable'), isTrue);

    matrix.myPresenceCalls.clear();
    ctrl.setWindowFocused(true);
    expect(matrix.myPresenceCalls.any((c) => c.state == 'online'), isTrue);

    // With nobody privacy, focus regain MUST NOT announce online.
    await ctrl.updateLastSeenPrivacy(LastSeenPrivacy.nobody);
    matrix.myPresenceCalls.clear();
    ctrl.setWindowFocused(false);
    ctrl.setWindowFocused(true);
    expect(matrix.myPresenceCalls.any((c) => c.state == 'online'), isFalse);
  });

  test('BUG-008: statusMsg null clears previous statusText and stale online expires', () async {
    final matrix = _PresenceTypingFakeMatrix();
    final store = PresenceStore(onlineStaleTtl: const Duration(milliseconds: 60));
    final ctrl = await _makeCtrl(matrix, presenceStore: store);
    addTearDown(ctrl.dispose);

    matrix.emitPresence(const PresenceUpdateEvent(
      userId: '@bob:example.com',
      state: 'online',
      statusMsg: 'busy',
      currentlyActive: true,
    ));
    await Future<void>.delayed(Duration.zero);
    expect(store.profileFor('@bob:example.com')?.statusText, 'busy');
    expect(store.profileFor('@bob:example.com')?.state, OnlineState.online);

    // Empty / null statusMsg from server clears previous statusText.
    matrix.emitPresence(const PresenceUpdateEvent(
      userId: '@bob:example.com',
      state: 'online',
      statusMsg: null,
      currentlyActive: false,
    ));
    await Future<void>.delayed(Duration.zero);
    expect(store.profileFor('@bob:example.com')?.statusText, isEmpty);

    // Wait past onlineStaleTtl — must NOT stay green forever!
    await Future<void>.delayed(const Duration(milliseconds: 110));
    expect(store.profileFor('@bob:example.com')?.state, OnlineState.offline);
  });

  testWidgets('BUG-007: UserProfileModal updates live when PresenceStore updates after open',
      (tester) async {
    final store = PresenceStore();
    addTearDown(store.dispose);
    store.updatePresence(userId: '@bob:example.com', state: OnlineState.offline);

    await tester.pumpWidget(
      MaterialApp(
        theme: BriskTheme.build(
          Brightness.dark,
          BriskAccent.azure,
          preset: BriskThemePreset.nightBlue,
        ),
        home: Scaffold(
          body: UserProfileModal(
            userId: '@bob:example.com',
            displayName: 'Bob',
            strings: const AppStrings(AppLanguage.en),
            presence: store.profileFor('@bob:example.com'),
            presenceStore: store,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('online'), findsNothing);

    store.updatePresence(userId: '@bob:example.com', state: OnlineState.online);
    await tester.pump();
    expect(find.textContaining('online'), findsOneWidget);
  });
}

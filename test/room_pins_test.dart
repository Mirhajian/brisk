import 'dart:async';
import 'dart:io';

import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/account_prefs_store.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/matrix_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/chat_list_pane.dart';
import 'package:brisk/ui/mobile/mobile_chat_list_view.dart';
import 'package:brisk/ui/widgets/brisk_icons.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _PinFakeMatrixService extends FakeMatrixService {
  final StreamController<SyncConnectionState> _syncCtrl =
      StreamController<SyncConnectionState>.broadcast();
  final StreamController<List<RoomSummary>> _roomsCtrl =
      StreamController<List<RoomSummary>>.broadcast();
  List<RoomSummary> currentRooms = const [];
  final List<({String roomId, bool pinned, double? order})> pinCalls = [];
  Object? throwOnSetPinned;

  @override
  Stream<SyncConnectionState> get syncStateStream => _syncCtrl.stream;

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Future<List<RoomSummary>> loadRooms() async => currentRooms;

  void emitRooms(List<RoomSummary> rooms) {
    currentRooms = rooms;
    _roomsCtrl.add(rooms);
  }

  void emitSync(SyncConnectionState state) => _syncCtrl.add(state);

  @override
  Future<void> setRoomPinned({
    required String roomId,
    required bool pinned,
    double? order,
  }) async {
    pinCalls.add((roomId: roomId, pinned: pinned, order: order));
    if (throwOnSetPinned != null) {
      throw throwOnSetPinned!;
    }
    currentRooms = [
      for (final r in currentRooms)
        if (r.id == roomId)
          RoomSummary(
            id: r.id,
            displayName: r.displayName,
            lastMessage: r.lastMessage,
            unreadCount: r.unreadCount,
            isDirect: r.isDirect,
            isEncrypted: r.isEncrypted,
            isAdminRoom: r.isAdminRoom,
            isPinned: pinned,
            pinOrder: pinned ? order : null,
            memberCount: r.memberCount,
            isInvite: r.isInvite,
            lastTimestampMs: r.lastTimestampMs,
            canonicalAlias: r.canonicalAlias,
            topic: r.topic,
            pinnedEventIds: r.pinnedEventIds,
            avatarUrl: r.avatarUrl,
            directPeerUserId: r.directPeerUserId,
          )
        else
          r,
    ];
    _roomsCtrl.add(currentRooms);
  }

  @override
  Future<void> dispose() async {
    await _syncCtrl.close();
    await _roomsCtrl.close();
    await super.dispose();
  }
}

Future<AppController> _makeController(_PinFakeMatrixService matrix) async {
  final dir = Directory.systemTemp.createTempSync('brisk_pins_test_');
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

  test('BUG-011: unpinning a server-pinned room sets isRoomPinned to false', () async {
    final matrix = _PinFakeMatrixService();
    final ctrl = await _makeController(matrix);
    addTearDown(ctrl.dispose);

    const serverPinned = RoomSummary(
      id: '!pinned:example.com',
      displayName: 'Pinned Chat',
      lastMessage: 'hi',
      unreadCount: 0,
      isDirect: true,
      isEncrypted: false,
      isAdminRoom: false,
      isPinned: true,
      memberCount: 2,
      lastTimestampMs: 1000,
    );
    matrix.emitRooms([serverPinned]);
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.isRoomPinned(ctrl.filteredRooms.singleWhere((r) => r.id == serverPinned.id)), isTrue);

    await ctrl.togglePinRoom(serverPinned.id);
    expect(
      ctrl.isRoomPinned(ctrl.filteredRooms.singleWhere((r) => r.id == serverPinned.id)),
      isFalse,
    );
    expect(matrix.pinCalls.last.roomId, serverPinned.id);
    expect(matrix.pinCalls.last.pinned, isFalse);
  });

  test('BUG-011: local pinned_rooms copy-not-delete migration and offline queue flush', () async {
    const uid = '@alice:example.org';
    SharedPreferences.setMockInitialValues({
      AccountPrefsStore.pinnedRoomsKeyFor(uid): ['!oldpin:example.com'],
      AccountPrefsStore.legacyPinnedRoomsKey: ['!oldpin:example.com'],
    });
    final matrix = _PinFakeMatrixService();
    matrix.throwOnSetPinned = Exception('offline socket error');
    final ctrl = await _makeController(matrix);
    addTearDown(ctrl.dispose);

    matrix.emitRooms([
      const RoomSummary(
        id: '!oldpin:example.com',
        displayName: 'Old Pin',
        lastMessage: 'hi',
        unreadCount: 0,
        isDirect: true,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: 1000,
      ),
      const RoomSummary(
        id: '!offline:example.com',
        displayName: 'Offline Pin',
        lastMessage: 'hey',
        unreadCount: 0,
        isDirect: true,
        isEncrypted: false,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: 2000,
      ),
    ]);
    await Future<void>.delayed(Duration.zero);

    // Offline pin toggle persists locally and shows as pinned immediately.
    await ctrl.togglePinRoom('!offline:example.com');
    expect(
      ctrl.isRoomPinned(ctrl.filteredRooms.singleWhere((r) => r.id == '!offline:example.com')),
      isTrue,
    );

    // Local keys MUST NOT be deleted (copy-not-delete).
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getStringList(AccountPrefsStore.pinnedRoomsKeyFor(uid)),
      ['!oldpin:example.com'],
    );
    expect(
      prefs.getStringList(AccountPrefsStore.legacyPinnedRoomsKey),
      ['!oldpin:example.com'],
    );

    // Reconnect flushes both migrated pin and offline queued pin.
    matrix.throwOnSetPinned = null;
    matrix.pinCalls.clear();
    matrix.emitSync(SyncConnectionState.syncing);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(
      matrix.pinCalls.any((c) => c.roomId == '!oldpin:example.com' && c.pinned),
      isTrue,
    );
    expect(
      matrix.pinCalls.any((c) => c.roomId == '!offline:example.com' && c.pinned),
      isTrue,
    );
  });

  testWidgets('BUG-012: desktop ChatListPane shows pin glyph on empty-preview and unread pinned rooms',
      (tester) async {
    final matrix = _PinFakeMatrixService();
    final ctrl = AppController(
      matrixService: matrix,
      secureStorage: InMemorySecureStorage(),
      storePathResolver: () async => Directory.systemTemp.path,
      appLockService: AppLockService(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
        canEvaluateBiometrics: () async => false,
      ),
    );
    ctrl.animationsEnabled = false;
    addTearDown(ctrl.dispose);

    await tester.runAsync(() async {
      await ctrl.initialize();
      await ctrl.login(
        homeserverUrl: 'https://example.com',
        username: 'alice',
        password: 'pw',
      );
      matrix.emitRooms([
        const RoomSummary(
          id: '!empty:example.com',
          displayName: 'Empty Preview',
          lastMessage: '',
          unreadCount: 0,
          isDirect: true,
          isEncrypted: false,
          isAdminRoom: false,
          isPinned: false,
          memberCount: 2,
          lastTimestampMs: 1000,
        ),
        const RoomSummary(
          id: '!unread:example.com',
          displayName: 'Unread Pinned',
          lastMessage: 'new message',
          unreadCount: 3,
          isDirect: true,
          isEncrypted: false,
          isAdminRoom: false,
          isPinned: true,
          memberCount: 2,
          lastTimestampMs: 2000,
        ),
      ]);
      await Future<void>.delayed(Duration.zero);
      await ctrl.togglePinRoom('!empty:example.com');
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: BriskTheme.build(
          Brightness.dark,
          BriskAccent.azure,
          preset: BriskThemePreset.nightBlue,
        ),
        home: Scaffold(
          body: SizedBox(
            width: 340,
            height: 700,
            child: ChatListPane(
              controller: ctrl,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Both the empty-preview local-pinned room AND unread server-pinned room MUST show pin glyph.
    expect(find.byType(BriskPinGlyph), findsNWidgets(2));
  });

  testWidgets('BUG-012: mobile chat list shows pin glyph on unread pinned room and accurate swipe label',
      (tester) async {
    final matrix = _PinFakeMatrixService();
    final ctrl = AppController(
      matrixService: matrix,
      secureStorage: InMemorySecureStorage(),
      storePathResolver: () async => Directory.systemTemp.path,
      appLockService: AppLockService(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
        canEvaluateBiometrics: () async => false,
      ),
    );
    ctrl.animationsEnabled = false;
    addTearDown(ctrl.dispose);

    await tester.runAsync(() async {
      await ctrl.initialize();
      await ctrl.login(
        homeserverUrl: 'https://example.com',
        username: 'alice',
        password: 'pw',
      );
      matrix.emitRooms([
        const RoomSummary(
          id: '!unread:example.com',
          displayName: 'Unread Pinned Mobile',
          lastMessage: 'ping',
          unreadCount: 2,
          isDirect: true,
          isEncrypted: false,
          isAdminRoom: false,
          isPinned: true,
          memberCount: 2,
          lastTimestampMs: 2000,
        ),
      ]);
      await Future<void>.delayed(Duration.zero);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: BriskTheme.build(
          Brightness.dark,
          BriskAccent.azure,
          preset: BriskThemePreset.nightBlue,
        ),
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 800,
            child: MobileChatListView(
              controller: ctrl,
              onOpenNewChat: () {},
              onSelectRoom: (_) {},
              onOpenSavedMessages: () {},
              onOpenAccountSwitcher: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.descendant(
        of: find.widgetWithText(Dismissible, 'Unread Pinned Mobile'),
        matching: find.byType(BriskPinGlyph),
      ),
      findsOneWidget,
    );

    // Drag start-to-end partially to reveal leading swipe background for unread room.
    final row = find.text('Unread Pinned Mobile');
    await tester.drag(row, const Offset(160, 0));
    await tester.pump();
    expect(find.text('Read'), findsOneWidget);
    expect(find.text('Pin'), findsNothing);
    expect(find.text('Unpin'), findsNothing);
  });
}

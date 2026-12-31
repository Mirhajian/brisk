import 'dart:async';
import 'dart:io';

import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:brisk/ui/timeline_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _DraftsFakeMatrixService extends FakeMatrixService {
  _DraftsFakeMatrixService({
    required this.roomsByAccount,
    required this.messagesByRoom,
  });

  final Map<String, List<RoomSummary>> roomsByAccount;
  final Map<String, List<ChatMessage>> messagesByRoom;
  String activeUserId = '@alice:example.org';

  final _roomsCtrl = StreamController<List<RoomSummary>>.broadcast();
  final _msgCtrls = <String, StreamController<List<ChatMessage>>>{};

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) =>
      (_msgCtrls[roomId] ??= StreamController<List<ChatMessage>>.broadcast())
          .stream;

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async {
    activeUserId = '@$username:example.org';
    return SessionInfo(
      userId: activeUserId,
      deviceId: 'DEV_$username',
      homeserverUrl: homeserverUrl,
      serverName: 'example.org',
      accessToken: 'tok_$username',
    );
  }

  @override
  Future<void> restoreSession({
    required SessionInfo session,
    required String storePath,
    required String storePassphrase,
  }) async {
    activeUserId = session.userId;
  }

  @override
  Future<bool> activateAccount(String userId) async {
    activeUserId = userId;
    return true;
  }

  @override
  Future<List<RoomSummary>> loadRooms() async =>
      List.of(roomsByAccount[activeUserId] ?? const []);

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      List.of(messagesByRoom[roomId] ?? const []);

  @override
  Future<void> dispose() async {
    await _roomsCtrl.close();
    for (final c in _msgCtrls.values) {
      await c.close();
    }
    await super.dispose();
  }
}

const _roomA = RoomSummary(
  id: '!roomA:example.org',
  displayName: 'Room A',
  lastMessage: 'hi',
  unreadCount: 0,
  isDirect: false,
  isEncrypted: true,
  isAdminRoom: false,
  isPinned: false,
  isInvite: false,
  memberCount: 2,
);

const _roomB = RoomSummary(
  id: '!roomB:example.org',
  displayName: 'Room B',
  lastMessage: 'yo',
  unreadCount: 0,
  isDirect: false,
  isEncrypted: true,
  isAdminRoom: false,
  isPinned: false,
  isInvite: false,
  memberCount: 2,
);

const _msg1 = ChatMessage(
  id: r'$msg1',
  roomId: '!roomA:example.org',
  senderId: '@alice:example.org',
  senderName: 'Alice',
  body: 'Original message body',
  timestampMs: 1735130000000,
  isOwn: true,
);

Future<({AppController ctrl, _DraftsFakeMatrixService matrix})> _mountTimeline(
  WidgetTester tester,
) async {
  tester.view.physicalSize = const Size(960, 700);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final dir = Directory.systemTemp.createTempSync('brisk_a2_12_ui_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));

  final matrix = _DraftsFakeMatrixService(
    roomsByAccount: {
      '@alice:example.org': const [_roomA],
    },
    messagesByRoom: {
      _roomA.id: const [_msg1],
    },
  );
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
  addTearDown(ctrl.dispose);

  await tester.runAsync(() async {
    await ctrl.initialize();
    await ctrl.login(
      homeserverUrl: 'https://example.org',
      username: 'alice',
      password: 'pw',
    );
    await ctrl.selectRoom(_roomA.id);
  });

  await tester.pumpWidget(
    MaterialApp(
      theme: BriskTheme.build(
        Brightness.dark,
        BriskAccent.azure,
        preset: BriskThemePreset.nightBlue,
      ),
      home: ListenableBuilder(
        listenable: ctrl,
        builder: (_, _) => Directionality(
          textDirection: ctrl.strings.direction,
          child: Scaffold(
            body: TimelinePane(controller: ctrl),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 50));
  return (ctrl: ctrl, matrix: matrix);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'BUG-A2-12(a): cancelling Reply preserves existing draft text in composer',
    (tester) async {
      final setup = await _mountTimeline(tester);
      final ctrl = setup.ctrl;

      final fieldFinder = find.byType(TextField);
      expect(fieldFinder, findsOneWidget);
      await tester.enterText(fieldFinder, 'hello');
      await tester.pump();
      expect(ctrl.draftFor(_roomA.id), 'hello');

      ctrl.startReply(_msg1);
      await tester.pump(const Duration(milliseconds: 50));
      expect(ctrl.replyingTo?.id, _msg1.id);

      // Tap Cancel on the Reply banner.
      final cancelBtn = find.byTooltip('Cancel');
      expect(cancelBtn, findsOneWidget);
      await tester.tap(cancelBtn);
      await tester.pump(const Duration(milliseconds: 50));

      expect(ctrl.replyingTo, isNull);
      final field = tester.widget<TextField>(fieldFinder);
      expect(
        field.controller?.text,
        'hello',
        reason: 'Cancelling Reply must NOT wipe the existing draft text',
      );
      expect(ctrl.draftFor(_roomA.id), 'hello');
    },
  );

  testWidgets(
    'BUG-A2-12(b): typing during Edit does not clobber draft and cancelling Edit restores draft',
    (tester) async {
      final setup = await _mountTimeline(tester);
      final ctrl = setup.ctrl;

      final fieldFinder = find.byType(TextField);
      await tester.enterText(fieldFinder, 'hello');
      await tester.pump();
      expect(ctrl.draftFor(_roomA.id), 'hello');

      // Enter edit mode on _msg1.
      ctrl.startEdit(_msg1);
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.widget<TextField>(fieldFinder).controller?.text, _msg1.body);

      // Edit the message text in the composer.
      await tester.enterText(fieldFinder, 'modified message');
      await tester.pump();

      // Saved draft must still be protected!
      expect(
        ctrl.draftFor(_roomA.id),
        'hello',
        reason: 'Typing during Edit must NOT overwrite the saved room draft',
      );

      // Cancel edit -> composer must restore "hello".
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(ctrl.editingMessage, isNull);
      expect(
        tester.widget<TextField>(fieldFinder).controller?.text,
        'hello',
        reason: 'Cancelling Edit must restore the saved draft into the composer',
      );
    },
  );

  testWidgets(
    'BUG-A2-12(c): pressing Escape cancels Edit (restoring draft) and cancels Reply (keeping draft)',
    (tester) async {
      final setup = await _mountTimeline(tester);
      final ctrl = setup.ctrl;

      final fieldFinder = find.byType(TextField);
      await tester.enterText(fieldFinder, 'hello');
      await tester.pump();

      // 1. Escape while Editing cancels Edit and restores "hello".
      ctrl.startEdit(_msg1);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.enterText(fieldFinder, 'temp edit');
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        ctrl.editingMessage,
        isNull,
        reason: 'Escape must cancel Edit mode',
      );
      expect(
        tester.widget<TextField>(fieldFinder).controller?.text,
        'hello',
        reason: 'Escape from Edit must restore saved draft text',
      );

      // 2. Escape while Replying cancels Reply and preserves "hello".
      ctrl.startReply(_msg1);
      await tester.pump(const Duration(milliseconds: 50));
      expect(ctrl.replyingTo?.id, _msg1.id);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        ctrl.replyingTo,
        isNull,
        reason: 'Escape must cancel Reply mode',
      );
      expect(
        tester.widget<TextField>(fieldFinder).controller?.text,
        'hello',
        reason: 'Escape from Reply must preserve existing draft text',
      );
    },
  );

  test(
    'BUG-A2-12(d): drafts survive account switch and cold restart without plaintext SharedPreferences',
    () async {
      final dir = Directory.systemTemp.createTempSync('brisk_a2_12_persist_');
      addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
      final secureStorage = InMemorySecureStorage();

      final matrix1 = _DraftsFakeMatrixService(
        roomsByAccount: {
          '@alice:example.org': const [_roomA],
          '@bob:example.org': const [_roomB],
        },
        messagesByRoom: {
          _roomA.id: const [_msg1],
          _roomB.id: const [],
        },
      );
      final ctrl1 = AppController(
        matrixService: matrix1,
        secureStorage: secureStorage,
        storePathResolver: () async => dir.path,
        appLockService: AppLockService(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
          canEvaluateBiometrics: () async => false,
        ),
      );
      addTearDown(ctrl1.dispose);

      await ctrl1.initialize();
      await ctrl1.login(
        homeserverUrl: 'https://example.org',
        username: 'alice',
        password: 'pw',
      );
      await ctrl1.selectRoom(_roomA.id);
      ctrl1.updateDraft(_roomA.id, 'secret alice draft');
      ctrl1.startReply(_msg1);

      // Log in Bob (second account) and type Bob's draft.
      await ctrl1.login(
        homeserverUrl: 'https://example.org',
        username: 'bob',
        password: 'pw',
      );
      await ctrl1.selectRoom(_roomB.id);
      ctrl1.updateDraft(_roomB.id, 'secret bob draft');

      // Switch back to Alice -> Alice's draft must survive!
      await ctrl1.switchAccount('@alice:example.org');
      expect(
        ctrl1.draftFor(_roomA.id),
        'secret alice draft',
        reason: 'Drafts must survive account switch',
      );

      // Verify NEVER written to plaintext SharedPreferences!
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys()) {
        final raw = prefs.get(key)?.toString() ?? '';
        expect(raw, isNot(contains('secret alice draft')));
        expect(raw, isNot(contains('secret bob draft')));
      }

      // Cold restart: new AppController with the same SecureStorage.
      final matrix2 = _DraftsFakeMatrixService(
        roomsByAccount: {
          '@alice:example.org': const [_roomA],
          '@bob:example.org': const [_roomB],
        },
        messagesByRoom: {
          _roomA.id: const [_msg1],
          _roomB.id: const [],
        },
      );
      final ctrl2 = AppController(
        matrixService: matrix2,
        secureStorage: secureStorage,
        storePathResolver: () async => dir.path,
        appLockService: AppLockService(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
          canEvaluateBiometrics: () async => false,
        ),
      );
      addTearDown(ctrl2.dispose);
      await ctrl2.initialize();

      expect(
        ctrl2.draftFor(_roomA.id),
        'secret alice draft',
        reason: 'Drafts must survive cold app restart',
      );
      expect(
        ctrl2.roomDraftFor(_roomA.id)?.replyToEventId,
        _msg1.id,
        reason: 'Reply target metadata must survive cold restart',
      );
      expect(
        ctrl2.replyingTo?.id,
        _msg1.id,
        reason: 'Restoring room with reply draft must restore replyingTo',
      );

      // Logout clears drafts for the logged-out account.
      await ctrl2.logout();
      expect(await secureStorage.readAccountDrafts('@alice:example.org'), isNull);
    },
  );

  test(
    'BUG-A2-12(e): backend encrypted saveDraftsJson/loadDraftsJson is used when available',
    () async {
      final dir = Directory.systemTemp.createTempSync('brisk_a2_12_backend_');
      addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
      final secureStorage = InMemorySecureStorage();
      final encryptedBackendStore = <String, String>{};

      final matrix = _BackendDraftsMatrixService(
        roomsByAccount: {
          '@alice:example.org': const [_roomA],
        },
        messagesByRoom: {
          _roomA.id: const [_msg1],
        },
        encryptedStoreByUser: encryptedBackendStore,
      );
      final ctrl = AppController(
        matrixService: matrix,
        secureStorage: secureStorage,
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
      await ctrl.selectRoom(_roomA.id);
      ctrl.updateDraft(_roomA.id, 'backend encrypted draft');
      ctrl.startReply(_msg1);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(encryptedBackendStore['@alice:example.org'], isNotNull);
      expect(encryptedBackendStore['@alice:example.org'], contains('backend encrypted draft'));
      expect(encryptedBackendStore['@alice:example.org'], contains(_msg1.id));
      // SecureStorage fallback was NOT needed because backend handled it.
      expect(await secureStorage.readAccountDrafts('@alice:example.org'), isNull);

      // Simulate restart using the same backend encrypted store.
      final matrix2 = _BackendDraftsMatrixService(
        roomsByAccount: {
          '@alice:example.org': const [_roomA],
        },
        messagesByRoom: {
          _roomA.id: const [_msg1],
        },
        encryptedStoreByUser: encryptedBackendStore,
      );
      final ctrl2 = AppController(
        matrixService: matrix2,
        secureStorage: secureStorage,
        storePathResolver: () async => dir.path,
        appLockService: AppLockService(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
          canEvaluateBiometrics: () async => false,
        ),
      );
      addTearDown(ctrl2.dispose);
      await ctrl2.initialize();

      expect(ctrl2.draftFor(_roomA.id), 'backend encrypted draft');
      expect(ctrl2.roomDraftFor(_roomA.id)?.replyToEventId, _msg1.id);
      expect(ctrl2.roomDraftFor(_roomA.id)?.replyToSender, _msg1.senderName);
      expect(ctrl2.roomDraftFor(_roomA.id)?.replyToBody, _msg1.body);
    },
  );

  testWidgets(
    'BUG-A2-12(f): MobileTimelineView preserves draft on Reply cancel and Edit cancel',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final dir = Directory.systemTemp.createTempSync('brisk_a2_12_mob_');
      addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));

      final matrix = _DraftsFakeMatrixService(
        roomsByAccount: {
          '@alice:example.org': const [_roomA],
        },
        messagesByRoom: {
          _roomA.id: const [_msg1],
        },
      );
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
      addTearDown(ctrl.dispose);

      await tester.runAsync(() async {
        await ctrl.initialize();
        await ctrl.login(
          homeserverUrl: 'https://example.org',
          username: 'alice',
          password: 'pw',
        );
        await ctrl.selectRoom(_roomA.id);
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(
            Brightness.dark,
            BriskAccent.azure,
            preset: BriskThemePreset.nightBlue,
          ),
          home: ListenableBuilder(
            listenable: ctrl,
            builder: (_, _) => Directionality(
              textDirection: ctrl.strings.direction,
              child: Scaffold(
                body: MobileTimelineView(
                  controller: ctrl,
                  onBack: () {},
                  onOpenProfile: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      final fieldFinder = find.byType(TextField);
      expect(fieldFinder, findsOneWidget);
      await tester.enterText(fieldFinder, 'mobile draft');
      await tester.pump();
      expect(ctrl.draftFor(_roomA.id), 'mobile draft');

      // Reply cancel keeps draft.
      ctrl.startReply(_msg1);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(ctrl.replyingTo, isNull);
      expect(tester.widget<TextField>(fieldFinder).controller?.text, 'mobile draft');
      expect(ctrl.draftFor(_roomA.id), 'mobile draft');

      // Edit typing does not clobber draft, Edit cancel restores draft.
      ctrl.startEdit(_msg1);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.enterText(fieldFinder, 'mobile edit');
      await tester.pump();
      expect(ctrl.draftFor(_roomA.id), 'mobile draft');

      await tester.tap(find.byTooltip('Cancel'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(ctrl.editingMessage, isNull);
      expect(tester.widget<TextField>(fieldFinder).controller?.text, 'mobile draft');
    },
  );
}

class _BackendDraftsMatrixService extends _DraftsFakeMatrixService {
  _BackendDraftsMatrixService({
    required super.roomsByAccount,
    required super.messagesByRoom,
    required this.encryptedStoreByUser,
  });

  final Map<String, String> encryptedStoreByUser;

  @override
  Future<bool> saveDraftsJson(String draftsJson) async {
    if (draftsJson.trim().isEmpty || draftsJson.trim() == '{}') {
      encryptedStoreByUser.remove(activeUserId);
    } else {
      encryptedStoreByUser[activeUserId] = draftsJson;
    }
    return true;
  }

  @override
  Future<String?> loadDraftsJson() async => encryptedStoreByUser[activeUserId];
}

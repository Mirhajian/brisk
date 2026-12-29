import 'dart:async';
import 'dart:io';

import 'package:brisk/app.dart';
import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/mini_window_service.dart';
import 'package:brisk/platform/notification_service.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/call_controller.dart';
import 'package:brisk/services/call_models.dart';
import 'package:brisk/services/matrix_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/rust_matrix_service.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/chat_list_pane.dart';
import 'package:brisk/ui/design/brisk_status_banner.dart';
import 'package:brisk/ui/lock_screen.dart';
import 'package:brisk/ui/mobile/mobile_chat_list_view.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:brisk/ui/shell_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _StabilityFakeMatrixService extends FakeMatrixService {
  final StreamController<SyncConnectionState> _syncCtrl =
      StreamController<SyncConnectionState>.broadcast();
  final StreamController<List<RoomSummary>> _roomsCtrl =
      StreamController<List<RoomSummary>>.broadcast();

  String? rawError;
  int startSyncCalls = 0;
  bool failNextMarkRead = false;
  final List<({String roomId, String eventId})> markReadCalls = [];
  List<RoomSummary> currentRooms = [
    const RoomSummary(
      id: '!dm:example.org',
      displayName: 'Bob',
      lastMessage: '.',
      unreadCount: 1,
      isDirect: true,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 2,
      lastTimestampMs: 1735400000000,
    ),
  ];
  List<ChatMessage> roomMsgs = [
    const ChatMessage(
      id: r'$dot_msg',
      roomId: '!dm:example.org',
      senderId: '@bob:example.org',
      senderName: 'Bob',
      body: '.',
      timestampMs: 1735400000000,
      isOwn: false,
    ),
  ];

  @override
  Stream<SyncConnectionState> get syncStateStream => _syncCtrl.stream;

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  String? get lastSyncError => rawError;

  void emitSyncState(SyncConnectionState state, {String? error}) {
    rawError = error;
    _syncCtrl.add(state);
  }

  void emitRooms(List<RoomSummary> rooms) {
    currentRooms = rooms;
    _roomsCtrl.add(rooms);
  }

  @override
  Future<void> startSync() async {
    startSyncCalls++;
    _syncCtrl.add(SyncConnectionState.syncing);
    _roomsCtrl.add(currentRooms);
  }

  @override
  Future<List<RoomSummary>> loadRooms() async => currentRooms;

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      roomMsgs;

  @override
  Future<void> markRead({required String roomId, required String eventId}) async {
    markReadCalls.add((roomId: roomId, eventId: eventId));
    if (failNextMarkRead) {
      failNextMarkRead = false;
      throw Exception('transient markRead network failure');
    }
  }

  @override
  Future<void> dispose() async {
    await _syncCtrl.close();
    await _roomsCtrl.close();
    await super.dispose();
  }
}

class _LockHarness {
  _LockHarness({
    this.biometricsAvailable = true,
    this.authResult = true,
    this._clock,
  }) {
    now = DateTime.utc(2026, 12, 29, 10, 0, 0);
    service = AppLockService(
      read: (k) async => store[k],
      write: (k, v) async => store[k] = v,
      delete: (k) async => store.remove(k),
      canEvaluateBiometrics: () async => biometricsAvailable,
      authenticateBiometrics: (reason) async {
        authCalls++;
        if (pendingAuthCompleter != null) {
          return pendingAuthCompleter!.future;
        }
        return authResult;
      },
      now: _clock ?? () => now,
    );
  }

  final Map<String, String> store = {};
  final bool biometricsAvailable;
  final DateTime Function()? _clock;
  bool authResult;
  Completer<bool>? pendingAuthCompleter;
  int authCalls = 0;
  late DateTime now;
  late AppLockService service;

  void dispose() => service.dispose();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('E1 — Unread badge retry & call-only rooms', () {
    test('retries markRead when unreadCount > 0 after error and after cooldown', () async {
      final matrix = _StabilityFakeMatrixService();
      var now = DateTime.utc(2026, 12, 29, 10, 0, 0);
      final dir = Directory.systemTemp.createTempSync('brisk_e1_test_');
      addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));

      final ctrl = AppController(
        matrixService: matrix,
        secureStorage: InMemorySecureStorage(),
        storePathResolver: () async => dir.path,
        now: () => now,
        appLockService: AppLockService(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
          canEvaluateBiometrics: () async => false,
        ),
      );
      addTearDown(ctrl.dispose);

      await ctrl.login(
        homeserverUrl: 'https://example.org',
        username: 'alice',
        password: 'pw',
      );
      await ctrl.selectRoom('!dm:example.org');
      await Future<void>.delayed(Duration.zero);
      matrix.markReadCalls.clear();

      // Advance past cooldown and fail the next markRead: error MUST clear
      // _lastMarkedEventByRoom so an immediate retry is allowed without waiting.
      now = now.add(const Duration(seconds: 3));
      matrix.failNextMarkRead = true;
      ctrl.markSelectedRoomReadIfVisible();
      await Future<void>.delayed(Duration.zero);
      expect(matrix.markReadCalls.length, 1);
      expect(matrix.markReadCalls.first.eventId, r'$dot_msg');

      // Immediate retry succeeds because failed attempt cleared the latch.
      ctrl.markSelectedRoomReadIfVisible();
      await Future<void>.delayed(Duration.zero);
      expect(matrix.markReadCalls.length, 2);

      // If room STILL reports unreadCount == 1 (e.g. server hasn't caught up yet),
      // within 2s cooldown it does not spam, and after 2s cooldown it retries even
      // though lastEvent.id is unchanged!
      ctrl.markSelectedRoomReadIfVisible();
      await Future<void>.delayed(Duration.zero);
      expect(matrix.markReadCalls.length, 2);

      now = now.add(const Duration(seconds: 3));
      // Now server clears unreadCount to 0 on loadRooms after markRead.
      matrix.currentRooms = [
        const RoomSummary(
          id: '!dm:example.org',
          displayName: 'Bob',
          lastMessage: '.',
          unreadCount: 0,
          isDirect: true,
          isEncrypted: true,
          isAdminRoom: false,
          isPinned: false,
          memberCount: 2,
          lastTimestampMs: 1735400000000,
        ),
      ];
      ctrl.markSelectedRoomReadIfVisible();
      await Future<void>.delayed(Duration.zero);
      expect(matrix.markReadCalls.length, 3);
      expect(ctrl.selectedRoom?.unreadCount, 0);
    });

    test('marks read with empty eventId when room has unreadCount > 0 and zero visible messages (call-only room)', () async {
      final matrix = _StabilityFakeMatrixService()..roomMsgs = const [];
      var now = DateTime.utc(2026, 12, 29, 10, 0, 0);
      final dir = Directory.systemTemp.createTempSync('brisk_e1_callonly_');
      addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));

      final ctrl = AppController(
        matrixService: matrix,
        secureStorage: InMemorySecureStorage(),
        storePathResolver: () async => dir.path,
        now: () => now,
        appLockService: AppLockService(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
          canEvaluateBiometrics: () async => false,
        ),
      );
      addTearDown(ctrl.dispose);

      await ctrl.login(
        homeserverUrl: 'https://example.org',
        username: 'alice',
        password: 'pw',
      );
      await ctrl.selectRoom('!dm:example.org');
      await Future<void>.delayed(Duration.zero);

      expect(matrix.markReadCalls, isNotEmpty);
      expect(matrix.markReadCalls.last.roomId, '!dm:example.org');
      expect(matrix.markReadCalls.last.eventId, '');
    });
  });

  group('E2 — Silent reconnect grace window & friendly localized errors', () {
    test('RustMatrixService.sanitizeSyncErrorCode strips raw sync URLs and tokens', () {
      const rawUrlErr =
          'error sending request for url (https://example.org/_matrix/client/v3/sync?timeout=20000&access_token=syt_abc): network is unreachable';
      final code = RustMatrixService.sanitizeSyncErrorCode(rawUrlErr);
      expect(code, 'offline');
      expect(code.contains('http'), isFalse);
      expect(code.contains('example.org'), isFalse);
      expect(code.contains('_matrix'), isFalse);

      expect(RustMatrixService.sanitizeSyncErrorCode('timed out'), 'timeout');
      expect(RustMatrixService.sanitizeSyncErrorCode('failed to lookup dns'), 'dns');
      expect(RustMatrixService.sanitizeSyncErrorCode('tls handshake'), 'tls');
      expect(RustMatrixService.sanitizeSyncErrorCode('401 M_UNKNOWN_TOKEN'), 'auth');
      expect(RustMatrixService.sanitizeSyncErrorCode('503 Service Unavailable'), 'server');
      expect(RustMatrixService.sanitizeSyncErrorCode('weird error'), 'connection');

      final en = const AppStrings(AppLanguage.en).friendlySyncError(code);
      final fa = const AppStrings(AppLanguage.fa).friendlySyncError(code);
      expect(en, isNotEmpty);
      expect(fa, isNotEmpty);
      expect(en.contains('http'), isFalse);
      expect(fa.contains('http'), isFalse);
    });

    testWidgets('hides error banner during 8s grace window and shows friendly localized text (never raw URL) after 8s',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final matrix = _StabilityFakeMatrixService();
      var now = DateTime.utc(2026, 12, 29, 10, 0, 0);
      final dir = Directory.systemTemp.createTempSync('brisk_e2_widget_');
      addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));

      final ctrl = AppController(
        matrixService: matrix,
        secureStorage: InMemorySecureStorage(),
        storePathResolver: () async => dir.path,
        now: () => now,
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
        await ctrl.selectRoom('!dm:example.org');
      });

      const rawUrlErr =
          'error sending request for url (https://example.org/_matrix/client/v3/sync?timeout=20000): network is unreachable';
      await tester.runAsync(() async {
        matrix.emitSyncState(SyncConnectionState.error, error: rawUrlErr);
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();

      // Within 8s grace window: error banner MUST stay hidden.
      expect(ctrl.syncState, SyncConnectionState.error);
      expect(ctrl.isSyncErrorBannerVisible, isFalse);
      expect(ctrl.syncError, 'offline');

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(
            Brightness.dark,
            BriskAccent.azure,
            preset: BriskThemePreset.nightBlue,
          ),
          home: Scaffold(
            body: Row(
              children: [
                Expanded(
                  child: ListenableBuilder(
                    listenable: ctrl.roomsNotifier,
                    builder: (_, _) => ChatListPane(
                      controller: ctrl,
                    ),
                  ),
                ),
                Expanded(
                  child: MobileChatListView(
                    controller: ctrl,
                    onSelectRoom: (_) {},
                    onOpenNewChat: () {},
                    onOpenSavedMessages: () {},
                    onOpenAccountSwitcher: () {},
                  ),
                ),
                Expanded(
                  child: MobileTimelineView(
                    controller: ctrl,
                    onBack: () {},
                    onOpenProfile: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(BriskStatusBanner), findsNothing);
      expect(find.textContaining('https://example.org'), findsNothing);
      expect(find.textContaining('_matrix/client'), findsNothing);

      // Advance past 8s grace window and emit another error tick: friendly
      // localized banner appears across all 3 views with zero raw URLs!
      now = now.add(const Duration(seconds: 9));
      await tester.runAsync(() async {
        matrix.emitSyncState(SyncConnectionState.connecting);
        await Future<void>.delayed(Duration.zero);
        matrix.emitSyncState(SyncConnectionState.error, error: rawUrlErr);
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
      expect(ctrl.isSyncErrorBannerVisible, isTrue);
      expect(find.byType(BriskStatusBanner), findsNWidgets(3));
      expect(
        find.text('No internet connection. Reconnecting…'),
        findsNWidgets(3),
      );
      expect(find.textContaining('https://example.org'), findsNothing);
      expect(find.textContaining('_matrix/client'), findsNothing);

      // Recovering to syncing clears the banner immediately.
      await tester.runAsync(() async {
        matrix.emitSyncState(SyncConnectionState.syncing);
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
      expect(ctrl.isSyncErrorBannerVisible, isFalse);
      expect(find.byType(BriskStatusBanner), findsNothing);

      // Silent wake/resume reconnect nudge triggers startSync without flashing error banner.
      final callsBefore = matrix.startSyncCalls;
      await tester.runAsync(() async {
        await ctrl.nudgeSilentReconnect(fromWakeOrResume: true);
      });
      await tester.pump();
      expect(matrix.startSyncCalls, callsBefore + 1);
      expect(ctrl.isSyncErrorBannerVisible, isFalse);
      expect(find.byType(BriskStatusBanner), findsNothing);
    });
  });

  group('E3 — Silent background lock, single-shot biometrics, in-call deferral & locked calls', () {
    testWidgets(
      'locks silently while unfocused with 0 Touch ID popups, no 5-min loop, and single-shot prompt on return',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final harness = _LockHarness(
          biometricsAvailable: true,
          authResult: false,
          clock: () => tester.binding.clock.now(),
        );
        addTearDown(harness.dispose);
        await harness.service.initialize();
        await harness.service.setPasscode('2468');
        await harness.service.setUseTouchId(true);
        await harness.service.setAutoLockMinutes(5);

        final ctrl = AppController(
          matrixService: FakeMatrixService(),
          secureStorage: InMemorySecureStorage(),
          appLockService: harness.service,
          storePathResolver: () async => '/tmp/brisk_e3_bg_lock_test',
        );
        ctrl.animationsEnabled = false;
        ctrl.soundEnabled = false;
        addTearDown(ctrl.dispose);

        await ctrl.login(
          homeserverUrl: 'https://example.org',
          username: 'alice',
          password: 'pw',
        );

        await tester.pumpWidget(BriskApp(controller: ctrl));
        await tester.pump();

        // User switches to another app (window loses focus).
        const codec = StandardMethodCodec();
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'io.github.mirhajian.brisk/native',
          codec.encodeMethodCall(
            const MethodCall('windowFocusChanged', {'focused': false}),
          ),
          (_) {},
        );
        await tester.pump();

        // 5-minute idle timer expires while Brisk is in the background.
        await tester.pump(const Duration(minutes: 5));
        await tester.pump();
        expect(harness.service.isLocked, isTrue);
        expect(find.byType(BriskLockScreen), findsOneWidget);
        // MUST lock silently: ZERO biometric popups over other apps!
        expect(harness.authCalls, 0);

        // Another 15 minutes pass in the background: STILL zero popups (no 5-min loop)!
        await tester.pump(const Duration(minutes: 15));
        await tester.pump();
        expect(harness.authCalls, 0);

        // User returns to Brisk (focus regained): biometrics prompts ONCE.
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'io.github.mirhajian.brisk/native',
          codec.encodeMethodCall(
            const MethodCall('windowFocusChanged', {'focused': true}),
          ),
          (_) {},
        );
        await tester.pump();
        expect(harness.authCalls, 1);
        expect(harness.service.isLocked, isTrue);

        // User cancelled Touch ID. Switching away and back does NOT loop biometrics!
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'io.github.mirhajian.brisk/native',
          codec.encodeMethodCall(
            const MethodCall('windowFocusChanged', {'focused': false}),
          ),
          (_) {},
        );
        await tester.pump();
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'io.github.mirhajian.brisk/native',
          codec.encodeMethodCall(
            const MethodCall('windowFocusChanged', {'focused': true}),
          ),
          (_) {},
        );
        await tester.pump();
        expect(harness.authCalls, 1);

        // Explicit user tap on Touch ID button triggers biometrics and unlocks!
        harness.authResult = true;
        await tester.tap(find.byIcon(LucideIcons.fingerprint));
        await tester.pumpAndSettle();
        expect(harness.authCalls, 2);
        expect(harness.service.isLocked, isFalse);
      },
    );

    test('in-flight biometric guard prevents overlapping prompts', () async {
      final harness = _LockHarness(biometricsAvailable: true);
      addTearDown(harness.dispose);
      await harness.service.initialize();
      await harness.service.setPasscode('1234');
      await harness.service.setUseTouchId(true);
      harness.service.lockNow();

      harness.pendingAuthCompleter = Completer<bool>();
      final first = harness.service.unlockWithTouchId(isAutoPrompt: true);
      final second = harness.service.unlockWithTouchId(isAutoPrompt: false);

      expect(await second, isFalse);
      expect(harness.authCalls, 1);
      expect(harness.service.isBiometricPromptInFlight, isTrue);

      harness.pendingAuthCompleter!.complete(true);
      expect(await first, isTrue);
      expect(harness.service.isLocked, isFalse);
      expect(harness.service.isBiometricPromptInFlight, isFalse);
    });

    test('in-call auto-lock deferral does not lock during call, ignores call activity, and locks immediately on exit after timeout',
        () async {
      final harness = _LockHarness(biometricsAvailable: false);
      addTearDown(harness.dispose);
      await harness.service.initialize();
      await harness.service.setPasscode('5555');
      await harness.service.setAutoLockMinutes(5);

      var onCallScreen = true;
      harness.service.shouldDeferAutoLock = () => onCallScreen;

      // User taps/interacts on call screen at minute 3 and minute 6.
      harness.now = harness.now.add(const Duration(minutes: 3));
      harness.service.recordActivity();
      harness.service.checkAutoLock();
      expect(harness.service.isLocked, isFalse);

      harness.now = harness.now.add(const Duration(minutes: 3)); // total 6 min > 5 min
      harness.service.recordActivity();
      harness.service.checkAutoLock();
      // Still on call screen -> MUST NOT lock mid-call.
      expect(harness.service.isLocked, isFalse);

      // User leaves call screen to chats -> checkAutoLock locks IMMEDIATELY!
      onCallScreen = false;
      harness.service.checkAutoLock();
      expect(harness.service.isLocked, isTrue);
    });

    testWidgets(
      'locked incoming call renders lock-safe Accept/Decline overlay without exposing chats, and keeps lock screen after decline',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final harness = _LockHarness(biometricsAvailable: true, authResult: false);
        addTearDown(harness.dispose);
        await harness.service.initialize();
        await harness.service.setPasscode('4321');
        await harness.service.setUseTouchId(true);
        await harness.service.setHideNotificationsWhenLocked(true);

        final matrix = _StabilityFakeMatrixService();
        final ctrl = AppController(
          matrixService: matrix,
          secureStorage: InMemorySecureStorage(),
          appLockService: harness.service,
          storePathResolver: () async => '/tmp/brisk_e3_locked_call_test',
        );
        ctrl.animationsEnabled = false;
        ctrl.soundEnabled = false;
        addTearDown(ctrl.dispose);

        final callCtrl = CallController(
          matrixService: matrix,
          miniWindowService: NoopMiniWindowService(),
        );
        addTearDown(callCtrl.dispose);

        await ctrl.login(
          homeserverUrl: 'https://example.org',
          username: 'alice',
          password: 'pw',
        );

        // Lock app while incoming call arrives.
        harness.service.lockNow();
        callCtrl.phase = CallPhase.incomingRinging;
        callCtrl.peerName = 'Secret Alice';
        callCtrl.isVideo = false;
        callCtrl.roomId = '!dm:example.org';
        callCtrl.callId = 'call-1';

        await tester.pumpWidget(
          BriskApp(controller: ctrl, callController: callCtrl),
        );
        await tester.pump();

        // Lock-safe call overlay is visible with Accept/Decline, NO ShellScreen,
        // and caller identity hidden because hideNotificationsWhenLocked == true.
        expect(find.byKey(const ValueKey('locked-call-overlay')), findsOneWidget);
        expect(find.byKey(const ValueKey('locked-call-accept')), findsOneWidget);
        expect(find.byKey(const ValueKey('locked-call-decline')), findsOneWidget);
        expect(find.byType(ShellScreen), findsNothing);
        expect(find.text('Secret Alice'), findsNothing);
        expect(find.text('Incoming call'), findsOneWidget);
        // Touch ID must not fight the incoming call overlay.
        expect(harness.authCalls, 0);

        // Declining keeps the app locked on BriskLockScreen with zero chat exposure.
        await tester.tap(find.byKey(const ValueKey('locked-call-decline')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('locked-call-overlay')), findsNothing);
        expect(find.byType(BriskLockScreen), findsOneWidget);
        expect(find.byType(ShellScreen), findsNothing);
        expect(harness.service.isLocked, isTrue);
      },
    );

    test('NotificationService.cancelCallNotifications is safe when native channel is absent', () async {
      const svc = NotificationService();
      await expectLater(
        svc.cancelCallNotifications(callId: 'call-123'),
        completes,
      );
    });

    test('AppController invokes onAccountChangedOrLogout on logout', () async {
      final matrix = _StabilityFakeMatrixService();
      final dir = Directory.systemTemp.createTempSync('brisk_e3_logout_hook_');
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

      var resetCalls = 0;
      ctrl.onAccountChangedOrLogout = () async {
        resetCalls++;
      };

      await ctrl.login(
        homeserverUrl: 'https://example.org',
        username: 'alice',
        password: 'pw',
      );
      await ctrl.logout();
      expect(resetCalls, 1);
    });
  });
}

import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/call_device_power_service.dart';
import 'package:brisk/platform/mini_window_service.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/call_controller.dart';
import 'package:brisk/services/call_history_store.dart';
import 'package:brisk/services/call_models.dart';
import 'package:brisk/services/group_call_layout.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/call_overlay.dart';
import 'package:brisk/ui/group_call_stage.dart';
import 'package:brisk/ui/lock_screen.dart';
import 'package:brisk/ui/mobile/mobile_calls_view.dart';
import 'package:brisk/ui/mobile/mobile_chat_list_view.dart';
import 'package:brisk/ui/onboarding_flow.dart';
import 'package:brisk/ui/settings/sections/about_section.dart';
import 'package:brisk/ui/widgets/brisk_logo_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _TestCallController extends CallController {
  _TestCallController()
      : super(
          matrixService: FakeMatrixService(),
          miniWindowService: NoopMiniWindowService(),
          bindMediaDeviceChanges: false,
        );

  void emitChange() => notifyListeners();
}

class _NoopPowerBridge implements CallDevicePowerBridge {
  @override
  Future<void> setKeepScreenAwake(bool enabled) async {}

  @override
  Future<void> setProximityScreenOff(bool enabled) async {}
}

class _TestMatrixService extends FakeMatrixService {
  _TestMatrixService({List<RoomSummary> initialRooms = const []})
      : _rooms = initialRooms;

  final List<RoomSummary> _rooms;

  @override
  Future<List<RoomSummary>> loadRooms() async => _rooms;
}

RoomSummary _makeDirectRoom({
  required String id,
  required String displayName,
  required String directPeerUserId,
}) {
  return RoomSummary(
    id: id,
    displayName: displayName,
    lastMessage: '',
    unreadCount: 0,
    isDirect: true,
    isEncrypted: true,
    isAdminRoom: false,
    isPinned: false,
    memberCount: 2,
    directPeerUserId: directPeerUserId,
  );
}

Future<AppController> _makeAppController({
  AppLanguage language = AppLanguage.en,
  List<RoomSummary> rooms = const [],
}) async {
  final fake = _TestMatrixService(initialRooms: rooms);
  final ctrl = AppController(
    matrixService: fake,
    secureStorage: InMemorySecureStorage(),
    storePathResolver: () async => '/tmp/brisk-test-calls-ui',
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
  );
  ctrl.setLanguage(language);
  if (rooms.isNotEmpty) {
    await ctrl.login(
      homeserverUrl: 'https://example.org',
      username: 'me',
      password: 'secret',
    );
  }
  return ctrl;
}

Widget _wrapCallOverlay({
  required CallController callController,
  AppController? appController,
  String? peerDisplayNameOverride,
  String? peerUserIdOverride,
  String? localDisplayNameOverride,
  Size viewport = const Size(1000, 700),
  TextDirection textDirection = TextDirection.ltr,
  Locale? locale,
}) {
  final power = CallDevicePowerService(
    bridge: _NoopPowerBridge(),
    isAndroidOverride: false,
  );
  return MaterialApp(
    locale: locale,
    theme: BriskTheme.build(
      Brightness.dark,
      BriskAccent.azure,
      preset: BriskThemePreset.nightBlue,
    ),
    home: MediaQuery(
      data: MediaQueryData(size: viewport, disableAnimations: true),
      child: Directionality(
        textDirection: textDirection,
        child: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              CallOverlayLayer(
                callController: callController,
                appController: appController,
                powerService: power,
                peerDisplayNameOverride: peerDisplayNameOverride,
                peerUserIdOverride: peerUserIdOverride,
                localDisplayNameOverride: localDisplayNameOverride,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Feature 10: Video off shows circular avatar & name instead of black', () {
    testWidgets(
      '1:1 video call with remote video off and local camera off renders circular avatars and names in both stage and PiP',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final call = _TestCallController()
          ..phase = CallPhase.connected
          ..isVideo = true
          ..hasRemoteStream = false
          ..cameraEnabled = false
          ..roomId = '!dm1:example.org'
          ..peerName = 'Sara Ahmadi'
          ..stageExpanded = true;
        addTearDown(call.dispose);

        await tester.pumpWidget(
          _wrapCallOverlay(
            callController: call,
            peerUserIdOverride: '@sara:example.org',
            localDisplayNameOverride: 'Kurosh',
          ),
        );
        await tester.pumpAndSettle();

        // Remote stage shows centered circular BriskAvatar + name + camera-off pill.
        expect(find.byKey(const ValueKey('call_remote_avatar_tile')), findsOneWidget);
        expect(find.byKey(const ValueKey('call_remote_stage_avatar')), findsOneWidget);
        expect(find.byKey(const ValueKey('call_remote_stage_name')), findsOneWidget);
        expect(find.text('Video off'), findsOneWidget);

        // Local PiP shows centered circular BriskAvatar + local name + camera off.
        expect(find.byKey(const ValueKey('call_local_pip_avatar_tile')), findsOneWidget);
        expect(find.byKey(const ValueKey('call_local_pip_avatar')), findsOneWidget);
        expect(find.text('Kurosh'), findsOneWidget);
        expect(find.text('Camera off'), findsOneWidget);

        // Zero blur anywhere in call overlay.
        expect(find.byType(BackdropFilter), findsNothing);
      },
    );

    testWidgets(
      'remote stream without live video frames overlays circular avatar instead of black video view',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final call = _TestCallController()
          ..phase = CallPhase.connected
          ..isVideo = true
          ..hasRemoteStream = true
          ..cameraEnabled = true
          ..peerName = 'Sara Ahmadi'
          ..stageExpanded = true;
        addTearDown(call.dispose);

        await tester.pumpWidget(
          _wrapCallOverlay(
            callController: call,
            peerUserIdOverride: '@sara:example.org',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('call_remote_stage_avatar')), findsOneWidget);
        expect(find.byKey(const ValueKey('call_local_pip_avatar')), findsOneWidget);
      },
    );

    testWidgets(
      'GroupCallStage renders circular avatar, name, Matrix ID, and Camera off pill on camera-off tiles',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final layoutCtrl = GroupCallLayoutController(
          initialTiles: const [
            CallTile(
              id: 't1',
              participantId: '@sara:example.org',
              displayName: 'Sara Ahmadi',
              isCameraOn: false,
            ),
            CallTile(
              id: 't2',
              participantId: '@ali:example.org',
              displayName: '@ali:example.org',
              isCameraOn: false,
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
            home: GroupCallStage(
              roomName: 'Design Sync',
              discovery: const MatrixRtcDiscovery(
                supported: true,
                source: 'well-known',
                detail: 'LiveKit SFU ready',
                livekitServiceUrl: 'https://rtc.example.org',
              ),
              layoutController: layoutCtrl,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('group_call_avatar_t1')), findsOneWidget);
        expect(find.text('Sara Ahmadi'), findsOneWidget);
        expect(find.byKey(const ValueKey('group_call_mxid_t1')), findsOneWidget);
        expect(find.text('@sara:example.org'), findsOneWidget);
        expect(find.text('Camera off'), findsNWidgets(2));

        // When displayName == participantId, do not render duplicate Matrix ID line.
        expect(find.byKey(const ValueKey('group_call_mxid_t2')), findsNothing);
        expect(find.text('@ali:example.org'), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
      },
    );
  });

  group('Feature 11: Calls display name prominent + smaller LTR Matrix ID', () {
    testWidgets(
      'incoming call resolves room display name prominently and shows smaller LTR Matrix ID',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // Incoming invite initially sets peerName to senderId (@sara:example.org).
        final appCtrl = await tester.runAsync(
          () => _makeAppController(
            rooms: [
              _makeDirectRoom(
                id: '!dm-sara:example.org',
                displayName: 'Sara Ahmadi',
                directPeerUserId: '@sara:example.org',
              ),
            ],
          ),
        );
        addTearDown(appCtrl!.dispose);

        final call = _TestCallController()
          ..phase = CallPhase.incomingRinging
          ..isVideo = true
          ..roomId = '!dm-sara:example.org'
          ..peerName = '@sara:example.org';
        addTearDown(call.dispose);

        await tester.pumpWidget(
          _wrapCallOverlay(callController: call, appController: appCtrl),
        );
        await tester.pumpAndSettle();

        final nameWidget = tester.widget<Text>(
          find.byKey(const ValueKey('call_incoming_peer_name')),
        );
        final mxidWidget = tester.widget<Text>(
          find.byKey(const ValueKey('call_incoming_peer_mxid')),
        );
        expect(nameWidget.data, 'Sara Ahmadi');
        expect(mxidWidget.data, '@sara:example.org');
        expect(mxidWidget.textDirection, TextDirection.ltr);
        expect(
          (nameWidget.style?.fontSize ?? 14) > (mxidWidget.style?.fontSize ?? 12),
          isTrue,
        );
        expect(find.byKey(const ValueKey('call_incoming_avatar')), findsOneWidget);
      },
    );

    testWidgets(
      'outgoing ringing, active call header, and voice stage show display name + smaller LTR Matrix ID',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final call = _TestCallController()
          ..phase = CallPhase.outgoingRinging
          ..isVideo = false
          ..peerName = 'Sara Ahmadi'
          ..stageExpanded = true;
        addTearDown(call.dispose);

        await tester.pumpWidget(
          _wrapCallOverlay(
            callController: call,
            peerUserIdOverride: '@sara:example.org',
          ),
        );
        await tester.pumpAndSettle();

        final headerName = tester.widget<Text>(
          find.byKey(const ValueKey('call_header_peer_name')),
        );
        final headerMxid = tester.widget<Text>(
          find.byKey(const ValueKey('call_header_peer_mxid')),
        );
        final stageName = tester.widget<Text>(
          find.byKey(const ValueKey('call_voice_stage_peer_name')),
        );
        final stageMxid = tester.widget<Text>(
          find.byKey(const ValueKey('call_voice_stage_peer_mxid')),
        );

        expect(headerName.data, 'Sara Ahmadi');
        expect(headerMxid.data, '@sara:example.org');
        expect(headerMxid.textDirection, TextDirection.ltr);
        expect(stageName.data, 'Sara Ahmadi');
        expect(stageMxid.data, '@sara:example.org');
        expect(stageMxid.textDirection, TextDirection.ltr);
        expect(
          (stageName.style?.fontSize ?? 22) > (stageMxid.style?.fontSize ?? 12),
          isTrue,
        );
        expect(find.text('Calling…'), findsOneWidget);
      },
    );

    testWidgets(
      'does not duplicate Matrix ID when display name already equals Matrix ID',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final call = _TestCallController()
          ..phase = CallPhase.incomingRinging
          ..isVideo = false
          ..peerName = '@sara:example.org';
        addTearDown(call.dispose);

        await tester.pumpWidget(
          _wrapCallOverlay(
            callController: call,
            peerUserIdOverride: '@sara:example.org',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('call_incoming_peer_name')), findsOneWidget);
        expect(find.byKey(const ValueKey('call_incoming_peer_mxid')), findsNothing);
        expect(find.text('@sara:example.org'), findsOneWidget);

        // Transition to active voice call -> still no duplicate secondary MXID.
        call.phase = CallPhase.connected;
        call.stageExpanded = true;
        call.emitChange();
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('call_header_peer_mxid')), findsNothing);
        expect(find.byKey(const ValueKey('call_voice_stage_peer_mxid')), findsNothing);
      },
    );

    testWidgets(
      'MobileCallsView recent calls list displays prominent name and smaller LTR Matrix ID',
      (tester) async {
        tester.view.physicalSize = const Size(420, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final appCtrl = await tester.runAsync(
          () => _makeAppController(
            rooms: [
              _makeDirectRoom(
                id: '!dm-sara:example.org',
                displayName: 'Sara Ahmadi',
                directPeerUserId: '@sara:example.org',
              ),
            ],
          ),
        );
        addTearDown(appCtrl!.dispose);

        await tester.runAsync(
          () => appCtrl.callHistoryStore.recordEntry(
            CallHistoryEntry(
              id: 'call-1',
              roomId: '!dm-sara:example.org',
              peerName: 'Sara Ahmadi',
              peerUserId: '@sara:example.org',
              direction: CallDirection.outgoing,
              outcome: CallOutcome.answered,
              isVideo: true,
              durationSeconds: 95,
              timestampMs: DateTime.now().millisecondsSinceEpoch,
            ),
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: Scaffold(
              body: MobileCallsView(controller: appCtrl),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Sara Ahmadi'), findsAtLeastNWidgets(1));
        expect(find.text('@sara:example.org'), findsAtLeastNWidgets(1));
      },
    );
  });

  group('Feature 12: Persian app name «بی‌ریسک» (ZWNJ) & English «Brisk»', () {
    const persianAppName = 'بی\u200cریسک';

    test('AppStrings returns بی‌ریسک (with ZWNJ) in Persian and Brisk in English', () {
      const fa = AppStrings(AppLanguage.fa);
      const en = AppStrings(AppLanguage.en);

      expect(fa.appName, persianAppName);
      expect(fa.appName.contains('\u200c'), isTrue);
      expect(fa.aboutApp, 'درباره $persianAppName');

      expect(en.appName, 'Brisk');
      expect(en.aboutApp, 'About Brisk');
    });

    test('zero leftover بریسک or برسک strings anywhere in app/lib/', () {
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue);
      final matches = <String>[];
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final content = entity.readAsStringSync();
        if (content.contains('بریسک') || content.contains('برسک')) {
          matches.add(entity.path);
        }
      }
      expect(matches, isEmpty, reason: 'Found legacy Persian spelling in: $matches');
    });

    testWidgets(
      'OnboardingFlow, MobileChatListView, AboutSettingsSection, LockScreen, and LaunchLogo show بی‌ریسک in FA and Brisk in EN',
      (tester) async {
        tester.view.physicalSize = const Size(420, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // 1. OnboardingFlow (FA vs EN)
        final faCtrl = await _makeAppController(language: AppLanguage.fa);
        addTearDown(faCtrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: OnboardingFlow(controller: faCtrl, onComplete: () {}),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(persianAppName), findsOneWidget);
        expect(find.text('بریسک'), findsNothing);

        final enCtrl = await _makeAppController(language: AppLanguage.en);
        addTearDown(enCtrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: OnboardingFlow(controller: enCtrl, onComplete: () {}),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Brisk'), findsOneWidget);

        // 2. MobileChatListView header (FA vs EN)
        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: Scaffold(
              body: MobileChatListView(
                controller: faCtrl,
                onOpenNewChat: () {},
                onSelectRoom: (_) {},
                onOpenSavedMessages: () {},
                onOpenAccountSwitcher: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(persianAppName), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: Scaffold(
              body: MobileChatListView(
                controller: enCtrl,
                onOpenNewChat: () {},
                onSelectRoom: (_) {},
                onOpenSavedMessages: () {},
                onOpenAccountSwitcher: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Brisk'), findsOneWidget);

        // 3. AboutSettingsSection (FA vs EN)
        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: Scaffold(
              body: SingleChildScrollView(
                child: AboutSettingsSection(
                  controller: faCtrl,
                  onShowToast: (_, {isError = false}) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(persianAppName), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: Scaffold(
              body: SingleChildScrollView(
                child: AboutSettingsSection(
                  controller: enCtrl,
                  onShowToast: (_, {isError = false}) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Brisk'), findsOneWidget);

        // 4. BriskLaunchLogoOverlay (FA vs EN)
        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: const BriskLaunchLogoOverlay(
              isReady: false,
              enabled: false,
              isPersian: true,
              child: SizedBox.shrink(),
            ),
          ),
        );
        await tester.pump();
        expect(find.text(persianAppName), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: const BriskLaunchLogoOverlay(
              isReady: false,
              enabled: false,
              isPersian: false,
              child: SizedBox.shrink(),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Brisk'), findsOneWidget);

        // 5. BriskLockScreen (desktop FA vs EN)
        tester.view.physicalSize = const Size(1024, 768);
        final lockService = AppLockService();
        addTearDown(lockService.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: BriskLockScreen(
              service: lockService,
              language: AppLanguage.fa,
              forceMobilePinPad: false,
              autoPromptTouchId: false,
              animationsEnabled: false,
              onLogout: () {},
            ),
          ),
        );
        await tester.pump();
        expect(find.text('$persianAppName قفل است'), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: BriskLockScreen(
              service: lockService,
              language: AppLanguage.en,
              forceMobilePinPad: false,
              autoPromptTouchId: false,
              animationsEnabled: false,
              onLogout: () {},
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Brisk is locked'), findsOneWidget);
      },
    );
  });

  group('Feature 14: Compact signal indicator + click-to-open diagnostics popover', () {
    testWidgets(
      '1:1 call hides inline TX/RX/Relay stats by default, opens popover on signal tap, and closes on outside tap',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final call = _TestCallController()
          ..phase = CallPhase.connected
          ..isVideo = true
          ..hasRemoteStream = false
          ..cameraEnabled = false
          ..peerName = 'Sara Ahmadi'
          ..networkQuality = NetworkQuality.good
          ..mediaStats = 'TX 48 kbps · RX 52 kbps · Relay · 14ms'
          ..statusDetail = 'ICE connected via TURN relay'
          ..audioDiagnostics = const CallAudioDiagnostics(
            txKbps: 48.2,
            rxKbps: 52.4,
            jitterMs: 6.5,
            packetsLost: 2,
          )
          ..elapsed = const Duration(minutes: 1, seconds: 23)
          ..stageExpanded = true;
        addTearDown(call.dispose);

        await tester.pumpWidget(
          _wrapCallOverlay(
            callController: call,
            peerUserIdOverride: '@sara:example.org',
            viewport: const Size(1200, 760),
          ),
        );
        await tester.pumpAndSettle();

        // (a) Long inline diagnostics text is NOT visible by default.
        expect(find.textContaining('TX 48 kbps'), findsNothing);
        expect(find.textContaining('Relay'), findsNothing);
        expect(find.textContaining('ICE connected'), findsNothing);
        expect(find.byKey(const ValueKey('call_diagnostics_popover')), findsNothing);

        // Compact signal indicator IS visible.
        final signalBtn = find.byKey(const ValueKey('call_signal_indicator'));
        expect(signalBtn, findsOneWidget);

        // (b) Tapping signal indicator opens diagnostics popover + export button.
        await tester.tap(signalBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('call_diagnostics_popover')), findsOneWidget);
        expect(find.byKey(const ValueKey('call_diagnostics_media_stats')), findsOneWidget);
        expect(find.textContaining('TX 48 kbps'), findsOneWidget);
        expect(find.textContaining('ICE connected via TURN relay'), findsOneWidget);
        expect(find.text('48.2 kbps'), findsOneWidget);
        expect(find.text('52.4 kbps'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('call-diagnostics-popover-export-btn')),
          findsOneWidget,
        );
        expect(find.byType(BackdropFilter), findsNothing);

        // (c) Tapping outside closes the popover cleanly.
        await tester.tapAt(const Offset(24, 400));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('call_diagnostics_popover')), findsNothing);
      },
    );

    testWidgets(
      '1:1 diagnostics popover renders cleanly on mobile Persian RTL with Persian digits',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final call = _TestCallController()
          ..phase = CallPhase.connected
          ..isVideo = false
          ..peerName = 'سارا احمدی'
          ..networkQuality = NetworkQuality.excellent
          ..mediaStats = 'TX 64 kbps · RX 64 kbps · Direct'
          ..elapsed = const Duration(minutes: 2, seconds: 5)
          ..stageExpanded = true;
        addTearDown(call.dispose);

        await tester.pumpWidget(
          _wrapCallOverlay(
            callController: call,
            peerUserIdOverride: '@sara:example.org',
            viewport: const Size(390, 844),
            textDirection: TextDirection.rtl,
            locale: const Locale('fa'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('TX 64 kbps'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('call_signal_indicator')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('call_diagnostics_popover')), findsOneWidget);
        expect(find.text('وضعیت اتصال و عیب‌یابی'), findsOneWidget);
        expect(find.text('عالی'), findsOneWidget);
        expect(find.text('۰۲:۰۵'), findsAtLeastNWidgets(1));
        expect(find.textContaining('TX 64 kbps'), findsOneWidget);

        // Tap outside closes cleanly.
        await tester.tapAt(const Offset(20, 700));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('call_diagnostics_popover')), findsNothing);
      },
    );

    testWidgets(
      'GroupCallStage hides inline discovery diagnostics by default, opens popover on signal tap, and closes on outside tap',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final layoutCtrl = GroupCallLayoutController(
          initialTiles: buildPreviewTiles('Kurosh', const ['Alice', 'Bob']),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
            home: GroupCallStage(
              roomName: 'Team Room',
              discovery: const MatrixRtcDiscovery(
                supported: true,
                source: 'well-known',
                detail: 'MatrixRTC LiveKit SFU healthy',
                livekitServiceUrl: 'https://livekit.example.org',
              ),
              layoutController: layoutCtrl,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Hidden by default.
        expect(find.textContaining('MatrixRTC LiveKit SFU healthy'), findsNothing);
        expect(
          find.byKey(const ValueKey('group_call_diagnostics_popover')),
          findsNothing,
        );

        // Tap compact signal indicator -> popover opens with details & export button.
        await tester.tap(find.byKey(const ValueKey('group_call_signal_indicator')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('group_call_diagnostics_popover')),
          findsOneWidget,
        );
        expect(find.textContaining('MatrixRTC LiveKit SFU healthy'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('group-call-diagnostics-export-btn')),
          findsOneWidget,
        );

        // Tap outside closes it.
        await tester.tapAt(const Offset(24, 400));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('group_call_diagnostics_popover')),
          findsNothing,
        );
      },
    );
  });
}

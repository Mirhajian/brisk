import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/call_device_power_service.dart';
import 'package:brisk/platform/mini_window_service.dart';
import 'package:brisk/services/call_controller.dart';
import 'package:brisk/services/call_models.dart';
import 'package:brisk/ui/call_overlay.dart';
import 'package:brisk/ui/widgets/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'widget_test.dart' show FakeMatrixService;

class _TestCallController extends CallController {
  _TestCallController()
      : super(
          matrixService: FakeMatrixService(),
          miniWindowService: NoopMiniWindowService(),
        );

  void emitChange() => notifyListeners();
}

class _FakePowerBridge implements CallDevicePowerBridge {
  final List<bool> awakeCalls = [];
  final List<bool> proximityCalls = [];

  bool currentAwake = false;
  bool currentProximity = false;

  @override
  Future<void> setKeepScreenAwake(bool enabled) async {
    currentAwake = enabled;
    awakeCalls.add(enabled);
  }

  @override
  Future<void> setProximityScreenOff(bool enabled) async {
    currentProximity = enabled;
    proximityCalls.add(enabled);
  }
}

Widget _wrapCallOverlay({
  required CallController controller,
  CallDevicePowerService? powerService,
  bool disableAnimations = false,
  TextDirection textDirection = TextDirection.ltr,
  Locale? locale,
}) {
  return MaterialApp(
    locale: locale,
    theme: BriskTheme.build(
      Brightness.dark,
      BriskAccent.azure,
      preset: BriskThemePreset.nightBlue,
    ),
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(1000, 700),
        disableAnimations: disableAnimations,
      ),
      child: Directionality(
        textDirection: textDirection,
        child: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              CallOverlayLayer(
                callController: controller,
                powerService: powerService,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

_TestCallController _makeConnectedVideoCall() {
  final call = _TestCallController();
  call.phase = CallPhase.connected;
  call.isVideo = true;
  call.hasRemoteStream = true;
  call.cameraEnabled = true;
  call.peerName = 'Alice';
  call.stageExpanded = true;
  return call;
}

void main() {
  group('CallOverlayLayer 1:1 layout & animations', () {
    testWidgets('defaults to remote large and local small bottom-right PiP',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final call = _makeConnectedVideoCall();
      final bridge = _FakePowerBridge();
      final power = CallDevicePowerService(bridge: bridge, isAndroidOverride: false);
      addTearDown(call.dispose);

      await tester.pumpWidget(
        _wrapCallOverlay(controller: call, powerService: power),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('call_stage_pip')), findsOneWidget);
      expect(find.byKey(const ValueKey('call_primary_remote')), findsOneWidget);
      expect(find.byKey(const ValueKey('call_pip_local')), findsOneWidget);
      expect(find.byKey(const ValueKey('call_pip_tile')), findsOneWidget);

      final stageRect = tester.getRect(find.byKey(const ValueKey('call_stage_pip')));
      final primaryRect =
          tester.getRect(find.byKey(const ValueKey('call_primary_remote')));
      final pipRect = tester.getRect(find.byKey(const ValueKey('call_pip_tile')));

      // Remote fills the stage; local PiP is much smaller and anchored bottom-right.
      expect(primaryRect.width, closeTo(stageRect.width, 1.0));
      expect(primaryRect.height, closeTo(stageRect.height, 1.0));
      expect(pipRect.width, lessThan(stageRect.width * 0.4));
      expect(pipRect.height, lessThan(stageRect.height * 0.4));
      expect(pipRect.right, closeTo(stageRect.right - 12.0, 2.0));
      expect(pipRect.bottom, closeTo(stageRect.bottom - 12.0, 2.0));
    });

    testWidgets('tapping small PiP swaps remote <-> local in both directions',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final call = _makeConnectedVideoCall();
      final power = CallDevicePowerService(
        bridge: _FakePowerBridge(),
        isAndroidOverride: false,
      );
      addTearDown(call.dispose);

      await tester.pumpWidget(
        _wrapCallOverlay(controller: call, powerService: power),
      );
      await tester.pumpAndSettle();

      // Initially remote large + local small PiP.
      expect(find.byKey(const ValueKey('call_primary_remote')), findsOneWidget);
      expect(find.byKey(const ValueKey('call_pip_local')), findsOneWidget);

      // Tap small tile -> local becomes large, remote becomes small PiP.
      await tester.tap(find.byKey(const ValueKey('call_pip_tile')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('call_primary_local')), findsOneWidget);
      expect(find.byKey(const ValueKey('call_pip_remote')), findsOneWidget);
      expect(find.byKey(const ValueKey('call_pip_tile')), findsOneWidget);

      // Tap small tile again -> swaps back to remote large + local small PiP.
      await tester.tap(find.byKey(const ValueKey('call_pip_tile')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('call_primary_remote')), findsOneWidget);
      expect(find.byKey(const ValueKey('call_pip_local')), findsOneWidget);
      expect(find.byKey(const ValueKey('call_pip_tile')), findsOneWidget);
    });

    testWidgets('top equal-split toggle switches between PiP and 50/50 split',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final call = _makeConnectedVideoCall();
      final power = CallDevicePowerService(
        bridge: _FakePowerBridge(),
        isAndroidOverride: false,
      );
      addTearDown(call.dispose);

      await tester.pumpWidget(
        _wrapCallOverlay(controller: call, powerService: power),
      );
      await tester.pumpAndSettle();

      final toggleFinder = find.byKey(const ValueKey('call_layout_split_toggle'));
      expect(toggleFinder, findsOneWidget);
      expect(find.byIcon(LucideIcons.columns2), findsOneWidget);

      // Switch to Equal Split (landscape -> side-by-side 50/50).
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('call_stage_equal_split')), findsOneWidget);
      expect(find.byKey(const ValueKey('call_pip_tile')), findsNothing);
      expect(find.byIcon(LucideIcons.pictureInPicture2), findsOneWidget);

      final remoteRect =
          tester.getRect(find.byKey(const ValueKey('call_split_remote')));
      final localRect =
          tester.getRect(find.byKey(const ValueKey('call_split_local')));
      expect(remoteRect.width, closeTo(localRect.width, 1.5));
      expect(remoteRect.top, closeTo(localRect.top, 1.5));
      expect(localRect.left, greaterThan(remoteRect.right));

      // Switch back to Spotlight/PiP.
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('call_stage_pip')), findsOneWidget);
      expect(find.byKey(const ValueKey('call_pip_tile')), findsOneWidget);
      expect(find.byIcon(LucideIcons.columns2), findsOneWidget);
    });

    testWidgets('equal-split stacks 50/50 vertically on portrait viewport',
        (tester) async {
      tester.view.physicalSize = const Size(420, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final call = _makeConnectedVideoCall();
      final power = CallDevicePowerService(
        bridge: _FakePowerBridge(),
        isAndroidOverride: false,
      );
      addTearDown(call.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(
            Brightness.dark,
            BriskAccent.azure,
            preset: BriskThemePreset.nightBlue,
          ),
          home: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                CallOverlayLayer(callController: call, powerService: power),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('call_layout_split_toggle')));
      await tester.pumpAndSettle();

      final remoteRect =
          tester.getRect(find.byKey(const ValueKey('call_split_remote')));
      final localRect =
          tester.getRect(find.byKey(const ValueKey('call_split_local')));
      expect(remoteRect.height, closeTo(localRect.height, 1.5));
      expect(remoteRect.left, closeTo(localRect.left, 1.5));
      expect(localRect.top, greaterThan(remoteRect.bottom));
    });

    testWidgets(
        'remote screen share auto-focuses presenter and restores previous 1:1 layout when stopped',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final call = _makeConnectedVideoCall();
      final power = CallDevicePowerService(
        bridge: _FakePowerBridge(),
        isAndroidOverride: false,
      );
      addTearDown(call.dispose);

      await tester.pumpWidget(
        _wrapCallOverlay(controller: call, powerService: power),
      );
      await tester.pumpAndSettle();

      // User chooses Equal Split mode first.
      await tester.tap(find.byKey(const ValueKey('call_layout_split_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('call_stage_equal_split')), findsOneWidget);

      // Remote begins screen sharing -> auto-focuses screen share stage.
      call.remoteIsScreenSharing = true;
      call.remoteHasSeparateScreenTrack = true;
      call.emitChange();
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('call_stage_screen_share')), findsOneWidget);
      expect(find.byKey(const ValueKey('call_presenter_primary')), findsOneWidget);
      expect(find.byKey(const ValueKey('call_layout_split_toggle')), findsNothing);

      // Remote stops screen sharing -> smoothly restores Equal Split layout.
      call.remoteIsScreenSharing = false;
      call.remoteHasSeparateScreenTrack = false;
      call.emitChange();
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('call_stage_equal_split')), findsOneWidget);
      expect(find.byKey(const ValueKey('call_layout_split_toggle')), findsOneWidget);
    });

    testWidgets('dragging PiP clamps to stage bounds and snaps to nearest corner',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final call = _makeConnectedVideoCall();
      final power = CallDevicePowerService(
        bridge: _FakePowerBridge(),
        isAndroidOverride: false,
      );
      addTearDown(call.dispose);

      await tester.pumpWidget(
        _wrapCallOverlay(controller: call, powerService: power),
      );
      await tester.pumpAndSettle();

      final stageRect = tester.getRect(find.byKey(const ValueKey('call_stage_pip')));

      // Drag far toward top-left (well past bounds).
      await tester.drag(
        find.byKey(const ValueKey('call_pip_tile')),
        const Offset(-2000, -2000),
      );
      await tester.pumpAndSettle();

      final snappedRect =
          tester.getRect(find.byKey(const ValueKey('call_pip_tile')));
      expect(snappedRect.left, closeTo(stageRect.left + 12.0, 2.0));
      expect(snappedRect.top, closeTo(stageRect.top + 12.0, 2.0));
    });

    testWidgets('reduce-motion sets transition durations to Duration.zero',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final call = _makeConnectedVideoCall();
      final power = CallDevicePowerService(
        bridge: _FakePowerBridge(),
        isAndroidOverride: false,
      );
      addTearDown(call.dispose);

      // With animations enabled -> standard BriskDurations.
      await tester.pumpWidget(
        _wrapCallOverlay(
          controller: call,
          powerService: power,
          disableAnimations: false,
        ),
      );
      await tester.pumpAndSettle();

      final normalSwitcher = tester.widget<AnimatedSwitcher>(
        find.byKey(const ValueKey('call_stage_switcher')),
      );
      final normalPipPos = tester.widget<AnimatedPositioned>(
        find.byKey(const ValueKey('call_pip_positioned')),
      );
      expect(normalSwitcher.duration, BriskDurations.panel);
      expect(normalPipPos.duration, BriskDurations.panel);

      // With disableAnimations: true -> Duration.zero everywhere.
      await tester.pumpWidget(
        _wrapCallOverlay(
          controller: call,
          powerService: power,
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();

      final reducedSwitcher = tester.widget<AnimatedSwitcher>(
        find.byKey(const ValueKey('call_stage_switcher')),
      );
      final reducedPipPos = tester.widget<AnimatedPositioned>(
        find.byKey(const ValueKey('call_pip_positioned')),
      );
      expect(reducedSwitcher.duration, Duration.zero);
      expect(reducedPipPos.duration, Duration.zero);
    });

    testWidgets('renders cleanly in FA/RTL direction without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final call = _makeConnectedVideoCall();
      final power = CallDevicePowerService(
        bridge: _FakePowerBridge(),
        isAndroidOverride: false,
      );
      addTearDown(call.dispose);

      await tester.pumpWidget(
        _wrapCallOverlay(
          controller: call,
          powerService: power,
          textDirection: TextDirection.rtl,
          locale: const Locale('fa'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('تقسیم مساوی'), findsOneWidget);
      expect(find.text('مشاهده گفتگوها'), findsOneWidget);
      expect(find.text('شما'), findsOneWidget);
    });
  });

  group('CallDevicePowerService', () {
    test('enables wakelock for video & screen share, disables proximity', () async {
      final bridge = _FakePowerBridge();
      final service = CallDevicePowerService(bridge: bridge, isAndroidOverride: true);

      // Video call -> keep awake ON, proximity OFF.
      await service.syncForCall(
        isInCall: true,
        isVideo: true,
        screenSharing: false,
        remoteIsScreenSharing: false,
      );
      expect(service.keepScreenAwake, isTrue);
      expect(service.proximityScreenOff, isFalse);
      expect(bridge.currentAwake, isTrue);
      expect(bridge.currentProximity, isFalse);

      // Voice call with remote screen share -> keep awake stays ON, proximity OFF.
      await service.syncForCall(
        isInCall: true,
        isVideo: false,
        screenSharing: false,
        remoteIsScreenSharing: true,
      );
      expect(service.keepScreenAwake, isTrue);
      expect(service.proximityScreenOff, isFalse);
      // No redundant bridge calls when state didn't change.
      expect(bridge.awakeCalls, [true]);

      // Call ends -> releases wakelock.
      await service.syncForCall(
        isInCall: false,
        isVideo: false,
        screenSharing: false,
        remoteIsScreenSharing: false,
      );
      expect(service.keepScreenAwake, isFalse);
      expect(service.proximityScreenOff, isFalse);
      expect(bridge.currentAwake, isFalse);
    });

    test(
        'enables proximity ONLY for Android voice earpiece calls and disables for speaker/BT/wired/non-Android',
        () async {
      final androidBridge = _FakePowerBridge();
      final androidService =
          CallDevicePowerService(bridge: androidBridge, isAndroidOverride: true);

      // Android voice call on default earpiece -> proximity ON, awake OFF.
      await androidService.syncForCall(
        isInCall: true,
        isVideo: false,
        screenSharing: false,
        remoteIsScreenSharing: false,
        selectedAudioOutputId: 'earpiece',
        audioOutputDevices: [
          MediaDeviceInfo(deviceId: 'earpiece', label: 'Phone Earpiece', kind: 'audiooutput'),
          MediaDeviceInfo(deviceId: 'speaker', label: 'Speakerphone', kind: 'audiooutput'),
        ],
      );
      expect(androidService.keepScreenAwake, isFalse);
      expect(androidService.proximityScreenOff, isTrue);
      expect(androidBridge.currentProximity, isTrue);

      // Switch to speaker -> proximity OFF.
      await androidService.syncForCall(
        isInCall: true,
        isVideo: false,
        screenSharing: false,
        remoteIsScreenSharing: false,
        selectedAudioOutputId: 'speaker',
        audioOutputDevices: [
          MediaDeviceInfo(deviceId: 'earpiece', label: 'Phone Earpiece', kind: 'audiooutput'),
          MediaDeviceInfo(deviceId: 'speaker', label: 'Speakerphone', kind: 'audiooutput'),
        ],
      );
      expect(androidService.proximityScreenOff, isFalse);
      expect(androidBridge.currentProximity, isFalse);

      // Switch to speaker via speakerphoneOn flag -> proximity OFF even if id is null.
      await androidService.syncForCall(
        isInCall: true,
        isVideo: false,
        screenSharing: false,
        remoteIsScreenSharing: false,
        speakerphoneOn: true,
        selectedAudioOutputId: null,
      );
      expect(androidService.proximityScreenOff, isFalse);
      expect(androidBridge.currentProximity, isFalse);

      // Switch to Bluetooth headset -> proximity stays OFF.
      await androidService.syncForCall(
        isInCall: true,
        isVideo: false,
        screenSharing: false,
        remoteIsScreenSharing: false,
        selectedAudioOutputId: 'bt-1',
        audioOutputDevices: [
          MediaDeviceInfo(deviceId: 'bt-1', label: 'Bluetooth Headset', kind: 'audiooutput'),
        ],
      );
      expect(androidService.proximityScreenOff, isFalse);

      // Wired headset connected with default selection -> proximity stays OFF.
      await androidService.syncForCall(
        isInCall: true,
        isVideo: false,
        screenSharing: false,
        remoteIsScreenSharing: false,
        selectedAudioOutputId: null,
        audioOutputDevices: [
          MediaDeviceInfo(deviceId: 'wired-1', label: 'Wired Headphones', kind: 'audiooutput'),
        ],
      );
      expect(androidService.proximityScreenOff, isFalse);

      // Back to earpiece, then releaseAll() -> proximity OFF.
      await androidService.syncForCall(
        isInCall: true,
        isVideo: false,
        screenSharing: false,
        remoteIsScreenSharing: false,
        selectedAudioOutputId: 'earpiece',
      );
      expect(androidService.proximityScreenOff, isTrue);
      await androidService.releaseAll();
      expect(androidService.proximityScreenOff, isFalse);
      expect(androidBridge.currentProximity, isFalse);

      // Non-Android (macOS/Windows) voice call -> never enables proximity.
      final desktopBridge = _FakePowerBridge();
      final desktopService =
          CallDevicePowerService(bridge: desktopBridge, isAndroidOverride: false);
      await desktopService.syncForCall(
        isInCall: true,
        isVideo: false,
        screenSharing: false,
        remoteIsScreenSharing: false,
        selectedAudioOutputId: 'earpiece',
      );
      expect(desktopService.keepScreenAwake, isFalse);
      expect(desktopService.proximityScreenOff, isFalse);
      expect(desktopBridge.proximityCalls, isEmpty);
    });

    testWidgets('CallOverlayLayer wires power service and releases on dispose',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final call = _makeConnectedVideoCall();
      final bridge = _FakePowerBridge();
      final power = CallDevicePowerService(bridge: bridge, isAndroidOverride: true);
      addTearDown(call.dispose);

      await tester.pumpWidget(
        _wrapCallOverlay(controller: call, powerService: power),
      );
      await tester.pump();

      expect(bridge.currentAwake, isTrue);
      expect(bridge.currentProximity, isFalse);

      // Switch to voice call on Android earpiece -> awake OFF, proximity ON.
      call.isVideo = false;
      call.cameraEnabled = false;
      call.selectedAudioOutputId = 'earpiece';
      call.emitChange();
      await tester.pump();

      expect(bridge.currentAwake, isFalse);
      expect(bridge.currentProximity, isTrue);

      // Unmount CallOverlayLayer -> releases all locks.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(bridge.currentAwake, isFalse);
      expect(bridge.currentProximity, isFalse);
    });
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'core/localization.dart';
import 'core/theme.dart';
import 'services/call_controller.dart';
import 'services/call_models.dart';
import 'state/app_controller.dart';
import 'ui/design/design_system.dart';
import 'ui/first_login_preferences_screen.dart';
import 'ui/lock_screen.dart';
import 'ui/login_screen.dart';
import 'ui/shell_screen.dart';
import 'ui/widgets/brisk_logo_motion.dart';

class BriskApp extends StatefulWidget {
  const BriskApp({
    super.key,
    required this.controller,
    this.callController,
  });

  final AppController controller;
  final CallController? callController;

  @override
  State<BriskApp> createState() => _BriskAppState();
}

class _BriskAppState extends State<BriskApp> with WidgetsBindingObserver {
  static const MethodChannel _nativeChannel = MethodChannel('io.github.mirhajian.brisk/native');

  bool _isWindowFocused = true;
  bool _isLifecycleResumed = true;
  bool _wasBackgrounded = false;
  bool _wasDeferringAutoLock = false;

  bool get _isAppActive => _isWindowFocused && _isLifecycleResumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_handleHardwareKeyEvent);
    _isWindowFocused = widget.controller.isWindowFocused;
    final initialState = WidgetsBinding.instance.lifecycleState;
    _isLifecycleResumed =
        initialState == null || initialState == AppLifecycleState.resumed;

    _attachHooks(widget.controller, widget.callController);

    _nativeChannel.setMethodCallHandler(_handleNativeCall);
    _nativeChannel.invokeMethod<bool>('isWindowFocused').then((focused) {
      if (focused != null && mounted) {
        if (_isWindowFocused != focused) {
          setState(() => _isWindowFocused = focused);
        }
        widget.controller.setWindowFocused(focused);
      }
    }).catchError((_) {});
  }

  @override
  void didUpdateWidget(covariant BriskApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.callController != widget.callController) {
      _detachHooks(oldWidget.controller, oldWidget.callController);
      _attachHooks(widget.controller, widget.callController);
    }
  }

  void _attachHooks(AppController controller, CallController? callController) {
    controller.appLockService.shouldDeferAutoLock = _shouldDeferAutoLock;
    controller.onAccountChangedOrLogout = _handleAccountReset;
    _wasDeferringAutoLock = _shouldDeferAutoLock();
    callController?.addListener(_onCallControllerChanged);
  }

  void _detachHooks(AppController controller, CallController? callController) {
    if (controller.appLockService.shouldDeferAutoLock == _shouldDeferAutoLock) {
      controller.appLockService.shouldDeferAutoLock = null;
    }
    if (controller.onAccountChangedOrLogout == _handleAccountReset) {
      controller.onAccountChangedOrLogout = null;
    }
    callController?.removeListener(_onCallControllerChanged);
  }

  bool _shouldDeferAutoLock() {
    final call = widget.callController;
    if (call == null) return false;
    return call.isCallScreenVisible;
  }

  void _onCallControllerChanged() {
    final nowDeferring = _shouldDeferAutoLock();
    if (_wasDeferringAutoLock && !nowDeferring) {
      // Leaving the call screen or ending the call: lock immediately if the
      // auto-lock timeout already elapsed while on the call screen.
      widget.controller.appLockService.checkAutoLock();
    }
    _wasDeferringAutoLock = nowDeferring;
  }

  Future<void> _handleAccountReset() async {
    final call = widget.callController;
    if (call == null) return;
    await call.resetForAccountSwitch();
  }

  bool _handleHardwareKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent) {
      widget.controller.appLockService.recordActivity();
    }
    return false;
  }

  @override
  void dispose() {
    _detachHooks(widget.controller, widget.callController);
    HardwareKeyboard.instance.removeHandler(_handleHardwareKeyEvent);
    _nativeChannel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'windowFocusChanged':
        final args = call.arguments as Map?;
        final focused = args?['focused'] as bool?;
        if (focused != null) {
          if (focused) {
            widget.controller.appLockService.checkAutoLock();
          }
          if (_isWindowFocused != focused && mounted) {
            setState(() => _isWindowFocused = focused);
          }
          widget.controller.setWindowFocused(focused);
        }
      case 'systemDidWake':
      case 'networkChanged':
        widget.controller.appLockService.checkAutoLock();
        unawaited(
          widget.controller.nudgeSilentReconnect(fromWakeOrResume: true),
        );
        unawaited(
          widget.callController?.onSystemWakeOrNetworkChange() ?? Future.value(),
        );
      case 'openNotification':
        final args = call.arguments as Map?;
        final accountUserId = args?['accountUserId'] as String?;
        final roomId = args?['roomId'] as String?;
        unawaited(
          widget.controller.openNotificationTarget(
            accountUserId: accountUserId,
            roomId: roomId,
          ),
        );
      case 'onDeviceShake':
        widget.controller.emitDeviceShake();
      case 'dragEntered':
      case 'dragUpdated':
        final args = call.arguments as Map?;
        widget.controller.dragOverlayState.value = (
          visible: true,
          count: (args?['count'] as num?)?.toInt() ?? 1,
          hasMedia: args?['hasMedia'] as bool? ?? true,
          dropYFraction: (args?['dropYFraction'] as num?)?.toDouble(),
        );
      case 'dragExited':
        widget.controller.dragOverlayState.value = (
          visible: false,
          count: 0,
          hasMedia: true,
          dropYFraction: null,
        );
      case 'filesDropped':
        widget.controller.dragOverlayState.value = (
          visible: false,
          count: 0,
          hasMedia: true,
          dropYFraction: null,
        );
        final args = call.arguments as Map?;
        final rawPaths = args?['paths'] as List?;
        final paths = rawPaths?.whereType<String>().toList() ?? const <String>[];
        if (paths.isNotEmpty) {
          final dropY = (args?['dropYFraction'] as num?)?.toDouble();
          widget.controller.onNativeFilesDropped?.call(paths, dropY);
        }
    }
    return null;
  }

  @override
  void didChangePlatformBrightness() {
    final sysBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    widget.controller.handlePlatformBrightnessChanged(sysBrightness);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _wasBackgrounded = true;
    }
    if (resumed) {
      widget.controller.appLockService.checkAutoLock();
      if (_wasBackgrounded) {
        _wasBackgrounded = false;
        unawaited(
          widget.controller.nudgeSilentReconnect(fromWakeOrResume: true),
        );
      }
    }
    if ((_isLifecycleResumed != resumed || _isWindowFocused != resumed) &&
        mounted) {
      setState(() {
        _isLifecycleResumed = resumed;
        _isWindowFocused = resumed;
      });
    }
    widget.controller.setWindowFocused(resumed);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final callController = widget.callController;
    final listenables = <Listenable>[
      controller.themeNotifier,
      controller.appLockService,
      ?callController,
    ];
    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (_, _) {
        final preset = controller.themePreset;
        final lightPreset = preset.brightness == Brightness.light
            ? preset
            : BriskThemePreset.dayCrisp;
        final darkPreset = preset.brightness == Brightness.dark
            ? preset
            : BriskThemePreset.nightBlue;
        final isLoggedIn = controller.authPhase == AuthPhase.loggedIn;
        final isLocked = isLoggedIn && controller.appLockService.isLocked;
        final showFirstLoginPrefs =
            isLoggedIn && !isLocked && controller.showFirstLoginPreferences;
        final showLockedCallOverlay = isLocked &&
            callController != null &&
            callController.isInCall &&
            (callController.phase == CallPhase.incomingRinging ||
                callController.stageExpanded);

        return MaterialApp(
          title: 'Brisk',
          debugShowCheckedModeBanner: false,
          theme: BriskTheme.build(Brightness.light, controller.accent, preset: lightPreset),
          darkTheme: BriskTheme.build(Brightness.dark, controller.accent, preset: darkPreset),
          themeMode: controller.useSystemTheme
              ? ThemeMode.system
              : (preset.brightness == Brightness.dark
                  ? ThemeMode.dark
                  : ThemeMode.light),
          home: BriskLaunchLogoOverlay(
            isReady: controller.authPhase != AuthPhase.checking,
            enabled: controller.animationsEnabled,
            isPersian: controller.strings.isRtl,
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (_) => controller.appLockService.recordActivity(),
              child: AnimatedSwitcher(
                duration: controller.animationsEnabled
                    ? const Duration(milliseconds: 200)
                    : Duration.zero,
                child: isLocked
                    ? Stack(
                        key: const ValueKey('lock-screen-stack'),
                        fit: StackFit.expand,
                        children: [
                          BriskLockScreen(
                            key: const ValueKey('lock-screen'),
                            service: controller.appLockService,
                            language: controller.language,
                            isAppActive: _isAppActive && !showLockedCallOverlay,
                            animationsEnabled: controller.animationsEnabled,
                            pendingUnsentCount: controller.countPendingUnsentSends,
                            onUnlocked: () => controller.markSelectedRoomReadIfVisible(),
                            onLogout: () async {
                              await controller.appLockService.removePasscode();
                              await controller.logout();
                            },
                          ),
                          if (showLockedCallOverlay)
                            _LockedCallOverlay(
                              key: const ValueKey('locked-call-overlay'),
                              callController: callController,
                              hideCallerIdentity: controller
                                  .appLockService.hideNotificationsWhenLocked,
                              language: controller.language,
                            ),
                        ],
                      )
                    : showFirstLoginPrefs
                        ? FirstLoginPreferencesScreen(
                            key: const ValueKey('first-login-prefs-screen'),
                            controller: controller,
                          )
                        : isLoggedIn
                            ? ShellScreen(
                                key: const ValueKey('shell-screen'),
                                controller: controller,
                                callController: callController,
                              )
                            : ListenableBuilder(
                                key: const ValueKey('login-screen'),
                                listenable: controller,
                                builder: (_, _) => LoginScreen(
                                  controller: controller,
                                ),
                              ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Minimal lock-safe incoming/active call overlay shown over [BriskLockScreen]
/// while the app is locked. Exposes zero chat lists or message content, and
/// honors `hideNotificationsWhenLocked`.
class _LockedCallOverlay extends StatelessWidget {
  const _LockedCallOverlay({
    super.key,
    required this.callController,
    required this.hideCallerIdentity,
    required this.language,
  });

  final CallController callController;
  final bool hideCallerIdentity;
  final AppLanguage language;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final isRtl = language == AppLanguage.fa;
    final isIncoming = callController.phase == CallPhase.incomingRinging;
    final rawPeer = callController.peerName?.trim() ?? '';
    final title = hideCallerIdentity || rawPeer.isEmpty
        ? (isIncoming
            ? (isRtl ? 'تماس ورودی' : 'Incoming call')
            : (isRtl ? 'تماس فعال' : 'Active call'))
        : rawPeer;
    final subtitle = isIncoming
        ? (callController.isVideo
            ? (isRtl ? 'تماس تصویری ورودی' : 'Incoming video call')
            : (isRtl ? 'تماس صوتی ورودی' : 'Incoming audio call'))
        : switch (callController.phase) {
            CallPhase.connected => callController.formattedDuration,
            CallPhase.reconnecting =>
              isRtl ? 'در حال اتصال مجدد…' : 'Reconnecting…',
            CallPhase.connecting || CallPhase.outgoingRinging =>
              isRtl ? 'در حال برقراری تماس…' : 'Connecting…',
            _ => isRtl ? 'تماس فعال' : 'Active call',
          };

    return Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: Material(
        color: c.canvas,
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Container(
                margin: const EdgeInsets.all(24),
                padding: const EdgeInsets.fromLTRB(28, 32, 28, 28),
                decoration: BoxDecoration(
                  color: c.surface1,
                  borderRadius: BriskRadius.lg,
                  border: Border.all(color: c.borderSubtle),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: c.surface2,
                        border: Border.all(color: c.borderSubtle),
                      ),
                      child: Icon(
                        callController.isVideo
                            ? LucideIcons.video
                            : LucideIcons.phoneCall,
                        size: 28,
                        color: c.brandPrimary,
                      ),
                    ),
                    const SizedBox(height: BriskSpacing.sp16),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: BriskType.displayTitle(
                        isPersian: isRtl,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: BriskSpacing.sp4),
                    Text(
                      subtitle,
                      textAlign: TextAlign.center,
                      style: BriskType.bodyCompact(
                        isPersian: isRtl,
                        color: c.textSecondary,
                      ),
                    ),
                    const SizedBox(height: BriskSpacing.sp24),
                    if (isIncoming)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Expanded(
                            child: BriskButton(
                              key: const ValueKey('locked-call-decline'),
                              label: isRtl ? 'رد تماس' : 'Decline',
                              variant: BriskButtonVariant.destructive,
                              leadingIcon: LucideIcons.phoneOff,
                              isPersian: isRtl,
                              onPressed: () => unawaited(
                                callController.declineCall(),
                              ),
                            ),
                          ),
                          const SizedBox(width: BriskSpacing.sp12),
                          Expanded(
                            child: BriskButton(
                              key: const ValueKey('locked-call-accept'),
                              label: isRtl ? 'پاسخ' : 'Accept',
                              variant: BriskButtonVariant.primary,
                              leadingIcon: LucideIcons.phone,
                              isPersian: isRtl,
                              onPressed: () => unawaited(
                                callController.acceptCall(
                                  withVideo: callController.isVideo,
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    else ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Expanded(
                            child: BriskButton(
                              key: const ValueKey('locked-call-mute'),
                              label: callController.micMuted
                                  ? (isRtl ? 'وصل صدا' : 'Unmute')
                                  : (isRtl ? 'بی‌صدا' : 'Mute'),
                              variant: BriskButtonVariant.secondary,
                              leadingIcon: callController.micMuted
                                  ? LucideIcons.micOff
                                  : LucideIcons.mic,
                              isPersian: isRtl,
                              onPressed: callController.toggleMic,
                            ),
                          ),
                          const SizedBox(width: BriskSpacing.sp12),
                          Expanded(
                            child: BriskButton(
                              key: const ValueKey('locked-call-hangup'),
                              label: isRtl ? 'پایان تماس' : 'End call',
                              variant: BriskButtonVariant.destructive,
                              leadingIcon: LucideIcons.phoneOff,
                              isPersian: isRtl,
                              onPressed: () => unawaited(
                                callController.hangUp(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: BriskSpacing.sp12),
                      BriskButton(
                        key: const ValueKey('locked-call-back-to-lock'),
                        label: isRtl ? 'بازگشت به صفحه قفل' : 'Return to lock screen',
                        variant: BriskButtonVariant.ghost,
                        compact: true,
                        isPersian: isRtl,
                        onPressed: callController.toggleStageExpanded,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

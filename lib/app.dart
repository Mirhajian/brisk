import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'core/theme.dart';
import 'services/call_controller.dart';
import 'state/app_controller.dart';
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _nativeChannel.setMethodCallHandler(_handleNativeCall);
    _nativeChannel.invokeMethod<bool>('isWindowFocused').then((focused) {
      if (focused != null && mounted) {
        widget.controller.setWindowFocused(focused);
      }
    }).catchError((_) {});
  }

  @override
  void dispose() {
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
          widget.controller.setWindowFocused(focused);
        }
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final focused = state == AppLifecycleState.resumed;
    if (focused) {
      widget.controller.appLockService.checkAutoLock();
    }
    widget.controller.setWindowFocused(focused);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: Listenable.merge([controller.themeNotifier, controller.appLockService]),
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
        return MaterialApp(
          title: 'Brisk',
          debugShowCheckedModeBanner: false,
          theme: BriskTheme.build(Brightness.light, controller.accent, preset: lightPreset),
          darkTheme: BriskTheme.build(Brightness.dark, controller.accent, preset: darkPreset),
          themeMode: preset.brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
          home: BriskLaunchLogoOverlay(
            isReady: controller.authPhase != AuthPhase.checking,
            enabled: controller.animationsEnabled,
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (_) => controller.appLockService.recordActivity(),
              child: AnimatedSwitcher(
                duration: controller.animationsEnabled
                    ? const Duration(milliseconds: 200)
                    : Duration.zero,
                child: isLocked
                    ? BriskLockScreen(
                        key: const ValueKey('lock-screen'),
                        service: controller.appLockService,
                        language: controller.language,
                        animationsEnabled: controller.animationsEnabled,
                        pendingUnsentCount: controller.countPendingUnsentSends,
                        onUnlocked: () => controller.markSelectedRoomReadIfVisible(),
                        onLogout: () async {
                          await controller.appLockService.removePasscode();
                          await controller.logout();
                        },
                      )
                    : isLoggedIn
                        ? ShellScreen(
                            key: const ValueKey('shell-screen'),
                            controller: controller,
                            callController: widget.callController,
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

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import 'app.dart';
import 'core/emoji/emoji_catalog.dart';
import 'platform/mini_window_service.dart';
import 'platform/secure_storage.dart';
import 'services/call_controller.dart';
import 'services/rust_matrix_service.dart';
import 'src/rust/frb_generated.dart';
import 'state/app_controller.dart';

Future<void> _initRustLib() async {
  if (Platform.isMacOS) {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final bundled = '$exeDir/../Frameworks/libbrisk_matrix_core.dylib';
    if (File(bundled).existsSync()) {
      await RustLib.init(externalLibrary: ExternalLibrary.open(bundled));
      return;
    }
  } else if (Platform.isWindows) {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final bundled = '$exeDir${Platform.pathSeparator}brisk_matrix_core.dll';
    if (File(bundled).existsSync()) {
      await RustLib.init(externalLibrary: ExternalLibrary.open(bundled));
      return;
    }
  }
  await RustLib.init();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Load ordered Unicode/CLDR emoji catalog on ALL platforms before frame 1
  // so Apple gets standard order/search and non-Apple gets zero system-emoji flash.
  await BriskEmojiCatalog.instance.ensureLoaded().timeout(
        const Duration(milliseconds: 1500),
        onTimeout: () {},
      );
  await _initRustLib();

  final matrixService = RustMatrixService();
  final controller = AppController(
    matrixService: matrixService,
    secureStorage: KeychainSecureStorage(),
  );
  final callController = CallController(
    matrixService: matrixService,
    miniWindowService: MethodChannelMiniWindowService(),
    soundService: controller.soundService,
    notificationService: controller.notificationService,
    accountLabelProvider: () => controller.session?.userId ?? '',
    ringtoneProvider: () => controller.callRingtone,
    soundEnabledProvider: () => controller.soundEnabled,
    notificationsEnabledProvider: () => controller.notificationsEnabled,
    onCallRecorded: (e) => unawaited(controller.callHistoryStore.recordEntry(e)),
    onCallEnded: (roomId, callId) => controller.onCallEnded(roomId, callId: callId),
    hideNotificationsProvider: () =>
        controller.appLockService.isLocked &&
        controller.appLockService.hideNotificationsWhenLocked,
  );
  controller.isInCallProvider = () => callController.isInCall;
  controller.activeCallRoomIdProvider = () => callController.roomId;
  runApp(BriskApp(controller: controller, callController: callController));
  await controller.initialize();
  // Silently check GitHub Releases for updates in the background (non-blocking).
  unawaited(controller.updateService.initialize());
}

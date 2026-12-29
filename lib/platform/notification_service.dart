import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';

import 'sound_service.dart';

/// Native macOS, Android, and Windows notification bridge backed by
/// `io.github.mirhajian.brisk/native`.
///
/// Uses `UNUserNotificationCenter` natively on macOS and native notifications on
/// Android and Windows so banners include the receiving account label without
/// extra Dart plugins.
class NotificationService {
  static const _channel = MethodChannel('io.github.mirhajian.brisk/native');

  const NotificationService();

  /// Posts a native notification for an incoming message.
  Future<void> showMessageNotification({
    required String id,
    required String title,
    required String accountLabel,
    required String body,
    required BriskNotifSound sound,
    Uint8List? avatarBytes,
    bool isLocked = false,
    bool isGroup = false,
    String? senderName,
    String? roomId,
    String? accountUserId,
  }) async {
    try {
      if (!(Platform.isMacOS || Platform.isAndroid || Platform.isWindows)) return;
      final soundName =
          sound == BriskNotifSound.silent ? 'silent' : (sound.assetName ?? 'silent');
      await _channel.invokeMethod<void>('showNotification', {
        'id': id,
        'title': title,
        'subtitle': accountLabel,
        'body': body,
        'soundName': soundName,
        'isCall': false,
        if (avatarBytes != null) 'avatarBytes': avatarBytes,
        'isLocked': isLocked,
        'isGroup': isGroup,
        if (senderName != null) 'senderName': senderName,
        if (roomId != null) 'roomId': roomId,
        if (accountUserId != null) 'accountUserId': accountUserId,
      });
    } on MissingPluginException {
      // Safe fallback when native notification handler is unavailable.
    } catch (_) {
      // Safe fallback in unit tests or unsupported environments.
    }
  }

  /// Posts a native notification for an incoming audio or video call.
  Future<void> showIncomingCallNotification({
    required String callId,
    required String peerName,
    required String accountLabel,
    required bool isVideo,
    Uint8List? avatarBytes,
    bool isLocked = false,
    bool isGroup = false,
    String? senderName,
    String? roomId,
    String? accountUserId,
  }) async {
    try {
      if (!(Platform.isMacOS || Platform.isAndroid || Platform.isWindows)) return;
      await _channel.invokeMethod<void>('showNotification', {
        'id': callId,
        'title': peerName,
        'subtitle': accountLabel,
        'body': isVideo ? 'Incoming video call' : 'Incoming audio call',
        'soundName': 'silent',
        'isCall': true,
        if (avatarBytes != null) 'avatarBytes': avatarBytes,
        'isLocked': isLocked,
        'isGroup': isGroup,
        if (senderName != null) 'senderName': senderName,
        if (roomId != null) 'roomId': roomId,
        if (accountUserId != null) 'accountUserId': accountUserId,
      });
    } on MissingPluginException {
      // Safe fallback when native notification handler is unavailable.
    } catch (_) {
      // Safe fallback in unit tests or unsupported environments.
    }
  }

  /// Cancels any active/ongoing native incoming call notifications.
  Future<void> cancelCallNotifications({String? callId}) async {
    try {
      if (!(Platform.isMacOS || Platform.isAndroid || Platform.isWindows)) return;
      await _channel.invokeMethod<void>('cancelNotification', {
        'isCall': true,
        if (callId != null && callId.isNotEmpty) 'id': callId,
      });
    } on MissingPluginException {
      // Safe fallback when native notification handler is unavailable.
    } catch (_) {
      // Safe fallback in unit tests or unsupported environments.
    }
  }
}

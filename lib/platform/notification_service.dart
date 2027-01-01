import 'dart:io';
import 'package:flutter/services.dart';

import '../services/background_notifications_service.dart';
import 'sound_service.dart';

/// Native macOS, Android, and Windows notification bridge backed by
/// `io.github.mirhajian.brisk/native`.
///
/// Uses `UNUserNotificationCenter` natively on macOS and native notifications on
/// Android and Windows so banners include the receiving account label without
/// extra Dart plugins. Deduplicates message alerts via [NotificationDeduplicator]
/// so foreground sync, secondary-account polling, and Android closed-app sync
/// never post duplicate notifications for the same event.
class NotificationService {
  static const _channel = MethodChannel('io.github.mirhajian.brisk/native');
  static final NotificationDeduplicator _sharedDeduplicator =
      NotificationDeduplicator();
  static bool _hideOnLockScreen = false;

  const NotificationService({NotificationDeduplicator? deduplicator})
      : _deduplicator = deduplicator;

  final NotificationDeduplicator? _deduplicator;

  NotificationDeduplicator get _effectiveDeduplicator =>
      _deduplicator ?? _sharedDeduplicator;

  /// Updates the lock-screen privacy preference forwarded to native notification
  /// builders (`VISIBILITY_PRIVATE` + public fallback on Android).
  void setHideOnLockScreen(bool value) {
    _hideOnLockScreen = value;
  }

  /// Returns `true` the first time [key] is seen within the deduplication window
  /// and marks it notified; returns `false` for duplicates.
  bool tryMarkNotified(String key) => _effectiveDeduplicator.shouldNotify(key);

  /// Records [key] as already notified without suppressing anything itself.
  void recordNotified(String key) => _effectiveDeduplicator.record(key);

  /// Normalizes a notification ID (stripping `bg-<account>-` prefix when
  /// present) so foreground and background alerts for the same Matrix event ID
  /// share a single deduplication key.
  static String normalizeDedupeKey({
    required String id,
    String? accountUserId,
  }) {
    final trimmedId = id.trim();
    if (trimmedId.isEmpty) return '';
    final uid = (accountUserId ?? '').trim();
    String eventPart = trimmedId;
    if (uid.isNotEmpty) {
      final bgPrefix = 'bg-$uid-';
      if (eventPart.startsWith(bgPrefix)) {
        eventPart = eventPart.substring(bgPrefix.length);
      }
      return '$uid:$eventPart';
    }
    return eventPart;
  }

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
    final dedupeKey =
        normalizeDedupeKey(id: id, accountUserId: accountUserId);
    if (dedupeKey.isNotEmpty &&
        !_effectiveDeduplicator.shouldNotify(dedupeKey)) {
      return;
    }
    try {
      if (!(Platform.isMacOS || Platform.isAndroid || Platform.isWindows)) return;
      final soundName =
          sound == BriskNotifSound.silent ? 'silent' : (sound.assetName ?? 'silent');
      await _channel.invokeMethod<void>('showNotification', {
        'id': id,
        'dedupeKey': dedupeKey,
        'title': title,
        'subtitle': accountLabel,
        'body': body,
        'soundName': soundName,
        'isCall': false,
        if (avatarBytes != null) 'avatarBytes': avatarBytes,
        'isLocked': isLocked,
        'hideOnLockScreen': _hideOnLockScreen,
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
        'hideOnLockScreen': _hideOnLockScreen,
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

import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bounded LRU + TTL deduplicator preventing duplicate notifications across
/// active Rust sync, secondary-account [BackgroundAccountWatcher], and the
/// Android closed-app [BriskSyncService].
class NotificationDeduplicator {
  NotificationDeduplicator({
    this.maxEntries = 300,
    this.ttl = const Duration(minutes: 10),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final int maxEntries;
  final Duration ttl;
  final DateTime Function() _clock;
  final LinkedHashMap<String, DateTime> _seen = LinkedHashMap<String, DateTime>();

  /// Returns `true` if [key] has not been notified recently and marks it seen.
  /// Returns `false` if [key] is a duplicate within [ttl].
  bool shouldNotify(String key) {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return true;
    final now = _clock();
    _evictExpired(now);
    final existing = _seen[trimmed];
    if (existing != null) {
      return false;
    }
    _seen[trimmed] = now;
    while (_seen.length > maxEntries) {
      _seen.remove(_seen.keys.first);
    }
    return true;
  }

  /// Records [key] as already notified without checking.
  void record(String key) {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return;
    final now = _clock();
    _seen.remove(trimmed);
    _seen[trimmed] = now;
    while (_seen.length > maxEntries) {
      _seen.remove(_seen.keys.first);
    }
  }

  void clear() => _seen.clear();

  int get length => _seen.length;

  void _evictExpired(DateTime now) {
    while (_seen.isNotEmpty) {
      final oldestKey = _seen.keys.first;
      final ts = _seen[oldestKey]!;
      if (now.difference(ts) > ttl) {
        _seen.remove(oldestKey);
      } else {
        break;
      }
    }
  }
}

/// Telemetry reported by Android's opt-in `BriskSyncService` (`remoteMessaging`
/// foreground service) so users and testers can inspect background data usage
/// and reconnect counts directly in Settings.
@immutable
class BackgroundSyncStats {
  const BackgroundSyncStats({
    this.active = false,
    this.syncCycles = 0,
    this.bytesReceived = 0,
    this.bytesSent = 0,
    this.notificationsPosted = 0,
    this.networkTransitions = 0,
    this.uptimeSeconds = 0,
  });

  static const BackgroundSyncStats empty = BackgroundSyncStats();

  final bool active;
  final int syncCycles;
  final int bytesReceived;
  final int bytesSent;
  final int notificationsPosted;
  final int networkTransitions;
  final int uptimeSeconds;

  int get totalBytes => bytesReceived + bytesSent;

  factory BackgroundSyncStats.fromMap(Map<Object?, Object?>? map) {
    if (map == null) return empty;
    int readInt(String key) {
      final v = map[key];
      if (v is int) return v;
      if (v is num) return v.toInt();
      return 0;
    }

    return BackgroundSyncStats(
      active: map['active'] == true,
      syncCycles: readInt('syncCycles'),
      bytesReceived: readInt('bytesReceived'),
      bytesSent: readInt('bytesSent'),
      notificationsPosted: readInt('notificationsPosted'),
      networkTransitions: readInt('networkTransitions'),
      uptimeSeconds: readInt('uptimeSeconds'),
    );
  }
}

/// Serializable per-account snapshot passed to Android's encrypted Keystore
/// store (`BriskBgCredentialsStore`) when closed-app sync is enabled.
@immutable
class BackgroundSyncAccountPayload {
  const BackgroundSyncAccountPayload({
    required this.userId,
    required this.homeserverUrl,
    required this.accessToken,
    this.displayName = '',
    this.mutedRoomIds = const {},
    this.muteAll = false,
  });

  final String userId;
  final String homeserverUrl;
  final String accessToken;
  final String displayName;
  final Set<String> mutedRoomIds;
  final bool muteAll;

  Map<String, Object?> toMap() => {
        'userId': userId,
        'homeserverUrl': homeserverUrl,
        'accessToken': accessToken,
        'displayName': displayName,
        'mutedRoomIds': mutedRoomIds.toList(),
        'muteAll': muteAll,
      };
}

/// Result of querying or toggling desktop launch-at-login (`SMAppService` on
/// macOS 13+, `HKCU\...\Run` on Windows).
@immutable
class LaunchAtLoginStatus {
  const LaunchAtLoginStatus({
    required this.enabled,
    required this.status,
    this.error,
  });

  final bool enabled;
  final String status;
  final String? error;

  bool get requiresApproval => status == 'requiresApproval';
  bool get isUnsupported => status == 'unsupported';

  factory LaunchAtLoginStatus.fromMap(Map<Object?, Object?>? map) {
    if (map == null) {
      return const LaunchAtLoginStatus(enabled: false, status: 'unsupported');
    }
    return LaunchAtLoginStatus(
      enabled: map['enabled'] == true,
      status: (map['status'] as String?) ?? 'unknown',
      error: map['error'] as String?,
    );
  }
}

/// Platform bridge for Phase 1 closed-app notifications:
/// - Android: opt-in `remoteMessaging` foreground service + Keystore config.
/// - macOS: menu bar `NSStatusItem`, close-to-menu-bar, real Quit, `SMAppService`.
/// - Windows: system tray `Shell_NotifyIconW`, close-to-tray, real Quit, `HKCU\Run`.
class BackgroundNotificationsService {
  BackgroundNotificationsService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('io.github.mirhajian.brisk/native');

  final MethodChannel _channel;

  Future<void> configureAndroidBackgroundSync({
    required bool enabled,
    required bool notificationsEnabled,
    required bool hideOnLockScreen,
    required bool isAppLocked,
    required List<BackgroundSyncAccountPayload> accounts,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('configureBackgroundSync', {
        'enabled': enabled,
        'notificationsEnabled': notificationsEnabled,
        'hideOnLockScreen': hideOnLockScreen,
        'isAppLocked': isAppLocked,
        'accounts': [for (final a in accounts) a.toMap()],
      });
    } on MissingPluginException {
      // Safe fallback in widget/unit tests.
    } catch (_) {}
  }

  Future<void> stopAndroidBackgroundSync() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('stopBackgroundSync');
    } on MissingPluginException {
    } catch (_) {}
  }

  Future<BackgroundSyncStats> getAndroidBackgroundSyncStats() async {
    if (kIsWeb || !Platform.isAndroid) return BackgroundSyncStats.empty;
    try {
      final raw = await _channel
          .invokeMethod<Map<Object?, Object?>>('getBackgroundSyncStats');
      return BackgroundSyncStats.fromMap(raw);
    } on MissingPluginException {
      return BackgroundSyncStats.empty;
    } catch (_) {
      return BackgroundSyncStats.empty;
    }
  }

  Future<void> recordAndroidNotifiedEvent(String key) async {
    if (kIsWeb || !Platform.isAndroid || key.trim().isEmpty) return;
    try {
      await _channel.invokeMethod<void>('recordNotifiedEvent', {'key': key});
    } on MissingPluginException {
    } catch (_) {}
  }

  Future<void> setCloseToTray(bool enabled) async {
    if (kIsWeb || !(Platform.isMacOS || Platform.isWindows)) return;
    try {
      await _channel.invokeMethod<void>('setCloseToTray', {'enabled': enabled});
    } on MissingPluginException {
    } catch (_) {}
  }

  Future<void> setTrayUnreadCount(int count) async {
    if (kIsWeb || !(Platform.isMacOS || Platform.isWindows)) return;
    try {
      await _channel
          .invokeMethod<void>('setTrayUnreadCount', {'count': count < 0 ? 0 : count});
    } on MissingPluginException {
    } catch (_) {}
  }

  Future<LaunchAtLoginStatus> getLaunchAtLogin() async {
    if (kIsWeb || !(Platform.isMacOS || Platform.isWindows)) {
      return const LaunchAtLoginStatus(enabled: false, status: 'unsupported');
    }
    try {
      final raw =
          await _channel.invokeMethod<Map<Object?, Object?>>('getLaunchAtLogin');
      return LaunchAtLoginStatus.fromMap(raw);
    } on MissingPluginException {
      return const LaunchAtLoginStatus(enabled: false, status: 'unsupported');
    } catch (_) {
      return const LaunchAtLoginStatus(enabled: false, status: 'unsupported');
    }
  }

  Future<LaunchAtLoginStatus> setLaunchAtLogin(bool enabled) async {
    if (kIsWeb || !(Platform.isMacOS || Platform.isWindows)) {
      return const LaunchAtLoginStatus(enabled: false, status: 'unsupported');
    }
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'setLaunchAtLogin',
        {'enabled': enabled},
      );
      return LaunchAtLoginStatus.fromMap(raw);
    } on MissingPluginException {
      return const LaunchAtLoginStatus(enabled: false, status: 'unsupported');
    } catch (_) {
      return const LaunchAtLoginStatus(enabled: false, status: 'unsupported');
    }
  }

  Future<void> quitDesktopApp() async {
    if (kIsWeb || !(Platform.isMacOS || Platform.isWindows)) return;
    try {
      await _channel.invokeMethod<void>('quitApp');
    } on MissingPluginException {
    } catch (_) {}
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

typedef SecureReadCallback = Future<String?> Function(String key);
typedef SecureWriteCallback = Future<void> Function(String key, String value);
typedef SecureDeleteCallback = Future<void> Function(String key);
typedef BiometricsCheckCallback = Future<bool> Function();
typedef BiometricsAuthCallback = Future<bool> Function(String reason);

/// Manages Brisk's App Passcode Lock (PIN / Password) and macOS Touch ID unlock.
///
/// The passcode is stored directly in the OS-encrypted Keychain via
/// `flutter_secure_storage` (no custom hashing or extra crypto dependencies).
class AppLockService extends ChangeNotifier {
  AppLockService({
    FlutterSecureStorage? storage,
    MethodChannel? channel,
    SecureReadCallback? read,
    SecureWriteCallback? write,
    SecureDeleteCallback? delete,
    BiometricsCheckCallback? canEvaluateBiometrics,
    BiometricsAuthCallback? authenticateBiometrics,
    DateTime Function()? now,
  })  : _readCallback = read,
        _writeCallback = write,
        _deleteCallback = delete,
        _canEvaluateBiometricsCallback = canEvaluateBiometrics,
        _authenticateBiometricsCallback = authenticateBiometrics,
        _now = now ?? DateTime.now,
        _channel = channel ?? _defaultChannel,
        _storage = storage ??
            ((read == null || write == null || delete == null)
                ? const FlutterSecureStorage(
                    mOptions: MacOsOptions(
                      accountName: 'io.github.mirhajian.brisk.keychain.v2',
                      accessibility: KeychainAccessibility.first_unlock,
                      usesDataProtectionKeychain: false,
                    ),
                  )
                : null);

  static const MethodChannel _defaultChannel =
      MethodChannel('io.github.mirhajian.brisk/native');

  static const String _kPasscodeKey = 'io.github.mirhajian.brisk.app_lock.passcode.v1';
  static const String _kUseTouchIdKey =
      'io.github.mirhajian.brisk.app_lock.use_touch_id.v1';
  static const String _kHideNotificationsKey =
      'io.github.mirhajian.brisk.app_lock.hide_notifications.v1';
  static const String _kAutoLockMinutesKey =
      'io.github.mirhajian.brisk.app_lock.auto_lock_minutes.v1';

  /// Supported auto-lock timeout options in minutes (`0` = manual/never).
  static const List<int> allowedAutoLockMinutes = [0, 1, 5, 15, 60];
  static const int defaultAutoLockMinutes = 5;

  final FlutterSecureStorage? _storage;
  final MethodChannel _channel;
  final SecureReadCallback? _readCallback;
  final SecureWriteCallback? _writeCallback;
  final SecureDeleteCallback? _deleteCallback;
  final BiometricsCheckCallback? _canEvaluateBiometricsCallback;
  final BiometricsAuthCallback? _authenticateBiometricsCallback;
  final DateTime Function() _now;

  bool _isEnabled = false;
  bool _isLocked = false;
  bool _useTouchId = false;
  bool _biometricsAvailable = false;
  bool _hideNotificationsWhenLocked = true;
  int _autoLockMinutes = defaultAutoLockMinutes;
  int _passcodeLength = 4;
  DateTime? _lastActivityAt;
  Timer? _autoLockTimer;
  bool _biometricPromptInFlight = false;
  bool _autoPromptedForCurrentLock = false;
  bool _disposed = false;

  /// Optional predicate that defers auto-lock while true (e.g. while an active
  /// call screen is visible). While deferred, neither [checkAutoLock] locks the
  /// app nor [recordActivity] resets the idle timestamp, so leaving the call
  /// screen after the timeout has elapsed locks immediately.
  bool Function()? shouldDeferAutoLock;

  /// Whether a passcode is currently configured.
  bool get isEnabled => _isEnabled;

  /// Whether the app UI should currently be hidden behind the lock screen.
  bool get isLocked => _isLocked;

  /// Whether Touch ID is enabled by the user as an unlock option.
  bool get useTouchId => _useTouchId;

  /// Whether the current device reports Touch ID / biometrics availability.
  bool get biometricsAvailable => _biometricsAvailable;

  /// Whether notification previews should be hidden while locked.
  bool get hideNotificationsWhenLocked => _hideNotificationsWhenLocked;

  /// Idle duration before automatically locking (`0` = manual/never).
  int get autoLockMinutes => _autoLockMinutes;

  /// Character length of the currently configured passcode (defaults to 4).
  int get passcodeLength => _passcodeLength;

  /// Whether a native biometric prompt is currently in flight.
  bool get isBiometricPromptInFlight => _biometricPromptInFlight;

  /// Whether an automatic biometric prompt has already fired during the
  /// current lock cycle (reset only on unlock or a new lock cycle).
  bool get hasAutoPromptedForCurrentLock => _autoPromptedForCurrentLock;

  /// Returns whether [value] is a valid 4- to 6-digit numeric PIN.
  static bool isValidPin(String value) => RegExp(r'^\d{4,6}$').hasMatch(value);

  /// Loads persisted lock settings from Keychain and checks Touch ID availability.
  Future<void> initialize() async {
    final storedPasscode = await _read(_kPasscodeKey);
    final rawTouchId = await _read(_kUseTouchIdKey);
    final rawHideNotif = await _read(_kHideNotificationsKey);
    final rawAutoLock = await _read(_kAutoLockMinutesKey);

    _isEnabled = storedPasscode != null && storedPasscode.isNotEmpty;
    _passcodeLength = (storedPasscode != null && storedPasscode.isNotEmpty)
        ? storedPasscode.length
        : 4;
    _useTouchId = rawTouchId == 'true';
    _hideNotificationsWhenLocked =
        rawHideNotif == null ? true : rawHideNotif == 'true';

    final parsedMinutes = int.tryParse(rawAutoLock ?? '');
    _autoLockMinutes = (parsedMinutes != null &&
            allowedAutoLockMinutes.contains(parsedMinutes))
        ? parsedMinutes
        : defaultAutoLockMinutes;

    _biometricsAvailable = await _checkBiometricsAvailable();
    _isLocked = _isEnabled;
    _autoPromptedForCurrentLock = false;
    _lastActivityAt = _now();
    _scheduleAutoLockTimer();
    _safeNotify();
  }

  /// Enables (or replaces) the passcode stored in Keychain.
  Future<void> setPasscode(String passcode) async {
    if (passcode.isEmpty) {
      throw ArgumentError.value(passcode, 'passcode', 'Must not be empty');
    }
    await _write(_kPasscodeKey, passcode);
    _passcodeLength = passcode.length;
    _isEnabled = true;
    _isLocked = false;
    _autoPromptedForCurrentLock = false;
    _lastActivityAt = _now();
    _scheduleAutoLockTimer();
    _safeNotify();
  }

  /// Removes the passcode from Keychain, disabling and unlocking the app.
  Future<void> removePasscode() async {
    await _delete(_kPasscodeKey);
    _passcodeLength = 4;
    _isEnabled = false;
    _isLocked = false;
    _autoPromptedForCurrentLock = false;
    _lastActivityAt = null;
    _cancelAutoLockTimer();
    _safeNotify();
  }

  /// Verifies [attempt] against the Keychain-stored passcode without unlocking.
  Future<bool> verifyPasscode(String attempt) async {
    if (!_isEnabled || attempt.isEmpty) return false;
    final stored = await _read(_kPasscodeKey);
    if (stored == null || stored.isEmpty) return false;
    return _constantTimeEquals(stored, attempt);
  }

  /// Unlocks the app if [attempt] matches the stored passcode.
  Future<bool> unlockWithPasscode(String attempt) async {
    final valid = await verifyPasscode(attempt);
    if (!valid) return false;
    _isLocked = false;
    _autoPromptedForCurrentLock = false;
    _lastActivityAt = _now();
    _scheduleAutoLockTimer();
    _safeNotify();
    return true;
  }

  /// Prompts Touch ID / biometrics via `io.github.mirhajian.brisk/native` and unlocks on
  /// success.
  ///
  /// Enforces an in-flight guard so overlapping requests cannot stack prompts,
  /// and when [isAutoPrompt] is `true`, fires at most once per lock cycle until
  /// unlocked or explicitly triggered by the user.
  Future<bool> unlockWithTouchId({
    String reason = 'Unlock Brisk',
    bool isAutoPrompt = false,
  }) async {
    if (!_isEnabled || !_useTouchId || !_biometricsAvailable || !_isLocked) {
      return false;
    }
    if (_biometricPromptInFlight) return false;
    if (isAutoPrompt && _autoPromptedForCurrentLock) return false;

    _biometricPromptInFlight = true;
    _autoPromptedForCurrentLock = true;
    bool ok = false;
    try {
      final authCallback = _authenticateBiometricsCallback;
      if (authCallback != null) {
        ok = await authCallback(reason);
      } else {
        ok = await _channel.invokeMethod<bool>(
              'authenticateBiometrics',
              {'reason': reason},
            ) ??
            false;
      }
    } catch (_) {
      ok = false;
    } finally {
      _biometricPromptInFlight = false;
    }
    if (!ok) return false;
    _isLocked = false;
    _autoPromptedForCurrentLock = false;
    _lastActivityAt = _now();
    _scheduleAutoLockTimer();
    _safeNotify();
    return true;
  }

  /// Immediately locks the app silently if a passcode is enabled.
  /// Never prompts biometrics directly from the lock transition.
  void lockNow() {
    _cancelAutoLockTimer();
    if (!_isEnabled || _isLocked) return;
    _isLocked = true;
    _autoPromptedForCurrentLock = false;
    _safeNotify();
  }

  /// Records user activity to reset the auto-lock idle timer.
  ///
  /// Ignored while locked or while [shouldDeferAutoLock] is active (e.g. on an
  /// active call screen) so call interactions cannot extend the chat lock
  /// timeout.
  void recordActivity() {
    if (_isLocked) return;
    if (shouldDeferAutoLock?.call() == true) return;
    _lastActivityAt = _now();
    _scheduleAutoLockTimer();
  }

  /// Locks the app silently if idle time has reached [autoLockMinutes].
  ///
  /// When [shouldDeferAutoLock] returns `true`, locking is deferred without
  /// resetting [_lastActivityAt]; call [checkAutoLock] again once deferral ends
  /// to lock immediately if the timeout has already elapsed.
  void checkAutoLock() {
    if (!_isEnabled || _isLocked || _autoLockMinutes <= 0) {
      _cancelAutoLockTimer();
      return;
    }
    if (shouldDeferAutoLock?.call() == true) {
      _cancelAutoLockTimer();
      return;
    }
    final last = _lastActivityAt;
    if (last == null) {
      _lastActivityAt = _now();
      _scheduleAutoLockTimer();
      return;
    }
    if (_now().difference(last) >= Duration(minutes: _autoLockMinutes)) {
      lockNow();
    } else {
      _scheduleAutoLockTimer();
    }
  }

  /// Enables or disables Touch ID unlocking.
  Future<void> setUseTouchId(bool value) async {
    _useTouchId = value;
    await _write(_kUseTouchIdKey, value ? 'true' : 'false');
    _safeNotify();
  }

  /// Sets whether notification content should be hidden while locked.
  Future<void> setHideNotificationsWhenLocked(bool value) async {
    _hideNotificationsWhenLocked = value;
    await _write(_kHideNotificationsKey, value ? 'true' : 'false');
    _safeNotify();
  }

  /// Sets the auto-lock idle timeout in minutes (`0`, `1`, `5`, `15`, or `60`).
  Future<void> setAutoLockMinutes(int minutes) async {
    if (!allowedAutoLockMinutes.contains(minutes)) {
      throw ArgumentError.value(
        minutes,
        'minutes',
        'Must be one of $allowedAutoLockMinutes',
      );
    }
    _autoLockMinutes = minutes;
    _lastActivityAt ??= _now();
    await _write(_kAutoLockMinutesKey, minutes.toString());
    if (minutes == 0) {
      _cancelAutoLockTimer();
    } else {
      _scheduleAutoLockTimer();
    }
    _safeNotify();
  }

  void _cancelAutoLockTimer() {
    _autoLockTimer?.cancel();
    _autoLockTimer = null;
  }

  void _scheduleAutoLockTimer() {
    _cancelAutoLockTimer();
    if (_disposed || !_isEnabled || _isLocked || _autoLockMinutes <= 0) {
      return;
    }
    final last = _lastActivityAt ?? _now();
    _lastActivityAt = last;
    final timeout = Duration(minutes: _autoLockMinutes);
    final elapsed = _now().difference(last);
    final remaining = elapsed.isNegative ? timeout : timeout - elapsed;
    final delay = remaining.isNegative ? Duration.zero : remaining;
    _autoLockTimer = Timer(delay, checkAutoLock);
  }

  Future<bool> _checkBiometricsAvailable() async {
    try {
      final callback = _canEvaluateBiometricsCallback;
      if (callback != null) return await callback();
      return await _channel.invokeMethod<bool>('canEvaluateBiometrics') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<String?> _read(String key) {
    final cb = _readCallback;
    if (cb != null) return cb(key);
    return _storage!.read(key: key);
  }

  Future<void> _write(String key, String value) {
    final cb = _writeCallback;
    if (cb != null) return cb(key, value);
    return _storage!.write(key: key, value: value);
  }

  Future<void> _delete(String key) {
    final cb = _deleteCallback;
    if (cb != null) return cb(key);
    return _storage!.delete(key: key);
  }

  static bool _constantTimeEquals(String a, String b) {
    final bytesA = utf8.encode(a);
    final bytesB = utf8.encode(b);
    final maxLen = max(bytesA.length, bytesB.length);
    var diff = bytesA.length ^ bytesB.length;
    for (var i = 0; i < maxLen; i++) {
      final byteA = i < bytesA.length ? bytesA[i] : 0;
      final byteB = i < bytesB.length ? bytesB[i] : 0;
      diff |= byteA ^ byteB;
    }
    return diff == 0;
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelAutoLockTimer();
    super.dispose();
  }
}

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Platform bridge for call display power management (wakelock + proximity).
abstract class CallDevicePowerBridge {
  Future<void> setKeepScreenAwake(bool enabled);
  Future<void> setProximityScreenOff(bool enabled);
}

/// Default MethodChannel implementation backed by `io.github.mirhajian.brisk/native`.
class MethodChannelCallDevicePowerBridge implements CallDevicePowerBridge {
  const MethodChannelCallDevicePowerBridge();

  static const MethodChannel _channel = MethodChannel('io.github.mirhajian.brisk/native');

  static bool get _supported =>
      !kIsWeb && (Platform.isAndroid || Platform.isMacOS || Platform.isWindows);

  @override
  Future<void> setKeepScreenAwake(bool enabled) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>(
        'setKeepScreenAwake',
        {'enabled': enabled},
      );
    } on MissingPluginException {
      // Safe fallback when running in tests or unsupported runners.
    } catch (_) {
      // Ignore transient platform channel failures.
    }
  }

  @override
  Future<void> setProximityScreenOff(bool enabled) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>(
        'setProximityScreenOff',
        {'enabled': enabled},
      );
    } on MissingPluginException {
      // Safe fallback when running in tests or unsupported runners.
    } catch (_) {
      // Ignore transient platform channel failures.
    }
  }
}

@immutable
class CallDevicePowerDecision {
  const CallDevicePowerDecision({
    required this.keepScreenAwake,
    required this.proximityScreenOff,
  });

  final bool keepScreenAwake;
  final bool proximityScreenOff;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CallDevicePowerDecision &&
          other.keepScreenAwake == keepScreenAwake &&
          other.proximityScreenOff == proximityScreenOff;

  @override
  int get hashCode => Object.hash(keepScreenAwake, proximityScreenOff);

  @override
  String toString() =>
      'CallDevicePowerDecision(keepScreenAwake: $keepScreenAwake, '
      'proximityScreenOff: $proximityScreenOff)';
}

/// Coordinates native screen wakelock and Android earpiece proximity sensor
/// during calls without introducing extra third-party packages.
class CallDevicePowerService {
  CallDevicePowerService({
    CallDevicePowerBridge? bridge,
    this.isAndroidOverride,
  }) : _bridge = bridge ?? const MethodChannelCallDevicePowerBridge();

  final CallDevicePowerBridge _bridge;
  final bool? isAndroidOverride;

  bool _keepScreenAwake = false;
  bool _proximityScreenOff = false;

  bool get keepScreenAwake => _keepScreenAwake;
  bool get proximityScreenOff => _proximityScreenOff;

  bool get _isAndroid => isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);

  static const List<String> _nonEarpieceTokens = [
    'speaker',
    'bluetooth',
    'headset',
    'headphone',
    'wired',
    'usb',
    'a2dp',
    'sco',
    'hearing',
    'hdmi',
    'airplay',
    'aux',
    'car',
  ];

  static const List<String> _externalHeadsetTokens = [
    'bluetooth',
    'headset',
    'headphone',
    'wired',
    'usb',
    'a2dp',
    'sco',
    'hearing',
  ];

  static const List<String> _earpieceTokens = [
    'earpiece',
    'receiver',
    'handset',
    'phone',
  ];

  static bool _matchesAny(String text, List<String> tokens) {
    if (text.isEmpty) return false;
    final lower = text.toLowerCase();
    for (final token in tokens) {
      if (lower.contains(token)) return true;
    }
    return false;
  }

  /// Determines whether an active Android voice call is currently routed to the
  /// phone earpiece (as opposed to speakerphone, Bluetooth, or wired headset).
  static bool isEarpieceAudioOutput({
    required String? selectedAudioOutputId,
    required List<MediaDeviceInfo> audioOutputDevices,
    required bool isAndroid,
    bool speakerphoneOn = false,
  }) {
    if (!isAndroid || speakerphoneOn) return false;

    final rawId = selectedAudioOutputId?.trim() ?? '';
    if (rawId.isNotEmpty && rawId.toLowerCase() != 'default') {
      String matchedLabel = '';
      for (final d in audioOutputDevices) {
        if (d.deviceId == rawId) {
          matchedLabel = d.label;
          break;
        }
      }
      final combined = '$rawId $matchedLabel';
      if (_matchesAny(combined, _nonEarpieceTokens)) {
        return false;
      }
      if (_matchesAny(combined, _earpieceTokens)) {
        return true;
      }
      return false;
    }

    // Default Android voice route uses a connected headset/Bluetooth device
    // when available; otherwise it routes to the built-in earpiece.
    for (final d in audioOutputDevices) {
      final combined = '${d.deviceId} ${d.label}';
      if (_matchesAny(combined, _externalHeadsetTokens)) {
        return false;
      }
    }
    return true;
  }

  /// Pure policy calculation for call display wakelock and proximity sensor.
  static CallDevicePowerDecision resolvePolicy({
    required bool isInCall,
    required bool isVideo,
    required bool screenSharing,
    required bool remoteIsScreenSharing,
    required bool isAndroid,
    required bool isUsingEarpiece,
  }) {
    if (!isInCall) {
      return const CallDevicePowerDecision(
        keepScreenAwake: false,
        proximityScreenOff: false,
      );
    }

    final keepAwake = isVideo || screenSharing || remoteIsScreenSharing;
    if (keepAwake) {
      return const CallDevicePowerDecision(
        keepScreenAwake: true,
        proximityScreenOff: false,
      );
    }

    return CallDevicePowerDecision(
      keepScreenAwake: false,
      proximityScreenOff: isAndroid && isUsingEarpiece,
    );
  }

  /// Synchronizes native power states with current call state.
  ///
  /// Only emits platform channel calls when a state actually changes.
  Future<void> syncForCall({
    required bool isInCall,
    required bool isVideo,
    required bool screenSharing,
    required bool remoteIsScreenSharing,
    bool speakerphoneOn = false,
    String? selectedAudioOutputId,
    List<MediaDeviceInfo> audioOutputDevices = const [],
    bool? isUsingEarpieceOverride,
  }) async {
    final isAndroid = _isAndroid;
    final usingEarpiece = isUsingEarpieceOverride ??
        isEarpieceAudioOutput(
          selectedAudioOutputId: selectedAudioOutputId,
          audioOutputDevices: audioOutputDevices,
          isAndroid: isAndroid,
          speakerphoneOn: speakerphoneOn,
        );

    final decision = resolvePolicy(
      isInCall: isInCall,
      isVideo: isVideo,
      screenSharing: screenSharing,
      remoteIsScreenSharing: remoteIsScreenSharing,
      isAndroid: isAndroid,
      isUsingEarpiece: usingEarpiece,
    );

    await _apply(decision);
  }

  Future<void> _apply(CallDevicePowerDecision decision) async {
    final futures = <Future<void>>[];

    if (_keepScreenAwake != decision.keepScreenAwake) {
      _keepScreenAwake = decision.keepScreenAwake;
      futures.add(_bridge.setKeepScreenAwake(decision.keepScreenAwake));
    }

    if (_proximityScreenOff != decision.proximityScreenOff) {
      _proximityScreenOff = decision.proximityScreenOff;
      futures.add(_bridge.setProximityScreenOff(decision.proximityScreenOff));
    }

    if (futures.isNotEmpty) {
      await Future.wait(futures);
    }
  }

  /// Releases both keep-screen-awake and proximity screen-off locks.
  Future<void> releaseAll({bool force = false}) async {
    final futures = <Future<void>>[];

    if (_keepScreenAwake || force) {
      _keepScreenAwake = false;
      futures.add(_bridge.setKeepScreenAwake(false));
    }

    if (_proximityScreenOff || force) {
      _proximityScreenOff = false;
      futures.add(_bridge.setProximityScreenOff(false));
    }

    if (futures.isNotEmpty) {
      await Future.wait(futures);
    }
  }
}

import 'dart:io';
import 'package:flutter/services.dart';

/// Original synthesized notification sounds bundled in `assets/sounds/`.
enum BriskNotifSound {
  chime,
  drop,
  marimba,
  glass,
  pulse,
  pebble,
  silent;

  String get label {
    switch (this) {
      case BriskNotifSound.chime:
        return 'Chime';
      case BriskNotifSound.drop:
        return 'Drop';
      case BriskNotifSound.marimba:
        return 'Marimba';
      case BriskNotifSound.glass:
        return 'Glass';
      case BriskNotifSound.pulse:
        return 'Pulse';
      case BriskNotifSound.pebble:
        return 'Pebble';
      case BriskNotifSound.silent:
        return 'Silent';
    }
  }

  /// Asset filename (without `.wav`), or `null` when muted.
  String? get assetName {
    switch (this) {
      case BriskNotifSound.chime:
        return 'notif_chime';
      case BriskNotifSound.drop:
        return 'notif_drop';
      case BriskNotifSound.marimba:
        return 'notif_marimba';
      case BriskNotifSound.glass:
        return 'notif_glass';
      case BriskNotifSound.pulse:
        return 'notif_pulse';
      case BriskNotifSound.pebble:
        return 'notif_pebble';
      case BriskNotifSound.silent:
        return null;
    }
  }
}

/// Original synthesized incoming-call ringtones bundled in `assets/sounds/`.
enum BriskRingtone {
  warmMarimba,
  softHarp,
  calmPad;

  String get label {
    switch (this) {
      case BriskRingtone.warmMarimba:
        return 'Warm Marimba';
      case BriskRingtone.softHarp:
        return 'Soft Harp';
      case BriskRingtone.calmPad:
        return 'Calm Pad';
    }
  }

  /// Asset filename (without `.wav`).
  String get assetName {
    switch (this) {
      case BriskRingtone.warmMarimba:
        return 'ringtone_warm_marimba';
      case BriskRingtone.softHarp:
        return 'ringtone_soft_harp';
      case BriskRingtone.calmPad:
        return 'ringtone_calm_pad';
    }
  }
}

/// Native audio playback bridge backed by `io.github.mirhajian.brisk/native` on macOS,
/// Android, and Windows.
///
/// Plays crisp bundled PCM WAV notification chimes and looping incoming/outgoing
/// call audio natively (`NSSound` on macOS, platform audio on Android/Windows)
/// without pulling in third-party audio dependencies.
class SoundService {
  static const _channel = MethodChannel('io.github.mirhajian.brisk/native');
  static const _ringbackAsset = 'ringback_gentle';

  const SoundService();

  /// Plays a one-shot notification chime. No-ops for [BriskNotifSound.silent].
  Future<void> playNotification(BriskNotifSound sound) async {
    final asset = sound.assetName;
    if (asset == null) return;
    try {
      if (!(Platform.isMacOS || Platform.isAndroid || Platform.isWindows)) return;
      await _channel.invokeMethod<void>('playSound', {
        'assetName': asset,
        'loop': false,
      });
    } on MissingPluginException {
      // Safe fallback when native sound handler is unavailable.
    } catch (_) {
      // Safe fallback in unit tests or unsupported environments.
    }
  }

  /// Starts looping the selected incoming call ringtone.
  Future<void> startRingtone(BriskRingtone tone) async {
    try {
      if (!(Platform.isMacOS || Platform.isAndroid || Platform.isWindows)) return;
      await _channel.invokeMethod<void>('playSound', {
        'assetName': tone.assetName,
        'loop': true,
      });
    } on MissingPluginException {
      // Safe fallback when native sound handler is unavailable.
    } catch (_) {
      // Safe fallback in unit tests or unsupported environments.
    }
  }

  /// Starts looping the gentle outgoing call ringback tone.
  Future<void> startRingback() async {
    try {
      if (!(Platform.isMacOS || Platform.isAndroid || Platform.isWindows)) return;
      await _channel.invokeMethod<void>('playSound', {
        'assetName': _ringbackAsset,
        'loop': true,
      });
    } on MissingPluginException {
      // Safe fallback when native sound handler is unavailable.
    } catch (_) {
      // Safe fallback in unit tests or unsupported environments.
    }
  }

  /// Stops any active looping ringtone or ringback audio.
  Future<void> stopCallAudio() async {
    try {
      if (!(Platform.isMacOS || Platform.isAndroid || Platform.isWindows)) return;
      await _channel.invokeMethod<void>('stopSound');
    } on MissingPluginException {
      // Safe fallback when native sound handler is unavailable.
    } catch (_) {
      // Safe fallback in unit tests or unsupported environments.
    }
  }
}

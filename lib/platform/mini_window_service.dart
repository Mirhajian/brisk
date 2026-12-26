import 'dart:io';
import 'package:flutter/services.dart';

enum MiniWindowAction { toggleMute, toggleCamera, hangUp, returnToApp, toggleAlwaysOnTop }

/// Platform-agnostic interface for the floating mini call window.
/// macOS uses a single-engine native Swift `NSPanel` (`canJoinAllSpaces`,
/// `fullScreenAuxiliary`, corner snapping, remembered position, zero extra
/// Flutter engine overhead). Android uses native system PiP plus a foreground
/// call service over the same `io.github.mirhajian.brisk/mini_panel` channel. Windows
/// uses the same channel when provided by the native runner.
abstract class MiniWindowService {
  void setActionHandler(void Function(MiniWindowAction action) handler);
  Future<void> showMiniWindow({
    required String title,
    required String subtitle,
    required bool micMuted,
    required bool cameraOn,
    required bool alwaysOnTop,
  });
  Future<void> updateMiniState({
    required String title,
    required String subtitle,
    required bool micMuted,
    required bool cameraOn,
    required bool alwaysOnTop,
  });
  Future<void> hideMiniWindow();
  Future<void> setAlwaysOnTop(bool enabled);
}

class MethodChannelMiniWindowService implements MiniWindowService {
  static const _channel = MethodChannel('io.github.mirhajian.brisk/mini_panel');
  void Function(MiniWindowAction action)? _handler;

  MethodChannelMiniWindowService() {
    if (Platform.isMacOS || Platform.isAndroid || Platform.isWindows) {
      _channel.setMethodCallHandler(_onNativeCall);
    }
  }

  static bool get _supported =>
      Platform.isMacOS || Platform.isAndroid || Platform.isWindows;

  @override
  void setActionHandler(void Function(MiniWindowAction action) handler) {
    _handler = handler;
  }

  Future<void> _onNativeCall(MethodCall call) async {
    if (call.method != 'onAction') return;
    final args = call.arguments as Map?;
    final name = args?['action'] as String?;
    switch (name) {
      case 'mute':
        _handler?.call(MiniWindowAction.toggleMute);
      case 'camera':
        _handler?.call(MiniWindowAction.toggleCamera);
      case 'hangup':
        _handler?.call(MiniWindowAction.hangUp);
      case 'return':
        _handler?.call(MiniWindowAction.returnToApp);
      case 'pin':
        _handler?.call(MiniWindowAction.toggleAlwaysOnTop);
    }
  }

  @override
  Future<void> showMiniWindow({
    required String title,
    required String subtitle,
    required bool micMuted,
    required bool cameraOn,
    required bool alwaysOnTop,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('showMini', {
        'title': title,
        'subtitle': subtitle,
        'micMuted': micMuted,
        'cameraOn': cameraOn,
        'alwaysOnTop': alwaysOnTop,
      });
    } on MissingPluginException {
      // Safe fallback when native mini window handler is unavailable.
    }
  }

  @override
  Future<void> updateMiniState({
    required String title,
    required String subtitle,
    required bool micMuted,
    required bool cameraOn,
    required bool alwaysOnTop,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('updateMini', {
        'title': title,
        'subtitle': subtitle,
        'micMuted': micMuted,
        'cameraOn': cameraOn,
        'alwaysOnTop': alwaysOnTop,
      });
    } on MissingPluginException {
      // Safe fallback when native mini window handler is unavailable.
    }
  }

  @override
  Future<void> hideMiniWindow() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('hideMini');
    } on MissingPluginException {
      // Safe fallback when native mini window handler is unavailable.
    }
  }

  @override
  Future<void> setAlwaysOnTop(bool enabled) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('setAlwaysOnTop', {'enabled': enabled});
    } on MissingPluginException {
      // Safe fallback when native mini window handler is unavailable.
    }
  }
}

class NoopMiniWindowService implements MiniWindowService {
  @override
  Future<void> hideMiniWindow() async {}

  @override
  void setActionHandler(void Function(MiniWindowAction action) handler) {}

  @override
  Future<void> setAlwaysOnTop(bool enabled) async {}

  @override
  Future<void> showMiniWindow({
    required String title,
    required String subtitle,
    required bool micMuted,
    required bool cameraOn,
    required bool alwaysOnTop,
  }) async {}

  @override
  Future<void> updateMiniState({
    required String title,
    required String subtitle,
    required bool micMuted,
    required bool cameraOn,
    required bool alwaysOnTop,
  }) async {}
}

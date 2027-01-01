import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Target runtime platform for WebRTC media constraints and audio session setup.
enum CallAudioPlatform {
  windows,
  macos,
  ios,
  android,
  linux,
  other;

  static CallAudioPlatform detect() {
    if (kIsWeb) return CallAudioPlatform.other;
    if (Platform.isWindows) return CallAudioPlatform.windows;
    if (Platform.isMacOS) return CallAudioPlatform.macos;
    if (Platform.isIOS) return CallAudioPlatform.ios;
    if (Platform.isAndroid) return CallAudioPlatform.android;
    if (Platform.isLinux) return CallAudioPlatform.linux;
    return CallAudioPlatform.other;
  }
}

/// Platform-aware WebRTC audio/video constraints, Opus SDP tuning, audio
/// bitrate targets, and native audio session configuration.
class CallAudioConfig {
  CallAudioConfig._();

  /// Target Opus bitrate for voice-only calls (48 kbps).
  static const int voiceMaxBitrateBps = 48000;

  /// Target Opus bitrate for video calls (64 kbps).
  static const int videoCallAudioMaxBitrateBps = 64000;

  static int targetAudioBitrateBps({required bool isVideo}) =>
      isVideo ? videoCallAudioMaxBitrateBps : voiceMaxBitrateBps;

  static bool _isConcreteDeviceId(String? deviceId) {
    if (deviceId == null) return false;
    final trimmed = deviceId.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    return lower != 'default' && lower != 'communications' && lower != 'system_default';
  }

  /// Builds explicit platform-aware `getUserMedia` audio constraints.
  ///
  /// - Enables AEC, NS, AGC, and high-pass filtering using both standard W3C
  ///   keys and Chromium/libwebrtc `goog*` keys (critical on Windows where
  ///   `flutter_webrtc` 1.8.0 defaults `highpass_filter` to `false`).
  /// - Targets 48 kHz mono capture matching Opus voice encoding.
  /// - Uses `optional: [{'sourceId': id}]` for audio input on Windows (per
  ///   `flutter_webrtc` `GetUserAudio`), `deviceId` for Windows audio output
  ///   (`SetPlayoutDevice`), and flat String `deviceId` on macOS/iOS/Android.
  ///   Never emits `{'exact': id}` on Windows or Darwin.
  static Map<String, dynamic> buildAudioConstraints({
    String? deviceId,
    String? outputDeviceId,
    CallAudioPlatform? platform,
    bool includeSampleFormat = true,
  }) {
    final target = platform ?? CallAudioPlatform.detect();
    final constraints = <String, dynamic>{
      'echoCancellation': true,
      'noiseSuppression': true,
      'autoGainControl': true,
      'highpassFilter': true,
      'googEchoCancellation': true,
      'googNoiseSuppression': true,
      'googAutoGainControl': true,
      'googHighpassFilter': true,
      'googTypingNoiseDetection': true,
      if (includeSampleFormat) 'sampleRate': 48000,
      if (includeSampleFormat) 'channelCount': 1,
    };

    if (_isConcreteDeviceId(deviceId)) {
      final id = deviceId!.trim();
      if (target == CallAudioPlatform.windows) {
        constraints['optional'] = <Map<String, dynamic>>[
          {'sourceId': id},
        ];
      } else {
        constraints['deviceId'] = id;
      }
    }

    if (target == CallAudioPlatform.windows && _isConcreteDeviceId(outputDeviceId)) {
      constraints['deviceId'] = outputDeviceId!.trim();
    }

    return constraints;
  }

  /// Builds platform-aware `getUserMedia` video constraints.
  ///
  /// Only macOS uses `mandatory` string keys (matching `flutter_webrtc`'s
  /// Darwin desktop parser). Android, iOS, Windows, and Linux use standard
  /// W3C `ideal` constraints so mobile devices do not hit the macOS-only
  /// `mandatory` branch.
  static Map<String, dynamic> buildVideoConstraints({
    String? deviceId,
    CallAudioPlatform? platform,
  }) {
    final target = platform ?? CallAudioPlatform.detect();
    final hasDevice = _isConcreteDeviceId(deviceId);
    final id = hasDevice ? deviceId!.trim() : null;

    if (target == CallAudioPlatform.macos) {
      return <String, dynamic>{
        'deviceId': ?id,
        'mandatory': <String, dynamic>{
          'minWidth': '1280',
          'minHeight': '720',
          'minFrameRate': '30',
        },
        'optional': <dynamic>[],
      };
    }

    if (target == CallAudioPlatform.android || target == CallAudioPlatform.ios) {
      return <String, dynamic>{
        'width': {'ideal': 1280},
        'height': {'ideal': 720},
        'frameRate': {'ideal': 30},
        if (id != null) 'deviceId': id else 'facingMode': 'user',
      };
    }

    if (target == CallAudioPlatform.windows || target == CallAudioPlatform.linux) {
      return <String, dynamic>{
        'width': {'ideal': 1280},
        'height': {'ideal': 720},
        'frameRate': {'ideal': 30},
        if (id != null)
          'optional': <Map<String, dynamic>>[
            <String, dynamic>{'sourceId': id},
          ],
      };
    }

    return <String, dynamic>{
      'width': {'ideal': 1280},
      'height': {'ideal': 720},
      'frameRate': {'ideal': 30},
      'deviceId': ?id,
    };
  }

  /// Builds complete `{audio, video}` constraints for `getUserMedia`.
  static Map<String, dynamic> buildMediaConstraints({
    required bool video,
    String? audioDeviceId,
    String? audioOutputDeviceId,
    String? videoDeviceId,
    CallAudioPlatform? platform,
    bool includeSampleFormat = true,
  }) =>
      <String, dynamic>{
        'audio': buildAudioConstraints(
          deviceId: audioDeviceId,
          outputDeviceId: audioOutputDeviceId,
          platform: platform,
          includeSampleFormat: includeSampleFormat,
        ),
        'video': video
            ? buildVideoConstraints(
                deviceId: videoDeviceId,
                platform: platform,
              )
            : false,
      };

  /// Orders video sender codecs for cross-platform reliability (macOS ↔ Windows/Android).
  ///
  /// Prioritizes Constrained Baseline H.264 (`profile-level-id=42e0...` / `4200...`)
  /// so macOS gets VideoToolbox hardware acceleration while Windows libwebrtc
  /// (OpenH264) decodes reliably without B-frame/CABAC High-Profile stalls.
  /// VP8/VP9/AV1 come immediately after Constrained Baseline, ahead of High/Main
  /// H.264 profiles (`640c...`, `4d00...`).
  static List<RTCRtpCodecCapability> orderVideoCodecPreferences(
    List<RTCRtpCodecCapability> allCodecs,
  ) {
    if (allCodecs.isEmpty) return const [];
    final constrainedBaselineH264 = <RTCRtpCodecCapability>[];
    final vpAndAv1 = <RTCRtpCodecCapability>[];
    final otherH264 = <RTCRtpCodecCapability>[];
    final auxiliary = <RTCRtpCodecCapability>[];

    for (final c in allCodecs) {
      final mime = c.mimeType.toLowerCase();
      if (mime == 'video/h264') {
        final fmtp = (c.sdpFmtpLine ?? '').toLowerCase();
        final isConstrainedBaseline = fmtp.contains('profile-level-id=42e0') ||
            fmtp.contains('profile-level-id=4200');
        if (isConstrainedBaseline) {
          constrainedBaselineH264.add(c);
        } else {
          otherH264.add(c);
        }
      } else if (mime == 'video/vp8' ||
          mime == 'video/vp9' ||
          mime == 'video/av1') {
        vpAndAv1.add(c);
      } else {
        auxiliary.add(c);
      }
    }

    return <RTCRtpCodecCapability>[
      ...constrainedBaselineH264,
      ...vpAndAv1,
      ...otherH264,
      ...auxiliary,
    ];
  }

  /// Tunes an SDP offer or answer to prioritize Opus and set explicit voice
  /// quality parameters:
  /// - `minptime=10` (low framing latency)
  /// - `useinbandfec=1` (in-band forward error correction for packet loss)
  /// - `maxaveragebitrate=48000` (voice) / `64000` (video)
  /// - `stereo=0;sprop-stereo=0` (mono speech efficiency)
  /// - `usedtx=0` (avoids clipping soft consonants and unnatural silence pumping
  ///   over cellular/Wi-Fi; trades modest idle bandwidth for speech continuity)
  static String tuneAudioSdp(
    String sdp, {
    required bool isVideo,
    int? maxAverageBitrate,
  }) {
    if (sdp.isEmpty) return sdp;
    final lineEnding = sdp.contains('\r\n') ? '\r\n' : '\n';
    final hasTrailingNewline = sdp.endsWith(lineEnding);
    final lines = sdp.split(RegExp(r'\r?\n'));
    if (hasTrailingNewline && lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }

    final audioStart = lines.indexWhere((l) => l.startsWith('m=audio '));
    if (audioStart == -1) return sdp;

    var audioEnd = lines.length;
    for (var i = audioStart + 1; i < lines.length; i++) {
      if (lines[i].startsWith('m=')) {
        audioEnd = i;
        break;
      }
    }

    final rtpmapRegex = RegExp(r'^a=rtpmap:(\d+)\s+opus/48000(?:/\d+)?', caseSensitive: false);
    final opusPayloadTypes = <String>[];
    final opusRtpmapIndices = <String, int>{};
    for (var i = audioStart + 1; i < audioEnd; i++) {
      final match = rtpmapRegex.firstMatch(lines[i]);
      if (match != null) {
        final pt = match.group(1)!;
        if (!opusRtpmapIndices.containsKey(pt)) {
          opusPayloadTypes.add(pt);
          opusRtpmapIndices[pt] = i;
        }
      }
    }
    if (opusPayloadTypes.isEmpty) return sdp;

    // 1. Prioritize Opus payload types on the m=audio line.
    final mParts = lines[audioStart].split(' ');
    if (mParts.length > 3) {
      final header = mParts.sublist(0, 3);
      final pts = mParts.sublist(3);
      final opusSet = opusPayloadTypes.toSet();
      final prioritized = <String>[
        ...pts.where(opusSet.contains),
        ...pts.where((pt) => !opusSet.contains(pt)),
      ];
      lines[audioStart] = [...header, ...prioritized].join(' ');
    }

    // 2. Ensure Opus a=fmtp lines carry our target parameters.
    final targetBitrate = maxAverageBitrate ?? targetAudioBitrateBps(isVideo: isVideo);
    final targetParams = <String, String>{
      'minptime': '10',
      'useinbandfec': '1',
      'maxaveragebitrate': '$targetBitrate',
      'stereo': '0',
      'sprop-stereo': '0',
      'usedtx': '0',
    };

    var insertedCount = 0;
    for (final pt in opusPayloadTypes) {
      final prefix = 'a=fmtp:$pt ';
      var fmtpIdx = -1;
      for (var i = audioStart + 1; i < audioEnd + insertedCount; i++) {
        if (lines[i].startsWith(prefix)) {
          fmtpIdx = i;
          break;
        }
      }

      if (fmtpIdx != -1) {
        final rawParams = lines[fmtpIdx].substring(prefix.length).trim();
        final merged = _mergeFmtpParams(rawParams, targetParams);
        lines[fmtpIdx] = '$prefix$merged';
      } else {
        final insertAt = opusRtpmapIndices[pt]! + 1 + insertedCount;
        final merged = _mergeFmtpParams('', targetParams);
        lines.insert(insertAt, '$prefix$merged');
        insertedCount++;
      }
    }

    final joined = lines.join(lineEnding);
    return hasTrailingNewline ? '$joined$lineEnding' : joined;
  }

  static String _mergeFmtpParams(
    String existingRaw,
    Map<String, String> overrides,
  ) {
    final ordered = <String, String>{};
    if (existingRaw.isNotEmpty) {
      for (final token in existingRaw.split(';')) {
        final part = token.trim();
        if (part.isEmpty) continue;
        final eq = part.indexOf('=');
        if (eq > 0) {
          final key = part.substring(0, eq).trim();
          final value = part.substring(eq + 1).trim();
          ordered[key] = value;
        } else {
          ordered[part] = '';
        }
      }
    }
    overrides.forEach((k, v) {
      ordered[k] = v;
    });
    return ordered.entries
        .map((e) => e.value.isEmpty ? e.key : '${e.key}=${e.value}')
        .join(';');
  }

  /// Builds the Android WebRTC communication audio session configuration.
  static AndroidAudioConfiguration buildAndroidAudioConfiguration() =>
      AndroidAudioConfiguration(
        manageAudioFocus: true,
        androidAudioMode: AndroidAudioMode.inCommunication,
        androidAudioFocusMode: AndroidAudioFocusMode.gain,
        androidAudioStreamType: AndroidAudioStreamType.voiceCall,
        androidAudioAttributesUsageType:
            AndroidAudioAttributesUsageType.voiceCommunication,
        androidAudioAttributesContentType:
            AndroidAudioAttributesContentType.speech,
        forceHandleAudioRouting: true,
      );

  /// Builds the Apple (iOS) WebRTC communication audio session configuration.
  static AppleAudioConfiguration buildAppleAudioConfiguration({
    required bool preferSpeaker,
  }) =>
      AppleAudioConfiguration(
        appleAudioCategory: AppleAudioCategory.playAndRecord,
        appleAudioCategoryOptions: {
          AppleAudioCategoryOption.allowBluetooth,
          AppleAudioCategoryOption.allowBluetoothA2DP,
          AppleAudioCategoryOption.mixWithOthers,
          if (preferSpeaker) AppleAudioCategoryOption.defaultToSpeaker,
        },
        appleAudioMode: preferSpeaker
            ? AppleAudioMode.videoChat
            : AppleAudioMode.voiceChat,
      );

  /// Applies platform audio session configuration before starting/accepting a call.
  static Future<void> configureAudioSession({
    required bool isVideo,
    required bool preferSpeaker,
    CallAudioPlatform? platform,
  }) async {
    final target = platform ?? CallAudioPlatform.detect();
    if (target == CallAudioPlatform.android) {
      try {
        await Helper.setAndroidAudioConfiguration(
          buildAndroidAudioConfiguration(),
        );
      } catch (_) {}
      try {
        await Helper.setSpeakerphoneOn(preferSpeaker || isVideo);
      } catch (_) {}
    } else if (target == CallAudioPlatform.ios) {
      try {
        await Helper.setAppleAudioConfiguration(
          buildAppleAudioConfiguration(preferSpeaker: preferSpeaker || isVideo),
        );
      } catch (_) {}
      try {
        await Helper.setSpeakerphoneOn(preferSpeaker || isVideo);
      } catch (_) {}
    }
  }

  /// Releases platform communication audio routing when a call ends.
  static Future<void> clearAudioSession({CallAudioPlatform? platform}) async {
    final target = platform ?? CallAudioPlatform.detect();
    if (target == CallAudioPlatform.android) {
      try {
        await Helper.clearAndroidCommunicationDevice();
      } catch (_) {}
    } else if (target == CallAudioPlatform.ios) {
      try {
        await Helper.setAppleAudioIOMode(AppleAudioIOMode.none);
      } catch (_) {}
    }
  }
}

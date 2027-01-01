import 'package:brisk/services/audio_device_utils.dart';
import 'package:brisk/services/call_audio_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

void main() {
  group('CallAudioConfig constraints', () {
    test('enables AEC, NS, AGC, HPF, goog* flags, 48kHz mono across platforms', () {
      for (final platform in [
        CallAudioPlatform.windows,
        CallAudioPlatform.macos,
        CallAudioPlatform.android,
        CallAudioPlatform.ios,
      ]) {
        final audio = CallAudioConfig.buildAudioConstraints(platform: platform);
        expect(audio['echoCancellation'], isTrue);
        expect(audio['noiseSuppression'], isTrue);
        expect(audio['autoGainControl'], isTrue);
        expect(audio['highpassFilter'], isTrue);
        expect(audio['googEchoCancellation'], isTrue);
        expect(audio['googNoiseSuppression'], isTrue);
        expect(audio['googAutoGainControl'], isTrue);
        expect(audio['googHighpassFilter'], isTrue);
        expect(audio['googTypingNoiseDetection'], isTrue);
        expect(audio['sampleRate'], 48000);
        expect(audio['channelCount'], 1);
      }
    });

    test('uses Windows optional sourceId format and never exact deviceId map', () {
      final win = CallAudioConfig.buildAudioConstraints(
        deviceId: '{0.0.1.00000000}.{abc-123}',
        platform: CallAudioPlatform.windows,
      );
      expect(win.containsKey('deviceId'), isFalse);
      expect(win['optional'], [
        {'sourceId': '{0.0.1.00000000}.{abc-123}'},
      ]);
    });

    test('uses flat string deviceId on macOS, iOS, and Android (never exact map)', () {
      for (final platform in [
        CallAudioPlatform.macos,
        CallAudioPlatform.ios,
        CallAudioPlatform.android,
      ]) {
        final audio = CallAudioConfig.buildAudioConstraints(
          deviceId: 'usb-mic-42',
          platform: platform,
        );
        expect(audio['deviceId'], 'usb-mic-42');
        expect(audio['deviceId'], isA<String>());
        expect(audio.containsKey('optional'), isFalse);
      }
    });

    test('omits virtual default/communications deviceIds from constraints', () {
      final win = CallAudioConfig.buildAudioConstraints(
        deviceId: 'default',
        platform: CallAudioPlatform.windows,
      );
      expect(win.containsKey('optional'), isFalse);
      expect(win.containsKey('deviceId'), isFalse);

      final mac = CallAudioConfig.buildAudioConstraints(
        deviceId: 'communications',
        platform: CallAudioPlatform.macos,
      );
      expect(mac.containsKey('deviceId'), isFalse);
    });

    test('video constraints keep mandatory on macOS only, not Android/iOS', () {
      final macVideo = CallAudioConfig.buildVideoConstraints(
        platform: CallAudioPlatform.macos,
      );
      expect(macVideo.containsKey('mandatory'), isTrue);

      final androidVideo = CallAudioConfig.buildVideoConstraints(
        platform: CallAudioPlatform.android,
      );
      expect(androidVideo.containsKey('mandatory'), isFalse);
      expect(androidVideo['facingMode'], 'user');
      expect((androidVideo['width'] as Map)['ideal'], 1280);

      final iosVideo = CallAudioConfig.buildVideoConstraints(
        platform: CallAudioPlatform.ios,
      );
      expect(iosVideo.containsKey('mandatory'), isFalse);
      expect(iosVideo['facingMode'], 'user');

      final winVideo = CallAudioConfig.buildVideoConstraints(
        deviceId: 'cam-usb-logitech',
        platform: CallAudioPlatform.windows,
      );
      expect(winVideo.containsKey('deviceId'), isFalse);
      expect(winVideo['optional'], [
        {'sourceId': 'cam-usb-logitech'},
      ]);
    });
  });

  group('CallAudioConfig Opus SDP tuning', () {
    const sampleSdp = 'v=0\r\n'
        'o=- 123 2 IN IP4 127.0.0.1\r\n'
        's=-\r\n'
        't=0 0\r\n'
        'm=audio 9 UDP/TLS/RTP/SAVPF 0 8 111 126\r\n'
        'c=IN IP4 0.0.0.0\r\n'
        'a=rtpmap:0 PCMU/8000\r\n'
        'a=rtpmap:8 PCMA/8000\r\n'
        'a=rtpmap:111 opus/48000/2\r\n'
        'a=fmtp:111 minptime=20;useinbandfec=0;cbr=0\r\n'
        'a=rtpmap:126 telephone-event/8000\r\n'
        'm=video 9 UDP/TLS/RTP/SAVPF 96\r\n'
        'a=rtpmap:96 H264/90000\r\n';

    test('prioritizes Opus and configures voice call fmtp parameters (48 kbps)', () {
      final tuned = CallAudioConfig.tuneAudioSdp(sampleSdp, isVideo: false);
      expect(tuned, contains('m=audio 9 UDP/TLS/RTP/SAVPF 111 0 8 126\r\n'));
      final fmtpLine = tuned
          .split('\r\n')
          .firstWhere((l) => l.startsWith('a=fmtp:111 '));
      expect(fmtpLine, contains('minptime=10'));
      expect(fmtpLine, contains('useinbandfec=1'));
      expect(fmtpLine, contains('maxaveragebitrate=48000'));
      expect(fmtpLine, contains('stereo=0'));
      expect(fmtpLine, contains('sprop-stereo=0'));
      expect(fmtpLine, contains('usedtx=0'));
      // Preserves unrelated existing fmtp params.
      expect(fmtpLine, contains('cbr=0'));
      // Leaves video m-line intact.
      expect(tuned, contains('m=video 9 UDP/TLS/RTP/SAVPF 96\r\n'));
    });

    test('uses 64 kbps maxaveragebitrate for video calls and inserts fmtp when missing', () {
      const noFmtpSdp = 'v=0\r\n'
          'm=audio 9 UDP/TLS/RTP/SAVPF 0 111\r\n'
          'a=rtpmap:0 PCMU/8000\r\n'
          'a=rtpmap:111 opus/48000/2\r\n';
      final tuned = CallAudioConfig.tuneAudioSdp(noFmtpSdp, isVideo: true);
      expect(tuned, contains('m=audio 9 UDP/TLS/RTP/SAVPF 111 0\r\n'));
      expect(
        tuned,
        contains(
          'a=fmtp:111 minptime=10;useinbandfec=1;maxaveragebitrate=64000;stereo=0;sprop-stereo=0;usedtx=0\r\n',
        ),
      );
    });

    test('builds Android and Apple communication audio session configs', () {
      final android = CallAudioConfig.buildAndroidAudioConfiguration();
      expect(android.androidAudioMode, AndroidAudioMode.inCommunication);
      expect(
        android.androidAudioAttributesUsageType,
        AndroidAudioAttributesUsageType.voiceCommunication,
      );
      expect(
        android.androidAudioAttributesContentType,
        AndroidAudioAttributesContentType.speech,
      );

      final appleVoice =
          CallAudioConfig.buildAppleAudioConfiguration(preferSpeaker: false);
      expect(appleVoice.appleAudioMode, AppleAudioMode.voiceChat);
      expect(
        appleVoice.appleAudioCategoryOptions!
            .contains(AppleAudioCategoryOption.defaultToSpeaker),
        isFalse,
      );

      final appleVideo =
          CallAudioConfig.buildAppleAudioConfiguration(preferSpeaker: true);
      expect(appleVideo.appleAudioMode, AppleAudioMode.videoChat);
      expect(
        appleVideo.appleAudioCategoryOptions!
            .contains(AppleAudioCategoryOption.defaultToSpeaker),
        isTrue,
      );
    });

    test('Windows audio constraints pass both input sourceId and output deviceId', () {
      final win = CallAudioConfig.buildAudioConstraints(
        deviceId: '{0.0.1.00000000}.{mic-guid}',
        outputDeviceId: '{0.0.0.00000000}.{spk-guid}',
        platform: CallAudioPlatform.windows,
      );
      expect(win['optional'], [
        {'sourceId': '{0.0.1.00000000}.{mic-guid}'},
      ]);
      expect(win['deviceId'], '{0.0.0.00000000}.{spk-guid}');

      // Virtual output aliases are omitted.
      final winVirtualOut = CallAudioConfig.buildAudioConstraints(
        deviceId: '{0.0.1.00000000}.{mic-guid}',
        outputDeviceId: 'default',
        platform: CallAudioPlatform.windows,
      );
      expect(winVirtualOut.containsKey('deviceId'), isFalse);
    });

    test('orderVideoCodecPreferences puts Constrained Baseline H.264 and VP8 ahead of High Profile H.264', () {
      final codecs = [
        RTCRtpCodecCapability(
          clockRate: 90000,
          mimeType: 'video/H264',
          sdpFmtpLine: 'level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=640c32',
        ),
        RTCRtpCodecCapability(
          clockRate: 90000,
          mimeType: 'video/H264',
          sdpFmtpLine: 'level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f',
        ),
        RTCRtpCodecCapability(clockRate: 90000, mimeType: 'video/VP8'),
        RTCRtpCodecCapability(clockRate: 90000, mimeType: 'video/VP9'),
        RTCRtpCodecCapability(clockRate: 90000, mimeType: 'video/rtx'),
      ];
      final ordered = CallAudioConfig.orderVideoCodecPreferences(codecs);
      expect(ordered.map((c) => c.mimeType).toList(), [
        'video/H264',
        'video/VP8',
        'video/VP9',
        'video/H264',
        'video/rtx',
      ]);
      expect(ordered.first.sdpFmtpLine, contains('42e01f'));
      expect(ordered[3].sdpFmtpLine, contains('640c32'));
    });

    test('AudioDeviceUtils prefers concrete Windows hardware entry when Default alias shares same GUID', () {
      final raw = [
        MediaDeviceInfo(
          deviceId: '{0.0.1.00000000}.{realtek-guid}',
          kind: 'audioinput',
          label: 'Default - Microphone Array (Realtek)',
        ),
        MediaDeviceInfo(
          deviceId: '{0.0.1.00000000}.{realtek-guid}',
          kind: 'audioinput',
          label: 'Communications - Microphone Array (Realtek)',
        ),
        MediaDeviceInfo(
          deviceId: '{0.0.1.00000000}.{realtek-guid}',
          kind: 'audioinput',
          label: 'Microphone Array (Realtek)',
        ),
        MediaDeviceInfo(
          deviceId: '{0.0.1.00000000}.{airpods-guid}',
          kind: 'audioinput',
          label: 'Headset (AirPods)',
        ),
      ];
      final normalized = AudioDeviceUtils.normalizeAudioDevices(
        raw,
        kind: 'audioinput',
        platform: CallAudioPlatform.windows,
      );
      expect(normalized.length, 2);
      expect(
        normalized.map((d) => d.deviceId),
        containsAll([
          '{0.0.1.00000000}.{realtek-guid}',
          '{0.0.1.00000000}.{airpods-guid}',
        ]),
      );
      expect(
        normalized
            .firstWhere((d) => d.deviceId == '{0.0.1.00000000}.{realtek-guid}')
            .label,
        'Microphone Array (Realtek)',
      );
    });
  });
}

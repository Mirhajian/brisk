import 'package:brisk/services/audio_device_utils.dart';
import 'package:brisk/services/call_audio_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

void main() {
  group('AudioDeviceUtils normalization & deduplication', () {
    test('collapses 3x External Microphone (default + communications + hardware) to 1', () {
      final raw = [
        MediaDeviceInfo(
          deviceId: 'default',
          groupId: 'grp-ext',
          kind: 'audioinput',
          label: 'External Microphone',
        ),
        MediaDeviceInfo(
          deviceId: 'communications',
          groupId: 'grp-ext',
          kind: 'audioinput',
          label: 'Communications - External Microphone',
        ),
        MediaDeviceInfo(
          deviceId: 'hw-mic-1',
          groupId: 'grp-ext',
          kind: 'audioinput',
          label: 'External Microphone',
        ),
      ];

      final normalized = AudioDeviceUtils.normalizeAudioDevices(
        raw,
        kind: 'audioinput',
        platform: CallAudioPlatform.windows,
      );
      expect(normalized.length, 1);
      expect(normalized.single.deviceId, 'hw-mic-1');
      expect(normalized.single.label, 'External Microphone');
    });

    test('enriches macOS built-in vs external/USB/Bluetooth mics via CoreAudio metadata', () {
      final raw = [
        MediaDeviceInfo(
          deviceId: 'BuiltInMic',
          groupId: 'g1',
          kind: 'audioinput',
          label: 'External Microphone',
        ),
        MediaDeviceInfo(
          deviceId: 'USBMic',
          groupId: 'g2',
          kind: 'audioinput',
          label: 'External Microphone',
        ),
        MediaDeviceInfo(
          deviceId: 'BTMic',
          groupId: 'g3',
          kind: 'audioinput',
          label: 'AirPods Pro',
        ),
      ];
      const nativeMeta = [
        NativeAudioDeviceMeta(
          id: 'BuiltInMic',
          uid: 'BuiltInMic',
          name: 'MacBook Pro Microphone',
          isInput: true,
          isOutput: false,
          transportType: 'builtin',
          isDefault: true,
        ),
        NativeAudioDeviceMeta(
          id: 'USBMic',
          uid: 'USBMic',
          name: 'External Microphone',
          isInput: true,
          isOutput: false,
          transportType: 'usb',
        ),
        NativeAudioDeviceMeta(
          id: 'BTMic',
          uid: 'BTMic',
          name: 'AirPods Pro',
          isInput: true,
          isOutput: true,
          transportType: 'bluetooth',
        ),
      ];

      final normalized = AudioDeviceUtils.normalizeAudioDevices(
        raw,
        kind: 'audioinput',
        nativeMeta: nativeMeta,
        platform: CallAudioPlatform.macos,
      );
      expect(normalized.map((d) => d.label).toList(), [
        'MacBook Pro Microphone',
        'External Microphone',
        'AirPods Pro',
      ]);
    });

    test('disambiguates distinct physical devices that share identical labels', () {
      final raw = [
        MediaDeviceInfo(
          deviceId: 'usb-1',
          groupId: 'grp-1',
          kind: 'audioinput',
          label: 'External Microphone',
        ),
        MediaDeviceInfo(
          deviceId: 'wired-2',
          groupId: 'grp-2',
          kind: 'audioinput',
          label: 'External Microphone',
        ),
        MediaDeviceInfo(
          deviceId: 'plain-3',
          groupId: 'grp-3',
          kind: 'audioinput',
          label: 'External Microphone',
        ),
        MediaDeviceInfo(
          deviceId: 'plain-4',
          groupId: 'grp-4',
          kind: 'audioinput',
          label: 'External Microphone',
        ),
      ];

      final normalized = AudioDeviceUtils.normalizeAudioDevices(
        raw,
        kind: 'audioinput',
        platform: CallAudioPlatform.macos,
      );
      expect(normalized.length, 4);
      final labels = normalized.map((d) => d.label).toList();
      // Every label must be unique (case-insensitive) and readable.
      expect(labels.map((l) => l.toLowerCase()).toSet().length, 4);
      expect(labels[0], 'External Microphone (USB)');
      expect(labels[1], 'External Microphone (3.5mm)');
      expect(labels[2], 'External Microphone (1)');
      expect(labels[3], 'External Microphone (2)');
    });

    test('normalizes Android built-in mic positions and output route names', () {
      final rawInputs = [
        MediaDeviceInfo(
          deviceId: 'mic-bottom',
          kind: 'audioinput',
          label: 'Built-in Microphone (bottom)',
        ),
        MediaDeviceInfo(
          deviceId: 'mic-back',
          kind: 'audioinput',
          label: 'Built-in Microphone (back)',
        ),
      ];
      final inputs = AudioDeviceUtils.normalizeAudioDevices(
        rawInputs,
        kind: 'audioinput',
        platform: CallAudioPlatform.android,
      );
      expect(inputs.map((d) => d.label).toList(), [
        'Built-in Microphone (Bottom)',
        'Built-in Microphone (Back)',
      ]);

      final rawOutputs = [
        MediaDeviceInfo(deviceId: 'earpiece', kind: 'audiooutput', label: 'earpiece'),
        MediaDeviceInfo(deviceId: 'speaker', kind: 'audiooutput', label: 'speaker'),
        MediaDeviceInfo(deviceId: 'bluetooth_sco', kind: 'audiooutput', label: ''),
        MediaDeviceInfo(deviceId: 'wired-headset', kind: 'audiooutput', label: ''),
      ];
      final outputs = AudioDeviceUtils.normalizeAudioDevices(
        rawOutputs,
        kind: 'audiooutput',
        platform: CallAudioPlatform.android,
      );
      expect(outputs.map((d) => d.label).toList(), [
        'Earpiece',
        'Speaker',
        'Bluetooth Headset',
        'Wired Headset',
      ]);
    });

    test('detects Android voice earpiece output accurately', () {
      final earpiece = MediaDeviceInfo(
        deviceId: 'earpiece',
        kind: 'audiooutput',
        label: 'Earpiece',
      );
      final speaker = MediaDeviceInfo(
        deviceId: 'speaker',
        kind: 'audiooutput',
        label: 'Speaker',
      );
      final bt = MediaDeviceInfo(
        deviceId: 'bluetooth',
        kind: 'audiooutput',
        label: 'Bluetooth Headset',
      );

      // Android voice call on earpiece -> true.
      expect(
        AudioDeviceUtils.isEarpieceOutput(
          isVideo: false,
          speakerphoneOn: false,
          selectedDevice: earpiece,
          availableOutputs: [earpiece, speaker],
          platform: CallAudioPlatform.android,
        ),
        isTrue,
      );
      // Android voice call with speakerphone on -> false.
      expect(
        AudioDeviceUtils.isEarpieceOutput(
          isVideo: false,
          speakerphoneOn: true,
          selectedDevice: speaker,
          availableOutputs: [earpiece, speaker],
          platform: CallAudioPlatform.android,
        ),
        isFalse,
      );
      // Android voice call with Bluetooth headset -> false.
      expect(
        AudioDeviceUtils.isEarpieceOutput(
          isVideo: false,
          speakerphoneOn: false,
          selectedDevice: bt,
          availableOutputs: [earpiece, speaker, bt],
          platform: CallAudioPlatform.android,
        ),
        isFalse,
      );
      // Android video call -> false.
      expect(
        AudioDeviceUtils.isEarpieceOutput(
          isVideo: true,
          speakerphoneOn: false,
          selectedDevice: earpiece,
          availableOutputs: [earpiece, speaker],
          platform: CallAudioPlatform.android,
        ),
        isFalse,
      );
      // Desktop macOS -> always false.
      expect(
        AudioDeviceUtils.isEarpieceOutput(
          isVideo: false,
          speakerphoneOn: false,
          selectedDevice: earpiece,
          platform: CallAudioPlatform.macos,
        ),
        isFalse,
      );
    });
  });
}

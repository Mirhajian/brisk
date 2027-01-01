import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'call_audio_config.dart';

/// Optional native CoreAudio (macOS) device metadata used to distinguish
/// built-in microphones/speakers from USB, Bluetooth, 3.5mm, or virtual endpoints.
@immutable
class NativeAudioDeviceMeta {
  const NativeAudioDeviceMeta({
    required this.id,
    required this.name,
    required this.isInput,
    required this.isOutput,
    this.transportType,
    this.isDefault = false,
    this.isDefaultInput = false,
    this.isDefaultOutput = false,
    this.uid,
    this.portName,
  });

  final String id;
  final String name;
  final bool isInput;
  final bool isOutput;
  final String? transportType;
  final bool isDefault;
  final bool isDefaultInput;
  final bool isDefaultOutput;
  final String? uid;
  final String? portName;

  bool isDefaultForKind(String kind) =>
      isDefault || (kind == 'audioinput' ? isDefaultInput : isDefaultOutput);

  factory NativeAudioDeviceMeta.fromMap(Map<dynamic, dynamic> map) {
    final rawId = map['id'] ?? map['deviceId'] ?? map['uid'] ?? '';
    final rawName = map['name'] ?? map['label'] ?? '';
    final rawTransport = map['transportType'] ?? map['transport'];
    final rawUid = map['uid'] ?? map['deviceId'];
    final rawPort = map['portName'] ?? map['port'];
    return NativeAudioDeviceMeta(
      id: rawId.toString().trim(),
      name: rawName.toString().trim(),
      isInput: map['isInput'] == true || map['kind'] == 'audioinput',
      isOutput: map['isOutput'] == true || map['kind'] == 'audiooutput',
      transportType:
          rawTransport is String && rawTransport.trim().isNotEmpty
              ? rawTransport.trim().toLowerCase()
              : null,
      isDefault: map['isDefault'] == true,
      isDefaultInput: map['isDefaultInput'] == true,
      isDefaultOutput: map['isDefaultOutput'] == true,
      uid: rawUid is String && rawUid.trim().isNotEmpty ? rawUid.trim() : null,
      portName:
          rawPort is String && rawPort.trim().isNotEmpty ? rawPort.trim() : null,
    );
  }
}

/// Cross-platform audio/video device normalization, virtual-alias collapsing,
/// human-readable naming, deterministic disambiguation, and earpiece detection.
class AudioDeviceUtils {
  AudioDeviceUtils._();

  static const MethodChannel _nativeChannel =
      MethodChannel('io.github.mirhajian.brisk/native');

  static final RegExp _defaultPrefixRegex =
      RegExp(r'^(default|system default)\s*[-–:]\s*', caseSensitive: false);
  static final RegExp _communicationsPrefixRegex =
      RegExp(r'^communications\s*[-–:]\s*', caseSensitive: false);
  static final RegExp _hexVidPidRegex =
      RegExp(r'\s*\([0-9a-fA-F]{4}:[0-9a-fA-F]{4}\)\s*$');
  static final RegExp _multiSpaceRegex = RegExp(r'\s+');
  static final RegExp _androidBuiltInMicRegex = RegExp(
    r'^built-?in\s+microphone\s*\(([^)]+)\)$',
    caseSensitive: false,
  );

  /// Fetches optional native macOS CoreAudio device metadata via
  /// `io.github.mirhajian.brisk/native` (`listNativeAudioDevices`). Falls back cleanly to
  /// an empty list when unavailable or on non-macOS platforms.
  static Future<List<NativeAudioDeviceMeta>> fetchNativeAudioDevices({
    MethodChannel? channel,
    bool? isMacOSOverride,
  }) async {
    final onMac = isMacOSOverride ?? (!kIsWeb && Platform.isMacOS);
    if (!onMac) return const [];
    try {
      final raw = await (channel ?? _nativeChannel)
          .invokeMethod<List<dynamic>>('listNativeAudioDevices');
      if (raw == null) return const [];
      final result = <NativeAudioDeviceMeta>[];
      for (final item in raw) {
        if (item is Map) {
          final parsed = NativeAudioDeviceMeta.fromMap(item);
          if (parsed.id.isNotEmpty || parsed.name.isNotEmpty) {
            result.add(parsed);
          }
        }
      }
      return result;
    } on MissingPluginException {
      return const [];
    } catch (_) {
      return const [];
    }
  }

  static bool isVirtualDeviceId(String deviceId) {
    final lower = deviceId.trim().toLowerCase();
    return lower == 'default' ||
        lower == 'communications' ||
        lower == 'system_default';
  }

  /// Resolves a user's preferred device against the currently enumerated
  /// normalized device list:
  /// 1. Exact [preferredId] match.
  /// 2. Case-insensitive trimmed [preferredLabel] match (handles Windows WASAPI
  ///    GUID churn across USB ports, driver restarts, or Bluetooth reconnects).
  /// 3. `null` when the preferred device is currently absent/unplugged so
  ///    callers can fall back temporarily without overwriting the saved choice.
  static MediaDeviceInfo? resolvePreferredDevice(
    List<MediaDeviceInfo> devices, {
    String? preferredId,
    String? preferredLabel,
  }) {
    final cleanId = preferredId?.trim() ?? '';
    if (cleanId.isNotEmpty) {
      for (final d in devices) {
        if (d.deviceId == cleanId) return d;
      }
    }
    final cleanLabel = preferredLabel?.trim().toLowerCase() ?? '';
    if (cleanLabel.isNotEmpty) {
      final matches = devices
          .where((d) => d.label.trim().toLowerCase() == cleanLabel)
          .toList(growable: false);
      if (matches.length == 1) {
        return matches.first;
      }
    }
    return null;
  }

  static bool _isVirtualLabel(String rawLabel) {
    final trimmed = rawLabel.trim();
    final lower = trimmed.toLowerCase();
    return lower == 'default' ||
        lower == 'system default' ||
        lower == 'communications' ||
        _defaultPrefixRegex.hasMatch(trimmed) ||
        _communicationsPrefixRegex.hasMatch(trimmed);
  }

  static bool _isGenericDefaultLabel(String label) {
    final lower = label.trim().toLowerCase();
    return lower.isEmpty ||
        lower == 'default' ||
        lower == 'system default' ||
        lower == 'communications';
  }

  /// Normalizes a raw device label into a clean, readable display name.
  static String normalizeLabel(
    String rawLabel, {
    required String kind,
    String? deviceId,
    NativeAudioDeviceMeta? nativeMeta,
    CallAudioPlatform? platform,
  }) {
    final target = platform ?? CallAudioPlatform.detect();
    var cleaned = rawLabel.trim();
    cleaned = cleaned.replaceFirst(_defaultPrefixRegex, '');
    cleaned = cleaned.replaceFirst(_communicationsPrefixRegex, '');
    cleaned = cleaned.replaceFirst(_hexVidPidRegex, '');
    cleaned = cleaned.replaceAll(_multiSpaceRegex, ' ').trim();

    // Enrich with native macOS CoreAudio metadata when available.
    if (nativeMeta != null) {
      final metaName = nativeMeta.name.trim();
      final lowerCleaned = cleaned.toLowerCase();
      final transport = nativeMeta.transportType?.toLowerCase();
      if (metaName.isNotEmpty &&
          (cleaned.isEmpty ||
              _isGenericDefaultLabel(cleaned) ||
              (lowerCleaned == 'external microphone' &&
                  metaName.toLowerCase() != 'external microphone'))) {
        cleaned = metaName;
      } else if (transport == 'builtin' &&
          (lowerCleaned == 'external microphone' ||
              lowerCleaned == 'microphone')) {
        cleaned = 'Built-in Microphone';
      } else if (transport == 'builtin' &&
          (lowerCleaned == 'external speaker' || lowerCleaned == 'speaker')) {
        cleaned = 'Built-in Speakers';
      }
    }

    // Android-specific readable naming for built-in mics and audio routes.
    if (target == CallAudioPlatform.android ||
        _androidBuiltInMicRegex.hasMatch(cleaned) ||
        _isAndroidRouteId(deviceId ?? '') ||
        _isAndroidRouteId(cleaned)) {
      final androidMatch = _androidBuiltInMicRegex.firstMatch(cleaned);
      if (androidMatch != null) {
        final pos = _titleCase(androidMatch.group(1)!.trim());
        cleaned = 'Built-in Microphone ($pos)';
      } else {
        final mapped = _mapAndroidRouteName(cleaned.isNotEmpty ? cleaned : (deviceId ?? ''));
        if (mapped != null) {
          cleaned = mapped;
        }
      }
    }

    if (cleaned.isEmpty || _isGenericDefaultLabel(cleaned)) {
      final mappedId = _mapAndroidRouteName(deviceId ?? '');
      if (mappedId != null) return mappedId;
      if (isVirtualDeviceId(deviceId ?? '') || _isGenericDefaultLabel(cleaned)) {
        return kind == 'audioinput'
            ? 'System Default Microphone'
            : kind == 'audiooutput'
                ? 'System Default Output'
                : 'Default Camera';
      }
      return kind == 'audioinput'
          ? 'Microphone'
          : kind == 'audiooutput'
              ? 'Speaker'
              : 'Camera';
    }

    return cleaned;
  }

  static bool _isAndroidRouteId(String value) {
    final lower = value.trim().toLowerCase().replaceAll('_', '-');
    return lower == 'earpiece' ||
        lower == 'speaker' ||
        lower == 'speakerphone' ||
        lower == 'bluetooth' ||
        lower == 'bluetooth-sco' ||
        lower == 'bluetooth-a2dp' ||
        lower == 'wired-headset' ||
        lower == 'wired-headphones' ||
        lower == 'usb-headset';
  }

  static String? _mapAndroidRouteName(String raw) {
    final lower = raw.trim().toLowerCase().replaceAll('_', '-');
    switch (lower) {
      case 'earpiece':
        return 'Earpiece';
      case 'speaker':
      case 'speakerphone':
        return 'Speaker';
      case 'bluetooth':
      case 'bluetooth-sco':
      case 'bluetooth-a2dp':
        return 'Bluetooth Headset';
      case 'wired-headset':
      case 'wired-headphones':
        return 'Wired Headset';
      case 'usb-headset':
        return 'USB Headset';
      default:
        return null;
    }
  }

  static String _titleCase(String input) {
    if (input.isEmpty) return input;
    return input
        .split(_multiSpaceRegex)
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
        .join(' ');
  }

  static String? _formatTransportTag(String? transportType, String? portName) {
    final port = portName?.trim();
    if (port != null && port.isNotEmpty) return port;
    switch (transportType?.trim().toLowerCase()) {
      case 'builtin':
        return 'Built-in';
      case 'usb':
        return 'USB';
      case 'bluetooth':
      case 'bluetoothle':
        return 'Bluetooth';
      case 'headset':
      case 'jack':
      case '3.5mm':
      case 'line':
        return '3.5mm';
      case 'hdmi':
        return 'HDMI';
      case 'displayport':
        return 'DisplayPort';
      case 'thunderbolt':
        return 'Thunderbolt';
      case 'airplay':
        return 'AirPlay';
      case 'virtual':
      case 'aggregate':
        return 'Virtual';
      default:
        return null;
    }
  }

  static NativeAudioDeviceMeta? _matchNativeMeta(
    MediaDeviceInfo device,
    List<NativeAudioDeviceMeta> candidates,
    String kind,
  ) {
    if (candidates.isEmpty) return null;
    for (final m in candidates) {
      if ((m.uid != null && m.uid == device.deviceId) ||
          (m.id.isNotEmpty && m.id == device.deviceId)) {
        return m;
      }
    }
    if (device.deviceId.trim().toLowerCase() == 'default') {
      for (final m in candidates) {
        if (m.isDefaultForKind(kind)) return m;
      }
    }
    final rawLower = device.label
        .trim()
        .replaceFirst(_defaultPrefixRegex, '')
        .replaceFirst(_communicationsPrefixRegex, '')
        .toLowerCase();
    if (rawLower.isNotEmpty) {
      final byName = candidates
          .where((m) => m.name.trim().toLowerCase() == rawLower)
          .toList();
      if (byName.length == 1) return byName.first;
    }
    return null;
  }

  /// Normalizes, deduplicates, and produces readable unique labels for audio
  /// devices of [kind] (`'audioinput'` or `'audiooutput'`).
  static List<MediaDeviceInfo> normalizeAudioDevices(
    List<MediaDeviceInfo> rawDevices, {
    required String kind,
    List<NativeAudioDeviceMeta> nativeMeta = const [],
    CallAudioPlatform? platform,
  }) {
    final target = platform ?? CallAudioPlatform.detect();
    final filteredNative = nativeMeta
        .where((m) => kind == 'audioinput' ? m.isInput : m.isOutput)
        .toList();

    // 1. Filter to target kind and deduplicate identical deviceIds.
    // On Windows WASAPI, libwebrtc often emits "Default - <Device>" and
    // "Communications - <Device>" BEFORE the physical "<Device>" using the
    // exact same GUID. Always prefer the non-virtual hardware entry when two
    // entries share a deviceId so the physical device isn't misclassified as
    // a virtual alias and dropped.
    final byId = <String, MediaDeviceInfo>{};
    for (final d in rawDevices) {
      if (d.kind != kind) continue;
      final existing = byId[d.deviceId];
      if (existing == null) {
        byId[d.deviceId] = d;
        continue;
      }
      final existingIsVirtual = _isVirtualLabel(existing.label);
      final candidateIsVirtual = _isVirtualLabel(d.label);
      final existingEmpty = existing.label.trim().isEmpty;
      final candidateNonEmpty = d.label.trim().isNotEmpty;
      if ((existingIsVirtual && !candidateIsVirtual && candidateNonEmpty) ||
          (existingEmpty && candidateNonEmpty)) {
        byId[d.deviceId] = d;
      }
    }
    if (byId.isEmpty) return const [];

    // 2. Build annotated candidates.
    final candidates = <_AnnotatedDevice>[];
    for (final d in byId.values) {
      final meta = _matchNativeMeta(d, filteredNative, kind);
      final isVirtual = isVirtualDeviceId(d.deviceId) || _isVirtualLabel(d.label);
      final label = normalizeLabel(
        d.label,
        kind: kind,
        deviceId: d.deviceId,
        nativeMeta: meta,
        platform: target,
      );
      candidates.add(
        _AnnotatedDevice(
          raw: d,
          label: label,
          isVirtual: isVirtual,
          meta: meta,
        ),
      );
    }

    final physical = candidates.where((c) => !c.isVirtual).toList();
    final physicalLabels = physical.map((c) => c.label.toLowerCase()).toSet();
    final physicalGroups = physical
        .map((c) => c.raw.groupId?.trim())
        .whereType<String>()
        .where((g) => g.isNotEmpty)
        .toSet();

    // 3. Collapse virtual default/communications duplicates when a matching
    // hardware endpoint exists (or when communications duplicates default).
    final surviving = <_AnnotatedDevice>[];
    var keptGenericVirtualDefault = false;
    final seenVirtualLabels = <String>{};

    for (final c in candidates) {
      if (!c.isVirtual) {
        surviving.add(c);
        continue;
      }

      final idLower = c.raw.deviceId.trim().toLowerCase();
      final labelLower = c.label.toLowerCase();
      final group = c.raw.groupId?.trim();
      final hasMatchingHardware =
          physicalLabels.contains(labelLower) ||
          (group != null && group.isNotEmpty && physicalGroups.contains(group));

      if (hasMatchingHardware) {
        // Drop virtual alias; the concrete hardware endpoint already represents it.
        continue;
      }

      // Drop redundant "communications" virtual alias when concrete devices or
      // a "default" alias already exist.
      if (idLower == 'communications' &&
          (physical.isNotEmpty || keptGenericVirtualDefault)) {
        continue;
      }

      if (_isGenericDefaultLabel(c.raw.label) ||
          labelLower.startsWith('system default')) {
        if (keptGenericVirtualDefault || physical.isNotEmpty) {
          // If concrete devices exist and this virtual alias has no unique
          // hardware name, skip duplicating the default device.
          if (physical.isNotEmpty &&
              (idLower == 'default' || idLower == 'communications')) {
            continue;
          }
          if (keptGenericVirtualDefault) continue;
        }
        keptGenericVirtualDefault = true;
      }

      if (!seenVirtualLabels.add(labelLower)) {
        continue;
      }
      surviving.add(c);
    }

    // 4. Collapse exact duplicate endpoints sharing the same (label, groupId)
    // and same transport/port (e.g. duplicate CoreAudio/WASAPI endpoints for
    // the exact same hardware unit).
    final deduped = <_AnnotatedDevice>[];
    final seenGroupLabelKey = <String>{};
    for (final c in surviving) {
      final group = c.raw.groupId?.trim() ?? '';
      if (group.isNotEmpty) {
        final transport = c.meta?.transportType ?? '';
        final port = c.meta?.portName ?? '';
        final key = '${c.label.toLowerCase()}|$group|$transport|$port';
        if (!seenGroupLabelKey.add(key)) {
          continue;
        }
      }
      deduped.add(c);
    }

    // 5. Disambiguate any remaining devices that share the same readable label.
    final groupsByLabel = <String, List<int>>{};
    for (var i = 0; i < deduped.length; i++) {
      groupsByLabel.putIfAbsent(deduped[i].label.toLowerCase(), () => []).add(i);
    }

    final finalLabels = deduped.map((c) => c.label).toList();
    for (final indices in groupsByLabel.values) {
      if (indices.length <= 1) continue;

      // First try transport/port hints from native metadata or deviceId.
      final withHints = <int, String>{};
      for (final idx in indices) {
        final c = deduped[idx];
        final hint = _formatTransportTag(c.meta?.transportType, c.meta?.portName) ??
            _inferHintFromDeviceId(c.raw.deviceId);
        if (hint != null &&
            !c.label.toLowerCase().contains(hint.toLowerCase())) {
          withHints[idx] = '${c.label} ($hint)';
        } else {
          withHints[idx] = c.label;
        }
      }

      final hintSet = withHints.values.map((v) => v.toLowerCase()).toSet();
      if (hintSet.length == indices.length) {
        for (final entry in withHints.entries) {
          finalLabels[entry.key] = entry.value;
        }
      } else {
        // Guarantee uniqueness with deterministic 1-based suffixes while keeping
        // any distinct hints where helpful.
        final subGroups = <String, List<int>>{};
        for (final idx in indices) {
          final candidateLabel = withHints[idx]!;
          subGroups.putIfAbsent(candidateLabel.toLowerCase(), () => []).add(idx);
        }
        for (final sub in subGroups.values) {
          if (sub.length == 1) {
            finalLabels[sub.first] = withHints[sub.first]!;
          } else {
            for (var n = 0; n < sub.length; n++) {
              final idx = sub[n];
              finalLabels[idx] = '${withHints[idx]!} (${n + 1})';
            }
          }
        }
      }
    }

    // 6. Final safety pass: ensure 100% unique case-insensitive labels across list.
    final usedLabels = <String>{};
    final result = <MediaDeviceInfo>[];
    for (var i = 0; i < deduped.length; i++) {
      var label = finalLabels[i];
      if (!usedLabels.add(label.toLowerCase())) {
        var suffix = 2;
        while (!usedLabels.add('$label ($suffix)'.toLowerCase())) {
          suffix++;
        }
        label = '$label ($suffix)';
      }
      final raw = deduped[i].raw;
      result.add(
        MediaDeviceInfo(
          deviceId: raw.deviceId,
          groupId: raw.groupId,
          kind: raw.kind,
          label: label,
        ),
      );
    }
    return result;
  }

  /// Normalizes video input devices (deduplicates by deviceId and guarantees
  /// readable unique names).
  static List<MediaDeviceInfo> normalizeVideoDevices(
    List<MediaDeviceInfo> rawDevices,
  ) =>
      normalizeAudioDevices(rawDevices, kind: 'videoinput');

  static String? _inferHintFromDeviceId(String deviceId) {
    final lower = deviceId.trim().toLowerCase();
    if (lower.contains('builtin') || lower.contains('built-in') || lower.contains('internal')) {
      return 'Built-in';
    }
    if (lower.contains('bluetooth') || lower.contains('airpods') || lower.contains('bt_')) {
      return 'Bluetooth';
    }
    if (lower.contains('usb')) {
      return 'USB';
    }
    if (lower.contains('wired') || lower.contains('headset') || lower.contains('3.5')) {
      return '3.5mm';
    }
    if (lower.contains('bottom')) return 'Bottom';
    if (lower.contains('top')) return 'Top';
    if (lower.contains('back')) return 'Back';
    return null;
  }

  static bool _looksLikeExternalOutput(String idOrLabel) {
    final lower = idOrLabel.toLowerCase();
    return lower.contains('speaker') ||
        lower.contains('bluetooth') ||
        lower.contains('airpods') ||
        lower.contains('buds') ||
        lower.contains('wired') ||
        lower.contains('headset') ||
        lower.contains('headphone') ||
        lower.contains('usb') ||
        lower.contains('hdmi') ||
        lower.contains('3.5mm') ||
        lower.contains('aux');
  }

  static bool _looksLikeEarpiece(String idOrLabel) {
    final lower = idOrLabel.toLowerCase();
    return lower.contains('earpiece') || lower.contains('receiver');
  }

  /// Returns `true` when the active output on an Android voice call is the
  /// phone earpiece (used to gate proximity-sensor screen blanking).
  ///
  /// Always `false` on desktop/video calls, when speakerphone is active, or
  /// when a Bluetooth or wired headset is active.
  static bool isEarpieceOutput({
    required bool isVideo,
    required bool speakerphoneOn,
    MediaDeviceInfo? selectedDevice,
    String? selectedDeviceId,
    List<MediaDeviceInfo> availableOutputs = const [],
    CallAudioPlatform? platform,
  }) {
    final target = platform ?? CallAudioPlatform.detect();
    if (target != CallAudioPlatform.android) return false;
    if (isVideo || speakerphoneOn) return false;

    if (selectedDevice != null) {
      final combined = '${selectedDevice.deviceId} ${selectedDevice.label}';
      if (_looksLikeEarpiece(combined)) return true;
      if (_looksLikeExternalOutput(combined)) return false;
    }

    if (selectedDeviceId != null && selectedDeviceId.trim().isNotEmpty) {
      if (_looksLikeEarpiece(selectedDeviceId)) return true;
      if (_looksLikeExternalOutput(selectedDeviceId)) return false;
    }

    // No explicit output selected: Android voice calls (MODE_IN_COMMUNICATION)
    // default to earpiece unless a Bluetooth or wired headset is connected.
    for (final d in availableOutputs) {
      final combined = '${d.deviceId} ${d.label}'.toLowerCase();
      if (combined.contains('bluetooth') ||
          combined.contains('wired') ||
          combined.contains('headset') ||
          combined.contains('headphone') ||
          combined.contains('usb')) {
        return false;
      }
    }
    return true;
  }
}

class _AnnotatedDevice {
  const _AnnotatedDevice({
    required this.raw,
    required this.label,
    required this.isVirtual,
    required this.meta,
  });

  final MediaDeviceInfo raw;
  final String label;
  final bool isVirtual;
  final NativeAudioDeviceMeta? meta;
}

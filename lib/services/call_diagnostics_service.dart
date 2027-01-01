import 'dart:collection';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';

import '../core/app_version.dart';
import 'call_audio_config.dart';

/// Strict allowlist of WebRTC ICE candidate types safe for diagnostics export.
const Set<String> _allowedCandidateTypes = <String>{
  'host',
  'srflx',
  'prflx',
  'relay',
};

/// A single privacy-safe WebRTC stats sample captured during a call.
class CallDiagnosticsSample {
  const CallDiagnosticsSample({
    required this.timestampUtc,
    required this.rttMs,
    required this.rxKbps,
    required this.txKbps,
    required this.audioRxKbps,
    required this.audioTxKbps,
    required this.audioPacketsLost,
    required this.audioJitterMs,
    this.audioLevel,
    this.concealedSamples,
    this.totalSamplesReceived,
    this.localCandidateType,
    this.remoteCandidateType,
    this.audioCodec,
    this.audioSampleRate,
    this.videoOutCodec,
    this.videoOutCodecFmtp,
    this.videoOutWidth,
    this.videoOutHeight,
    this.videoOutFps,
    this.videoTxKbps,
    this.videoInCodec,
    this.videoInCodecFmtp,
    this.videoInWidth,
    this.videoInHeight,
    this.videoInFps,
    this.videoRxKbps,
    this.videoFramesReceived,
    this.videoFramesDecoded,
    this.videoKeyFramesDecoded,
    this.videoPacketsReceived,
    this.videoPacketsLost,
    this.remoteRendererWidth,
    this.remoteRendererHeight,
    this.qualityLimitationReason,
  });

  final String timestampUtc;
  final double rttMs;
  final double rxKbps;
  final double txKbps;
  final double audioRxKbps;
  final double audioTxKbps;
  final int audioPacketsLost;
  final double audioJitterMs;
  final double? audioLevel;
  final int? concealedSamples;
  final int? totalSamplesReceived;
  final String? localCandidateType;
  final String? remoteCandidateType;
  final String? audioCodec;
  final int? audioSampleRate;
  final String? videoOutCodec;
  final String? videoOutCodecFmtp;
  final int? videoOutWidth;
  final int? videoOutHeight;
  final double? videoOutFps;
  final double? videoTxKbps;
  final String? videoInCodec;
  final String? videoInCodecFmtp;
  final int? videoInWidth;
  final int? videoInHeight;
  final double? videoInFps;
  final double? videoRxKbps;
  final int? videoFramesReceived;
  final int? videoFramesDecoded;
  final int? videoKeyFramesDecoded;
  final int? videoPacketsReceived;
  final int? videoPacketsLost;
  final int? remoteRendererWidth;
  final int? remoteRendererHeight;
  final String? qualityLimitationReason;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'timestampUtc': timestampUtc,
        'rttMs': double.parse(rttMs.toStringAsFixed(1)),
        'rxKbps': double.parse(rxKbps.toStringAsFixed(1)),
        'txKbps': double.parse(txKbps.toStringAsFixed(1)),
        'audioRxKbps': double.parse(audioRxKbps.toStringAsFixed(1)),
        'audioTxKbps': double.parse(audioTxKbps.toStringAsFixed(1)),
        'audioPacketsLost': audioPacketsLost,
        'audioJitterMs': double.parse(audioJitterMs.toStringAsFixed(2)),
        if (audioLevel != null)
          'audioLevel': double.parse(audioLevel!.toStringAsFixed(4)),
        if (concealedSamples != null) 'concealedSamples': concealedSamples,
        if (totalSamplesReceived != null)
          'totalSamplesReceived': totalSamplesReceived,
        'localCandidateType':
            CallDiagnosticsService.sanitizeCandidateType(localCandidateType),
        'remoteCandidateType':
            CallDiagnosticsService.sanitizeCandidateType(remoteCandidateType),
        if (audioCodec != null && audioCodec!.isNotEmpty)
          'audioCodec': CallDiagnosticsService.redactSensitiveText(audioCodec!),
        if (audioSampleRate != null && audioSampleRate! > 0)
          'audioSampleRate': audioSampleRate,
        if (videoOutCodec != null && videoOutCodec!.isNotEmpty)
          'videoOutCodec':
              CallDiagnosticsService.redactSensitiveText(videoOutCodec!),
        if (videoOutCodecFmtp != null && videoOutCodecFmtp!.isNotEmpty)
          'videoOutCodecFmtp':
              CallDiagnosticsService.redactSensitiveText(videoOutCodecFmtp!),
        if (videoOutWidth != null && videoOutWidth! > 0)
          'videoOutWidth': videoOutWidth,
        if (videoOutHeight != null && videoOutHeight! > 0)
          'videoOutHeight': videoOutHeight,
        if (videoOutFps != null && videoOutFps! > 0)
          'videoOutFps': double.parse(videoOutFps!.toStringAsFixed(1)),
        if (videoTxKbps != null && videoTxKbps! > 0)
          'videoTxKbps': double.parse(videoTxKbps!.toStringAsFixed(1)),
        if (videoInCodec != null && videoInCodec!.isNotEmpty)
          'videoInCodec':
              CallDiagnosticsService.redactSensitiveText(videoInCodec!),
        if (videoInCodecFmtp != null && videoInCodecFmtp!.isNotEmpty)
          'videoInCodecFmtp':
              CallDiagnosticsService.redactSensitiveText(videoInCodecFmtp!),
        if (videoInWidth != null && videoInWidth! > 0)
          'videoInWidth': videoInWidth,
        if (videoInHeight != null && videoInHeight! > 0)
          'videoInHeight': videoInHeight,
        if (videoInFps != null && videoInFps! > 0)
          'videoInFps': double.parse(videoInFps!.toStringAsFixed(1)),
        if (videoRxKbps != null && videoRxKbps! > 0)
          'videoRxKbps': double.parse(videoRxKbps!.toStringAsFixed(1)),
        if (videoFramesReceived != null)
          'videoFramesReceived': videoFramesReceived,
        if (videoFramesDecoded != null)
          'videoFramesDecoded': videoFramesDecoded,
        if (videoKeyFramesDecoded != null)
          'videoKeyFramesDecoded': videoKeyFramesDecoded,
        if (videoPacketsReceived != null)
          'videoPacketsReceived': videoPacketsReceived,
        if (videoPacketsLost != null) 'videoPacketsLost': videoPacketsLost,
        if (remoteRendererWidth != null)
          'remoteRendererWidth': remoteRendererWidth,
        if (remoteRendererHeight != null)
          'remoteRendererHeight': remoteRendererHeight,
        if (qualityLimitationReason != null &&
            qualityLimitationReason!.isNotEmpty)
          'qualityLimitationReason': CallDiagnosticsService.redactSensitiveText(
            qualityLimitationReason!,
          ),
      };
}

/// Sanitized audio device summary (never includes OS GUIDs, paths, or MACs).
class CallDiagnosticsDeviceSummary {
  const CallDiagnosticsDeviceSummary({
    required this.label,
    required this.isSelected,
  });

  final String label;
  final bool isSelected;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'label': CallDiagnosticsService.redactSensitiveText(label),
        'isSelected': isSelected,
      };
}

/// Snapshot of non-identifying call state retained for diagnostics export.
class CallDiagnosticsStateSnapshot {
  const CallDiagnosticsStateSnapshot({
    this.phase = 'idle',
    this.isVideo = false,
    this.screenSharing = false,
    this.remoteIsScreenSharing = false,
    this.micMuted = false,
    this.speakerphoneOn = false,
    this.networkQuality = 'unknown',
    this.elapsedSeconds = 0,
    this.iceRestartAttempts = 0,
  });

  final String phase;
  final bool isVideo;
  final bool screenSharing;
  final bool remoteIsScreenSharing;
  final bool micMuted;
  final bool speakerphoneOn;
  final String networkQuality;
  final int elapsedSeconds;
  final int iceRestartAttempts;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'phase': phase,
        'isVideo': isVideo,
        'screenSharing': screenSharing,
        'remoteIsScreenSharing': remoteIsScreenSharing,
        'micMuted': micMuted,
        'speakerphoneOn': speakerphoneOn,
        'networkQuality': networkQuality,
        'elapsedSeconds': elapsedSeconds,
        'iceRestartAttempts': iceRestartAttempts,
      };
}

/// Bounded in-memory recorder of sanitized call telemetry & event logs.
///
/// Retains the most recent call's metrics even after hang-up so the user can
/// export diagnostics from Settings right after a test call.
class CallDiagnosticsRecorder {
  CallDiagnosticsRecorder({
    this.maxEvents = 200,
    this.maxSamples = 60,
  });

  /// Shared process-wide recorder updated by the active [CallController].
  static final CallDiagnosticsRecorder global = CallDiagnosticsRecorder();

  final int maxEvents;
  final int maxSamples;

  final ListQueue<String> _events = ListQueue<String>();
  final ListQueue<CallDiagnosticsSample> _samples =
      ListQueue<CallDiagnosticsSample>();

  CallDiagnosticsStateSnapshot _state = const CallDiagnosticsStateSnapshot();
  List<CallDiagnosticsDeviceSummary> _audioInputs = const [];
  List<CallDiagnosticsDeviceSummary> _audioOutputs = const [];
  int _videoInputCount = 0;

  CallDiagnosticsStateSnapshot get state => _state;
  List<String> get events => List<String>.unmodifiable(_events);
  List<CallDiagnosticsSample> get samples =>
      List<CallDiagnosticsSample>.unmodifiable(_samples);
  List<CallDiagnosticsDeviceSummary> get audioInputs => _audioInputs;
  List<CallDiagnosticsDeviceSummary> get audioOutputs => _audioOutputs;
  int get videoInputCount => _videoInputCount;

  /// Records a single log event after strict PII/IP/token redaction.
  void recordEvent(String rawLine, {DateTime? at}) {
    final ts = (at ?? DateTime.now()).toUtc().toIso8601String();
    final sanitized = CallDiagnosticsService.redactSensitiveText(rawLine);
    if (_events.length >= maxEvents) {
      _events.removeFirst();
    }
    _events.addLast('[$ts] $sanitized');
  }

  /// Records a WebRTC stats sample into the bounded rolling history.
  void recordSample(CallDiagnosticsSample sample) {
    if (_samples.length >= maxSamples) {
      _samples.removeFirst();
    }
    _samples.addLast(sample);
  }

  void recordState(CallDiagnosticsStateSnapshot snapshot) {
    _state = snapshot;
  }

  void recordDevices({
    required List<CallDiagnosticsDeviceSummary> audioInputs,
    required List<CallDiagnosticsDeviceSummary> audioOutputs,
    required int videoInputCount,
  }) {
    _audioInputs = List<CallDiagnosticsDeviceSummary>.unmodifiable(audioInputs);
    _audioOutputs =
        List<CallDiagnosticsDeviceSummary>.unmodifiable(audioOutputs);
    _videoInputCount = videoInputCount;
  }

  void clear() {
    _events.clear();
    _samples.clear();
    _state = const CallDiagnosticsStateSnapshot();
    _audioInputs = const [];
    _audioOutputs = const [];
    _videoInputCount = 0;
  }
}

/// Result of exporting a call diagnostics file.
class CallDiagnosticsExportResult {
  const CallDiagnosticsExportResult({
    required this.saved,
    this.cancelled = false,
    this.path,
    this.bytesWritten = 0,
    this.error,
  });

  final bool saved;
  final bool cancelled;
  final String? path;
  final int bytesWritten;
  final String? error;
}

typedef SavePathPicker = Future<String?> Function(String suggestedName);
typedef DiagnosticsFileWriter = Future<void> Function(
  String path,
  String contents,
);

/// Builds and exports privacy-safe call diagnostics files.
///
/// Guarantees ZERO message content, ZERO credentials/tokens, ZERO Matrix
/// user/room/event identifiers, and ZERO IPv4/IPv6/MAC addresses.
class CallDiagnosticsService {
  // Ordered intentionally so structured tokens/URLs/SDP/IPv6 are redacted
  // cleanly before generic IPv4 patterns.
  static final RegExp _urlRe = RegExp(
    r'\b(?:https?|wss?|turns?|stuns?)://[^\s"\x27<>\]\)]+|\b(?:turns?|stuns?):[^\s"\x27<>\]\),;]+',
    caseSensitive: false,
  );
  static final RegExp _bearerRe = RegExp(
    r'\b(?:Bearer|Basic)\s+[A-Za-z0-9._~+/=-]+',
    caseSensitive: false,
  );
  static final RegExp _matrixTokenRe = RegExp(
    r'\b(?:syt|syr|mct|mat)_[A-Za-z0-9._~+/=-]{6,}\b',
  );
  static final RegExp _kvSecretRe = RegExp(
    r'\b(access_token|refresh_token|id_token|token|credential|password|passwd|secret|auth|authorization|ice-pwd|ice-ufrag)\s*([=:])\s*(?:"[^"]*"|\x27[^\x27]*\x27|[^\s,;}\]]+)',
    caseSensitive: false,
  );
  static final RegExp _sdpFingerprintRe = RegExp(
    r'\b(a=fingerprint:[^\s]+)\s+[0-9A-Fa-f:]{16,}',
    caseSensitive: false,
  );
  static final RegExp _sdpCandidateRe = RegExp(
    r'\ba=candidate:[^\r\n]+',
    caseSensitive: false,
  );
  static final RegExp _sdpConnRe = RegExp(
    r'\bc=IN\s+IP[46]\s+[^\s\r\n]+',
    caseSensitive: false,
  );
  static final RegExp _matrixIdRe = RegExp(
    r'(?:(?<=^)|(?<=[\s=:,(\[{"\x27]))[@!][A-Za-z0-9._=/-]+:[A-Za-z0-9.-]+\.[A-Za-z]{2,}(?::\d{1,5})?',
  );
  static final RegExp _matrixEventIdRe = RegExp(
    r'\$[A-Za-z0-9._~+/-]{6,}(?::[A-Za-z0-9.-]+)?',
  );
  static final RegExp _macAddrRe = RegExp(
    r'\b(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b',
  );
  // Matches full IPv6, compressed (::), link-local (%zone), bracketed [v6]:port,
  // and IPv4-mapped (::ffff:1.2.3.4) while avoiding HH:MM:SS timestamps.
  static final RegExp _ipv6BracketedRe = RegExp(
    r'\[(?:[0-9A-Fa-f]{0,4}:){2,7}[0-9A-Fa-f:.]{0,15}(?:%[A-Za-z0-9._-]+)?\](?::\d{1,5})?',
  );
  static final RegExp _ipv6CompressedRe = RegExp(
    r'(?<![A-Za-z0-9_:])(?:[0-9A-Fa-f]{1,4}:){1,6}:(?:[0-9A-Fa-f]{0,4}:){0,5}[0-9A-Fa-f.]{0,15}(?:%[A-Za-z0-9._-]+)?(?![A-Za-z0-9_])|(?<![A-Za-z0-9_:])::(?:[0-9A-Fa-f]{1,4}:){0,5}(?:[0-9A-Fa-f]{1,4}|\d{1,3}(?:\.\d{1,3}){3})(?:%[A-Za-z0-9._-]+)?(?![A-Za-z0-9_])',
  );
  static final RegExp _ipv6FullRe = RegExp(
    r'\b(?:[0-9A-Fa-f]{1,4}:){7}[0-9A-Fa-f]{1,4}(?:%[A-Za-z0-9._-]+)?\b',
  );
  // Strict 4-octet IPv4 (0..255 each) with optional :port — never matches 3-part semver like 1.3.1.
  static final RegExp _ipv4Re = RegExp(
    r'(?<![\d.])(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(?::\d{1,5})?(?![\d.])',
  );

  static String sanitizeCandidateType(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    if (_allowedCandidateTypes.contains(normalized)) {
      return normalized;
    }
    return 'unknown';
  }

  /// Redacts IPs (v4 & v6), MAC addresses, URLs, TURN/STUN URIs, SDP addresses,
  /// Matrix user/room/event IDs, and tokens/credentials from [input].
  static String redactSensitiveText(String input) {
    if (input.isEmpty) return input;
    var out = input;
    out = out.replaceAll(_sdpCandidateRe, 'a=candidate:[REDACTED_CANDIDATE]');
    out = out.replaceAll(_sdpConnRe, 'c=IN [REDACTED_IP]');
    out = out.replaceAllMapped(
      _sdpFingerprintRe,
      (m) => '${m.group(1)} [REDACTED_FINGERPRINT]',
    );
    out = out.replaceAll(_urlRe, '[REDACTED_URL]');
    out = out.replaceAll(_bearerRe, '[REDACTED_TOKEN]');
    out = out.replaceAll(_matrixTokenRe, '[REDACTED_TOKEN]');
    out = out.replaceAllMapped(
      _kvSecretRe,
      (m) => '${m.group(1)}${m.group(2)}[REDACTED_TOKEN]',
    );
    out = out.replaceAll(_matrixIdRe, '[REDACTED_ID]');
    out = out.replaceAll(_matrixEventIdRe, '[REDACTED_EVENT]');
    out = out.replaceAll(_macAddrRe, '[REDACTED_MAC]');
    out = out.replaceAll(_ipv6BracketedRe, '[REDACTED_IP]');
    out = out.replaceAll(_ipv6FullRe, '[REDACTED_IP]');
    out = out.replaceAll(_ipv6CompressedRe, '[REDACTED_IP]');
    out = out.replaceAll(_ipv4Re, '[REDACTED_IP]');
    return out;
  }

  static String _currentPlatformName() {
    if (kIsWeb) return 'web';
    if (Platform.isWindows) return 'windows';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    if (Platform.isLinux) return 'linux';
    return 'unknown';
  }

  static String _currentOsVersion() {
    if (kIsWeb) return 'web';
    try {
      return redactSensitiveText(Platform.operatingSystemVersion);
    } catch (_) {
      return 'unknown';
    }
  }

  static String suggestedFileName({DateTime? now}) {
    final t = (now ?? DateTime.now()).toUtc();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp =
        '${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}';
    return 'brisk-call-diagnostics-$stamp.json';
  }

  /// Builds a pretty-printed JSON diagnostics report with defense-in-depth
  /// redaction across the final serialized payload.
  static String buildReportJson({
    CallDiagnosticsRecorder? recorder,
    DateTime? now,
    String? platformOverride,
    String? osVersionOverride,
  }) {
    final rec = recorder ?? CallDiagnosticsRecorder.global;
    final exportedAt = (now ?? DateTime.now()).toUtc().toIso8601String();
    final platform = platformOverride ?? _currentPlatformName();
    final osVersion = osVersionOverride != null
        ? redactSensitiveText(osVersionOverride)
        : _currentOsVersion();

    final samples = rec.samples;
    final report = <String, dynamic>{
      'schemaVersion': 1,
      'exportedAtUtc': exportedAt,
      'privacyNotice':
          'Contains call audio/video metrics, codec parameters, device labels, and sanitized signaling events only. Excludes message content, tokens, credentials, and IP addresses.',
      'app': <String, dynamic>{
        'name': 'Brisk',
        'version': kBriskAppVersion,
        'platform': platform,
        'osVersion': osVersion,
      },
      'audioConfig': <String, dynamic>{
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
        'highpassFilter': true,
        'sampleRateHz': 48000,
        'channelCount': 1,
        'opusVoiceMaxBitrateBps': CallAudioConfig.voiceMaxBitrateBps,
        'opusVideoMaxBitrateBps': CallAudioConfig.videoCallAudioMaxBitrateBps,
        'opusUseInbandFec': true,
        'opusUseDtx': false,
        'opusMinPtimeMs': 10,
      },
      'callState': rec.state.toJson(),
      'devices': <String, dynamic>{
        'audioInputs': rec.audioInputs.map((d) => d.toJson()).toList(),
        'audioOutputs': rec.audioOutputs.map((d) => d.toJson()).toList(),
        'videoInputsCount': rec.videoInputCount,
      },
      'latestStats': samples.isNotEmpty ? samples.last.toJson() : null,
      'statsHistory': samples.map((s) => s.toJson()).toList(),
      'events': rec.events,
    };

    final encoded = const JsonEncoder.withIndent('  ').convert(report);
    // Final defense-in-depth redaction pass across the entire serialized output.
    return '${redactSensitiveText(encoded)}\n';
  }

  /// Prompts the user for a save location (on desktop) or chooses an app export
  /// directory (on mobile) and writes the sanitized call diagnostics JSON file.
  static Future<CallDiagnosticsExportResult> exportToFile({
    CallDiagnosticsRecorder? recorder,
    SavePathPicker? pickSavePath,
    DiagnosticsFileWriter? writeFile,
    DateTime? now,
    String? platformOverride,
    String? osVersionOverride,
  }) async {
    try {
      final suggested = suggestedFileName(now: now);
      final payload = buildReportJson(
        recorder: recorder,
        now: now,
        platformOverride: platformOverride,
        osVersionOverride: osVersionOverride,
      );

      String? targetPath;
      if (pickSavePath != null) {
        targetPath = await pickSavePath(suggested);
        if (targetPath == null || targetPath.trim().isEmpty) {
          return const CallDiagnosticsExportResult(
            saved: false,
            cancelled: true,
          );
        }
      } else if (!kIsWeb &&
          (Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
        final loc = await getSaveLocation(
          suggestedName: suggested,
          acceptedTypeGroups: const [
            XTypeGroup(
              label: 'JSON',
              extensions: ['json'],
              mimeTypes: ['application/json'],
            ),
          ],
        );
        if (loc == null || loc.path.trim().isEmpty) {
          return const CallDiagnosticsExportResult(
            saved: false,
            cancelled: true,
          );
        }
        targetPath = loc.path;
      } else if (!kIsWeb) {
        Directory? dir;
        try {
          dir = await getExternalStorageDirectory();
        } catch (_) {}
        dir ??= await getApplicationDocumentsDirectory();
        targetPath = '${dir.path}/$suggested';
      } else {
        return const CallDiagnosticsExportResult(
          saved: false,
          error: 'File export is not supported on web.',
        );
      }

      if (writeFile != null) {
        await writeFile(targetPath, payload);
      } else {
        final file = File(targetPath);
        await file.parent.create(recursive: true);
        await file.writeAsString(payload, flush: true);
      }

      return CallDiagnosticsExportResult(
        saved: true,
        path: targetPath,
        bytesWritten: utf8.encode(payload).length,
      );
    } catch (e) {
      return CallDiagnosticsExportResult(
        saved: false,
        error: redactSensitiveText(e.toString()),
      );
    }
  }
}

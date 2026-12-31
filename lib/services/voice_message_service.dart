import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart' as ap;
import 'package:flutter/foundation.dart';
import 'package:record/record.dart' as rec;

import 'secure_media_temp.dart';

/// Recording lifecycle status for [VoiceMessageService].
enum VoiceRecordingStatus { idle, recording, paused }

/// Playback lifecycle status for a single voice message track.
enum VoicePlaybackStatus { idle, loading, playing, paused, completed, error }

/// Raw microphone amplitude reading in dBFS (`<= 0.0`, typically `-60..0`).
@immutable
class VoiceAmplitudeSample {
  const VoiceAmplitudeSample({
    required this.currentDbfs,
    required this.maxDbfs,
  });

  final double currentDbfs;
  final double maxDbfs;
}

/// Completed voice note ready for upload via Matrix (`m.audio` / `org.matrix.msc3245.voice`).
@immutable
class RecordedVoiceNote {
  const RecordedVoiceNote({
    required this.bytes,
    required this.duration,
    required this.waveform,
    required this.filename,
    this.mimeType = 'audio/mp4',
    this.tempFilePath,
  });

  final Uint8List bytes;
  final Duration duration;

  /// Normalized `[0.0, 1.0]` waveform bars suitable for UI rendering or
  /// scaling to Matrix MSC1767 `[0..1024]` integers.
  final List<double> waveform;
  final String filename;
  final String mimeType;

  /// Non-null only when caller opted out of immediate post-read temp scrub.
  final String? tempFilePath;

  /// Converts [waveform] into MSC1767 integer samples in `[0..1024]`.
  List<int> toMatrixWaveform() => waveform
      .map((v) => (v.clamp(0.0, 1.0) * 1024).round())
      .toList(growable: false);
}

/// Injectable recorder backend so unit and widget tests run deterministically
/// without real microphone hardware.
abstract class VoiceRecorderBackend {
  Future<bool> hasPermission({bool request = true});

  Future<void> start({
    required String path,
    int bitRate = 64000,
    int sampleRate = 44100,
  });

  Future<void> pause();

  Future<void> resume();

  Future<String?> stop();

  Future<void> cancel();

  Future<VoiceAmplitudeSample> getAmplitude();

  Future<void> dispose();
}

/// Production recorder backend backed by `package:record` using AAC-LC `.m4a`
/// for universal macOS, Android, iOS, and Windows compatibility.
class RecordVoiceRecorderBackend implements VoiceRecorderBackend {
  RecordVoiceRecorderBackend({rec.AudioRecorder? recorder})
      : _recorder = recorder;

  rec.AudioRecorder? _recorder;

  rec.AudioRecorder _ensureRecorder() => _recorder ??= rec.AudioRecorder();

  @override
  Future<bool> hasPermission({bool request = true}) =>
      _ensureRecorder().hasPermission(request: request);

  @override
  Future<void> start({
    required String path,
    int bitRate = 64000,
    int sampleRate = 44100,
  }) async {
    await _ensureRecorder().start(
      rec.RecordConfig(
        encoder: rec.AudioEncoder.aacLc,
        bitRate: bitRate,
        sampleRate: sampleRate,
        numChannels: 1,
      ),
      path: path,
    );
  }

  @override
  Future<void> pause() => _ensureRecorder().pause();

  @override
  Future<void> resume() => _ensureRecorder().resume();

  @override
  Future<String?> stop() async {
    final r = _recorder;
    if (r == null) return null;
    return r.stop();
  }

  @override
  Future<void> cancel() async {
    final r = _recorder;
    if (r == null) return;
    await r.cancel();
  }

  @override
  Future<VoiceAmplitudeSample> getAmplitude() async {
    final amp = await _ensureRecorder().getAmplitude();
    return VoiceAmplitudeSample(
      currentDbfs: amp.current,
      maxDbfs: amp.max,
    );
  }

  @override
  Future<void> dispose() async {
    final r = _recorder;
    _recorder = null;
    if (r != null) {
      await r.dispose();
    }
  }
}

/// Injectable inline audio player backend so unit and widget tests run
/// deterministically without native audio output hardware.
abstract class VoicePlayerBackend {
  Stream<Duration> get onPositionChanged;

  Stream<Duration> get onDurationChanged;

  Stream<void> get onPlayerComplete;

  Future<void> setSourceFile(String path, {String? mimeType});

  Future<void> play();

  Future<void> pause();

  Future<void> stop();

  Future<void> seek(Duration position);

  Future<void> setPlaybackRate(double rate);

  Future<void> dispose();
}

/// Production inline audio player backend backed by `package:audioplayers`.
class AudioPlayersVoiceBackend implements VoicePlayerBackend {
  AudioPlayersVoiceBackend({ap.AudioPlayer? player})
      : _player = player ?? ap.AudioPlayer();

  final ap.AudioPlayer _player;

  @override
  Stream<Duration> get onPositionChanged => _player.onPositionChanged;

  @override
  Stream<Duration> get onDurationChanged => _player.onDurationChanged;

  @override
  Stream<void> get onPlayerComplete => _player.onPlayerComplete;

  @override
  Future<void> setSourceFile(String path, {String? mimeType}) async {
    await _player.setReleaseMode(ap.ReleaseMode.stop);
    await _player.setSourceDeviceFile(path, mimeType: mimeType);
  }

  @override
  Future<void> play() => _player.resume();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setPlaybackRate(double rate) => _player.setPlaybackRate(rate);

  @override
  Future<void> dispose() => _player.dispose();
}

/// Immutable UI snapshot for one inline voice message player.
@immutable
class VoicePlayerTrackState {
  const VoicePlayerTrackState({
    required this.messageId,
    required this.status,
    required this.position,
    required this.duration,
    required this.playbackSpeed,
    this.errorMessage,
  });

  final String messageId;
  final VoicePlaybackStatus status;
  final Duration position;
  final Duration duration;
  final double playbackSpeed;
  final String? errorMessage;

  bool get isPlaying => status == VoicePlaybackStatus.playing;
  bool get isLoading => status == VoicePlaybackStatus.loading;

  double get progress {
    final totalMs = duration.inMilliseconds;
    if (totalMs <= 0) return 0.0;
    return (position.inMilliseconds / totalMs).clamp(0.0, 1.0);
  }

  VoicePlayerTrackState copyWith({
    VoicePlaybackStatus? status,
    Duration? position,
    Duration? duration,
    double? playbackSpeed,
    String? errorMessage,
    bool clearError = false,
  }) =>
      VoicePlayerTrackState(
        messageId: messageId,
        status: status ?? this.status,
        position: position ?? this.position,
        duration: duration ?? this.duration,
        playbackSpeed: playbackSpeed ?? this.playbackSpeed,
        errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      );
}

class _ActivePlayerSlot {
  _ActivePlayerSlot({
    required this.messageId,
    required this.accountId,
    required this.roomId,
    required this.backend,
    required this.tempFilePath,
    required this.state,
  });

  final String messageId;
  final String accountId;
  final String roomId;
  final VoicePlayerBackend backend;
  final String tempFilePath;
  VoicePlayerTrackState state;
  StreamSubscription<Duration>? positionSub;
  StreamSubscription<Duration>? durationSub;
  StreamSubscription<void>? completeSub;

  Future<void> cancelSubscriptions() async {
    await positionSub?.cancel();
    await durationSub?.cancel();
    await completeSub?.cancel();
    positionSub = null;
    durationSub = null;
    completeSub = null;
  }
}

/// Coordinates voice note recording (`record`) and single-active inline
/// playback (`audioplayers`), keeping all decrypted or recorded temp audio
/// files strictly ephemeral via [SecureMediaTempRegistry].
class VoiceMessageService extends ChangeNotifier {
  VoiceMessageService({
    VoiceRecorderBackend? recorderBackend,
    VoicePlayerBackend Function()? playerBackendFactory,
    SecureMediaTempRegistry? tempRegistry,
    Duration amplitudePollInterval = const Duration(milliseconds: 90),
    Duration timerTickInterval = const Duration(milliseconds: 100),
    DateTime Function()? clock,
  })  : _recorder = recorderBackend ?? RecordVoiceRecorderBackend(),
        _playerBackendFactory =
            playerBackendFactory ?? (() => AudioPlayersVoiceBackend()),
        _tempRegistry = tempRegistry ?? SecureMediaTempRegistry.instance,
        _amplitudePollInterval = amplitudePollInterval,
        _timerTickInterval = timerTickInterval,
        _clock = clock ?? DateTime.now;

  /// Supported playback speed steps (`1×` -> `1.5×` -> `2×` -> `1×`).
  static const List<double> playbackSpeeds = <double>[1.0, 1.5, 2.0];

  /// Computes the next playback speed in the `1.0 -> 1.5 -> 2.0 -> 1.0` cycle.
  static double nextPlaybackSpeed(double current) {
    for (var i = 0; i < playbackSpeeds.length; i++) {
      if ((playbackSpeeds[i] - current).abs() < 0.05) {
        return playbackSpeeds[(i + 1) % playbackSpeeds.length];
      }
    }
    return playbackSpeeds.first;
  }

  /// Normalizes a microphone dBFS reading (typically `-60..0`) into `[0.08, 1.0]`.
  static double normalizeDbfs(double dbfs) {
    if (dbfs.isNaN || dbfs.isInfinite) return 0.08;
    const minDb = -60.0;
    const maxDb = 0.0;
    final clamped = dbfs.clamp(minDb, maxDb);
    final linear = (clamped - minDb) / (maxDb - minDb);
    // Gentle power curve so normal speech reads clearly without clipping.
    final curved = math.pow(linear, 1.35).toDouble();
    return (0.08 + curved * 0.92).clamp(0.08, 1.0);
  }

  /// Resamples [samples] to [targetBars] normalized bars in `[0.08, 1.0]`.
  static List<double> normalizeWaveform(
    List<double> samples, {
    int targetBars = 36,
  }) {
    if (targetBars <= 0) return const <double>[];
    if (samples.isEmpty) {
      return List<double>.filled(targetBars, 0.14);
    }
    final sanitized = samples
        .map((v) => v.isNaN || v.isInfinite ? 0.08 : v.clamp(0.08, 1.0))
        .toList(growable: false);
    if (sanitized.length == targetBars) {
      return sanitized;
    }
    if (sanitized.length < targetBars) {
      return List<double>.generate(targetBars, (i) {
        final mapped = (i * sanitized.length) ~/ targetBars;
        return sanitized[mapped.clamp(0, sanitized.length - 1)];
      });
    }
    // Downsample by peak-weighted bucket average for crisp voice silhouettes.
    final bucketSize = sanitized.length / targetBars;
    return List<double>.generate(targetBars, (i) {
      final start = (i * bucketSize).floor();
      final end = math.min(sanitized.length, ((i + 1) * bucketSize).ceil());
      if (start >= end) return sanitized[start.clamp(0, sanitized.length - 1)];
      var sum = 0.0;
      var peak = 0.0;
      for (var j = start; j < end; j++) {
        final v = sanitized[j];
        sum += v;
        if (v > peak) peak = v;
      }
      final avg = sum / (end - start);
      return (avg * 0.5 + peak * 0.5).clamp(0.08, 1.0);
    });
  }

  final VoiceRecorderBackend _recorder;
  final VoicePlayerBackend Function() _playerBackendFactory;
  final SecureMediaTempRegistry _tempRegistry;
  final Duration _amplitudePollInterval;
  final Duration _timerTickInterval;
  final DateTime Function() _clock;

  // --- Recording state ---
  VoiceRecordingStatus _recordingStatus = VoiceRecordingStatus.idle;
  bool _isRecordingLocked = false;
  String? _recordingTempPath;
  Duration _accumulatedRecordDuration = Duration.zero;
  DateTime? _recordingSegmentStartedAt;
  final List<double> _liveWaveform = <double>[];
  Timer? _amplitudeTimer;
  Timer? _durationTimer;
  String? _lastRecorderError;
  bool _disposed = false;

  // --- Playback state ---
  final Map<String, _ActivePlayerSlot> _players = <String, _ActivePlayerSlot>{};
  String? _activePlayerId;
  double _playbackSpeed = 1.0;

  VoiceRecordingStatus get recordingStatus => _recordingStatus;
  bool get isRecording => _recordingStatus == VoiceRecordingStatus.recording;
  bool get isRecordingPaused => _recordingStatus == VoiceRecordingStatus.paused;
  bool get isRecordingActive => _recordingStatus != VoiceRecordingStatus.idle;
  bool get isRecordingLocked => _isRecordingLocked;
  String? get lastRecorderError => _lastRecorderError;

  /// Current elapsed recording duration (pauses cleanly when recording is paused).
  Duration get recordingDuration {
    if (_recordingStatus == VoiceRecordingStatus.idle) return Duration.zero;
    if (_recordingStatus == VoiceRecordingStatus.paused ||
        _recordingSegmentStartedAt == null) {
      return _accumulatedRecordDuration;
    }
    final delta = _clock().difference(_recordingSegmentStartedAt!);
    return _accumulatedRecordDuration + (delta.isNegative ? Duration.zero : delta);
  }

  /// Recent normalized live waveform bars `[0.08, 1.0]` for the recorder bar.
  List<double> get liveWaveform => List<double>.unmodifiable(_liveWaveform);

  /// Currently active voice message id (playing or most recently played).
  String? get activePlayerId => _activePlayerId;

  /// Current playback speed (`1.0`, `1.5`, or `2.0`).
  double get playbackSpeed => _playbackSpeed;

  /// Exposes the registry used for ephemeral files.
  SecureMediaTempRegistry get tempRegistry => _tempRegistry;

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  // ===========================================================================
  // Voice Recording
  // ===========================================================================

  /// Starts a new AAC-LC `.m4a` recording inside [SecureMediaTempRegistry].
  /// Returns `false` if microphone permission was denied or startup failed.
  Future<bool> startRecording({
    String accountId = 'local',
    String roomId = 'draft',
  }) async {
    if (_disposed || isRecordingActive) return false;
    _lastRecorderError = null;

    // Pause any active inline voice playback before capturing microphone audio.
    if (_activePlayerId != null) {
      await pause(_activePlayerId!);
    }

    try {
      final permitted = await _recorder.hasPermission(request: true);
      if (!permitted) {
        _lastRecorderError = 'permission_denied';
        _safeNotify();
        return false;
      }

      final tempFile = await _tempRegistry.allocateEphemeralPath(
        accountId: accountId,
        roomId: roomId,
        filename: 'voice_${_clock().millisecondsSinceEpoch}.m4a',
        extension: 'm4a',
      );
      _recordingTempPath = tempFile.path;
      await _recorder.start(path: tempFile.path);

      _recordingStatus = VoiceRecordingStatus.recording;
      _isRecordingLocked = false;
      _accumulatedRecordDuration = Duration.zero;
      _recordingSegmentStartedAt = _clock();
      _liveWaveform.clear();
      _startRecordingTimers();
      _safeNotify();
      return true;
    } catch (e) {
      _lastRecorderError = 'start_failed';
      final path = _recordingTempPath;
      _recordingTempPath = null;
      await _tempRegistry.disposeFile(path);
      _resetRecordingState();
      _safeNotify();
      return false;
    }
  }

  /// Locks the active recording for hands-free capture (pause/resume/send).
  void lockRecording() {
    if (!isRecordingActive || _isRecordingLocked) return;
    _isRecordingLocked = true;
    _safeNotify();
  }

  /// Pauses an active recording session.
  Future<void> pauseRecording() async {
    if (_recordingStatus != VoiceRecordingStatus.recording) return;
    if (_recordingSegmentStartedAt != null) {
      final delta = _clock().difference(_recordingSegmentStartedAt!);
      if (!delta.isNegative) {
        _accumulatedRecordDuration += delta;
      }
      _recordingSegmentStartedAt = null;
    }
    _stopRecordingTimers();
    try {
      await _recorder.pause();
    } catch (_) {
      // Keep UI state consistent even if platform ignores duplicate pause.
    }
    _recordingStatus = VoiceRecordingStatus.paused;
    _safeNotify();
  }

  /// Resumes a paused recording session.
  Future<void> resumeRecording() async {
    if (_recordingStatus != VoiceRecordingStatus.paused) return;
    try {
      await _recorder.resume();
    } catch (_) {
      return;
    }
    _recordingStatus = VoiceRecordingStatus.recording;
    _recordingSegmentStartedAt = _clock();
    _startRecordingTimers();
    _safeNotify();
  }

  /// Cancels the active recording and immediately scrubs & deletes its temp file.
  Future<void> cancelRecording() async {
    if (!isRecordingActive && _recordingTempPath == null) return;
    _stopRecordingTimers();
    final path = _recordingTempPath;
    _recordingTempPath = null;
    try {
      await _recorder.cancel();
    } catch (_) {
      // Always proceed with temp cleanup.
    }
    await _tempRegistry.disposeFile(path);
    _resetRecordingState();
    _safeNotify();
  }

  /// Stops recording, reads the recorded AAC bytes into memory, normalizes the
  /// waveform, and scrubs the ephemeral recording file immediately when
  /// [scrubTempAfterRead] is `true` (default).
  Future<RecordedVoiceNote?> stopAndCollectRecording({
    bool scrubTempAfterRead = true,
    int waveformBars = 36,
  }) async {
    if (!isRecordingActive) return null;
    final totalDuration = recordingDuration;
    final capturedWaveform = normalizeWaveform(
      _liveWaveform,
      targetBars: waveformBars,
    );
    _stopRecordingTimers();

    final allocatedPath = _recordingTempPath;
    _recordingTempPath = null;

    String? outputPath;
    try {
      outputPath = await _recorder.stop();
    } catch (_) {
      outputPath = allocatedPath;
    }

    final resolvedPath =
        (outputPath != null && outputPath.isNotEmpty) ? outputPath : allocatedPath;
    _resetRecordingState();
    _safeNotify();

    if (resolvedPath == null || resolvedPath.isEmpty) {
      await _tempRegistry.disposeFile(allocatedPath);
      return null;
    }

    Uint8List bytes = Uint8List(0);
    final file = File(resolvedPath);
    if (await file.exists()) {
      bytes = await file.readAsBytes();
    }

    if (scrubTempAfterRead) {
      await _tempRegistry.disposeFile(resolvedPath);
      if (allocatedPath != null && allocatedPath != resolvedPath) {
        await _tempRegistry.disposeFile(allocatedPath);
      }
    } else if (allocatedPath != null && allocatedPath != resolvedPath) {
      await _tempRegistry.disposeFile(allocatedPath);
    }

    final leaf = resolvedPath.split(Platform.pathSeparator).last;
    return RecordedVoiceNote(
      bytes: bytes,
      duration: totalDuration,
      waveform: capturedWaveform,
      filename: leaf.endsWith('.m4a') ? leaf : 'voice_message.m4a',
      mimeType: 'audio/mp4',
      tempFilePath: scrubTempAfterRead ? null : resolvedPath,
    );
  }

  /// Manually records one amplitude sample (also exposed for deterministic tests).
  @visibleForTesting
  Future<void> sampleAmplitudeNow() async {
    if (_recordingStatus != VoiceRecordingStatus.recording || _disposed) return;
    try {
      final amp = await _recorder.getAmplitude();
      _liveWaveform.add(normalizeDbfs(amp.currentDbfs));
      if (_liveWaveform.length > 240) {
        _liveWaveform.removeAt(0);
      }
      _safeNotify();
    } catch (_) {
      // Ignore transient platform amplitude polling errors.
    }
  }

  void _startRecordingTimers() {
    _stopRecordingTimers();
    _amplitudeTimer = Timer.periodic(_amplitudePollInterval, (_) {
      unawaited(sampleAmplitudeNow());
    });
    _durationTimer = Timer.periodic(_timerTickInterval, (_) {
      if (_recordingStatus == VoiceRecordingStatus.recording) {
        _safeNotify();
      }
    });
  }

  void _stopRecordingTimers() {
    _amplitudeTimer?.cancel();
    _amplitudeTimer = null;
    _durationTimer?.cancel();
    _durationTimer = null;
  }

  void _resetRecordingState() {
    _recordingStatus = VoiceRecordingStatus.idle;
    _isRecordingLocked = false;
    _accumulatedRecordDuration = Duration.zero;
    _recordingSegmentStartedAt = null;
    _liveWaveform.clear();
  }

  // ===========================================================================
  // Inline Voice Playback (Single-Active Coordination)
  // ===========================================================================

  /// Returns the current [VoicePlayerTrackState] for [messageId].
  VoicePlayerTrackState stateFor(
    String messageId, {
    Duration fallbackDuration = Duration.zero,
  }) {
    final slot = _players[messageId];
    if (slot != null) {
      return slot.state;
    }
    return VoicePlayerTrackState(
      messageId: messageId,
      status: VoicePlaybackStatus.idle,
      position: Duration.zero,
      duration: fallbackDuration,
      playbackSpeed: _playbackSpeed,
    );
  }

  /// Toggles play/pause for [messageId]. Starting playback on [messageId]
  /// automatically pauses any other currently playing voice message.
  Future<void> togglePlay({
    required String messageId,
    required Future<Uint8List> Function() loadBytes,
    required String accountId,
    required String roomId,
    String? mimeType,
    String? extension,
    Duration? knownDuration,
  }) async {
    if (_disposed) return;

    final existing = _players[messageId];
    if (existing != null) {
      if (existing.state.status == VoicePlaybackStatus.playing) {
        await pause(messageId);
        return;
      }
      if (existing.state.status == VoicePlaybackStatus.loading) {
        return;
      }

      await _pauseOtherActivePlayer(exceptId: messageId);
      if (existing.state.status == VoicePlaybackStatus.completed) {
        await existing.backend.seek(Duration.zero);
        existing.state = existing.state.copyWith(position: Duration.zero);
      }
      await existing.backend.setPlaybackRate(_playbackSpeed);
      await existing.backend.play();
      _activePlayerId = messageId;
      existing.state = existing.state.copyWith(
        status: VoicePlaybackStatus.playing,
        playbackSpeed: _playbackSpeed,
        clearError: true,
      );
      _safeNotify();
      return;
    }

    // Pause any previously playing voice message first.
    await _pauseOtherActivePlayer(exceptId: messageId);

    // Prepare a loading slot so UI shows spinner immediately.
    final backend = _playerBackendFactory();
    final placeholder = _ActivePlayerSlot(
      messageId: messageId,
      accountId: accountId,
      roomId: roomId,
      backend: backend,
      tempFilePath: '',
      state: VoicePlayerTrackState(
        messageId: messageId,
        status: VoicePlaybackStatus.loading,
        position: Duration.zero,
        duration: knownDuration ?? Duration.zero,
        playbackSpeed: _playbackSpeed,
      ),
    );
    _players[messageId] = placeholder;
    _activePlayerId = messageId;
    _safeNotify();

    String? tempPath;
    try {
      final bytes = await loadBytes();
      if (_disposed || _players[messageId] != placeholder) {
        await backend.dispose();
        return;
      }
      final tempFile = await _tempRegistry.writeEphemeralBytes(
        bytes: bytes,
        accountId: accountId,
        roomId: roomId,
        filename: 'voice_play.m4a',
        extension: extension ?? _extensionFromMime(mimeType) ?? 'm4a',
      );
      tempPath = tempFile.path;

      if (_disposed || _players[messageId] != placeholder) {
        await backend.dispose();
        await _tempRegistry.disposeFile(tempPath);
        return;
      }

      final slot = _ActivePlayerSlot(
        messageId: messageId,
        accountId: accountId,
        roomId: roomId,
        backend: backend,
        tempFilePath: tempPath,
        state: placeholder.state,
      );
      _players[messageId] = slot;

      slot.positionSub = backend.onPositionChanged.listen((pos) {
        if (_disposed || _players[messageId] != slot) return;
        slot.state = slot.state.copyWith(position: pos);
        _safeNotify();
      });
      slot.durationSub = backend.onDurationChanged.listen((dur) {
        if (_disposed || _players[messageId] != slot) return;
        if (dur > Duration.zero) {
          slot.state = slot.state.copyWith(duration: dur);
          _safeNotify();
        }
      });
      slot.completeSub = backend.onPlayerComplete.listen((_) {
        if (_disposed || _players[messageId] != slot) return;
        slot.state = slot.state.copyWith(
          status: VoicePlaybackStatus.completed,
          position: slot.state.duration,
        );
        _safeNotify();
      });

      await backend.setSourceFile(
        tempPath,
        mimeType: mimeType ?? 'audio/mp4',
      );
      await backend.setPlaybackRate(_playbackSpeed);
      await backend.play();

      slot.state = slot.state.copyWith(
        status: VoicePlaybackStatus.playing,
        playbackSpeed: _playbackSpeed,
        clearError: true,
      );
      _activePlayerId = messageId;
      _safeNotify();
    } catch (e) {
      await _tempRegistry.disposeFile(tempPath);
      await backend.dispose();
      if (_players[messageId] == placeholder) {
        _players.remove(messageId);
      } else {
        final current = _players[messageId];
        if (current != null) {
          await current.cancelSubscriptions();
          _players.remove(messageId);
        }
      }
      if (_activePlayerId == messageId) {
        _activePlayerId = null;
      }
      // Record transient error state in an unbacked error entry? Better: keep
      // a lightweight error slot with no temp file so bubble shows feedback.
      _errorStates[messageId] = VoicePlayerTrackState(
        messageId: messageId,
        status: VoicePlaybackStatus.error,
        position: Duration.zero,
        duration: knownDuration ?? Duration.zero,
        playbackSpeed: _playbackSpeed,
        errorMessage: 'playback_failed',
      );
      _safeNotify();
    }
  }

  final Map<String, VoicePlayerTrackState> _errorStates =
      <String, VoicePlayerTrackState>{};

  /// Returns track state including any transient playback error state.
  VoicePlayerTrackState trackStateFor(
    String messageId, {
    Duration fallbackDuration = Duration.zero,
  }) {
    final slot = _players[messageId];
    if (slot != null) return slot.state;
    final err = _errorStates[messageId];
    if (err != null) return err;
    return VoicePlayerTrackState(
      messageId: messageId,
      status: VoicePlaybackStatus.idle,
      position: Duration.zero,
      duration: fallbackDuration,
      playbackSpeed: _playbackSpeed,
    );
  }

  Future<void> _pauseOtherActivePlayer({required String exceptId}) async {
    final currentId = _activePlayerId;
    if (currentId == null || currentId == exceptId) return;
    await pause(currentId);
  }

  /// Pauses playback for [messageId] if currently playing.
  Future<void> pause(String messageId) async {
    final slot = _players[messageId];
    if (slot == null) return;
    if (slot.state.status != VoicePlaybackStatus.playing) return;
    try {
      await slot.backend.pause();
    } catch (_) {
      // Best-effort pause.
    }
    slot.state = slot.state.copyWith(status: VoicePlaybackStatus.paused);
    _safeNotify();
  }

  /// Seeks/scrubs [messageId] to [position] (clamped to `[0, duration]`).
  Future<void> seek(String messageId, Duration position) async {
    final slot = _players[messageId];
    if (slot == null) return;
    final total = slot.state.duration;
    var clamped = position.isNegative ? Duration.zero : position;
    if (total > Duration.zero && clamped > total) {
      clamped = total;
    }
    await slot.backend.seek(clamped);
    slot.state = slot.state.copyWith(
      position: clamped,
      status: slot.state.status == VoicePlaybackStatus.completed
          ? VoicePlaybackStatus.paused
          : slot.state.status,
    );
    _safeNotify();
  }

  /// Cycles playback speed `1.0x -> 1.5x -> 2.0x -> 1.0x` and applies it to
  /// all loaded players immediately.
  Future<double> cyclePlaybackSpeed({String? messageId}) async {
    _playbackSpeed = nextPlaybackSpeed(_playbackSpeed);
    for (final slot in _players.values) {
      slot.state = slot.state.copyWith(playbackSpeed: _playbackSpeed);
      if (slot.tempFilePath.isNotEmpty) {
        try {
          await slot.backend.setPlaybackRate(_playbackSpeed);
        } catch (_) {
          // Some backends only apply playback rate after play() starts.
        }
      }
    }
    _safeNotify();
    return _playbackSpeed;
  }

  /// Disposes the player for [messageId] and immediately scrubs & deletes its
  /// ephemeral decrypted audio file from [SecureMediaTempRegistry].
  Future<void> disposePlayer(String messageId) async {
    _errorStates.remove(messageId);
    final slot = _players.remove(messageId);
    if (slot == null) return;
    if (_activePlayerId == messageId) {
      _activePlayerId = null;
    }
    await slot.cancelSubscriptions();
    try {
      await slot.backend.stop();
    } catch (_) {}
    try {
      await slot.backend.dispose();
    } catch (_) {}
    await _tempRegistry.disposeFile(slot.tempFilePath);
    _safeNotify();
  }

  /// Disposes all players associated with [roomId] and scrubs every ephemeral
  /// file for that room (call on room exit).
  Future<void> scrubRoom(String roomId, {String? accountId}) async {
    final ids = _players.values
        .where(
          (slot) =>
              slot.roomId == roomId &&
              (accountId == null || slot.accountId == accountId),
        )
        .map((s) => s.messageId)
        .toList(growable: false);
    for (final id in ids) {
      await disposePlayer(id);
    }
    await _tempRegistry.scrubRoom(roomId, accountId: accountId);
  }

  /// Disposes all players, cancels any active recording, and scrubs all temp
  /// files managed by this service.
  Future<void> disposeAll() async {
    _stopRecordingTimers();
    if (_recordingTempPath != null || isRecordingActive) {
      await cancelRecording();
    }
    final ids = _players.keys.toList(growable: false);
    for (final id in ids) {
      await disposePlayer(id);
    }
    _errorStates.clear();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _stopRecordingTimers();
    final recPath = _recordingTempPath;
    _recordingTempPath = null;
    final slots = _players.values.toList(growable: false);
    _players.clear();
    _errorStates.clear();
    _activePlayerId = null;

    unawaited(() async {
      try {
        await _recorder.dispose();
      } catch (_) {}
      await _tempRegistry.disposeFile(recPath);
      for (final slot in slots) {
        await slot.cancelSubscriptions();
        try {
          await slot.backend.dispose();
        } catch (_) {}
        await _tempRegistry.disposeFile(slot.tempFilePath);
      }
    }());
    super.dispose();
  }

  static String? _extensionFromMime(String? mimeType) {
    if (mimeType == null) return null;
    final lower = mimeType.toLowerCase().split(';').first.trim();
    return switch (lower) {
      'audio/mp4' || 'audio/m4a' || 'audio/x-m4a' || 'audio/aac' => 'm4a',
      'audio/ogg' || 'audio/opus' => 'ogg',
      'audio/mpeg' || 'audio/mp3' => 'mp3',
      'audio/wav' || 'audio/x-wav' => 'wav',
      'audio/webm' => 'webm',
      _ => null,
    };
  }
}

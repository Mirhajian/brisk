import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/mini_window_service.dart';
import '../platform/notification_service.dart';
import '../platform/sound_service.dart';
import 'audio_device_utils.dart';
import 'call_audio_config.dart';
import 'call_diagnostics_service.dart';
import 'call_history_store.dart';
import 'call_models.dart';
import 'call_signaling_utils.dart';
import 'matrix_service.dart';

enum CallGridMode { smart, grid, spotlight }

class CallReactionBurst {
  const CallReactionBurst({
    required this.id,
    required this.emoji,
    required this.horizontalFraction,
    required this.swayAmplitude,
    required this.createdAt,
    this.senderLabel,
    this.isLocal = true,
  });

  final String id;
  final String emoji;
  final double horizontalFraction;
  final double swayAmplitude;
  final DateTime createdAt;
  final String? senderLabel;
  final bool isLocal;
}

class CallController extends ChangeNotifier with WidgetsBindingObserver {
  CallController({
    required this.matrixService,
    required this.miniWindowService,
    SoundService? soundService,
    NotificationService? notificationService,
    this.accountLabelProvider,
    this.ringtoneProvider,
    this.soundEnabledProvider,
    this.notificationsEnabledProvider,
    this.hideNotificationsProvider,
    this.onCallRecorded,
    this.onCallEnded,
    this.fallbackStun = 'stun:example.org:3478',
    this.nowMsProvider,
    this.enumerateDevicesOverride,
    this.getUserMediaOverride,
    this.selectAudioInputNativeOverride,
    this.selectAudioOutputNativeOverride,
    this.listNativeAudioDevicesOverride,
    this.createPeerConnectionOverride,
    this.platformOverride,
    this.enablePlatformAudioSession = true,
    this.bindMediaDeviceChanges = true,
    this.prefsProvider,
    CallDiagnosticsRecorder? diagnosticsRecorder,
  })  : soundService = soundService ?? SoundService(),
        notificationService = notificationService ?? NotificationService(),
        diagnosticsRecorder =
            diagnosticsRecorder ?? CallDiagnosticsRecorder.global {
    _signalSub = matrixService.callSignalStream.listen(_enqueueSignal);
    miniWindowService.setActionHandler(_handleMiniAction);
    WidgetsBinding.instance.addObserver(this);
    _devicePrefsLoadFuture = _loadDevicePreferences();
    if (bindMediaDeviceChanges) {
      _bindDeviceChangeListener();
    }
  }

  static const String _kPrefAudioInputId = 'brisk.call.preferred_audio_input_id';
  static const String _kPrefAudioInputLabel = 'brisk.call.preferred_audio_input_label';
  static const String _kPrefAudioOutputId = 'brisk.call.preferred_audio_output_id';
  static const String _kPrefAudioOutputLabel = 'brisk.call.preferred_audio_output_label';
  static const String _kPrefVideoInputId = 'brisk.call.preferred_video_input_id';
  static const String _kPrefVideoInputLabel = 'brisk.call.preferred_video_input_label';

  static const int _maxSeenEventIds = 512;
  static const int _maxEndedCallIds = 256;
  static const int _staleCallTimeoutMs = 75000;
  static const int _maxIceRestartAttempts = 3;
  static const int _iceRestartCooldownMs = 4000;

  final MatrixService matrixService;
  final MiniWindowService miniWindowService;
  final SoundService soundService;
  final NotificationService notificationService;
  final CallDiagnosticsRecorder diagnosticsRecorder;
  final String Function()? accountLabelProvider;
  final BriskRingtone Function()? ringtoneProvider;
  final bool Function()? soundEnabledProvider;
  final bool Function()? notificationsEnabledProvider;
  final bool Function()? hideNotificationsProvider;
  final void Function(CallHistoryEntry entry)? onCallRecorded;
  final void Function(String roomId, String? callId)? onCallEnded;
  final String fallbackStun;
  final int Function()? nowMsProvider;
  final Future<List<MediaDeviceInfo>> Function()? enumerateDevicesOverride;
  final Future<MediaStream> Function(Map<String, dynamic> constraints)?
      getUserMediaOverride;
  final Future<void> Function(String deviceId)? selectAudioInputNativeOverride;
  final Future<void> Function(String deviceId)? selectAudioOutputNativeOverride;
  final Future<List<NativeAudioDeviceMeta>> Function()?
      listNativeAudioDevicesOverride;
  final Future<RTCPeerConnection> Function(Map<String, dynamic> configuration)?
      createPeerConnectionOverride;
  final CallAudioPlatform? platformOverride;
  final bool enablePlatformAudioSession;
  final bool bindMediaDeviceChanges;
  final Future<SharedPreferences> Function()? prefsProvider;

  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();
  final RTCVideoRenderer screenRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteScreenRenderer = RTCVideoRenderer();

  CallPhase phase = CallPhase.idle;
  NetworkQuality networkQuality = NetworkQuality.unknown;

  String? roomId;
  String? peerName;
  String? callId;
  String? _partyId;
  String? errorMessage;
  String statusDetail = '';
  String mediaStats = '';

  bool isVideo = false;
  bool isGroupCall = false;
  bool micMuted = false;
  bool remoteMuted = false;
  bool remoteVideoMuted = false;
  bool cameraEnabled = false;
  bool screenSharing = false;
  bool remoteIsScreenSharing = false;
  bool remoteHasSeparateScreenTrack = false;
  bool alwaysOnTop = true;
  bool miniWindowEnabled = false;
  bool stageExpanded = true;
  bool hasRemoteStream = false;
  bool speakerphoneOn = false;
  CallGridMode gridMode = CallGridMode.smart;
  CallAudioDiagnostics audioDiagnostics = const CallAudioDiagnostics();

  final List<CallReactionBurst> activeReactions = [];
  final StreamController<CallReactionBurst> _reactionController =
      StreamController<CallReactionBurst>.broadcast();
  Stream<CallReactionBurst> get reactionStream => _reactionController.stream;
  final math.Random _reactionRng = math.Random();
  int _reactionSeq = 0;

  static const MethodChannel _miniPanelChannel =
      MethodChannel('io.github.mirhajian.brisk/mini_panel');
  bool _miniWindowOpen = false;
  Timer? _miniAttachRetryTimer;

  Duration elapsed = Duration.zero;
  List<MediaDeviceInfo> videoDevices = const [];
  List<MediaDeviceInfo> audioInputDevices = const [];
  List<MediaDeviceInfo> audioOutputDevices = const [];
  String? selectedAudioInputId;
  String? selectedAudioOutputId;
  String? selectedVideoInputId;

  // User's explicitly chosen preferred devices, persisted across reconnects,
  // new calls, and app restarts. Kept strictly separate from the active
  // `selected*Id` fields so temporary unplug fallbacks never erase preferences.
  String? _preferredAudioInputId;
  String? _preferredAudioInputLabel;
  String? _preferredAudioOutputId;
  String? _preferredAudioOutputLabel;
  String? _preferredVideoInputId;
  String? _preferredVideoInputLabel;
  Future<void>? _devicePrefsLoadFuture;
  Future<void> _prefsWriteQueue = Future<void>.value();
  bool _reconcilingDevices = false;

  String? get preferredAudioInputId => _preferredAudioInputId;
  String? get preferredAudioOutputId => _preferredAudioOutputId;
  String? get preferredVideoInputId => _preferredVideoInputId;

  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  MediaStream? _remoteStream;
  MediaStream? _remoteScreenStream;
  MediaStream? _screenStream;
  RTCRtpSender? _screenSender;
  final Map<String, MediaStream> _remoteVideoStreams = {};
  String? _remoteVideoTrackId;
  String? _remoteScreenStreamId;
  String? _remoteScreenTrackId;
  bool _peerSupportsDualVideo = false;
  bool _screenShareReplacedTrack = false;
  bool _androidScreenShareServiceStarted = false;
  bool _negotiating = false;
  StreamSubscription<CallSignalEvent>? _signalSub;
  Future<void> _signalQueue = Future<void>.value();
  Timer? _callTimer;
  Timer? _statsTimer;
  Timer? _candidateFlushTimer;
  Timer? _deviceChangeDebounceTimer;
  Timer? _remoteVideoRebindTimer;
  Timer? _postConnectDeviceReassertTimer;
  Function(dynamic event)? _deviceChangeHandler;

  final List<Map<String, dynamic>> _pendingOutgoingCandidates = [];
  final List<RTCIceCandidate> _pendingRemoteCandidates = [];
  final LinkedHashSet<String> _seenEventIds = LinkedHashSet<String>();
  final LinkedHashSet<String> _endedCallIds = LinkedHashSet<String>();
  bool _remoteDescSet = false;
  bool _renderersReady = false;
  bool _selectAnswerSent = false;
  bool _disposed = false;
  bool _iceRestartInFlight = false;
  bool _recoveringAudioTrack = false;
  int _iceRestartAttempts = 0;
  int _lastIceRestartMs = 0;
  int _sessionGeneration = 0;
  int _sentCandidateCount = 0;
  int _receivedCandidateCount = 0;
  int _lastBytesReceived = 0;
  int _lastBytesSent = 0;
  int _lastAudioBytesReceived = 0;
  int _lastAudioBytesSent = 0;
  int _lastVideoBytesReceived = 0;
  int _lastVideoBytesSent = 0;
  CallSignalEvent? _pendingInvite;

  CallDirection _callDirection = CallDirection.outgoing;
  bool _callWasConnected = false;
  int? _callStartTs;
  String? _peerUserId;
  final Set<String> _recordedCallIds = {};

  CallAudioPlatform get _platform => platformOverride ?? CallAudioPlatform.detect();
  int _nowMs() => nowMsProvider?.call() ?? DateTime.now().millisecondsSinceEpoch;

  @visibleForTesting
  Future<void> get signalQueueIdle => _signalQueue;

  @visibleForTesting
  Future<void> handleDeviceChangeForTest() => _handleDeviceChange();

  @visibleForTesting
  Future<void> attemptIceRestartForTest() => _attemptIceRestart();

  @visibleForTesting
  Future<void> pollStatsForTest() => _pollStats();

  bool get isInCall =>
      phase == CallPhase.outgoingRinging ||
      phase == CallPhase.incomingRinging ||
      phase == CallPhase.connecting ||
      phase == CallPhase.connected ||
      phase == CallPhase.reconnecting;

  /// `true` whenever a call session is not completely idle.
  bool get isCallActive => phase != CallPhase.idle;

  /// `true` when the full call UI (or incoming call prompt) is visible on screen.
  bool get isCallScreenVisible =>
      (isInCall && stageExpanded) || phase == CallPhase.incomingRinging;

  /// `true` when the display should stay awake (video calls or screen sharing).
  bool get shouldKeepScreenAwake =>
      isInCall && (isVideo || screenSharing || remoteIsScreenSharing);

  /// `true` on Android voice calls when audio output is routed to the earpiece
  /// (not speakerphone, Bluetooth, or wired headset).
  bool get isUsingEarpieceOutput => AudioDeviceUtils.isEarpieceOutput(
        isVideo: isVideo,
        speakerphoneOn: speakerphoneOn,
        selectedDevice: _findSelectedAudioOutput(),
        selectedDeviceId: selectedAudioOutputId,
        availableOutputs: audioOutputDevices,
        platform: _platform,
      );

  /// `true` when proximity-sensor screen blanking should be active.
  bool get shouldUseProximitySensor =>
      isInCall &&
      !isVideo &&
      !screenSharing &&
      !remoteIsScreenSharing &&
      isUsingEarpieceOutput;

  MediaDeviceInfo? _findSelectedAudioOutput() {
    final targetId = selectedAudioOutputId;
    if (targetId == null || targetId.isEmpty) return null;
    for (final d in audioOutputDevices) {
      if (d.deviceId == targetId) return d;
    }
    return null;
  }

  double get remoteAspectRatio {
    final ar = remoteRenderer.value.aspectRatio;
    if (!ar.isFinite || ar <= 0) return 16 / 9;
    return ar;
  }

  bool get isRemotePortrait => remoteAspectRatio > 0 && remoteAspectRatio < 0.85;

  String get formattedDuration {
    final m = elapsed.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = elapsed.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (elapsed.inHours > 0) {
      return '${elapsed.inHours}:$m:$s';
    }
    return '$m:$s';
  }

  void _log(String line) {
    final redacted = CallDiagnosticsService.redactSensitiveText(line);
    final ts = DateTime.now().toUtc().toIso8601String();
    final msg = '[$ts] $redacted';
    diagnosticsRecorder.recordEvent(redacted);
    debugPrint('[BRISK_CALL] $redacted');
    try {
      File('${Directory.systemTemp.path}/brisk_call.log')
          .writeAsStringSync('$msg\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  void _syncDiagnosticsDevices() {
    diagnosticsRecorder.recordDevices(
      audioInputs: audioInputDevices
          .map(
            (d) => CallDiagnosticsDeviceSummary(
              label: d.label.isEmpty ? 'Audio Input' : d.label,
              isSelected: d.deviceId == selectedAudioInputId,
            ),
          )
          .toList(growable: false),
      audioOutputs: audioOutputDevices
          .map(
            (d) => CallDiagnosticsDeviceSummary(
              label: d.label.isEmpty ? 'Audio Output' : d.label,
              isSelected: d.deviceId == selectedAudioOutputId,
            ),
          )
          .toList(growable: false),
      videoInputCount: videoDevices.length,
    );
  }

  void _syncDiagnosticsState() {
    diagnosticsRecorder.recordState(
      CallDiagnosticsStateSnapshot(
        phase: phase.name,
        isVideo: isVideo,
        screenSharing: screenSharing,
        remoteIsScreenSharing: remoteIsScreenSharing,
        micMuted: micMuted,
        speakerphoneOn: speakerphoneOn,
        networkQuality: networkQuality.name,
        elapsedSeconds: elapsed.inSeconds,
        iceRestartAttempts: _iceRestartAttempts,
      ),
    );
  }

  void _setStatus(String detail) {
    statusDetail = detail;
    _log('STATUS: $detail');
    notifyListeners();
  }

  Future<void> _ensureRenderers() async {
    if (_renderersReady) return;
    if (createPeerConnectionOverride != null) {
      // Headless unit test mode with injected WebRTC mocks.
      return;
    }
    await localRenderer.initialize();
    await remoteRenderer.initialize();
    await screenRenderer.initialize();
    await remoteScreenRenderer.initialize();
    _renderersReady = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!isInCall || phase == CallPhase.incomingRinging) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      if (miniWindowEnabled) {
        unawaited(popOutMiniWindow());
      }
    } else if (state == AppLifecycleState.resumed) {
      if (miniWindowEnabled) {
        _miniWindowOpen = false;
        _stopMiniFrameTimer();
        unawaited(miniWindowService.hideMiniWindow());
      }
    }
  }

  void setMiniWindowEnabled(bool enabled) {
    if (miniWindowEnabled == enabled) return;
    miniWindowEnabled = enabled;
    if (!enabled) {
      _miniWindowOpen = false;
      _stopMiniFrameTimer();
      unawaited(miniWindowService.hideMiniWindow());
    }
    notifyListeners();
  }

  void setGridMode(CallGridMode mode) {
    if (gridMode == mode) return;
    gridMode = mode;
    notifyListeners();
  }

  void sendReaction(String emoji) {
    final clean = emoji.trim();
    if (clean.isEmpty) return;
    _spawnReaction(clean, isLocal: true, senderLabel: 'You');
    if (roomId != null && callId != null) {
      final targetRoomId = roomId!;
      final targetCallId = callId!;
      final pid = _partyId ?? CallSignalingUtils.generateId('party');
      unawaited(
        Future<void>.sync(() async {
          try {
            await matrixService.sendCallEvent(
              roomId: targetRoomId,
              eventType: 'm.call.reaction',
              contentJson: jsonEncode({
                'call_id': targetCallId,
                'party_id': pid,
                'version': '1',
                'emoji': clean,
              }),
            );
          } catch (e) {
            _log('sendReaction ERR: $e');
          }
        }),
      );
    }
  }

  void _spawnReaction(String emoji, {required bool isLocal, String? senderLabel}) {
    _reactionSeq++;
    final burst = CallReactionBurst(
      id: 'rx-$_reactionSeq-${DateTime.now().millisecondsSinceEpoch}',
      emoji: emoji,
      horizontalFraction: 0.16 + _reactionRng.nextDouble() * 0.68,
      swayAmplitude: 14 + _reactionRng.nextDouble() * 24,
      createdAt: DateTime.now(),
      senderLabel: senderLabel,
      isLocal: isLocal,
    );
    activeReactions.add(burst);
    if (activeReactions.length > 24) {
      activeReactions.removeAt(0);
    }
    if (!_reactionController.isClosed) {
      _reactionController.add(burst);
    }
    notifyListeners();
    Timer(const Duration(milliseconds: 2800), () {
      activeReactions.removeWhere((b) => b.id == burst.id);
    });
  }

  void _handleMiniAction(MiniWindowAction action) {
    switch (action) {
      case MiniWindowAction.toggleMute:
        toggleMic();
      case MiniWindowAction.toggleCamera:
        unawaited(toggleCamera());
      case MiniWindowAction.hangUp:
        unawaited(hangUp());
      case MiniWindowAction.returnToApp:
        stageExpanded = true;
        _miniWindowOpen = false;
        _stopMiniFrameTimer();
        unawaited(miniWindowService.hideMiniWindow());
        notifyListeners();
      case MiniWindowAction.toggleAlwaysOnTop:
        alwaysOnTop = !alwaysOnTop;
        unawaited(miniWindowService.setAlwaysOnTop(alwaysOnTop));
        _syncMini();
        notifyListeners();
    }
  }

  Future<void> popOutMiniWindow() async {
    if (!isInCall) return;
    _miniWindowOpen = true;
    await miniWindowService.showMiniWindow(
      title: peerName ?? 'Call',
      subtitle: _miniSubtitle(),
      micMuted: micMuted,
      cameraOn: cameraEnabled,
      alwaysOnTop: alwaysOnTop,
    );
    _updateMiniFrameTimer();
  }

  String _miniSubtitle() => switch (phase) {
        CallPhase.connected => formattedDuration,
        CallPhase.outgoingRinging => 'Calling…',
        CallPhase.reconnecting => 'Reconnecting…',
        _ => 'Connecting…',
      };

  void _syncMini() {
    if (!isInCall || !_miniWindowOpen) return;
    unawaited(
      miniWindowService.updateMiniState(
        title: peerName ?? 'Call',
        subtitle: _miniSubtitle(),
        micMuted: micMuted,
        cameraOn: cameraEnabled,
        alwaysOnTop: alwaysOnTop,
      ),
    );
    _updateMiniFrameTimer();
  }

  bool? debugForceSupportsNativeMiniVideo;

  bool get _supportsNativeMiniVideo =>
      debugForceSupportsNativeMiniVideo ??
      (Platform.isMacOS || Platform.isWindows);

  void _updateMiniFrameTimer() {
    if (!_supportsNativeMiniVideo || !_miniWindowOpen || !isInCall) {
      _stopMiniFrameTimer();
      return;
    }
    _syncMiniVideoTracks();
    // Retry shortly after srcObject updates so the native renderer dictionary
    // has registered the new track before Metal / Win32 libwebrtc attaches.
    _miniAttachRetryTimer?.cancel();
    _miniAttachRetryTimer = Timer(const Duration(milliseconds: 220), () {
      if (_miniWindowOpen && isInCall && _supportsNativeMiniVideo) {
        _syncMiniVideoTracks();
      }
    });
  }

  /// Resolves the active remote & local video track IDs for the native floating
  /// mini call window (macOS Metal / Windows Win32 libwebrtc sink).
  ({
    bool wantRemote,
    bool wantLocal,
    String? remoteTrackId,
    String? localTrackId,
  })
  resolveMiniVideoTargets() {
    final remoteStream =
        (remoteIsScreenSharing &&
                remoteHasSeparateScreenTrack &&
                remoteScreenRenderer.srcObject != null)
            ? remoteScreenRenderer.srcObject
            : remoteRenderer.srcObject;
    final remoteTrackId = remoteStream?.getVideoTracks().firstOrNull?.id;
    final wantRemote =
        remoteTrackId != null &&
        (isVideo || hasRemoteStream || remoteIsScreenSharing);

    final localStream =
        (screenSharing && !cameraEnabled && screenRenderer.srcObject != null)
            ? screenRenderer.srcObject
            : localRenderer.srcObject;
    final localTrackId = localStream?.getVideoTracks().firstOrNull?.id;
    final wantLocal = localTrackId != null && (cameraEnabled || screenSharing);
    return (
      wantRemote: wantRemote,
      wantLocal: wantLocal,
      remoteTrackId: remoteTrackId,
      localTrackId: localTrackId,
    );
  }

  void _syncMiniVideoTracks() {
    if (!_supportsNativeMiniVideo || !_miniWindowOpen || !isInCall) return;
    final targets = resolveMiniVideoTargets();
    unawaited(
      _miniPanelChannel.invokeMethod<void>('attachMiniVideo', {
        'wantRemote': targets.wantRemote,
        'wantLocal': targets.wantLocal,
        'remoteTextureId':
            (remoteIsScreenSharing &&
                    remoteHasSeparateScreenTrack &&
                    remoteScreenRenderer.srcObject != null)
                ? remoteScreenRenderer.textureId
                : remoteRenderer.textureId,
        'localTextureId':
            (screenSharing && !cameraEnabled && screenRenderer.srcObject != null)
                ? screenRenderer.textureId
                : localRenderer.textureId,
        'remoteTrackId': targets.remoteTrackId,
        'localTrackId': targets.localTrackId,
      }).catchError((_) {}),
    );
  }

  void _stopMiniFrameTimer() {
    _miniAttachRetryTimer?.cancel();
    _miniAttachRetryTimer = null;
    if (_supportsNativeMiniVideo) {
      unawaited(
        _miniPanelChannel.invokeMethod<void>('detachMiniVideo').catchError((_) {}),
      );
    }
  }

  void toggleStageExpanded() {
    stageExpanded = !stageExpanded;
    notifyListeners();
  }

  void _bindDeviceChangeListener() {
    try {
      void onDeviceChange(dynamic _) {
        if (_disposed) return;
        _deviceChangeDebounceTimer?.cancel();
        _deviceChangeDebounceTimer = Timer(const Duration(milliseconds: 250), () {
          if (_disposed) return;
          unawaited(_handleDeviceChange());
        });
      }
      _deviceChangeHandler = onDeviceChange;
      navigator.mediaDevices.ondevicechange = onDeviceChange;
    } catch (e) {
      _log('ondevicechange bind skipped: $e');
    }
  }

  Future<List<MediaDeviceInfo>> _enumerateRawDevices() async {
    final override = enumerateDevicesOverride;
    if (override != null) {
      return override();
    }
    return navigator.mediaDevices.enumerateDevices();
  }

  Future<MediaStream> _getUserMedia(Map<String, dynamic> constraints) async {
    final override = getUserMediaOverride;
    if (override != null) {
      return override(constraints);
    }
    return navigator.mediaDevices.getUserMedia(constraints);
  }

  Future<void> _selectAudioInputNative(String deviceId) async {
    final override = selectAudioInputNativeOverride;
    if (override != null) {
      await override(deviceId);
      return;
    }
    await Helper.selectAudioInput(deviceId);
  }

  Future<void> _selectAudioOutputNative(String deviceId) async {
    final override = selectAudioOutputNativeOverride;
    if (override != null) {
      await override(deviceId);
      return;
    }
    await Helper.selectAudioOutput(deviceId);
  }

  Future<SharedPreferences?> _getPrefs() async {
    try {
      final provider = prefsProvider;
      if (provider != null) return await provider();
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadDevicePreferences() async {
    final prefs = await _getPrefs();
    if (prefs == null || _disposed) return;
    _preferredAudioInputId ??= _nonEmptyOrNull(prefs.getString(_kPrefAudioInputId));
    _preferredAudioInputLabel ??= _nonEmptyOrNull(prefs.getString(_kPrefAudioInputLabel));
    _preferredAudioOutputId ??= _nonEmptyOrNull(prefs.getString(_kPrefAudioOutputId));
    _preferredAudioOutputLabel ??= _nonEmptyOrNull(prefs.getString(_kPrefAudioOutputLabel));
    _preferredVideoInputId ??= _nonEmptyOrNull(prefs.getString(_kPrefVideoInputId));
    _preferredVideoInputLabel ??= _nonEmptyOrNull(prefs.getString(_kPrefVideoInputLabel));

    // Seed active selection if nothing was selected yet.
    selectedAudioInputId ??= _preferredAudioInputId;
    selectedAudioOutputId ??= _preferredAudioOutputId;
    selectedVideoInputId ??= _preferredVideoInputId;
  }

  Future<void> _ensureDevicePrefsLoaded() async {
    final pending = _devicePrefsLoadFuture;
    if (pending != null) {
      await pending;
    }
  }

  static String? _nonEmptyOrNull(String? v) {
    final t = v?.trim();
    return (t == null || t.isEmpty) ? null : t;
  }

  /// Serializes preference writes so concurrent input/output selections on
  /// Windows never collide on `shared_preferences.json`.
  Future<void> _persistPreferredDevice({
    required String idKey,
    required String labelKey,
    required String deviceId,
    required String? label,
  }) {
    final next = _prefsWriteQueue.catchError((_) {}).then((_) async {
      final prefs = await _getPrefs();
      if (prefs == null) return;
      await prefs.setString(idKey, deviceId);
      final cleanLabel = _nonEmptyOrNull(label);
      if (cleanLabel != null) {
        await prefs.setString(labelKey, cleanLabel);
      } else {
        await prefs.remove(labelKey);
      }
    });
    _prefsWriteQueue = next;
    return next;
  }

  String? _labelForDevice(List<MediaDeviceInfo> list, String deviceId) {
    for (final d in list) {
      if (d.deviceId == deviceId) {
        return _nonEmptyOrNull(d.label);
      }
    }
    return null;
  }

  void _syncSelectedDevicesFromPreferences() {
    if (_preferredAudioInputId != null || _preferredAudioInputLabel != null) {
      final resolvedIn = AudioDeviceUtils.resolvePreferredDevice(
        audioInputDevices,
        preferredId: _preferredAudioInputId,
        preferredLabel: _preferredAudioInputLabel,
      );
      if (resolvedIn != null) {
        selectedAudioInputId = resolvedIn.deviceId;
      } else if (selectedAudioInputId != null &&
          !audioInputDevices.any((d) => d.deviceId == selectedAudioInputId)) {
        selectedAudioInputId = audioInputDevices.firstOrNull?.deviceId;
      }
    }

    if (_preferredAudioOutputId != null || _preferredAudioOutputLabel != null) {
      final resolvedOut = AudioDeviceUtils.resolvePreferredDevice(
        audioOutputDevices,
        preferredId: _preferredAudioOutputId,
        preferredLabel: _preferredAudioOutputLabel,
      );
      if (resolvedOut != null) {
        selectedAudioOutputId = resolvedOut.deviceId;
      } else if (selectedAudioOutputId != null &&
          !audioOutputDevices.any((d) => d.deviceId == selectedAudioOutputId)) {
        selectedAudioOutputId = audioOutputDevices.firstOrNull?.deviceId;
      }
    }

    if (_preferredVideoInputId != null || _preferredVideoInputLabel != null) {
      final resolvedCam = AudioDeviceUtils.resolvePreferredDevice(
        videoDevices,
        preferredId: _preferredVideoInputId,
        preferredLabel: _preferredVideoInputLabel,
      );
      if (resolvedCam != null) {
        selectedVideoInputId = resolvedCam.deviceId;
      } else if (selectedVideoInputId != null &&
          !videoDevices.any((d) => d.deviceId == selectedVideoInputId)) {
        selectedVideoInputId = videoDevices.firstOrNull?.deviceId;
      }
    }
  }

  Future<void> refreshDevices() async {
    try {
      await _ensureDevicePrefsLoaded();
      final devices = await _enumerateRawDevices();
      final nativeMeta = listNativeAudioDevicesOverride != null
          ? await listNativeAudioDevicesOverride!()
          : await AudioDeviceUtils.fetchNativeAudioDevices(
              isMacOSOverride: _platform == CallAudioPlatform.macos,
            );
      videoDevices = AudioDeviceUtils.normalizeVideoDevices(devices);
      audioInputDevices = AudioDeviceUtils.normalizeAudioDevices(
        devices,
        kind: 'audioinput',
        nativeMeta: nativeMeta,
        platform: _platform,
      );
      audioOutputDevices = AudioDeviceUtils.normalizeAudioDevices(
        devices,
        kind: 'audiooutput',
        nativeMeta: nativeMeta,
        platform: _platform,
      );
      if (!isInCall) {
        _syncSelectedDevicesFromPreferences();
      }
      _syncDiagnosticsDevices();
      notifyListeners();
    } catch (_) {}
  }

  /// Called on OS wake or network change so active calls re-assert preferred
  /// audio/video devices (preventing Windows WASAPI from drifting to AirPods
  /// or default endpoints after sleep/network transitions).
  Future<void> onSystemWakeOrNetworkChange() async {
    if (_disposed || !isInCall) return;
    await reconcileAndReassertDevices(reassertActive: true);
  }

  /// Reconciles live devices against the user's persisted preferences:
  /// - If a preferred device was temporarily unplugged and has now returned
  ///   (matching by exact ID or label), restores it automatically.
  /// - If a preferred device is currently plugged in and [reassertActive] is
  ///   true, re-asserts it to the native ADM (defeating Windows default-device
  ///   switches when Bluetooth headsets/AirPods connect or reconnect).
  /// - If the active device was unplugged, falls back temporarily to an
  ///   available device WITHOUT overwriting the saved preference.
  Future<void> reconcileAndReassertDevices({bool reassertActive = true}) async {
    if (_disposed || _reconcilingDevices) return;
    _reconcilingDevices = true;
    try {
      await _ensureDevicePrefsLoaded();
      final prevInputId = selectedAudioInputId;
      final prevOutputId = selectedAudioOutputId;
      final prevVideoId = selectedVideoInputId;

      await refreshDevices();
      if (_disposed) return;

      // 1. Audio Input reconciliation.
      final hasPrefIn =
          _preferredAudioInputId != null || _preferredAudioInputLabel != null;
      final resolvedPrefIn = hasPrefIn
          ? AudioDeviceUtils.resolvePreferredDevice(
              audioInputDevices,
              preferredId: _preferredAudioInputId,
              preferredLabel: _preferredAudioInputLabel,
            )
          : null;
      final prevInPresent = prevInputId != null &&
          audioInputDevices.any((d) => d.deviceId == prevInputId);

      if (resolvedPrefIn != null) {
        final targetId = resolvedPrefIn.deviceId;
        final returningFromFallback = prevInputId != targetId;
        if (returningFromFallback) {
          _log('Preferred audio input returned ($targetId) — restoring');
        }
        if (isInCall && _pc != null) {
          if (returningFromFallback) {
            await selectAudioInput(targetId, persistPreference: false);
          } else if (reassertActive) {
            try {
              await _selectAudioInputNative(targetId);
              selectedAudioInputId = targetId;
            } catch (e) {
              _log('reassert audio input native skipped ($e)');
            }
          }
        } else {
          selectedAudioInputId = targetId;
        }
      } else if (prevInputId != null && !prevInPresent) {
        final fallbackInputId = audioInputDevices.firstOrNull?.deviceId;
        _log('Active audio input unplugged ($prevInputId) -> temporary fallback=$fallbackInputId');
        if (isInCall && _pc != null) {
          await _reacquireAudioInput(fallbackInputId, persistPreference: false);
        } else {
          selectedAudioInputId = fallbackInputId;
        }
      } else if (prevInPresent && reassertActive && isInCall && _pc != null) {
        try {
          await _selectAudioInputNative(prevInputId);
        } catch (e) {
          _log('reassert current audio input skipped ($e)');
        }
      }

      // 2. Audio Output reconciliation.
      final hasPrefOut =
          _preferredAudioOutputId != null || _preferredAudioOutputLabel != null;
      final resolvedPrefOut = hasPrefOut
          ? AudioDeviceUtils.resolvePreferredDevice(
              audioOutputDevices,
              preferredId: _preferredAudioOutputId,
              preferredLabel: _preferredAudioOutputLabel,
            )
          : null;
      final prevOutPresent = prevOutputId != null &&
          audioOutputDevices.any((d) => d.deviceId == prevOutputId);

      if (resolvedPrefOut != null) {
        final targetId = resolvedPrefOut.deviceId;
        final returningFromFallback = prevOutputId != targetId;
        if (returningFromFallback) {
          _log('Preferred audio output returned ($targetId) — restoring');
        }
        if (returningFromFallback || (reassertActive && isInCall)) {
          await selectAudioOutput(targetId, persistPreference: false);
        } else {
          selectedAudioOutputId = targetId;
        }
      } else if (prevOutputId != null && !prevOutPresent) {
        final fallbackOutputId = audioOutputDevices.firstOrNull?.deviceId;
        _log('Active audio output unplugged ($prevOutputId) -> temporary fallback=$fallbackOutputId');
        if (fallbackOutputId != null) {
          await selectAudioOutput(fallbackOutputId, persistPreference: false);
        } else {
          selectedAudioOutputId = null;
        }
      } else if (prevOutPresent && reassertActive && isInCall) {
        try {
          await _selectAudioOutputNative(prevOutputId);
        } catch (e) {
          _log('reassert current audio output skipped ($e)');
        }
      }

      // 3. Video Input (camera) reconciliation.
      final hasPrefCam =
          _preferredVideoInputId != null || _preferredVideoInputLabel != null;
      final resolvedPrefCam = hasPrefCam
          ? AudioDeviceUtils.resolvePreferredDevice(
              videoDevices,
              preferredId: _preferredVideoInputId,
              preferredLabel: _preferredVideoInputLabel,
            )
          : null;
      final prevCamPresent = prevVideoId != null &&
          videoDevices.any((d) => d.deviceId == prevVideoId);

      if (resolvedPrefCam != null) {
        final targetCamId = resolvedPrefCam.deviceId;
        final returningFromFallback = prevVideoId != targetCamId;
        if (returningFromFallback) {
          _log('Preferred camera returned ($targetCamId) — restoring');
          if (isInCall && _pc != null && isVideo && cameraEnabled && !screenSharing) {
            await switchVideoDevice(targetCamId, persistPreference: false);
          } else {
            selectedVideoInputId = targetCamId;
          }
        }
      } else if (prevVideoId != null && !prevCamPresent) {
        final fallbackCamId = videoDevices.firstOrNull?.deviceId;
        _log('Active camera unplugged ($prevVideoId) -> temporary fallback=$fallbackCamId');
        if (fallbackCamId != null &&
            isInCall &&
            _pc != null &&
            isVideo &&
            cameraEnabled &&
            !screenSharing) {
          await switchVideoDevice(fallbackCamId, persistPreference: false);
        } else {
          selectedVideoInputId = fallbackCamId;
        }
      }

      _syncDiagnosticsDevices();
      notifyListeners();
    } finally {
      _reconcilingDevices = false;
    }
  }

  Future<void> _handleDeviceChange() async {
    await reconcileAndReassertDevices(reassertActive: true);
  }

  void _attachAudioTrackEndedHandler(MediaStreamTrack track) {
    track.onEnded = () {
      if (_disposed || !isInCall || _pc == null) return;
      final stillOwned =
          _localStream?.getAudioTracks().any((t) => t.id == track.id) ?? false;
      if (!stillOwned) return;
      _log('Local audio track ended unexpectedly (track=${track.id}) — re-acquiring');
      unawaited(_recoverFromEndedAudioTrack());
    };
  }

  Future<void> _recoverFromEndedAudioTrack() async {
    if (_recoveringAudioTrack || _disposed || !isInCall || _pc == null) return;
    _recoveringAudioTrack = true;
    try {
      await refreshDevices();
      if (_disposed || !isInCall || _pc == null) return;
      final preferred = AudioDeviceUtils.resolvePreferredDevice(
        audioInputDevices,
        preferredId: _preferredAudioInputId,
        preferredLabel: _preferredAudioInputLabel,
      );
      final currentStillPresent = selectedAudioInputId != null &&
          audioInputDevices.any((d) => d.deviceId == selectedAudioInputId);
      final targetId = preferred?.deviceId ??
          (currentStillPresent
              ? selectedAudioInputId
              : audioInputDevices.firstOrNull?.deviceId);
      await _reacquireAudioInput(targetId, persistPreference: false);
    } finally {
      _recoveringAudioTrack = false;
    }
  }

  Future<void> _reacquireAudioInput(
    String? deviceId, {
    bool persistPreference = false,
  }) async {
    final pc = _pc;
    if (pc == null) {
      selectedAudioInputId = deviceId;
      notifyListeners();
      return;
    }
    try {
      MediaStream stream;
      var fellBackToDefault = false;
      try {
        stream = await _getUserMedia({
          'audio': CallAudioConfig.buildAudioConstraints(
            deviceId: deviceId,
            platform: _platform,
          ),
          'video': false,
        });
      } catch (_) {
        fellBackToDefault = deviceId != null;
        stream = await _getUserMedia({
          'audio': CallAudioConfig.buildAudioConstraints(
            deviceId: null,
            platform: _platform,
            includeSampleFormat: false,
          ),
          'video': false,
        });
      }
      final newTrack = stream.getAudioTracks().firstOrNull;
      if (newTrack == null) {
        await stream.dispose();
        return;
      }
      newTrack.enabled = !micMuted;
      _attachAudioTrackEndedHandler(newTrack);

      final oldTracks =
          List<MediaStreamTrack>.from(_localStream?.getAudioTracks() ?? const []);
      final senders = await pc.getSenders();
      var replaced = false;
      for (final s in senders) {
        if (s.track?.kind == 'audio') {
          await s.replaceTrack(newTrack);
          replaced = true;
        }
      }
      if (!replaced) {
        await pc.addTrack(newTrack, _localStream ?? stream);
      }
      if (_localStream != null) {
        for (final old in oldTracks) {
          old.onEnded = null;
          await _localStream!.removeTrack(old);
        }
        await _localStream!.addTrack(newTrack);
      } else {
        _localStream = stream;
      }
      for (final old in oldTracks) {
        await old.stop();
      }
      final effectiveId = fellBackToDefault ? null : deviceId;
      selectedAudioInputId = effectiveId;
      if (effectiveId != null && _platform == CallAudioPlatform.windows) {
        try {
          await _selectAudioInputNative(effectiveId);
        } catch (_) {}
      }
      if (persistPreference && effectiveId != null) {
        _preferredAudioInputId = effectiveId;
        _preferredAudioInputLabel =
            _labelForDevice(audioInputDevices, effectiveId) ??
                _preferredAudioInputLabel;
        unawaited(
          _persistPreferredDevice(
            idKey: _kPrefAudioInputId,
            labelKey: _kPrefAudioInputLabel,
            deviceId: effectiveId,
            label: _preferredAudioInputLabel,
          ),
        );
      }
      _log('_reacquireAudioInput ok: deviceId=$effectiveId track=${newTrack.id}');
      notifyListeners();
    } catch (e) {
      _log('_reacquireAudioInput ERR: $e');
    }
  }

  Future<void> selectAudioInput(
    String deviceId, {
    bool persistPreference = true,
  }) async {
    Future<void>? persistFuture;
    if (persistPreference) {
      _preferredAudioInputId = deviceId;
      _preferredAudioInputLabel =
          _labelForDevice(audioInputDevices, deviceId) ??
              _preferredAudioInputLabel;
      persistFuture = _persistPreferredDevice(
        idKey: _kPrefAudioInputId,
        labelKey: _kPrefAudioInputLabel,
        deviceId: deviceId,
        label: _preferredAudioInputLabel,
      );
    }

    final pc = _pc;
    if (pc == null) {
      selectedAudioInputId = deviceId;
      notifyListeners();
      if (persistFuture != null) await persistFuture;
      return;
    }

    // Prefer native ADM switching (supported on Windows, macOS, Android in
    // flutter_webrtc 1.8.0) when an active audio track is already streaming,
    // and fall back to platform-correct getUserMedia constraints if needed.
    final hasLiveAudioTrack =
        (_localStream?.getAudioTracks().isNotEmpty ?? false);
    if (hasLiveAudioTrack) {
      try {
        await _selectAudioInputNative(deviceId);
        selectedAudioInputId = deviceId;
        _log('selectAudioInput (native ADM) ok: deviceId=$deviceId');
        notifyListeners();
        if (persistFuture != null) await persistFuture;
        return;
      } catch (e) {
        _log('selectAudioInput native ADM fallback ($e) -> re-acquiring track');
      }
    }

    await _reacquireAudioInput(deviceId, persistPreference: persistPreference);
    if (persistFuture != null) await persistFuture;
  }

  Future<void> selectAudioOutput(
    String deviceId, {
    bool persistPreference = true,
  }) async {
    Future<void>? persistFuture;
    if (persistPreference) {
      _preferredAudioOutputId = deviceId;
      _preferredAudioOutputLabel =
          _labelForDevice(audioOutputDevices, deviceId) ??
              _preferredAudioOutputLabel;
      persistFuture = _persistPreferredDevice(
        idKey: _kPrefAudioOutputId,
        labelKey: _kPrefAudioOutputLabel,
        deviceId: deviceId,
        label: _preferredAudioOutputLabel,
      );
    }
    try {
      await _selectAudioOutputNative(deviceId);
    } catch (e) {
      _log('selectAudioOutput ERR: $e');
    }
    selectedAudioOutputId = deviceId;
    _syncSpeakerphoneStateFromOutput(deviceId);
    notifyListeners();
    if (persistFuture != null) await persistFuture;
  }

  void _syncSpeakerphoneStateFromOutput(String deviceId) {
    if (_platform != CallAudioPlatform.android &&
        _platform != CallAudioPlatform.ios) {
      return;
    }
    final device = _findSelectedAudioOutput();
    final combined = '${device?.deviceId ?? deviceId} ${device?.label ?? ''}'
        .toLowerCase();
    if (combined.contains('speaker')) {
      speakerphoneOn = true;
    } else if (combined.contains('earpiece') ||
        combined.contains('receiver') ||
        combined.contains('bluetooth') ||
        combined.contains('wired') ||
        combined.contains('headset')) {
      speakerphoneOn = false;
    }
  }

  Future<void> setSpeakerphoneOn(bool enabled) async {
    speakerphoneOn = enabled;
    if (enablePlatformAudioSession &&
        (_platform == CallAudioPlatform.android ||
            _platform == CallAudioPlatform.ios)) {
      try {
        await Helper.setSpeakerphoneOn(enabled);
      } catch (e) {
        _log('setSpeakerphoneOn ERR: $e');
      }
    }
    for (final d in audioOutputDevices) {
      final combined = '${d.deviceId} ${d.label}'.toLowerCase();
      if (enabled && combined.contains('speaker')) {
        selectedAudioOutputId = d.deviceId;
        break;
      }
      if (!enabled &&
          (combined.contains('earpiece') || combined.contains('receiver'))) {
        selectedAudioOutputId = d.deviceId;
        break;
      }
    }
    notifyListeners();
  }

  Future<List<Map<String, dynamic>>> _getIceServers() async {
    try {
      final turn = await matrixService.fetchTurnServer();
      final servers = turn.toIceServers(fallbackStun: fallbackStun);
      _log('TURN ok: uris=${turn.uris} ttl=${turn.ttlSeconds}s userLen=${turn.username.length} pwLen=${turn.password.length}');
      _setStatus('TURN ready (${turn.uris.length} URIs)');
      return servers;
    } catch (e) {
      _log('TURN FAILED: $e');
      _setStatus('TURN unavailable, using STUN fallback');
      return [
        {'urls': [fallbackStun]},
      ];
    }
  }

  Future<RTCPeerConnection> _createPeerConnection() async {
    final iceServers = await _getIceServers();
    final pcConfig = <String, dynamic>{
      'iceServers': iceServers,
      'sdpSemantics': 'unified-plan',
    };
    final pc = createPeerConnectionOverride != null
        ? await createPeerConnectionOverride!(pcConfig)
        : await createPeerConnection(pcConfig);

    pc.onIceCandidate = (candidate) {
      final candStr = candidate.candidate;
      if (candStr == null || candStr.isEmpty || roomId == null || callId == null || _partyId == null) {
        return;
      }
      final typMatch = RegExp(r'typ (\w+)').firstMatch(candStr)?.group(1) ?? '?';
      final proto = candStr.contains(' udp ') || candStr.contains(' UDP ') ? 'udp' : 'tcp';
      _log('LOCAL cand: $proto $typMatch mid=${candidate.sdpMid} idx=${candidate.sdpMLineIndex}');
      _pendingOutgoingCandidates.add({
        'candidate': candStr,
        'sdpMid': candidate.sdpMid ?? '',
        'sdpMLineIndex': candidate.sdpMLineIndex ?? 0,
      });
      _candidateFlushTimer ??= Timer(const Duration(milliseconds: 150), _flushCandidates);
    };

    pc.onIceGatheringState = (state) {
      _log('onIceGatheringState=$state');
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete) {
        unawaited(_flushCandidates());
      }
    };

    pc.onTrack = (event) async {
      debugPrint(
        '[BRISK_CALL] onTrack kind=${event.track.kind} id=${event.track.id} '
        'streams=${event.streams.map((s) => s.id).toList()}',
      );
      event.track.enabled = true;
      final incomingStream = event.streams.isNotEmpty ? event.streams.first : null;

      if (event.track.kind == 'video') {
        if (incomingStream != null) {
          // Ensure Dart's MediaStream track list includes the video track even
          // if the native snapshot arrived before the track was attached.
          if (!incomingStream.getVideoTracks().any((t) => t.id == event.track.id)) {
            try {
              await incomingStream.addTrack(event.track, addToNative: false);
            } catch (_) {}
          }
          _remoteVideoStreams[incomingStream.id] = incomingStream;
        }
        final matchesExplicitScreen = incomingStream != null &&
            _remoteScreenStreamId != null &&
            incomingStream.id == _remoteScreenStreamId;
        final existingRemote = remoteRenderer.srcObject;
        final existingHasOtherVideo = existingRemote != null &&
            existingRemote.getVideoTracks().any((t) => t.id != event.track.id);
        final isDifferentStream = incomingStream != null &&
            existingRemote != null &&
            incomingStream.id != existingRemote.id;
        final isSecondDistinctVideo =
            existingHasOtherVideo && (isDifferentStream || (incomingStream == null && hasRemoteStream));

        if (matchesExplicitScreen || isSecondDistinctVideo) {
          if (incomingStream != null) {
            _remoteScreenStream = incomingStream;
            _remoteScreenStreamId ??= incomingStream.id;
          } else {
            _remoteScreenStream ??= await createLocalMediaStream('brisk_remote_screen');
            await _remoteScreenStream!.addTrack(event.track);
          }
          _remoteScreenTrackId = event.track.id;
          await _bindVideoRenderer(
            remoteScreenRenderer,
            _remoteScreenStream!,
            trackId: event.track.id,
          );
          remoteHasSeparateScreenTrack = true;
          remoteIsScreenSharing = true;
          _log(
            'onTrack bound REMOTE SCREEN track=${event.track.id} '
            'stream=${_remoteScreenStream?.id} (keeping webcam on remoteRenderer)',
          );
        } else {
          if (incomingStream != null) {
            _remoteStream = incomingStream;
          } else {
            _remoteStream ??= await createLocalMediaStream('brisk_remote');
            await _remoteStream!.addTrack(event.track);
          }
          _remoteVideoTrackId = event.track.id;
          await _bindVideoRenderer(
            remoteRenderer,
            _remoteStream!,
            trackId: event.track.id,
          );
          hasRemoteStream = true;
          _scheduleRemoteVideoRebindIfNeeded();
          _updateMiniFrameTimer();
        }
      } else {
        // Audio track: NEVER overwrite an active video stream or track binding
        // on remoteRenderer (on Windows Unified Plan, an audio onTrack event
        // carries a stream snapshot whose Dart video track list can be empty).
        final isScreenStreamAudio = incomingStream != null &&
            _remoteScreenStreamId != null &&
            incomingStream.id == _remoteScreenStreamId;
        if (!isScreenStreamAudio) {
          final current = remoteRenderer.srcObject;
          final currentHasVideo = _remoteVideoTrackId != null ||
              (current != null && current.getVideoTracks().isNotEmpty);
          if (!currentHasVideo) {
            if (incomingStream != null) {
              _remoteStream = incomingStream;
              await _bindVideoRenderer(remoteRenderer, incomingStream);
            } else {
              _remoteStream ??= await createLocalMediaStream('brisk_remote');
              await _remoteStream!.addTrack(event.track);
              if (remoteRenderer.srcObject == null) {
                await _bindVideoRenderer(remoteRenderer, _remoteStream!);
              }
            }
          }
        }
      }
      // Do NOT mark phase as connected here: in WebRTC Unified Plan, onTrack
      // fires during setRemoteDescription before ICE actually succeeds.
      notifyListeners();
    };

    pc.onRemoveTrack = (stream, track) {
      _log('onRemoveTrack stream=${stream.id} kind=${track.kind} id=${track.id}');
      if (track.kind == 'video' &&
          (track.id == _remoteScreenTrackId ||
              (_remoteScreenStreamId != null && stream.id == _remoteScreenStreamId))) {
        _remoteVideoStreams.remove(stream.id);
        _clearRemoteScreenState();
        notifyListeners();
      }
    };

    pc.onAddStream = (stream) {
      debugPrint('[BRISK_CALL] onAddStream id=${stream.id} v=${stream.getVideoTracks().length} a=${stream.getAudioTracks().length}');
      final hasVideo = stream.getVideoTracks().isNotEmpty;
      if (hasVideo) {
        _remoteVideoStreams[stream.id] = stream;
      }
      final matchesExplicitScreen =
          _remoteScreenStreamId != null && stream.id == _remoteScreenStreamId;
      final existingRemote = remoteRenderer.srcObject;
      final existingHasVideo =
          existingRemote != null && existingRemote.getVideoTracks().isNotEmpty;
      final isDistinctSecondVideo =
          hasVideo && existingHasVideo && existingRemote.id != stream.id;

      if (matchesExplicitScreen || isDistinctSecondVideo) {
        _remoteScreenStream = stream;
        _remoteScreenStreamId ??= stream.id;
        _remoteScreenTrackId =
            stream.getVideoTracks().firstOrNull?.id ?? _remoteScreenTrackId;
        unawaited(
          _bindVideoRenderer(
            remoteScreenRenderer,
            stream,
            trackId: _remoteScreenTrackId,
          ),
        );
        remoteHasSeparateScreenTrack = true;
        remoteIsScreenSharing = true;
      } else if (hasVideo) {
        _remoteStream = stream;
        _remoteVideoTrackId =
            stream.getVideoTracks().firstOrNull?.id ?? _remoteVideoTrackId;
        unawaited(
          _bindVideoRenderer(
            remoteRenderer,
            stream,
            trackId: _remoteVideoTrackId,
          ),
        );
        hasRemoteStream = true;
        _scheduleRemoteVideoRebindIfNeeded();
        _updateMiniFrameTimer();
      } else if (_remoteVideoTrackId != null &&
          _remoteStream != null &&
          stream.id == _remoteStream!.id) {
        // On Windows flutter_webrtc, OnTrack fires BEFORE OnAddStream registers
        // the stream in C++ remote_streams_. Now that OnAddStream has populated
        // remote_streams_[stream.id], re-bind remoteRenderer with our preserved
        // _remoteStream (which retains the Dart video track) and _remoteVideoTrackId.
        unawaited(
          _bindVideoRenderer(
            remoteRenderer,
            _remoteStream!,
            trackId: _remoteVideoTrackId,
          ),
        );
        _scheduleRemoteVideoRebindIfNeeded();
        _updateMiniFrameTimer();
      } else if (!existingHasVideo && _remoteVideoTrackId == null) {
        _remoteStream = stream;
        unawaited(_bindVideoRenderer(remoteRenderer, stream));
      }
      notifyListeners();
    };

    pc.onIceConnectionState = (state) {
      _log('onIceConnectionState=$state');
      if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        final wasReconnecting = phase == CallPhase.reconnecting;
        phase = CallPhase.connected;
        _callWasConnected = true;
        _iceRestartAttempts = 0;
        unawaited(soundService.stopCallAudio());
        if (_pc != null) {
          unawaited(_applyMediaEncoderQuality(_pc!));
        }
        unawaited(
          wasReconnecting
              ? reconcileAndReassertDevices(reassertActive: true)
              : _applySavedAudioSelections(),
        );
        _schedulePostConnectDeviceReassert();
        _scheduleRemoteVideoRebindIfNeeded();
        _startTimers();
        _syncMini();
        _setStatus('Connected');
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateChecking) {
        if (phase != CallPhase.connected) {
          phase = CallPhase.connecting;
        }
        _setStatus('Checking ICE (tx:$_sentCandidateCount rx:$_receivedCandidateCount)…');
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
        phase = CallPhase.reconnecting;
        _syncMini();
        _setStatus('Reconnecting…');
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _setStatus('ICE failed — restarting…');
        unawaited(_attemptIceRestart());
      }
    };

    pc.onConnectionState = (state) {
      _log('onConnectionState=$state');
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        final wasReconnecting = phase == CallPhase.reconnecting;
        phase = CallPhase.connected;
        _callWasConnected = true;
        _iceRestartAttempts = 0;
        unawaited(soundService.stopCallAudio());
        if (_pc != null) {
          unawaited(_applyMediaEncoderQuality(_pc!));
        }
        unawaited(
          wasReconnecting
              ? reconcileAndReassertDevices(reassertActive: true)
              : _applySavedAudioSelections(),
        );
        _schedulePostConnectDeviceReassert();
        _scheduleRemoteVideoRebindIfNeeded();
        _startTimers();
        _syncMini();
        _setStatus('Connected');
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        phase = CallPhase.reconnecting;
        _syncMini();
        _setStatus('Reconnecting…');
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        unawaited(_attemptIceRestart());
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        if (phase != CallPhase.idle) {
          unawaited(_cleanup(CallPhase.ended));
        }
      }
    };

    return pc;
  }

  Future<void> _attemptIceRestart() async {
    final pc = _pc;
    final targetRoomId = roomId;
    final targetCallId = callId;
    final targetPartyId = _partyId;
    if (pc == null ||
        targetRoomId == null ||
        targetCallId == null ||
        targetPartyId == null) {
      return;
    }
    if (_iceRestartInFlight || _negotiating) return;

    final now = _nowMs();
    if (_lastIceRestartMs > 0 && now - _lastIceRestartMs < _iceRestartCooldownMs) {
      return;
    }
    if (_iceRestartAttempts >= _maxIceRestartAttempts) {
      await _cleanup(
        CallPhase.error,
        error: 'Connection lost after $_maxIceRestartAttempts ICE restart attempts',
      );
      return;
    }

    // Only initiate an ICE-restart offer when signaling state is stable so we
    // do not clobber an in-flight offer/answer exchange.
    final sigState = pc.signalingState;
    if (sigState != null &&
        sigState != RTCSignalingState.RTCSignalingStateStable) {
      _log('_attemptIceRestart deferred: signalingState=$sigState');
      return;
    }

    _iceRestartInFlight = true;
    _negotiating = true;
    _iceRestartAttempts++;
    _lastIceRestartMs = now;
    final gen = _sessionGeneration;
    bool isStillSameCall() =>
        !_disposed &&
        gen == _sessionGeneration &&
        callId == targetCallId &&
        roomId == targetRoomId &&
        _pc == pc;
    try {
      phase = CallPhase.reconnecting;
      _syncMini();
      notifyListeners();

      try {
        await pc.restartIce();
      } catch (_) {}
      if (!isStillSameCall()) return;

      final rawOffer = await pc.createOffer({
        'iceRestart': true,
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': isVideo,
      });
      if (!isStillSameCall()) return;

      final tunedSdp = CallAudioConfig.tuneAudioSdp(
        rawOffer.sdp ?? '',
        isVideo: isVideo,
      );
      final tunedOffer = RTCSessionDescription(
        tunedSdp,
        rawOffer.type ?? 'offer',
      );
      await pc.setLocalDescription(tunedOffer);
      if (!isStillSameCall()) return;

      final meta = _buildLocalStreamMetadataMap();
      await matrixService.sendCallEvent(
        roomId: targetRoomId,
        eventType: 'm.call.negotiate',
        contentJson: CallSignalingUtils.buildNegotiateJson(
          callId: targetCallId,
          partyId: targetPartyId,
          descriptionType: 'offer',
          sdp: tunedOffer.sdp ?? '',
          screenStreamId: screenSharing ? _screenStream?.id : null,
          streamMetadata: meta,
        ),
      );
      _log('ICE restart offer #$_iceRestartAttempts sent via m.call.negotiate');
    } catch (e) {
      _log('_attemptIceRestart ERR: $e');
      if (isStillSameCall() && _iceRestartAttempts >= _maxIceRestartAttempts) {
        await _cleanup(
          CallPhase.error,
          error: 'Connection lost (ICE restart failed)',
        );
      }
    } finally {
      _iceRestartInFlight = false;
      _negotiating = false;
    }
  }

  Future<void> _flushCandidates() async {
    _candidateFlushTimer?.cancel();
    _candidateFlushTimer = null;
    if (_pendingOutgoingCandidates.isEmpty || roomId == null || callId == null || _partyId == null) {
      return;
    }
    final batch = List<Map<String, dynamic>>.from(_pendingOutgoingCandidates);
    _pendingOutgoingCandidates.clear();
    _sentCandidateCount += batch.length;
    try {
      await matrixService.sendCallEvent(
        roomId: roomId!,
        eventType: 'm.call.candidates',
        contentJson: CallSignalingUtils.buildCandidatesJson(
          callId: callId!,
          partyId: _partyId!,
          candidates: batch,
        ),
      );
      debugPrint('[BRISK_CALL] Sent ${batch.length} candidates (total=$_sentCandidateCount)');
    } catch (e) {
      debugPrint('[BRISK_CALL] Failed to send candidates: $e');
    }
  }

  Future<void> _bindVideoRenderer(
    RTCVideoRenderer renderer,
    MediaStream stream, {
    String? trackId,
  }) async {
    if (!_renderersReady) return;
    try {
      if (trackId != null && trackId.isNotEmpty) {
        await renderer.setSrcObject(stream: stream, trackId: trackId);
      } else {
        renderer.srcObject = stream;
      }
    } catch (_) {
      try {
        renderer.srcObject = stream;
      } catch (_) {}
    }
  }

  void _scheduleRemoteVideoRebindIfNeeded() {
    if (!_renderersReady || _disposed || !isInCall) return;
    _remoteVideoRebindTimer?.cancel();
    _remoteVideoRebindTimer = Timer(const Duration(milliseconds: 400), () {
      if (_disposed || !isInCall || !_renderersReady) return;
      final stream = _remoteStream;
      if (stream == null || !hasRemoteStream) return;
      final val = remoteRenderer.value;
      if (val.width <= 0 || val.height <= 0) {
        _log('Re-binding remote video renderer (stream=${stream.id} track=$_remoteVideoTrackId)');
        unawaited(
          _bindVideoRenderer(
            remoteRenderer,
            stream,
            trackId: _remoteVideoTrackId,
          ),
        );
      }
    });
  }

  void _schedulePostConnectDeviceReassert() {
    if (_disposed || !isInCall || _platform != CallAudioPlatform.windows) return;
    _postConnectDeviceReassertTimer?.cancel();
    _postConnectDeviceReassertTimer = Timer(const Duration(milliseconds: 600), () {
      if (_disposed || !isInCall) return;
      unawaited(_applySavedAudioSelections());
    });
  }

  Future<void> _preferHardwareVideoCodec(RTCPeerConnection pc) async {
    try {
      final caps = await getRtpSenderCapabilities('video');
      final allCodecs = caps.codecs ?? const [];
      if (allCodecs.isEmpty) return;
      final ordered = CallAudioConfig.orderVideoCodecPreferences(allCodecs);
      if (ordered.isEmpty) return;
      final transceivers = await pc.getTransceivers();
      for (final t in transceivers) {
        if (t.sender.track?.kind == 'video') {
          await t.setCodecPreferences(ordered);
        }
      }
    } catch (e) {
      debugPrint('[BRISK_CALL] _preferHardwareVideoCodec err: $e');
    }
  }

  Future<void> _applyMediaEncoderQuality(RTCPeerConnection pc) async {
    try {
      final senders = await pc.getSenders();
      final audioMaxBitrate =
          CallAudioConfig.targetAudioBitrateBps(isVideo: isVideo);
      for (final sender in senders) {
        final kind = sender.track?.kind;
        if (kind == 'audio') {
          final params = sender.parameters;
          final encodings = params.encodings;
          if (encodings != null && encodings.isNotEmpty) {
            for (final enc in encodings) {
              enc.maxBitrate = audioMaxBitrate;
            }
            await sender.setParameters(params);
          }
        } else if (kind == 'video') {
          final params = sender.parameters;
          final encodings = params.encodings;
          if (encodings != null && encodings.isNotEmpty) {
            for (final enc in encodings) {
              enc.maxBitrate = 2500000;
              enc.minBitrate = 450000;
              enc.maxFramerate = 30;
              enc.scaleResolutionDownBy = 1.0;
            }
          }
          // Keep full 720p resolution rather than downscaling to 180p/360p during
          // brief congestion or initial bandwidth ramp-up.
          params.degradationPreference =
              RTCDegradationPreference.MAINTAIN_RESOLUTION;
          await sender.setParameters(params);
        }
      }
    } catch (e) {
      debugPrint('[BRISK_CALL] _applyMediaEncoderQuality err: $e');
    }
  }

  Future<void> _applyVideoEncoderQuality(RTCPeerConnection pc) =>
      _applyMediaEncoderQuality(pc);

  Future<MediaStream> _captureLocalMedia(bool video) async {
    final primary = CallAudioConfig.buildMediaConstraints(
      video: video,
      audioDeviceId: selectedAudioInputId,
      audioOutputDeviceId: selectedAudioOutputId,
      videoDeviceId: selectedVideoInputId,
      platform: _platform,
    );
    MediaStream stream;
    try {
      stream = await _getUserMedia(primary);
    } catch (e) {
      debugPrint(
        '[BRISK_CALL] getUserMedia primary failed ($e), retrying with preferred devices & relaxed sample format',
      );
      try {
        stream = await _getUserMedia({
          'audio': CallAudioConfig.buildAudioConstraints(
            deviceId: selectedAudioInputId,
            outputDeviceId: selectedAudioOutputId,
            platform: _platform,
            includeSampleFormat: false,
          ),
          'video': video,
        });
      } catch (_) {
        try {
          stream = await _getUserMedia({
            'audio': CallAudioConfig.buildAudioConstraints(
              deviceId: null,
              outputDeviceId: selectedAudioOutputId,
              platform: _platform,
              includeSampleFormat: false,
            ),
            'video': video,
          });
        } catch (_) {
          stream = await _getUserMedia({
            'audio': CallAudioConfig.buildAudioConstraints(
              deviceId: null,
              outputDeviceId: selectedAudioOutputId,
              platform: _platform,
              includeSampleFormat: false,
            ),
            'video': false,
          });
        }
      }
    }
    for (final audioTrack in stream.getAudioTracks()) {
      _attachAudioTrackEndedHandler(audioTrack);
    }
    return stream;
  }

  Future<void> _applySavedAudioSelections() async {
    await _ensureDevicePrefsLoaded();
    _syncSelectedDevicesFromPreferences();
    final savedIn = selectedAudioInputId;
    if (savedIn != null &&
        audioInputDevices.any((d) => d.deviceId == savedIn)) {
      try {
        await _selectAudioInputNative(savedIn);
      } catch (e) {
        _log('_applySavedAudioSelections input skipped: $e');
      }
    }
    final savedOut = selectedAudioOutputId;
    if (savedOut != null &&
        audioOutputDevices.any((d) => d.deviceId == savedOut)) {
      try {
        await _selectAudioOutputNative(savedOut);
        _syncSpeakerphoneStateFromOutput(savedOut);
      } catch (e) {
        _log('_applySavedAudioSelections output skipped: $e');
      }
    }
  }

  Future<void> startCall({
    required String targetRoomId,
    required String targetPeerName,
    required bool video,
    bool isGroupCall = false,
    String? targetPeerUserId,
  }) async {
    if (isInCall) return;
    try {
      await _ensureRenderers();
      roomId = targetRoomId;
      peerName = targetPeerName;
      _peerUserId = targetPeerUserId;
      _callDirection = CallDirection.outgoing;
      _callWasConnected = false;
      _callStartTs = _nowMs();
      _iceRestartAttempts = 0;
      _lastIceRestartMs = 0;
      callId = CallSignalingUtils.generateId('call');
      _partyId = CallSignalingUtils.generateId('party');
      isVideo = video;
      this.isGroupCall = isGroupCall;
      cameraEnabled = video;
      speakerphoneOn = video;
      micMuted = false;
      remoteMuted = false;
      remoteVideoMuted = false;
      screenSharing = false;
      remoteIsScreenSharing = false;
      remoteHasSeparateScreenTrack = false;
      _remoteVideoTrackId = null;
      _remoteScreenStreamId = null;
      _remoteScreenTrackId = null;
      _remoteScreenStream = null;
      _remoteVideoStreams.clear();
      _peerSupportsDualVideo = false;
      _screenSender = null;
      _screenShareReplacedTrack = false;
      _negotiating = false;
      hasRemoteStream = false;
      stageExpanded = true;
      errorMessage = null;
      _remoteDescSet = false;
      _selectAnswerSent = false;
      _sentCandidateCount = 0;
      _receivedCandidateCount = 0;
      _pendingRemoteCandidates.clear();
      phase = CallPhase.outgoingRinging;
      if (soundEnabledProvider?.call() ?? true) {
        unawaited(soundService.startRingback());
      }
      _setStatus('Starting media…');

      if (enablePlatformAudioSession) {
        await CallAudioConfig.configureAudioSession(
          isVideo: video,
          preferSpeaker: speakerphoneOn,
          platform: _platform,
        );
      }

      await _ensureDevicePrefsLoaded();
      await refreshDevices();
      _syncSelectedDevicesFromPreferences();

      _localStream = await _captureLocalMedia(video);
      for (final t in _localStream!.getTracks()) {
        t.enabled = true;
      }
      if (_renderersReady) {
        localRenderer.srcObject = _localStream;
      }
      await refreshDevices();
      _syncSelectedDevicesFromPreferences();
      await _applySavedAudioSelections();

      _pc = await _createPeerConnection();
      for (final track in _localStream!.getTracks()) {
        await _pc!.addTrack(track, _localStream!);
      }
      if (video && _platform == CallAudioPlatform.macos) {
        await _preferHardwareVideoCodec(_pc!);
      }
      await _applyMediaEncoderQuality(_pc!);

      final rawOffer = await _pc!.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': video,
      });
      final tunedOfferSdp = CallAudioConfig.tuneAudioSdp(
        rawOffer.sdp ?? '',
        isVideo: video,
      );
      final offer = RTCSessionDescription(
        tunedOfferSdp,
        rawOffer.type ?? 'offer',
      );
      await _pc!.setLocalDescription(offer);

      await matrixService.sendCallEvent(
        roomId: targetRoomId,
        eventType: 'm.call.invite',
        contentJson: _injectDualVideoFields(
          CallSignalingUtils.buildInviteJson(
            callId: callId!,
            partyId: _partyId!,
            sdpOffer: offer.sdp ?? '',
            streamId: _localStream?.id,
            audioMuted: micMuted,
            videoMuted: !cameraEnabled,
          ),
        ),
      );
      _setStatus('Invite sent — waiting for answer…');
    } catch (e) {
      await _cleanup(CallPhase.error, error: e.toString());
    }
  }

  Future<void> acceptCall({bool? withVideo}) async {
    final invite = _pendingInvite;
    if (invite == null || roomId == null || callId == null) return;
    final answerVideo = withVideo ?? isVideo;
    unawaited(notificationService.cancelCallNotifications(callId: callId));
    try {
      await _ensureRenderers();
      _pendingInvite = null;
      _partyId = CallSignalingUtils.generateId('party');
      _iceRestartAttempts = 0;
      _lastIceRestartMs = 0;
      isVideo = answerVideo;
      cameraEnabled = answerVideo;
      speakerphoneOn = answerVideo;
      micMuted = false;
      remoteMuted = false;
      remoteVideoMuted = false;
      remoteIsScreenSharing = false;
      remoteHasSeparateScreenTrack = false;
      _remoteVideoTrackId = null;
      _remoteScreenStreamId = null;
      _remoteScreenTrackId = null;
      _remoteScreenStream = null;
      _remoteVideoStreams.clear();
      _peerSupportsDualVideo = false;
      _screenSender = null;
      _screenShareReplacedTrack = false;
      _negotiating = false;
      hasRemoteStream = false;
      stageExpanded = true;
      phase = CallPhase.connecting;
      unawaited(soundService.stopCallAudio());
      _setStatus('Accepting call…');

      if (enablePlatformAudioSession) {
        await CallAudioConfig.configureAudioSession(
          isVideo: answerVideo,
          preferSpeaker: speakerphoneOn,
          platform: _platform,
        );
      }

      await _ensureDevicePrefsLoaded();
      await refreshDevices();
      _syncSelectedDevicesFromPreferences();

      _localStream = await _captureLocalMedia(answerVideo);
      for (final t in _localStream!.getTracks()) {
        t.enabled = true;
      }
      if (_renderersReady) {
        localRenderer.srcObject = _localStream;
      }
      await refreshDevices();
      _syncSelectedDevicesFromPreferences();
      await _applySavedAudioSelections();

      _pc = await _createPeerConnection();

      // In WebRTC Unified Plan, apply the remote offer BEFORE adding local tracks
      // so outgoing tracks bind cleanly to the matching m-lines.
      _updateRemoteStreamMetadata(invite.content);
      final offerMap = invite.content['offer'] as Map<String, dynamic>?;
      final offerSdp = offerMap?['sdp'] as String? ?? '';
      _log('acceptCall remote offer: len=${offerSdp.length} audio=${offerSdp.contains("m=audio")} video=${offerSdp.contains("m=video")}');
      await _pc!.setRemoteDescription(RTCSessionDescription(offerSdp, 'offer'));
      _remoteDescSet = true;
      await _drainRemoteCandidates();

      for (final track in _localStream!.getTracks()) {
        _log('acceptCall addTrack kind=${track.kind} enabled=${track.enabled}');
        await _pc!.addTrack(track, _localStream!);
      }
      if (answerVideo && _platform == CallAudioPlatform.macos) {
        await _preferHardwareVideoCodec(_pc!);
      }
      await _applyMediaEncoderQuality(_pc!);

      final rawAnswer = await _pc!.createAnswer();
      final tunedAnswerSdp = CallAudioConfig.tuneAudioSdp(
        rawAnswer.sdp ?? '',
        isVideo: answerVideo,
      );
      final answer = RTCSessionDescription(
        tunedAnswerSdp,
        rawAnswer.type ?? 'answer',
      );
      _log('acceptCall local answer: len=${answer.sdp?.length ?? 0}');
      await _pc!.setLocalDescription(answer);

      await matrixService.sendCallEvent(
        roomId: roomId!,
        eventType: 'm.call.answer',
        contentJson: _injectDualVideoFields(
          CallSignalingUtils.buildAnswerJson(
            callId: callId!,
            partyId: _partyId!,
            sdpAnswer: answer.sdp ?? '',
            streamId: _localStream?.id,
            audioMuted: micMuted,
            videoMuted: !cameraEnabled,
          ),
        ),
      );
      _setStatus('Answer sent — establishing media…');
    } catch (e) {
      await _cleanup(CallPhase.error, error: e.toString());
    }
  }

  Future<void> declineCall() async {
    final targetRoomId = roomId;
    final targetCallId = callId;
    final pid = _partyId ?? CallSignalingUtils.generateId('party');
    if (targetCallId != null && targetCallId.isNotEmpty) {
      _rememberLru(_endedCallIds, targetCallId, _maxEndedCallIds);
    }
    if (targetRoomId != null && targetCallId != null) {
      unawaited(
        matrixService
            .sendCallEvent(
              roomId: targetRoomId,
              eventType: 'm.call.reject',
              contentJson: CallSignalingUtils.buildRejectJson(
                callId: targetCallId,
                partyId: pid,
              ),
            )
            .catchError((_) {}),
      );
    }
    if (targetRoomId != null && targetRoomId.isNotEmpty) {
      onCallEnded?.call(targetRoomId, targetCallId);
    }
    await _cleanup(CallPhase.idle, recordOutcome: CallOutcome.declined);
  }

  Future<void> hangUp() async {
    final targetRoomId = roomId;
    final targetCallId = callId;
    final pid = _partyId ?? CallSignalingUtils.generateId('party');
    if (targetCallId != null && targetCallId.isNotEmpty) {
      _rememberLru(_endedCallIds, targetCallId, _maxEndedCallIds);
    }
    if (targetRoomId != null && targetCallId != null) {
      unawaited(
        matrixService
            .sendCallEvent(
              roomId: targetRoomId,
              eventType: 'm.call.hangup',
              contentJson: CallSignalingUtils.buildHangupJson(
                callId: targetCallId,
                partyId: pid,
              ),
            )
            .catchError((_) {}),
      );
    }
    if (targetRoomId != null && targetRoomId.isNotEmpty) {
      onCallEnded?.call(targetRoomId, targetCallId);
    }
    final outcome = _callWasConnected
        ? CallOutcome.answered
        : (_callDirection == CallDirection.outgoing
            ? CallOutcome.cancelled
            : CallOutcome.declined);
    await _cleanup(CallPhase.idle, recordOutcome: outcome);
  }

  String _injectDualVideoFields(
    String baseJson, {
    String? screenStreamId,
  }) {
    final map = jsonDecode(baseJson) as Map<String, dynamic>;
    map['brisk_dual_video'] = true;
    if (screenStreamId != null && screenStreamId.isNotEmpty) {
      map['screen_stream_id'] = screenStreamId;
    }
    return jsonEncode(map);
  }

  Map<String, dynamic> _buildLocalStreamMetadataMap() {
    final map = <String, dynamic>{};
    if (_screenShareReplacedTrack && screenSharing && _screenStream != null) {
      map[_screenStream!.id] = {
        'purpose': 'm.screenshare',
        'audio_muted': micMuted,
        'video_muted': !cameraEnabled,
      };
      return map;
    }
    if (_localStream != null) {
      map[_localStream!.id] = {
        'purpose': 'm.usermedia',
        'audio_muted': micMuted,
        'video_muted': !cameraEnabled,
      };
    }
    if (screenSharing && _screenStream != null) {
      map[_screenStream!.id] = {
        'purpose': 'm.screenshare',
        'audio_muted': true,
        'video_muted': false,
      };
    }
    return map;
  }

  void _sendStreamMetadataChanged() {
    if (roomId == null || callId == null || _partyId == null) return;
    final meta = _buildLocalStreamMetadataMap();
    if (meta.isEmpty) return;
    final payload = <String, dynamic>{
      'call_id': callId!,
      'party_id': _partyId!,
      'version': '1',
      'brisk_dual_video': true,
      if (screenSharing && _screenStream != null) 'screen_stream_id': _screenStream!.id,
      'sdp_stream_metadata': meta,
    };
    unawaited(
      matrixService
          .sendCallEvent(
            roomId: roomId!,
            eventType: 'm.call.sdp_stream_metadata_changed',
            contentJson: jsonEncode(payload),
          )
          .catchError((_) {}),
    );
  }

  Future<void> _sendNegotiateOffer() async {
    final pc = _pc;
    if (pc == null || roomId == null || callId == null || _partyId == null) return;
    if (_negotiating) return;
    _negotiating = true;
    try {
      final rawOffer = await pc.createOffer();
      final tunedSdp = CallAudioConfig.tuneAudioSdp(
        rawOffer.sdp ?? '',
        isVideo: isVideo,
      );
      final offer = RTCSessionDescription(tunedSdp, rawOffer.type ?? 'offer');
      await pc.setLocalDescription(offer);
      final meta = _buildLocalStreamMetadataMap();
      await matrixService.sendCallEvent(
        roomId: roomId!,
        eventType: 'm.call.negotiate',
        contentJson: CallSignalingUtils.buildNegotiateJson(
          callId: callId!,
          partyId: _partyId!,
          descriptionType: 'offer',
          sdp: offer.sdp ?? '',
          screenStreamId: screenSharing ? _screenStream?.id : null,
          streamMetadata: meta,
        ),
      );
      _log('sent m.call.negotiate offer (dualScreen=${_screenSender != null})');
    } catch (e) {
      _log('_sendNegotiateOffer ERR: $e');
    } finally {
      _negotiating = false;
    }
  }

  void _clearRemoteScreenState() {
    _remoteScreenStreamId = null;
    _remoteScreenTrackId = null;
    _remoteScreenStream = null;
    remoteHasSeparateScreenTrack = false;
    remoteIsScreenSharing = false;
    if (_renderersReady) {
      remoteScreenRenderer.srcObject = null;
    }
    if (_remoteStream != null && remoteRenderer.srcObject != _remoteStream) {
      remoteRenderer.srcObject = _remoteStream;
    }
  }

  Future<bool> _startAndroidScreenShareService() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _miniPanelChannel.invokeMethod<bool>('startScreenShareService', {
        'title': peerName ?? 'Brisk Call',
        'subtitle': 'Call in progress',
        'cameraOn': cameraEnabled,
        'micMuted': micMuted,
      });
      if (ok == true) {
        _androidScreenShareServiceStarted = true;
        return true;
      }
      _log('startScreenShareService returned $ok');
      return false;
    } on MissingPluginException {
      _log('startScreenShareService not implemented on Android host');
      return true;
    } catch (e) {
      _log('startScreenShareService ERR: $e');
      return false;
    }
  }

  Future<void> _stopAndroidScreenShareService() async {
    if (!Platform.isAndroid || !_androidScreenShareServiceStarted) return;
    _androidScreenShareServiceStarted = false;
    try {
      await _miniPanelChannel.invokeMethod<bool>('stopScreenShareService', {
        'title': peerName ?? 'Brisk Call',
        'subtitle': 'Call in progress',
        'cameraOn': cameraEnabled,
        'micMuted': micMuted,
      });
    } on MissingPluginException {
      _log('stopScreenShareService not implemented on Android host');
    } catch (e) {
      _log('stopScreenShareService ERR: $e');
    }
  }

  String _screenSharePermissionHint() {
    if (Platform.isAndroid) {
      return 'Check Screen Capture permission.';
    }
    if (Platform.isIOS) {
      return 'Check Screen Broadcast permission.';
    }
    if (Platform.isMacOS) {
      return 'Check System Settings → Privacy & Security → Screen Recording.';
    }
    if (Platform.isWindows) {
      return 'Check Windows screen capture settings.';
    }
    return 'Check screen capture permission.';
  }

  void toggleMic() {
    micMuted = !micMuted;
    final tracks = _localStream?.getAudioTracks() ?? const [];
    for (final t in tracks) {
      t.enabled = !micMuted;
    }
    _sendStreamMetadataChanged();
    _syncMini();
    notifyListeners();
  }

  Future<void> toggleCamera() async {
    final tracks = _localStream?.getVideoTracks() ?? const [];
    if (tracks.isEmpty) return;
    cameraEnabled = !cameraEnabled;
    for (final t in tracks) {
      t.enabled = cameraEnabled;
    }
    _sendStreamMetadataChanged();
    _syncMini();
    notifyListeners();
  }

  bool get _isDesktop => Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  Future<List<DesktopCapturerSource>> listScreenSources({bool includeWindows = false}) async {
    if (!_isDesktop) return const [];
    try {
      final types = includeWindows
          ? [SourceType.Screen, SourceType.Window]
          : [SourceType.Screen];
      final sources = await desktopCapturer.getSources(
        types: types,
        thumbnailSize: ThumbnailSize(320, 200),
      );
      _log('listScreenSources(includeWindows=$includeWindows): found ${sources.length} sources');
      return sources;
    } catch (e) {
      _log('listScreenSources ERR: $e');
      return const [];
    }
  }

  Future<void> toggleScreenShare({DesktopCapturerSource? selectedSource}) async {
    if (_pc == null) return;
    try {
      if (screenSharing) {
        await _stopScreenShare();
        return;
      }

      errorMessage = null;
      Map<String, dynamic> constraints;

      if (_isDesktop) {
        DesktopCapturerSource? target = selectedSource;
        if (target == null) {
          final sources = await desktopCapturer.getSources(types: [SourceType.Screen]);
          _log('toggleScreenShare: screens=${sources.length}');
          target = sources.firstOrNull;
        }
        constraints = target != null
            ? {
                'video': {
                  'deviceId': {'exact': target.id},
                  'mandatory': {'frameRate': 30.0},
                },
                'audio': false,
              }
            : {'video': true, 'audio': false};
        _log('getDisplayMedia starting target=${target?.name ?? "default"} id=${target?.id ?? "auto"}');
      } else if (Platform.isAndroid) {
        // Android 14-16 requires MediaProjection consent BEFORE starting the
        // foreground service with MEDIA_PROJECTION type. Request every time
        // because consent tokens are single-use.
        final granted = await Helper.requestCapturePermission();
        if (!granted) {
          _log('screenShare consent cancelled on Android');
          return;
        }
        final serviceOk = await _startAndroidScreenShareService();
        if (!serviceOk) {
          _log('startScreenShareService denied or timed out');
          errorMessage = 'Could not start screen sharing service. ${_screenSharePermissionHint()}';
          notifyListeners();
          return;
        }
        constraints = {'video': true, 'audio': false};
        _log('getDisplayMedia starting on Android');
      } else {
        constraints = {'video': true, 'audio': false};
        _log('getDisplayMedia starting on mobile');
      }

      final stream = await navigator.mediaDevices.getDisplayMedia(constraints);
      final videoTracks = stream.getVideoTracks();
      if (videoTracks.isEmpty) {
        await stream.dispose();
        await _stopAndroidScreenShareService();
        throw Exception('No video track returned by screen capture.');
      }
      final screenTrack = videoTracks.first;
      screenTrack.enabled = true;
      screenTrack.onEnded = () {
        if (screenSharing) {
          unawaited(_stopScreenShare());
        }
      };

      _screenStream = stream;
      var needsNegotiate = false;

      if (_peerSupportsDualVideo) {
        // Brisk-to-Brisk dual video: keep webcam track live and send screen as a separate track.
        _screenSender = await _pc!.addTrack(screenTrack, stream);
        _screenShareReplacedTrack = false;
        needsNegotiate = true;
        _log('screenShare addTrack (dual video) sender=${_screenSender?.senderId}');
      } else {
        // Legacy single-track peer (e.g. Element): swap active video sender via replaceTrack.
        var replaced = false;
        final senders = await _pc!.getSenders();
        for (final s in senders) {
          final isVideoSender = s.track?.kind == 'video' || (s.track == null && isVideo);
          if (isVideoSender) {
            await s.replaceTrack(screenTrack);
            replaced = true;
            _screenShareReplacedTrack = true;
            _screenSender = null;
            _log('screenShare replaceTrack OK on sender=${s.senderId}');
            break;
          }
        }
        if (!replaced) {
          _screenSender = await _pc!.addTrack(screenTrack, stream);
          _screenShareReplacedTrack = false;
          needsNegotiate = true;
          _log('screenShare addTrack (no prior video sender)');
        }
      }

      screenRenderer.srcObject = stream;
      screenSharing = true;
      _updateMiniFrameTimer();
      _sendStreamMetadataChanged();
      if (needsNegotiate) {
        await _sendNegotiateOffer();
      }
      _log('screenShare ACTIVE track=${screenTrack.id} stream=${stream.id} dual=${_screenSender != null}');
      notifyListeners();
    } catch (e) {
      await _stopAndroidScreenShareService();
      _log('screenShare FAILED: $e');
      errorMessage = 'Screen share failed: $e\n${_screenSharePermissionHint()}';
      notifyListeners();
    }
  }

  Future<void> _stopScreenShare() async {
    final screenSender = _screenSender;
    _screenSender = null;
    final wasReplaced = _screenShareReplacedTrack;
    _screenShareReplacedTrack = false;
    var needsNegotiate = false;

    if (screenSender != null) {
      try {
        await _pc?.removeTrack(screenSender);
        needsNegotiate = true;
        _log('screenShare removeTrack OK (dual video)');
      } catch (e) {
        _log('screenShare removeTrack ERR: $e');
      }
    } else if (wasReplaced) {
      final camTrack = _localStream?.getVideoTracks().firstOrNull;
      final senders = await _pc?.getSenders() ?? const <RTCRtpSender>[];
      for (final s in senders) {
        if (s.track?.kind == 'video') {
          await s.replaceTrack(camTrack);
          _log('screenShare stopped -> restored camera=${camTrack != null}');
          break;
        }
      }
    }

    for (final t in _screenStream?.getTracks() ?? const <MediaStreamTrack>[]) {
      await t.stop();
    }
    await _screenStream?.dispose();
    _screenStream = null;

    await _stopAndroidScreenShareService();

    screenRenderer.srcObject = null;
    if (localRenderer.srcObject != _localStream) {
      localRenderer.srcObject = _localStream;
    }
    screenSharing = false;
    _updateMiniFrameTimer();
    _sendStreamMetadataChanged();
    if (needsNegotiate) {
      await _sendNegotiateOffer();
    }
    notifyListeners();
  }

  Future<void> switchVideoDevice(
    String deviceId, {
    bool persistPreference = true,
  }) async {
    Future<void>? persistFuture;
    if (persistPreference) {
      _preferredVideoInputId = deviceId;
      _preferredVideoInputLabel =
          _labelForDevice(videoDevices, deviceId) ?? _preferredVideoInputLabel;
      persistFuture = _persistPreferredDevice(
        idKey: _kPrefVideoInputId,
        labelKey: _kPrefVideoInputLabel,
        deviceId: deviceId,
        label: _preferredVideoInputLabel,
      );
    }
    final pc = _pc;
    if (pc == null) {
      selectedVideoInputId = deviceId;
      notifyListeners();
      if (persistFuture != null) await persistFuture;
      return;
    }
    try {
      final videoConstraints = CallAudioConfig.buildVideoConstraints(
        deviceId: deviceId,
        platform: _platform,
      );
      final stream = await _getUserMedia({
        'video': videoConstraints,
        'audio': false,
      });
      final newTrack = stream.getVideoTracks().firstOrNull;
      if (newTrack == null) {
        await stream.dispose();
        return;
      }
      newTrack.enabled = cameraEnabled;
      final oldTracks = List<MediaStreamTrack>.from(_localStream?.getVideoTracks() ?? const []);
      if (!_screenShareReplacedTrack) {
        final senders = await pc.getSenders();
        for (final s in senders) {
          final isScreenSender = _screenSender != null && s.senderId == _screenSender!.senderId;
          if (!isScreenSender && s.track?.kind == 'video') {
            await s.replaceTrack(newTrack);
          }
        }
        await _applyVideoEncoderQuality(pc);
      }
      if (_localStream != null) {
        for (final old in oldTracks) {
          await _localStream!.removeTrack(old);
        }
        await _localStream!.addTrack(newTrack);
      }
      if (_renderersReady) {
        localRenderer.srcObject = _localStream ?? stream;
      }
      _updateMiniFrameTimer();
      for (final old in oldTracks) {
        await old.stop();
      }
      selectedVideoInputId = deviceId;
      notifyListeners();
      if (persistFuture != null) await persistFuture;
    } catch (e) {
      _log('switchVideoDevice ERR: $e');
      if (persistFuture != null) await persistFuture;
    }
  }

  void _updateRemoteStreamMetadata(Map<String, dynamic> content) {
    var changed = false;
    if (content['brisk_dual_video'] == true && !_peerSupportsDualVideo) {
      _peerSupportsDualVideo = true;
      _log('peer supports brisk_dual_video=true');
    }

    var sharing = false;
    String? detectedScreenStreamId;
    final explicitScreenId = content['screen_stream_id'];
    if (explicitScreenId is String && explicitScreenId.isNotEmpty) {
      detectedScreenStreamId = explicitScreenId;
      sharing = true;
    }

    bool? nextRemoteMuted;
    bool? nextRemoteVideoMuted;
    final meta = content['sdp_stream_metadata'];
    if (meta is Map<String, dynamic>) {
      for (final entry in meta.entries) {
        final value = entry.value;
        if (value is Map<String, dynamic>) {
          final purpose = value['purpose'];
          if (purpose == 'm.screenshare') {
            sharing = true;
            detectedScreenStreamId ??= entry.key;
          } else {
            if (value['audio_muted'] is bool) {
              nextRemoteMuted = value['audio_muted'] as bool;
            }
            if (value['video_muted'] is bool) {
              nextRemoteVideoMuted = value['video_muted'] as bool;
            }
          }
        }
      }
    } else if (explicitScreenId == null) {
      // No stream metadata present in this event — do not clear existing screen state.
      sharing = remoteIsScreenSharing;
    }

    if (sharing && detectedScreenStreamId != null) {
      _remoteScreenStreamId = detectedScreenStreamId;
      final knownScreen = _remoteVideoStreams[detectedScreenStreamId];
      if (knownScreen != null) {
        if (remoteScreenRenderer.srcObject?.id != knownScreen.id) {
          _remoteScreenStream = knownScreen;
          _remoteScreenTrackId = knownScreen.getVideoTracks().firstOrNull?.id;
          remoteScreenRenderer.srcObject = knownScreen;
          remoteHasSeparateScreenTrack = true;
          changed = true;
        }
        // If onTrack previously placed this screen stream on remoteRenderer,
        // move remoteRenderer back to the non-screen webcam stream if present.
        if (remoteRenderer.srcObject?.id == knownScreen.id) {
          MediaStream? webcamStream;
          for (final entry in _remoteVideoStreams.entries) {
            if (entry.key != detectedScreenStreamId) {
              webcamStream = entry.value;
              break;
            }
          }
          if (webcamStream != null) {
            _remoteStream = webcamStream;
            remoteRenderer.srcObject = webcamStream;
            hasRemoteStream = true;
            changed = true;
          }
        }
      }
    } else if (!sharing && (remoteHasSeparateScreenTrack || _remoteScreenStreamId != null)) {
      _clearRemoteScreenState();
      changed = true;
    }

    if (remoteIsScreenSharing != sharing) {
      remoteIsScreenSharing = sharing;
      _log('remoteIsScreenSharing=$sharing separate=$remoteHasSeparateScreenTrack');
      changed = true;
    }
    if (nextRemoteMuted != null && remoteMuted != nextRemoteMuted) {
      remoteMuted = nextRemoteMuted;
      _log('remoteMuted=$remoteMuted');
      changed = true;
    }
    if (nextRemoteVideoMuted != null && remoteVideoMuted != nextRemoteVideoMuted) {
      remoteVideoMuted = nextRemoteVideoMuted;
      _log('remoteVideoMuted=$remoteVideoMuted');
      changed = true;
    }
    if (changed) notifyListeners();
  }

  bool _rememberLru(LinkedHashSet<String> set, String key, int maxSize) {
    final clean = key.trim();
    if (clean.isEmpty) return false;
    if (set.contains(clean)) {
      set.remove(clean);
      set.add(clean);
      return false;
    }
    set.add(clean);
    while (set.length > maxSize) {
      set.remove(set.first);
    }
    return true;
  }

  bool _isCurrentCallStale() {
    if (callId == null || _endedCallIds.contains(callId)) {
      return true;
    }
    if (phase == CallPhase.incomingRinging ||
        phase == CallPhase.outgoingRinging ||
        phase == CallPhase.connecting) {
      final started = _callStartTs;
      if (started != null && _nowMs() - started > _staleCallTimeoutMs) {
        return true;
      }
    }
    return false;
  }

  Future<void> _sendBusyReject({
    required String targetRoomId,
    required String targetCallId,
  }) async {
    final pid = _partyId ?? CallSignalingUtils.generateId('party');
    try {
      await matrixService.sendCallEvent(
        roomId: targetRoomId,
        eventType: 'm.call.reject',
        contentJson: CallSignalingUtils.buildRejectJson(
          callId: targetCallId,
          partyId: pid,
          reason: 'busy',
        ),
      );
      _log('Sent busy m.call.reject for callId=$targetCallId room=$targetRoomId');
    } catch (e) {
      _log('_sendBusyReject ERR: $e');
    }
  }

  /// Cleanly tears down any active, ringing, or failed call state when
  /// switching accounts or logging out so stale calls never leak across users.
  Future<void> resetForAccountSwitch() async {
    _sessionGeneration++;
    await _cleanup(
      CallPhase.idle,
      notify: false,
      recordHistory: false,
      rememberEndedCall: false,
    );
    _seenEventIds.clear();
    _endedCallIds.clear();
    _recordedCallIds.clear();
    speakerphoneOn = false;
    audioDiagnostics = const CallAudioDiagnostics();
    stageExpanded = true;
    notifyListeners();
  }

  bool _isOwnSenderSignal(CallSignalEvent ev) {
    if (ev.content['is_own_sender'] == true) return true;
    final myLabel = accountLabelProvider?.call().trim() ?? '';
    if (myLabel.isEmpty) return false;
    if (ev.senderId == myLabel) return true;
    final match = RegExp(r'@[^\s:]+:[^\s)]+').firstMatch(myLabel);
    return match != null && match.group(0) == ev.senderId;
  }

  void _enqueueSignal(CallSignalEvent ev) {
    final gen = _sessionGeneration;
    _signalQueue = _signalQueue.then((_) async {
      if (_disposed || gen != _sessionGeneration) return;
      try {
        await _handleSignal(ev, gen);
      } catch (e) {
        _log('_handleSignal ERR: $e');
      }
    });
  }

  Future<void> _handleSignal(CallSignalEvent ev, int gen) async {
    if (_disposed || gen != _sessionGeneration) return;
    final evCallId = ev.callId;
    if (evCallId == null || evCallId.isEmpty) return;

    final evId = ev.eventId;
    if (evId != null && evId.isNotEmpty) {
      if (!_rememberLru(_seenEventIds, evId, _maxSeenEventIds)) {
        _log('Ignoring duplicate signal eventId=$evId type=${ev.eventType}');
        return;
      }
    }

    _log('RX ${ev.eventType} from=${ev.senderId} callId=$evCallId');

    switch (ev.eventType) {
      case 'm.call.invite':
        if (CallSignalingUtils.isInviteStale(ev, nowMs: _nowMs())) {
          _log(
            'Ignoring stale m.call.invite callId=$evCallId '
            'originServerTs=${ev.originServerTs}',
          );
          return;
        }
        if (_endedCallIds.contains(evCallId)) {
          _log('Ignoring m.call.invite for already-ended callId=$evCallId');
          return;
        }
        if (isInCall && callId == evCallId) {
          _log('Ignoring duplicate m.call.invite for active callId=$evCallId');
          return;
        }

        if (isInCall) {
          if (_isCurrentCallStale()) {
            _log('Clearing stale call state (callId=$callId phase=$phase) for fresh invite $evCallId');
            await _cleanup(
              CallPhase.idle,
              recordOutcome: _callWasConnected
                  ? CallOutcome.answered
                  : (_callDirection == CallDirection.outgoing
                      ? CallOutcome.cancelled
                      : CallOutcome.missed),
            );
            if (_disposed || gen != _sessionGeneration) return;
          } else if (phase == CallPhase.outgoingRinging &&
              roomId == ev.roomId &&
              callId != null) {
            // Matrix VoIP glare resolution ONLY applies when simultaneously
            // calling the exact same room.
            if (CallSignalingUtils.incomingWinsGlare(
              localCallId: callId!,
              incomingCallId: evCallId,
            )) {
              final losingRoomId = roomId!;
              final losingCallId = callId!;
              final losingPartyId = _partyId ?? CallSignalingUtils.generateId('party');
              unawaited(
                matrixService
                    .sendCallEvent(
                      roomId: losingRoomId,
                      eventType: 'm.call.hangup',
                      contentJson: CallSignalingUtils.buildHangupJson(
                        callId: losingCallId,
                        partyId: losingPartyId,
                        reason: 'invite_timeout',
                      ),
                    )
                    .catchError((_) {}),
              );
              await _cleanup(
                CallPhase.idle,
                recordOutcome:
                    _callWasConnected ? CallOutcome.answered : CallOutcome.cancelled,
              );
              if (_disposed || gen != _sessionGeneration) return;
            } else {
              _log('Glare in room ${ev.roomId}: local callId=$callId wins over $evCallId');
              return;
            }
          } else {
            // Busy in another room or already active/ringing: explicitly reject
            // with busy instead of silently dropping.
            _rememberLru(_endedCallIds, evCallId, _maxEndedCallIds);
            await _sendBusyReject(
              targetRoomId: ev.roomId,
              targetCallId: evCallId,
            );
            return;
          }
        }

        if (_endedCallIds.contains(evCallId)) {
          _log('Ignoring m.call.invite for already-ended callId=$evCallId');
          return;
        }
        roomId = ev.roomId;
        callId = evCallId;
        peerName = ev.senderId;
        _peerUserId = ev.senderId;
        _callDirection = CallDirection.incoming;
        _callWasConnected = false;
        _callStartTs = _nowMs();
        isVideo = CallSignalingUtils.inviteHasVideo(ev.content);
        isGroupCall = ev.content['is_group'] == true;
        remoteMuted = false;
        _pendingInvite = ev;
        _remoteDescSet = false;
        _selectAnswerSent = false;
        _sentCandidateCount = 0;
        _receivedCandidateCount = 0;
        _pendingRemoteCandidates.clear();
        remoteIsScreenSharing = false;
        _updateRemoteStreamMetadata(ev.content);
        phase = CallPhase.incomingRinging;
        if (soundEnabledProvider?.call() ?? true) {
          unawaited(
            soundService.startRingtone(
              ringtoneProvider?.call() ?? BriskRingtone.warmMarimba,
            ),
          );
        }
        if (!_endedCallIds.contains(evCallId) &&
            (notificationsEnabledProvider?.call() ?? true)) {
          final maskCall = hideNotificationsProvider?.call() ?? false;
          unawaited(
            notificationService.showIncomingCallNotification(
              callId: callId ?? ev.senderId,
              peerName: maskCall ? 'Brisk' : (peerName ?? ev.senderId),
              accountLabel: maskCall ? '' : (accountLabelProvider?.call() ?? ''),
              isVideo: maskCall ? false : isVideo,
              isLocked: maskCall,
              isGroup: isGroupCall,
              senderName: maskCall ? null : (peerName ?? ev.senderId),
              roomId: roomId,
            ),
          );
        }
        _setStatus('Incoming call from ${ev.senderId}');

      case 'm.call.answer':
        if (_isOwnSenderSignal(ev)) {
          if (_partyId == null || ev.partyId != _partyId) {
            final alreadyEnded = _endedCallIds.contains(evCallId);
            _rememberLru(_endedCallIds, evCallId, _maxEndedCallIds);
            unawaited(notificationService.cancelCallNotifications(callId: evCallId));
            if (!alreadyEnded) {
              onCallEnded?.call(ev.roomId, evCallId);
            }
            if (evCallId == callId) {
              await _cleanup(CallPhase.idle, recordOutcome: CallOutcome.answered);
            }
          }
          return;
        }
        if (evCallId != callId || _pc == null) return;
        final ansMap = ev.content['answer'] as Map<String, dynamic>?;
        final sdp = ansMap?['sdp'] as String?;
        if (sdp == null) return;
        final remotePartyId = ev.partyId;

        _updateRemoteStreamMetadata(ev.content);
        phase = CallPhase.connecting;
        unawaited(soundService.stopCallAudio());
        _setStatus('Answer received — committing media…');

        await _pc!.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));
        _remoteDescSet = true;
        await _drainRemoteCandidates();

        // Matrix VoIP v1 requires m.call.select_answer for Element Web / Desktop!
        if (!_selectAnswerSent && remotePartyId != null && roomId != null && _partyId != null) {
          _selectAnswerSent = true;
          try {
            await matrixService.sendCallEvent(
              roomId: roomId!,
              eventType: 'm.call.select_answer',
              contentJson: CallSignalingUtils.buildSelectAnswerJson(
                callId: callId!,
                partyId: _partyId!,
                selectedPartyId: remotePartyId,
              ),
            );
            _setStatus('select_answer sent — negotiating ICE (tx:$_sentCandidateCount rx:$_receivedCandidateCount)…');
          } catch (e) {
            debugPrint('[BRISK_CALL] Failed to send select_answer: $e');
          }
        }

      case 'm.call.select_answer':
        if (_isOwnSenderSignal(ev)) {
          if (_partyId == null || ev.partyId != _partyId) {
            final alreadyEnded = _endedCallIds.contains(evCallId);
            _rememberLru(_endedCallIds, evCallId, _maxEndedCallIds);
            unawaited(notificationService.cancelCallNotifications(callId: evCallId));
            if (!alreadyEnded) {
              onCallEnded?.call(ev.roomId, evCallId);
            }
            if (evCallId == callId) {
              await _cleanup(CallPhase.idle, recordOutcome: CallOutcome.answered);
            }
          }
          return;
        }
        if (evCallId != callId) return;
        final selected = ev.content['selected_party_id'] as String?;
        if (selected != null && _partyId != null && selected != _partyId) {
          // Another device answered this call.
          _rememberLru(_endedCallIds, evCallId, _maxEndedCallIds);
          unawaited(notificationService.cancelCallNotifications(callId: evCallId));
          onCallEnded?.call(ev.roomId, evCallId);
          await _cleanup(CallPhase.idle, recordOutcome: CallOutcome.answered);
        } else {
          _setStatus('Call selected — negotiating ICE…');
        }

      case 'm.call.candidates':
        if (evCallId != callId) return;
        final list = ev.content['candidates'];
        if (list is! List) return;
        for (final item in list) {
          if (item is! Map<String, dynamic>) continue;
          final candStr = item['candidate'] as String?;
          if (candStr == null || candStr.isEmpty) continue;
          final typMatch = RegExp(r'typ (\w+)').firstMatch(candStr)?.group(1) ?? '?';
          _log('REMOTE cand: $typMatch mid=${item['sdpMid']} idx=${item['sdpMLineIndex']}');
          final cand = RTCIceCandidate(
            candStr,
            item['sdpMid'] as String?,
            (item['sdpMLineIndex'] as num?)?.toInt(),
          );
          _receivedCandidateCount++;
          if (_remoteDescSet && _pc != null) {
            try {
              await _pc!.addCandidate(cand);
            } catch (e) {
              _log('addCandidate ERR: $e');
            }
          } else {
            _pendingRemoteCandidates.add(cand);
          }
        }
        if (phase == CallPhase.connecting) {
          _setStatus('Negotiating ICE (tx:$_sentCandidateCount rx:$_receivedCandidateCount)…');
        }

      case 'm.call.sdp_stream_metadata_changed':
        if (evCallId != callId) return;
        if (ev.partyId != null && ev.partyId == _partyId) return;
        _updateRemoteStreamMetadata(ev.content);

      case 'm.call.negotiate':
        if (evCallId != callId || _pc == null) return;
        if (ev.partyId != null && ev.partyId == _partyId) return;
        final descMap = ev.content['description'] as Map<String, dynamic>?;
        final descType = descMap?['type'] as String?;
        final descSdp = descMap?['sdp'] as String?;
        if (descType == null || descSdp == null || descSdp.isEmpty) return;

        // Update metadata first so _remoteScreenStreamId is known before onTrack fires.
        _updateRemoteStreamMetadata(ev.content);

        final pc = _pc!;
        try {
          if (descType == 'offer') {
            if (pc.signalingState == RTCSignalingState.RTCSignalingStateHaveLocalOffer) {
              final remoteWins = CallSignalingUtils.incomingWinsGlare(
                localCallId: _partyId ?? '',
                incomingCallId: ev.partyId ?? '',
              );
              if (!remoteWins) {
                _log('m.call.negotiate glare ignored (local wins)');
                return;
              }
              await pc.setLocalDescription(RTCSessionDescription('', 'rollback'));
            }
            await pc.setRemoteDescription(RTCSessionDescription(descSdp, 'offer'));
            _remoteDescSet = true;
            await _drainRemoteCandidates();
            final rawAnswer = await pc.createAnswer();
            final tunedAnswerSdp = CallAudioConfig.tuneAudioSdp(
              rawAnswer.sdp ?? '',
              isVideo: isVideo,
            );
            final answer = RTCSessionDescription(
              tunedAnswerSdp,
              rawAnswer.type ?? 'answer',
            );
            await pc.setLocalDescription(answer);
            final meta = _buildLocalStreamMetadataMap();
            await matrixService.sendCallEvent(
              roomId: roomId!,
              eventType: 'm.call.negotiate',
              contentJson: CallSignalingUtils.buildNegotiateJson(
                callId: callId!,
                partyId: _partyId!,
                descriptionType: 'answer',
                sdp: answer.sdp ?? '',
                screenStreamId: screenSharing ? _screenStream?.id : null,
                streamMetadata: meta,
              ),
            );
            _log('handled m.call.negotiate offer -> sent answer');
            unawaited(_applySavedAudioSelections());
          } else if (descType == 'answer') {
            if (pc.signalingState == RTCSignalingState.RTCSignalingStateHaveLocalOffer) {
              await pc.setRemoteDescription(RTCSessionDescription(descSdp, 'answer'));
              _remoteDescSet = true;
              await _drainRemoteCandidates();
              _log('handled m.call.negotiate answer');
              unawaited(_applySavedAudioSelections());
            }
          }
        } catch (e) {
          _log('m.call.negotiate ERR: $e');
        }

      case 'm.call.reaction':
        if (evCallId != callId) return;
        if (ev.partyId != null && ev.partyId == _partyId) return;
        final emoji = ev.content['emoji'];
        if (emoji is String && emoji.trim().isNotEmpty && emoji.length <= 16) {
          _spawnReaction(
            emoji.trim(),
            isLocal: false,
            senderLabel: peerName ?? ev.senderId,
          );
        }

      case 'm.call.hangup':
        final isOwnHangup = _isOwnSenderSignal(ev);
        if (isOwnHangup && _partyId != null && ev.partyId == _partyId) {
          _rememberLru(_endedCallIds, evCallId, _maxEndedCallIds);
          unawaited(notificationService.cancelCallNotifications(callId: evCallId));
          return;
        }
        final alreadyEndedHangup = _endedCallIds.contains(evCallId);
        _rememberLru(_endedCallIds, evCallId, _maxEndedCallIds);
        unawaited(notificationService.cancelCallNotifications(callId: evCallId));
        if (!alreadyEndedHangup && (isOwnHangup || evCallId == callId)) {
          onCallEnded?.call(ev.roomId, evCallId);
        }
        if (evCallId == callId) {
          final outcome = _callWasConnected
              ? CallOutcome.answered
              : (_callDirection == CallDirection.incoming
                  ? CallOutcome.missed
                  : CallOutcome.declined);
          await _cleanup(CallPhase.idle, recordOutcome: outcome);
        }

      case 'm.call.reject':
        final isOwnReject = _isOwnSenderSignal(ev);
        if (isOwnReject && _partyId != null && ev.partyId == _partyId) {
          _rememberLru(_endedCallIds, evCallId, _maxEndedCallIds);
          unawaited(notificationService.cancelCallNotifications(callId: evCallId));
          return;
        }
        final alreadyEndedReject = _endedCallIds.contains(evCallId);
        _rememberLru(_endedCallIds, evCallId, _maxEndedCallIds);
        unawaited(notificationService.cancelCallNotifications(callId: evCallId));
        if (!alreadyEndedReject && (isOwnReject || evCallId == callId)) {
          onCallEnded?.call(ev.roomId, evCallId);
        }
        if (evCallId == callId) {
          await _cleanup(
            CallPhase.idle,
            recordOutcome: _callWasConnected ? CallOutcome.answered : CallOutcome.declined,
          );
        }
    }
  }

  Future<void> _drainRemoteCandidates() async {
    final pc = _pc;
    if (pc == null) return;
    for (final c in _pendingRemoteCandidates) {
      try {
        await pc.addCandidate(c);
      } catch (e) {
        debugPrint('[BRISK_CALL] drain candidate err: $e');
      }
    }
    _pendingRemoteCandidates.clear();
  }

  void _startTimers() {
    if (_callTimer != null) return;
    _callTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      elapsed += const Duration(seconds: 1);
      _syncMini();
      notifyListeners();
    });

    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(const Duration(seconds: 3), (_) => _pollStats());
  }

  Future<void> _pollStats() async {
    final pc = _pc;
    if (pc == null) return;
    try {
      final reports = await pc.getStats();
      double rttMs = 0;
      double lossFraction = 0;
      int bytesRx = 0;
      int bytesTx = 0;
      int audioBytesRx = 0;
      int audioBytesTx = 0;
      int audioPacketsLost = 0;
      double audioJitterMs = 0;
      double? audioLevel;
      int? concealedSamples;
      int? totalSamplesReceived;
      String? localCandType;
      String? remoteCandType;
      String? localCandId;
      String? remoteCandId;
      String? audioCodecId;
      String? audioCodecMime;
      int? audioSampleRate;
      String? videoOutCodecId;
      String? videoOutCodecMime;
      String? videoOutCodecFmtp;
      String? videoInCodecId;
      String? videoInCodecMime;
      String? videoInCodecFmtp;

      int outW = 0;
      int outH = 0;
      double outFps = 0;
      int inW = 0;
      int inH = 0;
      double inFps = 0;
      int videoBytesRx = 0;
      int videoBytesTx = 0;
      int? videoFramesReceived;
      int? videoFramesDecoded;
      int? videoKeyFramesDecoded;
      int? videoPacketsReceived;
      int? videoPacketsLost;
      String? qualityLimit;
      for (final r in reports) {
        final kind = r.values['kind'] ?? r.values['mediaType'];
        if (r.type == 'candidate-pair' && (r.values['state'] == 'succeeded' || r.values['nominated'] == true)) {
          final rttSec = (r.values['currentRoundTripTime'] as num?)?.toDouble();
          if (rttSec != null) rttMs = rttSec * 1000.0;
          localCandId = r.values['localCandidateId'] as String?;
          remoteCandId = r.values['remoteCandidateId'] as String?;
        } else if (r.type == 'inbound-rtp') {
          final rx = (r.values['bytesReceived'] as num?)?.toInt() ?? 0;
          bytesRx += rx;
          if (kind == 'audio') {
            audioBytesRx += rx;
            audioPacketsLost += (r.values['packetsLost'] as num?)?.toInt() ?? 0;
            final jitterSec = (r.values['jitter'] as num?)?.toDouble();
            if (jitterSec != null) audioJitterMs = jitterSec * 1000.0;
            final lvl = (r.values['audioLevel'] as num?)?.toDouble();
            if (lvl != null) audioLevel = lvl;
            final concealed = (r.values['concealedSamples'] as num?)?.toInt();
            if (concealed != null) concealedSamples = concealed;
            final totalSamples = (r.values['totalSamplesReceived'] as num?)?.toInt();
            if (totalSamples != null) totalSamplesReceived = totalSamples;
            audioCodecId ??= r.values['codecId'] as String?;
          } else if (kind == 'video') {
            videoBytesRx += rx;
            final fw = (r.values['frameWidth'] as num?)?.toInt() ?? 0;
            final fh = (r.values['frameHeight'] as num?)?.toInt() ?? 0;
            if (fw > 0 && fh > 0) {
              inW = fw;
              inH = fh;
            }
            final fps = (r.values['framesPerSecond'] as num?)?.toDouble();
            if (fps != null && fps > 0) inFps = fps;
            final fr = (r.values['framesReceived'] as num?)?.toInt();
            if (fr != null) videoFramesReceived = (videoFramesReceived ?? 0) + fr;
            final fd = (r.values['framesDecoded'] as num?)?.toInt();
            if (fd != null) videoFramesDecoded = (videoFramesDecoded ?? 0) + fd;
            final kf = (r.values['keyFramesDecoded'] as num?)?.toInt();
            if (kf != null) videoKeyFramesDecoded = (videoKeyFramesDecoded ?? 0) + kf;
            final pr = (r.values['packetsReceived'] as num?)?.toInt();
            if (pr != null) videoPacketsReceived = (videoPacketsReceived ?? 0) + pr;
            final pl = (r.values['packetsLost'] as num?)?.toInt();
            if (pl != null) videoPacketsLost = (videoPacketsLost ?? 0) + pl;
            videoInCodecId ??= r.values['codecId'] as String?;
          }
        } else if (r.type == 'outbound-rtp') {
          final tx = (r.values['bytesSent'] as num?)?.toInt() ?? 0;
          bytesTx += tx;
          if (kind == 'audio') {
            audioBytesTx += tx;
            audioCodecId ??= r.values['codecId'] as String?;
          } else if (kind == 'video') {
            videoBytesTx += tx;
            outW = (r.values['frameWidth'] as num?)?.toInt() ?? outW;
            outH = (r.values['frameHeight'] as num?)?.toInt() ?? outH;
            outFps = (r.values['framesPerSecond'] as num?)?.toDouble() ?? outFps;
            qualityLimit = r.values['qualityLimitationReason'] as String?;
            videoOutCodecId ??= r.values['codecId'] as String?;
          }
        } else if (r.type == 'media-source' && kind == 'audio') {
          audioLevel ??= (r.values['audioLevel'] as num?)?.toDouble();
        } else if (r.type == 'remote-inbound-rtp') {
          final fl = (r.values['fractionLost'] as num?)?.toDouble();
          if (fl != null) lossFraction = fl;
        }
      }
      for (final r in reports) {
        if (localCandId != null && r.id == localCandId) {
          localCandType = r.values['candidateType'] as String?;
        } else if (remoteCandId != null && r.id == remoteCandId) {
          remoteCandType = r.values['candidateType'] as String?;
        }
        if (audioCodecId != null && r.id == audioCodecId) {
          audioCodecMime = r.values['mimeType'] as String?;
          audioSampleRate = (r.values['clockRate'] as num?)?.toInt();
        }
        if (videoOutCodecId != null && r.id == videoOutCodecId) {
          videoOutCodecMime = r.values['mimeType'] as String?;
          videoOutCodecFmtp = r.values['sdpFmtpLine'] as String?;
        }
        if (videoInCodecId != null && r.id == videoInCodecId) {
          videoInCodecMime = r.values['mimeType'] as String?;
          videoInCodecFmtp = r.values['sdpFmtpLine'] as String?;
        }
      }

      final rxKbps = ((bytesRx - _lastBytesReceived).clamp(0, 1 << 30) * 8) / 3000.0;
      final txKbps = ((bytesTx - _lastBytesSent).clamp(0, 1 << 30) * 8) / 3000.0;
      final audioRxKbps =
          ((audioBytesRx - _lastAudioBytesReceived).clamp(0, 1 << 30) * 8) / 3000.0;
      final audioTxKbps =
          ((audioBytesTx - _lastAudioBytesSent).clamp(0, 1 << 30) * 8) / 3000.0;
      final videoRxKbps =
          ((videoBytesRx - _lastVideoBytesReceived).clamp(0, 1 << 30) * 8) / 3000.0;
      final videoTxKbps =
          ((videoBytesTx - _lastVideoBytesSent).clamp(0, 1 << 30) * 8) / 3000.0;
      _lastBytesReceived = bytesRx;
      _lastBytesSent = bytesTx;
      _lastAudioBytesReceived = audioBytesRx;
      _lastAudioBytesSent = audioBytesTx;
      _lastVideoBytesReceived = videoBytesRx;
      _lastVideoBytesSent = videoBytesTx;

      final remRendW = remoteRenderer.value.width.toInt();
      final remRendH = remoteRenderer.value.height.toInt();

      audioDiagnostics = CallAudioDiagnostics(
        rxKbps: audioRxKbps,
        txKbps: audioTxKbps,
        packetsLost: audioPacketsLost,
        jitterMs: audioJitterMs,
        audioLevel: audioLevel,
        concealedSamples: concealedSamples,
        totalSamplesReceived: totalSamplesReceived,
      );

      if (rttMs > 0) {
        networkQuality = CallSignalingUtils.classifyNetworkQuality(
          rttMs: rttMs,
          lossFraction: lossFraction,
        );
      }
      final candLabel = localCandType ?? '?';
      final outCodecShort = videoOutCodecMime?.replaceFirst(RegExp(r'^video/', caseSensitive: false), '');
      final inCodecShort = videoInCodecMime?.replaceFirst(RegExp(r'^video/', caseSensitive: false), '');
      final resLabel = (outW > 0 && outH > 0)
          ? ' · TXV ${outW}x$outH@${outFps.toStringAsFixed(0)}${outCodecShort != null ? '($outCodecShort)' : ''}${qualityLimit != null && qualityLimit != 'none' ? ' [$qualityLimit]' : ''}'
          : '';
      final inResLabel = (inW > 0 && inH > 0)
          ? ' · RXV ${inW}x$inH@${inFps.toStringAsFixed(0)}${inCodecShort != null ? '($inCodecShort)' : ''}'
          : (inCodecShort != null ? ' · RXV 0x0($inCodecShort dec=${videoFramesDecoded ?? 0})' : '');
      final audLabel = (audioBytesRx > 0 || audioBytesTx > 0 || audioJitterMs > 0)
          ? ' · AUD ${audioRxKbps.toStringAsFixed(0)}/${audioTxKbps.toStringAsFixed(0)}k jit:${audioJitterMs.toStringAsFixed(0)}ms loss:$audioPacketsLost'
          : '';
      mediaStats =
          'RX ${rxKbps.toStringAsFixed(0)}k · TX ${txKbps.toStringAsFixed(0)}k$resLabel$inResLabel$audLabel · $candLabel · ${rttMs.toStringAsFixed(0)}ms';
      diagnosticsRecorder.recordSample(
        CallDiagnosticsSample(
          timestampUtc: DateTime.now().toUtc().toIso8601String(),
          rttMs: rttMs,
          rxKbps: rxKbps,
          txKbps: txKbps,
          audioRxKbps: audioRxKbps,
          audioTxKbps: audioTxKbps,
          audioPacketsLost: audioPacketsLost,
          audioJitterMs: audioJitterMs,
          audioLevel: audioLevel,
          concealedSamples: concealedSamples,
          totalSamplesReceived: totalSamplesReceived,
          localCandidateType: localCandType,
          remoteCandidateType: remoteCandType,
          audioCodec: audioCodecMime,
          audioSampleRate: audioSampleRate,
          videoOutCodec: videoOutCodecMime,
          videoOutCodecFmtp: videoOutCodecFmtp,
          videoOutWidth: outW > 0 ? outW : null,
          videoOutHeight: outH > 0 ? outH : null,
          videoOutFps: outFps > 0 ? outFps : null,
          videoTxKbps: videoTxKbps > 0 ? videoTxKbps : null,
          videoInCodec: videoInCodecMime,
          videoInCodecFmtp: videoInCodecFmtp,
          videoInWidth: inW > 0 ? inW : null,
          videoInHeight: inH > 0 ? inH : null,
          videoInFps: inFps > 0 ? inFps : null,
          videoRxKbps: videoRxKbps > 0 ? videoRxKbps : null,
          videoFramesReceived: videoFramesReceived,
          videoFramesDecoded: videoFramesDecoded,
          videoKeyFramesDecoded: videoKeyFramesDecoded,
          videoPacketsReceived: videoPacketsReceived,
          videoPacketsLost: videoPacketsLost,
          remoteRendererWidth: isVideo ? remRendW : null,
          remoteRendererHeight: isVideo ? remRendH : null,
          qualityLimitationReason: qualityLimit,
        ),
      );
      _syncDiagnosticsState();
      debugPrint('[BRISK_CALL] stats: $mediaStats');
      notifyListeners();
    } catch (_) {}
  }

  void _recordCallIfNeeded(CallOutcome outcome) {
    final cid = callId;
    final rid = roomId;
    if (cid == null || rid == null || cid.isEmpty) return;
    if (!_recordedCallIds.add(cid)) return;

    final entry = CallHistoryEntry(
      id: cid,
      roomId: rid,
      peerName: peerName ?? _peerUserId ?? rid,
      peerUserId: _peerUserId ?? peerName ?? '',
      isVideo: isVideo,
      direction: _callDirection,
      outcome: outcome,
      timestampMs: _callStartTs ?? DateTime.now().millisecondsSinceEpoch,
      durationSeconds: _callWasConnected ? elapsed.inSeconds : 0,
    );
    onCallRecorded?.call(entry);
  }

  Future<void> _cleanup(
    CallPhase nextPhase, {
    String? error,
    bool notify = true,
    CallOutcome? recordOutcome,
    bool recordHistory = true,
    bool rememberEndedCall = true,
  }) async {
    final finishedCallId = callId;
    if (rememberEndedCall && finishedCallId != null && finishedCallId.isNotEmpty) {
      _rememberLru(_endedCallIds, finishedCallId, _maxEndedCallIds);
    }

    if (recordHistory && phase != CallPhase.idle && callId != null && roomId != null) {
      final resolvedOutcome = recordOutcome ??
          (_callWasConnected
              ? CallOutcome.answered
              : (_callDirection == CallDirection.outgoing
                  ? CallOutcome.cancelled
                  : CallOutcome.missed));
      _recordCallIfNeeded(resolvedOutcome);
    }

    _syncDiagnosticsState();
    _syncDiagnosticsDevices();
    _callTimer?.cancel();
    _callTimer = null;
    _statsTimer?.cancel();
    _statsTimer = null;
    _candidateFlushTimer?.cancel();
    _candidateFlushTimer = null;
    _remoteVideoRebindTimer?.cancel();
    _remoteVideoRebindTimer = null;
    _postConnectDeviceReassertTimer?.cancel();
    _postConnectDeviceReassertTimer = null;
    _miniWindowOpen = false;
    _stopMiniFrameTimer();
    unawaited(soundService.stopCallAudio());
    unawaited(notificationService.cancelCallNotifications(callId: finishedCallId));

    // Snapshot native handles & immediately reset call UI state so the call
    // screen ALWAYS dismisses cleanly even if any platform WebRTC teardown
    // throws or rejects (e.g., Windows streamDispose on remote streams).
    final pc = _pc;
    _pc = null;
    if (pc != null) {
      pc.onIceCandidate = null;
      pc.onIceGatheringState = null;
      pc.onTrack = null;
      pc.onRemoveTrack = null;
      pc.onAddStream = null;
      pc.onIceConnectionState = null;
      pc.onConnectionState = null;
    }

    final screenStream = _screenStream;
    _screenStream = null;
    _screenSender = null;
    _screenShareReplacedTrack = false;

    final localStream = _localStream;
    _localStream = null;

    final remoteStream = _remoteStream;
    _remoteStream = null;
    final remoteScreenStream = _remoteScreenStream;
    _remoteScreenStream = null;
    _remoteVideoStreams.clear();
    _remoteVideoTrackId = null;
    _remoteScreenStreamId = null;
    _remoteScreenTrackId = null;
    _peerSupportsDualVideo = false;
    _negotiating = false;
    _iceRestartInFlight = false;
    _iceRestartAttempts = 0;
    _lastIceRestartMs = 0;

    _pendingOutgoingCandidates.clear();
    _pendingRemoteCandidates.clear();
    _pendingInvite = null;
    _remoteDescSet = false;
    _selectAnswerSent = false;
    hasRemoteStream = false;
    _sentCandidateCount = 0;
    _receivedCandidateCount = 0;
    _lastBytesReceived = 0;
    _lastBytesSent = 0;
    _lastAudioBytesReceived = 0;
    _lastAudioBytesSent = 0;
    _lastVideoBytesReceived = 0;
    _lastVideoBytesSent = 0;
    mediaStats = '';
    audioDiagnostics = const CallAudioDiagnostics();

    elapsed = Duration.zero;
    _callWasConnected = false;
    _callStartTs = null;
    _peerUserId = null;
    networkQuality = NetworkQuality.unknown;
    isVideo = false;
    screenSharing = false;
    remoteIsScreenSharing = false;
    remoteHasSeparateScreenTrack = false;
    cameraEnabled = false;
    micMuted = false;
    remoteMuted = false;
    remoteVideoMuted = false;
    speakerphoneOn = false;
    isGroupCall = false;
    stageExpanded = true;
    activeReactions.clear();
    statusDetail = '';
    errorMessage = error;
    phase = nextPhase == CallPhase.ended ? CallPhase.idle : nextPhase;
    if (phase == CallPhase.idle) {
      roomId = null;
      callId = null;
      peerName = null;
    }

    // Notify UI immediately before async platform cleanup so hanging up can
    // never leave the call overlay frozen on screen.
    if (notify) notifyListeners();

    try {
      await miniWindowService.hideMiniWindow();
    } catch (e) {
      _log('_cleanup hideMiniWindow err: $e');
    }
    try {
      await _stopAndroidScreenShareService();
    } catch (e) {
      _log('_cleanup stopAndroidScreenShare err: $e');
    }
    if (enablePlatformAudioSession) {
      try {
        await CallAudioConfig.clearAudioSession(platform: _platform);
      } catch (e) {
        _log('_cleanup clearAudioSession err: $e');
      }
    }

    if (_renderersReady) {
      for (final renderer in [
        localRenderer,
        remoteRenderer,
        screenRenderer,
        remoteScreenRenderer,
      ]) {
        try {
          renderer.srcObject = null;
        } catch (e) {
          _log('_cleanup renderer clear err: $e');
        }
      }
    }

    for (final t in screenStream?.getTracks() ?? const <MediaStreamTrack>[]) {
      t.onEnded = null;
      try {
        await t.stop();
      } catch (e) {
        _log('_cleanup screen track stop err: $e');
      }
    }
    if (screenStream != null && screenStream.ownerTag == 'local') {
      try {
        await screenStream.dispose();
      } catch (e) {
        _log('_cleanup screenStream dispose err: $e');
      }
    }

    for (final t in localStream?.getTracks() ?? const <MediaStreamTrack>[]) {
      t.onEnded = null;
      try {
        await t.stop();
      } catch (e) {
        _log('_cleanup local track stop err: $e');
      }
    }
    if (localStream != null && localStream.ownerTag == 'local') {
      try {
        await localStream.dispose();
      } catch (e) {
        _log('_cleanup localStream dispose err: $e');
      }
    }

    // Never call dispose() on peer-owned remote streams (ownerTag != 'local'):
    // on Windows flutter_webrtc, streamDispose only searches local_streams_ and
    // throws PlatformException("MediaStreamDisposeFailed"). Only dispose
    // locally created fallback wrapper streams.
    if (remoteStream != null && remoteStream.ownerTag == 'local') {
      try {
        await remoteStream.dispose();
      } catch (e) {
        _log('_cleanup remoteStream dispose err: $e');
      }
    }
    if (remoteScreenStream != null && remoteScreenStream.ownerTag == 'local') {
      try {
        await remoteScreenStream.dispose();
      } catch (e) {
        _log('_cleanup remoteScreenStream dispose err: $e');
      }
    }

    if (pc != null) {
      try {
        await pc.close();
      } catch (e) {
        _log('_cleanup pc.close err: $e');
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _sessionGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    _signalSub?.cancel();
    _deviceChangeDebounceTimer?.cancel();
    _deviceChangeDebounceTimer = null;
    try {
      if (_deviceChangeHandler != null &&
          identical(navigator.mediaDevices.ondevicechange, _deviceChangeHandler)) {
        navigator.mediaDevices.ondevicechange = null;
      }
    } catch (_) {}
    _deviceChangeHandler = null;
    _miniWindowOpen = false;
    _stopMiniFrameTimer();
    unawaited(_reactionController.close());
    unawaited(_cleanup(CallPhase.idle, notify: false));
    if (_renderersReady) {
      unawaited(localRenderer.dispose());
      unawaited(remoteRenderer.dispose());
      unawaited(screenRenderer.dispose());
      unawaited(remoteScreenRenderer.dispose());
    }
    super.dispose();
  }
}

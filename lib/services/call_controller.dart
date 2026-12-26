import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../platform/mini_window_service.dart';
import '../platform/notification_service.dart';
import '../platform/sound_service.dart';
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
    this.fallbackStun = 'stun:example.com:3478',
  })  : soundService = soundService ?? SoundService(),
        notificationService = notificationService ?? NotificationService() {
    _signalSub = matrixService.callSignalStream.listen(_handleSignal);
    miniWindowService.setActionHandler(_handleMiniAction);
    WidgetsBinding.instance.addObserver(this);
  }

  final MatrixService matrixService;
  final MiniWindowService miniWindowService;
  final SoundService soundService;
  final NotificationService notificationService;
  final String Function()? accountLabelProvider;
  final BriskRingtone Function()? ringtoneProvider;
  final bool Function()? soundEnabledProvider;
  final bool Function()? notificationsEnabledProvider;
  final bool Function()? hideNotificationsProvider;
  final String fallbackStun;

  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();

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
  bool cameraEnabled = false;
  bool screenSharing = false;
  bool remoteIsScreenSharing = false;
  bool alwaysOnTop = true;
  bool miniWindowEnabled = false;
  bool stageExpanded = true;
  bool hasRemoteStream = false;
  CallGridMode gridMode = CallGridMode.smart;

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

  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  MediaStream? _remoteStream;
  MediaStream? _screenStream;
  StreamSubscription<CallSignalEvent>? _signalSub;
  Timer? _callTimer;
  Timer? _statsTimer;
  Timer? _candidateFlushTimer;

  final List<Map<String, dynamic>> _pendingOutgoingCandidates = [];
  final List<RTCIceCandidate> _pendingRemoteCandidates = [];
  bool _remoteDescSet = false;
  bool _renderersReady = false;
  bool _selectAnswerSent = false;
  int _sentCandidateCount = 0;
  int _receivedCandidateCount = 0;
  int _lastBytesReceived = 0;
  int _lastBytesSent = 0;
  CallSignalEvent? _pendingInvite;

  bool get isInCall =>
      phase == CallPhase.outgoingRinging ||
      phase == CallPhase.incomingRinging ||
      phase == CallPhase.connecting ||
      phase == CallPhase.connected ||
      phase == CallPhase.reconnecting;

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
    final ts = DateTime.now().toIso8601String();
    final msg = '[$ts] $line';
    debugPrint('[BRISK_CALL] $line');
    try {
      File('${Directory.systemTemp.path}/brisk_call.log')
          .writeAsStringSync('$msg\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  void _setStatus(String detail) {
    statusDetail = detail;
    _log('STATUS: $detail');
    notifyListeners();
  }

  Future<void> _ensureRenderers() async {
    if (_renderersReady) return;
    await localRenderer.initialize();
    await remoteRenderer.initialize();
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
    if (!isInCall) return;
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

  void _updateMiniFrameTimer() {
    if (!Platform.isMacOS || !_miniWindowOpen || !isInCall) {
      _stopMiniFrameTimer();
      return;
    }
    _syncMiniVideoTracks();
    // Retry shortly after srcObject updates so the native renderer dictionary
    // has registered the new track before Metal attaches.
    _miniAttachRetryTimer?.cancel();
    _miniAttachRetryTimer = Timer(const Duration(milliseconds: 220), () {
      if (_miniWindowOpen && isInCall && Platform.isMacOS) {
        _syncMiniVideoTracks();
      }
    });
  }

  void _syncMiniVideoTracks() {
    if (!Platform.isMacOS || !_miniWindowOpen || !isInCall) return;
    final wantRemote = isVideo && hasRemoteStream;
    final wantLocal = cameraEnabled || screenSharing;
    final remoteTrackId =
        remoteRenderer.srcObject?.getVideoTracks().firstOrNull?.id;
    final localTrackId =
        localRenderer.srcObject?.getVideoTracks().firstOrNull?.id;
    unawaited(
      _miniPanelChannel.invokeMethod<void>('attachMiniVideo', {
        'wantRemote': wantRemote,
        'wantLocal': wantLocal,
        'remoteTextureId': remoteRenderer.textureId,
        'localTextureId': localRenderer.textureId,
        'remoteTrackId': remoteTrackId,
        'localTrackId': localTrackId,
      }).catchError((_) {}),
    );
  }

  void _stopMiniFrameTimer() {
    _miniAttachRetryTimer?.cancel();
    _miniAttachRetryTimer = null;
    if (Platform.isMacOS) {
      unawaited(
        _miniPanelChannel.invokeMethod<void>('detachMiniVideo').catchError((_) {}),
      );
    }
  }

  void toggleStageExpanded() {
    stageExpanded = !stageExpanded;
    notifyListeners();
  }

  Future<void> refreshDevices() async {
    try {
      final devices = await navigator.mediaDevices.enumerateDevices();
      videoDevices = devices.where((d) => d.kind == 'videoinput').toList();
      audioInputDevices = devices.where((d) => d.kind == 'audioinput').toList();
      audioOutputDevices = devices.where((d) => d.kind == 'audiooutput').toList();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> selectAudioInput(String deviceId) async {
    final pc = _pc;
    if (pc == null) {
      selectedAudioInputId = deviceId;
      notifyListeners();
      return;
    }
    try {
      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': {'deviceId': {'exact': deviceId}},
      });
      final newTrack = stream.getAudioTracks().firstOrNull;
      if (newTrack == null) {
        await stream.dispose();
        return;
      }
      newTrack.enabled = !micMuted;
      final oldTracks = List<MediaStreamTrack>.from(_localStream?.getAudioTracks() ?? const []);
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
          await _localStream!.removeTrack(old);
        }
        await _localStream!.addTrack(newTrack);
      } else {
        _localStream = stream;
      }
      for (final old in oldTracks) {
        await old.stop();
      }
      selectedAudioInputId = deviceId;
      _log('selectAudioInput ok: deviceId=$deviceId track=${newTrack.id}');
      notifyListeners();
    } catch (e) {
      _log('selectAudioInput ERR: $e');
    }
  }

  Future<void> selectAudioOutput(String deviceId) async {
    try {
      await Helper.selectAudioOutput(deviceId);
    } catch (e) {
      _log('selectAudioOutput ERR: $e');
    }
    selectedAudioOutputId = deviceId;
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
    final pc = await createPeerConnection({
      'iceServers': iceServers,
      'sdpSemantics': 'unified-plan',
    });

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
      debugPrint('[BRISK_CALL] onTrack kind=${event.track.kind} id=${event.track.id} streams=${event.streams.length}');
      event.track.enabled = true;
      if (event.streams.isNotEmpty) {
        final stream = event.streams.first;
        remoteRenderer.srcObject = stream;
        _remoteStream = stream;
      } else {
        _remoteStream ??= await createLocalMediaStream('brisk_remote');
        await _remoteStream!.addTrack(event.track);
        remoteRenderer.srcObject = _remoteStream;
      }
      if (event.track.kind == 'video') {
        hasRemoteStream = true;
        _updateMiniFrameTimer();
      }
      // Do NOT mark phase as connected here: in WebRTC Unified Plan, onTrack
      // fires during setRemoteDescription before ICE actually succeeds.
      notifyListeners();
    };

    pc.onAddStream = (stream) {
      debugPrint('[BRISK_CALL] onAddStream id=${stream.id} v=${stream.getVideoTracks().length} a=${stream.getAudioTracks().length}');
      _remoteStream = stream;
      remoteRenderer.srcObject = stream;
      if (stream.getVideoTracks().isNotEmpty) {
        hasRemoteStream = true;
        _updateMiniFrameTimer();
      }
      notifyListeners();
    };

    pc.onIceConnectionState = (state) {
      _log('onIceConnectionState=$state');
      if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        phase = CallPhase.connected;
        unawaited(soundService.stopCallAudio());
        if (_pc != null) {
          unawaited(_applyVideoEncoderQuality(_pc!));
        }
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
        phase = CallPhase.connected;
        unawaited(soundService.stopCallAudio());
        if (_pc != null) {
          unawaited(_applyVideoEncoderQuality(_pc!));
        }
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
    if (pc == null || roomId == null || callId == null || _partyId == null) return;
    try {
      phase = CallPhase.reconnecting;
      notifyListeners();
      await pc.restartIce();
    } catch (_) {
      await _cleanup(CallPhase.error, error: 'Connection lost (ICE restart failed)');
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

  Future<void> _preferHardwareVideoCodec(RTCPeerConnection pc) async {
    try {
      final caps = await getRtpSenderCapabilities('video');
      final allCodecs = caps.codecs ?? const [];
      if (allCodecs.isEmpty) return;
      final h264 = <RTCRtpCodecCapability>[];
      final others = <RTCRtpCodecCapability>[];
      for (final c in allCodecs) {
        if (c.mimeType.toLowerCase() == 'video/h264') {
          h264.add(c);
        } else {
          others.add(c);
        }
      }
      if (h264.isEmpty) return;
      final ordered = [...h264, ...others];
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

  Future<void> _applyVideoEncoderQuality(RTCPeerConnection pc) async {
    try {
      final senders = await pc.getSenders();
      for (final sender in senders) {
        if (sender.track?.kind != 'video') continue;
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
    } catch (e) {
      debugPrint('[BRISK_CALL] _applyVideoEncoderQuality err: $e');
    }
  }

  Future<MediaStream> _captureLocalMedia(bool video) async {
    if (!video) {
      return navigator.mediaDevices.getUserMedia({'audio': true, 'video': false});
    }
    // Use macOS native mandatory format keys because flutter_webrtc's darwin
    // parser ignores numeric `ideal` maps (which fell back to 640x480 @ 0fps).
    try {
      return await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': {
          'mandatory': {
            'minWidth': '1280',
            'minHeight': '720',
            'minFrameRate': '30',
          },
          'optional': [],
        },
      });
    } catch (e) {
      debugPrint('[BRISK_CALL] getUserMedia 720p30 failed ($e), falling back to macOS default');
      return navigator.mediaDevices.getUserMedia({'audio': true, 'video': true});
    }
  }

  Future<void> startCall({
    required String targetRoomId,
    required String targetPeerName,
    required bool video,
    bool isGroupCall = false,
  }) async {
    if (isInCall) return;
    try {
      await _ensureRenderers();
      roomId = targetRoomId;
      peerName = targetPeerName;
      callId = CallSignalingUtils.generateId('call');
      _partyId = CallSignalingUtils.generateId('party');
      isVideo = video;
      this.isGroupCall = isGroupCall;
      cameraEnabled = video;
      micMuted = false;
      remoteMuted = false;
      screenSharing = false;
      remoteIsScreenSharing = false;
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

      _localStream = await _captureLocalMedia(video);
      for (final t in _localStream!.getTracks()) {
        t.enabled = true;
      }
      localRenderer.srcObject = _localStream;
      await refreshDevices();

      _pc = await _createPeerConnection();
      for (final track in _localStream!.getTracks()) {
        await _pc!.addTrack(track, _localStream!);
      }
      if (video) {
        if (Platform.isMacOS) {
          await _preferHardwareVideoCodec(_pc!);
        }
        await _applyVideoEncoderQuality(_pc!);
      }

      final offer = await _pc!.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': video,
      });
      await _pc!.setLocalDescription(offer);

      await matrixService.sendCallEvent(
        roomId: targetRoomId,
        eventType: 'm.call.invite',
        contentJson: CallSignalingUtils.buildInviteJson(
          callId: callId!,
          partyId: _partyId!,
          sdpOffer: offer.sdp ?? '',
          streamId: _localStream?.id,
          audioMuted: micMuted,
          videoMuted: !cameraEnabled,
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
    try {
      await _ensureRenderers();
      _pendingInvite = null;
      _partyId = CallSignalingUtils.generateId('party');
      isVideo = answerVideo;
      cameraEnabled = answerVideo;
      micMuted = false;
      remoteMuted = false;
      remoteIsScreenSharing = false;
      hasRemoteStream = false;
      stageExpanded = true;
      phase = CallPhase.connecting;
      unawaited(soundService.stopCallAudio());
      _setStatus('Accepting call…');

      _localStream = await _captureLocalMedia(answerVideo);
      for (final t in _localStream!.getTracks()) {
        t.enabled = true;
      }
      localRenderer.srcObject = _localStream;
      await refreshDevices();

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
      if (answerVideo) {
        if (Platform.isMacOS) {
          await _preferHardwareVideoCodec(_pc!);
        }
        await _applyVideoEncoderQuality(_pc!);
      }

      final answer = await _pc!.createAnswer();
      _log('acceptCall local answer: len=${answer.sdp?.length ?? 0}');
      await _pc!.setLocalDescription(answer);

      await matrixService.sendCallEvent(
        roomId: roomId!,
        eventType: 'm.call.answer',
        contentJson: CallSignalingUtils.buildAnswerJson(
          callId: callId!,
          partyId: _partyId!,
          sdpAnswer: answer.sdp ?? '',
          streamId: _localStream?.id,
          audioMuted: micMuted,
          videoMuted: !cameraEnabled,
        ),
      );
      _setStatus('Answer sent — establishing media…');
    } catch (e) {
      await _cleanup(CallPhase.error, error: e.toString());
    }
  }

  Future<void> declineCall() async {
    if (roomId != null && callId != null) {
      final pid = _partyId ?? CallSignalingUtils.generateId('party');
      unawaited(
        matrixService
            .sendCallEvent(
              roomId: roomId!,
              eventType: 'm.call.reject',
              contentJson: CallSignalingUtils.buildRejectJson(callId: callId!, partyId: pid),
            )
            .catchError((_) {}),
      );
    }
    await _cleanup(CallPhase.idle);
  }

  Future<void> hangUp() async {
    if (roomId != null && callId != null) {
      final pid = _partyId ?? CallSignalingUtils.generateId('party');
      unawaited(
        matrixService
            .sendCallEvent(
              roomId: roomId!,
              eventType: 'm.call.hangup',
              contentJson: CallSignalingUtils.buildHangupJson(callId: callId!, partyId: pid),
            )
            .catchError((_) {}),
      );
    }
    await _cleanup(CallPhase.idle);
  }

  void _sendStreamMetadataChanged() {
    final stream = screenSharing ? _screenStream : _localStream;
    if (stream == null || roomId == null || callId == null || _partyId == null) return;
    unawaited(
      matrixService
          .sendCallEvent(
            roomId: roomId!,
            eventType: 'm.call.sdp_stream_metadata_changed',
            contentJson: CallSignalingUtils.buildStreamMetadataChangedJson(
              callId: callId!,
              partyId: _partyId!,
              streamId: stream.id,
              purpose: screenSharing ? 'm.screenshare' : 'm.usermedia',
              audioMuted: micMuted,
              videoMuted: !cameraEnabled,
            ),
          )
          .catchError((_) {}),
    );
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

  Future<List<DesktopCapturerSource>> listScreenSources({bool includeWindows = false}) async {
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
      } else {
        DesktopCapturerSource? target = selectedSource;
        if (target == null) {
          final sources = await desktopCapturer.getSources(types: [SourceType.Screen]);
          _log('toggleScreenShare: screens=${sources.length}');
          target = sources.firstOrNull;
        }
        final Map<String, dynamic> constraints = target != null
            ? {
                'video': {
                  'deviceId': {'exact': target.id},
                  'mandatory': {'frameRate': 30.0},
                },
                'audio': false,
              }
            : {'video': true, 'audio': false};

        _log('getDisplayMedia starting target=${target?.name ?? "default"} id=${target?.id ?? "auto"}');
        final stream = await navigator.mediaDevices.getDisplayMedia(constraints);
        final videoTracks = stream.getVideoTracks();
        if (videoTracks.isEmpty) {
          throw Exception('No video track returned by screen capture (check Screen Recording permission).');
        }
        final screenTrack = videoTracks.first;
        screenTrack.enabled = true;
        screenTrack.onEnded = () {
          if (screenSharing) {
            unawaited(_stopScreenShare());
          }
        };

        _screenStream = stream;
        var replaced = false;
        final senders = await _pc!.getSenders();
        for (final s in senders) {
          final isVideoSender = s.track?.kind == 'video' || (s.track == null && isVideo);
          if (isVideoSender) {
            await s.replaceTrack(screenTrack);
            replaced = true;
            _log('screenShare replaceTrack OK on sender=${s.senderId}');
            break;
          }
        }
        if (!replaced) {
          await _pc!.addTrack(screenTrack, stream);
          _log('screenShare addTrack (no prior video sender)');
        }
        localRenderer.srcObject = stream;
        screenSharing = true;
        _updateMiniFrameTimer();
        _sendStreamMetadataChanged();
        _log('screenShare ACTIVE track=${screenTrack.id} stream=${stream.id}');
      }
      notifyListeners();
    } catch (e) {
      _log('screenShare FAILED: $e');
      errorMessage = 'Screen share failed: $e\nCheck System Settings → Privacy & Security → Screen Recording.';
      notifyListeners();
    }
  }

  Future<void> _stopScreenShare() async {
    for (final t in _screenStream?.getTracks() ?? const <MediaStreamTrack>[]) {
      await t.stop();
    }
    await _screenStream?.dispose();
    _screenStream = null;

    final camTrack = _localStream?.getVideoTracks().firstOrNull;
    final senders = await _pc?.getSenders() ?? const <RTCRtpSender>[];
    for (final s in senders) {
      if (s.track?.kind == 'video') {
        await s.replaceTrack(camTrack);
        _log('screenShare stopped -> restored camera=${camTrack != null}');
        break;
      }
    }
    localRenderer.srcObject = _localStream;
    screenSharing = false;
    _updateMiniFrameTimer();
    _sendStreamMetadataChanged();
    notifyListeners();
  }

  Future<void> switchVideoDevice(String deviceId) async {
    final pc = _pc;
    if (pc == null) {
      selectedVideoInputId = deviceId;
      notifyListeners();
      return;
    }
    try {
      // flutter_webrtc darwin expects plain String `deviceId` + mandatory keys.
      final stream = await navigator.mediaDevices.getUserMedia({
        'video': {
          'deviceId': deviceId,
          'mandatory': {
            'minWidth': '1280',
            'minHeight': '720',
            'minFrameRate': '30',
          },
          'optional': [],
        },
        'audio': false,
      });
      final newTrack = stream.getVideoTracks().firstOrNull;
      if (newTrack == null) {
        await stream.dispose();
        return;
      }
      newTrack.enabled = cameraEnabled;
      final oldTracks = List<MediaStreamTrack>.from(_localStream?.getVideoTracks() ?? const []);
      final senders = await pc.getSenders();
      for (final s in senders) {
        if (s.track?.kind == 'video') {
          await s.replaceTrack(newTrack);
        }
      }
      await _applyVideoEncoderQuality(pc);
      if (_localStream != null) {
        for (final old in oldTracks) {
          await _localStream!.removeTrack(old);
        }
        await _localStream!.addTrack(newTrack);
      }
      if (!screenSharing) {
        localRenderer.srcObject = _localStream ?? stream;
        _updateMiniFrameTimer();
      }
      for (final old in oldTracks) {
        await old.stop();
      }
      selectedVideoInputId = deviceId;
      notifyListeners();
    } catch (e) {
      _log('switchVideoDevice ERR: $e');
    }
  }

  void _updateRemoteStreamMetadata(Map<String, dynamic> content) {
    final meta = content['sdp_stream_metadata'];
    if (meta is! Map<String, dynamic>) return;
    var sharing = false;
    bool? nextRemoteMuted;
    for (final entry in meta.values) {
      if (entry is Map<String, dynamic>) {
        final purpose = entry['purpose'];
        if (purpose == 'm.screenshare') {
          sharing = true;
        } else if (entry['audio_muted'] is bool) {
          nextRemoteMuted = entry['audio_muted'] as bool;
        }
      }
    }
    var changed = false;
    if (remoteIsScreenSharing != sharing) {
      remoteIsScreenSharing = sharing;
      _log('remoteIsScreenSharing=$sharing');
      changed = true;
    }
    if (nextRemoteMuted != null && remoteMuted != nextRemoteMuted) {
      remoteMuted = nextRemoteMuted;
      _log('remoteMuted=$remoteMuted');
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void _handleSignal(CallSignalEvent ev) async {
    final evCallId = ev.callId;
    if (evCallId == null) return;
    _log('RX ${ev.eventType} from=${ev.senderId} callId=$evCallId');

    switch (ev.eventType) {
      case 'm.call.invite':
        if (isInCall && callId != null) {
          if (CallSignalingUtils.incomingWinsGlare(localCallId: callId!, incomingCallId: evCallId)) {
            await _cleanup(CallPhase.idle);
          } else {
            return;
          }
        }
        roomId = ev.roomId;
        callId = evCallId;
        peerName = ev.senderId;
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
        if (notificationsEnabledProvider?.call() ?? true) {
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
        if (evCallId != callId) return;
        final selected = ev.content['selected_party_id'] as String?;
        if (selected != null && _partyId != null && selected != _partyId) {
          // Another device answered this call.
          await _cleanup(CallPhase.idle);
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
      case 'm.call.reject':
        if (evCallId == callId) {
          await _cleanup(CallPhase.idle);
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
      String? localCandType;
      String? localCandId;

      int outW = 0;
      int outH = 0;
      double outFps = 0;
      String? qualityLimit;
      for (final r in reports) {
        if (r.type == 'candidate-pair' && (r.values['state'] == 'succeeded' || r.values['nominated'] == true)) {
          final rttSec = (r.values['currentRoundTripTime'] as num?)?.toDouble();
          if (rttSec != null) rttMs = rttSec * 1000.0;
          localCandId = r.values['localCandidateId'] as String?;
        } else if (r.type == 'inbound-rtp') {
          bytesRx += (r.values['bytesReceived'] as num?)?.toInt() ?? 0;
        } else if (r.type == 'outbound-rtp') {
          bytesTx += (r.values['bytesSent'] as num?)?.toInt() ?? 0;
          if (r.values['kind'] == 'video' || r.values['mediaType'] == 'video') {
            outW = (r.values['frameWidth'] as num?)?.toInt() ?? outW;
            outH = (r.values['frameHeight'] as num?)?.toInt() ?? outH;
            outFps = (r.values['framesPerSecond'] as num?)?.toDouble() ?? outFps;
            qualityLimit = r.values['qualityLimitationReason'] as String?;
          }
        } else if (r.type == 'remote-inbound-rtp') {
          final fl = (r.values['fractionLost'] as num?)?.toDouble();
          if (fl != null) lossFraction = fl;
        }
      }
      if (localCandId != null) {
        for (final r in reports) {
          if (r.id == localCandId) {
            localCandType = r.values['candidateType'] as String?;
            break;
          }
        }
      }

      final rxKbps = ((bytesRx - _lastBytesReceived).clamp(0, 1 << 30) * 8) / 3000.0;
      final txKbps = ((bytesTx - _lastBytesSent).clamp(0, 1 << 30) * 8) / 3000.0;
      _lastBytesReceived = bytesRx;
      _lastBytesSent = bytesTx;

      if (rttMs > 0) {
        networkQuality = CallSignalingUtils.classifyNetworkQuality(
          rttMs: rttMs,
          lossFraction: lossFraction,
        );
      }
      final candLabel = localCandType ?? '?';
      final resLabel = (outW > 0 && outH > 0)
          ? ' · ${outW}x$outH@${outFps.toStringAsFixed(0)}${qualityLimit != null && qualityLimit != 'none' ? ' ($qualityLimit)' : ''}'
          : '';
      mediaStats = 'RX ${rxKbps.toStringAsFixed(0)}k · TX ${txKbps.toStringAsFixed(0)}k$resLabel · $candLabel · ${rttMs.toStringAsFixed(0)}ms';
      debugPrint('[BRISK_CALL] stats: $mediaStats');
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _cleanup(CallPhase nextPhase, {String? error, bool notify = true}) async {
    _callTimer?.cancel();
    _callTimer = null;
    _statsTimer?.cancel();
    _statsTimer = null;
    _candidateFlushTimer?.cancel();
    _candidateFlushTimer = null;
    _miniWindowOpen = false;
    _stopMiniFrameTimer();
    unawaited(soundService.stopCallAudio());

    await miniWindowService.hideMiniWindow();

    for (final t in _screenStream?.getTracks() ?? const <MediaStreamTrack>[]) {
      await t.stop();
    }
    await _screenStream?.dispose();
    _screenStream = null;

    for (final t in _localStream?.getTracks() ?? const <MediaStreamTrack>[]) {
      await t.stop();
    }
    await _localStream?.dispose();
    _localStream = null;
    await _remoteStream?.dispose();
    _remoteStream = null;

    await _pc?.close();
    _pc = null;

    if (_renderersReady) {
      localRenderer.srcObject = null;
      remoteRenderer.srcObject = null;
    }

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
    mediaStats = '';

    elapsed = Duration.zero;
    networkQuality = NetworkQuality.unknown;
    screenSharing = false;
    remoteIsScreenSharing = false;
    cameraEnabled = false;
    micMuted = false;
    remoteMuted = false;
    isGroupCall = false;
    activeReactions.clear();
    statusDetail = '';
    errorMessage = error;
    phase = nextPhase == CallPhase.ended ? CallPhase.idle : nextPhase;
    if (phase == CallPhase.idle) {
      roomId = null;
      callId = null;
      peerName = null;
    }
    if (notify) notifyListeners();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _signalSub?.cancel();
    _miniWindowOpen = false;
    _stopMiniFrameTimer();
    unawaited(_reactionController.close());
    unawaited(_cleanup(CallPhase.idle, notify: false));
    if (_renderersReady) {
      unawaited(localRenderer.dispose());
      unawaited(remoteRenderer.dispose());
    }
    super.dispose();
  }
}

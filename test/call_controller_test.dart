import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:brisk/platform/mini_window_service.dart';
import 'package:brisk/platform/notification_service.dart';
import 'package:brisk/platform/sound_service.dart';
import 'package:brisk/services/call_audio_config.dart';
import 'package:brisk/services/call_controller.dart';
import 'package:brisk/services/call_diagnostics_service.dart';
import 'package:brisk/services/call_models.dart';
import 'package:brisk/services/matrix_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

class _SentEvent {
  _SentEvent(this.roomId, this.eventType, this.content);
  final String roomId;
  final String eventType;
  final Map<String, dynamic> content;
}

class _FakeMatrixService extends MatrixService {
  final StreamController<CallSignalEvent> callSignals =
      StreamController<CallSignalEvent>.broadcast();
  final List<_SentEvent> sentEvents = [];

  @override
  Stream<CallSignalEvent> get callSignalStream => callSignals.stream;

  @override
  Future<void> sendCallEvent({
    required String roomId,
    required String eventType,
    required String contentJson,
  }) async {
    sentEvents.add(
      _SentEvent(
        roomId,
        eventType,
        jsonDecode(contentJson) as Map<String, dynamic>,
      ),
    );
  }

  @override
  Future<TurnServerInfo> fetchTurnServer() async => const TurnServerInfo(
        username: 'u',
        password: 'p',
        uris: ['stun:example.com:3478'],
        ttlSeconds: 3600,
      );

  @override
  Future<void> dispose() async {
    await callSignals.close();
  }

  // Unused MatrixService members.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSoundService extends SoundService {
  int ringtoneStarts = 0;
  int ringbackStarts = 0;
  int stops = 0;

  @override
  Future<void> startRingtone(BriskRingtone tone) async => ringtoneStarts++;

  @override
  Future<void> startRingback() async => ringbackStarts++;

  @override
  Future<void> stopCallAudio() async => stops++;
}

class _FakeNotificationService extends NotificationService {
  final List<String> shownCallIds = [];

  @override
  Future<void> showIncomingCallNotification({
    required String callId,
    required String peerName,
    required String accountLabel,
    required bool isVideo,
    Uint8List? avatarBytes,
    bool isLocked = false,
    bool isGroup = false,
    String? senderName,
    String? roomId,
    String? accountUserId,
  }) async {
    shownCallIds.add(callId);
  }
}

class _FakeTrack extends MediaStreamTrack {
  _FakeTrack(this._id, this._kind);

  final String _id;
  final String _kind;
  bool _enabled = true;
  bool stopped = false;

  @override
  String? get id => _id;

  @override
  String? get kind => _kind;

  @override
  String? get label => _id;

  @override
  bool get enabled => _enabled;

  @override
  set enabled(bool b) => _enabled = b;

  @override
  bool get muted => false;

  @override
  Future<void> stop() async {
    stopped = true;
  }

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStream extends MediaStream {
  _FakeStream(super.id, super.ownerTag, List<MediaStreamTrack> initialTracks)
      : _tracks = List<MediaStreamTrack>.from(initialTracks);

  final List<MediaStreamTrack> _tracks;

  @override
  List<MediaStreamTrack> getTracks() => List.unmodifiable(_tracks);

  @override
  List<MediaStreamTrack> getAudioTracks() =>
      _tracks.where((t) => t.kind == 'audio').toList();

  @override
  List<MediaStreamTrack> getVideoTracks() =>
      _tracks.where((t) => t.kind == 'video').toList();

  @override
  Future<void> addTrack(MediaStreamTrack track, {bool addToNative = true}) async {
    _tracks.add(track);
  }

  @override
  Future<void> removeTrack(MediaStreamTrack track, {bool removeFromNative = true}) async {
    _tracks.remove(track);
  }

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSender extends RTCRtpSender {
  _FakeSender(this._senderId, this._track)
      : _params = RTCRtpParameters(
          encodings: [RTCRtpEncoding(maxBitrate: 0)],
        );

  final String _senderId;
  MediaStreamTrack? _track;
  RTCRtpParameters _params;
  final List<MediaStreamTrack?> replacedTracks = [];
  bool setParametersCalled = false;

  @override
  String get senderId => _senderId;

  @override
  MediaStreamTrack? get track => _track;

  @override
  RTCRtpParameters get parameters => _params;

  @override
  Future<bool> setParameters(RTCRtpParameters parameters) async {
    _params = parameters;
    setParametersCalled = true;
    return true;
  }

  @override
  Future<void> replaceTrack(MediaStreamTrack? track) async {
    _track = track;
    replacedTracks.add(track);
  }

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePeerConnection extends RTCPeerConnection {
  final List<_FakeSender> _senders = [];
  final List<Map<String, dynamic>> offerConstraintHistory = [];
  RTCSessionDescription? lastLocalDescription;
  RTCSessionDescription? lastRemoteDescription;
  RTCSignalingState _sigState = RTCSignalingState.RTCSignalingStateStable;
  int restartIceCalls = 0;
  bool closed = false;
  List<StatsReport> statsToReturn = const [];

  static const _sampleOfferSdp = 'v=0\r\n'
      'o=- 1 2 IN IP4 127.0.0.1\r\n'
      's=-\r\n'
      't=0 0\r\n'
      'm=audio 9 UDP/TLS/RTP/SAVPF 0 111\r\n'
      'a=rtpmap:0 PCMU/8000\r\n'
      'a=rtpmap:111 opus/48000/2\r\n';

  @override
  RTCSignalingState? get signalingState => _sigState;

  @override
  Future<RTCRtpSender> addTrack(MediaStreamTrack track, [MediaStream? stream]) async {
    final sender = _FakeSender('sender-${_senders.length + 1}', track);
    _senders.add(sender);
    return sender;
  }

  @override
  Future<List<RTCRtpSender>> getSenders() async => List.unmodifiable(_senders);

  @override
  Future<RTCSessionDescription> createOffer([Map<String, dynamic>? constraints]) async {
    offerConstraintHistory.add(Map<String, dynamic>.from(constraints ?? const {}));
    return RTCSessionDescription(_sampleOfferSdp, 'offer');
  }

  @override
  Future<RTCSessionDescription> createAnswer([Map<String, dynamic>? constraints]) async {
    return RTCSessionDescription(_sampleOfferSdp, 'answer');
  }

  @override
  Future<void> setLocalDescription(RTCSessionDescription description) async {
    lastLocalDescription = description;
    if (description.type == 'offer') {
      _sigState = RTCSignalingState.RTCSignalingStateHaveLocalOffer;
    } else if (description.type == 'answer' || description.type == 'rollback') {
      _sigState = RTCSignalingState.RTCSignalingStateStable;
    }
  }

  @override
  Future<void> setRemoteDescription(RTCSessionDescription description) async {
    lastRemoteDescription = description;
    if (description.type == 'answer') {
      _sigState = RTCSignalingState.RTCSignalingStateStable;
    } else if (description.type == 'offer') {
      _sigState = RTCSignalingState.RTCSignalingStateHaveRemoteOffer;
    }
  }

  @override
  Future<void> restartIce() async {
    restartIceCalls++;
  }

  @override
  Future<void> addCandidate(RTCIceCandidate candidate) async {}

  @override
  Future<List<StatsReport>> getStats([MediaStreamTrack? track]) async =>
      statsToReturn;

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const baseTs = 1735400100000;

  Future<void> flushSignals(CallController ctrl) async {
    await Future<void>.delayed(Duration.zero);
    await ctrl.signalQueueIdle;
  }

  CallSignalEvent makeInvite({
    required String callId,
    String roomId = '!room1:example.org',
    String senderId = '@alice:example.org',
    String? eventId,
    int? originServerTs = baseTs,
    int lifetime = 60000,
    bool video = false,
  }) =>
      CallSignalEvent(
        roomId: roomId,
        senderId: senderId,
        eventType: 'm.call.invite',
        eventId: eventId,
        originServerTs: originServerTs,
        content: {
          'call_id': callId,
          'party_id': 'remote-p1',
          'version': '1',
          'lifetime': lifetime,
          'offer': {
            'type': 'offer',
            'sdp': video
                ? 'v=0\r\nm=audio 9\r\nm=video 9\r\n'
                : 'v=0\r\nm=audio 9\r\n',
          },
        },
      );

  group('Area A — Incoming calls reliability', () {
    test('serializes concurrent invite + hangup in same sync batch cleanly', () async {
      final matrix = _FakeMatrixService();
      final sound = _FakeSoundService();
      final notifs = _FakeNotificationService();
      final ctrl = CallController(
        matrixService: matrix,
        miniWindowService: NoopMiniWindowService(),
        soundService: sound,
        notificationService: notifs,
        nowMsProvider: () => baseTs,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
      );

      // Fire invite and immediate hangup synchronously back-to-back.
      matrix.callSignals.add(makeInvite(callId: 'c-batch', eventId: '\$ev1'));
      matrix.callSignals.add(
        const CallSignalEvent(
          roomId: '!room1:example.org',
          senderId: '@alice:example.org',
          eventType: 'm.call.hangup',
          eventId: '\$ev2',
          content: {'call_id': 'c-batch', 'party_id': 'remote-p1'},
        ),
      );
      await flushSignals(ctrl);

      expect(ctrl.phase, CallPhase.idle);
      expect(ctrl.callId, isNull);

      // Replaying the exact same ended call_id with a new event_id must NOT ring again.
      matrix.callSignals.add(makeInvite(callId: 'c-batch', eventId: '\$ev3'));
      await flushSignals(ctrl);
      expect(ctrl.phase, CallPhase.idle);

      ctrl.dispose();
      await matrix.dispose();
    });

    test('filters stale invites past lifetime + clock skew and deduplicates by eventId', () async {
      final matrix = _FakeMatrixService();
      final sound = _FakeSoundService();
      final notifs = _FakeNotificationService();
      final ctrl = CallController(
        matrixService: matrix,
        miniWindowService: NoopMiniWindowService(),
        soundService: sound,
        notificationService: notifs,
        nowMsProvider: () => baseTs,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
      );

      // Stale invite (90s old > 60s + 15s) is dropped.
      matrix.callSignals.add(
        makeInvite(
          callId: 'c-old',
          eventId: '\$stale',
          originServerTs: baseTs - 90000,
        ),
      );
      await flushSignals(ctrl);
      expect(ctrl.phase, CallPhase.idle);
      expect(sound.ringtoneStarts, 0);

      // Fresh invite rings once; duplicate event_id does not ring twice.
      matrix.callSignals.add(makeInvite(callId: 'c-fresh', eventId: '\$ev-fresh'));
      matrix.callSignals.add(makeInvite(callId: 'c-fresh', eventId: '\$ev-fresh'));
      await flushSignals(ctrl);
      expect(ctrl.phase, CallPhase.incomingRinging);
      expect(ctrl.callId, 'c-fresh');
      expect(sound.ringtoneStarts, 1);
      expect(notifs.shownCallIds, ['c-fresh']);

      ctrl.dispose();
      await matrix.dispose();
    });

    test('repeated fresh calls with new call_id always ring cleanly', () async {
      final matrix = _FakeMatrixService();
      final sound = _FakeSoundService();
      final ctrl = CallController(
        matrixService: matrix,
        miniWindowService: NoopMiniWindowService(),
        soundService: sound,
        notificationService: _FakeNotificationService(),
        nowMsProvider: () => baseTs,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
      );

      matrix.callSignals.add(makeInvite(callId: 'call-100', eventId: '\$e1'));
      await flushSignals(ctrl);
      expect(ctrl.phase, CallPhase.incomingRinging);
      expect(ctrl.callId, 'call-100');

      await ctrl.declineCall();
      expect(ctrl.phase, CallPhase.idle);

      // Second fresh call from same caller with new call_id must ring cleanly.
      matrix.callSignals.add(makeInvite(callId: 'call-200', eventId: '\$e2'));
      await flushSignals(ctrl);
      expect(ctrl.phase, CallPhase.incomingRinging);
      expect(ctrl.callId, 'call-200');
      expect(sound.ringtoneStarts, 2);

      ctrl.dispose();
      await matrix.dispose();
    });

    test('glare only resolves in same room; another room gets busy reject; stale ringing yields to fresh invite', () async {
      var now = baseTs;
      final matrix = _FakeMatrixService();
      final fakePc = _FakePeerConnection();
      var streamSeq = 0;

      final ctrl = CallController(
        matrixService: matrix,
        miniWindowService: NoopMiniWindowService(),
        soundService: _FakeSoundService(),
        notificationService: _FakeNotificationService(),
        nowMsProvider: () => now,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
        enumerateDevicesOverride: () async => const [],
        getUserMediaOverride: (_) async => _FakeStream(
          'stream-${++streamSeq}',
          'local',
          [_FakeTrack('a-$streamSeq', 'audio')],
        ),
        createPeerConnectionOverride: (_) async => fakePc,
      );

      // 1. Outgoing ringing in !room1.
      await ctrl.startCall(
        targetRoomId: '!room1:example.org',
        targetPeerName: 'Alice',
        video: false,
      );
      expect(ctrl.phase, CallPhase.outgoingRinging);
      final localCallId = ctrl.callId!;

      // 2. Incoming call from ANOTHER room (!room2) while busy -> MUST send m.call.reject (busy), NOT glare!
      matrix.callSignals.add(
        makeInvite(
          callId: '0000-lexicographically-smaller',
          roomId: '!room2:example.org',
          senderId: '@charlie:example.org',
          eventId: '\$busy-1',
          originServerTs: now,
        ),
      );
      await flushSignals(ctrl);
      expect(ctrl.roomId, '!room1:example.org');
      expect(ctrl.callId, localCallId);
      final busyReject = matrix.sentEvents.last;
      expect(busyReject.roomId, '!room2:example.org');
      expect(busyReject.eventType, 'm.call.reject');
      expect(busyReject.content['call_id'], '0000-lexicographically-smaller');
      expect(busyReject.content['reason'], 'busy');

      // 3. Simultaneous glare in the SAME room (!room1) with lexicographically smaller call_id wins.
      matrix.callSignals.add(
        makeInvite(
          callId: '0000-glare-winner',
          roomId: '!room1:example.org',
          senderId: '@alice:example.org',
          eventId: '\$glare-1',
          originServerTs: now,
        ),
      );
      await flushSignals(ctrl);
      expect(ctrl.phase, CallPhase.incomingRinging);
      expect(ctrl.callId, '0000-glare-winner');

      // 4. Advance clock past stale timeout (80s) -> stale incomingRinging MUST NOT block a newer call_id.
      now += 80000;
      matrix.callSignals.add(
        makeInvite(
          callId: 'zzzz-newer-call-after-stale',
          roomId: '!room1:example.org',
          senderId: '@alice:example.org',
          eventId: '\$fresh-after-stale',
          originServerTs: now,
        ),
      );
      await flushSignals(ctrl);
      expect(ctrl.phase, CallPhase.incomingRinging);
      expect(ctrl.callId, 'zzzz-newer-call-after-stale');

      ctrl.dispose();
      await matrix.dispose();
    });

    test('resetForAccountSwitch tears down active call and resets dedup caches', () async {
      final matrix = _FakeMatrixService();
      final ctrl = CallController(
        matrixService: matrix,
        miniWindowService: NoopMiniWindowService(),
        soundService: _FakeSoundService(),
        notificationService: _FakeNotificationService(),
        nowMsProvider: () => baseTs,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
      );

      matrix.callSignals.add(makeInvite(callId: 'c-acct1', eventId: '\$acct1-ev'));
      await flushSignals(ctrl);
      expect(ctrl.phase, CallPhase.incomingRinging);
      expect(ctrl.isCallActive, isTrue);

      await ctrl.resetForAccountSwitch();
      expect(ctrl.phase, CallPhase.idle);
      expect(ctrl.isCallActive, isFalse);
      expect(ctrl.callId, isNull);
      expect(ctrl.roomId, isNull);

      // After account switch, eventId/callId cache was cleared cleanly.
      matrix.callSignals.add(makeInvite(callId: 'c-acct1', eventId: '\$acct1-ev'));
      await flushSignals(ctrl);
      expect(ctrl.phase, CallPhase.incomingRinging);

      ctrl.dispose();
      await matrix.dispose();
    });

    test('ICE restart creates iceRestart offer, tunes Opus SDP, sets local desc, and sends m.call.negotiate', () async {
      final matrix = _FakeMatrixService();
      final fakePc = _FakePeerConnection();

      final ctrl = CallController(
        matrixService: matrix,
        miniWindowService: NoopMiniWindowService(),
        soundService: _FakeSoundService(),
        notificationService: _FakeNotificationService(),
        nowMsProvider: () => baseTs,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
        enumerateDevicesOverride: () async => const [],
        getUserMediaOverride: (_) async => _FakeStream(
          'stream-1',
          'local',
          [_FakeTrack('audio-1', 'audio')],
        ),
        createPeerConnectionOverride: (_) async => fakePc,
      );

      await ctrl.startCall(
        targetRoomId: '!room1:example.org',
        targetPeerName: 'Alice',
        video: false,
      );
      // Verify audio sender maxBitrate was applied (~48 kbps for voice).
      final audioSender = fakePc._senders.single;
      expect(audioSender.setParametersCalled, isTrue);
      expect(audioSender.parameters.encodings!.first.maxBitrate, 48000);

      // Verify initial invite SDP had Opus tuned.
      final inviteEvent = matrix.sentEvents.first;
      expect(inviteEvent.eventType, 'm.call.invite');
      final inviteSdp = (inviteEvent.content['offer'] as Map)['sdp'] as String;
      expect(inviteSdp, contains('useinbandfec=1'));
      expect(inviteSdp, contains('maxaveragebitrate=48000'));

      // Complete remote answer so signaling state returns to stable.
      await fakePc.setRemoteDescription(
        RTCSessionDescription(_FakePeerConnection._sampleOfferSdp, 'answer'),
      );

      // Trigger ICE restart.
      await ctrl.attemptIceRestartForTest();

      expect(fakePc.restartIceCalls, 1);
      expect(fakePc.offerConstraintHistory.last['iceRestart'], isTrue);
      expect(fakePc.lastLocalDescription?.type, 'offer');
      expect(fakePc.lastLocalDescription?.sdp, contains('useinbandfec=1'));

      final negotiateEv = matrix.sentEvents.last;
      expect(negotiateEv.eventType, 'm.call.negotiate');
      expect(negotiateEv.content['call_id'], ctrl.callId);
      final desc = negotiateEv.content['description'] as Map<String, dynamic>;
      expect(desc['type'], 'offer');
      expect(desc['sdp'], contains('maxaveragebitrate=48000'));

      ctrl.dispose();
      await matrix.dispose();
    });
  });

  group('Area C — Live device unplug fallback, selectAudioInput & state getters', () {
    test('unplugging active audio input mid-call falls back and replaces track', () async {
      final matrix = _FakeMatrixService();
      final fakePc = _FakePeerConnection();
      final capturedConstraints = <Map<String, dynamic>>[];
      var trackSeq = 0;

      var devices = [
        MediaDeviceInfo(
          deviceId: 'usb-mic',
          groupId: 'g-usb',
          kind: 'audioinput',
          label: 'USB Podcast Mic',
        ),
        MediaDeviceInfo(
          deviceId: 'builtin-mic',
          groupId: 'g-builtin',
          kind: 'audioinput',
          label: 'Built-in Microphone',
        ),
        MediaDeviceInfo(
          deviceId: 'usb-out',
          groupId: 'g-usb',
          kind: 'audiooutput',
          label: 'USB Headphones',
        ),
        MediaDeviceInfo(
          deviceId: 'builtin-out',
          groupId: 'g-builtin',
          kind: 'audiooutput',
          label: 'Built-in Speakers',
        ),
      ];

      final nativeOutSelections = <String>[];
      final nativeInSelections = <String>[];

      final ctrl = CallController(
        matrixService: matrix,
        miniWindowService: NoopMiniWindowService(),
        soundService: _FakeSoundService(),
        notificationService: _FakeNotificationService(),
        nowMsProvider: () => baseTs,
        platformOverride: CallAudioPlatform.windows,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
        enumerateDevicesOverride: () async => devices,
        selectAudioInputNativeOverride: (id) async {
          nativeInSelections.add(id);
          if (id == 'fail-native-mic') {
            throw StateError('native ADM switch unsupported');
          }
        },
        selectAudioOutputNativeOverride: (id) async {
          nativeOutSelections.add(id);
        },
        getUserMediaOverride: (constraints) async {
          capturedConstraints.add(constraints);
          return _FakeStream(
            's-${++trackSeq}',
            'local',
            [_FakeTrack('audio-$trackSeq', 'audio')],
          );
        },
        createPeerConnectionOverride: (_) async => fakePc,
      );

      // Pre-select USB mic and USB output before starting call.
      await ctrl.selectAudioInput('usb-mic');
      await ctrl.selectAudioOutput('usb-out');

      await ctrl.startCall(
        targetRoomId: '!room1:example.org',
        targetPeerName: 'Alice',
        video: false,
      );

      // Saved audio input was passed using Windows optional sourceId format!
      final firstAudioConstraint =
          capturedConstraints.first['audio'] as Map<String, dynamic>;
      expect(firstAudioConstraint['optional'], [
        {'sourceId': 'usb-mic'},
      ]);
      expect(nativeInSelections, contains('usb-mic'));
      expect(nativeOutSelections, contains('usb-out'));

      // Unplug USB headset (both mic & output vanish).
      devices = [
        MediaDeviceInfo(
          deviceId: 'builtin-mic',
          groupId: 'g-builtin',
          kind: 'audioinput',
          label: 'Built-in Microphone',
        ),
        MediaDeviceInfo(
          deviceId: 'builtin-out',
          groupId: 'g-builtin',
          kind: 'audiooutput',
          label: 'Built-in Speakers',
        ),
      ];

      await ctrl.handleDeviceChangeForTest();

      expect(ctrl.selectedAudioInputId, 'builtin-mic');
      expect(ctrl.selectedAudioOutputId, 'builtin-out');
      expect(fakePc._senders.single.replacedTracks.length, 1);
      expect(fakePc._senders.single.track?.id, 'audio-2');

      // Fallback when native ADM selectAudioInput throws uses Windows sourceId constraint.
      await ctrl.selectAudioInput('fail-native-mic');
      final fallbackAudioConstraint =
          capturedConstraints.last['audio'] as Map<String, dynamic>;
      expect(fallbackAudioConstraint['optional'], [
        {'sourceId': 'fail-native-mic'},
      ]);
      expect(ctrl.selectedAudioInputId, 'fail-native-mic');

      // Simulate audio track onEnded mid-call -> automatically recovers to working mic!
      final currentTrack = fakePc._senders.single.track!;
      currentTrack.onEnded?.call();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ctrl.selectedAudioInputId, 'builtin-mic');
      expect(fakePc._senders.single.track?.id, isNot(currentTrack.id));

      ctrl.dispose();
      await matrix.dispose();
    });

    test('exposes accurate wakelock, visibility, and proximity getters', () async {
      final matrix = _FakeMatrixService();
      var outputs = [
        MediaDeviceInfo(deviceId: 'earpiece', kind: 'audiooutput', label: 'Earpiece'),
        MediaDeviceInfo(deviceId: 'speaker', kind: 'audiooutput', label: 'Speaker'),
      ];
      final ctrl = CallController(
        matrixService: matrix,
        miniWindowService: NoopMiniWindowService(),
        soundService: _FakeSoundService(),
        notificationService: _FakeNotificationService(),
        nowMsProvider: () => baseTs,
        platformOverride: CallAudioPlatform.android,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
        enumerateDevicesOverride: () async => outputs,
        selectAudioOutputNativeOverride: (_) async {},
      );

      await ctrl.refreshDevices();
      expect(ctrl.isCallActive, isFalse);
      expect(ctrl.isCallScreenVisible, isFalse);
      expect(ctrl.shouldKeepScreenAwake, isFalse);
      expect(ctrl.shouldUseProximitySensor, isFalse);

      // Voice incoming call on Android (earpiece default when no headset connected).
      matrix.callSignals.add(makeInvite(callId: 'c-voice', eventId: '\$v1', video: false));
      await flushSignals(ctrl);
      expect(ctrl.isCallActive, isTrue);
      expect(ctrl.isCallScreenVisible, isTrue);
      expect(ctrl.shouldKeepScreenAwake, isFalse);
      expect(ctrl.isUsingEarpieceOutput, isTrue);
      expect(ctrl.shouldUseProximitySensor, isTrue);

      // Turning speakerphone on disables earpiece & proximity sensor.
      await ctrl.setSpeakerphoneOn(true);
      expect(ctrl.isUsingEarpieceOutput, isFalse);
      expect(ctrl.shouldUseProximitySensor, isFalse);

      // Back to earpiece enables proximity sensor again.
      await ctrl.selectAudioOutput('earpiece');
      expect(ctrl.isUsingEarpieceOutput, isTrue);
      expect(ctrl.shouldUseProximitySensor, isTrue);

      // Connecting & selecting Bluetooth output disables earpiece & proximity sensor.
      outputs = [
        ...outputs,
        MediaDeviceInfo(deviceId: 'bluetooth', kind: 'audiooutput', label: 'Bluetooth Headset'),
      ];
      await ctrl.refreshDevices();
      await ctrl.selectAudioOutput('bluetooth');
      expect(ctrl.isUsingEarpieceOutput, isFalse);
      expect(ctrl.shouldUseProximitySensor, isFalse);

      // Video call keeps screen awake and disables proximity sensor.
      await ctrl.declineCall();
      matrix.callSignals.add(makeInvite(callId: 'c-video', eventId: '\$v2', video: true));
      await flushSignals(ctrl);
      expect(ctrl.shouldKeepScreenAwake, isTrue);
      expect(ctrl.shouldUseProximitySensor, isFalse);

      // Collapsing stage hides full call screen for active calls, while incomingRinging stays visible.
      ctrl.toggleStageExpanded();
      expect(ctrl.isCallScreenVisible, isTrue); // still incomingRinging

      ctrl.dispose();
      await matrix.dispose();
    });

    test('BUG 1: native floating mini video attaches and detaches on Windows & macOS', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final channel = const MethodChannel('io.github.mirhajian.brisk/mini_panel');
      final recorded = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        recorded.add(call);
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final matrix = _FakeMatrixService();
      final ctrl = CallController(
        matrixService: matrix,
        miniWindowService: NoopMiniWindowService(),
        soundService: _FakeSoundService(),
        notificationService: _FakeNotificationService(),
        nowMsProvider: () => baseTs,
        platformOverride: CallAudioPlatform.windows,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
      );
      ctrl.debugForceSupportsNativeMiniVideo = true;

      // Simulate an active video call and open the floating mini window.
      matrix.callSignals.add(makeInvite(callId: 'c-win-vid', eventId: '\$w1', video: true));
      await flushSignals(ctrl);
      ctrl.phase = CallPhase.connected;
      ctrl.hasRemoteStream = true;
      ctrl.cameraEnabled = true;

      ctrl.setMiniWindowEnabled(true);
      await ctrl.popOutMiniWindow();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        recorded.any((c) => c.method == 'attachMiniVideo'),
        isTrue,
        reason: 'Opening floating mini window on Windows must invoke attachMiniVideo',
      );

      recorded.clear();
      ctrl.setMiniWindowEnabled(false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        recorded.any((c) => c.method == 'detachMiniVideo'),
        isTrue,
        reason: 'Returning focus / closing floating mini window on Windows must invoke detachMiniVideo',
      );

      ctrl.dispose();
      await matrix.dispose();
    });

    test('BUG 2: persists mic, speaker, camera across restarts, re-asserts on reconnect & restores on replug', () async {
      SharedPreferences.setMockInitialValues({});
      var liveDevices = <MediaDeviceInfo>[
        MediaDeviceInfo(deviceId: 'airpods-in', kind: 'audioinput', label: 'AirPods Hands-Free'),
        MediaDeviceInfo(deviceId: 'usb-mic-1', kind: 'audioinput', label: 'Blue Yeti USB'),
        MediaDeviceInfo(deviceId: 'airpods-out', kind: 'audiooutput', label: 'AirPods Stereo'),
        MediaDeviceInfo(deviceId: 'desk-spk-1', kind: 'audiooutput', label: 'Realtek Speakers'),
        MediaDeviceInfo(deviceId: 'builtin-cam', kind: 'videoinput', label: 'Integrated Webcam'),
        MediaDeviceInfo(deviceId: 'usb-cam-1', kind: 'videoinput', label: 'Logitech C920'),
      ];
      final nativeInCalls = <String>[];
      final nativeOutCalls = <String>[];
      final capturedConstraints = <Map<String, dynamic>>[];

      Future<MediaStream> fakeGetUserMedia(Map<String, dynamic> c) async {
        capturedConstraints.add(c);
        final hasVideo = c['video'] != false;
        final tracks = <MediaStreamTrack>[
          _FakeTrack('a-${capturedConstraints.length}', 'audio'),
          if (hasVideo) _FakeTrack('v-${capturedConstraints.length}', 'video'),
        ];
        return _FakeStream('stream-${capturedConstraints.length}', 'local', tracks);
      }

      // 1. User selects USB mic, Desk Speakers, and USB Camera -> persisted to SharedPreferences.
      final matrix1 = _FakeMatrixService();
      final ctrl1 = CallController(
        matrixService: matrix1,
        miniWindowService: NoopMiniWindowService(),
        soundService: _FakeSoundService(),
        notificationService: _FakeNotificationService(),
        nowMsProvider: () => baseTs,
        platformOverride: CallAudioPlatform.windows,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
        enumerateDevicesOverride: () async => liveDevices,
        getUserMediaOverride: fakeGetUserMedia,
        selectAudioInputNativeOverride: (id) async => nativeInCalls.add(id),
        selectAudioOutputNativeOverride: (id) async => nativeOutCalls.add(id),
        createPeerConnectionOverride: (_) async => _FakePeerConnection(),
      );
      await ctrl1.refreshDevices();
      await ctrl1.selectAudioInput('usb-mic-1');
      await ctrl1.selectAudioOutput('desk-spk-1');
      await ctrl1.switchVideoDevice('usb-cam-1');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ctrl1.preferredAudioInputId, 'usb-mic-1');
      expect(ctrl1.preferredAudioOutputId, 'desk-spk-1');
      expect(ctrl1.preferredVideoInputId, 'usb-cam-1');
      ctrl1.dispose();
      await matrix1.dispose();

      // 2. App restarts (brand-new CallController instance) -> loads saved mic, speaker, camera
      //    and starts a call using Windows optional sourceId for both mic and camera.
      nativeInCalls.clear();
      nativeOutCalls.clear();
      capturedConstraints.clear();
      final pc2 = _FakePeerConnection();
      final matrix2 = _FakeMatrixService();
      final ctrl2 = CallController(
        matrixService: matrix2,
        miniWindowService: NoopMiniWindowService(),
        soundService: _FakeSoundService(),
        notificationService: _FakeNotificationService(),
        nowMsProvider: () => baseTs,
        platformOverride: CallAudioPlatform.windows,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
        enumerateDevicesOverride: () async => liveDevices,
        getUserMediaOverride: fakeGetUserMedia,
        selectAudioInputNativeOverride: (id) async => nativeInCalls.add(id),
        selectAudioOutputNativeOverride: (id) async => nativeOutCalls.add(id),
        createPeerConnectionOverride: (_) async => pc2,
      );
      await ctrl2.startCall(
        targetRoomId: '!r:example.org',
        targetPeerName: 'Bob',
        video: true,
      );
      expect(ctrl2.selectedAudioInputId, 'usb-mic-1');
      expect(ctrl2.selectedAudioOutputId, 'desk-spk-1');
      expect(ctrl2.selectedVideoInputId, 'usb-cam-1');
      final initialAudio = capturedConstraints.first['audio'] as Map<String, dynamic>;
      final initialVideo = capturedConstraints.first['video'] as Map<String, dynamic>;
      expect(initialAudio['optional'], [{'sourceId': 'usb-mic-1'}]);
      expect(initialVideo['optional'], [{'sourceId': 'usb-cam-1'}]);

      // 3. ICE disconnects & reconnects -> MUST re-assert usb-mic-1 & desk-spk-1 (not AirPods!).
      nativeInCalls.clear();
      nativeOutCalls.clear();
      pc2.onIceConnectionState?.call(
        RTCIceConnectionState.RTCIceConnectionStateDisconnected,
      );
      pc2.onIceConnectionState?.call(
        RTCIceConnectionState.RTCIceConnectionStateConnected,
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(nativeInCalls, contains('usb-mic-1'));
      expect(nativeOutCalls, contains('desk-spk-1'));

      // 4. Unplug USB mic, speakers & camera -> temporary fallback to AirPods/builtin WITHOUT erasing preference!
      liveDevices = [
        MediaDeviceInfo(deviceId: 'airpods-in', kind: 'audioinput', label: 'AirPods Hands-Free'),
        MediaDeviceInfo(deviceId: 'airpods-out', kind: 'audiooutput', label: 'AirPods Stereo'),
        MediaDeviceInfo(deviceId: 'builtin-cam', kind: 'videoinput', label: 'Integrated Webcam'),
      ];
      await ctrl2.reconcileAndReassertDevices(reassertActive: true);
      expect(ctrl2.selectedAudioInputId, 'airpods-in');
      expect(ctrl2.selectedAudioOutputId, 'airpods-out');
      expect(ctrl2.selectedVideoInputId, 'builtin-cam');
      // Saved preferences stay intact!
      expect(ctrl2.preferredAudioInputId, 'usb-mic-1');
      expect(ctrl2.preferredAudioOutputId, 'desk-spk-1');
      expect(ctrl2.preferredVideoInputId, 'usb-cam-1');

      // 5. Replug USB mic (even with a new Windows GUID!) & speakers & camera -> auto-restores!
      nativeInCalls.clear();
      nativeOutCalls.clear();
      liveDevices = [
        MediaDeviceInfo(deviceId: 'airpods-in', kind: 'audioinput', label: 'AirPods Hands-Free'),
        MediaDeviceInfo(deviceId: 'usb-mic-new-guid', kind: 'audioinput', label: 'Blue Yeti USB'),
        MediaDeviceInfo(deviceId: 'airpods-out', kind: 'audiooutput', label: 'AirPods Stereo'),
        MediaDeviceInfo(deviceId: 'desk-spk-1', kind: 'audiooutput', label: 'Realtek Speakers'),
        MediaDeviceInfo(deviceId: 'builtin-cam', kind: 'videoinput', label: 'Integrated Webcam'),
        MediaDeviceInfo(deviceId: 'usb-cam-1', kind: 'videoinput', label: 'Logitech C920'),
      ];
      await ctrl2.reconcileAndReassertDevices(reassertActive: true);
      expect(ctrl2.selectedAudioInputId, 'usb-mic-new-guid');
      expect(ctrl2.selectedAudioOutputId, 'desk-spk-1');
      expect(ctrl2.selectedVideoInputId, 'usb-cam-1');
      expect(nativeInCalls, contains('usb-mic-new-guid'));
      expect(nativeOutCalls, contains('desk-spk-1'));

      ctrl2.dispose();
      await matrix2.dispose();
    });

    test('Windows hangUp dismisses call UI immediately even if remote stream dispose would throw', () async {
      SharedPreferences.setMockInitialValues({});
      final matrix = _FakeMatrixService();
      final pc = _FakePeerConnection();
      var remoteDisposeAttempted = false;

      final ctrl = CallController(
        matrixService: matrix,
        miniWindowService: NoopMiniWindowService(),
        soundService: _FakeSoundService(),
        notificationService: _FakeNotificationService(),
        nowMsProvider: () => baseTs,
        platformOverride: CallAudioPlatform.windows,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
        enumerateDevicesOverride: () async => const [],
        getUserMediaOverride: (_) async => _FakeStream('local-s1', 'local', [
          _FakeTrack('local-a1', 'audio'),
          _FakeTrack('local-v1', 'video'),
        ]),
        createPeerConnectionOverride: (_) async => pc,
      );

      await ctrl.startCall(
        targetRoomId: '!r:example.org',
        targetPeerName: 'Alice',
        video: true,
      );

      // Simulate Windows flutter_webrtc remote stream (ownerTag = pcId != 'local')
      // whose dispose() throws PlatformException(MediaStreamDisposeFailed).
      final remoteStream = _ThrowingDisposeRemoteStream(
        'remote-s1',
        'pc-uuid-windows',
        [_FakeTrack('rem-v1', 'video'), _FakeTrack('rem-a1', 'audio')],
        onDisposeCalled: () => remoteDisposeAttempted = true,
      );
      pc.onAddStream?.call(remoteStream);
      pc.onConnectionState?.call(
        RTCPeerConnectionState.RTCPeerConnectionStateConnected,
      );
      expect(ctrl.phase, CallPhase.connected);
      expect(ctrl.isInCall, isTrue);

      var notifiedIdle = false;
      ctrl.addListener(() {
        if (ctrl.phase == CallPhase.idle) notifiedIdle = true;
      });

      // Hang up must NOT throw, must NOT call dispose() on peer-owned remote
      // stream, must send m.call.hangup, and must immediately reset UI to idle.
      await ctrl.hangUp();
      expect(remoteDisposeAttempted, isFalse);
      expect(ctrl.phase, CallPhase.idle);
      expect(ctrl.isInCall, isFalse);
      expect(ctrl.roomId, isNull);
      expect(ctrl.callId, isNull);
      expect(notifiedIdle, isTrue);
      expect(pc.closed, isTrue);
      expect(
        matrix.sentEvents.any((e) => e.eventType == 'm.call.hangup'),
        isTrue,
      );

      ctrl.dispose();
      await matrix.dispose();
    });

    test('Windows Unified-Plan video track is not clobbered by audio onTrack or empty onAddStream, and tracks remoteVideoMuted', () async {
      SharedPreferences.setMockInitialValues({});
      final matrix = _FakeMatrixService();
      final pc = _FakePeerConnection();

      final ctrl = CallController(
        matrixService: matrix,
        miniWindowService: NoopMiniWindowService(),
        soundService: _FakeSoundService(),
        notificationService: _FakeNotificationService(),
        nowMsProvider: () => baseTs,
        platformOverride: CallAudioPlatform.windows,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
        enumerateDevicesOverride: () async => const [],
        getUserMediaOverride: (_) async => _FakeStream('local-s2', 'local', [
          _FakeTrack('local-a2', 'audio'),
          _FakeTrack('local-v2', 'video'),
        ]),
        createPeerConnectionOverride: (_) async => pc,
      );

      await ctrl.startCall(
        targetRoomId: '!r:example.org',
        targetPeerName: 'Alice',
        video: true,
      );
      final activeCallId = ctrl.callId!;

      // 1. Video onTrack arrives first (with stream snapshot initially missing
      //    the video track on Dart side).
      final videoTrack = _FakeTrack('mac-v1', 'video');
      final videoStream = _FakeStream('mac-stream-1', 'pc-win', []);
      pc.onTrack?.call(
        RTCTrackEvent(
          track: videoTrack,
          streams: [videoStream],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.hasRemoteStream, isTrue);
      expect(videoStream.getVideoTracks().map((t) => t.id), contains('mac-v1'));

      // 2. Audio onTrack arrives next for the SAME stream ID with an empty video
      //    track list — must NOT overwrite remote video state.
      final audioTrack = _FakeTrack('mac-a1', 'audio');
      final audioOnlySnapshot = _FakeStream('mac-stream-1', 'pc-win', [audioTrack]);
      pc.onTrack?.call(
        RTCTrackEvent(
          track: audioTrack,
          streams: [audioOnlySnapshot],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.hasRemoteStream, isTrue);

      // 3. Delayed onAddStream fires with empty videoTracks — must NOT drop video.
      pc.onAddStream?.call(_FakeStream('mac-stream-1', 'pc-win', [audioTrack]));
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.hasRemoteStream, isTrue);

      // 4. Remote peer toggles camera off & back on via sdp_stream_metadata_changed.
      matrix.callSignals.add(
        CallSignalEvent(
          roomId: '!r:example.org',
          senderId: '@alice:example.org',
          eventType: 'm.call.sdp_stream_metadata_changed',
          content: {
            'call_id': activeCallId,
            'party_id': 'remote-party',
            'version': '1',
            'sdp_stream_metadata': {
              'mac-stream-1': {
                'purpose': 'm.usermedia',
                'audio_muted': false,
                'video_muted': true,
              },
            },
          },
        ),
      );
      await flushSignals(ctrl);
      expect(ctrl.remoteVideoMuted, isTrue);

      matrix.callSignals.add(
        CallSignalEvent(
          roomId: '!r:example.org',
          senderId: '@alice:example.org',
          eventType: 'm.call.sdp_stream_metadata_changed',
          content: {
            'call_id': activeCallId,
            'party_id': 'remote-party',
            'version': '1',
            'sdp_stream_metadata': {
              'mac-stream-1': {
                'purpose': 'm.usermedia',
                'audio_muted': false,
                'video_muted': false,
              },
            },
          },
        ),
      );
      await flushSignals(ctrl);
      expect(ctrl.remoteVideoMuted, isFalse);

      ctrl.dispose();
      await matrix.dispose();
    });

    test('Windows concurrent input+output selection persists both and passes output deviceId into getUserMedia', () async {
      SharedPreferences.setMockInitialValues({});
      final liveDevices = <MediaDeviceInfo>[
        MediaDeviceInfo(deviceId: 'guid-mic-realtek', kind: 'audioinput', label: 'Default - Microphone (Realtek)'),
        MediaDeviceInfo(deviceId: 'guid-mic-realtek', kind: 'audioinput', label: 'Microphone (Realtek)'),
        MediaDeviceInfo(deviceId: 'guid-mic-usb', kind: 'audioinput', label: 'USB Condenser Mic'),
        MediaDeviceInfo(deviceId: 'guid-spk-airpods', kind: 'audiooutput', label: 'AirPods Stereo'),
        MediaDeviceInfo(deviceId: 'guid-spk-realtek', kind: 'audiooutput', label: 'Speakers (Realtek)'),
      ];

      final matrix1 = _FakeMatrixService();
      final ctrl1 = CallController(
        matrixService: matrix1,
        miniWindowService: NoopMiniWindowService(),
        soundService: _FakeSoundService(),
        notificationService: _FakeNotificationService(),
        nowMsProvider: () => baseTs,
        platformOverride: CallAudioPlatform.windows,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
        enumerateDevicesOverride: () async => liveDevices,
        selectAudioInputNativeOverride: (_) async {},
        selectAudioOutputNativeOverride: (_) async {},
        createPeerConnectionOverride: (_) async => _FakePeerConnection(),
      );
      await ctrl1.refreshDevices();

      // Fire input and output selections concurrently (mimicking rapid clicks in popover).
      await Future.wait([
        ctrl1.selectAudioInput('guid-mic-usb'),
        ctrl1.selectAudioOutput('guid-spk-realtek'),
      ]);
      ctrl1.dispose();
      await matrix1.dispose();

      // Restart with a fresh CallController and simulate primary getUserMedia failing
      // once (e.g. strict sampleRate) — retry MUST keep preferred input & output!
      final capturedConstraints = <Map<String, dynamic>>[];
      var getUserMediaCalls = 0;
      final matrix2 = _FakeMatrixService();
      final ctrl2 = CallController(
        matrixService: matrix2,
        miniWindowService: NoopMiniWindowService(),
        soundService: _FakeSoundService(),
        notificationService: _FakeNotificationService(),
        nowMsProvider: () => baseTs,
        platformOverride: CallAudioPlatform.windows,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
        enumerateDevicesOverride: () async => liveDevices,
        getUserMediaOverride: (c) async {
          capturedConstraints.add(c);
          getUserMediaCalls++;
          if (getUserMediaCalls == 1) {
            throw Exception('strict sampleRate rejected');
          }
          return _FakeStream('win-local', 'local', [_FakeTrack('a1', 'audio')]);
        },
        selectAudioInputNativeOverride: (_) async {},
        selectAudioOutputNativeOverride: (_) async {},
        createPeerConnectionOverride: (_) async => _FakePeerConnection(),
      );

      await ctrl2.startCall(
        targetRoomId: '!r:example.org',
        targetPeerName: 'Bob',
        video: false,
      );

      expect(ctrl2.selectedAudioInputId, 'guid-mic-usb');
      expect(ctrl2.selectedAudioOutputId, 'guid-spk-realtek');
      expect(capturedConstraints.length, 2);
      final firstAudio = capturedConstraints[0]['audio'] as Map<String, dynamic>;
      final retryAudio = capturedConstraints[1]['audio'] as Map<String, dynamic>;
      expect(firstAudio['optional'], [{'sourceId': 'guid-mic-usb'}]);
      expect(firstAudio['deviceId'], 'guid-spk-realtek');
      // Retry keeps BOTH preferred input and output while dropping sampleRate.
      expect(retryAudio['optional'], [{'sourceId': 'guid-mic-usb'}]);
      expect(retryAudio['deviceId'], 'guid-spk-realtek');
      expect(retryAudio.containsKey('sampleRate'), isFalse);

      ctrl2.dispose();
      await matrix2.dispose();
    });

    test('pollStats records negotiated inbound/outbound video codecs and received frame sizes', () async {
      SharedPreferences.setMockInitialValues({});
      final matrix = _FakeMatrixService();
      final pc = _FakePeerConnection();
      final recorder = CallDiagnosticsRecorder();

      pc.statsToReturn = [
        StatsReport('codec-v-in', 'codec', 0, {
          'mimeType': 'video/H264',
          'clockRate': 90000,
          'sdpFmtpLine': 'level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f',
        }),
        StatsReport('codec-v-out', 'codec', 0, {
          'mimeType': 'video/VP8',
          'clockRate': 90000,
        }),
        StatsReport('in-v', 'inbound-rtp', 0, {
          'kind': 'video',
          'bytesReceived': 450000,
          'frameWidth': 1280,
          'frameHeight': 720,
          'framesPerSecond': 29.5,
          'framesReceived': 300,
          'framesDecoded': 299,
          'keyFramesDecoded': 2,
          'packetsReceived': 1200,
          'packetsLost': 1,
          'codecId': 'codec-v-in',
        }),
        StatsReport('out-v', 'outbound-rtp', 0, {
          'kind': 'video',
          'bytesSent': 420000,
          'frameWidth': 1280,
          'frameHeight': 720,
          'framesPerSecond': 30.0,
          'qualityLimitationReason': 'none',
          'codecId': 'codec-v-out',
        }),
      ];

      final ctrl = CallController(
        matrixService: matrix,
        miniWindowService: NoopMiniWindowService(),
        soundService: _FakeSoundService(),
        notificationService: _FakeNotificationService(),
        diagnosticsRecorder: recorder,
        nowMsProvider: () => baseTs,
        platformOverride: CallAudioPlatform.windows,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
        enumerateDevicesOverride: () async => const [],
        getUserMediaOverride: (_) async => _FakeStream('local-s3', 'local', [
          _FakeTrack('local-a3', 'audio'),
          _FakeTrack('local-v3', 'video'),
        ]),
        createPeerConnectionOverride: (_) async => pc,
      );

      await ctrl.startCall(
        targetRoomId: '!r:example.org',
        targetPeerName: 'Alice',
        video: true,
      );
      await ctrl.pollStatsForTest();

      expect(recorder.samples, isNotEmpty);
      final sample = recorder.samples.last;
      expect(sample.videoInCodec, 'video/H264');
      expect(sample.videoInCodecFmtp, contains('42e01f'));
      expect(sample.videoOutCodec, 'video/VP8');
      expect(sample.videoInWidth, 1280);
      expect(sample.videoInHeight, 720);
      expect(sample.videoInFps, 29.5);
      expect(sample.videoFramesDecoded, 299);
      expect(sample.videoKeyFramesDecoded, 2);
      expect(sample.remoteRendererWidth, 0);
      expect(ctrl.mediaStats, contains('RXV 1280x720@30(H264)'));
      expect(ctrl.mediaStats, contains('TXV 1280x720@30(VP8)'));

      ctrl.dispose();
      await matrix.dispose();
    });
  });
}

class _ThrowingDisposeRemoteStream extends _FakeStream {
  _ThrowingDisposeRemoteStream(
    super.id,
    super.ownerTag,
    super.initialTracks, {
    required this.onDisposeCalled,
  });

  final VoidCallback onDisposeCalled;

  @override
  Future<void> dispose() async {
    onDisposeCalled();
    throw PlatformException(
      code: 'MediaStreamDisposeFailed',
      message: 'stream [$id] not found!',
    );
  }
}

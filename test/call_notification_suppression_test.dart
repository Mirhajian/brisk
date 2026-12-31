import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brisk/platform/mini_window_service.dart';
import 'package:brisk/platform/notification_service.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/platform/sound_service.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/background_account_watcher.dart';
import 'package:brisk/services/call_controller.dart';
import 'package:brisk/services/call_models.dart';
import 'package:brisk/services/matrix_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordedMessageNotif {
  const _RecordedMessageNotif({
    required this.id,
    required this.title,
    required this.body,
    required this.sound,
    required this.roomId,
    required this.accountUserId,
  });

  final String id;
  final String title;
  final String body;
  final BriskNotifSound sound;
  final String? roomId;
  final String? accountUserId;
}

class _SpyNotificationService extends NotificationService {
  final List<_RecordedMessageNotif> messageNotifs = [];
  final List<String> incomingCallNotifIds = [];
  final List<String?> cancelledCallIds = [];

  @override
  Future<void> showMessageNotification({
    required String id,
    required String title,
    required String accountLabel,
    required String body,
    required BriskNotifSound sound,
    Uint8List? avatarBytes,
    bool isLocked = false,
    bool isGroup = false,
    String? senderName,
    String? roomId,
    String? accountUserId,
  }) async {
    messageNotifs.add(
      _RecordedMessageNotif(
        id: id,
        title: title,
        body: body,
        sound: sound,
        roomId: roomId,
        accountUserId: accountUserId,
      ),
    );
  }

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
    incomingCallNotifIds.add(callId);
  }

  @override
  Future<void> cancelCallNotifications({String? callId}) async {
    cancelledCallIds.add(callId);
  }
}

class _SpySoundService extends SoundService {
  final List<BriskNotifSound> playedNotifSounds = [];
  int ringtoneStarts = 0;
  int ringbackStarts = 0;
  int callStops = 0;

  @override
  Future<void> playNotification(BriskNotifSound sound) async {
    playedNotifSounds.add(sound);
  }

  @override
  Future<void> startRingtone(BriskRingtone tone) async => ringtoneStarts++;

  @override
  Future<void> startRingback() async => ringbackStarts++;

  @override
  Future<void> stopCallAudio() async => callStops++;
}

class _SpyMiniWindowService implements MiniWindowService {
  int showCalls = 0;
  int updateCalls = 0;
  int hideCalls = 0;

  @override
  void setActionHandler(void Function(MiniWindowAction action) handler) {}

  @override
  Future<void> showMiniWindow({
    required String title,
    required String subtitle,
    required bool micMuted,
    required bool cameraOn,
    required bool alwaysOnTop,
  }) async {
    showCalls++;
  }

  @override
  Future<void> updateMiniState({
    required String title,
    required String subtitle,
    required bool micMuted,
    required bool cameraOn,
    required bool alwaysOnTop,
  }) async {
    updateCalls++;
  }

  @override
  Future<void> hideMiniWindow() async {
    hideCalls++;
  }

  @override
  Future<void> setAlwaysOnTop(bool enabled) async {}
}

class _CallNotifMatrixService extends MatrixService {
  final StreamController<SyncConnectionState> _syncCtrl =
      StreamController<SyncConnectionState>.broadcast();
  final StreamController<List<RoomSummary>> _roomsCtrl =
      StreamController<List<RoomSummary>>.broadcast();
  final StreamController<CallSignalEvent> _callCtrl =
      StreamController<CallSignalEvent>.broadcast();
  final StreamController<TypingUpdateEvent> _typingCtrl =
      StreamController<TypingUpdateEvent>.broadcast();
  final StreamController<PresenceUpdateEvent> _presenceCtrl =
      StreamController<PresenceUpdateEvent>.broadcast();
  final StreamController<SendQueueEvent> _sendQueueCtrl =
      StreamController<SendQueueEvent>.broadcast();
  final Map<String, StreamController<List<ChatMessage>>> _msgCtrls = {};

  final List<({String roomId, String eventId})> markReadCalls = [];
  final List<({String roomId, String eventType, Map<String, dynamic> content})>
      sentCallEvents = [];

  List<RoomSummary> currentRooms = [
    const RoomSummary(
      id: '!call-dm:example.org',
      displayName: 'Bob',
      lastMessage: 'See you on the call',
      unreadCount: 0,
      isDirect: true,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 2,
      lastTimestampMs: 1735400000000,
      directPeerUserId: '@bob:example.org',
    ),
    const RoomSummary(
      id: '!other-dm:example.org',
      displayName: 'Carol',
      lastMessage: 'Old message',
      unreadCount: 0,
      isDirect: true,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 2,
      lastTimestampMs: 1735399000000,
      directPeerUserId: '@carol:example.org',
    ),
  ];

  final Map<String, List<ChatMessage>> messagesByRoom = {
    '!call-dm:example.org': const [
      ChatMessage(
        id: r'$msg1',
        roomId: '!call-dm:example.org',
        senderId: '@bob:example.org',
        senderName: 'Bob',
        body: 'See you on the call',
        timestampMs: 1735400000000,
        isOwn: false,
      ),
    ],
    '!other-dm:example.org': const [
      ChatMessage(
        id: r'$other1',
        roomId: '!other-dm:example.org',
        senderId: '@carol:example.org',
        senderName: 'Carol',
        body: 'Old message',
        timestampMs: 1735399000000,
        isOwn: false,
      ),
    ],
  };

  @override
  bool get useSdkTimeline => false;

  @override
  String? get lastSyncError => null;

  @override
  Stream<SyncConnectionState> get syncStateStream => _syncCtrl.stream;

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Stream<CallSignalEvent> get callSignalStream => _callCtrl.stream;

  @override
  Stream<TypingUpdateEvent> get typingStream => _typingCtrl.stream;

  @override
  Stream<PresenceUpdateEvent> get presenceStream => _presenceCtrl.stream;

  @override
  Stream<SendQueueEvent> get sendQueueStream => _sendQueueCtrl.stream;

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) =>
      (_msgCtrls[roomId] ??= StreamController<List<ChatMessage>>.broadcast())
          .stream;

  void emitRooms(List<RoomSummary> rooms) {
    currentRooms = rooms;
    _roomsCtrl.add(rooms);
  }

  void emitRoomMessages(String roomId, List<ChatMessage> msgs) {
    messagesByRoom[roomId] = msgs;
    (_msgCtrls[roomId] ??= StreamController<List<ChatMessage>>.broadcast())
        .add(msgs);
  }

  void emitCallSignal(CallSignalEvent event) {
    _callCtrl.add(event);
  }

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async =>
      SessionInfo(
        userId: '@$username:example.org',
        deviceId: 'DEV1',
        homeserverUrl: homeserverUrl,
        serverName: 'example.org',
        accessToken: 'tok-test',
      );

  @override
  Future<void> startSync() async {
    _syncCtrl.add(SyncConnectionState.syncing);
    _roomsCtrl.add(currentRooms);
  }

  @override
  Future<void> stopSync() async {}

  @override
  Future<List<RoomSummary>> loadRooms() async => currentRooms;

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      messagesByRoom[roomId] ?? const [];

  @override
  Future<List<RoomMember>> loadRoomMembers(String roomId) async => const [];

  @override
  Future<List<PendingOutgoing>> listPendingSends(String roomId) async => const [];

  @override
  Future<MyProfile?> getMyProfile() async => const MyProfile(
        userId: '@alice:example.org',
        displayName: 'Alice',
      );

  @override
  Future<EncryptionStatus> getEncryptionStatus() async => const EncryptionStatus(
        userId: '@alice:example.org',
        deviceId: 'DEV1',
        recoveryState: 'enabled',
        backupState: 'enabled',
        isCrossSigningReady: true,
      );

  @override
  Future<String?> getSavedMessagesRoomId() async => null;

  @override
  Future<void> setMyPresence({required String state, String? statusMsg}) async {}

  @override
  Future<PresenceUpdateEvent?> getUserPresence(String userId) async => null;

  @override
  Future<void> sendTyping({required String roomId, required bool typing}) async {}

  @override
  Future<void> markRead({required String roomId, required String eventId}) async {
    markReadCalls.add((roomId: roomId, eventId: eventId));
  }

  @override
  Future<TurnServerInfo> fetchTurnServer() async => const TurnServerInfo(
        username: 'u',
        password: 'p',
        uris: ['stun:example.org:3478'],
        ttlSeconds: 3600,
      );

  @override
  Future<void> sendCallEvent({
    required String roomId,
    required String eventType,
    required String contentJson,
  }) async {
    sentCallEvents.add((
      roomId: roomId,
      eventType: eventType,
      content: jsonDecode(contentJson) as Map<String, dynamic>,
    ));
  }

  @override
  Future<void> dispose() async {
    await _syncCtrl.close();
    await _roomsCtrl.close();
    await _callCtrl.close();
    await _typingCtrl.close();
    await _presenceCtrl.close();
    await _sendQueueCtrl.close();
    for (final c in _msgCtrls.values) {
      await c.close();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTrack extends MediaStreamTrack {
  _FakeTrack(this._id, this._kind);

  final String _id;
  final String _kind;
  bool _enabled = true;

  @override
  String? get id => _id;

  @override
  String? get kind => _kind;

  @override
  String? get label => _id;

  @override
  bool get enabled => _enabled;

  @override
  set enabled(bool v) => _enabled = v;

  @override
  bool get muted => false;

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStream extends MediaStream {
  _FakeStream(super.id, super.ownerTag, List<MediaStreamTrack> tracks)
      : _tracks = List<MediaStreamTrack>.from(tracks);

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
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSender extends RTCRtpSender {
  _FakeSender(this._senderId, this._track);
  final String _senderId;
  final MediaStreamTrack? _track;

  @override
  String get senderId => _senderId;

  @override
  MediaStreamTrack? get track => _track;

  @override
  RTCRtpParameters get parameters =>
      RTCRtpParameters(encodings: [RTCRtpEncoding(maxBitrate: 0)]);

  @override
  Future<bool> setParameters(RTCRtpParameters parameters) async => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePeerConnection extends RTCPeerConnection {
  final List<_FakeSender> _senders = [];

  static const _sdp = 'v=0\r\n'
      'o=- 1 2 IN IP4 127.0.0.1\r\n'
      's=-\r\n'
      't=0 0\r\n'
      'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
      'a=rtpmap:111 opus/48000/2\r\n'
      'm=video 9 UDP/TLS/RTP/SAVPF 96\r\n'
      'a=rtpmap:96 H264/90000\r\n';

  @override
  RTCSignalingState? get signalingState =>
      RTCSignalingState.RTCSignalingStateStable;

  @override
  Future<RTCRtpSender> addTrack(MediaStreamTrack track, [MediaStream? stream]) async {
    final s = _FakeSender('s-${_senders.length + 1}', track);
    _senders.add(s);
    return s;
  }

  @override
  Future<List<RTCRtpSender>> getSenders() async => List.unmodifiable(_senders);

  @override
  Future<RTCSessionDescription> createOffer([Map<String, dynamic>? constraints]) async =>
      RTCSessionDescription(_sdp, 'offer');

  @override
  Future<RTCSessionDescription> createAnswer([Map<String, dynamic>? constraints]) async =>
      RTCSessionDescription(_sdp, 'answer');

  @override
  Future<void> setLocalDescription(RTCSessionDescription description) async {}

  @override
  Future<void> setRemoteDescription(RTCSessionDescription description) async {}

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<({
  AppController app,
  CallController calls,
  _CallNotifMatrixService matrix,
  _SpyNotificationService notifs,
  _SpySoundService sounds,
  _SpyMiniWindowService mini,
  DateTime Function() getNow,
  void Function(Duration) advanceNow,
})> _createHarness() async {
  var now = DateTime.utc(2026, 12, 30, 12, 0, 0);
  final dir = Directory.systemTemp.createTempSync('brisk_call_notif_test_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));

  final matrix = _CallNotifMatrixService();
  final notifs = _SpyNotificationService();
  final sounds = _SpySoundService();
  final mini = _SpyMiniWindowService();

  final app = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    soundService: sounds,
    notificationService: notifs,
    storePathResolver: () async => dir.path,
    now: () => now,
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
  );
  addTearDown(app.dispose);

  final calls = CallController(
    matrixService: matrix,
    miniWindowService: mini,
    soundService: sounds,
    notificationService: notifs,
    accountLabelProvider: () => app.session?.userId ?? '',
    soundEnabledProvider: () => app.soundEnabled,
    notificationsEnabledProvider: () => app.notificationsEnabled,
    onCallEnded: (roomId, callId) => app.onCallEnded(roomId, callId: callId),
    nowMsProvider: () => now.millisecondsSinceEpoch,
    enablePlatformAudioSession: false,
    bindMediaDeviceChanges: false,
    enumerateDevicesOverride: () async => const [],
    listNativeAudioDevicesOverride: () async => const [],
    getUserMediaOverride: (constraints) async => _FakeStream(
      'local-stream-1',
      'local',
      [
        _FakeTrack('audio-1', 'audio'),
        if (constraints['video'] != false) _FakeTrack('video-1', 'video'),
      ],
    ),
    createPeerConnectionOverride: (_) async => _FakePeerConnection(),
  );
  addTearDown(calls.dispose);

  app.isInCallProvider = () => calls.isInCall;
  app.activeCallRoomIdProvider = () => calls.roomId;

  await app.initialize();
  await app.login(
    homeserverUrl: 'https://example.org',
    username: 'alice',
    password: 'pw',
  );
  await Future<void>.delayed(Duration.zero);

  return (
    app: app,
    calls: calls,
    matrix: matrix,
    notifs: notifs,
    sounds: sounds,
    mini: mini,
    getNow: () => now,
    advanceNow: (d) => now = now.add(d),
  );
}

Future<void> _dispatchSignal(
  _CallNotifMatrixService matrix,
  CallController calls,
  CallSignalEvent event,
) async {
  matrix.emitCallSignal(event);
  await Future<void>.delayed(Duration.zero);
  await calls.signalQueueIdle;
  await Future<void>.delayed(Duration.zero);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BUG 3 — Post-hangup & cross-device call notification suppression', () {
    test(
      'hangup + immediately leaving chat calls markRead and produces 0 notifications on post-call unread bump / encrypted / notice previews',
      () async {
        final h = await _createHarness();
        await h.app.selectRoom('!call-dm:example.org');
        await Future<void>.delayed(Duration.zero);
        h.matrix.markReadCalls.clear();
        h.notifs.messageNotifs.clear();
        h.sounds.playedNotifSounds.clear();

        await h.calls.startCall(
          targetRoomId: '!call-dm:example.org',
          targetPeerName: 'Bob',
          video: true,
        );
        expect(h.calls.isInCall, isTrue);

        // User hangs up and immediately navigates away from the chat.
        await h.calls.hangUp();
        h.app.deselectRoom();
        await Future<void>.delayed(Duration.zero);

        expect(h.calls.isInCall, isFalse);
        // markRead was called for the call room even after leaving the chat!
        expect(
          h.matrix.markReadCalls.where((c) => c.roomId == '!call-dm:example.org'),
          isNotEmpty,
        );

        // 1. Pure non-message unread bump (same preview & timestamp).
        h.matrix.emitRooms([
          h.matrix.currentRooms[0].copyWith(unreadCount: 1),
          h.matrix.currentRooms[1],
        ]);
        await Future<void>.delayed(Duration.zero);

        // 2. Encrypted fallback preview within 20s post-call window.
        h.matrix.emitRooms([
          h.matrix.currentRooms[0].copyWith(
            unreadCount: 2,
            lastMessage: 'Encrypted message',
            lastTimestampMs: 1735400005000,
          ),
          h.matrix.currentRooms[1],
        ]);
        await Future<void>.delayed(Duration.zero);

        // 3. Call-ended notice preview within 20s post-call window.
        h.matrix.emitRooms([
          h.matrix.currentRooms[0].copyWith(
            unreadCount: 3,
            lastMessage: 'Call ended',
            lastTimestampMs: 1735400006000,
          ),
          h.matrix.currentRooms[1],
        ]);
        await Future<void>.delayed(Duration.zero);

        // 4. Empty preview ("New message") within 20s post-call window.
        h.matrix.emitRooms([
          h.matrix.currentRooms[0].copyWith(
            unreadCount: 4,
            lastMessage: '',
            lastTimestampMs: 1735400007000,
          ),
          h.matrix.currentRooms[1],
        ]);
        await Future<void>.delayed(Duration.zero);

        expect(h.notifs.messageNotifs, isEmpty);
        expect(h.sounds.playedNotifSounds, isEmpty);
      },
    );

    test(
      'active/recently-ended call room _msgSub suppresses UnableToDecrypt and call-ended m.notice',
      () async {
        final h = await _createHarness();
        await h.app.selectRoom('!call-dm:example.org');
        await Future<void>.delayed(Duration.zero);
        h.app.setWindowFocused(false); // simulate background / away from chat
        h.notifs.messageNotifs.clear();
        h.sounds.playedNotifSounds.clear();

        await h.calls.startCall(
          targetRoomId: '!call-dm:example.org',
          targetPeerName: 'Bob',
          video: false,
        );
        await h.calls.hangUp();
        await Future<void>.delayed(Duration.zero);

        final existing = h.matrix.messagesByRoom['!call-dm:example.org']!;
        h.matrix.emitRoomMessages('!call-dm:example.org', [
          ...existing,
          const ChatMessage(
            id: r'$utd1',
            roomId: '!call-dm:example.org',
            senderId: '@bob:example.org',
            senderName: 'Bob',
            body: 'Encrypted message (key unavailable on this device)',
            timestampMs: 1735400005000,
            isOwn: false,
          ),
          const ChatMessage(
            id: r'$notice1',
            roomId: '!call-dm:example.org',
            senderId: '@bob:example.org',
            senderName: 'Bob',
            body: 'Voice call ended',
            timestampMs: 1735400006000,
            isOwn: false,
            isNotice: true,
          ),
        ]);
        await Future<void>.delayed(Duration.zero);

        expect(h.notifs.messageNotifs, isEmpty);
        expect(h.sounds.playedNotifSounds, isEmpty);
      },
    );

    test(
      'cross-device own-sender hangup/reject/answer dismisses ringing, cancels call notifications, and blocks replayed invites',
      () async {
        final h = await _createHarness();
        final myUid = h.app.session!.userId;
        final nowMs = h.getNow().millisecondsSinceEpoch;

        // Incoming call from Bob starts ringing on this device.
        await _dispatchSignal(
          h.matrix,
          h.calls,
          CallSignalEvent(
            roomId: '!call-dm:example.org',
            senderId: '@bob:example.org',
            eventType: 'm.call.invite',
            eventId: r'$inv1',
            originServerTs: nowMs - 1000,
            content: const {
              'call_id': 'call-cross-1',
              'party_id': 'bob-party',
              'version': '1',
              'lifetime': 60000,
              'offer': {'type': 'offer', 'sdp': 'v=0\r\nm=audio 9\r\n'},
            },
          ),
        );
        expect(h.calls.phase, CallPhase.incomingRinging);
        expect(h.notifs.incomingCallNotifIds, ['call-cross-1']);

        // Another device of ours hangs up the call -> own-sender m.call.hangup.
        h.matrix.markReadCalls.clear();
        await _dispatchSignal(
          h.matrix,
          h.calls,
          CallSignalEvent(
            roomId: '!call-dm:example.org',
            senderId: myUid,
            eventType: 'm.call.hangup',
            eventId: r'$own-hangup-1',
            originServerTs: nowMs,
            content: const {
              'call_id': 'call-cross-1',
              'party_id': 'other-device-party',
              'version': '1',
            },
          ),
        );

        expect(h.calls.phase, CallPhase.idle);
        expect(h.notifs.cancelledCallIds, contains('call-cross-1'));
        expect(
          h.matrix.markReadCalls.where((c) => c.roomId == '!call-dm:example.org'),
          isNotEmpty,
        );

        // Replayed invite for the same ended callId must NOT ring or notify.
        await _dispatchSignal(
          h.matrix,
          h.calls,
          CallSignalEvent(
            roomId: '!call-dm:example.org',
            senderId: '@bob:example.org',
            eventType: 'm.call.invite',
            eventId: r'$inv1-replay',
            originServerTs: nowMs,
            content: const {
              'call_id': 'call-cross-1',
              'party_id': 'bob-party',
              'version': '1',
              'lifetime': 60000,
              'offer': {'type': 'offer', 'sdp': 'v=0\r\nm=audio 9\r\n'},
            },
          ),
        );
        expect(h.calls.phase, CallPhase.idle);
        expect(h.notifs.incomingCallNotifIds, ['call-cross-1']);

        // Cross-device own-sender m.call.answer also dismisses incoming ringing.
        await _dispatchSignal(
          h.matrix,
          h.calls,
          CallSignalEvent(
            roomId: '!call-dm:example.org',
            senderId: '@bob:example.org',
            eventType: 'm.call.invite',
            eventId: r'$inv2',
            originServerTs: nowMs,
            content: const {
              'call_id': 'call-cross-2',
              'party_id': 'bob-party',
              'version': '1',
              'lifetime': 60000,
              'offer': {'type': 'offer', 'sdp': 'v=0\r\nm=audio 9\r\n'},
            },
          ),
        );
        expect(h.calls.phase, CallPhase.incomingRinging);

        await _dispatchSignal(
          h.matrix,
          h.calls,
          CallSignalEvent(
            roomId: '!call-dm:example.org',
            senderId: myUid,
            eventType: 'm.call.answer',
            eventId: r'$own-ans-2',
            originServerTs: nowMs,
            content: const {
              'call_id': 'call-cross-2',
              'party_id': 'other-device-party',
              'version': '1',
              'answer': {'type': 'answer', 'sdp': 'v=0\r\nm=audio 9\r\n'},
            },
          ),
        );
        expect(h.calls.phase, CallPhase.idle);
        expect(h.notifs.cancelledCallIds, contains('call-cross-2'));
      },
    );

    test(
      'declineCall synchronously records ended callId, invokes markRead, and blocks replayed invite',
      () async {
        final h = await _createHarness();
        final nowMs = h.getNow().millisecondsSinceEpoch;
        await _dispatchSignal(
          h.matrix,
          h.calls,
          CallSignalEvent(
            roomId: '!call-dm:example.org',
            senderId: '@bob:example.org',
            eventType: 'm.call.invite',
            eventId: r'$inv-dec-1',
            originServerTs: nowMs,
            content: const {
              'call_id': 'call-decline-1',
              'party_id': 'bob-party',
              'version': '1',
              'lifetime': 60000,
              'offer': {'type': 'offer', 'sdp': 'v=0\r\nm=audio 9\r\n'},
            },
          ),
        );
        expect(h.calls.phase, CallPhase.incomingRinging);
        h.matrix.markReadCalls.clear();

        await h.calls.declineCall();
        await Future<void>.delayed(Duration.zero);

        expect(h.calls.phase, CallPhase.idle);
        expect(
          h.matrix.sentCallEvents.any((e) => e.eventType == 'm.call.reject'),
          isTrue,
        );
        expect(
          h.matrix.markReadCalls.where((c) => c.roomId == '!call-dm:example.org'),
          isNotEmpty,
        );

        await _dispatchSignal(
          h.matrix,
          h.calls,
          CallSignalEvent(
            roomId: '!call-dm:example.org',
            senderId: '@bob:example.org',
            eventType: 'm.call.invite',
            eventId: r'$inv-dec-replay',
            originServerTs: nowMs + 1000,
            content: const {
              'call_id': 'call-decline-1',
              'party_id': 'bob-party',
              'version': '1',
              'lifetime': 60000,
              'offer': {'type': 'offer', 'sdp': 'v=0\r\nm=audio 9\r\n'},
            },
          ),
        );
        expect(h.calls.phase, CallPhase.idle);
        expect(h.notifs.incomingCallNotifIds, ['call-decline-1']);
      },
    );

    test(
      'stale m.call.invite is silently dropped with 0 call notifications and 0 ringtones',
      () async {
        final h = await _createHarness();
        final nowMs = h.getNow().millisecondsSinceEpoch;

        await _dispatchSignal(
          h.matrix,
          h.calls,
          CallSignalEvent(
            roomId: '!call-dm:example.org',
            senderId: '@bob:example.org',
            eventType: 'm.call.invite',
            eventId: r'$stale-inv-1',
            originServerTs: nowMs - 120000, // older than 60s + 15s skew
            content: const {
              'call_id': 'call-stale-1',
              'party_id': 'bob-party',
              'version': '1',
              'lifetime': 60000,
              'offer': {'type': 'offer', 'sdp': 'v=0\r\nm=audio 9\r\n'},
            },
          ),
        );

        expect(h.calls.phase, CallPhase.idle);
        expect(h.notifs.incomingCallNotifIds, isEmpty);
        expect(h.sounds.ringtoneStarts, 0);
      },
    );
  });

  group('BUG 4 — In-call notification & sound suppression', () {
    test(
      'in-call mute/camera/reaction/peer m.call.* and secondary account encrypted alerts produce 0 notification sounds and 0 stray mini-window updates',
      () async {
        final h = await _createHarness();
        // Select another room so the call room is NOT actively visible in chat view.
        await h.app.selectRoom('!other-dm:example.org');
        await Future<void>.delayed(Duration.zero);
        h.notifs.messageNotifs.clear();
        h.sounds.playedNotifSounds.clear();

        await h.calls.startCall(
          targetRoomId: '!call-dm:example.org',
          targetPeerName: 'Bob',
          video: true,
        );
        final activeCallId = h.calls.callId!;
        expect(h.calls.isInCall, isTrue);

        // Press mute, camera, and reaction controls during call (mini window NOT open).
        h.calls.toggleMic();
        await h.calls.toggleCamera();
        h.calls.sendReaction('👍');
        await Future<void>.delayed(Duration.zero);

        // Floating mini window was NOT popped out -> updateMiniState must NEVER fire.
        expect(h.mini.updateCalls, 0);

        // Peer sends m.call.sdp_stream_metadata_changed (mute/camera/screen-share) and m.call.reaction.
        await _dispatchSignal(
          h.matrix,
          h.calls,
          CallSignalEvent(
            roomId: '!call-dm:example.org',
            senderId: '@bob:example.org',
            eventType: 'm.call.sdp_stream_metadata_changed',
            eventId: r'$meta1',
            content: {
              'call_id': activeCallId,
              'party_id': 'bob-party',
              'version': '1',
              'sdp_stream_metadata': {
                'bob-stream': {
                  'purpose': 'm.screenshare',
                  'audio_muted': true,
                  'video_muted': false,
                },
              },
            },
          ),
        );
        await _dispatchSignal(
          h.matrix,
          h.calls,
          CallSignalEvent(
            roomId: '!call-dm:example.org',
            senderId: '@bob:example.org',
            eventType: 'm.call.reaction',
            eventId: r'$rx1',
            content: {
              'call_id': activeCallId,
              'party_id': 'bob-party',
              'version': '1',
              'emoji': '🔥',
            },
          ),
        );

        // Even if server bumps unreadCount on the active call room via roomsStream -> 0 notifications/sounds.
        h.matrix.emitRooms([
          h.matrix.currentRooms[0].copyWith(
            unreadCount: 2,
            lastMessage: 'Encrypted message',
            lastTimestampMs: 1735400010000,
          ),
          h.matrix.currentRooms[1],
        ]);
        await Future<void>.delayed(Duration.zero);

        // Secondary account watcher receives m.room.encrypted for the active call room -> dropped completely.
        h.app.handleBackgroundAlertForTest(
          const BackgroundMessageAlert(
            accountUserId: '@alice2:example.org',
            accountDisplayName: 'Alice Alt',
            homeserverUrl: 'https://example.org',
            roomId: '!call-dm:example.org',
            roomName: 'Bob',
            senderName: 'Bob',
            body: 'Encrypted message',
            isGroup: false,
            eventId: r'$bg-enc-1',
            isEncrypted: true,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(h.notifs.messageNotifs, isEmpty);
        expect(h.sounds.playedNotifSounds, isEmpty);

        // A real message arriving on a DIFFERENT room while in a call may show a
        // silent banner, but MUST pass BriskNotifSound.silent and NEVER play audio.
        h.app.deselectRoom();
        h.matrix.emitRooms([
          h.matrix.currentRooms[0],
          h.matrix.currentRooms[1].copyWith(
            unreadCount: 1,
            lastMessage: 'Quick question in another chat',
            lastTimestampMs: 1735400020000,
          ),
        ]);
        h.app.handleBackgroundAlertForTest(
          const BackgroundMessageAlert(
            accountUserId: '@alice2:example.org',
            accountDisplayName: 'Alice Alt',
            homeserverUrl: 'https://example.org',
            roomId: '!unrelated-room:example.org',
            roomName: 'Team',
            senderName: 'Dave',
            body: 'Heads up!',
            isGroup: true,
            eventId: r'$bg-real-1',
            isEncrypted: false,
            msgtype: 'm.text',
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(h.notifs.messageNotifs.length, 2);
        for (final n in h.notifs.messageNotifs) {
          expect(n.sound, BriskNotifSound.silent);
        }
        expect(h.sounds.playedNotifSounds, isEmpty);
      },
    );

    test(
      'BackgroundAccountWatcher.isCallEndedNoticeEvent filters call-ended m.notice but allows normal messages',
      () {
        expect(
          BackgroundAccountWatcher.isCallEndedNoticeEvent('m.room.message', {
            'msgtype': 'm.notice',
            'body': 'Call ended',
          }),
          isTrue,
        );
        expect(
          BackgroundAccountWatcher.isCallEndedNoticeEvent('m.room.message', {
            'msgtype': 'm.notice',
            'body': 'Video call ended · 04:12',
          }),
          isTrue,
        );
        expect(
          BackgroundAccountWatcher.isCallEndedNoticeEvent('m.room.message', {
            'msgtype': 'm.notice',
            'body': 'Missed call',
          }),
          isTrue,
        );
        expect(
          BackgroundAccountWatcher.isCallEndedNoticeEvent('m.room.message', {
            'msgtype': 'm.text',
            'body': 'Call ended',
          }),
          isFalse,
        );
        expect(
          BackgroundAccountWatcher.isCallEndedNoticeEvent('m.room.message', {
            'msgtype': 'm.notice',
            'body': 'Deployment finished successfully',
          }),
          isFalse,
        );
      },
    );

    test(
      'control case: real message arriving after call ends still notifies with sound',
      () async {
        final h = await _createHarness();
        await h.app.selectRoom('!call-dm:example.org');
        await Future<void>.delayed(Duration.zero);

        await h.calls.startCall(
          targetRoomId: '!call-dm:example.org',
          targetPeerName: 'Bob',
          video: false,
        );
        await h.calls.hangUp();
        h.app.deselectRoom();
        await Future<void>.delayed(Duration.zero);
        h.notifs.messageNotifs.clear();
        h.sounds.playedNotifSounds.clear();

        // Bob sends a real text message after the call ended.
        h.matrix.emitRooms([
          h.matrix.currentRooms[0].copyWith(
            unreadCount: 1,
            lastMessage: 'Great talking to you!',
            lastTimestampMs: 1735400030000,
          ),
          h.matrix.currentRooms[1],
        ]);
        await Future<void>.delayed(Duration.zero);

        expect(h.notifs.messageNotifs.length, 1);
        expect(h.notifs.messageNotifs.single.body, 'Great talking to you!');
        expect(h.notifs.messageNotifs.single.sound, h.app.notifSound);
        expect(h.sounds.playedNotifSounds, [h.app.notifSound]);
      },
    );
  });
}

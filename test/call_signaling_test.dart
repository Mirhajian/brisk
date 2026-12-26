import 'dart:convert';

import 'package:brisk/services/call_models.dart';
import 'package:brisk/services/call_signaling_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CallSignalingUtils', () {
    test('builds valid m.call.invite payload with offer SDP', () {
      final jsonStr = CallSignalingUtils.buildInviteJson(
        callId: 'c1',
        partyId: 'p1',
        sdpOffer: 'v=0\r\nm=audio 9 RTP/AVP 0\r\nm=video 9 RTP/AVP 96\r\n',
      );
      final map = jsonDecode(jsonStr) as Map<String, dynamic>;
      expect(map['call_id'], 'c1');
      expect(map['party_id'], 'p1');
      expect(map['version'], '1');
      expect(CallSignalingUtils.inviteHasVideo(map), isTrue);
    });

    test('parses incoming call signal JSON cleanly', () {
      final raw = jsonEncode({
        'room_id': '!r:example.com',
        'sender_id': '@alice:example.com',
        'event_type': 'm.call.invite',
        'content': {
          'call_id': 'abc',
          'party_id': 'p2',
          'offer': {'type': 'offer', 'sdp': 'v=0\r\nm=audio 9\r\n'},
        },
      });
      final ev = CallSignalingUtils.parseRawPayload(raw);
      expect(ev, isNotNull);
      expect(ev!.eventType, 'm.call.invite');
      expect(ev.callId, 'abc');
      expect(CallSignalingUtils.inviteHasVideo(ev.content), isFalse);
    });

    test('resolves glare deterministically by call_id', () {
      expect(
        CallSignalingUtils.incomingWinsGlare(localCallId: 'b', incomingCallId: 'a'),
        isTrue,
      );
      expect(
        CallSignalingUtils.incomingWinsGlare(localCallId: 'a', incomingCallId: 'b'),
        isFalse,
      );
    });

    test('classifies network quality from RTT and packet loss', () {
      expect(
        CallSignalingUtils.classifyNetworkQuality(rttMs: 35, lossFraction: 0.0),
        NetworkQuality.excellent,
      );
      expect(
        CallSignalingUtils.classifyNetworkQuality(rttMs: 120, lossFraction: 0.02),
        NetworkQuality.good,
      );
      expect(
        CallSignalingUtils.classifyNetworkQuality(rttMs: 240, lossFraction: 0.05),
        NetworkQuality.fair,
      );
      expect(
        CallSignalingUtils.classifyNetworkQuality(rttMs: 420, lossFraction: 0.12),
        NetworkQuality.poor,
      );
    });

    test('builds ICE servers cleanly from runtime TURN credentials', () {
      const info = TurnServerInfo(
        username: '17000000:user',
        password: 'ephemeral-hmac-password',
        uris: [
          'stun:example.com:3478',
          'turn:example.com:3478?transport=udp',
          'turn:example.com:3478?transport=tcp',
        ],
        ttlSeconds: 86400,
      );
      final servers = info.toIceServers();
      expect(servers.length, 2);
      expect(servers[0]['urls'], ['stun:example.com:3478']);
      expect(servers[1]['username'], '17000000:user');
      expect(servers[1]['credential'], 'ephemeral-hmac-password');
    });

    test('builds valid m.call.select_answer payload for Element VoIP v1', () {
      final raw = CallSignalingUtils.buildSelectAnswerJson(
        callId: 'c1',
        partyId: 'caller-party',
        selectedPartyId: 'element-party',
      );
      final map = jsonDecode(raw) as Map<String, dynamic>;
      expect(map['call_id'], 'c1');
      expect(map['party_id'], 'caller-party');
      expect(map['selected_party_id'], 'element-party');
      expect(map['version'], '1');
    });

    test('includes sdp_stream_metadata when streamId is provided', () {
      final raw = CallSignalingUtils.buildInviteJson(
        callId: 'c1',
        partyId: 'p1',
        sdpOffer: 'v=0\r\nm=audio 9\r\nm=video 9\r\n',
        streamId: 'stream-123',
        audioMuted: false,
        videoMuted: false,
      );
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final meta = map['sdp_stream_metadata'] as Map<String, dynamic>;
      final s = meta['stream-123'] as Map<String, dynamic>;
      expect(s['purpose'], 'm.usermedia');
      expect(s['audio_muted'], isFalse);
      expect(s['video_muted'], isFalse);
    });
  });
}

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
        'room_id': '!r:example.org',
        'sender_id': '@alice:example.org',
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
          'turn:example.org:3478?transport=udp',
          'turn:example.org:3478?transport=tcp',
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

    test('parses optional event_id and origin_server_ts cleanly', () {
      final raw = jsonEncode({
        'room_id': '!r:example.org',
        'sender_id': '@alice:example.org',
        'event_type': 'm.call.invite',
        'event_id': '\$ev-42:example.org',
        'origin_server_ts': 1735400000123,
        'content': {
          'call_id': 'c42',
          'party_id': 'p42',
          'lifetime': 45000,
          'offer': {'type': 'offer', 'sdp': 'v=0\r\nm=audio 9\r\n'},
        },
      });
      final ev = CallSignalingUtils.parseRawPayload(raw);
      expect(ev, isNotNull);
      expect(ev!.eventId, '\$ev-42:example.org');
      expect(ev.originServerTs, 1735400000123);
      expect(ev.lifetimeMs, 45000);
    });

    test('filters stale invites past lifetime + clock-skew allowance', () {
      const baseNow = 1735400100000;
      const freshInvite = CallSignalEvent(
        roomId: '!r:example.org',
        senderId: '@alice:example.org',
        eventType: 'm.call.invite',
        eventId: '\$fresh',
        originServerTs: baseNow - 70000, // 70s < 60s + 15s skew
        content: {'call_id': 'c1', 'lifetime': 60000},
      );
      const staleInvite = CallSignalEvent(
        roomId: '!r:example.org',
        senderId: '@alice:example.org',
        eventType: 'm.call.invite',
        eventId: '\$stale',
        originServerTs: baseNow - 80000, // 80s > 60s + 15s skew
        content: {'call_id': 'c2', 'lifetime': 60000},
      );
      const legacyInvite = CallSignalEvent(
        roomId: '!r:example.org',
        senderId: '@alice:example.org',
        eventType: 'm.call.invite',
        content: {'call_id': 'c3'},
      );
      const futureSkewInvite = CallSignalEvent(
        roomId: '!r:example.org',
        senderId: '@alice:example.org',
        eventType: 'm.call.invite',
        originServerTs: baseNow + 5000,
        content: {'call_id': 'c4'},
      );

      expect(CallSignalingUtils.isInviteStale(freshInvite, nowMs: baseNow), isFalse);
      expect(CallSignalingUtils.isInviteStale(staleInvite, nowMs: baseNow), isTrue);
      expect(CallSignalingUtils.isInviteStale(legacyInvite, nowMs: baseNow), isFalse);
      expect(CallSignalingUtils.isInviteStale(futureSkewInvite, nowMs: baseNow), isFalse);
    });

    test('builds m.call.negotiate and busy m.call.reject payloads', () {
      final neg = jsonDecode(
        CallSignalingUtils.buildNegotiateJson(
          callId: 'c-ice',
          partyId: 'p-1',
          descriptionType: 'offer',
          sdp: 'v=0\r\nm=audio 9\r\n',
        ),
      ) as Map<String, dynamic>;
      expect(neg['call_id'], 'c-ice');
      expect(neg['party_id'], 'p-1');
      expect(neg['version'], '1');
      expect(neg['lifetime'], 60000);
      expect((neg['description'] as Map)['type'], 'offer');

      final reject = jsonDecode(
        CallSignalingUtils.buildRejectJson(
          callId: 'c-busy',
          partyId: 'p-1',
          reason: 'busy',
        ),
      ) as Map<String, dynamic>;
      expect(reject['call_id'], 'c-busy');
      expect(reject['reason'], 'busy');
    });
  });
}

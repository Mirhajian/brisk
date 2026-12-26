import 'dart:convert';
import 'dart:math';

import 'call_models.dart';

/// Pure testable helpers for Matrix legacy 1:1 VoIP (`m.call.*`) signaling
/// and floating mini-window corner/edge snapping math.
class CallSignalingUtils {
  CallSignalingUtils._();

  static final Random _rng = Random.secure();

  static String generateId([String prefix = 'brisk']) {
    final ts = DateTime.now().millisecondsSinceEpoch;
    final rand = _rng.nextInt(1 << 20).toRadixString(16);
    return '$prefix-$ts-$rand';
  }

  static CallSignalEvent? parseRawPayload(String payload) {
    try {
      final decoded = jsonDecode(payload) as Map<String, dynamic>;
      final roomId = decoded['room_id'] as String?;
      final senderId = decoded['sender_id'] as String?;
      final eventType = decoded['event_type'] as String?;
      final content = decoded['content'];
      if (roomId == null || senderId == null || eventType == null || content is! Map<String, dynamic>) {
        return null;
      }
      return CallSignalEvent(
        roomId: roomId,
        senderId: senderId,
        eventType: eventType,
        content: content,
      );
    } catch (_) {
      return null;
    }
  }

  static String buildInviteJson({
    required String callId,
    required String partyId,
    required String sdpOffer,
    String? streamId,
    bool audioMuted = false,
    bool videoMuted = false,
    int lifetimeMs = 60000,
  }) =>
      jsonEncode({
        'call_id': callId,
        'party_id': partyId,
        'version': '1',
        'lifetime': lifetimeMs,
        'offer': {'type': 'offer', 'sdp': sdpOffer},
        if (streamId != null && streamId.isNotEmpty)
          'sdp_stream_metadata': {
            streamId: {
              'purpose': 'm.usermedia',
              'audio_muted': audioMuted,
              'video_muted': videoMuted,
            },
          },
      });

  static String buildAnswerJson({
    required String callId,
    required String partyId,
    required String sdpAnswer,
    String? streamId,
    bool audioMuted = false,
    bool videoMuted = false,
  }) =>
      jsonEncode({
        'call_id': callId,
        'party_id': partyId,
        'version': '1',
        'answer': {'type': 'answer', 'sdp': sdpAnswer},
        if (streamId != null && streamId.isNotEmpty)
          'sdp_stream_metadata': {
            streamId: {
              'purpose': 'm.usermedia',
              'audio_muted': audioMuted,
              'video_muted': videoMuted,
            },
          },
      });

  static String buildStreamMetadataChangedJson({
    required String callId,
    required String partyId,
    required String streamId,
    required String purpose,
    required bool audioMuted,
    required bool videoMuted,
  }) =>
      jsonEncode({
        'call_id': callId,
        'party_id': partyId,
        'version': '1',
        'sdp_stream_metadata': {
          streamId: {
            'purpose': purpose,
            'audio_muted': audioMuted,
            'video_muted': videoMuted,
          },
        },
      });

  /// Required by Matrix VoIP v1 (Element Web / Desktop) after receiving
  /// `m.call.answer` so the callee commits the WebRTC media session.
  static String buildSelectAnswerJson({
    required String callId,
    required String partyId,
    required String selectedPartyId,
  }) =>
      jsonEncode({
        'call_id': callId,
        'party_id': partyId,
        'selected_party_id': selectedPartyId,
        'version': '1',
      });

  static String buildCandidatesJson({
    required String callId,
    required String partyId,
    required List<Map<String, dynamic>> candidates,
  }) =>
      jsonEncode({
        'call_id': callId,
        'party_id': partyId,
        'version': '1',
        'candidates': candidates,
      });

  static String buildHangupJson({
    required String callId,
    required String partyId,
    String reason = 'user_hangup',
  }) =>
      jsonEncode({
        'call_id': callId,
        'party_id': partyId,
        'version': '1',
        'reason': reason,
      });

  static String buildRejectJson({
    required String callId,
    required String partyId,
  }) =>
      jsonEncode({
        'call_id': callId,
        'party_id': partyId,
        'version': '1',
      });

  /// Returns `true` if incoming call glare wins over our outgoing call
  /// per Matrix VoIP spec (lower lexicographical `call_id` wins).
  static bool incomingWinsGlare({
    required String localCallId,
    required String incomingCallId,
  }) =>
      incomingCallId.compareTo(localCallId) < 0;

  static NetworkQuality classifyNetworkQuality({
    required double rttMs,
    required double lossFraction,
  }) {
    if (rttMs < 80 && lossFraction < 0.01) return NetworkQuality.excellent;
    if (rttMs < 160 && lossFraction < 0.03) return NetworkQuality.good;
    if (rttMs < 300 && lossFraction < 0.07) return NetworkQuality.fair;
    return NetworkQuality.poor;
  }

  /// Checks if an invite offer includes a video m-line.
  static bool inviteHasVideo(Map<String, dynamic> content) {
    final offer = content['offer'];
    if (offer is! Map<String, dynamic>) return false;
    final sdp = offer['sdp'] as String? ?? '';
    return sdp.contains('m=video');
  }
}

import 'package:flutter/foundation.dart';

enum CallPhase {
  idle,
  outgoingRinging,
  incomingRinging,
  connecting,
  connected,
  reconnecting,
  ended,
  error,
}

enum NetworkQuality { unknown, excellent, good, fair, poor }

@immutable
class TurnServerInfo {
  const TurnServerInfo({
    required this.username,
    required this.password,
    required this.uris,
    required this.ttlSeconds,
  });

  final String username;
  final String password;
  final List<String> uris;
  final int ttlSeconds;

  List<Map<String, dynamic>> toIceServers({String fallbackStun = 'stun:example.com:3478'}) {
    if (uris.isEmpty) {
      return [
        {'urls': [fallbackStun]},
      ];
    }
    final servers = <Map<String, dynamic>>[];
    final stunUris = uris.where((u) => u.startsWith('stun:')).toList();
    final turnUris = uris.where((u) => u.startsWith('turn:') || u.startsWith('turns:')).toList();
    if (stunUris.isNotEmpty) {
      servers.add({'urls': stunUris});
    }
    if (turnUris.isNotEmpty) {
      servers.add({
        'urls': turnUris,
        'username': username,
        'credential': password,
      });
    }
    if (servers.isEmpty) {
      servers.add({'urls': [fallbackStun]});
    }
    return servers;
  }
}

@immutable
class CallSignalEvent {
  const CallSignalEvent({
    required this.roomId,
    required this.senderId,
    required this.eventType,
    required this.content,
    this.eventId,
    this.originServerTs,
  });

  final String roomId;
  final String senderId;
  final String eventType;
  final Map<String, dynamic> content;
  final String? eventId;
  final int? originServerTs;

  String? get callId => content['call_id'] as String?;
  String? get partyId => content['party_id'] as String?;
  int? get lifetimeMs => (content['lifetime'] as num?)?.toInt();
}

@immutable
class CallAudioDiagnostics {
  const CallAudioDiagnostics({
    this.rxKbps = 0,
    this.txKbps = 0,
    this.packetsLost = 0,
    this.jitterMs = 0,
    this.audioLevel,
    this.concealedSamples,
    this.totalSamplesReceived,
  });

  final double rxKbps;
  final double txKbps;
  final int packetsLost;
  final double jitterMs;
  final double? audioLevel;
  final int? concealedSamples;
  final int? totalSamplesReceived;
}

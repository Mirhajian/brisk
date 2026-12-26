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
  });

  final String roomId;
  final String senderId;
  final String eventType;
  final Map<String, dynamic> content;

  String? get callId => content['call_id'] as String?;
  String? get partyId => content['party_id'] as String?;
}

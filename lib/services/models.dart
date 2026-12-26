import 'package:flutter/foundation.dart';

enum DeliveryStatus { sending, sent, delivered, read, failed }

@immutable
class SessionInfo {
  const SessionInfo({
    required this.userId,
    required this.deviceId,
    required this.homeserverUrl,
    required this.serverName,
    required this.accessToken,
    this.refreshToken,
  });

  final String userId;
  final String deviceId;
  final String homeserverUrl;
  final String serverName;
  final String accessToken;
  final String? refreshToken;

  String get safeLabel => '$userId ($deviceId)';

  Map<String, String> toJsonMap() => {
        'user_id': userId,
        'device_id': deviceId,
        'homeserver_url': homeserverUrl,
        'server_name': serverName,
        'access_token': accessToken,
        'refresh_token': ?refreshToken,
      };

  static SessionInfo? fromJsonMap(Map<String, dynamic> map) {
    final userId = map['user_id'] as String?;
    final deviceId = map['device_id'] as String?;
    final homeserverUrl = map['homeserver_url'] as String?;
    final serverName = map['server_name'] as String?;
    final accessToken = map['access_token'] as String?;
    if (userId == null || deviceId == null || homeserverUrl == null || accessToken == null) {
      return null;
    }
    return SessionInfo(
      userId: userId,
      deviceId: deviceId,
      homeserverUrl: homeserverUrl,
      serverName: serverName ?? Uri.tryParse(homeserverUrl)?.host ?? 'example.com',
      accessToken: accessToken,
      refreshToken: map['refresh_token'] as String?,
    );
  }
}

@immutable
class RoomSummary {
  const RoomSummary({
    required this.id,
    required this.displayName,
    required this.lastMessage,
    required this.unreadCount,
    required this.isDirect,
    required this.isEncrypted,
    required this.isAdminRoom,
    required this.isPinned,
    required this.memberCount,
    this.isInvite = false,
    this.lastTimestampMs,
    this.canonicalAlias,
    this.topic,
    this.pinnedEventIds = const [],
    this.avatarUrl,
  });

  final String id;
  final String displayName;
  final String lastMessage;
  final int unreadCount;
  final bool isDirect;
  final bool isEncrypted;
  final bool isAdminRoom;
  final bool isPinned;
  final bool isInvite;
  final int memberCount;
  final int? lastTimestampMs;
  final String? canonicalAlias;
  final String? topic;
  final List<String> pinnedEventIds;
  final String? avatarUrl;

  String get initials {
    final clean = displayName.trim();
    if (clean.isEmpty) return '?';
    final parts = clean.split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      final a = String.fromCharCode(parts[0].runes.first);
      final b = String.fromCharCode(parts[1].runes.first);
      return '$a$b'.toUpperCase();
    }
    return String.fromCharCodes(clean.runes.take(2)).toUpperCase();
  }
}

@immutable
class ReactionCount {
  const ReactionCount({
    required this.key,
    required this.count,
    required this.reactedByMe,
  });

  final String key;
  final int count;
  final bool reactedByMe;
}

@immutable
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.roomId,
    required this.senderId,
    required this.senderName,
    required this.body,
    required this.timestampMs,
    required this.isOwn,
    this.deliveryStatus = DeliveryStatus.sent,
    this.isNotice = false,
    this.isEdited = false,
    this.replyToEventId,
    this.mediaKind,
    this.mediaFilename,
    this.mediaSourceJson,
    this.forwardedFromSender,
    this.forwardedFromRoom,
    this.reactions = const [],
  });

  final String id;
  final String roomId;
  final String senderId;
  final String senderName;
  final String body;
  final int timestampMs;
  final bool isOwn;
  final DeliveryStatus deliveryStatus;
  final bool isNotice;
  final bool isEdited;
  final String? replyToEventId;
  final String? mediaKind;
  final String? mediaFilename;
  final String? mediaSourceJson;
  final String? forwardedFromSender;
  final String? forwardedFromRoom;
  final List<ReactionCount> reactions;

  bool get isForwarded =>
      forwardedFromSender != null && forwardedFromSender!.trim().isNotEmpty;

  DateTime get timestamp => DateTime.fromMillisecondsSinceEpoch(timestampMs);
}

@immutable
class RoomMember {
  const RoomMember({
    required this.userId,
    required this.displayName,
    required this.powerLevel,
    required this.role,
    this.avatarUrl,
  });

  final String userId;
  final String displayName;
  final int powerLevel;
  final String role;
  final String? avatarUrl;
}

@immutable
class MyProfile {
  const MyProfile({
    required this.userId,
    this.displayName,
    this.avatarUrl,
  });

  final String userId;
  final String? displayName;
  final String? avatarUrl;
}

@immutable
class EncryptionStatus {
  const EncryptionStatus({
    required this.userId,
    required this.deviceId,
    required this.recoveryState,
    required this.backupState,
    required this.isCrossSigningReady,
  });

  final String userId;
  final String deviceId;
  final String recoveryState;
  final String backupState;
  final bool isCrossSigningReady;
}

@immutable
class PendingOutgoing {
  const PendingOutgoing({
    required this.localId,
    required this.roomId,
    required this.body,
    required this.error,
    this.replyToEventId,
  });

  final String localId;
  final String roomId;
  final String body;
  final String error;
  final String? replyToEventId;
}

@immutable
class UserDirectoryEntry {
  const UserDirectoryEntry({
    required this.userId,
    this.displayName,
    this.avatarUrl,
  });

  final String userId;
  final String? displayName;
  final String? avatarUrl;

  String get bestName {
    final name = displayName?.trim();
    if (name != null && name.isNotEmpty) return name;
    return userId.split(':').first.replaceFirst('@', '');
  }
}

@immutable
class UserProfileLookup {
  const UserProfileLookup({
    required this.userId,
    this.displayName,
    this.avatarUrl,
    required this.exists,
  });

  final String userId;
  final String? displayName;
  final String? avatarUrl;
  final bool exists;
}

@immutable
class PresenceUpdateEvent {
  const PresenceUpdateEvent({
    required this.userId,
    required this.state,
    this.lastActiveAgoMs,
    this.statusMsg,
    this.currentlyActive = false,
  });

  final String userId;
  final String state;
  final int? lastActiveAgoMs;
  final String? statusMsg;
  final bool currentlyActive;
}

@immutable
class TypingUpdateEvent {
  const TypingUpdateEvent({
    required this.roomId,
    required this.userIds,
  });

  final String roomId;
  final List<String> userIds;
}

enum ChatFolder { all, unread, dms, groups, admin }

enum AppSidebarSection { chats, calls, settings }

enum ChatColorMode { minimalist, colorful }

enum RightPanelMode { expressions, info }

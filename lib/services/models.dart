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
      serverName: serverName ?? Uri.tryParse(homeserverUrl)?.host ?? 'example.org',
      accessToken: accessToken,
      refreshToken: map['refresh_token'] as String?,
    );
  }
}

enum RoomEncryptionState { encrypted, notEncrypted, unknown }

@immutable
class RoomSummary {
  const RoomSummary({
    required this.id,
    required this.displayName,
    required this.lastMessage,
    required this.unreadCount,
    required this.isDirect,
    required this.isEncrypted,
    RoomEncryptionState? encryptionState,
    required this.isAdminRoom,
    required this.isPinned,
    this.pinOrder,
    required this.memberCount,
    this.isInvite = false,
    this.lastTimestampMs,
    this.canonicalAlias,
    this.topic,
    this.pinnedEventIds = const [],
    this.avatarUrl,
    this.directPeerUserId,
  }) : encryptionState = encryptionState ??
            (isEncrypted
                ? RoomEncryptionState.encrypted
                : RoomEncryptionState.notEncrypted);

  final String id;
  final String displayName;
  final String lastMessage;
  final int unreadCount;
  final bool isDirect;
  final bool isEncrypted;
  final RoomEncryptionState encryptionState;
  final bool isAdminRoom;
  final bool isPinned;
  final double? pinOrder;
  final bool isInvite;
  final int memberCount;
  final int? lastTimestampMs;
  final String? canonicalAlias;
  final String? topic;
  final List<String> pinnedEventIds;
  final String? avatarUrl;
  final String? directPeerUserId;

  RoomSummary copyWith({
    String? id,
    String? displayName,
    String? lastMessage,
    int? unreadCount,
    bool? isDirect,
    bool? isEncrypted,
    RoomEncryptionState? encryptionState,
    bool? isAdminRoom,
    bool? isPinned,
    double? pinOrder,
    bool? isInvite,
    int? memberCount,
    int? lastTimestampMs,
    String? canonicalAlias,
    String? topic,
    List<String>? pinnedEventIds,
    String? avatarUrl,
    String? directPeerUserId,
  }) =>
      RoomSummary(
        id: id ?? this.id,
        displayName: displayName ?? this.displayName,
        lastMessage: lastMessage ?? this.lastMessage,
        unreadCount: unreadCount ?? this.unreadCount,
        isDirect: isDirect ?? this.isDirect,
        isEncrypted: isEncrypted ?? this.isEncrypted,
        encryptionState: encryptionState ?? this.encryptionState,
        isAdminRoom: isAdminRoom ?? this.isAdminRoom,
        isPinned: isPinned ?? this.isPinned,
        pinOrder: pinOrder ?? this.pinOrder,
        isInvite: isInvite ?? this.isInvite,
        memberCount: memberCount ?? this.memberCount,
        lastTimestampMs: lastTimestampMs ?? this.lastTimestampMs,
        canonicalAlias: canonicalAlias ?? this.canonicalAlias,
        topic: topic ?? this.topic,
        pinnedEventIds: pinnedEventIds ?? this.pinnedEventIds,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        directPeerUserId: directPeerUserId ?? this.directPeerUserId,
      );

  /// Canonical color-hash seed shared across chat list, chat header, and profile.
  String get avatarColorSeed => directPeerUserId ?? id;

  static final RegExp _stripNonLetter = RegExp(
    r'[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFE00-\uFE0F\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2300}-\u{23FF}\u{2B00}-\u{2BFF}]',
    unicode: true,
  );
  static final RegExp _rtlLetter = RegExp(r'[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]');
  static final RegExp _wordLetter = RegExp(r'[\p{L}\p{N}]', unicode: true);

  String get initials {
    final cleaned = displayName.replaceAll(_stripNonLetter, ' ').trim();
    if (cleaned.isEmpty) return '?';
    final words = cleaned
        .split(RegExp(r'\s+'))
        .map((w) => w.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), ''))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return '?';
    final firstChar = String.fromCharCode(words.first.runes.first);
    if (_rtlLetter.hasMatch(firstChar)) {
      return firstChar;
    }
    if (words.length >= 2) {
      final secondChar = String.fromCharCode(words[1].runes.first);
      return '$firstChar$secondChar'.toUpperCase();
    }
    final letters = _wordLetter.allMatches(words.first).map((m) => m.group(0)!).take(2).join();
    return letters.isEmpty ? '?' : letters.toUpperCase();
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
    this.backupExistsOnServer = false,
  });

  final String userId;
  final String deviceId;
  final String recoveryState;
  final String backupState;
  final bool isCrossSigningReady;
  final bool backupExistsOnServer;
}

enum PendingSendStatus { sending, pausedTransient, failedPermanent }

@immutable
class PendingOutgoing {
  const PendingOutgoing({
    required this.localId,
    required this.roomId,
    required this.body,
    required this.error,
    this.replyToEventId,
    this.status = PendingSendStatus.sending,
    this.isMedia = false,
  });

  /// SDK `TransactionId` returned by `room.send_queue()`.
  final String localId;
  final String roomId;
  final String body;
  final String error;
  final String? replyToEventId;
  final PendingSendStatus status;
  final bool isMedia;

  String get transactionId => localId;

  PendingOutgoing copyWith({
    String? body,
    String? error,
    String? replyToEventId,
    PendingSendStatus? status,
    bool? isMedia,
  }) =>
      PendingOutgoing(
        localId: localId,
        roomId: roomId,
        body: body ?? this.body,
        error: error ?? this.error,
        replyToEventId: replyToEventId ?? this.replyToEventId,
        status: status ?? this.status,
        isMedia: isMedia ?? this.isMedia,
      );
}

@immutable
class SendQueueEvent {
  const SendQueueEvent({
    required this.kind,
    required this.roomId,
    required this.transactionId,
    this.body,
    this.replyToEventId,
    this.status,
    this.error,
    this.eventId,
    this.progress,
    this.isMedia = false,
    this.isRecoverable,
  });

  final String kind;
  final String roomId;
  final String transactionId;
  final String? body;
  final String? replyToEventId;
  final PendingSendStatus? status;
  final String? error;
  final String? eventId;
  final double? progress;
  final bool isMedia;
  final bool? isRecoverable;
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
class RoomCacheUsage {
  const RoomCacheUsage({
    required this.roomId,
    required this.totalBytes,
    required this.itemCount,
  });

  final String roomId;
  final int totalBytes;
  final int itemCount;
}

@immutable
class CacheUsage {
  const CacheUsage({
    required this.totalBytes,
    required this.messagesBytes,
    required this.imagesBytes,
    required this.videosBytes,
    required this.audioBytes,
    required this.filesBytes,
    required this.avatarsBytes,
    required this.otherMediaBytes,
    required this.maxCacheSizeMb,
    required this.expiryDays,
    this.byRoom = const [],
  });

  static const empty = CacheUsage(
    totalBytes: 0,
    messagesBytes: 0,
    imagesBytes: 0,
    videosBytes: 0,
    audioBytes: 0,
    filesBytes: 0,
    avatarsBytes: 0,
    otherMediaBytes: 0,
    maxCacheSizeMb: 512,
    expiryDays: 30,
  );

  final int totalBytes;
  final int messagesBytes;
  final int imagesBytes;
  final int videosBytes;
  final int audioBytes;
  final int filesBytes;
  final int avatarsBytes;
  final int otherMediaBytes;
  final int maxCacheSizeMb;
  final int expiryDays;
  final List<RoomCacheUsage> byRoom;

  int get mediaBytes =>
      imagesBytes +
      videosBytes +
      audioBytes +
      filesBytes +
      avatarsBytes +
      otherMediaBytes;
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

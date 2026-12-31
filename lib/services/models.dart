import 'package:flutter/foundation.dart';

enum DeliveryStatus { sending, sent, delivered, read, failed }

/// Returns `true` when [id] is not a confirmed Matrix server event ID
/// (e.g. synthetic `local-*` optimistic IDs or SDK SendQueue `TransactionId`s
/// such as `txn-abc-123` / `m1234567890.0`). Confirmed Matrix event IDs
/// always begin with `$`.
bool isPendingMessageId(String id) {
  final trimmed = id.trim();
  return trimmed.isEmpty ||
      trimmed.startsWith('local-') ||
      !trimmed.startsWith(r'$');
}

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
class UnreadDividerState {
  const UnreadDividerState({
    required this.roomId,
    required this.firstUnreadEventId,
    required this.initialUnreadCount,
  });

  final String roomId;
  final String firstUnreadEventId;
  final int initialUnreadCount;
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
    this.canPinMessages = true,
    this.canRedactOthers = false,
    this.ownLastReadEventId,
    this.isMarkedUnread = false,
    this.isArchived = false,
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
  final bool canPinMessages;
  final bool canRedactOthers;
  final String? ownLastReadEventId;
  final bool isMarkedUnread;
  final bool isArchived;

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
    bool? canPinMessages,
    bool? canRedactOthers,
    String? ownLastReadEventId,
    bool? isMarkedUnread,
    bool? isArchived,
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
        canPinMessages: canPinMessages ?? this.canPinMessages,
        canRedactOthers: canRedactOthers ?? this.canRedactOthers,
        ownLastReadEventId: ownLastReadEventId ?? this.ownLastReadEventId,
        isMarkedUnread: isMarkedUnread ?? this.isMarkedUnread,
        isArchived: isArchived ?? this.isArchived,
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
    this.senders = const [],
  });

  final String key;
  final int count;
  final bool reactedByMe;
  final List<String> senders;
}

@immutable
class MessageReadReceipt {
  const MessageReadReceipt({
    required this.userId,
    required this.displayName,
    this.avatarUrl,
    this.timestampMs,
  });

  final String userId;
  final String displayName;
  final String? avatarUrl;
  final int? timestampMs;

  DateTime? get timestamp => timestampMs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(timestampMs!);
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
    this.readReceipts = const [],
    this.callId,
    this.callKind,
    this.callVideo,
    this.callDurationMs,
    this.systemEventKind,
    this.systemTargetEventId,
    this.isLocalEcho = false,
    this.sendError,
    this.mediaWidth,
    this.mediaHeight,
    this.mediaBlurhash,
    this.mediaDurationMs,
    this.isVoiceMessage = false,
    this.voiceWaveform,
    this.formattedBody,
    this.pollJson,
    this.isSilent = false,
    this.locationGeoUri,
    this.contactCardJson,
    this.clientKey,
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
  final List<MessageReadReceipt> readReceipts;
  final String? callId;
  final String? callKind;
  final bool? callVideo;
  final int? callDurationMs;
  final String? systemEventKind;
  final String? systemTargetEventId;
  final bool isLocalEcho;
  final String? sendError;
  final int? mediaWidth;
  final int? mediaHeight;
  final String? mediaBlurhash;
  final int? mediaDurationMs;
  final bool isVoiceMessage;
  final List<int>? voiceWaveform;
  final String? formattedBody;
  final String? pollJson;
  final bool isSilent;
  final String? locationGeoUri;
  final String? contactCardJson;
  final String? clientKey;

  /// Stable UI widget identity preserved across optimistic `local-*` ->
  /// SDK `txnId` -> confirmed server `$eventId` transitions (`BUG-A2-14`).
  String get stableKey => clientKey ?? id;

  ChatMessage copyWith({
    String? id,
    String? roomId,
    String? senderId,
    String? senderName,
    String? body,
    int? timestampMs,
    bool? isOwn,
    DeliveryStatus? deliveryStatus,
    bool? isNotice,
    bool? isEdited,
    String? replyToEventId,
    String? mediaKind,
    String? mediaFilename,
    String? mediaSourceJson,
    String? forwardedFromSender,
    String? forwardedFromRoom,
    List<ReactionCount>? reactions,
    List<MessageReadReceipt>? readReceipts,
    String? callId,
    String? callKind,
    bool? callVideo,
    int? callDurationMs,
    String? systemEventKind,
    String? systemTargetEventId,
    bool? isLocalEcho,
    String? sendError,
    int? mediaWidth,
    int? mediaHeight,
    String? mediaBlurhash,
    int? mediaDurationMs,
    bool? isVoiceMessage,
    List<int>? voiceWaveform,
    String? formattedBody,
    String? pollJson,
    bool? isSilent,
    String? locationGeoUri,
    String? contactCardJson,
    String? clientKey,
  }) =>
      ChatMessage(
        id: id ?? this.id,
        roomId: roomId ?? this.roomId,
        senderId: senderId ?? this.senderId,
        senderName: senderName ?? this.senderName,
        body: body ?? this.body,
        timestampMs: timestampMs ?? this.timestampMs,
        isOwn: isOwn ?? this.isOwn,
        deliveryStatus: deliveryStatus ?? this.deliveryStatus,
        isNotice: isNotice ?? this.isNotice,
        isEdited: isEdited ?? this.isEdited,
        replyToEventId: replyToEventId ?? this.replyToEventId,
        mediaKind: mediaKind ?? this.mediaKind,
        mediaFilename: mediaFilename ?? this.mediaFilename,
        mediaSourceJson: mediaSourceJson ?? this.mediaSourceJson,
        forwardedFromSender: forwardedFromSender ?? this.forwardedFromSender,
        forwardedFromRoom: forwardedFromRoom ?? this.forwardedFromRoom,
        reactions: reactions ?? this.reactions,
        readReceipts: readReceipts ?? this.readReceipts,
        callId: callId ?? this.callId,
        callKind: callKind ?? this.callKind,
        callVideo: callVideo ?? this.callVideo,
        callDurationMs: callDurationMs ?? this.callDurationMs,
        systemEventKind: systemEventKind ?? this.systemEventKind,
        systemTargetEventId: systemTargetEventId ?? this.systemTargetEventId,
        isLocalEcho: isLocalEcho ?? this.isLocalEcho,
        sendError: sendError ?? this.sendError,
        mediaWidth: mediaWidth ?? this.mediaWidth,
        mediaHeight: mediaHeight ?? this.mediaHeight,
        mediaBlurhash: mediaBlurhash ?? this.mediaBlurhash,
        mediaDurationMs: mediaDurationMs ?? this.mediaDurationMs,
        isVoiceMessage: isVoiceMessage ?? this.isVoiceMessage,
        voiceWaveform: voiceWaveform ?? this.voiceWaveform,
        formattedBody: formattedBody ?? this.formattedBody,
        pollJson: pollJson ?? this.pollJson,
        isSilent: isSilent ?? this.isSilent,
        locationGeoUri: locationGeoUri ?? this.locationGeoUri,
        contactCardJson: contactCardJson ?? this.contactCardJson,
        clientKey: clientKey ?? this.clientKey,
      );

  /// `true` while this message is an unconfirmed local echo (synthetic
  /// `local-*` ID or SDK SendQueue `TransactionId` without a `$eventId`).
  bool get isPendingLocal => isLocalEcho || isPendingMessageId(id);

  /// `true` only once the homeserver has assigned a real `$eventId`.
  bool get hasServerEventId => !isPendingLocal;

  bool get isForwarded =>
      forwardedFromSender != null && forwardedFromSender!.trim().isNotEmpty;

  bool get isCall => callKind != null && callKind!.isNotEmpty;

  bool get isPinSystemEvent =>
      systemEventKind != null && systemEventKind!.startsWith('pinned_');

  bool get isLifecycleNotice => switch (systemEventKind) {
        'member_joined' ||
        'member_left' ||
        'room_renamed' ||
        'room_avatar_changed' ||
        'room_encryption_enabled' =>
          true,
        _ => false,
      };

  bool get isLocation =>
      locationGeoUri != null && locationGeoUri!.trim().isNotEmpty;

  bool get isContactCard =>
      contactCardJson != null && contactCardJson!.trim().isNotEmpty;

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

@immutable
class SasEmoji {
  const SasEmoji({
    required this.symbol,
    required this.description,
  });

  final String symbol;
  final String description;
}

@immutable
class SasVerificationState {
  const SasVerificationState({
    required this.flowId,
    required this.otherUserId,
    this.otherDeviceId,
    required this.phase,
    this.emojis = const [],
    this.cancelReason,
    this.isIncoming = false,
  });

  final String flowId;
  final String otherUserId;
  final String? otherDeviceId;

  /// One of `"requested"`, `"ready"`, `"started"`, `"emojis"`, `"confirmed"`,
  /// `"done"`, or `"cancelled"`.
  final String phase;
  final List<SasEmoji> emojis;
  final String? cancelReason;
  final bool isIncoming;

  bool get isDone => phase == 'done';
  bool get isCancelled => phase == 'cancelled';
  bool get hasEmojis => emojis.isNotEmpty;
  bool get canAccept => isIncoming && phase == 'requested';
  bool get canConfirm => phase == 'emojis' && emojis.isNotEmpty;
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

@immutable
class RoomDraft {
  const RoomDraft({
    this.text = '',
    this.replyToEventId,
    this.replyToSender,
    this.replyToBody,
  });

  final String text;
  final String? replyToEventId;
  final String? replyToSender;
  final String? replyToBody;

  bool get hasReplyTarget =>
      replyToEventId != null && replyToEventId!.isNotEmpty;

  bool get isEmpty => text.isEmpty && !hasReplyTarget;

  RoomDraft copyWith({
    String? text,
    String? replyToEventId,
    String? replyToSender,
    String? replyToBody,
    bool clearReplyTarget = false,
  }) =>
      RoomDraft(
        text: text ?? this.text,
        replyToEventId:
            clearReplyTarget ? null : (replyToEventId ?? this.replyToEventId),
        replyToSender:
            clearReplyTarget ? null : (replyToSender ?? this.replyToSender),
        replyToBody:
            clearReplyTarget ? null : (replyToBody ?? this.replyToBody),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'text': text,
        if (hasReplyTarget) ...<String, dynamic>{
          'replyToEventId': replyToEventId,
          if (replyToSender != null) 'replyToSender': replyToSender,
          if (replyToBody != null) 'replyToBody': replyToBody,
        },
      };

  static RoomDraft? fromJson(Object? raw) {
    if (raw is String) {
      return raw.isEmpty ? null : RoomDraft(text: raw);
    }
    if (raw is! Map) return null;
    final text = raw['text'] is String ? raw['text'] as String : '';
    final replyId = raw['replyToEventId'] is String
        ? raw['replyToEventId'] as String
        : null;
    final replySender = raw['replyToSender'] is String
        ? raw['replyToSender'] as String
        : null;
    final replyBody =
        raw['replyToBody'] is String ? raw['replyToBody'] as String : null;
    final draft = RoomDraft(
      text: text,
      replyToEventId: (replyId != null && replyId.isNotEmpty) ? replyId : null,
      replyToSender: replySender,
      replyToBody: replyBody,
    );
    return draft.isEmpty ? null : draft;
  }

  @override
  bool operator ==(Object other) =>
      other is RoomDraft &&
      other.text == text &&
      other.replyToEventId == replyToEventId &&
      other.replyToSender == replyToSender &&
      other.replyToBody == replyToBody;

  @override
  int get hashCode =>
      Object.hash(text, replyToEventId, replyToSender, replyToBody);
}

@immutable
class RoomPermissions {
  const RoomPermissions({
    this.ownPowerLevel = 0,
    this.canChangeName = false,
    this.canChangeTopic = false,
    this.canChangeAvatar = false,
    this.canInvite = false,
    this.canKick = false,
    this.canBan = false,
    this.canChangePowerLevels = false,
    this.canRedactOthers = false,
    this.canPin = false,
  });

  static const none = RoomPermissions();

  final int ownPowerLevel;
  final bool canChangeName;
  final bool canChangeTopic;
  final bool canChangeAvatar;
  final bool canInvite;
  final bool canKick;
  final bool canBan;
  final bool canChangePowerLevels;
  final bool canRedactOthers;
  final bool canPin;
}

@immutable
class GlobalSearchHit {
  const GlobalSearchHit({
    required this.roomId,
    required this.eventId,
    required this.senderId,
    required this.senderName,
    required this.body,
    required this.snippet,
    required this.timestampMs,
  });

  final String roomId;
  final String eventId;
  final String senderId;
  final String senderName;
  final String body;
  final String snippet;
  final int timestampMs;

  DateTime get timestamp => DateTime.fromMillisecondsSinceEpoch(timestampMs);
}

enum ChatFolder { all, unread, dms, groups, admin, archived }

enum AppSidebarSection { chats, calls, settings }

enum ChatColorMode { minimalist, colorful }

enum RightPanelMode { expressions, info }

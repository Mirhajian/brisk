import 'dart:async';
import 'dart:typed_data';
import 'call_models.dart';
import 'group_call_layout.dart';
import 'models.dart';

enum SyncConnectionState { disconnected, connecting, syncing, error }

/// Clean boundary between the Flutter UI and the Matrix SDK backend
/// (`matrix-rust-sdk` via `flutter_rust_bridge`).
abstract class MatrixService {
  Stream<SyncConnectionState> get syncStateStream;
  String? get lastSyncError => null;
  Stream<List<RoomSummary>> get roomsStream;
  Stream<List<ChatMessage>> roomMessagesStream(String roomId);

  /// Updates (or clears, when `null`) the currently active room watched by
  /// background sync refreshes (BUG-A2-24).
  void setActiveRoom(String? roomId) {}

  /// Clears the currently active room so background sync stops polling it.
  void clearActiveRoom() => setActiveRoom(null);

  Stream<CallSignalEvent> get callSignalStream => const Stream.empty();
  Stream<TypingUpdateEvent> get typingStream => const Stream.empty();
  Stream<PresenceUpdateEvent> get presenceStream => const Stream.empty();
  Stream<SendQueueEvent> get sendQueueStream => const Stream.empty();

  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  });

  Future<SessionInfo> registerAccount({
    required String homeserverUrl,
    required String username,
    required String password,
    String? registrationToken,
    required String storePath,
    required String storePassphrase,
  });

  Future<void> restoreSession({
    required SessionInfo session,
    required String storePath,
    required String storePassphrase,
  });

  /// Changes the currently signed-in account's Matrix password via UIAA.
  ///
  /// When [logoutDevices] is `false`, other sessions remain signed in.
  /// When `true`, other devices are signed out while the current device stays
  /// active with its local E2EE store and key backup intact.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
    required bool logoutDevices,
  }) async {
    throw UnsupportedError('Password change is not supported by this backend');
  }

  Future<void> startSync();
  Future<void> stopSync();

  Future<List<RoomSummary>> loadRooms();
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80});
  Future<ChatMessage?> fetchRoomEvent(String roomId, String eventId) async =>
      null;
  bool get useSdkTimeline => true;
  Future<void> setUseSdkTimeline(bool enabled) async {}
  Future<bool> getUseSdkTimeline() async => useSdkTimeline;
  Future<bool> paginateSdkTimelineBackwards(String roomId, {int limit = 80}) async => false;
  Future<String> sendTextMessage({required String roomId, required String body});
  Future<String> sendReplyMessage({
    required String roomId,
    required String replyToEventId,
    required String body,
  });
  Future<String> editMessage({
    required String roomId,
    required String eventId,
    required String newBody,
  });
  Future<void> deleteMessage({required String roomId, required String eventId});
  Future<void> sendReaction({
    required String roomId,
    required String eventId,
    required String emoji,
  });
  Future<void> pinMessage({required String roomId, required String eventId});
  Future<void> unpinMessage({required String roomId, required String eventId});
  Future<void> setRoomPinned({
    required String roomId,
    required bool pinned,
    double? order,
  }) async {}
  Future<void> setRoomMarkedUnread({
    required String roomId,
    required bool unread,
  }) async {}
  Future<void> setRoomArchived({
    required String roomId,
    required bool archived,
  }) async {}
  Future<List<String>> getIgnoredUsers() async => const [];
  Future<void> ignoreUser(String userId) async {}
  Future<void> unignoreUser(String userId) async {}
  Future<void> sendTyping({required String roomId, required bool typing});
  Future<void> markRead({required String roomId, required String eventId});
  Future<void> markReadUpTo({required String roomId, required String eventId}) =>
      markRead(roomId: roomId, eventId: eventId);
  Future<String> sendFileAttachment({
    required String roomId,
    required String filePath,
    required String filename,
    required String mimeType,
    String? caption,
  });

  /// Sends a media or voice attachment with optional dimensions, BlurHash,
  /// duration, and MSC3245/MSC1767 voice waveform metadata.
  Future<String> sendMediaAttachment({
    required String roomId,
    required String filePath,
    required String filename,
    required String mimeType,
    String? caption,
    int? width,
    int? height,
    String? blurhash,
    int? durationMs,
    bool isVoice = false,
    List<int>? waveform,
  }) =>
      sendFileAttachment(
        roomId: roomId,
        filePath: filePath,
        filename: filename,
        mimeType: mimeType,
        caption: caption,
      );

  /// Sends a rich HTML formatted Matrix message (`org.matrix.custom.html`)
  /// with automatic `m.mentions` and optional reply relation.
  Future<String> sendFormattedMessage({
    required String roomId,
    required String body,
    required String formattedBody,
    String? replyToEventId,
  }) =>
      replyToEventId != null && replyToEventId.isNotEmpty
          ? sendReplyMessage(
              roomId: roomId,
              replyToEventId: replyToEventId,
              body: body,
            )
          : sendTextMessage(roomId: roomId, body: body);

  /// Sends a silent Matrix text message (`im.brisk.silent: true`) via SendQueue.
  Future<String> sendSilentTextMessage({
    required String roomId,
    required String body,
    String? replyToEventId,
  }) =>
      replyToEventId != null && replyToEventId.isNotEmpty
          ? sendReplyMessage(
              roomId: roomId,
              replyToEventId: replyToEventId,
              body: body,
            )
          : sendTextMessage(roomId: roomId, body: body);

  /// Sends a standard Matrix `m.location` (`geo:lat,lon`) message via SendQueue.
  Future<String> sendLocationMessage({
    required String roomId,
    required double latitude,
    required double longitude,
    required String label,
  }) =>
      sendTextMessage(roomId: roomId, body: label);

  /// Sends a Matrix contact card (`im.brisk.contact`) with plain fallback.
  Future<String> sendContactCard({
    required String roomId,
    required String contactUserId,
    required String displayName,
  }) =>
      sendTextMessage(
        roomId: roomId,
        body: 'Contact: $displayName ($contactUserId)',
      );

  /// Uploads and sends a standard Matrix `m.sticker` event via SendQueue.
  Future<String> sendStickerAttachment({
    required String roomId,
    required String filePath,
    required String body,
    required String mimeType,
    int? width,
    int? height,
  }) =>
      sendFileAttachment(
        roomId: roomId,
        filePath: filePath,
        filename: body,
        mimeType: mimeType,
      );

  /// Sets the Matrix push-rule notification mode for [roomId]
  /// (`"all"`, `"mentions_only"`, or `"muted"`).
  Future<void> setRoomNotificationMode({
    required String roomId,
    required String mode,
  }) async {}

  /// Sends an MSC3381 poll start event via the room's SendQueue.
  Future<String> sendPollStart({
    required String roomId,
    required String question,
    required List<String> options,
    bool disclosed = true,
  }) async =>
      sendTextMessage(roomId: roomId, body: question);

  /// Sends an MSC3381 poll vote response via the room's SendQueue.
  Future<String> sendPollResponse({
    required String roomId,
    required String pollStartEventId,
    required List<String> optionIds,
  }) async =>
      '';

  /// Ends an MSC3381 poll via the room's SendQueue.
  Future<String> sendPollEnd({
    required String roomId,
    required String pollStartEventId,
    required String fallbackText,
  }) async =>
      '';
  Future<Uint8List> downloadMediaBytes(
    String mediaSourceJson, {
    String? roomId,
    String? mediaKind,
  });
  Future<Uint8List?> downloadAvatarBytes(
    String mxcUrl, {
    String? roomId,
  }) async =>
      null;
  Future<MyProfile?> getMyProfile() async => null;
  Future<void> setMyDisplayName(String displayName) async {}
  Future<String?> setMyAvatar({required String filePath, required String mimeType}) async => null;
  Future<void> removeMyAvatar() async {}

  Future<String> createDm(String userId);
  Future<String?> getSavedMessagesRoomId() async => null;
  Future<String> ensureSavedMessagesRoom() async =>
      throw UnsupportedError('Cloud Saved Messages not implemented by this backend');
  Future<Map<String, List<String>>> loadSavedMessageTags(String roomId) async =>
      const {};
  Future<List<String>> setSavedMessageTags({
    required String roomId,
    required String targetEventId,
    required List<String> tags,
  }) async =>
      tags;
  Future<String> createGroup({
    required String name,
    String? topic,
    bool encrypted = true,
    List<String> inviteUsers = const [],
  });
  Future<String> joinRoom(String roomIdOrAlias);
  Future<void> acceptInvite(String roomId);
  Future<void> declineInvite(String roomId);

  Future<bool> activateAccount(String userId) async => false;
  Future<List<UserDirectoryEntry>> searchUsers(String query, {int limit = 12}) async => const [];
  Future<UserProfileLookup> getUserProfile(String userId) async =>
      UserProfileLookup(userId: userId, exists: false);
  Future<PresenceUpdateEvent?> getUserPresence(String userId) async => null;
  Future<void> setMyPresence({required String state, String? statusMsg}) async {}
  Future<String> forwardMessage({
    required String targetRoomId,
    required String body,
    required String sourceSender,
    String? sourceRoom,
    String? mediaKind,
    String? mediaFilename,
    String? mediaSourceJson,
  }) =>
      sendTextMessage(roomId: targetRoomId, body: body);

  Future<List<PendingOutgoing>> listPendingSends(String roomId) async => const [];
  Future<void> retryPendingSend({
    required String roomId,
    required String transactionId,
  }) async {}
  Future<bool> cancelPendingSend({
    required String roomId,
    required String transactionId,
  }) async =>
      false;
  Future<int> countPendingSends() async => 0;

  Future<List<RoomMember>> loadRoomMembers(String roomId);

  Future<void> setRoomName({
    required String roomId,
    required String name,
  }) async {}
  Future<void> setRoomTopic({
    required String roomId,
    required String topic,
  }) async {}
  Future<void> setRoomAvatar({
    required String roomId,
    required Uint8List bytes,
    required String mimeType,
  }) async {}
  Future<void> inviteUserToRoom({
    required String roomId,
    required String userId,
  }) async {}
  Future<void> kickUserFromRoom({
    required String roomId,
    required String userId,
    String? reason,
  }) async {}
  Future<void> banUserFromRoom({
    required String roomId,
    required String userId,
    String? reason,
  }) async {}
  Future<void> setMemberPowerLevel({
    required String roomId,
    required String userId,
    required int powerLevel,
  }) async {}
  Future<String> getRoomInviteLink(String roomId) async =>
      'https://matrix.to/#/$roomId';
  Future<RoomPermissions> getRoomPermissions(String roomId) async =>
      RoomPermissions.none;
  Future<EncryptionStatus> getEncryptionStatus();
  Future<String> enableKeyBackup({String? passphrase}) async => '';
  Future<String> resetRecoveryKey() async => '';
  Future<bool> restoreKeyBackup(String recoveryKey) async => false;
  Future<void> exportRoomKeys({
    required String path,
    required String passphrase,
  }) async {}
  Future<int> importRoomKeys({
    required String path,
    required String passphrase,
  }) async =>
      0;
  Future<void> downloadRoomKeys(String roomId) async {}

  /// Starts an interactive Matrix SAS emoji verification with [userId] (and
  /// optionally a specific [deviceId]).
  Future<SasVerificationState> startSasVerification({
    required String userId,
    String? deviceId,
  }) async =>
      throw UnsupportedError('SAS verification not implemented by this backend');

  /// Fetches the current state (including 7 emojis once keys are exchanged) of
  /// an interactive SAS verification flow.
  Future<SasVerificationState?> getSasVerificationState({
    required String userId,
    required String flowId,
  }) async =>
      null;

  /// Accepts an incoming verification request and starts SAS key exchange.
  Future<SasVerificationState> acceptSasVerification({
    required String userId,
    required String flowId,
  }) async =>
      throw UnsupportedError('SAS verification not implemented by this backend');

  /// Confirms that the displayed 7 SAS emojis match on both devices.
  Future<SasVerificationState> confirmSasVerification({
    required String userId,
    required String flowId,
  }) async =>
      throw UnsupportedError('SAS verification not implemented by this backend');

  /// Cancels an active SAS verification (or reports an emoji mismatch when
  /// [mismatch] is `true`).
  Future<void> cancelSasVerification({
    required String userId,
    required String flowId,
    bool mismatch = false,
  }) async {}

  /// Lists pending incoming/active verification requests so a receiving device
  /// can inspect and accept them.
  Future<List<SasVerificationState>> listPendingVerifications() async =>
      const [];

  Future<TurnServerInfo> fetchTurnServer();
  Future<void> sendCallEvent({
    required String roomId,
    required String eventType,
    required String contentJson,
  });
  Future<MatrixRtcDiscovery> checkMatrixRtcSupport() async => const MatrixRtcDiscovery(
        supported: false,
        source: 'none',
        detail: 'MatrixRTC discovery not implemented by this backend.',
      );

  Future<void> logout();
  Future<void> closeAccountClient(String userId) async {}

  /// Persists the active account's serialized per-room drafts inside the
  /// backend's encrypted store. Returns `true` when persisted by the backend,
  /// or `false` if this backend does not implement encrypted draft storage.
  Future<bool> saveDraftsJson(String draftsJson) async => false;

  /// Loads the active account's encrypted per-room drafts JSON from the
  /// backend's encrypted store.
  Future<String?> loadDraftsJson() async => null;

  /// Indexes confirmed messages into the account's encrypted-at-rest FTS5
  /// global search index.
  Future<void> indexMessagesForSearch({
    required String roomId,
    required List<ChatMessage> messages,
  }) async {}

  /// Searches indexed messages across all rooms (or scoped to [roomId]) using
  /// the in-memory SQLite FTS5 index.
  Future<List<GlobalSearchHit>> searchGlobalMessages(
    String query, {
    String? roomId,
    int limit = 50,
  }) async =>
      const [];

  /// Clears the active account's in-memory and encrypted-at-rest FTS5 global
  /// search index.
  Future<void> clearGlobalSearchIndex() async {}
  Future<CacheUsage> getCacheUsage() async => CacheUsage.empty;
  Future<CacheUsage> setCachePolicy({
    required int maxCacheSizeMb,
    required int expiryDays,
  }) async =>
      CacheUsage(
        totalBytes: 0,
        messagesBytes: 0,
        imagesBytes: 0,
        videosBytes: 0,
        audioBytes: 0,
        filesBytes: 0,
        avatarsBytes: 0,
        otherMediaBytes: 0,
        maxCacheSizeMb: maxCacheSizeMb,
        expiryDays: expiryDays,
      );
  Future<CacheUsage> clearCache({
    bool clearMedia = true,
    bool clearMessages = false,
    String? roomId,
  }) async =>
      CacheUsage.empty;
  Future<void> dispose();
}

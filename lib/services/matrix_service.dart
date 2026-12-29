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
  Future<void> sendTyping({required String roomId, required bool typing});
  Future<void> markRead({required String roomId, required String eventId});
  Future<String> sendFileAttachment({
    required String roomId,
    required String filePath,
    required String filename,
    required String mimeType,
  });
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

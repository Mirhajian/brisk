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

  Future<void> startSync();
  Future<void> stopSync();

  Future<List<RoomSummary>> loadRooms();
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80});
  Future<void> sendTextMessage({required String roomId, required String body});
  Future<void> sendReplyMessage({
    required String roomId,
    required String replyToEventId,
    required String body,
  });
  Future<void> editMessage({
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
  Future<void> sendTyping({required String roomId, required bool typing});
  Future<void> markRead({required String roomId, required String eventId});
  Future<void> sendFileAttachment({
    required String roomId,
    required String filePath,
    required String filename,
    required String mimeType,
  });
  Future<Uint8List> downloadMediaBytes(String mediaSourceJson);
  Future<Uint8List?> downloadAvatarBytes(String mxcUrl) async => null;
  Future<MyProfile?> getMyProfile() async => null;
  Future<void> setMyDisplayName(String displayName) async {}
  Future<String?> setMyAvatar({required String filePath, required String mimeType}) async => null;
  Future<void> removeMyAvatar() async {}

  Future<String> createDm(String userId);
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
  Future<void> forwardMessage({
    required String targetRoomId,
    required String body,
    required String sourceSender,
    String? sourceRoom,
    String? mediaKind,
    String? mediaFilename,
    String? mediaSourceJson,
  }) =>
      sendTextMessage(roomId: targetRoomId, body: body);

  Future<List<RoomMember>> loadRoomMembers(String roomId);
  Future<EncryptionStatus> getEncryptionStatus();
  Future<String> enableKeyBackup({String? passphrase}) async => '';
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
  Future<void> dispose();
}

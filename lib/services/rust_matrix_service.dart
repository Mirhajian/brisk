import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../src/rust/api/matrix_api.dart' as rust_api;
import 'call_models.dart';
import 'call_signaling_utils.dart';
import 'group_call_layout.dart';
import 'matrix_service.dart';
import 'models.dart';

class RustMatrixService implements MatrixService {
  RustMatrixService({
    Future<List<ChatMessage>> Function(String roomId, int limit)?
        loadMessagesOverride,
    Future<bool> Function(String roomId, int limit)? paginateBackwardsOverride,
    Stream<String> Function()? startSyncStreamOverride,
    Future<List<RoomSummary>> Function()? loadRoomsOverride,
    Future<bool> Function(String userId)? activateAccountOverride,
    Future<void> Function()? logoutOverride,
    Future<CacheUsage> Function({
      bool clearMedia,
      bool clearMessages,
      String? roomId,
    })? clearCacheOverride,
  })  : _loadMessagesOverride = loadMessagesOverride,
        _paginateBackwardsOverride = paginateBackwardsOverride,
        _startSyncStreamOverride = startSyncStreamOverride,
        _loadRoomsOverride = loadRoomsOverride,
        _activateAccountOverride = activateAccountOverride,
        _logoutOverride = logoutOverride,
        _clearCacheOverride = clearCacheOverride;

  static const int defaultRoomWindowLimit = 120;

  final Future<List<ChatMessage>> Function(String roomId, int limit)?
      _loadMessagesOverride;
  final Future<bool> Function(String roomId, int limit)?
      _paginateBackwardsOverride;
  final Stream<String> Function()? _startSyncStreamOverride;
  final Future<List<RoomSummary>> Function()? _loadRoomsOverride;
  final Future<bool> Function(String userId)? _activateAccountOverride;
  final Future<void> Function()? _logoutOverride;
  final Future<CacheUsage> Function({
    bool clearMedia,
    bool clearMessages,
    String? roomId,
  })? _clearCacheOverride;

  final _syncStateCtrl = StreamController<SyncConnectionState>.broadcast();
  final _roomsCtrl = StreamController<List<RoomSummary>>.broadcast();
  final _callCtrl = StreamController<CallSignalEvent>.broadcast();
  final _typingCtrl = StreamController<TypingUpdateEvent>.broadcast();
  final _presenceCtrl = StreamController<PresenceUpdateEvent>.broadcast();
  final _sendQueueCtrl = StreamController<SendQueueEvent>.broadcast();
  final Map<String, StreamController<List<ChatMessage>>> _msgCtrls = {};
  final Map<String, int> _loadedLimitByRoom = {};

  int loadedLimitForRoom(String roomId) => math.max(
        defaultRoomWindowLimit,
        _loadedLimitByRoom[roomId] ?? defaultRoomWindowLimit,
      );

  void _recordLoadedLimit(String roomId, int limit) {
    final prev = _loadedLimitByRoom[roomId] ?? defaultRoomWindowLimit;
    if (limit > prev) {
      _loadedLimitByRoom[roomId] = limit;
    }
  }

  StreamSubscription<String>? _rustSyncSub;
  String? _activeRoomId;
  String? _lastSyncError;
  int _syncGen = 0;
  bool _useSdkTimeline = true;

  static const Set<String> _knownSyncErrorCodes = {
    'offline',
    'timeout',
    'dns',
    'tls',
    'auth',
    'server',
    'connection',
  };

  static final RegExp _urlPattern = RegExp(r'https?://[^\s)\]"' "'" r',]+');

  /// Sanitizes any sync error string into a clean error code (`offline`,
  /// `timeout`, `dns`, `tls`, `auth`, `server`, `connection`), stripping URLs,
  /// hostnames, tokens, and internal stack traces.
  static String sanitizeSyncErrorCode(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return 'connection';
    final lower = trimmed.toLowerCase();
    if (_knownSyncErrorCodes.contains(lower)) return lower;
    final stripped = lower.replaceAll(_urlPattern, ' ');
    if (stripped.contains('m_unknown_token') ||
        stripped.contains('unauthorized') ||
        stripped.contains('invalid token') ||
        stripped.contains('access token') ||
        stripped.contains('401') ||
        stripped.contains('403') ||
        stripped.contains('forbidden')) {
      return 'auth';
    }
    if (stripped.contains('tls') ||
        stripped.contains('ssl') ||
        stripped.contains('certificate') ||
        stripped.contains('cert') ||
        stripped.contains('handshake') ||
        stripped.contains('rustls')) {
      return 'tls';
    }
    if (stripped.contains('timed out') ||
        stripped.contains('timeout') ||
        stripped.contains('deadline')) {
      return 'timeout';
    }
    if (stripped.contains('dns') ||
        stripped.contains('failed to lookup') ||
        stripped.contains('resolve') ||
        stripped.contains('nodename') ||
        stripped.contains('no such host')) {
      return 'dns';
    }
    if (stripped.contains('500') ||
        stripped.contains('502') ||
        stripped.contains('503') ||
        stripped.contains('504') ||
        stripped.contains('bad gateway') ||
        stripped.contains('service unavailable') ||
        stripped.contains('internal server error')) {
      return 'server';
    }
    if (stripped.contains('network is unreachable') ||
        stripped.contains('host is unreachable') ||
        stripped.contains('not connected') ||
        stripped.contains('connection abort') ||
        stripped.contains('connection reset') ||
        stripped.contains('broken pipe') ||
        stripped.contains('no route to host') ||
        stripped.contains('offline')) {
      return 'offline';
    }
    return 'connection';
  }

  @override
  bool get useSdkTimeline => _useSdkTimeline;

  @override
  Future<void> setUseSdkTimeline(bool enabled) async {
    _useSdkTimeline = enabled;
    await rust_api.setUseSdkTimeline(enabled: enabled);
  }

  @override
  Future<bool> getUseSdkTimeline() async {
    final enabled = await rust_api.getUseSdkTimeline();
    _useSdkTimeline = enabled;
    return enabled;
  }

  @override
  Future<bool> paginateSdkTimelineBackwards(String roomId, {int limit = 80}) async {
    if (!_useSdkTimeline) return false;
    final batch = limit < 1 ? 1 : limit;
    _recordLoadedLimit(roomId, loadedLimitForRoom(roomId) + batch);
    if (_paginateBackwardsOverride != null) {
      return _paginateBackwardsOverride(roomId, batch);
    }
    return rust_api.paginateSdkTimelineBackwards(roomId: roomId, limit: batch);
  }

  @override
  Stream<SyncConnectionState> get syncStateStream => _syncStateCtrl.stream;

  @override
  String? get lastSyncError => _lastSyncError;

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Stream<CallSignalEvent> get callSignalStream => _callCtrl.stream;

  @override
  Stream<TypingUpdateEvent> get typingStream => _typingCtrl.stream;

  @override
  Stream<PresenceUpdateEvent> get presenceStream => _presenceCtrl.stream;

  @override
  Stream<SendQueueEvent> get sendQueueStream => _sendQueueCtrl.stream;

  PendingSendStatus _parsePendingStatus(String? raw) {
    switch (raw) {
      case 'failed_permanent':
        return PendingSendStatus.failedPermanent;
      case 'paused_transient':
        return PendingSendStatus.pausedTransient;
      default:
        return PendingSendStatus.sending;
    }
  }

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) {
    _activeRoomId = roomId;
    return (_msgCtrls[roomId] ??= StreamController<List<ChatMessage>>.broadcast()).stream;
  }

  @override
  void setActiveRoom(String? roomId) {
    final trimmed = roomId?.trim();
    _activeRoomId = (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  @override
  void clearActiveRoom() => setActiveRoom(null);

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async {
    final dto = await rust_api.loginPassword(
      homeserverUrl: homeserverUrl,
      username: username,
      password: password,
      storePath: storePath,
      storePassphrase: storePassphrase,
    );
    return SessionInfo(
      userId: dto.userId,
      deviceId: dto.deviceId,
      homeserverUrl: dto.homeserverUrl,
      serverName: dto.serverName,
      accessToken: dto.accessToken,
      refreshToken: dto.refreshToken,
    );
  }

  @override
  Future<SessionInfo> registerAccount({
    required String homeserverUrl,
    required String username,
    required String password,
    String? registrationToken,
    required String storePath,
    required String storePassphrase,
  }) async {
    final dto = await rust_api.registerAccount(
      homeserverUrl: homeserverUrl,
      username: username,
      password: password,
      registrationToken: registrationToken,
      storePath: storePath,
      storePassphrase: storePassphrase,
    );
    return SessionInfo(
      userId: dto.userId,
      deviceId: dto.deviceId,
      homeserverUrl: dto.homeserverUrl,
      serverName: dto.serverName,
      accessToken: dto.accessToken,
      refreshToken: dto.refreshToken,
    );
  }

  @override
  Future<void> restoreSession({
    required SessionInfo session,
    required String storePath,
    required String storePassphrase,
  }) async {
    await rust_api.restoreSession(
      session: rust_api.SessionDto(
        userId: session.userId,
        deviceId: session.deviceId,
        homeserverUrl: session.homeserverUrl,
        serverName: session.serverName,
        accessToken: session.accessToken,
        refreshToken: session.refreshToken,
      ),
      storePath: storePath,
      storePassphrase: storePassphrase,
    );
  }

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
    required bool logoutDevices,
  }) =>
      rust_api.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
        logoutDevices: logoutDevices,
      );

  @override
  Future<void> startSync() async {
    final gen = ++_syncGen;
    await _rustSyncSub?.cancel();
    _syncStateCtrl.add(SyncConnectionState.connecting);

    final syncStream = _startSyncStreamOverride != null
        ? _startSyncStreamOverride()
        : rust_api.startSync();
    _rustSyncSub = syncStream.listen(
      (event) async {
        if (gen != _syncGen) return;
        if (event == 'connecting' || event == 'reconnecting') {
          _lastSyncError = null;
          _syncStateCtrl.add(SyncConnectionState.connecting);
        } else if (event == 'syncing' || event == 'syncing:rooms') {
          _lastSyncError = null;
          _syncStateCtrl.add(SyncConnectionState.syncing);
          try {
            final rooms = await loadRooms();
            if (gen != _syncGen) return;
            _roomsCtrl.add(rooms);
            final targetRoom = _activeRoomId;
            if (targetRoom != null) {
              final msgs = await loadMessages(
                targetRoom,
                limit: loadedLimitForRoom(targetRoom),
              );
              if (gen != _syncGen) return;
              if (targetRoom == _activeRoomId) {
                _msgCtrls[targetRoom]?.add(msgs);
              }
            }
          } catch (_) {
            // Keep sync running on transient refresh error
          }
        } else if (event == 'syncing:idle') {
          _lastSyncError = null;
          _syncStateCtrl.add(SyncConnectionState.syncing);
        } else if (event == 'disconnected') {
          _syncStateCtrl.add(SyncConnectionState.disconnected);
        } else if (event.startsWith('call:')) {
          final parsed = CallSignalingUtils.parseRawPayload(event.substring(5));
          if (parsed != null) {
            _callCtrl.add(parsed);
          }
        } else if (event.startsWith('typing:')) {
          try {
            final map = jsonDecode(event.substring(7)) as Map<String, dynamic>;
            final roomId = map['room_id'] as String?;
            final rawUsers = map['user_ids'] as List<dynamic>?;
            if (roomId != null) {
              _typingCtrl.add(TypingUpdateEvent(
                roomId: roomId,
                userIds: rawUsers?.whereType<String>().toList() ?? const [],
              ));
            }
          } catch (_) {}
        } else if (event.startsWith('presence:')) {
          try {
            final map = jsonDecode(event.substring(9)) as Map<String, dynamic>;
            final uid = map['user_id'] as String?;
            final state = map['state'] as String? ?? 'offline';
            if (uid != null && uid.isNotEmpty) {
              _presenceCtrl.add(PresenceUpdateEvent(
                userId: uid,
                state: state,
                lastActiveAgoMs: (map['last_active_ago_ms'] as num?)?.toInt(),
                statusMsg: map['status_msg'] as String?,
                currentlyActive: map['currently_active'] == true,
              ));
            }
          } catch (_) {}
        } else if (event.startsWith('send_queue:')) {
          try {
            final map = jsonDecode(event.substring(11)) as Map<String, dynamic>;
            final kind = map['kind'] as String?;
            final roomId = map['room_id'] as String?;
            final txnId = map['transaction_id'] as String?;
            if (kind != null && roomId != null && txnId != null) {
              _sendQueueCtrl.add(SendQueueEvent(
                kind: kind,
                roomId: roomId,
                transactionId: txnId,
                body: map['body'] as String?,
                replyToEventId: map['reply_to_event_id'] as String?,
                status: map['status'] is String
                    ? _parsePendingStatus(map['status'] as String)
                    : null,
                error: map['error'] as String?,
                eventId: map['event_id'] as String?,
                progress: (map['progress'] as num?)?.toDouble(),
                isMedia: map['is_media'] as bool? ?? false,
                isRecoverable: map['is_recoverable'] as bool?,
              ));
              if (kind == 'sent_event' && roomId == _activeRoomId) {
                _recordLoadedLimit(roomId, loadedLimitForRoom(roomId) + 1);
                unawaited(_refreshRoom(roomId).catchError((_) {}));
              }
            }
          } catch (_) {}
        } else if (event.startsWith('error:')) {
          _lastSyncError = sanitizeSyncErrorCode(event.substring(6));
          _syncStateCtrl.add(SyncConnectionState.error);
        }
      },
      onError: (Object err) {
        if (gen != _syncGen) return;
        _lastSyncError = sanitizeSyncErrorCode(err.toString());
        _syncStateCtrl.add(SyncConnectionState.error);
      },
    );
  }

  @override
  Future<void> stopSync() async {
    _syncGen++;
    _activeRoomId = null;
    await _rustSyncSub?.cancel();
    _rustSyncSub = null;
    await rust_api.stopSync();
    _syncStateCtrl.add(SyncConnectionState.disconnected);
  }

  @override
  Future<List<RoomSummary>> loadRooms() async {
    if (_loadRoomsOverride != null) {
      return _loadRoomsOverride();
    }
    final dtos = await rust_api.loadRooms();
    return dtos
        .map(
          (d) => RoomSummary(
            id: d.id,
            displayName: d.displayName,
            lastMessage: d.lastMessage,
            unreadCount: d.unreadCount.toInt(),
            isDirect: d.isDirect,
            isEncrypted: d.encryptionState == 'encrypted',
            encryptionState: switch (d.encryptionState) {
              'encrypted' => RoomEncryptionState.encrypted,
              'not_encrypted' => RoomEncryptionState.notEncrypted,
              _ => RoomEncryptionState.unknown,
            },
            isAdminRoom: d.isAdminRoom,
            isPinned: d.isPinned,
            pinOrder: d.pinOrder,
            isInvite: d.isInvite,
            memberCount: d.memberCount.toInt(),
            lastTimestampMs: d.lastTimestampMs,
            canonicalAlias: d.canonicalAlias,
            topic: d.topic,
            pinnedEventIds: d.pinnedEventIds,
            avatarUrl: d.avatarUrl,
            directPeerUserId: d.directPeerUserId,
            canPinMessages: d.canPinMessages,
            canRedactOthers: d.canRedactOthers,
            ownLastReadEventId: d.ownLastReadEventId,
            isMarkedUnread: d.isMarkedUnread,
            isArchived: d.isArchived,
          ),
        )
        .toList();
  }

  static DeliveryStatus resolveDeliveryStatus(rust_api.ChatMessageDto d) {
    final pendingLocal = d.isLocalEcho || isPendingMessageId(d.id);
    switch (d.deliveryStatus) {
      case 'sending':
        return DeliveryStatus.sending;
      case 'failed':
        return DeliveryStatus.failed;
      case 'read':
        return pendingLocal ? DeliveryStatus.sending : DeliveryStatus.read;
      case 'sent':
        if (pendingLocal) return DeliveryStatus.sending;
        return d.isOwn && d.isReadByOther
            ? DeliveryStatus.read
            : DeliveryStatus.sent;
      default:
        if (pendingLocal) return DeliveryStatus.sending;
        return d.isOwn && d.isReadByOther
            ? DeliveryStatus.read
            : DeliveryStatus.sent;
    }
  }

  static ChatMessage mapMessageDto(rust_api.ChatMessageDto d) {
    final pendingLocal = d.isLocalEcho || isPendingMessageId(d.id);
    return ChatMessage(
      id: d.id,
      roomId: d.roomId,
      senderId: d.senderId,
      senderName: d.senderName,
      body: d.body,
      timestampMs: d.timestampMs,
      isOwn: d.isOwn,
      deliveryStatus: resolveDeliveryStatus(d),
      isNotice: d.isNotice,
      isEdited: d.isEdited,
      replyToEventId: d.replyToEventId,
      mediaKind: d.mediaKind,
      mediaFilename: d.mediaFilename,
      mediaSourceJson: d.mediaSourceJson,
      forwardedFromSender: d.forwardedFromSender,
      forwardedFromRoom: d.forwardedFromRoom,
      reactions: d.reactions
          .map(
            (r) => ReactionCount(
              key: r.key,
              count: r.count,
              reactedByMe: r.reactedByMe,
              senders: r.senders,
            ),
          )
          .toList(),
      readReceipts: d.readReceipts
          .map(
            (r) => MessageReadReceipt(
              userId: r.userId,
              displayName: r.displayName,
              avatarUrl: r.avatarUrl,
              timestampMs: r.timestampMs,
            ),
          )
          .toList(),
      callId: d.callId,
      callKind: d.callKind,
      callVideo: d.callVideo,
      callDurationMs: d.callDurationMs,
      systemEventKind: d.systemEventKind,
      systemTargetEventId: d.systemTargetEventId,
      isLocalEcho: pendingLocal,
      sendError: d.sendError,
      mediaWidth: d.mediaWidth,
      mediaHeight: d.mediaHeight,
      mediaBlurhash: d.mediaBlurhash,
      mediaDurationMs: d.mediaDurationMs?.toInt(),
      isVoiceMessage: d.isVoiceMessage ?? false,
      voiceWaveform: d.voiceWaveform?.toList(growable: false),
      formattedBody: d.formattedBody,
      pollJson: d.pollJson,
      isSilent: d.isSilent ?? false,
      locationGeoUri: d.locationGeoUri,
      contactCardJson: d.contactCardJson,
    );
  }

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async {
    _recordLoadedLimit(roomId, limit);
    final List<ChatMessage> msgs;
    if (_loadMessagesOverride != null) {
      msgs = await _loadMessagesOverride(roomId, limit);
    } else {
      final dtos = _useSdkTimeline
          ? await rust_api.loadSdkTimelineMessages(roomId: roomId, limit: limit)
          : await rust_api.loadMessages(roomId: roomId, limit: limit);
      msgs = dtos.map(mapMessageDto).toList();
    }
    _recordLoadedLimit(roomId, msgs.length);
    return msgs;
  }

  @override
  Future<ChatMessage?> fetchRoomEvent(String roomId, String eventId) async {
    final dto = await rust_api.fetchRoomEvent(
      roomId: roomId,
      eventId: eventId,
    );
    if (dto == null) return null;
    return mapMessageDto(dto);
  }

  Future<void> _refreshRoom(String roomId) async {
    final msgs = await loadMessages(
      roomId,
      limit: loadedLimitForRoom(roomId),
    );
    _msgCtrls[roomId]?.add(msgs);
  }

  @override
  Future<String> sendTextMessage({required String roomId, required String body}) async {
    final txnId = await rust_api.sendTextMessage(roomId: roomId, body: body);
    return txnId;
  }

  @override
  Future<String> sendReplyMessage({
    required String roomId,
    required String replyToEventId,
    required String body,
  }) async {
    final txnId = await rust_api.sendReplyMessage(
      roomId: roomId,
      replyToEventId: replyToEventId,
      body: body,
    );
    return txnId;
  }

  @override
  Future<String> editMessage({
    required String roomId,
    required String eventId,
    required String newBody,
  }) async {
    final txnId = await rust_api.editMessage(roomId: roomId, eventId: eventId, newBody: newBody);
    return txnId;
  }

  @override
  Future<void> deleteMessage({required String roomId, required String eventId}) async {
    await rust_api.deleteMessage(roomId: roomId, eventId: eventId);
    await _refreshRoom(roomId);
  }

  @override
  Future<void> sendReaction({
    required String roomId,
    required String eventId,
    required String emoji,
  }) async {
    await rust_api.sendReaction(roomId: roomId, eventId: eventId, emoji: emoji);
    await _refreshRoom(roomId);
  }

  @override
  Future<void> pinMessage({required String roomId, required String eventId}) async {
    await rust_api.pinMessage(roomId: roomId, eventId: eventId);
    _roomsCtrl.add(await loadRooms());
  }

  @override
  Future<void> unpinMessage({required String roomId, required String eventId}) async {
    await rust_api.unpinMessage(roomId: roomId, eventId: eventId);
    _roomsCtrl.add(await loadRooms());
  }

  @override
  Future<void> setRoomPinned({
    required String roomId,
    required bool pinned,
    double? order,
  }) async {
    await rust_api.setRoomPinned(roomId: roomId, pinned: pinned, order: order);
    _roomsCtrl.add(await loadRooms());
  }

  @override
  Future<void> setRoomMarkedUnread({
    required String roomId,
    required bool unread,
  }) async {
    await rust_api.setRoomMarkedUnread(roomId: roomId, unread: unread);
    _roomsCtrl.add(await loadRooms());
  }

  @override
  Future<void> setRoomArchived({
    required String roomId,
    required bool archived,
  }) async {
    await rust_api.setRoomArchived(roomId: roomId, archived: archived);
    _roomsCtrl.add(await loadRooms());
  }

  @override
  Future<List<String>> getIgnoredUsers() => rust_api.getIgnoredUsers();

  @override
  Future<void> ignoreUser(String userId) =>
      rust_api.ignoreUser(userId: userId);

  @override
  Future<void> unignoreUser(String userId) =>
      rust_api.unignoreUser(userId: userId);

  @override
  Future<void> sendTyping({required String roomId, required bool typing}) async {
    await rust_api.sendTyping(roomId: roomId, typing: typing);
  }

  @override
  Future<void> markRead({required String roomId, required String eventId}) async {
    await rust_api.markRead(roomId: roomId, eventId: eventId);
  }

  @override
  Future<void> markReadUpTo({required String roomId, required String eventId}) async {
    await rust_api.markReadUpTo(roomId: roomId, eventId: eventId);
  }

  @override
  Future<String> sendFileAttachment({
    required String roomId,
    required String filePath,
    required String filename,
    required String mimeType,
    String? caption,
  }) =>
      sendMediaAttachment(
        roomId: roomId,
        filePath: filePath,
        filename: filename,
        mimeType: mimeType,
        caption: caption,
      );

  @override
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
  }) async {
    final txnId = await rust_api.sendFileAttachment(
      roomId: roomId,
      filePath: filePath,
      filename: filename,
      mimeType: mimeType,
      caption: caption,
      width: width,
      height: height,
      blurhash: blurhash,
      durationMs: durationMs == null ? null : BigInt.from(durationMs),
      isVoice: isVoice,
      waveform: waveform == null ? null : Uint16List.fromList(waveform),
    );
    return txnId;
  }

  @override
  Future<String> sendFormattedMessage({
    required String roomId,
    required String body,
    required String formattedBody,
    String? replyToEventId,
  }) =>
      rust_api.sendFormattedMessage(
        roomId: roomId,
        body: body,
        formattedBody: formattedBody,
        replyToEventId: replyToEventId,
      );

  @override
  Future<String> sendSilentTextMessage({
    required String roomId,
    required String body,
    String? replyToEventId,
  }) =>
      rust_api.sendSilentTextMessage(
        roomId: roomId,
        body: body,
        replyToEventId: replyToEventId,
      );

  @override
  Future<String> sendLocationMessage({
    required String roomId,
    required double latitude,
    required double longitude,
    required String label,
  }) =>
      rust_api.sendLocationMessage(
        roomId: roomId,
        latitude: latitude,
        longitude: longitude,
        label: label,
      );

  @override
  Future<String> sendContactCard({
    required String roomId,
    required String contactUserId,
    required String displayName,
  }) =>
      rust_api.sendContactCard(
        roomId: roomId,
        contactUserId: contactUserId,
        displayName: displayName,
      );

  @override
  Future<String> sendStickerAttachment({
    required String roomId,
    required String filePath,
    required String body,
    required String mimeType,
    int? width,
    int? height,
  }) =>
      rust_api.sendStickerAttachment(
        roomId: roomId,
        filePath: filePath,
        body: body,
        mimeType: mimeType,
        width: width,
        height: height,
      );

  @override
  Future<void> setRoomNotificationMode({
    required String roomId,
    required String mode,
  }) =>
      rust_api.setRoomNotificationMode(roomId: roomId, mode: mode);

  @override
  Future<String> sendPollStart({
    required String roomId,
    required String question,
    required List<String> options,
    bool disclosed = true,
  }) =>
      rust_api.sendPollStart(
        roomId: roomId,
        question: question,
        options: options,
        disclosed: disclosed,
      );

  @override
  Future<String> sendPollResponse({
    required String roomId,
    required String pollStartEventId,
    required List<String> optionIds,
  }) =>
      rust_api.sendPollResponse(
        roomId: roomId,
        pollStartEventId: pollStartEventId,
        optionIds: optionIds,
      );

  @override
  Future<String> sendPollEnd({
    required String roomId,
    required String pollStartEventId,
    required String fallbackText,
  }) =>
      rust_api.sendPollEnd(
        roomId: roomId,
        pollStartEventId: pollStartEventId,
        fallbackText: fallbackText,
      );

  @override
  Future<Uint8List> downloadMediaBytes(
    String mediaSourceJson, {
    String? roomId,
    String? mediaKind,
  }) =>
      rust_api.downloadMediaBytes(
        mediaSourceJson: mediaSourceJson,
        roomId: roomId,
        mediaKind: mediaKind,
      );

  @override
  Future<Uint8List?> downloadAvatarBytes(
    String mxcUrl, {
    String? roomId,
  }) async {
    try {
      return await rust_api.downloadAvatarBytes(
        mxcUrl: mxcUrl,
        roomId: roomId,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<MyProfile?> getMyProfile() async {
    try {
      final p = await rust_api.getMyProfile();
      return MyProfile(
        userId: p.userId,
        displayName: p.displayName,
        avatarUrl: p.avatarUrl,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> setMyDisplayName(String displayName) =>
      rust_api.setMyDisplayName(displayName: displayName);

  @override
  Future<String?> setMyAvatar({required String filePath, required String mimeType}) =>
      rust_api.setMyAvatar(filePath: filePath, mimeType: mimeType);

  @override
  Future<void> removeMyAvatar() => rust_api.removeMyAvatar();

  @override
  Future<String> createDm(String userId) async {
    final roomId = await rust_api.createDm(userId: userId);
    _roomsCtrl.add(await loadRooms());
    return roomId;
  }

  @override
  Future<String?> getSavedMessagesRoomId() async {
    try {
      return await rust_api.getSavedMessagesRoomId();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String> ensureSavedMessagesRoom() async {
    final roomId = await rust_api.ensureSavedMessagesRoom();
    _roomsCtrl.add(await loadRooms());
    return roomId;
  }

  @override
  Future<Map<String, List<String>>> loadSavedMessageTags(String roomId) async {
    final list = await rust_api.loadSavedMessageTags(roomId: roomId);
    final out = <String, List<String>>{};
    for (final dto in list) {
      out[dto.eventId] = List<String>.unmodifiable(dto.tags);
    }
    return out;
  }

  @override
  Future<List<String>> setSavedMessageTags({
    required String roomId,
    required String targetEventId,
    required List<String> tags,
  }) async {
    final saved = await rust_api.setSavedMessageTags(
      roomId: roomId,
      targetEventId: targetEventId,
      tags: tags,
    );
    return List<String>.unmodifiable(saved);
  }

  @override
  Future<String> createGroup({
    required String name,
    String? topic,
    bool encrypted = true,
    List<String> inviteUsers = const [],
  }) async {
    final roomId = await rust_api.createGroup(
      name: name,
      topic: topic,
      encrypted: encrypted,
      inviteUsers: inviteUsers,
    );
    _roomsCtrl.add(await loadRooms());
    return roomId;
  }

  @override
  Future<String> joinRoom(String roomIdOrAlias) async {
    final roomId = await rust_api.joinRoom(roomIdOrAlias: roomIdOrAlias);
    _roomsCtrl.add(await loadRooms());
    return roomId;
  }

  @override
  Future<void> acceptInvite(String roomId) async {
    await rust_api.acceptInvite(roomId: roomId);
    _roomsCtrl.add(await loadRooms());
  }

  @override
  Future<void> declineInvite(String roomId) async {
    await rust_api.declineInvite(roomId: roomId);
    _roomsCtrl.add(await loadRooms());
  }

  @override
  Future<bool> activateAccount(String userId) {
    _loadedLimitByRoom.clear();
    if (_activateAccountOverride != null) {
      return _activateAccountOverride(userId);
    }
    return rust_api.activateAccount(userId: userId);
  }

  @override
  Future<List<UserDirectoryEntry>> searchUsers(String query, {int limit = 12}) async {
    try {
      final dtos = await rust_api.searchUsers(query: query, limit: limit);
      return dtos
          .map((d) => UserDirectoryEntry(
                userId: d.userId,
                displayName: d.displayName,
                avatarUrl: d.avatarUrl,
              ))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<UserProfileLookup> getUserProfile(String userId) async {
    final dto = await rust_api.getUserProfile(userId: userId);
    return UserProfileLookup(
      userId: dto.userId,
      displayName: dto.displayName,
      avatarUrl: dto.avatarUrl,
      exists: dto.exists,
    );
  }

  @override
  Future<PresenceUpdateEvent?> getUserPresence(String userId) async {
    try {
      final dto = await rust_api.getUserPresence(userId: userId);
      if (dto == null) return null;
      return PresenceUpdateEvent(
        userId: dto.userId,
        state: dto.state,
        lastActiveAgoMs: dto.lastActiveAgoMs?.toInt(),
        statusMsg: dto.statusMsg,
        currentlyActive: dto.currentlyActive,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> setMyPresence({required String state, String? statusMsg}) async {
    try {
      await rust_api.setMyPresence(state: state, statusMsg: statusMsg);
    } catch (_) {}
  }

  @override
  Future<String> forwardMessage({
    required String targetRoomId,
    required String body,
    required String sourceSender,
    String? sourceRoom,
    String? mediaKind,
    String? mediaFilename,
    String? mediaSourceJson,
  }) async {
    final txnId = await rust_api.forwardMessage(
      targetRoomId: targetRoomId,
      body: body,
      sourceSender: sourceSender,
      sourceRoom: sourceRoom,
      mediaKind: mediaKind,
      mediaFilename: mediaFilename,
      mediaSourceJson: mediaSourceJson,
    );
    return txnId;
  }

  @override
  Future<List<PendingOutgoing>> listPendingSends(String roomId) async {
    final dtos = await rust_api.listPendingSends(roomId: roomId);
    return dtos
        .map(
          (d) => PendingOutgoing(
            localId: d.transactionId,
            roomId: d.roomId,
            body: d.body,
            replyToEventId: d.replyToEventId,
            status: _parsePendingStatus(d.status),
            error: d.error ?? '',
            isMedia: d.isMedia,
          ),
        )
        .toList();
  }

  @override
  Future<void> retryPendingSend({
    required String roomId,
    required String transactionId,
  }) =>
      rust_api.retryPendingSend(roomId: roomId, transactionId: transactionId);

  @override
  Future<bool> cancelPendingSend({
    required String roomId,
    required String transactionId,
  }) =>
      rust_api.cancelPendingSend(roomId: roomId, transactionId: transactionId);

  @override
  Future<int> countPendingSends() => rust_api.countPendingSends();

  @override
  Future<List<RoomMember>> loadRoomMembers(String roomId) async {
    final dtos = await rust_api.loadRoomMembers(roomId: roomId);
    return dtos
        .map(
          (d) => RoomMember(
            userId: d.userId,
            displayName: d.displayName,
            powerLevel: d.powerLevel,
            role: d.role,
            avatarUrl: d.avatarUrl,
          ),
        )
        .toList();
  }

  @override
  Future<void> setRoomName({
    required String roomId,
    required String name,
  }) async {
    await rust_api.setRoomName(roomId: roomId, name: name);
    _roomsCtrl.add(await loadRooms());
  }

  @override
  Future<void> setRoomTopic({
    required String roomId,
    required String topic,
  }) async {
    await rust_api.setRoomTopic(roomId: roomId, topic: topic);
    _roomsCtrl.add(await loadRooms());
  }

  @override
  Future<void> setRoomAvatar({
    required String roomId,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    await rust_api.setRoomAvatar(
      roomId: roomId,
      bytes: bytes,
      mimeType: mimeType,
    );
    _roomsCtrl.add(await loadRooms());
  }

  @override
  Future<void> inviteUserToRoom({
    required String roomId,
    required String userId,
  }) async {
    await rust_api.inviteUserToRoom(roomId: roomId, userId: userId);
  }

  @override
  Future<void> kickUserFromRoom({
    required String roomId,
    required String userId,
    String? reason,
  }) async {
    await rust_api.kickUserFromRoom(
      roomId: roomId,
      userId: userId,
      reason: reason,
    );
  }

  @override
  Future<void> banUserFromRoom({
    required String roomId,
    required String userId,
    String? reason,
  }) async {
    await rust_api.banUserFromRoom(
      roomId: roomId,
      userId: userId,
      reason: reason,
    );
  }

  @override
  Future<void> setMemberPowerLevel({
    required String roomId,
    required String userId,
    required int powerLevel,
  }) async {
    await rust_api.setMemberPowerLevel(
      roomId: roomId,
      userId: userId,
      powerLevel: powerLevel,
    );
  }

  @override
  Future<String> getRoomInviteLink(String roomId) =>
      rust_api.getRoomInviteLink(roomId: roomId);

  @override
  Future<RoomPermissions> getRoomPermissions(String roomId) async {
    final dto = await rust_api.getRoomPermissions(roomId: roomId);
    return RoomPermissions(
      ownPowerLevel: dto.ownPowerLevel,
      canChangeName: dto.canChangeName,
      canChangeTopic: dto.canChangeTopic,
      canChangeAvatar: dto.canChangeAvatar,
      canInvite: dto.canInvite,
      canKick: dto.canKick,
      canBan: dto.canBan,
      canChangePowerLevels: dto.canChangePowerLevels,
      canRedactOthers: dto.canRedactOthers,
      canPin: dto.canPin,
    );
  }

  @override
  Future<EncryptionStatus> getEncryptionStatus() async {
    final d = await rust_api.getEncryptionStatus();
    return EncryptionStatus(
      userId: d.userId,
      deviceId: d.deviceId,
      recoveryState: d.recoveryState,
      backupState: d.backupState,
      isCrossSigningReady: d.isCrossSigningReady,
      backupExistsOnServer: d.backupExistsOnServer,
    );
  }

  @override
  Future<String> enableKeyBackup({String? passphrase}) =>
      rust_api.enableKeyBackup(passphrase: passphrase);

  @override
  Future<String> resetRecoveryKey() => rust_api.resetRecoveryKey();

  @override
  Future<bool> restoreKeyBackup(String recoveryKey) =>
      rust_api.restoreKeyBackup(recoveryKey: recoveryKey);

  @override
  Future<void> exportRoomKeys({
    required String path,
    required String passphrase,
  }) =>
      rust_api.exportRoomKeys(path: path, passphrase: passphrase);

  @override
  Future<int> importRoomKeys({
    required String path,
    required String passphrase,
  }) async {
    final count = await rust_api.importRoomKeys(
      path: path,
      passphrase: passphrase,
    );
    return count.toInt();
  }

  @override
  Future<void> downloadRoomKeys(String roomId) =>
      rust_api.downloadRoomKeys(roomId: roomId);

  static SasVerificationState mapSasVerificationStateDto(
    rust_api.SasVerificationStateDto dto,
  ) =>
      SasVerificationState(
        flowId: dto.flowId,
        otherUserId: dto.otherUserId,
        otherDeviceId: dto.otherDeviceId,
        phase: dto.phase,
        emojis: dto.emojis
            .map((e) => SasEmoji(symbol: e.symbol, description: e.description))
            .toList(growable: false),
        cancelReason: dto.cancelReason,
        isIncoming: dto.isIncoming,
      );

  @override
  Future<SasVerificationState> startSasVerification({
    required String userId,
    String? deviceId,
  }) async =>
      mapSasVerificationStateDto(
        await rust_api.startSasVerification(
          userId: userId,
          deviceId: deviceId,
        ),
      );

  @override
  Future<SasVerificationState?> getSasVerificationState({
    required String userId,
    required String flowId,
  }) async {
    final dto = await rust_api.getSasVerificationState(
      userId: userId,
      flowId: flowId,
    );
    return dto == null ? null : mapSasVerificationStateDto(dto);
  }

  @override
  Future<SasVerificationState> acceptSasVerification({
    required String userId,
    required String flowId,
  }) async =>
      mapSasVerificationStateDto(
        await rust_api.acceptSasVerification(
          userId: userId,
          flowId: flowId,
        ),
      );

  @override
  Future<SasVerificationState> confirmSasVerification({
    required String userId,
    required String flowId,
  }) async =>
      mapSasVerificationStateDto(
        await rust_api.confirmSasVerification(
          userId: userId,
          flowId: flowId,
        ),
      );

  @override
  Future<void> cancelSasVerification({
    required String userId,
    required String flowId,
    bool mismatch = false,
  }) =>
      rust_api.cancelSasVerification(
        userId: userId,
        flowId: flowId,
        mismatch: mismatch,
      );

  @override
  Future<List<SasVerificationState>> listPendingVerifications() async {
    final dtos = await rust_api.listPendingVerifications();
    return dtos.map(mapSasVerificationStateDto).toList(growable: false);
  }

  @override
  Future<TurnServerInfo> fetchTurnServer() async {
    final t = await rust_api.fetchTurnServer();
    return TurnServerInfo(
      username: t.username,
      password: t.password,
      uris: t.uris,
      ttlSeconds: t.ttlSeconds.toInt(),
    );
  }

  @override
  Future<void> sendCallEvent({
    required String roomId,
    required String eventType,
    required String contentJson,
  }) =>
      rust_api.sendCallEvent(
        roomId: roomId,
        eventType: eventType,
        contentJson: contentJson,
      );

  @override
  Future<MatrixRtcDiscovery> checkMatrixRtcSupport() async {
    final d = await rust_api.checkMatrixRtcSupport();
    return MatrixRtcDiscovery(
      supported: d.supported,
      livekitServiceUrl: d.livekitServiceUrl,
      source: d.source,
      detail: d.detail,
    );
  }

  @override
  Future<void> logout() async {
    _loadedLimitByRoom.clear();
    if (_logoutOverride != null) {
      _syncGen++;
      _activeRoomId = null;
      await _rustSyncSub?.cancel();
      _rustSyncSub = null;
      await _logoutOverride();
      _syncStateCtrl.add(SyncConnectionState.disconnected);
      return;
    }
    await stopSync();
    await rust_api.logout();
  }

  @override
  Future<void> closeAccountClient(String userId) =>
      rust_api.closeAccountClient(userId: userId);

  @override
  Future<bool> saveDraftsJson(String draftsJson) async {
    await rust_api.saveDraftsJson(draftsJson: draftsJson);
    return true;
  }

  @override
  Future<String?> loadDraftsJson() => rust_api.loadDraftsJson();

  @override
  Future<void> indexMessagesForSearch({
    required String roomId,
    required List<ChatMessage> messages,
  }) async {
    final entries = messages
        .where((m) => !m.isPendingLocal && m.body.trim().isNotEmpty)
        .map(
          (m) => rust_api.SearchIndexEntryDto(
            roomId: m.roomId.isEmpty ? roomId : m.roomId,
            eventId: m.id,
            senderId: m.senderId,
            senderName: m.senderName,
            body: m.body,
            timestampMs: m.timestampMs,
          ),
        )
        .toList(growable: false);
    if (entries.isEmpty) return;
    await rust_api.indexMessagesForSearch(roomId: roomId, messages: entries);
  }

  @override
  Future<List<GlobalSearchHit>> searchGlobalMessages(
    String query, {
    String? roomId,
    int limit = 50,
  }) async {
    final hits = await rust_api.searchGlobalMessages(
      query: query,
      roomId: roomId,
      limit: limit,
    );
    return hits
        .map(
          (h) => GlobalSearchHit(
            roomId: h.roomId,
            eventId: h.eventId,
            senderId: h.senderId,
            senderName: h.senderName,
            body: h.body,
            snippet: h.snippet,
            timestampMs: h.timestampMs,
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<void> clearGlobalSearchIndex() => rust_api.clearGlobalSearchIndex();

  CacheUsage _mapCacheUsage(rust_api.CacheUsageDto dto) => CacheUsage(
        totalBytes: dto.totalBytes.toInt(),
        messagesBytes: dto.messagesBytes.toInt(),
        imagesBytes: dto.imagesBytes.toInt(),
        videosBytes: dto.videosBytes.toInt(),
        audioBytes: dto.audioBytes.toInt(),
        filesBytes: dto.filesBytes.toInt(),
        avatarsBytes: dto.avatarsBytes.toInt(),
        otherMediaBytes: dto.otherMediaBytes.toInt(),
        maxCacheSizeMb: dto.maxCacheSizeMb.toInt(),
        expiryDays: dto.expiryDays,
        byRoom: dto.byRoom
            .map(
              (r) => RoomCacheUsage(
                roomId: r.roomId,
                totalBytes: r.totalBytes.toInt(),
                itemCount: r.itemCount,
              ),
            )
            .toList(growable: false),
      );

  @override
  Future<CacheUsage> getCacheUsage() async =>
      _mapCacheUsage(await rust_api.getCacheUsage());

  @override
  Future<CacheUsage> setCachePolicy({
    required int maxCacheSizeMb,
    required int expiryDays,
  }) async =>
      _mapCacheUsage(
        await rust_api.setCachePolicy(
          maxCacheSizeMb: BigInt.from(maxCacheSizeMb),
          expiryDays: expiryDays,
        ),
      );

  @override
  Future<CacheUsage> clearCache({
    bool clearMedia = true,
    bool clearMessages = false,
    String? roomId,
  }) async {
    if (clearMessages) {
      if (roomId != null) {
        _loadedLimitByRoom.remove(roomId);
      } else {
        _loadedLimitByRoom.clear();
      }
    }
    if (_clearCacheOverride != null) {
      return _clearCacheOverride(
        clearMedia: clearMedia,
        clearMessages: clearMessages,
        roomId: roomId,
      );
    }
    return _mapCacheUsage(
      await rust_api.clearCache(
        clearMedia: clearMedia,
        clearMessages: clearMessages,
        roomId: roomId,
      ),
    );
  }

  @override
  Future<void> dispose() async {
    _loadedLimitByRoom.clear();
    await _rustSyncSub?.cancel();
    await _syncStateCtrl.close();
    await _roomsCtrl.close();
    await _callCtrl.close();
    await _typingCtrl.close();
    await _presenceCtrl.close();
    await _sendQueueCtrl.close();
    for (final c in _msgCtrls.values) {
      await c.close();
    }
    _msgCtrls.clear();
  }
}

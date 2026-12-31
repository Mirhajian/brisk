import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'models.dart';

/// Alert emitted when an incoming message arrives on an inactive saved account.
@immutable
class BackgroundMessageAlert {
  const BackgroundMessageAlert({
    required this.accountUserId,
    required this.accountDisplayName,
    required this.homeserverUrl,
    required this.roomId,
    required this.roomName,
    required this.senderName,
    required this.body,
    required this.isGroup,
    required this.eventId,
    this.avatarBytes,
    this.isEncrypted = false,
    this.msgtype,
  });

  final String accountUserId;
  final String? accountDisplayName;
  final String homeserverUrl;
  final String roomId;
  final String roomName;
  final String senderName;
  final String body;
  final bool isGroup;
  final String eventId;
  final Uint8List? avatarBytes;
  final bool isEncrypted;
  final String? msgtype;
}

/// Manages lightweight Matrix `/_matrix/client/v3/sync` long-poll loops for
/// every inactive saved account so messages arriving on secondary accounts
/// still trigger notifications without booting a second full Rust SDK client.
class BackgroundAccountWatcher {
  BackgroundAccountWatcher({
    required this.onAlert,
    HttpClient Function()? httpClientFactory,
    Duration Function(int attempt)? backoffBuilder,
    this.syncTimeoutMs = 25000,
    this.avatarTimeout = const Duration(milliseconds: 1500),
  })  : _httpClientFactory = httpClientFactory ?? HttpClient.new,
        _backoffBuilder = backoffBuilder ?? _defaultBackoff;

  final void Function(BackgroundMessageAlert alert) onAlert;
  final HttpClient Function() _httpClientFactory;
  final Duration Function(int attempt) _backoffBuilder;
  final int syncTimeoutMs;
  final Duration avatarTimeout;

  final Map<String, _AccountLoop> _loops = {};
  bool _disposed = false;

  static final RegExp _callEndedNoticeRegex = RegExp(
    r'^(?:[\p{So}\p{Sk}\s]*)(?:(?:audio|voice|video|group)\s+)?(?:call\s+(?:ended|finished|declined|rejected|cancelled|canceled|disconnected|missed|has\s+ended)|ended\s+(?:the\s+)?(?:audio|voice|video|group\s+)?call|missed\s+(?:an?\s+)?(?:audio|voice|video|group\s+)?call)(?:[\s.!…·:\-\d\w()]*)$',
    caseSensitive: false,
    unicode: true,
  );

  /// Returns true if [type]/[content] is a Matrix `m.replace` edit event that
  /// must be ignored by raw notification watchers without sender verification.
  @visibleForTesting
  static bool isReplacementEvent(String type, Object? content) {
    if (type != 'm.room.message' || content is! Map) return false;
    final relatesTo = content['m.relates_to'];
    return relatesTo is Map && relatesTo['rel_type'] == 'm.replace';
  }

  /// Returns true if [type]/[content] is a call-ended / call-state `m.notice`
  /// event that must never trigger a background message alert.
  @visibleForTesting
  static bool isCallEndedNoticeEvent(String type, Object? content) {
    if (type != 'm.room.message' || content is! Map) return false;
    final msgtype = content['msgtype'] as String?;
    if (msgtype != 'm.notice') return false;
    final body = (content['body'] as String?)?.trim() ?? '';
    if (body.isEmpty) return false;
    return _callEndedNoticeRegex.hasMatch(body);
  }

  /// Extracts a safe notification preview string from a raw `/sync` event.
  /// Encrypted events never expose ciphertext or replacement payloads.
  @visibleForTesting
  static String? extractNotificationBody(String type, Object? content) {
    if (type == 'm.room.encrypted') {
      return 'Encrypted message';
    }
    if (content is! Map) return null;
    final msgtype = content['msgtype'] as String?;
    switch (msgtype) {
      case 'm.image':
        return 'Photo';
      case 'm.video':
        return 'Video';
      case 'm.file':
        return 'File';
      case 'm.audio':
        return 'Audio';
      default:
        final body = (content['body'] as String?)?.trim();
        if (body == null || body.isEmpty) return 'New message';
        return body;
    }
  }

  static final String _syncFilter = jsonEncode({
    'presence': {
      'not_types': ['*'],
    },
    'account_data': {
      'not_types': ['*'],
    },
    'room': {
      'ephemeral': {
        'not_types': ['*'],
      },
      'account_data': {
        'not_types': ['*'],
      },
      'state': {
        'lazy_load_members': true,
        'types': ['m.room.name', 'm.room.avatar', 'm.room.member'],
      },
      'timeline': {
        'limit': 5,
        'types': ['m.room.message', 'm.room.encrypted'],
      },
    },
  });

  static Duration _defaultBackoff(int attempt) {
    if (attempt <= 1) return const Duration(seconds: 3);
    if (attempt == 2) return const Duration(seconds: 10);
    return const Duration(seconds: 30);
  }

  /// Synchronizes active polling loops to match all saved accounts except
  /// [activeUserId]. Unchanged loops continue without restarting.
  void updateAccounts({
    required List<SessionInfo> accounts,
    required String? activeUserId,
    Map<String, String?> displayNames = const {},
  }) {
    if (_disposed) return;

    final desired = <String, SessionInfo>{};
    if (activeUserId != null && activeUserId.isNotEmpty) {
      for (final account in accounts) {
        if (account.userId.isEmpty ||
            account.accessToken.isEmpty ||
            account.homeserverUrl.isEmpty) {
          continue;
        }
        if (account.userId == activeUserId) continue;
        desired[account.userId] = account;
      }
    }

    // Cancel loops for accounts that became active or were removed.
    final toRemove = _loops.keys.where((id) => !desired.containsKey(id)).toList();
    for (final userId in toRemove) {
      _loops.remove(userId)?.cancel();
    }

    // Start new loops or refresh metadata/restart if credentials changed.
    for (final entry in desired.entries) {
      final userId = entry.key;
      final account = entry.value;
      final displayName = displayNames[userId];
      final existing = _loops[userId];
      if (existing != null) {
        if (existing.account.accessToken == account.accessToken &&
            existing.account.homeserverUrl == account.homeserverUrl) {
          existing.accountDisplayName = displayName;
          continue;
        }
        existing.cancel();
        _loops.remove(userId);
      }
      final loop = _AccountLoop(
        account: account,
        accountDisplayName: displayName,
        syncFilter: _syncFilter,
        syncTimeoutMs: syncTimeoutMs,
        avatarTimeout: avatarTimeout,
        httpClientFactory: _httpClientFactory,
        backoffBuilder: _backoffBuilder,
        onAlert: onAlert,
        onUnauthorized: (stopped) {
          if (_loops[userId] == stopped) {
            _loops.remove(userId);
          }
        },
      );
      _loops[userId] = loop;
      loop.start();
    }
  }

  /// Immediately stops all background polling loops.
  void stop() {
    for (final loop in _loops.values) {
      loop.cancel();
    }
    _loops.clear();
  }

  /// Permanently stops polling and ignores subsequent updates.
  void dispose() {
    _disposed = true;
    stop();
  }

  /// Returns the number of currently tracked inactive account loops.
  @visibleForTesting
  int get activeLoopCount => _loops.length;
}

class _AccountLoop {
  _AccountLoop({
    required this.account,
    required this.accountDisplayName,
    required this.syncFilter,
    required this.syncTimeoutMs,
    required this.avatarTimeout,
    required this.httpClientFactory,
    required this.backoffBuilder,
    required this.onAlert,
    required this.onUnauthorized,
  }) : _baseUrl = account.homeserverUrl.trim().replaceAll(RegExp(r'/+$'), '');

  final SessionInfo account;
  String? accountDisplayName;
  final String syncFilter;
  final int syncTimeoutMs;
  final Duration avatarTimeout;
  final HttpClient Function() httpClientFactory;
  final Duration Function(int attempt) backoffBuilder;
  final void Function(BackgroundMessageAlert alert) onAlert;
  final void Function(_AccountLoop self) onUnauthorized;
  final String _baseUrl;

  final Map<String, String> _roomNames = {};
  final Map<String, String> _roomAvatars = {};
  final Map<String, Map<String, String>> _memberNames = {};
  final Map<String, Map<String, String>> _memberAvatars = {};
  final Map<String, int> _roomNotificationCounts = {};
  final Map<String, int> _roomHighlightCounts = {};
  final Set<String> _seenEventIds = {};
  final Map<String, Uint8List> _avatarCache = {};

  static const int _maxSeenEventIds = 500;
  static const int _maxCachedAvatars = 48;
  static const int _maxAvatarBytes = 4 * 1024 * 1024;

  String? _since;
  bool _cancelled = false;
  HttpClient? _activeClient;
  Timer? _retryTimer;
  int _errorCount = 0;

  void start() {
    unawaited(_poll());
  }

  void cancel() {
    _cancelled = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    try {
      _activeClient?.close(force: true);
    } catch (_) {}
    _activeClient = null;
  }

  void _scheduleNext(Duration delay) {
    if (_cancelled) return;
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (!_cancelled) {
        unawaited(_poll());
      }
    });
  }

  Future<void> _poll() async {
    if (_cancelled) return;

    final isInitial = _since == null;
    final query = <String, String>{
      'filter': syncFilter,
      'timeout': isInitial ? '0' : syncTimeoutMs.toString(),
      if (!isInitial) 'since': _since!,
    };
    final baseUri = Uri.tryParse('$_baseUrl/_matrix/client/v3/sync');
    if (baseUri == null) {
      _cancelled = true;
      onUnauthorized(this);
      return;
    }
    final uri = baseUri.replace(queryParameters: query);

    HttpClient? client;
    try {
      client = httpClientFactory();
      client.connectionTimeout = const Duration(seconds: 12);
      _activeClient = client;

      final req = await client.getUrl(uri).timeout(const Duration(seconds: 15));
      if (_cancelled) return;
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${account.accessToken}');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');

      final res = await req.close().timeout(
            Duration(milliseconds: isInitial ? 20000 : syncTimeoutMs + 15000),
          );
      if (_cancelled) return;

      if (res.statusCode == HttpStatus.unauthorized) {
        _cancelled = true;
        onUnauthorized(this);
        return;
      }

      if (res.statusCode != HttpStatus.ok) {
        await res.drain<void>().catchError((_) {});
        throw HttpException('Sync returned HTTP ${res.statusCode}', uri: uri);
      }

      final rawBody =
          await utf8.decoder.bind(res).join().timeout(const Duration(seconds: 15));
      if (_cancelled) return;

      final decoded = jsonDecode(rawBody);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid sync response payload');
      }

      _errorCount = 0;
      final nextBatch = decoded['next_batch'] as String?;
      final alerts = _processSyncPayload(decoded, emitAlerts: !isInitial);
      if (nextBatch != null && nextBatch.isNotEmpty) {
        _since = nextBatch;
      }

      for (final pending in alerts) {
        if (_cancelled) return;
        final avatarBytes = pending.avatarMxc != null
            ? await _fetchAvatarBytes(pending.avatarMxc!)
            : null;
        if (_cancelled) return;
        onAlert(
          BackgroundMessageAlert(
            accountUserId: account.userId,
            accountDisplayName: accountDisplayName,
            homeserverUrl: _baseUrl,
            roomId: pending.roomId,
            roomName: pending.roomName,
            senderName: pending.senderName,
            body: pending.body,
            isGroup: pending.isGroup,
            eventId: pending.eventId,
            avatarBytes: avatarBytes,
            isEncrypted: pending.isEncrypted,
            msgtype: pending.msgtype,
          ),
        );
      }

      _scheduleNext(const Duration(milliseconds: 50));
    } catch (_) {
      if (_cancelled) return;
      _errorCount++;
      _scheduleNext(backoffBuilder(_errorCount));
    } finally {
      if (_activeClient == client) {
        _activeClient = null;
      }
      try {
        client?.close(force: true);
      } catch (_) {}
    }
  }

  List<_PendingAlert> _processSyncPayload(
    Map<String, dynamic> payload, {
    required bool emitAlerts,
  }) {
    final pending = <_PendingAlert>[];
    final rooms = payload['rooms'];
    if (rooms is! Map<String, dynamic>) return pending;
    final left = rooms['leave'];
    if (left is Map<String, dynamic>) {
      for (final roomId in left.keys) {
        _roomNotificationCounts.remove(roomId);
        _roomHighlightCounts.remove(roomId);
      }
    }
    final joined = rooms['join'];
    if (joined is! Map<String, dynamic>) return pending;

    for (final entry in joined.entries) {
      final roomId = entry.key;
      final roomData = entry.value;
      if (roomData is! Map<String, dynamic>) continue;

      final unreadNotifs = roomData['unread_notifications'];
      final rawNotifCount = unreadNotifs is Map<String, dynamic>
          ? (unreadNotifs['notification_count'] as num?)?.toInt()
          : null;
      final rawHighlightCount = unreadNotifs is Map<String, dynamic>
          ? (unreadNotifs['highlight_count'] as num?)?.toInt()
          : null;

      final prevNotifCount = _roomNotificationCounts[roomId] ?? 0;
      final prevHighlightCount = _roomHighlightCounts[roomId] ?? 0;

      final currNotifCount =
          rawNotifCount != null ? math.max(0, rawNotifCount) : prevNotifCount;
      final currHighlightCount = rawHighlightCount != null
          ? math.max(0, rawHighlightCount)
          : prevHighlightCount;

      if (rawNotifCount != null) {
        _roomNotificationCounts[roomId] = currNotifCount;
      }
      if (rawHighlightCount != null) {
        _roomHighlightCounts[roomId] = currHighlightCount;
      }

      final notifDelta = math.max(0, currNotifCount - prevNotifCount);
      final highlightDelta = math.max(0, currHighlightCount - prevHighlightCount);
      var remainingEncryptedAlerts = math.max(notifDelta, highlightDelta);

      final state = roomData['state'];
      if (state is Map<String, dynamic>) {
        final stateEvents = state['events'];
        if (stateEvents is List) {
          for (final rawEvent in stateEvents) {
            if (rawEvent is Map<String, dynamic>) {
              _ingestStateEvent(roomId, rawEvent);
            }
          }
        }
      }

      final timeline = roomData['timeline'];
      final timelineEvents =
          (timeline is Map<String, dynamic> && timeline['events'] is List)
              ? timeline['events'] as List
              : const [];

      // First absorb any state events delivered inline in the timeline.
      for (final rawEvent in timelineEvents) {
        if (rawEvent is Map<String, dynamic>) {
          _ingestStateEvent(roomId, rawEvent);
        }
      }

      final summary = roomData['summary'] is Map<String, dynamic>
          ? roomData['summary'] as Map<String, dynamic>
          : null;
      final isGroup = _determineIsGroup(roomId, summary);

      for (final rawEvent in timelineEvents) {
        if (rawEvent is! Map<String, dynamic>) continue;
        final eventId = rawEvent['event_id'] as String?;
        if (eventId == null || eventId.isEmpty) continue;
        if (!_rememberEventId(eventId)) continue;
        if (!emitAlerts) continue;

        final type = rawEvent['type'] as String?;
        if (type == null || (type != 'm.room.message' && type != 'm.room.encrypted')) {
          continue;
        }

        final sender = rawEvent['sender'] as String?;
        if (sender == null || sender.isEmpty || sender == account.userId) continue;

        final content = rawEvent['content'];
        if (BackgroundAccountWatcher.isReplacementEvent(type, content)) {
          continue;
        }
        if (BackgroundAccountWatcher.isCallEndedNoticeEvent(type, content)) {
          continue;
        }

        final body = _extractBody(type, content);
        if (body == null || body.isEmpty) continue;

        final isEncrypted = type == 'm.room.encrypted';
        if (isEncrypted) {
          if (remainingEncryptedAlerts <= 0) {
            continue;
          }
          remainingEncryptedAlerts--;
        }
        final msgtype = (!isEncrypted && content is Map)
            ? content['msgtype'] as String?
            : null;
        final senderName = _resolveMemberName(roomId, sender);
        final roomName = _resolveRoomName(roomId, summary, senderName);
        final avatarMxc = _memberAvatars[roomId]?[sender] ?? _roomAvatars[roomId];

        pending.add(
          _PendingAlert(
            roomId: roomId,
            roomName: roomName,
            senderName: senderName,
            body: body,
            isGroup: isGroup,
            eventId: eventId,
            avatarMxc: avatarMxc,
            isEncrypted: isEncrypted,
            msgtype: msgtype,
          ),
        );
      }
    }

    return pending;
  }

  void _ingestStateEvent(String roomId, Map<String, dynamic> event) {
    final type = event['type'] as String?;
    final content = event['content'];
    if (type == null || content is! Map<String, dynamic>) return;

    switch (type) {
      case 'm.room.name':
        final name = (content['name'] as String?)?.trim();
        if (name != null && name.isNotEmpty) {
          _roomNames[roomId] = name;
        }
        break;
      case 'm.room.avatar':
        final url = (content['url'] as String?)?.trim();
        if (url != null && url.isNotEmpty) {
          _roomAvatars[roomId] = url;
        }
        break;
      case 'm.room.member':
        final stateKey = event['state_key'] as String?;
        if (stateKey == null || stateKey.isEmpty) return;
        final displayName = (content['displayname'] as String?)?.trim();
        if (displayName != null && displayName.isNotEmpty) {
          (_memberNames[roomId] ??= {})[stateKey] = displayName;
        }
        final avatarUrl = (content['avatar_url'] as String?)?.trim();
        if (avatarUrl != null && avatarUrl.isNotEmpty) {
          (_memberAvatars[roomId] ??= {})[stateKey] = avatarUrl;
        }
        break;
    }
  }

  bool _determineIsGroup(String roomId, Map<String, dynamic>? summary) {
    final joined = (summary?['m.joined_member_count'] as num?)?.toInt() ?? 0;
    final invited = (summary?['m.invited_member_count'] as num?)?.toInt() ?? 0;
    final total = joined + invited;
    if (total > 2) return true;
    final roomName = _roomNames[roomId];
    if (roomName != null && roomName.isNotEmpty) return true;
    if (total > 0 && total <= 2) return false;
    final knownMembers = _memberNames[roomId]?.length ?? 0;
    return knownMembers > 2;
  }

  String _resolveMemberName(String roomId, String userId) {
    final name = _memberNames[roomId]?[userId]?.trim();
    if (name != null && name.isNotEmpty) return name;
    return _localpart(userId);
  }

  String _resolveRoomName(
    String roomId,
    Map<String, dynamic>? summary,
    String fallbackSenderName,
  ) {
    final explicit = _roomNames[roomId]?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final heroes = summary?['m.heroes'];
    if (heroes is List) {
      for (final h in heroes) {
        if (h is String && h.isNotEmpty && h != account.userId) {
          return _resolveMemberName(roomId, h);
        }
      }
    }
    return fallbackSenderName;
  }

  String _localpart(String userId) {
    final clean = userId.startsWith('@') ? userId.substring(1) : userId;
    final idx = clean.indexOf(':');
    return idx > 0 ? clean.substring(0, idx) : clean;
  }

  String? _extractBody(String type, Object? content) =>
      BackgroundAccountWatcher.extractNotificationBody(type, content);

  bool _rememberEventId(String eventId) {
    if (_seenEventIds.contains(eventId)) return false;
    _seenEventIds.add(eventId);
    while (_seenEventIds.length > _maxSeenEventIds) {
      _seenEventIds.remove(_seenEventIds.first);
    }
    return true;
  }

  Future<Uint8List?> _fetchAvatarBytes(String mxcUrl) async {
    if (!mxcUrl.startsWith('mxc://')) return null;
    final cached = _avatarCache[mxcUrl];
    if (cached != null) return cached;

    final withoutScheme = mxcUrl.substring('mxc://'.length);
    final slashIdx = withoutScheme.indexOf('/');
    if (slashIdx <= 0 || slashIdx >= withoutScheme.length - 1) return null;
    final serverName = Uri.encodeComponent(withoutScheme.substring(0, slashIdx));
    final mediaId = Uri.encodeComponent(withoutScheme.substring(slashIdx + 1));

    final candidates = <String>[
      '$_baseUrl/_matrix/client/v1/media/download/$serverName/$mediaId',
      '$_baseUrl/_matrix/media/v3/download/$serverName/$mediaId',
    ];

    final deadline = DateTime.now().add(avatarTimeout);
    for (final rawUrl in candidates) {
      if (_cancelled) return null;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) return null;
      final uri = Uri.tryParse(rawUrl);
      if (uri == null) continue;
      final bytes = await _downloadUrlBytes(uri, remaining);
      if (bytes != null && bytes.isNotEmpty) {
        if (_avatarCache.length >= _maxCachedAvatars) {
          _avatarCache.remove(_avatarCache.keys.first);
        }
        _avatarCache[mxcUrl] = bytes;
        return bytes;
      }
    }
    return null;
  }

  Future<Uint8List?> _downloadUrlBytes(Uri uri, Duration timeout) async {
    HttpClient? client;
    try {
      client = httpClientFactory();
      client.connectionTimeout = timeout;
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${account.accessToken}');
      final res = await req.close().timeout(timeout);
      if (res.statusCode != HttpStatus.ok) {
        await res.drain<void>().catchError((_) {});
        return null;
      }
      if (res.contentLength > _maxAvatarBytes) {
        await res.drain<void>().catchError((_) {});
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(timeout)) {
        if (_cancelled) return null;
        if (builder.length + chunk.length > _maxAvatarBytes) return null;
        builder.add(chunk);
      }
      return builder.takeBytes();
    } catch (_) {
      return null;
    } finally {
      try {
        client?.close(force: true);
      } catch (_) {}
    }
  }
}

class _PendingAlert {
  const _PendingAlert({
    required this.roomId,
    required this.roomName,
    required this.senderName,
    required this.body,
    required this.isGroup,
    required this.eventId,
    this.avatarMxc,
    this.isEncrypted = false,
    this.msgtype,
  });

  final String roomId;
  final String roomName;
  final String senderName;
  final String body;
  final bool isGroup;
  final String eventId;
  final String? avatarMxc;
  final bool isEncrypted;
  final String? msgtype;
}

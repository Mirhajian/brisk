import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Current online availability state for a user.
enum OnlineState { online, away, offline }

/// Visibility level for exact last-seen timestamps and online status.
enum LastSeenPrivacy { everybody, contacts, nobody }

/// Rich real-time activity category displayed on user profiles.
enum ActivityKind {
  none,
  videoCall,
  voiceCall,
  screenSharing,
  playing,
  listening,
  coding,
  custom,
}

/// Immutable presence, bio, custom status, and rich activity snapshot for a user.
@immutable
class UserPresenceInfo {
  const UserPresenceInfo({
    required this.userId,
    this.state = OnlineState.offline,
    this.lastActiveAt,
    this.statusEmoji = '',
    this.statusText = '',
    this.bio = '',
    this.activityKind = ActivityKind.none,
    this.activityTitle = '',
    this.activityDetail = '',
    this.activityStartedAt,
  });

  final String userId;
  final OnlineState state;
  final DateTime? lastActiveAt;
  final String statusEmoji;
  final String statusText;
  final String bio;
  final ActivityKind activityKind;
  final String activityTitle;
  final String activityDetail;
  final DateTime? activityStartedAt;

  bool get isOnline => state == OnlineState.online;
  bool get hasStatus =>
      statusEmoji.trim().isNotEmpty || statusText.trim().isNotEmpty;
  bool get hasBio => bio.trim().isNotEmpty;
  bool get hasActivity => activityKind != ActivityKind.none;

  UserPresenceInfo copyWith({
    String? userId,
    OnlineState? state,
    DateTime? lastActiveAt,
    bool clearLastActiveAt = false,
    String? statusEmoji,
    String? statusText,
    String? bio,
    ActivityKind? activityKind,
    String? activityTitle,
    String? activityDetail,
    DateTime? activityStartedAt,
    bool clearActivityStartedAt = false,
  }) {
    return UserPresenceInfo(
      userId: userId ?? this.userId,
      state: state ?? this.state,
      lastActiveAt:
          clearLastActiveAt ? null : (lastActiveAt ?? this.lastActiveAt),
      statusEmoji: statusEmoji ?? this.statusEmoji,
      statusText: statusText ?? this.statusText,
      bio: bio ?? this.bio,
      activityKind: activityKind ?? this.activityKind,
      activityTitle: activityTitle ?? this.activityTitle,
      activityDetail: activityDetail ?? this.activityDetail,
      activityStartedAt: clearActivityStartedAt
          ? null
          : (activityStartedAt ?? this.activityStartedAt),
    );
  }

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'state': state.name,
        if (lastActiveAt != null)
          'lastActiveAt': lastActiveAt!.millisecondsSinceEpoch,
        'statusEmoji': statusEmoji,
        'statusText': statusText,
        'bio': bio,
        'activityKind': activityKind.name,
        'activityTitle': activityTitle,
        'activityDetail': activityDetail,
        if (activityStartedAt != null)
          'activityStartedAt': activityStartedAt!.millisecondsSinceEpoch,
      };

  static UserPresenceInfo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final userId = raw['userId'];
    if (userId is! String || userId.trim().isEmpty) return null;

    final stateName = raw['state'];
    final state = OnlineState.values.firstWhere(
      (e) => e.name == stateName,
      orElse: () => OnlineState.offline,
    );

    final activityName = raw['activityKind'];
    final activityKind = ActivityKind.values.firstWhere(
      (e) => e.name == activityName,
      orElse: () => ActivityKind.none,
    );

    final lastActiveMs = raw['lastActiveAt'];
    final startedMs = raw['activityStartedAt'];

    return UserPresenceInfo(
      userId: userId,
      state: state,
      lastActiveAt: lastActiveMs is int
          ? DateTime.fromMillisecondsSinceEpoch(lastActiveMs)
          : null,
      statusEmoji: raw['statusEmoji'] is String ? raw['statusEmoji'] as String : '',
      statusText: raw['statusText'] is String ? raw['statusText'] as String : '',
      bio: raw['bio'] is String ? raw['bio'] as String : '',
      activityKind: activityKind,
      activityTitle:
          raw['activityTitle'] is String ? raw['activityTitle'] as String : '',
      activityDetail:
          raw['activityDetail'] is String ? raw['activityDetail'] as String : '',
      activityStartedAt: startedMs is int
          ? DateTime.fromMillisecondsSinceEpoch(startedMs)
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UserPresenceInfo &&
          other.userId == userId &&
          other.state == state &&
          other.lastActiveAt == lastActiveAt &&
          other.statusEmoji == statusEmoji &&
          other.statusText == statusText &&
          other.bio == bio &&
          other.activityKind == activityKind &&
          other.activityTitle == activityTitle &&
          other.activityDetail == activityDetail &&
          other.activityStartedAt == activityStartedAt;

  @override
  int get hashCode => Object.hash(
        userId,
        state,
        lastActiveAt,
        statusEmoji,
        statusText,
        bio,
        activityKind,
        activityTitle,
        activityDetail,
        activityStartedAt,
      );
}

/// Formats a human-readable online / last-seen string honoring [privacy].
String formatLastSeen(
  UserPresenceInfo info, {
  required bool isRtl,
  LastSeenPrivacy privacy = LastSeenPrivacy.everybody,
  bool isContact = true,
  DateTime? now,
}) {
  final allowExact = privacy == LastSeenPrivacy.everybody ||
      (privacy == LastSeenPrivacy.contacts && isContact);

  if (info.isOnline) {
    if (allowExact) {
      return isRtl ? 'آنلاین' : 'online';
    }
    return isRtl ? 'اخیراً دیده شده' : 'last seen recently';
  }

  final referenceNow = now ?? DateTime.now();
  final lastActive = info.lastActiveAt;

  if (!allowExact) {
    if (lastActive == null) {
      return isRtl ? 'اخیراً دیده شده' : 'last seen recently';
    }
    final diff = referenceNow.difference(lastActive);
    final safeDiff = diff.isNegative ? Duration.zero : diff;
    if (safeDiff.inDays < 3) {
      return isRtl ? 'اخیراً دیده شده' : 'last seen recently';
    }
    if (safeDiff.inDays < 7) {
      return isRtl ? 'در این هفته دیده شده' : 'last seen within a week';
    }
    if (safeDiff.inDays < 30) {
      return isRtl ? 'در این ماه دیده شده' : 'last seen within a month';
    }
    return isRtl ? 'خیلی وقت پیش دیده شده' : 'last seen a long time ago';
  }

  if (lastActive == null) {
    if (info.state == OnlineState.away) {
      return isRtl ? 'دور از دسترس' : 'away';
    }
    return isRtl ? 'آفلاین' : 'offline';
  }

  final diff = referenceNow.difference(lastActive);
  final safeDiff = diff.isNegative ? Duration.zero : diff;

  if (safeDiff.inSeconds < 60) {
    return isRtl ? 'آخرین بازدید همین الان' : 'last seen just now';
  }
  if (safeDiff.inMinutes < 60) {
    final m = safeDiff.inMinutes;
    return isRtl ? 'آخرین بازدید $m دقیقه پیش' : 'last seen $m min ago';
  }
  if (safeDiff.inHours < 24 &&
      _isSameCalendarDay(referenceNow, lastActive)) {
    final h = safeDiff.inHours;
    if (isRtl) {
      return 'آخرین بازدید $h ساعت پیش';
    }
    return h == 1 ? 'last seen 1 hour ago' : 'last seen $h hours ago';
  }

  final yesterday = DateTime(
    referenceNow.year,
    referenceNow.month,
    referenceNow.day - 1,
  );
  if (_isSameCalendarDay(yesterday, lastActive)) {
    return isRtl ? 'آخرین بازدید دیروز' : 'last seen yesterday';
  }
  if (safeDiff.inHours < 24) {
    final h = safeDiff.inHours;
    if (isRtl) {
      return 'آخرین بازدید $h ساعت پیش';
    }
    return h == 1 ? 'last seen 1 hour ago' : 'last seen $h hours ago';
  }
  if (safeDiff.inDays < 7) {
    final d = safeDiff.inDays;
    return isRtl ? 'آخرین بازدید $d روز پیش' : 'last seen $d days ago';
  }

  final fmt = lastActive.year == referenceNow.year
      ? DateFormat('MMM d')
      : DateFormat('MMM d, y');
  final dateStr = fmt.format(lastActive);
  return isRtl ? 'آخرین بازدید $dateStr' : 'last seen $dateStr';
}

bool _isSameCalendarDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Formats a compact subtitle describing the user's current activity, or `null`
/// when no activity is active.
String? formatActivitySubtitle(
  UserPresenceInfo info, {
  required bool isRtl,
}) {
  if (!info.hasActivity) return null;

  final title = info.activityTitle.trim();
  final detail = info.activityDetail.trim();

  String? buildWithPrefix(String prefix, {required bool spaceSeparated}) {
    final base = title.isEmpty
        ? prefix
        : (spaceSeparated ? '$prefix $title' : '$prefix · $title');
    if (detail.isEmpty) return base;
    return '$base · $detail';
  }

  return switch (info.activityKind) {
    ActivityKind.none => null,
    ActivityKind.videoCall => buildWithPrefix(
        isRtl ? 'در تماس تصویری' : 'In a video call',
        spaceSeparated: false,
      ),
    ActivityKind.voiceCall => buildWithPrefix(
        isRtl ? 'در تماس صوتی' : 'In a voice call',
        spaceSeparated: false,
      ),
    ActivityKind.screenSharing => buildWithPrefix(
        isRtl ? 'در حال اشتراک‌گذاری صفحه' : 'Sharing screen',
        spaceSeparated: false,
      ),
    ActivityKind.playing => buildWithPrefix(
        isRtl ? 'در حال بازی' : 'Playing',
        spaceSeparated: true,
      ),
    ActivityKind.listening => buildWithPrefix(
        isRtl ? 'در حال گوش دادن به' : 'Listening to',
        spaceSeparated: true,
      ),
    ActivityKind.coding => buildWithPrefix(
        isRtl ? 'در حال برنامه‌نویسی' : 'Coding',
        spaceSeparated: false,
      ),
    ActivityKind.custom => () {
        final parts = <String>[
          if (title.isNotEmpty) title,
          if (detail.isNotEmpty) detail,
        ];
        return parts.isEmpty ? null : parts.join(' · ');
      }(),
  };
}

/// Formats an elapsed duration badge like `04:12` or `1:04:12`.
String formatActivityElapsed(DateTime? startedAt, {DateTime? now}) {
  if (startedAt == null) return '';
  final diff = (now ?? DateTime.now()).difference(startedAt);
  final safe = diff.isNegative ? Duration.zero : diff;
  final hours = safe.inHours;
  final minutes = safe.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = safe.inSeconds.remainder(60).toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:$minutes:$seconds';
  }
  return '$minutes:$seconds';
}

/// Sanitizes a Matrix user ID or account identifier for use as a storage key.
String sanitizePresenceAccountKey(String accountId) {
  final trimmed = accountId.trim();
  if (trimmed.isEmpty) return 'anon';
  return trimmed.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
}

/// Manages live presence, auto-expiring typing indicators, privacy preferences,
/// and per-account persisted bio, custom status, and current activity state.
class PresenceStore extends ChangeNotifier {
  PresenceStore({
    this.typingExpiry = const Duration(seconds: 10),
    this.onlineStaleTtl = const Duration(minutes: 5),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const String _prefsPrefix = 'brisk.presence.v1.';

  final Duration typingExpiry;
  final Duration onlineStaleTtl;
  final DateTime Function() _clock;

  String? _accountId;
  String _accountKey = 'anon';
  int _accountGeneration = 0;
  bool _disposed = false;

  LastSeenPrivacy _lastSeenPrivacy = LastSeenPrivacy.everybody;
  final Map<String, UserPresenceInfo> _profiles = {};
  final Map<String, Timer> _onlineStaleTimers = {};
  final Map<String, List<String>> _typingByRoom = {};
  final Map<String, Timer> _typingTimers = {};

  /// Currently active Matrix user ID, or `null` when signed out.
  String? get currentAccountId => _accountId;

  /// Active last-seen privacy setting for the current account.
  LastSeenPrivacy get lastSeenPrivacy => _lastSeenPrivacy;

  /// Read-only snapshot of all known user presence/profile records.
  Map<String, UserPresenceInfo> get profiles => Map.unmodifiable(_profiles);

  /// Presence and profile info for the currently active account.
  UserPresenceInfo? get myProfile {
    final id = _accountId;
    if (id == null) return null;
    return _profiles[id];
  }

  String get myBio => myProfile?.bio ?? '';
  String get myStatusEmoji => myProfile?.statusEmoji ?? '';
  String get myStatusText => myProfile?.statusText ?? '';
  ActivityKind get myActivityKind =>
      myProfile?.activityKind ?? ActivityKind.none;
  String get myActivityTitle => myProfile?.activityTitle ?? '';
  String get myActivityDetail => myProfile?.activityDetail ?? '';
  DateTime? get myActivityStartedAt => myProfile?.activityStartedAt;

  /// Clears all in-memory presence & typing state immediately and loads the
  /// persisted state belonging to [userId] (never leaking across accounts).
  Future<void> switchAccount(String? userId) async {
    final normalized = userId?.trim();
    final nextId =
        (normalized == null || normalized.isEmpty) ? null : normalized;

    _accountGeneration++;
    final generation = _accountGeneration;

    for (final timer in _typingTimers.values) {
      timer.cancel();
    }
    _typingTimers.clear();
    for (final timer in _onlineStaleTimers.values) {
      timer.cancel();
    }
    _onlineStaleTimers.clear();
    _typingByRoom.clear();
    _profiles.clear();
    _lastSeenPrivacy = LastSeenPrivacy.everybody;
    _accountId = nextId;
    _accountKey = nextId == null ? 'anon' : sanitizePresenceAccountKey(nextId);

    _safeNotify();

    if (nextId == null) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_prefsPrefix$_accountKey');
      if (raw == null || raw.isEmpty) return;
      if (_disposed || generation != _accountGeneration) return;

      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;

      final privacyName = decoded['lastSeenPrivacy'];
      if (privacyName is String) {
        _lastSeenPrivacy = LastSeenPrivacy.values.firstWhere(
          (e) => e.name == privacyName,
          orElse: () => LastSeenPrivacy.everybody,
        );
      }

      final ownRaw = decoded['myProfile'];
      final own = UserPresenceInfo.fromJson(ownRaw);
      if (own != null) {
        _profiles[nextId] = own.copyWith(userId: nextId);
      }

      final cachedRaw = decoded['cachedProfiles'];
      if (cachedRaw is Map) {
        for (final entry in cachedRaw.entries) {
          final parsed = UserPresenceInfo.fromJson(entry.value);
          if (parsed != null && parsed.userId != nextId) {
            _profiles[parsed.userId] = parsed;
          }
        }
      }

      _safeNotify();
    } catch (_) {
      // Safe fallback when SharedPreferences is unavailable (e.g. tests).
    }
  }

  /// Updates live presence/profile fields for [userId], merging onto any
  /// existing record. Set [persist] to `true` to cache bio/status/activity
  /// locally for the active account.
  void updatePresence({
    required String userId,
    OnlineState? state,
    DateTime? lastActiveAt,
    bool clearLastActiveAt = false,
    String? statusEmoji,
    String? statusText,
    bool clearStatusText = false,
    String? bio,
    ActivityKind? activityKind,
    String? activityTitle,
    String? activityDetail,
    DateTime? activityStartedAt,
    bool clearActivityStartedAt = false,
    bool persist = false,
  }) {
    final trimmed = userId.trim();
    if (trimmed.isEmpty) return;

    final existing = _profiles[trimmed] ?? UserPresenceInfo(userId: trimmed);
    final effectiveStatusText = clearStatusText ? '' : statusText;
    final updated = existing.copyWith(
      state: state,
      lastActiveAt: lastActiveAt,
      clearLastActiveAt: clearLastActiveAt,
      statusEmoji: statusEmoji,
      statusText: effectiveStatusText,
      bio: bio,
      activityKind: activityKind,
      activityTitle: activityTitle,
      activityDetail: activityDetail,
      activityStartedAt: activityStartedAt,
      clearActivityStartedAt: clearActivityStartedAt,
    );

    if (state != null) {
      _onlineStaleTimers.remove(trimmed)?.cancel();
      if (state == OnlineState.online && trimmed != _accountId) {
        _onlineStaleTimers[trimmed] = Timer(onlineStaleTtl, () {
          _onlineStaleTimers.remove(trimmed);
          final cur = _profiles[trimmed];
          if (cur == null || cur.state != OnlineState.online) return;
          _profiles[trimmed] = cur.copyWith(
            state: OnlineState.offline,
            lastActiveAt: cur.lastActiveAt ?? _clock(),
          );
          _safeNotify();
        });
      }
    }

    if (updated == existing && _profiles.containsKey(trimmed)) {
      return;
    }

    _profiles[trimmed] = updated;
    _safeNotify();

    if (persist) {
      unawaited(_persist());
    }
  }

  /// Clears a single user's typing status in [roomId] immediately (e.g., when
  /// they send a message).
  void clearTypingUser(String roomId, String userId) {
    final existing = _typingByRoom[roomId];
    if (existing == null || !existing.contains(userId)) return;
    final remaining = existing.where((id) => id != userId).toList();
    setTypingUsers(roomId, remaining);
  }

  /// Sets the users currently typing in [roomId]. Automatically clears after
  /// [typingExpiry] so stale typing indicators never get stuck.
  void setTypingUsers(String roomId, List<String> userIds) {
    final trimmedRoom = roomId.trim();
    if (trimmedRoom.isEmpty) return;

    _typingTimers.remove(trimmedRoom)?.cancel();

    final seen = <String>{};
    final cleaned = <String>[];
    for (final rawId in userIds) {
      final id = rawId.trim();
      if (id.isNotEmpty && seen.add(id)) {
        cleaned.add(id);
      }
    }

    if (cleaned.isEmpty) {
      final removed = _typingByRoom.remove(trimmedRoom) != null;
      if (removed) _safeNotify();
      return;
    }

    _typingByRoom[trimmedRoom] = List.unmodifiable(cleaned);
    _typingTimers[trimmedRoom] = Timer(typingExpiry, () {
      _typingTimers.remove(trimmedRoom);
      if (_typingByRoom.remove(trimmedRoom) != null) {
        _safeNotify();
      }
    });
    _safeNotify();
  }

  /// Returns the currently typing user IDs for [roomId].
  List<String> typingUsersForRoom(String roomId) =>
      _typingByRoom[roomId] ?? const [];

  /// Whether [userId] is currently marked online.
  bool isUserOnline(String userId) => _profiles[userId]?.isOnline ?? false;

  /// Returns the known [UserPresenceInfo] for [userId], if any.
  UserPresenceInfo? profileFor(String userId) => _profiles[userId];

  /// Persists the active account's bio text.
  Future<void> setMyBio(String bio) async {
    final id = _accountId;
    if (id == null) return;
    final trimmed = bio.trim();
    final existing = _profiles[id] ?? UserPresenceInfo(userId: id);
    if (existing.bio == trimmed && _profiles.containsKey(id)) return;

    _profiles[id] = existing.copyWith(bio: trimmed);
    _safeNotify();
    await _persist();
  }

  /// Persists the active account's custom status emoji and text.
  Future<void> setMyStatus(String emoji, String text) async {
    final id = _accountId;
    if (id == null) return;
    final cleanEmoji = emoji.trim();
    final cleanText = text.trim();
    final existing = _profiles[id] ?? UserPresenceInfo(userId: id);
    if (existing.statusEmoji == cleanEmoji &&
        existing.statusText == cleanText &&
        _profiles.containsKey(id)) {
      return;
    }

    _profiles[id] = existing.copyWith(
      statusEmoji: cleanEmoji,
      statusText: cleanText,
    );
    _safeNotify();
    await _persist();
  }

  /// Persists the active account's current rich activity.
  Future<void> setMyActivity({
    required ActivityKind kind,
    String title = '',
    String detail = '',
    DateTime? startedAt,
  }) async {
    final id = _accountId;
    if (id == null) return;
    if (kind == ActivityKind.none) {
      await clearMyActivity();
      return;
    }

    final existing = _profiles[id] ?? UserPresenceInfo(userId: id);
    final effectiveStartedAt = startedAt ?? _clock();
    _profiles[id] = existing.copyWith(
      activityKind: kind,
      activityTitle: title.trim(),
      activityDetail: detail.trim(),
      activityStartedAt: effectiveStartedAt,
    );
    _safeNotify();
    await _persist();
  }

  /// Clears the active account's current rich activity.
  Future<void> clearMyActivity() async {
    final id = _accountId;
    if (id == null) return;
    final existing = _profiles[id];
    if (existing == null ||
        (existing.activityKind == ActivityKind.none &&
            existing.activityTitle.isEmpty &&
            existing.activityDetail.isEmpty &&
            existing.activityStartedAt == null)) {
      return;
    }

    _profiles[id] = existing.copyWith(
      activityKind: ActivityKind.none,
      activityTitle: '',
      activityDetail: '',
      clearActivityStartedAt: true,
    );
    _safeNotify();
    await _persist();
  }

  /// Persists the active account's last-seen privacy preference.
  Future<void> setLastSeenPrivacy(LastSeenPrivacy privacy) async {
    if (_accountId == null) return;
    if (_lastSeenPrivacy == privacy) return;
    _lastSeenPrivacy = privacy;
    _safeNotify();
    await _persist();
  }

  Future<void> _persist() async {
    final id = _accountId;
    if (id == null) return;
    final key = '$_prefsPrefix$_accountKey';
    final own = _profiles[id];

    final cachedProfiles = <String, dynamic>{};
    for (final entry in _profiles.entries) {
      if (entry.key == id) continue;
      final info = entry.value;
      if (info.hasBio || info.hasStatus || info.hasActivity) {
        cachedProfiles[entry.key] = info.toJson();
      }
    }

    final payload = jsonEncode({
      'lastSeenPrivacy': _lastSeenPrivacy.name,
      if (own != null) 'myProfile': own.toJson(),
      if (cachedProfiles.isNotEmpty) 'cachedProfiles': cachedProfiles,
    });

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, payload);
    } catch (_) {
      // Safe fallback when SharedPreferences is unavailable (e.g. tests).
    }
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final timer in _typingTimers.values) {
      timer.cancel();
    }
    _typingTimers.clear();
    for (final timer in _onlineStaleTimers.values) {
      timer.cancel();
    }
    _onlineStaleTimers.clear();
    _typingByRoom.clear();
    super.dispose();
  }
}

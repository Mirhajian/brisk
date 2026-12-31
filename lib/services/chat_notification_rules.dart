import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Per-room notification level for Brisk chats.
enum ChatNotifyLevel {
  all,
  mentionsOnly,
  muted;

  static ChatNotifyLevel fromName(String? raw) {
    final normalized = (raw ?? '').trim();
    for (final value in ChatNotifyLevel.values) {
      if (value.name == normalized) return value;
    }
    return ChatNotifyLevel.all;
  }
}

/// Canonical Matrix push-rule kind corresponding to [ChatNotifyLevel], aligned
/// with `matrix-sdk`'s `RoomNotificationMode` for Rust sync.
enum MatrixPushRuleKind {
  allMessages(
    wireValue: 'all_messages',
    matrixRuleKind: 'room',
    suppressesNotify: false,
  ),
  mentionsAndKeywordsOnly(
    wireValue: 'mentions_and_keywords_only',
    matrixRuleKind: 'room',
    suppressesNotify: true,
  ),
  mute(
    wireValue: 'mute',
    matrixRuleKind: 'override',
    suppressesNotify: true,
  );

  const MatrixPushRuleKind({
    required this.wireValue,
    required this.matrixRuleKind,
    required this.suppressesNotify,
  });

  /// Stable wire string passed across the Rust FFI bridge.
  final String wireValue;

  /// Matrix Client-Server push-rule scope (`room` or `override`).
  final String matrixRuleKind;

  /// Whether standard non-mention room messages should omit `notify`.
  final bool suppressesNotify;
}

/// Pure mapper from [ChatNotifyLevel] to [MatrixPushRuleKind] for Rust Matrix
/// push-rule synchronization.
MatrixPushRuleKind mapLevelToMatrixPushRuleKind(ChatNotifyLevel level) {
  return switch (level) {
    ChatNotifyLevel.all => MatrixPushRuleKind.allMessages,
    ChatNotifyLevel.mentionsOnly => MatrixPushRuleKind.mentionsAndKeywordsOnly,
    ChatNotifyLevel.muted => MatrixPushRuleKind.mute,
  };
}

/// Granular notification rule for a single chat room.
@immutable
class ChatNotificationRule {
  const ChatNotificationRule({
    required this.level,
    this.mutedUntilMs,
  });

  /// Notify for all messages in this room.
  static const ChatNotificationRule all = ChatNotificationRule(
    level: ChatNotifyLevel.all,
  );

  /// Notify only when the user is explicitly mentioned.
  static const ChatNotificationRule mentionsOnly = ChatNotificationRule(
    level: ChatNotifyLevel.mentionsOnly,
  );

  /// Suppress all notifications indefinitely until unmuted.
  static const ChatNotificationRule muteForever = ChatNotificationRule(
    level: ChatNotifyLevel.muted,
  );

  /// Mute for an arbitrary [duration] relative to [now].
  static ChatNotificationRule muteFor(Duration duration, {DateTime? now}) {
    final base = now ?? DateTime.now();
    final safeMs = duration.inMilliseconds < 0 ? 0 : duration.inMilliseconds;
    return ChatNotificationRule(
      level: ChatNotifyLevel.muted,
      mutedUntilMs: base.millisecondsSinceEpoch + safeMs,
    );
  }

  /// Preset: mute for 1 hour.
  static ChatNotificationRule mute1Hour({DateTime? now}) =>
      muteFor(const Duration(hours: 1), now: now);

  /// Preset: mute for 8 hours.
  static ChatNotificationRule mute8Hours({DateTime? now}) =>
      muteFor(const Duration(hours: 8), now: now);

  /// Preset: mute for 24 hours.
  static ChatNotificationRule mute24Hours({DateTime? now}) =>
      muteFor(const Duration(hours: 24), now: now);

  final ChatNotifyLevel level;

  /// Epoch milliseconds when a timed mute expires, or `null` when indefinite
  /// or when [level] is not [ChatNotifyLevel.muted].
  final int? mutedUntilMs;

  /// True when this rule is a timed mute that has expired at or before [now].
  bool isTimedMuteExpired(DateTime now) =>
      level == ChatNotifyLevel.muted &&
      mutedUntilMs != null &&
      now.millisecondsSinceEpoch >= mutedUntilMs!;

  /// True when the chat is actively muted at [now]. Auto-expires cleanly once
  /// `now >= mutedUntil`.
  bool isCurrentlyMuted(DateTime now) {
    if (level != ChatNotifyLevel.muted) return false;
    if (mutedUntilMs == null) return true;
    return now.millisecondsSinceEpoch < mutedUntilMs!;
  }

  /// True when muted indefinitely (`muted` with no expiry timestamp).
  bool get isMutedForever =>
      level == ChatNotifyLevel.muted && mutedUntilMs == null;

  /// Returns the effective [ChatNotifyLevel] at [now], automatically reverting
  /// expired timed mutes back to [ChatNotifyLevel.all].
  ChatNotifyLevel effectiveLevel(DateTime now) {
    if (isTimedMuteExpired(now)) return ChatNotifyLevel.all;
    return level;
  }

  /// Returns the positive remaining duration of an active timed mute at [now],
  /// or `null` if not timed-muted or already expired.
  Duration? remainingMuteDuration(DateTime now) {
    if (level != ChatNotifyLevel.muted || mutedUntilMs == null) return null;
    final deltaMs = mutedUntilMs! - now.millisecondsSinceEpoch;
    if (deltaMs <= 0) return null;
    return Duration(milliseconds: deltaMs);
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'level': level.name,
        if (level == ChatNotifyLevel.muted && mutedUntilMs != null)
          'mutedUntilMs': mutedUntilMs,
      };

  static ChatNotificationRule fromJson(Map<String, dynamic> json) {
    final level = ChatNotifyLevel.fromName(json['level'] as String?);
    final rawUntil = json['mutedUntilMs'];
    final untilMs = level == ChatNotifyLevel.muted && rawUntil is num
        ? rawUntil.toInt()
        : null;
    return ChatNotificationRule(level: level, mutedUntilMs: untilMs);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatNotificationRule &&
          level == other.level &&
          mutedUntilMs == other.mutedUntilMs;

  @override
  int get hashCode => Object.hash(level, mutedUntilMs);

  @override
  String toString() =>
      'ChatNotificationRule(level: ${level.name}, mutedUntilMs: $mutedUntilMs)';
}

/// Pure notification decision function respecting timed mute expiry and
/// mentions-only filtering.
bool shouldNotify({
  required ChatNotificationRule rule,
  required DateTime now,
  required bool isMention,
  bool isDirect = false,
  bool isEncrypted = false,
}) {
  final effective = rule.effectiveLevel(now);
  return switch (effective) {
    ChatNotifyLevel.muted => false,
    ChatNotifyLevel.mentionsOnly => isMention,
    ChatNotifyLevel.all => true,
  };
}

/// Strictly per-account [SharedPreferences] store for granular room notification
/// rules (`(accountUserId, roomId) -> ChatNotificationRule`).
///
/// Respects multi-account isolation (`BUG-A2-03`): every account is stored
/// under its own encoded `accountUserId` namespace so muting a room in Account
/// A can never leak into Account B.
class PerAccountChatNotificationStore {
  PerAccountChatNotificationStore({
    Future<SharedPreferences> Function()? prefsProvider,
  }) : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _prefsProvider;

  static String storageKeyFor(String accountUserId) =>
      'brisk.chat_notif.v1.${Uri.encodeComponent(accountUserId.trim())}.rules';

  Future<SharedPreferences?> _getPrefs() async {
    try {
      return await _prefsProvider();
    } catch (_) {
      return null;
    }
  }

  /// Loads all persisted room rules for [accountUserId].
  ///
  /// When [now] is provided and [pruneExpired] is true, expired timed mutes
  /// are omitted from the returned map.
  Future<Map<String, ChatNotificationRule>> loadForAccount(
    String accountUserId, {
    DateTime? now,
    bool pruneExpired = false,
  }) async {
    final trimmed = accountUserId.trim();
    if (trimmed.isEmpty) return <String, ChatNotificationRule>{};
    final prefs = await _getPrefs();
    if (prefs == null) return <String, ChatNotificationRule>{};

    final raw = prefs.getString(storageKeyFor(trimmed));
    if (raw == null || raw.isEmpty) return <String, ChatNotificationRule>{};

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, ChatNotificationRule>{};
      final out = <String, ChatNotificationRule>{};
      for (final entry in decoded.entries) {
        final roomId = entry.key.toString().trim();
        if (roomId.isEmpty || entry.value is! Map) continue;
        final rule = ChatNotificationRule.fromJson(
          Map<String, dynamic>.from(entry.value as Map),
        );
        if (rule == ChatNotificationRule.all) continue;
        if (pruneExpired && now != null && rule.isTimedMuteExpired(now)) {
          continue;
        }
        out[roomId] = rule;
      }
      return out;
    } catch (_) {
      return <String, ChatNotificationRule>{};
    }
  }

  /// Returns the rule for `(accountUserId, roomId)`, defaulting to
  /// [ChatNotificationRule.all].
  Future<ChatNotificationRule> getRule(
    String accountUserId,
    String roomId,
  ) async {
    final trimmedRoom = roomId.trim();
    if (trimmedRoom.isEmpty) return ChatNotificationRule.all;
    final allRules = await loadForAccount(accountUserId);
    return allRules[trimmedRoom] ?? ChatNotificationRule.all;
  }

  /// Persists [rule] for `(accountUserId, roomId)`. Setting
  /// [ChatNotificationRule.all] removes the custom override for [roomId].
  Future<void> setRule(
    String accountUserId,
    String roomId,
    ChatNotificationRule rule,
  ) async {
    final trimmedAccount = accountUserId.trim();
    final trimmedRoom = roomId.trim();
    if (trimmedAccount.isEmpty || trimmedRoom.isEmpty) return;

    final prefs = await _getPrefs();
    if (prefs == null) return;

    final current = await loadForAccount(trimmedAccount);
    if (rule == ChatNotificationRule.all) {
      current.remove(trimmedRoom);
    } else {
      current[trimmedRoom] = rule;
    }

    final key = storageKeyFor(trimmedAccount);
    if (current.isEmpty) {
      await prefs.remove(key);
      return;
    }

    final encoded = jsonEncode(<String, dynamic>{
      for (final e in current.entries) e.key: e.value.toJson(),
    });
    await prefs.setString(key, encoded);
  }

  /// Removes all stored notification rules for [accountUserId] only, leaving
  /// every other account completely untouched.
  Future<void> clearAccount(String accountUserId) async {
    final trimmed = accountUserId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.remove(storageKeyFor(trimmed));
  }
}

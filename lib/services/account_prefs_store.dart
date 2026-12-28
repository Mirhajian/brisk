import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// Per-account room/folder preference snapshot loaded from [AccountPrefsStore].
class AccountPrefs {
  const AccountPrefs({
    required this.mutedRoomIds,
    required this.pinnedRoomIds,
    required this.visibleFolders,
    this.pendingPinOps = const {},
    this.pinsTagMigrated = false,
  });

  factory AccountPrefs.defaults() => AccountPrefs(
        mutedRoomIds: const {},
        pinnedRoomIds: const {},
        visibleFolders: Set<ChatFolder>.of(ChatFolder.values),
        pendingPinOps: const {},
        pinsTagMigrated: false,
      );

  final Set<String> mutedRoomIds;
  final Set<String> pinnedRoomIds;
  final Set<ChatFolder> visibleFolders;
  final Map<String, bool> pendingPinOps;
  final bool pinsTagMigrated;
}

/// Per-account [SharedPreferences] store for muted rooms, pinned rooms, and
/// visible chat folders.
///
/// Legacy global keys (`muted_rooms`, `pinned_rooms`, `visible_folders`) are
/// copied once into each existing account's namespace and are **never** deleted
/// or mutated, so reverting to an earlier app build preserves original settings.
class AccountPrefsStore {
  AccountPrefsStore({
    Future<SharedPreferences> Function()? prefsProvider,
  }) : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  static const String legacyMutedRoomsKey = 'muted_rooms';
  static const String legacyPinnedRoomsKey = 'pinned_rooms';
  static const String legacyVisibleFoldersKey = 'visible_folders';

  static const String migrationDoneKey = 'brisk.account_prefs.migration_v1_done';

  final Future<SharedPreferences> Function() _prefsProvider;

  static String _encoded(String userId) => Uri.encodeComponent(userId.trim());

  static String mutedRoomsKeyFor(String userId) =>
      'brisk.acct_prefs.v1.${_encoded(userId)}.muted_rooms';

  static String pinnedRoomsKeyFor(String userId) =>
      'brisk.acct_prefs.v1.${_encoded(userId)}.pinned_rooms';

  static String visibleFoldersKeyFor(String userId) =>
      'brisk.acct_prefs.v1.${_encoded(userId)}.visible_folders';

  static String pendingPinOpsKeyFor(String userId) =>
      'brisk.acct_prefs.v1.${_encoded(userId)}.pending_pin_ops';

  static String pinsTagMigratedKeyFor(String userId) =>
      'brisk.acct_prefs.v1.${_encoded(userId)}.pins_tag_migrated';

  Future<SharedPreferences?> _getPrefs() async {
    try {
      return await _prefsProvider();
    } catch (_) {
      // Tests without a platform channel ignore preferences safely.
      return null;
    }
  }

  /// Copies legacy global preference keys into each existing account once.
  ///
  /// Interrupt-safe and idempotent: each per-account key is written only when
  /// absent, legacy global keys are never deleted or modified, and the sentinel
  /// flag is set only after every account succeeds.
  Future<void> migrateLegacyIfNeeded({
    required Iterable<String> existingAccountIds,
  }) async {
    final prefs = await _getPrefs();
    if (prefs == null) return;
    if (prefs.getBool(migrationDoneKey) == true) return;

    final legacyMuted = prefs.getStringList(legacyMutedRoomsKey);
    final legacyPinned = prefs.getStringList(legacyPinnedRoomsKey);
    final legacyFolders = prefs.getStringList(legacyVisibleFoldersKey);

    final accountIds = existingAccountIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet();

    for (final userId in accountIds) {
      final mutedKey = mutedRoomsKeyFor(userId);
      if (legacyMuted != null && !prefs.containsKey(mutedKey)) {
        final ok = await prefs.setStringList(mutedKey, List<String>.of(legacyMuted));
        if (!ok) {
          throw StateError('Failed to migrate muted_rooms for $userId');
        }
      }

      final pinnedKey = pinnedRoomsKeyFor(userId);
      if (legacyPinned != null && !prefs.containsKey(pinnedKey)) {
        final ok = await prefs.setStringList(pinnedKey, List<String>.of(legacyPinned));
        if (!ok) {
          throw StateError('Failed to migrate pinned_rooms for $userId');
        }
      }

      final foldersKey = visibleFoldersKeyFor(userId);
      if (legacyFolders != null && !prefs.containsKey(foldersKey)) {
        final ok = await prefs.setStringList(foldersKey, List<String>.of(legacyFolders));
        if (!ok) {
          throw StateError('Failed to migrate visible_folders for $userId');
        }
      }
    }

    final marked = await prefs.setBool(migrationDoneKey, true);
    if (!marked) {
      throw StateError('Failed to persist account prefs migration sentinel');
    }
  }

  /// Loads preferences for [userId], returning clean empty/default values for
  /// accounts with no stored keys.
  Future<AccountPrefs> loadForAccount(String userId) async {
    final trimmed = userId.trim();
    if (trimmed.isEmpty) return AccountPrefs.defaults();
    final prefs = await _getPrefs();
    if (prefs == null) return AccountPrefs.defaults();

    final muted = prefs.getStringList(mutedRoomsKeyFor(trimmed));
    final pinned = prefs.getStringList(pinnedRoomsKeyFor(trimmed));
    final rawFolders = prefs.getStringList(visibleFoldersKeyFor(trimmed));

    final folders = <ChatFolder>{};
    if (rawFolders != null && rawFolders.isNotEmpty) {
      folders.add(ChatFolder.all);
      for (final name in rawFolders) {
        for (final folder in ChatFolder.values) {
          if (folder.name == name) folders.add(folder);
        }
      }
    } else {
      folders.addAll(ChatFolder.values);
    }

    final rawPending = prefs.getStringList(pendingPinOpsKeyFor(trimmed));
    final pendingPinOps = <String, bool>{};
    if (rawPending != null) {
      for (final entry in rawPending) {
        if (entry.startsWith('+')) {
          pendingPinOps[entry.substring(1)] = true;
        } else if (entry.startsWith('-')) {
          pendingPinOps[entry.substring(1)] = false;
        }
      }
    }
    final pinsTagMigrated = prefs.getBool(pinsTagMigratedKeyFor(trimmed)) ?? false;

    return AccountPrefs(
      mutedRoomIds: muted == null ? <String>{} : muted.toSet(),
      pinnedRoomIds: pinned == null ? <String>{} : pinned.toSet(),
      visibleFolders: folders,
      pendingPinOps: pendingPinOps,
      pinsTagMigrated: pinsTagMigrated,
    );
  }

  Future<void> savePendingPinOps(String userId, Map<String, bool> ops) async {
    final trimmed = userId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _getPrefs();
    if (prefs == null) return;
    final encoded = ops.entries
        .map((e) => '${e.value ? '+' : '-'}${e.key}')
        .toList();
    await prefs.setStringList(pendingPinOpsKeyFor(trimmed), encoded);
  }

  Future<void> savePinsTagMigrated(String userId, bool migrated) async {
    final trimmed = userId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.setBool(pinsTagMigratedKeyFor(trimmed), migrated);
  }

  Future<void> saveMutedRooms(String userId, Iterable<String> roomIds) async {
    final trimmed = userId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.setStringList(mutedRoomsKeyFor(trimmed), roomIds.toSet().toList());
  }

  Future<void> savePinnedRooms(String userId, Iterable<String> roomIds) async {
    final trimmed = userId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.setStringList(pinnedRoomsKeyFor(trimmed), roomIds.toSet().toList());
  }

  Future<void> saveVisibleFolders(
    String userId,
    Iterable<ChatFolder> folders,
  ) async {
    final trimmed = userId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _getPrefs();
    if (prefs == null) return;
    final normalized = <ChatFolder>{ChatFolder.all, ...folders};
    await prefs.setStringList(
      visibleFoldersKeyFor(trimmed),
      normalized.map((f) => f.name).toList(),
    );
  }

  /// Removes only [userId]'s three per-account keys, leaving other accounts
  /// and legacy global keys untouched.
  Future<void> removeAccount(String userId) async {
    final trimmed = userId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.remove(mutedRoomsKeyFor(trimmed));
    await prefs.remove(pinnedRoomsKeyFor(trimmed));
    await prefs.remove(visibleFoldersKeyFor(trimmed));
    await prefs.remove(pendingPinOpsKeyFor(trimmed));
    await prefs.remove(pinsTagMigratedKeyFor(trimmed));
  }
}

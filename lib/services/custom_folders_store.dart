import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Supported icon keys for user-created [CustomChatFolder] tabs.
const List<String> kCustomFolderIconKeys = <String>[
  'folder',
  'work',
  'star',
  'heart',
  'users',
  'bookmark',
  'sparkles',
  'layers',
];

/// A user-defined chat folder containing a set of assigned Matrix room IDs.
@immutable
class CustomChatFolder {
  CustomChatFolder({
    required this.id,
    required this.name,
    this.iconKey = 'folder',
    Set<String> roomIds = const <String>{},
  }) : roomIds = Set<String>.unmodifiable(
          roomIds.map((r) => r.trim()).where((r) => r.isNotEmpty),
        );

  final String id;
  final String name;
  final String iconKey;
  final Set<String> roomIds;

  bool containsRoom(String roomId) => roomIds.contains(roomId);

  CustomChatFolder copyWith({
    String? id,
    String? name,
    String? iconKey,
    Set<String>? roomIds,
  }) =>
      CustomChatFolder(
        id: id ?? this.id,
        name: name ?? this.name,
        iconKey: iconKey ?? this.iconKey,
        roomIds: roomIds ?? this.roomIds,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'iconKey': iconKey,
        'roomIds': roomIds.toList(growable: false),
      };

  static CustomChatFolder? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawId = raw['id'];
    final rawName = raw['name'];
    if (rawId is! String || rawName is! String) return null;
    final id = rawId.trim();
    final name = rawName.trim();
    if (id.isEmpty || name.isEmpty) return null;

    final rawIcon = raw['iconKey'];
    final iconKey =
        rawIcon is String && kCustomFolderIconKeys.contains(rawIcon.trim())
            ? rawIcon.trim()
            : 'folder';

    final rawRooms = raw['roomIds'];
    final rooms = <String>{};
    if (rawRooms is List) {
      for (final item in rawRooms) {
        if (item is String && item.trim().isNotEmpty) {
          rooms.add(item.trim());
        }
      }
    }

    return CustomChatFolder(
      id: id,
      name: name,
      iconKey: iconKey,
      roomIds: rooms,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CustomChatFolder &&
      other.id == id &&
      other.name == name &&
      other.iconKey == iconKey &&
      setEquals(other.roomIds, roomIds);

  @override
  int get hashCode =>
      Object.hash(id, name, iconKey, Object.hashAllUnordered(roomIds));
}

/// Per-account [SharedPreferences] store for user-defined [CustomChatFolder]s.
///
/// Strictly isolated per `accountUserId` so switching or removing an account
/// never leaks or mutates another account's folders.
class CustomFoldersStore extends ChangeNotifier {
  CustomFoldersStore({
    Future<SharedPreferences> Function()? prefsProvider,
  }) : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  static const int maxFolderNameLength = 40;
  static const int maxFoldersPerAccount = 24;

  static String _encodedAccount(String accountUserId) =>
      Uri.encodeComponent(accountUserId.trim());

  static String storageKeyFor(String accountUserId) =>
      'brisk.acct_prefs.v1.${_encodedAccount(accountUserId)}.custom_folders';

  final Future<SharedPreferences> Function() _prefsProvider;
  final List<CustomChatFolder> _folders = <CustomChatFolder>[];
  String _activeAccountId = '';
  int _idSequence = 0;

  String get activeAccountId => _activeAccountId;
  List<CustomChatFolder> get folders =>
      List<CustomChatFolder>.unmodifiable(_folders);

  CustomChatFolder? folderById(String folderId) {
    for (final folder in _folders) {
      if (folder.id == folderId) return folder;
    }
    return null;
  }

  Future<SharedPreferences?> _getPrefs() async {
    try {
      return await _prefsProvider();
    } catch (_) {
      return null;
    }
  }

  /// Loads custom chat folders for [accountUserId].
  Future<List<CustomChatFolder>> loadForAccount(String accountUserId) async {
    final trimmed = accountUserId.trim();
    _activeAccountId = trimmed;
    _folders.clear();

    if (trimmed.isEmpty) {
      notifyListeners();
      return folders;
    }

    final prefs = await _getPrefs();
    if (prefs == null) {
      notifyListeners();
      return folders;
    }

    final rawJson = prefs.getString(storageKeyFor(trimmed));
    if (rawJson != null && rawJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is List) {
          final seenIds = <String>{};
          for (final item in decoded) {
            final parsed = CustomChatFolder.fromJson(item);
            if (parsed != null && seenIds.add(parsed.id)) {
              _folders.add(parsed);
            }
          }
        }
      } catch (_) {
        // Ignore corrupted preference payload safely.
      }
    }

    notifyListeners();
    return folders;
  }

  /// Creates and persists a new custom chat folder for the active account.
  Future<CustomChatFolder> createFolder({
    required String name,
    String iconKey = 'folder',
    Set<String> roomIds = const <String>{},
    String? accountUserId,
  }) async {
    final cleanName = _normalizeName(name);
    if (cleanName.isEmpty) {
      throw ArgumentError('Folder name must not be empty.');
    }
    final safeIcon =
        kCustomFolderIconKeys.contains(iconKey) ? iconKey : 'folder';
    final target = (accountUserId ?? _activeAccountId).trim();

    if (target.isNotEmpty && target != _activeAccountId) {
      await loadForAccount(target);
    }

    _idSequence++;
    final id = 'folder_${DateTime.now().microsecondsSinceEpoch}_$_idSequence';
    final created = CustomChatFolder(
      id: id,
      name: cleanName,
      iconKey: safeIcon,
      roomIds: roomIds,
    );

    if (_folders.length >= maxFoldersPerAccount) {
      throw StateError(
        'Maximum of $maxFoldersPerAccount custom folders reached.',
      );
    }

    _folders.add(created);
    await _persistActive();
    notifyListeners();
    return created;
  }

  /// Updates an existing custom folder by [folder.id] (or adds it if missing).
  Future<void> upsertFolder(
    CustomChatFolder folder, {
    String? accountUserId,
  }) async {
    final cleanName = _normalizeName(folder.name);
    if (cleanName.isEmpty || folder.id.trim().isEmpty) return;

    final target = (accountUserId ?? _activeAccountId).trim();
    if (target.isNotEmpty && target != _activeAccountId) {
      await loadForAccount(target);
    }

    final normalized = folder.copyWith(
      id: folder.id.trim(),
      name: cleanName,
      iconKey: kCustomFolderIconKeys.contains(folder.iconKey)
          ? folder.iconKey
          : 'folder',
    );
    final idx = _folders.indexWhere((f) => f.id == normalized.id);
    if (idx >= 0) {
      _folders[idx] = normalized;
    } else if (_folders.length < maxFoldersPerAccount) {
      _folders.add(normalized);
    }
    await _persistActive();
    notifyListeners();
  }

  /// Deletes the folder matching [folderId].
  Future<bool> deleteFolder(
    String folderId, {
    String? accountUserId,
  }) async {
    final target = (accountUserId ?? _activeAccountId).trim();
    if (target.isNotEmpty && target != _activeAccountId) {
      await loadForAccount(target);
    }
    final before = _folders.length;
    _folders.removeWhere((f) => f.id == folderId);
    if (_folders.length == before) return false;
    await _persistActive();
    notifyListeners();
    return true;
  }

  /// Adds or removes [roomId] from [folderId].
  Future<void> setRoomMembership(
    String folderId,
    String roomId, {
    required bool included,
  }) async {
    final idx = _folders.indexWhere((f) => f.id == folderId);
    if (idx < 0) return;
    final current = _folders[idx];
    final nextRooms = Set<String>.of(current.roomIds);
    if (included) {
      nextRooms.add(roomId.trim());
    } else {
      nextRooms.remove(roomId.trim());
    }
    _folders[idx] = current.copyWith(roomIds: nextRooms);
    await _persistActive();
    notifyListeners();
  }

  /// Removes all persisted custom folders for [accountUserId] only.
  Future<void> removeAccount(String accountUserId) async {
    final trimmed = accountUserId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _getPrefs();
    if (prefs != null) {
      await prefs.remove(storageKeyFor(trimmed));
    }
    if (trimmed == _activeAccountId) {
      _folders.clear();
      notifyListeners();
    }
  }

  Future<void> _persistActive() async {
    if (_activeAccountId.isEmpty) return;
    final prefs = await _getPrefs();
    if (prefs == null) return;
    final encoded = jsonEncode(_folders.map((f) => f.toJson()).toList());
    await prefs.setString(storageKeyFor(_activeAccountId), encoded);
  }

  static String _normalizeName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length <= maxFolderNameLength) return trimmed;
    return trimmed.substring(0, maxFolderNameLength).trimRight();
  }
}

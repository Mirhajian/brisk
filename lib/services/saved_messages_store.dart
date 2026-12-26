import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Category of a locally stored entry in [SavedMessagesStore].
enum SavedItemKind {
  note,
  link,
  code,
  checklist,
  forwarded,
  media,
}

/// A single checkable task inside a [SavedItemKind.checklist] saved item.
@immutable
class SavedChecklistEntry {
  const SavedChecklistEntry({
    required this.id,
    required this.text,
    this.done = false,
  });

  final String id;
  final String text;
  final bool done;

  SavedChecklistEntry copyWith({
    String? id,
    String? text,
    bool? done,
  }) =>
      SavedChecklistEntry(
        id: id ?? this.id,
        text: text ?? this.text,
        done: done ?? this.done,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'done': done,
      };

  static SavedChecklistEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final text = raw['text'];
    final done = raw['done'];
    if (id is! String || id.isEmpty || text is! String) return null;
    return SavedChecklistEntry(
      id: id,
      text: text,
      done: done is bool ? done : false,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SavedChecklistEntry &&
          other.id == id &&
          other.text == text &&
          other.done == done;

  @override
  int get hashCode => Object.hash(id, text, done);
}

/// A saved message, note, link, code snippet, checklist, media, or forwarded item.
@immutable
class SavedMessageItem {
  SavedMessageItem({
    required this.id,
    required this.kind,
    required this.text,
    required this.createdAt,
    List<String> tags = const [],
    this.pinned = false,
    this.reminderAt,
    this.sourceRoom,
    this.sourceSender,
    List<SavedChecklistEntry> checklist = const [],
    this.mediaPath,
    this.mediaFilename,
    this.mediaMimeType,
    this.mediaKind,
    this.compressed = true,
    List<Map<String, String>> mediaItems = const [],
  })  : tags = List.unmodifiable(tags),
        checklist = List.unmodifiable(checklist),
        mediaItems = List.unmodifiable(
          mediaItems.map((entry) => Map<String, String>.unmodifiable(entry)),
        );

  final String id;
  final SavedItemKind kind;
  final String text;
  final DateTime createdAt;
  final List<String> tags;
  final bool pinned;
  final DateTime? reminderAt;
  final String? sourceRoom;
  final String? sourceSender;
  final List<SavedChecklistEntry> checklist;
  final String? mediaPath;
  final String? mediaFilename;
  final String? mediaMimeType;
  final String? mediaKind;
  final bool compressed;
  final List<Map<String, String>> mediaItems;

  bool get hasMedia =>
      (mediaPath != null && mediaPath!.isNotEmpty) || mediaItems.isNotEmpty;

  SavedMessageItem copyWith({
    String? id,
    SavedItemKind? kind,
    String? text,
    DateTime? createdAt,
    List<String>? tags,
    bool? pinned,
    DateTime? reminderAt,
    bool clearReminder = false,
    String? sourceRoom,
    String? sourceSender,
    List<SavedChecklistEntry>? checklist,
    String? mediaPath,
    String? mediaFilename,
    String? mediaMimeType,
    String? mediaKind,
    bool? compressed,
    List<Map<String, String>>? mediaItems,
  }) =>
      SavedMessageItem(
        id: id ?? this.id,
        kind: kind ?? this.kind,
        text: text ?? this.text,
        createdAt: createdAt ?? this.createdAt,
        tags: tags ?? this.tags,
        pinned: pinned ?? this.pinned,
        reminderAt: clearReminder ? null : (reminderAt ?? this.reminderAt),
        sourceRoom: sourceRoom ?? this.sourceRoom,
        sourceSender: sourceSender ?? this.sourceSender,
        checklist: checklist ?? this.checklist,
        mediaPath: mediaPath ?? this.mediaPath,
        mediaFilename: mediaFilename ?? this.mediaFilename,
        mediaMimeType: mediaMimeType ?? this.mediaMimeType,
        mediaKind: mediaKind ?? this.mediaKind,
        compressed: compressed ?? this.compressed,
        mediaItems: mediaItems ?? this.mediaItems,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'text': text,
        'createdAt': createdAt.toIso8601String(),
        'tags': tags,
        'pinned': pinned,
        if (reminderAt != null) 'reminderAt': reminderAt!.toIso8601String(),
        if (sourceRoom != null) 'sourceRoom': sourceRoom,
        if (sourceSender != null) 'sourceSender': sourceSender,
        if (checklist.isNotEmpty)
          'checklist': checklist.map((entry) => entry.toJson()).toList(),
        if (mediaPath != null) 'mediaPath': mediaPath,
        if (mediaFilename != null) 'mediaFilename': mediaFilename,
        if (mediaMimeType != null) 'mediaMimeType': mediaMimeType,
        if (mediaKind != null) 'mediaKind': mediaKind,
        if (hasMedia || !compressed) 'compressed': compressed,
        if (mediaItems.isNotEmpty) 'mediaItems': mediaItems,
      };

  static SavedMessageItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final rawKind = raw['kind'];
    final text = raw['text'];
    final rawCreatedAt = raw['createdAt'];
    if (id is! String || id.isEmpty || text is! String) return null;

    final createdAt =
        rawCreatedAt is String ? DateTime.tryParse(rawCreatedAt) : null;
    if (createdAt == null) return null;

    SavedItemKind kind = SavedItemKind.note;
    if (rawKind is String) {
      for (final value in SavedItemKind.values) {
        if (value.name == rawKind) {
          kind = value;
          break;
        }
      }
    }

    final tags = <String>[];
    final rawTags = raw['tags'];
    if (rawTags is List) {
      for (final tag in rawTags) {
        if (tag is String) {
          final normalized = SavedMessagesStore.normalizeTag(tag);
          if (normalized.isNotEmpty && !tags.contains(normalized)) {
            tags.add(normalized);
          }
        }
      }
    }

    final rawReminder = raw['reminderAt'];
    final reminderAt =
        rawReminder is String ? DateTime.tryParse(rawReminder) : null;

    final sourceRoom =
        raw['sourceRoom'] is String ? raw['sourceRoom'] as String : null;
    final sourceSender =
        raw['sourceSender'] is String ? raw['sourceSender'] as String : null;

    final checklist = <SavedChecklistEntry>[];
    final rawChecklist = raw['checklist'];
    if (rawChecklist is List) {
      for (final entry in rawChecklist) {
        final parsed = SavedChecklistEntry.fromJson(entry);
        if (parsed != null) checklist.add(parsed);
      }
    }

    final mediaPath =
        raw['mediaPath'] is String ? raw['mediaPath'] as String : null;
    final mediaFilename =
        raw['mediaFilename'] is String ? raw['mediaFilename'] as String : null;
    final mediaMimeType =
        raw['mediaMimeType'] is String ? raw['mediaMimeType'] as String : null;
    final mediaKind =
        raw['mediaKind'] is String ? raw['mediaKind'] as String : null;
    final compressed =
        raw['compressed'] is bool ? raw['compressed'] as bool : true;

    final mediaItems = <Map<String, String>>[];
    final rawMediaItems = raw['mediaItems'];
    if (rawMediaItems is List) {
      for (final entry in rawMediaItems) {
        if (entry is! Map) continue;
        final path = entry['path'];
        if (path is! String || path.isEmpty) continue;
        final filename = entry['filename'];
        final mimeType = entry['mimeType'];
        final entryKind = entry['mediaKind'];
        mediaItems.add({
          'path': path,
          'filename': filename is String ? filename : '',
          'mimeType': mimeType is String ? mimeType : '',
          'mediaKind': entryKind is String ? entryKind : 'file',
        });
      }
    }

    return SavedMessageItem(
      id: id,
      kind: kind,
      text: text,
      createdAt: createdAt,
      tags: tags,
      pinned: raw['pinned'] is bool ? raw['pinned'] as bool : false,
      reminderAt: reminderAt,
      sourceRoom: sourceRoom,
      sourceSender: sourceSender,
      checklist: checklist,
      mediaPath: mediaPath,
      mediaFilename: mediaFilename,
      mediaMimeType: mediaMimeType,
      mediaKind: mediaKind,
      compressed: compressed,
      mediaItems: mediaItems,
    );
  }
}

/// Local JSON-backed store for Brisk's Saved Messages vault.
///
/// Persists items per account at
/// `<AppDocuments>/brisk_saved_messages_<sanitized_account_id>.json` by
/// default, or at an explicit [storageFile] for isolated unit tests.
class SavedMessagesStore extends ChangeNotifier {
  SavedMessagesStore({
    this.storageFile,
    String? accountId,
  }) : _accountId = _normalizeAccountId(accountId);

  /// Optional custom file override used in tests or alternate profiles.
  final File? storageFile;

  File? get _explicitFile => storageFile;

  static const String fileName = 'brisk_saved_messages.json';
  static const int _schemaVersion = 1;

  static final RegExp _urlRegex = RegExp(r'https?://[^\s<>()\]"`]+');
  static final RegExp _trailingUrlPunct = RegExp(r'[.,;:!?]+$');
  static final RegExp _hashtagRegex = RegExp(
    r'(?:^|[\s(\[{])#([\p{L}\p{N}_-]+)',
    unicode: true,
  );
  static final RegExp _accountSanitizeRegex = RegExp(r'[^a-zA-Z0-9_-]+');
  static final RegExp _edgeUnderscoreRegex = RegExp(r'^_+|_+$');

  final List<SavedMessageItem> _items = [];
  String? _accountId;
  bool _loaded = false;
  bool _disposed = false;
  int _loadGen = 0;
  int _sequence = 0;
  Future<void> _pendingWrite = Future<void>.value();

  /// Active account identifier scoping this store's persisted file.
  String? get accountId => _accountId;

  /// All items ordered with pinned entries first, then newest first.
  List<SavedMessageItem> get items => List.unmodifiable(_items);

  /// Whether [load] has completed at least once for the current account.
  bool get isLoaded => _loaded;

  /// Normalizes an account ID by trimming whitespace and mapping empty to null.
  static String? _normalizeAccountId(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  /// Sanitizes an account ID so it is safe to embed in a file name.
  static String sanitizeAccountId(String? accountId) {
    final normalized = _normalizeAccountId(accountId);
    if (normalized == null) return 'default';
    final sanitized = normalized
        .replaceAll(_accountSanitizeRegex, '_')
        .replaceAll(_edgeUnderscoreRegex, '');
    return sanitized.isEmpty ? 'default' : sanitized;
  }

  /// Returns the per-account JSON file name for [accountId].
  static String fileNameForAccount(String? accountId) =>
      'brisk_saved_messages_${sanitizeAccountId(accountId)}.json';

  /// Number of pinned items.
  int get pinnedCount => _items.where((item) => item.pinned).length;

  /// Distinct normalized tags sorted alphabetically.
  List<String> get allTags {
    final unique = <String>{};
    for (final item in _items) {
      unique.addAll(item.tags);
    }
    final sorted = unique.toList()..sort();
    return List.unmodifiable(sorted);
  }

  /// Map of normalized tag -> count of items carrying that tag.
  Map<String, int> get tagCounts {
    final counts = <String, int>{};
    for (final item in _items) {
      for (final tag in item.tags) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
    return Map.unmodifiable(counts);
  }

  /// Returns how many items currently match [kind].
  int countForKind(SavedItemKind kind) =>
      _items.where((item) => item.kind == kind).length;

  /// Looks up an item by [id], or returns `null` if missing.
  SavedMessageItem? findById(String id) {
    for (final item in _items) {
      if (item.id == id) return item;
    }
    return null;
  }

  /// Normalizes a single tag: trims whitespace, strips leading `#`, lowercases.
  static String normalizeTag(String raw) {
    var cleaned = raw.trim();
    while (cleaned.startsWith('#')) {
      cleaned = cleaned.substring(1).trimLeft();
    }
    return cleaned.toLowerCase();
  }

  /// Extracts normalized `#hashtags` from [text], ignoring URL fragments.
  static List<String> extractHashtags(String text) {
    final withoutUrls = text.replaceAll(_urlRegex, ' ');
    final tags = <String>[];
    for (final match in _hashtagRegex.allMatches(withoutUrls)) {
      final candidate = match.group(1);
      if (candidate == null) continue;
      final normalized = normalizeTag(candidate);
      if (normalized.isNotEmpty && !tags.contains(normalized)) {
        tags.add(normalized);
      }
    }
    return tags;
  }

  /// Extracts unique `http://` or `https://` URLs from [text].
  static List<String> extractUrls(String text) {
    final urls = <String>[];
    for (final match in _urlRegex.allMatches(text)) {
      final raw = match.group(0);
      if (raw == null) continue;
      final cleaned = raw.replaceAll(_trailingUrlPunct, '');
      if (cleaned.isNotEmpty && !urls.contains(cleaned)) {
        urls.add(cleaned);
      }
    }
    return urls;
  }

  /// Infers the best [SavedItemKind] for free-form text when unspecified.
  static SavedItemKind inferKind(String text) {
    final trimmed = text.trim();
    if (trimmed.startsWith('```') && trimmed.endsWith('```') && trimmed.length > 6) {
      return SavedItemKind.code;
    }
    if (extractUrls(trimmed).isNotEmpty) {
      return SavedItemKind.link;
    }
    return SavedItemKind.note;
  }

  /// Switches the active account scope immediately without leaking items.
  ///
  /// Increments the internal load generation counter so stale async reads from
  /// a previous account can never overwrite the new account's state, clears
  /// in-memory notes immediately, and loads the target account's vault file.
  Future<void> switchAccount(String? userId) async {
    final normalized = _normalizeAccountId(userId);
    _loadGen++;
    _items.clear();
    _accountId = normalized;
    _loaded = false;
    _safeNotify();
    await load();
  }

  /// Clears in-memory items without deleting persisted files on disk.
  void clear() {
    _loadGen++;
    _items.clear();
    _loaded = false;
    _safeNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    _loadGen++;
    _items.clear();
    super.dispose();
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Loads saved items from disk for the active account.
  ///
  /// Missing or malformed files resolve cleanly to an empty store. Stale loads
  /// superseded by [switchAccount], [clear], or [dispose] are discarded.
  Future<void> load() async {
    final gen = ++_loadGen;
    final targetAccount = _accountId;

    try {
      // Wait for any already-captured writes to finish to their own files so
      // rapid A -> B -> A switching reads the latest persisted state for A.
      await _pendingWrite;
      if (gen != _loadGen || _disposed) return;

      final file = await _resolveFile(
        accountId: targetAccount,
        createParent: false,
      );
      if (gen != _loadGen || _disposed) return;

      if (file == null || !await file.exists()) {
        if (gen != _loadGen || _disposed) return;
        _items.clear();
        _loaded = true;
        _safeNotify();
        return;
      }

      final rawContent = await file.readAsString();
      if (gen != _loadGen || _disposed) return;

      if (rawContent.trim().isEmpty) {
        _items.clear();
        _loaded = true;
        _safeNotify();
        return;
      }

      final decoded = jsonDecode(rawContent);
      final rawItems = switch (decoded) {
        Map<String, dynamic> map => map['items'],
        Map map => map['items'],
        List list => list,
        _ => null,
      };

      final parsed = <SavedMessageItem>[];
      if (rawItems is List) {
        for (final entry in rawItems) {
          final item = SavedMessageItem.fromJson(entry);
          if (item != null) parsed.add(item);
        }
      }

      if (gen != _loadGen || _disposed) return;
      _items
        ..clear()
        ..addAll(parsed);
      _sortItems();
    } catch (_) {
      if (gen != _loadGen || _disposed) return;
      _items.clear();
    } finally {
      if (gen == _loadGen && !_disposed) {
        _loaded = true;
        _safeNotify();
      }
    }
  }

  /// Adds a note, code snippet, or link item.
  ///
  /// When [kind] is omitted, URLs are detected as [SavedItemKind.link] and
  /// fenced code blocks as [SavedItemKind.code]. Hashtags in [text] are
  /// extracted automatically unless the resolved kind is [SavedItemKind.code].
  Future<SavedMessageItem> addNote(
    String text, {
    SavedItemKind? kind,
    List<String> tags = const [],
    bool pinned = false,
    DateTime? reminderAt,
    DateTime? createdAt,
  }) async {
    final resolvedKind = kind ?? inferKind(text);
    final mergedTags = _mergeTags(
      explicit: tags,
      text: resolvedKind == SavedItemKind.code ? '' : text,
    );

    final item = SavedMessageItem(
      id: _nextId('item'),
      kind: resolvedKind,
      text: text,
      createdAt: createdAt ?? DateTime.now(),
      tags: mergedTags,
      pinned: pinned,
      reminderAt: reminderAt,
    );

    _items.add(item);
    _sortItems();
    _safeNotify();
    await _persist();
    return item;
  }

  /// Saves a message forwarded from another conversation.
  Future<SavedMessageItem> addForwarded({
    required String text,
    required String sourceSender,
    String? sourceRoom,
    SavedItemKind kind = SavedItemKind.forwarded,
    List<String> tags = const [],
    bool pinned = false,
    DateTime? reminderAt,
    DateTime? createdAt,
  }) async {
    final mergedTags = _mergeTags(
      explicit: tags,
      text: kind == SavedItemKind.code ? '' : text,
    );

    final item = SavedMessageItem(
      id: _nextId('fwd'),
      kind: kind,
      text: text,
      createdAt: createdAt ?? DateTime.now(),
      tags: mergedTags,
      pinned: pinned,
      reminderAt: reminderAt,
      sourceSender: sourceSender.trim().isEmpty ? null : sourceSender.trim(),
      sourceRoom:
          sourceRoom == null || sourceRoom.trim().isEmpty ? null : sourceRoom.trim(),
    );

    _items.add(item);
    _sortItems();
    _safeNotify();
    await _persist();
    return item;
  }

  /// Adds a single saved media item (image, video, or file).
  ///
  /// Stores only [caption].trim() in [SavedMessageItem.text] so filenames never
  /// leak into message captions.
  Future<SavedMessageItem> addMedia({
    required String path,
    required String filename,
    required String mimeType,
    required String mediaKind,
    String caption = '',
    bool compressed = true,
  }) async {
    final cleanCaption = caption.trim();
    final mergedTags = _mergeTags(explicit: const [], text: cleanCaption);
    final item = SavedMessageItem(
      id: _nextId('media'),
      kind: SavedItemKind.media,
      text: cleanCaption,
      createdAt: DateTime.now(),
      tags: mergedTags,
      mediaPath: path,
      mediaFilename: filename,
      mediaMimeType: mimeType,
      mediaKind: mediaKind,
      compressed: compressed,
    );

    _items.add(item);
    _sortItems();
    _safeNotify();
    await _persist();
    return item;
  }

  /// Adds a grouped media album item.
  ///
  /// Stores only [caption].trim() in [SavedMessageItem.text] so filenames never
  /// leak into message captions.
  Future<SavedMessageItem> addMediaAlbum({
    required List<
            ({String path, String filename, String mimeType, String mediaKind})>
        items,
    String caption = '',
    bool compressed = true,
  }) async {
    if (items.isEmpty) {
      throw ArgumentError.value(items, 'items', 'must not be empty');
    }
    final cleanCaption = caption.trim();
    final mergedTags = _mergeTags(explicit: const [], text: cleanCaption);
    final first = items.first;
    final serialized = items
        .map(
          (entry) => <String, String>{
            'path': entry.path,
            'filename': entry.filename,
            'mimeType': entry.mimeType,
            'mediaKind': entry.mediaKind,
          },
        )
        .toList();

    final item = SavedMessageItem(
      id: _nextId('album'),
      kind: SavedItemKind.media,
      text: cleanCaption,
      createdAt: DateTime.now(),
      tags: mergedTags,
      mediaPath: first.path,
      mediaFilename: first.filename,
      mediaMimeType: first.mimeType,
      mediaKind: first.mediaKind,
      compressed: compressed,
      mediaItems: serialized,
    );

    _items.add(item);
    _sortItems();
    _safeNotify();
    await _persist();
    return item;
  }

  /// Adds an interactive checklist saved item.
  Future<SavedMessageItem> addChecklist({
    required String title,
    required List<String> entries,
    List<String> tags = const [],
    bool pinned = false,
    DateTime? reminderAt,
    DateTime? createdAt,
  }) async {
    final checklist = <SavedChecklistEntry>[];
    for (final rawEntry in entries) {
      final trimmed = rawEntry.trim();
      if (trimmed.isEmpty) continue;
      checklist.add(
        SavedChecklistEntry(
          id: _nextId('chk'),
          text: trimmed,
        ),
      );
    }

    final mergedTags = _mergeTags(
      explicit: tags,
      text: [title, ...checklist.map((e) => e.text)].join(' '),
    );

    final item = SavedMessageItem(
      id: _nextId('list'),
      kind: SavedItemKind.checklist,
      text: title.trim(),
      createdAt: createdAt ?? DateTime.now(),
      tags: mergedTags,
      pinned: pinned,
      reminderAt: reminderAt,
      checklist: checklist,
    );

    _items.add(item);
    _sortItems();
    _safeNotify();
    await _persist();
    return item;
  }

  /// Toggles the `done` state of a single entry within a checklist item.
  Future<bool> toggleChecklistItem(String itemId, String entryId) async {
    final index = _items.indexWhere((item) => item.id == itemId);
    if (index == -1) return false;

    final item = _items[index];
    var changed = false;
    final updatedChecklist = item.checklist.map((entry) {
      if (entry.id != entryId) return entry;
      changed = true;
      return entry.copyWith(done: !entry.done);
    }).toList();

    if (!changed) return false;
    _items[index] = item.copyWith(checklist: updatedChecklist);
    _safeNotify();
    await _persist();
    return true;
  }

  /// Updates mutable fields on an existing item.
  ///
  /// When [text] changes and [tags] is omitted, newly typed `#hashtags` are
  /// merged automatically (except for [SavedItemKind.code]).
  Future<bool> updateItem(
    String id, {
    String? text,
    SavedItemKind? kind,
    List<String>? tags,
    bool? pinned,
    DateTime? reminderAt,
    bool clearReminder = false,
    String? sourceRoom,
    String? sourceSender,
    List<SavedChecklistEntry>? checklist,
  }) async {
    final index = _items.indexWhere((item) => item.id == id);
    if (index == -1) return false;

    final current = _items[index];
    final nextKind = kind ?? current.kind;
    final nextText = text ?? current.text;
    final nextChecklist = checklist ?? current.checklist;

    final List<String> nextTags;
    if (tags != null) {
      nextTags = _mergeTags(explicit: tags, text: '');
    } else if (text != null && nextKind != SavedItemKind.code) {
      nextTags = _mergeTags(explicit: current.tags, text: nextText);
    } else {
      nextTags = current.tags;
    }

    _items[index] = current.copyWith(
      text: nextText,
      kind: nextKind,
      tags: nextTags,
      pinned: pinned ?? current.pinned,
      reminderAt: reminderAt,
      clearReminder: clearReminder,
      sourceRoom: sourceRoom,
      sourceSender: sourceSender,
      checklist: nextChecklist,
    );

    _sortItems();
    _safeNotify();
    await _persist();
    return true;
  }

  /// Permanently removes the item with [id].
  Future<bool> deleteItem(String id) async {
    final before = _items.length;
    _items.removeWhere((item) => item.id == id);
    if (_items.length == before) return false;

    _safeNotify();
    await _persist();
    return true;
  }

  /// Re-inserts a previously removed [item] (used for undo actions).
  Future<void> restoreItem(SavedMessageItem item) async {
    if (_items.any((existing) => existing.id == item.id)) return;
    _items.add(item);
    _sortItems();
    _safeNotify();
    await _persist();
  }

  /// Toggles pinned status and floats pinned items to the top.
  Future<bool> togglePin(String id) async {
    final index = _items.indexWhere((item) => item.id == id);
    if (index == -1) return false;

    final current = _items[index];
    _items[index] = current.copyWith(pinned: !current.pinned);
    _sortItems();
    _safeNotify();
    await _persist();
    return true;
  }

  /// Adds a normalized [tag] to the item with [itemId].
  Future<bool> addTag(String itemId, String tag) async {
    final normalized = normalizeTag(tag);
    if (normalized.isEmpty) return false;

    final index = _items.indexWhere((item) => item.id == itemId);
    if (index == -1) return false;

    final current = _items[index];
    if (current.tags.contains(normalized)) return false;

    _items[index] = current.copyWith(tags: [...current.tags, normalized]);
    _safeNotify();
    await _persist();
    return true;
  }

  /// Removes a normalized [tag] from the item with [itemId].
  Future<bool> removeTag(String itemId, String tag) async {
    final normalized = normalizeTag(tag);
    if (normalized.isEmpty) return false;

    final index = _items.indexWhere((item) => item.id == itemId);
    if (index == -1) return false;

    final current = _items[index];
    if (!current.tags.contains(normalized)) return false;

    _items[index] = current.copyWith(
      tags: current.tags.where((existing) => existing != normalized).toList(),
    );
    _safeNotify();
    await _persist();
    return true;
  }

  /// Sets or clears (`reminderAt: null`) the reminder timestamp on an item.
  Future<bool> setReminder(String itemId, DateTime? reminderAt) async {
    final index = _items.indexWhere((item) => item.id == itemId);
    if (index == -1) return false;

    final current = _items[index];
    _items[index] = reminderAt == null
        ? current.copyWith(clearReminder: true)
        : current.copyWith(reminderAt: reminderAt);
    _safeNotify();
    await _persist();
    return true;
  }

  String _nextId(String prefix) {
    _sequence++;
    return '${prefix}_${DateTime.now().microsecondsSinceEpoch}_$_sequence';
  }

  List<String> _mergeTags({
    required List<String> explicit,
    required String text,
  }) {
    final merged = <String>[];
    for (final raw in explicit) {
      final normalized = normalizeTag(raw);
      if (normalized.isNotEmpty && !merged.contains(normalized)) {
        merged.add(normalized);
      }
    }
    if (text.isNotEmpty) {
      for (final extracted in extractHashtags(text)) {
        if (!merged.contains(extracted)) {
          merged.add(extracted);
        }
      }
    }
    return merged;
  }

  void _sortItems() {
    _items.sort((a, b) {
      if (a.pinned != b.pinned) {
        return a.pinned ? -1 : 1;
      }
      final byTime = b.createdAt.compareTo(a.createdAt);
      if (byTime != 0) return byTime;
      return b.id.compareTo(a.id);
    });
  }

  Future<File?> _resolveFile({
    String? accountId,
    required bool createParent,
  }) async {
    final explicit = _explicitFile;
    if (explicit != null) {
      if (createParent && !await explicit.parent.exists()) {
        await explicit.parent.create(recursive: true);
      }
      return explicit;
    }

    try {
      final dir = await getApplicationDocumentsDirectory();
      if (createParent && !await dir.exists()) {
        await dir.create(recursive: true);
      }
      final name = fileNameForAccount(accountId);
      return File('${dir.path}${Platform.pathSeparator}$name');
    } catch (_) {
      return null;
    }
  }

  Future<void> _persist() {
    final snapshotAccount = _accountId;
    final payload = jsonEncode({
      'version': _schemaVersion,
      'accountId': ?snapshotAccount,
      'items': _items.map((item) => item.toJson()).toList(),
    });

    final queued = _pendingWrite.then((_) async {
      try {
        final file = await _resolveFile(
          accountId: snapshotAccount,
          createParent: true,
        );
        if (file == null) return;
        final tempFile = File('${file.path}.tmp');
        await tempFile.writeAsString(payload, flush: true);
        try {
          await tempFile.rename(file.path);
        } catch (_) {
          await file.writeAsString(payload, flush: true);
          if (await tempFile.exists()) {
            await tempFile.delete();
          }
        }
      } catch (_) {
        // Keep in-memory state usable even if storage is unavailable.
      }
    });

    _pendingWrite = queued;
    return queued;
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Direction of a recorded voice or video call.
enum CallDirection { incoming, outgoing }

/// Final outcome of a recorded voice or video call.
enum CallOutcome { answered, missed, declined, cancelled }

/// A single persisted call history record.
@immutable
class CallHistoryEntry {
  const CallHistoryEntry({
    required this.id,
    required this.roomId,
    required this.peerName,
    required this.peerUserId,
    required this.isVideo,
    required this.direction,
    required this.outcome,
    required this.timestampMs,
    this.durationSeconds = 0,
  });

  final String id;
  final String roomId;
  final String peerName;
  final String peerUserId;
  final bool isVideo;
  final CallDirection direction;
  final CallOutcome outcome;
  final int timestampMs;
  final int durationSeconds;

  CallHistoryEntry copyWith({
    String? id,
    String? roomId,
    String? peerName,
    String? peerUserId,
    bool? isVideo,
    CallDirection? direction,
    CallOutcome? outcome,
    int? timestampMs,
    int? durationSeconds,
  }) =>
      CallHistoryEntry(
        id: id ?? this.id,
        roomId: roomId ?? this.roomId,
        peerName: peerName ?? this.peerName,
        peerUserId: peerUserId ?? this.peerUserId,
        isVideo: isVideo ?? this.isVideo,
        direction: direction ?? this.direction,
        outcome: outcome ?? this.outcome,
        timestampMs: timestampMs ?? this.timestampMs,
        durationSeconds: durationSeconds ?? this.durationSeconds,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'roomId': roomId,
        'peerName': peerName,
        'peerUserId': peerUserId,
        'isVideo': isVideo,
        'direction': direction.name,
        'outcome': outcome.name,
        'timestampMs': timestampMs,
        'durationSeconds': durationSeconds,
      };

  factory CallHistoryEntry.fromJson(Map<String, dynamic> json) {
    final directionName = json['direction'];
    final outcomeName = json['outcome'];
    final direction = CallDirection.values.firstWhere(
      (v) => v.name == directionName,
      orElse: () => CallDirection.outgoing,
    );
    final outcome = CallOutcome.values.firstWhere(
      (v) => v.name == outcomeName,
      orElse: () => CallOutcome.missed,
    );
    return CallHistoryEntry(
      id: json['id'] is String ? json['id'] as String : '',
      roomId: json['roomId'] is String ? json['roomId'] as String : '',
      peerName: json['peerName'] is String ? json['peerName'] as String : '',
      peerUserId: json['peerUserId'] is String ? json['peerUserId'] as String : '',
      isVideo: json['isVideo'] == true,
      direction: direction,
      outcome: outcome,
      timestampMs: (json['timestampMs'] as num?)?.toInt() ?? 0,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CallHistoryEntry &&
          other.id == id &&
          other.roomId == roomId &&
          other.peerName == peerName &&
          other.peerUserId == peerUserId &&
          other.isVideo == isVideo &&
          other.direction == direction &&
          other.outcome == outcome &&
          other.timestampMs == timestampMs &&
          other.durationSeconds == durationSeconds;

  @override
  int get hashCode => Object.hash(
        id,
        roomId,
        peerName,
        peerUserId,
        isVideo,
        direction,
        outcome,
        timestampMs,
        durationSeconds,
      );
}

/// Strictly per-account call history store backed by a JSON file.
///
/// Falls back gracefully to in-memory storage when `path_provider` is
/// unavailable (for example in headless unit tests).
class CallHistoryStore extends ChangeNotifier {
  CallHistoryStore({
    String? accountId,
    File? storageFile,
  })  : _accountId = _normalizeAccountId(accountId),
        _explicitFile = storageFile;

  static const int _schemaVersion = 1;
  static const int maxEntries = 500;
  static final RegExp _accountSanitizeRegex = RegExp(r'[^a-zA-Z0-9._-]+');
  static final RegExp _edgeUnderscoreRegex = RegExp(r'^_+|_+$');

  final File? _explicitFile;
  final List<CallHistoryEntry> _entries = [];

  String? _accountId;
  bool _loaded = false;
  bool _disposed = false;
  int _loadGen = 0;
  Future<void> _pendingWrite = Future<void>.value();

  String? get accountId => _accountId;
  bool get isLoaded => _loaded;

  /// All recorded calls ordered **newest first** (`timestampMs` descending).
  List<CallHistoryEntry> get entries => List.unmodifiable(_entries);

  /// Calls for [roomId] ordered **chronologically ascending** (oldest first)
  /// so entries interleave naturally with message timelines.
  List<CallHistoryEntry> entriesForRoom(String roomId) {
    final matches = _entries.where((e) => e.roomId == roomId).toList()
      ..sort((a, b) {
        final byTime = a.timestampMs.compareTo(b.timestampMs);
        if (byTime != 0) return byTime;
        return a.id.compareTo(b.id);
      });
    return List.unmodifiable(matches);
  }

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
      'brisk_call_history_${sanitizeAccountId(accountId)}.json';

  /// Switches the active account scope without leaking entries across accounts.
  Future<void> switchAccount(String? accountId) async {
    final normalized = _normalizeAccountId(accountId);
    _loadGen++;
    _entries.clear();
    _accountId = normalized;
    _loaded = false;
    _safeNotify();
    await _load();
  }

  /// Records [entry], deduplicating by [CallHistoryEntry.id] and capping at
  /// [maxEntries] newest entries.
  Future<void> recordEntry(CallHistoryEntry entry) async {
    if (entry.id.isEmpty) return;
    final existingIdx = _entries.indexWhere((e) => e.id == entry.id);
    if (existingIdx != -1) return;

    _entries.add(entry);
    _sortAndCap();
    _safeNotify();
    await _persist();
  }

  /// Deletes the entry matching [id] from the active account's call history.
  Future<void> deleteEntry(String id) async {
    final before = _entries.length;
    _entries.removeWhere((e) => e.id == id);
    if (_entries.length == before) return;

    _safeNotify();
    await _persist();
  }

  /// Clears all entries for the active account and persists the empty list.
  Future<void> clear() async {
    _entries.clear();
    _safeNotify();
    await _persist();
  }

  @override
  void dispose() {
    _disposed = true;
    _loadGen++;
    super.dispose();
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _sortAndCap() {
    _entries.sort((a, b) {
      final byTime = b.timestampMs.compareTo(a.timestampMs);
      if (byTime != 0) return byTime;
      return b.id.compareTo(a.id);
    });
    if (_entries.length > maxEntries) {
      _entries.removeRange(maxEntries, _entries.length);
    }
  }

  Future<void> _load() async {
    final gen = ++_loadGen;
    final targetAccount = _accountId;

    try {
      await _pendingWrite;
      if (gen != _loadGen || _disposed) return;

      final file = await _resolveFile(
        accountId: targetAccount,
        createParent: false,
      );
      if (gen != _loadGen || _disposed) return;

      if (file == null || !await file.exists()) {
        _loaded = true;
        _safeNotify();
        return;
      }

      final raw = await file.readAsString();
      if (gen != _loadGen || _disposed) return;

      final decoded = jsonDecode(raw);
      final List<dynamic>? rawList;
      if (decoded is Map) {
        final entriesNode = decoded['entries'];
        rawList = entriesNode is List ? entriesNode : null;
      } else if (decoded is List) {
        rawList = decoded;
      } else {
        rawList = null;
      }

      if (rawList != null) {
        final seen = <String>{};
        _entries.clear();
        for (final item in rawList) {
          if (item is! Map) continue;
          final map = Map<String, dynamic>.from(item);
          final entry = CallHistoryEntry.fromJson(map);
          if (entry.id.isEmpty || !seen.add(entry.id)) continue;
          _entries.add(entry);
        }
        _sortAndCap();
      }
    } catch (_) {
      // Malformed file or unavailable storage falls back cleanly to in-memory state.
    }

    if (gen == _loadGen && !_disposed) {
      _loaded = true;
      _safeNotify();
    }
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
      'entries': _entries.map((e) => e.toJson()).toList(),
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

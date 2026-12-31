import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

/// Immutable record of an ephemeral decrypted media file managed by
/// [SecureMediaTempRegistry].
@immutable
class SecureMediaTempEntry {
  const SecureMediaTempEntry({
    required this.accountId,
    required this.roomId,
    required this.filePath,
    required this.createdAt,
  });

  final String accountId;
  final String roomId;
  final String filePath;
  final DateTime createdAt;
}

/// Manages ephemeral plaintext files created ONLY when an OS media player or
/// external viewer (`audioplayers`, `video_player`, `open_filex`, `record`)
/// requires a filesystem path.
///
/// Security contract:
/// - Cached media from encrypted rooms MUST remain encrypted on disk.
/// - Any temporary file materialized for playback/viewing is placed inside a
///   private per-session subdirectory under [Directory.systemTemp] (never in
///   persistent cache or public Downloads), restricted to owner-only
///   permissions (`0700` dir / `0600` file on POSIX, best-effort).
/// - Every created path is tracked by `(accountId, roomId, filePath)`.
/// - Calling [disposeFile], [scrubRoom], [scrubAccount], or [scrubAll]
///   best-effort overwrites the file bytes with zeros and deletes the file
///   immediately on player dispose, room exit, or logout.
class SecureMediaTempRegistry {
  SecureMediaTempRegistry({
    Directory? baseTempDir,
    Future<void> Function(String path, {required bool isDir})?
        restrictPermissions,
    @visibleForTesting void Function(String path, int zeroedByteCount)?
        onScrubbedForTesting,
  })  : _baseTempDir = baseTempDir ?? Directory.systemTemp,
        _restrictPermissions = restrictPermissions,
        _onScrubbedForTesting = onScrubbedForTesting,
        _sessionNonce = _randomHex(12);

  /// Process-wide default registry used by media players and file openers.
  static final SecureMediaTempRegistry instance = SecureMediaTempRegistry();

  final Directory _baseTempDir;
  final Future<void> Function(String path, {required bool isDir})?
      _restrictPermissions;
  final void Function(String path, int zeroedByteCount)? _onScrubbedForTesting;
  final String _sessionNonce;

  final Map<String, SecureMediaTempEntry> _entries =
      <String, SecureMediaTempEntry>{};
  Directory? _sessionDir;

  /// Snapshot of all currently tracked ephemeral temp entries.
  List<SecureMediaTempEntry> get activeEntries =>
      List<SecureMediaTempEntry>.unmodifiable(_entries.values);

  /// Number of tracked ephemeral files currently active.
  int get activeCount => _entries.length;

  /// Whether [path] is currently tracked by this registry.
  bool isTracked(String path) => _entries.containsKey(path);

  /// Path to the private per-session directory under [Directory.systemTemp].
  String get sessionDirectoryPath =>
      '${_baseTempDir.path}${Platform.pathSeparator}brisk_sec_media_$_sessionNonce';

  /// Sanitizes an arbitrary filename (e.g. from a Matrix event) so it can
  /// never perform path traversal (`..`, `/`, `\`, null bytes, control chars)
  /// or produce empty/reserved names.
  static String sanitizeFilename(
    String? rawName, {
    String fallbackBase = 'media',
    String? fallbackExtension,
  }) {
    final fallbackExt = sanitizeExtension(fallbackExtension);
    final raw = (rawName ?? '').trim();
    if (raw.isEmpty) {
      return fallbackExt.isEmpty ? fallbackBase : '$fallbackBase.$fallbackExt';
    }

    // Reject path separators by keeping only the last segment and stripping
    // traversal markers.
    final normalized = raw.replaceAll('\\', '/');
    var leaf = normalized.split('/').last;
    // Strip control characters, null bytes, quotes, and filesystem-unsafe chars.
    leaf = leaf.replaceAll(RegExp(r'[\x00-\x1F\x7F<>:"|?*]'), '_');
    // Collapse consecutive dots so `..` traversal sequences cannot survive.
    leaf = leaf.replaceAll(RegExp(r'\.{2,}'), '.');
    leaf = leaf.replaceAll(RegExp(r'^\.+'), '').trim();

    if (leaf.isEmpty || leaf == '.' || leaf == '..') {
      return fallbackExt.isEmpty ? fallbackBase : '$fallbackBase.$fallbackExt';
    }

    // Clamp overly long filenames while preserving extension.
    const maxLen = 80;
    if (leaf.length > maxLen) {
      final dot = leaf.lastIndexOf('.');
      if (dot > 0 && leaf.length - dot <= 12) {
        final ext = leaf.substring(dot);
        final stem = leaf.substring(0, maxLen - ext.length);
        leaf = '$stem$ext';
      } else {
        leaf = leaf.substring(0, maxLen);
      }
    }

    if (!leaf.contains('.') && fallbackExt.isNotEmpty) {
      return '$leaf.$fallbackExt';
    }
    return leaf;
  }

  /// Sanitizes a file extension to ASCII alphanumerics only (max 10 chars).
  static String sanitizeExtension(String? rawExt) {
    if (rawExt == null) return '';
    final cleaned = rawExt
        .trim()
        .replaceFirst(RegExp(r'^\.+'), '')
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (cleaned.isEmpty) return '';
    return cleaned.length > 10 ? cleaned.substring(0, 10) : cleaned;
  }

  /// Returns `true` when [rawName] contains obvious path-traversal or unsafe
  /// path separator tokens (`..`, `/`, `\`, or NUL byte).
  static bool containsPathTraversal(String rawName) {
    if (rawName.contains('\x00')) return true;
    if (rawName.contains('/') || rawName.contains('\\')) return true;
    if (rawName.contains('..')) return true;
    return false;
  }

  Future<Directory> _ensureSessionDir() async {
    final existing = _sessionDir;
    if (existing != null && await existing.exists()) {
      return existing;
    }
    final dir = Directory(sessionDirectoryPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    await _applyOwnerOnlyPermissions(dir.path, isDir: true);
    _sessionDir = dir;
    return dir;
  }

  Future<void> _applyOwnerOnlyPermissions(
    String targetPath, {
    required bool isDir,
  }) async {
    if (_restrictPermissions != null) {
      try {
        await _restrictPermissions(targetPath, isDir: isDir);
      } catch (_) {
        // Best-effort permission hardening.
      }
      return;
    }
    if (!Platform.isMacOS && !Platform.isLinux && !Platform.isAndroid) {
      return;
    }
    try {
      await Process.run('chmod', <String>[isDir ? '700' : '600', targetPath]);
    } catch (_) {
      // Best-effort: restricted sandboxes or non-POSIX filesystems may disallow chmod.
    }
  }

  /// Allocates and tracks a unique ephemeral file path inside the private
  /// session directory without writing bytes yet (e.g. for `record` output).
  Future<File> allocateEphemeralPath({
    required String accountId,
    required String roomId,
    String? filename,
    String? extension,
  }) async {
    final dir = await _ensureSessionDir();
    final safeLeaf = sanitizeFilename(
      filename,
      fallbackBase: 'media',
      fallbackExtension: extension,
    );
    final uniqueName = '${_randomHex(8)}_$safeLeaf';
    final filePath = '${dir.path}${Platform.pathSeparator}$uniqueName';
    _entries[filePath] = SecureMediaTempEntry(
      accountId: accountId,
      roomId: roomId,
      filePath: filePath,
      createdAt: DateTime.now().toUtc(),
    );
    return File(filePath);
  }

  /// Writes [bytes] into a new owner-only ephemeral file inside the private
  /// session directory and tracks it under `(accountId, roomId, filePath)`.
  Future<File> writeEphemeralBytes({
    required Uint8List bytes,
    required String accountId,
    required String roomId,
    String? filename,
    String? extension,
  }) async {
    final file = await allocateEphemeralPath(
      accountId: accountId,
      roomId: roomId,
      filename: filename,
      extension: extension,
    );
    await file.writeAsBytes(bytes, flush: true);
    await _applyOwnerOnlyPermissions(file.path, isDir: false);
    return file;
  }

  /// Registers an externally created temp path for lifecycle scrubbing.
  void registerTrackedPath({
    required String filePath,
    required String accountId,
    required String roomId,
  }) {
    if (filePath.isEmpty) return;
    _entries[filePath] = SecureMediaTempEntry(
      accountId: accountId,
      roomId: roomId,
      filePath: filePath,
      createdAt: DateTime.now().toUtc(),
    );
  }

  /// Immediately overwrites (best-effort) and deletes a single ephemeral file.
  Future<void> disposeFile(String? path) async {
    if (path == null || path.isEmpty) return;
    _entries.remove(path);
    await _scrubAndDelete(path);
  }

  /// Overwrites and deletes all tracked ephemeral files belonging to [roomId]
  /// (optionally scoped to [accountId]). Returns the number of entries scrubbed.
  Future<int> scrubRoom(String roomId, {String? accountId}) async {
    final matching = _entries.values
        .where(
          (entry) =>
              entry.roomId == roomId &&
              (accountId == null || entry.accountId == accountId),
        )
        .map((e) => e.filePath)
        .toList(growable: false);

    for (final path in matching) {
      _entries.remove(path);
      await _scrubAndDelete(path);
    }
    return matching.length;
  }

  /// Overwrites and deletes all tracked ephemeral files belonging to [accountId]
  /// (e.g. on account logout). Returns the number of entries scrubbed.
  Future<int> scrubAccount(String accountId) async {
    final matching = _entries.values
        .where((entry) => entry.accountId == accountId)
        .map((e) => e.filePath)
        .toList(growable: false);

    for (final path in matching) {
      _entries.remove(path);
      await _scrubAndDelete(path);
    }
    return matching.length;
  }

  /// Overwrites and deletes all tracked ephemeral files across all accounts
  /// and rooms. When [removeSessionDir] is `true`, also removes the private
  /// session directory if empty.
  Future<int> scrubAll({bool removeSessionDir = false}) async {
    final paths = _entries.keys.toList(growable: false);
    _entries.clear();
    for (final path in paths) {
      await _scrubAndDelete(path);
    }
    if (removeSessionDir) {
      final dir = _sessionDir;
      if (dir != null) {
        try {
          if (await dir.exists()) {
            await dir.delete(recursive: true);
          }
        } catch (_) {
          // Best-effort directory cleanup.
        }
        _sessionDir = null;
      }
    }
    return paths.length;
  }

  Future<void> _scrubAndDelete(String path) async {
    final file = File(path);
    try {
      if (!await file.exists()) return;
      final length = await file.length();
      var zeroed = 0;
      if (length > 0) {
        // Best-effort overwrite in 64 KiB zero chunks before unlinking.
        const chunkSize = 64 * 1024;
        final zeros = Uint8List(length < chunkSize ? length : chunkSize);
        final raf = await file.open(mode: FileMode.writeOnly);
        try {
          var remaining = length;
          while (remaining > 0) {
            final toWrite = remaining < zeros.length ? remaining : zeros.length;
            await raf.writeFrom(zeros, 0, toWrite);
            remaining -= toWrite;
            zeroed += toWrite;
          }
          await raf.flush();
        } finally {
          await raf.close();
        }
      }
      _onScrubbedForTesting?.call(path, zeroed);
    } catch (_) {
      // Best-effort zero-overwrite; always proceed to delete.
    }
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Best-effort delete; file may already be gone or locked on Windows.
    }
  }

  static String _randomHex(int byteCount) {
    final rng = Random.secure();
    final buf = StringBuffer();
    for (var i = 0; i < byteCount; i++) {
      buf.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }
}

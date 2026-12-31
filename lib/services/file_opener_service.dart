import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';

import 'secure_media_temp.dart';

/// Outcome of attempting to open a file with the host OS handler.
enum BriskFileOpenStatus {
  opened,
  rejected,
  noAppToOpen,
  permissionDenied,
  fileNotFound,
  error,
}

/// Structured result returned by [BriskFileOpener].
@immutable
class BriskFileOpenResult {
  const BriskFileOpenResult({
    required this.status,
    required this.message,
    this.tempFilePath,
  });

  final BriskFileOpenStatus status;
  final String message;

  /// Ephemeral temp file path tracked in [SecureMediaTempRegistry] when bytes
  /// were materialized for external viewing.
  final String? tempFilePath;

  bool get isSuccess => status == BriskFileOpenStatus.opened;

  /// Returns a localized user-facing message in EN or FA.
  String localizedMessage({required bool isRtl}) {
    return switch (status) {
      BriskFileOpenStatus.opened =>
        isRtl ? 'فایل باز شد.' : 'File opened.',
      BriskFileOpenStatus.rejected => isRtl
          ? 'نام فایل ناامن است و باز نشد.'
          : 'Unsafe filename rejected.',
      BriskFileOpenStatus.noAppToOpen => isRtl
          ? 'برنامه‌ای برای باز کردن این نوع فایل روی دستگاه نصب نیست.'
          : 'No installed app can open this file type.',
      BriskFileOpenStatus.permissionDenied => isRtl
          ? 'دسترسی لازم برای باز کردن فایل وجود ندارد.'
          : 'Permission denied when opening this file.',
      BriskFileOpenStatus.fileNotFound => isRtl
          ? 'فایل مورد نظر پیدا نشد.'
          : 'File could not be found.',
      BriskFileOpenStatus.error => isRtl
          ? 'باز کردن فایل با خطا مواجه شد.'
          : 'Could not open file.',
    };
  }
}

/// Injectable platform opener signature (defaults to [OpenFilex.open]).
typedef OpenFilexInvoker = Future<OpenResult> Function(
  String filePath, {
  String? type,
});

/// Safe wrapper around `open_filex` integrated with [SecureMediaTempRegistry].
///
/// Security rules:
/// - Rejects filenames containing path traversal (`..`, `/`, `\`, NUL bytes).
/// - Sanitizes remaining filesystem-reserved characters before materializing.
/// - For bytes from encrypted rooms (or any in-memory decrypted payload),
///   writes ONLY to an owner-only ephemeral file under [SecureMediaTempRegistry]
///   so logout / room exit / cache clear immediately scrubs plaintext bytes.
class BriskFileOpener {
  BriskFileOpener({
    SecureMediaTempRegistry? tempRegistry,
    OpenFilexInvoker? openInvoker,
  })  : _tempRegistry = tempRegistry ?? SecureMediaTempRegistry.instance,
        _openInvoker = openInvoker ?? _defaultOpen;

  /// Shared default instance.
  static final BriskFileOpener instance = BriskFileOpener();

  final SecureMediaTempRegistry _tempRegistry;
  final OpenFilexInvoker _openInvoker;

  SecureMediaTempRegistry get tempRegistry => _tempRegistry;

  static Future<OpenResult> _defaultOpen(String filePath, {String? type}) {
    return OpenFilex.open(filePath, type: type);
  }

  /// Returns `true` if [filename] is unsafe due to path traversal or path
  /// separators (`..`, `/`, `\`, NUL byte) or blank value.
  static bool isUnsafeFilename(String filename) {
    final trimmed = filename.trim();
    if (trimmed.isEmpty) return true;
    if (SecureMediaTempRegistry.containsPathTraversal(trimmed)) return true;
    if (trimmed == '.' || trimmed == '..') return true;
    return false;
  }

  /// Sanitizes a non-traversal filename by stripping filesystem-unsafe
  /// characters (`<>:"|?*` and control characters) while preserving extension.
  static String sanitizeSafeFilename(
    String filename, {
    String fallbackBase = 'attachment',
    String? fallbackExtension,
  }) {
    return SecureMediaTempRegistry.sanitizeFilename(
      filename,
      fallbackBase: fallbackBase,
      fallbackExtension: fallbackExtension,
    );
  }

  /// Materializes decrypted [bytes] into [SecureMediaTempRegistry] and launches
  /// the OS default viewer via `open_filex`.
  ///
  /// Rejects path-traversal [filename] values without writing any file.
  /// If launching the external viewer fails, the created ephemeral file is
  /// scrubbed immediately.
  Future<BriskFileOpenResult> openBytes({
    required Uint8List bytes,
    required String filename,
    required String accountId,
    required String roomId,
    String? mimeType,
    String? fallbackExtension,
  }) async {
    if (isUnsafeFilename(filename)) {
      return const BriskFileOpenResult(
        status: BriskFileOpenStatus.rejected,
        message: 'Unsafe filename rejected (path traversal detected).',
      );
    }

    final safeName = sanitizeSafeFilename(
      filename,
      fallbackBase: 'attachment',
      fallbackExtension: fallbackExtension ?? _extFromMime(mimeType),
    );

    File? tempFile;
    try {
      tempFile = await _tempRegistry.writeEphemeralBytes(
        bytes: bytes,
        accountId: accountId,
        roomId: roomId,
        filename: safeName,
        extension: fallbackExtension ?? _extFromMime(mimeType),
      );
      final result = await _openInvoker(tempFile.path, type: mimeType);
      final mapped = _mapOpenResult(result, tempFilePath: tempFile.path);
      if (!mapped.isSuccess) {
        // Immediately scrub temp file if the OS could not open it.
        await _tempRegistry.disposeFile(tempFile.path);
        return BriskFileOpenResult(
          status: mapped.status,
          message: mapped.message,
        );
      }
      return mapped;
    } catch (e) {
      await _tempRegistry.disposeFile(tempFile?.path);
      return BriskFileOpenResult(
        status: BriskFileOpenStatus.error,
        message: 'Failed to open file: $e',
      );
    }
  }

  /// Opens an existing local [filePath] with `open_filex`, verifying that the
  /// path does not contain traversal segments (`..`) or NUL bytes and exists.
  Future<BriskFileOpenResult> openExistingFile(
    String filePath, {
    String? mimeType,
  }) async {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty ||
        trimmed.contains('\x00') ||
        trimmed.split(RegExp(r'[/\\]')).contains('..')) {
      return const BriskFileOpenResult(
        status: BriskFileOpenStatus.rejected,
        message: 'Unsafe file path rejected.',
      );
    }

    final file = File(trimmed);
    if (!await file.exists()) {
      return const BriskFileOpenResult(
        status: BriskFileOpenStatus.fileNotFound,
        message: 'File does not exist.',
      );
    }

    try {
      final result = await _openInvoker(trimmed, type: mimeType);
      return _mapOpenResult(result, tempFilePath: null);
    } catch (e) {
      return BriskFileOpenResult(
        status: BriskFileOpenStatus.error,
        message: 'Failed to open file: $e',
      );
    }
  }

  /// Scrubs all ephemeral opened files for [roomId] (call on room exit).
  Future<int> scrubRoom(String roomId, {String? accountId}) =>
      _tempRegistry.scrubRoom(roomId, accountId: accountId);

  /// Scrubs all ephemeral opened files for [accountId] (call on logout).
  Future<int> scrubAccount(String accountId) =>
      _tempRegistry.scrubAccount(accountId);

  /// Scrubs all ephemeral opened files (call on clear cache / shutdown).
  Future<int> scrubAll() => _tempRegistry.scrubAll();

  static BriskFileOpenResult _mapOpenResult(
    OpenResult result, {
    required String? tempFilePath,
  }) {
    final status = switch (result.type) {
      ResultType.done => BriskFileOpenStatus.opened,
      ResultType.noAppToOpen => BriskFileOpenStatus.noAppToOpen,
      ResultType.permissionDenied => BriskFileOpenStatus.permissionDenied,
      ResultType.fileNotFound => BriskFileOpenStatus.fileNotFound,
      ResultType.error => BriskFileOpenStatus.error,
    };
    return BriskFileOpenResult(
      status: status,
      message: result.message,
      tempFilePath: status == BriskFileOpenStatus.opened ? tempFilePath : null,
    );
  }

  static String? _extFromMime(String? mimeType) {
    if (mimeType == null) return null;
    final lower = mimeType.toLowerCase().split(';').first.trim();
    return switch (lower) {
      'video/mp4' => 'mp4',
      'video/quicktime' => 'mov',
      'video/webm' => 'webm',
      'video/x-matroska' => 'mkv',
      'application/pdf' => 'pdf',
      'application/zip' => 'zip',
      'text/plain' => 'txt',
      'image/png' => 'png',
      'image/jpeg' => 'jpg',
      'image/webp' => 'webp',
      'audio/mp4' => 'm4a',
      'audio/mpeg' => 'mp3',
      _ => null,
    };
  }
}

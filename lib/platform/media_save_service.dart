import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/widgets/brisk_toast.dart';

/// Saves media bytes either directly to `~/Downloads` (or scoped
/// `MediaStore.Downloads` on Android) or to a user-chosen path via the native
/// OS Save dialog (`file_selector`).
class MediaSaveService {
  const MediaSaveService._();

  static const MethodChannel _nativeChannel =
      MethodChannel('io.github.mirhajian.brisk/native');

  static String _sanitizeFilename(String raw, {String fallbackExt = 'bin'}) {
    final trimmed = raw.trim();
    final safe = trimmed
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (safe.isEmpty || safe == '.' || safe == '..') {
      return 'brisk_media_${DateTime.now().millisecondsSinceEpoch}.$fallbackExt';
    }
    return safe;
  }

  static String _guessExtension(String? filename, Uint8List bytes) {
    if (filename != null && filename.contains('.')) {
      final ext = filename.split('.').last.trim().toLowerCase();
      if (ext.isNotEmpty && ext.length <= 6 && RegExp(r'^[a-z0-9]+$').hasMatch(ext)) {
        return ext;
      }
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return 'jpg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return 'gif';
    }
    return 'bin';
  }

  static String suggestFilename(String? rawName, Uint8List bytes) {
    final ext = _guessExtension(rawName, bytes);
    if (rawName == null || rawName.trim().isEmpty) {
      return 'brisk_${DateTime.now().millisecondsSinceEpoch}.$ext';
    }
    final sanitized = _sanitizeFilename(rawName, fallbackExt: ext);
    if (!sanitized.contains('.') && ext != 'bin') {
      return '$sanitized.$ext';
    }
    return sanitized;
  }

  static String _guessMimeType(String filename) {
    final dot = filename.lastIndexOf('.');
    if (dot < 0 || dot == filename.length - 1) {
      return 'application/octet-stream';
    }
    switch (filename.substring(dot + 1).toLowerCase()) {
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'svg':
        return 'image/svg+xml';
      case 'heic':
        return 'image/heic';
      case 'heif':
        return 'image/heif';
      case 'bmp':
        return 'image/bmp';
      case 'mp4':
        return 'video/mp4';
      case 'webm':
        return 'video/webm';
      case 'mov':
        return 'video/quicktime';
      case 'mkv':
        return 'video/x-matroska';
      case 'mp3':
        return 'audio/mpeg';
      case 'm4a':
        return 'audio/mp4';
      case 'ogg':
        return 'audio/ogg';
      case 'opus':
        return 'audio/opus';
      case 'wav':
        return 'audio/wav';
      case 'flac':
        return 'audio/flac';
      case 'aac':
        return 'audio/aac';
      case 'pdf':
        return 'application/pdf';
      case 'txt':
        return 'text/plain';
      case 'json':
        return 'application/json';
      case 'csv':
        return 'text/csv';
      case 'xml':
        return 'application/xml';
      case 'zip':
        return 'application/zip';
      case 'gz':
        return 'application/gzip';
      case 'tar':
        return 'application/x-tar';
      case '7z':
        return 'application/x-7z-compressed';
      case 'doc':
        return 'application/msword';
      case 'docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case 'xls':
        return 'application/vnd.ms-excel';
      case 'xlsx':
        return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      case 'ppt':
        return 'application/vnd.ms-powerpoint';
      case 'pptx':
        return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
      default:
        return 'application/octet-stream';
    }
  }

  static Directory? _downloadsDirectory() {
    final home = Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      final dir = Directory('$home/Downloads');
      if (dir.existsSync()) return dir;
    }
    final userProfile = Platform.environment['USERPROFILE'];
    if (userProfile != null && userProfile.isNotEmpty) {
      final dir = Directory('$userProfile\\Downloads');
      if (dir.existsSync()) return dir;
    }
    return null;
  }

  static File _uniqueFileIn(Directory dir, String filename) {
    final candidate = File('${dir.path}${Platform.pathSeparator}$filename');
    if (!candidate.existsSync()) return candidate;
    final dot = filename.lastIndexOf('.');
    final stem = dot > 0 ? filename.substring(0, dot) : filename;
    final ext = dot > 0 ? filename.substring(dot) : '';
    for (var i = 1; i < 1000; i++) {
      final next = File('${dir.path}${Platform.pathSeparator}$stem ($i)$ext');
      if (!next.existsSync()) return next;
    }
    return File(
      '${dir.path}${Platform.pathSeparator}${stem}_${DateTime.now().millisecondsSinceEpoch}$ext',
    );
  }

  static void _toast(
    BuildContext context,
    String message, {
    BriskToastKind kind = BriskToastKind.success,
  }) {
    BriskToast.show(context, message: message, kind: kind);
  }

  /// Writes [bytes] straight into the user's Downloads folder (falling back to
  /// [saveAs] if the Downloads directory cannot be resolved). On Android, uses
  /// scoped `MediaStore.Downloads` via the native channel. On Windows, uses
  /// the native `saveToDownloads` handler with fallback to [saveAs].
  static Future<String?> saveToDownloads(
    BuildContext context, {
    required Uint8List bytes,
    String? filename,
    bool isRtl = false,
  }) async {
    final suggested = suggestFilename(filename, bytes);
    if (Platform.isAndroid) {
      try {
        final saved = await _nativeChannel.invokeMethod<String>(
          'saveBytesToDownloads',
          {
            'bytes': bytes,
            'filename': suggested,
            'mimeType': _guessMimeType(suggested),
          },
        );
        if (saved != null && saved.isNotEmpty) {
          if (context.mounted) {
            final name = saved.startsWith('content://')
                ? suggested
                : (saved.contains('/') ? saved.split('/').last : saved);
            _toast(
              context,
              isRtl
                  ? 'در Downloads ذخیره شد: $name'
                  : 'Saved to Downloads: $name',
            );
          }
          return saved;
        }
      } catch (_) {
        // Fall back cleanly if the native MediaStore handler is unavailable.
      }
      if (!context.mounted) return null;
      return saveAs(context, bytes: bytes, filename: suggested, isRtl: isRtl);
    }
    if (Platform.isWindows) {
      try {
        final saved = await _nativeChannel.invokeMethod<String>(
          'saveToDownloads',
          {
            'bytes': bytes,
            'filename': suggested,
            'mimeType': _guessMimeType(suggested),
          },
        );
        if (saved != null && saved.isNotEmpty) {
          if (context.mounted) {
            final name = saved.split(RegExp(r'[\\/]')).last;
            _toast(
              context,
              isRtl
                  ? 'در Downloads ذخیره شد: $name'
                  : 'Saved to Downloads: $name',
            );
          }
          return saved;
        }
      } on MissingPluginException {
        // Fall back to the native Save dialog via file_selector.
      } on FileSystemException {
        // Fall back to the native Save dialog via file_selector.
      } on PlatformException {
        // Fall back to the native Save dialog via file_selector.
      }
      if (!context.mounted) return null;
      return saveAs(context, bytes: bytes, filename: suggested, isRtl: isRtl);
    }
    final dir = _downloadsDirectory();
    if (dir == null) {
      return saveAs(context, bytes: bytes, filename: suggested, isRtl: isRtl);
    }
    try {
      final file = _uniqueFileIn(dir, suggested);
      await file.writeAsBytes(bytes, flush: true);
      if (context.mounted) {
        final name = file.uri.pathSegments.last;
        _toast(
          context,
          isRtl ? 'در Downloads ذخیره شد: $name' : 'Saved to Downloads: $name',
        );
      }
      return file.path;
    } on FileSystemException {
      if (!context.mounted) return null;
      return saveAs(context, bytes: bytes, filename: suggested, isRtl: isRtl);
    } catch (e) {
      if (context.mounted) {
        _toast(
          context,
          isRtl ? 'ذخیره ناموفق بود: $e' : 'Could not save file: $e',
          kind: BriskToastKind.error,
        );
      }
      return null;
    }
  }

  /// Opens the native Save dialog so the user can choose Downloads or any path.
  static Future<String?> saveAs(
    BuildContext context, {
    required Uint8List bytes,
    String? filename,
    bool isRtl = false,
  }) async {
    final suggested = suggestFilename(filename, bytes);
    final initialDir = _downloadsDirectory()?.path;
    try {
      final loc = await getSaveLocation(
        suggestedName: suggested,
        initialDirectory: initialDir,
        confirmButtonText: isRtl ? 'ذخیره' : 'Save',
      );
      if (loc == null || loc.path.isEmpty) return null;
      final file = File(loc.path);
      await file.writeAsBytes(bytes, flush: true);
      if (context.mounted) {
        final name = file.uri.pathSegments.last;
        _toast(
          context,
          isRtl ? 'ذخیره شد: $name' : 'Saved: $name',
        );
      }
      return file.path;
    } catch (e) {
      if (context.mounted) {
        _toast(
          context,
          isRtl ? 'ذخیره ناموفق بود: $e' : 'Could not save file: $e',
          kind: BriskToastKind.error,
        );
      }
      return null;
    }
  }
}

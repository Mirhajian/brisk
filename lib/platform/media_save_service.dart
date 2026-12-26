import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/widgets/brisk_toast.dart';

/// Saves media bytes either directly to `~/Downloads` or to a user-chosen path
/// via the native OS Save dialog (`file_selector`).
class MediaSaveService {
  const MediaSaveService._();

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
  /// [saveAs] if the Downloads directory cannot be resolved).
  static Future<String?> saveToDownloads(
    BuildContext context, {
    required Uint8List bytes,
    String? filename,
    bool isRtl = false,
  }) async {
    final suggested = suggestFilename(filename, bytes);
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

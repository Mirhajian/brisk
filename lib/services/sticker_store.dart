import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// A single locally stored sticker image belonging to a [StickerPack].
@immutable
class StickerPackItem {
  const StickerPackItem({
    required this.id,
    required this.name,
    required this.filePath,
    required this.mimeType,
  });

  final String id;
  final String name;
  final String filePath;
  final String mimeType;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'filePath': filePath,
        'mimeType': mimeType,
      };

  static StickerPackItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    final filePath = raw['filePath'];
    final mimeType = raw['mimeType'];
    if (id is! String || name is! String || filePath is! String || mimeType is! String) {
      return null;
    }
    if (id.isEmpty || filePath.isEmpty) return null;
    return StickerPackItem(
      id: id,
      name: name,
      filePath: filePath,
      mimeType: mimeType,
    );
  }
}

/// An offline collection of imported sticker images managed by [StickerPackStore].
@immutable
class StickerPack {
  const StickerPack({
    required this.id,
    required this.name,
    required this.items,
  });

  final String id;
  final String name;
  final List<StickerPackItem> items;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'items': items.map((e) => e.toJson()).toList(),
      };

  static StickerPack? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    final rawItems = raw['items'];
    if (id is! String || name is! String || rawItems is! List) return null;
    if (id.isEmpty || name.isEmpty) return null;

    final items = <StickerPackItem>[];
    for (final entry in rawItems) {
      final item = StickerPackItem.fromJson(entry);
      if (item != null) items.add(item);
    }
    return StickerPack(id: id, name: name, items: List.unmodifiable(items));
  }
}

/// Local offline sticker pack manager & importer.
///
/// Copies selected `.png`, `.webp`, and `.gif` files (or extracts `.zip`
/// sticker archives) into `<AppSupport>/brisk_stickers/<pack_id>/` and records
/// metadata in `<AppSupport>/brisk_stickers/manifest.json`.
class StickerPackStore extends ChangeNotifier {
  StickerPackStore._();

  static final StickerPackStore instance = StickerPackStore._();

  static const String _rootFolderName = 'brisk_stickers';
  static const String _manifestFileName = 'manifest.json';
  static const int _maxStickerBytes = 10 * 1024 * 1024; // 10 MB
  static const int _maxManifestBytes = 2 * 1024 * 1024; // 2 MB
  static const Map<String, String> _mimeByExtension = {
    'png': 'image/png',
    'webp': 'image/webp',
    'gif': 'image/gif',
  };

  final List<StickerPack> _packs = [];
  bool _loaded = false;
  int _sequence = 0;

  List<StickerPack> get packs => List.unmodifiable(_packs);
  bool get loaded => _loaded;

  /// Loads saved sticker packs from `<AppSupport>/brisk_stickers/manifest.json`.
  ///
  /// Safe to call in unit tests or headless environments without plugin channels.
  Future<void> load() async {
    try {
      final rootDir = await _resolveRootDir(createIfMissing: false);
      if (rootDir == null || !await rootDir.exists()) {
        _packs.clear();
        _loaded = true;
        notifyListeners();
        return;
      }

      final manifestFile = File(_joinPath(rootDir.path, _manifestFileName));
      if (!await manifestFile.exists()) {
        _packs.clear();
        _loaded = true;
        notifyListeners();
        return;
      }

      final decoded = jsonDecode(await manifestFile.readAsString());
      final rawPacks = decoded is Map ? decoded['packs'] : decoded;
      final loadedPacks = <StickerPack>[];

      if (rawPacks is List) {
        for (final entry in rawPacks) {
          final parsed = StickerPack.fromJson(entry);
          if (parsed == null) continue;
          final existingItems = <StickerPackItem>[];
          for (final item in parsed.items) {
            try {
              if (await File(item.filePath).exists()) {
                existingItems.add(item);
              }
            } catch (_) {
              // Skip unreadable entries gracefully.
            }
          }
          if (existingItems.isNotEmpty) {
            loadedPacks.add(
              StickerPack(
                id: parsed.id,
                name: parsed.name,
                items: List.unmodifiable(existingItems),
              ),
            );
          }
        }
      }

      _packs
        ..clear()
        ..addAll(loadedPacks);
    } catch (_) {
      // Keep store usable even if path_provider or filesystem IO fails.
    } finally {
      _loaded = true;
      notifyListeners();
    }
  }

  /// Opens a file picker allowing multiple `.png`, `.webp`, and `.gif` stickers
  /// and saves them into a new offline pack named [packName].
  Future<StickerPack?> importFiles({required String packName}) async {
    try {
      final selected = await openFiles(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'Stickers', extensions: ['png', 'webp', 'gif']),
        ],
      );
      if (selected.isEmpty) return null;

      final rootDir = await _resolveRootDir(createIfMissing: true);
      if (rootDir == null) return null;

      final resolvedName = packName.trim().isEmpty ? 'Custom Pack' : packName.trim();
      final packId = _generatePackId(resolvedName);
      final packDir = Directory(_joinPath(rootDir.path, packId));
      await packDir.create(recursive: true);

      final items = <StickerPackItem>[];
      for (final xFile in selected) {
        final item = await _copyStickerSource(
          sourcePath: xFile.path,
          sourceName: xFile.name,
          packDir: packDir,
          packId: packId,
          index: items.length,
        );
        if (item != null) items.add(item);
      }

      if (items.isEmpty) {
        await _safeDeleteDir(packDir);
        return null;
      }

      final pack = StickerPack(
        id: packId,
        name: resolvedName,
        items: List.unmodifiable(items),
      );
      _packs.add(pack);
      await _writeManifest(rootDir);
      notifyListeners();
      return pack;
    } catch (_) {
      return null;
    }
  }

  /// Opens a folder picker and imports all valid `.png`, `.webp`, and `.gif`
  /// files (<= 10 MB) located directly inside the chosen directory.
  Future<StickerPack?> importFolder() async {
    try {
      final folderPath = await getDirectoryPath();
      if (folderPath == null || folderPath.trim().isEmpty) return null;

      final sourceDir = Directory(folderPath);
      if (!await sourceDir.exists()) return null;

      final entries = await sourceDir.list(recursive: false, followLinks: false).toList();
      final files = entries.whereType<File>().toList()
        ..sort((a, b) => _basename(a.path).toLowerCase().compareTo(_basename(b.path).toLowerCase()));
      if (files.isEmpty) return null;

      final rootDir = await _resolveRootDir(createIfMissing: true);
      if (rootDir == null) return null;

      final folderName = _basename(sourceDir.path).trim();
      final packName = folderName.isEmpty ? 'Imported Stickers' : folderName;
      final packId = _generatePackId(packName);
      final packDir = Directory(_joinPath(rootDir.path, packId));
      await packDir.create(recursive: true);

      final items = <StickerPackItem>[];
      for (final file in files) {
        final item = await _copyStickerSource(
          sourcePath: file.path,
          sourceName: _basename(file.path),
          packDir: packDir,
          packId: packId,
          index: items.length,
        );
        if (item != null) items.add(item);
      }

      if (items.isEmpty) {
        await _safeDeleteDir(packDir);
        return null;
      }

      final pack = StickerPack(
        id: packId,
        name: packName,
        items: List.unmodifiable(items),
      );
      _packs.add(pack);
      await _writeManifest(rootDir);
      notifyListeners();
      return pack;
    } catch (_) {
      return null;
    }
  }

  /// Opens a file picker for a `.zip` sticker archive and imports it into
  /// `<AppSupport>/brisk_stickers/<pack_id>/`.
  Future<StickerPack?> importZip() async {
    try {
      final selected = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'ZIP Archive', extensions: ['zip']),
        ],
      );
      if (selected == null || selected.path.trim().isEmpty) return null;
      return await importZipFromPath(selected.path);
    } catch (_) {
      return null;
    }
  }

  /// Safely extracts a `.zip` archive from [zipPath] into
  /// `<AppSupport>/brisk_stickers/<pack_id>/`, validates all extracted paths
  /// against path traversal (zip-slip), reads an optional `manifest.json`, or
  /// scans extracted `.png`, `.webp`, and `.gif` files (<= 10 MB each).
  Future<StickerPack?> importZipFromPath(String zipPath) async {
    final trimmedPath = zipPath.trim();
    if (trimmedPath.isEmpty) return null;

    Directory? packDir;
    try {
      final zipFile = File(trimmedPath);
      if (!await zipFile.exists()) return null;
      final zipSize = await zipFile.length();
      if (zipSize <= 0) return null;

      final rootDir = await _resolveRootDir(createIfMissing: true);
      if (rootDir == null) return null;

      final rawName = _stemWithoutExtension(_basename(zipFile.path)).trim();
      final defaultPackName = rawName.isEmpty ? 'Imported Stickers' : rawName;
      final packId = _generatePackId(defaultPackName);
      packDir = Directory(_joinPath(rootDir.path, packId));
      await packDir.create(recursive: true);

      final extracted = await _extractZipArchive(zipFile.path, packDir.path);
      if (!extracted) {
        await _safeDeleteDir(packDir);
        return null;
      }

      // Remove any unsafe symlinks or out-of-bounds files defensively.
      await _pruneUnsafeEntries(packDir);

      final parsedManifest = await _readPackManifest(packDir, packId);
      final packName = (parsedManifest?.name != null && parsedManifest!.name!.trim().isNotEmpty)
          ? parsedManifest.name!.trim()
          : defaultPackName;

      final items = (parsedManifest != null && parsedManifest.items.isNotEmpty)
          ? parsedManifest.items
          : await _scanExtractedStickers(packDir, packId);

      if (items.isEmpty) {
        await _safeDeleteDir(packDir);
        return null;
      }

      final pack = StickerPack(
        id: packId,
        name: packName,
        items: List.unmodifiable(items),
      );
      _packs.add(pack);
      await _writeManifest(rootDir);
      notifyListeners();
      return pack;
    } catch (_) {
      if (packDir != null) {
        await _safeDeleteDir(packDir);
      }
      return null;
    }
  }

  /// Removes a sticker pack from memory, updates `manifest.json`, and deletes
  /// its directory inside `<AppSupport>/brisk_stickers/`.
  Future<void> deletePack(String packId) async {
    final before = _packs.length;
    _packs.removeWhere((p) => p.id == packId);
    if (_packs.length == before) return;

    try {
      final rootDir = await _resolveRootDir(createIfMissing: false);
      if (rootDir != null) {
        if (_isSafePackId(packId)) {
          await _safeDeleteDir(Directory(_joinPath(rootDir.path, packId)));
        }
        await _writeManifest(rootDir);
      }
    } catch (_) {
      // Memory state is already updated; ignore IO cleanup failures.
    } finally {
      notifyListeners();
    }
  }

  Future<bool> _extractZipArchive(String zipPath, String destDir) async {
    if (Platform.isWindows) {
      final safeZip = _escapePowerShellSingleQuoted(zipPath);
      final safeDest = _escapePowerShellSingleQuoted(destDir);
      final result = await Process.run(
        'powershell',
        [
          '-NoProfile',
          '-Command',
          "Expand-Archive -LiteralPath '$safeZip' -DestinationPath '$safeDest' -Force",
        ],
      );
      return result.exitCode == 0;
    }

    // macOS / Linux: list archive entries first so unsafe paths are excluded
    // before extraction (zip-slip protection).
    final listResult = await Process.run('unzip', ['-Z1', zipPath]);
    if (listResult.exitCode != 0 && listResult.exitCode != 1) {
      return false;
    }
    final rawEntries = (listResult.stdout as String)
        .split(RegExp(r'\r?\n'))
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
    if (rawEntries.isEmpty) return false;

    final unsafeEntries = <String>[];
    var hasSafeEntry = false;
    for (final entry in rawEntries) {
      if (!_isSafeArchiveEntry(entry)) {
        unsafeEntries.add(_escapeUnzipPattern(entry));
      } else {
        hasSafeEntry = true;
      }
    }
    if (!hasSafeEntry) return false;

    final args = <String>['-o', '-q', zipPath, '-d', destDir];
    if (unsafeEntries.isNotEmpty) {
      args.add('-x');
      args.addAll(unsafeEntries);
    }

    final result = await Process.run('unzip', args);
    return result.exitCode == 0 || result.exitCode == 1;
  }

  Future<void> _pruneUnsafeEntries(Directory packDir) async {
    final entities = <FileSystemEntity>[];
    await for (final entity in packDir.list(recursive: true, followLinks: false)) {
      entities.add(entity);
    }
    for (final entity in entities) {
      try {
        final type = await FileSystemEntity.type(entity.path, followLinks: false);
        final rel = _relativePath(entity.path, packDir.path);
        final unsafe = type == FileSystemEntityType.link ||
            rel == null ||
            !_isSafeArchiveEntry(rel) ||
            !_isPathInsideDir(entity.path, packDir.path);
        if (unsafe) {
          if (type == FileSystemEntityType.directory) {
            await _safeDeleteDir(Directory(entity.path));
          } else {
            await entity.delete();
          }
        }
      } catch (_) {
        // Ignore individual cleanup errors; scanner will skip unreadable paths.
      }
    }
  }

  Future<_ParsedPackManifest?> _readPackManifest(Directory packDir, String packId) async {
    File? manifestFile;
    final rootManifest = File(_joinPath(packDir.path, _manifestFileName));
    if (await rootManifest.exists()) {
      manifestFile = rootManifest;
    } else {
      // Support archives wrapped in a single top-level folder.
      final topEntries = await packDir.list(recursive: false, followLinks: false).toList();
      final visibleDirs = topEntries
          .whereType<Directory>()
          .where((dir) => !_isIgnoredMetadataSegment(_basename(dir.path)))
          .toList(growable: false);
      final visibleFiles = topEntries
          .whereType<File>()
          .where((file) => !_isIgnoredMetadataSegment(_basename(file.path)))
          .toList(growable: false);
      if (visibleFiles.isEmpty && visibleDirs.length == 1) {
        final nested = File(_joinPath(visibleDirs.first.path, _manifestFileName));
        if (await nested.exists()) {
          manifestFile = nested;
        }
      }
    }

    if (manifestFile == null) return null;

    try {
      final length = await manifestFile.length();
      if (length <= 0 || length > _maxManifestBytes) return null;

      final decoded = jsonDecode(await manifestFile.readAsString());
      if (decoded is! Map) return null;

      final rawName = decoded['name'];
      final name = rawName is String && rawName.trim().isNotEmpty ? rawName.trim() : null;
      final rawItems = decoded['items'];
      final items = <StickerPackItem>[];

      if (rawItems is List) {
        final baseDir = manifestFile.parent;
        for (final entry in rawItems) {
          String? relPath;
          String? itemName;
          String? customId;

          if (entry is String) {
            relPath = entry;
          } else if (entry is Map) {
            final pathCandidate = entry['file'] ?? entry['filePath'] ?? entry['path'];
            if (pathCandidate is String) relPath = pathCandidate;
            if (entry['name'] is String) itemName = (entry['name'] as String).trim();
            if (entry['id'] is String) customId = (entry['id'] as String).trim();
          }

          if (relPath == null || !_isSafeArchiveEntry(relPath)) continue;
          final normalizedRel = relPath.replaceAll('/', Platform.pathSeparator).replaceAll('\\', Platform.pathSeparator);
          final resolvedPath = _joinPath(baseDir.path, normalizedRel);
          if (!_isPathInsideDir(resolvedPath, packDir.path)) continue;

          final item = await _buildItemFromExtractedFile(
            filePath: resolvedPath,
            packId: packId,
            index: items.length,
            preferredName: itemName,
            preferredId: customId,
          );
          if (item != null) items.add(item);
        }
      }

      return _ParsedPackManifest(name: name, items: items);
    } catch (_) {
      return null;
    }
  }

  Future<List<StickerPackItem>> _scanExtractedStickers(Directory packDir, String packId) async {
    final candidates = <File>[];
    await for (final entity in packDir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final rel = _relativePath(entity.path, packDir.path);
      if (rel == null || !_isSafeArchiveEntry(rel)) continue;
      if (_hasIgnoredMetadataSegment(rel)) continue;
      if (!_isPathInsideDir(entity.path, packDir.path)) continue;
      candidates.add(entity);
    }

    candidates.sort((a, b) {
      final relA = (_relativePath(a.path, packDir.path) ?? a.path).toLowerCase();
      final relB = (_relativePath(b.path, packDir.path) ?? b.path).toLowerCase();
      return relA.compareTo(relB);
    });

    final items = <StickerPackItem>[];
    for (final file in candidates) {
      final item = await _buildItemFromExtractedFile(
        filePath: file.path,
        packId: packId,
        index: items.length,
      );
      if (item != null) items.add(item);
    }
    return items;
  }

  Future<StickerPackItem?> _buildItemFromExtractedFile({
    required String filePath,
    required String packId,
    required int index,
    String? preferredName,
    String? preferredId,
  }) async {
    try {
      final type = await FileSystemEntity.type(filePath, followLinks: false);
      if (type != FileSystemEntityType.file) return null;

      final fileName = _basename(filePath);
      final ext = _extension(fileName);
      final mimeType = _mimeByExtension[ext];
      if (mimeType == null) return null;

      final file = File(filePath);
      final size = await file.length();
      if (size <= 0 || size > _maxStickerBytes) return null;

      final stem = _stemWithoutExtension(fileName);
      final resolvedName = (preferredName != null && preferredName.isNotEmpty)
          ? preferredName
          : (stem.isEmpty ? 'Sticker ${index + 1}' : stem);
      final resolvedId = (preferredId != null && preferredId.isNotEmpty)
          ? preferredId
          : '${packId}_${index + 1}_${_sanitizeSlug(stem)}';

      return StickerPackItem(
        id: resolvedId,
        name: resolvedName,
        filePath: file.absolute.path,
        mimeType: mimeType,
      );
    } catch (_) {
      return null;
    }
  }

  Future<Directory?> _resolveRootDir({required bool createIfMissing}) async {
    try {
      final supportDir = await getApplicationSupportDirectory();
      final dir = Directory(_joinPath(supportDir.path, _rootFolderName));
      if (createIfMissing && !await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      return null;
    }
  }

  Future<StickerPackItem?> _copyStickerSource({
    required String sourcePath,
    required String sourceName,
    required Directory packDir,
    required String packId,
    required int index,
  }) async {
    if (sourcePath.isEmpty) return null;
    final candidateName = sourceName.isNotEmpty ? sourceName : _basename(sourcePath);
    final ext = _extension(candidateName);
    final mimeType = _mimeByExtension[ext];
    if (mimeType == null) return null;

    try {
      final sourceFile = File(sourcePath);
      if (!await sourceFile.exists()) return null;

      final size = await sourceFile.length();
      if (size <= 0 || size > _maxStickerBytes) return null;

      final destFile = await _uniqueDestination(packDir, candidateName, ext);
      await sourceFile.copy(destFile.path);

      final stem = _stemWithoutExtension(_basename(destFile.path));
      final itemId = '${packId}_${index + 1}_${_sanitizeSlug(stem)}';

      return StickerPackItem(
        id: itemId,
        name: stem.isEmpty ? 'Sticker ${index + 1}' : stem,
        filePath: destFile.path,
        mimeType: mimeType,
      );
    } catch (_) {
      return null;
    }
  }

  Future<File> _uniqueDestination(Directory packDir, String originalName, String ext) async {
    final rawStem = _stemWithoutExtension(_basename(originalName));
    final safeStem = _sanitizeFileStem(rawStem);
    final baseStem = safeStem.isEmpty ? 'sticker' : safeStem;

    var candidate = File(_joinPath(packDir.path, '$baseStem.$ext'));
    var suffix = 2;
    while (await candidate.exists()) {
      candidate = File(_joinPath(packDir.path, '${baseStem}_$suffix.$ext'));
      suffix++;
    }
    return candidate;
  }

  Future<void> _writeManifest(Directory rootDir) async {
    if (!await rootDir.exists()) {
      await rootDir.create(recursive: true);
    }
    final payload = jsonEncode({
      'version': 1,
      'packs': _packs.map((p) => p.toJson()).toList(),
    });
    final manifestFile = File(_joinPath(rootDir.path, _manifestFileName));
    final tmpFile = File(_joinPath(rootDir.path, '$_manifestFileName.tmp'));
    try {
      await tmpFile.writeAsString(payload, flush: true);
      await tmpFile.rename(manifestFile.path);
    } catch (_) {
      await manifestFile.writeAsString(payload, flush: true);
    }
  }

  Future<void> _safeDeleteDir(Directory dir) async {
    try {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {
      // Ignore cleanup errors.
    }
  }

  String _generatePackId(String name) {
    final slug = _sanitizeSlug(name);
    final ts = DateTime.now().microsecondsSinceEpoch;
    _sequence++;
    return '${slug.isEmpty ? 'pack' : slug}_${ts}_$_sequence';
  }

  static bool _isSafePackId(String packId) {
    if (packId.isEmpty || packId == '.' || packId == '..') return false;
    return !packId.contains('/') && !packId.contains('\\') && !packId.contains('..');
  }

  static bool _isSafeArchiveEntry(String raw) {
    if (raw.isEmpty) return false;
    if (raw.contains('\x00')) return false;
    if (raw.startsWith('/') || raw.startsWith('\\')) return false;
    if (RegExp(r'^[a-zA-Z]:').hasMatch(raw)) return false;
    final segments = raw.split(RegExp(r'[/\\]'));
    if (segments.any((seg) => seg == '..')) return false;
    return true;
  }

  static bool _isIgnoredMetadataSegment(String segment) =>
      segment == '__MACOSX' || segment.startsWith('._');

  static bool _hasIgnoredMetadataSegment(String relPath) {
    final segments = relPath.split(RegExp(r'[/\\]'));
    for (final seg in segments) {
      if (_isIgnoredMetadataSegment(seg)) return true;
    }
    return false;
  }

  static String _escapePowerShellSingleQuoted(String value) =>
      value.replaceAll("'", "''");

  static String _escapeUnzipPattern(String entry) {
    final buf = StringBuffer();
    for (var i = 0; i < entry.length; i++) {
      final ch = entry[i];
      if (ch == '\\' || ch == '*' || ch == '?' || ch == '[' || ch == ']') {
        buf.write('\\');
      }
      buf.write(ch);
    }
    return buf.toString();
  }

  static String _normalizePath(String path) {
    final sep = Platform.pathSeparator;
    var out = path.replaceAll(RegExp(r'[/\\]+'), sep);
    while (out.length > 1 && out.endsWith(sep)) {
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  static String? _relativePath(String fullPath, String rootPath) {
    final normRoot = _normalizePath(Directory(rootPath).absolute.path);
    final normFull = _normalizePath(File(fullPath).absolute.path);
    final prefix = normRoot.endsWith(Platform.pathSeparator)
        ? normRoot
        : '$normRoot${Platform.pathSeparator}';
    if (!normFull.startsWith(prefix)) return null;
    return normFull.substring(prefix.length);
  }

  static bool _isPathInsideDir(String candidatePath, String rootPath) {
    return _relativePath(candidatePath, rootPath) != null;
  }

  static String _joinPath(String a, String b) {
    final sep = Platform.pathSeparator;
    if (a.endsWith(sep)) return '$a$b';
    return '$a$sep$b';
  }

  static String _basename(String path) {
    var normalized = path;
    while (normalized.endsWith('/') || normalized.endsWith('\\')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    final idx = normalized.lastIndexOf(RegExp(r'[/\\]'));
    return idx >= 0 ? normalized.substring(idx + 1) : normalized;
  }

  static String _extension(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }

  static String _stemWithoutExtension(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0) return fileName;
    return fileName.substring(0, dot);
  }

  static String _sanitizeFileStem(String input) {
    final cleaned = input
        .trim()
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    return cleaned.replaceAll(RegExp(r'^_+|_+$'), '');
  }

  static String _sanitizeSlug(String input) {
    final slug = input
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (slug.length > 28) return slug.substring(0, 28);
    return slug;
  }
}

class _ParsedPackManifest {
  const _ParsedPackManifest({
    required this.name,
    required this.items,
  });

  final String? name;
  final List<StickerPackItem> items;
}

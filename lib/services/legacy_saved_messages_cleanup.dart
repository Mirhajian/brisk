import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Strict allowlist matching legacy local Saved Messages JSON files (and any
/// interrupted `.tmp` atomic-write file) only.
final RegExp legacySavedMessagesFilePattern =
    RegExp(r'^saved_messages(_[a-zA-Z0-9_-]+)?\.json(\.tmp)?$');

/// Deletes legacy local Saved Messages files from [documentsDir] (defaults to
/// `getApplicationDocumentsDirectory()`).
///
/// Safety guarantees:
/// - Only inspects direct child regular files of [documentsDir] (non-recursive).
/// - Strictly matches [legacySavedMessagesFilePattern].
/// - Never touches `call_history*`, `matrix_store*`, encryption keys, drafts,
///   or any other application file.
Future<List<String>> deleteLegacyLocalSavedMessagesFiles({
  Directory? documentsDir,
}) async {
  final deleted = <String>[];
  try {
    final dir = documentsDir ?? await getApplicationDocumentsDirectory();
    if (!await dir.exists()) return deleted;

    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final sepIdx = entity.path.lastIndexOf(Platform.pathSeparator);
      final name =
          sepIdx >= 0 ? entity.path.substring(sepIdx + 1) : entity.path;
      if (!legacySavedMessagesFilePattern.hasMatch(name)) continue;
      try {
        await entity.delete();
        deleted.add(name);
      } catch (_) {
        // Ignore individual deletion failures; next verified launch retries.
      }
    }
  } catch (_) {
    // Documents directory unavailable (e.g. headless test without path_provider).
  }
  return deleted;
}

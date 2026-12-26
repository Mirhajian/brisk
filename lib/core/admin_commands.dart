/// Helpers for the Conduit admin room (`@conduit:<server_name>`).
class AdminCommandShortcut {
  const AdminCommandShortcut({
    required this.label,
    required this.command,
    required this.description,
    this.isDestructive = false,
  });

  final String label;
  final String command;
  final String description;
  final bool isDestructive;
}

class AdminCommands {
  AdminCommands._();

  static const String defaultBotLocalpart = 'conduit';

  static String botMention(String serverName) => '@$defaultBotLocalpart:$serverName';

  /// Formats a command with the required `@conduit:<server_name>:` prefix if
  /// not already present.
  static String formatCommand(String raw, String serverName) {
    final trimmed = raw.trim();
    final prefix = '${botMention(serverName)}:';
    if (trimmed.startsWith(prefix) || trimmed.startsWith('!admin')) {
      return trimmed;
    }
    return '$prefix $trimmed';
  }

  static const List<AdminCommandShortcut> shortcuts = [
    AdminCommandShortcut(
      label: 'help',
      command: '--help',
      description: 'Show all Conduit admin commands',
    ),
    AdminCommandShortcut(
      label: 'memory',
      command: 'memory-usage',
      description: 'Inspect RocksDB & process memory',
    ),
    AdminCommandShortcut(
      label: 'users',
      command: 'list-local-users',
      description: 'List local accounts',
    ),
    AdminCommandShortcut(
      label: 'rooms',
      command: 'list-rooms',
      description: 'List known rooms',
    ),
    AdminCommandShortcut(
      label: 'federation',
      command: 'incoming-federation',
      description: 'List incoming federation rooms',
    ),
    AdminCommandShortcut(
      label: 'config',
      command: 'show-config',
      description: 'Show active server configuration',
    ),
    AdminCommandShortcut(
      label: 'version',
      command: '--version',
      description: 'Show Conduit version',
    ),
  ];

  static final List<RegExp> _destructivePatterns = [
    RegExp(r'\b(delete|purge|purge-media|block-media|remove|remove-alias|ban|deactivate|deactivate-user|deactivate-all|disable-room|unregister-appservice)\b', caseSensitive: false),
    RegExp(r'\b(reset-password|force-leave|unpublish|shutdown|restart)\b', caseSensitive: false),
    RegExp(r'\b(clear-cache|clear-caches|clear-database-caches|clear-service-caches|clean-up|compact|evacuate)\b', caseSensitive: false),
  ];

  /// Returns a human-readable warning reason if [text] looks like a destructive
  /// Conduit admin command, or `null` if it appears safe/read-only.
  static String? destructiveWarning(String text, {String? serverName}) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;

    final isAdminSyntax = trimmed.startsWith('!admin') ||
        trimmed.startsWith('@conduit:') ||
        (serverName != null && trimmed.startsWith('@conduit:$serverName'));

    // Also evaluate bare commands when already inside the admin room.
    final payload = isAdminSyntax
        ? trimmed.replaceFirst(RegExp(r'^(@conduit:[^\s:]+:?|!admin)\s*'), '')
        : trimmed;

    for (final pattern in _destructivePatterns) {
      final match = pattern.firstMatch(payload);
      if (match != null) {
        return 'Contains potentially destructive admin action "${match.group(0)}".';
      }
    }
    return null;
  }

  /// Heuristic to flag a room as the Conduit admin bot room.
  static bool isAdminRoom({
    required String roomName,
    String? canonicalAlias,
    List<String> memberIds = const [],
    String? serverName,
  }) {
    final targetBot = serverName != null ? botMention(serverName).toLowerCase() : null;
    if (targetBot != null && memberIds.any((m) => m.toLowerCase() == targetBot)) {
      return true;
    }
    final nameLower = roomName.toLowerCase();
    final aliasLower = (canonicalAlias ?? '').toLowerCase();
    return nameLower.contains('conduit admin') ||
        nameLower.contains('admin room') ||
        aliasLower.startsWith('#admins:') ||
        memberIds.any((m) => m.toLowerCase().startsWith('@conduit:'));
  }
}

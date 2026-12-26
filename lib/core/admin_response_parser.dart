import '../services/models.dart';
import 'markdown_blocks.dart';

enum AdminReplyKind {
  version,
  uptime,
  memory,
  users,
  rooms,
  federation,
  help,
  keyValue,
  table,
  raw,
}

class AdminMemoryBucket {
  const AdminMemoryBucket({
    required this.label,
    required this.megabytes,
    required this.rawValue,
    this.category,
  });

  final String label;
  final double megabytes;
  final String rawValue;
  final String? category;
}

class AdminMemoryReport {
  const AdminMemoryReport({
    required this.buckets,
    required this.totalMb,
    required this.timestamp,
    required this.rawText,
  });

  final List<AdminMemoryBucket> buckets;
  final double totalMb;
  final DateTime timestamp;
  final String rawText;
}

class AdminUptimeReport {
  const AdminUptimeReport({
    required this.displayUptime,
    required this.duration,
    required this.timestamp,
    required this.rawText,
  });

  final String displayUptime;
  final Duration? duration;
  final DateTime timestamp;
  final String rawText;
}

class AdminUserEntry {
  const AdminUserEntry({
    required this.userId,
    required this.localpart,
    required this.server,
    this.status = 'active',
    this.note,
  });

  final String userId;
  final String localpart;
  final String server;
  final String status;
  final String? note;
}

class AdminRoomEntry {
  const AdminRoomEntry({
    required this.roomId,
    required this.name,
    this.alias,
    this.memberCount,
    this.version,
  });

  final String roomId;
  final String name;
  final String? alias;
  final int? memberCount;
  final String? version;
}

class AdminServerEntry {
  const AdminServerEntry({
    required this.serverName,
    this.roomCount,
    this.status,
  });

  final String serverName;
  final int? roomCount;
  final String? status;
}

class AdminHelpCommand {
  const AdminHelpCommand({
    required this.command,
    required this.description,
    this.category = 'General',
  });

  final String command;
  final String description;
  final String category;
}

class AdminKeyValue {
  const AdminKeyValue({
    required this.key,
    required this.value,
  });

  final String key;
  final String value;
}

class AdminTableData {
  const AdminTableData({
    required this.headers,
    required this.rows,
  });

  final List<String> headers;
  final List<List<String>> rows;
}

class AdminParsedReply {
  const AdminParsedReply({
    required this.messageId,
    required this.kind,
    required this.timestamp,
    required this.rawText,
    this.version,
    this.uptime,
    this.memory,
    this.users = const [],
    this.rooms = const [],
    this.servers = const [],
    this.helpCommands = const [],
    this.keyValues = const [],
    this.table,
  });

  final String messageId;
  final AdminReplyKind kind;
  final DateTime timestamp;
  final String rawText;
  final String? version;
  final AdminUptimeReport? uptime;
  final AdminMemoryReport? memory;
  final List<AdminUserEntry> users;
  final List<AdminRoomEntry> rooms;
  final List<AdminServerEntry> servers;
  final List<AdminHelpCommand> helpCommands;
  final List<AdminKeyValue> keyValues;
  final AdminTableData? table;
}

class AdminMemorySample {
  const AdminMemorySample({
    required this.timestamp,
    required this.totalMb,
  });

  final DateTime timestamp;
  final double totalMb;
}

class AdminDashboardSnapshot {
  const AdminDashboardSnapshot({
    required this.version,
    required this.uptime,
    required this.memory,
    required this.memoryHistory,
    required this.users,
    required this.rooms,
    required this.servers,
    required this.helpCommands,
    required this.recentReplies,
    required this.totalBotReplies,
  });

  final String? version;
  final AdminUptimeReport? uptime;
  final AdminMemoryReport? memory;
  final List<AdminMemorySample> memoryHistory;
  final List<AdminUserEntry> users;
  final List<AdminRoomEntry> rooms;
  final List<AdminServerEntry> servers;
  final List<AdminHelpCommand> helpCommands;
  final List<AdminParsedReply> recentReplies;
  final int totalBotReplies;
}

/// Pure-Dart parser for Conduit `0.10.x` admin room bot responses.
class AdminResponseParser {
  AdminResponseParser._();

  static const int _maxRecentReplies = 20;

  static final RegExp _bulletPrefix = RegExp(r'^\s*(?:[-*•+]|\d+[.)])\s+');
  static final RegExp _memoryValue = RegExp(
    r'(\d{1,3}(?:,\d{3})+|\d+(?:\.\d+)?)\s*(TiB|TB|GiB|GB|MiB|MB|KiB|KB|bytes?|B)(?![A-Za-z])',
    caseSensitive: false,
  );
  static final RegExp _memoryKeyword = RegExp(
    r'\b(memory|ram|rss|resident|jemalloc|rocksdb|memtable|block_cache|auth_chain_cache|pdu_cache|cache|heap|allocated|mapped|metadata|retained|swap|buffers)\b',
    caseSensitive: false,
  );
  static final RegExp _overallTotalLabel = RegExp(
    r'^(?:total|total\s+(?:memory|ram|usage|allocated|process)|overall(?:\s+memory)?|memory\s+total)$',
    caseSensitive: false,
  );
  static final RegExp _rssLabel = RegExp(
    r'(?:\brss\b|\bresident(?:\s+set)?(?:\s+size)?\b)',
    caseSensitive: false,
  );
  static final RegExp _subsystemLabel = RegExp(
    r'(?:rocksdb|memtable|block_cache|cache|pdu|auth_chain)',
    caseSensitive: false,
  );
  static final RegExp _ramLabel = RegExp(
    r'^(?:ram|memory|memory\s+usage|process\s+memory|heap|total\s+ram)$',
    caseSensitive: false,
  );

  static final RegExp _versionPattern = RegExp(
    r'\b(?:conduit\s+(?:version\s+)?v?|version\s*[:=]\s*v?|v)?(\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?)\b',
    caseSensitive: false,
  );
  static final RegExp _versionKeyword = RegExp(
    r'\b(conduit|version)\b',
    caseSensitive: false,
  );

  static final RegExp _uptimeKeyword = RegExp(
    r'\b(uptime|running\s+for|up\s+for|been\s+up)\b|^\s*up\s+\d',
    caseSensitive: false,
  );
  static final RegExp _durationToken = RegExp(
    r'(\d+)\s*(weeks?|w|days?|d|hours?|hrs?|h|milliseconds?|ms|minutes?|mins?|m|seconds?|secs?|s)(?![A-Za-z])',
    caseSensitive: false,
  );
  static final RegExp _clockDuration = RegExp(
    r'(?:(\d+)\s*(?:days?|d)[,\s]+)?(\d{1,4}):([0-5]\d):([0-5]\d)\b',
    caseSensitive: false,
  );

  static final RegExp _userId = RegExp(
    r'@([^:\s,;|()\[\]`]+):([A-Za-z0-9.-]+(?::\d+)?)',
  );
  static final RegExp _explicitStatus = RegExp(
    r'\bstatus\s*[:=]\s*([A-Za-z_-]+)',
    caseSensitive: false,
  );
  static final RegExp _statusWord = RegExp(
    r'\b(deactivated|disabled|inactive|banned|suspended|locked|pending|active)\b',
    caseSensitive: false,
  );
  static final RegExp _usersHeader = RegExp(
    r'\b(list\s+of\s+users|local\s+users|registered\s+users|found\s+\d+\s+users?|users\s*\(\d+\)|accounts\s*\(\d+\)|users:)\b',
    caseSensitive: false,
  );

  static final RegExp _roomId = RegExp(
    r'!(?:([^:\s,;|()\[\]`]+):([A-Za-z0-9.-]+(?::\d+)?)|([A-Za-z0-9_.-]{10,})(?![A-Za-z0-9_.-]|:[A-Za-z0-9.-]))',
  );
  static final RegExp _roomAlias = RegExp(
    r'#([^:\s,;|()\[\]`]+):([A-Za-z0-9.-]+(?::\d+)?)',
  );
  static final RegExp _membersKeyValue = RegExp(
    r'\bmembers?\s*[:=]\s*(\d+)\b',
    caseSensitive: false,
  );
  static final RegExp _membersCountFirst = RegExp(
    r'\b(\d+)\s+members?\b',
    caseSensitive: false,
  );
  static final RegExp _roomNameKeyValue = RegExp(
    r'\bname\s*[:=]\s*([^|,\t]+)',
    caseSensitive: false,
  );
  static final RegExp _roomAliasKeyValue = RegExp(
    r'\balias\s*[:=]\s*([^|,\t]+)',
    caseSensitive: false,
  );
  static final RegExp _roomVersionKeyValue = RegExp(
    r'\b(?:room\s+)?(?:version|ver)\s*[:=]\s*([A-Za-z0-9._-]+)',
    caseSensitive: false,
  );
  static final RegExp _roomVersionShort = RegExp(
    r'(?:^|[\s(,|\[])v(\d+(?:\.\d+)?)(?=$|[\s),|\]])',
    caseSensitive: false,
  );
  static final RegExp _roomsHeader = RegExp(
    r'\b(?:list\s+of\s+rooms|known\s+rooms|found\s+\d+\s+rooms?|rooms\s*\(\d+\))\b|\brooms\s*:',
    caseSensitive: false,
  );
  static final RegExp _roomsHeadingLine = RegExp(
    r'^rooms\s*:$',
    caseSensitive: false,
  );
  static final RegExp _verboseMemoryPrefix = RegExp(
    r'^(?:approximate\s+memory\s+usage\s+(?:of|by|for|in)\s+|memory\s+usage\s+(?:of|by|for|in)\s+)',
    caseSensitive: false,
  );

  static final RegExp _federationKeyword = RegExp(
    r'\bfederat(?:ion|ed|ing|e)\b',
    caseSensitive: false,
  );
  static final RegExp _domainPattern = RegExp(
    r'^([A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)+(?::\d+)?)\b(.*)$',
  );
  static final RegExp _serverRoomCount = RegExp(
    r'\b(\d+)\s+rooms?\b|\brooms?\s*[:=]\s*(\d+)\b',
    caseSensitive: false,
  );

  static final RegExp _helpHeader = RegExp(
    r'\b(available\s+commands|admin\s+commands|subcommands|print\s+this\s+message\s+or\s+the\s+help)\b|^\s*(?:usage|commands)\s*:',
    caseSensitive: false,
    multiLine: true,
  );
  static final RegExp _knownCommandRoot = RegExp(
    r'^(?:help|server|users|rooms|federation|media|appservices|debug|check|query|config)\b',
    caseSensitive: false,
  );

  static final RegExp _tableDivider = RegExp(
    r'^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)+\|?\s*$',
  );
  static final RegExp _asciiBorder = RegExp(r'^\s*\+(?:-+\+){2,}\s*$');

  static final RegExp _keyValueLine = RegExp(
    r'^([A-Za-z][A-Za-z0-9_.\-/ ]{0,55}?)\s*([:=])\s*(.+)$',
  );
  static final RegExp _proseStarter = RegExp(
    r'^(?:error|warning|warn|note|tip|hint|usage|failed|info|notice)$',
    caseSensitive: false,
  );

  /// Returns `true` when [msg] originates from the Conduit admin bot.
  static bool isBotMessage(ChatMessage msg, {String? serverName}) {
    final sender = msg.senderId.trim().toLowerCase();
    final normalizedServer = serverName?.trim().toLowerCase();

    if (msg.isNotice) {
      return !msg.isOwn || sender.startsWith('@conduit:');
    }

    if (sender.startsWith('@conduit:')) {
      if (normalizedServer != null && normalizedServer.isNotEmpty) {
        return sender == '@conduit:$normalizedServer';
      }
      return true;
    }

    return false;
  }

  /// Returns `true` when [msg] is a command addressed to the Conduit admin bot.
  static bool isBotCommandMessage(ChatMessage msg, {String? serverName}) {
    final trimmed = msg.body.trim().toLowerCase();
    if (trimmed.isEmpty) return false;
    if (trimmed.startsWith('!admin')) return true;

    final normalizedServer = serverName?.trim().toLowerCase();
    if (normalizedServer != null && normalizedServer.isNotEmpty) {
      if (trimmed.startsWith('@conduit:$normalizedServer:')) {
        return true;
      }
    }

    return trimmed.startsWith('@conduit:');
  }

  /// Returns `true` when [msg] belongs to the bot command/reply thread rather
  /// than human admin chat.
  static bool isBotThreadMessage(ChatMessage msg, {String? serverName}) {
    return isBotMessage(msg, serverName: serverName) ||
        isBotCommandMessage(msg, serverName: serverName);
  }

  /// Returns `true` when a bot message represents an important server event
  /// (new user registrations, updates, warnings, or non-CLI runtime errors)
  /// that should surface in **Admins Chat** and trigger admin notifications.
  static bool isImportantBotAlert(ChatMessage msg, {String? serverName}) {
    if (!isBotMessage(msg, serverName: serverName)) return false;
    final lower = msg.body.trim().toLowerCase();
    if (lower.isEmpty) return false;

    // Exclude routine CLI usage/typo replies from commands run in Bot Thread.
    if (lower.contains('unrecognized subcommand') ||
        lower.contains('usage: @conduit:') ||
        lower.contains("for more information, try '--help'")) {
      return false;
    }

    return _importantAlertPattern.hasMatch(lower);
  }

  static final RegExp _importantAlertPattern = RegExp(
    r'\b('
    r'new user|user registered|account created|successfully registered|'
    r'update available|new version|security update|upgrade recommended|'
    r'warning|warn:|critical|fatal|panic|crashed|out of memory|'
    r'failed to|connection lost|federation error|database error|'
    r'server error|disk full|rate limit exceeded|blocked media alert'
    r')\b',
    caseSensitive: false,
  );

  /// Parses a single [ChatMessage] from the Conduit admin bot into structured data.
  static AdminParsedReply parseMessage(ChatMessage msg) {
    final rawText = msg.body;
    final timestamp = msg.timestamp;
    final cleaned = _normalizeAndStripFences(rawText);

    if (cleaned.trim().isEmpty) {
      return AdminParsedReply(
        messageId: msg.id,
        kind: AdminReplyKind.raw,
        timestamp: timestamp,
        rawText: rawText,
      );
    }

    final lines = cleaned.split('\n');
    final nonEmptyLines = lines
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);

    // 0. Never misclassify CLI error/usage messages (e.g. "Usage: @conduit:server: <COMMAND>")
    // as users, rooms, version, or memory reports.
    final lowerCleaned = cleaned.toLowerCase();
    final isCliErrorOrUsage = lowerCleaned.startsWith('error:') ||
        lowerCleaned.contains('unrecognized subcommand') ||
        lowerCleaned.contains('usage: @conduit:') ||
        lowerCleaned.contains("for more information, try '--help'") ||
        lowerCleaned.contains('for more information, try --help');
    if (isCliErrorOrUsage) {
      return AdminParsedReply(
        messageId: msg.id,
        kind: AdminReplyKind.raw,
        timestamp: timestamp,
        rawText: rawText,
      );
    }

    // 1. Check pipe / ASCII tables first (unless lines are room key-value listings).
    final table = _parseTable(lines);
    if (table != null) {
      if (_federationKeyword.hasMatch(cleaned)) {
        final rooms = _parseRooms(lines);
        final servers = _parseFederationServers(lines, rooms, table: table);
        return AdminParsedReply(
          messageId: msg.id,
          kind: AdminReplyKind.federation,
          timestamp: timestamp,
          rawText: rawText,
          rooms: rooms,
          servers: servers,
          table: table,
        );
      }

      final tableRooms = _parseRoomsFromTable(table);
      if (tableRooms.isNotEmpty) {
        return AdminParsedReply(
          messageId: msg.id,
          kind: AdminReplyKind.rooms,
          timestamp: timestamp,
          rawText: rawText,
          rooms: tableRooms,
          table: table,
        );
      }

      return AdminParsedReply(
        messageId: msg.id,
        kind: AdminReplyKind.table,
        timestamp: timestamp,
        rawText: rawText,
        table: table,
      );
    }

    // 2. Federation replies (rooms and/or remote server counts).
    if (_federationKeyword.hasMatch(cleaned)) {
      final rooms = _parseRooms(lines);
      final servers = _parseFederationServers(lines, rooms);
      if (rooms.isNotEmpty || servers.isNotEmpty) {
        return AdminParsedReply(
          messageId: msg.id,
          kind: AdminReplyKind.federation,
          timestamp: timestamp,
          rawText: rawText,
          rooms: rooms,
          servers: servers,
        );
      }
    }

    // 3. Help output.
    final helpCommands = _parseHelp(lines);
    if (helpCommands.isNotEmpty) {
      return AdminParsedReply(
        messageId: msg.id,
        kind: AdminReplyKind.help,
        timestamp: timestamp,
        rawText: rawText,
        helpCommands: helpCommands,
      );
    }

    // 4. Memory usage reports.
    final memoryReport = _parseMemory(lines, timestamp: timestamp, rawText: rawText);
    if (memoryReport != null) {
      return AdminParsedReply(
        messageId: msg.id,
        kind: AdminReplyKind.memory,
        timestamp: timestamp,
        rawText: rawText,
        memory: memoryReport,
      );
    }

    // 5. Room listings.
    final rooms = _parseRooms(lines);
    if (rooms.isNotEmpty &&
        (_roomsHeader.hasMatch(cleaned) || _hasStructuredRoomLines(nonEmptyLines))) {
      return AdminParsedReply(
        messageId: msg.id,
        kind: AdminReplyKind.rooms,
        timestamp: timestamp,
        rawText: rawText,
        rooms: rooms,
      );
    }

    // 6. User listings.
    final users = _parseUsers(lines);
    if (users.isNotEmpty &&
        (_usersHeader.hasMatch(cleaned) || _hasStructuredUserLines(nonEmptyLines))) {
      return AdminParsedReply(
        messageId: msg.id,
        kind: AdminReplyKind.users,
        timestamp: timestamp,
        rawText: rawText,
        users: users,
      );
    }

    // 7. Server version (short replies only so key-value blocks stay keyValue).
    final version = _parseVersion(nonEmptyLines);
    if (version != null) {
      return AdminParsedReply(
        messageId: msg.id,
        kind: AdminReplyKind.version,
        timestamp: timestamp,
        rawText: rawText,
        version: version,
      );
    }

    // 8. Server uptime (short replies without memory/room/user noise).
    final uptimeReport = _parseUptime(
      nonEmptyLines,
      timestamp: timestamp,
      rawText: rawText,
    );
    if (uptimeReport != null) {
      return AdminParsedReply(
        messageId: msg.id,
        kind: AdminReplyKind.uptime,
        timestamp: timestamp,
        rawText: rawText,
        uptime: uptimeReport,
      );
    }

    // 9. Generic key-value blocks.
    final keyValues = _parseKeyValues(nonEmptyLines);
    if (keyValues.isNotEmpty) {
      return AdminParsedReply(
        messageId: msg.id,
        kind: AdminReplyKind.keyValue,
        timestamp: timestamp,
        rawText: rawText,
        keyValues: keyValues,
      );
    }

    return AdminParsedReply(
      messageId: msg.id,
      kind: AdminReplyKind.raw,
      timestamp: timestamp,
      rawText: rawText,
    );
  }

  /// Scans [messages] chronologically and builds an aggregated admin snapshot.
  static AdminDashboardSnapshot buildSnapshot(
    List<ChatMessage> messages, {
    String? serverName,
  }) {
    final indexed = <({int index, ChatMessage msg})>[];
    for (var i = 0; i < messages.length; i++) {
      final msg = messages[i];
      if (isBotMessage(msg, serverName: serverName)) {
        indexed.add((index: i, msg: msg));
      }
    }

    indexed.sort((a, b) {
      final byTime = a.msg.timestampMs.compareTo(b.msg.timestampMs);
      if (byTime != 0) return byTime;
      return a.index.compareTo(b.index);
    });

    String? version;
    AdminUptimeReport? uptime;
    AdminMemoryReport? memory;
    final memoryHistory = <AdminMemorySample>[];
    var users = const <AdminUserEntry>[];
    var rooms = const <AdminRoomEntry>[];
    var servers = const <AdminServerEntry>[];
    var helpCommands = const <AdminHelpCommand>[];
    final allParsed = <AdminParsedReply>[];

    for (final item in indexed) {
      final parsed = parseMessage(item.msg);
      allParsed.add(parsed);

      if (parsed.version != null) {
        version = parsed.version;
      }
      if (parsed.uptime != null) {
        uptime = parsed.uptime;
      }
      if (parsed.memory != null) {
        memory = parsed.memory;
        memoryHistory.add(
          AdminMemorySample(
            timestamp: parsed.timestamp,
            totalMb: parsed.memory!.totalMb,
          ),
        );
      }
      if (parsed.users.isNotEmpty) {
        final onlyBot = parsed.users.length == 1 &&
            parsed.users.first.localpart.toLowerCase() == 'conduit';
        if (!onlyBot || users.isEmpty) {
          users = parsed.users;
        }
      }
      if (parsed.kind == AdminReplyKind.rooms && parsed.rooms.isNotEmpty) {
        rooms = parsed.rooms;
      } else if (parsed.kind == AdminReplyKind.federation) {
        if (parsed.servers.isNotEmpty) {
          servers = parsed.servers;
        }
        if (rooms.isEmpty && parsed.rooms.isNotEmpty) {
          rooms = parsed.rooms;
        }
      } else if (parsed.servers.isNotEmpty) {
        servers = parsed.servers;
      }
      if (parsed.helpCommands.isNotEmpty) {
        helpCommands = parsed.helpCommands;
      }
    }

    final recentReplies = List<AdminParsedReply>.unmodifiable(
      allParsed.reversed.take(_maxRecentReplies),
    );

    return AdminDashboardSnapshot(
      version: version,
      uptime: uptime,
      memory: memory,
      memoryHistory: List<AdminMemorySample>.unmodifiable(memoryHistory),
      users: List<AdminUserEntry>.unmodifiable(users),
      rooms: List<AdminRoomEntry>.unmodifiable(rooms),
      servers: List<AdminServerEntry>.unmodifiable(servers),
      helpCommands: List<AdminHelpCommand>.unmodifiable(helpCommands),
      recentReplies: recentReplies,
      totalBotReplies: allParsed.length,
    );
  }

  static String _normalizeAndStripFences(String raw) {
    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final blocks = MarkdownBlocks.parse(normalized);
    final joined = blocks.map((b) => b.content).join('\n');
    // Also clean lone unclosed fence lines if any.
    final lines = joined.split('\n');
    if (lines.isNotEmpty && lines.first.trim().startsWith('```')) {
      lines.removeAt(0);
    }
    if (lines.isNotEmpty && lines.last.trim() == '```') {
      lines.removeLast();
    }
    return lines.join('\n').trim();
  }

  static String _stripBackticks(String value) =>
      value.replaceAll('`', '').trim();

  static String _stripBullet(String line) =>
      line.replaceFirst(_bulletPrefix, '').trim();

  static String _trimTrailingPunctuation(String token) =>
      token.replaceFirst(RegExp(r'[.,;:!?\)\]]+$'), '');

  static AdminTableData? _parseTable(List<String> lines) {
    final pipeIndices = <int>[];
    var hasAsciiBorder = false;

    for (var i = 0; i < lines.length; i++) {
      final trimmed = lines[i].trim();
      if (_asciiBorder.hasMatch(trimmed)) {
        hasAsciiBorder = true;
        continue;
      }
      if (trimmed.contains('|') && _splitPipeRow(trimmed).length >= 2) {
        pipeIndices.add(i);
      }
    }

    if (pipeIndices.length < 2) return null;

    // Group contiguous pipe/border lines and pick the largest block.
    final blocks = <List<String>>[];
    var current = <String>[];
    var prevIdx = -2;
    for (final idx in pipeIndices) {
      final gapOnlyBorders = current.isNotEmpty &&
          idx > prevIdx + 1 &&
          lines
              .sublist(prevIdx + 1, idx)
              .every((l) => l.trim().isEmpty || _asciiBorder.hasMatch(l.trim()));
      if (current.isEmpty || idx == prevIdx + 1 || gapOnlyBorders) {
        current.add(lines[idx].trim());
      } else {
        blocks.add(current);
        current = [lines[idx].trim()];
      }
      prevIdx = idx;
    }
    if (current.isNotEmpty) {
      blocks.add(current);
    }

    List<String>? bestBlock;
    for (final block in blocks) {
      if (bestBlock == null || block.length > bestBlock.length) {
        bestBlock = block;
      }
    }
    if (bestBlock == null || bestBlock.length < 2) return null;

    final hasDivider = bestBlock.length >= 2 && _tableDivider.hasMatch(bestBlock[1]);
    if (!hasDivider && !hasAsciiBorder) {
      // Distinguish tables from Conduit pipe-delimited room/user lists.
      final firstRow = bestBlock.first;
      if (_roomId.hasMatch(firstRow) || _userId.hasMatch(firstRow)) {
        return null;
      }
      final allBordered = bestBlock.every((l) => l.startsWith('|') && l.endsWith('|'));
      if (!allBordered && bestBlock.length < 3) {
        return null;
      }
      if (firstRow.contains(':') &&
          RegExp(r'\b(members?|name|alias|status|version)\s*:', caseSensitive: false)
              .hasMatch(firstRow)) {
        return null;
      }
    }

    final headerCells = _splitPipeRow(bestBlock.first)
        .map(_stripBackticks)
        .toList(growable: false);
    if (headerCells.length < 2) return null;

    final startRow = hasDivider ? 2 : 1;
    final rows = <List<String>>[];
    for (var i = startRow; i < bestBlock.length; i++) {
      final line = bestBlock[i];
      if (_tableDivider.hasMatch(line) || _asciiBorder.hasMatch(line)) {
        continue;
      }
      final cells = _splitPipeRow(line).map(_stripBackticks).toList();
      if (cells.isEmpty || cells.every((c) => c.isEmpty)) continue;
      while (cells.length < headerCells.length) {
        cells.add('');
      }
      rows.add(List<String>.unmodifiable(cells));
    }

    if (rows.isEmpty) return null;
    return AdminTableData(
      headers: List<String>.unmodifiable(headerCells),
      rows: List<List<String>>.unmodifiable(rows),
    );
  }

  static List<String> _splitPipeRow(String line) {
    var trimmed = line.trim();
    if (trimmed.startsWith('|')) {
      trimmed = trimmed.substring(1);
    }
    if (trimmed.endsWith('|')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed.split('|').map((cell) => cell.trim()).toList(growable: false);
  }

  static double _toMegabytes(double value, String unit) {
    switch (unit.toLowerCase()) {
      case 'b':
      case 'byte':
      case 'bytes':
        return value / (1024 * 1024);
      case 'kb':
      case 'kib':
        return value / 1024;
      case 'mb':
      case 'mib':
        return value;
      case 'gb':
      case 'gib':
        return value * 1024;
      case 'tb':
      case 'tib':
        return value * 1024 * 1024;
      default:
        return value;
    }
  }

  static String? _inferMemoryCategory(String label, String? activeSection) {
    if (activeSection != null && activeSection.isNotEmpty) {
      return activeSection;
    }
    final lower = label.toLowerCase();
    if (lower.contains('rocksdb') ||
        lower.contains('memtable') ||
        lower.contains('block_cache') ||
        lower.contains('sst') ||
        lower.contains('wal')) {
      return 'RocksDB';
    }
    if (lower.contains('jemalloc') ||
        lower.contains('allocated') ||
        lower.contains('active') ||
        lower.contains('mapped') ||
        lower.contains('metadata') ||
        lower.contains('retained')) {
      return 'Allocator';
    }
    if (lower.contains('cache') ||
        lower.contains('pdu') ||
        lower.contains('auth_chain')) {
      return 'Cache';
    }
    if (lower.contains('rss') ||
        lower.contains('resident') ||
        lower.contains('ram') ||
        lower.contains('process') ||
        lower.contains('heap') ||
        lower.contains('total') ||
        lower.contains('memory')) {
      return 'Process';
    }
    return null;
  }

  static String _titleCaseLabel(String text) {
    final cleaned = text
        .replaceAll('_', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return cleaned;
    return cleaned
        .split(' ')
        .map((word) {
          if (word.isEmpty) return word;
          if (word.contains('-')) {
            return word
                .split('-')
                .map((part) => part.isEmpty
                    ? part
                    : '${part[0].toUpperCase()}${part.substring(1).toLowerCase()}')
                .join('-');
          }
          return '${word[0].toUpperCase()}${word.substring(1).toLowerCase()}';
        })
        .join(' ');
  }

  static ({String label, String? category}) _simplifyMemoryBucket(
    String rawLabel,
    String? activeSection,
  ) {
    final lower = rawLabel.toLowerCase();
    if (lower.contains('un-flushed') || lower.contains('unflushed')) {
      return (label: 'Unflushed Buffers', category: 'Pending disk writes');
    }
    if (lower.contains('all the mem') ||
        lower.contains('mem-tables') ||
        lower.contains('memtable')) {
      return (label: 'Active Tables', category: 'In-memory write buffers');
    }
    if (lower.contains('cache pinn') || lower.contains('pinned')) {
      return (label: 'Pinned Cache', category: 'Locked hot cache');
    }
    if (lower.contains('by cache') || lower.contains('block cache')) {
      return (label: 'Read Cache', category: 'Cached DB blocks');
    }
    if (lower.contains('table reader') || lower.contains('table-reader')) {
      return (label: 'Index Readers', category: 'DB file indexes');
    }
    if (_verboseMemoryPrefix.hasMatch(rawLabel)) {
      final stripped = rawLabel.replaceFirst(_verboseMemoryPrefix, '').trim();
      if (stripped.isNotEmpty) {
        return (
          label: _titleCaseLabel(stripped),
          category: _inferMemoryCategory(rawLabel, activeSection),
        );
      }
    }
    return (
      label: rawLabel,
      category: _inferMemoryCategory(rawLabel, activeSection),
    );
  }

  static AdminMemoryReport? _parseMemory(
    List<String> lines, {
    required DateTime timestamp,
    required String rawText,
  }) {
    final buckets = <AdminMemoryBucket>[];
    String? activeSection;
    var sawMemoryKeyword = false;
    var dataLineCount = 0;

    for (final rawLine in lines) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;

      if (_memoryKeyword.hasMatch(trimmed)) {
        sawMemoryKeyword = true;
      }

      final stripped = _stripBullet(trimmed);
      // Section header line like "jemalloc:" or "RocksDB:".
      if (stripped.endsWith(':') && !_memoryValue.hasMatch(stripped)) {
        final heading = _stripBackticks(stripped.substring(0, stripped.length - 1));
        if (heading.isNotEmpty &&
            !heading.toLowerCase().contains('memory usage') &&
            !heading.toLowerCase().contains('server memory')) {
          activeSection = heading;
        }
        continue;
      }

      // Skip generic heading lines without values.
      if (!_memoryValue.hasMatch(stripped)) {
        continue;
      }
      dataLineCount++;

      String label;
      String rawValue;
      final sepMatch = RegExp(r'^([^:=]+?)\s*[:=]\s*(.+)$').firstMatch(stripped);
      if (sepMatch != null) {
        label = _stripBackticks(sepMatch.group(1)!.trim());
        rawValue = _stripBackticks(sepMatch.group(2)!.trim());
      } else {
        final unitMatch = _memoryValue.firstMatch(stripped);
        if (unitMatch == null) continue;
        label = _stripBackticks(stripped.substring(0, unitMatch.start).trim());
        rawValue = _stripBackticks(unitMatch.group(0)!.trim());
        if (label.isEmpty) {
          label = activeSection ?? 'memory';
        }
      }

      final unitMatch = _memoryValue.firstMatch(rawValue);
      if (unitMatch == null) continue;
      final numeric = double.tryParse(unitMatch.group(1)!.replaceAll(',', ''));
      if (numeric == null) continue;
      final unit = unitMatch.group(2)!;

      final mb = _toMegabytes(numeric, unit);
      final simplified = _simplifyMemoryBucket(label, activeSection);
      buckets.add(
        AdminMemoryBucket(
          label: simplified.label,
          megabytes: mb,
          rawValue: rawValue,
          category: simplified.category,
        ),
      );
    }

    if (buckets.isEmpty) return null;

    final nonEmptyCount = lines.where((l) => l.trim().isNotEmpty).length;
    if (!sawMemoryKeyword && dataLineCount < nonEmptyCount - 1) {
      return null;
    }

    final totalMb = _computeTotalMb(buckets);
    return AdminMemoryReport(
      buckets: List<AdminMemoryBucket>.unmodifiable(buckets),
      totalMb: totalMb,
      timestamp: timestamp,
      rawText: rawText,
    );
  }

  static double _computeTotalMb(List<AdminMemoryBucket> buckets) {
    // 1. Prefer an explicit overall total row.
    double? explicitTotal;
    for (final b in buckets) {
      final norm = b.label.trim().toLowerCase();
      if (_overallTotalLabel.hasMatch(norm)) {
        if (explicitTotal == null || b.megabytes > explicitTotal) {
          explicitTotal = b.megabytes;
        }
      }
    }
    if (explicitTotal != null) return explicitTotal;

    // 2. Otherwise prefer process RSS / resident memory (not subsystem caches).
    double? rss;
    for (final b in buckets) {
      final norm = b.label.trim().toLowerCase();
      if (_rssLabel.hasMatch(norm) && !_subsystemLabel.hasMatch(norm)) {
        if (rss == null || b.megabytes > rss) {
          rss = b.megabytes;
        }
      }
    }
    if (rss != null) return rss;

    // 3. Otherwise prefer a standalone RAM / process memory summary row.
    double? ram;
    for (final b in buckets) {
      final norm = b.label.trim().toLowerCase();
      if (_ramLabel.hasMatch(norm)) {
        if (ram == null || b.megabytes > ram) {
          ram = b.megabytes;
        }
      }
    }
    if (ram != null) return ram;

    // 4. Fallback: sum non-summary buckets (skipping subsystem *_total rows
    //    if sibling buckets exist to avoid double-counting).
    final hasNonTotal = buckets.any(
      (b) => !RegExp(r'(^total_|_total$|\btotal\b)', caseSensitive: false)
          .hasMatch(b.label),
    );
    var sum = 0.0;
    for (final b in buckets) {
      final isSubsystemTotal = RegExp(
        r'(^total_|_total$|\btotal\b)',
        caseSensitive: false,
      ).hasMatch(b.label);
      if (hasNonTotal && isSubsystemTotal) continue;
      sum += b.megabytes;
    }
    return sum;
  }

  static List<AdminUserEntry> _parseUsers(List<String> lines) {
    final byId = <String, AdminUserEntry>{};

    for (final rawLine in lines) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;
      final lower = trimmed.toLowerCase();
      if (lower.startsWith('usage:') ||
          lower.startsWith('error:') ||
          lower.contains('@conduit:') && lower.contains('<command>')) {
        continue;
      }
      final stripped = _stripBullet(trimmed);
      final match = _userId.firstMatch(stripped);
      if (match == null) continue;

      final localpart = match.group(1)!;
      if (localpart.toLowerCase() == 'conduit') continue;
      final server = _trimTrailingPunctuation(match.group(2)!);
      final userId = '@$localpart:$server';

      final before = stripped.substring(0, match.start).trim();
      final after = stripped.substring(match.end).trim();
      final remainder = [before, after]
          .where((part) => part.isNotEmpty)
          .join(' ')
          .replaceAll('`', '')
          .trim();

      var status = 'active';
      var noteText = remainder;

      final explicitMatch = _explicitStatus.firstMatch(noteText);
      if (explicitMatch != null) {
        status = explicitMatch.group(1)!.toLowerCase();
        noteText = noteText.replaceRange(explicitMatch.start, explicitMatch.end, ' ');
      } else {
        final statusMatch = _statusWord.firstMatch(noteText);
        if (statusMatch != null) {
          final rawStatus = statusMatch.group(1)!.toLowerCase();
          status = (rawStatus == 'disabled' || rawStatus == 'inactive')
              ? 'deactivated'
              : rawStatus;
          noteText = noteText.replaceRange(statusMatch.start, statusMatch.end, ' ');
        }
      }

      // Clean leftover delimiters and empty parentheses.
      noteText = noteText
          .replaceAll(RegExp(r'\b(?:display|name|user)\s*[:=]\s*', caseSensitive: false), '')
          .replaceAll(RegExp(r'\(\s*[,;:\-|]*\s*\)'), '')
          .replaceAll(RegExp(r'^[\s|,;:\-–—]+|[\s|,;:\-–—]+$'), '')
          .replaceAll(RegExp(r'^\(([^()]+)\)$'), r'$1')
          .replaceAll(RegExp(r'\s{2,}'), ' ')
          .trim();

      final note = noteText.isEmpty ? null : noteText;
      final existing = byId[userId];
      if (existing == null ||
          (existing.note == null && note != null) ||
          (existing.status == 'active' && status != 'active')) {
        byId[userId] = AdminUserEntry(
          userId: userId,
          localpart: localpart,
          server: server,
          status: status,
          note: note ?? existing?.note,
        );
      }
    }

    return List<AdminUserEntry>.unmodifiable(byId.values);
  }

  static bool _hasStructuredUserLines(List<String> nonEmptyLines) {
    var matched = 0;
    for (final line in nonEmptyLines) {
      final stripped = _stripBullet(line);
      if (stripped.startsWith('@') || stripped.startsWith('`@')) {
        if (_userId.hasMatch(stripped)) matched++;
      }
    }
    return matched > 0;
  }

  static String _extractRoomId(RegExpMatch match) {
    final local = match.group(1);
    final server = match.group(2);
    if (local != null && server != null) {
      return '!$local:${_trimTrailingPunctuation(server)}';
    }
    return '!${_trimTrailingPunctuation(match.group(3)!)}';
  }

  static List<AdminRoomEntry> _parseRooms(List<String> lines) {
    final byId = <String, AdminRoomEntry>{};

    for (final rawLine in lines) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;
      final stripped = _stripBullet(trimmed);
      if (_roomsHeadingLine.hasMatch(stripped)) continue;
      final roomMatch = _roomId.firstMatch(stripped);
      if (roomMatch == null) continue;

      final roomId = _extractRoomId(roomMatch);

      // Split into fields when pipe/tab/comma separated.
      final segments = stripped.contains('\t')
          ? stripped.split('\t')
          : stripped.contains('|')
              ? stripped.split('|')
              : stripped.contains(',')
                  ? stripped.split(',')
                  : <String>[stripped];

      String? alias;
      int? memberCount;
      String? version;
      String? name;
      final freeCells = <String>[];

      final aliasMatch = _roomAlias.firstMatch(stripped);
      if (aliasMatch != null) {
        alias = '#${aliasMatch.group(1)!}:${_trimTrailingPunctuation(aliasMatch.group(2)!)}';
      }

      final membersKv = _membersKeyValue.firstMatch(stripped);
      if (membersKv != null) {
        memberCount = int.tryParse(membersKv.group(1)!);
      } else {
        final membersFirst = _membersCountFirst.firstMatch(stripped);
        if (membersFirst != null) {
          memberCount = int.tryParse(membersFirst.group(1)!);
        }
      }

      final nameKv = _roomNameKeyValue.firstMatch(stripped);
      if (nameKv != null) {
        final candidate = _stripBackticks(nameKv.group(1)!).trim();
        if (candidate.isNotEmpty) name = candidate;
      }

      final aliasKv = _roomAliasKeyValue.firstMatch(stripped);
      if (alias == null && aliasKv != null) {
        final candidate = _stripBackticks(aliasKv.group(1)!).trim();
        if (candidate.startsWith('#')) alias = candidate;
      }

      final verKv = _roomVersionKeyValue.firstMatch(stripped);
      if (verKv != null) {
        version = verKv.group(1)!.trim();
      } else {
        final verShort = _roomVersionShort.firstMatch(stripped);
        if (verShort != null) {
          version = verShort.group(1)!;
        }
      }

      if (segments.length > 1) {
        for (final rawSeg in segments) {
          final seg = _stripBackticks(rawSeg.trim());
          if (seg.isEmpty) continue;
          if (_roomId.hasMatch(seg)) {
            // Check if text follows the roomId inside the same cell.
            final localMatch = _roomId.firstMatch(seg)!;
            final trailing = seg
                .substring(localMatch.end)
                .replaceFirst(RegExp(r'^[\s:–—\-]+'), '')
                .trim();
            if (trailing.isNotEmpty &&
                !_membersKeyValue.hasMatch(trailing) &&
                !_membersCountFirst.hasMatch(trailing) &&
                !_roomNameKeyValue.hasMatch(trailing) &&
                !_roomAliasKeyValue.hasMatch(trailing) &&
                !_roomVersionKeyValue.hasMatch(trailing) &&
                !_roomAlias.hasMatch(trailing)) {
              freeCells.add(trailing);
            }
            continue;
          }
          if (_roomAliasKeyValue.hasMatch(seg) ||
              (alias != null && seg == alias)) {
            continue;
          }
          if (_membersKeyValue.hasMatch(seg) || _membersCountFirst.hasMatch(seg)) {
            continue;
          }
          if (_roomVersionKeyValue.hasMatch(seg) ||
              RegExp(r'^v\d+(?:\.\d+)?$', caseSensitive: false).hasMatch(seg)) {
            continue;
          }
          if (_roomNameKeyValue.hasMatch(seg)) {
            continue;
          }
          if (RegExp(r'^\d+$').hasMatch(seg)) {
            memberCount ??= int.tryParse(seg);
            continue;
          }
          freeCells.add(seg);
        }
      } else {
        // Single-segment format: strip matched tokens to uncover room name.
        var leftover = stripped;
        leftover = leftover.replaceFirst(_roomId, ' ');
        if (aliasMatch != null) {
          leftover = leftover.replaceFirst(_roomAlias, ' ');
        }
        leftover = leftover.replaceAll(_membersKeyValue, ' ');
        leftover = leftover.replaceAll(_membersCountFirst, ' ');
        leftover = leftover.replaceAll(_roomVersionKeyValue, ' ');
        leftover = leftover.replaceAll(_roomVersionShort, ' ');
        leftover = leftover
            .replaceAll('`', '')
            .replaceAll(RegExp(r'\(\s*[,;:\-|]*\s*\)'), '')
            .replaceAll(RegExp(r'^[\s|,;:\-–—]+|[\s|,;:\-–—]+$'), '')
            .replaceAll(RegExp(r'\s{2,}'), ' ')
            .trim();
        if (leftover.isNotEmpty) {
          freeCells.add(leftover);
        }
      }

      name ??= freeCells.isNotEmpty ? freeCells.first : (alias ?? roomId);

      byId[roomId] = AdminRoomEntry(
        roomId: roomId,
        name: name,
        alias: alias,
        memberCount: memberCount,
        version: version,
      );
    }

    return List<AdminRoomEntry>.unmodifiable(byId.values);
  }

  static bool _hasStructuredRoomLines(List<String> nonEmptyLines) {
    var matched = 0;
    for (final line in nonEmptyLines) {
      final stripped = _stripBullet(line);
      if (stripped.startsWith('!') || stripped.startsWith('`!')) {
        if (_roomId.hasMatch(stripped)) matched++;
      }
    }
    return matched > 0;
  }

  static List<AdminRoomEntry> _parseRoomsFromTable(AdminTableData table) {
    final lowerHeaders = table.headers.map((h) => h.toLowerCase()).toList();
    final idCol = lowerHeaders.indexWhere((h) => h.contains('room') && h.contains('id'));
    final nameCol = lowerHeaders.indexWhere((h) => h.contains('name'));
    final aliasCol = lowerHeaders.indexWhere((h) => h.contains('alias'));
    final memberCol = lowerHeaders.indexWhere((h) => h.contains('member'));
    final versionCol = lowerHeaders.indexWhere((h) => h.contains('ver'));

    final entries = <AdminRoomEntry>[];
    for (final row in table.rows) {
      String? roomId;
      if (idCol >= 0 && idCol < row.length && _roomId.hasMatch(row[idCol])) {
        final m = _roomId.firstMatch(row[idCol])!;
        roomId = _extractRoomId(m);
      } else {
        for (final cell in row) {
          final m = _roomId.firstMatch(cell);
          if (m != null) {
            roomId = _extractRoomId(m);
            break;
          }
        }
      }
      if (roomId == null) continue;

      final alias = (aliasCol >= 0 && aliasCol < row.length && row[aliasCol].isNotEmpty)
          ? row[aliasCol]
          : null;
      final memberCount = (memberCol >= 0 && memberCol < row.length)
          ? int.tryParse(row[memberCol].replaceAll(RegExp(r'[^0-9]'), ''))
          : null;
      final version =
          (versionCol >= 0 && versionCol < row.length && row[versionCol].isNotEmpty)
              ? row[versionCol]
              : null;
      final rawName = (nameCol >= 0 && nameCol < row.length && row[nameCol].isNotEmpty)
          ? row[nameCol]
          : (alias ?? roomId);

      entries.add(
        AdminRoomEntry(
          roomId: roomId,
          name: rawName,
          alias: alias,
          memberCount: memberCount,
          version: version,
        ),
      );
    }

    return List<AdminRoomEntry>.unmodifiable(entries);
  }

  static List<AdminServerEntry> _parseFederationServers(
    List<String> lines,
    List<AdminRoomEntry> rooms, {
    AdminTableData? table,
  }) {
    final counts = <String, int>{};
    final statuses = <String, String>{};

    for (final room in rooms) {
      final colonIdx = room.roomId.indexOf(':');
      if (colonIdx > 0 && colonIdx + 1 < room.roomId.length) {
        final server = room.roomId.substring(colonIdx + 1).toLowerCase();
        counts[server] = (counts[server] ?? 0) + 1;
      }
    }

    if (table != null) {
      final lowerHeaders = table.headers.map((h) => h.toLowerCase()).toList();
      final serverCol = lowerHeaders.indexWhere(
        (h) => h.contains('server') || h.contains('host') || h.contains('domain'),
      );
      final countCol = lowerHeaders.indexWhere(
        (h) => h.contains('room') || h.contains('count'),
      );
      final statusCol = lowerHeaders.indexWhere(
        (h) => h.contains('status') || h.contains('state'),
      );
      if (serverCol >= 0) {
        for (final row in table.rows) {
          if (serverCol >= row.length) continue;
          final rawServer = row[serverCol].trim().toLowerCase();
          final m = _domainPattern.firstMatch(rawServer);
          if (m == null) continue;
          final domain = m.group(1)!;
          if (countCol >= 0 && countCol < row.length) {
            final parsed = int.tryParse(row[countCol].replaceAll(RegExp(r'[^0-9]'), ''));
            if (parsed != null) counts[domain] = parsed;
          } else {
            counts.putIfAbsent(domain, () => 0);
          }
          if (statusCol >= 0 && statusCol < row.length && row[statusCol].isNotEmpty) {
            statuses[domain] = row[statusCol].trim();
          }
        }
      }
    }

    for (final rawLine in lines) {
      final stripped = _stripBackticks(_stripBullet(rawLine.trim()));
      if (stripped.isEmpty ||
          stripped.startsWith('!') ||
          stripped.startsWith('@') ||
          stripped.startsWith('#') ||
          stripped.contains('|')) {
        continue;
      }

      final match = _domainPattern.firstMatch(stripped);
      if (match == null) continue;
      final domain = match.group(1)!.toLowerCase();
      final rest = match.group(2)!.trim();

      var matchedCount = false;
      final countMatch = _serverRoomCount.firstMatch(rest);
      if (countMatch != null) {
        final value = int.tryParse(countMatch.group(1) ?? countMatch.group(2) ?? '');
        if (value != null) {
          counts[domain] = value;
          matchedCount = true;
        }
      }

      final cleanStatus = rest
          .replaceAll(_serverRoomCount, ' ')
          .replaceAll(RegExp(r'\(\s*[,;:\-|]*\s*\)'), '')
          .replaceAll(RegExp(r'^[\s|,;:\-–—]+|[\s|,;:\-–—]+$'), '')
          .replaceAll(RegExp(r'^\(([^()]+)\)$'), r'$1')
          .trim();

      if (cleanStatus.isNotEmpty) {
        if (RegExp(r'^\d+$').hasMatch(cleanStatus) && !matchedCount) {
          counts[domain] = int.parse(cleanStatus);
        } else {
          statuses[domain] = cleanStatus;
        }
      } else {
        counts.putIfAbsent(domain, () => 0);
      }
    }

    final domains = <String>{...counts.keys, ...statuses.keys}.toList();
    domains.sort((a, b) {
      final ca = counts[a];
      final cb = counts[b];
      if (ca != null && cb != null && ca != cb) {
        return cb.compareTo(ca);
      }
      if (ca != null && cb == null) return -1;
      if (ca == null && cb != null) return 1;
      return a.compareTo(b);
    });

    return List<AdminServerEntry>.unmodifiable(
      domains.map(
        (domain) => AdminServerEntry(
          serverName: domain,
          roomCount: counts[domain],
          status: statuses[domain],
        ),
      ),
    );
  }

  static List<AdminHelpCommand> _parseHelp(List<String> lines) {
    final fullText = lines.join('\n');
    final hasHeader = _helpHeader.hasMatch(fullText);
    final entries = <AdminHelpCommand>[];
    var currentCategory = 'General';
    var knownRootHits = 0;
    var indentedColumnHits = 0;

    for (final rawLine in lines) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;

      if (_helpHeader.hasMatch(trimmed)) {
        if (trimmed.endsWith(':') &&
            !trimmed.toLowerCase().startsWith('usage') &&
            !trimmed.toLowerCase().startsWith('commands') &&
            !trimmed.toLowerCase().startsWith('available commands')) {
          currentCategory = trimmed.substring(0, trimmed.length - 1).trim();
        }
        continue;
      }

      // Skip memory/version/room/user lines so they never trigger help parsing.
      if (_roomId.hasMatch(trimmed) && !hasHeader) return const [];
      if (_userId.hasMatch(trimmed) && !hasHeader) return const [];
      if (_memoryValue.hasMatch(trimmed) && !hasHeader) return const [];

      final stripped = _stripBullet(trimmed);

      // Category heading like "Server:" or "Users:".
      if (stripped.endsWith(':') &&
          !stripped.contains(' ') &&
          stripped.length <= 24) {
        currentCategory = stripped.substring(0, stripped.length - 1).trim();
        continue;
      }

      // Pattern 1: "command: description" or "`command` - description".
      final sepMatch = RegExp(
        r'^`?([a-z][a-z0-9-]*(?:\s+[a-z0-9_<>\[\]-]+){0,3})`?\s*(?::|\s[-–—]\s)\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(stripped);

      // Pattern 2: clap-style "  users        Commands for managing local users".
      final colMatch = RegExp(
        r'^([a-z][a-z0-9-]*(?:\s+[a-z0-9_<>\[\]-]+){0,2})\s{2,}(.+)$',
        caseSensitive: false,
      ).firstMatch(stripped);

      final match = sepMatch ?? colMatch;
      if (match == null) continue;

      final command = match.group(1)!.trim();
      final description = _stripBackticks(match.group(2)!.trim());
      if (command.isEmpty || description.isEmpty) continue;
      if (command.toLowerCase() == 'version' || command.toLowerCase() == 'uptime') {
        if (!hasHeader) continue;
      }

      if (colMatch != null && sepMatch == null) {
        indentedColumnHits++;
      }
      if (_knownCommandRoot.hasMatch(command)) {
        knownRootHits++;
      }

      entries.add(
        AdminHelpCommand(
          command: command,
          description: description,
          category: currentCategory,
        ),
      );
    }

    if (entries.isEmpty) return const [];
    if (hasHeader) return List<AdminHelpCommand>.unmodifiable(entries);
    if (knownRootHits >= 2 || (indentedColumnHits >= 2 && entries.length >= 2)) {
      return List<AdminHelpCommand>.unmodifiable(entries);
    }
    return const [];
  }

  static String? _parseVersion(List<String> nonEmptyLines) {
    if (nonEmptyLines.isEmpty || nonEmptyLines.length > 2) return null;

    final joined = nonEmptyLines.join(' ');
    if (_memoryKeyword.hasMatch(joined) || _uptimeKeyword.hasMatch(joined)) {
      return null;
    }

    // Reject multi-line key:value blocks where another line isn't version info.
    if (nonEmptyLines.length == 2 &&
        nonEmptyLines.every((l) => _keyValueLine.hasMatch(l))) {
      return null;
    }

    final match = _versionPattern.firstMatch(joined);
    if (match == null) return null;
    final ver = match.group(1)!;

    // Require either an explicit keyword or a nearly-bare semver reply.
    if (_versionKeyword.hasMatch(joined)) {
      return ver;
    }
    final stripped = joined.replaceFirst(RegExp(r'^v', caseSensitive: false), '').trim();
    if (stripped == ver) {
      return ver;
    }
    return null;
  }

  static AdminUptimeReport? _parseUptime(
    List<String> nonEmptyLines, {
    required DateTime timestamp,
    required String rawText,
  }) {
    if (nonEmptyLines.isEmpty || nonEmptyLines.length > 2) return null;

    final joined = nonEmptyLines.join(' ').trim();
    if (_memoryKeyword.hasMatch(joined) || _memoryValue.hasMatch(joined)) {
      return null;
    }
    if (nonEmptyLines.length == 2 &&
        nonEmptyLines.every((l) => _keyValueLine.hasMatch(l))) {
      return null;
    }

    final hasKeyword = _uptimeKeyword.hasMatch(joined);
    final duration = _parseDuration(joined, allowClock: hasKeyword);

    if (hasKeyword) {
      final display = _cleanUptimeDisplay(joined);
      return AdminUptimeReport(
        displayUptime: display.isEmpty ? joined : display,
        duration: duration,
        timestamp: timestamp,
        rawText: rawText,
      );
    }

    if (duration != null && _isPureDuration(joined)) {
      return AdminUptimeReport(
        displayUptime: joined.replaceFirst(RegExp(r'\.$'), '').trim(),
        duration: duration,
        timestamp: timestamp,
        rawText: rawText,
      );
    }

    return null;
  }

  static String _cleanUptimeDisplay(String text) {
    return text
        .replaceFirst(
          RegExp(
            r'^(?:(?:server\s+)?uptime\s*[:=]\s*|the\s+server\s+has\s+been\s+running\s+for\s+|running\s+for\s+|been\s+up\s+(?:for\s+)?|up\s+(?:for\s+)?)',
            caseSensitive: false,
          ),
          '',
        )
        .replaceFirst(RegExp(r'\.$'), '')
        .trim();
  }

  static bool _isPureDuration(String text) {
    var leftover = text.replaceAll(_durationToken, ' ');
    leftover = leftover
        .replaceAll(RegExp(r'\band\b', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'[,.\s]+'), '');
    return leftover.isEmpty;
  }

  static Duration? _parseDuration(String text, {required bool allowClock}) {
    if (allowClock) {
      final clock = _clockDuration.firstMatch(text);
      if (clock != null) {
        final days = int.tryParse(clock.group(1) ?? '0') ?? 0;
        final hours = int.tryParse(clock.group(2) ?? '0') ?? 0;
        final minutes = int.tryParse(clock.group(3) ?? '0') ?? 0;
        final seconds = int.tryParse(clock.group(4) ?? '0') ?? 0;
        return Duration(
          days: days,
          hours: hours,
          minutes: minutes,
          seconds: seconds,
        );
      }
    }

    var matched = false;
    var days = 0;
    var hours = 0;
    var minutes = 0;
    var seconds = 0;
    var milliseconds = 0;

    for (final m in _durationToken.allMatches(text)) {
      final value = int.tryParse(m.group(1)!);
      if (value == null) continue;
      final unit = m.group(2)!.toLowerCase();
      matched = true;
      if (unit == 'w' || unit.startsWith('week')) {
        days += value * 7;
      } else if (unit == 'd' || unit.startsWith('day')) {
        days += value;
      } else if (unit == 'h' || unit.startsWith('hr') || unit.startsWith('hour')) {
        hours += value;
      } else if (unit == 'ms' || unit.startsWith('milli')) {
        milliseconds += value;
      } else if (unit == 'm' || unit.startsWith('min')) {
        minutes += value;
      } else if (unit == 's' || unit.startsWith('sec')) {
        seconds += value;
      }
    }

    if (!matched) return null;
    return Duration(
      days: days,
      hours: hours,
      minutes: minutes,
      seconds: seconds,
      milliseconds: milliseconds,
    );
  }

  static List<AdminKeyValue> _parseKeyValues(List<String> nonEmptyLines) {
    final entries = <AdminKeyValue>[];
    for (final line in nonEmptyLines) {
      final stripped = _stripBullet(line);
      if (stripped.startsWith('http://') || stripped.startsWith('https://')) {
        continue;
      }
      final match = _keyValueLine.firstMatch(stripped);
      if (match == null) continue;
      final key = _stripBackticks(match.group(1)!.trim());
      final sep = match.group(2)!;
      final value = _stripBackticks(match.group(3)!.trim());
      // Avoid splitting timestamps like "12:34:56".
      if (sep == ':' && RegExp(r'^\d+$').hasMatch(key)) continue;
      if (key.isEmpty || value.isEmpty) continue;
      entries.add(AdminKeyValue(key: key, value: value));
    }

    if (entries.length >= 2) {
      return List<AdminKeyValue>.unmodifiable(entries);
    }
    if (entries.length == 1 &&
        nonEmptyLines.length == 1 &&
        !_proseStarter.hasMatch(entries.first.key)) {
      return List<AdminKeyValue>.unmodifiable(entries);
    }
    return const [];
  }
}

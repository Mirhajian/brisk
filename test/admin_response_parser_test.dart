import 'package:brisk/core/admin_response_parser.dart';
import 'package:brisk/services/models.dart';
import 'package:flutter_test/flutter_test.dart';

ChatMessage _msg({
  required String id,
  required String body,
  String senderId = '@conduit:example.com',
  String senderName = 'Conduit',
  int timestampMs = 1700000000000,
  bool isOwn = false,
  bool isNotice = true,
}) {
  return ChatMessage(
    id: id,
    roomId: '!admin:example.com',
    senderId: senderId,
    senderName: senderName,
    body: body,
    timestampMs: timestampMs,
    isOwn: isOwn,
    isNotice: isNotice,
  );
}

void main() {
  group('AdminResponseParser.isBotMessage', () {
    test('identifies notice, @conduit prefix, and serverName matches', () {
      expect(
        AdminResponseParser.isBotMessage(
          _msg(id: '1', body: 'ok', senderId: '@custom:example.com', isNotice: true),
        ),
        isTrue,
      );
      expect(
        AdminResponseParser.isBotMessage(
          _msg(id: '2', body: 'ok', senderId: '@conduit:example.com', isNotice: false),
        ),
        isTrue,
      );
      expect(
        AdminResponseParser.isBotMessage(
          _msg(id: '3', body: 'ok', senderId: '@conduit:example.com', isNotice: false),
          serverName: 'example.com',
        ),
        isTrue,
      );
      expect(
        AdminResponseParser.isBotMessage(
          _msg(id: '4', body: 'ok', senderId: '@conduit:other.example', isNotice: false),
          serverName: 'example.com',
        ),
        isFalse,
      );
      expect(
        AdminResponseParser.isBotMessage(
          _msg(
            id: '5',
            body: 'server uptime',
            senderId: '@admin:example.com',
            isOwn: true,
            isNotice: false,
          ),
          serverName: 'example.com',
        ),
        isFalse,
      );
      expect(
        AdminResponseParser.isBotMessage(
          _msg(
            id: '6',
            body: 'hello',
            senderId: '@alice:example.com',
            isOwn: false,
            isNotice: false,
          ),
          serverName: 'example.com',
        ),
        isFalse,
      );
    });

    test('classifies bot commands and bot thread vs human admin chat', () {
      final prefixedCommand = _msg(
        id: 'c1',
        body: '  @conduit:example.com: server memory-usage  ',
        senderId: '@admin:example.com',
        isOwn: true,
        isNotice: false,
      );
      final genericMentionCommand = _msg(
        id: 'c2',
        body: '@conduit: server uptime',
        senderId: '@admin:example.com',
        isOwn: true,
        isNotice: false,
      );
      final bangAdminCommand = _msg(
        id: 'c3',
        body: '!admin rooms list-rooms',
        senderId: '@alice:example.com',
        isOwn: false,
        isNotice: false,
      );
      final botReply = _msg(
        id: 'c4',
        body: 'Rooms:\n!3stzj5mTrSYD2herThP4J76qkWDanjRGjQuyT2HoKF0\tMembers: 0',
        senderId: '@conduit:example.com',
        isOwn: false,
        isNotice: true,
      );
      final humanAdminChat = _msg(
        id: 'c5',
        body: 'Checking memory spike after the restart',
        senderId: '@alice:example.com',
        isOwn: false,
        isNotice: false,
      );

      expect(
        AdminResponseParser.isBotCommandMessage(
          prefixedCommand,
          serverName: 'example.com',
        ),
        isTrue,
      );
      expect(
        AdminResponseParser.isBotCommandMessage(genericMentionCommand),
        isTrue,
      );
      expect(
        AdminResponseParser.isBotCommandMessage(
          bangAdminCommand,
          serverName: 'example.com',
        ),
        isTrue,
      );
      expect(
        AdminResponseParser.isBotCommandMessage(
          botReply,
          serverName: 'example.com',
        ),
        isFalse,
      );
      expect(
        AdminResponseParser.isBotCommandMessage(
          humanAdminChat,
          serverName: 'example.com',
        ),
        isFalse,
      );

      expect(
        AdminResponseParser.isBotThreadMessage(
          prefixedCommand,
          serverName: 'example.com',
        ),
        isTrue,
      );
      expect(
        AdminResponseParser.isBotThreadMessage(
          bangAdminCommand,
          serverName: 'example.com',
        ),
        isTrue,
      );
      expect(
        AdminResponseParser.isBotThreadMessage(
          botReply,
          serverName: 'example.com',
        ),
        isTrue,
      );
      expect(
        AdminResponseParser.isBotThreadMessage(
          humanAdminChat,
          serverName: 'example.com',
        ),
        isFalse,
      );
    });
  });

  group('AdminResponseParser.parseMessage - version', () {
    test('parses bare Conduit version, key:value version, and fenced reply', () {
      final r1 = AdminResponseParser.parseMessage(
        _msg(id: 'v1', body: 'Conduit 0.10.12'),
      );
      expect(r1.kind, AdminReplyKind.version);
      expect(r1.version, '0.10.12');

      final r2 = AdminResponseParser.parseMessage(
        _msg(id: 'v2', body: '```\nversion: 0.10.12-rc.1\n```'),
      );
      expect(r2.kind, AdminReplyKind.version);
      expect(r2.version, '0.10.12-rc.1');

      final r3 = AdminResponseParser.parseMessage(
        _msg(id: 'v3', body: 'Conduit v0.10.11 (abc1234)'),
      );
      expect(r3.kind, AdminReplyKind.version);
      expect(r3.version, '0.10.11');

      final r4 = AdminResponseParser.parseMessage(
        _msg(id: 'v4', body: '0.10.12'),
      );
      expect(r4.kind, AdminReplyKind.version);
      expect(r4.version, '0.10.12');
    });
  });

  group('AdminResponseParser.parseMessage - uptime', () {
    test('parses compact, labeled, verbose, and clock uptimes', () {
      final r1 = AdminResponseParser.parseMessage(
        _msg(id: 'u1', body: '198d 4h 12m'),
      );
      expect(r1.kind, AdminReplyKind.uptime);
      expect(r1.uptime?.displayUptime, '198d 4h 12m');
      expect(
        r1.uptime?.duration,
        const Duration(days: 198, hours: 4, minutes: 12),
      );

      final r2 = AdminResponseParser.parseMessage(
        _msg(id: 'u2', body: 'uptime: 198d'),
      );
      expect(r2.kind, AdminReplyKind.uptime);
      expect(r2.uptime?.displayUptime, '198d');
      expect(r2.uptime?.duration, const Duration(days: 198));

      final r3 = AdminResponseParser.parseMessage(
        _msg(id: 'u3', body: '```text\n3 days, 2 hours, 15 seconds\n```'),
      );
      expect(r3.kind, AdminReplyKind.uptime);
      expect(r3.uptime?.displayUptime, '3 days, 2 hours, 15 seconds');
      expect(
        r3.uptime?.duration,
        const Duration(days: 3, hours: 2, seconds: 15),
      );

      final r4 = AdminResponseParser.parseMessage(
        _msg(id: 'u4', body: 'Uptime: 2d 05:30:10'),
      );
      expect(r4.kind, AdminReplyKind.uptime);
      expect(
        r4.uptime?.duration,
        const Duration(days: 2, hours: 5, minutes: 30, seconds: 10),
      );
    });
  });

  group('AdminResponseParser.parseMessage - memory', () {
    test('parses mixed units, bullets, = and : separators, and sums components', () {
      final body = '''
```
- jemalloc allocated: 142.3 MiB
* rocksdb_memtable = 18 MiB
- auth_chain_cache: 12 MB
- tiny_buf: 512 KiB
- header_bytes: 1,048,576 B
```
''';
      final reply = AdminResponseParser.parseMessage(_msg(id: 'm1', body: body));
      expect(reply.kind, AdminReplyKind.memory);
      expect(reply.memory, isNotNull);
      expect(reply.memory!.buckets, hasLength(5));
      expect(reply.memory!.buckets[0].megabytes, closeTo(142.3, 0.001));
      expect(reply.memory!.buckets[1].megabytes, closeTo(18.0, 0.001));
      expect(reply.memory!.buckets[2].megabytes, closeTo(12.0, 0.001));
      expect(reply.memory!.buckets[3].megabytes, closeTo(0.5, 0.001));
      expect(reply.memory!.buckets[4].megabytes, closeTo(1.0, 0.001));
      expect(reply.memory!.totalMb, closeTo(173.8, 0.001));
      expect(reply.memory!.buckets[0].category, 'Allocator');
      expect(reply.memory!.buckets[1].label, 'Active Tables');
      expect(reply.memory!.buckets[1].category, 'In-memory write buffers');
      expect(reply.memory!.buckets[2].category, 'Cache');
    });

    test('does not double-count explicit RSS, resident, or total summary rows', () {
      final withRss = '''
Memory usage:
Process RSS: 182.4 MiB
jemalloc:
  allocated: 142.3 MiB
  active: 156.1 MiB
RocksDB:
  memtable: 18 MiB
''';
      final r1 = AdminResponseParser.parseMessage(_msg(id: 'm2', body: withRss));
      expect(r1.kind, AdminReplyKind.memory);
      expect(r1.memory!.totalMb, closeTo(182.4, 0.001));
      expect(
        r1.memory!.buckets.firstWhere((b) => b.label == 'allocated').category,
        'jemalloc',
      );
      expect(
        r1.memory!.buckets.firstWhere((b) => b.label == 'Active Tables').category,
        'In-memory write buffers',
      );

      final withTotal = '''
Total: 1.5 GiB
jemalloc allocated: 900 MiB
rocksdb_block_cache: 400 MiB
''';
      final r2 = AdminResponseParser.parseMessage(_msg(id: 'm3', body: withTotal));
      expect(r2.kind, AdminReplyKind.memory);
      expect(r2.memory!.totalMb, closeTo(1536.0, 0.001));

      final compact = AdminResponseParser.parseMessage(
        _msg(id: 'm4', body: 'ram: 158MB'),
      );
      expect(compact.kind, AdminReplyKind.memory);
      expect(compact.memory!.buckets, hasLength(1));
      expect(compact.memory!.totalMb, closeTo(158.0, 0.001));
    });

    test('simplifies Conduit 0.10.18 RocksDB memory bucket labels and preserves rawValue', () {
      const body = '''
Approximate memory usage of all the mem-tables: 193 MB
Approximate memory usage of un-flushed mem-tables: 12 MB
Approximate memory usage by cache: 64 MB
Approximate memory usage of table readers: 8 MB
Approximate memory usage by cache pinned: 4 MB
Approximate memory usage of write-buffer-manager: 2 MB
''';
      final reply = AdminResponseParser.parseMessage(_msg(id: 'm5', body: body));
      expect(reply.kind, AdminReplyKind.memory);
      expect(reply.memory, isNotNull);
      expect(reply.memory!.buckets, hasLength(6));

      expect(reply.memory!.buckets[0].label, 'Active Tables');
      expect(reply.memory!.buckets[0].category, 'In-memory write buffers');
      expect(reply.memory!.buckets[0].rawValue, '193 MB');
      expect(reply.memory!.buckets[0].megabytes, closeTo(193.0, 0.001));

      expect(reply.memory!.buckets[1].label, 'Unflushed Buffers');
      expect(reply.memory!.buckets[1].category, 'Pending disk writes');
      expect(reply.memory!.buckets[1].rawValue, '12 MB');

      expect(reply.memory!.buckets[2].label, 'Read Cache');
      expect(reply.memory!.buckets[2].category, 'Cached DB blocks');
      expect(reply.memory!.buckets[2].rawValue, '64 MB');

      expect(reply.memory!.buckets[3].label, 'Index Readers');
      expect(reply.memory!.buckets[3].category, 'DB file indexes');
      expect(reply.memory!.buckets[3].rawValue, '8 MB');

      expect(reply.memory!.buckets[4].label, 'Pinned Cache');
      expect(reply.memory!.buckets[4].category, 'Locked hot cache');
      expect(reply.memory!.buckets[4].rawValue, '4 MB');

      expect(reply.memory!.buckets[5].label, 'Write-Buffer-Manager');
      expect(reply.memory!.buckets[5].rawValue, '2 MB');

      expect(reply.memory!.totalMb, closeTo(283.0, 0.001));
    });
  });

  group('AdminResponseParser.parseMessage - users', () {
    test('parses bulleted users with optional status and notes', () {
      final body = '''
Found 3 users:
- @alice:example.com — Alice (active)
* @bob:example.com - deactivated
@charlie:example.com | status: suspended | spam review
''';
      final reply = AdminResponseParser.parseMessage(_msg(id: 'usr1', body: body));
      expect(reply.kind, AdminReplyKind.users);
      expect(reply.users, hasLength(3));
      expect(reply.users[0].userId, '@alice:example.com');
      expect(reply.users[0].localpart, 'alice');
      expect(reply.users[0].server, 'example.com');
      expect(reply.users[0].status, 'active');
      expect(reply.users[0].note, 'Alice');
      expect(reply.users[1].status, 'deactivated');
      expect(reply.users[2].status, 'suspended');
      expect(reply.users[2].note, 'spam review');
    });
  });

  group('AdminResponseParser.parseMessage - rooms', () {
    test('parses pipe, tab, and comma formatted room entries', () {
      final body = '''
Known rooms (3):
!abc:example.com | Members: 14 | Name: General | Alias: #general:example.com | Version: 10
!def:example.com\tMembers: 3\tName: Ops\tv11
!ghi:example.com, 22 members, Lounge, #lounge:example.com
''';
      final reply = AdminResponseParser.parseMessage(_msg(id: 'rm1', body: body));
      expect(reply.kind, AdminReplyKind.rooms);
      expect(reply.rooms, hasLength(3));

      expect(reply.rooms[0].roomId, '!abc:example.com');
      expect(reply.rooms[0].memberCount, 14);
      expect(reply.rooms[0].name, 'General');
      expect(reply.rooms[0].alias, '#general:example.com');
      expect(reply.rooms[0].version, '10');

      expect(reply.rooms[1].roomId, '!def:example.com');
      expect(reply.rooms[1].memberCount, 3);
      expect(reply.rooms[1].name, 'Ops');
      expect(reply.rooms[1].version, '11');

      expect(reply.rooms[2].roomId, '!ghi:example.com');
      expect(reply.rooms[2].memberCount, 22);
      expect(reply.rooms[2].name, 'Lounge');
      expect(reply.rooms[2].alias, '#lounge:example.com');
    });

    test('parses real Conduit 0.10.18 v12 domainless tab-separated room IDs', () {
      const body = '''
Rooms:
!3stzj5mTrSYD2herThP4J76qkWDanjRGjQuyT2HoKF0\tMembers: 0
!4AHk1U5xzDJ8rKrn7Nx5Y_tMdVzW4f50bNYA7mqZwjs\tMembers: 1
!VzRgg0-GogAkOS4gCT0MmQ4b6QptPmFQ4pHZs23cLZI\tMembers: 4
''';
      final reply = AdminResponseParser.parseMessage(_msg(id: 'rm2', body: body));
      expect(reply.kind, AdminReplyKind.rooms);
      expect(reply.rooms, hasLength(3));

      expect(
        reply.rooms[0].roomId,
        '!3stzj5mTrSYD2herThP4J76qkWDanjRGjQuyT2HoKF0',
      );
      expect(reply.rooms[0].name, '!3stzj5mTrSYD2herThP4J76qkWDanjRGjQuyT2HoKF0');
      expect(reply.rooms[0].memberCount, 0);
      expect(reply.rooms[0].alias, isNull);

      expect(
        reply.rooms[1].roomId,
        '!4AHk1U5xzDJ8rKrn7Nx5Y_tMdVzW4f50bNYA7mqZwjs',
      );
      expect(reply.rooms[1].name, '!4AHk1U5xzDJ8rKrn7Nx5Y_tMdVzW4f50bNYA7mqZwjs');
      expect(reply.rooms[1].memberCount, 1);

      expect(
        reply.rooms[2].roomId,
        '!VzRgg0-GogAkOS4gCT0MmQ4b6QptPmFQ4pHZs23cLZI',
      );
      expect(reply.rooms[2].name, '!VzRgg0-GogAkOS4gCT0MmQ4b6QptPmFQ4pHZs23cLZI');
      expect(reply.rooms[2].memberCount, 4);
    });
  });

  group('AdminResponseParser.parseMessage - federation', () {
    test('counts federated rooms per remote server', () {
      final body = '''
Federated rooms (3):
!r1:matrix.org | Members: 120 | Name: Conduit
!r2:matrix.org | Members: 45 | Name: Rust
!r3:kde.org | Members: 18 | Name: KDE
''';
      final reply = AdminResponseParser.parseMessage(_msg(id: 'f1', body: body));
      expect(reply.kind, AdminReplyKind.federation);
      expect(reply.rooms, hasLength(3));
      expect(reply.servers, hasLength(2));
      expect(reply.servers[0].serverName, 'matrix.org');
      expect(reply.servers[0].roomCount, 2);
      expect(reply.servers[1].serverName, 'kde.org');
      expect(reply.servers[1].roomCount, 1);
    });

    test('parses explicit server domain list with counts and statuses', () {
      final body = '''
Federation status:
- matrix.org (12 rooms)
- kde.org: 4 rooms, backing off
- example.org - unreachable
''';
      final reply = AdminResponseParser.parseMessage(_msg(id: 'f2', body: body));
      expect(reply.kind, AdminReplyKind.federation);
      expect(reply.servers, hasLength(3));
      expect(reply.servers[0].serverName, 'matrix.org');
      expect(reply.servers[0].roomCount, 12);
      expect(reply.servers[1].serverName, 'kde.org');
      expect(reply.servers[1].roomCount, 4);
      expect(reply.servers[1].status, 'backing off');
      expect(reply.servers[2].serverName, 'example.org');
      expect(reply.servers[2].roomCount, isNull);
      expect(reply.servers[2].status, 'unreachable');
    });

    test('parses federation markdown table into servers and table data', () {
      final body = '''
Federation servers:
| Server | Rooms | Status |
| --- | --- | --- |
| matrix.org | 15 | ok |
| mozilla.org | 3 | idle |
''';
      final reply = AdminResponseParser.parseMessage(_msg(id: 'f3', body: body));
      expect(reply.kind, AdminReplyKind.federation);
      expect(reply.table, isNotNull);
      expect(reply.servers, hasLength(2));
      expect(reply.servers[0].serverName, 'matrix.org');
      expect(reply.servers[0].roomCount, 15);
      expect(reply.servers[0].status, 'ok');
      expect(reply.servers[1].serverName, 'mozilla.org');
      expect(reply.servers[1].roomCount, 3);
      expect(reply.servers[1].status, 'idle');
    });
  });

  group('AdminResponseParser.parseMessage - help, table, keyValue, raw', () {
    test('parses clap-style and colon-separated help output', () {
      final clapHelp = '''
Commands:
  server      Commands for managing the server
  users       Commands for managing local users
  rooms       Commands for managing rooms
''';
      final r1 = AdminResponseParser.parseMessage(_msg(id: 'h1', body: clapHelp));
      expect(r1.kind, AdminReplyKind.help);
      expect(r1.helpCommands, hasLength(3));
      expect(r1.helpCommands[0].command, 'server');
      expect(r1.helpCommands[0].category, 'General');

      final colonHelp = '''
Server:
  server uptime: Check server uptime
  server version: Show version
Users:
  users list-users: List accounts
''';
      final r2 = AdminResponseParser.parseMessage(_msg(id: 'h2', body: colonHelp));
      expect(r2.kind, AdminReplyKind.help);
      expect(r2.helpCommands, hasLength(3));
      expect(r2.helpCommands[0].category, 'Server');
      expect(r2.helpCommands[2].category, 'Users');
    });

    test('parses markdown table into AdminTableData', () {
      final body = '''
| Metric | Value |
| --- | --- |
| Active users | 42 |
| Local rooms | 9 |
''';
      final reply = AdminResponseParser.parseMessage(_msg(id: 't1', body: body));
      expect(reply.kind, AdminReplyKind.table);
      expect(reply.table, isNotNull);
      expect(reply.table!.headers, ['Metric', 'Value']);
      expect(reply.table!.rows, [
        ['Active users', '42'],
        ['Local rooms', '9'],
      ]);
    });

    test('parses generic key-value blocks and falls back to raw', () {
      final kvBody = '''
server_name: example.com
allow_registration: false
max_request_size: 20000000
''';
      final r1 = AdminResponseParser.parseMessage(_msg(id: 'kv1', body: kvBody));
      expect(r1.kind, AdminReplyKind.keyValue);
      expect(r1.keyValues, hasLength(3));
      expect(r1.keyValues[0].key, 'server_name');
      expect(r1.keyValues[0].value, 'example.com');

      final r2 = AdminResponseParser.parseMessage(_msg(id: 'raw1', body: 'Pong!'));
      expect(r2.kind, AdminReplyKind.raw);
      expect(r2.rawText, 'Pong!');

      final errReply = AdminResponseParser.parseMessage(
        _msg(id: 'err1', body: 'Error: room !missing:example.com not found'),
      );
      expect(errReply.kind, AdminReplyKind.raw);
    });

    test('parses ASCII bordered table and rooms markdown table', () {
      final ascii = '''
+--------+-------+
| Key    | Count |
+--------+-------+
| Users  | 7     |
| Rooms  | 2     |
+--------+-------+
''';
      final r1 = AdminResponseParser.parseMessage(_msg(id: 't2', body: ascii));
      expect(r1.kind, AdminReplyKind.table);
      expect(r1.table!.headers, ['Key', 'Count']);
      expect(r1.table!.rows, [
        ['Users', '7'],
        ['Rooms', '2'],
      ]);

      final roomTable = '''
| Room ID | Name | Alias | Members | Version |
| --- | --- | --- | --- | --- |
| !one:example.com | Lobby | #lobby:example.com | 12 | 10 |
''';
      final r2 = AdminResponseParser.parseMessage(_msg(id: 't3', body: roomTable));
      expect(r2.kind, AdminReplyKind.rooms);
      expect(r2.table, isNotNull);
      expect(r2.rooms, hasLength(1));
      expect(r2.rooms.first.roomId, '!one:example.com');
      expect(r2.rooms.first.name, 'Lobby');
      expect(r2.rooms.first.alias, '#lobby:example.com');
      expect(r2.rooms.first.memberCount, 12);
      expect(r2.rooms.first.version, '10');
    });
  });

  group('AdminResponseParser.buildSnapshot', () {
    test('aggregates chronologically, tracks memory history, and caps recentReplies at 20', () {
      final messages = <ChatMessage>[
        // User message should be ignored.
        _msg(
          id: 'own-1',
          senderId: '@admin:example.com',
          body: 'server memory-usage',
          timestampMs: 500,
          isOwn: true,
          isNotice: false,
        ),
        // Out-of-order timestamps to verify chronological sorting.
        _msg(
          id: 'mem-2',
          body: 'ram: 210MB',
          timestampMs: 4000,
        ),
        _msg(
          id: 'ver-1',
          body: 'Conduit 0.10.12',
          timestampMs: 1000,
        ),
        _msg(
          id: 'up-1',
          body: 'uptime: 12d 3h',
          timestampMs: 1500,
        ),
        _msg(
          id: 'mem-1',
          body: 'jemalloc allocated: 140 MiB\nrocksdb_memtable: 20 MiB',
          timestampMs: 2000,
        ),
        _msg(
          id: 'usr-1',
          body: '- @alice:example.com\n- @bob:example.com',
          timestampMs: 2500,
        ),
        _msg(
          id: 'rm-1',
          body: '!a:example.com | Members: 5 | Name: General',
          timestampMs: 3000,
        ),
        _msg(
          id: 'fed-1',
          body: 'Federated rooms:\n!f1:matrix.org | Members: 30 | Name: Conduit',
          timestampMs: 3500,
        ),
        _msg(
          id: 'help-1',
          body: 'Commands:\n  help  Show commands\n  server uptime  Check uptime',
          timestampMs: 3800,
        ),
      ];

      // Add extra replies so total exceeds 20.
      for (var i = 0; i < 16; i++) {
        messages.add(
          _msg(
            id: 'extra-$i',
            body: 'OK $i',
            timestampMs: 5000 + i * 100,
          ),
        );
      }

      final snapshot = AdminResponseParser.buildSnapshot(
        messages,
        serverName: 'example.com',
      );

      expect(snapshot.totalBotReplies, 24);
      expect(snapshot.recentReplies, hasLength(20));
      expect(snapshot.recentReplies.first.messageId, 'extra-15');
      expect(snapshot.recentReplies.last.messageId, 'rm-1');

      expect(snapshot.version, '0.10.12');
      expect(snapshot.uptime?.duration, const Duration(days: 12, hours: 3));
      expect(snapshot.memory?.totalMb, closeTo(210.0, 0.001));
      expect(snapshot.memoryHistory, hasLength(2));
      expect(snapshot.memoryHistory[0].totalMb, closeTo(160.0, 0.001));
      expect(snapshot.memoryHistory[1].totalMb, closeTo(210.0, 0.001));
      expect(snapshot.users, hasLength(2));
      expect(snapshot.rooms, hasLength(1));
      expect(snapshot.rooms.first.roomId, '!a:example.com');
      expect(snapshot.servers, hasLength(1));
      expect(snapshot.servers.first.serverName, 'matrix.org');
      expect(snapshot.servers.first.roomCount, 1);
      expect(snapshot.helpCommands, hasLength(2));
    });

    test('CLI usage and error replies never pollute snapshot.users with @conduit bot', () {
      final userListMsg = _msg(
        id: 'u-real',
        body: 'Found 2 users:\n- @kurosh:example.com\n- @zagros:example.com',
        timestampMs: 1000,
      );
      final usageErrorMsg = _msg(
        id: 'e-usage',
        body:
            "error: unrecognized subcommand 'server'\n\nUsage: @conduit:example.com: <COMMAND>\n\nFor more information, try '--help'.",
        timestampMs: 2000,
      );
      final parsedErr = AdminResponseParser.parseMessage(usageErrorMsg);
      expect(parsedErr.kind, AdminReplyKind.raw);
      expect(parsedErr.users, isEmpty);

      final snap = AdminResponseParser.buildSnapshot(
        [userListMsg, usageErrorMsg],
        serverName: 'example.com',
      );
      expect(snap.users.map((u) => u.userId).toList(), [
        '@kurosh:example.com',
        '@zagros:example.com',
      ]);
    });

    test('isImportantBotAlert routes registrations, updates, warnings, and errors to Admins Chat', () {
      expect(
        AdminResponseParser.isImportantBotAlert(
          _msg(id: 'a1', body: 'New user registered: @maya:example.com'),
          serverName: 'example.com',
        ),
        isTrue,
      );
      expect(
        AdminResponseParser.isImportantBotAlert(
          _msg(id: 'a2', body: 'Warning: Conduit security update available (0.10.19)'),
          serverName: 'example.com',
        ),
        isTrue,
      );
      expect(
        AdminResponseParser.isImportantBotAlert(
          _msg(id: 'a3', body: 'Critical: database error writing event'),
          serverName: 'example.com',
        ),
        isTrue,
      );
      // Routine output and CLI typos remain muted in Bot Thread.
      expect(
        AdminResponseParser.isImportantBotAlert(
          _msg(id: 'a4', body: "error: unrecognized subcommand 'server'\nUsage: @conduit:example.com: <COMMAND>"),
          serverName: 'example.com',
        ),
        isFalse,
      );
      expect(
        AdminResponseParser.isImportantBotAlert(
          _msg(id: 'a5', body: 'Rooms:\n!3stzj5mTrSYD2herThP4J76qkWDanjRGjQuyT2HoKF0\tMembers: 0'),
          serverName: 'example.com',
        ),
        isFalse,
      );
    });
  });
}

import 'package:brisk/core/admin_commands.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AdminCommands', () {
    test('formats bare commands with @conduit:<server_name>: prefix', () {
      expect(
        AdminCommands.formatCommand('help', 'example.com'),
        '@conduit:example.com: help',
      );
      expect(
        AdminCommands.formatCommand('@conduit:example.com: server uptime', 'example.com'),
        '@conduit:example.com: server uptime',
      );
    });

    test('warns on destructive admin commands', () {
      expect(
        AdminCommands.destructiveWarning('@conduit:example.com: users deactivate @bob:example.com'),
        isNotNull,
      );
      expect(
        AdminCommands.destructiveWarning('rooms ban !abc:example.com'),
        isNotNull,
      );
      expect(
        AdminCommands.destructiveWarning('media delete 123'),
        isNotNull,
      );
    });

    test('allows read-only commands without warning', () {
      expect(AdminCommands.destructiveWarning('help'), isNull);
      expect(AdminCommands.destructiveWarning('server uptime'), isNull);
      expect(AdminCommands.destructiveWarning('users list-users'), isNull);
    });

    test('detects admin room reliably', () {
      expect(
        AdminCommands.isAdminRoom(
          roomName: 'Ops',
          memberIds: const ['@me:example.com', '@conduit:example.com'],
          serverName: 'example.com',
        ),
        isTrue,
      );
      expect(
        AdminCommands.isAdminRoom(
          roomName: 'Friends',
          memberIds: const ['@me:example.com', '@alice:example.com'],
          serverName: 'example.com',
        ),
        isFalse,
      );
    });
  });
}

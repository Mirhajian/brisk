import 'dart:convert';

import 'package:brisk/services/devices_service.dart';
import 'package:brisk/services/models.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _RecordedRequest = ({
  String method,
  Uri uri,
  Map<String, String> headers,
  String? body,
});

void main() {
  const testSession = SessionInfo(
    userId: '@alice:example.com',
    deviceId: 'CURRENT_DEV',
    homeserverUrl: 'https://matrix.example.com/',
    serverName: 'example.com',
    accessToken: 'syt_test_token',
  );

  group('DevicesService', () {
    test('lists devices with current first, then newest lastSeenTs descending',
        () async {
      final requests = <_RecordedRequest>[];
      final service = DevicesService(
        sender: (method, uri, headers, body) async {
          requests.add(
            (method: method, uri: uri, headers: headers, body: body),
          );
          return (
            statusCode: 200,
            body: jsonEncode({
              'devices': [
                {
                  'device_id': 'NO_TS_DEV',
                  'display_name': '   ',
                  'last_seen_ip': '198.51.100.1',
                },
                {
                  'device_id': 'OLD_DEV',
                  'display_name': 'Old Laptop',
                  'last_seen_ip': '203.0.113.10',
                  'last_seen_ts': 1700000001000,
                },
                {
                  'device_id': 'CURRENT_DEV',
                  'display_name': 'Brisk macOS',
                  'last_seen_ip': '203.0.113.5',
                  'last_seen_ts': 1700000000500,
                },
                {
                  'device_id': 'NEW_DEV',
                  'display_name': 'Phone',
                  'last_seen_ip': '203.0.113.20',
                  'last_seen_ts': 1700000009000,
                },
              ],
            }),
          );
        },
      );

      final devices = await service.listDevices(session: testSession);

      expect(requests, hasLength(1));
      expect(requests.first.method, 'GET');
      expect(
        requests.first.uri.toString(),
        'https://matrix.example.com/_matrix/client/v3/devices',
      );
      expect(
        requests.first.headers['Authorization'],
        'Bearer syt_test_token',
      );

      expect(
        devices.map((d) => d.deviceId).toList(),
        ['CURRENT_DEV', 'NEW_DEV', 'OLD_DEV', 'NO_TS_DEV'],
      );
      expect(devices[0].isCurrent, isTrue);
      expect(devices[0].label, 'Brisk macOS');
      expect(
        devices[0].lastSeenAt,
        DateTime.fromMillisecondsSinceEpoch(1700000000500),
      );
      expect(devices[1].isCurrent, isFalse);
      expect(devices[3].label, 'NO_TS_DEV');
      expect(devices[3].lastSeenAt, isNull);
    });

    test('deleteDevices succeeds directly on 200', () async {
      final requests = <_RecordedRequest>[];
      final service = DevicesService(
        sender: (method, uri, headers, body) async {
          requests.add(
            (method: method, uri: uri, headers: headers, body: body),
          );
          return (statusCode: 200, body: '{}');
        },
      );

      await service.deleteDevices(
        session: testSession,
        deviceIds: ['DEV_A', 'DEV_B'],
      );

      expect(requests, hasLength(1));
      expect(requests.first.method, 'POST');
      expect(
        requests.first.uri.toString(),
        'https://matrix.example.com/_matrix/client/v3/delete_devices',
      );
      expect(
        requests.first.headers['Authorization'],
        'Bearer syt_test_token',
      );
      expect(
        jsonDecode(requests.first.body!),
        {
          'devices': ['DEV_A', 'DEV_B'],
        },
      );
    });

    test('deleteDevice delegates to deleteDevices with single deviceId',
        () async {
      final requests = <_RecordedRequest>[];
      final service = DevicesService(
        sender: (method, uri, headers, body) async {
          requests.add(
            (method: method, uri: uri, headers: headers, body: body),
          );
          return (statusCode: 200, body: '{}');
        },
      );

      await service.deleteDevice(session: testSession, deviceId: 'DEV_ONLY');

      expect(requests, hasLength(1));
      expect(
        jsonDecode(requests.first.body!),
        {
          'devices': ['DEV_ONLY'],
        },
      );
    });

    test('UIAA 401 without password throws needsPassword exception', () async {
      final requests = <_RecordedRequest>[];
      final service = DevicesService(
        sender: (method, uri, headers, body) async {
          requests.add(
            (method: method, uri: uri, headers: headers, body: body),
          );
          return (
            statusCode: 401,
            body: jsonEncode({
              'flows': [
                {
                  'stages': ['m.login.password'],
                },
              ],
              'session': 'uiaa-sess-1',
            }),
          );
        },
      );

      await expectLater(
        service.deleteDevices(session: testSession, deviceIds: ['OLD_DEV']),
        throwsA(
          isA<DevicesServiceException>()
              .having((e) => e.needsPassword, 'needsPassword', isTrue)
              .having((e) => e.statusCode, 'statusCode', 401)
              .having(
                (e) => e.message,
                'message',
                'Password required to terminate sessions',
              ),
        ),
      );
      expect(requests, hasLength(1));
    });

    test('UIAA 401 with empty password throws needsPassword exception',
        () async {
      final service = DevicesService(
        sender: (method, uri, headers, body) async {
          return (
            statusCode: 401,
            body: jsonEncode({
              'flows': [
                {
                  'stages': ['m.login.password'],
                },
              ],
              'session': 'uiaa-sess-empty',
            }),
          );
        },
      );

      await expectLater(
        service.deleteDevices(
          session: testSession,
          deviceIds: ['OLD_DEV'],
          password: '',
        ),
        throwsA(
          isA<DevicesServiceException>()
              .having((e) => e.needsPassword, 'needsPassword', isTrue)
              .having((e) => e.statusCode, 'statusCode', 401),
        ),
      );
    });

    test('UIAA 401 with password retries with m.login.password and session',
        () async {
      final requests = <_RecordedRequest>[];
      var callCount = 0;
      final service = DevicesService(
        sender: (method, uri, headers, body) async {
          requests.add(
            (method: method, uri: uri, headers: headers, body: body),
          );
          callCount += 1;
          if (callCount == 1) {
            return (
              statusCode: 401,
              body: jsonEncode({
                'flows': [
                  {
                    'stages': ['m.login.password'],
                  },
                ],
                'session': 'uiaa-sess-42',
              }),
            );
          }
          return (statusCode: 200, body: '{}');
        },
      );

      await service.deleteDevices(
        session: testSession,
        deviceIds: ['OLD_DEV', 'TABLET_DEV'],
        password: 'correct-horse-battery',
      );

      expect(requests, hasLength(2));
      expect(
        jsonDecode(requests[0].body!),
        {
          'devices': ['OLD_DEV', 'TABLET_DEV'],
        },
      );
      expect(
        jsonDecode(requests[1].body!),
        {
          'devices': ['OLD_DEV', 'TABLET_DEV'],
          'auth': {
            'type': 'm.login.password',
            'identifier': {
              'type': 'm.id.user',
              'user': '@alice:example.com',
            },
            'password': 'correct-horse-battery',
            'session': 'uiaa-sess-42',
          },
        },
      );
    });

    test('UIAA 401 retry failure surfaces server error with needsPassword',
        () async {
      var callCount = 0;
      final service = DevicesService(
        sender: (method, uri, headers, body) async {
          callCount += 1;
          if (callCount == 1) {
            return (
              statusCode: 401,
              body: jsonEncode({
                'flows': [
                  {
                    'stages': ['m.login.password'],
                  },
                ],
                'session': 'uiaa-sess-bad-pw',
              }),
            );
          }
          return (
            statusCode: 401,
            body: jsonEncode({
              'errcode': 'M_FORBIDDEN',
              'error': 'Invalid password',
              'flows': [
                {
                  'stages': ['m.login.password'],
                },
              ],
              'session': 'uiaa-sess-bad-pw',
            }),
          );
        },
      );

      await expectLater(
        service.deleteDevices(
          session: testSession,
          deviceIds: ['OLD_DEV'],
          password: 'wrong',
        ),
        throwsA(
          isA<DevicesServiceException>()
              .having((e) => e.message, 'message', 'Invalid password')
              .having((e) => e.needsPassword, 'needsPassword', isTrue)
              .having((e) => e.statusCode, 'statusCode', 401),
        ),
      );
    });

    test('renameDevice sends PUT with encoded deviceId and display_name',
        () async {
      final requests = <_RecordedRequest>[];
      final service = DevicesService(
        sender: (method, uri, headers, body) async {
          requests.add(
            (method: method, uri: uri, headers: headers, body: body),
          );
          return (statusCode: 200, body: '{}');
        },
      );

      await service.renameDevice(
        session: testSession,
        deviceId: 'DEV/WITH SPACE',
        displayName: 'Studio Desktop',
      );

      expect(requests, hasLength(1));
      expect(requests.first.method, 'PUT');
      expect(
        requests.first.uri.toString(),
        'https://matrix.example.com/_matrix/client/v3/devices/DEV%2FWITH%20SPACE',
      );
      expect(
        requests.first.headers['Authorization'],
        'Bearer syt_test_token',
      );
      expect(
        jsonDecode(requests.first.body!),
        {'display_name': 'Studio Desktop'},
      );
    });
  });
}

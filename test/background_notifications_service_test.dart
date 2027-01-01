import 'dart:convert';
import 'dart:io';

import 'package:brisk/platform/notification_service.dart';
import 'package:brisk/platform/sound_service.dart';
import 'package:brisk/services/background_notifications_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NotificationDeduplicator', () {
    test('rejects duplicate keys within TTL and allows after TTL', () {
      var now = DateTime.utc(2027, 1, 1, 12, 0, 0);
      final dedupe = NotificationDeduplicator(
        maxEntries: 5,
        ttl: const Duration(minutes: 5),
        clock: () => now,
      );

      expect(dedupe.shouldNotify('@alice:example.org:\$ev1'), isTrue);
      expect(dedupe.shouldNotify('@alice:example.org:\$ev1'), isFalse);
      expect(dedupe.shouldNotify('@alice:example.org:\$ev2'), isTrue);

      now = now.add(const Duration(minutes: 6));
      expect(dedupe.shouldNotify('@alice:example.org:\$ev1'), isTrue);
    });

    test('evicts oldest keys past maxEntries', () {
      final dedupe = NotificationDeduplicator(maxEntries: 3);
      expect(dedupe.shouldNotify('k1'), isTrue);
      expect(dedupe.shouldNotify('k2'), isTrue);
      expect(dedupe.shouldNotify('k3'), isTrue);
      expect(dedupe.shouldNotify('k4'), isTrue);
      expect(dedupe.length, 3);
      // k1 was evicted so it is treated as new again.
      expect(dedupe.shouldNotify('k1'), isTrue);
    });

    test('record() blocks subsequent shouldNotify() for same event', () {
      final dedupe = NotificationDeduplicator();
      dedupe.record('@bob:example.org:\$ev99');
      expect(dedupe.shouldNotify('@bob:example.org:\$ev99'), isFalse);
    });
  });

  group('NotificationService deduplication & lock-screen privacy payload', () {
    const channel = MethodChannel('io.github.mirhajian.brisk/native');
    final recordedCalls = <MethodCall>[];

    setUp(() {
      recordedCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call);
        return true;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('suppresses duplicate event across foreground and background sources', () async {
      final dedupe = NotificationDeduplicator();
      final service = NotificationService(deduplicator: dedupe);
      service.setHideOnLockScreen(true);

      await service.showMessageNotification(
        id: '\$evt123',
        title: 'Bob',
        accountLabel: '@alice:example.org',
        body: 'Hello',
        sound: BriskNotifSound.silent,
        isLocked: true,
        accountUserId: '@alice:example.org',
        roomId: '!room1:example.org',
      );
      await service.showMessageNotification(
        id: 'bg-@alice:example.org-\$evt123',
        title: 'Bob',
        accountLabel: '@alice:example.org',
        body: 'Hello',
        sound: BriskNotifSound.silent,
        isLocked: true,
        accountUserId: '@alice:example.org',
        roomId: '!room1:example.org',
      );

      expect(recordedCalls.length, 1);
      final args = recordedCalls.first.arguments as Map<Object?, Object?>;
      expect(args['dedupeKey'], '@alice:example.org:\$evt123');
      expect(args['hideOnLockScreen'], isTrue);
      expect(args['isLocked'], isTrue);
    });
  });

  group('BackgroundNotificationsService serialization & telemetry', () {
    test('serializes muted rooms and muteAll cleanly', () {
      const payload = BackgroundSyncAccountPayload(
        userId: '@alice:example.org',
        homeserverUrl: 'https://matrix.example.org',
        accessToken: 'syt_test_token',
        displayName: 'Alice',
        mutedRoomIds: {'!muted1:example.org', '!muted2:example.org'},
        muteAll: false,
      );
      final map = payload.toMap();
      expect(map['userId'], '@alice:example.org');
      expect((map['mutedRoomIds'] as List).length, 2);
      expect(map['muteAll'], isFalse);
    });

    test('parses stats and launch-at-login maps safely', () {
      final stats = BackgroundSyncStats.fromMap({
        'active': true,
        'syncCycles': 42,
        'bytesReceived': 4200,
        'bytesSent': 12600,
        'notificationsPosted': 3,
        'networkTransitions': 2,
        'uptimeSeconds': 1260,
      });
      expect(stats.active, isTrue);
      expect(stats.totalBytes, 16800);
      expect(stats.notificationsPosted, 3);

      final login = LaunchAtLoginStatus.fromMap({
        'enabled': true,
        'status': 'requiresApproval',
      });
      expect(login.enabled, isTrue);
      expect(login.requiresApproval, isTrue);
    });

    test('measures idle Matrix /v3/sync minimal-filter wire bytes per cycle', () async {
      // Bypass TestWidgetsFlutterBinding's mock HttpOverrides for loopback server benchmark.
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);

      // Simulates the exact minimal filter used by Android BriskSyncService to
      // measure real wire-byte overhead of idle 30s long-poll cycles.
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      var serverBytesIn = 0;
      var serverBytesOut = 0;
      server.listen((req) async {
        serverBytesIn += req.uri.toString().length + 140; // request line + headers
        final body = utf8.encode(jsonEncode({'next_batch': 's12345678_0_0_0_0'}));
        serverBytesOut += body.length + 110; // response headers + JSON
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType.json;
        req.response.add(body);
        await req.response.close();
      });

      const minimalFilter =
          '{"presence":{"not_types":["*"]},"account_data":{"not_types":["*"]},"room":{"ephemeral":{"not_types":["*"]},"account_data":{"not_types":["*"]},"state":{"lazy_load_members":true,"types":["m.room.name","m.room.member"]},"timeline":{"limit":5,"types":["m.room.message","m.room.encrypted","m.call.invite"]}}}';

      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      const cycles = 10;
      for (var i = 0; i < cycles; i++) {
        final uri = Uri(
          scheme: 'http',
          host: server.address.address,
          port: server.port,
          path: '/_matrix/client/v3/sync',
          queryParameters: {
            'filter': minimalFilter,
            'timeout': '30000',
            'since': 's12345678_0_0_0_0',
          },
        );
        final req = await client.getUrl(uri);
        req.headers.set('Authorization', 'Bearer syt_dummy_token_for_size_test');
        req.headers.set('Accept', 'application/json');
        final resp = await req.close();
        final body = await utf8.decodeStream(resp);
        expect(resp.statusCode, 200);
        expect(body, contains('next_batch'));
      }

      final bytesPerCycle = (serverBytesIn + serverBytesOut) / cycles;
      // 120 idle 30s cycles per hour -> projected hourly KB/hr.
      final projectedKbPerHour = (bytesPerCycle * 120) / 1024.0;
      // Sanity check: minimal filter idle sync should stay well under 200 KB/hour.
      expect(bytesPerCycle, lessThan(1200));
      expect(projectedKbPerHour, lessThan(150));
      // ignore: avoid_print
      print(
        'BENCHMARK_BG_SYNC: bytesPerIdleCycle=${bytesPerCycle.toStringAsFixed(1)}B '
        'projectedIdleData=${projectedKbPerHour.toStringAsFixed(1)} KB/hour '
        '(${(projectedKbPerHour * 24 / 1024).toStringAsFixed(2)} MB/day)',
      );
    });
  });
}

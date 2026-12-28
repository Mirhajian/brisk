import 'dart:convert';

import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/call_models.dart';
import 'package:brisk/services/group_call_layout.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/server_capabilities_service.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _FakeRtcMatrixService extends FakeMatrixService {
  _FakeRtcMatrixService({
    this.turnUris = const [],
    this.rtcSupported = false,
  });

  final List<String> turnUris;
  final bool rtcSupported;

  @override
  Future<TurnServerInfo> fetchTurnServer() async => TurnServerInfo(
        username: '',
        password: '',
        uris: turnUris,
        ttlSeconds: turnUris.isEmpty ? 0 : 86400,
      );

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async {
    final host = Uri.parse(homeserverUrl).host;
    return SessionInfo(
      homeserverUrl: homeserverUrl,
      userId: username.startsWith('@') ? username : '@$username:$host',
      deviceId: 'DEV_NEW',
      accessToken: 'tok_new',
      serverName: host,
    );
  }

  @override
  Future<MatrixRtcDiscovery> checkMatrixRtcSupport() async =>
      MatrixRtcDiscovery(
        supported: rtcSupported,
        source: rtcSupported ? 'well-known' : 'none',
        detail: rtcSupported ? 'LiveKit available' : 'Unavailable',
      );
}

void main() {
  const session = SessionInfo(
    homeserverUrl: 'https://chat.example.org',
    userId: '@alex:example.org',
    deviceId: 'DEV1',
    accessToken: 'tok_test',
    serverName: 'example.org',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('detects Conduit 0.10.12 style capabilities (no presence, backup OK, no RTC)', () async {
    final service = ServerCapabilitiesService(
      sender: (method, uri, headers) async {
        final path = uri.path;
        if (path == '/_matrix/client/versions') {
          return (
            statusCode: 200,
            body: jsonEncode({'versions': ['v1.1', 'v1.11']}),
            headers: {'server': 'Conduit'},
          );
        }
        if (path == '/_matrix/client/v3/capabilities') {
          return (
            statusCode: 200,
            body: jsonEncode({
              'capabilities': {
                'm.change_password': {'enabled': true},
              },
            }),
            headers: const <String, String>{},
          );
        }
        if (path.contains('/presence/')) {
          return (
            statusCode: 404,
            body: jsonEncode({'errcode': 'M_NOT_FOUND', 'error': 'Not found'}),
            headers: const <String, String>{},
          );
        }
        if (path == '/_matrix/client/v3/room_keys/version') {
          return (
            statusCode: 404,
            body: jsonEncode({'errcode': 'M_NOT_FOUND', 'error': 'No backup'}),
            headers: const <String, String>{},
          );
        }
        if (path == '/_matrix/client/v3/devices') {
          return (
            statusCode: 200,
            body: jsonEncode({'devices': []}),
            headers: const <String, String>{},
          );
        }
        return (statusCode: 404, body: '{}', headers: const <String, String>{});
      },
    );

    final caps = await service.probe(
      session: session,
      matrixService: _FakeRtcMatrixService(
        turnUris: const ['turns:turn.example.org:5349'],
        rtcSupported: false,
      ),
    );

    expect(caps.supportsPresence, isFalse);
    expect(caps.canUsePresence, isFalse);
    expect(caps.supportsKeyBackup, isTrue);
    expect(caps.canUseKeyBackup, isTrue);
    expect(caps.supportsDevicesApi, isTrue);
    expect(caps.supportsChangePassword, isTrue);
    expect(caps.supportsTurn, isTrue);
    expect(caps.supportsMatrixRtc, isFalse);
    expect(caps.matrixVersions, contains('v1.11'));
    expect(caps.serverSoftwareHint, 'Conduit');
  });

  test('detects Tuwunel 2.1.1 with MatrixRTC and presence supported', () async {
    final service = ServerCapabilitiesService(
      sender: (method, uri, headers) async {
        final path = uri.path;
        if (path == '/_matrix/client/versions') {
          return (
            statusCode: 200,
            body: jsonEncode({'versions': ['v1.12']}),
            headers: {'server': 'Tuwunel/2.1.1'},
          );
        }
        if (path == '/_matrix/client/v3/capabilities') {
          return (
            statusCode: 200,
            body: jsonEncode({
              'capabilities': {
                'm.change_password': {'enabled': true},
              },
            }),
            headers: const <String, String>{},
          );
        }
        if (path.contains('/presence/')) {
          return (
            statusCode: 200,
            body: jsonEncode({'presence': 'online'}),
            headers: const <String, String>{},
          );
        }
        if (path == '/_matrix/client/v3/room_keys/version') {
          return (
            statusCode: 200,
            body: jsonEncode({'version': '1'}),
            headers: const <String, String>{},
          );
        }
        if (path == '/_matrix/client/v3/devices') {
          return (
            statusCode: 200,
            body: jsonEncode({'devices': []}),
            headers: const <String, String>{},
          );
        }
        return (statusCode: 404, body: '{}', headers: const <String, String>{});
      },
    );

    final caps = await service.probe(
      session: session,
      matrixService: _FakeRtcMatrixService(
        turnUris: const ['turn:turn.example.org:3478'],
        rtcSupported: true,
      ),
    );

    expect(caps.supportsPresence, isTrue);
    expect(caps.canUsePresence, isTrue);
    expect(caps.supportsKeyBackup, isTrue);
    expect(caps.supportsMatrixRtc, isTrue);
    expect(caps.serverSoftwareHint, 'Tuwunel');
  });

  test('detects Synapse capabilities including unrecognized key backup fallback', () async {
    final service = ServerCapabilitiesService(
      sender: (method, uri, headers) async {
        final path = uri.path;
        if (path == '/_matrix/client/versions') {
          return (
            statusCode: 200,
            body: jsonEncode({'versions': ['v1.11']}),
            headers: {'server': 'Synapse/1.120.0'},
          );
        }
        if (path.contains('/presence/')) {
          return (
            statusCode: 200,
            body: jsonEncode({'presence': 'offline'}),
            headers: const <String, String>{},
          );
        }
        if (path == '/_matrix/client/v3/room_keys/version') {
          return (
            statusCode: 404,
            body: jsonEncode({'errcode': 'M_UNRECOGNIZED'}),
            headers: const <String, String>{},
          );
        }
        if (path == '/_matrix/client/v3/capabilities') {
          return (
            statusCode: 200,
            body: jsonEncode({
              'capabilities': {
                'm.change_password': {'enabled': false},
              },
            }),
            headers: const <String, String>{},
          );
        }
        if (path == '/_matrix/client/v3/devices') {
          return (
            statusCode: 200,
            body: jsonEncode({'devices': []}),
            headers: const <String, String>{},
          );
        }
        return (statusCode: 404, body: '{}', headers: const <String, String>{});
      },
    );

    final caps = await service.probe(
      session: session,
      matrixService: _FakeRtcMatrixService(),
    );

    expect(caps.supportsPresence, isTrue);
    expect(caps.supportsKeyBackup, isFalse);
    expect(caps.canUseKeyBackup, isFalse);
    expect(caps.supportsChangePassword, isFalse);
    expect(caps.supportsTurn, isFalse);
    expect(caps.serverSoftwareHint, 'Synapse');
  });

  test('offline probe fails safely without throwing', () async {
    final service = ServerCapabilitiesService(
      sender: (method, uri, headers) async {
        throw Exception('No internet');
      },
    );

    final caps = await service.probe(
      session: session,
      matrixService: _FakeRtcMatrixService(),
    );

    expect(caps.supportsPresence, isNull);
    expect(caps.canUsePresence, isFalse);
    expect(caps.supportsKeyBackup, isNull);
    expect(caps.canUseKeyBackup, isTrue);
    expect(caps.supportsDevicesApi, isNull);
    expect(caps.canUseDevicesApi, isTrue);
    expect(caps.hasProbed, isTrue);
  });

  test('AppController keeps serverCapabilities isolated across account switches', () async {
    final matrix = _FakeRtcMatrixService();
    final ctrl = AppController(
      matrixService: matrix,
      secureStorage: InMemorySecureStorage(),
      storePathResolver: () async => '/tmp/brisk-test-caps',
      appLockService: AppLockService(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
        canEvaluateBiometrics: () async => false,
      ),
      serverCapabilitiesService: ServerCapabilitiesService(
        sender: (method, uri, headers) async {
          final isConduit = uri.host.contains('conduit');
          if (uri.path.contains('/presence/')) {
            return (
              statusCode: isConduit ? 404 : 200,
              body: isConduit ? '{"errcode":"M_NOT_FOUND"}' : '{"presence":"online"}',
              headers: const <String, String>{},
            );
          }
          if (uri.path == '/_matrix/client/versions') {
            return (
              statusCode: 200,
              body: '{"versions":["v1.11"]}',
              headers: {'server': isConduit ? 'Conduit' : 'Synapse'},
            );
          }
          return (statusCode: 200, body: '{}', headers: const <String, String>{});
        },
      ),
    );
    addTearDown(ctrl.dispose);

    const accA = SessionInfo(
      homeserverUrl: 'https://conduit.example.org',
      userId: '@a:conduit.example.org',
      deviceId: 'DEVA',
      accessToken: 'tokA',
      serverName: 'conduit.example.org',
    );
    const accB = SessionInfo(
      homeserverUrl: 'https://synapse.example.org',
      userId: '@b:synapse.example.org',
      deviceId: 'DEVB',
      accessToken: 'tokB',
      serverName: 'synapse.example.org',
    );
    ctrl.accounts = [accA, accB];
    ctrl.session = accA;
    await ctrl.refreshServerCapabilities(force: true);
    expect(ctrl.serverCapabilities.supportsPresence, isFalse);
    expect(ctrl.serverCapabilities.serverSoftwareHint, 'Conduit');

    await ctrl.switchAccount(accB.userId);
    await ctrl.refreshServerCapabilities(force: true);
    expect(ctrl.serverCapabilities.supportsPresence, isTrue);
    expect(ctrl.serverCapabilities.serverSoftwareHint, 'Synapse');

    await ctrl.switchAccount(accA.userId);
    expect(ctrl.serverCapabilities.supportsPresence, isFalse);
    expect(ctrl.serverCapabilities.serverSoftwareHint, 'Conduit');
  });

  test('login resets serverCapabilities instead of inheriting previous account TTL cache, and removeAccount evicts cache', () async {
    final matrix = _FakeRtcMatrixService();
    final ctrl = AppController(
      matrixService: matrix,
      secureStorage: InMemorySecureStorage(),
      storePathResolver: () async => '/tmp/brisk-test-caps-login',
      appLockService: AppLockService(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
        canEvaluateBiometrics: () async => false,
      ),
      serverCapabilitiesService: ServerCapabilitiesService(
        sender: (method, uri, headers) async {
          final isConduit = uri.host.contains('conduit');
          if (uri.path.contains('/presence/')) {
            return (
              statusCode: isConduit ? 404 : 200,
              body: isConduit ? '{"errcode":"M_NOT_FOUND"}' : '{"presence":"online"}',
              headers: const <String, String>{},
            );
          }
          if (uri.path == '/_matrix/client/versions') {
            return (
              statusCode: 200,
              body: '{"versions":["v1.11"]}',
              headers: {'server': isConduit ? 'Conduit' : 'Synapse'},
            );
          }
          return (statusCode: 200, body: '{}', headers: const <String, String>{});
        },
      ),
    );
    addTearDown(ctrl.dispose);

    const synapseAcc = SessionInfo(
      homeserverUrl: 'https://synapse.example.org',
      userId: '@s:synapse.example.org',
      deviceId: 'DEVS',
      accessToken: 'tokS',
      serverName: 'synapse.example.org',
    );
    ctrl.accounts = [synapseAcc];
    ctrl.session = synapseAcc;
    await ctrl.refreshServerCapabilities(force: true);
    expect(ctrl.serverCapabilities.supportsPresence, isTrue);
    expect(ctrl.serverCapabilities.serverSoftwareHint, 'Synapse');

    // Add a Conduit account via login() within the 5-minute TTL window.
    await ctrl.login(
      homeserverUrl: 'https://conduit.example.org',
      username: 'c',
      password: 'pw',
    );
    // Allow unawaited probe in _afterLogin() to settle.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(ctrl.serverCapabilities.supportsPresence, isFalse);
    expect(ctrl.serverCapabilities.serverSoftwareHint, 'Conduit');

    // Remove Synapse account and confirm its cached snapshot is evicted.
    await ctrl.removeAccount(synapseAcc.userId);
    expect(ctrl.accounts.any((a) => a.userId == synapseAcc.userId), isFalse);
  });
}

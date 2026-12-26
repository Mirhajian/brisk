import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

typedef DevicesHttpSender = Future<({int statusCode, String body})> Function(
  String method,
  Uri uri,
  Map<String, String> headers,
  String? body,
);

class MatrixDeviceSession {
  const MatrixDeviceSession({
    required this.deviceId,
    this.displayName,
    this.lastSeenIp,
    this.lastSeenTs,
    this.isCurrent = false,
  });

  final String deviceId;
  final String? displayName;
  final String? lastSeenIp;
  final int? lastSeenTs;
  final bool isCurrent;

  String get label {
    final name = displayName?.trim();
    if (name != null && name.isNotEmpty) {
      return name;
    }
    return deviceId;
  }

  DateTime? get lastSeenAt => lastSeenTs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(lastSeenTs!);
}

class DevicesServiceException implements Exception {
  const DevicesServiceException({
    required this.message,
    this.needsPassword = false,
    this.statusCode,
  });

  final String message;
  final bool needsPassword;
  final int? statusCode;

  @override
  String toString() => statusCode == null
      ? 'DevicesServiceException: $message'
      : 'DevicesServiceException($statusCode): $message';
}

class DevicesService {
  DevicesService({this.sender});

  final DevicesHttpSender? sender;

  static const Duration _timeout = Duration(seconds: 15);
  static const String _passwordFlowType = 'm.login.password';

  Future<List<MatrixDeviceSession>> listDevices({
    required SessionInfo session,
  }) async {
    final uri = _endpoint(session, '/_matrix/client/v3/devices');
    final res = await _send(
      'GET',
      uri,
      _authHeaders(session),
      null,
    );

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw DevicesServiceException(
        message: _extractErrorMessage(res.body, res.statusCode),
        statusCode: res.statusCode,
      );
    }

    final decoded = _decodeJsonObject(res.body);
    final rawDevices = decoded?['devices'];
    if (rawDevices is! List) {
      throw DevicesServiceException(
        message: 'Invalid devices response from server',
        statusCode: res.statusCode,
      );
    }

    final devices = <MatrixDeviceSession>[];
    for (final entry in rawDevices) {
      if (entry is! Map) continue;
      final deviceId = entry['device_id'];
      if (deviceId is! String || deviceId.isEmpty) continue;
      final rawDisplayName = entry['display_name'];
      final rawLastSeenIp = entry['last_seen_ip'];
      final rawLastSeenTs = entry['last_seen_ts'];

      devices.add(
        MatrixDeviceSession(
          deviceId: deviceId,
          displayName: rawDisplayName is String ? rawDisplayName : null,
          lastSeenIp: rawLastSeenIp is String ? rawLastSeenIp : null,
          lastSeenTs: rawLastSeenTs is num ? rawLastSeenTs.toInt() : null,
          isCurrent: deviceId == session.deviceId,
        ),
      );
    }

    devices.sort((a, b) {
      if (a.isCurrent != b.isCurrent) {
        return a.isCurrent ? -1 : 1;
      }
      final tsA = a.lastSeenTs;
      final tsB = b.lastSeenTs;
      if (tsA == null && tsB == null) {
        return a.deviceId.compareTo(b.deviceId);
      }
      if (tsA == null) return 1;
      if (tsB == null) return -1;
      final cmp = tsB.compareTo(tsA);
      if (cmp != 0) return cmp;
      return a.deviceId.compareTo(b.deviceId);
    });

    return devices;
  }

  Future<void> deleteDevices({
    required SessionInfo session,
    required List<String> deviceIds,
    String? password,
  }) async {
    if (deviceIds.isEmpty) return;

    final uri = _endpoint(session, '/_matrix/client/v3/delete_devices');
    final headers = _authHeaders(session, hasJsonBody: true);
    final initialBody = jsonEncode({'devices': deviceIds});

    final res = await _send('POST', uri, headers, initialBody);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return;
    }

    if (res.statusCode == 401) {
      final challenge = _decodeJsonObject(res.body);
      final uiaaSession = challenge?['session'];
      final supportsPassword = _supportsPasswordFlow(challenge?['flows']);
      if (uiaaSession is String && uiaaSession.isNotEmpty && supportsPassword) {
        if (password == null || password.isEmpty) {
          throw const DevicesServiceException(
            message: 'Password required to terminate sessions',
            needsPassword: true,
            statusCode: 401,
          );
        }

        final authBody = jsonEncode({
          'devices': deviceIds,
          'auth': {
            'type': _passwordFlowType,
            'identifier': {
              'type': 'm.id.user',
              'user': session.userId,
            },
            'password': password,
            'session': uiaaSession,
          },
        });

        final retry = await _send('POST', uri, headers, authBody);
        if (retry.statusCode >= 200 && retry.statusCode < 300) {
          return;
        }

        final retryJson = _decodeJsonObject(retry.body);
        final retryNeedsPassword = retry.statusCode == 401 &&
            _supportsPasswordFlow(retryJson?['flows']);
        throw DevicesServiceException(
          message: _extractErrorMessage(retry.body, retry.statusCode),
          needsPassword: retryNeedsPassword,
          statusCode: retry.statusCode,
        );
      }
    }

    throw DevicesServiceException(
      message: _extractErrorMessage(res.body, res.statusCode),
      statusCode: res.statusCode,
    );
  }

  Future<void> deleteDevice({
    required SessionInfo session,
    required String deviceId,
    String? password,
  }) {
    return deleteDevices(
      session: session,
      deviceIds: [deviceId],
      password: password,
    );
  }

  Future<void> renameDevice({
    required SessionInfo session,
    required String deviceId,
    required String displayName,
  }) async {
    final encodedId = Uri.encodeComponent(deviceId);
    final uri = _endpoint(session, '/_matrix/client/v3/devices/$encodedId');
    final res = await _send(
      'PUT',
      uri,
      _authHeaders(session, hasJsonBody: true),
      jsonEncode({'display_name': displayName}),
    );

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw DevicesServiceException(
        message: _extractErrorMessage(res.body, res.statusCode),
        statusCode: res.statusCode,
      );
    }
  }

  Uri _endpoint(SessionInfo session, String path) {
    var base = session.homeserverUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return Uri.parse('$base$path');
  }

  Map<String, String> _authHeaders(
    SessionInfo session, {
    bool hasJsonBody = false,
  }) {
    return {
      'Authorization': 'Bearer ${session.accessToken}',
      'Accept': 'application/json',
      if (hasJsonBody) 'Content-Type': 'application/json',
    };
  }

  Future<({int statusCode, String body})> _send(
    String method,
    Uri uri,
    Map<String, String> headers,
    String? body,
  ) {
    final custom = sender;
    if (custom != null) {
      return custom(method, uri, headers, body);
    }
    return _sendWithHttpClient(method, uri, headers, body);
  }

  Future<({int statusCode, String body})> _sendWithHttpClient(
    String method,
    Uri uri,
    Map<String, String> headers,
    String? body,
  ) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final request = await client.openUrl(method, uri).timeout(_timeout);
      headers.forEach((key, value) {
        request.headers.set(key, value);
      });
      if (body != null) {
        final bytes = utf8.encode(body);
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close().timeout(_timeout);
      final responseBody =
          await response.transform(utf8.decoder).join().timeout(_timeout);
      return (statusCode: response.statusCode, body: responseBody);
    } on TimeoutException {
      throw const DevicesServiceException(message: 'Request timed out');
    } on SocketException catch (e) {
      throw DevicesServiceException(message: 'Network error: ${e.message}');
    } on HttpException catch (e) {
      throw DevicesServiceException(message: 'HTTP error: ${e.message}');
    } finally {
      client.close(force: true);
    }
  }

  bool _supportsPasswordFlow(dynamic flows) {
    if (flows is! List) return false;
    for (final flow in flows) {
      if (flow is! Map) continue;
      final stages = flow['stages'];
      if (stages is List && stages.contains(_passwordFlowType)) {
        return true;
      }
    }
    return false;
  }

  Map<String, dynamic>? _decodeJsonObject(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }
    return null;
  }

  String _extractErrorMessage(String body, int statusCode) {
    final decoded = _decodeJsonObject(body);
    final error = decoded?['error'];
    if (error is String && error.trim().isNotEmpty) {
      return error.trim();
    }
    return 'Request failed (HTTP $statusCode)';
  }
}

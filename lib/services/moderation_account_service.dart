import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

typedef ModerationHttpSender = Future<({int statusCode, String body})> Function(
  String method,
  Uri uri,
  Map<String, String> headers,
  String? body,
);

/// Structured error returned by [ModerationAccountService].
class ModerationAccountException implements Exception {
  const ModerationAccountException({
    required this.message,
    this.statusCode,
    this.errcode,
    this.wrongPassword = false,
    this.unsupportedByServer = false,
  });

  final String message;
  final int? statusCode;
  final String? errcode;
  final bool wrongPassword;
  final bool unsupportedByServer;

  @override
  String toString() => statusCode == null
      ? 'ModerationAccountException: $message'
      : 'ModerationAccountException($statusCode): $message';
}

/// Result returned when `/_matrix/client/v3/account/deactivate` succeeds.
class DeactivateAccountResult {
  const DeactivateAccountResult({this.idServerUnbindResult});

  final String? idServerUnbindResult;
}

/// Matrix Client-Server moderation & account deactivation service.
///
/// Server compatibility notes (verified against Conduit 0.10.12 source):
/// - `POST /_matrix/client/v3/rooms/{roomId}/report/{eventId}`: SUPPORTED on
///   Conduit 0.10.12, Tuwunel 2.1.1, and Synapse. Conduit requires `score` in
///   `-100..=0` and `reason` length `<= 250` characters.
/// - `POST /_matrix/client/v3/users/{userId}/report` (Matrix v1.13 / MSC4155):
///   NOT implemented in Conduit 0.10.12 (`404`/`M_UNRECOGNIZED`); supported on
///   Synapse / Tuwunel advertising Matrix v1.13+.
/// - `POST /_matrix/client/v3/account/deactivate`: SUPPORTED on Conduit 0.10.12
///   (2-step UIAA `m.login.password`). Conduit leaves all rooms, revokes all
///   tokens, and permanently deactivates the account, but does NOT erase past
///   room messages even if `erase: true` is sent.
class ModerationAccountService {
  ModerationAccountService({this.sender});

  final ModerationHttpSender? sender;

  static const Duration _timeout = Duration(seconds: 20);
  static const String _passwordFlowType = 'm.login.password';

  /// Conduit 0.10.12 rejects report reasons longer than 250 Unicode scalar
  /// characters with `M_INVALID_PARAM`.
  static const int maxReportReasonLength = 250;

  /// Normalizes a report reason to Conduit's 250-character limit.
  static String? normalizeReason(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final runes = trimmed.runes;
    if (runes.length <= maxReportReasonLength) return trimmed;
    return String.fromCharCodes(runes.take(maxReportReasonLength));
  }

  /// Reports an event in [roomId] via
  /// `POST /_matrix/client/v3/rooms/{roomId}/report/{eventId}`.
  Future<void> reportMessage({
    required SessionInfo session,
    required String roomId,
    required String eventId,
    String? reason,
    int score = -100,
  }) async {
    final cleanRoom = roomId.trim();
    final cleanEvent = eventId.trim();
    if (cleanRoom.isEmpty || cleanEvent.isEmpty) {
      throw const ModerationAccountException(
        message: 'Missing room or message identifier.',
      );
    }

    final clampedScore = score.clamp(-100, 0);
    final normalizedReason = normalizeReason(reason);
    final payload = <String, Object?>{
      'score': clampedScore,
      if (normalizedReason != null) 'reason': normalizedReason,
    };

    final encodedRoom = Uri.encodeComponent(cleanRoom);
    final encodedEvent = Uri.encodeComponent(cleanEvent);
    final uri = _endpoint(
      session,
      '/_matrix/client/v3/rooms/$encodedRoom/report/$encodedEvent',
    );
    final res = await _send(
      'POST',
      uri,
      _authHeaders(session),
      jsonEncode(payload),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) return;

    final errcode = _extractErrcode(res.body);
    throw ModerationAccountException(
      message: _extractErrorMessage(res.body, res.statusCode),
      statusCode: res.statusCode,
      errcode: errcode,
      unsupportedByServer: _isUnsupportedRoute(res.statusCode, errcode),
    );
  }

  /// Reports a user via Matrix v1.13 `POST /_matrix/client/v3/users/{userId}/report`.
  /// Throws [ModerationAccountException] with `unsupportedByServer == true` on
  /// homeservers (such as Conduit 0.10.12) that do not implement this route.
  Future<void> reportUser({
    required SessionInfo session,
    required String userId,
    String? reason,
  }) async {
    final cleanUser = userId.trim();
    if (cleanUser.isEmpty) {
      throw const ModerationAccountException(
        message: 'Missing Matrix user ID.',
      );
    }
    final normalizedReason = normalizeReason(reason);
    final payload = <String, Object?>{
      if (normalizedReason != null) 'reason': normalizedReason,
    };

    final encodedUser = Uri.encodeComponent(cleanUser);
    final uri = _endpoint(
      session,
      '/_matrix/client/v3/users/$encodedUser/report',
    );
    final res = await _send(
      'POST',
      uri,
      _authHeaders(session),
      jsonEncode(payload),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) return;

    final errcode = _extractErrcode(res.body);
    throw ModerationAccountException(
      message: _extractErrorMessage(res.body, res.statusCode),
      statusCode: res.statusCode,
      errcode: errcode,
      unsupportedByServer:
          res.statusCode == 404 || _isUnsupportedRoute(res.statusCode, errcode),
    );
  }

  /// Permanently deactivates the signed-in account via
  /// `POST /_matrix/client/v3/account/deactivate` with standard Matrix 2-step
  /// UIAA (`m.login.password`).
  ///
  /// The password is never logged or persisted.
  Future<DeactivateAccountResult> deactivateAccount({
    required SessionInfo session,
    required String password,
    bool erase = false,
  }) async {
    if (password.isEmpty) {
      throw const ModerationAccountException(
        message: 'Current password is required.',
        wrongPassword: true,
      );
    }

    final uri = _endpoint(session, '/_matrix/client/v3/account/deactivate');
    final basePayload = <String, Object?>{
      'erase': erase,
    };

    // Step 1: request UIAA challenge / session token.
    final first = await _send(
      'POST',
      uri,
      _authHeaders(session),
      jsonEncode(basePayload),
    );

    if (first.statusCode >= 200 && first.statusCode < 300) {
      return _parseDeactivateResponse(first.body);
    }

    if (first.statusCode != 401) {
      final errcode = _extractErrcode(first.body);
      throw ModerationAccountException(
        message: _extractErrorMessage(first.body, first.statusCode),
        statusCode: first.statusCode,
        errcode: errcode,
        unsupportedByServer: _isUnsupportedRoute(first.statusCode, errcode),
      );
    }

    final uiaa = _decodeJsonObject(first.body);
    final uiaaSession = uiaa?['session'] as String?;
    final supportsPasswordFlow = _flowsIncludePassword(uiaa?['flows']);
    if (!supportsPasswordFlow) {
      throw ModerationAccountException(
        message:
            'This server requires an unsupported authentication method to deactivate accounts.',
        statusCode: first.statusCode,
        errcode: _extractErrcode(first.body),
      );
    }

    // Step 2: submit UIAA m.login.password challenge.
    final authPayload = <String, Object?>{
      'type': _passwordFlowType,
      'identifier': {
        'type': 'm.id.user',
        'user': session.userId,
      },
      'password': password,
      if (uiaaSession != null && uiaaSession.isNotEmpty) 'session': uiaaSession,
    };

    final second = await _send(
      'POST',
      uri,
      _authHeaders(session),
      jsonEncode({
        ...basePayload,
        'auth': authPayload,
      }),
    );

    if (second.statusCode >= 200 && second.statusCode < 300) {
      return _parseDeactivateResponse(second.body);
    }

    final errcode = _extractErrcode(second.body);
    final isWrongPassword = second.statusCode == 401 ||
        second.statusCode == 403 ||
        errcode == 'M_FORBIDDEN';
    throw ModerationAccountException(
      message: isWrongPassword
          ? 'Incorrect password. Please try again.'
          : _extractErrorMessage(second.body, second.statusCode),
      statusCode: second.statusCode,
      errcode: errcode,
      wrongPassword: isWrongPassword,
    );
  }

  static DeactivateAccountResult _parseDeactivateResponse(String body) {
    final obj = _decodeJsonObject(body);
    final status = obj?['id_server_unbind_result'];
    return DeactivateAccountResult(
      idServerUnbindResult: status is String ? status : null,
    );
  }

  static bool _flowsIncludePassword(Object? rawFlows) {
    if (rawFlows is! List || rawFlows.isEmpty) return true;
    for (final flow in rawFlows) {
      if (flow is Map && flow['stages'] is List) {
        final stages = flow['stages'] as List;
        if (stages.contains(_passwordFlowType)) {
          return true;
        }
      }
    }
    return false;
  }

  static bool _isUnsupportedRoute(int statusCode, String? errcode) {
    return statusCode == 405 ||
        statusCode == 501 ||
        errcode == 'M_UNRECOGNIZED';
  }

  Uri _endpoint(SessionInfo session, String path) {
    var base = session.homeserverUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return Uri.parse('$base$path');
  }

  Map<String, String> _authHeaders(SessionInfo session) => {
        'Authorization': 'Bearer ${session.accessToken}',
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      };

  Future<({int statusCode, String body})> _send(
    String method,
    Uri uri,
    Map<String, String> headers,
    String? body,
  ) async {
    final custom = sender;
    if (custom != null) {
      return custom(method, uri, headers, body).timeout(_timeout);
    }
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final request = await client.openUrl(method, uri).timeout(_timeout);
      headers.forEach((k, v) => request.headers.set(k, v));
      if (body != null) {
        request.add(utf8.encode(body));
      }
      final response = await request.close().timeout(_timeout);
      final respBody =
          await response.transform(utf8.decoder).join().timeout(_timeout);
      return (statusCode: response.statusCode, body: respBody);
    } on TimeoutException {
      throw const ModerationAccountException(
        message: 'Server request timed out. Check your connection.',
      );
    } on SocketException {
      throw const ModerationAccountException(
        message: 'Could not reach the homeserver. Check your connection.',
      );
    } finally {
      client.close(force: true);
    }
  }

  static Map<String, dynamic>? _decodeJsonObject(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  static String? _extractErrcode(String raw) {
    final obj = _decodeJsonObject(raw);
    final code = obj?['errcode'];
    return code is String ? code : null;
  }

  static String _extractErrorMessage(String raw, int statusCode) {
    final obj = _decodeJsonObject(raw);
    final err = obj?['error'];
    if (err is String && err.trim().isNotEmpty) {
      return err.trim();
    }
    return 'Server returned HTTP $statusCode';
  }
}

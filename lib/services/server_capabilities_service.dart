import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'matrix_service.dart';
import 'models.dart';

/// Injectable HTTP sender matching `DevicesService` for deterministic tests.
typedef CapabilitiesHttpSender = Future<
    ({
      int statusCode,
      String body,
      Map<String, String> headers,
    })> Function(
  String method,
  Uri uri,
  Map<String, String> headers,
);

/// Probed capabilities of the connected Matrix homeserver (Conduit, Tuwunel,
/// Synapse, etc.).
///
/// Feature gating MUST rely on the capability booleans — never on
/// [serverSoftwareHint], which is strictly informational for About Brisk.
class ServerCapabilities {
  const ServerCapabilities({
    this.supportsPresence,
    this.supportsKeyBackup,
    this.supportsDevicesApi,
    this.supportsChangePassword,
    this.supportsTurn,
    this.supportsMatrixRtc,
    this.matrixVersions = const [],
    this.serverSoftwareHint,
    this.probedAt,
    this.isProbing = false,
  });

  static const ServerCapabilities unknown = ServerCapabilities();

  /// `true` if `/_matrix/client/v3/presence/<user>/status` succeeds,
  /// `false` if server returns `403`/`404`/`405`/`501`/`M_UNRECOGNIZED`/`M_NOT_FOUND`,
  /// `null` if unknown/offline.
  final bool? supportsPresence;

  /// `true` if `/_matrix/client/v3/room_keys/version` returns `200` OR `404`
  /// with `errcode == 'M_NOT_FOUND'` (endpoint exists, no backup configured),
  /// `false` if `M_UNRECOGNIZED`/`405`/`501`, `null` if unknown.
  final bool? supportsKeyBackup;

  /// `true` if `/_matrix/client/v3/devices` works; defaults safe unless rejected.
  final bool? supportsDevicesApi;

  /// Parsed from `/_matrix/client/v3/capabilities` (`m.change_password.enabled`).
  final bool? supportsChangePassword;

  /// `true` if `fetchTurnServer()` returned at least one URI.
  final bool? supportsTurn;

  /// `true` if `checkMatrixRtcSupport().supported` is `true`.
  final bool? supportsMatrixRtc;

  /// Advertised spec versions from `/_matrix/client/versions`.
  final List<String> matrixVersions;

  /// Informational label only (e.g., `Conduit`, `Tuwunel`, `Synapse`).
  final String? serverSoftwareHint;

  final DateTime? probedAt;
  final bool isProbing;

  /// Whether Presence / Last Seen privacy controls should be shown.
  /// Strict check so Conduit (404 presence) never flashes broken controls.
  bool get canUsePresence => supportsPresence == true;

  /// Fail-safe: keep key backup visible unless server explicitly rejects it.
  bool get canUseKeyBackup => supportsKeyBackup != false;

  /// Fail-safe: keep devices API visible unless server explicitly rejects it.
  bool get canUseDevicesApi => supportsDevicesApi != false;

  bool get canUseTurn => supportsTurn == true;

  bool get canUseMatrixRtc => supportsMatrixRtc == true;

  /// Matrix v1.13+ introduces `POST /_matrix/client/v3/users/{userId}/report`
  /// (MSC4155). Conduit 0.10.12 advertises up to `v1.11` and does not implement
  /// user-level reporting (only message-level `/rooms/{roomId}/report/{eventId}`).
  bool get supportsReportUser {
    for (final raw in matrixVersions) {
      final m = RegExp(r'^v(\d+)\.(\d+)').firstMatch(raw.trim());
      if (m == null) continue;
      final major = int.tryParse(m.group(1) ?? '') ?? 0;
      final minor = int.tryParse(m.group(2) ?? '') ?? 0;
      if (major > 1 || (major == 1 && minor >= 13)) {
        return true;
      }
    }
    return false;
  }

  /// Standard Matrix v1.0+ `POST /_matrix/client/v3/rooms/{roomId}/report/{eventId}`
  /// is supported by Conduit 0.10.12, Tuwunel 2.1.1, and Synapse.
  bool get supportsReportMessage => true;

  bool get hasProbed => probedAt != null;

  ServerCapabilities copyWith({
    Object? supportsPresence = _sentinel,
    Object? supportsKeyBackup = _sentinel,
    Object? supportsDevicesApi = _sentinel,
    Object? supportsChangePassword = _sentinel,
    Object? supportsTurn = _sentinel,
    Object? supportsMatrixRtc = _sentinel,
    List<String>? matrixVersions,
    Object? serverSoftwareHint = _sentinel,
    Object? probedAt = _sentinel,
    bool? isProbing,
  }) {
    return ServerCapabilities(
      supportsPresence: supportsPresence == _sentinel
          ? this.supportsPresence
          : supportsPresence as bool?,
      supportsKeyBackup: supportsKeyBackup == _sentinel
          ? this.supportsKeyBackup
          : supportsKeyBackup as bool?,
      supportsDevicesApi: supportsDevicesApi == _sentinel
          ? this.supportsDevicesApi
          : supportsDevicesApi as bool?,
      supportsChangePassword: supportsChangePassword == _sentinel
          ? this.supportsChangePassword
          : supportsChangePassword as bool?,
      supportsTurn:
          supportsTurn == _sentinel ? this.supportsTurn : supportsTurn as bool?,
      supportsMatrixRtc: supportsMatrixRtc == _sentinel
          ? this.supportsMatrixRtc
          : supportsMatrixRtc as bool?,
      matrixVersions: matrixVersions ?? this.matrixVersions,
      serverSoftwareHint: serverSoftwareHint == _sentinel
          ? this.serverSoftwareHint
          : serverSoftwareHint as String?,
      probedAt: probedAt == _sentinel ? this.probedAt : probedAt as DateTime?,
      isProbing: isProbing ?? this.isProbing,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ServerCapabilities) return false;
    if (matrixVersions.length != other.matrixVersions.length) return false;
    for (var i = 0; i < matrixVersions.length; i++) {
      if (matrixVersions[i] != other.matrixVersions[i]) return false;
    }
    return supportsPresence == other.supportsPresence &&
        supportsKeyBackup == other.supportsKeyBackup &&
        supportsDevicesApi == other.supportsDevicesApi &&
        supportsChangePassword == other.supportsChangePassword &&
        supportsTurn == other.supportsTurn &&
        supportsMatrixRtc == other.supportsMatrixRtc &&
        serverSoftwareHint == other.serverSoftwareHint &&
        probedAt == other.probedAt &&
        isProbing == other.isProbing;
  }

  @override
  int get hashCode => Object.hash(
        supportsPresence,
        supportsKeyBackup,
        supportsDevicesApi,
        supportsChangePassword,
        supportsTurn,
        supportsMatrixRtc,
        Object.hashAll(matrixVersions),
        serverSoftwareHint,
        probedAt,
        isProbing,
      );
}

const Object _sentinel = Object();

/// Probes Matrix homeserver endpoints to determine supported features cleanly
/// across Conduit, Tuwunel, Synapse, and other compliant servers.
class ServerCapabilitiesService {
  ServerCapabilitiesService({this.sender});

  final CapabilitiesHttpSender? sender;

  static const Duration _timeout = Duration(seconds: 6);

  Future<ServerCapabilities> probe({
    required SessionInfo session,
    required MatrixService matrixService,
  }) async {
    final base = _normalizeBase(session.homeserverUrl);
    final authHeaders = <String, String>{
      'Authorization': 'Bearer ${session.accessToken}',
      'Accept': 'application/json',
    };
    final publicHeaders = const <String, String>{
      'Accept': 'application/json',
    };
    final encodedUser = Uri.encodeComponent(session.userId);

    final versionsFuture = _safeGet('$base/_matrix/client/versions', publicHeaders);
    final capsFuture = _safeGet('$base/_matrix/client/v3/capabilities', authHeaders);
    final presenceFuture = _safeGet(
      '$base/_matrix/client/v3/presence/$encodedUser/status',
      authHeaders,
    );
    final backupFuture =
        _safeGet('$base/_matrix/client/v3/room_keys/version', authHeaders);
    final devicesFuture = _safeGet('$base/_matrix/client/v3/devices', authHeaders);
    final turnFuture = _safeProbeTurn(matrixService);
    final rtcFuture = _safeProbeRtc(matrixService);

    final results = await Future.wait<Object?>([
      versionsFuture,
      capsFuture,
      presenceFuture,
      backupFuture,
      devicesFuture,
      turnFuture,
      rtcFuture,
    ]);

    final versionsRes = results[0] as _HttpResult?;
    final capsRes = results[1] as _HttpResult?;
    final presenceRes = results[2] as _HttpResult?;
    final backupRes = results[3] as _HttpResult?;
    final devicesRes = results[4] as _HttpResult?;
    final supportsTurn = results[5] as bool?;
    final supportsRtc = results[6] as bool?;

    // Versions + informational software hint.
    final versions = <String>[];
    String? softwareHint;
    if (versionsRes != null) {
      softwareHint = _detectSoftwareHint(versionsRes.headers, versionsRes.body);
      if (versionsRes.statusCode >= 200 && versionsRes.statusCode < 300) {
        final json = _decodeObject(versionsRes.body);
        final rawVersions = json?['versions'];
        if (rawVersions is List) {
          for (final v in rawVersions) {
            if (v is String && v.isNotEmpty) versions.add(v);
          }
        }
      }
    }
    softwareHint ??= _detectSoftwareHint(capsRes?.headers, capsRes?.body);

    // m.change_password capability.
    bool? supportsChangePassword;
    if (capsRes != null && capsRes.statusCode >= 200 && capsRes.statusCode < 300) {
      final json = _decodeObject(capsRes.body);
      final capabilities = json?['capabilities'];
      if (capabilities is Map) {
        final changePw = capabilities['m.change_password'];
        if (changePw is Map && changePw['enabled'] is bool) {
          supportsChangePassword = changePw['enabled'] as bool;
        }
      }
    }

    // Presence endpoint probe.
    bool? supportsPresence;
    if (presenceRes != null) {
      if (presenceRes.statusCode >= 200 && presenceRes.statusCode < 300) {
        supportsPresence = true;
      } else if (_isUnsupportedEndpoint(presenceRes.statusCode, presenceRes.body) ||
          presenceRes.statusCode == 403 ||
          presenceRes.statusCode == 404) {
        supportsPresence = false;
      }
    }

    // Key backup endpoint probe: 404 M_NOT_FOUND means supported, no backup yet.
    bool? supportsKeyBackup;
    if (backupRes != null) {
      final errcode = _errcodeOf(backupRes.body);
      if (backupRes.statusCode >= 200 && backupRes.statusCode < 300) {
        supportsKeyBackup = true;
      } else if (backupRes.statusCode == 404 &&
          (errcode == 'M_NOT_FOUND' || errcode == 'M_NO_BACKUP')) {
        supportsKeyBackup = true;
      } else if (errcode == 'M_UNRECOGNIZED' ||
          backupRes.statusCode == 405 ||
          backupRes.statusCode == 501) {
        supportsKeyBackup = false;
      }
    }

    // Devices API probe.
    bool? supportsDevicesApi;
    if (devicesRes != null) {
      final errcode = _errcodeOf(devicesRes.body);
      if (devicesRes.statusCode >= 200 && devicesRes.statusCode < 300) {
        supportsDevicesApi = true;
      } else if (errcode == 'M_UNRECOGNIZED' ||
          devicesRes.statusCode == 405 ||
          devicesRes.statusCode == 501) {
        supportsDevicesApi = false;
      }
    }

    return ServerCapabilities(
      supportsPresence: supportsPresence,
      supportsKeyBackup: supportsKeyBackup,
      supportsDevicesApi: supportsDevicesApi,
      supportsChangePassword: supportsChangePassword,
      supportsTurn: supportsTurn,
      supportsMatrixRtc: supportsRtc,
      matrixVersions: versions,
      serverSoftwareHint: softwareHint,
      probedAt: DateTime.now(),
      isProbing: false,
    );
  }

  Future<bool?> _safeProbeTurn(MatrixService matrixService) async {
    try {
      final info = await matrixService.fetchTurnServer().timeout(_timeout);
      return info.uris.isNotEmpty;
    } catch (_) {
      return null;
    }
  }

  Future<bool?> _safeProbeRtc(MatrixService matrixService) async {
    try {
      final info = await matrixService.checkMatrixRtcSupport().timeout(_timeout);
      return info.supported;
    } catch (_) {
      return null;
    }
  }

  Future<_HttpResult?> _safeGet(String url, Map<String, String> headers) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    try {
      final custom = sender;
      if (custom != null) {
        final r = await custom('GET', uri, headers).timeout(_timeout);
        return _HttpResult(
          statusCode: r.statusCode,
          body: r.body,
          headers: _lowerCaseHeaders(r.headers),
        );
      }
      final client = HttpClient()..connectionTimeout = _timeout;
      try {
        final request = await client.getUrl(uri).timeout(_timeout);
        headers.forEach((k, v) => request.headers.set(k, v));
        final response = await request.close().timeout(_timeout);
        final body = await response.transform(utf8.decoder).join().timeout(_timeout);
        final outHeaders = <String, String>{};
        response.headers.forEach((name, values) {
          if (values.isNotEmpty) {
            outHeaders[name.toLowerCase()] = values.join(', ');
          }
        });
        return _HttpResult(
          statusCode: response.statusCode,
          body: body,
          headers: outHeaders,
        );
      } finally {
        client.close(force: true);
      }
    } catch (_) {
      return null;
    }
  }

  static String _normalizeBase(String raw) {
    var base = raw.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return base;
  }

  static Map<String, String> _lowerCaseHeaders(Map<String, String> headers) {
    return {
      for (final e in headers.entries) e.key.toLowerCase(): e.value,
    };
  }

  static Map<String, dynamic>? _decodeObject(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  static String? _errcodeOf(String body) {
    final json = _decodeObject(body);
    final code = json?['errcode'];
    return code is String ? code : null;
  }

  static bool _isUnsupportedEndpoint(int statusCode, String body) {
    final code = _errcodeOf(body);
    return statusCode == 405 ||
        statusCode == 501 ||
        code == 'M_UNRECOGNIZED' ||
        code == 'M_NOT_FOUND';
  }

  static String? _detectSoftwareHint(Map<String, String>? headers, String? body) {
    final serverHeader = (headers?['server'] ?? '').toLowerCase();
    if (serverHeader.contains('tuwunel')) return 'Tuwunel';
    if (serverHeader.contains('conduwuit')) return 'Conduwuit';
    if (serverHeader.contains('conduit')) return 'Conduit';
    if (serverHeader.contains('synapse')) return 'Synapse';
    if (serverHeader.contains('dendrite')) return 'Dendrite';
    if (body != null && body.isNotEmpty) {
      final json = _decodeObject(body);
      final unstable = json?['unstable_features'];
      if (unstable is Map) {
        if (unstable.keys.any((k) => k.toString().contains('tuwunel'))) {
          return 'Tuwunel';
        }
        if (unstable.keys.any((k) => k.toString().contains('conduwuit'))) {
          return 'Conduwuit';
        }
      }
    }
    return null;
  }
}

class _HttpResult {
  const _HttpResult({
    required this.statusCode,
    required this.body,
    required this.headers,
  });

  final int statusCode;
  final String body;
  final Map<String, String> headers;
}

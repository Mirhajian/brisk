/// Pure URL normalization and validation helpers for Matrix homeserver inputs.
///
/// Rules:
/// - Bare domains like `example.org` or `matrix.example.org:8448` automatically
///   get `https://` prepended.
/// - Explicit `http://` is preserved ONLY when typed explicitly (e.g. local
///   throwaway servers `http://127.0.0.1:18008`); bare domains NEVER silently
///   fall back to `http://`.
/// - Trailing slashes are stripped.
class ServerUrlParseResult {
  const ServerUrlParseResult._({
    this.normalizedUrl,
    this.host,
    this.explicitHttp = false,
    this.errorCode,
  });

  const ServerUrlParseResult.ok({
    required String normalizedUrl,
    required String host,
    required bool explicitHttp,
  }) : this._(
          normalizedUrl: normalizedUrl,
          host: host,
          explicitHttp: explicitHttp,
        );

  const ServerUrlParseResult.error(String errorCode)
      : this._(errorCode: errorCode);

  final String? normalizedUrl;
  final String? host;
  final bool explicitHttp;
  final String? errorCode;

  bool get isValid => normalizedUrl != null && errorCode == null;
}

class ServerUrlUtils {
  ServerUrlUtils._();

  static final RegExp _schemePrefixRe = RegExp(r'^([A-Za-z][A-Za-z0-9+.-]*):\/\/');

  /// Normalizes user homeserver input for login/registration.
  ///
  /// Examples:
  /// - `'example.org'` -> `'https://example.org'` (`explicitHttp: false`)
  /// - `'HTTPS://Example.org/'` -> `'https://example.org'` (`explicitHttp: false`)
  /// - `'http://127.0.0.1:18008/'` -> `'http://127.0.0.1:18008'` (`explicitHttp: true`)
  /// - `'ftp://example.org'` -> error `'unsupported_scheme'`
  static ServerUrlParseResult normalizeHomeserverInput(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return const ServerUrlParseResult.error('empty');
    }
    if (trimmed.contains(RegExp(r'\s'))) {
      return const ServerUrlParseResult.error('invalid_url');
    }

    String candidate = trimmed;
    var explicitHttp = false;

    final schemeMatch = _schemePrefixRe.firstMatch(trimmed);
    if (schemeMatch != null) {
      final scheme = schemeMatch.group(1)!.toLowerCase();
      if (scheme == 'http') {
        explicitHttp = true;
        candidate = 'http://${trimmed.substring(schemeMatch.end)}';
      } else if (scheme == 'https') {
        candidate = 'https://${trimmed.substring(schemeMatch.end)}';
      } else {
        return const ServerUrlParseResult.error('unsupported_scheme');
      }
    } else if (trimmed.contains('://') ||
        RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:[^0-9]').hasMatch(trimmed)) {
      return const ServerUrlParseResult.error('unsupported_scheme');
    } else {
      candidate = 'https://$trimmed';
    }

    final uri = Uri.tryParse(candidate);
    if (uri == null || !uri.hasAuthority || uri.host.trim().isEmpty) {
      return const ServerUrlParseResult.error('invalid_url');
    }
    if (uri.userInfo.isNotEmpty) {
      return const ServerUrlParseResult.error('invalid_url');
    }
    final host = uri.host.toLowerCase();
    // Require either a dotted domain, localhost, or an IP literal.
    final isLocalOrIp = host == 'localhost' ||
        RegExp(r'^\d{1,3}(?:\.\d{1,3}){3}$').hasMatch(host) ||
        host.contains(':');
    if (!isLocalOrIp && !host.contains('.')) {
      return const ServerUrlParseResult.error('invalid_url');
    }
    if (host.startsWith('.') || host.endsWith('.') || host.contains('..')) {
      return const ServerUrlParseResult.error('invalid_url');
    }

    final normalizedPath = uri.path == '/' ? '' : uri.path.replaceAll(RegExp(r'/+$'), '');
    final rebuilt = Uri(
      scheme: uri.scheme.toLowerCase(),
      host: host,
      port: uri.hasPort ? uri.port : null,
      path: normalizedPath,
    ).toString();

    return ServerUrlParseResult.ok(
      normalizedUrl: rebuilt,
      host: host,
      explicitHttp: explicitHttp,
    );
  }

  /// Validates that a server URL returned by `.well-known` discovery does not
  /// silently downgrade an HTTPS input to plain HTTP.
  static bool isAllowedResolvedUrl({
    required String resolvedUrl,
    required bool allowHttp,
  }) {
    final uri = Uri.tryParse(resolvedUrl.trim());
    if (uri == null || uri.host.isEmpty) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https') return true;
    if (scheme == 'http' && allowHttp) return true;
    return false;
  }

  /// Extracts a clean display host from a persisted homeserver URL.
  static String displayHost(String homeserverUrl) {
    final parsed = normalizeHomeserverInput(homeserverUrl);
    if (parsed.isValid && parsed.host != null) {
      return parsed.host!;
    }
    return homeserverUrl.trim();
  }
}

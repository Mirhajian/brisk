import 'dart:async';
import 'dart:collection' show LinkedHashMap;
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/link_launcher.dart';

/// Parsed metadata for an opt-in client link preview.
///
/// Kept strictly in memory (never written to disk) so encrypted-room URLs and
/// fetched page metadata are never persisted across sessions.
@immutable
class LinkPreviewData {
  const LinkPreviewData({
    required this.url,
    required this.domain,
    required this.title,
    this.description,
    this.siteName,
    this.imageUrl,
  });

  /// Canonical URL for the previewed page (safe `http`/`https`).
  final String url;

  /// Normalized display host (e.g. `matrix.org`).
  final String domain;

  /// Best available title (`og:title` → `twitter:title` → `<title>` → domain).
  final String title;

  /// Optional short description (`og:description` → `twitter:description` →
  /// `<meta name="description">`).
  final String? description;

  /// Optional site name (`og:site_name`).
  final String? siteName;

  /// Optional SSRF-validated `http`/`https` preview image URL.
  final String? imageUrl;

  @override
  bool operator ==(Object other) =>
      other is LinkPreviewData &&
      other.url == url &&
      other.domain == domain &&
      other.title == title &&
      other.description == description &&
      other.siteName == siteName &&
      other.imageUrl == imageUrl;

  @override
  int get hashCode =>
      Object.hash(url, domain, title, description, siteName, imageUrl);
}

/// Raw bounded HTTP response consumed by [LinkPreviewService].
@immutable
class LinkPreviewHttpResponse {
  const LinkPreviewHttpResponse({
    required this.statusCode,
    required this.bodyBytes,
    this.contentType,
    this.locationHeader,
  });

  final int statusCode;
  final Uint8List bodyBytes;
  final String? contentType;
  final String? locationHeader;

  bool get isRedirect =>
      statusCode == 301 ||
      statusCode == 302 ||
      statusCode == 303 ||
      statusCode == 307 ||
      statusCode == 308;
}

/// Injectable single-hop HTTP fetcher (no automatic redirect following).
typedef LinkPreviewFetcher = Future<LinkPreviewHttpResponse> Function(
  Uri uri, {
  required int maxBytes,
  required Duration timeout,
  required Map<String, String> headers,
});

/// Injectable DNS resolver used to validate resolved IP addresses against SSRF.
typedef LinkPreviewDnsResolver = Future<List<InternetAddress>> Function(
  String host,
);

/// Per-account opt-in preferences for client-side link previews.
///
/// Both flags default to `false` (strictly opt-in).
@immutable
class LinkPreviewPreferences {
  const LinkPreviewPreferences({
    this.enabled = false,
    this.allowInEncryptedRooms = false,
  });

  static const LinkPreviewPreferences defaults = LinkPreviewPreferences();

  /// General opt-in toggle (`link_previews_enabled`). Defaults to `false`.
  final bool enabled;

  /// Separate explicit acknowledgement required before fetching any link
  /// preview inside an E2EE room (`link_previews_encrypted_acknowledged`).
  final bool allowInEncryptedRooms;

  /// Whether previews may be fetched for a room with [isEncrypted].
  bool canFetch({required bool isEncrypted}) {
    if (!enabled) return false;
    if (isEncrypted && !allowInEncryptedRooms) return false;
    return true;
  }

  LinkPreviewPreferences copyWith({
    bool? enabled,
    bool? allowInEncryptedRooms,
  }) =>
      LinkPreviewPreferences(
        enabled: enabled ?? this.enabled,
        allowInEncryptedRooms:
            allowInEncryptedRooms ?? this.allowInEncryptedRooms,
      );

  @override
  bool operator ==(Object other) =>
      other is LinkPreviewPreferences &&
      other.enabled == enabled &&
      other.allowInEncryptedRooms == allowInEncryptedRooms;

  @override
  int get hashCode => Object.hash(enabled, allowInEncryptedRooms);
}

/// Pure SSRF & scheme validation for client-side link preview URLs.
///
/// Strictly permits only public `http://` and `https://` URLs with no embedded
/// userinfo, rejecting `localhost`, `.local`, `.internal`, and all private,
/// loopback, link-local, CGNAT, unspecified, multicast, and reserved IPv4/IPv6
/// ranges.
bool isSafePublicPreviewUri(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http') return false;
  if (!uri.hasAuthority || uri.host.isEmpty) return false;
  if (uri.userInfo.isNotEmpty) return false;

  final host = _normalizeHost(uri.host);
  if (host.isEmpty) return false;

  if (_isBlockedHostname(host)) return false;

  final parsedIp = _tryParseIpLiteral(host);
  if (parsedIp != null) {
    return !_isPrivateOrReservedAddress(parsedIp);
  }

  // Reject single-label hostnames (e.g. `intranet`, integer IPv4 `2130706433`)
  // and malformed dotted labels (`example..com`, `.example.com`, `example.`).
  if (!host.contains('.')) return false;
  if (host.startsWith('.') || host.endsWith('.')) return false;
  final labels = host.split('.');
  if (labels.any((l) => l.isEmpty)) return false;

  // Reject non-decimal dotted IPv4 obfuscations such as `0177.0.0.1` or
  // `0x7f.0.0.1` where every label looks numeric.
  if (_looksLikeObfuscatedNumericIpv4(labels)) return false;

  return true;
}

/// Pure SSRF validator checking both [host] and all DNS-resolved [addresses].
///
/// Returns `true` when [host] or ANY address in [addresses] is private,
/// loopback, link-local, CGNAT, unspecified, multicast, or reserved.
bool isPrivateOrReservedHost(String host, List<InternetAddress> addresses) {
  final normalized = _normalizeHost(host);
  if (normalized.isEmpty) return true;
  if (_isBlockedHostname(normalized)) return true;

  final literal = _tryParseIpLiteral(normalized);
  if (literal != null) {
    if (_isPrivateOrReservedAddress(literal)) return true;
  } else {
    if (!normalized.contains('.')) return true;
    final labels = normalized.split('.');
    if (labels.any((l) => l.isEmpty)) return true;
    if (_looksLikeObfuscatedNumericIpv4(labels)) return true;
  }

  for (final address in addresses) {
    if (_isPrivateOrReservedAddress(address)) return true;
  }
  return false;
}

String _normalizeHost(String raw) {
  var h = raw.trim().toLowerCase();
  if (h.startsWith('[') && h.endsWith(']') && h.length >= 2) {
    h = h.substring(1, h.length - 1);
  }
  final zoneIdx = h.indexOf('%');
  if (zoneIdx >= 0) {
    h = h.substring(0, zoneIdx);
  }
  return h;
}

bool _isBlockedHostname(String host) {
  if (host == 'localhost' ||
      host == 'localhost.' ||
      host == 'ip6-localhost' ||
      host == 'ip6-loopback' ||
      host == 'broadcasthost') {
    return true;
  }
  if (host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal') ||
      host.endsWith('.lan') ||
      host.endsWith('.home.arpa')) {
    return true;
  }
  return false;
}

InternetAddress? _tryParseIpLiteral(String host) {
  // Strip IPv6 zone if still present.
  final direct = InternetAddress.tryParse(host);
  if (direct != null) return direct;
  return null;
}

bool _looksLikeObfuscatedNumericIpv4(List<String> labels) {
  if (labels.length > 4) return false;
  final numericLabel = RegExp(r'^(?:0x[0-9a-f]+|[0-9]+)$', caseSensitive: false);
  return labels.every((label) => numericLabel.hasMatch(label));
}

bool _isPrivateOrReservedAddress(InternetAddress address) {
  final raw = address.rawAddress;
  if (address.type == InternetAddressType.IPv4 && raw.length == 4) {
    return _isPrivateOrReservedIpv4Bytes(raw[0], raw[1], raw[2], raw[3]);
  }
  if (address.type == InternetAddressType.IPv6 && raw.length == 16) {
    // Check IPv4-mapped IPv6 `::ffff:a.b.c.d` and IPv4-compatible `::a.b.c.d`.
    var first10Zero = true;
    for (var i = 0; i < 10; i++) {
      if (raw[i] != 0) {
        first10Zero = false;
        break;
      }
    }
    if (first10Zero && raw[10] == 0xFF && raw[11] == 0xFF) {
      return _isPrivateOrReservedIpv4Bytes(raw[12], raw[13], raw[14], raw[15]);
    }

    // Unspecified `::` and loopback `::1`.
    var first15Zero = true;
    for (var i = 0; i < 15; i++) {
      if (raw[i] != 0) {
        first15Zero = false;
        break;
      }
    }
    if (first15Zero && (raw[15] == 0 || raw[15] == 1)) {
      return true;
    }

    // IPv4-compatible `::a.b.c.d` (deprecated).
    if (first10Zero && raw[10] == 0 && raw[11] == 0) {
      return _isPrivateOrReservedIpv4Bytes(raw[12], raw[13], raw[14], raw[15]);
    }

    final b0 = raw[0];
    final b1 = raw[1];

    // Unique local addresses `fc00::/7` (`fc00`..`fdff`).
    if ((b0 & 0xFE) == 0xFC) return true;

    // Link-local `fe80::/10` (`fe80`..`febf`).
    if (b0 == 0xFE && (b1 & 0xC0) == 0x80) return true;

    // Deprecated site-local `fec0::/10`.
    if (b0 == 0xFE && (b1 & 0xC0) == 0xC0) return true;

    // Multicast `ff00::/8`.
    if (b0 == 0xFF) return true;

    // Documentation `2001:db8::/32`.
    if (b0 == 0x20 && b1 == 0x01 && raw[2] == 0x0D && raw[3] == 0xB8) {
      return true;
    }

    return false;
  }
  return true;
}

bool _isPrivateOrReservedIpv4Bytes(int a, int b, int c, int d) {
  // 0.0.0.0/8 ("this network")
  if (a == 0) return true;
  // 10.0.0.0/8 (RFC1918)
  if (a == 10) return true;
  // 100.64.0.0/10 (CGNAT RFC6598)
  if (a == 100 && b >= 64 && b <= 127) return true;
  // 127.0.0.0/8 (Loopback)
  if (a == 127) return true;
  // 169.254.0.0/16 (Link-local / cloud metadata)
  if (a == 169 && b == 254) return true;
  // 172.16.0.0/12 (RFC1918)
  if (a == 172 && b >= 16 && b <= 31) return true;
  // 192.0.0.0/24 (IETF protocol assignments)
  if (a == 192 && b == 0 && c == 0) return true;
  // 192.0.2.0/24 (TEST-NET-1)
  if (a == 192 && b == 0 && c == 2) return true;
  // 192.168.0.0/16 (RFC1918)
  if (a == 192 && b == 168) return true;
  // 198.18.0.0/15 (Benchmarking)
  if (a == 198 && (b == 18 || b == 19)) return true;
  // 198.51.100.0/24 (TEST-NET-2)
  if (a == 198 && b == 51 && c == 100) return true;
  // 203.0.113.0/24 (TEST-NET-3)
  if (a == 203 && b == 0 && c == 113) return true;
  // 224.0.0.0/4 (Multicast) & 240.0.0.0/4 (Reserved / Broadcast 255.255.255.255)
  if (a >= 224) return true;
  return false;
}

/// Opt-in, SSRF-safe, memory-only client link preview service.
///
/// Security & privacy invariants:
/// - **OFF by default:** both `link_previews_enabled` and
///   `link_previews_encrypted_acknowledged` default to `false`.
/// - **Encrypted room gate:** encrypted rooms NEVER fetch previews unless BOTH
///   `enabled` AND `allowInEncryptedRooms` are `true`.
/// - **SSRF protection:** validates scheme, hostname, literal IP, and DNS
///   resolution on the initial URL and EVERY redirect hop (up to [maxRedirects]).
/// - **Bounded fetch:** caps response bytes at [maxBodyBytes] (256 KB), times
///   out after [requestTimeout] (5s), strips cookies/auth headers, and sends a
///   minimal `User-Agent`.
/// - **Memory-only LRU cache:** never persists fetched preview data to disk.
class LinkPreviewService extends ChangeNotifier {
  LinkPreviewService({
    Future<SharedPreferences> Function()? prefsProvider,
    LinkPreviewFetcher? fetcher,
    LinkPreviewDnsResolver? dnsResolver,
    int maxCacheEntries = 64,
  })  : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance,
        _fetcher = fetcher ?? _defaultHttpFetcher,
        _dnsResolver = dnsResolver ?? _defaultDnsResolver,
        _maxCacheEntries = maxCacheEntries;

  /// Hard byte cap per fetched HTML page (256 KB).
  static const int maxBodyBytes = 256 * 1024;

  /// Per-hop network timeout.
  static const Duration requestTimeout = Duration(seconds: 5);

  /// Maximum redirect hops followed (SSRF-checked on every hop).
  static const int maxRedirects = 3;

  /// Minimal non-fingerprinting User-Agent header.
  static const String defaultUserAgent = 'BriskLinkPreview/1.0';

  static const String enabledKeySuffix = 'link_previews_enabled';
  static const String encryptedAcknowledgedKeySuffix =
      'link_previews_encrypted_acknowledged';

  static String _encodedAccount(String accountUserId) =>
      Uri.encodeComponent(accountUserId.trim());

  /// Per-account preference key for the general link-preview opt-in toggle.
  static String enabledKeyFor(String accountUserId) =>
      'brisk.acct_prefs.v1.${_encodedAccount(accountUserId)}.$enabledKeySuffix';

  /// Per-account preference key for explicit acknowledgement of the
  /// encrypted-room privacy warning.
  static String encryptedAcknowledgedKeyFor(String accountUserId) =>
      'brisk.acct_prefs.v1.${_encodedAccount(accountUserId)}.$encryptedAcknowledgedKeySuffix';

  final Future<SharedPreferences> Function() _prefsProvider;
  final LinkPreviewFetcher _fetcher;
  final LinkPreviewDnsResolver _dnsResolver;
  final int _maxCacheEntries;

  final LinkedHashMap<String, LinkPreviewData> _cache =
      LinkedHashMap<String, LinkPreviewData>();
  final Map<String, Future<LinkPreviewData?>> _inFlight =
      <String, Future<LinkPreviewData?>>{};

  String _activeAccountId = '';
  LinkPreviewPreferences _preferences = LinkPreviewPreferences.defaults;

  String get activeAccountId => _activeAccountId;
  LinkPreviewPreferences get preferences => _preferences;
  bool get enabled => _preferences.enabled;
  bool get allowInEncryptedRooms => _preferences.allowInEncryptedRooms;

  /// Returns whether previews may be fetched for a room with [isEncrypted].
  bool canFetchForRoom({required bool isEncrypted}) =>
      _preferences.canFetch(isEncrypted: isEncrypted);

  /// Returns a cached preview if present in memory (never touches disk).
  LinkPreviewData? peekCache(String rawUrl) {
    final uri = BriskLinkLauncher.parseSafeUri(rawUrl);
    if (uri == null) return null;
    return _cache[uri.toString()];
  }

  /// Clears the in-memory LRU cache (e.g. on account switch or logout).
  void clearCache() {
    _cache.clear();
    _inFlight.clear();
    notifyListeners();
  }

  Future<SharedPreferences?> _getPrefs() async {
    try {
      return await _prefsProvider();
    } catch (_) {
      return null;
    }
  }

  /// Loads per-account opt-in preferences (both default to `false`) and clears
  /// the in-memory cache when switching accounts.
  Future<LinkPreviewPreferences> loadForAccount(String accountUserId) async {
    final trimmed = accountUserId.trim();
    if (_activeAccountId != trimmed) {
      _cache.clear();
      _inFlight.clear();
    }
    _activeAccountId = trimmed;
    if (trimmed.isEmpty) {
      _preferences = LinkPreviewPreferences.defaults;
      notifyListeners();
      return _preferences;
    }

    final prefs = await _getPrefs();
    if (prefs == null) {
      _preferences = LinkPreviewPreferences.defaults;
      notifyListeners();
      return _preferences;
    }

    final isEnabled = prefs.getBool(enabledKeyFor(trimmed)) ?? false;
    final encryptedAck =
        prefs.getBool(encryptedAcknowledgedKeyFor(trimmed)) ?? false;
    _preferences = LinkPreviewPreferences(
      enabled: isEnabled,
      allowInEncryptedRooms: encryptedAck,
    );
    notifyListeners();
    return _preferences;
  }

  /// Updates the general opt-in toggle for [accountUserId] (or active account).
  Future<void> setEnabled(bool value, {String? accountUserId}) async {
    final target = (accountUserId ?? _activeAccountId).trim();
    if (target.isEmpty) {
      _preferences = _preferences.copyWith(enabled: value);
      if (!value) _cache.clear();
      notifyListeners();
      return;
    }

    final prefs = await _getPrefs();
    if (prefs != null) {
      await prefs.setBool(enabledKeyFor(target), value);
    }
    if (target == _activeAccountId || _activeAccountId.isEmpty) {
      _activeAccountId = target;
      _preferences = _preferences.copyWith(enabled: value);
      if (!value) _cache.clear();
      notifyListeners();
    }
  }

  /// Updates the explicit encrypted-room acknowledgement for [accountUserId].
  Future<void> setAllowInEncryptedRooms(
    bool value, {
    String? accountUserId,
  }) async {
    final target = (accountUserId ?? _activeAccountId).trim();
    if (target.isEmpty) {
      _preferences = _preferences.copyWith(allowInEncryptedRooms: value);
      if (!value) _cache.clear();
      notifyListeners();
      return;
    }

    final prefs = await _getPrefs();
    if (prefs != null) {
      await prefs.setBool(encryptedAcknowledgedKeyFor(target), value);
    }
    if (target == _activeAccountId || _activeAccountId.isEmpty) {
      _activeAccountId = target;
      _preferences = _preferences.copyWith(allowInEncryptedRooms: value);
      if (!value) _cache.clear();
      notifyListeners();
    }
  }

  /// Removes persisted link-preview keys for [accountUserId].
  Future<void> removeAccount(String accountUserId) async {
    final trimmed = accountUserId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _getPrefs();
    if (prefs != null) {
      await prefs.remove(enabledKeyFor(trimmed));
      await prefs.remove(encryptedAcknowledgedKeyFor(trimmed));
    }
    if (trimmed == _activeAccountId) {
      _preferences = LinkPreviewPreferences.defaults;
      _cache.clear();
      _inFlight.clear();
      notifyListeners();
    }
  }

  /// Fetches and parses OpenGraph / HTML metadata for [rawUrl].
  ///
  /// Returns `null` immediately without issuing any network or DNS request if:
  /// - Link previews are disabled (`enabled == false`), OR
  /// - [isEncryptedRoom] is `true` and `allowInEncryptedRooms == false`, OR
  /// - [rawUrl] fails scheme or SSRF validation.
  Future<LinkPreviewData?> fetchPreview(
    String rawUrl, {
    required bool isEncryptedRoom,
  }) async {
    if (!canFetchForRoom(isEncrypted: isEncryptedRoom)) {
      return null;
    }

    final initialUri = BriskLinkLauncher.parseSafeUri(rawUrl);
    if (initialUri == null || !isSafePublicPreviewUri(initialUri)) {
      return null;
    }

    final cacheKey = initialUri.toString();
    final cached = _cache.remove(cacheKey);
    if (cached != null) {
      _cache[cacheKey] = cached;
      return cached;
    }

    final existing = _inFlight[cacheKey];
    if (existing != null) return existing;

    final future = _fetchWithRedirects(initialUri, cacheKey: cacheKey);
    _inFlight[cacheKey] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(cacheKey);
    }
  }

  Future<LinkPreviewData?> _fetchWithRedirects(
    Uri initialUri, {
    required String cacheKey,
  }) async {
    var currentUri = initialUri;
    for (var hop = 0; hop <= maxRedirects; hop++) {
      if (!isSafePublicPreviewUri(currentUri)) {
        return null;
      }

      final resolved = await _resolveAndCheckHost(currentUri.host);
      if (!resolved) {
        return null;
      }

      LinkPreviewHttpResponse response;
      try {
        response = await _fetcher(
          currentUri,
          maxBytes: maxBodyBytes,
          timeout: requestTimeout,
          headers: const <String, String>{
            'User-Agent': defaultUserAgent,
            'Accept': 'text/html,application/xhtml+xml;q=0.9,*/*;q=0.1',
            'Accept-Language': 'en,fa;q=0.8',
          },
        );
      } catch (_) {
        return null;
      }

      if (response.isRedirect) {
        if (hop >= maxRedirects) return null;
        final location = response.locationHeader?.trim();
        if (location == null || location.isEmpty) return null;
        final nextUri = currentUri.resolve(location);
        if (!isSafePublicPreviewUri(nextUri)) return null;
        currentUri = nextUri;
        continue;
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }

      final contentType = (response.contentType ?? '').toLowerCase();
      if (contentType.isNotEmpty &&
          !contentType.contains('text/html') &&
          !contentType.contains('application/xhtml')) {
        return null;
      }

      final boundedBytes = response.bodyBytes.length > maxBodyBytes
          ? Uint8List.sublistView(response.bodyBytes, 0, maxBodyBytes)
          : response.bodyBytes;
      final htmlText = utf8.decode(boundedBytes, allowMalformed: true);
      final parsed = parseHtmlPreview(htmlText, pageUri: currentUri);
      if (parsed == null) return null;

      _putCache(cacheKey, parsed);
      return parsed;
    }
    return null;
  }

  Future<bool> _resolveAndCheckHost(String rawHost) async {
    final normalized = _normalizeHost(rawHost);
    if (normalized.isEmpty) return false;
    final literal = _tryParseIpLiteral(normalized);
    if (literal != null) {
      return !isPrivateOrReservedHost(normalized, <InternetAddress>[literal]);
    }

    List<InternetAddress> addresses;
    try {
      addresses = await _dnsResolver(normalized).timeout(requestTimeout);
    } catch (_) {
      return false;
    }
    if (addresses.isEmpty) return false;
    return !isPrivateOrReservedHost(normalized, addresses);
  }

  void _putCache(String key, LinkPreviewData value) {
    _cache.remove(key);
    while (_cache.length >= _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = value;
  }

  /// Safely parses OpenGraph and standard HTML metadata from [htmlText].
  ///
  /// Uses `package:html` so entity decoding and malformed tags are handled
  /// safely without regex HTML parsing.
  static LinkPreviewData? parseHtmlPreview(
    String htmlText, {
    required Uri pageUri,
  }) {
    if (!isSafePublicPreviewUri(pageUri)) return null;
    if (htmlText.trim().isEmpty) return null;

    final doc = html_parser.parse(htmlText);
    String? ogTitle;
    String? ogDescription;
    String? ogSiteName;
    String? ogImage;
    String? twitterTitle;
    String? twitterDescription;
    String? twitterImage;
    String? metaDescription;

    for (final meta in doc.querySelectorAll('meta')) {
      final content = _cleanText(meta.attributes['content']);
      if (content == null) continue;
      final property = (meta.attributes['property'] ?? '').trim().toLowerCase();
      final name = (meta.attributes['name'] ?? '').trim().toLowerCase();

      switch (property) {
        case 'og:title':
          ogTitle ??= content;
        case 'og:description':
          ogDescription ??= content;
        case 'og:site_name':
          ogSiteName ??= content;
        case 'og:image':
        case 'og:image:secure_url':
          ogImage ??= content;
      }

      switch (name) {
        case 'description':
          metaDescription ??= content;
        case 'twitter:title':
          twitterTitle ??= content;
        case 'twitter:description':
          twitterDescription ??= content;
        case 'twitter:image':
          twitterImage ??= content;
      }
    }

    final htmlTitle = _cleanText(doc.querySelector('title')?.text);
    final title = _truncate(
      ogTitle ?? twitterTitle ?? htmlTitle ?? '',
      180,
    );
    final description = _truncateNullable(
      ogDescription ?? twitterDescription ?? metaDescription,
      320,
    );
    final siteName = _truncateNullable(ogSiteName, 80);

    // Require at least a real title or description so blank/non-HTML responses
    // don't produce noisy empty cards.
    if (title.isEmpty && (description == null || description.isEmpty)) {
      return null;
    }

    final domain = _displayDomain(pageUri);
    final resolvedImage = _validateImageUrl(ogImage ?? twitterImage, pageUri);

    return LinkPreviewData(
      url: pageUri.toString(),
      domain: domain,
      title: title.isNotEmpty ? title : domain,
      description: description,
      siteName: siteName,
      imageUrl: resolvedImage,
    );
  }

  static String? _validateImageUrl(String? raw, Uri pageUri) {
    if (raw == null || raw.isEmpty) return null;
    final resolved = pageUri.resolve(raw);
    if (!isSafePublicPreviewUri(resolved)) return null;
    return resolved.toString();
  }

  static String _displayDomain(Uri uri) {
    final host = uri.host.toLowerCase();
    return host.startsWith('www.') ? host.substring(4) : host;
  }

  static String? _cleanText(String? raw) {
    if (raw == null) return null;
    final collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    return collapsed.isEmpty ? null : collapsed;
  }

  static String _truncate(String value, int maxLen) {
    if (value.length <= maxLen) return value;
    return '${value.substring(0, maxLen - 1).trimRight()}…';
  }

  static String? _truncateNullable(String? value, int maxLen) {
    if (value == null || value.isEmpty) return null;
    return _truncate(value, maxLen);
  }

  static Future<List<InternetAddress>> _defaultDnsResolver(String host) {
    return InternetAddress.lookup(host);
  }

  static Future<LinkPreviewHttpResponse> _defaultHttpFetcher(
    Uri uri, {
    required int maxBytes,
    required Duration timeout,
    required Map<String, String> headers,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      request.followRedirects = false;
      request.maxRedirects = 0;
      request.persistentConnection = false;
      request.cookies.clear();
      // Remove any default auth/cookie headers and set minimal safe headers.
      request.headers.removeAll(HttpHeaders.authorizationHeader);
      request.headers.removeAll(HttpHeaders.cookieHeader);
      headers.forEach((key, value) {
        request.headers.set(key, value);
      });

      final response = await request.close().timeout(timeout);
      final location = response.headers.value(HttpHeaders.locationHeader);
      final contentType = response.headers.contentType?.mimeType;

      if (response.statusCode >= 300 && response.statusCode < 400) {
        unawaited(response.drain<void>().catchError((_) {}));
        return LinkPreviewHttpResponse(
          statusCode: response.statusCode,
          bodyBytes: Uint8List(0),
          contentType: contentType,
          locationHeader: location,
        );
      }

      final builder = BytesBuilder(copy: false);
      final completer = Completer<Uint8List>();
      late final StreamSubscription<List<int>> sub;
      sub = response.listen(
        (chunk) {
          final remaining = maxBytes - builder.length;
          if (remaining <= 0) {
            unawaited(sub.cancel());
            if (!completer.isCompleted) {
              completer.complete(builder.takeBytes());
            }
            return;
          }
          if (chunk.length <= remaining) {
            builder.add(chunk);
          } else {
            builder.add(chunk.sublist(0, remaining));
            unawaited(sub.cancel());
            if (!completer.isCompleted) {
              completer.complete(builder.takeBytes());
            }
          }
        },
        onDone: () {
          if (!completer.isCompleted) {
            completer.complete(builder.takeBytes());
          }
        },
        onError: (Object err, StackTrace st) {
          if (!completer.isCompleted) {
            completer.completeError(err, st);
          }
        },
        cancelOnError: true,
      );

      final bytes = await completer.future.timeout(timeout);
      return LinkPreviewHttpResponse(
        statusCode: response.statusCode,
        bodyBytes: bytes,
        contentType: contentType,
        locationHeader: location,
      );
    } finally {
      client.close(force: true);
    }
  }
}

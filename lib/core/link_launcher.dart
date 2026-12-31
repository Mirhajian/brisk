import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// A safe, clickable URL span detected inside message text.
@immutable
class BriskLinkMatch {
  const BriskLinkMatch({
    required this.start,
    required this.end,
    required this.rawText,
    required this.uri,
  });

  final int start;
  final int end;
  final String rawText;
  final Uri uri;

  String get normalizedUrl => uri.toString();
}

/// Safe external URL parsing, extraction, normalization, and launching.
///
/// Security: strictly allows only `http` and `https` schemes and rejects all
/// others (`javascript:`, `file:`, `data:`, `tel:`, `intent:`, `mailto:`, etc.)
/// so untrusted message links cannot invoke arbitrary handlers or local paths.
class BriskLinkLauncher {
  BriskLinkLauncher._();

  static const Set<String> allowedSchemes = {'http', 'https'};

  static const Set<String> _blockedPrefixSchemes = {
    'javascript',
    'vbscript',
    'data',
    'file',
    'intent',
    'blob',
    'about',
    'chrome',
    'view-source',
  };

  static const Set<String> _alwaysTrimTrailing = {
    '.',
    ',',
    ';',
    ':',
    '!',
    '?',
    '\'',
    '"',
    '»',
    '›',
    '،',
    '؛',
    '؟',
    '*',
  };

  static final RegExp _candidateUrlRegex = RegExp(
    r'(?:https?://|(?<![A-Za-z0-9._%+\-/@:])www\.)[^\s<>]+',
    caseSensitive: false,
  );

  static final RegExp _explicitSchemeRegex = RegExp(
    r'^[A-Za-z][A-Za-z0-9+.\-]*:',
  );

  static final RegExp _bareWwwRegex = RegExp(
    r'^www\.',
    caseSensitive: false,
  );

  static final RegExp _bidiMarkRegex = RegExp(r'[\u200E\u200F\u2066-\u2069]');

  static final RegExp _controlOrSpaceRegex = RegExp(r'[\s\x00-\x1F\x7F]');

  static final RegExp _precedingSchemeRegex = RegExp(
    r'([A-Za-z][A-Za-z0-9+.\-]*):$',
  );

  /// Injectable hook for unit/widget tests to capture launched URIs without
  /// spawning a real OS browser.
  @visibleForTesting
  static Future<bool> Function(Uri uri, LaunchMode mode)? urlLauncherOverride;

  /// Fast pre-check to avoid regex work on plain messages.
  static bool mightContainUrl(String text) {
    final lower = text.toLowerCase();
    return lower.contains('http://') ||
        lower.contains('https://') ||
        lower.contains('www.');
  }

  /// Strips trailing sentence punctuation while preserving balanced parentheses
  /// and brackets (e.g. `https://en.wikipedia.org/wiki/Matrix_(protocol)`).
  static String trimTrailingPunctuation(String raw) {
    var end = raw.length;
    while (end > 0) {
      final ch = raw[end - 1];
      if (_alwaysTrimTrailing.contains(ch)) {
        end--;
        continue;
      }
      if (ch == ')' && _isUnbalancedClose(raw, end, '(', ')')) {
        end--;
        continue;
      }
      if (ch == ']' && _isUnbalancedClose(raw, end, '[', ']')) {
        end--;
        continue;
      }
      if (ch == '}' && _isUnbalancedClose(raw, end, '{', '}')) {
        end--;
        continue;
      }
      break;
    }
    return raw.substring(0, end);
  }

  static bool _isUnbalancedClose(
    String raw,
    int end,
    String openChar,
    String closeChar,
  ) {
    var balance = 0;
    for (var i = 0; i < end; i++) {
      final c = raw[i];
      if (c == openChar) {
        balance++;
      } else if (c == closeChar) {
        balance--;
      }
    }
    return balance < 0;
  }

  /// Parses and normalizes [raw] into a safe `http`/`https` [Uri], or returns
  /// `null` if invalid or disallowed.
  static Uri? parseSafeUri(String raw) {
    var candidate = raw.replaceAll(_bidiMarkRegex, '').trim();
    if (candidate.isEmpty) return null;

    candidate = trimTrailingPunctuation(candidate);
    if (candidate.isEmpty) return null;

    if (_controlOrSpaceRegex.hasMatch(candidate)) return null;

    final hasScheme = _explicitSchemeRegex.hasMatch(candidate);
    final bool wasBareWww;
    if (hasScheme) {
      wasBareWww = false;
    } else if (_bareWwwRegex.hasMatch(candidate)) {
      wasBareWww = true;
      candidate = 'https://$candidate';
    } else {
      return null;
    }

    final uri = Uri.tryParse(candidate);
    if (uri == null) return null;
    if (!allowedSchemes.contains(uri.scheme)) return null;
    if (!uri.hasAuthority || uri.host.isEmpty) return null;

    if (wasBareWww) {
      final labels = uri.host.split('.');
      if (labels.length < 3 || labels.any((l) => l.isEmpty)) {
        return null;
      }
    }

    // Reject explicit http(s) URLs with empty dotted labels like `https://example..com`
    // or bare `https://.`.
    if (uri.host.startsWith('.') || uri.host.endsWith('.')) return null;

    return uri;
  }

  /// Returns all safe clickable URL spans in [text], in order.
  static List<BriskLinkMatch> findLinkMatches(String text) {
    if (!mightContainUrl(text)) return const <BriskLinkMatch>[];
    final out = <BriskLinkMatch>[];
    for (final m in _candidateUrlRegex.allMatches(text)) {
      final fullRaw = m.group(0);
      if (fullRaw == null || fullRaw.isEmpty) continue;

      // Guard against tricks like `javascript:https://evil.example`.
      if (m.start > 0) {
        final prefixStart = m.start > 24 ? m.start - 24 : 0;
        final prefix = text.substring(prefixStart, m.start);
        final schemeMatch = _precedingSchemeRegex.firstMatch(prefix);
        if (schemeMatch != null) {
          final prevScheme = schemeMatch.group(1)!.toLowerCase();
          if (_blockedPrefixSchemes.contains(prevScheme)) continue;
        }
      }

      final trimmed = trimTrailingPunctuation(fullRaw);
      if (trimmed.isEmpty) continue;

      final uri = parseSafeUri(trimmed);
      if (uri == null) continue;

      out.add(
        BriskLinkMatch(
          start: m.start,
          end: m.start + trimmed.length,
          rawText: trimmed,
          uri: uri,
        ),
      );
    }
    return out;
  }

  /// Extracts unique normalized safe URLs from [text] (up to [maxCount]).
  static List<String> extractUrls(String text, {int maxCount = 2}) {
    final matches = findLinkMatches(text);
    if (matches.isEmpty) return const <String>[];
    final seen = <String>{};
    final out = <String>[];
    for (final match in matches) {
      final url = match.normalizedUrl;
      if (seen.add(url)) {
        out.add(url);
        if (out.length >= maxCount) break;
      }
    }
    return out;
  }

  /// Safely launches [raw] in the external browser via `url_launcher`.
  ///
  /// Returns `true` if the launcher accepted the URI, or `false` if rejected
  /// for safety or if launching failed.
  static Future<bool> openExternal(String raw) async {
    final uri = parseSafeUri(raw);
    if (uri == null) return false;
    try {
      final override = urlLauncherOverride;
      if (override != null) {
        return await override(uri, LaunchMode.externalApplication);
      }
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}

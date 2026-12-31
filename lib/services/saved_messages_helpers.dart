import '../core/link_launcher.dart';
import 'models.dart';

/// Maximum characters allowed in a single normalized Saved Messages tag.
const int maxSavedTagChars = 48;

/// Maximum tags attached to a single saved message.
const int maxSavedTagsPerMessage = 20;

// Matches Latin, digits, underscores, Persian/Arabic letters, ZWNJ, and hyphens
// preceded by start-of-string or whitespace (so URL fragments & words like `foo#bar`
// are ignored).
final RegExp _hashtagRegex = RegExp(
  r'(?:^|\s)#([\p{L}\p{N}_\-\u200c]+)',
  unicode: true,
);

/// Normalizes a single tag: trims whitespace, strips leading `#`, lowercases,
/// and caps length to [maxSavedTagChars].
String normalizeSavedTag(String raw) {
  var cleaned = raw.trim();
  while (cleaned.startsWith('#')) {
    cleaned = cleaned.substring(1).trimLeft();
  }
  if (cleaned.isEmpty) return '';
  final lowered = cleaned.toLowerCase();
  final runes = lowered.runes;
  final capped = runes.length > maxSavedTagChars
      ? String.fromCharCodes(runes.take(maxSavedTagChars))
      : lowered;
  return capped.trim();
}

/// Normalizes, deduplicates, and caps a list of tags while preserving order.
List<String> normalizeSavedTags(Iterable<String> rawTags) {
  final out = <String>[];
  final seen = <String>{};
  for (final raw in rawTags) {
    if (out.length >= maxSavedTagsPerMessage) break;
    final tag = normalizeSavedTag(raw);
    if (tag.isNotEmpty && seen.add(tag)) {
      out.add(tag);
    }
  }
  return out;
}

/// Extracts normalized inline `#hashtags` (Latin + Persian) from [text],
/// ignoring URL `#fragments`.
List<String> extractSavedHashtags(String text) {
  if (text.isEmpty || !text.contains('#')) return const [];
  final linkMatches = BriskLinkLauncher.findLinkMatches(text);
  final String withoutUrls;
  if (linkMatches.isEmpty) {
    withoutUrls = text;
  } else {
    final buf = StringBuffer();
    var cursor = 0;
    for (final m in linkMatches) {
      if (m.start > cursor) {
        buf.write(text.substring(cursor, m.start));
      }
      buf.write(' ');
      cursor = m.end;
    }
    if (cursor < text.length) {
      buf.write(text.substring(cursor));
    }
    withoutUrls = buf.toString();
  }
  final tags = <String>[];
  final seen = <String>{};
  for (final match in _hashtagRegex.allMatches(withoutUrls)) {
    final candidate = match.group(1);
    if (candidate == null) continue;
    final normalized = normalizeSavedTag(candidate);
    if (normalized.isNotEmpty && seen.add(normalized)) {
      tags.add(normalized);
      if (tags.length >= maxSavedTagsPerMessage) break;
    }
  }
  return tags;
}

/// Extracts unique safe `http://` or `https://` URLs from [text] using
/// [BriskLinkLauncher.findLinkMatches] (preserving balanced parentheses and
/// stripping trailing sentence punctuation).
List<String> extractSavedUrls(String text) {
  if (text.isEmpty || !BriskLinkLauncher.mightContainUrl(text)) {
    return const [];
  }
  final urls = <String>[];
  final seen = <String>{};
  for (final match in BriskLinkLauncher.findLinkMatches(text)) {
    final cleaned = match.normalizedUrl;
    if (cleaned.isNotEmpty && seen.add(cleaned)) {
      urls.add(cleaned);
    }
  }
  return urls;
}

/// Whether [msg] belongs in the Saved Messages **Media** tab (images/videos/stickers).
bool isSavedMediaMessage(ChatMessage msg) =>
    msg.mediaKind == 'image' ||
    msg.mediaKind == 'video' ||
    msg.mediaKind == 'sticker';

/// Whether [msg] belongs in the Saved Messages **Files** tab (documents/audio).
bool isSavedFileMessage(ChatMessage msg) =>
    msg.mediaKind == 'file' || msg.mediaKind == 'audio';

/// Returns effective tags for [message].
///
/// If [overrides] contains an entry for [message.id] (including an **empty**
/// list tombstone created when the user explicitly removed all tags), the
/// encrypted override wins strictly so inline `#hashtags` are never resurrected.
List<String> effectiveTagsForSavedMessage(
  ChatMessage message,
  Map<String, List<String>> overrides,
) {
  final override = overrides[message.id];
  if (override != null) {
    return override;
  }
  return extractSavedHashtags(message.body);
}

/// Aggregates normalized tag -> count across [messages] using [overrides].
Map<String, int> computeSavedTagCounts(
  Iterable<ChatMessage> messages,
  Map<String, List<String>> overrides,
) {
  final counts = <String, int>{};
  for (final msg in messages) {
    final tags = effectiveTagsForSavedMessage(msg, overrides);
    for (final tag in tags) {
      counts[tag] = (counts[tag] ?? 0) + 1;
    }
  }
  final sortedEntries = counts.entries.toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      if (byCount != 0) return byCount;
      return a.key.compareTo(b.key);
    });
  return Map<String, int>.fromEntries(sortedEntries);
}

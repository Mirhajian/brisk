import 'dart:collection' show LinkedHashMap;

import 'package:flutter/widgets.dart';

/// Determines the primary text direction for a message using the first strong
/// directional character (Unicode Bidi heuristic).
///
/// Works well for Persian/Arabic, English, and mixed-direction messages.
class BidiDetector {
  BidiDetector._();

  static const int _maxCacheEntries = 512;
  static const int _maxCacheLength = 500;

  // Bounded LRU cache mapping text -> (0 = neutral/fallback, 1 = ltr, 2 = rtl).
  static final LinkedHashMap<String, int> _cache = LinkedHashMap<String, int>();

  static final RegExp _codeBlockPattern = RegExp(r'```[\s\S]*?```');
  static final RegExp _inlineCodePattern = RegExp(r'`[^`\n]+`');
  static final RegExp _urlPattern = RegExp(r'https?://\S+');
  static final RegExp _matrixIdPattern = RegExp(r'[@#!][^\s:]+:[^\s]+');

  // Matches Hebrew, Arabic, Persian, Syriac, Thaana, Arabic Presentation Forms.
  // All ranges lie strictly inside the BMP (<= 0xFFFF).
  static bool _isRtlStrong(int codeUnit) =>
      (codeUnit >= 0x0590 && codeUnit <= 0x08FF) ||
      (codeUnit >= 0xFB1D && codeUnit <= 0xFDFF) ||
      (codeUnit >= 0xFE70 && codeUnit <= 0xFEFF);

  // Matches Basic Latin, Latin Extended, Greek, Cyrillic.
  // All ranges lie strictly inside the BMP (<= 0xFFFF).
  static bool _isLtrStrong(int codeUnit) =>
      (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
      (codeUnit >= 0x61 && codeUnit <= 0x7A) ||
      (codeUnit >= 0x00C0 && codeUnit <= 0x02AF) ||
      (codeUnit >= 0x0370 && codeUnit <= 0x052F);

  /// Returns [TextDirection.rtl] if the first strong directional character
  /// outside fenced code blocks, inline code spans, URLs, and Matrix IDs is
  /// RTL; otherwise LTR.
  static TextDirection detect(
    String text, {
    TextDirection fallback = TextDirection.ltr,
  }) {
    if (text.isEmpty) return fallback;

    final canCache = text.length <= _maxCacheLength;
    if (canCache) {
      final cached = _cache.remove(text);
      if (cached != null) {
        _cache[text] = cached;
        return switch (cached) {
          2 => TextDirection.rtl,
          1 => TextDirection.ltr,
          _ => fallback,
        };
      }
    }

    var cleaned = text;
    if (cleaned.contains('```')) {
      cleaned = cleaned.replaceAll(_codeBlockPattern, ' ');
    }
    if (cleaned.contains('`')) {
      cleaned = cleaned.replaceAll(_inlineCodePattern, ' ');
    }
    if (cleaned.contains('http://') || cleaned.contains('https://')) {
      cleaned = cleaned.replaceAll(_urlPattern, ' ');
    }
    if (cleaned.contains(':') &&
        (cleaned.contains('@') ||
            cleaned.contains('#') ||
            cleaned.contains('!'))) {
      cleaned = cleaned.replaceAll(_matrixIdPattern, ' ');
    }

    var code = 0;
    final len = cleaned.length;
    for (var i = 0; i < len; i++) {
      final c = cleaned.codeUnitAt(i);
      if (_isRtlStrong(c)) {
        code = 2;
        break;
      }
      if (_isLtrStrong(c)) {
        code = 1;
        break;
      }
    }

    if (canCache) {
      if (_cache.length >= _maxCacheEntries) {
        _cache.remove(_cache.keys.first);
      }
      _cache[text] = code;
    }

    return switch (code) {
      2 => TextDirection.rtl,
      1 => TextDirection.ltr,
      _ => fallback,
    };
  }

  /// True if the text contains at least one strong RTL character.
  static bool containsRtl(String text) {
    final len = text.length;
    for (var i = 0; i < len; i++) {
      if (_isRtlStrong(text.codeUnitAt(i))) return true;
    }
    return false;
  }
}

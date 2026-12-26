import 'package:flutter/widgets.dart';

/// Determines the primary text direction for a message using the first strong
/// directional character (Unicode Bidi heuristic).
///
/// Works well for Persian/Arabic, English, and mixed-direction messages.
class BidiDetector {
  BidiDetector._();

  // Matches Hebrew, Arabic, Persian, Syriac, Thaana, Arabic Presentation Forms
  static final RegExp _rtlStrong = RegExp(
    r'[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]',
  );

  // Matches Basic Latin, Latin Extended, Greek, Cyrillic
  static final RegExp _ltrStrong = RegExp(
    r'[A-Za-z\u00C0-\u02AF\u0370-\u052F]',
  );

  static final RegExp _codeBlockPattern = RegExp(r'```[\s\S]*?```');
  static final RegExp _urlPattern = RegExp(r'https?://\S+');
  static final RegExp _matrixIdPattern = RegExp(r'[@#!][^\s:]+:[^\s]+');

  /// Returns [TextDirection.rtl] if the first strong directional character
  /// outside fenced code blocks, URLs, and Matrix IDs is RTL; otherwise LTR.
  static TextDirection detect(String text, {TextDirection fallback = TextDirection.ltr}) {
    final cleaned = text
        .replaceAll(_codeBlockPattern, ' ')
        .replaceAll(_urlPattern, ' ')
        .replaceAll(_matrixIdPattern, ' ');

    for (final rune in cleaned.runes) {
      final ch = String.fromCharCode(rune);
      if (_rtlStrong.hasMatch(ch)) {
        return TextDirection.rtl;
      }
      if (_ltrStrong.hasMatch(ch)) {
        return TextDirection.ltr;
      }
    }
    return fallback;
  }

  /// True if the text contains at least one strong RTL character.
  static bool containsRtl(String text) => _rtlStrong.hasMatch(text);
}

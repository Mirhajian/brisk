import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'emoji_catalog.dart';

/// Platform policy, fast emoji detection, jumbo-emoji parsing, and sizing tokens.
///
/// - **Apple (macOS, iOS):** renders native system emoji (`useFluentEmoji == false`).
/// - **All other platforms (Android, Windows, Linux, Web):** renders bundled
///   Microsoft Fluent Emoji 3D assets (`useFluentEmoji == true`).
///
/// Standard Unicode strings are always transmitted over Matrix so other clients
/// remain 100% compatible.
class BriskEmoji {
  BriskEmoji._();

  /// Registered CBDT/CBLC color bitmap font family matching Fluent 3D assets.
  /// Used inside editable text fields (`TextField`) so UTF-16 indices, cursor,
  /// selection, backspace, copy/paste, and Persian/RTL BiDi stay 100% native.
  static const String fluentFontFamily = 'BriskFluentEmoji';

  /// Override hook strictly for unit/widget tests covering both code paths.
  @visibleForTesting
  static bool? debugForceFluentEmoji;

  static bool get useFluentEmoji {
    final override = debugForceFluentEmoji;
    if (override != null) return override;
    if (kIsWeb) return true;
    return !(Platform.isMacOS || Platform.isIOS);
  }

  /// Telegram-style jumbo sizes for messages containing ONLY 1–3 emoji.
  static double jumboSizeForCount(int count) => switch (count) {
        1 => 48.0,
        2 => 40.0,
        3 => 34.0,
        _ => 24.0,
      };

  /// StrutStyle that keeps mixed text+enlarged-emoji lines at a uniform height
  /// without line-height jumps on either Apple or non-Apple platforms.
  static StrutStyle inlineStrutStyle(TextStyle? style) {
    final fontSize = style?.fontSize ?? 14.5;
    final height = style?.height ?? 1.42;
    return StrutStyle(
      fontSize: fontSize,
      height: height,
      forceStrutHeight: true,
      leading: 0,
    );
  }

  /// Ultra-fast UTF-16 scan that avoids regex/allocations for plain-text messages.
  static bool containsPotentialEmoji(String text) {
    final len = text.length;
    for (var i = 0; i < len; i++) {
      final cu = text.codeUnitAt(i);
      // Fast reject common ASCII & Persian/Arabic blocks.
      if (cu < 0x00A9) {
        // Keycap base check: [0-9#*] followed by FE0F? + 20E3.
        if ((cu >= 0x0030 && cu <= 0x0039) || cu == 0x0023 || cu == 0x002A) {
          if (i + 1 < len) {
            final next = text.codeUnitAt(i + 1);
            if (next == 0x20E3) return true;
            if (next == 0xFE0F && i + 2 < len && text.codeUnitAt(i + 2) == 0x20E3) {
              return true;
            }
          }
        }
        continue;
      }
      if (cu >= 0x0600 && cu <= 0x06FF) continue;
      // High surrogates covering SMP emoji planes (0x1F000–0x1FAFF, flags, etc.).
      if (cu >= 0xD83C && cu <= 0xD83F) return true;
      // Zero-width joiner, variation selector-16, enclosing keycap.
      if (cu == 0x200D || cu == 0xFE0F || cu == 0x20E3) return true;
      // BMP symbol / dingbat / misc technical emoji ranges.
      if (cu >= 0x2190 && cu <= 0x2BFF) return true;
      if (cu == 0x00A9 ||
          cu == 0x00AE ||
          cu == 0x3030 ||
          cu == 0x303D ||
          cu == 0x3297 ||
          cu == 0x3299) {
        return true;
      }
    }
    return false;
  }

  static bool _isSkinTone(int r) => r >= 0x1F3FB && r <= 0x1F3FF;
  static bool _isRegionalIndicator(int r) => r >= 0x1F1E6 && r <= 0x1F1FF;
  static bool _isTagChar(int r) => r >= 0xE0020 && r <= 0xE007E;
  static bool _isKeycapBase(int r) =>
      (r >= 0x0030 && r <= 0x0039) || r == 0x0023 || r == 0x002A;

  static bool _isBmpEmojiBase(int r) {
    if (r == 0x00A9 ||
        r == 0x00AE ||
        r == 0x203C ||
        r == 0x2049 ||
        r == 0x2122 ||
        r == 0x2139 ||
        r == 0x3030 ||
        r == 0x303D ||
        r == 0x3297 ||
        r == 0x3299) {
      return true;
    }
    if (r >= 0x2194 && r <= 0x21AA) return true;
    if (r >= 0x231A && r <= 0x23FA) return true;
    if (r >= 0x24C2 && r <= 0x24C2) return true;
    if (r >= 0x25AA && r <= 0x27BF) return true;
    if (r >= 0x2934 && r <= 0x2935) return true;
    if (r >= 0x2B05 && r <= 0x2B55) return true;
    return false;
  }

  static bool _isSmpEmojiBase(int r) {
    if (r >= 0x1F000 && r <= 0x1FAFF) return true;
    return false;
  }

  /// Matches one complete Unicode emoji grapheme sequence starting at [start]
  /// in [runes], returning its exclusive end index (or [start] if not an emoji).
  static int matchUnicodeEmojiEnd(List<int> runes, int start) {
    final n = runes.length;
    if (start >= n) return start;
    final r0 = runes[start];

    // Keycap sequence: [0-9#*] [FE0F]? 20E3
    if (_isKeycapBase(r0)) {
      var p = start + 1;
      if (p < n && runes[p] == 0xFE0F) p++;
      if (p < n && runes[p] == 0x20E3) return p + 1;
      return start;
    }

    // Regional indicator flag pair
    if (_isRegionalIndicator(r0)) {
      if (start + 1 < n && _isRegionalIndicator(runes[start + 1])) {
        return start + 2;
      }
      return start;
    }

    // Must start with a valid emoji base (never standalone digits/skin tones).
    if (!_isSmpEmojiBase(r0) && !_isBmpEmojiBase(r0)) return start;
    if (_isSkinTone(r0)) return start;

    // For ambiguous BMP symbols like © ® ™ or arrows, require FE0F or known emoji presentation.
    var p = start + 1;
    // Consume VS16 / skin tone modifier
    if (p < n && (runes[p] == 0xFE0F || runes[p] == 0xFE0E)) {
      if (runes[p] == 0xFE0E) return start; // explicit text presentation
      p++;
    }
    if (p < n && _isSkinTone(runes[p])) {
      p++;
    }

    // Subdivision flag tags: 1F3F4 [E0020..E007E]+ E007F
    if (r0 == 0x1F3F4 && p < n && _isTagChar(runes[p])) {
      while (p < n && _isTagChar(runes[p])) {
        p++;
      }
      if (p < n && runes[p] == 0xE007F) {
        return p + 1;
      }
    }

    // Consume any ZWJ chain (e.g. 👨‍👩‍👧‍👦, 👩‍💻, 🏳️‍🌈, 🏴‍☠️)
    while (p < n && runes[p] == 0x200D && p + 1 < n) {
      final nextBase = runes[p + 1];
      if (!_isSmpEmojiBase(nextBase) && !_isBmpEmojiBase(nextBase)) break;
      p += 2;
      if (p < n && runes[p] == 0xFE0F) p++;
      if (p < n && _isSkinTone(runes[p])) p++;
      if (p < n && runes[p] == 0xFE0F) p++;
    }

    // Trailing FE0F
    if (p < n && runes[p] == 0xFE0F) p++;

    // Reject bare ASCII/Latin-1 copyright/registered/trademark without FE0F
    if (p == start + 1 &&
        (r0 == 0x00A9 || r0 == 0x00AE || r0 == 0x2122 || r0 == 0x2139)) {
      return start;
    }

    return p;
  }

  /// Parses [text] as a Telegram-style jumbo emoji message (1–3 emoji sequences
  /// with optional whitespace only). Works identically on Apple and non-Apple.
  ///
  /// Returns `null` if [text] is empty, contains any non-emoji text, or has > 3
  /// emoji sequences.
  static List<String>? parseEmojiOnly(String text, {int maxCount = 3}) {
    final trimmed = text.trim();
    if (trimmed.isEmpty || !containsPotentialEmoji(trimmed)) return null;

    final runes = trimmed.runes.toList(growable: false);
    final n = runes.length;
    final catalog = BriskEmojiCatalog.instance;
    final known = catalog.isLoaded ? catalog.knownKeys : const <String>{};
    final maxWindow = catalog.isLoaded ? math.min(catalog.maxRuneLength + 4, n) : 0;

    final emojis = <String>[];
    var i = 0;
    while (i < n) {
      final r = runes[i];
      if (r == 0x20 || r == 0x0A || r == 0x0D || r == 0x09 || r == 0x00A0) {
        i++;
        continue;
      }

      var endIdx = i;
      if (catalog.isLoaded) {
        final limit = math.min(n, i + maxWindow);
        final keyBuf = StringBuffer();
        var sepNeeded = false;
        for (var j = i; j < limit; j++) {
          final rj = runes[j];
          if (rj != 0xFE0F) {
            if (sepNeeded) keyBuf.writeCharCode(0x2D);
            keyBuf.write(rj.toRadixString(16));
            sepNeeded = true;
          }
          if (known.contains(keyBuf.toString())) {
            var e = j + 1;
            if (e < n && runes[e] == 0xFE0F) e++;
            endIdx = e;
          }
        }
      }

      // Always allow full Unicode emoji fallback (e.g. Apple native or sequences
      // outside the bundled subset like 👨‍👩‍👧‍👦).
      final unicodeEnd = matchUnicodeEmojiEnd(runes, i);
      if (unicodeEnd > endIdx) {
        endIdx = unicodeEnd;
      }

      if (endIdx <= i) return null; // Non-emoji character found
      emojis.add(String.fromCharCodes(runes, i, endIdx));
      if (emojis.length > maxCount) return null;
      i = endIdx;
    }

    return emojis.isEmpty ? null : emojis;
  }

  /// Finds the longest known Fluent catalog match starting at rune index [start].
  /// Returns `(key, endRuneIndex)` or `null` if no catalog entry matches.
  static ({String key, int end})? matchCatalogAt(
    List<int> runes,
    int start,
    BriskEmojiCatalog catalog,
  ) {
    final runeCount = runes.length;
    final known = catalog.knownKeys;
    final limit = math.min(runeCount, start + catalog.maxRuneLength + 4);
    String? matchedKey;
    var matchedEnd = start;
    final keyBuf = StringBuffer();
    var sepNeeded = false;

    for (var j = start; j < limit; j++) {
      final rj = runes[j];
      if (rj != 0xFE0F) {
        if (sepNeeded) keyBuf.writeCharCode(0x2D);
        keyBuf.write(rj.toRadixString(16));
        sepNeeded = true;
      }
      final candidate = keyBuf.toString();
      if (known.contains(candidate)) {
        matchedKey = candidate;
        var endIdx = j + 1;
        if (endIdx < runeCount && runes[endIdx] == 0xFE0F) {
          endIdx++;
        }
        matchedEnd = endIdx;
      }
    }

    if (matchedKey == null) return null;
    return (key: matchedKey, end: matchedEnd);
  }
}

/// Editable text controller that renders matched Microsoft Fluent 3D emoji using
/// the bundled CBDT/CBLC OpenType font (`BriskFluentEmoji.ttf`) on non-Apple
/// platforms — preserving 100% exact UTF-16 code-unit lengths so cursor
/// movement, selection, backspace, copy/paste, IME composition, and Persian/RTL
/// BiDi work identically to plain text.
class BriskEmojiTextEditingController extends TextEditingController {
  BriskEmojiTextEditingController({super.text}) {
    BriskEmojiCatalog.instance.addListener(_onCatalogLoaded);
  }

  void _onCatalogLoaded() {
    if (BriskEmoji.useFluentEmoji && BriskEmoji.containsPotentialEmoji(text)) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    BriskEmojiCatalog.instance.removeListener(_onCatalogLoaded);
    super.dispose();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final valueText = value.text;
    final catalog = BriskEmojiCatalog.instance;
    if (!BriskEmoji.useFluentEmoji ||
        valueText.isEmpty ||
        !catalog.isLoaded ||
        !BriskEmoji.containsPotentialEmoji(valueText)) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }

    final baseStyle = style ?? const TextStyle();
    final emojiStyle = baseStyle.copyWith(
      fontFamily: BriskEmoji.fluentFontFamily,
      fontFamilyFallback: const [BriskEmoji.fluentFontFamily],
      fontSize: (baseStyle.fontSize ?? 15.0) * 1.12,
    );

    final composingRegion = value.composing;
    final showComposing =
        withComposing && !composingRegion.isCollapsed && composingRegion.isValid;

    List<InlineSpan> buildStyledSegment(
      String segment,
      TextStyle segStyle,
    ) {
      if (segment.isEmpty || !BriskEmoji.containsPotentialEmoji(segment)) {
        return <InlineSpan>[TextSpan(text: segment, style: segStyle)];
      }
      final segEmojiStyle = segStyle == baseStyle
          ? emojiStyle
          : segStyle.copyWith(
              fontFamily: BriskEmoji.fluentFontFamily,
              fontFamilyFallback: const [BriskEmoji.fluentFontFamily],
              fontSize: (segStyle.fontSize ?? 15.0) * 1.12,
            );
      final runes = segment.runes.toList(growable: false);
      final n = runes.length;
      final out = <InlineSpan>[];
      final buf = StringBuffer();

      void flush() {
        if (buf.isNotEmpty) {
          out.add(TextSpan(text: buf.toString(), style: segStyle));
          buf.clear();
        }
      }

      var i = 0;
      while (i < n) {
        final r = runes[i];
        if (r < 0x0023 || (r > 0x0039 && r < 0x00A9) || (r >= 0x0600 && r <= 0x06FF)) {
          buf.writeCharCode(r);
          i++;
          continue;
        }
        final match = BriskEmoji.matchCatalogAt(runes, i, catalog);
        if (match != null) {
          flush();
          out.add(
            TextSpan(
              text: String.fromCharCodes(runes, i, match.end),
              style: segEmojiStyle,
            ),
          );
          i = match.end;
        } else {
          buf.writeCharCode(r);
          i++;
        }
      }
      flush();
      return out;
    }

    if (!showComposing) {
      return TextSpan(
        style: baseStyle,
        children: buildStyledSegment(valueText, baseStyle),
      );
    }

    final safeStart = composingRegion.start.clamp(0, valueText.length);
    final safeEnd = composingRegion.end.clamp(safeStart, valueText.length);
    final composingStyle =
        baseStyle.copyWith(decoration: TextDecoration.underline);

    return TextSpan(
      style: baseStyle,
      children: [
        if (safeStart > 0)
          ...buildStyledSegment(valueText.substring(0, safeStart), baseStyle),
        ...buildStyledSegment(
          valueText.substring(safeStart, safeEnd),
          composingStyle,
        ),
        if (safeEnd < valueText.length)
          ...buildStyledSegment(valueText.substring(safeEnd), baseStyle),
      ],
    );
  }
}

/// Renders a single emoji glyph: native system text on Apple, or the bundled
/// Microsoft Fluent 3D WebP asset on all other platforms.
class BriskEmojiGlyph extends StatelessWidget {
  const BriskEmojiGlyph({
    super.key,
    required this.emoji,
    this.assetKey,
    this.size = 20,
    this.textStyle,
  });

  final String emoji;
  final String? assetKey;
  final double size;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    if (!BriskEmoji.useFluentEmoji) {
      return Text(
        emoji,
        style: (textStyle ?? const TextStyle()).copyWith(
          fontSize: size * 0.92,
          height: 1.0,
        ),
        textScaler: TextScaler.noScaling,
      );
    }

    final catalog = BriskEmojiCatalog.instance;
    final path = assetKey != null
        ? catalog.assetPathForKey(assetKey!)
        : catalog.assetPathForGlyph(emoji);

    if (path == null) {
      return Text(
        emoji,
        style: (textStyle ?? const TextStyle()).copyWith(
          fontSize: size * 0.92,
          height: 1.0,
        ),
        textScaler: TextScaler.noScaling,
      );
    }

    final decodePx = size > 36 ? 128 : 64;
    return Image.asset(
      path,
      width: size,
      height: size,
      cacheWidth: decodePx,
      cacheHeight: decodePx,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      isAntiAlias: true,
      semanticLabel: emoji,
      errorBuilder: (_, _, _) => Text(
        emoji,
        style: (textStyle ?? const TextStyle()).copyWith(
          fontSize: size * 0.92,
          height: 1.0,
        ),
        textScaler: TextScaler.noScaling,
      ),
    );
  }
}

/// Splits plain text into mixed [TextSpan] + Fluent [WidgetSpan] runs on
/// non-Apple platforms, AND enlarges inline emoji runs on Apple platforms when
/// [enlargeInline] is `true`.
class BriskEmojiSpanBuilder {
  BriskEmojiSpanBuilder._();

  static List<InlineSpan> buildSpans(
    String text, {
    TextStyle? style,
    double? emojiSize,
    bool enlargeInline = false,
  }) {
    if (text.isEmpty || !BriskEmoji.containsPotentialEmoji(text)) {
      return <InlineSpan>[TextSpan(text: text, style: style)];
    }

    final baseFontSize = style?.fontSize ?? 14.0;
    final useFluent = BriskEmoji.useFluentEmoji;

    // Apple native path: only split when enlarging inline emoji inside messages.
    if (!useFluent) {
      if (!enlargeInline) {
        return <InlineSpan>[TextSpan(text: text, style: style)];
      }
      final enlargedStyle = (style ?? const TextStyle()).copyWith(
        fontSize: emojiSize ?? (baseFontSize * 1.24),
        height: 1.0,
      );
      final runes = text.runes.toList(growable: false);
      final n = runes.length;
      final spans = <InlineSpan>[];
      final buf = StringBuffer();

      void flushText() {
        if (buf.isNotEmpty) {
          spans.add(TextSpan(text: buf.toString(), style: style));
          buf.clear();
        }
      }

      var i = 0;
      while (i < n) {
        final r = runes[i];
        if (r < 0x0023 || (r > 0x0039 && r < 0x00A9) || (r >= 0x0600 && r <= 0x06FF)) {
          buf.writeCharCode(r);
          i++;
          continue;
        }
        final end = BriskEmoji.matchUnicodeEmojiEnd(runes, i);
        if (end > i) {
          flushText();
          spans.add(
            TextSpan(
              text: String.fromCharCodes(runes, i, end),
              style: enlargedStyle,
            ),
          );
          i = end;
        } else {
          buf.writeCharCode(r);
          i++;
        }
      }
      flushText();
      return spans.isEmpty
          ? <InlineSpan>[TextSpan(text: text, style: style)]
          : spans;
    }

    // Non-Apple Microsoft Fluent path
    final catalog = BriskEmojiCatalog.instance;
    if (!catalog.isLoaded) {
      return <InlineSpan>[TextSpan(text: text, style: style)];
    }

    final effectiveEmojiSize =
        emojiSize ?? (baseFontSize * (enlargeInline ? 1.32 : 1.18));
    final runes = text.runes.toList(growable: false);
    final runeCount = runes.length;
    final lineBoxHeight = enlargeInline ? baseFontSize * (style?.height ?? 1.42) : null;

    final spans = <InlineSpan>[];
    final textBuf = StringBuffer();

    void flushText() {
      if (textBuf.isNotEmpty) {
        spans.add(TextSpan(text: textBuf.toString(), style: style));
        textBuf.clear();
      }
    }

    var i = 0;
    while (i < runeCount) {
      final r = runes[i];
      if (r < 0x0023 || (r > 0x0039 && r < 0x00A9) || (r >= 0x0600 && r <= 0x06FF)) {
        textBuf.writeCharCode(r);
        i++;
        continue;
      }

      final match = BriskEmoji.matchCatalogAt(runes, i, catalog);
      if (match != null) {
        flushText();
        final rawGlyph = String.fromCharCodes(runes, i, match.end);
        Widget glyph = BriskEmojiGlyph(
          emoji: rawGlyph,
          assetKey: match.key,
          size: effectiveEmojiSize,
          textStyle: style,
        );
        if (lineBoxHeight != null) {
          // Keep enlarged glyph centered inside the fixed line box so line height never breaks.
          glyph = SizedBox(
            width: effectiveEmojiSize + 4.0,
            height: lineBoxHeight,
            child: OverflowBox(
              maxWidth: effectiveEmojiSize + 2.0,
              maxHeight: effectiveEmojiSize + 2.0,
              child: glyph,
            ),
          );
        } else {
          glyph = Padding(
            padding: const EdgeInsets.symmetric(horizontal: 0.5),
            child: glyph,
          );
        }
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: glyph,
          ),
        );
        i = match.end;
      } else {
        textBuf.writeCharCode(r);
        i++;
      }
    }

    flushText();
    return spans.isEmpty
        ? <InlineSpan>[TextSpan(text: text, style: style)]
        : spans;
  }
}

/// Drop-in text widget rendering native emoji on Apple and bundled Microsoft
/// Fluent Emoji 3D assets on Android, Windows, Linux, and Web.
class BriskEmojiText extends StatelessWidget {
  const BriskEmojiText(
    this.text, {
    super.key,
    this.style,
    this.emojiSize,
    this.enlargeInline = false,
    this.textDirection,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.strutStyle,
  });

  final String text;
  final TextStyle? style;
  final double? emojiSize;
  final bool enlargeInline;
  final TextDirection? textDirection;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;
  final StrutStyle? strutStyle;

  @override
  Widget build(BuildContext context) {
    final useFluent = BriskEmoji.useFluentEmoji;
    final hasPotential = BriskEmoji.containsPotentialEmoji(text);
    final effectiveStrut =
        strutStyle ?? (enlargeInline && hasPotential ? BriskEmoji.inlineStrutStyle(style) : null);

    if (!hasPotential || (!useFluent && !enlargeInline)) {
      return Text(
        text,
        style: style,
        textDirection: textDirection,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
        softWrap: softWrap,
        strutStyle: effectiveStrut,
      );
    }

    if (!useFluent) {
      return Text.rich(
        TextSpan(
          style: style,
          children: BriskEmojiSpanBuilder.buildSpans(
            text,
            style: style,
            emojiSize: emojiSize,
            enlargeInline: enlargeInline,
          ),
        ),
        textDirection: textDirection,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
        softWrap: softWrap,
        strutStyle: effectiveStrut,
      );
    }

    final catalog = BriskEmojiCatalog.instance;
    if (catalog.isLoaded) {
      return Text.rich(
        TextSpan(
          style: style,
          children: BriskEmojiSpanBuilder.buildSpans(
            text,
            style: style,
            emojiSize: emojiSize,
            enlargeInline: enlargeInline,
          ),
        ),
        textDirection: textDirection,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
        softWrap: softWrap,
        strutStyle: effectiveStrut,
      );
    }

    return ListenableBuilder(
      listenable: catalog,
      builder: (_, _) => Text.rich(
        TextSpan(
          style: style,
          children: BriskEmojiSpanBuilder.buildSpans(
            text,
            style: style,
            emojiSize: emojiSize,
            enlargeInline: enlargeInline,
          ),
        ),
        textDirection: textDirection,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
        softWrap: softWrap,
        strutStyle: effectiveStrut,
      ),
    );
  }
}

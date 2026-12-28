import 'dart:io';

import 'package:brisk/core/emoji/brisk_emoji.dart';
import 'package:brisk/core/emoji/emoji_catalog.dart';
import 'package:brisk/ui/widgets/brisk_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() {
    final manifestFile = File('assets/emoji/manifest.json');
    expect(manifestFile.existsSync(), isTrue,
        reason: 'assets/emoji/manifest.json must exist');
    BriskEmojiCatalog.instance
        .loadFromManifestJson(manifestFile.readAsStringSync());
  });

  tearDown(() {
    BriskEmoji.debugForceFluentEmoji = null;
  });

  group('Unicode/CLDR emoji order & skin-tone folding', () {
    test('Smileys starts in exact Unicode CLDR order (not alphabetical)', () {
      final smileys =
          BriskEmojiCatalog.instance.entriesForCategory(BriskEmojiCategory.smileys);
      expect(smileys.length, greaterThan(100));
      expect(smileys[0].unicode, '😀');
      expect(smileys[1].unicode, '😃');
      expect(smileys[2].unicode, '😄');
      expect(smileys[3].unicode, '😁');
      expect(smileys[4].unicode, '😆');
    });

    test('People & Body starts with waving hand', () {
      final people =
          BriskEmojiCatalog.instance.entriesForCategory(BriskEmojiCategory.people);
      expect(people, isNotEmpty);
      expect(people.first.unicode, '👋');
    });

    test('Skin-tone variants are folded under base emoji (no duplicates)', () {
      final entries = BriskEmojiCatalog.instance.entries;
      final topLevelKeys = <String>{};
      final foldedVariantKeys = <String>{};

      for (final e in entries) {
        expect(topLevelKeys.add(e.key), isTrue,
            reason: 'Duplicate top-level key: ${e.key}');
        final tones = e.skinToneUnicodes;
        if (tones != null && tones.length == 6) {
          for (final t in tones.skip(1)) {
            foldedVariantKeys.add(canonicalizeEmojiKey(t));
          }
        }
      }

      for (final folded in foldedVariantKeys) {
        expect(topLevelKeys.contains(folded), isFalse,
            reason: 'Skin-tone variant $folded should stay folded under base');
      }
    });
  });

  group('BriskEmoji.parseEmojiOnly (jumbo 1–3 emoji messages)', () {
    test('recognizes 1, 2, and 3 emoji including ZWJ, skin tones, and flags', () {
      expect(BriskEmoji.parseEmojiOnly('😀'), ['😀']);
      expect(BriskEmoji.parseEmojiOnly('  😀🔥  '), ['😀', '🔥']);
      expect(BriskEmoji.parseEmojiOnly('😀 🔥 ❤️'), ['😀', '🔥', '❤️']);
      expect(BriskEmoji.parseEmojiOnly('👨‍👩‍👧‍👦'), ['👨‍👩‍👧‍👦']);
      expect(BriskEmoji.parseEmojiOnly('👍🏽🏳️‍🌈'), ['👍🏽', '🏳️‍🌈']);
      expect(BriskEmoji.parseEmojiOnly('1️⃣'), ['1️⃣']);
    });

    test('rejects 4+ emoji, plain text, mixed text, and bare digits', () {
      expect(BriskEmoji.parseEmojiOnly('😀😀😀😀'), isNull);
      expect(BriskEmoji.parseEmojiOnly('hi 😀'), isNull);
      expect(BriskEmoji.parseEmojiOnly('سلام 😀'), isNull);
      expect(BriskEmoji.parseEmojiOnly('123'), isNull);
      expect(BriskEmoji.parseEmojiOnly(''), isNull);
      expect(BriskEmoji.parseEmojiOnly('   '), isNull);
    });

    test('jumboSizeForCount matches Telegram-style stepping', () {
      expect(BriskEmoji.jumboSizeForCount(1), 48.0);
      expect(BriskEmoji.jumboSizeForCount(2), 40.0);
      expect(BriskEmoji.jumboSizeForCount(3), 34.0);
    });
  });

  group('BriskEmojiTextEditingController (CBDT Fluent font)', () {
    testWidgets('preserves exact UTF-16 length and tags Fluent font on non-Apple',
        (tester) async {
      BriskEmoji.debugForceFluentEmoji = true;
      const sample = 'سلام 😀 دنیا 👍🏽!';
      final ctrl = BriskEmojiTextEditingController(text: sample);
      addTearDown(ctrl.dispose);

      late TextSpan built;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              built = ctrl.buildTextSpan(
                context: context,
                style: const TextStyle(fontSize: 15),
                withComposing: false,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      // Exact UTF-16 round-trip: zero WidgetSpans inserted!
      expect(built.toPlainText(), sample);
      expect(built.toPlainText().length, sample.length);

      final children = built.children ?? const <InlineSpan>[];
      final emojiSpans = children
          .whereType<TextSpan>()
          .where((s) => s.style?.fontFamily == BriskEmoji.fluentFontFamily)
          .toList();
      expect(emojiSpans.map((s) => s.text).toList(), ['😀', '👍🏽']);
    });

    testWidgets('keeps native text spans on Apple platforms', (tester) async {
      BriskEmoji.debugForceFluentEmoji = false;
      const sample = 'hello 😀 world';
      final ctrl = BriskEmojiTextEditingController(text: sample);
      addTearDown(ctrl.dispose);

      late TextSpan built;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              built = ctrl.buildTextSpan(
                context: context,
                style: const TextStyle(fontSize: 15),
                withComposing: false,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(built.toPlainText(), sample);
      expect(built.style?.fontFamily, isNot(BriskEmoji.fluentFontFamily));
    });
  });

  group('Inline emoji sizing & toast rendering', () {
    test('enlarges inline emoji on Apple without changing non-message spans', () {
      BriskEmoji.debugForceFluentEmoji = false;
      const base = TextStyle(fontSize: 14.0, height: 1.42);
      final compact = BriskEmojiSpanBuilder.buildSpans('hi 😀', style: base);
      expect(compact.length, 1);

      final enlarged = BriskEmojiSpanBuilder.buildSpans(
        'hi 😀',
        style: base,
        enlargeInline: true,
      );
      expect(enlarged.length, 2);
      final glyphSpan = enlarged[1] as TextSpan;
      expect(glyphSpan.text, '😀');
      expect(glyphSpan.style?.fontSize, greaterThan(14.0));
      expect(glyphSpan.style?.height, 1.0);
    });

    test('enlarges inline Fluent emoji inside fixed line-height box on non-Apple',
        () {
      BriskEmoji.debugForceFluentEmoji = true;
      const base = TextStyle(fontSize: 14.0, height: 1.42);
      final spans = BriskEmojiSpanBuilder.buildSpans(
        'hi 😀',
        style: base,
        enlargeInline: true,
      );
      expect(spans.length, 2);
      expect(spans[1], isA<WidgetSpan>());
      final ws = spans[1] as WidgetSpan;
      expect(ws.child, isA<SizedBox>());
    });

    testWidgets('BriskToast renders Fluent emoji WidgetSpan on non-Apple',
        (tester) async {
      BriskEmoji.debugForceFluentEmoji = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => BriskToast.show(context, message: 'Saved 🔥'),
                child: const Text('Show'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();
      expect(find.byType(BriskEmojiText), findsOneWidget);
      expect(find.byType(BriskEmojiGlyph), findsOneWidget);
      BriskToast.dismiss();
      await tester.pump();
    });
  });
}

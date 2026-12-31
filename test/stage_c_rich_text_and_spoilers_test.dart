import 'package:brisk/core/link_launcher.dart';
import 'package:brisk/core/rich_text_parser.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/ui/widgets/rich_text_message.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher/url_launcher.dart';

Widget _wrap(
  Widget child, {
  Brightness brightness = Brightness.light,
  TextDirection direction = TextDirection.ltr,
}) {
  return MaterialApp(
    theme: BriskTheme.build(brightness, BriskAccent.azure),
    home: Directionality(
      textDirection: direction,
      child: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: child,
        ),
      ),
    ),
  );
}

List<TextSpan> _collectClickableTextSpans(WidgetTester tester) {
  final result = <TextSpan>[];
  void walk(InlineSpan span) {
    if (span is TextSpan) {
      if (span.recognizer is TapGestureRecognizer) {
        result.add(span);
      }
      if (span.children != null) {
        for (final child in span.children!) {
          walk(child);
        }
      }
    }
  }

  for (final widget in tester.widgetList<RichText>(find.byType(RichText))) {
    walk(widget.text);
  }
  return result;
}

void main() {
  group('BriskRichTextFormatter (Markdown -> Matrix HTML)', () {
    test('returns null formattedBody for plain text messages', () {
      for (final plain in <String>[
        'Hello world',
        'Meeting at 10:30 AM tomorrow!',
        'snake_case_identifier and another_var',
        'Price is 2 + 2 = 4 dollars',
        'سلام، حالت چطوره؟',
      ]) {
        final formatted = BriskRichTextFormatter.format(plain);
        expect(formatted.body, plain);
        expect(formatted.formattedBody, isNull, reason: 'input: $plain');
        expect(formatted.format, isNull);
        expect(formatted.isFormatted, isFalse);
      }
    });

    test('converts bold, italic, strikethrough, and inline code', () {
      final res = BriskRichTextFormatter.format(
        'Use **bold**, *italic*, ~~strike~~, and `const x = 1;`',
      );
      expect(res.isFormatted, isTrue);
      expect(res.format, kMatrixCustomHtmlFormat);
      expect(res.formattedBody, contains('<strong>bold</strong>'));
      expect(res.formattedBody, contains('<em>italic</em>'));
      expect(res.formattedBody, contains('<del>strike</del>'));
      expect(res.formattedBody, contains('<code>const x = 1;</code>'));

      final doc = BriskRichTextParser.parseHtml(res.formattedBody!);
      expect(doc.blocks, hasLength(1));
      final p = doc.blocks.single as RichParagraphBlock;
      expect(
        p.inlines.whereType<RichTextInline>().any((t) => t.bold && t.text == 'bold'),
        isTrue,
      );
      expect(
        p.inlines.whereType<RichTextInline>().any((t) => t.italic && t.text == 'italic'),
        isTrue,
      );
      expect(
        p.inlines
            .whereType<RichTextInline>()
            .any((t) => t.strikethrough && t.text == 'strike'),
        isTrue,
      );
      expect(
        p.inlines
            .whereType<RichCodeInline>()
            .any((c) => c.code == 'const x = 1;'),
        isTrue,
      );
    });

    test('converts fenced code blocks, blockquotes, and lists', () {
      const mdInput = '''
> Important note

- First bullet
- Second bullet

1. Step one
2. Step two

```dart
void main() => print('hi');
```
''';
      final res = BriskRichTextFormatter.format(mdInput);
      expect(res.isFormatted, isTrue);
      expect(res.formattedBody, contains('<blockquote>'));
      expect(res.formattedBody, contains('<ul>'));
      expect(res.formattedBody, contains('<ol>'));
      expect(res.formattedBody, contains('<pre><code'));

      final doc = BriskRichTextParser.parseHtml(res.formattedBody!);
      expect(doc.blocks.whereType<RichBlockquoteBlock>(), hasLength(1));
      final lists = doc.blocks.whereType<RichListBlock>().toList();
      expect(lists, hasLength(2));
      expect(lists[0].ordered, isFalse);
      expect(lists[0].items, hasLength(2));
      expect(lists[1].ordered, isTrue);
      expect(lists[1].items, hasLength(2));
      final codeBlock = doc.blocks.whereType<RichCodeBlock>().single;
      expect(codeBlock.language, 'dart');
      expect(codeBlock.code, contains("print('hi')"));
    });

    test('converts spoilers with and without reason and redacts plain fallback', () {
      final plainSpoiler = BriskRichTextFormatter.format('The killer is ||the butler||.');
      expect(plainSpoiler.isFormatted, isTrue);
      expect(
        plainSpoiler.formattedBody,
        'The killer is <span data-mx-spoiler>the butler</span>.',
      );
      expect(plainSpoiler.body, 'The killer is [Spoiler].');
      expect(plainSpoiler.body, isNot(contains('the butler')));

      final reasonSpoiler = BriskRichTextFormatter.format(
        'Star Wars: ||Plot|Darth Vader|| is Luke\'s father',
      );
      expect(reasonSpoiler.isFormatted, isTrue);
      expect(
        reasonSpoiler.formattedBody,
        contains('<span data-mx-spoiler="Plot">Darth Vader</span>'),
      );
      expect(reasonSpoiler.body, contains('[Spoiler: Plot]'));
      expect(reasonSpoiler.body, isNot(contains('Darth Vader')));

      // Roundtrip into AST
      final doc = BriskRichTextParser.parseHtml(reasonSpoiler.formattedBody!);
      final p = doc.blocks.single as RichParagraphBlock;
      final spoiler = p.inlines.whereType<RichSpoilerInline>().single;
      expect(spoiler.reason, 'Plot');
      expect(spoiler.plainText, 'Darth Vader');
    });

    test('supports multiple spoilers on one line and ignores spoilers in code', () {
      final multi = BriskRichTextFormatter.format(
        'First ||one|| and second ||Hint|two|| plus `||code||`',
      );
      expect(multi.isFormatted, isTrue);
      expect(multi.formattedBody, contains('<span data-mx-spoiler>one</span>'));
      expect(
        multi.formattedBody,
        contains('<span data-mx-spoiler="Hint">two</span>'),
      );
      expect(multi.formattedBody, contains('<code>||code||</code>'));
      expect(multi.body, 'First [Spoiler] and second [Spoiler: Hint] plus `||code||`');
    });
  });

  group('BriskRichTextParser (Strict Security Sanitizer)', () {
    test('strips script, style, img, svg, iframe, object, and event attributes', () {
      const malicious = '''
<p onclick="alert(1)">Hello <b onmouseover="evil()">safe</b></p>
<script>alert('xss')</script>
<style>body{display:none}</style>
<img src="x" onerror="alert(2)">
<svg onload="alert(3)"><circle r="10"/></svg>
<iframe src="https://evil.example">frame fallback</iframe>
<object data="evil.swf">obj fallback</object>
''';
      final doc = BriskRichTextParser.parseHtml(malicious);
      expect(doc.plainText, 'Hello safe');
      expect(doc.plainText, isNot(contains('alert')));
      expect(doc.plainText, isNot(contains('display:none')));
      expect(doc.plainText, isNot(contains('frame fallback')));
      expect(doc.plainText, isNot(contains('obj fallback')));
    });

    test('rejects javascript:, data:, and file: links while keeping safe https links', () {
      const html = '''
<p>
  <a href="javascript:alert(1)">Bad JS</a>
  <a href="data:text/html,<script>alert(1)</script>">Bad Data</a>
  <a href="file:///etc/passwd">Bad File</a>
  <a href="https://matrix.org/docs">Matrix Docs</a>
</p>
''';
      final doc = BriskRichTextParser.parseHtml(html);
      final p = doc.blocks.single as RichParagraphBlock;
      final links = p.inlines.whereType<RichLinkInline>().toList();
      expect(links, hasLength(1));
      expect(links.single.url, 'https://matrix.org/docs');
      expect(links.single.plainText, 'Matrix Docs');
      // Disallowed anchors degrade to inert text without link nodes.
      expect(doc.plainText, contains('Bad JS'));
      expect(doc.plainText, contains('Bad Data'));
      expect(doc.plainText, contains('Bad File'));
    });

    test('strips <mx-reply> Matrix fallback prefix cleanly', () {
      const html = '''
<mx-reply><blockquote><a href="https://matrix.to/#/!room:example/\$ev">In reply to</a> <a href="https://matrix.to/#/@alice:example">@alice:example</a><br>Old message</blockquote></mx-reply>
<p>Actual reply with <strong>emphasis</strong></p>
''';
      final doc = BriskRichTextParser.parseHtml(html);
      expect(doc.plainText, 'Actual reply with emphasis');
      expect(doc.plainText, isNot(contains('In reply to')));
      expect(doc.plainText, isNot(contains('Old message')));
    });

    test('handles deeply nested hostile HTML without stack overflow', () {
      final deep = '${'<blockquote>' * 80}<p>Safe text</p>${'</blockquote>' * 80}';
      expect(() => BriskRichTextParser.parseHtml(deep), returnsNormally);
    });
  });

  group('BriskRichTextMessage Widget', () {
    late List<({Uri uri, LaunchMode mode})> launched;

    setUp(() {
      launched = <({Uri uri, LaunchMode mode})>[];
      BriskLinkLauncher.urlLauncherOverride = (uri, mode) async {
        launched.add((uri: uri, mode: mode));
        return true;
      };
    });

    tearDown(() {
      BriskLinkLauncher.urlLauncherOverride = null;
    });

    testWidgets('spoiler is hidden until tapped and reveals content on tap', (
      tester,
    ) async {
      final formatted = BriskRichTextFormatter.format(
        'Watch out: ||Plot|Darth Vader|| appears!',
      );
      await tester.pumpWidget(
        _wrap(
          BriskRichTextMessage(
            formattedBody: formatted.formattedBody,
            fallbackBody: formatted.body,
          ),
        ),
      );
      await tester.pump();

      // Zero BackdropFilter anywhere.
      expect(find.byType(BackdropFilter), findsNothing);

      // Hidden before tap, reason badge visible.
      expect(find.byKey(const ValueKey<String>('brisk-spoiler-0')), findsOneWidget);
      expect(find.text('Spoiler: Plot'), findsOneWidget);
      expect(find.textContaining('Darth Vader'), findsNothing);

      // Tap reveals spoiler.
      await tester.tap(find.byKey(const ValueKey<String>('brisk-spoiler-0')));
      await tester.pump();

      expect(find.textContaining('Darth Vader'), findsOneWidget);
      expect(find.text('Spoiler: Plot'), findsNothing);

      // Tap again hides it back when allowRehideSpoiler is true (default).
      await tester.tap(find.byKey(const ValueKey<String>('brisk-spoiler-0')));
      await tester.pump();
      expect(find.textContaining('Darth Vader'), findsNothing);
      expect(find.text('Spoiler: Plot'), findsOneWidget);
    });

    testWidgets('clickable safe <a> invokes BriskLinkLauncher.urlLauncherOverride', (
      tester,
    ) async {
      const html =
          '<p>Read <a href="https://matrix.org/spec">Matrix Spec</a> and '
          '<a href="javascript:alert(1)">Unsafe</a></p>';

      await tester.pumpWidget(
        _wrap(
          const BriskRichTextMessage(
            formattedBody: html,
            fallbackBody: 'Read Matrix Spec and Unsafe',
          ),
        ),
      );
      await tester.pump();

      final clickable = _collectClickableTextSpans(tester);
      expect(clickable, hasLength(1));
      expect(clickable.single.text, 'Matrix Spec');

      (clickable.single.recognizer as TapGestureRecognizer).onTap?.call();
      await tester.pump();

      expect(launched, hasLength(1));
      expect(launched.single.uri.toString(), 'https://matrix.org/spec');
      expect(launched.single.mode, LaunchMode.externalApplication);
    });

    testWidgets('RTL Persian lists and quotes render with Persian digits and zero BackdropFilter', (
      tester,
    ) async {
      const html = '''
<blockquote><p>نقل قول مهم برای بررسی</p></blockquote>
<ol>
  <li>مورد اول</li>
  <li>مورد دوم</li>
</ol>
<p>یک <span data-mx-spoiler>متن مخفی</span> در فارسی</p>
''';

      await tester.pumpWidget(
        _wrap(
          const BriskRichTextMessage(
            formattedBody: html,
            fallbackBody: 'متن فارسی',
            isPersian: true,
          ),
          direction: TextDirection.rtl,
        ),
      );
      await tester.pump();

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('۱.'), findsOneWidget);
      expect(find.text('۲.'), findsOneWidget);
      expect(find.textContaining('نقل قول مهم'), findsOneWidget);
      expect(find.text('اسپویلر'), findsOneWidget);
      expect(find.textContaining('متن مخفی'), findsNothing);

      // Tap reveals Persian spoiler.
      await tester.tap(find.byKey(const ValueKey<String>('brisk-spoiler-0')));
      await tester.pump();
      expect(find.textContaining('متن مخفی'), findsOneWidget);

      // Verify RTL directionality on the message tree.
      final dir = tester.widget<Directionality>(
        find
            .descendant(
              of: find.byType(BriskRichTextMessage),
              matching: find.byType(Directionality),
            )
            .first,
      );
      expect(dir.textDirection, TextDirection.rtl);
    });
  });
}

import 'package:flutter/foundation.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:markdown/markdown.dart' as md;

import 'link_launcher.dart';

/// Matrix `format` value for HTML-formatted messages.
const String kMatrixCustomHtmlFormat = 'org.matrix.custom.html';

/// Result of formatting user-authored text for Matrix transmission.
@immutable
class FormattedRichMessage {
  const FormattedRichMessage({
    required this.body,
    this.formattedBody,
    this.format,
  });

  /// Clean plain-text fallback (`body`) sent alongside `formatted_body`.
  final String body;

  /// Matrix `org.matrix.custom.html` payload, or `null` when plain text.
  final String? formattedBody;

  /// `'org.matrix.custom.html'` when [formattedBody] is non-null, else `null`.
  final String? format;

  bool get isFormatted =>
      formattedBody != null && formattedBody!.isNotEmpty && format != null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FormattedRichMessage &&
          body == other.body &&
          formattedBody == other.formattedBody &&
          format == other.format;

  @override
  int get hashCode => Object.hash(body, formattedBody, format);

  @override
  String toString() =>
      'FormattedRichMessage(body: $body, format: $format, formattedBody: $formattedBody)';
}

/// Send-side Markdown + Matrix spoiler formatter.
///
/// Converts user messages containing Markdown (`**bold**`, `*italic*`,
/// `~~strike~~`, `` `code` ``, fenced code blocks, `> quote`, bullet/numbered
/// lists, headings, Markdown links, or `||spoiler||` / `||reason|spoiler||`)
/// into Matrix `org.matrix.custom.html` while keeping plain text messages
/// lightweight (`formattedBody == null`).
class BriskRichTextFormatter {
  BriskRichTextFormatter._();

  // Matches ||secret|| or ||reason|secret|| without crossing newlines or
  // swallowing another `||` pair on the same line.
  static final RegExp _spoilerPattern = RegExp(
    r'\|\|(?:([^|\r\n]+)\|(?!\|))?((?:(?!\|\|)[^\r\n])+?)\|\|',
  );

  // Quick pre-checks for Markdown syntax so plain messages skip full parsing.
  static final RegExp _markdownTriggerPattern = RegExp(
    r'(\*\*[^*\r\n]+\*\*)'
    r'|(__[^_\r\n]+__)'
    r'|((?<!\*)\*[^*\s][^*\r\n]*?\*(?!\*))'
    r'|(\b_[^_\s][^_\r\n]*?_\b)'
    r'|(~~[^~\r\n]+~~)'
    r'|(`[^`\r\n]+`)'
    r'|(```)'
    r'|(\|\|(?:[^|\r\n]+\|(?!\|))?(?:(?!\|\|)[^\r\n])+?\|\|)'
    r'|(\[[^\]\r\n]+\]\(https?://[^\s)]+\))'
    r'|(^[ \t]{0,3}(?:>|#{1,6}[ \t]|[-*+][ \t]|\d+\.[ \t]))',
    multiLine: true,
  );

  static final RegExp _fencedCodePattern = RegExp(
    r'```[\s\S]*?```',
    multiLine: true,
  );

  static final RegExp _inlineCodePattern = RegExp(r'`[^`\r\n]+`');

  /// Returns true when [rawText] appears to use supported Markdown or spoiler
  /// syntax.
  static bool hasMarkdownSyntax(String rawText) {
    if (rawText.trim().isEmpty) return false;
    return _markdownTriggerPattern.hasMatch(rawText);
  }

  /// Formats [rawText] into a [FormattedRichMessage].
  ///
  /// Returns `formattedBody: null, format: null` when [rawText] contains no
  /// formatting, so normal plain messages stay lightweight.
  static FormattedRichMessage format(String rawText) {
    if (!hasMarkdownSyntax(rawText)) {
      return FormattedRichMessage(body: rawText);
    }

    final document = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      inlineSyntaxes: <md.InlineSyntax>[
        md.CodeSyntax(),
        _MatrixSpoilerSyntax(),
      ],
      encodeHtml: true,
    );

    final lines = rawText.replaceAll('\r\n', '\n').split('\n');
    final nodes = document.parseLines(lines);

    if (!_containsFormattingNode(nodes)) {
      return FormattedRichMessage(body: rawText);
    }

    var html = md.renderToHtml(nodes).trim();
    if (html.isEmpty) {
      return FormattedRichMessage(body: rawText);
    }

    // Normalize empty spoiler attribute `data-mx-spoiler=""` -> `data-mx-spoiler`
    // to match the canonical Matrix specification.
    html = html.replaceAll('data-mx-spoiler=""', 'data-mx-spoiler');

    // For a single top-level `<p>...</p>` with no other block elements, unwrap
    // the outer `<p>` so inline Matrix clients render without extra margins.
    html = _unwrapSingleParagraph(nodes, html);

    // Build clean Matrix plain-text fallback (`body`), replacing spoilers
    // outside code blocks/inline code with `[Spoiler]` / `[Spoiler: reason]`
    // so non-supporting clients & notifications never leak hidden text.
    final plainBody = _buildPlainFallbackBody(rawText);

    return FormattedRichMessage(
      body: plainBody,
      formattedBody: html,
      format: kMatrixCustomHtmlFormat,
    );
  }

  static bool _containsFormattingNode(List<md.Node> nodes) {
    for (final node in nodes) {
      if (node is! md.Element) continue;
      if (node.tag != 'p') return true;
      if (_containsInlineFormatting(node.children)) return true;
    }
    return false;
  }

  static bool _containsInlineFormatting(List<md.Node>? children) {
    if (children == null) return false;
    for (final child in children) {
      if (child is md.Element) {
        return true;
      }
    }
    return false;
  }

  static String _unwrapSingleParagraph(List<md.Node> nodes, String html) {
    if (nodes.length == 1 &&
        nodes.first is md.Element &&
        (nodes.first as md.Element).tag == 'p' &&
        html.startsWith('<p>') &&
        html.endsWith('</p>')) {
      final inner = html.substring(3, html.length - 4);
      if (!inner.contains('</p>')) {
        return inner;
      }
    }
    return html;
  }

  /// Replaces spoiler syntax in plain-text fallback outside code regions.
  static String _buildPlainFallbackBody(String rawText) {
    if (!rawText.contains('||')) return rawText;

    // Mask fenced and inline code regions so `||` inside code is untouched.
    final placeholders = <String>[];
    String stash(Match m) {
      final idx = placeholders.length;
      placeholders.add(m.group(0)!);
      return '\u0000CODE$idx\u0000';
    }

    var working = rawText.replaceAllMapped(_fencedCodePattern, stash);
    working = working.replaceAllMapped(_inlineCodePattern, stash);

    working = working.replaceAllMapped(_spoilerPattern, (match) {
      final reason = match.group(1)?.trim();
      if (reason != null && reason.isNotEmpty) {
        return '[Spoiler: $reason]';
      }
      return '[Spoiler]';
    });

    for (var i = 0; i < placeholders.length; i++) {
      working = working.replaceFirst('\u0000CODE$i\u0000', placeholders[i]);
    }
    return working;
  }
}

class _MatrixSpoilerSyntax extends md.InlineSyntax {
  _MatrixSpoilerSyntax()
      : super(r'\|\|(?:([^|\r\n]+)\|(?!\|))?((?:(?!\|\|)[^\r\n])+?)\|\|');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final rawReason = match.group(1)?.trim();
    final secret = match.group(2) ?? '';
    if (secret.isEmpty) return false;

    final innerNodes = parser.document.parseInline(secret);
    final span = md.Element('span', innerNodes);
    if (rawReason != null && rawReason.isNotEmpty) {
      span.attributes['data-mx-spoiler'] = _escapeAttr(rawReason);
    } else {
      span.attributes['data-mx-spoiler'] = '';
    }
    parser.addNode(span);
    return true;
  }

  static String _escapeAttr(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('"', '&quot;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');
}

// ---------------------------------------------------------------------------
// Receive / Render AST & Strict Security Sanitizer
// ---------------------------------------------------------------------------

/// Immutable parsed rich-text document produced by [BriskRichTextParser].
@immutable
class RichDocument {
  const RichDocument(this.blocks);

  final List<RichBlock> blocks;

  bool get isEmpty => blocks.isEmpty;

  /// Flattens visible text content (useful for previews & testing).
  String get plainText =>
      blocks.map((b) => b.plainText).where((s) => s.isNotEmpty).join('\n');
}

/// Base class for block-level rich-text AST nodes.
@immutable
sealed class RichBlock {
  const RichBlock();

  String get plainText;
}

@immutable
class RichParagraphBlock extends RichBlock {
  const RichParagraphBlock(this.inlines);

  final List<RichInline> inlines;

  @override
  String get plainText => inlines.map((i) => i.plainText).join();
}

@immutable
class RichHeadingBlock extends RichBlock {
  const RichHeadingBlock({required this.level, required this.inlines});

  /// Heading level 1..6.
  final int level;
  final List<RichInline> inlines;

  @override
  String get plainText => inlines.map((i) => i.plainText).join();
}

@immutable
class RichCodeBlock extends RichBlock {
  const RichCodeBlock(this.code, {this.language});

  final String code;
  final String? language;

  @override
  String get plainText => code;
}

@immutable
class RichBlockquoteBlock extends RichBlock {
  const RichBlockquoteBlock(this.blocks);

  final List<RichBlock> blocks;

  @override
  String get plainText =>
      blocks.map((b) => b.plainText).where((s) => s.isNotEmpty).join('\n');
}

@immutable
class RichListItem {
  const RichListItem(this.blocks);

  final List<RichBlock> blocks;

  String get plainText =>
      blocks.map((b) => b.plainText).where((s) => s.isNotEmpty).join('\n');
}

@immutable
class RichListBlock extends RichBlock {
  const RichListBlock({
    required this.ordered,
    required this.items,
    this.start = 1,
  });

  final bool ordered;
  final List<RichListItem> items;
  final int start;

  @override
  String get plainText =>
      items.map((item) => item.plainText).where((s) => s.isNotEmpty).join('\n');
}

/// Base class for inline-level rich-text AST nodes.
@immutable
sealed class RichInline {
  const RichInline();

  String get plainText;
}

@immutable
class RichTextInline extends RichInline {
  const RichTextInline(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.strikethrough = false,
    this.underline = false,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool strikethrough;
  final bool underline;

  @override
  String get plainText => text;
}

@immutable
class RichCodeInline extends RichInline {
  const RichCodeInline(this.code);

  final String code;

  @override
  String get plainText => code;
}

@immutable
class RichLinkInline extends RichInline {
  const RichLinkInline({
    required this.url,
    required this.children,
  });

  /// Strictly validated `http://` or `https://` URL.
  final String url;
  final List<RichInline> children;

  @override
  String get plainText => children.map((c) => c.plainText).join();
}

@immutable
class RichSpoilerInline extends RichInline {
  const RichSpoilerInline({
    required this.children,
    this.reason,
  });

  final String? reason;
  final List<RichInline> children;

  @override
  String get plainText => children.map((c) => c.plainText).join();
}

@immutable
class RichLineBreakInline extends RichInline {
  const RichLineBreakInline();

  @override
  String get plainText => '\n';
}

@immutable
class _InlineMarks {
  const _InlineMarks({
    this.bold = false,
    this.italic = false,
    this.strikethrough = false,
    this.underline = false,
  });

  final bool bold;
  final bool italic;
  final bool strikethrough;
  final bool underline;

  _InlineMarks copyWith({
    bool? bold,
    bool? italic,
    bool? strikethrough,
    bool? underline,
  }) =>
      _InlineMarks(
        bold: bold ?? this.bold,
        italic: italic ?? this.italic,
        strikethrough: strikethrough ?? this.strikethrough,
        underline: underline ?? this.underline,
      );
}

/// Strict allowlist sanitizer & AST parser for Matrix `org.matrix.custom.html`.
class BriskRichTextParser {
  BriskRichTextParser._();

  /// Maximum DOM traversal depth to defend against pathological nesting.
  static const int maxDepth = 24;

  /// Strict allowlist of HTML tags permitted in Matrix rich text.
  static const Set<String> allowedTags = <String>{
    'b',
    'strong',
    'i',
    'em',
    'del',
    's',
    'strike',
    'u',
    'code',
    'pre',
    'blockquote',
    'ul',
    'ol',
    'li',
    'p',
    'br',
    'a',
    'span',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
  };

  /// Tags whose entire subtree is dropped (never unwrapped).
  static const Set<String> droppedSubtreeTags = <String>{
    'script',
    'style',
    'iframe',
    'img',
    'svg',
    'object',
    'embed',
    'applet',
    'mx-reply',
    'noscript',
    'template',
    'head',
    'meta',
    'link',
    'title',
    'form',
    'input',
    'button',
    'textarea',
    'select',
    'option',
    'math',
    'audio',
    'video',
    'source',
    'canvas',
    'frame',
    'frameset',
  };

  static const Set<String> _blockTags = <String>{
    'p',
    'pre',
    'blockquote',
    'ul',
    'ol',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
  };

  static final RegExp _languageClassPattern = RegExp(
    r'(?:^|\s)language-([A-Za-z0-9_+-]{1,24})(?:\s|$)',
  );

  /// Parses Matrix `org.matrix.custom.html` into an immutable, sanitized
  /// [RichDocument].
  static RichDocument parseHtml(String html) {
    if (html.trim().isEmpty) return const RichDocument(<RichBlock>[]);
    final fragment = html_parser.parseFragment(html);
    final blocks = _parseBlockNodes(fragment.nodes, depth: 0);
    return RichDocument(List<RichBlock>.unmodifiable(blocks));
  }

  /// Convenience helper to format Markdown via [BriskRichTextFormatter] and
  /// parse it into a [RichDocument].
  static RichDocument parseMarkdown(String markdown) {
    final formatted = BriskRichTextFormatter.format(markdown);
    if (formatted.formattedBody != null) {
      return parseHtml(formatted.formattedBody!);
    }
    if (markdown.isEmpty) return const RichDocument(<RichBlock>[]);
    return RichDocument(<RichBlock>[
      RichParagraphBlock(<RichInline>[RichTextInline(markdown)]),
    ]);
  }

  static List<RichBlock> _parseBlockNodes(
    List<dom.Node> nodes, {
    required int depth,
  }) {
    if (depth > maxDepth) return const <RichBlock>[];

    final blocks = <RichBlock>[];
    final pendingInlines = <RichInline>[];

    void flushPendingInlines() {
      final trimmed = _trimInlineEdges(pendingInlines);
      if (trimmed.isNotEmpty) {
        blocks.add(RichParagraphBlock(List<RichInline>.unmodifiable(trimmed)));
      }
      pendingInlines.clear();
    }

    for (final node in nodes) {
      if (node is dom.Text) {
        final normalized = _normalizeInlineWhitespace(node.text);
        if (normalized.isNotEmpty) {
          pendingInlines.add(RichTextInline(normalized));
        }
        continue;
      }

      if (node is! dom.Element) continue;
      final tag = (node.localName ?? '').toLowerCase();

      if (droppedSubtreeTags.contains(tag)) {
        continue;
      }

      if (!allowedTags.contains(tag)) {
        // Unknown non-dangerous tag: inspect children safely so benign wrapper
        // text isn't silently lost while keeping attributes completely stripped.
        if (_containsAnyBlockTag(node.nodes)) {
          flushPendingInlines();
          blocks.addAll(_parseBlockNodes(node.nodes, depth: depth + 1));
        } else {
          pendingInlines.addAll(
            _parseInlineNodes(
              node.nodes,
              marks: const _InlineMarks(),
              depth: depth + 1,
            ),
          );
        }
        continue;
      }

      switch (tag) {
        case 'p':
          flushPendingInlines();
          final inlines = _trimInlineEdges(
            _parseInlineNodes(
              node.nodes,
              marks: const _InlineMarks(),
              depth: depth + 1,
            ),
          );
          if (inlines.isNotEmpty) {
            blocks.add(
              RichParagraphBlock(List<RichInline>.unmodifiable(inlines)),
            );
          }

        case 'h1':
        case 'h2':
        case 'h3':
        case 'h4':
        case 'h5':
        case 'h6':
          flushPendingInlines();
          final level = int.parse(tag.substring(1));
          final inlines = _trimInlineEdges(
            _parseInlineNodes(
              node.nodes,
              marks: const _InlineMarks(),
              depth: depth + 1,
            ),
          );
          if (inlines.isNotEmpty) {
            blocks.add(
              RichHeadingBlock(
                level: level,
                inlines: List<RichInline>.unmodifiable(inlines),
              ),
            );
          }

        case 'pre':
          flushPendingInlines();
          final codeBlock = _parsePreBlock(node);
          if (codeBlock != null) {
            blocks.add(codeBlock);
          }

        case 'blockquote':
          flushPendingInlines();
          final childBlocks = _parseBlockNodes(node.nodes, depth: depth + 1);
          if (childBlocks.isNotEmpty) {
            blocks.add(
              RichBlockquoteBlock(List<RichBlock>.unmodifiable(childBlocks)),
            );
          }

        case 'ul':
        case 'ol':
          flushPendingInlines();
          final listBlock = _parseListBlock(
            node,
            ordered: tag == 'ol',
            depth: depth + 1,
          );
          if (listBlock != null) {
            blocks.add(listBlock);
          }

        case 'li':
          // Bare `<li>` outside a list: treat gracefully as a paragraph.
          flushPendingInlines();
          blocks.addAll(_parseBlockNodes(node.nodes, depth: depth + 1));

        default:
          // Allowed inline tag at top-level (e.g. `<strong>`, `<a>`, `<span>`, `<br>`).
          pendingInlines.addAll(
            _parseInlineElement(
              node,
              tag: tag,
              marks: const _InlineMarks(),
              depth: depth + 1,
            ),
          );
      }
    }

    flushPendingInlines();
    return blocks;
  }

  static RichCodeBlock? _parsePreBlock(dom.Element pre) {
    String? language;
    dom.Element? codeElem;
    for (final child in pre.children) {
      final childTag = (child.localName ?? '').toLowerCase();
      if (childTag == 'code') {
        codeElem = child;
        final cls = child.attributes['class'] ?? '';
        final langMatch = _languageClassPattern.firstMatch(cls);
        if (langMatch != null) {
          language = langMatch.group(1);
        }
        break;
      }
    }

    final rawCode = _extractSafeCodeText(codeElem ?? pre);
    final trimmed = rawCode.replaceAll('\r\n', '\n').trimRight();
    if (trimmed.isEmpty) return null;
    return RichCodeBlock(trimmed, language: language);
  }

  /// Extracts text inside `<pre>`/`<code>` while still dropping dangerous
  /// subtrees like `<script>` or `<style>`.
  static String _extractSafeCodeText(dom.Node root) {
    final buf = StringBuffer();
    void walk(dom.Node node, int depth) {
      if (depth > maxDepth) return;
      if (node is dom.Text) {
        buf.write(node.text);
        return;
      }
      if (node is dom.Element) {
        final tag = (node.localName ?? '').toLowerCase();
        if (droppedSubtreeTags.contains(tag)) return;
        if (tag == 'br') {
          buf.write('\n');
          return;
        }
        for (final child in node.nodes) {
          walk(child, depth + 1);
        }
      }
    }

    walk(root, 0);
    return buf.toString();
  }

  static RichListBlock? _parseListBlock(
    dom.Element listElem, {
    required bool ordered,
    required int depth,
  }) {
    if (depth > maxDepth) return null;
    var start = 1;
    if (ordered) {
      final parsed = int.tryParse((listElem.attributes['start'] ?? '').trim());
      if (parsed != null && parsed >= 1 && parsed <= 999999) {
        start = parsed;
      }
    }

    final items = <RichListItem>[];
    for (final node in listElem.nodes) {
      if (node is! dom.Element) continue;
      final tag = (node.localName ?? '').toLowerCase();
      if (tag != 'li') continue;
      final itemBlocks = _parseBlockNodes(node.nodes, depth: depth + 1);
      if (itemBlocks.isNotEmpty) {
        items.add(RichListItem(List<RichBlock>.unmodifiable(itemBlocks)));
      }
    }

    if (items.isEmpty) return null;
    return RichListBlock(
      ordered: ordered,
      items: List<RichListItem>.unmodifiable(items),
      start: start,
    );
  }

  static List<RichInline> _parseInlineNodes(
    List<dom.Node> nodes, {
    required _InlineMarks marks,
    required int depth,
  }) {
    if (depth > maxDepth) return const <RichInline>[];
    final out = <RichInline>[];

    for (final node in nodes) {
      if (node is dom.Text) {
        final normalized = _normalizeInlineWhitespace(node.text);
        if (normalized.isNotEmpty) {
          out.add(
            RichTextInline(
              normalized,
              bold: marks.bold,
              italic: marks.italic,
              strikethrough: marks.strikethrough,
              underline: marks.underline,
            ),
          );
        }
        continue;
      }

      if (node is! dom.Element) continue;
      final tag = (node.localName ?? '').toLowerCase();

      if (droppedSubtreeTags.contains(tag)) {
        continue;
      }

      if (!allowedTags.contains(tag)) {
        out.addAll(_parseInlineNodes(node.nodes, marks: marks, depth: depth + 1));
        continue;
      }

      out.addAll(
        _parseInlineElement(node, tag: tag, marks: marks, depth: depth + 1),
      );
    }

    return out;
  }

  static List<RichInline> _parseInlineElement(
    dom.Element elem, {
    required String tag,
    required _InlineMarks marks,
    required int depth,
  }) {
    if (depth > maxDepth) return const <RichInline>[];

    switch (tag) {
      case 'br':
        return const <RichInline>[RichLineBreakInline()];

      case 'b':
      case 'strong':
        return _parseInlineNodes(
          elem.nodes,
          marks: marks.copyWith(bold: true),
          depth: depth + 1,
        );

      case 'i':
      case 'em':
        return _parseInlineNodes(
          elem.nodes,
          marks: marks.copyWith(italic: true),
          depth: depth + 1,
        );

      case 'del':
      case 's':
      case 'strike':
        return _parseInlineNodes(
          elem.nodes,
          marks: marks.copyWith(strikethrough: true),
          depth: depth + 1,
        );

      case 'u':
        return _parseInlineNodes(
          elem.nodes,
          marks: marks.copyWith(underline: true),
          depth: depth + 1,
        );

      case 'code':
        final codeText = _extractSafeCodeText(elem);
        if (codeText.isEmpty) return const <RichInline>[];
        return <RichInline>[RichCodeInline(codeText)];

      case 'a':
        final children = _parseInlineNodes(
          elem.nodes,
          marks: marks,
          depth: depth + 1,
        );
        if (children.isEmpty) return const <RichInline>[];

        final rawHref = elem.attributes['href'] ?? '';
        final safeUri = BriskLinkLauncher.parseSafeUri(rawHref);
        if (safeUri == null) {
          // Disallowed scheme (e.g. javascript:, data:, file:) or invalid URL:
          // render children as inert plain text with NO link node.
          return children;
        }
        return <RichInline>[
          RichLinkInline(
            url: safeUri.toString(),
            children: List<RichInline>.unmodifiable(children),
          ),
        ];

      case 'span':
        final hasSpoilerAttr = elem.attributes.containsKey('data-mx-spoiler');
        final children = _parseInlineNodes(
          elem.nodes,
          marks: marks,
          depth: depth + 1,
        );
        if (children.isEmpty) return const <RichInline>[];
        if (hasSpoilerAttr) {
          final rawReason = (elem.attributes['data-mx-spoiler'] ?? '').trim();
          return <RichInline>[
            RichSpoilerInline(
              reason: rawReason.isEmpty ? null : rawReason,
              children: List<RichInline>.unmodifiable(children),
            ),
          ];
        }
        return children;

      default:
        // Block tag nested inside inline context (e.g. `<p>` inside `<span>`).
        return _parseInlineNodes(elem.nodes, marks: marks, depth: depth + 1);
    }
  }

  static bool _containsAnyBlockTag(List<dom.Node> nodes) {
    for (final node in nodes) {
      if (node is dom.Element) {
        final tag = (node.localName ?? '').toLowerCase();
        if (droppedSubtreeTags.contains(tag)) continue;
        if (_blockTags.contains(tag)) return true;
        if (_containsAnyBlockTag(node.nodes)) return true;
      }
    }
    return false;
  }

  static String _normalizeInlineWhitespace(String raw) {
    if (raw.isEmpty) return '';
    // Collapse HTML source newlines/tabs/runs of ASCII spaces to single space.
    return raw.replaceAll(RegExp(r'[\r\n\t ]+'), ' ');
  }

  static List<RichInline> _trimInlineEdges(List<RichInline> inlines) {
    if (inlines.isEmpty) return const <RichInline>[];
    final list = List<RichInline>.of(inlines);

    while (list.isNotEmpty) {
      final first = list.first;
      if (first is RichTextInline) {
        final trimmed = first.text.trimLeft();
        if (trimmed.isEmpty) {
          list.removeAt(0);
          continue;
        }
        if (trimmed != first.text) {
          list[0] = RichTextInline(
            trimmed,
            bold: first.bold,
            italic: first.italic,
            strikethrough: first.strikethrough,
            underline: first.underline,
          );
        }
      }
      break;
    }

    while (list.isNotEmpty) {
      final last = list.last;
      if (last is RichTextInline) {
        final trimmed = last.text.trimRight();
        if (trimmed.isEmpty) {
          list.removeLast();
          continue;
        }
        if (trimmed != last.text) {
          list[list.length - 1] = RichTextInline(
            trimmed,
            bold: last.bold,
            italic: last.italic,
            strikethrough: last.strikethrough,
            underline: last.underline,
          );
        }
      }
      break;
    }

    return list;
  }
}

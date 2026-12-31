import 'dart:async' show unawaited;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/link_launcher.dart';
import '../../core/rich_text_parser.dart';
import '../../core/text_direction.dart';
import '../design/design_system.dart';

/// Renders sanitized Matrix `org.matrix.custom.html` (via [BriskRichTextParser])
/// into Flutter widgets and spans with inline code chips, code blocks,
/// directional blockquotes, localized lists (Persian digits in FA), safe
/// clickable links, and interactive tap-to-reveal spoilers.
///
/// Solid tonal surfaces only — zero `BackdropFilter`.
class BriskRichTextMessage extends StatefulWidget {
  const BriskRichTextMessage({
    super.key,
    this.formattedBody,
    this.fallbackBody = '',
    this.document,
    this.isOutgoing = false,
    this.isPersian = false,
    this.fontSize = 14.0,
    this.baseStyle,
    this.textColor,
    this.linkColor,
    this.onLinkTap,
    this.spoilerKeyPrefix = 'brisk-spoiler',
    this.allowRehideSpoiler = true,
  });

  /// Raw Matrix `formatted_body` (`org.matrix.custom.html`). Ignored if
  /// [document] is explicitly supplied.
  final String? formattedBody;

  /// Plain fallback text rendered when [document] and [formattedBody] produce
  /// no blocks.
  final String fallbackBody;

  /// Optional pre-parsed [RichDocument].
  final RichDocument? document;

  /// True when rendered inside the user's own outgoing bubble.
  final bool isOutgoing;

  /// True when the UI locale is Persian (enables RTL list/quote layout and
  /// Persian digits for ordered lists & spoiler chrome).
  final bool isPersian;

  final double fontSize;
  final TextStyle? baseStyle;
  final Color? textColor;
  final Color? linkColor;

  /// Optional link tap handler; defaults to [BriskLinkLauncher.openExternal].
  final Future<bool> Function(String url)? onLinkTap;

  /// Prefix for spoiler `ValueKey`s (`'$spoilerKeyPrefix-$index'`).
  final String spoilerKeyPrefix;

  /// When true, tapping an already-revealed spoiler hides it again.
  final bool allowRehideSpoiler;

  @override
  State<BriskRichTextMessage> createState() => _BriskRichTextMessageState();
}

class _BriskRichTextMessageState extends State<BriskRichTextMessage> {
  late RichDocument _doc;
  final Set<int> _revealedSpoilers = <int>{};
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    _doc = _resolveDocument();
  }

  @override
  void didUpdateWidget(covariant BriskRichTextMessage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document != widget.document ||
        oldWidget.formattedBody != widget.formattedBody ||
        oldWidget.fallbackBody != widget.fallbackBody) {
      _doc = _resolveDocument();
      _revealedSpoilers.clear();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  RichDocument _resolveDocument() {
    if (widget.document != null) return widget.document!;
    final html = widget.formattedBody;
    if (html != null && html.trim().isNotEmpty) {
      final parsed = BriskRichTextParser.parseHtml(html);
      if (!parsed.isEmpty) return parsed;
    }
    if (widget.fallbackBody.isEmpty) {
      return const RichDocument(<RichBlock>[]);
    }
    return RichDocument(<RichBlock>[
      RichParagraphBlock(<RichInline>[RichTextInline(widget.fallbackBody)]),
    ]);
  }

  void _toggleSpoiler(int index) {
    setState(() {
      if (_revealedSpoilers.contains(index)) {
        if (widget.allowRehideSpoiler) {
          _revealedSpoilers.remove(index);
        }
      } else {
        _revealedSpoilers.add(index);
      }
    });
  }

  void _handleLinkTap(String url) {
    final handler = widget.onLinkTap ?? BriskLinkLauncher.openExternal;
    unawaited(handler(url));
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();

    if (_doc.isEmpty) {
      return const SizedBox.shrink();
    }

    final c = context.briskColors;
    final resolvedTextColor = widget.textColor ??
        (widget.isOutgoing ? c.bubbleOutgoingText : c.textPrimary);
    final resolvedLinkColor = widget.linkColor ??
        (widget.isOutgoing ? c.bubbleOutgoingRead : c.brandText);

    final baseStyle = (widget.baseStyle ??
            BriskType.body(
              isPersian: widget.isPersian,
              color: resolvedTextColor,
            ))
        .copyWith(
      fontSize: widget.fontSize,
      color: resolvedTextColor,
    );

    final fallbackDir = widget.isPersian
        ? TextDirection.rtl
        : (Directionality.maybeOf(context) ?? TextDirection.ltr);
    final detectedDir = BidiDetector.detect(
      _doc.plainText,
      fallback: fallbackDir,
    );
    final effectiveDir = widget.isPersian ? TextDirection.rtl : detectedDir;

    var nextSpoilerIndex = 0;
    int allocateSpoilerIndex() => nextSpoilerIndex++;

    return Directionality(
      textDirection: effectiveDir,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _buildBlockList(
          context: context,
          blocks: _doc.blocks,
          baseStyle: baseStyle,
          linkColor: resolvedLinkColor,
          effectiveDir: effectiveDir,
          allocateSpoilerIndex: allocateSpoilerIndex,
        ),
      ),
    );
  }

  List<Widget> _buildBlockList({
    required BuildContext context,
    required List<RichBlock> blocks,
    required TextStyle baseStyle,
    required Color linkColor,
    required TextDirection effectiveDir,
    required int Function() allocateSpoilerIndex,
  }) {
    final widgets = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      if (i > 0) {
        widgets.add(const SizedBox(height: BriskSpacing.sp8));
      }
      widgets.add(
        _buildBlock(
          context: context,
          block: blocks[i],
          baseStyle: baseStyle,
          linkColor: linkColor,
          effectiveDir: effectiveDir,
          allocateSpoilerIndex: allocateSpoilerIndex,
        ),
      );
    }
    return widgets;
  }

  Widget _buildBlock({
    required BuildContext context,
    required RichBlock block,
    required TextStyle baseStyle,
    required Color linkColor,
    required TextDirection effectiveDir,
    required int Function() allocateSpoilerIndex,
  }) {
    final c = context.briskColors;

    switch (block) {
      case RichParagraphBlock(:final inlines):
        final blockDir = widget.isPersian
            ? TextDirection.rtl
            : BidiDetector.detect(block.plainText, fallback: effectiveDir);
        return Text.rich(
          TextSpan(
            style: baseStyle,
            children: _buildInlineSpans(
              context: context,
              inlines: inlines,
              baseStyle: baseStyle,
              linkColor: linkColor,
              allocateSpoilerIndex: allocateSpoilerIndex,
            ),
          ),
          textDirection: blockDir,
        );

      case RichHeadingBlock(:final level, :final inlines):
        final scale = switch (level) {
          1 => 1.32,
          2 => 1.22,
          3 => 1.14,
          4 => 1.08,
          _ => 1.02,
        };
        final headingStyle = baseStyle.copyWith(
          fontSize: (baseStyle.fontSize ?? widget.fontSize) * scale,
          fontWeight: FontWeight.w700,
        );
        final blockDir = widget.isPersian
            ? TextDirection.rtl
            : BidiDetector.detect(block.plainText, fallback: effectiveDir);
        return Text.rich(
          TextSpan(
            style: headingStyle,
            children: _buildInlineSpans(
              context: context,
              inlines: inlines,
              baseStyle: headingStyle,
              linkColor: linkColor,
              allocateSpoilerIndex: allocateSpoilerIndex,
            ),
          ),
          textDirection: blockDir,
        );

      case RichCodeBlock(:final code, :final language):
        final bg = widget.isOutgoing
            ? c.bubbleOutgoingQuoteBg
            : (c.isDark ? c.canvas : c.surface2);
        final border = widget.isOutgoing
            ? c.bubbleOutgoingQuoteBorder
            : c.borderSubtle;
        final codeColor = widget.isOutgoing
            ? c.bubbleOutgoingText
            : c.textPrimary;
        final langColor = widget.isOutgoing
            ? c.bubbleOutgoingMeta
            : c.textMuted;

        return Directionality(
          textDirection: TextDirection.ltr,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: BriskSpacing.sp12,
              vertical: BriskSpacing.sp8,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BriskRadius.sm,
              border: Border.all(color: border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (language != null && language.isNotEmpty) ...[
                  Text(
                    language,
                    style: BriskType.micro(color: langColor),
                  ),
                  const SizedBox(height: BriskSpacing.sp4),
                ],
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Text(
                    code,
                    style: BriskType.mono(
                      fontSize: (widget.fontSize - 1.5).clamp(11.0, 16.0),
                      color: codeColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

      case RichBlockquoteBlock(:final blocks):
        final barColor = widget.isOutgoing
            ? c.bubbleOutgoingRead
            : c.brandPrimary;
        final quoteBg = widget.isOutgoing
            ? c.bubbleOutgoingQuoteBg
            : c.surface2;
        final quoteTextStyle = baseStyle.copyWith(
          color: widget.isOutgoing
              ? c.bubbleOutgoingText.withValues(alpha: 0.90)
              : c.textSecondary,
        );
        return ClipRRect(
          borderRadius: const BorderRadius.all(Radius.circular(BriskRadius.rXs)),
          child: Container(
            padding: const EdgeInsetsDirectional.fromSTEB(
              BriskSpacing.sp12,
              BriskSpacing.sp8,
              BriskSpacing.sp8,
              BriskSpacing.sp8,
            ),
            decoration: BoxDecoration(
              color: quoteBg,
              border: BorderDirectional(
                start: BorderSide(color: barColor, width: 3.0),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _buildBlockList(
                context: context,
                blocks: blocks,
                baseStyle: quoteTextStyle,
                linkColor: linkColor,
                effectiveDir: effectiveDir,
                allocateSpoilerIndex: allocateSpoilerIndex,
              ),
            ),
          ),
        );

      case RichListBlock(:final ordered, :final items, :final start):
        final markerColor = widget.isOutgoing
            ? c.bubbleOutgoingMeta
            : c.textSecondary;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(height: BriskSpacing.sp4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: ordered ? 26.0 : 16.0,
                    child: Text(
                      ordered
                          ? BriskDigits.localize(
                              '${start + i}.',
                              isPersian: widget.isPersian,
                            )
                          : '•',
                      style: baseStyle.copyWith(
                        color: markerColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: _buildBlockList(
                        context: context,
                        blocks: items[i].blocks,
                        baseStyle: baseStyle,
                        linkColor: linkColor,
                        effectiveDir: effectiveDir,
                        allocateSpoilerIndex: allocateSpoilerIndex,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        );
    }
  }

  List<InlineSpan> _buildInlineSpans({
    required BuildContext context,
    required List<RichInline> inlines,
    required TextStyle baseStyle,
    required Color linkColor,
    required int Function() allocateSpoilerIndex,
    String? activeLinkUrl,
  }) {
    final c = context.briskColors;
    final spans = <InlineSpan>[];

    for (final inline in inlines) {
      switch (inline) {
        case RichLineBreakInline():
          spans.add(const TextSpan(text: '\n'));

        case RichTextInline(
            :final text,
            :final bold,
            :final italic,
            :final strikethrough,
            :final underline,
          ):
          final decorations = <TextDecoration>[
            if (strikethrough) TextDecoration.lineThrough,
            if (underline || activeLinkUrl != null) TextDecoration.underline,
          ];
          final style = baseStyle.copyWith(
            fontWeight: bold ? FontWeight.w700 : baseStyle.fontWeight,
            fontStyle: italic ? FontStyle.italic : baseStyle.fontStyle,
            color: activeLinkUrl != null ? linkColor : baseStyle.color,
            decoration: decorations.isEmpty
                ? baseStyle.decoration
                : TextDecoration.combine(decorations),
            decorationColor: activeLinkUrl != null ? linkColor : baseStyle.color,
          );

          TapGestureRecognizer? recognizer;
          if (activeLinkUrl != null) {
            final url = activeLinkUrl;
            recognizer = TapGestureRecognizer()
              ..onTap = () => _handleLinkTap(url);
            _recognizers.add(recognizer);
          }

          spans.add(
            TextSpan(
              text: text,
              style: style,
              recognizer: recognizer,
              mouseCursor: activeLinkUrl != null
                  ? SystemMouseCursors.click
                  : MouseCursor.defer,
            ),
          );

        case RichCodeInline(:final code):
          final chipBg = widget.isOutgoing
              ? c.bubbleOutgoingQuoteBg
              : (c.isDark ? c.canvas : c.surface2);
          final chipBorder = widget.isOutgoing
              ? c.bubbleOutgoingQuoteBorder
              : c.borderSubtle;
          final chipText = widget.isOutgoing
              ? c.bubbleOutgoingText
              : c.textPrimary;

          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5.0,
                    vertical: 1.0,
                  ),
                  margin: const EdgeInsets.symmetric(horizontal: 1.0),
                  decoration: BoxDecoration(
                    color: chipBg,
                    borderRadius: const BorderRadius.all(
                      Radius.circular(BriskRadius.rXs),
                    ),
                    border: Border.all(color: chipBorder),
                  ),
                  child: Text(
                    code,
                    style: BriskType.mono(
                      fontSize: (widget.fontSize - 1.5).clamp(11.0, 16.0),
                      color: chipText,
                    ),
                  ),
                ),
              ),
            ),
          );

        case RichLinkInline(:final url, :final children):
          spans.addAll(
            _buildInlineSpans(
              context: context,
              inlines: children,
              baseStyle: baseStyle,
              linkColor: linkColor,
              allocateSpoilerIndex: allocateSpoilerIndex,
              activeLinkUrl: url,
            ),
          );

        case RichSpoilerInline(:final reason, :final children):
          final spoilerIdx = allocateSpoilerIndex();
          final revealed = _revealedSpoilers.contains(spoilerIdx);
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _buildSpoilerPill(
                context: context,
                index: spoilerIdx,
                revealed: revealed,
                reason: reason,
                children: children,
                baseStyle: baseStyle,
                linkColor: linkColor,
                allocateSpoilerIndex: allocateSpoilerIndex,
              ),
            ),
          );
      }
    }

    return spans;
  }

  Widget _buildSpoilerPill({
    required BuildContext context,
    required int index,
    required bool revealed,
    required String? reason,
    required List<RichInline> children,
    required TextStyle baseStyle,
    required Color linkColor,
    required int Function() allocateSpoilerIndex,
  }) {
    final c = context.briskColors;
    final maskedFill = widget.isOutgoing
        ? c.bubbleOutgoingQuoteBg
        : c.surface2;
    final maskedBorder = widget.isOutgoing
        ? c.bubbleOutgoingQuoteBorder
        : c.borderStrong;
    final maskedForeground = widget.isOutgoing
        ? c.bubbleOutgoingMeta
        : c.textSecondary;

    final revealedFill = widget.isOutgoing
        ? c.bubbleOutgoingQuoteBg.withValues(alpha: 0.55)
        : c.surfaceHover;
    final revealedBorder = widget.isOutgoing
        ? c.bubbleOutgoingQuoteBorder
        : c.borderSubtle;

    final spoilerLabel = widget.isPersian ? 'اسپویلر' : 'Spoiler';
    final hiddenBadgeText = (reason != null && reason.isNotEmpty)
        ? '$spoilerLabel: $reason'
        : spoilerLabel;
    final semanticHint = revealed
        ? (widget.isPersian ? 'محتوای اسپویلر نمایش داده شد' : 'Spoiler revealed')
        : (widget.isPersian ? 'برای نمایش اسپویلر ضربه بزنید' : 'Tap to reveal spoiler');

    return Semantics(
      button: true,
      label: hiddenBadgeText,
      hint: semanticHint,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: ValueKey<String>('${widget.spoilerKeyPrefix}-$index'),
          behavior: HitTestBehavior.opaque,
          onTap: () => _toggleSpoiler(index),
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: BriskSpacing.sp8,
              vertical: BriskSpacing.sp2,
            ),
            margin: const EdgeInsets.symmetric(horizontal: 2.0),
            decoration: BoxDecoration(
              color: revealed ? revealedFill : maskedFill,
              borderRadius: const BorderRadius.all(
                Radius.circular(BriskRadius.rXs),
              ),
              border: Border.all(
                color: revealed ? revealedBorder : maskedBorder,
              ),
            ),
            child: revealed
                ? Text.rich(
                    TextSpan(
                      style: baseStyle,
                      children: _buildInlineSpans(
                        context: context,
                        inlines: children,
                        baseStyle: baseStyle,
                        linkColor: linkColor,
                        allocateSpoilerIndex: allocateSpoilerIndex,
                      ),
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        LucideIcons.eyeOff,
                        size: 13,
                        color: maskedForeground,
                      ),
                      const SizedBox(width: BriskSpacing.sp4),
                      Text(
                        hiddenBadgeText,
                        style: BriskType.caption(
                          isPersian: widget.isPersian,
                          color: maskedForeground,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

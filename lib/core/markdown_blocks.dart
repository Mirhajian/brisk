/// Minimal, allocation-light parser for fenced code blocks and inline code,
/// tailored for Matrix messages and Conduit admin bot replies.
enum MessageBlockType { text, codeBlock }

class MessageBlock {
  const MessageBlock({
    required this.type,
    required this.content,
    this.language,
  });

  final MessageBlockType type;
  final String content;
  final String? language;
}

class MarkdownBlocks {
  MarkdownBlocks._();

  static final RegExp _fenced = RegExp(
    r'```([a-zA-Z0-9_+-]*)\r?\n?([\s\S]*?)```',
    multiLine: true,
  );

  /// Splits [input] into ordered plain-text and fenced code-block segments.
  static List<MessageBlock> parse(String input) {
    final blocks = <MessageBlock>[];
    var lastEnd = 0;

    for (final match in _fenced.allMatches(input)) {
      if (match.start > lastEnd) {
        final before = input.substring(lastEnd, match.start).trimRight();
        if (before.isNotEmpty) {
          blocks.add(MessageBlock(type: MessageBlockType.text, content: before));
        }
      }
      final lang = match.group(1)?.trim();
      final code = (match.group(2) ?? '').trimRight();
      blocks.add(MessageBlock(
        type: MessageBlockType.codeBlock,
        language: (lang != null && lang.isNotEmpty) ? lang : null,
        content: code,
      ));
      lastEnd = match.end;
    }

    if (lastEnd < input.length) {
      final tail = input.substring(lastEnd);
      final trimmed = lastEnd == 0 ? tail : tail.trimLeft();
      if (trimmed.isNotEmpty) {
        blocks.add(MessageBlock(type: MessageBlockType.text, content: trimmed));
      }
    }

    if (blocks.isEmpty) {
      blocks.add(MessageBlock(type: MessageBlockType.text, content: input));
    }
    return blocks;
  }

  /// Splits a single text block into normal spans and `inline code` spans.
  static List<({bool isCode, String text})> splitInlineCode(String input) {
    final result = <({bool isCode, String text})>[];
    final pattern = RegExp(r'`([^`\n]+)`');
    var lastEnd = 0;

    for (final match in pattern.allMatches(input)) {
      if (match.start > lastEnd) {
        result.add((isCode: false, text: input.substring(lastEnd, match.start)));
      }
      result.add((isCode: true, text: match.group(1) ?? ''));
      lastEnd = match.end;
    }

    if (lastEnd < input.length) {
      result.add((isCode: false, text: input.substring(lastEnd)));
    }
    return result;
  }
}

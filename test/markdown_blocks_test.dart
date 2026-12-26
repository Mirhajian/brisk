import 'package:brisk/core/markdown_blocks.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MarkdownBlocks', () {
    test('splits fenced code block with language tag', () {
      const input = 'Server stats:\n```toml\nport = 6167\n```\nDone.';
      final blocks = MarkdownBlocks.parse(input);
      expect(blocks.length, 3);
      expect(blocks[0].type, MessageBlockType.text);
      expect(blocks[0].content, 'Server stats:');
      expect(blocks[1].type, MessageBlockType.codeBlock);
      expect(blocks[1].language, 'toml');
      expect(blocks[1].content, 'port = 6167');
      expect(blocks[2].type, MessageBlockType.text);
      expect(blocks[2].content, 'Done.');
    });

    test('handles plain text without code blocks', () {
      final blocks = MarkdownBlocks.parse('Just a normal message');
      expect(blocks.length, 1);
      expect(blocks[0].type, MessageBlockType.text);
    });

    test('splits inline code spans', () {
      final spans = MarkdownBlocks.splitInlineCode('Run `server uptime` now');
      expect(spans.length, 3);
      expect(spans[0].isCode, isFalse);
      expect(spans[1].isCode, isTrue);
      expect(spans[1].text, 'server uptime');
      expect(spans[2].isCode, isFalse);
    });
  });
}

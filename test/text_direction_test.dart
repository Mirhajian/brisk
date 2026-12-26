import 'package:brisk/core/text_direction.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BidiDetector', () {
    test('detects Persian text as RTL', () {
      expect(BidiDetector.detect('سلام خوبی؟'), TextDirection.rtl);
    });

    test('detects English text as LTR', () {
      expect(BidiDetector.detect('Hello world!'), TextDirection.ltr);
    });

    test('detects mixed text by first strong character', () {
      expect(BidiDetector.detect('سلام English text'), TextDirection.rtl);
      expect(BidiDetector.detect('Check this: سلام خوبی'), TextDirection.ltr);
    });

    test('ignores leading URLs, code blocks, and Matrix IDs', () {
      expect(
        BidiDetector.detect('@conduit:example.com سلام خوبی'),
        TextDirection.rtl,
      );
      expect(
        BidiDetector.detect('https://matrix.example.com پیام تست'),
        TextDirection.rtl,
      );
    });

    test('uses fallback when only punctuation or numbers', () {
      expect(
        BidiDetector.detect('12345 !!!', fallback: TextDirection.rtl),
        TextDirection.rtl,
      );
    });
  });
}

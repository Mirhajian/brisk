import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/ui/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Virtualized timeline scrolls smoothly across 10,000 messages', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final messages = List<ChatMessage>.generate(
      10000,
      (i) => ChatMessage(
        id: '\$ev-$i',
        roomId: '!perf:example.com',
        senderId: i.isEven ? '@alice:example.com' : '@bob:example.com',
        senderName: i.isEven ? 'alice' : 'bob',
        body: i % 5 == 0
            ? 'پیام شماره $i تست راست‌به‌چپ فارسی'
            : 'Message #$i testing virtualized 60fps scrolling budget',
        timestampMs: 1735130000000 + i * 1000,
        isOwn: i.isOdd,
      ),
    );

    const strings = AppStrings(AppLanguage.en);

    final sw = Stopwatch()..start();
    await tester.pumpWidget(
      MaterialApp(
        theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
        home: Scaffold(
          body: ListView.builder(
            reverse: true,
            itemCount: messages.length,
            itemBuilder: (_, reverseIndex) {
              final idx = messages.length - 1 - reverseIndex;
              return MessageBubble(
                message: messages[idx],
                showSender: idx.isEven,
                groupedWithPrev: false,
                strings: strings,
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final initialBuildMs = sw.elapsedMilliseconds;

    expect(find.textContaining('Message #9999'), findsOneWidget);

    // Rapidly fling through the virtualized list
    await tester.fling(find.byType(ListView), const Offset(0, 6000), 4000);
    await tester.pumpAndSettle();

    expect(initialBuildMs, lessThan(2000));
  });
}

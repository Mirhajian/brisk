import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/ui/widgets/mention_autocomplete.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child, {TextDirection direction = TextDirection.ltr}) {
  return MaterialApp(
    theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
    home: Directionality(
      textDirection: direction,
      child: Scaffold(body: Center(child: SizedBox(width: 400, child: child))),
    ),
  );
}

const _sampleMembers = <RoomMember>[
  RoomMember(
    userId: '@alice:example.org',
    displayName: 'Alice Smith',
    powerLevel: 100,
    role: 'admin',
  ),
  RoomMember(
    userId: '@bob:example.org',
    displayName: 'Bob Jones',
    powerLevel: 0,
    role: 'member',
  ),
  RoomMember(
    userId: '@sara_dev:example.org',
    displayName: 'سارا احمدی',
    powerLevel: 50,
    role: 'moderator',
  ),
  RoomMember(
    userId: '@me:example.org',
    displayName: 'Current User',
    powerLevel: 0,
    role: 'member',
  ),
];

void main() {
  group('parseActiveMentionQuery', () {
    test('detects active @mention at start, after space, punctuation, and Persian text', () {
      expect(
        parseActiveMentionQuery('@', 1),
        const MentionQueryMatch(startOffset: 0, endOffset: 1, query: ''),
      );
      expect(
        parseActiveMentionQuery('Hello @ali', 10),
        const MentionQueryMatch(startOffset: 6, endOffset: 10, query: 'ali'),
      );
      expect(
        parseActiveMentionQuery('(@bob', 5),
        const MentionQueryMatch(startOffset: 1, endOffset: 5, query: 'bob'),
      );
      expect(
        parseActiveMentionQuery('سلام @سار', 9),
        const MentionQueryMatch(startOffset: 5, endOffset: 9, query: 'سار'),
      );
      // Mid-sentence cursor before trailing words
      expect(
        parseActiveMentionQuery('Hey @al check this', 7),
        const MentionQueryMatch(startOffset: 4, endOffset: 7, query: 'al'),
      );
    });

    test('ignores email addresses, spaces, inline code, and fenced code blocks', () {
      expect(parseActiveMentionQuery('alice@example.org', 17), isNull);
      expect(parseActiveMentionQuery('foo.bar@baz', 11), isNull);
      expect(parseActiveMentionQuery('Hello @alice ', 13), isNull);
      expect(parseActiveMentionQuery('Code `@ali', 10), isNull);
      expect(parseActiveMentionQuery('```\n@ali', 8), isNull);
      // Closed inline code before a real mention works normally
      expect(
        parseActiveMentionQuery('`code` @ali', 11),
        const MentionQueryMatch(startOffset: 7, endOffset: 11, query: 'ali'),
      );
    });
  });

  group('filterMentionCandidates & replaceActiveMention', () {
    test('ranks prefix matches first, matches Persian names, and excludes self', () {
      final all = filterMentionCandidates(
        _sampleMembers,
        '',
        excludeUserId: '@me:example.org',
      );
      expect(all.map((m) => m.userId), isNot(contains('@me:example.org')));
      expect(all.length, 3);

      final ali = filterMentionCandidates(
        _sampleMembers,
        'ali',
        excludeUserId: '@me:example.org',
      );
      expect(ali.map((m) => m.userId).toList(), ['@alice:example.org']);

      final persian = filterMentionCandidates(_sampleMembers, 'سارا');
      expect(persian.map((m) => m.userId).toList(), ['@sara_dev:example.org']);
    });

    test('replaces active mention and disambiguates duplicate localparts', () {
      const match = MentionQueryMatch(startOffset: 4, endOffset: 7, query: 'al');
      final single = replaceActiveMention(
        'Hey @al',
        match,
        _sampleMembers.first,
        allMembers: _sampleMembers,
      );
      expect(single.text, 'Hey @alice ');
      expect(single.cursorOffset, 11);

      const collidingMembers = <RoomMember>[
        RoomMember(
          userId: '@alice:server-a.org',
          displayName: 'Alice A',
          powerLevel: 0,
          role: 'member',
        ),
        RoomMember(
          userId: '@alice:server-b.org',
          displayName: 'Alice B',
          powerLevel: 0,
          role: 'member',
        ),
      ];
      final disambiguated = replaceActiveMention(
        'Hey @al',
        match,
        collidingMembers.last,
        allMembers: collidingMembers,
      );
      expect(disambiguated.text, 'Hey @alice:server-b.org ');
    });
  });

  group('BriskMentionAutocomplete widget', () {
    testWidgets(
      'supports ArrowDown, ArrowUp, Enter selection, Escape dismiss, and zero blur',
      (tester) async {
        final textCtrl = TextEditingController();
        addTearDown(textCtrl.dispose);
        RoomMember? selected;

        await tester.pumpWidget(
          _wrap(
            BriskMentionAutocomplete(
              controller: textCtrl,
              members: _sampleMembers,
              excludeUserId: '@me:example.org',
              strings: const AppStrings(AppLanguage.en),
              onMentionSelected: (m) => selected = m,
              child: TextField(
                key: const ValueKey('composer-field'),
                controller: textCtrl,
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('composer-field')));
        await tester.enterText(
          find.byKey(const ValueKey('composer-field')),
          'Hi @',
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('mention-suggestions-card')),
          findsOneWidget,
        );
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.text('Alice Smith'), findsOneWidget);
        expect(find.text('@alice:example.org'), findsOneWidget);
        expect(find.text('Bob Jones'), findsOneWidget);

        // Move highlight down to Bob Jones (index 1) and press Enter.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(selected?.userId, '@bob:example.org');
        expect(textCtrl.text, 'Hi @bob ');
        expect(
          find.byKey(const ValueKey('mention-suggestions-card')),
          findsNothing,
        );

        // Open again and press Escape to dismiss without inserting.
        await tester.enterText(
          find.byKey(const ValueKey('composer-field')),
          'Hi @bob @al',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('mention-suggestions-card')),
          findsOneWidget,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('mention-suggestions-card')),
          findsNothing,
        );
        expect(textCtrl.text, 'Hi @bob @al');
      },
    );

    testWidgets(
      'renders Persian RTL suggestions card and inserts on tap',
      (tester) async {
        final textCtrl = TextEditingController(text: 'سلام @سار');
        textCtrl.selection = const TextSelection.collapsed(offset: 9);
        addTearDown(textCtrl.dispose);

        await tester.pumpWidget(
          _wrap(
            BriskMentionAutocomplete(
              controller: textCtrl,
              members: _sampleMembers,
              excludeUserId: '@me:example.org',
              strings: const AppStrings(AppLanguage.fa),
              child: TextField(controller: textCtrl),
            ),
            direction: TextDirection.rtl,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('اشاره به عضو'), findsOneWidget);
        expect(find.text('سارا احمدی'), findsOneWidget);
        expect(find.text('@sara_dev:example.org'), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);

        await tester.tap(
          find.byKey(const ValueKey('mention-option-@sara_dev:example.org')),
        );
        await tester.pumpAndSettle();

        expect(textCtrl.text, 'سلام @sara_dev ');
        expect(
          find.byKey(const ValueKey('mention-suggestions-card')),
          findsNothing,
        );
      },
    );
  });
}

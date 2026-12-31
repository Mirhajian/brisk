import 'package:brisk/core/emoji/emoji_catalog.dart';
import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/ui/message_bubble.dart';
import 'package:brisk/ui/mobile/mobile_context_menu.dart';
import 'package:brisk/ui/widgets/brisk_reaction_details.dart';
import 'package:brisk/ui/widgets/expression_panel.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(Widget child, {TextDirection direction = TextDirection.ltr}) {
  return MaterialApp(
    theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
    home: Directionality(
      textDirection: direction,
      child: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
  });

  testWidgets(
    'desktop quick-reaction + button opens full emoji picker and calls onReact',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 768));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      String? reactedEmoji;
      final msg = ChatMessage(
        id: r'$msg1:example.org',
        roomId: '!r:example.org',
        senderId: '@alice:example.org',
        senderName: 'Alice',
        body: 'Hello world',
        timestampMs: 1700000000000,
        isOwn: false,
      );

      await tester.pumpWidget(
        _wrap(
          MessageBubble(
            message: msg,
            groupedWithPrev: false,
            strings: const AppStrings(AppLanguage.en),
            animationsEnabled: false,
            onReact: (emoji) => reactedEmoji = emoji,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Secondary-click (right click) on the message bubble outer edge
      // (so SelectableText does not swallow the pointer event).
      final bubbleRect = tester.getRect(find.byType(MessageBubble));
      final tapPos = Offset(
        bubbleRect.left + 6,
        bubbleRect.top + bubbleRect.height / 2,
      );
      final gesture = await tester.startGesture(
        tapPos,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.up();
      await tester.pumpAndSettle();

      final moreBtn = find.byKey(const ValueKey('reaction-more-btn'));
      expect(moreBtn, findsOneWidget);

      await tester.tap(moreBtn);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('full-emoji-reaction-picker')),
        findsOneWidget,
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(ExpressionPanel), findsOneWidget);

      // Simulate selecting an emoji from ExpressionPanel directly.
      final panel = tester.widget<ExpressionPanel>(find.byType(ExpressionPanel));
      panel.onSelectEmoji('🎉');
      await tester.pumpAndSettle();

      expect(reactedEmoji, '🎉');
      expect(
        find.byKey(const ValueKey('full-emoji-reaction-picker')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'mobile reaction capsule + button closes menu, opens picker, and calls onReact',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      String? reactedEmoji;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () {
                showMobileMessageContextMenu(
                  context,
                  previewChild: const Text('Preview message'),
                  actions: const [],
                  onReact: (emoji) => reactedEmoji = emoji,
                  animationsEnabled: false,
                );
              },
              child: const Text('Open Menu'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Menu'));
      await tester.pumpAndSettle();

      final moreBtn = find.byKey(const ValueKey('mobile-reaction-more-btn'));
      expect(moreBtn, findsOneWidget);

      await tester.tap(moreBtn);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('mobile-context-menu-reactions')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('full-emoji-reaction-picker')),
        findsOneWidget,
      );

      // Pick a real catalog emoji if loaded, otherwise invoke panel callback.
      final firstEntry = BriskEmojiCatalog.instance.entries.isNotEmpty
          ? BriskEmojiCatalog.instance.entries.first.unicode
          : '🚀';
      final panel = tester.widget<ExpressionPanel>(find.byType(ExpressionPanel));
      panel.onSelectEmoji(firstEntry);
      await tester.pumpAndSettle();

      expect(reactedEmoji, firstEntry);
      expect(
        find.byKey(const ValueKey('full-emoji-reaction-picker')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'BriskReactionDetailsPopover displays resolved names, fallback localpart, and counts in EN',
    (tester) async {
      const members = [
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
      ];
      const reactions = [
        ReactionCount(
          key: '👍',
          count: 3,
          reactedByMe: true,
          senders: [
            '@alice:example.org',
            '@bob:example.org',
            '@unknown:matrix.org',
          ],
        ),
        ReactionCount(
          key: '🔥',
          count: 1,
          reactedByMe: false,
          senders: ['@bob:example.org'],
        ),
      ];

      await tester.pumpWidget(
        _wrap(
          const SizedBox(
            width: 340,
            height: 400,
            child: BriskReactionDetailsPopover(
              reactions: reactions,
              roomMembers: members,
              selfUserId: '@alice:example.org',
              strings: AppStrings(AppLanguage.en),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Reactions'), findsOneWidget);
      expect(find.text('All'), findsOneWidget);
      expect(find.text('Alice Smith'), findsOneWidget);
      expect(find.text('(You)'), findsOneWidget);
      expect(find.text('Bob Jones'), findsOneWidget);
      expect(find.text('unknown'), findsOneWidget);

      // Switch to 🔥 tab -> only Bob Jones should be shown.
      await tester.tap(find.byKey(const ValueKey('reaction-details-tab-🔥')));
      await tester.pumpAndSettle();

      expect(find.text('Bob Jones'), findsOneWidget);
      expect(find.text('Alice Smith'), findsNothing);
      expect(find.text('unknown'), findsNothing);
    },
  );

  testWidgets(
    'BriskReactionDetailsPopover renders RTL labels and Persian digits in FA',
    (tester) async {
      const members = [
        RoomMember(
          userId: '@sara:example.org',
          displayName: 'سارا احمدی',
          powerLevel: 0,
          role: 'member',
        ),
      ];
      const reactions = [
        ReactionCount(
          key: '❤️',
          count: 2,
          reactedByMe: true,
          senders: ['@sara:example.org', '@me:example.org'],
        ),
      ];

      await tester.pumpWidget(
        _wrap(
          const SizedBox(
            width: 340,
            height: 360,
            child: BriskReactionDetailsPopover(
              reactions: reactions,
              roomMembers: members,
              selfUserId: '@me:example.org',
              strings: AppStrings(AppLanguage.fa),
            ),
          ),
          direction: TextDirection.rtl,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('واکنش‌ها'), findsOneWidget);
      expect(find.text('سارا احمدی'), findsOneWidget);
      expect(find.text('(شما)'), findsOneWidget);
      expect(find.text('۲'), findsWidgets);
    },
  );

  test('formatReactionTooltip summarizes names and overflow count in EN & FA', () {
    const members = [
      RoomMember(
        userId: '@a:example.org',
        displayName: 'Alice',
        powerLevel: 0,
        role: 'member',
      ),
      RoomMember(
        userId: '@b:example.org',
        displayName: 'Bob',
        powerLevel: 0,
        role: 'member',
      ),
    ];
    const reaction = ReactionCount(
      key: '👍',
      count: 4,
      reactedByMe: true,
      senders: [
        '@me:example.org',
        '@a:example.org',
        '@b:example.org',
        '@c:example.org',
      ],
    );

    expect(
      formatReactionTooltip(
        reaction: reaction,
        roomMembers: members,
        strings: const AppStrings(AppLanguage.en),
        selfUserId: '@me:example.org',
      ),
      'You, Alice, Bob and 1 more',
    );
      expect(
      formatReactionTooltip(
        reaction: reaction,
        roomMembers: members,
        strings: const AppStrings(AppLanguage.fa),
        selfUserId: '@me:example.org',
      ),
      'شما، Alice، Bob و ۱ نفر دیگر',
    );
  });

  testWidgets(
    'MessageBubble reaction pill left-click toggles and long-press/secondary-click inspects who reacted',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 768));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      String? toggledEmoji;
      ReactionCount? inspected;
      const members = [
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
      ];
      final msg = ChatMessage(
        id: r'$msg2:example.org',
        roomId: '!r:example.org',
        senderId: '@alice:example.org',
        senderName: 'Alice Smith',
        body: 'React to me',
        timestampMs: 1700000000000,
        isOwn: false,
        reactions: const [
          ReactionCount(
            key: '👍',
            count: 2,
            reactedByMe: true,
            senders: ['@alice:example.org', '@bob:example.org'],
          ),
        ],
      );

      await tester.pumpWidget(
        _wrap(
          MessageBubble(
            message: msg,
            groupedWithPrev: false,
            strings: const AppStrings(AppLanguage.en),
            animationsEnabled: false,
            roomMembers: members,
            selfUserId: '@alice:example.org',
            onReact: (emoji) => toggledEmoji = emoji,
            onInspectReaction: (r) => inspected = r,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final pill = find.text('2');
      expect(pill, findsOneWidget);

      // Left-click toggles reaction.
      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect(toggledEmoji, '👍');
      expect(inspected, isNull);

      // Secondary-click invokes onInspectReaction.
      await tester.tapAt(tester.getCenter(pill), buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(inspected?.key, '👍');
      expect(inspected?.senders, ['@alice:example.org', '@bob:example.org']);

      // Without custom onInspectReaction, long-press opens BriskReactionDetailsPopover.
      await tester.pumpWidget(
        _wrap(
          MessageBubble(
            message: msg,
            groupedWithPrev: false,
            strings: const AppStrings(AppLanguage.en),
            animationsEnabled: false,
            roomMembers: members,
            selfUserId: '@alice:example.org',
            onReact: (emoji) => toggledEmoji = emoji,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.longPress(find.text('2'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('reaction-details-popover')),
        findsOneWidget,
      );
      expect(find.text('Alice Smith'), findsWidgets);
      expect(find.text('Bob Jones'), findsOneWidget);
    },
  );
}

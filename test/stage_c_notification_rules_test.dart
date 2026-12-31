import 'package:brisk/core/theme.dart';
import 'package:brisk/services/chat_notification_rules.dart';
import 'package:brisk/ui/widgets/mute_options_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(
  Widget child, {
  Brightness brightness = Brightness.light,
  TextDirection direction = TextDirection.ltr,
}) {
  return MaterialApp(
    theme: BriskTheme.build(brightness, BriskAccent.azure),
    home: Directionality(
      textDirection: direction,
      child: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  group('ChatNotificationRule & shouldNotify', () {
    final t0 = DateTime.utc(2026, 6, 1, 12, 0, 0);

    test('timed mute is active before expiry and auto-expires cleanly at/after expiry', () {
      final mute1h = ChatNotificationRule.mute1Hour(now: t0);
      final mute8h = ChatNotificationRule.mute8Hours(now: t0);
      final mute24h = ChatNotificationRule.mute24Hours(now: t0);

      expect(mute1h.mutedUntilMs, t0.add(const Duration(hours: 1)).millisecondsSinceEpoch);
      expect(mute8h.mutedUntilMs, t0.add(const Duration(hours: 8)).millisecondsSinceEpoch);
      expect(mute24h.mutedUntilMs, t0.add(const Duration(hours: 24)).millisecondsSinceEpoch);

      final beforeExpiry = t0.add(const Duration(minutes: 59, seconds: 59));
      expect(mute1h.isCurrentlyMuted(beforeExpiry), isTrue);
      expect(mute1h.effectiveLevel(beforeExpiry), ChatNotifyLevel.muted);
      expect(
        shouldNotify(rule: mute1h, now: beforeExpiry, isMention: true, isDirect: true),
        isFalse,
      );

      // Exactly at expiry -> auto-expires to all.
      final atExpiry = t0.add(const Duration(hours: 1));
      expect(mute1h.isCurrentlyMuted(atExpiry), isFalse);
      expect(mute1h.isTimedMuteExpired(atExpiry), isTrue);
      expect(mute1h.effectiveLevel(atExpiry), ChatNotifyLevel.all);
      expect(
        shouldNotify(rule: mute1h, now: atExpiry, isMention: false),
        isTrue,
      );

      // After expiry -> remains unmuted.
      final afterExpiry = t0.add(const Duration(hours: 2));
      expect(mute1h.isCurrentlyMuted(afterExpiry), isFalse);
      expect(
        shouldNotify(rule: mute1h, now: afterExpiry, isMention: false),
        isTrue,
      );
    });

    test('muteForever stays muted indefinitely and mentionsOnly filters non-mentions', () {
      const forever = ChatNotificationRule.muteForever;
      final farFuture = t0.add(const Duration(days: 3650));
      expect(forever.isCurrentlyMuted(farFuture), isTrue);
      expect(forever.isMutedForever, isTrue);
      expect(
        shouldNotify(rule: forever, now: farFuture, isMention: true, isDirect: true),
        isFalse,
      );

      const mentions = ChatNotificationRule.mentionsOnly;
      expect(mentions.isCurrentlyMuted(t0), isFalse);
      expect(
        shouldNotify(rule: mentions, now: t0, isMention: false, isDirect: true),
        isFalse,
      );
      expect(
        shouldNotify(
          rule: mentions,
          now: t0,
          isMention: true,
          isDirect: false,
          isEncrypted: true,
        ),
        isTrue,
      );

      expect(
        shouldNotify(rule: ChatNotificationRule.all, now: t0, isMention: false),
        isTrue,
      );
    });

    test('maps ChatNotifyLevel to canonical MatrixPushRuleKind', () {
      final allKind = mapLevelToMatrixPushRuleKind(ChatNotifyLevel.all);
      expect(allKind, MatrixPushRuleKind.allMessages);
      expect(allKind.wireValue, 'all_messages');
      expect(allKind.suppressesNotify, isFalse);

      final mentionsKind = mapLevelToMatrixPushRuleKind(
        ChatNotifyLevel.mentionsOnly,
      );
      expect(mentionsKind, MatrixPushRuleKind.mentionsAndKeywordsOnly);
      expect(mentionsKind.wireValue, 'mentions_and_keywords_only');
      expect(mentionsKind.matrixRuleKind, 'room');

      final mutedKind = mapLevelToMatrixPushRuleKind(ChatNotifyLevel.muted);
      expect(mutedKind, MatrixPushRuleKind.mute);
      expect(mutedKind.wireValue, 'mute');
      expect(mutedKind.matrixRuleKind, 'override');
      expect(mutedKind.suppressesNotify, isTrue);
    });
  });

  group('PerAccountChatNotificationStore (BUG-A2-03 isolation)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('persists rules strictly per account without cross-account leakage', () async {
      final store = PerAccountChatNotificationStore();
      const accountA = '@alice:matrix.example';
      const accountB = '@bob:matrix.example';
      const sharedRoom = '!shared:matrix.example';
      final now = DateTime.utc(2026, 6, 1, 10, 0);

      final ruleA = ChatNotificationRule.mute8Hours(now: now);
      await store.setRule(accountA, sharedRoom, ruleA);
      await store.setRule(accountB, sharedRoom, ChatNotificationRule.mentionsOnly);

      final loadedA = await store.loadForAccount(accountA);
      final loadedB = await store.loadForAccount(accountB);

      expect(loadedA[sharedRoom], ruleA);
      expect(loadedB[sharedRoom], ChatNotificationRule.mentionsOnly);

      // Clearing Account A MUST NOT affect Account B.
      await store.clearAccount(accountA);
      expect(await store.getRule(accountA, sharedRoom), ChatNotificationRule.all);
      expect(
        await store.getRule(accountB, sharedRoom),
        ChatNotificationRule.mentionsOnly,
      );

      // Resetting Account B's room to `all` removes its override cleanly.
      await store.setRule(accountB, sharedRoom, ChatNotificationRule.all);
      expect(await store.loadForAccount(accountB), isEmpty);
    });
  });

  group('showChatNotificationOptionsSheet Widget', () {
    final baseNow = DateTime.utc(2026, 6, 1, 12, 0);

    testWidgets('EN: shows remaining mute time, unmute option, and returns chosen preset', (
      tester,
    ) async {
      ChatNotificationRule? picked;
      final activeMute = ChatNotificationRule.muteFor(
        const Duration(hours: 2, minutes: 15),
        now: baseNow,
      );

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                picked = await showChatNotificationOptionsSheet(
                  context,
                  currentRule: activeMute,
                  roomName: 'Engineering',
                  now: baseNow,
                );
              },
              child: const Text('Mute options'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Mute options'));
      await tester.pumpAndSettle();

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('Muted · 2h 15m remaining'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('notif-option-unmute')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('notif-option-mentions')));
      await tester.pumpAndSettle();

      expect(picked, ChatNotificationRule.mentionsOnly);
    });

    testWidgets('FA RTL: displays remaining time with Persian digits and selects 24h mute', (
      tester,
    ) async {
      ChatNotificationRule? picked;
      final activeMute = ChatNotificationRule.muteFor(
        const Duration(hours: 1, minutes: 30),
        now: baseNow,
      );

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                picked = await showChatNotificationOptionsSheet(
                  context,
                  currentRule: activeMute,
                  roomName: 'تیم فنی',
                  isPersian: true,
                  now: baseNow,
                );
              },
              child: const Text('تنظیم اعلان'),
            ),
          ),
          direction: TextDirection.rtl,
        ),
      );

      await tester.tap(find.text('تنظیم اعلان'));
      await tester.pumpAndSettle();

      expect(find.byType(BackdropFilter), findsNothing);
      expect(
        find.text('بی‌صدا · ۱ ساعت و ۳۰ دقیقه باقی‌مانده'),
        findsOneWidget,
      );
      expect(find.text('بی‌صدا برای ۲۴ ساعت'), findsOneWidget);

      final dir = tester.widget<Directionality>(
        find
            .descendant(
              of: find.byType(ChatNotificationOptionsSheet),
              matching: find.byType(Directionality),
            )
            .first,
      );
      expect(dir.textDirection, TextDirection.rtl);

      await tester.tap(find.byKey(const ValueKey<String>('notif-option-mute-24h')));
      await tester.pumpAndSettle();

      expect(picked, ChatNotificationRule.mute24Hours(now: baseNow));
    });
  });
}

import 'package:brisk/core/theme.dart';
import 'package:brisk/services/custom_emotes_store.dart';
import 'package:brisk/ui/widgets/sas_verification_dialog.dart';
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
      child: Scaffold(
        body: Center(child: child),
      ),
    ),
  );
}

const List<SasEmojiItem> _sampleSevenEmojis = <SasEmojiItem>[
  SasEmojiItem(symbol: '🐶', description: 'Dog'),
  SasEmojiItem(symbol: '🚀', description: 'Rocket'),
  SasEmojiItem(symbol: '🔑', description: 'Key'),
  SasEmojiItem(symbol: '🌙', description: 'Moon'),
  SasEmojiItem(symbol: '🍕', description: 'Pizza'),
  SasEmojiItem(symbol: '🎸', description: 'Guitar'),
  SasEmojiItem(symbol: '⚓', description: 'Anchor'),
];

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('BriskSasVerificationDialog', () {
    testWidgets(
        'outgoing flow: start -> poll -> 7 emojis -> confirm -> verified (EN, zero BackdropFilter)',
        (tester) async {
      bool? dialogResult;
      var pollCount = 0;
      String? confirmedFlowId;

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                dialogResult = await showSasVerificationDialog(
                  context,
                  peerUserId: '@bob:example.org',
                  peerDisplayName: 'Bob',
                  peerDeviceId: 'DEVICE01',
                  pollInterval: const Duration(milliseconds: 50),
                  onStart: () async => const SasVerificationSnapshot(
                    flowId: 'flow-123',
                    phase: SasVerificationPhase.waitingForPeer,
                  ),
                  onPollState: (flowId) async {
                    pollCount++;
                    return SasVerificationSnapshot(
                      flowId: flowId,
                      phase: SasVerificationPhase.comparingEmojis,
                      emojis: _sampleSevenEmojis,
                    );
                  },
                  onConfirm: (flowId) async {
                    confirmedFlowId = flowId;
                    return SasVerificationSnapshot(
                      flowId: flowId,
                      phase: SasVerificationPhase.verified,
                      emojis: _sampleSevenEmojis,
                    );
                  },
                );
              },
              child: const Text('Verify Bob'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Verify Bob'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.textContaining('Waiting for Bob'), findsOneWidget);

      // Advance timer so poll delivers the 7 SAS emojis.
      await tester.pump(const Duration(milliseconds: 80));
      expect(pollCount, greaterThanOrEqualTo(1));
      for (final emoji in _sampleSevenEmojis) {
        expect(find.text(emoji.symbol), findsOneWidget);
        expect(find.text(emoji.description), findsOneWidget);
      }

      // Confirm match.
      await tester.tap(find.text('They match'));
      await tester.pumpAndSettle();
      expect(confirmedFlowId, 'flow-123');
      expect(find.textContaining('Bob is now verified'), findsOneWidget);

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(dialogResult, isTrue);
    });

    testWidgets('mismatch cancels verification and reports mismatch=true',
        (tester) async {
      bool? dialogResult;
      bool? reportedMismatch;
      String? cancelledFlow;

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                dialogResult = await showSasVerificationDialog(
                  context,
                  peerUserId: '@eve:example.org',
                  onStart: () async => const SasVerificationSnapshot(
                    flowId: 'flow-mismatch',
                    phase: SasVerificationPhase.comparingEmojis,
                    emojis: _sampleSevenEmojis,
                  ),
                  onCancel: (flowId, {required mismatch}) async {
                    cancelledFlow = flowId;
                    reportedMismatch = mismatch;
                  },
                );
              },
              child: const Text('Start SAS'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Start SAS'));
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);

      await tester.tap(find.text("They don't match"));
      await tester.pumpAndSettle();

      expect(cancelledFlow, 'flow-mismatch');
      expect(reportedMismatch, isTrue);
      expect(find.textContaining('did not match'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(dialogResult, isFalse);
    });

    testWidgets(
        'incoming accept flow renders Persian RTL labels with zero BackdropFilter',
        (tester) async {
      bool? dialogResult;
      String? acceptedFlow;

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                dialogResult = await showSasVerificationDialog(
                  context,
                  peerUserId: '@sara:example.org',
                  peerDisplayName: 'سارا',
                  isIncoming: true,
                  initialFlowId: 'incoming-77',
                  isPersian: true,
                  onAccept: (flowId) async {
                    acceptedFlow = flowId;
                    return const SasVerificationSnapshot(
                      flowId: 'incoming-77',
                      phase: SasVerificationPhase.comparingEmojis,
                      emojis: _sampleSevenEmojis,
                    );
                  },
                  onConfirm: (flowId) async => const SasVerificationSnapshot(
                    flowId: 'incoming-77',
                    phase: SasVerificationPhase.verified,
                    emojis: _sampleSevenEmojis,
                  ),
                );
              },
              child: const Text('درخواست تأیید'),
            ),
          ),
          direction: TextDirection.rtl,
          brightness: Brightness.dark,
        ),
      );

      await tester.tap(find.text('درخواست تأیید'));
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('پذیرش'), findsOneWidget);

      await tester.tap(find.text('پذیرش'));
      await tester.pumpAndSettle();
      expect(acceptedFlow, 'incoming-77');
      // Verify Persian SAS emoji labels appear.
      expect(find.text('سگ'), findsOneWidget);
      expect(find.text('موشک'), findsOneWidget);
      expect(find.text('کلید'), findsOneWidget);

      await tester.tap(find.text('مطابقت دارند'));
      await tester.pumpAndSettle();
      expect(find.textContaining('با موفقیت تأیید شد'), findsOneWidget);

      await tester.tap(find.text('تأیید و بستن'));
      await tester.pumpAndSettle();
      expect(dialogResult, isTrue);
    });
  });

  group('CustomEmotesStore (MSC2545)', () {
    test('provides built-in pack offline and prevents deleting it', () async {
      final store = CustomEmotesStore();
      await store.loadForAccount('@alice:example.org');

      expect(store.packs, hasLength(1));
      expect(store.packs.first.isBuiltIn, isTrue);
      expect(store.findByShortcode(':brisk_wave:')?.unicodeFallback, '👋');
      expect(store.findByShortcode('ship_it')?.unicodeFallback, '🚀');
      expect(
        store.expandShortcodesToUnicode('Hello :brisk_wave: ready to :ship_it:!'),
        'Hello 👋 ready to 🚀!',
      );

      final deletedBuiltIn =
          await store.deleteCustomPack(CustomEmotesStore.builtInPackId);
      expect(deletedBuiltIn, isFalse);
      expect(store.packs, hasLength(1));
    });

    test('supports custom emote add/remove, MSC2545 export, and search',
        () async {
      final store = CustomEmotesStore();
      await store.loadForAccount('@alice:example.org');

      final added = await store.addCustomEmote(
        shortcode: 'tea_time',
        label: 'Persian Tea',
        unicodeFallback: '🍵',
        mxcUrl: 'mxc://example.org/tea123',
      );
      expect(added.shortcode, ':tea_time:');
      expect(store.findByShortcode(':tea_time:'), added);
      expect(store.search('persian'), contains(added));

      // Verify MSC2545 JSON structure.
      final msc2545 = store.customPacks.single.toMsc2545Content();
      expect((msc2545['pack'] as Map)['display_name'], 'My Emotes');
      final images = msc2545['images'] as Map<String, dynamic>;
      expect((images['tea_time'] as Map)['url'], 'mxc://example.org/tea123');

      // Remove custom emote.
      final removed = await store.removeCustomEmote(':tea_time:');
      expect(removed, isTrue);
      expect(store.findByShortcode(':tea_time:'), isNull);
    });

    test('isolates custom emote packs strictly per account', () async {
      final store = CustomEmotesStore();
      await store.loadForAccount('@alice:example.org');
      await store.addCustomEmote(
        shortcode: ':alice_star:',
        label: 'Alice Star',
        unicodeFallback: '🌟',
      );

      // Switch to Bob: must NOT see Alice's custom emote.
      await store.loadForAccount('@bob:example.org');
      expect(store.customPacks, isEmpty);
      expect(store.findByShortcode(':alice_star:'), isNull);

      await store.addCustomEmote(
        shortcode: ':bob_fire:',
        label: 'Bob Fire',
        unicodeFallback: '🔥',
      );
      expect(store.findByShortcode(':bob_fire:')?.unicodeFallback, '🔥');

      // Reload Alice in a fresh store instance.
      final fresh = CustomEmotesStore();
      await fresh.loadForAccount('@alice:example.org');
      expect(fresh.findByShortcode(':alice_star:')?.unicodeFallback, '🌟');
      expect(fresh.findByShortcode(':bob_fire:'), isNull);
    });
  });
}

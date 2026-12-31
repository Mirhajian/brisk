import 'package:brisk/core/theme.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/ui/design/design_system.dart';
import 'package:brisk/ui/mobile/mobile_motion.dart';
import 'package:brisk/ui/widgets/forward_message_dialog.dart';
import 'package:brisk/ui/widgets/media_send_dialog.dart';
import 'package:brisk/ui/widgets/mention_hover_card.dart';
import 'package:brisk/ui/widgets/motion.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap({
  required Widget child,
  bool disableAnimations = false,
  Brightness brightness = Brightness.dark,
}) {
  return MaterialApp(
    theme: ThemeData(
      brightness: brightness,
      extensions: [
        brightness == Brightness.dark ? BriskColors.dark : BriskColors.light,
        brightness == Brightness.dark
            ? BriskPalette.dark(BriskAccent.azure.color)
            : BriskPalette.light(BriskAccent.azure.color),
      ],
    ),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: disableAnimations,
      ),
      child: inner ?? const SizedBox.shrink(),
    ),
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  group('BUG-A2-15: OS Reduce Motion & in-app animation toggles', () {
    testWidgets('BriskPulseHalo stops ticking under disableAnimations: true',
        (tester) async {
      await tester.pumpWidget(
        _wrap(
          disableAnimations: true,
          child: const BriskPulseHalo(
            active: true,
            animate: true,
            child: SizedBox(width: 40, height: 40),
          ),
        ),
      );

      // If the pulse controller is still repeating, pumpAndSettle throws a
      // timeout error because frames never stop scheduling.
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.byType(BriskPulseHalo), findsOneWidget);
    });

    testWidgets(
        'BriskSpringAppear renders immediately with no delay timer under disableAnimations: true',
        (tester) async {
      await tester.pumpWidget(
        _wrap(
          disableAnimations: true,
          child: const BriskSpringAppear(
            enabled: true,
            delay: Duration(milliseconds: 150),
            child: Text('Instant'),
          ),
        ),
      );

      // Under reduced motion, BriskSpringAppear should return child directly
      // without wrapping in Opacity/Transform or scheduling a delay timer.
      final appearFinder = find.byType(BriskSpringAppear);
      expect(
        find.descendant(of: appearFinder, matching: find.byType(Opacity)),
        findsNothing,
      );
      expect(find.text('Instant'), findsOneWidget);
    });

    testWidgets(
        'MentionHoverTarget shows and hides immediately without animation under disableAnimations: true',
        (tester) async {
      await tester.pumpWidget(
        _wrap(
          disableAnimations: true,
          child: const MentionHoverTarget(
            displayName: 'Alice Doe',
            username: 'alice',
            animate: true,
            showDelay: Duration(milliseconds: 50),
            hideDelay: Duration(milliseconds: 50),
            child: Text('@alice'),
          ),
        ),
      );

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);

      await gesture.moveTo(tester.getCenter(find.text('@alice')));
      await tester.pump(const Duration(milliseconds: 60));

      expect(find.byType(MentionHoverCard), findsOneWidget);
      // Should not be stuck at opacity 0 waiting on a 160ms animation.
      final cardFade = find.ancestor(
        of: find.byType(MentionHoverCard),
        matching: find.byType(FadeTransition),
      );
      if (cardFade.evaluate().isNotEmpty) {
        final fade = tester.widget<FadeTransition>(cardFade.first);
        expect(fade.opacity.value, 1.0);
      }

      // Leaving should dismiss immediately after hideDelay with zero reverse delay.
      await gesture.moveTo(const Offset(1, 1));
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byType(MentionHoverCard), findsNothing);
    });

    testWidgets(
        'showForwardMessageDialog uses zero transition duration under disableAnimations: true',
        (tester) async {
      final message = ChatMessage(
        id: r'$m1',
        roomId: '!r1:example.org',
        senderId: '@alice:example.org',
        senderName: 'Alice',
        body: 'Hello world',
        timestampMs: 1700000000000,
        isOwn: false,
      );
      const rooms = [
        RoomSummary(
          id: '!r2:example.org',
          displayName: 'Design Team',
          lastMessage: 'Hi',
          isDirect: false,
          unreadCount: 0,
          isEncrypted: true,
          isAdminRoom: false,
          isPinned: false,
          memberCount: 4,
        ),
      ];

      await tester.pumpWidget(
        _wrap(
          disableAnimations: true,
          child: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () {
                showForwardMessageDialog(
                  context: context,
                  rooms: rooms,
                  message: message,
                  animate: true,
                );
              },
              child: const Text('Open Forward'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Forward'));
      await tester.pump();

      // Dialog should be rendered without any FadeTransition at 0.0 opacity.
      expect(find.text('Forward Message'), findsOneWidget);
      final fades = find.ancestor(
        of: find.text('Forward Message'),
        matching: find.byType(FadeTransition),
      );
      for (final elem in fades.evaluate()) {
        final ft = elem.widget as FadeTransition;
        expect(ft.opacity.value, 1.0);
      }
    });

    testWidgets(
        'MobileScaleTap honors in-app animationsEnabled: false even when OS animations are on',
        (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        _wrap(
          disableAnimations: false,
          child: MobileScaleTap(
            animationsEnabled: false,
            pressedScale: 0.90,
            onTap: () => tapped = true,
            child: const SizedBox(width: 80, height: 40, child: Text('TapMe')),
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('TapMe')),
      );
      await tester.pump(const Duration(milliseconds: 60));

      final scaleTransition = tester.widget<ScaleTransition>(
        find.descendant(
          of: find.byType(MobileScaleTap),
          matching: find.byType(ScaleTransition),
        ),
      );
      expect(scaleTransition.scale.value, 1.0);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
    });
  });

  group('BUG-A2-16: Animation lifecycle hygiene', () {
    testWidgets(
        'BriskJumpHighlight finishes its pulse fade-out smoothly if highlighted clears mid-pulse',
        (tester) async {
      Widget buildHighlight({required bool highlighted, int pulseKey = 0}) =>
          _wrap(
            disableAnimations: false,
            child: BriskJumpHighlight(
              highlighted: highlighted,
              pulseKey: pulseKey,
              child: const SizedBox(width: 120, height: 48, child: Text('Msg')),
            ),
          );

      await tester.pumpWidget(buildHighlight(highlighted: false));
      await tester.pumpWidget(buildHighlight(highlighted: true, pulseKey: 1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Peak during hold phase.
      final peakOpacity = tester.widget<Opacity>(
        find.descendant(
          of: find.byType(BriskJumpHighlight),
          matching: find.byType(Opacity),
        ),
      );
      expect(peakOpacity.opacity, greaterThan(0.95));

      // External timer clears highlighted mid-pulse.
      await tester.pumpWidget(buildHighlight(highlighted: false, pulseKey: 1));
      await tester.pump(const Duration(milliseconds: 16));

      // Must NOT snap off abruptly; overlay should still be visible and fading out.
      final afterClearFinder = find.descendant(
        of: find.byType(BriskJumpHighlight),
        matching: find.byType(Opacity),
      );
      expect(afterClearFinder, findsOneWidget);
      expect(tester.widget<Opacity>(afterClearFinder).opacity, greaterThan(0.5));

      // Settles cleanly to 0 after full 650ms pulse completes.
      await tester.pump(const Duration(milliseconds: 500));
      expect(afterClearFinder, findsNothing);
    });

    testWidgets(
        'MobileEdgeSwipeBack resets _completing if disabled/cancelled mid-commit',
        (tester) async {
      var backCount = 0;
      Widget buildSwipe({required bool enabled}) => _wrap(
            disableAnimations: false,
            child: SizedBox(
              width: 400,
              height: 600,
              child: MobileEdgeSwipeBack(
                enabled: enabled,
                onBack: () => backCount++,
                child: const ColoredBox(color: Colors.blue),
              ),
            ),
          );

      await tester.pumpWidget(buildSwipe(enabled: true));

      // Start an edge swipe past the commit threshold (35% of 400 = 140px).
      final topLeft = tester.getTopLeft(find.byType(MobileEdgeSwipeBack));
      final gesture = await tester.startGesture(topLeft + const Offset(8, 200));
      await gesture.moveBy(const Offset(200, 0));
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 40));

      // Interrupt mid-commit by disabling the swipe wrapper.
      await tester.pumpWidget(buildSwipe(enabled: false));
      await tester.pump(const Duration(milliseconds: 250));
      expect(backCount, 0);

      // Re-enable and verify subsequent edge swipe commits normally (not stuck).
      await tester.pumpWidget(buildSwipe(enabled: true));
      final gesture2 = await tester.startGesture(topLeft + const Offset(8, 200));
      await gesture2.moveBy(const Offset(200, 0));
      await tester.pump();
      await gesture2.up();
      await tester.pumpAndSettle();
      expect(backCount, 1);
    });
  });

  group('BUG-A2-22 slice: MediaSendDialog IME composing guard', () {
    testWidgets(
        'pressing Enter during active IME composition does not submit MediaSendDialog',
        (tester) async {
      MediaSendResult? dialogResult;
      final draft = const MediaDraftItem(
        path: '/tmp/nonexistent_test_doc.pdf',
        filename: 'report.pdf',
        mimeType: 'application/pdf',
        isImage: false,
        isVideo: false,
      );

      await tester.pumpWidget(
        _wrap(
          disableAnimations: true,
          child: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                dialogResult = await showMediaSendDialog(
                  context,
                  items: [draft],
                );
              },
              child: const Text('Open Media'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Media'));
      await tester.pumpAndSettle();

      final textFieldFinder = find.byType(TextField);
      expect(textFieldFinder, findsOneWidget);
      final textField = tester.widget<TextField>(textFieldFinder);
      final controller = textField.controller!;

      // Simulate active IME composition (valid, non-collapsed composing range).
      controller.value = const TextEditingValue(
        text: 'سلام',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 0, end: 4),
      );
      await tester.pump();

      // Press Enter while IME is composing: must NOT send/close dialog.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(dialogResult, isNull);
      expect(find.byType(TextField), findsOneWidget);

      // Commit composition (empty/collapsed composing range), then press Enter.
      controller.value = const TextEditingValue(
        text: 'سلام',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange.empty,
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(dialogResult, isNotNull);
      expect(dialogResult!.caption, 'سلام');
    });
  });
}

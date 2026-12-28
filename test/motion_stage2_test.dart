import 'dart:io';

import 'package:brisk/services/models.dart';
import 'package:brisk/ui/design/design_system.dart';
import 'package:brisk/ui/mobile/mobile_motion.dart';
import 'package:brisk/ui/widgets/brisk_icons.dart';
import 'package:brisk/ui/widgets/brisk_toast.dart';
import 'package:brisk/ui/widgets/motion.dart';
import 'package:flutter/material.dart';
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
      ],
    ),
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  tearDown(() {
    BriskToast.dismiss();
  });

  group('BriskMotion.isEnabled', () {
    testWidgets('checks both MediaQuery.disableAnimations and settingEnabled',
        (tester) async {
      bool? enabledWithDefault;
      bool? enabledWithSettingOff;
      bool? enabledUnderReducedMotion;
      bool? enabledBothOff;

      await tester.pumpWidget(
        _wrap(
          disableAnimations: false,
          child: Builder(
            builder: (context) {
              enabledWithDefault = BriskMotion.isEnabled(context);
              enabledWithSettingOff = BriskMotion.isEnabled(
                context,
                settingEnabled: false,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      await tester.pumpWidget(
        _wrap(
          disableAnimations: true,
          child: Builder(
            builder: (context) {
              enabledUnderReducedMotion = BriskMotion.isEnabled(context);
              enabledBothOff = BriskMotion.isEnabled(
                context,
                settingEnabled: false,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(enabledWithDefault, isTrue);
      expect(enabledWithSettingOff, isFalse);
      expect(enabledUnderReducedMotion, isFalse);
      expect(enabledBothOff, isFalse);
    });
  });

  group('BriskDeliveryTick', () {
    testWidgets('transitions sending -> sent -> read -> failed in normal motion',
        (tester) async {
      Widget buildTick(DeliveryStatus status) => _wrap(
            disableAnimations: false,
            child: BriskDeliveryTick(status: status, size: 16),
          );

      await tester.pumpWidget(buildTick(DeliveryStatus.sending));
      expect(find.byType(BriskDeliveryTick), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);

      for (final next in [
        DeliveryStatus.sent,
        DeliveryStatus.read,
        DeliveryStatus.failed,
      ]) {
        await tester.pumpWidget(buildTick(next));
        // Mid-flight at 90ms (halfway through 180ms transition)
        await tester.pump(const Duration(milliseconds: 90));
        expect(find.byType(BriskDeliveryTick), findsOneWidget);
        expect(tester.takeException(), isNull);
        // Settle cleanly
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('snaps instantly under reduce-motion', (tester) async {
      Widget buildTick(DeliveryStatus status) => _wrap(
            disableAnimations: true,
            child: BriskDeliveryTick(status: status, size: 16),
          );

      await tester.pumpWidget(buildTick(DeliveryStatus.sending));
      for (final next in [
        DeliveryStatus.sent,
        DeliveryStatus.read,
        DeliveryStatus.failed,
      ]) {
        await tester.pumpWidget(buildTick(next));
        // Under reduced motion there is no AnimatedBuilder wrapper in build().
        final tickFinder = find.byType(BriskDeliveryTick);
        expect(
          find.descendant(
            of: tickFinder,
            matching: find.byType(AnimatedBuilder),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('BriskJumpHighlight', () {
    testWidgets('animates and settles cleanly over 650ms', (tester) async {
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
      expect(find.byType(Opacity), findsNothing);

      await tester.pumpWidget(buildHighlight(highlighted: true, pulseKey: 1));
      await tester.pump();
      // Peak during hold phase (~200ms)
      await tester.pump(const Duration(milliseconds: 200));
      final holdOpacity = tester.widget<Opacity>(
        find.descendant(
          of: find.byType(BriskJumpHighlight),
          matching: find.byType(Opacity),
        ),
      );
      expect(holdOpacity.opacity, greaterThan(0.95));

      // Fade out and settle cleanly at 650ms
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.descendant(
          of: find.byType(BriskJumpHighlight),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders static subtle accent border under reduce-motion',
        (tester) async {
      await tester.pumpWidget(
        _wrap(
          disableAnimations: true,
          child: const BriskJumpHighlight(
            highlighted: true,
            child: SizedBox(width: 120, height: 48, child: Text('Msg')),
          ),
        ),
      );

      final highlightFinder = find.byType(BriskJumpHighlight);
      expect(
        find.descendant(
          of: highlightFinder,
          matching: find.byType(AnimatedBuilder),
        ),
        findsNothing,
      );

      final decorated = tester.widget<DecoratedBox>(
        find.descendant(
          of: highlightFinder,
          matching: find.byType(DecoratedBox),
        ),
      );
      final decoration = decorated.decoration as BoxDecoration;
      expect(decoration.border, isNotNull);
      expect(decoration.color, isNull);

      // Clears cleanly when unhighlighted
      await tester.pumpWidget(
        _wrap(
          disableAnimations: true,
          child: const BriskJumpHighlight(
            highlighted: false,
            child: SizedBox(width: 120, height: 48, child: Text('Msg')),
          ),
        ),
      );
      expect(
        find.descendant(
          of: find.byType(BriskJumpHighlight),
          matching: find.byType(DecoratedBox),
        ),
        findsNothing,
      );
    });
  });

  group('Reduce-motion compliance', () {
    testWidgets('BriskToast shows instantly and leaves zero pending timers',
        (tester) async {
      await tester.pumpWidget(
        _wrap(
          disableAnimations: true,
          child: Builder(
            builder: (context) => GestureDetector(
              onTap: () => BriskToast.show(
                context,
                message: 'Saved',
                kind: BriskToastKind.success,
                duration: const Duration(milliseconds: 500),
              ),
              child: const Text('Show'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show'));
      await tester.pump();
      expect(find.text('Saved'), findsOneWidget);

      final fade = tester.widget<FadeTransition>(
        find.ancestor(
          of: find.text('Saved'),
          matching: find.byType(FadeTransition),
        ).first,
      );
      expect(fade.opacity.value, equals(1.0));

      final slide = tester.widget<SlideTransition>(
        find.ancestor(
          of: find.text('Saved'),
          matching: find.byType(SlideTransition),
        ).first,
      );
      expect(slide.position.value, equals(Offset.zero));

      // Dismiss cleanly (cancels timer and closes immediately under reduce-motion)
      BriskToast.dismiss();
      await tester.pump();
      expect(find.text('Saved'), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('MobileScaleTap skips spring scaling and has zero pending timers',
        (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        _wrap(
          disableAnimations: true,
          child: MobileScaleTap(
            onTap: () => tapped = true,
            child: const SizedBox(width: 80, height: 44, child: Text('TapMe')),
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('TapMe')),
      );
      await tester.pump();

      final scaleTransition = tester.widget<ScaleTransition>(
        find.descendant(
          of: find.byType(MobileScaleTap),
          matching: find.byType(ScaleTransition),
        ),
      );
      expect(scaleTransition.scale.value, equals(1.0));

      await gesture.up();
      await tester.pump();
      expect(tapped, isTrue);
      expect(scaleTransition.scale.value, equals(1.0));
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('BubbleEntrance, ReactionPop, SmoothWidthPanel, ScrollToBottomFab honor reduce-motion',
        (tester) async {
      await tester.pumpWidget(
        _wrap(
          disableAnimations: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const BubbleEntrance(
                enabled: true,
                child: Text('Bubble'),
              ),
              const ReactionPop(
                enabled: true,
                trigger: 1,
                child: Text('React'),
              ),
              const SmoothWidthPanel(
                isOpen: true,
                targetWidth: 100,
                child: Text('Panel'),
              ),
              ScrollToBottomFab(
                visible: true,
                onTap: () {},
              ),
            ],
          ),
        ),
      );

      expect(
        find.descendant(
          of: find.byType(BubbleEntrance),
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(ReactionPop),
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(SmoothWidthPanel),
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
        findsNothing,
      );

      final fabSlide = tester.widget<AnimatedSlide>(
        find.descendant(
          of: find.byType(ScrollToBottomFab),
          matching: find.byType(AnimatedSlide),
        ),
      );
      expect(fabSlide.duration, equals(Duration.zero));
    });
  });

  group('Zero BackdropFilter / blur guardrail', () {
    testWidgets('Stage 2 widgets emit zero BackdropFilter widgets',
        (tester) async {
      await tester.pumpWidget(
        _wrap(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const BriskGlassSurface(child: Text('Surface')),
              const BriskJumpHighlight(highlighted: true, child: Text('Jump')),
              const BriskDeliveryTick(status: DeliveryStatus.read),
              const BubbleEntrance(child: Text('Entrance')),
              const ReactionPop(child: Text('Reaction')),
              const PressScale(child: Text('Press')),
              const SizedBox(
                height: 40,
                child: SmoothWidthPanel(
                  isOpen: true,
                  targetWidth: 80,
                  child: Text('Side'),
                ),
              ),
              ScrollToBottomFab(visible: true, onTap: () {}),
              MobileScaleTap(onTap: () {}, child: const Text('Tap')),
            ],
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
    });

    test('Stage 2 owned files contain zero active BackdropFilter or ImageFilter.blur calls',
        () {
      const ownedFiles = [
        'lib/ui/widgets/motion.dart',
        'lib/ui/mobile/mobile_motion.dart',
        'lib/ui/widgets/brisk_icons.dart',
        'lib/ui/widgets/brisk_toast.dart',
        'lib/ui/shell_screen.dart',
        'lib/ui/mobile/mobile_shell.dart',
        'lib/ui/chat_list_pane.dart',
        'lib/ui/mobile/mobile_chat_list_view.dart',
        'lib/ui/timeline_pane.dart',
        'lib/ui/mobile/mobile_timeline_view.dart',
        'lib/ui/message_bubble.dart',
        'lib/ui/widgets/expression_panel.dart',
      ];

      final violations = <String>[];
      for (final relPath in ownedFiles) {
        final file = File(relPath);
        expect(file.existsSync(), isTrue, reason: 'Missing $relPath');
        final lines = file.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final trimmed = lines[i].trimLeft();
          if (trimmed.startsWith('//')) continue;
          final codeOnly = trimmed.split('//').first;
          if (codeOnly.contains('BackdropFilter') ||
              codeOnly.contains('ImageFilter.blur')) {
            violations.add('$relPath:${i + 1}: $trimmed');
          }
        }
      }

      expect(violations, isEmpty, reason: violations.join('\n'));
    });
  });
}

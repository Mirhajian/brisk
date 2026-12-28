import 'package:brisk/core/theme.dart';
import 'package:brisk/ui/widgets/brisk_logo_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrapWithApp(
  Widget child, {
  bool disableAnimations = false,
}) {
  return MaterialApp(
    theme: BriskTheme.build(Brightness.light, BriskAccent.ocean),
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: child,
    ),
  );
}

void main() {
  testWidgets('isReady true on initial build renders child immediately with no overlay',
      (tester) async {
    await tester.pumpWidget(
      _wrapWithApp(
        const BriskLaunchLogoOverlay(
          isReady: true,
          child: Text('ready-child'),
        ),
      ),
    );

    expect(find.text('ready-child'), findsOneWidget);
    expect(find.byType(BriskLogoReveal), findsNothing);
    expect(find.text('Brisk'), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('isReady false -> true starts immediate 140ms fade without waiting for 720ms draw',
      (tester) async {
    final isReady = ValueNotifier<bool>(false);
    addTearDown(isReady.dispose);

    await tester.pumpWidget(
      _wrapWithApp(
        ValueListenableBuilder<bool>(
          valueListenable: isReady,
          builder: (_, ready, _) => BriskLaunchLogoOverlay(
            isReady: ready,
            child: const Text('home-content'),
          ),
        ),
      ),
    );

    expect(find.byType(BriskLogoReveal), findsOneWidget);
    expect(find.text('Brisk'), findsOneWidget);

    // Advance only 60ms into the 720ms draw, then mark startup ready.
    await tester.pump(const Duration(milliseconds: 60));
    isReady.value = true;
    await tester.pump();

    // Midway through fade-out, overlay is still dismissing.
    await tester.pump(const Duration(milliseconds: 70));
    expect(find.byType(BriskLogoReveal), findsOneWidget);

    // After 140ms fade completes (total ~200ms << 720ms), overlay is gone.
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(BriskLogoReveal), findsNothing);
    expect(find.text('home-content'), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('reduce-motion renders static progress 1.0 immediately with zero active ticker',
      (tester) async {
    await tester.pumpWidget(
      _wrapWithApp(
        const BriskLaunchLogoOverlay(
          isReady: false,
          child: Text('home-content'),
        ),
        disableAnimations: true,
      ),
    );

    final reveal = tester.widget<BriskLogoReveal>(find.byType(BriskLogoReveal));
    expect(reveal.progress, 1.0);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('enabled false renders static progress 1.0 immediately with zero active ticker',
      (tester) async {
    await tester.pumpWidget(
      _wrapWithApp(
        const BriskLaunchLogoOverlay(
          isReady: false,
          enabled: false,
          child: Text('home-content'),
        ),
      ),
    );

    final reveal = tester.widget<BriskLogoReveal>(find.byType(BriskLogoReveal));
    expect(reveal.progress, 1.0);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('Brisk wordmark has Material ancestor and no underline decoration',
      (tester) async {
    await tester.pumpWidget(
      _wrapWithApp(
        const BriskLaunchLogoOverlay(
          isReady: false,
          child: SizedBox.shrink(),
        ),
      ),
    );

    final wordFinder = find.text('Brisk');
    expect(wordFinder, findsOneWidget);

    final materialAncestor = find.ancestor(
      of: wordFinder,
      matching: find.byWidgetPredicate(
        (w) => w is Material && w.type == MaterialType.transparency,
      ),
    );
    expect(materialAncestor, findsOneWidget);

    final wordText = tester.widget<Text>(wordFinder);
    expect(wordText.style?.decoration, TextDecoration.none);
  });

  testWidgets('BriskLogoReveal paints cleanly across deterministic progress stops',
      (tester) async {
    for (final p in const [0.0, 0.25, 0.5, 0.85, 1.0]) {
      await tester.pumpWidget(
        _wrapWithApp(
          Center(
            child: BriskLogoReveal(progress: p, size: 120),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'progress=$p threw');
      expect(find.byType(BriskLogoReveal), findsOneWidget);
    }
  });
}

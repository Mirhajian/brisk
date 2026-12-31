import 'dart:math' as math;

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/design/design_system.dart';
import 'package:brisk/ui/first_login_preferences_screen.dart';
import 'package:brisk/ui/login_screen.dart';
import 'package:brisk/ui/onboarding_flow.dart';
import 'package:brisk/ui/settings/sections/appearance_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

double _channelLuminance(double c) =>
    c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _relativeLuminance(Color color) =>
    0.2126 * _channelLuminance(color.r) +
    0.7152 * _channelLuminance(color.g) +
    0.0722 * _channelLuminance(color.b);

double _contrastRatio(Color fg, Color bg) {
  final l1 = _relativeLuminance(fg);
  final l2 = _relativeLuminance(bg);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

AppController _makeController({
  String defaultHomeserverUrl = '',
  AppLanguage language = AppLanguage.en,
  BriskThemePreset preset = BriskThemePreset.dayCrisp,
}) {
  final ctrl = AppController(
    matrixService: FakeMatrixService(),
    secureStorage: InMemorySecureStorage(),
    defaultHomeserverUrl: defaultHomeserverUrl,
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
  );
  ctrl.authPhase = AuthPhase.loggedOut;
  if (language != ctrl.language) {
    ctrl.setLanguage(language);
  }
  if (preset != ctrl.themePreset) {
    ctrl.setThemePreset(preset);
  }
  return ctrl;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Item 6 & 7: Defaults, 8 themes × 6 accents WCAG AA+ contrast, and BriskTheme.build', () {
    test('defaults for fresh controller are Light Porcelain and daylight icon', () {
      final ctrl = AppController(
        matrixService: FakeMatrixService(),
        secureStorage: InMemorySecureStorage(),
      );
      addTearDown(ctrl.dispose);

      expect(ctrl.themePreset, BriskThemePreset.dayCrisp);
      expect(ctrl.brightness, Brightness.light);
      expect(ctrl.appIconStyle, 'daylight');
      expect(BriskThemePreset.values.length, 8);
      expect(BriskThemePreset.lightPresets.length, 4);
      expect(BriskThemePreset.darkPresets.length, 4);
    });

    test('all 8 BriskThemePreset × all 6 BriskAccent meet WCAG AA >= 4.5:1 contrast', () {
      for (final preset in BriskThemePreset.values) {
        expect(preset.labelFor(false), isNotEmpty);
        expect(preset.labelFor(true), isNotEmpty);

        for (final accent in BriskAccent.values) {
          final theme = BriskTheme.build(
            preset.brightness,
            accent,
            preset: preset,
          );
          final c = theme.extension<BriskColors>()!;
          final tag = '${preset.name} × ${accent.name}';

          final pairs = <(String, Color, Color)>[
            ('textPrimary on canvas', c.textPrimary, c.canvas),
            ('textPrimary on surface1', c.textPrimary, c.surface1),
            ('textPrimary on surface2', c.textPrimary, c.surface2),
            ('textPrimary on elevated', c.textPrimary, c.elevated),
            ('textPrimary on bubbleIncoming', c.textPrimary, c.bubbleIncoming),
            ('textSecondary on canvas', c.textSecondary, c.canvas),
            ('textSecondary on surface1', c.textSecondary, c.surface1),
            ('textSecondary on surface2', c.textSecondary, c.surface2),
            ('textSecondary on incomingQuoteBg', c.textSecondary, c.incomingQuoteBg),
            ('textMuted on canvas', c.textMuted, c.canvas),
            ('textMuted on surface1', c.textMuted, c.surface1),
            ('textMuted on surface2', c.textMuted, c.surface2),
            ('textMuted on surfaceHover', c.textMuted, c.surfaceHover),
            ('textMuted on surfaceSelected', c.textMuted, c.surfaceSelected),
            ('textMuted on elevated', c.textMuted, c.elevated),
            ('brandOnPrimary on brandPrimary', c.brandOnPrimary, c.brandPrimary),
            ('brandOnPrimary on brandPrimaryHover', c.brandOnPrimary, c.brandPrimaryHover),
            ('brandText on surface1', c.brandText, c.surface1),
            ('brandText on canvas', c.brandText, c.canvas),
            ('brandText on surfaceSelected', c.brandText, c.surfaceSelected),
            ('brandText on brandSubtle', c.brandText, c.brandSubtle),
            ('bubbleOutgoingText on bubbleOutgoing', c.bubbleOutgoingText, c.bubbleOutgoing),
            ('bubbleOutgoingMeta on bubbleOutgoing', c.bubbleOutgoingMeta, c.bubbleOutgoing),
            ('bubbleOutgoingRead on bubbleOutgoing', c.bubbleOutgoingRead, c.bubbleOutgoing),
            ('bubbleOutgoingText on bubbleOutgoingQuoteBg', c.bubbleOutgoingText, c.bubbleOutgoingQuoteBg),
            ('bubbleOutgoingMeta on bubbleOutgoingQuoteBg', c.bubbleOutgoingMeta, c.bubbleOutgoingQuoteBg),
            ('bubbleOutgoingRead on bubbleOutgoingQuoteBg', c.bubbleOutgoingRead, c.bubbleOutgoingQuoteBg),
            ('statusOnline on surface1', c.statusOnline, c.surface1),
            ('statusWarning on statusWarningSubtle', c.statusWarning, c.statusWarningSubtle),
            ('statusWarning on surface1', c.statusWarning, c.surface1),
            ('brandOnPrimary on statusDanger', c.brandOnPrimary, c.statusDanger),
            ('statusDangerText on surface1', c.statusDangerText, c.surface1),
            ('statusDangerText on statusDangerSubtle', c.statusDangerText, c.statusDangerSubtle),
          ];

          for (final (name, fg, bg) in pairs) {
            final ratio = _contrastRatio(fg, bg);
            expect(
              ratio,
              greaterThanOrEqualTo(4.5),
              reason: '$tag "$name" contrast ${ratio.toStringAsFixed(2)}:1 < 4.5:1',
            );
          }
        }
      }
    });

    test('BriskTheme.build genuinely changes colors across all 8 presets and all 6 accents', () {
      // Every preset has a distinct canvas color.
      final canvases = BriskThemePreset.values
          .map(
            (p) => BriskTheme.build(p.brightness, BriskAccent.azure, preset: p)
                .extension<BriskColors>()!
                .canvas,
          )
          .toSet();
      expect(canvases.length, 8);

      // Every accent produces distinct brandPrimary & bubbleOutgoing in Light and Dark.
      for (final preset in const [
        BriskThemePreset.dayCrisp,
        BriskThemePreset.daySage,
        BriskThemePreset.nightBlue,
        BriskThemePreset.nightEspresso,
      ]) {
        final primaries = BriskAccent.values
            .map(
              (a) => BriskTheme.build(preset.brightness, a, preset: preset)
                  .extension<BriskColors>()!
                  .brandPrimary,
            )
            .toSet();
        final bubbles = BriskAccent.values
            .map(
              (a) => BriskTheme.build(preset.brightness, a, preset: preset)
                  .extension<BriskColors>()!
                  .bubbleOutgoing,
            )
            .toSet();
        final selectedFills = BriskAccent.values
            .map(
              (a) => BriskTheme.build(preset.brightness, a, preset: preset)
                  .extension<BriskColors>()!
                  .surfaceSelected,
            )
            .toSet();
        expect(primaries.length, BriskAccent.values.length);
        expect(bubbles.length, BriskAccent.values.length);
        expect(selectedFills.length, BriskAccent.values.length);
      }
    });

    testWidgets('AppearanceSettingsSection renders all 8 themes and keeps outgoing physically right in EN & FA',
        (tester) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final spec in const [
        (AppLanguage.en, BriskThemePreset.daySage),
        (AppLanguage.fa, BriskThemePreset.nightForest),
        (AppLanguage.fa, BriskThemePreset.dayLavender),
        (AppLanguage.en, BriskThemePreset.nightEspresso),
      ]) {
        final ctrl = _makeController(language: spec.$1, preset: spec.$2);
        addTearDown(ctrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(
              spec.$2.brightness,
              ctrl.accent,
              preset: spec.$2,
            ),
            home: Directionality(
              textDirection: ctrl.strings.direction,
              child: Scaffold(
                body: SingleChildScrollView(
                  child: AppearanceSettingsSection(
                    controller: ctrl,
                    onShowToast: (_, {isError = false}) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        for (final preset in BriskThemePreset.values) {
          expect(find.byKey(ValueKey('theme-preset-${preset.name}')), findsOneWidget);
        }

        final incomingRect =
            tester.getRect(find.byKey(const ValueKey('appearance-preview-incoming')));
        final outgoingRect =
            tester.getRect(find.byKey(const ValueKey('appearance-preview-outgoing')));
        expect(
          outgoingRect.right,
          greaterThan(incomingRect.right),
          reason: 'Outgoing bubble must stay physically on the right (${spec.$1.name}, ${spec.$2.name})',
        );
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('Item 4: Onboarding redesign — one CTA, reduce-motion, light/dark, EN/FA, mobile/desktop', () {
    testWidgets('shows ONE forward CTA with zero duplicate arrow buttons and completes across 3 chapters',
        (tester) async {
      tester.view.physicalSize = const Size(1100, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var completed = 0;
      final ctrl = _makeController(preset: BriskThemePreset.dayCrisp);
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(
            Brightness.light,
            ctrl.accent,
            preset: ctrl.themePreset,
          ),
          home: OnboardingFlow(
            controller: ctrl,
            onComplete: () => completed++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Zero literal arrow hints and zero duplicate arrow nav icons.
      expect(find.text('←  →'), findsNothing);
      expect(find.byIcon(LucideIcons.arrowLeft), findsNothing);
      expect(find.byIcon(LucideIcons.arrowRight), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);

      // Slide 1 -> Slide 2
      expect(find.text('Brisk'), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding-back-btn')), findsNothing);
      expect(find.text('Continue'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('onboarding-primary-cta')));
      await tester.pumpAndSettle();

      // Slide 2 -> Slide 3
      expect(find.text('Private by default'), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding-back-btn')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('onboarding-primary-cta')));
      await tester.pumpAndSettle();

      // Slide 3 -> Complete
      expect(find.text('Calls on every device'), findsOneWidget);
      expect(find.text('Get started'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('onboarding-primary-cta')));
      await tester.pumpAndSettle();
      expect(completed, 1);
    });

    testWidgets('honors MediaQuery(disableAnimations: true) across mobile/desktop, light/dark, EN/FA',
        (tester) async {
      for (final spec in const [
        (Size(390, 844), BriskThemePreset.dayCrisp, AppLanguage.en),
        (Size(390, 844), BriskThemePreset.nightBlue, AppLanguage.fa),
        (Size(1024, 700), BriskThemePreset.daySage, AppLanguage.fa),
        (Size(1024, 700), BriskThemePreset.nightEspresso, AppLanguage.en),
      ]) {
        tester.view.physicalSize = spec.$1;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ctrl = _makeController(language: spec.$3, preset: spec.$2);
        addTearDown(ctrl.dispose);

        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(size: spec.$1, disableAnimations: true),
            child: MaterialApp(
              theme: BriskTheme.build(
                spec.$2.brightness,
                ctrl.accent,
                preset: spec.$2,
              ),
              home: OnboardingFlow(
                controller: ctrl,
                onComplete: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('onboarding-primary-cta')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('onboarding-primary-cta')));
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('Item 3: Dedicated Add Account screen & never showing onboarding when any account exists', () {
    const existingSession = SessionInfo(
      homeserverUrl: 'https://chat.example.org',
      userId: '@alex:example.org',
      deviceId: 'DEV01',
      accessToken: 'tok_1',
      serverName: 'example.org',
    );

    testWidgets('Add Account shows Back to <current account> at top, NO Overview, and NEVER onboarding',
        (tester) async {
      SharedPreferences.setMockInitialValues({kOnboardingSeenPrefKey: false});
      tester.view.physicalSize = const Size(960, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final ctrl = _makeController();
      ctrl.session = existingSession;
      ctrl.accounts = const [existingSession];
      ctrl.myProfile = const MyProfile(
        userId: '@alex:example.org',
        displayName: 'Alex Carter',
      );
      ctrl.isAddingAccount = true;
      ctrl.authPhase = AuthPhase.loggedOut;
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.light, ctrl.accent),
          home: LoginScreen(
            controller: ctrl,
            initialShowOnboarding: true, // Must STILL be ignored when an account exists!
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OnboardingFlow), findsNothing);
      expect(find.text('Overview'), findsNothing);
      expect(find.text('مرور'), findsNothing);
      expect(find.text('Add another account'), findsOneWidget);
      expect(find.text('Back to Alex Carter'), findsOneWidget);

      // Prefills clean host from current account.
      final serverField = tester.widget<TextField>(
        find.byKey(const ValueKey('login-server-field')),
      );
      expect(serverField.controller?.text, 'chat.example.org');
      expect(find.text('https:// is added automatically'), findsOneWidget);

      // Back button sits above the auth form card.
      final backRect = tester.getRect(find.byKey(const ValueKey('add-account-back-btn')));
      final titleRect = tester.getRect(find.text('Add another account'));
      expect(backRect.bottom, lessThan(titleRect.top));

      // Tapping Back invokes cancelAddAccount().
      await tester.tap(find.byKey(const ValueKey('add-account-back-btn')));
      await tester.pumpAndSettle();
      expect(ctrl.isAddingAccount, isFalse);
    });

    testWidgets('NEVER shows onboarding or Overview whenever accounts list is non-empty',
        (tester) async {
      SharedPreferences.setMockInitialValues({kOnboardingSeenPrefKey: false});
      final ctrl = _makeController();
      ctrl.accounts = const [existingSession];
      ctrl.authPhase = AuthPhase.loggedOut;
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.light, ctrl.accent),
          home: LoginScreen(
            controller: ctrl,
            initialShowOnboarding: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OnboardingFlow), findsNothing);
      expect(find.text('Overview'), findsNothing);
    });

    testWidgets('Forgot password helper opens honest homeserver-recovery explanation',
        (tester) async {
      final ctrl = _makeController();
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.light, ctrl.accent),
          home: LoginScreen(
            controller: ctrl,
            initialShowOnboarding: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('login-forgot-password-btn')));
      await tester.pumpAndSettle();

      expect(find.text('Resetting your password'), findsOneWidget);
      expect(find.textContaining('homeserver administrator'), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(find.text('Resetting your password'), findsNothing);
    });
  });

  group('Item 5: FirstLoginPreferencesScreen — live updates, Skip & Continue', () {
    testWidgets('updates language, theme, and notifications live and completes on Continue',
        (tester) async {
      tester.view.physicalSize = const Size(1024, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final ctrl = _makeController();
      ctrl.showFirstLoginPreferences = true;
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        ListenableBuilder(
          listenable: ctrl,
          builder: (context, _) => MaterialApp(
            theme: BriskTheme.build(
              ctrl.themePreset.brightness,
              ctrl.accent,
              preset: ctrl.themePreset,
            ),
            home: FirstLoginPreferencesScreen(controller: ctrl),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Make Brisk yours'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      // Switch to Persian live
      await tester.tap(find.byKey(const ValueKey('first-login-lang-fa')));
      await tester.pumpAndSettle();
      expect(ctrl.language, AppLanguage.fa);
      expect(find.text('بی\u200cریسک را به سلیقه خود تنظیم کنید'), findsOneWidget);

      // Switch to Botanical Sage theme live
      await tester.tap(find.byKey(const ValueKey('first-login-theme-daySage')));
      await tester.pumpAndSettle();
      expect(ctrl.themePreset, BriskThemePreset.daySage);

      // Toggle notifications off live
      expect(ctrl.notificationsEnabled, isTrue);
      await tester.tap(find.byKey(const ValueKey('first-login-notifications-switch')));
      await tester.pumpAndSettle();
      expect(ctrl.notificationsEnabled, isFalse);

      // Continue completes first-login preferences
      await tester.tap(find.byKey(const ValueKey('first-login-prefs-continue')));
      await tester.pumpAndSettle();
      expect(ctrl.showFirstLoginPreferences, isFalse);
    });

    testWidgets('mobile layout supports Skip and honors reduce-motion without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final ctrl = _makeController();
      ctrl.showFirstLoginPreferences = true;
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(390, 844), disableAnimations: true),
          child: MaterialApp(
            theme: BriskTheme.build(Brightness.light, ctrl.accent),
            home: FirstLoginPreferencesScreen(controller: ctrl),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('first-login-prefs-skip')));
      await tester.pump();
      expect(ctrl.showFirstLoginPreferences, isFalse);
    });
  });
}

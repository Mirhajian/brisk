import 'dart:io';

import 'package:brisk/core/app_version.dart';
import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/app_update_service.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/settings/sections/about_section.dart';
import 'package:brisk/ui/widgets/update_banner.dart';
import 'package:brisk/ui/widgets/update_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

AppUpdateInfo _sampleUpdate({
  String version = '1.4.0',
  int sizeBytes = 48 * 1024 * 1024,
  String notes = '''
## Highlights
- **Faster startup** across desktop and Android
- Improved `SHA-256` verification feedback

### Fixes
- Fixed scroll position after switching rooms
''',
}) {
  return AppUpdateInfo(
    version: version,
    tagName: 'v$version',
    releaseNotes: notes,
    htmlUrl: 'https://github.com/example/brisk/releases/tag/v$version',
    publishedAt: DateTime(2026, 12, 20),
    asset: UpdateAsset(
      name: 'Brisk-$version.dmg',
      downloadUrl: 'https://example.org/Brisk-$version.dmg',
      sizeBytes: sizeBytes,
    ),
    checksumAsset: UpdateAsset(
      name: 'Brisk-$version.dmg.sha256',
      downloadUrl: 'https://example.org/Brisk-$version.dmg.sha256',
      sizeBytes: 96,
    ),
  );
}

Widget _wrap({
  required Widget child,
  bool dark = false,
  bool isPersian = false,
  bool disableAnimations = false,
  double width = 800,
  double height = 700,
}) {
  final theme = BriskTheme.build(
    dark ? Brightness.dark : Brightness.light,
    BriskAccent.azure,
  );
  return MaterialApp(
    theme: theme,
    home: MediaQuery(
      data: MediaQueryData(
        size: Size(width, height),
        disableAnimations: disableAnimations,
      ),
      child: Directionality(
        textDirection: isPersian ? TextDirection.rtl : TextDirection.ltr,
        child: Scaffold(
          body: SizedBox(
            width: width,
            child: SingleChildScrollView(child: child),
          ),
        ),
      ),
    ),
  );
}

Future<AppController> _makeController({
  AppLanguage language = AppLanguage.en,
}) async {
  final ctrl = AppController(
    matrixService: FakeMatrixService(),
    secureStorage: InMemorySecureStorage(),
    storePathResolver: () async =>
        '${Directory.systemTemp.path}/brisk_update_ui_test',
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
  );
  if (language == AppLanguage.fa) {
    ctrl.toggleLanguage();
  }
  await ctrl.login(
    homeserverUrl: 'https://example.org',
    username: 'alice',
    password: 'pw',
  );
  return ctrl;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Formatters', () {
    test('formats bytes, versions, progress, and last checked in EN & FA', () {
      expect(formatUpdateBytes(48 * 1024 * 1024, isPersian: false), '48.0 MB');
      expect(formatUpdateBytes(48 * 1024 * 1024, isPersian: true), '۴۸.۰ MB');
      expect(formatUpdateBytes(512 * 1024, isPersian: false), '512 KB');
      expect(formatUpdateVersion('v1.4.0', isPersian: false), 'v1.4.0');
      expect(formatUpdateVersion('1.4.0', isPersian: true), 'v۱.۴.۰');
      expect(
        formatUpdateProgressLine(
          progress: 0.258,
          receivedBytes: (12.4 * 1024 * 1024).round(),
          totalBytes: 48 * 1024 * 1024,
          isPersian: false,
        ),
        '26% · 12.4 / 48.0 MB',
      );
      expect(
        formatUpdateProgressLine(
          progress: 0.5,
          receivedBytes: 24 * 1024 * 1024,
          totalBytes: 48 * 1024 * 1024,
          isPersian: true,
        ),
        '۵۰% · ۲۴.۰ / ۴۸.۰ MB',
      );
      expect(
        formatUpdateLastChecked(null, isPersian: false),
        'Never checked',
      );
      expect(
        formatUpdateLastChecked(
          DateTime(2026, 12, 28, 12, 0),
          now: DateTime(2026, 12, 28, 12, 5),
          isPersian: true,
        ),
        '۵ دقیقه پیش',
      );
    });
  });

  group('BriskUpdateBanner', () {
    testWidgets('is hidden when showBanner is false', (tester) async {
      final service = AppUpdateService()
        ..setTestState(
          status: UpdateStatus.available,
          availableUpdate: _sampleUpdate(),
          bannerDismissed: true,
        );
      addTearDown(service.dispose);

      await tester.pumpWidget(
        _wrap(child: BriskUpdateBanner(service: service, isPersian: false)),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('is available'), findsNothing);
    });

    testWidgets('renders available state in EN and dismisses cleanly',
        (tester) async {
      final service = AppUpdateService()
        ..setTestState(
          status: UpdateStatus.available,
          availableUpdate: _sampleUpdate(),
          bannerDismissed: false,
        );
      addTearDown(service.dispose);

      await tester.pumpWidget(
        _wrap(child: BriskUpdateBanner(service: service, isPersian: false)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Brisk v1.4.0 is available'), findsOneWidget);
      expect(find.text("What's new"), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      await tester.tap(find.byTooltip('Dismiss'));
      await tester.pumpAndSettle();

      expect(service.bannerDismissed, isTrue);
      expect(find.text('Brisk v1.4.0 is available'), findsNothing);
    });

    testWidgets('renders downloading state with Persian digits and Cancel',
        (tester) async {
      final service = AppUpdateService()
        ..setTestState(
          status: UpdateStatus.downloading,
          availableUpdate: _sampleUpdate(),
          downloadProgress: 0.258,
          receivedBytes: (12.4 * 1024 * 1024).round(),
          totalBytes: 48 * 1024 * 1024,
        );
      addTearDown(service.dispose);

      await tester.pumpWidget(
        _wrap(
          isPersian: true,
          child: BriskUpdateBanner(service: service, isPersian: true),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('در حال دانلود بی‌ریسک v۱.۴.۰'), findsOneWidget);
      expect(find.text('۲۶% · ۱۲.۴ / ۴۸.۰ MB'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('لغو'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('renders verifying state honoring reduce-motion',
        (tester) async {
      final service = AppUpdateService()
        ..setTestState(
          status: UpdateStatus.verifying,
          availableUpdate: _sampleUpdate(),
        );
      addTearDown(service.dispose);

      await tester.pumpWidget(
        _wrap(
          disableAnimations: true,
          child: BriskUpdateBanner(service: service, isPersian: false),
        ),
      );
      await tester.pump();

      expect(find.text('Verifying download integrity…'), findsOneWidget);
      // Reduced motion keeps verifying indicator calm (no spinning loader).
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('renders readyToInstall desktop and Android copy',
        (tester) async {
      final desktopService = AppUpdateService(
        platformOverride: UpdatePlatform.macos,
      )..setTestState(
          status: UpdateStatus.readyToInstall,
          availableUpdate: _sampleUpdate(),
          checksumVerified: true,
        );
      addTearDown(desktopService.dispose);

      await tester.pumpWidget(
        _wrap(
          dark: true,
          child: BriskUpdateBanner(service: desktopService, isPersian: false),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Brisk v1.4.0 is ready — Restart to install'),
        findsOneWidget,
      );
      expect(find.text('Restart & update'), findsOneWidget);

      final androidService = AppUpdateService(
        platformOverride: UpdatePlatform.android,
      )..setTestState(
          status: UpdateStatus.readyToInstall,
          availableUpdate: _sampleUpdate(),
          checksumVerified: true,
        );
      addTearDown(androidService.dispose);

      await tester.pumpWidget(
        _wrap(
          dark: true,
          child: BriskUpdateBanner(service: androidService, isPersian: false),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Brisk v1.4.0 is ready — Tap to install'),
        findsOneWidget,
      );
      expect(find.text('Install update'), findsOneWidget);
    });

    testWidgets('no overflow on narrow 360px mobile in EN and FA RTL',
        (tester) async {
      final service = AppUpdateService();
      addTearDown(service.dispose);

      for (final isPersian in [false, true]) {
        for (final status in [
          UpdateStatus.available,
          UpdateStatus.downloading,
          UpdateStatus.verifying,
          UpdateStatus.readyToInstall,
        ]) {
          service.setTestState(
            status: status,
            availableUpdate: _sampleUpdate(),
            downloadProgress: 0.42,
            receivedBytes: 20 * 1024 * 1024,
            totalBytes: 48 * 1024 * 1024,
            checksumVerified: status == UpdateStatus.readyToInstall,
          );
          await tester.pumpWidget(
            _wrap(
              width: 360,
              height: 640,
              isPersian: isPersian,
              child: BriskUpdateBanner(
                service: service,
                isPersian: isPersian,
                margin: const EdgeInsets.all(12),
              ),
            ),
          );
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow for status=$status isPersian=$isPersian at 360px',
          );
          expect(find.byType(BackdropFilter), findsNothing);
        }
      }
    });
  });

  group('BriskUpdateDialog', () {
    testWidgets(
        'renders version transition, SHA-256 badge, clean release notes, and skip action',
        (tester) async {
      final service = AppUpdateService(
        platformOverride: UpdatePlatform.macos,
      )..setTestState(
          status: UpdateStatus.readyToInstall,
          availableUpdate: _sampleUpdate(),
          checksumVerified: true,
        );
      addTearDown(service.dispose);

      await tester.pumpWidget(
        _wrap(
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => showBriskUpdateDialog(
                context,
                service: service,
                isPersian: false,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Software Update'), findsOneWidget);
      expect(find.text('v$kBriskAppVersionName → v1.4.0'), findsOneWidget);
      expect(find.text('SHA-256 verified'), findsOneWidget);
      expect(find.text('48.0 MB'), findsOneWidget);
      // Markdown stripped cleanly.
      expect(find.text('Highlights'), findsOneWidget);
      expect(
        find.text('Faster startup across desktop and Android'),
        findsOneWidget,
      );
      expect(find.textContaining('##'), findsNothing);
      expect(find.textContaining('**'), findsNothing);
      expect(find.text('Restart & install'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      await tester.tap(find.text('Skip this version'));
      await tester.pumpAndSettle();

      expect(service.skippedVersion, '1.4.0');
      expect(find.text('Software Update'), findsNothing);
    });

    testWidgets('renders inline error well on UpdateStatus.error',
        (tester) async {
      final service = AppUpdateService()
        ..setTestState(
          status: UpdateStatus.error,
          availableUpdate: _sampleUpdate(),
          errorMessage: 'Checksum mismatch detected.',
        );
      addTearDown(service.dispose);

      await tester.pumpWidget(
        _wrap(
          isPersian: true,
          child: BriskUpdateDialog(service: service, isPersian: true),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('به‌روزرسانی نرم‌افزار'), findsOneWidget);
      expect(find.text('Checksum mismatch detected.'), findsOneWidget);
      expect(find.text('تلاش مجدد'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
    });
  });

  group('AboutSettingsSection', () {
    testWidgets('shows kBriskAppVersion and Software updates across states',
        (tester) async {
      final controller = await _makeController();
      addTearDown(controller.dispose);
      final service = AppUpdateService(
        platformOverride: UpdatePlatform.macos,
      )..setTestState(
          status: UpdateStatus.upToDate,
          lastCheckedAt: DateTime.now(),
        );
      addTearDown(service.dispose);

      await tester.pumpWidget(
        _wrap(
          width: 720,
          height: 1200,
          child: AboutSettingsSection(
            controller: controller,
            updateService: service,
            onShowToast: (_, {isError = false}) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('v$kBriskAppVersion'), findsOneWidget);
      expect(find.text('Software updates'), findsOneWidget);
      expect(find.text('Up to date'), findsOneWidget);
      expect(find.text('Check for updates'), findsOneWidget);
      expect(find.text('Check automatically'), findsOneWidget);
      expect(find.text('Download automatically'), findsOneWidget);

      // Toggle auto-download setting (default is false -> true).
      await tester.tap(find.text('Download automatically'));
      await tester.pumpAndSettle();
      expect(service.autoDownloadEnabled, isTrue);

      // Switch to available.
      service.setTestState(
        status: UpdateStatus.available,
        availableUpdate: _sampleUpdate(),
      );
      await tester.pumpAndSettle();
      expect(find.text('Update available'), findsOneWidget);
      expect(find.text('Brisk v1.4.0 is available'), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
      expect(find.text("What's new"), findsOneWidget);

      // Switch to readyToInstall.
      service.setTestState(
        status: UpdateStatus.readyToInstall,
        availableUpdate: _sampleUpdate(),
        checksumVerified: true,
      );
      await tester.pumpAndSettle();
      expect(find.text('Ready to install'), findsOneWidget);
      expect(find.text('Restart & install'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
    });
  });
}

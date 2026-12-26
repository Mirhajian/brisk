import 'package:brisk/core/localization.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/ui/lock_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestHarness {
  _TestHarness({
    this._biometricsAvailable = true,
    this._authResult = true,
  }) {
    now = DateTime.utc(2026, 12, 25, 12, 0, 0);
    service = _createService();
  }

  final Map<String, String> store = {};
  final bool _biometricsAvailable;
  bool _authResult;
  int authCalls = 0;
  late DateTime now;
  late AppLockService service;

  AppLockService _createService() => AppLockService(
        read: (key) async => store[key],
        write: (key, value) async => store[key] = value,
        delete: (key) async => store.remove(key),
        canEvaluateBiometrics: () async => _biometricsAvailable,
        authenticateBiometrics: (reason) async {
          authCalls += 1;
          return _authResult;
        },
        now: () => now,
      );

  AppLockService createRestartedService() => _createService();
}

void main() {
  group('AppLockService', () {
    test('initializes disabled with safe defaults', () async {
      final harness = _TestHarness(biometricsAvailable: false);
      await harness.service.initialize();

      expect(harness.service.isEnabled, isFalse);
      expect(harness.service.isLocked, isFalse);
      expect(harness.service.useTouchId, isFalse);
      expect(harness.service.biometricsAvailable, isFalse);
      expect(harness.service.hideNotificationsWhenLocked, isTrue);
      expect(harness.service.autoLockMinutes, 5);
    });

    test('enables passcode, verifies right and wrong attempts, and persists',
        () async {
      final harness = _TestHarness();
      await harness.service.initialize();

      await harness.service.setPasscode('4829');
      expect(harness.service.isEnabled, isTrue);
      expect(harness.service.isLocked, isFalse);

      expect(await harness.service.verifyPasscode('0000'), isFalse);
      expect(await harness.service.verifyPasscode('48290'), isFalse);
      expect(await harness.service.verifyPasscode(''), isFalse);
      expect(await harness.service.verifyPasscode('4829'), isTrue);

      // Restarting the app with a stored passcode starts locked.
      final restarted = harness.createRestartedService();
      await restarted.initialize();
      expect(restarted.isEnabled, isTrue);
      expect(restarted.isLocked, isTrue);
      expect(await restarted.verifyPasscode('4829'), isTrue);
    });

    test('rejects empty passcode', () async {
      final harness = _TestHarness();
      await harness.service.initialize();

      expect(
        () => harness.service.setPasscode(''),
        throwsA(isA<ArgumentError>()),
      );
      expect(harness.service.isEnabled, isFalse);
    });

    test('locks and unlocks with passcode', () async {
      final harness = _TestHarness();
      await harness.service.initialize();
      await harness.service.setPasscode('secret-pin');

      harness.service.lockNow();
      expect(harness.service.isLocked, isTrue);

      expect(await harness.service.unlockWithPasscode('wrong'), isFalse);
      expect(harness.service.isLocked, isTrue);

      expect(await harness.service.unlockWithPasscode('secret-pin'), isTrue);
      expect(harness.service.isLocked, isFalse);
    });

    test('unlocks with Touch ID only when enabled and available', () async {
      final harness = _TestHarness(biometricsAvailable: true, authResult: true);
      await harness.service.initialize();
      await harness.service.setPasscode('1234');
      harness.service.lockNow();

      // Touch ID preference is off by default.
      expect(await harness.service.unlockWithTouchId(), isFalse);
      expect(harness.authCalls, 0);
      expect(harness.service.isLocked, isTrue);

      // Enable Touch ID and test failure first.
      await harness.service.setUseTouchId(true);
      harness._authResult = false;
      expect(await harness.service.unlockWithTouchId(), isFalse);
      expect(harness.authCalls, 1);
      expect(harness.service.isLocked, isTrue);

      // Successful Touch ID unlocks.
      harness._authResult = true;
      expect(await harness.service.unlockWithTouchId(), isTrue);
      expect(harness.authCalls, 2);
      expect(harness.service.isLocked, isFalse);

      // Unavailable biometrics prevents prompt.
      final unavailable = _TestHarness(biometricsAvailable: false);
      unavailable.store.addAll(harness.store);
      await unavailable.service.initialize();
      expect(unavailable.service.biometricsAvailable, isFalse);
      expect(unavailable.service.useTouchId, isTrue);
      expect(await unavailable.service.unlockWithTouchId(), isFalse);
      expect(unavailable.authCalls, 0);
    });

    test('auto-locks after idle timeout and respects manual mode (0)',
        () async {
      final harness = _TestHarness();
      await harness.service.initialize();
      await harness.service.setPasscode('9999');
      await harness.service.setAutoLockMinutes(5);

      harness.now = harness.now.add(const Duration(minutes: 4));
      harness.service.checkAutoLock();
      expect(harness.service.isLocked, isFalse);

      harness.service.recordActivity();
      harness.now = harness.now.add(const Duration(minutes: 4));
      harness.service.checkAutoLock();
      expect(harness.service.isLocked, isFalse);

      harness.now = harness.now.add(const Duration(minutes: 1));
      harness.service.checkAutoLock();
      expect(harness.service.isLocked, isTrue);

      // Manual / never (0) does not auto-lock.
      await harness.service.unlockWithPasscode('9999');
      await harness.service.setAutoLockMinutes(0);
      harness.now = harness.now.add(const Duration(hours: 12));
      harness.service.checkAutoLock();
      expect(harness.service.isLocked, isFalse);

      // Rejects unsupported timeout values.
      expect(
        () => harness.service.setAutoLockMinutes(7),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('persists hideNotificationsWhenLocked preference', () async {
      final harness = _TestHarness();
      await harness.service.initialize();
      expect(harness.service.hideNotificationsWhenLocked, isTrue);

      await harness.service.setHideNotificationsWhenLocked(false);
      final restarted = harness.createRestartedService();
      await restarted.initialize();
      expect(restarted.hideNotificationsWhenLocked, isFalse);
    });

    test('removePasscode disables lock and unlocks', () async {
      final harness = _TestHarness();
      await harness.service.initialize();
      await harness.service.setPasscode('2468');
      harness.service.lockNow();
      expect(harness.service.isLocked, isTrue);

      await harness.service.removePasscode();
      expect(harness.service.isEnabled, isFalse);
      expect(harness.service.isLocked, isFalse);
      expect(await harness.service.verifyPasscode('2468'), isFalse);

      final restarted = harness.createRestartedService();
      await restarted.initialize();
      expect(restarted.isEnabled, isFalse);
      expect(restarted.isLocked, isFalse);
    });
  });

  group('BriskLockScreen widget', () {
    testWidgets('shows error on wrong passcode and unlocks on right passcode',
        (tester) async {
      final harness = _TestHarness(biometricsAvailable: true, authResult: true);
      await harness.service.initialize();
      await harness.service.setPasscode('4321');
      await harness.service.setUseTouchId(true);
      harness.service.lockNow();

      var unlocked = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: BriskLockScreen(
            service: harness.service,
            onLogout: () {},
            autoPromptTouchId: false,
            animationsEnabled: false,
            onUnlocked: () => unlocked = true,
          ),
        ),
      );

      expect(find.text('Enter your passcode'), findsOneWidget);
      expect(find.byIcon(Icons.fingerprint_rounded), findsOneWidget);

      await tester.enterText(find.byType(TextField), '0000');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('Wrong passcode'), findsOneWidget);
      expect(harness.service.isLocked, isTrue);
      expect(unlocked, isFalse);

      await tester.enterText(find.byType(TextField), '4321');
      await tester.tap(find.byIcon(Icons.arrow_forward_rounded));
      await tester.pump();
      expect(harness.service.isLocked, isFalse);
      expect(unlocked, isTrue);
    });

    testWidgets('auto-prompts Touch ID on mount and shakes on wrong passcode',
        (tester) async {
      final harness = _TestHarness(biometricsAvailable: true, authResult: false);
      await harness.service.initialize();
      await harness.service.setPasscode('7777');
      await harness.service.setUseTouchId(true);
      harness.service.lockNow();

      var unlocked = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: BriskLockScreen(
            service: harness.service,
            onLogout: () {},
            autoPromptTouchId: true,
            animationsEnabled: true,
            onUnlocked: () => unlocked = true,
          ),
        ),
      );
      await tester.pump();
      expect(harness.authCalls, 1);
      expect(harness.service.isLocked, isTrue);

      // Wrong passcode triggers horizontal shake cleanly without layout errors.
      await tester.enterText(find.byType(TextField), '0000');
      await tester.tap(find.byIcon(Icons.arrow_forward_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pumpAndSettle();
      expect(find.text('Wrong passcode'), findsOneWidget);
      expect(harness.service.isLocked, isTrue);

      // Touch ID retry succeeds and unlocks.
      harness._authResult = true;
      await tester.tap(find.byIcon(Icons.fingerprint_rounded));
      await tester.pumpAndSettle();
      expect(harness.authCalls, 2);
      expect(harness.service.isLocked, isFalse);
      expect(unlocked, isTrue);
    });

    testWidgets('supports Persian RTL and logout confirmation', (tester) async {
      final harness = _TestHarness(biometricsAvailable: false);
      await harness.service.initialize();
      await harness.service.setPasscode('1111');
      harness.service.lockNow();

      var loggedOut = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: BriskLockScreen(
            service: harness.service,
            language: AppLanguage.fa,
            autoPromptTouchId: false,
            animationsEnabled: false,
            onLogout: () => loggedOut = true,
          ),
        ),
      );

      expect(find.text('رمز عبور را وارد کنید'), findsOneWidget);
      expect(find.byIcon(Icons.fingerprint_rounded), findsNothing);

      await tester.tap(
        find.text('اگر رمز عبور را به خاطر ندارید، می‌توانید خارج شوید'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('خروج'));
      await tester.pumpAndSettle();
      expect(loggedOut, isTrue);
    });
  });
}

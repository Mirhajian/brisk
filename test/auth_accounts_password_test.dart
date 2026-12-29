import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/devices_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/server_capabilities_service.dart';
import 'package:brisk/services/server_url_utils.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/settings/sections/security_section.dart';
import 'package:brisk/ui/settings/settings_models.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _RecordingAuthMatrixService extends FakeMatrixService {
  String? lastLoginHomeserverUrl;
  String? lastLoginUsername;
  String? lastLoginStorePath;
  int stopSyncCalls = 0;
  int startSyncCalls = 0;
  int restoreSessionCalls = 0;
  Object? nextLoginError;
  SessionInfo Function({
    required String homeserverUrl,
    required String username,
  })? onLoginSuccess;

  int pwChangeCalls = 0;
  String? lastCurrentPassword;
  String? lastNewPassword;
  bool? lastLogoutDevices;
  Object? nextChangePasswordError;

  @override
  Future<void> stopSync() async {
    stopSyncCalls++;
  }

  @override
  Future<void> startSync() async {
    startSyncCalls++;
  }

  @override
  Future<void> restoreSession({
    required SessionInfo session,
    required String storePath,
    required String storePassphrase,
  }) async {
    restoreSessionCalls++;
  }

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async {
    lastLoginHomeserverUrl = homeserverUrl;
    lastLoginUsername = username;
    lastLoginStorePath = storePath;
    if (nextLoginError != null) {
      throw nextLoginError!;
    }
    if (onLoginSuccess != null) {
      return onLoginSuccess!(homeserverUrl: homeserverUrl, username: username);
    }
    final host = Uri.parse(homeserverUrl).host;
    return SessionInfo(
      homeserverUrl: homeserverUrl,
      userId: '@${username.toLowerCase()}:$host',
      deviceId: 'DEV_${username.toUpperCase()}',
      accessToken: 'tok_$username',
      serverName: host,
    );
  }

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
    required bool logoutDevices,
  }) async {
    pwChangeCalls++;
    lastCurrentPassword = currentPassword;
    lastNewPassword = newPassword;
    lastLogoutDevices = logoutDevices;
    if (nextChangePasswordError != null) {
      throw nextChangePasswordError!;
    }
  }
}

class _FakeDevicesService extends DevicesService {
  int listCalls = 0;

  @override
  Future<List<MatrixDeviceSession>> listDevices({
    required SessionInfo session,
  }) async {
    listCalls++;
    return const [
      MatrixDeviceSession(
        deviceId: 'DEV_PRIMARY',
        displayName: 'Brisk macOS',
        isCurrent: true,
      ),
    ];
  }
}

Future<AppController> _makeController({
  required _RecordingAuthMatrixService matrix,
  InMemorySecureStorage? storage,
  ServerCapabilities capabilities = const ServerCapabilities(
    supportsDevicesApi: true,
    supportsKeyBackup: true,
    supportsChangePassword: true,
  ),
  AppLanguage language = AppLanguage.en,
  SessionInfo? existingPrimary,
  EncryptionStatus? encryptionStatus,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final store = storage ?? InMemorySecureStorage();
  if (existingPrimary != null) {
    await store.saveAccount(existingPrimary);
  }
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: store,
    initialServerCapabilities: capabilities,
    defaultHomeserverUrl: 'https://example.org',
    storePathResolver: () async => '/tmp/brisk-auth-pw-test',
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
    serverCapabilitiesService: ServerCapabilitiesService(
      sender: (_, uri, _) async {
        if (uri.path.endsWith('/capabilities') &&
            capabilities.supportsChangePassword != null) {
          return (
            statusCode: 200,
            body:
                '{"capabilities":{"m.change_password":{"enabled":${capabilities.supportsChangePassword}}}}',
            headers: const <String, String>{},
          );
        }
        return (
          statusCode: 200,
          body: '{}',
          headers: const <String, String>{},
        );
      },
    ),
  );
  await ctrl.initialize();
  ctrl.serverCapabilities = capabilities;
  ctrl.language = language;
  if (existingPrimary != null) {
    ctrl.session = existingPrimary;
    ctrl.accounts = await store.readAccounts();
    ctrl.authPhase = AuthPhase.loggedIn;
  }
  if (encryptionStatus != null) {
    ctrl.encryptionStatus = encryptionStatus;
  }
  return ctrl;
}

void main() {
  group('ServerUrlUtils', () {
    test('normalizes bare domains to https and preserves explicit http only', () {
      final bare = ServerUrlUtils.normalizeHomeserverInput('example.org');
      expect(bare.isValid, isTrue);
      expect(bare.normalizedUrl, 'https://example.org');
      expect(bare.host, 'example.org');
      expect(bare.explicitHttp, isFalse);

      final upper = ServerUrlUtils.normalizeHomeserverInput('  HTTPS://Example.org/  ');
      expect(upper.isValid, isTrue);
      expect(upper.normalizedUrl, 'https://example.org');
      expect(upper.explicitHttp, isFalse);

      final localHttp =
          ServerUrlUtils.normalizeHomeserverInput('http://127.0.0.1:18008/');
      expect(localHttp.isValid, isTrue);
      expect(localHttp.normalizedUrl, 'http://127.0.0.1:18008');
      expect(localHttp.explicitHttp, isTrue);

      final ftp = ServerUrlUtils.normalizeHomeserverInput('ftp://example.org');
      expect(ftp.isValid, isFalse);
      expect(ftp.errorCode, 'unsupported_scheme');

      final jsScheme =
          ServerUrlUtils.normalizeHomeserverInput('javascript:alert(1)');
      expect(jsScheme.isValid, isFalse);
      expect(jsScheme.errorCode, 'unsupported_scheme');

      final empty = ServerUrlUtils.normalizeHomeserverInput('   ');
      expect(empty.isValid, isFalse);
      expect(empty.errorCode, 'empty');

      final badHost = ServerUrlUtils.normalizeHomeserverInput('singlelabel');
      expect(badHost.isValid, isFalse);
      expect(badHost.errorCode, 'invalid_url');
    });

    test('isAllowedResolvedUrl rejects HTTPS->HTTP downgrade', () {
      expect(
        ServerUrlUtils.isAllowedResolvedUrl(
          resolvedUrl: 'https://matrix.example.org',
          allowHttp: false,
        ),
        isTrue,
      );
      expect(
        ServerUrlUtils.isAllowedResolvedUrl(
          resolvedUrl: 'http://matrix.example.org',
          allowHttp: false,
        ),
        isFalse,
      );
      expect(
        ServerUrlUtils.isAllowedResolvedUrl(
          resolvedUrl: 'http://127.0.0.1:18008',
          allowHttp: true,
        ),
        isTrue,
      );
    });
  });

  group('AppController login, second account & friendly errors', () {
    test('bare domain example.org normalizes to https and saves canonical resolved URL',
        () async {
      final matrix = _RecordingAuthMatrixService()
        ..onLoginSuccess = ({required homeserverUrl, required username}) =>
            const SessionInfo(
              homeserverUrl: 'https://matrix.example.org',
              userId: '@alice:example.org',
              deviceId: 'DEV_ALICE',
              accessToken: 'tok_alice',
              serverName: 'example.org',
            );
      final ctrl = await _makeController(matrix: matrix);
      addTearDown(ctrl.dispose);

      await ctrl.login(
        homeserverUrl: 'example.org',
        username: 'alice',
        password: 'SuperSecretPassword!99',
      );

      expect(matrix.lastLoginHomeserverUrl, 'https://example.org');
      expect(ctrl.authPhase, AuthPhase.loggedIn);
      expect(ctrl.session?.homeserverUrl, 'https://matrix.example.org');
      expect(ctrl.session?.userId, '@alice:example.org');
    });

    test('adding second account pauses Account 1, switches to Account 2, and cancelAddAccount restores Account 1',
        () async {
      const account1 = SessionInfo(
        homeserverUrl: 'https://example.org',
        userId: '@acct1:example.org',
        deviceId: 'DEV_1',
        accessToken: 'tok_1',
        serverName: 'example.org',
      );
      final matrix = _RecordingAuthMatrixService();
      final ctrl = await _makeController(
        matrix: matrix,
        existingPrimary: account1,
      );
      addTearDown(ctrl.dispose);

      // Start adding account, then cancel -> restores Account 1 cleanly.
      ctrl.startAddAccount();
      expect(ctrl.isAddingAccount, isTrue);
      expect(ctrl.authPhase, AuthPhase.loggedOut);
      final startCallsBeforeCancel = matrix.startSyncCalls;
      ctrl.cancelAddAccount();
      expect(ctrl.isAddingAccount, isFalse);
      expect(ctrl.authPhase, AuthPhase.loggedIn);
      expect(ctrl.session?.userId, '@acct1:example.org');
      expect(matrix.startSyncCalls, greaterThan(startCallsBeforeCancel));

      // Now add Account 2 for real -> pauses Account 1 (stopSync) and succeeds.
      ctrl.startAddAccount();
      final stopBefore = matrix.stopSyncCalls;
      await ctrl.login(
        homeserverUrl: 'example.org',
        username: 'acct2',
        password: 'Password2!@#',
      );
      expect(matrix.stopSyncCalls, greaterThan(stopBefore));
      expect(ctrl.authPhase, AuthPhase.loggedIn);
      expect(ctrl.isAddingAccount, isFalse);
      expect(ctrl.session?.userId, '@acct2:example.org');
      expect(ctrl.accounts.map((a) => a.userId),
          containsAll(['@acct1:example.org', '@acct2:example.org']));
    });

    test('maps specific auth errors cleanly in EN and FA and never logs passwords',
        () async {
      final logged = <String>[];
      final prevDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) logged.add(message);
      };
      addTearDown(() => debugPrint = prevDebugPrint);

      final matrix = _RecordingAuthMatrixService();
      final ctrl = await _makeController(matrix: matrix);
      addTearDown(ctrl.dispose);

      const secretPw = 'TopSecret_NeverLogMe_98765!';
      final cases = <(String rawError, String expectEn, String expectFa)>[
        ('M_FORBIDDEN: wrong password', 'Incorrect username or password', 'نام کاربری یا رمز عبور اشتباه'),
        ('M_USER_DEACTIVATED', 'deactivated', 'غیرفعال'),
        ('M_LIMIT_EXCEEDED: too many requests', 'Too many attempts', 'تلاش‌های زیادی'),
        ('rustls TLS certificate handshake failed', 'TLS', 'TLS'),
        ('request timed out after 15s', 'timed out', 'بیش از حد طول کشید'),
        ('relative URL without a base', 'Invalid server address', 'نشانی سرور معتبر نیست'),
        ('https_downgrade: server redirected to insecure HTTP', 'insecure HTTP', 'ناامن HTTP'),
        ('CryptoStoreError::MismatchedAccount', 'Local account storage error', 'ذخیره‌سازی محلی حساب'),
      ];

      for (final c in cases) {
        matrix.nextLoginError = Exception(c.$1);

        ctrl.language = AppLanguage.en;
        await ctrl.login(
          homeserverUrl: 'example.org',
          username: 'alice',
          password: secretPw,
        );
        expect(ctrl.authError, contains(c.$2), reason: 'EN for ${c.$1}');
        expect(ctrl.authError, isNot(contains('Could not sign in')),
            reason: 'EN should not swallow ${c.$1}');

        ctrl.language = AppLanguage.fa;
        await ctrl.login(
          homeserverUrl: 'example.org',
          username: 'alice',
          password: secretPw,
        );
        expect(ctrl.authError, contains(c.$3), reason: 'FA for ${c.$1}');
      }

      for (final line in logged) {
        expect(line, isNot(contains(secretPw)),
            reason: 'Password must never appear in logs');
      }
    });
  });

  group('Settings Change Password search & dialog', () {
    test('search index includes change_password in EN/FA and respects server capability',
        () async {
      final matrix = _RecordingAuthMatrixService();
      final ctrl = await _makeController(matrix: matrix);
      addTearDown(ctrl.dispose);

      final index = buildSettingsSearchIndex(isMacOS: true, isDesktop: true);
      final entry = index.firstWhere((e) => e.id == 'change_password');

      expect(entry.matches('change password'), isTrue);
      expect(entry.matches('تغییر رمز عبور'), isTrue);
      expect(
        entry.isVisible(
          ctrl,
          const ServerCapabilities(supportsChangePassword: true),
        ),
        isTrue,
      );
      expect(
        entry.isVisible(
          ctrl,
          const ServerCapabilities(supportsChangePassword: null),
        ),
        isTrue,
      );
      expect(
        entry.isVisible(
          ctrl,
          const ServerCapabilities(supportsChangePassword: false),
        ),
        isFalse,
      );
    });

    testWidgets('hides Change password row when server disables m.change_password',
        (tester) async {
      final matrix = _RecordingAuthMatrixService();
      const primary = SessionInfo(
        homeserverUrl: 'https://example.org',
        userId: '@alex:example.org',
        deviceId: 'DEV_PRIMARY',
        accessToken: 'tok_1',
        serverName: 'example.org',
      );
      final ctrl = await _makeController(
        matrix: matrix,
        existingPrimary: primary,
        capabilities: const ServerCapabilities(
          supportsDevicesApi: true,
          supportsKeyBackup: true,
          supportsChangePassword: false,
        ),
      );
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.light, ctrl.accent),
          home: Scaffold(
            body: SingleChildScrollView(
              child: SecuritySettingsSection(
                controller: ctrl,
                devicesService: _FakeDevicesService(),
                onShowToast: (_, {bool isError = false}) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('settings_change_password_row')), findsNothing);
    });

    testWidgets(
      'Change Password dialog validates inputs, defaults logoutDevices=false, warns when no backup, handles wrong password, and submits cleanly',
      (tester) async {
        final logged = <String>[];
        final prevDebugPrint = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) logged.add(message);
        };
        addTearDown(() => debugPrint = prevDebugPrint);

        final matrix = _RecordingAuthMatrixService();
        const primary = SessionInfo(
          homeserverUrl: 'https://example.org',
          userId: '@alex:example.org',
          deviceId: 'DEV_PRIMARY',
          accessToken: 'tok_1',
          serverName: 'example.org',
        );
        final ctrl = await _makeController(
          matrix: matrix,
          existingPrimary: primary,
          capabilities: const ServerCapabilities(
            supportsDevicesApi: true,
            supportsKeyBackup: true,
            supportsChangePassword: true,
          ),
          encryptionStatus: const EncryptionStatus(
            userId: '@alex:example.org',
            deviceId: 'DEV_PRIMARY',
            recoveryState: 'disabled',
            backupState: 'disabled',
            isCrossSigningReady: false,
            backupExistsOnServer: false,
          ),
        );
        addTearDown(ctrl.dispose);

        final toasts = <String>[];
        final devices = _FakeDevicesService();

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, ctrl.accent),
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecuritySettingsSection(
                  controller: ctrl,
                  devicesService: devices,
                  onShowToast: (msg, {bool isError = false}) => toasts.add(msg),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final row = find.byKey(const ValueKey('settings_change_password_row'));
        expect(row, findsOneWidget);
        await tester.ensureVisible(row);
        await tester.tap(row);
        await tester.pumpAndSettle();

        // Default logoutDevices checkbox is FALSE, and warning banner is hidden.
        final cbFinder =
            find.byKey(const ValueKey('change_password_logout_devices_checkbox'));
        expect(tester.widget<Checkbox>(cbFinder).value, isFalse);
        expect(
          find.byKey(const ValueKey('change_password_no_backup_warning')),
          findsNothing,
        );

        // Validation: empty current password.
        await tester.tap(find.byKey(const ValueKey('change_password_submit_button')));
        await tester.pumpAndSettle();
        expect(find.text('Enter your current password.'), findsOneWidget);
        expect(matrix.pwChangeCalls, 0);

        // Validation: mismatch confirm password.
        await tester.enterText(
          find.byKey(const ValueKey('change_password_current_field')),
          'OldPass_1!',
        );
        await tester.enterText(
          find.byKey(const ValueKey('change_password_new_field')),
          'NewPass_2!',
        );
        await tester.enterText(
          find.byKey(const ValueKey('change_password_confirm_field')),
          'Different_3!',
        );
        await tester.tap(find.byKey(const ValueKey('change_password_submit_button')));
        await tester.pumpAndSettle();
        expect(find.text('New passwords do not match.'), findsOneWidget);
        expect(matrix.pwChangeCalls, 0);

        // Toggle "Sign out other devices" ON -> warning banner appears because backup is disabled.
        await tester.tap(cbFinder);
        await tester.pumpAndSettle();
        expect(tester.widget<Checkbox>(cbFinder).value, isTrue);
        expect(
          find.byKey(const ValueKey('change_password_no_backup_warning')),
          findsOneWidget,
        );

        // Wrong current password -> shows friendly inline error and stays open.
        await tester.enterText(
          find.byKey(const ValueKey('change_password_confirm_field')),
          'NewPass_2!',
        );
        matrix.nextChangePasswordError = Exception('M_FORBIDDEN: Invalid password');
        final submitBtn =
            find.byKey(const ValueKey('change_password_submit_button'));
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();
        expect(find.text('Current password is incorrect.'), findsOneWidget);
        expect(matrix.pwChangeCalls, 1);
        expect(matrix.lastLogoutDevices, isTrue);

        // Toggle back OFF and submit with valid password -> succeeds with logoutDevices=false.
        matrix.nextChangePasswordError = null;
        await tester.ensureVisible(cbFinder);
        await tester.tap(cbFinder);
        await tester.pumpAndSettle();
        expect(tester.widget<Checkbox>(cbFinder).value, isFalse);

        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();

        expect(matrix.pwChangeCalls, 2);
        expect(matrix.lastCurrentPassword, 'OldPass_1!');
        expect(matrix.lastNewPassword, 'NewPass_2!');
        expect(matrix.lastLogoutDevices, isFalse);
        expect(toasts, contains('Password updated'));

        for (final line in logged) {
          expect(line, isNot(contains('OldPass_1!')));
          expect(line, isNot(contains('NewPass_2!')));
        }
      },
    );
  });
}

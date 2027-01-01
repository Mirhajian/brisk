import 'dart:convert';

import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/moderation_account_service.dart';
import 'package:brisk/services/server_capabilities_service.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/widgets/moderation_and_account_dialogs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

const _throwawaySession = SessionInfo(
  homeserverUrl: 'https://throwaway.test.local',
  userId: '@throwaway_tester:test.local',
  deviceId: 'THROWAWAY_DEV',
  accessToken: 'syt_throwaway_token',
  serverName: 'test.local',
);

void main() {
  group('ServerCapabilities report-user gating', () {
    test('Conduit 0.10.12 (<= v1.11) disables reportUser; v1.13+ enables it', () {
      const conduitCaps = ServerCapabilities(
        matrixVersions: ['r0.5.0', 'r0.6.0', 'v1.1', 'v1.11'],
        serverSoftwareHint: 'Conduit',
      );
      expect(conduitCaps.supportsReportMessage, isTrue);
      expect(conduitCaps.supportsReportUser, isFalse);

      const v13Caps = ServerCapabilities(
        matrixVersions: ['v1.1', 'v1.11', 'v1.13'],
        serverSoftwareHint: 'Tuwunel',
      );
      expect(v13Caps.supportsReportMessage, isTrue);
      expect(v13Caps.supportsReportUser, isTrue);
    });
  });

  group('ModerationAccountService (Conduit 0.10.12 + Matrix v1.13)', () {
    test('reportMessage enforces Conduit 250-char reason limit and -100..0 score',
        () async {
      Uri? capturedUri;
      Map<String, dynamic>? capturedBody;

      final service = ModerationAccountService(
        sender: (method, uri, headers, body) async {
          expect(method, 'POST');
          expect(headers['Authorization'], 'Bearer syt_throwaway_token');
          capturedUri = uri;
          capturedBody = jsonDecode(body!) as Map<String, dynamic>;
          return (statusCode: 200, body: '{}');
        },
      );

      final longReason = List.filled(320, 'a').join();
      await service.reportMessage(
        session: _throwawaySession,
        roomId: '!room1:test.local',
        eventId: '\$ev123',
        reason: longReason,
        score: -999,
      );

      expect(
        capturedUri?.path,
        '/_matrix/client/v3/rooms/!room1%3Atest.local/report/%24ev123',
      );
      expect(capturedBody?['score'], -100);
      expect((capturedBody?['reason'] as String).runes.length, 250);
    });

    test('reportUser flags Conduit 0.10.12 404/M_UNRECOGNIZED as unsupported',
        () async {
      final service = ModerationAccountService(
        sender: (method, uri, headers, body) async {
          expect(
            uri.path,
            '/_matrix/client/v3/users/%40spammer%3Atest.local/report',
          );
          return (
            statusCode: 404,
            body: jsonEncode({
              'errcode': 'M_UNRECOGNIZED',
              'error': 'Unrecognized request',
            }),
          );
        },
      );

      await expectLater(
        () => service.reportUser(
          session: _throwawaySession,
          userId: '@spammer:test.local',
          reason: 'Spam',
        ),
        throwsA(
          isA<ModerationAccountException>()
              .having((e) => e.unsupportedByServer, 'unsupportedByServer', true),
        ),
      );
    });

    test('deactivateAccount performs 2-step UIAA password flow and handles wrong password',
        () async {
      var calls = 0;
      final service = ModerationAccountService(
        sender: (method, uri, headers, body) async {
          calls++;
          expect(method, 'POST');
          expect(uri.path, '/_matrix/client/v3/account/deactivate');
          final map = jsonDecode(body!) as Map<String, dynamic>;
          if (map['auth'] == null) {
            return (
              statusCode: 401,
              body: jsonEncode({
                'session': 'uiaa-sess-42',
                'flows': [
                  {
                    'stages': ['m.login.password'],
                  },
                ],
              }),
            );
          }
          final auth = map['auth'] as Map<String, dynamic>;
          expect(auth['type'], 'm.login.password');
          expect(auth['session'], 'uiaa-sess-42');
          expect((auth['identifier'] as Map)['user'], _throwawaySession.userId);
          if (auth['password'] != 'correct-throwaway-pw') {
            return (
              statusCode: 401,
              body: jsonEncode({
                'errcode': 'M_FORBIDDEN',
                'error': 'Invalid password',
              }),
            );
          }
          return (
            statusCode: 200,
            body: jsonEncode({'id_server_unbind_result': 'no-support'}),
          );
        },
      );

      // Wrong password must fail cleanly with wrongPassword == true.
      await expectLater(
        () => service.deactivateAccount(
          session: _throwawaySession,
          password: 'wrong-password',
          erase: false,
        ),
        throwsA(
          isA<ModerationAccountException>()
              .having((e) => e.wrongPassword, 'wrongPassword', true),
        ),
      );
      expect(calls, 2);

      // Correct password succeeds.
      final res = await service.deactivateAccount(
        session: _throwawaySession,
        password: 'correct-throwaway-pw',
        erase: true,
      );
      expect(res.idServerUnbindResult, 'no-support');
      expect(calls, 4);
    });
  });

  group('AppController & Dialog flows (throwaway account)', () {
    testWidgets(
        'showDeactivateAccountDialog warns what is/is not erased, rejects wrong password without wiping local data, then deactivates on valid password',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = InMemorySecureStorage();
      await storage.saveSession(_throwawaySession);
      final moderation = ModerationAccountService(
        sender: (method, uri, headers, body) async {
          final map = jsonDecode(body!) as Map<String, dynamic>;
          if (map['auth'] == null) {
            return (
              statusCode: 401,
              body: jsonEncode({
                'session': 'sess-99',
                'flows': [
                  {
                    'stages': ['m.login.password'],
                  },
                ],
              }),
            );
          }
          final pw = (map['auth'] as Map)['password'];
          if (pw == 'throwaway-pass-123') {
            return (
              statusCode: 200,
              body: jsonEncode({'id_server_unbind_result': 'no-support'}),
            );
          }
          return (
            statusCode: 401,
            body: jsonEncode({
              'errcode': 'M_FORBIDDEN',
              'error': 'Invalid password',
            }),
          );
        },
      );

      final ctrl = AppController(
        matrixService: FakeMatrixService(),
        secureStorage: storage,
        moderationAccountService: moderation,
        storePathResolver: () async => '/tmp/brisk-deactivate-test',
        enableFirstLoginPreferencesOverride: false,
      );
      addTearDown(ctrl.dispose);
      ctrl.session = _throwawaySession;
      ctrl.accounts = [_throwawaySession];
      ctrl.authPhase = AuthPhase.loggedIn;

      tester.view.physicalSize = const Size(1280, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(
            Brightness.light,
            BriskAccent.ocean,
            preset: BriskThemePreset.dayCrisp,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showDeactivateAccountDialog(
                  context,
                  controller: ctrl,
                ),
                child: const Text('Open Deactivate'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Deactivate'));
      await tester.pumpAndSettle();

      // Clear warning about both what IS removed and what is NOT erased.
      expect(find.text('What IS removed:'), findsOneWidget);
      expect(find.text('What is NOT automatically erased:'), findsOneWidget);

      // Enter wrong password and tick acknowledgement.
      await tester.enterText(find.byType(TextField), 'bad-pw');
      await tester.ensureVisible(
        find.textContaining('deactivating this account is permanent'),
      );
      await tester.tap(
        find.textContaining('deactivating this account is permanent'),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Delete account'));
      await tester.tap(find.text('Delete account'));
      await tester.pumpAndSettle();

      // Must show inline error and NOT wipe local session!
      expect(find.textContaining('Incorrect password'), findsOneWidget);
      expect(ctrl.session, isNotNull);
      expect(ctrl.authPhase, AuthPhase.loggedIn);

      // Now enter correct throwaway password and submit.
      await tester.enterText(find.byType(TextField), 'throwaway-pass-123');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Delete account'));
      await tester.tap(find.text('Delete account'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      // Account deactivated on server and wiped locally.
      expect(ctrl.session, isNull);
      expect(ctrl.accounts, isEmpty);
      expect(ctrl.authPhase, AuthPhase.loggedOut);
    });

    testWidgets('showReportMessageDialog sends report with preset + custom text',
        (tester) async {
      String? sentReason;
      final moderation = ModerationAccountService(
        sender: (method, uri, headers, body) async {
          sentReason = (jsonDecode(body!) as Map)['reason'] as String?;
          return (statusCode: 200, body: '{}');
        },
      );
      final ctrl = AppController(
        matrixService: FakeMatrixService(),
        secureStorage: InMemorySecureStorage(),
        moderationAccountService: moderation,
        enableFirstLoginPreferencesOverride: false,
      );
      addTearDown(ctrl.dispose);
      ctrl.session = _throwawaySession;

      bool? result;
      tester.view.physicalSize = const Size(1280, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(
            Brightness.light,
            BriskAccent.ocean,
            preset: BriskThemePreset.dayCrisp,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await showReportMessageDialog(
                    context,
                    controller: ctrl,
                    roomId: '!r1:test.local',
                    message: const ChatMessage(
                      id: '\$evt9',
                      roomId: '!r1:test.local',
                      senderId: '@other:test.local',
                      senderName: 'Other User',
                      body: 'Suspicious spam link',
                      timestampMs: 1798761600000,
                      isOwn: false,
                    ),
                  );
                },
                child: const Text('Report'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Report'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Spam'));
      await tester.enterText(find.byType(TextField), 'Phishing link');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Send report'));
      await tester.pumpAndSettle();

      expect(result, isTrue);
      expect(sentReason, 'Spam: Phishing link');
    });
  });
}

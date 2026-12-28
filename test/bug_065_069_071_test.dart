import 'dart:io';

import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/login_screen.dart';
import 'package:brisk/ui/widgets/brisk_confirm_dialog.dart';
import 'package:brisk/ui/widgets/media_send_dialog.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _RecordingMatrixService extends FakeMatrixService {
  int loginCalls = 0;

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async {
    loginCalls++;
    return super.loginPassword(
      homeserverUrl: homeserverUrl,
      username: username,
      password: password,
      storePath: storePath,
      storePassphrase: storePassphrase,
    );
  }
}

AppController _makeController({
  FakeMatrixService? matrixService,
  InMemorySecureStorage? secureStorage,
}) {
  return AppController(
    matrixService: matrixService ?? FakeMatrixService(),
    secureStorage: secureStorage ?? InMemorySecureStorage(),
    storePathResolver: () async => '${Directory.systemTemp.path}/brisk_test_bug069',
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
  );
}

ThemeData _theme() => BriskTheme.build(
      Brightness.dark,
      BriskAccent.azure,
      preset: BriskThemePreset.nightBlue,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BUG-069 — no default homeserver', () {
    test('AppController defaults defaultHomeserverUrl to empty string', () {
      final ctrl = _makeController();
      addTearDown(ctrl.dispose);
      expect(ctrl.defaultHomeserverUrl, isEmpty);
    });

    testWidgets(
      'LoginScreen shows empty server field with neutral placeholder and blocks empty submit',
      (tester) async {
        final matrix = _RecordingMatrixService();
        final ctrl = _makeController(matrixService: matrix);
        ctrl.authPhase = AuthPhase.loggedOut;
        addTearDown(ctrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: _theme(),
            home: LoginScreen(
              controller: ctrl,
              initialShowOnboarding: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final fields = find.byType(TextField);
        expect(fields, findsAtLeastNWidgets(3));
        final serverField = tester.widget<TextField>(fields.at(0));
        expect(serverField.controller?.text, isEmpty);
        expect(find.text('https://matrix.example.org'), findsOneWidget);
        expect(find.textContaining('example.com'), findsNothing);

        await tester.enterText(fields.at(1), 'alice');
        await tester.enterText(fields.at(2), 'secret123');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        expect(find.text('Enter a homeserver URL'), findsOneWidget);
        expect(matrix.loginCalls, 0);
      },
    );

    test('Existing signed-in session preserves its stored homeserverUrl',
        () async {
      final storage = InMemorySecureStorage();
      await storage.saveSession(
        const SessionInfo(
          userId: '@alice:saved.example.org',
          deviceId: 'DEV1',
          homeserverUrl: 'https://saved.example.org',
          serverName: 'saved.example.org',
          accessToken: 'tok_test',
        ),
      );
      final ctrl = _makeController(secureStorage: storage);
      addTearDown(ctrl.dispose);

      await ctrl.initialize();
      expect(ctrl.defaultHomeserverUrl, isEmpty);
      expect(ctrl.session?.homeserverUrl, 'https://saved.example.org');
    });
  });

  group('BUG-071 — edited media extension and temp cleanup', () {
    test('replaceFileExtension handles regular, extensionless, and dotfiles',
        () {
      expect(replaceFileExtension('photo.jpg', 'png'), 'photo.png');
      expect(replaceFileExtension('photo.WEBP', '.png'), 'photo.png');
      expect(replaceFileExtension('clip.mov', 'mp4'), 'clip.mp4');
      expect(replaceFileExtension('image', 'png'), 'image.png');
      expect(replaceFileExtension('.hidden', 'png'), '.hidden.png');
    });

    test('applyEditedOutput updates filename extension and mimeType together',
        () {
      final photo = MediaDraftItem.fromPath('/tmp/photo.jpg');
      final editedPhoto = photo.applyEditedOutput(
        '${Directory.systemTemp.path}${Platform.pathSeparator}brisk_edited_1.png',
      );
      expect(editedPhoto.filename, 'photo.png');
      expect(editedPhoto.mimeType, 'image/png');

      final video = MediaDraftItem.fromPath('/tmp/clip.mov');
      final editedVideo = video.applyEditedOutput(
        '${Directory.systemTemp.path}${Platform.pathSeparator}brisk_edited_2.mp4',
      );
      expect(editedVideo.filename, 'clip.mp4');
      expect(editedVideo.mimeType, 'video/mp4');
    });

    test(
      'cleanupBriskEditedTempFiles removes only brisk_edited_* in systemTemp',
      () async {
        final sep = Platform.pathSeparator;
        final ownedTemp = File(
          '${Directory.systemTemp.path}${sep}brisk_edited_test_${DateTime.now().microsecondsSinceEpoch}.png',
        );
        final otherTemp = File(
          '${Directory.systemTemp.path}${sep}keep_me_test_${DateTime.now().microsecondsSinceEpoch}.png',
        );
        final nestedDir = await Directory.systemTemp.createTemp('brisk_sub_');
        final nestedFile = File('${nestedDir.path}${sep}brisk_edited_nested.png');

        await ownedTemp.writeAsBytes([1, 2, 3]);
        await otherTemp.writeAsBytes([4, 5, 6]);
        await nestedFile.writeAsBytes([7, 8, 9]);
        addTearDown(() async {
          if (await otherTemp.exists()) await otherTemp.delete();
          if (await nestedDir.exists()) await nestedDir.delete(recursive: true);
        });

        expect(isBriskEditedTempPath(ownedTemp.path), isTrue);
        expect(isBriskEditedTempPath(otherTemp.path), isFalse);
        expect(isBriskEditedTempPath(nestedFile.path), isFalse);

        await cleanupBriskEditedTempFiles([
          ownedTemp.path,
          otherTemp.path,
          nestedFile.path,
        ]);

        expect(await ownedTemp.exists(), isFalse);
        expect(await otherTemp.exists(), isTrue);
        expect(await nestedFile.exists(), isTrue);
      },
    );
  });

  group('BUG-065 — cleaned showBriskDeleteConfirmDialog signature', () {
    testWidgets('confirms and cancels cleanly without unused parameters',
        (tester) async {
      bool? lastResult;
      await tester.pumpWidget(
        MaterialApp(
          theme: _theme(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  TextButton(
                    onPressed: () async {
                      lastResult = await showBriskDeleteConfirmDialog(
                        ctx,
                        title: 'Delete item?',
                        message: 'This cannot be undone.',
                        confirmLabel: 'Delete',
                        cancelLabel: 'Cancel',
                      );
                    },
                    child: const Text('Open'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(lastResult, isFalse);

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(lastResult, isTrue);
    });
  });
}

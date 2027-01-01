import 'dart:typed_data';

import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/qr_contact_service.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/widgets/qr_contact_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:qr/qr.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _QrTrackingMatrixService extends FakeMatrixService {
  final List<String> createdDmUserIds = [];

  @override
  Future<String> createDm(String userId) async {
    createdDmUserIds.add(userId);
    return '!dm_${userId.hashCode}:example.org';
  }

  @override
  Future<UserProfileLookup> getUserProfile(String userId) async {
    return UserProfileLookup(
      userId: userId,
      displayName: userId == '@bob:example.org' ? 'Bob Ross' : null,
      avatarUrl: null,
      exists: true,
    );
  }
}

Uint8List _renderQrPngBytes(String payload) {
  final qrCode = QrCode(
    payload: QrPayload.fromString(payload),
    errorCorrectLevel: QrErrorCorrectLevel.medium,
  );
  final qrImage = QrImage(qrCode);
  const scale = 6;
  const quiet = 4;
  final totalModules = qrImage.moduleCount + quiet * 2;
  final size = totalModules * scale;
  final canvas = img.Image(width: size, height: size);
  img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
  for (var y = 0; y < qrImage.moduleCount; y++) {
    for (var x = 0; x < qrImage.moduleCount; x++) {
      if (qrImage.isDark(y, x)) {
        img.fillRect(
          canvas,
          x1: (x + quiet) * scale,
          y1: (y + quiet) * scale,
          x2: (x + quiet + 1) * scale - 1,
          y2: (y + quiet + 1) * scale - 1,
          color: img.ColorRgb8(0, 0, 0),
        );
      }
    }
  }
  return Uint8List.fromList(img.encodePng(canvas));
}

void main() {
  group('QrContactService payload generation & validation', () {
    test('builds clean matrix.to contact URL without keys or tokens', () {
      final link = QrContactService.buildMatrixToContactLink('@alice:example.org');
      expect(link, 'https://matrix.to/#/@alice:example.org');
      expect(link.contains('token'), isFalse);
      expect(link.contains('key'), isFalse);
      expect(
        () => QrContactService.buildMatrixToContactLink('not-a-user'),
        throwsArgumentError,
      );
    });

    test('accepts matrix.to, percent-encoded matrix.to, matrix:u/, and @user:server', () {
      final cases = [
        'https://matrix.to/#/@bob:example.org',
        'https://matrix.to/#/%40bob%3Aexample.org?via=example.org',
        'matrix:u/bob:example.org',
        '@bob:example.org',
      ];
      for (final raw in cases) {
        final res = QrContactService.parsePayload(
          raw,
          currentUserId: '@alice:example.org',
        );
        expect(res.status, QrContactParseStatus.validUser, reason: raw);
        expect(res.userId, '@bob:example.org', reason: raw);
        expect(res.canonicalLink, 'https://matrix.to/#/@bob:example.org');
      }
    });

    test('rejects MSC4108 login QR, tokens, recovery keys, rooms, and self QR', () {
      final msc4108 = QrContactService.parsePayload(
        'MATRIX\x02\x00some-ephemeral-key-rendezvous',
        currentUserId: '@alice:example.org',
      );
      expect(msc4108.status, QrContactParseStatus.rejectedSecretOrLoginQr);

      final tokenQr = QrContactService.parsePayload(
        'https://matrix.to/#/@bob:example.org?access_token=syt_leak',
        currentUserId: '@alice:example.org',
      );
      expect(tokenQr.status, QrContactParseStatus.rejectedSecretOrLoginQr);

      final recoveryKey = QrContactService.parsePayload(
        'EsTc1234567890abcdefghijklmnop',
        currentUserId: '@alice:example.org',
      );
      expect(recoveryKey.status, QrContactParseStatus.rejectedSecretOrLoginQr);

      final roomLink = QrContactService.parsePayload(
        'https://matrix.to/#/!room123:example.org',
        currentUserId: '@alice:example.org',
      );
      expect(roomLink.status, QrContactParseStatus.notAUserLink);

      final selfQr = QrContactService.parsePayload(
        'https://matrix.to/#/@alice:example.org',
        currentUserId: '@alice:example.org',
      );
      expect(selfQr.status, QrContactParseStatus.selfUser);
    });

    test('round-trips generated QR PNG through pure-Dart zxing2 image decoder', () {
      final payload =
          QrContactService.buildMatrixToContactLink('@charlie:example.org');
      final pngBytes = _renderQrPngBytes(payload);
      final decoded = QrContactService.decodeQrFromImageBytes(pngBytes);
      expect(decoded, payload);
      final parsed = QrContactService.parsePayload(
        decoded!,
        currentUserId: '@alice:example.org',
      );
      expect(parsed.isValid, isTrue);
      expect(parsed.userId, '@charlie:example.org');
    });
  });

  group('showQrContactDialog widget flow', () {
    testWidgets('requires explicit confirmation before creating a private chat',
        (tester) async {
      final matrix = _QrTrackingMatrixService();
      final storage = InMemorySecureStorage();
      final ctrl = AppController(
        matrixService: matrix,
        secureStorage: storage,
        enableFirstLoginPreferencesOverride: false,
      );
      ctrl.session = const SessionInfo(
        homeserverUrl: 'https://example.org',
        userId: '@alice:example.org',
        deviceId: 'DEV1',
        accessToken: 'syt_secret_never_in_qr',
        serverName: 'example.org',
      );
      ctrl.myProfile = const MyProfile(
        userId: '@alice:example.org',
        displayName: 'Alice',
        avatarUrl: null,
      );

      String? openedRoom;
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
                onPressed: () => showQrContactDialog(
                  context,
                  ctrl,
                  enableLiveCameraOverride: false,
                  onChatOpened: (id) => openedRoom = id,
                ),
                child: const Text('Open QR'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open QR'));
      await tester.pumpAndSettle();

      // My QR tab shows Matrix ID + security note and never leaks access token.
      expect(find.byType(BriskQrCodeView), findsOneWidget);
      expect(find.text('@alice:example.org'), findsOneWidget);
      expect(find.textContaining('syt_secret_never_in_qr'), findsNothing);

      // Switch to Scan tab and enter Bob's matrix.to link.
      await tester.tap(find.text('Scan'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        'https://matrix.to/#/@bob:example.org',
      );
      await tester.tap(find.text('Check'));
      await tester.pumpAndSettle();

      // Must show confirmation step and NOT have called createDm yet!
      expect(matrix.createdDmUserIds, isEmpty);
      expect(find.text('Bob Ross'), findsOneWidget);
      expect(find.text('@bob:example.org'), findsOneWidget);
      expect(find.text('Start private chat'), findsOneWidget);

      // Cancelling must not create a chat.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(matrix.createdDmUserIds, isEmpty);

      // Re-submit and confirm.
      await tester.tap(find.text('Check'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start private chat'));
      await tester.pumpAndSettle();

      expect(matrix.createdDmUserIds, ['@bob:example.org']);
      expect(openedRoom, isNotNull);
    });

    test('shake toggle prevents emitDeviceShake when turned off', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final ctrl = AppController(
        matrixService: _QrTrackingMatrixService(),
        secureStorage: InMemorySecureStorage(),
        enableFirstLoginPreferencesOverride: false,
      );
      addTearDown(ctrl.dispose);
      expect(ctrl.shakeToOpenQrEnabled, isTrue);
      ctrl.emitDeviceShake();
      expect(ctrl.deviceShakeNotifier.value, 1);

      await ctrl.setShakeToOpenQrEnabled(false);
      ctrl.emitDeviceShake();
      expect(ctrl.deviceShakeNotifier.value, 1);
    });
  });
}

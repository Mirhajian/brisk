import 'package:brisk/core/localization.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/lock_screen.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _PendingCountMatrixService extends FakeMatrixService {
  int pendingCount = 0;

  @override
  Future<int> countPendingSends() async => pendingCount;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('formatUnsentLogoutWarning returns empty for 0 and clear text for >0', () {
    expect(AppController.formatUnsentLogoutWarning(0, isRtl: false), isEmpty);
    expect(AppController.formatUnsentLogoutWarning(0, isRtl: true), isEmpty);
    expect(
      AppController.formatUnsentLogoutWarning(1, isRtl: false),
      contains('1 unsent message'),
    );
    expect(
      AppController.formatUnsentLogoutWarning(3, isRtl: false),
      contains('3 unsent messages'),
    );
    expect(
      AppController.formatUnsentLogoutWarning(2, isRtl: true),
      contains('2 پیام ارسال‌نشده'),
    );
  });

  test('countPendingUnsentSends reads SDK count', () async {
    final matrix = _PendingCountMatrixService()..pendingCount = 4;
    final ctrl = AppController(
      matrixService: matrix,
      secureStorage: InMemorySecureStorage(),
      appLockService: AppLockService(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
        canEvaluateBiometrics: () async => false,
      ),
    );
    addTearDown(ctrl.dispose);

    expect(await ctrl.countPendingUnsentSends(), equals(4));
    matrix.pendingCount = 0;
    expect(await ctrl.countPendingUnsentSends(), equals(0));
  });

  testWidgets('BriskLockScreen logout dialog warns when unsent > 0 and is clean when 0',
      (tester) async {
    final service = AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    );
    await service.setPasscode('1234');
    service.lockNow();
    addTearDown(service.dispose);

    var unsent = 2;
    await tester.pumpWidget(
      MaterialApp(
        home: BriskLockScreen(
          service: service,
          language: AppLanguage.en,
          autoPromptTouchId: false,
          forceMobilePinPad: true,
          pendingUnsentCount: () async => unsent,
          onLogout: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Forgot PIN? Log out'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 unsent messages queued'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    unsent = 0;
    await tester.tap(find.text('Forgot PIN? Log out'));
    await tester.pumpAndSettle();
    expect(find.textContaining('unsent message'), findsNothing);
  });
}

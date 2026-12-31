import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/lock_screen.dart';
import 'package:brisk/ui/login_screen.dart';
import 'package:brisk/ui/new_chat_dialog.dart';
import 'package:brisk/ui/widgets/invite_card.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

AppController _makeController({
  String defaultHomeserverUrl = 'https://matrix.example.org',
  AppLanguage language = AppLanguage.en,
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
  if (language == AppLanguage.fa) {
    ctrl.toggleLanguage();
  }
  return ctrl;
}

ThemeData _briskTheme(Brightness brightness) => BriskTheme.build(
      brightness,
      BriskAccent.azure,
      preset: brightness == Brightness.dark
          ? BriskThemePreset.nightBlue
          : BriskThemePreset.dayCrisp,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('no active BackdropFilter/ImageFilter.blur/MaskFilter.blur outside admin',
      () {
    final uiDir = Directory('lib/ui');
    expect(uiDir.existsSync(), isTrue);
    final violations = <String>[];
    final pattern = RegExp(
      r'\bBackdropFilter\s*\(|ImageFilter\.blur\s*\(|MaskFilter\.blur\s*\(',
    );
    for (final entity in uiDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final normalized = entity.path.replaceAll('\\', '/');
      if (normalized.endsWith('/admin_console_view.dart') ||
          normalized.endsWith('/admin_charts.dart')) {
        continue;
      }
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trimLeft();
        if (line.startsWith('//') || line.startsWith('///')) continue;
        if (pattern.hasMatch(line)) {
          violations.add('${entity.path}:${i + 1}: $line');
        }
      }
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  testWidgets('BriskLockScreen clears macOS traffic lights and localizes FA',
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

    await tester.pumpWidget(
      MaterialApp(
        theme: _briskTheme(Brightness.dark)
            .copyWith(platform: TargetPlatform.macOS),
        home: BriskLockScreen(
          service: service,
          language: AppLanguage.fa,
          autoPromptTouchId: false,
          animationsEnabled: false,
          forceMobilePinPad: false,
          onLogout: () {},
        ),
      ),
    );
    await tester.pump();

    final clock = find.byKey(const ValueKey('lock-screen-clock'));
    expect(clock, findsOneWidget);
    expect(tester.getRect(clock).top, greaterThanOrEqualTo(38.0));
    final text = tester.widget<Text>(clock).data ?? '';
    expect(RegExp(r'[۰-۹]').hasMatch(text), isTrue);
    expect(RegExp(r'[0-9]').hasMatch(text), isFalse);
  });

  testWidgets('LoginScreen shows neutral placeholder hints with empty server field',
      (tester) async {
    final ctrl = _makeController(defaultHomeserverUrl: '');
    ctrl.authPhase = AuthPhase.loggedOut;
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: _briskTheme(Brightness.dark),
        home: LoginScreen(
          controller: ctrl,
          initialShowOnboarding: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final serverField = tester.widget<TextField>(find.byType(TextField).first);
    expect(serverField.controller?.text, isEmpty);
    expect(find.text('https://matrix.example.org'), findsOneWidget);
  });

  testWidgets('InviteCardPanel warns on unencrypted and omits lock on encrypted',
      (tester) async {
    const encryptedRoom = RoomSummary(
      id: '!enc:example.org',
      displayName: 'Design Team',
      lastMessage: 'Updated tokens',
      unreadCount: 0,
      isDirect: false,
      isEncrypted: true,
      encryptionState: RoomEncryptionState.encrypted,
      isAdminRoom: false,
      isPinned: false,
      isInvite: true,
      memberCount: 5,
    );
    const plainRoom = RoomSummary(
      id: '!plain:example.org',
      displayName: 'Public Lobby',
      lastMessage: 'Welcome!',
      unreadCount: 0,
      isDirect: false,
      isEncrypted: false,
      encryptionState: RoomEncryptionState.notEncrypted,
      isAdminRoom: false,
      isPinned: false,
      isInvite: true,
      memberCount: 12,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: _briskTheme(Brightness.dark),
        home: Scaffold(
          body: InviteCardPanel(
            room: encryptedRoom,
            strings: AppStrings(AppLanguage.en),
            onAccept: () {},
            onDecline: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('End-to-end encrypted'), findsNothing);
    expect(find.byIcon(LucideIcons.shieldOff), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        theme: _briskTheme(Brightness.light),
        home: Scaffold(
          body: InviteCardPanel(
            room: plainRoom,
            strings: AppStrings(AppLanguage.fa),
            onAccept: () {},
            onDecline: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('رمزگذاری نشده'), findsOneWidget);
    expect(find.byIcon(LucideIcons.shieldOff), findsOneWidget);
    expect(find.textContaining('۱۲'), findsOneWidget);
  });

  testWidgets('NewChatDialog group tab warns when encryption is disabled',
      (tester) async {
    final ctrl = _makeController();
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: _briskTheme(Brightness.dark),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showNewChatDialog(ctx, ctrl),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text(ctrl.strings.tabGroup));
    await tester.pumpAndSettle();
    expect(find.byIcon(LucideIcons.triangleAlert), findsNothing);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.byIcon(LucideIcons.triangleAlert), findsOneWidget);
    expect(find.text('@alice:example.org, bob'), findsOneWidget);
  });
}

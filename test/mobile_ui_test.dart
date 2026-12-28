import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/mobile/mobile_bottom_tab_bar.dart';
import 'package:brisk/ui/mobile/mobile_chat_list_view.dart';
import 'package:brisk/ui/mobile/mobile_motion.dart';
import 'package:brisk/ui/mobile/mobile_shell.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _NoopLock extends AppLockService {
  @override
  Future<void> initialize() async {}

  @override
  bool get isLocked => false;

  @override
  bool get isEnabled => false;
}

Widget _wrapMobile(AppController controller, Widget child) {
  return MaterialApp(
    theme: BriskTheme.build(Brightness.dark, BriskAccent.azure, preset: BriskThemePreset.nightBlue),
    home: child,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('MobileShell navigates chats -> timeline -> back and switches tabs', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = AppController(
      matrixService: FakeMatrixService(),
      secureStorage: InMemorySecureStorage(),
      appLockService: _NoopLock(),
      storePathResolver: () async => '/tmp/brisk_mobile_test',
    );
    ctrl.animationsEnabled = false;
    await ctrl.login(
      homeserverUrl: 'https://matrix.example.com',
      username: 'alice',
      password: 'password123',
    );

    await tester.pumpWidget(
      _wrapMobile(ctrl, MobileShell(controller: ctrl)),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MobileChatListView), findsOneWidget);
    expect(find.byType(MobileGlassTabBar), findsOneWidget);
    expect(find.text('Saved Messages'), findsOneWidget);
    expect(find.text('Sara'), findsOneWidget);

    // Switch to Calls tab
    await tester.tap(find.text('Calls'));
    await tester.pumpAndSettle();
    expect(find.text('Calls'), findsWidgets);

    // Switch back to Chats tab and open Sara
    await tester.tap(find.text('Chats').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sara'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(MobileTimelineView), findsOneWidget);
    expect(find.text('سلام، حالت چطوره؟'), findsOneWidget);

    // Navigate back to chat list
    await tester.tap(find.byIcon(LucideIcons.chevronLeftDir).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(MobileTimelineView), findsNothing);
    expect(find.byType(MobileChatListView), findsOneWidget);

    ctrl.dispose();
  });

  testWidgets('MobileSwipeToReply triggers callback in LTR and RTL', (tester) async {
    var ltrReplies = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: BriskTheme.build(Brightness.dark, BriskAccent.azure, preset: BriskThemePreset.nightBlue),
        home: Scaffold(
          body: Center(
            child: MobileSwipeToReply(
              onReply: () => ltrReplies++,
              child: const SizedBox(width: 260, height: 60, child: Text('Hello')),
            ),
          ),
        ),
      ),
    );
    await tester.drag(find.text('Hello'), const Offset(-90, 0));
    await tester.pumpAndSettle();
    expect(ltrReplies, 1);

    var rtlReplies = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: BriskTheme.build(Brightness.dark, BriskAccent.azure, preset: BriskThemePreset.nightBlue),
        home: Scaffold(
          body: Directionality(
            textDirection: TextDirection.rtl,
            child: Center(
              child: MobileSwipeToReply(
                isRtl: true,
                onReply: () => rtlReplies++,
                child: const SizedBox(width: 260, height: 60, child: Text('سلام')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.drag(find.text('سلام'), const Offset(90, 0));
    await tester.pumpAndSettle();
    expect(rtlReplies, 1);
  });

  testWidgets('MobileChatListView renders cleanly in Persian RTL', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = AppController(
      matrixService: FakeMatrixService(),
      secureStorage: InMemorySecureStorage(),
      appLockService: _NoopLock(),
      storePathResolver: () async => '/tmp/brisk_mobile_rtl',
    );
    ctrl.animationsEnabled = false;
    ctrl.language = AppLanguage.fa;
    await ctrl.login(
      homeserverUrl: 'https://matrix.example.com',
      username: 'alice',
      password: 'password123',
    );

    await tester.pumpWidget(
      _wrapMobile(
        ctrl,
        Directionality(
          textDirection: TextDirection.rtl,
          child: MobileShell(controller: ctrl),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('گفتگوها'), findsWidgets);
    expect(find.text('پیام‌های ذخیره‌شده'), findsOneWidget);

    ctrl.dispose();
  });
}

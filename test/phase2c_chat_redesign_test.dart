import 'dart:async';
import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/presence_store.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/chat_list_pane.dart';
import 'package:brisk/ui/message_bubble.dart';
import 'package:brisk/ui/mobile/mobile_bottom_tab_bar.dart';
import 'package:brisk/ui/mobile/mobile_chat_list_view.dart';
import 'package:brisk/ui/mobile/mobile_shell.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:brisk/ui/shell_screen.dart';
import 'package:brisk/ui/timeline_pane.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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

class Phase2cFixtureMatrix extends FakeMatrixService {
  Phase2cFixtureMatrix({required this.isPersian});

  final bool isPersian;

  static const String dmRoomId = '!sara:matrix.example.org';
  static const String teamRoomId = '!design:matrix.example.org';
  static const String typingRoomId = '!amir:matrix.example.org';
  static const String draftRoomId = '!nadia:matrix.example.org';
  static const String unencRoomId = '!legacy:matrix.example.org';
  static const String unknownEncRoomId = '!verify:matrix.example.org';
  static const String adminRoomId = '!admin:matrix.example.org';
  static const String launchRoomId = '!launch:matrix.example.org';
  static const String inviteRoomId = '!sec:matrix.example.org';

  static const String meId = '@alex:matrix.example.org';
  static const String saraId = '@sara:matrix.example.org';
  static const String amirId = '@amir:matrix.example.org';
  static const String nadiaId = '@nadia:matrix.example.org';

  final _typingCtrl = StreamController<TypingUpdateEvent>.broadcast();
  final _presenceCtrl = StreamController<PresenceUpdateEvent>.broadcast();

  @override
  Stream<TypingUpdateEvent> get typingStream => _typingCtrl.stream;

  @override
  Stream<PresenceUpdateEvent> get presenceStream => _presenceCtrl.stream;

  void emitLiveState() {
    _presenceCtrl.add(
      const PresenceUpdateEvent(
        userId: saraId,
        state: 'online',
        currentlyActive: true,
        lastActiveAgoMs: 0,
      ),
    );
    _typingCtrl.add(
      const TypingUpdateEvent(
        roomId: typingRoomId,
        userIds: <String>[amirId],
      ),
    );
  }

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async {
    return SessionInfo(
      userId: meId,
      deviceId: 'BRISK2C',
      homeserverUrl: 'https://matrix.example.org',
      serverName: 'matrix.example.org',
      accessToken: 'fixture-token',
    );
  }

  @override
  Future<MyProfile?> getMyProfile() async {
    return MyProfile(
      userId: meId,
      displayName: isPersian ? 'الکس مرسی' : 'Alex Mercer',
    );
  }

  @override
  Future<List<RoomSummary>> loadRooms() async {
    final now = DateTime.now();
    final todayMs = DateTime(now.year, now.month, now.day, 14, 42).millisecondsSinceEpoch;
    final yesterdayMs = DateTime(now.year, now.month, now.day)
        .subtract(const Duration(hours: 10))
        .millisecondsSinceEpoch;
    final weekdayMs = DateTime(now.year, now.month, now.day)
        .subtract(const Duration(days: 3))
        .millisecondsSinceEpoch;
    final olderMs = DateTime(now.year, now.month, now.day)
        .subtract(const Duration(days: 24))
        .millisecondsSinceEpoch;
    return <RoomSummary>[
      RoomSummary(
        id: dmRoomId,
        displayName: isPersian ? 'سارا احمدی' : 'Sara Ahmadi',
        lastMessage: isPersian
            ? 'در هر دو تم روشن و تیره خیلی تمیز شده است.'
            : 'سلام! گزارش پرفورمنس آماده شد',
        unreadCount: 2,
        isDirect: true,
        isEncrypted: true,
        encryptionState: RoomEncryptionState.encrypted,
        isAdminRoom: false,
        isPinned: true,
        memberCount: 2,
        lastTimestampMs: todayMs,
        directPeerUserId: saraId,
      ),
      RoomSummary(
        id: teamRoomId,
        displayName: isPersian
            ? 'تیم مهندسی زیرساخت و معماری سامانه'
            : 'Architecture & Platform Engineering Leads',
        lastMessage: isPersian
            ? 'آیکن‌های جدید بدون بلور تایید شدند'
            : 'New zero-blur icons approved for release',
        unreadCount: 6,
        isDirect: false,
        isEncrypted: true,
        encryptionState: RoomEncryptionState.encrypted,
        isAdminRoom: false,
        isPinned: true,
        memberCount: 8,
        lastTimestampMs: todayMs - 14 * 60 * 1000,
      ),
      RoomSummary(
        id: typingRoomId,
        displayName: isPersian ? 'امیر کریمی' : 'Amir Karimi',
        lastMessage: isPersian
            ? 'نسخه اندروید را روی گوشی تست کردم'
            : 'Tested the Android build on hardware',
        unreadCount: 0,
        isDirect: true,
        isEncrypted: true,
        encryptionState: RoomEncryptionState.encrypted,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: todayMs - 45 * 60 * 1000,
        directPeerUserId: amirId,
      ),
      RoomSummary(
        id: draftRoomId,
        displayName: isPersian ? 'مریم 🌿' : 'Nadia ⚡',
        lastMessage: isPersian
            ? 'لطفاً زمان جلسه فردا را هماهنگ کن'
            : 'Can we confirm tomorrow’s design review?',
        unreadCount: 0,
        isDirect: true,
        isEncrypted: true,
        encryptionState: RoomEncryptionState.encrypted,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: yesterdayMs,
        directPeerUserId: nadiaId,
      ),
      RoomSummary(
        id: unencRoomId,
        displayName: isPersian ? 'اعلان‌های عمومی' : 'Public Announcements',
        lastMessage: isPersian
            ? 'این گفتگو رمزنگاری سرتاسری ندارد'
            : 'Quarterly roadmap posted for review',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        encryptionState: RoomEncryptionState.notEncrypted,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 42,
        lastTimestampMs: weekdayMs,
      ),
      RoomSummary(
        id: unknownEncRoomId,
        displayName: isPersian ? 'اتاق پشتیبانی' : 'Legacy Bridge',
        lastMessage: isPersian
            ? 'در حال بررسی وضعیت رمزنگاری'
            : 'Checking bridge encryption state',
        unreadCount: 0,
        isDirect: true,
        isEncrypted: false,
        encryptionState: RoomEncryptionState.unknown,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: olderMs,
        directPeerUserId: '@bridge:matrix.example.org',
      ),
      RoomSummary(
        id: adminRoomId,
        displayName: isPersian ? 'پنل مدیریت سرور' : 'Server Admin',
        lastMessage: isPersian
            ? 'وضعیت سیستم عادی است'
            : 'All services nominal · 0 alerts',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: false,
        encryptionState: RoomEncryptionState.notEncrypted,
        isAdminRoom: true,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: yesterdayMs,
      ),
    ];
  }

  @override
  Future<List<RoomMember>> loadRoomMembers(String roomId) async {
    return <RoomMember>[
      RoomMember(
        userId: meId,
        displayName: isPersian ? 'الکس' : 'Alex',
        powerLevel: 50,
        role: 'moderator',
      ),
      RoomMember(
        userId: saraId,
        displayName: isPersian ? 'سارا احمدی' : 'Sara Ahmadi',
        powerLevel: 0,
        role: 'member',
      ),
      RoomMember(
        userId: amirId,
        displayName: isPersian ? 'امیر کریمی' : 'Amir Karimi',
        powerLevel: 0,
        role: 'member',
      ),
      RoomMember(
        userId: nadiaId,
        displayName: isPersian ? 'نادیا رحیمی' : 'Nadia Rahimi',
        powerLevel: 0,
        role: 'member',
      ),
    ];
  }

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async {
    final now = DateTime.now();
    final base = DateTime(now.year, now.month, now.day, 14, 30).millisecondsSinceEpoch;
    final saraName = isPersian ? 'سارا احمدی' : 'Sara Ahmadi';
    final meName = isPersian ? 'الکس' : 'Alex';
    if (roomId == unencRoomId) {
      return <ChatMessage>[
        ChatMessage(
          id: '\$u1',
          roomId: roomId,
          senderId: amirId,
          senderName: isPersian ? 'امیر کریمی' : 'Amir Karimi',
          body: isPersian
              ? 'این اتاق عمومی رمزنگاری سرتاسری ندارد؛ هشدار باید در هدر و لیست دیده شود.'
              : 'This public room is unencrypted — verify the warning shows in both list and header.',
          timestampMs: base,
          isOwn: false,
        ),
        ChatMessage(
          id: '\$u2',
          roomId: roomId,
          senderId: meId,
          senderName: meName,
          body: isPersian
              ? 'Just checking mixed English inside Persian UI — meta stays right.'
              : 'سلام! پیام فارسی داخل رابط انگلیسی — ساعت و تیک باید سمت چپ بماند.',
          timestampMs: base + 60 * 1000,
          isOwn: true,
          deliveryStatus: DeliveryStatus.read,
        ),
      ];
    }
    if (roomId == adminRoomId) {
      return <ChatMessage>[
        ChatMessage(
          id: '\$a1',
          roomId: roomId,
          senderId: amirId,
          senderName: isPersian ? 'امیر کریمی' : 'Amir Karimi',
          body: isPersian
              ? 'سوییچر سه حالته کنسول، گفتگو و ربات بسیار تمیزتر شد.'
              : 'Single 3-segment Console | Chat | Bot switcher keeps the admin room uncluttered.',
          timestampMs: base,
          isOwn: false,
        ),
      ];
    }
    if (roomId != dmRoomId) {
      return <ChatMessage>[
        ChatMessage(
          id: '\$other-1',
          roomId: roomId,
          senderId: amirId,
          senderName: isPersian ? 'امیر کریمی' : 'Amir Karimi',
          body: isPersian ? 'سلام، گزارش آماده است.' : 'Hi, the report is ready.',
          timestampMs: base,
          isOwn: false,
        ),
      ];
    }
    return <ChatMessage>[
      ChatMessage(
        id: '\$m1',
        roomId: dmRoomId,
        senderId: saraId,
        senderName: saraName,
        body: isPersian
            ? 'سلام! چیدمان جدید پیام‌ها در حالت فارسی و انگلیسی را بررسی کردی؟'
            : 'سلام! گزارش پرفورمنس روی اندروید آماده شد، فریم‌تایم کاملاً زیر ۱۲ میلی‌ثانیه مونده.',
        timestampMs: base,
        isOwn: false,
      ),
      ChatMessage(
        id: '\$m2',
        roomId: dmRoomId,
        senderId: meId,
        senderName: meName,
        body: isPersian
            ? 'بله — پیام‌های من همیشه سمت راست و پیام‌های شما سمت چپ می‌ماند.'
            : 'Yes — my messages stay on the right and yours stay on the left in both languages.',
        timestampMs: base + 60 * 1000,
        isOwn: true,
        deliveryStatus: DeliveryStatus.read,
      ),
      ChatMessage(
        id: '\$m3',
        roomId: dmRoomId,
        senderId: saraId,
        senderName: saraName,
        replyToEventId: '\$m2',
        body: isPersian
            ? 'عالیه! قبل از انتشار، تنظیمات را برای @ops:matrix.example.org هم بفرست.'
            : 'Awesome — please share the token snippet with @ops:matrix.example.org too.',
        timestampMs: base + 120 * 1000,
        isOwn: false,
        reactions: const <ReactionCount>[
          ReactionCount(key: '👍', count: 2, reactedByMe: true),
        ],
      ),
      if (isPersian)
        ChatMessage(
          id: '\$m3b',
          roomId: dmRoomId,
          senderId: saraId,
          senderName: saraName,
          body: 'Checking turn:matrix.example.org:3478 latency on 4G now.',
          timestampMs: base + 150 * 1000,
          isOwn: false,
        ),
      ChatMessage(
        id: '\$m4',
        roomId: dmRoomId,
        senderId: meId,
        senderName: meName,
        body: isPersian
            ? 'این هم نمونه کد تایید شده:\n```dart\nfinal colors = context.briskColors;\n```'
            : 'Here is the verified token snippet:\n```dart\nfinal colors = context.briskColors;\n```',
        timestampMs: base + 180 * 1000,
        isOwn: true,
        deliveryStatus: DeliveryStatus.sent,
      ),
      ChatMessage(
        id: '\$m5',
        roomId: dmRoomId,
        senderId: meId,
        senderName: meName,
        body: isPersian
            ? 'در حال ارسال چک‌لیست انتشار…'
            : 'Uploading the release checklist now…',
        timestampMs: base + 240 * 1000,
        isOwn: true,
        deliveryStatus: DeliveryStatus.sending,
      ),
      ChatMessage(
        id: '\$m6',
        roomId: dmRoomId,
        senderId: meId,
        senderName: meName,
        body: isPersian
            ? 'پیام آزمایشی ناموفق برای تلاش مجدد'
            : 'Failed delivery check — tap to retry',
        timestampMs: base + 280 * 1000,
        isOwn: true,
        deliveryStatus: DeliveryStatus.failed,
      ),
    ];
  }

  @override
  Future<void> dispose() async {
    await _typingCtrl.close();
    await _presenceCtrl.close();
    await super.dispose();
  }
}

Future<AppController> buildPhase2cController({
  required WidgetTester tester,
  required bool isPersian,
  required Brightness brightness,
  bool selectDmRoom = true,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final matrix = Phase2cFixtureMatrix(isPersian: isPersian);
  final presence = PresenceStore();
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    appLockService: _NoopLock(),
    presenceStore: presence,
    storePathResolver: () async =>
        '/tmp/brisk_phase2c_${isPersian ? 'fa' : 'en'}_${brightness.name}',
  );
  ctrl.animationsEnabled = false;
  ctrl.language = isPersian ? AppLanguage.fa : AppLanguage.en;
  ctrl.setThemePreset(
    brightness == Brightness.dark
        ? BriskThemePreset.nightBlue
        : BriskThemePreset.dayCrisp,
  );
  await tester.runAsync(() async {
    await ctrl.login(
      homeserverUrl: 'https://matrix.example.org',
      username: 'alex',
      password: 'fixture-password',
    );
    matrix.emitLiveState();
    await ctrl.toggleMute(Phase2cFixtureMatrix.teamRoomId);
    ctrl.updateDraft(
      Phase2cFixtureMatrix.draftRoomId,
      isPersian ? 'ساعت ۳ بعدازظهر خوبه' : '3 PM works great for me',
    );
    if (selectDmRoom) {
      await ctrl.selectRoom(Phase2cFixtureMatrix.dmRoomId);
    }
  });
  return ctrl;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Phase 2C static hygiene across all rebuilt files', () {
    test('zero BackdropFilter, ImageFilter.blur, BriskGlassSurface, repeat loops, or banned hexes', () {
      const files = <String>[
        'lib/ui/chat_list_pane.dart',
        'lib/ui/shell_screen.dart',
        'lib/ui/widgets/folder_rail.dart',
        'lib/ui/mobile/mobile_chat_list_view.dart',
        'lib/ui/mobile/mobile_bottom_tab_bar.dart',
        'lib/ui/message_bubble.dart',
        'lib/ui/timeline_pane.dart',
        'lib/ui/mobile/mobile_timeline_view.dart',
        'lib/ui/widgets/media_album_bubble.dart',
      ];
      const bannedTokens = <String>[
        'BackdropFilter',
        'ImageFilter.blur',
        'MaskFilter.blur',
        'BriskGlassSurface',
        '.repeat(',
        '0xFF17212B',
        '0xFF0E1621',
        '0xFF182533',
        '0xFF2B5278',
        '0xFF2EA6FF',
        '0xFF3390EC',
        '0xFFE0F7D2',
      ];

      for (final path in files) {
        final raw = File(path).readAsStringSync();
        for (final token in bannedTokens) {
          expect(
            raw.contains(token),
            isFalse,
            reason: 'Banned token "$token" found in $path',
          );
        }
      }
    });
  });

  group('Phase 2C physical message alignment (mine right, others left in EN & FA)', () {
    for (final direction in TextDirection.values) {
      final isPersian = direction == TextDirection.rtl;

      testWidgets('Desktop MessageBubble & TimelinePane keep outgoing right and incoming left (${direction.name})', (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ctrl = await buildPhase2cController(
          tester: tester,
          isPersian: isPersian,
          brightness: Brightness.dark,
        );
        addTearDown(ctrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
            home: Directionality(
              textDirection: direction,
              child: Scaffold(
                body: TimelinePane(controller: ctrl),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.takeException(), isNull);

        final incomingText = isPersian
            ? 'سلام! چیدمان جدید پیام‌ها در حالت فارسی و انگلیسی را بررسی کردی؟'
            : 'سلام! گزارش پرفورمنس روی اندروید آماده شد، فریم‌تایم کاملاً زیر ۱۲ میلی‌ثانیه مونده.';
        final outgoingText = isPersian
            ? 'بله — پیام‌های من همیشه سمت راست و پیام‌های شما سمت چپ می‌ماند.'
            : 'Yes — my messages stay on the right and yours stay on the left in both languages.';

        final incomingCenter = tester.getCenter(find.text(incomingText).last);
        final outgoingCenter = tester.getCenter(find.text(outgoingText).last);
        expect(
          outgoingCenter.dx,
          greaterThan(incomingCenter.dx),
          reason: 'Desktop outgoing ($outgoingCenter) must be physically right of incoming ($incomingCenter) in ${direction.name}',
        );
      });

      testWidgets('MobileTimelineView keeps outgoing right and incoming left (${direction.name})', (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ctrl = await buildPhase2cController(
          tester: tester,
          isPersian: isPersian,
          brightness: Brightness.light,
        );
        addTearDown(ctrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: Directionality(
              textDirection: direction,
              child: MobileTimelineView(
                controller: ctrl,
                onBack: () {},
                onOpenProfile: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.takeException(), isNull);

        final incomingText = isPersian
            ? 'سلام! چیدمان جدید پیام‌ها در حالت فارسی و انگلیسی را بررسی کردی؟'
            : 'سلام! گزارش پرفورمنس روی اندروید آماده شد، فریم‌تایم کاملاً زیر ۱۲ میلی‌ثانیه مونده.';
        final outgoingText = isPersian
            ? 'بله — پیام‌های من همیشه سمت راست و پیام‌های شما سمت چپ می‌ماند.'
            : 'Yes — my messages stay on the right and yours stay on the left in both languages.';

        // Scroll slightly toward older messages in reverse timeline so $m1 & $m2 are mounted.
        final scrollable = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.text(incomingText),
          200,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();

        final incomingCenter = tester.getCenter(find.text(incomingText).last);
        final outgoingCenter = tester.getCenter(find.text(outgoingText).last);
        expect(
          outgoingCenter.dx,
          greaterThan(incomingCenter.dx),
          reason: 'Mobile outgoing ($outgoingCenter) must be physically right of incoming ($incomingCenter) in ${direction.name}',
        );
      });
    }
  });

  group('Phase 2C responsive & zero-blur matrix (390x844, 768x1024, 1280x800)', () {
    final configs = <(Size, Brightness, bool)>[
      (const Size(390, 844), Brightness.light, false),
      (const Size(390, 844), Brightness.dark, true),
      (const Size(768, 1024), Brightness.light, true),
      (const Size(768, 1024), Brightness.dark, false),
      (const Size(1280, 800), Brightness.light, false),
      (const Size(1280, 800), Brightness.dark, true),
    ];

    for (final (viewport, brightness, isPersian) in configs) {
      final tag =
          '${viewport.width.toInt()}x${viewport.height.toInt()} ${brightness.name} ${isPersian ? 'fa' : 'en'}';

      testWidgets('zero BackdropFilter and zero overflow on $tag', (tester) async {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ctrl = await buildPhase2cController(
          tester: tester,
          isPersian: isPersian,
          brightness: brightness,
        );
        addTearDown(ctrl.dispose);

        final dir = isPersian ? TextDirection.rtl : TextDirection.ltr;
        final isMobile = viewport.width < 600;

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(brightness, BriskAccent.azure),
            home: Directionality(
              textDirection: dir,
              child: isMobile
                  ? MobileShell(controller: ctrl)
                  : ShellScreen(controller: ctrl),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.takeException(), isNull);
        if (isMobile) {
          expect(find.byType(MobileChatListView), findsOneWidget);
          expect(find.byType(MobileGlassTabBar), findsOneWidget);
        } else {
          expect(find.byType(ChatListPane), findsOneWidget);
          expect(find.byType(TimelinePane), findsOneWidget);
          expect(find.byType(MessageBubble), findsWidgets);
        }
      });
    }
  });
}

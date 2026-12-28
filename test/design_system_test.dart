import 'dart:io';
import 'dart:math' as math;

import 'package:brisk/core/theme.dart';
import 'package:brisk/core/wallpapers.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/ui/design/design_system.dart';
import 'package:brisk/ui/widgets/brisk_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double _channelLuminance(double c) =>
    c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _relativeLuminance(Color color) =>
    0.2126 * _channelLuminance(color.r) +
    0.7152 * _channelLuminance(color.g) +
    0.0722 * _channelLuminance(color.b);

double _contrastRatio(Color fg, Color bg) {
  final l1 = _relativeLuminance(fg);
  final l2 = _relativeLuminance(bg);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('BriskColors & ThemeData contract', () {
    test('registers BriskColors and Vazirmatn in both Light and Dark themes', () {
      for (final brightness in Brightness.values) {
        final theme = BriskTheme.build(brightness, BriskAccent.azure);
        final colors = theme.extension<BriskColors>();
        final palette = theme.extension<BriskPalette>();

        expect(colors, isNotNull);
        expect(palette, isNotNull);
        expect(theme.textTheme.bodyMedium?.fontFamily, BriskType.fontFamily);
        expect(colors, equals(BriskColors.forBrightness(brightness)));
      }
    });

    test('all declared Light and Dark text/meta/brand/status pairs meet WCAG 2.1 AA (>= 4.5:1)', () {
      void verifyTheme(String label, BriskColors c) {
        final pairs = <(String, Color, Color)>[
          ('textPrimary on canvas', c.textPrimary, c.canvas),
          ('textPrimary on surface1', c.textPrimary, c.surface1),
          ('textPrimary on surface2', c.textPrimary, c.surface2),
          ('textPrimary on elevated', c.textPrimary, c.elevated),
          ('textPrimary on bubbleIncoming', c.textPrimary, c.bubbleIncoming),
          ('textSecondary on canvas', c.textSecondary, c.canvas),
          ('textSecondary on surface1', c.textSecondary, c.surface1),
          ('textSecondary on surface2', c.textSecondary, c.surface2),
          ('textSecondary on incomingQuoteBg', c.textSecondary, c.incomingQuoteBg),
          ('textMuted on canvas', c.textMuted, c.canvas),
          ('textMuted on surface1', c.textMuted, c.surface1),
          ('textMuted on surface2', c.textMuted, c.surface2),
          ('textMuted on surfaceHover', c.textMuted, c.surfaceHover),
          ('textMuted on surfaceSelected', c.textMuted, c.surfaceSelected),
          ('textMuted on elevated', c.textMuted, c.elevated),
          ('brandOnPrimary on brandPrimary', c.brandOnPrimary, c.brandPrimary),
          ('brandOnPrimary on brandPrimaryHover', c.brandOnPrimary, c.brandPrimaryHover),
          ('brandText on surface1', c.brandText, c.surface1),
          ('brandText on surfaceSelected', c.brandText, c.surfaceSelected),
          ('glacierAccent on surface1', c.glacierAccent, c.surface1),
          ('glacierAccent on canvas', c.glacierAccent, c.canvas),
          ('glacierAccent on glacierSubtle', c.glacierAccent, c.glacierSubtle),
          ('glacierAccent on incomingQuoteBg', c.glacierAccent, c.incomingQuoteBg),
          ('bubbleOutgoingText on bubbleOutgoing', c.bubbleOutgoingText, c.bubbleOutgoing),
          ('bubbleOutgoingMeta on bubbleOutgoing', c.bubbleOutgoingMeta, c.bubbleOutgoing),
          ('bubbleOutgoingRead on bubbleOutgoing', c.bubbleOutgoingRead, c.bubbleOutgoing),
          ('bubbleOutgoingText on bubbleOutgoingQuoteBg', c.bubbleOutgoingText, c.bubbleOutgoingQuoteBg),
          ('bubbleOutgoingMeta on bubbleOutgoingQuoteBg', c.bubbleOutgoingMeta, c.bubbleOutgoingQuoteBg),
          ('bubbleOutgoingRead on bubbleOutgoingQuoteBg', c.bubbleOutgoingRead, c.bubbleOutgoingQuoteBg),
          ('statusOnline on surface1', c.statusOnline, c.surface1),
          ('statusWarning on statusWarningSubtle', c.statusWarning, c.statusWarningSubtle),
          ('statusWarning on surface1', c.statusWarning, c.surface1),
          ('brandOnPrimary on statusDanger', c.brandOnPrimary, c.statusDanger),
          ('statusDangerText on surface1', c.statusDangerText, c.surface1),
          ('statusDangerText on statusDangerSubtle', c.statusDangerText, c.statusDangerSubtle),
        ];

        for (final (name, fg, bg) in pairs) {
          final ratio = _contrastRatio(fg, bg);
          expect(
            ratio,
            greaterThanOrEqualTo(4.5),
            reason: '$label "$name" contrast ${ratio.toStringAsFixed(2)}:1 < 4.5:1',
          );
        }
      }

      verifyTheme('Light', BriskColors.light);
      verifyTheme('Dark', BriskColors.dark);
    });

    test('typography & physical bubble radius rules hold', () {
      final faBody = BriskType.body(isPersian: true);
      final enBody = BriskType.body(isPersian: false);
      final micro = BriskType.micro();
      final mono = BriskType.mono();

      expect(faBody.fontFamily, 'Vazirmatn');
      expect(enBody.fontFamily, 'Vazirmatn');
      expect(faBody.letterSpacing, 0.0);
      expect(faBody.height, inInclusiveRange(1.50, 1.65));
      expect(enBody.height, inInclusiveRange(1.30, 1.45));
      expect(micro.fontFeatures, contains(const FontFeature.tabularFigures()));
      expect(mono.fontFamily, 'monospace');

      final outSingle = BriskRadius.outgoingBubble(
        isFirstInGroup: true,
        isLastInGroup: true,
      );
      expect(outSingle.bottomRight, const Radius.circular(BriskRadius.rXs));
      expect(outSingle.bottomLeft, const Radius.circular(BriskRadius.rLg));

      final inSingle = BriskRadius.incomingBubble(
        isFirstInGroup: true,
        isLastInGroup: true,
      );
      expect(inSingle.bottomLeft, const Radius.circular(BriskRadius.rXs));
      expect(inSingle.bottomRight, const Radius.circular(BriskRadius.rLg));
    });

    test('source files contain zero legacy third-party hexes, zero BackdropFilter, and zero repeat loops', () {
      const bannedHexes = <String>[
        '0xFF17212B',
        '0xFF0E1621',
        '0xFF182533',
        '0xFF2B5278',
        '0xFF2EA6FF',
        '0xFF3390EC',
        '0xFFE0F7D2',
      ];

      final designDir = Directory('lib/ui/design');
      expect(designDir.existsSync(), isTrue);

      final designFiles = designDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();

      final themeFiles = <File>[
        File('lib/core/theme.dart'),
        File('lib/core/wallpapers.dart'),
        File('lib/ui/widgets/brisk_icons.dart'),
        ...designFiles,
      ];

      for (final file in themeFiles) {
        final content = file.readAsStringSync().toUpperCase();
        for (final hex in bannedHexes) {
          expect(
            content.contains(hex.toUpperCase()),
            isFalse,
            reason: 'Banned legacy hex $hex found in ${file.path}',
          );
        }
      }

      for (final file in [...designFiles, File('lib/ui/widgets/brisk_icons.dart')]) {
        final raw = file.readAsStringSync();
        expect(
          raw.contains('BackdropFilter'),
          isFalse,
          reason: 'BackdropFilter banned in ${file.path}',
        );
        expect(
          raw.contains('ImageFilter.blur'),
          isFalse,
          reason: 'ImageFilter.blur banned in ${file.path}',
        );
        expect(
          raw.contains('.repeat('),
          isFalse,
          reason: 'Perpetual .repeat() banned in ${file.path}',
        );
      }
    });
  });

  group('Shared design components render cleanly across Light/Dark × LTR/RTL × Compact/Desktop', () {
    final matrix = <(Brightness, TextDirection, Size)>[
      (Brightness.light, TextDirection.ltr, const Size(390, 844)),
      (Brightness.dark, TextDirection.ltr, const Size(390, 844)),
      (Brightness.light, TextDirection.rtl, const Size(390, 844)),
      (Brightness.dark, TextDirection.rtl, const Size(390, 844)),
      (Brightness.light, TextDirection.ltr, const Size(1280, 800)),
      (Brightness.dark, TextDirection.rtl, const Size(1280, 800)),
    ];

    for (final (brightness, direction, viewport) in matrix) {
      final isPersian = direction == TextDirection.rtl;
      final label =
          '${brightness.name} ${direction.name} ${viewport.width.toInt()}x${viewport.height.toInt()}';

      testWidgets('renders all shared components without overflow ($label)', (tester) async {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final searchCtrl = TextEditingController(
          text: isPersian ? 'سارا' : 'Sara',
        );
        addTearDown(searchCtrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(brightness, BriskAccent.azure),
            home: Directionality(
              textDirection: direction,
              child: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      BriskStatusBanner(
                        message: isPersian
                            ? 'آفلاین — پیام‌ها در صف ذخیره می‌شوند'
                            : 'Offline — messages queue until reconnected',
                        variant: BriskStatusBannerVariant.offline,
                        actionLabel: isPersian ? 'تلاش مجدد' : 'Retry',
                        onAction: () {},
                        isPersian: isPersian,
                      ),
                      BriskStatusBanner(
                        message: isPersian ? 'خطای اتصال به سرور' : 'Could not reach server',
                        variant: BriskStatusBannerVariant.error,
                        isPersian: isPersian,
                      ),
                      Padding(
                        padding: const EdgeInsets.all(BriskSpacing.sp12),
                        child: BriskSearchField(
                          controller: searchCtrl,
                          hintText: isPersian ? 'جستجوی گفتگوها…' : 'Search chats…',
                          isPersian: isPersian,
                        ),
                      ),
                      BriskSectionHeader(
                        title: isPersian ? 'پین‌شده' : 'Pinned',
                        count: 2,
                        isPersian: isPersian,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: BriskSpacing.sp16),
                        child: Row(
                          children: [
                            BriskAvatar(
                              initials: isPersian ? 'س' : 'SA',
                              size: 44,
                              isOnline: true,
                              semanticsLabel: 'Sara avatar',
                            ),
                            const SizedBox(width: BriskSpacing.sp12),
                            const BriskChatRowTrailingBadges(
                              isPinned: true,
                              unreadCount: 1420,
                              isMuted: false,
                            ),
                            const SizedBox(width: BriskSpacing.sp8),
                            const BriskBadge(count: 12, muted: true),
                            const SizedBox(width: BriskSpacing.sp8),
                            const BriskE2eeIndicator(verified: true, label: 'E2EE'),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(BriskSpacing.sp12),
                        child: Wrap(
                          spacing: BriskSpacing.sp8,
                          runSpacing: BriskSpacing.sp8,
                          children: [
                            BriskButton(
                              label: isPersian ? 'ارسال' : 'Send',
                              onPressed: () {},
                              variant: BriskButtonVariant.primary,
                              isPersian: isPersian,
                            ),
                            BriskButton(
                              label: isPersian ? 'لغو' : 'Cancel',
                              onPressed: () {},
                              variant: BriskButtonVariant.secondary,
                              isPersian: isPersian,
                            ),
                            BriskButton(
                              label: isPersian ? 'بیشتر' : 'More',
                              onPressed: () {},
                              variant: BriskButtonVariant.ghost,
                              isPersian: isPersian,
                            ),
                            BriskButton(
                              label: isPersian ? 'حذف' : 'Delete',
                              onPressed: () {},
                              variant: BriskButtonVariant.destructive,
                              isPersian: isPersian,
                            ),
                            BriskButton(
                              label: isPersian ? 'غیرفعال' : 'Disabled',
                              onPressed: null,
                              isPersian: isPersian,
                            ),
                            BriskIconButton(
                              key: const ValueKey('test-icon-btn'),
                              icon: const Icon(Icons.search_rounded),
                              tooltip: 'Search',
                              onPressed: () {},
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: BriskSpacing.sp12),
                        child: BriskErrorCard(
                          message: isPersian
                              ? 'ارسال پیام ناموفق بود.'
                              : 'Message could not be sent.',
                          retryLabel: isPersian ? 'تلاش مجدد' : 'Retry',
                          onRetry: () {},
                          isPersian: isPersian,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(BriskSpacing.sp12),
                        child: Wrap(
                          spacing: BriskSpacing.sp8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final st in DeliveryStatus.values)
                              BriskDeliveryTick(status: st, animate: false),
                            const BriskTypingDots(active: true),
                            for (final cs in BriskConnStatus.values)
                              BriskConnectivityIcon(status: cs),
                            const BriskVoiceCallGlyph(ringing: true),
                            const BriskVideoCallGlyph(live: true),
                            const BriskGroupCallGlyph(active: true),
                          ],
                        ),
                      ),
                      SizedBox(
                        height: 140,
                        child: BriskChatListSkeleton(itemCount: 2),
                      ),
                      BriskEmptyState(
                        icon: Icons.chat_bubble_outline_rounded,
                        title: isPersian ? 'هنوز گفتگویی ندارید' : 'No chats yet',
                        subtitle: isPersian
                            ? 'اولین گفتگوی خود را شروع کنید.'
                            : 'Start your first conversation.',
                        actionLabel: isPersian ? 'گفتگوی جدید' : 'New chat',
                        onAction: () {},
                        isPersian: isPersian,
                      ),
                      for (final wp in ChatWallpaper.values)
                        SizedBox(
                          height: 24,
                          child: ChatWallpaperLayer(
                            wallpaper: wp,
                            baseColor: BriskColors.forBrightness(brightness).canvas,
                            accent: BriskColors.forBrightness(brightness).brandPrimary,
                            child: const SizedBox.expand(),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.pump();
        expect(tester.takeException(), isNull);

        // Verify `999+` badge cap rendered cleanly.
        expect(find.text('999+'), findsOneWidget);

        // Verify ergonomic touch/pointer target minimum on BriskIconButton.
        final iconBtnSize = tester.getSize(find.byKey(const ValueKey('test-icon-btn')));
        final expectedMin = viewport.width < BriskBreakpoints.compactMax
            ? BriskSpacing.minTouchTarget
            : BriskSpacing.minDesktopTarget;
        expect(iconBtnSize.width, greaterThanOrEqualTo(expectedMin));
        expect(iconBtnSize.height, greaterThanOrEqualTo(expectedMin));
      });
    }
  });

  group('Step 2 utilities: BriskDigits, BriskDateFormatter, BriskAvatarHelper, BriskUnencryptedWarning', () {
    test('BriskDigits.localize converts ASCII digits only when isPersian is true', () {
      expect(BriskDigits.localize('14:26', isPersian: false), '14:26');
      expect(BriskDigits.localize('14:26', isPersian: true), '۱۴:۲۶');
      expect(BriskDigits.localize('999+', isPersian: true), '۹۹۹+');
      expect(BriskDigits.localize('Unread 6', isPersian: true), 'Unread ۶');
      expect(BriskDigits.localize('', isPersian: true), '');
    });

    test('BriskDateFormatter handles today, yesterday, weekday, same-year & older Jalali/Gregorian dates', () {
      final now = DateTime(2026, 12, 27, 15, 0); // Sunday (یکشنبه) — 1405/10/06

      // Today -> HH:mm
      final todayDt = DateTime(2026, 12, 27, 9, 5);
      expect(
        BriskDateFormatter.formatChatListTime(
          todayDt.millisecondsSinceEpoch,
          isPersian: false,
          now: now,
        ),
        '09:05',
      );
      expect(
        BriskDateFormatter.formatChatListTime(
          todayDt.millisecondsSinceEpoch,
          isPersian: true,
          now: now,
        ),
        '۰۹:۰۵',
      );
      expect(
        BriskDateFormatter.formatMessageTime(todayDt, isPersian: true),
        '۰۹:۰۵',
      );
      expect(
        BriskDateFormatter.formatDateSeparator(todayDt, isPersian: false, now: now),
        'Today',
      );
      expect(
        BriskDateFormatter.formatDateSeparator(todayDt, isPersian: true, now: now),
        'امروز',
      );

      // Yesterday -> Yesterday / دیروز
      final yestDt = DateTime(2026, 12, 26, 18, 30);
      expect(
        BriskDateFormatter.formatChatListTime(
          yestDt.millisecondsSinceEpoch,
          isPersian: false,
          now: now,
        ),
        'Yesterday',
      );
      expect(
        BriskDateFormatter.formatChatListTime(
          yestDt.millisecondsSinceEpoch,
          isPersian: true,
          now: now,
        ),
        'دیروز',
      );

      // 2-6 days -> weekday
      final monDt = DateTime(2026, 12, 21, 12, 0); // Monday = 6 days ago
      expect(
        BriskDateFormatter.formatChatListTime(
          monDt.millisecondsSinceEpoch,
          isPersian: false,
          now: now,
        ),
        'Mon',
      );
      expect(
        BriskDateFormatter.formatChatListTime(
          monDt.millisecondsSinceEpoch,
          isPersian: true,
          now: now,
        ),
        'دوشنبه',
      );

      // Same year -> MMM d / Jalali day + month (2026-12-20 = 1405/09/29 = ۲۹ آذر)
      final sameYearDt = DateTime(2026, 12, 20, 12, 0);
      expect(
        BriskDateFormatter.formatChatListTime(
          sameYearDt.millisecondsSinceEpoch,
          isPersian: false,
          now: now,
        ),
        'Dec 20',
      );
      expect(
        BriskDateFormatter.formatChatListTime(
          sameYearDt.millisecondsSinceEpoch,
          isPersian: true,
          now: now,
        ),
        '۲۹ آذر',
      );

      // Older year -> MMM d, yyyy / Jalali YYYY/MM/DD (2025-10-04 = 1404/07/12)
      final olderDt = DateTime(2025, 10, 4, 12, 0);
      expect(
        BriskDateFormatter.formatChatListTime(
          olderDt.millisecondsSinceEpoch,
          isPersian: false,
          now: now,
        ),
        'Oct 4, 2025',
      );
      expect(
        BriskDateFormatter.formatChatListTime(
          olderDt.millisecondsSinceEpoch,
          isPersian: true,
          now: now,
        ),
        '۱۴۰۴/۰۷/۱۲',
      );

      // Exact Nowruz boundary checks (including Gregorian leap year 2024)
      expect(BriskDateFormatter.gregorianToJalali(2026, 3, 21), (year: 1405, month: 1, day: 1));
      expect(BriskDateFormatter.gregorianToJalali(2024, 3, 20), (year: 1403, month: 1, day: 1));
    });

    test('BriskAvatarHelper.initialsFor & toneFor produce canonical deterministic values with AA contrast', () {
      expect(BriskAvatarHelper.initialsFor('مریم 🌿'), 'م');
      expect(BriskAvatarHelper.initialsFor('سارا احمدی'), 'س');
      expect(BriskAvatarHelper.initialsFor('Nadia ⚡'), 'N');
      expect(BriskAvatarHelper.initialsFor('Sara Ahmadi'), 'SA');
      expect(BriskAvatarHelper.initialsFor('🌿✨'), '?');
      expect(BriskAvatarHelper.initialsFor('   '), '?');

      for (final colors in [BriskColors.light, BriskColors.dark]) {
        final seed = '@sara:example.com';
        final tone1 = BriskAvatarHelper.toneFor(seed, colors);
        final tone2 = BriskAvatarHelper.toneFor(seed, colors);
        expect(tone1, equals(tone2));
        final fg = BriskAvatarHelper.foregroundFor(tone1, colors);
        expect(
          _contrastRatio(fg, tone1),
          greaterThanOrEqualTo(4.5),
          reason: 'Avatar ink contrast must meet WCAG AA',
        );
      }
    });

    testWidgets('BriskUnencryptedWarning hides on encrypted and warns on notEncrypted/unknown', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: const Scaffold(
            body: Column(
              children: [
                BriskUnencryptedWarning(
                  key: ValueKey('enc'),
                  state: RoomEncryptionState.encrypted,
                  compact: false,
                ),
                BriskUnencryptedWarning(
                  key: ValueKey('not-enc'),
                  state: RoomEncryptionState.notEncrypted,
                  compact: false,
                ),
                BriskUnencryptedWarning(
                  key: ValueKey('unknown'),
                  state: RoomEncryptionState.unknown,
                  compact: false,
                  isPersian: true,
                ),
                BriskBadge(count: 1420, isPersian: true),
              ],
            ),
          ),
        ),
      );

      expect(tester.getSize(find.byKey(const ValueKey('enc'))), Size.zero);
      expect(find.text('Not encrypted'), findsOneWidget);
      expect(find.text('وضعیت رمزنگاری نامشخص'), findsOneWidget);
      expect(find.text('۹۹۹+'), findsOneWidget);
    });
  });
}

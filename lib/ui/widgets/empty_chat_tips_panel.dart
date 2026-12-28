import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/theme.dart';
import '../../services/models.dart';
import '../../state/app_controller.dart';
import '../design/design_system.dart';

/// Centered empty-state panel shown when no chat is selected (`DESIGN.md` 2C).
///
/// Solid surfaces, zero blur/glow, localized EN/FA RTL, platform-honest copy.
class EmptyChatTipsPanel extends StatefulWidget {
  const EmptyChatTipsPanel({
    super.key,
    required this.controller,
    required this.onOpenAppearanceSettings,
    this.onClose,
  });

  final AppController controller;
  final VoidCallback onOpenAppearanceSettings;
  final VoidCallback? onClose;

  @override
  State<EmptyChatTipsPanel> createState() => _EmptyChatTipsPanelState();
}

class _EmptyChatTipsPanelState extends State<EmptyChatTipsPanel> {
  int _tipIndex = 0;
  static const int _tipCount = 3;
  static const MethodChannel _windowChannel =
      MethodChannel('io.github.mirhajian.brisk/mini_panel');

  bool get _isMacOS => !kIsWeb && Platform.isMacOS;

  String get _secureStoreName {
    if (!kIsWeb && Platform.isMacOS) return 'macOS Keychain';
    if (!kIsWeb && Platform.isWindows) return 'Windows Credential Manager';
    if (!kIsWeb && Platform.isAndroid) return 'Android Keystore';
    if (!kIsWeb && Platform.isIOS) return 'iOS Keychain';
    return 'OS secure storage';
  }

  String get _secureStoreNameFa {
    if (!kIsWeb && Platform.isMacOS) return 'Keychain سیستم‌عامل macOS';
    if (!kIsWeb && Platform.isWindows) return 'Credential Manager ویندوز';
    if (!kIsWeb && Platform.isAndroid) return 'Android Keystore';
    if (!kIsWeb && Platform.isIOS) return 'Keychain سیستم‌عامل iOS';
    return 'حافظه امن سیستم‌عامل';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final colors = context.briskColors;
    final isRtl = c.strings.isRtl;

    return Directionality(
      textDirection: c.strings.direction,
      child: Container(
        color: colors.canvas,
        child: Stack(
          children: [
            if (_isMacOS)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 38,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onPanStart: (_) {
                    _windowChannel
                        .invokeMethod<void>('startDrag')
                        .catchError((_) {});
                  },
                  child: const SizedBox.expand(),
                ),
              ),
            if (widget.onClose != null)
              PositionedDirectional(
                top: _isMacOS ? 42 : 12,
                end: 16,
                child: Tooltip(
                  message: isRtl ? 'بستن' : 'Close',
                  child: Material(
                    color: colors.surface1,
                    shape: CircleBorder(
                      side: BorderSide(color: colors.borderSubtle),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: widget.onClose,
                      child: SizedBox(
                        width: 34,
                        height: 34,
                        child: Icon(
                          LucideIcons.x,
                          size: 16,
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(BriskSpacing.sp24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(BriskSpacing.sp20),
                        decoration: BoxDecoration(
                          color: colors.surface1,
                          borderRadius: BriskRadius.lg,
                          border: Border.all(color: colors.borderSubtle),
                        ),
                        child: switch (_tipIndex) {
                          0 => _buildAppearanceTip(c, colors, isRtl),
                          1 => _buildShortcutsTip(colors, isRtl),
                          _ => _buildSecurityTip(colors, isRtl),
                        },
                      ),
                      const SizedBox(height: BriskSpacing.sp12),
                      Row(
                        children: [
                          BriskButton(
                            label: isRtl ? 'نکته قبلی' : 'Previous tip',
                            leadingIcon: isRtl
                                ? LucideIcons.chevronRight
                                : LucideIcons.chevronLeft,
                            variant: BriskButtonVariant.secondary,
                            compact: true,
                            isPersian: isRtl,
                            onPressed: () => setState(() {
                              _tipIndex =
                                  (_tipIndex - 1 + _tipCount) % _tipCount;
                            }),
                          ),
                          const Spacer(),
                          Text(
                            BriskDigits.localize(
                              '${_tipIndex + 1} / $_tipCount',
                              isPersian: isRtl,
                            ),
                            style: BriskType.micro(
                              isPersian: isRtl,
                              color: colors.textMuted,
                              tabular: true,
                            ),
                          ),
                          const Spacer(),
                          BriskButton(
                            label: isRtl ? 'نکته بعدی' : 'Next tip',
                            leadingIcon: isRtl
                                ? LucideIcons.chevronLeft
                                : LucideIcons.chevronRight,
                            variant: BriskButtonVariant.secondary,
                            compact: true,
                            isPersian: isRtl,
                            onPressed: () => setState(() {
                              _tipIndex = (_tipIndex + 1) % _tipCount;
                            }),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAppearanceTip(
    AppController c,
    BriskColors colors,
    bool isRtl,
  ) {
    final isSystem = c.useSystemTheme;
    final isDarkMode = !isSystem && c.themePreset.brightness == Brightness.dark;
    final isLightMode =
        !isSystem && c.themePreset.brightness == Brightness.light;

    return Column(
      key: const ValueKey('tip-appearance'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          isRtl ? 'ظاهر برنامه' : 'Appearance',
          style: BriskType.sectionTitle(
            isPersian: isRtl,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: BriskSpacing.sp12),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            _ThemeModeChip(
              icon: LucideIcons.monitor,
              label: isRtl ? 'سیستم' : 'System',
              active: isSystem,
              isRtl: isRtl,
              onTap: () => c.setUseSystemTheme(true),
            ),
            _ThemeModeChip(
              icon: LucideIcons.moon,
              label: isRtl ? 'تیره' : 'Dark',
              active: isDarkMode,
              isRtl: isRtl,
              onTap: () => c.setThemePreset(BriskThemePreset.nightBlue),
            ),
            _ThemeModeChip(
              icon: LucideIcons.sun,
              label: isRtl ? 'روشن' : 'Light',
              active: isLightMode,
              isRtl: isRtl,
              onTap: () => c.setThemePreset(BriskThemePreset.dayCrisp),
            ),
          ],
        ),
        const SizedBox(height: BriskSpacing.sp20),
        Text(
          isRtl ? 'حالت گفتگو' : 'Chat mode',
          style: BriskType.sectionTitle(
            isPersian: isRtl,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: BriskSpacing.sp12),
        Row(
          children: [
            Expanded(
              child: _ChatModeCard(
                label: isRtl ? 'ساده' : 'Minimalist',
                colorful: false,
                active: c.chatColorMode == ChatColorMode.minimalist,
                isRtl: isRtl,
                onTap: () => c.setChatColorMode(ChatColorMode.minimalist),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _ChatModeCard(
                label: isRtl ? 'رنگی' : 'Colorful',
                colorful: true,
                active: c.chatColorMode == ChatColorMode.colorful,
                isRtl: isRtl,
                onTap: () => c.setChatColorMode(ChatColorMode.colorful),
              ),
            ),
          ],
        ),
        const SizedBox(height: BriskSpacing.sp16),
        BriskButton(
          label: isRtl
              ? 'باز کردن تنظیمات ظاهر'
              : 'Open Appearance settings',
          variant: BriskButtonVariant.ghost,
          compact: true,
          isPersian: isRtl,
          onPressed: widget.onOpenAppearanceSettings,
        ),
      ],
    );
  }

  Widget _buildShortcutsTip(BriskColors colors, bool isRtl) {
    final mod = _isMacOS ? '⌘' : 'Ctrl+';
    final items = [
      ('${mod}K', isRtl ? 'جستجو در گفتگوها' : 'Focus chat search'),
      ('${mod}F', isRtl ? 'جستجو در گفتگوی فعلی' : 'Search in current chat'),
      ('${mod}N', isRtl ? 'شروع گفتگو یا گروه جدید' : 'New direct chat or group'),
      ('${mod}I', isRtl ? 'نمایش اطلاعات گفتگو' : 'Toggle room info panel'),
      ('$mod,', isRtl ? 'باز کردن تنظیمات' : 'Open Settings'),
      ('Esc', isRtl ? 'بستن پنجره یا لغو حالت فعلی' : 'Close overlay or cancel'),
    ];
    return Column(
      key: const ValueKey('tip-shortcuts'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          isRtl ? 'میانبرهای صفحه‌کلید' : 'Keyboard shortcuts',
          style: BriskType.sectionTitle(
            isPersian: isRtl,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 14),
        for (final (key, desc) in items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 48),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: colors.surface2,
                      borderRadius: BriskRadius.sm,
                      border: Border.all(color: colors.borderSubtle),
                    ),
                    child: Text(
                      key,
                      textAlign: TextAlign.center,
                      style: BriskType.mono(
                        fontSize: 11,
                        weight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    desc,
                    style: BriskType.caption(
                      isPersian: isRtl,
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSecurityTip(BriskColors colors, bool isRtl) {
    return Column(
      key: const ValueKey('tip-security'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            borderRadius: BriskRadius.md,
            color: colors.glacierSubtle,
            border: Border.all(color: colors.borderSelected),
          ),
          child: Icon(
            LucideIcons.shieldCheck,
            color: colors.glacierAccent,
            size: 22,
          ),
        ),
        const SizedBox(height: BriskSpacing.sp12),
        Text(
          isRtl ? 'حریم خصوصی پیش‌فرض' : 'Private by default',
          style: BriskType.sectionTitle(
            isPersian: isRtl,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: BriskSpacing.sp8),
        Text(
          isRtl
              ? 'گفتگوهای خصوصی با رمزنگاری سرتاسری Matrix و پایگاه‌داده محلی رمزنگاری‌شده محافظت می‌شوند و کلید نشست در $_secureStoreNameFa نگهداری می‌شود.'
              : 'Private chats use Matrix end-to-end encryption backed by an encrypted local database with credentials stored in $_secureStoreName.\n\nLinks are never prefetched in the background, and call relay credentials are requested only when placing a call.',
          textAlign: TextAlign.center,
          style: BriskType.bodyCompact(
            isPersian: isRtl,
            color: colors.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _ThemeModeChip extends StatelessWidget {
  const _ThemeModeChip({
    required this.icon,
    required this.label,
    required this.active,
    required this.isRtl,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final bool isRtl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Material(
      color: active ? c.brandSubtle : c.surface2,
      borderRadius: BriskRadius.full,
      child: InkWell(
        borderRadius: BriskRadius.full,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BriskRadius.full,
            border: Border.all(
              color: active ? c.borderSelected : c.borderSubtle,
              width: 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: active ? c.brandText : c.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: BriskType.caption(
                  isPersian: isRtl,
                  color: active ? c.brandText : c.textPrimary,
                  weight: active ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChatModeCard extends StatelessWidget {
  const _ChatModeCard({
    required this.label,
    required this.colorful,
    required this.active,
    required this.isRtl,
    required this.onTap,
  });

  final String label;
  final bool colorful;
  final bool active;
  final bool isRtl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return InkWell(
      borderRadius: BriskRadius.md,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            height: 92,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: c.surface2,
              borderRadius: BriskRadius.md,
              border: Border.all(
                color: active ? c.brandPrimary : c.borderSubtle,
                width: active ? 1.5 : 1.0,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _MiniRow(
                  dotColor: BriskAvatarHelper.toneFor('a', c),
                  lineColor: colorful ? c.brandPrimary : c.borderStrong,
                  longWidth: 76,
                  shortWidth: 48,
                  tintBar: colorful,
                ),
                const SizedBox(height: 10),
                _MiniRow(
                  dotColor: BriskAvatarHelper.toneFor('b', c),
                  lineColor: colorful ? c.glacierAccent : c.borderStrong,
                  longWidth: 64,
                  shortWidth: 42,
                  tintBar: colorful,
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: BriskType.caption(
              isPersian: isRtl,
              color: active ? c.brandText : c.textSecondary,
              weight: active ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniRow extends StatelessWidget {
  const _MiniRow({
    required this.dotColor,
    required this.lineColor,
    required this.longWidth,
    required this.shortWidth,
    required this.tintBar,
  });

  final Color dotColor;
  final Color lineColor;
  final double longWidth;
  final double shortWidth;
  final bool tintBar;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: dotColor,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            decoration: BoxDecoration(
              color: tintBar
                  ? lineColor.withValues(alpha: 0.18)
                  : Colors.transparent,
              borderRadius: BriskRadius.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 4,
                  width: longWidth,
                  decoration: BoxDecoration(
                    color: lineColor,
                    borderRadius: BriskRadius.full,
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  height: 4,
                  width: shortWidth,
                  decoration: BoxDecoration(
                    color: lineColor.withValues(alpha: 0.5),
                    borderRadius: BriskRadius.full,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

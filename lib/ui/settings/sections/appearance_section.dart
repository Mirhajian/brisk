import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/localization.dart';
import '../../../core/theme.dart';
import '../../../core/wallpapers.dart';
import '../../../state/app_controller.dart';
import '../../design/design_system.dart';
import '../settings_primitives.dart';

/// Appearance & Language section with live message bubble preview.
///
/// Strictly guards the macOS-only App Icon picker behind `!kIsWeb && Platform.isMacOS`.
class AppearanceSettingsSection extends StatelessWidget {
  const AppearanceSettingsSection({
    super.key,
    required this.controller,
    required this.onShowToast,
  });

  final AppController controller;
  final void Function(String message, {bool isError}) onShowToast;

  bool get _isMacOS => !kIsWeb && Platform.isMacOS;

  static String _accentLabel(BriskAccent accent, bool isRtl) {
    if (!isRtl) return accent.label;
    return switch (accent) {
      BriskAccent.azure => 'کبالت',
      BriskAccent.ocean => 'یخچالی',
      BriskAccent.emerald => 'زمردی',
      BriskAccent.amber => 'کهربایی',
      BriskAccent.coral => 'زرشکی',
      BriskAccent.indigo => 'نیلی',
    };
  }

  static String _wallpaperLabel(ChatWallpaper wp, bool isRtl) {
    if (!isRtl) return wp.label;
    return switch (wp) {
      ChatWallpaper.solid => 'یکدست',
      ChatWallpaper.aurora => 'مه کبالتی',
      ChatWallpaper.dusk => 'تخته سنگی',
      ChatWallpaper.forest => 'کاج آرام',
      ChatWallpaper.minimalDots => 'نقطه‌های ریز',
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = c.strings;
    final colors = context.briskColors;
    final fontSizeDisplay = s.isRtl
        ? '${BriskDigits.localize(c.messageFontSize.toStringAsFixed(1), isPersian: true)} پیکسل'
        : '${c.messageFontSize.toStringAsFixed(1)} px';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Theme
        SettingsGroupHeading(
          title: s.isRtl ? 'پوسته' : 'Theme',
          isPersian: s.isRtl,
        ),
        SettingsGroupCard(
          padding: const EdgeInsets.all(14),
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final cards = <Widget>[
                  for (final preset in BriskThemePreset.values)
                    _ThemePresetCard(
                      preset: preset,
                      selected: c.themePreset == preset,
                      isPersian: s.isRtl,
                      expand: constraints.maxWidth >= 500,
                      onTap: () => c.setThemePreset(preset),
                    ),
                ];
                if (constraints.maxWidth >= 500) {
                  return Row(
                    children: [
                      for (var i = 0; i < cards.length; i++) ...[
                        if (i > 0) const SizedBox(width: 10),
                        Expanded(child: cards[i]),
                      ],
                    ],
                  );
                }
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: cards,
                );
              },
            ),
            const SizedBox(height: 14),
            const SettingsDivider(indent: 0),
            SettingsSwitchRow(
              icon: LucideIcons.monitor,
              title: s.isRtl
                  ? 'هماهنگی با پوسته سیستم'
                  : 'Follow system appearance',
              value: c.useSystemTheme,
              isPersian: s.isRtl,
              onChanged: c.setUseSystemTheme,
            ),
          ],
        ),

        // Accent Color
        const SizedBox(height: 22),
        SettingsGroupHeading(
          title: s.isRtl ? 'رنگ تأکید' : 'Accent color',
          isPersian: s.isRtl,
        ),
        SettingsGroupCard(
          padding: const EdgeInsets.all(14),
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final accent in BriskAccent.values)
                  SettingsChoiceChip(
                    label: _accentLabel(accent, s.isRtl),
                    selected: c.accent == accent,
                    isPersian: s.isRtl,
                    leading: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: accent.color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: c.accent == accent
                              ? colors.brandOnPrimary
                              : Colors.transparent,
                          width: 1.5,
                        ),
                      ),
                    ),
                    onTap: () => c.setAccent(accent),
                  ),
              ],
            ),
          ],
        ),

        // Language
        const SizedBox(height: 22),
        SettingsGroupHeading(
          title: s.isRtl ? 'زبان' : 'Language',
          isPersian: s.isRtl,
        ),
        SettingsGroupCard(
          padding: const EdgeInsets.all(14),
          children: [
            Row(
              children: [
                Expanded(
                  child: _LanguageOption(
                    title: 'English',
                    subtitle: 'Left-to-right',
                    selected: c.language == AppLanguage.en,
                    isPersian: false,
                    onTap: () {
                      if (c.language != AppLanguage.en) c.toggleLanguage();
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _LanguageOption(
                    title: 'فارسی',
                    subtitle: 'راست‌به‌چپ · اعداد فارسی',
                    selected: c.language == AppLanguage.fa,
                    isPersian: true,
                    onTap: () {
                      if (c.language != AppLanguage.fa) c.toggleLanguage();
                    },
                  ),
                ),
              ],
            ),
          ],
        ),

        // Text Size + Live Bubble Preview
        const SizedBox(height: 22),
        SettingsGroupHeading(
          title: s.isRtl ? 'اندازه متن پیام' : 'Message text size',
          isPersian: s.isRtl,
          trailing: SettingsPill(
            label: fontSizeDisplay,
            isPersian: s.isRtl,
          ),
        ),
        SettingsGroupCard(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.canvas,
                borderRadius: BriskRadius.sm,
                border: Border.all(color: colors.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 280),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: colors.bubbleIncoming,
                        borderRadius: BriskRadius.md,
                        border: Border.all(color: colors.borderSubtle),
                      ),
                      child: Text(
                        s.isRtl
                            ? 'سلام! متن پیام‌ها با این اندازه خوانا به نظر می‌رسد؟'
                            : 'Hey! Does this message size feel comfortable to read?',
                        style: BriskType.body(
                          isPersian: s.isRtl,
                          color: colors.textPrimary,
                        ).copyWith(fontSize: c.messageFontSize),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 280),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: colors.bubbleOutgoing,
                        borderRadius: BriskRadius.md,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Flexible(
                            child: Text(
                              s.isRtl
                                  ? 'بله، دقیقاً عالی و واضح است!'
                                  : 'Yes, crisp and super readable!',
                              style: BriskType.body(
                                isPersian: s.isRtl,
                                color: colors.bubbleOutgoingText,
                              ).copyWith(fontSize: c.messageFontSize),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            BriskDigits.localize('14:32', isPersian: s.isRtl),
                            style: BriskType.micro(
                              isPersian: s.isRtl,
                              color: colors.bubbleOutgoingMeta,
                              tabular: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  s.isRtl ? 'آ' : 'A',
                  style: BriskType.caption(
                    isPersian: s.isRtl,
                    color: colors.textMuted,
                  ).copyWith(fontSize: 11.5),
                ),
                Expanded(
                  child: Slider(
                    value: c.messageFontSize,
                    min: 11.5,
                    max: 18.0,
                    divisions: 13,
                    activeColor: colors.brandPrimary,
                    inactiveColor: colors.surface2,
                    onChanged: c.setMessageFontSize,
                  ),
                ),
                Text(
                  s.isRtl ? 'آ' : 'A',
                  style: BriskType.pageTitle(
                    isPersian: s.isRtl,
                    color: colors.textPrimary,
                  ).copyWith(fontSize: 18),
                ),
              ],
            ),
          ],
        ),

        // Wallpaper & Density
        const SizedBox(height: 22),
        SettingsGroupHeading(
          title: s.isRtl ? 'پس‌زمینه و تراکم' : 'Wallpaper & density',
          isPersian: s.isRtl,
        ),
        SettingsGroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final wp in ChatWallpaper.values)
                    SettingsChoiceChip(
                      label: _wallpaperLabel(wp, s.isRtl),
                      selected: c.wallpaper == wp,
                      isPersian: s.isRtl,
                      onTap: () => c.setWallpaper(wp),
                    ),
                ],
              ),
            ),
            const SettingsDivider(indent: 16),
            SettingsSwitchRow(
              icon: LucideIcons.rows3,
              title: s.isRtl ? 'فهرست گفتگوی فشرده' : 'Compact chat list',
              subtitle: s.isRtl
                  ? 'نمایش تعداد بیشتری گفتگو در یک صفحه'
                  : 'Show more conversations on screen at once.',
              value: c.compactRows,
              isPersian: s.isRtl,
              onChanged: c.setCompactRows,
            ),
          ],
        ),

        // macOS-ONLY App Icon picker (hidden on Android, iOS, Windows, Linux!)
        if (_isMacOS) ...[
          const SizedBox(height: 22),
          SettingsGroupHeading(
            title: s.isRtl ? 'آیکون برنامه (macOS)' : 'App icon',
            isPersian: s.isRtl,
          ),
          SettingsGroupCard(
            padding: const EdgeInsets.all(14),
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final spec in const [
                    ('midnight', 'Midnight', 'نیمه‌شب'),
                    ('daylight', 'Daylight', 'روشن'),
                    ('cobalt', 'Cobalt', 'کبالت'),
                    ('slate', 'Slate', 'اسلیت'),
                    ('ocean', 'Ocean', 'اقیانوس'),
                    ('mono', 'Mono', 'مونو'),
                  ])
                    _AppIconTile(
                      id: spec.$1,
                      label: s.isRtl ? spec.$3 : spec.$2,
                      selected: c.appIconStyle == spec.$1,
                      isPersian: s.isRtl,
                      onTap: () {
                        c.setAppIconStyle(spec.$1);
                        onShowToast(
                          s.isRtl
                              ? 'آیکون برنامه تغییر کرد'
                              : 'App icon updated to ${spec.$2}',
                        );
                      },
                    ),
                ],
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _ThemePresetCard extends StatelessWidget {
  const _ThemePresetCard({
    required this.preset,
    required this.selected,
    required this.isPersian,
    required this.onTap,
    this.expand = false,
  });

  final BriskThemePreset preset;
  final bool selected;
  final bool isPersian;
  final VoidCallback onTap;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final swatchBg = preset.brightness == Brightness.dark
        ? const Color(0xFF0D1117)
        : const Color(0xFFF4F6F9);
    final swatchCard = preset.brightness == Brightness.dark
        ? const Color(0xFF1B2230)
        : const Color(0xFFFFFFFF);
    final label = switch (preset) {
      BriskThemePreset.nightBlue => isPersian ? 'تیره کربنی' : 'Carbon Slate',
      BriskThemePreset.tintedSlate => isPersian ? 'گرافیت عمیق' : 'Deep Graphite',
      BriskThemePreset.dayClassic => isPersian ? 'چینی گرم' : 'Warm Porcelain',
      BriskThemePreset.dayCrisp => isPersian ? 'چینی روشن' : 'Porcelain',
    };

    return InkWell(
      borderRadius: BriskRadius.sm,
      onTap: onTap,
      child: Container(
        width: expand ? double.infinity : 132,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: selected ? c.surfaceSelected : c.surface2,
          borderRadius: BriskRadius.sm,
          border: Border.all(
            color: selected ? c.brandPrimary : c.borderSubtle,
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 44,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: swatchBg,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: c.borderSubtle),
              ),
              child: Row(
                children: [
                  Container(
                    width: 24,
                    decoration: BoxDecoration(
                      color: swatchCard,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          height: 8,
                          decoration: BoxDecoration(
                            color: swatchCard,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Container(
                          height: 8,
                          decoration: BoxDecoration(
                            color: c.brandPrimary,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 7),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BriskType.caption(
                isPersian: isPersian,
                color: selected ? c.brandText : c.textPrimary,
              ).copyWith(fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}

class _LanguageOption extends StatelessWidget {
  const _LanguageOption({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.isPersian,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return InkWell(
      borderRadius: BriskRadius.sm,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? c.surfaceSelected : c.surface2,
          borderRadius: BriskRadius.sm,
          border: Border.all(
            color: selected ? c.brandPrimary : c.borderSubtle,
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: BriskType.bodyCompact(
                      isPersian: isPersian,
                      color: selected ? c.brandText : c.textPrimary,
                    ).copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: BriskType.caption(
                      isPersian: isPersian,
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              Icon(LucideIcons.check, size: 16, color: c.brandText),
          ],
        ),
      ),
    );
  }
}

class _AppIconTile extends StatelessWidget {
  const _AppIconTile({
    required this.id,
    required this.label,
    required this.selected,
    required this.isPersian,
    required this.onTap,
  });

  final String id;
  final String label;
  final bool selected;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return InkWell(
      borderRadius: BriskRadius.sm,
      onTap: onTap,
      child: SizedBox(
        width: 72,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected ? c.brandPrimary : c.borderSubtle,
                  width: selected ? 2.0 : 1.0,
                ),
              ),
              child: Image.asset(
                'assets/icons/brisk_$id.png',
                width: 50,
                height: 50,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.high,
                errorBuilder: (_, _, _) => Container(
                  width: 50,
                  height: 50,
                  color: c.surface2,
                  alignment: Alignment.center,
                  child: Icon(LucideIcons.sparkles, color: c.textMuted),
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BriskType.micro(
                isPersian: isPersian,
                color: selected ? c.brandText : c.textSecondary,
                weight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

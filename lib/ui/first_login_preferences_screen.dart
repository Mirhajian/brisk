import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show TargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/localization.dart';
import '../core/theme.dart';
import '../state/app_controller.dart';
import 'design/design_system.dart';
import 'login_screen.dart';
import 'widgets/motion.dart';

/// Calm, single-screen post-first-login preferences setup (Language, Theme,
/// Notifications). Always skippable and editable later in Settings.
class FirstLoginPreferencesScreen extends StatelessWidget {
  const FirstLoginPreferencesScreen({
    super.key,
    required this.controller,
  });

  final AppController controller;

  static const MethodChannel _windowChannel =
      MethodChannel('io.github.mirhajian.brisk/mini_panel');

  bool _isMacOS(BuildContext context) =>
      Theme.of(context).platform == TargetPlatform.macOS ||
      (!kIsWeb && Platform.isMacOS);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        final s = c.strings;
        final isRtl = s.isRtl;
        final colors = context.briskColors;
        final isMacOS = _isMacOS(context);
        final motionEnabled = BriskMotion.isEnabled(
          context,
          settingEnabled: c.animationsEnabled,
        );

        final title =
            isRtl ? 'بی\u200cریسک را به سلیقه خود تنظیم کنید' : 'Make Brisk yours';
        final subtitle = isRtl
            ? 'زبان، پوسته و اعلان‌های خود را انتخاب کنید.'
            : 'Choose your language, theme, and notification preferences.';
        final skipLabel = isRtl ? 'رد کردن' : 'Skip';
        final continueLabel = isRtl ? 'ادامه' : 'Continue';
        final footerNote = isRtl
            ? 'هر زمان می‌توانید این موارد را در تنظیمات تغییر دهید.'
            : 'You can change any of these anytime in Settings.';

        return Directionality(
          textDirection: s.direction,
          child: Scaffold(
            backgroundColor: colors.canvas,
            body: Column(
              children: [
                if (isMacOS)
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onPanStart: (_) {
                      if (!kIsWeb && Platform.isMacOS) {
                        _windowChannel
                            .invokeMethod<void>('startDrag')
                            .catchError((_) {});
                      }
                    },
                    child: const SizedBox(
                      key: ValueKey('first-login-prefs-macos-titlebar'),
                      height: 36,
                      width: double.infinity,
                    ),
                  ),
                Expanded(
                  child: SafeArea(
                    top: !isMacOS,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final isCompact = constraints.maxWidth < 640;

                        if (isCompact) {
                          return _buildMobileLayout(
                            context,
                            c: c,
                            colors: colors,
                            isRtl: isRtl,
                            motionEnabled: motionEnabled,
                            title: title,
                            subtitle: subtitle,
                            skipLabel: skipLabel,
                            continueLabel: continueLabel,
                            footerNote: footerNote,
                          );
                        }

                        return _buildDesktopLayout(
                          context,
                          c: c,
                          colors: colors,
                          isRtl: isRtl,
                          motionEnabled: motionEnabled,
                          title: title,
                          subtitle: subtitle,
                          skipLabel: skipLabel,
                          continueLabel: continueLabel,
                          footerNote: footerNote,
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildDesktopLayout(
    BuildContext context, {
    required AppController c,
    required BriskColors colors,
    required bool isRtl,
    required bool motionEnabled,
    required String title,
    required String subtitle,
    required String skipLabel,
    required String continueLabel,
    required String footerNote,
  }) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: BriskSpringAppear(
            enabled: motionEnabled,
            duration: const Duration(milliseconds: 280),
            offset: const Offset(0, 12),
            initialScale: 0.985,
            curve: BriskCurves.emphasized,
            child: Container(
              padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
              decoration: BoxDecoration(
                color: colors.surface1,
                borderRadius: BriskRadius.lg,
                border: Border.all(color: colors.borderSubtle),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const BriskLogoMark(size: 38),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: BriskType.displayTitle(
                                isPersian: isRtl,
                                color: colors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              style: BriskType.bodyCompact(
                                isPersian: isRtl,
                                color: colors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        key: const ValueKey('first-login-prefs-skip'),
                        onPressed: c.completeFirstLoginPreferences,
                        style: TextButton.styleFrom(
                          foregroundColor: colors.textSecondary,
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        child: Text(
                          skipLabel,
                          style: BriskType.labelStrong(
                            isPersian: isRtl,
                            color: colors.textSecondary,
                            weight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  _PreferencesSections(
                    controller: c,
                    colors: colors,
                    isRtl: isRtl,
                    compact: false,
                  ),
                  const SizedBox(height: 24),
                  Divider(color: colors.borderSubtle, height: 1),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          footerNote,
                          style: BriskType.caption(
                            isPersian: isRtl,
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      FilledButton(
                        key: const ValueKey('first-login-prefs-continue'),
                        onPressed: c.completeFirstLoginPreferences,
                        style: FilledButton.styleFrom(
                          backgroundColor: colors.brandPrimary,
                          foregroundColor: colors.brandOnPrimary,
                          elevation: 0,
                          minimumSize: const Size(124, 42),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 22,
                            vertical: 12,
                          ),
                          shape: const RoundedRectangleBorder(
                            borderRadius: BriskRadius.md,
                          ),
                        ),
                        child: Text(
                          continueLabel,
                          style: BriskType.labelStrong(
                            isPersian: isRtl,
                            color: colors.brandOnPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMobileLayout(
    BuildContext context, {
    required AppController c,
    required BriskColors colors,
    required bool isRtl,
    required bool motionEnabled,
    required String title,
    required String subtitle,
    required String skipLabel,
    required String continueLabel,
    required String footerNote,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 12, 6),
          child: Row(
            children: [
              const BriskLogoMark(size: 32),
              const Spacer(),
              TextButton(
                key: const ValueKey('first-login-prefs-skip'),
                onPressed: c.completeFirstLoginPreferences,
                style: TextButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: Text(
                  skipLabel,
                  style: BriskType.labelStrong(
                    isPersian: isRtl,
                    color: colors.textSecondary,
                    weight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: BriskSpringAppear(
              enabled: motionEnabled,
              duration: const Duration(milliseconds: 260),
              offset: const Offset(0, 10),
              initialScale: 0.99,
              curve: BriskCurves.emphasized,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    title,
                    style: BriskType.displayTitle(
                      isPersian: isRtl,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    subtitle,
                    style: BriskType.bodyCompact(
                      isPersian: isRtl,
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 22),
                  _PreferencesSections(
                    controller: c,
                    colors: colors,
                    isRtl: isRtl,
                    compact: true,
                  ),
                ],
              ),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
          decoration: BoxDecoration(
            color: colors.surface1,
            border: Border(top: BorderSide(color: colors.borderSubtle)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                footerNote,
                textAlign: TextAlign.center,
                style: BriskType.caption(
                  isPersian: isRtl,
                  color: colors.textMuted,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 48,
                child: FilledButton(
                  key: const ValueKey('first-login-prefs-continue'),
                  onPressed: c.completeFirstLoginPreferences,
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.brandPrimary,
                    foregroundColor: colors.brandOnPrimary,
                    elevation: 0,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BriskRadius.md,
                    ),
                  ),
                  child: Text(
                    continueLabel,
                    style: BriskType.labelStrong(
                      isPersian: isRtl,
                      color: colors.brandOnPrimary,
                    ).copyWith(fontSize: 14),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PreferencesSections extends StatelessWidget {
  const _PreferencesSections({
    required this.controller,
    required this.colors,
    required this.isRtl,
    required this.compact,
  });

  final AppController controller;
  final BriskColors colors;
  final bool isRtl;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = controller;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Language
        Text(
          isRtl ? 'زبان' : 'Language',
          style: BriskType.labelStrong(
            isPersian: isRtl,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _LanguageCard(
                key: const ValueKey('first-login-lang-en'),
                title: 'English',
                subtitle: 'Left-to-right',
                selected: c.language == AppLanguage.en,
                isPersian: false,
                colors: colors,
                onTap: () => c.setLanguage(AppLanguage.en),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _LanguageCard(
                key: const ValueKey('first-login-lang-fa'),
                title: 'فارسی',
                subtitle: 'راست‌به‌چپ',
                selected: c.language == AppLanguage.fa,
                isPersian: true,
                colors: colors,
                onTap: () => c.setLanguage(AppLanguage.fa),
              ),
            ),
          ],
        ),

        // 2. Theme (4 Light + 4 Dark with live swatches)
        const SizedBox(height: 20),
        Text(
          isRtl ? 'پوسته' : 'Theme',
          style: BriskType.labelStrong(
            isPersian: isRtl,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = compact ? 2 : 4;
            const spacing = 8.0;
            final width = (constraints.maxWidth - spacing * (columns - 1)) / columns;

            Widget groupRow(String heading, List<BriskThemePreset> presets) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    heading,
                    style: BriskType.micro(
                      isPersian: isRtl,
                      color: colors.textMuted,
                      tabular: false,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      for (final preset in presets)
                        SizedBox(
                          width: width,
                          child: _ThemeSwatchTile(
                            key: ValueKey('first-login-theme-${preset.name}'),
                            preset: preset,
                            accent: c.accent,
                            selected: c.themePreset == preset,
                            isPersian: isRtl,
                            colors: colors,
                            onTap: () => c.setThemePreset(preset),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                groupRow(isRtl ? 'روشن' : 'Light', BriskThemePreset.lightPresets),
                const SizedBox(height: 10),
                groupRow(isRtl ? 'تیره' : 'Dark', BriskThemePreset.darkPresets),
              ],
            );
          },
        ),

        // 3. Notifications
        const SizedBox(height: 20),
        Text(
          isRtl ? 'اعلان‌ها' : 'Notifications',
          style: BriskType.labelStrong(
            isPersian: isRtl,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: colors.surface2,
            borderRadius: BriskRadius.md,
            border: Border.all(color: colors.borderSubtle),
          ),
          child: Row(
            children: [
              Icon(
                LucideIcons.bell,
                size: 18,
                color: colors.textSecondary,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isRtl ? 'پیام‌ها و تماس‌ها' : 'Messages & calls',
                      style: BriskType.bodyCompact(
                        isPersian: isRtl,
                        color: colors.textPrimary,
                        weight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isRtl
                          ? 'هنگام دریافت پیام یا تماس جدید به شما اطلاع داده شود.'
                          : 'Get notified when new messages or calls arrive.',
                      style: BriskType.caption(
                        isPersian: isRtl,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch.adaptive(
                key: const ValueKey('first-login-notifications-switch'),
                value: c.notificationsEnabled,
                activeTrackColor: colors.brandPrimary,
                onChanged: c.setNotificationsEnabled,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LanguageCard extends StatelessWidget {
  const _LanguageCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.isPersian,
    required this.colors,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final bool isPersian;
  final BriskColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BriskRadius.md,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? colors.surfaceSelected : colors.surface2,
          borderRadius: BriskRadius.md,
          border: Border.all(
            color: selected ? colors.brandPrimary : colors.borderSubtle,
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
                      color: selected ? colors.brandText : colors.textPrimary,
                      weight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: BriskType.caption(
                      isPersian: isPersian,
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              Icon(LucideIcons.check, size: 16, color: colors.brandText),
          ],
        ),
      ),
    );
  }
}

class _ThemeSwatchTile extends StatelessWidget {
  const _ThemeSwatchTile({
    super.key,
    required this.preset,
    required this.accent,
    required this.selected,
    required this.isPersian,
    required this.colors,
    required this.onTap,
  });

  final BriskThemePreset preset;
  final BriskAccent accent;
  final bool selected;
  final bool isPersian;
  final BriskColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final preview = BriskColors.forPreset(preset, accent);
    return InkWell(
      borderRadius: BriskRadius.sm,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: selected ? colors.surfaceSelected : colors.surface2,
          borderRadius: BriskRadius.sm,
          border: Border.all(
            color: selected ? colors.brandPrimary : colors.borderSubtle,
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 36,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: preview.canvas,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: preview.borderSubtle),
              ),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: 0.65,
                        child: Container(
                          height: 7,
                          decoration: BoxDecoration(
                            color: preview.bubbleIncoming,
                            borderRadius: BorderRadius.circular(3),
                            border: Border.all(
                              color: preview.borderSubtle,
                              width: 0.6,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FractionallySizedBox(
                        widthFactor: 0.68,
                        child: Container(
                          height: 7,
                          decoration: BoxDecoration(
                            color: preview.bubbleOutgoing,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              preset.labelFor(isPersian),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BriskType.micro(
                isPersian: isPersian,
                color: selected ? colors.brandText : colors.textPrimary,
                weight: selected ? FontWeight.w600 : FontWeight.w500,
                tabular: false,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

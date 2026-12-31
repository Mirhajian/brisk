import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../services/app_update_service.dart';
import '../design/design_system.dart';
import 'motion.dart';
import 'update_banner.dart';

/// Opens the calm, zero-blur Software Update dialog.
Future<void> showBriskUpdateDialog(
  BuildContext context, {
  required AppUpdateService service,
  required bool isPersian,
}) {
  final c = context.briskColors;
  return showDialog<void>(
    context: context,
    barrierColor: c.scrim,
    builder: (_) => BriskUpdateDialog(
      service: service,
      isPersian: isPersian,
    ),
  );
}

/// Zero-blur Software Update dialog displaying version transition, SHA-256
/// verification status, formatted release notes, progress, and clear actions.
class BriskUpdateDialog extends StatelessWidget {
  const BriskUpdateDialog({
    super.key,
    required this.service,
    required this.isPersian,
  });

  final AppUpdateService service;
  final bool isPersian;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final motionEnabled = BriskMotion.isEnabled(context);

    return Directionality(
      textDirection: isPersian ? TextDirection.rtl : TextDirection.ltr,
      child: Dialog(
        backgroundColor: c.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BriskRadius.lg,
          side: BorderSide(color: c.borderSubtle, width: 1.0),
        ),
        child: ListenableBuilder(
          listenable: service,
          builder: (context, _) {
            final update = service.availableUpdate;
            final status = service.status;
            final isAndroid = service.platform == UpdatePlatform.android;
            final currentVer = formatUpdateVersion(
              service.currentVersionName,
              isPersian: isPersian,
            );
            final targetVer = update != null
                ? formatUpdateVersion(update.version, isPersian: isPersian)
                : null;
            final sizeBytes = update?.asset.sizeBytes ?? 0;

            return ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 480,
                maxHeight: MediaQuery.sizeOf(context).height * 0.85,
              ),
              child: Padding(
                padding: const EdgeInsets.all(BriskSpacing.sp20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Header
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: c.surface2,
                            borderRadius: BriskRadius.sm,
                            border: Border.all(
                              color: c.borderSubtle,
                              width: 1.0,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Image.asset(
                            'assets/logo/brisk_logo.png',
                            width: 44,
                            height: 44,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Center(
                              child: Icon(
                                LucideIcons.download,
                                color: c.brandPrimary,
                                size: 22,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: BriskSpacing.sp12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isPersian
                                    ? 'به‌روزرسانی نرم‌افزار'
                                    : 'Software Update',
                                style: BriskType.pageTitle(
                                  isPersian: isPersian,
                                  color: c.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                update != null
                                    ? (isPersian
                                        ? 'نسخه جدید بی‌ریسک آماده دریافت است'
                                        : 'A new version of Brisk is available')
                                    : (isPersian
                                        ? 'شما از آخرین نسخه استفاده می‌کنید'
                                        : 'You are using the latest version'),
                                style: BriskType.caption(
                                  isPersian: isPersian,
                                  color: c.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        BriskIconButton(
                          tooltip: isPersian ? 'بستن' : 'Close',
                          icon: const Icon(LucideIcons.x),
                          iconSize: 18,
                          size: 36,
                          color: c.textMuted,
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: BriskSpacing.sp16),

                    // Version transition pill + SHA-256 + file size
                    Wrap(
                      spacing: BriskSpacing.sp8,
                      runSpacing: BriskSpacing.sp8,
                      children: [
                        if (targetVer != null)
                          _MetaPill(
                            background: c.brandSubtle,
                            border: c.borderSelected,
                            foreground: c.brandText,
                            child: Directionality(
                              textDirection: TextDirection.ltr,
                              child: Text(
                                '$currentVer → $targetVer',
                                style: BriskType.micro(
                                  isPersian: isPersian,
                                  color: c.brandText,
                                  weight: FontWeight.w600,
                                  tabular: true,
                                ),
                              ),
                            ),
                          )
                        else
                          _MetaPill(
                            background: c.surface2,
                            border: c.borderSubtle,
                            foreground: c.textSecondary,
                            child: Directionality(
                              textDirection: TextDirection.ltr,
                              child: Text(
                                currentVer,
                                style: BriskType.micro(
                                  isPersian: isPersian,
                                  color: c.textSecondary,
                                  weight: FontWeight.w600,
                                  tabular: true,
                                ),
                              ),
                            ),
                          ),
                        if (service.checksumVerified)
                          _MetaPill(
                            background: c.isDark
                                ? const Color(0xFF143524)
                                : const Color(0xFFDCFCE7),
                            border: c.isDark
                                ? const Color(0xFF1F5438)
                                : const Color(0xFF86EFAC),
                            foreground: c.statusOnline,
                            icon: LucideIcons.shieldCheck,
                            child: Text(
                              isPersian
                                  ? 'تأیید شده با SHA-256'
                                  : 'SHA-256 verified',
                              style: BriskType.micro(
                                isPersian: isPersian,
                                color: c.statusOnline,
                                weight: FontWeight.w600,
                                tabular: false,
                              ),
                            ),
                          ),
                        if (sizeBytes > 0)
                          _MetaPill(
                            background: c.surface2,
                            border: c.borderSubtle,
                            foreground: c.textSecondary,
                            icon: LucideIcons.hardDrive,
                            child: Directionality(
                              textDirection: TextDirection.ltr,
                              child: Text(
                                formatUpdateBytes(
                                  sizeBytes,
                                  isPersian: isPersian,
                                ),
                                style: BriskType.micro(
                                  isPersian: isPersian,
                                  color: c.textSecondary,
                                  weight: FontWeight.w600,
                                  tabular: true,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),

                    // Release notes card
                    if (update != null) ...[
                      const SizedBox(height: BriskSpacing.sp16),
                      Text(
                        isPersian ? 'تغییرات این نسخه' : "What's new",
                        style: BriskType.caption(
                          isPersian: isPersian,
                          color: c.textSecondary,
                          weight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp8),
                      Flexible(
                        child: Container(
                          constraints: const BoxConstraints(
                            minHeight: 72,
                            maxHeight: 240,
                          ),
                          decoration: BoxDecoration(
                            color: c.surface1,
                            borderRadius: BriskRadius.md,
                            border: Border.all(
                              color: c.borderSubtle,
                              width: 1.0,
                            ),
                          ),
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(BriskSpacing.sp12),
                            child: _FormattedReleaseNotes(
                              rawNotes: update.releaseNotes,
                              isPersian: isPersian,
                            ),
                          ),
                        ),
                      ),
                    ],

                    // Inline status wells
                    if (status == UpdateStatus.downloading) ...[
                      const SizedBox(height: BriskSpacing.sp16),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              isPersian
                                  ? 'در حال دانلود به‌روزرسانی…'
                                  : 'Downloading update…',
                              style: BriskType.caption(
                                isPersian: isPersian,
                                color: c.textPrimary,
                                weight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Directionality(
                            textDirection: TextDirection.ltr,
                            child: Text(
                              formatUpdateProgressLine(
                                progress: service.downloadProgress,
                                receivedBytes: service.receivedBytes,
                                totalBytes: service.totalBytes > 0
                                    ? service.totalBytes
                                    : sizeBytes,
                                isPersian: isPersian,
                              ),
                              style: BriskType.micro(
                                isPersian: isPersian,
                                color: c.textSecondary,
                                tabular: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: BriskSpacing.sp8),
                      ClipRRect(
                        borderRadius: BriskRadius.full,
                        child: LinearProgressIndicator(
                          value: service.downloadProgress > 0 ||
                                  service.totalBytes > 0
                              ? service.downloadProgress.clamp(0.0, 1.0)
                              : (motionEnabled ? null : 0.0),
                          minHeight: 4,
                          backgroundColor: c.surface2,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            c.brandPrimary,
                          ),
                        ),
                      ),
                    ] else if (status == UpdateStatus.verifying) ...[
                      const SizedBox(height: BriskSpacing.sp16),
                      _InlineStatusWell(
                        background: c.glacierSubtle,
                        border: c.borderSelected,
                        foreground: c.glacierAccent,
                        icon: LucideIcons.shieldCheck,
                        spinner: motionEnabled,
                        message: isPersian
                            ? 'در حال بررسی اصالت و سلامت فایل…'
                            : 'Verifying download integrity…',
                        isPersian: isPersian,
                      ),
                    ] else if (status == UpdateStatus.readyToInstall) ...[
                      const SizedBox(height: BriskSpacing.sp16),
                      _InlineStatusWell(
                        background: c.isDark
                            ? const Color(0xFF142A20)
                            : const Color(0xFFECFDF3),
                        border: c.isDark
                            ? const Color(0xFF1F5438)
                            : const Color(0xFF86EFAC),
                        foreground: c.statusOnline,
                        icon: LucideIcons.circleCheck,
                        message: updatePlatformNote(
                          service.platform,
                          isPersian: isPersian,
                        ),
                        isPersian: isPersian,
                      ),
                    ] else if (status == UpdateStatus.installing) ...[
                      const SizedBox(height: BriskSpacing.sp16),
                      _InlineStatusWell(
                        background: c.brandSubtle,
                        border: c.borderSelected,
                        foreground: c.brandText,
                        icon: LucideIcons.refreshCw,
                        spinner: motionEnabled,
                        message: isAndroid
                            ? (isPersian
                                ? 'در حال باز کردن نصب‌کننده…'
                                : 'Opening system installer…')
                            : (isPersian
                                ? 'در حال راه‌اندازی مجدد Brisk برای نصب…'
                                : 'Restarting Brisk to install…'),
                        isPersian: isPersian,
                      ),
                    ] else if (status == UpdateStatus.error) ...[
                      const SizedBox(height: BriskSpacing.sp16),
                      _InlineStatusWell(
                        background: c.statusDangerSubtle,
                        border: c.statusDangerBorder,
                        foreground: c.statusDangerText,
                        icon: LucideIcons.circleAlert,
                        message: (service.errorMessage != null &&
                                service.errorMessage!.trim().isNotEmpty)
                            ? service.errorMessage!.trim()
                            : (isPersian
                                ? 'دریافت یا بررسی به‌روزرسانی ناموفق بود. لطفاً دوباره تلاش کنید.'
                                : 'Could not download or verify the update. Please try again.'),
                        isPersian: isPersian,
                      ),
                    ],

                    const SizedBox(height: BriskSpacing.sp20),

                    // Action footer
                    _DialogActions(
                      service: service,
                      status: status,
                      isAndroid: isAndroid,
                      hasUpdate: update != null,
                      isPersian: isPersian,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _DialogActions extends StatelessWidget {
  const _DialogActions({
    required this.service,
    required this.status,
    required this.isAndroid,
    required this.hasUpdate,
    required this.isPersian,
  });

  final AppUpdateService service;
  final UpdateStatus status;
  final bool isAndroid;
  final bool hasUpdate;
  final bool isPersian;

  @override
  Widget build(BuildContext context) {
    final canSkip = hasUpdate &&
        status != UpdateStatus.downloading &&
        status != UpdateStatus.verifying &&
        status != UpdateStatus.installing;

    final Widget primaryButton = switch (status) {
      UpdateStatus.available => BriskButton(
          label: isPersian ? 'دانلود به‌روزرسانی' : 'Download update',
          leadingIcon: LucideIcons.download,
          variant: BriskButtonVariant.primary,
          isPersian: isPersian,
          onPressed: () => service.downloadUpdate(),
        ),
      UpdateStatus.readyToInstall => BriskButton(
          label: isAndroid
              ? (isPersian ? 'نصب به‌روزرسانی' : 'Install update')
              : (isPersian ? 'راه‌اندازی مجدد و نصب' : 'Restart & install'),
          leadingIcon:
              isAndroid ? LucideIcons.packageCheck : LucideIcons.refreshCw,
          variant: BriskButtonVariant.primary,
          isPersian: isPersian,
          onPressed: () => service.restartAndInstall(),
        ),
      UpdateStatus.error => BriskButton(
          label: isPersian ? 'تلاش مجدد' : 'Retry',
          leadingIcon: LucideIcons.rotateCw,
          variant: BriskButtonVariant.primary,
          isPersian: isPersian,
          onPressed: hasUpdate
              ? () => service.downloadUpdate()
              : () => service.checkForUpdates(manual: true),
        ),
      UpdateStatus.downloading => BriskButton(
          label: isPersian ? 'لغو دانلود' : 'Cancel',
          variant: BriskButtonVariant.secondary,
          isPersian: isPersian,
          onPressed: service.cancelDownload,
        ),
      UpdateStatus.verifying => BriskButton(
          label: isPersian ? 'در حال بررسی…' : 'Verifying…',
          variant: BriskButtonVariant.primary,
          isPersian: isPersian,
          onPressed: null,
        ),
      UpdateStatus.installing => BriskButton(
          label: isPersian ? 'در حال نصب…' : 'Installing…',
          variant: BriskButtonVariant.primary,
          isPersian: isPersian,
          onPressed: null,
        ),
      UpdateStatus.checking => BriskButton(
          label: isPersian ? 'در حال بررسی…' : 'Checking…',
          variant: BriskButtonVariant.primary,
          isPersian: isPersian,
          onPressed: null,
        ),
      UpdateStatus.idle || UpdateStatus.upToDate => BriskButton(
          label: isPersian ? 'تأیید' : 'Done',
          variant: BriskButtonVariant.primary,
          isPersian: isPersian,
          onPressed: () => Navigator.of(context).pop(),
        ),
    };

    final showLater = status != UpdateStatus.idle &&
        status != UpdateStatus.upToDate &&
        status != UpdateStatus.downloading;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 400;
        final skipButton = canSkip
            ? BriskButton(
                label: isPersian ? 'رد کردن این نسخه' : 'Skip this version',
                variant: BriskButtonVariant.ghost,
                compact: true,
                isPersian: isPersian,
                onPressed: () {
                  service.skipAvailableVersion();
                  Navigator.of(context).pop();
                },
              )
            : null;
        final laterButton = showLater
            ? BriskButton(
                label: isPersian ? 'بعداً' : 'Later',
                variant: BriskButtonVariant.secondary,
                isPersian: isPersian,
                onPressed: () => Navigator.of(context).pop(),
              )
            : null;

        if (compact) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              primaryButton,
              if (laterButton != null) ...[
                const SizedBox(height: BriskSpacing.sp8),
                laterButton,
              ],
              if (skipButton != null) ...[
                const SizedBox(height: BriskSpacing.sp4),
                Align(alignment: Alignment.center, child: skipButton),
              ],
            ],
          );
        }

        return Wrap(
          alignment: canSkip ? WrapAlignment.spaceBetween : WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: BriskSpacing.sp8,
          runSpacing: BriskSpacing.sp8,
          children: [
            ?skipButton,
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (laterButton != null) ...[
                  laterButton,
                  const SizedBox(width: BriskSpacing.sp8),
                ],
                primaryButton,
              ],
            ),
          ],
        );
      },
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({
    required this.background,
    required this.border,
    required this.foreground,
    required this.child,
    this.icon,
  });

  final Color background;
  final Color border;
  final Color foreground;
  final IconData? icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BriskRadius.full,
        border: Border.all(color: border, width: 1.0),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12.5, color: foreground),
            const SizedBox(width: 5),
          ],
          child,
        ],
      ),
    );
  }
}

class _InlineStatusWell extends StatelessWidget {
  const _InlineStatusWell({
    required this.background,
    required this.border,
    required this.foreground,
    required this.icon,
    required this.message,
    required this.isPersian,
    this.spinner = false,
  });

  final Color background;
  final Color border;
  final Color foreground;
  final IconData icon;
  final String message;
  final bool isPersian;
  final bool spinner;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: BriskSpacing.sp12,
        vertical: BriskSpacing.sp8,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BriskRadius.sm,
        border: Border.all(color: border, width: 1.0),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: spinner
                ? SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: foreground,
                    ),
                  )
                : Icon(icon, size: 15, color: foreground),
          ),
          const SizedBox(width: BriskSpacing.sp8),
          Expanded(
            child: Text(
              message,
              style: BriskType.caption(
                isPersian: isPersian,
                color: foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Renders release notes cleanly without raw `#`, `**`, or `- ` clutter.
class _FormattedReleaseNotes extends StatelessWidget {
  const _FormattedReleaseNotes({
    required this.rawNotes,
    required this.isPersian,
  });

  final String rawNotes;
  final bool isPersian;

  static String _stripInlineMarkdown(String input) {
    return input
        .replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (m) => m.group(1) ?? '')
        .replaceAllMapped(RegExp(r'__(.+?)__'), (m) => m.group(1) ?? '')
        .replaceAllMapped(RegExp(r'`([^`]+)`'), (m) => m.group(1) ?? '')
        .trim();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final trimmed = rawNotes.trim();
    if (trimmed.isEmpty) {
      return Text(
        isPersian
            ? 'رفع اشکال‌ها و بهبود عملکرد.'
            : 'Bug fixes and performance improvements.',
        style: BriskType.bodyCompact(
          isPersian: isPersian,
          color: c.textSecondary,
        ),
      );
    }

    final lines = trimmed.split(RegExp(r'\r?\n'));
    final widgets = <Widget>[];
    final headingRe = RegExp(r'^#{1,6}\s+');
    final bulletRe = RegExp(r'^[-*•]\s+');

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        if (widgets.isNotEmpty) {
          widgets.add(const SizedBox(height: BriskSpacing.sp8));
        }
        continue;
      }

      if (headingRe.hasMatch(line)) {
        final text = _stripInlineMarkdown(line.replaceFirst(headingRe, ''));
        if (text.isEmpty) continue;
        if (widgets.isNotEmpty) {
          widgets.add(const SizedBox(height: BriskSpacing.sp8));
        }
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: BriskSpacing.sp4),
            child: Text(
              text,
              style: BriskType.labelStrong(
                isPersian: isPersian,
                color: c.textPrimary,
              ),
            ),
          ),
        );
        continue;
      }

      if (bulletRe.hasMatch(line)) {
        final text = _stripInlineMarkdown(line.replaceFirst(bulletRe, ''));
        if (text.isEmpty) continue;
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: Container(
                    width: 4.5,
                    height: 4.5,
                    decoration: BoxDecoration(
                      color: c.brandText,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                const SizedBox(width: BriskSpacing.sp8),
                Expanded(
                  child: Text(
                    text,
                    style: BriskType.bodyCompact(
                      isPersian: isPersian,
                      color: c.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        continue;
      }

      widgets.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 5),
          child: Text(
            _stripInlineMarkdown(line),
            style: BriskType.bodyCompact(
              isPersian: isPersian,
              color: c.textSecondary,
            ),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: widgets,
    );
  }
}

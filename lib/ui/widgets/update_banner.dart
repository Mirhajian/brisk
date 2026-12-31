import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../services/app_update_service.dart';
import '../design/design_system.dart';
import 'motion.dart';
import 'update_dialog.dart';

/// Formats a byte count cleanly as KB or MB with optional Persian digits.
String formatUpdateBytes(int bytes, {required bool isPersian}) {
  if (bytes <= 0) {
    return BriskDigits.localize('0 MB', isPersian: isPersian);
  }
  const kb = 1024.0;
  const mb = 1024.0 * 1024.0;
  final raw = bytes >= mb
      ? '${(bytes / mb).toStringAsFixed(1)} MB'
      : '${(bytes / kb).round()} KB';
  return BriskDigits.localize(raw, isPersian: isPersian);
}

/// Formats a version tag as `vX.Y.Z` without duplicate `v` prefixes,
/// localizing digits when [isPersian] is true.
String formatUpdateVersion(String version, {required bool isPersian}) {
  final trimmed = version.trim();
  final clean = trimmed.startsWith('v') || trimmed.startsWith('V')
      ? trimmed.substring(1)
      : trimmed;
  return BriskDigits.localize('v$clean', isPersian: isPersian);
}

/// Formats a download progress line such as `26% · 12.4 / 48.0 MB`.
String formatUpdateProgressLine({
  required double progress,
  required int receivedBytes,
  required int totalBytes,
  required bool isPersian,
}) {
  final clamped = progress.clamp(0.0, 1.0);
  final pct = '${(clamped * 100).round()}%';
  if (totalBytes > 0) {
    final recMb = (receivedBytes / (1024.0 * 1024.0)).toStringAsFixed(1);
    final totMb = (totalBytes / (1024.0 * 1024.0)).toStringAsFixed(1);
    return BriskDigits.localize('$pct · $recMb / $totMb MB',
        isPersian: isPersian);
  }
  if (receivedBytes > 0) {
    final rec = formatUpdateBytes(receivedBytes, isPersian: false);
    return BriskDigits.localize('$pct · $rec', isPersian: isPersian);
  }
  return BriskDigits.localize(pct, isPersian: isPersian);
}

/// Friendly relative timestamp for the last update check.
String formatUpdateLastChecked(
  DateTime? lastCheckedAt, {
  required bool isPersian,
  DateTime? now,
}) {
  if (lastCheckedAt == null) {
    return isPersian ? 'هنوز بررسی نشده' : 'Never checked';
  }
  final ref = now ?? DateTime.now();
  final diff = ref.difference(lastCheckedAt);
  if (diff.inSeconds < 60) {
    return isPersian ? 'همین الان' : 'Just now';
  }
  if (diff.inMinutes < 60) {
    final m = diff.inMinutes;
    return BriskDigits.localize(
      isPersian ? '$m دقیقه پیش' : '${m}m ago',
      isPersian: isPersian,
    );
  }
  if (diff.inHours < 24) {
    final h = diff.inHours;
    return BriskDigits.localize(
      isPersian ? '$h ساعت پیش' : '${h}h ago',
      isPersian: isPersian,
    );
  }
  return BriskDateFormatter.formatChatListTime(
    lastCheckedAt.millisecondsSinceEpoch,
    isPersian: isPersian,
    now: ref,
  );
}

/// Honest, platform-accurate note describing SHA-256 verification and install.
String updatePlatformNote(
  UpdatePlatform platform, {
  required bool isPersian,
}) {
  return switch (platform) {
    UpdatePlatform.android => isPersian
        ? 'پیش از باز کردن نصب‌کننده سیستم، اصالت فایل با SHA-256 بررسی می‌شود.'
        : 'Verifies SHA-256 before opening the system installer.',
    UpdatePlatform.macos || UpdatePlatform.windows => isPersian
        ? 'فایل با SHA-256 بررسی می‌شود و سپس بی‌ریسک برای تکمیل نصب راه‌اندازی مجدد می‌شود.'
        : 'Verifies SHA-256 and restarts Brisk to finish installing.',
    UpdatePlatform.unsupported => isPersian
        ? 'به‌روزرسانی خودکار در این پلتفرم در دسترس نیست.'
        : 'Automatic updates are not available on this platform.',
  };
}

/// Calm, zero-blur inline banner surfacing actionable Brisk app updates.
///
/// Honors bilingual EN/FA RTL, Persian digits, light/dark tokens, compact
/// mobile wrapping (`320–390px`), and system reduce-motion settings.
class BriskUpdateBanner extends StatelessWidget {
  const BriskUpdateBanner({
    super.key,
    required this.service,
    required this.isPersian,
    this.margin = EdgeInsets.zero,
  });

  final AppUpdateService service;
  final bool isPersian;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final motionEnabled = BriskMotion.isEnabled(context);

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final update = service.availableUpdate;
        final visible = service.showBanner &&
            update != null &&
            switch (service.status) {
              UpdateStatus.available ||
              UpdateStatus.downloading ||
              UpdateStatus.verifying ||
              UpdateStatus.readyToInstall ||
              UpdateStatus.installing =>
                true,
              _ => false,
            };

        return AnimatedSize(
          duration: motionEnabled
              ? const Duration(milliseconds: 180)
              : Duration.zero,
          curve: BriskCurves.easeOut,
          alignment: Alignment.topCenter,
          child: visible
              ? Padding(
                  padding: margin,
                  child: _BannerBody(
                    service: service,
                    update: update,
                    isPersian: isPersian,
                    motionEnabled: motionEnabled,
                  ),
                )
              : const SizedBox.shrink(),
        );
      },
    );
  }
}

class _BannerBody extends StatelessWidget {
  const _BannerBody({
    required this.service,
    required this.update,
    required this.isPersian,
    required this.motionEnabled,
  });

  final AppUpdateService service;
  final AppUpdateInfo update;
  final bool isPersian;
  final bool motionEnabled;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final status = service.status;
    final isAndroid = service.platform == UpdatePlatform.android;
    final versionLabel = formatUpdateVersion(
      update.version,
      isPersian: isPersian,
    );

    final Color bg;
    final Color border;
    final Color iconBg;
    final Color iconFg;
    final IconData icon;
    final String title;
    String? subtitle;

    switch (status) {
      case UpdateStatus.available:
        bg = c.brandSubtle;
        border = c.borderSelected;
        iconBg = c.elevated;
        iconFg = c.brandText;
        icon = LucideIcons.download;
        title = isPersian
            ? 'نسخه جدید بی‌ریسک $versionLabel در دسترس است'
            : 'Brisk $versionLabel is available';
        final sizeBytes = update.asset.sizeBytes;
        if (sizeBytes > 0) {
          subtitle = formatUpdateBytes(sizeBytes, isPersian: isPersian);
        }
      case UpdateStatus.downloading:
        bg = c.elevated;
        border = c.borderSubtle;
        iconBg = c.brandSubtle;
        iconFg = c.brandText;
        icon = LucideIcons.arrowDownToLine;
        title = isPersian
            ? 'در حال دانلود بی‌ریسک $versionLabel'
            : 'Downloading Brisk $versionLabel';
        subtitle = formatUpdateProgressLine(
          progress: service.downloadProgress,
          receivedBytes: service.receivedBytes,
          totalBytes: service.totalBytes > 0
              ? service.totalBytes
              : update.asset.sizeBytes,
          isPersian: isPersian,
        );
      case UpdateStatus.verifying:
        bg = c.glacierSubtle;
        border = c.borderSelected;
        iconBg = c.elevated;
        iconFg = c.glacierAccent;
        icon = LucideIcons.shieldCheck;
        title = isPersian
            ? 'در حال بررسی اصالت و سلامت فایل…'
            : 'Verifying download integrity…';
      case UpdateStatus.readyToInstall:
        bg = c.isDark ? const Color(0xFF142A20) : const Color(0xFFECFDF3);
        border = c.isDark ? const Color(0xFF1F5438) : const Color(0xFF86EFAC);
        iconBg = c.isDark ? const Color(0xFF183D2A) : const Color(0xFFDCFCE7);
        iconFg = c.statusOnline;
        icon = LucideIcons.shieldCheck;
        title = isAndroid
            ? (isPersian
                ? 'بی‌ریسک $versionLabel آماده است — برای نصب لمس کنید'
                : 'Brisk $versionLabel is ready — Tap to install')
            : (isPersian
                ? 'بی‌ریسک $versionLabel آماده است — برای نصب راه‌اندازی مجدد کنید'
                : 'Brisk $versionLabel is ready — Restart to install');
      case UpdateStatus.installing:
        bg = c.elevated;
        border = c.borderSubtle;
        iconBg = c.brandSubtle;
        iconFg = c.brandText;
        icon = LucideIcons.refreshCw;
        title = isAndroid
            ? (isPersian ? 'در حال باز کردن نصب‌کننده…' : 'Opening installer…')
            : (isPersian
                ? 'در حال راه‌اندازی مجدد بی‌ریسک برای نصب…'
                : 'Restarting Brisk to install…');
      default:
        return const SizedBox.shrink();
    }

    final showDismiss = status == UpdateStatus.available ||
        status == UpdateStatus.readyToInstall;

    final leadingBadge = Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: iconBg,
        borderRadius: BriskRadius.sm,
        border: Border.all(color: border, width: 1.0),
      ),
      alignment: Alignment.center,
      child: (status == UpdateStatus.verifying ||
                  status == UpdateStatus.installing) &&
              motionEnabled
          ? SizedBox(
              width: 15,
              height: 15,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: iconFg,
              ),
            )
          : Icon(icon, size: 16, color: iconFg),
    );

    final dismissButton = showDismiss
        ? BriskIconButton(
            tooltip: isPersian ? 'بستن' : 'Dismiss',
            icon: const Icon(LucideIcons.x),
            iconSize: 16,
            size: 36,
            color: c.textSecondary,
            onPressed: service.dismissBanner,
          )
        : null;

    final progressWidget = status == UpdateStatus.downloading
        ? Padding(
            padding: const EdgeInsets.only(top: BriskSpacing.sp8),
            child: ClipRRect(
              borderRadius: BriskRadius.full,
              child: LinearProgressIndicator(
                value: service.downloadProgress > 0 || service.totalBytes > 0
                    ? service.downloadProgress.clamp(0.0, 1.0)
                    : (motionEnabled ? null : 0.0),
                minHeight: 3,
                backgroundColor: c.surface2,
                valueColor: AlwaysStoppedAnimation<Color>(c.brandPrimary),
              ),
            ),
          )
        : null;

    List<Widget> buildActions() {
      return switch (status) {
        UpdateStatus.available => [
            BriskButton(
              label: isPersian ? 'تغییرات جدید' : "What's new",
              variant: BriskButtonVariant.ghost,
              compact: true,
              isPersian: isPersian,
              onPressed: () => showBriskUpdateDialog(
                context,
                service: service,
                isPersian: isPersian,
              ),
            ),
            BriskButton(
              label: isPersian ? 'دانلود' : 'Download',
              variant: BriskButtonVariant.primary,
              leadingIcon: LucideIcons.download,
              compact: true,
              isPersian: isPersian,
              onPressed: () => service.downloadUpdate(),
            ),
          ],
        UpdateStatus.downloading => [
            BriskButton(
              label: isPersian ? 'لغو' : 'Cancel',
              variant: BriskButtonVariant.secondary,
              compact: true,
              isPersian: isPersian,
              onPressed: service.cancelDownload,
            ),
          ],
        UpdateStatus.readyToInstall => [
            BriskButton(
              label: isPersian ? 'تغییرات جدید' : "What's new",
              variant: BriskButtonVariant.ghost,
              compact: true,
              isPersian: isPersian,
              onPressed: () => showBriskUpdateDialog(
                context,
                service: service,
                isPersian: isPersian,
              ),
            ),
            BriskButton(
              label: isAndroid
                  ? (isPersian ? 'نصب به‌روزرسانی' : 'Install update')
                  : (isPersian ? 'راه‌اندازی مجدد و نصب' : 'Restart & update'),
              variant: BriskButtonVariant.primary,
              leadingIcon: isAndroid
                  ? LucideIcons.packageCheck
                  : LucideIcons.refreshCw,
              compact: true,
              isPersian: isPersian,
              onPressed: () => service.restartAndInstall(),
            ),
          ],
        _ => const <Widget>[],
      };
    }

    final textColumn = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: BriskType.labelStrong(
            isPersian: isPersian,
            color: c.textPrimary,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Text(
              subtitle,
              style: BriskType.micro(
                isPersian: isPersian,
                color: c.textSecondary,
                tabular: true,
              ),
            ),
          ),
        ],
        ?progressWidget,
      ],
    );

    return Directionality(
      textDirection: isPersian ? TextDirection.rtl : TextDirection.ltr,
      child: Semantics(
        liveRegion: true,
        label: title,
        child: Container(
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BriskRadius.md,
            border: Border.all(color: border, width: 1.0),
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: BriskSpacing.sp12,
            vertical: BriskSpacing.sp12,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final actions = buildActions();
              final stacked = constraints.maxWidth < 540;

              if (stacked) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        leadingBadge,
                        const SizedBox(width: BriskSpacing.sp12),
                        Expanded(child: textColumn),
                        if (dismissButton != null) ...[
                          const SizedBox(width: BriskSpacing.sp4),
                          dismissButton,
                        ],
                      ],
                    ),
                    if (actions.isNotEmpty) ...[
                      const SizedBox(height: BriskSpacing.sp12),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: BriskSpacing.sp8,
                        runSpacing: BriskSpacing.sp8,
                        children: actions,
                      ),
                    ],
                  ],
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  leadingBadge,
                  const SizedBox(width: BriskSpacing.sp12),
                  Expanded(child: textColumn),
                  if (actions.isNotEmpty) ...[
                    const SizedBox(width: BriskSpacing.sp12),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < actions.length; i++) ...[
                          if (i > 0) const SizedBox(width: BriskSpacing.sp8),
                          actions[i],
                        ],
                      ],
                    ),
                  ],
                  if (dismissButton != null) ...[
                    const SizedBox(width: BriskSpacing.sp4),
                    dismissButton,
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

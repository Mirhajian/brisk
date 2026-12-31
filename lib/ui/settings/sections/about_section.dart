import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/app_version.dart';
import '../../../services/app_update_service.dart';
import '../../../services/matrix_service.dart';
import '../../../state/app_controller.dart';
import '../../design/design_system.dart';
import '../../widgets/motion.dart';
import '../../widgets/update_banner.dart';
import '../../widgets/update_dialog.dart';
import '../settings_primitives.dart';

/// Clean About Brisk section with untouched logo, app info, optional Software
/// Updates card, connected server, and real probed server capability pills.
class AboutSettingsSection extends StatelessWidget {
  const AboutSettingsSection({
    super.key,
    required this.controller,
    required this.onShowToast,
    this.updateService,
  });

  final AppController controller;
  final void Function(String message, {bool isError}) onShowToast;
  final AppUpdateService? updateService;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = c.strings;
    final colors = context.briskColors;
    final caps = c.serverCapabilities;
    final session = c.session;
    final parsedHost = session != null
        ? Uri.tryParse(session.homeserverUrl)?.host
        : null;
    final serverName = session?.serverName ??
        (parsedHost != null && parsedHost.isNotEmpty ? parsedHost : null);

    final (String syncLabel, SettingsIconTone syncTone) = switch (c.syncState) {
      SyncConnectionState.syncing => (s.syncConnected, SettingsIconTone.success),
      SyncConnectionState.connecting =>
        (s.syncConnecting, SettingsIconTone.warning),
      SyncConnectionState.error => (s.syncError, SettingsIconTone.danger),
      SyncConnectionState.disconnected =>
        (s.isRtl ? 'آفلاین' : 'Offline', SettingsIconTone.neutral),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroupCard(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: colors.surface2,
                    borderRadius: BriskRadius.md,
                    border: Border.all(color: colors.borderSubtle),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Image.asset(
                    'assets/logo/brisk_logo.png',
                    width: 56,
                    height: 56,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Center(
                      child: Icon(
                        LucideIcons.messageSquare,
                        color: colors.brandPrimary,
                        size: 28,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.appName,
                        style: BriskType.pageTitle(
                          isPersian: s.isRtl,
                          color: colors.textPrimary,
                        ).copyWith(fontSize: 20),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        s.isRtl
                            ? 'پیام‌رسانی سریع و خصوصی و تماس‌های شفاف.'
                            : 'Fast, private messaging and crystal-clear calls.',
                        style: BriskType.caption(
                          isPersian: s.isRtl,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                SettingsPill(
                  label: BriskDigits.localize(
                    'v$kBriskAppVersion',
                    isPersian: s.isRtl,
                  ),
                  isPersian: s.isRtl,
                  tone: SettingsIconTone.brand,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              s.isRtl
                  ? 'بی\u200cریسک برای پیام‌رسانی روزمره آرام و پاسخ‌گو، تماس‌های صوتی و تصویری باکیفیت همراه با اشتراک‌گذاری صفحه و جابه‌جایی روان بین چند حساب ساخته شده است — با محافظت رمزنگاری سرتاسری.'
                  : 'Brisk is designed for calm, responsive everyday messaging, crisp voice and video calls with screen sharing, and seamless switching across multiple accounts — protected by end-to-end encryption.',
              style: BriskType.bodyCompact(
                isPersian: s.isRtl,
                color: colors.textSecondary,
              ).copyWith(height: 1.55),
            ),
          ],
        ),
        if (updateService != null) ...[
          const SizedBox(height: 22),
          _SoftwareUpdatesCard(
            service: updateService!,
            isPersian: s.isRtl,
          ),
        ],
        const SizedBox(height: 22),
        SettingsGroupHeading(
          title: s.isRtl ? 'سرور و قابلیت‌ها' : 'Server & capabilities',
          isPersian: s.isRtl,
          trailing: session == null
              ? null
              : BriskButton(
                  label: caps.isProbing
                      ? (s.isRtl ? 'در حال بررسی…' : 'Probing…')
                      : (s.isRtl ? 'بررسی مجدد' : 'Refresh'),
                  leadingIcon: LucideIcons.refreshCw,
                  variant: BriskButtonVariant.ghost,
                  compact: true,
                  isPersian: s.isRtl,
                  onPressed: caps.isProbing
                      ? null
                      : () => c.refreshServerCapabilities(force: true),
                ),
        ),
        SettingsGroupCard(
          children: [
            if (serverName != null) ...[
              SettingsKeyValueRow(
                icon: LucideIcons.server,
                label: s.isRtl ? 'سرور متصل' : 'Connected server',
                value: serverName,
                isPersian: s.isRtl,
                ltrValue: true,
                onCopy: () {
                  Clipboard.setData(ClipboardData(text: serverName));
                  onShowToast(s.copied);
                },
              ),
              const SettingsDivider(indent: 42),
            ],
            if (caps.serverSoftwareHint != null) ...[
              SettingsKeyValueRow(
                icon: LucideIcons.cpu,
                label: s.isRtl ? 'نوع سرور' : 'Server software',
                value: caps.serverSoftwareHint!,
                isPersian: s.isRtl,
                ltrValue: true,
              ),
              const SettingsDivider(indent: 42),
            ],
            SettingsKeyValueRow(
              icon: LucideIcons.activity,
              label: s.isRtl ? 'وضعیت همگام‌سازی' : 'Sync status',
              value: '',
              isPersian: s.isRtl,
              trailing: SettingsPill(
                label: syncLabel,
                isPersian: s.isRtl,
                tone: syncTone,
              ),
            ),
            const SettingsDivider(indent: 16),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SettingsPill(
                    label: s.isRtl ? 'رمزنگاری سرتاسری' : 'E2EE',
                    isPersian: s.isRtl,
                    tone: SettingsIconTone.success,
                    icon: LucideIcons.shieldCheck,
                  ),
                  SettingsPill(
                    label: caps.canUseKeyBackup
                        ? (s.isRtl ? 'پشتیبان کلید' : 'Key backup')
                        : (s.isRtl ? 'بدون پشتیبان ابری' : 'Local keys only'),
                    isPersian: s.isRtl,
                    tone: caps.canUseKeyBackup
                        ? SettingsIconTone.success
                        : SettingsIconTone.warning,
                    icon: caps.canUseKeyBackup
                        ? LucideIcons.cloud
                        : LucideIcons.hardDrive,
                  ),
                  SettingsPill(
                    label: caps.canUsePresence
                        ? (s.isRtl ? 'وضعیت آنلاین' : 'Presence')
                        : (s.isRtl ? 'بدون وضعیت آنلاین' : 'No presence'),
                    isPersian: s.isRtl,
                    tone: caps.canUsePresence
                        ? SettingsIconTone.success
                        : SettingsIconTone.neutral,
                    icon: caps.canUsePresence
                        ? LucideIcons.radio
                        : LucideIcons.circleSlash,
                  ),
                  if (caps.supportsTurn == true)
                    SettingsPill(
                      label: s.isRtl ? 'رله تماس TURN' : 'TURN relay',
                      isPersian: s.isRtl,
                      tone: SettingsIconTone.success,
                      icon: LucideIcons.phoneCall,
                    ),
                  if (caps.canUseMatrixRtc)
                    SettingsPill(
                      label: s.isRtl ? 'تماس گروهی' : 'MatrixRTC',
                      isPersian: s.isRtl,
                      tone: SettingsIconTone.success,
                      icon: LucideIcons.video,
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        SettingsGroupCard(
          children: [
            SettingsKeyValueRow(
              icon: LucideIcons.languages,
              label: s.isRtl ? 'زبان‌ها' : 'Languages',
              value: s.isRtl
                  ? 'انگلیسی و فارسی (راست‌به‌چپ)'
                  : 'English & Persian (RTL)',
              isPersian: s.isRtl,
            ),
          ],
        ),
      ],
    );
  }
}

class _SoftwareUpdatesCard extends StatelessWidget {
  const _SoftwareUpdatesCard({
    required this.service,
    required this.isPersian,
  });

  final AppUpdateService service;
  final bool isPersian;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final motionEnabled = BriskMotion.isEnabled(context);

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final status = service.status;
        final update = service.availableUpdate;
        final isAndroid = service.platform == UpdatePlatform.android;
        final targetVersion = update != null
            ? formatUpdateVersion(update.version, isPersian: isPersian)
            : null;
        final totalBytes = service.totalBytes > 0
            ? service.totalBytes
            : (update?.asset.sizeBytes ?? 0);

        final (
          IconData icon,
          SettingsIconTone tone,
          String pillLabel,
          String headline,
          String detail,
        ) = switch (status) {
          UpdateStatus.checking => (
              LucideIcons.refreshCw,
              SettingsIconTone.neutral,
              isPersian ? 'در حال بررسی…' : 'Checking…',
              isPersian ? 'در حال بررسی نسخه جدید…' : 'Checking for updates…',
              formatUpdateLastChecked(
                service.lastCheckedAt,
                isPersian: isPersian,
              ),
            ),
          UpdateStatus.upToDate => (
              LucideIcons.circleCheck,
              SettingsIconTone.success,
              isPersian ? 'به‌روز است' : 'Up to date',
              isPersian
                  ? 'بی\u200cریسک شما به‌روز است'
                  : 'Brisk is up to date',
              isPersian
                  ? 'آخرین بررسی: ${formatUpdateLastChecked(service.lastCheckedAt, isPersian: true)}'
                  : 'Last checked: ${formatUpdateLastChecked(service.lastCheckedAt, isPersian: false)}',
            ),
          UpdateStatus.available => (
              LucideIcons.download,
              SettingsIconTone.brand,
              isPersian ? 'نسخه جدید' : 'Update available',
              targetVersion != null
                  ? (isPersian
                      ? 'نسخه $targetVersion در دسترس است'
                      : 'Brisk $targetVersion is available')
                  : (isPersian
                      ? 'نسخه جدید در دسترس است'
                      : 'Update available'),
              (update?.asset.sizeBytes ?? 0) > 0
                  ? formatUpdateBytes(
                      update!.asset.sizeBytes,
                      isPersian: isPersian,
                    )
                  : (isPersian
                      ? 'آخرین بررسی: ${formatUpdateLastChecked(service.lastCheckedAt, isPersian: true)}'
                      : 'Last checked: ${formatUpdateLastChecked(service.lastCheckedAt, isPersian: false)}'),
            ),
          UpdateStatus.downloading => (
              LucideIcons.arrowDownToLine,
              SettingsIconTone.brand,
              BriskDigits.localize(
                isPersian
                    ? 'دانلود ${(service.downloadProgress.clamp(0.0, 1.0) * 100).round()}%'
                    : 'Downloading ${(service.downloadProgress.clamp(0.0, 1.0) * 100).round()}%',
                isPersian: isPersian,
              ),
              targetVersion != null
                  ? (isPersian
                      ? 'در حال دانلود $targetVersion'
                      : 'Downloading $targetVersion')
                  : (isPersian
                      ? 'در حال دانلود به‌روزرسانی'
                      : 'Downloading update'),
              formatUpdateProgressLine(
                progress: service.downloadProgress,
                receivedBytes: service.receivedBytes,
                totalBytes: totalBytes,
                isPersian: isPersian,
              ),
            ),
          UpdateStatus.verifying => (
              LucideIcons.shieldCheck,
              SettingsIconTone.brand,
              isPersian ? 'در حال بررسی…' : 'Verifying…',
              isPersian
                  ? 'در حال بررسی اصالت فایل…'
                  : 'Verifying download integrity…',
              isPersian ? 'بررسی امضای SHA-256' : 'Checking SHA-256 checksum',
            ),
          UpdateStatus.readyToInstall => (
              LucideIcons.shieldCheck,
              SettingsIconTone.success,
              isPersian ? 'آماده نصب' : 'Ready to install',
              targetVersion != null
                  ? (isPersian
                      ? 'نسخه $targetVersion آماده نصب است'
                      : 'Brisk $targetVersion is ready')
                  : (isPersian
                      ? 'به‌روزرسانی آماده نصب است'
                      : 'Update is ready to install'),
              service.checksumVerified
                  ? (isPersian
                      ? 'تأیید شده با SHA-256'
                      : 'SHA-256 verified')
                  : (isPersian
                      ? 'آماده تکمیل نصب'
                      : 'Ready to finish installing'),
            ),
          UpdateStatus.installing => (
              LucideIcons.refreshCw,
              SettingsIconTone.brand,
              isPersian ? 'در حال نصب…' : 'Installing…',
              isAndroid
                  ? (isPersian
                      ? 'در حال باز کردن نصب‌کننده…'
                      : 'Opening system installer…')
                  : (isPersian
                      ? 'در حال راه‌اندازی مجدد بی\u200cریسک…'
                      : 'Restarting Brisk to install…'),
              updatePlatformNote(service.platform, isPersian: isPersian),
            ),
          UpdateStatus.error => (
              LucideIcons.circleAlert,
              SettingsIconTone.danger,
              isPersian ? 'بررسی ناموفق' : 'Check failed',
              isPersian ? 'بررسی به‌روزرسانی ناموفق بود' : 'Update check failed',
              (service.errorMessage != null &&
                      service.errorMessage!.trim().isNotEmpty)
                  ? service.errorMessage!.trim()
                  : (isPersian
                      ? 'اتصال را بررسی کنید و دوباره تلاش کنید.'
                      : 'Check your connection and try again.'),
            ),
          UpdateStatus.idle => (
              LucideIcons.sparkles,
              SettingsIconTone.neutral,
              isPersian ? 'آماده' : 'Ready',
              isPersian
                  ? 'بررسی برای نسخه‌های جدید بی\u200cریسک'
                  : 'Check for new versions of Brisk',
              isPersian
                  ? 'آخرین بررسی: ${formatUpdateLastChecked(service.lastCheckedAt, isPersian: true)}'
                  : 'Last checked: ${formatUpdateLastChecked(service.lastCheckedAt, isPersian: false)}',
            ),
        };

        final Widget primaryAction = switch (status) {
          UpdateStatus.idle || UpdateStatus.upToDate => BriskButton(
              label: isPersian ? 'بررسی به‌روزرسانی' : 'Check for updates',
              leadingIcon: LucideIcons.refreshCw,
              variant: BriskButtonVariant.secondary,
              compact: true,
              isPersian: isPersian,
              onPressed: () => service.checkForUpdates(manual: true),
            ),
          UpdateStatus.checking => BriskButton(
              label: isPersian ? 'در حال بررسی…' : 'Checking…',
              leadingIcon: LucideIcons.refreshCw,
              variant: BriskButtonVariant.secondary,
              compact: true,
              isPersian: isPersian,
              onPressed: null,
            ),
          UpdateStatus.available => BriskButton(
              label: isPersian ? 'دانلود' : 'Download',
              leadingIcon: LucideIcons.download,
              variant: BriskButtonVariant.primary,
              compact: true,
              isPersian: isPersian,
              onPressed: () => service.downloadUpdate(),
            ),
          UpdateStatus.downloading => BriskButton(
              label: isPersian ? 'لغو' : 'Cancel',
              variant: BriskButtonVariant.secondary,
              compact: true,
              isPersian: isPersian,
              onPressed: service.cancelDownload,
            ),
          UpdateStatus.verifying => BriskButton(
              label: isPersian ? 'در حال بررسی…' : 'Verifying…',
              variant: BriskButtonVariant.primary,
              compact: true,
              isPersian: isPersian,
              onPressed: null,
            ),
          UpdateStatus.readyToInstall => BriskButton(
              label: isAndroid
                  ? (isPersian ? 'نصب به‌روزرسانی' : 'Install update')
                  : (isPersian ? 'راه‌اندازی مجدد و نصب' : 'Restart & install'),
              leadingIcon: isAndroid
                  ? LucideIcons.packageCheck
                  : LucideIcons.refreshCw,
              variant: BriskButtonVariant.primary,
              compact: true,
              isPersian: isPersian,
              onPressed: () => service.restartAndInstall(),
            ),
          UpdateStatus.installing => BriskButton(
              label: isPersian ? 'در حال نصب…' : 'Installing…',
              variant: BriskButtonVariant.primary,
              compact: true,
              isPersian: isPersian,
              onPressed: null,
            ),
          UpdateStatus.error => BriskButton(
              label: isPersian ? 'تلاش مجدد' : 'Retry',
              leadingIcon: LucideIcons.rotateCw,
              variant: BriskButtonVariant.secondary,
              compact: true,
              isPersian: isPersian,
              onPressed: update != null
                  ? () => service.downloadUpdate()
                  : () => service.checkForUpdates(manual: true),
            ),
        };

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsGroupHeading(
              title: isPersian ? 'به‌روزرسانی نرم‌افزار' : 'Software updates',
              isPersian: isPersian,
              trailing: SettingsPill(
                label: pillLabel,
                isPersian: isPersian,
                tone: tone,
              ),
            ),
            SettingsGroupCard(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SettingsIconTile(
                            icon: icon,
                            tone: tone,
                            size: 36,
                            iconSize: 17,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  headline,
                                  style: BriskType.bodyCompact(
                                    isPersian: isPersian,
                                    color: c.textPrimary,
                                    weight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  detail,
                                  style: BriskType.caption(
                                    isPersian: isPersian,
                                    color: status == UpdateStatus.error
                                        ? c.statusDangerText
                                        : c.textMuted,
                                    tabular: true,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (status == UpdateStatus.downloading) ...[
                        const SizedBox(height: 12),
                        ClipRRect(
                          borderRadius: BriskRadius.full,
                          child: LinearProgressIndicator(
                            value: service.downloadProgress > 0 ||
                                    totalBytes > 0
                                ? service.downloadProgress.clamp(0.0, 1.0)
                                : (motionEnabled ? null : 0.0),
                            minHeight: 3,
                            backgroundColor: c.surface2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              c.brandPrimary,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          primaryAction,
                          if (update != null)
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
                        ],
                      ),
                    ],
                  ),
                ),
                const SettingsDivider(indent: 16),
                SettingsSwitchRow(
                  icon: LucideIcons.clock,
                  title: isPersian ? 'بررسی خودکار' : 'Check automatically',
                  subtitle: isPersian
                      ? 'بررسی نسخه‌های جدید در پس‌زمینه'
                      : 'Check for new releases in the background',
                  value: service.autoCheckEnabled,
                  onChanged: (v) => service.setAutoCheckEnabled(v),
                  isPersian: isPersian,
                ),
                const SettingsDivider(indent: 60),
                SettingsSwitchRow(
                  icon: LucideIcons.downloadCloud,
                  title: isPersian
                      ? 'دانلود خودکار'
                      : 'Download automatically',
                  subtitle: isPersian
                      ? 'دانلود نسخه‌های جدید پیش از راه‌اندازی مجدد'
                      : 'Download verified updates in the background',
                  value: service.autoDownloadEnabled,
                  onChanged: (v) => service.setAutoDownloadEnabled(v),
                  isPersian: isPersian,
                ),
                const SettingsDivider(indent: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1.5),
                        child: Icon(
                          LucideIcons.shieldCheck,
                          size: 14,
                          color: c.textMuted,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          updatePlatformNote(
                            service.platform,
                            isPersian: isPersian,
                          ),
                          style: BriskType.micro(
                            isPersian: isPersian,
                            color: c.textMuted,
                            tabular: false,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

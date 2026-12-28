import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../services/matrix_service.dart';
import '../../../state/app_controller.dart';
import '../../design/design_system.dart';
import '../settings_primitives.dart';

/// Clean About Brisk section with untouched logo, app info, connected server,
/// and real probed server capability pills (zero stack buzzwords, zero example.com).
class AboutSettingsSection extends StatelessWidget {
  const AboutSettingsSection({
    super.key,
    required this.controller,
    required this.onShowToast,
  });

  final AppController controller;
  final void Function(String message, {bool isError}) onShowToast;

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
                  label: BriskDigits.localize('v1.3.0+5', isPersian: s.isRtl),
                  isPersian: s.isRtl,
                  tone: SettingsIconTone.brand,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              s.isRtl
                  ? 'Brisk برای پیام‌رسانی روزمره آرام و پاسخ‌گو، تماس‌های صوتی و تصویری باکیفیت همراه با اشتراک‌گذاری صفحه و جابه‌جایی روان بین چند حساب ساخته شده است — با محافظت رمزنگاری سرتاسری.'
                  : 'Brisk is designed for calm, responsive everyday messaging, crisp voice and video calls with screen sharing, and seamless switching across multiple accounts — protected by end-to-end encryption.',
              style: BriskType.bodyCompact(
                isPersian: s.isRtl,
                color: colors.textSecondary,
              ).copyWith(height: 1.55),
            ),
          ],
        ),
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

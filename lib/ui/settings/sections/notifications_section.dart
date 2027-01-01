import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../platform/sound_service.dart';
import '../../../state/app_controller.dart';
import '../../design/design_system.dart';
import '../settings_primitives.dart';

/// Notifications & Sounds section (including Phase 1 closed-app background
/// connection on Android and menu bar / system tray + launch-at-login on desktop).
class NotificationsSettingsSection extends StatefulWidget {
  const NotificationsSettingsSection({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  State<NotificationsSettingsSection> createState() =>
      _NotificationsSettingsSectionState();
}

class _NotificationsSettingsSectionState
    extends State<NotificationsSettingsSection> {
  bool get _isAndroid => !kIsWeb && Platform.isAndroid;
  bool get _isMacOS => !kIsWeb && Platform.isMacOS;
  bool get _isWindows => !kIsWeb && Platform.isWindows;
  bool get _isDesktop => _isMacOS || _isWindows;

  @override
  void initState() {
    super.initState();
    if (_isAndroid && widget.controller.backgroundNotificationsEnabled) {
      widget.controller.refreshBackgroundSyncStats();
    }
  }

  String _formatBytes(int bytes, {required bool isRtl}) {
    final String raw;
    if (bytes < 1024) {
      raw = '$bytes B';
    } else if (bytes < 1024 * 1024) {
      raw = '${(bytes / 1024).toStringAsFixed(1)} KB';
    } else {
      raw = '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return BriskDigits.localize(raw, isPersian: isRtl);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final colors = context.briskColors;
    final mutedCount = c.allRooms.where((r) => c.isMuted(r.id)).length;
    final stats = c.backgroundSyncStats;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroupHeading(
          title: s.isRtl ? 'هشدارها' : 'Alerts',
          isPersian: s.isRtl,
        ),
        SettingsGroupCard(
          children: [
            SettingsSwitchRow(
              icon: LucideIcons.bell,
              title: s.isRtl ? 'اعلان پیام‌ها' : 'Message notifications',
              subtitle: s.isRtl
                  ? 'نمایش اعلان برای پیام‌های جدید در گفتگوهای غیربی‌صدا.'
                  : 'Show alerts for new messages in unmuted chats.',
              value: c.notificationsEnabled,
              isPersian: s.isRtl,
              onChanged: c.setNotificationsEnabled,
            ),
            const SettingsDivider(indent: 58),
            SettingsSwitchRow(
              icon: LucideIcons.eyeOff,
              title: s.isRtl
                  ? 'مخفی کردن محتوا در صفحه قفل'
                  : 'Hide content on lock screen',
              subtitle: s.isRtl
                  ? 'هنگام قفل بودن، فقط «پیام جدید» بدون نام فرستنده و متن نمایش داده می‌شود.'
                  : 'When locked, show only "New message" without sender or preview.',
              value: c.appLockService.hideNotificationsWhenLocked,
              isPersian: s.isRtl,
              onChanged: (v) async {
                await c.appLockService.setHideNotificationsWhenLocked(v);
                await c.syncAndroidBackgroundNotifications();
              },
            ),
            const SettingsDivider(indent: 58),
            SettingsSwitchRow(
              icon: LucideIcons.volume2,
              title: s.isRtl ? 'افکت‌های صوتی' : 'Sound effects',
              subtitle: s.isRtl
                  ? 'پخش صدای ملایم هنگام دریافت یا ارسال پیام.'
                  : 'Play subtle chime cues for incoming and outgoing messages.',
              value: c.soundEnabled,
              isPersian: s.isRtl,
              onChanged: c.setSoundEnabled,
            ),
            const SettingsDivider(indent: 58),
            SettingsKeyValueRow(
              icon: LucideIcons.bellOff,
              label: s.isRtl ? 'گفتگوهای بی‌صدا' : 'Muted chats',
              value: BriskDigits.localize('$mutedCount', isPersian: s.isRtl),
              isPersian: s.isRtl,
            ),
          ],
        ),
        if (_isAndroid) ...[
          const SizedBox(height: 22),
          SettingsGroupHeading(
            title: s.isRtl ? 'اعلان در حالت بسته' : 'Closed-app notifications',
            isPersian: s.isRtl,
          ),
          SettingsGroupCard(
            children: [
              SettingsSwitchRow(
                icon: LucideIcons.radio,
                title: s.isRtl
                    ? 'نگهداری اتصال در پس‌زمینه'
                    : 'Keep connection in background',
                subtitle: s.isRtl
                    ? 'برای دریافت اعلان هنگام بسته بودن برنامه بدون سرویس پوش خارجی (Google/FCM)، یک سرویس کم‌مصرف با اعلان دائمی اجرا می‌شود. مصرف باتری کمی افزایش می‌یابد.'
                    : 'Runs a lightweight background connection with a persistent silent notification so messages arrive when Brisk is closed, without Google or external push servers. Uses a small amount of extra battery.',
                value: c.backgroundNotificationsEnabled,
                isPersian: s.isRtl,
                onChanged: (v) {
                  c.setBackgroundNotificationsEnabled(v);
                },
              ),
              if (c.backgroundNotificationsEnabled) ...[
                const SettingsDivider(indent: 58),
                SettingsKeyValueRow(
                  icon: LucideIcons.activity,
                  label: s.isRtl ? 'وضعیت سرویس' : 'Service status',
                  value: stats.active
                      ? (s.isRtl ? 'فعال (remoteMessaging)' : 'Active (remoteMessaging)')
                      : (s.isRtl ? 'آماده در حالت بسته' : 'Ready when closed'),
                  isPersian: s.isRtl,
                ),
                const SettingsDivider(indent: 58),
                SettingsKeyValueRow(
                  icon: LucideIcons.arrowDownUp,
                  label: s.isRtl ? 'مصرف داده پس‌زمینه' : 'Background data used',
                  value:
                      '${_formatBytes(stats.totalBytes, isRtl: s.isRtl)} · ${BriskDigits.localize('${stats.syncCycles}', isPersian: s.isRtl)} ${s.isRtl ? 'همگام‌سازی' : 'syncs'}',
                  isPersian: s.isRtl,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: BriskButton(
                      label: s.isRtl ? 'به‌روزرسانی آمار' : 'Refresh stats',
                      leadingIcon: LucideIcons.refreshCw,
                      variant: BriskButtonVariant.ghost,
                      compact: true,
                      isPersian: s.isRtl,
                      onPressed: c.refreshBackgroundSyncStats,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
        if (_isDesktop) ...[
          const SizedBox(height: 22),
          SettingsGroupHeading(
            title: _isMacOS
                ? (s.isRtl ? 'نوار منو و اجرا در پس‌زمینه' : 'Menu bar & background')
                : (s.isRtl ? 'سینی سیستم و اجرا در پس‌زمینه' : 'System tray & background'),
            isPersian: s.isRtl,
          ),
          SettingsGroupCard(
            children: [
              SettingsSwitchRow(
                icon: LucideIcons.panelTopClose,
                title: _isMacOS
                    ? (s.isRtl ? 'بستن به نوار منو' : 'Close to menu bar')
                    : (s.isRtl ? 'بستن به سینی سیستم' : 'Close to system tray'),
                subtitle: _isMacOS
                    ? (s.isRtl
                        ? 'بستن پنجره، بی‌ریسک را در نوار منو فعال نگه می‌دارد تا اعلان‌ها برسند. برای خروج واقعی از Quit یا ⌘Q استفاده کنید.'
                        : 'Closing the window keeps Brisk running in the menu bar for notifications. Use Quit Brisk or ⌘Q to exit completely.')
                    : (s.isRtl
                        ? 'بستن پنجره، بی‌ریسک را در سینی سیستم فعال نگه می‌دارد تا اعلان‌ها برسند. برای خروج واقعی روی آیکون راست‌کلیک کرده و Quit را بزنید.'
                        : 'Closing the window keeps Brisk running in the system tray for notifications. Right-click the tray icon and choose Quit Brisk to exit.'),
                value: c.closeToTrayEnabled,
                isPersian: s.isRtl,
                onChanged: (v) {
                  c.setCloseToTrayEnabled(v);
                },
              ),
              const SettingsDivider(indent: 58),
              SettingsSwitchRow(
                icon: LucideIcons.power,
                title: s.isRtl ? 'اجرا هنگام ورود به سیستم' : 'Launch at login',
                subtitle: c.launchAtLoginStatus.requiresApproval
                    ? (s.isRtl
                        ? 'در تنظیمات سیستم (Login Items) نیاز به تأیید دارد.'
                        : 'Approval required in System Settings → Login Items.')
                    : (s.isRtl
                        ? 'بی‌ریسک به‌صورت خودکار پس از ورود به سیستم اجرا می‌شود.'
                        : 'Start Brisk automatically when you sign in to your computer.'),
                value: c.launchAtLoginEnabled,
                isPersian: s.isRtl,
                onChanged: (v) {
                  c.setLaunchAtLoginEnabled(v);
                },
              ),
            ],
          ),
        ],
        const SizedBox(height: 22),
        SettingsGroupHeading(
          title: s.isRtl ? 'صدای پیام' : 'Message sound',
          isPersian: s.isRtl,
          trailing: BriskButton(
            label: s.isRtl ? 'پخش نمونه' : 'Preview',
            leadingIcon: LucideIcons.play,
            variant: BriskButtonVariant.ghost,
            compact: true,
            isPersian: s.isRtl,
            onPressed: c.notifSound == BriskNotifSound.silent
                ? null
                : () => c.soundService.playNotification(c.notifSound),
          ),
        ),
        SettingsGroupCard(
          padding: const EdgeInsets.all(14),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final sound in BriskNotifSound.values)
                  SettingsChoiceChip(
                    label: sound.label,
                    selected: c.notifSound == sound,
                    isPersian: s.isRtl,
                    onTap: () {
                      c.setNotifSound(sound);
                      if (sound != BriskNotifSound.silent) {
                        c.soundService.playNotification(sound);
                      }
                    },
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 22),
        SettingsGroupHeading(
          title: s.isRtl ? 'زنگ تماس ورودی' : 'Call ringtone',
          isPersian: s.isRtl,
          trailing: BriskButton(
            label: s.isRtl ? 'پخش' : 'Preview',
            leadingIcon: LucideIcons.play,
            variant: BriskButtonVariant.ghost,
            compact: true,
            isPersian: s.isRtl,
            onPressed: () => c.soundService.startRingtone(c.callRingtone),
          ),
        ),
        SettingsGroupCard(
          padding: const EdgeInsets.all(14),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final tone in BriskRingtone.values)
                  SettingsChoiceChip(
                    label: tone.label,
                    selected: c.callRingtone == tone,
                    isPersian: s.isRtl,
                    onTap: () => c.setCallRingtone(tone),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => c.soundService.stopCallAudio(),
                icon: const Icon(LucideIcons.square, size: 13),
                label: Text(
                  s.isRtl ? 'توقف پیش‌نمایش' : 'Stop preview',
                  style: BriskType.caption(
                    isPersian: s.isRtl,
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

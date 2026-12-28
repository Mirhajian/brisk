import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../platform/sound_service.dart';
import '../../../state/app_controller.dart';
import '../../design/design_system.dart';
import '../settings_primitives.dart';

/// Notifications & Sounds section.
class NotificationsSettingsSection extends StatelessWidget {
  const NotificationsSettingsSection({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = c.strings;
    final colors = context.briskColors;
    final mutedCount = c.allRooms.where((r) => c.isMuted(r.id)).length;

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

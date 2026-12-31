import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../services/chat_notification_rules.dart';
import '../design/design_system.dart';

/// Formats a positive remaining mute [Duration] in English or Persian (with
/// Persian digits in FA).
String formatRemainingMuteTime(
  Duration remaining, {
  required bool isPersian,
}) {
  final totalMinutes = remaining.inMinutes;
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;

  if (totalMinutes < 1) {
    return isPersian ? 'کمتر از ۱ دقیقه باقی‌مانده' : 'Less than 1m remaining';
  }

  if (hours > 0 && minutes > 0) {
    return isPersian
        ? BriskDigits.localize(
            '$hours ساعت و $minutes دقیقه باقی‌مانده',
            isPersian: true,
          )
        : '${hours}h ${minutes}m remaining';
  }

  if (hours > 0) {
    return isPersian
        ? BriskDigits.localize('$hours ساعت باقی‌مانده', isPersian: true)
        : '${hours}h remaining';
  }

  return isPersian
      ? BriskDigits.localize('$minutes دقیقه باقی‌مانده', isPersian: true)
      : '${minutes}m remaining';
}

/// Presents a solid elevated sheet allowing the user to configure per-chat
/// notification rules (All messages, Mentions only, Mute 1h / 8h / 24h /
/// Forever, or Unmute).
///
/// Returns the selected [ChatNotificationRule], or `null` if dismissed.
/// Zero `BackdropFilter`.
Future<ChatNotificationRule?> showChatNotificationOptionsSheet(
  BuildContext context, {
  required ChatNotificationRule currentRule,
  String? roomName,
  bool isPersian = false,
  DateTime? now,
}) {
  final refNow = now ?? DateTime.now();
  return showModalBottomSheet<ChatNotificationRule>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: context.briskColors.scrim,
    isScrollControlled: true,
    builder: (_) => ChatNotificationOptionsSheet(
      currentRule: currentRule,
      roomName: roomName,
      isPersian: isPersian,
      now: refNow,
    ),
  );
}

/// Solid elevated sheet body for per-chat notification rules.
///
/// Zero `BackdropFilter`, bilingual EN & FA + RTL with Persian digits.
class ChatNotificationOptionsSheet extends StatelessWidget {
  const ChatNotificationOptionsSheet({
    super.key,
    required this.currentRule,
    this.roomName,
    this.isPersian = false,
    this.now,
  });

  final ChatNotificationRule currentRule;
  final String? roomName;
  final bool isPersian;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = isPersian;
    final refNow = now ?? DateTime.now();

    final isMutedNow = currentRule.isCurrentlyMuted(refNow);
    final effectiveLevel = currentRule.effectiveLevel(refNow);
    final remaining = currentRule.remainingMuteDuration(refNow);

    final String? statusSubtitle;
    if (isMutedNow) {
      if (remaining != null) {
        final remText = formatRemainingMuteTime(remaining, isPersian: fa);
        statusSubtitle = fa ? 'بی‌صدا · $remText' : 'Muted · $remText';
      } else {
        statusSubtitle = fa ? 'بی‌صدا برای همیشه' : 'Muted forever';
      }
    } else if (effectiveLevel == ChatNotifyLevel.mentionsOnly) {
      statusSubtitle = fa ? 'فقط هنگام اشاره (منشن)' : 'Mentions only';
    } else {
      statusSubtitle = fa ? 'همه پیام‌ها' : 'All messages';
    }

    return Directionality(
      textDirection: fa ? TextDirection.rtl : TextDirection.ltr,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            BriskSpacing.sp12,
            0,
            BriskSpacing.sp12,
            BriskSpacing.sp12,
          ),
          child: Center(
            heightFactor: 1.0,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                decoration: BoxDecoration(
                  color: c.elevated,
                  borderRadius: BriskRadius.lg,
                  border: Border.all(color: c.borderSubtle),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: isMutedNow
                                  ? c.surface2
                                  : c.brandSubtle,
                              borderRadius: BriskRadius.sm,
                              border: Border.all(
                                color: isMutedNow
                                    ? c.borderStrong
                                    : c.borderSelected,
                              ),
                            ),
                            child: Icon(
                              isMutedNow
                                  ? LucideIcons.bellOff
                                  : LucideIcons.bell,
                              size: 17,
                              color: isMutedNow
                                  ? c.textSecondary
                                  : c.brandPrimary,
                            ),
                          ),
                          const SizedBox(width: BriskSpacing.sp12),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  roomName != null && roomName!.trim().isNotEmpty
                                      ? (fa
                                          ? 'اعلان‌های ${roomName!.trim()}'
                                          : 'Notifications · ${roomName!.trim()}')
                                      : (fa
                                          ? 'تنظیمات اعلان گفتگو'
                                          : 'Chat notifications'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: BriskType.sectionTitle(
                                    isPersian: fa,
                                    color: c.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  statusSubtitle,
                                  key: const ValueKey<String>(
                                    'notif-current-status',
                                  ),
                                  style: BriskType.caption(
                                    isPersian: fa,
                                    color: isMutedNow
                                        ? c.statusWarning
                                        : c.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: fa ? 'بستن' : 'Close',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: Icon(
                              LucideIcons.x,
                              size: 18,
                              color: c.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: BriskSpacing.sp12),
                      Divider(color: c.borderSubtle),
                      const SizedBox(height: BriskSpacing.sp8),
                      if (isMutedNow) ...[
                        _NotifOptionTile(
                          key: const ValueKey<String>('notif-option-unmute'),
                          icon: LucideIcons.bellRing,
                          label: fa ? 'لغو بی‌صدا (باصدا)' : 'Unmute',
                          subtitle: fa
                              ? 'دریافت دوباره همه اعلان‌های این گفتگو'
                              : 'Resume all notifications for this chat',
                          selected: false,
                          accentIcon: true,
                          isPersian: fa,
                          onTap: () => Navigator.of(context)
                              .pop(ChatNotificationRule.all),
                        ),
                        const SizedBox(height: BriskSpacing.sp4),
                      ],
                      _NotifOptionTile(
                        key: const ValueKey<String>('notif-option-all'),
                        icon: LucideIcons.bell,
                        label: fa ? 'همه پیام‌ها' : 'All messages',
                        selected: effectiveLevel == ChatNotifyLevel.all,
                        isPersian: fa,
                        onTap: () => Navigator.of(context)
                            .pop(ChatNotificationRule.all),
                      ),
                      const SizedBox(height: BriskSpacing.sp4),
                      _NotifOptionTile(
                        key: const ValueKey<String>('notif-option-mentions'),
                        icon: LucideIcons.atSign,
                        label: fa ? 'فقط اشاره‌ها (منشن)' : 'Mentions only',
                        selected:
                            effectiveLevel == ChatNotifyLevel.mentionsOnly,
                        isPersian: fa,
                        onTap: () => Navigator.of(context)
                            .pop(ChatNotificationRule.mentionsOnly),
                      ),
                      const SizedBox(height: BriskSpacing.sp8),
                      Divider(color: c.borderSubtle),
                      const SizedBox(height: BriskSpacing.sp8),
                      _NotifOptionTile(
                        key: const ValueKey<String>('notif-option-mute-1h'),
                        icon: LucideIcons.clock,
                        label: BriskDigits.localize(
                          fa ? 'بی‌صدا برای 1 ساعت' : 'Mute for 1 hour',
                          isPersian: fa,
                        ),
                        selected: false,
                        isPersian: fa,
                        onTap: () => Navigator.of(context).pop(
                          ChatNotificationRule.mute1Hour(now: refNow),
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp4),
                      _NotifOptionTile(
                        key: const ValueKey<String>('notif-option-mute-8h'),
                        icon: LucideIcons.clock,
                        label: BriskDigits.localize(
                          fa ? 'بی‌صدا برای 8 ساعت' : 'Mute for 8 hours',
                          isPersian: fa,
                        ),
                        selected: false,
                        isPersian: fa,
                        onTap: () => Navigator.of(context).pop(
                          ChatNotificationRule.mute8Hours(now: refNow),
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp4),
                      _NotifOptionTile(
                        key: const ValueKey<String>('notif-option-mute-24h'),
                        icon: LucideIcons.clock,
                        label: BriskDigits.localize(
                          fa ? 'بی‌صدا برای 24 ساعت' : 'Mute for 24 hours',
                          isPersian: fa,
                        ),
                        selected: false,
                        isPersian: fa,
                        onTap: () => Navigator.of(context).pop(
                          ChatNotificationRule.mute24Hours(now: refNow),
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp4),
                      _NotifOptionTile(
                        key: const ValueKey<String>(
                          'notif-option-mute-forever',
                        ),
                        icon: LucideIcons.bellOff,
                        label: fa ? 'بی‌صدا برای همیشه' : 'Mute forever',
                        selected: currentRule.isMutedForever,
                        isPersian: fa,
                        onTap: () => Navigator.of(context)
                            .pop(ChatNotificationRule.muteForever),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NotifOptionTile extends StatelessWidget {
  const _NotifOptionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.isPersian,
    required this.onTap,
    this.subtitle,
    this.accentIcon = false,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final bool selected;
  final bool accentIcon;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Material(
      color: selected ? c.surfaceSelected : Colors.transparent,
      borderRadius: BriskRadius.sm,
      child: InkWell(
        borderRadius: BriskRadius.sm,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(
            horizontal: BriskSpacing.sp12,
            vertical: BriskSpacing.sp8,
          ),
          decoration: selected
              ? BoxDecoration(
                  borderRadius: BriskRadius.sm,
                  border: Border.all(color: c.borderSelected),
                )
              : null,
          child: Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: (selected || accentIcon)
                    ? c.brandPrimary
                    : c.textSecondary,
              ),
              const SizedBox(width: BriskSpacing.sp12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: BriskType.bodyCompact(
                        isPersian: isPersian,
                        color: c.textPrimary,
                        weight: selected ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: BriskType.caption(
                          isPersian: isPersian,
                          color: c.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (selected) ...[
                const SizedBox(width: BriskSpacing.sp8),
                Icon(
                  LucideIcons.check,
                  size: 16,
                  color: c.brandPrimary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

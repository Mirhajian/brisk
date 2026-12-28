import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/localization.dart';
import '../../core/text_direction.dart';
import '../../services/models.dart';
import '../design/design_system.dart';

/// Centered invitation card displayed in the timeline workspace for pending
/// 1:1 direct-chat requests and group invitations (`DESIGN.md` Phase 2C).
///
/// Matches the approved encryption badge contract: encrypted chats do not show
/// a green lock badge; ONLY non-encrypted invites display a clear warning chip.
class InviteCardPanel extends StatelessWidget {
  const InviteCardPanel({
    super.key,
    required this.room,
    required this.strings,
    this.avatarBytes,
    required this.onAccept,
    required this.onDecline,
    this.busy = false,
  });

  final RoomSummary room;
  final AppStrings strings;
  final Uint8List? avatarBytes;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final s = strings;
    final isRtl = s.isRtl;
    final isDirect = room.isDirect;
    final avatarColor = room.isAdminRoom
        ? c.statusWarning
        : BriskAvatarHelper.toneFor(room.id, c);

    final badgeLabel = isDirect
        ? (isRtl ? 'درخواست گفتگوی شخصی' : 'Personal Chat Request')
        : (isRtl ? 'دعوت به گروه' : 'Group Invitation');
    final unencryptedLabel =
        isRtl ? 'رمزگذاری نشده' : 'Not encrypted';
    final subtitleText = isDirect
        ? (isRtl
            ? 'می‌خواهد گفتگوی خصوصی با شما را آغاز کند.'
            : 'wants to start a private conversation with you.')
        : (isRtl
            ? 'شما برای پیوستن به این گروه دعوت شده‌اید.'
            : "You've been invited to join this group.");
    final declineLabel = isRtl ? 'رد کردن' : 'Decline';
    final acceptLabel = isDirect
        ? (isRtl ? 'پذیرش گفتگو' : 'Accept Chat')
        : (isRtl ? 'پیوستن به گروه' : 'Join Group');

    final alias = room.canonicalAlias?.trim();
    final topic = room.topic?.trim();
    final showMemberCount = !isDirect && room.memberCount > 0;
    final hasMeta = showMemberCount || (alias != null && alias.isNotEmpty);
    final localizedCount =
        BriskDigits.localize('${room.memberCount}', isPersian: isRtl);
    final memberLabel = isRtl
        ? '$localizedCount عضو'
        : '${room.memberCount} ${room.memberCount == 1 ? 'member' : 'members'}';

    final displayNameDir =
        BidiDetector.detect(room.displayName, fallback: s.direction);
    final topicDir = topic != null && topic.isNotEmpty
        ? BidiDetector.detect(topic, fallback: s.direction)
        : s.direction;

    return Directionality(
      textDirection: s.direction,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 388),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(26, 28, 26, 24),
              decoration: BoxDecoration(
                color: c.surface1,
                borderRadius: BriskRadius.lg,
                border: Border.all(color: c.borderSubtle),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BriskAvatar(
                    key: ValueKey('invite-avatar-${room.id}'),
                    initials: BriskAvatarHelper.initialsFor(room.displayName),
                    color: avatarColor,
                    size: 72,
                    fontSize: 24,
                    imageBytes: avatarBytes,
                    child: room.isAdminRoom
                        ? const Icon(
                            LucideIcons.terminal,
                            color: Colors.white,
                            size: 30,
                          )
                        : null,
                  ),
                  const SizedBox(height: BriskSpacing.sp16),

                  // Type + unencrypted warning badge (never claims unknown state is encrypted)
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _InviteBadgeChip(
                        icon: isDirect ? LucideIcons.user : LucideIcons.users,
                        label: badgeLabel,
                        bg: c.surface2,
                        border: c.borderSubtle,
                        fg: c.textSecondary,
                        isRtl: isRtl,
                      ),
                      if (!room.isEncrypted)
                        _InviteBadgeChip(
                          icon: LucideIcons.shieldOff,
                          label: unencryptedLabel,
                          bg: c.statusWarningSubtle,
                          border: c.statusWarningBorder,
                          fg: c.statusWarning,
                          isRtl: isRtl,
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  Directionality(
                    textDirection: displayNameDir,
                    child: Text(
                      room.displayName,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.pageTitle(
                        isPersian: displayNameDir == TextDirection.rtl,
                        color: c.textPrimary,
                      ),
                    ),
                  ),

                  if (hasMeta) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (alias != null && alias.isNotEmpty)
                          Directionality(
                            textDirection: TextDirection.ltr,
                            child: Text(
                              alias,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BriskType.mono(
                                fontSize: 12,
                                color: c.textMuted,
                              ),
                            ),
                          ),
                        if (alias != null &&
                            alias.isNotEmpty &&
                            showMemberCount)
                          Text(
                            '·',
                            style: BriskType.caption(color: c.textMuted),
                          ),
                        if (showMemberCount)
                          Text(
                            memberLabel,
                            style: BriskType.caption(
                              isPersian: isRtl,
                              color: c.textMuted,
                              tabular: true,
                            ),
                          ),
                      ],
                    ),
                  ],

                  const SizedBox(height: 8),

                  Text(
                    subtitleText,
                    textAlign: TextAlign.center,
                    style: BriskType.bodyCompact(
                      isPersian: isRtl,
                      color: c.textSecondary,
                    ),
                  ),

                  if (topic != null && topic.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: c.surface2,
                        borderRadius: BriskRadius.md,
                        border: Border.all(color: c.borderSubtle),
                      ),
                      child: Directionality(
                        textDirection: topicDir,
                        child: Text(
                          topic,
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.caption(
                            isPersian: topicDir == TextDirection.rtl,
                            color: c.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 22),

                  Row(
                    children: [
                      Expanded(
                        child: BriskButton(
                          label: declineLabel,
                          variant: BriskButtonVariant.secondary,
                          expand: true,
                          isPersian: isRtl,
                          onPressed: busy ? null : onDecline,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: BriskButton(
                          label: acceptLabel,
                          variant: BriskButtonVariant.primary,
                          expand: true,
                          isPersian: isRtl,
                          onPressed: busy ? null : onAccept,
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
}

class _InviteBadgeChip extends StatelessWidget {
  const _InviteBadgeChip({
    required this.icon,
    required this.label,
    required this.bg,
    required this.border,
    required this.fg,
    required this.isRtl,
  });

  final IconData icon;
  final String label;
  final Color bg;
  final Color border;
  final Color fg;
  final bool isRtl;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BriskRadius.full,
        border: Border.all(color: border, width: 1.0),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: fg),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BriskType.micro(
                isPersian: isRtl,
                color: fg,
                weight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

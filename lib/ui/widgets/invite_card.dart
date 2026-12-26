import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/localization.dart';
import '../../core/text_direction.dart';
import '../../core/theme.dart';
import '../../services/models.dart';
import 'brisk_icons.dart';
import 'motion.dart';

/// Centered, welcoming invitation card displayed in the timeline workspace for
/// pending 1:1 direct-chat requests and group invitations.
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

  static const Color _encryptionGreen = Color(0xFF2EA67D);

  Color _avatarColorForRoom(String id) {
    const colors = [
      Color(0xFF4F8FF7),
      Color(0xFF39A87B),
      Color(0xFFE08B3E),
      Color(0xFFD9647A),
      Color(0xFF816EE8),
      Color(0xFF3FA6B8),
      Color(0xFF2EA66B),
      Color(0xFFE06D53),
      Color(0xFF5B86E5),
      Color(0xFFC471ED),
    ];
    final hash = id.codeUnits.fold<int>(0, (acc, c) => (acc * 37 + c) & 0x7fffffff);
    return colors[hash % colors.length];
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = strings;
    final isRtl = s.isRtl;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isDirect = room.isDirect;
    final avatarColor = room.isAdminRoom
        ? const Color(0xFFE88D38)
        : _avatarColorForRoom(room.id);

    final cardBg = isDark
        ? Color.alphaBlend(Colors.white.withValues(alpha: 0.025), p.surfaceElevated)
        : Colors.white;
    final cardBorder = isDark
        ? Colors.white.withValues(alpha: 0.085)
        : Colors.black.withValues(alpha: 0.075);

    final badgeLabel = isDirect
        ? (isRtl ? 'درخواست گفتگوی شخصی' : 'Personal Chat Request')
        : (isRtl ? 'دعوت به گروه' : 'Group Invitation');
    final encryptionLabel = isRtl ? 'رمزنگاری سرتاسری' : 'End-to-end encrypted';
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
    final memberLabel = isRtl
        ? '${room.memberCount} عضو'
        : '${room.memberCount} ${room.memberCount == 1 ? 'member' : 'members'}';

    final displayNameDir = BidiDetector.detect(room.displayName, fallback: s.direction);
    final topicDir = topic != null && topic.isNotEmpty
        ? BidiDetector.detect(topic, fallback: s.direction)
        : s.direction;

    return Directionality(
      textDirection: s.direction,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: TweenAnimationBuilder<double>(
            key: ValueKey('invite-${room.id}'),
            tween: Tween<double>(begin: 0.0, end: 1.0),
            duration: BriskDurations.spring,
            curve: BriskCurves.easeOut,
            builder: (context, t, child) => Transform.translate(
              offset: Offset(0, 14 * (1.0 - t)),
              child: Transform.scale(
                scale: 0.96 + 0.04 * t,
                child: Opacity(
                  opacity: t.clamp(0.0, 1.0),
                  child: child,
                ),
              ),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(26, 28, 26, 24),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: cardBorder),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.08),
                      blurRadius: 32,
                      spreadRadius: -4,
                      offset: const Offset(0, 14),
                    ),
                    if (!isDark)
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.03),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Avatar with soft ambient halo ring
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: avatarColor.withValues(alpha: isDark ? 0.14 : 0.10),
                        border: Border.all(
                          color: avatarColor.withValues(alpha: isDark ? 0.24 : 0.18),
                          width: 1,
                        ),
                      ),
                      child: BriskAvatar(
                        key: ValueKey('invite-avatar-${room.id}'),
                        initials: room.initials,
                        color: avatarColor,
                        size: 76,
                        fontSize: 25,
                        imageBytes: avatarBytes,
                        borderColor: Colors.white.withValues(alpha: isDark ? 0.16 : 0.35),
                        child: room.isAdminRoom
                            ? const Icon(Icons.terminal_rounded, color: Colors.white, size: 32)
                            : null,
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Type + encryption badges
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _InviteBadgeChip(
                          icon: isDirect
                              ? Icons.person_outline_rounded
                              : Icons.groups_outlined,
                          label: badgeLabel,
                          color: p.accent,
                          isDark: isDark,
                        ),
                        if (room.isEncrypted)
                          _InviteBadgeChip(
                            icon: Icons.verified_user_outlined,
                            label: encryptionLabel,
                            color: _encryptionGreen,
                            isDark: isDark,
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Room / sender display name
                    Directionality(
                      textDirection: displayNameDir,
                      child: Text(
                        room.displayName,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                          letterSpacing: -0.2,
                          color: isDark ? const Color(0xFFF3F6FA) : const Color(0xFF141A21),
                        ),
                      ),
                    ),

                    // Optional alias / member count row
                    if (hasMeta) ...[
                      const SizedBox(height: 5),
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
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: p.mutedText,
                                ),
                              ),
                            ),
                          if (alias != null && alias.isNotEmpty && showMemberCount)
                            Text(
                              '•',
                              style: TextStyle(
                                fontSize: 11,
                                color: p.mutedText.withValues(alpha: 0.65),
                              ),
                            ),
                          if (showMemberCount)
                            Text(
                              memberLabel,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: p.mutedText,
                              ),
                            ),
                        ],
                      ),
                    ],

                    const SizedBox(height: 8),

                    // Friendly 1-line invitation subtitle
                    Text(
                      subtitleText,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.4,
                        color: isDark
                            ? const Color(0xFFB5C4D4)
                            : const Color(0xFF52606D),
                      ),
                    ),

                    // Optional topic callout
                    if (topic != null && topic.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.04)
                              : Colors.black.withValues(alpha: 0.03),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.06)
                                : Colors.black.withValues(alpha: 0.05),
                          ),
                        ),
                        child: Directionality(
                          textDirection: topicDir,
                          child: Text(
                            topic,
                            textAlign: TextAlign.center,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.2,
                              height: 1.4,
                              color: p.mutedText,
                            ),
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 22),

                    // Side-by-side Decline / Accept pill buttons
                    Row(
                      children: [
                        Expanded(
                          flex: 10,
                          child: _InviteActionButton(
                            label: declineLabel,
                            onTap: busy ? null : onDecline,
                            isPrimary: false,
                            accent: p.accent,
                            isDark: isDark,
                            mutedText: p.mutedText,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 12,
                          child: _InviteActionButton(
                            label: acceptLabel,
                            onTap: busy ? null : onAccept,
                            isPrimary: true,
                            busy: busy,
                            accent: p.accent,
                            isDark: isDark,
                            mutedText: p.mutedText,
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
      ),
    );
  }
}

class _InviteBadgeChip extends StatelessWidget {
  const _InviteBadgeChip({
    required this.icon,
    required this.label,
    required this.color,
    required this.isDark,
  });

  final IconData icon;
  final String label;
  final Color color;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final bg = color.withValues(alpha: isDark ? 0.14 : 0.10);
    final border = color.withValues(alpha: isDark ? 0.28 : 0.22);
    final fg = isDark ? Color.lerp(color, Colors.white, 0.28)! : Color.lerp(color, Colors.black, 0.18)!;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border, width: 0.75),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: fg),
          const SizedBox(width: 4.5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                height: 1.1,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InviteActionButton extends StatefulWidget {
  const _InviteActionButton({
    required this.label,
    required this.onTap,
    required this.isPrimary,
    required this.accent,
    required this.isDark,
    required this.mutedText,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool isPrimary;
  final bool busy;
  final Color accent;
  final bool isDark;
  final Color mutedText;

  @override
  State<_InviteActionButton> createState() => _InviteActionButtonState();
}

class _InviteActionButtonState extends State<_InviteActionButton> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final disabled = widget.onTap == null;
    final primaryBg = _hovering && !disabled
        ? Color.lerp(widget.accent, Colors.white, 0.10)!
        : widget.accent;
    final secondaryBg = _hovering && !disabled
        ? (widget.isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.05))
        : (widget.isDark
            ? Colors.white.withValues(alpha: 0.03)
            : Colors.black.withValues(alpha: 0.015));
    final secondaryBorder = widget.isDark
        ? Colors.white.withValues(alpha: _hovering && !disabled ? 0.22 : 0.14)
        : Colors.black.withValues(alpha: _hovering && !disabled ? 0.20 : 0.12);
    final secondaryFg = widget.isDark
        ? const Color(0xFFD5E1EC)
        : const Color(0xFF33404D);

    final bgColor = widget.isPrimary ? primaryBg : secondaryBg;
    final fgColor = widget.isPrimary ? Colors.white : secondaryFg;

    return MouseRegion(
      cursor: disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: PressScale(
        enabled: !disabled,
        pressedScale: 0.96,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: BriskDurations.fast,
          curve: BriskCurves.easeOut,
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: disabled && !widget.busy
                ? bgColor.withValues(alpha: bgColor.a * 0.65)
                : bgColor,
            borderRadius: BorderRadius.circular(999),
            border: widget.isPrimary
                ? null
                : Border.all(color: secondaryBorder, width: 1),
            boxShadow: widget.isPrimary && !disabled
                ? [
                    BoxShadow(
                      color: widget.accent.withValues(alpha: widget.isDark ? 0.34 : 0.28),
                      blurRadius: _hovering ? 16 : 12,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: AnimatedOpacity(
            duration: BriskDurations.fast,
            opacity: disabled && !widget.busy ? 0.62 : 1.0,
            child: widget.busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  )
                : Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.1,
                      color: fgColor,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

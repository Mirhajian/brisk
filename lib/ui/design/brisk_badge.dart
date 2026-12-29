import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../services/models.dart';
import '../widgets/brisk_icons.dart';
import 'brisk_formatters.dart';
import 'brisk_tokens.dart';

/// Calm unread count pill (`DESIGN.md` Section 6).
///
/// Active threads use solid `brandPrimary` + `brandOnPrimary`; muted threads
/// stay neutral (`surface2` + `textMuted`) so they never create false urgency.
/// Caps display cleanly at `999+` with tabular figures and localizes digits in
/// Persian when [isPersian] is true.
class BriskBadge extends StatelessWidget {
  const BriskBadge({
    super.key,
    required this.count,
    this.muted = false,
    this.isPersian = false,
    this.semanticsLabel,
  });

  final int count;
  final bool muted;
  final bool isPersian;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final c = context.briskColors;
    final raw = count > 999 ? '999+' : '$count';
    final label = BriskDigits.localize(raw, isPersian: isPersian);
    final bg = muted ? c.surface2 : c.brandPrimary;
    final fg = muted ? c.textMuted : c.brandOnPrimary;

    return Semantics(
      label: semanticsLabel ?? (muted ? '$label muted unread' : '$label unread'),
      excludeSemantics: true,
      child: Align(
        alignment: Alignment.center,
        widthFactor: 1.0,
        heightFactor: 1.0,
        child: Container(
          constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BriskRadius.full,
          ),
          child: Center(
            widthFactor: 1.0,
            heightFactor: 1.0,
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              textAlign: TextAlign.center,
              style: BriskType.micro(
                isPersian: isPersian,
                color: fg,
                weight: FontWeight.w600,
                tabular: true,
              ).copyWith(height: 1.0),
            ),
          ),
        ),
      ),
    );
  }
}

/// Unencrypted / unverified room security indicator (`DESIGN.md` Section 6).
///
/// Encrypted rooms are the calm default and render `SizedBox.shrink()` (zero
/// lock noise). Only `notEncrypted` and `unknown` states surface a clear amber
/// caution signal so users notice actual privacy gaps immediately.
class BriskUnencryptedWarning extends StatelessWidget {
  const BriskUnencryptedWarning({
    super.key,
    required this.state,
    this.compact = true,
    this.isPersian = false,
    this.size = 13.5,
  });

  final RoomEncryptionState state;
  final bool compact;
  final bool isPersian;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (state == RoomEncryptionState.encrypted) {
      return const SizedBox.shrink();
    }
    final c = context.briskColors;
    final isNotEncrypted = state == RoomEncryptionState.notEncrypted;
    final icon =
        isNotEncrypted ? LucideIcons.shieldOff : LucideIcons.shieldAlert;
    final label = isNotEncrypted
        ? (isPersian ? 'رمزنگاری نشده' : 'Not encrypted')
        : (isPersian ? 'وضعیت رمزنگاری نامشخص' : 'Encryption unverified');

    if (compact) {
      return Tooltip(
        message: label,
        child: Semantics(
          label: label,
          excludeSemantics: true,
          child: Icon(icon, size: size, color: c.statusWarning),
        ),
      );
    }

    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
        decoration: BoxDecoration(
          color: c.statusWarningSubtle,
          borderRadius: BriskRadius.full,
          border: Border.all(color: c.statusWarningBorder, width: 1.0),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: size, color: c.statusWarning),
            const SizedBox(width: BriskSpacing.sp4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BriskType.micro(
                  isPersian: isPersian,
                  color: c.statusWarning,
                  weight: FontWeight.w600,
                  tabular: false,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Crisp pin indicator kept visible even alongside unread counts (`BUG-012`).
class BriskPinIndicator extends StatelessWidget {
  const BriskPinIndicator({
    super.key,
    this.size = 13,
    this.color,
    this.semanticsLabel,
  });

  final double size;
  final Color? color;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final glyph = BriskPinGlyph(
      size: size,
      color: color ?? c.textMuted,
    );
    if (semanticsLabel == null) return ExcludeSemantics(child: glyph);
    return Semantics(
      label: semanticsLabel,
      excludeSemantics: true,
      child: glyph,
    );
  }
}

/// Encryption indicator (inline icon or subtle verified pill for security views).
class BriskE2eeIndicator extends StatelessWidget {
  const BriskE2eeIndicator({
    super.key,
    this.verified = false,
    this.label,
    this.size = 13,
    this.semanticsLabel,
  });

  final bool verified;
  final String? label;
  final double size;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    if (label != null && label!.isNotEmpty) {
      return Semantics(
        label: semanticsLabel ?? label,
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: verified ? c.glacierSubtle : c.surface2,
            borderRadius: BriskRadius.full,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              BriskLockGlyph(
                size: size,
                color: verified ? c.glacierAccent : c.textMuted,
              ),
              const SizedBox(width: BriskSpacing.sp4),
              Text(
                label!,
                style: BriskType.micro(
                  color: verified ? c.glacierAccent : c.textMuted,
                  weight: FontWeight.w600,
                  tabular: false,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final glyph = BriskLockGlyph(
      size: size,
      color: verified ? c.glacierAccent : c.textMuted,
    );
    if (semanticsLabel == null) return ExcludeSemantics(child: glyph);
    return Semantics(
      label: semanticsLabel,
      excludeSemantics: true,
      child: glyph,
    );
  }
}

/// Trailing badge cluster for Chat List rows keeping pin glyph and unread pill
/// cleanly separated (`4px` gap) so pinned + muted + unread never collide at
/// `300px` width or `1.3x` text scale.
class BriskChatRowTrailingBadges extends StatelessWidget {
  const BriskChatRowTrailingBadges({
    super.key,
    this.isPinned = false,
    this.unreadCount = 0,
    this.isMuted = false,
    this.isPersian = false,
    this.pinLabel,
    this.unreadLabel,
  });

  final bool isPinned;
  final int unreadCount;
  final bool isMuted;
  final bool isPersian;
  final String? pinLabel;
  final String? unreadLabel;

  @override
  Widget build(BuildContext context) {
    final hasUnread = unreadCount > 0;
    if (!isPinned && !hasUnread) return const SizedBox.shrink();

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isPinned) BriskPinIndicator(semanticsLabel: pinLabel),
        if (isPinned && hasUnread) const SizedBox(width: BriskSpacing.sp4),
        if (hasUnread)
          BriskBadge(
            count: unreadCount,
            muted: isMuted,
            isPersian: isPersian,
            semanticsLabel: unreadLabel,
          ),
      ],
    );
  }
}

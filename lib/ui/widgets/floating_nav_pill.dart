import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../services/models.dart';
import '../design/design_system.dart';
import 'motion.dart';

/// Solid elevated bottom navigation pill centered over the lower edge of the
/// sidebar column (`DESIGN.md` Phase 2C — zero blur, zero glow).
class FloatingSidebarNavPill extends StatelessWidget {
  const FloatingSidebarNavPill({
    super.key,
    required this.activeSection,
    required this.onSelect,
    this.animate = true,
    this.accountInitials = 'ME',
    this.accountColor,
    this.accountAvatarBytes,
    this.accountAvatarKey,
    this.accountAvatarLoader,
    this.accountTooltip = 'Account & Settings',
    this.onAccountSecondaryTap,
  });

  final AppSidebarSection activeSection;
  final ValueChanged<AppSidebarSection> onSelect;
  final bool animate;
  final String accountInitials;
  final Color? accountColor;
  final Uint8List? accountAvatarBytes;
  final String? accountAvatarKey;
  final Future<Uint8List?> Function()? accountAvatarLoader;
  final String accountTooltip;
  final void Function(Offset globalPosition)? onAccountSecondaryTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      decoration: BoxDecoration(
        color: c.elevated,
        borderRadius: BriskRadius.full,
        border: Border.all(color: c.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _NavPillBtn(
            icon: LucideIcons.phone,
            tooltip: 'Calls',
            active: activeSection == AppSidebarSection.calls,
            animate: animate,
            onTap: () => onSelect(AppSidebarSection.calls),
          ),
          const SizedBox(width: 4),
          _NavPillBtn(
            icon: LucideIcons.messageSquare,
            tooltip: 'Chats',
            active: activeSection == AppSidebarSection.chats,
            animate: animate,
            onTap: () => onSelect(AppSidebarSection.chats),
          ),
          const SizedBox(width: 4),
          _AccountNavPillBtn(
            initials: accountInitials,
            color: accountColor ?? BriskAvatarHelper.toneFor(accountInitials, c),
            avatarBytes: accountAvatarBytes,
            avatarKey: accountAvatarKey,
            avatarLoader: accountAvatarLoader,
            tooltip: accountTooltip,
            active: activeSection == AppSidebarSection.settings,
            animate: animate,
            onTap: () => onSelect(AppSidebarSection.settings),
            onSecondaryTap: onAccountSecondaryTap,
          ),
        ],
      ),
    );
  }
}

class _NavPillBtn extends StatelessWidget {
  const _NavPillBtn({
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.animate,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool active;
  final bool animate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final targetColor = active ? c.brandText : c.textSecondary;

    return Tooltip(
      message: tooltip,
      child: PressScale(
        enabled: animate,
        onTap: onTap,
        child: Container(
          width: 46,
          height: 36,
          decoration: BoxDecoration(
            color: active ? c.brandSubtle : Colors.transparent,
            borderRadius: BriskRadius.full,
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 19, color: targetColor),
        ),
      ),
    );
  }
}

class _AccountNavPillBtn extends StatelessWidget {
  const _AccountNavPillBtn({
    required this.initials,
    required this.color,
    required this.avatarBytes,
    required this.avatarKey,
    required this.avatarLoader,
    required this.tooltip,
    required this.active,
    required this.animate,
    required this.onTap,
    this.onSecondaryTap,
  });

  final String initials;
  final Color color;
  final Uint8List? avatarBytes;
  final String? avatarKey;
  final Future<Uint8List?> Function()? avatarLoader;
  final String tooltip;
  final bool active;
  final bool animate;
  final VoidCallback onTap;
  final void Function(Offset globalPosition)? onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final normalizedInitials = initials.trim().isEmpty ? 'ME' : initials.trim();

    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onSecondaryTapDown: onSecondaryTap == null
            ? null
            : (d) => onSecondaryTap!(d.globalPosition),
        child: PressScale(
          enabled: animate,
          onTap: onTap,
          child: SizedBox(
            width: 38,
            height: 36,
            child: Center(
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: active ? c.brandPrimary : c.borderStrong,
                    width: active ? 2.0 : 1.0,
                  ),
                ),
                alignment: Alignment.center,
                child: BriskAvatar(
                  key: avatarKey != null ? ValueKey<String>(avatarKey!) : null,
                  initials: normalizedInitials,
                  color: color,
                  size: 26,
                  fontSize: 10,
                  borderColor: Colors.transparent,
                  imageBytes: avatarBytes,
                  imageLoader: avatarLoader,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

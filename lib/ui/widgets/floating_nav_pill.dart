import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../services/models.dart';
import 'brisk_icons.dart';
import 'motion.dart';

/// Floating glass-styled bottom navigation pill centered over the lower edge
/// of the sidebar column.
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
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? Color.alphaBlend(Colors.white.withValues(alpha: 0.08), p.sidebarBg).withValues(alpha: 0.94)
        : Colors.white.withValues(alpha: 0.95);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.12)
              : Colors.black.withValues(alpha: 0.08),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.12),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _NavPillBtn(
            tooltip: 'Calls',
            active: activeSection == AppSidebarSection.calls,
            animate: animate,
            onTap: () => onSelect(AppSidebarSection.calls),
            glyphBuilder: (color) => BriskVoiceCallGlyph(
              size: 19,
              color: color,
              animate: animate,
            ),
          ),
          const SizedBox(width: 4),
          _NavPillBtn(
            icon: Icons.chat_bubble_outline_rounded,
            activeIcon: Icons.chat_bubble_rounded,
            tooltip: 'Chats',
            active: activeSection == AppSidebarSection.chats,
            animate: animate,
            onTap: () => onSelect(AppSidebarSection.chats),
          ),
          const SizedBox(width: 4),
          _AccountNavPillBtn(
            initials: accountInitials,
            color: accountColor ?? p.accent,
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
    this.icon,
    this.activeIcon,
    this.glyphBuilder,
    required this.tooltip,
    required this.active,
    required this.animate,
    required this.onTap,
  }) : assert(glyphBuilder != null || (icon != null && activeIcon != null));

  final IconData? icon;
  final IconData? activeIcon;
  final Widget Function(Color color)? glyphBuilder;
  final String tooltip;
  final bool active;
  final bool animate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final targetColor = active
        ? p.accent
        : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.78);
    final duration = animate ? BriskDurations.fast : Duration.zero;

    return Tooltip(
      message: tooltip,
      child: PressScale(
        enabled: animate,
        onTap: onTap,
        child: AnimatedContainer(
          duration: duration,
          curve: BriskCurves.easeOut,
          width: 46,
          height: 36,
          decoration: BoxDecoration(
            color: active ? p.accent.withValues(alpha: 0.22) : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
          ),
          alignment: Alignment.center,
          child: TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: targetColor),
            duration: duration,
            curve: BriskCurves.easeOut,
            builder: (context, animatedColor, _) {
              final resolved = animatedColor ?? targetColor;
              if (glyphBuilder != null) {
                return glyphBuilder!(resolved);
              }
              return Icon(
                active ? activeIcon : icon,
                size: 20,
                color: resolved,
              );
            },
          ),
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
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final normalizedInitials = initials.trim().isEmpty ? 'ME' : initials.trim();
    final ringColor = active
        ? p.accent
        : (isDark
            ? Colors.white.withValues(alpha: 0.20)
            : Colors.black.withValues(alpha: 0.14));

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
              child: AnimatedContainer(
                duration: animate ? BriskDurations.fast : Duration.zero,
                curve: BriskCurves.easeOut,
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: ringColor,
                    width: active ? 2.2 : 1.5,
                  ),
                  boxShadow: active
                      ? [
                          BoxShadow(
                            color: p.accent.withValues(alpha: 0.36),
                            blurRadius: 10,
                          ),
                        ]
                      : null,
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

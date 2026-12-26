import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'mobile_motion.dart';

/// Top-level destinations for the Brisk mobile navigation capsule.
enum MobileTab { chats, calls, settings }

/// Floating frosted-glass bottom tab bar with a spring-driven sliding pill
/// indicator, unread/missed count badges, and an account-switching long press
/// on the Settings tab.
class MobileGlassTabBar extends StatelessWidget {
  const MobileGlassTabBar({
    super.key,
    required this.activeTab,
    required this.onSelect,
    this.unreadChats = 0,
    this.missedCalls = 0,
    this.accountInitials,
    this.accountAvatarBytes,
    this.onAccountLongPress,
    this.isRtl = false,
    this.animationsEnabled = true,
  });

  final MobileTab activeTab;
  final ValueChanged<MobileTab> onSelect;
  final int unreadChats;
  final int missedCalls;
  final String? accountInitials;
  final Uint8List? accountAvatarBytes;
  final VoidCallback? onAccountLongPress;
  final bool isRtl;
  final bool animationsEnabled;

  static const double _kHeight = 64.0;
  static const double _kRadius = 32.0;
  static const double _kTrackPadding = 4.0;

  Alignment _pillAlignment() {
    final index = activeTab.index;
    final x = isRtl ? (1.0 - index) : (index - 1.0);
    return Alignment(x, 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final capsuleTint = isDark
        ? palette.surfaceElevated.withValues(alpha: 0.68)
        : Colors.white.withValues(alpha: 0.78);
    final capsuleBorder = isDark
        ? Colors.white.withValues(alpha: 0.18)
        : Colors.white.withValues(alpha: 0.88);
    final outerHairline = isDark
        ? Colors.black.withValues(alpha: 0.42)
        : Colors.black.withValues(alpha: 0.08);
    final pillFill = isDark
        ? palette.accent.withValues(alpha: 0.24)
        : palette.accent.withValues(alpha: 0.14);
    final pillBorder = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : palette.accent.withValues(alpha: 0.24);
    final inactiveIconColor = isDark
        ? Colors.white.withValues(alpha: 0.84)
        : const Color(0xFF333D47);

    final chatsLabel = isRtl ? 'گفتگوها' : 'Chats';
    final callsLabel = isRtl ? 'تماس‌ها' : 'Calls';
    final settingsLabel = isRtl ? 'تنظیمات' : 'Settings';

    // Static frosted glass backdrop isolated in its own RepaintBoundary so
    // tab-switch spring animations never re-rasterize the BackdropFilter.
    final staticBackdrop = RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_kRadius),
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: 14,
            sigmaY: 14,
            tileMode: TileMode.clamp,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1. Base frosted tint (kept separate from gradient so it actually paints).
              ColoredBox(color: capsuleTint),

              // 2. Subtle glass sheen gradient overlay.
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.white.withValues(alpha: isDark ? 0.14 : 0.50),
                      Colors.white.withValues(alpha: isDark ? 0.02 : 0.10),
                    ],
                  ),
                ),
              ),

              // 3. Subtle specular inner top-edge highlight.
              Positioned(
                top: 0,
                left: 24,
                right: 24,
                height: 1.0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Colors.white.withValues(alpha: 0.0),
                        Colors.white.withValues(alpha: isDark ? 0.34 : 0.95),
                        Colors.white.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),

              // 4. Crisp glass bevel border.
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(_kRadius),
                  border: Border.all(color: capsuleBorder, width: 0.9),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    // Interactive pill + tab buttons layered in a separate RepaintBoundary
    // above the static blurred backdrop.
    final interactiveOverlay = RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.all(_kTrackPadding),
        child: Stack(
          children: [
            // Sliding frosted selection pill (no dynamic BoxShadow inside animated child).
            AnimatedAlign(
              alignment: _pillAlignment(),
              duration:
                  animationsEnabled ? MobileDurations.normal : Duration.zero,
              curve: MobileCurves.springOut,
              child: FractionallySizedBox(
                widthFactor: 1 / 3,
                heightFactor: 1.0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: pillFill,
                    borderRadius: BorderRadius.circular(
                      _kRadius - _kTrackPadding,
                    ),
                    border: Border.all(
                      color: pillBorder,
                      width: 0.85,
                    ),
                  ),
                ),
              ),
            ),

            // Tab buttons.
            Row(
              children: [
                Expanded(
                  child: _TabItem(
                    label: chatsLabel,
                    selected: activeTab == MobileTab.chats,
                    accent: palette.accent,
                    muted: palette.mutedText,
                    isDark: isDark,
                    animationsEnabled: animationsEnabled,
                    icon: _BadgedTabIcon(
                      icon: activeTab == MobileTab.chats
                          ? Icons.chat_bubble_rounded
                          : Icons.chat_bubble_outline_rounded,
                      color: activeTab == MobileTab.chats
                          ? palette.accent
                          : inactiveIconColor,
                      count: unreadChats,
                      badgeColor: palette.accent,
                    ),
                    onTap: () {
                      MobileHaptics.selection();
                      onSelect(MobileTab.chats);
                    },
                  ),
                ),
                Expanded(
                  child: _TabItem(
                    label: callsLabel,
                    selected: activeTab == MobileTab.calls,
                    accent: palette.accent,
                    muted: palette.mutedText,
                    isDark: isDark,
                    animationsEnabled: animationsEnabled,
                    icon: _BadgedTabIcon(
                      icon: activeTab == MobileTab.calls
                          ? Icons.call_rounded
                          : Icons.call_outlined,
                      color: activeTab == MobileTab.calls
                          ? palette.accent
                          : inactiveIconColor,
                      count: missedCalls,
                      badgeColor: const Color(0xFFE55353),
                    ),
                    onTap: () {
                      MobileHaptics.selection();
                      onSelect(MobileTab.calls);
                    },
                  ),
                ),
                Expanded(
                  child: _TabItem(
                    label: settingsLabel,
                    selected: activeTab == MobileTab.settings,
                    accent: palette.accent,
                    muted: palette.mutedText,
                    isDark: isDark,
                    animationsEnabled: animationsEnabled,
                    icon: _SettingsAvatarIcon(
                      selected: activeTab == MobileTab.settings,
                      accent: palette.accent,
                      isDark: isDark,
                      avatarBytes: accountAvatarBytes,
                      initials: accountInitials,
                    ),
                    onTap: () {
                      MobileHaptics.selection();
                      onSelect(MobileTab.settings);
                    },
                    onLongPress: onAccountLongPress != null
                        ? () {
                            MobileHaptics.menuOpen();
                            onAccountLongPress!();
                          }
                        : null,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    return Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 8),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(_kRadius),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.46 : 0.16),
                    blurRadius: 30,
                    spreadRadius: -2,
                    offset: const Offset(0, 12),
                  ),
                  BoxShadow(
                    color: outerHairline,
                    blurRadius: 1.5,
                    spreadRadius: 0.5,
                  ),
                ],
              ),
              child: SizedBox(
                height: _kHeight,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    staticBackdrop,
                    interactiveOverlay,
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

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.label,
    required this.selected,
    required this.accent,
    required this.muted,
    required this.isDark,
    required this.animationsEnabled,
    required this.icon,
    required this.onTap,
    this.onLongPress,
  });

  final String label;
  final bool selected;
  final Color accent;
  final Color muted;
  final bool isDark;
  final bool animationsEnabled;
  final Widget icon;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final labelColor = selected
        ? accent
        : Color.lerp(
            muted,
            isDark ? Colors.white : const Color(0xFF212A33),
            isDark ? 0.48 : 0.38,
          )!;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Center(
          child: AnimatedScale(
            scale: selected ? 1.0 : 0.96,
            duration:
                animationsEnabled ? MobileDurations.fast : Duration.zero,
            curve: MobileCurves.springOut,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(height: 26, child: Center(child: icon)),
                const SizedBox(height: 2),
                AnimatedDefaultTextStyle(
                  duration:
                      animationsEnabled ? MobileDurations.fast : Duration.zero,
                  curve: MobileCurves.springOut,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.15,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: labelColor,
                    letterSpacing: -0.1,
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BadgedTabIcon extends StatelessWidget {
  const _BadgedTabIcon({
    required this.icon,
    required this.color,
    required this.count,
    required this.badgeColor,
  });

  final IconData icon;
  final Color color;
  final int count;
  final Color badgeColor;

  @override
  Widget build(BuildContext context) {
    final badgeText = count > 99 ? '99+' : '$count';

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(icon, size: 22, color: color),
        if (count > 0)
          PositionedDirectional(
            top: -5,
            end: -10,
            child: Container(
              constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
              padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
              decoration: BoxDecoration(
                color: badgeColor,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.45),
                  width: 0.8,
                ),
              ),
              alignment: Alignment.center,
              child: Text(
                badgeText,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _SettingsAvatarIcon extends StatefulWidget {
  const _SettingsAvatarIcon({
    required this.selected,
    required this.accent,
    required this.isDark,
    this.avatarBytes,
    this.initials,
  });

  final bool selected;
  final Color accent;
  final bool isDark;
  final Uint8List? avatarBytes;
  final String? initials;

  @override
  State<_SettingsAvatarIcon> createState() => _SettingsAvatarIconState();
}

class _SettingsAvatarIconState extends State<_SettingsAvatarIcon> {
  Uint8List? _cachedBytes;
  int _cachedDim = 0;
  ImageProvider? _cachedProvider;

  ImageProvider _resolveProvider(Uint8List bytes, int cacheDim) {
    if (!identical(bytes, _cachedBytes) ||
        cacheDim != _cachedDim ||
        _cachedProvider == null) {
      _cachedBytes = bytes;
      _cachedDim = cacheDim;
      _cachedProvider = ResizeImage(
        MemoryImage(bytes),
        width: cacheDim,
        height: cacheDim,
        allowUpscaling: false,
      );
    }
    return _cachedProvider!;
  }

  @override
  Widget build(BuildContext context) {
    final trimmedInitials = widget.initials?.trim() ?? '';
    final bytes = widget.avatarBytes;
    final hasBytes = bytes != null && bytes.isNotEmpty;
    final hasInitials = trimmedInitials.isNotEmpty;

    if (!hasBytes && !hasInitials) {
      return Icon(
        widget.selected ? Icons.settings_rounded : Icons.settings_outlined,
        size: 22,
        color: widget.selected
            ? widget.accent
            : (widget.isDark
                ? Colors.white.withValues(alpha: 0.84)
                : const Color(0xFF333D47)),
      );
    }

    final fallback = _InitialsCircle(
      initials: hasInitials ? trimmedInitials : '?',
      accent: widget.accent,
      selected: widget.selected,
      isDark: widget.isDark,
    );

    final cacheDim = (24 * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(48, 128);

    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: widget.selected
              ? widget.accent
              : Colors.white.withValues(alpha: widget.isDark ? 0.28 : 0.75),
          width: widget.selected ? 1.8 : 1.0,
        ),
      ),
      child: ClipOval(
        child: hasBytes
            ? Image(
                image: _resolveProvider(bytes, cacheDim),
                width: 24,
                height: 24,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => fallback,
              )
            : fallback,
      ),
    );
  }
}

class _InitialsCircle extends StatelessWidget {
  const _InitialsCircle({
    required this.initials,
    required this.accent,
    required this.selected,
    required this.isDark,
  });

  final String initials;
  final Color accent;
  final bool selected;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final display =
        initials.length > 2 ? initials.substring(0, 2).toUpperCase() : initials.toUpperCase();

    return ColoredBox(
      color: selected
          ? accent
          : accent.withValues(alpha: isDark ? 0.28 : 0.16),
      child: Center(
        child: Text(
          display,
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: selected
                ? Colors.white
                : (isDark ? Colors.white : accent),
            height: 1.0,
          ),
        ),
      ),
    );
  }
}

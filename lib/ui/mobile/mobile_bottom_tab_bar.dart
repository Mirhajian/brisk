import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../design/design_system.dart';
import 'mobile_motion.dart';

/// Top-level destinations for the Brisk compact/mobile bottom navigation bar.
enum MobileTab { chats, calls, settings }

/// Solid tonal docked bottom navigation bar (`DESIGN.md` Section 6).
///
/// Replaces the legacy frosted-glass pill with a flat `surface1` docked bar
/// (`56px + bottom safe area`, `1px` top `borderSubtle` hairline, zero blur,
/// zero shadow). Active items render a `52×28px` `rFull` `brandSubtle` pill
/// behind a filled `brandText` icon paired with a visible sentence-case label.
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
    this.onAccountSecondaryTap,
    this.settingsTooltip,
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
  final ValueChanged<Offset>? onAccountSecondaryTap;
  final String? settingsTooltip;
  final bool isRtl;
  final bool animationsEnabled;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final effectiveAnimate = animationsEnabled && !reducedMotion;

    final chatsLabel = isRtl ? 'گفتگوها' : 'Chats';
    final callsLabel = isRtl ? 'تماس‌ها' : 'Calls';
    final settingsLabel = isRtl ? 'تنظیمات' : 'Settings';

    return Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: RepaintBoundary(
        child: Container(
          decoration: BoxDecoration(
            color: c.surface1,
            border: Border(
              top: BorderSide(color: c.borderSubtle, width: 1.0),
            ),
          ),
          padding: EdgeInsets.only(bottom: bottomInset),
          child: SizedBox(
            height: BriskSpacing.bottomNavHeight,
            child: Row(
              children: [
                Expanded(
                  child: _DockedTabItem(
                    label: chatsLabel,
                    tooltip: chatsLabel,
                    selected: activeTab == MobileTab.chats,
                    isPersian: isRtl,
                    animate: effectiveAnimate,
                    icon: _BadgedTabIcon(
                      icon: LucideIcons.messageSquare,
                      color: activeTab == MobileTab.chats
                          ? c.brandText
                          : c.textSecondary,
                      count: unreadChats,
                      isPersian: isRtl,
                      badgeBg: c.brandPrimary,
                      badgeFg: c.brandOnPrimary,
                      cutoutColor: activeTab == MobileTab.chats
                          ? c.brandSubtle
                          : c.surface1,
                    ),
                    onTap: () {
                      MobileHaptics.selection();
                      onSelect(MobileTab.chats);
                    },
                  ),
                ),
                Expanded(
                  child: _DockedTabItem(
                    label: callsLabel,
                    tooltip: callsLabel,
                    selected: activeTab == MobileTab.calls,
                    isPersian: isRtl,
                    animate: effectiveAnimate,
                    icon: _BadgedTabIcon(
                      icon: LucideIcons.phone,
                      color: activeTab == MobileTab.calls
                          ? c.brandText
                          : c.textSecondary,
                      count: missedCalls,
                      isPersian: isRtl,
                      badgeBg: c.statusDanger,
                      badgeFg: c.brandOnPrimary,
                      cutoutColor: activeTab == MobileTab.calls
                          ? c.brandSubtle
                          : c.surface1,
                    ),
                    onTap: () {
                      MobileHaptics.selection();
                      onSelect(MobileTab.calls);
                    },
                  ),
                ),
                Expanded(
                  child: _DockedTabItem(
                    label: settingsLabel,
                    tooltip: settingsTooltip ?? settingsLabel,
                    selected: activeTab == MobileTab.settings,
                    isPersian: isRtl,
                    animate: effectiveAnimate,
                    icon: _SettingsTabIcon(
                      selected: activeTab == MobileTab.settings,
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
                    onSecondaryTap: onAccountSecondaryTap,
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

class _DockedTabItem extends StatefulWidget {
  const _DockedTabItem({
    required this.label,
    required this.tooltip,
    required this.selected,
    required this.isPersian,
    required this.animate,
    required this.icon,
    required this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
  });

  final String label;
  final String tooltip;
  final bool selected;
  final bool isPersian;
  final bool animate;
  final Widget icon;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<Offset>? onSecondaryTap;

  @override
  State<_DockedTabItem> createState() => _DockedTabItemState();
}

class _DockedTabItemState extends State<_DockedTabItem> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final labelColor = widget.selected
        ? c.brandText
        : (_hovered ? c.textPrimary : c.textSecondary);
    final pillColor = widget.selected
        ? c.brandSubtle
        : (_hovered ? c.surfaceHover : Colors.transparent);

    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        selected: widget.selected,
        label: widget.label,
        excludeSemantics: true,
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.click,
          onShowHoverHighlight: (v) => setState(() => _hovered = v),
          onShowFocusHighlight: (v) => setState(() => _focused = v),
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onTap();
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onSecondaryTapDown: widget.onSecondaryTap != null
                ? (d) => widget.onSecondaryTap!(d.globalPosition)
                : null,
            child: SizedBox(
              height: BriskSpacing.bottomNavHeight,
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                  AnimatedContainer(
                    duration: widget.animate
                        ? const Duration(milliseconds: 140)
                        : Duration.zero,
                    curve: Curves.easeOutCubic,
                    width: 52,
                    height: 28,
                    decoration: BoxDecoration(
                      color: pillColor,
                      borderRadius: BriskRadius.full,
                      border: _focused
                          ? Border.all(color: c.glacierAccent, width: 2.0)
                          : null,
                    ),
                    alignment: Alignment.center,
                    child: widget.icon,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.micro(
                      isPersian: widget.isPersian,
                      color: labelColor,
                      weight:
                          widget.selected ? FontWeight.w600 : FontWeight.w500,
                      tabular: false,
                    ).copyWith(height: 1.2),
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

class _BadgedTabIcon extends StatelessWidget {
  const _BadgedTabIcon({
    required this.icon,
    required this.color,
    required this.count,
    required this.isPersian,
    required this.badgeBg,
    required this.badgeFg,
    required this.cutoutColor,
  });

  final IconData icon;
  final Color color;
  final int count;
  final bool isPersian;
  final Color badgeBg;
  final Color badgeFg;
  final Color cutoutColor;

  @override
  Widget build(BuildContext context) {
    final badgeText = BriskDigits.localize(
      count > 999 ? '999+' : '$count',
      isPersian: isPersian,
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(icon, size: 20, color: color),
        if (count > 0)
          PositionedDirectional(
            top: -2,
            end: -12,
            child: Container(
              constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BriskRadius.full,
                border: Border.all(color: cutoutColor, width: 1.5),
              ),
              alignment: Alignment.center,
              child: Text(
                badgeText,
                maxLines: 1,
                softWrap: false,
                style: BriskType.micro(
                  isPersian: isPersian,
                  color: badgeFg,
                  weight: FontWeight.w600,
                  tabular: true,
                ).copyWith(fontSize: 10.5, height: 1.0),
              ),
            ),
          ),
      ],
    );
  }
}

class _SettingsTabIcon extends StatefulWidget {
  const _SettingsTabIcon({
    required this.selected,
    this.avatarBytes,
    this.initials,
  });

  final bool selected;
  final Uint8List? avatarBytes;
  final String? initials;

  @override
  State<_SettingsTabIcon> createState() => _SettingsTabIconState();
}

class _SettingsTabIconState extends State<_SettingsTabIcon> {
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
    final c = context.briskColors;
    final trimmedInitials = widget.initials?.trim() ?? '';
    final bytes = widget.avatarBytes;
    final hasBytes = bytes != null && bytes.isNotEmpty;
    final hasInitials = trimmedInitials.isNotEmpty;

    if (!hasBytes && !hasInitials) {
      return Icon(
        LucideIcons.settings,
        size: 20,
        color: widget.selected ? c.brandText : c.textSecondary,
      );
    }

    final display = trimmedInitials.length > 2
        ? trimmedInitials.substring(0, 2).toUpperCase()
        : trimmedInitials.toUpperCase();

    final fallback = ColoredBox(
      color: widget.selected ? c.brandPrimary : c.surface2,
      child: Center(
        child: Text(
          display.isEmpty ? '?' : display,
          style: BriskType.micro(
            color: widget.selected ? c.brandOnPrimary : c.textPrimary,
            weight: FontWeight.w600,
            tabular: false,
          ).copyWith(fontSize: 9.5, height: 1.0),
        ),
      ),
    );

    final cacheDim = (22 * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(44, 128);

    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: widget.selected ? c.brandText : c.borderStrong,
          width: widget.selected ? 1.8 : 1.0,
        ),
      ),
      child: ClipOval(
        child: hasBytes
            ? Image(
                image: _resolveProvider(bytes, cacheDim),
                width: 22,
                height: 22,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => fallback,
              )
            : fallback,
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../services/models.dart';
import '../../state/app_controller.dart';
import '../design/design_system.dart';

/// Leading vertical navigation rail (`64px` wide, `DESIGN.md` Section 6).
///
/// Uses solid `surface1`, `1px` trailing `borderSubtle`, the untouched Brisk
/// logo mark, and `40×40px` `rMd` active tiles styled with `surfaceSelected` +
/// full `1px` `borderSelected` + `brandText` icon (never side-stripe bars).
class FolderRail extends StatelessWidget {
  const FolderRail({
    super.key,
    required this.controller,
    required this.onOpenSettings,
    required this.onSelectFolder,
    this.onSelectCalls,
    this.showTopSafeArea = false,
    this.hasAdminRoom = false,
    this.accountInitials,
    this.accountAvatarBytes,
    this.accountAvatarKey,
    this.accountAvatarLoader,
    this.accountTooltip,
    this.onAccountSecondaryTap,
  });

  final AppController controller;
  final VoidCallback onOpenSettings;
  final ValueChanged<ChatFolder> onSelectFolder;
  final VoidCallback? onSelectCalls;
  final bool showTopSafeArea;
  final bool hasAdminRoom;
  final String? accountInitials;
  final Uint8List? accountAvatarBytes;
  final String? accountAvatarKey;
  final Future<Uint8List?> Function()? accountAvatarLoader;
  final String? accountTooltip;
  final ValueChanged<Offset>? onAccountSecondaryTap;

  static const MethodChannel _windowChannel =
      MethodChannel('io.github.mirhajian.brisk/mini_panel');

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final colors = context.briskColors;
    final s = c.strings;
    final isPersian = s.isRtl;

    final inChats = c.sidebarSection == AppSidebarSection.chats;
    final inCalls = c.sidebarSection == AppSidebarSection.calls;
    final inSettings = c.sidebarSection == AppSidebarSection.settings;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final animate = c.animationsEnabled && !reducedMotion;

    return Container(
      width: BriskSpacing.navRailWidth,
      decoration: BoxDecoration(
        color: colors.surface1,
        border: BorderDirectional(
          end: BorderSide(color: colors.borderSubtle, width: 1.0),
        ),
      ),
      child: Column(
        children: [
          if (showTopSafeArea)
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (_) {
                _windowChannel
                    .invokeMethod<void>('startDrag')
                    .catchError((_) {});
              },
              child: const SizedBox(height: 36, width: double.infinity),
            ),
          // Untouched Brisk brand mark.
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 10),
            child: Semantics(
              label: s.appName,
              image: true,
              excludeSemantics: true,
              child: SizedBox(
                width: 28,
                height: 28,
                child: Image.asset(
                  'assets/logo/brisk_logo.png',
                  width: 28,
                  height: 28,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, _, _) => Icon(
                    LucideIcons.messageSquare,
                    size: 22,
                    color: colors.brandPrimary,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  _RailTile(
                    icon: LucideIcons.messageSquare,
                    activeIcon: LucideIcons.messageSquare,
                    label: isPersian ? 'گفتگوها' : 'Chats',
                    tooltip: isPersian ? 'گفتگوها' : 'Chats',
                    badgeCount: c.totalUnreadCount,
                    active: inChats &&
                        (!hasAdminRoom || c.activeFolder != ChatFolder.admin),
                    isPersian: isPersian,
                    animate: animate,
                    onTap: () => onSelectFolder(ChatFolder.all),
                  ),
                  if (onSelectCalls != null) ...[
                    const SizedBox(height: 6),
                    _RailTile(
                      icon: LucideIcons.phone,
                      activeIcon: LucideIcons.phone,
                      label: isPersian ? 'تماس‌ها' : 'Calls',
                      tooltip: isPersian ? 'تماس‌ها' : 'Calls',
                      active: inCalls,
                      isPersian: isPersian,
                      animate: animate,
                      onTap: onSelectCalls!,
                    ),
                  ],
                  if (hasAdminRoom &&
                      c.visibleFolders.contains(ChatFolder.admin)) ...[
                    const SizedBox(height: 6),
                    _RailTile(
                      icon: LucideIcons.shield,
                      activeIcon: LucideIcons.shield,
                      label: s.folderAdmin,
                      tooltip: s.folderAdmin,
                      badgeCount: c.unreadCountForFolder(ChatFolder.admin),
                      active: inChats && c.activeFolder == ChatFolder.admin,
                      isPersian: isPersian,
                      animate: animate,
                      onTap: () => onSelectFolder(ChatFolder.admin),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Divider(height: 1, thickness: 1, color: colors.borderSubtle),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _RailAccountTile(
              tooltip: accountTooltip ?? s.settings,
              label: s.settings,
              active: inSettings,
              isPersian: isPersian,
              animate: animate,
              initials: accountInitials,
              avatarColor: BriskAvatarHelper.toneFor(
                c.session?.userId ?? 'me',
                colors,
              ),
              avatarBytes: accountAvatarBytes,
              avatarKey: accountAvatarKey,
              avatarLoader: accountAvatarLoader,
              onTap: onOpenSettings,
              onSecondaryTap: onAccountSecondaryTap,
            ),
          ),
        ],
      ),
    );
  }
}

class _RailTile extends StatefulWidget {
  const _RailTile({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.tooltip,
    required this.active,
    required this.isPersian,
    required this.animate,
    required this.onTap,
    this.badgeCount = 0,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final String tooltip;
  final bool active;
  final bool isPersian;
  final bool animate;
  final VoidCallback onTap;
  final int badgeCount;

  @override
  State<_RailTile> createState() => _RailTileState();
}

class _RailTileState extends State<_RailTile> {
  bool _hovering = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fg = widget.active
        ? c.brandText
        : (_hovering ? c.textPrimary : c.textSecondary);
    final bg = widget.active
        ? c.surfaceSelected
        : (_hovering ? c.surfaceHover : Colors.transparent);
    final border = _focused
        ? Border.all(color: c.glacierAccent, width: 2.0)
        : (widget.active
            ? Border.all(color: c.borderSelected, width: 1.0)
            : null);

    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        selected: widget.active,
        label: widget.badgeCount > 0
            ? '${widget.tooltip}, ${widget.badgeCount}'
            : widget.tooltip,
        excludeSemantics: true,
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.click,
          onShowHoverHighlight: (v) => setState(() => _hovering = v),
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
            child: SizedBox(
              width: BriskSpacing.navRailWidth,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      AnimatedContainer(
                        duration: widget.animate
                            ? const Duration(milliseconds: 120)
                            : Duration.zero,
                        curve: Curves.easeOutCubic,
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BriskRadius.md,
                          border: border,
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          widget.active ? widget.activeIcon : widget.icon,
                          size: 21,
                          color: fg,
                        ),
                      ),
                      if (widget.badgeCount > 0)
                        PositionedDirectional(
                          top: -4,
                          end: -6,
                          child: BriskBadge(
                            count: widget.badgeCount,
                            muted: !widget.active,
                            isPersian: widget.isPersian,
                          ),
                        ),
                    ],
                  ),
                  if (widget.label.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: BriskType.micro(
                          isPersian: widget.isPersian,
                          color: fg,
                          weight: widget.active
                              ? FontWeight.w600
                              : FontWeight.w500,
                          tabular: false,
                        ).copyWith(fontSize: 10.5, height: 1.2),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RailAccountTile extends StatefulWidget {
  const _RailAccountTile({
    required this.tooltip,
    required this.label,
    required this.active,
    required this.isPersian,
    required this.animate,
    required this.onTap,
    this.initials,
    this.avatarColor,
    this.avatarBytes,
    this.avatarKey,
    this.avatarLoader,
    this.onSecondaryTap,
  });

  final String tooltip;
  final String label;
  final bool active;
  final bool isPersian;
  final bool animate;
  final VoidCallback onTap;
  final String? initials;
  final Color? avatarColor;
  final Uint8List? avatarBytes;
  final String? avatarKey;
  final Future<Uint8List?> Function()? avatarLoader;
  final ValueChanged<Offset>? onSecondaryTap;

  @override
  State<_RailAccountTile> createState() => _RailAccountTileState();
}

class _RailAccountTileState extends State<_RailAccountTile> {
  bool _hovering = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final hasIdentity = (widget.avatarBytes != null &&
            widget.avatarBytes!.isNotEmpty) ||
        (widget.initials != null && widget.initials!.trim().isNotEmpty);

    final fg = widget.active
        ? c.brandText
        : (_hovering ? c.textPrimary : c.textSecondary);
    final bg = widget.active
        ? c.surfaceSelected
        : (_hovering ? c.surfaceHover : Colors.transparent);
    final border = _focused
        ? Border.all(color: c.glacierAccent, width: 2.0)
        : (widget.active
            ? Border.all(color: c.borderSelected, width: 1.0)
            : null);

    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        selected: widget.active,
        label: widget.label,
        excludeSemantics: true,
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.click,
          onShowHoverHighlight: (v) => setState(() => _hovering = v),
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
            onSecondaryTapDown: widget.onSecondaryTap != null
                ? (d) => widget.onSecondaryTap!(d.globalPosition)
                : null,
            child: SizedBox(
              width: BriskSpacing.navRailWidth,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedContainer(
                    duration: widget.animate
                        ? const Duration(milliseconds: 120)
                        : Duration.zero,
                    curve: Curves.easeOutCubic,
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BriskRadius.md,
                      border: border,
                    ),
                    alignment: Alignment.center,
                    child: hasIdentity
                        ? BriskAvatar(
                            initials: widget.initials ?? '',
                            color: widget.avatarColor ?? c.brandPrimary,
                            size: 28,
                            fontSize: 11,
                            borderColor: widget.active
                                ? c.brandText
                                : c.borderSubtle,
                            imageBytes: widget.avatarBytes,
                            imageKey: widget.avatarKey,
                            imageLoader: widget.avatarLoader,
                          )
                        : Icon(
                            LucideIcons.settings,
                            size: 20,
                            color: fg,
                          ),
                  ),
                  const SizedBox(height: 3),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: BriskType.micro(
                        isPersian: widget.isPersian,
                        color: fg,
                        weight:
                            widget.active ? FontWeight.w600 : FontWeight.w500,
                        tabular: false,
                      ).copyWith(fontSize: 10.5, height: 1.2),
                    ),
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

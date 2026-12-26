import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../../services/models.dart';
import '../../state/app_controller.dart';
import 'brisk_icons.dart';
import 'motion.dart';

/// Far-left vertical icon navigation rail (`72px` wide) housing the window
/// control safe area, chat folder icons with live unread badges, and Settings.
class FolderRail extends StatelessWidget {
  const FolderRail({
    super.key,
    required this.controller,
    required this.onOpenSettings,
    required this.onSelectFolder,
    this.showTopSafeArea = true,
    this.hasAdminRoom = false,
  });

  final AppController controller;
  final VoidCallback onOpenSettings;
  final ValueChanged<ChatFolder> onSelectFolder;
  final bool showTopSafeArea;
  final bool hasAdminRoom;

  static const MethodChannel _windowChannel = MethodChannel('io.github.mirhajian.brisk/mini_panel');

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final p = context.palette;
    final s = c.strings;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final railBg = isDark
        ? Color.alphaBlend(Colors.black.withValues(alpha: 0.24), p.sidebarBg)
        : Color.alphaBlend(Colors.black.withValues(alpha: 0.04), p.sidebarBg);

    final inChats = c.sidebarSection == AppSidebarSection.chats;
    final inSettings = c.sidebarSection == AppSidebarSection.settings;
    final animate = c.animationsEnabled;

    return Container(
      width: 74,
      decoration: BoxDecoration(
        color: railBg,
        border: Border(
          right: s.isRtl ? BorderSide.none : BorderSide(color: p.divider),
          left: s.isRtl ? BorderSide(color: p.divider) : BorderSide.none,
        ),
      ),
      child: Column(
        children: [
          if (showTopSafeArea)
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (_) {
                _windowChannel.invokeMethod<void>('startDrag').catchError((_) {});
              },
              child: const SizedBox(height: 36, width: double.infinity),
            ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
              child: Column(
                children: [
                  _RailItem(
                    icon: Icons.forum_outlined,
                    activeIcon: Icons.forum_rounded,
                    label: s.isRtl ? 'همه' : 'All Chats',
                    badgeCount: c.unreadCountForFolder(ChatFolder.all),
                    active: inChats && c.activeFolder == ChatFolder.all,
                    animate: animate,
                    onTap: () => onSelectFolder(ChatFolder.all),
                  ),
                  if (c.visibleFolders.contains(ChatFolder.dms)) ...[
                    const SizedBox(height: 4),
                    _RailItem(
                      icon: Icons.folder_shared_outlined,
                      activeIcon: Icons.folder_shared_rounded,
                      label: s.isRtl ? 'شخصی' : 'Personal',
                      badgeCount: c.unreadCountForFolder(ChatFolder.dms),
                      active: inChats && c.activeFolder == ChatFolder.dms,
                      animate: animate,
                      onTap: () => onSelectFolder(ChatFolder.dms),
                    ),
                  ],
                  if (c.visibleFolders.contains(ChatFolder.unread)) ...[
                    const SizedBox(height: 4),
                    _RailItem(
                      icon: Icons.mark_chat_unread_outlined,
                      activeIcon: Icons.mark_chat_unread_rounded,
                      label: s.folderUnread,
                      badgeCount: c.unreadCountForFolder(ChatFolder.unread),
                      active: inChats && c.activeFolder == ChatFolder.unread,
                      animate: animate,
                      onTap: () => onSelectFolder(ChatFolder.unread),
                    ),
                  ],
                  if (c.visibleFolders.contains(ChatFolder.groups)) ...[
                    const SizedBox(height: 4),
                    _RailItem(
                      icon: Icons.groups_outlined,
                      activeIcon: Icons.groups_rounded,
                      label: s.isRtl ? 'گروه‌ها' : 'Groups',
                      badgeCount: c.unreadCountForFolder(ChatFolder.groups),
                      active: inChats && c.activeFolder == ChatFolder.groups,
                      animate: animate,
                      onTap: () => onSelectFolder(ChatFolder.groups),
                    ),
                  ],
                  if (hasAdminRoom && c.visibleFolders.contains(ChatFolder.admin)) ...[
                    const SizedBox(height: 4),
                    _RailItem(
                      icon: Icons.admin_panel_settings_outlined,
                      activeIcon: Icons.admin_panel_settings_rounded,
                      label: s.folderAdmin,
                      badgeCount: c.unreadCountForFolder(ChatFolder.admin),
                      active: inChats && c.activeFolder == ChatFolder.admin,
                      animate: animate,
                      onTap: () => onSelectFolder(ChatFolder.admin),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12, left: 6, right: 6),
            child: _RailItem(
              icon: Icons.tune_rounded,
              activeIcon: Icons.tune_rounded,
              label: '',
              tooltip: s.isRtl ? 'مدیریت پوشه‌ها' : 'Edit Chat Folders',
              active: inSettings,
              animate: animate,
              compact: true,
              onTap: onOpenSettings,
            ),
          ),
        ],
      ),
    );
  }
}

class _RailItem extends StatefulWidget {
  const _RailItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.active,
    required this.onTap,
    this.badgeCount = 0,
    this.animate = true,
    this.compact = false,
    this.tooltip,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final int badgeCount;
  final bool animate;
  final bool compact;
  final String? tooltip;

  @override
  State<_RailItem> createState() => _RailItemState();
}

class _RailItemState extends State<_RailItem> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = widget.active
        ? p.accent
        : (_hovering ? Theme.of(context).colorScheme.onSurface : p.mutedText);

    final content = MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: PressScale(
        enabled: widget.animate,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: widget.animate ? BriskDurations.fast : Duration.zero,
          curve: BriskCurves.easeOut,
          width: double.infinity,
          padding: EdgeInsets.symmetric(
            vertical: widget.compact ? 10 : 8,
            horizontal: 2,
          ),
          decoration: BoxDecoration(
            color: widget.active
                ? p.accent.withValues(alpha: 0.14)
                : (_hovering ? p.hoverChat : Colors.transparent),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(
                    widget.active ? widget.activeIcon : widget.icon,
                    size: widget.compact ? 22 : 24,
                    color: fg,
                  ),
                  if (widget.badgeCount > 0)
                    Positioned(
                      top: -5,
                      right: -11,
                      child: BriskUnreadBadge(
                        count: widget.badgeCount,
                        muted: !widget.active,
                        color: p.accent,
                        animate: widget.animate,
                      ),
                    ),
                ],
              ),
              if (widget.label.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: widget.active ? FontWeight.w600 : FontWeight.w500,
                    color: fg,
                    height: 1.1,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      return Tooltip(message: widget.tooltip!, child: content);
    }
    return content;
  }
}

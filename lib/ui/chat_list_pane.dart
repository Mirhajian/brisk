import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../core/text_direction.dart';
import '../core/theme.dart';
import '../services/matrix_service.dart';
import '../services/models.dart';
import '../state/app_controller.dart';
import 'new_chat_dialog.dart';
import 'widgets/brisk_confirm_dialog.dart';
import 'widgets/brisk_icons.dart';
import 'widgets/connection_popover.dart' show showConnectionStatusPopover;
import 'widgets/motion.dart';

class ChatListPane extends StatefulWidget {
  const ChatListPane({
    super.key,
    required this.controller,
    this.widthOverride,
    this.onRoomTapped,
    this.onOpenSecuritySettings,
    this.onStartVoiceCall,
    this.onStartVideoCall,
    this.showTopSafeArea = false,
    this.bottomOverlay,
    this.onOpenSavedMessages,
    this.savedMessagesSelected = false,
  });

  final AppController controller;
  final double? widthOverride;
  final VoidCallback? onRoomTapped;
  final VoidCallback? onOpenSecuritySettings;
  final void Function(RoomSummary room)? onStartVoiceCall;
  final void Function(RoomSummary room)? onStartVideoCall;
  final bool showTopSafeArea;
  final Widget? bottomOverlay;
  final VoidCallback? onOpenSavedMessages;
  final bool savedMessagesSelected;

  @override
  State<ChatListPane> createState() => _ChatListPaneState();
}

class _ChatListPaneState extends State<ChatListPane> {
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _userSearchDebounce;
  static final DateFormat _timeFmt = DateFormat('HH:mm');
  static const MethodChannel _windowChannel = MethodChannel('io.github.mirhajian.brisk/mini_panel');

  @override
  void dispose() {
    _userSearchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String q) {
    final c = widget.controller;
    c.setSearchQuery(q);
    _userSearchDebounce?.cancel();
    if (q.trim().length < 2) {
      unawaited(c.searchUsersDirectory(''));
      return;
    }
    _userSearchDebounce = Timer(const Duration(milliseconds: 240), () {
      if (mounted) unawaited(c.searchUsersDirectory(q));
    });
  }

  Color _avatarBaseColor(String id) {
    const colors = [
      Color(0xFF4F8FF7),
      Color(0xFF39A87B),
      Color(0xFFE08B3E),
      Color(0xFFD9647A),
      Color(0xFF816EE8),
      Color(0xFF3FA6B8),
    ];
    final hash = id.codeUnits.fold<int>(0, (acc, ch) => (acc * 37 + ch) & 0x7fffffff);
    return colors[hash % colors.length];
  }

  void _startWindowDrag() {
    if (!kIsWeb && Platform.isMacOS) {
      _windowChannel.invokeMethod<void>('startDrag').catchError((_) {});
    }
  }

  Future<void> _showRoomContextMenu(
    BuildContext context,
    Offset globalPosition,
    RoomSummary r,
  ) async {
    final c = widget.controller;
    final s = c.strings;
    final p = context.palette;
    final isPinned = c.isRoomPinned(r);
    final isMuted = c.isMuted(r.id);

    final action = await showMenu<String>(
      context: context,
      color: p.surfaceElevated,
      position: RelativeRect.fromLTRB(
        globalPosition.dx,
        globalPosition.dy,
        globalPosition.dx,
        globalPosition.dy,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: p.divider),
      ),
      items: [
        PopupMenuItem(
          value: 'open',
          height: 34,
          child: Row(
            children: [
              const Icon(Icons.chat_bubble_outline_rounded, size: 15),
              const SizedBox(width: 9),
              Text(s.isRtl ? 'باز کردن' : 'Open chat', style: const TextStyle(fontSize: 12.5)),
            ],
          ),
        ),
        if (!r.isAdminRoom)
          PopupMenuItem(
            value: 'pin',
            height: 34,
            child: Row(
              children: [
                Icon(isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined, size: 15),
                const SizedBox(width: 9),
                Text(
                  isPinned ? s.unpin : s.pin,
                  style: const TextStyle(fontSize: 12.5),
                ),
              ],
            ),
          ),
        PopupMenuItem(
          value: 'mute',
          height: 34,
          child: Row(
            children: [
              Icon(
                isMuted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined,
                size: 15,
              ),
              const SizedBox(width: 9),
              Text(isMuted ? s.unmute : s.mute, style: const TextStyle(fontSize: 12.5)),
            ],
          ),
        ),
        if (r.unreadCount > 0)
          PopupMenuItem(
            value: 'read',
            height: 34,
            child: Row(
              children: [
                const Icon(Icons.done_all_rounded, size: 15),
                const SizedBox(width: 9),
                Text(
                  s.isRtl ? 'علامت به عنوان خوانده‌شده' : 'Mark as read',
                  style: const TextStyle(fontSize: 12.5),
                ),
              ],
            ),
          ),
        if (!r.isAdminRoom && !r.isInvite && widget.onStartVoiceCall != null) ...[
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'voice',
            height: 34,
            child: Row(
              children: [
                Icon(Icons.call_outlined, size: 15, color: p.accent),
                const SizedBox(width: 9),
                Text(s.call, style: const TextStyle(fontSize: 12.5)),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'video',
            height: 34,
            child: Row(
              children: [
                Icon(Icons.videocam_outlined, size: 15, color: p.accent),
                const SizedBox(width: 9),
                Text(s.videoCall, style: const TextStyle(fontSize: 12.5)),
              ],
            ),
          ),
        ],
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'copy',
          height: 34,
          child: Row(
            children: [
              const Icon(Icons.copy_rounded, size: 15),
              const SizedBox(width: 9),
              Text(
                s.isRtl ? 'کپی شناسه' : 'Copy ID / Alias',
                style: const TextStyle(fontSize: 12.5),
              ),
            ],
          ),
        ),
        if (!r.isAdminRoom)
          PopupMenuItem(
            value: 'leave',
            height: 34,
            child: Row(
              children: [
                const Icon(Icons.logout_rounded, size: 15, color: Colors.redAccent),
                const SizedBox(width: 9),
                Text(
                  r.isInvite ? s.declineInvite : (s.isRtl ? 'خروج / حذف' : 'Leave chat'),
                  style: const TextStyle(fontSize: 12.5, color: Colors.redAccent),
                ),
              ],
            ),
          ),
      ],
    );

    if (!context.mounted || action == null) return;
    switch (action) {
      case 'open':
        await c.selectRoom(r.id);
        widget.onRoomTapped?.call();
      case 'pin':
        await c.togglePinRoom(r.id);
      case 'mute':
        await c.toggleMute(r.id);
      case 'read':
        await c.markRoomRead(r.id);
      case 'voice':
        widget.onStartVoiceCall?.call(r);
      case 'video':
        widget.onStartVideoCall?.call(r);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: r.canonicalAlias ?? r.id));
      case 'leave':
        final ok = await showBriskDeleteConfirmDialog(
          context,
          title: r.isInvite
              ? (s.isRtl ? 'رد دعوت؟' : 'Decline invite?')
              : (s.isRtl ? 'خروج از گفتگو؟' : 'Leave this chat?'),
          message: r.isInvite
              ? (s.isRtl
                  ? 'آیا می‌خواهید دعوت به ${r.displayName} را رد کنید؟'
                  : 'Decline the invite to "${r.displayName}"?')
              : (s.isRtl
                  ? 'آیا می‌خواهید از ${r.displayName} خارج شوید؟'
                  : 'Leave "${r.displayName}"? You may need a new invite to rejoin.'),
          confirmLabel: r.isInvite
              ? s.declineInvite
              : (s.isRtl ? 'خروج' : 'Leave'),
          cancelLabel: s.isRtl ? 'لغو' : 'Cancel',
          destructive: true,
          isRtl: s.isRtl,
        );
        if (ok) await c.leaveRoom(r.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final p = context.palette;
    final isMacOS = !kIsWeb && Platform.isMacOS;
    final useCtrlShortcuts = !kIsWeb && (Platform.isWindows || Platform.isLinux);
    final useTopSafeArea = isMacOS && widget.showTopSafeArea;
    final newChatTooltip =
        useCtrlShortcuts ? s.newChat.replaceAll('⌘', 'Ctrl+') : s.newChat;
    final searchChatsHint =
        useCtrlShortcuts ? s.searchChats.replaceAll('⌘', 'Ctrl+') : s.searchChats;
    final rooms = c.filteredRooms;
    final trimmedQuery = c.searchQuery.trim();
    final lowerQuery = trimmedQuery.toLowerCase();
    final showSavedChatRow = widget.onOpenSavedMessages != null &&
        c.activeFolder == ChatFolder.all &&
        (trimmedQuery.isEmpty ||
            'saved messages پیام‌های ذخیره‌شده'.contains(lowerQuery));
    final totalRows = rooms.length + (showSavedChatRow ? 1 : 0);
    final animate = c.animationsEnabled;
    final compact = c.compactRows;
    final rowHeight = compact ? 60.0 : 70.0;
    final showGlobalSearch = trimmedQuery.length >= 2 &&
        (c.isSearchingUsers || c.userSearchResults.isNotEmpty);

    final headerTitle = switch (c.activeFolder) {
      ChatFolder.all => s.isRtl ? 'گفتگوها' : 'Chats',
      ChatFolder.dms => s.isRtl ? 'شخصی' : 'Personal',
      ChatFolder.groups => s.isRtl ? 'گروه‌ها' : 'Groups',
      ChatFolder.unread => s.folderUnread,
      ChatFolder.admin => s.folderAdmin,
    };

    return Container(
      width: widget.widthOverride ?? c.sidebarWidth,
      color: p.sidebarBg,
      child: Stack(
        children: [
          Column(
            children: [
              RepaintBoundary(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanStart: (_) => _startWindowDrag(),
                child: SizedBox(
                  height: useTopSafeArea ? 76 : 48,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      useTopSafeArea ? 32 : 8,
                      8,
                      4,
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              headerTitle,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 15,
                                letterSpacing: -0.2,
                              ),
                            ),
                            if (c.syncState == SyncConnectionState.error) ...[
                              const SizedBox(width: 6),
                              Tooltip(
                                message: c.syncError ?? s.syncError,
                                child: Container(
                                  width: 7,
                                  height: 7,
                                  decoration: const BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: Colors.redAccent,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        Align(
                          alignment: s.isRtl ? Alignment.centerLeft : Alignment.centerRight,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Builder(
                                builder: (btnCtx) => PressScale(
                                  enabled: animate,
                                  onTap: () {
                                    final box = btnCtx.findRenderObject() as RenderBox?;
                                    final pos = box != null
                                        ? box.localToGlobal(Offset(box.size.width / 2, box.size.height))
                                        : const Offset(200, 60);
                                    showConnectionStatusPopover(
                                      context: context,
                                      anchor: pos,
                                      controller: c,
                                    );
                                  },
                                  child: Tooltip(
                                    message: switch (c.syncState) {
                                      SyncConnectionState.syncing => s.isRtl
                                          ? 'متصل و همگام · ${c.session?.serverName ?? 'example.com'}'
                                          : 'Connected · ${c.session?.serverName ?? 'example.com'}',
                                      SyncConnectionState.error => s.isRtl
                                          ? 'اختلال اتصال — برای جزئیات کلیک کنید'
                                          : 'Connection issue — click to view details',
                                      SyncConnectionState.disconnected => s.isRtl
                                          ? 'آفلاین — برای اتصال مجدد کلیک کنید'
                                          : 'Offline — click to reconnect',
                                      SyncConnectionState.connecting => s.isRtl
                                          ? 'در حال اتصال رمزنگاری‌شده…'
                                          : 'Establishing encrypted sync…',
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.all(6),
                                      child: BriskConnectivityIcon(
                                        status: switch (c.syncState) {
                                          SyncConnectionState.syncing => BriskConnStatus.connected,
                                          SyncConnectionState.connecting => BriskConnStatus.connecting,
                                          SyncConnectionState.error => BriskConnStatus.error,
                                          SyncConnectionState.disconnected => BriskConnStatus.offline,
                                        },
                                        size: 18,
                                        animate: animate,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              ListenableBuilder(
                                listenable: c.appLockService,
                                builder: (_, _) {
                                  if (!c.appLockService.isEnabled) {
                                    return const SizedBox.shrink();
                                  }
                                  return PressScale(
                                    enabled: animate,
                                    onTap: c.appLockService.lockNow,
                                    child: Tooltip(
                                      message: s.isRtl ? 'قفل برنامه' : 'Lock Brisk',
                                      child: Padding(
                                        padding: const EdgeInsets.all(6),
                                        child: Icon(
                                          Icons.lock_outline_rounded,
                                          size: 18,
                                          color: p.accent,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                              PressScale(
                                enabled: animate,
                                onTap: () => showNewChatDialog(context, c),
                                child: Tooltip(
                                  message: newChatTooltip,
                                  child: Padding(
                                    padding: const EdgeInsets.all(6),
                                    child: BriskComposeGlyph(
                                      size: 19,
                                      color: p.accent,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
                child: SizedBox(
                  height: 36,
                  child: TextField(
                    controller: _searchCtrl,
                    focusNode: c.chatSearchFocusNode,
                    onChanged: _onSearchChanged,
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      hintText: searchChatsHint,
                      hintStyle: TextStyle(fontSize: 13, color: p.mutedText),
                      prefixIcon: Icon(Icons.search_rounded, size: 17, color: p.mutedText),
                      suffixIcon: c.searchQuery.isNotEmpty
                          ? IconButton(
                              padding: EdgeInsets.zero,
                              icon: Icon(Icons.close_rounded, size: 15, color: p.mutedText),
                              onPressed: () {
                                _searchCtrl.clear();
                                _onSearchChanged('');
                              },
                            )
                          : null,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                    ),
                  ),
                ),
              ),
              Divider(height: 1, color: p.divider),
                  ],
                ),
              ),
              Expanded(
                child: RepaintBoundary(
                  child: Builder(
                  builder: (_) {
                    if (totalRows == 0 && !showGlobalSearch) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            s.noChats,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: p.mutedText, fontSize: 13),
                          ),
                        ),
                      );
                    }
                    final extraRows = showGlobalSearch
                        ? 1 + (c.isSearchingUsers && c.userSearchResults.isEmpty ? 1 : c.userSearchResults.length)
                        : 0;
                    return ListView.builder(
                        itemExtent: showGlobalSearch ? null : rowHeight,
                        padding: EdgeInsets.fromLTRB(
                          0,
                          4,
                          0,
                          widget.bottomOverlay != null ? 86 : 8,
                        ),
                        itemCount: totalRows + extraRows,
                        itemBuilder: (_, rawIdx) {
                          if (showGlobalSearch && rawIdx >= totalRows) {
                            final gIdx = rawIdx - totalRows;
                            if (gIdx == 0) {
                              return Padding(
                                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                                child: Text(
                                  s.isRtl ? 'جستجوی سراسری کاربران' : 'GLOBAL SEARCH',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.6,
                                    color: p.mutedText,
                                  ),
                                ),
                              );
                            }
                            if (c.isSearchingUsers && c.userSearchResults.isEmpty) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 14),
                                child: Center(
                                  child: SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.8,
                                      color: p.accent,
                                    ),
                                  ),
                                ),
                              );
                            }
                            final userIdx = gIdx - 1;
                            if (userIdx >= c.userSearchResults.length) {
                              return const SizedBox.shrink();
                            }
                            final u = c.userSearchResults[userIdx];
                            final name = u.bestName;
                            final initials = name.trim().isEmpty
                                ? '?'
                                : String.fromCharCodes(name.trim().runes.take(2)).toUpperCase();
                            return ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                              leading: BriskAvatar(
                                initials: initials,
                                color: _avatarBaseColor(u.userId),
                                size: compact ? 38 : 42,
                                showStatusDot: c.presenceStore.isUserOnline(u.userId),
                                imageBytes: c.cachedAvatarBytes(u.avatarUrl),
                                imageKey: u.avatarUrl,
                                imageLoader: u.avatarUrl != null
                                    ? () => c.getAvatarBytes(u.avatarUrl!)
                                    : null,
                              ),
                              title: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                              ),
                              subtitle: Text(
                                u.userId,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, color: p.accent),
                              ),
                              onTap: () async {
                                final dmId = await c.matrixService.createDm(u.userId);
                                _searchCtrl.clear();
                                _onSearchChanged('');
                                await c.selectRoom(dmId);
                                widget.onRoomTapped?.call();
                              },
                            );
                          }
                          if (showSavedChatRow && rawIdx == 0) {
                            return ListenableBuilder(
                              listenable: c.savedMessagesStore,
                              builder: (_, _) {
                                final latest = c.savedMessagesStore.items.isNotEmpty
                                    ? c.savedMessagesStore.items.first
                                    : null;
                                final savedRoom = RoomSummary(
                                  id: '__saved_messages__',
                                  displayName: s.isRtl ? 'پیام‌های ذخیره‌شده' : 'Saved Messages',
                                  lastMessage: latest?.text.replaceAll('\n', ' ').trim() ??
                                      (s.isRtl ? 'یادداشت‌ها و پیام‌های شخصی' : 'Notes, links & saved items'),
                                  unreadCount: 0,
                                  isDirect: true,
                                  isEncrypted: false,
                                  isAdminRoom: false,
                                  isPinned: true,
                                  memberCount: 1,
                                  lastTimestampMs: latest?.createdAt.millisecondsSinceEpoch,
                                );
                                final rowTile = _ChatRowTile(
                                    room: savedRoom,
                                    selected: widget.savedMessagesSelected,
                                    muted: false,
                                    pinned: true,
                                    compact: compact,
                                    animate: animate,
                                    previewDir: BidiDetector.detect(savedRoom.lastMessage),
                                    showDivider: rooms.isNotEmpty && !widget.savedMessagesSelected,
                                    inviteBadge: s.inviteBadge,
                                    adminBadge: s.adminBadge,
                                    avatarOverride: Container(
                                      width: compact ? 40 : 46,
                                      height: compact ? 40 : 46,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        gradient: LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: [
                                            Color.lerp(p.accent, Colors.white, 0.14)!,
                                            p.accent,
                                          ],
                                        ),
                                      ),
                                      child: Icon(
                                        Icons.bookmark_rounded,
                                        color: Colors.white,
                                        size: compact ? 18 : 22,
                                      ),
                                    ),
                                    timeText: latest != null
                                        ? _timeFmt.format(latest.createdAt)
                                        : null,
                                    onTap: () => widget.onOpenSavedMessages?.call(),
                                    onSecondaryTap: (_) {},
                                  );
                                return showGlobalSearch
                                    ? SizedBox(height: rowHeight, child: rowTile)
                                    : rowTile;
                              },
                            );
                          }
                          final i = showSavedChatRow ? rawIdx - 1 : rawIdx;
                          final r = rooms[i];
                          final selected = !widget.savedMessagesSelected && r.id == c.selectedRoomId;
                          final muted = c.isMuted(r.id);
                          final previewDir = BidiDetector.detect(r.lastMessage);
                          final peerUid = r.isDirect ? c.directPeerUserId(r) : null;
                          final peerOnline =
                              peerUid != null && c.presenceStore.isUserOnline(peerUid);
                          final typingText = c.typingLabelForRoom(r.id, shortForm: true);
                          final rowWidget = BriskSpringAppear(
                              key: ValueKey('chat-row-${c.session?.userId ?? ''}-${r.id}'),
                              enabled: animate && i < 10,
                              animateOpacity: false,
                              offset: const Offset(0, 14),
                              initialScale: 0.985,
                              duration: const Duration(milliseconds: 240),
                              delay: Duration(milliseconds: i < 8 ? i * 24 : 0),
                              child: _ChatRowTile(
                                room: r,
                                selected: selected,
                                muted: muted,
                                pinned: c.isRoomPinned(r),
                                compact: compact,
                                animate: animate,
                                previewDir: previewDir,
                                showDivider: i < rooms.length - 1 && !selected,
                                inviteBadge: s.inviteBadge,
                                adminBadge: s.adminBadge,
                                isOnline: peerOnline,
                                typingText: typingText,
                                avatarBytes: c.cachedAvatarBytes(r.avatarUrl),
                                avatarKey: r.avatarUrl,
                                avatarLoader: r.avatarUrl != null
                                    ? () => c.getAvatarBytes(r.avatarUrl!)
                                    : null,
                                timeText: r.lastTimestampMs != null
                                    ? _timeFmt.format(
                                        DateTime.fromMillisecondsSinceEpoch(r.lastTimestampMs!),
                                      )
                                    : null,
                                onTap: () {
                                  c.selectRoom(r.id);
                                  widget.onRoomTapped?.call();
                                },
                                onSecondaryTap: (pos) => _showRoomContextMenu(context, pos, r),
                              ),
                            );
                          return showGlobalSearch
                              ? SizedBox(height: rowHeight, child: rowWidget)
                              : rowWidget;
                        },
                      );
                  },
                ),
                ),
              ),
            ],
          ),
          if (widget.bottomOverlay != null)
            Positioned(
              bottom: 14,
              left: 0,
              right: 0,
              child: Center(
                child: RepaintBoundary(child: widget.bottomOverlay!),
              ),
            ),
          if (c.isUpdating || c.syncState == SyncConnectionState.connecting)
            Positioned(
              bottom: widget.bottomOverlay != null ? 72 : 16,
              left: s.isRtl ? null : 14,
              right: s.isRtl ? 14 : null,
              child: RepaintBoundary(
                child: BriskSpringAppear(
                  enabled: animate,
                  animateOpacity: false,
                  offset: const Offset(0, 14),
                  initialScale: 0.88,
                  duration: const Duration(milliseconds: 260),
                  child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: [
                      BoxShadow(
                        color: p.accent.withValues(alpha: 0.24),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: BriskGlassSurface(
                    borderRadius: BorderRadius.circular(24),
                    blurSigma: 20,
                    padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            strokeCap: StrokeCap.round,
                            color: p.accent,
                            backgroundColor: p.accent.withValues(alpha: 0.18),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          s.isRtl ? 'در حال به‌روزرسانی…' : 'Updating…',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.1,
                            color: p.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ChatRowTile extends StatefulWidget {
  const _ChatRowTile({
    required this.room,
    required this.selected,
    required this.muted,
    required this.pinned,
    required this.compact,
    required this.animate,
    required this.previewDir,
    required this.showDivider,
    required this.inviteBadge,
    required this.adminBadge,
    required this.timeText,
    required this.onTap,
    required this.onSecondaryTap,
    this.avatarBytes,
    this.avatarKey,
    this.avatarLoader,
    this.avatarOverride,
    this.isOnline = false,
    this.typingText,
  });

  final RoomSummary room;
  final bool selected;
  final bool muted;
  final bool pinned;
  final bool compact;
  final bool animate;
  final TextDirection previewDir;
  final bool showDivider;
  final String inviteBadge;
  final String adminBadge;
  final String? timeText;
  final VoidCallback onTap;
  final ValueChanged<Offset> onSecondaryTap;
  final Uint8List? avatarBytes;
  final String? avatarKey;
  final Future<Uint8List?> Function()? avatarLoader;
  final Widget? avatarOverride;
  final bool isOnline;
  final String? typingText;

  @override
  State<_ChatRowTile> createState() => _ChatRowTileState();
}

class _ChatRowTileState extends State<_ChatRowTile> {
  bool _hovering = false;

  Color _avatarBase(String id) {
    const palette = [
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
    return palette[hash % palette.length];
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final r = widget.room;
    final baseColor = r.isAdminRoom ? const Color(0xFFE88D38) : _avatarBase(r.id);
    final avatarSize = widget.compact ? 40.0 : 46.0;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        onSecondaryTapDown: (d) => widget.onSecondaryTap(d.globalPosition),
        child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: AnimatedContainer(
              duration: widget.animate ? BriskDurations.fast : Duration.zero,
              curve: BriskCurves.easeOut,
              decoration: BoxDecoration(
                color: widget.selected
                    ? p.selectedChat
                    : (_hovering ? p.hoverChat : Colors.transparent),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(11),
                  onTap: widget.onTap,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: widget.compact ? 5 : 7,
                    ),
                    child: Row(
                      children: [
                        widget.avatarOverride ??
                            BriskAvatar(
                              initials: r.initials,
                              color: baseColor,
                              size: avatarSize,
                              showStatusDot: widget.isOnline,
                              statusDotColor: const Color(0xFF34C759),
                              imageBytes: widget.avatarBytes,
                              imageKey: widget.avatarKey,
                              imageLoader: widget.avatarLoader,
                              child: r.isAdminRoom
                                  ? Icon(
                                      Icons.terminal_rounded,
                                      color: Colors.white,
                                      size: widget.compact ? 18 : 21,
                                    )
                                  : null,
                            ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (r.isEncrypted) ...[
                                    const BriskLockGlyph(size: 11.5, color: Color(0xFF3CCB7F)),
                                    const SizedBox(width: 4),
                                  ],
                                  Expanded(
                                    child: Text(
                                      r.displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: widget.compact ? 13.2 : 13.8,
                                        letterSpacing: -0.1,
                                      ),
                                    ),
                                  ),
                                  if (widget.muted)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 3),
                                      child: Icon(
                                        Icons.volume_off_rounded,
                                        size: 12.5,
                                        color: p.mutedText,
                                      ),
                                    ),
                                  if (r.isInvite)
                                    Container(
                                      margin: const EdgeInsets.symmetric(horizontal: 4),
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: p.accent.withValues(alpha: 0.2),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        widget.inviteBadge,
                                        style: TextStyle(
                                          fontSize: 9,
                                          fontWeight: FontWeight.w700,
                                          color: p.accent,
                                        ),
                                      ),
                                    ),
                                  if (r.isAdminRoom)
                                    Container(
                                      margin: const EdgeInsets.symmetric(horizontal: 4),
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: Colors.orangeAccent.withValues(alpha: 0.2),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        widget.adminBadge,
                                        style: const TextStyle(
                                          fontSize: 9,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.orangeAccent,
                                        ),
                                      ),
                                    ),
                                  if (widget.timeText != null)
                                    Text(
                                      widget.timeText!,
                                      style: TextStyle(fontSize: 11, color: p.mutedText),
                                    ),
                                ],
                              ),
                              if (widget.typingText != null ||
                                  r.lastMessage.trim().isNotEmpty ||
                                  r.isPinned ||
                                  r.unreadCount > 0) ...[
                                SizedBox(height: widget.compact ? 2 : 3.5),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Directionality(
                                        textDirection: widget.previewDir,
                                        child: Text(
                                          widget.typingText ?? r.lastMessage,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: widget.compact ? 12 : 12.6,
                                            color: widget.typingText != null
                                                ? p.accent
                                                : p.mutedText,
                                            fontWeight: widget.typingText != null
                                                ? FontWeight.w500
                                                : FontWeight.w400,
                                            height: 1.25,
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (widget.pinned && r.unreadCount == 0)
                                      Padding(
                                        padding: const EdgeInsets.only(left: 5),
                                        child: BriskPinGlyph(size: 12, color: p.mutedText),
                                      ),
                                    if (r.unreadCount > 0)
                                      Padding(
                                        padding: const EdgeInsets.only(left: 6),
                                        child: BriskUnreadBadge(
                                          count: r.unreadCount,
                                          muted: widget.muted,
                                          color: p.accent,
                                          animate: widget.animate,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (widget.showDivider)
            Positioned(
              bottom: 0,
              left: avatarSize + 26,
              right: 14,
              child: Divider(height: 1, thickness: 0.7, color: p.divider.withValues(alpha: 0.85)),
            ),
        ],
      ),
      ),
    );
  }
}

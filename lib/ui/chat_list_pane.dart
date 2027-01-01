import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/emoji/brisk_emoji.dart';
import '../core/text_direction.dart';
import '../services/chat_notification_rules.dart';
import '../services/custom_folders_store.dart';
import '../services/matrix_service.dart';
import '../services/models.dart';
import '../state/app_controller.dart';
import 'design/design_system.dart';
import 'new_chat_dialog.dart';
import 'widgets/brisk_confirm_dialog.dart';
import 'widgets/custom_folder_dialog.dart';
import 'widgets/motion.dart';
import 'widgets/mute_options_sheet.dart';
import 'widgets/qr_contact_dialog.dart';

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
  final TextEditingController _searchCtrl = BriskEmojiTextEditingController();
  Timer? _userSearchDebounce;
  Timer? _globalMsgSearchDebounce;
  static const MethodChannel _windowChannel =
      MethodChannel('io.github.mirhajian.brisk/mini_panel');

  @override
  void initState() {
    super.initState();
    if (widget.controller.searchQuery.isNotEmpty) {
      _searchCtrl.text = widget.controller.searchQuery;
    }
  }

  @override
  void dispose() {
    _userSearchDebounce?.cancel();
    _globalMsgSearchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String q) {
    final c = widget.controller;
    c.setSearchQuery(q);
    _userSearchDebounce?.cancel();
    _globalMsgSearchDebounce?.cancel();
    if (q.trim().length < 2) {
      unawaited(c.searchUsersDirectory(''));
      c.clearGlobalSearch();
      return;
    }
    _userSearchDebounce = Timer(const Duration(milliseconds: 240), () {
      if (mounted) unawaited(c.searchUsersDirectory(q));
    });
    _globalMsgSearchDebounce = Timer(const Duration(milliseconds: 180), () {
      if (mounted) unawaited(c.searchGlobalMessages(q));
    });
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
    final colors = context.briskColors;
    final isPersian = s.isRtl;
    final isPinned = c.isRoomPinned(r);
    final notifRule = c.notificationRuleForRoom(r.id);
    final isMuted = c.isMuted(r.id);
    final isMentionsOnly = !isMuted &&
        notifRule.effectiveLevel(DateTime.now()) == ChatNotifyLevel.mentionsOnly;

    final overlay =
        Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
    final overlaySize = overlay?.size ?? MediaQuery.sizeOf(context);
    final position = RelativeRect.fromRect(
      Rect.fromPoints(globalPosition, globalPosition),
      Offset.zero & overlaySize,
    );

    final action = await showMenu<String>(
      context: context,
      color: colors.elevated,
      elevation: 8,
      shadowColor: colors.isDark
          ? BriskElevation.floatingDark.first.color
          : BriskElevation.floatingLight.first.color,
      position: position,
      shape: const RoundedRectangleBorder(
        borderRadius: BriskRadius.md,
      ),
      items: [
        PopupMenuItem(
          value: 'open',
          child: Row(
            children: [
              Icon(
                Icons.chat_bubble_outline_rounded,
                size: 16,
                color: colors.textSecondary,
              ),
              const SizedBox(width: BriskSpacing.sp8),
              Flexible(
                child: Text(
                  isPersian ? 'باز کردن' : 'Open chat',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.bodyCompact(
                    isPersian: isPersian,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (!r.isAdminRoom)
          PopupMenuItem(
            value: 'pin',
            child: Row(
              children: [
                Icon(
                  isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  size: 16,
                  color: colors.textSecondary,
                ),
                const SizedBox(width: BriskSpacing.sp8),
                Flexible(
                  child: Text(
                    isPinned ? s.unpin : s.pin,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.bodyCompact(
                      isPersian: isPersian,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        PopupMenuItem(
          value: 'mute',
          child: Row(
            children: [
              Icon(
                isMuted
                    ? Icons.notifications_off_outlined
                    : (isMentionsOnly
                        ? Icons.alternate_email_rounded
                        : Icons.notifications_outlined),
                size: 16,
                color: colors.textSecondary,
              ),
              const SizedBox(width: BriskSpacing.sp8),
              Flexible(
                child: Text(
                  isPersian ? 'بی‌صدا / اعلان‌ها' : 'Mute / Notifications',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.bodyCompact(
                    isPersian: isPersian,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: (r.unreadCount > 0 || r.isMarkedUnread) ? 'read' : 'unread',
          child: Row(
            children: [
              Icon(
                (r.unreadCount > 0 || r.isMarkedUnread)
                    ? Icons.done_all_rounded
                    : Icons.mark_chat_unread_outlined,
                size: 16,
                color: colors.glacierAccent,
              ),
              const SizedBox(width: BriskSpacing.sp8),
              Flexible(
                child: Text(
                  (r.unreadCount > 0 || r.isMarkedUnread)
                      ? (isPersian
                          ? 'علامت به عنوان خوانده‌شده'
                          : 'Mark as read')
                      : (isPersian
                          ? 'علامت به عنوان خوانده‌نشده'
                          : 'Mark as unread'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.bodyCompact(
                    isPersian: isPersian,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (!r.isAdminRoom && !r.isInvite)
          PopupMenuItem(
            value: 'archive',
            child: Row(
              children: [
                Icon(
                  r.isArchived
                      ? LucideIcons.archiveRestore
                      : LucideIcons.archive,
                  size: 16,
                  color: colors.textSecondary,
                ),
                const SizedBox(width: BriskSpacing.sp8),
                Flexible(
                  child: Text(
                    r.isArchived
                        ? (isPersian ? 'خارج کردن از بایگانی' : 'Unarchive')
                        : (isPersian ? 'بایگانی' : 'Archive'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.bodyCompact(
                      isPersian: isPersian,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (!r.isAdminRoom && !r.isInvite && widget.onStartVoiceCall != null) ...[
          const PopupMenuDivider(height: 1),
          PopupMenuItem(
            value: 'voice',
            child: Row(
              children: [
                Icon(Icons.call_outlined, size: 16, color: colors.brandText),
                const SizedBox(width: BriskSpacing.sp8),
                Flexible(
                  child: Text(
                    s.call,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.bodyCompact(
                      isPersian: isPersian,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'video',
            child: Row(
              children: [
                Icon(
                  Icons.videocam_outlined,
                  size: 16,
                  color: colors.brandText,
                ),
                const SizedBox(width: BriskSpacing.sp8),
                Flexible(
                  child: Text(
                    s.videoCall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.bodyCompact(
                      isPersian: isPersian,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const PopupMenuDivider(height: 1),
        PopupMenuItem(
          value: 'copy',
          child: Row(
            children: [
              Icon(Icons.copy_rounded, size: 16, color: colors.textSecondary),
              const SizedBox(width: BriskSpacing.sp8),
              Flexible(
                child: Text(
                  isPersian ? 'کپی شناسه' : 'Copy ID / Alias',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.bodyCompact(
                    isPersian: isPersian,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (!r.isAdminRoom)
          PopupMenuItem(
            value: 'leave',
            child: Row(
              children: [
                Icon(
                  Icons.logout_rounded,
                  size: 16,
                  color: colors.statusDangerText,
                ),
                const SizedBox(width: BriskSpacing.sp8),
                Flexible(
                  child: Text(
                    r.isInvite
                        ? s.declineInvite
                        : (isPersian ? 'خروج / حذف' : 'Leave chat'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.bodyCompact(
                      isPersian: isPersian,
                      color: colors.statusDangerText,
                    ),
                  ),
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
        final chosen = await showChatNotificationOptionsSheet(
          context,
          currentRule: c.notificationRuleForRoom(r.id),
          roomName: r.displayName,
          isPersian: isPersian,
        );
        if (chosen != null) {
          await c.setChatNotificationRule(r.id, chosen);
        }
      case 'read':
        if (r.unreadCount > 0) {
          await c.markRoomRead(r.id);
        } else {
          await c.toggleMarkRoomUnread(r.id);
        }
      case 'unread':
        await c.toggleMarkRoomUnread(r.id);
      case 'archive':
        await c.toggleArchiveRoom(r.id);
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
              ? (isPersian ? 'رد دعوت؟' : 'Decline invite?')
              : (isPersian ? 'خروج از گفتگو؟' : 'Leave this chat?'),
          message: r.isInvite
              ? (isPersian
                  ? 'آیا می‌خواهید دعوت به ${r.displayName} را رد کنید؟'
                  : 'Decline the invite to "${r.displayName}"?')
              : (isPersian
                  ? 'آیا می‌خواهید از ${r.displayName} خارج شوید؟'
                  : 'Leave "${r.displayName}"? You may need a new invite to rejoin.'),
          confirmLabel: r.isInvite
              ? s.declineInvite
              : (isPersian ? 'خروج' : 'Leave'),
          cancelLabel: s.cancel,
          destructive: true,
          isRtl: isPersian,
        );
        if (ok) await c.leaveRoom(r.id);
    }
  }

  List<_ChatListItem> _buildEntries({
    required AppController c,
    required List<RoomSummary> rooms,
    required bool showSavedChatRow,
    required bool showGlobalSearch,
    required bool showMessageSearch,
    required bool hasQuery,
    required bool isPersian,
  }) {
    final entries = <_ChatListItem>[];

    final pinnedRooms = <RoomSummary>[];
    final regularRooms = <RoomSummary>[];
    for (final r in rooms) {
      if (c.isRoomPinned(r) || r.isAdminRoom) {
        pinnedRooms.add(r);
      } else {
        regularRooms.add(r);
      }
    }

    final hasPinnedBlock = showSavedChatRow || pinnedRooms.isNotEmpty;
    final showPinnedDivider =
        !hasQuery && hasPinnedBlock && regularRooms.isNotEmpty;

    if (showSavedChatRow) {
      entries.add(const _ChatListSavedItem());
    }
    for (final r in pinnedRooms) {
      entries.add(_ChatListRoomItem(r));
    }
    if (showPinnedDivider) {
      entries.add(const _ChatListDividerItem());
    }
    for (final r in regularRooms) {
      entries.add(_ChatListRoomItem(r));
    }

    if (showMessageSearch) {
      final hitCount = c.globalSearchHits.length;
      entries.add(
        _ChatListHeaderItem(
          title: isPersian ? 'پیام‌ها' : 'Messages',
          isLoading: c.isSearchingGlobalMessages,
          badgeText: !c.isSearchingGlobalMessages && hitCount > 0
              ? BriskDigits.localize('$hitCount', isPersian: isPersian)
              : null,
        ),
      );
      if (c.isSearchingGlobalMessages && c.globalSearchHits.isEmpty) {
        entries.add(const _ChatListGlobalLoadingItem());
      } else {
        for (final hit in c.globalSearchHits) {
          entries.add(_ChatListGlobalMessageItem(hit));
        }
      }
    }

    if (showGlobalSearch) {
      entries.add(
        _ChatListHeaderItem(
          title: isPersian ? 'جستجوی سراسری کاربران' : 'Global search',
          isLoading: c.isSearchingUsers,
        ),
      );
      if (c.isSearchingUsers && c.userSearchResults.isEmpty) {
        entries.add(const _ChatListGlobalLoadingItem());
      } else {
        for (final u in c.userSearchResults) {
          entries.add(_ChatListGlobalUserItem(u));
        }
      }
    }

    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final isPersian = s.isRtl;
    final colors = context.briskColors;
    final useCtrlShortcuts =
        !kIsWeb && (Platform.isWindows || Platform.isLinux);
    final newChatTooltip =
        useCtrlShortcuts ? s.newChat.replaceAll('Cmd+', 'Ctrl+') : s.newChat;
    final searchChatsHint = isPersian
        ? 'جستجوی گفتگو یا @کاربر'
        : 'Search chats or @user';
    final shortcutKeycap = useCtrlShortcuts ? 'Ctrl+K' : '⌘K';
    final rooms = c.filteredRooms;
    final trimmedQuery = c.searchQuery.trim();
    final lowerQuery = trimmedQuery.toLowerCase();
    final showSavedChatRow = widget.onOpenSavedMessages != null &&
        c.activeFolder == ChatFolder.all &&
        c.activeCustomFolderId == null &&
        (trimmedQuery.isEmpty ||
            'saved messages پیام‌های ذخیره‌شده'.contains(lowerQuery));
    final totalRows = rooms.length + (showSavedChatRow ? 1 : 0);
    final animate = BriskMotion.isEnabled(
      context,
      settingEnabled: c.animationsEnabled,
    );
    final compact = c.compactRows;
    final rowHeight = compact ? 60.0 : BriskSpacing.chatRowHeight;
    final showGlobalSearch = trimmedQuery.length >= 2 &&
        (c.isSearchingUsers || c.userSearchResults.isNotEmpty);
    final showMessageSearch = trimmedQuery.length >= 2 &&
        (c.isSearchingGlobalMessages || c.globalSearchHits.isNotEmpty);

    final activeCustomFolder = c.activeCustomFolderId != null
        ? c.customFoldersStore.folderById(c.activeCustomFolderId!)
        : null;
    final headerTitle = activeCustomFolder != null
        ? activeCustomFolder.name
        : switch (c.activeFolder) {
            ChatFolder.all => isPersian ? 'گفتگوها' : 'Chats',
            ChatFolder.dms => isPersian ? 'شخصی' : 'Direct',
            ChatFolder.groups => isPersian ? 'گروه‌ها' : 'Groups',
            ChatFolder.unread => s.folderUnread,
            ChatFolder.admin => s.folderAdmin,
            ChatFolder.archived => isPersian ? 'بایگانی' : 'Archived',
          };

    final filterFolders = <ChatFolder>[
      ChatFolder.all,
      ChatFolder.unread,
      ChatFolder.dms,
      ChatFolder.groups,
      if (c.hasArchivedRooms || c.activeFolder == ChatFolder.archived)
        ChatFolder.archived,
    ];
    final customFolders = c.customFolders;

    Future<void> openCustomFolderEditor([CustomChatFolder? existing]) async {
      final result = await showCustomFolderDialog(
        context,
        existingFolder: existing,
        availableRooms:
            c.allRooms.where((r) => !r.isArchived).toList(growable: false),
        isPersian: isPersian,
      );
      if (result == null || !mounted) return;
      if (result.deleted) {
        await c.deleteCustomFolder(result.folder.id);
      } else {
        await c.saveCustomFolder(
          id: existing?.id,
          name: result.folder.name,
          iconKey: result.folder.iconKey,
          roomIds: result.folder.roomIds,
        );
      }
    }

    final entries = _buildEntries(
      c: c,
      rooms: rooms,
      showSavedChatRow: showSavedChatRow,
      showGlobalSearch: showGlobalSearch,
      showMessageSearch: showMessageSearch,
      hasQuery: trimmedQuery.isNotEmpty,
      isPersian: isPersian,
    );

    final isInitialLoading = totalRows == 0 &&
        !showGlobalSearch &&
        !showMessageSearch &&
        trimmedQuery.isEmpty &&
        (c.isUpdating || c.syncState == SyncConnectionState.connecting);

    return Container(
      width: widget.widthOverride ?? c.sidebarWidth,
      color: colors.surface1,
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
                        height: 52,
                        child: Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(
                            BriskSpacing.sp16,
                            BriskSpacing.sp8,
                            BriskSpacing.sp12,
                            BriskSpacing.sp4,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  headerTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: BriskType.pageTitle(
                                    isPersian: isPersian,
                                    color: colors.textPrimary,
                                    weight: FontWeight.w700,
                                  ).copyWith(fontSize: 20),
                                ),
                              ),
                              ListenableBuilder(
                                listenable: c.appLockService,
                                builder: (_, _) {
                                  if (!c.appLockService.isEnabled) {
                                    return const SizedBox.shrink();
                                  }
                                  return Padding(
                                    padding: const EdgeInsetsDirectional.only(
                                      end: BriskSpacing.sp8,
                                    ),
                                    child: BriskIconButton(
                                      tooltip: isPersian
                                          ? 'قفل برنامه'
                                          : 'Lock Brisk',
                                      color: colors.textSecondary,
                                      onPressed: c.appLockService.lockNow,
                                      icon: const Icon(
                                        LucideIcons.lock,
                                        size: 17,
                                      ),
                                    ),
                                  );
                                },
                              ),
                              _SquareHeaderButton(
                                tooltip: isPersian
                                    ? 'کد QR و اسکن'
                                    : 'My QR & Scan',
                                icon: LucideIcons.qrCode,
                                onPressed: () => showQrContactDialog(
                                  context,
                                  c,
                                  onChatOpened: (_) =>
                                      widget.onRoomTapped?.call(),
                                ),
                              ),
                              const SizedBox(width: BriskSpacing.sp8),
                              _SquareHeaderButton(
                                tooltip: newChatTooltip,
                                icon: LucideIcons.plus,
                                onPressed: () => showNewChatDialog(context, c),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        BriskSpacing.sp12,
                        BriskSpacing.sp4,
                        BriskSpacing.sp12,
                        BriskSpacing.sp8,
                      ),
                      child: BriskSearchField(
                        controller: _searchCtrl,
                        focusNode: c.chatSearchFocusNode,
                        hintText: searchChatsHint,
                        shortcutHint: shortcutKeycap,
                        clearTooltip:
                            isPersian ? 'پاک کردن جستجو' : 'Clear search',
                        isPersian: isPersian,
                        onChanged: _onSearchChanged,
                        onCleared: () => _onSearchChanged(''),
                      ),
                    ),
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(
                          horizontal: BriskSpacing.sp12,
                        ),
                        itemCount:
                            filterFolders.length + customFolders.length + 1,
                        separatorBuilder: (_, _) =>
                            const SizedBox(width: BriskSpacing.sp4),
                        itemBuilder: (context, idx) {
                          if (idx < filterFolders.length) {
                            final folder = filterFolders[idx];
                            final active = c.activeCustomFolderId == null &&
                                c.activeFolder == folder;
                            final unreadCount = folder == ChatFolder.unread
                                ? c.unreadCountForFolder(ChatFolder.unread)
                                : 0;
                            final baseLabel = switch (folder) {
                              ChatFolder.all => s.folderAll,
                              ChatFolder.unread => s.folderUnread,
                              ChatFolder.dms =>
                                isPersian ? 'شخصی' : 'Direct',
                              ChatFolder.groups =>
                                isPersian ? 'گروه‌ها' : 'Groups',
                              ChatFolder.admin => s.folderAdmin,
                              ChatFolder.archived =>
                                isPersian ? 'بایگانی' : 'Archived',
                            };
                            final label = unreadCount > 0
                                ? '$baseLabel ${BriskDigits.localize(unreadCount > 999 ? '999+' : '$unreadCount', isPersian: isPersian)}'
                                : baseLabel;
                            return _DesktopFilterPill(
                              key: ValueKey<String>(
                                'chat-folder-chip-${folder.name}',
                              ),
                              label: label,
                              active: active,
                              isPersian: isPersian,
                              animate: animate,
                              onTap: () => c.setFolder(folder),
                            );
                          }
                          final customIdx = idx - filterFolders.length;
                          if (customIdx < customFolders.length) {
                            final cf = customFolders[customIdx];
                            final active = c.activeCustomFolderId == cf.id;
                            return _DesktopFilterPill(
                              key: ValueKey<String>(
                                'custom-folder-chip-${cf.id}',
                              ),
                              label: cf.name,
                              leadingIcon: customFolderIconForKey(cf.iconKey),
                              active: active,
                              isPersian: isPersian,
                              animate: animate,
                              onTap: () => c.selectCustomFolder(cf.id),
                              onSecondaryTap: () => openCustomFolderEditor(cf),
                            );
                          }
                          return _DesktopFilterPill(
                            key: const ValueKey<String>(
                              'chat-list-add-folder-chip',
                            ),
                            label: '+',
                            tooltip:
                                isPersian ? 'ساخت پوشه جدید' : 'New folder',
                            active: false,
                            isPersian: isPersian,
                            animate: animate,
                            onTap: () => openCustomFolderEditor(),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: BriskSpacing.sp8),
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: colors.borderSubtle,
                    ),
                    if (c.isSyncErrorBannerVisible)
                      BriskStatusBanner(
                        message: s.friendlySyncError(c.syncError),
                        variant: BriskStatusBannerVariant.error,
                        actionLabel: s.retry,
                        onAction: () => unawaited(c.matrixService.startSync()),
                        isPersian: isPersian,
                      )
                    else if (c.syncState == SyncConnectionState.disconnected)
                      BriskStatusBanner(
                        message: s.syncOffline,
                        variant: BriskStatusBannerVariant.offline,
                        actionLabel: s.retry,
                        onAction: () => unawaited(c.matrixService.startSync()),
                        isPersian: isPersian,
                      ),
                  ],
                ),
              ),
              Expanded(
                child: RepaintBoundary(
                  child: Builder(
                    builder: (_) {
                      if (isInitialLoading) {
                        return BriskChatListSkeleton(
                          semanticsLabel: isPersian
                              ? 'در حال بارگذاری گفتگوها'
                              : 'Loading chats',
                        );
                      }
                      if (totalRows == 0 &&
                          !showGlobalSearch &&
                          !showMessageSearch) {
                        final hasQuery = trimmedQuery.isNotEmpty;
                        return BriskEmptyState(
                          icon: hasQuery
                              ? LucideIcons.searchX
                              : LucideIcons.messageSquare,
                          title: hasQuery
                              ? (isPersian
                                  ? 'گفتگویی پیدا نشد'
                                  : 'No matching chats')
                              : s.noChats,
                          subtitle: hasQuery
                              ? (isPersian
                                  ? 'عبارت جستجو را تغییر دهید یا پاک کنید.'
                                  : 'Try a different name or clear the search.')
                              : (isPersian
                                  ? 'برای شروع یک گفتگوی جدید ایجاد کنید.'
                                  : 'Start a conversation to see it here.'),
                          actionLabel: hasQuery
                              ? (isPersian ? 'پاک کردن جستجو' : 'Clear search')
                              : (isPersian ? 'گفتگوی جدید' : 'New chat'),
                          onAction: hasQuery
                              ? () {
                                  _searchCtrl.clear();
                                  _onSearchChanged('');
                                }
                              : () => showNewChatDialog(context, c),
                          isPersian: isPersian,
                        );
                      }

                      return ListView.builder(
                        padding: EdgeInsets.fromLTRB(
                          0,
                          BriskSpacing.sp4,
                          0,
                          widget.bottomOverlay != null ? 84 : BriskSpacing.sp8,
                        ),
                        itemCount: entries.length,
                        itemBuilder: (context, idx) {
                          final entry = entries[idx];
                          switch (entry) {
                            case _ChatListDividerItem():
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: BriskSpacing.sp16,
                                  vertical: BriskSpacing.sp4,
                                ),
                                child: Divider(
                                  height: 1,
                                  thickness: 1,
                                  color: colors.borderSubtle,
                                ),
                              );
                            case _ChatListHeaderItem():
                              return BriskSectionHeader(
                                title: entry.title,
                                isPersian: isPersian,
                                trailing: entry.isLoading
                                    ? SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 1.8,
                                          color: colors.brandPrimary,
                                        ),
                                      )
                                    : (entry.badgeText != null
                                        ? Text(
                                            entry.badgeText!,
                                            style: BriskType.micro(
                                              isPersian: isPersian,
                                              color: colors.textMuted,
                                              weight: FontWeight.w600,
                                              tabular: true,
                                            ),
                                          )
                                        : null),
                              );
                            case _ChatListGlobalMessageItem():
                              final hit = entry.hit;
                              final roomName =
                                  c.roomDisplayNameFor(hit.roomId);
                              final timeText =
                                  BriskDateFormatter.formatChatListTime(
                                hit.timestampMs,
                                isPersian: isPersian,
                              );
                              return RepaintBoundary(
                                child: _GlobalMessageHitTile(
                                  key: ValueKey<String>(
                                    'global-msg-hit-${hit.roomId}-${hit.eventId}',
                                  ),
                                  hit: hit,
                                  roomName: roomName,
                                  timeText: timeText,
                                  isPersian: isPersian,
                                  onTap: () {
                                    unawaited(c.openSearchHit(hit));
                                    widget.onRoomTapped?.call();
                                  },
                                ),
                              );
                            case _ChatListGlobalLoadingItem():
                              return const SizedBox(
                                height: 140,
                                child: BriskChatListSkeleton(itemCount: 2),
                              );
                            case _ChatListGlobalUserItem():
                              final u = entry.user;
                              final name = u.bestName;
                              final initials =
                                  BriskAvatarHelper.initialsFor(name);
                              return RepaintBoundary(
                                child: _GlobalUserTile(
                                  name: name,
                                  userId: u.userId,
                                  initials: initials,
                                  avatarColor: BriskAvatarHelper.toneFor(
                                    u.userId,
                                    colors,
                                  ),
                                  isOnline:
                                      c.presenceStore.isUserOnline(u.userId),
                                  avatarBytes:
                                      c.cachedAvatarBytes(u.avatarUrl),
                                  avatarKey: u.avatarUrl,
                                  avatarLoader: u.avatarUrl != null
                                      ? () => c.getAvatarBytes(u.avatarUrl!)
                                      : null,
                                  isPersian: isPersian,
                                  onTap: () async {
                                    final dmId = await c.matrixService
                                        .createDm(u.userId);
                                    _searchCtrl.clear();
                                    _onSearchChanged('');
                                    await c.selectRoom(dmId);
                                    widget.onRoomTapped?.call();
                                  },
                                ),
                              );
                            case _ChatListSavedItem():
                              final savedCloudRoom = c.savedMessagesRoom;
                              final savedPreview = savedCloudRoom != null &&
                                      savedCloudRoom.lastMessage.trim().isNotEmpty
                                  ? savedCloudRoom.lastMessage
                                      .replaceAll('\n', ' ')
                                      .trim()
                                  : (isPersian
                                      ? 'یادداشت‌ها و پیام‌های رمزنگاری‌شده'
                                      : 'Encrypted notes & saved items');
                              final savedRoom = RoomSummary(
                                id: savedCloudRoom?.id ?? '__saved_messages__',
                                displayName: isPersian
                                    ? 'پیام‌های ذخیره‌شده'
                                    : 'Saved Messages',
                                lastMessage: savedPreview,
                                unreadCount: 0,
                                isDirect: true,
                                isEncrypted: true,
                                encryptionState: RoomEncryptionState.encrypted,
                                isAdminRoom: false,
                                isPinned: true,
                                memberCount: 1,
                                lastTimestampMs: savedCloudRoom?.lastTimestampMs,
                              );
                              return RepaintBoundary(
                                child: _ChatRowTile(
                                  room: savedRoom,
                                  selected: widget.savedMessagesSelected,
                                  muted: false,
                                  pinned: true,
                                  compact: compact,
                                  rowHeight: rowHeight,
                                  animate: animate,
                                  isPersian: isPersian,
                                  previewDir: BidiDetector.detect(
                                    savedRoom.lastMessage,
                                  ),
                                  inviteBadge: s.inviteBadge,
                                  adminBadge: s.adminBadge,
                                  avatarColor: colors.brandPrimary,
                                  avatarOverride: BriskAvatar(
                                    size: compact ? 40 : 44,
                                    color: colors.brandPrimary,
                                    borderColor: Colors.transparent,
                                    child: Icon(
                                      LucideIcons.bookmark,
                                      color: colors.brandOnPrimary,
                                      size: compact ? 18 : 20,
                                    ),
                                  ),
                                  timeText: savedRoom.lastTimestampMs != null
                                      ? BriskDateFormatter.formatChatListTime(
                                          savedRoom.lastTimestampMs!,
                                          isPersian: isPersian,
                                        )
                                      : null,
                                  onTap: () =>
                                      widget.onOpenSavedMessages?.call(),
                                  onSecondaryTap: (_) {},
                                ),
                              );
                            case _ChatListRoomItem():
                              final r = entry.room;
                              final selected = !widget.savedMessagesSelected &&
                                  r.id == c.selectedRoomId;
                              final notifRule = c.notificationRuleForRoom(r.id);
                              final muted = c.isMuted(r.id);
                              final peerUid =
                                  r.isDirect ? c.directPeerUserId(r) : null;
                              final peerOnline = peerUid != null &&
                                  c.presenceStore.isUserOnline(peerUid);
                              final typingText = c.typingLabelForRoom(
                                r.id,
                                shortForm: true,
                              );
                              final draftText = selected
                                  ? ''
                                  : c.draftFor(r.id).trim();

                              if (r.isInvite) {
                                return RepaintBoundary(
                                  key: ValueKey(
                                    'chat-invite-${c.session?.userId ?? ''}-${r.id}',
                                  ),
                                  child: _PendingInviteRow(
                                    room: r,
                                    selected: selected,
                                    isPersian: isPersian,
                                    acceptLabel: s.acceptInvite,
                                    declineLabel: s.declineInvite,
                                    avatarColor: BriskAvatarHelper.toneFor(
                                      peerUid ?? r.avatarColorSeed,
                                      colors,
                                    ),
                                    avatarBytes:
                                        c.cachedAvatarBytes(r.avatarUrl),
                                    avatarKey: r.avatarUrl,
                                    avatarLoader: r.avatarUrl != null
                                        ? () => c.getAvatarBytes(r.avatarUrl!)
                                        : null,
                                    onTap: () {
                                      c.selectRoom(r.id);
                                      widget.onRoomTapped?.call();
                                    },
                                    onAccept: () =>
                                        unawaited(c.acceptInvite(r.id)),
                                    onDecline: () =>
                                        unawaited(c.declineInvite(r.id)),
                                    onSecondaryTap: (pos) =>
                                        _showRoomContextMenu(context, pos, r),
                                  ),
                                );
                              }

                              return RepaintBoundary(
                                key: ValueKey(
                                  'chat-row-${c.session?.userId ?? ''}-${r.id}',
                                ),
                                child: _ChatRowTile(
                                  room: r,
                                  selected: selected,
                                  muted: muted,
                                  notificationRule: notifRule,
                                  pinned: c.isRoomPinned(r),
                                  compact: compact,
                                  rowHeight: rowHeight,
                                  animate: animate,
                                  isPersian: isPersian,
                                  previewDir: BidiDetector.detect(
                                    draftText.isNotEmpty
                                        ? draftText
                                        : r.lastMessage,
                                  ),
                                  inviteBadge: s.inviteBadge,
                                  adminBadge: s.adminBadge,
                                  isOnline: peerOnline,
                                  typingText: typingText,
                                  draftText: draftText.isNotEmpty
                                      ? draftText
                                      : null,
                                  avatarColor: BriskAvatarHelper.toneFor(
                                    peerUid ?? r.avatarColorSeed,
                                    colors,
                                  ),
                                  avatarBytes:
                                      c.cachedAvatarBytes(r.avatarUrl),
                                  avatarKey: r.avatarUrl,
                                  avatarLoader: r.avatarUrl != null
                                      ? () => c.getAvatarBytes(r.avatarUrl!)
                                      : null,
                                  timeText: r.lastTimestampMs != null
                                      ? BriskDateFormatter.formatChatListTime(
                                          r.lastTimestampMs!,
                                          isPersian: isPersian,
                                        )
                                      : null,
                                  onTap: () {
                                    c.selectRoom(r.id);
                                    widget.onRoomTapped?.call();
                                  },
                                  onSecondaryTap: (pos) =>
                                      _showRoomContextMenu(context, pos, r),
                                ),
                              );
                          }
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
              bottom: 0,
              left: 0,
              right: 0,
              child: RepaintBoundary(child: widget.bottomOverlay!),
            ),
        ],
      ),
    );
  }
}

sealed class _ChatListItem {
  const _ChatListItem();
}

class _ChatListDividerItem extends _ChatListItem {
  const _ChatListDividerItem();
}

class _ChatListHeaderItem extends _ChatListItem {
  const _ChatListHeaderItem({
    required this.title,
    this.isLoading = false,
    this.badgeText,
  });

  final String title;
  final bool isLoading;
  final String? badgeText;
}

class _ChatListGlobalMessageItem extends _ChatListItem {
  const _ChatListGlobalMessageItem(this.hit);
  final GlobalSearchHit hit;
}

class _ChatListSavedItem extends _ChatListItem {
  const _ChatListSavedItem();
}

class _ChatListRoomItem extends _ChatListItem {
  const _ChatListRoomItem(this.room);
  final RoomSummary room;
}

class _ChatListGlobalLoadingItem extends _ChatListItem {
  const _ChatListGlobalLoadingItem();
}

class _ChatListGlobalUserItem extends _ChatListItem {
  const _ChatListGlobalUserItem(this.user);
  final UserDirectoryEntry user;
}

class _DesktopFilterPill extends StatefulWidget {
  const _DesktopFilterPill({
    super.key,
    required this.label,
    required this.active,
    required this.isPersian,
    required this.onTap,
    this.onSecondaryTap,
    this.leadingIcon,
    this.tooltip,
    this.animate = true,
  });

  final String label;
  final bool active;
  final bool isPersian;
  final VoidCallback onTap;
  final VoidCallback? onSecondaryTap;
  final IconData? leadingIcon;
  final String? tooltip;
  final bool animate;

  @override
  State<_DesktopFilterPill> createState() => _DesktopFilterPillState();
}

class _DesktopFilterPillState extends State<_DesktopFilterPill> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final bg = widget.active
        ? c.brandPrimary
        : (_hovered ? c.surfaceHover : c.surface2);
    final fg = widget.active ? c.brandOnPrimary : c.textSecondary;
    final border = _focused
        ? Border.all(color: c.glacierAccent, width: 2.0)
        : (widget.active
            ? null
            : Border.all(color: c.borderSubtle, width: 1.0));

    final pill = Semantics(
      button: true,
      selected: widget.active,
      label: widget.tooltip ?? widget.label,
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
          onSecondaryTap: widget.onSecondaryTap,
          onLongPress: widget.onSecondaryTap,
          child: AnimatedContainer(
            duration: BriskMotion.isEnabled(
              context,
              settingEnabled: widget.animate,
            )
                ? const Duration(milliseconds: 150)
                : Duration.zero,
            curve: BriskCurves.easeOut,
            constraints: const BoxConstraints(minHeight: 36, minWidth: 36),
            padding: const EdgeInsets.symmetric(
              horizontal: BriskSpacing.sp12,
              vertical: BriskSpacing.sp4,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BriskRadius.full,
              border: border,
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.leadingIcon != null) ...[
                  Icon(widget.leadingIcon, size: 13, color: fg),
                  const SizedBox(width: 5),
                ],
                Text(
                  widget.label,
                  maxLines: 1,
                  softWrap: false,
                  style: BriskType.caption(
                    isPersian: widget.isPersian,
                    color: fg,
                    weight: widget.active ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (widget.tooltip != null) {
      return Tooltip(message: widget.tooltip!, child: pill);
    }
    return pill;
  }
}

class _GlobalUserTile extends StatefulWidget {
  const _GlobalUserTile({
    required this.name,
    required this.userId,
    required this.initials,
    required this.avatarColor,
    required this.isOnline,
    required this.isPersian,
    required this.onTap,
    this.avatarBytes,
    this.avatarKey,
    this.avatarLoader,
  });

  final String name;
  final String userId;
  final String initials;
  final Color avatarColor;
  final bool isOnline;
  final bool isPersian;
  final VoidCallback onTap;
  final Uint8List? avatarBytes;
  final String? avatarKey;
  final Future<Uint8List?> Function()? avatarLoader;

  @override
  State<_GlobalUserTile> createState() => _GlobalUserTileState();
}

class _GlobalUserTileState extends State<_GlobalUserTile> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final bg = _hovered ? c.surfaceHover : Colors.transparent;
    final ringBg = _hovered ? c.surfaceHover : c.surface1;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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
          child: Container(
            height: 60,
            padding: const EdgeInsets.symmetric(horizontal: BriskSpacing.sp12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BriskRadius.md,
              border: _focused
                  ? Border.all(color: c.glacierAccent, width: 2.0)
                  : null,
            ),
            child: Row(
              children: [
                BriskAvatar(
                  initials: widget.initials,
                  color: widget.avatarColor,
                  size: 40,
                  isOnline: widget.isOnline,
                  statusRingColor: ringBg,
                  imageBytes: widget.avatarBytes,
                  imageKey: widget.avatarKey,
                  imageLoader: widget.avatarLoader,
                ),
                const SizedBox(width: BriskSpacing.sp12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.sectionTitle(
                          isPersian: widget.isPersian,
                          color: c.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: Text(
                          widget.userId,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.mono(
                            fontSize: 11.5,
                            color: c.brandText,
                            tabular: false,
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
    );
  }
}

class _PendingInviteRow extends StatefulWidget {
  const _PendingInviteRow({
    required this.room,
    required this.selected,
    required this.isPersian,
    required this.acceptLabel,
    required this.declineLabel,
    required this.avatarColor,
    required this.onTap,
    required this.onAccept,
    required this.onDecline,
    required this.onSecondaryTap,
    this.avatarBytes,
    this.avatarKey,
    this.avatarLoader,
  });

  final RoomSummary room;
  final bool selected;
  final bool isPersian;
  final String acceptLabel;
  final String declineLabel;
  final Color avatarColor;
  final VoidCallback onTap;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final ValueChanged<Offset> onSecondaryTap;
  final Uint8List? avatarBytes;
  final String? avatarKey;
  final Future<Uint8List?> Function()? avatarLoader;

  @override
  State<_PendingInviteRow> createState() => _PendingInviteRowState();
}

class _PendingInviteRowState extends State<_PendingInviteRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final r = widget.room;
    final caption = widget.isPersian
        ? 'شما را به این گفتگو دعوت کرده است'
        : 'Invited you to join';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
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
          onSecondaryTapDown: (d) => widget.onSecondaryTap(d.globalPosition),
          child: Container(
            padding: const EdgeInsets.all(BriskSpacing.sp12),
            decoration: BoxDecoration(
              color: c.surfaceSelected,
              borderRadius: BriskRadius.md,
              border: Border.all(
                color: _focused ? c.glacierAccent : c.borderSelected,
                width: _focused ? 2.0 : 1.0,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    BriskAvatar(
                      initials: r.initials,
                      color: widget.avatarColor,
                      size: 40,
                      statusRingColor: c.surfaceSelected,
                      imageBytes: widget.avatarBytes,
                      imageKey: widget.avatarKey,
                      imageLoader: widget.avatarLoader,
                    ),
                    const SizedBox(width: BriskSpacing.sp12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            r.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BriskType.sectionTitle(
                              isPersian:
                                  BidiDetector.detect(r.displayName) ==
                                  TextDirection.rtl,
                              color: c.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            caption,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BriskType.caption(
                              isPersian: widget.isPersian,
                              color: c.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: BriskSpacing.sp8),
                Row(
                  children: [
                    Expanded(
                      child: BriskButton(
                        label: widget.acceptLabel,
                        onPressed: widget.onAccept,
                        variant: BriskButtonVariant.primary,
                        compact: true,
                        expand: true,
                        isPersian: widget.isPersian,
                      ),
                    ),
                    const SizedBox(width: BriskSpacing.sp8),
                    Expanded(
                      child: BriskButton(
                        label: widget.declineLabel,
                        onPressed: widget.onDecline,
                        variant: BriskButtonVariant.secondary,
                        compact: true,
                        expand: true,
                        isPersian: widget.isPersian,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChatRowTile extends StatefulWidget {
  const _ChatRowTile({
    required this.room,
    required this.selected,
    required this.muted,
    this.notificationRule,
    required this.pinned,
    required this.compact,
    required this.rowHeight,
    required this.animate,
    required this.isPersian,
    required this.previewDir,
    required this.inviteBadge,
    required this.adminBadge,
    required this.avatarColor,
    required this.timeText,
    required this.onTap,
    required this.onSecondaryTap,
    this.avatarBytes,
    this.avatarKey,
    this.avatarLoader,
    this.avatarOverride,
    this.isOnline = false,
    this.typingText,
    this.draftText,
  });

  final RoomSummary room;
  final bool selected;
  final bool muted;
  final ChatNotificationRule? notificationRule;
  final bool pinned;
  final bool compact;
  final double rowHeight;
  final bool animate;
  final bool isPersian;
  final TextDirection previewDir;
  final String inviteBadge;
  final String adminBadge;
  final Color avatarColor;
  final String? timeText;
  final VoidCallback onTap;
  final ValueChanged<Offset> onSecondaryTap;
  final Uint8List? avatarBytes;
  final String? avatarKey;
  final Future<Uint8List?> Function()? avatarLoader;
  final Widget? avatarOverride;
  final bool isOnline;
  final String? typingText;
  final String? draftText;

  @override
  State<_ChatRowTile> createState() => _ChatRowTileState();
}

class _ChatRowTileState extends State<_ChatRowTile> {
  bool _hovering = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final r = widget.room;
    final avatarSize = widget.compact ? 40.0 : 44.0;
    final rowBg = widget.selected
        ? c.surfaceSelected
        : (_hovering ? c.surfaceHover : Colors.transparent);
    final avatarRingColor = widget.selected
        ? c.surfaceSelected
        : (_hovering ? c.surfaceHover : c.surface1);
    final border = _focused
        ? Border.all(color: c.glacierAccent, width: 2.0)
        : (widget.selected
            ? Border.all(color: c.borderSelected, width: 1.0)
            : null);

    final nameIsPersian = BidiDetector.detect(r.displayName) == TextDirection.rtl;
    final previewIsPersian = widget.previewDir == TextDirection.rtl;
    final hasPreviewRow = widget.typingText != null ||
        (widget.draftText != null && widget.draftText!.isNotEmpty) ||
        r.lastMessage.trim().isNotEmpty ||
        widget.pinned ||
        r.unreadCount > 0 ||
        r.isMarkedUnread;

    return Semantics(
      button: true,
      selected: widget.selected,
      label: r.displayName,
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
          onSecondaryTapDown: (d) => widget.onSecondaryTap(d.globalPosition),
          child: Container(
            constraints: BoxConstraints(minHeight: widget.rowHeight),
            margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            padding: const EdgeInsets.symmetric(
              horizontal: BriskSpacing.sp12,
              vertical: 6,
            ),
            decoration: BoxDecoration(
              color: rowBg,
              borderRadius: BriskRadius.md,
              border: border,
            ),
            child: Row(
              children: [
                widget.avatarOverride ??
                    BriskAvatar(
                      initials: BriskAvatarHelper.initialsFor(r.displayName),
                      color: widget.avatarColor,
                      size: avatarSize,
                      isOnline: widget.isOnline,
                      statusRingColor: avatarRingColor,
                      imageBytes: widget.avatarBytes,
                      imageKey: widget.avatarKey,
                      imageLoader: widget.avatarLoader,
                      child: r.isAdminRoom
                          ? Icon(
                              LucideIcons.terminal,
                              color: BriskAvatarHelper.foregroundFor(
                                widget.avatarColor,
                                c,
                              ),
                              size: widget.compact ? 17 : 19,
                            )
                          : null,
                    ),
                const SizedBox(width: BriskSpacing.sp12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: BriskEmojiText(
                              r.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BriskType.sectionTitle(
                                isPersian: nameIsPersian,
                                color: c.textPrimary,
                              ),
                            ),
                          ),
                          Flexible(
                            flex: 0,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 150),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: AlignmentDirectional.centerEnd,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (r.id != '__saved_messages__' &&
                                        r.encryptionState !=
                                            RoomEncryptionState.encrypted) ...[
                                      const SizedBox(width: BriskSpacing.sp4),
                                      BriskUnencryptedWarning(
                                        state: r.encryptionState,
                                        compact: true,
                                        isPersian: widget.isPersian,
                                      ),
                                    ],
                                    if (widget.muted) ...[
                                      const SizedBox(width: BriskSpacing.sp4),
                                      () {
                                        final rem = widget.notificationRule
                                            ?.remainingMuteDuration(
                                                DateTime.now());
                                        final icon = Icon(
                                          LucideIcons.bellOff,
                                          size: 13,
                                          color: c.textMuted,
                                        );
                                        if (rem == null) return icon;
                                        return Tooltip(
                                          message: formatRemainingMuteTime(
                                            rem,
                                            isPersian: widget.isPersian,
                                          ),
                                          child: icon,
                                        );
                                      }(),
                                    ] else if (widget.notificationRule
                                            ?.effectiveLevel(DateTime.now()) ==
                                        ChatNotifyLevel.mentionsOnly) ...[
                                      const SizedBox(width: BriskSpacing.sp4),
                                      Tooltip(
                                        message: widget.isPersian
                                            ? 'فقط اشاره‌ها (منشن)'
                                            : 'Mentions only',
                                        child: Icon(
                                          LucideIcons.atSign,
                                          size: 13,
                                          color: c.textMuted,
                                        ),
                                      ),
                                    ],
                                    if (r.isAdminRoom) ...[
                                      const SizedBox(width: BriskSpacing.sp4),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: c.statusWarningSubtle,
                                          borderRadius: BriskRadius.full,
                                        ),
                                        child: Text(
                                          widget.adminBadge,
                                          style: BriskType.micro(
                                            isPersian: widget.isPersian,
                                            color: c.statusWarning,
                                            weight: FontWeight.w600,
                                            tabular: false,
                                          ),
                                        ),
                                      ),
                                    ],
                                    if (widget.timeText != null) ...[
                                      const SizedBox(width: BriskSpacing.sp8),
                                      Text(
                                        widget.timeText!,
                                        style: BriskType.micro(
                                          isPersian: widget.isPersian,
                                          color: c.textMuted,
                                          tabular: true,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (hasPreviewRow) ...[
                        SizedBox(height: widget.compact ? 2 : 3),
                        Row(
                          children: [
                            Expanded(
                              child: _buildPreview(
                                context: context,
                                c: c,
                                previewIsPersian: previewIsPersian,
                              ),
                            ),
                            if (widget.pinned ||
                                r.unreadCount > 0 ||
                                r.isMarkedUnread) ...[
                              const SizedBox(width: BriskSpacing.sp8),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (widget.pinned || r.unreadCount > 0)
                                    BriskChatRowTrailingBadges(
                                      isPinned: widget.pinned,
                                      unreadCount: r.unreadCount,
                                      isMuted: widget.muted,
                                      isPersian: widget.isPersian,
                                      pinLabel: widget.isPersian
                                          ? 'پین‌شده'
                                          : 'Pinned',
                                    ),
                                  if (r.isMarkedUnread &&
                                      r.unreadCount == 0) ...[
                                    if (widget.pinned)
                                      const SizedBox(width: 6),
                                    Semantics(
                                      label: widget.isPersian
                                          ? 'خوانده‌نشده'
                                          : 'Marked unread',
                                      child: Container(
                                        key: ValueKey<String>(
                                          'marked-unread-dot-${r.id}',
                                        ),
                                        width: 10,
                                        height: 10,
                                        decoration: BoxDecoration(
                                          color: widget.muted
                                              ? c.textMuted
                                              : c.brandPrimary,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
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
    );
  }

  Widget _buildPreview({
    required BuildContext context,
    required BriskColors c,
    required bool previewIsPersian,
  }) {
    final uiAlign = widget.isPersian ? TextAlign.right : TextAlign.left;
    if (widget.typingText != null) {
      final typingDir = BidiDetector.detect(widget.typingText!);
      return Directionality(
        textDirection: typingDir,
        child: Text(
          widget.typingText!,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: uiAlign,
          style: BriskType.bodyCompact(
            isPersian: typingDir == TextDirection.rtl,
            color: c.glacierAccent,
            weight: FontWeight.w500,
          ),
        ),
      );
    }

    if (widget.draftText != null && widget.draftText!.isNotEmpty) {
      final prefix = widget.isPersian ? 'پیش‌نویس: ' : 'Draft: ';
      return Directionality(
        textDirection: widget.previewDir,
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: prefix,
                style: BriskType.bodyCompact(
                  isPersian: widget.isPersian,
                  color: c.statusWarning,
                  weight: FontWeight.w600,
                ),
              ),
              ...BriskEmojiSpanBuilder.buildSpans(
                widget.draftText!,
                style: BriskType.bodyCompact(
                  isPersian: previewIsPersian,
                  color: c.textSecondary,
                ),
              ),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: uiAlign,
        ),
      );
    }

    return Directionality(
      textDirection: widget.previewDir,
      child: BriskEmojiText(
        widget.room.lastMessage,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: uiAlign,
        style: BriskType.bodyCompact(
          isPersian: previewIsPersian,
          color: c.textSecondary,
        ),
      ),
    );
  }
}

class _SquareHeaderButton extends StatefulWidget {
  const _SquareHeaderButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  State<_SquareHeaderButton> createState() => _SquareHeaderButtonState();
}

class _SquareHeaderButtonState extends State<_SquareHeaderButton> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        label: widget.tooltip,
        excludeSemantics: true,
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.click,
          onShowHoverHighlight: (v) => setState(() => _hovered = v),
          onShowFocusHighlight: (v) => setState(() => _focused = v),
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onPressed();
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed,
            child: SizedBox(
              width: BriskSpacing.minDesktopTarget,
              height: BriskSpacing.minDesktopTarget,
              child: Center(
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: _hovered ? c.surfaceHover : c.surface2,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: _focused ? c.glacierAccent : c.borderSubtle,
                      width: _focused ? 2.0 : 1.0,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Icon(widget.icon, size: 17, color: c.textPrimary),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlobalMessageHitTile extends StatelessWidget {
  const _GlobalMessageHitTile({
    super.key,
    required this.hit,
    required this.roomName,
    required this.timeText,
    required this.isPersian,
    required this.onTap,
  });

  final GlobalSearchHit hit;
  final String roomName;
  final String timeText;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final sender = hit.senderName.trim().isNotEmpty
        ? hit.senderName.trim()
        : hit.senderId;
    final rawSnippet =
        (hit.snippet.trim().isNotEmpty ? hit.snippet : hit.body)
            .replaceAll('\n', ' ')
            .trim();
    final snippet = BriskDigits.localize(rawSnippet, isPersian: isPersian);
    final localizedTime = BriskDigits.localize(timeText, isPersian: isPersian);

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: BriskSpacing.sp8,
        vertical: 2,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BriskRadius.md,
        child: InkWell(
          borderRadius: BriskRadius.md,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: BriskSpacing.sp8,
              vertical: BriskSpacing.sp8,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: c.brandSubtle,
                        borderRadius: BriskRadius.sm,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 120),
                        child: Text(
                          roomName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.micro(
                            isPersian: BidiDetector.containsRtl(roomName),
                            color: c.brandText,
                            weight: FontWeight.w600,
                            tabular: false,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        sender,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.caption(
                          isPersian: BidiDetector.containsRtl(sender),
                          color: c.textPrimary,
                          weight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      localizedTime,
                      style: BriskType.micro(
                        isPersian: isPersian,
                        color: c.textMuted,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  snippet,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textDirection: BidiDetector.detect(
                    snippet,
                    fallback: isPersian ? TextDirection.rtl : TextDirection.ltr,
                  ),
                  style: BriskType.caption(
                    isPersian: BidiDetector.containsRtl(snippet),
                    color: c.textSecondary,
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

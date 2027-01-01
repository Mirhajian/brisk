import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/emoji/brisk_emoji.dart';
import '../../core/localization.dart';
import '../../core/text_direction.dart';
import '../../services/chat_notification_rules.dart';
import '../../services/custom_folders_store.dart';
import '../../services/matrix_service.dart';
import '../../services/models.dart';
import '../../state/app_controller.dart';
import '../design/design_system.dart';
import '../widgets/brisk_confirm_dialog.dart';
import '../widgets/brisk_icons.dart' show BriskDeliveryTick, BriskTypingDots;
import '../widgets/custom_folder_dialog.dart';
import '../widgets/motion.dart';
import '../widgets/mute_options_sheet.dart';
import '../widgets/qr_contact_dialog.dart';
import 'mobile_motion.dart';

/// Mobile-first chat list view built strictly on the Brisk Phase 2C design
/// contract: solid `surface1` top bar & rows, zero blur/glow/shimmer,
/// `BriskSearchField`, `<= 4` primary folder pills, pinned Saved Messages row,
/// swipeable `68px` chat rows with `BriskChatRowTrailingBadges`, inline invite
/// cards, and global directory search.
class MobileChatListView extends StatefulWidget {
  const MobileChatListView({
    super.key,
    required this.controller,
    required this.onOpenNewChat,
    required this.onSelectRoom,
    required this.onOpenSavedMessages,
    required this.onOpenAccountSwitcher,
    this.onOpenQr,
  });

  final AppController controller;
  final VoidCallback onOpenNewChat;
  final ValueChanged<String> onSelectRoom;
  final VoidCallback onOpenSavedMessages;
  final VoidCallback onOpenAccountSwitcher;
  final VoidCallback? onOpenQr;

  @override
  State<MobileChatListView> createState() => _MobileChatListViewState();
}

class _MobileChatListViewState extends State<MobileChatListView> {
  static const double _topBarContentHeight = 56.0;
  static const double _rowExtent = BriskSpacing.chatRowHeight + 4.0;
  static const double _globalUserRowHeight = 64.0;
  static const double _collapseDistance = 42.0;
  static const double _maxScrollEffectOffset = _collapseDistance + 30.0;

  final ScrollController _scrollCtrl = ScrollController();
  final TextEditingController _searchCtrl = BriskEmojiTextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0.0);

  Timer? _userSearchDebounce;
  Timer? _globalMsgSearchDebounce;
  bool _isSearchFocused = false;
  bool _showInlineSearch = false;
  bool _isOpeningDm = false;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_handleScroll);
    _searchFocusNode.addListener(_handleSearchFocus);
    if (widget.controller.searchQuery.isNotEmpty) {
      _searchCtrl.text = widget.controller.searchQuery;
    }
  }

  @override
  void didUpdateWidget(MobileChatListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controllerQuery = widget.controller.searchQuery;
    if (controllerQuery.isEmpty &&
        _searchCtrl.text.isNotEmpty &&
        !_isSearchFocused) {
      _searchCtrl.clear();
    }
  }

  @override
  void dispose() {
    _userSearchDebounce?.cancel();
    _globalMsgSearchDebounce?.cancel();
    _scrollCtrl
      ..removeListener(_handleScroll)
      ..dispose();
    _searchFocusNode
      ..removeListener(_handleSearchFocus)
      ..dispose();
    _searchCtrl.dispose();
    _scrollOffset.dispose();
    super.dispose();
  }

  void _handleScroll() {
    if (!_scrollCtrl.hasClients) return;
    final offset = _scrollCtrl.offset;
    final prev = _scrollOffset.value;
    if (offset > _maxScrollEffectOffset && prev >= _maxScrollEffectOffset) {
      return;
    }
    if (offset <= 0.0 && prev <= 0.0) {
      return;
    }
    final clamped = offset.clamp(0.0, _maxScrollEffectOffset);
    if ((clamped - prev).abs() < 0.25 &&
        clamped > 0.0 &&
        clamped < _maxScrollEffectOffset) {
      return;
    }
    _scrollOffset.value = clamped;
  }

  void _handleSearchFocus() {
    if (_isSearchFocused == _searchFocusNode.hasFocus) return;
    setState(() => _isSearchFocused = _searchFocusNode.hasFocus);
  }

  void _onSearchChanged(String raw) {
    final c = widget.controller;
    c.setSearchQuery(raw);
    _userSearchDebounce?.cancel();
    _globalMsgSearchDebounce?.cancel();
    final trimmed = raw.trim();
    final cleaned = trimmed.replaceFirst(RegExp(r'^@+'), '');
    if (cleaned.length < 2) {
      unawaited(c.searchUsersDirectory(''));
    } else {
      _userSearchDebounce = Timer(const Duration(milliseconds: 240), () {
        if (mounted) unawaited(c.searchUsersDirectory(raw));
      });
    }
    if (trimmed.length < 2) {
      c.clearGlobalSearch();
    } else {
      _globalMsgSearchDebounce = Timer(const Duration(milliseconds: 180), () {
        if (mounted) unawaited(c.searchGlobalMessages(trimmed));
      });
    }
  }

  void _clearSearch({bool unfocus = false}) {
    _searchCtrl.clear();
    _onSearchChanged('');
    if (unfocus) {
      _searchFocusNode.unfocus();
      if (_showInlineSearch) {
        setState(() => _showInlineSearch = false);
      }
    }
  }

  void _toggleInlineSearch() {
    MobileHaptics.tap();
    if (_showInlineSearch) {
      _clearSearch(unfocus: true);
    } else {
      setState(() => _showInlineSearch = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocusNode.requestFocus();
      });
    }
  }

  Future<void> _openGlobalUserDm(UserDirectoryEntry user) async {
    if (_isOpeningDm) return;
    _isOpeningDm = true;
    MobileHaptics.tap();
    final c = widget.controller;
    try {
      final dmId = await c.matrixService.createDm(user.userId);
      if (!mounted) return;
      _clearSearch(unfocus: true);
      await c.selectRoom(dmId);
      if (!mounted) return;
      widget.onSelectRoom(dmId);
    } catch (_) {
      if (!mounted) return;
      final isRtl = c.strings.isRtl;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            isRtl ? 'شروع گفتگو ناموفق بود' : 'Could not start conversation',
          ),
        ),
      );
    } finally {
      _isOpeningDm = false;
    }
  }

  String? _formatTimestamp(int? timestampMs, {required bool isRtl}) {
    if (timestampMs == null) return null;
    return BriskDateFormatter.formatChatListTime(
      timestampMs,
      isPersian: isRtl,
    );
  }

  Future<bool> _confirmAndLeaveOrDecline(RoomSummary room) async {
    final c = widget.controller;
    final s = c.strings;
    final ok = await showBriskDeleteConfirmDialog(
      context,
      title: room.isInvite
          ? (s.isRtl ? 'رد دعوت؟' : 'Decline invite?')
          : (s.isRtl ? 'خروج از گفتگو؟' : 'Leave this chat?'),
      message: room.isInvite
          ? (s.isRtl
              ? 'آیا می‌خواهید دعوت به «${room.displayName}» را رد کنید؟'
              : 'Decline the invite to "${room.displayName}"?')
          : (s.isRtl
              ? 'آیا می‌خواهید از «${room.displayName}» خارج شوید؟ ممکن است برای پیوستن دوباره نیاز به دعوت جدید داشته باشید.'
              : 'Leave "${room.displayName}"? You may need a new invite to rejoin.'),
      confirmLabel:
          room.isInvite ? s.declineInvite : (s.isRtl ? 'خروج' : 'Leave'),
      cancelLabel: s.cancel,
      destructive: true,
      isRtl: s.isRtl,
    );
    if (!ok) return false;
    if (room.isInvite) {
      await c.declineInvite(room.id);
    } else {
      await c.leaveRoom(room.id);
    }
    return true;
  }

  Future<void> _openNotificationOptions(RoomSummary room) async {
    final c = widget.controller;
    final chosen = await showChatNotificationOptionsSheet(
      context,
      currentRule: c.notificationRuleForRoom(room.id),
      roomName: room.displayName,
      isPersian: c.strings.isRtl,
    );
    if (chosen != null) {
      await c.setChatNotificationRule(room.id, chosen);
    }
  }

  Future<void> _showTrailingActionsSheet(RoomSummary room) async {
    final c = widget.controller;
    final s = c.strings;
    final colors = context.briskColors;
    final notifRule = c.notificationRuleForRoom(room.id);
    final isMuted = c.isMuted(room.id);
    final isMentionsOnly = !isMuted &&
        notifRule.effectiveLevel(DateTime.now()) == ChatNotifyLevel.mentionsOnly;

    MobileHaptics.tap();
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: colors.scrim,
      builder: (sheetCtx) => _RoomActionSheet(
        title: room.displayName,
        isRtl: s.isRtl,
        actions: [
          _SheetAction(
            value: 'mute',
            icon: isMuted
                ? Icons.notifications_off_outlined
                : (isMentionsOnly
                    ? Icons.alternate_email_rounded
                    : Icons.notifications_outlined),
            label: s.isRtl ? 'بی‌صدا / اعلان‌ها' : 'Mute / Notifications',
            color: colors.brandText,
          ),
          if (!room.isAdminRoom)
            _SheetAction(
              value: 'leave',
              icon: room.isInvite ? Icons.close_rounded : Icons.logout_rounded,
              label: room.isInvite
                  ? s.declineInvite
                  : (s.isRtl ? 'خروج از گفتگو' : 'Leave chat'),
              color: colors.statusDangerText,
              isDestructive: true,
            ),
        ],
        cancelLabel: s.cancel,
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'mute') {
      MobileHaptics.selection();
      await _openNotificationOptions(room);
    } else if (action == 'leave') {
      await _confirmAndLeaveOrDecline(room);
    }
  }

  Future<void> _showFullActionsSheet(RoomSummary room) async {
    final c = widget.controller;
    final s = c.strings;
    final colors = context.briskColors;
    final isPinned = c.isRoomPinned(room);
    final notifRule = c.notificationRuleForRoom(room.id);
    final isMuted = c.isMuted(room.id);
    final isMentionsOnly = !isMuted &&
        notifRule.effectiveLevel(DateTime.now()) == ChatNotifyLevel.mentionsOnly;

    MobileHaptics.menuOpen();
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: colors.scrim,
      builder: (sheetCtx) => _RoomActionSheet(
        title: room.displayName,
        isRtl: s.isRtl,
        actions: [
          if (!room.isAdminRoom)
            _SheetAction(
              value: 'pin',
              icon: isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              label: isPinned ? s.unpin : s.pin,
              color: colors.brandText,
            ),
          _SheetAction(
            value: (room.unreadCount > 0 || room.isMarkedUnread)
                ? 'read'
                : 'unread',
            icon: (room.unreadCount > 0 || room.isMarkedUnread)
                ? Icons.done_all_rounded
                : Icons.mark_chat_unread_outlined,
            label: (room.unreadCount > 0 || room.isMarkedUnread)
                ? (s.isRtl ? 'علامت به عنوان خوانده‌شده' : 'Mark as read')
                : (s.isRtl ? 'علامت به عنوان خوانده‌نشده' : 'Mark as unread'),
            color: colors.glacierAccent,
          ),
          if (!room.isAdminRoom && !room.isInvite)
            _SheetAction(
              value: 'archive',
              icon: room.isArchived
                  ? LucideIcons.archiveRestore
                  : LucideIcons.archive,
              label: room.isArchived
                  ? (s.isRtl ? 'خارج کردن از بایگانی' : 'Unarchive')
                  : (s.isRtl ? 'بایگانی' : 'Archive'),
              color: colors.textSecondary,
            ),
          _SheetAction(
            value: 'mute',
            icon: isMuted
                ? Icons.notifications_off_outlined
                : (isMentionsOnly
                    ? Icons.alternate_email_rounded
                    : Icons.notifications_outlined),
            label: s.isRtl ? 'بی‌صدا / اعلان‌ها' : 'Mute / Notifications',
            color: colors.statusWarning,
          ),
          _SheetAction(
            value: 'copy',
            icon: Icons.copy_rounded,
            label: s.isRtl ? 'کپی شناسه گفتگو' : 'Copy ID / Alias',
            color: colors.textSecondary,
          ),
          if (!room.isAdminRoom)
            _SheetAction(
              value: 'leave',
              icon: room.isInvite ? Icons.close_rounded : Icons.logout_rounded,
              label: room.isInvite
                  ? s.declineInvite
                  : (s.isRtl ? 'خروج از گفتگو' : 'Leave chat'),
              color: colors.statusDangerText,
              isDestructive: true,
            ),
        ],
        cancelLabel: s.cancel,
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'pin':
        MobileHaptics.selection();
        await c.togglePinRoom(room.id);
      case 'read':
        MobileHaptics.selection();
        if (room.unreadCount > 0) {
          await c.markRoomRead(room.id);
        } else {
          await c.toggleMarkRoomUnread(room.id);
        }
      case 'unread':
        MobileHaptics.selection();
        await c.toggleMarkRoomUnread(room.id);
      case 'archive':
        MobileHaptics.selection();
        await c.toggleArchiveRoom(room.id);
      case 'mute':
        MobileHaptics.selection();
        await _openNotificationOptions(room);
      case 'copy':
        await Clipboard.setData(
          ClipboardData(text: room.canonicalAlias ?? room.id),
        );
        MobileHaptics.tap();
      case 'leave':
        await _confirmAndLeaveOrDecline(room);
    }
  }

  List<ChatFolder> _foldersFor(AppController c) => [
        ChatFolder.all,
        ChatFolder.unread,
        ChatFolder.dms,
        ChatFolder.groups,
        if (c.hasAdminRoom) ChatFolder.admin,
        if (c.hasArchivedRooms || c.activeFolder == ChatFolder.archived)
          ChatFolder.archived,
      ];

  String _folderLabel(ChatFolder folder, AppStrings s) => switch (folder) {
        ChatFolder.all => s.isRtl ? 'همه' : 'All',
        ChatFolder.dms => s.isRtl ? 'شخصی' : 'Direct',
        ChatFolder.unread => s.isRtl ? 'خوانده‌نشده' : 'Unread',
        ChatFolder.groups => s.isRtl ? 'گروه‌ها' : 'Groups',
        ChatFolder.admin => s.isRtl ? 'ادمین' : 'Admin',
        ChatFolder.archived => s.isRtl ? 'بایگانی' : 'Archived',
      };

  Future<void> _openCustomFolderEditor([CustomChatFolder? existing]) async {
    final c = widget.controller;
    final result = await showCustomFolderDialog(
      context,
      existingFolder: existing,
      availableRooms:
          c.allRooms.where((r) => !r.isArchived).toList(growable: false),
      isPersian: c.strings.isRtl,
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

  bool _shouldShowSavedMessages(AppController c) {
    if (c.activeFolder != ChatFolder.all || c.activeCustomFolderId != null) {
      return false;
    }
    final q = c.searchQuery.trim().toLowerCase();
    if (q.isEmpty) return true;
    return 'saved messages پیام‌های ذخیره‌شده ذخیره'.contains(q);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller.roomsNotifier,
      builder: (context, _) {
        final c = widget.controller;
        final s = c.strings;
        final isPersian = s.isRtl;
        final colors = context.briskColors;
        final topPad = MediaQuery.paddingOf(context).top;
        final bottomInset = MediaQuery.paddingOf(context).bottom +
            BriskSpacing.bottomNavHeight +
            BriskSpacing.sp16;
        final rooms = c.filteredRooms;
        final showSavedRow = _shouldShowSavedMessages(c);
        final query = c.searchQuery.trim();
        final showGlobalSearch = query.length >= 2 &&
            (c.isSearchingUsers || c.userSearchResults.isNotEmpty);
        final showMessageSearch = query.length >= 2 &&
            (c.isSearchingGlobalMessages || c.globalSearchHits.isNotEmpty);
        final folders = _foldersFor(c);
        final isUpdating =
            c.isUpdating || c.syncState == SyncConnectionState.connecting;
        final searchExpanded =
            _showInlineSearch || _isSearchFocused || query.isNotEmpty;
        final reducedMotion = MediaQuery.disableAnimationsOf(context);
        final animate = c.animationsEnabled && !reducedMotion;
        final pinnedRooms = <RoomSummary>[];
        final regularRooms = <RoomSummary>[];
        for (final r in rooms) {
          if (c.isRoomPinned(r) || r.isAdminRoom) {
            pinnedRooms.add(r);
          } else {
            regularRooms.add(r);
          }
        }
        final hasPinnedBlock = showSavedRow || pinnedRooms.isNotEmpty;
        final showPinnedDivider =
            query.isEmpty && hasPinnedBlock && regularRooms.isNotEmpty;
        final regularHasInvites = regularRooms.any((r) => r.isInvite);
        final isInitialLoading = rooms.isEmpty &&
            !showSavedRow &&
            !showGlobalSearch &&
            !showMessageSearch &&
            query.isEmpty &&
            isUpdating;

        Widget buildRoomRowForList(
          BuildContext context,
          List<RoomSummary> source,
          int index,
        ) {
          final room = source[index];
          final isPinned = c.isRoomPinned(room);
          final notifRule = c.notificationRuleForRoom(room.id);
          final isMuted = c.isMuted(room.id);
          final peerUid = room.isDirect ? c.directPeerUserId(room) : null;
          final peerOnline =
              peerUid != null && c.presenceStore.isUserOnline(peerUid);
          final typingText = c.typingLabelForRoom(room.id, shortForm: true);
          final outgoingStatus = _outgoingStatusIfKnown(c, room.id);
          final draftText = c.draftFor(room.id).trim();

          return RepaintBoundary(
            key: ValueKey('mobile-chat-${c.session?.userId ?? ''}-${room.id}'),
            child: _SwipeableChatRow(
              room: room,
              isPinned: isPinned,
              isMuted: isMuted,
              notificationRule: notifRule,
              isOnline: peerOnline,
              isRtl: isPersian,
              animate: animate,
              avatarColor: BriskAvatarHelper.toneFor(
                peerUid ?? room.avatarColorSeed,
                colors,
              ),
              avatarBytes: c.cachedAvatarBytes(room.avatarUrl),
              avatarLoader: room.avatarUrl != null
                  ? () => c.getAvatarBytes(room.avatarUrl!)
                  : null,
              typingText: typingText,
              draftText: draftText.isNotEmpty ? draftText : null,
              outgoingStatus: outgoingStatus,
              timeText: _formatTimestamp(room.lastTimestampMs, isRtl: isPersian),
              inviteBadge: s.inviteBadge,
              adminBadge: s.adminBadge,
              acceptLabel: s.acceptInvite,
              declineLabel: s.declineInvite,
              onTap: () {
                MobileHaptics.tap();
                widget.onSelectRoom(room.id);
              },
              onAcceptInvite: () {
                MobileHaptics.selection();
                unawaited(c.acceptInvite(room.id));
              },
              onDeclineInvite: () {
                MobileHaptics.selection();
                unawaited(c.declineInvite(room.id));
              },
              onLongPress: () => _showFullActionsSheet(room),
              onLeadingSwipe: () async {
                MobileHaptics.selection();
                if (room.unreadCount > 0) {
                  await c.markRoomRead(room.id);
                } else if (!room.isAdminRoom) {
                  await c.togglePinRoom(room.id);
                }
              },
              onTrailingSwipe: () async {
                if (room.isAdminRoom) {
                  MobileHaptics.selection();
                  await _openNotificationOptions(room);
                } else {
                  await _showTrailingActionsSheet(room);
                }
              },
            ),
          );
        }

        return Directionality(
          textDirection: s.direction,
          child: ColoredBox(
            color: colors.surface1,
            child: Stack(
              children: [
                CustomScrollView(
                  controller: _scrollCtrl,
                  cacheExtent: 600,
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    // Reserves space beneath the solid top header bar.
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: topPad + _topBarContentHeight + 4,
                      ),
                    ),
                    // Inline search bar (toggled from header search icon).
                    if (searchExpanded)
                      SliverToBoxAdapter(
                        child: RepaintBoundary(
                          child: _SearchBarRow(
                            controller: _searchCtrl,
                            focusNode: _searchFocusNode,
                            hintText: isPersian
                                ? 'جستجوی گفتگو یا @کاربر'
                                : 'Search chats or @user',
                            cancelLabel: s.cancel,
                            isFocused: _isSearchFocused || _showInlineSearch,
                            hasQuery: query.isNotEmpty,
                            isPersian: isPersian,
                            animate: animate,
                            onChanged: _onSearchChanged,
                            onClear: () => _clearSearch(unfocus: false),
                            onCancel: () => _clearSearch(unfocus: true),
                          ),
                        ),
                      ),
                    // Horizontal scrollable preview-style filter pills.
                    SliverToBoxAdapter(
                      child: _FolderChipsBar(
                        folders: folders,
                        activeFolder: c.activeFolder,
                        customFolders: c.customFolders,
                        activeCustomFolderId: c.activeCustomFolderId,
                        labelBuilder: (f) => _folderLabel(f, s),
                        unreadBuilder: c.unreadCountForFolder,
                        isPersian: isPersian,
                        animate: animate,
                        onSelect: (folder) {
                          MobileHaptics.selection();
                          c.setFolder(folder);
                        },
                        onSelectCustomFolder: (id) {
                          MobileHaptics.selection();
                          c.selectCustomFolder(id);
                        },
                        onEditCustomFolder: (folder) {
                          MobileHaptics.selection();
                          unawaited(_openCustomFolderEditor(folder));
                        },
                        onCreateCustomFolder: () {
                          MobileHaptics.tap();
                          unawaited(_openCustomFolderEditor());
                        },
                      ),
                    ),
                    // Crisp 1px bottom hairline under filter bar.
                    SliverToBoxAdapter(
                      child: Divider(
                        height: 1,
                        thickness: 1,
                        color: colors.borderSubtle,
                      ),
                    ),
                    // Connectivity banner ONLY when offline or stalled error (>8s).
                    if (c.isSyncErrorBannerVisible)
                      SliverToBoxAdapter(
                        child: BriskStatusBanner(
                          message: s.friendlySyncError(c.syncError),
                          variant: BriskStatusBannerVariant.error,
                          actionLabel: s.retry,
                          onAction: () =>
                              unawaited(c.matrixService.startSync()),
                          isPersian: isPersian,
                        ),
                      )
                    else if (c.syncState == SyncConnectionState.disconnected)
                      SliverToBoxAdapter(
                        child: BriskStatusBanner(
                          message: s.syncOffline,
                          variant: BriskStatusBannerVariant.offline,
                          actionLabel: s.retry,
                          onAction: () =>
                              unawaited(c.matrixService.startSync()),
                          isPersian: isPersian,
                        ),
                      ),
                    // Static loading skeleton when initial sync is empty.
                    if (isInitialLoading)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: BriskChatListSkeleton(
                          semanticsLabel: isPersian
                              ? 'در حال بارگذاری گفتگوها'
                              : 'Loading chats',
                        ),
                      ),
                    // Pinned Saved Messages row at top of All Chats.
                    if (showSavedRow)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: BriskSpacing.sp4),
                          child: (() {
                            final savedRoom = c.savedMessagesRoom;
                            final preview = _savedPreviewText(
                              savedRoom,
                              isRtl: isPersian,
                            );
                            final ts = savedRoom?.lastTimestampMs;
                            return RepaintBoundary(
                              child: _SavedMessagesRow(
                                title: isPersian
                                    ? 'پیام‌های ذخیره‌شده'
                                    : 'Saved Messages',
                                subtitle: preview,
                                itemCount: savedRoom != null ? 1 : 0,
                                timeText: ts != null
                                    ? _formatTimestamp(ts, isRtl: isPersian)
                                    : null,
                                isPersian: isPersian,
                                onTap: () {
                                  MobileHaptics.tap();
                                  widget.onOpenSavedMessages();
                                },
                              ),
                            );
                          })(),
                        ),
                      ),
                    // Empty state when no local chats and no global results.
                    if (!isInitialLoading &&
                        rooms.isEmpty &&
                        !showSavedRow &&
                        !showGlobalSearch &&
                        !showMessageSearch)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Padding(
                          padding: EdgeInsets.only(bottom: bottomInset),
                          child: _EmptyChatsState(
                            hasQuery: query.isNotEmpty,
                            activeFolder: c.activeFolder,
                            strings: s,
                            onClearSearch: () => _clearSearch(unfocus: true),
                            onNewChat: widget.onOpenNewChat,
                          ),
                        ),
                      ),
                    // Pinned chat rows.
                    if (pinnedRooms.isNotEmpty)
                      SliverFixedExtentList.builder(
                        itemExtent: _rowExtent,
                        addRepaintBoundaries: false,
                        itemCount: pinnedRooms.length,
                        itemBuilder: (ctx, idx) =>
                            buildRoomRowForList(ctx, pinnedRooms, idx),
                      ),
                    // Crisp 1px divider separating pinned from regular rows (no text headers).
                    if (showPinnedDivider)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: BriskSpacing.sp16,
                            vertical: BriskSpacing.sp4,
                          ),
                          child: Divider(
                            height: 1,
                            thickness: 1,
                            color: colors.borderSubtle,
                          ),
                        ),
                      ),
                    // Regular chat rows (O(1) fixed extent unless inline invite cards exist).
                    if (regularRooms.isNotEmpty)
                      regularHasInvites
                          ? SliverList.builder(
                              addRepaintBoundaries: false,
                              itemCount: regularRooms.length,
                              itemBuilder: (ctx, idx) =>
                                  buildRoomRowForList(ctx, regularRooms, idx),
                            )
                          : SliverFixedExtentList.builder(
                              itemExtent: _rowExtent,
                              addRepaintBoundaries: false,
                              itemCount: regularRooms.length,
                              itemBuilder: (ctx, idx) =>
                                  buildRoomRowForList(ctx, regularRooms, idx),
                            ),
                    // Encrypted FTS5 global message search results.
                    if (showMessageSearch) ...[
                      SliverToBoxAdapter(
                        child: BriskSectionHeader(
                          title: isPersian ? 'پیام‌ها' : 'Messages',
                          isPersian: isPersian,
                          trailing: c.isSearchingGlobalMessages
                              ? SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: colors.brandPrimary,
                                  ),
                                )
                              : (c.globalSearchHits.isNotEmpty
                                  ? Text(
                                      BriskDigits.localize(
                                        '${c.globalSearchHits.length}',
                                        isPersian: isPersian,
                                      ),
                                      style: BriskType.micro(
                                        isPersian: isPersian,
                                        color: colors.textMuted,
                                        weight: FontWeight.w600,
                                        tabular: true,
                                      ),
                                    )
                                  : null),
                        ),
                      ),
                      if (c.isSearchingGlobalMessages &&
                          c.globalSearchHits.isEmpty)
                        const SliverToBoxAdapter(
                          child: SizedBox(
                            height: 140,
                            child: BriskChatListSkeleton(itemCount: 2),
                          ),
                        )
                      else
                        SliverList.builder(
                          addRepaintBoundaries: false,
                          itemCount: c.globalSearchHits.length,
                          itemBuilder: (context, index) {
                            final hit = c.globalSearchHits[index];
                            final roomName = c.roomDisplayNameFor(hit.roomId);
                            final timeText =
                                _formatTimestamp(
                                  hit.timestampMs,
                                  isRtl: isPersian,
                                ) ??
                                '';
                            return RepaintBoundary(
                              child: _MobileGlobalMessageHitRow(
                                key: ValueKey<String>(
                                  'mobile-global-msg-hit-${hit.roomId}-${hit.eventId}',
                                ),
                                hit: hit,
                                roomName: roomName,
                                timeText: timeText,
                                isPersian: isPersian,
                                onTap: () {
                                  MobileHaptics.tap();
                                  widget.onSelectRoom(hit.roomId);
                                  unawaited(c.openSearchHit(hit));
                                },
                              ),
                            );
                          },
                        ),
                    ],
                    // Global user directory search results.
                    if (showGlobalSearch) ...[
                      SliverToBoxAdapter(
                        child: BriskSectionHeader(
                          title: isPersian
                              ? 'جستجوی سراسری کاربران'
                              : 'Global search',
                          isPersian: isPersian,
                          trailing: c.isSearchingUsers
                              ? SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: colors.brandPrimary,
                                  ),
                                )
                              : null,
                        ),
                      ),
                      if (c.isSearchingUsers && c.userSearchResults.isEmpty)
                        const SliverToBoxAdapter(
                          child: SizedBox(
                            height: 140,
                            child: BriskChatListSkeleton(itemCount: 2),
                          ),
                        )
                      else
                        SliverFixedExtentList.builder(
                          itemExtent: _globalUserRowHeight,
                          addRepaintBoundaries: false,
                          itemCount: c.userSearchResults.length,
                          itemBuilder: (context, index) {
                            final user = c.userSearchResults[index];
                            return RepaintBoundary(
                              child: _GlobalUserRow(
                                user: user,
                                avatarColor: BriskAvatarHelper.toneFor(
                                  user.userId,
                                  colors,
                                ),
                                avatarBytes:
                                    c.cachedAvatarBytes(user.avatarUrl),
                                avatarLoader: user.avatarUrl != null
                                    ? () => c.getAvatarBytes(user.avatarUrl!)
                                    : null,
                                isOnline:
                                    c.presenceStore.isUserOnline(user.userId),
                                isPersian: isPersian,
                                onTap: () => _openGlobalUserDm(user),
                              ),
                            );
                          },
                        ),
                    ],
                    // Bottom breathing space above the docked bottom tab bar.
                    SliverToBoxAdapter(
                      child: SizedBox(height: bottomInset),
                    ),
                  ],
                ),
                // Solid tonal pinned top bar (zero blur).
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: RepaintBoundary(
                    child: ValueListenableBuilder<double>(
                      valueListenable: _scrollOffset,
                      builder: (context, offset, _) {
                        final progress =
                            (offset / _collapseDistance).clamp(0.0, 1.0);
                        return _MobileTopBar(
                          topPadding: topPad,
                          contentHeight: _topBarContentHeight,
                          collapseProgress: progress,
                          title: s.appName,
                          searchActive: searchExpanded,
                          controller: c,
                          onTapSearch: _toggleInlineSearch,
                          onTapQr: widget.onOpenQr ??
                              () => showQrContactDialog(
                                    context,
                                    c,
                                    onChatOpened: widget.onSelectRoom,
                                  ),
                          onTapCompose: widget.onOpenNewChat,
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Returns the latest outgoing delivery status when accurately known from
  /// the currently loaded active room timeline (never fabricates ticks).
  DeliveryStatus? _outgoingStatusIfKnown(AppController c, String roomId) {
    if (c.selectedRoomId != roomId) return null;
    final msgs = c.currentMessages;
    if (msgs.isEmpty) return null;
    final last = msgs.last;
    return last.isOwn ? last.deliveryStatus : null;
  }

  String _savedPreviewText(
    RoomSummary? savedRoom, {
    required bool isRtl,
  }) {
    final text = savedRoom?.lastMessage.replaceAll('\n', ' ').trim() ?? '';
    if (text.isNotEmpty) return text;
    return isRtl
        ? 'یادداشت‌ها و پیام‌های رمزنگاری‌شده'
        : 'Encrypted notes & saved items';
  }
}

class _MobileTopBar extends StatelessWidget {
  const _MobileTopBar({
    required this.topPadding,
    required this.contentHeight,
    required this.collapseProgress,
    required this.title,
    required this.searchActive,
    required this.controller,
    required this.onTapSearch,
    required this.onTapQr,
    required this.onTapCompose,
  });

  final double topPadding;
  final double contentHeight;
  final double collapseProgress;
  final String title;
  final bool searchActive;
  final AppController controller;
  final VoidCallback onTapSearch;
  final VoidCallback onTapQr;
  final VoidCallback onTapCompose;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final isPersian = controller.strings.isRtl;

    return Container(
      height: topPadding + contentHeight,
      padding: EdgeInsets.only(top: topPadding),
      decoration: BoxDecoration(
        color: c.surface1,
        border: Border(
          bottom: BorderSide(
            color: collapseProgress > 0.02
                ? c.borderSubtle.withValues(alpha: collapseProgress)
                : Colors.transparent,
            width: 1.0,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
          BriskSpacing.sp16,
          0,
          BriskSpacing.sp12,
          0,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Semantics(
              label: title,
              image: true,
              excludeSemantics: true,
              child: Image.asset(
                'assets/logo/brisk_logo.png',
                width: 28,
                height: 28,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => Icon(
                  LucideIcons.messageSquare,
                  size: 22,
                  color: c.brandPrimary,
                ),
              ),
            ),
            const SizedBox(width: BriskSpacing.sp8),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BriskType.pageTitle(
                  isPersian: isPersian,
                  color: c.textPrimary,
                  weight: FontWeight.w700,
                ).copyWith(fontSize: 20),
              ),
            ),
            ListenableBuilder(
              listenable: controller.appLockService,
              builder: (context, _) {
                if (!controller.appLockService.isEnabled) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsetsDirectional.only(
                    end: BriskSpacing.sp4,
                  ),
                  child: BriskIconButton(
                    tooltip: isPersian ? 'قفل برنامه' : 'Lock Brisk',
                    color: c.textSecondary,
                    onPressed: () {
                      MobileHaptics.impact();
                      controller.appLockService.lockNow();
                    },
                    icon: const Icon(LucideIcons.lock, size: 19),
                  ),
                );
              },
            ),
            _MobileSquareHeaderButton(
              tooltip: isPersian ? 'کد QR و اسکن' : 'My QR & Scan',
              icon: LucideIcons.qrCode,
              filled: false,
              onPressed: () {
                MobileHaptics.tap();
                onTapQr();
              },
            ),
            const SizedBox(width: BriskSpacing.sp8),
            _MobileSquareHeaderButton(
              tooltip: isPersian ? 'جستجو' : 'Search',
              icon: searchActive ? LucideIcons.x : LucideIcons.search,
              filled: false,
              active: searchActive,
              onPressed: onTapSearch,
            ),
            const SizedBox(width: BriskSpacing.sp8),
            _MobileSquareHeaderButton(
              tooltip: isPersian ? 'گفتگوی جدید' : 'New chat',
              icon: LucideIcons.plus,
              filled: true,
              onPressed: () {
                MobileHaptics.tap();
                onTapCompose();
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _MobileSquareHeaderButton extends StatelessWidget {
  const _MobileSquareHeaderButton({
    required this.tooltip,
    required this.icon,
    required this.filled,
    required this.onPressed,
    this.active = false,
  });

  final String tooltip;
  final IconData icon;
  final bool filled;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final bg = filled
        ? c.brandPrimary
        : (active ? c.surfaceSelected : c.surface2);
    final fg = filled
        ? c.brandOnPrimary
        : (active ? c.brandText : c.textPrimary);
    final border = filled
        ? null
        : Border.all(
            color: active ? c.borderSelected : c.borderSubtle,
            width: 1.0,
          );

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: SizedBox(
            width: BriskSpacing.minTouchTarget,
            height: BriskSpacing.minTouchTarget,
            child: Center(
              child: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(10),
                  border: border,
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 19, color: fg),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchBarRow extends StatelessWidget {
  const _SearchBarRow({
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.cancelLabel,
    required this.isFocused,
    required this.hasQuery,
    required this.isPersian,
    required this.animate,
    required this.onChanged,
    required this.onClear,
    required this.onCancel,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final String cancelLabel;
  final bool isFocused;
  final bool hasQuery;
  final bool isPersian;
  final bool animate;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final showCancel = isFocused || hasQuery;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BriskSpacing.sp12,
        0,
        BriskSpacing.sp12,
        BriskSpacing.sp8,
      ),
      child: Row(
        children: [
          Expanded(
            child: BriskSearchField(
              controller: controller,
              focusNode: focusNode,
              hintText: hintText,
              clearTooltip: isPersian ? 'پاک کردن جستجو' : 'Clear search',
              isPersian: isPersian,
              onChanged: onChanged,
              onCleared: onClear,
            ),
          ),
          if (animate)
            AnimatedSize(
              duration: MobileDurations.fast,
              curve: Curves.easeOutCubic,
              alignment: AlignmentDirectional.centerStart,
              child: showCancel
                  ? Padding(
                      padding: const EdgeInsetsDirectional.only(
                        start: BriskSpacing.sp8,
                      ),
                      child: BriskButton(
                        label: cancelLabel,
                        onPressed: onCancel,
                        variant: BriskButtonVariant.ghost,
                        compact: true,
                        isPersian: isPersian,
                      ),
                    )
                  : const SizedBox.shrink(),
            )
          else if (showCancel)
            Padding(
              padding: const EdgeInsetsDirectional.only(
                start: BriskSpacing.sp8,
              ),
              child: BriskButton(
                label: cancelLabel,
                onPressed: onCancel,
                variant: BriskButtonVariant.ghost,
                compact: true,
                isPersian: isPersian,
              ),
            ),
        ],
      ),
    );
  }
}

class _FolderChipsBar extends StatelessWidget {
  const _FolderChipsBar({
    required this.folders,
    required this.activeFolder,
    required this.customFolders,
    required this.activeCustomFolderId,
    required this.labelBuilder,
    required this.unreadBuilder,
    required this.isPersian,
    required this.animate,
    required this.onSelect,
    required this.onSelectCustomFolder,
    required this.onEditCustomFolder,
    required this.onCreateCustomFolder,
  });

  final List<ChatFolder> folders;
  final ChatFolder activeFolder;
  final List<CustomChatFolder> customFolders;
  final String? activeCustomFolderId;
  final String Function(ChatFolder) labelBuilder;
  final int Function(ChatFolder) unreadBuilder;
  final bool isPersian;
  final bool animate;
  final ValueChanged<ChatFolder> onSelect;
  final ValueChanged<String> onSelectCustomFolder;
  final ValueChanged<CustomChatFolder> onEditCustomFolder;
  final VoidCallback onCreateCustomFolder;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final totalCount = folders.length + customFolders.length + 1;
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: BriskSpacing.sp12),
        itemCount: totalCount,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          if (index < folders.length) {
            final folder = folders[index];
            final selected =
                activeCustomFolderId == null && folder == activeFolder;
            final unread = unreadBuilder(folder);
            final showUnreadCount = folder == ChatFolder.unread && unread > 0;
            final baseLabel = labelBuilder(folder);
            final label = showUnreadCount
                ? '$baseLabel ${BriskDigits.localize(unread > 999 ? '999+' : '$unread', isPersian: isPersian)}'
                : baseLabel;

            final bg = selected ? c.brandPrimary : c.surface2;
            final fg = selected ? c.brandOnPrimary : c.textSecondary;

            return Semantics(
              button: true,
              selected: selected,
              label: label,
              excludeSemantics: true,
              child: GestureDetector(
                key: ValueKey<String>('mobile-folder-chip-${folder.name}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelect(folder),
                child: Center(
                  child: AnimatedContainer(
                    duration: BriskMotion.isEnabled(
                      context,
                      settingEnabled: animate,
                    )
                        ? const Duration(milliseconds: 150)
                        : Duration.zero,
                    curve: BriskCurves.easeOut,
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BriskRadius.full,
                      border: selected
                          ? null
                          : Border.all(color: c.borderSubtle, width: 1.0),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: BriskType.labelStrong(
                        isPersian: isPersian,
                        color: fg,
                        weight: selected ? FontWeight.w600 : FontWeight.w500,
                        tabular: true,
                      ),
                    ),
                  ),
                ),
              ),
            );
          }

          final customIdx = index - folders.length;
          if (customIdx < customFolders.length) {
            final cf = customFolders[customIdx];
            final selected = activeCustomFolderId == cf.id;
            final bg = selected ? c.brandPrimary : c.surface2;
            final fg = selected ? c.brandOnPrimary : c.textSecondary;
            return Semantics(
              button: true,
              selected: selected,
              label: cf.name,
              excludeSemantics: true,
              child: GestureDetector(
                key: ValueKey<String>('mobile-custom-folder-chip-${cf.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelectCustomFolder(cf.id),
                onLongPress: () => onEditCustomFolder(cf),
                child: Center(
                  child: AnimatedContainer(
                    duration: BriskMotion.isEnabled(
                      context,
                      settingEnabled: animate,
                    )
                        ? const Duration(milliseconds: 150)
                        : Duration.zero,
                    curve: BriskCurves.easeOut,
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BriskRadius.full,
                      border: selected
                          ? null
                          : Border.all(color: c.borderSubtle, width: 1.0),
                    ),
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          customFolderIconForKey(cf.iconKey),
                          size: 13,
                          color: fg,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          cf.name,
                          maxLines: 1,
                          softWrap: false,
                          style: BriskType.labelStrong(
                            isPersian: isPersian,
                            color: fg,
                            weight:
                                selected ? FontWeight.w600 : FontWeight.w500,
                            tabular: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }

          final addLabel = isPersian ? 'پوشه جدید' : 'New folder';
          return Semantics(
            button: true,
            label: addLabel,
            excludeSemantics: true,
            child: GestureDetector(
              key: const ValueKey<String>('mobile-chat-list-add-folder-chip'),
              behavior: HitTestBehavior.opaque,
              onTap: onCreateCustomFolder,
              child: Center(
                child: Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  decoration: BoxDecoration(
                    color: c.surface2,
                    borderRadius: BriskRadius.full,
                    border: Border.all(color: c.borderSubtle, width: 1.0),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '+',
                    style: BriskType.labelStrong(
                      isPersian: isPersian,
                      color: c.textSecondary,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SavedMessagesRow extends StatelessWidget {
  const _SavedMessagesRow({
    required this.title,
    required this.subtitle,
    required this.itemCount,
    required this.timeText,
    required this.isPersian,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final int itemCount;
  final String? timeText;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final previewDir = BidiDetector.detect(subtitle);
    final previewIsPersian = previewDir == TextDirection.rtl;

    return Semantics(
      button: true,
      label: title,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Material(
          color: c.surface1,
          borderRadius: BriskRadius.md,
          child: InkWell(
            onTap: onTap,
            borderRadius: BriskRadius.md,
            highlightColor: c.surfaceHover,
            splashColor: c.surfaceHover,
            child: SizedBox(
              height: BriskSpacing.chatRowHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: BriskSpacing.sp12,
                ),
                child: Row(
                  children: [
                    BriskAvatar(
                      size: 44,
                      color: c.brandPrimary,
                      borderColor: Colors.transparent,
                      child: Icon(
                        LucideIcons.bookmark,
                        color: c.brandOnPrimary,
                        size: 20,
                      ),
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
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: BriskType.sectionTitle(
                                    isPersian: isPersian,
                                    color: c.textPrimary,
                                  ),
                                ),
                              ),
                              if (timeText != null) ...[
                                const SizedBox(width: BriskSpacing.sp8),
                                Text(
                                  timeText!,
                                  style: BriskType.micro(
                                    color: c.textMuted,
                                    tabular: true,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Expanded(
                                child: Directionality(
                                  textDirection: previewDir,
                                  child: BriskEmojiText(
                                    subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: BriskType.bodyCompact(
                                      isPersian: previewIsPersian,
                                      color: c.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                              if (itemCount > 0) ...[
                                const SizedBox(width: BriskSpacing.sp8),
                                Text(
                                  BriskDigits.localize(
                                    '$itemCount',
                                    isPersian: isPersian,
                                  ),
                                  style: BriskType.micro(
                                    isPersian: isPersian,
                                    color: c.textMuted,
                                    weight: FontWeight.w600,
                                    tabular: true,
                                  ),
                                ),
                              ],
                              const SizedBox(width: BriskSpacing.sp4),
                              BriskPinIndicator(
                                semanticsLabel: isPersian ? 'پین‌شده' : 'Pinned',
                              ),
                            ],
                          ),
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
    );
  }
}

class _SwipeableChatRow extends StatelessWidget {
  const _SwipeableChatRow({
    required this.room,
    required this.isPinned,
    required this.isMuted,
    this.notificationRule,
    required this.isOnline,
    required this.isRtl,
    required this.animate,
    required this.avatarColor,
    required this.avatarBytes,
    required this.avatarLoader,
    required this.typingText,
    required this.draftText,
    required this.outgoingStatus,
    required this.timeText,
    required this.inviteBadge,
    required this.adminBadge,
    required this.acceptLabel,
    required this.declineLabel,
    required this.onTap,
    required this.onAcceptInvite,
    required this.onDeclineInvite,
    required this.onLongPress,
    required this.onLeadingSwipe,
    required this.onTrailingSwipe,
  });

  final RoomSummary room;
  final bool isPinned;
  final bool isMuted;
  final ChatNotificationRule? notificationRule;
  final bool isOnline;
  final bool isRtl;
  final bool animate;
  final Color avatarColor;
  final Uint8List? avatarBytes;
  final Future<Uint8List?> Function()? avatarLoader;
  final String? typingText;
  final String? draftText;
  final DeliveryStatus? outgoingStatus;
  final String? timeText;
  final String inviteBadge;
  final String adminBadge;
  final String acceptLabel;
  final String declineLabel;
  final VoidCallback onTap;
  final VoidCallback onAcceptInvite;
  final VoidCallback onDeclineInvite;
  final VoidCallback onLongPress;
  final Future<void> Function() onLeadingSwipe;
  final Future<void> Function() onTrailingSwipe;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final canLeading = room.unreadCount > 0 || !room.isAdminRoom;

    return Dismissible(
      key: ValueKey('dismiss-${room.id}'),
      direction: canLeading
          ? DismissDirection.horizontal
          : DismissDirection.endToStart,
      dismissThresholds: const {
        DismissDirection.startToEnd: 0.28,
        DismissDirection.endToStart: 0.28,
      },
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          await onLeadingSwipe();
        } else {
          await onTrailingSwipe();
        }
        return false;
      },
      background: _SwipeBackground(
        isLeading: true,
        backgroundColor:
            room.unreadCount > 0 ? c.statusOnline : c.brandPrimary,
        foregroundColor: c.brandOnPrimary,
        actions: [
          if (room.unreadCount > 0)
            _SwipePillInfo(
              icon: Icons.done_all_rounded,
              label: isRtl ? 'خوانده' : 'Read',
            )
          else if (!room.isAdminRoom)
            _SwipePillInfo(
              icon: isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              label: isPinned
                  ? (isRtl ? 'برداشتن' : 'Unpin')
                  : (isRtl ? 'سنجاق' : 'Pin'),
            ),
        ],
      ),
      secondaryBackground: _SwipeBackground(
        isLeading: false,
        backgroundColor: room.isAdminRoom ? c.statusWarning : c.statusDanger,
        foregroundColor: c.brandOnPrimary,
        actions: [
          _SwipePillInfo(
            icon: isMuted
                ? Icons.notifications_active_outlined
                : Icons.notifications_off_outlined,
            label: isMuted
                ? (isRtl ? 'باصدا' : 'Unmute')
                : (isRtl ? 'بی‌صدا' : 'Mute'),
          ),
          if (!room.isAdminRoom)
            _SwipePillInfo(
              icon: room.isInvite ? Icons.close_rounded : Icons.logout_rounded,
              label: room.isInvite
                  ? (isRtl ? 'رد' : 'Decline')
                  : (isRtl ? 'خروج' : 'Leave'),
            ),
        ],
      ),
      child: room.isInvite
          ? _buildInviteCard(context, c)
          : _buildStandardRow(context, c),
    );
  }

  Widget _buildInviteCard(BuildContext context, BriskColors c) {
    final nameIsPersian =
        BidiDetector.detect(room.displayName) == TextDirection.rtl;
    final caption = isRtl
        ? 'شما را به این گفتگو دعوت کرده است'
        : 'Invited you to join';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Material(
        color: c.surfaceSelected,
        shape: RoundedRectangleBorder(
          borderRadius: BriskRadius.md,
          side: BorderSide(color: c.borderSelected, width: 1.0),
        ),
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BriskRadius.md,
          child: Padding(
            padding: const EdgeInsets.all(BriskSpacing.sp12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    BriskAvatar(
                      initials: room.initials,
                      color: avatarColor,
                      size: 44,
                      statusRingColor: c.surfaceSelected,
                      imageBytes: avatarBytes,
                      imageKey: room.avatarUrl,
                      imageLoader: avatarLoader,
                    ),
                    const SizedBox(width: BriskSpacing.sp12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            room.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BriskType.sectionTitle(
                              isPersian: nameIsPersian,
                              color: c.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            caption,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BriskType.caption(
                              isPersian: isRtl,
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
                        label: acceptLabel,
                        onPressed: onAcceptInvite,
                        variant: BriskButtonVariant.primary,
                        expand: true,
                        isPersian: isRtl,
                      ),
                    ),
                    const SizedBox(width: BriskSpacing.sp8),
                    Expanded(
                      child: BriskButton(
                        label: declineLabel,
                        onPressed: onDeclineInvite,
                        variant: BriskButtonVariant.secondary,
                        expand: true,
                        isPersian: isRtl,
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

  Widget _buildStandardRow(BuildContext context, BriskColors c) {
    final nameIsPersian =
        BidiDetector.detect(room.displayName) == TextDirection.rtl;
    final previewSource =
        (draftText != null && draftText!.isNotEmpty) ? draftText! : room.lastMessage;
    final previewDir = BidiDetector.detect(previewSource);
    final previewIsPersian = previewDir == TextDirection.rtl;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: c.surface1,
        borderRadius: BriskRadius.md,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BriskRadius.md,
          highlightColor: c.surfaceHover,
          splashColor: c.surfaceHover,
          child: SizedBox(
            height: BriskSpacing.chatRowHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: BriskSpacing.sp12,
              ),
              child: Row(
                children: [
                  BriskAvatar(
                    initials: BriskAvatarHelper.initialsFor(room.displayName),
                    color: avatarColor,
                    size: 44,
                    isOnline: isOnline,
                    statusRingColor: c.surface1,
                    imageBytes: avatarBytes,
                    imageKey: room.avatarUrl,
                    imageLoader: avatarLoader,
                    child: room.isAdminRoom
                        ? Icon(
                            LucideIcons.terminal,
                            color: BriskAvatarHelper.foregroundFor(
                              avatarColor,
                              c,
                            ),
                            size: 19,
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
                                room.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: BriskType.sectionTitle(
                                  isPersian: nameIsPersian,
                                  color: c.textPrimary,
                                ),
                              ),
                            ),
                            if (room.encryptionState !=
                                RoomEncryptionState.encrypted) ...[
                              const SizedBox(width: BriskSpacing.sp4),
                              BriskUnencryptedWarning(
                                state: room.encryptionState,
                                compact: true,
                                isPersian: isRtl,
                              ),
                            ],
                            if (isMuted) ...[
                              const SizedBox(width: BriskSpacing.sp4),
                              () {
                                final rem = notificationRule
                                    ?.remainingMuteDuration(DateTime.now());
                                final icon = Icon(
                                  LucideIcons.bellOff,
                                  size: 13,
                                  color: c.textMuted,
                                );
                                if (rem == null) return icon;
                                return Tooltip(
                                  message: formatRemainingMuteTime(
                                    rem,
                                    isPersian: isRtl,
                                  ),
                                  child: icon,
                                );
                              }(),
                            ] else if (notificationRule
                                    ?.effectiveLevel(DateTime.now()) ==
                                ChatNotifyLevel.mentionsOnly) ...[
                              const SizedBox(width: BriskSpacing.sp4),
                              Tooltip(
                                message: isRtl
                                    ? 'فقط اشاره‌ها (منشن)'
                                    : 'Mentions only',
                                child: Icon(
                                  LucideIcons.atSign,
                                  size: 13,
                                  color: c.textMuted,
                                ),
                              ),
                            ],
                            if (room.isAdminRoom) ...[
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
                                  adminBadge,
                                  style: BriskType.micro(
                                    isPersian: isRtl,
                                    color: c.statusWarning,
                                    weight: FontWeight.w600,
                                    tabular: false,
                                  ),
                                ),
                              ),
                            ],
                            if (timeText != null) ...[
                              const SizedBox(width: BriskSpacing.sp8),
                              Text(
                                timeText!,
                                style: BriskType.micro(
                                  color: c.textMuted,
                                  tabular: true,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Expanded(
                              child: _buildPreview(
                                c: c,
                                previewDir: previewDir,
                                previewIsPersian: previewIsPersian,
                              ),
                            ),
                            if (outgoingStatus != null &&
                                typingText == null &&
                                (draftText == null || draftText!.isEmpty) &&
                                room.unreadCount == 0) ...[
                              const SizedBox(width: BriskSpacing.sp4),
                              BriskDeliveryTick(
                                status: outgoingStatus!,
                                size: 13,
                                color: c.textMuted,
                                readColor: c.glacierAccent,
                                animate: animate,
                              ),
                            ],
                            if (isPinned ||
                                room.unreadCount > 0 ||
                                room.isMarkedUnread) ...[
                              const SizedBox(width: BriskSpacing.sp8),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (isPinned || room.unreadCount > 0)
                                    BriskChatRowTrailingBadges(
                                      isPinned: isPinned,
                                      unreadCount: room.unreadCount,
                                      isMuted: isMuted,
                                      isPersian: isRtl,
                                      pinLabel: isRtl ? 'پین‌شده' : 'Pinned',
                                    ),
                                  if (room.isMarkedUnread &&
                                      room.unreadCount == 0) ...[
                                    if (isPinned) const SizedBox(width: 6),
                                    Semantics(
                                      label: isRtl
                                          ? 'خوانده‌نشده'
                                          : 'Marked unread',
                                      child: Container(
                                        key: ValueKey<String>(
                                          'mobile-marked-unread-dot-${room.id}',
                                        ),
                                        width: 10,
                                        height: 10,
                                        decoration: BoxDecoration(
                                          color: isMuted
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

  Widget _buildPreview({
    required BriskColors c,
    required TextDirection previewDir,
    required bool previewIsPersian,
  }) {
    final uiAlign = isRtl ? TextAlign.right : TextAlign.left;
    if (typingText != null) {
      final typingDir = BidiDetector.detect(typingText!);
      return Row(
        children: [
          BriskTypingDots(
            color: c.glacierAccent,
            dotSize: 3.5,
            spacing: 2.0,
            active: true,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Directionality(
              textDirection: typingDir,
              child: Text(
                typingText!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: uiAlign,
                style: BriskType.bodyCompact(
                  isPersian: typingDir == TextDirection.rtl,
                  color: c.glacierAccent,
                  weight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (draftText != null && draftText!.isNotEmpty) {
      final prefix = isRtl ? 'پیش‌نویس: ' : 'Draft: ';
      return Directionality(
        textDirection: previewDir,
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: prefix,
                style: BriskType.bodyCompact(
                  isPersian: isRtl,
                  color: c.statusWarning,
                  weight: FontWeight.w600,
                ),
              ),
              ...BriskEmojiSpanBuilder.buildSpans(
                draftText!,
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

    final fallback = isRtl ? 'هنوز پیامی نیست' : 'No messages yet';
    final text =
        room.lastMessage.trim().isNotEmpty ? room.lastMessage : fallback;
    final dir = room.lastMessage.trim().isNotEmpty
        ? previewDir
        : (isRtl ? TextDirection.rtl : TextDirection.ltr);

    return Directionality(
      textDirection: dir,
      child: BriskEmojiText(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: uiAlign,
        style: BriskType.bodyCompact(
          isPersian: dir == TextDirection.rtl,
          color: c.textSecondary,
        ),
      ),
    );
  }
}

class _SwipePillInfo {
  const _SwipePillInfo({
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final String label;
}

class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({
    required this.isLeading,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.actions,
  });

  final bool isLeading;
  final Color backgroundColor;
  final Color foregroundColor;
  final List<_SwipePillInfo> actions;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: backgroundColor,
      padding: const EdgeInsets.symmetric(horizontal: BriskSpacing.sp20),
      alignment: isLeading
          ? AlignmentDirectional.centerStart
          : AlignmentDirectional.centerEnd,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < actions.length; i++) ...[
            if (i > 0) const SizedBox(width: 18),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(actions[i].icon, size: 22, color: foregroundColor),
                const SizedBox(height: 3),
                Text(
                  actions[i].label,
                  style: BriskType.micro(
                    color: foregroundColor,
                    weight: FontWeight.w600,
                    tabular: false,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _GlobalUserRow extends StatelessWidget {
  const _GlobalUserRow({
    required this.user,
    required this.avatarColor,
    required this.avatarBytes,
    required this.avatarLoader,
    required this.isOnline,
    required this.isPersian,
    required this.onTap,
  });

  final UserDirectoryEntry user;
  final Color avatarColor;
  final Uint8List? avatarBytes;
  final Future<Uint8List?> Function()? avatarLoader;
  final bool isOnline;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final name = user.bestName;
    final initials = name.trim().isEmpty
        ? '?'
        : String.fromCharCodes(name.trim().runes.take(2)).toUpperCase();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: c.surface1,
        borderRadius: BriskRadius.md,
        child: InkWell(
          onTap: onTap,
          borderRadius: BriskRadius.md,
          highlightColor: c.surfaceHover,
          child: SizedBox(
            height: 60,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: BriskSpacing.sp12,
              ),
              child: Row(
                children: [
                  BriskAvatar(
                    initials: initials,
                    color: avatarColor,
                    size: 42,
                    isOnline: isOnline,
                    statusRingColor: c.surface1,
                    imageBytes: avatarBytes,
                    imageKey: user.avatarUrl,
                    imageLoader: avatarLoader,
                  ),
                  const SizedBox(width: BriskSpacing.sp12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        BriskEmojiText(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.sectionTitle(
                            isPersian: isPersian,
                            color: c.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            user.userId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BriskType.mono(
                              fontSize: 12,
                              color: c.brandText,
                              tabular: false,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chat_bubble_outline_rounded,
                    size: 18,
                    color: c.textMuted,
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

class _EmptyChatsState extends StatelessWidget {
  const _EmptyChatsState({
    required this.hasQuery,
    required this.activeFolder,
    required this.strings,
    required this.onClearSearch,
    required this.onNewChat,
  });

  final bool hasQuery;
  final ChatFolder activeFolder;
  final AppStrings strings;
  final VoidCallback onClearSearch;
  final VoidCallback onNewChat;

  @override
  Widget build(BuildContext context) {
    final isRtl = strings.isRtl;
    final title = hasQuery
        ? (isRtl ? 'نتیجه‌ای پیدا نشد' : 'No matching chats found')
        : switch (activeFolder) {
            ChatFolder.unread =>
              isRtl ? 'همه گفتگوها خوانده شده‌اند' : 'You are all caught up',
            ChatFolder.dms =>
              isRtl ? 'هنوز گفتگوی شخصی ندارید' : 'No direct chats yet',
            ChatFolder.groups =>
              isRtl ? 'هنوز گروهی ندارید' : 'No group chats yet',
            ChatFolder.archived =>
              isRtl ? 'هیچ گفتگوی بایگانی‌شده‌ای ندارید' : 'No archived chats',
            _ => strings.noChats,
          };

    return BriskEmptyState(
      icon: hasQuery
          ? Icons.search_off_rounded
          : (activeFolder == ChatFolder.unread
              ? Icons.mark_chat_read_outlined
              : Icons.chat_bubble_outline_rounded),
      title: title,
      actionLabel: hasQuery
          ? (isRtl ? 'پاک کردن جستجو' : 'Clear search')
          : (isRtl ? 'شروع گفتگوی جدید' : 'Start a new chat'),
      onAction: hasQuery ? onClearSearch : onNewChat,
      isPersian: isRtl,
    );
  }
}

class _SheetAction {
  const _SheetAction({
    required this.value,
    required this.icon,
    required this.label,
    required this.color,
    this.isDestructive = false,
  });

  final String value;
  final IconData icon;
  final String label;
  final Color color;
  final bool isDestructive;
}

class _RoomActionSheet extends StatelessWidget {
  const _RoomActionSheet({
    required this.title,
    required this.isRtl,
    required this.actions,
    required this.cancelLabel,
  });

  final String title;
  final bool isRtl;
  final List<_SheetAction> actions;
  final String cancelLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            BriskSpacing.sp12,
            0,
            BriskSpacing.sp12,
            bottomPad + BriskSpacing.sp12,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
            Container(
              decoration: BoxDecoration(
                color: c.elevated,
                borderRadius: BriskRadius.lg,
                boxShadow: BriskElevation.floating(brightness),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      BriskSpacing.sp16,
                      BriskSpacing.sp12,
                      BriskSpacing.sp16,
                      BriskSpacing.sp12,
                    ),
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.caption(
                        isPersian: isRtl,
                        color: c.textMuted,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Divider(height: 1, thickness: 1, color: c.borderSubtle),
                  for (var i = 0; i < actions.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        thickness: 1,
                        indent: 48,
                        color: c.borderSubtle,
                      ),
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () =>
                            Navigator.of(context).pop(actions[i].value),
                        highlightColor: c.surfaceHover,
                        child: Container(
                          constraints: const BoxConstraints(
                            minHeight: BriskSpacing.preferredTouchTarget,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: BriskSpacing.sp16,
                            vertical: BriskSpacing.sp12,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                actions[i].icon,
                                size: 20,
                                color: actions[i].color,
                              ),
                              const SizedBox(width: BriskSpacing.sp12),
                              Expanded(
                                child: Text(
                                  actions[i].label,
                                  style: BriskType.body(
                                    isPersian: isRtl,
                                    color: actions[i].isDestructive
                                        ? actions[i].color
                                        : c.textPrimary,
                                    weight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: BriskSpacing.sp8),
            Container(
              decoration: BoxDecoration(
                color: c.elevated,
                borderRadius: BriskRadius.lg,
                boxShadow: BriskElevation.floating(brightness),
              ),
              clipBehavior: Clip.antiAlias,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => Navigator.of(context).pop(),
                  highlightColor: c.surfaceHover,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 52),
                    alignment: Alignment.center,
                    child: Text(
                      cancelLabel,
                      style: BriskType.labelStrong(
                        isPersian: isRtl,
                        color: c.brandText,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}

class _MobileGlobalMessageHitRow extends StatelessWidget {
  const _MobileGlobalMessageHitRow({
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
        horizontal: BriskSpacing.sp12,
        vertical: 3,
      ),
      child: Material(
        color: c.surface1,
        borderRadius: BriskRadius.md,
        child: InkWell(
          borderRadius: BriskRadius.md,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: BriskSpacing.sp12,
              vertical: BriskSpacing.sp8,
            ),
            decoration: BoxDecoration(
              borderRadius: BriskRadius.md,
              border: Border.all(color: c.borderSubtle, width: 1.0),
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
                        constraints: const BoxConstraints(maxWidth: 130),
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
                    if (localizedTime.isNotEmpty) ...[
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

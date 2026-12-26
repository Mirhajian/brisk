import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../core/localization.dart';
import '../../core/text_direction.dart';
import '../../core/theme.dart';
import '../../services/matrix_service.dart';
import '../../services/models.dart';
import '../../services/saved_messages_store.dart';
import '../../state/app_controller.dart';
import '../widgets/brisk_confirm_dialog.dart';
import '../widgets/brisk_icons.dart';
import 'mobile_motion.dart';

/// Mobile-first chat list view with a translucent collapsing large-title header,
/// frosted search pill, animated folder chips, pinned Saved Messages row,
/// swipeable 72px chat rows, and global directory search.
class MobileChatListView extends StatefulWidget {
  const MobileChatListView({
    super.key,
    required this.controller,
    required this.onOpenNewChat,
    required this.onSelectRoom,
    required this.onOpenSavedMessages,
    required this.onOpenAccountSwitcher,
  });

  final AppController controller;
  final VoidCallback onOpenNewChat;
  final ValueChanged<String> onSelectRoom;
  final VoidCallback onOpenSavedMessages;
  final VoidCallback onOpenAccountSwitcher;

  @override
  State<MobileChatListView> createState() => _MobileChatListViewState();
}

class _MobileChatListViewState extends State<MobileChatListView> {
  static const double _topBarContentHeight = 56.0;
  static const double _bottomTabBarClearance = 104.0;
  static const double _rowHeight = 72.0;
  static const double _globalUserRowHeight = 64.0;
  static const double _collapseDistance = 42.0;
  static const double _maxScrollEffectOffset = _collapseDistance + 30.0;
  static const double _collapsedSearchHeight = 48.0 * 0.55;

  static final DateFormat _timeFmt = DateFormat('HH:mm');
  static final DateFormat _weekdayFmt = DateFormat('EEE');
  static final DateFormat _monthDayFmt = DateFormat('MMM d');
  static final DateFormat _fullDateFmt = DateFormat('y/M/d');

  static const List<Color> _avatarPalette = [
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

  final ScrollController _scrollCtrl = ScrollController();
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0.0);
  late final _SearchFadeAnimation _searchFadeAnim =
      _SearchFadeAnimation(_scrollOffset);

  final Map<int, String> _timeCache = <int, String>{};
  int _cachedDayKey = -1;
  bool _cachedIsRtl = false;
  DateTime _cachedToday = DateTime(2000);
  int _cachedYear = 2000;
  final Map<String, Color> _avatarColorCache = <String, Color>{};

  Timer? _userSearchDebounce;
  bool _isSearchFocused = false;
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
    if (controllerQuery.isEmpty && _searchCtrl.text.isNotEmpty && !_isSearchFocused) {
      _searchCtrl.clear();
    }
  }

  @override
  void dispose() {
    _userSearchDebounce?.cancel();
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
    final cleaned = raw.trim().replaceFirst(RegExp(r'^@+'), '');
    if (cleaned.length < 2) {
      unawaited(c.searchUsersDirectory(''));
      return;
    }
    _userSearchDebounce = Timer(const Duration(milliseconds: 240), () {
      if (mounted) unawaited(c.searchUsersDirectory(raw));
    });
  }

  void _clearSearch({bool unfocus = false}) {
    _searchCtrl.clear();
    _onSearchChanged('');
    if (unfocus) _searchFocusNode.unfocus();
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

  void _syncTimeCacheDay({required bool isRtl}) {
    final now = DateTime.now();
    final dayKey = now.year * 10000 + now.month * 100 + now.day;
    if (dayKey != _cachedDayKey || isRtl != _cachedIsRtl) {
      _cachedDayKey = dayKey;
      _cachedIsRtl = isRtl;
      _cachedYear = now.year;
      _cachedToday = DateTime(now.year, now.month, now.day);
      _timeCache.clear();
    } else if (_timeCache.length > 512) {
      _timeCache.clear();
    }
  }

  String? _formatTimestamp(int? timestampMs, {required bool isRtl}) {
    if (timestampMs == null) return null;
    final cached = _timeCache[timestampMs];
    if (cached != null) return cached;

    final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs);
    final day = DateTime(dt.year, dt.month, dt.day);
    final diffDays = _cachedToday.difference(day).inDays;

    final formatted = diffDays <= 0
        ? _timeFmt.format(dt)
        : diffDays == 1
            ? (isRtl ? 'دیروز' : 'Yesterday')
            : diffDays < 7
                ? _weekdayFmt.format(dt)
                : dt.year == _cachedYear
                    ? _monthDayFmt.format(dt)
                    : _fullDateFmt.format(dt);
    _timeCache[timestampMs] = formatted;
    return formatted;
  }

  Color _avatarBaseColor(String id) {
    final cached = _avatarColorCache[id];
    if (cached != null) return cached;
    if (_avatarColorCache.length > 512) _avatarColorCache.clear();
    final hash = id.codeUnits.fold<int>(0, (acc, ch) => (acc * 37 + ch) & 0x7fffffff);
    final color = _avatarPalette[hash % _avatarPalette.length];
    _avatarColorCache[id] = color;
    return color;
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
      confirmLabel: room.isInvite
          ? s.declineInvite
          : (s.isRtl ? 'خروج' : 'Leave'),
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

  Future<void> _showTrailingActionsSheet(RoomSummary room) async {
    final c = widget.controller;
    final s = c.strings;
    final p = context.palette;
    final isMuted = c.isMuted(room.id);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    MobileHaptics.tap();
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => _RoomActionSheet(
        title: room.displayName,
        isRtl: s.isRtl,
        isDark: isDark,
        palette: p,
        actions: [
          _SheetAction(
            value: 'mute',
            icon: isMuted
                ? Icons.notifications_active_outlined
                : Icons.notifications_off_outlined,
            label: isMuted ? s.unmute : s.mute,
            color: p.accent,
          ),
          if (!room.isAdminRoom)
            _SheetAction(
              value: 'leave',
              icon: room.isInvite ? Icons.close_rounded : Icons.logout_rounded,
              label: room.isInvite
                  ? s.declineInvite
                  : (s.isRtl ? 'خروج از گفتگو' : 'Leave chat'),
              color: const Color(0xFFFF453A),
              isDestructive: true,
            ),
        ],
        cancelLabel: s.cancel,
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'mute') {
      MobileHaptics.selection();
      await c.toggleMute(room.id);
    } else if (action == 'leave') {
      await _confirmAndLeaveOrDecline(room);
    }
  }

  Future<void> _showFullActionsSheet(RoomSummary room) async {
    final c = widget.controller;
    final s = c.strings;
    final p = context.palette;
    final isPinned = c.isRoomPinned(room);
    final isMuted = c.isMuted(room.id);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    MobileHaptics.menuOpen();
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => _RoomActionSheet(
        title: room.displayName,
        isRtl: s.isRtl,
        isDark: isDark,
        palette: p,
        actions: [
          if (!room.isAdminRoom)
            _SheetAction(
              value: 'pin',
              icon: isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              label: isPinned ? s.unpin : s.pin,
              color: p.accent,
            ),
          if (room.unreadCount > 0)
            _SheetAction(
              value: 'read',
              icon: Icons.done_all_rounded,
              label: s.isRtl ? 'علامت به عنوان خوانده‌شده' : 'Mark as read',
              color: const Color(0xFF34C759),
            ),
          _SheetAction(
            value: 'mute',
            icon: isMuted
                ? Icons.notifications_active_outlined
                : Icons.notifications_off_outlined,
            label: isMuted ? s.unmute : s.mute,
            color: const Color(0xFFFF9F0A),
          ),
          _SheetAction(
            value: 'copy',
            icon: Icons.copy_rounded,
            label: s.isRtl ? 'کپی شناسه گفتگو' : 'Copy ID / Alias',
            color: p.mutedText,
          ),
          if (!room.isAdminRoom)
            _SheetAction(
              value: 'leave',
              icon: room.isInvite ? Icons.close_rounded : Icons.logout_rounded,
              label: room.isInvite
                  ? s.declineInvite
                  : (s.isRtl ? 'خروج از گفتگو' : 'Leave chat'),
              color: const Color(0xFFFF453A),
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
        await c.markRoomRead(room.id);
      case 'mute':
        MobileHaptics.selection();
        await c.toggleMute(room.id);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: room.canonicalAlias ?? room.id));
        MobileHaptics.tap();
      case 'leave':
        await _confirmAndLeaveOrDecline(room);
    }
  }

  List<ChatFolder> _foldersFor(AppController c) => [
        ChatFolder.all,
        ChatFolder.dms,
        ChatFolder.unread,
        ChatFolder.groups,
        if (c.hasAdminRoom) ChatFolder.admin,
      ];

  String _folderLabel(ChatFolder folder, AppStrings s) => switch (folder) {
        ChatFolder.all => s.isRtl ? 'همه' : 'All',
        ChatFolder.dms => s.isRtl ? 'شخصی' : 'Personal',
        ChatFolder.unread => s.isRtl ? 'خوانده‌نشده' : 'Unread',
        ChatFolder.groups => s.isRtl ? 'گروه‌ها' : 'Groups',
        ChatFolder.admin => s.isRtl ? 'ادمین' : 'Admin',
      };

  bool _shouldShowSavedMessages(AppController c) {
    if (c.activeFolder != ChatFolder.all) return false;
    final q = c.searchQuery.trim().toLowerCase();
    if (q.isEmpty) return true;
    return 'saved messages پیام‌های ذخیره‌شده ذخیره'.contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomInset = math.max(
      _bottomTabBarClearance,
      MediaQuery.paddingOf(context).bottom + 84.0,
    );
    final rooms = c.filteredRooms;
    final showSavedRow = _shouldShowSavedMessages(c);
    final query = c.searchQuery.trim();
    final showGlobalSearch = query.length >= 2 &&
        (c.isSearchingUsers || c.userSearchResults.isNotEmpty);
    final folders = _foldersFor(c);
    final isUpdating = c.isUpdating || c.syncState == SyncConnectionState.connecting;
    final titleText = s.isRtl ? 'گفتگوها' : 'Chats';
    final onSurfaceColor = Theme.of(context).colorScheme.onSurface;
    final holdSearchVisible = _isSearchFocused || query.isNotEmpty;
    _syncTimeCacheDay(isRtl: s.isRtl);

    return Directionality(
      textDirection: s.direction,
      child: ColoredBox(
        color: p.sidebarBg,
        child: Stack(
          children: [
            CustomScrollView(
              controller: _scrollCtrl,
              cacheExtent: 600,
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                // Reserves space beneath the leveled top header bar.
                SliverToBoxAdapter(
                  child: SizedBox(height: topPad + _topBarContentHeight + 6),
                ),
                // Smoothly collapsing search pill using composited FadeTransition.
                SliverToBoxAdapter(
                  child: ValueListenableBuilder<double>(
                    valueListenable: _scrollOffset,
                    builder: (context, offset, child) {
                      if (holdSearchVisible) return child!;
                      final t = ((offset - 8.0) / 48.0).clamp(0.0, 1.0);
                      if (t <= 0.001) return child!;
                      if (t >= 0.999) {
                        return const SizedBox(height: _collapsedSearchHeight);
                      }
                      return ClipRect(
                        child: Align(
                          alignment: Alignment.topCenter,
                          heightFactor: 1.0 - t * 0.45,
                          child: FadeTransition(
                            opacity: _searchFadeAnim,
                            child: child,
                          ),
                        ),
                      );
                    },
                    child: RepaintBoundary(
                      child: _SearchPill(
                        controller: _searchCtrl,
                        focusNode: _searchFocusNode,
                        hintText: s.isRtl ? 'جستجوی گفتگو یا کاربر…' : 'Search chats or @users…',
                        cancelLabel: s.cancel,
                        isFocused: _isSearchFocused,
                        hasQuery: query.isNotEmpty,
                        isDark: isDark,
                        palette: p,
                        onSurfaceColor: onSurfaceColor,
                        onChanged: _onSearchChanged,
                        onClear: () => _clearSearch(unfocus: false),
                        onCancel: () => _clearSearch(unfocus: true),
                      ),
                    ),
                  ),
                ),
                // Horizontal scrollable folder chips.
                SliverToBoxAdapter(
                  child: _FolderChipsBar(
                    folders: folders,
                    activeFolder: c.activeFolder,
                    labelBuilder: (f) => _folderLabel(f, s),
                    unreadBuilder: c.unreadCountForFolder,
                    isDark: isDark,
                    palette: p,
                    animate: c.animationsEnabled,
                    onSelect: (folder) {
                      MobileHaptics.selection();
                      c.setFolder(folder);
                    },
                  ),
                ),
                // Subtle hairline under folder bar.
                SliverToBoxAdapter(
                  child: Divider(
                    height: 1,
                    thickness: 0.6,
                    color: p.divider.withValues(alpha: isDark ? 0.75 : 0.9),
                  ),
                ),
                // Subtle sync error pill banner when offline/error.
                if (c.syncState == SyncConnectionState.error)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                      child: _SyncErrorBanner(
                        message: c.syncError ?? s.syncError,
                        isDark: isDark,
                      ),
                    ),
                  ),
                // Pinned Saved Messages row at top of All Chats.
                if (showSavedRow)
                  SliverToBoxAdapter(
                    child: ListenableBuilder(
                      listenable: c.savedMessagesStore,
                      builder: (context, _) {
                        final items = c.savedMessagesStore.items;
                        final latest = items.isNotEmpty ? items.first : null;
                        final preview = _savedPreviewText(
                          items.length,
                          latest,
                          isRtl: s.isRtl,
                        );
                        return RepaintBoundary(
                          child: _SavedMessagesRow(
                            height: _rowHeight,
                            title: s.isRtl ? 'پیام‌های ذخیره‌شده' : 'Saved Messages',
                            subtitle: preview,
                            itemCount: items.length,
                            timeText: latest != null
                                ? _formatTimestamp(
                                    latest.createdAt.millisecondsSinceEpoch,
                                    isRtl: s.isRtl,
                                  )
                                : null,
                            showDivider: rooms.isNotEmpty || showGlobalSearch,
                            palette: p,
                            onSurfaceColor: onSurfaceColor,
                            isDark: isDark,
                            onTap: () {
                              MobileHaptics.tap();
                              widget.onOpenSavedMessages();
                            },
                          ),
                        );
                      },
                    ),
                  ),
                // Empty state when no local chats and no global results.
                if (rooms.isEmpty && !showSavedRow && !showGlobalSearch)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: EdgeInsets.only(bottom: bottomInset),
                      child: _EmptyChatsState(
                        hasQuery: query.isNotEmpty,
                        activeFolder: c.activeFolder,
                        strings: s,
                        palette: p,
                        isDark: isDark,
                        onClearSearch: () => _clearSearch(unfocus: true),
                        onNewChat: widget.onOpenNewChat,
                      ),
                    ),
                  ),
                // Local chat rows with O(1) fixed extent geometry.
                if (rooms.isNotEmpty)
                  SliverFixedExtentList.builder(
                    itemExtent: _rowHeight,
                    addRepaintBoundaries: false,
                    itemCount: rooms.length,
                    itemBuilder: (context, index) {
                      final room = rooms[index];
                      final isPinned = c.isRoomPinned(room);
                      final isMuted = c.isMuted(room.id);
                      final peerUid = room.isDirect ? c.directPeerUserId(room) : null;
                      final peerOnline = peerUid != null &&
                          c.presenceStore.isUserOnline(peerUid);
                      final typingText =
                          c.typingLabelForRoom(room.id, shortForm: true);
                      final outgoingStatus = _outgoingStatusIfKnown(c, room.id);
                      final showDivider =
                          index < rooms.length - 1 || showGlobalSearch;

                      return RepaintBoundary(
                        key: ValueKey(
                          'mobile-chat-${c.session?.userId ?? ''}-${room.id}',
                        ),
                        child: _SwipeableChatRow(
                          height: _rowHeight,
                          room: room,
                          isPinned: isPinned,
                          isMuted: isMuted,
                          isOnline: peerOnline,
                          isDark: isDark,
                          isRtl: s.isRtl,
                          animate: c.animationsEnabled,
                          palette: p,
                          onSurfaceColor: onSurfaceColor,
                          avatarColor: room.isAdminRoom
                              ? const Color(0xFFE88D38)
                              : _avatarBaseColor(room.id),
                          avatarBytes: c.cachedAvatarBytes(room.avatarUrl),
                          avatarLoader: room.avatarUrl != null
                              ? () => c.getAvatarBytes(room.avatarUrl!)
                              : null,
                          typingText: typingText,
                          outgoingStatus: outgoingStatus,
                          timeText: _formatTimestamp(
                            room.lastTimestampMs,
                            isRtl: s.isRtl,
                          ),
                          inviteBadge: s.inviteBadge,
                          adminBadge: s.adminBadge,
                          showDivider: showDivider,
                          onTap: () {
                            MobileHaptics.tap();
                            widget.onSelectRoom(room.id);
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
                              await c.toggleMute(room.id);
                            } else {
                              await _showTrailingActionsSheet(room);
                            }
                          },
                        ),
                      );
                    },
                  ),
                // Global user directory search results.
                if (showGlobalSearch) ...[
                  SliverToBoxAdapter(
                    child: _GlobalSearchHeader(
                      label: s.isRtl ? 'جستجوی سراسری کاربران' : 'GLOBAL SEARCH',
                      palette: p,
                      isSearching: c.isSearchingUsers,
                    ),
                  ),
                  if (c.isSearchingUsers && c.userSearchResults.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: p.accent,
                            ),
                          ),
                        ),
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
                            avatarColor: _avatarBaseColor(user.userId),
                            avatarBytes: c.cachedAvatarBytes(user.avatarUrl),
                            avatarLoader: user.avatarUrl != null
                                ? () => c.getAvatarBytes(user.avatarUrl!)
                                : null,
                            isOnline: c.presenceStore.isUserOnline(user.userId),
                            showDivider: index < c.userSearchResults.length - 1,
                            palette: p,
                            onSurfaceColor: onSurfaceColor,
                            onTap: () => _openGlobalUserDm(user),
                          ),
                        );
                      },
                    ),
                ],
                // Bottom breathing space so rows scroll behind MobileGlassTabBar.
                SliverToBoxAdapter(
                  child: SizedBox(height: bottomInset),
                ),
              ],
            ),
            // Pinned translucent collapsing navigation bar.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: RepaintBoundary(
                child: ValueListenableBuilder<double>(
                  valueListenable: _scrollOffset,
                  builder: (context, offset, _) {
                    final progress = (offset / _collapseDistance).clamp(0.0, 1.0);
                    final titleProgress = ((offset - 14.0) / 28.0).clamp(0.0, 1.0);
                    return _MobileTopBar(
                      topPadding: topPad,
                      contentHeight: _topBarContentHeight,
                      collapseProgress: progress,
                      compactTitleOpacity: titleProgress,
                      title: titleText,
                      isUpdating: isUpdating,
                      updatingLabel: s.isRtl ? 'در حال به‌روزرسانی…' : 'Updating…',
                      controller: c,
                      palette: p,
                      onSurfaceColor: onSurfaceColor,
                      isDark: isDark,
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
    int count,
    SavedMessageItem? latest, {
    required bool isRtl,
  }) {
    if (count == 0 || latest == null) {
      return isRtl
          ? 'یادداشت‌ها، لینک‌ها و پیام‌های شخصی'
          : 'Notes, links & saved items';
    }
    final text = latest.text.replaceAll('\n', ' ').trim();
    if (text.isNotEmpty) {
      return text;
    }
    final filename = latest.mediaFilename;
    if (filename != null && filename.trim().isNotEmpty) {
      return filename.trim();
    }
    return isRtl ? '$count مورد ذخیره‌شده' : '$count saved items';
  }
}

class _SearchFadeAnimation extends Animation<double>
    with
        AnimationLazyListenerMixin,
        AnimationLocalListenersMixin,
        AnimationLocalStatusListenersMixin {
  _SearchFadeAnimation(this._scrollOffset);

  final ValueNotifier<double> _scrollOffset;

  @override
  AnimationStatus get status => AnimationStatus.forward;

  @override
  double get value {
    final t = ((_scrollOffset.value - 8.0) / 48.0).clamp(0.0, 1.0);
    return (1.0 - t * 1.25).clamp(0.0, 1.0);
  }

  void _onChanged() => notifyListeners();

  @override
  void didStartListening() => _scrollOffset.addListener(_onChanged);

  @override
  void didStopListening() => _scrollOffset.removeListener(_onChanged);
}

class _MobileTopBar extends StatelessWidget {
  const _MobileTopBar({
    required this.topPadding,
    required this.contentHeight,
    required this.collapseProgress,
    required this.compactTitleOpacity,
    required this.title,
    required this.isUpdating,
    required this.updatingLabel,
    required this.controller,
    required this.palette,
    required this.onSurfaceColor,
    required this.isDark,
    required this.onTapCompose,
  });

  final double topPadding;
  final double contentHeight;
  final double collapseProgress;
  final double compactTitleOpacity;
  final String title;
  final bool isUpdating;
  final String updatingLabel;
  final AppController controller;
  final BriskPalette palette;
  final Color onSurfaceColor;
  final bool isDark;
  final VoidCallback onTapCompose;

  @override
  Widget build(BuildContext context) {
    final useBlur = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final bgAlpha = (useBlur ? (isDark ? 0.80 : 0.86) : 0.94) * collapseProgress;
    final dividerAlpha = (isDark ? 0.75 : 0.90) * collapseProgress;
    final largeTitleOpacity = (1.0 - collapseProgress * 1.45).clamp(0.0, 1.0);
    final compactUpdating = compactTitleOpacity > 0.25;
    final isRtl = controller.strings.isRtl;

    final circleButtonFill = useBlur
        ? (isDark
            ? Colors.white.withValues(alpha: 0.10)
            : Colors.black.withValues(alpha: 0.055))
        : (isDark
            ? palette.surfaceElevated.withValues(alpha: 0.92)
            : Colors.white.withValues(alpha: 0.96));
    final circleButtonBorder = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.08);

    final largeTitleWidget = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 30,
        fontWeight: FontWeight.w700,
        letterSpacing: isRtl ? 0.0 : -0.7,
        height: 1.05,
        color: largeTitleOpacity >= 0.999
            ? onSurfaceColor
            : onSurfaceColor.withValues(alpha: largeTitleOpacity),
      ),
    );

    final barContent = Container(
      height: topPadding + contentHeight,
      padding: EdgeInsets.only(top: topPadding),
      decoration: BoxDecoration(
        color: palette.headerBg.withValues(alpha: bgAlpha),
        border: Border(
          bottom: BorderSide(
            color: palette.divider.withValues(alpha: dividerAlpha),
            width: 0.6,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 12, 0),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Compact centered title that smoothly fades & glides in on scroll
            // using text alpha instead of an offscreen Opacity saveLayer.
            if (compactTitleOpacity > 0.01)
              IgnorePointer(
                child: Transform.translate(
                  offset: Offset(0, (1.0 - compactTitleOpacity) * 5.0),
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.3,
                      color: compactTitleOpacity >= 0.999
                          ? onSurfaceColor
                          : onSurfaceColor.withValues(alpha: compactTitleOpacity),
                    ),
                  ),
                ),
              ),
            // Single leveled row: large Chats title + optional Updating pill + Lock + Compose.
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (largeTitleOpacity > 0.01)
                        Flexible(
                          fit: FlexFit.loose,
                          child: IgnorePointer(
                            ignoring: largeTitleOpacity < 0.2,
                            child: Transform.translate(
                              offset: Offset(0, -6.0 * collapseProgress),
                              child: Transform.scale(
                                scale: 1.0 - 0.08 * collapseProgress,
                                alignment: AlignmentDirectional.centerStart,
                                child: largeTitleWidget,
                              ),
                            ),
                          ),
                        ),
                      if (isUpdating)
                        Flexible(
                          fit: FlexFit.loose,
                          child: Padding(
                            padding: EdgeInsetsDirectional.only(
                              start: largeTitleOpacity > 0.15 ? 10.0 : 0.0,
                              end: 8.0,
                            ),
                            child: AnimatedSwitcher(
                              duration: MobileDurations.fast,
                              switchInCurve: MobileCurves.springOut,
                              switchOutCurve: MobileCurves.decelerate,
                              child: _UpdatingPill(
                                key: ValueKey(
                                  compactUpdating
                                      ? 'updating-compact'
                                      : 'updating-full',
                                ),
                                label: updatingLabel,
                                compact: compactUpdating,
                                palette: palette,
                                isDark: isDark,
                                useBlur: useBlur,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ListenableBuilder(
                  listenable: controller.appLockService,
                  builder: (context, _) {
                    if (!controller.appLockService.isEnabled) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: Tooltip(
                        message: isRtl ? 'قفل برنامه' : 'Lock Brisk',
                        child: MobileScaleTap(
                          onTap: () {
                            MobileHaptics.impact();
                            controller.appLockService.lockNow();
                          },
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: circleButtonFill,
                              border: Border.all(
                                color: circleButtonBorder,
                                width: 0.7,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.lock_outline_rounded,
                              size: 18,
                              color: palette.accent,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                // Circular Compose button.
                MobileScaleTap(
                  onTap: onTapCompose,
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: circleButtonFill,
                      border: Border.all(
                        color: circleButtonBorder,
                        width: 0.7,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: BriskComposeGlyph(
                      size: 18,
                      color: palette.accent,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    // Fixed blur sigma avoids recompiling blur kernels every scroll pixel.
    if (useBlur && collapseProgress > 0.02) {
      return ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: 14.0,
            sigmaY: 14.0,
            tileMode: TileMode.clamp,
          ),
          child: barContent,
        ),
      );
    }
    return barContent;
  }
}

class _UpdatingPill extends StatelessWidget {
  const _UpdatingPill({
    super.key,
    required this.label,
    required this.compact,
    required this.palette,
    required this.isDark,
    required this.useBlur,
  });

  final String label;
  final bool compact;
  final BriskPalette palette;
  final bool isDark;
  final bool useBlur;

  @override
  Widget build(BuildContext context) {
    final bg = useBlur
        ? (isDark
            ? palette.accent.withValues(alpha: 0.16)
            : palette.accent.withValues(alpha: 0.11))
        : (isDark
            ? Color.alphaBlend(
                palette.accent.withValues(alpha: 0.18),
                palette.headerBg.withValues(alpha: 0.94),
              )
            : Color.alphaBlend(
                palette.accent.withValues(alpha: 0.12),
                palette.headerBg.withValues(alpha: 0.96),
              ));

    return Container(
      height: 28,
      width: compact ? 28 : null,
      padding: compact
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: bg,
        border: Border.all(
          color: palette.accent.withValues(alpha: isDark ? 0.30 : 0.22),
          width: 0.7,
        ),
      ),
      alignment: compact ? Alignment.center : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
              strokeWidth: 1.9,
              strokeCap: StrokeCap.round,
              color: palette.accent,
              backgroundColor: palette.accent.withValues(alpha: 0.20),
            ),
          ),
          if (!compact) ...[
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: palette.accent,
                  letterSpacing: -0.1,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SearchPill extends StatelessWidget {
  const _SearchPill({
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.cancelLabel,
    required this.isFocused,
    required this.hasQuery,
    required this.isDark,
    required this.palette,
    required this.onSurfaceColor,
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
  final bool isDark;
  final BriskPalette palette;
  final Color onSurfaceColor;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final showCancel = isFocused || hasQuery;
    final fill = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.055);
    final border = isFocused
        ? palette.accent.withValues(alpha: 0.55)
        : (isDark
            ? Colors.white.withValues(alpha: 0.07)
            : Colors.black.withValues(alpha: 0.05));

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: Row(
        children: [
          Expanded(
            child: AnimatedContainer(
              duration: MobileDurations.fast,
              curve: MobileCurves.springOut,
              height: 38,
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(19),
                border: Border.all(color: border, width: isFocused ? 1.1 : 0.7),
              ),
              child: Row(
                children: [
                  const SizedBox(width: 12),
                  Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: isFocused ? palette.accent : palette.mutedText,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      focusNode: focusNode,
                      onChanged: onChanged,
                      textInputAction: TextInputAction.search,
                      style: TextStyle(
                        fontSize: 15,
                        color: onSurfaceColor,
                      ),
                      decoration: InputDecoration(
                        hintText: hintText,
                        hintStyle: TextStyle(
                          fontSize: 14.5,
                          color: palette.mutedText,
                        ),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                    ),
                  ),
                  if (hasQuery)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onClear,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: palette.mutedText.withValues(alpha: 0.35),
                          ),
                          child: Icon(
                            Icons.close_rounded,
                            size: 12,
                            color: isDark ? Colors.black : Colors.white,
                          ),
                        ),
                      ),
                    )
                  else
                    const SizedBox(width: 12),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: MobileDurations.fast,
            curve: MobileCurves.springOut,
            alignment: AlignmentDirectional.centerStart,
            child: showCancel
                ? Padding(
                    padding: const EdgeInsetsDirectional.only(start: 8),
                    child: MobileScaleTap(
                      onTap: onCancel,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 6,
                        ),
                        child: Text(
                          cancelLabel,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: palette.accent,
                          ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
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
    required this.labelBuilder,
    required this.unreadBuilder,
    required this.isDark,
    required this.palette,
    required this.animate,
    required this.onSelect,
  });

  final List<ChatFolder> folders;
  final ChatFolder activeFolder;
  final String Function(ChatFolder) labelBuilder;
  final int Function(ChatFolder) unreadBuilder;
  final bool isDark;
  final BriskPalette palette;
  final bool animate;
  final ValueChanged<ChatFolder> onSelect;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 2, 14, 10),
        itemCount: folders.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final folder = folders[index];
          final selected = folder == activeFolder;
          final unread = unreadBuilder(folder);
          final label = labelBuilder(folder);

          final bg = selected
              ? palette.accent
              : (isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.05));
          final border = selected
              ? palette.accent.withValues(alpha: 0.9)
              : (isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.06));
          final fg = selected
              ? Colors.white
              : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.85);

          return MobileScaleTap(
            enableHaptics: false,
            onTap: () => onSelect(folder),
            child: AnimatedContainer(
              duration: animate ? MobileDurations.fast : Duration.zero,
              curve: MobileCurves.springOut,
              padding: EdgeInsetsDirectional.fromSTEB(
                14,
                0,
                unread > 0 ? 9 : 14,
                0,
              ),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(17),
                border: Border.all(color: border, width: 0.7),
              ),
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedDefaultTextStyle(
                    duration: animate ? MobileDurations.fast : Duration.zero,
                    curve: MobileCurves.springOut,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: fg,
                      letterSpacing: -0.1,
                    ),
                    child: Text(label),
                  ),
                  if (unread > 0) ...[
                    const SizedBox(width: 6),
                    Container(
                      constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      decoration: BoxDecoration(
                        color: selected
                            ? Colors.white.withValues(alpha: 0.25)
                            : palette.accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        unread > 99 ? '99+' : '$unread',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: selected ? Colors.white : palette.accent,
                          height: 1.0,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SyncErrorBanner extends StatelessWidget {
  const _SyncErrorBanner({
    required this.message,
    required this.isDark,
  });

  final String message;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFFF453A).withValues(alpha: isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: const Color(0xFFFF453A).withValues(alpha: 0.30),
          width: 0.7,
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.wifi_off_rounded,
            size: 16,
            color: Color(0xFFFF453A),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: Color(0xFFFF453A),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SavedMessagesRow extends StatelessWidget {
  const _SavedMessagesRow({
    required this.height,
    required this.title,
    required this.subtitle,
    required this.itemCount,
    required this.timeText,
    required this.showDivider,
    required this.palette,
    required this.onSurfaceColor,
    required this.isDark,
    required this.onTap,
  });

  final double height;
  final String title;
  final String subtitle;
  final int itemCount;
  final String? timeText;
  final bool showDivider;
  final BriskPalette palette;
  final Color onSurfaceColor;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final previewDir = BidiDetector.detect(subtitle);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        highlightColor: palette.hoverChat,
        splashColor: palette.accent.withValues(alpha: 0.08),
        child: SizedBox(
          height: height,
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color.lerp(palette.accent, Colors.white, 0.22)!,
                            palette.accent,
                            Color.lerp(palette.accent, const Color(0xFF0A4DA6), 0.22)!,
                          ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: palette.accent.withValues(alpha: isDark ? 0.25 : 0.20),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.bookmark_rounded,
                        color: Colors.white,
                        size: 26,
                      ),
                    ),
                    const SizedBox(width: 12),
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
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -0.25,
                                    color: onSurfaceColor,
                                  ),
                                ),
                              ),
                              if (timeText != null) ...[
                                const SizedBox(width: 8),
                                Text(
                                  timeText!,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: palette.mutedText,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Expanded(
                                child: Directionality(
                                  textDirection: previewDir,
                                  child: Text(
                                    subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: palette.mutedText,
                                      height: 1.25,
                                    ),
                                  ),
                                ),
                              ),
                              if (itemCount > 0) ...[
                                const SizedBox(width: 8),
                                Text(
                                  '$itemCount',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: palette.mutedText.withValues(alpha: 0.78),
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(width: 6),
                              BriskPinGlyph(
                                size: 13.5,
                                color: palette.mutedText.withValues(alpha: 0.72),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (showDivider)
                PositionedDirectional(
                  bottom: 0,
                  start: 80,
                  end: 0,
                  child: Divider(
                    height: 1,
                    thickness: 0.6,
                    color: palette.divider.withValues(alpha: isDark ? 0.85 : 0.95),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SwipeableChatRow extends StatelessWidget {
  const _SwipeableChatRow({
    required this.height,
    required this.room,
    required this.isPinned,
    required this.isMuted,
    required this.isOnline,
    required this.isDark,
    required this.isRtl,
    required this.animate,
    required this.palette,
    required this.onSurfaceColor,
    required this.avatarColor,
    required this.avatarBytes,
    required this.avatarLoader,
    required this.typingText,
    required this.outgoingStatus,
    required this.timeText,
    required this.inviteBadge,
    required this.adminBadge,
    required this.showDivider,
    required this.onTap,
    required this.onLongPress,
    required this.onLeadingSwipe,
    required this.onTrailingSwipe,
  });

  final double height;
  final RoomSummary room;
  final bool isPinned;
  final bool isMuted;
  final bool isOnline;
  final bool isDark;
  final bool isRtl;
  final bool animate;
  final BriskPalette palette;
  final Color onSurfaceColor;
  final Color avatarColor;
  final Uint8List? avatarBytes;
  final Future<Uint8List?> Function()? avatarLoader;
  final String? typingText;
  final DeliveryStatus? outgoingStatus;
  final String? timeText;
  final String inviteBadge;
  final String adminBadge;
  final bool showDivider;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final Future<void> Function() onLeadingSwipe;
  final Future<void> Function() onTrailingSwipe;

  @override
  Widget build(BuildContext context) {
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
        // Always snap back cleanly after running the toggle/action sheet.
        return false;
      },
      background: _SwipeBackground(
        isLeading: true,
        backgroundColor: room.unreadCount > 0
            ? const Color(0xFF34C759)
            : palette.accent,
        actions: [
          if (!room.isAdminRoom)
            _SwipePillInfo(
              icon: isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              label: isPinned
                  ? (isRtl ? 'برداشتن' : 'Unpin')
                  : (isRtl ? 'سنجاق' : 'Pin'),
            ),
          if (room.unreadCount > 0)
            _SwipePillInfo(
              icon: Icons.done_all_rounded,
              label: isRtl ? 'خوانده' : 'Read',
            ),
        ],
      ),
      secondaryBackground: _SwipeBackground(
        isLeading: false,
        backgroundColor: room.isAdminRoom
            ? const Color(0xFFFF9F0A)
            : const Color(0xFFFF453A),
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
      child: Material(
        color: palette.sidebarBg,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          highlightColor: palette.hoverChat,
          splashColor: palette.accent.withValues(alpha: 0.08),
          child: SizedBox(
            height: height,
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: [
                      BriskAvatar(
                        initials: room.initials,
                        color: avatarColor,
                        size: 54,
                        fontSize: 18,
                        showStatusDot: isOnline,
                        statusDotColor: const Color(0xFF34C759),
                        statusRingColor: palette.sidebarBg,
                        imageBytes: avatarBytes,
                        imageKey: room.avatarUrl,
                        imageLoader: avatarLoader,
                        child: room.isAdminRoom
                            ? const Icon(
                                Icons.terminal_rounded,
                                color: Colors.white,
                                size: 25,
                              )
                            : null,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Top row: Lock, Name, Muted, Admin/Invite badge, Time.
                            Row(
                              children: [
                                if (room.isEncrypted) ...[
                                  const BriskLockGlyph(
                                    size: 12.5,
                                    color: Color(0xFF34C759),
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                Expanded(
                                  child: Text(
                                    room.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: -0.25,
                                      color: onSurfaceColor,
                                    ),
                                  ),
                                ),
                                if (isMuted) ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.volume_off_rounded,
                                    size: 13.5,
                                    color: palette.mutedText
                                        .withValues(alpha: 0.72),
                                  ),
                                ],
                                if (room.isInvite) ...[
                                  const SizedBox(width: 6),
                                  _MetaBadge(
                                    label: inviteBadge,
                                    color: palette.accent,
                                  ),
                                ],
                                if (room.isAdminRoom) ...[
                                  const SizedBox(width: 6),
                                  _MetaBadge(
                                    label: adminBadge,
                                    color: Colors.orangeAccent,
                                  ),
                                ],
                                if (timeText != null) ...[
                                  const SizedBox(width: 8),
                                  Text(
                                    timeText!,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: room.unreadCount > 0 && !isMuted
                                          ? palette.accent
                                          : palette.mutedText,
                                      fontWeight:
                                          room.unreadCount > 0 && !isMuted
                                              ? FontWeight.w500
                                              : FontWeight.w400,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 4),
                            // Bottom row: Typing/Preview, Delivery ticks, Unread/Pin.
                            Row(
                              children: [
                                Expanded(
                                  child: typingText != null
                                      ? Row(
                                          children: [
                                            BriskTypingDots(
                                              color: palette.accent,
                                              dotSize: 3.6,
                                              spacing: 2.2,
                                              active: animate,
                                            ),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                typingText!,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w500,
                                                  color: palette.accent,
                                                  height: 1.25,
                                                ),
                                              ),
                                            ),
                                          ],
                                        )
                                      : Directionality(
                                          textDirection:
                                              BidiDetector.detect(room.lastMessage),
                                          child: Text(
                                            room.lastMessage.trim().isNotEmpty
                                                ? room.lastMessage
                                                : (room.isInvite
                                                    ? (isRtl
                                                        ? 'دعوت به گفتگو'
                                                        : 'Invited to join')
                                                    : (isRtl
                                                        ? 'هنوز پیامی نیست'
                                                        : 'No messages yet')),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 14,
                                              color: room.isInvite
                                                  ? palette.accent
                                                  : palette.mutedText,
                                              height: 1.25,
                                            ),
                                          ),
                                        ),
                                ),
                                if (outgoingStatus != null &&
                                    typingText == null &&
                                    room.unreadCount == 0) ...[
                                  const SizedBox(width: 6),
                                  BriskDeliveryTick(
                                    status: outgoingStatus!,
                                    size: 13.5,
                                    color: palette.mutedText,
                                    readColor: palette.accent,
                                    animate: animate,
                                  ),
                                ],
                                if (isPinned && room.unreadCount == 0) ...[
                                  const SizedBox(width: 6),
                                  BriskPinGlyph(
                                    size: 13.5,
                                    color: palette.mutedText
                                        .withValues(alpha: 0.72),
                                  ),
                                ],
                                if (room.unreadCount > 0) ...[
                                  const SizedBox(width: 8),
                                  BriskUnreadBadge(
                                    count: room.unreadCount,
                                    muted: isMuted,
                                    color: palette.accent,
                                    animate: animate,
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
                if (showDivider)
                  PositionedDirectional(
                    bottom: 0,
                    start: 80,
                    end: 0,
                    child: Divider(
                      height: 1,
                      thickness: 0.6,
                      color: palette.divider.withValues(alpha: isDark ? 0.85 : 0.95),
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

class _MetaBadge extends StatelessWidget {
  const _MetaBadge({
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.35,
          color: color,
          height: 1.0,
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
    required this.actions,
  });

  final bool isLeading;
  final Color backgroundColor;
  final List<_SwipePillInfo> actions;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: backgroundColor,
      padding: const EdgeInsets.symmetric(horizontal: 20),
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
                Icon(actions[i].icon, size: 22, color: Colors.white),
                const SizedBox(height: 3),
                Text(
                  actions[i].label,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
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

class _GlobalSearchHeader extends StatelessWidget {
  const _GlobalSearchHeader({
    required this.label,
    required this.palette,
    required this.isSearching,
  });

  final String label;
  final BriskPalette palette;
  final bool isSearching;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.65,
              color: palette.mutedText,
            ),
          ),
          if (isSearching) ...[
            const SizedBox(width: 8),
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.6,
                color: palette.accent,
              ),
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
    required this.showDivider,
    required this.palette,
    required this.onSurfaceColor,
    required this.onTap,
  });

  final UserDirectoryEntry user;
  final Color avatarColor;
  final Uint8List? avatarBytes;
  final Future<Uint8List?> Function()? avatarLoader;
  final bool isOnline;
  final bool showDivider;
  final BriskPalette palette;
  final Color onSurfaceColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = user.bestName;
    final initials = name.trim().isEmpty
        ? '?'
        : String.fromCharCodes(name.trim().runes.take(2)).toUpperCase();

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        highlightColor: palette.hoverChat,
        child: SizedBox(
          height: 64,
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    BriskAvatar(
                      initials: initials,
                      color: avatarColor,
                      size: 46,
                      fontSize: 15,
                      showStatusDot: isOnline,
                      statusDotColor: const Color(0xFF34C759),
                      statusRingColor: palette.sidebarBg,
                      imageBytes: avatarBytes,
                      imageKey: user.avatarUrl,
                      imageLoader: avatarLoader,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.2,
                              color: onSurfaceColor,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            user.userId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: palette.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 18,
                      color: palette.mutedText,
                    ),
                  ],
                ),
              ),
              if (showDivider)
                PositionedDirectional(
                  bottom: 0,
                  start: 72,
                  end: 0,
                  child: Divider(
                    height: 1,
                    thickness: 0.6,
                    color: palette.divider,
                  ),
                ),
            ],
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
    required this.palette,
    required this.isDark,
    required this.onClearSearch,
    required this.onNewChat,
  });

  final bool hasQuery;
  final ChatFolder activeFolder;
  final AppStrings strings;
  final BriskPalette palette;
  final bool isDark;
  final VoidCallback onClearSearch;
  final VoidCallback onNewChat;

  @override
  Widget build(BuildContext context) {
    final isRtl = strings.isRtl;
    final message = hasQuery
        ? (isRtl ? 'نتیجه‌ای پیدا نشد' : 'No matching chats found')
        : switch (activeFolder) {
            ChatFolder.unread =>
              isRtl ? 'همه گفتگوها خوانده شده‌اند' : 'You are all caught up',
            ChatFolder.dms =>
              isRtl ? 'هنوز گفتگوی شخصی ندارید' : 'No personal chats yet',
            ChatFolder.groups =>
              isRtl ? 'هنوز گروهی ندارید' : 'No group chats yet',
            _ => strings.noChats,
          };

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.black.withValues(alpha: 0.04),
              ),
              child: Icon(
                hasQuery
                    ? Icons.search_off_rounded
                    : (activeFolder == ChatFolder.unread
                        ? Icons.mark_chat_read_outlined
                        : Icons.chat_bubble_outline_rounded),
                size: 30,
                color: palette.mutedText,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 14),
            MobileScaleTap(
              onTap: hasQuery ? onClearSearch : onNewChat,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                decoration: BoxDecoration(
                  color: palette.accent.withValues(alpha: isDark ? 0.18 : 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  hasQuery
                      ? (isRtl ? 'پاک کردن جستجو' : 'Clear search')
                      : (isRtl ? 'شروع گفتگوی جدید' : 'Start a new chat'),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: palette.accent,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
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
    required this.isDark,
    required this.palette,
    required this.actions,
    required this.cancelLabel,
  });

  final String title;
  final bool isRtl;
  final bool isDark;
  final BriskPalette palette;
  final List<_SheetAction> actions;
  final String cancelLabel;

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 0, 12, bottomPad + 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: Container(
                  decoration: BoxDecoration(
                    color: palette.surfaceElevated
                        .withValues(alpha: isDark ? 0.90 : 0.94),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.12)
                          : Colors.black.withValues(alpha: 0.08),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: palette.mutedText,
                          ),
                        ),
                      ),
                      Divider(height: 1, thickness: 0.6, color: palette.divider),
                      for (var i = 0; i < actions.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            thickness: 0.6,
                            indent: 52,
                            color: palette.divider,
                          ),
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: () =>
                                Navigator.of(context).pop(actions[i].value),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 14,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    actions[i].icon,
                                    size: 20,
                                    color: actions[i].color,
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Text(
                                      actions[i].label,
                                      style: TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w500,
                                        color: actions[i].isDestructive
                                            ? actions[i].color
                                            : Theme.of(context)
                                                .colorScheme
                                                .onSurface,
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
              ),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: Material(
                  color: palette.surfaceElevated
                      .withValues(alpha: isDark ? 0.92 : 0.96),
                  child: InkWell(
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      height: 52,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.12)
                              : Colors.black.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Text(
                        cancelLabel,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: palette.accent,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

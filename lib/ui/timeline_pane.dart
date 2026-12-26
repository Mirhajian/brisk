import 'dart:async' show Timer;
import 'dart:io' show File, Platform;
import 'dart:ui' show ImageFilter;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../core/admin_commands.dart';
import '../core/admin_response_parser.dart';
import '../core/localization.dart';
import '../core/text_direction.dart';
import '../core/theme.dart';
import '../core/wallpapers.dart';
import '../services/call_controller.dart';
import '../services/call_history_store.dart';
import '../services/group_call_layout.dart';
import '../services/matrix_service.dart';
import '../services/models.dart';
import '../services/presence_store.dart';
import '../state/app_controller.dart';
import 'admin_bar.dart';
import 'admin_console_view.dart';
import 'group_call_stage.dart';
import 'message_bubble.dart';
import 'widgets/brisk_confirm_dialog.dart';
import 'widgets/brisk_icons.dart';
import 'widgets/forward_message_dialog.dart';
import 'widgets/invite_card.dart';
import 'widgets/media_album_bubble.dart';
import 'widgets/media_lightbox.dart';
import 'widgets/media_send_dialog.dart';
import 'widgets/motion.dart';

class TimelinePane extends StatefulWidget {
  const TimelinePane({
    super.key,
    required this.controller,
    this.callController,
    this.showBackButton = false,
    this.reserveTrafficLightSpace = false,
    this.onBack,
    this.onToggleInfo,
    this.onOpenUserProfile,
    this.onToggleExpressions,
    this.onRegisterEmojiInserter,
    this.onOpenPrivacySettings,
    this.onStartVoiceCall,
    this.onStartVideoCall,
  });

  final AppController controller;
  final CallController? callController;
  final bool showBackButton;
  final bool reserveTrafficLightSpace;
  final VoidCallback? onBack;
  final VoidCallback? onToggleInfo;
  final void Function(String userId)? onOpenUserProfile;
  final VoidCallback? onToggleExpressions;
  final ValueChanged<ValueChanged<String>>? onRegisterEmojiInserter;
  final VoidCallback? onOpenPrivacySettings;
  final void Function(RoomSummary room)? onStartVoiceCall;
  final void Function(RoomSummary room)? onStartVideoCall;

  @override
  State<TimelinePane> createState() => _TimelinePaneState();
}

class _TimelinePaneState extends State<TimelinePane> {
  final TextEditingController _composer = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  bool _showEmojiPicker = false;
  bool _showScrollToBottom = false;
  bool _inviteBusy = false;
  String? _stickyDateLabel;
  bool _stickyDateVisible = false;
  double _stickyPushOffset = 0.0;
  bool _isActivelyDragging = false;
  Timer? _stickyHideTimer;
  double? _lastScrollOffset;
  double? _lastStickyMeasuredOffset;
  int _lastTopEntryIdx = 0;
  bool? _lastReportedScrolledUp;
  String? _lastReportedRoomId;
  String? _loadedRoomId;
  String? _lastEditingId;

  // Memoized timeline caches to avoid re-grouping/re-sorting/re-filtering on
  // scrolling, typing indicators, presence ticks, or selection changes.
  String? _cachedEntryRoomId;
  bool _cachedEntryBotThread = false;
  List<ChatMessage>? _cachedEntryMsgsRef;
  List<CallHistoryEntry>? _cachedEntryCallsRef;
  int _cachedEntryMsgsLen = -1;
  String? _cachedEntryFirstMsgId;
  String? _cachedEntryLastMsgId;
  int _cachedEntryCallsLen = -1;
  String? _cachedEntryFirstCallId;
  String? _cachedEntryLastCallId;
  List<_TimelineEntry> _cachedEntries = const [];

  List<ChatMessage>? _derivedSourceMsgsRef;
  int _derivedSourceLen = -1;
  String? _derivedLastMsgId;
  String? _derivedRoomId;
  bool _derivedIsAdminRoom = false;
  String? _derivedServerName;
  List<ChatMessage> _cachedBotMessages = const [];
  List<ChatMessage> _cachedHumanAdminMessages = const [];
  bool _cachedHasUnavailableKeys = false;

  List<ChatMessage>? _gallerySourceMsgsRef;
  int _gallerySourceLen = -1;
  String? _galleryLastMsgId;
  List<ChatMessage> _cachedGalleryMessages = const [];

  List<RoomMember>? _cachedMembersRef;
  int _cachedMembersLen = -1;
  Map<String, String?> _cachedMemberAvatars = const {};

  final GlobalKey _timelineViewportKey = GlobalKey();
  final Map<String, GlobalKey> _dateSepKeys = {};
  List<_TimelineEntry> _latestEntries = const [];

  final Set<String> _selectedMsgIds = {};
  bool get _selectionMode => _selectedMsgIds.isNotEmpty;
  final Map<String, GlobalKey> _entryRowKeys = {};
  bool _isDragSelecting = false;
  bool _dragSelectValue = true;
  double? _lastDragGlobalY;
  Offset? _pointerDownPos;
  String? _pointerDownEntryKey;
  final Set<String> _dragVisitedEntryKeys = {};

  static const double _stickyRestTop = 10.0;
  static const double _stickyPillHeight = 24.0;
  static const String _unavailableKeyMarker =
      'Encrypted message (key unavailable on this device)';
  static const Duration _stickyHideDelay = Duration(milliseconds: 1100);
  static const Duration _stickyFadeDuration = Duration(milliseconds: 180);

  static const MethodChannel _windowChannel = MethodChannel('io.github.mirhajian.brisk/mini_panel');
  static const MethodChannel _nativeChannel = MethodChannel('io.github.mirhajian.brisk/native');
  static final DateFormat _monthDayFmt = DateFormat('MMMM d');
  static final DateFormat _monthDayYearFmt = DateFormat('MMMM d, y');
  static final DateFormat _lightboxDateFmt = DateFormat('MMM d, HH:mm');
  static const List<String> _quickEmojis = [
    '😀', '😂', '🥹', '😍', '🤩', '😎', '🤔', '😅',
    '👍', '👎', '👏', '🙏', '🔥', '✨', '🎉', '💯',
    '❤️', '💙', '💚', '🧡', '⚡', '🚀', '✅', '⚠️',
    '👀', '🎯', '💻', '🔒', '📎', '📞', '🎥', '🛠️',
  ];

  static String _formatDateHeader(DateTime dt, bool isRtl) {
    final local = dt.toLocal();
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    final target = DateTime.utc(local.year, local.month, local.day);
    final diffDays = today.difference(target).inDays;
    if (diffDays == 0) return isRtl ? 'امروز' : 'Today';
    if (diffDays == 1) return isRtl ? 'دیروز' : 'Yesterday';
    if (target.year == today.year) {
      return _monthDayFmt.format(local);
    }
    return _monthDayYearFmt.format(local);
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    widget.onRegisterEmojiInserter?.call(_insertEmoji);
  }

  @override
  void dispose() {
    _stickyHideTimer?.cancel();
    if (_lastReportedRoomId != null && _lastReportedScrolledUp == true) {
      widget.controller.setTimelineScrolledUp(_lastReportedRoomId!, false);
    }
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _composer.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _reportScrolledUp(String? roomId, bool scrolledUp) {
    if (roomId == null) return;
    if (_lastReportedRoomId == roomId && _lastReportedScrolledUp == scrolledUp) {
      return;
    }
    _lastReportedRoomId = roomId;
    _lastReportedScrolledUp = scrolledUp;
    widget.controller.setTimelineScrolledUp(roomId, scrolledUp);
  }

  void _scheduleStickyHide() {
    _stickyHideTimer?.cancel();
    _stickyHideTimer = Timer(_stickyHideDelay, () {
      if (!mounted || _isActivelyDragging) return;
      if (_stickyDateVisible) {
        setState(() => _stickyDateVisible = false);
      }
    });
  }

  void _updateStickyDate({bool fromScrollActivity = false}) {
    if (!mounted) return;
    final entries = _latestEntries;
    if (entries.isEmpty) {
      if (_stickyDateLabel != null || _stickyDateVisible || _stickyPushOffset != 0.0) {
        setState(() {
          _stickyDateLabel = null;
          _stickyDateVisible = false;
          _stickyPushOffset = 0.0;
        });
      }
      return;
    }

    final viewportCtx = _timelineViewportKey.currentContext;
    final viewportObj = viewportCtx?.findRenderObject();
    if (viewportObj is! RenderBox || !viewportObj.hasSize || !viewportObj.attached) {
      return;
    }
    final viewportTop = viewportObj.localToGlobal(Offset.zero).dy;

    int? topEntryIdx;
    double? topInlineSepTop;

    final startHint = (_lastTopEntryIdx - 24).clamp(0, entries.length - 1);
    for (var i = startHint; i < entries.length; i++) {
      final entry = entries[i];
      double? entryBottom;
      double? sepTop;

      final sepCtx = _dateSepKeys[entry.key]?.currentContext;
      if (sepCtx != null) {
        final sepObj = sepCtx.findRenderObject();
        if (sepObj is RenderBox && sepObj.hasSize && sepObj.attached) {
          sepTop = sepObj.localToGlobal(Offset.zero).dy - viewportTop;
          entryBottom = sepTop + sepObj.size.height;
        }
      }

      final rowCtx = _entryRowKeys[entry.key]?.currentContext;
      if (rowCtx != null) {
        final rowObj = rowCtx.findRenderObject();
        if (rowObj is RenderBox && rowObj.hasSize && rowObj.attached) {
          final rowBottom =
              (rowObj.localToGlobal(Offset.zero).dy - viewportTop) + rowObj.size.height;
          if (entryBottom == null || rowBottom > entryBottom) {
            entryBottom = rowBottom;
          }
        }
      }

      if (entryBottom != null && entryBottom > 0.0) {
        topEntryIdx = i;
        topInlineSepTop = sepTop;
        break;
      }
    }

    if (topEntryIdx == null && startHint > 0) {
      for (var i = 0; i < startHint; i++) {
        final entry = entries[i];
        double? entryBottom;
        double? sepTop;

        final sepCtx = _dateSepKeys[entry.key]?.currentContext;
        if (sepCtx != null) {
          final sepObj = sepCtx.findRenderObject();
          if (sepObj is RenderBox && sepObj.hasSize && sepObj.attached) {
            sepTop = sepObj.localToGlobal(Offset.zero).dy - viewportTop;
            entryBottom = sepTop + sepObj.size.height;
          }
        }

        final rowCtx = _entryRowKeys[entry.key]?.currentContext;
        if (rowCtx != null) {
          final rowObj = rowCtx.findRenderObject();
          if (rowObj is RenderBox && rowObj.hasSize && rowObj.attached) {
            final rowBottom =
                (rowObj.localToGlobal(Offset.zero).dy - viewportTop) + rowObj.size.height;
            if (entryBottom == null || rowBottom > entryBottom) {
              entryBottom = rowBottom;
            }
          }
        }

        if (entryBottom != null && entryBottom > 0.0) {
          topEntryIdx = i;
          topInlineSepTop = sepTop;
          break;
        }
      }
    }

    if (topEntryIdx == null) return;
    _lastTopEntryIdx = topEntryIdx;

    final topEntry = entries[topEntryIdx];
    final nextLabel = _formatDateHeader(
      topEntry.timestamp,
      widget.controller.strings.isRtl,
    );

    final inlineSepVisibleAtTop =
        topInlineSepTop != null && topInlineSepTop >= 0.0 && topInlineSepTop < 44.0;

    double nextPushOffset = 0.0;
    const bandBottom = _stickyRestTop + _stickyPillHeight;
    if (!inlineSepVisibleAtTop) {
      for (var i = topEntryIdx + 1; i < entries.length; i++) {
        final sepCtx = _dateSepKeys[entries[i].key]?.currentContext;
        if (sepCtx == null) continue;
        final sepObj = sepCtx.findRenderObject();
        if (sepObj is! RenderBox || !sepObj.hasSize || !sepObj.attached) continue;
        final sepTop = sepObj.localToGlobal(Offset.zero).dy - viewportTop;
        final sepBottom = sepTop + sepObj.size.height;
        if (sepTop <= bandBottom && sepBottom > 0.0) {
          nextPushOffset = (sepTop - bandBottom).clamp(-bandBottom, 0.0);
        }
        break;
      }
    }

    var nextVisible = _stickyDateVisible;
    if (inlineSepVisibleAtTop) {
      _stickyHideTimer?.cancel();
      nextVisible = false;
      nextPushOffset = 0.0;
    } else if (fromScrollActivity) {
      nextVisible = true;
    }

    if (nextLabel != _stickyDateLabel ||
        nextVisible != _stickyDateVisible ||
        (nextPushOffset - _stickyPushOffset).abs() > 1.0) {
      setState(() {
        _stickyDateLabel = nextLabel;
        _stickyDateVisible = nextVisible;
        _stickyPushOffset = nextPushOffset;
      });
    }
  }

  void _onScroll() {
    final hasClients = _scrollController.hasClients;
    final offset = hasClients ? _scrollController.offset : 0.0;
    final shouldShow = hasClients && offset > 120;
    final isScrolledUp = hasClients && offset > 80;
    _reportScrolledUp(widget.controller.selectedRoomId, isScrolledUp);

    final msgs = widget.controller.currentMessages;
    if (hasClients && msgs.isNotEmpty) {
      final pos = _scrollController.position;
      // Auto-paginate older history smoothly when reaching the top edge.
      final room = widget.controller.selectedRoom;
      if (room != null &&
          !room.isInvite &&
          !(room.isAdminRoom && widget.controller.adminConsoleMode) &&
          !widget.controller.isLoadingOlderMessages &&
          pos.maxScrollExtent > 0 &&
          pos.pixels >= pos.maxScrollExtent - 40) {
        widget.controller.loadOlderMessages(room.id);
      }
    }

    if (shouldShow != _showScrollToBottom) {
      setState(() {
        _showScrollToBottom = shouldShow;
      });
    }

    final offsetChanged =
        _lastScrollOffset == null || (offset - _lastScrollOffset!).abs() > 1.0;
    if (offsetChanged) {
      _lastScrollOffset = offset;
      if (hasClients &&
          (_lastStickyMeasuredOffset == null ||
              (offset - _lastStickyMeasuredOffset!).abs() > 1.0)) {
        _lastStickyMeasuredOffset = offset;
        _updateStickyDate(fromScrollActivity: true);
        if (!_isActivelyDragging) {
          _scheduleStickyHide();
        }
      }
    }
  }

  void _scrollToBottom() {
    if (!_scrollController.hasClients) return;
    if (widget.controller.animationsEnabled) {
      _scrollController.animateTo(
        0,
        duration: BriskDurations.normal,
        curve: BriskCurves.snappy,
      );
    } else {
      _scrollController.jumpTo(0);
    }
  }

  void _syncDraftForRoom(String roomId) {
    if (_loadedRoomId == roomId) return;
    final previousRoomId = _loadedRoomId;
    _loadedRoomId = roomId;
    _stickyHideTimer?.cancel();
    _stickyDateLabel = null;
    _stickyDateVisible = false;
    _stickyPushOffset = 0.0;
    _isActivelyDragging = false;
    _lastScrollOffset = null;
    _lastStickyMeasuredOffset = null;
    _lastTopEntryIdx = 0;
    _showScrollToBottom = false;
    _selectedMsgIds.clear();
    _entryRowKeys.clear();
    _dateSepKeys.clear();
    _latestEntries = const [];
    _cachedEntryRoomId = null;
    _cachedEntryMsgsRef = null;
    _cachedEntryCallsRef = null;
    _cachedEntries = const [];
    _derivedSourceMsgsRef = null;
    _gallerySourceMsgsRef = null;
    _cachedGalleryMessages = const [];
    _cachedMembersRef = null;
    _cachedMemberAvatars = const {};
    _isDragSelecting = false;
    _dragVisitedEntryKeys.clear();
    _pointerDownPos = null;
    _pointerDownEntryKey = null;
    _lastDragGlobalY = null;
    _composer.text = widget.controller.draftFor(roomId);
    _composer.selection = TextSelection.collapsed(offset: _composer.text.length);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (previousRoomId != null) {
        _reportScrolledUp(previousRoomId, false);
      }
      _reportScrolledUp(roomId, false);
      _updateStickyDate(fromScrollActivity: false);
      final room = widget.controller.selectedRoom;
      if (room != null && !room.isInvite) {
        _focusNode.requestFocus();
      }
    });
  }

  void _syncEditingText() {
    final editing = widget.controller.editingMessage;
    if (editing?.id != _lastEditingId) {
      _lastEditingId = editing?.id;
      if (editing != null) {
        _composer.text = editing.body;
        _composer.selection = TextSelection.collapsed(offset: editing.body.length);
        _focusNode.requestFocus();
      }
    }
  }

  void _insertEmoji(String emoji) {
    final text = _composer.text;
    final sel = _composer.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final updated = text.replaceRange(start, end, emoji);
    _composer.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
    final roomId = widget.controller.selectedRoomId;
    if (roomId != null) widget.controller.updateDraft(roomId, updated);
    _focusNode.requestFocus();
  }

  final Set<String> _deletingIds = {};

  String _previewForDelete(ChatMessage msg, bool isRtl) {
    final body = msg.body.trim();
    if (body.isNotEmpty) {
      return body.length > 100 ? '${body.substring(0, 100)}…' : body;
    }
    final filename = msg.mediaFilename?.trim();
    if (filename != null && filename.isNotEmpty) {
      return filename.length > 100 ? '${filename.substring(0, 100)}…' : filename;
    }
    switch (msg.mediaKind) {
      case 'image':
        return isRtl ? 'تصویر' : 'Photo';
      case 'video':
        return isRtl ? 'ویدیو' : 'Video';
      case 'audio':
        return isRtl ? 'پیام صوتی' : 'Audio';
      case 'file':
        return isRtl ? 'فایل' : 'File';
      default:
        return isRtl ? 'این پیام حذف خواهد شد.' : 'This message will be deleted.';
    }
  }

  Future<void> _animateDelete(ChatMessage msg) async {
    final isRtl = widget.controller.strings.isRtl;
    final confirmed = await showBriskDeleteConfirmDialog(
      context,
      title: isRtl ? 'حذف پیام؟' : 'Delete message?',
      message: _previewForDelete(msg, isRtl),
      confirmLabel: isRtl ? 'حذف' : 'Delete',
      cancelLabel: isRtl ? 'لغو' : 'Cancel',
      destructive: true,
      isRtl: isRtl,
    );
    if (!confirmed || !mounted) return;
    if (widget.controller.animationsEnabled) {
      setState(() => _deletingIds.add(msg.id));
      await Future<void>.delayed(const Duration(milliseconds: 190));
    }
    await widget.controller.deleteMessage(msg);
    if (mounted) {
      setState(() {
        _deletingIds.remove(msg.id);
        _selectedMsgIds.remove(msg.id);
      });
    }
  }

  Future<void> _animateDeleteMany(List<ChatMessage> msgs) async {
    if (msgs.isEmpty) return;
    if (msgs.length == 1) {
      await _animateDelete(msgs.first);
      return;
    }
    final isRtl = widget.controller.strings.isRtl;
    final confirmed = await showBriskDeleteConfirmDialog(
      context,
      title: isRtl ? 'حذف ${msgs.length} پیام؟' : 'Delete ${msgs.length} messages?',
      message: isRtl ? 'این عمل قابل بازگشت نیست.' : 'This cannot be undone.',
      confirmLabel: isRtl ? 'حذف' : 'Delete',
      cancelLabel: isRtl ? 'لغو' : 'Cancel',
      destructive: true,
      isRtl: isRtl,
    );
    if (!confirmed || !mounted) return;
    final ids = msgs.map((m) => m.id).toList(growable: false);
    if (widget.controller.animationsEnabled) {
      setState(() => _deletingIds.addAll(ids));
      await Future<void>.delayed(const Duration(milliseconds: 190));
    }
    for (final msg in msgs) {
      await widget.controller.deleteMessage(msg);
    }
    if (mounted) {
      setState(() {
        _deletingIds.removeAll(ids);
        _selectedMsgIds.removeAll(ids);
      });
    }
  }

  GlobalKey _keyForEntry(String entryKey) =>
      _entryRowKeys.putIfAbsent(entryKey, GlobalKey.new);

  GlobalKey _keyForDateSep(String entryKey) =>
      _dateSepKeys.putIfAbsent(entryKey, GlobalKey.new);

  void _clearSelection() {
    if (_selectedMsgIds.isEmpty) return;
    setState(() {
      _selectedMsgIds.clear();
      _isDragSelecting = false;
      _dragVisitedEntryKeys.clear();
    });
  }

  void _startSelectionForEntry(_TimelineEntry entry) {
    if (entry.isCall) return;
    setState(() {
      _selectedMsgIds.addAll(entry.messageIds);
    });
  }

  void _toggleSelectionForEntry(_TimelineEntry entry) {
    if (entry.isCall) return;
    setState(() {
      final allSelected = entry.messageIds.every(_selectedMsgIds.contains);
      if (allSelected) {
        _selectedMsgIds.removeAll(entry.messageIds);
      } else {
        _selectedMsgIds.addAll(entry.messageIds);
      }
    });
  }

  _TimelineEntry? _entryAtGlobalY(double y, List<_TimelineEntry> entries) {
    for (final entry in entries) {
      if (entry.isCall) continue;
      final ctx = _entryRowKeys[entry.key]?.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.hasSize || !box.attached) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      final bottom = top + box.size.height;
      if (y >= top && y <= bottom) return entry;
    }
    return null;
  }

  void _applyDragSelectionBetween(
    double y1,
    double y2,
    List<_TimelineEntry> entries,
  ) {
    final minY = y1 < y2 ? y1 : y2;
    final maxY = y1 < y2 ? y2 : y1;
    var changed = false;
    for (final entry in entries) {
      if (entry.isCall) continue;
      if (_dragVisitedEntryKeys.contains(entry.key)) continue;
      final ctx = _entryRowKeys[entry.key]?.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.hasSize || !box.attached) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      final bottom = top + box.size.height;
      if (bottom >= minY && top <= maxY) {
        _dragVisitedEntryKeys.add(entry.key);
        if (_dragSelectValue) {
          for (final id in entry.messageIds) {
            if (_selectedMsgIds.add(id)) changed = true;
          }
        } else {
          for (final id in entry.messageIds) {
            if (_selectedMsgIds.remove(id)) changed = true;
          }
        }
      }
    }
    if (changed && mounted) setState(() {});
  }

  static File? _resolveLocalFile(String mediaSourceJson) {
    if (!mediaSourceJson.startsWith('file://')) return null;
    final uri = Uri.tryParse(mediaSourceJson);
    if (uri != null && uri.scheme == 'file') {
      return File.fromUri(uri);
    }
    final rawPath = mediaSourceJson.substring('file://'.length);
    if (rawPath.isEmpty) return null;
    return File(Uri.decodeFull(rawPath));
  }

  static String? _localPathFromMediaSource(String? mediaSourceJson) {
    if (mediaSourceJson == null) return null;
    return _resolveLocalFile(mediaSourceJson)?.path;
  }

  static bool _isAlbumEligible(ChatMessage msg) {
    if (msg.mediaKind != 'image' && msg.mediaKind != 'video') return false;
    if (MessageBubble.isStickerMessage(msg)) return false;
    final src = msg.mediaSourceJson;
    return src != null && src.isNotEmpty;
  }

  String? _avatarUrlForMember(List<RoomMember> members, String senderId) {
    if (!identical(members, _cachedMembersRef) || members.length != _cachedMembersLen) {
      _cachedMembersRef = members;
      _cachedMembersLen = members.length;
      final map = <String, String?>{};
      for (final m in members) {
        map[m.userId] = m.avatarUrl;
      }
      _cachedMemberAvatars = map;
    }
    return _cachedMemberAvatars[senderId];
  }

  void _syncDerivedRoomMessages({
    required String roomId,
    required bool isAdminRoom,
    required String serverName,
    required List<ChatMessage> allRoomMessages,
  }) {
    final lastId = allRoomMessages.isNotEmpty ? allRoomMessages.last.id : null;
    if (identical(allRoomMessages, _derivedSourceMsgsRef) &&
        allRoomMessages.length == _derivedSourceLen &&
        lastId == _derivedLastMsgId &&
        roomId == _derivedRoomId &&
        isAdminRoom == _derivedIsAdminRoom &&
        serverName == _derivedServerName) {
      return;
    }
    _derivedSourceMsgsRef = allRoomMessages;
    _derivedSourceLen = allRoomMessages.length;
    _derivedLastMsgId = lastId;
    _derivedRoomId = roomId;
    _derivedIsAdminRoom = isAdminRoom;
    _derivedServerName = serverName;
    if (isAdminRoom) {
      _cachedBotMessages = allRoomMessages
          .where((m) => AdminResponseParser.isBotThreadMessage(m, serverName: serverName))
          .toList(growable: false);
      _cachedHumanAdminMessages = allRoomMessages
          .where((m) =>
              !AdminResponseParser.isBotThreadMessage(m, serverName: serverName) ||
              AdminResponseParser.isImportantBotAlert(m, serverName: serverName))
          .toList(growable: false);
    } else {
      _cachedBotMessages = const <ChatMessage>[];
      _cachedHumanAdminMessages = allRoomMessages;
    }
    _cachedHasUnavailableKeys =
        allRoomMessages.any((m) => m.body.contains(_unavailableKeyMarker));
  }

  List<ChatMessage> _galleryMessagesFor(List<ChatMessage> messages) {
    final lastId = messages.isNotEmpty ? messages.last.id : null;
    if (identical(messages, _gallerySourceMsgsRef) &&
        messages.length == _gallerySourceLen &&
        lastId == _galleryLastMsgId) {
      return _cachedGalleryMessages;
    }
    _gallerySourceMsgsRef = messages;
    _gallerySourceLen = messages.length;
    _galleryLastMsgId = lastId;
    _cachedGalleryMessages = messages
        .where((m) =>
            m.mediaKind == 'image' &&
            !MessageBubble.isStickerMessage(m) &&
            m.mediaSourceJson != null &&
            m.mediaSourceJson!.isNotEmpty)
        .toList(growable: false);
    return _cachedGalleryMessages;
  }

  List<_TimelineEntry> _buildTimelineEntries(
    List<ChatMessage> messages, [
    List<CallHistoryEntry> callEntries = const [],
    String? roomId,
    bool isBotThread = false,
  ]) {
    final firstMsgId = messages.isNotEmpty ? messages.first.id : null;
    final lastMsgId = messages.isNotEmpty ? messages.last.id : null;
    final firstCallId = callEntries.isNotEmpty ? callEntries.first.id : null;
    final lastCallId = callEntries.isNotEmpty ? callEntries.last.id : null;

    if (identical(messages, _cachedEntryMsgsRef) &&
        identical(callEntries, _cachedEntryCallsRef) &&
        roomId == _cachedEntryRoomId &&
        isBotThread == _cachedEntryBotThread &&
        messages.length == _cachedEntryMsgsLen &&
        firstMsgId == _cachedEntryFirstMsgId &&
        lastMsgId == _cachedEntryLastMsgId &&
        callEntries.length == _cachedEntryCallsLen &&
        firstCallId == _cachedEntryFirstCallId &&
        lastCallId == _cachedEntryLastCallId) {
      return _cachedEntries;
    }

    final structureUnchanged = roomId == _cachedEntryRoomId &&
        isBotThread == _cachedEntryBotThread &&
        messages.length == _cachedEntryMsgsLen &&
        firstMsgId == _cachedEntryFirstMsgId &&
        lastMsgId == _cachedEntryLastMsgId &&
        callEntries.length == _cachedEntryCallsLen &&
        firstCallId == _cachedEntryFirstCallId &&
        lastCallId == _cachedEntryLastCallId;

    if (structureUnchanged) {
      _cachedEntryMsgsRef = messages;
      _cachedEntryCallsRef = callEntries;
      Map<String, ChatMessage>? byId;
      for (var i = 0; i < _cachedEntries.length; i++) {
        final entry = _cachedEntries[i];
        if (entry.isCall) continue;
        byId ??= {for (final m in messages) m.id: m};
        if (entry.isAlbum) {
          var changed = false;
          for (final item in entry.items) {
            final updated = byId[item.id];
            if (updated != null && !identical(item, updated)) {
              changed = true;
              break;
            }
          }
          if (changed) {
            _cachedEntries[i] = _TimelineEntry.album(
              [for (final item in entry.items) byId[item.id] ?? item],
            );
          }
        } else {
          final single = entry.singleMessage!;
          final updated = byId[single.id];
          if (updated != null && !identical(single, updated)) {
            _cachedEntries[i] = _TimelineEntry.single(updated);
          }
        }
      }
      return _cachedEntries;
    }

    final entries = <_TimelineEntry>[];
    var i = 0;
    while (i < messages.length) {
      final cur = messages[i];
      if (_isAlbumEligible(cur)) {
        final group = <ChatMessage>[cur];
        var j = i + 1;
        while (j < messages.length) {
          final next = messages[j];
          if (!_isAlbumEligible(next)) break;
          if (next.senderId != cur.senderId) break;
          if (!_sameDay(group.last.timestamp, next.timestamp)) break;
          if ((next.timestampMs - group.last.timestampMs).abs() >= 45000) break;
          group.add(next);
          j++;
        }
        if (group.length >= 2) {
          entries.add(_TimelineEntry.album(group));
          i = j;
          continue;
        }
      }
      entries.add(_TimelineEntry.single(cur));
      i++;
    }
    if (callEntries.isNotEmpty) {
      for (final ce in callEntries) {
        entries.add(_TimelineEntry.call(ce));
      }
      entries.sort((a, b) {
        final byTs = a.timestampMs.compareTo(b.timestampMs);
        if (byTs != 0) return byTs;
        if (a.isCall != b.isCall) return a.isCall ? 1 : -1;
        return a.key.compareTo(b.key);
      });
    }

    _cachedEntryRoomId = roomId;
    _cachedEntryBotThread = isBotThread;
    _cachedEntryMsgsRef = messages;
    _cachedEntryCallsRef = callEntries;
    _cachedEntryMsgsLen = messages.length;
    _cachedEntryFirstMsgId = firstMsgId;
    _cachedEntryLastMsgId = lastMsgId;
    _cachedEntryCallsLen = callEntries.length;
    _cachedEntryFirstCallId = firstCallId;
    _cachedEntryLastCallId = lastCallId;
    _cachedEntries = entries;
    return entries;
  }

  MediaLightboxItem _lightboxItemForMessage(ChatMessage m) {
    final c = widget.controller;
    final src = m.mediaSourceJson;
    final caption = MessageBubble.shouldSuppressCaption(m) ? null : m.body.trim();
    return MediaLightboxItem(
      filename: m.mediaFilename,
      loader: () async {
        if (src == null || src.isEmpty) return null;
        final file = _resolveLocalFile(src);
        if (file != null) {
          try {
            if (await file.exists()) return await file.readAsBytes();
          } catch (_) {}
          return null;
        }
        return c.getMediaBytes(src);
      },
      title: m.senderName,
      subtitle: _lightboxDateFmt.format(m.timestamp),
      caption: (caption != null && caption.isNotEmpty) ? caption : null,
    );
  }

  void _openGalleryForMessage(
    ChatMessage target,
    List<ChatMessage> galleryMessages,
  ) {
    final idx = galleryMessages.indexWhere((m) => m.id == target.id);
    final itemsSource = idx >= 0 ? galleryMessages : <ChatMessage>[target];
    final initialIndex = idx >= 0 ? idx : 0;
    showMediaGalleryLightbox(
      context: context,
      items: itemsSource.map(_lightboxItemForMessage).toList(growable: false),
      initialIndex: initialIndex,
    );
  }

  Future<void> _handleSend() async {
    final c = widget.controller;
    final room = c.selectedRoom;
    final raw = _composer.text;
    if (room == null || raw.trim().isEmpty) return;

    final explicitBot = raw.trim().startsWith('@conduit:') || raw.trim().startsWith('!admin');
    final sendAsBot = room.isAdminRoom && (c.adminBotThread || explicitBot);

    if (sendAsBot && c.editingMessage == null) {
      final server = c.session?.serverName ?? 'example.com';
      final formatted = AdminCommands.formatCommand(raw, server);
      final warning = AdminCommands.destructiveWarning(formatted, serverName: server);
      if (warning != null) {
        final ok = await confirmDestructiveAdminCommand(
          context: context,
          strings: c.strings,
          command: formatted,
          warningReason: warning,
        );
        if (!ok) return;
      }
    }

    _composer.clear();
    setState(() => _showEmojiPicker = false);
    await c.sendMessage(raw, forcePlainText: room.isAdminRoom && !sendAsBot);
    _focusNode.requestFocus();
  }

  Future<void> _pickAndSendFile() async {
    final file = await openFile();
    if (file == null || !mounted) return;
    final item = MediaDraftItem.fromPath(file.path);
    if (item.isImage || item.isVideo) {
      await _openMediaSendAndDeliver([item], initialCompress: true);
      return;
    }
    final mime = file.mimeType ?? _guessMime(file.name);
    await widget.controller.sendFile(
      filePath: file.path,
      filename: file.name,
      mimeType: mime,
    );
  }

  Future<void> _openMediaSendAndDeliver(
    List<MediaDraftItem> items, {
    bool initialCompress = true,
  }) async {
    if (!mounted || items.isEmpty) return;
    final c = widget.controller;
    final result = await showMediaSendDialog(
      context,
      items: items,
      initialCompress: initialCompress,
      isRtl: c.strings.isRtl,
      animationsEnabled: c.animationsEnabled,
    );
    if (result == null || result.items.isEmpty) return;
    final caption = result.caption.trim();
    if (result.items.length > 1) {
      await c.sendMediaBatch(
        items: result.items
            .map((it) => (
                  filePath: it.path,
                  filename: it.filename,
                  mimeType: result.compress ? it.mimeType : 'application/octet-stream',
                ))
            .toList(growable: false),
        caption: caption,
      );
    } else {
      final it = result.items.first;
      await c.sendFile(
        filePath: it.path,
        filename: it.filename,
        mimeType: result.compress ? it.mimeType : 'application/octet-stream',
        caption: caption,
      );
    }
  }

  Future<bool> _handlePasteFromClipboard() async {
    try {
      final img = await _nativeChannel.invokeMethod<Map>('readClipboardImage');
      if (img != null) {
        final path = img['path'] as String?;
        final filename = img['filename'] as String? ?? 'clipboard.png';
        final mime = img['mimeType'] as String? ?? 'image/png';
        if (path != null && path.isNotEmpty) {
          await _openMediaSendAndDeliver([
            MediaDraftItem(
              path: path,
              filename: filename,
              mimeType: mime,
              isImage: true,
              isVideo: false,
            ),
          ]);
          return true;
        }
      }
      final files = await _nativeChannel.invokeMethod<List>('readClipboardFiles');
      final paths = files?.whereType<String>().toList() ?? const <String>[];
      if (paths.isNotEmpty) {
        await _openMediaSendAndDeliver(paths.map(MediaDraftItem.fromPath).toList());
        return true;
      }
    } catch (_) {}
    return false;
  }

  String _guessMime(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.mp4')) return 'video/mp4';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.mp3')) return 'audio/mpeg';
    if (lower.endsWith('.ogg') || lower.endsWith('.opus')) return 'audio/ogg';
    if (lower.endsWith('.pdf')) return 'application/pdf';
    return 'application/octet-stream';
  }

  Future<void> _showForwardDialog(ChatMessage msg) async {
    final c = widget.controller;
    final result = await showForwardMessageDialog(
      context: context,
      rooms: c.allRooms,
      message: msg,
      currentRoomId: msg.roomId,
      isRtl: c.strings.isRtl,
      animate: c.animationsEnabled,
      avatarBytesForRoom: (r) => c.cachedAvatarBytes(r.avatarUrl),
      avatarLoaderForRoom: (r) async =>
          r.avatarUrl != null ? c.getAvatarBytes(r.avatarUrl!) : null,
    );
    if (result == null) return;
    await c.forwardMessageToTargets(
      message: msg,
      targetRoomIds: result.targetRoomIds,
      includeSavedMessages: result.includeSavedMessages,
      hideSender: result.hideSender,
      comment: result.comment,
    );
  }

  Future<void> _forwardMessages(List<ChatMessage> msgs) async {
    if (msgs.isEmpty) return;
    if (msgs.length == 1) {
      await _showForwardDialog(msgs.first);
      _clearSelection();
      return;
    }
    final c = widget.controller;
    final result = await showForwardMessageDialog(
      context: context,
      rooms: c.allRooms,
      message: msgs.first,
      currentRoomId: msgs.first.roomId,
      isRtl: c.strings.isRtl,
      animate: c.animationsEnabled,
      avatarBytesForRoom: (r) => c.cachedAvatarBytes(r.avatarUrl),
      avatarLoaderForRoom: (r) async =>
          r.avatarUrl != null ? c.getAvatarBytes(r.avatarUrl!) : null,
    );
    if (result == null) return;
    for (var i = 0; i < msgs.length; i++) {
      await c.forwardMessageToTargets(
        message: msgs[i],
        targetRoomIds: result.targetRoomIds,
        includeSavedMessages: result.includeSavedMessages,
        hideSender: result.hideSender,
        comment: i == msgs.length - 1 ? result.comment : '',
      );
    }
    _clearSelection();
  }

  void _copySelectedMessages(List<ChatMessage> msgs) {
    if (msgs.isEmpty) return;
    final text = msgs
        .map((m) {
          final body = m.body.trim();
          if (body.isNotEmpty) return body;
          return m.mediaFilename ?? '';
        })
        .where((s) => s.isNotEmpty)
        .join('\n');
    if (text.isNotEmpty) {
      Clipboard.setData(ClipboardData(text: text));
    }
    final isRtl = widget.controller.strings.isRtl;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isRtl
              ? '${msgs.length} پیام کپی شد'
              : '${msgs.length} message${msgs.length == 1 ? '' : 's'} copied',
        ),
        duration: const Duration(milliseconds: 1400),
      ),
    );
    _clearSelection();
  }

  void _saveSelectedMessages(RoomSummary room, List<ChatMessage> msgs) {
    if (msgs.isEmpty) return;
    final c = widget.controller;
    for (final m in msgs) {
      c.savedMessagesStore.addForwarded(
        text: m.body,
        sourceRoom: room.displayName,
        sourceSender: m.senderName,
      );
    }
    final isRtl = c.strings.isRtl;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isRtl
              ? '${msgs.length} پیام در پیام‌های ذخیره‌شده قرار گرفت'
              : 'Saved ${msgs.length} message${msgs.length == 1 ? '' : 's'} to Saved Messages',
        ),
        duration: const Duration(milliseconds: 1600),
      ),
    );
    _clearSelection();
  }

  Color _avatarBase(String id) {
    const palette = [
      Color(0xFF4F8FF7),
      Color(0xFF39A87B),
      Color(0xFFE08B3E),
      Color(0xFFD9647A),
      Color(0xFF816EE8),
      Color(0xFF3FA6B8),
    ];
    final hash = id.codeUnits.fold<int>(0, (acc, c) => (acc * 37 + c) & 0x7fffffff);
    return palette[hash % palette.length];
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final p = context.palette;
    final room = c.selectedRoom;
    final animate = c.animationsEnabled;

    if (room == null) {
      return ChatWallpaperLayer(
        wallpaper: c.wallpaper,
        baseColor: p.chatBg,
        accent: p.accent,
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: p.datePillBg,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Text(s.selectChat, style: TextStyle(color: p.datePillText, fontSize: 13)),
          ),
        ),
      );
    }

    _syncDraftForRoom(room.id);
    _syncEditingText();
    final isConsoleOpen = room.isAdminRoom && c.adminConsoleMode;
    final isBotThread = room.isAdminRoom && c.adminBotThread;
    final serverName = c.session?.serverName ?? 'example.com';
    final allRoomMessages = c.currentMessages;
    _syncDerivedRoomMessages(
      roomId: room.id,
      isAdminRoom: room.isAdminRoom,
      serverName: serverName,
      allRoomMessages: allRoomMessages,
    );
    final botMessages = _cachedBotMessages;
    final humanAdminMessages = _cachedHumanAdminMessages;

    if (room.isAdminRoom && !isConsoleOpen && isBotThread && botMessages.isNotEmpty) {
      c.markBotThreadSeen(room.id, botMessages.last.timestampMs);
    }
    final seenBotTs = c.lastSeenBotTsForRoom(room.id);
    final unreadBotCount = room.isAdminRoom && !(!isConsoleOpen && isBotThread)
        ? botMessages.where((m) => m.timestampMs > seenBotTs && !m.isOwn).length
        : 0;

    final messages = room.isAdminRoom
        ? (isBotThread ? botMessages : humanAdminMessages)
        : allRoomMessages;
    final hasUnavailableKeyMessages = !room.isInvite &&
        !isConsoleOpen &&
        _cachedHasUnavailableKeys;
    final galleryMessages = _galleryMessagesFor(messages);
    final members = c.currentMembers;
    final selectedMessages = _selectedMsgIds.isEmpty
        ? const <ChatMessage>[]
        : messages
            .where((m) => _selectedMsgIds.contains(m.id))
            .toList(growable: false);
    final allSelectedAreOwn =
        selectedMessages.isNotEmpty && selectedMessages.every((m) => m.isOwn);
    final pending = c.currentPending;
    final pinnedMsg = room.pinnedEventIds.isNotEmpty
        ? c.findMessageById(room.id, room.pinnedEventIds.last)
        : null;
    final isMacOS = !kIsWeb && Platform.isMacOS;
    final useCtrlShortcuts = !kIsWeb && (Platform.isWindows || Platform.isLinux);
    final searchInChatLabel =
        useCtrlShortcuts ? s.searchInChat.replaceAll('⌘', 'Ctrl+') : s.searchInChat;
    final needsTrafficLightInset =
        isMacOS && (widget.showBackButton || widget.reserveTrafficLightSpace);
    final headerAvatarColor = room.isAdminRoom ? const Color(0xFFE88D38) : _avatarBase(room.id);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_selectionMode) _clearSelection();
        },
      },
      child: ChatWallpaperLayer(
      wallpaper: c.wallpaper,
      baseColor: p.chatBg,
      accent: p.accent,
      child: Column(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onPanStart: (_) {
              if (isMacOS) {
                _windowChannel.invokeMethod<void>('startDrag').catchError((_) {});
              }
            },
            child: Container(
            height: needsTrafficLightInset ? 84 : 58,
            padding: EdgeInsets.fromLTRB(
              12,
              needsTrafficLightInset ? 30 : 6,
              10,
              0,
            ),
            decoration: BoxDecoration(
              color: p.headerBg,
              border: Border(bottom: BorderSide(color: p.divider)),
            ),
            child: Row(
              children: [
                if (widget.showBackButton && widget.onBack != null)
                  PressScale(
                    enabled: animate,
                    onTap: widget.onBack,
                    child: Tooltip(
                      message: s.back,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                        child: Icon(
                          s.isRtl ? Icons.arrow_forward_ios_rounded : Icons.arrow_back_ios_new_rounded,
                          size: 17,
                          color: p.accent,
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: widget.onToggleInfo ?? c.toggleInfoPanel,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          BriskAvatar(
                            initials: room.initials,
                            color: headerAvatarColor,
                            size: 36,
                            showStatusDot: room.isDirect &&
                                (() {
                                  final peerId = c.directPeerUserId(room);
                                  return peerId != null && c.presenceStore.isUserOnline(peerId);
                                })(),
                            statusDotColor: const Color(0xFF34C759),
                            imageBytes: c.cachedAvatarBytes(room.avatarUrl),
                            imageKey: room.avatarUrl,
                            imageLoader: room.avatarUrl != null
                                ? () => c.getAvatarBytes(room.avatarUrl!)
                                : null,
                            child: room.isAdminRoom
                                ? const Icon(Icons.terminal_rounded, color: Colors.white, size: 17)
                                : null,
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        room.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 14,
                                          letterSpacing: -0.1,
                                        ),
                                      ),
                                    ),
                                    if (room.isEncrypted) ...[
                                      const SizedBox(width: 5),
                                      const BriskLockGlyph(size: 12, color: Color(0xFF3CCB7F)),
                                    ],
                                    if (room.isAdminRoom) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                        decoration: BoxDecoration(
                                          color: Colors.orangeAccent.withValues(alpha: 0.2),
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          s.adminBadge,
                                          style: const TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.orangeAccent,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                () {
                                  final typing = c.typingLabelForRoom(room.id);
                                  if (typing != null) {
                                    return Text(
                                      typing,
                                      style: TextStyle(
                                        fontSize: 11.2,
                                        color: p.accent,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    );
                                  }
                                  if (room.isDirect) {
                                    final peerId = c.directPeerUserId(room);
                                    final peerInfo = peerId != null
                                        ? c.presenceStore.profileFor(peerId)
                                        : null;
                                    if (peerInfo != null) {
                                      final label = formatLastSeen(
                                        peerInfo,
                                        isRtl: s.isRtl,
                                        privacy: c.presenceStore.lastSeenPrivacy,
                                      );
                                      return Text(
                                        label,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: peerInfo.isOnline ? p.accent : p.mutedText,
                                          fontWeight: peerInfo.isOnline
                                              ? FontWeight.w500
                                              : FontWeight.w400,
                                        ),
                                      );
                                    }
                                    return Text(
                                      room.isEncrypted
                                          ? (s.isRtl ? 'گفتگوی خصوصی رمزنگاری‌شده' : 'Private chat · encrypted')
                                          : (s.isRtl ? 'گفتگوی خصوصی' : 'Private chat'),
                                      style: TextStyle(fontSize: 11, color: p.mutedText),
                                    );
                                  }
                                  return Text(
                                    '${room.memberCount} ${s.members}',
                                    style: TextStyle(fontSize: 11, color: p.mutedText),
                                  );
                                }(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (widget.callController != null && !room.isAdminRoom && !room.isInvite) ...[
                  if (!room.isDirect)
                    IconButton(
                      tooltip: s.isRtl ? 'صحنه تماس گروهی' : 'Group call stage',
                      style: IconButton.styleFrom(
                        hoverColor: p.hoverChat,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: BriskGroupCallGlyph(
                        size: 20,
                        color: (widget.callController!.isInCall &&
                                widget.callController!.roomId == room.id &&
                                widget.callController!.isGroupCall)
                            ? p.accent
                            : p.mutedText,
                        active: widget.callController!.isInCall &&
                            widget.callController!.roomId == room.id &&
                            widget.callController!.isGroupCall,
                        animate: animate,
                      ),
                      onPressed: () async {
                        final discovery = await c.matrixService.checkMatrixRtcSupport();
                        if (!context.mounted) return;
                        final selfName = c.session?.userId.split(':').first.replaceFirst('@', '') ?? 'You';
                        final otherNames = c.currentMembers
                            .where((m) => m.userId != c.session?.userId)
                            .map((m) => m.displayName)
                            .toList();
                        final layoutCtrl = GroupCallLayoutController(
                          initialTiles: buildPreviewTiles(selfName, otherNames),
                        );
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (routeCtx) => GroupCallStage(
                              roomName: room.displayName,
                              discovery: discovery,
                              layoutController: layoutCtrl,
                              onClose: () => Navigator.of(routeCtx).pop(),
                            ),
                          ),
                        );
                        layoutCtrl.dispose();
                      },
                    ),
                  IconButton(
                    tooltip: s.call,
                    style: IconButton.styleFrom(
                      hoverColor: p.hoverChat,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: BriskVoiceCallGlyph(
                      size: 19,
                      color: (widget.callController!.isInCall &&
                              widget.callController!.roomId == room.id &&
                              !widget.callController!.isVideo)
                          ? p.accent
                          : p.mutedText,
                      ringing: widget.callController!.isInCall &&
                          widget.callController!.roomId == room.id &&
                          !widget.callController!.isVideo,
                      animate: animate,
                    ),
                    onPressed: () => widget.callController!.startCall(
                      targetRoomId: room.id,
                      targetPeerName: room.displayName,
                      video: false,
                      isGroupCall: !room.isDirect,
                    ),
                  ),
                  IconButton(
                    tooltip: s.videoCall,
                    style: IconButton.styleFrom(
                      hoverColor: p.hoverChat,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: BriskVideoCallGlyph(
                      size: 20,
                      color: (widget.callController!.isInCall &&
                              widget.callController!.roomId == room.id &&
                              widget.callController!.isVideo)
                          ? p.accent
                          : p.mutedText,
                      live: widget.callController!.isInCall &&
                          widget.callController!.roomId == room.id &&
                          widget.callController!.isVideo,
                      animate: animate,
                    ),
                    onPressed: () => widget.callController!.startCall(
                      targetRoomId: room.id,
                      targetPeerName: room.displayName,
                      video: true,
                      isGroupCall: !room.isDirect,
                    ),
                  ),
                ],
                if (room.isAdminRoom && !room.isInvite) ...[
                  _AdminRoomModePill(
                    isConsole: isConsoleOpen,
                    isRtl: s.isRtl,
                    onChanged: (console) {
                      c.setAdminConsoleMode(console);
                      if (!console) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) _focusNode.requestFocus();
                        });
                      }
                    },
                  ),
                  const SizedBox(width: 6),
                ],
                if (!room.isAdminRoom || !isConsoleOpen)
                  IconButton(
                    tooltip: searchInChatLabel,
                    style: IconButton.styleFrom(
                      hoverColor: p.hoverChat,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: Icon(
                      Icons.search_rounded,
                      size: 19,
                      color: c.showInChatSearch ? p.accent : p.mutedText,
                    ),
                    onPressed: c.toggleInChatSearch,
                  ),
              ],
            ),
          ),
          ),
          AnimatedSize(
            duration: animate ? BriskDurations.fast : Duration.zero,
            curve: BriskCurves.easeOut,
            child: c.showInChatSearch
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: p.headerBg,
                      border: Border(bottom: BorderSide(color: p.divider)),
                    ),
                    child: SizedBox(
                      height: 34,
                      child: TextField(
                        autofocus: true,
                        onChanged: c.setInChatSearchQuery,
                        style: const TextStyle(fontSize: 12.5),
                        decoration: InputDecoration(
                          hintText: searchInChatLabel,
                          prefixIcon: const Icon(Icons.search_rounded, size: 16),
                          suffixIcon: IconButton(
                            padding: EdgeInsets.zero,
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: c.toggleInChatSearch,
                          ),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          if (pinnedMsg != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: p.headerBg.withValues(alpha: 0.96),
                border: Border(bottom: BorderSide(color: p.divider)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 2.5,
                    height: 26,
                    decoration: BoxDecoration(
                      color: p.accent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          s.pinnedMessage,
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.accent),
                        ),
                        Text(
                          pinnedMsg.body,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded, size: 15),
                    onPressed: () => c.togglePin(room, pinnedMsg),
                  ),
                ],
              ),
            ),
          if (room.isInvite)
            Expanded(
              child: InviteCardPanel(
                room: room,
                strings: s,
                busy: _inviteBusy,
                onAccept: () async {
                  setState(() => _inviteBusy = true);
                  try {
                    await c.acceptInvite(room.id);
                  } finally {
                    if (mounted) setState(() => _inviteBusy = false);
                  }
                },
                onDecline: () async {
                  setState(() => _inviteBusy = true);
                  try {
                    await c.declineInvite(room.id);
                  } finally {
                    if (mounted) setState(() => _inviteBusy = false);
                  }
                },
              ),
            )
          else if (room.isAdminRoom && isConsoleOpen)
            Expanded(
              child: AdminConsoleView(
                key: ValueKey('admin-console-${room.id}'),
                serverName: c.session?.serverName ?? 'example.com',
                messages: c.currentMessages,
                strings: s,
                animationsEnabled: animate,
                onSendCommand: (cmd) => c.sendMessage(cmd),
                onOpenChat: () => c.setAdminConsoleMode(false),
              ),
            )
          else ...[
          if (room.isAdminRoom)
            _AdminThreadSwitcherBar(
              isBotThread: isBotThread,
              botUnreadCount: unreadBotCount,
              humanCount: humanAdminMessages.length,
              botCount: botMessages.length,
              isRtl: s.isRtl,
              onSelectThread: (botThread) {
                if (botThread && botMessages.isNotEmpty) {
                  c.markBotThreadSeen(room.id, botMessages.last.timestampMs);
                }
                c.setAdminBotThread(botThread);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _focusNode.requestFocus();
                });
              },
            ),
          if (room.isAdminRoom && isBotThread)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.orangeAccent.withValues(alpha: 0.08),
                border: Border(bottom: BorderSide(color: p.divider)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.notifications_off_outlined, size: 14, color: Colors.orangeAccent),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      s.isRtl
                          ? 'اعلان‌های این ترد برای مدیران در Brisk بی‌صدا است · همه مدیران گفتگو با ربات را می‌بینند'
                          : 'Muted in Brisk for all admins · Visible to every admin in this room',
                      style: TextStyle(fontSize: 11.5, color: p.mutedText),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          if (hasUnavailableKeyMessages)
            _DesktopRestoreKeysBanner(
              isRtl: s.isRtl,
              onRestore: widget.onOpenPrivacySettings,
            ),
          AnimatedSize(
            duration: animate ? BriskDurations.fast : Duration.zero,
            curve: BriskCurves.easeOut,
            child: selectedMessages.isNotEmpty
                ? _SelectionActionBar(
                    count: selectedMessages.length,
                    canDelete: allSelectedAreOwn,
                    isRtl: s.isRtl,
                    onForward: () => _forwardMessages(selectedMessages),
                    onCopy: () => _copySelectedMessages(selectedMessages),
                    onSave: () => _saveSelectedMessages(room, selectedMessages),
                    onDelete: allSelectedAreOwn
                        ? () => _animateDeleteMany(selectedMessages)
                        : null,
                    onCancel: _clearSelection,
                  )
                : const SizedBox.shrink(),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: c.callHistoryStore,
              builder: (context, _) {
                final callEntries = (room.isAdminRoom || room.isInvite)
                    ? const <CallHistoryEntry>[]
                    : c.callHistoryStore.entriesForRoom(room.id);
                final entries = _buildTimelineEntries(
                  messages,
                  callEntries,
                  room.id,
                  isBotThread,
                );
                _latestEntries = entries;
                return Stack(
              key: _timelineViewportKey,
              clipBehavior: Clip.hardEdge,
              children: [
                if (c.isLoadingCurrentRoom ||
                    (!room.isAdminRoom &&
                        messages.isEmpty &&
                        callEntries.isEmpty &&
                        c.syncState == SyncConnectionState.connecting))
                  _TimelineSkeleton(
                    key: ValueKey('timeline-skeleton-${room.id}'),
                    animate: animate,
                  )
                else if (entries.isEmpty && !room.isAdminRoom)
                  _EmptyHistoryCard(
                    isEncrypted: room.isEncrypted,
                    isLoading: c.isLoadingOlderMessages,
                    isRtl: s.isRtl,
                    animate: animate,
                    onLoadOlder: () => c.loadOlderMessages(room.id),
                  )
                else if (room.isAdminRoom && messages.isEmpty)
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                      decoration: BoxDecoration(
                        color: p.datePillBg,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        isBotThread
                            ? (s.isRtl
                                ? 'هنوز پیامی در ترد ربات نیست'
                                : 'No bot commands or replies yet')
                            : (s.isRtl
                                ? 'گفتگو با سایر مدیران را اینجا شروع کنید'
                                : 'Start chatting with other admins here — notifications stay active'),
                        style: TextStyle(fontSize: 12.5, color: p.datePillText),
                      ),
                    ),
                  )
                else
                  Listener(
                    onPointerDown: (e) {
                      if (e.buttons != 1) return;
                      _pointerDownPos = e.position;
                      _lastDragGlobalY = e.position.dy;
                      _dragVisitedEntryKeys.clear();
                      final hit = _entryAtGlobalY(e.position.dy, entries);
                      _pointerDownEntryKey = hit?.key;
                    },
                    onPointerMove: (e) {
                      final downPos = _pointerDownPos;
                      if (downPos == null || e.buttons != 1) return;
                      final hw = HardwareKeyboard.instance;
                      final canDragSelect =
                          _selectionMode || hw.isMetaPressed || hw.isControlPressed;
                      if (!canDragSelect) return;
                      if (!_isDragSelecting && (e.position.dy - downPos.dy).abs() > 8) {
                        _isDragSelecting = true;
                        final startEntry = _pointerDownEntryKey != null
                            ? entries
                                .where((x) => x.key == _pointerDownEntryKey)
                                .firstOrNull
                            : _entryAtGlobalY(downPos.dy, entries);
                        if (startEntry != null && !startEntry.isCall) {
                          final allSelected =
                              startEntry.messageIds.every(_selectedMsgIds.contains);
                          _dragSelectValue = !allSelected;
                          _dragVisitedEntryKeys.add(startEntry.key);
                          setState(() {
                            if (_dragSelectValue) {
                              _selectedMsgIds.addAll(startEntry.messageIds);
                            } else {
                              _selectedMsgIds.removeAll(startEntry.messageIds);
                            }
                          });
                        } else {
                          _dragSelectValue = true;
                        }
                      }
                      if (_isDragSelecting) {
                        final prevY = _lastDragGlobalY ?? e.position.dy;
                        _applyDragSelectionBetween(prevY, e.position.dy, entries);
                        _lastDragGlobalY = e.position.dy;
                      }
                    },
                    onPointerUp: (_) {
                      _pointerDownPos = null;
                      _pointerDownEntryKey = null;
                      _lastDragGlobalY = null;
                      _isDragSelecting = false;
                      _dragVisitedEntryKeys.clear();
                    },
                    onPointerCancel: (_) {
                      _pointerDownPos = null;
                      _pointerDownEntryKey = null;
                      _lastDragGlobalY = null;
                      _isDragSelecting = false;
                      _dragVisitedEntryKeys.clear();
                    },
                    child: NotificationListener<ScrollNotification>(
                      onNotification: (notification) {
                        if (notification is ScrollStartNotification) {
                          _isActivelyDragging = notification.dragDetails != null;
                          _stickyHideTimer?.cancel();
                          _lastStickyMeasuredOffset = notification.metrics.pixels;
                          _updateStickyDate(fromScrollActivity: true);
                        } else if (notification is ScrollUpdateNotification) {
                          _isActivelyDragging = notification.dragDetails != null;
                          _stickyHideTimer?.cancel();
                          final px = notification.metrics.pixels;
                          if (_lastStickyMeasuredOffset == null ||
                              (px - _lastStickyMeasuredOffset!).abs() > 1.0) {
                            _lastStickyMeasuredOffset = px;
                            _updateStickyDate(fromScrollActivity: true);
                          }
                        } else if (notification is ScrollEndNotification) {
                          _isActivelyDragging = false;
                          _scheduleStickyHide();
                        } else if (notification is UserScrollNotification) {
                          if (notification.direction == ScrollDirection.idle) {
                            _isActivelyDragging = false;
                            _scheduleStickyHide();
                          } else {
                            _isActivelyDragging = true;
                            _stickyHideTimer?.cancel();
                          }
                        }
                        return false;
                      },
                      child: ListView.builder(
                        key: ValueKey(
                          room.isAdminRoom
                              ? 'timeline-list-${room.id}-${isBotThread ? "bot" : "admins"}'
                              : 'timeline-list-${room.id}',
                        ),
                        controller: _scrollController,
                        reverse: true,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        itemCount: entries.length + 1,
                        itemBuilder: (_, reverseIndex) {
                          if (reverseIndex == entries.length) {
                            return _LoadOlderMessagesHeader(
                              isLoading: c.isLoadingOlderMessages,
                              isRtl: s.isRtl,
                              animate: animate,
                              onTap: () => c.loadOlderMessages(room.id),
                            );
                          }
                          final idx = entries.length - 1 - reverseIndex;
                          final entry = entries[idx];
                          final prev = idx > 0 ? entries[idx - 1] : null;
                          final next = idx + 1 < entries.length ? entries[idx + 1] : null;

                          final showDateSep = prev == null ||
                              !_sameDay(prev.lastTimestamp, entry.timestamp);

                          if (entry.isCall) {
                            final callEntry = entry.callEntry!;
                            final VoidCallback? onCallBack;
                            if (callEntry.isVideo) {
                              if (widget.onStartVideoCall != null) {
                                onCallBack = () => widget.onStartVideoCall!(room);
                              } else if (widget.callController != null) {
                                onCallBack = () => widget.callController!.startCall(
                                      targetRoomId: room.id,
                                      targetPeerName: callEntry.peerName.isNotEmpty
                                          ? callEntry.peerName
                                          : room.displayName,
                                      video: true,
                                      isGroupCall: !room.isDirect,
                                    );
                              } else {
                                onCallBack = null;
                              }
                            } else {
                              if (widget.onStartVoiceCall != null) {
                                onCallBack = () => widget.onStartVoiceCall!(room);
                              } else if (widget.callController != null) {
                                onCallBack = () => widget.callController!.startCall(
                                      targetRoomId: room.id,
                                      targetPeerName: callEntry.peerName.isNotEmpty
                                          ? callEntry.peerName
                                          : room.displayName,
                                      video: false,
                                      isGroupCall: !room.isDirect,
                                    );
                              } else {
                                onCallBack = null;
                              }
                            }
                            return Column(
                              key: ValueKey('call-row-${entry.key}'),
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (showDateSep)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 9),
                                    child: Container(
                                      key: _keyForDateSep(entry.key),
                                      height: _stickyPillHeight,
                                      padding: const EdgeInsets.symmetric(horizontal: 12),
                                      decoration: BoxDecoration(
                                        color: p.datePillBg,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            _formatDateHeader(entry.timestamp, s.isRtl),
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              height: 1.0,
                                              color: p.datePillText,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                Container(
                                  key: _keyForEntry(entry.key),
                                  child: _DesktopTimelineCallLogCard(
                                    entry: callEntry,
                                    isRtl: s.isRtl,
                                    animate: animate,
                                    onCallBack: onCallBack,
                                  ),
                                ),
                              ],
                            );
                          }

                          final groupedWithPrev = prev != null &&
                              !prev.isCall &&
                              prev.senderId == entry.senderId &&
                              (entry.first.timestampMs - prev.last.timestampMs).abs() <
                                  5 * 60 * 1000 &&
                              _sameDay(prev.last.timestamp, entry.first.timestamp);
                          final groupedWithNext = next != null &&
                              !next.isCall &&
                              next.senderId == entry.senderId &&
                              (next.first.timestampMs - entry.last.timestampMs).abs() <
                                  5 * 60 * 1000 &&
                              _sameDay(entry.last.timestamp, next.first.timestamp);

                          final replied = entry.first.replyToEventId != null
                              ? c.findMessageById(room.id, entry.first.replyToEventId!)
                              : null;
                          final isSelected =
                              entry.messageIds.every(_selectedMsgIds.contains);
                          final isDeleting =
                              entry.messageIds.every(_deletingIds.contains);
                          final memberAvatar = !room.isDirect && !entry.isOwn
                              ? _avatarUrlForMember(members, entry.senderId)
                              : null;

                          return Column(
                            key: ValueKey('msg-row-${entry.key}'),
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (showDateSep)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 9),
                                  child: Container(
                                    key: _keyForDateSep(entry.key),
                                    height: _stickyPillHeight,
                                    padding: const EdgeInsets.symmetric(horizontal: 12),
                                    decoration: BoxDecoration(
                                      color: p.datePillBg,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          _formatDateHeader(entry.timestamp, s.isRtl),
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            height: 1.0,
                                            color: p.datePillText,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            AnimatedSize(
                              duration: animate ? BriskDurations.fast : Duration.zero,
                              curve: BriskCurves.easeOut,
                              child: AnimatedOpacity(
                                duration: animate ? BriskDurations.fast : Duration.zero,
                                opacity: isDeleting ? 0.0 : 1.0,
                                child: isDeleting
                                    ? const SizedBox(width: double.infinity, height: 0)
                                    : Container(
                                        key: _keyForEntry(entry.key),
                                        child: entry.isAlbum
                                            ? _AlbumBubbleRow(
                                                items: entry.items,
                                                showSender: !groupedWithPrev && !room.isDirect,
                                                showAvatar: !room.isDirect,
                                                senderAvatarUrl: memberAvatar,
                                                senderAvatarBytes:
                                                    c.cachedAvatarBytes(memberAvatar),
                                                senderAvatarLoader: memberAvatar != null &&
                                                        memberAvatar.isNotEmpty
                                                    ? () => c.getAvatarBytes(memberAvatar)
                                                    : null,
                                                groupedWithPrev: groupedWithPrev,
                                                groupedWithNext: groupedWithNext,
                                                strings: s,
                                                fontSize: c.messageFontSize,
                                                bubbleRadius: c.bubbleRadius,
                                                animationsEnabled: animate,
                                                animateEntrance: reverseIndex < 3,
                                                isPinned: entry.items.any(
                                                  (m) => room.pinnedEventIds.contains(m.id),
                                                ),
                                                repliedMessage: replied,
                                                mediaLoader: c.getMediaBytes,
                                                uploadProgressFor: c.uploadProgressFor,
                                                onCancelUpload: c.cancelUpload,
                                                onOpenMedia: (m) =>
                                                    _openGalleryForMessage(m, galleryMessages),
                                                selectionMode: _selectionMode,
                                                isSelected: isSelected,
                                                onSelectStart: () =>
                                                    _startSelectionForEntry(entry),
                                                onToggleSelect: () =>
                                                    _toggleSelectionForEntry(entry),
                                                onAvatarTap: widget.onOpenUserProfile,
                                                onMentionTap: widget.onOpenUserProfile,
                                                onReply: () {
                                                  c.startReply(entry.first);
                                                  _focusNode.requestFocus();
                                                },
                                                onDelete: entry.isOwn
                                                    ? () => _animateDeleteMany(entry.items)
                                                    : null,
                                                onReact: (emoji) =>
                                                    c.reactToMessage(entry.last, emoji),
                                                onTogglePin: () =>
                                                    c.togglePin(room, entry.first),
                                                onSave: () =>
                                                    _saveSelectedMessages(room, entry.items),
                                                onForward: () => _forwardMessages(entry.items),
                                                onCopy: () => _copySelectedMessages(entry.items),
                                              )
                                            : () {
                                                final msg = entry.singleMessage!;
                                                final isLocalUploading =
                                                    msg.id.startsWith('local-');
                                                return MessageBubble(
                                                  message: msg,
                                                  showSender: !groupedWithPrev && !room.isDirect,
                                                  showAvatar: !room.isDirect,
                                                  senderAvatarUrl: memberAvatar,
                                                  senderAvatarBytes:
                                                      c.cachedAvatarBytes(memberAvatar),
                                                  senderAvatarLoader: memberAvatar != null &&
                                                          memberAvatar.isNotEmpty
                                                      ? () => c.getAvatarBytes(memberAvatar)
                                                      : null,
                                                  groupedWithPrev: groupedWithPrev,
                                                  groupedWithNext: groupedWithNext,
                                                  strings: s,
                                                  fontSize: c.messageFontSize,
                                                  bubbleRadius: c.bubbleRadius,
                                                  animationsEnabled: animate,
                                                  animateEntrance: reverseIndex < 3,
                                                  isPinned: room.pinnedEventIds.contains(msg.id),
                                                  repliedMessage: replied,
                                                  mediaLoader: c.getMediaBytes,
                                                  uploadProgress: isLocalUploading
                                                      ? c.uploadProgressFor(msg.id)
                                                      : null,
                                                  onCancelUpload: isLocalUploading
                                                      ? () => c.cancelUpload(msg.id)
                                                      : null,
                                                  onOpenMedia: (m) =>
                                                      _openGalleryForMessage(m, galleryMessages),
                                                  selectionMode: _selectionMode,
                                                  isSelected: isSelected,
                                                  onSelectStart: () =>
                                                      _startSelectionForEntry(entry),
                                                  onToggleSelect: () =>
                                                      _toggleSelectionForEntry(entry),
                                                  onAvatarTap: widget.onOpenUserProfile,
                                                  onMentionTap: widget.onOpenUserProfile,
                                                  mentionResolver: c.resolveMentionPreview,
                                                  onReply: () {
                                                    c.startReply(msg);
                                                    _focusNode.requestFocus();
                                                  },
                                                  onEdit: msg.isOwn && msg.mediaKind == null
                                                      ? () => c.startEdit(msg)
                                                      : null,
                                                  onDelete: msg.isOwn
                                                      ? () => _animateDelete(msg)
                                                      : null,
                                                  onReact: (emoji) =>
                                                      c.reactToMessage(msg, emoji),
                                                  onTogglePin: () => c.togglePin(room, msg),
                                                  onSave: () {
                                                    c.savedMessagesStore.addForwarded(
                                                      text: msg.body,
                                                      sourceRoom: room.displayName,
                                                      sourceSender: msg.senderName,
                                                    );
                                                    ScaffoldMessenger.of(context).showSnackBar(
                                                      SnackBar(
                                                        content: Text(
                                                          s.isRtl
                                                              ? 'در پیام‌های ذخیره‌شده قرار گرفت'
                                                              : 'Saved to Saved Messages',
                                                        ),
                                                        duration:
                                                            const Duration(milliseconds: 1600),
                                                      ),
                                                    );
                                                  },
                                                  onForward: () => _showForwardDialog(msg),
                                                );
                                              }(),
                                      ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  ),
                if (_stickyDateLabel != null)
                  Positioned(
                    top: _stickyRestTop,
                    left: 0,
                    right: 0,
                    child: RepaintBoundary(
                      child: IgnorePointer(
                        child: Transform.translate(
                          offset: Offset(0, _stickyPushOffset),
                          child: AnimatedSlide(
                            offset: Offset(0, _stickyDateVisible ? 0.0 : -0.25),
                            duration: animate ? _stickyFadeDuration : Duration.zero,
                            curve: Curves.easeOutCubic,
                            child: AnimatedOpacity(
                              opacity: _stickyDateVisible ? 1.0 : 0.0,
                              duration: animate ? _stickyFadeDuration : Duration.zero,
                              curve: Curves.easeOutCubic,
                              child: Center(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: BackdropFilter(
                                    filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                                    child: Container(
                                      height: _stickyPillHeight,
                                      padding: const EdgeInsets.symmetric(horizontal: 12),
                                      decoration: BoxDecoration(
                                        color: p.datePillBg,
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: Theme.of(context).brightness == Brightness.dark
                                              ? Colors.white.withValues(alpha: 0.10)
                                              : Colors.black.withValues(alpha: 0.06),
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: Theme.of(context).brightness == Brightness.dark
                                                  ? 0.26
                                                  : 0.10,
                                            ),
                                            blurRadius: 10,
                                            offset: const Offset(0, 3),
                                          ),
                                        ],
                                      ),
                                      child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            _stickyDateLabel!,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              height: 1.0,
                                              color: p.datePillText,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  bottom: 14,
                  right: s.isRtl ? null : 16,
                  left: s.isRtl ? 16 : null,
                  child: RepaintBoundary(
                    child: ScrollToBottomFab(
                      visible: _showScrollToBottom,
                      unreadCount: room.unreadCount,
                      enabled: animate,
                      backgroundColor: p.surfaceElevated,
                      iconColor: p.mutedText,
                      borderColor: p.divider,
                      badgeColor: p.accent,
                      onTap: _scrollToBottom,
                    ),
                  ),
                ),
              ],
            );
              },
            ),
          ),
          for (final item in pending)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              color: Colors.redAccent.withValues(alpha: 0.14),
              child: Row(
                children: [
                  const Icon(Icons.error_outline_rounded, size: 16, color: Colors.redAccent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      item.body,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  TextButton(onPressed: () => c.retryPending(item), child: Text(s.retry)),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 15),
                    onPressed: () => c.dismissPending(item.localId),
                  ),
                ],
              ),
            ),
          if (c.isUploading)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              color: p.headerBg,
              child: Row(
                children: [
                  const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 10),
                  Text(s.uploading, style: TextStyle(fontSize: 12, color: p.mutedText)),
                ],
              ),
            ),
          if (c.sendError != null && pending.isEmpty)
            Container(
              width: double.infinity,
              color: Colors.redAccent.withValues(alpha: 0.16),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Text(c.sendError!, style: const TextStyle(fontSize: 12, color: Colors.redAccent)),
            ),
          if (room.isAdminRoom && isBotThread)
            AdminShortcutsBar(
              serverName: c.session?.serverName ?? 'example.com',
              onSelectCommand: (cmd) {
                c.setAdminBotThread(true);
                _composer.text = cmd;
                _composer.selection = TextSelection.collapsed(offset: cmd.length);
                c.updateDraft(room.id, cmd);
                _focusNode.requestFocus();
              },
            ),
          AnimatedSize(
            duration: animate ? BriskDurations.fast : Duration.zero,
            curve: BriskCurves.easeOut,
            child: (c.replyingTo != null || c.editingMessage != null)
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: p.headerBg,
                      border: Border(top: BorderSide(color: p.divider)),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          c.editingMessage != null ? Icons.edit_rounded : Icons.reply_rounded,
                          size: 16,
                          color: p.accent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            c.editingMessage != null
                                ? '${s.edit}: ${c.editingMessage!.body}'
                                : '${s.reply} · ${c.replyingTo!.senderName}: ${c.replyingTo!.body}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close_rounded, size: 16),
                          onPressed: () {
                            c.clearReplyOrEdit();
                            _composer.clear();
                          },
                        ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          AnimatedSize(
            duration: animate ? BriskDurations.normal : Duration.zero,
            curve: BriskCurves.easeOut,
            child: _showEmojiPicker
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: p.surfaceElevated,
                      border: Border(top: BorderSide(color: p.divider)),
                    ),
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (final e in _quickEmojis)
                          PressScale(
                            enabled: animate,
                            onTap: () => _insertEmoji(e),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                              child: Text(e, style: const TextStyle(fontSize: 20)),
                            ),
                          ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: BoxDecoration(
              color: p.headerBg,
              border: Border(top: BorderSide(color: p.divider)),
            ),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _composer,
              builder: (_, value, _) {
                final hasText = value.text.trim().isNotEmpty || c.editingMessage != null;
                final inputDir = BidiDetector.detect(value.text, fallback: s.direction);
                final isMultiline = value.text.contains('\n');
                final isDark = Theme.of(context).brightness == Brightness.dark;

                return Row(
                  crossAxisAlignment:
                      isMultiline ? CrossAxisAlignment.end : CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 36,
                      height: 36,
                      child: IconButton(
                        tooltip: s.attachFile,
                        padding: EdgeInsets.zero,
                        icon: Icon(Icons.attach_file_rounded, color: p.mutedText, size: 20),
                        onPressed: c.isUploading ? null : _pickAndSendFile,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Focus(
                        onKeyEvent: (_, event) {
                          if (event is KeyDownEvent) {
                            final hw = HardwareKeyboard.instance;
                            if (event.logicalKey == LogicalKeyboardKey.escape &&
                                _selectionMode) {
                              _clearSelection();
                              return KeyEventResult.handled;
                            }
                            if (event.logicalKey == LogicalKeyboardKey.keyV &&
                                (hw.isMetaPressed || hw.isControlPressed)) {
                              _handlePasteFromClipboard();
                              return KeyEventResult.ignored;
                            }
                            if (event.logicalKey == LogicalKeyboardKey.enter) {
                              if (c.sendOnEnter && !hw.isShiftPressed) {
                                _handleSend();
                                return KeyEventResult.handled;
                              }
                              if (!c.sendOnEnter && (hw.isMetaPressed || hw.isControlPressed)) {
                                _handleSend();
                                return KeyEventResult.handled;
                              }
                            }
                          }
                          return KeyEventResult.ignored;
                        },
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 38),
                          decoration: BoxDecoration(
                            color: p.searchFill,
                            borderRadius: BorderRadius.circular(19),
                            border: Border.all(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.08),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment:
                                isMultiline ? CrossAxisAlignment.end : CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _composer,
                                  focusNode: _focusNode,
                                  minLines: 1,
                                  maxLines: 7,
                                  textDirection: inputDir,
                                  style: TextStyle(
                                    fontSize: c.messageFontSize,
                                    fontWeight: FontWeight.w400,
                                    height: 1.32,
                                  ),
                                  onChanged: (t) => c.updateDraft(room.id, t),
                                  decoration: InputDecoration(
                                    filled: false,
                                    hintText: room.isAdminRoom && isBotThread
                                        ? s.adminCommandHint
                                        : s.messageHint,
                                    hintStyle: TextStyle(fontSize: 13.2, color: p.mutedText),
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    isDense: true,
                                    contentPadding: const EdgeInsets.fromLTRB(15, 9, 6, 9),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 34,
                                height: 34,
                                child: IconButton(
                                  tooltip: s.emoji,
                                  padding: EdgeInsets.zero,
                                  icon: Icon(
                                    _showEmojiPicker
                                        ? Icons.keyboard_rounded
                                        : Icons.sentiment_satisfied_alt_outlined,
                                    color: _showEmojiPicker ? p.accent : p.mutedText,
                                    size: 19,
                                  ),
                                  onPressed: widget.onToggleExpressions ??
                                      () => setState(() => _showEmojiPicker = !_showEmojiPicker),
                                ),
                              ),
                              const SizedBox(width: 4),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 38,
                      height: 38,
                      child: AnimatedSwitcher(
                        duration: animate ? BriskDurations.fast : Duration.zero,
                        transitionBuilder: (child, anim) => ScaleTransition(
                          scale: CurvedAnimation(parent: anim, curve: BriskCurves.spring),
                          child: FadeTransition(opacity: anim, child: child),
                        ),
                        child: (hasText || room.isAdminRoom)
                            ? PressScale(
                                key: ValueKey(c.editingMessage != null ? 'btn-save' : 'btn-send'),
                                enabled: animate,
                                child: IconButton.filled(
                                  tooltip: s.send,
                                  style: IconButton.styleFrom(
                                    backgroundColor: p.accent,
                                    minimumSize: const Size(38, 38),
                                    padding: EdgeInsets.zero,
                                  ),
                                  icon: Icon(
                                    c.editingMessage != null
                                        ? Icons.check_rounded
                                        : Icons.arrow_upward_rounded,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                  onPressed: _handleSend,
                                ),
                              )
                            : IconButton(
                                key: const ValueKey('btn-mic'),
                                tooltip: s.voiceMessage,
                                padding: EdgeInsets.zero,
                                icon: Icon(Icons.mic_none_rounded, color: p.mutedText, size: 22),
                                onPressed: () {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(s.voiceRecorderNotWired),
                                      duration: const Duration(seconds: 2),
                                    ),
                                  );
                                },
                              ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          ],
        ],
      ),
    ),
    );
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

class _TimelineEntry {
  const _TimelineEntry.single(ChatMessage message)
      : items = const [],
        singleMessage = message,
        callEntry = null,
        isAlbum = false;

  const _TimelineEntry.album(this.items)
      : singleMessage = null,
        callEntry = null,
        isAlbum = true;

  const _TimelineEntry.call(CallHistoryEntry entry)
      : items = const [],
        singleMessage = null,
        callEntry = entry,
        isAlbum = false;

  final bool isAlbum;
  final ChatMessage? singleMessage;
  final List<ChatMessage> items;
  final CallHistoryEntry? callEntry;

  bool get isCall => callEntry != null;
  String get key => isCall
      ? 'call-${callEntry!.id}'
      : isAlbum
          ? 'album-${items.first.id}'
          : singleMessage!.id;
  ChatMessage get first => isAlbum ? items.first : singleMessage!;
  ChatMessage get last => isAlbum ? items.last : singleMessage!;
  int get timestampMs => isCall ? callEntry!.timestampMs : first.timestampMs;
  DateTime get timestamp => isCall
      ? DateTime.fromMillisecondsSinceEpoch(callEntry!.timestampMs)
      : first.timestamp;
  DateTime get lastTimestamp => isCall
      ? DateTime.fromMillisecondsSinceEpoch(callEntry!.timestampMs)
      : last.timestamp;
  String get senderId => isCall ? '' : first.senderId;
  bool get isOwn => !isCall && first.isOwn;
  List<String> get messageIds => isCall
      ? const <String>[]
      : isAlbum
          ? items.map((m) => m.id).toList(growable: false)
          : [singleMessage!.id];
}

class _SelectionActionBar extends StatelessWidget {
  const _SelectionActionBar({
    required this.count,
    required this.canDelete,
    required this.isRtl,
    required this.onForward,
    required this.onCopy,
    required this.onSave,
    this.onDelete,
    required this.onCancel,
  });

  final int count;
  final bool canDelete;
  final bool isRtl;
  final VoidCallback onForward;
  final VoidCallback onCopy;
  final VoidCallback onSave;
  final VoidCallback? onDelete;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? const Color(0xCC171B22)
        : const Color(0xDCFFFFFF);

    Widget actionBtn({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      Color? color,
    }) {
      final col = color ?? Theme.of(context).colorScheme.onSurface;
      return InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15.5, color: col),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.2,
                  fontWeight: FontWeight.w600,
                  color: col,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: bg,
            border: Border(bottom: BorderSide(color: p.divider)),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  isRtl ? '$count انتخاب‌شده' : '$count Selected',
                  style: TextStyle(
                    fontSize: 12.2,
                    fontWeight: FontWeight.w700,
                    color: p.accent,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      actionBtn(
                        icon: Icons.shortcut_rounded,
                        label: isRtl ? 'فوروارد' : 'Forward',
                        color: p.accent,
                        onTap: onForward,
                      ),
                      actionBtn(
                        icon: Icons.copy_rounded,
                        label: isRtl ? 'کپی' : 'Copy',
                        onTap: onCopy,
                      ),
                      actionBtn(
                        icon: Icons.bookmark_add_outlined,
                        label: isRtl ? 'ذخیره' : 'Save',
                        onTap: onSave,
                      ),
                      if (canDelete && onDelete != null)
                        actionBtn(
                          icon: Icons.delete_outline_rounded,
                          label: isRtl ? 'حذف' : 'Delete',
                          color: const Color(0xFFE56065),
                          onTap: onDelete!,
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
                onPressed: onCancel,
                child: Text(
                  isRtl ? 'لغو' : 'Cancel',
                  style: TextStyle(fontSize: 12.2, color: p.mutedText),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AlbumBubbleRow extends StatelessWidget {
  const _AlbumBubbleRow({
    required this.items,
    required this.showSender,
    required this.showAvatar,
    this.senderAvatarUrl,
    this.senderAvatarBytes,
    this.senderAvatarLoader,
    required this.groupedWithPrev,
    required this.groupedWithNext,
    required this.strings,
    required this.fontSize,
    required this.bubbleRadius,
    required this.animationsEnabled,
    required this.animateEntrance,
    required this.isPinned,
    this.repliedMessage,
    required this.mediaLoader,
    required this.uploadProgressFor,
    required this.onCancelUpload,
    required this.onOpenMedia,
    this.selectionMode = false,
    this.isSelected = false,
    this.onSelectStart,
    this.onToggleSelect,
    this.onAvatarTap,
    this.onMentionTap,
    this.onReply,
    this.onDelete,
    this.onReact,
    this.onTogglePin,
    this.onSave,
    this.onForward,
    this.onCopy,
  });

  final List<ChatMessage> items;
  final bool showSender;
  final bool showAvatar;
  final String? senderAvatarUrl;
  final Uint8List? senderAvatarBytes;
  final Future<Uint8List?> Function()? senderAvatarLoader;
  final bool groupedWithPrev;
  final bool groupedWithNext;
  final AppStrings strings;
  final double fontSize;
  final double bubbleRadius;
  final bool animationsEnabled;
  final bool animateEntrance;
  final bool isPinned;
  final ChatMessage? repliedMessage;
  final Future<Uint8List?> Function(String mediaSourceJson) mediaLoader;
  final double? Function(String localId) uploadProgressFor;
  final void Function(String localId) onCancelUpload;
  final void Function(ChatMessage msg) onOpenMedia;
  final bool selectionMode;
  final bool isSelected;
  final VoidCallback? onSelectStart;
  final VoidCallback? onToggleSelect;
  final void Function(String userId)? onAvatarTap;
  final void Function(String mention)? onMentionTap;
  final VoidCallback? onReply;
  final VoidCallback? onDelete;
  final ValueChanged<String>? onReact;
  final VoidCallback? onTogglePin;
  final VoidCallback? onSave;
  final VoidCallback? onForward;
  final VoidCallback? onCopy;

  static final DateFormat _timeFmt = DateFormat('HH:mm');

  Color _senderColor(String senderId) {
    const colors = [
      Color(0xFF6AB2F2),
      Color(0xFF7BC862),
      Color(0xFFE5A93C),
      Color(0xFFEE7AAE),
      Color(0xFF9F84F7),
      Color(0xFF65C6C4),
    ];
    final hash =
        senderId.codeUnits.fold<int>(0, (acc, c) => (acc * 31 + c) & 0x7fffffff);
    return colors[hash % colors.length];
  }

  DeliveryStatus _aggregateStatus() {
    if (items.any((m) => m.deliveryStatus == DeliveryStatus.failed)) {
      return DeliveryStatus.failed;
    }
    if (items.any((m) => m.deliveryStatus == DeliveryStatus.sending)) {
      return DeliveryStatus.sending;
    }
    return items.last.deliveryStatus;
  }

  void _showContextMenu(BuildContext context, Offset position) {
    final screen = MediaQuery.sizeOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final first = items.first;
    final menuWidth = 228.0;
    final estimatedHeight = 290.0;
    final left = (position.dx + menuWidth > screen.width - 12)
        ? (screen.width - menuWidth - 12).clamp(12.0, screen.width)
        : position.dx.clamp(12.0, screen.width);
    final top = (position.dy + estimatedHeight > screen.height - 16)
        ? (screen.height - estimatedHeight - 16).clamp(16.0, screen.height)
        : position.dy.clamp(16.0, screen.height);

    showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss menu',
      barrierColor: Colors.black.withValues(alpha: 0.16),
      transitionDuration: const Duration(milliseconds: 140),
      transitionBuilder: (_, anim, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(
            CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
          ),
          alignment: Alignment.topLeft,
          child: child,
        ),
      ),
      pageBuilder: (ctx, _, _) {
        final glassBg =
            isDark ? const Color(0xCC171B22) : const Color(0xD6FFFFFF);
        final borderCol = isDark
            ? Colors.white.withValues(alpha: 0.14)
            : Colors.black.withValues(alpha: 0.10);
        final textCol = isDark ? Colors.white : const Color(0xFF1A1F24);

        Widget row(IconData icon, String label, String value, {Color? color}) {
          return InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => Navigator.of(ctx).pop(value),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  Icon(icon, size: 16, color: color ?? textCol),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: color ?? textCol,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return Material(
          color: Colors.transparent,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(ctx).pop(),
                  onSecondaryTap: () => Navigator.of(ctx).pop(),
                  child: const SizedBox.expand(),
                ),
              ),
              Positioned(
                left: left,
                top: top,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                    child: Container(
                      width: menuWidth,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        color: glassBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: borderCol),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.14),
                            blurRadius: 24,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (onReply != null && !first.id.startsWith('local-'))
                            row(Icons.reply_rounded, strings.reply, 'reply'),
                          if (onCopy != null)
                            row(
                              Icons.copy_rounded,
                              strings.isRtl ? 'کپی' : 'Copy',
                              'copy',
                            ),
                          if (onTogglePin != null && !first.id.startsWith('local-'))
                            row(
                              isPinned
                                  ? Icons.push_pin_rounded
                                  : Icons.push_pin_outlined,
                              isPinned ? strings.unpin : strings.pin,
                              'pin',
                            ),
                          if (onSave != null)
                            row(
                              Icons.bookmark_add_outlined,
                              strings.isRtl ? 'ذخیره آلبوم' : 'Save Album',
                              'save',
                            ),
                          if (onForward != null)
                            row(Icons.shortcut_rounded, strings.forward, 'forward'),
                          if (onSelectStart != null)
                            row(
                              Icons.check_circle_outline_rounded,
                              strings.isRtl ? 'انتخاب' : 'Select',
                              'select',
                            ),
                          if (first.isOwn && onDelete != null) ...[
                            Divider(height: 10, thickness: 0.6, color: borderCol),
                            row(
                              Icons.delete_outline_rounded,
                              strings.delete,
                              'delete',
                              color: const Color(0xFFE56065),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ).then((choice) {
      if (choice == 'reply') onReply?.call();
      if (choice == 'copy') onCopy?.call();
      if (choice == 'pin') onTogglePin?.call();
      if (choice == 'save') onSave?.call();
      if (choice == 'forward') onForward?.call();
      if (choice == 'select') onSelectStart?.call();
      if (choice == 'delete') onDelete?.call();
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final first = items.first;
    final last = items.last;
    final isOwn = first.isOwn;
    final status = _aggregateStatus();

    final sharedCaption = items
        .where((m) => !MessageBubble.shouldSuppressCaption(m))
        .map((m) => m.body.trim())
        .where((t) => t.isNotEmpty)
        .firstOrNull;
    final hasCaption = sharedCaption != null && sharedCaption.isNotEmpty;

    final rOuter = bubbleRadius;
    final rInner = (bubbleRadius * 0.34).clamp(4.0, 8.0);
    final showTail = !groupedWithNext;
    final radius = BorderRadius.only(
      topLeft: Radius.circular(!isOwn && groupedWithPrev ? rInner : rOuter),
      topRight: Radius.circular(isOwn && groupedWithPrev ? rInner : rOuter),
      bottomLeft: Radius.circular(!isOwn ? (showTail ? 3 : rInner) : rOuter),
      bottomRight: Radius.circular(isOwn ? (showTail ? 3 : rInner) : rOuter),
    );

    final bodyTextColor =
        isOwn ? p.outgoingText : Theme.of(context).colorScheme.onSurface;
    final metaColor = isOwn ? p.outgoingMeta : p.mutedText;
    final readTickColor =
        (Theme.of(context).brightness == Brightness.light && isOwn)
            ? p.outgoingText
            : p.accent;

    Widget buildFrostedMetaPill() {
      const pillTextColor = Color(0xF2FFFFFF);
      const pillReadColor = Color(0xFF5FC3FF);
      return IgnorePointer(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
              decoration: BoxDecoration(
                color: const Color(0x8A0E1217),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isPinned) ...[
                    const BriskPinGlyph(size: 10, color: pillTextColor),
                    const SizedBox(width: 3),
                  ],
                  Text(
                    _timeFmt.format(last.timestamp),
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                      color: pillTextColor,
                    ),
                  ),
                  if (isOwn) ...[
                    const SizedBox(width: 3),
                    BriskDeliveryTick(
                      status: status,
                      size: 12,
                      color: pillTextColor,
                      readColor: pillReadColor,
                      animate: animationsEnabled,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    final metaRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isPinned) ...[
          BriskPinGlyph(size: 10.5, color: metaColor),
          const SizedBox(width: 4),
        ],
        Text(
          _timeFmt.format(last.timestamp),
          style: TextStyle(fontSize: 10, color: metaColor),
        ),
        if (isOwn) ...[
          const SizedBox(width: 3),
          BriskDeliveryTick(
            status: status,
            size: 12.5,
            color: metaColor,
            readColor: readTickColor,
            animate: animationsEnabled,
          ),
        ],
      ],
    );

    final tiles = [
      for (final m in items)
        MediaAlbumTile(
          id: m.id,
          mediaSourceJson: m.mediaSourceJson,
          mediaLoader: mediaLoader,
          localPath: _TimelinePaneState._localPathFromMediaSource(m.mediaSourceJson),
          isVideo: m.mediaKind == 'video',
          isUploading: m.id.startsWith('local-'),
          uploadProgress: m.id.startsWith('local-') ? uploadProgressFor(m.id) : null,
          onCancelUpload: m.id.startsWith('local-') ? () => onCancelUpload(m.id) : null,
          title: m.senderName,
          subtitle: _timeFmt.format(m.timestamp),
        ),
    ];

    final reactionTotals = <String, ({int count, bool byMe})>{};
    for (final m in items) {
      for (final r in m.reactions) {
        final existing = reactionTotals[r.key];
        reactionTotals[r.key] = (
          count: (existing?.count ?? 0) + r.count,
          byMe: (existing?.byMe ?? false) || r.reactedByMe,
        );
      }
    }

    final hasHeaderAbove =
        first.isForwarded || (showSender && !isOwn) || repliedMessage != null;

    final bubbleWidget = Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          padding: EdgeInsets.all(!hasCaption && !hasHeaderAbove ? 3.5 : 5),
          decoration: BoxDecoration(
            gradient: isOwn
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [p.outgoingBubbleTop, p.outgoingBubbleBottom],
                  )
                : null,
            color: isOwn ? null : p.incomingBubble,
            borderRadius: radius,
            border: isOwn ? null : Border.all(color: p.incomingBorder, width: 0.8),
          ),
          child: Column(
            crossAxisAlignment:
                isOwn ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (first.isForwarded)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 4, 5),
                  child: Text(
                    strings.isRtl
                        ? 'ارسال‌شده از ${first.forwardedFromSender}'
                        : 'Forwarded from ${first.forwardedFromSender}',
                    style: TextStyle(
                      fontSize: 10.8,
                      fontWeight: FontWeight.w600,
                      color: isOwn ? p.outgoingText.withValues(alpha: 0.85) : p.accent,
                    ),
                  ),
                ),
              if (showSender && !isOwn)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 1, 4, 4),
                  child: GestureDetector(
                    onTap: onAvatarTap != null
                        ? () => onAvatarTap!(first.senderId)
                        : null,
                    child: Text(
                      first.senderName,
                      style: TextStyle(
                        fontSize: (fontSize - 1.5).clamp(10.5, 14.0),
                        fontWeight: FontWeight.w600,
                        color: _senderColor(first.senderId),
                      ),
                    ),
                  ),
                ),
              if (repliedMessage != null)
                Container(
                  margin: const EdgeInsets.fromLTRB(2, 0, 2, 5),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: (isOwn ? Colors.black : p.accent).withValues(alpha: 0.14),
                    border: Border(
                      left: BorderSide(
                        color: isOwn
                            ? p.outgoingText.withValues(alpha: 0.72)
                            : p.accent,
                        width: 2.6,
                      ),
                    ),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        repliedMessage!.senderName,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: isOwn ? p.outgoingText : p.accent,
                        ),
                      ),
                      Text(
                        repliedMessage!.body,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: metaColor),
                      ),
                    ],
                  ),
                ),
              MediaAlbumGrid(
                tiles: tiles,
                maxWidth: 360,
                radius: (bubbleRadius - 4).clamp(8.0, 14.0),
                onTileTap: (tileIdx) {
                  if (tileIdx >= 0 && tileIdx < items.length) {
                    onOpenMedia(items[tileIdx]);
                  }
                },
                metadataOverlay: hasCaption ? null : buildFrostedMetaPill(),
              ),
              if (hasCaption)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 5, 6, 2),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.end,
                    spacing: 10,
                    runSpacing: 2,
                    children: [
                      Directionality(
                        textDirection: BidiDetector.detect(sharedCaption),
                        child: Text(
                          sharedCaption,
                          style: TextStyle(
                            height: 1.36,
                            fontSize: fontSize,
                            color: bodyTextColor,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 1),
                        child: metaRow,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (showTail)
          Positioned(
            bottom: 0,
            right: isOwn ? -5.0 : null,
            left: isOwn ? null : -5.0,
            child: BriskBubbleTail(
              isOutgoing: isOwn,
              color: isOwn ? p.outgoingBubbleBottom : p.incomingBubble,
              borderColor: isOwn ? null : p.incomingBorder,
              size: const Size(7, 11),
            ),
          ),
      ],
    );

    return BubbleEntrance(
      enabled: animationsEnabled && (isOwn || animateEntrance),
      isOwn: isOwn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (selectionMode) {
            onToggleSelect?.call();
            return;
          }
          final hw = HardwareKeyboard.instance;
          if (hw.isMetaPressed || hw.isControlPressed) {
            onSelectStart?.call();
          }
        },
        onSecondaryTapDown: (d) => _showContextMenu(context, d.globalPosition),
        onLongPressStart: (d) {
          if (!selectionMode) {
            _showContextMenu(context, d.globalPosition);
          }
        },
        child: AnimatedContainer(
          duration: animationsEnabled
              ? const Duration(milliseconds: 140)
              : Duration.zero,
          curve: Curves.easeOutCubic,
          width: double.infinity,
          color: isSelected
              ? p.accent.withValues(alpha: 0.16)
              : Colors.transparent,
          padding: EdgeInsets.only(
            top: groupedWithPrev ? 3 : 7,
            bottom: groupedWithNext ? 3 : 7,
            left: 18,
            right: 18,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AnimatedSize(
                duration: animationsEnabled
                    ? const Duration(milliseconds: 160)
                    : Duration.zero,
                curve: Curves.easeOutCubic,
                child: selectionMode
                    ? Padding(
                        padding: const EdgeInsetsDirectional.only(end: 12),
                        child: AnimatedContainer(
                          duration: animationsEnabled
                              ? const Duration(milliseconds: 140)
                              : Duration.zero,
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isSelected
                                ? p.accent
                                : Colors.black.withValues(alpha: 0.16),
                            border: Border.all(
                              color: isSelected
                                  ? p.accent
                                  : Colors.white.withValues(alpha: 0.55),
                              width: 1.8,
                            ),
                          ),
                          child: AnimatedOpacity(
                            duration: animationsEnabled
                                ? const Duration(milliseconds: 120)
                                : Duration.zero,
                            opacity: isSelected ? 1.0 : 0.0,
                            child: const Icon(
                              Icons.check_rounded,
                              size: 14,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              Expanded(
                child: IgnorePointer(
                  ignoring: selectionMode,
                  child: Row(
                    mainAxisAlignment:
                        isOwn ? MainAxisAlignment.end : MainAxisAlignment.start,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (showAvatar && !isOwn) ...[
                        if (!groupedWithNext)
                          MouseRegion(
                            cursor: onAvatarTap != null
                                ? SystemMouseCursors.click
                                : MouseCursor.defer,
                            child: GestureDetector(
                              onTap: onAvatarTap != null
                                  ? () => onAvatarTap!(first.senderId)
                                  : null,
                              child: BriskAvatar(
                                initials: first.senderName.trim().isEmpty
                                    ? '?'
                                    : String.fromCharCodes(
                                        first.senderName.trim().runes.take(2),
                                      ).toUpperCase(),
                                color: _senderColor(first.senderId),
                                size: 28,
                                fontSize: 10.5,
                                imageBytes: senderAvatarBytes,
                                imageKey: senderAvatarUrl,
                                imageLoader: senderAvatarLoader,
                              ),
                            ),
                          )
                        else
                          const SizedBox(width: 28),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Column(
                          crossAxisAlignment: isOwn
                              ? CrossAxisAlignment.end
                              : CrossAxisAlignment.start,
                          children: [
                            bubbleWidget,
                            if (reactionTotals.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 3),
                                child: Wrap(
                                  spacing: 4,
                                  runSpacing: 4,
                                  children: [
                                    for (final entry in reactionTotals.entries)
                                      ReactionPop(
                                        enabled: animationsEnabled,
                                        trigger: entry.value.count,
                                        child: InkWell(
                                          borderRadius: BorderRadius.circular(12),
                                          onTap: () => onReact?.call(entry.key),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: entry.value.byMe
                                                  ? p.accent.withValues(alpha: 0.28)
                                                  : p.incomingBubble,
                                              borderRadius: BorderRadius.circular(12),
                                              border: Border.all(
                                                color: entry.value.byMe
                                                    ? p.accent
                                                    : p.divider,
                                              ),
                                            ),
                                            child: Text(
                                              '${entry.key} ${entry.value.count}',
                                              style: const TextStyle(fontSize: 11.5),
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
                    ],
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

class _LoadOlderMessagesHeader extends StatelessWidget {
  const _LoadOlderMessagesHeader({
    required this.isLoading,
    required this.isRtl,
    required this.animate,
    required this.onTap,
  });

  final bool isLoading;
  final bool isRtl;
  final bool animate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
      child: Center(
        child: AnimatedSwitcher(
          duration: animate ? BriskDurations.fast : Duration.zero,
          child: isLoading
              ? Column(
                  key: const ValueKey('loading-older'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                      decoration: BoxDecoration(
                        color: p.datePillBg,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: p.divider),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: p.accent,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            isRtl ? 'در حال بارگذاری پیام‌های قدیمی‌تر…' : 'Loading older messages…',
                            style: TextStyle(fontSize: 11.5, color: p.datePillText),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Subtle animated placeholder rows while history loads.
                    Opacity(
                      opacity: 0.45,
                      child: Column(
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              width: 170,
                              height: 26,
                              decoration: BoxDecoration(
                                color: p.incomingBubble,
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Align(
                            alignment: Alignment.centerRight,
                            child: Container(
                              width: 130,
                              height: 24,
                              decoration: BoxDecoration(
                                color: p.outgoingBubbleBottom.withValues(alpha: 0.6),
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : InkWell(
                  key: const ValueKey('load-older-btn'),
                  borderRadius: BorderRadius.circular(18),
                  onTap: onTap,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                    decoration: BoxDecoration(
                      color: p.datePillBg,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: p.divider),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.history_rounded, size: 14, color: p.accent),
                        const SizedBox(width: 6),
                        Text(
                          isRtl ? 'بارگذاری پیام‌های قدیمی‌تر' : 'Load older messages',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: p.datePillText,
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

class _EmptyHistoryCard extends StatelessWidget {
  const _EmptyHistoryCard({
    required this.isEncrypted,
    required this.isLoading,
    required this.isRtl,
    required this.animate,
    required this.onLoadOlder,
  });

  final bool isEncrypted;
  final bool isLoading;
  final bool isRtl;
  final bool animate;
  final VoidCallback onLoadOlder;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Container(
          margin: const EdgeInsets.all(20),
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: p.datePillBg.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: p.divider),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: isLoading
                    ? Padding(
                        padding: const EdgeInsets.all(12),
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: p.accent),
                      )
                    : Icon(
                        isEncrypted ? Icons.lock_clock_outlined : Icons.history_rounded,
                        size: 24,
                        color: p.accent,
                      ),
              ),
              const SizedBox(height: 12),
              Text(
                isLoading
                    ? (isRtl ? 'در حال دریافت پیام‌های قدیمی‌تر…' : 'Loading older messages…')
                    : (isRtl ? 'هنوز پیامی نمایش داده نشده' : 'No readable messages yet'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                isEncrypted
                    ? (isRtl
                        ? 'این گفتگو رمزنگاری‌شده است. برای مشاهده تاریخچه قدیمی، این دستگاه را تأیید کنید یا بارگذاری پیام‌های قدیمی‌تر را بزنید.'
                        : 'This encrypted chat may have older messages waiting for device verification or a history fetch from the server.')
                    : (isRtl
                        ? 'برای دریافت پیام‌های قبلی از سرور، دکمه زیر را بزنید.'
                        : 'Tap below to fetch earlier messages from the server.'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: p.mutedText, height: 1.4),
              ),
              const SizedBox(height: 14),
              FilledButton.tonalIcon(
                onPressed: isLoading ? null : onLoadOlder,
                icon: isLoading
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.history_rounded, size: 16),
                label: Text(
                  isRtl ? 'بارگذاری پیام‌های قدیمی‌تر' : 'Load older messages',
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AdminThreadSwitcherBar extends StatelessWidget {
  const _AdminThreadSwitcherBar({
    required this.isBotThread,
    required this.botUnreadCount,
    required this.humanCount,
    required this.botCount,
    required this.isRtl,
    required this.onSelectThread,
  });

  final bool isBotThread;
  final int botUnreadCount;
  final int humanCount;
  final int botCount;
  final bool isRtl;
  final ValueChanged<bool> onSelectThread;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget tab({
      required bool active,
      required IconData icon,
      required String label,
      int? count,
      int unread = 0,
      bool muted = false,
      required Color activeColor,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: InkWell(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              color: active ? activeColor.withValues(alpha: 0.10) : Colors.transparent,
              border: Border(
                bottom: BorderSide(
                  color: active ? activeColor : Colors.transparent,
                  width: 2.2,
                ),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 15, color: active ? activeColor : p.mutedText),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.2,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? activeColor : p.mutedText,
                    ),
                  ),
                ),
                if (muted) ...[
                  const SizedBox(width: 4),
                  Icon(
                    Icons.notifications_off_outlined,
                    size: 12.5,
                    color: active ? activeColor.withValues(alpha: 0.8) : p.mutedText,
                  ),
                ],
                if (unread > 0) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: muted ? Colors.orangeAccent : p.accent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      unread > 99 ? '99+' : '$unread',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ] else if (count != null && count > 0) ...[
                  const SizedBox(width: 5),
                  Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 11,
                      color: active ? activeColor.withValues(alpha: 0.78) : p.mutedText,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: p.headerBg,
        border: Border(bottom: BorderSide(color: p.divider)),
      ),
      child: Row(
        children: [
          tab(
            active: !isBotThread,
            icon: Icons.forum_outlined,
            label: isRtl ? 'چت مدیران' : 'Admins Chat',
            count: humanCount,
            activeColor: p.accent,
            onTap: () => onSelectThread(false),
          ),
          Container(width: 1, height: 24, color: p.divider),
          tab(
            active: isBotThread,
            icon: Icons.terminal_rounded,
            label: isRtl ? 'ترد ربات' : 'Bot Thread',
            count: botCount,
            unread: botUnreadCount,
            muted: true,
            activeColor: Colors.orangeAccent,
            onTap: () => onSelectThread(true),
          ),
        ],
      ),
    );
  }
}

class _AdminRoomModePill extends StatelessWidget {
  const _AdminRoomModePill({
    required this.isConsole,
    required this.isRtl,
    required this.onChanged,
  });

  final bool isConsole;
  final bool isRtl;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    Widget segment({
      required bool active,
      required IconData icon,
      required String label,
      required VoidCallback onTap,
    }) {
      return InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: active ? p.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13.5, color: active ? Colors.white : p.mutedText),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: active ? Colors.white : p.mutedText,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.divider),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          segment(
            active: isConsole,
            icon: Icons.dashboard_outlined,
            label: isRtl ? 'داشبورد' : 'Console',
            onTap: () => onChanged(true),
          ),
          segment(
            active: !isConsole,
            icon: Icons.forum_outlined,
            label: isRtl ? 'چت' : 'Chat',
            onTap: () => onChanged(false),
          ),
        ],
      ),
    );
  }
}

class _TimelineSkeleton extends StatefulWidget {
  const _TimelineSkeleton({super.key, this.animate = true});

  final bool animate;

  @override
  State<_TimelineSkeleton> createState() => _TimelineSkeletonState();
}

class _TimelineSkeletonState extends State<_TimelineSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  static const _rows = <({bool isOwn, double width, double height, bool grouped})>[
    (isOwn: true, width: 168, height: 36, grouped: false),
    (isOwn: false, width: 224, height: 48, grouped: false),
    (isOwn: false, width: 148, height: 34, grouped: true),
    (isOwn: true, width: 248, height: 52, grouped: false),
    (isOwn: true, width: 118, height: 34, grouped: true),
    (isOwn: false, width: 196, height: 38, grouped: false),
    (isOwn: true, width: 184, height: 40, grouped: false),
  ];

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    );
    if (widget.animate) {
      _pulse.repeat(reverse: true);
    } else {
      _pulse.value = 0.5;
    }
  }

  @override
  void didUpdateWidget(covariant _TimelineSkeleton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate != oldWidget.animate) {
      if (widget.animate) {
        _pulse.repeat(reverse: true);
      } else {
        _pulse.stop();
        _pulse.value = 0.5;
      }
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final incomingBase = isDark
        ? Color.lerp(p.incomingBubble, Colors.white, 0.06)!
        : Color.lerp(p.incomingBubble, Colors.black, 0.06)!;
    final outgoingBase = Color.lerp(p.outgoingBubbleBottom, p.incomingBubble, 0.55)!;

    return AnimatedBuilder(
      animation: _pulse,
      builder: (_, _) {
        final t = _pulse.value;
        final alpha = 0.52 + (0.34 * t);
        return Align(
          alignment: Alignment.bottomCenter,
          child: SingleChildScrollView(
            reverse: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Container(
                    width: 82,
                    height: 20,
                    decoration: BoxDecoration(
                      color: p.datePillBg.withValues(alpha: alpha),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                for (final row in _rows.reversed)
                  Padding(
                    padding: EdgeInsets.only(top: row.grouped ? 4 : 9),
                    child: Align(
                      alignment: row.isOwn ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        width: row.width,
                        height: row.height,
                        decoration: BoxDecoration(
                          color: (row.isOwn ? outgoingBase : incomingBase)
                              .withValues(alpha: alpha),
                          borderRadius: BorderRadius.only(
                            topLeft: Radius.circular(!row.isOwn && row.grouped ? 6 : 16),
                            topRight: Radius.circular(row.isOwn && row.grouped ? 6 : 16),
                            bottomLeft: Radius.circular(!row.isOwn ? 4 : 16),
                            bottomRight: Radius.circular(row.isOwn ? 4 : 16),
                          ),
                        ),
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
}

class _DesktopRestoreKeysBanner extends StatelessWidget {
  const _DesktopRestoreKeysBanner({
    required this.isRtl,
    this.onRestore,
  });

  final bool isRtl;
  final VoidCallback? onRestore;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const warnColor = Color(0xFFFF9F0A);

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              warnColor.withValues(alpha: isDark ? 0.14 : 0.10),
              p.headerBg.withValues(alpha: isDark ? 0.88 : 0.92),
            ),
            border: Border(
              bottom: BorderSide(
                color: warnColor.withValues(alpha: 0.28),
                width: 0.8,
              ),
            ),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.key_rounded,
                size: 16,
                color: warnColor,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isRtl
                      ? 'پیام‌های رمزنگاری‌شده قدیمی به کلید بازیابی یا خروجی کلید نیاز دارند'
                      : 'Older encrypted messages need your recovery key or key export',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.92)
                        : const Color(0xFF2B2111),
                  ),
                ),
              ),
              if (onRestore != null) ...[
                const SizedBox(width: 10),
                TextButton(
                  style: TextButton.styleFrom(
                    backgroundColor: warnColor,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    minimumSize: const Size(0, 26),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: onRestore,
                  child: Text(
                    isRtl ? 'بازیابی کلیدها' : 'Restore Keys',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      height: 1.0,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopTimelineCallLogCard extends StatelessWidget {
  const _DesktopTimelineCallLogCard({
    required this.entry,
    required this.isRtl,
    required this.animate,
    this.onCallBack,
  });

  final CallHistoryEntry entry;
  final bool isRtl;
  final bool animate;
  final VoidCallback? onCallBack;

  static final DateFormat _timeFmt = DateFormat('HH:mm');

  static String _formatDuration(int totalSeconds) {
    final m = totalSeconds ~/ 60;
    final s = totalSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final timeStr = _timeFmt.format(
      DateTime.fromMillisecondsSinceEpoch(entry.timestampMs),
    );

    final Color accentColor;
    final IconData arrowIcon;
    final String kindText;

    if (entry.outcome == CallOutcome.missed) {
      accentColor = const Color(0xFFFF453A);
      arrowIcon = Icons.call_missed_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری بی‌پاسخ' : 'Missed video call')
          : (isRtl ? 'تماس صوتی بی‌پاسخ' : 'Missed voice call');
    } else if (entry.outcome == CallOutcome.declined) {
      accentColor = const Color(0xFFFF453A);
      arrowIcon = entry.direction == CallDirection.incoming
          ? Icons.call_missed_rounded
          : Icons.call_missed_outgoing_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری رد شده' : 'Declined video call')
          : (isRtl ? 'تماس صوتی رد شده' : 'Declined voice call');
    } else if (entry.outcome == CallOutcome.cancelled) {
      accentColor = const Color(0xFF4F8FF7);
      arrowIcon = Icons.call_made_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری لغو شده' : 'Cancelled video call')
          : (isRtl ? 'تماس صوتی لغو شده' : 'Cancelled voice call');
    } else if (entry.direction == CallDirection.incoming) {
      accentColor = const Color(0xFF34C759);
      arrowIcon = Icons.call_received_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری ورودی' : 'Incoming video call')
          : (isRtl ? 'تماس صوتی ورودی' : 'Incoming voice call');
    } else {
      accentColor = const Color(0xFF4F8FF7);
      arrowIcon = Icons.call_made_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری خروجی' : 'Outgoing video call')
          : (isRtl ? 'تماس صوتی خروجی' : 'Outgoing voice call');
    }

    final label = (entry.outcome == CallOutcome.answered && entry.durationSeconds > 0)
        ? '$kindText · ${_formatDuration(entry.durationSeconds)}'
        : kindText;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 360),
              padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
              decoration: BoxDecoration(
                color: (isDark ? p.surfaceElevated : Colors.white)
                    .withValues(alpha: isDark ? 0.86 : 0.92),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.10)
                      : Colors.black.withValues(alpha: 0.08),
                  width: 0.8,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(arrowIcon, size: 16, color: accentColor),
                  ),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              entry.isVideo
                                  ? Icons.videocam_rounded
                                  : Icons.call_rounded,
                              size: 13.5,
                              color: entry.outcome == CallOutcome.missed
                                  ? accentColor
                                  : p.mutedText,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: entry.outcome == CallOutcome.missed
                                      ? accentColor
                                      : Theme.of(context).colorScheme.onSurface,
                                  height: 1.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 1),
                        Text(
                          timeStr,
                          style: TextStyle(
                            fontSize: 11,
                            color: p.mutedText,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (onCallBack != null) ...[
                    const SizedBox(width: 10),
                    PressScale(
                      enabled: animate,
                      onTap: onCallBack,
                      child: Tooltip(
                        message: entry.isVideo
                            ? (isRtl ? 'تماس تصویری مجدد' : 'Call back (video)')
                            : (isRtl ? 'تماس صوتی مجدد' : 'Call back (voice)'),
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: p.accent.withValues(alpha: 0.14),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            entry.isVideo
                                ? Icons.videocam_rounded
                                : Icons.call_rounded,
                            size: 16,
                            color: p.accent,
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
      ),
    );
  }
}

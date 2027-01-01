import 'dart:async' show Timer, unawaited;
import 'dart:io' show File, Platform;
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart' show TileProvider;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/admin_commands.dart';
import '../core/admin_response_parser.dart';
import '../core/blurhash_helper.dart';
import '../core/emoji/brisk_emoji.dart';
import '../core/localization.dart';
import '../core/text_direction.dart';
import '../core/theme.dart';
import '../core/wallpapers.dart';
import '../services/call_controller.dart';
import '../services/call_history_store.dart';
import '../services/file_opener_service.dart';
import '../services/group_call_layout.dart';
import '../services/matrix_service.dart';
import '../services/models.dart';
import '../services/poll_models.dart';
import '../services/presence_store.dart';
import '../services/voice_message_service.dart';
import '../state/app_controller.dart';
import 'admin_bar.dart';
import 'admin_console_view.dart';
import 'design/design_system.dart';
import 'group_call_stage.dart';
import 'message_bubble.dart';
import 'widgets/brisk_confirm_dialog.dart';
import 'widgets/brisk_icons.dart';
import 'widgets/brisk_reaction_details.dart';
import 'widgets/expression_panel.dart';
import 'widgets/forward_message_dialog.dart';
import 'widgets/inline_video_player.dart';
import 'widgets/invite_card.dart';
import 'widgets/location_contact_widgets.dart';
import 'widgets/media_album_bubble.dart';
import 'widgets/moderation_and_account_dialogs.dart';
import 'widgets/media_lightbox.dart';
import 'widgets/media_send_dialog.dart';
import 'widgets/mention_autocomplete.dart';
import 'widgets/motion.dart';
import 'widgets/poll_widgets.dart';
import 'widgets/saved_messages_panel.dart';
import 'widgets/timeline_jump_helper.dart';
import 'widgets/voice_message_widgets.dart';

class TimelinePane extends StatefulWidget {
  const TimelinePane({
    super.key,
    required this.controller,
    this.callController,
    this.voiceMessageService,
    this.fileOpener,
    this.videoControllerFactory,
    this.mapTileProvider,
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
  final VoiceMessageService? voiceMessageService;
  final BriskFileOpener? fileOpener;
  final BriskVideoControllerFactory? videoControllerFactory;
  final TileProvider? mapTileProvider;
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
  final TextEditingController _composer = BriskEmojiTextEditingController();
  final TextEditingController _inChatSearchController = TextEditingController();
  final FocusNode _inChatSearchFocusNode = FocusNode();
  int _inChatMatchIndex = 0;
  String _lastInChatSearchQuery = '';
  String? _lastInChatSearchRoomId;
  late final FocusNode _focusNode = FocusNode(
    onKeyEvent: _handleComposerNodeKeyEvent,
  );
  final GlobalKey<BriskMentionAutocompleteState> _mentionAutocompleteKey =
      GlobalKey<BriskMentionAutocompleteState>();
  final ScrollController _scrollController = ScrollController();
  late VoiceMessageService _voiceService;
  late bool _ownsVoiceService;
  bool _voiceRecorderOpen = false;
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
  String? _lastReplyingId;
  int _lastDraftsRevision = -1;
  String? _highlightedEventId;
  Timer? _highlightTimer;
  int _highlightPulseNonce = 0;
  int _lastJumpNonce = 0;
  String? _entranceRoomId;
  bool _entranceSeeded = false;
  int _maxKnownTimestampMs = 0;
  final Set<String> _knownEntryKeys = {};
  final Set<String> _freshEntryKeys = {};
  Timer? _freshClearTimer;
  Timer? _viewportReadTimer;
  String? _scrolledToUnreadRoomId;
  bool? _lastWindowFocused;
  String? _lastViewportReadRoomId;
  String? _lastViewportReadEventId;
  bool? _lastViewportReadReachedLatest;
  int _lastEntryCountForRead = -1;
  final Map<String, int> _pinnedIndexByRoom = {};
  final GlobalKey _unreadDividerKey = GlobalKey();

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
  final Set<String> _requestedEventFetches = {};
  int _activeJumpToken = 0;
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
  static const Duration _highlightClearDelay = Duration(milliseconds: 900);
  static const int _stickyScanWindowRadius = 32;
  static const int _maxRetainedKeys = 256;
  final Set<String> _visitedMentionIds = <String>{};

  static String _formatDateHeader(DateTime dt, bool isRtl) =>
      BriskDateFormatter.formatDateSeparator(dt.toLocal(), isPersian: isRtl);

  @override
  void initState() {
    super.initState();
    if (widget.voiceMessageService != null) {
      _voiceService = widget.voiceMessageService!;
      _ownsVoiceService = false;
    } else {
      _voiceService = VoiceMessageService();
      _ownsVoiceService = true;
    }
    _scrollController.addListener(_onScroll);
    widget.onRegisterEmojiInserter?.call(_insertEmoji);
  }

  @override
  void didUpdateWidget(covariant TimelinePane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.voiceMessageService != widget.voiceMessageService) {
      if (_ownsVoiceService) {
        _voiceService.dispose();
      }
      if (widget.voiceMessageService != null) {
        _voiceService = widget.voiceMessageService!;
        _ownsVoiceService = false;
      } else {
        _voiceService = VoiceMessageService();
        _ownsVoiceService = true;
      }
      _voiceRecorderOpen = _voiceService.isRecordingActive;
    }
  }

  @override
  void dispose() {
    _stickyHideTimer?.cancel();
    _highlightTimer?.cancel();
    _freshClearTimer?.cancel();
    _viewportReadTimer?.cancel();
    if (_ownsVoiceService) {
      _voiceService.dispose();
    }
    if (_lastReportedRoomId != null) {
      widget.controller.setTimelineScrolledUp(_lastReportedRoomId!, false);
    }
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _inChatSearchController.dispose();
    _inChatSearchFocusNode.dispose();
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
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _updateStickyDate(fromScrollActivity: fromScrollActivity);
      });
      return;
    }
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

    ({double? entryBottom, double? sepTop}) measureEntry(
      _TimelineEntry entry,
    ) {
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
              (rowObj.localToGlobal(Offset.zero).dy - viewportTop) +
                  rowObj.size.height;
          if (entryBottom == null || rowBottom > entryBottom) {
            entryBottom = rowBottom;
          }
        }
      }
      return (entryBottom: entryBottom, sepTop: sepTop);
    }

    bool scanWindow(int center) {
      final winStart =
          (center - _stickyScanWindowRadius).clamp(0, entries.length - 1);
      final winEnd =
          (center + _stickyScanWindowRadius).clamp(0, entries.length - 1);
      for (var i = winStart; i <= winEnd; i++) {
        final m = measureEntry(entries[i]);
        if (m.entryBottom != null && m.entryBottom! > 0.0) {
          topEntryIdx = i;
          topInlineSepTop = m.sepTop;
          return true;
        }
      }
      return false;
    }

    final clampedLast = _lastTopEntryIdx.clamp(0, entries.length - 1);
    if (!scanWindow(clampedLast) &&
        _scrollController.hasClients &&
        entries.length > 1) {
      final pos = _scrollController.position;
      final maxExt = pos.maxScrollExtent;
      final ratio = maxExt > 0 ? (pos.pixels / maxExt).clamp(0.0, 1.0) : 0.0;
      // reverse: true -> pixels=0 is entries.length - 1 (newest), maxExtent is 0 (oldest).
      final estimatedIdx = ((1.0 - ratio) * (entries.length - 1)).round();
      scanWindow(estimatedIdx);
    }

    if (topEntryIdx == null) return;
    _lastTopEntryIdx = topEntryIdx!;

    final topEntry = entries[topEntryIdx!];
    final nextLabel = _formatDateHeader(
      topEntry.timestamp,
      widget.controller.strings.isRtl,
    );

    final inlineSepVisibleAtTop =
        topInlineSepTop != null && topInlineSepTop! >= 0.0 && topInlineSepTop! < 44.0;

    double nextPushOffset = 0.0;
    const bandBottom = _stickyRestTop + _stickyPillHeight;
    if (!inlineSepVisibleAtTop) {
      final pushEnd =
          math.min(entries.length, topEntryIdx! + _stickyScanWindowRadius + 1);
      for (var i = topEntryIdx! + 1; i < pushEnd; i++) {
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

  void _scheduleViewportReadCheck({
    Duration delay = const Duration(milliseconds: 220),
  }) {
    _viewportReadTimer?.cancel();
    _viewportReadTimer = Timer(delay, () {
      if (!mounted) return;
      _runViewportReadCheck();
    });
  }

  void _runViewportReadCheck() {
    if (!mounted) return;
    final c = widget.controller;
    final room = c.selectedRoom;
    if (room == null ||
        room.isInvite ||
        (room.isAdminRoom && c.adminConsoleMode)) {
      return;
    }
    if (!c.isRoomViewportVisible(room.id)) return;

    final entries = _latestEntries;
    if (entries.isEmpty) return;

    final viewportCtx = _timelineViewportKey.currentContext;
    final viewportObj = viewportCtx?.findRenderObject();
    if (viewportObj is! RenderBox ||
        !viewportObj.hasSize ||
        !viewportObj.attached) {
      return;
    }
    final viewportTop = viewportObj.localToGlobal(Offset.zero).dy;
    final viewportBottom = viewportTop + viewportObj.size.height;

    String? newestNonLocalId;
    int newestNonLocalIdx = -1;
    String? highestVisibleId;
    int highestVisibleIdx = -1;

    // Iterate newest -> oldest so the first intersecting server message IS the
    // highest chronological visible message (O(visible) in typical viewing).
    for (var i = entries.length - 1; i >= 0; i--) {
      final entry = entries[i];
      if (entry.isCall || entry.isSystemNotice) continue;
      String? candidateId;
      final ids = entry.messageIds;
      for (var k = ids.length - 1; k >= 0; k--) {
        if (!isPendingMessageId(ids[k])) {
          candidateId = ids[k];
          break;
        }
      }
      if (candidateId == null) continue;
      if (newestNonLocalId == null) {
        newestNonLocalId = candidateId;
        newestNonLocalIdx = i;
      }
      final ctx = _entryRowKeys[entry.key]?.currentContext;
      if (ctx == null) continue;
      final obj = ctx.findRenderObject();
      if (obj is! RenderBox || !obj.hasSize || !obj.attached) continue;
      final top = obj.localToGlobal(Offset.zero).dy;
      final bottom = top + obj.size.height;
      final overlap = math.min(bottom, viewportBottom) - math.max(top, viewportTop);
      final threshold = math.min(24.0, obj.size.height * 0.5);
      if (overlap >= threshold) {
        highestVisibleId = candidateId;
        highestVisibleIdx = i;
        break;
      }
    }

    if (highestVisibleId == null) return;
    final reachedLatest =
        newestNonLocalIdx != -1 && highestVisibleIdx == newestNonLocalIdx;
    if (reachedLatest &&
        (!_scrollController.hasClients || _scrollController.offset <= 80)) {
      _reportScrolledUp(room.id, false);
    }

    final sameAsLast = _lastViewportReadRoomId == room.id &&
        _lastViewportReadEventId == highestVisibleId &&
        _lastViewportReadReachedLatest == reachedLatest;
    if (sameAsLast && !(reachedLatest && room.unreadCount > 0)) {
      return;
    }

    _lastViewportReadRoomId = room.id;
    _lastViewportReadEventId = highestVisibleId;
    _lastViewportReadReachedLatest = reachedLatest;
    unawaited(
      c.markVisibleMessageRead(
        roomId: room.id,
        eventId: highestVisibleId,
        reachedLatest: reachedLatest,
      ),
    );
  }

  void _maybeJumpToUnreadDivider(
    RoomSummary room,
    List<_TimelineEntry> entries,
    UnreadDividerState? unreadDivider,
  ) {
    if (unreadDivider == null || entries.isEmpty) return;
    if (_scrolledToUnreadRoomId == room.id) return;
    _scrolledToUnreadRoomId = room.id;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final currentRoom = widget.controller.selectedRoom;
      if (currentRoom?.id != room.id) return;
      if (!_scrollController.hasClients) {
        _scheduleViewportReadCheck(delay: const Duration(milliseconds: 50));
        return;
      }

      final viewportObj =
          _timelineViewportKey.currentContext?.findRenderObject();
      if (viewportObj is! RenderBox ||
          !viewportObj.hasSize ||
          !viewportObj.attached) {
        _scheduleViewportReadCheck(delay: const Duration(milliseconds: 50));
        return;
      }
      final viewportTop = viewportObj.localToGlobal(Offset.zero).dy;

      final dividerObj = _unreadDividerKey.currentContext?.findRenderObject();
      if (dividerObj is RenderBox &&
          dividerObj.hasSize &&
          dividerObj.attached) {
        final dividerTop = dividerObj.localToGlobal(Offset.zero).dy;
        // Already fits inside viewport (all unread visible): stay at bottom.
        if (dividerTop >= viewportTop + 8.0) {
          _scheduleViewportReadCheck(delay: const Duration(milliseconds: 50));
          return;
        }
        // Sits above viewport: jump so it rests comfortably near the top.
        final pos = _scrollController.position;
        final desiredOffset =
            (pos.pixels + (viewportTop - dividerTop) + 28.0)
                .clamp(0.0, pos.maxScrollExtent);
        if ((desiredOffset - pos.pixels).abs() > 1.0) {
          _scrollController.jumpTo(desiredOffset);
        }
        _scheduleViewportReadCheck(delay: const Duration(milliseconds: 80));
        return;
      }

      // Row is off-screen above initial viewport: jump to approximate offset
      // then refine once the divider widget mounts.
      final targetIdx = entries.indexWhere(
        (e) =>
            !e.isCall && e.messageIds.contains(unreadDivider.firstUnreadEventId),
      );
      if (targetIdx == -1 || targetIdx >= entries.length - 1) {
        _scheduleViewportReadCheck(delay: const Duration(milliseconds: 50));
        return;
      }
      final reverseIdx = entries.length - 1 - targetIdx;
      final pos = _scrollController.position;
      if (pos.maxScrollExtent <= 0) {
        _scheduleViewportReadCheck(delay: const Duration(milliseconds: 50));
        return;
      }
      final approxOffset =
          (reverseIdx * 64.0).clamp(0.0, pos.maxScrollExtent);
      _scrollController.jumpTo(approxOffset);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final obj = _unreadDividerKey.currentContext?.findRenderObject();
        final vp = _timelineViewportKey.currentContext?.findRenderObject();
        if (obj is RenderBox &&
            obj.hasSize &&
            obj.attached &&
            vp is RenderBox &&
            vp.hasSize &&
            vp.attached) {
          final vpTop = vp.localToGlobal(Offset.zero).dy;
          final divTop = obj.localToGlobal(Offset.zero).dy;
          final delta = (vpTop - divTop) + 28.0;
          final nextPos = _scrollController.position;
          final refined = (nextPos.pixels + delta)
              .clamp(0.0, nextPos.maxScrollExtent);
          if ((refined - nextPos.pixels).abs() > 2.0) {
            _scrollController.jumpTo(refined);
          }
        }
        _scheduleViewportReadCheck(delay: const Duration(milliseconds: 80));
      });
    });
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
          !widget.controller.hasReachedHistoryStart(room.id) &&
          pos.maxScrollExtent > 0 &&
          pos.pixels >= pos.maxScrollExtent - 300) {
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
      _scheduleViewportReadCheck();
    }
  }

  void _scrollToBottom() {
    if (!_scrollController.hasClients) return;
    if (BriskMotion.isEnabled(
      context,
      settingEnabled: widget.controller.animationsEnabled,
    )) {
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
    if (_voiceRecorderOpen || _voiceService.isRecordingActive) {
      _voiceRecorderOpen = false;
      unawaited(_voiceService.cancelRecording());
    }
    _inChatMatchIndex = 0;
    _lastInChatSearchQuery = '';
    _lastInChatSearchRoomId = roomId;
    if (_inChatSearchController.text.isNotEmpty) {
      _inChatSearchController.clear();
    }
    if (previousRoomId != null) {
      unawaited(_voiceService.scrubRoom(previousRoomId));
      unawaited((widget.fileOpener ?? BriskFileOpener.instance)
          .scrubRoom(previousRoomId));
    }
    _stickyHideTimer?.cancel();
    _stickyDateLabel = null;
    _stickyDateVisible = false;
    _stickyPushOffset = 0.0;
    _isActivelyDragging = false;
    _lastScrollOffset = null;
    _lastStickyMeasuredOffset = null;
    _lastTopEntryIdx = 0;
    _showScrollToBottom = false;
    _visitedMentionIds.clear();
    _selectedMsgIds.clear();
    _entryRowKeys.clear();
    _dateSepKeys.clear();
    _requestedEventFetches.clear();
    _activeJumpToken++;
    _entranceRoomId = roomId;
    _entranceSeeded = false;
    _maxKnownTimestampMs = 0;
    _knownEntryKeys.clear();
    _freshEntryKeys.clear();
    _freshClearTimer?.cancel();
    _viewportReadTimer?.cancel();
    _scrolledToUnreadRoomId = null;
    _lastViewportReadRoomId = null;
    _lastViewportReadEventId = null;
    _lastViewportReadReachedLatest = null;
    _lastEntryCountForRead = -1;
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
      final hasUnreadDivider =
          widget.controller.unreadDividerForRoom(roomId) != null;
      final atBottom =
          !_scrollController.hasClients || _scrollController.offset <= 80;
      final shouldShowFab =
          _scrollController.hasClients && _scrollController.offset > 120;
      if (shouldShowFab != _showScrollToBottom) {
        setState(() => _showScrollToBottom = shouldShowFab);
      }
      if (hasUnreadDivider) {
        _reportScrolledUp(roomId, true);
      } else if (atBottom) {
        _reportScrolledUp(roomId, false);
      }
      _updateStickyDate(fromScrollActivity: false);
      _scheduleViewportReadCheck(delay: const Duration(milliseconds: 60));
      final room = widget.controller.selectedRoom;
      if (room != null && !room.isInvite) {
        _focusNode.requestFocus();
      }
    });
  }

  void _restoreComposerFromDraft(String roomId) {
    final draft = widget.controller.draftFor(roomId);
    if (_composer.text != draft) {
      _composer.value = TextEditingValue(
        text: draft,
        selection: TextSelection.collapsed(offset: draft.length),
      );
    }
  }

  KeyEventResult _handleComposerNodeKeyEvent(FocusNode _, KeyEvent event) {
    final mentionState = _mentionAutocompleteKey.currentState;
    if (mentionState != null && mentionState.isOpen) {
      return mentionState.handleKeyEvent(event);
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleEscapeKey(String roomId) {
    final mentionState = _mentionAutocompleteKey.currentState;
    if (mentionState != null && mentionState.isOpen) {
      mentionState.dismiss();
      return KeyEventResult.handled;
    }
    if (_voiceRecorderOpen || _voiceService.isRecordingActive) {
      unawaited(_voiceService.cancelRecording());
      setState(() => _voiceRecorderOpen = false);
      return KeyEventResult.handled;
    }
    final c = widget.controller;
    if (c.showInChatSearch) {
      _inChatSearchController.clear();
      _inChatMatchIndex = 0;
      _lastInChatSearchQuery = '';
      c.toggleInChatSearch();
      _focusNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (_selectionMode) {
      _clearSelection();
      return KeyEventResult.handled;
    }
    if (c.editingMessage != null) {
      c.cancelEdit();
      _lastEditingId = null;
      _restoreComposerFromDraft(roomId);
      _focusNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (c.replyingTo != null) {
      c.cancelReply();
      _lastReplyingId = null;
      _focusNode.requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _syncEditingText() {
    final c = widget.controller;
    final roomId = c.selectedRoomId;
    final editing = c.editingMessage;
    if (editing?.id != _lastEditingId) {
      final wasEditing = _lastEditingId != null;
      _lastEditingId = editing?.id;
      if (editing != null) {
        _composer.value = TextEditingValue(
          text: editing.body,
          selection: TextSelection.collapsed(offset: editing.body.length),
        );
        _focusNode.requestFocus();
      } else if (wasEditing && roomId != null) {
        _restoreComposerFromDraft(roomId);
      }
    }
    final replying = c.replyingTo;
    if (replying?.id != _lastReplyingId) {
      _lastReplyingId = replying?.id;
      if (replying != null) {
        _focusNode.requestFocus();
      }
    }
    if (c.draftsRevision != _lastDraftsRevision) {
      _lastDraftsRevision = c.draftsRevision;
      if (roomId != null && c.editingMessage == null && _composer.text.isEmpty) {
        _restoreComposerFromDraft(roomId);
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
    if (roomId != null && widget.controller.editingMessage == null) {
      widget.controller.updateDraft(roomId, updated);
    }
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
    if (BriskMotion.isEnabled(
      context,
      settingEnabled: widget.controller.animationsEnabled,
    )) {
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
    if (BriskMotion.isEnabled(
      context,
      settingEnabled: widget.controller.animationsEnabled,
    )) {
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

  void _pruneEntryKeys(List<_TimelineEntry> entries) {
    if (_entryRowKeys.isEmpty && _dateSepKeys.isEmpty) return;
    if (entries.isEmpty) {
      _entryRowKeys.clear();
      _dateSepKeys.clear();
      return;
    }
    final activeKeys = <String>{for (final e in entries) e.key};
    _entryRowKeys.removeWhere((k, _) => !activeKeys.contains(k));
    _dateSepKeys.removeWhere((k, _) => !activeKeys.contains(k));
    if (_entryRowKeys.length > _maxRetainedKeys) {
      _entryRowKeys.removeWhere((_, v) => v.currentContext == null);
    }
    if (_dateSepKeys.length > _maxRetainedKeys) {
      _dateSepKeys.removeWhere((_, v) => v.currentContext == null);
    }
  }

  Future<void> _openTagsEditor(ChatMessage msg) async {
    final c = widget.controller;
    final s = AppStrings(c.language);
    final updated = await showSavedTagsEditorDialog(
      context,
      initialTags: c.tagsForSavedMessage(msg),
      suggestions: c.allSavedTags,
      isRtl: s.isRtl,
      previewText: msg.body,
    );
    if (updated != null && mounted) {
      await c.updateSavedMessageTags(msg.id, updated);
    }
  }

  void _requestEventLoadIfMissing(String roomId, String eventId) {
    if (roomId.isEmpty || eventId.isEmpty) return;
    final key = '$roomId::$eventId';
    if (!_requestedEventFetches.add(key)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(widget.controller.ensureEventLoaded(roomId, eventId));
    });
  }

  void _quoteSelection(ChatMessage msg, String selectedText) {
    final trimmed = selectedText.trim();
    if (trimmed.isEmpty) return;
    final c = widget.controller;
    final roomId = c.selectedRoomId;
    if (c.replyingTo == null && !msg.isPendingLocal) {
      if (c.editingMessage != null) {
        _lastEditingId = null;
      }
      c.startReply(msg);
      _lastReplyingId = c.replyingTo?.id;
    }
    final quotedLines = trimmed
        .split('\n')
        .map((line) => '> $line')
        .join('\n');
    final snippet = '$quotedLines\n';
    final current = _composer.text;
    final updated = current.isEmpty
        ? snippet
        : (current.endsWith('\n') ? '$current$snippet' : '$current\n$snippet');
    _composer.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: updated.length),
    );
    if (roomId != null && c.editingMessage == null) {
      c.updateDraft(roomId, updated);
    }
    _focusNode.requestFocus();
  }

  void _jumpToEventId(String eventId) {
    if (!mounted || eventId.isEmpty) return;
    unawaited(_performJumpToEvent(eventId));
  }

  void _stepInChatSearch(List<ChatMessage> matches, int delta) {
    if (matches.isEmpty) return;
    final current = _inChatMatchIndex.clamp(0, matches.length - 1);
    final next = (current + delta + matches.length) % matches.length;
    setState(() {
      _inChatMatchIndex = next;
    });
    _jumpToEventId(matches[next].id);
  }

  int _findEntryIndexForEvent(String eventId) {
    for (var i = 0; i < _latestEntries.length; i++) {
      if (_latestEntries[i].messageIds.contains(eventId)) {
        return i;
      }
    }
    return -1;
  }

  Future<void> _performJumpToEvent(String eventId) async {
    final c = widget.controller;
    final roomId = c.selectedRoomId;
    if (!mounted || roomId == null || eventId.isEmpty) return;

    final jumpToken = ++_activeJumpToken;

    if (c.showingSavedMessages && c.activeSavedTagFilter != null) {
      c.clearSavedTagFilter();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          _activeJumpToken != jumpToken ||
          c.selectedRoomId != roomId) {
        return;
      }
    }

    var targetIdx = _findEntryIndexForEvent(eventId);
    if (targetIdx < 0) {
      final found = await c.jumpToEventOrPaginate(roomId, eventId);
      if (!mounted ||
          _activeJumpToken != jumpToken ||
          c.selectedRoomId != roomId) {
        return;
      }
      if (!found) return;
      if (c.pendingJumpToEventId == eventId) {
        _lastJumpNonce = c.pendingJumpNonce;
        c.consumePendingJumpToEvent();
      }
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          _activeJumpToken != jumpToken ||
          c.selectedRoomId != roomId) {
        return;
      }
      targetIdx = _findEntryIndexForEvent(eventId);
    }

    if (targetIdx >= 0 && _scrollController.hasClients) {
      final targetEntryKey = _latestEntries[targetIdx].key;
      final animate = BriskMotion.isEnabled(
        context,
        settingEnabled: c.animationsEnabled,
      );
      await scrollToTimelineIndex(
        scrollController: _scrollController,
        targetIndex: targetIdx + 1,
        itemCount: _latestEntries.length + 1,
        reverse: true,
        alignment: 0.4,
        animate: animate,
        resolveTargetContext: () =>
            _entryRowKeys[targetEntryKey]?.currentContext,
      );
      if (!mounted ||
          _activeJumpToken != jumpToken ||
          c.selectedRoomId != roomId) {
        return;
      }
    }

    _highlightTimer?.cancel();
    setState(() {
      _highlightedEventId = eventId;
      _highlightPulseNonce++;
    });
    _highlightTimer = Timer(_highlightClearDelay, () {
      if (!mounted) return;
      setState(() {
        if (_highlightedEventId == eventId) _highlightedEventId = null;
      });
    });
  }

  void _syncEntranceEntries(
    String roomId,
    List<_TimelineEntry> entries, {
    required bool isLoading,
  }) {
    if (_entranceRoomId != roomId) {
      _entranceRoomId = roomId;
      _entranceSeeded = false;
      _maxKnownTimestampMs = 0;
      _knownEntryKeys.clear();
      _freshEntryKeys.clear();
      _freshClearTimer?.cancel();
    }
    if (isLoading) {
      _entranceSeeded = false;
      return;
    }
    if (!_entranceSeeded) {
      for (final entry in entries) {
        _knownEntryKeys.add(entry.key);
        final ts = entry.lastTimestamp.millisecondsSinceEpoch;
        if (ts > _maxKnownTimestampMs) _maxKnownTimestampMs = ts;
      }
      _entranceSeeded = true;
      return;
    }
    var addedFresh = false;
    for (final entry in entries) {
      if (_knownEntryKeys.add(entry.key)) {
        final ts = entry.lastTimestamp.millisecondsSinceEpoch;
        if (ts >= _maxKnownTimestampMs) {
          _maxKnownTimestampMs = ts;
          _freshEntryKeys.add(entry.key);
          addedFresh = true;
        }
      }
    }
    if (addedFresh) {
      _freshClearTimer?.cancel();
      _freshClearTimer = Timer(const Duration(milliseconds: 350), () {
        if (!mounted || _freshEntryKeys.isEmpty) return;
        setState(_freshEntryKeys.clear);
      });
    }
  }

  ChatMessage? _findLastEditableOwnMessage(List<ChatMessage> messages) {
    for (var i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      if (!m.isPendingLocal &&
          m.isOwn &&
          m.mediaKind == null &&
          !m.isCall &&
          !m.isPinSystemEvent &&
          m.systemEventKind == null) {
        return m;
      }
    }
    return null;
  }

  void _clearSelection() {
    if (_selectedMsgIds.isEmpty) return;
    setState(() {
      _selectedMsgIds.clear();
      _isDragSelecting = false;
      _dragVisitedEntryKeys.clear();
    });
  }

  void _startSelectionForEntry(_TimelineEntry entry) {
    if (entry.isCall || entry.isSystemNotice) return;
    setState(() {
      _selectedMsgIds.addAll(entry.messageIds);
    });
  }

  void _toggleSelectionForEntry(_TimelineEntry entry) {
    if (entry.isCall || entry.isSystemNotice) return;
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
      if (entry.isCall || entry.isSystemNotice) continue;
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
      if (entry.isCall || entry.isSystemNotice) continue;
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
    if (msg.isCall || msg.isPinSystemEvent || msg.isLifecycleNotice) {
      return false;
    }
    if (msg.mediaKind != 'image' && msg.mediaKind != 'video') return false;
    if (MessageBubble.isStickerMessage(msg)) return false;
    final src = msg.mediaSourceJson;
    return src != null && src.isNotEmpty;
  }

  VoidCallback? _callBackFor({
    required RoomSummary room,
    required bool isVideo,
    String? peerName,
  }) {
    if (isVideo) {
      if (widget.onStartVideoCall != null) {
        return () => widget.onStartVideoCall!(room);
      }
      if (widget.callController != null) {
        return () => widget.callController!.startCall(
              targetRoomId: room.id,
              targetPeerName:
                  (peerName != null && peerName.isNotEmpty) ? peerName : room.displayName,
              video: true,
              isGroupCall: !room.isDirect,
            );
      }
      return null;
    }
    if (widget.onStartVoiceCall != null) {
      return () => widget.onStartVoiceCall!(room);
    }
    if (widget.callController != null) {
      return () => widget.callController!.startCall(
            targetRoomId: room.id,
            targetPeerName:
                (peerName != null && peerName.isNotEmpty) ? peerName : room.displayName,
            video: false,
            isGroupCall: !room.isDirect,
          );
    }
    return null;
  }

  static String _previewForPinnedMessage(ChatMessage? msg, bool isRtl) {
    if (msg == null) {
      return isRtl ? 'برای پرش کلیک کنید' : 'Tap to jump';
    }
    if (msg.isCall) {
      final isVideo = msg.callVideo == true;
      return switch (msg.callKind) {
        'missed' => isVideo
            ? (isRtl ? 'تماس تصویری ازدست‌رفته' : 'Missed video call')
            : (isRtl ? 'تماس صوتی ازدست‌رفته' : 'Missed voice call'),
        'incoming' => isVideo
            ? (isRtl ? 'تماس تصویری ورودی' : 'Incoming video call')
            : (isRtl ? 'تماس صوتی ورودی' : 'Incoming voice call'),
        _ => isVideo
            ? (isRtl ? 'تماس تصویری' : 'Video call')
            : (isRtl ? 'تماس صوتی' : 'Voice call'),
      };
    }
    final body = msg.body.trim();
    if (body.isNotEmpty) return body;
    final fn = msg.mediaFilename?.trim();
    if (fn != null && fn.isNotEmpty) return fn;
    return switch (msg.mediaKind) {
      'image' => isRtl ? 'تصویر' : 'Photo',
      'video' => isRtl ? 'ویدیو' : 'Video',
      'audio' => isRtl ? 'پیام صوتی' : 'Voice message',
      'file' => isRtl ? 'فایل' : 'File',
      _ => isRtl ? 'پیام سنجاق‌شده' : 'Pinned message',
    };
  }

  Future<void> _showPinnedMessagesDialog(
    BuildContext context,
    RoomSummary room,
    List<String> pinnedIds,
  ) async {
    final c = widget.controller;
    final s = c.strings;
    final colors = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final countText = BriskDigits.localize('${pinnedIds.length}', isPersian: s.isRtl);

    await showDialog<void>(
      context: context,
      barrierColor: colors.scrim,
      builder: (dialogCtx) {
        return Directionality(
          textDirection: s.direction,
          child: Dialog(
            key: const ValueKey('pinned-messages-dialog'),
            backgroundColor: Colors.transparent,
            elevation: 0,
            insetPadding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440, maxHeight: 480),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.elevated,
                  borderRadius: BriskRadius.lg,
                  boxShadow: BriskElevation.floating(brightness),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
                      child: Row(
                        children: [
                          BriskPinGlyph(size: 16, color: colors.glacierAccent),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              s.isRtl
                                  ? 'پیام‌های سنجاق‌شده ($countText)'
                                  : 'Pinned messages ($countText)',
                              style: BriskType.sectionTitle(
                                isPersian: s.isRtl,
                                color: colors.textPrimary,
                              ),
                            ),
                          ),
                          BriskIconButton(
                            tooltip: s.isRtl ? 'بستن' : 'Close',
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () => Navigator.of(dialogCtx).pop(),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, thickness: 1, color: colors.borderSubtle),
                    Flexible(
                      child: ListenableBuilder(
                        listenable: c,
                        builder: (_, _) => ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          itemCount: pinnedIds.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 1,
                            thickness: 1,
                            indent: 16,
                            endIndent: 16,
                            color: colors.borderSubtle,
                          ),
                          itemBuilder: (_, idx) {
                            final eventId = pinnedIds[idx];
                            final msg = c.findMessageById(room.id, eventId);
                            if (msg == null) {
                              _requestEventLoadIfMissing(room.id, eventId);
                            }
                            final preview = _previewForPinnedMessage(msg, s.isRtl);
                          final numLabel = BriskDigits.localize(
                            '${idx + 1}',
                            isPersian: s.isRtl,
                          );
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 24,
                                  height: 24,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: colors.glacierSubtle,
                                    borderRadius: BriskRadius.full,
                                  ),
                                  child: Text(
                                    numLabel,
                                    style: BriskType.micro(
                                      isPersian: s.isRtl,
                                      color: colors.glacierAccent,
                                      weight: FontWeight.w600,
                                      tabular: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (msg != null)
                                        Row(
                                          children: [
                                            Flexible(
                                              child: BriskEmojiText(
                                                msg.senderName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: BriskType.caption(
                                                  isPersian: BidiDetector.detect(
                                                        msg.senderName,
                                                      ) ==
                                                      TextDirection.rtl,
                                                  color: colors.glacierAccent,
                                                  weight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              BriskDateFormatter
                                                  .formatMessageTime(
                                                msg.timestamp,
                                                isPersian: s.isRtl,
                                              ),
                                              style: BriskType.micro(
                                                isPersian: s.isRtl,
                                                color: colors.textMuted,
                                                tabular: true,
                                              ),
                                            ),
                                          ],
                                        ),
                                      const SizedBox(height: 2),
                                      BriskEmojiText(
                                        preview,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: BriskType.bodyCompact(
                                          isPersian: BidiDetector.detect(
                                                preview,
                                              ) ==
                                              TextDirection.rtl,
                                          color: colors.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                TextButton(
                                  key: ValueKey('pinned-dialog-jump-$idx'),
                                  onPressed: () {
                                    Navigator.of(dialogCtx).pop();
                                    setState(() {
                                      _pinnedIndexByRoom[room.id] = idx;
                                    });
                                    _jumpToEventId(eventId);
                                  },
                                  child: Text(
                                    s.isRtl ? 'پرش' : 'Jump',
                                    style: BriskType.caption(
                                      isPersian: s.isRtl,
                                      color: colors.brandText,
                                      weight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (room.canPinMessages && msg != null)
                                  BriskIconButton(
                                    key: ValueKey('pinned-dialog-unpin-$idx'),
                                    tooltip: s.unpin,
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 16,
                                    ),
                                    onPressed: () async {
                                      Navigator.of(dialogCtx).pop();
                                      await c.togglePin(room, msg);
                                    },
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    ),
                    if (!room.canPinMessages) ...[
                      Divider(height: 1, thickness: 1, color: colors.borderSubtle),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              LucideIcons.lock,
                              size: 14,
                              color: colors.textMuted,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                s.isRtl
                                    ? 'اجازه سنجاق کردن پیام را ندارید'
                                    : "You don't have permission to pin messages",
                                style: BriskType.caption(
                                  isPersian: s.isRtl,
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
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
      // Deduplicate CallHistoryStore records against canonical timeline call
      // ChatMessages by callId OR ±5s timestamp match (keeping the store intact).
      final msgCallIds = <String>{};
      final msgCallTimestamps = <int>[];
      for (final m in messages) {
        if (!m.isCall) continue;
        if (m.callId != null && m.callId!.isNotEmpty) {
          msgCallIds.add(m.callId!);
        }
        msgCallTimestamps.add(m.timestampMs);
      }
      for (final ce in callEntries) {
        final dupById = ce.id.isNotEmpty && msgCallIds.contains(ce.id);
        final dupByTime = msgCallTimestamps.any(
          (ts) => (ce.timestampMs - ts).abs() <= 5000,
        );
        if (dupById || dupByTime) continue;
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
      subtitle:
          '${BriskDateFormatter.formatDateSeparator(m.timestamp, isPersian: c.strings.isRtl)} · ${BriskDateFormatter.formatMessageTime(m.timestamp, isPersian: c.strings.isRtl)}',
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
      final server = c.session?.serverName ?? 'example.org';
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

    final wasEditing = c.editingMessage != null;
    if (wasEditing) {
      _lastEditingId = null;
      _restoreComposerFromDraft(room.id);
    } else {
      _composer.clear();
    }
    setState(() => _showEmojiPicker = false);
    await c.sendMessage(raw, forcePlainText: room.isAdminRoom && !sendAsBot);
    _focusNode.requestFocus();
  }

  Future<void> _handleSendSilent() async {
    final c = widget.controller;
    final room = c.selectedRoom;
    final raw = _composer.text.trim();
    if (room == null || raw.isEmpty || c.editingMessage != null) return;
    final replyToId = c.replyingTo?.id;
    _composer.clear();
    c.updateDraft(room.id, '');
    if (replyToId != null) {
      c.cancelReply();
    }
    setState(() => _showEmojiPicker = false);
    await c.matrixService.sendSilentTextMessage(
      roomId: room.id,
      body: raw,
      replyToEventId: replyToId,
    );
    if (mounted) _focusNode.requestFocus();
  }

  Future<void> _showSendOptionsMenu(
    Offset globalPosition,
    RoomSummary room,
  ) async {
    final c = widget.controller;
    if (c.editingMessage != null || _composer.text.trim().isEmpty) return;
    final colors = context.briskColors;
    final s = c.strings;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final choice = await showMenu<String>(
      context: context,
      color: colors.elevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BriskRadius.md,
        side: BorderSide(color: colors.borderSubtle),
      ),
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
        Offset.zero & overlay.size,
      ),
      items: <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          key: const ValueKey('desktop-send-silently-item'),
          value: 'silent',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                LucideIcons.bellOff,
                size: 15,
                color: colors.textSecondary,
              ),
              const SizedBox(width: BriskSpacing.sp8),
              Text(
                s.isRtl ? 'ارسال بی‌صدا' : 'Send silently',
                style: BriskType.bodyCompact(
                  isPersian: s.isRtl,
                  color: colors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    if (choice == 'silent' && mounted) {
      await _handleSendSilent();
    }
  }

  Future<void> _openShareLocationDialog(RoomSummary room) async {
    final c = widget.controller;
    final picked = await showLocationPickerDialog(
      context,
      isPersian: c.strings.isRtl,
      tileProvider: widget.mapTileProvider,
    );
    if (picked == null || !mounted) return;
    final label = (picked.label != null && picked.label!.trim().isNotEmpty)
        ? picked.label!.trim()
        : picked.formatCoordinates();
    await c.matrixService.sendLocationMessage(
      roomId: room.id,
      latitude: picked.latitude,
      longitude: picked.longitude,
      label: label,
    );
  }

  Future<void> _openShareContactDialog(RoomSummary room) async {
    final c = widget.controller;
    final seen = <String>{};
    final contacts = <ContactCardData>[];
    void addContact(String userId, String displayName, {String? avatarUrl}) {
      final uid = userId.trim();
      if (!ContactCardData.isValidMatrixUserId(uid) || !seen.add(uid)) return;
      contacts.add(
        ContactCardData(
          userId: uid,
          displayName: displayName.trim().isNotEmpty ? displayName.trim() : uid,
          avatarUrl: avatarUrl,
        ),
      );
    }

    for (final m in c.membersForRoom(room.id)) {
      addContact(m.userId, m.displayName, avatarUrl: m.avatarUrl);
    }
    for (final r in c.allRooms) {
      if (r.isDirect && r.directPeerUserId != null) {
        addContact(r.directPeerUserId!, r.displayName, avatarUrl: r.avatarUrl);
      }
    }

    final picked = await showShareContactDialog(
      context,
      contacts: contacts,
      isPersian: c.strings.isRtl,
    );
    if (picked == null || !mounted) return;
    await c.matrixService.sendContactCard(
      roomId: room.id,
      contactUserId: picked.userId,
      displayName: picked.effectiveName,
    );
  }

  static bool _isMessageMentionForSelf(
    ChatMessage msg, {
    required String myUserId,
    String? myDisplayName,
  }) {
    if (msg.isOwn ||
        msg.isCall ||
        msg.isPinSystemEvent ||
        msg.isLifecycleNotice) {
      return false;
    }
    final haystack =
        msg.formattedBody != null && msg.formattedBody!.isNotEmpty
            ? '${msg.body}\n${msg.formattedBody}'
            : msg.body;
    if (haystack.trim().isEmpty) return false;
    final lower = haystack.toLowerCase();
    final trimmedUid = myUserId.trim().toLowerCase();
    if (trimmedUid.isNotEmpty) {
      if (lower.contains(trimmedUid)) return true;
      final clean =
          trimmedUid.startsWith('@') ? trimmedUid.substring(1) : trimmedUid;
      final colonIdx = clean.indexOf(':');
      final localpart = colonIdx > 0 ? clean.substring(0, colonIdx) : clean;
      if (localpart.isNotEmpty) {
        final escapedLocal = RegExp.escape(localpart);
        final localPattern = RegExp(
          '(^|[\\s(\\[{\'"،,])@$escapedLocal(?![a-z0-9._=-])',
          caseSensitive: false,
        );
        if (localPattern.hasMatch(haystack)) return true;
      }
    }
    final roomPattern = RegExp(
      r'(^|[\s(\[{\x27",،])@room(?![a-z0-9._=-])',
      caseSensitive: false,
    );
    if (roomPattern.hasMatch(haystack)) return true;

    final trimmedName = (myDisplayName ?? '').trim();
    if (trimmedName.isNotEmpty) {
      final escapedName = RegExp.escape(trimmedName);
      final namePattern = RegExp(
        '(^|[\\s(\\[{\'"،,])@$escapedName(?![\\p{L}\\p{N}_-])',
        caseSensitive: false,
        unicode: true,
      );
      if (namePattern.hasMatch(haystack)) return true;
    }
    return false;
  }

  List<String> _computeUnreadMentionIds({
    required RoomSummary room,
    required List<ChatMessage> messages,
    required UnreadDividerState? unreadDivider,
  }) {
    final c = widget.controller;
    final myUid = c.session?.userId ?? '';
    if (myUid.isEmpty || messages.isEmpty) return const <String>[];

    List<ChatMessage> unreadSlice = const <ChatMessage>[];
    if (unreadDivider != null) {
      final idx =
          messages.indexWhere((m) => m.id == unreadDivider.firstUnreadEventId);
      if (idx != -1) {
        unreadSlice = messages.sublist(idx);
      }
    }
    if (unreadSlice.isEmpty &&
        room.ownLastReadEventId != null &&
        room.ownLastReadEventId!.isNotEmpty) {
      final idx = messages.indexWhere((m) => m.id == room.ownLastReadEventId);
      if (idx != -1 && idx + 1 < messages.length) {
        unreadSlice = messages.sublist(idx + 1);
      }
    }
    if (unreadSlice.isEmpty && room.unreadCount > 0) {
      final nonOwn = messages
          .where((m) =>
              !m.isOwn &&
              !m.isCall &&
              !m.isPinSystemEvent &&
              !m.isLifecycleNotice)
          .toList(growable: false);
      if (nonOwn.isNotEmpty) {
        final take = math.min(room.unreadCount, nonOwn.length);
        unreadSlice = nonOwn.sublist(nonOwn.length - take);
      }
    }
    if (unreadSlice.isEmpty) return const <String>[];

    final myName = c.myProfile?.displayName;
    final result = <String>[];
    for (final m in unreadSlice) {
      if (_visitedMentionIds.contains(m.id)) continue;
      if (_isMessageMentionForSelf(
        m,
        myUserId: myUid,
        myDisplayName: myName,
      )) {
        result.add(m.id);
      }
    }
    return result;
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

  Future<void> _startVoiceRecording(RoomSummary room) async {
    final c = widget.controller;
    final s = c.strings;
    if (_voiceService.isRecordingActive) {
      if (!_voiceRecorderOpen && mounted) {
        setState(() => _voiceRecorderOpen = true);
      }
      return;
    }
    setState(() => _showEmojiPicker = false);
    final started = await _voiceService.startRecording(
      accountId: c.session?.userId ?? 'local',
      roomId: room.id,
    );
    if (!mounted) return;
    if (started) {
      setState(() => _voiceRecorderOpen = true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isRtl
                ? 'دسترسی به میکروفون امکان‌پذیر نیست.'
                : 'Microphone permission denied or unavailable.',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _openCreatePollDialog(RoomSummary room) async {
    final c = widget.controller;
    final result = await showCreatePollDialog(
      context,
      isPersian: c.strings.isRtl,
    );
    if (result == null || !mounted) return;
    await c.sendPollStart(
      roomId: room.id,
      question: result.question,
      options: result.options,
      disclosed: result.kind == PollKind.disclosed,
    );
  }

  Future<void> _openMediaSendAndDeliver(
    List<MediaDraftItem> items, {
    bool initialCompress = true,
  }) async {
    if (!mounted || items.isEmpty) return;
    final c = widget.controller;
    final room = c.selectedRoom;
    if (room == null) return;
    final result = await showMediaSendDialog(
      context,
      items: items,
      initialCompress: initialCompress,
      isRtl: c.strings.isRtl,
      animationsEnabled: c.animationsEnabled,
    );
    if (result == null || result.items.isEmpty) return;
    final caption = result.caption.trim();
    try {
      if (result.items.length > 1) {
        if (result.compress && result.items.any((it) => it.isImage)) {
          for (var i = 0; i < result.items.length; i++) {
            final it = result.items[i];
            final itemCaption = i == 0 && caption.isNotEmpty ? caption : null;
            if (it.isImage) {
              final bytes = await File(it.path).readAsBytes();
              final meta = BriskBlurHashHelper.extractMetadata(bytes);
              await c.sendRichMediaFile(
                roomId: room.id,
                filename: it.filename,
                bytes: bytes,
                mimeType: it.mimeType,
                caption: itemCaption,
                width: meta?.width,
                height: meta?.height,
                blurhash: meta?.blurHash,
              );
            } else {
              await c.sendFile(
                filePath: it.path,
                filename: it.filename,
                mimeType: it.mimeType,
                caption: itemCaption ?? '',
              );
            }
          }
        } else {
          await c.sendMediaBatch(
            items: result.items
                .map((it) => (
                      filePath: it.path,
                      filename: it.filename,
                      mimeType: result.compress
                          ? it.mimeType
                          : 'application/octet-stream',
                    ))
                .toList(growable: false),
            caption: caption,
          );
        }
      } else {
        final it = result.items.first;
        if (it.isImage && result.compress) {
          final bytes = await File(it.path).readAsBytes();
          final meta = BriskBlurHashHelper.extractMetadata(bytes);
          await c.sendRichMediaFile(
            roomId: room.id,
            filename: it.filename,
            bytes: bytes,
            mimeType: it.mimeType,
            caption: caption.isEmpty ? null : caption,
            width: meta?.width,
            height: meta?.height,
            blurhash: meta?.blurHash,
          );
        } else {
          await c.sendFile(
            filePath: it.path,
            filename: it.filename,
            mimeType:
                result.compress ? it.mimeType : 'application/octet-stream',
            caption: caption,
          );
        }
      }
    } finally {
      await cleanupBriskEditedTempFiles(result.tempFilesToCleanup);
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

  Future<void> _handlePasteOrPlainText(String roomId) async {
    final handledMedia = await _handlePasteFromClipboard();
    if (handledMedia || !mounted) return;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text;
      if (text == null || text.isEmpty || !mounted) return;
      final val = _composer.value;
      final sel = val.selection;
      final start =
          sel.isValid ? sel.start.clamp(0, val.text.length) : val.text.length;
      final end =
          sel.isValid ? sel.end.clamp(0, val.text.length) : val.text.length;
      final nextText = val.text.replaceRange(start, end, text);
      final nextOffset = start + text.length;
      _composer.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: nextOffset),
      );
      if (widget.controller.editingMessage == null) {
        widget.controller.updateDraft(roomId, nextText);
      }
    } catch (_) {}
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
    var hadFailure = false;
    for (var i = 0; i < msgs.length; i++) {
      final failed = await c.forwardMessageToTargets(
        message: msgs[i],
        targetRoomIds: result.targetRoomIds,
        includeSavedMessages: result.includeSavedMessages,
        hideSender: result.hideSender,
        comment: i == msgs.length - 1 ? result.comment : '',
        clearPreviousError: i == 0 && !hadFailure,
      );
      if (failed.isNotEmpty) {
        hadFailure = true;
      }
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

  Future<void> _saveSelectedMessages(
      RoomSummary room, List<ChatMessage> msgs) async {
    if (msgs.isEmpty) return;
    final c = widget.controller;
    await c.saveMessagesToSavedMessages(room: room, messages: msgs);
    if (!mounted) return;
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

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final p = context.palette;
    final room = c.selectedRoom;
    final animate = BriskMotion.isEnabled(
      context,
      settingEnabled: c.animationsEnabled,
    );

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
    final serverName = c.session?.serverName ?? 'example.org';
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

    final isSaved = c.isSavedMessagesRoom(room.id);
    final activeTagFilter = isSaved ? c.activeSavedTagFilter : null;
    if (c.pendingJumpToEventId != null && c.pendingJumpNonce != _lastJumpNonce) {
      _lastJumpNonce = c.pendingJumpNonce;
      final targetId = c.pendingJumpToEventId!;
      c.consumePendingJumpToEvent();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _jumpToEventId(targetId);
      });
    }
    final baseMessages = room.isAdminRoom
        ? (isBotThread ? botMessages : humanAdminMessages)
        : allRoomMessages;
    final messages = (isSaved && activeTagFilter != null)
        ? baseMessages
            .where((m) => c.tagsForSavedMessage(m).contains(activeTagFilter))
            .toList(growable: false)
        : baseMessages;

    // In-chat search state & chronological matches (`oldest -> newest`).
    if (!c.showInChatSearch) {
      if (_inChatSearchController.text.isNotEmpty) {
        _inChatSearchController.clear();
      }
      _inChatMatchIndex = 0;
      _lastInChatSearchQuery = '';
    } else if (_inChatSearchController.text != c.inChatSearchQuery) {
      _inChatSearchController.value = TextEditingValue(
        text: c.inChatSearchQuery,
        selection: TextSelection.collapsed(offset: c.inChatSearchQuery.length),
      );
    }
    final activeSearchQuery =
        c.showInChatSearch ? c.inChatSearchQuery.trim() : '';
    final activeSearchLower = activeSearchQuery.toLowerCase();
    final List<ChatMessage> inChatMatches = activeSearchLower.isEmpty
        ? const <ChatMessage>[]
        : messages
            .where(
              (m) =>
                  !m.isPinSystemEvent &&
                  m.body.toLowerCase().contains(activeSearchLower),
            )
            .toList(growable: false);
    if (activeSearchQuery != _lastInChatSearchQuery ||
        room.id != _lastInChatSearchRoomId) {
      _lastInChatSearchQuery = activeSearchQuery;
      _lastInChatSearchRoomId = room.id;
      _inChatMatchIndex = 0;
      if (inChatMatches.isNotEmpty) {
        final targetId = inChatMatches.first.id;
        final expectedQuery = activeSearchQuery;
        final expectedRoomId = room.id;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_lastInChatSearchQuery == expectedQuery &&
              _lastInChatSearchRoomId == expectedRoomId &&
              c.showInChatSearch) {
            _jumpToEventId(targetId);
          }
        });
      }
    }
    final clampedSearchMatchIndex = inChatMatches.isEmpty
        ? 0
        : _inChatMatchIndex.clamp(0, inChatMatches.length - 1);
    final String searchCountLabel = activeSearchQuery.isEmpty
        ? ''
        : (inChatMatches.isEmpty
            ? (s.isRtl ? 'نتیجه‌ای یافت نشد' : 'No matches')
            : BriskDigits.localize(
                '${clampedSearchMatchIndex + 1} / ${inChatMatches.length}',
                isPersian: s.isRtl,
              ));
    final hasUnavailableKeyMessages = !room.isInvite &&
        !isConsoleOpen &&
        _cachedHasUnavailableKeys;
    final galleryMessages = _galleryMessagesFor(messages);
    final members = c.membersForRoom(room.id);
    final selectedMessages = _selectedMsgIds.isEmpty
        ? const <ChatMessage>[]
        : messages
            .where((m) => _selectedMsgIds.contains(m.id))
            .toList(growable: false);
    final allSelectedDeletable =
        selectedMessages.isNotEmpty && selectedMessages.every(c.canDeleteMessage);
    final pending = c.currentPending;
    final unreadDivider = (!room.isInvite && !isConsoleOpen)
        ? c.unreadDividerForRoom(room.id)
        : null;
    if (_lastWindowFocused != null &&
        !_lastWindowFocused! &&
        c.isWindowFocused) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _scheduleViewportReadCheck(delay: const Duration(milliseconds: 60));
        }
      });
    }
    _lastWindowFocused = c.isWindowFocused;
    final pinnedIds = room.pinnedEventIds.reversed.toList(growable: false);
    final activePinnedIdx = pinnedIds.isEmpty
        ? 0
        : (_pinnedIndexByRoom[room.id] ?? 0).clamp(0, pinnedIds.length - 1);
    final activePinnedId =
        pinnedIds.isNotEmpty ? pinnedIds[activePinnedIdx] : null;
    final pinnedMsg =
        activePinnedId != null ? c.findMessageById(room.id, activePinnedId) : null;
    if (activePinnedId != null && pinnedMsg == null) {
      _requestEventLoadIfMissing(room.id, activePinnedId);
    }
    final isMacOS = !kIsWeb && Platform.isMacOS;
    final useCtrlShortcuts = !kIsWeb && (Platform.isWindows || Platform.isLinux);
    final searchInChatLabel =
        useCtrlShortcuts ? s.searchInChat.replaceAll('Cmd+', 'Ctrl+') : s.searchInChat;
    final colors = context.briskColors;
    final headerAvatarColor = BriskAvatarHelper.toneFor(
      (room.isDirect ? c.directPeerUserId(room) : null) ?? room.avatarColorSeed,
      colors,
    );

    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          return _handleEscapeKey(room.id);
        }
        return KeyEventResult.ignored;
      },
      child: ChatWallpaperLayer(
      wallpaper: c.wallpaper,
      baseColor: colors.canvas,
      accent: colors.brandPrimary,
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
            constraints: const BoxConstraints(minHeight: 58),
            padding: const EdgeInsets.fromLTRB(14, 4, 12, 4),
            decoration: BoxDecoration(
              color: colors.surface1,
              border: Border(bottom: BorderSide(color: colors.borderSubtle)),
            ),
            child: LayoutBuilder(
              builder: (context, headerBox) {
                final isCompactHeader = headerBox.maxWidth < 560;
                return Row(
              children: [
                if (widget.showBackButton && widget.onBack != null)
                  BriskIconButton(
                    tooltip: s.back,
                    color: colors.textPrimary,
                    icon: const Icon(
                      LucideIcons.chevronLeftDir,
                      size: 20,
                    ),
                    onPressed: widget.onBack,
                  ),
                Expanded(
                  child: InkWell(
                    borderRadius: BriskRadius.md,
                    onTap: widget.onToggleInfo ?? c.toggleInfoPanel,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: Row(
                        children: [
                          BriskAvatar(
                            initials: BriskAvatarHelper.initialsFor(
                              c.isSavedMessagesRoom(room.id)
                                  ? (s.isRtl ? 'پیام‌های ذخیره‌شده' : 'Saved Messages')
                                  : room.displayName,
                            ),
                            color: c.isSavedMessagesRoom(room.id)
                                ? colors.brandPrimary
                                : headerAvatarColor,
                            size: 36,
                            isOnline: !c.isSavedMessagesRoom(room.id) &&
                                room.isDirect &&
                                (() {
                                  final peerId = c.directPeerUserId(room);
                                  return peerId != null && c.presenceStore.isUserOnline(peerId);
                                })(),
                            statusDotColor: colors.statusOnline,
                            statusRingColor: colors.surface1,
                            imageBytes: c.isSavedMessagesRoom(room.id)
                                ? null
                                : c.cachedAvatarBytes(room.avatarUrl),
                            imageKey: c.isSavedMessagesRoom(room.id)
                                ? null
                                : room.avatarUrl,
                            imageLoader: !c.isSavedMessagesRoom(room.id) &&
                                    room.avatarUrl != null
                                ? () => c.getAvatarBytes(room.avatarUrl!)
                                : null,
                            child: c.isSavedMessagesRoom(room.id)
                                ? Icon(
                                    LucideIcons.bookmark,
                                    color: colors.brandOnPrimary,
                                    size: 16,
                                  )
                                : room.isAdminRoom
                                    ? Icon(
                                        LucideIcons.terminal,
                                        color: BriskAvatarHelper.foregroundFor(
                                          headerAvatarColor,
                                          colors,
                                        ),
                                        size: 16,
                                      )
                                    : null,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: BriskEmojiText(
                                        c.isSavedMessagesRoom(room.id)
                                            ? (s.isRtl
                                                ? 'پیام‌های ذخیره‌شده'
                                                : 'Saved Messages')
                                            : room.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: BriskType.sectionTitle(
                                          isPersian: c.isSavedMessagesRoom(room.id)
                                              ? s.isRtl
                                              : BidiDetector.detect(room.displayName) ==
                                                  TextDirection.rtl,
                                          color: colors.textPrimary,
                                        ),
                                      ),
                                    ),
                                    if (!isCompactHeader &&
                                        room.encryptionState !=
                                            RoomEncryptionState.encrypted) ...[
                                      const SizedBox(width: 8),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(maxWidth: 170),
                                        child: BriskUnencryptedWarning(
                                          state: room.encryptionState,
                                          compact: room.isAdminRoom,
                                          isPersian: s.isRtl,
                                          size: 12,
                                        ),
                                      ),
                                    ],
                                    if (!isCompactHeader && room.isAdminRoom) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: colors.statusWarningSubtle,
                                          borderRadius: BriskRadius.sm,
                                          border: Border.all(color: colors.statusWarningBorder),
                                        ),
                                        child: Text(
                                          s.adminBadge,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: BriskType.micro(
                                            isPersian: s.isRtl,
                                            color: colors.statusWarning,
                                            weight: FontWeight.w600,
                                            tabular: false,
                                          ).copyWith(fontSize: 10, height: 1.15),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                ListenableBuilder(
                                  listenable: c.typingNotifier,
                                  builder: (_, _) {
                                    if (isSaved) {
                                      final countDigits = BriskDigits.localize(
                                        '${allRoomMessages.length}',
                                        isPersian: s.isRtl,
                                      );
                                      return Text(
                                        s.isRtl
                                            ? 'فضای شخصی رمزنگاری‌شده · $countDigits مورد'
                                            : 'Encrypted personal space · $countDigits items',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: BriskType.caption(
                                          isPersian: s.isRtl,
                                          color: colors.textMuted,
                                          tabular: true,
                                        ),
                                      );
                                    }
                                    final typing = c.typingLabelForRoom(room.id);
                                    if (typing != null) {
                                      return Text(
                                        typing,
                                        style: BriskType.caption(
                                          isPersian: s.isRtl,
                                          color: colors.glacierAccent,
                                          weight: FontWeight.w500,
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
                                          style: BriskType.caption(
                                            isPersian: s.isRtl,
                                            color: peerInfo.isOnline
                                                ? colors.statusOnline
                                                : colors.textMuted,
                                            weight: peerInfo.isOnline
                                                ? FontWeight.w500
                                                : FontWeight.w400,
                                          ),
                                        );
                                      }
                                      return Text(
                                        s.isRtl ? 'گفتگوی خصوصی' : 'Private chat',
                                        style: BriskType.caption(
                                          isPersian: s.isRtl,
                                          color: colors.textMuted,
                                        ),
                                      );
                                    }
                                    return Text(
                                      '${BriskDigits.localize('${room.memberCount}', isPersian: s.isRtl)} ${s.members}',
                                      style: BriskType.caption(
                                        isPersian: s.isRtl,
                                        color: colors.textMuted,
                                        tabular: true,
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (widget.callController != null &&
                    !room.isAdminRoom &&
                    !room.isInvite &&
                    !c.isSavedMessagesRoom(room.id)) ...[
                  if (!room.isDirect)
                    BriskIconButton(
                      tooltip: s.isRtl ? 'صحنه تماس گروهی' : 'Group call stage',
                      isActive: widget.callController!.isInCall &&
                          widget.callController!.roomId == room.id &&
                          widget.callController!.isGroupCall,
                      icon: const Icon(LucideIcons.users, size: 18),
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
                  const SizedBox(width: BriskSpacing.sp4),
                  BriskIconButton(
                    tooltip: s.call,
                    isActive: widget.callController!.isInCall &&
                        widget.callController!.roomId == room.id &&
                        !widget.callController!.isVideo,
                    icon: const Icon(LucideIcons.phone, size: 18),
                    onPressed: () => widget.callController!.startCall(
                      targetRoomId: room.id,
                      targetPeerName: room.displayName,
                      video: false,
                      isGroupCall: !room.isDirect,
                    ),
                  ),
                  const SizedBox(width: BriskSpacing.sp4),
                  BriskIconButton(
                    tooltip: s.videoCall,
                    isActive: widget.callController!.isInCall &&
                        widget.callController!.roomId == room.id &&
                        widget.callController!.isVideo,
                    icon: const Icon(LucideIcons.video, size: 18),
                    onPressed: () => widget.callController!.startCall(
                      targetRoomId: room.id,
                      targetPeerName: room.displayName,
                      video: true,
                      isGroupCall: !room.isDirect,
                    ),
                  ),
                ],
                if (room.isAdminRoom && !room.isInvite) ...[
                  _AdminModeSwitcher(
                    selectedIndex: isConsoleOpen ? 0 : (isBotThread ? 2 : 1),
                    botUnreadCount: unreadBotCount,
                    isRtl: s.isRtl,
                    compact: isCompactHeader,
                    onSelect: (index) {
                      if (index == 0) {
                        c.setAdminConsoleMode(true);
                      } else if (index == 1) {
                        c.setAdminConsoleMode(false);
                        c.setAdminBotThread(false);
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) _focusNode.requestFocus();
                        });
                      } else {
                        if (botMessages.isNotEmpty) {
                          c.markBotThreadSeen(
                            room.id,
                            botMessages.last.timestampMs,
                          );
                        }
                        c.setAdminConsoleMode(false);
                        c.setAdminBotThread(true);
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) _focusNode.requestFocus();
                        });
                      }
                    },
                  ),
                  const SizedBox(width: 6),
                ],
                if (!room.isAdminRoom || !isConsoleOpen) ...[
                  const SizedBox(width: BriskSpacing.sp4),
                  BriskIconButton(
                    tooltip: searchInChatLabel,
                    isActive: c.showInChatSearch,
                    icon: const Icon(LucideIcons.search, size: 18),
                    onPressed: c.toggleInChatSearch,
                  ),
                ],
                if (!room.isInvite) ...[
                  const SizedBox(width: BriskSpacing.sp4),
                  BriskIconButton(
                    tooltip: s.roomInfo,
                    icon: const Icon(LucideIcons.panelRight, size: 18),
                    onPressed: widget.onToggleInfo ?? c.toggleInfoPanel,
                  ),
                ],
              ],
            );
              },
            ),
          ),
          ),
          if (widget.showBackButton &&
              (c.syncState == SyncConnectionState.disconnected ||
                  c.syncState == SyncConnectionState.error))
            BriskStatusBanner(
              message: c.syncState == SyncConnectionState.error
                  ? (s.isRtl
                      ? 'خطای همگام‌سازی — در حال تلاش مجدد…'
                      : 'Connection issue — messages will queue until reconnected')
                  : (s.isRtl
                      ? 'آفلاین — پیام‌ها در صف ذخیره می‌شوند'
                      : 'Offline — messages will queue until reconnected'),
              variant: c.syncState == SyncConnectionState.error
                  ? BriskStatusBannerVariant.error
                  : BriskStatusBannerVariant.offline,
              actionLabel: s.retry,
              onAction: () => unawaited(c.matrixService.startSync()),
              isPersian: s.isRtl,
            ),
          () {
            Widget buildSearchBar() => Container(
                  key: const ValueKey('desktop-inchat-search-bar'),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: colors.surface1,
                    border:
                        Border(bottom: BorderSide(color: colors.borderSubtle)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 36,
                          child: Focus(
                            onKeyEvent: (_, event) {
                              if (event is KeyDownEvent) {
                                if (event.logicalKey ==
                                    LogicalKeyboardKey.escape) {
                                  _inChatSearchController.clear();
                                  _inChatMatchIndex = 0;
                                  _lastInChatSearchQuery = '';
                                  c.toggleInChatSearch();
                                  _focusNode.requestFocus();
                                  return KeyEventResult.handled;
                                }
                                if (event.logicalKey ==
                                        LogicalKeyboardKey.enter ||
                                    event.logicalKey ==
                                        LogicalKeyboardKey.numpadEnter) {
                                  final isShift =
                                      HardwareKeyboard.instance.isShiftPressed;
                                  _stepInChatSearch(
                                    inChatMatches,
                                    isShift ? -1 : 1,
                                  );
                                  return KeyEventResult.handled;
                                }
                              }
                              return KeyEventResult.ignored;
                            },
                            child: TextField(
                              key: const ValueKey(
                                'desktop-inchat-search-input',
                              ),
                              controller: _inChatSearchController,
                              focusNode: _inChatSearchFocusNode,
                              autofocus: true,
                              textInputAction: TextInputAction.search,
                              onChanged: c.setInChatSearchQuery,
                              onSubmitted: (_) =>
                                  _stepInChatSearch(inChatMatches, 1),
                              style: BriskType.bodyCompact(
                                isPersian: s.isRtl,
                                color: colors.textPrimary,
                              ),
                              decoration: InputDecoration(
                                hintText: searchInChatLabel,
                                prefixIcon: const Icon(
                                  Icons.search_rounded,
                                  size: 16,
                                ),
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (searchCountLabel.isNotEmpty) ...[
                        const SizedBox(width: BriskSpacing.sp8),
                        Text(
                          searchCountLabel,
                          key: const ValueKey('desktop-search-count'),
                          style: BriskType.caption(
                            isPersian: s.isRtl,
                            color: inChatMatches.isEmpty
                                ? colors.textMuted
                                : colors.textSecondary,
                            weight: FontWeight.w600,
                            tabular: true,
                          ),
                        ),
                      ],
                      const SizedBox(width: BriskSpacing.sp4),
                      BriskIconButton(
                        key: const ValueKey('desktop-search-prev'),
                        tooltip: s.isRtl
                            ? 'نتیجه قبلی (Shift+Enter)'
                            : 'Previous match (Shift+Enter)',
                        icon: const Icon(LucideIcons.chevronUp, size: 16),
                        onPressed: inChatMatches.isNotEmpty
                            ? () => _stepInChatSearch(inChatMatches, -1)
                            : null,
                      ),
                      BriskIconButton(
                        key: const ValueKey('desktop-search-next'),
                        tooltip: s.isRtl
                            ? 'نتیجه بعدی (Enter)'
                            : 'Next match (Enter)',
                        icon: const Icon(LucideIcons.chevronDown, size: 16),
                        onPressed: inChatMatches.isNotEmpty
                            ? () => _stepInChatSearch(inChatMatches, 1)
                            : null,
                      ),
                      BriskIconButton(
                        key: const ValueKey('desktop-search-close'),
                        tooltip: s.isRtl ? 'بستن جستجو' : 'Close search',
                        icon: const Icon(Icons.close_rounded, size: 16),
                        onPressed: () {
                          _inChatSearchController.clear();
                          _inChatMatchIndex = 0;
                          _lastInChatSearchQuery = '';
                          c.toggleInChatSearch();
                          _focusNode.requestFocus();
                        },
                      ),
                    ],
                  ),
                );
            if (animate) {
              return AnimatedSize(
                duration: BriskDurations.fast,
                curve: BriskCurves.easeOut,
                child: c.showInChatSearch
                    ? buildSearchBar()
                    : const SizedBox.shrink(),
              );
            }
            return c.showInChatSearch
                ? buildSearchBar()
                : const SizedBox.shrink();
          }(),
          if (pinnedIds.isNotEmpty && activePinnedId != null)
            Container(
              key: ValueKey('pinned-banner-${room.id}'),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: colors.surface1,
                border: Border(bottom: BorderSide(color: colors.borderSubtle)),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 3,
                    height: 30,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var seg = 0;
                            seg < math.min(pinnedIds.length, 4);
                            seg++) ...[
                          if (seg > 0) const SizedBox(height: 2),
                          Expanded(
                            child: Container(
                              width: 3,
                              decoration: BoxDecoration(
                                color: seg ==
                                        (activePinnedIdx %
                                            math.min(pinnedIds.length, 4))
                                    ? colors.glacierAccent
                                    : colors.borderStrong,
                                borderRadius: BriskRadius.full,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: BriskSpacing.sp8),
                  BriskPinIndicator(size: 14, color: colors.glacierAccent),
                  const SizedBox(width: BriskSpacing.sp8),
                  Expanded(
                    child: InkWell(
                      key: const ValueKey('pinned-bar-jump'),
                      borderRadius: BriskRadius.sm,
                      onTap: () => _jumpToEventId(activePinnedId),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              pinnedIds.length > 1
                                  ? (s.isRtl
                                      ? '${s.pinnedMessage} · ${BriskDigits.localize('${activePinnedIdx + 1}', isPersian: true)} از ${BriskDigits.localize('${pinnedIds.length}', isPersian: true)}'
                                      : '${s.pinnedMessage} · ${activePinnedIdx + 1} / ${pinnedIds.length}')
                                  : s.pinnedMessage,
                              style: BriskType.caption(
                                isPersian: s.isRtl,
                                color: colors.glacierAccent,
                                weight: FontWeight.w600,
                                tabular: true,
                              ),
                            ),
                            BriskEmojiText(
                              _previewForPinnedMessage(pinnedMsg, s.isRtl),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BriskType.bodyCompact(
                                isPersian: BidiDetector.detect(
                                      _previewForPinnedMessage(
                                        pinnedMsg,
                                        s.isRtl,
                                      ),
                                    ) ==
                                    TextDirection.rtl,
                                color: colors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (pinnedIds.length > 1) ...[
                    BriskIconButton(
                      key: const ValueKey('pinned-bar-prev'),
                      tooltip: s.isRtl
                          ? 'پیام سنجاق‌شده قبلی'
                          : 'Previous pinned',
                      icon: const Icon(LucideIcons.chevronUp, size: 16),
                      onPressed: () {
                        final nextIdx =
                            (activePinnedIdx - 1 + pinnedIds.length) %
                                pinnedIds.length;
                        setState(() {
                          _pinnedIndexByRoom[room.id] = nextIdx;
                        });
                        _jumpToEventId(pinnedIds[nextIdx]);
                      },
                    ),
                    BriskIconButton(
                      key: const ValueKey('pinned-bar-next'),
                      tooltip: s.isRtl
                          ? 'پیام سنجاق‌شده بعدی'
                          : 'Next pinned',
                      icon: const Icon(LucideIcons.chevronDown, size: 16),
                      onPressed: () {
                        final nextIdx =
                            (activePinnedIdx + 1) % pinnedIds.length;
                        setState(() {
                          _pinnedIndexByRoom[room.id] = nextIdx;
                        });
                        _jumpToEventId(pinnedIds[nextIdx]);
                      },
                    ),
                  ],
                  BriskIconButton(
                    key: const ValueKey('pinned-bar-list'),
                    tooltip: s.isRtl
                        ? 'فهرست پیام‌های سنجاق‌شده'
                        : 'Pinned messages',
                    icon: const Icon(LucideIcons.list, size: 16),
                    onPressed: () =>
                        _showPinnedMessagesDialog(context, room, pinnedIds),
                  ),
                  BriskIconButton(
                    key: const ValueKey('pinned-bar-unpin'),
                    tooltip: room.canPinMessages
                        ? s.unpin
                        : (s.isRtl
                            ? 'اجازه سنجاق کردن پیام را ندارید'
                            : "You don't have permission to pin messages"),
                    icon: Icon(
                      room.canPinMessages
                          ? Icons.close_rounded
                          : LucideIcons.lock,
                      size: room.canPinMessages ? 16 : 14,
                    ),
                    onPressed: (room.canPinMessages && pinnedMsg != null)
                        ? () => c.togglePin(room, pinnedMsg)
                        : null,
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
                serverName: c.session?.serverName ?? 'example.org',
                messages: c.currentMessages,
                strings: s,
                animationsEnabled: animate,
                onSendCommand: (cmd) => c.sendMessage(cmd),
                onOpenChat: () => c.setAdminConsoleMode(false),
              ),
            )
          else ...[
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
                          ? 'اعلان‌های این ترد برای مدیران در بی‌ریسک بی‌صدا است · همه مدیران گفتگو با ربات را می‌بینند'
                          : 'Muted in Brisk for all admins · Visible to every admin in this room',
                      style: TextStyle(fontSize: 11.5, color: p.mutedText),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          if (isSaved && activeTagFilter != null)
            Container(
              key: const ValueKey('saved-active-tag-bar'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: colors.brandSubtle,
                border: Border(bottom: BorderSide(color: colors.borderSelected)),
              ),
              child: Row(
                children: [
                  Icon(LucideIcons.hash, size: 14, color: colors.brandPrimary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      s.isRtl
                          ? 'نمایش پیام‌های دارای برچسب #$activeTagFilter (${BriskDigits.localize('${messages.length}', isPersian: true)})'
                          : 'Filtering by #$activeTagFilter (${messages.length})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.caption(
                        isPersian: s.isRtl,
                        color: colors.brandPrimary,
                        weight: FontWeight.w600,
                        tabular: true,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('saved-clear-tag-filter'),
                    onPressed: c.clearSavedTagFilter,
                    child: Text(s.isRtl ? 'حذف فیلتر' : 'Clear'),
                  ),
                ],
              ),
            ),
          if (hasUnavailableKeyMessages)
            _DesktopRestoreKeysBanner(
              isRtl: s.isRtl,
              onRestore: widget.onOpenPrivacySettings,
            ),
          if (animate)
            AnimatedSize(
              duration: BriskDurations.fast,
              curve: BriskCurves.easeOut,
              child: selectedMessages.isNotEmpty
                  ? _SelectionActionBar(
                      count: selectedMessages.length,
                      canDelete: allSelectedDeletable,
                      isRtl: s.isRtl,
                      onForward: () => _forwardMessages(selectedMessages),
                      onCopy: () => _copySelectedMessages(selectedMessages),
                      onSave: isSaved
                          ? null
                          : () => _saveSelectedMessages(room, selectedMessages),
                      onDelete: allSelectedDeletable
                          ? () => _animateDeleteMany(selectedMessages)
                          : null,
                      onCancel: _clearSelection,
                    )
                  : const SizedBox.shrink(),
            )
          else if (selectedMessages.isNotEmpty)
            _SelectionActionBar(
              count: selectedMessages.length,
              canDelete: allSelectedDeletable,
              isRtl: s.isRtl,
              onForward: () => _forwardMessages(selectedMessages),
              onCopy: () => _copySelectedMessages(selectedMessages),
              onSave: isSaved
                  ? null
                  : () => _saveSelectedMessages(room, selectedMessages),
              onDelete: allSelectedDeletable
                  ? () => _animateDeleteMany(selectedMessages)
                  : null,
              onCancel: _clearSelection,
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
                _pruneEntryKeys(entries);
                _syncEntranceEntries(
                  room.id,
                  entries,
                  isLoading: c.isLoadingCurrentRoom,
                );
                if (!c.isLoadingCurrentRoom && entries.isNotEmpty) {
                  if (unreadDivider != null &&
                      _scrolledToUnreadRoomId != room.id) {
                    _maybeJumpToUnreadDivider(room, entries, unreadDivider);
                  } else if (_lastEntryCountForRead != entries.length) {
                    _lastEntryCountForRead = entries.length;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) {
                        _scheduleViewportReadCheck(
                          delay: const Duration(milliseconds: 80),
                        );
                      }
                    });
                  }
                }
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
                        padding: const EdgeInsets.fromLTRB(0, 14, 0, 10),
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
                            final onCallBack = _callBackFor(
                              room: room,
                              isVideo: callEntry.isVideo,
                              peerName: callEntry.peerName,
                            );
                            return RepaintBoundary(
                              key: ValueKey('call-row-${entry.key}'),
                              child: Column(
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
                              ),
                            );
                          }

                          final groupedWithPrev = !entry.isSystemNotice &&
                              prev != null &&
                              !prev.isCall &&
                              !prev.isSystemNotice &&
                              prev.senderId == entry.senderId &&
                              (entry.first.timestampMs - prev.last.timestampMs).abs() <
                                  5 * 60 * 1000 &&
                              _sameDay(prev.last.timestamp, entry.first.timestamp);
                          final groupedWithNext = !entry.isSystemNotice &&
                              next != null &&
                              !next.isCall &&
                              !next.isSystemNotice &&
                              next.senderId == entry.senderId &&
                              (next.first.timestampMs - entry.last.timestampMs).abs() <
                                  5 * 60 * 1000 &&
                              _sameDay(entry.last.timestamp, next.first.timestamp);
                          final showUnreadDivider = unreadDivider != null &&
                              !entry.isCall &&
                              entry.messageIds.contains(
                                unreadDivider.firstUnreadEventId,
                              );

                          final replyTargetId = entry.first.replyToEventId;
                          final replied = replyTargetId != null
                              ? c.findMessageById(room.id, replyTargetId)
                              : null;
                          if (replyTargetId != null && replied == null) {
                            _requestEventLoadIfMissing(room.id, replyTargetId);
                          }
                          final isSelected =
                              entry.messageIds.every(_selectedMsgIds.contains);
                          final isDeleting =
                              entry.messageIds.every(_deletingIds.contains);
                          final memberAvatar = !room.isDirect && !entry.isOwn
                              ? _avatarUrlForMember(members, entry.senderId)
                              : null;

                          return RepaintBoundary(
                            key: ValueKey('msg-row-${entry.key}'),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (showDateSep)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 10),
                                    child: Container(
                                      key: _keyForDateSep(entry.key),
                                      height: _stickyPillHeight,
                                      padding: const EdgeInsets.symmetric(horizontal: 12),
                                      decoration: BoxDecoration(
                                        color: colors.surface2,
                                        borderRadius: BriskRadius.full,
                                        border: Border.all(
                                          color: colors.borderSubtle,
                                          width: 1.0,
                                        ),
                                      ),
                                      child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            _formatDateHeader(entry.timestamp, s.isRtl),
                                            style: BriskType.micro(
                                              isPersian: s.isRtl,
                                              color: colors.textSecondary,
                                              weight: FontWeight.w600,
                                              tabular: true,
                                            ).copyWith(height: 1.0),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                if (showUnreadDivider)
                                  Padding(
                                    key: _unreadDividerKey,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      key: ValueKey(
                                        'unread-messages-divider-${room.id}',
                                      ),
                                      children: [
                                        Expanded(
                                          child: Container(
                                            height: 1,
                                            color: colors.borderSelected,
                                          ),
                                        ),
                                        Container(
                                          margin: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colors.glacierSubtle,
                                            borderRadius: BriskRadius.full,
                                            border: Border.all(
                                              color: colors.borderSelected,
                                              width: 1.0,
                                            ),
                                          ),
                                          child: Text(
                                            unreadDivider.initialUnreadCount > 0
                                                ? (s.isRtl
                                                    ? 'پیام‌های خوانده‌نشده · ${BriskDigits.localize('${unreadDivider.initialUnreadCount}', isPersian: true)}'
                                                    : 'Unread messages · ${unreadDivider.initialUnreadCount}')
                                                : (s.isRtl
                                                    ? 'پیام‌های خوانده‌نشده'
                                                    : 'Unread messages'),
                                            style: BriskType.micro(
                                              isPersian: s.isRtl,
                                              color: colors.glacierAccent,
                                              weight: FontWeight.w600,
                                              tabular: true,
                                            ),
                                          ),
                                        ),
                                        Expanded(
                                          child: Container(
                                            height: 1,
                                            color: colors.borderSelected,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                            if (isDeleting)
                              const SizedBox(width: double.infinity, height: 0)
                            else
                              () {
                                final isHighlighted = _highlightedEventId != null &&
                                    entry.messageIds.contains(_highlightedEventId);
                                final animateRowEntrance =
                                    _freshEntryKeys.contains(entry.key);
                                return KeyedSubtree(
                                  key: _keyForEntry(entry.key),
                                  child: entry.isAlbum
                                      ? BriskJumpHighlight(
                                          highlighted: isHighlighted,
                                          enabled: animate,
                                          pulseKey: _highlightPulseNonce,
                                          borderRadius: BriskRadius.md,
                                          child: _AlbumBubbleRow(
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
                                            animateEntrance: animateRowEntrance,
                                            isPinned: entry.items.any(
                                              (m) => room.pinnedEventIds.contains(m.id),
                                            ),
                                            canPinMessages: room.canPinMessages,
                                            repliedMessage: replied,
                                            onTapReplyQuote: replyTargetId != null &&
                                                    replyTargetId.isNotEmpty
                                                ? () => _jumpToEventId(
                                                      replyTargetId,
                                                    )
                                                : null,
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
                                            onDelete: entry.items
                                                    .every(c.canDeleteMessage)
                                                ? () => _animateDeleteMany(entry.items)
                                                : null,
                                            onReact: (emoji) =>
                                                c.reactToMessage(entry.last, emoji),
                                            onTogglePin: () =>
                                                c.togglePin(room, entry.first),
                                            onSave: isSaved
                                                ? null
                                                : () => _saveSelectedMessages(
                                                    room,
                                                    entry.items,
                                                  ),
                                            onForward: () => _forwardMessages(entry.items),
                                            onCopy: () => _copySelectedMessages(entry.items),
                                          ),
                                        )
                                      : () {
                                          final msg = entry.singleMessage!;
                                          final isLocalUploading =
                                              msg.id.startsWith('local-') ||
                                              (msg.isPendingLocal &&
                                                  c.uploadProgressFor(msg.id) != null);
                                          final canDoubleTapReply =
                                              !_selectionMode &&
                                              !msg.isPendingLocal &&
                                              !msg.isCall &&
                                              msg.systemEventKind == null &&
                                              !msg.isLocation &&
                                              !msg.isContactCard &&
                                              (msg.pollJson == null ||
                                                  msg.pollJson!.trim().isEmpty);
                                          final bubble = MessageBubble(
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
                                            animateEntrance: animateRowEntrance,
                                            highlighted: isHighlighted,
                                            highlightPulseKey: _highlightPulseNonce,
                                            highlightQuery: c.showInChatSearch
                                                ? c.inChatSearchQuery
                                                : null,
                                                  isPinned: room.pinnedEventIds.contains(msg.id),
                                                  isDirect: room.isDirect,
                                                  canPinMessages: room.canPinMessages,
                                                  repliedMessage: replied,
                                                  onTapReplyQuote:
                                                      msg.replyToEventId != null &&
                                                              msg.replyToEventId!
                                                                  .isNotEmpty
                                                          ? () => _jumpToEventId(
                                                                msg.replyToEventId!,
                                                              )
                                                          : null,
                                                  onQuoteSelection: _quoteSelection,
                                                  mediaLoader: c.getMediaBytes,
                                                  voiceMessageService: _voiceService,
                                                  fileOpener: widget.fileOpener,
                                                  videoControllerFactory:
                                                      widget.videoControllerFactory,
                                                  accountId:
                                                      c.session?.userId ?? 'local',
                                                  isEncryptedRoom: room.isEncrypted,
                                                  canEndPoll: !msg.isPendingLocal &&
                                                      (msg.isOwn ||
                                                          c.canDeleteMessage(msg)),
                                                  onVotePoll: (optionIds) =>
                                                      unawaited(
                                                        c.voteInPoll(
                                                          roomId: room.id,
                                                          pollStartEventId: msg.id,
                                                          optionIds: optionIds,
                                                        ),
                                                      ),
                                                  onEndPoll: () => unawaited(
                                                    c.endPoll(
                                                      roomId: room.id,
                                                      pollStartEventId: msg.id,
                                                      fallbackText:
                                                          msg.body.trim().isNotEmpty
                                                              ? msg.body.trim()
                                                              : 'Poll ended.',
                                                    ),
                                                  ),
                                                  uploadProgress: isLocalUploading
                                                      ? c.uploadProgressFor(msg.id)
                                                      : null,
                                                  onCancelUpload: isLocalUploading
                                                      ? () => c.cancelUpload(msg.id)
                                                      : null,
                                                  onOpenMedia: (m) =>
                                                      _openGalleryForMessage(m, galleryMessages),
                                                  onCallBack: msg.isCall
                                                      ? _callBackFor(
                                                          room: room,
                                                          isVideo: msg.callVideo == true,
                                                          peerName: msg.senderName,
                                                        )
                                                      : null,
                                                  onTapSystemTarget: msg.isPinSystemEvent &&
                                                          msg.systemTargetEventId != null &&
                                                          msg.systemTargetEventId!.isNotEmpty
                                                      ? () => _jumpToEventId(
                                                            msg.systemTargetEventId!,
                                                          )
                                                      : null,
                                                  selectionMode: _selectionMode,
                                                  isSelected: isSelected,
                                                  onSelectStart: () =>
                                                      _startSelectionForEntry(entry),
                                                  onToggleSelect: () =>
                                                      _toggleSelectionForEntry(entry),
                                                  onAvatarTap: widget.onOpenUserProfile,
                                                  onMentionTap: widget.onOpenUserProfile,
                                                  onOpenDirectChat: (userId) =>
                                                      unawaited(c.createDm(userId)),
                                                  mapTileProvider: widget.mapTileProvider,
                                                  onRetry: msg.deliveryStatus == DeliveryStatus.failed
                                                      ? () {
                                                          final match = pending
                                                              .where((q) =>
                                                                  q.localId == msg.id ||
                                                                  q.body == msg.body)
                                                              .firstOrNull;
                                                          if (match != null) {
                                                            c.retryPending(match);
                                                          } else if (msg.isPendingLocal &&
                                                              !msg.id.startsWith('local-')) {
                                                            c.retryPending(
                                                              PendingOutgoing(
                                                                localId: msg.id,
                                                                roomId: msg.roomId,
                                                                body: msg.body,
                                                                replyToEventId: msg.replyToEventId,
                                                                status: PendingSendStatus
                                                                    .failedPermanent,
                                                                error: msg.sendError ?? '',
                                                                isMedia: msg.mediaKind != null,
                                                              ),
                                                            );
                                                          }
                                                        }
                                                      : null,
                                                  mentionResolver: c.resolveMentionPreview,
                                                  onReply: () {
                                                    c.startReply(msg);
                                                    _focusNode.requestFocus();
                                                  },
                                                  onEdit: msg.isOwn &&
                                                          msg.mediaKind == null &&
                                                          (msg.pollJson == null ||
                                                              msg.pollJson!
                                                                  .trim()
                                                                  .isEmpty)
                                                      ? () => c.startEdit(msg)
                                                      : null,
                                                  onDelete: c.canDeleteMessage(msg)
                                                      ? () => _animateDelete(msg)
                                                      : null,
                                                  onReport: !msg.isOwn &&
                                                          !msg.isPendingLocal &&
                                                          !isSaved
                                                      ? () async {
                                                          final reported =
                                                              await showReportMessageDialog(
                                                            context,
                                                            controller: c,
                                                            roomId: room.id,
                                                            message: msg,
                                                          );
                                                          if (reported &&
                                                              context.mounted) {
                                                            ScaffoldMessenger.of(
                                                              context,
                                                            ).showSnackBar(
                                                              SnackBar(
                                                                behavior:
                                                                    SnackBarBehavior
                                                                        .floating,
                                                                content: Text(
                                                                  s.isRtl
                                                                      ? 'گزارش برای مدیران سرور ارسال شد'
                                                                      : 'Report sent to server administrators',
                                                                ),
                                                              ),
                                                            );
                                                          }
                                                        }
                                                      : null,
                                                  onReact: (emoji) =>
                                                      c.reactToMessage(msg, emoji),
                                                  roomMembers: members,
                                                  selfUserId: c.session?.userId,
                                                  onInspectReaction: (reaction) =>
                                                      unawaited(
                                                        showReactionDetailsSheet(
                                                          context,
                                                          reactions:
                                                              msg.reactions,
                                                          initialEmoji:
                                                              reaction.key,
                                                          roomMembers: members,
                                                          selfUserId:
                                                              c.session?.userId,
                                                          strings: s,
                                                          avatarLoader:
                                                              c.getAvatarBytes,
                                                          onToggleReaction: msg
                                                                  .isPendingLocal
                                                              ? null
                                                              : (emoji) =>
                                                                  c.reactToMessage(
                                                                    msg,
                                                                    emoji,
                                                                  ),
                                                          animationsEnabled:
                                                              animate,
                                                        ),
                                                      ),
                                                  onTogglePin: () => c.togglePin(room, msg),
                                                  onEditTags: isSaved
                                                      ? () => _openTagsEditor(msg)
                                                      : null,
                                                  savedTags: isSaved
                                                      ? c.tagsForSavedMessage(msg)
                                                      : const [],
                                                  onTagTap: isSaved
                                                      ? c.setSavedTagFilter
                                                      : null,
                                                  onSave: isSaved
                                                      ? null
                                                      : () async {
                                                          await c.saveMessageToSavedMessages(
                                                            room: room,
                                                            message: msg,
                                                          );
                                                          if (!context.mounted) return;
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
                                          if (!canDoubleTapReply) return bubble;
                                          return GestureDetector(
                                            behavior: HitTestBehavior.deferToChild,
                                            onDoubleTap: () {
                                              c.startReply(msg);
                                              _focusNode.requestFocus();
                                            },
                                            child: bubble,
                                          );
                                              }(),
                                );
                              }(),
                              ],
                            ),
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
                                child: Container(
                                  height: _stickyPillHeight,
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  decoration: BoxDecoration(
                                    color: colors.surface2,
                                    borderRadius: BriskRadius.full,
                                    border: Border.all(
                                      color: colors.borderSubtle,
                                      width: 1.0,
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        _stickyDateLabel!,
                                        style: BriskType.micro(
                                          isPersian: s.isRtl,
                                          color: colors.textSecondary,
                                          weight: FontWeight.w600,
                                          tabular: true,
                                        ).copyWith(height: 1.0),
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
                Builder(
                  builder: (_) {
                    final unreadMentionIds = _computeUnreadMentionIds(
                      room: room,
                      messages: messages,
                      unreadDivider: unreadDivider,
                    );
                    return Positioned(
                      bottom: 14,
                      right: s.isRtl ? null : 16,
                      left: s.isRtl ? 16 : null,
                      child: RepaintBoundary(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (unreadMentionIds.isNotEmpty) ...[
                              _DesktopUnreadMentionFab(
                                key: const ValueKey(
                                  'desktop-unread-mention-fab',
                                ),
                                count: unreadMentionIds.length,
                                isPersian: s.isRtl,
                                onTap: () {
                                  final targetId = unreadMentionIds.first;
                                  setState(
                                    () => _visitedMentionIds.add(targetId),
                                  );
                                  _jumpToEventId(targetId);
                                },
                              ),
                              if (_showScrollToBottom)
                                const SizedBox(height: 8),
                            ],
                            ScrollToBottomFab(
                              visible: _showScrollToBottom,
                              unreadCount: room.unreadCount,
                              enabled: animate,
                              backgroundColor: colors.elevated,
                              iconColor: colors.textSecondary,
                              borderColor: colors.borderSubtle,
                              badgeColor: colors.brandPrimary,
                              onTap: _scrollToBottom,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            );
              },
            ),
          ),
          if (!room.isInvite && !isSaved)
            RepaintBoundary(
              child: ListenableBuilder(
                listenable: c.typingNotifier,
                builder: (context, _) {
                  final typingLabel = c.typingLabelForRoom(room.id);
                  if (typingLabel == null) return const SizedBox.shrink();
                  return _DesktopInStreamTypingPill(
                    key: const ValueKey('desktop-instream-typing'),
                    label: typingLabel,
                    isPersian: s.isRtl,
                    animationsEnabled: c.animationsEnabled,
                  );
                },
              ),
            ),
          for (final item in pending)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: item.status == PendingSendStatus.failedPermanent
                    ? colors.statusDangerSubtle
                    : item.status == PendingSendStatus.pausedTransient
                        ? colors.statusWarningSubtle
                        : colors.glacierSubtle,
                border: Border(
                  top: BorderSide(
                    color: item.status == PendingSendStatus.failedPermanent
                        ? colors.statusDangerBorder
                        : item.status == PendingSendStatus.pausedTransient
                            ? colors.statusWarningBorder
                            : colors.borderSelected,
                  ),
                ),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: BriskSpacing.timelineMaxWidth),
                  child: Row(
                    children: [
                      Icon(
                        item.status == PendingSendStatus.failedPermanent
                            ? Icons.error_outline_rounded
                            : item.status == PendingSendStatus.pausedTransient
                                ? Icons.pause_circle_outline_rounded
                                : Icons.schedule_rounded,
                        size: 16,
                        color: item.status == PendingSendStatus.failedPermanent
                            ? colors.statusDangerText
                            : item.status == PendingSendStatus.pausedTransient
                                ? colors.statusWarning
                                : colors.glacierAccent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          item.error.isNotEmpty ? '${item.body} · ${item.error}' : item.body,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.caption(
                            isPersian: s.isRtl,
                            color: item.status == PendingSendStatus.failedPermanent
                                ? colors.statusDangerText
                                : item.status == PendingSendStatus.pausedTransient
                                    ? colors.statusWarning
                                    : colors.textPrimary,
                          ),
                        ),
                      ),
                      if (item.status != PendingSendStatus.sending)
                        BriskButton(
                          label: s.retry,
                          variant: BriskButtonVariant.secondary,
                          compact: true,
                          isPersian: s.isRtl,
                          onPressed: () => c.retryPending(item),
                        ),
                      const SizedBox(width: 4),
                      BriskIconButton(
                        tooltip: s.isRtl ? 'بستن' : 'Dismiss',
                        icon: const Icon(Icons.close_rounded, size: 15),
                        onPressed: () => c.dismissPending(item.localId),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (c.isUploading)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              decoration: BoxDecoration(
                color: colors.surface1,
                border: Border(top: BorderSide(color: colors.borderSubtle)),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: BriskSpacing.timelineMaxWidth),
                  child: Row(
                    children: [
                      Icon(Icons.upload_rounded, size: 15, color: colors.glacierAccent),
                      const SizedBox(width: 8),
                      Text(
                        s.uploading,
                        style: BriskType.caption(
                          isPersian: s.isRtl,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (c.sendError != null)
            BriskStatusBanner(
              message: c.sendError!,
              variant: BriskStatusBannerVariant.error,
              isPersian: s.isRtl,
            ),
          if (room.isAdminRoom && isBotThread)
            AdminShortcutsBar(
              serverName: c.session?.serverName ?? 'example.org',
              onSelectCommand: (cmd) {
                c.setAdminBotThread(true);
                _composer.text = cmd;
                _composer.selection = TextSelection.collapsed(offset: cmd.length);
                c.updateDraft(room.id, cmd);
                _focusNode.requestFocus();
              },
            ),
          if (c.replyingTo != null || c.editingMessage != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: colors.surface1,
                border: Border(top: BorderSide(color: colors.borderSubtle)),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: BriskSpacing.timelineMaxWidth,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        c.editingMessage != null
                            ? Icons.edit_rounded
                            : Icons.reply_rounded,
                        size: 16,
                        color: c.editingMessage != null
                            ? colors.brandText
                            : colors.glacierAccent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: BriskEmojiText(
                          c.editingMessage != null
                              ? '${s.edit}: ${c.editingMessage!.body}'
                              : '${s.reply} · ${c.replyingTo!.senderName}: ${c.replyingTo!.body}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.bodyCompact(
                            isPersian: s.isRtl,
                            color: colors.textSecondary,
                          ),
                        ),
                      ),
                      BriskIconButton(
                        tooltip: s.isRtl ? 'لغو' : 'Cancel',
                        icon: const Icon(Icons.close_rounded, size: 16),
                        onPressed: () {
                          final wasEditing = c.editingMessage != null;
                          if (wasEditing) {
                            c.cancelEdit();
                            _lastEditingId = null;
                            _restoreComposerFromDraft(room.id);
                          } else {
                            c.cancelReply();
                            _lastReplyingId = null;
                          }
                          _focusNode.requestFocus();
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_showEmojiPicker)
            SizedBox(
              height: 380,
              width: double.infinity,
              child: ExpressionPanel(
                fullWidth: true,
                animationsEnabled: animate,
                onSelectEmoji: _insertEmoji,
                onClose: () => setState(() => _showEmojiPicker = false),
              ),
            ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: colors.surface1,
              border: Border(top: BorderSide(color: colors.borderSubtle)),
            ),
            child: BriskMentionAutocomplete(
              key: _mentionAutocompleteKey,
              controller: _composer,
              members: members,
              excludeUserId: c.session?.userId,
              strings: s,
              avatarLoader: c.getAvatarBytes,
              onMentionSelected: (_) {
                if (c.editingMessage == null) {
                  c.updateDraft(room.id, _composer.text);
                }
                _focusNode.requestFocus();
              },
              child: ValueListenableBuilder<TextEditingValue>(
                valueListenable: _composer,
                builder: (_, value, _) {
                  final hasText =
                      value.text.trim().isNotEmpty || c.editingMessage != null;
                  final inputDir =
                      BidiDetector.detect(value.text, fallback: s.direction);
                  final isMultiline = value.text.contains('\n');
                  final isInputPersian = inputDir == TextDirection.rtl;

                  if (_voiceRecorderOpen && _voiceService.isRecordingActive) {
                    return BriskVoiceRecorderBar(
                      key: const ValueKey('desktop-voice-recorder-bar'),
                      service: _voiceService,
                      isRtl: s.isRtl,
                      onCancel: () async {
                        await _voiceService.cancelRecording();
                        if (mounted) {
                          setState(() => _voiceRecorderOpen = false);
                        }
                      },
                      onSend: (note) async {
                        if (mounted) {
                          setState(() => _voiceRecorderOpen = false);
                        }
                        if (note.bytes.isEmpty) return;
                        await c.sendVoiceMessage(
                          roomId: room.id,
                          filename: note.filename,
                          bytes: note.bytes,
                          durationMs: note.duration.inMilliseconds,
                          waveform: note.toMatrixWaveform(),
                        );
                      },
                    );
                  }

                  return Row(
                    crossAxisAlignment:
                        isMultiline ? CrossAxisAlignment.end : CrossAxisAlignment.center,
                    children: [
                      if (!room.isAdminRoom)
                        PopupMenuButton<String>(
                          key: const ValueKey('desktop-attach-menu-btn'),
                          enabled: !c.isUploading,
                          tooltip: s.attachFile,
                          color: colors.elevated,
                          surfaceTintColor: Colors.transparent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BriskRadius.md,
                            side: BorderSide(color: colors.borderSubtle),
                          ),
                          onSelected: (choice) {
                            if (choice == 'file') {
                              unawaited(_pickAndSendFile());
                            } else if (choice == 'poll') {
                              unawaited(_openCreatePollDialog(room));
                            } else if (choice == 'location') {
                              unawaited(_openShareLocationDialog(room));
                            } else if (choice == 'contact') {
                              unawaited(_openShareContactDialog(room));
                            }
                          },
                          itemBuilder: (_) => <PopupMenuEntry<String>>[
                            PopupMenuItem<String>(
                              key: const ValueKey('desktop-attach-file-menu-item'),
                              value: 'file',
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    LucideIcons.paperclip,
                                    size: 16,
                                    color: colors.textPrimary,
                                  ),
                                  const SizedBox(width: BriskSpacing.sp8),
                                  Text(
                                    s.attachFile,
                                    style: BriskType.bodyCompact(
                                      isPersian: s.isRtl,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            PopupMenuItem<String>(
                              key: const ValueKey('desktop-create-poll-menu-item'),
                              value: 'poll',
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    LucideIcons.chartBar,
                                    size: 16,
                                    color: colors.brandPrimary,
                                  ),
                                  const SizedBox(width: BriskSpacing.sp8),
                                  Text(
                                    s.isRtl ? 'ایجاد نظرسنجی' : 'Create poll',
                                    style: BriskType.bodyCompact(
                                      isPersian: s.isRtl,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            PopupMenuItem<String>(
                              key: const ValueKey('desktop-attach-location-menu-item'),
                              value: 'location',
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    LucideIcons.mapPin,
                                    size: 16,
                                    color: colors.brandPrimary,
                                  ),
                                  const SizedBox(width: BriskSpacing.sp8),
                                  Text(
                                    s.isRtl ? 'ارسال موقعیت' : 'Share location',
                                    style: BriskType.bodyCompact(
                                      isPersian: s.isRtl,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            PopupMenuItem<String>(
                              key: const ValueKey('desktop-attach-contact-menu-item'),
                              value: 'contact',
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    LucideIcons.contact,
                                    size: 16,
                                    color: colors.glacierAccent,
                                  ),
                                  const SizedBox(width: BriskSpacing.sp8),
                                  Text(
                                    s.isRtl ? 'ارسال مخاطب' : 'Share contact',
                                    style: BriskType.bodyCompact(
                                      isPersian: s.isRtl,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          child: SizedBox(
                            width: 36,
                            height: 36,
                            child: Center(
                              child: Icon(
                                LucideIcons.paperclip,
                                size: 19,
                                color: c.isUploading
                                    ? colors.textMuted
                                    : colors.textSecondary,
                              ),
                            ),
                          ),
                        )
                      else
                        BriskIconButton(
                          tooltip: s.attachFile,
                          icon: const Icon(LucideIcons.paperclip, size: 19),
                          onPressed: c.isUploading ? null : _pickAndSendFile,
                        ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Focus(
                          onKeyEvent: (_, event) {
                            final mentionState =
                                _mentionAutocompleteKey.currentState;
                            if (mentionState != null && mentionState.isOpen) {
                              final mentionResult =
                                  mentionState.handleKeyEvent(event);
                              if (mentionResult == KeyEventResult.handled) {
                                return KeyEventResult.handled;
                              }
                            }
                            if (event is KeyDownEvent) {
                              final hw = HardwareKeyboard.instance;
                              if (event.logicalKey == LogicalKeyboardKey.escape) {
                                return _handleEscapeKey(room.id);
                              }
                              if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                                  !hw.isShiftPressed &&
                                  !hw.isAltPressed &&
                                  !hw.isMetaPressed &&
                                  !hw.isControlPressed &&
                                  _focusNode.hasFocus &&
                                  _composer.text.isEmpty &&
                                  c.editingMessage == null &&
                                  c.replyingTo == null &&
                                  !_selectionMode) {
                                final editable =
                                    _findLastEditableOwnMessage(messages);
                                if (editable != null) {
                                  c.startEdit(editable);
                                  return KeyEventResult.handled;
                                }
                              }
                              if (event.logicalKey == LogicalKeyboardKey.keyV &&
                                  (hw.isMetaPressed || hw.isControlPressed) &&
                                  !hw.isAltPressed) {
                                unawaited(_handlePasteOrPlainText(room.id));
                                return KeyEventResult.handled;
                              }
                              if (event.logicalKey == LogicalKeyboardKey.enter) {
                                final composing = _composer.value.composing;
                                if (composing.isValid && !composing.isCollapsed) {
                                  return KeyEventResult.ignored;
                                }
                                if (c.sendOnEnter && !hw.isShiftPressed) {
                                  _handleSend();
                                  return KeyEventResult.handled;
                                }
                                if (!c.sendOnEnter &&
                                    (hw.isMetaPressed || hw.isControlPressed)) {
                                  _handleSend();
                                  return KeyEventResult.handled;
                                }
                              }
                            }
                            return KeyEventResult.ignored;
                          },
                        child: ListenableBuilder(
                          listenable: _focusNode,
                          builder: (_, _) => Container(
                            constraints: const BoxConstraints(minHeight: 40),
                            decoration: BoxDecoration(
                              color: colors.surface2,
                              borderRadius: BriskRadius.md,
                              border: Border.all(
                                color: _focusNode.hasFocus
                                    ? colors.brandPrimary
                                    : colors.borderSubtle,
                                width: _focusNode.hasFocus ? 1.5 : 1.0,
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: isMultiline
                                  ? CrossAxisAlignment.end
                                  : CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _composer,
                                    focusNode: _focusNode,
                                    minLines: 1,
                                    maxLines: 7,
                                    textDirection: inputDir,
                                    cursorColor: colors.brandPrimary,
                                    style: BriskType.body(
                                      isPersian: isInputPersian,
                                      color: colors.textPrimary,
                                    ).copyWith(fontSize: c.messageFontSize),
                                    onChanged: (t) {
                                      if (c.editingMessage == null) {
                                        c.updateDraft(room.id, t);
                                      }
                                    },
                                    decoration: InputDecoration(
                                      filled: false,
                                      hintText: room.isAdminRoom && isBotThread
                                          ? s.adminCommandHint
                                          : s.messageHint,
                                      hintStyle: BriskType.bodyCompact(
                                        isPersian: s.isRtl,
                                        color: colors.textMuted,
                                      ),
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      isDense: true,
                                      contentPadding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                                    ),
                                  ),
                                ),
                                BriskIconButton(
                                  tooltip: s.emoji,
                                  isActive: _showEmojiPicker,
                                  icon: Icon(
                                    _showEmojiPicker
                                        ? LucideIcons.x
                                        : LucideIcons.smile,
                                    size: 18,
                                  ),
                                  onPressed: widget.onToggleExpressions ??
                                      () => setState(() => _showEmojiPicker = !_showEmojiPicker),
                                ),
                                const SizedBox(width: 2),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnimatedSwitcher(
                      duration: animate ? BriskDurations.fast : Duration.zero,
                      switchInCurve: BriskCurves.easeOut,
                      switchOutCurve: BriskCurves.easeOut,
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: ScaleTransition(
                          scale: Tween<double>(begin: 0.85, end: 1.0)
                              .animate(animation),
                          child: child,
                        ),
                      ),
                      child: (hasText || room.isAdminRoom)
                          ? (c.editingMessage == null && hasText)
                              ? Tooltip(
                                  message: s.send,
                                  triggerMode: TooltipTriggerMode.manual,
                                  child: Semantics(
                                    button: true,
                                    label: s.send,
                                    excludeSemantics: true,
                                    child: GestureDetector(
                                      key: const ValueKey('btn-send'),
                                      behavior: HitTestBehavior.opaque,
                                      onTap: _handleSend,
                                      onSecondaryTapUp: (details) => unawaited(
                                        _showSendOptionsMenu(
                                          details.globalPosition,
                                          room,
                                        ),
                                      ),
                                      onLongPressStart: (details) => unawaited(
                                        _showSendOptionsMenu(
                                          details.globalPosition,
                                          room,
                                        ),
                                      ),
                                      child: MouseRegion(
                                        cursor: SystemMouseCursors.click,
                                        child: Container(
                                          width: 40,
                                          height: 40,
                                          decoration: BoxDecoration(
                                            color: colors.brandPrimary,
                                            borderRadius: BriskRadius.sm,
                                          ),
                                          alignment: Alignment.center,
                                          child: Icon(
                                            LucideIcons.sendHorizontal,
                                            size: 18,
                                            color: colors.brandOnPrimary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              : BriskIconButton(
                                  key: ValueKey(
                                    c.editingMessage != null
                                        ? 'btn-save'
                                        : 'btn-send',
                                  ),
                                  tooltip: s.send,
                                  size: 40,
                                  backgroundColor: hasText
                                      ? colors.brandPrimary
                                      : colors.surface2,
                                  hoverColor: hasText
                                      ? colors.brandPrimaryHover
                                      : colors.surface2,
                                  color: hasText
                                      ? colors.brandOnPrimary
                                      : colors.textMuted,
                                  icon: Icon(
                                    c.editingMessage != null
                                        ? LucideIcons.check
                                        : LucideIcons.sendHorizontal,
                                    size: 18,
                                  ),
                                  onPressed: _handleSend,
                                )
                          : BriskIconButton(
                              key: const ValueKey('btn-mic'),
                              tooltip: s.voiceMessage,
                              size: 40,
                              icon: const Icon(LucideIcons.mic, size: 19),
                              onPressed: () => unawaited(_startVoiceRecording(room)),
                            ),
                    ),
                  ],
                );
              },
            ),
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
  bool get isPinSystemEvent =>
      !isCall && !isAlbum && singleMessage!.isPinSystemEvent;
  bool get isLifecycleNotice =>
      !isCall && !isAlbum && singleMessage!.isLifecycleNotice;
  bool get isSystemNotice => isPinSystemEvent || isLifecycleNotice;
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
    this.onSave,
    this.onDelete,
    required this.onCancel,
  });

  final int count;
  final bool canDelete;
  final bool isRtl;
  final VoidCallback onForward;
  final VoidCallback onCopy;
  final VoidCallback? onSave;
  final VoidCallback? onDelete;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;

    Widget actionBtn({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      Color? color,
    }) {
      final col = color ?? c.textPrimary;
      return InkWell(
        borderRadius: BriskRadius.sm,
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
                style: BriskType.labelStrong(
                  isPersian: isRtl,
                  color: col,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: c.surface1,
        border: Border(bottom: BorderSide(color: c.borderSubtle)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: c.surfaceSelected,
              borderRadius: BriskRadius.full,
              border: Border.all(color: c.borderSelected),
            ),
            child: Text(
              isRtl ? '$count انتخاب‌شده' : '$count selected',
              style: BriskType.caption(
                isPersian: isRtl,
                color: c.brandText,
                weight: FontWeight.w600,
                tabular: true,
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
                    color: c.brandText,
                    onTap: onForward,
                  ),
                  actionBtn(
                    icon: Icons.copy_rounded,
                    label: isRtl ? 'کپی' : 'Copy',
                    onTap: onCopy,
                  ),
                  if (onSave != null)
                    actionBtn(
                      icon: Icons.bookmark_add_outlined,
                      label: isRtl ? 'ذخیره' : 'Save',
                      onTap: onSave!,
                    ),
                  if (canDelete && onDelete != null)
                    actionBtn(
                      icon: Icons.delete_outline_rounded,
                      label: isRtl ? 'حذف' : 'Delete',
                      color: c.statusDangerText,
                      onTap: onDelete!,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          BriskButton(
            label: isRtl ? 'لغو' : 'Cancel',
            variant: BriskButtonVariant.ghost,
            compact: true,
            isPersian: isRtl,
            onPressed: onCancel,
          ),
        ],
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
    this.canPinMessages = true,
    this.repliedMessage,
    this.onTapReplyQuote,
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
  final bool canPinMessages;
  final ChatMessage? repliedMessage;
  final VoidCallback? onTapReplyQuote;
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
    final first = items.first;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final barrierScrim = context.briskColors.scrim;

    showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss menu',
      barrierColor: barrierScrim,
      transitionDuration:
          reducedMotion ? Duration.zero : const Duration(milliseconds: 140),
      transitionBuilder: (_, anim, _, child) => FadeTransition(
        opacity: anim.drive(CurveTween(curve: Curves.easeOutCubic)),
        child: child,
      ),
      pageBuilder: (ctx, anim, _) {
        final c = ctx.briskColors;
        final shadow = BriskElevation.floating(Theme.of(ctx).brightness);
        final safePadding =
            BriskAnchoredOverlayLayoutDelegate.computeSafePadding(ctx);
        final scaleAnim = anim.drive(
          Tween<double>(begin: 0.96, end: 1.0)
              .chain(CurveTween(curve: Curves.easeOutCubic)),
        );

        Widget row(IconData icon, String label, String value, {Color? color}) {
          final fg = color ?? c.textPrimary;
          return InkWell(
            borderRadius: BriskRadius.sm,
            onTap: () => Navigator.of(ctx).pop(value),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: BriskSpacing.minDesktopTarget,
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  children: [
                    Icon(icon, size: 16, color: fg),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.bodyCompact(
                          isPersian: strings.isRtl,
                          color: fg,
                          weight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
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
              CustomSingleChildLayout(
                delegate: BriskAnchoredOverlayLayoutDelegate(
                  anchor: position,
                  safePadding: safePadding,
                ),
                child: Directionality(
                  textDirection: strings.direction,
                  child: LayoutBuilder(
                    builder: (_, constraints) {
                      final cardWidth = math.min(280.0, constraints.maxWidth);
                      final card = SizedBox(
                        key: const ValueKey('desktop-album-context-menu'),
                        width: cardWidth,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: c.elevated,
                            borderRadius: BriskRadius.md,
                            boxShadow: shadow,
                          ),
                          child: ClipRRect(
                            borderRadius: BriskRadius.md,
                            child: Material(
                              type: MaterialType.transparency,
                              child: SingleChildScrollView(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 6),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (onReply != null &&
                                        !first.isPendingLocal)
                                      row(
                                        Icons.reply_rounded,
                                        strings.reply,
                                        'reply',
                                      ),
                                    if (onCopy != null)
                                      row(
                                        Icons.copy_rounded,
                                        strings.isRtl ? 'کپی' : 'Copy',
                                        'copy',
                                      ),
                                    if (onTogglePin != null &&
                                        !first.isPendingLocal)
                                      canPinMessages
                                          ? row(
                                              isPinned
                                                  ? Icons.push_pin_rounded
                                                  : Icons.push_pin_outlined,
                                              isPinned
                                                  ? strings.unpin
                                                  : strings.pin,
                                              'pin',
                                            )
                                          : Tooltip(
                                              message: strings.isRtl
                                                  ? 'اجازه سنجاق کردن پیام را ندارید'
                                                  : "You don't have permission to pin messages",
                                              child: Opacity(
                                                opacity: 0.55,
                                                child: ConstrainedBox(
                                                  constraints:
                                                      const BoxConstraints(
                                                    minHeight: BriskSpacing
                                                        .minDesktopTarget,
                                                  ),
                                                  child: Padding(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 14,
                                                      vertical: 8,
                                                    ),
                                                    child: Row(
                                                      children: [
                                                        Icon(
                                                          Icons
                                                              .push_pin_outlined,
                                                          size: 16,
                                                          color: c.textMuted,
                                                        ),
                                                        const SizedBox(
                                                            width: 10),
                                                        Expanded(
                                                          child: Text(
                                                            isPinned
                                                                ? strings.unpin
                                                                : strings.pin,
                                                            maxLines: 2,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: BriskType
                                                                .bodyCompact(
                                                              isPersian:
                                                                  strings.isRtl,
                                                              color:
                                                                  c.textMuted,
                                                              weight: FontWeight
                                                                  .w500,
                                                            ),
                                                          ),
                                                        ),
                                                        Icon(
                                                          LucideIcons.lock,
                                                          size: 13.5,
                                                          color: c.textMuted,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                    if (onSave != null)
                                      row(
                                        Icons.bookmark_add_outlined,
                                        strings.isRtl
                                            ? 'ذخیره آلبوم'
                                            : 'Save album',
                                        'save',
                                      ),
                                    if (onForward != null)
                                      row(
                                        Icons.shortcut_rounded,
                                        strings.forward,
                                        'forward',
                                      ),
                                    if (onSelectStart != null)
                                      row(
                                        Icons.check_circle_outline_rounded,
                                        strings.isRtl ? 'انتخاب' : 'Select',
                                        'select',
                                      ),
                                    if (onDelete != null) ...[
                                      Divider(
                                        height: 10,
                                        thickness: 1,
                                        color: c.borderSubtle,
                                      ),
                                      row(
                                        Icons.delete_outline_rounded,
                                        strings.delete,
                                        'delete',
                                        color: c.statusDangerText,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );

                      if (reducedMotion) return card;
                      return ScaleTransition(
                        scale: scaleAnim,
                        alignment: Alignment.center,
                        child: card,
                      );
                    },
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
    final c = context.briskColors;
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

    final radius = isOwn
        ? BriskRadius.outgoingBubble(
            isFirstInGroup: !groupedWithPrev,
            isLastInGroup: !groupedWithNext,
          )
        : BriskRadius.incomingBubble(
            isFirstInGroup: !groupedWithPrev,
            isLastInGroup: !groupedWithNext,
          );

    final bodyTextColor = isOwn ? c.bubbleOutgoingText : c.textPrimary;
    final metaColor = isOwn ? c.bubbleOutgoingMeta : c.textMuted;
    final readTickColor = isOwn ? c.bubbleOutgoingRead : c.glacierAccent;

    Widget buildSolidMetaPill() {
      const pillTextColor = Color(0xFFF5F8FF);
      return IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
          decoration: BoxDecoration(
            color: c.mediaTimestampPill,
            borderRadius: BriskRadius.full,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isPinned) ...[
                const BriskPinGlyph(size: 10, color: pillTextColor),
                const SizedBox(width: 3),
              ],
              Text(
                BriskDateFormatter.formatMessageTime(
                  last.timestamp,
                  isPersian: strings.isRtl,
                ),
                style: BriskType.micro(
                  isPersian: strings.isRtl,
                  color: pillTextColor,
                  tabular: true,
                ).copyWith(fontSize: 10.5, height: 1.1),
              ),
              if (isOwn) ...[
                const SizedBox(width: 3),
                BriskDeliveryTick(
                  status: status,
                  size: 12.5,
                  color: pillTextColor,
                  readColor: c.bubbleOutgoingRead,
                  errorColor: c.statusDanger,
                  animate: animationsEnabled,
                ),
              ],
            ],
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
          BriskDateFormatter.formatMessageTime(
            last.timestamp,
            isPersian: strings.isRtl,
          ),
          style: BriskType.micro(
            isPersian: strings.isRtl,
            color: metaColor,
            tabular: true,
          ).copyWith(fontSize: 10.5, height: 1.1),
        ),
        if (isOwn) ...[
          const SizedBox(width: 3),
          BriskDeliveryTick(
            status: status,
            size: 13,
            color: metaColor,
            readColor: readTickColor,
            errorColor: c.statusDanger,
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
          isUploading: m.id.startsWith('local-') ||
              (m.isPendingLocal && uploadProgressFor(m.id) != null),
          uploadProgress: (m.id.startsWith('local-') || m.isPendingLocal)
              ? uploadProgressFor(m.id)
              : null,
          onCancelUpload: (m.id.startsWith('local-') ||
                  (m.isPendingLocal && uploadProgressFor(m.id) != null))
              ? () => onCancelUpload(m.id)
              : null,
          title: m.senderName,
          subtitle: BriskDateFormatter.formatMessageTime(
            m.timestamp,
            isPersian: strings.isRtl,
          ),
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

    final bubbleWidget = Container(
      padding: EdgeInsets.all(!hasCaption && !hasHeaderAbove ? 4 : 6),
      decoration: BoxDecoration(
        color: isOwn ? c.bubbleOutgoing : c.bubbleIncoming,
        borderRadius: radius,
        border: isOwn ? null : Border.all(color: c.borderSubtle, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment:
            isOwn ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (first.isForwarded)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 5),
              child: BriskEmojiText(
                strings.isRtl
                    ? 'ارسال‌شده از ${first.forwardedFromSender}'
                    : 'Forwarded from ${first.forwardedFromSender}',
                style: BriskType.caption(
                  isPersian: strings.isRtl,
                  color: isOwn ? c.bubbleOutgoingMeta : c.glacierAccent,
                  weight: FontWeight.w600,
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
                child: BriskEmojiText(
                  first.senderName,
                  style: BriskType.labelStrong(
                    color: _senderColor(first.senderId),
                  ),
                ),
              ),
            ),
          if (repliedMessage != null)
            MouseRegion(
              cursor: onTapReplyQuote != null
                  ? SystemMouseCursors.click
                  : MouseCursor.defer,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTapReplyQuote,
                child: Container(
                  margin: const EdgeInsets.fromLTRB(2, 0, 2, 5),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  decoration: BoxDecoration(
                    color: isOwn ? c.bubbleOutgoingQuoteBg : c.incomingQuoteBg,
                    border: Border.all(
                      color: isOwn ? c.bubbleOutgoingQuoteBorder : c.borderSubtle,
                      width: 1.0,
                    ),
                    borderRadius: BriskRadius.sm,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.reply_rounded,
                            size: 13,
                            color: isOwn ? c.bubbleOutgoingRead : c.glacierAccent,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Builder(
                              builder: (_) {
                                final senderText = BriskDigits.localize(
                                  repliedMessage!.senderName,
                                  isPersian: strings.isRtl,
                                );
                                final senderDir = BidiDetector.detect(
                                  senderText,
                                  fallback: strings.direction,
                                );
                                return Text(
                                  senderText,
                                  textDirection: senderDir,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: BriskType.caption(
                                    isPersian: senderDir == TextDirection.rtl,
                                    color: isOwn
                                        ? c.bubbleOutgoingRead
                                        : c.glacierAccent,
                                    weight: FontWeight.w600,
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                      Builder(
                        builder: (_) {
                          final bodyText = BriskDigits.localize(
                            repliedMessage!.body,
                            isPersian: strings.isRtl,
                          );
                          final bodyDir = BidiDetector.detect(
                            bodyText,
                            fallback: strings.direction,
                          );
                          return Text(
                            bodyText,
                            textDirection: bodyDir,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BriskType.caption(
                              isPersian: bodyDir == TextDirection.rtl,
                              color: isOwn
                                  ? c.bubbleOutgoingMeta
                                  : c.textSecondary,
                              weight: FontWeight.w400,
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          MediaAlbumGrid(
            tiles: tiles,
            maxWidth: 360,
            radius: BriskRadius.md.topLeft.x,
            onTileTap: (tileIdx) {
              if (tileIdx >= 0 && tileIdx < items.length) {
                onOpenMedia(items[tileIdx]);
              }
            },
            metadataOverlay: hasCaption ? null : buildSolidMetaPill(),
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
                      style: BriskType.body(
                        isPersian:
                            BidiDetector.detect(sharedCaption) == TextDirection.rtl,
                        color: bodyTextColor,
                      ).copyWith(fontSize: fontSize),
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
    );

    return BubbleEntrance(
      enabled: animationsEnabled && animateEntrance,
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
        child: Container(
          width: double.infinity,
          color: isSelected ? c.surfaceSelected : Colors.transparent,
          padding: EdgeInsets.only(
            top: groupedWithPrev ? BriskSpacing.sp3 : BriskSpacing.sp8,
            bottom: groupedWithNext ? BriskSpacing.sp3 : BriskSpacing.sp4,
            left: BriskSpacing.sp16,
            right: BriskSpacing.sp16,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (selectionMode)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 12),
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSelected ? c.brandPrimary : c.surface2,
                      border: Border.all(
                        color: isSelected ? c.brandPrimary : c.borderStrong,
                        width: 1.5,
                      ),
                    ),
                    child: isSelected
                        ? Icon(
                            Icons.check_rounded,
                            size: 14,
                            color: c.brandOnPrimary,
                          )
                        : null,
                  ),
                ),
              Expanded(
                child: IgnorePointer(
                  ignoring: selectionMode,
                  child: Align(
                    alignment:
                        isOwn ? Alignment.centerRight : Alignment.centerLeft,
                    child: Row(
                      textDirection: TextDirection.ltr,
                      mainAxisSize: MainAxisSize.min,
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
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Wrap(
                                    spacing: 4,
                                    runSpacing: 4,
                                    children: [
                                      for (final entry in reactionTotals.entries)
                                        ReactionPop(
                                          enabled: animationsEnabled,
                                          trigger: entry.value.count,
                                          child: InkWell(
                                            borderRadius: BriskRadius.full,
                                            onTap: () => onReact?.call(entry.key),
                                            child: Container(
                                              height: 26,
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 8,
                                              ),
                                              decoration: BoxDecoration(
                                                color: entry.value.byMe
                                                    ? c.brandSubtle
                                                    : c.surface1,
                                                borderRadius: BriskRadius.full,
                                                border: Border.all(
                                                  color: entry.value.byMe
                                                      ? c.borderSelected
                                                      : c.borderSubtle,
                                                ),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  Text(
                                                    entry.key,
                                                    style: const TextStyle(
                                                      fontSize: 13,
                                                      height: 1.0,
                                                      fontFamilyFallback: <String>[
                                                        'Apple Color Emoji',
                                                        'Segoe UI Emoji',
                                                        'Noto Color Emoji',
                                                        'Apple Symbols',
                                                      ],
                                                    ),
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Text(
                                                    BriskDigits.localize(
                                                      '${entry.value.count}',
                                                      isPersian: strings.isRtl,
                                                    ),
                                                    style: BriskType.micro(
                                                      isPersian: strings.isRtl,
                                                      color: entry.value.byMe
                                                          ? c.brandText
                                                          : c.textSecondary,
                                                      weight: FontWeight.w600,
                                                      tabular: true,
                                                    ).copyWith(fontSize: 11.5),
                                                  ),
                                                ],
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
    if (!isLoading) return const SizedBox.shrink();
    final c = context.briskColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: c.surface2,
            borderRadius: BriskRadius.full,
            border: Border.all(color: c.borderSubtle),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: c.brandPrimary,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                isRtl
                    ? 'در حال بارگذاری پیام‌های قدیمی‌تر…'
                    : 'Loading older messages…',
                style: BriskType.micro(
                  isPersian: isRtl,
                  color: c.textSecondary,
                  tabular: false,
                ),
              ),
            ],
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

class _AdminModeSwitcher extends StatelessWidget {
  const _AdminModeSwitcher({
    required this.selectedIndex,
    required this.botUnreadCount,
    required this.isRtl,
    required this.onSelect,
    this.compact = false,
  });

  final int selectedIndex;
  final int botUnreadCount;
  final bool isRtl;
  final ValueChanged<int> onSelect;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    Widget segment({
      required int index,
      required IconData icon,
      required String label,
      int badge = 0,
    }) {
      final active = selectedIndex == index;
      return Tooltip(
        message: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => onSelect(index),
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 7 : 10,
              vertical: 5,
            ),
            decoration: BoxDecoration(
              color: active ? c.brandPrimary : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 13.5,
                  color: active ? c.brandOnPrimary : c.textSecondary,
                ),
                if (!compact) ...[
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: BriskType.caption(
                      isPersian: isRtl,
                      color: active ? c.brandOnPrimary : c.textSecondary,
                      weight: active ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ],
                if (badge > 0 && !active) ...[
                  const SizedBox(width: 4),
                  BriskBadge(count: badge, isPersian: isRtl),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          segment(
            index: 0,
            icon: LucideIcons.layoutDashboard,
            label: isRtl ? 'کنسول' : 'Console',
          ),
          segment(
            index: 1,
            icon: LucideIcons.messageSquare,
            label: isRtl ? 'گفتگو' : 'Chat',
          ),
          segment(
            index: 2,
            icon: LucideIcons.bot,
            label: isRtl ? 'ربات' : 'Bot',
            badge: botUnreadCount,
          ),
        ],
      ),
    );
  }
}

class _TimelineSkeleton extends StatelessWidget {
  const _TimelineSkeleton({super.key, this.animate = false});

  final bool animate;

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
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: BriskSpacing.timelineMaxWidth),
        child: SingleChildScrollView(
          reverse: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: BriskSkeletonBlock(
                  width: 82,
                  height: 22,
                  borderRadius: BriskRadius.full,
                ),
              ),
              for (final row in _rows.reversed)
                Padding(
                  padding: EdgeInsets.only(top: row.grouped ? 4 : 10),
                  child: Align(
                    alignment:
                        row.isOwn ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      width: row.width,
                      height: row.height,
                      decoration: BoxDecoration(
                        color: row.isOwn ? c.surfaceSelected : c.surface2,
                        borderRadius: row.isOwn
                            ? BriskRadius.outgoingBubble(
                                isFirstInGroup: !row.grouped,
                                isLastInGroup: true,
                              )
                            : BriskRadius.incomingBubble(
                                isFirstInGroup: !row.grouped,
                                isLastInGroup: true,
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

class _DesktopRestoreKeysBanner extends StatelessWidget {
  const _DesktopRestoreKeysBanner({
    required this.isRtl,
    this.onRestore,
  });

  final bool isRtl;
  final VoidCallback? onRestore;

  @override
  Widget build(BuildContext context) {
    return BriskStatusBanner(
      message: isRtl
          ? 'پیام‌های رمزنگاری‌شده قدیمی به کلید بازیابی یا خروجی کلید نیاز دارند'
          : 'Older encrypted messages need your recovery key or key export',
      variant: BriskStatusBannerVariant.warning,
      icon: Icons.key_rounded,
      actionLabel: onRestore != null
          ? (isRtl ? 'بازیابی کلیدها' : 'Restore keys')
          : null,
      onAction: onRestore,
      isPersian: isRtl,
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

  static String _formatDuration(int totalSeconds, {required bool isPersian}) {
    final m = totalSeconds ~/ 60;
    final s = totalSeconds % 60;
    return BriskDigits.localize(
      '$m:${s.toString().padLeft(2, '0')}',
      isPersian: isPersian,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final timeStr = BriskDateFormatter.formatMessageTime(
      DateTime.fromMillisecondsSinceEpoch(entry.timestampMs),
      isPersian: isRtl,
    );

    final Color accentColor;
    final Color accentBg;
    final IconData arrowIcon;
    final String kindText;

    if (entry.outcome == CallOutcome.missed) {
      accentColor = c.statusDangerText;
      accentBg = c.statusDangerSubtle;
      arrowIcon = Icons.call_missed_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری بی‌پاسخ' : 'Missed video call')
          : (isRtl ? 'تماس صوتی بی‌پاسخ' : 'Missed voice call');
    } else if (entry.outcome == CallOutcome.declined) {
      accentColor = c.statusDangerText;
      accentBg = c.statusDangerSubtle;
      arrowIcon = entry.direction == CallDirection.incoming
          ? Icons.call_missed_rounded
          : Icons.call_missed_outgoing_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری رد شده' : 'Declined video call')
          : (isRtl ? 'تماس صوتی رد شده' : 'Declined voice call');
    } else if (entry.outcome == CallOutcome.cancelled) {
      accentColor = c.brandText;
      accentBg = c.surfaceSelected;
      arrowIcon = Icons.call_made_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری لغو شده' : 'Cancelled video call')
          : (isRtl ? 'تماس صوتی لغو شده' : 'Cancelled voice call');
    } else if (entry.direction == CallDirection.incoming) {
      accentColor = c.statusOnline;
      accentBg = c.surface2;
      arrowIcon = Icons.call_received_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری ورودی' : 'Incoming video call')
          : (isRtl ? 'تماس صوتی ورودی' : 'Incoming voice call');
    } else {
      accentColor = c.brandText;
      accentBg = c.surfaceSelected;
      arrowIcon = Icons.call_made_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری خروجی' : 'Outgoing video call')
          : (isRtl ? 'تماس صوتی خروجی' : 'Outgoing voice call');
    }

    final label = (entry.outcome == CallOutcome.answered && entry.durationSeconds > 0)
        ? '$kindText · ${_formatDuration(entry.durationSeconds, isPersian: isRtl)}'
        : kindText;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 360),
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
          decoration: BoxDecoration(
            color: c.surface1,
            borderRadius: BriskRadius.md,
            border: Border.all(color: c.borderSubtle, width: 1.0),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: accentBg,
                  shape: BoxShape.circle,
                ),
                child: Icon(arrowIcon, size: 16, color: accentColor),
              ),
              const SizedBox(width: 10),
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
                              : c.textMuted,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BriskType.labelStrong(
                              isPersian: isRtl,
                              color: entry.outcome == CallOutcome.missed
                                  ? accentColor
                                  : c.textPrimary,
                              tabular: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 1),
                    Text(
                      timeStr,
                      style: BriskType.micro(
                        color: c.textMuted,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
              ),
              if (onCallBack != null) ...[
                const SizedBox(width: 8),
                BriskIconButton(
                  tooltip: entry.isVideo
                      ? (isRtl ? 'تماس تصویری مجدد' : 'Call back (video)')
                      : (isRtl ? 'تماس صوتی مجدد' : 'Call back (voice)'),
                  backgroundColor: c.surfaceSelected,
                  color: c.brandText,
                  icon: Icon(
                    entry.isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                    size: 16,
                  ),
                  onPressed: onCallBack,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// In-stream typing pill aligned with incoming bubbles at the bottom of the
/// desktop timeline. Respects OS Reduce Motion and `animationsEnabled`.
class _DesktopInStreamTypingPill extends StatelessWidget {
  const _DesktopInStreamTypingPill({
    super.key,
    required this.label,
    required this.isPersian,
    required this.animationsEnabled,
  });

  final String label;
  final bool isPersian;
  final bool animationsEnabled;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final dotsWidget = BriskAnimatedTypingDots(
      color: c.glacierAccent,
      animationsEnabled: animationsEnabled,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Semantics(
            liveRegion: true,
            label: label,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: c.bubbleIncoming,
                borderRadius: BriskRadius.incomingBubble(
                  isFirstInGroup: true,
                  isLastInGroup: true,
                ),
                border: Border.all(color: c.borderSubtle, width: 1.0),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  dotsWidget,
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection:
                          isPersian ? TextDirection.rtl : TextDirection.ltr,
                      style: BriskType.caption(
                        isPersian: isPersian,
                        color: c.textSecondary,
                        weight: FontWeight.w500,
                      ),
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

/// Floating `@` unread mention FAB placed above the desktop scroll-to-bottom button.
class _DesktopUnreadMentionFab extends StatelessWidget {
  const _DesktopUnreadMentionFab({
    super.key,
    required this.count,
    required this.isPersian,
    required this.onTap,
  });

  final int count;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final countText = BriskDigits.localize(
      count > 99 ? '99+' : '$count',
      isPersian: isPersian,
    );
    final label = isPersian
        ? 'اشاره‌های خوانده‌نشده ($countText)'
        : 'Unread mentions ($countText)';

    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: [
            Material(
              color: c.elevated,
              shape: CircleBorder(
                side: BorderSide(color: c.borderSubtle, width: 1.0),
              ),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: BriskElevation.floating(brightness),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    LucideIcons.atSign,
                    size: 18,
                    color: c.brandPrimary,
                  ),
                ),
              ),
            ),
            Positioned(
              top: -8,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5.5,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: c.brandPrimary,
                    borderRadius: BriskRadius.full,
                  ),
                  child: Text(
                    countText,
                    style: BriskType.micro(
                      isPersian: isPersian,
                      color: c.brandOnPrimary,
                      weight: FontWeight.w700,
                      tabular: true,
                    ).copyWith(fontSize: 10, height: 1.1),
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

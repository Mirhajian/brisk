import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/admin_response_parser.dart';
import '../../core/emoji/brisk_emoji.dart';
import '../../core/localization.dart';
import '../../core/markdown_blocks.dart';
import '../../core/text_direction.dart';
import '../../core/wallpapers.dart';
import '../../services/call_controller.dart';
import '../../services/call_history_store.dart';
import '../../services/matrix_service.dart';
import '../../services/models.dart';
import '../../services/presence_store.dart';
import '../../state/app_controller.dart';
import '../admin_console_view.dart';
import '../design/design_system.dart';
import '../widgets/brisk_confirm_dialog.dart';
import '../widgets/brisk_icons.dart';
import '../widgets/brisk_toast.dart';
import '../widgets/expression_panel.dart';
import '../widgets/forward_message_dialog.dart';
import '../widgets/media_lightbox.dart';
import '../widgets/motion.dart';
import '../widgets/saved_messages_panel.dart';
import 'mobile_motion.dart';

class MobileTimelineView extends StatefulWidget {
  const MobileTimelineView({
    super.key,
    required this.controller,
    this.callController,
    required this.onBack,
    required this.onOpenProfile,
    this.onOpenUserProfile,
    this.onOpenPrivacySettings,
  });

  final AppController controller;
  final CallController? callController;
  final VoidCallback onBack;
  final VoidCallback onOpenProfile;
  final ValueChanged<String>? onOpenUserProfile;
  final VoidCallback? onOpenPrivacySettings;

  @override
  State<MobileTimelineView> createState() => _MobileTimelineViewState();
}

class _MobileTimelineViewState extends State<MobileTimelineView> {
  static const double _headerContentHeight = 56.0;
  static const double _adminToggleBarHeight = 52.0;
  static const double _stickyPillHeight = 26.0;
  static const String _unavailableKeyMarker =
      'Encrypted message (key unavailable on this device)';
  static const Duration _stickyHideDelay = Duration(milliseconds: 1100);
  static const List<String> _quickReactionEmojis = [
    '❤️',
    '👍',
    '🔥',
    '🤣',
    '😮',
    '😢',
    '👎',
  ];

  static final DateFormat _timeFmt = DateFormat('HH:mm');

  static final RegExp _stickerFilenameRegex = RegExp(
    r'^\d{3}_[A-Za-z0-9_-]{6,}(\.(webp|gif|png))?$',
    caseSensitive: false,
  );
  static final RegExp _rawMediaFilenameRegex = RegExp(
    r'^(clipboard_\d+|IMG_\d+|DSC_\d+|image|photo|video|screenshot.*)\.(png|jpg|jpeg|webp|gif|mp4|mov)$',
    caseSensitive: false,
  );

  final ScrollController _scrollController = ScrollController();
  final TextEditingController _composerController = BriskEmojiTextEditingController();
  final FocusNode _composerFocus = FocusNode();
  final GlobalKey _viewportKey = GlobalKey();

  final Map<String, GlobalKey> _dateSepKeys = {};
  final Map<String, GlobalKey> _itemKeys = {};
  final Map<String, bool> _adminBotThreadByRoom = {};
  List<_MobileTimelineEntry> _latestEntries = const [];

  // Memoized timeline caches to avoid re-merging/re-sorting/re-filtering on
  // scrolling, typing indicators, or presence ticks.
  String? _mergedRoomId;
  bool _mergedIsBotThread = false;
  List<ChatMessage>? _mergedMsgsRef;
  List<CallHistoryEntry>? _mergedCallsRef;
  int _mergedMsgsLen = -1;
  String? _mergedFirstMsgId;
  String? _mergedLastMsgId;
  int _mergedCallsLen = -1;
  String? _mergedFirstCallId;
  String? _mergedLastCallId;
  List<_MobileTimelineEntry> _cachedMergedEntries = const [];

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

  String? _activeRoomId;
  String? _lastEditingEventId;
  String? _lastReportedRoomId;
  bool? _lastReportedScrolledUp;
  String _composerText = '';
  bool _inviteBusy = false;
  bool _showScrollToBottom = false;
  bool _showExpressionPanel = false;
  static const String _prefsKbHeightKey = 'brisk_mobile_kb_height_v1';
  double? _savedKeyboardHeight;
  double? _customPanelHeight;
  double? _pendingKeyboardSwitchHeight;
  Timer? _kbSwitchTimer;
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

  Timer? _stickyHideTimer;
  bool _isActivelyDragging = false;
  double? _lastScrollOffset;
  double? _lastStickyMeasuredOffset;
  int _lastTopVisibleIdx = 0;
  String? _stickyDateLabel;
  bool _stickyDateVisible = false;
  double _stickyPushOffset = 0.0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _composerController.addListener(_onComposerTextChanged);
    _composerFocus.addListener(_onComposerFocusChanged);
    widget.controller.addListener(_onControllerChanged);
    _syncRoomAndDraft(initial: true);
    unawaited(_loadSavedKeyboardHeight());
  }

  Future<void> _loadSavedKeyboardHeight() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final h = prefs.getDouble(_prefsKbHeightKey);
      if (h != null && h >= 180 && mounted) {
        setState(() => _savedKeyboardHeight = h);
      }
    } catch (_) {}
  }

  void _rememberKeyboardHeight(double h) {
    if (h < 180) return;
    if (_savedKeyboardHeight != null && (h - _savedKeyboardHeight!).abs() < 4) {
      return;
    }
    _savedKeyboardHeight = h;
    SharedPreferences.getInstance()
        .then((p) => p.setDouble(_prefsKbHeightKey, h))
        .catchError((_) => false);
  }

  double _defaultPanelHeight(double screenHeight, bool isLandscape) {
    if (isLandscape) {
      return (screenHeight * 0.56).clamp(180.0, 260.0);
    }
    final base = _savedKeyboardHeight ?? math.max(320.0, screenHeight * 0.40);
    return base.clamp(220.0, screenHeight * 0.62);
  }

  double _clampPanelHeight(
    double raw,
    double screenHeight,
    double topInset,
    bool isLandscape,
  ) {
    final reservedTop = topInset + _headerContentHeight + 84.0 + 56.0;
    final maxH = math.max(150.0, screenHeight - reservedTop);
    final minH = math.min(isLandscape ? 140.0 : 200.0, maxH);
    return raw.clamp(minH, maxH);
  }

  @override
  void didUpdateWidget(covariant MobileTimelineView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _syncRoomAndDraft(initial: true);
    }
  }

  @override
  void dispose() {
    _stickyHideTimer?.cancel();
    _highlightTimer?.cancel();
    _freshClearTimer?.cancel();
    _kbSwitchTimer?.cancel();
    if (_lastReportedRoomId != null &&
        _lastReportedScrolledUp == true &&
        !widget.controller.isTimelineVisible) {
      widget.controller.setTimelineScrolledUp(_lastReportedRoomId!, false);
    }
    widget.controller.removeListener(_onControllerChanged);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _composerFocus.removeListener(_onComposerFocusChanged);
    _composerController.removeListener(_onComposerTextChanged);
    _composerController.dispose();
    _composerFocus.dispose();
    super.dispose();
  }

  void _onComposerFocusChanged() {
    if (_composerFocus.hasFocus && _showExpressionPanel && mounted) {
      final h = _customPanelHeight ?? _savedKeyboardHeight;
      _kbSwitchTimer?.cancel();
      if (h != null && h > 0) {
        _pendingKeyboardSwitchHeight = h;
        _kbSwitchTimer = Timer(const Duration(milliseconds: 350), () {
          if (!mounted) return;
          if (_pendingKeyboardSwitchHeight != null) {
            setState(() => _pendingKeyboardSwitchHeight = null);
          }
        });
      }
      setState(() {
        _showExpressionPanel = false;
        _customPanelHeight = null;
      });
    }
  }

  void _insertEmojiIntoComposer(String emoji) {
    final value = _composerController.value;
    final sel = value.selection;
    final text = value.text;
    final start = (sel.isValid && sel.start >= 0 && sel.start <= text.length)
        ? sel.start
        : text.length;
    final end = (sel.isValid && sel.end >= start && sel.end <= text.length)
        ? sel.end
        : start;
    final nextText = text.replaceRange(start, end, emoji);
    _composerController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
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

  void _jumpToEventId(String eventId) {
    if (!mounted || eventId.isEmpty) return;
    final c = widget.controller;
    if (c.showingSavedMessages && c.activeSavedTagFilter != null) {
      c.clearSavedTagFilter();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollAndHighlightEvent(eventId);
      });
      return;
    }
    _scrollAndHighlightEvent(eventId);
  }

  void _scrollAndHighlightEvent(String eventId) {
    final key = _itemKeys[eventId];
    final ctx = key?.currentContext;
    if (ctx != null) {
      final disableAnim = !BriskMotion.isEnabled(
        context,
        settingEnabled: widget.controller.animationsEnabled,
      );
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.45,
        duration: disableAnim
            ? Duration.zero
            : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
    _highlightTimer?.cancel();
    setState(() {
      _highlightedEventId = eventId;
      _highlightPulseNonce++;
    });
    _highlightTimer = Timer(BriskDurations.jump, () {
      if (!mounted) return;
      setState(() {
        if (_highlightedEventId == eventId) _highlightedEventId = null;
      });
    });
  }

  void _syncEntranceEntries(
    String roomId,
    List<_MobileTimelineEntry> entries, {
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
        _knownEntryKeys.add(entry.id);
        final ts = entry.timestamp.millisecondsSinceEpoch;
        if (ts > _maxKnownTimestampMs) _maxKnownTimestampMs = ts;
      }
      _entranceSeeded = true;
      return;
    }
    var addedFresh = false;
    for (final entry in entries) {
      if (_knownEntryKeys.add(entry.id)) {
        final ts = entry.timestamp.millisecondsSinceEpoch;
        if (ts >= _maxKnownTimestampMs) {
          _maxKnownTimestampMs = ts;
          _freshEntryKeys.add(entry.id);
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

  void _onControllerChanged() {
    final c = widget.controller;
    final currentRoomId = c.selectedRoomId;
    if (currentRoomId != _activeRoomId) {
      _syncRoomAndDraft(initial: false);
    } else {
      if (currentRoomId != null &&
          _lastReportedScrolledUp == true &&
          !c.isTimelineScrolledUp(currentRoomId)) {
        _lastReportedScrolledUp = false;
      }
      final editing = c.editingMessage;
      final editingId = editing?.id;
      if (editingId != _lastEditingEventId) {
        _lastEditingEventId = editingId;
        if (editing != null) {
          _setComposerText(editing.body);
          _composerFocus.requestFocus();
        } else if (currentRoomId != null) {
          _setComposerText(c.draftFor(currentRoomId));
        }
      }
    }
    if (mounted) {
      setState(() {});
    }
  }

  void _syncRoomAndDraft({required bool initial}) {
    final c = widget.controller;
    final nextRoomId = c.selectedRoomId;
    if (!initial &&
        _lastReportedRoomId != null &&
        _lastReportedRoomId != nextRoomId) {
      c.setTimelineScrolledUp(_lastReportedRoomId!, false);
      _lastReportedScrolledUp = false;
    }
    _activeRoomId = nextRoomId;
    _lastReportedRoomId = nextRoomId;
    _lastEditingEventId = c.editingMessage?.id;
    _dateSepKeys.clear();
    _itemKeys.clear();
    _entranceRoomId = nextRoomId;
    _entranceSeeded = false;
    _maxKnownTimestampMs = 0;
    _knownEntryKeys.clear();
    _freshEntryKeys.clear();
    _freshClearTimer?.cancel();
    _stickyDateLabel = null;
    _stickyDateVisible = false;
    _stickyPushOffset = 0.0;
    _showScrollToBottom = false;
    _lastScrollOffset = null;
    _lastStickyMeasuredOffset = null;
    _lastTopVisibleIdx = 0;
    _mergedRoomId = null;
    _mergedMsgsRef = null;
    _mergedCallsRef = null;
    _cachedMergedEntries = const [];
    _derivedSourceMsgsRef = null;
    _gallerySourceMsgsRef = null;
    _cachedGalleryMessages = const [];
    _cachedMembersRef = null;
    _cachedMemberAvatars = const {};
    _inviteBusy = false;
    _showExpressionPanel = false;
    _customPanelHeight = null;
    _pendingKeyboardSwitchHeight = null;

    if (nextRoomId != null) {
      c.setTimelineScrolledUp(nextRoomId, false);
      _lastReportedScrolledUp = false;
      final savedThread = _adminBotThreadByRoom[nextRoomId];
      if (savedThread != null && c.adminBotThread != savedThread) {
        c.setAdminBotThread(savedThread);
      } else {
        _adminBotThreadByRoom.putIfAbsent(nextRoomId, () => c.adminBotThread);
      }
      c.markSelectedRoomReadIfVisible();
    }

    final nextText = c.editingMessage?.body ??
        (nextRoomId != null ? c.draftFor(nextRoomId) : '');
    _setComposerText(nextText);

    if (!initial && _scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  void _setComposerText(String value) {
    if (_composerController.text == value) return;
    _composerController.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    _composerText = value;
  }

  void _onComposerTextChanged() {
    final text = _composerController.text;
    if (text != _composerText) {
      _composerText = text;
      final c = widget.controller;
      final roomId = c.selectedRoomId;
      if (roomId != null && c.editingMessage == null) {
        c.updateDraft(roomId, text);
      }
    }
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
        setState(() {
          _stickyDateVisible = false;
          _stickyPushOffset = 0.0;
        });
      }
    });
  }

  static bool _isStickerMessage(ChatMessage msg) {
    if (msg.mediaSourceJson == null) return false;
    if (msg.mediaKind == 'sticker') return true;
    if (msg.mediaKind != 'image') return false;

    final filename = (msg.mediaFilename ?? '').trim();
    final body = msg.body.trim();
    if (filename.isNotEmpty && _stickerFilenameRegex.hasMatch(filename)) {
      return true;
    }
    if (body.isNotEmpty && _stickerFilenameRegex.hasMatch(body)) {
      return true;
    }
    final filenameLower = filename.toLowerCase();
    final bodyLower = body.toLowerCase();
    final hasWebpFilename = filenameLower.endsWith('.webp');
    final hasWebpBody = bodyLower.endsWith('.webp');
    final noExtraCaption = body.isEmpty || body == filename || hasWebpBody;
    return (hasWebpFilename || hasWebpBody) && noExtraCaption;
  }

  static bool _shouldSuppressCaption(ChatMessage msg) {
    final kind = msg.mediaKind;
    if (kind != 'image' && kind != 'video' && kind != 'sticker') {
      return false;
    }
    final trimmedBody = msg.body.trim();
    if (trimmedBody.isEmpty) return true;
    if (msg.mediaFilename != null &&
        trimmedBody.toLowerCase() == msg.mediaFilename!.trim().toLowerCase()) {
      return true;
    }
    return _rawMediaFilenameRegex.hasMatch(trimmedBody);
  }

  static String _formatDateHeader(DateTime dt, bool isRtl) =>
      BriskDateFormatter.formatDateSeparator(dt.toLocal(), isPersian: isRtl);

  static bool _isSameDay(DateTime a, DateTime b) {
    final la = a.toLocal();
    final lb = b.toLocal();
    return la.year == lb.year && la.month == lb.month && la.day == lb.day;
  }

  static bool _shouldGroup(ChatMessage a, ChatMessage b) {
    if (a.senderId != b.senderId) return false;
    if (!_isSameDay(a.timestamp, b.timestamp)) return false;
    return (b.timestampMs - a.timestampMs).abs() <= 5 * 60 * 1000;
  }

  String _dayKey(DateTime dt) {
    final l = dt.toLocal();
    return '${l.year}-${l.month}-${l.day}';
  }

  void _updateStickyDate({required bool fromScrollActivity}) {
    final entries = _latestEntries;
    if (entries.isEmpty) {
      if (_stickyDateVisible || _stickyDateLabel != null) {
        setState(() {
          _stickyDateVisible = false;
          _stickyDateLabel = null;
          _stickyPushOffset = 0.0;
        });
      }
      return;
    }

    final viewportObj = _viewportKey.currentContext?.findRenderObject();
    if (viewportObj is! RenderBox ||
        !viewportObj.hasSize ||
        !viewportObj.attached) {
      return;
    }
    final bandTop = viewportObj.localToGlobal(Offset.zero).dy;
    final bandBottom = bandTop + _stickyPillHeight + 10.0;

    int? topVisibleIdx;
    double? topSepTopRelative;

    final startHint = (_lastTopVisibleIdx - 24).clamp(0, entries.length - 1);
    for (var i = startHint; i < entries.length; i++) {
      final entry = entries[i];
      final rowObj = _itemKeys[entry.id]?.currentContext?.findRenderObject();
      if (rowObj is! RenderBox || !rowObj.hasSize || !rowObj.attached) continue;
      final rowTop = rowObj.localToGlobal(Offset.zero).dy;
      final rowBottom = rowTop + rowObj.size.height;
      if (rowBottom > bandTop + 4.0) {
        topVisibleIdx = i;
        final isFirstOfDay =
            i == 0 || !_isSameDay(entries[i - 1].timestamp, entry.timestamp);
        if (isFirstOfDay) {
          final sepObj = _dateSepKeys[_dayKey(entry.timestamp)]
              ?.currentContext
              ?.findRenderObject();
          if (sepObj is RenderBox && sepObj.hasSize && sepObj.attached) {
            topSepTopRelative = sepObj.localToGlobal(Offset.zero).dy - bandTop;
          }
        }
        break;
      }
    }

    if (topVisibleIdx == null && startHint > 0) {
      for (var i = 0; i < startHint; i++) {
        final entry = entries[i];
        final rowObj = _itemKeys[entry.id]?.currentContext?.findRenderObject();
        if (rowObj is! RenderBox || !rowObj.hasSize || !rowObj.attached) {
          continue;
        }
        final rowTop = rowObj.localToGlobal(Offset.zero).dy;
        final rowBottom = rowTop + rowObj.size.height;
        if (rowBottom > bandTop + 4.0) {
          topVisibleIdx = i;
          final isFirstOfDay =
              i == 0 || !_isSameDay(entries[i - 1].timestamp, entry.timestamp);
          if (isFirstOfDay) {
            final sepObj = _dateSepKeys[_dayKey(entry.timestamp)]
                ?.currentContext
                ?.findRenderObject();
            if (sepObj is RenderBox && sepObj.hasSize && sepObj.attached) {
              topSepTopRelative =
                  sepObj.localToGlobal(Offset.zero).dy - bandTop;
            }
          }
          break;
        }
      }
    }

    if (topVisibleIdx == null) return;
    _lastTopVisibleIdx = topVisibleIdx;

    final topEntry = entries[topVisibleIdx];
    final nextLabel =
        _formatDateHeader(topEntry.timestamp, widget.controller.strings.isRtl);

    final inlineSepAtTop = topSepTopRelative != null &&
        topSepTopRelative >= -4.0 &&
        topSepTopRelative < 46.0;

    double nextPushOffset = 0.0;
    if (!inlineSepAtTop) {
      for (var i = topVisibleIdx + 1; i < entries.length; i++) {
        if (!_isSameDay(entries[i - 1].timestamp, entries[i].timestamp)) {
          final sepObj = _dateSepKeys[_dayKey(entries[i].timestamp)]
              ?.currentContext
              ?.findRenderObject();
          if (sepObj is RenderBox && sepObj.hasSize && sepObj.attached) {
            final sepTop = sepObj.localToGlobal(Offset.zero).dy;
            final sepBottom = sepTop + sepObj.size.height;
            if (sepTop <= bandBottom && sepBottom > bandTop) {
              nextPushOffset = (sepTop - bandBottom).clamp(-42.0, 0.0);
            }
            break;
          }
        }
      }
    }

    var nextVisible = _stickyDateVisible;
    if (inlineSepAtTop) {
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
    final shouldShowFab = hasClients && offset > 140.0;
    final isScrolledUp = hasClients && offset > 80.0;

    final c = widget.controller;
    final room = c.selectedRoom;
    _reportScrolledUp(room?.id, isScrolledUp);

    if (hasClients && room != null) {
      final pos = _scrollController.position;
      if (!room.isInvite &&
          !(room.isAdminRoom && c.adminConsoleMode) &&
          !c.isLoadingOlderMessages &&
          pos.maxScrollExtent > 0 &&
          pos.pixels >= pos.maxScrollExtent - 300) {
        c.loadOlderMessages(room.id);
      }
    }

    if (shouldShowFab != _showScrollToBottom) {
      setState(() => _showScrollToBottom = shouldShowFab);
    }

    final offsetChanged =
        _lastScrollOffset == null || (offset - _lastScrollOffset!).abs() > 1.0;
    if (offsetChanged) {
      _lastScrollOffset = offset;
      if (hasClients &&
          room != null &&
          mounted &&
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
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final animate = widget.controller.animationsEnabled && !reducedMotion;
    if (animate) {
      _scrollController.animateTo(
        0.0,
        duration: MobileDurations.normal,
        curve: MobileCurves.springOut,
      );
    } else {
      _scrollController.jumpTo(0.0);
    }
  }

  Color _avatarColorFor(String id) {
    const colors = [
      Color(0xFF1D4ED8),
      Color(0xFF0369A1),
      Color(0xFF15803D),
      Color(0xFFB45309),
      Color(0xFF6D28D9),
      Color(0xFF0F766E),
      Color(0xFFBE185D),
      Color(0xFF4338CA),
    ];
    final hash =
        id.codeUnits.fold<int>(0, (acc, c) => (acc * 37 + c) & 0x7fffffff);
    return colors[hash % colors.length];
  }

  String _guessMime(String filename) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.heic')) return 'image/heic';
    if (lower.endsWith('.heif')) return 'image/heif';
    if (lower.endsWith('.mp4') || lower.endsWith('.m4v')) return 'video/mp4';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.mkv')) return 'video/x-matroska';
    if (lower.endsWith('.mp3')) return 'audio/mpeg';
    if (lower.endsWith('.ogg') || lower.endsWith('.opus')) return 'audio/ogg';
    if (lower.endsWith('.m4a')) return 'audio/mp4';
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.txt')) return 'text/plain';
    if (lower.endsWith('.zip')) return 'application/zip';
    return 'application/octet-stream';
  }

  Future<void> _sendCurrentText() async {
    final raw = _composerController.text;
    if (raw.trim().isEmpty) return;
    final c = widget.controller;
    final room = c.selectedRoom;
    final isBotThread = room != null &&
        room.isAdminRoom &&
        (_adminBotThreadByRoom[room.id] ?? c.adminBotThread);
    final explicitBot =
        raw.trim().startsWith('@conduit:') || raw.trim().startsWith('!admin');
    final sendAsBot = room?.isAdminRoom == true && (isBotThread || explicitBot);
    _setComposerText('');
    await c.sendMessage(
      raw,
      forcePlainText: room?.isAdminRoom == true && !sendAsBot,
    );
    if (mounted) _scrollToBottom();
  }

  Future<void> _retryFailedMessage(ChatMessage msg) async {
    final c = widget.controller;
    for (final item in c.currentPending) {
      if (item.localId == msg.id) {
        await c.retryPending(item);
        return;
      }
    }
    if (msg.body.trim().isNotEmpty) {
      await c.sendMessage(msg.body);
    }
  }

  Future<void> _pickAttachment({required bool mediaOnly}) async {
    XFile? file;
    if (mediaOnly) {
      const mediaGroup = XTypeGroup(
        label: 'Photos & Videos',
        extensions: [
          'png',
          'jpg',
          'jpeg',
          'webp',
          'gif',
          'heic',
          'heif',
          'bmp',
          'mp4',
          'mov',
          'm4v',
          'mkv',
          'webm',
        ],
      );
      file = await openFile(acceptedTypeGroups: const [mediaGroup]);
    } else {
      file = await openFile();
    }
    if (file == null || !mounted) return;
    final mime = (file.mimeType != null && file.mimeType!.isNotEmpty)
        ? file.mimeType!
        : _guessMime(file.name);
    await widget.controller.sendFile(
      filePath: file.path,
      filename: file.name,
      mimeType: mime,
    );
    if (mounted) _scrollToBottom();
  }

  Future<void> _openAttachmentSheet() async {
    final colors = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final s = widget.controller.strings;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: colors.scrim,
      builder: (ctx) => Directionality(
        textDirection: s.direction,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            BriskSpacing.sp12,
            0,
            BriskSpacing.sp12,
            math.max(BriskSpacing.sp12, bottomInset + 6),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.elevated,
              borderRadius: BriskRadius.lg,
              boxShadow: BriskElevation.floating(brightness),
            ),
            child: ClipRRect(
              borderRadius: BriskRadius.lg,
              child: Material(
                color: Colors.transparent,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: BriskSpacing.sp8),
                    Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.borderStrong,
                        borderRadius: BriskRadius.full,
                      ),
                    ),
                    const SizedBox(height: BriskSpacing.sp8),
                    _AttachmentSheetRow(
                      icon: Icons.photo_library_rounded,
                      iconColor: colors.brandPrimary,
                      iconBg: colors.brandSubtle,
                      title: s.isRtl ? 'عکس یا ویدیو' : 'Photo / Video',
                      subtitle: s.isRtl
                          ? 'انتخاب تصویر یا ویدیو از دستگاه'
                          : 'Share images or videos',
                      isPersian: s.isRtl,
                      onTap: () {
                        Navigator.of(ctx).pop();
                        unawaited(_pickAttachment(mediaOnly: true));
                      },
                    ),
                    Divider(
                      height: 1,
                      thickness: 1,
                      indent: 64,
                      endIndent: 16,
                      color: colors.borderSubtle,
                    ),
                    _AttachmentSheetRow(
                      icon: Icons.insert_drive_file_rounded,
                      iconColor: colors.glacierAccent,
                      iconBg: colors.glacierSubtle,
                      title: s.isRtl ? 'فایل' : 'File',
                      subtitle: s.isRtl
                          ? 'ارسال سند یا هر نوع فایل'
                          : 'Send documents or any file',
                      isPersian: s.isRtl,
                      onTap: () {
                        Navigator.of(ctx).pop();
                        unawaited(_pickAttachment(mediaOnly: false));
                      },
                    ),
                    const SizedBox(height: BriskSpacing.sp8),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDeleteMessage(ChatMessage msg) async {
    final s = widget.controller.strings;
    final confirmed = await showBriskDeleteConfirmDialog(
      context,
      title: s.isRtl ? 'حذف پیام' : 'Delete message',
      message: s.isRtl
          ? 'آیا از حذف این پیام مطمئن هستید؟ این عملیات قابل بازگشت نیست.'
          : 'Are you sure you want to delete this message? This cannot be undone.',
      confirmLabel: s.delete,
      cancelLabel: s.cancel,
      destructive: true,
      isRtl: s.isRtl,
    );
    if (!confirmed || !mounted) return;
    MobileHaptics.impact();
    await widget.controller.deleteMessage(msg);
  }

  Future<void> _confirmDeclineInvite(RoomSummary room) async {
    final s = widget.controller.strings;
    final confirmed = await showBriskDeleteConfirmDialog(
      context,
      title: s.isRtl ? 'رد کردن دعوت' : 'Decline invitation',
      message: s.isRtl
          ? 'دعوت به «${room.displayName}» رد شود؟'
          : 'Decline the invitation to "${room.displayName}"?',
      confirmLabel: s.declineInvite,
      cancelLabel: s.cancel,
      destructive: true,
      isRtl: s.isRtl,
    );
    if (!confirmed || !mounted) return;
    setState(() => _inviteBusy = true);
    try {
      await widget.controller.declineInvite(room.id);
      if (mounted) widget.onBack();
    } finally {
      if (mounted) setState(() => _inviteBusy = false);
    }
  }

  Future<void> _acceptInvite(RoomSummary room) async {
    MobileHaptics.tap();
    setState(() => _inviteBusy = true);
    try {
      await widget.controller.acceptInvite(room.id);
    } finally {
      if (mounted) setState(() => _inviteBusy = false);
    }
  }

  Future<void> _openForwardDialog(ChatMessage msg) async {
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
    if (!mounted) return;
    BriskToast.show(
      context,
      message: c.strings.isRtl ? 'پیام فوروارد شد' : 'Message forwarded',
      kind: BriskToastKind.success,
      top: true,
    );
  }

  Future<void> _saveMessageToSaved(RoomSummary room, ChatMessage msg) async {
    final c = widget.controller;
    await c.saveMessageToSavedMessages(room: room, message: msg);
    if (!mounted) return;
    BriskToast.show(
      context,
      message: c.strings.isRtl
          ? 'در پیام‌های ذخیره‌شده قرار گرفت'
          : 'Saved to Saved Messages',
      kind: BriskToastKind.success,
      top: true,
    );
  }

  void _openGalleryForMessage(
    ChatMessage msg,
    List<ChatMessage> galleryMessages,
  ) {
    if (galleryMessages.isEmpty) return;
    final c = widget.controller;
    final items = galleryMessages.map((m) {
      final src = m.mediaSourceJson!;
      Future<Uint8List?> loader() async {
        if (src.startsWith('file://')) {
          final f = File(Uri.parse(src).toFilePath());
          return f.existsSync() ? f.readAsBytes() : null;
        }
        return c.getMediaBytes(src);
      }

      final caption = _shouldSuppressCaption(m) ? null : m.body.trim();
      return MediaLightboxItem(
        loader: loader,
        title: m.senderName,
        subtitle: _timeFmt.format(m.timestamp),
        caption: (caption != null && caption.isNotEmpty) ? caption : null,
        filename: m.mediaFilename,
      );
    }).toList(growable: false);

    final idx = galleryMessages.indexWhere((m) => m.id == msg.id);
    showMediaGalleryLightbox(
      context: context,
      items: items,
      initialIndex: idx < 0 ? 0 : idx,
    );
  }

  void _openMessageContextMenu(
    RoomSummary room,
    ChatMessage msg, {
    required bool showSender,
    required bool groupedWithPrev,
    required bool groupedWithNext,
    required ChatMessage? replied,
    required String? avatarUrl,
  }) {
    final c = widget.controller;
    final s = c.strings;
    final colors = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final isLocalUnsent = msg.id.startsWith('local-');

    final actions = <_ContextMenuAction>[
      if (msg.isOwn && msg.deliveryStatus == DeliveryStatus.failed)
        _ContextMenuAction(
          label: s.retry,
          icon: Icons.refresh_rounded,
          onTap: () => unawaited(_retryFailedMessage(msg)),
        ),
      if (!isLocalUnsent)
        _ContextMenuAction(
          label: s.reply,
          icon: Icons.reply_rounded,
          onTap: () {
            c.startReply(msg);
            _composerFocus.requestFocus();
          },
        ),
      _ContextMenuAction(
        label: s.copy,
        icon: Icons.copy_rounded,
        onTap: () {
          final copyText =
              msg.body.trim().isNotEmpty ? msg.body : (msg.mediaFilename ?? '');
          if (copyText.isNotEmpty) {
            Clipboard.setData(ClipboardData(text: copyText));
            BriskToast.show(
              context,
              message: s.copied,
              kind: BriskToastKind.info,
              top: true,
            );
          }
        },
      ),
      if (!isLocalUnsent && c.isSavedMessagesRoom(room.id))
        _ContextMenuAction(
          label: s.isRtl ? 'برچسب‌ها' : 'Tags',
          icon: LucideIcons.hash,
          onTap: () => unawaited(_openTagsEditor(msg)),
        ),
      if (!c.isSavedMessagesRoom(room.id))
        _ContextMenuAction(
          label: s.isRtl ? 'ذخیره در پیام‌های ذخیره‌شده' : 'Save to Saved Messages',
          icon: Icons.bookmark_add_outlined,
          onTap: () => _saveMessageToSaved(room, msg),
        ),
      _ContextMenuAction(
        label: s.forward,
        icon: Icons.shortcut_rounded,
        onTap: () => unawaited(_openForwardDialog(msg)),
      ),
      if (!isLocalUnsent)
        _ContextMenuAction(
          label: room.pinnedEventIds.contains(msg.id) ? s.unpin : s.pin,
          icon: room.pinnedEventIds.contains(msg.id)
              ? Icons.push_pin_rounded
              : Icons.push_pin_outlined,
          onTap: () => unawaited(c.togglePin(room, msg)),
        ),
      if (!isLocalUnsent && msg.isOwn && msg.mediaKind == null)
        _ContextMenuAction(
          label: s.edit,
          icon: Icons.edit_outlined,
          onTap: () {
            c.startEdit(msg);
            _setComposerText(msg.body);
            _composerFocus.requestFocus();
          },
        ),
      if (msg.isOwn)
        _ContextMenuAction(
          label: s.delete,
          icon: Icons.delete_outline_rounded,
          destructive: true,
          onTap: () => unawaited(_confirmDeleteMessage(msg)),
        ),
    ];

    final preview = _MobileMessageBubble(
      message: msg,
      showSender: showSender,
      showAvatar: !room.isDirect,
      senderAvatarUrl: avatarUrl,
      senderAvatarBytes: c.cachedAvatarBytes(avatarUrl),
      senderAvatarLoader: avatarUrl != null && avatarUrl.isNotEmpty
          ? () => c.getAvatarBytes(avatarUrl)
          : null,
      groupedWithPrev: groupedWithPrev,
      groupedWithNext: groupedWithNext,
      strings: s,
      fontSize: c.messageFontSize,
      animationsEnabled: false,
      isPinned: room.pinnedEventIds.contains(msg.id),
      repliedMessage: replied,
      mediaLoader: c.getMediaBytes,
      avatarColorFor: _avatarColorFor,
      formattedTime: _timeFmt.format(msg.timestamp),
      isSticker: _isStickerMessage(msg),
      suppressCaption: _shouldSuppressCaption(msg),
    );

    MobileHaptics.menuOpen();
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final animate = c.animationsEnabled && !reducedMotion;

    unawaited(
      showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: s.close,
        barrierColor: colors.scrim,
        transitionDuration:
            animate ? const Duration(milliseconds: 180) : Duration.zero,
        transitionBuilder: (_, anim, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
          child: child,
        ),
        pageBuilder: (ctx, _, _) {
          return Directionality(
            textDirection: s.direction,
            child: Material(
              color: Colors.transparent,
              child: SafeArea(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(ctx).pop(),
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: BriskSpacing.sp16,
                        vertical: BriskSpacing.sp24,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!isLocalUnsent) ...[
                            Align(
                              alignment: msg.isOwn
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: colors.elevated,
                                  borderRadius: BriskRadius.full,
                                  boxShadow: BriskElevation.floating(brightness),
                                ),
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: BriskSpacing.sp8,
                                    vertical: BriskSpacing.sp4,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      for (final emoji in _quickReactionEmojis)
                                        Semantics(
                                          button: true,
                                          label: emoji,
                                          child: InkWell(
                                            borderRadius: BriskRadius.full,
                                            onTap: () {
                                              MobileHaptics.selection();
                                              Navigator.of(ctx).pop();
                                              unawaited(
                                                c.reactToMessage(msg, emoji),
                                              );
                                            },
                                            child: SizedBox(
                                              width: BriskSpacing.minTouchTarget,
                                              height:
                                                  BriskSpacing.minTouchTarget,
                                              child: Center(
                                                child: BriskEmojiGlyph(
                                                  emoji: emoji,
                                                  size: 24,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: BriskSpacing.sp12),
                          ],
                          AbsorbPointer(child: preview),
                          const SizedBox(height: BriskSpacing.sp12),
                          Align(
                            alignment: msg.isOwn
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                minWidth: 220,
                                maxWidth: 280,
                              ),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: colors.elevated,
                                  borderRadius: BriskRadius.lg,
                                  boxShadow: BriskElevation.floating(brightness),
                                ),
                                child: ClipRRect(
                                  borderRadius: BriskRadius.lg,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      for (var i = 0; i < actions.length; i++) ...[
                                        if (i > 0)
                                          Divider(
                                            height: 1,
                                            thickness: 1,
                                            color: colors.borderSubtle,
                                          ),
                                        _ContextMenuRow(
                                          action: actions[i],
                                          isPersian: s.isRtl,
                                          onTap: () {
                                            MobileHaptics.tap();
                                            final cb = actions[i].onTap;
                                            Navigator.of(ctx).pop();
                                            cb();
                                          },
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

  String _subtitleForRoom(RoomSummary room, bool isRtl) {
    final c = widget.controller;
    if (c.isSavedMessagesRoom(room.id)) {
      return isRtl ? 'فضای شخصی رمزنگاری‌شده' : 'Encrypted personal space';
    }
    final typing = c.typingLabelForRoom(room.id, shortForm: true);
    if (typing != null) return typing;
    if (room.isAdminRoom) {
      return isRtl ? 'کنسول مدیریت سرور' : 'Server Admin Console';
    }
    if (room.isInvite) {
      return isRtl ? 'دعوت جدید' : 'Pending invitation';
    }
    if (room.isDirect) {
      final peerId = c.directPeerUserId(room);
      if (peerId != null) {
        final info = c.presenceStore.profileFor(peerId);
        if (info != null) {
          return formatLastSeen(
            info,
            isRtl: isRtl,
            privacy: c.presenceStore.lastSeenPrivacy,
          );
        }
      }
      return isRtl ? 'گفتگوی خصوصی' : 'Private chat';
    }
    final memberDigits =
        BriskDigits.localize('${room.memberCount}', isPersian: isRtl);
    return isRtl
        ? '$memberDigits عضو'
        : '$memberDigits ${room.memberCount == 1 ? 'member' : 'members'}';
  }

  bool _isPeerOnline(RoomSummary room) {
    if (!room.isDirect) return false;
    final peerId = widget.controller.directPeerUserId(room);
    if (peerId == null) return false;
    return widget.controller.presenceStore.profileFor(peerId)?.isOnline ?? false;
  }

  String? _avatarUrlForMember(List<RoomMember> members, String senderId) {
    if (!identical(members, _cachedMembersRef) ||
        members.length != _cachedMembersLen) {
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
          .where((m) =>
              AdminResponseParser.isBotThreadMessage(m, serverName: serverName))
          .toList(growable: false);
      _cachedHumanAdminMessages = allRoomMessages
          .where((m) =>
              !AdminResponseParser.isBotThreadMessage(
                m,
                serverName: serverName,
              ) ||
              AdminResponseParser.isImportantBotAlert(
                m,
                serverName: serverName,
              ))
          .toList(growable: false);
    } else {
      _cachedBotMessages = const <ChatMessage>[];
      _cachedHumanAdminMessages = allRoomMessages;
    }
    _cachedHasUnavailableKeys =
        allRoomMessages.any((m) => m.body.contains(_unavailableKeyMarker));
  }

  List<ChatMessage> _galleryMessagesFor(List<ChatMessage> msgs) {
    final lastId = msgs.isNotEmpty ? msgs.last.id : null;
    if (identical(msgs, _gallerySourceMsgsRef) &&
        msgs.length == _gallerySourceLen &&
        lastId == _galleryLastMsgId) {
      return _cachedGalleryMessages;
    }
    _gallerySourceMsgsRef = msgs;
    _gallerySourceLen = msgs.length;
    _galleryLastMsgId = lastId;
    _cachedGalleryMessages = msgs
        .where((m) => m.mediaKind == 'image' && m.mediaSourceJson != null)
        .toList(growable: false);
    return _cachedGalleryMessages;
  }

  Widget? _buildConnectivityBanner(AppStrings s) {
    final c = widget.controller;
    if (c.isSyncErrorBannerVisible) {
      return BriskStatusBanner(
        message: s.friendlySyncError(c.syncError),
        variant: BriskStatusBannerVariant.error,
        actionLabel: s.retry,
        onAction: () => unawaited(c.matrixService.startSync()),
        isPersian: s.isRtl,
      );
    }
    if (c.syncState == SyncConnectionState.disconnected) {
      return BriskStatusBanner(
        message: s.syncOfflineQueued,
        variant: BriskStatusBannerVariant.offline,
        isPersian: s.isRtl,
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final isRtl = s.isRtl;
    final colors = context.briskColors;
    final room = c.selectedRoom;

    if (room == null) {
      return Directionality(
        textDirection: s.direction,
        child: MobileEdgeSwipeBack(
          onBack: widget.onBack,
          isRtl: isRtl,
          child: Scaffold(
            backgroundColor: colors.canvas,
            body: BriskEmptyState(
              icon: Icons.chat_bubble_outline_rounded,
              title: s.selectChat,
              isPersian: isRtl,
            ),
          ),
        ),
      );
    }

    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final topInset = MediaQuery.paddingOf(context).top;
    final showAdminBar = room.isAdminRoom && !room.isInvite;
    final isConsoleView = showAdminBar && c.adminConsoleMode;
    final isBotThread =
        room.isAdminRoom && (_adminBotThreadByRoom[room.id] ?? c.adminBotThread);
    final serverName = c.session?.serverName ?? 'matrix.example.org';
    final allRoomMessages = c.currentMessages;
    _syncDerivedRoomMessages(
      roomId: room.id,
      isAdminRoom: room.isAdminRoom,
      serverName: serverName,
      allRoomMessages: allRoomMessages,
    );
    final botMessages = _cachedBotMessages;
    final humanAdminMessages = _cachedHumanAdminMessages;

    if (room.isAdminRoom &&
        !isConsoleView &&
        isBotThread &&
        botMessages.isNotEmpty) {
      c.markBotThreadSeen(room.id, botMessages.last.timestampMs);
    }
    final seenBotTs = c.lastSeenBotTsForRoom(room.id);
    final unreadBotCount = room.isAdminRoom && !(!isConsoleView && isBotThread)
        ? botMessages
            .where((m) => m.timestampMs > seenBotTs && !m.isOwn)
            .length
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
    final baseVisibleMessages = room.isAdminRoom
        ? (isBotThread ? botMessages : humanAdminMessages)
        : allRoomMessages;
    final visibleMessages = (isSaved && activeTagFilter != null)
        ? baseVisibleMessages
            .where((m) => c.tagsForSavedMessage(m).contains(activeTagFilter))
            .toList(growable: false)
        : baseVisibleMessages;

    final hasUnavailableKeyMessages =
        !room.isInvite && !isConsoleView && _cachedHasUnavailableKeys;

    final pinnedMsg =
        (!room.isInvite && !isConsoleView && room.pinnedEventIds.isNotEmpty)
            ? c.findMessageById(room.id, room.pinnedEventIds.last)
            : null;

    final connectivityBanner = _buildConnectivityBanner(s);
    final unreadElsewhere =
        (c.totalUnreadCount - (c.isMuted(room.id) ? 0 : room.unreadCount))
            .clamp(0, 999);

    final mq = MediaQuery.of(context);
    final screenHeight = mq.size.height;
    final isLandscape = mq.size.width > mq.size.height;
    if (viewInsetsBottom >= 180) {
      _rememberKeyboardHeight(viewInsetsBottom);
      if (_pendingKeyboardSwitchHeight != null &&
          viewInsetsBottom >= _pendingKeyboardSwitchHeight! * 0.85) {
        _kbSwitchTimer?.cancel();
        _pendingKeyboardSwitchHeight = null;
      }
    }
    final targetPanelHeight = _clampPanelHeight(
      _customPanelHeight ?? _defaultPanelHeight(screenHeight, isLandscape),
      screenHeight,
      topInset,
      isLandscape,
    );
    final bottomSlotHeight = _showExpressionPanel
        ? targetPanelHeight
        : math.max(
            viewInsetsBottom,
            _pendingKeyboardSwitchHeight ?? 0.0,
          );
    final composerBottomPadding =
        bottomSlotHeight > 0 ? BriskSpacing.sp8 : math.max(8.0, safeBottom);

    return Directionality(
      textDirection: s.direction,
      child: MobileEdgeSwipeBack(
        onBack: widget.onBack,
        isRtl: isRtl,
        child: Scaffold(
          backgroundColor: colors.canvas,
          resizeToAvoidBottomInset: false,
          body: Column(
            children: [
              // 1. Solid tonal header (`surface1` + 1px `borderSubtle`)
              RepaintBoundary(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildHeader(
                      room: room,
                      s: s,
                      topInset: topInset,
                      unreadElsewhere: unreadElsewhere,
                    ),
                    ?connectivityBanner,
                    if (pinnedMsg != null)
                      _PinnedMessageStrip(
                        message: pinnedMsg,
                        strings: s,
                        onTap: () => _jumpToEventId(pinnedMsg.id),
                      ),
                    if (isSaved && activeTagFilter != null)
                      Container(
                        key: const ValueKey('mobile-saved-active-tag-bar'),
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: BriskSpacing.sp12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: colors.brandSubtle,
                          border: Border(
                            bottom: BorderSide(color: colors.borderSelected),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              LucideIcons.hash,
                              size: 14,
                              color: colors.brandPrimary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                isRtl
                                    ? 'فیلتر #$activeTagFilter (${BriskDigits.localize('${visibleMessages.length}', isPersian: true)})'
                                    : 'Filtering #$activeTagFilter (${visibleMessages.length})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: BriskType.caption(
                                  isPersian: isRtl,
                                  color: colors.brandPrimary,
                                  weight: FontWeight.w600,
                                  tabular: true,
                                ),
                              ),
                            ),
                            TextButton(
                              key: const ValueKey('mobile-saved-clear-tag-filter'),
                              onPressed: c.clearSavedTagFilter,
                              child: Text(isRtl ? 'حذف فیلتر' : 'Clear'),
                            ),
                          ],
                        ),
                      ),
                    if (showAdminBar)
                      _buildAdminModeBar(
                        room: room,
                        s: s,
                        isConsole: isConsoleView,
                        isBotThread: isBotThread,
                        botUnreadCount: unreadBotCount,
                        latestBotTs: botMessages.isNotEmpty
                            ? botMessages.last.timestampMs
                            : null,
                      ),
                    if (hasUnavailableKeyMessages)
                      BriskStatusBanner(
                        variant: BriskStatusBannerVariant.warning,
                        icon: Icons.key_rounded,
                        message: isRtl
                            ? 'پیام‌های رمزنگاری‌شده قدیمی به کلید بازیابی یا خروجی کلید نیاز دارند'
                            : 'Old encrypted messages need your recovery key or key export',
                        actionLabel: widget.onOpenPrivacySettings != null
                            ? (isRtl ? 'بازیابی کلیدها' : 'Restore Keys')
                            : null,
                        onAction: widget.onOpenPrivacySettings,
                        isPersian: isRtl,
                      ),
                  ],
                ),
              ),

              // 2. Main timeline / invite / admin console content on `canvas`
              Expanded(
                child: ChatWallpaperLayer(
                  wallpaper: c.wallpaper,
                  baseColor: colors.canvas,
                  accent: colors.brandPrimary,
                  child: room.isInvite
                      ? _buildInviteBody(
                          room: room,
                          s: s,
                          bottomOffset: safeBottom,
                        )
                      : isConsoleView
                          ? Padding(
                              padding: EdgeInsets.only(bottom: safeBottom),
                              child: AdminConsoleView(
                                serverName: serverName,
                                messages: allRoomMessages,
                                strings: s,
                                onSendCommand: (cmd) => c.sendMessage(cmd),
                                onOpenChat: () => c.setAdminConsoleMode(false),
                                animationsEnabled: c.animationsEnabled,
                              ),
                            )
                          : Stack(
                              children: [
                                Positioned.fill(
                                  child: ListenableBuilder(
                                    listenable: c.callHistoryStore,
                                    builder: (context, _) => _buildTimelineBody(
                                      room: room,
                                      msgs: visibleMessages,
                                      callEntries:
                                          (room.isAdminRoom || room.isInvite)
                                              ? const <CallHistoryEntry>[]
                                              : c.callHistoryStore
                                                  .entriesForRoom(room.id),
                                      s: s,
                                    ),
                                  ),
                                ),

                                // Floating sticky date pill (solid `surface2`, zero blur)
                                if (_stickyDateLabel != null)
                                  Positioned(
                                    top: 10.0,
                                    left: 0,
                                    right: 0,
                                    child: RepaintBoundary(
                                      child: IgnorePointer(
                                        child: Center(
                                          child: Transform.translate(
                                            offset:
                                                Offset(0, _stickyPushOffset),
                                            child: AnimatedOpacity(
                                              duration:
                                                  MediaQuery.disableAnimationsOf(
                                                          context)
                                                      ? Duration.zero
                                                      : const Duration(
                                                          milliseconds: 180,
                                                        ),
                                              curve: Curves.easeOutCubic,
                                              opacity:
                                                  _stickyDateVisible ? 1.0 : 0.0,
                                              child: _DatePill(
                                                label: _stickyDateLabel!,
                                                isPersian: isRtl,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),

                                // Scroll-to-bottom button (`elevated` + L3 neutral shadow, zero blur)
                                PositionedDirectional(
                                  end: 14,
                                  bottom: 12,
                                  child: RepaintBoundary(
                                    child: IgnorePointer(
                                      ignoring: !_showScrollToBottom,
                                      child: AnimatedOpacity(
                                        duration: MediaQuery.disableAnimationsOf(
                                                context)
                                            ? Duration.zero
                                            : const Duration(milliseconds: 160),
                                        curve: Curves.easeOutCubic,
                                        opacity:
                                            _showScrollToBottom ? 1.0 : 0.0,
                                        child: _ScrollToBottomButton(
                                          unreadCount: room.unreadCount,
                                          isRtl: isRtl,
                                          onTap: _scrollToBottom,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                ),
              ),

              // 3. Solid docked composer (`surface1` + 1px top `borderSubtle`)
              if (!room.isInvite && !isConsoleView)
                RepaintBoundary(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildComposerArea(
                        room: room,
                        s: s,
                        bottomPadding: composerBottomPadding,
                      ),
                      if (_showExpressionPanel)
                        SizedBox(
                          key: const ValueKey('mobile-expression-drawer'),
                          height: targetPanelHeight,
                          width: double.infinity,
                          child: Padding(
                            padding: EdgeInsets.only(bottom: safeBottom),
                            child: ExpressionPanel(
                              fullWidth: true,
                              showDragHandle: true,
                              animationsEnabled: c.animationsEnabled,
                              onDragVerticalUpdate: (dy) {
                                final current = _customPanelHeight ??
                                    _defaultPanelHeight(
                                      screenHeight,
                                      isLandscape,
                                    );
                                final next = _clampPanelHeight(
                                  current - dy,
                                  screenHeight,
                                  topInset,
                                  isLandscape,
                                );
                                setState(() => _customPanelHeight = next);
                              },
                              onDragVerticalEnd: (velocity) {
                                final base = _defaultPanelHeight(
                                  screenHeight,
                                  isLandscape,
                                );
                                final maxSnap = _clampPanelHeight(
                                  screenHeight * 0.78,
                                  screenHeight,
                                  topInset,
                                  isLandscape,
                                );
                                final current = _customPanelHeight ?? base;
                                if (velocity > 700 || current < base * 0.62) {
                                  setState(() {
                                    _showExpressionPanel = false;
                                    _customPanelHeight = null;
                                  });
                                } else if (velocity < -400 ||
                                    current > base + (maxSnap - base) * 0.25) {
                                  setState(() => _customPanelHeight = maxSnap);
                                } else {
                                  setState(() => _customPanelHeight = base);
                                }
                              },
                              onClose: () => setState(() {
                                _showExpressionPanel = false;
                                _customPanelHeight = null;
                              }),
                              onSelectEmoji: _insertEmojiIntoComposer,
                            ),
                          ),
                        )
                      else if (bottomSlotHeight > 0)
                        SizedBox(height: bottomSlotHeight),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader({
    required RoomSummary room,
    required AppStrings s,
    required double topInset,
    required int unreadElsewhere,
  }) {
    final colors = context.briskColors;
    final isRtl = s.isRtl;
    final c = widget.controller;
    final subtitle = _subtitleForRoom(room, isRtl);
    final isTyping = c.typingLabelForRoom(room.id, shortForm: true) != null;
    final isOnline = _isPeerOnline(room);
    final isSaved = c.isSavedMessagesRoom(room.id);
    final canCall = widget.callController != null &&
        !room.isInvite &&
        !room.isAdminRoom &&
        !isSaved;
    final displayTitle =
        isSaved ? (isRtl ? 'پیام‌های ذخیره‌شده' : 'Saved Messages') : room.displayName;
    final nameDir = BidiDetector.detect(displayTitle, fallback: s.direction);
    final isNamePersian =
        nameDir == TextDirection.rtl || BidiDetector.containsRtl(displayTitle);

    return Material(
      color: colors.surface1,
      child: Container(
        padding: EdgeInsets.fromLTRB(4, topInset, 8, 0),
        constraints: BoxConstraints(minHeight: topInset + _headerContentHeight),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: colors.borderSubtle, width: 1.0),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Leading back button (>= 44x44dp hit target) + optional unread pill
            Semantics(
              button: true,
              label: s.back,
              child: InkWell(
                borderRadius: BriskRadius.sm,
                onTap: widget.onBack,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: BriskSpacing.minTouchTarget,
                    minHeight: BriskSpacing.minTouchTarget,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        const Icon(
                          LucideIcons.chevronLeftDir,
                          size: 24,
                        ),
                        if (unreadElsewhere > 0) ...[
                          const SizedBox(width: 2),
                          BriskBadge(count: unreadElsewhere, isPersian: isRtl),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Center peer identity (>= 44dp tall hit target)
          Expanded(
            child: Semantics(
              button: true,
              label: '${room.displayName}, $subtitle',
              child: InkWell(
                borderRadius: BriskRadius.sm,
                onTap: widget.onOpenProfile,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  child: Row(
                    children: [
                      BriskAvatar(
                        initials: BriskAvatarHelper.initialsFor(displayTitle),
                        color: isSaved
                            ? colors.brandPrimary
                            : BriskAvatarHelper.toneFor(
                                (room.isDirect ? c.directPeerUserId(room) : null) ??
                                    room.avatarColorSeed,
                                colors,
                              ),
                        size: 38,
                        fontSize: 13,
                        isOnline: !isSaved && isOnline,
                        statusDotColor: colors.statusOnline,
                        statusRingColor: colors.surface1,
                        imageBytes:
                            isSaved ? null : c.cachedAvatarBytes(room.avatarUrl),
                        imageKey: isSaved ? null : room.avatarUrl,
                        imageLoader: !isSaved && room.avatarUrl != null
                            ? () => c.getAvatarBytes(room.avatarUrl!)
                            : null,
                        semanticsLabel: displayTitle,
                        child: isSaved
                            ? Icon(
                                LucideIcons.bookmark,
                                color: colors.brandOnPrimary,
                                size: 17,
                              )
                            : null,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: BriskEmojiText(
                                    displayTitle,
                                    textDirection: nameDir,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: BriskType.sectionTitle(
                                      isPersian: isNamePersian,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                ),
                                if (room.encryptionState !=
                                    RoomEncryptionState.encrypted) ...[
                                  const SizedBox(width: 6),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 155),
                                    child: BriskUnencryptedWarning(
                                      state: room.encryptionState,
                                      compact: room.isAdminRoom,
                                      isPersian: isRtl,
                                      size: 12,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 1),
                            Row(
                              children: [
                                if (isTyping) ...[
                                  BriskTypingDots(
                                    color: colors.glacierAccent,
                                    dotSize: 3.5,
                                    spacing: 2.0,
                                  ),
                                  const SizedBox(width: 5),
                                ],
                                Expanded(
                                  child: Text(
                                    subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: BriskType.caption(
                                      isPersian: isRtl,
                                      color: isTyping
                                          ? colors.glacierAccent
                                          : isOnline
                                              ? colors.statusOnline
                                              : colors.textSecondary,
                                      weight: isTyping
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                    ),
                                  ),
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

          // Trailing call controls (>= 44x44dp targets)
          if (canCall) ...[
            BriskIconButton(
              icon: const Icon(LucideIcons.phone),
              tooltip: s.call,
              size: BriskSpacing.minTouchTarget,
              iconSize: 19,
              color: colors.textSecondary,
              onPressed: () {
                unawaited(
                  widget.callController!.startCall(
                    targetRoomId: room.id,
                    targetPeerName: room.displayName,
                    video: false,
                    isGroupCall: !room.isDirect,
                  ),
                );
              },
            ),
            const SizedBox(width: BriskSpacing.sp4),
            BriskIconButton(
              icon: const Icon(LucideIcons.video),
              tooltip: s.videoCall,
              size: BriskSpacing.minTouchTarget,
              iconSize: 19,
              color: colors.textSecondary,
              onPressed: () {
                unawaited(
                  widget.callController!.startCall(
                    targetRoomId: room.id,
                    targetPeerName: room.displayName,
                    video: true,
                    isGroupCall: !room.isDirect,
                  ),
                );
              },
            ),
          ] else if (!room.isInvite)
            BriskIconButton(
              icon: const Icon(LucideIcons.info),
              tooltip: s.roomInfo,
              size: BriskSpacing.minTouchTarget,
              iconSize: 19,
              color: colors.textSecondary,
              onPressed: widget.onOpenProfile,
            ),
        ],
      ),
      ),
    );
  }

  Widget _buildAdminModeBar({
    required RoomSummary room,
    required AppStrings s,
    required bool isConsole,
    required bool isBotThread,
    required int botUnreadCount,
    required int? latestBotTs,
  }) {
    final c = widget.controller;
    final colors = context.briskColors;
    final selectedIdx = isConsole ? 0 : (isBotThread ? 2 : 1);

    Widget seg({
      required int idx,
      required IconData icon,
      required String label,
      int badge = 0,
    }) {
      final active = selectedIdx == idx;
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            MobileHaptics.tap();
            if (idx == 0) {
              c.setAdminConsoleMode(true);
            } else if (idx == 1) {
              setState(() => _adminBotThreadByRoom[room.id] = false);
              c.setAdminConsoleMode(false);
              c.setAdminBotThread(false);
            } else {
              setState(() => _adminBotThreadByRoom[room.id] = true);
              if (latestBotTs != null) {
                c.markBotThreadSeen(room.id, latestBotTs);
              }
              c.setAdminConsoleMode(false);
              c.setAdminBotThread(true);
            }
          },
          child: Container(
            height: 32,
            decoration: BoxDecoration(
              color: active ? colors.brandPrimary : Colors.transparent,
              borderRadius: BriskRadius.sm,
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 14,
                  color: active ? colors.brandOnPrimary : colors.textSecondary,
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.caption(
                    isPersian: s.isRtl,
                    color: active ? colors.brandOnPrimary : colors.textSecondary,
                    weight: active ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
                if (badge > 0 && !active) ...[
                  const SizedBox(width: 4),
                  BriskBadge(count: badge, isPersian: s.isRtl),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      height: _adminToggleBarHeight,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: colors.surface1,
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle, width: 1.0),
        ),
      ),
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: colors.surface2,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.borderSubtle, width: 1.0),
        ),
        child: Row(
          children: [
            seg(
              idx: 0,
              icon: LucideIcons.layoutDashboard,
              label: s.isRtl ? 'کنسول' : 'Console',
            ),
            seg(
              idx: 1,
              icon: LucideIcons.messageSquare,
              label: s.isRtl ? 'گفتگو' : 'Chat',
            ),
            seg(
              idx: 2,
              icon: LucideIcons.bot,
              label: s.isRtl ? 'ربات' : 'Bot',
              badge: botUnreadCount,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInviteBody({
    required RoomSummary room,
    required AppStrings s,
    required double bottomOffset,
  }) {
    final colors = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final c = widget.controller;
    final isRtl = s.isRtl;
    final avatarColor =
        room.isAdminRoom ? colors.statusWarning : _avatarColorFor(room.id);
    final topic = room.topic?.trim();
    final alias = room.canonicalAlias?.trim();
    final nameDir = BidiDetector.detect(room.displayName, fallback: s.direction);
    final isNamePersian =
        nameDir == TextDirection.rtl || BidiDetector.containsRtl(room.displayName);

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        BriskSpacing.sp16,
        BriskSpacing.sp24,
        BriskSpacing.sp16,
        bottomOffset + BriskSpacing.sp24,
      ),
      child: Center(
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.all(BriskSpacing.sp24),
          decoration: BoxDecoration(
            color: colors.elevated,
            borderRadius: BriskRadius.lg,
            boxShadow: BriskElevation.floating(brightness),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              BriskAvatar(
                initials: room.initials,
                color: avatarColor,
                size: 72,
                fontSize: 24,
                imageBytes: c.cachedAvatarBytes(room.avatarUrl),
                imageKey: room.avatarUrl,
                imageLoader: room.avatarUrl != null
                    ? () => c.getAvatarBytes(room.avatarUrl!)
                    : null,
                semanticsLabel: room.displayName,
              ),
              const SizedBox(height: BriskSpacing.sp12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: BriskSpacing.sp12,
                  vertical: BriskSpacing.sp4,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceSelected,
                  borderRadius: BriskRadius.full,
                  border: Border.all(color: colors.borderSelected, width: 1.0),
                ),
                child: Text(
                  room.isDirect
                      ? (isRtl ? 'درخواست گفتگوی شخصی' : 'Direct chat request')
                      : (isRtl ? 'دعوت به گروه' : 'Group invitation'),
                  style: BriskType.caption(
                    isPersian: isRtl,
                    color: colors.brandText,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: BriskSpacing.sp12),
              Text(
                room.displayName,
                textAlign: TextAlign.center,
                textDirection: nameDir,
                style: BriskType.pageTitle(
                  isPersian: isNamePersian,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: BriskSpacing.sp4),
              Text(
                s.invitePrompt,
                textAlign: TextAlign.center,
                style: BriskType.bodyCompact(
                  isPersian: isRtl,
                  color: colors.textSecondary,
                ),
              ),
              if (topic != null && topic.isNotEmpty) ...[
                const SizedBox(height: BriskSpacing.sp12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(BriskSpacing.sp12),
                  decoration: BoxDecoration(
                    color: colors.surface2,
                    borderRadius: BriskRadius.sm,
                    border: Border.all(color: colors.borderSubtle, width: 1.0),
                  ),
                  child: Text(
                    topic,
                    textAlign: TextAlign.center,
                    textDirection: BidiDetector.detect(
                      topic,
                      fallback: s.direction,
                    ),
                    style: BriskType.bodyCompact(
                      isPersian: BidiDetector.containsRtl(topic),
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ],
              if ((!room.isDirect && room.memberCount > 0) ||
                  (alias != null && alias.isNotEmpty) ||
                  room.isEncrypted) ...[
                const SizedBox(height: BriskSpacing.sp12),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: BriskSpacing.sp8,
                  runSpacing: BriskSpacing.sp8,
                  children: [
                    if (room.isEncrypted)
                      BriskE2eeIndicator(
                        verified: true,
                        label: s.encrypted,
                      ),
                    if (!room.isDirect && room.memberCount > 0)
                      _InviteMetaChip(
                        icon: Icons.group_rounded,
                        label: isRtl
                            ? '${room.memberCount} عضو'
                            : '${room.memberCount} ${room.memberCount == 1 ? 'member' : 'members'}',
                        isPersian: isRtl,
                      ),
                    if (alias != null && alias.isNotEmpty)
                      _InviteMetaChip(
                        icon: Icons.alternate_email_rounded,
                        label: alias,
                        isMono: true,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: BriskSpacing.sp20),
              BriskButton(
                label: room.isDirect
                    ? (isRtl ? 'پذیرش گفتگو' : 'Accept Chat')
                    : (isRtl ? 'پیوستن به گروه' : 'Join Group'),
                onPressed:
                    _inviteBusy ? null : () => unawaited(_acceptInvite(room)),
                variant: BriskButtonVariant.primary,
                expand: true,
                isPersian: isRtl,
              ),
              const SizedBox(height: BriskSpacing.sp8),
              BriskButton(
                label: s.declineInvite,
                onPressed: _inviteBusy
                    ? null
                    : () => unawaited(_confirmDeclineInvite(room)),
                variant: BriskButtonVariant.secondary,
                expand: true,
                isPersian: isRtl,
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<_MobileTimelineEntry> _mergeEntries({
    required String roomId,
    required bool isBotThread,
    required List<ChatMessage> msgs,
    required List<CallHistoryEntry> callEntries,
  }) {
    final firstMsgId = msgs.isNotEmpty ? msgs.first.id : null;
    final lastMsgId = msgs.isNotEmpty ? msgs.last.id : null;
    final firstCallId = callEntries.isNotEmpty ? callEntries.first.id : null;
    final lastCallId = callEntries.isNotEmpty ? callEntries.last.id : null;

    if (identical(msgs, _mergedMsgsRef) &&
        identical(callEntries, _mergedCallsRef) &&
        roomId == _mergedRoomId &&
        isBotThread == _mergedIsBotThread &&
        msgs.length == _mergedMsgsLen &&
        firstMsgId == _mergedFirstMsgId &&
        lastMsgId == _mergedLastMsgId &&
        callEntries.length == _mergedCallsLen &&
        firstCallId == _mergedFirstCallId &&
        lastCallId == _mergedLastCallId) {
      return _cachedMergedEntries;
    }

    final structureUnchanged = roomId == _mergedRoomId &&
        isBotThread == _mergedIsBotThread &&
        msgs.length == _mergedMsgsLen &&
        firstMsgId == _mergedFirstMsgId &&
        lastMsgId == _mergedLastMsgId &&
        callEntries.length == _mergedCallsLen &&
        firstCallId == _mergedFirstCallId &&
        lastCallId == _mergedLastCallId;

    if (structureUnchanged) {
      _mergedMsgsRef = msgs;
      _mergedCallsRef = callEntries;
      if (callEntries.isEmpty) {
        for (var i = 0; i < msgs.length; i++) {
          if (!identical(_cachedMergedEntries[i].message, msgs[i])) {
            _cachedMergedEntries[i] = _MobileTimelineEntry.message(msgs[i]);
          }
        }
        return _cachedMergedEntries;
      }
      Map<String, ChatMessage>? byId;
      for (var i = 0; i < _cachedMergedEntries.length; i++) {
        final existing = _cachedMergedEntries[i].message;
        if (existing == null) continue;
        byId ??= {for (final m in msgs) m.id: m};
        final updated = byId[existing.id];
        if (updated != null && !identical(existing, updated)) {
          _cachedMergedEntries[i] = _MobileTimelineEntry.message(updated);
        }
      }
      return _cachedMergedEntries;
    }

    final List<_MobileTimelineEntry> merged;
    if (callEntries.isEmpty) {
      merged = [
        for (final m in msgs) _MobileTimelineEntry.message(m),
      ];
    } else {
      merged = <_MobileTimelineEntry>[
        for (final m in msgs) _MobileTimelineEntry.message(m),
        for (final ce in callEntries) _MobileTimelineEntry.call(ce),
      ];
      merged.sort((a, b) {
        final byTs = a.timestampMs.compareTo(b.timestampMs);
        if (byTs != 0) return byTs;
        if (a.isCall != b.isCall) return a.isCall ? 1 : -1;
        return a.id.compareTo(b.id);
      });
    }

    _mergedRoomId = roomId;
    _mergedIsBotThread = isBotThread;
    _mergedMsgsRef = msgs;
    _mergedCallsRef = callEntries;
    _mergedMsgsLen = msgs.length;
    _mergedFirstMsgId = firstMsgId;
    _mergedLastMsgId = lastMsgId;
    _mergedCallsLen = callEntries.length;
    _mergedFirstCallId = firstCallId;
    _mergedLastCallId = lastCallId;
    _cachedMergedEntries = merged;
    return merged;
  }

  Widget _buildTimelineBody({
    required RoomSummary room,
    required List<ChatMessage> msgs,
    required List<CallHistoryEntry> callEntries,
    required AppStrings s,
  }) {
    final c = widget.controller;
    final colors = context.briskColors;

    // Static tonal skeleton (ZERO shimmer, ZERO idle spinner)
    if (c.isLoadingCurrentRoom && msgs.isEmpty && callEntries.isEmpty) {
      return _MobileTimelineSkeleton(isRtl: s.isRtl);
    }

    final isBotThread =
        room.isAdminRoom && (_adminBotThreadByRoom[room.id] ?? c.adminBotThread);
    final entries = _mergeEntries(
      roomId: room.id,
      isBotThread: isBotThread,
      msgs: msgs,
      callEntries: callEntries,
    );
    _latestEntries = entries;
    final animate = BriskMotion.isEnabled(
      context,
      settingEnabled: c.animationsEnabled,
    );
    _syncEntranceEntries(
      room.id,
      entries,
      isLoading: c.isLoadingCurrentRoom,
    );

    if (entries.isEmpty) {
      return BriskEmptyState(
        icon: Icons.chat_bubble_outline_rounded,
        title: s.isRtl
            ? 'هنوز پیامی در این گفتگو نیست'
            : 'No messages here yet',
        subtitle: s.isRtl
            ? 'اولین پیام را ارسال کنید.'
            : 'Send a message to start the conversation.',
        isPersian: s.isRtl,
      );
    }

    final galleryMessages = _galleryMessagesFor(msgs);
    final members = c.currentMembers;

    return KeyedSubtree(
      key: _viewportKey,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification is ScrollStartNotification) {
            _isActivelyDragging = notification.dragDetails != null;
            _stickyHideTimer?.cancel();
            final px = notification.metrics.pixels;
            _lastStickyMeasuredOffset = px;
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
          key: ValueKey('mobile-timeline-${room.id}'),
          controller: _scrollController,
          reverse: true,
          cacheExtent: 600,
          addRepaintBoundaries: false,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: const EdgeInsets.symmetric(vertical: BriskSpacing.sp12),
          itemCount: entries.length + 1,
          itemBuilder: (context, reverseIndex) {
            if (reverseIndex == entries.length) {
              return _LoadOlderIndicator(
                isLoading: c.isLoadingOlderMessages,
                isRtl: s.isRtl,
                onTap: () => unawaited(c.loadOlderMessages(room.id)),
              );
            }

            final idx = entries.length - 1 - reverseIndex;
            final entry = entries[idx];
            final prevEntry = idx > 0 ? entries[idx - 1] : null;
            final nextEntry =
                idx < entries.length - 1 ? entries[idx + 1] : null;

            final showDateHeader = prevEntry == null ||
                !_isSameDay(prevEntry.timestamp, entry.timestamp);
            final itemKey = _itemKeys.putIfAbsent(entry.id, () => GlobalKey());

            final Widget rowContent;
            if (entry.callEntry != null) {
              final callEntry = entry.callEntry!;
              rowContent = _TimelineCallLogCard(
                entry: callEntry,
                isRtl: s.isRtl,
                onCallBack: widget.callController == null
                    ? null
                    : () {
                        MobileHaptics.tap();
                        unawaited(
                          widget.callController!.startCall(
                            targetRoomId: room.id,
                            targetPeerName: callEntry.peerName.isNotEmpty
                                ? callEntry.peerName
                                : room.displayName,
                            video: callEntry.isVideo,
                            isGroupCall: !room.isDirect,
                          ),
                        );
                      },
              );
            } else {
              final msg = entry.message!;
              final prevMsg = prevEntry?.message;
              final nextMsg = nextEntry?.message;
              final groupedWithPrev =
                  prevMsg != null && _shouldGroup(prevMsg, msg);
              final groupedWithNext =
                  nextMsg != null && _shouldGroup(msg, nextMsg);

              final replied = msg.replyToEventId != null
                  ? c.findMessageById(room.id, msg.replyToEventId!)
                  : null;
              final avatarUrl = !room.isDirect
                  ? _avatarUrlForMember(members, msg.senderId)
                  : null;
              final isLocalUploading = msg.id.startsWith('local-file-');

              rowContent = BriskJumpHighlight(
                highlighted: _highlightedEventId == msg.id,
                enabled: animate,
                pulseKey: _highlightPulseNonce,
                borderRadius: BriskRadius.md,
                child: BubbleEntrance(
                  enabled: animate && _freshEntryKeys.contains(entry.id),
                  isOwn: msg.isOwn,
                  child: MobileSwipeToReply(
                isRtl: s.isRtl,
                enabled: !msg.id.startsWith('local-'),
                accentColor: colors.brandPrimary,
                onReply: () {
                  c.startReply(msg);
                  _composerFocus.requestFocus();
                },
                child: _MobileLongPressWrapper(
                  onLongPress: () => _openMessageContextMenu(
                    room,
                    msg,
                    showSender: !room.isDirect && !groupedWithPrev,
                    groupedWithPrev: groupedWithPrev,
                    groupedWithNext: groupedWithNext,
                    replied: replied,
                    avatarUrl: avatarUrl,
                  ),
                  child: _MobileMessageBubble(
                    message: msg,
                    showSender: !room.isDirect && !groupedWithPrev,
                    showAvatar: !room.isDirect,
                    senderAvatarUrl: avatarUrl,
                    senderAvatarBytes: c.cachedAvatarBytes(avatarUrl),
                    senderAvatarLoader:
                        avatarUrl != null && avatarUrl.isNotEmpty
                            ? () => c.getAvatarBytes(avatarUrl)
                            : null,
                    groupedWithPrev: groupedWithPrev,
                    groupedWithNext: groupedWithNext,
                    strings: s,
                    fontSize: c.messageFontSize,
                    animationsEnabled: c.animationsEnabled,
                    isPinned: room.pinnedEventIds.contains(msg.id),
                    savedTags: c.isSavedMessagesRoom(room.id)
                        ? c.tagsForSavedMessage(msg)
                        : const [],
                    onTagTap: c.isSavedMessagesRoom(room.id)
                        ? c.setSavedTagFilter
                        : null,
                    repliedMessage: replied,
                    uploadProgress:
                        isLocalUploading ? c.uploadProgressFor(msg.id) : null,
                    onCancelUpload: isLocalUploading
                        ? () => c.cancelUpload(msg.id)
                        : null,
                    onOpenMedia: (m) =>
                        _openGalleryForMessage(m, galleryMessages),
                    onAvatarTap: widget.onOpenUserProfile,
                    onMentionTap: widget.onOpenUserProfile,
                    onReact: msg.id.startsWith('local-')
                        ? null
                        : (emoji) => unawaited(c.reactToMessage(msg, emoji)),
                    onRetryFailed: msg.isOwn &&
                            msg.deliveryStatus == DeliveryStatus.failed
                        ? () => unawaited(_retryFailedMessage(msg))
                        : null,
                    mediaLoader: c.getMediaBytes,
                    avatarColorFor: _avatarColorFor,
                    formattedTime: _timeFmt.format(msg.timestamp),
                    isSticker: _isStickerMessage(msg),
                    suppressCaption: _shouldSuppressCaption(msg),
                  ),
                ),
                ),
                ),
              );
            }

            return RepaintBoundary(
              key: ValueKey('row-${entry.id}'),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showDateHeader)
                    Padding(
                      key: _dateSepKeys.putIfAbsent(
                        _dayKey(entry.timestamp),
                        () => GlobalKey(),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Center(
                        child: _DatePill(
                          label: _formatDateHeader(entry.timestamp, s.isRtl),
                          isPersian: s.isRtl,
                        ),
                      ),
                    ),
                  KeyedSubtree(
                    key: itemKey,
                    child: rowContent,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildComposerArea({
    required RoomSummary room,
    required AppStrings s,
    required double bottomPadding,
  }) {
    final colors = context.briskColors;
    final c = widget.controller;
    final isEditing = c.editingMessage != null;
    final replying = c.replyingTo;
    final activeBanner = isEditing ? c.editingMessage : replying;
    final isBotThread =
        room.isAdminRoom && (_adminBotThreadByRoom[room.id] ?? c.adminBotThread);

    return Container(
      padding: EdgeInsets.fromLTRB(
        BriskSpacing.sp8,
        BriskSpacing.sp8,
        BriskSpacing.sp8,
        bottomPadding,
      ),
      decoration: BoxDecoration(
        color: colors.surface1,
        border: Border(
          top: BorderSide(color: colors.borderSubtle, width: 1.0),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Pending / failed send retry & cancel bar (BUG-003)
          for (final item in c.currentPending)
            Padding(
              padding: const EdgeInsets.only(bottom: BriskSpacing.sp8),
              child: _PendingSendBar(
                item: item,
                strings: s,
                onRetry: item.status != PendingSendStatus.sending
                    ? () => unawaited(c.retryPending(item))
                    : null,
                onDismiss: () => c.dismissPending(item.localId),
              ),
            ),

          // Send error card (if no pending queue items)
          if (c.sendError != null &&
              c.sendError!.trim().isNotEmpty &&
              c.currentPending.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: BriskSpacing.sp8),
              child: BriskErrorCard(
                message: c.sendError!,
                isPersian: s.isRtl,
              ),
            ),

          // Inline Reply / Edit strip (full 1px border, NO side-stripe bar)
          if (activeBanner != null)
            Padding(
              padding: const EdgeInsets.only(bottom: BriskSpacing.sp8),
              child: _ReplyEditBanner(
                key: ValueKey(
                  '${isEditing ? "edit" : "reply"}-${activeBanner.id}',
                ),
                isEditing: isEditing,
                title: isEditing
                    ? (s.isRtl ? 'ویرایش پیام' : 'Edit message')
                    : activeBanner.senderName,
                snippet: activeBanner.body.trim().isNotEmpty
                    ? activeBanner.body.trim()
                    : (activeBanner.mediaFilename ?? ''),
                direction: s.direction,
                isPersian: s.isRtl,
                closeTooltip: s.cancel,
                onCancel: () {
                  c.clearReplyOrEdit();
                  if (isEditing) {
                    _setComposerText(c.draftFor(room.id));
                  }
                },
              ),
            ),

          // Main composer row (scoped builders prevent timeline rebuilds)
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _composerController,
            builder: (context, value, _) {
              final hasText = value.text.trim().isNotEmpty;
              final inputDir =
                  BidiDetector.detect(value.text, fallback: s.direction);
              final isInputPersian = inputDir == TextDirection.rtl ||
                  (value.text.isEmpty && s.isRtl);

              return Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // Leading attachment button (>= 44x44dp)
                  BriskIconButton(
                    icon: const Icon(LucideIcons.paperclip),
                    tooltip: s.attachFile,
                    size: BriskSpacing.minTouchTarget,
                    iconSize: 20,
                    color: colors.textSecondary,
                    backgroundColor: colors.surface2,
                    onPressed: _openAttachmentSheet,
                  ),
                  const SizedBox(width: BriskSpacing.sp8),

                  // Input well (`surface2`, `rMd`, `1.5px brandPrimary` on focus)
                  Expanded(
                    child: ListenableBuilder(
                      listenable: _composerFocus,
                      builder: (context, child) {
                        final focused = _composerFocus.hasFocus;
                        return Container(
                          constraints: const BoxConstraints(
                            minHeight: BriskSpacing.minTouchTarget,
                            maxHeight: 140,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surface2,
                            borderRadius: BriskRadius.md,
                            border: Border.all(
                              color: focused
                                  ? colors.brandPrimary
                                  : colors.borderSubtle,
                              width: focused ? 1.5 : 1.0,
                            ),
                          ),
                          child: child,
                        );
                      },
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _composerController,
                              focusNode: _composerFocus,
                              minLines: 1,
                              maxLines: 5,
                              textDirection: inputDir,
                              textInputAction: TextInputAction.newline,
                              keyboardType: TextInputType.multiline,
                              style: BriskType.body(
                                isPersian: isInputPersian,
                                color: colors.textPrimary,
                              ),
                              decoration: InputDecoration(
                                isDense: true,
                                filled: false,
                                hintText: room.isAdminRoom && !c.adminConsoleMode
                                    ? (isBotThread
                                        ? (s.isRtl
                                            ? 'دستور ربات (مثلاً help، users)…'
                                            : 'Bot command (e.g. help, users)…')
                                        : (s.isRtl
                                            ? 'پیام به مدیران…'
                                            : 'Message admins…'))
                                    : s.messageHint,
                                hintStyle: BriskType.body(
                                  isPersian: s.isRtl,
                                  color: colors.textMuted,
                                ),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: BriskSpacing.sp12,
                                  vertical: 10,
                                ),
                              ),
                            ),
                          ),
                          BriskIconButton(
                            key: const ValueKey('mobile-emoji-btn'),
                            tooltip: s.emoji,
                            size: BriskSpacing.minTouchTarget,
                            iconSize: 20,
                            isActive: _showExpressionPanel,
                            color: _showExpressionPanel
                                ? colors.brandPrimary
                                : colors.textSecondary,
                            icon: Icon(
                              _showExpressionPanel
                                  ? LucideIcons.keyboard
                                  : LucideIcons.smile,
                            ),
                            onPressed: () {
                              final next = !_showExpressionPanel;
                              if (next) {
                                final currentKb =
                                    MediaQuery.viewInsetsOf(context).bottom;
                                if (currentKb >= 180) {
                                  _rememberKeyboardHeight(currentKb);
                                  _customPanelHeight = currentKb;
                                } else {
                                  _customPanelHeight = null;
                                }
                                _kbSwitchTimer?.cancel();
                                _pendingKeyboardSwitchHeight = null;
                                _composerFocus.unfocus();
                                SystemChannels.textInput
                                    .invokeMethod<void>('TextInput.hide');
                              } else {
                                final holdH = _customPanelHeight ??
                                    _savedKeyboardHeight;
                                _kbSwitchTimer?.cancel();
                                if (holdH != null && holdH > 0) {
                                  _pendingKeyboardSwitchHeight = holdH;
                                  _kbSwitchTimer = Timer(
                                    const Duration(milliseconds: 350),
                                    () {
                                      if (!mounted) return;
                                      if (_pendingKeyboardSwitchHeight !=
                                          null) {
                                        setState(
                                          () => _pendingKeyboardSwitchHeight =
                                              null,
                                        );
                                      }
                                    },
                                  );
                                }
                                _customPanelHeight = null;
                                _composerFocus.requestFocus();
                              }
                              setState(() => _showExpressionPanel = next);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: BriskSpacing.sp8),

                  // Trailing Send (`brandPrimary`) when text exists, Mic when empty (>= 44x44dp)
                  AnimatedSwitcher(
                    duration: BriskMotion.isEnabled(
                      context,
                      settingEnabled: c.animationsEnabled,
                    )
                        ? BriskDurations.fast
                        : Duration.zero,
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
                    child: hasText
                        ? BriskIconButton(
                            key: ValueKey(
                              isEditing ? 'mobile-btn-save' : 'mobile-btn-send',
                            ),
                            icon: Icon(
                              isEditing
                                  ? LucideIcons.check
                                  : LucideIcons.sendHorizontal,
                              key: ValueKey(
                                isEditing ? 'edit-check' : 'send-arrow',
                              ),
                            ),
                            tooltip: isEditing ? s.edit : s.send,
                            size: BriskSpacing.minTouchTarget,
                            iconSize: 19,
                            color: colors.brandOnPrimary,
                            backgroundColor: colors.brandPrimary,
                            hoverColor: colors.brandPrimaryHover,
                            onPressed: () => unawaited(_sendCurrentText()),
                          )
                        : BriskIconButton(
                            key: const ValueKey('mobile-btn-mic'),
                            icon: const Icon(LucideIcons.mic),
                            tooltip: s.voiceMessage,
                            size: BriskSpacing.minTouchTarget,
                            iconSize: 20,
                            color: colors.textSecondary,
                            backgroundColor: colors.surface2,
                            onPressed: () {
                              BriskToast.show(
                                context,
                                message: s.voiceRecorderNotWired,
                                kind: BriskToastKind.info,
                                top: true,
                              );
                            },
                          ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Phase 2C mobile message bubble enforcing:
/// - Strict physical alignment (my messages ALWAYS right, others ALWAYS left)
///   in BOTH English and Persian.
/// - Physical `BriskRadius.outgoingBubble` / `incomingBubble` tapered corners.
/// - Per-message BiDi inside bubbles (`Vazirmatn`, `letterSpacing: 0.0` for FA).
/// - Zero blur, zero colored glow, zero side-stripe bars on reply/forward wells.
/// - Honest delivery states (`pending`/`sent`/`read`/`failed`) + `44x44dp`
///   external `20px` `statusDanger` `!` retry button on bubble inner-left edge.
class _MobileMessageBubble extends StatelessWidget {
  const _MobileMessageBubble({
    required this.message,
    required this.showSender,
    required this.showAvatar,
    required this.groupedWithPrev,
    required this.groupedWithNext,
    required this.strings,
    required this.fontSize,
    required this.animationsEnabled,
    required this.isPinned,
    required this.avatarColorFor,
    required this.formattedTime,
    required this.isSticker,
    required this.suppressCaption,
    this.senderAvatarUrl,
    this.senderAvatarBytes,
    this.senderAvatarLoader,
    this.repliedMessage,
    this.uploadProgress,
    this.onCancelUpload,
    this.onOpenMedia,
    this.onAvatarTap,
    this.onMentionTap,
    this.onReact,
    this.onRetryFailed,
    this.savedTags = const [],
    this.onTagTap,
    this.mediaLoader,
  });

  final ChatMessage message;
  final bool showSender;
  final bool showAvatar;
  final String? senderAvatarUrl;
  final Uint8List? senderAvatarBytes;
  final Future<Uint8List?> Function()? senderAvatarLoader;
  final bool groupedWithPrev;
  final bool groupedWithNext;
  final AppStrings strings;
  final double fontSize;
  final bool animationsEnabled;
  final bool isPinned;
  final ChatMessage? repliedMessage;
  final double? uploadProgress;
  final VoidCallback? onCancelUpload;
  final void Function(ChatMessage msg)? onOpenMedia;
  final void Function(String userId)? onAvatarTap;
  final void Function(String mention)? onMentionTap;
  final ValueChanged<String>? onReact;
  final VoidCallback? onRetryFailed;
  final List<String> savedTags;
  final ValueChanged<String>? onTagTap;
  final Future<Uint8List?> Function(String mediaSourceJson)? mediaLoader;
  final Color Function(String id) avatarColorFor;
  final String formattedTime;
  final bool isSticker;
  final bool suppressCaption;

  static final RegExp _urlRegex = RegExp(r'https?://[^\s<>()]+');
  static final RegExp _mentionOrUrlRegex = RegExp(
    r'(https?://[^\s<>()]+|(?<![A-Za-z0-9._%+\-/])@[A-Za-z0-9._\-]+(?::[A-Za-z0-9.\-]+(?::\d+)?)?)',
  );

  static List<String> _extractUrls(String text) {
    if (!text.contains('http://') && !text.contains('https://')) {
      return const <String>[];
    }
    final seen = <String>{};
    final out = <String>[];
    for (final m in _urlRegex.allMatches(text)) {
      final url = m.group(0);
      if (url != null && seen.add(url)) {
        out.add(url);
        if (out.length >= 2) break;
      }
    }
    return out;
  }

  static String _isolateInlineLtrTokens(String text, TextDirection dir) {
    if (dir != TextDirection.rtl) return text;
    if (!text.contains('@') && !text.contains('http')) return text;
    return text.replaceAllMapped(
      _mentionOrUrlRegex,
      (m) => '\u2066${m.group(0)}\u2069',
    );
  }

  static String _deliverySemantics(DeliveryStatus status, bool isRtl) =>
      switch (status) {
        DeliveryStatus.sending => isRtl ? 'در حال ارسال' : 'Sending',
        DeliveryStatus.sent || DeliveryStatus.delivered =>
          isRtl ? 'ارسال شد' : 'Sent',
        DeliveryStatus.read => isRtl ? 'خوانده شد' : 'Read',
        DeliveryStatus.failed => isRtl ? 'ارسال ناموفق' : 'Failed to send',
      };

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final msg = message;
    final isOwn = msg.isOwn;
    final msgDir = BidiDetector.detect(msg.body, fallback: strings.direction);
    final isMsgPersian =
        msgDir == TextDirection.rtl || BidiDetector.containsRtl(msg.body);
    final localizedTime = BriskDateFormatter.formatMessageTime(
      msg.timestamp,
      isPersian: strings.isRtl,
    );
    final resolvedBodySize = fontSize == 13.5 ? 14.5 : fontSize;

    final blocks = msg.body.contains('```')
        ? MarkdownBlocks.parse(msg.body)
        : <MessageBlock>[
            MessageBlock(type: MessageBlockType.text, content: msg.body),
          ];
    final hasCodeBlock =
        blocks.any((b) => b.type == MessageBlockType.codeBlock);
    final urls = hasCodeBlock ? const <String>[] : _extractUrls(msg.body);
    final isSinglePlainBlock = blocks.length == 1 &&
        blocks.first.type == MessageBlockType.text &&
        urls.isEmpty &&
        msg.mediaKind == null;

    final bubbleRadius = isOwn
        ? BriskRadius.outgoingBubble(
            isFirstInGroup: !groupedWithPrev,
            isLastInGroup: !groupedWithNext,
          )
        : BriskRadius.incomingBubble(
            isFirstInGroup: !groupedWithPrev,
            isLastInGroup: !groupedWithNext,
          );

    final bodyTextColor =
        isOwn ? colors.bubbleOutgoingText : colors.textPrimary;
    final metaColor = isOwn ? colors.bubbleOutgoingMeta : colors.textMuted;
    final honestStatus = msg.deliveryStatus == DeliveryStatus.delivered
        ? DeliveryStatus.sent
        : msg.deliveryStatus;
    final isFailed = isOwn && honestStatus == DeliveryStatus.failed;
    const failedCaptionColor = Color(0xFFFFD6D9);

    final metaRow = Directionality(
      textDirection: msgDir,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isPinned) ...[
            BriskPinGlyph(size: 10.5, color: metaColor),
            const SizedBox(width: 4),
          ],
          if (msg.isEdited) ...[
            Text(
              strings.edited,
              style: BriskType.micro(
                isPersian: strings.isRtl,
                color: metaColor,
                tabular: false,
              ).copyWith(fontStyle: FontStyle.italic),
            ),
            const SizedBox(width: 4),
          ],
          if (isFailed)
            Flexible(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onRetryFailed,
                child: Text(
                  strings.isRtl
                      ? 'ناموفق · تلاش مجدد'
                      : 'Failed · Retry',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.micro(
                    isPersian: strings.isRtl,
                    color: failedCaptionColor,
                    weight: FontWeight.w600,
                    tabular: false,
                  ),
                ),
              ),
            )
          else ...[
            Text(
              localizedTime,
              style: BriskType.micro(
                isPersian: strings.isRtl,
                color: metaColor,
                tabular: true,
              ),
            ),
            if (isOwn) ...[
              const SizedBox(width: 4),
              Semantics(
                label: _deliverySemantics(honestStatus, strings.isRtl),
                excludeSemantics: true,
                child: BriskDeliveryTick(
                  status: honestStatus,
                  size: 13,
                  color: colors.bubbleOutgoingMeta,
                  readColor: colors.bubbleOutgoingRead,
                  errorColor: colors.statusDanger,
                  animate: animationsEnabled,
                ),
              ),
            ],
          ],
        ],
      ),
    );

    final renderableSticker = isSticker &&
        ((msg.mediaSourceJson?.startsWith('file://') ?? false) ||
            mediaLoader != null);
    final jumboEmojis = (!renderableSticker &&
            msg.mediaKind == null &&
            msg.body.isNotEmpty)
        ? BriskEmoji.parseEmojiOnly(msg.body)
        : null;
    final hasRenderableImage = msg.mediaKind == 'image' &&
        msg.mediaSourceJson != null &&
        (msg.mediaSourceJson!.startsWith('file://') || mediaLoader != null);
    final isUploading = msg.id.startsWith('local-file-');
    final isMediaOnlyOverlay =
        suppressCaption && (hasRenderableImage || msg.mediaKind == 'video');
    final openMediaCb =
        onOpenMedia != null ? () => onOpenMedia!(msg) : null;

    Widget buildMediaTimestampPill() {
      return IgnorePointer(
        child: Directionality(
          textDirection: msgDir,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: colors.mediaTimestampPill,
              borderRadius: BriskRadius.full,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isPinned) ...[
                  BriskPinGlyph(size: 10, color: colors.brandOnPrimary),
                  const SizedBox(width: 3),
                ],
                if (msg.isEdited) ...[
                  Text(
                    strings.edited,
                    style: BriskType.micro(
                      isPersian: strings.isRtl,
                      color: colors.brandOnPrimary,
                      tabular: false,
                    ).copyWith(fontStyle: FontStyle.italic),
                  ),
                  const SizedBox(width: 3),
                ],
                Text(
                  localizedTime,
                  style: BriskType.micro(
                    isPersian: strings.isRtl,
                    color: colors.brandOnPrimary,
                    tabular: true,
                  ),
                ),
                if (isOwn && honestStatus != DeliveryStatus.failed) ...[
                  const SizedBox(width: 3),
                  BriskDeliveryTick(
                    status: honestStatus,
                    size: 12.5,
                    color: colors.bubbleOutgoingMeta,
                    readColor: colors.bubbleOutgoingRead,
                    animate: animationsEnabled,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    final Widget bubbleSurface;
    if (renderableSticker) {
      bubbleSurface = Column(
        crossAxisAlignment:
            isOwn ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showSender && !isOwn)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: BriskEmojiText(
                msg.senderName,
                style: BriskType.labelStrong(
                  isPersian: BidiDetector.containsRtl(msg.senderName),
                  color: colors.glacierAccent,
                ),
              ),
            ),
          if (repliedMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: _ReplyQuoteWell(
                replied: repliedMessage!,
                isOwn: isOwn,
                fallbackDir: strings.direction,
              ),
            ),
          Stack(
            clipBehavior: Clip.none,
            children: [
              _MobileImageAttachment(
                mediaSourceJson: msg.mediaSourceJson!,
                mediaLoader: mediaLoader,
                title: msg.senderName,
                subtitle: formattedTime,
                isSticker: true,
                isUploading: isUploading,
                uploadProgress: uploadProgress,
                onCancelUpload: onCancelUpload,
                onOpen: openMediaCb,
              ),
              Positioned(
                right: 4,
                bottom: 4,
                child: buildMediaTimestampPill(),
              ),
            ],
          ),
        ],
      );
    } else if (jumboEmojis != null) {
      final glyphSize = BriskEmoji.jumboSizeForCount(jumboEmojis.length);
      bubbleSurface = Column(
        crossAxisAlignment:
            isOwn ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showSender && !isOwn)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: BriskEmojiText(
                msg.senderName,
                style: BriskType.labelStrong(
                  isPersian: BidiDetector.containsRtl(msg.senderName),
                  color: colors.glacierAccent,
                ),
              ),
            ),
          if (msg.isForwarded)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: isOwn
                      ? colors.bubbleOutgoingQuoteBg
                      : colors.incomingQuoteBg,
                  borderRadius: BriskRadius.sm,
                  border: Border.all(
                    color: isOwn
                        ? colors.bubbleOutgoingQuoteBorder
                        : colors.borderSubtle,
                    width: 1.0,
                  ),
                ),
                child: BriskEmojiText(
                  '${strings.isRtl ? 'ارسال‌شده از' : 'Forwarded from'} ${msg.forwardedFromSender!}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.caption(
                    isPersian: strings.isRtl ||
                        BidiDetector.containsRtl(msg.forwardedFromSender!),
                    color: isOwn
                        ? colors.bubbleOutgoingRead
                        : colors.glacierAccent,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          if (repliedMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: _ReplyQuoteWell(
                replied: repliedMessage!,
                isOwn: isOwn,
                fallbackDir: strings.direction,
              ),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < jumboEmojis.length; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                BriskEmojiGlyph(
                  emoji: jumboEmojis[i],
                  size: glyphSize,
                  textStyle: BriskType.body(color: colors.textPrimary),
                ),
              ],
            ],
          ),
          const SizedBox(height: 3),
          buildMediaTimestampPill(),
        ],
      );
    } else {
      final hasHeaderAboveMedia =
          msg.isForwarded || (showSender && !isOwn) || repliedMessage != null;
      final isVisualMedia =
          msg.mediaKind == 'image' || (msg.mediaKind == 'video' && suppressCaption);

      bubbleSurface = Container(
        padding: EdgeInsets.symmetric(
          horizontal: isVisualMedia
              ? (isMediaOnlyOverlay && !hasHeaderAboveMedia ? 4 : 6)
              : BriskSpacing.sp12,
          vertical: isVisualMedia
              ? (isMediaOnlyOverlay && !hasHeaderAboveMedia ? 4 : 6)
              : BriskSpacing.sp8,
        ),
        decoration: BoxDecoration(
          color: isOwn ? colors.bubbleOutgoing : colors.bubbleIncoming,
          borderRadius: bubbleRadius,
          border: isFailed
              ? Border.all(color: colors.statusDanger, width: 1.5)
              : (isOwn
                  ? null
                  : Border.all(color: colors.borderSubtle, width: 1.0)),
        ),
        child: Column(
          crossAxisAlignment: msgDir == TextDirection.rtl
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Forwarded well (inset rSm + full 1px border, NO side-stripe bar)
            if (msg.isForwarded)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: GestureDetector(
                  onTap: onMentionTap != null
                      ? () => onMentionTap!(msg.forwardedFromSender!)
                      : null,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: BriskSpacing.sp8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: isOwn
                          ? colors.bubbleOutgoingQuoteBg
                          : colors.incomingQuoteBg,
                      borderRadius: BriskRadius.sm,
                      border: Border.all(
                        color: isOwn
                            ? colors.bubbleOutgoingQuoteBorder
                            : colors.borderSubtle,
                        width: 1.0,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.shortcut_rounded,
                          size: 13,
                          color: isOwn
                              ? colors.bubbleOutgoingRead
                              : colors.glacierAccent,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: BriskEmojiText(
                            '${strings.isRtl ? 'ارسال‌شده از' : 'Forwarded from'} ${msg.forwardedFromSender!}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BriskType.caption(
                              isPersian: strings.isRtl ||
                                  BidiDetector.containsRtl(
                                    msg.forwardedFromSender!,
                                  ),
                              color: isOwn
                                  ? colors.bubbleOutgoingRead
                                  : colors.glacierAccent,
                              weight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // Group sender name
            if (showSender && !isOwn)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: GestureDetector(
                  onTap:
                      onAvatarTap != null ? () => onAvatarTap!(msg.senderId) : null,
                  child: BriskEmojiText(
                    msg.senderName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.labelStrong(
                      isPersian: BidiDetector.containsRtl(msg.senderName),
                      color: colors.glacierAccent,
                    ),
                  ),
                ),
              ),

            // Reply quote inset well (full 1px border + 13px reply icon, NO side stripe)
            if (repliedMessage != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _ReplyQuoteWell(
                  replied: repliedMessage!,
                  isOwn: isOwn,
                  fallbackDir: strings.direction,
                ),
              ),

            // Media attachment
            if (hasRenderableImage)
              Stack(
                children: [
                  _MobileImageAttachment(
                    mediaSourceJson: msg.mediaSourceJson!,
                    mediaLoader: mediaLoader,
                    title: msg.senderName,
                    subtitle: formattedTime,
                    isUploading: isUploading,
                    uploadProgress: uploadProgress,
                    onCancelUpload: onCancelUpload,
                    onOpen: openMediaCb,
                    bottomPadding: isMediaOnlyOverlay ? 0 : 6,
                  ),
                  if (isMediaOnlyOverlay)
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: buildMediaTimestampPill(),
                    ),
                ],
              )
            else if (msg.mediaKind == 'audio')
              _VoiceAttachmentCard(
                label: msg.mediaFilename ?? strings.voiceMessage,
                isOwn: isOwn,
                isPersian: strings.isRtl,
              )
            else if (msg.mediaKind == 'video' && suppressCaption)
              Stack(
                children: [
                  Container(
                    constraints:
                        const BoxConstraints(minWidth: 200, minHeight: 112),
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                    decoration: BoxDecoration(
                      color: isOwn
                          ? colors.bubbleOutgoingQuoteBg
                          : colors.incomingQuoteBg,
                      borderRadius: BriskRadius.md,
                      border: Border.all(
                        color: isOwn
                            ? colors.bubbleOutgoingQuoteBorder
                            : colors.borderSubtle,
                        width: 1.0,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.videocam_rounded,
                          size: 24,
                          color: isOwn
                              ? colors.bubbleOutgoingRead
                              : colors.glacierAccent,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            msg.mediaFilename ?? 'Video',
                            overflow: TextOverflow.ellipsis,
                            style: BriskType.bodyCompact(
                              color: bodyTextColor,
                              weight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (isUploading)
                    Positioned.fill(
                      child: Center(
                        child: _UploadProgressOverlay(
                          progress: uploadProgress,
                          onCancel: onCancelUpload,
                        ),
                      ),
                    ),
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: buildMediaTimestampPill(),
                  ),
                ],
              )
            else if (msg.mediaKind != null)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(
                  horizontal: BriskSpacing.sp12,
                  vertical: BriskSpacing.sp8,
                ),
                decoration: BoxDecoration(
                  color: isOwn
                      ? colors.bubbleOutgoingQuoteBg
                      : colors.incomingQuoteBg,
                  borderRadius: BriskRadius.md,
                  border: Border.all(
                    color: isOwn
                        ? colors.bubbleOutgoingQuoteBorder
                        : colors.borderSubtle,
                    width: 1.0,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      msg.mediaKind == 'video'
                          ? Icons.videocam_rounded
                          : Icons.insert_drive_file_rounded,
                      size: 18,
                      color: isOwn
                          ? colors.bubbleOutgoingRead
                          : colors.glacierAccent,
                    ),
                    const SizedBox(width: BriskSpacing.sp8),
                    Flexible(
                      child: Text(
                        msg.mediaFilename ?? msg.body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.bodyCompact(
                          color: bodyTextColor,
                          weight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // Message body + inline or trailing metadata
            if (suppressCaption) ...[
              if (!isMediaOnlyOverlay) ...[
                const SizedBox(height: 2),
                Align(
                  alignment: msgDir == TextDirection.rtl
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  widthFactor: 1.0,
                  child: metaRow,
                ),
              ],
            ] else if (isSinglePlainBlock)
              Wrap(
                textDirection: msgDir,
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.end,
                spacing: 10,
                runSpacing: 2,
                children: [
                  _MessageTextContent(
                    content: _isolateInlineLtrTokens(
                      blocks.first.content,
                      msgDir,
                    ),
                    direction: msgDir,
                    isPersian: isMsgPersian,
                    textColor: bodyTextColor,
                    fontSize: resolvedBodySize,
                    isOwn: isOwn,
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 1),
                    child: metaRow,
                  ),
                ],
              )
            else ...[
              for (final block in blocks)
                if (block.type == MessageBlockType.codeBlock)
                  _MobileCodeBlock(
                    block: block,
                    isOwn: isOwn,
                    strings: strings,
                  )
                else
                  _MessageTextContent(
                    content: _isolateInlineLtrTokens(block.content, msgDir),
                    direction: msgDir,
                    isPersian: isMsgPersian,
                    textColor: bodyTextColor,
                    fontSize: resolvedBodySize,
                    isOwn: isOwn,
                  ),
              for (final url in urls)
                _MobileLinkChip(
                  url: url,
                  isOwn: isOwn,
                  strings: strings,
                ),
              const SizedBox(height: 4),
              Align(
                alignment: msgDir == TextDirection.rtl
                    ? Alignment.centerLeft
                    : Alignment.centerRight,
                widthFactor: hasCodeBlock ? null : 1.0,
                child: metaRow,
              ),
            ],
          ],
        ),
      );
    }

    // STRICT PHYSICAL ALIGNMENT: wrap row in explicit `TextDirection.ltr`
    // so outgoing messages ALWAYS sit on the physical right and incoming
    // messages ALWAYS sit on the physical left in BOTH English and Persian!
    return Directionality(
      textDirection: TextDirection.ltr,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final streamWidth = constraints.hasBoundedWidth
              ? constraints.maxWidth
              : MediaQuery.sizeOf(context).width;
          final maxBubbleWidth = hasCodeBlock
              ? math.min(streamWidth * 0.86, 360.0)
              : math.min(streamWidth * 0.80, 340.0);

          return Padding(
            padding: EdgeInsets.only(
              top: groupedWithPrev ? 1.5 : 6.0,
              bottom: groupedWithNext ? 1.5 : 6.0,
              left: BriskSpacing.sp12,
              right: BriskSpacing.sp12,
            ),
            child: Row(
              mainAxisAlignment:
                  isOwn ? MainAxisAlignment.end : MainAxisAlignment.start,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Incoming group avatar (always physically on the left)
                if (showAvatar && !isOwn) ...[
                  if (!groupedWithNext)
                    GestureDetector(
                      onTap: onAvatarTap != null
                          ? () => onAvatarTap!(msg.senderId)
                          : null,
                      child: BriskAvatar(
                        initials: BriskAvatarHelper.initialsFor(msg.senderName),
                        color: BriskAvatarHelper.toneFor(msg.senderId, colors),
                        size: 28,
                        fontSize: 10.5,
                        imageBytes: senderAvatarBytes,
                        imageKey: senderAvatarUrl,
                        imageLoader: senderAvatarLoader,
                        semanticsLabel: msg.senderName,
                      ),
                    )
                  else
                    const SizedBox(width: 28),
                  const SizedBox(width: BriskSpacing.sp8),
                ],

                // Failed outgoing message retry button: 20px statusDanger `!`
                // on bubble inner-left edge inside a >= 44x44dp hit target.
                if (isOwn && honestStatus == DeliveryStatus.failed)
                  Semantics(
                    button: true,
                    label: strings.isRtl
                        ? 'ارسال پیام ناموفق بود. برای تلاش مجدد لمس کنید'
                        : 'Message failed to send. Tap to retry.',
                    excludeSemantics: true,
                    child: Tooltip(
                      message: strings.isRtl ? 'تلاش مجدد' : 'Tap to retry',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onRetryFailed,
                        child: SizedBox(
                          width: BriskSpacing.minTouchTarget,
                          height: BriskSpacing.minTouchTarget,
                          child: Center(
                            child: Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                color: colors.statusDanger,
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                '!',
                                style: BriskType.labelStrong(
                                  color: colors.brandOnPrimary,
                                  weight: FontWeight.w700,
                                ).copyWith(fontSize: 12.5, height: 1.0),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                // Bubble + reactions column
                Flexible(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxBubbleWidth),
                    child: Column(
                      crossAxisAlignment: isOwn
                          ? CrossAxisAlignment.end
                          : CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        bubbleSurface,
                        if (savedTags.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Wrap(
                              spacing: BriskSpacing.sp4,
                              runSpacing: BriskSpacing.sp4,
                              alignment: isOwn
                                  ? WrapAlignment.end
                                  : WrapAlignment.start,
                              children: [
                                for (final tag in savedTags)
                                  InkWell(
                                    key: ValueKey('mobile-bubble-tag-${msg.id}-$tag'),
                                    borderRadius: BriskRadius.full,
                                    onTap: onTagTap != null
                                        ? () => onTagTap!(tag)
                                        : null,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colors.brandSubtle,
                                        borderRadius: BriskRadius.full,
                                        border: Border.all(
                                          color: colors.borderSelected,
                                        ),
                                      ),
                                      child: Text(
                                        '#$tag',
                                        style: BriskType.caption(
                                          isPersian:
                                              BidiDetector.containsRtl(tag),
                                          color: colors.brandPrimary,
                                          weight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        if (msg.reactions.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Wrap(
                              spacing: BriskSpacing.sp4,
                              runSpacing: BriskSpacing.sp4,
                              alignment: isOwn
                                  ? WrapAlignment.end
                                  : WrapAlignment.start,
                              children: [
                                for (final r in msg.reactions)
                                  Semantics(
                                    button: true,
                                    selected: r.reactedByMe,
                                    label: '${r.key} ${r.count}',
                                    child: InkWell(
                                      borderRadius: BriskRadius.full,
                                      onTap: onReact != null
                                          ? () => onReact!(r.key)
                                          : null,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: r.reactedByMe
                                              ? colors.brandSubtle
                                              : colors.surface1,
                                          borderRadius: BriskRadius.full,
                                          border: Border.all(
                                            color: r.reactedByMe
                                                ? colors.borderSelected
                                                : colors.borderSubtle,
                                            width: 1.0,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            BriskEmojiGlyph(
                                              emoji: r.key,
                                              size: 15,
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              BriskDigits.localize('${r.count}', isPersian: strings.isRtl),
                                              textDirection: strings.direction,
                                              style: BriskType.micro(
                                                isPersian: strings.isRtl,
                                                color: r.reactedByMe
                                                    ? colors.brandText
                                                    : colors.textPrimary,
                                                weight: FontWeight.w600,
                                                tabular: true,
                                              ).copyWith(
                                                fontSize: 12,
                                                fontFamilyFallback: const <String>[
                                                  'Apple Color Emoji',
                                                  'Segoe UI Emoji',
                                              'Noto Color Emoji',
                                              'Apple Symbols',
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
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Reply quote inset well (`rSm`, full `1px` inner border, leading `13px` reply
/// icon — ZERO one-sided border stripe).
class _ReplyQuoteWell extends StatelessWidget {
  const _ReplyQuoteWell({
    required this.replied,
    required this.isOwn,
    required this.fallbackDir,
  });

  final ChatMessage replied;
  final bool isOwn;
  final TextDirection fallbackDir;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final bg = isOwn ? colors.bubbleOutgoingQuoteBg : colors.incomingQuoteBg;
    final border =
        isOwn ? colors.bubbleOutgoingQuoteBorder : colors.borderSubtle;
    final accent = isOwn ? colors.bubbleOutgoingRead : colors.glacierAccent;
    final snippetColor =
        isOwn ? colors.bubbleOutgoingMeta : colors.textSecondary;
    final snippetText = replied.body.trim().isNotEmpty
        ? replied.body.trim()
        : (replied.mediaFilename ?? '');
    final snippetDir = BidiDetector.detect(snippetText, fallback: fallbackDir);
    final isSnippetPersian = snippetDir == TextDirection.rtl ||
        BidiDetector.containsRtl(snippetText);
    final senderDir =
        BidiDetector.detect(replied.senderName, fallback: fallbackDir);

    return Directionality(
      textDirection: fallbackDir,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: BriskSpacing.sp8,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BriskRadius.sm,
          border: Border.all(color: border, width: 1.0),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(LucideIcons.reply, size: 13, color: accent),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  BriskEmojiText(
                    replied.senderName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: senderDir,
                    style: BriskType.caption(
                      isPersian: BidiDetector.containsRtl(replied.senderName),
                      color: accent,
                      weight: FontWeight.w600,
                    ),
                  ),
                  if (snippetText.isNotEmpty)
                    BriskEmojiText(
                      snippetText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: snippetDir,
                      style: BriskType.caption(
                        isPersian: isSnippetPersian,
                        color: snippetColor,
                        weight: FontWeight.w400,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageTextContent extends StatelessWidget {
  const _MessageTextContent({
    required this.content,
    required this.direction,
    required this.isPersian,
    required this.textColor,
    required this.fontSize,
    required this.isOwn,
  });

  final String content;
  final TextDirection direction;
  final bool isPersian;
  final Color textColor;
  final double fontSize;
  final bool isOwn;

  static final RegExp _mentionRegex = RegExp(
    r'(?<![A-Za-z0-9._%+\-/])@([A-Za-z0-9._\-]+(?::[A-Za-z0-9.\-]+(?::\d+)?)?)',
  );

  List<InlineSpan> _buildMentionSpans(
    String text,
    TextStyle baseStyle,
    Color mentionColor,
  ) {
    final matches = _mentionRegex.allMatches(text).toList();
    if (matches.isEmpty) {
      return BriskEmojiSpanBuilder.buildSpans(
        text,
        style: baseStyle,
        enlargeInline: true,
      );
    }
    final out = <InlineSpan>[];
    var cursor = 0;
    for (final m in matches) {
      if (m.start > cursor) {
        out.addAll(
          BriskEmojiSpanBuilder.buildSpans(
            text.substring(cursor, m.start),
            style: baseStyle,
            enlargeInline: true,
          ),
        );
      }
      final raw = m.group(0)!;
      out.add(
        TextSpan(
          text: raw,
          style: baseStyle.copyWith(
            color: mentionColor,
            fontWeight: FontWeight.w600,
            decoration: TextDecoration.underline,
            decorationColor: mentionColor.withValues(alpha: 0.45),
          ),
        ),
      );
      cursor = m.end;
    }
    if (cursor < text.length) {
      out.addAll(
        BriskEmojiSpanBuilder.buildSpans(
          text.substring(cursor),
          style: baseStyle,
          enlargeInline: true,
        ),
      );
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final baseStyle = BriskType.body(
      isPersian: isPersian,
      color: textColor,
    ).copyWith(fontSize: fontSize);
    final mentionColor = isOwn ? colors.bubbleOutgoingRead : colors.glacierAccent;
    final hasCode = content.contains('`');
    final hasMention = content.contains('@') && _mentionRegex.hasMatch(content);

    if (!hasCode && !hasMention) {
      return BriskEmojiText(
        content,
        enlargeInline: true,
        textDirection: direction,
        textAlign: direction == TextDirection.rtl
            ? TextAlign.right
            : TextAlign.left,
        style: baseStyle,
      );
    }

    final spans = hasCode
        ? MarkdownBlocks.splitInlineCode(content)
        : <({bool isCode, String text})>[(isCode: false, text: content)];
    final codeBg = isOwn ? colors.bubbleOutgoingQuoteBg : colors.incomingQuoteBg;
    final strut = BriskEmoji.containsPotentialEmoji(content)
        ? BriskEmoji.inlineStrutStyle(baseStyle)
        : null;
    return Directionality(
      textDirection: direction,
      child: Text.rich(
        TextSpan(
          style: baseStyle,
          children: [
            for (final span in spans)
              if (span.isCode)
                TextSpan(
                  text: ' ${span.text} ',
                  style: BriskType.mono(
                    fontSize: (fontSize - 1.5).clamp(11.0, 15.0),
                    color: textColor,
                  ).copyWith(backgroundColor: codeBg),
                )
              else
                ..._buildMentionSpans(span.text, baseStyle, mentionColor),
          ],
        ),
        textDirection: direction,
        textAlign: direction == TextDirection.rtl
            ? TextAlign.right
            : TextAlign.left,
        strutStyle: strut,
      ),
    );
  }
}

class _MobileCodeBlock extends StatelessWidget {
  const _MobileCodeBlock({
    required this.block,
    required this.isOwn,
    required this.strings,
  });

  final MessageBlock block;
  final bool isOwn;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final bg = isOwn ? colors.bubbleOutgoingQuoteBg : colors.incomingQuoteBg;
    final border =
        isOwn ? colors.bubbleOutgoingQuoteBorder : colors.borderSubtle;
    final headerFg = isOwn ? colors.bubbleOutgoingMeta : colors.textMuted;
    final codeFg = isOwn ? colors.bubbleOutgoingText : colors.textPrimary;

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BriskRadius.sm,
          border: Border.all(color: border, width: 1.0),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              child: Row(
                children: [
                  Text(
                    block.language ?? 'code',
                    style: BriskType.mono(
                      fontSize: 11,
                      color: headerFg,
                    ),
                  ),
                  const Spacer(),
                  Semantics(
                    button: true,
                    label: strings.copy,
                    child: InkWell(
                      borderRadius: BriskRadius.sm,
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: block.content));
                        BriskToast.show(
                          context,
                          message: strings.copied,
                          kind: BriskToastKind.info,
                          top: true,
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(LucideIcons.copy, size: 13, color: headerFg),
                            const SizedBox(width: 4),
                            Text(
                              strings.copy,
                              style: BriskType.micro(
                                isPersian: strings.isRtl,
                                color: headerFg,
                                tabular: false,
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
            Divider(height: 1, thickness: 1, color: border),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(10),
              child: Text(
                block.content,
                style: BriskType.mono(
                  fontSize: 12.5,
                  color: codeFg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MobileLinkChip extends StatelessWidget {
  const _MobileLinkChip({
    required this.url,
    required this.isOwn,
    required this.strings,
  });

  final String url;
  final bool isOwn;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final uri = Uri.tryParse(url);
    final host = uri?.host ?? url;
    final bg = isOwn ? colors.bubbleOutgoingQuoteBg : colors.incomingQuoteBg;
    final border =
        isOwn ? colors.bubbleOutgoingQuoteBorder : colors.borderSubtle;
    final fg = isOwn ? colors.bubbleOutgoingRead : colors.brandText;

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: InkWell(
        borderRadius: BriskRadius.sm,
        onTap: () {
          Clipboard.setData(ClipboardData(text: url));
          BriskToast.show(
            context,
            message: strings.linkCopied,
            kind: BriskToastKind.info,
            top: true,
          );
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BriskRadius.sm,
            border: Border.all(color: border, width: 1.0),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.link_rounded, size: 14, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  host,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: BriskType.caption(
                    color: fg,
                    weight: FontWeight.w600,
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

class _VoiceAttachmentCard extends StatelessWidget {
  const _VoiceAttachmentCard({
    required this.label,
    required this.isOwn,
    required this.isPersian,
  });

  final String label;
  final bool isOwn;
  final bool isPersian;

  static const _bars = [
    0.25,
    0.5,
    0.8,
    0.45,
    0.92,
    0.6,
    0.35,
    0.72,
    1.0,
    0.55,
    0.4,
    0.68,
    0.48,
    0.25,
  ];

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final accent = isOwn ? colors.bubbleOutgoingRead : colors.brandPrimary;
    final btnBg = isOwn ? colors.bubbleOutgoingQuoteBg : colors.surface2;
    final muted = isOwn ? colors.bubbleOutgoingMeta : colors.textMuted;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: btnBg,
            ),
            child: Icon(Icons.play_arrow_rounded, color: accent, size: 22),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 132,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                BriskWaveform(
                  bars: _bars,
                  progress: 0.0,
                  activeColor: accent,
                  inactiveColor: muted.withValues(alpha: 0.50),
                  height: 18,
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.micro(
                    isPersian: isPersian,
                    color: muted,
                    tabular: true,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _UploadProgressOverlay extends StatelessWidget {
  const _UploadProgressOverlay({
    this.progress,
    this.onCancel,
  });

  final double? progress;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onCancel,
      child: SizedBox(
        width: BriskSpacing.preferredTouchTarget,
        height: BriskSpacing.preferredTouchTarget,
        child: Center(
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colors.mediaTimestampPill,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 32,
                  height: 32,
                  child: CircularProgressIndicator(
                    value: progress,
                    strokeWidth: 2.4,
                    color: colors.brandOnPrimary,
                  ),
                ),
                if (onCancel != null)
                  Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: colors.brandOnPrimary,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileImageAttachment extends StatefulWidget {
  const _MobileImageAttachment({
    required this.mediaSourceJson,
    this.mediaLoader,
    this.title,
    this.subtitle,
    this.isSticker = false,
    this.isUploading = false,
    this.uploadProgress,
    this.onCancelUpload,
    this.onOpen,
    this.bottomPadding = 4,
  });

  final String mediaSourceJson;
  final Future<Uint8List?> Function(String)? mediaLoader;
  final String? title;
  final String? subtitle;
  final bool isSticker;
  final bool isUploading;
  final double? uploadProgress;
  final VoidCallback? onCancelUpload;
  final VoidCallback? onOpen;
  final double bottomPadding;

  @override
  State<_MobileImageAttachment> createState() => _MobileImageAttachmentState();
}

class _MobileImageAttachmentState extends State<_MobileImageAttachment> {
  File? _localFile;
  File? _previousLocalFile;
  Future<Uint8List?>? _future;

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

  @override
  void initState() {
    super.initState();
    _initSource();
  }

  @override
  void didUpdateWidget(_MobileImageAttachment oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mediaSourceJson != widget.mediaSourceJson) {
      if (_localFile != null && !widget.mediaSourceJson.startsWith('file://')) {
        _previousLocalFile = _localFile;
      }
      _initSource();
    } else if (_localFile == null &&
        _future == null &&
        widget.mediaLoader != null) {
      _future = widget.mediaLoader!(widget.mediaSourceJson);
    }
  }

  void _initSource() {
    final file = _resolveLocalFile(widget.mediaSourceJson);
    if (file != null) {
      _localFile = file;
      _previousLocalFile = null;
      _future = null;
      return;
    }
    _localFile = null;
    _future = widget.mediaLoader?.call(widget.mediaSourceJson);
  }

  Widget _wrapImage(Widget image, {required VoidCallback onTap}) {
    final colors = context.briskColors;
    Widget content = image;
    if (widget.isUploading) {
      content = Stack(
        alignment: Alignment.center,
        children: [
          content,
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(color: colors.scrim),
            ),
          ),
          _UploadProgressOverlay(
            progress: widget.uploadProgress,
            onCancel: widget.onCancelUpload,
          ),
        ],
      );
    }
    if (!widget.isSticker) {
      content = Padding(
        padding: EdgeInsets.only(bottom: widget.bottomPadding),
        child: ClipRRect(
          borderRadius: BriskRadius.md,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260, maxHeight: 260),
            child: content,
          ),
        ),
      );
    } else {
      content = ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 160, maxHeight: 160),
        child: content,
      );
    }
    return GestureDetector(onTap: onTap, child: content);
  }

  Widget _buildFile(File file) {
    final colors = context.briskColors;
    return _wrapImage(
      Image.file(
        file,
        fit: widget.isSticker ? BoxFit.contain : BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => SizedBox(
          width: 160,
          height: 110,
          child: Center(
            child: Icon(
              Icons.broken_image_outlined,
              size: 28,
              color: colors.textMuted,
            ),
          ),
        ),
      ),
      onTap: () async {
        if (widget.onOpen != null) {
          widget.onOpen!();
          return;
        }
        try {
          if (!await file.exists()) return;
          final bytes = await file.readAsBytes();
          if (!mounted) return;
          showMediaLightbox(
            context: context,
            bytes: bytes,
            title: widget.title,
            subtitle: widget.subtitle,
          );
        } catch (_) {}
      },
    );
  }

  Widget _buildMemory(Uint8List bytes) {
    final colors = context.briskColors;
    return _wrapImage(
      Image.memory(
        bytes,
        fit: widget.isSticker ? BoxFit.contain : BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => SizedBox(
          width: 160,
          height: 110,
          child: Center(
            child: Icon(
              Icons.broken_image_outlined,
              size: 28,
              color: colors.textMuted,
            ),
          ),
        ),
      ),
      onTap: () {
        if (widget.onOpen != null) {
          widget.onOpen!();
          return;
        }
        showMediaLightbox(
          context: context,
          bytes: bytes,
          title: widget.title,
          subtitle: widget.subtitle,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_localFile != null) return _buildFile(_localFile!);
    if (_future == null) return const SizedBox.shrink();

    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (_, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          if (_previousLocalFile != null) return _buildFile(_previousLocalFile!);
          return BriskSkeletonBlock(
            width: widget.isSticker ? 140 : 220,
            height: widget.isSticker ? 140 : 140,
            borderRadius: BriskRadius.md,
          );
        }
        final bytes = snap.data;
        if (bytes == null) return const SizedBox.shrink();
        return _buildMemory(bytes);
      },
    );
  }
}

/// Static tonal timeline loading skeleton (ZERO shimmer, ZERO idle loops).
class _MobileTimelineSkeleton extends StatelessWidget {
  const _MobileTimelineSkeleton({required this.isRtl});

  final bool isRtl;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: isRtl ? 'در حال بارگذاری پیام‌ها' : 'Loading messages',
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(BriskSpacing.sp16),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: BriskSkeletonBlock(
                width: 210,
                height: 48,
                borderRadius: BriskRadius.incomingBubble(
                  isFirstInGroup: true,
                  isLastInGroup: true,
                ),
              ),
            ),
            const SizedBox(height: BriskSpacing.sp12),
            Align(
              alignment: Alignment.centerRight,
              child: BriskSkeletonBlock(
                width: 184,
                height: 42,
                borderRadius: BriskRadius.outgoingBubble(
                  isFirstInGroup: true,
                  isLastInGroup: false,
                ),
              ),
            ),
            const SizedBox(height: BriskSpacing.sp4),
            Align(
              alignment: Alignment.centerRight,
              child: BriskSkeletonBlock(
                width: 236,
                height: 54,
                borderRadius: BriskRadius.outgoingBubble(
                  isFirstInGroup: false,
                  isLastInGroup: true,
                ),
              ),
            ),
            const SizedBox(height: BriskSpacing.sp12),
            Align(
              alignment: Alignment.centerLeft,
              child: BriskSkeletonBlock(
                width: 248,
                height: 60,
                borderRadius: BriskRadius.incomingBubble(
                  isFirstInGroup: true,
                  isLastInGroup: true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PinnedMessageStrip extends StatelessWidget {
  const _PinnedMessageStrip({
    required this.message,
    required this.strings,
    required this.onTap,
  });

  final ChatMessage message;
  final AppStrings strings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final preview = message.body.trim().isNotEmpty
        ? message.body.trim()
        : (message.mediaFilename ?? '');
    final previewDir =
        BidiDetector.detect(preview, fallback: strings.direction);

    return Material(
      color: colors.surface1,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: BriskSpacing.minTouchTarget),
          padding: const EdgeInsets.symmetric(
            horizontal: BriskSpacing.sp16,
            vertical: BriskSpacing.sp8,
          ),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: colors.borderSubtle, width: 1.0),
            ),
          ),
          child: Row(
            children: [
              BriskPinIndicator(
                size: 14,
                color: colors.glacierAccent,
                semanticsLabel: strings.pinnedMessage,
              ),
              const SizedBox(width: BriskSpacing.sp12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      strings.pinnedMessage,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.micro(
                        isPersian: strings.isRtl,
                        color: colors.glacierAccent,
                        weight: FontWeight.w600,
                        tabular: false,
                      ),
                    ),
                    BriskEmojiText(
                      preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: previewDir,
                      style: BriskType.caption(
                        isPersian: BidiDetector.containsRtl(preview),
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PendingSendBar extends StatelessWidget {
  const _PendingSendBar({
    required this.item,
    required this.strings,
    required this.onDismiss,
    this.onRetry,
  });

  final PendingOutgoing item;
  final AppStrings strings;
  final VoidCallback? onRetry;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final (Color bg, Color border, Color fg, IconData icon) =
        switch (item.status) {
      PendingSendStatus.failedPermanent => (
          colors.statusDangerSubtle,
          colors.statusDangerBorder,
          colors.statusDangerText,
          Icons.error_outline_rounded,
        ),
      PendingSendStatus.pausedTransient => (
          colors.statusWarningSubtle,
          colors.statusWarningBorder,
          colors.statusWarning,
          Icons.pause_circle_outline_rounded,
        ),
      PendingSendStatus.sending => (
          colors.surface2,
          colors.borderSubtle,
          colors.textSecondary,
          Icons.schedule_rounded,
        ),
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BriskRadius.sm,
        border: Border.all(color: border, width: 1.0),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: BriskSpacing.sp8),
          Expanded(
            child: Text(
              item.error.isNotEmpty
                  ? '${item.body} · ${item.error}'
                  : item.body,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BriskType.caption(
                isPersian: strings.isRtl,
                color: fg,
              ),
            ),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                foregroundColor: fg,
                minimumSize: const Size(
                  BriskSpacing.minTouchTarget,
                  BriskSpacing.minTouchTarget,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: Text(
                strings.retry,
                style: BriskType.labelStrong(
                  isPersian: strings.isRtl,
                  color: fg,
                ),
              ),
            ),
          BriskIconButton(
            icon: const Icon(Icons.close_rounded),
            tooltip: strings.cancel,
            size: BriskSpacing.minTouchTarget,
            iconSize: 16,
            color: fg,
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}

/// Snappy mobile long-press detector (380ms) for opening the message menu.
class _MobileLongPressWrapper extends StatelessWidget {
  const _MobileLongPressWrapper({
    required this.onLongPress,
    required this.child,
  });

  final VoidCallback onLongPress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(
            duration: const Duration(milliseconds: 380),
          ),
          (instance) {
            instance.onLongPress = onLongPress;
          },
        ),
      },
      child: child,
    );
  }
}

/// Solid tonal date separator pill (`surface2` + `1px borderSubtle`, ZERO blur).
class _DatePill extends StatelessWidget {
  const _DatePill({required this.label, required this.isPersian});

  final String label;
  final bool isPersian;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: colors.surface2,
        borderRadius: BriskRadius.full,
        border: Border.all(color: colors.borderSubtle, width: 1.0),
      ),
      child: Text(
        label,
        style: BriskType.micro(
          isPersian: isPersian,
          color: colors.textSecondary,
          weight: FontWeight.w600,
          tabular: true,
        ),
      ),
    );
  }
}

class _MobileTimelineEntry {
  const _MobileTimelineEntry.message(ChatMessage m)
      : message = m,
        callEntry = null;

  const _MobileTimelineEntry.call(CallHistoryEntry c)
      : message = null,
        callEntry = c;

  final ChatMessage? message;
  final CallHistoryEntry? callEntry;

  bool get isCall => callEntry != null;
  String get id => message?.id ?? 'call-${callEntry!.id}';
  int get timestampMs => message?.timestampMs ?? callEntry!.timestampMs;
  DateTime get timestamp =>
      message?.timestamp ??
      DateTime.fromMillisecondsSinceEpoch(callEntry!.timestampMs);
}

class _TimelineCallLogCard extends StatelessWidget {
  const _TimelineCallLogCard({
    required this.entry,
    required this.isRtl,
    this.onCallBack,
  });

  final CallHistoryEntry entry;
  final bool isRtl;
  final VoidCallback? onCallBack;

  static final DateFormat _timeFmt = DateFormat('HH:mm');

  static String _formatDuration(int totalSeconds) {
    final m = totalSeconds ~/ 60;
    final s = totalSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final timeStr = _timeFmt.format(
      DateTime.fromMillisecondsSinceEpoch(entry.timestampMs),
    );

    final Color accentColor;
    final Color iconBg;
    final IconData arrowIcon;
    final String kindText;

    if (entry.outcome == CallOutcome.missed) {
      accentColor = colors.statusDangerText;
      iconBg = colors.statusDangerSubtle;
      arrowIcon = Icons.call_missed_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری بی‌پاسخ' : 'Missed video call')
          : (isRtl ? 'تماس صوتی بی‌پاسخ' : 'Missed voice call');
    } else if (entry.outcome == CallOutcome.declined) {
      accentColor = colors.statusDangerText;
      iconBg = colors.statusDangerSubtle;
      arrowIcon = entry.direction == CallDirection.incoming
          ? Icons.call_missed_rounded
          : Icons.call_missed_outgoing_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری رد شده' : 'Declined video call')
          : (isRtl ? 'تماس صوتی رد شده' : 'Declined voice call');
    } else if (entry.outcome == CallOutcome.cancelled) {
      accentColor = colors.brandText;
      iconBg = colors.brandSubtle;
      arrowIcon = Icons.call_made_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری لغو شده' : 'Cancelled video call')
          : (isRtl ? 'تماس صوتی لغو شده' : 'Cancelled voice call');
    } else if (entry.direction == CallDirection.incoming) {
      accentColor = colors.statusOnline;
      iconBg = colors.surface2;
      arrowIcon = Icons.call_received_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری ورودی' : 'Incoming video call')
          : (isRtl ? 'تماس صوتی ورودی' : 'Incoming voice call');
    } else {
      accentColor = colors.brandText;
      iconBg = colors.brandSubtle;
      arrowIcon = Icons.call_made_rounded;
      kindText = entry.isVideo
          ? (isRtl ? 'تماس تصویری خروجی' : 'Outgoing video call')
          : (isRtl ? 'تماس صوتی خروجی' : 'Outgoing voice call');
    }

    final label =
        (entry.outcome == CallOutcome.answered && entry.durationSeconds > 0)
            ? '$kindText · ${_formatDuration(entry.durationSeconds)}'
            : kindText;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 340),
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
          decoration: BoxDecoration(
            color: colors.surface1,
            borderRadius: BriskRadius.md,
            border: Border.all(color: colors.borderSubtle, width: 1.0),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: iconBg,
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
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.caption(
                        isPersian: isRtl,
                        color: entry.outcome == CallOutcome.missed
                            ? colors.statusDangerText
                            : colors.textPrimary,
                        weight: FontWeight.w600,
                        tabular: true,
                      ),
                    ),
                    Text(
                      timeStr,
                      style: BriskType.micro(
                        color: colors.textMuted,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
              ),
              if (onCallBack != null) ...[
                const SizedBox(width: 6),
                BriskIconButton(
                  icon: Icon(
                    entry.isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                  ),
                  tooltip: isRtl ? 'تماس مجدد' : 'Call back',
                  size: BriskSpacing.minTouchTarget,
                  iconSize: 18,
                  color: colors.brandText,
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

class _InviteMetaChip extends StatelessWidget {
  const _InviteMetaChip({
    required this.icon,
    required this.label,
    this.isPersian = false,
    this.isMono = false,
  });

  final IconData icon;
  final String label;
  final bool isPersian;
  final bool isMono;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: colors.surface2,
        borderRadius: BriskRadius.full,
        border: Border.all(color: colors.borderSubtle, width: 1.0),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: colors.textSecondary),
          const SizedBox(width: 5),
          Text(
            label,
            textDirection: isMono ? TextDirection.ltr : null,
            style: isMono
                ? BriskType.mono(fontSize: 11.5, color: colors.textSecondary)
                : BriskType.micro(
                    isPersian: isPersian,
                    color: colors.textSecondary,
                    weight: FontWeight.w600,
                  ),
          ),
        ],
      ),
    );
  }
}

/// Floating scroll-to-bottom button (`elevated` + L3 neutral shadow, ZERO blur,
/// ZERO border+shadow double-marking).
class _ScrollToBottomButton extends StatelessWidget {
  const _ScrollToBottomButton({
    required this.unreadCount,
    required this.isRtl,
    required this.onTap,
  });

  final int unreadCount;
  final bool isRtl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final brightness = Theme.of(context).brightness;

    return Semantics(
      button: true,
      label: isRtl ? 'رفتن به آخرین پیام' : 'Scroll to latest messages',
      child: GestureDetector(
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: BriskSpacing.minTouchTarget,
              height: BriskSpacing.minTouchTarget,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.elevated,
                boxShadow: BriskElevation.floating(brightness),
              ),
              child: Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 26,
                color: colors.textPrimary,
              ),
            ),
            if (unreadCount > 0)
              PositionedDirectional(
                top: -6,
                end: -2,
                child: BriskBadge(count: unreadCount, isPersian: isRtl),
              ),
          ],
        ),
      ),
    );
  }
}

/// Inline composer reply/edit strip with full `1px` border (NO side-stripe bar).
class _ReplyEditBanner extends StatelessWidget {
  const _ReplyEditBanner({
    super.key,
    required this.isEditing,
    required this.title,
    required this.snippet,
    required this.direction,
    required this.isPersian,
    required this.closeTooltip,
    required this.onCancel,
  });

  final bool isEditing;
  final String title;
  final String snippet;
  final TextDirection direction;
  final bool isPersian;
  final String closeTooltip;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final snippetDir = BidiDetector.detect(snippet, fallback: direction);

    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 4, 6),
      decoration: BoxDecoration(
        color: colors.surface2,
        borderRadius: BriskRadius.sm,
        border: Border.all(color: colors.borderSubtle, width: 1.0),
      ),
      child: Row(
        children: [
          Icon(
            isEditing ? Icons.edit_rounded : Icons.reply_rounded,
            size: 16,
            color: colors.glacierAccent,
          ),
          const SizedBox(width: BriskSpacing.sp8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                BriskEmojiText(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.caption(
                    isPersian: isPersian || BidiDetector.containsRtl(title),
                    color: colors.glacierAccent,
                    weight: FontWeight.w600,
                  ),
                ),
                BriskEmojiText(
                  snippet,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: snippetDir,
                  style: BriskType.caption(
                    isPersian: BidiDetector.containsRtl(snippet),
                    color: colors.textSecondary,
                    weight: FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
          BriskIconButton(
            icon: const Icon(Icons.close_rounded),
            tooltip: closeTooltip,
            size: BriskSpacing.minTouchTarget,
            iconSize: 18,
            color: colors.textMuted,
            onPressed: onCancel,
          ),
        ],
      ),
    );
  }
}

class _AttachmentSheetRow extends StatelessWidget {
  const _AttachmentSheetRow({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.title,
    required this.subtitle,
    required this.isPersian,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String title;
  final String subtitle;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: BriskSpacing.sp16,
          vertical: 12,
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: iconBg,
                borderRadius: BriskRadius.md,
              ),
              child: Icon(icon, size: 20, color: iconColor),
            ),
            const SizedBox(width: BriskSpacing.sp12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: BriskType.sectionTitle(
                      isPersian: isPersian,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: BriskType.caption(
                      isPersian: isPersian,
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ContextMenuAction {
  const _ContextMenuAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.destructive = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool destructive;
}

class _ContextMenuRow extends StatelessWidget {
  const _ContextMenuRow({
    required this.action,
    required this.isPersian,
    required this.onTap,
  });

  final _ContextMenuAction action;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final fg = action.destructive ? colors.statusDangerText : colors.textPrimary;
    final iconColor =
        action.destructive ? colors.statusDangerText : colors.textSecondary;

    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: BriskSpacing.preferredTouchTarget,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: BriskSpacing.sp16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  action.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.bodyCompact(
                    isPersian: isPersian,
                    color: fg,
                    weight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: BriskSpacing.sp12),
              Icon(action.icon, size: 19, color: iconColor),
            ],
          ),
        ),
      ),
    );
  }
}

class _LoadOlderIndicator extends StatelessWidget {
  const _LoadOlderIndicator({
    required this.isLoading,
    required this.isRtl,
    required this.onTap,
  });

  final bool isLoading;
  final bool isRtl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (!isLoading) return const SizedBox.shrink();
    final c = context.briskColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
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

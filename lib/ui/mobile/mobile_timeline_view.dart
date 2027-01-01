import 'dart:async';
import 'dart:convert' show jsonDecode;
import 'dart:io' show File;
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart' show TileProvider;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/admin_response_parser.dart';
import '../../core/blurhash_helper.dart';
import '../../core/emoji/brisk_emoji.dart';
import '../../core/link_launcher.dart';
import '../../core/localization.dart';
import '../../core/markdown_blocks.dart';
import '../../core/text_direction.dart';
import '../../core/wallpapers.dart';
import '../../services/call_controller.dart';
import '../../services/call_history_store.dart';
import '../../services/file_opener_service.dart';
import '../../services/matrix_service.dart';
import '../../services/models.dart';
import '../../services/poll_models.dart';
import '../../services/presence_store.dart';
import '../../services/voice_message_service.dart';
import '../../state/app_controller.dart';
import '../admin_console_view.dart';
import '../design/design_system.dart';
import '../widgets/brisk_confirm_dialog.dart';
import '../widgets/brisk_icons.dart';
import '../widgets/brisk_reaction_details.dart';
import '../widgets/brisk_toast.dart';
import '../widgets/expression_panel.dart';
import '../widgets/forward_message_dialog.dart';
import '../widgets/inline_video_player.dart';
import '../widgets/location_contact_widgets.dart';
import '../widgets/media_lightbox.dart';
import '../widgets/mention_autocomplete.dart';
import '../widgets/mobile_media_send_sheet.dart';
import '../widgets/moderation_and_account_dialogs.dart';
import '../widgets/motion.dart';
import '../widgets/poll_widgets.dart';
import '../widgets/rich_text_message.dart';
import '../widgets/saved_messages_panel.dart';
import '../widgets/timeline_jump_helper.dart';
import '../widgets/voice_message_widgets.dart';
import 'mobile_context_menu.dart';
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
    this.voiceMessageService,
    this.fileOpener,
    this.mediaPickerService,
    this.videoControllerFactory,
    this.mapTileProvider,
  });

  final AppController controller;
  final CallController? callController;
  final VoidCallback onBack;
  final VoidCallback onOpenProfile;
  final ValueChanged<String>? onOpenUserProfile;
  final VoidCallback? onOpenPrivacySettings;
  final VoiceMessageService? voiceMessageService;
  final BriskFileOpener? fileOpener;
  final BriskMediaPickerService? mediaPickerService;
  final BriskVideoControllerFactory? videoControllerFactory;
  final TileProvider? mapTileProvider;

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

  static const Duration _highlightClearDelay = Duration(milliseconds: 900);
  static const int _stickyScanWindowRadius = 32;
  static const int _maxRetainedKeys = 256;
  final Set<String> _visitedMentionIds = <String>{};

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
  late final FocusNode _composerFocus = FocusNode(
    onKeyEvent: _handleComposerNodeKeyEvent,
  );
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _inChatSearchOpen = false;
  String _inChatSearchQuery = '';
  int _inChatSearchMatchIndex = 0;
  final GlobalKey<BriskMentionAutocompleteState> _mentionAutocompleteKey =
      GlobalKey<BriskMentionAutocompleteState>();
  final GlobalKey _viewportKey = GlobalKey();
  final GlobalKey _unreadDividerKey = GlobalKey();

  final Map<String, GlobalKey> _dateSepKeys = {};
  final Map<String, GlobalKey> _itemKeys = {};
  final Set<String> _requestedEventFetches = {};
  int _activeJumpToken = 0;
  final Map<String, bool> _adminBotThreadByRoom = {};
  final Map<String, int> _pinnedIndexByRoom = {};
  List<_MobileTimelineEntry> _latestEntries = const [];

  String? _unreadScrollHandledRoomId;
  bool _unreadScrollScheduled = false;
  bool _viewportReadCheckScheduled = false;
  bool? _lastObservedViewportVisible;
  String? _lastReadCheckSignature;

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
  int _lastDraftsRevision = -1;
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
  final Set<String> _selectedMsgIds = <String>{};
  Timer? _freshClearTimer;

  Timer? _stickyHideTimer;
  bool _isActivelyDragging = false;
  double? _lastScrollOffset;
  double? _lastStickyMeasuredOffset;
  int _lastTopVisibleIdx = 0;
  String? _stickyDateLabel;
  bool _stickyDateVisible = false;
  double _stickyPushOffset = 0.0;

  VoiceMessageService? _ownedVoiceService;
  late BriskMediaPickerService _mediaPickerService;

  VoiceMessageService? get _activeVoiceService =>
      widget.voiceMessageService ?? _ownedVoiceService;

  VoiceMessageService _ensureVoiceService() {
    if (widget.voiceMessageService != null) {
      return widget.voiceMessageService!;
    }
    return _ownedVoiceService ??= VoiceMessageService();
  }

  BriskFileOpener get _fileOpener =>
      widget.fileOpener ?? BriskFileOpener.instance;

  @override
  void initState() {
    super.initState();
    _mediaPickerService = widget.mediaPickerService ?? BriskMediaPickerService();
    _scrollController.addListener(_onScroll);
    _composerController.addListener(_onComposerTextChanged);
    _composerFocus.addListener(_onComposerFocusChanged);
    _searchController.addListener(_onSearchQueryChanged);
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
    if (oldWidget.voiceMessageService != widget.voiceMessageService) {
      if (widget.voiceMessageService != null && _ownedVoiceService != null) {
        _ownedVoiceService!.dispose();
        _ownedVoiceService = null;
      }
    }
    if (oldWidget.mediaPickerService != widget.mediaPickerService) {
      _mediaPickerService =
          widget.mediaPickerService ?? BriskMediaPickerService();
    }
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
    final roomId = _activeRoomId;
    final accountId = widget.controller.session?.userId ?? 'local';
    final voiceService = _activeVoiceService;
    if (roomId != null && roomId.isNotEmpty) {
      if (voiceService != null) {
        unawaited(voiceService.scrubRoom(roomId, accountId: accountId));
      }
      unawaited(_fileOpener.scrubRoom(roomId, accountId: accountId));
    }
    _ownedVoiceService?.dispose();
    _ownedVoiceService = null;
    if (_lastReportedRoomId != null) {
      widget.controller.setTimelineScrolledUp(_lastReportedRoomId!, false);
    }
    widget.controller.removeListener(_onControllerChanged);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _composerFocus.removeListener(_onComposerFocusChanged);
    _composerController.removeListener(_onComposerTextChanged);
    _composerController.dispose();
    _composerFocus.dispose();
    _searchController.removeListener(_onSearchQueryChanged);
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  KeyEventResult _handleComposerNodeKeyEvent(FocusNode _, KeyEvent event) {
    final mentionState = _mentionAutocompleteKey.currentState;
    if (mentionState != null && mentionState.isOpen) {
      return mentionState.handleKeyEvent(event);
    }
    return KeyEventResult.ignored;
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

  void _requestEventLoadIfMissing(String roomId, String eventId) {
    if (roomId.isEmpty || eventId.isEmpty) return;
    final key = '$roomId::$eventId';
    if (!_requestedEventFetches.add(key)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(widget.controller.ensureEventLoaded(roomId, eventId));
    });
  }

  void _jumpToEventId(String eventId) {
    if (!mounted || eventId.isEmpty) return;
    unawaited(_performJumpToEvent(eventId));
  }

  int _findMobileEntryIndexForEvent(String eventId) {
    for (var i = 0; i < _latestEntries.length; i++) {
      final entry = _latestEntries[i];
      if (entry.id == eventId || entry.message?.id == eventId) {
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

    var targetIdx = _findMobileEntryIndexForEvent(eventId);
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
      targetIdx = _findMobileEntryIndexForEvent(eventId);
    }

    if (targetIdx >= 0 && _scrollController.hasClients) {
      final targetEntryId = _latestEntries[targetIdx].id;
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
        resolveTargetContext: () => _itemKeys[targetEntryId]?.currentContext,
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
      } else if (c.draftsRevision != _lastDraftsRevision) {
        _lastDraftsRevision = c.draftsRevision;
        if (currentRoomId != null &&
            editing == null &&
            _composerController.text.isEmpty &&
            c.draftFor(currentRoomId).isNotEmpty) {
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
    final prevRoomId = _activeRoomId;
    if (!initial &&
        prevRoomId != null &&
        prevRoomId.isNotEmpty &&
        prevRoomId != nextRoomId) {
      final accountId = c.session?.userId ?? 'local';
      final voiceService = _activeVoiceService;
      if (voiceService != null) {
        if (voiceService.isRecordingActive) {
          unawaited(voiceService.cancelRecording());
        }
        unawaited(voiceService.scrubRoom(prevRoomId, accountId: accountId));
      }
      unawaited(_fileOpener.scrubRoom(prevRoomId, accountId: accountId));
    }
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
    _requestedEventFetches.clear();
    _activeJumpToken++;
    _entranceRoomId = nextRoomId;
    _entranceSeeded = false;
    _maxKnownTimestampMs = 0;
    _knownEntryKeys.clear();
    _freshEntryKeys.clear();
    _selectedMsgIds.clear();
    _inChatSearchOpen = false;
    _inChatSearchQuery = '';
    _inChatSearchMatchIndex = 0;
    _searchController.clear();
    _freshClearTimer?.cancel();
    _stickyDateLabel = null;
    _stickyDateVisible = false;
    _stickyPushOffset = 0.0;
    _showScrollToBottom = false;
    _visitedMentionIds.clear();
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
    _unreadScrollHandledRoomId = null;
    _unreadScrollScheduled = false;
    _viewportReadCheckScheduled = false;
    _lastObservedViewportVisible = null;
    _lastReadCheckSignature = null;

    if (nextRoomId != null) {
      final hasUnreadDivider = c.unreadDividerForRoom(nextRoomId) != null;
      if (!hasUnreadDivider) {
        c.setTimelineScrolledUp(nextRoomId, false);
        _lastReportedScrolledUp = false;
        _scheduleViewportReadCheck();
      }
      final savedThread = _adminBotThreadByRoom[nextRoomId];
      if (savedThread != null && c.adminBotThread != savedThread) {
        c.setAdminBotThread(savedThread);
      } else {
        _adminBotThreadByRoom.putIfAbsent(nextRoomId, () => c.adminBotThread);
      }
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
    if (msg.pollJson != null && msg.pollJson!.trim().isNotEmpty) {
      return true;
    }
    if (msg.isVoiceMessage ||
        msg.mediaKind == 'audio' ||
        msg.mediaKind == 'voice') {
      final trimmedBody = msg.body.trim();
      if (trimmedBody.isEmpty) return true;
      if (msg.mediaFilename != null &&
          trimmedBody.toLowerCase() ==
              msg.mediaFilename!.trim().toLowerCase()) {
        return true;
      }
      return RegExp(
        r'^voice[_-]?\d*\.(m4a|ogg|opus|mp3|wav|webm)$',
        caseSensitive: false,
      ).hasMatch(trimmedBody);
    }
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
    if (a.isPinSystemEvent || b.isPinSystemEvent) return false;
    if (a.isLifecycleNotice || b.isLifecycleNotice) return false;
    if (a.isCall || b.isCall) return false;
    if (a.senderId != b.senderId) return false;
    if (!_isSameDay(a.timestamp, b.timestamp)) return false;
    return (b.timestampMs - a.timestampMs).abs() <= 5 * 60 * 1000;
  }

  void _pruneMobileKeys(List<_MobileTimelineEntry> entries) {
    if (_itemKeys.isEmpty && _dateSepKeys.isEmpty) return;
    if (entries.isEmpty) {
      _itemKeys.clear();
      _dateSepKeys.clear();
      return;
    }
    final activeIds = <String>{for (final e in entries) e.id};
    final activeDays = <String>{for (final e in entries) _dayKey(e.timestamp)};
    _itemKeys.removeWhere((k, _) => !activeIds.contains(k));
    _dateSepKeys.removeWhere((k, _) => !activeDays.contains(k));
    if (_itemKeys.length > _maxRetainedKeys) {
      _itemKeys.removeWhere((_, v) => v.currentContext == null);
    }
    if (_dateSepKeys.length > _maxRetainedKeys) {
      _dateSepKeys.removeWhere((_, v) => v.currentContext == null);
    }
  }

  String _dayKey(DateTime dt) {
    final l = dt.toLocal();
    return '${l.year}-${l.month}-${l.day}';
  }

  void _updateStickyDate({required bool fromScrollActivity}) {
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

    bool scanWindow(int center) {
      final winStart =
          (center - _stickyScanWindowRadius).clamp(0, entries.length - 1);
      final winEnd =
          (center + _stickyScanWindowRadius).clamp(0, entries.length - 1);
      for (var i = winStart; i <= winEnd; i++) {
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
          return true;
        }
      }
      return false;
    }

    final clampedLast = _lastTopVisibleIdx.clamp(0, entries.length - 1);
    if (!scanWindow(clampedLast) &&
        _scrollController.hasClients &&
        entries.length > 1) {
      final pos = _scrollController.position;
      final maxExt = pos.maxScrollExtent;
      final ratio = maxExt > 0 ? (pos.pixels / maxExt).clamp(0.0, 1.0) : 0.0;
      final estimatedIdx = ((1.0 - ratio) * (entries.length - 1)).round();
      scanWindow(estimatedIdx);
    }

    if (topVisibleIdx == null) return;
    _lastTopVisibleIdx = topVisibleIdx!;

    final topEntry = entries[topVisibleIdx!];
    final nextLabel =
        _formatDateHeader(topEntry.timestamp, widget.controller.strings.isRtl);

    final inlineSepAtTop = topSepTopRelative != null &&
        topSepTopRelative! >= -4.0 &&
        topSepTopRelative! < 46.0;

    double nextPushOffset = 0.0;
    if (!inlineSepAtTop) {
      final pushEnd = math.min(
        entries.length,
        topVisibleIdx! + _stickyScanWindowRadius + 1,
      );
      for (var i = topVisibleIdx! + 1; i < pushEnd; i++) {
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
          !c.hasReachedHistoryStart(room.id) &&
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
      if (hasClients && room != null && mounted) {
        _scheduleViewportReadCheck();
        if (_lastStickyMeasuredOffset == null ||
            (offset - _lastStickyMeasuredOffset!).abs() > 1.0) {
          _lastStickyMeasuredOffset = offset;
          _updateStickyDate(fromScrollActivity: true);
          if (!_isActivelyDragging) {
            _scheduleStickyHide();
          }
        }
      }
    }
  }

  void _scheduleViewportReadCheck() {
    if (_viewportReadCheckScheduled || !mounted) return;
    _viewportReadCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _viewportReadCheckScheduled = false;
      if (!mounted) return;
      _checkVisibleMessagesRead();
    });
  }

  void _checkVisibleMessagesRead() {
    final c = widget.controller;
    final room = c.selectedRoom;
    if (room == null ||
        room.isInvite ||
        (room.isAdminRoom && c.adminConsoleMode)) {
      return;
    }
    if (!c.isRoomViewportVisible(room.id)) return;
    // Never mark bottom messages read before initial unread-divider jump runs.
    if (c.unreadDividerForRoom(room.id) != null &&
        _unreadScrollHandledRoomId != room.id) {
      return;
    }
    if (_unreadScrollScheduled) return;

    final entries = _latestEntries;
    if (entries.isEmpty) {
      if (room.unreadCount > 0) {
        _reportScrolledUp(room.id, false);
        unawaited(
          c.markVisibleMessageRead(
            roomId: room.id,
            eventId: '',
            reachedLatest: true,
          ),
        );
      }
      return;
    }

    final viewportObj = _viewportKey.currentContext?.findRenderObject();
    if (viewportObj is! RenderBox ||
        !viewportObj.hasSize ||
        !viewportObj.attached) {
      return;
    }
    final viewportTop = viewportObj.localToGlobal(Offset.zero).dy;
    final viewportBottom = viewportTop + viewportObj.size.height;

    String? newestNonLocalId;
    String? highestVisibleId;

    // Scan from newest to oldest so we find the highest visible non-local
    // message in O(visible) without touching RenderObjects for unmounted rows.
    for (var i = entries.length - 1; i >= 0; i--) {
      final entry = entries[i];
      final msg = entry.message;
      if (msg == null || msg.isPendingLocal) continue;
      newestNonLocalId ??= msg.id;

      final rowCtx = _itemKeys[entry.id]?.currentContext;
      if (rowCtx == null) continue;
      final rowObj = rowCtx.findRenderObject();
      if (rowObj is! RenderBox || !rowObj.hasSize || !rowObj.attached) continue;

      final rowTop = rowObj.localToGlobal(Offset.zero).dy;
      final rowBottom = rowTop + rowObj.size.height;
      final overlap =
          math.min(rowBottom, viewportBottom) - math.max(rowTop, viewportTop);
      final threshold = math.min(24.0, rowObj.size.height * 0.5);
      if (rowObj.size.height > 0 && overlap >= threshold) {
        highestVisibleId = msg.id;
        break;
      }
    }

    if (highestVisibleId == null) return;
    final isNewestVisible =
        newestNonLocalId != null && highestVisibleId == newestNonLocalId;
    if (isNewestVisible) {
      _reportScrolledUp(room.id, false);
    }
    unawaited(
      c.markVisibleMessageRead(
        roomId: room.id,
        eventId: highestVisibleId,
        reachedLatest: isNewestVisible,
      ),
    );
  }

  void _scheduleInitialUnreadScroll(
    String roomId,
    String firstUnreadEventId,
    List<_MobileTimelineEntry> entries, {
    int attempt = 0,
  }) {
    if (_unreadScrollScheduled || !mounted) return;
    _unreadScrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _unreadScrollScheduled = false;
      if (!mounted) return;
      final c = widget.controller;
      if (c.selectedRoomId != roomId || !_scrollController.hasClients) return;
      _unreadScrollHandledRoomId = roomId;

      final dividerIdx =
          entries.indexWhere((e) => e.message?.id == firstUnreadEventId);
      if (dividerIdx == -1) {
        _reportScrolledUp(roomId, false);
        _checkVisibleMessagesRead();
        return;
      }

      final viewportObj = _viewportKey.currentContext?.findRenderObject();
      if (viewportObj is! RenderBox ||
          !viewportObj.hasSize ||
          !viewportObj.attached) {
        return;
      }
      final viewportTop = viewportObj.localToGlobal(Offset.zero).dy;
      final targetCtx = _unreadDividerKey.currentContext ??
          _itemKeys[firstUnreadEventId]?.currentContext;
      final targetObj = targetCtx?.findRenderObject();
      final pos = _scrollController.position;

      if (targetObj is RenderBox && targetObj.hasSize && targetObj.attached) {
        final targetTop = targetObj.localToGlobal(Offset.zero).dy;
        final desiredTop = viewportTop + 12.0;
        if (attempt == 0 && targetTop >= viewportTop - 4.0) {
          // All unread messages already fit in the viewport: stay at bottom
          // so visibility marking clears unread cleanly.
          _reportScrolledUp(roomId, false);
          _checkVisibleMessagesRead();
          return;
        }
        final delta = desiredTop - targetTop;
        final nextOffset = (pos.pixels + delta).clamp(0.0, pos.maxScrollExtent);
        if ((nextOffset - pos.pixels).abs() > 1.0) {
          _scrollController.jumpTo(nextOffset);
          _reportScrolledUp(roomId, nextOffset > 80.0);
          _scheduleViewportReadCheck();
        } else {
          _reportScrolledUp(roomId, pos.pixels > 80.0);
          _checkVisibleMessagesRead();
        }
        return;
      }

      if (attempt < 3 && pos.maxScrollExtent > 0) {
        double sumH = 0;
        int countH = 0;
        for (final key in _itemKeys.values) {
          final obj = key.currentContext?.findRenderObject();
          if (obj is RenderBox && obj.hasSize && obj.attached) {
            sumH += obj.size.height;
            countH++;
          }
        }
        final avgH = countH > 0 ? (sumH / countH) : 68.0;
        final reverseIdx = entries.length - 1 - dividerIdx;
        final est = (reverseIdx * avgH - viewportObj.size.height * 0.72)
            .clamp(0.0, pos.maxScrollExtent);
        if ((est - pos.pixels).abs() > 1.0) {
          _scrollController.jumpTo(est);
        }
        _scheduleInitialUnreadScroll(
          roomId,
          firstUnreadEventId,
          entries,
          attempt: attempt + 1,
        );
      } else {
        _checkVisibleMessagesRead();
      }
    });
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
    final wasEditing = c.editingMessage != null;
    if (wasEditing && room != null) {
      _setComposerText(c.draftFor(room.id));
    } else {
      _setComposerText('');
    }
    await c.sendMessage(
      raw,
      forcePlainText: room?.isAdminRoom == true && !sendAsBot,
    );
    if (mounted) _scrollToBottom();
  }

  Future<void> _sendCurrentTextSilently(RoomSummary room) async {
    final c = widget.controller;
    final raw = _composerController.text.trim();
    if (raw.isEmpty || c.editingMessage != null) return;
    final replyToId = c.replyingTo?.id;
    _setComposerText('');
    c.updateDraft(room.id, '');
    if (replyToId != null) {
      c.cancelReply();
    }
    await c.matrixService.sendSilentTextMessage(
      roomId: room.id,
      body: raw,
      replyToEventId: replyToId,
    );
    if (mounted) _scrollToBottom();
  }

  Future<void> _showMobileSendOptionsMenu(
    Offset globalPosition,
    RoomSummary room,
  ) async {
    final c = widget.controller;
    if (c.editingMessage != null || _composerController.text.trim().isEmpty) {
      return;
    }
    final colors = context.briskColors;
    final s = c.strings;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    MobileHaptics.tap();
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
          key: const ValueKey('mobile-send-silently-item'),
          value: 'silent',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                LucideIcons.bellOff,
                size: 16,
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
      await _sendCurrentTextSilently(room);
    }
  }

  Future<void> _openShareLocationFlow(RoomSummary room) async {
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

  Future<void> _openShareContactFlow(RoomSummary room) async {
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

  Future<void> _retryFailedMessage(ChatMessage msg) async {
    final c = widget.controller;
    for (final item in c.currentPending) {
      if (item.localId == msg.id) {
        await c.retryPending(item);
        return;
      }
    }
    if (msg.isPendingLocal && !msg.id.startsWith('local-')) {
      await c.retryPending(
        PendingOutgoing(
          localId: msg.id,
          roomId: msg.roomId,
          body: msg.body,
          replyToEventId: msg.replyToEventId,
          status: PendingSendStatus.failedPermanent,
          error: msg.sendError ?? '',
          isMedia: msg.mediaKind != null,
        ),
      );
      return;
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

  Future<Uint8List?> _loadOptionalMediaBytes(ChatMessage msg) async {
    final src = msg.mediaSourceJson;
    if (src == null || src.isEmpty) return null;
    if (src.startsWith('file://')) {
      final uri = Uri.tryParse(src);
      final file = (uri != null && uri.scheme == 'file')
          ? File.fromUri(uri)
          : File(Uri.decodeFull(src.substring('file://'.length)));
      if (await file.exists()) {
        return file.readAsBytes();
      }
      return null;
    }
    return widget.controller.getMediaBytes(
      src,
      roomId: msg.roomId,
      mediaKind: msg.mediaKind,
    );
  }

  Future<Uint8List> _loadRequiredMediaBytes(ChatMessage msg) async {
    final bytes = await _loadOptionalMediaBytes(msg);
    if (bytes == null || bytes.isEmpty) {
      throw StateError('Media bytes unavailable for ${msg.id}');
    }
    return bytes;
  }

  Future<void> _openFileAttachment(ChatMessage msg) async {
    final c = widget.controller;
    final s = c.strings;
    final bytes = await _loadOptionalMediaBytes(msg);
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      BriskToast.show(
        context,
        message: s.isRtl ? 'دانلود فایل ناموفق بود.' : 'Could not download file.',
        kind: BriskToastKind.error,
        top: true,
      );
      return;
    }
    final filename = (msg.mediaFilename?.trim().isNotEmpty == true)
        ? msg.mediaFilename!.trim()
        : (msg.body.trim().isNotEmpty ? msg.body.trim() : 'attachment');
    final result = await _fileOpener.openBytes(
      bytes: bytes,
      filename: filename,
      accountId: c.session?.userId ?? 'local',
      roomId: msg.roomId,
      mimeType: _guessMime(filename),
    );
    if (!mounted) return;
    if (!result.isSuccess) {
      BriskToast.show(
        context,
        message: result.localizedMessage(isRtl: s.isRtl),
        kind: BriskToastKind.error,
        top: true,
      );
    }
  }

  Future<void> _startVoiceRecording(RoomSummary room) async {
    final c = widget.controller;
    final accountId = c.session?.userId ?? 'local';
    final voiceService = _ensureVoiceService();
    if (_showExpressionPanel) {
      setState(() {
        _showExpressionPanel = false;
        _customPanelHeight = null;
      });
    }
    _composerFocus.unfocus();
    final started = await voiceService.startRecording(
      accountId: accountId,
      roomId: room.id,
    );
    if (!mounted) return;
    if (started) {
      setState(() {});
      return;
    }
    final s = c.strings;
    final errMsg = voiceService.lastRecorderError == 'permission_denied'
        ? (s.isRtl
            ? 'دسترسی میکروفون رد شد.'
            : 'Microphone permission denied.')
        : (s.isRtl
            ? 'شروع ضبط صدا ناموفق بود.'
            : 'Could not start voice recording.');
    BriskToast.show(
      context,
      message: errMsg,
      kind: BriskToastKind.error,
      top: true,
    );
  }

  Future<void> _sendRecordedVoiceNote(RecordedVoiceNote note) async {
    final c = widget.controller;
    final room = c.selectedRoom;
    if (room == null) return;
    await c.sendVoiceMessage(
      roomId: room.id,
      filename: note.filename,
      bytes: note.bytes,
      durationMs: note.duration.inMilliseconds,
      waveform: note.toMatrixWaveform(),
    );
    if (mounted) _scrollToBottom();
  }

  Future<void> _pickFromCameraAndPreview() async {
    final picked = await _mediaPickerService.pickFromCamera();
    if (picked == null || !mounted) return;
    await _openMediaSendSheet(<BriskPickedMediaItem>[picked]);
  }

  Future<void> _pickFromGalleryAndPreview() async {
    final picked = await _mediaPickerService.pickFromGallery();
    if (picked.isEmpty || !mounted) return;
    await _openMediaSendSheet(picked);
  }

  Future<void> _openMediaSendSheet(List<BriskPickedMediaItem> items) async {
    final c = widget.controller;
    final room = c.selectedRoom;
    if (room == null || items.isEmpty) return;
    final result = await showBriskMobileMediaSendSheet(
      context,
      items: items,
      isRtl: c.strings.isRtl,
      pickerService: _mediaPickerService,
    );
    if (result == null || result.items.isEmpty || !mounted) return;
    for (var i = 0; i < result.items.length; i++) {
      final item = result.items[i];
      var width = item.width;
      var height = item.height;
      var blurHash = item.blurHash;
      if (item.isImage &&
          (width == null || height == null || blurHash == null)) {
        final meta = BriskBlurHashHelper.extractMetadata(item.bytes);
        width ??= meta?.width;
        height ??= meta?.height;
        blurHash ??= meta?.blurHash;
      }
      final inlineCaption =
          (i == 0 && result.caption.isNotEmpty) ? result.caption : null;
      await c.sendRichMediaFile(
        roomId: room.id,
        filename: item.filename,
        bytes: item.bytes,
        mimeType: item.mimeType,
        caption: inlineCaption,
        width: width,
        height: height,
        blurhash: blurHash,
      );
    }
    if (mounted) _scrollToBottom();
  }

  Future<void> _openCreatePollFlow() async {
    final c = widget.controller;
    final room = c.selectedRoom;
    if (room == null) return;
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
    if (mounted) _scrollToBottom();
  }

  Future<void> _openAttachmentSheet() async {
    final colors = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final s = widget.controller.strings;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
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
                child: SingleChildScrollView(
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
                      key: const ValueKey('mobile-attach-camera'),
                      icon: LucideIcons.camera,
                      iconColor: colors.brandPrimary,
                      iconBg: colors.brandSubtle,
                      title: s.isRtl ? 'دوربین' : 'Camera',
                      subtitle: s.isRtl
                          ? 'گرفتن عکس با دوربین دستگاه'
                          : 'Take a photo with camera',
                      isPersian: s.isRtl,
                      onTap: () {
                        Navigator.of(ctx).pop();
                        unawaited(_pickFromCameraAndPreview());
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
                      key: const ValueKey('mobile-attach-gallery'),
                      icon: Icons.photo_library_rounded,
                      iconColor: colors.brandPrimary,
                      iconBg: colors.brandSubtle,
                      title: s.isRtl ? 'عکس‌ها / گالری' : 'Photos / Gallery',
                      subtitle: s.isRtl
                          ? 'انتخاب یک یا چند تصویر با پیش‌نمایش و توضیح'
                          : 'Pick one or more photos with preview & caption',
                      isPersian: s.isRtl,
                      onTap: () {
                        Navigator.of(ctx).pop();
                        unawaited(_pickFromGalleryAndPreview());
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
                      key: const ValueKey('mobile-attach-file'),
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
                    Divider(
                      height: 1,
                      thickness: 1,
                      indent: 64,
                      endIndent: 16,
                      color: colors.borderSubtle,
                    ),
                    _AttachmentSheetRow(
                      key: const ValueKey('mobile-attach-poll'),
                      icon: LucideIcons.chartBar,
                      iconColor: colors.glacierAccent,
                      iconBg: colors.glacierSubtle,
                      title: s.isRtl ? 'نظرسنجی' : 'Poll',
                      subtitle: s.isRtl
                          ? 'ساخت نظرسنجی تعاملی در گفتگو'
                          : 'Create an interactive poll',
                      isPersian: s.isRtl,
                      onTap: () {
                        Navigator.of(ctx).pop();
                        unawaited(_openCreatePollFlow());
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
                      key: const ValueKey('mobile-attach-location'),
                      icon: LucideIcons.mapPin,
                      iconColor: colors.brandPrimary,
                      iconBg: colors.brandSubtle,
                      title: s.isRtl ? 'ارسال موقعیت' : 'Share location',
                      subtitle: s.isRtl
                          ? 'انتخاب و ارسال موقعیت مکانی روی نقشه'
                          : 'Pick and share a map location',
                      isPersian: s.isRtl,
                      onTap: () {
                        Navigator.of(ctx).pop();
                        final r = widget.controller.selectedRoom;
                        if (r != null) {
                          unawaited(_openShareLocationFlow(r));
                        }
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
                      key: const ValueKey('mobile-attach-contact'),
                      icon: LucideIcons.contact,
                      iconColor: colors.glacierAccent,
                      iconBg: colors.glacierSubtle,
                      title: s.isRtl ? 'ارسال مخاطب' : 'Share contact',
                      subtitle: s.isRtl
                          ? 'اشتراک‌گذاری کارت مخاطب در گفتگو'
                          : 'Share a contact card in chat',
                      isPersian: s.isRtl,
                      onTap: () {
                        Navigator.of(ctx).pop();
                        final r = widget.controller.selectedRoom;
                        if (r != null) {
                          unawaited(_openShareContactFlow(r));
                        }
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
    if (mounted && _selectedMsgIds.contains(msg.id)) {
      setState(() => _selectedMsgIds.remove(msg.id));
    }
  }

  List<ChatMessage> _computeSearchMatches(
    List<ChatMessage> messages,
    String rawQuery,
  ) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return const <ChatMessage>[];
    final matches = <ChatMessage>[];
    for (final m in messages) {
      if (m.isPinSystemEvent || m.isLifecycleNotice || m.isCall) continue;
      final bodyMatches = m.body.toLowerCase().contains(q);
      final fileMatches = (m.mediaFilename ?? '').toLowerCase().contains(q);
      if (bodyMatches || fileMatches) {
        matches.add(m);
      }
    }
    return matches;
  }

  void _openInChatSearch() {
    if (_inChatSearchOpen) {
      _searchFocus.requestFocus();
      return;
    }
    setState(() {
      _inChatSearchOpen = true;
      _inChatSearchQuery = '';
      _inChatSearchMatchIndex = 0;
    });
    _searchController.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _inChatSearchOpen) {
        _searchFocus.requestFocus();
      }
    });
  }

  void _closeInChatSearch() {
    if (!_inChatSearchOpen && _inChatSearchQuery.isEmpty) return;
    _searchFocus.unfocus();
    _searchController.clear();
    setState(() {
      _inChatSearchOpen = false;
      _inChatSearchQuery = '';
      _inChatSearchMatchIndex = 0;
    });
  }

  void _onSearchQueryChanged() {
    final next = _searchController.text;
    if (next == _inChatSearchQuery) return;
    final currentMsgs = _latestEntries
        .where((e) => e.message != null)
        .map((e) => e.message!)
        .toList(growable: false);
    final matches = _computeSearchMatches(currentMsgs, next);
    setState(() {
      _inChatSearchQuery = next;
      _inChatSearchMatchIndex = 0;
    });
    if (matches.isNotEmpty) {
      _jumpToEventId(matches.first.id);
    }
  }

  void _stepInChatSearch(List<ChatMessage> matches, int delta) {
    if (matches.isEmpty) return;
    final n = matches.length;
    final current = _inChatSearchMatchIndex.clamp(0, n - 1);
    final nextIdx = (current + delta + n) % n;
    setState(() {
      _inChatSearchMatchIndex = nextIdx;
    });
    _jumpToEventId(matches[nextIdx].id);
  }

  void _clearSelection() {
    if (_selectedMsgIds.isEmpty) return;
    setState(() => _selectedMsgIds.clear());
  }

  bool _isSelectableMessage(ChatMessage msg) =>
      !msg.isPendingLocal &&
      !msg.isCall &&
      !msg.isPinSystemEvent &&
      msg.systemEventKind == null;

  void _startSelection(ChatMessage msg) {
    if (!_isSelectableMessage(msg)) return;
    MobileHaptics.tap();
    setState(() => _selectedMsgIds.add(msg.id));
  }

  void _toggleSelection(ChatMessage msg) {
    if (!_isSelectableMessage(msg)) return;
    MobileHaptics.tap();
    setState(() {
      if (!_selectedMsgIds.remove(msg.id)) {
        _selectedMsgIds.add(msg.id);
      }
    });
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
    final s = widget.controller.strings;
    BriskToast.show(
      context,
      message: s.isRtl
          ? '${BriskDigits.localize('${msgs.length}', isPersian: true)} پیام کپی شد'
          : '${msgs.length} message${msgs.length == 1 ? '' : 's'} copied',
      kind: BriskToastKind.info,
      top: true,
    );
    _clearSelection();
  }

  Future<void> _forwardSelectedMessages(List<ChatMessage> msgs) async {
    if (msgs.isEmpty) return;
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
      if (failed.isNotEmpty) hadFailure = true;
    }
    _clearSelection();
    if (!mounted) return;
    if (!hadFailure) {
      BriskToast.show(
        context,
        message: c.strings.isRtl
            ? (msgs.length == 1
                ? 'پیام فوروارد شد'
                : '${BriskDigits.localize('${msgs.length}', isPersian: true)} پیام فوروارد شد')
            : (msgs.length == 1
                ? 'Message forwarded'
                : '${msgs.length} messages forwarded'),
        kind: BriskToastKind.success,
        top: true,
      );
    } else {
      BriskToast.show(
        context,
        message: c.sendError ??
            (c.strings.isRtl
                ? 'فوروارد پیام به برخی گفتگوها ناموفق بود'
                : 'Failed to forward message to some chats'),
        kind: BriskToastKind.error,
        top: true,
      );
    }
  }

  Future<void> _confirmDeleteSelectedMessages(List<ChatMessage> msgs) async {
    if (msgs.isEmpty) return;
    if (msgs.length == 1) {
      await _confirmDeleteMessage(msgs.first);
      return;
    }
    final c = widget.controller;
    final s = c.strings;
    final countLabel = BriskDigits.localize('${msgs.length}', isPersian: s.isRtl);
    final confirmed = await showBriskDeleteConfirmDialog(
      context,
      title: s.isRtl ? 'حذف $countLabel پیام' : 'Delete $countLabel messages',
      message: s.isRtl
          ? 'آیا از حذف این پیام‌ها مطمئن هستید؟ این عملیات قابل بازگشت نیست.'
          : 'Are you sure you want to delete these messages? This cannot be undone.',
      confirmLabel: s.delete,
      cancelLabel: s.cancel,
      destructive: true,
      isRtl: s.isRtl,
    );
    if (!confirmed || !mounted) return;
    MobileHaptics.impact();
    for (final msg in msgs) {
      await c.deleteMessage(msg);
    }
    if (mounted) _clearSelection();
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
    final failed = await c.forwardMessageToTargets(
      message: msg,
      targetRoomIds: result.targetRoomIds,
      includeSavedMessages: result.includeSavedMessages,
      hideSender: result.hideSender,
      comment: result.comment,
    );
    if (!mounted) return;
    if (failed.isEmpty) {
      BriskToast.show(
        context,
        message: c.strings.isRtl ? 'پیام فوروارد شد' : 'Message forwarded',
        kind: BriskToastKind.success,
        top: true,
      );
    } else {
      BriskToast.show(
        context,
        message: c.sendError ??
            (c.strings.isRtl
                ? 'فوروارد پیام به برخی گفتگوها ناموفق بود'
                : 'Failed to forward message to some chats'),
        kind: BriskToastKind.error,
        top: true,
      );
    }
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
        subtitle: BriskDateFormatter.formatMessageTime(
          m.timestamp,
          isPersian: c.strings.isRtl,
        ),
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

  static String? _formatReceiptTime(
    MessageReadReceipt receipt,
    bool isRtl,
  ) {
    final ts = receipt.timestamp;
    if (ts == null) return null;
    final now = DateTime.now();
    final time = BriskDateFormatter.formatMessageTime(ts, isPersian: isRtl);
    if (_isSameDay(ts, now)) return time;
    final date =
        BriskDateFormatter.formatDateSeparator(ts, isPersian: isRtl, now: now);
    return '$date · $time';
  }

  static String _formatSentTime(DateTime dt, bool isRtl) {
    final now = DateTime.now();
    final time = BriskDateFormatter.formatMessageTime(dt, isPersian: isRtl);
    if (_isSameDay(dt, now)) return time;
    final date =
        BriskDateFormatter.formatDateSeparator(dt, isPersian: isRtl, now: now);
    return '$date · $time';
  }

  Future<void> _showReadReceiptsSheet(
    List<MessageReadReceipt> receipts, {
    required bool isRtl,
  }) async {
    final c = widget.controller;
    final colors = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final countStr = BriskDigits.localize('${receipts.length}', isPersian: isRtl);

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: colors.scrim,
      isScrollControlled: true,
      builder: (ctx) => Directionality(
        textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            BriskSpacing.sp12,
            0,
            BriskSpacing.sp12,
            math.max(BriskSpacing.sp12, bottomInset + 6),
          ),
          child: DecoratedBox(
            key: const ValueKey('mobile-read-receipts-sheet'),
            decoration: BoxDecoration(
              color: colors.elevated,
              borderRadius: BriskRadius.lg,
              boxShadow: BriskElevation.floating(brightness),
            ),
            child: ClipRRect(
              borderRadius: BriskRadius.lg,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.62,
                ),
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
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          BriskSpacing.sp16,
                          BriskSpacing.sp12,
                          BriskSpacing.sp8,
                          BriskSpacing.sp8,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              LucideIcons.checkCheck,
                              size: 18,
                              color: colors.brandPrimary,
                            ),
                            const SizedBox(width: BriskSpacing.sp8),
                            Expanded(
                              child: Text(
                                isRtl
                                    ? 'دیده‌شده توسط $countStr نفر'
                                    : 'Seen by $countStr',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: BriskType.sectionTitle(
                                  isPersian: isRtl,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                            BriskIconButton(
                              icon: const Icon(LucideIcons.x),
                              tooltip: isRtl ? 'بستن' : 'Close',
                              size: BriskSpacing.minTouchTarget,
                              iconSize: 18,
                              color: colors.textSecondary,
                              onPressed: () => Navigator.of(ctx).pop(),
                            ),
                          ],
                        ),
                      ),
                      Divider(height: 1, thickness: 1, color: colors.borderSubtle),
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.symmetric(
                            vertical: BriskSpacing.sp8,
                          ),
                          itemCount: receipts.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 1,
                            thickness: 1,
                            indent: 60,
                            endIndent: 16,
                            color: colors.borderSubtle,
                          ),
                          itemBuilder: (_, i) {
                            final r = receipts[i];
                            final seenTime = _formatReceiptTime(r, isRtl);
                            final nameDir = BidiDetector.detect(
                              r.displayName,
                              fallback:
                                  isRtl ? TextDirection.rtl : TextDirection.ltr,
                            );
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: BriskSpacing.sp16,
                                vertical: BriskSpacing.sp8,
                              ),
                              child: Row(
                                children: [
                                  BriskAvatar(
                                    initials: BriskAvatarHelper.initialsFor(
                                      r.displayName,
                                    ),
                                    color: BriskAvatarHelper.toneFor(
                                      r.userId,
                                      colors,
                                    ),
                                    size: 32,
                                    fontSize: 11.5,
                                    imageBytes: c.cachedAvatarBytes(r.avatarUrl),
                                    imageKey: r.avatarUrl,
                                    imageLoader: r.avatarUrl != null &&
                                            r.avatarUrl!.isNotEmpty
                                        ? () => c.getAvatarBytes(r.avatarUrl!)
                                        : null,
                                    semanticsLabel: r.displayName,
                                  ),
                                  const SizedBox(width: BriskSpacing.sp12),
                                  Expanded(
                                    child: Text(
                                      r.displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textDirection: nameDir,
                                      style: BriskType.bodyCompact(
                                        isPersian: BidiDetector.containsRtl(
                                          r.displayName,
                                        ),
                                        color: colors.textPrimary,
                                        weight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: BriskSpacing.sp8),
                                  Text(
                                    seenTime ?? (isRtl ? 'دیده‌شده' : 'Seen'),
                                    style: BriskType.caption(
                                      isPersian: isRtl,
                                      color: colors.textSecondary,
                                      tabular: true,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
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
    );
  }

  Future<void> _openPinnedMessagesSheet(
    RoomSummary room,
    List<({String id, ChatMessage? message})> pinnedEntries,
    AppStrings s,
  ) async {
    final c = widget.controller;
    final colors = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final isRtl = s.isRtl;
    final countStr =
        BriskDigits.localize('${pinnedEntries.length}', isPersian: isRtl);

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: colors.scrim,
      isScrollControlled: true,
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
            key: const ValueKey('mobile-pinned-messages-sheet'),
            decoration: BoxDecoration(
              color: colors.elevated,
              borderRadius: BriskRadius.lg,
              boxShadow: BriskElevation.floating(brightness),
            ),
            child: ClipRRect(
              borderRadius: BriskRadius.lg,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.68,
                ),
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
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          BriskSpacing.sp16,
                          BriskSpacing.sp12,
                          BriskSpacing.sp8,
                          BriskSpacing.sp8,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              LucideIcons.pin,
                              size: 18,
                              color: colors.glacierAccent,
                            ),
                            const SizedBox(width: BriskSpacing.sp8),
                            Expanded(
                              child: Text(
                                isRtl
                                    ? 'پیام‌های سنجاق‌شده ($countStr)'
                                    : 'Pinned messages ($countStr)',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: BriskType.sectionTitle(
                                  isPersian: isRtl,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                            BriskIconButton(
                              icon: const Icon(LucideIcons.x),
                              tooltip: isRtl ? 'بستن' : 'Close',
                              size: BriskSpacing.minTouchTarget,
                              iconSize: 18,
                              color: colors.textSecondary,
                              onPressed: () => Navigator.of(ctx).pop(),
                            ),
                          ],
                        ),
                      ),
                      if (!room.canPinMessages) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            BriskSpacing.sp16,
                            0,
                            BriskSpacing.sp16,
                            BriskSpacing.sp8,
                          ),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: BriskSpacing.sp12,
                              vertical: BriskSpacing.sp8,
                            ),
                            decoration: BoxDecoration(
                              color: colors.surface2,
                              borderRadius: BriskRadius.sm,
                              border: Border.all(
                                color: colors.borderSubtle,
                                width: 1.0,
                              ),
                            ),
                            child: Text(
                              isRtl
                                  ? 'اجازه سنجاق کردن پیام را ندارید'
                                  : "You don't have permission to pin messages",
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: BriskType.caption(
                                isPersian: isRtl,
                                color: colors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                      Divider(height: 1, thickness: 1, color: colors.borderSubtle),
                      Flexible(
                        child: ListenableBuilder(
                          listenable: widget.controller,
                          builder: (_, _) => ListView.separated(
                            shrinkWrap: true,
                            itemCount: pinnedEntries.length,
                            separatorBuilder: (_, _) => Divider(
                              height: 1,
                              thickness: 1,
                              color: colors.borderSubtle,
                            ),
                            itemBuilder: (_, i) {
                              final item = pinnedEntries[i];
                              final m = widget.controller
                                      .findMessageById(room.id, item.id) ??
                                  item.message;
                              if (m == null) {
                                _requestEventLoadIfMissing(room.id, item.id);
                              }
                            final preview = m != null
                                ? (m.body.trim().isNotEmpty
                                    ? m.body.trim()
                                    : (m.mediaFilename ?? s.pinnedMessage))
                                : (isRtl
                                    ? 'پیام سنجاق‌شده'
                                    : 'Pinned message');
                            final sender = m?.senderName ?? '';
                            final timeStr = m != null
                                ? BriskDateFormatter.formatMessageTime(
                                    m.timestamp,
                                    isPersian: isRtl,
                                  )
                                : null;
                            final previewDir = BidiDetector.detect(
                              preview,
                              fallback: s.direction,
                            );
                            return InkWell(
                              onTap: () {
                                Navigator.of(ctx).pop();
                                setState(() => _pinnedIndexByRoom[room.id] = i);
                                _jumpToEventId(item.id);
                              },
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  BriskSpacing.sp16,
                                  BriskSpacing.sp12,
                                  BriskSpacing.sp8,
                                  BriskSpacing.sp12,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (sender.isNotEmpty ||
                                              timeStr != null)
                                            Row(
                                              children: [
                                                if (sender.isNotEmpty)
                                                  Flexible(
                                                    child: Text(
                                                      sender,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: BriskType.caption(
                                                        isPersian: BidiDetector
                                                            .containsRtl(
                                                          sender,
                                                        ),
                                                        color: colors
                                                            .glacierAccent,
                                                        weight: FontWeight.w600,
                                                      ),
                                                    ),
                                                  ),
                                                if (sender.isNotEmpty &&
                                                    timeStr != null)
                                                  Text(
                                                    ' · ',
                                                    style: BriskType.micro(
                                                      color: colors.textMuted,
                                                    ),
                                                  ),
                                                if (timeStr != null)
                                                  Text(
                                                    timeStr,
                                                    style: BriskType.micro(
                                                      isPersian: isRtl,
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
                                            textDirection: previewDir,
                                            style: BriskType.bodyCompact(
                                              isPersian:
                                                  BidiDetector.containsRtl(
                                                preview,
                                              ),
                                              color: colors.textPrimary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    BriskIconButton(
                                      icon: const Icon(LucideIcons.cornerDownRight),
                                      tooltip: isRtl ? 'رفتن به پیام' : 'Jump',
                                      size: BriskSpacing.minTouchTarget,
                                      iconSize: 17,
                                      color: colors.textSecondary,
                                      onPressed: () {
                                        Navigator.of(ctx).pop();
                                        setState(
                                          () => _pinnedIndexByRoom[room.id] = i,
                                        );
                                        _jumpToEventId(item.id);
                                      },
                                    ),
                                    if (room.canPinMessages && m != null)
                                      BriskIconButton(
                                        icon: const Icon(LucideIcons.pinOff),
                                        tooltip: s.unpin,
                                        size: BriskSpacing.minTouchTarget,
                                        iconSize: 17,
                                        color: colors.textSecondary,
                                        onPressed: () {
                                          Navigator.of(ctx).pop();
                                          unawaited(c.togglePin(room, m));
                                        },
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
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
      ),
    );
  }

  Widget? _buildContextMenuInfoHeader(RoomSummary room, ChatMessage msg) {
    final c = widget.controller;
    final isRtl = c.strings.isRtl;
    if (!msg.isOwn || msg.isPinSystemEvent || msg.isPendingLocal) {
      return null;
    }
    final colors = context.briskColors;
    final sentLabel = _formatSentTime(msg.timestamp, isRtl);
    final receipts = msg.readReceipts;

    Widget? seenRow;
    if (receipts.isNotEmpty) {
      if (room.isDirect) {
        final seenTime = _formatReceiptTime(receipts.first, isRtl);
        seenRow = Padding(
          key: const ValueKey('mobile-context-menu-seen-row'),
          padding: const EdgeInsets.fromLTRB(
            BriskSpacing.sp16,
            0,
            BriskSpacing.sp16,
            10,
          ),
          child: Row(
            children: [
              Icon(
                LucideIcons.checkCheck,
                size: 16,
                color: colors.brandPrimary,
              ),
              const SizedBox(width: BriskSpacing.sp8),
              Expanded(
                child: Text(
                  seenTime != null
                      ? (isRtl ? 'دیده‌شده · $seenTime' : 'Seen · $seenTime')
                      : (isRtl ? 'دیده‌شده' : 'Seen'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.caption(
                    isPersian: isRtl,
                    color: colors.textPrimary,
                    weight: FontWeight.w500,
                    tabular: true,
                  ),
                ),
              ),
            ],
          ),
        );
      } else {
        final countStr = BriskDigits.localize('${receipts.length}', isPersian: isRtl);
        final previewReaders = receipts.take(3).toList(growable: false);
        final stackW = 20.0 + (previewReaders.length - 1) * 12.0;
        seenRow = InkWell(
          key: const ValueKey('mobile-context-menu-seen-row'),
          onTap: () {
            MobileHaptics.tap();
            Navigator.of(context).pop();
            unawaited(_showReadReceiptsSheet(receipts, isRtl: isRtl));
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: BriskSpacing.sp16,
                vertical: 6,
              ),
              child: Row(
                children: [
                  Icon(
                    LucideIcons.checkCheck,
                    size: 16,
                    color: colors.brandPrimary,
                  ),
                  const SizedBox(width: BriskSpacing.sp8),
                  Expanded(
                    child: Text(
                      isRtl
                          ? 'دیده‌شده توسط $countStr نفر'
                          : 'Seen by $countStr',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.caption(
                        isPersian: isRtl,
                        color: colors.textPrimary,
                        weight: FontWeight.w500,
                        tabular: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: BriskSpacing.sp8),
                  SizedBox(
                    width: stackW,
                    height: 22,
                    child: Stack(
                      children: [
                        for (var i = 0; i < previewReaders.length; i++)
                          PositionedDirectional(
                            start: i * 12.0,
                            top: 1,
                            child: Container(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: colors.elevated,
                                  width: 1.5,
                                ),
                              ),
                              child: BriskAvatar(
                                initials: BriskAvatarHelper.initialsFor(
                                  previewReaders[i].displayName,
                                ),
                                color: BriskAvatarHelper.toneFor(
                                  previewReaders[i].userId,
                                  colors,
                                ),
                                size: 17,
                                fontSize: 8,
                                imageBytes: c.cachedAvatarBytes(
                                  previewReaders[i].avatarUrl,
                                ),
                                imageKey: previewReaders[i].avatarUrl,
                                imageLoader: previewReaders[i].avatarUrl !=
                                            null &&
                                        previewReaders[i].avatarUrl!.isNotEmpty
                                    ? () => c.getAvatarBytes(
                                          previewReaders[i].avatarUrl!,
                                        )
                                    : null,
                                semanticsLabel: previewReaders[i].displayName,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    LucideIcons.chevronRightDir,
                    size: 14,
                    color: colors.textMuted,
                  ),
                ],
              ),
            ),
          ),
        );
      }
    }

    return Column(
      key: const ValueKey('mobile-context-menu-info-header'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          key: const ValueKey('mobile-context-menu-sent-row'),
          padding: EdgeInsets.fromLTRB(
            BriskSpacing.sp16,
            10,
            BriskSpacing.sp16,
            seenRow != null && room.isDirect ? 6 : (seenRow != null ? 2 : 10),
          ),
          child: Row(
            children: [
              Icon(
                LucideIcons.check,
                size: 15,
                color: colors.textSecondary,
              ),
              const SizedBox(width: BriskSpacing.sp8),
              Expanded(
                child: Text(
                  isRtl ? 'ارسال · $sentLabel' : 'Sent · $sentLabel',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.caption(
                    isPersian: isRtl,
                    color: colors.textSecondary,
                    tabular: true,
                  ),
                ),
              ),
            ],
          ),
        ),
        ?seenRow,
      ],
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
    final isLocalUnsent = msg.isPendingLocal;
    final infoHeader = _buildContextMenuInfoHeader(room, msg);
    final VoidCallback? callBackAction =
        (msg.isCall && widget.callController != null)
            ? () {
                MobileHaptics.tap();
                unawaited(
                  widget.callController!.startCall(
                    targetRoomId: room.id,
                    targetPeerName: room.displayName,
                    video: msg.callVideo ?? false,
                    isGroupCall: !room.isDirect,
                  ),
                );
              }
            : null;

    final actions = <MobileContextAction>[
      if (callBackAction != null)
        MobileContextAction(
          label: s.isRtl ? 'تماس مجدد' : 'Call back',
          icon: (msg.callVideo ?? false)
              ? LucideIcons.video
              : LucideIcons.phone,
          onTap: callBackAction,
        ),
      if (msg.isOwn && msg.deliveryStatus == DeliveryStatus.failed)
        MobileContextAction(
          label: s.retry,
          icon: Icons.refresh_rounded,
          onTap: () => unawaited(_retryFailedMessage(msg)),
        ),
      if (!isLocalUnsent)
        MobileContextAction(
          label: s.reply,
          icon: Icons.reply_rounded,
          onTap: () {
            c.startReply(msg);
            _composerFocus.requestFocus();
          },
        ),
      if (!msg.isCall)
        MobileContextAction(
          label: s.copy,
          icon: Icons.copy_rounded,
          onTap: () {
            final copyText = msg.body.trim().isNotEmpty
                ? msg.body
                : (msg.mediaFilename ?? '');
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
      if (!isLocalUnsent && !msg.isCall && c.isSavedMessagesRoom(room.id))
        MobileContextAction(
          label: s.isRtl ? 'برچسب‌ها' : 'Tags',
          icon: LucideIcons.hash,
          onTap: () => unawaited(_openTagsEditor(msg)),
        ),
      if (!msg.isCall && !c.isSavedMessagesRoom(room.id))
        MobileContextAction(
          label: s.isRtl ? 'ذخیره در پیام‌های ذخیره‌شده' : 'Save to Saved Messages',
          icon: Icons.bookmark_add_outlined,
          onTap: () => _saveMessageToSaved(room, msg),
        ),
      if (!msg.isCall)
        MobileContextAction(
          label: s.forward,
          icon: Icons.shortcut_rounded,
          onTap: () => unawaited(_openForwardDialog(msg)),
        ),
      if (_isSelectableMessage(msg))
        MobileContextAction(
          label: s.isRtl ? 'انتخاب' : 'Select',
          icon: Icons.check_circle_outline_rounded,
          onTap: () => _startSelection(msg),
        ),
      if (!isLocalUnsent && !msg.isCall)
        if (room.canPinMessages)
          MobileContextAction(
            label: room.pinnedEventIds.contains(msg.id) ? s.unpin : s.pin,
            icon: room.pinnedEventIds.contains(msg.id)
                ? Icons.push_pin_rounded
                : Icons.push_pin_outlined,
            onTap: () => unawaited(c.togglePin(room, msg)),
          )
        else
          MobileContextAction(
            label: s.isRtl
                ? 'اجازه سنجاق کردن پیام را ندارید'
                : "You don't have permission to pin messages",
            icon: LucideIcons.pinOff,
            enabled: false,
            onTap: () {},
          ),
      if (!isLocalUnsent && !msg.isCall && msg.isOwn && msg.mediaKind == null)
        MobileContextAction(
          label: s.edit,
          icon: Icons.edit_outlined,
          onTap: () {
            c.startEdit(msg);
            _setComposerText(msg.body);
            _composerFocus.requestFocus();
          },
        ),
      if (!msg.isOwn && !isLocalUnsent && !c.isSavedMessagesRoom(room.id))
        MobileContextAction(
          label: s.isRtl ? 'گزارش پیام' : 'Report message',
          icon: LucideIcons.flag,
          destructive: true,
          onTap: () => unawaited(() async {
            final reported = await showReportMessageDialog(
              context,
              controller: c,
              roomId: room.id,
              message: msg,
            );
            if (reported && mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  behavior: SnackBarBehavior.floating,
                  content: Text(
                    s.isRtl
                        ? 'گزارش برای مدیران سرور ارسال شد'
                        : 'Report sent to server administrators',
                  ),
                ),
              );
            }
          }()),
        ),
      if (c.canDeleteMessage(msg))
        MobileContextAction(
          label: s.delete,
          icon: Icons.delete_outline_rounded,
          destructive: true,
          onTap: () => unawaited(_confirmDeleteMessage(msg)),
        ),
    ];

    final preview = _MobileMessageBubble(
      message: msg,
      showSender: !msg.isOwn && !room.isDirect,
      showAvatar: false,
      senderAvatarUrl: avatarUrl,
      senderAvatarBytes: c.cachedAvatarBytes(avatarUrl),
      senderAvatarLoader: avatarUrl != null && avatarUrl.isNotEmpty
          ? () => c.getAvatarBytes(avatarUrl)
          : null,
      groupedWithPrev: false,
      groupedWithNext: false,
      strings: s,
      fontSize: c.messageFontSize,
      animationsEnabled: false,
      isPinned: room.pinnedEventIds.contains(msg.id),
      repliedMessage: replied,
      mediaLoader: c.getMediaBytes,
      loadRequiredMediaBytes: _loadRequiredMediaBytes,
      voiceMessageService:
          (msg.isVoiceMessage ||
                  msg.mediaKind == 'audio' ||
                  msg.mediaKind == 'voice')
              ? _ensureVoiceService()
              : _activeVoiceService,
      fileOpener: _fileOpener,
      videoControllerFactory: widget.videoControllerFactory,
      accountId: c.session?.userId ?? 'local',
      canEndPoll: msg.isOwn || room.canRedactOthers,
      avatarColorFor: _avatarColorFor,
      formattedTime: BriskDateFormatter.formatMessageTime(
        msg.timestamp,
        isPersian: s.isRtl,
      ),
      isSticker: _isStickerMessage(msg),
      suppressCaption: _shouldSuppressCaption(msg),
      isContextMenuPreview: true,
    );

    final activeReactions = msg.reactions
        .where((r) => r.reactedByMe)
        .map((r) => r.key)
        .toSet();

    unawaited(
      showMobileMessageContextMenu(
        context,
        previewChild: preview,
        infoHeader: infoHeader,
        actions: actions,
        quickReactions: isLocalUnsent ? const <String>[] : _quickReactionEmojis,
        activeReactions: activeReactions,
        onReact: isLocalUnsent
            ? null
            : (emoji) => unawaited(c.reactToMessage(msg, emoji)),
        isOwn: msg.isOwn,
        isRtl: s.isRtl,
        animationsEnabled: c.animationsEnabled,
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
    final selectedMessages = _selectedMsgIds.isEmpty
        ? const <ChatMessage>[]
        : visibleMessages
            .where((m) => _selectedMsgIds.contains(m.id))
            .toList(growable: false);
    final isSelecting = selectedMessages.isNotEmpty;
    final allSelectedDeletable =
        isSelecting && selectedMessages.every(c.canDeleteMessage);

    final activeSearchQuery =
        (_inChatSearchOpen && !isSelecting && !room.isInvite && !isConsoleView)
            ? _inChatSearchQuery.trim()
            : '';
    final searchMatches = activeSearchQuery.isNotEmpty
        ? _computeSearchMatches(visibleMessages, activeSearchQuery)
        : const <ChatMessage>[];
    final clampedSearchIdx = searchMatches.isEmpty
        ? 0
        : _inChatSearchMatchIndex.clamp(0, searchMatches.length - 1);
    final activeSearchMatchId = searchMatches.isNotEmpty
        ? searchMatches[clampedSearchIdx].id
        : null;

    final hasUnavailableKeyMessages =
        !room.isInvite && !isConsoleView && _cachedHasUnavailableKeys;

    final pinnedEntries =
        (!room.isInvite && !isConsoleView && room.pinnedEventIds.isNotEmpty)
            ? [
                for (final id in room.pinnedEventIds.reversed)
                  (id: id, message: c.findMessageById(room.id, id)),
              ]
            : const <({String id, ChatMessage? message})>[];
    final clampedPinIdx = pinnedEntries.isEmpty
        ? 0
        : (_pinnedIndexByRoom[room.id] ?? 0)
            .clamp(0, pinnedEntries.length - 1);
    final currentPin =
        pinnedEntries.isNotEmpty ? pinnedEntries[clampedPinIdx] : null;
    if (currentPin != null && currentPin.message == null) {
      _requestEventLoadIfMissing(room.id, currentPin.id);
    }

    final connectivityBanner = _buildConnectivityBanner(s);
    final unreadElsewhere =
        (c.totalUnreadCount - (c.isMuted(room.id) ? 0 : room.unreadCount))
            .clamp(0, 999);

    final mq = MediaQuery.of(context);
    final screenHeight = mq.size.height;
    final isLandscape = mq.size.width > mq.size.height;
    if (viewInsetsBottom >= 180) {
      if (!isLandscape) {
        _rememberKeyboardHeight(viewInsetsBottom);
      }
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
      child: PopScope(
        canPop: !isSelecting && !_inChatSearchOpen,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            if (isSelecting) {
              _clearSelection();
            } else if (_inChatSearchOpen) {
              _closeInChatSearch();
            }
          }
        },
        child: MobileEdgeSwipeBack(
        onBack: () {
          if (isSelecting) {
            _clearSelection();
          } else if (_inChatSearchOpen) {
            _closeInChatSearch();
          } else {
            widget.onBack();
          }
        },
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
                    if (isSelecting)
                      _buildSelectionHeader(
                        selectedMessages: selectedMessages,
                        canDelete: allSelectedDeletable,
                        s: s,
                        topInset: topInset,
                      )
                    else if (_inChatSearchOpen &&
                        !room.isInvite &&
                        !isConsoleView)
                      _buildInChatSearchHeader(
                        s: s,
                        topInset: topInset,
                        matches: searchMatches,
                        activeIndex: clampedSearchIdx,
                      )
                    else
                      _buildHeader(
                        room: room,
                        s: s,
                        topInset: topInset,
                        unreadElsewhere: unreadElsewhere,
                        isConsoleView: isConsoleView,
                      ),
                    ?connectivityBanner,
                    if (currentPin != null)
                      _PinnedMessageStrip(
                        message: currentPin.message,
                        currentIndex: clampedPinIdx,
                        totalCount: pinnedEntries.length,
                        strings: s,
                        onTap: () => _jumpToEventId(currentPin.id),
                        onStepUp: pinnedEntries.length > 1
                            ? () => setState(() {
                                  final n = pinnedEntries.length;
                                  _pinnedIndexByRoom[room.id] =
                                      (clampedPinIdx - 1 + n) % n;
                                })
                            : null,
                        onStepDown: pinnedEntries.length > 1
                            ? () => setState(() {
                                  final n = pinnedEntries.length;
                                  _pinnedIndexByRoom[room.id] =
                                      (clampedPinIdx + 1) % n;
                                })
                            : null,
                        onOpenList: () => unawaited(
                          _openPinnedMessagesSheet(room, pinnedEntries, s),
                        ),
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
                                      searchQuery: activeSearchQuery.isNotEmpty
                                          ? activeSearchQuery
                                          : null,
                                      activeSearchMatchId: activeSearchMatchId,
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

                                // Floating `@` unread mention FAB + scroll-to-bottom button (zero blur)
                                Builder(
                                  builder: (_) {
                                    final unreadMentionIds =
                                        _computeUnreadMentionIds(
                                      room: room,
                                      messages: visibleMessages,
                                      unreadDivider:
                                          c.unreadDividerForRoom(room.id),
                                    );
                                    return PositionedDirectional(
                                      end: 14,
                                      bottom: 12,
                                      child: RepaintBoundary(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (unreadMentionIds.isNotEmpty) ...[
                                              _MobileUnreadMentionFab(
                                                key: const ValueKey(
                                                  'mobile-unread-mention-fab',
                                                ),
                                                count: unreadMentionIds.length,
                                                isRtl: isRtl,
                                                onTap: () {
                                                  MobileHaptics.tap();
                                                  final targetId =
                                                      unreadMentionIds.first;
                                                  setState(
                                                    () => _visitedMentionIds
                                                        .add(targetId),
                                                  );
                                                  _jumpToEventId(targetId);
                                                },
                                              ),
                                              if (_showScrollToBottom)
                                                const SizedBox(height: 8),
                                            ],
                                            IgnorePointer(
                                              ignoring: !_showScrollToBottom,
                                              child: AnimatedOpacity(
                                                duration: MediaQuery
                                                        .disableAnimationsOf(
                                                            context)
                                                    ? Duration.zero
                                                    : const Duration(
                                                        milliseconds: 160,
                                                      ),
                                                curve: Curves.easeOutCubic,
                                                opacity: _showScrollToBottom
                                                    ? 1.0
                                                    : 0.0,
                                                child: _ScrollToBottomButton(
                                                  unreadCount: room.unreadCount,
                                                  isRtl: isRtl,
                                                  onTap: _scrollToBottom,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                ),
              ),

              if (!room.isInvite &&
                  !isConsoleView &&
                  !c.isSavedMessagesRoom(room.id))
                RepaintBoundary(
                  child: ListenableBuilder(
                    listenable: c.typingNotifier,
                    builder: (context, _) {
                      final typingLabel = c.typingLabelForRoom(room.id);
                      if (typingLabel == null) return const SizedBox.shrink();
                      return _MobileInStreamTypingPill(
                        key: const ValueKey('mobile-instream-typing'),
                        label: typingLabel,
                        isPersian: isRtl,
                        animationsEnabled: c.animationsEnabled,
                      );
                    },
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
      ),
    );
  }

  Widget _buildSelectionHeader({
    required List<ChatMessage> selectedMessages,
    required bool canDelete,
    required AppStrings s,
    required double topInset,
  }) {
    final colors = context.briskColors;
    final isRtl = s.isRtl;
    final countText =
        BriskDigits.localize('${selectedMessages.length}', isPersian: isRtl);

    return Material(
      key: const ValueKey('mobile-selection-bar'),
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
            IconButton(
              key: const ValueKey('mobile-selection-close'),
              tooltip: s.cancel,
              constraints: const BoxConstraints(
                minWidth: BriskSpacing.minTouchTarget,
                minHeight: BriskSpacing.minTouchTarget,
              ),
              icon: Icon(Icons.close_rounded, color: colors.textPrimary),
              onPressed: _clearSelection,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                isRtl ? '$countText انتخاب‌شده' : '$countText selected',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BriskType.sectionTitle(
                  isPersian: isRtl,
                  color: colors.textPrimary,
                ).copyWith(fontSize: 16),
              ),
            ),
            IconButton(
              key: const ValueKey('mobile-selection-copy'),
              tooltip: s.copy,
              constraints: const BoxConstraints(
                minWidth: BriskSpacing.minTouchTarget,
                minHeight: BriskSpacing.minTouchTarget,
              ),
              icon: Icon(Icons.copy_rounded, color: colors.textPrimary),
              onPressed: () => _copySelectedMessages(selectedMessages),
            ),
            IconButton(
              key: const ValueKey('mobile-selection-forward'),
              tooltip: s.forward,
              constraints: const BoxConstraints(
                minWidth: BriskSpacing.minTouchTarget,
                minHeight: BriskSpacing.minTouchTarget,
              ),
              icon: Icon(Icons.shortcut_rounded, color: colors.brandText),
              onPressed: () =>
                  unawaited(_forwardSelectedMessages(selectedMessages)),
            ),
            IconButton(
              key: const ValueKey('mobile-selection-delete'),
              tooltip: s.delete,
              constraints: const BoxConstraints(
                minWidth: BriskSpacing.minTouchTarget,
                minHeight: BriskSpacing.minTouchTarget,
              ),
              icon: Icon(
                Icons.delete_outline_rounded,
                color: canDelete
                    ? colors.statusDangerText
                    : colors.textMuted.withValues(alpha: 0.45),
              ),
              onPressed: canDelete
                  ? () => unawaited(
                        _confirmDeleteSelectedMessages(selectedMessages),
                      )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInChatSearchHeader({
    required AppStrings s,
    required double topInset,
    required List<ChatMessage> matches,
    required int activeIndex,
  }) {
    final colors = context.briskColors;
    final isRtl = s.isRtl;
    final hasQuery = _inChatSearchQuery.trim().isNotEmpty;
    final hasMatches = matches.isNotEmpty;
    final String countLabel;
    if (!hasQuery) {
      countLabel = '';
    } else if (!hasMatches) {
      countLabel = isRtl ? 'نتیجه‌ای یافت نشد' : 'No matches';
    } else {
      countLabel = BriskDigits.localize(
        '${activeIndex + 1} / ${matches.length}',
        isPersian: isRtl,
      );
    }

    return Material(
      key: const ValueKey('mobile-inchat-search-bar'),
      color: colors.surface1,
      child: Container(
        padding: EdgeInsets.fromLTRB(8, topInset + 6, 4, 6),
        constraints: BoxConstraints(minHeight: topInset + _headerContentHeight),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: colors.borderSubtle, width: 1.0),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: BriskSpacing.sp8),
                decoration: BoxDecoration(
                  color: colors.surface2,
                  borderRadius: BriskRadius.md,
                  border: Border.all(color: colors.borderSubtle, width: 1.0),
                ),
                child: Row(
                  children: [
                    Icon(
                      LucideIcons.search,
                      size: 16,
                      color: colors.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        key: const ValueKey('mobile-inchat-search-input'),
                        controller: _searchController,
                        focusNode: _searchFocus,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        textDirection: BidiDetector.detect(
                          _inChatSearchQuery,
                          fallback: s.direction,
                        ),
                        style: BriskType.bodyCompact(
                          isPersian: isRtl ||
                              BidiDetector.containsRtl(_inChatSearchQuery),
                          color: colors.textPrimary,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                          hintText:
                              isRtl ? 'جستجو در گفتگو…' : 'Search in chat…',
                          hintStyle: BriskType.bodyCompact(
                            isPersian: isRtl,
                            color: colors.textMuted,
                          ),
                        ),
                        onSubmitted: (_) {
                          if (matches.isNotEmpty) {
                            _stepInChatSearch(matches, 1);
                          }
                        },
                      ),
                    ),
                    if (countLabel.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        flex: 0,
                        child: Text(
                          countLabel,
                          key: const ValueKey('mobile-search-count'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.micro(
                            isPersian: isRtl,
                            color: hasMatches
                                ? colors.textSecondary
                                : colors.statusDangerText,
                            weight: FontWeight.w600,
                            tabular: true,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: 2),
            BriskIconButton(
              key: const ValueKey('mobile-search-prev'),
              icon: const Icon(LucideIcons.chevronUp),
              tooltip: isRtl ? 'نتیجه قبلی' : 'Previous match',
              size: 36,
              iconSize: 18,
              color: hasMatches
                  ? colors.textPrimary
                  : colors.textMuted.withValues(alpha: 0.4),
              onPressed:
                  hasMatches ? () => _stepInChatSearch(matches, -1) : null,
            ),
            BriskIconButton(
              key: const ValueKey('mobile-search-next'),
              icon: const Icon(LucideIcons.chevronDown),
              tooltip: isRtl ? 'نتیجه بعدی' : 'Next match',
              size: 36,
              iconSize: 18,
              color: hasMatches
                  ? colors.textPrimary
                  : colors.textMuted.withValues(alpha: 0.4),
              onPressed:
                  hasMatches ? () => _stepInChatSearch(matches, 1) : null,
            ),
            BriskIconButton(
              key: const ValueKey('mobile-search-close'),
              icon: const Icon(LucideIcons.x),
              tooltip: isRtl ? 'بستن جستجو' : 'Close search',
              size: 36,
              iconSize: 18,
              color: colors.textSecondary,
              onPressed: _closeInChatSearch,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader({
    required RoomSummary room,
    required AppStrings s,
    required double topInset,
    required int unreadElsewhere,
    bool isConsoleView = false,
  }) {
    final colors = context.briskColors;
    final isRtl = s.isRtl;
    final c = widget.controller;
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
              label: '${room.displayName}, ${_subtitleForRoom(room, isRtl)}',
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
                            ListenableBuilder(
                              listenable: c.typingNotifier,
                              builder: (_, _) {
                                final subtitle = _subtitleForRoom(room, isRtl);
                                final isTyping = c.typingLabelForRoom(
                                      room.id,
                                      shortForm: true,
                                    ) !=
                                    null;
                                return Row(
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
          ),

          // Trailing search + call/info controls
          if (!room.isInvite && !isConsoleView)
            BriskIconButton(
              key: const ValueKey('mobile-chat-search-btn'),
              icon: const Icon(LucideIcons.search),
              tooltip: isRtl ? 'جستجو در گفتگو' : 'Search in chat',
              size: canCall ? 40 : BriskSpacing.minTouchTarget,
              iconSize: 18.5,
              color: colors.textSecondary,
              onPressed: _openInChatSearch,
            ),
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

    // Deduplicate CallHistoryStore entries against any ChatMessage with isCall
    // by callId or same-room ±5s timestamp window (keeping store intact).
    final callMsgIds = <String>{};
    final callMsgTimestamps = <int>[];
    for (final m in msgs) {
      if (!m.isCall) continue;
      final cid = m.callId;
      if (cid != null && cid.isNotEmpty) callMsgIds.add(cid);
      callMsgTimestamps.add(m.timestampMs);
    }
    final dedupedCalls = (callEntries.isEmpty || callMsgTimestamps.isEmpty)
        ? callEntries
        : callEntries.where((ce) {
            if (ce.id.isNotEmpty && callMsgIds.contains(ce.id)) return false;
            for (final ts in callMsgTimestamps) {
              if ((ts - ce.timestampMs).abs() <= 5000) return false;
            }
            return true;
          }).toList(growable: false);

    final List<_MobileTimelineEntry> merged;
    if (dedupedCalls.isEmpty) {
      merged = [
        for (final m in msgs) _MobileTimelineEntry.message(m),
      ];
    } else {
      merged = <_MobileTimelineEntry>[
        for (final m in msgs) _MobileTimelineEntry.message(m),
        for (final ce in dedupedCalls) _MobileTimelineEntry.call(ce),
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
    String? searchQuery,
    String? activeSearchMatchId,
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
    _pruneMobileKeys(entries);
    final unreadDivider = c.unreadDividerForRoom(room.id);
    final isViewportVisible = c.isRoomViewportVisible(room.id);
    final lastEntryId = entries.isNotEmpty ? entries.last.id : '';
    final readSig =
        '${room.id}|${entries.length}|$lastEntryId|${room.unreadCount}|$isViewportVisible';

    if (!c.isLoadingCurrentRoom && entries.isNotEmpty) {
      if (unreadDivider != null && _unreadScrollHandledRoomId != room.id) {
        _scheduleInitialUnreadScroll(
          room.id,
          unreadDivider.firstUnreadEventId,
          entries,
        );
      } else if (isViewportVisible &&
          (_lastObservedViewportVisible == false ||
              (!c.isTimelineScrolledUp(room.id) &&
                  _lastReadCheckSignature != readSig))) {
        _scheduleViewportReadCheck();
      }
    } else if (!c.isLoadingCurrentRoom &&
        entries.isEmpty &&
        isViewportVisible &&
        room.unreadCount > 0 &&
        _lastReadCheckSignature != readSig) {
      _scheduleViewportReadCheck();
    }
    _lastObservedViewportVisible = isViewportVisible;
    _lastReadCheckSignature = readSig;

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
    final members = c.membersForRoom(room.id);
    final isSelecting =
        _selectedMsgIds.isNotEmpty &&
        msgs.any((m) => _selectedMsgIds.contains(m.id));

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
            _scheduleViewportReadCheck();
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
            final showUnreadDivider = unreadDivider != null &&
                entry.message?.id == unreadDivider.firstUnreadEventId;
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
            } else if (entry.message!.isPinSystemEvent) {
              final msg = entry.message!;
              final targetId = msg.systemTargetEventId;
              rowContent = _PinSystemEventPill(
                message: msg,
                isRtl: s.isRtl,
                onTap: (targetId != null && targetId.isNotEmpty)
                    ? () => _jumpToEventId(targetId)
                    : null,
              );
            } else if (entry.message!.isLifecycleNotice) {
              final msg = entry.message!;
              rowContent = _MobileMessageBubble(
                message: msg,
                showSender: false,
                showAvatar: false,
                groupedWithPrev: false,
                groupedWithNext: false,
                strings: s,
                fontSize: c.messageFontSize,
                animationsEnabled: c.animationsEnabled,
                isPinned: false,
                avatarColorFor: _avatarColorFor,
                formattedTime: BriskDateFormatter.formatMessageTime(
                  msg.timestamp,
                  isPersian: s.isRtl,
                ),
                isSticker: false,
                suppressCaption: false,
              );
            } else {
              final msg = entry.message!;
              final prevMsg = prevEntry?.message;
              final nextMsg = nextEntry?.message;
              final groupedWithPrev =
                  prevMsg != null && _shouldGroup(prevMsg, msg);
              final groupedWithNext =
                  nextMsg != null && _shouldGroup(msg, nextMsg);

              final replyTargetId = msg.replyToEventId;
              final replied = replyTargetId != null
                  ? c.findMessageById(room.id, replyTargetId)
                  : null;
              if (replyTargetId != null && replied == null) {
                _requestEventLoadIfMissing(room.id, replyTargetId);
              }
              final avatarUrl = !room.isDirect
                  ? _avatarUrlForMember(members, msg.senderId)
                  : null;
              final isLocalUploading = msg.id.startsWith('local-file-') ||
                  (msg.isPendingLocal && c.uploadProgressFor(msg.id) != null);
              final callBackCb = (msg.isCall && widget.callController != null)
                  ? () {
                      MobileHaptics.tap();
                      unawaited(
                        widget.callController!.startCall(
                          targetRoomId: room.id,
                          targetPeerName: room.displayName,
                          video: msg.callVideo ?? false,
                          isGroupCall: !room.isDirect,
                        ),
                      );
                    }
                  : null;

              final isSelectable = _isSelectableMessage(msg);
              final isSelected =
                  isSelecting && isSelectable && _selectedMsgIds.contains(msg.id);
              final bubbleWidget = MobileSwipeToReply(
                isRtl: s.isRtl,
                enabled: !msg.isPendingLocal && !isSelecting,
                accentColor: colors.brandPrimary,
                onReply: () {
                  c.startReply(msg);
                  _composerFocus.requestFocus();
                },
                child: IgnorePointer(
                  ignoring: isSelecting && isSelectable,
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
                      onTapReplyQuote: replyTargetId != null &&
                              replyTargetId.isNotEmpty
                          ? () => _jumpToEventId(replyTargetId)
                          : null,
                      uploadProgress:
                          isLocalUploading ? c.uploadProgressFor(msg.id) : null,
                      onCancelUpload: isLocalUploading
                          ? () => c.cancelUpload(msg.id)
                          : null,
                      onOpenMedia: (m) =>
                          _openGalleryForMessage(m, galleryMessages),
                      onOpenFile: (m) => unawaited(_openFileAttachment(m)),
                      loadRequiredMediaBytes: _loadRequiredMediaBytes,
                      voiceMessageService:
                          (msg.isVoiceMessage ||
                                  msg.mediaKind == 'audio' ||
                                  msg.mediaKind == 'voice')
                              ? _ensureVoiceService()
                              : _activeVoiceService,
                      fileOpener: _fileOpener,
                      videoControllerFactory: widget.videoControllerFactory,
                      accountId: c.session?.userId ?? 'local',
                      canEndPoll: msg.isOwn || room.canRedactOthers,
                      onVotePoll: (m, optionIds) => unawaited(
                        c.voteInPoll(
                          roomId: room.id,
                          pollStartEventId: m.id,
                          optionIds: optionIds,
                        ),
                      ),
                      onEndPoll: (m, question) => unawaited(
                        c.endPoll(
                          roomId: room.id,
                          pollStartEventId: m.id,
                          fallbackText: s.isRtl
                              ? 'نظرسنجی «$question» پایان یافت.'
                              : 'Poll ended: $question',
                        ),
                      ),
                      onAvatarTap: widget.onOpenUserProfile,
                      onMentionTap: widget.onOpenUserProfile,
                      onOpenDirectChat: (userId) => unawaited(c.createDm(userId)),
                      mapTileProvider: widget.mapTileProvider,
                      onCallBack: callBackCb,
                      onReact: msg.isPendingLocal
                          ? null
                          : (emoji) => unawaited(c.reactToMessage(msg, emoji)),
                      onInspectReaction: msg.isPendingLocal
                          ? null
                          : (reaction) => unawaited(
                                showReactionDetailsSheet(
                                  context,
                                  reactions: msg.reactions,
                                  initialEmoji: reaction.key,
                                  roomMembers: members,
                                  selfUserId: c.session?.userId,
                                  strings: s,
                                  avatarLoader: c.getAvatarBytes,
                                  onToggleReaction: (emoji) =>
                                      unawaited(c.reactToMessage(msg, emoji)),
                                  animationsEnabled: c.animationsEnabled,
                                ),
                              ),
                      onRetryFailed: msg.isOwn &&
                              msg.deliveryStatus == DeliveryStatus.failed
                          ? () => unawaited(_retryFailedMessage(msg))
                          : null,
                      mediaLoader: c.getMediaBytes,
                      avatarColorFor: _avatarColorFor,
                      formattedTime: BriskDateFormatter.formatMessageTime(
                        msg.timestamp,
                        isPersian: s.isRtl,
                      ),
                      isSticker: _isStickerMessage(msg),
                      suppressCaption: _shouldSuppressCaption(msg),
                      searchQuery: searchQuery,
                      isActiveSearchMatch:
                          activeSearchMatchId != null &&
                          activeSearchMatchId == msg.id,
                    ),
                  ),
                ),
              );

              rowContent = BriskJumpHighlight(
                highlighted: _highlightedEventId == msg.id,
                enabled: animate,
                pulseKey: _highlightPulseNonce,
                borderRadius: BriskRadius.md,
                child: BubbleEntrance(
                  enabled: animate && _freshEntryKeys.contains(entry.id),
                  isOwn: msg.isOwn,
                  child: (isSelecting && isSelectable)
                      ? GestureDetector(
                          key: ValueKey('mobile-select-row-${msg.id}'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _toggleSelection(msg),
                          child: Container(
                            decoration: isSelected
                                ? BoxDecoration(
                                    color: colors.surfaceSelected
                                        .withValues(alpha: 0.65),
                                  )
                                : null,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Padding(
                                  padding: const EdgeInsetsDirectional.only(
                                    start: 10,
                                  ),
                                  child: Container(
                                    key: ValueKey('mobile-select-check-${msg.id}'),
                                    width: 22,
                                    height: 22,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: isSelected
                                          ? colors.brandPrimary
                                          : Colors.transparent,
                                      border: Border.all(
                                        color: isSelected
                                            ? colors.brandPrimary
                                            : colors.borderSubtle,
                                        width: 1.8,
                                      ),
                                    ),
                                    child: isSelected
                                        ? Icon(
                                            Icons.check_rounded,
                                            size: 14,
                                            color: colors.brandOnPrimary,
                                          )
                                        : null,
                                  ),
                                ),
                                Expanded(child: bubbleWidget),
                              ],
                            ),
                          ),
                        )
                      : bubbleWidget,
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
                  if (showUnreadDivider)
                    _UnreadMessagesDivider(
                      key: _unreadDividerKey,
                      count: unreadDivider.initialUnreadCount,
                      isRtl: s.isRtl,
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
                  if (isEditing) {
                    c.cancelEdit();
                    _setComposerText(c.draftFor(room.id));
                  } else {
                    c.cancelReply();
                  }
                },
              ),
            ),

          // Main composer row (or active voice recorder bar) with @mention autocomplete
          Builder(
            builder: (context) {
              Widget buildComposerRow() {
                return BriskMentionAutocomplete(
            key: _mentionAutocompleteKey,
            controller: _composerController,
            members: c.membersForRoom(room.id),
            excludeUserId: c.session?.userId,
            strings: s,
            avatarLoader: c.getAvatarBytes,
            onMentionSelected: (_) => _composerFocus.requestFocus(),
            child: ValueListenableBuilder<TextEditingValue>(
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
                    key: const ValueKey('mobile-attach-btn'),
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
                                final mqBtn = MediaQuery.of(context);
                                final isLandscapeBtn =
                                    mqBtn.size.width > mqBtn.size.height;
                                final currentKb = mqBtn.viewInsets.bottom;
                                if (currentKb >= 180) {
                                  if (!isLandscapeBtn) {
                                    _rememberKeyboardHeight(currentKb);
                                  }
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
                        ? !isEditing
                            ? Tooltip(
                                message: s.send,
                                triggerMode: TooltipTriggerMode.manual,
                                child: Semantics(
                                  button: true,
                                  label: s.send,
                                  excludeSemantics: true,
                                  child: GestureDetector(
                                    key: const ValueKey('mobile-btn-send'),
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => unawaited(_sendCurrentText()),
                                    onLongPressStart: (details) => unawaited(
                                      _showMobileSendOptionsMenu(
                                        details.globalPosition,
                                        room,
                                      ),
                                    ),
                                    onSecondaryTapUp: (details) => unawaited(
                                      _showMobileSendOptionsMenu(
                                        details.globalPosition,
                                        room,
                                      ),
                                    ),
                                    child: Container(
                                      width: BriskSpacing.minTouchTarget,
                                      height: BriskSpacing.minTouchTarget,
                                      decoration: BoxDecoration(
                                        color: colors.brandPrimary,
                                        borderRadius: BriskRadius.sm,
                                      ),
                                      alignment: Alignment.center,
                                      child: Icon(
                                        LucideIcons.sendHorizontal,
                                        key: const ValueKey('send-arrow'),
                                        size: 19,
                                        color: colors.brandOnPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            : BriskIconButton(
                                key: const ValueKey('mobile-btn-save'),
                                icon: const Icon(
                                  LucideIcons.check,
                                  key: ValueKey('edit-check'),
                                ),
                                tooltip: s.edit,
                                size: BriskSpacing.minTouchTarget,
                                iconSize: 19,
                                color: colors.brandOnPrimary,
                                backgroundColor: colors.brandPrimary,
                                hoverColor: colors.brandPrimaryHover,
                                onPressed: () => unawaited(_sendCurrentText()),
                              )
                        : GestureDetector(
                            onLongPress: () =>
                                unawaited(_startVoiceRecording(room)),
                            child: BriskIconButton(
                              key: const ValueKey('mobile-btn-mic'),
                              icon: const Icon(LucideIcons.mic),
                              tooltip: s.voiceMessage,
                              size: BriskSpacing.minTouchTarget,
                              iconSize: 20,
                              color: colors.textSecondary,
                              backgroundColor: colors.surface2,
                              onPressed: () =>
                                  unawaited(_startVoiceRecording(room)),
                            ),
                          ),
                  ),
                ],
              );
            },
          ),
          );
              }

              final voiceService = _activeVoiceService;
              if (voiceService == null) {
                return buildComposerRow();
              }
              return ListenableBuilder(
                listenable: voiceService,
                builder: (context, _) {
                  if (voiceService.isRecordingActive) {
                    return LayoutBuilder(
                      builder: (context, constraints) {
                        final available = constraints.maxWidth.isFinite
                            ? constraints.maxWidth
                            : 424.0;
                        final minBarWidth = voiceService.isRecordingLocked
                            ? 480.0
                            : 440.0;
                        final bar = BriskVoiceRecorderBar(
                          key: const ValueKey('mobile-voice-recorder-bar'),
                          service: voiceService,
                          isRtl: s.isRtl,
                          onCancel: () async {
                            await voiceService.cancelRecording();
                          },
                          onSend: _sendRecordedVoiceNote,
                        );
                        if (available >= minBarWidth) {
                          return bar;
                        }
                        return FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: SizedBox(width: minBarWidth, child: bar),
                        );
                      },
                    );
                  }
                  return buildComposerRow();
                },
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
    this.onTapReplyQuote,
    this.uploadProgress,
    this.onCancelUpload,
    this.onOpenMedia,
    this.onOpenFile,
    this.loadRequiredMediaBytes,
    this.voiceMessageService,
    this.fileOpener,
    this.videoControllerFactory,
    this.accountId = 'local',
    this.canEndPoll = false,
    this.onVotePoll,
    this.onEndPoll,
    this.onAvatarTap,
    this.onMentionTap,
    this.onOpenDirectChat,
    this.mapTileProvider,
    this.onCallBack,
    this.onReact,
    this.onInspectReaction,
    this.onRetryFailed,
    this.savedTags = const [],
    this.onTagTap,
    this.mediaLoader,
    this.isContextMenuPreview = false,
    this.searchQuery,
    this.isActiveSearchMatch = false,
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
  final VoidCallback? onTapReplyQuote;
  final double? uploadProgress;
  final VoidCallback? onCancelUpload;
  final void Function(ChatMessage msg)? onOpenMedia;
  final void Function(ChatMessage msg)? onOpenFile;
  final Future<Uint8List> Function(ChatMessage msg)? loadRequiredMediaBytes;
  final VoiceMessageService? voiceMessageService;
  final BriskFileOpener? fileOpener;
  final BriskVideoControllerFactory? videoControllerFactory;
  final String accountId;
  final bool canEndPoll;
  final void Function(ChatMessage msg, List<String> optionIds)? onVotePoll;
  final void Function(ChatMessage msg, String question)? onEndPoll;
  final void Function(String userId)? onAvatarTap;
  final void Function(String mention)? onMentionTap;
  final ValueChanged<String>? onOpenDirectChat;
  final TileProvider? mapTileProvider;
  final VoidCallback? onCallBack;
  final ValueChanged<String>? onReact;
  final void Function(ReactionCount reaction)? onInspectReaction;
  final VoidCallback? onRetryFailed;
  final List<String> savedTags;
  final ValueChanged<String>? onTagTap;
  final Future<Uint8List?> Function(String mediaSourceJson)? mediaLoader;
  final Color Function(String id) avatarColorFor;
  final String formattedTime;
  final bool isSticker;
  final bool suppressCaption;
  final bool isContextMenuPreview;
  final String? searchQuery;
  final bool isActiveSearchMatch;

  static List<double> _normalizeWaveformInts(List<int>? raw) {
    if (raw == null || raw.isEmpty) return const <double>[];
    final scaled = raw
        .map((v) => (v.clamp(0, 1024) / 1024.0).clamp(0.08, 1.0))
        .toList(growable: false);
    return VoiceMessageService.normalizeWaveform(scaled, targetBars: 28);
  }

  static String _inferMimeFromName(String filename, {String fallback = 'application/octet-stream'}) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.mp4') || lower.endsWith('.m4v')) return 'video/mp4';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.mkv')) return 'video/x-matroska';
    if (lower.endsWith('.m4a')) return 'audio/mp4';
    if (lower.endsWith('.ogg') || lower.endsWith('.opus')) return 'audio/ogg';
    if (lower.endsWith('.mp3')) return 'audio/mpeg';
    if (lower.endsWith('.wav')) return 'audio/wav';
    return fallback;
  }

  static String _extFromName(String? filename, {required String fallback}) {
    if (filename == null) return fallback;
    final dot = filename.lastIndexOf('.');
    if (dot < 0 || dot == filename.length - 1) return fallback;
    return filename.substring(dot + 1).toLowerCase();
  }

  static PollState? _parsePollState(ChatMessage msg, {required String selfUserId}) {
    final raw = msg.pollJson?.trim();
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);

      // 1. Standard Brisk Rust-synthesized poll JSON schema.
      final question = (map['question'] as String?)?.trim() ?? '';
      final rawOptions = map['options'];
      if (question.isNotEmpty && rawOptions is List && rawOptions.isNotEmpty) {
        final kind = PollKind.fromWire(map['kind'] as String?);
        final rawMax = map['max_selections'];
        final maxSelections = rawMax is num ? math.max(1, rawMax.toInt()) : 1;
        final endTs = map['end_timestamp_ms'] is num
            ? (map['end_timestamp_ms'] as num).toInt()
            : null;
        final isClosed = (map['ended'] == true) || endTs != null;
        final resultsVisible = kind == PollKind.disclosed || isClosed;

        final myVotes = <String>{};
        final rawMyVotes = map['my_votes'];
        if (rawMyVotes is List) {
          for (final v in rawMyVotes) {
            if (v is String && v.trim().isNotEmpty) {
              myVotes.add(v.trim());
            }
          }
        }

        final options = <PollOption>[];
        final countsById = <String, int>{};
        final uniqueVoters = <String>{};
        var computedTotalVotes = 0;

        for (final entry in rawOptions) {
          if (entry is! Map) continue;
          final oMap = Map<String, dynamic>.from(entry);
          final id = (oMap['id'] as String?)?.trim() ?? '';
          final text = (oMap['text'] as String?)?.trim() ?? '';
          if (id.isEmpty || text.isEmpty) continue;
          options.add(PollOption(id: id, text: text));

          final rawVoters = oMap['voters'];
          var count = oMap['votes'] is num ? (oMap['votes'] as num).toInt() : 0;
          if (rawVoters is List) {
            final voterList = <String>[];
            for (final u in rawVoters) {
              if (u is String && u.trim().isNotEmpty) {
                voterList.add(u.trim());
                uniqueVoters.add(u.trim());
                if (selfUserId.isNotEmpty && u.trim() == selfUserId) {
                  myVotes.add(id);
                }
              }
            }
            if (count == 0 && voterList.isNotEmpty) {
              count = voterList.length;
            }
          }
          countsById[id] = count < 0 ? 0 : count;
          computedTotalVotes += countsById[id]!;
        }
        if (options.isEmpty) return null;

        final rawTotal = map['total_votes'];
        final totalVotes = rawTotal is num
            ? math.max(computedTotalVotes, rawTotal.toInt())
            : computedTotalVotes;
        final totalVoters =
            uniqueVoters.isNotEmpty ? uniqueVoters.length : totalVotes;

        var maxVotes = 0;
        if (resultsVisible) {
          for (final count in countsById.values) {
            if (count > maxVotes) maxVotes = count;
          }
        }

        final start = PollStartContent(
          eventId: msg.id,
          roomId: msg.roomId,
          senderId: msg.senderId,
          timestampMs: msg.timestampMs,
          question: question,
          options: options,
          kind: kind,
          maxSelections: maxSelections,
        );

        final tallies = <PollOptionTally>[
          for (final opt in options)
            () {
              final count = countsById[opt.id] ?? 0;
              final pct =
                  totalVotes == 0 ? 0.0 : (count / totalVotes) * 100.0;
              return PollOptionTally(
                option: opt,
                voteCount: resultsVisible ? count : null,
                percentage: resultsVisible ? pct : null,
                isSelectedBySelf: myVotes.contains(opt.id),
                isWinner:
                    isClosed && resultsVisible && maxVotes > 0 && count == maxVotes,
              );
            }(),
        ];

        return PollState(
          start: start,
          isClosed: isClosed,
          closedAtMs: endTs,
          resultsVisible: resultsVisible,
          totalVoters: totalVoters,
          totalVotes: totalVotes,
          selfSelectedOptionIds: myVotes,
          tallies: tallies,
        );
      }

      // 2. Fallback: raw Matrix MSC3381 m.poll.start JSON content.
      final matrixStart = PollStartContent.fromMatrixJson(
        map,
        eventId: msg.id,
        roomId: msg.roomId,
        senderId: msg.senderId,
        timestampMs: msg.timestampMs,
      );
      if (matrixStart != null) {
        return aggregatePollState(
          matrixStart,
          const <PollVoteEvent>[],
          const <PollEndEvent>[],
          selfUserId: selfUserId,
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static String _deliverySemantics(DeliveryStatus status, bool isRtl) =>
      switch (status) {
        DeliveryStatus.sending => isRtl ? 'در حال ارسال' : 'Sending',
        DeliveryStatus.sent || DeliveryStatus.delivered =>
          isRtl ? 'ارسال شد' : 'Sent',
        DeliveryStatus.read => isRtl ? 'خوانده شد' : 'Read',
        DeliveryStatus.failed => isRtl ? 'ارسال ناموفق' : 'Failed to send',
      };

  static String _formatCallDurationMs(int durationMs, bool isPersian) {
    final totalSeconds = (durationMs / 1000).floor();
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final raw = hours > 0
        ? '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}'
        : '$minutes:${seconds.toString().padLeft(2, '0')}';
    return BriskDigits.localize(raw, isPersian: isPersian);
  }

  Widget _buildCallBubbleSurface({
    required BuildContext context,
    required BriskColors colors,
    required ChatMessage msg,
    required bool isOwn,
    required BorderRadius bubbleRadius,
    required bool effectiveShowSender,
    required Widget metaRow,
  }) {
    final isRtl = strings.isRtl;
    final isVideo = msg.callVideo == true;
    final kind = msg.callKind ?? 'outgoing';
    final isMissed = kind == 'missed' || kind == 'declined';

    final String label = switch (kind) {
      'missed' => isVideo
          ? (isRtl ? 'تماس تصویری بی‌پاسخ' : 'Missed video call')
          : (isRtl ? 'تماس صوتی بی‌پاسخ' : 'Missed voice call'),
      'declined' => isVideo
          ? (isRtl ? 'تماس تصویری رد شده' : 'Declined video call')
          : (isRtl ? 'تماس صوتی رد شده' : 'Declined voice call'),
      'cancelled' => isVideo
          ? (isRtl ? 'تماس تصویری لغو شده' : 'Cancelled video call')
          : (isRtl ? 'تماس صوتی لغو شده' : 'Cancelled voice call'),
      'incoming' => isVideo
          ? (isRtl ? 'تماس تصویری ورودی' : 'Incoming video call')
          : (isRtl ? 'تماس صوتی ورودی' : 'Incoming voice call'),
      _ => isVideo
          ? (isRtl ? 'تماس تصویری خروجی' : 'Outgoing video call')
          : (isRtl ? 'تماس صوتی خروجی' : 'Outgoing voice call'),
    };

    final IconData callIcon = switch (kind) {
      'missed' => Icons.call_missed_rounded,
      'declined' => isOwn
          ? Icons.call_missed_outgoing_rounded
          : Icons.call_missed_rounded,
      'cancelled' => Icons.call_made_rounded,
      'incoming' => isVideo
          ? Icons.video_call_rounded
          : Icons.call_received_rounded,
      _ => isVideo ? Icons.video_call_rounded : Icons.call_made_rounded,
    };

    final durationMs = msg.callDurationMs ?? 0;
    final durationStr =
        durationMs > 0 ? _formatCallDurationMs(durationMs, isRtl) : null;

    final Color titleColor = isMissed
        ? (isOwn ? const Color(0xFFFFD6D9) : colors.statusDangerText)
        : (isOwn ? colors.bubbleOutgoingText : colors.textPrimary);
    final Color iconColor = isMissed
        ? (isOwn ? const Color(0xFFFFD6D9) : colors.statusDangerText)
        : (isOwn ? colors.bubbleOutgoingRead : colors.brandPrimary);
    final Color iconBg = isOwn
        ? colors.bubbleOutgoingQuoteBg
        : (isMissed ? colors.statusDangerSubtle : colors.brandSubtle);
    final Color subtitleColor =
        isOwn ? colors.bubbleOutgoingMeta : colors.textSecondary;

    return Container(
      key: isContextMenuPreview
          ? const ValueKey('mobile-context-menu-preview-bubble')
          : ValueKey('mobile-call-bubble-${msg.id}'),
      padding: const EdgeInsets.symmetric(
        horizontal: BriskSpacing.sp12,
        vertical: BriskSpacing.sp8,
      ),
      decoration: BoxDecoration(
        color: isOwn ? colors.bubbleOutgoing : colors.bubbleIncoming,
        borderRadius: bubbleRadius,
        border: isOwn || isContextMenuPreview
            ? null
            : Border.all(
                color: isMissed
                    ? colors.statusDangerBorder
                    : colors.borderSubtle,
                width: 1.0,
              ),
        boxShadow: isContextMenuPreview
            ? BriskElevation.floating(Theme.of(context).brightness)
            : null,
      ),
      child: Directionality(
        textDirection: strings.direction,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (effectiveShowSender && !isOwn)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: GestureDetector(
                  onTap: onAvatarTap != null
                      ? () => onAvatarTap!(msg.senderId)
                      : null,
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
            if (repliedMessage != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _ReplyQuoteWell(
                  key: ValueKey('mobile-reply-quote-${msg.id}'),
                  replied: repliedMessage!,
                  isOwn: isOwn,
                  fallbackDir: strings.direction,
                  onTap: isContextMenuPreview ? null : onTapReplyQuote,
                ),
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: iconBg,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(callIcon, size: 18, color: iconColor),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.bodyCompact(
                          isPersian: isRtl,
                          color: titleColor,
                          weight: FontWeight.w600,
                        ),
                      ),
                      if (durationStr != null) ...[
                        const SizedBox(height: 1),
                        Text(
                          durationStr,
                          style: BriskType.micro(
                            isPersian: isRtl,
                            color: subtitleColor,
                            tabular: true,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (!isContextMenuPreview && onCallBack != null) ...[
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: ValueKey('mobile-call-callback-${msg.id}'),
                      borderRadius: BriskRadius.full,
                      onTap: onCallBack,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: isOwn
                              ? colors.bubbleOutgoingQuoteBg
                              : colors.surface2,
                          borderRadius: BriskRadius.full,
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
                              isVideo
                                  ? LucideIcons.video
                                  : LucideIcons.phone,
                              size: 12.5,
                              color: isOwn
                                  ? colors.bubbleOutgoingText
                                  : colors.brandPrimary,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              isRtl ? 'تماس مجدد' : 'Call back',
                              style: BriskType.micro(
                                isPersian: isRtl,
                                color: isOwn
                                    ? colors.bubbleOutgoingText
                                    : colors.brandPrimary,
                                weight: FontWeight.w600,
                                tabular: false,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                metaRow,
              ],
            ),
          ],
        ),
      ),
    );
  }

  static List<String> _extractUrlsFromTextBlocks(List<MessageBlock> blocks) {
    final nonCodeParts = <String>[];
    for (final block in blocks) {
      if (block.type != MessageBlockType.text) continue;
      if (!BriskLinkLauncher.mightContainUrl(block.content)) continue;
      if (block.content.contains('`')) {
        for (final span in MarkdownBlocks.splitInlineCode(block.content)) {
          if (!span.isCode && BriskLinkLauncher.mightContainUrl(span.text)) {
            nonCodeParts.add(span.text);
          }
        }
      } else {
        nonCodeParts.add(block.content);
      }
    }
    if (nonCodeParts.isEmpty) return const <String>[];
    return BriskLinkLauncher.extractUrls(nonCodeParts.join('\n'));
  }

  static String? _cleanLocationLabel(String body, String geoUri) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.toLowerCase() == geoUri.trim().toLowerCase()) return null;
    return trimmed;
  }

  Widget _buildLifecycleNotice(BuildContext context, ChatMessage msg) {
    final colors = context.briskColors;
    final isRtl = strings.isRtl;
    final actor = msg.senderName.trim().isNotEmpty
        ? msg.senderName.trim()
        : (isRtl ? 'کاربری' : 'Someone');
    final bodyTrimmed = msg.body.trim();
    final subject = bodyTrimmed.isNotEmpty ? bodyTrimmed : actor;

    final IconData icon;
    final Color iconColor;
    final String text;
    switch (msg.systemEventKind) {
      case 'member_joined':
        icon = LucideIcons.userPlus;
        iconColor = colors.glacierAccent;
        text = isRtl
            ? '$subject به گفتگو پیوست'
            : '$subject joined the room';
      case 'member_left':
        icon = LucideIcons.userMinus;
        iconColor = colors.textMuted;
        text = isRtl
            ? '$subject گفتگو را ترک کرد'
            : '$subject left the room';
      case 'room_renamed':
        icon = LucideIcons.pencil;
        iconColor = colors.glacierAccent;
        text = bodyTrimmed.isNotEmpty
            ? (isRtl
                ? '$actor نام گفتگو را به «$bodyTrimmed» تغییر داد'
                : '$actor renamed the room to "$bodyTrimmed"')
            : (isRtl
                ? '$actor نام گفتگو را تغییر داد'
                : '$actor renamed the room');
      case 'room_avatar_changed':
        icon = LucideIcons.image;
        iconColor = colors.glacierAccent;
        text = isRtl
            ? '$actor تصویر گفتگو را تغییر داد'
            : '$actor changed the room photo';
      case 'room_encryption_enabled':
        icon = LucideIcons.lock;
        iconColor = colors.statusOnline;
        text = isRtl
            ? 'رمزنگاری سرتاسری فعال شد'
            : 'End-to-end encryption enabled';
      default:
        icon = LucideIcons.info;
        iconColor = colors.textMuted;
        text = bodyTrimmed.isNotEmpty ? bodyTrimmed : actor;
    }

    final displayText = BriskDigits.localize(text, isPersian: isRtl);

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: BriskSpacing.sp16,
        vertical: 6,
      ),
      child: Center(
        child: Container(
          key: ValueKey('mobile-lifecycle-notice-${msg.id}'),
          constraints: const BoxConstraints(maxWidth: 320),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: colors.surface2,
            borderRadius: BriskRadius.full,
            border: Border.all(color: colors.borderSubtle, width: 1.0),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 12.5, color: iconColor),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  displayText,
                  textDirection: strings.direction,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: BriskType.micro(
                    isPersian: isRtl || BidiDetector.containsRtl(displayText),
                    color: colors.textSecondary,
                    weight: FontWeight.w500,
                    tabular: false,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final msg = message;
    if (msg.isLifecycleNotice) {
      return _buildLifecycleNotice(context, msg);
    }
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
    final urls = _extractUrlsFromTextBlocks(blocks);
    final isSinglePlainBlock = blocks.length == 1 &&
        blocks.first.type == MessageBlockType.text &&
        urls.isEmpty &&
        msg.mediaKind == null;

    final effectiveGroupedWithPrev =
        isContextMenuPreview ? false : groupedWithPrev;
    final effectiveGroupedWithNext =
        isContextMenuPreview ? false : groupedWithNext;
    final effectiveShowAvatar = isContextMenuPreview ? false : showAvatar;
    final effectiveShowSender =
        isContextMenuPreview ? (!isOwn && (showSender || showAvatar)) : showSender;

    final bubbleRadius = isOwn
        ? BriskRadius.outgoingBubble(
            isFirstInGroup: !effectiveGroupedWithPrev,
            isLastInGroup: !effectiveGroupedWithNext,
          )
        : BriskRadius.incomingBubble(
            isFirstInGroup: !effectiveGroupedWithPrev,
            isLastInGroup: !effectiveGroupedWithNext,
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
          if (msg.isSilent) ...[
            Tooltip(
              message: strings.isRtl ? 'ارسال بی‌صدا' : 'Sent silently',
              child: Icon(
                LucideIcons.bellOff,
                key: ValueKey('mobile-silent-indicator-${msg.id}'),
                size: 11,
                color: metaColor,
              ),
            ),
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

    final pollState = _parsePollState(msg, selfUserId: accountId);
    final locationData = pollState == null && msg.isLocation
        ? GeoLocationData.tryParseGeoUri(
            msg.locationGeoUri!,
            label: _cleanLocationLabel(msg.body, msg.locationGeoUri!),
          )
        : null;
    final contactCard = pollState == null &&
            locationData == null &&
            msg.isContactCard
        ? ContactCardData.fromJsonString(msg.contactCardJson!)
        : null;
    final isStructuredCard =
        pollState != null || locationData != null || contactCard != null;
    final hasFormattedBody = !isStructuredCard &&
        msg.formattedBody != null &&
        msg.formattedBody!.trim().isNotEmpty;
    final isVoiceMsg =
        msg.isVoiceMessage || msg.mediaKind == 'audio' || msg.mediaKind == 'voice';

    final renderableSticker = !isStructuredCard &&
        isSticker &&
        ((msg.mediaSourceJson?.startsWith('file://') ?? false) ||
            mediaLoader != null);
    final jumboEmojis = (!renderableSticker &&
            !isStructuredCard &&
            !hasFormattedBody &&
            !isVoiceMsg &&
            msg.mediaKind == null &&
            msg.body.isNotEmpty)
        ? BriskEmoji.parseEmojiOnly(msg.body)
        : null;
    final hasRenderableImage = msg.mediaKind == 'image' &&
        msg.mediaSourceJson != null &&
        (msg.mediaSourceJson!.startsWith('file://') || mediaLoader != null);
    final isUploading =
        msg.id.startsWith('local-file-') || (msg.isPendingLocal && uploadProgress != null);
    final isMediaOnlyOverlay = suppressCaption && hasRenderableImage;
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
                if (msg.isSilent) ...[
                  Icon(
                    LucideIcons.bellOff,
                    key: ValueKey('mobile-silent-indicator-${msg.id}'),
                    size: 11,
                    color: colors.brandOnPrimary,
                  ),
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
    if (msg.isCall) {
      bubbleSurface = _buildCallBubbleSurface(
        context: context,
        colors: colors,
        msg: msg,
        isOwn: isOwn,
        bubbleRadius: bubbleRadius,
        effectiveShowSender: effectiveShowSender,
        metaRow: metaRow,
      );
    } else if (renderableSticker) {
      bubbleSurface = Column(
        crossAxisAlignment:
            isOwn ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (effectiveShowSender && !isOwn)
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
                key: ValueKey('mobile-reply-quote-${msg.id}'),
                replied: repliedMessage!,
                isOwn: isOwn,
                fallbackDir: strings.direction,
                onTap: isContextMenuPreview ? null : onTapReplyQuote,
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
          if (effectiveShowSender && !isOwn)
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
                key: ValueKey('mobile-reply-quote-${msg.id}'),
                replied: repliedMessage!,
                isOwn: isOwn,
                fallbackDir: strings.direction,
                onTap: isContextMenuPreview ? null : onTapReplyQuote,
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
      final hasHeaderAboveMedia = msg.isForwarded ||
          (effectiveShowSender && !isOwn) ||
          repliedMessage != null;
      final isVisualMedia = msg.mediaKind == 'image' ||
          msg.mediaKind == 'video' ||
          isVoiceMsg;

      bubbleSurface = Container(
        key: isContextMenuPreview
            ? const ValueKey('mobile-context-menu-preview-bubble')
            : null,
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
              : (isOwn || isContextMenuPreview
                  ? null
                  : Border.all(color: colors.borderSubtle, width: 1.0)),
          boxShadow: isContextMenuPreview
              ? BriskElevation.floating(Theme.of(context).brightness)
              : null,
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
            if (effectiveShowSender && !isOwn)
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
                  key: ValueKey('mobile-reply-quote-${msg.id}'),
                  replied: repliedMessage!,
                  isOwn: isOwn,
                  fallbackDir: strings.direction,
                  onTap: isContextMenuPreview ? null : onTapReplyQuote,
                ),
              ),

            // Interactive MSC3381 Poll bubble
            if (pollState != null)
              BriskPollBubble(
                state: pollState,
                isOutgoing: isOwn,
                isPersian: strings.isRtl,
                canEndPoll: canEndPoll,
                onVote: isContextMenuPreview || onVotePoll == null
                    ? null
                    : (optionIds) => onVotePoll!(msg, optionIds),
                onEndPoll: isContextMenuPreview || onEndPoll == null
                    ? null
                    : () => onEndPoll!(msg, pollState.start.question),
              )
            // Location bubble (`m.location`)
            else if (locationData != null)
              BriskLocationBubble(
                key: ValueKey('mobile-location-bubble-${msg.id}'),
                location: locationData,
                isOutgoing: isOwn,
                isPersian: strings.isRtl,
                tileProvider: mapTileProvider,
              )
            // Contact card bubble (`im.brisk.contact`)
            else if (contactCard != null)
              BriskContactCardBubble(
                key: ValueKey('mobile-contact-bubble-${msg.id}'),
                contact: contactCard,
                isOutgoing: isOwn,
                isPersian: strings.isRtl,
                onMessage: isContextMenuPreview ? null : onOpenDirectChat,
              )
            // Media attachment
            else if (hasRenderableImage)
              Stack(
                children: [
                  _MobileImageAttachment(
                    mediaSourceJson: msg.mediaSourceJson!,
                    mediaLoader: mediaLoader,
                    title: msg.senderName,
                    subtitle: formattedTime,
                    mediaWidth: msg.mediaWidth,
                    mediaHeight: msg.mediaHeight,
                    mediaBlurhash: msg.mediaBlurhash,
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
            else if (isVoiceMsg)
              voiceMessageService != null && loadRequiredMediaBytes != null
                  ? BriskVoiceMessageBubble(
                      messageId: msg.id,
                      service: voiceMessageService!,
                      onLoadBytes: () => loadRequiredMediaBytes!(msg),
                      accountId: accountId,
                      roomId: msg.roomId,
                      duration: Duration(milliseconds: msg.mediaDurationMs ?? 0),
                      waveform: _normalizeWaveformInts(msg.voiceWaveform),
                      isOwn: isOwn,
                      isRtl: strings.isRtl,
                      mimeType: _inferMimeFromName(
                        msg.mediaFilename ?? 'voice.m4a',
                        fallback: 'audio/mp4',
                      ),
                      extension: _extFromName(
                        msg.mediaFilename,
                        fallback: 'm4a',
                      ),
                      scrubOnDispose: !isContextMenuPreview,
                    )
                  : _VoiceAttachmentCard(
                      label: msg.mediaFilename ?? strings.voiceMessage,
                      isOwn: isOwn,
                      isPersian: strings.isRtl,
                    )
            else if (msg.mediaKind == 'video')
              LayoutBuilder(
                builder: (context, constraints) {
                  const minVideoWidth = 312.0;
                  final available = constraints.maxWidth.isFinite
                      ? constraints.maxWidth
                      : minVideoWidth;
                  final player = Stack(
                    children: [
                      BriskInlineVideoPlayer(
                        onLoadBytes: loadRequiredMediaBytes != null
                            ? () => loadRequiredMediaBytes!(msg)
                            : () => Future<Uint8List>.error(
                                  StateError('Video loader unavailable'),
                                ),
                        accountId: accountId,
                        roomId: msg.roomId,
                        filename: msg.mediaFilename ?? 'video.mp4',
                        mimeType: _inferMimeFromName(
                          msg.mediaFilename ?? 'video.mp4',
                          fallback: 'video/mp4',
                        ),
                        duration:
                            Duration(milliseconds: msg.mediaDurationMs ?? 0),
                        aspectRatio: (msg.mediaWidth != null &&
                                msg.mediaHeight != null &&
                                msg.mediaWidth! > 0 &&
                                msg.mediaHeight! > 0)
                            ? (msg.mediaWidth! / msg.mediaHeight!)
                            : (16 / 9),
                        blurHashPreviewBytes:
                            _MobileBlurHashCache.decode(msg.mediaBlurhash),
                        isRtl: strings.isRtl,
                        controllerFactory: videoControllerFactory,
                        tempRegistry: fileOpener?.tempRegistry,
                        fileOpener: fileOpener,
                        maxWidth: math.max(available, minVideoWidth),
                        maxHeight: 240,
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
                    ],
                  );
                  if (available >= minVideoWidth) return player;
                  return FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: SizedBox(width: minVideoWidth, child: player),
                  );
                },
              )
            else if (msg.mediaKind != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: ValueKey('mobile-file-attachment-${msg.id}'),
                    borderRadius: BriskRadius.md,
                    onTap: !isContextMenuPreview && onOpenFile != null
                        ? () => onOpenFile!(msg)
                        : null,
                    child: Container(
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
                            Icons.insert_drive_file_rounded,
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
                          if (!isContextMenuPreview && onOpenFile != null) ...[
                            const SizedBox(width: BriskSpacing.sp8),
                            Icon(
                              LucideIcons.externalLink,
                              size: 14,
                              color: isOwn
                                  ? colors.bubbleOutgoingMeta
                                  : colors.textMuted,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // Message body + inline or trailing metadata
            if (isStructuredCard || suppressCaption) ...[
              if (!isMediaOnlyOverlay) ...[
                const SizedBox(height: 4),
                Align(
                  alignment: msgDir == TextDirection.rtl
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  widthFactor: 1.0,
                  child: metaRow,
                ),
              ],
            ] else if (hasFormattedBody) ...[
              BriskRichTextMessage(
                formattedBody: msg.formattedBody,
                fallbackBody: msg.body,
                isOutgoing: isOwn,
                isPersian: isMsgPersian || strings.isRtl,
                fontSize: resolvedBodySize,
                textColor: bodyTextColor,
                linkColor:
                    isOwn ? colors.bubbleOutgoingRead : colors.glacierAccent,
                spoilerKeyPrefix: 'mobile-spoiler-${msg.id}',
              ),
              const SizedBox(height: 4),
              Align(
                alignment: msgDir == TextDirection.rtl
                    ? Alignment.centerLeft
                    : Alignment.centerRight,
                widthFactor: 1.0,
                child: metaRow,
              ),
            ] else if (isSinglePlainBlock)
              Wrap(
                textDirection: msgDir,
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.end,
                spacing: 10,
                runSpacing: 2,
                children: [
                  _MessageTextContent(
                    content: blocks.first.content,
                    direction: msgDir,
                    isPersian: isMsgPersian,
                    textColor: bodyTextColor,
                    fontSize: resolvedBodySize,
                    isOwn: isOwn,
                    onTapMention: onMentionTap,
                    searchQuery: searchQuery,
                    isActiveSearchMatch: isActiveSearchMatch,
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
                    content: block.content,
                    direction: msgDir,
                    isPersian: isMsgPersian,
                    textColor: bodyTextColor,
                    fontSize: resolvedBodySize,
                    isOwn: isOwn,
                    onTapMention: onMentionTap,
                    searchQuery: searchQuery,
                    isActiveSearchMatch: isActiveSearchMatch,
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
          final maxBubbleWidth = isContextMenuPreview
              ? math.min(streamWidth, 340.0)
              : (hasCodeBlock
                  ? math.min(streamWidth * 0.86, 360.0)
                  : math.min(streamWidth * 0.80, 340.0));

          return Padding(
            padding: isContextMenuPreview
                ? EdgeInsets.zero
                : EdgeInsets.only(
                    top: effectiveGroupedWithPrev ? 1.5 : 6.0,
                    bottom: effectiveGroupedWithNext ? 1.5 : 6.0,
                    left: BriskSpacing.sp12,
                    right: BriskSpacing.sp12,
                  ),
            child: Row(
              mainAxisAlignment:
                  isOwn ? MainAxisAlignment.end : MainAxisAlignment.start,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Incoming group avatar (always physically on the left)
                if (effectiveShowAvatar && !isOwn) ...[
                  if (!effectiveGroupedWithNext)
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
                if (isOwn &&
                    honestStatus == DeliveryStatus.failed &&
                    !isContextMenuPreview)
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
                        if (!isContextMenuPreview && msg.reactions.isNotEmpty)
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
                                  ReactionPop(
                                    enabled: animationsEnabled,
                                    trigger:
                                        '${msg.id}:${r.key}:${r.count}:${r.reactedByMe}',
                                    child: Semantics(
                                      button: true,
                                      selected: r.reactedByMe,
                                      label: '${r.key} ${r.count}',
                                      child: RawGestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        gestures: onInspectReaction == null
                                            ? const <Type,
                                                GestureRecognizerFactory>{}
                                            : <Type, GestureRecognizerFactory>{
                                                LongPressGestureRecognizer:
                                                    GestureRecognizerFactoryWithHandlers<
                                                        LongPressGestureRecognizer>(
                                                  () =>
                                                      LongPressGestureRecognizer(
                                                    duration: const Duration(
                                                      milliseconds: 350,
                                                    ),
                                                  ),
                                                  (instance) {
                                                    instance.onLongPress = () {
                                                      MobileHaptics.tap();
                                                      onInspectReaction!(r);
                                                    };
                                                  },
                                                ),
                                              },
                                        child: InkWell(
                                          key: ValueKey(
                                            'mobile-reaction-pill-${msg.id}-${r.key}',
                                          ),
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
                                                  BriskDigits.localize(
                                                    '${r.count}',
                                                    isPersian: strings.isRtl,
                                                  ),
                                                  textDirection:
                                                      strings.direction,
                                                  style: BriskType.micro(
                                                    isPersian: strings.isRtl,
                                                    color: r.reactedByMe
                                                        ? colors.brandText
                                                        : colors.textPrimary,
                                                    weight: FontWeight.w600,
                                                    tabular: true,
                                                  ).copyWith(
                                                    fontSize: 12,
                                                    fontFamilyFallback:
                                                        const <String>[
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
    super.key,
    required this.replied,
    required this.isOwn,
    required this.fallbackDir,
    this.onTap,
  });

  final ChatMessage replied;
  final bool isOwn;
  final TextDirection fallbackDir;
  final VoidCallback? onTap;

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

    final box = Container(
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
    );

    return Directionality(
      textDirection: fallbackDir,
      child: onTap != null
          ? Semantics(
              button: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: box,
              ),
            )
          : box,
    );
  }
}

class _MessageTextContent extends StatefulWidget {
  const _MessageTextContent({
    required this.content,
    required this.direction,
    required this.isPersian,
    required this.textColor,
    required this.fontSize,
    required this.isOwn,
    this.onTapMention,
    this.searchQuery,
    this.isActiveSearchMatch = false,
  });

  final String content;
  final TextDirection direction;
  final bool isPersian;
  final Color textColor;
  final double fontSize;
  final bool isOwn;
  final void Function(String rawMention)? onTapMention;
  final String? searchQuery;
  final bool isActiveSearchMatch;

  @override
  State<_MessageTextContent> createState() => _MessageTextContentState();
}

class _MessageTextContentState extends State<_MessageTextContent> {
  static final RegExp _mentionRegex = RegExp(
    r'(?<![A-Za-z0-9._%+\-/])@([A-Za-z0-9._\-]+(?::[A-Za-z0-9.\-]+(?::\d+)?)?)',
  );

  List<({bool isCode, String text})> _spans = const [];
  List<List<BriskLinkMatch>> _linksPerSpan = const [];
  List<List<TapGestureRecognizer>> _recognizersPerSpan = const [];
  List<List<TapGestureRecognizer>> _mentionRecognizersPerSpan = const [];
  bool _hasCode = false;
  bool _hasMention = false;
  bool _hasLink = false;

  @override
  void initState() {
    super.initState();
    _syncParsedContent();
  }

  @override
  void didUpdateWidget(covariant _MessageTextContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content != widget.content ||
        (oldWidget.onTapMention == null) != (widget.onTapMention == null)) {
      _syncParsedContent();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final group in _recognizersPerSpan) {
      for (final r in group) {
        r.dispose();
      }
    }
    _recognizersPerSpan = const [];
    for (final group in _mentionRecognizersPerSpan) {
      for (final r in group) {
        r.dispose();
      }
    }
    _mentionRecognizersPerSpan = const [];
  }

  List<String> _extractMentionsOutsideLinks(
    String text,
    List<BriskLinkMatch> links,
  ) {
    if (!text.contains('@')) return const <String>[];
    final mentions = <String>[];
    void scanSlice(String slice) {
      if (!slice.contains('@')) return;
      for (final m in _mentionRegex.allMatches(slice)) {
        mentions.add(m.group(0)!);
      }
    }

    if (links.isEmpty) {
      scanSlice(text);
      return mentions;
    }
    var cursor = 0;
    for (final link in links) {
      if (link.start > cursor) {
        scanSlice(text.substring(cursor, link.start));
      }
      cursor = link.end;
    }
    if (cursor < text.length) {
      scanSlice(text.substring(cursor));
    }
    return mentions;
  }

  void _syncParsedContent() {
    _disposeRecognizers();
    final content = widget.content;
    final hasCode = content.contains('`');
    final spans = hasCode
        ? MarkdownBlocks.splitInlineCode(content)
        : <({bool isCode, String text})>[(isCode: false, text: content)];
    final linksPerSpan = <List<BriskLinkMatch>>[];
    final recognizersPerSpan = <List<TapGestureRecognizer>>[];
    final mentionRecognizersPerSpan = <List<TapGestureRecognizer>>[];
    var hasMention = false;
    var hasLink = false;

    for (final span in spans) {
      if (span.isCode) {
        linksPerSpan.add(const <BriskLinkMatch>[]);
        recognizersPerSpan.add(const <TapGestureRecognizer>[]);
        mentionRecognizersPerSpan.add(const <TapGestureRecognizer>[]);
        continue;
      }
      final links = BriskLinkLauncher.findLinkMatches(span.text);
      linksPerSpan.add(links);
      if (links.isNotEmpty) {
        hasLink = true;
        final recs = <TapGestureRecognizer>[];
        for (final match in links) {
          final target = match.normalizedUrl;
          recs.add(
            TapGestureRecognizer()
              ..onTap = () {
                unawaited(BriskLinkLauncher.openExternal(target));
              },
          );
        }
        recognizersPerSpan.add(recs);
      } else {
        recognizersPerSpan.add(const <TapGestureRecognizer>[]);
      }

      final mentions = _extractMentionsOutsideLinks(span.text, links);
      if (mentions.isNotEmpty) {
        hasMention = true;
        if (widget.onTapMention != null) {
          final mRecs = <TapGestureRecognizer>[];
          for (final raw in mentions) {
            mRecs.add(
              TapGestureRecognizer()
                ..onTap = () {
                  widget.onTapMention?.call(raw);
                },
            );
          }
          mentionRecognizersPerSpan.add(mRecs);
        } else {
          mentionRecognizersPerSpan.add(const <TapGestureRecognizer>[]);
        }
      } else {
        mentionRecognizersPerSpan.add(const <TapGestureRecognizer>[]);
      }
    }

    _spans = spans;
    _linksPerSpan = linksPerSpan;
    _recognizersPerSpan = recognizersPerSpan;
    _mentionRecognizersPerSpan = mentionRecognizersPerSpan;
    _hasCode = hasCode;
    _hasMention = hasMention;
    _hasLink = hasLink;
  }

  List<InlineSpan> _buildMentionSpans(
    String text,
    TextStyle baseStyle,
    Color mentionColor,
    TapGestureRecognizer? Function() nextMentionRecognizer,
  ) {
    final matches = text.contains('@')
        ? _mentionRegex.allMatches(text).toList()
        : const <RegExpMatch>[];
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
      final displayText =
          widget.direction == TextDirection.rtl ? '\u2066$raw\u2069' : raw;
      final recognizer = nextMentionRecognizer();
      out.add(
        TextSpan(
          text: displayText,
          style: baseStyle.copyWith(
            color: mentionColor,
            fontWeight: FontWeight.w600,
            decoration: TextDecoration.underline,
            decorationColor: mentionColor.withValues(alpha: 0.45),
          ),
          mouseCursor: recognizer != null ? SystemMouseCursors.click : null,
          recognizer: recognizer,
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

  List<InlineSpan> _buildLinkAndMentionSpans({
    required String text,
    required List<BriskLinkMatch> links,
    required List<TapGestureRecognizer> recognizers,
    required List<TapGestureRecognizer> mentionRecognizers,
    required TextStyle baseStyle,
    required Color accentColor,
  }) {
    var mentionIdx = 0;
    TapGestureRecognizer? nextMentionRecognizer() {
      if (widget.onTapMention == null ||
          mentionIdx >= mentionRecognizers.length) {
        return null;
      }
      return mentionRecognizers[mentionIdx++];
    }

    if (links.isEmpty) {
      return _buildMentionSpans(
        text,
        baseStyle,
        accentColor,
        nextMentionRecognizer,
      );
    }
    final out = <InlineSpan>[];
    var cursor = 0;
    for (var i = 0; i < links.length; i++) {
      final match = links[i];
      if (match.start > cursor) {
        out.addAll(
          _buildMentionSpans(
            text.substring(cursor, match.start),
            baseStyle,
            accentColor,
            nextMentionRecognizer,
          ),
        );
      }
      final displayText = widget.direction == TextDirection.rtl
          ? '\u2066${match.rawText}\u2069'
          : match.rawText;
      out.add(
        TextSpan(
          text: displayText,
          style: baseStyle.copyWith(
            color: accentColor,
            decoration: TextDecoration.underline,
            decorationColor: accentColor.withValues(alpha: 0.65),
          ),
          mouseCursor: SystemMouseCursors.click,
          recognizer: recognizers[i],
        ),
      );
      cursor = match.end;
    }
    if (cursor < text.length) {
      out.addAll(
        _buildMentionSpans(
          text.substring(cursor),
          baseStyle,
          accentColor,
          nextMentionRecognizer,
        ),
      );
    }
    return out;
  }

  List<InlineSpan> _applySearchHighlightToSpans(
    List<InlineSpan> input,
    String query,
    Color highlightBg,
    Color highlightFg,
  ) {
    final qLower = query.toLowerCase();
    if (qLower.isEmpty) return input;
    final out = <InlineSpan>[];
    for (final span in input) {
      if (span is! TextSpan || span.text == null || span.text!.isEmpty) {
        out.add(span);
        continue;
      }
      final text = span.text!;
      final lower = text.toLowerCase();
      var start = 0;
      var hit = lower.indexOf(qLower, start);
      if (hit == -1) {
        out.add(span);
        continue;
      }
      while (hit != -1) {
        if (hit > start) {
          out.add(
            TextSpan(
              text: text.substring(start, hit),
              style: span.style,
              recognizer: span.recognizer,
              mouseCursor: span.mouseCursor,
            ),
          );
        }
        final end = hit + qLower.length;
        out.add(
          TextSpan(
            text: text.substring(hit, end),
            style: (span.style ?? const TextStyle()).copyWith(
              backgroundColor: highlightBg,
              color: highlightFg,
              fontWeight: FontWeight.w700,
            ),
            recognizer: span.recognizer,
            mouseCursor: span.mouseCursor,
          ),
        );
        start = end;
        hit = lower.indexOf(qLower, start);
      }
      if (start < text.length) {
        out.add(
          TextSpan(
            text: text.substring(start),
            style: span.style,
            recognizer: span.recognizer,
            mouseCursor: span.mouseCursor,
          ),
        );
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final baseStyle = BriskType.body(
      isPersian: widget.isPersian,
      color: widget.textColor,
    ).copyWith(fontSize: widget.fontSize);
    final accentColor =
        widget.isOwn ? colors.bubbleOutgoingRead : colors.glacierAccent;
    final activeQuery = widget.searchQuery?.trim() ?? '';
    final hasSearchMatch = activeQuery.isNotEmpty &&
        widget.content.toLowerCase().contains(activeQuery.toLowerCase());

    if (!_hasCode && !_hasMention && !_hasLink && !hasSearchMatch) {
      return BriskEmojiText(
        widget.content,
        enlargeInline: true,
        textDirection: widget.direction,
        textAlign: widget.direction == TextDirection.rtl
            ? TextAlign.right
            : TextAlign.left,
        style: baseStyle,
      );
    }

    final codeBg =
        widget.isOwn ? colors.bubbleOutgoingQuoteBg : colors.incomingQuoteBg;
    final strut = BriskEmoji.containsPotentialEmoji(widget.content)
        ? BriskEmoji.inlineStrutStyle(baseStyle)
        : null;
    final highlightBg = widget.isActiveSearchMatch
        ? const Color(0xFFF59E0B)
        : (colors.isDark
            ? const Color(0x66F59E0B)
            : const Color(0x99FDE047));
    final highlightFg = widget.isActiveSearchMatch
        ? const Color(0xFF0B0E14)
        : widget.textColor;

    final rawChildren = <InlineSpan>[
      for (var i = 0; i < _spans.length; i++)
        if (_spans[i].isCode)
          TextSpan(
            text: ' \u2066${_spans[i].text}\u2069 ',
            style: BriskType.mono(
              fontSize: (widget.fontSize - 1.5).clamp(11.0, 15.0),
              color: widget.textColor,
            ).copyWith(backgroundColor: codeBg),
          )
        else
          ..._buildLinkAndMentionSpans(
            text: _spans[i].text,
            links: _linksPerSpan[i],
            recognizers: _recognizersPerSpan[i],
            mentionRecognizers: _mentionRecognizersPerSpan[i],
            baseStyle: baseStyle,
            accentColor: accentColor,
          ),
    ];
    final children = hasSearchMatch
        ? _applySearchHighlightToSpans(
            rawChildren,
            activeQuery,
            highlightBg,
            highlightFg,
          )
        : rawChildren;

    return Directionality(
      textDirection: widget.direction,
      child: Text.rich(
        TextSpan(
          style: baseStyle,
          children: children,
        ),
        textDirection: widget.direction,
        textAlign: widget.direction == TextDirection.rtl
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
    final uri = BriskLinkLauncher.parseSafeUri(url);
    final host = uri?.host.isNotEmpty == true ? uri!.host : url;
    final bg = isOwn ? colors.bubbleOutgoingQuoteBg : colors.incomingQuoteBg;
    final border =
        isOwn ? colors.bubbleOutgoingQuoteBorder : colors.borderSubtle;
    final fg = isOwn ? colors.bubbleOutgoingRead : colors.brandText;

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: InkWell(
        borderRadius: BriskRadius.sm,
        mouseCursor: SystemMouseCursors.click,
        onTap: () => unawaited(BriskLinkLauncher.openExternal(url)),
        onLongPress: () {
          Clipboard.setData(ClipboardData(text: uri?.toString() ?? url));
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
              const SizedBox(width: 5),
              Icon(
                Icons.open_in_new_rounded,
                size: 12,
                color: fg.withValues(alpha: 0.8),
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

class _MobileBlurHashCache {
  static const int _maxEntries = 64;
  static final Map<String, Uint8List?> _cache = <String, Uint8List?>{};

  static Uint8List? decode(
    String? blurHash, {
    int width = 32,
    int height = 32,
  }) {
    final trimmed = blurHash?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final key = '$trimmed|$width|$height';
    if (_cache.containsKey(key)) return _cache[key];
    final decoded = BriskBlurHashHelper.decodeToPngBytes(
      trimmed,
      width: width,
      height: height,
    );
    if (_cache.length >= _maxEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = decoded;
    return decoded;
  }
}

class _MobileImageAttachment extends StatefulWidget {
  const _MobileImageAttachment({
    required this.mediaSourceJson,
    this.mediaLoader,
    this.title,
    this.subtitle,
    this.mediaWidth,
    this.mediaHeight,
    this.mediaBlurhash,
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
  final int? mediaWidth;
  final int? mediaHeight;
  final String? mediaBlurhash;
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

  double? get _safeAspectRatio {
    if (widget.isSticker) return null;
    final w = widget.mediaWidth;
    final h = widget.mediaHeight;
    if (w == null || h == null || w <= 0 || h <= 0) return null;
    return (w / h).clamp(0.45, 2.4);
  }

  Size _placeholderSize() {
    if (widget.isSticker) return const Size(140, 140);
    final ratio = _safeAspectRatio;
    if (ratio == null) return const Size(220, 140);
    const maxW = 260.0;
    const maxH = 260.0;
    if (ratio >= 1.0) {
      final w = maxW;
      final h = (w / ratio).clamp(90.0, maxH);
      return Size(w, h);
    } else {
      final h = maxH;
      final w = (h * ratio).clamp(110.0, maxW);
      return Size(w, h);
    }
  }

  Widget _wrapImage(Widget image, {required VoidCallback onTap}) {
    final colors = context.briskColors;
    Widget content = image;
    final ratio = _safeAspectRatio;
    if (ratio != null) {
      final box = _placeholderSize();
      content = SizedBox(
        width: box.width,
        height: box.height,
        child: AspectRatio(
          aspectRatio: ratio,
          child: content,
        ),
      );
    }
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

  Widget _buildLoadingPlaceholder() {
    final size = _placeholderSize();
    final blurBytes = _MobileBlurHashCache.decode(widget.mediaBlurhash);
    if (blurBytes != null && blurBytes.isNotEmpty) {
      final preview = ClipRRect(
        borderRadius: BriskRadius.md,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: Image.memory(
            blurBytes,
            key: const ValueKey('mobile-image-blurhash'),
            fit: BoxFit.cover,
            gaplessPlayback: true,
          ),
        ),
      );
      if (widget.isSticker) return preview;
      return Padding(
        padding: EdgeInsets.only(bottom: widget.bottomPadding),
        child: preview,
      );
    }
    final skeleton = BriskSkeletonBlock(
      width: size.width,
      height: size.height,
      borderRadius: BriskRadius.md,
    );
    if (widget.isSticker) return skeleton;
    return Padding(
      padding: EdgeInsets.only(bottom: widget.bottomPadding),
      child: skeleton,
    );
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
          return _buildLoadingPlaceholder();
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
    required this.currentIndex,
    required this.totalCount,
    required this.strings,
    required this.onTap,
    required this.onOpenList,
    this.onStepUp,
    this.onStepDown,
  });

  final ChatMessage? message;
  final int currentIndex;
  final int totalCount;
  final AppStrings strings;
  final VoidCallback onTap;
  final VoidCallback onOpenList;
  final VoidCallback? onStepUp;
  final VoidCallback? onStepDown;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final isRtl = strings.isRtl;
    final msg = message;
    final preview = msg != null
        ? (msg.body.trim().isNotEmpty
            ? msg.body.trim()
            : (msg.mediaFilename ?? strings.pinnedMessage))
        : (isRtl
            ? 'برای مشاهده پیام سنجاق‌شده لمس کنید'
            : 'Tap to view pinned message');
    final previewDir =
        BidiDetector.detect(preview, fallback: strings.direction);

    final title = totalCount > 1
        ? (isRtl
            ? '${strings.pinnedMessage} · ${BriskDigits.localize('${currentIndex + 1}', isPersian: true)} از ${BriskDigits.localize('$totalCount', isPersian: true)}'
            : '${strings.pinnedMessage} · ${currentIndex + 1} / $totalCount')
        : strings.pinnedMessage;

    final segments = totalCount.clamp(1, 5);
    final activeSeg = totalCount <= 5
        ? currentIndex.clamp(0, segments - 1)
        : ((currentIndex / math.max(1, totalCount - 1)) * (segments - 1))
            .round()
            .clamp(0, segments - 1);

    return Material(
      color: colors.surface1,
      child: Container(
        key: const ValueKey('mobile-pinned-strip'),
        constraints: const BoxConstraints(minHeight: BriskSpacing.minTouchTarget),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: colors.borderSubtle, width: 1.0),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(
                    BriskSpacing.sp12,
                    BriskSpacing.sp8,
                    BriskSpacing.sp8,
                    BriskSpacing.sp8,
                  ),
                  child: Row(
                    children: [
                      // Vertical segmented indicator
                      SizedBox(
                        width: 3,
                        height: 30,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (var i = 0; i < segments; i++) ...[
                              if (i > 0) const SizedBox(height: 2),
                              Expanded(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: i == activeSeg
                                        ? colors.brandPrimary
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
                      BriskPinIndicator(
                        size: 13,
                        color: colors.glacierAccent,
                        semanticsLabel: strings.pinnedMessage,
                      ),
                      const SizedBox(width: BriskSpacing.sp8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BriskType.micro(
                                isPersian: isRtl,
                                color: colors.glacierAccent,
                                weight: FontWeight.w600,
                                tabular: true,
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
            ),
            if (totalCount > 1) ...[
              BriskIconButton(
                key: const ValueKey('pinned-strip-prev'),
                icon: const Icon(LucideIcons.chevronUp),
                tooltip: isRtl ? 'سنجاق قبلی' : 'Previous pinned',
                size: 40,
                iconSize: 18,
                color: colors.textSecondary,
                onPressed: onStepUp,
              ),
              BriskIconButton(
                key: const ValueKey('pinned-strip-next'),
                icon: const Icon(LucideIcons.chevronDown),
                tooltip: isRtl ? 'سنجاق بعدی' : 'Next pinned',
                size: 40,
                iconSize: 18,
                color: colors.textSecondary,
                onPressed: onStepDown,
              ),
            ],
            BriskIconButton(
              key: const ValueKey('pinned-strip-list'),
              icon: const Icon(LucideIcons.list),
              tooltip: isRtl ? 'همه پیام‌های سنجاق‌شده' : 'All pinned messages',
              size: 40,
              iconSize: 17,
              color: colors.textSecondary,
              onPressed: onOpenList,
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}

/// Centered divider line + tonal pill shown above the first unread message.
class _UnreadMessagesDivider extends StatelessWidget {
  const _UnreadMessagesDivider({
    super.key,
    required this.count,
    required this.isRtl,
  });

  final int count;
  final bool isRtl;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final label = isRtl ? 'پیام‌های خوانده‌نشده' : 'Unread messages';
    final countStr =
        count > 0 ? BriskDigits.localize('$count', isPersian: isRtl) : null;

    return Padding(
      key: const ValueKey('unread-messages-divider'),
      padding: const EdgeInsets.symmetric(
        horizontal: BriskSpacing.sp16,
        vertical: 10,
      ),
      child: Row(
        children: [
          Expanded(
            child: Divider(
              height: 1,
              thickness: 1,
              color: colors.borderSelected,
            ),
          ),
          const SizedBox(width: BriskSpacing.sp8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: colors.brandSubtle,
              borderRadius: BriskRadius.full,
              border: Border.all(color: colors.borderSelected, width: 1.0),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: BriskType.micro(
                    isPersian: isRtl,
                    color: colors.brandText,
                    weight: FontWeight.w600,
                    tabular: false,
                  ),
                ),
                if (countStr != null) ...[
                  const SizedBox(width: 6),
                  Text(
                    '· $countStr',
                    style: BriskType.micro(
                      isPersian: isRtl,
                      color: colors.brandText,
                      weight: FontWeight.w600,
                      tabular: true,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: BriskSpacing.sp8),
          Expanded(
            child: Divider(
              height: 1,
              thickness: 1,
              color: colors.borderSelected,
            ),
          ),
        ],
      ),
    );
  }
}

/// Quiet centered timeline pill for pin/unpin/update system events.
class _PinSystemEventPill extends StatelessWidget {
  const _PinSystemEventPill({
    required this.message,
    required this.isRtl,
    this.onTap,
  });

  final ChatMessage message;
  final bool isRtl;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    final actor = message.senderName.trim().isNotEmpty
        ? message.senderName.trim()
        : (isRtl ? 'کاربر' : 'Someone');
    final text = switch (message.systemEventKind) {
      'pinned_added' => isRtl
          ? '$actor پیامی را سنجاق کرد'
          : '$actor pinned a message',
      'pinned_removed' => isRtl
          ? '$actor سنجاق پیامی را برداشت'
          : '$actor unpinned a message',
      _ => isRtl
          ? '$actor پیام‌های سنجاق‌شده را به‌روز کرد'
          : '$actor updated pinned messages',
    };

    final pill = Container(
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: colors.surface2,
        borderRadius: BriskRadius.full,
        border: Border.all(color: colors.borderSubtle, width: 1.0),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            message.systemEventKind == 'pinned_removed'
                ? LucideIcons.pinOff
                : LucideIcons.pin,
            size: 13,
            color: colors.glacierAccent,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: BriskType.micro(
                isPersian: isRtl || BidiDetector.containsRtl(actor),
                color: colors.textSecondary,
                weight: FontWeight.w500,
                tabular: false,
              ),
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 4),
            Icon(
              LucideIcons.chevronRightDir,
              size: 12,
              color: colors.textMuted,
            ),
          ],
        ],
      ),
    );

    return Padding(
      key: ValueKey('pin-system-event-${message.id}'),
      padding: const EdgeInsets.symmetric(
        horizontal: BriskSpacing.sp16,
        vertical: 6,
      ),
      child: Center(
        child: onTap != null
            ? Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BriskRadius.full,
                  onTap: onTap,
                  child: pill,
                ),
              )
            : pill,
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
    final colors = context.briskColors;
    final timeStr = BriskDateFormatter.formatMessageTime(
      DateTime.fromMillisecondsSinceEpoch(entry.timestampMs),
      isPersian: isRtl,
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
            ? '$kindText · ${_formatDuration(entry.durationSeconds, isPersian: isRtl)}'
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
    super.key,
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

/// In-stream typing pill aligned with incoming bubbles at the bottom of the
/// mobile timeline. Respects OS Reduce Motion and `animationsEnabled`.
class _MobileInStreamTypingPill extends StatelessWidget {
  const _MobileInStreamTypingPill({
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

    return Container(
      color: c.canvas,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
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

/// Floating `@` unread mention FAB placed above the mobile scroll-to-bottom button.
class _MobileUnreadMentionFab extends StatelessWidget {
  const _MobileUnreadMentionFab({
    super.key,
    required this.count,
    required this.isRtl,
    required this.onTap,
  });

  final int count;
  final bool isRtl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final countText = BriskDigits.localize(
      count > 99 ? '99+' : '$count',
      isPersian: isRtl,
    );
    final label = isRtl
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
                  width: BriskSpacing.minTouchTarget,
                  height: BriskSpacing.minTouchTarget,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: BriskElevation.floating(brightness),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    LucideIcons.atSign,
                    size: 19,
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
                    horizontal: 6,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: c.brandPrimary,
                    borderRadius: BriskRadius.full,
                  ),
                  child: Text(
                    countText,
                    style: BriskType.micro(
                      isPersian: isRtl,
                      color: c.brandOnPrimary,
                      weight: FontWeight.w700,
                      tabular: true,
                    ).copyWith(fontSize: 10.5, height: 1.1),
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

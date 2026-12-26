import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../core/admin_response_parser.dart';
import '../../core/localization.dart';
import '../../core/text_direction.dart';
import '../../core/theme.dart';
import '../../core/wallpapers.dart';
import '../../services/call_controller.dart';
import '../../services/call_history_store.dart';
import '../../services/models.dart';
import '../../services/presence_store.dart';
import '../../state/app_controller.dart';
import '../admin_console_view.dart';
import '../message_bubble.dart';
import '../widgets/brisk_confirm_dialog.dart';
import '../widgets/brisk_icons.dart';
import '../widgets/brisk_toast.dart';
import '../widgets/forward_message_dialog.dart';
import '../widgets/media_lightbox.dart';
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

  static final DateFormat _monthDayFmt = DateFormat('MMMM d');
  static final DateFormat _monthDayYearFmt = DateFormat('MMMM d, y');
  static final DateFormat _timeFmt = DateFormat('HH:mm');

  final ScrollController _scrollController = ScrollController();
  final TextEditingController _composerController = TextEditingController();
  final FocusNode _composerFocus = FocusNode();
  final GlobalKey _viewportKey = GlobalKey();
  final GlobalKey _composerAreaKey = GlobalKey();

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
  double _measuredComposerHeight = 68.0;
  bool _inviteBusy = false;
  bool _showScrollToBottom = false;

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
    widget.controller.addListener(_onControllerChanged);
    _syncRoomAndDraft(initial: true);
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
    if (_lastReportedRoomId != null && _lastReportedScrolledUp == true) {
      widget.controller.setTimelineScrolledUp(_lastReportedRoomId!, false);
    }
    widget.controller.removeListener(_onControllerChanged);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _composerController.removeListener(_onComposerTextChanged);
    _composerController.dispose();
    _composerFocus.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final c = widget.controller;
    final currentRoomId = c.selectedRoomId;
    if (currentRoomId != _activeRoomId) {
      _syncRoomAndDraft(initial: false);
    } else {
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
    if (!initial && _lastReportedRoomId != null && _lastReportedRoomId != nextRoomId) {
      c.setTimelineScrolledUp(_lastReportedRoomId!, false);
      _lastReportedScrolledUp = false;
    }
    _activeRoomId = nextRoomId;
    _lastReportedRoomId = nextRoomId;
    _lastEditingEventId = c.editingMessage?.id;
    _dateSepKeys.clear();
    _itemKeys.clear();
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

    if (nextRoomId != null) {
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
      final hadNewline = _composerText.contains('\n');
      final hasNewline = text.contains('\n');
      final wasEmpty = _composerText.trim().isEmpty;
      final isEmpty = text.trim().isEmpty;
      _composerText = text;
      final c = widget.controller;
      final roomId = c.selectedRoomId;
      if (roomId != null && c.editingMessage == null) {
        c.updateDraft(roomId, text);
      }
      if (hadNewline != hasNewline || wasEmpty != isEmpty || text.length > 40) {
        _measureComposerArea();
      }
    }
  }

  void _measureComposerArea() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final obj = _composerAreaKey.currentContext?.findRenderObject();
      if (obj is RenderBox && obj.hasSize) {
        final h = obj.size.height;
        if ((h - _measuredComposerHeight).abs() > 1.0) {
          setState(() => _measuredComposerHeight = h);
        }
      }
    });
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

  void _updateStickyDate({
    required double topOverlayHeight,
    required bool fromScrollActivity,
  }) {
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
    if (viewportObj is! RenderBox || !viewportObj.hasSize || !viewportObj.attached) {
      return;
    }
    final bandTop = viewportObj.localToGlobal(Offset.zero).dy + topOverlayHeight;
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
    }

    if (topVisibleIdx == null) return;
    _lastTopVisibleIdx = topVisibleIdx;

    final topEntry = entries[topVisibleIdx];
    final nextLabel =
        _formatDateHeader(topEntry.timestamp, widget.controller.strings.isRtl);

    final inlineSepAtTop =
        topSepTopRelative != null && topSepTopRelative >= -4.0 && topSepTopRelative < 46.0;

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

  double _currentTopOverlayHeight(BuildContext context, RoomSummary room) {
    final topInset = MediaQuery.paddingOf(context).top;
    final showAdminBar = room.isAdminRoom && !room.isInvite;
    final showThreadBar = showAdminBar && !widget.controller.adminConsoleMode;
    return topInset +
        _headerContentHeight +
        (showAdminBar ? _adminToggleBarHeight : 0.0) +
        (showThreadBar ? _adminToggleBarHeight : 0.0);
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
          pos.pixels >= pos.maxScrollExtent - 80) {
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
        _updateStickyDate(
          topOverlayHeight: _currentTopOverlayHeight(context, room),
          fromScrollActivity: true,
        );
        if (!_isActivelyDragging) {
          _scheduleStickyHide();
        }
      }
    }
  }

  void _scrollToBottom() {
    if (!_scrollController.hasClients) return;
    final animate = widget.controller.animationsEnabled;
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
    final isBotThread =
        room != null && room.isAdminRoom && (_adminBotThreadByRoom[room.id] ?? c.adminBotThread);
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
    final p = context.palette;
    final s = widget.controller.strings;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      builder: (ctx) => Directionality(
        textDirection: s.direction,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 0, 12, math.max(12.0, bottomInset + 6)),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
              child: Container(
                decoration: BoxDecoration(
                  color: (isDark ? p.surfaceElevated : Colors.white)
                      .withValues(alpha: isDark ? 0.88 : 0.92),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.12)
                        : Colors.black.withValues(alpha: 0.08),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 8),
                    Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: p.mutedText.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 10),
                    _AttachmentSheetRow(
                      icon: Icons.photo_library_rounded,
                      iconColor: p.accent,
                      title: s.isRtl ? 'عکس یا ویدیو' : 'Photo / Video',
                      subtitle: s.isRtl
                          ? 'انتخاب تصویر یا ویدیو از دستگاه'
                          : 'Share images or videos',
                      onTap: () {
                        Navigator.of(ctx).pop();
                        unawaited(_pickAttachment(mediaOnly: true));
                      },
                    ),
                    Divider(
                      height: 1,
                      indent: 64,
                      endIndent: 16,
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.06),
                    ),
                    _AttachmentSheetRow(
                      icon: Icons.insert_drive_file_rounded,
                      iconColor: const Color(0xFF6B7FF2),
                      title: s.isRtl ? 'فایل' : 'File',
                      subtitle: s.isRtl
                          ? 'ارسال سند یا هر نوع فایل'
                          : 'Send documents or any file',
                      onTap: () {
                        Navigator.of(ctx).pop();
                        unawaited(_pickAttachment(mediaOnly: false));
                      },
                    ),
                    const SizedBox(height: 10),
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

  void _saveMessageToSaved(RoomSummary room, ChatMessage msg) {
    final c = widget.controller;
    final text = msg.body.trim().isNotEmpty ? msg.body : (msg.mediaFilename ?? '');
    c.savedMessagesStore.addForwarded(
      text: text,
      sourceRoom: room.displayName,
      sourceSender: msg.senderName,
    );
    BriskToast.show(
      context,
      message: c.strings.isRtl
          ? 'در پیام‌های ذخیره‌شده قرار گرفت'
          : 'Saved to Saved Messages',
      kind: BriskToastKind.success,
      top: true,
    );
  }

  void _openGalleryForMessage(ChatMessage msg, List<ChatMessage> galleryMessages) {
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

      final caption = MessageBubble.shouldSuppressCaption(m) ? null : m.body.trim();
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
    final isLocalUnsent = msg.id.startsWith('local-');

    final actions = <MobileContextAction>[
      if (!isLocalUnsent)
        MobileContextAction(
          label: s.reply,
          icon: Icons.reply_rounded,
          onTap: () {
            c.startReply(msg);
            _composerFocus.requestFocus();
          },
        ),
      MobileContextAction(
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
      MobileContextAction(
        label: s.isRtl ? 'ذخیره در پیام‌های ذخیره‌شده' : 'Save to Saved Messages',
        icon: Icons.bookmark_add_outlined,
        onTap: () => _saveMessageToSaved(room, msg),
      ),
      MobileContextAction(
        label: s.forward,
        icon: Icons.shortcut_rounded,
        onTap: () => unawaited(_openForwardDialog(msg)),
      ),
      if (!isLocalUnsent)
        MobileContextAction(
          label: room.pinnedEventIds.contains(msg.id) ? s.unpin : s.pin,
          icon: room.pinnedEventIds.contains(msg.id)
              ? Icons.push_pin_rounded
              : Icons.push_pin_outlined,
          onTap: () => unawaited(c.togglePin(room, msg)),
        ),
      if (!isLocalUnsent && msg.isOwn && msg.mediaKind == null)
        MobileContextAction(
          label: s.edit,
          icon: Icons.edit_outlined,
          onTap: () {
            c.startEdit(msg);
            _setComposerText(msg.body);
            _composerFocus.requestFocus();
          },
        ),
      if (msg.isOwn)
        MobileContextAction(
          label: s.delete,
          icon: Icons.delete_outline_rounded,
          destructive: true,
          onTap: () => unawaited(_confirmDeleteMessage(msg)),
        ),
    ];

    final preview = MessageBubble(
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
      bubbleRadius: c.bubbleRadius,
      animationsEnabled: false,
      isPinned: room.pinnedEventIds.contains(msg.id),
      repliedMessage: replied,
      mediaLoader: c.getMediaBytes,
      mentionResolver: c.resolveMentionPreview,
    );

    showMobileMessageContextMenu(
      context,
      previewChild: preview,
      quickReactions: isLocalUnsent ? const [] : _quickReactionEmojis,
      onReact: isLocalUnsent
          ? null
          : (emoji) {
              unawaited(c.reactToMessage(msg, emoji));
            },
      actions: actions,
      isRtl: s.isRtl,
      animationsEnabled: c.animationsEnabled,
    );
  }

  String _subtitleForRoom(RoomSummary room, bool isRtl) {
    final c = widget.controller;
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
          return formatLastSeen(info, isRtl: isRtl);
        }
      }
      return room.isEncrypted
          ? (isRtl ? 'گفتگوی رمزنگاری‌شده' : 'encrypted chat')
          : (isRtl ? 'گفتگوی شخصی' : 'direct chat');
    }
    return isRtl
        ? '${room.memberCount} عضو'
        : '${room.memberCount} ${room.memberCount == 1 ? 'member' : 'members'}';
  }

  bool _isPeerOnline(RoomSummary room) {
    if (!room.isDirect) return false;
    final peerId = widget.controller.directPeerUserId(room);
    if (peerId == null) return false;
    return widget.controller.presenceStore.profileFor(peerId)?.isOnline ?? false;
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

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final isRtl = s.isRtl;
    final p = context.palette;
    final room = c.selectedRoom;

    if (room == null) {
      return MobileEdgeSwipeBack(
        onBack: widget.onBack,
        isRtl: isRtl,
        child: Scaffold(
          backgroundColor: p.chatBg,
          body: Center(
            child: Text(
              s.selectChat,
              style: TextStyle(color: p.mutedText, fontSize: 15),
            ),
          ),
        ),
      );
    }

    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final topInset = MediaQuery.paddingOf(context).top;
    final headerHeight = topInset + _headerContentHeight;
    final showAdminBar = room.isAdminRoom && !room.isInvite;
    final isConsoleView = showAdminBar && c.adminConsoleMode;
    final showThreadBar = showAdminBar && !isConsoleView;
    final isBotThread =
        room.isAdminRoom && (_adminBotThreadByRoom[room.id] ?? c.adminBotThread);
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

    if (room.isAdminRoom && !isConsoleView && isBotThread && botMessages.isNotEmpty) {
      c.markBotThreadSeen(room.id, botMessages.last.timestampMs);
    }
    final seenBotTs = c.lastSeenBotTsForRoom(room.id);
    final unreadBotCount = room.isAdminRoom && !(!isConsoleView && isBotThread)
        ? botMessages.where((m) => m.timestampMs > seenBotTs && !m.isOwn).length
        : 0;

    final visibleMessages = room.isAdminRoom
        ? (isBotThread ? botMessages : humanAdminMessages)
        : allRoomMessages;

    final hasUnavailableKeyMessages = !room.isInvite &&
        !isConsoleView &&
        _cachedHasUnavailableKeys;
    final restoreBannerReserve = hasUnavailableKeyMessages ? 54.0 : 0.0;

    final topOverlayHeight = headerHeight +
        (showAdminBar ? _adminToggleBarHeight : 0.0) +
        (showThreadBar ? _adminToggleBarHeight : 0.0);

    final effectiveBottomInset = viewInsetsBottom > 0 ? viewInsetsBottom : 0.0;
    final composerBottomPadding = viewInsetsBottom > 0 ? 6.0 : math.max(8.0, safeBottom);

    if (!room.isInvite && !isConsoleView) {
      _measureComposerArea();
    }

    final unreadElsewhere =
        (c.totalUnreadCount - (c.isMuted(room.id) ? 0 : room.unreadCount)).clamp(0, 999);

    return Directionality(
      textDirection: s.direction,
      child: MobileEdgeSwipeBack(
        onBack: widget.onBack,
        isRtl: isRtl,
        child: Scaffold(
          backgroundColor: p.chatBg,
          resizeToAvoidBottomInset: false,
          body: Stack(
            children: [
              // 1. Wallpaper + main content area
              Positioned.fill(
                child: ChatWallpaperLayer(
                  wallpaper: c.wallpaper,
                  baseColor: p.chatBg,
                  accent: p.accent,
                  child: room.isInvite
                      ? _buildInviteBody(
                          room: room,
                          s: s,
                          topOffset: topOverlayHeight,
                          bottomOffset: safeBottom,
                        )
                      : isConsoleView
                          ? Padding(
                              padding: EdgeInsets.only(
                                top: topOverlayHeight,
                                bottom: effectiveBottomInset > 0
                                    ? effectiveBottomInset
                                    : safeBottom,
                              ),
                              child: AdminConsoleView(
                                serverName: serverName,
                                messages: allRoomMessages,
                                strings: s,
                                onSendCommand: (cmd) => c.sendMessage(cmd),
                                onOpenChat: () => c.setAdminConsoleMode(false),
                                animationsEnabled: c.animationsEnabled,
                              ),
                            )
                          : ListenableBuilder(
                              listenable: c.callHistoryStore,
                              builder: (context, _) => _buildTimelineBody(
                                room: room,
                                msgs: visibleMessages,
                                callEntries: (room.isAdminRoom || room.isInvite)
                                    ? const <CallHistoryEntry>[]
                                    : c.callHistoryStore.entriesForRoom(room.id),
                                s: s,
                                topOverlayHeight: topOverlayHeight + restoreBannerReserve,
                                bottomOverlayHeight:
                                    _measuredComposerHeight + effectiveBottomInset,
                              ),
                            ),
                ),
              ),

              // 2. Floating sticky date pill
              if (!room.isInvite && !isConsoleView && _stickyDateLabel != null)
                Positioned(
                  top: topOverlayHeight + restoreBannerReserve + 10.0,
                  left: 0,
                  right: 0,
                  child: RepaintBoundary(
                    child: IgnorePointer(
                      child: Center(
                        child: Transform.translate(
                          offset: Offset(0, _stickyPushOffset),
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutCubic,
                            opacity: _stickyDateVisible ? 1.0 : 0.0,
                            child: AnimatedSlide(
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                              offset: _stickyDateVisible ? Offset.zero : const Offset(0, -0.25),
                              child: _DatePill(
                                label: _stickyDateLabel!,
                                frosted: true,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

              // 3. Scroll-to-bottom FAB with unread badge
              if (!room.isInvite && !isConsoleView)
                PositionedDirectional(
                  end: 14,
                  bottom: _measuredComposerHeight + effectiveBottomInset + 12,
                  child: RepaintBoundary(
                    child: IgnorePointer(
                      ignoring: !_showScrollToBottom,
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        opacity: _showScrollToBottom ? 1.0 : 0.0,
                        child: AnimatedScale(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutBack,
                          scale: _showScrollToBottom ? 1.0 : 0.72,
                          child: _ScrollToBottomFab(
                            unreadCount: room.unreadCount,
                            onTap: _scrollToBottom,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

              // 4. Translucent top header + optional admin mode & thread bars + key restore banner
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: RepaintBoundary(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildFrostedHeader(
                        room: room,
                        s: s,
                        topInset: topInset,
                        unreadElsewhere: unreadElsewhere,
                      ),
                      if (showAdminBar) _buildAdminToggleBar(s: s),
                      if (showThreadBar)
                        _buildAdminThreadBar(
                          room: room,
                          s: s,
                          isBotThread: isBotThread,
                          botUnreadCount: unreadBotCount,
                          latestBotTs: botMessages.isNotEmpty
                              ? botMessages.last.timestampMs
                              : null,
                        ),
                      if (hasUnavailableKeyMessages)
                        _RestoreKeysBanner(
                          isRtl: isRtl,
                          onRestore: widget.onOpenPrivacySettings,
                        ),
                    ],
                  ),
                ),
              ),

              // 5. Keyboard-aware frosted bottom capsule composer
              if (!room.isInvite && !isConsoleView)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: effectiveBottomInset,
                  child: RepaintBoundary(
                    child: KeyedSubtree(
                      key: _composerAreaKey,
                      child: _buildComposerArea(
                        room: room,
                        s: s,
                        bottomPadding: composerBottomPadding,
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

  Widget _buildFrostedHeader({
    required RoomSummary room,
    required AppStrings s,
    required double topInset,
    required int unreadElsewhere,
  }) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isRtl = s.isRtl;
    final c = widget.controller;
    final subtitle = _subtitleForRoom(room, isRtl);
    final isTyping = c.typingLabelForRoom(room.id, shortForm: true) != null;
    final isOnline = _isPeerOnline(room);
    final canCall = widget.callController != null && !room.isInvite && !room.isAdminRoom;
    final useBlur = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

    final header = Container(
      padding: EdgeInsets.fromLTRB(6, topInset, 8, 0),
      height: topInset + _headerContentHeight,
      decoration: BoxDecoration(
        color: p.headerBg.withValues(
          alpha: useBlur ? (isDark ? 0.78 : 0.84) : 0.94,
        ),
        border: Border(
          bottom: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.09)
                : Colors.black.withValues(alpha: 0.07),
            width: 0.7,
          ),
        ),
      ),
      child: Row(
            children: [
              // Leading back button + optional unread count pill
              MobileScaleTap(
                onTap: widget.onBack,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isRtl ? Icons.chevron_right_rounded : Icons.chevron_left_rounded,
                        size: 30,
                        color: p.accent,
                      ),
                      if (unreadElsewhere > 0)
                        Container(
                          margin: const EdgeInsetsDirectional.only(end: 2),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: p.accent,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            unreadElsewhere > 99 ? '99+' : '$unreadElsewhere',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              height: 1.1,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              // Middle tappable peer avatar + title + subtitle
              Expanded(
                child: MobileScaleTap(
                  onTap: widget.onOpenProfile,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                    child: Row(
                      children: [
                        BriskAvatar(
                          initials: room.initials,
                          color: room.isAdminRoom
                              ? const Color(0xFFE88D38)
                              : _avatarColorFor(room.id),
                          size: 36,
                          fontSize: 13,
                          showStatusDot: isOnline,
                          statusDotColor: const Color(0xFF2ECC71),
                          statusRingColor: p.headerBg,
                          imageBytes: c.cachedAvatarBytes(room.avatarUrl),
                          imageKey: room.avatarUrl,
                          imageLoader: room.avatarUrl != null
                              ? () => c.getAvatarBytes(room.avatarUrl!)
                              : null,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      room.displayName,
                                      textDirection: BidiDetector.detect(
                                        room.displayName,
                                        fallback: s.direction,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w700,
                                        color: Theme.of(context).colorScheme.onSurface,
                                        height: 1.15,
                                      ),
                                    ),
                                  ),
                                  if (room.isEncrypted && !room.isAdminRoom) ...[
                                    const SizedBox(width: 4),
                                    Icon(
                                      Icons.lock_rounded,
                                      size: 12.5,
                                      color: p.mutedText.withValues(alpha: 0.78),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 1.5),
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 180),
                                child: Text(
                                  subtitle,
                                  key: ValueKey(subtitle),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: isTyping ? FontWeight.w600 : FontWeight.w400,
                                    color: isTyping || isOnline ? p.accent : p.mutedText,
                                    height: 1.15,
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
              // Trailing voice & video call buttons
              if (canCall) ...[
                _HeaderIconButton(
                  icon: Icons.call_rounded,
                  tooltip: s.call,
                  onTap: () {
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
                const SizedBox(width: 2),
                _HeaderIconButton(
                  icon: Icons.videocam_rounded,
                  tooltip: s.videoCall,
                  onTap: () {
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
              ],
            ],
          ),
    );

    if (!useBlur) return header;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: header,
      ),
    );
  }

  Widget _buildAdminToggleBar({required AppStrings s}) {
    final c = widget.controller;
    final isConsole = c.adminConsoleMode;
    return _SegmentedToggleBar(
      height: _adminToggleBarHeight,
      selectedIndex: isConsole ? 0 : 1,
      firstIcon: Icons.dashboard_rounded,
      firstLabel: s.isRtl ? 'کنسول' : 'Console',
      secondIcon: Icons.chat_bubble_rounded,
      secondLabel: s.isRtl ? 'گفتگو' : 'Chat',
      onSelect: (index) {
        MobileHaptics.tap();
        c.setAdminConsoleMode(index == 0);
      },
    );
  }

  Widget _buildAdminThreadBar({
    required RoomSummary room,
    required AppStrings s,
    required bool isBotThread,
    required int botUnreadCount,
    required int? latestBotTs,
  }) {
    final c = widget.controller;
    return _SegmentedToggleBar(
      height: _adminToggleBarHeight,
      selectedIndex: isBotThread ? 1 : 0,
      firstIcon: Icons.groups_rounded,
      firstLabel: s.isRtl ? 'گفتگوی مدیران' : 'Admins Chat',
      secondIcon: Icons.smart_toy_rounded,
      secondLabel: s.isRtl ? 'رشته ربات' : 'Bot Thread',
      secondBadgeCount: botUnreadCount,
      secondAccent: Colors.orangeAccent,
      onSelect: (index) {
        final nextBot = index == 1;
        MobileHaptics.tap();
        setState(() => _adminBotThreadByRoom[room.id] = nextBot);
        if (nextBot && latestBotTs != null) {
          c.markBotThreadSeen(room.id, latestBotTs);
        }
        c.setAdminBotThread(nextBot);
      },
    );
  }

  Widget _buildInviteBody({
    required RoomSummary room,
    required AppStrings s,
    required double topOffset,
    required double bottomOffset,
  }) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final c = widget.controller;
    final isRtl = s.isRtl;
    final avatarColor = room.isAdminRoom
        ? const Color(0xFFE88D38)
        : _avatarColorFor(room.id);
    final topic = room.topic?.trim();
    final alias = room.canonicalAlias?.trim();

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, topOffset + 28, 20, bottomOffset + 28),
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxWidth: 440),
              padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
              decoration: BoxDecoration(
                color: (isDark ? p.surfaceElevated : Colors.white)
                    .withValues(alpha: isDark ? 0.80 : 0.88),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.12)
                      : Colors.black.withValues(alpha: 0.08),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.08),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BriskAvatar(
                    initials: room.initials,
                    color: avatarColor,
                    size: 76,
                    fontSize: 26,
                    imageBytes: c.cachedAvatarBytes(room.avatarUrl),
                    imageKey: room.avatarUrl,
                    imageLoader: room.avatarUrl != null
                        ? () => c.getAvatarBytes(room.avatarUrl!)
                        : null,
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      room.isDirect
                          ? (isRtl ? 'درخواست گفتگوی شخصی' : 'Direct Chat Request')
                          : (isRtl ? 'دعوت به گروه' : 'Group Invitation'),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: p.accent,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    room.displayName,
                    textAlign: TextAlign.center,
                    textDirection: BidiDetector.detect(
                      room.displayName,
                      fallback: s.direction,
                    ),
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    s.invitePrompt,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: p.mutedText,
                      height: 1.4,
                    ),
                  ),
                  if (topic != null && topic.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: (isDark ? Colors.white : Colors.black)
                            .withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        topic,
                        textAlign: TextAlign.center,
                        textDirection: BidiDetector.detect(topic, fallback: s.direction),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.85),
                        ),
                      ),
                    ),
                  ],
                  if ((!room.isDirect && room.memberCount > 0) ||
                      (alias != null && alias.isNotEmpty) ||
                      room.isEncrypted) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (room.isEncrypted)
                          _InviteMetaChip(
                            icon: Icons.lock_rounded,
                            label: s.encrypted,
                            color: const Color(0xFF2EA67D),
                          ),
                        if (!room.isDirect && room.memberCount > 0)
                          _InviteMetaChip(
                            icon: Icons.group_rounded,
                            label: isRtl
                                ? '${room.memberCount} عضو'
                                : '${room.memberCount} ${room.memberCount == 1 ? 'member' : 'members'}',
                            color: p.mutedText,
                          ),
                        if (alias != null && alias.isNotEmpty)
                          _InviteMetaChip(
                            icon: Icons.alternate_email_rounded,
                            label: alias,
                            color: p.mutedText,
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      onPressed: _inviteBusy ? null : () => unawaited(_acceptInvite(room)),
                      style: FilledButton.styleFrom(
                        backgroundColor: p.accent,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: _inviteBusy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              room.isDirect
                                  ? (isRtl ? 'پذیرش گفتگو' : 'Accept Chat')
                                  : (isRtl ? 'پیوستن به گروه' : 'Join Group'),
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: OutlinedButton(
                      onPressed:
                          _inviteBusy ? null : () => unawaited(_confirmDeclineInvite(room)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFFF453A),
                        side: BorderSide(
                          color: const Color(0xFFFF453A).withValues(alpha: 0.45),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        s.declineInvite,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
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
      // Refresh any modified message instances in-place without re-sorting.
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
    required double topOverlayHeight,
    required double bottomOverlayHeight,
  }) {
    final c = widget.controller;
    final p = context.palette;

    if (c.isLoadingCurrentRoom && msgs.isEmpty && callEntries.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.only(top: topOverlayHeight, bottom: bottomOverlayHeight),
          child: CircularProgressIndicator(
            strokeWidth: 2.4,
            color: p.accent,
          ),
        ),
      );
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

    if (entries.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(32, topOverlayHeight, 32, bottomOverlayHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.chat_bubble_outline_rounded,
                size: 38,
                color: p.mutedText.withValues(alpha: 0.55),
              ),
              const SizedBox(height: 10),
              Text(
                s.isRtl
                    ? 'هنوز پیامی در این گفتگو نیست'
                    : 'No messages here yet',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: p.mutedText,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                s.isRtl
                    ? 'اولین پیام را ارسال کنید.'
                    : 'Send a message to start the conversation.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  color: p.mutedText.withValues(alpha: 0.78),
                ),
              ),
            ],
          ),
        ),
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
            _updateStickyDate(
              topOverlayHeight: topOverlayHeight,
              fromScrollActivity: true,
            );
          } else if (notification is ScrollUpdateNotification) {
            _isActivelyDragging = notification.dragDetails != null;
            _stickyHideTimer?.cancel();
            final px = notification.metrics.pixels;
            if (_lastStickyMeasuredOffset == null ||
                (px - _lastStickyMeasuredOffset!).abs() > 1.0) {
              _lastStickyMeasuredOffset = px;
              _updateStickyDate(
                topOverlayHeight: topOverlayHeight,
                fromScrollActivity: true,
              );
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
          padding: EdgeInsets.only(
            top: topOverlayHeight + 12,
            bottom: bottomOverlayHeight + 10,
          ),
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
            final nextEntry = idx < entries.length - 1 ? entries[idx + 1] : null;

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
              final groupedWithPrev = prevMsg != null && _shouldGroup(prevMsg, msg);
              final groupedWithNext = nextMsg != null && _shouldGroup(msg, nextMsg);

              final replied = msg.replyToEventId != null
                  ? c.findMessageById(room.id, msg.replyToEventId!)
                  : null;
              final avatarUrl =
                  !room.isDirect ? _avatarUrlForMember(members, msg.senderId) : null;
              final isLocalUploading = msg.id.startsWith('local-file-');

              rowContent = MobileSwipeToReply(
                isRtl: s.isRtl,
                enabled: !msg.id.startsWith('local-'),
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
                  child: MessageBubble(
                    message: msg,
                    showSender: !room.isDirect && !groupedWithPrev,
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
                    bubbleRadius: c.bubbleRadius,
                    animationsEnabled: c.animationsEnabled,
                    animateEntrance: reverseIndex < 3,
                    isPinned: room.pinnedEventIds.contains(msg.id),
                    repliedMessage: replied,
                    uploadProgress: isLocalUploading ? c.uploadProgressFor(msg.id) : null,
                    onCancelUpload:
                        isLocalUploading ? () => c.cancelUpload(msg.id) : null,
                    onOpenMedia: (m) => _openGalleryForMessage(m, galleryMessages),
                    onAvatarTap: widget.onOpenUserProfile,
                    onMentionTap: widget.onOpenUserProfile,
                    mentionResolver: c.resolveMentionPreview,
                    mediaLoader: c.getMediaBytes,
                    onReply: msg.id.startsWith('local-')
                        ? null
                        : () {
                            c.startReply(msg);
                            _composerFocus.requestFocus();
                          },
                    onEdit: !msg.id.startsWith('local-') &&
                            msg.isOwn &&
                            msg.mediaKind == null
                        ? () {
                            c.startEdit(msg);
                            _setComposerText(msg.body);
                            _composerFocus.requestFocus();
                          }
                        : null,
                    onDelete: msg.isOwn
                        ? () => unawaited(_confirmDeleteMessage(msg))
                        : null,
                    onReact: msg.id.startsWith('local-')
                        ? null
                        : (emoji) => unawaited(c.reactToMessage(msg, emoji)),
                    onTogglePin: msg.id.startsWith('local-')
                        ? null
                        : () => unawaited(c.togglePin(room, msg)),
                    onSave: () => _saveMessageToSaved(room, msg),
                    onForward: () => unawaited(_openForwardDialog(msg)),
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
    final p = context.palette;
    final c = widget.controller;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isEditing = c.editingMessage != null;
    final replying = c.replyingTo;
    final activeBanner = isEditing ? c.editingMessage : replying;
    final useBlur = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final isBotThread =
        room.isAdminRoom && (_adminBotThreadByRoom[room.id] ?? c.adminBotThread);

    final composer = Container(
      padding: EdgeInsets.fromLTRB(8, 6, 8, bottomPadding),
      decoration: BoxDecoration(
        color: p.headerBg.withValues(
          alpha: useBlur ? (isDark ? 0.80 : 0.86) : 0.94,
        ),
        border: Border(
          top: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.09)
                : Colors.black.withValues(alpha: 0.07),
            width: 0.6,
          ),
        ),
      ),
      child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Error pill (if send failed)
              if (c.sendError != null && c.sendError!.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFF453A).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFFFF453A).withValues(alpha: 0.30),
                      ),
                    ),
                    child: Text(
                      c.sendError!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFFFF6961),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),

              // Animated Reply / Edit preview banner
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.bottomCenter,
                child: activeBanner == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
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
                            onCancel: () {
                              c.clearReplyOrEdit();
                              if (isEditing) {
                                _setComposerText(c.draftFor(room.id));
                              }
                            },
                          ),
                        ),
                      ),
              ),

              // Capsule input row (scoped ValueListenableBuilder prevents
              // rebuilding the entire timeline on every keystroke)
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _composerController,
                builder: (context, value, _) {
                  final hasText = value.text.trim().isNotEmpty;
                  final inputDir =
                      BidiDetector.detect(value.text, fallback: s.direction);
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      // Leading '+' attachment button
                      MobileScaleTap(
                        onTap: _openAttachmentSheet,
                        child: Container(
                          width: 40,
                          height: 40,
                          margin: const EdgeInsets.only(bottom: 1),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: (isDark ? Colors.white : Colors.black)
                                .withValues(alpha: isDark ? 0.08 : 0.06),
                          ),
                          child: Icon(
                            Icons.add_rounded,
                            size: 24,
                            color: p.mutedText,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),

                      // Rounded capsule text field
                      Expanded(
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 42),
                          decoration: BoxDecoration(
                            color: p.searchFill.withValues(alpha: isDark ? 0.92 : 0.96),
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.06),
                              width: 0.7,
                            ),
                          ),
                          child: TextField(
                            controller: _composerController,
                            focusNode: _composerFocus,
                            minLines: 1,
                            maxLines: 5,
                            textDirection: inputDir,
                            textInputAction: TextInputAction.newline,
                            keyboardType: TextInputType.multiline,
                            style: TextStyle(
                              fontSize: 15,
                              color: Theme.of(context).colorScheme.onSurface,
                              height: 1.32,
                            ),
                            decoration: InputDecoration(
                              isDense: true,
                              filled: false,
                              hintText: room.isAdminRoom && !c.adminConsoleMode
                                  ? (isBotThread
                                      ? (s.isRtl
                                          ? 'دستور ربات (مثلاً help، users)…'
                                          : 'Bot command (e.g. help, users)…')
                                      : (s.isRtl ? 'پیام به مدیران…' : 'Message admins…'))
                                  : s.messageHint,
                              hintStyle: TextStyle(
                                fontSize: 14.5,
                                color: p.mutedText.withValues(alpha: 0.8),
                              ),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),

                      // Animated trailing Send <-> Checkmark button
                      MobileScaleTap(
                        onTap: hasText ? () => unawaited(_sendCurrentText()) : null,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOutCubic,
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: hasText
                                ? p.accent
                                : (isDark ? Colors.white : Colors.black)
                                    .withValues(alpha: isDark ? 0.08 : 0.06),
                            boxShadow: hasText
                                ? [
                                    BoxShadow(
                                      color: p.accent.withValues(alpha: 0.34),
                                      blurRadius: 10,
                                      offset: const Offset(0, 3),
                                    ),
                                  ]
                                : const [],
                          ),
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 180),
                            switchInCurve: Curves.easeOutBack,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, anim) => ScaleTransition(
                              scale: anim,
                              child: FadeTransition(opacity: anim, child: child),
                            ),
                            child: Icon(
                              isEditing ? Icons.check_rounded : Icons.arrow_upward_rounded,
                              key: ValueKey(isEditing ? 'edit-check' : 'send-arrow'),
                              size: 21,
                              color: hasText ? Colors.white : p.mutedText.withValues(alpha: 0.65),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
    );

    if (!useBlur) return composer;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: composer,
      ),
    );
  }
}

/// Uses a slightly snappier long-press duration (380ms) so mobile context menu
/// cleanly wins the gesture arena over MessageBubble's desktop 500ms handler.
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

class _DatePill extends StatelessWidget {
  const _DatePill({required this.label, this.frosted = false});

  final String label;
  final bool frosted;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final useBlur = frosted && !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
      decoration: BoxDecoration(
        color: p.datePillBg.withValues(alpha: useBlur ? 0.85 : 0.94),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.12),
          width: 0.6,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: p.datePillText,
          height: 1.2,
        ),
      ),
    );

    if (!useBlur) return pill;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: pill,
      ),
    );
  }
}

class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Tooltip(
      message: tooltip,
      child: MobileScaleTap(
        onTap: onTap,
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: p.accent.withValues(alpha: 0.10),
          ),
          child: Icon(icon, size: 19, color: p.accent),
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

class _SegmentedToggleBar extends StatelessWidget {
  const _SegmentedToggleBar({
    required this.height,
    required this.selectedIndex,
    required this.firstIcon,
    required this.firstLabel,
    required this.secondIcon,
    required this.secondLabel,
    required this.onSelect,
    this.secondBadgeCount = 0,
    this.secondAccent,
  });

  final double height;
  final int selectedIndex;
  final IconData firstIcon;
  final String firstLabel;
  final IconData secondIcon;
  final String secondLabel;
  final ValueChanged<int> onSelect;
  final int secondBadgeCount;
  final Color? secondAccent;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final useBlur = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final activeColor = (selectedIndex == 1 ? secondAccent : null) ?? p.accent;

    final bar = Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: p.headerBg.withValues(
          alpha: useBlur ? (isDark ? 0.72 : 0.78) : 0.94,
        ),
        border: Border(
          bottom: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06),
            width: 0.6,
          ),
        ),
      ),
      child: Container(
        height: 40,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.05),
            width: 0.6,
          ),
        ),
        child: Stack(
          children: [
            AnimatedAlign(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: selectedIndex == 0
                  ? AlignmentDirectional.centerStart
                  : AlignmentDirectional.centerEnd,
              child: FractionallySizedBox(
                widthFactor: 0.5,
                heightFactor: 1.0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: activeColor,
                    borderRadius: BorderRadius.circular(17),
                    boxShadow: [
                      BoxShadow(
                        color: activeColor.withValues(alpha: 0.28),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: _SegmentLabel(
                    icon: firstIcon,
                    label: firstLabel,
                    selected: selectedIndex == 0,
                    onTap: () => onSelect(0),
                  ),
                ),
                Expanded(
                  child: _SegmentLabel(
                    icon: secondIcon,
                    label: secondLabel,
                    selected: selectedIndex == 1,
                    badgeCount: selectedIndex == 1 ? 0 : secondBadgeCount,
                    badgeColor: secondAccent ?? p.accent,
                    onTap: () => onSelect(1),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    if (!useBlur) return bar;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: bar,
      ),
    );
  }
}

class _SegmentLabel extends StatelessWidget {
  const _SegmentLabel({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badgeCount = 0,
    this.badgeColor,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int badgeCount;
  final Color? badgeColor;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = selected ? Colors.white : p.mutedText;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.max,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: fg,
                    height: 1.0,
                  ),
                ),
              ),
              if (badgeCount > 0) ...[
                const SizedBox(width: 5),
                Container(
                  constraints: const BoxConstraints(minWidth: 17, minHeight: 17),
                  padding: const EdgeInsets.symmetric(horizontal: 4.5),
                  decoration: BoxDecoration(
                    color: badgeColor ?? p.accent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    badgeCount > 99 ? '99+' : '$badgeCount',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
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

class _RestoreKeysBanner extends StatelessWidget {
  const _RestoreKeysBanner({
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

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          warnColor.withValues(alpha: isDark ? 0.16 : 0.12),
          p.headerBg.withValues(alpha: 0.96),
        ),
        border: Border(
          bottom: BorderSide(
            color: warnColor.withValues(alpha: 0.30),
            width: 0.7,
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
                  : 'Old encrypted messages need your recovery key or key export',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.8,
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white.withValues(alpha: 0.92) : const Color(0xFF2B2111),
                height: 1.25,
              ),
            ),
          ),
          if (onRestore != null) ...[
            const SizedBox(width: 8),
            MobileScaleTap(
              onTap: () {
                MobileHaptics.tap();
                onRestore!();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: warnColor,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  isRtl ? 'بازیابی کلیدها' : 'Restore Keys',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.black,
                    height: 1.1,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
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
        child: Container(
          constraints: const BoxConstraints(maxWidth: 340),
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
          decoration: BoxDecoration(
            color: (isDark ? p.surfaceElevated : Colors.white)
                .withValues(alpha: isDark ? 0.88 : 0.94),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.black.withValues(alpha: 0.08),
              width: 0.7,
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
                    Text(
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
                MobileScaleTap(
                  onTap: onCallBack,
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      entry.isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                      size: 16,
                      color: p.accent,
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

class _InviteMetaChip extends StatelessWidget {
  const _InviteMetaChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _ScrollToBottomFab extends StatelessWidget {
  const _ScrollToBottomFab({
    required this.unreadCount,
    required this.onTap,
  });

  final int unreadCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final useBlur = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final fabCircle = Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: (isDark ? p.surfaceElevated : Colors.white)
            .withValues(alpha: useBlur ? (isDark ? 0.84 : 0.90) : 0.94),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.14)
              : Colors.black.withValues(alpha: 0.08),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.12),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Icon(
        Icons.keyboard_arrow_down_rounded,
        size: 26,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );

    return MobileScaleTap(
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (useBlur)
            ClipOval(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                child: fabCircle,
              ),
            )
          else
            fabCircle,
          if (unreadCount > 0)
            Positioned(
              top: -6,
              right: -2,
              child: Container(
                constraints: const BoxConstraints(minWidth: 20),
                padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
                decoration: BoxDecoration(
                  color: p.accent,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(
                      color: p.accent.withValues(alpha: 0.4),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Text(
                  unreadCount > 99 ? '99+' : '$unreadCount',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    height: 1.15,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ReplyEditBanner extends StatelessWidget {
  const _ReplyEditBanner({
    super.key,
    required this.isEditing,
    required this.title,
    required this.snippet,
    required this.direction,
    required this.onCancel,
  });

  final bool isEditing;
  final String title;
  final String snippet;
  final TextDirection direction;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 4, 6),
      decoration: BoxDecoration(
        color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 30,
            decoration: BoxDecoration(
              color: p.accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 9),
          Icon(
            isEditing ? Icons.edit_rounded : Icons.reply_rounded,
            size: 16,
            color: p.accent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: p.accent,
                    height: 1.2,
                  ),
                ),
                Text(
                  snippet,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: BidiDetector.detect(snippet, fallback: direction),
                  style: TextStyle(
                    fontSize: 12,
                    color: p.mutedText,
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
          MobileScaleTap(
            onTap: onCancel,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(
                Icons.close_rounded,
                size: 18,
                color: p.mutedText,
              ),
            ),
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
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, size: 20, color: iconColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 1.5),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12.5, color: p.mutedText),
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
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(
        child: isLoading
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: p.mutedText,
                ),
              )
            : GestureDetector(
                onTap: onTap,
                child: Text(
                  isRtl ? 'بارگذاری پیام‌های قبلی' : 'Load older messages',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: p.mutedText.withValues(alpha: 0.78),
                  ),
                ),
              ),
      ),
    );
  }
}

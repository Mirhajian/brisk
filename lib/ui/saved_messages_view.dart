import 'dart:async';
import 'dart:io' show File, Platform, Process;
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../core/text_direction.dart';
import '../core/theme.dart';
import '../core/wallpapers.dart';
import '../services/models.dart';
import '../services/saved_messages_store.dart';
import 'widgets/brisk_confirm_dialog.dart';
import 'widgets/brisk_icons.dart';
import 'widgets/media_lightbox.dart';
import 'widgets/motion.dart';

enum _ComposerMode {
  note,
  code,
  checklist,
}

enum _ComposerMenuAction {
  note,
  code,
  checklist,
  reminder,
}

enum _SavedInfoTab {
  links,
  mediaFiles,
  code,
  checklists,
  tags,
  pinned,
  reminders,
  all,
}

/// Real chat-style view for Brisk's Saved Messages vault.
///
/// Mirrors [TimelinePane] + [MessageBubble] + [ChatWallpaperLayer] while
/// keeping every [SavedMessagesStore] capability accessible: pins, inline
/// clickable `#tags`, `@mention` pills, interactive checklists, LTR copyable
/// code blocks, forwarded source headers, reminders, search, edit, copy,
/// delete/undo, and an in-pane Info / Media / Links / Tags view.
class SavedMessagesView extends StatefulWidget {
  const SavedMessagesView({
    super.key,
    required this.store,
    required this.isRtl,
    this.wallpaper = ChatWallpaper.aurora,
    this.fontSize = 13.5,
    this.bubbleRadius = 16.0,
    this.showBackButton = false,
    this.reserveTrafficLightSpace = false,
    this.onClose,
    this.animationsEnabled = true,
    this.onMentionTap,
    this.mentionResolver,
  });

  final SavedMessagesStore store;
  final bool isRtl;
  final ChatWallpaper wallpaper;
  final double fontSize;
  final double bubbleRadius;
  final bool showBackButton;
  final bool reserveTrafficLightSpace;
  final VoidCallback? onClose;
  final bool animationsEnabled;
  final void Function(String mention)? onMentionTap;
  final ({String displayName, String handle, Uint8List? avatarBytes})? Function(
    String mention,
  )? mentionResolver;

  @override
  State<SavedMessagesView> createState() => _SavedMessagesViewState();
}

class _SavedMessagesViewState extends State<SavedMessagesView> {
  static final DateFormat _timeFmt = DateFormat('HH:mm');
  static final DateFormat _dateFmt = DateFormat('EEE, MMM d');
  static const List<String> _monoFonts = [
    'SF Mono',
    'Menlo',
    'Monaco',
    'Consolas',
    'monospace',
  ];

  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _composerController = TextEditingController();
  final TextEditingController _checklistTitleController =
      TextEditingController();
  final FocusNode _composerFocus = FocusNode();
  final FocusNode _searchFocus = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final Map<String, GlobalKey> _itemKeys = {};

  bool _showSearch = false;
  bool _showInfoView = false;
  _SavedInfoTab _infoTab = _SavedInfoTab.links;
  bool _showScrollToBottom = false;
  String _searchQuery = '';
  String? _activeTag;
  _ComposerMode _composerMode = _ComposerMode.note;
  DateTime? _draftReminderAt;
  int _pinnedCycleIndex = 0;
  String? _justCopiedKey;
  Timer? _copiedTimer;
  String? _highlightedItemId;
  Timer? _highlightTimer;
  SavedMessageItem? _editingItem;
  String? _draftBeforeEdit;
  String? _checklistTitleBeforeEdit;
  _ComposerMode? _composerModeBeforeEdit;
  DateTime? _draftReminderBeforeEdit;

  static final RegExp _mediaFileHintRegex = RegExp(
    r'(?:mxc://|\[(?:file|media|image|video|audio|voice|document)\]|\.(?:png|jpe?g|webp|gif|svg|heic|mp4|mov|webm|mkv|mp3|wav|m4a|ogg|flac|pdf|zip|tar|gz|7z|rar|docx?|xlsx?|pptx?|csv|txt)(?=$|[\s?#)\]]))',
    caseSensitive: false,
  );

  _SavedStrings get _s => _SavedStrings(isRtl: widget.isRtl);

  TextDirection get _viewDirection =>
      widget.isRtl ? TextDirection.rtl : TextDirection.ltr;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onStoreChanged);
    _scrollController.addListener(_onScroll);
    _searchController.addListener(_onSearchChanged);
    _composerController.addListener(_onDraftChanged);
    _checklistTitleController.addListener(_onDraftChanged);
  }

  @override
  void didUpdateWidget(covariant SavedMessagesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_onStoreChanged);
      widget.store.addListener(_onStoreChanged);
      if (_editingItem != null) {
        final restoredDraft = _draftBeforeEdit ?? '';
        final restoredTitle = _checklistTitleBeforeEdit ?? '';
        _editingItem = null;
        _draftBeforeEdit = null;
        _checklistTitleBeforeEdit = null;
        _composerModeBeforeEdit = null;
        _draftReminderBeforeEdit = null;
        _composerMode = _ComposerMode.note;
        _draftReminderAt = null;
        _composerController.text = restoredDraft;
        _composerController.selection =
            TextSelection.collapsed(offset: restoredDraft.length);
        _checklistTitleController.text = restoredTitle;
      }
    }
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _highlightTimer?.cancel();
    widget.store.removeListener(_onStoreChanged);
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _searchController
      ..removeListener(_onSearchChanged)
      ..dispose();
    _composerController
      ..removeListener(_onDraftChanged)
      ..dispose();
    _checklistTitleController
      ..removeListener(_onDraftChanged)
      ..dispose();
    _composerFocus.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onStoreChanged() {
    if (!mounted) return;
    final currentIds = widget.store.items.map((e) => e.id).toSet();
    _itemKeys.removeWhere((id, _) => !currentIds.contains(id));
    if (_activeTag != null && !widget.store.allTags.contains(_activeTag)) {
      _activeTag = null;
    }
    if (_editingItem != null && !currentIds.contains(_editingItem!.id)) {
      _cancelEditing(requestFocus: false, notify: false);
    }
    setState(() {});
  }

  void _onSearchChanged() {
    final next = _searchController.text.trim();
    if (next != _searchQuery && mounted) {
      setState(() => _searchQuery = next);
    }
  }

  void _onDraftChanged() {
    if (mounted) setState(() {});
  }

  void _onScroll() {
    final shouldShow =
        _scrollController.hasClients && _scrollController.offset > 120;
    if (shouldShow != _showScrollToBottom && mounted) {
      setState(() => _showScrollToBottom = shouldShow);
    }
  }

  void _scrollToBottom() {
    if (!_scrollController.hasClients) return;
    if (widget.animationsEnabled) {
      _scrollController.animateTo(
        0,
        duration: BriskDurations.normal,
        curve: BriskCurves.snappy,
      );
    } else {
      _scrollController.jumpTo(0);
    }
  }

  void _toggleSearch() {
    setState(() {
      _showSearch = !_showSearch;
      if (!_showSearch) {
        _searchController.clear();
        _searchQuery = '';
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_showSearch) {
        _searchFocus.requestFocus();
      } else {
        _composerFocus.requestFocus();
      }
    });
  }

  void _toggleTagFilter(String tag) {
    setState(() {
      _activeTag = _activeTag == tag ? null : tag;
    });
  }

  void _clearAllFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _activeTag = null;
    });
  }

  void _toggleInfoView([bool? open]) {
    final next = open ?? !_showInfoView;
    if (next == _showInfoView) return;
    if (next && _editingItem != null) {
      _cancelEditing(requestFocus: false, notify: false);
    }
    setState(() => _showInfoView = next);
  }

  void _jumpToTagFromInfo(String tag) {
    _searchController.clear();
    setState(() {
      _showInfoView = false;
      _searchQuery = '';
      _activeTag = tag;
    });
  }

  void _jumpToItemFromInfo(SavedMessageItem item) {
    _searchController.clear();
    setState(() {
      _showInfoView = false;
      _searchQuery = '';
      _activeTag = null;
      _highlightedItemId = item.id;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scrollToItem(item, _timelineItems);
    });
  }

  Future<void> _openExternalUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      _showSnack(_s.invalidUrl);
      return;
    }
    try {
      if (Platform.isMacOS) {
        await Process.run('open', [uri.toString()]);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [uri.toString()]);
      } else if (Platform.isWindows) {
        await Process.run('cmd', ['/c', 'start', '', uri.toString()]);
      } else {
        await _copyText(uri.toString());
      }
    } catch (_) {
      await _copyText(uri.toString());
    }
  }

  static bool _isMediaOrFileItem(SavedMessageItem item) {
    if (item.hasMedia || item.kind == SavedItemKind.media) return true;
    if (item.kind == SavedItemKind.code) return false;
    return _mediaFileHintRegex.hasMatch(item.text);
  }

  static List<Map<String, String>> _effectiveMediaEntries(SavedMessageItem item) {
    if (item.mediaItems.isNotEmpty) return item.mediaItems;
    final path = item.mediaPath;
    if (path == null || path.isEmpty) return const [];
    return [
      {
        'path': path,
        'filename': item.mediaFilename ?? '',
        'mimeType': item.mediaMimeType ?? '',
        'mediaKind': item.mediaKind ?? 'file',
      },
    ];
  }

  static bool _isImageMediaEntry(Map<String, String> entry) {
    final kind = entry['mediaKind']?.toLowerCase() ?? '';
    if (kind == 'image') return true;
    final mime = entry['mimeType']?.toLowerCase() ?? '';
    return mime.startsWith('image/');
  }

  static bool _isVideoMediaEntry(Map<String, String> entry) {
    final kind = entry['mediaKind']?.toLowerCase() ?? '';
    if (kind == 'video') return true;
    final mime = entry['mimeType']?.toLowerCase() ?? '';
    return mime.startsWith('video/');
  }

  Future<void> _openSavedMediaLightbox({
    required String path,
    String? caption,
  }) async {
    try {
      final file = File(path);
      if (!await file.exists()) {
        if (mounted) _showSnack(_s.openMediaError);
        return;
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      final cleanCaption = caption?.trim();
      await showMediaLightbox(
        context: context,
        bytes: bytes,
        title: (cleanCaption != null && cleanCaption.isNotEmpty)
            ? cleanCaption
            : null,
      );
    } catch (_) {
      if (mounted) _showSnack(_s.openMediaError);
    }
  }

  Future<void> _openLocalFile(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) {
        if (mounted) _showSnack(_s.openMediaError);
        return;
      }
      if (Platform.isMacOS) {
        await Process.run('open', [path]);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [path]);
      } else if (Platform.isWindows) {
        await Process.run('cmd', ['/c', 'start', '', path]);
      }
    } catch (_) {
      if (mounted) _showSnack(_s.openMediaError);
    }
  }

  bool get _canSubmitDraft {
    final editing = _editingItem;
    if (editing != null) {
      if (editing.hasMedia ||
          editing.kind == SavedItemKind.media ||
          editing.kind == SavedItemKind.checklist) {
        return true;
      }
      return _composerController.text.trim().isNotEmpty;
    }
    if (_composerMode == _ComposerMode.checklist) {
      final hasTitle = _checklistTitleController.text.trim().isNotEmpty;
      final hasEntries = _composerController.text
          .split('\n')
          .any((line) => line.trim().isNotEmpty);
      return hasTitle || hasEntries;
    }
    return _composerController.text.trim().isNotEmpty;
  }

  List<String> get _draftPreviewTags {
    final editing = _editingItem;
    if (editing != null) {
      if (editing.kind == SavedItemKind.code) return const [];
      return SavedMessagesStore.extractHashtags(_composerController.text);
    }
    if (_composerMode == _ComposerMode.code) return const [];
    final raw = _composerMode == _ComposerMode.checklist
        ? '${_checklistTitleController.text} ${_composerController.text}'
        : _composerController.text;
    return SavedMessagesStore.extractHashtags(raw);
  }

  /// Items filtered by active tag/search and ordered chronologically
  /// (oldest at index 0, newest at index length - 1) for a reversed ListView.
  List<SavedMessageItem> get _timelineItems {
    final q = _searchQuery.toLowerCase();
    final filtered = widget.store.items.where((item) {
      if (_activeTag != null && !item.tags.contains(_activeTag)) {
        return false;
      }
      if (q.isEmpty) return true;
      if (item.text.toLowerCase().contains(q)) return true;
      if (item.tags.any((tag) => tag.contains(q) || '#$tag'.contains(q))) {
        return true;
      }
      if (item.sourceSender?.toLowerCase().contains(q) ?? false) return true;
      if (item.sourceRoom?.toLowerCase().contains(q) ?? false) return true;
      if (item.mediaFilename?.toLowerCase().contains(q) ?? false) return true;
      if (item.mediaItems.any(
        (m) => (m['filename'] ?? '').toLowerCase().contains(q),
      )) {
        return true;
      }
      if (item.checklist.any((entry) => entry.text.toLowerCase().contains(q))) {
        return true;
      }
      return false;
    }).toList();

    filtered.sort((a, b) {
      final byTime = a.createdAt.compareTo(b.createdAt);
      if (byTime != 0) return byTime;
      return a.id.compareTo(b.id);
    });
    return filtered;
  }

  List<SavedMessageItem> _pinnedFrom(List<SavedMessageItem> timeline) {
    // Newest pinned first in banner cycling order.
    final pinned = timeline.where((item) => item.pinned).toList().reversed;
    return pinned.toList();
  }

  void _scrollToItem(
    SavedMessageItem target,
    List<SavedMessageItem> timeline,
  ) {
    _highlightTimer?.cancel();
    setState(() => _highlightedItemId = target.id);
    _highlightTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted && _highlightedItemId == target.id) {
        setState(() => _highlightedItemId = null);
      }
    });

    final keyContext = _itemKeys[target.id]?.currentContext;
    if (keyContext != null) {
      Scrollable.ensureVisible(
        keyContext,
        alignment: 0.45,
        duration: widget.animationsEnabled ? BriskDurations.normal : Duration.zero,
        curve: BriskCurves.snappy,
      );
      return;
    }

    final idx = timeline.indexWhere((e) => e.id == target.id);
    if (idx == -1 || !_scrollController.hasClients) return;
    final reverseIdx = timeline.length - 1 - idx;
    final maxScroll = _scrollController.position.maxScrollExtent;
    final estimate = (reverseIdx * 84.0).clamp(0.0, maxScroll);
    if (widget.animationsEnabled) {
      _scrollController
          .animateTo(
            estimate,
            duration: BriskDurations.normal,
            curve: BriskCurves.snappy,
          )
          .then((_) {
        if (!mounted) return;
        final ctx = _itemKeys[target.id]?.currentContext;
        if (ctx != null && ctx.mounted) {
          Scrollable.ensureVisible(
            ctx,
            alignment: 0.45,
            duration: BriskDurations.fast,
          );
        }
      });
    } else {
      _scrollController.jumpTo(estimate);
    }
  }

  Future<void> _submitDraft() async {
    if (!_canSubmitDraft) return;
    final editing = _editingItem;
    if (editing != null) {
      final nextText = editing.kind == SavedItemKind.code
          ? _composerController.text.trimRight()
          : _composerController.text.trim();
      await widget.store.updateItem(editing.id, text: nextText);
      if (!mounted) return;
      _editingItem = null;
      _draftBeforeEdit = null;
      _checklistTitleBeforeEdit = null;
      _composerModeBeforeEdit = null;
      _draftReminderBeforeEdit = null;
      _composerController.clear();
      _checklistTitleController.clear();
      setState(() {
        _draftReminderAt = null;
        _composerMode = _ComposerMode.note;
      });
      _composerFocus.requestFocus();
      return;
    }

    final reminder = _draftReminderAt;
    final text = _composerController.text;

    switch (_composerMode) {
      case _ComposerMode.note:
        await widget.store.addNote(
          text.trim(),
          reminderAt: reminder,
        );
      case _ComposerMode.code:
        await widget.store.addNote(
          text.trimRight(),
          kind: SavedItemKind.code,
          reminderAt: reminder,
        );
      case _ComposerMode.checklist:
        final entries = text
            .split('\n')
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .toList();
        await widget.store.addChecklist(
          title: _checklistTitleController.text.trim(),
          entries: entries,
          reminderAt: reminder,
        );
    }

    if (!mounted) return;
    _composerController.clear();
    _checklistTitleController.clear();
    setState(() {
      _draftReminderAt = null;
      _composerMode = _ComposerMode.note;
    });
    _scrollToBottom();
    _composerFocus.requestFocus();
  }

  Future<void> _copyText(String text, {String? key}) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    if (key != null) {
      _copiedTimer?.cancel();
      setState(() => _justCopiedKey = key);
      _copiedTimer = Timer(const Duration(milliseconds: 1400), () {
        if (mounted && _justCopiedKey == key) {
          setState(() => _justCopiedKey = null);
        }
      });
    }
    _showSnack(_s.copiedToClipboard);
  }

  void _showSnack(String message, {SnackBarAction? action}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: action != null ? 4 : 2),
          backgroundColor: p.surfaceElevated,
          elevation: 8,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.14)
                  : Colors.black.withValues(alpha: 0.08),
            ),
          ),
          content: Text(
            message,
            style: TextStyle(
              fontSize: 12.5,
              color: isDark ? Colors.white : const Color(0xFF1A222B),
            ),
          ),
          action: action,
        ),
      );
  }

  String _itemClipboardText(SavedMessageItem item) {
    if (item.kind == SavedItemKind.checklist) {
      final lines = <String>[
        if (item.text.trim().isNotEmpty) item.text.trim(),
        for (final entry in item.checklist)
          '${entry.done ? '[x]' : '[ ]'} ${entry.text}',
      ];
      return lines.join('\n');
    }
    return item.text;
  }

  String _itemPreviewText(SavedMessageItem item) {
    final text = item.text.trim();
    if (text.isNotEmpty) return text.replaceAll('\n', ' ');
    if (item.kind == SavedItemKind.checklist && item.checklist.isNotEmpty) {
      return item.checklist.first.text;
    }
    if (item.hasMedia || item.kind == SavedItemKind.media) {
      final entries = _effectiveMediaEntries(item);
      if (entries.length > 1) return _s.albumSummary(entries.length);
      if (entries.isNotEmpty) {
        if (_isImageMediaEntry(entries.first)) return _s.photoLabel;
        if (_isVideoMediaEntry(entries.first)) return _s.videoLabel;
        final name = entries.first['filename'] ?? '';
        return name.isNotEmpty ? name : _s.fileLabel;
      }
      return _s.mediaLabel;
    }
    return switch (item.kind) {
      SavedItemKind.code => _s.codeLabel,
      SavedItemKind.checklist => _s.checklistLabel,
      SavedItemKind.link => _s.linkLabel,
      SavedItemKind.forwarded => _s.forwardedLabel,
      SavedItemKind.media => _s.mediaLabel,
      SavedItemKind.note => _s.noteLabel,
    };
  }

  Future<void> _deleteWithUndo(SavedMessageItem item) async {
    final rawPreview = _itemPreviewText(item);
    final preview = rawPreview.length > 96
        ? '${rawPreview.substring(0, 96)}…'
        : rawPreview;
    final confirmed = await showBriskDeleteConfirmDialog(
      context,
      title: _s.deleteMessageTitle,
      message: preview,
      confirmLabel: _s.delete,
      cancelLabel: _s.deleteCancelLabel,
      destructive: true,
      isRtl: widget.isRtl,
    );
    if (!confirmed || !mounted) return;

    final deleted = await widget.store.deleteItem(item.id);
    if (!deleted || !mounted) return;
    _showSnack(
      _s.itemDeleted,
      action: SnackBarAction(
        label: _s.undo,
        textColor: context.palette.accent,
        onPressed: () => unawaited(widget.store.restoreItem(item)),
      ),
    );
  }

  Future<DateTime?> _pickReminder({DateTime? current}) async {
    final result = await showDialog<_ReminderChoice>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.36),
      builder: (_) => Directionality(
        textDirection: _viewDirection,
        child: _ReminderPickerDialog(
          strings: _s,
          current: current,
        ),
      ),
    );

    if (result == null || !mounted) return current;
    if (result.clear) return null;
    if (result.custom) {
      final now = DateTime.now();
      final base = current != null && current.isAfter(now) ? current : now;
      final date = await showDatePicker(
        context: context,
        initialDate: base,
        firstDate: now.subtract(const Duration(days: 1)),
        lastDate: now.add(const Duration(days: 365 * 5)),
      );
      if (date == null || !mounted) return current;
      final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(
          current ?? now.add(const Duration(hours: 1)),
        ),
      );
      if (time == null || !mounted) return current;
      return DateTime(date.year, date.month, date.day, time.hour, time.minute);
    }
    return result.value;
  }

  Future<void> _pickReminderForItem(SavedMessageItem item) async {
    final next = await _pickReminder(current: item.reminderAt);
    if (next == item.reminderAt || !mounted) return;
    await widget.store.setReminder(item.id, next);
  }

  Future<void> _pickReminderForDraft() async {
    final next = await _pickReminder(current: _draftReminderAt);
    if (!mounted) return;
    setState(() => _draftReminderAt = next);
  }

  Future<void> _openAddTagDialog(SavedMessageItem item) async {
    final controller = TextEditingController();
    final tag = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.36),
      builder: (dialogContext) {
        final p = dialogContext.palette;
        final isDark = Theme.of(dialogContext).brightness == Brightness.dark;
        return Directionality(
          textDirection: _viewDirection,
          child: Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: BriskGlassSurface(
                borderRadius: BorderRadius.circular(18),
                padding: const EdgeInsets.all(18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _s.addTag,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white : const Color(0xFF151C24),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: controller,
                      autofocus: true,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (value) =>
                          Navigator.of(dialogContext).pop(value),
                      decoration: InputDecoration(
                        hintText: _s.tagHint,
                        prefixText: '# ',
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          child: Text(_s.cancel),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: p.accent,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () =>
                              Navigator.of(dialogContext).pop(controller.text),
                          child: Text(_s.add),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    controller.dispose();
    if (tag == null || tag.trim().isEmpty || !mounted) return;
    await widget.store.addTag(item.id, tag);
  }

  void _startEditing(SavedMessageItem item) {
    if (_editingItem == null) {
      _draftBeforeEdit = _composerController.text;
      _checklistTitleBeforeEdit = _checklistTitleController.text;
      _composerModeBeforeEdit = _composerMode;
      _draftReminderBeforeEdit = _draftReminderAt;
    }
    setState(() {
      _editingItem = item;
      _composerMode = item.kind == SavedItemKind.code
          ? _ComposerMode.code
          : _ComposerMode.note;
      _composerController.value = TextEditingValue(
        text: item.text,
        selection: TextSelection.collapsed(offset: item.text.length),
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _composerFocus.requestFocus();
    });
  }

  void _cancelEditing({bool requestFocus = true, bool notify = true}) {
    final restoredDraft = _draftBeforeEdit ?? '';
    final restoredTitle = _checklistTitleBeforeEdit ?? '';
    final restoredMode = _composerModeBeforeEdit ?? _ComposerMode.note;
    final restoredReminder = _draftReminderBeforeEdit;

    _editingItem = null;
    _draftBeforeEdit = null;
    _checklistTitleBeforeEdit = null;
    _composerModeBeforeEdit = null;
    _draftReminderBeforeEdit = null;

    _composerMode = restoredMode;
    _draftReminderAt = restoredReminder;
    _composerController.value = TextEditingValue(
      text: restoredDraft,
      selection: TextSelection.collapsed(offset: restoredDraft.length),
    );
    _checklistTitleController.text = restoredTitle;

    if (notify && mounted) {
      setState(() {});
    }
    if (requestFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _composerFocus.requestFocus();
      });
    }
  }

  void _showBubbleContextMenu(SavedMessageItem item, Offset position) {
    final p = context.palette;
    final screen = MediaQuery.sizeOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const menuWidth = 228.0;
    const estimatedHeight = 310.0;
    final left = (position.dx + menuWidth > screen.width - 12)
        ? (screen.width - menuWidth - 12).clamp(12.0, screen.width)
        : position.dx.clamp(12.0, screen.width);
    final top = (position.dy + estimatedHeight > screen.height - 16)
        ? (screen.height - estimatedHeight - 16).clamp(16.0, screen.height)
        : position.dy.clamp(16.0, screen.height);

    final local = item.createdAt.toLocal();
    final now = DateTime.now();
    final isToday = _sameDay(now, local);
    final timeStr = isToday
        ? (widget.isRtl
            ? 'امروز ساعت ${_timeFmt.format(local)}'
            : 'today at ${_timeFmt.format(local)}')
        : (widget.isRtl
            ? '${_dateLabel(local)} ساعت ${_timeFmt.format(local)}'
            : '${DateFormat('MMM d').format(local)} at ${_timeFmt.format(local)}');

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
          alignment: widget.isRtl ? Alignment.topRight : Alignment.topLeft,
          child: child,
        ),
      ),
      pageBuilder: (ctx, _, _) {
        final glassBg = isDark
            ? const Color(0xCC171B22)
            : const Color(0xD6FFFFFF);
        final borderCol = isDark
            ? Colors.white.withValues(alpha: 0.14)
            : Colors.black.withValues(alpha: 0.10);
        final textCol = isDark ? Colors.white : const Color(0xFF1A1F24);

        return Directionality(
          textDirection: _viewDirection,
          child: Material(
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
                              color: Colors.black
                                  .withValues(alpha: isDark ? 0.38 : 0.14),
                              blurRadius: 24,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _GlassMenuRow(
                              icon: item.pinned
                                  ? Icons.push_pin_rounded
                                  : Icons.push_pin_outlined,
                              label: item.pinned ? _s.unpin : _s.pin,
                              textColor: textCol,
                              mutedColor: p.mutedText,
                              onTap: () => Navigator.of(ctx).pop('pin'),
                            ),
                            _GlassMenuRow(
                              icon: Icons.copy_rounded,
                              label: _s.copy,
                              shortcut: '⌘C',
                              textColor: textCol,
                              mutedColor: p.mutedText,
                              onTap: () => Navigator.of(ctx).pop('copy'),
                            ),
                            _GlassMenuRow(
                              icon: Icons.edit_outlined,
                              label: _s.edit,
                              shortcut: '⌘E',
                              textColor: textCol,
                              mutedColor: p.mutedText,
                              onTap: () => Navigator.of(ctx).pop('edit'),
                            ),
                            _GlassMenuRow(
                              icon: item.reminderAt == null
                                  ? Icons.alarm_add_outlined
                                  : Icons.alarm_on_rounded,
                              label: _s.setReminderTitle,
                              textColor: textCol,
                              mutedColor: p.mutedText,
                              onTap: () => Navigator.of(ctx).pop('reminder'),
                            ),
                            _GlassMenuRow(
                              icon: Icons.tag_rounded,
                              label: _s.addTag,
                              textColor: textCol,
                              mutedColor: p.mutedText,
                              onTap: () => Navigator.of(ctx).pop('tag'),
                            ),
                            Divider(
                              height: 10,
                              thickness: 0.6,
                              color: borderCol,
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 6,
                              ),
                              child: Row(
                                children: [
                                  BriskDeliveryTick(
                                    status: DeliveryStatus.read,
                                    size: 13,
                                    color: p.mutedText,
                                    readColor: p.accent,
                                    animate: false,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      timeStr,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: p.mutedText,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Divider(
                              height: 10,
                              thickness: 0.6,
                              color: borderCol,
                            ),
                            _GlassMenuRow(
                              icon: Icons.delete_outline_rounded,
                              label: _s.delete,
                              textColor: const Color(0xFFE56065),
                              mutedColor: const Color(0xFFE56065),
                              onTap: () => Navigator.of(ctx).pop('delete'),
                            ),
                          ],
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
    ).then((choice) {
      if (!mounted || choice == null) return;
      switch (choice) {
        case 'pin':
          unawaited(widget.store.togglePin(item.id));
        case 'copy':
          unawaited(_copyText(_itemClipboardText(item), key: item.id));
        case 'edit':
          _startEditing(item);
        case 'reminder':
          unawaited(_pickReminderForItem(item));
        case 'tag':
          unawaited(_openAddTagDialog(item));
        case 'delete':
          unawaited(_deleteWithUndo(item));
      }
    });
  }

  String _dateLabel(DateTime raw) {
    final dt = raw.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(dt.year, dt.month, dt.day);
    final diff = today.difference(day).inDays;

    if (diff == 0) return widget.isRtl ? 'امروز' : 'Today';
    if (diff == 1) return widget.isRtl ? 'دیروز' : 'Yesterday';
    if (widget.isRtl) {
      return '${dt.year}/${dt.month.toString().padLeft(2, '0')}/${dt.day.toString().padLeft(2, '0')}';
    }
    return _dateFmt.format(dt);
  }

  bool _sameDay(DateTime a, DateTime b) {
    final la = a.toLocal();
    final lb = b.toLocal();
    return la.year == lb.year && la.month == lb.month && la.day == lb.day;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final timeline = _timelineItems;
    final pinned = _pinnedFrom(timeline);
    final hasFilter = _activeTag != null || _searchQuery.isNotEmpty;
    final showActiveFilterBar =
        _activeTag != null || (!_showSearch && _searchQuery.isNotEmpty);

    return Directionality(
      textDirection: _viewDirection,
      child: AnimatedSwitcher(
        duration: widget.animationsEnabled ? BriskDurations.normal : Duration.zero,
        switchInCurve: BriskCurves.snappy,
        switchOutCurve: BriskCurves.easeOut,
        child: _showInfoView
            ? KeyedSubtree(
                key: const ValueKey('saved-messages-info-view'),
                child: _buildInfoView(p),
              )
            : KeyedSubtree(
                key: const ValueKey('saved-messages-timeline-view'),
                child: ChatWallpaperLayer(
                  wallpaper: widget.wallpaper,
                  baseColor: p.chatBg,
                  accent: p.accent,
                  child: Material(
                    color: Colors.transparent,
                    child: Column(
                      children: [
                        _buildHeader(p),
                        _buildSearchPanel(p),
                        if (showActiveFilterBar) _buildActiveFilterBar(p),
                        if (pinned.isNotEmpty)
                          _buildPinnedBanner(p, pinned, timeline),
                        Expanded(
                          child: _buildTimeline(
                            p: p,
                            timeline: timeline,
                            hasFilter: hasFilter,
                          ),
                        ),
                        _buildComposer(p),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildHeader(BriskPalette p) {
    final total = widget.store.items.length;
    final animate = widget.animationsEnabled;

    final needsTopInset = widget.showBackButton || widget.reserveTrafficLightSpace;
    return Container(
      height: needsTopInset ? 82 : 58,
      padding: EdgeInsetsDirectional.fromSTEB(
        12,
        needsTopInset ? 28 : 6,
        10,
        0,
      ),
      decoration: BoxDecoration(
        color: p.headerBg,
        border: Border(bottom: BorderSide(color: p.divider)),
      ),
      child: Row(
        children: [
          if (widget.showBackButton)
            PressScale(
              enabled: animate,
              onTap: widget.onClose,
              child: Tooltip(
                message: _s.back,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 8,
                  ),
                  child: Icon(
                    widget.isRtl
                        ? Icons.arrow_forward_ios_rounded
                        : Icons.arrow_back_ios_new_rounded,
                    size: 17,
                    color: p.accent,
                  ),
                ),
              ),
            ),
          Expanded(
            child: Tooltip(
              message: _s.openInfoTooltip,
              waitDuration: const Duration(milliseconds: 500),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: const ValueKey('saved-messages-header-trigger'),
                  borderRadius: BorderRadius.circular(10),
                  hoverColor: p.hoverChat,
                  onTap: () => _toggleInfoView(true),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF47B8FF), Color(0xFF2186EB)],
                            ),
                          ),
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.bookmark_rounded,
                            size: 19,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _s.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                  letterSpacing: -0.1,
                                ),
                              ),
                              Text(
                                _s.headerSubtitle(total),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: p.mutedText,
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
            ),
          ),
          IconButton(
            tooltip: _s.searchTooltip,
            style: IconButton.styleFrom(
              hoverColor: p.hoverChat,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: Icon(
              Icons.search_rounded,
              size: 19,
              color: (_showSearch || _searchQuery.isNotEmpty)
                  ? p.accent
                  : p.mutedText,
            ),
            onPressed: _toggleSearch,
          ),
        ],
      ),
    );
  }

  Widget _buildInfoView(BriskPalette p) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryText = isDark ? const Color(0xFFF2F6FA) : const Color(0xFF141B22);
    final items = widget.store.items;

    final linkEntries = <({String url, String host, SavedMessageItem item})>[];
    for (final item in items) {
      if (item.kind == SavedItemKind.code) continue;
      for (final url in SavedMessagesStore.extractUrls(item.text)) {
        final host =
            Uri.tryParse(url)?.host.replaceFirst(RegExp(r'^www\.'), '') ?? url;
        linkEntries.add((url: url, host: host, item: item));
      }
    }
    final mediaFileItems = items.where(_isMediaOrFileItem).toList();
    final codeItems =
        items.where((e) => e.kind == SavedItemKind.code).toList();
    final checklistItems =
        items.where((e) => e.kind == SavedItemKind.checklist).toList();
    final tags = widget.store.allTags;
    final pinnedItems = items.where((e) => e.pinned).toList();
    final reminderItems = items.where((e) => e.reminderAt != null).toList()
      ..sort((a, b) => a.reminderAt!.compareTo(b.reminderAt!));

    final tabs = <({_SavedInfoTab tab, String label, int count})>[
      (tab: _SavedInfoTab.links, label: _s.linksTab, count: linkEntries.length),
      (
        tab: _SavedInfoTab.mediaFiles,
        label: _s.mediaFilesTab,
        count: mediaFileItems.length,
      ),
      (tab: _SavedInfoTab.code, label: _s.codeTab, count: codeItems.length),
      (
        tab: _SavedInfoTab.checklists,
        label: _s.checklistsTab,
        count: checklistItems.length,
      ),
      (tab: _SavedInfoTab.tags, label: _s.tagsLabel, count: tags.length),
      (
        tab: _SavedInfoTab.pinned,
        label: _s.pinnedTab,
        count: pinnedItems.length,
      ),
      (
        tab: _SavedInfoTab.reminders,
        label: _s.remindersTab,
        count: reminderItems.length,
      ),
      (tab: _SavedInfoTab.all, label: _s.allTab, count: items.length),
    ];

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            _toggleInfoView(false),
      },
      child: Focus(
        autofocus: true,
        child: Material(
          color: p.chatBg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Frosted header matching PeerProfileView, with extra macOS traffic-light clearance when narrow
              Container(
                height: (widget.showBackButton || widget.reserveTrafficLightSpace) ? 82 : 58,
                padding: EdgeInsetsDirectional.fromSTEB(
                  12,
                  (widget.showBackButton || widget.reserveTrafficLightSpace) ? 28 : 0,
                  12,
                  0,
                ),
                decoration: BoxDecoration(
                  color: p.headerBg,
                  border: Border(bottom: BorderSide(color: p.divider)),
                ),
                child: Row(
                  children: [
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: const ValueKey('saved-messages-info-back'),
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => _toggleInfoView(false),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                widget.isRtl
                                    ? Icons.arrow_forward_ios_rounded
                                    : Icons.arrow_back_ios_new_rounded,
                                size: 15,
                                color: p.accent,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _s.back,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: p.accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _s.infoTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: primaryText,
                          letterSpacing: -0.1,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Tooltip(
                      message: '${_s.back} (Esc)',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(7),
                        onTap: () => _toggleInfoView(false),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: p.surfaceElevated,
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(color: p.divider),
                          ),
                          child: Text(
                            'Esc',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: p.mutedText,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final sidePad = math.max(
                      20.0,
                      (constraints.maxWidth - 720.0) / 2,
                    );
                    return CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(sidePad, 26, sidePad, 0),
                          sliver: SliverToBoxAdapter(
                            child: Column(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: p.divider,
                                      width: 1.5,
                                    ),
                                  ),
                                  child: Container(
                                    width: 92,
                                    height: 92,
                                    decoration: const BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [
                                          Color(0xFF47B8FF),
                                          Color(0xFF2186EB),
                                        ],
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: const Icon(
                                      Icons.bookmark_rounded,
                                      size: 42,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  _s.title,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.35,
                                    color: primaryText,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  _s.infoSubtitle(
                                    total: items.length,
                                    pinned: pinnedItems.length,
                                    tags: tags.length,
                                    reminders: reminderItems.length,
                                  ),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: p.mutedText,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(sidePad, 22, sidePad, 0),
                          sliver: SliverToBoxAdapter(
                            child: Container(
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(color: p.divider),
                                ),
                              ),
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    for (final spec in tabs)
                                      _SavedInfoTabButton(
                                        key: ValueKey(
                                          'saved-info-tab-${spec.tab.name}',
                                        ),
                                        label: spec.label,
                                        count: spec.count,
                                        active: _infoTab == spec.tab,
                                        accent: p.accent,
                                        inactiveColor: p.mutedText,
                                        activeTextColor: primaryText,
                                        onTap: () => setState(
                                          () => _infoTab = spec.tab,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(sidePad, 16, sidePad, 32),
                          sliver: _buildInfoTabSliver(
                            p: p,
                            primaryText: primaryText,
                            isDark: isDark,
                            linkEntries: linkEntries,
                            mediaFileItems: mediaFileItems,
                            codeItems: codeItems,
                            checklistItems: checklistItems,
                            tags: tags,
                            pinnedItems: pinnedItems,
                            reminderItems: reminderItems,
                            allItems: items,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInfoTabSliver({
    required BriskPalette p,
    required Color primaryText,
    required bool isDark,
    required List<({String url, String host, SavedMessageItem item})>
        linkEntries,
    required List<SavedMessageItem> mediaFileItems,
    required List<SavedMessageItem> codeItems,
    required List<SavedMessageItem> checklistItems,
    required List<String> tags,
    required List<SavedMessageItem> pinnedItems,
    required List<SavedMessageItem> reminderItems,
    required List<SavedMessageItem> allItems,
  }) {
    Widget empty(IconData icon, String text) {
      return SliverToBoxAdapter(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 20),
          decoration: BoxDecoration(
            color: p.surfaceElevated.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.divider),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 32, color: p.mutedText.withValues(alpha: 0.7)),
              const SizedBox(height: 10),
              Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: p.mutedText),
              ),
            ],
          ),
        ),
      );
    }

    switch (_infoTab) {
      case _SavedInfoTab.links:
        if (linkEntries.isEmpty) {
          return empty(Icons.link_rounded, _s.emptyLinks);
        }
        return SliverList.separated(
          itemCount: linkEntries.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) {
            final entry = linkEntries[i];
            return _SavedInfoCard(
              p: p,
              onTap: () => _jumpToItemFromInfo(entry.item),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Icon(Icons.link_rounded, size: 19, color: p.accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.host,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: primaryText,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          entry.url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr,
                          style: TextStyle(fontSize: 11.5, color: p.accent),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _dateLabel(entry.item.createdAt),
                          style: TextStyle(fontSize: 10.5, color: p.mutedText),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: _s.copy,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.copy_rounded,
                      size: 16,
                      color: p.mutedText,
                    ),
                    onPressed: () => unawaited(_copyText(entry.url)),
                  ),
                  IconButton(
                    tooltip: _s.openLink,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.open_in_new_rounded,
                      size: 16,
                      color: p.accent,
                    ),
                    onPressed: () => unawaited(_openExternalUrl(entry.url)),
                  ),
                ],
              ),
            );
          },
        );

      case _SavedInfoTab.mediaFiles:
        if (mediaFileItems.isEmpty) {
          return empty(Icons.perm_media_outlined, _s.emptyMediaFiles);
        }
        return SliverList.separated(
          itemCount: mediaFileItems.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) {
            final item = mediaFileItems[i];
            final entries = _effectiveMediaEntries(item);
            if (entries.isEmpty) {
              return _buildInfoItemRow(
                p: p,
                item: item,
                primaryText: primaryText,
                iconOverride: Icons.insert_drive_file_outlined,
              );
            }
            final first = entries.first;
            final firstPath = first['path'] ?? '';
            final isImg = _isImageMediaEntry(first) && firstPath.isNotEmpty;
            final isVid = _isVideoMediaEntry(first);
            final displayTitle = item.text.trim().isNotEmpty
                ? item.text.trim()
                : (entries.length > 1
                    ? _s.albumSummary(entries.length)
                    : (isImg
                        ? _s.photoLabel
                        : (isVid
                            ? _s.videoLabel
                            : (first['filename']?.isNotEmpty == true
                                ? first['filename']!
                                : _s.fileLabel))));
            return _SavedInfoCard(
              p: p,
              onTap: () {
                if (isImg) {
                  unawaited(
                    _openSavedMediaLightbox(
                      path: firstPath,
                      caption: item.text,
                    ),
                  );
                } else {
                  _jumpToItemFromInfo(item);
                }
              },
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: isImg
                          ? Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.file(
                                  File(firstPath),
                                  fit: BoxFit.cover,
                                  cacheWidth: 160,
                                  errorBuilder: (_, _, _) => Container(
                                    color: p.accent.withValues(alpha: 0.12),
                                    child: Icon(
                                      Icons.broken_image_outlined,
                                      size: 20,
                                      color: p.mutedText,
                                    ),
                                  ),
                                ),
                                if (entries.length > 1)
                                  Positioned(
                                    right: 3,
                                    bottom: 3,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xBA000000),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        '${entries.length}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            )
                          : Container(
                              color: p.accent.withValues(alpha: 0.12),
                              alignment: Alignment.center,
                              child: Icon(
                                isVid
                                    ? Icons.videocam_rounded
                                    : Icons.insert_drive_file_outlined,
                                size: 22,
                                color: p.accent,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: primaryText,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            _dateLabel(item.createdAt),
                            if (!item.compressed)
                              (widget.isRtl ? 'کیفیت اصلی' : 'Original'),
                            for (final tag in item.tags.take(2)) '#$tag',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: p.mutedText),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: _s.jumpToMessage,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 16,
                      color: p.mutedText,
                    ),
                    onPressed: () => _jumpToItemFromInfo(item),
                  ),
                ],
              ),
            );
          },
        );

      case _SavedInfoTab.code:
        if (codeItems.isEmpty) {
          return empty(Icons.code_rounded, _s.emptyCode);
        }
        return SliverList.separated(
          itemCount: codeItems.length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (_, i) {
            final item = codeItems[i];
            return _SavedInfoCard(
              p: p,
              onTap: () => _jumpToItemFromInfo(item),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.code_rounded, size: 15, color: p.accent),
                      const SizedBox(width: 6),
                      Text(
                        _dateLabel(item.createdAt),
                        style: TextStyle(fontSize: 11, color: p.mutedText),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: _s.copy,
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.copy_rounded,
                          size: 15,
                          color: p.mutedText,
                        ),
                        onPressed: () => unawaited(_copyText(item.text)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: p.codeBg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: p.divider),
                    ),
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        item.text,
                        maxLines: 5,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Menlo',
                          fontFamilyFallback: _monoFonts,
                          fontSize: 11.5,
                          height: 1.4,
                          color: isDark
                              ? const Color(0xFFE6EDF5)
                              : const Color(0xFF1A222B),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );

      case _SavedInfoTab.checklists:
        if (checklistItems.isEmpty) {
          return empty(Icons.checklist_rounded, _s.emptyChecklists);
        }
        return SliverList.separated(
          itemCount: checklistItems.length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (_, i) {
            final item = checklistItems[i];
            final total = item.checklist.length;
            final done = item.checklist.where((e) => e.done).length;
            final ratio = total == 0 ? 0.0 : done / total;
            final allDone = total > 0 && done == total;
            final completeColor = const Color(0xFF2EA67D);

            return _SavedInfoCard(
              p: p,
              onTap: () => _jumpToItemFromInfo(item),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.checklist_rounded,
                        size: 18,
                        color: allDone ? completeColor : p.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          item.text.trim().isEmpty
                              ? _s.checklistLabel
                              : item.text.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: primaryText,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: (allDone ? completeColor : p.accent)
                              .withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '$done/$total',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: allDone ? completeColor : p.accent,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      minHeight: 4,
                      value: ratio,
                      backgroundColor: p.divider,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        allDone ? completeColor : p.accent,
                      ),
                    ),
                  ),
                  if (item.checklist.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      item.checklist
                          .take(3)
                          .map((e) => '${e.done ? '✓' : '○'} ${e.text}')
                          .join('  ·  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: p.mutedText),
                    ),
                  ],
                ],
              ),
            );
          },
        );

      case _SavedInfoTab.tags:
        if (tags.isEmpty) {
          return empty(Icons.tag_rounded, _s.emptyTags);
        }
        return SliverList.separated(
          itemCount: tags.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (_, i) {
            final tag = tags[i];
            final count = widget.store.tagCounts[tag] ?? 0;
            return _SavedInfoCard(
              p: p,
              onTap: () => _jumpToTagFromInfo(tag),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    alignment: Alignment.center,
                    child: Icon(Icons.tag_rounded, size: 17, color: p.accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '#$tag',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: primaryText,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: p.searchFill,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: p.mutedText,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    widget.isRtl
                        ? Icons.chevron_left_rounded
                        : Icons.chevron_right_rounded,
                    size: 18,
                    color: p.mutedText,
                  ),
                ],
              ),
            );
          },
        );

      case _SavedInfoTab.pinned:
        if (pinnedItems.isEmpty) {
          return empty(Icons.push_pin_outlined, _s.emptyPinned);
        }
        return SliverList.separated(
          itemCount: pinnedItems.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) => _buildInfoItemRow(
            p: p,
            item: pinnedItems[i],
            primaryText: primaryText,
            iconOverride: Icons.push_pin_rounded,
          ),
        );

      case _SavedInfoTab.reminders:
        if (reminderItems.isEmpty) {
          return empty(Icons.alarm_outlined, _s.emptyReminders);
        }
        return SliverList.separated(
          itemCount: reminderItems.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) {
            final item = reminderItems[i];
            final isOverdue = item.reminderAt!.isBefore(DateTime.now());
            final badgeColor =
                isOverdue ? const Color(0xFFE0626E) : const Color(0xFFE59738);
            return _SavedInfoCard(
              p: p,
              onTap: () => _jumpToItemFromInfo(item),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      isOverdue ? Icons.alarm_rounded : Icons.schedule_rounded,
                      size: 18,
                      color: badgeColor,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _itemPreviewText(item),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: primaryText,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _s.formatReminder(
                            item.reminderAt!,
                            overdue: isOverdue,
                          ),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: badgeColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );

      case _SavedInfoTab.all:
        if (allItems.isEmpty) {
          return empty(Icons.bookmark_border_rounded, _s.emptyTitle);
        }
        return SliverList.separated(
          itemCount: allItems.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) => _buildInfoItemRow(
            p: p,
            item: allItems[i],
            primaryText: primaryText,
          ),
        );
    }
  }

  Widget _buildInfoItemRow({
    required BriskPalette p,
    required SavedMessageItem item,
    required Color primaryText,
    IconData? iconOverride,
  }) {
    final icon = iconOverride ??
        switch (item.kind) {
          SavedItemKind.note => Icons.sticky_note_2_outlined,
          SavedItemKind.link => Icons.link_rounded,
          SavedItemKind.code => Icons.code_rounded,
          SavedItemKind.checklist => Icons.checklist_rounded,
          SavedItemKind.forwarded => Icons.forward_rounded,
          SavedItemKind.media => Icons.perm_media_outlined,
        };
    return _SavedInfoCard(
      p: p,
      onTap: () => _jumpToItemFromInfo(item),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: p.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 17, color: p.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _itemPreviewText(item),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: primaryText,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    _dateLabel(item.createdAt),
                    if (item.sourceSender != null) item.sourceSender!,
                    for (final tag in item.tags.take(3)) '#$tag',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: p.mutedText),
                ),
              ],
            ),
          ),
          if (item.pinned)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: BriskPinGlyph(size: 12, color: p.mutedText),
            ),
        ],
      ),
    );
  }

  Widget _buildSearchPanel(BriskPalette p) {
    final animate = widget.animationsEnabled;
    final tags = widget.store.allTags;

    return AnimatedSize(
      duration: animate ? BriskDurations.fast : Duration.zero,
      curve: BriskCurves.easeOut,
      child: _showSearch
          ? Container(
              padding: const EdgeInsets.fromLTRB(14, 7, 14, 8),
              decoration: BoxDecoration(
                color: p.headerBg,
                border: Border(bottom: BorderSide(color: p.divider)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 34,
                    child: TextField(
                      controller: _searchController,
                      focusNode: _searchFocus,
                      style: const TextStyle(fontSize: 12.5),
                      decoration: InputDecoration(
                        hintText: _s.searchHint,
                        prefixIcon: const Icon(Icons.search_rounded, size: 16),
                        suffixIcon: IconButton(
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.close_rounded, size: 16),
                          onPressed: () {
                            if (_searchController.text.isNotEmpty) {
                              _searchController.clear();
                            } else {
                              _toggleSearch();
                            }
                          },
                        ),
                        isDense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 10),
                      ),
                    ),
                  ),
                  if (tags.isNotEmpty) ...[
                    const SizedBox(height: 7),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final tag in tags) ...[
                            _FilterTagChip(
                              label: '#$tag',
                              count: widget.store.tagCounts[tag] ?? 0,
                              selected: _activeTag == tag,
                              onTap: () => _toggleTagFilter(tag),
                            ),
                            const SizedBox(width: 6),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            )
          : const SizedBox.shrink(),
    );
  }

  Widget _buildActiveFilterBar(BriskPalette p) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      decoration: BoxDecoration(
        color: p.headerBg.withValues(alpha: 0.94),
        border: Border(bottom: BorderSide(color: p.divider)),
      ),
      child: Row(
        children: [
          Icon(Icons.filter_list_rounded, size: 14, color: p.accent),
          const SizedBox(width: 7),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (_activeTag != null)
                    _DismissibleFilterPill(
                      label: '#$_activeTag',
                      color: p.accent,
                      isDark: isDark,
                      onDismiss: () => setState(() => _activeTag = null),
                    ),
                  if (_activeTag != null &&
                      !_showSearch &&
                      _searchQuery.isNotEmpty)
                    const SizedBox(width: 6),
                  if (!_showSearch && _searchQuery.isNotEmpty)
                    _DismissibleFilterPill(
                      label: '"$_searchQuery"',
                      color: p.mutedText,
                      isDark: isDark,
                      onDismiss: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                    ),
                ],
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: _clearAllFilters,
            child: Text(
              _s.clear,
              style: TextStyle(fontSize: 11.5, color: p.accent),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPinnedBanner(
    BriskPalette p,
    List<SavedMessageItem> pinned,
    List<SavedMessageItem> timeline,
  ) {
    final safeIdx = _pinnedCycleIndex % pinned.length;
    final focused = pinned[safeIdx];

    return Material(
      color: p.headerBg.withValues(alpha: 0.96),
      child: InkWell(
        onTap: () {
          _scrollToItem(focused, timeline);
          if (pinned.length > 1) {
            setState(() {
              _pinnedCycleIndex = (safeIdx + 1) % pinned.length;
            });
          }
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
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
                      pinned.length > 1
                          ? '${_s.pinnedMessage} · ${safeIdx + 1}/${pinned.length}'
                          : _s.pinnedMessage,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: p.accent,
                      ),
                    ),
                    Text(
                      _itemPreviewText(focused),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: _s.unpin,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close_rounded, size: 15),
                onPressed: () =>
                    unawaited(widget.store.togglePin(focused.id)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTimeline({
    required BriskPalette p,
    required List<SavedMessageItem> timeline,
    required bool hasFilter,
  }) {
    if (timeline.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                decoration: BoxDecoration(
                  color: p.datePillBg,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      hasFilter ? _s.emptyFilteredTitle : _s.emptyTitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: p.datePillText,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      hasFilter ? _s.emptyFilteredSubtitle : _s.emptySubtitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: p.datePillText.withValues(alpha: 0.82),
                      ),
                    ),
                  ],
                ),
              ),
              if (hasFilter) ...[
                const SizedBox(height: 10),
                FilledButton.tonal(
                  onPressed: _clearAllFilters,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(_s.clearFilters),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Stack(
      children: [
        ListView.builder(
          controller: _scrollController,
          reverse: true,
          padding: const EdgeInsets.symmetric(vertical: 10),
          itemCount: timeline.length,
          itemBuilder: (_, reverseIndex) {
            final idx = timeline.length - 1 - reverseIndex;
            final item = timeline[idx];
            final prev = idx > 0 ? timeline[idx - 1] : null;
            final next = idx + 1 < timeline.length ? timeline[idx + 1] : null;

            final groupedWithPrev = prev != null &&
                item.createdAt.difference(prev.createdAt).inMilliseconds.abs() <
                    5 * 60 * 1000 &&
                _sameDay(prev.createdAt, item.createdAt);
            final groupedWithNext = next != null &&
                next.createdAt.difference(item.createdAt).inMilliseconds.abs() <
                    5 * 60 * 1000 &&
                _sameDay(item.createdAt, next.createdAt);
            final showDateSep =
                prev == null || !_sameDay(prev.createdAt, item.createdAt);

            final itemKey =
                _itemKeys.putIfAbsent(item.id, () => GlobalKey());

            return Column(
              key: ValueKey('saved-row-${item.id}'),
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showDateSep)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: p.datePillBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _dateLabel(item.createdAt),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: p.datePillText,
                        ),
                      ),
                    ),
                  ),
                KeyedSubtree(
                  key: itemKey,
                  child: _buildSavedBubble(
                    p: p,
                    item: item,
                    groupedWithPrev: groupedWithPrev,
                    groupedWithNext: groupedWithNext,
                    animateEntrance: reverseIndex < 3,
                  ),
                ),
              ],
            );
          },
        ),
        Positioned(
          bottom: 14,
          right: widget.isRtl ? null : 16,
          left: widget.isRtl ? 16 : null,
          child: ScrollToBottomFab(
            visible: _showScrollToBottom,
            unreadCount: 0,
            enabled: widget.animationsEnabled,
            backgroundColor: p.surfaceElevated,
            iconColor: p.mutedText,
            borderColor: p.divider,
            badgeColor: p.accent,
            onTap: _scrollToBottom,
          ),
        ),
      ],
    );
  }

  Widget _buildSavedBubble({
    required BriskPalette p,
    required SavedMessageItem item,
    required bool groupedWithPrev,
    required bool groupedWithNext,
    required bool animateEntrance,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bodyColor = p.outgoingText;
    final metaColor = p.outgoingMeta;
    final isLightBubble = bodyColor.computeLuminance() < 0.5;
    final readTickColor =
        Theme.of(context).brightness == Brightness.light ? bodyColor : p.accent;
    final isHighlighted = _highlightedItemId == item.id;

    final rOuter = widget.bubbleRadius;
    final rInner = (widget.bubbleRadius * 0.34).clamp(4.0, 8.0);
    final showTail = !groupedWithNext;

    final radius = BorderRadiusDirectional.only(
      topStart: Radius.circular(rOuter),
      topEnd: Radius.circular(groupedWithPrev ? rInner : rOuter),
      bottomStart: Radius.circular(rOuter),
      bottomEnd: Radius.circular(showTail ? 3 : rInner),
    );

    final hasForwardedHeader = item.kind == SavedItemKind.forwarded ||
        (item.sourceSender != null && item.sourceSender!.trim().isNotEmpty) ||
        (item.sourceRoom != null && item.sourceRoom!.trim().isNotEmpty);
    final isCode = item.kind == SavedItemKind.code;
    final isChecklist = item.kind == SavedItemKind.checklist;
    final mediaEntries = _effectiveMediaEntries(item);
    final isMedia = mediaEntries.isNotEmpty;
    final isAlbum = mediaEntries.length > 1;
    final isVisualMedia = isMedia &&
        (isAlbum || _isImageMediaEntry(mediaEntries.first));
    final hasCaption = item.text.trim().isNotEmpty;
    final urls = isCode
        ? const <String>[]
        : SavedMessagesStore.extractUrls(item.text).take(2).toList();
    final hasReminder = item.reminderAt != null;
    final isOverdue =
        hasReminder && item.reminderAt!.isBefore(DateTime.now());
    final hasTags = item.tags.isNotEmpty;

    final isSinglePlain = !hasForwardedHeader &&
        !isCode &&
        !isChecklist &&
        !isMedia &&
        urls.isEmpty &&
        !hasReminder &&
        !hasTags;

    final overlayMetaOnMedia = isVisualMedia &&
        !hasCaption &&
        !hasTags &&
        !hasReminder &&
        urls.isEmpty;

    final textDir = BidiDetector.detect(
      item.text,
      fallback: _viewDirection,
    );

    final metaRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (item.pinned) ...[
          BriskPinGlyph(
            size: 10.5,
            color: overlayMetaOnMedia ? Colors.white : metaColor,
          ),
          const SizedBox(width: 4),
        ],
        Text(
          _timeFmt.format(item.createdAt.toLocal()),
          style: TextStyle(
            fontSize: 10,
            color: overlayMetaOnMedia ? Colors.white : metaColor,
          ),
        ),
        const SizedBox(width: 3),
        BriskDeliveryTick(
          status: DeliveryStatus.read,
          size: 12.5,
          color: overlayMetaOnMedia ? Colors.white : metaColor,
          readColor: overlayMetaOnMedia ? const Color(0xFFB3E5FF) : readTickColor,
          animate: widget.animationsEnabled,
        ),
      ],
    );

    final bubble = Stack(
      clipBehavior: Clip.none,
      children: [
        AnimatedContainer(
          duration: widget.animationsEnabled ? BriskDurations.normal : Duration.zero,
          padding: isVisualMedia
              ? const EdgeInsets.all(3)
              : const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [p.outgoingBubbleTop, p.outgoingBubbleBottom],
            ),
            borderRadius: radius,
            border: isHighlighted
                ? Border.all(
                    color: isLightBubble ? p.accent : Colors.white.withValues(alpha: 0.72),
                    width: 1.4,
                  )
                : null,
            boxShadow: isHighlighted
                ? [
                    BoxShadow(
                      color: p.accent.withValues(alpha: 0.35),
                      blurRadius: 14,
                    ),
                  ]
                : null,
          ),
          child: Column(
            crossAxisAlignment: isSinglePlain && textDir == TextDirection.rtl
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasForwardedHeader)
                Container(
                  margin: EdgeInsets.only(
                    left: isVisualMedia ? 6 : 0,
                    right: isVisualMedia ? 6 : 0,
                    top: isVisualMedia ? 4 : 0,
                    bottom: 6,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(
                      alpha: isLightBubble ? 0.06 : 0.14,
                    ),
                    border: BorderDirectional(
                      start: BorderSide(
                        color: bodyColor.withValues(alpha: 0.72),
                        width: 2.6,
                      ),
                    ),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.forward_rounded,
                        size: 12.5,
                        color: bodyColor.withValues(alpha: 0.85),
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          _s.forwardedFrom(
                            sender: item.sourceSender,
                            room: item.sourceRoom,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: bodyColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (isMedia) ...[
                if (isVisualMedia)
                  Stack(
                    children: [
                      _buildSavedMediaContent(
                        p: p,
                        item: item,
                        entries: mediaEntries,
                        bodyColor: bodyColor,
                        metaColor: metaColor,
                        isLightBubble: isLightBubble,
                        innerRadius: (rOuter - 3).clamp(6.0, 14.0),
                      ),
                      if (overlayMetaOnMedia)
                        PositionedDirectional(
                          bottom: 7,
                          end: 7,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0x99000000),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: metaRow,
                          ),
                        ),
                    ],
                  )
                else
                  _buildSavedMediaContent(
                    p: p,
                    item: item,
                    entries: mediaEntries,
                    bodyColor: bodyColor,
                    metaColor: metaColor,
                    isLightBubble: isLightBubble,
                    innerRadius: 10,
                  ),
                if (hasCaption)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      isVisualMedia ? 8 : 0,
                      6,
                      isVisualMedia ? 8 : 0,
                      0,
                    ),
                    child: Directionality(
                      textDirection: textDir,
                      child: _MentionRichText(
                        text: item.text,
                        textDirection: textDir,
                        style: TextStyle(
                          fontSize: widget.fontSize,
                          height: 1.38,
                          color: bodyColor,
                        ),
                        mentionColor: isLightBubble
                            ? p.accent
                            : const Color(0xFFB3E5FF),
                        mentionBgColor: isLightBubble
                            ? p.accent.withValues(alpha: 0.12)
                            : Colors.white.withValues(alpha: 0.14),
                        onMentionTap: widget.onMentionTap,
                        mentionResolver: widget.mentionResolver,
                      ),
                    ),
                  ),
                for (final url in urls)
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: isVisualMedia ? 8 : 0,
                    ),
                    child: _BubbleLinkChip(
                      url: url,
                      textColor: bodyColor,
                      isLightBubble: isLightBubble,
                      onTap: () => unawaited(_copyText(url)),
                    ),
                  ),
              ] else if (isCode)
                _buildCodeBlock(
                  p: p,
                  item: item,
                  isDark: isDark,
                )
              else if (isChecklist)
                _buildChecklistContent(
                  p: p,
                  item: item,
                  bodyColor: bodyColor,
                  metaColor: metaColor,
                  isLightBubble: isLightBubble,
                )
              else if (isSinglePlain)
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 10,
                  runSpacing: 2,
                  children: [
                    Directionality(
                      textDirection: textDir,
                      child: _MentionRichText(
                        text: item.text,
                        textDirection: textDir,
                        style: TextStyle(
                          fontSize: widget.fontSize,
                          height: 1.38,
                          color: bodyColor,
                        ),
                        mentionColor: isLightBubble
                            ? p.accent
                            : const Color(0xFFB3E5FF),
                        mentionBgColor: isLightBubble
                            ? p.accent.withValues(alpha: 0.12)
                            : Colors.white.withValues(alpha: 0.14),
                        onMentionTap: widget.onMentionTap,
                        mentionResolver: widget.mentionResolver,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 1),
                      child: metaRow,
                    ),
                  ],
                )
              else ...[
                Directionality(
                  textDirection: textDir,
                  child: _MentionRichText(
                    text: item.text,
                    textDirection: textDir,
                    style: TextStyle(
                      fontSize: widget.fontSize,
                      height: 1.38,
                      color: bodyColor,
                    ),
                    mentionColor:
                        isLightBubble ? p.accent : const Color(0xFFB3E5FF),
                    mentionBgColor: isLightBubble
                        ? p.accent.withValues(alpha: 0.12)
                        : Colors.white.withValues(alpha: 0.14),
                    onMentionTap: widget.onMentionTap,
                    mentionResolver: widget.mentionResolver,
                  ),
                ),
                for (final url in urls)
                  _BubbleLinkChip(
                    url: url,
                    textColor: bodyColor,
                    isLightBubble: isLightBubble,
                    onTap: () => unawaited(_copyText(url)),
                  ),
              ],
              if (!isSinglePlain && !overlayMetaOnMedia) ...[
                if (hasTags || hasReminder)
                  Padding(
                    padding: EdgeInsets.only(
                      top: 6,
                      left: isVisualMedia ? 8 : 0,
                      right: isVisualMedia ? 8 : 0,
                    ),
                    child: Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final tag in item.tags)
                          _BubbleTagChip(
                            tag: tag,
                            active: _activeTag == tag,
                            textColor: bodyColor,
                            isLightBubble: isLightBubble,
                            onTap: () => _toggleTagFilter(tag),
                          ),
                        if (hasReminder)
                          _BubbleReminderPill(
                            label: _s.formatReminder(
                              item.reminderAt!,
                              overdue: isOverdue,
                            ),
                            overdue: isOverdue,
                            isLightBubble: isLightBubble,
                            onTap: () => unawaited(_pickReminderForItem(item)),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 4),
                Padding(
                  padding: EdgeInsets.only(
                    left: isVisualMedia ? 8 : 0,
                    right: isVisualMedia ? 8 : 0,
                    bottom: isVisualMedia ? 4 : 0,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    widthFactor: 1.0,
                    child: metaRow,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (showTail)
          Positioned.directional(
            textDirection: _viewDirection,
            bottom: 0,
            end: -5.0,
            child: BriskBubbleTail(
              isOutgoing: !widget.isRtl,
              color: p.outgoingBubbleBottom,
              size: const Size(7, 11),
            ),
          ),
      ],
    );

    return BubbleEntrance(
      enabled: widget.animationsEnabled && animateEntrance,
      isOwn: true,
      child: GestureDetector(
        onSecondaryTapDown: (d) =>
            _showBubbleContextMenu(item, d.globalPosition),
        onLongPressStart: (d) =>
            _showBubbleContextMenu(item, d.globalPosition),
        child: Padding(
          padding: EdgeInsets.only(
            top: groupedWithPrev ? 2 : 7,
            left: 18,
            right: 18,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: isCode ? 720 : (isVisualMedia ? 380 : 520),
                  ),
                  child: bubble,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSavedMediaContent({
    required BriskPalette p,
    required SavedMessageItem item,
    required List<Map<String, String>> entries,
    required Color bodyColor,
    required Color metaColor,
    required bool isLightBubble,
    required double innerRadius,
  }) {
    if (entries.length > 1) {
      return _buildMediaAlbumGrid(
        p: p,
        item: item,
        entries: entries,
        innerRadius: innerRadius,
      );
    }

    final entry = entries.first;
    final path = entry['path'] ?? '';
    final filename = entry['filename'] ?? '';

    if (_isImageMediaEntry(entry)) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(innerRadius),
        child: GestureDetector(
          onTap: () => unawaited(
            _openSavedMediaLightbox(path: path, caption: item.text),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: 160,
              minHeight: 110,
              maxWidth: 374,
              maxHeight: 340,
            ),
            child: Image.file(
              File(path),
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => Container(
                width: 240,
                height: 150,
                color: Colors.black.withValues(alpha: isLightBubble ? 0.06 : 0.2),
                alignment: Alignment.center,
                child: Icon(
                  Icons.broken_image_outlined,
                  size: 36,
                  color: metaColor,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final isVideo = _isVideoMediaEntry(entry);
    final ext = filename.contains('.')
        ? filename.split('.').last.toUpperCase()
        : (isVideo ? 'VIDEO' : 'FILE');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => unawaited(_openLocalFile(path)),
        child: Container(
          constraints: const BoxConstraints(minWidth: 210, maxWidth: 340),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: isLightBubble ? 0.05 : 0.16),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: bodyColor.withValues(alpha: isLightBubble ? 0.12 : 0.20),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(
                  isVideo
                      ? Icons.play_arrow_rounded
                      : Icons.insert_drive_file_rounded,
                  size: isVideo ? 26 : 22,
                  color: bodyColor,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      filename.isNotEmpty
                          ? filename
                          : (isVideo ? _s.videoLabel : _s.fileLabel),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: bodyColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      ext.length > 6 ? ext.substring(0, 6) : ext,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: metaColor,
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

  Widget _buildMediaAlbumGrid({
    required BriskPalette p,
    required SavedMessageItem item,
    required List<Map<String, String>> entries,
    required double innerRadius,
  }) {
    const gap = 2.0;

    Widget tile(Map<String, String> entry, {int extraCount = 0}) {
      final path = entry['path'] ?? '';
      final isImg = _isImageMediaEntry(entry);
      final isVid = _isVideoMediaEntry(entry);
      return GestureDetector(
        onTap: () {
          if (isImg) {
            unawaited(
              _openSavedMediaLightbox(path: path, caption: item.text),
            );
          } else {
            unawaited(_openLocalFile(path));
          }
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (isImg)
              Image.file(
                File(path),
                fit: BoxFit.cover,
                cacheWidth: 420,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => Container(
                  color: const Color(0xFF1A2530),
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.broken_image_outlined,
                    size: 28,
                    color: Colors.white54,
                  ),
                ),
              )
            else
              Container(
                color: const Color(0xFF1A2530),
                alignment: Alignment.center,
                child: Icon(
                  isVid
                      ? Icons.play_circle_outline_rounded
                      : Icons.insert_drive_file_outlined,
                  size: 30,
                  color: Colors.white70,
                ),
              ),
            if (extraCount > 0)
              Container(
                color: const Color(0x99000000),
                alignment: Alignment.center,
                child: Text(
                  '+$extraCount',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ),
      );
    }

    final count = entries.length;
    final Widget grid;
    if (count == 2) {
      grid = SizedBox(
        width: 340,
        height: 196,
        child: Row(
          children: [
            Expanded(child: tile(entries[0])),
            const SizedBox(width: gap),
            Expanded(child: tile(entries[1])),
          ],
        ),
      );
    } else if (count == 3) {
      grid = SizedBox(
        width: 340,
        height: 240,
        child: Row(
          children: [
            Expanded(flex: 3, child: tile(entries[0])),
            const SizedBox(width: gap),
            Expanded(
              flex: 2,
              child: Column(
                children: [
                  Expanded(child: tile(entries[1])),
                  const SizedBox(height: gap),
                  Expanded(child: tile(entries[2])),
                ],
              ),
            ),
          ],
        ),
      );
    } else {
      final extra = count > 4 ? count - 4 : 0;
      grid = SizedBox(
        width: 340,
        height: 256,
        child: Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  Expanded(child: tile(entries[0])),
                  const SizedBox(width: gap),
                  Expanded(child: tile(entries[1])),
                ],
              ),
            ),
            const SizedBox(height: gap),
            Expanded(
              child: Row(
                children: [
                  Expanded(child: tile(entries[2])),
                  const SizedBox(width: gap),
                  Expanded(child: tile(entries[3], extraCount: extra)),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(innerRadius),
      child: grid,
    );
  }

  Widget _buildCodeBlock({
    required BriskPalette p,
    required SavedMessageItem item,
    required bool isDark,
  }) {
    final copied = _justCopiedKey == 'code-${item.id}';
    final codeTextColor =
        isDark ? const Color(0xFFE6EDF5) : const Color(0xFF1A222B);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 1, bottom: 2),
      decoration: BoxDecoration(
        color: p.codeBg,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: p.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            child: Row(
              children: [
                Text(
                  'code',
                  style: TextStyle(
                    fontSize: 10,
                    color: p.mutedText,
                    fontFamily: 'Menlo',
                    fontFamilyFallback: _monoFonts,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: Icon(
                    copied ? Icons.check_rounded : Icons.copy_rounded,
                    size: 12,
                  ),
                  label: Text(
                    copied ? _s.copied : _s.copy,
                    style: const TextStyle(fontSize: 11),
                  ),
                  onPressed: () =>
                      unawaited(_copyText(item.text, key: 'code-${item.id}')),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: p.divider),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(10),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: SelectableText(
                item.text,
                style: TextStyle(
                  fontFamily: 'Menlo',
                  fontFamilyFallback: _monoFonts,
                  fontSize: 12,
                  height: 1.4,
                  color: codeTextColor,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChecklistContent({
    required BriskPalette p,
    required SavedMessageItem item,
    required Color bodyColor,
    required Color metaColor,
    required bool isLightBubble,
  }) {
    final total = item.checklist.length;
    final done = item.checklist.where((e) => e.done).length;
    final allDone = total > 0 && done == total;
    final ratio = total == 0 ? 0.0 : done / total;
    final title = item.text.trim();
    final titleDir = BidiDetector.detect(
      title.isEmpty ? _s.checklistLabel : title,
      fallback: _viewDirection,
    );
    final completeColor =
        isLightBubble ? const Color(0xFF1E7E5A) : const Color(0xFF69E5B2);

    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 210),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Directionality(
                  textDirection: titleDir,
                  child: Text(
                    title.isEmpty ? _s.checklistLabel : title,
                    textDirection: titleDir,
                    style: TextStyle(
                      fontSize: widget.fontSize,
                      fontWeight: FontWeight.w600,
                      color: bodyColor,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: allDone
                      ? completeColor.withValues(alpha: 0.22)
                      : Colors.black
                          .withValues(alpha: isLightBubble ? 0.08 : 0.18),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$done/$total',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: allDone ? completeColor : bodyColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          if (total > 0) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: SizedBox(
                height: 2.5,
                child: LinearProgressIndicator(
                  value: ratio,
                  backgroundColor:
                      bodyColor.withValues(alpha: isLightBubble ? 0.14 : 0.18),
                  valueColor: AlwaysStoppedAnimation<Color>(
                    allDone
                        ? completeColor
                        : bodyColor.withValues(alpha: 0.85),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
          ],
          for (final entry in item.checklist)
            InkWell(
              borderRadius: BorderRadius.circular(7),
              onTap: () => unawaited(
                widget.store.toggleChecklistItem(item.id, entry.id),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3.5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1.5),
                      child: AnimatedContainer(
                        duration: widget.animationsEnabled
                            ? BriskDurations.fast
                            : Duration.zero,
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          color: entry.done
                              ? (isLightBubble
                                  ? const Color(0xFF1E7E5A)
                                  : Colors.white)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(4.5),
                          border: Border.all(
                            color: entry.done
                                ? (isLightBubble
                                    ? const Color(0xFF1E7E5A)
                                    : Colors.white)
                                : bodyColor.withValues(alpha: 0.65),
                            width: 1.4,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: entry.done
                            ? Icon(
                                Icons.check_rounded,
                                size: 12,
                                color: isLightBubble
                                    ? Colors.white
                                    : p.outgoingBubbleBottom,
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Directionality(
                        textDirection: BidiDetector.detect(
                          entry.text,
                          fallback: _viewDirection,
                        ),
                        child: Text(
                          entry.text,
                          style: TextStyle(
                            fontSize: (widget.fontSize - 0.3).clamp(11.5, 16.0),
                            height: 1.32,
                            color: entry.done ? metaColor : bodyColor,
                            decoration:
                                entry.done ? TextDecoration.lineThrough : null,
                            decorationColor: metaColor,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildComposer(BriskPalette p) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final animate = widget.animationsEnabled;
    final editing = _editingItem;
    final isEditing = editing != null;
    final canSend = _canSubmitDraft;
    final text = _composerController.text;
    final isMultiline = text.contains('\n');
    final inputDir = _composerMode == _ComposerMode.code
        ? TextDirection.ltr
        : BidiDetector.detect(text, fallback: _viewDirection);
    final previewTags = _draftPreviewTags;
    final hasExtraStrip = (!isEditing &&
            (_composerMode != _ComposerMode.note || _draftReminderAt != null)) ||
        previewTags.isNotEmpty;

    final hintText = isEditing
        ? (editing.hasMedia || editing.kind == SavedItemKind.media
            ? _s.captionHint
            : (editing.kind == SavedItemKind.code
                ? _s.codeHint
                : _s.messageHint))
        : switch (_composerMode) {
            _ComposerMode.note => _s.messageHint,
            _ComposerMode.code => _s.codeHint,
            _ComposerMode.checklist => _s.checklistItemsHint,
          };

    final editingPreview = isEditing ? _itemPreviewText(editing) : '';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedSize(
          duration: animate ? BriskDurations.fast : Duration.zero,
          curve: BriskCurves.easeOut,
          child: AnimatedSwitcher(
            duration: animate ? BriskDurations.fast : Duration.zero,
            switchInCurve: BriskCurves.easeOut,
            switchOutCurve: BriskCurves.easeOut,
            child: isEditing
                ? Container(
                    key: ValueKey('editing-banner-${editing.id}'),
                    padding: const EdgeInsets.fromLTRB(14, 7, 8, 7),
                    decoration: BoxDecoration(
                      color: p.headerBg,
                      border: Border(top: BorderSide(color: p.divider)),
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
                        Icon(Icons.edit_rounded, size: 16, color: p.accent),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _s.editMessageTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: p.accent,
                                  height: 1.2,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                editingPreview,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textDirection: BidiDetector.detect(
                                  editingPreview,
                                  fallback: _viewDirection,
                                ),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.mutedText,
                                  height: 1.25,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: _s.cancel,
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close_rounded, size: 16),
                          onPressed: _cancelEditing,
                        ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(key: ValueKey('editing-banner-empty')),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          decoration: BoxDecoration(
            color: p.headerBg,
            border: Border(top: BorderSide(color: p.divider)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hasExtraStrip)
                Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        if (!isEditing && _composerMode != _ComposerMode.note) ...[
                          _DismissibleFilterPill(
                            label: _composerMode == _ComposerMode.code
                                ? _s.codeLabel
                                : _s.checklistLabel,
                            icon: _composerMode == _ComposerMode.code
                                ? Icons.code_rounded
                                : Icons.checklist_rounded,
                            color: p.accent,
                            isDark: isDark,
                            onDismiss: () => setState(
                              () => _composerMode = _ComposerMode.note,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (!isEditing && _draftReminderAt != null) ...[
                          _DismissibleFilterPill(
                            label: _s.formatReminder(
                              _draftReminderAt!,
                              overdue:
                                  _draftReminderAt!.isBefore(DateTime.now()),
                            ),
                            icon: Icons.alarm_on_rounded,
                            color: const Color(0xFFE59738),
                            isDark: isDark,
                            onDismiss: () =>
                                setState(() => _draftReminderAt = null),
                          ),
                          const SizedBox(width: 6),
                        ],
                        for (final tag in previewTags) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: p.accent.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '#$tag',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: p.accent,
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                        ],
                      ],
                    ),
                  ),
                ),
              if (!isEditing && _composerMode == _ComposerMode.checklist)
                Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Container(
                    height: 34,
                    decoration: BoxDecoration(
                      color: p.searchFill,
                      borderRadius: BorderRadius.circular(17),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : Colors.black.withValues(alpha: 0.08),
                      ),
                    ),
                    child: TextField(
                      controller: _checklistTitleController,
                      textDirection: BidiDetector.detect(
                        _checklistTitleController.text,
                        fallback: _viewDirection,
                      ),
                      style: TextStyle(
                        fontSize: widget.fontSize - 0.3,
                        fontWeight: FontWeight.w500,
                      ),
                      decoration: InputDecoration(
                        filled: false,
                        hintText: _s.checklistTitleHint,
                        hintStyle:
                            TextStyle(fontSize: 12.5, color: p.mutedText),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                      ),
                    ),
                  ),
                ),
              Row(
                crossAxisAlignment: isMultiline
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 36,
                    height: 36,
                    child: PopupMenuButton<_ComposerMenuAction>(
                      enabled: !isEditing,
                      tooltip: _s.composeOptions,
                      padding: EdgeInsets.zero,
                      position: PopupMenuPosition.over,
                      offset: const Offset(0, -10),
                      icon: Icon(
                        Icons.add_circle_outline_rounded,
                        color: isEditing
                            ? p.mutedText.withValues(alpha: 0.45)
                            : ((_composerMode != _ComposerMode.note ||
                                    _draftReminderAt != null)
                                ? p.accent
                                : p.mutedText),
                        size: 21,
                      ),
                      onSelected: (action) {
                        switch (action) {
                          case _ComposerMenuAction.note:
                            setState(() => _composerMode = _ComposerMode.note);
                            _composerFocus.requestFocus();
                          case _ComposerMenuAction.code:
                            setState(() => _composerMode = _ComposerMode.code);
                            _composerFocus.requestFocus();
                          case _ComposerMenuAction.checklist:
                            setState(
                              () => _composerMode = _ComposerMode.checklist,
                            );
                            _composerFocus.requestFocus();
                          case _ComposerMenuAction.reminder:
                            unawaited(_pickReminderForDraft());
                        }
                      },
                      itemBuilder: (_) => [
                        _buildMenuItem(
                          value: _ComposerMenuAction.note,
                          icon: Icons.sticky_note_2_outlined,
                          label: _s.noteLabel,
                          selected: _composerMode == _ComposerMode.note,
                          accent: p.accent,
                        ),
                        _buildMenuItem(
                          value: _ComposerMenuAction.code,
                          icon: Icons.code_rounded,
                          label: _s.codeLabel,
                          selected: _composerMode == _ComposerMode.code,
                          accent: p.accent,
                        ),
                        _buildMenuItem(
                          value: _ComposerMenuAction.checklist,
                          icon: Icons.checklist_rounded,
                          label: _s.checklistLabel,
                          selected: _composerMode == _ComposerMode.checklist,
                          accent: p.accent,
                        ),
                        const PopupMenuDivider(height: 8),
                        _buildMenuItem(
                          value: _ComposerMenuAction.reminder,
                          icon: _draftReminderAt != null
                              ? Icons.alarm_on_rounded
                              : Icons.alarm_add_outlined,
                          label: _s.setReminderTitle,
                          selected: _draftReminderAt != null,
                          accent: const Color(0xFFE59738),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Focus(
                      onKeyEvent: (_, event) {
                        if (event is KeyDownEvent) {
                          if (event.logicalKey == LogicalKeyboardKey.escape &&
                              _editingItem != null) {
                            _cancelEditing();
                            return KeyEventResult.handled;
                          }
                          if (event.logicalKey == LogicalKeyboardKey.enter ||
                              event.logicalKey ==
                                  LogicalKeyboardKey.numpadEnter) {
                            final hw = HardwareKeyboard.instance;
                            if (!hw.isShiftPressed ||
                                hw.isMetaPressed ||
                                hw.isControlPressed) {
                              unawaited(_submitDraft());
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
                            color: isEditing
                                ? p.accent.withValues(alpha: 0.55)
                                : (isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : Colors.black.withValues(alpha: 0.08)),
                          ),
                        ),
                        child: TextField(
                          controller: _composerController,
                          focusNode: _composerFocus,
                          autofocus: true,
                          minLines: 1,
                          maxLines: 7,
                          textDirection: inputDir,
                          style: _composerMode == _ComposerMode.code
                              ? TextStyle(
                                  fontFamily: 'Menlo',
                                  fontFamilyFallback: _monoFonts,
                                  fontSize:
                                      (widget.fontSize - 1.2).clamp(11, 16),
                                  height: 1.38,
                                )
                              : TextStyle(
                                  fontSize: widget.fontSize,
                                  fontWeight: FontWeight.w400,
                                  height: 1.32,
                                ),
                          decoration: InputDecoration(
                            filled: false,
                            hintText: hintText,
                            hintStyle:
                                TextStyle(fontSize: 13.2, color: p.mutedText),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            isDense: true,
                            contentPadding:
                                const EdgeInsets.fromLTRB(15, 9, 15, 9),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 38,
                    height: 38,
                    child: PressScale(
                      enabled: animate && canSend,
                      child: IconButton.filled(
                        tooltip: isEditing ? _s.save : _s.send,
                        style: IconButton.styleFrom(
                          backgroundColor: p.accent,
                          disabledBackgroundColor: p.accent
                              .withValues(alpha: isDark ? 0.28 : 0.35),
                          minimumSize: const Size(38, 38),
                          padding: EdgeInsets.zero,
                        ),
                        icon: AnimatedSwitcher(
                          duration: animate ? BriskDurations.fast : Duration.zero,
                          transitionBuilder: (child, anim) => ScaleTransition(
                            scale: CurvedAnimation(
                              parent: anim,
                              curve: BriskCurves.spring,
                            ),
                            child: FadeTransition(opacity: anim, child: child),
                          ),
                          child: Icon(
                            isEditing
                                ? Icons.check_rounded
                                : Icons.arrow_upward_rounded,
                            key: ValueKey(
                              isEditing ? 'btn-save-edit' : 'btn-send',
                            ),
                            color: canSend
                                ? Colors.white
                                : Colors.white.withValues(alpha: 0.65),
                            size: 20,
                          ),
                        ),
                        onPressed:
                            canSend ? () => unawaited(_submitDraft()) : null,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  PopupMenuItem<_ComposerMenuAction> _buildMenuItem({
    required _ComposerMenuAction value,
    required IconData icon,
    required String label,
    required bool selected,
    required Color accent,
  }) {
    return PopupMenuItem<_ComposerMenuAction>(
      value: value,
      height: 38,
      child: Row(
        children: [
          Icon(icon, size: 17, color: selected ? accent : null),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
          if (selected) Icon(Icons.check_rounded, size: 16, color: accent),
        ],
      ),
    );
  }
}

class _SavedInfoTabButton extends StatelessWidget {
  const _SavedInfoTabButton({
    super.key,
    required this.label,
    required this.count,
    required this.active,
    required this.accent,
    required this.inactiveColor,
    required this.activeTextColor,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool active;
  final Color accent;
  final Color inactiveColor;
  final Color activeTextColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: active ? accent : Colors.transparent,
              width: 2.2,
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: active ? activeTextColor : inactiveColor,
              ),
            ),
            if (count > 0) ...[
              const SizedBox(width: 5),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: active ? accent : inactiveColor.withValues(alpha: 0.8),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SavedInfoCard extends StatelessWidget {
  const _SavedInfoCard({
    required this.p,
    required this.child,
    required this.onTap,
  });

  final BriskPalette p;
  final Widget child;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: p.surfaceElevated,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        hoverColor: p.hoverChat,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.divider),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _MentionRichText extends StatelessWidget {
  const _MentionRichText({
    required this.text,
    required this.textDirection,
    required this.style,
    required this.mentionColor,
    required this.mentionBgColor,
    this.onMentionTap,
    this.mentionResolver,
  });

  final String text;
  final TextDirection textDirection;
  final TextStyle style;
  final Color mentionColor;
  final Color mentionBgColor;
  final void Function(String mention)? onMentionTap;
  final ({String displayName, String handle, Uint8List? avatarBytes})? Function(
    String mention,
  )? mentionResolver;

  static final RegExp _urlRegex = RegExp(r'https?://[^\s<>()\]"`]+');
  static final RegExp _mentionRegex = RegExp(
    r'(?<![a-zA-Z0-9._%+\-@])@([a-zA-Z0-9_][a-zA-Z0-9._=\-]*)(?::([a-zA-Z0-9](?:[a-zA-Z0-9\-]*[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9\-]*[a-zA-Z0-9])?)+(?::\d{1,5})?))?',
  );

  static List<({int start, int end, String mention})> extractMentions(
    String input,
  ) {
    final urlRanges = <(int, int)>[
      for (final m in _urlRegex.allMatches(input)) (m.start, m.end),
    ];
    final results = <({int start, int end, String mention})>[];
    for (final match in _mentionRegex.allMatches(input)) {
      var start = match.start;
      var end = match.end;
      final inUrl = urlRanges.any((r) => start >= r.$1 && start < r.$2);
      if (inUrl) continue;

      var token = input.substring(start, end);
      while (token.length > 1 && token.endsWith('.')) {
        token = token.substring(0, token.length - 1);
        end--;
      }
      if (token.length <= 1) continue;
      results.add((start: start, end: end, mention: token));
    }
    return results;
  }

  @override
  Widget build(BuildContext context) {
    final mentions = extractMentions(text);
    if (mentions.isEmpty) {
      return SelectableText(
        text,
        textDirection: textDirection,
        style: style,
      );
    }

    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final m in mentions) {
      if (m.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, m.start)));
      }
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: _MentionToken(
            mention: m.mention,
            style: style,
            color: mentionColor,
            hoverBgColor: mentionBgColor,
            onTap: onMentionTap,
            resolver: mentionResolver,
          ),
        ),
      );
      cursor = m.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }

    return Text.rich(
      TextSpan(style: style, children: spans),
      textDirection: textDirection,
    );
  }
}

class _MentionToken extends StatefulWidget {
  const _MentionToken({
    required this.mention,
    required this.style,
    required this.color,
    required this.hoverBgColor,
    this.onTap,
    this.resolver,
  });

  final String mention;
  final TextStyle style;
  final Color color;
  final Color hoverBgColor;
  final void Function(String mention)? onTap;
  final ({String displayName, String handle, Uint8List? avatarBytes})? Function(
    String mention,
  )? resolver;

  @override
  State<_MentionToken> createState() => _MentionTokenState();
}

class _MentionTokenState extends State<_MentionToken> {
  final LayerLink _layerLink = LayerLink();
  OverlayEntry? _tooltipEntry;
  bool _hovered = false;

  @override
  void deactivate() {
    _hideTooltip();
    super.deactivate();
  }

  @override
  void dispose() {
    _hideTooltip();
    super.dispose();
  }

  void _showTooltip() {
    if (_tooltipEntry != null || !mounted) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;

    final resolved = widget.resolver?.call(widget.mention);
    final rawHandle = resolved?.handle.trim().isNotEmpty == true
        ? resolved!.handle.trim()
        : widget.mention;
    final displayHandle =
        rawHandle.startsWith('@') ? rawHandle : '@$rawHandle';
    final displayName = resolved?.displayName.trim().isNotEmpty == true
        ? resolved!.displayName.trim()
        : _fallbackDisplayName(displayHandle);
    final avatarBytes = resolved?.avatarBytes;

    _tooltipEntry = OverlayEntry(
      builder: (_) => Positioned(
        width: 300,
        child: CompositedTransformFollower(
          link: _layerLink,
          showWhenUnlinked: false,
          targetAnchor: Alignment.topCenter,
          followerAnchor: Alignment.bottomCenter,
          offset: const Offset(0, -6),
          child: IgnorePointer(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: _MentionFloatingPill(
                displayName: displayName,
                handle: displayHandle,
                avatarBytes: avatarBytes,
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_tooltipEntry!);
  }

  void _hideTooltip() {
    _tooltipEntry?.remove();
    _tooltipEntry = null;
  }

  static String _fallbackDisplayName(String handle) {
    final withoutAt = handle.startsWith('@') ? handle.substring(1) : handle;
    final local = withoutAt.split(':').first.trim();
    if (local.isEmpty) return handle;
    return local[0].toUpperCase() + local.substring(1);
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _layerLink,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          setState(() => _hovered = true);
          _showTooltip();
        },
        onExit: (_) {
          setState(() => _hovered = false);
          _hideTooltip();
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            _hideTooltip();
            widget.onTap?.call(widget.mention);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            padding: const EdgeInsets.symmetric(horizontal: 2.5),
            decoration: BoxDecoration(
              color: _hovered ? widget.hoverBgColor : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(
              widget.mention,
              textDirection: TextDirection.ltr,
              style: widget.style.copyWith(
                color: widget.color,
                fontWeight: FontWeight.w600,
                decoration:
                    _hovered ? TextDecoration.underline : TextDecoration.none,
                decorationColor: widget.color.withValues(alpha: 0.72),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MentionFloatingPill extends StatelessWidget {
  const _MentionFloatingPill({
    required this.displayName,
    required this.handle,
    this.avatarBytes,
  });

  final String displayName;
  final String handle;
  final Uint8List? avatarBytes;

  static String _initials(String name) {
    final cleaned = name.trim();
    if (cleaned.isEmpty) return '?';
    return String.fromCharCode(cleaned.runes.first).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final hasImage = avatarBytes != null && avatarBytes!.isNotEmpty;

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Material(
        color: Colors.transparent,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              padding: const EdgeInsets.fromLTRB(5, 5, 12, 5),
              decoration: BoxDecoration(
                color: const Color(0xD9161B22),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.16),
                  width: 0.8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.36),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: hasImage
                          ? null
                          : const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF47B8FF), Color(0xFF2186EB)],
                            ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    alignment: Alignment.center,
                    child: hasImage
                        ? Image.memory(
                            avatarBytes!,
                            width: 24,
                            height: 24,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Text(
                              _initials(displayName),
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          )
                        : Text(
                            _initials(displayName),
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: RichText(
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      text: TextSpan(
                        children: [
                          TextSpan(
                            text: displayName,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                          TextSpan(
                            text: ' ($handle)',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w400,
                              color: Colors.white.withValues(alpha: 0.68),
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
        ),
      ),
    );
  }
}

class _BubbleTagChip extends StatelessWidget {
  const _BubbleTagChip({
    required this.tag,
    required this.active,
    required this.textColor,
    required this.isLightBubble,
    required this.onTap,
  });

  final String tag;
  final bool active;
  final Color textColor;
  final bool isLightBubble;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bgAlpha = active
        ? (isLightBubble ? 0.18 : 0.28)
        : (isLightBubble ? 0.08 : 0.14);
    final borderAlpha = active
        ? (isLightBubble ? 0.45 : 0.62)
        : (isLightBubble ? 0.16 : 0.24);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: textColor.withValues(alpha: bgAlpha),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: textColor.withValues(alpha: borderAlpha),
              width: 0.7,
            ),
          ),
          child: Text(
            '#$tag',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: textColor.withValues(alpha: active ? 1.0 : 0.92),
            ),
          ),
        ),
      ),
    );
  }
}

class _BubbleReminderPill extends StatelessWidget {
  const _BubbleReminderPill({
    required this.label,
    required this.overdue,
    required this.isLightBubble,
    required this.onTap,
  });

  final String label;
  final bool overdue;
  final bool isLightBubble;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = overdue
        ? (isLightBubble ? const Color(0xFFB32D3B) : const Color(0xFFFFA3AC))
        : (isLightBubble ? const Color(0xFF9E5B08) : const Color(0xFFFFD27D));
    final bg = overdue
        ? (isLightBubble
            ? const Color(0x1AE0626E)
            : const Color(0x3D1C0B0E))
        : (isLightBubble
            ? const Color(0x1AE59738)
            : const Color(0x38201606));
    final border = overdue
        ? (isLightBubble ? const Color(0x55E0626E) : const Color(0x70FF8C97))
        : (isLightBubble ? const Color(0x55E59738) : const Color(0x70FFC866));

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: border, width: 0.7),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                overdue ? Icons.alarm_rounded : Icons.schedule_rounded,
                size: 11,
                color: fg,
              ),
              const SizedBox(width: 3.5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: fg,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BubbleLinkChip extends StatelessWidget {
  const _BubbleLinkChip({
    required this.url,
    required this.textColor,
    required this.isLightBubble,
    required this.onTap,
  });

  final String url;
  final Color textColor;
  final bool isLightBubble;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final host = Uri.tryParse(url)?.host;
    final label = (host != null && host.isNotEmpty) ? host : url;

    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: isLightBubble ? 0.06 : 0.14),
              borderRadius: BorderRadius.circular(8),
              border: BorderDirectional(
                start: BorderSide(
                  color: textColor.withValues(alpha: 0.7),
                  width: 2.5,
                ),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.link_rounded, size: 13.5, color: textColor),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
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

class _FilterTagChip extends StatelessWidget {
  const _FilterTagChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: selected
                ? p.accent.withValues(alpha: isDark ? 0.24 : 0.14)
                : p.searchFill,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? p.accent : p.divider,
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? p.accent : p.mutedText,
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 4),
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 10,
                    color: (selected ? p.accent : p.mutedText)
                        .withValues(alpha: 0.78),
                    fontFeatures: const [FontFeature.tabularFigures()],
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

class _DismissibleFilterPill extends StatelessWidget {
  const _DismissibleFilterPill({
    required this.label,
    required this.color,
    required this.isDark,
    required this.onDismiss,
    this.icon,
  });

  final String label;
  final Color color;
  final bool isDark;
  final VoidCallback onDismiss;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(8, 2.5, 4, 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.20 : 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.42 : 0.28),
          width: 0.75,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
          const SizedBox(width: 3),
          InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: onDismiss,
            child: Padding(
              padding: const EdgeInsets.all(1.5),
              child: Icon(Icons.close_rounded, size: 12, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _GlassMenuRow extends StatefulWidget {
  const _GlassMenuRow({
    required this.icon,
    required this.label,
    required this.textColor,
    required this.mutedColor,
    required this.onTap,
    this.shortcut,
  });

  final IconData icon;
  final String label;
  final Color textColor;
  final Color mutedColor;
  final VoidCallback onTap;
  final String? shortcut;

  @override
  State<_GlassMenuRow> createState() => _GlassMenuRowState();
}

class _GlassMenuRowState extends State<_GlassMenuRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(
            color: _hover
                ? context.palette.accent.withValues(alpha: 0.24)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 16, color: widget.textColor),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: widget.textColor,
                  ),
                ),
              ),
              if (widget.shortcut != null)
                Text(
                  widget.shortcut!,
                  style: TextStyle(fontSize: 11, color: widget.mutedColor),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReminderChoice {
  const _ReminderChoice({
    this.value,
    this.clear = false,
    this.custom = false,
  });

  final DateTime? value;
  final bool clear;
  final bool custom;
}

class _ReminderPickerDialog extends StatelessWidget {
  const _ReminderPickerDialog({
    required this.strings,
    this.current,
  });

  final _SavedStrings strings;
  final DateTime? current;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final now = DateTime.now();
    final tomorrow9 = DateTime(now.year, now.month, now.day + 1, 9, 0);
    final nextWeek = DateTime(now.year, now.month, now.day + 7, 9, 0);

    final options = <({
      IconData icon,
      String label,
      _ReminderChoice choice,
      Color color,
    })>[
      (
        icon: Icons.schedule_rounded,
        label: strings.inOneHour,
        choice: _ReminderChoice(value: now.add(const Duration(hours: 1))),
        color: const Color(0xFFE59738),
      ),
      (
        icon: Icons.timelapse_rounded,
        label: strings.inThreeHours,
        choice: _ReminderChoice(value: now.add(const Duration(hours: 3))),
        color: const Color(0xFFE59738),
      ),
      (
        icon: Icons.wb_sunny_outlined,
        label: strings.tomorrowMorning,
        choice: _ReminderChoice(value: tomorrow9),
        color: p.accent,
      ),
      (
        icon: Icons.calendar_today_outlined,
        label: strings.nextWeek,
        choice: _ReminderChoice(value: nextWeek),
        color: p.accent,
      ),
      (
        icon: Icons.edit_calendar_outlined,
        label: strings.pickCustomDate,
        choice: const _ReminderChoice(custom: true),
        color: const Color(0xFF2EA67D),
      ),
    ];

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: BriskGlassSurface(
          borderRadius: BorderRadius.circular(18),
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Row(
                  children: [
                    const Icon(
                      Icons.alarm_rounded,
                      size: 18,
                      color: Color(0xFFE59738),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      strings.setReminderTitle,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : const Color(0xFF141C24),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              for (final opt in options)
                InkWell(
                  borderRadius: BorderRadius.circular(11),
                  onTap: () => Navigator.of(context).pop(opt.choice),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Icon(opt.icon, size: 17, color: opt.color),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            opt.label,
                            style: TextStyle(
                              fontSize: 13,
                              color: isDark
                                  ? const Color(0xFFEBF1F7)
                                  : const Color(0xFF1E2832),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (current != null) ...[
                Divider(
                  height: 16,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.10)
                      : Colors.black.withValues(alpha: 0.08),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(11),
                  onTap: () => Navigator.of(context)
                      .pop(const _ReminderChoice(clear: true)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.alarm_off_rounded,
                          size: 17,
                          color: Color(0xFFE0626E),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          strings.clearReminder,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFE0626E),
                          ),
                        ),
                      ],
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

class _SavedStrings {
  const _SavedStrings({required this.isRtl});

  final bool isRtl;

  String get title => isRtl ? 'پیام‌های ذخیره‌شده' : 'Saved Messages';
  String get infoTitle => isRtl ? 'اطلاعات پیام‌های ذخیره‌شده' : 'Saved Info';
  String get openInfoTooltip =>
      isRtl ? 'باز کردن اطلاعات و بخش‌ها' : 'Open saved info & media';
  String get back => isRtl ? 'بازگشت' : 'Back';
  String get linksTab => isRtl ? 'لینک‌ها' : 'Links';
  String get mediaFilesTab => isRtl ? 'رسانه و فایل' : 'Media/Files';
  String get codeTab => isRtl ? 'کد' : 'Code';
  String get checklistsTab => isRtl ? 'چک‌لیست‌ها' : 'Checklists';
  String get pinnedTab => isRtl ? 'سنجاق‌ها' : 'Pinned';
  String get remindersTab => isRtl ? 'یادآورها' : 'Reminders';
  String get allTab => isRtl ? 'همه' : 'All';
  String get openLink => isRtl ? 'باز کردن لینک' : 'Open link';
  String get invalidUrl => isRtl ? 'آدرس لینک معتبر نیست' : 'Invalid URL';
  String get emptyLinks =>
      isRtl ? 'هنوز لینکی ذخیره نشده است.' : 'No saved links yet.';
  String get emptyMediaFiles => isRtl
      ? 'هنوز رسانه یا فایلی ذخیره نشده است.'
      : 'No saved media or files yet.';
  String get emptyCode =>
      isRtl ? 'هنوز قطعه کدی ذخیره نشده است.' : 'No saved code snippets yet.';
  String get emptyChecklists =>
      isRtl ? 'هنوز چک‌لیستی ذخیره نشده است.' : 'No saved checklists yet.';
  String get emptyTags =>
      isRtl ? 'هنوز برچسبی ثبت نشده است.' : 'No tags yet.';
  String get emptyPinned =>
      isRtl ? 'هیچ پیامی سنجاق نشده است.' : 'No pinned items yet.';
  String get emptyReminders =>
      isRtl ? 'هیچ یادآوری تنظیم نشده است.' : 'No reminders yet.';

  String infoSubtitle({
    required int total,
    required int pinned,
    required int tags,
    required int reminders,
  }) {
    if (isRtl) {
      return '$total پیام · $pinned سنجاق · $tags برچسب · $reminders یادآور';
    }
    return '$total items · $pinned pinned · $tags tags · $reminders reminders';
  }
  String get searchTooltip => isRtl ? 'جست‌وجو' : 'Search';
  String get searchHint => isRtl
      ? 'جست‌وجو در پیام‌ها و #برچسب‌ها…'
      : 'Search messages or #tags…';
  String get clear => isRtl ? 'پاک کردن' : 'Clear';
  String get clearFilters => isRtl ? 'حذف فیلترها' : 'Clear filters';
  String get pinnedMessage => isRtl ? 'پیام سنجاق‌شده' : 'Pinned message';

  String get noteLabel => isRtl ? 'یادداشت' : 'Note';
  String get linkLabel => isRtl ? 'لینک' : 'Link';
  String get codeLabel => isRtl ? 'کد' : 'Code';
  String get checklistLabel => isRtl ? 'چک‌لیست' : 'Checklist';
  String get forwardedLabel => isRtl ? 'بازارسال‌شده' : 'Forwarded';
  String get mediaLabel => isRtl ? 'رسانه' : 'Media';
  String get photoLabel => isRtl ? 'عکس' : 'Photo';
  String get videoLabel => isRtl ? 'ویدیو' : 'Video';
  String get fileLabel => isRtl ? 'فایل' : 'File';
  String get jumpToMessage => isRtl ? 'رفتن به پیام' : 'Jump to message';
  String get openMediaError =>
      isRtl ? 'باز کردن فایل ممکن نیست' : 'Unable to open file';
  String albumSummary(int count) =>
      isRtl ? '$count مورد رسانه' : '$count media items';

  String get pin => isRtl ? 'سنجاق کردن' : 'Pin';
  String get unpin => isRtl ? 'برداشتن سنجاق' : 'Unpin';
  String get copy => isRtl ? 'کپی' : 'Copy';
  String get copied => isRtl ? 'کپی شد' : 'Copied';
  String get copiedToClipboard =>
      isRtl ? 'در کلیپ‌بورد کپی شد' : 'Copied to clipboard';
  String get edit => isRtl ? 'ویرایش' : 'Edit';
  String get editMessageTitle => isRtl ? 'ویرایش پیام' : 'Edit Message';
  String get delete => isRtl ? 'حذف' : 'Delete';
  String get deleteMessageTitle => isRtl ? 'حذف پیام؟' : 'Delete message?';
  String get deleteCancelLabel => isRtl ? 'لغو' : 'Cancel';
  String get itemDeleted => isRtl ? 'پیام حذف شد' : 'Message deleted';
  String get undo => isRtl ? 'بازگردانی' : 'Undo';

  String get addTag => isRtl ? 'افزودن برچسب' : 'Add tag';
  String get tagHint => isRtl ? 'کار، ایده، flutter' : 'work, ideas, flutter';
  String get tagsLabel => isRtl ? 'برچسب‌ها' : 'Tags';

  String get composeOptions => isRtl ? 'نوع پیام' : 'Message options';
  String get messageHint => isRtl ? 'پیامی بنویسید…' : 'Write a message…';
  String get captionHint => isRtl ? 'افزودن شرح…' : 'Add a caption…';
  String get codeHint =>
      isRtl ? 'کد یا دستور را بچسبانید…' : 'Paste code snippet…';
  String get checklistTitleHint => isRtl ? 'عنوان چک‌لیست' : 'Checklist title';
  String get checklistItemsHint =>
      isRtl ? 'هر مورد در یک خط جدید…' : 'One task per line…';
  String get send => isRtl ? 'ارسال' : 'Send';

  String get cancel => isRtl ? 'انصراف' : 'Cancel';
  String get add => isRtl ? 'افزودن' : 'Add';
  String get save => isRtl ? 'ذخیره' : 'Save';

  String get setReminderTitle => isRtl ? 'تنظیم یادآور' : 'Set reminder';
  String get inOneHour => isRtl ? '۱ ساعت دیگر' : 'In 1 hour';
  String get inThreeHours => isRtl ? '۳ ساعت دیگر' : 'In 3 hours';
  String get tomorrowMorning => isRtl ? 'فردا ساعت ۰۹:۰۰' : 'Tomorrow, 09:00';
  String get nextWeek => isRtl ? 'هفته آینده ساعت ۰۹:۰۰' : 'Next week, 09:00';
  String get pickCustomDate =>
      isRtl ? 'انتخاب تاریخ و ساعت…' : 'Custom date & time…';
  String get clearReminder => isRtl ? 'حذف یادآور' : 'Clear reminder';

  String get emptyTitle =>
      isRtl ? 'هنوز پیامی ذخیره نشده است' : 'No saved messages yet';
  String get emptySubtitle => isRtl
      ? 'یادداشت، لینک، کد یا چک‌لیست بفرستید و با #برچسب دسته‌بندی کنید.'
      : 'Send yourself notes, links, code, or checklists — use #tags to organize.';
  String get emptyFilteredTitle =>
      isRtl ? 'پیام مطابقی پیدا نشد' : 'No matching messages';
  String get emptyFilteredSubtitle => isRtl
      ? 'عبارت جست‌وجو یا #برچسب را تغییر دهید.'
      : 'Try another search query or #tag.';

  String headerSubtitle(int count) {
    if (isRtl) {
      return count == 0
          ? 'یادداشت‌های شخصی'
          : 'یادداشت‌های شخصی · $count پیام';
    }
    if (count == 0) return 'Personal notes';
    if (count == 1) return '1 message';
    return '$count messages';
  }

  String forwardedFrom({String? sender, String? room}) {
    final hasSender = sender != null && sender.isNotEmpty;
    final hasRoom = room != null && room.isNotEmpty;
    if (isRtl) {
      if (hasSender && hasRoom) return 'از $sender · $room';
      if (hasSender) return 'از $sender';
      if (hasRoom) return 'از $room';
      return 'بازارسال‌شده';
    }
    if (hasSender && hasRoom) return 'From $sender · $room';
    if (hasSender) return 'From $sender';
    if (hasRoom) return 'From $room';
    return 'Forwarded';
  }

  String formatReminder(DateTime raw, {required bool overdue}) {
    final dt = raw.toLocal();
    final now = DateTime.now();
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final time = '$h:$m';
    final today = DateTime(now.year, now.month, now.day);
    final dueDay = DateTime(dt.year, dt.month, dt.day);
    final dayDiff = dueDay.difference(today).inDays;

    String when;
    if (dayDiff == 0) {
      when = isRtl ? 'امروز $time' : 'Today $time';
    } else if (dayDiff == 1) {
      when = isRtl ? 'فردا $time' : 'Tomorrow $time';
    } else if (dayDiff == -1) {
      when = isRtl ? 'دیروز $time' : 'Yesterday $time';
    } else {
      const months = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
      when = isRtl
          ? '${dt.year}/${dt.month.toString().padLeft(2, '0')}/${dt.day.toString().padLeft(2, '0')}, $time'
          : '${months[dt.month - 1]} ${dt.day}, $time';
    }

    if (overdue) {
      return isRtl ? 'سررسید گذشته · $when' : 'Overdue · $when';
    }
    return isRtl ? 'یادآور: $when' : 'Due $when';
  }
}

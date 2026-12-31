import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/text_direction.dart';
import '../design/design_system.dart';
import 'media_editor_dialog.dart';
import 'motion.dart';

/// A single local media or document file staged for sending.
class MediaDraftItem {
  const MediaDraftItem({
    required this.path,
    required this.filename,
    required this.mimeType,
    required this.isImage,
    required this.isVideo,
  });

  final String path;
  final String filename;
  final String mimeType;
  final bool isImage;
  final bool isVideo;

  /// Creates a [MediaDraftItem] by inferring filename, MIME type, and media kind
  /// from [path].
  factory MediaDraftItem.fromPath(String path) {
    final sep = Platform.pathSeparator;
    final filename = path.contains(sep) ? path.split(sep).last : path;
    final dotIdx = filename.lastIndexOf('.');
    final ext = dotIdx >= 0 ? filename.substring(dotIdx + 1).toLowerCase() : '';
    final mime = _mimeFromExtension(ext);
    final isImage = mime.startsWith('image/');
    final isVideo = mime.startsWith('video/');
    return MediaDraftItem(
      path: path,
      filename: filename,
      mimeType: mime,
      isImage: isImage,
      isVideo: isVideo,
    );
  }

  MediaDraftItem copyWith({
    String? path,
    String? filename,
    String? mimeType,
    bool? isImage,
    bool? isVideo,
  }) =>
      MediaDraftItem(
        path: path ?? this.path,
        filename: filename ?? this.filename,
        mimeType: mimeType ?? this.mimeType,
        isImage: isImage ?? this.isImage,
        isVideo: isVideo ?? this.isVideo,
      );

  /// Returns a copy updated for an exported edited file at [editedPath],
  /// keeping [filename]'s extension and [mimeType] consistent with the export.
  MediaDraftItem applyEditedOutput(String editedPath) {
    final sepIdx = editedPath.lastIndexOf(Platform.pathSeparator);
    final editedName = sepIdx >= 0 ? editedPath.substring(sepIdx + 1) : editedPath;
    final dotIdx = editedName.lastIndexOf('.');
    final editedExt =
        dotIdx >= 0 ? editedName.substring(dotIdx + 1).toLowerCase() : '';
    final String nextMime;
    final String nextFilename;
    if (editedExt == 'mp4') {
      nextMime = 'video/mp4';
      nextFilename = replaceFileExtension(filename, 'mp4');
    } else if (editedExt == 'png') {
      nextMime = 'image/png';
      nextFilename = replaceFileExtension(filename, 'png');
    } else {
      nextMime = mimeType;
      nextFilename = filename;
    }
    return copyWith(
      path: editedPath,
      filename: nextFilename,
      mimeType: nextMime,
    );
  }

  static String _mimeFromExtension(String ext) {
    return switch (ext) {
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'heic' => 'image/heic',
      'heif' => 'image/heif',
      'bmp' => 'image/bmp',
      'tif' || 'tiff' => 'image/tiff',
      'mp4' => 'video/mp4',
      'mov' => 'video/quicktime',
      'm4v' => 'video/x-m4v',
      'mkv' => 'video/x-matroska',
      'webm' => 'video/webm',
      'avi' => 'video/x-msvideo',
      'mp3' => 'audio/mpeg',
      'wav' => 'audio/wav',
      'm4a' => 'audio/mp4',
      'ogg' => 'audio/ogg',
      'pdf' => 'application/pdf',
      'zip' => 'application/zip',
      'txt' => 'text/plain',
      'json' => 'application/json',
      _ => 'application/octet-stream',
    };
  }
}

/// Replaces the extension on [filename] with [newExt], or appends `.[newExt]`
/// when [filename] has no extension (or is a dotfile like `.hidden`).
String replaceFileExtension(String filename, String newExt) {
  final ext = newExt.startsWith('.') ? newExt.substring(1) : newExt;
  if (ext.isEmpty) return filename;
  final dotIdx = filename.lastIndexOf('.');
  if (dotIdx <= 0) {
    return '$filename.$ext';
  }
  return '${filename.substring(0, dotIdx)}.$ext';
}

/// Returns true only when [path] points directly inside [Directory.systemTemp]
/// and its basename starts with `brisk_edited_` or `brisk_paste_`.
bool isBriskEditedTempPath(String path) {
  if (path.isEmpty) return false;
  final sep = Platform.pathSeparator;
  final tempDir = Directory.systemTemp.path.replaceAll(RegExp(r'[/\\]+$'), '');
  final fileDirIdx = path.lastIndexOf(sep);
  if (fileDirIdx < 0) return false;
  final fileDir = path.substring(0, fileDirIdx).replaceAll(RegExp(r'[/\\]+$'), '');
  final base = path.substring(fileDirIdx + 1);
  if (!base.startsWith('brisk_edited_') && !base.startsWith('brisk_paste_')) {
    return false;
  }
  if (fileDir == tempDir) return true;
  try {
    return Directory(fileDir).resolveSymbolicLinksSync() ==
        Directory(tempDir).resolveSymbolicLinksSync();
  } catch (_) {
    return false;
  }
}

/// Safely deletes temporary `brisk_edited_*` and `brisk_paste_*` files inside
/// [Directory.systemTemp]. Any path outside the system temp directory or
/// without a managed prefix is ignored.
Future<void> cleanupBriskEditedTempFiles(Iterable<String> paths) async {
  for (final path in paths.toSet()) {
    if (!isBriskEditedTempPath(path)) continue;
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Best-effort cleanup; ignore already-removed or inaccessible temp files.
    }
  }
}

/// Output returned from [showMediaSendDialog] when the user confirms sending.
class MediaSendResult {
  const MediaSendResult({
    required this.items,
    required this.compress,
    required this.caption,
    this.tempFilesToCleanup = const [],
  });

  final List<MediaDraftItem> items;
  final bool compress;
  final String caption;
  final List<String> tempFilesToCleanup;
}

/// Opens a clean flat-tonal dialog to preview, edit, toggle compression,
/// add/remove items, write a caption, and send staged files or media.
Future<MediaSendResult?> showMediaSendDialog(
  BuildContext context, {
  required List<MediaDraftItem> items,
  bool initialCompress = true,
  bool isRtl = false,
  bool animationsEnabled = true,
}) {
  if (items.isEmpty) return Future<MediaSendResult?>.value(null);
  final reducedMotion = MediaQuery.disableAnimationsOf(context);
  final animate = animationsEnabled && !reducedMotion;

  return showGeneralDialog<MediaSendResult>(
    context: context,
    barrierDismissible: true,
    barrierLabel: isRtl ? 'بستن پیش‌نمایش ارسال' : 'Close media send dialog',
    barrierColor: const Color(0x99080B10),
    transitionDuration:
        animate ? const Duration(milliseconds: 200) : Duration.zero,
    transitionBuilder: (_, anim, _, child) {
      if (!animate) return child;
      final fade = anim.drive(CurveTween(curve: Curves.easeOutCubic));
      final scale = anim.drive(
        Tween<double>(begin: 0.94, end: 1.0).chain(
          CurveTween(curve: Curves.easeOutCubic),
        ),
      );
      return FadeTransition(
        opacity: fade,
        child: ScaleTransition(scale: scale, child: child),
      );
    },
    pageBuilder: (ctx, _, _) => _MediaSendDialog(
      initialItems: items,
      initialCompress: initialCompress,
      isRtl: isRtl,
      animationsEnabled: animate,
    ),
  );
}

class _MediaSendDialog extends StatefulWidget {
  const _MediaSendDialog({
    required this.initialItems,
    required this.initialCompress,
    required this.isRtl,
    required this.animationsEnabled,
  });

  final List<MediaDraftItem> initialItems;
  final bool initialCompress;
  final bool isRtl;
  final bool animationsEnabled;

  @override
  State<_MediaSendDialog> createState() => _MediaSendDialogState();
}

class _MediaSendDialogState extends State<_MediaSendDialog> {
  late final List<MediaDraftItem> _items;
  late bool _compress;
  int _selectedIndex = 0;
  final TextEditingController _captionController = TextEditingController();
  late final FocusNode _captionFocusNode;
  final Map<String, int?> _fileSizes = {};
  final Set<String> _ownedTempPaths = {};
  bool _submitted = false;
  bool _openingEditor = false;

  @override
  void initState() {
    super.initState();
    _items = List<MediaDraftItem>.from(widget.initialItems);
    for (final item in _items) {
      if (isBriskEditedTempPath(item.path)) {
        _ownedTempPaths.add(item.path);
      }
    }
    final hasAnyMedia = _items.any((e) => e.isImage || e.isVideo);
    _compress = hasAnyMedia ? widget.initialCompress : false;
    _captionFocusNode = FocusNode(onKeyEvent: _handleCaptionKey);
    _loadFileSizes();
  }

  @override
  void dispose() {
    if (!_submitted && _ownedTempPaths.isNotEmpty) {
      unawaited(cleanupBriskEditedTempFiles(List<String>.from(_ownedTempPaths)));
    }
    _captionController.dispose();
    _captionFocusNode.dispose();
    super.dispose();
  }

  void _loadFileSizes() {
    for (final item in _items) {
      if (_fileSizes.containsKey(item.path)) continue;
      final file = File(item.path);
      file.exists().then((exists) async {
        final len = exists ? await file.length() : null;
        if (mounted) setState(() => _fileSizes[item.path] = len);
      });
    }
  }

  KeyEventResult _handleCaptionKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
      final composing = _captionController.value.composing;
      if (composing.isValid && !composing.isCollapsed) {
        return KeyEventResult.ignored;
      }
      final shiftPressed = HardwareKeyboard.instance.isShiftPressed;
      if (!shiftPressed) {
        _submit();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  bool get _hasMedia => _items.any((e) => e.isImage || e.isVideo);

  MediaDraftItem get _activeItem => _items[_selectedIndex.clamp(0, _items.length - 1)];

  Future<void> _pickMoreItems() async {
    final files = await openFiles();
    if (files.isEmpty || !mounted) return;
    final additions = files.map((f) => MediaDraftItem.fromPath(f.path)).toList();
    setState(() {
      _items.addAll(additions);
      _selectedIndex = _items.length - 1;
    });
    _loadFileSizes();
    _captionFocusNode.requestFocus();
  }

  void _removeAt(int index) {
    final removed = _items[index];
    if (_items.length <= 1) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _items.removeAt(index);
      if (_selectedIndex >= _items.length) {
        _selectedIndex = _items.length - 1;
      }
    });
    if (_ownedTempPaths.remove(removed.path)) {
      unawaited(cleanupBriskEditedTempFiles([removed.path]));
    }
    _captionFocusNode.requestFocus();
  }

  Future<void> _editActiveItem() async {
    if (_openingEditor) return;
    final item = _activeItem;
    if (!item.isImage && !item.isVideo) return;
    _openingEditor = true;
    try {
      final editedPath = await showMediaEditorDialog(
        context,
        item: item,
        isRtl: widget.isRtl,
      );
      if (editedPath == null || editedPath == item.path) return;
      if (!mounted) {
        if (isBriskEditedTempPath(editedPath)) {
          unawaited(cleanupBriskEditedTempFiles([editedPath]));
        }
        return;
      }
      if (isBriskEditedTempPath(editedPath)) {
        _ownedTempPaths.add(editedPath);
      }
      if (_ownedTempPaths.remove(item.path)) {
        unawaited(cleanupBriskEditedTempFiles([item.path]));
      }
      setState(() {
        _items[_selectedIndex] = item.applyEditedOutput(editedPath);
      });
      _loadFileSizes();
    } finally {
      _openingEditor = false;
      if (mounted) _captionFocusNode.requestFocus();
    }
  }

  void _submit() {
    if (_items.isEmpty) return;
    _submitted = true;
    Navigator.of(context).pop(
      MediaSendResult(
        items: List<MediaDraftItem>.unmodifiable(_items),
        compress: _compress,
        caption: _captionController.text.trim(),
        tempFilesToCleanup: List<String>.unmodifiable(_ownedTempPaths),
      ),
    );
  }

  static const int _kSoftSizeLimitBytes = 50 * 1024 * 1024;

  bool get _hasOversizedItem => _items.any((item) {
        final sz = _fileSizes[item.path];
        return sz != null && sz > _kSoftSizeLimitBytes;
      });

  String _formatBytes(int? bytes, {required bool isRtl}) {
    if (bytes == null || bytes < 0) return '';
    final String raw;
    if (bytes < 1024) {
      raw = '$bytes B';
    } else if (bytes < 1024 * 1024) {
      raw = '${(bytes / 1024).toStringAsFixed(1)} KB';
    } else {
      raw = '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return BriskDigits.localize(raw, isPersian: isRtl);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final rtl = widget.isRtl;
    final active = _activeItem;
    final canEdit = active.isImage || active.isVideo;
    final mediaQuery = MediaQuery.sizeOf(context);
    final dialogWidth = (mediaQuery.width - 48).clamp(320.0, 560.0);
    final maxPreviewHeight = (mediaQuery.height * 0.42).clamp(180.0, 340.0);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Directionality(
        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
        child: Material(
          color: Colors.transparent,
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: dialogWidth,
                maxHeight: (mediaQuery.height - 48).clamp(360.0, 740.0),
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: c.elevated,
                  borderRadius: BriskRadius.lg,
                  boxShadow: BriskElevation.floating(brightness),
                ),
                padding: const EdgeInsets.all(BriskSpacing.sp16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(c, rtl),
                    const SizedBox(height: BriskSpacing.sp12),
                    _buildPreviewStage(
                      active,
                      maxPreviewHeight,
                      c,
                      canEdit,
                      rtl,
                    ),
                    const SizedBox(height: BriskSpacing.sp12),
                    _buildThumbnailStrip(c, rtl),
                    if (_hasOversizedItem) ...[
                      const SizedBox(height: BriskSpacing.sp12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: BriskSpacing.sp12,
                          vertical: BriskSpacing.sp8,
                        ),
                        decoration: BoxDecoration(
                          color: c.statusWarningSubtle,
                          borderRadius: BriskRadius.sm,
                          border: Border.all(
                            color: c.statusWarningBorder,
                            width: 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              LucideIcons.triangleAlert,
                              size: 16,
                              color: c.statusWarning,
                            ),
                            const SizedBox(width: BriskSpacing.sp8),
                            Expanded(
                              child: Text(
                                rtl
                                    ? 'حجم این فایل بیش از ۵۰ مگابایت است؛ ارسال ممکن است توسط سرور محدود شود.'
                                    : 'This file exceeds 50 MB and may be rejected by your homeserver.',
                                style: BriskType.caption(
                                  isPersian: rtl,
                                  color: c.statusWarning,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: BriskSpacing.sp12),
                    if (_hasMedia) ...[
                      _buildModeToggle(c, rtl),
                      const SizedBox(height: BriskSpacing.sp12),
                    ],
                    _buildComposerRow(c, rtl),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BriskColors c, bool rtl) {
    final count = _items.length;
    final countStr = BriskDigits.localize('$count', isPersian: rtl);
    final title = _hasMedia
        ? (rtl
            ? (count == 1 ? 'ارسال رسانه' : 'ارسال $countStr مورد')
            : (count == 1 ? 'Send Media' : 'Send $countStr Items'))
        : (rtl
            ? (count == 1 ? 'ارسال فایل' : 'ارسال $countStr فایل')
            : (count == 1 ? 'Send File' : 'Send $countStr Files'));

    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: BriskType.sectionTitle(
              isPersian: rtl,
              color: c.textPrimary,
              weight: FontWeight.w700,
            ),
          ),
        ),
        BriskIconButton(
          tooltip: rtl ? 'بستن' : 'Close',
          size: 36,
          iconSize: 18,
          backgroundColor: c.surface2,
          color: c.textSecondary,
          icon: const Icon(LucideIcons.x),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  Widget _buildPreviewStage(
    MediaDraftItem item,
    double maxHeight,
    BriskColors c,
    bool canEdit,
    bool rtl,
  ) {
    final fileSize = _formatBytes(_fileSizes[item.path], isRtl: rtl);
    return ClipRRect(
      borderRadius: BriskRadius.md,
      child: Container(
        constraints: BoxConstraints(minHeight: 168, maxHeight: maxHeight),
        decoration: BoxDecoration(
          color: c.surface2,
          borderRadius: BriskRadius.md,
          border: Border.all(color: c.borderSubtle, width: 1.0),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            AnimatedSwitcher(
              duration: widget.animationsEnabled
                  ? const Duration(milliseconds: 160)
                  : Duration.zero,
              child: item.isImage
                  ? _ImagePreview(
                      key: ValueKey('img:${item.path}'),
                      path: item.path,
                      maxHeight: maxHeight,
                    )
                  : item.isVideo
                      ? _VideoBadgeCard(
                          key: ValueKey('vid:${item.path}'),
                          item: item,
                          sizeLabel: fileSize,
                          isRtl: rtl,
                        )
                      : _DocumentCard(
                          key: ValueKey('doc:${item.path}'),
                          item: item,
                          sizeLabel: fileSize,
                          isRtl: rtl,
                        ),
            ),
            if (canEdit)
              PositionedDirectional(
                top: 10,
                end: 10,
                child: PressScale(
                  enabled: widget.animationsEnabled,
                  onTap: _editActiveItem,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: BriskSpacing.sp12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xE6161B22),
                      borderRadius: BriskRadius.full,
                      border: Border.all(
                        color: const Color(0xFF2E3A4F),
                        width: 1.0,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          LucideIcons.slidersHorizontal,
                          color: Colors.white,
                          size: 14,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          rtl ? 'ویرایش' : 'Edit',
                          style: BriskType.caption(
                            isPersian: rtl,
                            color: Colors.white,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (item.isImage && fileSize.isNotEmpty)
              PositionedDirectional(
                bottom: 8,
                start: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: BriskSpacing.sp8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: c.mediaTimestampPill,
                    borderRadius: BriskRadius.sm,
                  ),
                  child: Text(
                    fileSize,
                    textDirection: TextDirection.ltr,
                    style: BriskType.micro(
                      isPersian: rtl,
                      color: const Color(0xFFD5DEEC),
                      tabular: true,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildThumbnailStrip(BriskColors c, bool rtl) {
    return SizedBox(
      height: 58,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _items.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: BriskSpacing.sp8),
        itemBuilder: (_, index) {
          if (index == _items.length) {
            return PressScale(
              enabled: widget.animationsEnabled,
              onTap: _pickMoreItems,
              child: Tooltip(
                message: rtl ? 'افزودن فایل دیگر' : 'Add another file',
                child: Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    color: c.surface2,
                    borderRadius: BriskRadius.md,
                    border: Border.all(color: c.borderStrong, width: 1.0),
                  ),
                  child: Icon(
                    LucideIcons.plus,
                    color: c.textSecondary,
                    size: 20,
                  ),
                ),
              ),
            );
          }

          final item = _items[index];
          final selected = index == _selectedIndex;
          return GestureDetector(
            onTap: () => setState(() => _selectedIndex = index),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: widget.animationsEnabled
                      ? const Duration(milliseconds: 140)
                      : Duration.zero,
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    color: c.surface2,
                    borderRadius: BriskRadius.md,
                    border: Border.all(
                      color: selected ? c.brandPrimary : c.borderSubtle,
                      width: selected ? 2.0 : 1.0,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: item.isImage
                      ? Image.file(
                          File(item.path),
                          fit: BoxFit.cover,
                          cacheWidth: 160,
                          errorBuilder: (_, _, _) => Icon(
                            LucideIcons.imageOff,
                            size: 20,
                            color: c.textMuted,
                          ),
                        )
                      : Center(
                          child: Icon(
                            item.isVideo
                                ? LucideIcons.video
                                : LucideIcons.fileText,
                            size: 20,
                            color: selected ? c.brandText : c.textMuted,
                          ),
                        ),
                ),
                PositionedDirectional(
                  top: -5,
                  end: -5,
                  child: GestureDetector(
                    onTap: () => _removeAt(index),
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: const Color(0xFF161B22),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color(0xFF3E4E68),
                          width: 1.0,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        LucideIcons.x,
                        size: 11,
                        color: Colors.white,
                      ),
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

  Widget _buildModeToggle(BriskColors c, bool rtl) {
    final quickLabel = rtl ? 'ارسال سریع (فشرده)' : 'Quick (compressed)';
    final origLabel = rtl ? 'کیفیت اصلی (فایل)' : 'Original quality';
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BriskRadius.md,
        border: Border.all(color: c.borderSubtle, width: 1.0),
      ),
      child: Row(
        children: [
          Expanded(
            child: _ModePill(
              icon: LucideIcons.zap,
              label: quickLabel,
              selected: _compress,
              isRtl: rtl,
              animationsEnabled: widget.animationsEnabled,
              onTap: () => setState(() => _compress = true),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _ModePill(
              icon: LucideIcons.fileText,
              label: origLabel,
              selected: !_compress,
              isRtl: rtl,
              animationsEnabled: widget.animationsEnabled,
              onTap: () => setState(() => _compress = false),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildComposerRow(BriskColors c, bool rtl) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: TextField(
            controller: _captionController,
            focusNode: _captionFocusNode,
            autofocus: true,
            minLines: 1,
            maxLines: 4,
            style: BriskType.bodyCompact(
              isPersian: rtl,
              color: c.textPrimary,
            ),
            textInputAction: TextInputAction.newline,
            decoration: InputDecoration(
              hintText: rtl ? 'افزودن توضیح…' : 'Add a caption…',
              hintStyle: BriskType.bodyCompact(
                isPersian: rtl,
                color: c.textMuted,
              ),
              filled: true,
              fillColor: c.surface2,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 10,
              ),
              border: OutlineInputBorder(
                borderRadius: BriskRadius.md,
                borderSide: BorderSide(color: c.borderSubtle),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BriskRadius.md,
                borderSide: BorderSide(color: c.borderSubtle),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BriskRadius.md,
                borderSide: BorderSide(color: c.glacierAccent, width: 1.5),
              ),
            ),
          ),
        ),
        const SizedBox(width: BriskSpacing.sp8),
        BriskButton(
          label: rtl ? 'ارسال' : 'Send',
          leadingIcon: LucideIcons.sendHorizontal,
          isPersian: rtl,
          onPressed: _submit,
        ),
      ],
    );
  }
}

class _ModePill extends StatelessWidget {
  const _ModePill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.isRtl,
    required this.animationsEnabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool isRtl;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: animationsEnabled
            ? const Duration(milliseconds: 140)
            : Duration.zero,
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? c.surfaceSelected : Colors.transparent,
          borderRadius: BriskRadius.sm,
          border: Border.all(
            color: selected ? c.borderSelected : Colors.transparent,
            width: 1.0,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: selected ? c.brandText : c.textSecondary,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BriskType.caption(
                  isPersian: isRtl,
                  color: selected ? c.textPrimary : c.textSecondary,
                  weight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImagePreview extends StatelessWidget {
  const _ImagePreview({
    super.key,
    required this.path,
    required this.maxHeight,
  });

  final String path;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Image.file(
        File(path),
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => SizedBox(
          height: 168,
          child: Center(
            child: Icon(LucideIcons.imageOff, size: 36, color: c.textMuted),
          ),
        ),
      ),
    );
  }
}

class _VideoBadgeCard extends StatelessWidget {
  const _VideoBadgeCard({
    super.key,
    required this.item,
    required this.sizeLabel,
    required this.isRtl,
  });

  final MediaDraftItem item;
  final String sizeLabel;
  final bool isRtl;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final ext = item.filename.contains('.')
        ? item.filename.split('.').last.toUpperCase()
        : 'VIDEO';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      color: c.surface2,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: c.brandSubtle,
              shape: BoxShape.circle,
              border: Border.all(color: c.borderSelected, width: 1.0),
            ),
            alignment: Alignment.center,
            child: Icon(LucideIcons.play, size: 28, color: c.brandText),
          ),
          const SizedBox(height: 14),
          Text(
            item.filename,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            textDirection: BidiDetector.detect(item.filename),
            style: BriskType.bodyCompact(
              isPersian: BidiDetector.containsRtl(item.filename),
              color: c.textPrimary,
              weight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: c.brandSubtle,
                  borderRadius: BriskRadius.sm,
                ),
                child: Text(
                  ext,
                  style: BriskType.micro(
                    color: c.brandText,
                    weight: FontWeight.w600,
                    tabular: false,
                  ),
                ),
              ),
              if (sizeLabel.isNotEmpty) ...[
                const SizedBox(width: BriskSpacing.sp8),
                Text(
                  sizeLabel,
                  textDirection: TextDirection.ltr,
                  style: BriskType.caption(
                    isPersian: isRtl,
                    color: c.textMuted,
                    tabular: true,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({
    super.key,
    required this.item,
    required this.sizeLabel,
    required this.isRtl,
  });

  final MediaDraftItem item;
  final String sizeLabel;
  final bool isRtl;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final ext = item.filename.contains('.')
        ? item.filename.split('.').last.toUpperCase()
        : 'FILE';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 56,
            height: 64,
            decoration: BoxDecoration(
              color: c.brandSubtle,
              borderRadius: BriskRadius.md,
              border: Border.all(color: c.borderSelected, width: 1.0),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(LucideIcons.fileText, color: c.brandText, size: 24),
                const SizedBox(height: 3),
                Text(
                  ext.length > 5 ? ext.substring(0, 5) : ext,
                  style: BriskType.micro(
                    color: c.brandText,
                    weight: FontWeight.w700,
                    tabular: false,
                  ).copyWith(fontSize: 9.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: BriskSpacing.sp16),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.filename,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textDirection: BidiDetector.detect(item.filename),
                  style: BriskType.bodyCompact(
                    isPersian: BidiDetector.containsRtl(item.filename),
                    color: c.textPrimary,
                    weight: FontWeight.w600,
                  ),
                ),
                if (sizeLabel.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    sizeLabel,
                    textDirection: TextDirection.ltr,
                    style: BriskType.caption(
                      isPersian: isRtl,
                      color: c.textMuted,
                      tabular: true,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-pane solid tonal drag-and-drop overlay showing two drop zones:
/// top half for uncompressed original files, bottom half for quick compressed media.
///
/// Wrapped in [IgnorePointer] so native AppKit drag operations reach the window
/// cleanly without interruption.
class MediaDropOverlay extends StatelessWidget {
  const MediaDropOverlay({
    super.key,
    required this.visible,
    this.dropYFraction,
    this.fileCount = 1,
    this.hasMedia = true,
    this.isRtl = false,
    this.animationsEnabled = true,
  });

  final bool visible;
  final double? dropYFraction;
  final int fileCount;
  final bool hasMedia;
  final bool isRtl;
  final bool animationsEnabled;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final animate = animationsEnabled && !reducedMotion;
    final hoveredTop = dropYFraction != null && dropYFraction! < 0.5;
    final hoveredBottom = dropYFraction != null && dropYFraction! >= 0.5;
    final countLabel = BriskDigits.localize('$fileCount', isPersian: isRtl);

    final topTitle = isRtl
        ? 'ارسال بدون فشرده‌سازی (فایل)'
        : 'Send without compression (File)';
    final topSub = isRtl
        ? (fileCount > 1
            ? '$countLabel فایل · کیفیت اصلی'
            : 'کیفیت اصلی بدون تغییر')
        : (fileCount > 1
            ? '$countLabel items · Original quality'
            : 'Keep original quality untouched');

    final bottomTitle = isRtl
        ? 'ارسال سریع (عکس / ویدیو)'
        : 'Quick send (Photo/Video)';
    final bottomSub = isRtl
        ? (fileCount > 1
            ? '$countLabel فایل · فشرده‌سازی بهینه'
            : 'فشرده‌سازی بهینه برای ارسال سریع‌تر')
        : (fileCount > 1
            ? '$countLabel items · Optimized compression'
            : 'Optimized compression for faster sending');

    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: visible ? 1.0 : 0.0,
        duration: animate ? const Duration(milliseconds: 140) : Duration.zero,
        curve: Curves.easeOutCubic,
        child: visible
            ? Directionality(
                textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
                child: Container(
                  color: c.scrim,
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Expanded(
                        child: _DropZoneCard(
                          icon: LucideIcons.fileText,
                          title: topTitle,
                          subtitle: topSub,
                          active: hoveredTop || !hasMedia,
                          accent: c.statusOnline,
                          isRtl: isRtl,
                          animationsEnabled: animate,
                        ),
                      ),
                      if (hasMedia) ...[
                        const SizedBox(height: BriskSpacing.sp16),
                        Expanded(
                          child: _DropZoneCard(
                            icon: LucideIcons.images,
                            title: bottomTitle,
                            subtitle: bottomSub,
                            active: hoveredBottom || (dropYFraction == null),
                            accent: c.brandPrimary,
                            isRtl: isRtl,
                            animationsEnabled: animate,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}

class _DropZoneCard extends StatelessWidget {
  const _DropZoneCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.active,
    required this.accent,
    required this.isRtl,
    required this.animationsEnabled,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool active;
  final Color accent;
  final bool isRtl;
  final bool animationsEnabled;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return AnimatedScale(
      scale: active ? 1.0 : 0.985,
      duration: animationsEnabled
          ? const Duration(milliseconds: 140)
          : Duration.zero,
      curve: Curves.easeOutCubic,
      child: Container(
        decoration: BoxDecoration(
          color: active ? c.surfaceSelected : c.elevated,
          borderRadius: BriskRadius.lg,
          border: Border.all(
            color: active ? accent : c.borderStrong,
            width: active ? 2.0 : 1.0,
          ),
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(BriskSpacing.sp24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: animationsEnabled
                      ? const Duration(milliseconds: 140)
                      : Duration.zero,
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: active ? c.brandSubtle : c.surface2,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: active ? accent : c.borderSubtle,
                      width: 1.5,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    icon,
                    size: 28,
                    color: active ? accent : c.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: BriskType.pageTitle(
                    isPersian: isRtl,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: BriskType.bodyCompact(
                    isPersian: isRtl,
                    color: c.textSecondary,
                    weight: FontWeight.w500,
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

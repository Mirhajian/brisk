import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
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

/// Output returned from [showMediaSendDialog] when the user confirms sending.
class MediaSendResult {
  const MediaSendResult({
    required this.items,
    required this.compress,
    required this.caption,
  });

  final List<MediaDraftItem> items;
  final bool compress;
  final String caption;
}

/// Opens a spring-animated frosted dialog to preview, edit, toggle compression,
/// add/remove items, write a caption, and send staged files or media.
Future<MediaSendResult?> showMediaSendDialog(
  BuildContext context, {
  required List<MediaDraftItem> items,
  bool initialCompress = true,
  bool isRtl = false,
  bool animationsEnabled = true,
}) {
  if (items.isEmpty) return Future<MediaSendResult?>.value(null);

  return showGeneralDialog<MediaSendResult>(
    context: context,
    barrierDismissible: true,
    barrierLabel: isRtl ? 'بستن پیش‌نمایش ارسال' : 'Close media send dialog',
    barrierColor: Colors.black.withValues(alpha: 0.56),
    transitionDuration: animationsEnabled
        ? const Duration(milliseconds: 240)
        : Duration.zero,
    transitionBuilder: (_, anim, _, child) {
      if (!animationsEnabled) return child;
      final fade = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      final scale = Tween<double>(begin: 0.90, end: 1.0).animate(
        CurvedAnimation(parent: anim, curve: BriskCurves.spring),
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
      animationsEnabled: animationsEnabled,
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
  bool _openingEditor = false;

  @override
  void initState() {
    super.initState();
    _items = List<MediaDraftItem>.from(widget.initialItems);
    final hasAnyMedia = _items.any((e) => e.isImage || e.isVideo);
    _compress = hasAnyMedia ? widget.initialCompress : false;
    _captionFocusNode = FocusNode(onKeyEvent: _handleCaptionKey);
    _loadFileSizes();
  }

  @override
  void dispose() {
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
      if (!mounted || editedPath == null || editedPath == item.path) return;
      final editedExt = editedPath.split('.').last.toLowerCase();
      final nextMime = editedExt == 'mp4'
          ? 'video/mp4'
          : (editedExt == 'png' ? 'image/png' : item.mimeType);
      setState(() {
        _items[_selectedIndex] = item.copyWith(
          path: editedPath,
          mimeType: nextMime,
        );
      });
      _loadFileSizes();
    } finally {
      _openingEditor = false;
      if (mounted) _captionFocusNode.requestFocus();
    }
  }

  void _submit() {
    if (_items.isEmpty) return;
    Navigator.of(context).pop(
      MediaSendResult(
        items: List<MediaDraftItem>.unmodifiable(_items),
        compress: _compress,
        caption: _captionController.text.trim(),
      ),
    );
  }

  String _formatBytes(int? bytes) {
    if (bytes == null || bytes < 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final rtl = widget.isRtl;
    final fg = isDark ? Colors.white : const Color(0xFF141B22);
    final active = _activeItem;
    final canEdit = active.isImage || active.isVideo;
    final mediaQuery = MediaQuery.sizeOf(context);
    final dialogWidth = (mediaQuery.width - 64).clamp(380.0, 560.0);
    final maxPreviewHeight = (mediaQuery.height * 0.42).clamp(200.0, 340.0);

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
              child: BriskGlassSurface(
                borderRadius: BorderRadius.circular(20),
                blurSigma: 28,
                opacity: isDark ? 0.88 : 0.94,
                borderColor: isDark
                    ? Colors.white.withValues(alpha: 0.14)
                    : Colors.black.withValues(alpha: 0.08),
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(fg, p, rtl),
                    const SizedBox(height: 12),
                    _buildPreviewStage(active, maxPreviewHeight, p, isDark, fg, canEdit, rtl),
                    const SizedBox(height: 12),
                    _buildThumbnailStrip(p, isDark, fg, rtl),
                    const SizedBox(height: 12),
                    if (_hasMedia) ...[
                      _buildModeToggle(p, isDark, fg, rtl),
                      const SizedBox(height: 12),
                    ],
                    _buildComposerRow(p, isDark, fg, rtl),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(Color fg, BriskPalette p, bool rtl) {
    final count = _items.length;
    final title = _hasMedia
        ? (rtl
            ? (count == 1 ? 'ارسال رسانه' : 'ارسال $count مورد')
            : (count == 1 ? 'Send Media' : 'Send $count Items'))
        : (rtl
            ? (count == 1 ? 'ارسال فایل' : 'ارسال $count فایل')
            : (count == 1 ? 'Send File' : 'Send $count Files'));

    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              color: fg,
              fontSize: 16,
              fontWeight: FontWeight.w700,
              letterSpacing: rtl ? 0 : -0.2,
            ),
          ),
        ),
        PressScale(
          enabled: widget.animationsEnabled,
          onTap: () => Navigator.of(context).pop(),
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: fg.withValues(alpha: 0.08),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.close_rounded, color: fg.withValues(alpha: 0.78), size: 18),
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewStage(
    MediaDraftItem item,
    double maxHeight,
    BriskPalette p,
    bool isDark,
    Color fg,
    bool canEdit,
    bool rtl,
  ) {
    final fileSize = _formatBytes(_fileSizes[item.path]);
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        constraints: BoxConstraints(minHeight: 168, maxHeight: maxHeight),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF0A1017) : const Color(0xFFEAF0F5),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06),
          ),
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
                          accent: p.accent,
                          isDark: isDark,
                          fg: fg,
                        )
                      : _DocumentCard(
                          key: ValueKey('doc:${item.path}'),
                          item: item,
                          sizeLabel: fileSize,
                          accent: p.accent,
                          isDark: isDark,
                          fg: fg,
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
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xC80F1722),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.28),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.tune_rounded, color: Colors.white, size: 15),
                        const SizedBox(width: 5),
                        Text(
                          rtl ? 'ویرایش' : 'Edit',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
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
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xB30F1722),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    fileSize,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildThumbnailStrip(BriskPalette p, bool isDark, Color fg, bool rtl) {
    return SizedBox(
      height: 58,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _items.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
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
                    color: fg.withValues(alpha: isDark ? 0.08 : 0.06),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: fg.withValues(alpha: 0.16),
                    ),
                  ),
                  child: Icon(Icons.add_rounded, color: fg.withValues(alpha: 0.8), size: 22),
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
                    color: isDark ? const Color(0xFF1A2633) : const Color(0xFFE7EEF4),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: selected ? p.accent : fg.withValues(alpha: 0.12),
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
                            Icons.broken_image_rounded,
                            size: 20,
                            color: p.mutedText,
                          ),
                        )
                      : Center(
                          child: Icon(
                            item.isVideo
                                ? Icons.videocam_rounded
                                : Icons.insert_drive_file_rounded,
                            size: 22,
                            color: selected ? p.accent : p.mutedText,
                          ),
                        ),
                ),
                PositionedDirectional(
                  top: -5,
                  end: -5,
                  child: GestureDetector(
                    onTap: () => _removeAt(index),
                    child: Container(
                      width: 19,
                      height: 19,
                      decoration: BoxDecoration(
                        color: const Color(0xE01A232E),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
                      ),
                      child: const Icon(Icons.close_rounded, size: 11, color: Colors.white),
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

  Widget _buildModeToggle(BriskPalette p, bool isDark, Color fg, bool rtl) {
    final quickLabel = rtl ? 'ارسال سریع (فشرده)' : 'Quick (compressed)';
    final origLabel = rtl ? 'کیفیت اصلی (فایل)' : 'Original quality';
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: isDark ? 0.06 : 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: fg.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _ModePill(
              icon: Icons.bolt_rounded,
              label: quickLabel,
              selected: _compress,
              accent: p.accent,
              fg: fg,
              animationsEnabled: widget.animationsEnabled,
              onTap: () => setState(() => _compress = true),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _ModePill(
              icon: Icons.insert_drive_file_outlined,
              label: origLabel,
              selected: !_compress,
              accent: p.accent,
              fg: fg,
              animationsEnabled: widget.animationsEnabled,
              onTap: () => setState(() => _compress = false),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildComposerRow(BriskPalette p, bool isDark, Color fg, bool rtl) {
    const azure = Color(0xFF2EA6FF);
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
            style: TextStyle(color: fg, fontSize: 14),
            textInputAction: TextInputAction.newline,
            decoration: InputDecoration(
              hintText: rtl ? 'افزودن توضیح…' : 'Add a caption…',
              hintStyle: TextStyle(color: p.mutedText, fontSize: 13.5),
              filled: true,
              fillColor: isDark ? const Color(0xFF101922) : const Color(0xFFF1F5F8),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: fg.withValues(alpha: 0.08)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: fg.withValues(alpha: 0.08)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: azure.withValues(alpha: 0.75), width: 1.3),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        PressScale(
          enabled: widget.animationsEnabled,
          onTap: _submit,
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF3CB1FF), azure],
              ),
              borderRadius: BorderRadius.circular(999),
              boxShadow: [
                BoxShadow(
                  color: azure.withValues(alpha: 0.36),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  rtl ? 'ارسال' : 'Send',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 6),
                Transform.flip(
                  flipX: rtl,
                  child: const Icon(
                    Icons.send_rounded,
                    color: Colors.white,
                    size: 16,
                  ),
                ),
              ],
            ),
          ),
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
    required this.accent,
    required this.fg,
    required this.animationsEnabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final Color accent;
  final Color fg;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: animationsEnabled
            ? const Duration(milliseconds: 160)
            : Duration.zero,
        curve: BriskCurves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.22) : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected ? accent.withValues(alpha: 0.55) : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: selected ? accent : fg.withValues(alpha: 0.62),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.2,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? fg : fg.withValues(alpha: 0.68),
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
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Image.file(
        File(path),
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => const SizedBox(
          height: 168,
          child: Center(
            child: Icon(Icons.broken_image_rounded, size: 42, color: Colors.white38),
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
    required this.accent,
    required this.isDark,
    required this.fg,
  });

  final MediaDraftItem item;
  final String sizeLabel;
  final Color accent;
  final bool isDark;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    final ext = item.filename.contains('.')
        ? item.filename.split('.').last.toUpperCase()
        : 'VIDEO';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [const Color(0xFF142130), const Color(0xFF0C141E)]
              : [const Color(0xFFE7EFF7), const Color(0xFFDCE7F2)],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.18),
              shape: BoxShape.circle,
              border: Border.all(color: accent.withValues(alpha: 0.48), width: 1.5),
            ),
            child: Icon(Icons.play_arrow_rounded, size: 36, color: accent),
          ),
          const SizedBox(height: 14),
          Text(
            item.filename,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(color: fg, fontSize: 14.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  ext,
                  style: TextStyle(
                    color: accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              if (sizeLabel.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  sizeLabel,
                  style: TextStyle(color: fg.withValues(alpha: 0.62), fontSize: 12),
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
    required this.accent,
    required this.isDark,
    required this.fg,
  });

  final MediaDraftItem item;
  final String sizeLabel;
  final Color accent;
  final bool isDark;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    final ext = item.filename.contains('.')
        ? item.filename.split('.').last.toUpperCase()
        : 'FILE';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 56,
            height: 64,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: isDark ? 0.18 : 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: accent.withValues(alpha: 0.40)),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.insert_drive_file_rounded, color: accent, size: 26),
                const SizedBox(height: 2),
                Text(
                  ext.length > 5 ? ext.substring(0, 5) : ext,
                  style: TextStyle(
                    color: accent,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.filename,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: fg, fontSize: 14.5, fontWeight: FontWeight.w600),
                ),
                if (sizeLabel.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    sizeLabel,
                    style: TextStyle(color: fg.withValues(alpha: 0.62), fontSize: 12),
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

/// Full-pane translucent frosted drag-and-drop overlay showing two drop zones:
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
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hoveredTop = dropYFraction != null && dropYFraction! < 0.5;
    final hoveredBottom = dropYFraction != null && dropYFraction! >= 0.5;

    final topTitle = isRtl
        ? 'ارسال بدون فشرده‌سازی (فایل)'
        : 'Send without compression (File)';
    final topSub = isRtl
        ? (fileCount > 1 ? '$fileCount فایل • کیفیت اصلی' : 'کیفیت اصلی بدون تغییر')
        : (fileCount > 1
            ? '$fileCount items • Original quality'
            : 'Keep original quality untouched');

    final bottomTitle = isRtl
        ? 'ارسال سریع (عکس / ویدیو)'
        : 'Quick send (Photo/Video)';
    final bottomSub = isRtl
        ? (fileCount > 1
            ? '$fileCount فایل • فشرده‌سازی بهینه'
            : 'فشرده‌سازی بهینه برای ارسال سریع‌تر')
        : (fileCount > 1
            ? '$fileCount items • Optimized compression'
            : 'Optimized compression for faster sending');

    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: visible ? 1.0 : 0.0,
        duration: animationsEnabled
            ? const Duration(milliseconds: 160)
            : Duration.zero,
        curve: BriskCurves.easeOut,
        child: visible
            ? Container(
                color: (isDark ? const Color(0xFF0A1118) : const Color(0xFFE9F0F6))
                    .withValues(alpha: isDark ? 0.52 : 0.62),
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    Expanded(
                      child: _DropZoneCard(
                        icon: Icons.insert_drive_file_rounded,
                        title: topTitle,
                        subtitle: topSub,
                        active: hoveredTop || !hasMedia,
                        accent: const Color(0xFF34C759),
                        isDark: isDark,
                        animationsEnabled: animationsEnabled,
                      ),
                    ),
                    if (hasMedia) ...[
                      const SizedBox(height: 16),
                      Expanded(
                        child: _DropZoneCard(
                          icon: Icons.photo_library_rounded,
                          title: bottomTitle,
                          subtitle: bottomSub,
                          active: hoveredBottom || (dropYFraction == null),
                          accent: p.accent,
                          isDark: isDark,
                          animationsEnabled: animationsEnabled,
                        ),
                      ),
                    ],
                  ],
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
    required this.isDark,
    required this.animationsEnabled,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool active;
  final Color accent;
  final bool isDark;
  final bool animationsEnabled;

  @override
  Widget build(BuildContext context) {
    final fg = isDark ? Colors.white : const Color(0xFF141B22);
    return AnimatedScale(
      scale: active ? 1.0 : 0.985,
      duration: animationsEnabled
          ? const Duration(milliseconds: 140)
          : Duration.zero,
      curve: BriskCurves.easeOut,
      child: BriskGlassSurface(
        borderRadius: BorderRadius.circular(22),
        blurSigma: 24,
        opacity: active ? (isDark ? 0.80 : 0.88) : (isDark ? 0.56 : 0.70),
        tint: active
            ? Color.alphaBlend(
                accent.withValues(alpha: isDark ? 0.20 : 0.12),
                isDark ? const Color(0xFF162230) : Colors.white,
              )
            : null,
        borderColor: active
            ? accent.withValues(alpha: 0.85)
            : fg.withValues(alpha: 0.16),
        borderWidth: active ? 2.0 : 1.1,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: animationsEnabled
                      ? const Duration(milliseconds: 140)
                      : Duration.zero,
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: active ? 0.26 : 0.12),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: accent.withValues(alpha: active ? 0.75 : 0.30),
                      width: 1.5,
                    ),
                  ),
                  child: Icon(
                    icon,
                    size: 32,
                    color: active ? accent : fg.withValues(alpha: 0.65),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: fg,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: fg.withValues(alpha: 0.68),
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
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

import 'dart:io' show File;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../core/localization.dart';
import '../core/markdown_blocks.dart';
import '../core/text_direction.dart';
import '../core/theme.dart';
import '../platform/media_save_service.dart';
import '../services/models.dart';
import 'widgets/brisk_icons.dart';
import 'widgets/media_album_bubble.dart';
import 'widgets/media_lightbox.dart';
import 'widgets/mention_hover_card.dart';
import 'widgets/motion.dart';

class MessageBubble extends StatefulWidget {
  const MessageBubble({
    super.key,
    required this.message,
    this.showSender = false,
    this.showAvatar = false,
    this.senderAvatarUrl,
    this.senderAvatarBytes,
    this.senderAvatarLoader,
    required this.groupedWithPrev,
    this.groupedWithNext = false,
    required this.strings,
    this.fontSize = 13.5,
    this.bubbleRadius = 16.0,
    this.animationsEnabled = true,
    this.animateEntrance = false,
    this.isPinned = false,
    this.repliedMessage,
    this.uploadProgress,
    this.onCancelUpload,
    this.onOpenMedia,
    this.selectionMode = false,
    this.isSelected = false,
    this.onSelectStart,
    this.onToggleSelect,
    this.onReply,
    this.onEdit,
    this.onDelete,
    this.onReact,
    this.onTogglePin,
    this.onForward,
    this.onSave,
    this.onAvatarTap,
    this.onMentionTap,
    this.mentionResolver,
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
  final double bubbleRadius;
  final bool animationsEnabled;
  final bool animateEntrance;
  final bool isPinned;
  final ChatMessage? repliedMessage;
  final double? uploadProgress;
  final VoidCallback? onCancelUpload;
  final void Function(ChatMessage msg)? onOpenMedia;
  final bool selectionMode;
  final bool isSelected;
  final VoidCallback? onSelectStart;
  final VoidCallback? onToggleSelect;
  final VoidCallback? onReply;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final ValueChanged<String>? onReact;
  final VoidCallback? onTogglePin;
  final VoidCallback? onForward;
  final VoidCallback? onSave;
  final void Function(String userId)? onAvatarTap;
  final void Function(String mention)? onMentionTap;
  final ({String displayName, String handle, Uint8List? avatarBytes})? Function(String mention)?
      mentionResolver;
  final Future<Uint8List?> Function(String mediaSourceJson)? mediaLoader;

  static final RegExp _stickerFilenameRegex = RegExp(
    r'^\d{3}_[A-Za-z0-9_-]{6,}(\.(webp|gif|png))?$',
    caseSensitive: false,
  );
  static final RegExp _rawMediaFilenameRegex = RegExp(
    r'^(clipboard_\d+|IMG_\d+|DSC_\d+|image|photo|video|screenshot.*)\.(png|jpg|jpeg|webp|gif|mp4|mov)$',
    caseSensitive: false,
  );

  static bool isStickerMessage(ChatMessage msg) {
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

  static bool shouldSuppressCaption(ChatMessage msg) {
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

  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble> {
  static final DateFormat _timeFmt = DateFormat('HH:mm');
  static final DateFormat _monthDayFmt = DateFormat('MMM d');
  static final RegExp _urlRegex = RegExp(r'https?://[^\s<>()]+');
  static const _quickReactions = ['❤️', '👍', '🤯', '🤣', '😢', '🔥', '👎'];
  static const List<Color> _senderPalette = [
    Color(0xFF6AB2F2),
    Color(0xFF7BC862),
    Color(0xFFE5A93C),
    Color(0xFFEE7AAE),
    Color(0xFF9F84F7),
    Color(0xFF65C6C4),
  ];

  String? _cachedBody;
  String? _cachedSenderId;
  String? _cachedMediaKind;
  String? _cachedMediaFilename;
  String? _cachedMediaSourceJson;
  int? _cachedTimestampMs;
  TextDirection _cachedDir = TextDirection.ltr;
  List<MessageBlock> _cachedBlocks = const [];
  bool _cachedHasCodeBlock = false;
  List<String> _cachedUrls = const [];
  bool _cachedIsSticker = false;
  bool _cachedSuppressCaption = false;
  bool _cachedIsAnimatedHint = false;
  Color _cachedSenderColor = const Color(0xFF6AB2F2);
  String _cachedFormattedTime = '';

  void _syncMessageCache(ChatMessage msg) {
    final bodyChanged = msg.body != _cachedBody;
    if (bodyChanged) {
      _cachedBody = msg.body;
      _cachedDir = BidiDetector.detect(msg.body);
      final blocks = msg.body.contains('```')
          ? MarkdownBlocks.parse(msg.body)
          : <MessageBlock>[
              MessageBlock(type: MessageBlockType.text, content: msg.body),
            ];
      _cachedBlocks = blocks;
      _cachedHasCodeBlock =
          blocks.any((b) => b.type == MessageBlockType.codeBlock);
      _cachedUrls = (_cachedHasCodeBlock ||
              (!msg.body.contains('http://') && !msg.body.contains('https://')))
          ? const <String>[]
          : _extractUrls(msg.body);
    }
    if (msg.senderId != _cachedSenderId) {
      _cachedSenderId = msg.senderId;
      _cachedSenderColor = _computeSenderColor(msg.senderId);
    }
    if (msg.timestampMs != _cachedTimestampMs) {
      _cachedTimestampMs = msg.timestampMs;
      _cachedFormattedTime = _timeFmt.format(msg.timestamp);
    }
    if (bodyChanged ||
        msg.mediaKind != _cachedMediaKind ||
        msg.mediaFilename != _cachedMediaFilename ||
        msg.mediaSourceJson != _cachedMediaSourceJson) {
      _cachedMediaKind = msg.mediaKind;
      _cachedMediaFilename = msg.mediaFilename;
      _cachedMediaSourceJson = msg.mediaSourceJson;
      _cachedIsSticker = _isStickerMessage(msg);
      _cachedSuppressCaption = _shouldSuppressCaption(msg);
      _cachedIsAnimatedHint = _isAnimatedHint(msg);
    }
  }

  static bool _isStickerMessage(ChatMessage msg) => MessageBubble.isStickerMessage(msg);

  static bool _shouldSuppressCaption(ChatMessage msg) =>
      MessageBubble.shouldSuppressCaption(msg);

  static bool _isAnimatedHint(ChatMessage msg) {
    final filename = (msg.mediaFilename ?? '').toLowerCase();
    final body = msg.body.toLowerCase();
    final source = (msg.mediaSourceJson ?? '').toLowerCase();
    return filename.endsWith('.webp') ||
        filename.endsWith('.gif') ||
        body.endsWith('.webp') ||
        body.endsWith('.gif') ||
        _isStickerMessage(msg) ||
        (source.startsWith('file://') &&
            (source.endsWith('.webp') || source.endsWith('.gif')));
  }

  static Color _computeSenderColor(String senderId) {
    final len = senderId.length;
    var hash = 0;
    for (var i = 0; i < len; i++) {
      hash = (hash * 31 + senderId.codeUnitAt(i)) & 0x7fffffff;
    }
    return _senderPalette[hash % _senderPalette.length];
  }

  void _showContextMenu(BuildContext context, Offset position) {
    final s = widget.strings;
    final msg = widget.message;
    final p = context.palette;
    final screen = MediaQuery.sizeOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final menuWidth = 236.0;
    final estimatedHeight = 360.0;
    final left = (position.dx + menuWidth > screen.width - 12)
        ? (screen.width - menuWidth - 12).clamp(12.0, screen.width)
        : position.dx.clamp(12.0, screen.width);
    final top = (position.dy + estimatedHeight > screen.height - 16)
        ? (screen.height - estimatedHeight - 16).clamp(16.0, screen.height)
        : position.dy.clamp(16.0, screen.height);

    final now = DateTime.now();
    final isToday = now.year == msg.timestamp.year &&
        now.month == msg.timestamp.month &&
        now.day == msg.timestamp.day;
    final timeStr = isToday
        ? 'today at ${_timeFmt.format(msg.timestamp)}'
        : '${_monthDayFmt.format(msg.timestamp)} at ${_timeFmt.format(msg.timestamp)}';

    final isLocalUnsent = msg.id.startsWith('local-');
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
        final glassBg = isDark
            ? const Color(0xCC171B22)
            : const Color(0xD6FFFFFF);
        final borderCol = isDark
            ? Colors.white.withValues(alpha: 0.14)
            : Colors.black.withValues(alpha: 0.10);
        final textCol = isDark ? Colors.white : const Color(0xFF1A1F24);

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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Translucent floating reaction strip
                    if (!isLocalUnsent) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                          decoration: BoxDecoration(
                            color: glassBg,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: borderCol),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
                                blurRadius: 18,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final e in _quickReactions)
                                InkWell(
                                  borderRadius: BorderRadius.circular(18),
                                  onTap: () {
                                    Navigator.of(ctx).pop();
                                    widget.onReact?.call(e);
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                    child: Text(e, style: const TextStyle(fontSize: 20)),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    ],
                    // Translucent frosted context menu card
                    ClipRRect(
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
                              if (!isLocalUnsent && widget.onReply != null)
                                _GlassMenuRow(
                                  icon: Icons.reply_rounded,
                                  label: s.reply,
                                  shortcut: '⌘R',
                                  textColor: textCol,
                                  mutedColor: p.mutedText,
                                  onTap: () => Navigator.of(ctx).pop('reply'),
                                ),
                              _GlassMenuRow(
                                icon: Icons.copy_rounded,
                                label: s.isRtl ? 'کپی متن' : 'Copy Text',
                                shortcut: '⌘C',
                                textColor: textCol,
                                mutedColor: p.mutedText,
                                onTap: () => Navigator.of(ctx).pop('copy'),
                              ),
                              if (!isLocalUnsent && msg.isOwn && widget.onEdit != null)
                                _GlassMenuRow(
                                  icon: Icons.edit_outlined,
                                  label: s.edit,
                                  shortcut: '⌘E',
                                  textColor: textCol,
                                  mutedColor: p.mutedText,
                                  onTap: () => Navigator.of(ctx).pop('edit'),
                                ),
                              if (!isLocalUnsent && widget.onTogglePin != null)
                                _GlassMenuRow(
                                  icon: widget.isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                                  label: widget.isPinned ? s.unpin : s.pin,
                                  textColor: textCol,
                                  mutedColor: p.mutedText,
                                  onTap: () => Navigator.of(ctx).pop('pin'),
                                ),
                              if (widget.onSave != null)
                                _GlassMenuRow(
                                  icon: Icons.bookmark_add_outlined,
                                  label: s.isRtl ? 'ذخیره پیام' : 'Save Message',
                                  textColor: textCol,
                                  mutedColor: p.mutedText,
                                  onTap: () => Navigator.of(ctx).pop('save'),
                                ),
                              if (msg.mediaSourceJson != null &&
                                  msg.mediaSourceJson!.isNotEmpty &&
                                  (msg.mediaSourceJson!.startsWith('file://') ||
                                      widget.mediaLoader != null)) ...[
                                _GlassMenuRow(
                                  icon: Icons.download_rounded,
                                  label: s.isRtl ? 'ذخیره در Downloads' : 'Save to Downloads',
                                  textColor: textCol,
                                  mutedColor: p.mutedText,
                                  onTap: () => Navigator.of(ctx).pop('download'),
                                ),
                                _GlassMenuRow(
                                  icon: Icons.save_alt_rounded,
                                  label: s.isRtl ? 'ذخیره در مسیر دلخواه…' : 'Save As…',
                                  textColor: textCol,
                                  mutedColor: p.mutedText,
                                  onTap: () => Navigator.of(ctx).pop('save_as'),
                                ),
                              ],
                              if (widget.onForward != null)
                                _GlassMenuRow(
                                  icon: Icons.shortcut_rounded,
                                  label: s.forward,
                                  trailing: Icon(Icons.chevron_right_rounded, size: 16, color: p.mutedText),
                                  textColor: textCol,
                                  mutedColor: p.mutedText,
                                  onTap: () => Navigator.of(ctx).pop('forward'),
                                ),
                              if (widget.onSelectStart != null)
                                _GlassMenuRow(
                                  icon: Icons.check_circle_outline_rounded,
                                  label: s.isRtl ? 'انتخاب' : 'Select',
                                  textColor: textCol,
                                  mutedColor: p.mutedText,
                                  onTap: () => Navigator.of(ctx).pop('select'),
                                ),
                              Divider(height: 10, thickness: 0.6, color: borderCol),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                                child: Row(
                                  children: [
                                    BriskDeliveryTick(
                                      status: msg.deliveryStatus,
                                      size: 13,
                                      color: p.mutedText,
                                      readColor: p.accent,
                                      animate: false,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        timeStr,
                                        style: TextStyle(fontSize: 12, color: p.mutedText),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (msg.isOwn && widget.onDelete != null) ...[
                                Divider(height: 10, thickness: 0.6, color: borderCol),
                                _GlassMenuRow(
                                  icon: Icons.delete_outline_rounded,
                                  label: s.delete,
                                  textColor: const Color(0xFFE56065),
                                  mutedColor: const Color(0xFFE56065),
                                  onTap: () => Navigator.of(ctx).pop('delete'),
                                ),
                              ],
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
        );
      },
    ).then((choice) {
      if (choice == 'reply') widget.onReply?.call();
      if (choice == 'save') widget.onSave?.call();
      if (choice == 'forward') widget.onForward?.call();
      if (choice == 'select') widget.onSelectStart?.call();
      if (choice == 'pin') widget.onTogglePin?.call();
      if (choice == 'edit') widget.onEdit?.call();
      if (choice == 'delete') widget.onDelete?.call();
      if (choice == 'copy') {
        Clipboard.setData(ClipboardData(text: msg.body));
      }
      if (choice == 'download' || choice == 'save_as') {
        Future<Uint8List?> loadBytes() async {
          final src = msg.mediaSourceJson;
          if (src == null || src.isEmpty) return null;
          if (src.startsWith('file://')) {
            final f = File(Uri.parse(src).toFilePath());
            return f.existsSync() ? f.readAsBytes() : null;
          }
          return widget.mediaLoader?.call(src);
        }
        loadBytes().then((bytes) {
          if (bytes == null || !context.mounted) return;
          if (choice == 'save_as') {
            MediaSaveService.saveAs(
              context,
              bytes: bytes,
              filename: msg.mediaFilename,
              isRtl: s.isRtl,
            );
          } else {
            MediaSaveService.saveToDownloads(
              context,
              bytes: bytes,
              filename: msg.mediaFilename,
              isRtl: s.isRtl,
            );
          }
        });
      }
    });
  }

  List<String> _extractUrls(String text) {
    final matches = _urlRegex.allMatches(text);
    final seen = <String>{};
    final out = <String>[];
    for (final m in matches) {
      final url = m.group(0);
      if (url != null && seen.add(url)) {
        out.add(url);
        if (out.length >= 2) break;
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final msg = widget.message;
    _syncMessageCache(msg);
    final isOwn = msg.isOwn;
    final dir = _cachedDir;
    final blocks = _cachedBlocks;
    final hasCodeBlock = _cachedHasCodeBlock;
    final urls = _cachedUrls;
    final formattedTime = _cachedFormattedTime;
    final senderColor = _cachedSenderColor;
    final isSinglePlainBlock = blocks.length == 1 &&
        blocks.first.type == MessageBlockType.text &&
        urls.isEmpty &&
        msg.mediaKind == null;

    final rOuter = widget.bubbleRadius;
    final rInner = (widget.bubbleRadius * 0.34).clamp(4.0, 8.0);
    final showTail = !widget.groupedWithNext;

    final radius = BorderRadius.only(
      topLeft: Radius.circular(!isOwn && widget.groupedWithPrev ? rInner : rOuter),
      topRight: Radius.circular(isOwn && widget.groupedWithPrev ? rInner : rOuter),
      bottomLeft: Radius.circular(!isOwn ? (showTail ? 3 : rInner) : rOuter),
      bottomRight: Radius.circular(isOwn ? (showTail ? 3 : rInner) : rOuter),
    );

    final bodyTextColor = isOwn ? p.outgoingText : Theme.of(context).colorScheme.onSurface;
    final metaColor = isOwn ? p.outgoingMeta : p.mutedText;
    final readTickColor = (Theme.of(context).brightness == Brightness.light && isOwn)
        ? p.outgoingText
        : p.accent;

    final metaRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.isPinned) ...[
          BriskPinGlyph(size: 10.5, color: metaColor),
          const SizedBox(width: 4),
        ],
        if (msg.isEdited) ...[
          Text(
            widget.strings.edited,
            style: TextStyle(fontSize: 10, color: metaColor, fontStyle: FontStyle.italic),
          ),
          const SizedBox(width: 4),
        ],
        Text(
          formattedTime,
          style: TextStyle(fontSize: 10, color: metaColor),
        ),
        if (isOwn) ...[
          const SizedBox(width: 3),
          BriskDeliveryTick(
            status: msg.deliveryStatus,
            size: 12.5,
            color: metaColor,
            readColor: readTickColor,
            animate: widget.animationsEnabled,
          ),
        ],
      ],
    );

    final isSticker = _cachedIsSticker &&
        ((msg.mediaSourceJson?.startsWith('file://') ?? false) ||
            widget.mediaLoader != null);
    final suppressCaption = _cachedSuppressCaption;
    final isAnimatedHint = _cachedIsAnimatedHint;
    final hasRenderableImage = msg.mediaKind == 'image' &&
        msg.mediaSourceJson != null &&
        (msg.mediaSourceJson!.startsWith('file://') || widget.mediaLoader != null);
    final isUploading = msg.id.startsWith('local-');
    final isMediaOnlyOverlay = suppressCaption && (hasRenderableImage || msg.mediaKind == 'video');
    final openMediaCb = widget.onOpenMedia != null ? () => widget.onOpenMedia!(msg) : null;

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
                  if (widget.isPinned) ...[
                    const BriskPinGlyph(size: 10, color: pillTextColor),
                    const SizedBox(width: 3),
                  ],
                  if (msg.isEdited) ...[
                    Text(
                      widget.strings.edited,
                      style: const TextStyle(
                        fontSize: 9.5,
                        color: pillTextColor,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                    const SizedBox(width: 3),
                  ],
                  Text(
                    formattedTime,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                      color: pillTextColor,
                    ),
                  ),
                  if (isOwn) ...[
                    const SizedBox(width: 3),
                    BriskDeliveryTick(
                      status: msg.deliveryStatus,
                      size: 12,
                      color: pillTextColor,
                      readColor: pillReadColor,
                      animate: widget.animationsEnabled,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    final Widget bubbleWidget;

    if (isSticker) {
      bubbleWidget = Column(
        crossAxisAlignment: isOwn ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.showSender && !isOwn)
            Padding(
              padding: const EdgeInsets.only(bottom: 4, left: 2),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.42),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  msg.senderName,
                  style: TextStyle(
                    fontSize: (widget.fontSize - 1.5).clamp(10.5, 13.0),
                    fontWeight: FontWeight.w600,
                    color: senderColor,
                  ),
                ),
              ),
            ),
          if (widget.repliedMessage != null)
            Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: p.incomingBubble.withValues(alpha: 0.88),
                border: Border(
                  left: BorderSide(color: p.accent, width: 2.6),
                ),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.repliedMessage!.senderName,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: p.accent,
                    ),
                  ),
                  Text(
                    widget.repliedMessage!.body,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: p.mutedText),
                  ),
                ],
              ),
            ),
          Stack(
            clipBehavior: Clip.none,
            children: [
              _ImageAttachment(
                mediaSourceJson: msg.mediaSourceJson!,
                mediaLoader: widget.mediaLoader,
                title: msg.senderName,
                subtitle: formattedTime,
                isSticker: true,
                isAnimatedHint: isAnimatedHint,
                isUploading: isUploading,
                uploadProgress: widget.uploadProgress,
                onCancelUpload: widget.onCancelUpload,
                animate: widget.animationsEnabled,
                onOpen: openMediaCb,
                bottomPadding: 0,
              ),
              Positioned(
                right: 4,
                bottom: 4,
                child: buildFrostedMetaPill(),
              ),
            ],
          ),
        ],
      );
    } else {
      final hasHeaderAboveMedia =
          msg.isForwarded || (widget.showSender && !isOwn) || widget.repliedMessage != null;
      final isVisualMedia = msg.mediaKind == 'image' || (msg.mediaKind == 'video' && suppressCaption);
      bubbleWidget = Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          padding: EdgeInsets.symmetric(
            horizontal: isVisualMedia ? (isMediaOnlyOverlay && !hasHeaderAboveMedia ? 3.5 : 5) : 11,
            vertical: isVisualMedia ? (isMediaOnlyOverlay && !hasHeaderAboveMedia ? 3.5 : 5) : 7,
          ),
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
                dir == TextDirection.rtl ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (msg.isForwarded)
                GestureDetector(
                  onTap: widget.onMentionTap != null
                      ? () => widget.onMentionTap!(msg.forwardedFromSender!)
                      : null,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 5),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                    decoration: BoxDecoration(
                      color: (isOwn ? Colors.black : p.accent).withValues(alpha: 0.12),
                      border: Border(
                        left: widget.strings.isRtl
                            ? BorderSide.none
                            : BorderSide(
                                color: isOwn ? p.outgoingText.withValues(alpha: 0.78) : p.accent,
                                width: 2.5,
                              ),
                        right: widget.strings.isRtl
                            ? BorderSide(
                                color: isOwn ? p.outgoingText.withValues(alpha: 0.78) : p.accent,
                                width: 2.5,
                              )
                            : BorderSide.none,
                      ),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.strings.isRtl ? 'ارسال‌شده از' : 'Forwarded from',
                          style: TextStyle(
                            fontSize: 10.2,
                            fontWeight: FontWeight.w500,
                            color: isOwn ? p.outgoingText.withValues(alpha: 0.85) : p.accent,
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                msg.forwardedFromRoom != null && msg.forwardedFromRoom!.isNotEmpty
                                    ? '${msg.forwardedFromSender} · ${msg.forwardedFromRoom}'
                                    : msg.forwardedFromSender!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.4,
                                  fontWeight: FontWeight.w700,
                                  color: isOwn ? p.outgoingText : p.accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              if (widget.showSender && !isOwn)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: GestureDetector(
                    onTap: widget.onAvatarTap != null
                        ? () => widget.onAvatarTap!(msg.senderId)
                        : null,
                    child: Text(
                      msg.senderName,
                      style: TextStyle(
                        fontSize: (widget.fontSize - 1.5).clamp(10.5, 14.0),
                        fontWeight: FontWeight.w600,
                        color: senderColor,
                      ),
                    ),
                  ),
                ),
              if (widget.repliedMessage != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: (isOwn ? Colors.black : p.accent).withValues(alpha: 0.14),
                    border: Border(
                      left: BorderSide(
                        color: isOwn ? p.outgoingText.withValues(alpha: 0.72) : p.accent,
                        width: 2.6,
                      ),
                    ),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.repliedMessage!.senderName,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: isOwn ? p.outgoingText : p.accent,
                        ),
                      ),
                      Text(
                        widget.repliedMessage!.body,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: metaColor),
                      ),
                    ],
                  ),
                ),
              if (hasRenderableImage)
                Stack(
                  children: [
                    _ImageAttachment(
                      mediaSourceJson: msg.mediaSourceJson!,
                      mediaLoader: widget.mediaLoader,
                      title: msg.senderName,
                      subtitle: formattedTime,
                      isAnimatedHint: isAnimatedHint,
                      isUploading: isUploading,
                      uploadProgress: widget.uploadProgress,
                      onCancelUpload: widget.onCancelUpload,
                      animate: widget.animationsEnabled,
                      onOpen: openMediaCb,
                      bottomPadding: isMediaOnlyOverlay ? 0 : 4,
                    ),
                    if (isMediaOnlyOverlay)
                      Positioned(
                        right: 6,
                        bottom: 6,
                        child: buildFrostedMetaPill(),
                      ),
                  ],
                )
              else if (msg.mediaKind == 'audio')
                _VoiceAttachmentRow(
                  label: msg.mediaFilename ?? widget.strings.voiceMessage,
                  accent: isOwn ? p.outgoingText : p.accent,
                  muted: metaColor,
                )
              else if (msg.mediaKind == 'video' && suppressCaption)
                Stack(
                  children: [
                    Container(
                      constraints: const BoxConstraints(minWidth: 200, minHeight: 112),
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 30),
                      decoration: BoxDecoration(
                        color: p.codeBg.withValues(alpha: isOwn ? 0.45 : 0.85),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.videocam_rounded,
                            size: 24,
                            color: isOwn ? p.outgoingText : p.accent,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              msg.mediaFilename ?? 'Video',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: widget.fontSize - 1,
                                fontWeight: FontWeight.w500,
                                color: bodyTextColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isUploading)
                      Positioned.fill(
                        child: Center(
                          child: BriskUploadProgressRing(
                            progress: widget.uploadProgress,
                            onCancel: widget.onCancelUpload,
                            animate: widget.animationsEnabled,
                          ),
                        ),
                      ),
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: buildFrostedMetaPill(),
                    ),
                  ],
                )
              else if (msg.mediaKind != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: p.codeBg.withValues(alpha: isOwn ? 0.4 : 0.8),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        msg.mediaKind == 'video'
                            ? Icons.videocam_rounded
                            : Icons.insert_drive_file_rounded,
                        size: 18,
                        color: isOwn ? p.outgoingText : p.accent,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          msg.mediaFilename ?? msg.body,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: widget.fontSize - 1,
                            fontWeight: FontWeight.w500,
                            color: bodyTextColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (suppressCaption) ...[
                if (!isMediaOnlyOverlay) ...[
                  const SizedBox(height: 3),
                  metaRow,
                ],
              ] else if (isSinglePlainBlock)
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 10,
                  runSpacing: 2,
                  children: [
                    _TextBlockView(
                      content: blocks.first.content,
                      direction: dir,
                      textColor: bodyTextColor,
                      fontSize: widget.fontSize,
                      accentColor: isOwn ? p.outgoingText : p.accent,
                      isRtl: widget.strings.isRtl,
                      animate: widget.animationsEnabled,
                      onMentionTap: widget.onMentionTap,
                      mentionResolver: widget.mentionResolver,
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
                    _CodeBlockView(block: block, strings: widget.strings)
                  else
                    _TextBlockView(
                      content: block.content,
                      direction: dir,
                      textColor: bodyTextColor,
                      fontSize: widget.fontSize,
                    ),
                for (final url in urls)
                  _PrivacyLinkChip(
                    url: url,
                    isOwn: isOwn,
                    strings: widget.strings,
                  ),
                const SizedBox(height: 3),
                metaRow,
              ],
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
    }

    return BubbleEntrance(
      enabled: widget.animationsEnabled && (msg.isOwn || widget.animateEntrance),
      isOwn: isOwn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (widget.selectionMode) {
            widget.onToggleSelect?.call();
            return;
          }
          final hw = HardwareKeyboard.instance;
          if (hw.isMetaPressed || hw.isControlPressed) {
            widget.onSelectStart?.call();
          }
        },
        onSecondaryTapDown: (d) => _showContextMenu(context, d.globalPosition),
        onLongPressStart: (d) {
          if (!widget.selectionMode) {
            _showContextMenu(context, d.globalPosition);
          }
        },
        child: AnimatedContainer(
          duration: widget.animationsEnabled
              ? const Duration(milliseconds: 140)
              : Duration.zero,
          curve: Curves.easeOutCubic,
          width: double.infinity,
          color: widget.isSelected
              ? p.accent.withValues(alpha: 0.16)
              : Colors.transparent,
          padding: EdgeInsets.only(
            top: widget.groupedWithPrev ? 3 : 7,
            bottom: widget.groupedWithNext ? 3 : 7,
            left: 18,
            right: 18,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AnimatedSize(
                duration: widget.animationsEnabled
                    ? const Duration(milliseconds: 160)
                    : Duration.zero,
                curve: Curves.easeOutCubic,
                child: widget.selectionMode
                    ? Padding(
                        padding: const EdgeInsetsDirectional.only(end: 12),
                        child: AnimatedContainer(
                          duration: widget.animationsEnabled
                              ? const Duration(milliseconds: 140)
                              : Duration.zero,
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: widget.isSelected
                                ? p.accent
                                : Colors.black.withValues(alpha: 0.16),
                            border: Border.all(
                              color: widget.isSelected
                                  ? p.accent
                                  : Colors.white.withValues(alpha: 0.55),
                              width: 1.8,
                            ),
                          ),
                          child: AnimatedOpacity(
                            duration: widget.animationsEnabled
                                ? const Duration(milliseconds: 120)
                                : Duration.zero,
                            opacity: widget.isSelected ? 1.0 : 0.0,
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
                  ignoring: widget.selectionMode,
                  child: Row(
                    mainAxisAlignment: isOwn ? MainAxisAlignment.end : MainAxisAlignment.start,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (widget.showAvatar && !isOwn) ...[
                        if (!widget.groupedWithNext)
                          MouseRegion(
                            cursor: widget.onAvatarTap != null
                                ? SystemMouseCursors.click
                                : MouseCursor.defer,
                            child: GestureDetector(
                              onTap: widget.onAvatarTap != null
                                  ? () => widget.onAvatarTap!(msg.senderId)
                                  : null,
                              child: BriskAvatar(
                                initials: msg.senderName.trim().isEmpty
                                    ? '?'
                                    : String.fromCharCodes(msg.senderName.trim().runes.take(2)).toUpperCase(),
                                color: senderColor,
                                size: 28,
                                fontSize: 10.5,
                                imageBytes: widget.senderAvatarBytes,
                                imageKey: widget.senderAvatarUrl,
                                imageLoader: widget.senderAvatarLoader,
                              ),
                            ),
                          )
                        else
                          const SizedBox(width: 28),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: hasCodeBlock ? 720 : 520),
                          child: Column(
                            crossAxisAlignment: isOwn ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                            children: [
                              bubbleWidget,
                              if (msg.reactions.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Wrap(
                                    spacing: 4,
                                    runSpacing: 4,
                                    children: [
                                      for (final r in msg.reactions)
                                        ReactionPop(
                                          enabled: widget.animationsEnabled,
                                          trigger: r.count,
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(12),
                                            onTap: () => widget.onReact?.call(r.key),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 7,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: r.reactedByMe
                                                    ? p.accent.withValues(alpha: 0.28)
                                                    : p.incomingBubble,
                                                borderRadius: BorderRadius.circular(12),
                                                border: Border.all(
                                                  color: r.reactedByMe ? p.accent : p.divider,
                                                ),
                                              ),
                                              child: Text(
                                                '${r.key} ${r.count}',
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

class _GlassMenuRow extends StatefulWidget {
  const _GlassMenuRow({
    required this.icon,
    required this.label,
    required this.textColor,
    required this.mutedColor,
    required this.onTap,
    this.shortcut,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final Color textColor;
  final Color mutedColor;
  final VoidCallback onTap;
  final String? shortcut;
  final Widget? trailing;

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
            color: _hover ? context.palette.accent.withValues(alpha: 0.24) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 16, color: widget.textColor),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.label,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: widget.textColor),
                ),
              ),
              if (widget.shortcut != null)
                Text(
                  widget.shortcut!,
                  style: TextStyle(fontSize: 11, color: widget.mutedColor),
                ),
              if (widget.trailing != null) widget.trailing!,
            ],
          ),
        ),
      ),
    );
  }
}

class _PrivacyLinkChip extends StatelessWidget {
  const _PrivacyLinkChip({
    required this.url,
    required this.isOwn,
    required this.strings,
  });

  final String url;
  final bool isOwn;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final uri = Uri.tryParse(url);
    final host = uri?.host ?? url;
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () {
          Clipboard.setData(ClipboardData(text: url));
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(strings.linkCopied),
              duration: const Duration(milliseconds: 1400),
            ),
          );
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: BoxDecoration(
            color: (isOwn ? Colors.black : p.accent).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
            border: Border(
              left: BorderSide(
                color: isOwn ? p.outgoingText.withValues(alpha: 0.7) : p.accent,
                width: 2.5,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.link_rounded, size: 14, color: isOwn ? p.outgoingText : p.accent),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  host,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: isOwn ? p.outgoingText : p.accent,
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

class _VoiceAttachmentRow extends StatelessWidget {
  const _VoiceAttachmentRow({
    required this.label,
    required this.accent,
    required this.muted,
  });

  final String label;
  final Color accent;
  final Color muted;

  static const _bars = [0.25, 0.5, 0.8, 0.45, 0.92, 0.6, 0.35, 0.72, 1.0, 0.55, 0.4, 0.68, 0.48, 0.25];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(shape: BoxShape.circle, color: accent.withValues(alpha: 0.18)),
            child: Icon(Icons.play_arrow_rounded, color: accent, size: 20),
          ),
          const SizedBox(width: 9),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              BriskWaveform(
                bars: _bars,
                progress: 0.0,
                activeColor: accent,
                inactiveColor: accent.withValues(alpha: 0.48),
                height: 18,
              ),
              const SizedBox(height: 2),
              Text(label, style: TextStyle(fontSize: 10.5, color: muted)),
            ],
          ),
        ],
      ),
    );
  }
}

class _ImageAttachment extends StatefulWidget {
  const _ImageAttachment({
    required this.mediaSourceJson,
    this.mediaLoader,
    this.title,
    this.subtitle,
    this.isSticker = false,
    this.isAnimatedHint = false,
    this.isUploading = false,
    this.uploadProgress,
    this.onCancelUpload,
    this.animate = true,
    this.onOpen,
    this.bottomPadding = 4,
  });

  final String mediaSourceJson;
  final Future<Uint8List?> Function(String)? mediaLoader;
  final String? title;
  final String? subtitle;
  final bool isSticker;
  final bool isAnimatedHint;
  final bool isUploading;
  final double? uploadProgress;
  final VoidCallback? onCancelUpload;
  final bool animate;
  final VoidCallback? onOpen;
  final double bottomPadding;

  @override
  State<_ImageAttachment> createState() => _ImageAttachmentState();
}

class _ImageAttachmentState extends State<_ImageAttachment> {
  File? _localFile;
  File? _previousLocalFile;
  Future<Uint8List?>? _future;
  Object? _cachedProviderSource;
  int? _cachedProviderWidth;
  ImageProvider? _cachedProvider;

  ImageProvider _resolveFileProvider(File file, int? cacheWidth) {
    if (_cachedProvider != null &&
        _cachedProviderSource == file.path &&
        _cachedProviderWidth == cacheWidth) {
      return _cachedProvider!;
    }
    final provider = ResizeImage.resizeIfNeeded(
      cacheWidth,
      null,
      FileImage(file),
    );
    _cachedProviderSource = file.path;
    _cachedProviderWidth = cacheWidth;
    _cachedProvider = provider;
    return provider;
  }

  ImageProvider _resolveMemoryProvider(Uint8List bytes, int? cacheWidth) {
    if (_cachedProvider != null &&
        identical(_cachedProviderSource, bytes) &&
        _cachedProviderWidth == cacheWidth) {
      return _cachedProvider!;
    }
    final provider = ResizeImage.resizeIfNeeded(
      cacheWidth,
      null,
      MemoryImage(bytes),
    );
    _cachedProviderSource = bytes;
    _cachedProviderWidth = cacheWidth;
    _cachedProvider = provider;
    return provider;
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

  static bool _hasAnimatedHeader(Uint8List bytes) {
    // GIF87a / GIF89a
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return true;
    }
    // RIFF....WEBP (may contain animation frames)
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _initSource();
  }

  @override
  void didUpdateWidget(_ImageAttachment oldWidget) {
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

  Widget _wrapWithUploadOverlay(Widget child) {
    if (!widget.isUploading) return child;
    return Stack(
      alignment: Alignment.center,
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.22),
              ),
            ),
          ),
        ),
        BriskUploadProgressRing(
          progress: widget.uploadProgress,
          onCancel: widget.onCancelUpload,
          animate: widget.animate,
        ),
      ],
    );
  }

  Widget _buildLocalImage(File file) {
    final skipCacheWidth = widget.isAnimatedHint;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheWidth = skipCacheWidth
        ? null
        : widget.isSticker
            ? (200 * dpr).round().clamp(200, 480)
            : (340 * dpr).round().clamp(340, 680);
    final provider = _resolveFileProvider(file, cacheWidth);
    final needsBoundary = skipCacheWidth || widget.isUploading;

    Widget core = widget.isSticker
        ? ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 200, maxHeight: 200),
            child: _wrapWithUploadOverlay(
              Image(
                image: provider,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => const SizedBox(
                  width: 120,
                  height: 120,
                  child: Center(child: Icon(Icons.broken_image_outlined, size: 28)),
                ),
              ),
            ),
          )
        : Padding(
            padding: EdgeInsets.only(bottom: widget.bottomPadding),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340, maxHeight: 290),
                child: _wrapWithUploadOverlay(
                  Image(
                    image: provider,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.medium,
                    errorBuilder: (_, _, _) => const SizedBox(
                      width: 180,
                      height: 120,
                      child: Center(child: Icon(Icons.broken_image_outlined, size: 28)),
                    ),
                  ),
                ),
              ),
            ),
          );
    if (needsBoundary) {
      core = RepaintBoundary(child: core);
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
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
        child: core,
      ),
    );
  }

  Widget _buildMemoryImage(Uint8List bytes) {
    final isAnimated = widget.isAnimatedHint || _hasAnimatedHeader(bytes);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheWidth = isAnimated
        ? null
        : widget.isSticker
            ? (200 * dpr).round().clamp(200, 480)
            : (340 * dpr).round().clamp(340, 680);
    final provider = _resolveMemoryProvider(bytes, cacheWidth);
    final needsBoundary = isAnimated || widget.isUploading;

    Widget core = widget.isSticker
        ? ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 200, maxHeight: 200),
            child: _wrapWithUploadOverlay(
              Image(
                image: provider,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
              ),
            ),
          )
        : Padding(
            padding: EdgeInsets.only(bottom: widget.bottomPadding),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340, maxHeight: 290),
                child: _wrapWithUploadOverlay(
                  Image(
                    image: provider,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
              ),
            ),
          );
    if (needsBoundary) {
      core = RepaintBoundary(child: core);
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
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
        child: core,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final localFile = _localFile;
    if (localFile != null) {
      return _buildLocalImage(localFile);
    }

    final future = _future;
    if (future == null) {
      return const SizedBox.shrink();
    }

    return FutureBuilder<Uint8List?>(
      future: future,
      builder: (_, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          final fallbackFile = _previousLocalFile;
          if (fallbackFile != null) {
            return _buildLocalImage(fallbackFile);
          }
          return SizedBox(
            width: widget.isSticker ? 160 : 240,
            height: widget.isSticker ? 160 : 140,
            child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
          );
        }
        final bytes = snap.data;
        if (bytes == null) return const SizedBox.shrink();
        return _buildMemoryImage(bytes);
      },
    );
  }
}

class _TextBlockView extends StatelessWidget {
  const _TextBlockView({
    required this.content,
    required this.direction,
    required this.textColor,
    required this.fontSize,
    this.accentColor,
    this.isRtl = false,
    this.animate = true,
    this.onMentionTap,
    this.mentionResolver,
  });

  final String content;
  final TextDirection direction;
  final Color textColor;
  final double fontSize;
  final Color? accentColor;
  final bool isRtl;
  final bool animate;
  final void Function(String mention)? onMentionTap;
  final ({String displayName, String handle, Uint8List? avatarBytes})? Function(String mention)?
      mentionResolver;

  static final RegExp _mentionRegex = RegExp(
    r'(?<![A-Za-z0-9._%+\-/])@([A-Za-z0-9._\-]+(?::[A-Za-z0-9.\-]+(?::\d+)?)?)',
  );

  List<InlineSpan> _buildTextWithMentions(String text, TextStyle? baseStyle, Color linkColor) {
    final matches = _mentionRegex.allMatches(text).toList();
    if (matches.isEmpty) return [TextSpan(text: text)];
    final result = <InlineSpan>[];
    var cursor = 0;
    for (final m in matches) {
      if (m.start > cursor) {
        result.add(TextSpan(text: text.substring(cursor, m.start)));
      }
      final raw = m.group(0)!;
      final resolved = mentionResolver?.call(raw);
      final displayName = resolved?.displayName ?? raw.split(':').first.replaceFirst('@', '');
      final handle = resolved?.handle ?? raw.split(':').first.replaceFirst('@', '');
      result.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: MentionHoverTarget(
            displayName: displayName,
            username: handle,
            avatarBytes: resolved?.avatarBytes,
            isRtl: isRtl,
            animate: animate,
            onTap: onMentionTap != null ? () => onMentionTap!(raw) : null,
            child: Text(
              raw,
              textDirection: TextDirection.ltr,
              style: baseStyle?.copyWith(
                color: linkColor,
                fontWeight: FontWeight.w500,
                decoration: TextDecoration.underline,
                decorationColor: linkColor.withValues(alpha: 0.45),
              ),
            ),
          ),
        ),
      );
      cursor = m.end;
    }
    if (cursor < text.length) {
      result.add(TextSpan(text: text.substring(cursor)));
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final spans = content.contains('`')
        ? MarkdownBlocks.splitInlineCode(content)
        : <({bool isCode, String text})>[(isCode: false, text: content)];
    final baseStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
          height: 1.38,
          fontSize: fontSize,
          fontWeight: FontWeight.w400,
          color: textColor,
        );
    final linkColor = accentColor ?? p.accent;
    final hasMentions = spans.any(
      (s) => !s.isCode && s.text.contains('@') && _mentionRegex.hasMatch(s.text),
    );

    return Directionality(
      textDirection: direction,
      child: hasMentions
          ? Text.rich(
              TextSpan(
                style: baseStyle,
                children: [
                  for (final s in spans)
                    if (s.isCode)
                      TextSpan(
                        text: ' ${s.text} ',
                        style: TextStyle(
                          fontFamily: 'Menlo',
                          fontSize: (fontSize - 1.2).clamp(10.5, 16.0),
                          color: textColor,
                          backgroundColor: p.codeBg.withValues(alpha: 0.65),
                        ),
                      )
                    else
                      ..._buildTextWithMentions(s.text, baseStyle, linkColor),
                ],
              ),
              textDirection: direction,
            )
          : SelectableText.rich(
              TextSpan(
                style: baseStyle,
                children: [
                  for (final s in spans)
                    if (s.isCode)
                      TextSpan(
                        text: ' ${s.text} ',
                        style: TextStyle(
                          fontFamily: 'Menlo',
                          fontSize: (fontSize - 1.2).clamp(10.5, 16.0),
                          color: textColor,
                          backgroundColor: p.codeBg.withValues(alpha: 0.65),
                        ),
                      )
                    else
                      TextSpan(text: s.text),
                ],
              ),
              textDirection: direction,
            ),
    );
  }
}

class _CodeBlockView extends StatelessWidget {
  const _CodeBlockView({required this.block, required this.strings});

  final MessageBlock block;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: p.codeBg,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: p.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              children: [
                Text(
                  block.language ?? 'code',
                  style: TextStyle(fontSize: 10, color: p.mutedText, fontFamily: 'Menlo'),
                ),
                const Spacer(),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  icon: const Icon(Icons.copy_rounded, size: 12),
                  label: Text(strings.copy, style: const TextStyle(fontSize: 11)),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: block.content));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(strings.copied),
                        duration: const Duration(milliseconds: 900),
                      ),
                    );
                  },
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
                block.content,
                style: const TextStyle(fontFamily: 'Menlo', fontSize: 12, height: 1.4),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

import 'dart:io' show File;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/emoji/brisk_emoji.dart';
import '../core/localization.dart';
import '../core/markdown_blocks.dart';
import '../core/text_direction.dart';
import '../platform/media_save_service.dart';
import '../services/models.dart';
import 'design/design_system.dart';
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
    this.highlighted = false,
    this.highlightPulseKey,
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
    this.onEditTags,
    this.savedTags = const [],
    this.onTagTap,
    this.onAvatarTap,
    this.onMentionTap,
    this.onRetry,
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
  final bool highlighted;
  final Object? highlightPulseKey;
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
  final VoidCallback? onEditTags;
  final List<String> savedTags;
  final ValueChanged<String>? onTagTap;
  final void Function(String userId)? onAvatarTap;
  final void Function(String mention)? onMentionTap;
  final VoidCallback? onRetry;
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
  static final DateFormat _monthDayFmt = DateFormat('MMM d');
  static final RegExp _urlRegex = RegExp(r'https?://[^\s<>()]+');
  static const _quickReactions = ['❤️', '👍', '🤯', '🤣', '😢', '🔥', '👎'];

  String? _cachedBody;
  String? _cachedMediaKind;
  String? _cachedMediaFilename;
  String? _cachedMediaSourceJson;
  List<MessageBlock> _cachedBlocks = const [];
  bool _cachedHasCodeBlock = false;
  List<String> _cachedUrls = const [];
  bool _cachedIsSticker = false;
  bool _cachedSuppressCaption = false;
  bool _cachedIsAnimatedHint = false;

  void _syncMessageCache(ChatMessage msg) {
    final bodyChanged = msg.body != _cachedBody;
    if (bodyChanged) {
      _cachedBody = msg.body;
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

  void _showContextMenu(BuildContext context, Offset position) {
    final s = widget.strings;
    final msg = widget.message;
    final c = context.briskColors;
    final screen = MediaQuery.sizeOf(context);
    final brightness = Theme.of(context).brightness;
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
    final formattedClock = BriskDateFormatter.formatMessageTime(
      msg.timestamp,
      isPersian: s.isRtl,
    );
    final timeStr = isToday
        ? (s.isRtl ? 'امروز ساعت $formattedClock' : 'today at $formattedClock')
        : (s.isRtl
            ? '${BriskDateFormatter.formatDateSeparator(msg.timestamp, isPersian: true)} ساعت $formattedClock'
            : '${_monthDayFmt.format(msg.timestamp)} at $formattedClock');

    final isLocalUnsent = msg.id.startsWith('local-');
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss menu',
      barrierColor: c.scrim,
      transitionDuration:
          reducedMotion ? Duration.zero : const Duration(milliseconds: 140),
      transitionBuilder: (_, anim, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1.0).animate(
            CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
          ),
          alignment: Alignment.topLeft,
          child: child,
        ),
      ),
      pageBuilder: (ctx, _, _) {
        final shadow = BriskElevation.floating(brightness);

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
                    // Solid L3 floating reaction strip (zero blur, neutral shadow only)
                    if (!isLocalUnsent) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: BriskSpacing.sp8,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: c.elevated,
                          borderRadius: BriskRadius.full,
                          boxShadow: shadow,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final e in _quickReactions)
                              InkWell(
                                borderRadius: BriskRadius.full,
                                onTap: () {
                                  Navigator.of(ctx).pop();
                                  widget.onReact?.call(e);
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 3,
                                  ),
                                  child: BriskEmojiGlyph(emoji: e, size: 22),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp8),
                    ],
                    // Solid L3 context menu card (zero blur, neutral shadow only)
                    Container(
                      width: menuWidth,
                      padding: const EdgeInsets.symmetric(vertical: BriskSpacing.sp4),
                      decoration: BoxDecoration(
                        color: c.elevated,
                        borderRadius: BriskRadius.md,
                        boxShadow: shadow,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!isLocalUnsent && widget.onReply != null)
                            _ContextMenuRow(
                              icon: Icons.reply_rounded,
                              label: s.reply,
                              shortcut: '⌘R',
                              textColor: c.textPrimary,
                              mutedColor: c.textMuted,
                              isPersian: s.isRtl,
                              onTap: () => Navigator.of(ctx).pop('reply'),
                            ),
                          _ContextMenuRow(
                            icon: Icons.copy_rounded,
                            label: s.isRtl ? 'کپی متن' : 'Copy text',
                            shortcut: '⌘C',
                            textColor: c.textPrimary,
                            mutedColor: c.textMuted,
                            isPersian: s.isRtl,
                            onTap: () => Navigator.of(ctx).pop('copy'),
                          ),
                          if (!isLocalUnsent && msg.isOwn && widget.onEdit != null)
                            _ContextMenuRow(
                              icon: Icons.edit_outlined,
                              label: s.edit,
                              shortcut: '⌘E',
                              textColor: c.textPrimary,
                              mutedColor: c.textMuted,
                              isPersian: s.isRtl,
                              onTap: () => Navigator.of(ctx).pop('edit'),
                            ),
                          if (!isLocalUnsent && widget.onTogglePin != null)
                            _ContextMenuRow(
                              icon: widget.isPinned
                                  ? Icons.push_pin_rounded
                                  : Icons.push_pin_outlined,
                              label: widget.isPinned ? s.unpin : s.pin,
                              textColor: c.textPrimary,
                              mutedColor: c.textMuted,
                              isPersian: s.isRtl,
                              onTap: () => Navigator.of(ctx).pop('pin'),
                            ),
                          if (!isLocalUnsent && widget.onEditTags != null)
                            _ContextMenuRow(
                              icon: LucideIcons.hash,
                              label: s.isRtl ? 'برچسب‌ها' : 'Tags',
                              textColor: c.textPrimary,
                              mutedColor: c.textMuted,
                              isPersian: s.isRtl,
                              onTap: () => Navigator.of(ctx).pop('tags'),
                            ),
                          if (widget.onSave != null)
                            _ContextMenuRow(
                              icon: Icons.bookmark_add_outlined,
                              label: s.isRtl ? 'ذخیره پیام' : 'Save message',
                              textColor: c.textPrimary,
                              mutedColor: c.textMuted,
                              isPersian: s.isRtl,
                              onTap: () => Navigator.of(ctx).pop('save'),
                            ),
                          if (msg.mediaSourceJson != null &&
                              msg.mediaSourceJson!.isNotEmpty &&
                              (msg.mediaSourceJson!.startsWith('file://') ||
                                  widget.mediaLoader != null)) ...[
                            _ContextMenuRow(
                              icon: Icons.download_rounded,
                              label: s.isRtl ? 'ذخیره در Downloads' : 'Save to Downloads',
                              textColor: c.textPrimary,
                              mutedColor: c.textMuted,
                              isPersian: s.isRtl,
                              onTap: () => Navigator.of(ctx).pop('download'),
                            ),
                            _ContextMenuRow(
                              icon: Icons.save_alt_rounded,
                              label: s.isRtl ? 'ذخیره در مسیر دلخواه…' : 'Save as…',
                              textColor: c.textPrimary,
                              mutedColor: c.textMuted,
                              isPersian: s.isRtl,
                              onTap: () => Navigator.of(ctx).pop('save_as'),
                            ),
                          ],
                          if (widget.onForward != null)
                            _ContextMenuRow(
                              icon: Icons.shortcut_rounded,
                              label: s.forward,
                              trailing: Icon(
                                Icons.chevron_right_rounded,
                                size: 16,
                                color: c.textMuted,
                              ),
                              textColor: c.textPrimary,
                              mutedColor: c.textMuted,
                              isPersian: s.isRtl,
                              onTap: () => Navigator.of(ctx).pop('forward'),
                            ),
                          if (widget.onSelectStart != null)
                            _ContextMenuRow(
                              icon: Icons.check_circle_outline_rounded,
                              label: s.isRtl ? 'انتخاب' : 'Select',
                              textColor: c.textPrimary,
                              mutedColor: c.textMuted,
                              isPersian: s.isRtl,
                              onTap: () => Navigator.of(ctx).pop('select'),
                            ),
                          Divider(height: 10, thickness: 1, color: c.borderSubtle),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                            child: Row(
                              children: [
                                BriskDeliveryTick(
                                  status: msg.deliveryStatus,
                                  size: 13,
                                  color: c.textMuted,
                                  readColor: c.glacierAccent,
                                  errorColor: c.statusDanger,
                                  animate: false,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    timeStr,
                                    style: BriskType.caption(
                                      color: c.textMuted,
                                      tabular: true,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (msg.isOwn && widget.onDelete != null) ...[
                            Divider(height: 10, thickness: 1, color: c.borderSubtle),
                            _ContextMenuRow(
                              icon: Icons.delete_outline_rounded,
                              label: s.delete,
                              textColor: c.statusDangerText,
                              mutedColor: c.statusDangerText,
                              isPersian: s.isRtl,
                              onTap: () => Navigator.of(ctx).pop('delete'),
                            ),
                          ],
                        ],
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
      if (choice == 'tags') widget.onEditTags?.call();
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
    final c = context.briskColors;
    final msg = widget.message;
    _syncMessageCache(msg);
    final isOwn = msg.isOwn;
    final dir = BidiDetector.detect(msg.body, fallback: widget.strings.direction);
    final isPersianMsg = dir == TextDirection.rtl;
    final blocks = _cachedBlocks;
    final hasCodeBlock = _cachedHasCodeBlock;
    final urls = _cachedUrls;
    final formattedTime = BriskDateFormatter.formatMessageTime(
      msg.timestamp,
      isPersian: widget.strings.isRtl,
    );
    final senderColor = BriskAvatarHelper.toneFor(msg.senderId, c);
    final senderLabelColor = BriskAvatarHelper.foregroundFor(senderColor, c);
    final isSinglePlainBlock = blocks.length == 1 &&
        blocks.first.type == MessageBlockType.text &&
        urls.isEmpty &&
        msg.mediaKind == null;

    // Physical Tapered Ink-Nib Bubble geometry (`DESIGN.md` Section 4):
    // Outgoing ALWAYS right (`bottomRight: 4`), incoming ALWAYS left (`bottomLeft: 4`).
    final radius = isOwn
        ? BriskRadius.outgoingBubble(
            isFirstInGroup: !widget.groupedWithPrev,
            isLastInGroup: !widget.groupedWithNext,
          )
        : BriskRadius.incomingBubble(
            isFirstInGroup: !widget.groupedWithPrev,
            isLastInGroup: !widget.groupedWithNext,
          );

    final bodyTextColor = isOwn ? c.bubbleOutgoingText : c.textPrimary;
    final metaColor = isOwn ? c.bubbleOutgoingMeta : c.textMuted;
    final readTickColor = isOwn ? c.bubbleOutgoingRead : c.glacierAccent;
    final isFailed = isOwn && msg.deliveryStatus == DeliveryStatus.failed;
    const failedCaptionColor = Color(0xFFFFD6D9);

    final metaRow = Directionality(
      textDirection: dir,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.isPinned) ...[
            BriskPinGlyph(size: 10.5, color: metaColor),
            const SizedBox(width: 4),
          ],
          if (msg.isEdited) ...[
            Text(
              widget.strings.edited,
              style: BriskType.micro(
                isPersian: widget.strings.isRtl,
                color: metaColor,
                tabular: false,
              ).copyWith(fontSize: 10.5),
            ),
            const SizedBox(width: 4),
          ],
          if (isFailed)
            Flexible(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onRetry,
                child: Text(
                  widget.strings.isRtl
                      ? 'ناموفق · تلاش مجدد'
                      : 'Failed · Retry',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.micro(
                    isPersian: widget.strings.isRtl,
                    color: failedCaptionColor,
                    weight: FontWeight.w600,
                    tabular: false,
                  ).copyWith(fontSize: 10.5, height: 1.1),
                ),
              ),
            )
          else ...[
            Text(
              formattedTime,
              style: BriskType.micro(
                isPersian: widget.strings.isRtl,
                color: metaColor,
                tabular: true,
              ).copyWith(fontSize: 10.5, height: 1.1),
            ),
            if (isOwn) ...[
              const SizedBox(width: 3),
              BriskDeliveryTick(
                status: msg.deliveryStatus,
                size: 13,
                color: metaColor,
                readColor: readTickColor,
                errorColor: c.statusDanger,
                animate: widget.animationsEnabled,
              ),
            ],
          ],
        ],
      ),
    );

    final isSticker = _cachedIsSticker &&
        ((msg.mediaSourceJson?.startsWith('file://') ?? false) ||
            widget.mediaLoader != null);
    final jumboEmojis = (!isSticker &&
            msg.mediaKind == null &&
            msg.body.isNotEmpty)
        ? BriskEmoji.parseEmojiOnly(msg.body)
        : null;
    final suppressCaption = _cachedSuppressCaption;
    final isAnimatedHint = _cachedIsAnimatedHint;
    final hasRenderableImage = msg.mediaKind == 'image' &&
        msg.mediaSourceJson != null &&
        (msg.mediaSourceJson!.startsWith('file://') || widget.mediaLoader != null);
    final isUploading = msg.id.startsWith('local-');
    final isMediaOnlyOverlay = suppressCaption && (hasRenderableImage || msg.mediaKind == 'video');
    final openMediaCb = widget.onOpenMedia != null ? () => widget.onOpenMedia!(msg) : null;

    Widget buildSolidMetaPill() {
      const pillTextColor = Color(0xFFF5F8FF);
      return IgnorePointer(
        child: Directionality(
          textDirection: dir,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
            decoration: BoxDecoration(
              color: c.mediaTimestampPill,
              borderRadius: BriskRadius.full,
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
                    style: BriskType.micro(
                      isPersian: widget.strings.isRtl,
                      color: pillTextColor,
                      tabular: false,
                    ).copyWith(fontSize: 10),
                  ),
                  const SizedBox(width: 3),
                ],
                Text(
                  formattedTime,
                  style: BriskType.micro(
                    color: pillTextColor,
                    tabular: true,
                  ).copyWith(fontSize: 10.5, height: 1.1),
                ),
                if (isOwn && msg.deliveryStatus != DeliveryStatus.failed) ...[
                  const SizedBox(width: 3),
                  BriskDeliveryTick(
                    status: msg.deliveryStatus,
                    size: 12.5,
                    color: pillTextColor,
                    readColor: c.bubbleOutgoingRead,
                    errorColor: c.statusDanger,
                    animate: widget.animationsEnabled,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    Widget buildReplyQuoteBox(ChatMessage replied) {
      final quoteBg = isOwn ? c.bubbleOutgoingQuoteBg : c.incomingQuoteBg;
      final quoteBorder = isOwn ? c.bubbleOutgoingQuoteBorder : c.borderSubtle;
      final quoteSenderColor = isOwn ? c.bubbleOutgoingRead : c.glacierAccent;
      final quoteBodyColor = isOwn ? c.bubbleOutgoingMeta : c.textSecondary;
      final repliedDir = BidiDetector.detect(replied.body);

      return Directionality(
        textDirection: widget.strings.direction,
        child: Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: BoxDecoration(
            color: quoteBg,
            border: Border.all(color: quoteBorder, width: 1.0),
            borderRadius: BriskRadius.sm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.reply, size: 13, color: quoteSenderColor),
                  const SizedBox(width: 4),
                  Flexible(
                    child: BriskEmojiText(
                      replied.senderName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.caption(
                        isPersian: BidiDetector.detect(replied.senderName) == TextDirection.rtl,
                        color: quoteSenderColor,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 1),
              Directionality(
                textDirection: repliedDir,
                child: BriskEmojiText(
                  replied.body,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.caption(
                    isPersian: repliedDir == TextDirection.rtl,
                    color: quoteBodyColor,
                    weight: FontWeight.w400,
                  ),
                ),
              ),
            ],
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
                  color: c.surface2,
                  borderRadius: BriskRadius.full,
                  border: Border.all(color: c.borderSubtle),
                ),
                child: BriskEmojiText(
                  msg.senderName,
                  style: BriskType.caption(
                    isPersian: BidiDetector.detect(msg.senderName) == TextDirection.rtl,
                    color: senderLabelColor,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          if (widget.repliedMessage != null) buildReplyQuoteBox(widget.repliedMessage!),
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
                child: buildSolidMetaPill(),
              ),
            ],
          ),
        ],
      );
    } else if (jumboEmojis != null) {
      final glyphSize = BriskEmoji.jumboSizeForCount(jumboEmojis.length);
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
                  color: c.surface2,
                  borderRadius: BriskRadius.full,
                  border: Border.all(color: c.borderSubtle),
                ),
                child: BriskEmojiText(
                  msg.senderName,
                  style: BriskType.caption(
                    isPersian: BidiDetector.detect(msg.senderName) == TextDirection.rtl,
                    color: senderLabelColor,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          if (msg.isForwarded)
            Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: isOwn ? c.bubbleOutgoing : c.surface2,
                border: Border.all(color: c.borderSubtle, width: 1.0),
                borderRadius: BriskRadius.sm,
              ),
              child: BriskEmojiText(
                '${widget.strings.isRtl ? 'ارسال‌شده از' : 'Forwarded from'} '
                '${msg.forwardedFromRoom != null && msg.forwardedFromRoom!.isNotEmpty ? '${msg.forwardedFromSender} · ${msg.forwardedFromRoom}' : msg.forwardedFromSender!}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BriskType.caption(
                  isPersian: widget.strings.isRtl,
                  color: isOwn ? c.bubbleOutgoingMeta : c.textSecondary,
                  weight: FontWeight.w500,
                ),
              ),
            ),
          if (widget.repliedMessage != null) buildReplyQuoteBox(widget.repliedMessage!),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < jumboEmojis.length; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                BriskEmojiGlyph(
                  emoji: jumboEmojis[i],
                  size: glyphSize,
                  textStyle: BriskType.body(color: bodyTextColor),
                ),
              ],
            ],
          ),
          const SizedBox(height: 3),
          buildSolidMetaPill(),
        ],
      );
    } else {
      final hasHeaderAboveMedia =
          msg.isForwarded || (widget.showSender && !isOwn) || widget.repliedMessage != null;
      final isVisualMedia = msg.mediaKind == 'image' || (msg.mediaKind == 'video' && suppressCaption);
      final stretchQuote =
          (widget.repliedMessage != null || msg.isForwarded) && !isVisualMedia;
      final innerColumn = Column(
        crossAxisAlignment: stretchQuote
            ? CrossAxisAlignment.stretch
            : (isPersianMsg ? CrossAxisAlignment.end : CrossAxisAlignment.start),
        mainAxisSize: MainAxisSize.min,
        children: [
            if (msg.isForwarded)
              GestureDetector(
                onTap: widget.onMentionTap != null
                    ? () => widget.onMentionTap!(msg.forwardedFromSender!)
                    : null,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: isOwn ? c.bubbleOutgoingQuoteBg : c.incomingQuoteBg,
                    border: Border.all(
                      color: isOwn ? c.bubbleOutgoingQuoteBorder : c.borderSubtle,
                      width: 1.0,
                    ),
                    borderRadius: BriskRadius.sm,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.shortcut_rounded,
                        size: 13,
                        color: isOwn ? c.bubbleOutgoingRead : c.glacierAccent,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: BriskEmojiText(
                          '${widget.strings.isRtl ? 'ارسال‌شده از' : 'Forwarded from'} '
                          '${msg.forwardedFromRoom != null && msg.forwardedFromRoom!.isNotEmpty ? '${msg.forwardedFromSender} · ${msg.forwardedFromRoom}' : msg.forwardedFromSender!}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.caption(
                            isPersian: widget.strings.isRtl,
                            color: isOwn ? c.bubbleOutgoingMeta : c.textSecondary,
                            weight: FontWeight.w500,
                          ),
                        ),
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
                  child: BriskEmojiText(
                    msg.senderName,
                    style: BriskType.labelStrong(
                      isPersian: BidiDetector.detect(msg.senderName) == TextDirection.rtl,
                      color: senderLabelColor,
                    ),
                  ),
                ),
              ),
            if (widget.repliedMessage != null) buildReplyQuoteBox(widget.repliedMessage!),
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
                      child: buildSolidMetaPill(),
                    ),
                ],
              )
            else if (msg.mediaKind == 'audio')
              _VoiceAttachmentRow(
                label: msg.mediaFilename ?? widget.strings.voiceMessage,
                accent: isOwn ? c.bubbleOutgoingRead : c.brandPrimary,
                muted: metaColor,
              )
            else if (msg.mediaKind == 'video' && suppressCaption)
              Stack(
                children: [
                  Container(
                    constraints: const BoxConstraints(minWidth: 200, minHeight: 112),
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 30),
                    decoration: BoxDecoration(
                      color: isOwn ? c.bubbleOutgoingQuoteBg : c.surface2,
                      borderRadius: BriskRadius.md,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.videocam_rounded,
                          size: 24,
                          color: isOwn ? c.bubbleOutgoingText : c.brandText,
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
                    child: buildSolidMetaPill(),
                  ),
                ],
              )
            else if (msg.mediaKind != null)
              Container(
                margin: const EdgeInsets.only(bottom: 4),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: isOwn ? c.bubbleOutgoingQuoteBg : c.surface2,
                  borderRadius: BriskRadius.sm,
                  border: Border.all(
                    color: isOwn ? c.bubbleOutgoingQuoteBorder : c.borderSubtle,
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
                      color: isOwn ? c.bubbleOutgoingRead : c.brandText,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        msg.mediaFilename ?? msg.body,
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
            if (suppressCaption) ...[
              if (!isMediaOnlyOverlay) ...[
                const SizedBox(height: 3),
                Align(
                  alignment:
                      isPersianMsg ? Alignment.centerLeft : Alignment.centerRight,
                  widthFactor: 1.0,
                  child: metaRow,
                ),
              ],
            ] else if (isSinglePlainBlock)
              Align(
                alignment:
                    isPersianMsg ? Alignment.centerRight : Alignment.centerLeft,
                widthFactor: stretchQuote ? null : 1.0,
                child: Wrap(
                  textDirection: dir,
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
                      accentColor:
                          isOwn ? c.bubbleOutgoingRead : c.glacierAccent,
                      isOwn: isOwn,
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
                ),
              )
            else ...[
              for (final block in blocks)
                if (block.type == MessageBlockType.codeBlock)
                  _CodeBlockView(
                    block: block,
                    isOwn: isOwn,
                    strings: widget.strings,
                  )
                else
                  _TextBlockView(
                    content: block.content,
                    direction: dir,
                    textColor: bodyTextColor,
                    fontSize: widget.fontSize,
                    accentColor: isOwn ? c.bubbleOutgoingRead : c.glacierAccent,
                    isOwn: isOwn,
                    isRtl: widget.strings.isRtl,
                    animate: widget.animationsEnabled,
                    onMentionTap: widget.onMentionTap,
                    mentionResolver: widget.mentionResolver,
                  ),
              for (final url in urls)
                _PrivacyLinkChip(
                  url: url,
                  isOwn: isOwn,
                  strings: widget.strings,
                ),
              const SizedBox(height: 3),
              Align(
                alignment:
                    isPersianMsg ? Alignment.centerLeft : Alignment.centerRight,
                widthFactor: (hasCodeBlock || stretchQuote) ? null : 1.0,
                child: metaRow,
              ),
            ],
          ],
      );
      bubbleWidget = Container(
        padding: EdgeInsets.symmetric(
          horizontal: isVisualMedia
              ? (isMediaOnlyOverlay && !hasHeaderAboveMedia ? 4 : 6)
              : 12,
          vertical: isVisualMedia
              ? (isMediaOnlyOverlay && !hasHeaderAboveMedia ? 4 : 6)
              : 8,
        ),
        decoration: BoxDecoration(
          color: isOwn ? c.bubbleOutgoing : c.bubbleIncoming,
          borderRadius: radius,
          border: isFailed
              ? Border.all(color: c.statusDanger, width: 1.5)
              : (isOwn ? null : Border.all(color: c.borderSubtle, width: 1.0)),
        ),
        child: stretchQuote ? IntrinsicWidth(child: innerColumn) : innerColumn,
      );
    }

    final viewportWidth = MediaQuery.sizeOf(context).width;
    final failedHitSize = BriskBreakpoints.minTargetForWidth(viewportWidth);

    final failedRetryButton = (isOwn && msg.deliveryStatus == DeliveryStatus.failed)
        ? Tooltip(
            message: widget.strings.retry,
            child: Semantics(
              button: true,
              label: widget.strings.isRtl ? 'ارسال ناموفق، تلاش مجدد' : 'Failed, tap to retry',
              excludeSemantics: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onRetry,
                child: SizedBox(
                  width: failedHitSize,
                  height: failedHitSize,
                  child: Center(
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.statusDanger,
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '!',
                          style: BriskType.labelStrong(
                            color: c.brandOnPrimary,
                            weight: FontWeight.w700,
                          ).copyWith(fontSize: 12.5, height: 1.0),
                        ),
                      ),
                  ),
                ),
              ),
            ),
          )
        : null;

    return RepaintBoundary(
      child: BubbleEntrance(
        enabled: widget.animationsEnabled && widget.animateEntrance,
        isOwn: isOwn,
        child: BriskJumpHighlight(
          highlighted: widget.highlighted,
          enabled: widget.animationsEnabled,
          pulseKey: widget.highlightPulseKey,
          borderRadius: BriskRadius.md,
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
          child: Container(
            width: double.infinity,
            color: widget.isSelected ? c.surfaceSelected : Colors.transparent,
            padding: EdgeInsets.only(
              top: widget.groupedWithPrev ? BriskSpacing.sp3 : BriskSpacing.sp8,
              bottom: widget.groupedWithNext ? BriskSpacing.sp3 : BriskSpacing.sp4,
              left: BriskSpacing.sp16,
              right: BriskSpacing.sp16,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (widget.selectionMode)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: BriskSpacing.sp12),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: widget.isSelected ? c.brandPrimary : c.surface2,
                        border: Border.all(
                          color: widget.isSelected ? c.brandPrimary : c.borderStrong,
                          width: 1.5,
                        ),
                      ),
                      child: widget.isSelected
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
                    ignoring: widget.selectionMode,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final bubbleMaxW = hasCodeBlock
                            ? (constraints.maxWidth * 0.74).clamp(240.0, 620.0)
                            : (constraints.maxWidth * 0.66).clamp(180.0, 540.0);
                        // STRICT PHYSICAL ALIGNMENT (`DESIGN.md` Section 4):
                        // Directionality.ltr pins outgoing to physical RIGHT and
                        // incoming to physical LEFT in BOTH EN and FA.
                        return Directionality(
                          textDirection: TextDirection.ltr,
                          child: Align(
                            alignment:
                                isOwn ? Alignment.centerRight : Alignment.centerLeft,
                            child: Row(
                              textDirection: TextDirection.ltr,
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: isOwn
                                  ? MainAxisAlignment.end
                                  : MainAxisAlignment.start,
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
                                          initials: BriskAvatarHelper.initialsFor(
                                            msg.senderName,
                                          ),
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
                                  const SizedBox(width: BriskSpacing.sp8),
                                ],
                                ?failedRetryButton,
                                Flexible(
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(maxWidth: bubbleMaxW),
                                    child: Column(
                                      crossAxisAlignment: isOwn
                                          ? CrossAxisAlignment.end
                                          : CrossAxisAlignment.start,
                                      children: [
                                        bubbleWidget,
                                        if (widget.savedTags.isNotEmpty)
                                          Padding(
                                            padding: const EdgeInsets.only(top: BriskSpacing.sp4),
                                            child: Wrap(
                                              spacing: BriskSpacing.sp4,
                                              runSpacing: BriskSpacing.sp4,
                                              alignment: isOwn
                                                  ? WrapAlignment.end
                                                  : WrapAlignment.start,
                                              children: [
                                                for (final tag in widget.savedTags)
                                                  InkWell(
                                                    key: ValueKey('bubble-tag-${msg.id}-$tag'),
                                                    borderRadius: BriskRadius.full,
                                                    onTap: widget.onTagTap != null
                                                        ? () => widget.onTagTap!(tag)
                                                        : widget.onEditTags,
                                                    child: Container(
                                                      padding: const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 3,
                                                      ),
                                                      decoration: BoxDecoration(
                                                        color: c.brandSubtle,
                                                        borderRadius: BriskRadius.full,
                                                        border: Border.all(
                                                          color: c.borderSelected,
                                                        ),
                                                      ),
                                                      child: Text(
                                                        '#$tag',
                                                        style: BriskType.caption(
                                                          isPersian:
                                                              BidiDetector.containsRtl(tag),
                                                          color: c.brandPrimary,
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
                                            padding: const EdgeInsets.only(top: BriskSpacing.sp4),
                                            child: Wrap(
                                              spacing: BriskSpacing.sp4,
                                              runSpacing: BriskSpacing.sp4,
                                              alignment: isOwn
                                                  ? WrapAlignment.end
                                                  : WrapAlignment.start,
                                              children: [
                                                for (final r in msg.reactions)
                                                  ReactionPop(
                                                    enabled: widget.animationsEnabled,
                                                    trigger: r.count,
                                                    child: InkWell(
                                                      borderRadius: BriskRadius.full,
                                                      onTap: () => widget.onReact?.call(r.key),
                                                      child: Container(
                                                        height: 26,
                                                        padding: const EdgeInsets.symmetric(
                                                          horizontal: BriskSpacing.sp8,
                                                        ),
                                                        decoration: BoxDecoration(
                                                          color: r.reactedByMe
                                                              ? c.brandSubtle
                                                              : c.surface1,
                                                          borderRadius: BriskRadius.full,
                                                          border: Border.all(
                                                            color: r.reactedByMe
                                                                ? c.borderSelected
                                                                : c.borderSubtle,
                                                          ),
                                                        ),
                                                        child: Row(
                                                          mainAxisSize: MainAxisSize.min,
                                                          mainAxisAlignment:
                                                              MainAxisAlignment.center,
                                                          children: [
                                                            BriskEmojiGlyph(
                                                              emoji: r.key,
                                                              size: 15,
                                                            ),
                                                            const SizedBox(width: 4),
                                                            Text(
                                                              BriskDigits.localize('${r.count}', isPersian: widget.strings.isRtl),
                                                              textDirection:
                                                                  widget.strings.direction,
                                                              style: BriskType.micro(
                                                                isPersian:
                                                                    widget.strings.isRtl,
                                                                color: r.reactedByMe
                                                                    ? c.brandText
                                                                    : c.textSecondary,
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
    );
  }
}

class _ContextMenuRow extends StatefulWidget {
  const _ContextMenuRow({
    required this.icon,
    required this.label,
    required this.textColor,
    required this.mutedColor,
    required this.onTap,
    this.isPersian = false,
    this.shortcut,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final Color textColor;
  final Color mutedColor;
  final VoidCallback onTap;
  final bool isPersian;
  final String? shortcut;
  final Widget? trailing;

  @override
  State<_ContextMenuRow> createState() => _ContextMenuRowState();
}

class _ContextMenuRowState extends State<_ContextMenuRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: _hover ? c.surfaceHover : Colors.transparent,
            borderRadius: BriskRadius.sm,
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 16, color: widget.textColor),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.label,
                  style: BriskType.bodyCompact(
                    isPersian: widget.isPersian,
                    color: widget.textColor,
                    weight: FontWeight.w500,
                  ),
                ),
              ),
              if (widget.shortcut != null)
                Text(
                  widget.shortcut!,
                  style: BriskType.mono(
                    fontSize: 11,
                    color: widget.mutedColor,
                  ),
                ),
              ?widget.trailing,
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
    final c = context.briskColors;
    final uri = Uri.tryParse(url);
    final host = uri?.host ?? url;
    final fg = isOwn ? c.bubbleOutgoingRead : c.brandText;
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: InkWell(
        borderRadius: BriskRadius.sm,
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
            color: isOwn ? c.bubbleOutgoingQuoteBg : c.incomingQuoteBg,
            borderRadius: BriskRadius.sm,
            border: Border.all(
              color: isOwn ? c.bubbleOutgoingQuoteBorder : c.borderSubtle,
              width: 1.0,
            ),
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
            constraints: const BoxConstraints(maxWidth: 160, maxHeight: 160),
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
            constraints: const BoxConstraints(maxWidth: 160, maxHeight: 160),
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
    this.isOwn = false,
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
  final bool isOwn;
  final bool isRtl;
  final bool animate;
  final void Function(String mention)? onMentionTap;
  final ({String displayName, String handle, Uint8List? avatarBytes})? Function(String mention)?
      mentionResolver;

  static final RegExp _mentionRegex = RegExp(
    r'(?<![A-Za-z0-9._%+\-/])@([A-Za-z0-9._\-]+(?::[A-Za-z0-9.\-]+(?::\d+)?)?)',
  );
  static final RegExp _bidiIsolateRegex = RegExp(
    r'(https?://[^\s<>()]+|(?<![A-Za-z0-9._%+\-/])@[A-Za-z0-9._\-]+(?::[A-Za-z0-9.\-]+(?::\d+)?)?)',
  );

  static String _isolateLtrTokensInRtl(String text, TextDirection dir) {
    if (dir != TextDirection.rtl) return text;
    if (!text.contains('http') && !text.contains('@')) return text;
    return text.replaceAllMapped(
      _bidiIsolateRegex,
      (m) => '\u2066${m.group(0)}\u2069',
    );
  }

  List<InlineSpan> _buildTextWithMentions(String text, TextStyle? baseStyle, Color linkColor) {
    final matches = _mentionRegex.allMatches(text).toList();
    if (matches.isEmpty) {
      return BriskEmojiSpanBuilder.buildSpans(
        _isolateLtrTokensInRtl(text, direction),
        style: baseStyle,
        enlargeInline: true,
      );
    }
    final result = <InlineSpan>[];
    var cursor = 0;
    for (final m in matches) {
      if (m.start > cursor) {
        result.addAll(
          BriskEmojiSpanBuilder.buildSpans(
            _isolateLtrTokensInRtl(text.substring(cursor, m.start), direction),
            style: baseStyle,
            enlargeInline: true,
          ),
        );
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
              '\u2066$raw\u2069',
              textDirection: TextDirection.ltr,
              style: baseStyle?.copyWith(
                color: linkColor,
                fontWeight: FontWeight.w600,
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
      result.addAll(
        BriskEmojiSpanBuilder.buildSpans(
          _isolateLtrTokensInRtl(text.substring(cursor), direction),
          style: baseStyle,
          enlargeInline: true,
        ),
      );
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final isPersian = direction == TextDirection.rtl;
    final spans = content.contains('`')
        ? MarkdownBlocks.splitInlineCode(content)
        : <({bool isCode, String text})>[(isCode: false, text: content)];
    final baseStyle = BriskType.body(
      isPersian: isPersian,
      color: textColor,
    ).copyWith(fontSize: fontSize);
    final linkColor = accentColor ?? c.brandText;
    final inlineCodeBg = isOwn ? c.bubbleOutgoingQuoteBg : c.surface2;
    final hasMentions = spans.any(
      (s) => !s.isCode && s.text.contains('@') && _mentionRegex.hasMatch(s.text),
    );
    final strut = BriskEmoji.containsPotentialEmoji(content)
        ? BriskEmoji.inlineStrutStyle(baseStyle)
        : null;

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
                        text: ' \u2066${s.text}\u2069 ',
                        style: BriskType.mono(
                          fontSize: (fontSize - 1.2).clamp(10.5, 16.0),
                          color: textColor,
                        ).copyWith(backgroundColor: inlineCodeBg),
                      )
                    else
                      ..._buildTextWithMentions(s.text, baseStyle, linkColor),
                ],
              ),
              textDirection: direction,
              strutStyle: strut,
            )
          : SelectableText.rich(
              TextSpan(
                style: baseStyle,
                children: [
                  for (final s in spans)
                    if (s.isCode)
                      TextSpan(
                        text: ' \u2066${s.text}\u2069 ',
                        style: BriskType.mono(
                          fontSize: (fontSize - 1.2).clamp(10.5, 16.0),
                          color: textColor,
                        ).copyWith(backgroundColor: inlineCodeBg),
                      )
                    else
                      ...BriskEmojiSpanBuilder.buildSpans(
                        _isolateLtrTokensInRtl(s.text, direction),
                        style: baseStyle,
                        enlargeInline: true,
                      ),
                ],
              ),
              textDirection: direction,
              strutStyle: strut,
            ),
    );
  }
}

class _CodeBlockView extends StatelessWidget {
  const _CodeBlockView({
    required this.block,
    required this.isOwn,
    required this.strings,
  });

  final MessageBlock block;
  final bool isOwn;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final codeBg = isOwn ? c.bubbleOutgoingQuoteBg : c.incomingQuoteBg;
    final codeBorder = isOwn ? c.bubbleOutgoingQuoteBorder : c.borderSubtle;
    final headerFg = isOwn ? c.bubbleOutgoingMeta : c.textMuted;
    final copyFg = isOwn ? c.bubbleOutgoingRead : c.brandText;
    final codeFg = isOwn ? c.bubbleOutgoingText : c.textPrimary;

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          color: codeBg,
          borderRadius: BriskRadius.sm,
          border: Border.all(color: codeBorder, width: 1.0),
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
                    style: BriskType.mono(fontSize: 11, color: headerFg),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: copyFg,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: const Icon(LucideIcons.copy, size: 13),
                    label: Text(
                      strings.copy,
                      style: BriskType.caption(
                        isPersian: strings.isRtl,
                        color: copyFg,
                      ),
                    ),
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
            Divider(height: 1, thickness: 1, color: codeBorder),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(10),
              child: SelectableText(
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

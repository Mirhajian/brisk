import 'dart:async' show unawaited;
import 'dart:convert' show jsonDecode;
import 'dart:io' show File;
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart' show TileProvider;
import 'package:intl/intl.dart' hide TextDirection;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/blurhash_helper.dart';
import '../core/emoji/brisk_emoji.dart';
import '../core/link_launcher.dart';
import '../core/localization.dart';
import '../core/markdown_blocks.dart';
import '../core/text_direction.dart';
import '../platform/media_save_service.dart';
import '../services/file_opener_service.dart';
import '../services/models.dart';
import '../services/poll_models.dart';
import '../services/voice_message_service.dart';
import 'design/design_system.dart';
import 'widgets/brisk_icons.dart';
import 'widgets/brisk_reaction_details.dart';
import 'widgets/inline_video_player.dart';
import 'widgets/location_contact_widgets.dart';
import 'widgets/media_album_bubble.dart';
import 'widgets/media_lightbox.dart';
import 'widgets/mention_hover_card.dart';
import 'widgets/motion.dart';
import 'widgets/poll_widgets.dart';
import 'widgets/rich_text_message.dart';
import 'widgets/voice_message_widgets.dart';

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
    this.isDirect = true,
    this.canPinMessages = true,
    this.repliedMessage,
    this.onTapReplyQuote,
    this.onQuoteSelection,
    this.uploadProgress,
    this.onCancelUpload,
    this.onOpenMedia,
    this.onCallBack,
    this.onTapSystemTarget,
    this.selectionMode = false,
    this.isSelected = false,
    this.onSelectStart,
    this.onToggleSelect,
    this.onReply,
    this.onEdit,
    this.onDelete,
    this.onReport,
    this.onReact,
    this.onInspectReaction,
    this.roomMembers = const [],
    this.selfUserId,
    this.onTogglePin,
    this.onForward,
    this.onSave,
    this.onEditTags,
    this.savedTags = const [],
    this.onTagTap,
    this.onAvatarTap,
    this.onMentionTap,
    this.onOpenDirectChat,
    this.mapTileProvider,
    this.onRetry,
    this.mentionResolver,
    this.mediaLoader,
    this.voiceMessageService,
    this.fileOpener,
    this.videoControllerFactory,
    this.accountId,
    this.isEncryptedRoom = false,
    this.onVotePoll,
    this.onEndPoll,
    this.canEndPoll = false,
    this.highlightQuery,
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
  final bool isDirect;
  final bool canPinMessages;
  final ChatMessage? repliedMessage;
  final VoidCallback? onTapReplyQuote;
  final void Function(ChatMessage message, String selectedText)?
      onQuoteSelection;
  final double? uploadProgress;
  final VoidCallback? onCancelUpload;
  final void Function(ChatMessage msg)? onOpenMedia;
  final VoidCallback? onCallBack;
  final VoidCallback? onTapSystemTarget;
  final bool selectionMode;
  final bool isSelected;
  final VoidCallback? onSelectStart;
  final VoidCallback? onToggleSelect;
  final VoidCallback? onReply;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onReport;
  final ValueChanged<String>? onReact;
  final void Function(ReactionCount reaction)? onInspectReaction;
  final List<RoomMember> roomMembers;
  final String? selfUserId;
  final VoidCallback? onTogglePin;
  final VoidCallback? onForward;
  final VoidCallback? onSave;
  final VoidCallback? onEditTags;
  final List<String> savedTags;
  final ValueChanged<String>? onTagTap;
  final void Function(String userId)? onAvatarTap;
  final void Function(String mention)? onMentionTap;
  final ValueChanged<String>? onOpenDirectChat;
  final TileProvider? mapTileProvider;
  final VoidCallback? onRetry;
  final ({String displayName, String handle, Uint8List? avatarBytes})? Function(String mention)?
      mentionResolver;
  final Future<Uint8List?> Function(String mediaSourceJson)? mediaLoader;
  final VoiceMessageService? voiceMessageService;
  final BriskFileOpener? fileOpener;
  final BriskVideoControllerFactory? videoControllerFactory;
  final String? accountId;
  final bool isEncryptedRoom;
  final ValueChanged<List<String>>? onVotePoll;
  final VoidCallback? onEndPoll;
  final bool canEndPoll;
  final String? highlightQuery;

  /// Parses [ChatMessage.pollJson] (either Rust-synthesized poll snapshot JSON
  /// or raw Matrix MSC3381 `m.poll.start` content) into an immutable [PollState].
  static PollState? parsePollState(
    ChatMessage msg, {
    String? selfUserId,
  }) {
    final raw = msg.pollJson?.trim();
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);

      // Format A: Rust-synthesized poll JSON (`serialize_poll_json`).
      if (map['options'] is List) {
        final questionRaw = (map['question'] as String?)?.trim() ?? '';
        final question =
            questionRaw.isNotEmpty ? questionRaw : msg.body.trim();
        if (question.isEmpty) return null;

        final kind = PollKind.fromWire(map['kind'] as String?);
        final rawMax = map['max_selections'];
        final maxSelections = rawMax is num && rawMax.toInt() >= 1
            ? rawMax.toInt()
            : 1;
        final endTimestampMs = (map['end_timestamp_ms'] as num?)?.toInt();
        final isClosed = map['ended'] == true || endTimestampMs != null;
        final resultsVisible = kind == PollKind.disclosed || isClosed;

        final rawOptions = map['options'] as List;
        final options = <PollOption>[];
        final countsById = <String, int>{};
        final uniqueVoters = <String>{};
        final derivedSelfVotes = <String>{};

        for (final item in rawOptions) {
          if (item is! Map) continue;
          final om = Map<String, dynamic>.from(item);
          final id = (om['id'] as String?)?.trim() ?? '';
          final text = (om['text'] as String?)?.trim() ?? '';
          if (id.isEmpty || text.isEmpty) continue;
          options.add(PollOption(id: id, text: text));
          final voters = (om['voters'] as List?)
                  ?.whereType<String>()
                  .map((v) => v.trim())
                  .where((v) => v.isNotEmpty)
                  .toList(growable: false) ??
              const <String>[];
          for (final voter in voters) {
            uniqueVoters.add(voter);
            if (selfUserId != null && voter == selfUserId) {
              derivedSelfVotes.add(id);
            }
          }
          final explicitCount = (om['votes'] as num?)?.toInt();
          countsById[id] =
              explicitCount != null && explicitCount >= 0 ? explicitCount : voters.length;
        }
        if (options.isEmpty) return null;

        final myVotes = <String>{
          ...?((map['my_votes'] as List?)
              ?.whereType<String>()
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)),
          ...derivedSelfVotes,
        };

        final sumVotes = countsById.values.fold<int>(0, (a, b) => a + b);
        final explicitTotalVotes = (map['total_votes'] as num?)?.toInt();
        final totalVotes =
            explicitTotalVotes != null && explicitTotalVotes >= sumVotes
                ? explicitTotalVotes
                : sumVotes;
        final totalVoters =
            uniqueVoters.isNotEmpty ? uniqueVoters.length : totalVotes;

        var maxVotes = 0;
        if (resultsVisible) {
          for (final count in countsById.values) {
            if (count > maxVotes) maxVotes = count;
          }
        }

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
                isWinner: isClosed &&
                    resultsVisible &&
                    maxVotes > 0 &&
                    count == maxVotes,
              );
            }(),
        ];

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

        return PollState(
          start: start,
          isClosed: isClosed,
          closedAtMs: endTimestampMs,
          resultsVisible: resultsVisible,
          totalVoters: totalVoters,
          totalVotes: totalVotes,
          selfSelectedOptionIds: myVotes,
          tallies: tallies,
        );
      }

      // Format B: Raw Matrix MSC3381 `m.poll.start` JSON content.
      final start = PollStartContent.fromMatrixJson(
        map,
        eventId: msg.id,
        senderId: msg.senderId,
        timestampMs: msg.timestampMs,
        roomId: msg.roomId,
      );
      if (start == null) return null;
      return aggregatePollState(
        start,
        const <PollVoteEvent>[],
        const <PollEndEvent>[],
        selfUserId: selfUserId,
      );
    } catch (_) {
      return null;
    }
  }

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
  static const _quickReactions = ['❤️', '👍', '🤯', '🤣', '😢', '🔥', '👎'];

  String? _cachedBody;
  String? _cachedMediaKind;
  String? _cachedMediaFilename;
  String? _cachedMediaSourceJson;
  String? _cachedBlurHashSource;
  Uint8List? _cachedBlurHashBytes;
  String? _cachedPollJson;
  String? _cachedPollSelfUserId;
  PollState? _cachedPollState;
  VoiceMessageService? _fallbackVoiceService;
  List<MessageBlock> _cachedBlocks = const [];
  bool _cachedHasCodeBlock = false;
  List<String> _cachedUrls = const [];
  bool _cachedIsSticker = false;
  bool _cachedSuppressCaption = false;
  bool _cachedIsAnimatedHint = false;
  bool _isHovered = false;

  VoiceMessageService get _effectiveVoiceService =>
      widget.voiceMessageService ??
      (_fallbackVoiceService ??= VoiceMessageService());

  String get _effectiveAccountId =>
      widget.accountId ?? widget.selfUserId ?? 'local';

  @override
  void dispose() {
    _fallbackVoiceService?.dispose();
    _fallbackVoiceService = null;
    super.dispose();
  }

  Future<Uint8List> _loadMessageMediaBytes(ChatMessage msg) async {
    final src = msg.mediaSourceJson;
    if (src == null || src.isEmpty) {
      throw StateError('Missing media source');
    }
    if (src.startsWith('file://')) {
      final uri = Uri.tryParse(src);
      final file = (uri != null && uri.scheme == 'file')
          ? File.fromUri(uri)
          : File(Uri.decodeFull(src.substring('file://'.length)));
      if (await file.exists()) {
        return file.readAsBytes();
      }
      throw StateError('Local media file does not exist');
    }
    final bytes = await widget.mediaLoader?.call(src);
    if (bytes == null || bytes.isEmpty) {
      throw StateError('Failed to download media bytes');
    }
    return bytes;
  }

  static List<double> _normalizedVoiceWaveform(List<int>? raw) {
    if (raw == null || raw.isEmpty) return const <double>[];
    return raw
        .map((v) => (v / 1024.0).clamp(0.08, 1.0))
        .toList(growable: false);
  }

  static String _inferMimeFromFilename(
    String? filename, {
    required String fallback,
  }) {
    final lower = (filename ?? '').toLowerCase();
    if (lower.endsWith('.ogg') || lower.endsWith('.opus')) return 'audio/ogg';
    if (lower.endsWith('.mp3')) return 'audio/mpeg';
    if (lower.endsWith('.wav')) return 'audio/wav';
    if (lower.endsWith('.m4a')) return 'audio/mp4';
    if (lower.endsWith('.mp4')) return 'video/mp4';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.webm')) {
      return fallback.startsWith('audio/') ? 'audio/webm' : 'video/webm';
    }
    if (lower.endsWith('.mkv')) return 'video/x-matroska';
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.zip')) return 'application/zip';
    if (lower.endsWith('.txt')) return 'text/plain';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    return fallback;
  }

  static String _inferExtensionFromFilename(
    String? filename, {
    required String fallback,
  }) {
    final name = (filename ?? '').trim();
    final dot = name.lastIndexOf('.');
    if (dot > 0 && dot < name.length - 1) {
      final ext = name.substring(dot + 1).toLowerCase();
      if (RegExp(r'^[a-z0-9]{1,8}$').hasMatch(ext)) return ext;
    }
    return fallback;
  }

  void _inspectReaction(BuildContext context, ReactionCount reaction) {
    if (widget.onInspectReaction != null) {
      widget.onInspectReaction!(reaction);
      return;
    }
    unawaited(
      showReactionDetailsSheet(
        context,
        reactions: widget.message.reactions,
        initialEmoji: reaction.key,
        roomMembers: widget.roomMembers,
        selfUserId: widget.selfUserId,
        strings: widget.strings,
        onToggleReaction: widget.onReact,
        animationsEnabled: widget.animationsEnabled,
      ),
    );
  }

  static String _formatCallDuration(int durationMs, {required bool isPersian}) {
    final totalSeconds = (durationMs ~/ 1000).clamp(0, 86400 * 10);
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final sec = totalSeconds % 60;
    final raw = h > 0
        ? '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}'
        : '$m:${sec.toString().padLeft(2, '0')}';
    return BriskDigits.localize(raw, isPersian: isPersian);
  }

  static String _formatReceiptTimestamp(DateTime dt, {required bool isPersian}) {
    final local = dt.toLocal();
    final now = DateTime.now();
    final isToday = now.year == local.year &&
        now.month == local.month &&
        now.day == local.day;
    final clock = BriskDateFormatter.formatMessageTime(
      local,
      isPersian: isPersian,
    );
    if (isToday) return clock;
    final date = BriskDateFormatter.formatDateSeparator(
      local,
      isPersian: isPersian,
      now: now,
    );
    return '$date · $clock';
  }

  static String _formatSeenLabel(
    MessageReadReceipt receipt, {
    required bool isPersian,
  }) {
    final base = isPersian ? 'دیده‌شده' : 'Seen';
    final ts = receipt.timestamp;
    if (ts == null) return base;
    return '$base · ${_formatReceiptTimestamp(ts, isPersian: isPersian)}';
  }

  static String _pinPermissionDeniedText({required bool isPersian}) =>
      isPersian
          ? 'اجازه سنجاق کردن پیام را ندارید'
          : "You don't have permission to pin messages";

  void _showSeenByDialog(
    BuildContext context,
    Offset anchor,
    List<MessageReadReceipt> receipts,
  ) {
    final s = widget.strings;
    final c = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final countText = BriskDigits.localize('${receipts.length}', isPersian: s.isRtl);
    final title = s.isRtl
        ? 'دیده‌شده توسط $countText نفر'
        : 'Seen by $countText';

    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss read receipts',
      barrierColor: c.scrim,
      transitionDuration:
          reducedMotion ? Duration.zero : const Duration(milliseconds: 140),
      transitionBuilder: (_, anim, _, child) => FadeTransition(
        opacity: anim.drive(CurveTween(curve: Curves.easeOutCubic)),
        child: child,
      ),
      pageBuilder: (ctx, anim, _) {
        final shadow = BriskElevation.floating(brightness);
        final safePadding =
            BriskAnchoredOverlayLayoutDelegate.computeSafePadding(ctx);
        final scaleAnim = anim.drive(
          Tween<double>(begin: 0.96, end: 1.0)
              .chain(CurveTween(curve: Curves.easeOutCubic)),
        );

        return Material(
          color: Colors.transparent,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(ctx).pop(),
                  child: const SizedBox.expand(),
                ),
              ),
              CustomSingleChildLayout(
                delegate: BriskAnchoredOverlayLayoutDelegate(
                  anchor: anchor,
                  safePadding: safePadding,
                ),
                child: Directionality(
                  textDirection: s.direction,
                  child: LayoutBuilder(
                    builder: (_, constraints) {
                      final cardWidth = math.min(300.0, constraints.maxWidth);
                      final maxListHeight =
                          math.max(80.0, math.min(280.0, constraints.maxHeight - 60.0));
                      final card = SizedBox(
                        key: const ValueKey('desktop-seen-by-dialog'),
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
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
                                    child: Row(
                                      children: [
                                        BriskDeliveryTick(
                                          status: DeliveryStatus.read,
                                          size: 14,
                                          color: c.glacierAccent,
                                          readColor: c.glacierAccent,
                                          errorColor: c.statusDanger,
                                          animate: false,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: BriskType.labelStrong(
                                              isPersian: s.isRtl,
                                              color: c.textPrimary,
                                              tabular: true,
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(
                                            minWidth: 28,
                                            minHeight: 28,
                                          ),
                                          icon: Icon(
                                            Icons.close_rounded,
                                            size: 16,
                                            color: c.textMuted,
                                          ),
                                          onPressed: () => Navigator.of(ctx).pop(),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Divider(
                                    height: 1,
                                    thickness: 1,
                                    color: c.borderSubtle,
                                  ),
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxHeight: maxListHeight,
                                    ),
                                    child: ListView.builder(
                                      shrinkWrap: true,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: BriskSpacing.sp4,
                                      ),
                                      itemCount: receipts.length,
                                      itemBuilder: (_, idx) {
                                        final r = receipts[idx];
                                        final avatarColor =
                                            BriskAvatarHelper.toneFor(r.userId, c);
                                        final ts = r.timestamp;
                                        final timeLabel = ts != null
                                            ? _formatReceiptTimestamp(
                                                ts,
                                                isPersian: s.isRtl,
                                              )
                                            : (s.isRtl ? 'دیده‌شده' : 'Seen');
                                        return Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 7,
                                          ),
                                          child: Row(
                                            children: [
                                              BriskAvatar(
                                                initials:
                                                    BriskAvatarHelper.initialsFor(
                                                  r.displayName,
                                                ),
                                                color: avatarColor,
                                                size: 28,
                                                fontSize: 10.5,
                                                imageKey: r.avatarUrl,
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: BriskEmojiText(
                                                  r.displayName,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: BriskType.bodyCompact(
                                                    isPersian: BidiDetector.detect(
                                                          r.displayName,
                                                        ) ==
                                                        TextDirection.rtl,
                                                    color: c.textPrimary,
                                                    weight: FontWeight.w500,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                timeLabel,
                                                style: BriskType.caption(
                                                  isPersian: s.isRtl,
                                                  color: c.textMuted,
                                                  tabular: ts != null,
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
    );
  }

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
      _cachedUrls = _extractUrlsFromTextBlocks(blocks);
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
    if (msg.mediaBlurhash != _cachedBlurHashSource) {
      _cachedBlurHashSource = msg.mediaBlurhash;
      _cachedBlurHashBytes = (msg.mediaBlurhash != null &&
              msg.mediaBlurhash!.trim().isNotEmpty)
          ? BriskBlurHashHelper.decodeToPngBytes(
              msg.mediaBlurhash,
              width: 32,
              height: 32,
            )
          : null;
    }
    if (msg.pollJson != _cachedPollJson ||
        widget.selfUserId != _cachedPollSelfUserId) {
      _cachedPollJson = msg.pollJson;
      _cachedPollSelfUserId = widget.selfUserId;
      _cachedPollState = MessageBubble.parsePollState(
        msg,
        selfUserId: widget.selfUserId,
      );
    }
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
    if (msg.isPinSystemEvent || msg.isLifecycleNotice) return;
    final c = context.briskColors;
    final brightness = Theme.of(context).brightness;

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

    final isLocalUnsent = msg.isPendingLocal;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss menu',
      barrierColor: c.scrim,
      transitionDuration:
          reducedMotion ? Duration.zero : const Duration(milliseconds: 140),
      transitionBuilder: (_, anim, _, child) => FadeTransition(
        opacity: anim.drive(CurveTween(curve: Curves.easeOutCubic)),
        child: child,
      ),
      pageBuilder: (ctx, anim, _) {
        final shadow = BriskElevation.floating(brightness);
        final safePadding =
            BriskAnchoredOverlayLayoutDelegate.computeSafePadding(ctx);
        final scaleAnim = anim.drive(
          Tween<double>(begin: 0.96, end: 1.0)
              .chain(CurveTween(curve: Curves.easeOutCubic)),
        );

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
                  textDirection: s.direction,
                  child: LayoutBuilder(
                    builder: (layoutCtx, constraints) {
                      final availW = constraints.maxWidth;
                      final cardWidth = math.min(280.0, availW);

                      final menuContent = Column(
                        key: const ValueKey('desktop-message-context-menu'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Solid L3 floating reaction strip (zero blur, neutral shadow only)
                          if (!isLocalUnsent) ...[
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: c.elevated,
                                borderRadius: BriskRadius.full,
                                boxShadow: shadow,
                              ),
                              child: ClipRRect(
                                borderRadius: BriskRadius.full,
                                child: Material(
                                  type: MaterialType.transparency,
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: BriskSpacing.sp8,
                                      vertical: 5,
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
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 3,
                                              ),
                                              child: BriskEmojiGlyph(
                                                emoji: e,
                                                size: 22,
                                              ),
                                            ),
                                          ),
                                        if (widget.onReact != null)
                                          Tooltip(
                                            message: s.moreReactions,
                                            child: InkWell(
                                              key: const ValueKey(
                                                'reaction-more-btn',
                                              ),
                                              borderRadius: BriskRadius.full,
                                              onTap: () {
                                                final hostContext = context;
                                                final onReactCb = widget.onReact;
                                                final isRtl = s.isRtl;
                                                final animate =
                                                    widget.animationsEnabled;
                                                Navigator.of(ctx).pop();
                                                if (onReactCb != null &&
                                                    hostContext.mounted) {
                                                  unawaited(
                                                    showFullEmojiReactionPicker(
                                                      hostContext,
                                                      isRtl: isRtl,
                                                      animationsEnabled: animate,
                                                      onSelectEmoji: onReactCb,
                                                    ),
                                                  );
                                                }
                                              },
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 3,
                                                ),
                                                child: Container(
                                                  width: 24,
                                                  height: 24,
                                                  decoration: BoxDecoration(
                                                    color: c.surface1,
                                                    shape: BoxShape.circle,
                                                    border: Border.all(
                                                      color: c.borderSubtle,
                                                    ),
                                                  ),
                                                  child: Icon(
                                                    LucideIcons.plus,
                                                    size: 14,
                                                    color: c.textSecondary,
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
                            const SizedBox(height: BriskSpacing.sp8),
                          ],
                          // Solid L3 context menu card (zero blur, neutral shadow only)
                          Flexible(
                            child: SizedBox(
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
                                      padding: const EdgeInsets.symmetric(
                                        vertical: BriskSpacing.sp4,
                                      ),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (!isLocalUnsent &&
                                              widget.onReply != null)
                                            _ContextMenuRow(
                                              icon: Icons.reply_rounded,
                                              label: s.reply,
                                              shortcut: '⌘R',
                                              textColor: c.textPrimary,
                                              mutedColor: c.textMuted,
                                              isPersian: s.isRtl,
                                              onTap: () =>
                                                  Navigator.of(ctx).pop('reply'),
                                            ),
                                          if (msg.isCall &&
                                              widget.onCallBack != null)
                                            _ContextMenuRow(
                                              icon: msg.callVideo == true
                                                  ? Icons.videocam_rounded
                                                  : Icons.call_rounded,
                                              label: s.isRtl
                                                  ? 'تماس مجدد'
                                                  : 'Call back',
                                              textColor: c.textPrimary,
                                              mutedColor: c.textMuted,
                                              isPersian: s.isRtl,
                                              onTap: () => Navigator.of(ctx)
                                                  .pop('call_back'),
                                            ),
                                          if (!msg.isCall ||
                                              msg.body.trim().isNotEmpty)
                                            _ContextMenuRow(
                                              icon: Icons.copy_rounded,
                                              label: s.isRtl
                                                  ? 'کپی متن'
                                                  : 'Copy text',
                                              shortcut: '⌘C',
                                              textColor: c.textPrimary,
                                              mutedColor: c.textMuted,
                                              isPersian: s.isRtl,
                                              onTap: () =>
                                                  Navigator.of(ctx).pop('copy'),
                                            ),
                                          if (!isLocalUnsent &&
                                              !msg.isCall &&
                                              msg.isOwn &&
                                              widget.onEdit != null)
                                            _ContextMenuRow(
                                              icon: Icons.edit_outlined,
                                              label: s.edit,
                                              shortcut: '⌘E',
                                              textColor: c.textPrimary,
                                              mutedColor: c.textMuted,
                                              isPersian: s.isRtl,
                                              onTap: () =>
                                                  Navigator.of(ctx).pop('edit'),
                                            ),
                                          if (!isLocalUnsent &&
                                              widget.onTogglePin != null)
                                            widget.canPinMessages
                                                ? _ContextMenuRow(
                                                    icon: widget.isPinned
                                                        ? Icons.push_pin_rounded
                                                        : Icons.push_pin_outlined,
                                                    label: widget.isPinned
                                                        ? s.unpin
                                                        : s.pin,
                                                    textColor: c.textPrimary,
                                                    mutedColor: c.textMuted,
                                                    isPersian: s.isRtl,
                                                    onTap: () =>
                                                        Navigator.of(ctx).pop('pin'),
                                                  )
                                                : Tooltip(
                                                    message:
                                                        _pinPermissionDeniedText(
                                                      isPersian: s.isRtl,
                                                    ),
                                                    child: _ContextMenuRow(
                                                      icon: Icons.push_pin_outlined,
                                                      label: widget.isPinned
                                                          ? s.unpin
                                                          : s.pin,
                                                      subtitle:
                                                          _pinPermissionDeniedText(
                                                        isPersian: s.isRtl,
                                                      ),
                                                      trailing: Icon(
                                                        LucideIcons.lock,
                                                        size: 13.5,
                                                        color: c.textMuted,
                                                      ),
                                                      textColor: c.textMuted,
                                                      mutedColor: c.textMuted,
                                                      isPersian: s.isRtl,
                                                      enabled: false,
                                                      onTap: () {},
                                                    ),
                                                  ),
                                          if (!isLocalUnsent &&
                                              widget.onEditTags != null)
                                            _ContextMenuRow(
                                              icon: LucideIcons.hash,
                                              label: s.isRtl
                                                  ? 'برچسب‌ها'
                                                  : 'Tags',
                                              textColor: c.textPrimary,
                                              mutedColor: c.textMuted,
                                              isPersian: s.isRtl,
                                              onTap: () =>
                                                  Navigator.of(ctx).pop('tags'),
                                            ),
                                          if (widget.onSave != null)
                                            _ContextMenuRow(
                                              icon: Icons.bookmark_add_outlined,
                                              label: s.isRtl
                                                  ? 'ذخیره پیام'
                                                  : 'Save message',
                                              textColor: c.textPrimary,
                                              mutedColor: c.textMuted,
                                              isPersian: s.isRtl,
                                              onTap: () =>
                                                  Navigator.of(ctx).pop('save'),
                                            ),
                                          if (msg.mediaSourceJson != null &&
                                              msg.mediaSourceJson!.isNotEmpty &&
                                              (msg.mediaSourceJson!
                                                      .startsWith('file://') ||
                                                  widget.mediaLoader !=
                                                      null)) ...[
                                            _ContextMenuRow(
                                              icon: Icons.download_rounded,
                                              label: s.isRtl
                                                  ? 'ذخیره در Downloads'
                                                  : 'Save to Downloads',
                                              textColor: c.textPrimary,
                                              mutedColor: c.textMuted,
                                              isPersian: s.isRtl,
                                              onTap: () => Navigator.of(ctx)
                                                  .pop('download'),
                                            ),
                                            _ContextMenuRow(
                                              icon: Icons.save_alt_rounded,
                                              label: s.isRtl
                                                  ? 'ذخیره در مسیر دلخواه…'
                                                  : 'Save as…',
                                              textColor: c.textPrimary,
                                              mutedColor: c.textMuted,
                                              isPersian: s.isRtl,
                                              onTap: () => Navigator.of(ctx)
                                                  .pop('save_as'),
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
                                              onTap: () => Navigator.of(ctx)
                                                  .pop('forward'),
                                            ),
                                          if (widget.onSelectStart != null)
                                            _ContextMenuRow(
                                              icon: Icons
                                                  .check_circle_outline_rounded,
                                              label:
                                                  s.isRtl ? 'انتخاب' : 'Select',
                                              textColor: c.textPrimary,
                                              mutedColor: c.textMuted,
                                              isPersian: s.isRtl,
                                              onTap: () => Navigator.of(ctx)
                                                  .pop('select'),
                                            ),
                                          Divider(
                                            height: 10,
                                            thickness: 1,
                                            color: c.borderSubtle,
                                          ),
                                          Padding(
                                            key: const ValueKey(
                                              'context-menu-sent-row',
                                            ),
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
                                                    s.isRtl
                                                        ? 'ارسال‌شده · $timeStr'
                                                        : 'Sent · $timeStr',
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: BriskType.caption(
                                                      isPersian: s.isRtl,
                                                      color: c.textMuted,
                                                      tabular: true,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (msg.isOwn &&
                                              !msg.isPinSystemEvent &&
                                              msg.readReceipts.isNotEmpty) ...[
                                            Divider(
                                              height: 8,
                                              thickness: 1,
                                              color: c.borderSubtle,
                                            ),
                                            if (widget.isDirect)
                                              Padding(
                                                key: const ValueKey(
                                                  'context-menu-seen-row',
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 14,
                                                  vertical: 6,
                                                ),
                                                child: Row(
                                                  children: [
                                                    BriskDeliveryTick(
                                                      status:
                                                          DeliveryStatus.read,
                                                      size: 13,
                                                      color: c.glacierAccent,
                                                      readColor:
                                                          c.glacierAccent,
                                                      errorColor:
                                                          c.statusDanger,
                                                      animate: false,
                                                    ),
                                                    const SizedBox(width: 10),
                                                    Expanded(
                                                      child: Text(
                                                        _formatSeenLabel(
                                                          msg.readReceipts.first,
                                                          isPersian: s.isRtl,
                                                        ),
                                                        maxLines: 2,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: BriskType.caption(
                                                          isPersian: s.isRtl,
                                                          color: c.textSecondary,
                                                          tabular: msg
                                                                  .readReceipts
                                                                  .first
                                                                  .timestampMs !=
                                                              null,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              )
                                            else
                                              _SeenByContextRow(
                                                key: const ValueKey(
                                                  'context-menu-seen-by-row',
                                                ),
                                                receipts: msg.readReceipts,
                                                isPersian: s.isRtl,
                                                onTap: () => Navigator.of(ctx)
                                                    .pop('seen_by'),
                                              ),
                                          ],
                                          if (widget.onReport != null ||
                                              widget.onDelete != null)
                                            Divider(
                                              height: 10,
                                              thickness: 1,
                                              color: c.borderSubtle,
                                            ),
                                          if (widget.onReport != null)
                                            _ContextMenuRow(
                                              icon: LucideIcons.flag,
                                              label: s.isRtl
                                                  ? 'گزارش پیام'
                                                  : 'Report message',
                                              textColor: c.statusDangerText,
                                              mutedColor: c.statusDangerText,
                                              isPersian: s.isRtl,
                                              onTap: () => Navigator.of(ctx)
                                                  .pop('report'),
                                            ),
                                          if (widget.onDelete != null)
                                            _ContextMenuRow(
                                              icon:
                                                  Icons.delete_outline_rounded,
                                              label: s.delete,
                                              textColor: c.statusDangerText,
                                              mutedColor: c.statusDangerText,
                                              isPersian: s.isRtl,
                                              onTap: () => Navigator.of(ctx)
                                                  .pop('delete'),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      );

                      if (reducedMotion) return menuContent;
                      return ScaleTransition(
                        scale: scaleAnim,
                        alignment: Alignment.center,
                        child: menuContent,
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
      if (choice == 'reply') widget.onReply?.call();
      if (choice == 'call_back') widget.onCallBack?.call();
      if (choice == 'seen_by' && context.mounted) {
        _showSeenByDialog(context, position, msg.readReceipts);
      }
      if (choice == 'save') widget.onSave?.call();
      if (choice == 'tags') widget.onEditTags?.call();
      if (choice == 'forward') widget.onForward?.call();
      if (choice == 'select') widget.onSelectStart?.call();
      if (choice == 'pin') widget.onTogglePin?.call();
      if (choice == 'edit') widget.onEdit?.call();
      if (choice == 'report') widget.onReport?.call();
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

  Widget _buildPinSystemNotice(BuildContext context, ChatMessage msg) {
    final c = context.briskColors;
    final s = widget.strings;
    final actor = msg.senderName.trim().isNotEmpty
        ? msg.senderName.trim()
        : (s.isRtl ? 'کاربری' : 'Someone');
    final String text;
    switch (msg.systemEventKind) {
      case 'pinned_added':
        text = s.isRtl
            ? '$actor پیامی را سنجاق کرد'
            : '$actor pinned a message';
      case 'pinned_removed':
        text = s.isRtl
            ? '$actor سنجاق پیامی را برداشت'
            : '$actor unpinned a message';
      default:
        text = s.isRtl
            ? '$actor پیام‌های سنجاق‌شده را تغییر داد'
            : '$actor updated pinned messages';
    }
    final canJump = msg.systemTargetEventId != null &&
        msg.systemTargetEventId!.isNotEmpty &&
        widget.onTapSystemTarget != null;

    final pill = Container(
      key: ValueKey('pin-system-notice-${msg.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BriskRadius.full,
        border: Border.all(color: c.borderSubtle, width: 1.0),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          BriskPinGlyph(size: 11.5, color: c.glacierAccent),
          const SizedBox(width: 6),
          Flexible(
            child: BriskEmojiText(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: BriskType.caption(
                isPersian: s.isRtl,
                color: c.textSecondary,
                weight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: canJump
              ? InkWell(
                  borderRadius: BriskRadius.full,
                  onTap: widget.onTapSystemTarget,
                  child: pill,
                )
              : pill,
        ),
      ),
    );
  }

  Widget _buildLifecycleNotice(BuildContext context, ChatMessage msg) {
    final c = context.briskColors;
    final s = widget.strings;
    final actor = msg.senderName.trim().isNotEmpty
        ? msg.senderName.trim()
        : (s.isRtl ? 'کاربری' : 'Someone');
    final bodyTrimmed = msg.body.trim();
    final subject = bodyTrimmed.isNotEmpty ? bodyTrimmed : actor;

    final IconData icon;
    final Color iconColor;
    final String text;
    switch (msg.systemEventKind) {
      case 'member_joined':
        icon = LucideIcons.userPlus;
        iconColor = c.glacierAccent;
        text = s.isRtl
            ? '$subject به گفتگو پیوست'
            : '$subject joined the room';
      case 'member_left':
        icon = LucideIcons.userMinus;
        iconColor = c.textMuted;
        text = s.isRtl
            ? '$subject گفتگو را ترک کرد'
            : '$subject left the room';
      case 'room_renamed':
        icon = LucideIcons.pencil;
        iconColor = c.glacierAccent;
        text = bodyTrimmed.isNotEmpty
            ? (s.isRtl
                ? '$actor نام گفتگو را به «$bodyTrimmed» تغییر داد'
                : '$actor renamed the room to "$bodyTrimmed"')
            : (s.isRtl
                ? '$actor نام گفتگو را تغییر داد'
                : '$actor renamed the room');
      case 'room_avatar_changed':
        icon = LucideIcons.image;
        iconColor = c.glacierAccent;
        text = s.isRtl
            ? '$actor تصویر گفتگو را تغییر داد'
            : '$actor changed the room photo';
      case 'room_encryption_enabled':
        icon = LucideIcons.lock;
        iconColor = c.statusOnline;
        text = s.isRtl
            ? 'رمزنگاری سرتاسری فعال شد'
            : 'End-to-end encryption enabled';
      default:
        icon = LucideIcons.info;
        iconColor = c.textMuted;
        text = bodyTrimmed.isNotEmpty ? bodyTrimmed : actor;
    }

    final displayText = BriskDigits.localize(text, isPersian: s.isRtl);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            key: ValueKey('lifecycle-notice-${msg.id}'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: c.surface2,
              borderRadius: BriskRadius.full,
              border: Border.all(color: c.borderSubtle, width: 1.0),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 12.5, color: iconColor),
                const SizedBox(width: 6),
                Flexible(
                  child: BriskEmojiText(
                    displayText,
                    textDirection: s.direction,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: BriskType.caption(
                      isPersian: s.isRtl || BidiDetector.containsRtl(displayText),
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
    );
  }

  static String? _cleanLocationLabel(String body, String geoUri) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.toLowerCase() == geoUri.trim().toLowerCase()) return null;
    return trimmed;
  }

  Widget _buildCallBubbleContent({
    required BuildContext context,
    required ChatMessage msg,
    required bool isOwn,
    required Color bodyTextColor,
    required Color metaColor,
    required Widget metaRow,
  }) {
    final c = context.briskColors;
    final s = widget.strings;
    final isVideo = msg.callVideo == true;
    final kind = msg.callKind ?? 'outgoing';
    final isMissed = kind == 'missed';
    final isDeclined = kind == 'declined';

    final IconData arrowIcon;
    final String title;
    switch (kind) {
      case 'incoming':
        arrowIcon = Icons.call_received_rounded;
        title = isVideo
            ? (s.isRtl ? 'تماس تصویری ورودی' : 'Incoming video call')
            : (s.isRtl ? 'تماس صوتی ورودی' : 'Incoming voice call');
      case 'missed':
        arrowIcon = Icons.call_missed_rounded;
        title = isVideo
            ? (s.isRtl ? 'تماس تصویری ازدست‌رفته' : 'Missed video call')
            : (s.isRtl ? 'تماس صوتی ازدست‌رفته' : 'Missed voice call');
      case 'declined':
        arrowIcon = isOwn
            ? Icons.call_missed_outgoing_rounded
            : Icons.call_missed_rounded;
        title = isVideo
            ? (s.isRtl ? 'تماس تصویری ردشده' : 'Declined video call')
            : (s.isRtl ? 'تماس صوتی ردشده' : 'Declined voice call');
      case 'cancelled':
        arrowIcon = Icons.call_made_rounded;
        title = isVideo
            ? (s.isRtl ? 'تماس تصویری لغوشده' : 'Cancelled video call')
            : (s.isRtl ? 'تماس صوتی لغوشده' : 'Cancelled voice call');
      default:
        arrowIcon = Icons.call_made_rounded;
        title = isVideo
            ? (s.isRtl ? 'تماس تصویری خروجی' : 'Outgoing video call')
            : (s.isRtl ? 'تماس صوتی خروجی' : 'Outgoing voice call');
    }

    final Color iconFg;
    final Color iconBg;
    final Color titleColor;
    if (isMissed || isDeclined) {
      if (isOwn) {
        iconFg = const Color(0xFFFFD6D9);
        iconBg = c.statusDanger.withValues(alpha: 0.35);
        titleColor = const Color(0xFFFFE5E7);
      } else {
        iconFg = c.statusDangerText;
        iconBg = c.statusDangerSubtle;
        titleColor = c.statusDangerText;
      }
    } else if (isOwn) {
      iconFg = c.bubbleOutgoingRead;
      iconBg = c.bubbleOutgoingQuoteBg;
      titleColor = bodyTextColor;
    } else if (kind == 'incoming') {
      iconFg = c.statusOnline;
      iconBg = c.surface2;
      titleColor = bodyTextColor;
    } else {
      iconFg = c.brandText;
      iconBg = c.surfaceSelected;
      titleColor = bodyTextColor;
    }

    final durationText = (msg.callDurationMs != null && msg.callDurationMs! > 0)
        ? _formatCallDuration(msg.callDurationMs!, isPersian: s.isRtl)
        : null;

    return Directionality(
      textDirection: s.direction,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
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
                child: Icon(arrowIcon, size: 17, color: iconFg),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isVideo
                              ? Icons.videocam_rounded
                              : Icons.call_rounded,
                          size: 13.5,
                          color: isMissed ? iconFg : metaColor,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BriskType.labelStrong(
                              isPersian: s.isRtl,
                              color: titleColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (durationText != null) ...[
                      const SizedBox(height: 1),
                      Text(
                        durationText,
                        style: BriskType.caption(
                          isPersian: s.isRtl,
                          color: metaColor,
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
              if (widget.onCallBack != null) ...[
                InkWell(
                  key: ValueKey('call-msg-callback-${msg.id}'),
                  borderRadius: BriskRadius.full,
                  onTap: widget.onCallBack,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: isOwn ? c.bubbleOutgoingQuoteBg : c.surfaceSelected,
                      borderRadius: BriskRadius.full,
                      border: Border.all(
                        color: isOwn
                            ? c.bubbleOutgoingQuoteBorder
                            : c.borderSelected,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isVideo
                              ? Icons.videocam_rounded
                              : Icons.call_rounded,
                          size: 13,
                          color: isOwn ? c.bubbleOutgoingText : c.brandText,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          s.isRtl ? 'تماس مجدد' : 'Call back',
                          style: BriskType.caption(
                            isPersian: s.isRtl,
                            color: isOwn ? c.bubbleOutgoingText : c.brandText,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              metaRow,
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final msg = widget.message;
    if (msg.isPinSystemEvent) {
      return _buildPinSystemNotice(context, msg);
    }
    if (msg.isLifecycleNotice) {
      return _buildLifecycleNotice(context, msg);
    }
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
          if (msg.isSilent) ...[
            Tooltip(
              message: widget.strings.isRtl ? 'ارسال بی‌صدا' : 'Sent silently',
              child: Icon(
                LucideIcons.bellOff,
                key: ValueKey('silent-indicator-${msg.id}'),
                size: 11,
                color: metaColor,
              ),
            ),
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

    final pollState = _cachedPollState;
    final hasPoll = pollState != null;
    final locationData = !hasPoll && msg.isLocation
        ? GeoLocationData.tryParseGeoUri(
            msg.locationGeoUri!,
            label: _cleanLocationLabel(msg.body, msg.locationGeoUri!),
          )
        : null;
    final hasLocation = locationData != null;
    final contactCard = !hasPoll && !hasLocation && msg.isContactCard
        ? ContactCardData.fromJsonString(msg.contactCardJson!)
        : null;
    final hasContactCard = contactCard != null;
    final isStructuredCard = hasPoll || hasLocation || hasContactCard;
    final isVoiceMsg =
        msg.isVoiceMessage || msg.mediaKind == 'audio' || msg.mediaKind == 'voice';
    final hasFormattedBody =
        !isStructuredCard &&
        msg.formattedBody != null &&
        msg.formattedBody!.trim().isNotEmpty;
    final isSticker = !isStructuredCard &&
        _cachedIsSticker &&
        ((msg.mediaSourceJson?.startsWith('file://') ?? false) ||
            widget.mediaLoader != null);
    final jumboEmojis = (!isSticker &&
            !isStructuredCard &&
            !hasFormattedBody &&
            !isVoiceMsg &&
            msg.mediaKind == null &&
            msg.body.isNotEmpty)
        ? BriskEmoji.parseEmojiOnly(msg.body)
        : null;
    final suppressVoiceCaption = isVoiceMsg &&
        (msg.body.trim().isEmpty ||
            (msg.mediaFilename != null &&
                msg.body.trim().toLowerCase() ==
                    msg.mediaFilename!.trim().toLowerCase()) ||
            RegExp(
              r'\.(m4a|ogg|opus|mp3|wav|webm)$',
              caseSensitive: false,
            ).hasMatch(msg.body.trim()));
    final suppressFileCaption = msg.mediaKind == 'file' &&
        (msg.body.trim().isEmpty ||
            (msg.mediaFilename != null &&
                msg.body.trim().toLowerCase() ==
                    msg.mediaFilename!.trim().toLowerCase()));
    final suppressCaption =
        _cachedSuppressCaption || suppressVoiceCaption || suppressFileCaption;
    final isAnimatedHint = _cachedIsAnimatedHint;
    final hasImageSource = msg.mediaSourceJson != null &&
        msg.mediaSourceJson!.isNotEmpty &&
        (msg.mediaSourceJson!.startsWith('file://') || widget.mediaLoader != null);
    final hasRenderableImage = msg.mediaKind == 'image' &&
        (hasImageSource ||
            (msg.mediaBlurhash != null && msg.mediaBlurhash!.trim().isNotEmpty));
    final isUploading =
        msg.id.startsWith('local-') || (msg.isPendingLocal && widget.uploadProgress != null);
    final isMediaOnlyOverlay = suppressCaption && hasRenderableImage;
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
                if (msg.isSilent) ...[
                  Icon(
                    LucideIcons.bellOff,
                    key: ValueKey('silent-indicator-${msg.id}'),
                    size: 11,
                    color: pillTextColor,
                  ),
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

      final quoteCard = Container(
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
      );

      final onTapQuote = widget.onTapReplyQuote;
      return Directionality(
        textDirection: widget.strings.direction,
        child: onTapQuote != null
            ? Semantics(
                button: true,
                label: widget.strings.isRtl
                    ? 'رفتن به پیام پاسخ‌داده‌شده'
                    : 'Jump to replied message',
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    key: ValueKey('reply-quote-${widget.message.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: onTapQuote,
                    child: quoteCard,
                  ),
                ),
              )
            : quoteCard,
      );
    }

    final Widget bubbleWidget;

    if (msg.isCall) {
      bubbleWidget = Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: isOwn ? c.bubbleOutgoing : c.bubbleIncoming,
          borderRadius: radius,
          border: isFailed
              ? Border.all(color: c.statusDanger, width: 1.5)
              : (isOwn ? null : Border.all(color: c.borderSubtle, width: 1.0)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.showSender && !isOwn)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: GestureDetector(
                  onTap: widget.onAvatarTap != null
                      ? () => widget.onAvatarTap!(msg.senderId)
                      : null,
                  child: BriskEmojiText(
                    msg.senderName,
                    style: BriskType.labelStrong(
                      isPersian:
                          BidiDetector.detect(msg.senderName) == TextDirection.rtl,
                      color: senderLabelColor,
                    ),
                  ),
                ),
              ),
            if (widget.repliedMessage != null)
              buildReplyQuoteBox(widget.repliedMessage!),
            _buildCallBubbleContent(
              context: context,
              msg: msg,
              isOwn: isOwn,
              bodyTextColor: bodyTextColor,
              metaColor: metaColor,
              metaRow: metaRow,
            ),
          ],
        ),
      );
    } else if (isSticker) {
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
            if (hasPoll) ...[
              BriskPollBubble(
                key: ValueKey('poll-bubble-${msg.id}'),
                state: pollState,
                isOutgoing: isOwn,
                isPersian: widget.strings.isRtl,
                canEndPoll: widget.canEndPoll,
                onVote: widget.onVotePoll,
                onEndPoll: widget.onEndPoll,
              ),
              const SizedBox(height: 4),
              Align(
                alignment:
                    isPersianMsg ? Alignment.centerLeft : Alignment.centerRight,
                widthFactor: 1.0,
                child: metaRow,
              ),
            ] else if (hasLocation) ...[
              BriskLocationBubble(
                key: ValueKey('location-bubble-${msg.id}'),
                location: locationData,
                isOutgoing: isOwn,
                isPersian: widget.strings.isRtl,
                tileProvider: widget.mapTileProvider,
              ),
              const SizedBox(height: 4),
              Align(
                alignment:
                    isPersianMsg ? Alignment.centerLeft : Alignment.centerRight,
                widthFactor: 1.0,
                child: metaRow,
              ),
            ] else if (hasContactCard) ...[
              BriskContactCardBubble(
                key: ValueKey('contact-bubble-${msg.id}'),
                contact: contactCard,
                isOutgoing: isOwn,
                isPersian: widget.strings.isRtl,
                onMessage: widget.onOpenDirectChat,
              ),
              const SizedBox(height: 4),
              Align(
                alignment:
                    isPersianMsg ? Alignment.centerLeft : Alignment.centerRight,
                widthFactor: 1.0,
                child: metaRow,
              ),
            ] else ...[
            if (hasRenderableImage)
              Stack(
                children: [
                  _ImageAttachment(
                    mediaSourceJson: msg.mediaSourceJson,
                    mediaLoader: widget.mediaLoader,
                    title: msg.senderName,
                    subtitle: formattedTime,
                    mediaWidth: msg.mediaWidth,
                    mediaHeight: msg.mediaHeight,
                    blurHashPreviewBytes: _cachedBlurHashBytes,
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
            else if (isVoiceMsg)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: BriskVoiceMessageBubble(
                  key: ValueKey('voice-bubble-${msg.id}'),
                  messageId: msg.id,
                  service: _effectiveVoiceService,
                  onLoadBytes: () => _loadMessageMediaBytes(msg),
                  accountId: _effectiveAccountId,
                  roomId: msg.roomId,
                  duration: Duration(milliseconds: msg.mediaDurationMs ?? 0),
                  waveform: _normalizedVoiceWaveform(msg.voiceWaveform),
                  isOwn: isOwn,
                  isRtl: widget.strings.isRtl,
                  mimeType: _inferMimeFromFilename(
                    msg.mediaFilename,
                    fallback: 'audio/mp4',
                  ),
                  extension: _inferExtensionFromFilename(
                    msg.mediaFilename,
                    fallback: 'm4a',
                  ),
                  scrubOnDispose: true,
                ),
              )
            else if (msg.mediaKind == 'video')
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Stack(
                  children: [
                    BriskInlineVideoPlayer(
                      key: ValueKey('inline-video-${msg.id}'),
                      onLoadBytes: () => _loadMessageMediaBytes(msg),
                      accountId: _effectiveAccountId,
                      roomId: msg.roomId,
                      filename: msg.mediaFilename ?? 'video.mp4',
                      mimeType: _inferMimeFromFilename(
                        msg.mediaFilename,
                        fallback: 'video/mp4',
                      ),
                      duration: Duration(milliseconds: msg.mediaDurationMs ?? 0),
                      aspectRatio: (msg.mediaWidth != null &&
                              msg.mediaHeight != null &&
                              msg.mediaWidth! > 0 &&
                              msg.mediaHeight! > 0)
                          ? (msg.mediaWidth! / msg.mediaHeight!).clamp(0.5, 2.4)
                          : (16 / 9),
                      blurHashPreviewBytes: _cachedBlurHashBytes,
                      isRtl: widget.strings.isRtl,
                      controllerFactory: widget.videoControllerFactory,
                      fileOpener: widget.fileOpener,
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
                  ],
                ),
              )
            else if (msg.mediaKind != null)
              _FileAttachmentCard(
                key: ValueKey('file-card-${msg.id}'),
                message: msg,
                isOwn: isOwn,
                isRtl: widget.strings.isRtl,
                accountId: _effectiveAccountId,
                isEncryptedRoom: widget.isEncryptedRoom,
                fileOpener: widget.fileOpener,
                loadBytes: () => _loadMessageMediaBytes(msg),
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
            ] else if (hasFormattedBody) ...[
              BriskRichTextMessage(
                key: ValueKey('rich-text-${msg.id}'),
                formattedBody: msg.formattedBody,
                fallbackBody: msg.body,
                isOutgoing: isOwn,
                isPersian: widget.strings.isRtl,
                fontSize: widget.fontSize,
                textColor: bodyTextColor,
                linkColor: isOwn ? c.bubbleOutgoingRead : c.brandText,
                spoilerKeyPrefix: 'brisk-spoiler-${msg.id}',
              ),
              const SizedBox(height: 3),
              Align(
                alignment:
                    isPersianMsg ? Alignment.centerLeft : Alignment.centerRight,
                widthFactor: 1.0,
                child: metaRow,
              ),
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
                      highlightQuery: widget.highlightQuery,
                      onMentionTap: widget.onMentionTap,
                      mentionResolver: widget.mentionResolver,
                      onQuoteText: widget.onQuoteSelection != null
                          ? (selected) =>
                              widget.onQuoteSelection!(msg, selected)
                          : null,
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
                    onQuoteText: widget.onQuoteSelection != null
                        ? (selected) => widget.onQuoteSelection!(msg, selected)
                        : null,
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
                    highlightQuery: widget.highlightQuery,
                    onMentionTap: widget.onMentionTap,
                    mentionResolver: widget.mentionResolver,
                    onQuoteText: widget.onQuoteSelection != null
                        ? (selected) => widget.onQuoteSelection!(msg, selected)
                        : null,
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

    final showQuickPin = _isHovered &&
        !widget.selectionMode &&
        !msg.isPendingLocal &&
        !msg.isPinSystemEvent &&
        !msg.isLifecycleNotice &&
        widget.canPinMessages &&
        widget.onTogglePin != null;

    final quickPinButton = showQuickPin
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Tooltip(
              message: widget.isPinned
                  ? widget.strings.unpin
                  : widget.strings.pin,
              child: InkWell(
                key: ValueKey('quick-pin-btn-${msg.id}'),
                borderRadius: BriskRadius.full,
                onTap: widget.onTogglePin,
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: c.surface1,
                    shape: BoxShape.circle,
                    border: Border.all(color: c.borderSubtle),
                  ),
                  child: Icon(
                    widget.isPinned
                        ? Icons.push_pin_rounded
                        : Icons.push_pin_outlined,
                    size: 14,
                    color: widget.isPinned ? c.glacierAccent : c.textSecondary,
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
          child: MouseRegion(
            onEnter: (_) {
              if (!_isHovered) setState(() => _isHovered = true);
            },
            onExit: (_) {
              if (_isHovered) setState(() => _isHovered = false);
            },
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
                                if (isOwn && quickPinButton != null)
                                  quickPinButton,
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
                                                    child: Tooltip(
                                                      message: formatReactionTooltip(
                                                        reaction: r,
                                                        roomMembers:
                                                            widget.roomMembers,
                                                        strings: widget.strings,
                                                        selfUserId:
                                                            widget.selfUserId,
                                                      ),
                                                      waitDuration: const Duration(
                                                        milliseconds: 350,
                                                      ),
                                                      child: InkWell(
                                                        borderRadius:
                                                            BriskRadius.full,
                                                        onTap: () => widget
                                                            .onReact
                                                            ?.call(r.key),
                                                        onLongPress: () =>
                                                            _inspectReaction(
                                                          context,
                                                          r,
                                                        ),
                                                        onSecondaryTap: () =>
                                                            _inspectReaction(
                                                          context,
                                                          r,
                                                        ),
                                                        child: Container(
                                                          height: 26,
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                            horizontal:
                                                                BriskSpacing
                                                                    .sp8,
                                                          ),
                                                          decoration:
                                                              BoxDecoration(
                                                            color: r.reactedByMe
                                                                ? c.brandSubtle
                                                                : c.surface1,
                                                            borderRadius:
                                                                BriskRadius
                                                                    .full,
                                                            border: Border.all(
                                                              color: r
                                                                      .reactedByMe
                                                                  ? c
                                                                      .borderSelected
                                                                  : c
                                                                      .borderSubtle,
                                                            ),
                                                          ),
                                                          child: Row(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            mainAxisAlignment:
                                                                MainAxisAlignment
                                                                    .center,
                                                            children: [
                                                              BriskEmojiGlyph(
                                                                emoji: r.key,
                                                                size: 15,
                                                              ),
                                                              const SizedBox(
                                                                width: 4,
                                                              ),
                                                              Text(
                                                                BriskDigits
                                                                    .localize(
                                                                  '${r.count}',
                                                                  isPersian:
                                                                      widget
                                                                          .strings
                                                                          .isRtl,
                                                                ),
                                                                textDirection:
                                                                    widget
                                                                        .strings
                                                                        .direction,
                                                                style: BriskType
                                                                    .micro(
                                                                  isPersian:
                                                                      widget
                                                                          .strings
                                                                          .isRtl,
                                                                  color: r
                                                                          .reactedByMe
                                                                      ? c
                                                                          .brandText
                                                                      : c
                                                                          .textSecondary,
                                                                  weight:
                                                                      FontWeight
                                                                          .w600,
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
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (!isOwn && quickPinButton != null)
                                  quickPinButton,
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
    );
  }
}

class _SeenByContextRow extends StatefulWidget {
  const _SeenByContextRow({
    super.key,
    required this.receipts,
    required this.isPersian,
    required this.onTap,
  });

  final List<MessageReadReceipt> receipts;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  State<_SeenByContextRow> createState() => _SeenByContextRowState();
}

class _SeenByContextRowState extends State<_SeenByContextRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final count = widget.receipts.length;
    final preview = widget.receipts.take(3).toList(growable: false);
    final stackWidth = 18.0 + (preview.length - 1) * 11.0;
    final label = widget.isPersian
        ? 'دیده‌شده توسط ${BriskDigits.localize('$count', isPersian: true)} نفر'
        : 'Seen by $count';

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 34),
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: _hover ? c.surfaceHover : Colors.transparent,
            borderRadius: BriskRadius.sm,
          ),
          child: Row(
            children: [
              SizedBox(
                width: stackWidth,
                height: 20,
                child: Stack(
                  children: [
                    for (var i = 0; i < preview.length; i++)
                      Positioned(
                        left: i * 11.0,
                        top: 1,
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: c.elevated, width: 1.5),
                          ),
                          child: ClipOval(
                            child: BriskAvatar(
                              initials: BriskAvatarHelper.initialsFor(
                                preview[i].displayName,
                              ),
                              color: BriskAvatarHelper.toneFor(
                                preview[i].userId,
                                c,
                              ),
                              size: 15,
                              fontSize: 7.5,
                              imageKey: preview[i].avatarUrl,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.caption(
                    isPersian: widget.isPersian,
                    color: c.textPrimary,
                    weight: FontWeight.w500,
                    tabular: true,
                  ),
                ),
              ),
              Icon(
                widget.isPersian
                    ? LucideIcons.chevronLeft
                    : LucideIcons.chevronRight,
                size: 14,
                color: c.textMuted,
              ),
            ],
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
    this.subtitle,
    this.trailing,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final Color textColor;
  final Color mutedColor;
  final VoidCallback onTap;
  final bool isPersian;
  final String? shortcut;
  final String? subtitle;
  final Widget? trailing;
  final bool enabled;

  @override
  State<_ContextMenuRow> createState() => _ContextMenuRowState();
}

class _ContextMenuRowState extends State<_ContextMenuRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) {
        if (widget.enabled) setState(() => _hover = true);
      },
      onExit: (_) {
        if (_hover) setState(() => _hover = false);
      },
      child: GestureDetector(
        onTap: widget.enabled ? widget.onTap : null,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: (widget.enabled && _hover) ? c.surfaceHover : Colors.transparent,
            borderRadius: BriskRadius.sm,
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 16, color: widget.textColor),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.bodyCompact(
                        isPersian: widget.isPersian,
                        color: widget.textColor,
                        weight: FontWeight.w500,
                      ),
                    ),
                    if (widget.subtitle != null)
                      Text(
                        widget.subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.micro(
                          isPersian: widget.isPersian,
                          color: widget.mutedColor,
                          tabular: false,
                        ),
                      ),
                  ],
                ),
              ),
              if (widget.shortcut != null) ...[
                const SizedBox(width: 8),
                Text(
                  widget.shortcut!,
                  style: BriskType.mono(
                    fontSize: 11,
                    color: widget.mutedColor,
                  ),
                ),
              ],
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
    final uri = BriskLinkLauncher.parseSafeUri(url);
    final host = uri?.host.isNotEmpty == true ? uri!.host : url;
    final fg = isOwn ? c.bubbleOutgoingRead : c.brandText;
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: InkWell(
        borderRadius: BriskRadius.sm,
        mouseCursor: SystemMouseCursors.click,
        onTap: () => unawaited(BriskLinkLauncher.openExternal(url)),
        onLongPress: () {
          Clipboard.setData(ClipboardData(text: uri?.toString() ?? url));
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

class _FileAttachmentCard extends StatefulWidget {
  const _FileAttachmentCard({
    super.key,
    required this.message,
    required this.isOwn,
    required this.isRtl,
    required this.accountId,
    required this.isEncryptedRoom,
    required this.loadBytes,
    this.fileOpener,
  });

  final ChatMessage message;
  final bool isOwn;
  final bool isRtl;
  final String accountId;
  final bool isEncryptedRoom;
  final Future<Uint8List> Function() loadBytes;
  final BriskFileOpener? fileOpener;

  @override
  State<_FileAttachmentCard> createState() => _FileAttachmentCardState();
}

class _FileAttachmentCardState extends State<_FileAttachmentCard> {
  bool _opening = false;
  bool _saving = false;

  String get _displayFilename {
    final fn = widget.message.mediaFilename?.trim();
    if (fn != null && fn.isNotEmpty) return fn;
    final body = widget.message.body.trim();
    if (body.isNotEmpty) return body;
    return widget.isRtl ? 'فایل پیوست' : 'Attachment';
  }

  Future<void> _openDocument() async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final bytes = await widget.loadBytes();
      if (!mounted) return;
      final opener = widget.fileOpener ?? BriskFileOpener.instance;
      final rawName = widget.message.mediaFilename?.trim() ??
          widget.message.body.trim();
      final filename = rawName.isEmpty ? 'attachment.bin' : rawName;
      final mime = _MessageBubbleState._inferMimeFromFilename(
        filename,
        fallback: 'application/octet-stream',
      );
      final result = await opener.openBytes(
        bytes: bytes,
        filename: filename,
        accountId: widget.accountId,
        roomId: widget.message.roomId,
        mimeType: mime,
      );
      if (!mounted) return;
      if (!result.isSuccess) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result.localizedMessage(isRtl: widget.isRtl)),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.isRtl
                ? 'باز کردن فایل با خطا مواجه شد.'
                : 'Could not open file.',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _saveDocument() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final bytes = await widget.loadBytes();
      if (!mounted) return;
      await MediaSaveService.saveToDownloads(
        context,
        bytes: bytes,
        filename: widget.message.mediaFilename ?? widget.message.body,
        isRtl: widget.isRtl,
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.isRtl
                ? 'ذخیره فایل ناموفق بود.'
                : 'Could not save file.',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fg = widget.isOwn ? c.bubbleOutgoingText : c.textPrimary;
    final subFg = widget.isOwn ? c.bubbleOutgoingMeta : c.textMuted;
    final accent = widget.isOwn ? c.bubbleOutgoingRead : c.brandText;
    final bg = widget.isOwn ? c.bubbleOutgoingQuoteBg : c.surface2;
    final border =
        widget.isOwn ? c.bubbleOutgoingQuoteBorder : c.borderSubtle;
    final canLoad = widget.message.mediaSourceJson != null &&
        widget.message.mediaSourceJson!.isNotEmpty;

    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BriskRadius.sm,
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: InkWell(
              key: ValueKey('file-open-tap-${widget.message.id}'),
              borderRadius: BriskRadius.sm,
              onTap: canLoad ? _openDocument : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: Center(
                        child: _opening
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: accent,
                                ),
                              )
                            : Icon(
                                LucideIcons.fileText,
                                size: 18,
                                color: accent,
                              ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _displayFilename,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BriskType.bodyCompact(
                              color: fg,
                              weight: FontWeight.w500,
                            ),
                          ),
                          if (canLoad)
                            Text(
                              widget.isRtl
                                  ? 'برای باز کردن کلیک کنید'
                                  : 'Click to open',
                              style: BriskType.micro(
                                isPersian: widget.isRtl,
                                color: subFg,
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
          if (canLoad)
            Tooltip(
              message: widget.isRtl
                  ? 'ذخیره در Downloads'
                  : 'Save to Downloads',
              child: IconButton(
                key: ValueKey('file-save-btn-${widget.message.id}'),
                onPressed: _saving ? null : _saveDocument,
                visualDensity: VisualDensity.compact,
                icon: _saving
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: accent,
                        ),
                      )
                    : Icon(
                        Icons.download_rounded,
                        size: 17,
                        color: accent,
                      ),
              ),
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
    this.mediaWidth,
    this.mediaHeight,
    this.blurHashPreviewBytes,
    this.isSticker = false,
    this.isAnimatedHint = false,
    this.isUploading = false,
    this.uploadProgress,
    this.onCancelUpload,
    this.animate = true,
    this.onOpen,
    this.bottomPadding = 4,
  });

  final String? mediaSourceJson;
  final Future<Uint8List?> Function(String)? mediaLoader;
  final String? title;
  final String? subtitle;
  final int? mediaWidth;
  final int? mediaHeight;
  final Uint8List? blurHashPreviewBytes;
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

  Size _placeholderSize() {
    if (widget.isSticker) return const Size(160, 160);
    final w = widget.mediaWidth;
    final h = widget.mediaHeight;
    if (w != null && h != null && w > 0 && h > 0) {
      final ratio = (w / h).clamp(0.45, 2.4);
      const maxW = 340.0;
      const maxH = 290.0;
      double outW = maxW;
      double outH = outW / ratio;
      if (outH > maxH) {
        outH = maxH;
        outW = outH * ratio;
      }
      return Size(outW.clamp(120.0, maxW), outH.clamp(90.0, maxH));
    }
    return const Size(240, 140);
  }

  Widget _buildPlaceholder({required bool showSpinner}) {
    final size = _placeholderSize();
    final blurBytes = widget.blurHashPreviewBytes;
    final c = context.briskColors;
    final content = SizedBox(
      key: const ValueKey('image-aspect-placeholder'),
      width: size.width,
      height: size.height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (blurBytes != null && blurBytes.isNotEmpty)
            Image.memory(
              blurBytes,
              key: const ValueKey('image-blurhash-preview'),
              fit: BoxFit.cover,
              gaplessPlayback: true,
            )
          else
            ColoredBox(color: c.surface2),
          if (widget.isUploading)
            Center(
              child: BriskUploadProgressRing(
                progress: widget.uploadProgress,
                onCancel: widget.onCancelUpload,
                animate: widget.animate,
              ),
            )
          else if (showSpinner)
            const Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
        ],
      ),
    );
    if (widget.isSticker) return content;
    return Padding(
      padding: EdgeInsets.only(bottom: widget.bottomPadding),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(11),
        child: content,
      ),
    );
  }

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
      if (_localFile != null &&
          !(widget.mediaSourceJson?.startsWith('file://') ?? false)) {
        _previousLocalFile = _localFile;
      }
      _initSource();
    } else if (_localFile == null &&
        _future == null &&
        widget.mediaSourceJson != null &&
        widget.mediaSourceJson!.isNotEmpty &&
        widget.mediaLoader != null) {
      _future = widget.mediaLoader!(widget.mediaSourceJson!);
    }
  }

  void _initSource() {
    final src = widget.mediaSourceJson;
    if (src == null || src.isEmpty) {
      _localFile = null;
      _future = null;
      return;
    }
    final file = _resolveLocalFile(src);
    if (file != null) {
      _localFile = file;
      _previousLocalFile = null;
      _future = null;
      return;
    }
    _localFile = null;
    _future = widget.mediaLoader?.call(src);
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
      if (widget.blurHashPreviewBytes != null ||
          (widget.mediaWidth != null && widget.mediaHeight != null)) {
        return _buildPlaceholder(showSpinner: false);
      }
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
          return _buildPlaceholder(showSpinner: true);
        }
        final bytes = snap.data;
        if (bytes == null) {
          if (widget.blurHashPreviewBytes != null) {
            return _buildPlaceholder(showSpinner: false);
          }
          return const SizedBox.shrink();
        }
        return _buildMemoryImage(bytes);
      },
    );
  }
}

class _TextBlockView extends StatefulWidget {
  const _TextBlockView({
    required this.content,
    required this.direction,
    required this.textColor,
    required this.fontSize,
    this.accentColor,
    this.isOwn = false,
    this.isRtl = false,
    this.animate = true,
    this.highlightQuery,
    this.onMentionTap,
    this.mentionResolver,
    this.onQuoteText,
  });

  final String content;
  final TextDirection direction;
  final Color textColor;
  final double fontSize;
  final Color? accentColor;
  final bool isOwn;
  final bool isRtl;
  final bool animate;
  final String? highlightQuery;
  final void Function(String mention)? onMentionTap;
  final ({String displayName, String handle, Uint8List? avatarBytes})? Function(String mention)?
      mentionResolver;
  final ValueChanged<String>? onQuoteText;

  @override
  State<_TextBlockView> createState() => _TextBlockViewState();
}

class _TextBlockViewState extends State<_TextBlockView> {
  static final RegExp _mentionRegex = RegExp(
    r'(?<![A-Za-z0-9._%+\-/])@([A-Za-z0-9._\-]+(?::[A-Za-z0-9.\-]+(?::\d+)?)?)',
  );

  List<({bool isCode, String text})> _spans = const [];
  List<List<BriskLinkMatch>> _linksPerSpan = const [];
  List<List<TapGestureRecognizer>> _recognizersPerSpan = const [];
  bool _hasMentions = false;
  bool _hasLinks = false;
  String _areaSelectedText = '';

  Widget _buildEditableContextMenu(
    BuildContext context,
    EditableTextState editableTextState,
  ) {
    final buttonItems = List<ContextMenuButtonItem>.from(
      editableTextState.contextMenuButtonItems,
    );
    final value = editableTextState.textEditingValue;
    final sel = value.selection;
    final rawSelected = (sel.isValid && !sel.isCollapsed)
        ? sel.textInside(value.text).replaceAll('\uFFFC', '').trim()
        : '';
    if (rawSelected.isNotEmpty && widget.onQuoteText != null) {
      buttonItems.insert(
        0,
        ContextMenuButtonItem(
          label: widget.isRtl ? 'نقل‌قول' : 'Quote',
          onPressed: () {
            ContextMenuController.removeAny();
            editableTextState.hideToolbar();
            widget.onQuoteText!(rawSelected);
          },
        ),
      );
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editableTextState.contextMenuAnchors,
      buttonItems: buttonItems,
    );
  }

  Widget _buildSelectionAreaContextMenu(
    BuildContext context,
    SelectableRegionState selectableRegionState,
  ) {
    final buttonItems = List<ContextMenuButtonItem>.from(
      selectableRegionState.contextMenuButtonItems,
    );
    final selected = _areaSelectedText.replaceAll('\uFFFC', '').trim();
    if (selected.isNotEmpty && widget.onQuoteText != null) {
      buttonItems.insert(
        0,
        ContextMenuButtonItem(
          label: widget.isRtl ? 'نقل‌قول' : 'Quote',
          onPressed: () {
            ContextMenuController.removeAny();
            selectableRegionState.hideToolbar();
            widget.onQuoteText!(selected);
          },
        ),
      );
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: selectableRegionState.contextMenuAnchors,
      buttonItems: buttonItems,
    );
  }

  @override
  void initState() {
    super.initState();
    _syncParsedContent();
  }

  @override
  void didUpdateWidget(covariant _TextBlockView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content != widget.content) {
      _syncParsedContent();
    }
  }

  @override
  void dispose() {
    _disposeLinkRecognizers();
    super.dispose();
  }

  void _disposeLinkRecognizers() {
    for (final group in _recognizersPerSpan) {
      for (final r in group) {
        r.dispose();
      }
    }
    _recognizersPerSpan = const [];
  }

  void _syncParsedContent() {
    _disposeLinkRecognizers();
    final content = widget.content;
    final spans = content.contains('`')
        ? MarkdownBlocks.splitInlineCode(content)
        : <({bool isCode, String text})>[(isCode: false, text: content)];
    final linksPerSpan = <List<BriskLinkMatch>>[];
    final recognizersPerSpan = <List<TapGestureRecognizer>>[];
    var hasMentions = false;
    var hasLinks = false;

    for (final s in spans) {
      if (s.isCode) {
        linksPerSpan.add(const <BriskLinkMatch>[]);
        recognizersPerSpan.add(const <TapGestureRecognizer>[]);
        continue;
      }
      final links = BriskLinkLauncher.findLinkMatches(s.text);
      linksPerSpan.add(links);
      if (links.isNotEmpty) {
        hasLinks = true;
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

      if (!hasMentions && s.text.contains('@')) {
        hasMentions = _hasMentionOutsideLinks(s.text, links);
      }
    }

    _spans = spans;
    _linksPerSpan = linksPerSpan;
    _recognizersPerSpan = recognizersPerSpan;
    _hasMentions = hasMentions;
    _hasLinks = hasLinks;
  }

  static bool _hasMentionOutsideLinks(String text, List<BriskLinkMatch> links) {
    if (links.isEmpty) return _mentionRegex.hasMatch(text);
    var cursor = 0;
    for (final link in links) {
      if (link.start > cursor &&
          _mentionRegex.hasMatch(text.substring(cursor, link.start))) {
        return true;
      }
      cursor = link.end;
    }
    return cursor < text.length &&
        _mentionRegex.hasMatch(text.substring(cursor));
  }

  List<InlineSpan> _buildHighlightedTextSpans(
    String text,
    TextStyle baseStyle,
    Color highlightBg,
    Color highlightFg,
  ) {
    final q = widget.highlightQuery?.trim() ?? '';
    if (q.isEmpty || text.isEmpty) {
      return BriskEmojiSpanBuilder.buildSpans(
        text,
        style: baseStyle,
        enlargeInline: true,
      );
    }
    final pattern = RegExp(RegExp.escape(q), caseSensitive: false);
    final matches = pattern.allMatches(text).toList(growable: false);
    if (matches.isEmpty) {
      return BriskEmojiSpanBuilder.buildSpans(
        text,
        style: baseStyle,
        enlargeInline: true,
      );
    }
    final highlightStyle = baseStyle.copyWith(
      backgroundColor: highlightBg,
      color: highlightFg,
      fontWeight: FontWeight.w700,
    );
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final m in matches) {
      if (m.start > cursor) {
        spans.addAll(
          BriskEmojiSpanBuilder.buildSpans(
            text.substring(cursor, m.start),
            style: baseStyle,
            enlargeInline: true,
          ),
        );
      }
      spans.add(
        TextSpan(
          text: text.substring(m.start, m.end),
          style: highlightStyle,
        ),
      );
      cursor = m.end;
    }
    if (cursor < text.length) {
      spans.addAll(
        BriskEmojiSpanBuilder.buildSpans(
          text.substring(cursor),
          style: baseStyle,
          enlargeInline: true,
        ),
      );
    }
    return spans;
  }

  List<InlineSpan> _buildTextWithMentions(
    String text,
    TextStyle baseStyle,
    Color linkColor,
    Color highlightBg,
    Color highlightFg,
  ) {
    final matches = text.contains('@')
        ? _mentionRegex.allMatches(text).toList()
        : const <RegExpMatch>[];
    if (matches.isEmpty) {
      return _buildHighlightedTextSpans(
        text,
        baseStyle,
        highlightBg,
        highlightFg,
      );
    }
    final result = <InlineSpan>[];
    var cursor = 0;
    for (final m in matches) {
      if (m.start > cursor) {
        result.addAll(
          _buildHighlightedTextSpans(
            text.substring(cursor, m.start),
            baseStyle,
            highlightBg,
            highlightFg,
          ),
        );
      }
      final raw = m.group(0)!;
      final resolved = widget.mentionResolver?.call(raw);
      final displayName =
          resolved?.displayName ?? raw.split(':').first.replaceFirst('@', '');
      final handle =
          resolved?.handle ?? raw.split(':').first.replaceFirst('@', '');
      result.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: MentionHoverTarget(
            displayName: displayName,
            username: handle,
            avatarBytes: resolved?.avatarBytes,
            isRtl: widget.isRtl,
            animate: widget.animate,
            onTap: widget.onMentionTap != null
                ? () => widget.onMentionTap!(raw)
                : null,
            child: Text(
              '\u2066$raw\u2069',
              textDirection: TextDirection.ltr,
              style: baseStyle.copyWith(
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
        _buildHighlightedTextSpans(
          text.substring(cursor),
          baseStyle,
          highlightBg,
          highlightFg,
        ),
      );
    }
    return result;
  }

  List<InlineSpan> _buildPlainSpanWithLinksAndMentions({
    required String text,
    required List<BriskLinkMatch> links,
    required List<TapGestureRecognizer> recognizers,
    required TextStyle baseStyle,
    required Color linkColor,
    required Color highlightBg,
    required Color highlightFg,
  }) {
    if (links.isEmpty) {
      return _buildTextWithMentions(
        text,
        baseStyle,
        linkColor,
        highlightBg,
        highlightFg,
      );
    }
    final result = <InlineSpan>[];
    var cursor = 0;
    for (var i = 0; i < links.length; i++) {
      final match = links[i];
      if (match.start > cursor) {
        result.addAll(
          _buildTextWithMentions(
            text.substring(cursor, match.start),
            baseStyle,
            linkColor,
            highlightBg,
            highlightFg,
          ),
        );
      }
      final displayText = widget.direction == TextDirection.rtl
          ? '\u2066${match.rawText}\u2069'
          : match.rawText;
      final q = widget.highlightQuery?.trim() ?? '';
      final linkMatchesQuery = q.isNotEmpty &&
          match.rawText.toLowerCase().contains(q.toLowerCase());
      result.add(
        TextSpan(
          text: displayText,
          style: baseStyle.copyWith(
            color: linkColor,
            backgroundColor: linkMatchesQuery ? highlightBg : null,
            fontWeight: linkMatchesQuery ? FontWeight.w700 : baseStyle.fontWeight,
            decoration: TextDecoration.underline,
            decorationColor: linkColor.withValues(alpha: 0.65),
          ),
          mouseCursor: SystemMouseCursors.click,
          recognizer: recognizers[i],
        ),
      );
      cursor = match.end;
    }
    if (cursor < text.length) {
      result.addAll(
        _buildTextWithMentions(
          text.substring(cursor),
          baseStyle,
          linkColor,
          highlightBg,
          highlightFg,
        ),
      );
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final isPersian = widget.direction == TextDirection.rtl;
    final baseStyle = BriskType.body(
      isPersian: isPersian,
      color: widget.textColor,
    ).copyWith(fontSize: widget.fontSize);
    final linkColor = widget.accentColor ?? c.brandText;
    final inlineCodeBg = widget.isOwn ? c.bubbleOutgoingQuoteBg : c.surface2;
    final highlightBg = widget.isOwn
        ? c.bubbleOutgoingRead.withValues(alpha: 0.36)
        : c.brandPrimary.withValues(alpha: 0.28);
    final highlightFg = widget.isOwn ? c.bubbleOutgoingText : c.textPrimary;
    final strut = BriskEmoji.containsPotentialEmoji(widget.content)
        ? BriskEmoji.inlineStrutStyle(baseStyle)
        : null;

    final children = <InlineSpan>[
      for (var i = 0; i < _spans.length; i++)
        if (_spans[i].isCode)
          TextSpan(
            text: ' \u2066${_spans[i].text}\u2069 ',
            style: BriskType.mono(
              fontSize: (widget.fontSize - 1.2).clamp(10.5, 16.0),
              color: widget.textColor,
            ).copyWith(backgroundColor: inlineCodeBg),
          )
        else
          ..._buildPlainSpanWithLinksAndMentions(
            text: _spans[i].text,
            links: _linksPerSpan[i],
            recognizers: _recognizersPerSpan[i],
            baseStyle: baseStyle,
            linkColor: linkColor,
            highlightBg: highlightBg,
            highlightFg: highlightFg,
          ),
    ];

    return Directionality(
      textDirection: widget.direction,
      child: (_hasMentions || _hasLinks)
          ? (widget.onQuoteText != null
              ? SelectionArea(
                  onSelectionChanged: (selected) {
                    _areaSelectedText = selected?.plainText ?? '';
                  },
                  contextMenuBuilder: _buildSelectionAreaContextMenu,
                  child: Text.rich(
                    TextSpan(style: baseStyle, children: children),
                    textDirection: widget.direction,
                    strutStyle: strut,
                  ),
                )
              : SelectionArea(
                  child: Text.rich(
                    TextSpan(style: baseStyle, children: children),
                    textDirection: widget.direction,
                    strutStyle: strut,
                  ),
                ))
          : SelectableText.rich(
              TextSpan(style: baseStyle, children: children),
              textDirection: widget.direction,
              strutStyle: strut,
              contextMenuBuilder: widget.onQuoteText != null
                  ? _buildEditableContextMenu
                  : null,
            ),
    );
  }
}

class _CodeBlockView extends StatelessWidget {
  const _CodeBlockView({
    required this.block,
    required this.isOwn,
    required this.strings,
    this.onQuoteText,
  });

  final MessageBlock block;
  final bool isOwn;
  final AppStrings strings;
  final ValueChanged<String>? onQuoteText;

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
                contextMenuBuilder: onQuoteText == null
                    ? null
                    : (context, editableTextState) {
                        final buttonItems = List<ContextMenuButtonItem>.from(
                          editableTextState.contextMenuButtonItems,
                        );
                        final value = editableTextState.textEditingValue;
                        final sel = value.selection;
                        final selected = (sel.isValid && !sel.isCollapsed)
                            ? sel.textInside(value.text).trim()
                            : '';
                        if (selected.isNotEmpty) {
                          buttonItems.insert(
                            0,
                            ContextMenuButtonItem(
                              label: strings.isRtl ? 'نقل‌قول' : 'Quote',
                              onPressed: () {
                                ContextMenuController.removeAny();
                                editableTextState.hideToolbar();
                                onQuoteText!(selected);
                              },
                            ),
                          );
                        }
                        return AdaptiveTextSelectionToolbar.buttonItems(
                          anchors: editableTextState.contextMenuAnchors,
                          buttonItems: buttonItems,
                        );
                      },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

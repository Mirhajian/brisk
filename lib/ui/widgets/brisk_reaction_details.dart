import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/emoji/brisk_emoji.dart';
import '../../core/localization.dart';
import '../../services/models.dart';
import '../design/design_system.dart';
import 'expression_panel.dart';

/// Resolves a reactor's display name from [membersById], falling back to the
/// Matrix ID localpart (`@alice:server` -> `alice`).
String resolveReactionSenderName(
  String userId,
  Map<String, RoomMember> membersById,
) {
  final member = membersById[userId];
  final displayName = member?.displayName.trim() ?? '';
  if (displayName.isNotEmpty) return displayName;
  final trimmed = userId.trim();
  if (trimmed.isEmpty) return '?';
  final noSigil = trimmed.startsWith('@') ? trimmed.substring(1) : trimmed;
  final colonIdx = noSigil.indexOf(':');
  return colonIdx > 0 ? noSigil.substring(0, colonIdx) : noSigil;
}

/// Builds a concise tooltip summary of who reacted to a message.
String formatReactionTooltip({
  required ReactionCount reaction,
  required List<RoomMember> roomMembers,
  required AppStrings strings,
  String? selfUserId,
}) {
  if (reaction.senders.isEmpty) {
    final countText = BriskDigits.localize(
      '${reaction.count}',
      isPersian: strings.isRtl,
    );
    return '${reaction.key} $countText';
  }

  final membersById = <String, RoomMember>{
    for (final m in roomMembers) m.userId: m,
  };
  const maxNames = 3;
  final names = <String>[];
  for (final uid in reaction.senders.take(maxNames)) {
    if (selfUserId != null && uid == selfUserId) {
      names.add(strings.youLabel);
    } else {
      names.add(resolveReactionSenderName(uid, membersById));
    }
  }
  final remaining = reaction.senders.length - names.length;
  final separator = strings.isRtl ? '، ' : ', ';
  final summary = names.join(separator);
  if (remaining > 0) {
    final remText = BriskDigits.localize(
      '$remaining',
      isPersian: strings.isRtl,
    );
    return strings.isRtl
        ? '$summary و $remText نفر دیگر'
        : '$summary and $remText more';
  }
  return summary;
}

/// Opens Brisk's full [ExpressionPanel] emoji grid in a compact, zero-blur
/// elevated modal/popover so users can react with any Unicode emoji beyond
/// the quick-reaction bar.
Future<void> showFullEmojiReactionPicker(
  BuildContext context, {
  required ValueChanged<String> onSelectEmoji,
  bool isRtl = false,
  bool animationsEnabled = true,
}) {
  final reducedMotion = MediaQuery.disableAnimationsOf(context);
  final effectiveAnimate = animationsEnabled && !reducedMotion;

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: isRtl ? 'بستن' : 'Dismiss',
    barrierColor: context.briskColors.scrim,
    transitionDuration:
        effectiveAnimate ? const Duration(milliseconds: 160) : Duration.zero,
    transitionBuilder: (_, anim, __, child) {
      if (!effectiveAnimate) return child;
      return FadeTransition(
        opacity: anim.drive(CurveTween(curve: Curves.easeOutCubic)),
        child: ScaleTransition(
          scale: anim.drive(
            Tween<double>(begin: 0.96, end: 1.0).chain(
              CurveTween(curve: Curves.easeOutCubic),
            ),
          ),
          child: child,
        ),
      );
    },
    pageBuilder: (dialogContext, _, __) {
      final c = dialogContext.briskColors;
      final brightness = Theme.of(dialogContext).brightness;
      final mq = MediaQuery.of(dialogContext);
      final safeW = math.max(
        260.0,
        mq.size.width - mq.viewPadding.horizontal - BriskSpacing.sp24,
      );
      final safeH = math.max(
        300.0,
        mq.size.height -
            mq.viewPadding.vertical -
            mq.viewInsets.bottom -
            BriskSpacing.sp32,
      );
      final panelW = math.min(356.0, safeW);
      final panelH = math.min(420.0, safeH);

      return Directionality(
        textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
              child: Material(
                key: const ValueKey('full-emoji-reaction-picker'),
                color: Colors.transparent,
                child: SizedBox(
                  width: panelW,
                  height: panelH,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: c.elevated,
                      borderRadius: BriskRadius.lg,
                      border: Border.all(color: c.borderSubtle),
                      boxShadow: BriskElevation.floating(brightness),
                    ),
                    child: ClipRRect(
                      borderRadius: BriskRadius.lg,
                      child: ExpressionPanel(
                        fullWidth: true,
                        panelWidth: panelW,
                        animationsEnabled: effectiveAnimate,
                        onClose: () => Navigator.of(dialogContext).pop(),
                        onSelectEmoji: (emoji) {
                          Navigator.of(dialogContext).pop();
                          onSelectEmoji(emoji);
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Presents [BriskReactionDetailsPopover] as a responsive bottom sheet on
/// narrow viewports (`< 600px`) or a centered zero-blur modal popover on wider
/// screens.
Future<void> showReactionDetailsSheet(
  BuildContext context, {
  required List<ReactionCount> reactions,
  String? initialEmoji,
  List<RoomMember> roomMembers = const [],
  String? selfUserId,
  required AppStrings strings,
  ValueChanged<String>? onToggleReaction,
  Future<Uint8List?> Function(String mxcUrl)? avatarLoader,
  bool animationsEnabled = true,
}) {
  final width = MediaQuery.sizeOf(context).width;
  final isCompact = width < 600;
  final reducedMotion = MediaQuery.disableAnimationsOf(context);
  final effectiveAnimate = animationsEnabled && !reducedMotion;

  if (isCompact) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: context.briskColors.scrim,
      builder: (sheetCtx) {
        final maxH = MediaQuery.sizeOf(sheetCtx).height * 0.65;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              BriskSpacing.sp12,
              0,
              BriskSpacing.sp12,
              BriskSpacing.sp12,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxH),
              child: BriskReactionDetailsPopover(
                reactions: reactions,
                initialEmoji: initialEmoji,
                roomMembers: roomMembers,
                selfUserId: selfUserId,
                strings: strings,
                avatarLoader: avatarLoader,
                onToggleReaction: onToggleReaction == null
                    ? null
                    : (emoji) {
                        Navigator.of(sheetCtx).pop();
                        onToggleReaction(emoji);
                      },
                onClose: () => Navigator.of(sheetCtx).pop(),
              ),
            ),
          ),
        );
      },
    );
  }

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: strings.close,
    barrierColor: context.briskColors.scrim,
    transitionDuration:
        effectiveAnimate ? const Duration(milliseconds: 140) : Duration.zero,
    transitionBuilder: (_, anim, __, child) {
      if (!effectiveAnimate) return child;
      return FadeTransition(
        opacity: anim.drive(CurveTween(curve: Curves.easeOutCubic)),
        child: ScaleTransition(
          scale: anim.drive(
            Tween<double>(begin: 0.96, end: 1.0).chain(
              CurveTween(curve: Curves.easeOutCubic),
            ),
          ),
          child: child,
        ),
      );
    },
    pageBuilder: (dialogCtx, _, __) {
      final mq = MediaQuery.of(dialogCtx);
      final maxW = math.min(360.0, mq.size.width - BriskSpacing.sp32);
      final maxH = math.min(420.0, mq.size.height - BriskSpacing.sp32);
      return SafeArea(
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: math.min(280.0, maxW),
                maxWidth: maxW,
                maxHeight: maxH,
              ),
              child: BriskReactionDetailsPopover(
                reactions: reactions,
                initialEmoji: initialEmoji,
                roomMembers: roomMembers,
                selfUserId: selfUserId,
                strings: strings,
                avatarLoader: avatarLoader,
                onToggleReaction: onToggleReaction == null
                    ? null
                    : (emoji) {
                        Navigator.of(dialogCtx).pop();
                        onToggleReaction(emoji);
                      },
                onClose: () => Navigator.of(dialogCtx).pop(),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Solid elevated zero-blur popover showing who reacted to a message, grouped
/// by reaction emoji tabs/pills with EN/FA, RTL, and Persian digit support.
class BriskReactionDetailsPopover extends StatefulWidget {
  const BriskReactionDetailsPopover({
    super.key,
    required this.reactions,
    this.initialEmoji,
    this.roomMembers = const [],
    this.selfUserId,
    required this.strings,
    this.onClose,
    this.onToggleReaction,
    this.avatarLoader,
  });

  final List<ReactionCount> reactions;
  final String? initialEmoji;
  final List<RoomMember> roomMembers;
  final String? selfUserId;
  final AppStrings strings;
  final VoidCallback? onClose;
  final ValueChanged<String>? onToggleReaction;
  final Future<Uint8List?> Function(String mxcUrl)? avatarLoader;

  @override
  State<BriskReactionDetailsPopover> createState() =>
      _BriskReactionDetailsPopoverState();
}

class _BriskReactionDetailsPopoverState
    extends State<BriskReactionDetailsPopover> {
  static const String _allTabKey = '__brisk_all__';

  late String _selectedKey;

  @override
  void initState() {
    super.initState();
    _selectedKey = _initialSelection();
  }

  @override
  void didUpdateWidget(covariant BriskReactionDetailsPopover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedKey != _allTabKey &&
        !widget.reactions.any((r) => r.key == _selectedKey)) {
      _selectedKey = _initialSelection();
    }
  }

  String _initialSelection() {
    if (widget.initialEmoji != null &&
        widget.reactions.any((r) => r.key == widget.initialEmoji)) {
      return widget.initialEmoji!;
    }
    if (widget.reactions.length > 1) return _allTabKey;
    if (widget.reactions.isNotEmpty) return widget.reactions.first.key;
    return _allTabKey;
  }

  int get _totalCount =>
      widget.reactions.fold<int>(0, (sum, r) => sum + r.count);

  List<_ReactorEntry> _buildEntries() {
    final membersById = <String, RoomMember>{
      for (final m in widget.roomMembers) m.userId: m,
    };
    if (_selectedKey == _allTabKey) {
      final byUser = <String, List<String>>{};
      for (final r in widget.reactions) {
        for (final uid in r.senders) {
          byUser.putIfAbsent(uid, () => <String>[]).add(r.key);
        }
      }
      final entries = byUser.entries.map((e) {
        final member = membersById[e.key];
        return _ReactorEntry(
          userId: e.key,
          displayName: resolveReactionSenderName(e.key, membersById),
          avatarUrl: member?.avatarUrl,
          emojis: e.value,
          isSelf: widget.selfUserId != null && e.key == widget.selfUserId,
        );
      }).toList();
      entries.sort((a, b) {
        if (a.isSelf != b.isSelf) return a.isSelf ? -1 : 1;
        return a.displayName.toLowerCase().compareTo(
              b.displayName.toLowerCase(),
            );
      });
      return entries;
    }

    final selected = widget.reactions.where((r) => r.key == _selectedKey).firstOrNull;
    if (selected == null) return const [];
    final entries = selected.senders.map((uid) {
      final member = membersById[uid];
      return _ReactorEntry(
        userId: uid,
        displayName: resolveReactionSenderName(uid, membersById),
        avatarUrl: member?.avatarUrl,
        emojis: [selected.key],
        isSelf: widget.selfUserId != null && uid == widget.selfUserId,
      );
    }).toList();
    entries.sort((a, b) {
      if (a.isSelf != b.isSelf) return a.isSelf ? -1 : 1;
      return a.displayName.toLowerCase().compareTo(
            b.displayName.toLowerCase(),
          );
    });
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final s = widget.strings;
    final entries = _buildEntries();

    return Directionality(
      textDirection: s.direction,
      child: DecoratedBox(
        key: const ValueKey('reaction-details-popover'),
        decoration: BoxDecoration(
          color: c.elevated,
          borderRadius: BriskRadius.lg,
          border: Border.all(color: c.borderSubtle),
          boxShadow: BriskElevation.floating(brightness),
        ),
        child: ClipRRect(
          borderRadius: BriskRadius.lg,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  BriskSpacing.sp16,
                  BriskSpacing.sp12,
                  BriskSpacing.sp8,
                  BriskSpacing.sp8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.reactionsTitle,
                        style: BriskType.body(
                          isPersian: s.isRtl,
                          color: c.textPrimary,
                          weight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      BriskDigits.localize('$_totalCount', isPersian: s.isRtl),
                      style: BriskType.micro(
                        isPersian: s.isRtl,
                        color: c.textMuted,
                        weight: FontWeight.w600,
                        tabular: true,
                      ),
                    ),
                    if (widget.onClose != null) ...[
                      const SizedBox(width: BriskSpacing.sp4),
                      BriskIconButton(
                        tooltip: s.close,
                        size: 32,
                        icon: Icon(
                          LucideIcons.x,
                          size: 16,
                          color: c.textSecondary,
                        ),
                        onPressed: widget.onClose,
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.reactions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    BriskSpacing.sp12,
                    0,
                    BriskSpacing.sp12,
                    BriskSpacing.sp8,
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        if (widget.reactions.length > 1) ...[
                          _ReactionTabPill(
                            key: const ValueKey('reaction-details-tab-all'),
                            selected: _selectedKey == _allTabKey,
                            label: s.reactionAll,
                            count: _totalCount,
                            strings: s,
                            onTap: () =>
                                setState(() => _selectedKey = _allTabKey),
                          ),
                          const SizedBox(width: BriskSpacing.sp4),
                        ],
                        for (final r in widget.reactions) ...[
                          _ReactionTabPill(
                            key: ValueKey('reaction-details-tab-${r.key}'),
                            selected: _selectedKey == r.key,
                            emoji: r.key,
                            count: r.count,
                            strings: s,
                            onTap: () => setState(() => _selectedKey = r.key),
                          ),
                          const SizedBox(width: BriskSpacing.sp4),
                        ],
                      ],
                    ),
                  ),
                ),
              Divider(height: 1, thickness: 1, color: c.borderSubtle),
              Flexible(
                child: entries.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(BriskSpacing.sp24),
                        child: Text(
                          s.noReactionSenders,
                          textAlign: TextAlign.center,
                          style: BriskType.body(
                            isPersian: s.isRtl,
                            color: c.textMuted,
                          ),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(
                          vertical: BriskSpacing.sp8,
                        ),
                        itemCount: entries.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 1,
                          indent: 56,
                          color: c.borderSubtle,
                        ),
                        itemBuilder: (context, index) {
                          final entry = entries[index];
                          final subtitle = entry.userId != entry.displayName
                              ? entry.userId
                              : null;
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: BriskSpacing.sp12,
                              vertical: BriskSpacing.sp8,
                            ),
                            child: Row(
                              children: [
                                _ReactorAvatar(
                                  userId: entry.userId,
                                  displayName: entry.displayName,
                                  avatarUrl: entry.avatarUrl,
                                  avatarLoader: widget.avatarLoader,
                                ),
                                const SizedBox(width: BriskSpacing.sp12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              entry.displayName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: BriskType.body(
                                                isPersian: s.isRtl,
                                                color: c.textPrimary,
                                                weight: FontWeight.w500,
                                              ),
                                            ),
                                          ),
                                          if (entry.isSelf) ...[
                                            const SizedBox(
                                              width: BriskSpacing.sp4,
                                            ),
                                            Text(
                                              '(${s.youLabel})',
                                              style: BriskType.micro(
                                                isPersian: s.isRtl,
                                                color: c.brandText,
                                                weight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      if (subtitle != null)
                                        Text(
                                          subtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textDirection: TextDirection.ltr,
                                          style: BriskType.micro(
                                            isPersian: false,
                                            color: c.textMuted,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: BriskSpacing.sp8),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (final emoji in entry.emojis)
                                      Padding(
                                        padding: const EdgeInsetsDirectional.only(
                                          start: 2,
                                        ),
                                        child: InkWell(
                                          borderRadius: BriskRadius.full,
                                          onTap: entry.isSelf &&
                                                  widget.onToggleReaction != null
                                              ? () => widget.onToggleReaction
                                                  ?.call(emoji)
                                              : null,
                                          child: Padding(
                                            padding: const EdgeInsets.all(2),
                                            child: BriskEmojiGlyph(
                                              emoji: emoji,
                                              size: 18,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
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
    );
  }
}

class _ReactionTabPill extends StatelessWidget {
  const _ReactionTabPill({
    super.key,
    required this.selected,
    this.emoji,
    this.label,
    required this.count,
    required this.strings,
    required this.onTap,
  });

  final bool selected;
  final String? emoji;
  final String? label;
  final int count;
  final AppStrings strings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BriskRadius.full,
        onTap: onTap,
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: BriskSpacing.sp12),
          decoration: BoxDecoration(
            color: selected ? c.brandSubtle : c.surface1,
            borderRadius: BriskRadius.full,
            border: Border.all(
              color: selected ? c.borderSelected : c.borderSubtle,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (emoji != null)
                BriskEmojiGlyph(emoji: emoji!, size: 15)
              else if (label != null)
                Text(
                  label!,
                  style: BriskType.micro(
                    isPersian: strings.isRtl,
                    color: selected ? c.brandText : c.textSecondary,
                    weight: FontWeight.w600,
                  ),
                ),
              const SizedBox(width: BriskSpacing.sp4),
              Text(
                BriskDigits.localize('$count', isPersian: strings.isRtl),
                style: BriskType.micro(
                  isPersian: strings.isRtl,
                  color: selected ? c.brandText : c.textSecondary,
                  weight: FontWeight.w600,
                  tabular: true,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReactorEntry {
  const _ReactorEntry({
    required this.userId,
    required this.displayName,
    required this.avatarUrl,
    required this.emojis,
    required this.isSelf,
  });

  final String userId;
  final String displayName;
  final String? avatarUrl;
  final List<String> emojis;
  final bool isSelf;
}

class _ReactorAvatar extends StatefulWidget {
  const _ReactorAvatar({
    required this.userId,
    required this.displayName,
    this.avatarUrl,
    this.avatarLoader,
  });

  final String userId;
  final String displayName;
  final String? avatarUrl;
  final Future<Uint8List?> Function(String mxcUrl)? avatarLoader;

  @override
  State<_ReactorAvatar> createState() => _ReactorAvatarState();
}

class _ReactorAvatarState extends State<_ReactorAvatar> {
  static const List<Color> _palette = [
    Color(0xFF4C8BF5),
    Color(0xFF34A853),
    Color(0xFFAB47BC),
    Color(0xFFE67E22),
    Color(0xFF26A69A),
    Color(0xFFEF5350),
    Color(0xFF5C6BC0),
  ];

  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _loadAvatar();
  }

  @override
  void didUpdateWidget(covariant _ReactorAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.avatarUrl != widget.avatarUrl) {
      _bytes = null;
      _loadAvatar();
    }
  }

  void _loadAvatar() {
    final url = widget.avatarUrl;
    final loader = widget.avatarLoader;
    if (url == null || url.isEmpty || loader == null) return;
    unawaited(
      loader(url).then((data) {
        if (mounted && data != null && data.isNotEmpty) {
          setState(() => _bytes = data);
        }
      }).catchError((_) {}),
    );
  }

  String _initials() {
    final clean = widget.displayName.trim();
    if (clean.isEmpty) return '?';
    final parts = clean.split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      final a = String.fromCharCode(parts[0].runes.first);
      final b = String.fromCharCode(parts[1].runes.first);
      return '$a$b'.toUpperCase();
    }
    return String.fromCharCodes(clean.runes.take(2)).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final hash = widget.userId.codeUnits.fold<int>(0, (acc, v) => acc * 31 + v);
    final bg = _palette[hash.abs() % _palette.length];
    return CircleAvatar(
      radius: 16,
      backgroundColor: bg,
      backgroundImage: _bytes != null ? MemoryImage(_bytes!) : null,
      child: _bytes != null
          ? null
          : Text(
              _initials(),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
    );
  }
}

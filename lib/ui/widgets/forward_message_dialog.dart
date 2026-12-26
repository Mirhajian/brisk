import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../../services/models.dart';
import 'brisk_icons.dart';
import 'motion.dart';

/// Reserved target identifier representing the user's Saved Messages space.
const String kSavedMessagesTargetId = '__saved_messages__';

/// Result returned when the user confirms a forward action in
/// [showForwardMessageDialog].
@immutable
class ForwardDialogResult {
  const ForwardDialogResult({
    required this.targetRoomIds,
    required this.includeSavedMessages,
    required this.hideSender,
    required this.comment,
  });

  final List<String> targetRoomIds;
  final bool includeSavedMessages;
  final bool hideSender;
  final String comment;

  int get totalTargetCount =>
      targetRoomIds.length + (includeSavedMessages ? 1 : 0);
}

/// Opens a frosted modal dialog allowing the user to forward [message] to
/// Saved Messages and/or one or more rooms, optionally hiding the original
/// sender name and attaching a short comment.
///
/// Returns `null` when dismissed or cancelled.
Future<ForwardDialogResult?> showForwardMessageDialog({
  required BuildContext context,
  required List<RoomSummary> rooms,
  required ChatMessage message,
  bool isRtl = false,
  bool animate = true,
  String? currentRoomId,
  Uint8List? Function(RoomSummary room)? avatarBytesForRoom,
  Future<Uint8List?> Function(RoomSummary room)? avatarLoaderForRoom,
  Color? Function(RoomSummary room)? avatarColorForRoom,
}) {
  return showGeneralDialog<ForwardDialogResult>(
    context: context,
    barrierDismissible: true,
    barrierLabel: isRtl ? 'بستن پنجره ارسال به' : 'Close forward dialog',
    barrierColor: Colors.black.withValues(alpha: 0.42),
    transitionDuration:
        animate ? const Duration(milliseconds: 210) : Duration.zero,
    transitionBuilder: (_, anim, _, child) {
      if (!animate) return child;
      final curved = CurvedAnimation(parent: anim, curve: BriskCurves.snappy);
      return FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
    pageBuilder: (ctx, _, _) => Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: _ForwardMessageDialogContent(
            rooms: rooms,
            message: message,
            isRtl: isRtl,
            animate: animate,
            currentRoomId: currentRoomId,
            avatarBytesForRoom: avatarBytesForRoom,
            avatarLoaderForRoom: avatarLoaderForRoom,
            avatarColorForRoom: avatarColorForRoom,
          ),
        ),
      ),
    ),
  );
}

class _ForwardMessageDialogContent extends StatefulWidget {
  const _ForwardMessageDialogContent({
    required this.rooms,
    required this.message,
    required this.isRtl,
    required this.animate,
    this.currentRoomId,
    this.avatarBytesForRoom,
    this.avatarLoaderForRoom,
    this.avatarColorForRoom,
  });

  final List<RoomSummary> rooms;
  final ChatMessage message;
  final bool isRtl;
  final bool animate;
  final String? currentRoomId;
  final Uint8List? Function(RoomSummary room)? avatarBytesForRoom;
  final Future<Uint8List?> Function(RoomSummary room)? avatarLoaderForRoom;
  final Color? Function(RoomSummary room)? avatarColorForRoom;

  @override
  State<_ForwardMessageDialogContent> createState() =>
      _ForwardMessageDialogContentState();
}

class _ForwardMessageDialogContentState
    extends State<_ForwardMessageDialogContent> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _commentCtrl = TextEditingController();
  final Set<String> _selectedRoomIds = <String>{};
  bool _includeSavedMessages = false;
  bool _hideSender = false;
  String _query = '';

  static const List<Color> _paletteSwatches = [
    Color(0xFF4C8BF5),
    Color(0xFF34A853),
    Color(0xFFAB47BC),
    Color(0xFFE67E22),
    Color(0xFF26A69A),
    Color(0xFFEF5350),
    Color(0xFF5C6BC0),
  ];

  @override
  void dispose() {
    _searchCtrl.dispose();
    _commentCtrl.dispose();
    super.dispose();
  }

  int get _selectedCount =>
      _selectedRoomIds.length + (_includeSavedMessages ? 1 : 0);

  Color _defaultColorFor(RoomSummary room) {
    if (room.isAdminRoom) return const Color(0xFFE88D38);
    final hash = room.id.codeUnits.fold<int>(0, (acc, c) => acc * 31 + c);
    return _paletteSwatches[hash.abs() % _paletteSwatches.length];
  }

  List<RoomSummary> get _filteredRooms {
    final q = _query.trim().toLowerCase();
    final joined = widget.rooms.where((r) => !r.isInvite).toList();
    if (q.isEmpty) {
      if (widget.currentRoomId == null) return joined;
      return [
        ...joined.where((r) => r.id != widget.currentRoomId),
        ...joined.where((r) => r.id == widget.currentRoomId),
      ];
    }
    return joined.where((r) {
      final name = r.displayName.toLowerCase();
      final alias = (r.canonicalAlias ?? '').toLowerCase();
      final id = r.id.toLowerCase();
      return name.contains(q) || alias.contains(q) || id.contains(q);
    }).toList();
  }

  bool get _showSavedMessages {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return 'saved messages'.contains(q) ||
        'saved'.contains(q) ||
        'notes'.contains(q) ||
        'پیام‌های ذخیره‌شده'.contains(q) ||
        'ذخیره'.contains(q);
  }

  void _toggleRoom(String roomId) {
    setState(() {
      if (!_selectedRoomIds.add(roomId)) {
        _selectedRoomIds.remove(roomId);
      }
    });
  }

  void _toggleSavedMessages() {
    setState(() {
      _includeSavedMessages = !_includeSavedMessages;
    });
  }

  void _submit() {
    if (_selectedCount == 0) return;
    Navigator.of(context).pop(
      ForwardDialogResult(
        targetRoomIds: _selectedRoomIds.toList(growable: false),
        includeSavedMessages: _includeSavedMessages,
        hideSender: _hideSender,
        comment: _commentCtrl.text.trim(),
      ),
    );
  }

  String _subtitleForRoom(RoomSummary room) {
    final rtl = widget.isRtl;
    if (room.isAdminRoom) {
      return rtl ? 'اتاق مدیریت' : 'Admin room';
    }
    if (room.isDirect) {
      final alias = room.canonicalAlias?.trim();
      if (alias != null && alias.isNotEmpty) return alias;
      return rtl ? 'گفتگوی مستقیم' : 'Direct message';
    }
    if (room.memberCount > 0) {
      return rtl ? '${room.memberCount} عضو' : '${room.memberCount} members';
    }
    return rtl ? 'گروه' : 'Group';
  }

  String _messageSnippet() {
    final body = widget.message.body.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (body.isNotEmpty) return body;
    final filename = widget.message.mediaFilename?.trim();
    if (filename != null && filename.isNotEmpty) return filename;
    final kind = widget.message.mediaKind;
    if (kind != null && kind.isNotEmpty) {
      return widget.isRtl ? 'فایل پیوست ($kind)' : 'Attachment ($kind)';
    }
    return widget.isRtl ? 'پیام' : 'Message';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final rtl = widget.isRtl;
    final primaryText = isDark ? Colors.white : const Color(0xFF141B22);
    final rooms = _filteredRooms;
    final showSaved = _showSavedMessages;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.10);
    final viewSize = MediaQuery.sizeOf(context);
    final maxDialogHeight = (viewSize.height * 0.84).clamp(400.0, 620.0);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Focus(
        autofocus: false,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 420,
              maxHeight: maxDialogHeight,
            ),
            child: BriskGlassSurface(
              borderRadius: BorderRadius.circular(20),
              blurSigma: 26,
              borderColor: borderColor,
              borderWidth: 1.0,
              opacity: isDark ? 0.86 : 0.90,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(p, primaryText, isDark, rtl),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: SizedBox(
                      height: 36,
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (v) => setState(() => _query = v),
                        style: TextStyle(fontSize: 13, color: primaryText),
                        decoration: InputDecoration(
                          hintText: rtl ? 'جستجو در گفتگوها…' : 'Search chats…',
                          hintStyle:
                              TextStyle(fontSize: 13, color: p.mutedText),
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            size: 17,
                            color: p.mutedText,
                          ),
                          suffixIcon: _query.isNotEmpty
                              ? IconButton(
                                  padding: EdgeInsets.zero,
                                  icon: Icon(
                                    Icons.close_rounded,
                                    size: 15,
                                    color: p.mutedText,
                                  ),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() => _query = '');
                                  },
                                )
                              : null,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 0,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Divider(height: 1, color: p.divider.withValues(alpha: 0.7)),
                  Flexible(
                    child: (!showSaved && rooms.isEmpty)
                        ? Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 36,
                              horizontal: 20,
                            ),
                            child: Text(
                              rtl ? 'گفتگویی پیدا نشد' : 'No matching chats',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: p.mutedText,
                              ),
                            ),
                          )
                        : ListView(
                            shrinkWrap: true,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 6,
                            ),
                            children: [
                              if (showSaved)
                                _TargetRow(
                                  selected: _includeSavedMessages,
                                  animate: widget.animate,
                                  accent: p.accent,
                                  isDark: isDark,
                                  title: rtl
                                      ? 'پیام‌های ذخیره‌شده'
                                      : 'Saved Messages',
                                  subtitle: rtl
                                      ? 'ذخیره در یادداشت‌های شخصی'
                                      : 'Save to your personal notes',
                                  primaryText: primaryText,
                                  mutedText: p.mutedText,
                                  avatar: Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [
                                          Color.lerp(
                                            const Color(0xFF42B5FF),
                                            Colors.white,
                                            0.08,
                                          )!,
                                          const Color(0xFF1F87EA),
                                        ],
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: const Icon(
                                      Icons.bookmark_rounded,
                                      size: 20,
                                      color: Colors.white,
                                    ),
                                  ),
                                  onTap: _toggleSavedMessages,
                                ),
                              if (showSaved && rooms.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  child: Divider(
                                    height: 1,
                                    color: p.divider.withValues(alpha: 0.55),
                                  ),
                                ),
                              for (final room in rooms)
                                _TargetRow(
                                  selected: _selectedRoomIds.contains(room.id),
                                  animate: widget.animate,
                                  accent: p.accent,
                                  isDark: isDark,
                                  title: room.displayName,
                                  subtitle: _subtitleForRoom(room),
                                  isEncrypted: room.isEncrypted,
                                  primaryText: primaryText,
                                  mutedText: p.mutedText,
                                  avatar: BriskAvatar(
                                    initials: room.initials,
                                    color: widget.avatarColorForRoom
                                            ?.call(room) ??
                                        _defaultColorFor(room),
                                    size: 40,
                                    imageKey: room.avatarUrl != null
                                        ? '${room.id}:${room.avatarUrl}'
                                        : null,
                                    imageBytes:
                                        widget.avatarBytesForRoom?.call(room),
                                    imageLoader: widget.avatarLoaderForRoom !=
                                            null
                                        ? () =>
                                            widget.avatarLoaderForRoom!(room)
                                        : null,
                                  ),
                                  onTap: () => _toggleRoom(room.id),
                                ),
                            ],
                          ),
                  ),
                  Divider(height: 1, color: p.divider.withValues(alpha: 0.7)),
                  _buildFooter(p, primaryText, isDark, rtl),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    BriskPalette p,
    Color primaryText,
    bool isDark,
    bool rtl,
  ) {
    final count = _selectedCount;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 12, 12),
      child: Row(
        children: [
          Flexible(
            child: Text(
              rtl ? 'ارسال به…' : 'Forward Message',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: primaryText,
                letterSpacing: rtl ? 0 : -0.2,
              ),
            ),
          ),
          if (count > 0) ...[
            const SizedBox(width: 8),
            AnimatedSwitcher(
              duration: widget.animate ? BriskDurations.fast : Duration.zero,
              transitionBuilder: (child, anim) => ScaleTransition(
                scale: Tween<double>(begin: 0.75, end: 1.0).animate(anim),
                child: FadeTransition(opacity: anim, child: child),
              ),
              child: Container(
                key: ValueKey<int>(count),
                constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: p.accent,
                  borderRadius: BorderRadius.circular(11),
                ),
                alignment: Alignment.center,
                child: Text(
                  '$count',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    height: 1.0,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ],
          const Spacer(),
          PressScale(
            enabled: widget.animate,
            onTap: () => Navigator.of(context).pop(),
            child: Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDark
                    ? Colors.white.withValues(alpha: 0.07)
                    : Colors.black.withValues(alpha: 0.05),
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.close_rounded,
                size: 17,
                color: p.mutedText,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter(
    BriskPalette p,
    Color primaryText,
    bool isDark,
    bool rtl,
  ) {
    final snippet = _messageSnippet();
    final canSend = _selectedCount > 0;
    final sendLabel = _selectedCount > 1
        ? (rtl ? 'ارسال ($_selectedCount)' : 'Forward ($_selectedCount)')
        : (rtl ? 'ارسال' : 'Forward');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Message preview strip.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.05)
                  : Colors.black.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(10),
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
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _hideSender
                            ? (rtl
                                ? 'فرستنده پنهان می‌شود'
                                : 'Sender name hidden')
                            : widget.message.senderName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: _hideSender ? p.mutedText : p.accent,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        snippet,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: primaryText.withValues(alpha: 0.80),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          // Hide/Show sender toggle row.
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _hideSender = !_hideSender),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                child: Row(
                  children: [
                    Icon(
                      _hideSender
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 16,
                      color: _hideSender ? p.accent : p.mutedText,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _hideSender
                            ? (rtl
                                ? 'پنهان کردن نام فرستنده'
                                : 'Hide sender name')
                            : (rtl
                                ? 'نمایش نام فرستنده'
                                : 'Show sender name'),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: primaryText.withValues(alpha: 0.88),
                        ),
                      ),
                    ),
                    _CompactTogglePill(
                      value: !_hideSender,
                      accent: p.accent,
                      isDark: isDark,
                      animate: widget.animate,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          // Optional comment + Forward pill button.
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: TextField(
                    controller: _commentCtrl,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _submit(),
                    style: TextStyle(fontSize: 13, color: primaryText),
                    decoration: InputDecoration(
                      hintText:
                          rtl ? 'افزودن یادداشت…' : 'Add a message…',
                      hintStyle: TextStyle(fontSize: 13, color: p.mutedText),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              PressScale(
                enabled: widget.animate && canSend,
                onTap: canSend ? _submit : null,
                child: AnimatedContainer(
                  duration: widget.animate ? BriskDurations.fast : Duration.zero,
                  curve: BriskCurves.easeOut,
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  decoration: BoxDecoration(
                    color: canSend
                        ? p.accent
                        : p.accent.withValues(alpha: isDark ? 0.28 : 0.34),
                    borderRadius: BorderRadius.circular(19),
                    boxShadow: canSend
                        ? [
                            BoxShadow(
                              color: p.accent.withValues(alpha: 0.30),
                              blurRadius: 12,
                              offset: const Offset(0, 3),
                            ),
                          ]
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    sendLabel,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: canSend
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.65),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TargetRow extends StatefulWidget {
  const _TargetRow({
    required this.selected,
    required this.animate,
    required this.accent,
    required this.isDark,
    required this.title,
    required this.subtitle,
    required this.primaryText,
    required this.mutedText,
    required this.avatar,
    required this.onTap,
    this.isEncrypted = false,
  });

  final bool selected;
  final bool animate;
  final Color accent;
  final bool isDark;
  final String title;
  final String subtitle;
  final Color primaryText;
  final Color mutedText;
  final Widget avatar;
  final VoidCallback onTap;
  final bool isEncrypted;

  @override
  State<_TargetRow> createState() => _TargetRowState();
}

class _TargetRowState extends State<_TargetRow> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.selected
        ? widget.accent.withValues(alpha: widget.isDark ? 0.16 : 0.10)
        : (_hovering
            ? (widget.isDark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.black.withValues(alpha: 0.04))
            : Colors.transparent);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: widget.animate ? BriskDurations.fast : Duration.zero,
          curve: BriskCurves.easeOut,
          margin: const EdgeInsets.symmetric(vertical: 1.5),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              widget.avatar,
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (widget.isEncrypted) ...[
                          const BriskLockGlyph(size: 11.5),
                          const SizedBox(width: 5),
                        ],
                        Expanded(
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: widget.primaryText,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 1.5),
                    Text(
                      widget.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: widget.mutedText,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _CheckBadge(
                selected: widget.selected,
                accent: widget.accent,
                isDark: widget.isDark,
                animate: widget.animate,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CheckBadge extends StatelessWidget {
  const _CheckBadge({
    required this.selected,
    required this.accent,
    required this.isDark,
    required this.animate,
  });

  final bool selected;
  final Color accent;
  final bool isDark;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final duration = animate ? const Duration(milliseconds: 160) : Duration.zero;
    return AnimatedContainer(
      duration: duration,
      curve: BriskCurves.easeOut,
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? accent : Colors.transparent,
        border: Border.all(
          color: selected
              ? accent
              : (isDark
                  ? Colors.white.withValues(alpha: 0.26)
                  : Colors.black.withValues(alpha: 0.22)),
          width: selected ? 0 : 1.5,
        ),
      ),
      alignment: Alignment.center,
      child: AnimatedScale(
        scale: selected ? 1.0 : 0.0,
        duration: duration,
        curve: BriskCurves.spring,
        child: const Icon(
          Icons.check_rounded,
          size: 14,
          color: Colors.white,
        ),
      ),
    );
  }
}

class _CompactTogglePill extends StatelessWidget {
  const _CompactTogglePill({
    required this.value,
    required this.accent,
    required this.isDark,
    required this.animate,
  });

  final bool value;
  final Color accent;
  final bool isDark;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final duration = animate ? const Duration(milliseconds: 160) : Duration.zero;
    return AnimatedContainer(
      duration: duration,
      curve: BriskCurves.easeOut,
      width: 34,
      height: 20,
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: value
            ? accent
            : (isDark
                ? Colors.white.withValues(alpha: 0.16)
                : Colors.black.withValues(alpha: 0.14)),
      ),
      child: AnimatedAlign(
        duration: duration,
        curve: BriskCurves.snappy,
        alignment: value
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: Container(
          width: 15,
          height: 15,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

import 'dart:async' show unawaited;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/localization.dart';
import '../../services/models.dart';
import '../design/design_system.dart';

/// Describes an active `@query` mention token immediately preceding the
/// composer cursor.
@immutable
class MentionQueryMatch {
  const MentionQueryMatch({
    required this.startOffset,
    required this.endOffset,
    required this.query,
  });

  /// Index of the `@` character in the composer text.
  final int startOffset;

  /// Exclusive end offset (typically the cursor offset).
  final int endOffset;

  /// Substring after `@` up to [endOffset]. May be empty immediately after `@`.
  final String query;

  @override
  bool operator ==(Object other) =>
      other is MentionQueryMatch &&
      other.startOffset == startOffset &&
      other.endOffset == endOffset &&
      other.query == query;

  @override
  int get hashCode => Object.hash(startOffset, endOffset, query);

  @override
  String toString() =>
      'MentionQueryMatch(start: $startOffset, end: $endOffset, query: "$query")';
}

bool _isEmailLocalpartChar(int codeUnit) {
  // ASCII alphanumeric, `_`, `.`, `+`, `-`, `%`
  if ((codeUnit >= 0x30 && codeUnit <= 0x39) ||
      (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
      (codeUnit >= 0x61 && codeUnit <= 0x7A)) {
    return true;
  }
  return codeUnit == 0x5F || // _
      codeUnit == 0x2E || // .
      codeUnit == 0x2B || // +
      codeUnit == 0x2D || // -
      codeUnit == 0x25; // %
}

bool _isWhitespaceCodeUnit(int codeUnit) {
  return codeUnit == 0x20 || // space
      codeUnit == 0x0A || // \n
      codeUnit == 0x0D || // \r
      codeUnit == 0x09 || // \t
      codeUnit == 0x00A0; // nbsp
}

bool _isInsideMarkdownCode(String text, int offset) {
  var inFence = false;
  var inInline = false;
  var i = 0;
  final limit = offset.clamp(0, text.length);
  while (i < limit) {
    if (!inInline &&
        i + 2 < limit &&
        text.codeUnitAt(i) == 0x60 &&
        text.codeUnitAt(i + 1) == 0x60 &&
        text.codeUnitAt(i + 2) == 0x60) {
      inFence = !inFence;
      i += 3;
      continue;
    }
    if (!inFence && text.codeUnitAt(i) == 0x60) {
      inInline = !inInline;
      i += 1;
      continue;
    }
    if (inInline && text.codeUnitAt(i) == 0x0A) {
      inInline = false;
    }
    i += 1;
  }
  return inFence || inInline;
}

/// Parses an active `@mention` query ending at [cursorOffset] inside [text].
///
/// Returns `null` when:
/// - [cursorOffset] is invalid or no `@` starts the current token
/// - `@` is preceded by an email localpart character (e.g. `alice@example.org`)
/// - the cursor is inside a Markdown inline code span or fenced code block
/// - another `@` appears inside the token
MentionQueryMatch? parseActiveMentionQuery(String text, int cursorOffset) {
  if (cursorOffset <= 0 || cursorOffset > text.length) return null;

  var i = cursorOffset - 1;
  while (i >= 0) {
    final cu = text.codeUnitAt(i);
    if (cu == 0x40) {
      // Found `@`
      if (i > 0 && _isEmailLocalpartChar(text.codeUnitAt(i - 1))) {
        return null;
      }
      if (_isInsideMarkdownCode(text, i)) {
        return null;
      }
      final query = text.substring(i + 1, cursorOffset);
      // Disallow spaces or backticks inside query.
      if (query.contains('`')) return null;
      return MentionQueryMatch(
        startOffset: i,
        endOffset: cursorOffset,
        query: query,
      );
    }
    if (_isWhitespaceCodeUnit(cu)) {
      return null;
    }
    i--;
  }
  return null;
}

/// Extracts the Matrix localpart from a user ID (`@alice:server` -> `alice`).
String extractMatrixLocalpart(String userId) {
  final trimmed = userId.trim();
  final noSigil = trimmed.startsWith('@') ? trimmed.substring(1) : trimmed;
  final colon = noSigil.indexOf(':');
  return colon > 0 ? noSigil.substring(0, colon) : noSigil;
}

/// Computes the mention handle to insert for [member].
///
/// Uses `@localpart` when unambiguous within [allMembers], or the full Matrix
/// ID (`@localpart:server`) when [useFullMatrixId] is `true` or another member
/// shares the same localpart.
String mentionHandleForMember(
  RoomMember member, {
  List<RoomMember> allMembers = const [],
  bool useFullMatrixId = false,
}) {
  final localpart = extractMatrixLocalpart(member.userId);
  if (useFullMatrixId || localpart.isEmpty) {
    return member.userId;
  }
  if (allMembers.isNotEmpty) {
    final lowerLocal = localpart.toLowerCase();
    final sameLocalCount = allMembers
        .where(
          (m) =>
              extractMatrixLocalpart(m.userId).toLowerCase() == lowerLocal,
        )
        .length;
    if (sameLocalCount > 1) {
      return member.userId;
    }
  }
  return '@$localpart';
}

/// Replaces the active mention [match] in [text] with the resolved handle for
/// [member] plus a trailing space, returning the updated text and cursor offset.
({String text, int cursorOffset}) replaceActiveMention(
  String text,
  MentionQueryMatch match,
  RoomMember member, {
  List<RoomMember> allMembers = const [],
  bool useFullMatrixId = false,
}) {
  final handle = mentionHandleForMember(
    member,
    allMembers: allMembers,
    useFullMatrixId: useFullMatrixId,
  );
  final prefix = text.substring(0, match.startOffset);
  final suffix = text.substring(match.endOffset);
  final needsSpace =
      suffix.isEmpty || !_isWhitespaceCodeUnit(suffix.codeUnitAt(0));
  final inserted = needsSpace ? '$handle ' : handle;
  final nextText = '$prefix$inserted$suffix';
  final nextCursor = prefix.length + inserted.length;
  return (text: nextText, cursorOffset: nextCursor);
}

/// Applies [replaceActiveMention] directly onto a [TextEditingController].
void applyMentionToController(
  TextEditingController controller,
  MentionQueryMatch match,
  RoomMember member, {
  List<RoomMember> allMembers = const [],
  bool useFullMatrixId = false,
}) {
  final replaced = replaceActiveMention(
    controller.text,
    match,
    member,
    allMembers: allMembers,
    useFullMatrixId: useFullMatrixId,
  );
  controller.value = TextEditingValue(
    text: replaced.text,
    selection: TextSelection.collapsed(offset: replaced.cursorOffset),
    composing: TextRange.empty,
  );
}

/// Filters and ranks room [members] matching [query] for `@mention`
/// autocomplete.
///
/// Matches against `displayName`, Matrix ID localpart, and full `userId`.
/// Prefix matches are prioritized ahead of word-prefix and substring matches.
List<RoomMember> filterMentionCandidates(
  List<RoomMember> members,
  String query, {
  String? excludeUserId,
  int maxResults = 8,
}) {
  if (members.isEmpty || maxResults <= 0) return const [];
  final q = query.trim().toLowerCase();

  final scored = <({RoomMember member, int rank, String sortKey})>[];
  for (final member in members) {
    if (excludeUserId != null && member.userId == excludeUserId) continue;

    final displayName = member.displayName.trim();
    final displayLower = displayName.toLowerCase();
    final userIdLower = member.userId.toLowerCase();
    final localLower = extractMatrixLocalpart(member.userId).toLowerCase();
    final sortKey = displayLower.isNotEmpty ? displayLower : localLower;

    if (q.isEmpty) {
      scored.add((member: member, rank: 0, sortKey: sortKey));
      continue;
    }

    int? rank;
    if (localLower.startsWith(q) || displayLower.startsWith(q)) {
      rank = 0;
    } else if (displayLower
        .split(RegExp(r'\s+'))
        .any((word) => word.startsWith(q))) {
      rank = 1;
    } else if (displayLower.contains(q) ||
        localLower.contains(q) ||
        userIdLower.contains(q)) {
      rank = 2;
    }

    if (rank != null) {
      scored.add((member: member, rank: rank, sortKey: sortKey));
    }
  }

  scored.sort((a, b) {
    final byRank = a.rank.compareTo(b.rank);
    if (byRank != 0) return byRank;
    final byName = a.sortKey.compareTo(b.sortKey);
    if (byName != 0) return byName;
    return a.member.userId.compareTo(b.member.userId);
  });

  return scored
      .take(maxResults)
      .map((entry) => entry.member)
      .toList(growable: false);
}

/// Solid elevated zero-blur `@mention` suggestions card with avatars, display
/// name, Matrix ID, active row highlight, and EN/FA + RTL support.
class BriskMentionSuggestionsCard extends StatelessWidget {
  const BriskMentionSuggestionsCard({
    super.key,
    required this.candidates,
    required this.selectedIndex,
    required this.onSelect,
    this.onHighlightIndex,
    required this.strings,
    this.avatarLoader,
    this.maxHeight = 240,
  });

  final List<RoomMember> candidates;
  final int selectedIndex;
  final ValueChanged<RoomMember> onSelect;
  final ValueChanged<int>? onHighlightIndex;
  final AppStrings strings;
  final Future<Uint8List?> Function(String mxcUrl)? avatarLoader;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    if (candidates.isEmpty) return const SizedBox.shrink();
    final c = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final safeSelected = selectedIndex.clamp(0, candidates.length - 1);

    return Directionality(
      textDirection: strings.direction,
      child: Material(
        key: const ValueKey('mention-suggestions-card'),
        color: Colors.transparent,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: c.elevated,
            borderRadius: BriskRadius.lg,
            border: Border.all(color: c.borderSubtle),
            boxShadow: BriskElevation.floating(brightness),
          ),
          child: ClipRRect(
            borderRadius: BriskRadius.lg,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      BriskSpacing.sp12,
                      BriskSpacing.sp8,
                      BriskSpacing.sp12,
                      BriskSpacing.sp4,
                    ),
                    child: Text(
                      strings.mentionSuggestionsTitle,
                      style: BriskType.micro(
                        isPersian: strings.isRtl,
                        color: c.textMuted,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Divider(height: 1, thickness: 1, color: c.borderSubtle),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(
                        vertical: BriskSpacing.sp4,
                      ),
                      itemCount: candidates.length,
                      itemBuilder: (context, index) {
                        final member = candidates[index];
                        final isSelected = index == safeSelected;
                        final resolvedName = member.displayName.trim().isNotEmpty
                            ? member.displayName.trim()
                            : extractMatrixLocalpart(member.userId);
                        return MouseRegion(
                          onEnter: (_) => onHighlightIndex?.call(index),
                          child: InkWell(
                            key: ValueKey('mention-option-${member.userId}'),
                            onTap: () => onSelect(member),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: BriskSpacing.sp12,
                                vertical: BriskSpacing.sp8,
                              ),
                              color: isSelected
                                  ? c.brandSubtle
                                  : Colors.transparent,
                              child: Row(
                                children: [
                                  _MentionAvatar(
                                    userId: member.userId,
                                    displayName: resolvedName,
                                    avatarUrl: member.avatarUrl,
                                    avatarLoader: avatarLoader,
                                  ),
                                  const SizedBox(width: BriskSpacing.sp12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          resolvedName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: BriskType.body(
                                            isPersian: strings.isRtl,
                                            color: isSelected
                                                ? c.brandText
                                                : c.textPrimary,
                                            weight: isSelected
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                          ),
                                        ),
                                        Text(
                                          member.userId,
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
                                ],
                              ),
                            ),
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
    );
  }
}

/// Reusable `@mention` autocomplete wrapper that listens to [controller],
/// renders [BriskMentionSuggestionsCard] above [child] when an active `@query`
/// matches room [members], and handles ArrowUp / ArrowDown / Enter / Tab /
/// Escape keyboard controls.
class BriskMentionAutocomplete extends StatefulWidget {
  const BriskMentionAutocomplete({
    super.key,
    required this.controller,
    required this.members,
    required this.strings,
    this.child,
    this.excludeUserId,
    this.maxResults = 8,
    this.maxCardHeight = 240,
    this.useFullMatrixId = false,
    this.avatarLoader,
    this.onMentionSelected,
  });

  final TextEditingController controller;
  final List<RoomMember> members;
  final AppStrings strings;
  final Widget? child;
  final String? excludeUserId;
  final int maxResults;
  final double maxCardHeight;
  final bool useFullMatrixId;
  final Future<Uint8List?> Function(String mxcUrl)? avatarLoader;
  final ValueChanged<RoomMember>? onMentionSelected;

  @override
  State<BriskMentionAutocomplete> createState() =>
      BriskMentionAutocompleteState();
}

class BriskMentionAutocompleteState extends State<BriskMentionAutocomplete> {
  MentionQueryMatch? _activeMatch;
  List<RoomMember> _candidates = const [];
  int _selectedIndex = 0;
  int? _dismissedAtStartOffset;
  String? _dismissedText;

  MentionQueryMatch? get activeMatch => _activeMatch;
  List<RoomMember> get candidates => _candidates;
  int get selectedIndex => _selectedIndex;
  bool get isOpen => _activeMatch != null && _candidates.isNotEmpty;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _recompute(notify: false);
  }

  @override
  void didUpdateWidget(covariant BriskMentionAutocomplete oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _dismissedAtStartOffset = null;
      _dismissedText = null;
      _recompute(notify: false);
    } else if (oldWidget.members != widget.members ||
        oldWidget.excludeUserId != widget.excludeUserId ||
        oldWidget.maxResults != widget.maxResults) {
      _recompute(notify: false);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    _recompute(notify: true);
  }

  void _recompute({required bool notify}) {
    final value = widget.controller.value;
    final selection = value.selection;
    final cursor = selection.isValid && selection.isCollapsed
        ? selection.baseOffset
        : -1;
    final match = cursor >= 0
        ? parseActiveMentionQuery(value.text, cursor)
        : null;

    if (match == null) {
      _dismissedAtStartOffset = null;
      _dismissedText = null;
      _updateState(match: null, candidates: const [], notify: notify);
      return;
    }

    if (_dismissedAtStartOffset == match.startOffset &&
        _dismissedText == value.text) {
      _updateState(match: null, candidates: const [], notify: notify);
      return;
    }

    _dismissedAtStartOffset = null;
    _dismissedText = null;
    final filtered = filterMentionCandidates(
      widget.members,
      match.query,
      excludeUserId: widget.excludeUserId,
      maxResults: widget.maxResults,
    );
    _updateState(match: match, candidates: filtered, notify: notify);
  }

  void _updateState({
    required MentionQueryMatch? match,
    required List<RoomMember> candidates,
    required bool notify,
  }) {
    final nextIndex = candidates.isEmpty
        ? 0
        : _selectedIndex.clamp(0, candidates.length - 1);
    final changed = match != _activeMatch ||
        nextIndex != _selectedIndex ||
        !_sameMembers(_candidates, candidates);
    _activeMatch = match;
    _candidates = candidates;
    _selectedIndex = nextIndex;
    if (notify && changed && mounted) {
      setState(() {});
    }
  }

  static bool _sameMembers(List<RoomMember> a, List<RoomMember> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].userId != b[i].userId) return false;
    }
    return true;
  }

  /// Accepts [member] and inserts their handle into [widget.controller].
  void selectCandidate(RoomMember member) {
    final match = _activeMatch;
    if (match == null) return;
    applyMentionToController(
      widget.controller,
      match,
      member,
      allMembers: widget.members,
      useFullMatrixId: widget.useFullMatrixId,
    );
    widget.onMentionSelected?.call(member);
  }

  /// Dismisses the active suggestion card until the text or token changes.
  void dismiss() {
    if (!isOpen) return;
    setState(() {
      _dismissedAtStartOffset = _activeMatch?.startOffset;
      _dismissedText = widget.controller.text;
      _activeMatch = null;
      _candidates = const [];
      _selectedIndex = 0;
    });
  }

  /// Handles keyboard navigation (`ArrowDown`, `ArrowUp`, `Enter`, `Tab`,
  /// `Escape`) while suggestions are open.
  KeyEventResult handleKeyEvent(KeyEvent event) {
    if (!isOpen) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      setState(() {
        _selectedIndex = (_selectedIndex + 1) % _candidates.length;
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      setState(() {
        _selectedIndex =
            (_selectedIndex - 1 + _candidates.length) % _candidates.length;
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.tab) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      selectCandidate(_candidates[_selectedIndex.clamp(0, _candidates.length - 1)]);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      dismiss();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final card = isOpen
        ? Padding(
            padding: const EdgeInsets.only(bottom: BriskSpacing.sp8),
            child: BriskMentionSuggestionsCard(
              candidates: _candidates,
              selectedIndex: _selectedIndex,
              strings: widget.strings,
              avatarLoader: widget.avatarLoader,
              maxHeight: widget.maxCardHeight,
              onHighlightIndex: (idx) {
                if (idx != _selectedIndex) {
                  setState(() => _selectedIndex = idx);
                }
              },
              onSelect: selectCandidate,
            ),
          )
        : null;

    if (widget.child == null) {
      return card ?? const SizedBox.shrink();
    }

    return Focus(
      skipTraversal: true,
      onKeyEvent: (_, event) => handleKeyEvent(event),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (card != null) card,
          widget.child!,
        ],
      ),
    );
  }
}

class _MentionAvatar extends StatefulWidget {
  const _MentionAvatar({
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
  State<_MentionAvatar> createState() => _MentionAvatarState();
}

class _MentionAvatarState extends State<_MentionAvatar> {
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
    _load();
  }

  @override
  void didUpdateWidget(covariant _MentionAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.avatarUrl != widget.avatarUrl) {
      _bytes = null;
      _load();
    }
  }

  void _load() {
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
      radius: 15,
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

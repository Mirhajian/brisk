import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'brisk_tokens.dart';

/// Calm solid-surface search input (`DESIGN.md` Section 6).
///
/// Uses `surface2` fill, `10px` radius, `38px` desktop height (`44dp` compact),
/// `1px` `borderSubtle` resting rim switching to `1.5px` `brandPrimary` on
/// focus, `LucideIcons.search`, optional trailing keycap shortcut badge
/// (`⌘K` / `Ctrl+K`) when empty, and an accessible clear `×` button when
/// non-empty.
class BriskSearchField extends StatefulWidget {
  const BriskSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.onCleared,
    this.shortcutHint,
    this.clearTooltip = 'Clear search',
    this.semanticsLabel,
    this.isPersian = false,
  });

  final TextEditingController controller;
  final String hintText;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onCleared;

  /// Optional keyboard shortcut keycap displayed on the trailing edge when
  /// empty (e.g. `'⌘K'` on macOS, `'Ctrl+K'` on Windows/Linux).
  final String? shortcutHint;
  final String clearTooltip;
  final String? semanticsLabel;
  final bool isPersian;

  @override
  State<BriskSearchField> createState() => _BriskSearchFieldState();
}

class _BriskSearchFieldState extends State<BriskSearchField> {
  FocusNode? _ownedFocus;
  bool _focused = false;
  bool _hasText = false;

  FocusNode get _focusNode => widget.focusNode ?? (_ownedFocus ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _hasText = widget.controller.text.isNotEmpty;
    _focusNode.addListener(_onFocusChanged);
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(BriskSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownedFocus)?.removeListener(_onFocusChanged);
      _focusNode.addListener(_onFocusChanged);
      _focused = _focusNode.hasFocus;
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
      _hasText = widget.controller.text.isNotEmpty;
    }
  }

  void _onFocusChanged() {
    if (!mounted) return;
    setState(() => _focused = _focusNode.hasFocus);
  }

  void _onTextChanged() {
    if (!mounted) return;
    final next = widget.controller.text.isNotEmpty;
    if (next != _hasText) setState(() => _hasText = next);
  }

  void _handleClear() {
    widget.controller.clear();
    widget.onChanged?.call('');
    widget.onCleared?.call();
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    widget.controller.removeListener(_onTextChanged);
    _ownedFocus?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final isCompact = BriskBreakpoints.isCompact(viewportWidth);
    final minHeight = isCompact ? BriskSpacing.minTouchTarget : 38.0;
    final clearSide = BriskBreakpoints.minTargetForWidth(viewportWidth);
    final showShortcut = !_hasText &&
        widget.shortcutHint != null &&
        widget.shortcutHint!.isNotEmpty;

    return Semantics(
      textField: true,
      label: widget.semanticsLabel ?? widget.hintText,
      child: Container(
        constraints: BoxConstraints(minHeight: minHeight),
        decoration: BoxDecoration(
          color: c.surface2,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: _focused ? c.brandPrimary : c.borderSubtle,
            width: _focused ? 1.5 : 1.0,
          ),
        ),
        padding: EdgeInsetsDirectional.only(
          start: BriskSpacing.sp12,
          end: _hasText ? BriskSpacing.sp2 : BriskSpacing.sp8,
        ),
        child: Row(
          children: [
            Icon(
              LucideIcons.search,
              size: 16,
              color: _focused ? c.brandText : c.textMuted,
            ),
            const SizedBox(width: BriskSpacing.sp8),
            Expanded(
              child: TextField(
                controller: widget.controller,
                focusNode: _focusNode,
                onChanged: widget.onChanged,
                onSubmitted: widget.onSubmitted,
                maxLines: 1,
                textInputAction: TextInputAction.search,
                style: BriskType.bodyCompact(
                  isPersian: widget.isPersian,
                  color: c.textPrimary,
                ),
                cursorColor: c.brandPrimary,
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: BriskSpacing.sp8,
                  ),
                  hintText: widget.hintText,
                  hintStyle: BriskType.bodyCompact(
                    isPersian: widget.isPersian,
                    color: c.textMuted,
                  ),
                ),
              ),
            ),
            if (_hasText)
              Tooltip(
                message: widget.clearTooltip,
                child: Semantics(
                  button: true,
                  label: widget.clearTooltip,
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: _handleClear,
                    borderRadius: BriskRadius.sm,
                    child: SizedBox(
                      width: clearSide,
                      height: clearSide,
                      child: Icon(
                        LucideIcons.x,
                        size: 16,
                        color: c.textMuted,
                      ),
                    ),
                  ),
                ),
              )
            else if (showShortcut)
              ExcludeSemantics(
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: c.surface1,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: c.borderSubtle, width: 1.0),
                    ),
                    child: Text(
                      widget.shortcutHint!,
                      style: TextStyle(
                        fontFamily: '.AppleSystemUIFont',
                        fontFamilyFallback: const <String>[
                          '.AppleSystemUIFont',
                          'SF Pro Text',
                          'Apple Symbols',
                          'Vazirmatn',
                        ],
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: c.textMuted,
                        height: 1.15,
                        letterSpacing: 0.0,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

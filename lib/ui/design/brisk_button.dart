import 'package:flutter/material.dart';

import 'brisk_tokens.dart';

enum BriskButtonVariant { primary, secondary, ghost, destructive }

/// Flat tonal button with explicit keyboard focus ring (`2px` `glacierAccent`),
/// zero shadow/glow/blur, and responsive hit-target minimums (`>= 44dp` on
/// compact viewports, `>= 36px` on desktop).
class BriskButton extends StatefulWidget {
  const BriskButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = BriskButtonVariant.primary,
    this.leadingIcon,
    this.compact = false,
    this.expand = false,
    this.isPersian = false,
    this.focusNode,
    this.semanticsLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final BriskButtonVariant variant;
  final IconData? leadingIcon;
  final bool compact;
  final bool expand;
  final bool isPersian;
  final FocusNode? focusNode;
  final String? semanticsLabel;

  @override
  State<BriskButton> createState() => _BriskButtonState();
}

class _BriskButtonState extends State<BriskButton> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  bool get _enabled => widget.onPressed != null;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final width = MediaQuery.sizeOf(context).width;
    final isCompactViewport = BriskBreakpoints.isCompact(width);
    final minHeight = isCompactViewport
        ? BriskSpacing.minTouchTarget
        : (widget.compact ? BriskSpacing.minDesktopTarget : 40.0);

    Color fill;
    Color foreground;
    Color? restingBorder;

    switch (widget.variant) {
      case BriskButtonVariant.primary:
        fill = (_hovered || _pressed) ? c.brandPrimaryHover : c.brandPrimary;
        foreground = c.brandOnPrimary;
        restingBorder = null;
      case BriskButtonVariant.secondary:
        fill = (_hovered || _pressed) ? c.surfaceHover : c.surface2;
        foreground = c.textPrimary;
        restingBorder = c.borderStrong;
      case BriskButtonVariant.ghost:
        fill = (_hovered || _pressed) ? c.surfaceHover : Colors.transparent;
        foreground = (_hovered || _pressed) ? c.textPrimary : c.textSecondary;
        restingBorder = null;
      case BriskButtonVariant.destructive:
        fill = (_hovered || _pressed)
            ? Color.alphaBlend(const Color(0x1F000000), c.statusDanger)
            : c.statusDanger;
        foreground = c.brandOnPrimary;
        restingBorder = null;
    }

    final border = _focused
        ? Border.all(color: c.glacierAccent, width: 2.0)
        : (restingBorder != null
            ? Border.all(color: restingBorder, width: 1.0)
            : null);

    final content = Row(
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (widget.leadingIcon != null) ...[
          Icon(widget.leadingIcon, size: 17, color: foreground),
          const SizedBox(width: BriskSpacing.sp8),
        ],
        Flexible(
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: BriskType.labelStrong(
              isPersian: widget.isPersian,
              color: foreground,
            ),
          ),
        ),
      ],
    );

    final body = Opacity(
      opacity: _enabled ? 1.0 : 0.40,
      child: Container(
        constraints: BoxConstraints(
          minHeight: minHeight,
          minWidth: widget.expand ? double.infinity : 64,
        ),
        padding: EdgeInsets.symmetric(
          horizontal: widget.compact ? BriskSpacing.sp12 : BriskSpacing.sp16,
          vertical: BriskSpacing.sp8,
        ),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BriskRadius.sm,
          border: border,
        ),
        alignment: Alignment.center,
        child: content,
      ),
    );

    return Semantics(
      button: true,
      enabled: _enabled,
      label: widget.semanticsLabel ?? widget.label,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: _enabled,
        focusNode: widget.focusNode,
        mouseCursor:
            _enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: _enabled
            ? <Type, Action<Intent>>{
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    widget.onPressed?.call();
                    return null;
                  },
                ),
              }
            : const <Type, Action<Intent>>{},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          onTapDown: _enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: _enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: _enabled ? () => setState(() => _pressed = false) : null,
          child: body,
        ),
      ),
    );
  }
}

/// Accessible icon button enforcing `>= 44×44dp` on compact widths and
/// `>= 36×36px` on desktop, with `2px` `glacierAccent` keyboard focus ring.
class BriskIconButton extends StatefulWidget {
  const BriskIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
    this.backgroundColor,
    this.hoverColor,
    this.iconSize = 20,
    this.size,
    this.isActive = false,
    this.focusNode,
  });

  final Widget icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;
  final Color? backgroundColor;
  final Color? hoverColor;
  final double iconSize;
  final double? size;
  final bool isActive;
  final FocusNode? focusNode;

  @override
  State<BriskIconButton> createState() => _BriskIconButtonState();
}

class _BriskIconButtonState extends State<BriskIconButton> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  bool get _enabled => widget.onPressed != null;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final minSide = BriskBreakpoints.minTargetForWidth(viewportWidth);
    final side = (widget.size ?? minSide).clamp(minSide, 64.0);

    final bg = widget.isActive
        ? c.surfaceSelected
        : ((_hovered || _pressed)
            ? (widget.hoverColor ?? c.surfaceHover)
            : (widget.backgroundColor ?? Colors.transparent));

    final fg = widget.color ??
        (widget.isActive
            ? c.brandText
            : (_hovered ? c.textPrimary : c.textSecondary));

    final border = _focused
        ? Border.all(color: c.glacierAccent, width: 2.0)
        : (widget.isActive
            ? Border.all(color: c.borderSelected, width: 1.0)
            : null);

    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        enabled: _enabled,
        label: widget.tooltip,
        excludeSemantics: true,
        child: FocusableActionDetector(
          enabled: _enabled,
          focusNode: widget.focusNode,
          mouseCursor:
              _enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          onShowHoverHighlight: (v) => setState(() => _hovered = v),
          onShowFocusHighlight: (v) => setState(() => _focused = v),
          actions: _enabled
              ? <Type, Action<Intent>>{
                  ActivateIntent: CallbackAction<ActivateIntent>(
                    onInvoke: (_) {
                      widget.onPressed?.call();
                      return null;
                    },
                  ),
                }
              : const <Type, Action<Intent>>{},
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed,
            onTapDown: _enabled ? (_) => setState(() => _pressed = true) : null,
            onTapUp: _enabled ? (_) => setState(() => _pressed = false) : null,
            onTapCancel:
                _enabled ? () => setState(() => _pressed = false) : null,
            child: Opacity(
              opacity: _enabled ? 1.0 : 0.40,
              child: Container(
                width: side,
                height: side,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BriskRadius.sm,
                  border: border,
                ),
                alignment: Alignment.center,
                child: IconTheme.merge(
                  data: IconThemeData(color: fg, size: widget.iconSize),
                  child: widget.icon,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

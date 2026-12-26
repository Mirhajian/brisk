import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import 'brisk_icons.dart';
import 'motion.dart';

/// Compact frosted pill card previewing a mentioned user's avatar, display
/// name, and `@username` handle.
class MentionHoverCard extends StatefulWidget {
  const MentionHoverCard({
    super.key,
    required this.displayName,
    required this.username,
    this.avatarBytes,
    this.avatarLoader,
    this.avatarKey,
    this.avatarColor,
    this.isRtl = false,
    this.animate = true,
    this.onTap,
  });

  final String displayName;
  final String username;
  final Uint8List? avatarBytes;
  final Future<Uint8List?> Function()? avatarLoader;
  final String? avatarKey;
  final Color? avatarColor;
  final bool isRtl;
  final bool animate;
  final VoidCallback? onTap;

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
  State<MentionHoverCard> createState() => _MentionHoverCardState();
}

class _MentionHoverCardState extends State<MentionHoverCard> {
  bool _hovering = false;

  String get _initials {
    final clean = widget.displayName.trim();
    if (clean.isEmpty) {
      final handle = widget.username.trim().replaceFirst(RegExp(r'^@+'), '');
      if (handle.isEmpty) return '?';
      return String.fromCharCodes(handle.runes.take(2)).toUpperCase();
    }
    final parts = clean.split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      final a = String.fromCharCode(parts[0].runes.first);
      final b = String.fromCharCode(parts[1].runes.first);
      return '$a$b'.toUpperCase();
    }
    return String.fromCharCodes(clean.runes.take(2)).toUpperCase();
  }

  Color _resolvedAvatarColor() {
    if (widget.avatarColor != null) return widget.avatarColor!;
    final seed = widget.username.isNotEmpty
        ? widget.username
        : widget.displayName;
    final hash = seed.codeUnits.fold<int>(0, (acc, c) => acc * 31 + c);
    return MentionHoverCard
        ._paletteSwatches[hash.abs() % MentionHoverCard._paletteSwatches.length];
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryText = isDark ? Colors.white : const Color(0xFF141B22);
    final handle = widget.username.trim().replaceFirst(RegExp(r'^@+'), '');
    final hasHandle = handle.isNotEmpty;
    final borderColor = _hovering
        ? p.accent.withValues(alpha: isDark ? 0.45 : 0.40)
        : (isDark
            ? Colors.white.withValues(alpha: 0.14)
            : Colors.black.withValues(alpha: 0.10));

    final card = Directionality(
      textDirection: widget.isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: MouseRegion(
        cursor: widget.onTap != null
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: PressScale(
          enabled: widget.animate && widget.onTap != null,
          pressedScale: 0.96,
          onTap: widget.onTap,
          child: BriskGlassSurface(
            borderRadius: BorderRadius.circular(20),
            blurSigma: 20,
            borderColor: borderColor,
            borderWidth: 1.0,
            opacity: isDark ? 0.88 : 0.92,
            padding: const EdgeInsetsDirectional.fromSTEB(5, 4, 11, 4),
            shadows: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.14),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.05),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ],
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BriskAvatar(
                    initials: _initials,
                    color: _resolvedAvatarColor(),
                    size: 24,
                    fontSize: 9.5,
                    imageBytes: widget.avatarBytes,
                    imageLoader: widget.avatarLoader,
                    imageKey: widget.avatarKey,
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      widget.displayName.trim().isEmpty
                          ? (hasHandle ? '@$handle' : '')
                          : widget.displayName.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        height: 1.15,
                        color: primaryText,
                      ),
                    ),
                  ),
                  if (hasHandle) ...[
                    const SizedBox(width: 5),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Flexible(
                        fit: FlexFit.loose,
                        child: Text(
                          '(@$handle)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w400,
                            height: 1.15,
                            color: p.mutedText,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return Material(color: Colors.transparent, child: card);
  }
}

/// Wraps an inline `@mention` widget and reveals a delayed frosted
/// [MentionHoverCard] overlay popover while hovered.
class MentionHoverTarget extends StatefulWidget {
  const MentionHoverTarget({
    super.key,
    required this.child,
    required this.displayName,
    required this.username,
    this.avatarBytes,
    this.avatarLoader,
    this.avatarKey,
    this.avatarColor,
    this.isRtl = false,
    this.animate = true,
    this.showDelay = const Duration(milliseconds: 220),
    this.hideDelay = const Duration(milliseconds: 140),
    this.onTap,
  });

  final Widget child;
  final String displayName;
  final String username;
  final Uint8List? avatarBytes;
  final Future<Uint8List?> Function()? avatarLoader;
  final String? avatarKey;
  final Color? avatarColor;
  final bool isRtl;
  final bool animate;
  final Duration showDelay;
  final Duration hideDelay;
  final VoidCallback? onTap;

  @override
  State<MentionHoverTarget> createState() => _MentionHoverTargetState();
}

class _MentionHoverTargetState extends State<MentionHoverTarget>
    with SingleTickerProviderStateMixin {
  final LayerLink _layerLink = LayerLink();
  OverlayEntry? _entry;
  Timer? _showTimer;
  Timer? _hideTimer;
  bool _hoveringTarget = false;
  bool _hoveringCard = false;

  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: widget.animate ? const Duration(milliseconds: 160) : Duration.zero,
  );

  @override
  void didUpdateWidget(MentionHoverTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) {
      _anim.duration =
          widget.animate ? const Duration(milliseconds: 160) : Duration.zero;
    }
    _entry?.markNeedsBuild();
  }

  void _onTargetEnter() {
    _hoveringTarget = true;
    _hideTimer?.cancel();
    if (_entry != null) {
      _anim.forward();
      return;
    }
    _showTimer?.cancel();
    _showTimer = Timer(widget.showDelay, _showOverlay);
  }

  void _onTargetExit() {
    _hoveringTarget = false;
    _showTimer?.cancel();
    _scheduleHide();
  }

  void _onCardEnter() {
    _hoveringCard = true;
    _hideTimer?.cancel();
    if (_entry != null) {
      _anim.forward();
    }
  }

  void _onCardExit() {
    _hoveringCard = false;
    _scheduleHide();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(widget.hideDelay, () {
      if (!mounted || _hoveringTarget || _hoveringCard) return;
      _dismissOverlay();
    });
  }

  void _showOverlay() {
    if (!mounted || _entry != null) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    final box = context.findRenderObject() as RenderBox?;
    final globalTopLeft =
        box != null ? box.localToGlobal(Offset.zero) : const Offset(0, 120);
    final openBelow = globalTopLeft.dy < 58;

    final targetAnchor = widget.isRtl
        ? (openBelow ? Alignment.bottomRight : Alignment.topRight)
        : (openBelow ? Alignment.bottomLeft : Alignment.topLeft);
    final followerAnchor = widget.isRtl
        ? (openBelow ? Alignment.topRight : Alignment.bottomRight)
        : (openBelow ? Alignment.topLeft : Alignment.bottomLeft);
    final offset = Offset(0, openBelow ? 6 : -6);

    _entry = OverlayEntry(
      builder: (_) {
        final curved = CurvedAnimation(
          parent: _anim,
          curve: BriskCurves.snappy,
        );
        return Positioned(
          left: 0,
          top: 0,
          child: CompositedTransformFollower(
            link: _layerLink,
            showWhenUnlinked: false,
            targetAnchor: targetAnchor,
            followerAnchor: followerAnchor,
            offset: offset,
            child: MouseRegion(
              onEnter: (_) => _onCardEnter(),
              onExit: (_) => _onCardExit(),
              child: FadeTransition(
                opacity: _anim,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
                  alignment: followerAnchor,
                  child: MentionHoverCard(
                    displayName: widget.displayName,
                    username: widget.username,
                    avatarBytes: widget.avatarBytes,
                    avatarLoader: widget.avatarLoader,
                    avatarKey: widget.avatarKey,
                    avatarColor: widget.avatarColor,
                    isRtl: widget.isRtl,
                    animate: widget.animate,
                    onTap: widget.onTap == null
                        ? null
                        : () {
                            _removeEntryImmediate();
                            widget.onTap!();
                          },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );

    overlay.insert(_entry!);
    _anim.forward(from: 0);
  }

  void _dismissOverlay() {
    if (_entry == null) return;
    if (!widget.animate) {
      _removeEntryImmediate();
      return;
    }
    _anim.reverse().then((_) {
      if (!mounted || _hoveringTarget || _hoveringCard) return;
      _removeEntryImmediate();
    });
  }

  void _removeEntryImmediate() {
    _showTimer?.cancel();
    _hideTimer?.cancel();
    _entry?.remove();
    _entry = null;
  }

  @override
  void deactivate() {
    _removeEntryImmediate();
    super.deactivate();
  }

  @override
  void dispose() {
    _removeEntryImmediate();
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _layerLink,
      child: MouseRegion(
        onEnter: (_) => _onTargetEnter(),
        onExit: (_) => _onTargetExit(),
        child: widget.child,
      ),
    );
  }
}

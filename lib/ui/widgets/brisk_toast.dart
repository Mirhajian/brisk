import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/emoji/brisk_emoji.dart';
import '../design/design_system.dart';
import 'motion.dart';

enum BriskToastKind { info, success, warning, error }

/// Crisp zero-blur toast notification banner for Brisk (`DESIGN.md` Phase 2C).
///
/// Solid `elevated` surface with semantic `1px` border, hover-to-pause timer,
/// optional action button, and RTL support.
class BriskToast {
  BriskToast._();

  static OverlayEntry? _activeEntry;
  static Timer? _dismissTimer;

  static void dismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    _activeEntry?.remove();
    _activeEntry = null;
  }

  static void show(
    BuildContext context, {
    required String message,
    BriskToastKind kind = BriskToastKind.info,
    Duration duration = const Duration(milliseconds: 2800),
    String? actionLabel,
    VoidCallback? onAction,
    bool top = false,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.showSnackBar(SnackBar(content: BriskEmojiText(message)));
      return;
    }

    dismiss();
    final callerDisableAnimations = MediaQuery.disableAnimationsOf(context);

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) => _BriskToastOverlay(
        message: message,
        kind: kind,
        duration: duration,
        actionLabel: actionLabel,
        onAction: onAction,
        top: top,
        callerDisableAnimations: callerDisableAnimations,
        onClose: () {
          if (_activeEntry == entry) {
            dismiss();
          }
        },
      ),
    );

    _activeEntry = entry;
    overlay.insert(entry);
  }
}

class _BriskToastOverlay extends StatefulWidget {
  const _BriskToastOverlay({
    required this.message,
    required this.kind,
    required this.duration,
    required this.top,
    required this.onClose,
    this.callerDisableAnimations = false,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final BriskToastKind kind;
  final Duration duration;
  final bool top;
  final VoidCallback onClose;
  final bool callerDisableAnimations;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  State<_BriskToastOverlay> createState() => _BriskToastOverlayState();
}

class _BriskToastOverlayState extends State<_BriskToastOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;
  Timer? _timer;
  bool _hovering = false;
  bool _didStartEntrance = false;
  bool _motionEnabled = true;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      reverseDuration: const Duration(milliseconds: 140),
    );
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    _slide = Tween<Offset>(
      begin: Offset(0, widget.top ? -0.25 : 0.25),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic));
    _scheduleDismiss();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motionEnabled = BriskMotion.isEnabled(
      context,
      settingEnabled: !widget.callerDisableAnimations,
    );
    if (!_motionEnabled) {
      _ctrl.duration = Duration.zero;
      _ctrl.reverseDuration = Duration.zero;
      _ctrl.value = 1.0;
      _didStartEntrance = true;
    } else if (!_didStartEntrance) {
      _didStartEntrance = true;
      _ctrl.forward();
    }
  }

  void _scheduleDismiss() {
    _timer?.cancel();
    _timer = Timer(widget.duration, () {
      if (!mounted || _hovering) return;
      _animateOut();
    });
  }

  Future<void> _animateOut() async {
    _timer?.cancel();
    if (!mounted) return;
    if (!_motionEnabled) {
      widget.onClose();
      return;
    }
    await _ctrl.reverse();
    if (mounted) widget.onClose();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final isRtl = Directionality.of(context) == TextDirection.rtl;

    final (IconData icon, Color fg, Color badgeBg, Color borderCol) =
        switch (widget.kind) {
      BriskToastKind.success => (
          LucideIcons.circleCheck,
          c.statusOnline,
          c.statusOnline.withValues(alpha: c.isDark ? 0.16 : 0.12),
          c.statusOnline.withValues(alpha: c.isDark ? 0.42 : 0.36),
        ),
      BriskToastKind.warning => (
          LucideIcons.triangleAlert,
          c.statusWarning,
          c.statusWarningSubtle,
          c.statusWarningBorder,
        ),
      BriskToastKind.error => (
          LucideIcons.circleAlert,
          c.statusDangerText,
          c.statusDangerSubtle,
          c.statusDangerBorder,
        ),
      BriskToastKind.info => (
          LucideIcons.info,
          c.glacierAccent,
          c.glacierSubtle,
          c.borderStrong,
        ),
    };

    return Positioned(
      top: widget.top ? 46 : null,
      bottom: widget.top ? null : 28,
      left: 20,
      right: 20,
      child: Center(
        child: MouseRegion(
          onEnter: (_) {
            _hovering = true;
            _timer?.cancel();
          },
          onExit: (_) {
            _hovering = false;
            _scheduleDismiss();
          },
          child: FadeTransition(
            opacity: _fade,
            child: SlideTransition(
              position: _slide,
              child: Material(
                color: Colors.transparent,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                    decoration: BoxDecoration(
                      color: c.elevated,
                      borderRadius: BriskRadius.md,
                      border: Border.all(color: borderCol, width: 1.0),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            borderRadius: BriskRadius.sm,
                            color: badgeBg,
                          ),
                          child: Icon(icon, size: 15, color: fg),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: BriskEmojiText(
                            widget.message,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: BriskType.bodyCompact(
                              isPersian: isRtl,
                              color: c.textPrimary,
                              weight: FontWeight.w500,
                            ),
                          ),
                        ),
                        if (widget.actionLabel != null &&
                            widget.onAction != null) ...[
                          const SizedBox(width: 8),
                          BriskButton(
                            label: widget.actionLabel!,
                            variant: BriskButtonVariant.ghost,
                            compact: true,
                            isPersian: isRtl,
                            onPressed: () {
                              widget.onAction?.call();
                              _animateOut();
                            },
                          ),
                        ],
                        const SizedBox(width: 4),
                        InkWell(
                          borderRadius: BriskRadius.sm,
                          onTap: _animateOut,
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Icon(
                              LucideIcons.x,
                              size: 14,
                              color: c.textMuted,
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
        ),
      ),
    );
  }
}

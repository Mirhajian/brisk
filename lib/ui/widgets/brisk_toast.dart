import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

enum BriskToastKind { info, success, warning, error }

/// Sleek frosted glass floating toast notification for Brisk.
///
/// Replaces plain grey Material SnackBars with an animated top-center or
/// bottom-center translucent pill with semantic icon, subtle glow border,
/// hover-to-pause timer, and optional action button.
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
      messenger?.showSnackBar(SnackBar(content: Text(message)));
      return;
    }

    dismiss();

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) => _BriskToastOverlay(
        message: message,
        kind: kind,
        duration: duration,
        actionLabel: actionLabel,
        onAction: onAction,
        top: top,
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
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final BriskToastKind kind;
  final Duration duration;
  final bool top;
  final VoidCallback onClose;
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

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      reverseDuration: const Duration(milliseconds: 180),
    );
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    _slide = Tween<Offset>(
      begin: Offset(0, widget.top ? -0.35 : 0.35),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutBack));
    _ctrl.forward();
    _scheduleDismiss();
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final (IconData icon, Color tint) = switch (widget.kind) {
      BriskToastKind.success => (Icons.check_circle_rounded, const Color(0xFF34C759)),
      BriskToastKind.warning => (Icons.warning_amber_rounded, const Color(0xFFF5A623)),
      BriskToastKind.error => (Icons.error_outline_rounded, const Color(0xFFFF5F6D)),
      BriskToastKind.info => (Icons.info_rounded, const Color(0xFF3898EC)),
    };

    final bg = isDark
        ? const Color(0xD8151D26)
        : const Color(0xECFFFFFF);
    final borderCol = tint.withValues(alpha: isDark ? 0.32 : 0.28);
    final fg = isDark ? const Color(0xFFF2F6FA) : const Color(0xFF141C24);

    return Positioned(
      top: widget.top ? 40 : null,
      bottom: widget.top ? null : 28,
      left: 24,
      right: 24,
      child: IgnorePointer(
        ignoring: false,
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
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(12, 9, 14, 9),
                          decoration: BoxDecoration(
                            color: bg,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: borderCol, width: 1.0),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.14),
                                blurRadius: 24,
                                offset: const Offset(0, 8),
                              ),
                              BoxShadow(
                                color: tint.withValues(alpha: isDark ? 0.14 : 0.08),
                                blurRadius: 14,
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 26,
                                height: 26,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: tint.withValues(alpha: 0.16),
                                ),
                                child: Icon(icon, size: 15.5, color: tint),
                              ),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(
                                  widget.message,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: fg,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    height: 1.25,
                                  ),
                                ),
                              ),
                              if (widget.actionLabel != null && widget.onAction != null) ...[
                                const SizedBox(width: 10),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    foregroundColor: tint,
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                  onPressed: () {
                                    widget.onAction?.call();
                                    _animateOut();
                                  },
                                  child: Text(
                                    widget.actionLabel!,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(width: 2),
                              InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: _animateOut,
                                child: Padding(
                                  padding: const EdgeInsets.all(3),
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: 14,
                                    color: fg.withValues(alpha: 0.55),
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
          ),
        ),
      ),
    );
  }
}

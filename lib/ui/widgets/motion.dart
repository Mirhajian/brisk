import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../design/design_system.dart';
import 'brisk_icons.dart';

/// Shared motion durations for Brisk.
abstract final class BriskDurations {
  static const Duration fast = Duration(milliseconds: 120);
  static const Duration switchRoom = Duration(milliseconds: 150);
  static const Duration arrival = Duration(milliseconds: 160);
  static const Duration reaction = Duration(milliseconds: 140);
  static const Duration normal = Duration(milliseconds: 200);
  static const Duration panel = Duration(milliseconds: 240);
  static const Duration spring = Duration(milliseconds: 280);
  static const Duration jump = Duration(milliseconds: 650);
}

/// Shared motion curves for Brisk.
abstract final class BriskCurves {
  static const Curve easeOut = Curves.easeOutCubic;
  static const Curve snappy = Curves.easeOutQuart;
  static const Curve spring = Curves.easeOutBack;
  static const Curve emphasized = Cubic(0.2, 0.0, 0.0, 1.0);
}

/// Unified motion gating helpers for Brisk.
abstract final class BriskMotion {
  /// Returns `true` only when system reduced-motion is off AND
  /// [settingEnabled] is `true`.
  static bool isEnabled(
    BuildContext context, {
    bool settingEnabled = true,
  }) =>
      settingEnabled && !MediaQuery.disableAnimationsOf(context);
}

/// Subtle slide-up and fade-in entrance for timeline message bubbles.
///
/// Uses only [Transform] and [Opacity] inside [TweenAnimationBuilder] so the
/// child subtree is built once and no extra compositor layers are pinned.
class BubbleEntrance extends StatelessWidget {
  const BubbleEntrance({
    super.key,
    required this.child,
    this.enabled = true,
    this.isOwn = false,
  });

  final Widget child;
  final bool enabled;
  final bool isOwn;

  @override
  Widget build(BuildContext context) {
    if (!BriskMotion.isEnabled(context, settingEnabled: enabled)) return child;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: BriskDurations.arrival,
      curve: BriskCurves.easeOut,
      child: child,
      builder: (context, t, builtChild) {
        final dx = (isOwn ? 2.0 : -2.0) * (1.0 - t);
        final dy = 10.0 * (1.0 - t);
        return Transform.translate(
          offset: Offset(dx, dy),
          child: Opacity(
            opacity: t.clamp(0.0, 1.0),
            child: builtChild,
          ),
        );
      },
    );
  }
}

/// Crisp scale settle (`0.88 -> 1.0`) when a static-glyph reaction pill
/// appears or updates.
///
/// Change [trigger] (or the widget's key) to replay the settle on count updates.
class ReactionPop extends StatelessWidget {
  const ReactionPop({
    super.key,
    required this.child,
    this.enabled = true,
    this.trigger,
  });

  final Widget child;
  final bool enabled;
  final Object? trigger;

  @override
  Widget build(BuildContext context) {
    if (!BriskMotion.isEnabled(context, settingEnabled: enabled)) return child;

    return TweenAnimationBuilder<double>(
      key: trigger == null ? null : ValueKey(trigger),
      tween: Tween<double>(begin: 0.88, end: 1.0),
      duration: BriskDurations.reaction,
      curve: BriskCurves.easeOut,
      child: child,
      builder: (context, scale, builtChild) => Transform.scale(
        scale: scale,
        child: builtChild,
      ),
    );
  }
}

/// Tactile desktop click/press spring (`0.94` pressed, `1.0` released).
class PressScale extends StatefulWidget {
  const PressScale({
    super.key,
    required this.child,
    this.onTap,
    this.enabled = true,
    this.pressedScale = 0.94,
    this.cursor = SystemMouseCursors.click,
    this.behavior = HitTestBehavior.opaque,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool enabled;
  final double pressedScale;
  final MouseCursor cursor;
  final HitTestBehavior behavior;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final motionEnabled = BriskMotion.isEnabled(
      context,
      settingEnabled: widget.enabled,
    );
    final active = motionEnabled && _pressed;
    final duration = !motionEnabled
        ? Duration.zero
        : (_pressed ? const Duration(milliseconds: 90) : BriskDurations.fast);

    Widget content = AnimatedScale(
      scale: active ? widget.pressedScale : 1.0,
      duration: duration,
      curve: _pressed ? BriskCurves.snappy : BriskCurves.spring,
      child: widget.child,
    );

    content = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: content,
    );

    if (widget.onTap != null) {
      content = MouseRegion(
        cursor: widget.cursor,
        child: GestureDetector(
          behavior: widget.behavior,
          onTap: widget.onTap,
          child: content,
        ),
      );
    }

    return content;
  }
}

/// Floating circular scroll-to-latest button with an animated unread badge.
class ScrollToBottomFab extends StatelessWidget {
  const ScrollToBottomFab({
    super.key,
    required this.visible,
    required this.onTap,
    this.unreadCount = 0,
    this.enabled = true,
    this.backgroundColor,
    this.iconColor,
    this.borderColor,
    this.badgeColor,
    this.size = 40,
  });

  final bool visible;
  final VoidCallback onTap;
  final int unreadCount;
  final bool enabled;
  final Color? backgroundColor;
  final Color? iconColor;
  final Color? borderColor;
  final Color? badgeColor;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bg = backgroundColor ??
        theme.popupMenuTheme.color ??
        (isDark ? const Color(0xFF1F2D3B) : Colors.white);
    final fg = iconColor ??
        (isDark ? const Color(0xFFDCE6F0) : const Color(0xFF3E4C59));
    final border = borderColor ?? theme.dividerColor;
    final motionEnabled = BriskMotion.isEnabled(
      context,
      settingEnabled: enabled,
    );
    final duration = motionEnabled ? BriskDurations.normal : Duration.zero;
    final curve = visible ? BriskCurves.spring : BriskCurves.easeOut;

    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedSlide(
        offset: visible ? Offset.zero : const Offset(0, 0.35),
        duration: duration,
        curve: curve,
        child: AnimatedScale(
          scale: visible ? 1.0 : 0.85,
          duration: duration,
          curve: curve,
          child: AnimatedOpacity(
            opacity: visible ? 1.0 : 0.0,
            duration: motionEnabled ? BriskDurations.fast : Duration.zero,
            curve: BriskCurves.easeOut,
            child: Semantics(
              button: true,
              label: 'Scroll to latest messages',
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  PressScale(
                    enabled: motionEnabled,
                    onTap: onTap,
                    child: Container(
                      width: size,
                      height: size,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: bg,
                        border: Border.all(color: border, width: 1.0),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.14),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.06),
                            blurRadius: 3,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                      alignment: Alignment.center,
                      child: CustomPaint(
                        size: Size.square(size * 0.42),
                        painter: _ChevronDownPainter(color: fg),
                      ),
                    ),
                  ),
                  Positioned(
                    top: -10,
                    child: BriskUnreadBadge(
                      count: unreadCount,
                      color: badgeColor,
                      animate: motionEnabled,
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

class _ChevronDownPainter extends CustomPainter {
  const _ChevronDownPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final path = Path()
      ..moveTo(w * 0.18, h * 0.36)
      ..lineTo(w * 0.50, h * 0.68)
      ..lineTo(w * 0.82, h * 0.36);

    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = (size.shortestSide * 0.115).clamp(1.5, 2.4)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_ChevronDownPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Animates a side panel's width and opacity cleanly without child overflow.
class SmoothWidthPanel extends StatelessWidget {
  const SmoothWidthPanel({
    super.key,
    required this.isOpen,
    required this.targetWidth,
    required this.child,
    this.enabled = true,
  });

  final bool isOpen;
  final double targetWidth;
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final motionEnabled = BriskMotion.isEnabled(
      context,
      settingEnabled: enabled,
    );
    if (!motionEnabled) {
      if (!isOpen) return const SizedBox.shrink();
      return SizedBox(width: targetWidth, child: child);
    }

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: isOpen ? 1.0 : 0.0),
      duration: BriskDurations.panel,
      curve: BriskCurves.emphasized,
      child: child,
      builder: (context, t, builtChild) {
        final width = targetWidth * t;
        if (width <= 0.5 && !isOpen) return const SizedBox.shrink();

        final opacity = (t / 0.85).clamp(0.0, 1.0);
        return ExcludeFocus(
          excluding: !isOpen,
          child: IgnorePointer(
            ignoring: !isOpen,
            child: ClipRect(
              child: SizedBox(
                width: width,
                child: OverflowBox(
                  alignment: AlignmentDirectional.centerStart,
                  minWidth: targetWidth,
                  maxWidth: targetWidth,
                  child: Opacity(
                    opacity: opacity,
                    child: builtChild,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Solid elevated surface (`DESIGN.md` Phase 2C).
///
/// Historically rendered a frosted `BackdropFilter` blur; now intentionally
/// renders a crisp, zero-blur, zero-glow tonal surface so popovers, dialogs,
/// and cards stay fast on low-end Android and match approved Brisk chrome.
class BriskGlassSurface extends StatelessWidget {
  const BriskGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.blurSigma = 0.0,
    this.tint,
    this.opacity,
    this.borderColor,
    this.borderWidth = 1.0,
    this.padding,
    this.shadows,
    this.showSpecularHighlight = false,
    this.enableBlur = false,
  });

  final Widget child;
  final BorderRadiusGeometry borderRadius;
  final double blurSigma;
  final Color? tint;
  final double? opacity;
  final Color? borderColor;
  final double borderWidth;
  final EdgeInsetsGeometry? padding;
  final List<BoxShadow>? shadows;
  final bool showSpecularHighlight;
  final bool enableBlur;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final resolvedRadius = borderRadius.resolve(Directionality.of(context));
    final surfaceColor = tint ?? c.elevated;
    final rimColor = borderColor ?? c.borderSubtle;
    final effectiveShadows = shadows ?? const <BoxShadow>[];

    Widget content =
        padding != null ? Padding(padding: padding!, child: child) : child;

    content = Container(
      decoration: BoxDecoration(
        color: surfaceColor,
        borderRadius: resolvedRadius,
        border: borderWidth > 0
            ? Border.all(color: rimColor, width: borderWidth)
            : null,
        boxShadow: effectiveShadows.isNotEmpty ? effectiveShadows : null,
      ),
      child: ClipRRect(
        borderRadius: resolvedRadius,
        child: content,
      ),
    );

    return content;
  }
}

/// Calm expanding breathing halo for live calls, active indicators, or ringing
/// buttons. Stops ticking completely when inactive or reduced-motion is set.
class BriskPulseHalo extends StatefulWidget {
  const BriskPulseHalo({
    super.key,
    required this.child,
    this.color = const Color(0xFF2EA67D),
    this.active = true,
    this.animate = true,
    this.radiusSpread = 10.0,
    this.duration = const Duration(milliseconds: 1850),
    this.rings = 2,
    this.shape = BoxShape.circle,
    this.borderRadius,
    this.maxOpacity = 0.34,
    this.strokeWidth = 1.25,
  });

  final Widget child;
  final Color color;
  final bool active;
  final bool animate;
  final double radiusSpread;
  final Duration duration;
  final int rings;
  final BoxShape shape;
  final BorderRadius? borderRadius;
  final double maxOpacity;
  final double strokeWidth;

  @override
  State<BriskPulseHalo> createState() => _BriskPulseHaloState();
}

class _BriskPulseHaloState extends State<BriskPulseHalo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );

  bool _shouldAnimate(BuildContext context) =>
      widget.active &&
      BriskMotion.isEnabled(context, settingEnabled: widget.animate);

  void _syncAnimation() {
    if (_shouldAnimate(context)) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      _controller.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(BriskPulseHalo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _controller.duration = widget.duration;
    }
    _syncAnimation();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return widget.child;
    final effectiveAnimate = BriskMotion.isEnabled(
      context,
      settingEnabled: widget.animate,
    );

    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _PulseHaloPainter(
                  animation: _controller,
                  color: widget.color,
                  animate: effectiveAnimate,
                  radiusSpread: widget.radiusSpread,
                  rings: widget.rings.clamp(1, 3),
                  shape: widget.shape,
                  borderRadius: widget.borderRadius,
                  maxOpacity: widget.maxOpacity,
                  strokeWidth: widget.strokeWidth,
                ),
              ),
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _PulseHaloPainter extends CustomPainter {
  _PulseHaloPainter({
    required this.animation,
    required this.color,
    required this.animate,
    required this.radiusSpread,
    required this.rings,
    required this.shape,
    required this.borderRadius,
    required this.maxOpacity,
    required this.strokeWidth,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final Color color;
  final bool animate;
  final double radiusSpread;
  final int rings;
  final BoxShape shape;
  final BorderRadius? borderRadius;
  final double maxOpacity;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final baseRect = Offset.zero & size;

    if (!animate) {
      final staticSpread = radiusSpread * 0.45;
      final fillPaint = Paint()
        ..color = color.withValues(alpha: color.a * maxOpacity * 0.28)
        ..style = PaintingStyle.fill;
      final ringPaint = Paint()
        ..color = color.withValues(alpha: color.a * maxOpacity * 0.62)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth;

      if (shape == BoxShape.circle) {
        final r = size.shortestSide * 0.5 + staticSpread;
        canvas.drawCircle(center, r, fillPaint);
        canvas.drawCircle(center, r, ringPaint);
      } else {
        final baseBr = borderRadius ?? BorderRadius.circular(12);
        final rrect = baseBr.toRRect(baseRect).inflate(staticSpread);
        canvas.drawRRect(rrect, fillPaint);
        canvas.drawRRect(rrect, ringPaint);
      }
      return;
    }

    final t = animation.value;
    for (var i = 0; i < rings; i++) {
      final phase = (t + i / rings) % 1.0;
      final eased = Curves.easeOutCubic.transform(phase);
      final fadeIn = phase < 0.14 ? (phase / 0.14) : 1.0;
      final alpha = (1.0 - eased) * fadeIn * maxOpacity;
      if (alpha <= 0.004) continue;

      final spread = radiusSpread * eased;
      final fillPaint = Paint()
        ..color = color.withValues(alpha: color.a * alpha * 0.30)
        ..style = PaintingStyle.fill;
      final strokePaint = Paint()
        ..color = color.withValues(alpha: color.a * alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth * (1.0 - 0.25 * eased);

      if (shape == BoxShape.circle) {
        final radius = size.shortestSide * 0.5 + spread;
        canvas.drawCircle(center, radius, fillPaint);
        canvas.drawCircle(center, radius, strokePaint);
      } else {
        final baseBr = borderRadius ?? BorderRadius.circular(12);
        final rrect = baseBr.toRRect(baseRect).inflate(spread);
        canvas.drawRRect(rrect, fillPaint);
        canvas.drawRRect(rrect, strokePaint);
      }
    }
  }

  @override
  bool shouldRepaint(_PulseHaloPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.animate != animate ||
      oldDelegate.radiusSpread != radiusSpread ||
      oldDelegate.rings != rings ||
      oldDelegate.shape != shape ||
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.maxOpacity != maxOpacity ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// Gentle spring slide + scale + fade entrance for cards, rows, and panels.
///
/// Builds [child] once and drives only compositor transforms and opacity.
class BriskSpringAppear extends StatefulWidget {
  const BriskSpringAppear({
    super.key,
    required this.child,
    this.enabled = true,
    this.delay = Duration.zero,
    this.duration = BriskDurations.spring,
    this.offset = const Offset(0, 10),
    this.initialScale = 0.955,
    this.alignment = Alignment.center,
    this.curve = const Cubic(0.22, 1.08, 0.36, 1.0),
    this.animateOpacity = true,
  });

  final Widget child;
  final bool enabled;
  final Duration delay;
  final Duration duration;
  final Offset offset;
  final double initialScale;
  final AlignmentGeometry alignment;
  final Curve curve;
  final bool animateOpacity;

  @override
  State<BriskSpringAppear> createState() => _BriskSpringAppearState();
}

class _BriskSpringAppearState extends State<BriskSpringAppear>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  Timer? _delayTimer;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final effectiveEnabled = BriskMotion.isEnabled(
      context,
      settingEnabled: widget.enabled,
    );
    if (!effectiveEnabled) {
      _delayTimer?.cancel();
      _delayTimer = null;
      _controller.value = 1.0;
      _started = true;
      return;
    }
    if (!_started) {
      _started = true;
      if (widget.delay <= Duration.zero) {
        _controller.forward();
      } else {
        _delayTimer = Timer(widget.delay, () {
          if (mounted &&
              BriskMotion.isEnabled(context, settingEnabled: widget.enabled)) {
            _controller.forward();
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(BriskSpringAppear oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _controller.duration = widget.duration;
    }
    if (!BriskMotion.isEnabled(context, settingEnabled: widget.enabled)) {
      _delayTimer?.cancel();
      _delayTimer = null;
      _controller.value = 1.0;
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!BriskMotion.isEnabled(context, settingEnabled: widget.enabled)) {
      return widget.child;
    }

    return ListenableBuilder(
      listenable: _controller,
      child: widget.child,
      builder: (context, builtChild) {
        final raw = _controller.value;
        final springT = widget.curve.transform(raw);
        final opacityT = Curves.easeOutCubic.transform(raw).clamp(0.0, 1.0);
        final translate = Offset(
          widget.offset.dx * (1.0 - springT),
          widget.offset.dy * (1.0 - springT),
        );
        final scale = widget.initialScale + (1.0 - widget.initialScale) * springT;

        Widget result = Transform.translate(
          offset: translate,
          child: Transform.scale(
            scale: scale,
            alignment: widget.alignment,
            child: builtChild,
          ),
        );

        if (widget.animateOpacity) {
          result = Opacity(
            opacity: opacityT,
            child: result,
          );
        }

        return result;
      },
    );
  }
}

/// Single calm tonal accent pulse (`650ms`: in `120ms`, hold `180ms`, out
/// `350ms`) used when jumping to a message from a pin banner, tag, reply quote,
/// or search result.
///
/// Zero blur, zero glow, zero `saveLayer`. Under reduced motion, renders a
/// static subtle accent border while [highlighted] is `true`.
class BriskJumpHighlight extends StatefulWidget {
  const BriskJumpHighlight({
    super.key,
    required this.child,
    required this.highlighted,
    this.enabled = true,
    this.pulseKey,
    this.color,
    this.borderColor,
    this.borderRadius = BriskRadius.md,
  });

  final Widget child;
  final bool highlighted;
  final bool enabled;
  final Object? pulseKey;
  final Color? color;
  final Color? borderColor;
  final BorderRadiusGeometry borderRadius;

  @override
  State<BriskJumpHighlight> createState() => _BriskJumpHighlightState();
}

class _BriskJumpHighlightState extends State<BriskJumpHighlight>
    with SingleTickerProviderStateMixin {
  static const double _inEnd = 120.0 / 650.0;
  static const double _holdEnd = 300.0 / 650.0;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: BriskDurations.jump,
  );
  bool _motionEnabled = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextEnabled = BriskMotion.isEnabled(
      context,
      settingEnabled: widget.enabled,
    );
    final changed = nextEnabled != _motionEnabled;
    _motionEnabled = nextEnabled;
    if (!_motionEnabled) {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      _controller.value = 0.0;
    } else if (changed && widget.highlighted) {
      _controller.forward(from: 0.0);
    } else if (widget.highlighted &&
        _controller.status == AnimationStatus.dismissed) {
      _controller.forward(from: 0.0);
    }
  }

  @override
  void didUpdateWidget(covariant BriskJumpHighlight oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextEnabled = BriskMotion.isEnabled(
      context,
      settingEnabled: widget.enabled,
    );
    _motionEnabled = nextEnabled;
    if (!nextEnabled) {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      _controller.value = 0.0;
      return;
    }
    final shouldTrigger = (widget.highlighted && !oldWidget.highlighted) ||
        (widget.highlighted && widget.pulseKey != oldWidget.pulseKey);
    if (shouldTrigger) {
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double _opacityFor(double t) {
    if (t <= 0.0 || t >= 1.0) return 0.0;
    if (t < _inEnd) {
      return Curves.easeOutCubic.transform(t / _inEnd);
    }
    if (t < _holdEnd) {
      return 1.0;
    }
    final outProgress = (t - _holdEnd) / (1.0 - _holdEnd);
    return 1.0 - Curves.easeOutCubic.transform(outProgress);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final motionEnabled = BriskMotion.isEnabled(
      context,
      settingEnabled: widget.enabled,
    );
    final fillColor = widget.color ?? c.brandSubtle;
    final strokeColor =
        widget.borderColor ?? c.brandPrimary.withValues(alpha: 0.55);

    if (!motionEnabled) {
      if (!widget.highlighted) return widget.child;
      return Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: widget.borderRadius,
                  border: Border.all(color: strokeColor, width: 1.5),
                ),
              ),
            ),
          ),
          widget.child,
        ],
      );
    }

    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, overlay) {
                final alpha = _opacityFor(_controller.value);
                if (alpha <= 0.001) return const SizedBox.shrink();
                return Opacity(opacity: alpha, child: overlay);
              },
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: fillColor,
                  borderRadius: widget.borderRadius,
                  border: Border.all(
                    color: strokeColor.withValues(alpha: strokeColor.a * 0.65),
                    width: 1.0,
                  ),
                ),
              ),
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

/// Animated three-dot typing indicator that falls back to static
/// [BriskTypingDots] under OS Reduce Motion or when [animationsEnabled] is false.
class BriskAnimatedTypingDots extends StatefulWidget {
  const BriskAnimatedTypingDots({
    super.key,
    required this.color,
    this.animationsEnabled = true,
  });

  final Color color;
  final bool animationsEnabled;

  @override
  State<BriskAnimatedTypingDots> createState() =>
      _BriskAnimatedTypingDotsState();
}

class _BriskAnimatedTypingDotsState extends State<BriskAnimatedTypingDots>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  void _sync(bool animate) {
    if (animate) {
      _controller ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1100),
      )..repeat();
      if (!_controller!.isAnimating) {
        _controller!.repeat();
      }
    } else {
      _controller?.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync(
      BriskMotion.isEnabled(
        context,
        settingEnabled: widget.animationsEnabled,
      ),
    );
  }

  @override
  void didUpdateWidget(covariant BriskAnimatedTypingDots oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync(
      BriskMotion.isEnabled(
        context,
        settingEnabled: widget.animationsEnabled,
      ),
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animate = BriskMotion.isEnabled(
      context,
      settingEnabled: widget.animationsEnabled,
    );
    final ctrl = _controller;
    if (!animate || ctrl == null) {
      return BriskTypingDots(
        color: widget.color,
        dotSize: 4.0,
        spacing: 2.5,
      );
    }
    return AnimatedBuilder(
      animation: ctrl,
      builder: (_, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List<Widget>.generate(3, (i) {
            final phase = ((ctrl.value - i * 0.18) % 1.0 + 1.0) % 1.0;
            final wave = math.sin(phase * math.pi * 2);
            final dy = -2.2 * math.max(0.0, wave);
            final alpha = 0.45 + 0.55 * math.max(0.0, wave);
            return Padding(
              padding: EdgeInsets.only(right: i == 2 ? 0 : 3.0),
              child: Transform.translate(
                offset: Offset(0, dy),
                child: Container(
                  width: 4.5,
                  height: 4.5,
                  decoration: BoxDecoration(
                    color: widget.color.withValues(alpha: alpha),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            );
          }),
        );
      },
    );
  }
}

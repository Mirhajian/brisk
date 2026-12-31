import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../widgets/motion.dart';

/// Original spring physics definitions for Brisk mobile interactions.
abstract final class MobileSprings {
  /// Crisp response for small controls, badges, and press feedback.
  static const SpringDescription snappy = SpringDescription(
    mass: 1.0,
    stiffness: 560.0,
    damping: 34.0,
  );

  /// Balanced spring for gesture-driven surfaces such as edge-swipe navigation.
  static const SpringDescription interactive = SpringDescription(
    mass: 1.0,
    stiffness: 420.0,
    damping: 35.0,
  );

  /// Soft settling spring for larger sheets and floating overlays.
  static const SpringDescription gentle = SpringDescription(
    mass: 1.0,
    stiffness: 300.0,
    damping: 30.0,
  );

  /// Focused spring tuning for the sliding bottom tab indicator pill.
  static const SpringDescription tabPill = SpringDescription(
    mass: 1.0,
    stiffness: 500.0,
    damping: 35.0,
  );
}

/// Shared easing curves for Brisk mobile transitions.
///
/// All curves stay strictly inside `[0.0, 1.0]` so they are safe for opacity,
/// color, blur, and alignment interpolations alike.
abstract final class MobileCurves {
  static const Curve springOut = Cubic(0.16, 1.0, 0.30, 1.0);
  static const Curve sheetIn = Cubic(0.22, 1.0, 0.36, 1.0);
  static const Curve edgeBack = Cubic(0.25, 0.90, 0.30, 1.0);
  static const Curve decelerate = Cubic(0.0, 0.0, 0.20, 1.0);
}

/// Standard duration tokens for Brisk mobile motion.
abstract final class MobileDurations {
  static const Duration micro = Duration(milliseconds: 100);
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration normal = Duration(milliseconds: 230);
  static const Duration sheet = Duration(milliseconds: 260);
}

/// Safe wrappers around [HapticFeedback] that degrade quietly on platforms
/// without haptic hardware or in headless tests.
abstract final class MobileHaptics {
  static Future<void> tap() async {
    try {
      await HapticFeedback.lightImpact();
    } catch (_) {
      // Ignore unsupported platform channels.
    }
  }

  static Future<void> selection() async {
    try {
      await HapticFeedback.selectionClick();
    } catch (_) {
      // Ignore unsupported platform channels.
    }
  }

  static Future<void> replyTick() async {
    try {
      await HapticFeedback.mediumImpact();
    } catch (_) {
      // Ignore unsupported platform channels.
    }
  }

  static Future<void> menuOpen() async {
    try {
      await HapticFeedback.mediumImpact();
    } catch (_) {
      // Ignore unsupported platform channels.
    }
  }

  static Future<void> impact() async {
    try {
      await HapticFeedback.heavyImpact();
    } catch (_) {
      // Ignore unsupported platform channels.
    }
  }
}

/// Damped spring curve used for snap-back motion where a subtle natural
/// settle is desirable.
class _DampedReplySnapCurve extends Curve {
  const _DampedReplySnapCurve();

  @override
  double transformInternal(double t) {
    final decay = math.exp(-7.2 * t);
    final oscillation = math.cos(5.4 * t);
    return 1.0 - decay * oscillation;
  }
}

/// Interactive leading-edge swipe-to-go-back container for mobile screens.
///
/// Tracks horizontal drags starting within `32px` of the leading edge (`left`
/// in LTR, `right` in RTL), translating the child with a soft leading-edge
/// shadow and backdrop dim. Releasing past `34%` progress or with a fling
/// velocity greater than `520 px/s` completes the pop transition and triggers
/// [onBack] with a light haptic tap; otherwise the view springs smoothly back.
class MobileEdgeSwipeBack extends StatefulWidget {
  const MobileEdgeSwipeBack({
    super.key,
    required this.child,
    required this.onBack,
    this.isRtl = false,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback onBack;
  final bool isRtl;
  final bool enabled;

  @override
  State<MobileEdgeSwipeBack> createState() => _MobileEdgeSwipeBackState();
}

class _MobileEdgeSwipeBackState extends State<MobileEdgeSwipeBack>
    with SingleTickerProviderStateMixin {
  static const double _kEdgeHitWidth = 32.0;
  static const double _kCommitProgress = 0.34;
  static const double _kFlingVelocityThreshold = 520.0;
  static const BoxShadow _kLtrEdgeShadow = BoxShadow(
    color: Color(0x30000000),
    blurRadius: 20,
    offset: Offset(-6, 0),
  );
  static const BoxShadow _kRtlEdgeShadow = BoxShadow(
    color: Color(0x30000000),
    blurRadius: 20,
    offset: Offset(6, 0),
  );

  late final AnimationController _controller;
  double _containerWidth = 1.0;
  bool _dragging = false;
  bool _completing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(vsync: this, value: 0.0);
  }

  @override
  void didUpdateWidget(covariant MobileEdgeSwipeBack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      _dragging = false;
      _completing = false;
      _controller.stop();
      _controller.value = 0.0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDragStart(DragStartDetails details) {
    if (!widget.enabled || _completing) return;
    _controller.stop();
    _dragging = true;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled || _completing || !_dragging) return;
    final directionalDelta =
        widget.isRtl ? -details.delta.dx : details.delta.dx;
    final nextProgress =
        (_controller.value + (directionalDelta / _containerWidth))
            .clamp(0.0, 1.0);
    _controller.value = nextProgress;
  }

  Future<void> _onDragEnd(DragEndDetails details) async {
    if (!widget.enabled || _completing) return;
    final velocityPx = details.velocity.pixelsPerSecond.dx;
    final directionalVelocity = widget.isRtl ? -velocityPx : velocityPx;
    final progress = _controller.value;
    final motionEnabled = BriskMotion.isEnabled(context, settingEnabled: widget.enabled);

    _dragging = false;

    if (progress >= _kCommitProgress ||
        directionalVelocity > _kFlingVelocityThreshold) {
      _completing = true;
      MobileHaptics.tap();
      var completed = false;
      try {
        if (motionEnabled) {
          await _controller
              .animateTo(
                1.0,
                duration: const Duration(milliseconds: 180),
                curve: MobileCurves.edgeBack,
              )
              .orCancel;
        } else {
          _controller.value = 1.0;
        }
        completed = true;
      } on TickerCanceled {
        if (mounted) {
          _controller.value = 0.0;
        }
      } finally {
        _completing = false;
      }
      if (!completed || !mounted || !widget.enabled) return;
      widget.onBack();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _controller.value = 0.0;
      });
    } else if (motionEnabled) {
      final simulation = SpringSimulation(
        MobileSprings.interactive,
        progress,
        0.0,
        (directionalVelocity / _containerWidth).clamp(-4.0, 4.0),
      );
      await _controller.animateWith(simulation);
    } else {
      _controller.value = 0.0;
    }
  }

  void _onDragCancel() {
    if (!_dragging || _completing) return;
    _dragging = false;
    if (!BriskMotion.isEnabled(context, settingEnabled: widget.enabled)) {
      _controller.value = 0.0;
      return;
    }
    final simulation = SpringSimulation(
      MobileSprings.interactive,
      _controller.value,
      0.0,
      0.0,
    );
    _controller.animateWith(simulation);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return widget.child;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width =
            constraints.hasBoundedWidth && constraints.maxWidth > 0
                ? constraints.maxWidth
                : MediaQuery.sizeOf(context).width;
        _containerWidth = math.max(1.0, width);

        final edgeShadow = widget.isRtl ? _kRtlEdgeShadow : _kLtrEdgeShadow;

        return Directionality(
          textDirection: widget.isRtl ? TextDirection.rtl : TextDirection.ltr,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              // Animated backdrop dim and sliding child layer.
              AnimatedBuilder(
                animation: _controller,
                builder: (context, child) {
                  final progress = _controller.value.clamp(0.0, 1.0);
                  final isMoving = progress > 0.001;
                  if (!isMoving) {
                    return child!;
                  }
                  final fracX = (widget.isRtl ? -1.0 : 1.0) * progress;
                  final dimAlpha = (1.0 - progress) * 0.28;

                  return Stack(
                    fit: StackFit.passthrough,
                    children: [
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ColoredBox(
                            color: Colors.black.withValues(alpha: dimAlpha),
                          ),
                        ),
                      ),
                      FractionalTranslation(
                        translation: Offset(fracX, 0),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            boxShadow: [edgeShadow],
                          ),
                          child: child,
                        ),
                      ),
                    ],
                  );
                },
                child: widget.child,
              ),

              // Invisible leading-edge hit strip for drag initiation.
              PositionedDirectional(
                start: 0,
                top: 0,
                bottom: 0,
                width: _kEdgeHitWidth,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragStart: _onDragStart,
                  onHorizontalDragUpdate: _onDragUpdate,
                  onHorizontalDragEnd: _onDragEnd,
                  onHorizontalDragCancel: _onDragCancel,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Wraps a message bubble so swiping toward the leading edge triggers a reply.
///
/// Pulling left in LTR (`dx < 0`) or right in RTL (`dx > 0`) tracks 1:1 up to
/// `56px` and applies smooth rubber-band resistance up to `88px`. Crossing the
/// `58px` commit threshold fires [MobileHaptics.replyTick] once and fills the
/// trailing circular reply badge with [accentColor] (or `context.palette.accent`
/// when not provided).
class MobileSwipeToReply extends StatefulWidget {
  const MobileSwipeToReply({
    super.key,
    required this.child,
    required this.onReply,
    this.isRtl = false,
    this.enabled = true,
    this.accentColor,
  });

  final Widget child;
  final VoidCallback onReply;
  final bool isRtl;
  final bool enabled;
  final Color? accentColor;

  @override
  State<MobileSwipeToReply> createState() => _MobileSwipeToReplyState();
}

class _MobileSwipeToReplyState extends State<MobileSwipeToReply>
    with SingleTickerProviderStateMixin {
  static const double _kLinearZone = 56.0;
  static const double _kCommitThreshold = 58.0;
  static const double _kMaxTravel = 88.0;
  static const Duration _kSnapBackDuration = Duration(milliseconds: 220);
  static const Curve _kSnapBackCurve = _DampedReplySnapCurve();

  late final AnimationController _snapController;
  final ValueNotifier<double> _travel = ValueNotifier<double>(0.0);
  double _rawDrag = 0.0;
  double _snapStartTravel = 0.0;
  bool _thresholdReached = false;
  bool _isDragging = false;

  @override
  void initState() {
    super.initState();
    _snapController = AnimationController(
      vsync: this,
      duration: _kSnapBackDuration,
    )..addListener(() {
        final t = _kSnapBackCurve.transform(_snapController.value);
        _travel.value = _snapStartTravel * (1.0 - t);
      });
  }

  @override
  void dispose() {
    _snapController.dispose();
    _travel.dispose();
    super.dispose();
  }

  double _applyRubberBand(double raw) {
    if (raw <= 0.0) return 0.0;
    if (raw <= _kLinearZone) return raw;
    final extra = raw - _kLinearZone;
    const maxExtra = _kMaxTravel - _kLinearZone;
    return _kLinearZone +
        maxExtra * (1.0 - math.exp(-extra / (maxExtra * 1.45)));
  }

  void _onDragStart(DragStartDetails details) {
    if (!widget.enabled) return;
    _snapController.stop();
    _isDragging = true;
    _rawDrag = 0.0;
    _thresholdReached = false;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled || !_isDragging) return;
    final delta = widget.isRtl ? details.delta.dx : -details.delta.dx;
    _rawDrag = math.max(0.0, _rawDrag + delta);
    final nextTravel = _applyRubberBand(_rawDrag);

    if (!_thresholdReached && nextTravel >= _kCommitThreshold) {
      _thresholdReached = true;
      MobileHaptics.replyTick();
    } else if (_thresholdReached && nextTravel < _kCommitThreshold - 6.0) {
      _thresholdReached = false;
    }

    _travel.value = nextTravel;
  }

  void _finishDrag() {
    if (!_isDragging) return;
    final shouldReply = _thresholdReached || _travel.value >= _kCommitThreshold;
    _isDragging = false;
    _rawDrag = 0.0;
    _thresholdReached = false;

    if (shouldReply && widget.enabled) {
      widget.onReply();
    }

    _snapStartTravel = _travel.value;
    if (_snapStartTravel.abs() < 0.5 ||
        !BriskMotion.isEnabled(context, settingEnabled: widget.enabled)) {
      _travel.value = 0.0;
      return;
    }
    _snapController.forward(from: 0.0);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return widget.child;
    }

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final paletteAccent = theme.extension<BriskPalette>()?.accent;
    final resolvedAccent =
        widget.accentColor ?? paletteAccent ?? theme.colorScheme.primary;
    final baseBadgeBg = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.10);
    final baseIconColor = isDark
        ? Colors.white.withValues(alpha: 0.85)
        : Colors.black.withValues(alpha: 0.72);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: (_) => _finishDrag(),
      onHorizontalDragCancel: _finishDrag,
      child: Directionality(
        textDirection: widget.isRtl ? TextDirection.rtl : TextDirection.ltr,
        child: ValueListenableBuilder<double>(
          valueListenable: _travel,
          builder: (context, travel, child) {
            final clampedTravel = travel.clamp(0.0, _kMaxTravel);
            if (clampedTravel <= 0.5) {
              return child!;
            }

            final progress = (clampedTravel / _kCommitThreshold).clamp(0.0, 1.0);
            final badgeAlpha = ((clampedTravel - 4.0) / 22.0).clamp(0.0, 1.0);
            final badgeScale =
                0.4 + 0.6 * MobileCurves.springOut.transform(progress);
            final isCommitted = progress >= 1.0;

            final rawBadgeBg = Color.lerp(baseBadgeBg, resolvedAccent, progress)!;
            final badgeBg = rawBadgeBg.withValues(alpha: rawBadgeBg.a * badgeAlpha);
            final rawIconColor = Color.lerp(baseIconColor, Colors.white, progress)!;
            final iconColor =
                rawIconColor.withValues(alpha: rawIconColor.a * badgeAlpha);
            final borderColor = (isCommitted
                    ? Colors.white.withValues(alpha: 0.28)
                    : Colors.white.withValues(alpha: isDark ? 0.14 : 0.45));
            final fadedBorder =
                borderColor.withValues(alpha: borderColor.a * badgeAlpha);

            // Leading direction is left (negative dx) in LTR and right (positive dx) in RTL.
            final visualOffset = widget.isRtl ? travel : -travel;

            return Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                if (badgeAlpha > 0.01)
                  PositionedDirectional(
                    end: 12,
                    child: Transform.scale(
                      scale: isCommitted ? badgeScale * 1.06 : badgeScale,
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: badgeBg,
                          shape: BoxShape.circle,
                          border: Border.all(color: fadedBorder, width: 0.75),
                        ),
                        child: Icon(
                          Icons.reply_rounded,
                          size: 18,
                          color: iconColor,
                        ),
                      ),
                    ),
                  ),
                Transform.translate(
                  offset: Offset(visualOffset, 0),
                  child: child,
                ),
              ],
            );
          },
          child: widget.child,
        ),
      ),
    );
  }
}

/// Touch button/row wrapper with spring press-down feedback (`0.96` scale)
/// and light haptic confirmation.
class MobileScaleTap extends StatefulWidget {
  const MobileScaleTap({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.96,
    this.enableHaptics = true,
    this.animationsEnabled = true,
    this.behavior = HitTestBehavior.opaque,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final bool enableHaptics;
  final bool animationsEnabled;
  final HitTestBehavior behavior;

  @override
  State<MobileScaleTap> createState() => _MobileScaleTapState();
}

class _ClampedScaleAnimation extends Animation<double>
    with AnimationWithParentMixin<double> {
  _ClampedScaleAnimation(this.parent, this.min, this.max);

  @override
  final Animation<double> parent;
  final double min;
  final double max;

  @override
  double get value => parent.value.clamp(min, max);
}

class _MobileScaleTapState extends State<MobileScaleTap>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleAnim;
  bool _motionEnabled = true;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(vsync: this, value: 1.0);
    _scaleAnim = _ClampedScaleAnimation(_controller, 0.88, 1.04);
  }

  void _syncMotion() {
    _motionEnabled = BriskMotion.isEnabled(
      context,
      settingEnabled: widget.animationsEnabled,
    );
    if (!_motionEnabled) {
      _controller.stop();
      _controller.value = 1.0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
  }

  @override
  void didUpdateWidget(covariant MobileScaleTap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animationsEnabled != widget.animationsEnabled) {
      _syncMotion();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _interactive => widget.onTap != null || widget.onLongPress != null;

  void _animateTo(double target) {
    if (!_motionEnabled) {
      _controller.value = 1.0;
      return;
    }
    final simulation = SpringSimulation(
      MobileSprings.snappy,
      _controller.value,
      target,
      0.0,
    );
    _controller.animateWith(simulation);
  }

  void _handleTapDown(TapDownDetails details) {
    if (!_interactive) return;
    _animateTo(widget.pressedScale);
  }

  void _handleTapUp(TapUpDetails details) {
    if (!_interactive) return;
    _animateTo(1.0);
  }

  void _handleTapCancel() {
    if (!_interactive) return;
    _animateTo(1.0);
  }

  void _handleTap() {
    if (widget.onTap == null) return;
    if (widget.enableHaptics) MobileHaptics.tap();
    widget.onTap!();
  }

  void _handleLongPress() {
    if (widget.onLongPress == null) return;
    if (widget.enableHaptics) MobileHaptics.menuOpen();
    _animateTo(1.0);
    widget.onLongPress!();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: widget.behavior,
      onTapDown: _interactive ? _handleTapDown : null,
      onTapUp: _interactive ? _handleTapUp : null,
      onTapCancel: _interactive ? _handleTapCancel : null,
      onTap: widget.onTap != null ? _handleTap : null,
      onLongPress: widget.onLongPress != null ? _handleLongPress : null,
      child: ScaleTransition(
        scale: _scaleAnim,
        child: widget.child,
      ),
    );
  }
}

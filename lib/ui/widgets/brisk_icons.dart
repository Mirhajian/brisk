import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../services/models.dart';
import '../design/brisk_tokens.dart';

export '../design/brisk_avatar.dart' show BriskAvatar;

/// Original geometric delivery-state indicator for message metadata.
///
/// Honors `DESIGN.md` honest delivery states (`sending`, `sent`, `read`,
/// `failed`; `delivered` stays compiling for legacy models without emitting
/// false read-tint), animates checkmark stroke-draw morphs via
/// `PathMetrics.extractPath` (`180ms`, `Curves.easeOutCubic`), and respects
/// reduced-motion settings.
class BriskDeliveryTick extends StatefulWidget {
  const BriskDeliveryTick({
    super.key,
    required this.status,
    this.size = 14,
    this.color,
    this.readColor,
    this.errorColor,
    this.animate = true,
  });

  final DeliveryStatus status;
  final double size;
  final Color? color;
  final Color? readColor;
  final Color? errorColor;
  final bool animate;

  @override
  State<BriskDeliveryTick> createState() => _BriskDeliveryTickState();
}

class _BriskDeliveryTickState extends State<BriskDeliveryTick>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1.0,
  );
  late final Animation<double> _curved = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  DeliveryStatus? _previousStatus;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextEnabled =
        widget.animate && !MediaQuery.disableAnimationsOf(context);
    if (!nextEnabled && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 1.0;
      _previousStatus = null;
    }
  }

  @override
  void didUpdateWidget(covariant BriskDeliveryTick oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextEnabled =
        widget.animate && !MediaQuery.disableAnimationsOf(context);
    if (oldWidget.status != widget.status) {
      if (!nextEnabled) {
        _controller.stop();
        _controller.value = 1.0;
        _previousStatus = null;
      } else {
        _previousStatus = oldWidget.status;
        _controller.forward(from: 0.0);
      }
    } else if (!nextEnabled && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 1.0;
      _previousStatus = null;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Color _colorFor(
    DeliveryStatus status,
    Color base,
    Color read,
    Color error,
  ) =>
      switch (status) {
        DeliveryStatus.read => read,
        DeliveryStatus.failed => error,
        DeliveryStatus.sending => base.withValues(alpha: base.a * 0.90),
        DeliveryStatus.sent || DeliveryStatus.delivered => base,
      };

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final resolvedColor = widget.color ?? c.bubbleOutgoingMeta;
    final resolvedReadColor = widget.readColor ?? c.bubbleOutgoingRead;
    final resolvedErrorColor = widget.errorColor ?? c.statusDanger;
    final motionEnabled =
        widget.animate && !MediaQuery.disableAnimationsOf(context);
    final footprint = Size(widget.size * 1.3, widget.size);

    final targetColor = _colorFor(
      widget.status,
      resolvedColor,
      resolvedReadColor,
      resolvedErrorColor,
    );
    final fromColor = _previousStatus != null
        ? _colorFor(
            _previousStatus!,
            resolvedColor,
            resolvedReadColor,
            resolvedErrorColor,
          )
        : targetColor;

    final glyphKey = switch (widget.status) {
      DeliveryStatus.sending => 'sending',
      DeliveryStatus.sent => 'sent',
      DeliveryStatus.delivered || DeliveryStatus.read => 'double',
      DeliveryStatus.failed => 'failed',
    };

    if (!motionEnabled) {
      return RepaintBoundary(
        child: SizedBox.fromSize(
          size: footprint,
          child: CustomPaint(
            key: ValueKey(glyphKey),
            size: footprint,
            painter: _DeliveryGlyphPainter(
              status: widget.status,
              previousStatus: null,
              progress: 1.0,
              color: targetColor,
              fromColor: targetColor,
            ),
          ),
        ),
      );
    }

    return RepaintBoundary(
      child: SizedBox.fromSize(
        size: footprint,
        child: AnimatedBuilder(
          animation: _curved,
          builder: (context, _) => CustomPaint(
            key: ValueKey(glyphKey),
            size: footprint,
            painter: _DeliveryGlyphPainter(
              status: widget.status,
              previousStatus: _controller.isCompleted ? null : _previousStatus,
              progress: _curved.value,
              color: targetColor,
              fromColor: fromColor,
            ),
          ),
        ),
      ),
    );
  }
}

class _DeliveryGlyphPainter extends CustomPainter {
  const _DeliveryGlyphPainter({
    required this.status,
    required this.previousStatus,
    required this.progress,
    required this.color,
    required this.fromColor,
  });

  final DeliveryStatus status;
  final DeliveryStatus? previousStatus;
  final double progress;
  final Color color;
  final Color fromColor;

  Path _extractSubpath(Path source, double fraction) {
    final f = fraction.clamp(0.0, 1.0);
    if (f <= 0.001) return Path();
    if (f >= 0.999) return source;
    final out = Path();
    for (final metric in source.computeMetrics()) {
      out.addPath(metric.extractPath(0.0, metric.length * f), Offset.zero);
    }
    return out;
  }

  void _paintClock(Canvas canvas, Size size, double strokeWidth, Color col) {
    if (col.a <= 0.004) return;
    final h = size.height;
    final w = size.width;
    final center = Offset(w * 0.56, h * 0.5);
    final radius = h * 0.34;
    final stroke = Paint()
      ..color = col
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * 0.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawCircle(center, radius, stroke);
    final handPaint = Paint()
      ..color = col
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * 0.85
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      center,
      Offset(center.dx, center.dy - radius * 0.56),
      handPaint,
    );
    canvas.drawLine(
      center,
      Offset(center.dx + radius * 0.44, center.dy + radius * 0.2),
      handPaint,
    );
  }

  void _paintFailed(Canvas canvas, Size size, double strokeWidth, Color col) {
    if (col.a <= 0.004) return;
    final h = size.height;
    final w = size.width;
    final cx = w * 0.54;
    final top = h * 0.15;
    final bottom = h * 0.83;
    final half = h * 0.37;
    final triangle = Path()
      ..moveTo(cx, top)
      ..lineTo(cx + half, bottom)
      ..lineTo(cx - half, bottom)
      ..close();
    final stroke = Paint()
      ..color = col
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * 0.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      triangle,
      Paint()
        ..color = col.withValues(alpha: col.a * 0.16)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(triangle, stroke);
    canvas.drawLine(
      Offset(cx, h * 0.38),
      Offset(cx, h * 0.60),
      stroke..strokeWidth = strokeWidth * 0.95,
    );
    canvas.drawCircle(
      Offset(cx, h * 0.72),
      strokeWidth * 0.58,
      Paint()..color = col,
    );
  }

  Path _singleCheck(double w, double h) => Path()
    ..moveTo(w * 0.26, h * 0.53)
    ..lineTo(w * 0.45, h * 0.72)
    ..lineTo(w * 0.80, h * 0.30);

  Path _doubleFirstCheck(double w, double h) => Path()
    ..moveTo(w * 0.10, h * 0.53)
    ..lineTo(w * 0.29, h * 0.72)
    ..lineTo(w * 0.62, h * 0.31);

  Path _doubleSecondCheck(double w, double h) => Path()
    ..moveTo(w * 0.38, h * 0.56)
    ..lineTo(w * 0.52, h * 0.72)
    ..lineTo(w * 0.88, h * 0.30);

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final w = size.width;
    final strokeWidth = (h * 0.115).clamp(1.2, 2.0);
    final t = progress.clamp(0.0, 1.0);
    final prev = previousStatus;

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Animated transitions with stroke-draw morphing.
    if (prev != null && t < 1.0) {
      final blended = Color.lerp(fromColor, color, t) ?? color;
      stroke.color = blended;

      if (prev == DeliveryStatus.sending && status == DeliveryStatus.sent) {
        final clockAlpha = (1.0 - (t / 0.38)).clamp(0.0, 1.0);
        _paintClock(
          canvas,
          size,
          strokeWidth,
          fromColor.withValues(alpha: fromColor.a * clockAlpha),
        );
        final drawT = ((t - 0.14) / 0.86).clamp(0.0, 1.0);
        if (drawT > 0.001) {
          canvas.drawPath(_extractSubpath(_singleCheck(w, h), drawT), stroke);
        }
        return;
      }

      if (prev == DeliveryStatus.sending &&
          (status == DeliveryStatus.delivered ||
              status == DeliveryStatus.read)) {
        final clockAlpha = (1.0 - (t / 0.32)).clamp(0.0, 1.0);
        _paintClock(
          canvas,
          size,
          strokeWidth,
          fromColor.withValues(alpha: fromColor.a * clockAlpha),
        );
        final firstT = ((t - 0.10) / 0.65).clamp(0.0, 1.0);
        final secondT = ((t - 0.34) / 0.66).clamp(0.0, 1.0);
        if (firstT > 0.001) {
          canvas.drawPath(
            _extractSubpath(_doubleFirstCheck(w, h), firstT),
            stroke,
          );
        }
        if (secondT > 0.001) {
          canvas.drawPath(
            _extractSubpath(_doubleSecondCheck(w, h), secondT),
            stroke,
          );
        }
        return;
      }

      if (prev == DeliveryStatus.sent &&
          (status == DeliveryStatus.delivered ||
              status == DeliveryStatus.read)) {
        final shiftedFirst = Path()
          ..moveTo(lerpDouble(w * 0.26, w * 0.10, t)!, h * 0.53)
          ..lineTo(lerpDouble(w * 0.45, w * 0.29, t)!, h * 0.72)
          ..lineTo(
            lerpDouble(w * 0.80, w * 0.62, t)!,
            lerpDouble(h * 0.30, h * 0.31, t)!,
          );
        canvas.drawPath(shiftedFirst, stroke);
        final secondT = ((t - 0.12) / 0.88).clamp(0.0, 1.0);
        if (secondT > 0.001) {
          canvas.drawPath(
            _extractSubpath(_doubleSecondCheck(w, h), secondT),
            stroke,
          );
        }
        return;
      }

      if (prev == DeliveryStatus.delivered && status == DeliveryStatus.read) {
        canvas.drawPath(_doubleFirstCheck(w, h), stroke);
        canvas.drawPath(_doubleSecondCheck(w, h), stroke);
        return;
      }

      if (status == DeliveryStatus.failed) {
        final scale = lerpDouble(0.86, 1.0, t)!;
        canvas.save();
        canvas.translate(w * 0.5, h * 0.5);
        canvas.scale(scale);
        canvas.translate(-w * 0.5, -h * 0.5);
        _paintFailed(
          canvas,
          size,
          strokeWidth,
          color.withValues(alpha: color.a * t),
        );
        canvas.restore();
        return;
      }

      // Generic fallback fade-in for any other transition (e.g., failed -> sending).
      stroke.color = color.withValues(alpha: color.a * t);
      switch (status) {
        case DeliveryStatus.sending:
          _paintClock(canvas, size, strokeWidth, stroke.color);
        case DeliveryStatus.sent:
          canvas.drawPath(_extractSubpath(_singleCheck(w, h), t), stroke);
        case DeliveryStatus.delivered:
        case DeliveryStatus.read:
          canvas.drawPath(_extractSubpath(_doubleFirstCheck(w, h), t), stroke);
          canvas.drawPath(_extractSubpath(_doubleSecondCheck(w, h), t), stroke);
        case DeliveryStatus.failed:
          _paintFailed(canvas, size, strokeWidth, stroke.color);
      }
      return;
    }

    switch (status) {
      case DeliveryStatus.sending:
        _paintClock(canvas, size, strokeWidth, color);
      case DeliveryStatus.sent:
        canvas.drawPath(_singleCheck(w, h), stroke);
      case DeliveryStatus.delivered:
      case DeliveryStatus.read:
        canvas.drawPath(_doubleFirstCheck(w, h), stroke);
        canvas.drawPath(_doubleSecondCheck(w, h), stroke);
      case DeliveryStatus.failed:
        _paintFailed(canvas, size, strokeWidth, color);
    }
  }

  @override
  bool shouldRepaint(_DeliveryGlyphPainter oldDelegate) =>
      oldDelegate.status != status ||
      oldDelegate.previousStatus != previousStatus ||
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.fromColor != fromColor;
}

/// Clean curved corner tail kept for legacy call sites (Phase 2C bubbles use
/// physical `BriskRadius.outgoingBubble` / `incomingBubble` tapered corners).
class BriskBubbleTail extends StatelessWidget {
  const BriskBubbleTail({
    super.key,
    required this.isOutgoing,
    required this.color,
    this.borderColor,
    this.size = const Size(9, 14),
  });

  final bool isOutgoing;
  final Color color;
  final Color? borderColor;
  final Size size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: size,
      painter: _BubbleTailPainter(
        isOutgoing: isOutgoing,
        color: color,
        borderColor: borderColor,
      ),
    );
  }
}

class _BubbleTailPainter extends CustomPainter {
  const _BubbleTailPainter({
    required this.isOutgoing,
    required this.color,
    this.borderColor,
  });

  final bool isOutgoing;
  final Color color;
  final Color? borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    canvas.save();
    if (isOutgoing) {
      canvas.translate(w, 0);
      canvas.scale(-1, 1);
    }

    final body = Path()
      ..moveTo(w, 0)
      ..lineTo(w, h)
      ..lineTo(w * 0.14, h)
      ..quadraticBezierTo(w * 0.01, h, w * 0.06, h * 0.90)
      ..cubicTo(
        w * 0.42,
        h * 0.72,
        w * 0.76,
        h * 0.36,
        w * 0.94,
        0,
      )
      ..close();

    canvas.drawPath(
      body,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill,
    );

    final edge = borderColor;
    if (edge != null && edge.a > 0) {
      final outerEdge = Path()
        ..moveTo(w, h - 0.5)
        ..lineTo(w * 0.14, h - 0.5)
        ..quadraticBezierTo(w * 0.01, h - 0.5, w * 0.06, h * 0.90)
        ..cubicTo(
          w * 0.42,
          h * 0.72,
          w * 0.76,
          h * 0.36,
          w * 0.94,
          0,
        );
      canvas.drawPath(
        outerEdge,
        Paint()
          ..color = edge
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_BubbleTailPainter oldDelegate) =>
      oldDelegate.isOutgoing != isOutgoing ||
      oldDelegate.color != color ||
      oldDelegate.borderColor != borderColor;
}

/// Crisp unread-count pill badge (zero bounce, calm muted tone, `999+` cap).
class BriskUnreadBadge extends StatelessWidget {
  const BriskUnreadBadge({
    super.key,
    required this.count,
    this.muted = false,
    this.color,
    this.textColor,
    this.animate = true,
  });

  final int count;
  final bool muted;
  final Color? color;
  final Color? textColor;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final bg = muted ? c.surface2 : (color ?? c.brandPrimary);
    final fg = textColor ?? (muted ? c.textMuted : c.brandOnPrimary);
    final label = count > 999 ? '999+' : '$count';
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final effectiveAnimate = animate && !reducedMotion;

    final badge = count <= 0
        ? const SizedBox.shrink(key: ValueKey('empty'))
        : Container(
            key: ValueKey(label),
            constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BriskRadius.full,
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: BriskType.micro(
                color: fg,
                weight: FontWeight.w600,
                tabular: true,
              ).copyWith(height: 1.0),
            ),
          );

    if (!effectiveAnimate) return badge;

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 160),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: child,
      ),
      child: badge,
    );
  }
}

/// Calm static three-dot typing glyph (zero perpetual animation loops).
class BriskTypingDots extends StatelessWidget {
  const BriskTypingDots({
    super.key,
    this.color,
    this.active = true,
    this.dotSize = 4.0,
    this.spacing = 3.0,
  });

  final Color? color;
  final bool active;
  final double dotSize;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final resolvedColor = color ?? context.briskColors.glacierAccent;
    final width = dotSize * 3 + spacing * 2 + 2;
    final height = dotSize * 2.2;

    return CustomPaint(
      size: Size(width, height),
      painter: _TypingDotsPainter(
        color: resolvedColor,
        active: active,
        dotSize: dotSize,
        spacing: spacing,
      ),
    );
  }
}

class _TypingDotsPainter extends CustomPainter {
  const _TypingDotsPainter({
    required this.color,
    required this.active,
    required this.dotSize,
    required this.spacing,
  });

  final Color color;
  final bool active;
  final double dotSize;
  final double spacing;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height * 0.56;
    final startX = 1 + dotSize * 0.5;
    final step = dotSize + spacing;
    const alphas = [1.0, 0.72, 0.44];

    for (var i = 0; i < 3; i++) {
      final alpha = active ? alphas[i] : 0.40;
      canvas.drawCircle(
        Offset(startX + i * step, cy),
        dotSize * 0.5,
        Paint()..color = color.withValues(alpha: color.a * alpha),
      );
    }
  }

  @override
  bool shouldRepaint(_TypingDotsPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.active != active ||
      oldDelegate.dotSize != dotSize ||
      oldDelegate.spacing != spacing;
}

/// Crisp geometric padlock vector glyph for encrypted rooms and badges.
class BriskLockGlyph extends StatelessWidget {
  const BriskLockGlyph({
    super.key,
    this.size = 13,
    this.color,
  });

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final resolvedColor = color ?? context.briskColors.glacierAccent;
    return CustomPaint(
      size: Size.square(size),
      painter: _LockGlyphPainter(color: resolvedColor),
    );
  }
}

class _LockGlyphPainter extends CustomPainter {
  const _LockGlyphPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final cx = size.width * 0.5;
    final shackleWidth = s * 0.44;
    final shackleStroke = (s * 0.135).clamp(1.1, 2.4);

    final shackle = Path()
      ..moveTo(cx - shackleWidth * 0.5, s * 0.46)
      ..lineTo(cx - shackleWidth * 0.5, s * 0.30)
      ..arcToPoint(
        Offset(cx + shackleWidth * 0.5, s * 0.30),
        radius: Radius.circular(shackleWidth * 0.5),
      )
      ..lineTo(cx + shackleWidth * 0.5, s * 0.46);

    canvas.drawPath(
      shackle,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = shackleStroke
        ..strokeCap = StrokeCap.round,
    );

    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.16, s * 0.42, s * 0.68, s * 0.50),
      Radius.circular(s * 0.15),
    );
    final bodyPath = Path()..addRRect(bodyRect);

    final keyhole = Path()
      ..addOval(Rect.fromCircle(center: Offset(cx, s * 0.63), radius: s * 0.085))
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(cx, s * 0.72),
            width: s * 0.085,
            height: s * 0.14,
          ),
          Radius.circular(s * 0.04),
        ),
      );

    final carved = Path.combine(PathOperation.difference, bodyPath, keyhole);
    canvas.drawPath(
      carved,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(_LockGlyphPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Crisp angled pushpin vector glyph for pinned chats and messages.
class BriskPinGlyph extends StatelessWidget {
  const BriskPinGlyph({
    super.key,
    this.size = 13,
    this.color,
  });

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final resolvedColor = color ?? context.briskColors.textMuted;
    return CustomPaint(
      size: Size.square(size),
      painter: _PinGlyphPainter(color: resolvedColor),
    );
  }
}

class _PinGlyphPainter extends CustomPainter {
  const _PinGlyphPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    canvas.save();
    canvas.translate(size.width * 0.5, size.height * 0.5);
    canvas.rotate(math.pi / 4.8);

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(0, -s * 0.31),
          width: s * 0.42,
          height: s * 0.14,
        ),
        Radius.circular(s * 0.06),
      ),
      paint,
    );

    final body = Path()
      ..moveTo(-s * 0.14, -s * 0.25)
      ..lineTo(s * 0.14, -s * 0.25)
      ..lineTo(s * 0.20, s * 0.06)
      ..lineTo(-s * 0.20, s * 0.06)
      ..close();
    canvas.drawPath(body, paint);

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(0, s * 0.09),
          width: s * 0.56,
          height: s * 0.13,
        ),
        Radius.circular(s * 0.065),
      ),
      paint,
    );

    final needle = Path()
      ..moveTo(-s * 0.065, s * 0.14)
      ..lineTo(s * 0.065, s * 0.14)
      ..lineTo(0, s * 0.46)
      ..close();
    canvas.drawPath(needle, paint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_PinGlyphPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Clean rounded-bar audio waveform with smooth sub-bar playback clipping.
class BriskWaveform extends StatelessWidget {
  const BriskWaveform({
    super.key,
    required this.bars,
    this.progress = 0.0,
    this.activeColor,
    this.inactiveColor,
    this.height = 24,
    this.barWidth = 2.5,
    this.gap = 2.0,
  });

  final List<double> bars;
  final double progress;
  final Color? activeColor;
  final Color? inactiveColor;
  final double height;
  final double barWidth;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final resolvedActive = activeColor ?? c.brandPrimary;
    final resolvedInactive =
        inactiveColor ?? c.textMuted.withValues(alpha: 0.38);

    return SizedBox(
      height: height,
      child: CustomPaint(
        size: Size(double.infinity, height),
        painter: _WaveformPainter(
          bars: bars,
          progress: progress.clamp(0.0, 1.0),
          activeColor: resolvedActive,
          inactiveColor: resolvedInactive,
          barWidth: barWidth,
          gap: gap,
        ),
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  const _WaveformPainter({
    required this.bars,
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
    required this.barWidth,
    required this.gap,
  });

  final List<double> bars;
  final double progress;
  final Color activeColor;
  final Color inactiveColor;
  final double barWidth;
  final double gap;

  void _drawBars(Canvas canvas, Size size, Color color) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final count = bars.length;
    final totalStep = count > 1 ? size.width / count : size.width;
    final effectiveWidth =
        math.min(barWidth, math.max(1.2, totalStep - gap * 0.6));
    final radius = Radius.circular(effectiveWidth * 0.5);
    final midY = size.height * 0.5;
    final maxH = size.height;

    for (var i = 0; i < count; i++) {
      final amp = bars[i].clamp(0.10, 1.0);
      final barH = math.max(effectiveWidth, maxH * amp);
      final cx = totalStep * i + totalStep * 0.5;
      final rect = Rect.fromCenter(
        center: Offset(cx, midY),
        width: effectiveWidth,
        height: barH,
      );
      canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), paint);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty || size.width <= 0 || size.height <= 0) return;

    final splitX = size.width * progress;

    if (progress < 1.0) {
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(splitX, 0, size.width - splitX, size.height));
      _drawBars(canvas, size, inactiveColor);
      canvas.restore();
    }

    if (progress > 0.0) {
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(0, 0, splitX, size.height));
      _drawBars(canvas, size, activeColor);
      canvas.restore();
    }
  }

  bool _sameBars(List<double> a, List<double> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool shouldRepaint(_WaveformPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.inactiveColor != inactiveColor ||
      oldDelegate.barWidth != barWidth ||
      oldDelegate.gap != gap ||
      !_sameBars(oldDelegate.bars, bars);
}

/// Connectivity state rendered by [BriskConnectivityIcon].
enum BriskConnStatus {
  connected,
  connecting,
  reconnecting,
  slow,
  retrying,
  error,
  offline,
}

/// Crisp static geometric connectivity glyph (zero glow, zero idle loops).
///
/// Preserves the [animate] constructor parameter for backward compatibility
/// while honoring `DESIGN.md`'s zero-perpetual-motion and zero-glow contract.
class BriskConnectivityIcon extends StatelessWidget {
  const BriskConnectivityIcon({
    super.key,
    required this.status,
    this.size = 20,
    this.color,
    this.animate = false,
  });

  final BriskConnStatus status;
  final double size;
  final Color? color;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final resolvedColor = color ??
        switch (status) {
          BriskConnStatus.connected => c.statusOnline,
          BriskConnStatus.connecting => c.brandText,
          BriskConnStatus.reconnecting => c.glacierAccent,
          BriskConnStatus.slow => c.statusWarning,
          BriskConnStatus.retrying => c.statusWarning,
          BriskConnStatus.error => c.statusDangerText,
          BriskConnStatus.offline => c.textMuted,
        };

    return CustomPaint(
      size: Size.square(size),
      painter: _ConnectivityIconPainter(
        status: status,
        color: resolvedColor,
      ),
    );
  }
}

class _ConnectivityIconPainter extends CustomPainter {
  const _ConnectivityIconPainter({
    required this.status,
    required this.color,
  });

  final BriskConnStatus status;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final strokeWidth = (s * 0.088).clamp(1.25, 2.0);

    switch (status) {
      case BriskConnStatus.connected:
        final nodeCenter = Offset(center.dx, size.height * 0.69);
        final innerRect = Rect.fromCircle(center: nodeCenter, radius: s * 0.255);
        canvas.drawArc(
          innerRect,
          -math.pi * 0.78,
          math.pi * 0.56,
          false,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth
            ..strokeCap = StrokeCap.round,
        );

        final outerRect = Rect.fromCircle(center: nodeCenter, radius: s * 0.435);
        canvas.drawArc(
          outerRect,
          -math.pi * 0.80,
          math.pi * 0.60,
          false,
          Paint()
            ..color = color.withValues(alpha: color.a * 0.72)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth * 0.96
            ..strokeCap = StrokeCap.round,
        );

        canvas.drawCircle(
          nodeCenter,
          s * 0.082,
          Paint()..color = color,
        );

      case BriskConnStatus.connecting:
      case BriskConnStatus.reconnecting:
        final arcRect = Rect.fromCircle(center: center, radius: s * 0.34);
        canvas.drawArc(
          arcRect,
          -math.pi * 0.40,
          math.pi * 0.68,
          false,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawArc(
          arcRect,
          math.pi * 0.62,
          math.pi * 0.40,
          false,
          Paint()
            ..color = color.withValues(alpha: color.a * 0.45)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth * 0.92
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(
          center,
          s * 0.080,
          Paint()..color = color,
        );

      case BriskConnStatus.slow:
      case BriskConnStatus.retrying:
        final nodeCenter = Offset(center.dx, size.height * 0.69);
        final innerRect = Rect.fromCircle(center: nodeCenter, radius: s * 0.255);
        canvas.drawArc(
          innerRect,
          -math.pi * 0.78,
          math.pi * 0.56,
          false,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth
            ..strokeCap = StrokeCap.round,
        );
        final outerRect = Rect.fromCircle(center: nodeCenter, radius: s * 0.435);
        canvas.drawArc(
          outerRect,
          -math.pi * 0.80,
          math.pi * 0.60,
          false,
          Paint()
            ..color = color.withValues(alpha: color.a * 0.42)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth * 0.96
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(
          nodeCenter,
          s * 0.082,
          Paint()..color = color,
        );

      case BriskConnStatus.error:
        final arcRect = Rect.fromCircle(center: center, radius: s * 0.36);
        canvas.drawArc(
          arcRect,
          math.pi * 0.66,
          math.pi * 0.84,
          false,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawArc(
          arcRect,
          -math.pi * 0.24,
          math.pi * 0.66,
          false,
          Paint()
            ..color = color.withValues(alpha: color.a * 0.68)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth * 0.96
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawLine(
          Offset(center.dx, center.dy - s * 0.145),
          Offset(center.dx, center.dy + s * 0.035),
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(
          Offset(center.dx, center.dy + s * 0.155),
          (strokeWidth * 0.56).clamp(0.95, 1.85),
          Paint()..color = color,
        );

      case BriskConnStatus.offline:
        final nodeCenter = Offset(center.dx, size.height * 0.69);
        final slashPaint = Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round;

        final innerRect = Rect.fromCircle(center: nodeCenter, radius: s * 0.255);
        canvas.drawArc(
          innerRect,
          -math.pi * 0.78,
          math.pi * 0.56,
          false,
          Paint()
            ..color = color.withValues(alpha: color.a * 0.45)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth * 0.96
            ..strokeCap = StrokeCap.round,
        );

        final outerRect = Rect.fromCircle(center: nodeCenter, radius: s * 0.435);
        canvas.drawArc(
          outerRect,
          -math.pi * 0.80,
          math.pi * 0.60,
          false,
          Paint()
            ..color = color.withValues(alpha: color.a * 0.32)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth * 0.96
            ..strokeCap = StrokeCap.round,
        );

        canvas.drawCircle(
          nodeCenter,
          s * 0.072,
          Paint()..color = color.withValues(alpha: color.a * 0.55),
        );

        canvas.drawLine(
          Offset(size.width * 0.22, size.height * 0.24),
          Offset(size.width * 0.78, size.height * 0.76),
          slashPaint,
        );
    }
  }

  @override
  bool shouldRepaint(_ConnectivityIconPainter oldDelegate) =>
      oldDelegate.status != status || oldDelegate.color != color;
}

/// Crisp custom vector voice-call handset glyph with static ringing signal arcs
/// when [ringing] is true (zero perpetual animation loops).
class BriskVoiceCallGlyph extends StatelessWidget {
  const BriskVoiceCallGlyph({
    super.key,
    this.size = 20,
    this.color,
    this.waveColor,
    this.ringing = false,
    this.animate = false,
  });

  final double size;
  final Color? color;
  final Color? waveColor;
  final bool ringing;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final fallback =
        Theme.of(context).iconTheme.color ?? context.briskColors.textSecondary;
    final resolvedColor = color ?? fallback;
    final resolvedWave = waveColor ?? resolvedColor;

    return CustomPaint(
      size: Size.square(size),
      painter: _VoiceCallGlyphPainter(
        color: resolvedColor,
        waveColor: resolvedWave,
        ringing: ringing,
      ),
    );
  }
}

class _VoiceCallGlyphPainter extends CustomPainter {
  const _VoiceCallGlyphPainter({
    required this.color,
    required this.waveColor,
    required this.ringing,
  });

  final Color color;
  final Color waveColor;
  final bool ringing;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final shift = ringing ? Offset(-s * 0.07, s * 0.06) : Offset.zero;

    canvas.save();
    canvas.translate(shift.dx, shift.dy);

    final sc = s / 24.0;
    final handset = Path()
      ..moveTo(6.9 * sc, 3.6 * sc)
      ..cubicTo(6.1 * sc, 2.9 * sc, 4.8 * sc, 3.0 * sc, 4.1 * sc, 3.8 * sc)
      ..lineTo(3.1 * sc, 4.9 * sc)
      ..cubicTo(2.2 * sc, 5.9 * sc, 2.0 * sc, 7.5 * sc, 2.6 * sc, 9.0 * sc)
      ..cubicTo(4.0 * sc, 12.6 * sc, 6.4 * sc, 15.8 * sc, 9.5 * sc, 18.2 * sc)
      ..cubicTo(11.3 * sc, 19.6 * sc, 13.1 * sc, 20.6 * sc, 15.0 * sc, 21.3 * sc)
      ..cubicTo(16.5 * sc, 21.9 * sc, 18.1 * sc, 21.7 * sc, 19.1 * sc, 20.8 * sc)
      ..lineTo(20.2 * sc, 19.8 * sc)
      ..cubicTo(21.0 * sc, 19.1 * sc, 21.1 * sc, 17.8 * sc, 20.4 * sc, 17.0 * sc)
      ..lineTo(18.0 * sc, 14.7 * sc)
      ..cubicTo(17.3 * sc, 14.0 * sc, 16.1 * sc, 14.0 * sc, 15.4 * sc, 14.7 * sc)
      ..lineTo(14.3 * sc, 15.8 * sc)
      ..cubicTo(13.9 * sc, 16.2 * sc, 13.2 * sc, 16.2 * sc, 12.7 * sc, 15.9 * sc)
      ..cubicTo(11.1 * sc, 14.8 * sc, 9.2 * sc, 12.9 * sc, 8.1 * sc, 11.3 * sc)
      ..cubicTo(7.8 * sc, 10.8 * sc, 7.8 * sc, 10.1 * sc, 8.2 * sc, 9.7 * sc)
      ..lineTo(9.3 * sc, 8.6 * sc)
      ..cubicTo(10.0 * sc, 7.9 * sc, 10.0 * sc, 6.7 * sc, 9.3 * sc, 6.0 * sc)
      ..close();

    canvas.drawPath(
      handset,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill,
    );
    canvas.restore();

    if (ringing) {
      final origin = Offset(s * 0.44, s * 0.56);
      final strokeWidth = (s * 0.088).clamp(1.2, 2.0);
      for (var i = 0; i < 2; i++) {
        final alpha = i == 0 ? 0.88 : 0.54;
        final radius = s * (i == 0 ? 0.30 : 0.44);
        canvas.drawArc(
          Rect.fromCircle(center: origin, radius: radius),
          -math.pi * 0.46,
          math.pi * 0.36,
          false,
          Paint()
            ..color = waveColor.withValues(alpha: waveColor.a * alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth
            ..strokeCap = StrokeCap.round,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_VoiceCallGlyphPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.waveColor != waveColor ||
      oldDelegate.ringing != ringing;
}

/// Crisp rounded video-camera glyph with a solid live indicator dot (zero glow,
/// zero perpetual animation loops).
class BriskVideoCallGlyph extends StatelessWidget {
  const BriskVideoCallGlyph({
    super.key,
    this.size = 20,
    this.color,
    this.live = false,
    this.liveColor,
    this.animate = false,
  });

  final double size;
  final Color? color;
  final bool live;
  final Color? liveColor;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fallback = Theme.of(context).iconTheme.color ?? c.textSecondary;
    final resolvedColor = color ?? fallback;
    final resolvedLiveColor = liveColor ?? c.statusOnline;

    return CustomPaint(
      size: Size.square(size),
      painter: _VideoCallGlyphPainter(
        color: resolvedColor,
        live: live,
        liveColor: resolvedLiveColor,
      ),
    );
  }
}

class _VideoCallGlyphPainter extends CustomPainter {
  const _VideoCallGlyphPainter({
    required this.color,
    required this.live,
    required this.liveColor,
  });

  final Color color;
  final bool live;
  final Color liveColor;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final sc = s / 24.0;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final yOffset = live ? 1.2 * sc : 0.0;

    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(2.2 * sc, 6.2 * sc + yOffset, 13.4 * sc, 11.6 * sc),
      Radius.circular(3.2 * sc),
    );
    canvas.drawRRect(bodyRect, paint);

    final wing = Path()
      ..moveTo(16.6 * sc, 10.1 * sc + yOffset)
      ..lineTo(20.4 * sc, 7.6 * sc + yOffset)
      ..quadraticBezierTo(
        21.7 * sc,
        6.9 * sc + yOffset,
        21.7 * sc,
        8.4 * sc + yOffset,
      )
      ..lineTo(21.7 * sc, 15.6 * sc + yOffset)
      ..quadraticBezierTo(
        21.7 * sc,
        17.1 * sc + yOffset,
        20.4 * sc,
        16.4 * sc + yOffset,
      )
      ..lineTo(16.6 * sc, 13.9 * sc + yOffset)
      ..close();
    canvas.drawPath(wing, paint);

    canvas.drawCircle(
      Offset(7.1 * sc, 10.2 * sc + yOffset),
      1.35 * sc,
      Paint()..color = Colors.white.withValues(alpha: 0.28),
    );

    if (live) {
      canvas.drawCircle(
        Offset(19.0 * sc, 4.6 * sc),
        2.4 * sc,
        Paint()..color = liveColor,
      );
    }
  }

  @override
  bool shouldRepaint(_VideoCallGlyphPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.live != live ||
      oldDelegate.liveColor != liveColor;
}

/// Balanced multi-member stage glyph switching cleanly to static equalizer bars
/// when [active] is true (zero perpetual animation loops).
class BriskGroupCallGlyph extends StatelessWidget {
  const BriskGroupCallGlyph({
    super.key,
    this.size = 20,
    this.color,
    this.barColor,
    this.active = false,
    this.animate = false,
  });

  final double size;
  final Color? color;
  final Color? barColor;
  final bool active;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final fallback =
        Theme.of(context).iconTheme.color ?? context.briskColors.textSecondary;
    final resolvedColor = color ?? fallback;
    final resolvedBarColor = barColor ?? resolvedColor;

    return CustomPaint(
      size: Size.square(size),
      painter: _GroupCallGlyphPainter(
        color: resolvedColor,
        barColor: resolvedBarColor,
        active: active,
      ),
    );
  }
}

class _GroupCallGlyphPainter extends CustomPainter {
  const _GroupCallGlyphPainter({
    required this.color,
    required this.barColor,
    required this.active,
  });

  final Color color;
  final Color barColor;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final sc = s / 24.0;

    if (!active) {
      final primary = Paint()
        ..color = color
        ..style = PaintingStyle.fill;
      final flank = Paint()
        ..color = color.withValues(alpha: color.a * 0.72)
        ..style = PaintingStyle.fill;

      canvas.drawCircle(Offset(5.4 * sc, 9.5 * sc), 2.1 * sc, flank);
      final leftBody = Path()
        ..moveTo(1.8 * sc, 17.6 * sc)
        ..cubicTo(1.8 * sc, 14.7 * sc, 3.4 * sc, 12.9 * sc, 5.8 * sc, 12.9 * sc)
        ..cubicTo(6.9 * sc, 12.9 * sc, 7.8 * sc, 13.3 * sc, 8.4 * sc, 13.9 * sc)
        ..cubicTo(7.4 * sc, 15.0 * sc, 6.7 * sc, 16.3 * sc, 6.5 * sc, 17.8 * sc)
        ..lineTo(2.4 * sc, 17.8 * sc)
        ..quadraticBezierTo(1.8 * sc, 17.8 * sc, 1.8 * sc, 17.6 * sc)
        ..close();
      canvas.drawPath(leftBody, flank);

      canvas.drawCircle(Offset(18.6 * sc, 9.5 * sc), 2.1 * sc, flank);
      final rightBody = Path()
        ..moveTo(22.2 * sc, 17.6 * sc)
        ..cubicTo(22.2 * sc, 14.7 * sc, 20.6 * sc, 12.9 * sc, 18.2 * sc, 12.9 * sc)
        ..cubicTo(17.1 * sc, 12.9 * sc, 16.2 * sc, 13.3 * sc, 15.6 * sc, 13.9 * sc)
        ..cubicTo(16.6 * sc, 15.0 * sc, 17.3 * sc, 16.3 * sc, 17.5 * sc, 17.8 * sc)
        ..lineTo(21.6 * sc, 17.8 * sc)
        ..quadraticBezierTo(22.2 * sc, 17.8 * sc, 22.2 * sc, 17.6 * sc)
        ..close();
      canvas.drawPath(rightBody, flank);

      canvas.drawCircle(Offset(12.0 * sc, 7.6 * sc), 2.85 * sc, primary);
      final centerBody = Path()
        ..moveTo(7.4 * sc, 18.8 * sc)
        ..cubicTo(7.4 * sc, 14.6 * sc, 9.3 * sc, 12.0 * sc, 12.0 * sc, 12.0 * sc)
        ..cubicTo(14.7 * sc, 12.0 * sc, 16.6 * sc, 14.6 * sc, 16.6 * sc, 18.8 * sc)
        ..quadraticBezierTo(16.6 * sc, 19.6 * sc, 15.7 * sc, 19.6 * sc)
        ..lineTo(8.3 * sc, 19.6 * sc)
        ..quadraticBezierTo(7.4 * sc, 19.6 * sc, 7.4 * sc, 18.8 * sc)
        ..close();
      canvas.drawPath(centerBody, primary);
      return;
    }

    const barCount = 5;
    const baseHeights = [0.34, 0.62, 0.88, 0.56, 0.30];

    final barWidth = 2.2 * sc;
    final step = 3.95 * sc;
    final startX = 12.0 * sc - step * 2.0;
    final centerY = 10.6 * sc;
    final maxBarH = 14.2 * sc;
    final minBarH = 3.2 * sc;

    for (var i = 0; i < barCount; i++) {
      final h = minBarH + (maxBarH - minBarH) * baseHeights[i];
      final isOuter = i == 0 || i == barCount - 1;
      final rect = Rect.fromCenter(
        center: Offset(startX + i * step, centerY),
        width: barWidth,
        height: h,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(barWidth * 0.5)),
        Paint()
          ..color = barColor.withValues(alpha: barColor.a * (isOuter ? 0.68 : 1.0))
          ..style = PaintingStyle.fill,
      );
    }

    final baseArc = Path()
      ..moveTo(5.6 * sc, 19.6 * sc)
      ..quadraticBezierTo(12.0 * sc, 21.6 * sc, 18.4 * sc, 19.6 * sc);
    canvas.drawPath(
      baseArc,
      Paint()
        ..color = color.withValues(alpha: color.a * 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.6 * sc).clamp(1.1, 2.0)
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_GroupCallGlyphPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.barColor != barColor ||
      oldDelegate.active != active;
}

/// Crisp balanced compose-message outline glyph aligned to a 24x24 grid.
class BriskComposeGlyph extends StatelessWidget {
  const BriskComposeGlyph({
    super.key,
    this.size = 20,
    this.color,
  });

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fallback =
        Theme.of(context).iconTheme.color ?? context.briskColors.textSecondary;
    return CustomPaint(
      size: Size.square(size),
      painter: _ComposeGlyphPainter(color: color ?? fallback),
    );
  }
}

class _ComposeGlyphPainter extends CustomPainter {
  const _ComposeGlyphPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final sc = s / 24.0;
    final strokeWidth = (s * 0.088).clamp(1.25, 2.0);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final frame = Path()
      ..moveTo(11.6 * sc, 4.2 * sc)
      ..lineTo(7.4 * sc, 4.2 * sc)
      ..cubicTo(5.1 * sc, 4.2 * sc, 3.8 * sc, 5.5 * sc, 3.8 * sc, 7.8 * sc)
      ..lineTo(3.8 * sc, 16.6 * sc)
      ..cubicTo(3.8 * sc, 18.9 * sc, 5.1 * sc, 20.2 * sc, 7.4 * sc, 20.2 * sc)
      ..lineTo(16.2 * sc, 20.2 * sc)
      ..cubicTo(18.5 * sc, 20.2 * sc, 19.8 * sc, 18.9 * sc, 19.8 * sc, 16.6 * sc)
      ..lineTo(19.8 * sc, 12.4 * sc);
    canvas.drawPath(frame, stroke);

    final pen = Path()
      ..moveTo(17.7 * sc, 3.6 * sc)
      ..cubicTo(18.4 * sc, 2.9 * sc, 19.5 * sc, 2.9 * sc, 20.2 * sc, 3.6 * sc)
      ..lineTo(20.4 * sc, 3.8 * sc)
      ..cubicTo(21.1 * sc, 4.5 * sc, 21.1 * sc, 5.6 * sc, 20.4 * sc, 6.3 * sc)
      ..lineTo(12.2 * sc, 14.5 * sc)
      ..lineTo(9.1 * sc, 15.2 * sc)
      ..lineTo(9.8 * sc, 12.1 * sc)
      ..close();
    canvas.drawPath(pen, stroke);
  }

  @override
  bool shouldRepaint(_ComposeGlyphPainter oldDelegate) =>
      oldDelegate.color != color;
}

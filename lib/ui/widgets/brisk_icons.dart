import 'dart:collection' show LinkedHashMap;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/models.dart';

/// Original geometric delivery-state indicator for message metadata.
///
/// Smoothly transitions between sending, sent, delivered, read, and failed
/// states while keeping a constant layout footprint to avoid bubble jitter.
class BriskDeliveryTick extends StatelessWidget {
  const BriskDeliveryTick({
    super.key,
    required this.status,
    this.size = 14,
    this.color = const Color(0xFF8AA0B4),
    this.readColor = const Color(0xFF2EA6FF),
    this.errorColor = const Color(0xFFE0626E),
    this.animate = true,
  });

  final DeliveryStatus status;
  final double size;
  final Color color;
  final Color readColor;
  final Color errorColor;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final footprint = Size(size * 1.3, size);
    final duration = animate ? const Duration(milliseconds: 180) : Duration.zero;
    final targetColor = switch (status) {
      DeliveryStatus.read => readColor,
      DeliveryStatus.failed => errorColor,
      DeliveryStatus.sending => color.withValues(alpha: color.a * 0.85),
      DeliveryStatus.sent || DeliveryStatus.delivered => color,
    };

    final glyphKey = switch (status) {
      DeliveryStatus.sending => 'sending',
      DeliveryStatus.sent => 'sent',
      DeliveryStatus.delivered || DeliveryStatus.read => 'double',
      DeliveryStatus.failed => 'failed',
    };

    if (!animate) {
      return SizedBox.fromSize(
        size: footprint,
        child: CustomPaint(
          key: ValueKey(glyphKey),
          size: footprint,
          painter: _DeliveryGlyphPainter(
            status: status,
            color: targetColor,
          ),
        ),
      );
    }

    return SizedBox.fromSize(
      size: footprint,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.78, end: 1.0).animate(animation),
            child: child,
          ),
        ),
        child: TweenAnimationBuilder<Color?>(
          key: ValueKey(glyphKey),
          tween: ColorTween(end: targetColor),
          duration: animate ? const Duration(milliseconds: 220) : Duration.zero,
          curve: Curves.easeOutCubic,
          builder: (context, animatedColor, _) => CustomPaint(
            size: footprint,
            painter: _DeliveryGlyphPainter(
              status: status,
              color: animatedColor ?? targetColor,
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
    required this.color,
  });

  final DeliveryStatus status;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final w = size.width;
    final strokeWidth = (h * 0.115).clamp(1.2, 2.2);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (status) {
      case DeliveryStatus.sending:
        final center = Offset(w * 0.56, h * 0.5);
        final radius = h * 0.34;
        canvas.drawCircle(center, radius, stroke..strokeWidth = strokeWidth * 0.9);
        final handPaint = Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth * 0.85
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(center, Offset(center.dx, center.dy - radius * 0.56), handPaint);
        canvas.drawLine(
          center,
          Offset(center.dx + radius * 0.44, center.dy + radius * 0.2),
          handPaint,
        );

      case DeliveryStatus.sent:
        final path = Path()
          ..moveTo(w * 0.26, h * 0.53)
          ..lineTo(w * 0.45, h * 0.72)
          ..lineTo(w * 0.80, h * 0.30);
        canvas.drawPath(path, stroke);

      case DeliveryStatus.delivered:
      case DeliveryStatus.read:
        final first = Path()
          ..moveTo(w * 0.10, h * 0.53)
          ..lineTo(w * 0.29, h * 0.72)
          ..lineTo(w * 0.62, h * 0.31);
        final second = Path()
          ..moveTo(w * 0.38, h * 0.56)
          ..lineTo(w * 0.52, h * 0.72)
          ..lineTo(w * 0.88, h * 0.30);
        canvas.drawPath(first, stroke);
        canvas.drawPath(second, stroke);

      case DeliveryStatus.failed:
        final cx = w * 0.54;
        final top = h * 0.15;
        final bottom = h * 0.83;
        final half = h * 0.37;
        final triangle = Path()
          ..moveTo(cx, top)
          ..lineTo(cx + half, bottom)
          ..lineTo(cx - half, bottom)
          ..close();
        final fill = Paint()
          ..color = color.withValues(alpha: 0.16)
          ..style = PaintingStyle.fill;
        canvas.drawPath(triangle, fill);
        canvas.drawPath(triangle, stroke..strokeWidth = strokeWidth * 0.9);
        canvas.drawLine(
          Offset(cx, h * 0.38),
          Offset(cx, h * 0.60),
          stroke..strokeWidth = strokeWidth * 0.95,
        );
        canvas.drawCircle(
          Offset(cx, h * 0.72),
          strokeWidth * 0.58,
          Paint()..color = color,
        );
    }
  }

  @override
  bool shouldRepaint(_DeliveryGlyphPainter oldDelegate) =>
      oldDelegate.status != status || oldDelegate.color != color;
}

/// Clean curved corner tail for the final bubble in a message group.
///
/// Only the exposed outer curve is stroked when [borderColor] is provided so
/// the seam touching the bubble remains invisible on both dark and light themes.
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

    // Incoming orientation: attaches on the right edge (x = w) and sweeps left.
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

/// Crisp animated unread-count pill badge with `99+` formatting.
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = muted
        ? (isDark ? const Color(0xFF475666) : const Color(0xFFB3C0CC))
        : (color ?? Theme.of(context).colorScheme.primary);
    final fg = textColor ?? Colors.white;
    final label = count > 99 ? '99+' : '$count';

    return AnimatedSwitcher(
      duration: animate ? const Duration(milliseconds: 220) : Duration.zero,
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => ScaleTransition(
        scale: Tween<double>(begin: 0.62, end: 1.0).animate(animation),
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: count <= 0
          ? const SizedBox.shrink(key: ValueKey('empty'))
          : Container(
              key: ValueKey(label),
              constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  height: 1.0,
                  color: fg,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
    );
  }
}

/// Smooth three-dot wave typing indicator that stops ticking when inactive.
class BriskTypingDots extends StatefulWidget {
  const BriskTypingDots({
    super.key,
    this.color = const Color(0xFF8AA0B4),
    this.active = true,
    this.dotSize = 4.5,
    this.spacing = 3.2,
  });

  final Color color;
  final bool active;
  final double dotSize;
  final double spacing;

  @override
  State<BriskTypingDots> createState() => _BriskTypingDotsState();
}

class _BriskTypingDotsState extends State<BriskTypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(BriskTypingDots oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.active && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = widget.dotSize * 3 + widget.spacing * 2 + 2;
    final height = widget.dotSize * 2.4;

    return RepaintBoundary(
      child: CustomPaint(
        size: Size(width, height),
        painter: _TypingDotsPainter(
          animation: _controller,
          color: widget.color,
          active: widget.active,
          dotSize: widget.dotSize,
          spacing: widget.spacing,
        ),
      ),
    );
  }
}

class _TypingDotsPainter extends CustomPainter {
  _TypingDotsPainter({
    required this.animation,
    required this.color,
    required this.active,
    required this.dotSize,
    required this.spacing,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final Color color;
  final bool active;
  final double dotSize;
  final double spacing;

  @override
  void paint(Canvas canvas, Size size) {
    final baseY = size.height * 0.66;
    final startX = 1 + dotSize * 0.5;
    final step = dotSize + spacing;
    final t = animation.value;

    for (var i = 0; i < 3; i++) {
      final phase = (t - i * 0.16) % 1.0;
      final wave = active ? math.max(0.0, math.sin(phase * math.pi * 2)) : 0.0;
      final radius = (dotSize * 0.5) * (0.86 + 0.18 * wave);
      final dy = -dotSize * 0.62 * wave;
      final alpha = active ? (0.42 + 0.58 * wave) : 0.42;

      canvas.drawCircle(
        Offset(startX + i * step, baseY + dy),
        radius,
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
    this.color = const Color(0xFF2EA67D),
  });

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _LockGlyphPainter(color: color),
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
    final shackleStroke = (s * 0.135).clamp(1.1, 2.6);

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
          Rect.fromCenter(center: Offset(cx, s * 0.72), width: s * 0.085, height: s * 0.14),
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
  bool shouldRepaint(_LockGlyphPainter oldDelegate) => oldDelegate.color != color;
}

/// Crisp angled pushpin vector glyph for pinned chats and messages.
class BriskPinGlyph extends StatelessWidget {
  const BriskPinGlyph({
    super.key,
    this.size = 13,
    this.color = const Color(0xFF8AA0B4),
  });

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _PinGlyphPainter(color: color),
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
    canvas.rotate(math.pi / 4.8); // ~37.5° tilt

    // Top cap bar.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(0, -s * 0.31), width: s * 0.42, height: s * 0.14),
        Radius.circular(s * 0.06),
      ),
      paint,
    );

    // Tapered body connecting cap to collar.
    final body = Path()
      ..moveTo(-s * 0.14, -s * 0.25)
      ..lineTo(s * 0.14, -s * 0.25)
      ..lineTo(s * 0.20, s * 0.06)
      ..lineTo(-s * 0.20, s * 0.06)
      ..close();
    canvas.drawPath(body, paint);

    // Wider collar rim.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(0, s * 0.09), width: s * 0.56, height: s * 0.13),
        Radius.circular(s * 0.065),
      ),
      paint,
    );

    // Tapered needle pointing down.
    final needle = Path()
      ..moveTo(-s * 0.065, s * 0.14)
      ..lineTo(s * 0.065, s * 0.14)
      ..lineTo(0, s * 0.46)
      ..close();
    canvas.drawPath(needle, paint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_PinGlyphPainter oldDelegate) => oldDelegate.color != color;
}

/// Clean rounded-bar audio waveform with smooth sub-bar playback clipping.
class BriskWaveform extends StatelessWidget {
  const BriskWaveform({
    super.key,
    required this.bars,
    this.progress = 0.0,
    this.activeColor = const Color(0xFF2EA6FF),
    this.inactiveColor = const Color(0x558AA0B4),
    this.height = 24,
    this.barWidth = 2.5,
    this.gap = 2.0,
  });

  final List<double> bars;
  final double progress;
  final Color activeColor;
  final Color inactiveColor;
  final double height;
  final double barWidth;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: CustomPaint(
        size: Size(double.infinity, height),
        painter: _WaveformPainter(
          bars: bars,
          progress: progress.clamp(0.0, 1.0),
          activeColor: activeColor,
          inactiveColor: inactiveColor,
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
    final effectiveWidth = math.min(barWidth, math.max(1.2, totalStep - gap * 0.6));
    final radius = Radius.circular(effectiveWidth * 0.5);
    final midY = size.height * 0.5;
    final maxH = size.height;

    for (var i = 0; i < count; i++) {
      final amp = bars[i].clamp(0.10, 1.0);
      final barH = math.max(effectiveWidth, maxH * amp);
      final cx = totalStep * i + totalStep * 0.5;
      final rect = Rect.fromCenter(center: Offset(cx, midY), width: effectiveWidth, height: barH);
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

/// Reusable circular avatar with optional image bytes or async loader, soft
/// vertical sheen fallback with crisp initials or icon child, and an optional
/// bottom-right status indicator dot.
///
/// Provide [imageKey] whenever using [imageLoader] so rebuilds that allocate a
/// new closure instance keep the already-loaded image without flickering.
class BriskAvatar extends StatefulWidget {
  const BriskAvatar({
    super.key,
    this.initials = '',
    this.color = const Color(0xFF2EA6FF),
    this.size = 40,
    this.child,
    this.showStatusDot = false,
    this.statusDotColor = const Color(0xFF2ECC71),
    this.statusRingColor,
    this.fontSize,
    this.borderColor,
    this.imageBytes,
    this.imageLoader,
    this.imageKey,
  });

  final String initials;
  final Color color;
  final double size;
  final Widget? child;
  final bool showStatusDot;
  final Color statusDotColor;
  final Color? statusRingColor;
  final double? fontSize;
  final Color? borderColor;
  final Uint8List? imageBytes;
  final Future<Uint8List?> Function()? imageLoader;
  final String? imageKey;

  @override
  State<BriskAvatar> createState() => _BriskAvatarState();
}

class _BriskAvatarState extends State<BriskAvatar> {
  static const int _maxMemoryImageCache = 256;
  static final LinkedHashMap<String, MemoryImage> _keyedImageCache =
      LinkedHashMap<String, MemoryImage>();

  static MemoryImage _obtainMemoryImage(String? key, Uint8List bytes) {
    if (key != null && key.isNotEmpty) {
      final existing = _keyedImageCache.remove(key);
      if (existing != null && identical(existing.bytes, bytes)) {
        _keyedImageCache[key] = existing;
        return existing;
      }
      final created = MemoryImage(bytes);
      if (_keyedImageCache.length >= _maxMemoryImageCache) {
        _keyedImageCache.remove(_keyedImageCache.keys.first);
      }
      _keyedImageCache[key] = created;
      return created;
    }
    return MemoryImage(bytes);
  }

  Uint8List? _loadedBytes;
  bool _isLoading = false;
  int _loadGeneration = 0;
  Uint8List? _cachedProviderBytes;
  String? _cachedProviderKey;
  int? _cachedProviderCachePx;
  ImageProvider? _cachedProvider;

  bool get _hasDirectBytes =>
      widget.imageBytes != null && widget.imageBytes!.isNotEmpty;

  ImageProvider _resolveImageProvider(Uint8List bytes, int cachePx) {
    if (identical(_cachedProviderBytes, bytes) &&
        _cachedProviderKey == widget.imageKey &&
        _cachedProviderCachePx == cachePx &&
        _cachedProvider != null) {
      return _cachedProvider!;
    }
    final memImage = _obtainMemoryImage(widget.imageKey, bytes);
    final provider = ResizeImage.resizeIfNeeded(cachePx, cachePx, memImage);
    _cachedProviderBytes = bytes;
    _cachedProviderKey = widget.imageKey;
    _cachedProviderCachePx = cachePx;
    _cachedProvider = provider;
    return provider;
  }

  @override
  void initState() {
    super.initState();
    if (!_hasDirectBytes && widget.imageLoader != null) {
      _startLoad();
    }
  }

  @override
  void didUpdateWidget(BriskAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (_hasDirectBytes) {
      if (_isLoading || _loadedBytes != null) {
        _loadGeneration++;
        _isLoading = false;
        _loadedBytes = null;
      }
      return;
    }

    if (widget.imageLoader == null) {
      if (_isLoading || _loadedBytes != null) {
        _loadGeneration++;
        _isLoading = false;
        _loadedBytes = null;
      }
      return;
    }

    if (widget.imageKey != null) {
      final keyChanged = oldWidget.imageKey != widget.imageKey;
      final hadDirectBytes =
          oldWidget.imageBytes != null && oldWidget.imageBytes!.isNotEmpty;
      final loaderNewlyAttached = oldWidget.imageLoader == null;
      if (keyChanged || (hadDirectBytes && _loadedBytes == null && !_isLoading) || loaderNewlyAttached) {
        _loadedBytes = null;
        _startLoad();
      }
      return;
    }

    final becameAvailable = oldWidget.imageLoader == null ||
        (oldWidget.imageBytes != null && oldWidget.imageBytes!.isNotEmpty);
    final identityChanged = oldWidget.initials != widget.initials ||
        oldWidget.color != widget.color;

    if (becameAvailable || identityChanged) {
      _loadedBytes = null;
      _startLoad();
    }
  }

  void _startLoad() {
    final loader = widget.imageLoader;
    if (loader == null) return;

    final generation = ++_loadGeneration;
    _isLoading = true;

    loader().then((bytes) {
      if (!mounted || generation != _loadGeneration) return;
      final valid = bytes != null && bytes.isNotEmpty ? bytes : null;
      _isLoading = false;
      if (identical(valid, _loadedBytes)) return;
      setState(() {
        _loadedBytes = valid;
      });
    }).catchError((_) {
      if (!mounted || generation != _loadGeneration) return;
      _isLoading = false;
      if (_loadedBytes == null) return;
      setState(() {
        _loadedBytes = null;
      });
    });
  }

  @override
  void dispose() {
    _loadGeneration++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final topColor = Color.lerp(widget.color, Colors.white, 0.20)!;
    final bottomColor = Color.lerp(widget.color, Colors.black, 0.14)!;
    final resolvedFontSize = widget.fontSize ?? (size * 0.36).clamp(11.0, 28.0);
    final dotSize = (size * 0.27).clamp(8.0, 14.0);
    final ringWidth = (size * 0.045).clamp(1.5, 2.5);
    final ringColor = widget.statusRingColor ?? Theme.of(context).colorScheme.surface;
    final border = Border.all(
      color: widget.borderColor ?? Colors.white.withValues(alpha: 0.14),
      width: 0.75,
    );

    Widget buildFallback() => Center(
          child: widget.child ??
              Text(
                widget.initials,
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: resolvedFontSize,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.3,
                  height: 1.0,
                ),
              ),
        );

    final effectiveBytes = _hasDirectBytes ? widget.imageBytes : _loadedBytes;
    final hasImage = effectiveBytes != null && effectiveBytes.isNotEmpty;

    Widget content;
    if (hasImage) {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final cachePx = (size * dpr).round().clamp(32, 256);
      content = ClipOval(
        child: Image(
          image: _resolveImageProvider(effectiveBytes, cachePx),
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => buildFallback(),
        ),
      );
    } else {
      content = buildFallback();
    }

    final circle = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [topColor, bottomColor],
        ),
      ),
      foregroundDecoration: BoxDecoration(
        shape: BoxShape.circle,
        border: border,
      ),
      alignment: Alignment.center,
      child: content,
    );

    if (!widget.showStatusDot) return circle;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          circle,
          Positioned(
            right: -0.5,
            bottom: -0.5,
            child: Container(
              width: dotSize + ringWidth * 2,
              height: dotSize + ringWidth * 2,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ringColor,
              ),
              alignment: Alignment.center,
              child: Container(
                width: dotSize,
                height: dotSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.statusDotColor,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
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

/// Custom-painted animated connectivity status indicator.
///
/// Uses a single [AnimationController] that respects [animate] and stops
/// cleanly when [status] is [BriskConnStatus.offline] so idle/offline states
/// consume zero animation CPU.
class BriskConnectivityIcon extends StatefulWidget {
  const BriskConnectivityIcon({
    super.key,
    required this.status,
    this.size = 20,
    this.color,
    this.animate = true,
  });

  final BriskConnStatus status;
  final double size;
  final Color? color;
  final bool animate;

  @override
  State<BriskConnectivityIcon> createState() => _BriskConnectivityIconState();
}

class _BriskConnectivityIconState extends State<BriskConnectivityIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _durationFor(widget.status),
  );

  static Duration _durationFor(BriskConnStatus status) => switch (status) {
        BriskConnStatus.connecting => const Duration(milliseconds: 1350),
        BriskConnStatus.reconnecting => const Duration(milliseconds: 1250),
        BriskConnStatus.connected => const Duration(milliseconds: 2600),
        BriskConnStatus.slow => const Duration(milliseconds: 1800),
        BriskConnStatus.retrying => const Duration(milliseconds: 1450),
        BriskConnStatus.error => const Duration(milliseconds: 1950),
        BriskConnStatus.offline => const Duration(milliseconds: 1000),
      };

  bool get _shouldAnimate =>
      widget.animate && widget.status != BriskConnStatus.offline;

  @override
  void initState() {
    super.initState();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(BriskConnectivityIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status != widget.status) {
      _controller.duration = _durationFor(widget.status);
    }
    if (oldWidget.status != widget.status || oldWidget.animate != widget.animate) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    if (_shouldAnimate) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      if (_controller.isAnimating) _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final resolvedColor = widget.color ??
        switch (widget.status) {
          BriskConnStatus.connected => const Color(0xFF2ECC71),
          BriskConnStatus.connecting => const Color(0xFF2EA6FF),
          BriskConnStatus.reconnecting => const Color(0xFF38BDF8),
          BriskConnStatus.slow => const Color(0xFFE59738),
          BriskConnStatus.retrying => const Color(0xFFF5A524),
          BriskConnStatus.error => const Color(0xFFE86C74),
          BriskConnStatus.offline => const Color(0xFFD98288),
        };

    return RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _ConnectivityIconPainter(
          animation: _controller,
          status: widget.status,
          color: resolvedColor,
          animate: widget.animate,
        ),
      ),
    );
  }
}

class _ConnectivityIconPainter extends CustomPainter {
  _ConnectivityIconPainter({
    required this.animation,
    required this.status,
    required this.color,
    required this.animate,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final BriskConnStatus status;
  final Color color;
  final bool animate;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final t = animate ? animation.value : 0.0;
    final strokeWidth = (s * 0.088).clamp(1.25, 2.2);

    switch (status) {
      case BriskConnStatus.connected:
        final nodeCenter = Offset(center.dx, size.height * 0.69);
        final breath = animate ? 0.5 + 0.5 * math.sin(t * math.pi * 2) : 0.6;
        final waveBreath =
            animate ? 0.5 + 0.5 * math.sin((t - 0.16) * math.pi * 2) : 0.78;

        // Soft emerald radial glow centered tightly behind the base dot.
        final glowRadius = s * (0.18 + breath * 0.06);
        canvas.drawCircle(
          nodeCenter,
          glowRadius,
          Paint()
            ..shader = RadialGradient(
              colors: [
                color.withValues(alpha: color.a * (0.30 + breath * 0.16)),
                color.withValues(alpha: 0.0),
              ],
            ).createShader(Rect.fromCircle(center: nodeCenter, radius: glowRadius)),
        );

        // Two clean symmetrical signal arcs matching header stroke weight.
        final innerRect = Rect.fromCircle(center: nodeCenter, radius: s * 0.255);
        canvas.drawArc(
          innerRect,
          -math.pi * 0.78,
          math.pi * 0.56,
          false,
          Paint()
            ..color = color.withValues(alpha: color.a * (0.82 + breath * 0.18))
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
            ..color = color.withValues(alpha: color.a * (0.48 + waveBreath * 0.42))
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth * 0.96
            ..strokeCap = StrokeCap.round,
        );

        // Crisp core emerald node.
        canvas.drawCircle(
          nodeCenter,
          s * (0.078 + breath * 0.009),
          Paint()..color = color,
        );

      case BriskConnStatus.connecting:
      case BriskConnStatus.reconnecting:
        // Single calm expanding ripple ring so 18px icons stay airy.
        final ripplePhase = animate ? t : 0.35;
        final eased = Curves.easeOutCubic.transform(ripplePhase);
        final rippleRadius = s * (0.14 + 0.30 * eased);
        final fadeIn = ripplePhase < 0.16 ? (ripplePhase / 0.16) : 1.0;
        final rippleAlpha = (1.0 - eased) * fadeIn * 0.55;
        canvas.drawCircle(
          center,
          rippleRadius,
          Paint()
            ..color = color.withValues(alpha: color.a * rippleAlpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth * 0.85,
        );

        // Balanced rotating orbital arc.
        final arcRect = Rect.fromCircle(center: center, radius: s * 0.34);
        canvas.save();
        canvas.translate(center.dx, center.dy);
        canvas.rotate(t * math.pi * 2);
        canvas.translate(-center.dx, -center.dy);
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
            ..color = color.withValues(alpha: color.a * 0.40)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth * 0.92
            ..strokeCap = StrokeCap.round,
        );
        canvas.restore();

        // Calm centered node.
        final corePulse = animate ? 0.5 + 0.5 * math.sin(t * math.pi * 2) : 0.65;
        canvas.drawCircle(
          center,
          s * (0.072 + corePulse * 0.015),
          Paint()..color = color,
        );

      case BriskConnStatus.slow:
      case BriskConnStatus.retrying:
        final pulse = animate ? 0.5 + 0.5 * math.sin(t * math.pi * 2) : 0.6;
        final lagPulse =
            animate ? 0.5 + 0.5 * math.sin((t - 0.28) * math.pi * 2) : 0.35;
        final nodeCenter = Offset(center.dx, size.height * 0.69);

        final innerRect = Rect.fromCircle(center: nodeCenter, radius: s * 0.255);
        canvas.drawArc(
          innerRect,
          -math.pi * 0.78,
          math.pi * 0.56,
          false,
          Paint()
            ..color = color.withValues(alpha: color.a * (0.58 + pulse * 0.40))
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
            ..color = color.withValues(alpha: color.a * (0.20 + lagPulse * 0.46))
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth * 0.96
            ..strokeCap = StrokeCap.round,
        );

        canvas.drawCircle(
          nodeCenter,
          s * (0.078 + pulse * 0.010),
          Paint()..color = color,
        );

      case BriskConnStatus.error:
        final pulse = animate ? 0.5 + 0.5 * math.sin(t * math.pi * 2) : 0.5;
        final arcRect = Rect.fromCircle(center: center, radius: s * 0.36);

        // Minimal broken signal ring with soft subtle breathing alpha.
        canvas.drawArc(
          arcRect,
          math.pi * 0.66,
          math.pi * 0.84,
          false,
          Paint()
            ..color = color.withValues(alpha: color.a * (0.84 + pulse * 0.16))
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
            ..color = color.withValues(alpha: color.a * (0.54 + pulse * 0.24))
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth * 0.96
            ..strokeCap = StrokeCap.round,
        );

        // Crisp minimal exclamation mark centered inside the ring.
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
          ..color = color.withValues(alpha: color.a * 0.90)
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round;

        // Muted signal arcs matching the connected silhouette, cleanly crossed.
        final innerRect = Rect.fromCircle(center: nodeCenter, radius: s * 0.255);
        canvas.drawArc(
          innerRect,
          -math.pi * 0.78,
          math.pi * 0.56,
          false,
          Paint()
            ..color = color.withValues(alpha: color.a * 0.42)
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
            ..color = color.withValues(alpha: color.a * 0.30)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth * 0.96
            ..strokeCap = StrokeCap.round,
        );

        canvas.drawCircle(
          nodeCenter,
          s * 0.072,
          Paint()..color = color.withValues(alpha: color.a * 0.52),
        );

        // Clean diagonal slash spanning harmoniously through the glyph box.
        canvas.drawLine(
          Offset(size.width * 0.22, size.height * 0.24),
          Offset(size.width * 0.78, size.height * 0.76),
          slashPaint,
        );
    }
  }

  @override
  bool shouldRepaint(_ConnectivityIconPainter oldDelegate) =>
      oldDelegate.status != status ||
      oldDelegate.color != color ||
      oldDelegate.animate != animate;
}

/// Refined custom vector voice-call handset glyph with subtle animated
/// ringing wave arcs when [ringing] is true.
class BriskVoiceCallGlyph extends StatefulWidget {
  const BriskVoiceCallGlyph({
    super.key,
    this.size = 20,
    this.color,
    this.waveColor,
    this.ringing = false,
    this.animate = true,
  });

  final double size;
  final Color? color;
  final Color? waveColor;
  final bool ringing;
  final bool animate;

  @override
  State<BriskVoiceCallGlyph> createState() => _BriskVoiceCallGlyphState();
}

class _BriskVoiceCallGlyphState extends State<BriskVoiceCallGlyph>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1450),
  );

  bool get _shouldAnimate => widget.ringing && widget.animate;

  @override
  void initState() {
    super.initState();
    if (_shouldAnimate) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(BriskVoiceCallGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_shouldAnimate) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      if (_controller.isAnimating) _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fallback = Theme.of(context).iconTheme.color ?? const Color(0xFF8AA0B4);
    final resolvedColor = widget.color ?? fallback;
    final resolvedWave = widget.waveColor ?? resolvedColor;

    return RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _VoiceCallGlyphPainter(
          animation: _controller,
          color: resolvedColor,
          waveColor: resolvedWave,
          ringing: widget.ringing,
          animate: widget.animate,
        ),
      ),
    );
  }
}

class _VoiceCallGlyphPainter extends CustomPainter {
  _VoiceCallGlyphPainter({
    required this.animation,
    required this.color,
    required this.waveColor,
    required this.ringing,
    required this.animate,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final Color color;
  final Color waveColor;
  final bool ringing;
  final bool animate;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final t = animate ? animation.value : 0.0;
    final shift = ringing ? Offset(-s * 0.07, s * 0.06) : Offset.zero;

    // Gentle damped ring tilt on the handset during ringing burst.
    final angle = (ringing && animate && t < 0.56)
        ? math.sin((t / 0.56) * math.pi * 6) * 0.095 * (1.0 - t / 0.56)
        : 0.0;

    canvas.save();
    canvas.translate(size.width * 0.5 + shift.dx, size.height * 0.5 + shift.dy);
    canvas.rotate(angle);
    canvas.translate(-size.width * 0.5, -size.height * 0.5);

    // Smooth classic rounded handset silhouette normalized to 24x24 box.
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
      final strokeWidth = (s * 0.088).clamp(1.2, 2.2);
      for (var i = 0; i < 2; i++) {
        final phase = animate ? (t + i * 0.24) % 1.0 : (i == 0 ? 0.35 : 0.7);
        final alpha = animate
            ? math.max(0.0, math.sin(phase * math.pi)) * (i == 0 ? 0.92 : 0.64)
            : (i == 0 ? 0.85 : 0.50);
        final radius = s * (i == 0 ? 0.30 : 0.44) +
            (animate ? s * 0.045 * phase : 0.0);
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
      oldDelegate.ringing != ringing ||
      oldDelegate.animate != animate;
}

/// Crisp rounded video-camera glyph with an optional breathing live indicator.
class BriskVideoCallGlyph extends StatefulWidget {
  const BriskVideoCallGlyph({
    super.key,
    this.size = 20,
    this.color,
    this.live = false,
    this.liveColor = const Color(0xFF2ECC71),
    this.animate = true,
  });

  final double size;
  final Color? color;
  final bool live;
  final Color liveColor;
  final bool animate;

  @override
  State<BriskVideoCallGlyph> createState() => _BriskVideoCallGlyphState();
}

class _BriskVideoCallGlyphState extends State<BriskVideoCallGlyph>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1700),
  );

  bool get _shouldAnimate => widget.live && widget.animate;

  @override
  void initState() {
    super.initState();
    if (_shouldAnimate) _controller.repeat();
  }

  @override
  void didUpdateWidget(BriskVideoCallGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_shouldAnimate) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      if (_controller.isAnimating) _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fallback = Theme.of(context).iconTheme.color ?? const Color(0xFF8AA0B4);
    final resolvedColor = widget.color ?? fallback;

    return RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _VideoCallGlyphPainter(
          animation: _controller,
          color: resolvedColor,
          live: widget.live,
          liveColor: widget.liveColor,
          animate: widget.animate,
        ),
      ),
    );
  }
}

class _VideoCallGlyphPainter extends CustomPainter {
  _VideoCallGlyphPainter({
    required this.animation,
    required this.color,
    required this.live,
    required this.liveColor,
    required this.animate,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final Color color;
  final bool live;
  final Color liveColor;
  final bool animate;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final sc = s / 24.0;
    final t = animate ? animation.value : 0.0;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    // Slight downward shift when live dot sits cleanly at the top-right corner.
    final yOffset = live ? 1.2 * sc : 0.0;

    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(2.2 * sc, 6.2 * sc + yOffset, 13.4 * sc, 11.6 * sc),
      Radius.circular(3.2 * sc),
    );
    canvas.drawRRect(bodyRect, paint);

    // Rounded lens hood wing on the right side.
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

    // Subtle crisp glass lens glint inside camera body.
    canvas.drawCircle(
      Offset(7.1 * sc, 10.2 * sc + yOffset),
      1.35 * sc,
      Paint()..color = Colors.white.withValues(alpha: 0.28),
    );

    if (live) {
      final dotCenter = Offset(19.0 * sc, 4.6 * sc);
      final pulse = animate ? 0.5 + 0.5 * math.sin(t * math.pi * 2) : 0.55;
      canvas.drawCircle(
        dotCenter,
        (3.4 + pulse * 1.45) * sc,
        Paint()
          ..color = liveColor.withValues(alpha: liveColor.a * (0.20 + (1 - pulse) * 0.24)),
      );
      canvas.drawCircle(
        dotCenter,
        2.35 * sc,
        Paint()..color = liveColor,
      );
    }
  }

  @override
  bool shouldRepaint(_VideoCallGlyphPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.live != live ||
      oldDelegate.liveColor != liveColor ||
      oldDelegate.animate != animate;
}

/// Balanced multi-member stage glyph that animates into crisp equalizer bars
/// when [active] is true.
class BriskGroupCallGlyph extends StatefulWidget {
  const BriskGroupCallGlyph({
    super.key,
    this.size = 20,
    this.color,
    this.barColor,
    this.active = false,
    this.animate = true,
  });

  final double size;
  final Color? color;
  final Color? barColor;
  final bool active;
  final bool animate;

  @override
  State<BriskGroupCallGlyph> createState() => _BriskGroupCallGlyphState();
}

class _BriskGroupCallGlyphState extends State<BriskGroupCallGlyph>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1480),
  );

  bool get _shouldAnimate => widget.active && widget.animate;

  @override
  void initState() {
    super.initState();
    if (_shouldAnimate) _controller.repeat();
  }

  @override
  void didUpdateWidget(BriskGroupCallGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_shouldAnimate) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      if (_controller.isAnimating) _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fallback = Theme.of(context).iconTheme.color ?? const Color(0xFF8AA0B4);
    final resolvedColor = widget.color ?? fallback;
    final resolvedBarColor = widget.barColor ?? resolvedColor;

    return RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _GroupCallGlyphPainter(
          animation: _controller,
          color: resolvedColor,
          barColor: resolvedBarColor,
          active: widget.active,
          animate: widget.animate,
        ),
      ),
    );
  }
}

class _GroupCallGlyphPainter extends CustomPainter {
  _GroupCallGlyphPainter({
    required this.animation,
    required this.color,
    required this.barColor,
    required this.active,
    required this.animate,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final Color color;
  final Color barColor;
  final bool active;
  final bool animate;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final sc = s / 24.0;
    final t = animate ? animation.value : 0.0;

    if (!active) {
      final primary = Paint()
        ..color = color
        ..style = PaintingStyle.fill;
      final flank = Paint()
        ..color = color.withValues(alpha: color.a * 0.72)
        ..style = PaintingStyle.fill;

      // Left flanking member.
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

      // Right flanking member.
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

      // Foreground center member.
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

    // Active stage: 5 balanced animated equalizer bars over a calm horizon arc.
    const barCount = 5;
    const baseHeights = [0.34, 0.62, 0.88, 0.56, 0.30];
    const phaseOffsets = [0.0, 0.22, 0.41, 0.63, 0.82];
    const speeds = [1.0, 2.0, 1.0, 2.0, 1.0];

    final barWidth = 2.2 * sc;
    final step = 3.95 * sc;
    final startX = 12.0 * sc - step * 2.0;
    final centerY = 10.6 * sc;
    final maxBarH = 14.2 * sc;
    final minBarH = 3.2 * sc;

    for (var i = 0; i < barCount; i++) {
      final osc = animate
          ? 0.5 + 0.5 * math.sin((t * speeds[i] + phaseOffsets[i]) * math.pi * 2)
          : 0.55;
      final weight = baseHeights[i] * (0.48 + 0.52 * osc);
      final h = minBarH + (maxBarH - minBarH) * weight;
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

    // Quiet rounded stage base arc connecting the multi-member wave.
    final baseArc = Path()
      ..moveTo(5.6 * sc, 19.6 * sc)
      ..quadraticBezierTo(12.0 * sc, 21.6 * sc, 18.4 * sc, 19.6 * sc);
    canvas.drawPath(
      baseArc,
      Paint()
        ..color = color.withValues(alpha: color.a * 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.6 * sc).clamp(1.1, 2.2)
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_GroupCallGlyphPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.barColor != barColor ||
      oldDelegate.active != active ||
      oldDelegate.animate != animate;
}

/// Crisp balanced compose-message outline glyph: rounded square with an open
/// upper-right corner and a diagonal writing pen aligned to a 24x24 grid.
///
/// Matches desktop chat header proportions cleanly across `18–22px` sizes.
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
    final fallback = Theme.of(context).iconTheme.color ?? const Color(0xFF8AA0B4);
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
    final strokeWidth = (s * 0.088).clamp(1.25, 2.2);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Rounded square frame with clean open top-right corner for the pen.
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

    // Diagonal writing pen with balanced rounded cap and tapered nib.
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

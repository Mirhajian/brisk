import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../design/design_system.dart';

/// Renders the exact vector mark from `docs/brand/Brisk.svg` with a
/// deterministic calligraphic ribbon stroke-mask reveal driven by [progress]
/// in `[0.0, 1.0]`.
///
/// - `progress <= 0.0`: paints nothing (clean canvas).
/// - `0.0 < progress < 1.0`: uses a single `canvas.saveLayer` to paint the
///   5 exact SVG gradient paths and masks them with `PathMetrics.extractPath`
///   drawn as a rounded stroke using [BlendMode.dstIn].
/// - `progress >= 1.0`: skips `saveLayer` and masking completely and paints
///   the exact unmodified 5 original gradient paths so the final frame is
///   identical to `docs/brand/Brisk.svg`.
class BriskLogoReveal extends StatelessWidget {
  const BriskLogoReveal({
    super.key,
    required this.progress,
    this.size = 120,
  });

  /// Reveal progress clamped to `[0.0, 1.0]`.
  final double progress;

  /// Bounding square dimension in logical pixels (aspect ratio preserved).
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = progress.clamp(0.0, 1.0);
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _BriskLogoPainter(progress: p),
        ),
      ),
    );
  }
}

class _BriskLogoPainter extends CustomPainter {
  const _BriskLogoPainter({required this.progress});

  final double progress;

  // Exact SVG viewBox from docs/brand/Brisk.svg ("0 0 422.71 396.73").
  static const double _viewBoxWidth = 422.71;
  static const double _viewBoxHeight = 396.73;

  // Thick rounded mask stroke width in viewBox units.
  // Max boundary distance from any of the 5 SVG paths to _ribbonGuide is 32.66
  // (radius 37.0 leaves >= 4.34 units of margin, preventing any pop at 1.0).
  static const double _maskStrokeWidth = 74.0;

  // --- Exact 5 SVG paths translated 1:1 from docs/brand/Brisk.svg ---

  static final Path _cls4Path = Path()
    ..moveTo(395.93, 226.27)
    ..cubicTo(379.48, 225.86, 353.57, 227.88, 353.25, 227.7)
    ..cubicTo(342.2, 205.35, 323.31, 186.9, 299.73, 178.41)
    ..cubicTo(305.37, 174.38, 311.52, 171.14, 317.13, 167.06)
    ..cubicTo(388.66, 115.1, 383.64, 28.31, 292.46, 5.49)
    ..cubicTo(205.77, -16.21, 68.22, 27.75, 29.82, 113.83)
    ..cubicTo(16.76, 143.11, 15.19, 193.44, 54.93, 201.35)
    ..cubicTo(66.77, 203.71, 87.2, 202.35, 92.14, 189.38)
    ..cubicTo(55.24, 178.45, 65.72, 134.05, 81.24, 109.05)
    ..cubicTo(115.26, 54.23, 201.85, 20.88, 264.03, 36.58)
    ..cubicTo(333.74, 54.16, 319.71, 125.48, 271.11, 158.72)
    ..cubicTo(269.18, 160.04, 263.12, 164.35, 261.39, 164.79)
    ..cubicTo(259.44, 165.3, 254.77, 163.9, 252.47, 163.84)
    ..cubicTo(234.47, 163.32, 193.4, 166.05, 192.56, 191.3)
    ..cubicTo(191.62, 219.52, 235.15, 210.62, 251.31, 205.7)
    ..cubicTo(255.56, 204.41, 263.84, 200.33, 267.3, 199.86)
    ..cubicTo(270.14, 199.48, 278.71, 204.66, 281.16, 206.58)
    ..cubicTo(289.88, 213.45, 297.21, 224.98, 299.02, 235.89)
    ..cubicTo(250.41, 247.74, 196.9, 262.63, 158.22, 295.79)
    ..cubicTo(113.68, 333.95, 118.6, 389.32, 183.03, 395.96)
    ..cubicTo(188.6, 396.53, 194.19, 396.79, 199.79, 396.73)
    ..cubicTo(261.5, 396.12, 323.63, 358.11, 348.58, 301.65)
    ..cubicTo(352.54, 292.68, 354.01, 283.08, 357.41, 274.77)
    ..cubicTo(359.2, 270.37, 359.11, 247.28, 359.11, 247.28)
    ..lineTo(409.79, 234.37)
    ..cubicTo(412.98, 233.57, 416.09, 232.51, 419.1, 231.21)
    ..lineTo(422.72, 229.66)
    ..cubicTo(422.72, 229.66, 414.0, 226.75, 395.94, 226.27)
    ..close()
    ..moveTo(252.32, 342.94)
    ..cubicTo(235.39, 354.5, 202.91, 367.35, 183.58, 356.4)
    ..cubicTo(164.29, 345.48, 183.75, 324.14, 194.25, 314.61)
    ..cubicTo(222.83, 288.69, 263.61, 273.61, 300.39, 263.73)
    ..cubicTo(298.07, 296.35, 278.9, 324.82, 252.33, 342.95)
    ..close();

  static final Path _cls3Path = Path()
    ..moveTo(217.13, 277.48)
    ..cubicTo(198.21, 288.84, 175.06, 304.37, 160.6, 323.41)
    ..cubicTo(148.83, 338.91, 147.95, 360.45, 159.59, 376.07)
    ..cubicTo(166.64, 385.54, 178.86, 393.92, 199.86, 396.51)
    ..lineTo(216.43, 358.7)
    ..cubicTo(204.55, 361.43, 192.62, 361.52, 183.56, 356.4)
    ..cubicTo(164.27, 345.48, 183.73, 324.14, 194.23, 314.61)
    ..cubicTo(222.81, 288.69, 263.59, 273.61, 300.37, 263.73)
    ..cubicTo(300.37, 263.73, 315.35, 258.2, 359.09, 247.28)
    ..lineTo(409.77, 234.37)
    ..cubicTo(412.96, 233.57, 416.07, 232.51, 419.08, 231.21)
    ..lineTo(422.7, 229.66)
    ..cubicTo(422.7, 229.66, 296.03, 230.14, 217.13, 277.48)
    ..close();

  static final Path _cls2Path = Path()
    ..moveTo(220.91, 63.56)
    ..cubicTo(226.58, 63.13, 233.06, 63.41, 238.41, 65.5)
    ..cubicTo(240.7, 66.39, 245.55, 69.23, 244.75, 72.15)
    ..cubicTo(244.44, 73.27, 234.03, 80.1, 231.97, 81.9)
    ..cubicTo(197.35, 112.17, 173.31, 194.22, 155.23, 237.91)
    ..cubicTo(137.29, 281.25, 106.25, 356.45, 55.1, 367.23)
    ..cubicTo(38.58, 370.71, 18.5, 367.96, 7.13, 354.32)
    ..cubicTo(3.67, 350.17, -1.7, 339.81, 0.54, 334.49)
    ..cubicTo(2.35, 330.21, 7.87, 334.97, 10.79, 336.12)
    ..cubicTo(49.65, 351.39, 76.18, 297.62, 89.37, 269.91)
    ..cubicTo(107.45, 231.93, 121.36, 192.0, 138.28, 153.51)
    ..cubicTo(153.83, 118.11, 176.41, 66.95, 220.92, 63.57)
    ..close();

  static final Path _cls1Path = Path()
    ..moveTo(200.5, 396.58)
    ..lineTo(199.78, 396.72)
    ..cubicTo(194.18, 396.78, 188.59, 396.52, 183.02, 395.95)
    ..cubicTo(118.6, 389.31, 113.68, 333.94, 158.21, 295.78)
    ..cubicTo(196.89, 262.62, 250.4, 247.73, 299.01, 235.88)
    ..cubicTo(299.01, 235.88, 316.29, 232.94, 353.24, 227.69)
    ..cubicTo(353.56, 227.87, 379.47, 225.85, 395.92, 226.26)
    ..cubicTo(413.98, 226.74, 422.7, 229.65, 422.7, 229.65)
    ..cubicTo(422.7, 229.65, 296.04, 230.12, 217.13, 277.47)
    ..cubicTo(198.21, 288.83, 175.06, 304.35, 160.6, 323.39)
    ..cubicTo(148.82, 338.9, 147.95, 360.43, 159.58, 376.05)
    ..cubicTo(166.71, 385.63, 179.1, 394.07, 200.49, 396.57)
    ..close();

  static final Path _cls5Path = Path()
    ..moveTo(194.38, 195.19)
    ..cubicTo(194.38, 195.19, 232.09, 187.45, 259.8, 166.52)
    ..cubicTo(259.8, 166.52, 237.68, 190.32, 194.38, 195.19)
    ..close();

  // --- Exact 4 linearGradients + 1 solid fill from docs/brand/Brisk.svg ---

  static final Paint _cls4Paint = Paint()
    ..isAntiAlias = true
    ..shader = ui.Gradient.linear(
      const Offset(222.13, 3.58),
      const Offset(222.13, 404.74),
      const [
        Color(0xFF0078F8),
        Color(0xFF0055F2),
        Color(0xFF0244F3),
      ],
      const [0.0, 0.5, 1.0],
      TileMode.clamp,
    );

  static final Paint _cls3Paint = Paint()
    ..isAntiAlias = true
    ..shader = ui.Gradient.linear(
      const Offset(364.87, 233.53),
      const Offset(208.0, 337.09),
      const [
        Color(0xFF00B8F7),
        Color(0xFF02AFF6),
        Color(0xFF0244F2),
      ],
      const [0.0, 0.5, 0.91],
      TileMode.clamp,
    );

  static final Paint _cls2Paint = Paint()
    ..isAntiAlias = true
    ..shader = ui.Gradient.linear(
      const Offset(65.0, 335.74),
      const Offset(162.71, 111.25),
      const [
        Color(0xFF003EED),
        Color(0xFF0163F8),
      ],
      const [0.0, 1.0],
      TileMode.clamp,
    );

  static final Paint _cls1Paint = Paint()
    ..isAntiAlias = true
    ..shader = ui.Gradient.linear(
      const Offset(145.94, 358.28),
      const Offset(411.48, 232.78),
      const [
        Color(0xFF00A8F2),
        Color(0xFF9CE6FE),
      ],
      const [0.0, 1.0],
      TileMode.clamp,
    );

  static final Paint _cls5Paint = Paint()
    ..isAntiAlias = true
    ..color = const Color(0xFF0082FA);

  // Hand-made continuous calligraphic ribbon guide in viewBox space:
  // 1) Bottom-left tail sweeping up the left stem (.cls-2).
  // 2) Upper loop of .cls-4 -> center crease (.cls-5) -> lower bowl (.cls-4/.cls-3)
  //    -> sweeping out across the bright cyan swoosh (.cls-1).
  static final Path _ribbonGuide = Path()
    // Contour 1: .cls-2 stem
    ..moveTo(8, 344)
    ..cubicTo(22, 360, 50, 360, 76, 336)
    ..cubicTo(112, 302, 132, 224, 154, 168)
    ..cubicTo(174, 120, 200, 80, 226, 70)
    // Contour 2: upper loop -> crease -> lower bowl -> cyan swoosh
    ..moveTo(66, 190)
    ..cubicTo(38, 174, 36, 122, 72, 76)
    ..cubicTo(116, 22, 212, 6, 292, 26)
    ..cubicTo(354, 42, 358, 106, 300, 154)
    ..cubicTo(270, 178, 232, 186, 202, 190)
    ..cubicTo(242, 186, 282, 186, 314, 214)
    ..cubicTo(342, 240, 338, 288, 310, 330)
    ..cubicTo(274, 380, 192, 390, 156, 358)
    ..cubicTo(140, 344, 152, 316, 186, 290)
    ..cubicTo(236, 252, 318, 238, 420, 229);

  static final List<ui.PathMetric> _guideMetrics =
      _ribbonGuide.computeMetrics().toList(growable: false);

  static final double _guideTotalLength = _guideMetrics.fold<double>(
    0.0,
    (sum, metric) => sum + metric.length,
  );

  static final Paint _maskStrokePaint = Paint()
    ..isAntiAlias = true
    ..style = PaintingStyle.stroke
    ..strokeWidth = _maskStrokeWidth
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..color = const Color(0xFFFFFFFF);

  static final Paint _dstInLayerPaint = Paint()
    ..blendMode = BlendMode.dstIn;

  static const Rect _layerBounds = Rect.fromLTWH(
    -4.0,
    -4.0,
    _viewBoxWidth + 8.0,
    _viewBoxHeight + 8.0,
  );

  void _paintExactEmblem(Canvas canvas) {
    canvas.drawPath(_cls4Path, _cls4Paint);
    canvas.drawPath(_cls3Path, _cls3Paint);
    canvas.drawPath(_cls2Path, _cls2Paint);
    canvas.drawPath(_cls1Path, _cls1Paint);
    canvas.drawPath(_cls5Path, _cls5Paint);
  }

  Path _extractGuidePrefix(double targetLength) {
    final extracted = Path();
    var remaining = targetLength;
    for (final metric in _guideMetrics) {
      if (remaining <= 0) break;
      final segLen = metric.length;
      if (remaining >= segLen) {
        extracted.addPath(metric.extractPath(0.0, segLen), Offset.zero);
        remaining -= segLen;
      } else {
        extracted.addPath(metric.extractPath(0.0, remaining), Offset.zero);
        break;
      }
    }
    return extracted;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0.0) return;

    final sx = size.width / _viewBoxWidth;
    final sy = size.height / _viewBoxHeight;
    final scale = sx < sy ? sx : sy;
    final dx = (size.width - _viewBoxWidth * scale) * 0.5;
    final dy = (size.height - _viewBoxHeight * scale) * 0.5;

    canvas.save();
    canvas.translate(dx, dy);
    canvas.scale(scale, scale);

    if (progress >= 1.0) {
      // Exact unmodified SVG vectors — zero saveLayer, zero mask.
      _paintExactEmblem(canvas);
      canvas.restore();
      return;
    }

    canvas.saveLayer(_layerBounds, Paint());
    _paintExactEmblem(canvas);
    // Use an inner dstIn saveLayer so Skia/Impeller clears ALL unrevealed
    // pixels outside the stroke bounds (not just inside the stroke bbox).
    canvas.saveLayer(_layerBounds, _dstInLayerPaint);
    canvas.drawPath(
      _extractGuidePrefix(_guideTotalLength * progress),
      _maskStrokePaint,
    );
    canvas.restore();
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BriskLogoPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

/// Startup-synced cold-start logo overlay for Brisk.
///
/// Never delays startup:
/// - If [isReady] is already `true` on initial mount, renders [child] directly
///   with zero overlay and zero delay.
/// - While `!isReady`, shows the exact vector ribbon reveal (`~720 ms`,
///   `Curves.easeInOutCubic`), or static `progress: 1.0` under reduce-motion or
///   when [enabled] is `false`.
/// - The instant [isReady] flips from `false` to `true`, immediately starts a
///   crisp `140 ms` fade-out without waiting for the draw animation to finish.
class BriskLaunchLogoOverlay extends StatefulWidget {
  const BriskLaunchLogoOverlay({
    super.key,
    required this.child,
    required this.isReady,
    this.enabled = true,
    this.isPersian,
  });

  final Widget child;
  final bool isReady;
  final bool enabled;
  final bool? isPersian;

  @override
  State<BriskLaunchLogoOverlay> createState() => _BriskLaunchLogoOverlayState();
}

class _BriskLaunchLogoOverlayState extends State<BriskLaunchLogoOverlay>
    with TickerProviderStateMixin {
  static const Duration _drawDuration = Duration(milliseconds: 720);
  static const Duration _fadeDuration = Duration(milliseconds: 140);

  late final AnimationController _drawCtrl;
  late final AnimationController _fadeCtrl;
  late bool _done;
  bool _fadingOut = false;
  bool _drawStarted = false;
  bool _motionEnabled = true;

  @override
  void initState() {
    super.initState();
    _done = widget.isReady;
    _drawCtrl = AnimationController(vsync: this, duration: _drawDuration);
    _fadeCtrl = AnimationController(vsync: this, duration: _fadeDuration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          _drawCtrl.stop();
          setState(() => _done = true);
        }
      });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotionState();
  }

  @override
  void didUpdateWidget(covariant BriskLaunchLogoOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncMotionState();
    if (!_done && !_fadingOut && !oldWidget.isReady && widget.isReady) {
      if (!_motionEnabled) {
        _drawCtrl.stop();
        _fadeCtrl.stop();
        _done = true;
      } else {
        _fadingOut = true;
        _fadeCtrl.forward(from: 0.0);
      }
    }
  }

  void _syncMotionState() {
    if (_done) return;
    _motionEnabled = widget.enabled && !MediaQuery.disableAnimationsOf(context);
    if (!_motionEnabled) {
      _drawCtrl.stop();
      _drawCtrl.value = 1.0;
      if (widget.isReady) {
        _fadeCtrl.stop();
        _done = true;
      }
      return;
    }
    if (!widget.isReady && !_fadingOut && !_drawStarted) {
      _drawStarted = true;
      _drawCtrl.forward();
    }
  }

  @override
  void dispose() {
    _drawCtrl.dispose();
    _fadeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return widget.child;

    final c = context.briskColors;
    final bg = c.canvas;
    final wordCol = c.textPrimary;
    final isPersian = widget.isPersian ??
        (Directionality.maybeOf(context) == TextDirection.rtl ||
            Localizations.maybeLocaleOf(context)?.languageCode == 'fa');
    final wordmark = isPersian ? 'بی\u200cریسک' : 'Brisk';

    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            ignoring: _fadingOut,
            child: Material(
              type: MaterialType.transparency,
              child: AnimatedBuilder(
                animation: Listenable.merge([_drawCtrl, _fadeCtrl]),
                builder: (context, _) {
                  final drawProgress = _motionEnabled
                      ? Curves.easeInOutCubic.transform(_drawCtrl.value)
                      : 1.0;
                  final wordOpacity = _motionEnabled
                      ? Curves.easeOutCubic.transform(
                          (_drawCtrl.value / 0.45).clamp(0.0, 1.0),
                        )
                      : 1.0;
                  final overlayOpacity = _fadingOut
                      ? 1.0 - Curves.easeOutCubic.transform(_fadeCtrl.value)
                      : 1.0;

                  return Opacity(
                    opacity: overlayOpacity,
                    child: ColoredBox(
                      color: bg,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            BriskLogoReveal(
                              progress: drawProgress,
                              size: 112,
                            ),
                            const SizedBox(height: 16),
                            Opacity(
                              opacity: wordOpacity,
                              child: Text(
                                wordmark,
                                style: TextStyle(
                                  fontFamily: BriskType.fontFamily,
                                  fontSize: 28,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: isPersian ? 0.0 : -0.6,
                                  color: wordCol,
                                  decoration: TextDecoration.none,
                                ),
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
          ),
        ),
      ],
    );
  }
}

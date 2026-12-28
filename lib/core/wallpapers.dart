import 'package:flutter/material.dart';

import '../ui/design/brisk_tokens.dart';

/// Calm Brisk-native conversation backdrop options (`DESIGN.md` Section 5).
///
/// Default is solid `canvas` (Porcelain Light / Carbon Slate Dark). Enum names
/// stay stable for persisted user preferences.
enum ChatWallpaper {
  solid('Solid'),
  aurora('Cobalt Mist'),
  dusk('Carbon Slate'),
  forest('Quiet Pine'),
  minimalDots('Fine Dots');

  const ChatWallpaper(this.label);
  final String label;
}

/// Lightweight, GPU-cheap solid and tonal chat backdrops (zero blur, zero glow,
/// zero copycat doodle assets).
class ChatWallpaperLayer extends StatelessWidget {
  const ChatWallpaperLayer({
    super.key,
    required this.wallpaper,
    required this.baseColor,
    required this.accent,
    required this.child,
  });

  final ChatWallpaper wallpaper;
  final Color baseColor;
  final Color accent;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    BoxDecoration? decoration;

    switch (wallpaper) {
      case ChatWallpaper.solid:
        decoration = BoxDecoration(color: baseColor);
      case ChatWallpaper.aurora:
        decoration = BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? [
                    baseColor,
                    Color.alphaBlend(
                      c.brandPrimary.withValues(alpha: 0.08),
                      baseColor,
                    ),
                    Color.alphaBlend(
                      c.glacierAccent.withValues(alpha: 0.06),
                      baseColor,
                    ),
                  ]
                : [
                    baseColor,
                    Color.alphaBlend(
                      c.brandPrimary.withValues(alpha: 0.05),
                      baseColor,
                    ),
                    Color.alphaBlend(
                      c.glacierAccent.withValues(alpha: 0.04),
                      baseColor,
                    ),
                  ],
          ),
        );
      case ChatWallpaper.dusk:
        decoration = BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isDark
                ? const [
                    Color(0xFF0D1117),
                    Color(0xFF111827),
                    Color(0xFF0D1117),
                  ]
                : const [
                    Color(0xFFF4F6F9),
                    Color(0xFFECF1FA),
                    Color(0xFFF4F6F9),
                  ],
          ),
        );
      case ChatWallpaper.forest:
        decoration = BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: isDark
                ? const [
                    Color(0xFF0D1413),
                    Color(0xFF101B19),
                    Color(0xFF0D1117),
                  ]
                : const [
                    Color(0xFFF2F6F4),
                    Color(0xFFEBF2EF),
                    Color(0xFFF4F6F9),
                  ],
          ),
        );
      case ChatWallpaper.minimalDots:
        return Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(
                color: baseColor,
                child: CustomPaint(
                  painter: _DotPatternPainter(
                    color: c.textMuted.withValues(alpha: isDark ? 0.08 : 0.10),
                  ),
                ),
              ),
            ),
            child,
          ],
        );
    }

    return DecoratedBox(decoration: decoration, child: child);
  }
}

class _DotPatternPainter extends CustomPainter {
  const _DotPatternPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    const step = 28.0;
    for (double y = 14; y < size.height; y += step) {
      for (double x = 14; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1.2, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotPatternPainter oldDelegate) =>
      oldDelegate.color != color;
}

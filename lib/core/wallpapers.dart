import 'package:flutter/material.dart';

enum ChatWallpaper {
  solid('Solid'),
  aurora('Aurora'),
  dusk('Dusk'),
  forest('Forest'),
  minimalDots('Dots');

  const ChatWallpaper(this.label);
  final String label;
}

/// Lightweight, GPU-cheap vector and gradient chat wallpapers (zero large image assets).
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
                    Color.alphaBlend(accent.withValues(alpha: 0.14), baseColor),
                    Color.alphaBlend(const Color(0xFF1F7A8C).withValues(alpha: 0.18), baseColor),
                  ]
                : [
                    baseColor,
                    Color.alphaBlend(accent.withValues(alpha: 0.10), baseColor),
                    Color.alphaBlend(const Color(0xFF7FD1B9).withValues(alpha: 0.18), baseColor),
                  ],
          ),
        );
      case ChatWallpaper.dusk:
        decoration = BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isDark
                ? [const Color(0xFF121826), const Color(0xFF1C1B33), const Color(0xFF111827)]
                : [const Color(0xFFF3E8EE), const Color(0xFFE5EAF5), const Color(0xFFDCE7F0)],
          ),
        );
      case ChatWallpaper.forest:
        decoration = BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: isDark
                ? [const Color(0xFF0E1B1A), const Color(0xFF122620), const Color(0xFF0E1621)]
                : [const Color(0xFFE6F2EC), const Color(0xFFDCEBE7), const Color(0xFFE7EEF4)],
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
                    color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.04),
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
        canvas.drawCircle(Offset(x, y), 1.4, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotPatternPainter oldDelegate) => oldDelegate.color != color;
}

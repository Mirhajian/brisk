import 'package:flutter/material.dart';

/// Cinematic cold-start logo motion splash for Brisk.
///
/// Reveals the official Brisk emblem with a soft ambient azure bloom,
/// spring scale settle, diagonal liquid-glass sheen sweep, and rising
/// wordmark before smoothly cross-fading into the workspace.
class BriskLaunchLogoOverlay extends StatefulWidget {
  const BriskLaunchLogoOverlay({
    super.key,
    required this.child,
    this.enabled = true,
  });

  final Widget child;
  final bool enabled;

  @override
  State<BriskLaunchLogoOverlay> createState() => _BriskLaunchLogoOverlayState();
}

class _BriskLaunchLogoOverlayState extends State<BriskLaunchLogoOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late bool _done;

  @override
  void initState() {
    super.initState();
    _done = !widget.enabled;
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1180),
    );
    if (widget.enabled) {
      _ctrl.addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _done = true);
        }
      });
      _ctrl.forward();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return widget.child;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0A1019) : const Color(0xFFF3F7FD);
    final wordCol = isDark ? Colors.white : const Color(0xFF0E1726);

    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _done = true),
            child: AnimatedBuilder(
              animation: _ctrl,
              builder: (context, _) {
                final t = _ctrl.value;
                // 0.0 -> 0.42: spring in; 0.30 -> 0.72: glass sheen sweep; 0.74 -> 1.0: exit fade
                final enterT = (t / 0.42).clamp(0.0, 1.0);
                final scale = 0.72 + 0.28 * Curves.easeOutBack.transform(enterT);
                final tilt = (1.0 - Curves.easeOutCubic.transform(enterT)) * -0.06;
                final logoOpacity = (t / 0.24).clamp(0.0, 1.0);

                final sheenT = ((t - 0.26) / 0.48).clamp(0.0, 1.0);
                final glowOpacity =
                    (Curves.easeOut.transform((t / 0.38).clamp(0.0, 1.0))) *
                        (1.0 - ((t - 0.68) / 0.32).clamp(0.0, 1.0));

                final wordT = ((t - 0.22) / 0.32).clamp(0.0, 1.0);
                final wordOpacity = Curves.easeOutCubic.transform(wordT);
                final wordDy = (1.0 - wordOpacity) * 14.0;

                final exitT = ((t - 0.74) / 0.26).clamp(0.0, 1.0);
                final overlayOpacity = 1.0 - Curves.easeInCubic.transform(exitT);
                final exitScale = 1.0 + Curves.easeInCubic.transform(exitT) * 0.06;

                return Opacity(
                  opacity: overlayOpacity,
                  child: Container(
                    color: bg,
                    alignment: Alignment.center,
                    child: Transform.scale(
                      scale: exitScale,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          // Soft ambient radial azure bloom behind the mark
                          Opacity(
                            opacity: glowOpacity,
                            child: Container(
                              width: 280,
                              height: 280,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: RadialGradient(
                                  colors: [
                                    const Color(0xFF1D9BFF)
                                        .withValues(alpha: isDark ? 0.34 : 0.24),
                                    const Color(0xFF0055F2)
                                        .withValues(alpha: isDark ? 0.14 : 0.08),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Opacity(
                                opacity: logoOpacity,
                                child: Transform.rotate(
                                  angle: tilt,
                                  child: Transform.scale(
                                    scale: scale,
                                    child: ShaderMask(
                                      blendMode: BlendMode.srcATop,
                                      shaderCallback: (bounds) {
                                        final slide = -1.2 + 2.4 * sheenT;
                                        return LinearGradient(
                                          begin: Alignment(slide - 0.5, -1.0),
                                          end: Alignment(slide + 0.5, 1.0),
                                          colors: const [
                                            Color(0x00FFFFFF),
                                            Color(0x88FFFFFF),
                                            Color(0x00FFFFFF),
                                          ],
                                          stops: const [0.35, 0.50, 0.65],
                                        ).createShader(bounds);
                                      },
                                      child: Image.asset(
                                        'assets/logo/brisk_logo.png',
                                        width: 112,
                                        height: 112,
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              Transform.translate(
                                offset: Offset(0, wordDy),
                                child: Opacity(
                                  opacity: wordOpacity,
                                  child: Text(
                                    'Brisk',
                                    style: TextStyle(
                                      fontSize: 28,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.6,
                                      color: wordCol,
                                    ),
                                  ),
                                ),
                              ),
                            ],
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
      ],
    );
  }
}

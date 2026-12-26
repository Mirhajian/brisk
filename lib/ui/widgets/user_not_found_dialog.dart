import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import 'motion.dart';

/// Displays a compact frosted dialog informing the user that a mentioned or
/// requested account does not exist.
Future<void> showUserNotFoundDialog(
  BuildContext context, {
  String? username,
  bool isRtl = false,
  bool animate = true,
}) {
  final cleanUsername = username?.trim().replaceFirst(RegExp(r'^@+'), '');
  final hasUsername = cleanUsername != null && cleanUsername.isNotEmpty;

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: isRtl ? 'بستن پیام' : 'Dismiss dialog',
    barrierColor: Colors.black.withValues(alpha: 0.36),
    transitionDuration:
        animate ? const Duration(milliseconds: 190) : Duration.zero,
    transitionBuilder: (_, anim, _, child) {
      if (!animate) return child;
      final curved = CurvedAnimation(parent: anim, curve: BriskCurves.snappy);
      return FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
    pageBuilder: (ctx, _, _) {
      final p = ctx.palette;
      final isDark = Theme.of(ctx).brightness == Brightness.dark;
      final primaryText = isDark ? Colors.white : const Color(0xFF141B22);
      final borderColor = isDark
          ? Colors.white.withValues(alpha: 0.14)
          : Colors.black.withValues(alpha: 0.09);

      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(ctx).pop(),
          const SingleActivator(LogicalKeyboardKey.enter): () =>
              Navigator.of(ctx).pop(),
        },
        child: Focus(
          autofocus: true,
          child: Directionality(
            textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
            child: Center(
              child: Material(
                color: Colors.transparent,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: SizedBox(
                    width: 304,
                    child: BriskGlassSurface(
                      borderRadius: BorderRadius.circular(20),
                      blurSigma: 24,
                      borderColor: borderColor,
                      borderWidth: 1.0,
                      opacity: isDark ? 0.86 : 0.92,
                      padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Brisk',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                              color: primaryText,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            isRtl
                                ? 'متأسفانه به نظر می‌رسد این کاربر وجود ندارد.'
                                : "Sorry, this user doesn't seem to exist.",
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13.5,
                              height: 1.4,
                              color: primaryText.withValues(alpha: 0.82),
                            ),
                          ),
                          if (hasUsername) ...[
                            const SizedBox(height: 6),
                            Directionality(
                              textDirection: TextDirection.ltr,
                              child: Text(
                                '@$cleanUsername',
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.mutedText.withValues(alpha: 0.85),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 18),
                          PressScale(
                            enabled: animate,
                            pressedScale: 0.96,
                            onTap: () => Navigator.of(ctx).pop(),
                            child: Container(
                              height: 40,
                              decoration: BoxDecoration(
                                color: p.accent,
                                borderRadius: BorderRadius.circular(20),
                                boxShadow: [
                                  BoxShadow(
                                    color: p.accent.withValues(alpha: 0.28),
                                    blurRadius: 12,
                                    offset: const Offset(0, 3),
                                  ),
                                ],
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                isRtl ? 'باشه' : 'OK',
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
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
    },
  );
}

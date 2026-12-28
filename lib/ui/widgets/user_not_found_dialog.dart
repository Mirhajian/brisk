import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../design/design_system.dart';

/// Displays a compact solid-surface dialog informing the user that a mentioned
/// or requested account does not exist (`DESIGN.md` Phase 2C).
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
    barrierColor: context.briskColors.scrim,
    transitionDuration:
        animate ? const Duration(milliseconds: 140) : Duration.zero,
    transitionBuilder: (_, anim, _, child) => animate
        ? FadeTransition(opacity: anim, child: child)
        : child,
    pageBuilder: (ctx, _, _) {
      final c = ctx.briskColors;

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
                  padding: const EdgeInsets.all(BriskSpacing.sp24),
                  child: SizedBox(
                    width: 312,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
                      decoration: BoxDecoration(
                        color: c.elevated,
                        borderRadius: BriskRadius.lg,
                        border: Border.all(color: c.borderSubtle),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: c.surface2,
                                borderRadius: BriskRadius.md,
                                border: Border.all(color: c.borderSubtle),
                              ),
                              child: Icon(
                                LucideIcons.userX,
                                size: 19,
                                color: c.textSecondary,
                              ),
                            ),
                          ),
                          const SizedBox(height: BriskSpacing.sp12),
                          Text(
                            isRtl ? 'کاربر پیدا نشد' : 'User not found',
                            textAlign: TextAlign.center,
                            style: BriskType.sectionTitle(
                              isPersian: isRtl,
                              color: c.textPrimary,
                            ),
                          ),
                          const SizedBox(height: BriskSpacing.sp4),
                          Text(
                            isRtl
                                ? 'متأسفانه به نظر می‌رسد این کاربر وجود ندارد.'
                                : "Sorry, this user doesn't seem to exist.",
                            textAlign: TextAlign.center,
                            style: BriskType.bodyCompact(
                              isPersian: isRtl,
                              color: c.textSecondary,
                            ),
                          ),
                          if (hasUsername) ...[
                            const SizedBox(height: BriskSpacing.sp8),
                            Directionality(
                              textDirection: TextDirection.ltr,
                              child: Text(
                                '@$cleanUsername',
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: BriskType.mono(
                                  fontSize: 12,
                                  color: c.textMuted,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: BriskSpacing.sp20),
                          BriskButton(
                            label: isRtl ? 'باشه' : 'OK',
                            expand: true,
                            isPersian: isRtl,
                            onPressed: () => Navigator.of(ctx).pop(),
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

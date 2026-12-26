import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../state/app_controller.dart';
import 'brisk_icons.dart';
import 'motion.dart';

/// Opens a frosted liquid-glass account switcher popover displaying all signed-in
/// accounts with profile picture previews, active indicator, and Add Account.
Future<void> showAccountSwitcherPopover({
  required BuildContext context,
  required Offset anchor,
  required AppController controller,
}) {
  final size = MediaQuery.sizeOf(context);
  const popWidth = 286.0;
  final left = (anchor.dx - popWidth / 2).clamp(12.0, size.width - popWidth - 12.0);
  final bottom = (size.height - anchor.dy + 12.0).clamp(14.0, size.height - 120.0);

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss account switcher',
    barrierColor: Colors.black.withValues(alpha: 0.14),
    transitionDuration: const Duration(milliseconds: 180),
    transitionBuilder: (_, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: BriskCurves.snappy);
      return FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          alignment: Alignment.bottomCenter,
          child: child,
        ),
      );
    },
    pageBuilder: (ctx, _, _) {
      final p = ctx.palette;
      final s = controller.strings;
      final accounts = controller.accounts;
      final activeId = controller.session?.userId;
      final isDark = Theme.of(ctx).brightness == Brightness.dark;
      final fg = isDark ? Colors.white : const Color(0xFF141B22);

      return Material(
        color: Colors.transparent,
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(ctx).pop(),
                child: const SizedBox.expand(),
              ),
            ),
            Positioned(
              left: left,
              bottom: bottom,
              width: popWidth,
              child: Directionality(
                textDirection: s.direction,
                child: BriskGlassSurface(
                  borderRadius: BorderRadius.circular(16),
                  blurSigma: 22,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
                        child: Text(
                          s.isRtl ? 'حساب‌های کاربری' : 'ACCOUNTS',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: s.isRtl ? 0 : 0.7,
                            color: p.mutedText,
                          ),
                        ),
                      ),
                      for (final acc in accounts) ...[
                        _AccountRow(
                          userId: acc.userId,
                          displayName: controller.profileForAccount(acc.userId)?.displayName,
                          avatarUrl: controller.profileForAccount(acc.userId)?.avatarUrl,
                          controller: controller,
                          active: acc.userId == activeId,
                          textColor: fg,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            if (acc.userId != activeId) {
                              controller.switchAccount(acc.userId);
                            }
                          },
                        ),
                      ],
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        child: Divider(height: 1, color: p.divider),
                      ),
                      InkWell(
                        onTap: () {
                          Navigator.of(ctx).pop();
                          controller.startAddAccount();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                          child: Row(
                            children: [
                              Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: p.accent.withValues(alpha: 0.16),
                                ),
                                child: Icon(Icons.add_rounded, size: 18, color: p.accent),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                s.isRtl ? 'افزودن حساب کاربری' : 'Add Account',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: p.accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _AccountRow extends StatelessWidget {
  const _AccountRow({
    required this.userId,
    required this.displayName,
    required this.avatarUrl,
    required this.controller,
    required this.active,
    required this.textColor,
    required this.onTap,
  });

  final String userId;
  final String? displayName;
  final String? avatarUrl;
  final AppController controller;
  final bool active;
  final Color textColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final cleanLocal = userId.replaceFirst('@', '').split(':').first;
    final title = (displayName != null && displayName!.trim().isNotEmpty)
        ? displayName!.trim()
        : cleanLocal;
    final initials = String.fromCharCodes(title.runes.take(2)).toUpperCase();

    return InkWell(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          color: active ? p.accent.withValues(alpha: 0.14) : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                BriskAvatar(
                  initials: initials.isEmpty ? '?' : initials,
                  color: active ? p.accent : const Color(0xFF5A728A),
                  size: 36,
                  fontSize: 12.5,
                  imageBytes: controller.cachedAvatarBytes(avatarUrl),
                  imageKey: avatarUrl,
                  imageLoader: (avatarUrl != null && avatarUrl!.isNotEmpty)
                      ? () => controller.getAvatarBytes(avatarUrl!)
                      : null,
                ),
                if (active)
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: const Color(0xFF2EA67D),
                        shape: BoxShape.circle,
                        border: Border.all(color: p.sidebarBg, width: 2),
                      ),
                      child: const Icon(Icons.check_rounded, size: 8, color: Colors.white),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      userId,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: p.mutedText),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

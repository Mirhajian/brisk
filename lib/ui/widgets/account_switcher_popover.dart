import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../state/app_controller.dart';
import '../design/design_system.dart';

/// Solid elevated account switcher popover displaying all signed-in accounts
/// with canonical avatars, active indicator, and Add Account (`DESIGN.md` 2C).
Future<void> showAccountSwitcherPopover({
  required BuildContext context,
  required Offset anchor,
  required AppController controller,
}) {
  final reducedMotion = MediaQuery.disableAnimationsOf(context);
  final barrierScrim = context.briskColors.scrim;

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss account switcher',
    barrierColor: barrierScrim,
    transitionDuration:
        reducedMotion ? Duration.zero : const Duration(milliseconds: 140),
    transitionBuilder: (_, anim, _, child) => FadeTransition(
      opacity: anim,
      child: child,
    ),
    pageBuilder: (ctx, _, _) {
      final c = ctx.briskColors;
      final shadow = BriskElevation.floating(Theme.of(ctx).brightness);
      final s = controller.strings;
      final accounts = controller.accounts;
      final activeId = controller.session?.userId;
      final safePadding =
          BriskAnchoredOverlayLayoutDelegate.computeSafePadding(ctx);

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
            CustomSingleChildLayout(
              delegate: BriskAnchoredOverlayLayoutDelegate(
                anchor: anchor,
                safePadding: safePadding,
                preferAbove: true,
              ),
              child: Directionality(
                textDirection: s.direction,
                child: LayoutBuilder(
                  builder: (_, constraints) {
                    final popWidth = math.min(286.0, constraints.maxWidth);
                    return SizedBox(
                      key: const ValueKey('account-switcher-popover'),
                      width: popWidth,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.elevated,
                          borderRadius: BriskRadius.lg,
                          boxShadow: shadow,
                        ),
                        child: ClipRRect(
                          borderRadius: BriskRadius.lg,
                          child: Material(
                            type: MaterialType.transparency,
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Padding(
                                    padding:
                                        const EdgeInsets.fromLTRB(14, 4, 14, 6),
                                    child: Text(
                                      s.isRtl ? 'حساب‌های کاربری' : 'Accounts',
                                      style: BriskType.caption(
                                        isPersian: s.isRtl,
                                        color: c.textMuted,
                                        weight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  for (final acc in accounts) ...[
                                    _AccountRow(
                                      userId: acc.userId,
                                      displayName: controller
                                          .profileForAccount(acc.userId)
                                          ?.displayName,
                                      avatarUrl: controller
                                          .profileForAccount(acc.userId)
                                          ?.avatarUrl,
                                      controller: controller,
                                      active: acc.userId == activeId,
                                      onTap: () {
                                        Navigator.of(ctx).pop();
                                        if (acc.userId != activeId) {
                                          controller.switchAccount(acc.userId);
                                        }
                                      },
                                    ),
                                  ],
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 6,
                                    ),
                                    child: Divider(
                                      height: 1,
                                      color: c.borderSubtle,
                                    ),
                                  ),
                                  InkWell(
                                    onTap: () {
                                      Navigator.of(ctx).pop();
                                      controller.startAddAccount();
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 9,
                                      ),
                                      child: Row(
                                        children: [
                                          Container(
                                            width: 32,
                                            height: 32,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: c.brandSubtle,
                                            ),
                                            child: Icon(
                                              LucideIcons.plus,
                                              size: 16,
                                              color: c.brandText,
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              s.isRtl
                                                  ? 'افزودن حساب کاربری'
                                                  : 'Add account',
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: BriskType.labelStrong(
                                                isPersian: s.isRtl,
                                                color: c.brandText,
                                              ),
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
                      ),
                    );
                  },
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
    required this.onTap,
  });

  final String userId;
  final String? displayName;
  final String? avatarUrl;
  final AppController controller;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final cleanLocal = userId.replaceFirst('@', '').split(':').first;
    final title = (displayName != null && displayName!.trim().isNotEmpty)
        ? displayName!.trim()
        : cleanLocal;
    final initials = BriskAvatarHelper.initialsFor(title);
    final tone = BriskAvatarHelper.toneFor(userId, c);

    return InkWell(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          color: active ? c.surfaceSelected : Colors.transparent,
          borderRadius: BriskRadius.md,
          border: active ? Border.all(color: c.borderSelected) : null,
        ),
        child: Row(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                BriskAvatar(
                  initials: initials,
                  color: tone,
                  size: 36,
                  fontSize: 12.5,
                  imageBytes: controller.cachedAvatarBytes(avatarUrl),
                  imageKey: avatarUrl,
                  imageLoader: (avatarUrl != null && avatarUrl!.isNotEmpty)
                      ? () => controller.getAvatarBytes(avatarUrl!)
                      : null,
                ),
                if (active)
                  PositionedDirectional(
                    end: -1,
                    bottom: -1,
                    child: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: c.statusOnline,
                        shape: BoxShape.circle,
                        border: Border.all(color: c.elevated, width: 2),
                      ),
                      child: const Icon(
                        LucideIcons.check,
                        size: 8,
                        color: Colors.white,
                      ),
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
                    style: BriskType.labelStrong(
                      isPersian: controller.strings.isRtl,
                      color: c.textPrimary,
                    ),
                  ),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      userId,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.micro(
                        color: c.textMuted,
                        tabular: false,
                      ),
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

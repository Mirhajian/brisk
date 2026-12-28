import 'package:flutter/material.dart';

import 'brisk_button.dart';
import 'brisk_tokens.dart';

/// Calm empty state with a single monochrome icon, concise copy, and at most
/// one primary CTA (`DESIGN.md` Section 6).
class BriskEmptyState extends StatelessWidget {
  const BriskEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.isPersian = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool isPersian;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Padding(
          padding: const EdgeInsets.all(BriskSpacing.sp24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 48, color: c.textMuted),
              const SizedBox(height: BriskSpacing.sp16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: BriskType.sectionTitle(
                  isPersian: isPersian,
                  color: c.textPrimary,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: BriskSpacing.sp8),
                Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: BriskType.bodyCompact(
                    isPersian: isPersian,
                    color: c.textSecondary,
                  ),
                ),
              ],
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: BriskSpacing.sp20),
                BriskButton(
                  label: actionLabel!,
                  onPressed: onAction,
                  variant: BriskButtonVariant.primary,
                  isPersian: isPersian,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Static tonal placeholder block — ZERO shimmer, ZERO animation loops.
class BriskSkeletonBlock extends StatelessWidget {
  const BriskSkeletonBlock({
    super.key,
    required this.width,
    required this.height,
    this.borderRadius = BriskRadius.sm,
  });

  final double width;
  final double height;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return ExcludeSemantics(
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: c.surface2,
          borderRadius: borderRadius,
        ),
      ),
    );
  }
}

/// Static tonal loading skeleton matching exact Chat List row geometry (`68px`).
class BriskChatListSkeleton extends StatelessWidget {
  const BriskChatListSkeleton({
    super.key,
    this.itemCount = 6,
    this.semanticsLabel = 'Loading chats',
  });

  final int itemCount;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticsLabel,
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        itemCount: itemCount,
        itemBuilder: (context, index) {
          final titleWidth = 108.0 + (index % 3) * 26.0;
          final previewWidth = 156.0 + (index % 2) * 38.0;
          return SizedBox(
            height: BriskSpacing.chatRowHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: BriskSpacing.sp16,
                vertical: BriskSpacing.sp12,
              ),
              child: Row(
                children: [
                  const BriskSkeletonBlock(
                    width: 44,
                    height: 44,
                    borderRadius: BriskRadius.full,
                  ),
                  const SizedBox(width: BriskSpacing.sp12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: BriskSkeletonBlock(
                                width: titleWidth,
                                height: 13,
                              ),
                            ),
                            const Spacer(),
                            const BriskSkeletonBlock(width: 34, height: 10),
                          ],
                        ),
                        const SizedBox(height: BriskSpacing.sp8),
                        BriskSkeletonBlock(width: previewWidth, height: 11),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Inline actionable error card (`DESIGN.md` Section 6).
class BriskErrorCard extends StatelessWidget {
  const BriskErrorCard({
    super.key,
    required this.message,
    this.retryLabel = 'Retry',
    this.onRetry,
    this.isPersian = false,
  });

  final String message;
  final String retryLabel;
  final VoidCallback? onRetry;
  final bool isPersian;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Semantics(
      liveRegion: true,
      label: message,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(BriskSpacing.sp12),
        decoration: BoxDecoration(
          color: c.statusDangerSubtle,
          borderRadius: BriskRadius.md,
          border: Border.all(color: c.statusDangerBorder, width: 1.0),
        ),
        child: Row(
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 18,
              color: c.statusDangerText,
            ),
            const SizedBox(width: BriskSpacing.sp8),
            Expanded(
              child: Text(
                message,
                style: BriskType.bodyCompact(
                  isPersian: isPersian,
                  color: c.statusDangerText,
                ),
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(width: BriskSpacing.sp8),
              BriskButton(
                label: retryLabel,
                onPressed: onRetry,
                variant: BriskButtonVariant.secondary,
                compact: true,
                isPersian: isPersian,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

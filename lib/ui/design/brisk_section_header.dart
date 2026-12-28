import 'package:flutter/material.dart';

import 'brisk_tokens.dart';

/// Sentence-case section header (`DESIGN.md` Section 3).
///
/// Never uses ALL-CAPS tracked eyebrows; uses quiet `caption` `textMuted`
/// typography with `letterSpacing: 0.0` for clean English & Persian parity.
class BriskSectionHeader extends StatelessWidget {
  const BriskSectionHeader({
    super.key,
    required this.title,
    this.count,
    this.trailing,
    this.isPersian = false,
    this.padding = const EdgeInsetsDirectional.fromSTEB(
      BriskSpacing.sp16,
      BriskSpacing.sp12,
      BriskSpacing.sp16,
      BriskSpacing.sp4,
    ),
  });

  final String title;
  final int? count;
  final Widget? trailing;
  final bool isPersian;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Semantics(
      header: true,
      child: Padding(
        padding: padding,
        child: Row(
          children: [
            Expanded(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.caption(
                        isPersian: isPersian,
                        color: c.textMuted,
                        weight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (count != null) ...[
                    const SizedBox(width: BriskSpacing.sp4),
                    Text(
                      '$count',
                      style: BriskType.micro(
                        isPersian: isPersian,
                        color: c.textMuted,
                        tabular: true,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

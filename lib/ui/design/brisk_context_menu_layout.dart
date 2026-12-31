import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Layout delegate for anchored context menus, popovers, and hover cards that
/// measures the child's actual laid-out [Size] before flipping and clamping
/// strictly inside the safe viewport bounds.
///
/// Guarantees that overlays never clip off the bottom, right, left, or top
/// edges across desktop, mobile, narrow/short windows, keyboards, notches,
/// and elevated text scales (`1.0x`–`2.0x+`).
class BriskAnchoredOverlayLayoutDelegate extends SingleChildLayoutDelegate {
  const BriskAnchoredOverlayLayoutDelegate({
    required this.anchor,
    required this.safePadding,
    this.preferAbove = false,
    this.alignRightIfOverflow = true,
  });

  /// Anchor point in overlay coordinates (typically pointer global position).
  final Offset anchor;

  /// Safe viewport margins incorporating system bars, soft keyboard insets,
  /// and visual edge breathing room.
  final EdgeInsets safePadding;

  /// Whether to prefer placing the overlay above [anchor.dy] when space allows.
  final bool preferAbove;

  /// Whether to flip the overlay to the left of [anchor.dx] when placing it to
  /// the right would overflow the safe right edge and more room exists on the
  /// left.
  final bool alignRightIfOverflow;

  /// Computes viewport-safe padding using `viewPadding`, `max(viewPadding, viewInsets)`
  /// on every edge (especially `bottom` for soft keyboards), plus [margin].
  static EdgeInsets computeSafePadding(
    BuildContext context, {
    double margin = 12.0,
  }) {
    final mq = MediaQuery.of(context);
    final vp = mq.viewPadding;
    final vi = mq.viewInsets;
    return EdgeInsets.fromLTRB(
      math.max(vp.left, vi.left) + margin,
      math.max(vp.top, vi.top) + margin,
      math.max(vp.right, vi.right) + margin,
      math.max(vp.bottom, vi.bottom) + margin,
    );
  }

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxWidth =
        math.max(0.0, constraints.maxWidth - safePadding.horizontal);
    final maxHeight =
        math.max(0.0, constraints.maxHeight - safePadding.vertical);
    return BoxConstraints.loose(Size(maxWidth, maxHeight));
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final minX = safePadding.left;
    final maxX =
        math.max(minX, size.width - safePadding.right - childSize.width);

    double x = anchor.dx;
    if (alignRightIfOverflow &&
        anchor.dx + childSize.width > size.width - safePadding.right) {
      final spaceRight = size.width - safePadding.right - anchor.dx;
      final spaceLeft = anchor.dx - safePadding.left;
      if (spaceLeft > spaceRight) {
        x = anchor.dx - childSize.width;
      }
    }
    x = x.clamp(minX, maxX);

    final minY = safePadding.top;
    final maxY =
        math.max(minY, size.height - safePadding.bottom - childSize.height);

    double y;
    if (preferAbove) {
      final fitsAbove = anchor.dy - childSize.height >= minY;
      final spaceAbove = anchor.dy - minY;
      final spaceBelow = size.height - safePadding.bottom - anchor.dy;
      if (fitsAbove || spaceAbove >= spaceBelow) {
        y = anchor.dy - childSize.height;
      } else {
        y = anchor.dy;
      }
    } else {
      y = anchor.dy;
      if (anchor.dy + childSize.height > size.height - safePadding.bottom) {
        final spaceBelow = size.height - safePadding.bottom - anchor.dy;
        final spaceAbove = anchor.dy - minY;
        if (spaceAbove > spaceBelow) {
          y = anchor.dy - childSize.height;
        }
      }
    }
    y = y.clamp(minY, maxY);

    return Offset(x, y);
  }

  @override
  bool shouldRelayout(covariant BriskAnchoredOverlayLayoutDelegate oldDelegate) {
    return anchor != oldDelegate.anchor ||
        safePadding != oldDelegate.safePadding ||
        preferAbove != oldDelegate.preferAbove ||
        alignRightIfOverflow != oldDelegate.alignRightIfOverflow;
  }
}

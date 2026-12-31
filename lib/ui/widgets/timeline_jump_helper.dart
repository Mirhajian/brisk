import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Pure index-based scroll offset estimator for a [ListView.builder] timeline.
///
/// Computes a clamped scroll offset that positions [targetIndex] at [alignment]
/// (`0.0` = leading edge of the scroll axis, `0.5` = center, `1.0` = trailing
/// edge) inside the viewport.
///
/// - When [reverse] is `false`, `targetIndex == 0` maps toward
///   [minScrollExtent] and `targetIndex == itemCount - 1` maps toward
///   [maxScrollExtent] (standard builder index order).
/// - When [reverse] is `true`, [targetIndex] is interpreted as a chronological
///   index (`0` = oldest at [maxScrollExtent], `itemCount - 1` = newest at
///   [minScrollExtent]), matching Brisk's bottom-anchored reversed timeline.
double estimateOffsetForIndex({
  required int targetIndex,
  required int itemCount,
  required double maxScrollExtent,
  double minScrollExtent = 0.0,
  double viewportExtent = 0.0,
  double alignment = 0.35,
  bool reverse = false,
}) {
  if (itemCount <= 1 || maxScrollExtent <= minScrollExtent) {
    return minScrollExtent;
  }
  final clampedIdx = targetIndex.clamp(0, itemCount - 1);
  final effectiveIdx = reverse ? (itemCount - 1 - clampedIdx) : clampedIdx;
  final clampedAlign = alignment.clamp(0.0, 1.0);

  final span = maxScrollExtent - minScrollExtent;
  if (viewportExtent <= 0.0) {
    final fraction = effectiveIdx / (itemCount - 1);
    return (minScrollExtent + span * fraction).clamp(
      minScrollExtent,
      maxScrollExtent,
    );
  }

  final totalContentExtent = span + viewportExtent;
  final avgItemExtent = totalContentExtent / itemCount;
  final rawStart = minScrollExtent + effectiveIdx * avgItemExtent;
  final centered = rawStart - viewportExtent * clampedAlign;
  return centered.clamp(minScrollExtent, maxScrollExtent);
}

/// Reliably scrolls a lazy [ListView.builder] timeline to [targetIndex], even
/// when the target row is currently off-screen and its [GlobalKey] has no
/// mounted [BuildContext] yet.
///
/// 1. If [resolveTargetContext] already returns a mounted [BuildContext],
///    calls `Scrollable.ensureVisible` directly.
/// 2. Otherwise jumps to [estimateOffsetForIndex] so the lazy builder mounts
///    the target neighborhood, refines across up to [maxRefinementPasses]
///    layout frames as `maxScrollExtent` settles for variable-height rows,
///    and finishes with `Scrollable.ensureVisible`.
Future<bool> scrollToTimelineIndex({
  required ScrollController scrollController,
  required int targetIndex,
  required int itemCount,
  required BuildContext? Function() resolveTargetContext,
  bool reverse = false,
  double alignment = 0.35,
  bool animate = true,
  Duration duration = const Duration(milliseconds: 240),
  Curve curve = Curves.easeOutCubic,
  int maxRefinementPasses = 5,
}) async {
  if (!scrollController.hasClients ||
      itemCount <= 0 ||
      targetIndex < 0 ||
      targetIndex >= itemCount) {
    return false;
  }

  final directCtx = resolveTargetContext();
  if (directCtx != null && directCtx.mounted) {
    await Scrollable.ensureVisible(
      directCtx,
      duration: animate ? duration : Duration.zero,
      curve: curve,
      alignment: alignment,
    );
    return true;
  }

  final passes = math.max(1, maxRefinementPasses);
  double? lastJumpedOffset;

  for (var pass = 0; pass < passes; pass++) {
    if (!scrollController.hasClients) return false;
    final pos = scrollController.position;
    final estimated = estimateOffsetForIndex(
      targetIndex: targetIndex,
      itemCount: itemCount,
      maxScrollExtent: pos.maxScrollExtent,
      minScrollExtent: pos.minScrollExtent,
      viewportExtent: pos.viewportDimension,
      alignment: alignment,
      reverse: reverse,
    );

    double desired = estimated;
    if (pass >= 2 &&
        lastJumpedOffset != null &&
        (desired - lastJumpedOffset).abs() < 4.0) {
      // Variable-height rows may shift the real position slightly above/below
      // the proportional estimate; probe nearby viewports alternately.
      final step = math.max(pos.viewportDimension * 0.65, 160.0);
      final ring = ((pass - 2) ~/ 2) + 1;
      final dir = (pass % 2 == 0) ? 1.0 : -1.0;
      desired = (estimated + dir * step * ring).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
    }

    lastJumpedOffset = desired;
    scrollController.jumpTo(desired);

    // Wait for the frame so the lazy SliverList builds items at the new offset.
    await WidgetsBinding.instance.endOfFrame;
    if (!scrollController.hasClients) return false;

    final ctx = resolveTargetContext();
    if (ctx != null && ctx.mounted) {
      await Scrollable.ensureVisible(
        ctx,
        duration: animate ? duration : Duration.zero,
        curve: curve,
        alignment: alignment,
      );
      return true;
    }
  }

  final finalCtx = resolveTargetContext();
  if (finalCtx != null && finalCtx.mounted) {
    await Scrollable.ensureVisible(
      finalCtx,
      duration: animate ? duration : Duration.zero,
      curve: curve,
      alignment: alignment,
    );
    return true;
  }
  return false;
}

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'brisk_button.dart';
import 'brisk_tokens.dart';

enum BriskStatusBannerVariant { offline, warning, error, info }

/// Solid tonal connectivity / error / info strip (`DESIGN.md` Section 6).
///
/// Zero blur, zero glow, zero perpetual pulsing. Uses paired subtle fill +
/// semantic `1px` bottom hairline border and optional single recovery action.
class BriskStatusBanner extends StatelessWidget {
  const BriskStatusBanner({
    super.key,
    required this.message,
    this.variant = BriskStatusBannerVariant.offline,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.isPersian = false,
  });

  final String message;
  final BriskStatusBannerVariant variant;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool isPersian;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;

    final (Color bg, Color border, Color fg, IconData defaultIcon) =
        switch (variant) {
      BriskStatusBannerVariant.offline => (
          c.statusWarningSubtle,
          c.statusWarningBorder,
          c.statusWarning,
          LucideIcons.wifiOff,
        ),
      BriskStatusBannerVariant.warning => (
          c.statusWarningSubtle,
          c.statusWarningBorder,
          c.statusWarning,
          LucideIcons.triangleAlert,
        ),
      BriskStatusBannerVariant.error => (
          c.statusDangerSubtle,
          c.statusDangerBorder,
          c.statusDangerText,
          LucideIcons.circleAlert,
        ),
      BriskStatusBannerVariant.info => (
          c.glacierSubtle,
          c.borderSelected,
          c.glacierAccent,
          LucideIcons.info,
        ),
    };

    return Semantics(
      liveRegion: true,
      label: message,
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: bg,
          border: Border(
            bottom: BorderSide(color: border, width: 1.0),
          ),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: BriskSpacing.sp16,
          vertical: BriskSpacing.sp8,
        ),
        child: Row(
          children: [
            Icon(icon ?? defaultIcon, size: 16, color: fg),
            const SizedBox(width: BriskSpacing.sp8),
            Expanded(
              child: Text(
                message,
                style: BriskType.caption(
                  isPersian: isPersian,
                  color: fg,
                ),
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(width: BriskSpacing.sp8),
              BriskButton(
                label: actionLabel!,
                onPressed: onAction,
                variant: BriskButtonVariant.ghost,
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

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../design/design_system.dart';

/// Solid elevated confirmation dialog (`DESIGN.md` Phase 2C).
///
/// Zero blur, zero glow. Supports keyboard shortcuts (`Enter` confirms,
/// `Escape` cancels) and RTL layout for English and Persian interfaces.
Future<bool> showBriskDeleteConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  required String cancelLabel,
  bool destructive = true,
  bool isRtl = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (ctx) => _BriskConfirmDialog(
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      destructive: destructive,
      isRtl: isRtl,
    ),
  );
  return result == true;
}

class _BriskConfirmDialog extends StatelessWidget {
  const _BriskConfirmDialog({
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.destructive,
    required this.isRtl,
  });

  final String title;
  final String message;
  final String confirmLabel;
  final String cancelLabel;
  final bool destructive;
  final bool isRtl;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final iconColor = destructive ? c.statusDanger : c.brandPrimary;
    final iconBg = destructive ? c.statusDangerSubtle : c.brandSubtle;
    final iconBorder = destructive ? c.statusDangerBorder : c.borderSelected;

    return Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent) {
            if (event.logicalKey == LogicalKeyboardKey.escape) {
              Navigator.of(context).pop(false);
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter) {
              Navigator.of(context).pop(true);
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.all(BriskSpacing.sp20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 368),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
                  decoration: BoxDecoration(
                    color: c.elevated,
                    borderRadius: BriskRadius.lg,
                    border: Border.all(color: c.borderSubtle),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: iconBg,
                              borderRadius: BriskRadius.sm,
                              border: Border.all(color: iconBorder),
                            ),
                            child: Icon(
                              destructive
                                  ? LucideIcons.trash2
                                  : LucideIcons.circleHelp,
                              size: 18,
                              color: iconColor,
                            ),
                          ),
                          const SizedBox(width: BriskSpacing.sp12),
                          Expanded(
                            child: Text(
                              title,
                              style: BriskType.sectionTitle(
                                isPersian: isRtl,
                                color: c.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: BriskSpacing.sp12),
                      Text(
                        message,
                        style: BriskType.bodyCompact(
                          isPersian: isRtl,
                          color: c.textSecondary,
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp20),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          BriskButton(
                            label: cancelLabel,
                            variant: BriskButtonVariant.secondary,
                            compact: true,
                            isPersian: isRtl,
                            onPressed: () => Navigator.of(context).pop(false),
                          ),
                          const SizedBox(width: BriskSpacing.sp8),
                          BriskButton(
                            label: confirmLabel,
                            variant: destructive
                                ? BriskButtonVariant.destructive
                                : BriskButtonVariant.primary,
                            compact: true,
                            isPersian: isRtl,
                            onPressed: () => Navigator.of(context).pop(true),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

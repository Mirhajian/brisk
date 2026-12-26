import 'dart:io' show Platform;
import 'dart:ui';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'mobile_motion.dart';

/// Action descriptor displayed inside the frosted mobile message context menu.
class MobileContextAction {
  const MobileContextAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;
}

/// Presents a full-screen blurred context menu with a floating quick-reaction
/// capsule above [previewChild] and a frosted action card beneath it.
Future<void> showMobileMessageContextMenu(
  BuildContext context, {
  required Widget previewChild,
  required List<MobileContextAction> actions,
  List<String> quickReactions = const ['👍', '❤️', '😂', '😮', '😢', '🔥', '🙏'],
  ValueChanged<String>? onReact,
  bool isRtl = false,
  bool animationsEnabled = true,
}) {
  MobileHaptics.menuOpen();
  final palette = context.palette;
  final isDark = Theme.of(context).brightness == Brightness.dark;

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: isRtl ? 'بستن' : 'Dismiss',
    barrierColor: Colors.transparent,
    transitionDuration:
        animationsEnabled ? const Duration(milliseconds: 240) : Duration.zero,
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return _MobileContextMenuOverlay(
        animation: animation,
        palette: palette,
        isDark: isDark,
        previewChild: previewChild,
        actions: actions,
        quickReactions: quickReactions,
        onReact: onReact,
        isRtl: isRtl,
        animationsEnabled: animationsEnabled,
      );
    },
    transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
      return child;
    },
  );
}

class _MobileContextMenuOverlay extends StatelessWidget {
  const _MobileContextMenuOverlay({
    required this.animation,
    required this.palette,
    required this.isDark,
    required this.previewChild,
    required this.actions,
    required this.quickReactions,
    required this.onReact,
    required this.isRtl,
    required this.animationsEnabled,
  });

  final Animation<double> animation;
  final BriskPalette palette;
  final bool isDark;
  final Widget previewChild;
  final List<MobileContextAction> actions;
  final List<String> quickReactions;
  final ValueChanged<String>? onReact;
  final bool isRtl;
  final bool animationsEnabled;

  static const Color _kDestructiveColor = Color(0xFFE55353);

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: MobileCurves.springOut,
      reverseCurve: Curves.easeInCubic,
    );

    final showReactions = onReact != null && quickReactions.isNotEmpty;
    final maxBlurSigma = (!kIsWeb && Platform.isAndroid) ? 8.0 : 16.0;

    return Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: Material(
        color: Colors.transparent,
        child: AnimatedBuilder(
          animation: curved,
          builder: (context, child) {
            final t = animationsEnabled ? curved.value.clamp(0.0, 1.0) : 1.0;
            final sigma = maxBlurSigma * t;
            final scrimAlpha = (isDark ? 0.46 : 0.28) * t;

            return Stack(
              fit: StackFit.expand,
              children: [
                // Full-screen animated blur + dismiss scrim.
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).pop(),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(
                      sigmaX: sigma < 0.01 ? 0.01 : sigma,
                      sigmaY: sigma < 0.01 ? 0.01 : sigma,
                    ),
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: scrimAlpha),
                    ),
                  ),
                ),

                // Centered floating reaction bar, lifted preview, and actions.
                SafeArea(
                  child: RepaintBoundary(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () => Navigator.of(context).pop(),
                      child: Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 24,
                          ),
                          child: Opacity(
                            opacity: t,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (showReactions) ...[
                                  Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: Transform.translate(
                                      offset: Offset(0, 10.0 * (1.0 - t)),
                                      child: Transform.scale(
                                        scale: 0.88 + 0.12 * t,
                                        alignment:
                                            AlignmentDirectional.bottomStart,
                                        child: _ReactionCapsule(
                                          animation: animation,
                                          palette: palette,
                                          isDark: isDark,
                                          emojis: quickReactions,
                                          animationsEnabled: animationsEnabled,
                                          onSelect: (emoji) {
                                            MobileHaptics.selection();
                                            Navigator.of(context).pop();
                                            onReact?.call(emoji);
                                          },
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                ],

                                // Lifted message preview.
                                Transform.scale(
                                  scale: 0.94 + 0.06 * t,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(18),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: (isDark ? 0.42 : 0.20) * t,
                                          ),
                                          blurRadius: 28,
                                          offset: const Offset(0, 12),
                                        ),
                                      ],
                                    ),
                                    child: AbsorbPointer(child: previewChild),
                                  ),
                                ),

                                if (actions.isNotEmpty) ...[
                                  const SizedBox(height: 12),
                                  Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: Transform.translate(
                                      offset: Offset(0, -8.0 * (1.0 - t)),
                                      child: Transform.scale(
                                        scale: 0.92 + 0.08 * t,
                                        alignment: AlignmentDirectional.topStart,
                                        child: _ActionListCard(
                                          palette: palette,
                                          isDark: isDark,
                                          actions: actions,
                                          destructiveColor: _kDestructiveColor,
                                          onActionTap: (action) {
                                            MobileHaptics.tap();
                                            final callback = action.onTap;
                                            Navigator.of(context).pop();
                                            callback();
                                          },
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ReactionCapsule extends StatelessWidget {
  const _ReactionCapsule({
    required this.animation,
    required this.palette,
    required this.isDark,
    required this.emojis,
    required this.animationsEnabled,
    required this.onSelect,
  });

  final Animation<double> animation;
  final BriskPalette palette;
  final bool isDark;
  final List<String> emojis;
  final bool animationsEnabled;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final glassFill = isDark
        ? palette.surfaceElevated.withValues(alpha: 0.80)
        : Colors.white.withValues(alpha: 0.86);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.92);

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.14),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: glassFill,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: borderColor, width: 0.85),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < emojis.length; i++)
                    _StaggeredEmojiButton(
                      animation: animation,
                      index: i,
                      total: emojis.length,
                      emoji: emojis[i],
                      animationsEnabled: animationsEnabled,
                      onTap: () => onSelect(emojis[i]),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StaggeredEmojiButton extends StatelessWidget {
  const _StaggeredEmojiButton({
    required this.animation,
    required this.index,
    required this.total,
    required this.emoji,
    required this.animationsEnabled,
    required this.onTap,
  });

  final Animation<double> animation;
  final int index;
  final int total;
  final String emoji;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final start = (index * 0.045).clamp(0.0, 0.35);
    final end = (start + 0.55).clamp(0.4, 1.0);

    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final raw = animationsEnabled
            ? ((animation.value - start) / (end - start)).clamp(0.0, 1.0)
            : 1.0;
        final eased = MobileCurves.springOut.transform(raw);
        return Transform.scale(
          scale: 0.35 + 0.65 * eased,
          child: Opacity(opacity: eased, child: child),
        );
      },
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: Text(
                emoji,
                style: const TextStyle(fontSize: 23, height: 1.0),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionListCard extends StatelessWidget {
  const _ActionListCard({
    required this.palette,
    required this.isDark,
    required this.actions,
    required this.destructiveColor,
    required this.onActionTap,
  });

  final BriskPalette palette;
  final bool isDark;
  final List<MobileContextAction> actions;
  final Color destructiveColor;
  final ValueChanged<MobileContextAction> onActionTap;

  @override
  Widget build(BuildContext context) {
    final glassFill = isDark
        ? palette.surfaceElevated.withValues(alpha: 0.80)
        : Colors.white.withValues(alpha: 0.88);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.08);
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.09)
        : Colors.black.withValues(alpha: 0.07);
    final normalTextColor = isDark ? Colors.white : const Color(0xFF1A222B);
    final normalIconColor =
        isDark ? Colors.white.withValues(alpha: 0.86) : const Color(0xFF2D3842);

    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 216, maxWidth: 268),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.14),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: glassFill,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: borderColor, width: 0.8),
              ),
              child: Material(
                color: Colors.transparent,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < actions.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 0.6,
                          thickness: 0.6,
                          color: dividerColor,
                        ),
                      _ActionRow(
                        action: actions[i],
                        iconColor: actions[i].destructive
                            ? destructiveColor
                            : normalIconColor,
                        textColor: actions[i].destructive
                            ? destructiveColor
                            : normalTextColor,
                        onTap: () => onActionTap(actions[i]),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.action,
    required this.iconColor,
    required this.textColor,
    required this.onTap,
  });

  final MobileContextAction action;
  final Color iconColor;
  final Color textColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 46,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  action.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: textColor,
                    letterSpacing: -0.1,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Icon(action.icon, size: 19, color: iconColor),
            ],
          ),
        ),
      ),
    );
  }
}

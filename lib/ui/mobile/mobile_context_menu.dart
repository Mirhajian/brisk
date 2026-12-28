import 'package:flutter/material.dart';

import '../../core/emoji/brisk_emoji.dart';
import '../design/design_system.dart';
import 'mobile_motion.dart';

/// Action descriptor displayed inside the solid elevated mobile context menu.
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

/// Presents a crisp, zero-blur context menu with a quick-reaction capsule
/// above [previewChild] and an elevated action card beneath it (`DESIGN.md` 2C).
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

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: isRtl ? 'بستن' : 'Dismiss',
    barrierColor: Colors.transparent,
    transitionDuration:
        animationsEnabled ? const Duration(milliseconds: 180) : Duration.zero,
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return _MobileContextMenuOverlay(
        animation: animation,
        previewChild: previewChild,
        actions: actions,
        quickReactions: quickReactions,
        onReact: onReact,
        isRtl: isRtl,
        animationsEnabled: animationsEnabled,
      );
    },
    transitionBuilder: (dialogContext, animation, secondaryAnimation, child) =>
        child,
  );
}

class _MobileContextMenuOverlay extends StatelessWidget {
  const _MobileContextMenuOverlay({
    required this.animation,
    required this.previewChild,
    required this.actions,
    required this.quickReactions,
    required this.onReact,
    required this.isRtl,
    required this.animationsEnabled,
  });

  final Animation<double> animation;
  final Widget previewChild;
  final List<MobileContextAction> actions;
  final List<String> quickReactions;
  final ValueChanged<String>? onReact;
  final bool isRtl;
  final bool animationsEnabled;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final curved = CurvedAnimation(
      parent: animation,
      curve: MobileCurves.springOut,
      reverseCurve: Curves.easeInCubic,
    );
    final showReactions = onReact != null && quickReactions.isNotEmpty;

    return Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: Material(
        color: Colors.transparent,
        child: AnimatedBuilder(
          animation: curved,
          builder: (context, child) {
            final t = animationsEnabled ? curved.value.clamp(0.0, 1.0) : 1.0;

            return Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).pop(),
                  child: ColoredBox(
                    color: Colors.black
                        .withValues(alpha: (c.isDark ? 0.62 : 0.42) * t),
                  ),
                ),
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
                                    child: _ReactionCapsule(
                                      animation: animation,
                                      emojis: quickReactions,
                                      animationsEnabled: animationsEnabled,
                                      onSelect: (emoji) {
                                        MobileHaptics.selection();
                                        Navigator.of(context).pop();
                                        onReact?.call(emoji);
                                      },
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                ],
                                AbsorbPointer(child: previewChild),
                                if (actions.isNotEmpty) ...[
                                  const SizedBox(height: 12),
                                  Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: _ActionListCard(
                                      actions: actions,
                                      isRtl: isRtl,
                                      onActionTap: (action) {
                                        MobileHaptics.tap();
                                        final callback = action.onTap;
                                        Navigator.of(context).pop();
                                        callback();
                                      },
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
    required this.emojis,
    required this.animationsEnabled,
    required this.onSelect,
  });

  final Animation<double> animation;
  final List<String> emojis;
  final bool animationsEnabled;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;

    return Container(
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: c.elevated,
        borderRadius: BriskRadius.full,
        border: Border.all(color: c.borderSubtle),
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
                emoji: emojis[i],
                animationsEnabled: animationsEnabled,
                onTap: () => onSelect(emojis[i]),
              ),
          ],
        ),
      ),
    );
  }
}

class _StaggeredEmojiButton extends StatelessWidget {
  const _StaggeredEmojiButton({
    required this.animation,
    required this.index,
    required this.emoji,
    required this.animationsEnabled,
    required this.onTap,
  });

  final Animation<double> animation;
  final int index;
  final String emoji;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final start = (index * 0.04).clamp(0.0, 0.30);
    final end = (start + 0.55).clamp(0.4, 1.0);

    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final raw = animationsEnabled
            ? ((animation.value - start) / (end - start)).clamp(0.0, 1.0)
            : 1.0;
        final eased = MobileCurves.springOut.transform(raw);
        return Transform.scale(
          scale: 0.45 + 0.55 * eased,
          child: Opacity(opacity: eased, child: child),
        );
      },
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BriskRadius.full,
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: BriskEmojiGlyph(
                emoji: emoji,
                size: 24,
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
    required this.actions,
    required this.isRtl,
    required this.onActionTap,
  });

  final List<MobileContextAction> actions;
  final bool isRtl;
  final ValueChanged<MobileContextAction> onActionTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;

    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 280),
      child: Container(
        decoration: BoxDecoration(
          color: c.elevated,
          borderRadius: BriskRadius.lg,
          border: Border.all(color: c.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: c.borderSubtle,
                  ),
                _ActionRow(
                  action: actions[i],
                  isRtl: isRtl,
                  iconColor: actions[i].destructive
                      ? c.statusDangerText
                      : c.textSecondary,
                  textColor: actions[i].destructive
                      ? c.statusDangerText
                      : c.textPrimary,
                  onTap: () => onActionTap(actions[i]),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.action,
    required this.isRtl,
    required this.iconColor,
    required this.textColor,
    required this.onTap,
  });

  final MobileContextAction action;
  final bool isRtl;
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
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  action.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.body(
                    isPersian: isRtl,
                    color: textColor,
                    weight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Icon(action.icon, size: 18, color: iconColor),
            ],
          ),
        ),
      ),
    );
  }
}

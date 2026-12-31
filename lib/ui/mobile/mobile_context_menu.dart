import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/emoji/brisk_emoji.dart';
import '../design/design_system.dart';
import '../widgets/brisk_reaction_details.dart';
import 'mobile_motion.dart';

/// Action descriptor displayed inside the solid elevated mobile context menu.
class MobileContextAction {
  const MobileContextAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;
  final bool enabled;
}

/// Presents a crisp, zero-blur context menu with a quick-reaction capsule
/// above [previewChild] and an elevated action card beneath it (`DESIGN.md` 2C).
///
/// Unfocuses any active soft keyboard, respects `viewPadding` and `viewInsets`,
/// aligns reaction bar, preview bubble, and action card along Brisk's physical
/// message axis (`isOwn` right / other left in both EN & FA), and constrains
/// the preview height so all three elements remain simultaneously visible.
Future<void> showMobileMessageContextMenu(
  BuildContext context, {
  required Widget previewChild,
  required List<MobileContextAction> actions,
  Widget? infoHeader,
  List<String> quickReactions = const ['👍', '❤️', '😂', '😮', '😢', '🔥', '🙏'],
  Set<String> activeReactions = const <String>{},
  ValueChanged<String>? onReact,
  bool isOwn = false,
  bool isRtl = false,
  bool animationsEnabled = true,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  MobileHaptics.menuOpen();

  final reducedMotion = MediaQuery.disableAnimationsOf(context);
  final effectiveAnimate = animationsEnabled && !reducedMotion;

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: isRtl ? 'بستن' : 'Dismiss',
    barrierColor: Colors.transparent,
    transitionDuration:
        effectiveAnimate ? const Duration(milliseconds: 180) : Duration.zero,
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return _MobileContextMenuOverlay(
        animation: animation,
        hostContext: context,
        previewChild: previewChild,
        actions: actions,
        infoHeader: infoHeader,
        quickReactions: quickReactions,
        activeReactions: activeReactions,
        onReact: onReact,
        isOwn: isOwn,
        isRtl: isRtl,
        animationsEnabled: effectiveAnimate,
      );
    },
    transitionBuilder: (dialogContext, animation, secondaryAnimation, child) =>
        child,
  );
}

class _MobileContextMenuOverlay extends StatelessWidget {
  const _MobileContextMenuOverlay({
    required this.animation,
    required this.hostContext,
    required this.previewChild,
    required this.actions,
    this.infoHeader,
    required this.quickReactions,
    required this.activeReactions,
    required this.onReact,
    required this.isOwn,
    required this.isRtl,
    required this.animationsEnabled,
  });

  final Animation<double> animation;
  final BuildContext hostContext;
  final Widget previewChild;
  final List<MobileContextAction> actions;
  final Widget? infoHeader;
  final List<String> quickReactions;
  final Set<String> activeReactions;
  final ValueChanged<String>? onReact;
  final bool isOwn;
  final bool isRtl;
  final bool animationsEnabled;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final mq = MediaQuery.of(context);
    final vp = mq.viewPadding;
    final vi = mq.viewInsets;
    final safeInsets = EdgeInsets.fromLTRB(
      math.max(vp.left, vi.left) + BriskSpacing.sp16,
      math.max(vp.top, vi.top) + BriskSpacing.sp16,
      math.max(vp.right, vi.right) + BriskSpacing.sp16,
      math.max(vp.bottom, vi.bottom) + BriskSpacing.sp16,
    );
    final availW = math.max(0.0, mq.size.width - safeInsets.horizontal);
    final availH = math.max(0.0, mq.size.height - safeInsets.vertical);
    final maxPreviewH = math.min(availH * 0.34, 240.0);
    final physicalAlign = isOwn ? Alignment.centerRight : Alignment.centerLeft;

    final showReactions = onReact != null && quickReactions.isNotEmpty;

    return Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: Material(
        color: Colors.transparent,
        child: AnimatedBuilder(
          animation: animation,
          builder: (context, child) {
            final raw = animation.value.clamp(0.0, 1.0);
            final curvedValue = animation.status == AnimationStatus.reverse
                ? Curves.easeInCubic.flipped.transform(raw)
                : MobileCurves.springOut.transform(raw);
            final t = animationsEnabled ? curvedValue.clamp(0.0, 1.0) : 1.0;

            return Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).pop(),
                  child: ColoredBox(
                    color: c.scrim.withValues(alpha: c.scrim.a * t),
                  ),
                ),
                Padding(
                  padding: safeInsets,
                  child: RepaintBoundary(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () => Navigator.of(context).pop(),
                      child: Center(
                        child: Opacity(
                          opacity: t,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: availH),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (showReactions) ...[
                                  Align(
                                    alignment: physicalAlign,
                                    child: _ReactionCapsule(
                                      key: const ValueKey(
                                        'mobile-context-menu-reactions',
                                      ),
                                      animation: animation,
                                      emojis: quickReactions,
                                      activeReactions: activeReactions,
                                      animationsEnabled: animationsEnabled,
                                      isRtl: isRtl,
                                      onSelect: (emoji) {
                                        MobileHaptics.selection();
                                        Navigator.of(context).pop();
                                        onReact?.call(emoji);
                                      },
                                      onMoreTap: () {
                                        MobileHaptics.tap();
                                        final cb = onReact;
                                        Navigator.of(context).pop();
                                        if (cb != null && hostContext.mounted) {
                                          unawaited(
                                            showFullEmojiReactionPicker(
                                              hostContext,
                                              isRtl: isRtl,
                                              animationsEnabled:
                                                  animationsEnabled,
                                              onSelectEmoji: cb,
                                            ),
                                          );
                                        }
                                      },
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                ],
                                Align(
                                  key: const ValueKey(
                                    'mobile-context-menu-preview',
                                  ),
                                  alignment: physicalAlign,
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxHeight: maxPreviewH,
                                    ),
                                    child: SingleChildScrollView(
                                      physics: const ClampingScrollPhysics(),
                                      child: AbsorbPointer(child: previewChild),
                                    ),
                                  ),
                                ),
                                if (actions.isNotEmpty || infoHeader != null) ...[
                                  const SizedBox(height: BriskSpacing.sp12),
                                  Flexible(
                                    child: Align(
                                      alignment: physicalAlign,
                                      heightFactor: 1.0,
                                      child: _ActionListCard(
                                        key: const ValueKey(
                                          'mobile-context-menu-actions',
                                        ),
                                        infoHeader: infoHeader,
                                        actions: actions,
                                        availWidth: availW,
                                        isRtl: isRtl,
                                        onActionTap: (action) {
                                          if (!action.enabled) return;
                                          MobileHaptics.tap();
                                          final callback = action.onTap;
                                          Navigator.of(context).pop();
                                          callback();
                                        },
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
    super.key,
    required this.animation,
    required this.emojis,
    required this.activeReactions,
    required this.animationsEnabled,
    required this.isRtl,
    required this.onSelect,
    required this.onMoreTap,
  });

  final Animation<double> animation;
  final List<String> emojis;
  final Set<String> activeReactions;
  final bool animationsEnabled;
  final bool isRtl;
  final ValueChanged<String> onSelect;
  final VoidCallback onMoreTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final brightness = Theme.of(context).brightness;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.elevated,
        borderRadius: BriskRadius.full,
        boxShadow: BriskElevation.floating(brightness),
      ),
      child: ClipRRect(
        borderRadius: BriskRadius.full,
        child: Material(
          type: MaterialType.transparency,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(
              horizontal: BriskSpacing.sp4,
              vertical: BriskSpacing.sp4,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < emojis.length; i++)
                  _StaggeredEmojiButton(
                    animation: animation,
                    index: i,
                    emoji: emojis[i],
                    isActive: activeReactions.contains(emojis[i]),
                    animationsEnabled: animationsEnabled,
                    onTap: () => onSelect(emojis[i]),
                  ),
                Semantics(
                  button: true,
                  label: isRtl ? 'واکنش‌های بیشتر' : 'More reactions',
                  child: SizedBox(
                    width: BriskSpacing.minTouchTarget,
                    height: BriskSpacing.minTouchTarget,
                    child: Padding(
                      padding: const EdgeInsets.all(5),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.surface1,
                          shape: BoxShape.circle,
                          border: Border.all(color: c.borderSubtle),
                        ),
                        child: InkWell(
                          key: const ValueKey('mobile-reaction-more-btn'),
                          customBorder: const CircleBorder(),
                          onTap: onMoreTap,
                          child: Center(
                            child: Icon(
                              LucideIcons.plus,
                              size: 18,
                              color: c.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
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
    required this.emoji,
    required this.isActive,
    required this.animationsEnabled,
    required this.onTap,
  });

  final Animation<double> animation;
  final int index;
  final String emoji;
  final bool isActive;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final start = (index * 0.04).clamp(0.0, 0.30);
    final end = (start + 0.55).clamp(0.4, 1.0);

    final button = Semantics(
      button: true,
      selected: isActive,
      label: emoji,
      child: SizedBox(
        width: BriskSpacing.minTouchTarget,
        height: BriskSpacing.minTouchTarget,
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: DecoratedBox(
            key: isActive ? ValueKey('mobile-reaction-active-$emoji') : null,
            decoration: isActive
                ? BoxDecoration(
                    color: c.brandSubtle,
                    shape: BoxShape.circle,
                    border: Border.all(color: c.borderSelected, width: 1.0),
                  )
                : const BoxDecoration(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: Center(
                child: BriskEmojiGlyph(
                  emoji: emoji,
                  size: 24,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (!animationsEnabled) return button;

    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final raw = ((animation.value - start) / (end - start)).clamp(0.0, 1.0);
        final eased = MobileCurves.springOut.transform(raw);
        return Transform.scale(
          scale: 0.45 + 0.55 * eased,
          child: Opacity(opacity: eased, child: child),
        );
      },
      child: button,
    );
  }
}

class _ActionListCard extends StatelessWidget {
  const _ActionListCard({
    super.key,
    this.infoHeader,
    required this.actions,
    required this.availWidth,
    required this.isRtl,
    required this.onActionTap,
  });

  final Widget? infoHeader;
  final List<MobileContextAction> actions;
  final double availWidth;
  final bool isRtl;
  final ValueChanged<MobileContextAction> onActionTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final maxWidth = math.min(280.0, availWidth);
    final minWidth = math.min(220.0, maxWidth);

    final ordered = <MobileContextAction>[
      ...actions.where((a) => !a.destructive),
      ...actions.where((a) => a.destructive),
    ];

    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: minWidth, maxWidth: maxWidth),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.elevated,
          borderRadius: BriskRadius.lg,
          boxShadow: BriskElevation.floating(brightness),
        ),
        child: ClipRRect(
          borderRadius: BriskRadius.lg,
          child: Material(
            type: MaterialType.transparency,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (infoHeader != null) ...[
                    infoHeader!,
                    if (ordered.isNotEmpty)
                      Divider(
                        height: 1,
                        thickness: 1,
                        color: c.borderSubtle,
                      ),
                  ],
                  for (var i = 0; i < ordered.length; i++) ...[
                    if (i > 0)
                      if (ordered[i].destructive && !ordered[i - 1].destructive)
                        SizedBox(
                          key: const ValueKey(
                            'mobile-context-menu-destructive-divider',
                          ),
                          height: 6,
                          child: ColoredBox(color: c.surface2),
                        )
                      else
                        Divider(
                          height: 1,
                          thickness: 1,
                          color: c.borderSubtle,
                        ),
                    _ActionRow(
                      action: ordered[i],
                      isRtl: isRtl,
                      iconColor: !ordered[i].enabled
                          ? c.textMuted
                          : ordered[i].destructive
                              ? c.statusDangerText
                              : c.textSecondary,
                      textColor: !ordered[i].enabled
                          ? c.textMuted
                          : ordered[i].destructive
                              ? c.statusDangerText
                              : c.textPrimary,
                      onTap: ordered[i].enabled
                          ? () => onActionTap(ordered[i])
                          : null,
                    ),
                  ],
                ],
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
    required this.isRtl,
    required this.iconColor,
    required this.textColor,
    required this.onTap,
  });

  final MobileContextAction action;
  final bool isRtl;
  final Color iconColor;
  final Color textColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Semantics(
      enabled: action.enabled,
      button: action.enabled,
      child: InkWell(
        onTap: onTap,
        splashColor: action.destructive ? c.statusDangerSubtle : null,
        highlightColor:
            action.destructive ? c.statusDangerSubtle : c.surfaceHover,
        hoverColor: action.destructive ? c.statusDangerSubtle : c.surfaceHover,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: BriskSpacing.preferredTouchTarget,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: BriskSpacing.sp16,
              vertical: 10,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    action.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.bodyCompact(
                      isPersian: isRtl,
                      color: textColor,
                      weight:
                          action.enabled ? FontWeight.w500 : FontWeight.w400,
                    ),
                  ),
                ),
                const SizedBox(width: BriskSpacing.sp12),
                Icon(action.icon, size: 19, color: iconColor),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

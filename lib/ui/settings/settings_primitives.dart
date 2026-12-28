import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../state/app_controller.dart';
import '../design/design_system.dart';

/// Solid zero-blur, zero-glow grouped container matching Brisk's design contract.
class SettingsGroupCard extends StatelessWidget {
  const SettingsGroupCard({
    super.key,
    required this.children,
    this.padding,
    this.highlighted = false,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry? padding;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Container(
      decoration: BoxDecoration(
        color: c.surface1,
        borderRadius: BriskRadius.md,
        border: Border.all(
          color: highlighted ? c.borderSelected : c.borderSubtle,
          width: highlighted ? 1.25 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

/// Hairline divider indented inside a [SettingsGroupCard].
class SettingsDivider extends StatelessWidget {
  const SettingsDivider({super.key, this.indent = 16, this.endIndent = 0});

  final double indent;
  final double endIndent;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Padding(
      padding: EdgeInsetsDirectional.only(start: indent, end: endIndent),
      child: ColoredBox(
        color: c.borderSubtle,
        child: const SizedBox(height: 1.0, width: double.infinity),
      ),
    );
  }
}

/// Sentence-case section heading above a [SettingsGroupCard] (never ALL-CAPS).
class SettingsGroupHeading extends StatelessWidget {
  const SettingsGroupHeading({
    super.key,
    required this.title,
    required this.isPersian,
    this.trailing,
  });

  final String title;
  final bool isPersian;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: BriskType.caption(
                isPersian: isPersian,
                color: c.textSecondary,
              ).copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Quiet tonal icon square (zero rainbow circle badges).
class SettingsIconTile extends StatelessWidget {
  const SettingsIconTile({
    super.key,
    required this.icon,
    this.selected = false,
    this.tone = SettingsIconTone.neutral,
    this.size = 32,
    this.iconSize = 16,
  });

  final IconData icon;
  final bool selected;
  final SettingsIconTone tone;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final (Color bg, Color fg) = switch (tone) {
      SettingsIconTone.neutral => selected
          ? (c.brandSubtle, c.brandText)
          : (c.surface2, c.textSecondary),
      SettingsIconTone.brand => (c.brandSubtle, c.brandText),
      SettingsIconTone.success => (
          c.isDark ? const Color(0xFF143524) : const Color(0xFFDCFCE7),
          c.statusOnline,
        ),
      SettingsIconTone.warning => (c.statusWarningSubtle, c.statusWarning),
      SettingsIconTone.danger => (c.statusDangerSubtle, c.statusDangerText),
    };

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BriskRadius.sm,
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: fg),
    );
  }
}

enum SettingsIconTone { neutral, brand, success, warning, danger }

/// Navigation item used in the Desktop/Tablet rail and Mobile root list.
class SettingsNavTile extends StatefulWidget {
  const SettingsNavTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    required this.isPersian,
    this.subtitle,
    this.trailingText,
    this.selected = false,
    this.showChevron = false,
    this.tone = SettingsIconTone.neutral,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final String? trailingText;
  final bool selected;
  final bool showChevron;
  final SettingsIconTone tone;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  State<SettingsNavTile> createState() => _SettingsNavTileState();
}

class _SettingsNavTileState extends State<SettingsNavTile> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final width = MediaQuery.sizeOf(context).width;
    final isCompact = BriskBreakpoints.isCompact(width);
    final chevronIcon =
        widget.isPersian ? LucideIcons.chevronLeft : LucideIcons.chevronRight;

    final bg = widget.selected
        ? c.surfaceSelected
        : (_hovered ? c.surfaceHover : Colors.transparent);
    final borderColor = _focused
        ? c.glacierAccent
        : (widget.selected ? c.borderSelected : Colors.transparent);

    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.label,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            constraints: BoxConstraints(
              minHeight: isCompact ? 54.0 : 42.0,
            ),
            padding: EdgeInsets.symmetric(
              horizontal: isCompact ? 14 : 10,
              vertical: isCompact ? 10 : 7,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: isCompact ? BorderRadius.zero : BriskRadius.sm,
              border: isCompact
                  ? (_focused
                      ? Border.all(color: c.glacierAccent, width: 1.5)
                      : null)
                  : Border.all(
                      color: borderColor,
                      width: _focused ? 1.5 : 1.0,
                    ),
            ),
            child: Row(
              children: [
                SettingsIconTile(
                  icon: widget.icon,
                  selected: widget.selected,
                  tone: widget.tone,
                  size: isCompact ? 34 : 30,
                  iconSize: isCompact ? 17 : 15.5,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.bodyCompact(
                          isPersian: widget.isPersian,
                          color: widget.tone == SettingsIconTone.danger
                              ? c.statusDangerText
                              : (widget.selected ? c.brandText : c.textPrimary),
                        ).copyWith(
                          fontWeight: widget.selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                      if (widget.subtitle != null &&
                          widget.subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 1),
                        Text(
                          widget.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.caption(
                            isPersian: widget.isPersian,
                            color: c.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (widget.trailingText != null &&
                    widget.trailingText!.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    widget.trailingText!,
                    style: BriskType.caption(
                      isPersian: widget.isPersian,
                      color: c.textMuted,
                    ),
                  ),
                ],
                if (widget.showChevron) ...[
                  const SizedBox(width: 6),
                  Icon(chevronIcon, size: 16, color: c.textMuted),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Interactive row with leading icon, title, optional subtitle, and trailing widget.
class SettingsActionRow extends StatefulWidget {
  const SettingsActionRow({
    super.key,
    required this.title,
    required this.isPersian,
    this.subtitle,
    this.icon,
    this.tone = SettingsIconTone.neutral,
    this.trailing,
    this.showChevron = false,
    this.onTap,
    this.destructive = false,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final SettingsIconTone tone;
  final Widget? trailing;
  final bool showChevron;
  final bool isPersian;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  State<SettingsActionRow> createState() => _SettingsActionRowState();
}

class _SettingsActionRowState extends State<SettingsActionRow> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final interactive = widget.onTap != null;
    final isCompact = BriskBreakpoints.isCompact(MediaQuery.sizeOf(context).width);
    final chevronIcon =
        widget.isPersian ? LucideIcons.chevronLeft : LucideIcons.chevronRight;

    final body = Container(
      constraints: BoxConstraints(minHeight: isCompact ? 54.0 : 48.0),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: BoxDecoration(
        color: _hovered
            ? (widget.destructive ? c.statusDangerSubtle : c.surfaceHover)
            : Colors.transparent,
        border: _focused
            ? Border.all(color: c.glacierAccent, width: 1.5)
            : null,
      ),
      child: Row(
        children: [
          if (widget.icon != null) ...[
            SettingsIconTile(
              icon: widget.icon!,
              tone: widget.destructive ? SettingsIconTone.danger : widget.tone,
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  style: BriskType.bodyCompact(
                    isPersian: widget.isPersian,
                    color: widget.destructive
                        ? c.statusDangerText
                        : c.textPrimary,
                  ).copyWith(fontWeight: FontWeight.w500),
                ),
                if (widget.subtitle != null && widget.subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    widget.subtitle!,
                    style: BriskType.caption(
                      isPersian: widget.isPersian,
                      color: c.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (widget.trailing != null) ...[
            const SizedBox(width: 12),
            widget.trailing!,
          ],
          if (widget.showChevron) ...[
            const SizedBox(width: 8),
            Icon(chevronIcon, size: 16, color: c.textMuted),
          ],
        ],
      ),
    );

    if (!interactive) return body;
    return Semantics(
      button: true,
      label: widget.title,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap?.call();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: body,
        ),
      ),
    );
  }
}

/// Accessible switch row using Brisk tokens (`brandPrimary` when active).
class SettingsSwitchRow extends StatelessWidget {
  const SettingsSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    required this.isPersian,
    this.subtitle,
    this.icon,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool isPersian;
  final IconData? icon;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return SettingsActionRow(
      title: title,
      subtitle: subtitle,
      icon: icon,
      isPersian: isPersian,
      onTap: enabled ? () => onChanged(!value) : null,
      trailing: Switch.adaptive(
        value: value,
        onChanged: enabled ? onChanged : null,
        activeTrackColor: c.brandPrimary,
        activeThumbColor: c.brandOnPrimary,
        inactiveThumbColor: c.textMuted,
        inactiveTrackColor: c.surface2,
      ),
    );
  }
}

/// Read-only key/value metadata row with optional copy button.
class SettingsKeyValueRow extends StatelessWidget {
  const SettingsKeyValueRow({
    super.key,
    required this.label,
    required this.value,
    required this.isPersian,
    this.icon,
    this.ltrValue = false,
    this.monospace = false,
    this.trailing,
    this.onCopy,
  });

  final String label;
  final String value;
  final bool isPersian;
  final IconData? icon;
  final bool ltrValue;
  final bool monospace;
  final Widget? trailing;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final valStyle = monospace
        ? BriskType.mono(color: c.textSecondary)
        : BriskType.caption(
            isPersian: ltrValue ? false : isPersian,
            color: c.textSecondary,
          );
    final valueWidget = Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.end,
      style: valStyle,
    );

    return Container(
      constraints: const BoxConstraints(minHeight: 46),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: c.textMuted),
            const SizedBox(width: 10),
          ],
          Text(
            label,
            style: BriskType.bodyCompact(
              isPersian: isPersian,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: ltrValue
                  ? Directionality(
                      textDirection: TextDirection.ltr,
                      child: valueWidget,
                    )
                  : valueWidget,
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
          if (onCopy != null) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: isPersian ? 'کپی' : 'Copy',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              icon: Icon(LucideIcons.copy, size: 15, color: c.textMuted),
              onPressed: onCopy,
            ),
          ],
        ],
      ),
    );
  }
}

/// Compact tonal pill used for statuses (Ready, Not ready, version, etc.).
class SettingsPill extends StatelessWidget {
  const SettingsPill({
    super.key,
    required this.label,
    required this.isPersian,
    this.tone = SettingsIconTone.neutral,
    this.icon,
  });

  final String label;
  final bool isPersian;
  final SettingsIconTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final (Color bg, Color border, Color fg) = switch (tone) {
      SettingsIconTone.neutral => (c.surface2, c.borderSubtle, c.textSecondary),
      SettingsIconTone.brand => (c.brandSubtle, c.borderSelected, c.brandText),
      SettingsIconTone.success => (
          c.isDark ? const Color(0xFF143524) : const Color(0xFFDCFCE7),
          c.isDark ? const Color(0xFF1F5438) : const Color(0xFF86EFAC),
          c.statusOnline,
        ),
      SettingsIconTone.warning => (
          c.statusWarningSubtle,
          c.statusWarningBorder,
          c.statusWarning,
        ),
      SettingsIconTone.danger => (
          c.statusDangerSubtle,
          c.statusDangerBorder,
          c.statusDangerText,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BriskRadius.full,
        border: Border.all(color: border, width: 1.0),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12.5, color: fg),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            maxLines: 1,
            style: BriskType.micro(
              isPersian: isPersian,
              color: fg,
              weight: FontWeight.w600,
              tabular: true,
            ),
          ),
        ],
      ),
    );
  }
}

/// Selectable chip matching the Chat List filter chip aesthetic.
class SettingsChoiceChip extends StatelessWidget {
  const SettingsChoiceChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.isPersian,
    this.leading,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool isPersian;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final bg = selected ? c.brandPrimary : c.surface2;
    final fg = selected ? c.brandOnPrimary : c.textSecondary;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: bg,
        borderRadius: BriskRadius.full,
        child: InkWell(
          borderRadius: BriskRadius.full,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 34),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (leading != null) ...[
                  leading!,
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: BriskType.labelStrong(
                    isPersian: isPersian,
                    color: fg,
                  ).copyWith(fontSize: 12.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Zero-blur confirmation dialog used across Settings destructive actions.
Future<bool> showSettingsConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  required String cancelLabel,
  required bool isPersian,
  bool destructive = true,
}) async {
  final c = context.briskColors;
  final confirmed = await showDialog<bool>(
    context: context,
    barrierColor: c.scrim,
    builder: (ctx) => Directionality(
      textDirection: isPersian ? TextDirection.rtl : TextDirection.ltr,
      child: Dialog(
        backgroundColor: c.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BriskRadius.lg,
          side: BorderSide(color: c.borderSubtle, width: 1.0),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    SettingsIconTile(
                      icon: destructive
                          ? LucideIcons.triangleAlert
                          : LucideIcons.circleHelp,
                      tone: destructive
                          ? SettingsIconTone.danger
                          : SettingsIconTone.brand,
                      size: 36,
                      iconSize: 18,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        title,
                        style: BriskType.sectionTitle(
                          isPersian: isPersian,
                          color: c.textPrimary,
                        ).copyWith(fontSize: 16),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  message,
                  style: BriskType.bodyCompact(
                    isPersian: isPersian,
                    color: c.textSecondary,
                  ).copyWith(height: 1.5),
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    BriskButton(
                      label: cancelLabel,
                      variant: BriskButtonVariant.secondary,
                      isPersian: isPersian,
                      onPressed: () => Navigator.of(ctx).pop(false),
                    ),
                    const SizedBox(width: 10),
                    BriskButton(
                      label: confirmLabel,
                      variant: destructive
                          ? BriskButtonVariant.destructive
                          : BriskButtonVariant.primary,
                      isPersian: isPersian,
                      onPressed: () => Navigator.of(ctx).pop(true),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  return confirmed == true;
}

/// Unified safe sign-out dialog that ALWAYS checks BOTH:
/// 1. Missing E2EE key backup (permanent risk of losing encrypted history).
/// 2. Pending unsent messages in the offline outbox.
///
/// Never calls an extra `Navigator.pop()` when mounted inline!
Future<void> showSafeSignOutDialog(
  BuildContext context, {
  required AppController controller,
  required VoidCallback? onOpenKeyBackup,
  bool popParentOnConfirm = false,
}) async {
  final s = controller.strings;
  final unsentCount = await controller.countPendingUnsentSends();
  if (!context.mounted) return;

  final backupEnabled = _isKeyBackupActive(controller);
  final unsentWarning = AppController.formatUnsentLogoutWarning(
    unsentCount,
    isRtl: s.isRtl,
  );
  final localizedUnsentWarning = BriskDigits.localize(
    unsentWarning,
    isPersian: s.isRtl,
  );
  final c = context.briskColors;

  final result = await showDialog<_SignOutAction>(
    context: context,
    barrierColor: c.scrim,
    builder: (ctx) => Directionality(
      textDirection: s.direction,
      child: Dialog(
        backgroundColor: c.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BriskRadius.lg,
          side: BorderSide(color: c.borderSubtle, width: 1.0),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const SettingsIconTile(
                      icon: LucideIcons.logOut,
                      tone: SettingsIconTone.danger,
                      size: 38,
                      iconSize: 18,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        s.isRtl ? 'خروج از حساب کاربری؟' : 'Sign out of Brisk?',
                        style: BriskType.sectionTitle(
                          isPersian: s.isRtl,
                          color: c.textPrimary,
                        ).copyWith(fontSize: 16.5),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  s.isRtl
                      ? 'نشست شما از این دستگاه حذف می‌شود و برای دسترسی دوباره باید مجدداً وارد شوید.'
                      : 'Your session will be removed from this device. You will need to sign in again to reconnect.',
                  style: BriskType.bodyCompact(
                    isPersian: s.isRtl,
                    color: c.textSecondary,
                  ).copyWith(height: 1.5),
                ),
                if (!backupEnabled) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: c.statusDangerSubtle,
                      borderRadius: BriskRadius.sm,
                      border: Border.all(color: c.statusDangerBorder, width: 1),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          LucideIcons.shieldAlert,
                          size: 17,
                          color: c.statusDangerText,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.isRtl
                                    ? 'پشتیبان کلیدهای رمزنگاری فعال نیست'
                                    : 'Encryption key backup is not active',
                                style: BriskType.labelStrong(
                                  isPersian: s.isRtl,
                                  color: c.statusDangerText,
                                ).copyWith(fontSize: 12.5),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                s.isRtl
                                    ? 'خروج بدون پشتیبان کلید یا فایل خروجی Megolm می‌تواند باعث از دست رفتن دائمی پیام‌های رمزگذاری‌شده روی این دستگاه شود.'
                                    : 'Signing out without an active key backup or exported Megolm keys may permanently lose access to encrypted message history on this device.',
                                style: BriskType.caption(
                                  isPersian: s.isRtl,
                                  color: c.statusDangerText,
                                ).copyWith(height: 1.45),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (localizedUnsentWarning.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: c.statusWarningSubtle,
                      borderRadius: BriskRadius.sm,
                      border: Border.all(color: c.statusWarningBorder, width: 1),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          LucideIcons.triangleAlert,
                          size: 16,
                          color: c.statusWarning,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            localizedUnsentWarning,
                            style: BriskType.caption(
                              isPersian: s.isRtl,
                              color: c.statusWarning,
                            ).copyWith(
                              fontWeight: FontWeight.w600,
                              height: 1.45,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                if (!backupEnabled && onOpenKeyBackup != null) ...[
                  BriskButton(
                    label: s.isRtl ? 'تنظیم پشتیبان کلید' : 'Back up keys first',
                    leadingIcon: LucideIcons.cloudUpload,
                    variant: BriskButtonVariant.primary,
                    expand: true,
                    isPersian: s.isRtl,
                    onPressed: () =>
                        Navigator.of(ctx).pop(_SignOutAction.backup),
                  ),
                  const SizedBox(height: 10),
                ],
                Row(
                  children: [
                    Expanded(
                      child: BriskButton(
                        label: s.cancel,
                        variant: BriskButtonVariant.secondary,
                        expand: true,
                        isPersian: s.isRtl,
                        onPressed: () =>
                            Navigator.of(ctx).pop(_SignOutAction.cancel),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: BriskButton(
                        label: s.signOut,
                        variant: BriskButtonVariant.destructive,
                        expand: true,
                        isPersian: s.isRtl,
                        onPressed: () =>
                            Navigator.of(ctx).pop(_SignOutAction.confirm),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  if (!context.mounted) return;
  if (result == _SignOutAction.backup) {
    onOpenKeyBackup?.call();
    return;
  }
  if (result != _SignOutAction.confirm) return;
  if (popParentOnConfirm) {
    Navigator.of(context).pop();
  }
  await controller.logout();
}

enum _SignOutAction { cancel, backup, confirm }

bool _isKeyBackupActive(AppController controller) {
  final state = controller.encryptionStatus?.backupState.toLowerCase() ?? '';
  return state == 'enabled' || state == 'creating' || state == 'enabling';
}

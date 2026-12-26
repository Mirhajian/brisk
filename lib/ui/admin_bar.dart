import 'package:flutter/material.dart';
import '../core/admin_commands.dart';
import '../core/localization.dart';
import '../core/theme.dart';

class AdminShortcutsBar extends StatelessWidget {
  const AdminShortcutsBar({
    super.key,
    required this.serverName,
    required this.onSelectCommand,
  });

  final String serverName;
  final ValueChanged<String> onSelectCommand;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: p.headerBg,
        border: Border(top: BorderSide(color: p.divider)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: p.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: p.accent.withValues(alpha: 0.25)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.terminal_rounded, size: 13, color: p.accent),
                const SizedBox(width: 5),
                Text(
                  AdminCommands.botMention(serverName),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'Menlo',
                    fontFamilyFallback: const ['SF Mono', 'monospace'],
                    color: p.accent,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: AdminCommands.shortcuts.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (_, i) {
                final s = AdminCommands.shortcuts[i];
                return Center(
                  child: Tooltip(
                    message: s.description,
                    child: _AdminShortcutChip(
                      label: s.label,
                      isDestructive: s.isDestructive,
                      onPressed: () => onSelectCommand(s.command),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _AdminShortcutChip extends StatefulWidget {
  const _AdminShortcutChip({
    required this.label,
    required this.isDestructive,
    required this.onPressed,
  });

  final String label;
  final bool isDestructive;
  final VoidCallback onPressed;

  @override
  State<_AdminShortcutChip> createState() => _AdminShortcutChipState();
}

class _AdminShortcutChipState extends State<_AdminShortcutChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = widget.isDestructive ? Colors.redAccent : p.accent;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: widget.onPressed,
          hoverColor: Colors.transparent,
          splashColor: accent.withValues(alpha: 0.14),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
            decoration: BoxDecoration(
              color: _hovered
                  ? accent.withValues(alpha: isDark ? 0.14 : 0.10)
                  : p.codeBg,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: _hovered
                    ? accent.withValues(alpha: 0.65)
                    : p.divider,
              ),
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: _hovered ? FontWeight.w600 : FontWeight.w500,
                fontFamily: 'Menlo',
                fontFamilyFallback: const ['SF Mono', 'monospace'],
                color: _hovered
                    ? accent
                    : (isDark ? const Color(0xFFD5E1EC) : const Color(0xFF28323E)),
                letterSpacing: -0.1,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<bool> confirmDestructiveAdminCommand({
  required BuildContext context,
  required AppStrings strings,
  required String command,
  required String warningReason,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final p = ctx.palette;
      final isDark = Theme.of(ctx).brightness == Brightness.dark;
      return Directionality(
        textDirection: strings.direction,
        child: Dialog(
          backgroundColor: p.sidebarBg,
          surfaceTintColor: Colors.transparent,
          elevation: 16,
          shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: p.divider),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.orangeAccent.withValues(alpha: isDark ? 0.12 : 0.10),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.orangeAccent.withValues(alpha: 0.30),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: Colors.orangeAccent.withValues(alpha: 0.18),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.warning_amber_rounded,
                            color: Colors.orangeAccent,
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            strings.destructiveTitle,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.1,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    warningReason,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: isDark ? const Color(0xFFD5E1EC) : const Color(0xFF28323E),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: p.codeBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.divider),
                    ),
                    child: SelectableText(
                      command,
                      style: TextStyle(
                        fontFamily: 'Menlo',
                        fontFamilyFallback: const ['SF Mono', 'monospace'],
                        fontSize: 12,
                        color: isDark ? const Color(0xFFF3F7FC) : const Color(0xFF1A222C),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        child: Text(strings.cancel),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.redAccent,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: Text(
                          strings.sendAnyway,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
  return result ?? false;
}

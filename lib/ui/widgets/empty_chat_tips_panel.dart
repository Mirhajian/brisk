import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../../services/models.dart';
import '../../state/app_controller.dart';
import 'motion.dart';

/// Centered empty-state panel shown in the right workspace when no chat is
/// selected, featuring interactive Appearance / Chat Mode controls and tips.
class EmptyChatTipsPanel extends StatefulWidget {
  const EmptyChatTipsPanel({
    super.key,
    required this.controller,
    required this.onOpenAppearanceSettings,
    this.onClose,
  });

  final AppController controller;
  final VoidCallback onOpenAppearanceSettings;
  final VoidCallback? onClose;

  @override
  State<EmptyChatTipsPanel> createState() => _EmptyChatTipsPanelState();
}

class _EmptyChatTipsPanelState extends State<EmptyChatTipsPanel> {
  int _tipIndex = 0;
  static const int _tipCount = 3;
  static const MethodChannel _windowChannel = MethodChannel('io.github.mirhajian.brisk/mini_panel');

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final animate = c.animationsEnabled;
    final surfaceBg = isDark ? const Color(0xFF14171C) : const Color(0xFFF3F5F8);
    final cardBg = isDark ? const Color(0xFF1E2229) : const Color(0xFFFFFFFF);
    final borderCol = isDark ? const Color(0xFF2D333D) : const Color(0xFFE1E5EB);

    return Container(
      color: surfaceBg,
      child: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 44,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (_) {
                _windowChannel.invokeMethod<void>('startDrag').catchError((_) {});
              },
              child: const SizedBox.expand(),
            ),
          ),
          if (widget.onClose != null)
            Positioned(
              top: 12,
              right: c.strings.isRtl ? null : 16,
              left: c.strings.isRtl ? 16 : null,
              child: PressScale(
                enabled: animate,
                onTap: widget.onClose,
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: cardBg,
                    border: Border.all(color: borderCol),
                  ),
                  child: Icon(Icons.close_rounded, size: 17, color: p.mutedText),
                ),
              ),
            ),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: borderCol),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.06),
                            blurRadius: 24,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: AnimatedSwitcher(
                        duration: animate ? BriskDurations.normal : Duration.zero,
                        switchInCurve: BriskCurves.easeOut,
                        child: switch (_tipIndex) {
                          0 => _buildAppearanceTip(c, p, isDark, borderCol, animate),
                          1 => _buildShortcutsTip(p, isDark, borderCol),
                          _ => _buildSecurityTip(p, isDark, borderCol),
                        },
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        _TipNavButton(
                          label: c.strings.isRtl ? 'نکته قبلی' : 'Previous Tip',
                          icon: Icons.chevron_left_rounded,
                          leadingIcon: true,
                          cardBg: cardBg,
                          borderCol: borderCol,
                          onTap: () => setState(() {
                            _tipIndex = (_tipIndex - 1 + _tipCount) % _tipCount;
                          }),
                        ),
                        const Spacer(),
                        _TipNavButton(
                          label: c.strings.isRtl ? 'نکته بعدی' : 'Next Tip',
                          icon: Icons.chevron_right_rounded,
                          leadingIcon: false,
                          cardBg: cardBg,
                          borderCol: borderCol,
                          onTap: () => setState(() {
                            _tipIndex = (_tipIndex + 1) % _tipCount;
                          }),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppearanceTip(
    AppController c,
    BriskPalette p,
    bool isDark,
    Color borderCol,
    bool animate,
  ) {
    final isSystem = c.useSystemTheme;
    final isDarkMode = !isSystem && c.themePreset.brightness == Brightness.dark;
    final isLightMode = !isSystem && c.themePreset.brightness == Brightness.light;

    return Column(
      key: const ValueKey('tip-appearance'),
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Appearance',
          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _ThemeModeChip(
              icon: Icons.contrast_rounded,
              label: 'System',
              active: isSystem,
              accent: p.accent,
              borderCol: borderCol,
              animate: animate,
              onTap: () => c.setUseSystemTheme(true),
            ),
            const SizedBox(width: 8),
            _ThemeModeChip(
              icon: Icons.dark_mode_outlined,
              label: 'Dark',
              active: isDarkMode,
              accent: p.accent,
              borderCol: borderCol,
              animate: animate,
              onTap: () => c.setThemePreset(BriskThemePreset.nightBlue),
            ),
            const SizedBox(width: 8),
            _ThemeModeChip(
              icon: Icons.light_mode_outlined,
              label: 'Light',
              active: isLightMode,
              accent: p.accent,
              borderCol: borderCol,
              animate: animate,
              onTap: () => c.setThemePreset(BriskThemePreset.dayCrisp),
            ),
          ],
        ),
        const SizedBox(height: 20),
        const Text(
          'Chat Mode',
          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _ChatModeCard(
                label: 'Minimalist',
                colorful: false,
                active: c.chatColorMode == ChatColorMode.minimalist,
                accent: p.accent,
                isDark: isDark,
                borderCol: borderCol,
                onTap: () => c.setChatColorMode(ChatColorMode.minimalist),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _ChatModeCard(
                label: 'Colorful',
                colorful: true,
                active: c.chatColorMode == ChatColorMode.colorful,
                accent: p.accent,
                isDark: isDark,
                borderCol: borderCol,
                onTap: () => c.setChatColorMode(ChatColorMode.colorful),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            Text(
              'You can change these parameters and many others in ',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: p.mutedText),
            ),
            GestureDetector(
              onTap: widget.onOpenAppearanceSettings,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Text(
                  'Settings > Appearance.',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.accent,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildShortcutsTip(BriskPalette p, bool isDark, Color borderCol) {
    const items = [
      ('⌘K', 'Focus global chat search'),
      ('⌘F', 'Search inside current chat'),
      ('⌘N', 'Start new DM or group'),
      ('⌘I', 'Toggle room info panel'),
      ('⌘,', 'Open Settings in right panel'),
      ('Esc', 'Close overlay or clear draft state'),
    ];
    return Column(
      key: const ValueKey('tip-shortcuts'),
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Keyboard Shortcuts',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 14),
        for (final (key, desc) in items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Container(
                  constraints: const BoxConstraints(minWidth: 44),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF282D36) : const Color(0xFFF0F2F5),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: borderCol),
                  ),
                  child: Text(
                    key,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: 'Menlo',
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(desc, style: TextStyle(fontSize: 12.5, color: p.mutedText)),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSecurityTip(BriskPalette p, bool isDark, Color borderCol) {
    return Column(
      key: const ValueKey('tip-security'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF3CCB7F).withValues(alpha: 0.16),
          ),
          child: const Icon(Icons.shield_rounded, color: Color(0xFF3CCB7F), size: 24),
        ),
        const SizedBox(height: 12),
        const Text(
          'Private by Default',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(
          'DMs use Matrix end-to-end encryption backed by an encrypted local SQLite store and macOS Keychain credentials.\n\nLink chips never prefetch URLs in the background, and TURN call credentials are fetched dynamically at call time.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12.3, color: p.mutedText, height: 1.48),
        ),
      ],
    );
  }
}

class _ThemeModeChip extends StatelessWidget {
  const _ThemeModeChip({
    required this.icon,
    required this.label,
    required this.active,
    required this.accent,
    required this.borderCol,
    required this.animate,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final Color accent;
  final Color borderCol;
  final bool animate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressScale(
      enabled: animate,
      onTap: onTap,
      child: AnimatedContainer(
        duration: animate ? BriskDurations.fast : Duration.zero,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: active ? accent.withValues(alpha: 0.18) : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active ? accent : borderCol,
            width: active ? 1.4 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: active ? accent : null),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: active ? accent : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatModeCard extends StatelessWidget {
  const _ChatModeCard({
    required this.label,
    required this.colorful,
    required this.active,
    required this.accent,
    required this.isDark,
    required this.borderCol,
    required this.onTap,
  });

  final String label;
  final bool colorful;
  final bool active;
  final Color accent;
  final bool isDark;
  final Color borderCol;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? const Color(0xFF171B22) : const Color(0xFFF3F6FA);
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: BriskDurations.fast,
              height: 108,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: active ? accent : borderCol,
                  width: active ? 1.8 : 1.0,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _MiniRow(
                    dotColor: const Color(0xFF43C59E),
                    lineColor: colorful ? accent.withValues(alpha: 0.72) : Colors.grey.withValues(alpha: 0.48),
                    longWidth: 80,
                    shortWidth: 52,
                    tintBar: colorful,
                  ),
                  const SizedBox(height: 12),
                  _MiniRow(
                    dotColor: const Color(0xFFF0B429),
                    lineColor: colorful ? const Color(0xFF7B8FF7).withValues(alpha: 0.65) : Colors.grey.withValues(alpha: 0.42),
                    longWidth: 68,
                    shortWidth: 44,
                    tintBar: colorful,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.2,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: active ? accent : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.75),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniRow extends StatelessWidget {
  const _MiniRow({
    required this.dotColor,
    required this.lineColor,
    required this.longWidth,
    required this.shortWidth,
    required this.tintBar,
  });

  final Color dotColor;
  final Color lineColor;
  final double longWidth;
  final double shortWidth;
  final bool tintBar;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(Colors.white.withValues(alpha: 0.25), dotColor),
                dotColor,
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            decoration: BoxDecoration(
              color: tintBar ? lineColor.withValues(alpha: 0.22) : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 4.5,
                  width: longWidth,
                  decoration: BoxDecoration(
                    color: lineColor,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  height: 4,
                  width: shortWidth,
                  decoration: BoxDecoration(
                    color: lineColor.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _TipNavButton extends StatelessWidget {
  const _TipNavButton({
    required this.label,
    required this.icon,
    required this.leadingIcon,
    required this.cardBg,
    required this.borderCol,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool leadingIcon;
  final Color cardBg;
  final Color borderCol;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressScale(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: borderCol),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leadingIcon) ...[
              Icon(icon, size: 15),
              const SizedBox(width: 3),
            ],
            Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
            if (!leadingIcon) ...[
              const SizedBox(width: 3),
              Icon(icon, size: 15),
            ],
          ],
        ),
      ),
    );
  }
}

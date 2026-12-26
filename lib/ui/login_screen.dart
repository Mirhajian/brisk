import 'package:flutter/material.dart';
import '../core/theme.dart';
import '../state/app_controller.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final TextEditingController _serverCtrl;
  final TextEditingController _userCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();
  final TextEditingController _confirmPassCtrl = TextEditingController();
  final TextEditingController _tokenCtrl = TextEditingController();
  bool _obscure = true;
  bool _isRegister = false;
  String? _localError;

  @override
  void initState() {
    super.initState();
    _serverCtrl = TextEditingController(text: widget.controller.defaultHomeserverUrl);
  }

  @override
  void dispose() {
    _serverCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _confirmPassCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  void _setMode(bool register) {
    if (_isRegister == register) return;
    setState(() {
      _isRegister = register;
      _localError = null;
      widget.controller.authError = null;
    });
  }

  void _submit() {
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    if (user.isEmpty || pass.isEmpty) return;

    if (_isRegister) {
      if (pass != _confirmPassCtrl.text) {
        setState(() => _localError = widget.controller.strings.passwordsDoNotMatch);
        return;
      }
      setState(() => _localError = null);
      widget.controller.register(
        homeserverUrl: _serverCtrl.text.trim(),
        username: user,
        password: pass,
        registrationToken: _tokenCtrl.text.trim().isEmpty ? null : _tokenCtrl.text.trim(),
      );
      return;
    }

    setState(() => _localError = null);
    widget.controller.login(
      homeserverUrl: _serverCtrl.text.trim(),
      username: user,
      password: pass,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final busy = c.authPhase == AuthPhase.loggingIn || c.authPhase == AuthPhase.checking;
    final shownError = _localError ?? c.authError;
    final animDuration = c.animationsEnabled ? const Duration(milliseconds: 220) : Duration.zero;
    final fastDuration = c.animationsEnabled ? const Duration(milliseconds: 180) : Duration.zero;

    return Directionality(
      textDirection: s.direction,
      child: Scaffold(
        body: Stack(
          children: [
            // Lightweight atmospheric radial glow layers (no blur overhead).
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(-0.28, -0.42),
                      radius: 0.95,
                      colors: [
                        p.accent.withValues(alpha: isDark ? 0.16 : 0.10),
                        p.accent.withValues(alpha: isDark ? 0.04 : 0.02),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.45, 1.0],
                    ),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0.55, 0.58),
                      radius: 0.85,
                      colors: [
                        const Color(0xFF21D4FD).withValues(alpha: isDark ? 0.08 : 0.06),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 1.0],
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final narrow = constraints.maxWidth < 460;
                  final outerPad = narrow ? 16.0 : 24.0;
                  final cardPad = narrow ? 20.0 : 28.0;

                  return Center(
                    child: SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: EdgeInsets.all(outerPad),
                      child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 416),
                      child: Container(
                        padding: EdgeInsets.all(cardPad),
                        decoration: BoxDecoration(
                          color: p.sidebarBg,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                            color: isDark
                                ? p.divider.withValues(alpha: 0.95)
                                : p.divider,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.08),
                              blurRadius: 32,
                              offset: const Offset(0, 14),
                            ),
                            BoxShadow(
                              color: p.accent.withValues(alpha: isDark ? 0.07 : 0.04),
                              blurRadius: 24,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _AuthHeader(
                              controller: c,
                              isDark: isDark,
                              compact: narrow,
                            ),
                            if (c.isAddingAccount && c.session != null) ...[
                              const SizedBox(height: 10),
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: TextButton.icon(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(horizontal: 6),
                                  ),
                                  icon: Icon(
                                    s.isRtl ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
                                    size: 16,
                                  ),
                                  label: Text(
                                    s.isRtl
                                        ? 'بازگشت به ${c.session!.userId}'
                                        : 'Back to ${c.session!.userId}',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  onPressed: c.cancelAddAccount,
                                ),
                              ),
                            ],
                            SizedBox(height: narrow ? 18 : 22),
                            AnimatedSize(
                              duration: animDuration,
                              curve: Curves.easeOutCubic,
                              alignment: Alignment.topCenter,
                              child: c.authPhase == AuthPhase.checking
                                  ? Center(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(vertical: 28),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            SizedBox(
                                              width: 28,
                                              height: 28,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2.5,
                                                color: p.accent,
                                              ),
                                            ),
                                            const SizedBox(height: 14),
                                            Text(
                                              s.restoringSession,
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: p.mutedText,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    )
                                  : Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        _SegmentedModeControl(
                                          signInLabel: s.signIn,
                                          createAccountLabel: s.createAccount,
                                          isRegister: _isRegister,
                                          enabled: !busy,
                                          duration: fastDuration,
                                          onChanged: _setMode,
                                        ),
                                        const SizedBox(height: 18),
                                        TextField(
                                          controller: _serverCtrl,
                                          enabled: !busy,
                                          decoration: InputDecoration(
                                            labelText: s.homeserverLabel,
                                            prefixIcon: const Icon(Icons.dns_rounded, size: 18),
                                          ),
                                        ),
                                        const SizedBox(height: 12),
                                        TextField(
                                          controller: _userCtrl,
                                          enabled: !busy,
                                          autofocus: true,
                                          textInputAction: TextInputAction.next,
                                          decoration: InputDecoration(
                                            labelText: s.usernameLabel,
                                            hintText: _isRegister ? 'e.g. alex' : '@user:example.com or user',
                                            prefixIcon: const Icon(Icons.person_outline_rounded, size: 18),
                                          ),
                                        ),
                                        const SizedBox(height: 12),
                                        TextField(
                                          controller: _passCtrl,
                                          enabled: !busy,
                                          obscureText: _obscure,
                                          textInputAction:
                                              _isRegister ? TextInputAction.next : TextInputAction.done,
                                          onSubmitted: _isRegister ? null : (_) => _submit(),
                                          decoration: InputDecoration(
                                            labelText: s.passwordLabel,
                                            prefixIcon: const Icon(Icons.lock_outline_rounded, size: 18),
                                            suffixIcon: IconButton(
                                              icon: Icon(
                                                _obscure
                                                    ? Icons.visibility_rounded
                                                    : Icons.visibility_off_rounded,
                                                size: 18,
                                              ),
                                              onPressed: () => setState(() => _obscure = !_obscure),
                                            ),
                                          ),
                                        ),
                                        AnimatedSwitcher(
                                          duration: animDuration,
                                          switchInCurve: Curves.easeOutCubic,
                                          switchOutCurve: Curves.easeInCubic,
                                          transitionBuilder: (child, anim) => FadeTransition(
                                            opacity: anim,
                                            child: SizeTransition(
                                              sizeFactor: anim,
                                              alignment: Alignment.topCenter,
                                              child: child,
                                            ),
                                          ),
                                          child: _isRegister
                                              ? Column(
                                                  key: const ValueKey('register-extra-fields'),
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    const SizedBox(height: 12),
                                                    TextField(
                                                      controller: _confirmPassCtrl,
                                                      enabled: !busy,
                                                      obscureText: _obscure,
                                                      textInputAction: TextInputAction.next,
                                                      decoration: InputDecoration(
                                                        labelText: s.confirmPasswordLabel,
                                                        prefixIcon:
                                                            const Icon(Icons.lock_reset_rounded, size: 18),
                                                      ),
                                                    ),
                                                    const SizedBox(height: 12),
                                                    TextField(
                                                      controller: _tokenCtrl,
                                                      enabled: !busy,
                                                      onSubmitted: (_) => _submit(),
                                                      decoration: InputDecoration(
                                                        labelText: s.registrationTokenLabel,
                                                        prefixIcon: const Icon(Icons.key_rounded, size: 18),
                                                      ),
                                                    ),
                                                  ],
                                                )
                                              : const SizedBox.shrink(key: ValueKey('signin-no-extra')),
                                        ),
                                        AnimatedSize(
                                          duration: fastDuration,
                                          curve: Curves.easeOutCubic,
                                          child: shownError == null
                                              ? const SizedBox.shrink()
                                              : Padding(
                                                  padding: const EdgeInsets.only(top: 12),
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 10,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: Colors.redAccent.withValues(alpha: 0.12),
                                                      borderRadius: BorderRadius.circular(12),
                                                      border: Border.all(
                                                        color: Colors.redAccent.withValues(alpha: 0.30),
                                                      ),
                                                    ),
                                                    child: Row(
                                                      crossAxisAlignment: CrossAxisAlignment.start,
                                                      children: [
                                                        const Padding(
                                                          padding: EdgeInsets.only(top: 1),
                                                          child: Icon(
                                                            Icons.error_outline_rounded,
                                                            size: 16,
                                                            color: Colors.redAccent,
                                                          ),
                                                        ),
                                                        const SizedBox(width: 8),
                                                        Expanded(
                                                          child: Text(
                                                            shownError,
                                                            style: const TextStyle(
                                                              color: Colors.redAccent,
                                                              fontSize: 12,
                                                              height: 1.35,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                        ),
                                        const SizedBox(height: 20),
                                        FilledButton(
                                          onPressed: busy ? null : _submit,
                                          style: FilledButton.styleFrom(
                                            backgroundColor: p.accent,
                                            foregroundColor: Colors.white,
                                            disabledBackgroundColor: p.accent.withValues(alpha: 0.5),
                                            padding: const EdgeInsets.symmetric(vertical: 14),
                                            elevation: 0,
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(14),
                                            ),
                                          ),
                                          child: busy
                                              ? Row(
                                                  mainAxisAlignment: MainAxisAlignment.center,
                                                  children: [
                                                    const SizedBox(
                                                      width: 16,
                                                      height: 16,
                                                      child: CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                        color: Colors.white,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 10),
                                                    Text(
                                                      _isRegister ? s.creatingAccount : s.signingIn,
                                                      style: const TextStyle(fontWeight: FontWeight.w600),
                                                    ),
                                                  ],
                                                )
                                              : AnimatedSwitcher(
                                                  duration: fastDuration,
                                                  child: Text(
                                                    _isRegister ? s.createAccount : s.signIn,
                                                    key: ValueKey(_isRegister),
                                                    style: const TextStyle(
                                                      fontSize: 14,
                                                      fontWeight: FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                        ),
                                      ],
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AuthHeader extends StatelessWidget {
  const _AuthHeader({
    required this.controller,
    required this.isDark,
    required this.compact,
  });

  final AppController controller;
  final bool isDark;
  final bool compact;

  Color _presetSwatch(BriskThemePreset preset) {
    return switch (preset) {
      BriskThemePreset.nightBlue => const Color(0xFF17212B),
      BriskThemePreset.tintedSlate => const Color(0xFF282B35),
      BriskThemePreset.dayClassic => const Color(0xFFDDE7DF),
      BriskThemePreset.dayCrisp => const Color(0xFFE9EFF5),
    };
  }

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;
    final p = context.palette;

    return Row(
      children: [
        BriskLogoMark(size: compact ? 36 : 42),
        SizedBox(width: compact ? 10 : 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s.appName,
                style: TextStyle(
                  fontSize: compact ? 20 : 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                ),
              ),
              Text(
                s.tagline,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: p.mutedText),
              ),
            ],
          ),
        ),
        const SizedBox(width: 4),
        Tooltip(
          message: s.languageToggle,
          child: Material(
            color: p.searchFill.withValues(alpha: isDark ? 0.7 : 0.85),
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: controller.toggleLanguage,
              child: Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: p.divider),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.translate_rounded, size: 15, color: p.mutedText),
                    if (!compact) ...[
                      const SizedBox(width: 4),
                      Text(
                        s.isRtl ? 'EN' : 'فا',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white70 : const Color(0xFF2B3440),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        PopupMenuButton<BriskThemePreset>(
          tooltip: s.themes,
          offset: const Offset(0, 38),
          onSelected: controller.setThemePreset,
          itemBuilder: (context) => [
            for (final preset in BriskThemePreset.values)
              PopupMenuItem<BriskThemePreset>(
                value: preset,
                height: 38,
                child: Row(
                  children: [
                    Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: _presetSwatch(preset),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: controller.themePreset == preset
                              ? p.accent
                              : p.mutedText.withValues(alpha: 0.45),
                          width: controller.themePreset == preset ? 2 : 1,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        preset.label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: controller.themePreset == preset
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                    if (controller.themePreset == preset)
                      Icon(Icons.check_rounded, size: 16, color: p.accent),
                  ],
                ),
              ),
          ],
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: p.searchFill.withValues(alpha: isDark ? 0.7 : 0.85),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.divider),
            ),
            child: Icon(
              isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
              size: 16,
              color: p.accent,
            ),
          ),
        ),
      ],
    );
  }
}

class _SegmentedModeControl extends StatelessWidget {
  const _SegmentedModeControl({
    required this.signInLabel,
    required this.createAccountLabel,
    required this.isRegister,
    required this.enabled,
    required this.duration,
    required this.onChanged,
  });

  final String signInLabel;
  final String createAccountLabel;
  final bool isRegister;
  final bool enabled;
  final Duration duration;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      height: 40,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: p.codeBg,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: p.divider.withValues(alpha: 0.75)),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: duration,
            curve: Curves.easeOutCubic,
            alignment: isRegister
                ? AlignmentDirectional.centerEnd
                : AlignmentDirectional.centerStart,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1.0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: isDark ? p.surfaceElevated : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: p.accent.withValues(alpha: isDark ? 0.28 : 0.22),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.08),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: _SegmentLabel(
                  label: signInLabel,
                  active: !isRegister,
                  duration: duration,
                  onTap: enabled ? () => onChanged(false) : null,
                ),
              ),
              Expanded(
                child: _SegmentLabel(
                  label: createAccountLabel,
                  active: isRegister,
                  duration: duration,
                  onTap: enabled ? () => onChanged(true) : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SegmentLabel extends StatelessWidget {
  const _SegmentLabel({
    required this.label,
    required this.active,
    required this.duration,
    required this.onTap,
  });

  final String label;
  final bool active;
  final Duration duration;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: AnimatedDefaultTextStyle(
          duration: duration,
          curve: Curves.easeOutCubic,
          style: TextStyle(
            fontSize: 13,
            fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            color: active ? p.accent : p.mutedText,
            fontFamilyFallback: const ['Vazirmatn', '.AppleSystemUIFont', 'SF Pro Text'],
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}

/// Original minimalist geometric emblem for Brisk: two angled speed chevrons
/// representing fast, direct messaging.
class BriskLogoMark extends StatelessWidget {
  const BriskLogoMark({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final asset = isDark
        ? 'assets/icons/brisk_glass_dark.png'
        : 'assets/icons/brisk_glass_light.png';
    return SizedBox(
      width: size,
      height: size,
      child: Image.asset(
        asset,
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        errorBuilder: (_, _, _) => Image.asset(
          'assets/logo/brisk_logo.png',
          width: size,
          height: size,
          fit: BoxFit.contain,
        ),
      ),
    );
  }
}

class _BriskMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.11
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final p1 = Path()
      ..moveTo(size.width * 0.26, size.height * 0.32)
      ..lineTo(size.width * 0.52, size.height * 0.50)
      ..lineTo(size.width * 0.26, size.height * 0.68);
    final p2 = Path()
      ..moveTo(size.width * 0.54, size.height * 0.32)
      ..lineTo(size.width * 0.78, size.height * 0.50)
      ..lineTo(size.width * 0.54, size.height * 0.68);

    canvas.drawPath(p1, paint);
    canvas.drawPath(p2, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

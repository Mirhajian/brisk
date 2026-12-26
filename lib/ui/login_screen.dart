import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/theme.dart';
import '../state/app_controller.dart';
import 'onboarding_flow.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.controller,
    this.initialShowOnboarding,
  });

  final AppController controller;

  /// Explicitly control whether the multi-stage onboarding carousel is shown
  /// first. When `null`, real launches show onboarding until
  /// [kOnboardingSeenPrefKey] is saved, while headless `flutter test` runs jump
  /// directly to the Sign in / Create account form.
  final bool? initialShowOnboarding;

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
  bool _showOnboarding = false;
  bool _prefsResolved = false;

  bool get _isFlutterTest =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  @override
  void initState() {
    super.initState();
    _serverCtrl = TextEditingController(text: widget.controller.defaultHomeserverUrl);
    _resolveInitialOnboarding();
  }

  void _resolveInitialOnboarding() {
    final explicit = widget.initialShowOnboarding;
    if (explicit != null) {
      _showOnboarding = explicit;
      _prefsResolved = true;
      return;
    }

    if (_isFlutterTest ||
        (widget.controller.isAddingAccount && widget.controller.session != null)) {
      _showOnboarding = false;
      _prefsResolved = true;
      return;
    }

    _prefsResolved = false;
    _loadOnboardingSeen();
  }

  Future<void> _loadOnboardingSeen() async {
    bool seen = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      seen = prefs.getBool(kOnboardingSeenPrefKey) ?? false;
    } catch (_) {
      seen = false;
    }
    if (!mounted) return;
    setState(() {
      _showOnboarding = !seen;
      _prefsResolved = true;
    });
  }

  Future<void> _markOnboardingSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kOnboardingSeenPrefKey, true);
    } catch (_) {}
  }

  void _completeOnboarding() {
    if (_showOnboarding) {
      setState(() => _showOnboarding = false);
    }
    unawaited(_markOnboardingSeen());
  }

  void _reopenOnboarding() {
    FocusScope.of(context).unfocus();
    setState(() => _showOnboarding = true);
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

    unawaited(_markOnboardingSeen());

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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canvasBg = isDark ? kBriskObsidianCanvas : kBriskLightCanvas;

    if (c.authPhase != AuthPhase.checking && !_prefsResolved) {
      return Scaffold(backgroundColor: canvasBg);
    }

    final shouldShowGuide = c.authPhase != AuthPhase.checking && _showOnboarding;
    final switchDuration =
        c.animationsEnabled ? const Duration(milliseconds: 320) : Duration.zero;

    return AnimatedSwitcher(
      duration: switchDuration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.985, end: 1.0).animate(anim),
          child: child,
        ),
      ),
      child: shouldShowGuide
          ? OnboardingFlow(
              key: const ValueKey('onboarding-flow'),
              controller: c,
              onComplete: _completeOnboarding,
            )
          : _buildAuthForm(context),
    );
  }

  Widget _buildAuthForm(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final busy = c.authPhase == AuthPhase.loggingIn || c.authPhase == AuthPhase.checking;
    final shownError = _localError ?? c.authError;
    final animDuration = c.animationsEnabled ? const Duration(milliseconds: 220) : Duration.zero;
    final fastDuration = c.animationsEnabled ? const Duration(milliseconds: 180) : Duration.zero;

    final canvasBg = isDark ? kBriskObsidianCanvas : kBriskLightCanvas;
    final cardSurface = isDark ? kBriskObsidianSurface : kBriskLightSurface;
    final cardBorder = isDark ? kBriskObsidianBorder : kBriskLightBorder;
    final mutedText = isDark ? const Color(0xFF8C9BB0) : const Color(0xFF606D80);
    final fieldFill = isDark ? const Color(0xFF141E30) : const Color(0xFFF3F5F8);
    final fieldBorder = isDark ? const Color(0x16FFFFFF) : const Color(0xFFDDE3EC);

    final inputTheme = InputDecorationTheme(
      filled: true,
      fillColor: fieldFill,
      labelStyle: TextStyle(fontSize: 13, color: mutedText),
      hintStyle: TextStyle(fontSize: 13, color: mutedText.withValues(alpha: 0.7)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide(color: fieldBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide(color: fieldBorder),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide(color: fieldBorder.withValues(alpha: 0.5)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide(color: p.accent, width: 1.3),
      ),
    );

    return Directionality(
      key: const ValueKey('auth-form'),
      textDirection: s.direction,
      child: Scaffold(
        backgroundColor: canvasBg,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 460;
              final outerPad = narrow ? 16.0 : 28.0;
              final cardPad = narrow ? 22.0 : 30.0;

              return Center(
                child: SingleChildScrollView(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.all(outerPad),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (c.authPhase != AuthPhase.checking)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10, left: 2, right: 2),
                            child: Row(
                              children: [
                                TextButton.icon(
                                  onPressed: busy ? null : _reopenOnboarding,
                                  style: TextButton.styleFrom(
                                    foregroundColor: mutedText,
                                    minimumSize: const Size(0, 30),
                                    padding: const EdgeInsets.symmetric(horizontal: 8),
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  icon: Icon(
                                    s.isRtl
                                        ? Icons.arrow_forward_rounded
                                        : Icons.arrow_back_rounded,
                                    size: 14,
                                  ),
                                  label: Text(
                                    s.isRtl ? 'مرور' : 'Overview',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                const Spacer(),
                                BriskUtilityControls(
                                  controller: c,
                                  isDark: isDark,
                                  compact: narrow,
                                ),
                              ],
                            ),
                          ),
                        Container(
                          padding: EdgeInsets.all(cardPad),
                          decoration: BoxDecoration(
                            color: cardSurface,
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(color: cardBorder),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.06),
                                blurRadius: 32,
                                offset: const Offset(0, 14),
                              ),
                            ],
                          ),
                          child: Theme(
                            data: Theme.of(context).copyWith(inputDecorationTheme: inputTheme),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _AuthHeader(
                                  controller: c,
                                  isDark: isDark,
                                  compact: narrow,
                                  mutedText: mutedText,
                                  showControls: c.authPhase == AuthPhase.checking,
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
                                        s.isRtl
                                            ? Icons.arrow_forward_rounded
                                            : Icons.arrow_back_rounded,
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
                                SizedBox(height: narrow ? 20 : 24),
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
                                                  width: 26,
                                                  height: 26,
                                                  child: CircularProgressIndicator(
                                                    strokeWidth: 2.2,
                                                    color: p.accent,
                                                  ),
                                                ),
                                                const SizedBox(height: 14),
                                                Text(
                                                  s.restoringSession,
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    color: mutedText,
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
                                                hintText: 'https://matrix.example.com',
                                                prefixIcon: Icon(
                                                  Icons.dns_rounded,
                                                  size: 18,
                                                  color: mutedText,
                                                ),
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
                                                hintText: _isRegister
                                                    ? 'e.g. alex'
                                                    : '@user:example.com or user',
                                                prefixIcon: Icon(
                                                  Icons.person_outline_rounded,
                                                  size: 18,
                                                  color: mutedText,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(height: 12),
                                            TextField(
                                              controller: _passCtrl,
                                              enabled: !busy,
                                              obscureText: _obscure,
                                              textInputAction: _isRegister
                                                  ? TextInputAction.next
                                                  : TextInputAction.done,
                                              onSubmitted: _isRegister ? null : (_) => _submit(),
                                              decoration: InputDecoration(
                                                labelText: s.passwordLabel,
                                                prefixIcon: Icon(
                                                  Icons.lock_outline_rounded,
                                                  size: 18,
                                                  color: mutedText,
                                                ),
                                                suffixIcon: IconButton(
                                                  icon: Icon(
                                                    _obscure
                                                        ? Icons.visibility_rounded
                                                        : Icons.visibility_off_rounded,
                                                    size: 18,
                                                    color: mutedText,
                                                  ),
                                                  onPressed: () =>
                                                      setState(() => _obscure = !_obscure),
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
                                                            prefixIcon: Icon(
                                                              Icons.lock_reset_rounded,
                                                              size: 18,
                                                              color: mutedText,
                                                            ),
                                                          ),
                                                        ),
                                                        const SizedBox(height: 12),
                                                        TextField(
                                                          controller: _tokenCtrl,
                                                          enabled: !busy,
                                                          onSubmitted: (_) => _submit(),
                                                          decoration: InputDecoration(
                                                            labelText: s.registrationTokenLabel,
                                                            prefixIcon: Icon(
                                                              Icons.key_rounded,
                                                              size: 18,
                                                              color: mutedText,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    )
                                                  : const SizedBox.shrink(
                                                      key: ValueKey('signin-no-extra'),
                                                    ),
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
                                                          color: Colors.redAccent
                                                              .withValues(alpha: 0.10),
                                                          borderRadius: BorderRadius.circular(12),
                                                          border: Border.all(
                                                            color: Colors.redAccent
                                                                .withValues(alpha: 0.28),
                                                          ),
                                                        ),
                                                        child: Row(
                                                          crossAxisAlignment:
                                                              CrossAxisAlignment.start,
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
                                                disabledBackgroundColor:
                                                    p.accent.withValues(alpha: 0.5),
                                                padding: const EdgeInsets.symmetric(vertical: 14),
                                                elevation: 0,
                                                shape: RoundedRectangleBorder(
                                                  borderRadius: BorderRadius.circular(13),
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
                                                          _isRegister
                                                              ? s.creatingAccount
                                                              : s.signingIn,
                                                          style: const TextStyle(
                                                            fontWeight: FontWeight.w600,
                                                          ),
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
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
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
    required this.mutedText,
    required this.showControls,
  });

  final AppController controller;
  final bool isDark;
  final bool compact;
  final Color mutedText;
  final bool showControls;

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;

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
                  letterSpacing: s.isRtl ? 0 : -0.4,
                ),
              ),
              Text(
                s.tagline,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: mutedText),
              ),
            ],
          ),
        ),
        if (showControls) ...[
          const SizedBox(width: 6),
          BriskUtilityControls(
            controller: controller,
            isDark: isDark,
            compact: compact,
          ),
        ],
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final trackBg = isDark ? const Color(0xFF0A101C) : const Color(0xFFF1F4F8);
    final trackBorder = isDark ? kBriskObsidianBorder : kBriskLightBorder;
    final pillBg = isDark ? const Color(0xFF172236) : Colors.white;
    final mutedText = isDark ? const Color(0xFF8C9BB0) : const Color(0xFF606D80);

    return Container(
      height: 40,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: trackBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: trackBorder),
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
                  color: pillBg,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: isDark ? const Color(0x20FFFFFF) : const Color(0x10000000),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.06),
                      blurRadius: 6,
                      offset: const Offset(0, 1),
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
                  activeColor: isDark ? const Color(0xFFF3F6FA) : const Color(0xFF0E1522),
                  inactiveColor: mutedText,
                  duration: duration,
                  onTap: enabled ? () => onChanged(false) : null,
                ),
              ),
              Expanded(
                child: _SegmentLabel(
                  label: createAccountLabel,
                  active: isRegister,
                  activeColor: isDark ? const Color(0xFFF3F6FA) : const Color(0xFF0E1522),
                  inactiveColor: mutedText,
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
    required this.activeColor,
    required this.inactiveColor,
    required this.duration,
    required this.onTap,
  });

  final String label;
  final bool active;
  final Color activeColor;
  final Color inactiveColor;
  final Duration duration;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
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
            color: active ? activeColor : inactiveColor,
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
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    );
  }
}

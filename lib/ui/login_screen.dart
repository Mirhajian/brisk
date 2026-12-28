import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show TargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/app_controller.dart';
import 'design/design_system.dart';
import 'onboarding_flow.dart';

/// Login & Account Creation screen (`DESIGN.md` Phase 2C).
///
/// Solid surfaces, zero blur/glow, neutral placeholder hints (no personal
/// domains), macOS traffic-light safe area, and full EN/FA RTL support.
/// QR sign-in (MSC4108) is intentionally deferred until Tuwunel migration.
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
  static const MethodChannel _windowChannel =
      MethodChannel('io.github.mirhajian.brisk/mini_panel');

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

  bool _isMacOS(BuildContext context) =>
      Theme.of(context).platform == TargetPlatform.macOS ||
      (!kIsWeb && Platform.isMacOS);

  @override
  void initState() {
    super.initState();
    _serverCtrl =
        TextEditingController(text: widget.controller.defaultHomeserverUrl);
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
        (widget.controller.isAddingAccount &&
            widget.controller.session != null)) {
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
    final server = _serverCtrl.text.trim();
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    if (server.isEmpty) {
      setState(
        () => _localError = widget.controller.strings.isRtl
            ? 'نشانی سرور را وارد کنید'
            : 'Enter a homeserver URL',
      );
      return;
    }
    if (user.isEmpty || pass.isEmpty) return;

    unawaited(_markOnboardingSeen());

    if (_isRegister) {
      if (pass != _confirmPassCtrl.text) {
        setState(
          () => _localError = widget.controller.strings.passwordsDoNotMatch,
        );
        return;
      }
      setState(() => _localError = null);
      widget.controller.register(
        homeserverUrl: server,
        username: user,
        password: pass,
        registrationToken:
            _tokenCtrl.text.trim().isEmpty ? null : _tokenCtrl.text.trim(),
      );
      return;
    }

    setState(() => _localError = null);
    widget.controller.login(
      homeserverUrl: server,
      username: user,
      password: pass,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final colors = context.briskColors;

    if (c.authPhase != AuthPhase.checking && !_prefsResolved) {
      return Scaffold(backgroundColor: colors.canvas);
    }

    final shouldShowGuide = c.authPhase != AuthPhase.checking && _showOnboarding;
    final switchDuration = c.animationsEnabled
        ? const Duration(milliseconds: 220)
        : Duration.zero;

    return AnimatedSwitcher(
      duration: switchDuration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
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
    final ctrl = widget.controller;
    final s = ctrl.strings;
    final colors = context.briskColors;
    final isDark = colors.isDark;
    final isMacOS = _isMacOS(context);
    final busy = ctrl.authPhase == AuthPhase.loggingIn ||
        ctrl.authPhase == AuthPhase.checking;
    final shownError = _localError ?? ctrl.authError;
    final animDuration = ctrl.animationsEnabled
        ? const Duration(milliseconds: 180)
        : Duration.zero;

    final inputTheme = InputDecorationTheme(
      filled: true,
      fillColor: colors.surface2,
      labelStyle: BriskType.caption(
        isPersian: s.isRtl,
        color: colors.textSecondary,
      ),
      hintStyle: BriskType.bodyCompact(
        isPersian: s.isRtl,
        color: colors.textMuted,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BriskRadius.md,
        borderSide: BorderSide(color: colors.borderSubtle),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BriskRadius.md,
        borderSide: BorderSide(color: colors.borderSubtle),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BriskRadius.md,
        borderSide: BorderSide(color: colors.borderSubtle.withValues(alpha: 0.5)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BriskRadius.md,
        borderSide: BorderSide(color: colors.brandPrimary, width: 1.5),
      ),
    );

    return Directionality(
      key: const ValueKey('auth-form'),
      textDirection: s.direction,
      child: Scaffold(
        backgroundColor: colors.canvas,
        body: Column(
          children: [
            // Dedicated macOS titlebar safe area so window traffic lights never
            // collide with utility controls or auth card on short windows.
            if (isMacOS)
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanStart: (_) {
                  if (!kIsWeb && Platform.isMacOS) {
                    _windowChannel
                        .invokeMethod<void>('startDrag')
                        .catchError((_) {});
                  }
                },
                child: const SizedBox(
                  key: ValueKey('login-macos-titlebar-safe-area'),
                  height: 36,
                  width: double.infinity,
                ),
              ),
            Expanded(
              child: SafeArea(
                top: !isMacOS,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final narrow = constraints.maxWidth < 480;
                    final outerPad = narrow ? 16.0 : 28.0;
                    final cardPad = narrow ? 20.0 : 28.0;

                    return Center(
                      child: SingleChildScrollView(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: EdgeInsets.all(outerPad),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 428),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (ctrl.authPhase != AuthPhase.checking)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: Row(
                                    children: [
                                      BriskButton(
                                        label: s.isRtl ? 'مرور' : 'Overview',
                                        leadingIcon: s.isRtl
                                            ? LucideIcons.arrowRight
                                            : LucideIcons.arrowLeft,
                                        variant: BriskButtonVariant.ghost,
                                        compact: true,
                                        isPersian: s.isRtl,
                                        onPressed:
                                            busy ? null : _reopenOnboarding,
                                      ),
                                      const Spacer(),
                                      BriskUtilityControls(
                                        controller: ctrl,
                                        isDark: isDark,
                                        compact: narrow,
                                      ),
                                    ],
                                  ),
                                ),
                              Container(
                                padding: EdgeInsets.all(cardPad),
                                decoration: BoxDecoration(
                                  color: colors.surface1,
                                  borderRadius: BriskRadius.lg,
                                  border: Border.all(color: colors.borderSubtle),
                                ),
                                child: Theme(
                                  data: Theme.of(context)
                                      .copyWith(inputDecorationTheme: inputTheme),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _AuthHeader(
                                        controller: ctrl,
                                        isDark: isDark,
                                        compact: narrow,
                                        showControls:
                                            ctrl.authPhase == AuthPhase.checking,
                                      ),
                                      if (ctrl.isAddingAccount &&
                                          ctrl.session != null) ...[
                                        const SizedBox(height: 12),
                                        Align(
                                          alignment:
                                              AlignmentDirectional.centerStart,
                                          child: BriskButton(
                                            label: s.isRtl
                                                ? 'بازگشت به ${ctrl.session!.userId}'
                                                : 'Back to ${ctrl.session!.userId}',
                                            leadingIcon: s.isRtl
                                                ? LucideIcons.arrowRight
                                                : LucideIcons.arrowLeft,
                                            variant: BriskButtonVariant.ghost,
                                            compact: true,
                                            isPersian: s.isRtl,
                                            onPressed: ctrl.cancelAddAccount,
                                          ),
                                        ),
                                      ],
                                      SizedBox(height: narrow ? 20 : 24),
                                      AnimatedSize(
                                        duration: animDuration,
                                        curve: Curves.easeOutCubic,
                                        alignment: Alignment.topCenter,
                                        child: ctrl.authPhase ==
                                                AuthPhase.checking
                                            ? Center(
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                    vertical: 28,
                                                  ),
                                                  child: Column(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      SizedBox(
                                                        width: 24,
                                                        height: 24,
                                                        child:
                                                            CircularProgressIndicator(
                                                          strokeWidth: 2.2,
                                                          color: colors
                                                              .brandPrimary,
                                                        ),
                                                      ),
                                                      const SizedBox(
                                                        height: 14,
                                                      ),
                                                      Text(
                                                        s.restoringSession,
                                                        style: BriskType
                                                            .bodyCompact(
                                                          isPersian: s.isRtl,
                                                          color: colors
                                                              .textSecondary,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              )
                                            : Column(
                                                mainAxisSize: MainAxisSize.min,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.stretch,
                                                children: [
                                                  _SegmentedModeControl(
                                                    signInLabel: s.signIn,
                                                    createAccountLabel:
                                                        s.createAccount,
                                                    isRegister: _isRegister,
                                                    enabled: !busy,
                                                    isPersian: s.isRtl,
                                                    duration: animDuration,
                                                    onChanged: _setMode,
                                                  ),
                                                  const SizedBox(height: 18),
                                                  TextField(
                                                    controller: _serverCtrl,
                                                    enabled: !busy,
                                                    style: BriskType.body(
                                                      color: colors.textPrimary,
                                                    ),
                                                    decoration: InputDecoration(
                                                      labelText:
                                                          s.homeserverLabel,
                                                      hintText:
                                                          'https://matrix.example.org',
                                                      prefixIcon: Icon(
                                                        LucideIcons.server,
                                                        size: 17,
                                                        color: colors.textMuted,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(height: 12),
                                                  TextField(
                                                    controller: _userCtrl,
                                                    enabled: !busy,
                                                    autofocus: true,
                                                    textInputAction:
                                                        TextInputAction.next,
                                                    style: BriskType.body(
                                                      color: colors.textPrimary,
                                                    ),
                                                    decoration: InputDecoration(
                                                      labelText:
                                                          s.usernameLabel,
                                                      hintText: _isRegister
                                                          ? 'e.g. alex'
                                                          : '@user:example.org',
                                                      prefixIcon: Icon(
                                                        LucideIcons.user,
                                                        size: 17,
                                                        color: colors.textMuted,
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
                                                    onSubmitted: _isRegister
                                                        ? null
                                                        : (_) => _submit(),
                                                    style: BriskType.body(
                                                      color: colors.textPrimary,
                                                    ),
                                                    decoration: InputDecoration(
                                                      labelText:
                                                          s.passwordLabel,
                                                      prefixIcon: Icon(
                                                        LucideIcons.lock,
                                                        size: 17,
                                                        color: colors.textMuted,
                                                      ),
                                                      suffixIcon: IconButton(
                                                        icon: Icon(
                                                          _obscure
                                                              ? LucideIcons.eye
                                                              : LucideIcons
                                                                  .eyeOff,
                                                          size: 17,
                                                          color:
                                                              colors.textMuted,
                                                        ),
                                                        onPressed: () =>
                                                            setState(
                                                          () => _obscure =
                                                              !_obscure,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                  AnimatedSwitcher(
                                                    duration: animDuration,
                                                    switchInCurve:
                                                        Curves.easeOutCubic,
                                                    switchOutCurve:
                                                        Curves.easeInCubic,
                                                    transitionBuilder:
                                                        (child, anim) =>
                                                            FadeTransition(
                                                      opacity: anim,
                                                      child: SizeTransition(
                                                        sizeFactor: anim,
                                                        alignment:
                                                            Alignment.topCenter,
                                                        child: child,
                                                      ),
                                                    ),
                                                    child: _isRegister
                                                        ? Column(
                                                            key: const ValueKey(
                                                              'register-extra-fields',
                                                            ),
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              const SizedBox(
                                                                height: 12,
                                                              ),
                                                              TextField(
                                                                controller:
                                                                    _confirmPassCtrl,
                                                                enabled: !busy,
                                                                obscureText:
                                                                    _obscure,
                                                                textInputAction:
                                                                    TextInputAction
                                                                        .next,
                                                                style: BriskType
                                                                    .body(
                                                                  color: colors
                                                                      .textPrimary,
                                                                ),
                                                                decoration:
                                                                    InputDecoration(
                                                                  labelText: s
                                                                      .confirmPasswordLabel,
                                                                  prefixIcon:
                                                                      Icon(
                                                                    LucideIcons
                                                                        .lockKeyhole,
                                                                    size: 17,
                                                                    color: colors
                                                                        .textMuted,
                                                                  ),
                                                                ),
                                                              ),
                                                              const SizedBox(
                                                                height: 12,
                                                              ),
                                                              TextField(
                                                                controller:
                                                                    _tokenCtrl,
                                                                enabled: !busy,
                                                                onSubmitted:
                                                                    (_) =>
                                                                        _submit(),
                                                                style: BriskType
                                                                    .body(
                                                                  color: colors
                                                                      .textPrimary,
                                                                ),
                                                                decoration:
                                                                    InputDecoration(
                                                                  labelText: s
                                                                      .registrationTokenLabel,
                                                                  prefixIcon:
                                                                      Icon(
                                                                    LucideIcons
                                                                        .keyRound,
                                                                    size: 17,
                                                                    color: colors
                                                                        .textMuted,
                                                                  ),
                                                                ),
                                                              ),
                                                            ],
                                                          )
                                                        : const SizedBox.shrink(
                                                            key: ValueKey(
                                                              'signin-no-extra',
                                                            ),
                                                          ),
                                                  ),
                                                  AnimatedSize(
                                                    duration: animDuration,
                                                    curve: Curves.easeOutCubic,
                                                    child: shownError == null
                                                        ? const SizedBox
                                                            .shrink()
                                                        : Padding(
                                                            padding:
                                                                const EdgeInsets
                                                                    .only(
                                                              top: 12,
                                                            ),
                                                            child: Container(
                                                              padding:
                                                                  const EdgeInsets
                                                                      .symmetric(
                                                                horizontal: 12,
                                                                vertical: 10,
                                                              ),
                                                              decoration:
                                                                  BoxDecoration(
                                                                color: colors
                                                                    .statusDangerSubtle,
                                                                borderRadius:
                                                                    BriskRadius
                                                                        .md,
                                                                border: Border
                                                                    .all(
                                                                  color: colors
                                                                      .statusDangerBorder,
                                                                ),
                                                              ),
                                                              child: Row(
                                                                crossAxisAlignment:
                                                                    CrossAxisAlignment
                                                                        .start,
                                                                children: [
                                                                  Padding(
                                                                    padding:
                                                                        const EdgeInsets
                                                                            .only(
                                                                      top: 2,
                                                                    ),
                                                                    child: Icon(
                                                                      LucideIcons
                                                                          .circleAlert,
                                                                      size: 15,
                                                                      color: colors
                                                                          .statusDangerText,
                                                                    ),
                                                                  ),
                                                                  const SizedBox(
                                                                    width: 8,
                                                                  ),
                                                                  Expanded(
                                                                    child: Text(
                                                                      shownError,
                                                                      style: BriskType
                                                                          .caption(
                                                                        isPersian:
                                                                            s.isRtl,
                                                                        color: colors
                                                                            .statusDangerText,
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
                                                    onPressed:
                                                        busy ? null : _submit,
                                                    style:
                                                        FilledButton.styleFrom(
                                                      backgroundColor:
                                                          colors.brandPrimary,
                                                      foregroundColor:
                                                          colors.brandOnPrimary,
                                                      disabledBackgroundColor:
                                                          colors.brandPrimary
                                                              .withValues(
                                                        alpha: 0.45,
                                                      ),
                                                      minimumSize:
                                                          const Size.fromHeight(
                                                        44,
                                                      ),
                                                      elevation: 0,
                                                      shape:
                                                          RoundedRectangleBorder(
                                                        borderRadius:
                                                            BriskRadius.md,
                                                      ),
                                                    ),
                                                    child: busy
                                                        ? Row(
                                                            mainAxisAlignment:
                                                                MainAxisAlignment
                                                                    .center,
                                                            children: [
                                                              SizedBox(
                                                                width: 16,
                                                                height: 16,
                                                                child:
                                                                    CircularProgressIndicator(
                                                                  strokeWidth:
                                                                      2,
                                                                  color: colors
                                                                      .brandOnPrimary,
                                                                ),
                                                              ),
                                                              const SizedBox(
                                                                width: 10,
                                                              ),
                                                              Text(
                                                                _isRegister
                                                                    ? s.creatingAccount
                                                                    : s.signingIn,
                                                                style: BriskType
                                                                    .labelStrong(
                                                                  isPersian:
                                                                      s.isRtl,
                                                                  color: colors
                                                                      .brandOnPrimary,
                                                                ),
                                                              ),
                                                            ],
                                                          )
                                                        : Text(
                                                            _isRegister
                                                                ? s.createAccount
                                                                : s.signIn,
                                                            style: BriskType
                                                                .labelStrong(
                                                              isPersian:
                                                                  s.isRtl,
                                                              color: colors
                                                                  .brandOnPrimary,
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
    required this.showControls,
  });

  final AppController controller;
  final bool isDark;
  final bool compact;
  final bool showControls;

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;
    final colors = context.briskColors;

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
                style: BriskType.displayTitle(
                  isPersian: s.isRtl,
                  color: colors.textPrimary,
                ),
              ),
              Text(
                s.tagline,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BriskType.caption(
                  isPersian: s.isRtl,
                  color: colors.textSecondary,
                ),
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
    required this.isPersian,
    required this.duration,
    required this.onChanged,
  });

  final String signInLabel;
  final String createAccountLabel;
  final bool isRegister;
  final bool enabled;
  final bool isPersian;
  final Duration duration;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;

    return Container(
      height: 40,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.surface2,
        borderRadius: BriskRadius.md,
        border: Border.all(color: colors.borderSubtle),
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
                  color: colors.surface1,
                  borderRadius: BriskRadius.sm,
                  border: Border.all(color: colors.borderStrong),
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
                  isPersian: isPersian,
                  activeColor: colors.textPrimary,
                  inactiveColor: colors.textSecondary,
                  onTap: enabled ? () => onChanged(false) : null,
                ),
              ),
              Expanded(
                child: _SegmentLabel(
                  label: createAccountLabel,
                  active: isRegister,
                  isPersian: isPersian,
                  activeColor: colors.textPrimary,
                  inactiveColor: colors.textSecondary,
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
    required this.isPersian,
    required this.activeColor,
    required this.inactiveColor,
    required this.onTap,
  });

  final String label;
  final bool active;
  final bool isPersian;
  final Color activeColor;
  final Color inactiveColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: BriskType.labelStrong(
            isPersian: isPersian,
            color: active ? activeColor : inactiveColor,
            weight: active ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

/// Official Brisk emblem wrapper. Preserves original logo colors and shape.
class BriskLogoMark extends StatelessWidget {
  const BriskLogoMark({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final asset = isDark
        ? 'assets/icons/brisk_midnight.png'
        : 'assets/icons/brisk_daylight.png';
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

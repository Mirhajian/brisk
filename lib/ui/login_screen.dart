import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show TargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/server_url_utils.dart';
import '../state/app_controller.dart';
import 'design/design_system.dart';
import 'onboarding_flow.dart';
import 'widgets/motion.dart';

/// Login, Account Creation, and dedicated Add Account screen (`DESIGN.md` Phase 2C).
///
/// Rules enforced here:
/// - Onboarding is NEVER shown once any account exists or when adding an account.
/// - Dedicated Add Account screen shows ONE prominent `"Back to <current account>"`
///   button at the top and NEVER renders `"Overview"`.
/// - Bare server domains (e.g. `matrix.example.org`) get `https://` automatically.
/// - Honest "Forgot password?" helper explains homeserver-managed recovery.
/// - Zero blur/glow, macOS traffic-light safe area, full EN/FA RTL & reduce-motion.
class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.controller,
    this.initialShowOnboarding,
  });

  final AppController controller;

  /// Explicitly control whether the multi-stage onboarding guide is shown
  /// first on a clean install (ignored if any account already exists).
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

  bool get _hasAnyAccount =>
      widget.controller.isAddingAccount ||
      widget.controller.accounts.isNotEmpty ||
      widget.controller.session != null;

  bool get _isAddAccountMode =>
      widget.controller.isAddingAccount && widget.controller.session != null;

  bool _isMacOS(BuildContext context) =>
      Theme.of(context).platform == TargetPlatform.macOS ||
      (!kIsWeb && Platform.isMacOS);

  String _initialHomeserverText() {
    if (_isAddAccountMode) {
      final activeUrl = widget.controller.session?.homeserverUrl ?? '';
      final host = ServerUrlUtils.displayHost(activeUrl);
      if (host.isNotEmpty) return host;
    }
    return widget.controller.defaultHomeserverUrl;
  }

  String _currentAccountLabel() {
    final displayName = widget.controller.myProfile?.displayName?.trim();
    if (displayName != null && displayName.isNotEmpty) {
      return displayName;
    }
    return widget.controller.session?.userId ?? '';
  }

  @override
  void initState() {
    super.initState();
    _serverCtrl = TextEditingController(text: _initialHomeserverText());
    _resolveInitialOnboarding();
  }

  void _resolveInitialOnboarding() {
    // Hard invariant: NEVER show onboarding once any account exists or while
    // adding another account, regardless of SharedPreferences or explicit flags.
    if (_hasAnyAccount) {
      _showOnboarding = false;
      _prefsResolved = true;
      return;
    }

    final explicit = widget.initialShowOnboarding;
    if (explicit != null) {
      _showOnboarding = explicit;
      _prefsResolved = true;
      return;
    }

    if (_isFlutterTest) {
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
      _showOnboarding = !_hasAnyAccount && !seen;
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
    if (_hasAnyAccount) return;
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

  void _showForgotPasswordDialog(BuildContext context) {
    final s = widget.controller.strings;
    final colors = context.briskColors;
    showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: s.direction,
        child: AlertDialog(
          backgroundColor: colors.elevated,
          title: Text(
            s.isRtl ? 'بازیابی رمز عبور' : 'Resetting your password',
            style: BriskType.pageTitle(
              isPersian: s.isRtl,
              color: colors.textPrimary,
            ),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Text(
              s.isRtl
                  ? 'رمز عبور شما توسط مدیر سرور ماتریکس (یا پنل حساب ارائه‌دهنده شما) مدیریت می‌شود. بی\u200cریسک رمز عبور را ذخیره نمی‌کند و امکان ارسال ایمیل بازیابی مستقیم ندارد.\n\nبرای بازیابی دسترسی با مدیر سرور خود تماس بگیرید. پس از تغییر رمز، برای خواندن پیام‌های رمزگذاری‌شده قبلی به کلید بازیابی خود نیاز خواهید داشت.'
                  : 'Password recovery is managed by your Matrix homeserver administrator or your provider’s account portal. Brisk does not store your password and cannot email a reset link directly.\n\nContact your homeserver administrator to reset your password. Keep your recovery key safe so you can restore encrypted message history afterward.',
              style: BriskType.bodyCompact(
                isPersian: s.isRtl,
                color: colors.textSecondary,
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              style: FilledButton.styleFrom(
                backgroundColor: colors.brandPrimary,
                foregroundColor: colors.brandOnPrimary,
                elevation: 0,
                shape: const RoundedRectangleBorder(
                  borderRadius: BriskRadius.md,
                ),
              ),
              child: Text(
                s.isRtl ? 'متوجه شدم' : 'Got it',
                style: BriskType.labelStrong(
                  isPersian: s.isRtl,
                  color: colors.brandOnPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _submit() {
    final server = _serverCtrl.text.trim();
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    if (server.isEmpty) {
      setState(
        () => _localError = widget.controller.strings.isRtl
            ? 'نشانی سرور را وارد کنید'
            : 'Enter a homeserver address',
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
    final motionEnabled = BriskMotion.isEnabled(
      context,
      settingEnabled: c.animationsEnabled,
    );

    if (c.authPhase != AuthPhase.checking && !_prefsResolved && !_hasAnyAccount) {
      return Scaffold(backgroundColor: colors.canvas);
    }

    final shouldShowGuide =
        c.authPhase != AuthPhase.checking && !_hasAnyAccount && _showOnboarding;
    final switchDuration =
        motionEnabled ? const Duration(milliseconds: 220) : Duration.zero;

    return AnimatedSwitcher(
      duration: switchDuration,
      switchInCurve: BriskCurves.emphasized,
      switchOutCurve: Curves.easeInCubic,
      child: shouldShowGuide
          ? OnboardingFlow(
              key: const ValueKey('onboarding-flow'),
              controller: c,
              onComplete: _completeOnboarding,
            )
          : _buildAuthForm(context, motionEnabled: motionEnabled),
    );
  }

  Widget _buildAuthForm(BuildContext context, {required bool motionEnabled}) {
    final ctrl = widget.controller;
    final s = ctrl.strings;
    final colors = context.briskColors;
    final isDark = colors.isDark;
    final isMacOS = _isMacOS(context);
    final isAddAccount = _isAddAccountMode;
    final hasAnyAccount = _hasAnyAccount;
    final busy = ctrl.authPhase == AuthPhase.loggingIn ||
        ctrl.authPhase == AuthPhase.checking;
    final shownError = _localError ?? ctrl.authError;
    final animDuration =
        motionEnabled ? const Duration(milliseconds: 180) : Duration.zero;
    final currentAccountLabel = _currentAccountLabel();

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
      helperStyle: BriskType.micro(
        isPersian: s.isRtl,
        color: colors.textMuted,
        tabular: false,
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
      key: ValueKey(isAddAccount ? 'add-account-form' : 'auth-form'),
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
                          constraints: const BoxConstraints(maxWidth: 436),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (ctrl.authPhase != AuthPhase.checking)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: Row(
                                    children: [
                                      if (isAddAccount)
                                        Flexible(
                                          child: BriskButton(
                                            key: const ValueKey(
                                              'add-account-back-btn',
                                            ),
                                            label: s.isRtl
                                                ? 'بازگشت به $currentAccountLabel'
                                                : 'Back to $currentAccountLabel',
                                            leadingIcon: s.isRtl
                                                ? LucideIcons.arrowRight
                                                : LucideIcons.arrowLeft,
                                            variant: BriskButtonVariant.secondary,
                                            compact: true,
                                            isPersian: s.isRtl,
                                            onPressed: busy
                                                ? null
                                                : ctrl.cancelAddAccount,
                                          ),
                                        )
                                      else if (!hasAnyAccount)
                                        BriskButton(
                                          key: const ValueKey(
                                            'login-overview-btn',
                                          ),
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
                                        isAddAccount: isAddAccount,
                                        showControls:
                                            ctrl.authPhase == AuthPhase.checking,
                                      ),
                                      SizedBox(height: narrow ? 20 : 24),
                                      AnimatedSize(
                                        duration: animDuration,
                                        curve: BriskCurves.emphasized,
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
                                                    key: const ValueKey(
                                                      'login-server-field',
                                                    ),
                                                    controller: _serverCtrl,
                                                    enabled: !busy,
                                                    textInputAction:
                                                        TextInputAction.next,
                                                    style: BriskType.body(
                                                      color: colors.textPrimary,
                                                    ),
                                                    decoration: InputDecoration(
                                                      labelText:
                                                          s.homeserverLabel,
                                                      hintText:
                                                          'https://matrix.example.org',
                                                      helperText: s.isRtl
                                                          ? 'پیشوند https:// به صورت خودکار اضافه می‌شود'
                                                          : 'https:// is added automatically',
                                                      prefixIcon: Icon(
                                                        LucideIcons.server,
                                                        size: 17,
                                                        color: colors.textMuted,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(height: 12),
                                                  TextField(
                                                    key: const ValueKey(
                                                      'login-username-field',
                                                    ),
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
                                                    key: const ValueKey(
                                                      'login-password-field',
                                                    ),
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
                                                  if (!_isRegister)
                                                    Align(
                                                      alignment:
                                                          AlignmentDirectional
                                                              .centerEnd,
                                                      child: TextButton(
                                                        key: const ValueKey(
                                                          'login-forgot-password-btn',
                                                        ),
                                                        onPressed: busy
                                                            ? null
                                                            : () =>
                                                                _showForgotPasswordDialog(
                                                                  context,
                                                                ),
                                                        style: TextButton
                                                            .styleFrom(
                                                          foregroundColor:
                                                              colors.brandText,
                                                          minimumSize:
                                                              const Size(0, 32),
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                            horizontal: 6,
                                                            vertical: 4,
                                                          ),
                                                          tapTargetSize:
                                                              MaterialTapTargetSize
                                                                  .shrinkWrap,
                                                        ),
                                                        child: Text(
                                                          s.isRtl
                                                              ? 'رمز عبور را فراموش کردید؟'
                                                              : 'Forgot password?',
                                                          style:
                                                              BriskType.caption(
                                                            isPersian: s.isRtl,
                                                            color:
                                                                colors.brandText,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  AnimatedSwitcher(
                                                    duration: animDuration,
                                                    switchInCurve:
                                                        BriskCurves.emphasized,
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
                                                    curve:
                                                        BriskCurves.emphasized,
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
                                                  const SizedBox(height: 16),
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
                                                          const RoundedRectangleBorder(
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
    required this.isAddAccount,
    required this.showControls,
  });

  final AppController controller;
  final bool isDark;
  final bool compact;
  final bool isAddAccount;
  final bool showControls;

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;
    final colors = context.briskColors;
    final title = isAddAccount
        ? (s.isRtl ? 'افزودن حساب دیگر' : 'Add another account')
        : s.appName;
    final subtitle = isAddAccount
        ? (s.isRtl
            ? 'حساب فعلی شما فعال باقی می‌ماند'
            : 'Your current account stays signed in')
        : s.tagline;

    return Row(
      children: [
        BriskLogoMark(size: compact ? 36 : 42),
        SizedBox(width: compact ? 10 : 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: (isAddAccount
                    ? BriskType.pageTitle(
                        isPersian: s.isRtl,
                        color: colors.textPrimary,
                        weight: FontWeight.w700,
                      )
                    : BriskType.displayTitle(
                        isPersian: s.isRtl,
                        color: colors.textPrimary,
                      )),
              ),
              Text(
                subtitle,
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
            curve: BriskCurves.emphasized,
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

/// Official Brisk emblem wrapper using daylight (white) in light mode and
/// improved high-contrast midnight (dark blue) in dark mode.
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

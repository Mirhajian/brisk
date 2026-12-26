import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/localization.dart';
import '../core/theme.dart';
import '../services/app_lock_service.dart';

/// Minimal full-window passcode & Touch ID lock screen for Brisk.
class BriskLockScreen extends StatefulWidget {
  const BriskLockScreen({
    super.key,
    required this.service,
    required this.onLogout,
    this.language = AppLanguage.en,
    this.autoPromptTouchId = true,
    this.onUnlocked,
    this.animationsEnabled = true,
  });

  final AppLockService service;
  final VoidCallback onLogout;
  final AppLanguage language;
  final bool autoPromptTouchId;
  final VoidCallback? onUnlocked;
  final bool animationsEnabled;

  @override
  State<BriskLockScreen> createState() => _BriskLockScreenState();
}

class _BriskLockScreenState extends State<BriskLockScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _passcodeCtrl = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  late final AnimationController _shakeCtrl;

  bool _submitting = false;
  bool _promptingTouchId = false;
  bool _hasError = false;

  bool get _isRtl => widget.language == AppLanguage.fa;
  TextDirection get _direction => _isRtl ? TextDirection.rtl : TextDirection.ltr;

  bool get _canUseTouchId =>
      widget.service.useTouchId && widget.service.biometricsAvailable;

  String get _enterPasscodeHint =>
      _isRtl ? 'رمز عبور را وارد کنید' : 'Enter your passcode';
  String get _wrongPasscodeLabel =>
      _isRtl ? 'رمز عبور اشتباه است' : 'Wrong passcode';
  String get _touchIdLabel => _isRtl ? 'تاچ‌آی‌دی' : 'Touch ID';
  String get _forgotPasscodeText => _isRtl
      ? 'اگر رمز عبور را به خاطر ندارید، می‌توانید خارج شوید'
      : "If you don't remember your passcode, you can log out";
  String get _logoutDialogTitle => _isRtl ? 'خروج از حساب؟' : 'Log out?';
  String get _logoutDialogBody => _isRtl
      ? 'با خروج از حساب، نشست فعلی پاک شده و قفل رمز عبور برداشته می‌شود.'
      : 'Logging out will clear your local session and remove the passcode lock.';
  String get _cancelLabel => _isRtl ? 'انصراف' : 'Cancel';
  String get _logoutLabel => _isRtl ? 'خروج' : 'Log out';
  String get _submitTooltip => _isRtl ? 'باز کردن قفل' : 'Unlock';
  String get _biometricReason =>
      _isRtl ? 'برای باز کردن قفل Brisk احراز هویت کنید' : 'Unlock Brisk';

  @override
  void initState() {
    super.initState();
    _shakeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.autoPromptTouchId &&
          _canUseTouchId &&
          widget.service.isLocked) {
        _triggerTouchId();
      }
    });
  }

  @override
  void dispose() {
    _shakeCtrl.dispose();
    _passcodeCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  bool get _shouldAnimate {
    if (!widget.animationsEnabled) return false;
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return !disableAnimations;
  }

  Future<void> _submitPasscode() async {
    if (_submitting) return;
    final attempt = _passcodeCtrl.text;
    if (attempt.isEmpty) {
      _showWrongPasscode();
      return;
    }

    setState(() {
      _submitting = true;
      _hasError = false;
    });

    final ok = await widget.service.unlockWithPasscode(attempt);
    if (!mounted) return;

    if (ok) {
      _passcodeCtrl.clear();
      setState(() => _submitting = false);
      widget.onUnlocked?.call();
      return;
    }

    setState(() => _submitting = false);
    _passcodeCtrl.clear();
    _showWrongPasscode();
    _focusNode.requestFocus();
  }

  void _showWrongPasscode() {
    setState(() => _hasError = true);
    if (_shouldAnimate) {
      _shakeCtrl.forward(from: 0);
    }
  }

  Future<void> _triggerTouchId() async {
    if (_promptingTouchId || !_canUseTouchId) return;
    setState(() {
      _promptingTouchId = true;
      _hasError = false;
    });

    final ok = await widget.service.unlockWithTouchId(reason: _biometricReason);
    if (!mounted) return;

    setState(() => _promptingTouchId = false);
    if (ok) {
      _passcodeCtrl.clear();
      widget.onUnlocked?.call();
    } else {
      _focusNode.requestFocus();
    }
  }

  Future<void> _confirmLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final isDark = Theme.of(dialogContext).brightness == Brightness.dark;
        final bg = isDark ? const Color(0xFF1C2128) : Colors.white;
        final border =
            isDark ? const Color(0x1FFFFFFF) : const Color(0x140F172A);
        final primaryText =
            isDark ? const Color(0xFFF0F3F6) : const Color(0xFF11181C);
        final mutedText =
            isDark ? const Color(0xFF8B949E) : const Color(0xFF64707D);
        return Directionality(
          textDirection: _direction,
          child: AlertDialog(
            backgroundColor: bg,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: border),
            ),
            title: Text(
              _logoutDialogTitle,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: primaryText,
              ),
            ),
            content: Text(
              _logoutDialogBody,
              style: TextStyle(fontSize: 13.5, color: mutedText, height: 1.45),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(_cancelLabel),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFE0626E),
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(_logoutLabel),
              ),
            ],
          ),
        );
      },
    );
    if (confirmed == true && mounted) {
      widget.onLogout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = Theme.of(context).extension<BriskPalette>();
    final accent = palette?.accent ?? BriskAccent.azure.color;
    const errorColor = Color(0xFFE0626E);

    final bgColor = isDark ? const Color(0xFF121519) : const Color(0xFFF3F5F7);
    final fieldFill = isDark ? const Color(0xFF1C2128) : Colors.white;
    final normalBorder =
        isDark ? const Color(0x1EFFFFFF) : const Color(0x1A0F172A);
    final primaryText =
        isDark ? const Color(0xFFF0F3F6) : const Color(0xFF11181C);
    final hintColor =
        isDark ? const Color(0xFF7D8590) : const Color(0xFF83909D);
    final subtleText =
        isDark ? const Color(0xFF7D8590) : const Color(0xFF6B7785);

    return Directionality(
      textDirection: _direction,
      child: Scaffold(
        backgroundColor: bgColor,
        body: SafeArea(
          child: ListenableBuilder(
            listenable: widget.service,
            builder: (context, _) {
              final showTouchId = _canUseTouchId;
              final animDuration = _shouldAnimate
                  ? const Duration(milliseconds: 180)
                  : Duration.zero;

              return Stack(
                children: [
                  Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 48,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 340),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedBuilder(
                              animation: _shakeCtrl,
                              builder: (context, child) {
                                final t = _shakeCtrl.value;
                                final dx = t == 0.0
                                    ? 0.0
                                    : math.sin(t * math.pi * 6) *
                                        (1.0 - t) *
                                        10.0;
                                return Transform.translate(
                                  offset: Offset(dx, 0),
                                  child: child,
                                );
                              },
                              child: AnimatedContainer(
                                duration: animDuration,
                                height: 48,
                                padding: const EdgeInsetsDirectional.only(
                                  start: 20,
                                  end: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: _hasError
                                      ? Color.alphaBlend(
                                          errorColor.withValues(
                                            alpha: isDark ? 0.12 : 0.07,
                                          ),
                                          fieldFill,
                                        )
                                      : fieldFill,
                                  borderRadius: BorderRadius.circular(24),
                                  border: Border.all(
                                    color: _hasError
                                        ? errorColor.withValues(alpha: 0.72)
                                        : normalBorder,
                                    width: _hasError ? 1.2 : 1.0,
                                  ),
                                  boxShadow: isDark
                                      ? null
                                      : const [
                                          BoxShadow(
                                            color: Color(0x0A0F172A),
                                            blurRadius: 12,
                                            offset: Offset(0, 3),
                                          ),
                                        ],
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        controller: _passcodeCtrl,
                                        focusNode: _focusNode,
                                        autofocus: true,
                                        obscureText: true,
                                        enableSuggestions: false,
                                        autocorrect: false,
                                        textInputAction: TextInputAction.done,
                                        style: TextStyle(
                                          fontSize: 15,
                                          color: primaryText,
                                          letterSpacing: 1.2,
                                        ),
                                        cursorColor: accent,
                                        decoration: InputDecoration(
                                          isCollapsed: true,
                                          filled: false,
                                          hintText: _enterPasscodeHint,
                                          hintStyle: TextStyle(
                                            fontSize: 14,
                                            color: hintColor,
                                            letterSpacing: 0,
                                          ),
                                          border: InputBorder.none,
                                          enabledBorder: InputBorder.none,
                                          focusedBorder: InputBorder.none,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                            vertical: 12,
                                          ),
                                        ),
                                        onChanged: (_) {
                                          if (_hasError) {
                                            setState(() => _hasError = false);
                                          }
                                        },
                                        onSubmitted: (_) => _submitPasscode(),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Tooltip(
                                      message: _submitTooltip,
                                      child: Material(
                                        color: _hasError ? errorColor : accent,
                                        shape: const CircleBorder(),
                                        child: InkWell(
                                          customBorder: const CircleBorder(),
                                          onTap: _submitting
                                              ? null
                                              : _submitPasscode,
                                          child: SizedBox(
                                            width: 36,
                                            height: 36,
                                            child: Center(
                                              child: _submitting
                                                  ? const SizedBox(
                                                      width: 16,
                                                      height: 16,
                                                      child:
                                                          CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                        valueColor:
                                                            AlwaysStoppedAnimation<
                                                                    Color>(
                                                                Colors.white),
                                                      ),
                                                    )
                                                  : const Icon(
                                                      Icons
                                                          .arrow_forward_rounded,
                                                      size: 19,
                                                      color: Colors.white,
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
                            SizedBox(
                              height: 28,
                              child: Center(
                                child: AnimatedOpacity(
                                  opacity: _hasError ? 1.0 : 0.0,
                                  duration: animDuration,
                                  curve: Curves.easeOutCubic,
                                  child: IgnorePointer(
                                    ignoring: !_hasError,
                                    child: ExcludeSemantics(
                                      excluding: !_hasError,
                                      child: Text(
                                        _wrongPasscodeLabel,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          color: errorColor,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (showTouchId) ...[
                              const SizedBox(height: 8),
                              Tooltip(
                                message: _touchIdLabel,
                                child: Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(24),
                                    onTap: _promptingTouchId
                                        ? null
                                        : _triggerTouchId,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 8,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.fingerprint_rounded,
                                            size: 24,
                                            color: _promptingTouchId
                                                ? accent
                                                : subtleText,
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            _touchIdLabel,
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w500,
                                              color: _promptingTouchId
                                                  ? accent
                                                  : subtleText,
                                            ),
                                          ),
                                        ],
                                      ),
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
                  Positioned(
                    left: 24,
                    right: 24,
                    bottom: 24,
                    child: Center(
                      child: TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: subtleText,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          textStyle: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                        onPressed: _confirmLogout,
                        child: Text(
                          _forgotPasscodeText,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

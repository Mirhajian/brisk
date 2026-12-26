import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../core/localization.dart';
import '../core/theme.dart';
import '../services/app_lock_service.dart';

/// Full-window lock screen for Brisk.
///
/// Renders a tactile numeric PIN pad with animated dots on mobile (no system
/// keyboard) and a quiet, architectural frosted passcode screen with a live
/// clock on desktop.
class BriskLockScreen extends StatefulWidget {
  const BriskLockScreen({
    super.key,
    required this.service,
    required this.onLogout,
    this.language = AppLanguage.en,
    this.autoPromptTouchId = true,
    this.onUnlocked,
    this.animationsEnabled = true,
    this.forceMobilePinPad,
  });

  final AppLockService service;
  final VoidCallback onLogout;
  final AppLanguage language;
  final bool autoPromptTouchId;
  final VoidCallback? onUnlocked;
  final bool animationsEnabled;

  /// Optional override so widget tests can exercise the mobile PIN pad layout.
  final bool? forceMobilePinPad;

  @override
  State<BriskLockScreen> createState() => _BriskLockScreenState();
}

class _BriskLockScreenState extends State<BriskLockScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _passcodeCtrl = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  late final AnimationController _shakeCtrl;

  Timer? _clockAlignTimer;
  Timer? _clockPeriodicTimer;
  Timer? _pinClearTimer;
  DateTime _now = DateTime.now();

  String _pinDigits = '';
  bool _submitting = false;
  bool _promptingTouchId = false;
  bool _hasError = false;

  bool get _isRtl => widget.language == AppLanguage.fa;
  TextDirection get _direction => _isRtl ? TextDirection.rtl : TextDirection.ltr;

  bool get _isMobilePinPad =>
      widget.forceMobilePinPad ??
      (!kIsWeb && (Platform.isAndroid || Platform.isIOS));

  bool get _canUseTouchId =>
      widget.service.useTouchId && widget.service.biometricsAvailable;

  int get _pinTargetLength => widget.service.passcodeLength.clamp(4, 6);

  String get _desktopTitle => _isRtl ? 'بریسک قفل است' : 'Brisk is locked';
  String get _lockedBadgeLabel => _isRtl ? 'قفل شده' : 'Locked';
  String get _enterPasscodeHint =>
      _isRtl ? 'رمز عبور را وارد کنید' : 'Enter your passcode';
  String get _wrongPasscodeLabel =>
      _isRtl ? 'رمز عبور اشتباه است' : 'Wrong passcode';
  String get _touchIdLabel => _isRtl ? 'تاچ‌آی‌دی' : 'Touch ID';
  String get _forgotPasscodeText => _isRtl
      ? 'اگر رمز عبور را به خاطر ندارید، می‌توانید خارج شوید'
      : "If you don't remember your passcode, you can log out";

  String get _enterPinTitle => _isRtl ? 'پین را وارد کنید' : 'Enter PIN';
  String get _wrongPinLabel => _isRtl ? 'پین اشتباه است' : 'Wrong PIN';
  String get _forgotPinText =>
      _isRtl ? 'پین را فراموش کرده‌اید؟ خروج' : 'Forgot PIN? Log out';
  String get _biometricTooltip => _isRtl ? 'احراز هویت' : 'Biometrics';
  String get _deleteTooltip => _isRtl ? 'حذف' : 'Delete';

  String get _logoutDialogTitle => _isRtl ? 'خروج از حساب؟' : 'Log out?';
  String get _logoutDialogBody => _isMobilePinPad
      ? (_isRtl
          ? 'با خروج از حساب، نشست فعلی پاک شده و قفل پین برداشته می‌شود.'
          : 'Logging out will clear your local session and remove the PIN lock.')
      : (_isRtl
          ? 'با خروج از حساب، نشست فعلی پاک شده و قفل رمز عبور برداشته می‌شود.'
          : 'Logging out will clear your local session and remove the passcode lock.');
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
    if (!_isMobilePinPad) {
      _startClock();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.autoPromptTouchId &&
          _canUseTouchId &&
          widget.service.isLocked) {
        _triggerTouchId();
      }
    });
  }

  void _startClock() {
    _now = DateTime.now();
    final msUntilNextMinute =
        ((60 - _now.second) * 1000) - _now.millisecond + 50;
    _clockAlignTimer = Timer(
      Duration(milliseconds: msUntilNextMinute.clamp(100, 61000)),
      () {
        if (!mounted) return;
        setState(() => _now = DateTime.now());
        _clockPeriodicTimer = Timer.periodic(
          const Duration(minutes: 1),
          (_) {
            if (!mounted) return;
            setState(() => _now = DateTime.now());
          },
        );
      },
    );
  }

  @override
  void dispose() {
    _clockAlignTimer?.cancel();
    _clockPeriodicTimer?.cancel();
    _pinClearTimer?.cancel();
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

  void _onPinDigitTap(int digit) {
    if (_submitting) return;
    _pinClearTimer?.cancel();

    final targetLen = _pinTargetLength;
    if (_pinDigits.length >= targetLen) return;

    HapticFeedback.lightImpact();
    final next = '$_pinDigits$digit';
    setState(() {
      _pinDigits = next;
      _hasError = false;
    });

    if (next.length == targetLen) {
      unawaited(_submitPin(next));
    }
  }

  void _onPinBackspace() {
    if (_submitting || _pinDigits.isEmpty) return;
    _pinClearTimer?.cancel();
    HapticFeedback.selectionClick();
    setState(() {
      _pinDigits = _pinDigits.substring(0, _pinDigits.length - 1);
      _hasError = false;
    });
  }

  void _onPinClearAll() {
    if (_submitting || _pinDigits.isEmpty) return;
    _pinClearTimer?.cancel();
    HapticFeedback.mediumImpact();
    setState(() {
      _pinDigits = '';
      _hasError = false;
    });
  }

  Future<void> _submitPin(String attempt) async {
    if (_submitting) return;
    setState(() => _submitting = true);

    final ok = await widget.service.unlockWithPasscode(attempt);
    if (!mounted) return;

    if (ok) {
      HapticFeedback.mediumImpact();
      setState(() {
        _submitting = false;
        _pinDigits = '';
        _hasError = false;
      });
      widget.onUnlocked?.call();
      return;
    }

    HapticFeedback.heavyImpact();
    if (_shouldAnimate) {
      setState(() {
        _submitting = false;
        _hasError = true;
      });
      _shakeCtrl.forward(from: 0);
      _pinClearTimer = Timer(const Duration(milliseconds: 280), () {
        if (!mounted) return;
        setState(() => _pinDigits = '');
      });
    } else {
      setState(() {
        _submitting = false;
        _pinDigits = '';
        _hasError = true;
      });
    }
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
      _pinDigits = '';
      widget.onUnlocked?.call();
    } else if (!_isMobilePinPad) {
      _focusNode.requestFocus();
    }
  }

  Future<void> _confirmLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final isDark = Theme.of(dialogContext).brightness == Brightness.dark;
        final bg = isDark ? const Color(0xFF171C24) : Colors.white;
        final border =
            isDark ? const Color(0x1EFFFFFF) : const Color(0x140F172A);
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

  String _formatClockText(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final wd = weekdays[dt.weekday - 1];
    final mo = months[dt.month - 1];
    return '$hh:$mm · $wd, $mo ${dt.day}';
  }

  Widget _buildBriskEmblem({
    required double size,
    required double radius,
    required bool isDark,
    required Color accent,
  }) {
    final bg = isDark ? const Color(0xFF151B24) : Colors.white;
    final border = isDark ? const Color(0x1EFFFFFF) : const Color(0x140F172A);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: border),
        boxShadow: isDark
            ? const [
                BoxShadow(
                  color: Color(0x40000000),
                  blurRadius: 20,
                  offset: Offset(0, 8),
                ),
              ]
            : const [
                BoxShadow(
                  color: Color(0x120F172A),
                  blurRadius: 18,
                  offset: Offset(0, 6),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius - 1),
        child: Image.asset(
          'assets/logo/brisk_logo.png',
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => Center(
            child: Icon(
              Icons.lock_rounded,
              size: size * 0.44,
              color: isDark ? const Color(0xFFE6EDF3) : accent,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildShakeWrap({required Widget child}) {
    return AnimatedBuilder(
      animation: _shakeCtrl,
      builder: (context, inner) {
        final t = _shakeCtrl.value;
        final dx = t == 0.0 ? 0.0 : math.sin(t * math.pi * 6) * (1.0 - t) * 10.0;
        return Transform.translate(offset: Offset(dx, 0), child: inner);
      },
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = Theme.of(context).extension<BriskPalette>();
    final accent = palette?.accent ?? BriskAccent.azure.color;

    return Directionality(
      textDirection: _direction,
      child: ListenableBuilder(
        listenable: widget.service,
        builder: (context, _) {
          if (_isMobilePinPad) {
            return _buildMobilePinPad(isDark: isDark, accent: accent);
          }
          return _buildDesktopLockScreen(isDark: isDark, accent: accent);
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Mobile PIN Pad
  // ---------------------------------------------------------------------------
  Widget _buildMobilePinPad({required bool isDark, required Color accent}) {
    const errorColor = Color(0xFFE0626E);
    final bgTop = isDark ? const Color(0xFF11161E) : const Color(0xFFF7F8FA);
    final bgBottom = isDark ? const Color(0xFF0A0E14) : const Color(0xFFECEFF4);
    final primaryText =
        isDark ? const Color(0xFFF0F3F6) : const Color(0xFF121820);
    final subtleText =
        isDark ? const Color(0xFF8B949E) : const Color(0xFF64707D);
    final dotBorder = isDark ? const Color(0x47FFFFFF) : const Color(0x380F172A);
    final keyBg = isDark ? const Color(0x0DFFFFFF) : const Color(0xE6FFFFFF);
    final keyBorder = isDark ? const Color(0x18FFFFFF) : const Color(0x140F172A);
    final keySplash =
        isDark ? const Color(0x1FFFFFFF) : accent.withValues(alpha: 0.12);

    final pinLen = _pinTargetLength;
    final animDuration =
        _shouldAnimate ? const Duration(milliseconds: 160) : Duration.zero;
    final showBiometric = _canUseTouchId;

    return Scaffold(
      backgroundColor: bgBottom,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [bgTop, bgBottom],
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compactHeight = constraints.maxHeight < 680;
              final keySize =
                  (constraints.maxWidth * 0.195).clamp(62.0, compactHeight ? 68.0 : 74.0);
              final colGap = (constraints.maxWidth * 0.065).clamp(18.0, 28.0);
              final rowGap = compactHeight ? 12.0 : 16.0;

              Widget digitKey(int digit) {
                return Semantics(
                  button: true,
                  label: '$digit',
                  child: Material(
                    color: keyBg,
                    shape: CircleBorder(side: BorderSide(color: keyBorder)),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _submitting ? null : () => _onPinDigitTap(digit),
                      splashColor: keySplash,
                      highlightColor: keySplash.withValues(alpha: 0.6),
                      child: SizedBox(
                        width: keySize,
                        height: keySize,
                        child: Center(
                          child: Text(
                            '$digit',
                            style: TextStyle(
                              fontSize: 27,
                              fontWeight: FontWeight.w400,
                              color: primaryText,
                              height: 1.0,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }

              Widget actionKey({
                required Widget icon,
                required String tooltip,
                required VoidCallback? onTap,
                VoidCallback? onLongPress,
                Color? color,
              }) {
                return Tooltip(
                  message: tooltip,
                  child: Material(
                    color: Colors.transparent,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: onTap,
                      onLongPress: onLongPress,
                      splashColor: keySplash,
                      child: SizedBox(
                        width: keySize,
                        height: keySize,
                        child: Center(
                          child: IconTheme(
                            data: IconThemeData(
                              color: color ?? subtleText,
                              size: 25,
                            ),
                            child: icon,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }

              Widget keypadRow(List<Widget> children) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    children[0],
                    SizedBox(width: colGap),
                    children[1],
                    SizedBox(width: colGap),
                    children[2],
                  ],
                );
              }

              return Column(
                children: [
                  const Spacer(flex: 3),
                  _buildBriskEmblem(
                    size: compactHeight ? 46 : 52,
                    radius: compactHeight ? 13 : 15,
                    isDark: isDark,
                    accent: accent,
                  ),
                  SizedBox(height: compactHeight ? 16 : 20),
                  Text(
                    _enterPinTitle,
                    style: TextStyle(
                      fontSize: compactHeight ? 19 : 21,
                      fontWeight: FontWeight.w600,
                      color: primaryText,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 22,
                    child: Center(
                      child: _hasError
                          ? Text(
                              _wrongPinLabel,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: errorColor,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                  SizedBox(height: compactHeight ? 18 : 24),
                  _buildShakeWrap(
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: List.generate(pinLen, (index) {
                          final filled = index < _pinDigits.length;
                          final activeColor = _hasError ? errorColor : accent;
                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 9),
                            child: AnimatedScale(
                              scale: filled ? 1.12 : 1.0,
                              duration: animDuration,
                              curve: Curves.easeOutBack,
                              child: AnimatedContainer(
                                duration: animDuration,
                                curve: Curves.easeOutCubic,
                                width: 14,
                                height: 14,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: filled
                                      ? activeColor
                                      : (_hasError
                                          ? errorColor.withValues(alpha: 0.14)
                                          : Colors.transparent),
                                  border: Border.all(
                                    color: filled
                                        ? activeColor
                                        : (_hasError
                                            ? errorColor.withValues(alpha: 0.65)
                                            : dotBorder),
                                    width: 1.5,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                  ),
                  const Spacer(flex: 2),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        keypadRow([digitKey(1), digitKey(2), digitKey(3)]),
                        SizedBox(height: rowGap),
                        keypadRow([digitKey(4), digitKey(5), digitKey(6)]),
                        SizedBox(height: rowGap),
                        keypadRow([digitKey(7), digitKey(8), digitKey(9)]),
                        SizedBox(height: rowGap),
                        keypadRow([
                          if (showBiometric)
                            actionKey(
                              icon: const Icon(Icons.fingerprint_rounded),
                              tooltip: _biometricTooltip,
                              color: _promptingTouchId ? accent : subtleText,
                              onTap: _promptingTouchId ? null : _triggerTouchId,
                            )
                          else
                            SizedBox.square(dimension: keySize),
                          digitKey(0),
                          actionKey(
                            icon: const Icon(Icons.backspace_outlined),
                            tooltip: _deleteTooltip,
                            color: _pinDigits.isEmpty
                                ? subtleText.withValues(alpha: 0.35)
                                : primaryText.withValues(alpha: 0.85),
                            onTap: _pinDigits.isEmpty ? null : _onPinBackspace,
                            onLongPress:
                                _pinDigits.isEmpty ? null : _onPinClearAll,
                          ),
                        ]),
                      ],
                    ),
                  ),
                  const Spacer(flex: 2),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 18, top: 8),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: subtleText,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        textStyle: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      onPressed: _confirmLogout,
                      child: Text(_forgotPinText),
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

  // ---------------------------------------------------------------------------
  // Desktop Architectural Lock Screen
  // ---------------------------------------------------------------------------
  Widget _buildDesktopLockScreen({
    required bool isDark,
    required Color accent,
  }) {
    const errorColor = Color(0xFFE0626E);

    final bgColor = isDark ? const Color(0xFF0D1117) : const Color(0xFFF1F3F6);
    final spotlightColor =
        isDark ? const Color(0xFF19212C) : const Color(0xFFFFFFFF);
    final fieldFill = isDark ? const Color(0xFF151B24) : Colors.white;
    final normalBorder =
        isDark ? const Color(0x1EFFFFFF) : const Color(0x160F172A);
    final focusedBorder =
        isDark ? accent.withValues(alpha: 0.65) : accent.withValues(alpha: 0.58);
    final primaryText =
        isDark ? const Color(0xFFF0F3F6) : const Color(0xFF11181C);
    final hintColor =
        isDark ? const Color(0xFF7D8590) : const Color(0xFF6B7785);
    final subtleText =
        isDark ? const Color(0xFF7D8590) : const Color(0xFF64707D);
    final pillSurface =
        isDark ? const Color(0x10FFFFFF) : const Color(0xB8FFFFFF);

    final showTouchId = _canUseTouchId;
    final animDuration =
        _shouldAnimate ? const Duration(milliseconds: 180) : Duration.zero;

    return Scaffold(
      backgroundColor: bgColor,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -1.08),
            radius: 1.05,
            colors: [spotlightColor, bgColor],
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              // Subtle top utility bar with live time & date micro-label
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 20,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: Text(
                          _formatClockText(_now),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: subtleText,
                            letterSpacing: 0.15,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: subtleText.withValues(alpha: 0.55),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            _lockedBadgeLabel,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: subtleText,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              // Centered sculpted lock emblem + input
              Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 64,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildBriskEmblem(
                          size: 64,
                          radius: 18,
                          isDark: isDark,
                          accent: accent,
                        ),
                        const SizedBox(height: 20),
                        Text(
                          _desktopTitle,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            color: primaryText,
                            letterSpacing: -0.35,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _enterPasscodeHint,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: hintColor,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                        const SizedBox(height: 26),
                        _buildShakeWrap(
                          child: ListenableBuilder(
                            listenable: _focusNode,
                            builder: (context, _) {
                              final hasFocus = _focusNode.hasFocus;
                              return AnimatedContainer(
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
                                            alpha: isDark ? 0.12 : 0.06,
                                          ),
                                          fieldFill,
                                        )
                                      : fieldFill,
                                  borderRadius: BorderRadius.circular(24),
                                  border: Border.all(
                                    color: _hasError
                                        ? errorColor.withValues(alpha: 0.72)
                                        : (hasFocus
                                            ? focusedBorder
                                            : normalBorder),
                                    width: (_hasError || hasFocus) ? 1.2 : 1.0,
                                  ),
                                  boxShadow: isDark
                                      ? const [
                                          BoxShadow(
                                            color: Color(0x2E000000),
                                            blurRadius: 16,
                                            offset: Offset(0, 6),
                                          ),
                                        ]
                                      : const [
                                          BoxShadow(
                                            color: Color(0x0D0F172A),
                                            blurRadius: 14,
                                            offset: Offset(0, 4),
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
                                          letterSpacing: 1.6,
                                        ),
                                        cursorColor: accent,
                                        decoration: InputDecoration(
                                          isCollapsed: true,
                                          filled: false,
                                          hintText: '••••••••',
                                          hintStyle: TextStyle(
                                            fontSize: 13,
                                            color: hintColor.withValues(
                                              alpha: 0.45,
                                            ),
                                            letterSpacing: 2.0,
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
                                                          Colors.white,
                                                        ),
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
                              );
                            },
                          ),
                        ),
                        SizedBox(
                          height: 30,
                          child: Center(
                            child: _hasError
                                ? Text(
                                    _wrongPasscodeLabel,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: errorColor,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ),
                        if (showTouchId) ...[
                          const SizedBox(height: 6),
                          Tooltip(
                            message: _touchIdLabel,
                            child: Material(
                              color: pillSurface,
                              shape: StadiumBorder(
                                side: BorderSide(color: normalBorder),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap:
                                    _promptingTouchId ? null : _triggerTouchId,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 9,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.fingerprint_rounded,
                                        size: 20,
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
                                              : primaryText.withValues(
                                                  alpha: 0.85,
                                                ),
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

              // Subtle bottom logout link
              Positioned(
                left: 24,
                right: 24,
                bottom: 22,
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
          ),
        ),
      ),
    );
  }
}

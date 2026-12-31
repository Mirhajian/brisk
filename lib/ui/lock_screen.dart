import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show TargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback, MethodChannel;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/localization.dart';
import '../services/app_lock_service.dart';
import 'design/design_system.dart';

/// Full-window lock screen for Brisk (`DESIGN.md` Phase 2C).
///
/// Renders a tactile numeric PIN pad on mobile (no system keyboard) and a
/// quiet, solid-surface passcode card with a macOS-safe top utility bar on
/// desktop. Zero blur, zero glow, full EN/FA RTL with Persian digits.
class BriskLockScreen extends StatefulWidget {
  const BriskLockScreen({
    super.key,
    required this.service,
    required this.onLogout,
    this.language = AppLanguage.en,
    this.autoPromptTouchId = true,
    this.isAppActive = true,
    this.onUnlocked,
    this.animationsEnabled = true,
    this.forceMobilePinPad,
    this.pendingUnsentCount,
  });

  final AppLockService service;
  final VoidCallback onLogout;
  final AppLanguage language;
  final bool autoPromptTouchId;

  /// Whether the app window is currently active/focused and resumed.
  /// Automatic biometric prompts NEVER fire while `false` (preventing macOS
  /// Touch ID or Android BiometricPrompt from popping up over other apps).
  final bool isAppActive;
  final VoidCallback? onUnlocked;
  final bool animationsEnabled;
  final Future<int> Function()? pendingUnsentCount;

  /// Optional override so widget tests can exercise the mobile PIN pad layout.
  final bool? forceMobilePinPad;

  @override
  State<BriskLockScreen> createState() => _BriskLockScreenState();
}

class _BriskLockScreenState extends State<BriskLockScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const MethodChannel _windowChannel =
      MethodChannel('io.github.mirhajian.brisk/mini_panel');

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

  bool _isMacOS(BuildContext context) =>
      Theme.of(context).platform == TargetPlatform.macOS ||
      (!kIsWeb && Platform.isMacOS);

  bool get _canUseTouchId =>
      widget.service.useTouchId && widget.service.biometricsAvailable;

  int get _pinTargetLength => widget.service.passcodeLength.clamp(4, 6);

  String get _desktopTitle => _isRtl ? 'بی\u200cریسک قفل است' : 'Brisk is locked';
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
          ? 'با خروج از حساب، نشست فعلی پاک شده و قفل پین برداشته می‌شود. اگر پشتیبان کلیدهای رمزگذاری را ذخیره نکرده باشید، دسترسی به پیام‌های رمزگذاری‌شده قدیمی از دست می‌رود.'
          : 'Logging out will clear your local session and remove the PIN lock. If you have not saved your encryption key backup, older encrypted messages may become unreadable.')
      : (_isRtl
          ? 'با خروج از حساب، نشست فعلی پاک شده و قفل رمز عبور برداشته می‌شود. اگر پشتیبان کلیدهای رمزگذاری را ذخیره نکرده باشید، دسترسی به پیام‌های رمزگذاری‌شده قدیمی از دست می‌رود.'
          : 'Logging out will clear your local session and remove the passcode lock. If you have not saved your encryption key backup, older encrypted messages may become unreadable.');
  String get _cancelLabel => _isRtl ? 'انصراف' : 'Cancel';
  String get _logoutLabel => _isRtl ? 'خروج' : 'Log out';
  String get _submitTooltip => _isRtl ? 'باز کردن قفل' : 'Unlock';
  String get _biometricReason =>
      _isRtl ? 'برای باز کردن قفل بی\u200cریسک احراز هویت کنید' : 'Unlock Brisk';

  bool get _isLifecycleResumed {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  bool get _canAutoPromptNow =>
      widget.autoPromptTouchId &&
      widget.isAppActive &&
      _isLifecycleResumed &&
      _canUseTouchId &&
      widget.service.isLocked &&
      !_promptingTouchId &&
      !widget.service.isBiometricPromptInFlight &&
      !widget.service.hasAutoPromptedForCurrentLock;

  void _maybeAutoPromptTouchId() {
    if (!mounted || !_canAutoPromptNow) return;
    unawaited(_triggerTouchId(isAutoPrompt: true));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _shakeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    if (!_isMobilePinPad) {
      _startClock();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeAutoPromptTouchId();
    });
  }

  @override
  void didUpdateWidget(covariant BriskLockScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((!oldWidget.isAppActive && widget.isAppActive) ||
        (!oldWidget.autoPromptTouchId && widget.autoPromptTouchId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _maybeAutoPromptTouchId();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _maybeAutoPromptTouchId();
      });
    }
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
    WidgetsBinding.instance.removeObserver(this);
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

  Future<void> _triggerTouchId({bool isAutoPrompt = false}) async {
    if (_promptingTouchId || !_canUseTouchId) return;
    if (isAutoPrompt && !_canAutoPromptNow) return;
    setState(() {
      _promptingTouchId = true;
      _hasError = false;
    });

    final ok = await widget.service.unlockWithTouchId(
      reason: _biometricReason,
      isAutoPrompt: isAutoPrompt,
    );
    if (!mounted) return;

    setState(() => _promptingTouchId = false);
    if (ok) {
      _passcodeCtrl.clear();
      _pinDigits = '';
      widget.onUnlocked?.call();
    } else if (!_isMobilePinPad && widget.isAppActive && _isLifecycleResumed) {
      _focusNode.requestFocus();
    }
  }

  Future<void> _confirmLogout() async {
    int unsentCount = 0;
    try {
      unsentCount =
          await (widget.pendingUnsentCount?.call() ?? Future.value(0));
    } catch (_) {}
    if (!mounted) return;
    final localizedCount =
        BriskDigits.localize('$unsentCount', isPersian: _isRtl);
    final unsentWarning = unsentCount > 0
        ? (_isRtl
            ? 'شما $localizedCount پیام ارسال‌نشده در صف دارید. با خروج از حساب، این پیام‌ها حذف می‌شوند و قابل بازیابی نیستند.'
            : 'You have $unsentCount unsent message${unsentCount == 1 ? '' : 's'} queued. Signing out will permanently discard ${unsentCount == 1 ? 'it' : 'them'}.')
        : '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final c = dialogContext.briskColors;
        return Directionality(
          textDirection: _direction,
          child: AlertDialog(
            backgroundColor: c.elevated,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BriskRadius.lg,
              side: BorderSide(color: c.borderSubtle),
            ),
            title: Row(
              children: [
                Icon(
                  LucideIcons.triangleAlert,
                  size: 19,
                  color: c.statusDanger,
                ),
                const SizedBox(width: BriskSpacing.sp8),
                Expanded(
                  child: Text(
                    _logoutDialogTitle,
                    style: BriskType.sectionTitle(
                      isPersian: _isRtl,
                      color: c.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _logoutDialogBody,
                    style: BriskType.bodyCompact(
                      isPersian: _isRtl,
                      color: c.textSecondary,
                    ),
                  ),
                  if (unsentWarning.isNotEmpty) ...[
                    const SizedBox(height: BriskSpacing.sp12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(BriskSpacing.sp12),
                      decoration: BoxDecoration(
                        color: c.statusDangerSubtle,
                        borderRadius: BriskRadius.sm,
                        border: Border.all(color: c.statusDangerBorder),
                      ),
                      child: Text(
                        unsentWarning,
                        style: BriskType.caption(
                          isPersian: _isRtl,
                          color: c.statusDangerText,
                          weight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actionsPadding: const EdgeInsets.fromLTRB(
              BriskSpacing.sp16,
              0,
              BriskSpacing.sp16,
              BriskSpacing.sp16,
            ),
            actions: [
              BriskButton(
                label: _cancelLabel,
                variant: BriskButtonVariant.secondary,
                compact: true,
                isPersian: _isRtl,
                onPressed: () => Navigator.of(dialogContext).pop(false),
              ),
              BriskButton(
                label: _logoutLabel,
                variant: BriskButtonVariant.destructive,
                compact: true,
                isPersian: _isRtl,
                leadingIcon: LucideIcons.logOut,
                onPressed: () => Navigator.of(dialogContext).pop(true),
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

  String _formatClockText(DateTime dt) =>
      BriskDateFormatter.formatFullDateTime(dt, isPersian: _isRtl);

  Widget _buildBriskEmblem({
    required double size,
    required double radius,
    required BriskColors c,
  }) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: c.borderSubtle),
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
              LucideIcons.lockKeyhole,
              size: size * 0.44,
              color: c.textPrimary,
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
    final c = context.briskColors;
    return Directionality(
      textDirection: _direction,
      child: ListenableBuilder(
        listenable: widget.service,
        builder: (context, _) {
          if (_isMobilePinPad) {
            return _buildMobilePinPad(c: c);
          }
          return _buildDesktopLockScreen(context: context, c: c);
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Mobile PIN Pad
  // ---------------------------------------------------------------------------
  Widget _buildMobilePinPad({required BriskColors c}) {
    final pinLen = _pinTargetLength;
    final animDuration =
        _shouldAnimate ? const Duration(milliseconds: 160) : Duration.zero;
    final showBiometric = _canUseTouchId;

    return Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compactHeight = constraints.maxHeight < 680;
            final keySize = (constraints.maxWidth * 0.195)
                .clamp(62.0, compactHeight ? 68.0 : 74.0);
            final colGap = (constraints.maxWidth * 0.065).clamp(18.0, 28.0);
            final rowGap = compactHeight ? 12.0 : 16.0;

            Widget digitKey(int digit) {
              final label = BriskDigits.localize('$digit', isPersian: _isRtl);
              return Semantics(
                button: true,
                label: label,
                child: Material(
                  color: c.surface1,
                  shape: CircleBorder(side: BorderSide(color: c.borderStrong)),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: _submitting ? null : () => _onPinDigitTap(digit),
                    splashColor: c.surfaceHover,
                    highlightColor: c.surface2,
                    child: SizedBox(
                      width: keySize,
                      height: keySize,
                      child: Center(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontFamily: BriskType.fontFamily,
                            fontSize: 26,
                            fontWeight: FontWeight.w500,
                            color: c.textPrimary,
                            height: 1.0,
                            fontFeatures: BriskType.tabularFigures,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }

            Widget actionKey({
              required IconData icon,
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
                    splashColor: c.surfaceHover,
                    child: SizedBox(
                      width: keySize,
                      height: keySize,
                      child: Center(
                        child: Icon(
                          icon,
                          size: 24,
                          color: color ?? c.textSecondary,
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
                  size: compactHeight ? 48 : 56,
                  radius: compactHeight ? 13 : 15,
                  c: c,
                ),
                SizedBox(height: compactHeight ? 16 : 20),
                Text(
                  _enterPinTitle,
                  style: BriskType.displayTitle(
                    isPersian: _isRtl,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 22,
                  child: Center(
                    child: _hasError
                        ? Text(
                            _wrongPinLabel,
                            style: BriskType.caption(
                              isPersian: _isRtl,
                              color: c.statusDangerText,
                              weight: FontWeight.w600,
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
                        final activeColor =
                            _hasError ? c.statusDanger : c.brandPrimary;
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
                                        ? c.statusDangerSubtle
                                        : Colors.transparent),
                                border: Border.all(
                                  color: filled
                                      ? activeColor
                                      : (_hasError
                                          ? c.statusDangerBorder
                                          : c.borderStrong),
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
                            icon: LucideIcons.fingerprint,
                            tooltip: _biometricTooltip,
                            color: _promptingTouchId
                                ? c.brandText
                                : c.textSecondary,
                            onTap: _promptingTouchId ? null : _triggerTouchId,
                          )
                        else
                          SizedBox.square(dimension: keySize),
                        digitKey(0),
                        actionKey(
                          icon: LucideIcons.delete,
                          tooltip: _deleteTooltip,
                          color: _pinDigits.isEmpty
                              ? c.textMuted.withValues(alpha: 0.45)
                              : c.textPrimary,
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
                  child: BriskButton(
                    label: _forgotPinText,
                    variant: BriskButtonVariant.ghost,
                    isPersian: _isRtl,
                    onPressed: _confirmLogout,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Desktop Lock Screen (with macOS Traffic-Light Safe Area)
  // ---------------------------------------------------------------------------
  Widget _buildDesktopLockScreen({
    required BuildContext context,
    required BriskColors c,
  }) {
    final isMacOS = _isMacOS(context);
    final showTouchId = _canUseTouchId;
    final animDuration =
        _shouldAnimate ? const Duration(milliseconds: 160) : Duration.zero;
    final topSafeOffset = isMacOS ? 38.0 : 0.0;

    return Scaffold(
      backgroundColor: c.canvas,
      body: Stack(
        children: [
          // Dedicated draggable macOS titlebar strip keeping traffic lights
          // strictly separated from the clock and Locked badge.
          if (isMacOS)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: topSafeOffset,
              child: GestureDetector(
                key: const ValueKey('lock-macos-titlebar-safe-area'),
                behavior: HitTestBehavior.translucent,
                onPanStart: (_) {
                  if (!kIsWeb && Platform.isMacOS) {
                    _windowChannel
                        .invokeMethod<void>('startDrag')
                        .catchError((_) {});
                  }
                },
                child: const SizedBox.expand(),
              ),
            ),

          // Top utility bar with live clock & Locked badge (strictly below
          // macOS traffic lights when running on macOS).
          Positioned(
            top: topSafeOffset,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              top: !isMacOS,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  28,
                  isMacOS ? 6 : 20,
                  28,
                  12,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Directionality(
                        textDirection: _direction,
                        child: Text(
                          _formatClockText(_now),
                          key: const ValueKey('lock-screen-clock'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.caption(
                            isPersian: _isRtl,
                            color: c.textMuted,
                            tabular: true,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: c.surface2,
                        borderRadius: BriskRadius.full,
                        border: Border.all(color: c.borderSubtle),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            LucideIcons.lockKeyhole,
                            size: 12,
                            color: c.textMuted,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _lockedBadgeLabel,
                            style: BriskType.micro(
                              isPersian: _isRtl,
                              color: c.textSecondary,
                              weight: FontWeight.w600,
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

          // Centered solid-surface lock card
          Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                24,
                topSafeOffset + 64,
                24,
                72,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 368),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(28, 32, 28, 28),
                  decoration: BoxDecoration(
                    color: c.surface1,
                    borderRadius: BriskRadius.lg,
                    border: Border.all(color: c.borderSubtle),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildBriskEmblem(
                        size: 56,
                        radius: 15,
                        c: c,
                      ),
                      const SizedBox(height: BriskSpacing.sp16),
                      Text(
                        _desktopTitle,
                        textAlign: TextAlign.center,
                        style: BriskType.displayTitle(
                          isPersian: _isRtl,
                          color: c.textPrimary,
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp4),
                      Text(
                        _enterPasscodeHint,
                        textAlign: TextAlign.center,
                        style: BriskType.bodyCompact(
                          isPersian: _isRtl,
                          color: c.textSecondary,
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp24),
                      _buildShakeWrap(
                        child: ListenableBuilder(
                          listenable: _focusNode,
                          builder: (context, _) {
                            final hasFocus = _focusNode.hasFocus;
                            return AnimatedContainer(
                              duration: animDuration,
                              height: 46,
                              padding: const EdgeInsetsDirectional.only(
                                start: 14,
                                end: 5,
                              ),
                              decoration: BoxDecoration(
                                color: _hasError
                                    ? c.statusDangerSubtle
                                    : c.surface2,
                                borderRadius: BriskRadius.md,
                                border: Border.all(
                                  color: _hasError
                                      ? c.statusDangerBorder
                                      : (hasFocus
                                          ? c.brandPrimary
                                          : c.borderStrong),
                                  width: (_hasError || hasFocus) ? 1.5 : 1.0,
                                ),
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
                                      style: BriskType.body(
                                        color: c.textPrimary,
                                      ),
                                      cursorColor: c.brandPrimary,
                                      decoration: InputDecoration(
                                        isCollapsed: true,
                                        filled: false,
                                        hintText: '••••••••',
                                        hintStyle: TextStyle(
                                          fontSize: 13,
                                          color: c.textMuted,
                                          letterSpacing: 2.0,
                                        ),
                                        border: InputBorder.none,
                                        enabledBorder: InputBorder.none,
                                        focusedBorder: InputBorder.none,
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                          vertical: 10,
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
                                      color: _hasError
                                          ? c.statusDanger
                                          : c.brandPrimary,
                                      borderRadius: BriskRadius.sm,
                                      child: InkWell(
                                        borderRadius: BriskRadius.sm,
                                        onTap: _submitting
                                            ? null
                                            : _submitPasscode,
                                        child: SizedBox(
                                          width: 36,
                                          height: 36,
                                          child: Center(
                                            child: _submitting
                                                ? SizedBox(
                                                    width: 16,
                                                    height: 16,
                                                    child:
                                                        CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                      valueColor:
                                                          AlwaysStoppedAnimation<
                                                              Color>(
                                                        c.brandOnPrimary,
                                                      ),
                                                    ),
                                                  )
                                                : Icon(
                                                    _isRtl
                                                        ? LucideIcons.arrowLeft
                                                        : LucideIcons
                                                            .arrowRight,
                                                    size: 18,
                                                    color: c.brandOnPrimary,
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
                        height: 28,
                        child: Center(
                          child: _hasError
                              ? Text(
                                  _wrongPasscodeLabel,
                                  style: BriskType.caption(
                                    isPersian: _isRtl,
                                    color: c.statusDangerText,
                                    weight: FontWeight.w600,
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                      if (showTouchId) ...[
                        const SizedBox(height: 4),
                        BriskButton(
                          label: _touchIdLabel,
                          variant: BriskButtonVariant.secondary,
                          leadingIcon: LucideIcons.fingerprint,
                          expand: true,
                          isPersian: _isRtl,
                          onPressed: _promptingTouchId ? null : _triggerTouchId,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Subtle bottom logout link
          Positioned(
            left: 24,
            right: 24,
            bottom: 20,
            child: Center(
              child: BriskButton(
                label: _forgotPasscodeText,
                variant: BriskButtonVariant.ghost,
                compact: true,
                isPersian: _isRtl,
                onPressed: _confirmLogout,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

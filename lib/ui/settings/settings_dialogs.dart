import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/localization.dart';
import '../../services/app_lock_service.dart';
import '../design/design_system.dart';
import 'settings_primitives.dart';

/// Zero-blur mobile PIN pad setup sheet (4 or 6 digits, Persian digit display).
Future<String?> showMobilePinSetupSheet(
  BuildContext context, {
  required AppStrings strings,
  required bool isChange,
  int initialLength = 4,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: context.briskColors.scrim,
    builder: (_) => _MobilePinSetupSheet(
      strings: strings,
      isChange: isChange,
      initialLength: initialLength,
    ),
  );
}

class _MobilePinSetupSheet extends StatefulWidget {
  const _MobilePinSetupSheet({
    required this.strings,
    required this.isChange,
    this.initialLength = 4,
  });

  final AppStrings strings;
  final bool isChange;
  final int initialLength;

  @override
  State<_MobilePinSetupSheet> createState() => _MobilePinSetupSheetState();
}

class _MobilePinSetupSheetState extends State<_MobilePinSetupSheet> {
  Timer? _stepTimer;
  Timer? _clearTimer;

  late int _pinLength;
  bool _confirming = false;
  String _firstPin = '';
  String _digits = '';
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _pinLength = widget.initialLength == 6 ? 6 : 4;
  }

  @override
  void dispose() {
    _stepTimer?.cancel();
    _clearTimer?.cancel();
    super.dispose();
  }

  void _selectLength(int length) {
    if (_confirming || _pinLength == length) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pinLength = length;
      _digits = '';
      _errorText = null;
    });
  }

  void _onDigitTap(int digit) {
    if (_digits.length >= _pinLength) return;
    _clearTimer?.cancel();
    HapticFeedback.lightImpact();

    final next = '$_digits$digit';
    setState(() {
      _digits = next;
      _errorText = null;
    });

    if (next.length != _pinLength) return;

    if (!_confirming) {
      if (!AppLockService.isValidPin(next)) return;
      _stepTimer?.cancel();
      _stepTimer = Timer(const Duration(milliseconds: 140), () {
        if (!mounted) return;
        setState(() {
          _firstPin = next;
          _digits = '';
          _confirming = true;
        });
      });
      return;
    }

    if (next == _firstPin) {
      HapticFeedback.mediumImpact();
      Navigator.of(context).pop(next);
      return;
    }

    HapticFeedback.heavyImpact();
    setState(() {
      _errorText = widget.strings.isRtl
          ? 'پین‌ها مطابقت ندارند. دوباره تلاش کنید.'
          : "PINs don't match. Try again.";
    });
    _clearTimer = Timer(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      setState(() => _digits = '');
    });
  }

  void _onBackspace() {
    if (_digits.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      _digits = _digits.substring(0, _digits.length - 1);
      _errorText = null;
    });
  }

  Widget _digitButton(int digit) {
    final c = context.briskColors;
    final label = BriskDigits.localize('$digit', isPersian: widget.strings.isRtl);
    return SizedBox(
      width: 68,
      height: 54,
      child: Material(
        color: c.surface2,
        borderRadius: BriskRadius.md,
        child: InkWell(
          borderRadius: BriskRadius.md,
          onTap: () => _onDigitTap(digit),
          child: Center(
            child: Text(
              label,
              style: BriskType.sectionTitle(
                isPersian: widget.strings.isRtl,
                color: c.textPrimary,
              ).copyWith(fontSize: 21),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    final c = context.briskColors;
    final title = _confirming
        ? (s.isRtl ? 'تکرار پین' : 'Confirm PIN')
        : (widget.isChange
            ? (s.isRtl ? 'تغییر پین' : 'Change PIN')
            : (s.isRtl ? 'تنظیم پین' : 'Set PIN'));

    return Directionality(
      textDirection: s.direction,
      child: Container(
        decoration: BoxDecoration(
          color: c.elevated,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          border: Border(top: BorderSide(color: c.borderSubtle)),
        ),
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          MediaQuery.paddingOf(context).bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: c.borderStrong,
                borderRadius: BriskRadius.full,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: BriskType.sectionTitle(isPersian: s.isRtl, color: c.textPrimary),
            ),
            const SizedBox(height: 12),
            if (!_confirming)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SettingsChoiceChip(
                    label: BriskDigits.localize(
                      s.isRtl ? '۴ رقم' : '4 digits',
                      isPersian: s.isRtl,
                    ),
                    selected: _pinLength == 4,
                    isPersian: s.isRtl,
                    onTap: () => _selectLength(4),
                  ),
                  const SizedBox(width: 8),
                  SettingsChoiceChip(
                    label: BriskDigits.localize(
                      s.isRtl ? '۶ رقم' : '6 digits',
                      isPersian: s.isRtl,
                    ),
                    selected: _pinLength == 6,
                    isPersian: s.isRtl,
                    onTap: () => _selectLength(6),
                  ),
                ],
              ),
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < _pinLength; i++) ...[
                  if (i > 0) const SizedBox(width: 14),
                  Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < _digits.length
                          ? c.brandPrimary
                          : Colors.transparent,
                      border: Border.all(
                        color: i < _digits.length
                            ? c.brandPrimary
                            : c.borderStrong,
                        width: 1.8,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 20,
              child: _errorText == null
                  ? null
                  : Text(
                      _errorText!,
                      style: BriskType.caption(
                        isPersian: s.isRtl,
                        color: c.statusDangerText,
                      ),
                    ),
            ),
            const SizedBox(height: 8),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final row in const [
                    [1, 2, 3],
                    [4, 5, 6],
                    [7, 8, 9],
                  ]) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _digitButton(row[0]),
                        const SizedBox(width: 12),
                        _digitButton(row[1]),
                        const SizedBox(width: 12),
                        _digitButton(row[2]),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 68,
                        height: 54,
                        child: TextButton(
                          onPressed: () {
                            if (_confirming) {
                              setState(() {
                                _confirming = false;
                                _firstPin = '';
                                _digits = '';
                                _errorText = null;
                              });
                            } else {
                              Navigator.of(context).pop();
                            }
                          },
                          child: Text(
                            _confirming
                                ? (s.isRtl ? 'برگشت' : 'Back')
                                : s.cancel,
                            style: BriskType.caption(
                              isPersian: s.isRtl,
                              color: c.textSecondary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      _digitButton(0),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 68,
                        height: 54,
                        child: IconButton(
                          tooltip: s.isRtl ? 'حذف' : 'Backspace',
                          onPressed: _onBackspace,
                          icon: Icon(LucideIcons.delete, color: c.textSecondary),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

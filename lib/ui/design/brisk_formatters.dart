import 'package:flutter/foundation.dart';

/// Persian / ASCII digit localization helper (`DESIGN.md` Section 3).
///
/// Maps ASCII `0-9` to Persian `۰-۹` (`U+06F0..U+06F9`) for Persian UI chrome,
/// timestamps, unread counters, and dates. NEVER call on code blocks, URLs, or
/// Matrix IDs (`@user:domain`).
abstract final class BriskDigits {
  static const int _asciiZero = 0x30;
  static const int _asciiNine = 0x39;
  static const int _persianZero = 0x06F0;

  static String localize(String input, {required bool isPersian}) {
    if (!isPersian || input.isEmpty) return input;
    final units = input.codeUnits;
    var changed = false;
    final out = List<int>.filled(units.length, 0);
    for (var i = 0; i < units.length; i++) {
      final cu = units[i];
      if (cu >= _asciiZero && cu <= _asciiNine) {
        out[i] = _persianZero + (cu - _asciiZero);
        changed = true;
      } else {
        out[i] = cu;
      }
    }
    return changed ? String.fromCharCodes(out) : input;
  }
}

/// Exact Gregorian → Jalali (Solar Hijri) & bilingual date/time formatter
/// shared across Chat List rows, Private Chat bubbles, and Date separators.
abstract final class BriskDateFormatter {
  static const List<String> _enMonths = <String>[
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

  static const List<String> _faMonths = <String>[
    'فروردین',
    'اردیبهشت',
    'خرداد',
    'تیر',
    'مرداد',
    'شهریور',
    'مهر',
    'آبان',
    'آذر',
    'دی',
    'بهمن',
    'اسفند',
  ];

  static const List<String> _enWeekdays = <String>[
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  static const List<String> _faWeekdays = <String>[
    'دوشنبه',
    'سه‌شنبه',
    'چهارشنبه',
    'پنج‌شنبه',
    'جمعه',
    'شنبه',
    'یکشنبه',
  ];

  /// Exact integer Gregorian-to-Jalali (Solar Hijri) conversion
  /// (Kazimierz Borkowski algorithm; valid across modern and historical dates).
  @visibleForTesting
  static ({int year, int month, int day}) gregorianToJalali(
    int gy,
    int gm,
    int gd,
  ) {
    const gdm = <int>[0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334];
    final gy2 = gm > 2 ? gy + 1 : gy;
    var days = 355666 +
        365 * gy +
        ((gy2 + 3) ~/ 4) -
        ((gy2 + 99) ~/ 100) +
        ((gy2 + 399) ~/ 400) +
        gd +
        gdm[gm - 1];
    var jy = -1595 + 33 * (days ~/ 12053);
    days %= 12053;
    jy += 4 * (days ~/ 1461);
    days %= 1461;
    if (days > 365) {
      jy += (days - 1) ~/ 365;
      days = (days - 1) % 365;
    }
    final int jm;
    final int jd;
    if (days < 186) {
      jm = 1 + (days ~/ 31);
      jd = 1 + (days % 31);
    } else {
      jm = 7 + ((days - 186) ~/ 30);
      jd = 1 + ((days - 186) % 30);
    }
    return (year: jy, month: jm, day: jd);
  }

  static String _two(int v) => v < 10 ? '0$v' : '$v';

  /// Formats a message timestamp as `HH:mm` (localized to Persian digits in FA).
  static String formatMessageTime(DateTime dt, {required bool isPersian}) {
    final raw = '${_two(dt.hour)}:${_two(dt.minute)}';
    return BriskDigits.localize(raw, isPersian: isPersian);
  }

  /// Formats a chat-list row timestamp cleanly across relative and absolute ranges:
  /// - Today -> `HH:mm`
  /// - Yesterday -> `Yesterday` / `دیروز`
  /// - 2–6 days ago -> `Mon`..`Sun` / `شنبه`..`جمعه`
  /// - Same year -> `MMM d` / Jalali `۲۹ آذر`
  /// - Older year -> `MMM d, yyyy` / Jalali `۱۴۰۴/۰۷/۱۲`
  static String formatChatListTime(
    int tsMs, {
    required bool isPersian,
    DateTime? now,
  }) {
    final dt = DateTime.fromMillisecondsSinceEpoch(tsMs);
    final ref = now ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);
    final day = DateTime(dt.year, dt.month, dt.day);
    final diffDays = today.difference(day).inDays;

    if (diffDays <= 0) {
      return formatMessageTime(dt, isPersian: isPersian);
    }
    if (diffDays == 1) {
      return isPersian ? 'دیروز' : 'Yesterday';
    }
    if (diffDays < 7) {
      final wdIdx = (dt.weekday - 1).clamp(0, 6);
      return isPersian ? _faWeekdays[wdIdx] : _enWeekdays[wdIdx];
    }

    if (isPersian) {
      final jNow = gregorianToJalali(ref.year, ref.month, ref.day);
      final jDt = gregorianToJalali(dt.year, dt.month, dt.day);
      if (jDt.year == jNow.year) {
        final monthName = _faMonths[(jDt.month - 1).clamp(0, 11)];
        return BriskDigits.localize('${jDt.day} $monthName', isPersian: true);
      }
      final raw = '${jDt.year}/${_two(jDt.month)}/${_two(jDt.day)}';
      return BriskDigits.localize(raw, isPersian: true);
    }

    final monthName = _enMonths[(dt.month - 1).clamp(0, 11)];
    if (dt.year == ref.year) {
      return '$monthName ${dt.day}';
    }
    return '$monthName ${dt.day}, ${dt.year}';
  }

  /// Formats a full weekday + day/month + HH:mm clock label (used on lock screens).
  static String formatFullDateTime(DateTime dt, {required bool isPersian}) {
    final time = '${_two(dt.hour)}:${_two(dt.minute)}';
    final wdIdx = (dt.weekday - 1).clamp(0, 6);
    if (isPersian) {
      final j = gregorianToJalali(dt.year, dt.month, dt.day);
      final monthName = _faMonths[(j.month - 1).clamp(0, 11)];
      final raw = '$time · ${_faWeekdays[wdIdx]} ${j.day} $monthName';
      return BriskDigits.localize(raw, isPersian: true);
    }
    final monthName = _enMonths[(dt.month - 1).clamp(0, 11)];
    return '$time · ${_enWeekdays[wdIdx]}, $monthName ${dt.day}';
  }

  /// Formats a timeline date separator pill (`Today`/`امروز`, `Yesterday`/`دیروز`,
  /// `MMM d` / Jalali `۲۹ آذر`, or full date for older years).
  static String formatDateSeparator(
    DateTime dt, {
    required bool isPersian,
    DateTime? now,
  }) {
    final ref = now ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);
    final day = DateTime(dt.year, dt.month, dt.day);
    final diffDays = today.difference(day).inDays;

    if (diffDays == 0) {
      return isPersian ? 'امروز' : 'Today';
    }
    if (diffDays == 1) {
      return isPersian ? 'دیروز' : 'Yesterday';
    }

    if (isPersian) {
      final jNow = gregorianToJalali(ref.year, ref.month, ref.day);
      final jDt = gregorianToJalali(dt.year, dt.month, dt.day);
      final monthName = _faMonths[(jDt.month - 1).clamp(0, 11)];
      if (jDt.year == jNow.year) {
        return BriskDigits.localize('${jDt.day} $monthName', isPersian: true);
      }
      return BriskDigits.localize(
        '${jDt.day} $monthName ${jDt.year}',
        isPersian: true,
      );
    }

    final monthName = _enMonths[(dt.month - 1).clamp(0, 11)];
    if (dt.year == ref.year) {
      return '$monthName ${dt.day}';
    }
    return '$monthName ${dt.day}, ${dt.year}';
  }
}

import 'package:flutter/material.dart';

/// Semantic color tokens for Brisk (`DESIGN.md` Phase 2C contract).
///
/// Every UI widget consumes colors via `context.briskColors` rather than
/// hardcoded hex literals. All foreground/background pairs are WCAG 2.1 AA
/// verified (`>= 4.5:1` for text/metadata; `>= 3.0:1` for UI graphics).
@immutable
class BriskColors extends ThemeExtension<BriskColors> {
  const BriskColors({
    required this.canvas,
    required this.surface1,
    required this.surface2,
    required this.surfaceHover,
    required this.surfaceSelected,
    required this.elevated,
    required this.borderSubtle,
    required this.borderStrong,
    required this.borderSelected,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.brandPrimary,
    required this.brandPrimaryHover,
    required this.brandText,
    required this.brandSubtle,
    required this.brandOnPrimary,
    required this.glacierAccent,
    required this.glacierSubtle,
    required this.bubbleOutgoing,
    required this.bubbleOutgoingText,
    required this.bubbleOutgoingMeta,
    required this.bubbleOutgoingRead,
    required this.bubbleOutgoingQuoteBg,
    required this.bubbleOutgoingQuoteBorder,
    required this.bubbleIncoming,
    required this.statusOnline,
    required this.statusWarning,
    required this.statusWarningSubtle,
    required this.statusWarningBorder,
    required this.statusDanger,
    required this.statusDangerText,
    required this.statusDangerSubtle,
    required this.statusDangerBorder,
    required this.scrim,
  });

  /// L0 app shell & conversation timeline backdrop.
  final Color canvas;

  /// L1 chat list, nav rail/bar, headers, composer dock.
  final Color surface1;

  /// L2 inputs, search well, chips, muted badges, dark incoming bubble.
  final Color surface2;

  /// Pointer hover fill on rows and ghost controls.
  final Color surfaceHover;

  /// Selected chat row, active nav tile, invite card tint.
  final Color surfaceSelected;

  /// L3 floating dialogs, context menus, popovers, bottom sheets.
  final Color elevated;

  /// 1px pane dividers, list hairlines, incoming bubble rim.
  final Color borderSubtle;

  /// Outlined controls, focused neutral borders, keypad rims.
  final Color borderStrong;

  /// Full 1px hairline border on selected chat rows & invites (no side stripe).
  final Color borderSelected;

  /// Primary copy & names.
  final Color textPrimary;

  /// Previews, subtitles, secondary copy.
  final Color textSecondary;

  /// Timestamps, placeholders, muted counts.
  final Color textMuted;

  /// Primary CTA fill, send button, active unread pill.
  final Color brandPrimary;

  /// Primary button hover/pressed fill.
  final Color brandPrimaryHover;

  /// Brand links, active tab labels, reacted chip text.
  final Color brandText;

  /// Active bottom-nav indicator pill, self-reacted chip fill.
  final Color brandSubtle;

  /// Text & icons placed on [brandPrimary].
  final Color brandOnPrimary;

  /// Typing text, read ticks on neutral, focus ring, reply icon.
  final Color glacierAccent;

  /// Verified E2EE chip & info pill background.
  final Color glacierSubtle;

  /// My message bubble fill.
  final Color bubbleOutgoing;

  /// My message body text.
  final Color bubbleOutgoingText;

  /// Outgoing timestamp, pending clock, single tick.
  final Color bubbleOutgoingMeta;

  /// Outgoing read double-tick & outgoing quote sender.
  final Color bubbleOutgoingRead;

  /// Outgoing reply-quote inset well.
  final Color bubbleOutgoingQuoteBg;

  /// 1px full inner border on outgoing reply quote.
  final Color bubbleOutgoingQuoteBorder;

  /// Others' message bubble fill (paired with 1px [borderSubtle]).
  final Color bubbleIncoming;

  /// Reliable online presence dot fill.
  final Color statusOnline;

  /// Offline banner text, `Draft:` prefix.
  final Color statusWarning;

  /// Offline/reconnecting banner fill.
  final Color statusWarningSubtle;

  /// 1px border on offline/warning banners.
  final Color statusWarningBorder;

  /// Destructive button & failed `!` badge fill.
  final Color statusDanger;

  /// Destructive menu labels & inline error text.
  final Color statusDangerText;

  /// Error banner & destructive hover fill.
  final Color statusDangerSubtle;

  /// 1px border on inline error banners.
  final Color statusDangerBorder;

  /// Modal/drawer scrim (solid opacity, zero blur).
  final Color scrim;

  /// Whether this palette represents dark mode.
  bool get isDark => canvas.computeLuminance() < 0.2;

  /// Inset background for reply quotes inside incoming bubbles.
  Color get incomingQuoteBg => isDark ? surface1 : canvas;

  /// Solid alpha pill for media timestamps (zero blur).
  Color get mediaTimestampPill => const Color(0xC20B0F15);

  /// Light Mode — "Porcelain & Cobalt Ink".
  static const BriskColors light = BriskColors(
    canvas: Color(0xFFF4F6F9),
    surface1: Color(0xFFFFFFFF),
    surface2: Color(0xFFEAEFF5),
    surfaceHover: Color(0xFFE2E8F2),
    surfaceSelected: Color(0xFFE6EEFD),
    elevated: Color(0xFFFFFFFF),
    borderSubtle: Color(0xFFDCE3EE),
    borderStrong: Color(0xFFBAC7DA),
    borderSelected: Color(0xFFB5CCF8),
    textPrimary: Color(0xFF111827),
    textSecondary: Color(0xFF475569),
    textMuted: Color(0xFF526176),
    brandPrimary: Color(0xFF1554DF),
    brandPrimaryHover: Color(0xFF1043B8),
    brandText: Color(0xFF1554DF),
    brandSubtle: Color(0xFFE6EEFD),
    brandOnPrimary: Color(0xFFFFFFFF),
    glacierAccent: Color(0xFF0369A1),
    glacierSubtle: Color(0xFFE0F4FE),
    bubbleOutgoing: Color(0xFF1554DF),
    bubbleOutgoingText: Color(0xFFFFFFFF),
    bubbleOutgoingMeta: Color(0xFFDCEBFF),
    bubbleOutgoingRead: Color(0xFFA8EBFF),
    bubbleOutgoingQuoteBg: Color(0xFF1042B5),
    bubbleOutgoingQuoteBorder: Color(0xFF3B74EE),
    bubbleIncoming: Color(0xFFFFFFFF),
    statusOnline: Color(0xFF15803D),
    statusWarning: Color(0xFF9A4A07),
    statusWarningSubtle: Color(0xFFFEF3C7),
    statusWarningBorder: Color(0xFFF2C97D),
    statusDanger: Color(0xFFC81E1E),
    statusDangerText: Color(0xFFB91C1C),
    statusDangerSubtle: Color(0xFFFEE2E2),
    statusDangerBorder: Color(0xFFFCA5A5),
    scrim: Color(0x730B0F15),
  );

  /// Dark Mode — "Carbon Slate & Cobalt Ink".
  static const BriskColors dark = BriskColors(
    canvas: Color(0xFF0D1117),
    surface1: Color(0xFF131822),
    surface2: Color(0xFF1B2230),
    surfaceHover: Color(0xFF232C3E),
    surfaceSelected: Color(0xFF182947),
    elevated: Color(0xFF202838),
    borderSubtle: Color(0xFF263145),
    borderStrong: Color(0xFF3A4963),
    borderSelected: Color(0xFF2D4A7C),
    textPrimary: Color(0xFFECF1F8),
    textSecondary: Color(0xFF9BA9BF),
    textMuted: Color(0xFF8A9AB2),
    brandPrimary: Color(0xFF2563EB),
    brandPrimaryHover: Color(0xFF1D4ED8),
    brandText: Color(0xFF60A5FA),
    brandSubtle: Color(0xFF162544),
    brandOnPrimary: Color(0xFFFFFFFF),
    glacierAccent: Color(0xFF4CC3F7),
    glacierSubtle: Color(0xFF112A3D),
    bubbleOutgoing: Color(0xFF1D4ED8),
    bubbleOutgoingText: Color(0xFFF5F8FF),
    bubbleOutgoingMeta: Color(0xFFD4E4FF),
    bubbleOutgoingRead: Color(0xFF9CE6FE),
    bubbleOutgoingQuoteBg: Color(0xFF163CA8),
    bubbleOutgoingQuoteBorder: Color(0xFF3B6DE6),
    bubbleIncoming: Color(0xFF1B2230),
    statusOnline: Color(0xFF22C55E),
    statusWarning: Color(0xFFF5B84B),
    statusWarningSubtle: Color(0xFF292112),
    statusWarningBorder: Color(0xFF523E1A),
    statusDanger: Color(0xFFDC2626),
    statusDangerText: Color(0xFFF87171),
    statusDangerSubtle: Color(0xFF32181C),
    statusDangerBorder: Color(0xFF632830),
    scrim: Color(0x99070A0F),
  );

  static BriskColors forBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  @override
  BriskColors copyWith({
    Color? canvas,
    Color? surface1,
    Color? surface2,
    Color? surfaceHover,
    Color? surfaceSelected,
    Color? elevated,
    Color? borderSubtle,
    Color? borderStrong,
    Color? borderSelected,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? brandPrimary,
    Color? brandPrimaryHover,
    Color? brandText,
    Color? brandSubtle,
    Color? brandOnPrimary,
    Color? glacierAccent,
    Color? glacierSubtle,
    Color? bubbleOutgoing,
    Color? bubbleOutgoingText,
    Color? bubbleOutgoingMeta,
    Color? bubbleOutgoingRead,
    Color? bubbleOutgoingQuoteBg,
    Color? bubbleOutgoingQuoteBorder,
    Color? bubbleIncoming,
    Color? statusOnline,
    Color? statusWarning,
    Color? statusWarningSubtle,
    Color? statusWarningBorder,
    Color? statusDanger,
    Color? statusDangerText,
    Color? statusDangerSubtle,
    Color? statusDangerBorder,
    Color? scrim,
  }) =>
      BriskColors(
        canvas: canvas ?? this.canvas,
        surface1: surface1 ?? this.surface1,
        surface2: surface2 ?? this.surface2,
        surfaceHover: surfaceHover ?? this.surfaceHover,
        surfaceSelected: surfaceSelected ?? this.surfaceSelected,
        elevated: elevated ?? this.elevated,
        borderSubtle: borderSubtle ?? this.borderSubtle,
        borderStrong: borderStrong ?? this.borderStrong,
        borderSelected: borderSelected ?? this.borderSelected,
        textPrimary: textPrimary ?? this.textPrimary,
        textSecondary: textSecondary ?? this.textSecondary,
        textMuted: textMuted ?? this.textMuted,
        brandPrimary: brandPrimary ?? this.brandPrimary,
        brandPrimaryHover: brandPrimaryHover ?? this.brandPrimaryHover,
        brandText: brandText ?? this.brandText,
        brandSubtle: brandSubtle ?? this.brandSubtle,
        brandOnPrimary: brandOnPrimary ?? this.brandOnPrimary,
        glacierAccent: glacierAccent ?? this.glacierAccent,
        glacierSubtle: glacierSubtle ?? this.glacierSubtle,
        bubbleOutgoing: bubbleOutgoing ?? this.bubbleOutgoing,
        bubbleOutgoingText: bubbleOutgoingText ?? this.bubbleOutgoingText,
        bubbleOutgoingMeta: bubbleOutgoingMeta ?? this.bubbleOutgoingMeta,
        bubbleOutgoingRead: bubbleOutgoingRead ?? this.bubbleOutgoingRead,
        bubbleOutgoingQuoteBg:
            bubbleOutgoingQuoteBg ?? this.bubbleOutgoingQuoteBg,
        bubbleOutgoingQuoteBorder:
            bubbleOutgoingQuoteBorder ?? this.bubbleOutgoingQuoteBorder,
        bubbleIncoming: bubbleIncoming ?? this.bubbleIncoming,
        statusOnline: statusOnline ?? this.statusOnline,
        statusWarning: statusWarning ?? this.statusWarning,
        statusWarningSubtle: statusWarningSubtle ?? this.statusWarningSubtle,
        statusWarningBorder: statusWarningBorder ?? this.statusWarningBorder,
        statusDanger: statusDanger ?? this.statusDanger,
        statusDangerText: statusDangerText ?? this.statusDangerText,
        statusDangerSubtle: statusDangerSubtle ?? this.statusDangerSubtle,
        statusDangerBorder: statusDangerBorder ?? this.statusDangerBorder,
        scrim: scrim ?? this.scrim,
      );

  @override
  BriskColors lerp(ThemeExtension<BriskColors>? other, double t) {
    if (other is! BriskColors) return this;
    return BriskColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface1: Color.lerp(surface1, other.surface1, t)!,
      surface2: Color.lerp(surface2, other.surface2, t)!,
      surfaceHover: Color.lerp(surfaceHover, other.surfaceHover, t)!,
      surfaceSelected: Color.lerp(surfaceSelected, other.surfaceSelected, t)!,
      elevated: Color.lerp(elevated, other.elevated, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      borderSelected: Color.lerp(borderSelected, other.borderSelected, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      brandPrimary: Color.lerp(brandPrimary, other.brandPrimary, t)!,
      brandPrimaryHover:
          Color.lerp(brandPrimaryHover, other.brandPrimaryHover, t)!,
      brandText: Color.lerp(brandText, other.brandText, t)!,
      brandSubtle: Color.lerp(brandSubtle, other.brandSubtle, t)!,
      brandOnPrimary: Color.lerp(brandOnPrimary, other.brandOnPrimary, t)!,
      glacierAccent: Color.lerp(glacierAccent, other.glacierAccent, t)!,
      glacierSubtle: Color.lerp(glacierSubtle, other.glacierSubtle, t)!,
      bubbleOutgoing: Color.lerp(bubbleOutgoing, other.bubbleOutgoing, t)!,
      bubbleOutgoingText:
          Color.lerp(bubbleOutgoingText, other.bubbleOutgoingText, t)!,
      bubbleOutgoingMeta:
          Color.lerp(bubbleOutgoingMeta, other.bubbleOutgoingMeta, t)!,
      bubbleOutgoingRead:
          Color.lerp(bubbleOutgoingRead, other.bubbleOutgoingRead, t)!,
      bubbleOutgoingQuoteBg:
          Color.lerp(bubbleOutgoingQuoteBg, other.bubbleOutgoingQuoteBg, t)!,
      bubbleOutgoingQuoteBorder: Color.lerp(
        bubbleOutgoingQuoteBorder,
        other.bubbleOutgoingQuoteBorder,
        t,
      )!,
      bubbleIncoming: Color.lerp(bubbleIncoming, other.bubbleIncoming, t)!,
      statusOnline: Color.lerp(statusOnline, other.statusOnline, t)!,
      statusWarning: Color.lerp(statusWarning, other.statusWarning, t)!,
      statusWarningSubtle:
          Color.lerp(statusWarningSubtle, other.statusWarningSubtle, t)!,
      statusWarningBorder:
          Color.lerp(statusWarningBorder, other.statusWarningBorder, t)!,
      statusDanger: Color.lerp(statusDanger, other.statusDanger, t)!,
      statusDangerText:
          Color.lerp(statusDangerText, other.statusDangerText, t)!,
      statusDangerSubtle:
          Color.lerp(statusDangerSubtle, other.statusDangerSubtle, t)!,
      statusDangerBorder:
          Color.lerp(statusDangerBorder, other.statusDangerBorder, t)!,
      scrim: Color.lerp(scrim, other.scrim, t)!,
    );
  }
}

/// Convenience accessor for [BriskColors] from any [BuildContext].
extension BriskColorsContext on BuildContext {
  BriskColors get briskColors =>
      Theme.of(this).extension<BriskColors>() ??
      BriskColors.forBrightness(Theme.of(this).brightness);
}

/// 4px-based spacing and layout metrics (`DESIGN.md` Section 4 & 6).
abstract final class BriskSpacing {
  static const double sp2 = 2.0;
  static const double sp3 = 3.0;
  static const double sp4 = 4.0;
  static const double sp8 = 8.0;
  static const double sp12 = 12.0;
  static const double sp16 = 16.0;
  static const double sp20 = 20.0;
  static const double sp24 = 24.0;
  static const double sp32 = 32.0;

  static const double chatRowHeight = 68.0;
  static const double timelineMaxWidth = 760.0;
  static const double bubbleMaxWidth = 520.0;
  static const double minTouchTarget = 44.0;
  static const double preferredTouchTarget = 48.0;
  static const double minDesktopTarget = 36.0;
  static const double navRailWidth = 64.0;
  static const double bottomNavHeight = 56.0;
}

/// Responsive breakpoints driven strictly by `LayoutBuilder` width.
abstract final class BriskBreakpoints {
  static const double compactMax = 600.0;
  static const double mediumMax = 1024.0;
  static const double wideMin = 1280.0;

  static bool isCompact(double width) => width < compactMax;
  static bool isMedium(double width) => width >= compactMax && width < mediumMax;
  static bool isExpanded(double width) => width >= mediumMax;

  static double minTargetForWidth(double width) =>
      isCompact(width) ? BriskSpacing.minTouchTarget : BriskSpacing.minDesktopTarget;
}

/// Radius tokens & physical message bubble geometry (`DESIGN.md` Section 4).
abstract final class BriskRadius {
  static const double rXs = 4.0;
  static const double rBubbleJoin = 6.0;
  static const double rSm = 8.0;
  static const double rMd = 12.0;
  static const double rLg = 16.0;
  static const double rFull = 999.0;

  static const BorderRadius sm = BorderRadius.all(Radius.circular(rSm));
  static const BorderRadius md = BorderRadius.all(Radius.circular(rMd));
  static const BorderRadius lg = BorderRadius.all(Radius.circular(rLg));
  static const BorderRadius full = BorderRadius.all(Radius.circular(rFull));

  /// Physical outgoing bubble radii (ALWAYS on physical right in EN & FA).
  static BorderRadius outgoingBubble({
    required bool isFirstInGroup,
    required bool isLastInGroup,
  }) {
    final topRight = isFirstInGroup ? rLg : rBubbleJoin;
    final bottomRight = isLastInGroup ? rXs : rBubbleJoin;
    return BorderRadius.only(
      topLeft: const Radius.circular(rLg),
      topRight: Radius.circular(topRight),
      bottomLeft: const Radius.circular(rLg),
      bottomRight: Radius.circular(bottomRight),
    );
  }

  /// Physical incoming bubble radii (ALWAYS on physical left in EN & FA).
  static BorderRadius incomingBubble({
    required bool isFirstInGroup,
    required bool isLastInGroup,
  }) {
    final topLeft = isFirstInGroup ? rLg : rBubbleJoin;
    final bottomLeft = isLastInGroup ? rXs : rBubbleJoin;
    return BorderRadius.only(
      topLeft: Radius.circular(topLeft),
      topRight: const Radius.circular(rLg),
      bottomLeft: Radius.circular(bottomLeft),
      bottomRight: const Radius.circular(rLg),
    );
  }
}

/// Unified `Vazirmatn` typography scale (`DESIGN.md` Section 3).
///
/// Enforces `letterSpacing: 0.0` on Persian/Arabic text, bilingual line heights,
/// `FontFeature.tabularFigures()` for counters/timestamps, and explicit
/// platform monospace strictly for code blocks, Matrix handles, and fingerprints.
abstract final class BriskType {
  static const String fontFamily = 'Vazirmatn';
  static const String monoFontFamily = 'monospace';
  static const List<String> monoFallback = <String>[
    'SF Mono',
    'Menlo',
    'Consolas',
    'Roboto Mono',
  ];

  static const List<String> emojiFallback = <String>[
    'Apple Color Emoji',
    'Segoe UI Emoji',
    'Noto Color Emoji',
    'Apple Symbols',
  ];

  static const List<FontFeature> tabularFigures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static TextStyle displayTitle({
    bool isPersian = false,
    Color? color,
    FontWeight weight = FontWeight.w700,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: 22,
        fontWeight: weight,
        height: isPersian ? 1.50 : 1.30,
        letterSpacing: 0.0,
        color: color,
      );

  static TextStyle pageTitle({
    bool isPersian = false,
    Color? color,
    FontWeight weight = FontWeight.w600,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: 18,
        fontWeight: weight,
        height: isPersian ? 1.50 : 1.32,
        letterSpacing: 0.0,
        color: color,
      );

  static TextStyle sectionTitle({
    bool isPersian = false,
    Color? color,
    FontWeight weight = FontWeight.w600,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: emojiFallback,
        fontSize: 15,
        fontWeight: weight,
        height: isPersian ? 1.52 : 1.35,
        letterSpacing: 0.0,
        color: color,
      );

  static TextStyle body({
    bool isPersian = false,
    Color? color,
    FontWeight weight = FontWeight.w400,
    bool tabular = false,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: emojiFallback,
        fontSize: 14.5,
        fontWeight: weight,
        height: isPersian ? 1.65 : 1.45,
        letterSpacing: 0.0,
        color: color,
        fontFeatures: tabular ? tabularFigures : null,
      );

  static TextStyle bodyCompact({
    bool isPersian = false,
    Color? color,
    FontWeight weight = FontWeight.w400,
    bool tabular = false,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: emojiFallback,
        fontSize: 13.5,
        fontWeight: weight,
        height: isPersian ? 1.58 : 1.40,
        letterSpacing: 0.0,
        color: color,
        fontFeatures: tabular ? tabularFigures : null,
      );

  static TextStyle labelStrong({
    bool isPersian = false,
    Color? color,
    FontWeight weight = FontWeight.w600,
    bool tabular = false,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: emojiFallback,
        fontSize: 13,
        fontWeight: weight,
        height: isPersian ? 1.50 : 1.32,
        letterSpacing: 0.0,
        color: color,
        fontFeatures: tabular ? tabularFigures : null,
      );

  static TextStyle caption({
    bool isPersian = false,
    Color? color,
    FontWeight weight = FontWeight.w500,
    bool tabular = false,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: emojiFallback,
        fontSize: 12,
        fontWeight: weight,
        height: isPersian ? 1.50 : 1.35,
        letterSpacing: 0.0,
        color: color,
        fontFeatures: tabular ? tabularFigures : null,
      );

  static TextStyle micro({
    bool isPersian = false,
    Color? color,
    FontWeight weight = FontWeight.w500,
    bool tabular = true,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: emojiFallback,
        fontSize: 11,
        fontWeight: weight,
        height: isPersian ? 1.50 : 1.30,
        letterSpacing: 0.0,
        color: color,
        fontFeatures: tabular ? tabularFigures : null,
      );

  /// Explicit platform monospace strictly for code blocks, Matrix handles, and
  /// E2EE fingerprints (never for decorative UI labels).
  static TextStyle mono({
    double fontSize = 12.5,
    FontWeight weight = FontWeight.w400,
    Color? color,
    bool tabular = true,
  }) =>
      TextStyle(
        fontFamily: monoFontFamily,
        fontFamilyFallback: monoFallback,
        fontSize: fontSize,
        fontWeight: weight,
        height: 1.50,
        letterSpacing: 0.0,
        color: color,
        fontFeatures: tabular ? tabularFigures : null,
      );
}

/// Flat tonal elevation ladder (`DESIGN.md` Section 2).
///
/// L0–L2 carry zero shadows. Only L3 floating surfaces (dialogs, context menus,
/// popovers, bottom sheets) carry a single restrained neutral shadow and MUST
/// NOT double-mark elevation with an outer 1px border under the shadow.
abstract final class BriskElevation {
  static const List<BoxShadow> none = <BoxShadow>[];

  static const List<BoxShadow> floatingLight = <BoxShadow>[
    BoxShadow(
      color: Color(0x1F0F172A),
      blurRadius: 20,
      offset: Offset(0, 6),
    ),
  ];

  static const List<BoxShadow> floatingDark = <BoxShadow>[
    BoxShadow(
      color: Color(0x7004070C),
      blurRadius: 24,
      offset: Offset(0, 8),
    ),
  ];

  static List<BoxShadow> floating(Brightness brightness) =>
      brightness == Brightness.dark ? floatingDark : floatingLight;
}

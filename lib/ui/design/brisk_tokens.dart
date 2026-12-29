import 'package:flutter/material.dart';

import '../../core/theme.dart';

/// Semantic color tokens for Brisk (`DESIGN.md` Phase 2C contract).
///
/// Every UI widget consumes colors via `context.briskColors` rather than
/// hardcoded hex literals. All foreground/background pairs across all 8 presets
/// and all 6 accents are WCAG 2.1 AA verified (`>= 4.5:1` for text/metadata;
/// `>= 3.0:1` for UI graphics).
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

  /// Light Mode 1 (Default) — "Porcelain & Cobalt Ink" (`dayCrisp`).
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

  /// Light Mode 2 — "Warm Paper" (`dayClassic`): warm ivory parchment & deep espresso ink.
  static const BriskColors warmPaper = BriskColors(
    canvas: Color(0xFFF6F2EB),
    surface1: Color(0xFFFFFDF9),
    surface2: Color(0xFFEDE6DC),
    surfaceHover: Color(0xFFE5DDD0),
    surfaceSelected: Color(0xFFE8EEF8),
    elevated: Color(0xFFFFFDF9),
    borderSubtle: Color(0xFFDFD7CA),
    borderStrong: Color(0xFFC2B5A2),
    borderSelected: Color(0xFFB3C7EC),
    textPrimary: Color(0xFF1D1814),
    textSecondary: Color(0xFF4F453C),
    textMuted: Color(0xFF5D5247),
    brandPrimary: Color(0xFF1554DF),
    brandPrimaryHover: Color(0xFF1043B8),
    brandText: Color(0xFF1554DF),
    brandSubtle: Color(0xFFE8EEF8),
    brandOnPrimary: Color(0xFFFFFFFF),
    glacierAccent: Color(0xFF0369A1),
    glacierSubtle: Color(0xFFE2F2FA),
    bubbleOutgoing: Color(0xFF1554DF),
    bubbleOutgoingText: Color(0xFFFFFFFF),
    bubbleOutgoingMeta: Color(0xFFDCEBFF),
    bubbleOutgoingRead: Color(0xFFA8EBFF),
    bubbleOutgoingQuoteBg: Color(0xFF1042B5),
    bubbleOutgoingQuoteBorder: Color(0xFF3B74EE),
    bubbleIncoming: Color(0xFFFFFDF9),
    statusOnline: Color(0xFF157347),
    statusWarning: Color(0xFF944406),
    statusWarningSubtle: Color(0xFFFEF1C7),
    statusWarningBorder: Color(0xFFECC374),
    statusDanger: Color(0xFFC21C1C),
    statusDangerText: Color(0xFFB31A1A),
    statusDangerSubtle: Color(0xFFFCE2E0),
    statusDangerBorder: Color(0xFFF5A39E),
    scrim: Color(0x73181410),
  );

  /// Light Mode 3 — "Botanical Sage" (`daySage`): soft mineral sage & deep forest ink.
  static const BriskColors botanicalSage = BriskColors(
    canvas: Color(0xFFF3F6F4),
    surface1: Color(0xFFFCFDFC),
    surface2: Color(0xFFE6EEE9),
    surfaceHover: Color(0xFFDCE6E0),
    surfaceSelected: Color(0xFFE2EDF9),
    elevated: Color(0xFFFCFDFC),
    borderSubtle: Color(0xFFD2DFD7),
    borderStrong: Color(0xFFA8BFB1),
    borderSelected: Color(0xFFAEC7EC),
    textPrimary: Color(0xFF102019),
    textSecondary: Color(0xFF3A5247),
    textMuted: Color(0xFF476054),
    brandPrimary: Color(0xFF1554DF),
    brandPrimaryHover: Color(0xFF1043B8),
    brandText: Color(0xFF1554DF),
    brandSubtle: Color(0xFFE2EDF9),
    brandOnPrimary: Color(0xFFFFFFFF),
    glacierAccent: Color(0xFF0369A1),
    glacierSubtle: Color(0xFFDEF2FB),
    bubbleOutgoing: Color(0xFF1554DF),
    bubbleOutgoingText: Color(0xFFFFFFFF),
    bubbleOutgoingMeta: Color(0xFFDCEBFF),
    bubbleOutgoingRead: Color(0xFFA8EBFF),
    bubbleOutgoingQuoteBg: Color(0xFF1042B5),
    bubbleOutgoingQuoteBorder: Color(0xFF3B74EE),
    bubbleIncoming: Color(0xFFFCFDFC),
    statusOnline: Color(0xFF157347),
    statusWarning: Color(0xFF944406),
    statusWarningSubtle: Color(0xFFFEF3C7),
    statusWarningBorder: Color(0xFFEEC67A),
    statusDanger: Color(0xFFC21C1C),
    statusDangerText: Color(0xFFB31A1A),
    statusDangerSubtle: Color(0xFFFEE2E2),
    statusDangerBorder: Color(0xFFF7A4A4),
    scrim: Color(0x730B1611),
  );

  /// Light Mode 4 — "Mist Iris" (`dayLavender`): alabaster-iris & deep indigo ink.
  static const BriskColors mistIris = BriskColors(
    canvas: Color(0xFFF5F4FA),
    surface1: Color(0xFFFDFCFF),
    surface2: Color(0xFFEAE8F5),
    surfaceHover: Color(0xFFE0DDF0),
    surfaceSelected: Color(0xFFE6ECFC),
    elevated: Color(0xFFFDFCFF),
    borderSubtle: Color(0xFFD8D6EB),
    borderStrong: Color(0xFFB2AFD4),
    borderSelected: Color(0xFFB1C4F4),
    textPrimary: Color(0xFF161626),
    textSecondary: Color(0xFF474764),
    textMuted: Color(0xFF535370),
    brandPrimary: Color(0xFF1554DF),
    brandPrimaryHover: Color(0xFF1043B8),
    brandText: Color(0xFF1554DF),
    brandSubtle: Color(0xFFE6ECFC),
    brandOnPrimary: Color(0xFFFFFFFF),
    glacierAccent: Color(0xFF0369A1),
    glacierSubtle: Color(0xFFE0F2FE),
    bubbleOutgoing: Color(0xFF1554DF),
    bubbleOutgoingText: Color(0xFFFFFFFF),
    bubbleOutgoingMeta: Color(0xFFDCEBFF),
    bubbleOutgoingRead: Color(0xFFA8EBFF),
    bubbleOutgoingQuoteBg: Color(0xFF1042B5),
    bubbleOutgoingQuoteBorder: Color(0xFF3B74EE),
    bubbleIncoming: Color(0xFFFDFCFF),
    statusOnline: Color(0xFF157347),
    statusWarning: Color(0xFF944406),
    statusWarningSubtle: Color(0xFFFEF3C7),
    statusWarningBorder: Color(0xFFEFC67A),
    statusDanger: Color(0xFFC21C1C),
    statusDangerText: Color(0xFFB31A1A),
    statusDangerSubtle: Color(0xFFFEE2E2),
    statusDangerBorder: Color(0xFFF7A4A4),
    scrim: Color(0x7310101D),
  );

  /// Dark Mode 1 — "Carbon Slate & Cobalt Ink" (`nightBlue`).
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

  /// Dark Mode 2 — "Graphite" (`tintedSlate`): neutral obsidian charcoal.
  static const BriskColors graphite = BriskColors(
    canvas: Color(0xFF111317),
    surface1: Color(0xFF1A1D23),
    surface2: Color(0xFF232730),
    surfaceHover: Color(0xFF2C313C),
    surfaceSelected: Color(0xFF1E2B42),
    elevated: Color(0xFF282D37),
    borderSubtle: Color(0xFF2F3542),
    borderStrong: Color(0xFF454E61),
    borderSelected: Color(0xFF345284),
    textPrimary: Color(0xFFEEF0F4),
    textSecondary: Color(0xFFA6AEBB),
    textMuted: Color(0xFF9BA4B2),
    brandPrimary: Color(0xFF2563EB),
    brandPrimaryHover: Color(0xFF1D4ED8),
    brandText: Color(0xFF6CB0FF),
    brandSubtle: Color(0xFF1D2940),
    brandOnPrimary: Color(0xFFFFFFFF),
    glacierAccent: Color(0xFF56C9FA),
    glacierSubtle: Color(0xFF162C3C),
    bubbleOutgoing: Color(0xFF1D4ED8),
    bubbleOutgoingText: Color(0xFFF5F8FF),
    bubbleOutgoingMeta: Color(0xFFD4E4FF),
    bubbleOutgoingRead: Color(0xFF9CE6FE),
    bubbleOutgoingQuoteBg: Color(0xFF163CA8),
    bubbleOutgoingQuoteBorder: Color(0xFF3B6DE6),
    bubbleIncoming: Color(0xFF232730),
    statusOnline: Color(0xFF2DD46B),
    statusWarning: Color(0xFFF5BE56),
    statusWarningSubtle: Color(0xFF2C2314),
    statusWarningBorder: Color(0xFF57421D),
    statusDanger: Color(0xFFDC2626),
    statusDangerText: Color(0xFFFA8585),
    statusDangerSubtle: Color(0xFF341A1E),
    statusDangerBorder: Color(0xFF662B34),
    scrim: Color(0x99080A0D),
  );

  /// Dark Mode 3 — "Pine Night" (`nightForest`): deep pine & crisp mint-white ink.
  static const BriskColors pineNight = BriskColors(
    canvas: Color(0xFF0B1411),
    surface1: Color(0xFF121F1B),
    surface2: Color(0xFF1A2B25),
    surfaceHover: Color(0xFF22362F),
    surfaceSelected: Color(0xFF172E2A),
    elevated: Color(0xFF1E302A),
    borderSubtle: Color(0xFF253D35),
    borderStrong: Color(0xFF39594E),
    borderSelected: Color(0xFF2D5950),
    textPrimary: Color(0xFFEBF5F0),
    textSecondary: Color(0xFF9DBAB0),
    textMuted: Color(0xFF92B0A6),
    brandPrimary: Color(0xFF2563EB),
    brandPrimaryHover: Color(0xFF1D4ED8),
    brandText: Color(0xFF6CB0FF),
    brandSubtle: Color(0xFF162C2B),
    brandOnPrimary: Color(0xFFFFFFFF),
    glacierAccent: Color(0xFF56C9FA),
    glacierSubtle: Color(0xFF112C33),
    bubbleOutgoing: Color(0xFF1D4ED8),
    bubbleOutgoingText: Color(0xFFF5F8FF),
    bubbleOutgoingMeta: Color(0xFFD4E4FF),
    bubbleOutgoingRead: Color(0xFF9CE6FE),
    bubbleOutgoingQuoteBg: Color(0xFF163CA8),
    bubbleOutgoingQuoteBorder: Color(0xFF3B6DE6),
    bubbleIncoming: Color(0xFF1A2B25),
    statusOnline: Color(0xFF34D399),
    statusWarning: Color(0xFFF6BE58),
    statusWarningSubtle: Color(0xFF292212),
    statusWarningBorder: Color(0xFF53401C),
    statusDanger: Color(0xFFDC2626),
    statusDangerText: Color(0xFFFA8585),
    statusDangerSubtle: Color(0xFF31191D),
    statusDangerBorder: Color(0xFF612B33),
    scrim: Color(0x99060C0A),
  );

  /// Dark Mode 4 — "Espresso" (`nightEspresso`): warm dark umber & warm cream ink.
  static const BriskColors espresso = BriskColors(
    canvas: Color(0xFF141110),
    surface1: Color(0xFF1E1A18),
    surface2: Color(0xFF282220),
    surfaceHover: Color(0xFF332C29),
    surfaceSelected: Color(0xFF252432),
    elevated: Color(0xFF2D2724),
    borderSubtle: Color(0xFF3A322E),
    borderStrong: Color(0xFF544842),
    borderSelected: Color(0xFF3E4A73),
    textPrimary: Color(0xFFF5EFEA),
    textSecondary: Color(0xFFBAAEA5),
    textMuted: Color(0xFFAFA299),
    brandPrimary: Color(0xFF2563EB),
    brandPrimaryHover: Color(0xFF1D4ED8),
    brandText: Color(0xFF78B6FF),
    brandSubtle: Color(0xFF222233),
    brandOnPrimary: Color(0xFFFFFFFF),
    glacierAccent: Color(0xFF5BCEFA),
    glacierSubtle: Color(0xFF1C2935),
    bubbleOutgoing: Color(0xFF1D4ED8),
    bubbleOutgoingText: Color(0xFFF5F8FF),
    bubbleOutgoingMeta: Color(0xFFD4E4FF),
    bubbleOutgoingRead: Color(0xFF9CE6FE),
    bubbleOutgoingQuoteBg: Color(0xFF163CA8),
    bubbleOutgoingQuoteBorder: Color(0xFF3B6DE6),
    bubbleIncoming: Color(0xFF282220),
    statusOnline: Color(0xFF34D399),
    statusWarning: Color(0xFFF6C05E),
    statusWarningSubtle: Color(0xFF2E2313),
    statusWarningBorder: Color(0xFF5A441E),
    statusDanger: Color(0xFFDC2626),
    statusDangerText: Color(0xFFFA8A8A),
    statusDangerSubtle: Color(0xFF361B1E),
    statusDangerBorder: Color(0xFF692D34),
    scrim: Color(0x990A0807),
  );

  static BriskColors forBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  /// Resolves the exact [BriskColors] for any [BriskThemePreset] × [BriskAccent]
  /// combination with WCAG 2.1 AA+ contrast (`>= 4.5:1`) guaranteed across
  /// primary/secondary/muted text, brand buttons/links, and outgoing bubbles.
  static BriskColors forPreset(BriskThemePreset preset, BriskAccent accent) {
    // Preserve exact canonical static instances for default Light & Dark cobalt.
    if (preset == BriskThemePreset.dayCrisp && accent == BriskAccent.azure) {
      return light;
    }
    if (preset == BriskThemePreset.nightBlue && accent == BriskAccent.azure) {
      return dark;
    }

    final base = switch (preset) {
      BriskThemePreset.dayCrisp => light,
      BriskThemePreset.dayClassic => warmPaper,
      BriskThemePreset.daySage => botanicalSage,
      BriskThemePreset.dayLavender => mistIris,
      BriskThemePreset.nightBlue => dark,
      BriskThemePreset.tintedSlate => graphite,
      BriskThemePreset.nightForest => pineNight,
      BriskThemePreset.nightEspresso => espresso,
    };

    final isDark = preset.isDark;
    final spec = _accentTokensFor(accent, isDark: isDark);

    // Subtle tinted selection/container fills anchored to the preset's surface1
    // so textMuted and brandText always keep >= 4.5:1 contrast on selected rows.
    final tintedSelected = Color.lerp(
      base.surface1,
      spec.tintSeed,
      isDark ? 0.16 : 0.10,
    )!;
    final tintedSubtle = Color.lerp(
      base.surface1,
      spec.tintSeed,
      isDark ? 0.15 : 0.11,
    )!;
    final tintedBorder = Color.lerp(
      base.borderSubtle,
      spec.tintSeed,
      isDark ? 0.42 : 0.36,
    )!;

    return base.copyWith(
      surfaceSelected: tintedSelected,
      borderSelected: tintedBorder,
      brandPrimary: spec.primary,
      brandPrimaryHover: spec.hover,
      brandText: spec.text,
      brandSubtle: tintedSubtle,
      brandOnPrimary: const Color(0xFFFFFFFF),
      bubbleOutgoing: spec.outgoing,
      bubbleOutgoingText: isDark
          ? const Color(0xFFF5F8FF)
          : const Color(0xFFFFFFFF),
      bubbleOutgoingMeta: spec.outgoingMeta,
      bubbleOutgoingRead: spec.outgoingRead,
      bubbleOutgoingQuoteBg: spec.quoteBg,
      bubbleOutgoingQuoteBorder: spec.quoteBorder,
    );
  }

  static _AccentTokenSpec _accentTokensFor(
    BriskAccent accent, {
    required bool isDark,
  }) {
    if (!isDark) {
      return switch (accent) {
        BriskAccent.azure => const _AccentTokenSpec(
            primary: Color(0xFF1554DF),
            hover: Color(0xFF1043B8),
            text: Color(0xFF1554DF),
            outgoing: Color(0xFF1554DF),
            outgoingMeta: Color(0xFFDCEBFF),
            outgoingRead: Color(0xFFA8EBFF),
            quoteBg: Color(0xFF1042B5),
            quoteBorder: Color(0xFF3B74EE),
            tintSeed: Color(0xFF1554DF),
          ),
        BriskAccent.ocean => const _AccentTokenSpec(
            primary: Color(0xFF0369A1),
            hover: Color(0xFF075985),
            text: Color(0xFF036396),
            outgoing: Color(0xFF0369A1),
            outgoingMeta: Color(0xFFE0F2FE),
            outgoingRead: Color(0xFFCCF0FE),
            quoteBg: Color(0xFF06527A),
            quoteBorder: Color(0xFF38BDF8),
            tintSeed: Color(0xFF0369A1),
          ),
        BriskAccent.emerald => const _AccentTokenSpec(
            primary: Color(0xFF147044),
            hover: Color(0xFF0F5A36),
            text: Color(0xFF13683F),
            outgoing: Color(0xFF147044),
            outgoingMeta: Color(0xFFDCFCE7),
            outgoingRead: Color(0xFFBBF7D0),
            quoteBg: Color(0xFF0F5735),
            quoteBorder: Color(0xFF34D399),
            tintSeed: Color(0xFF147044),
          ),
        BriskAccent.amber => const _AccentTokenSpec(
            primary: Color(0xFF9C4606),
            hover: Color(0xFF7F3804),
            text: Color(0xFF924006),
            outgoing: Color(0xFF9C4606),
            outgoingMeta: Color(0xFFFEF3C7),
            outgoingRead: Color(0xFFFDE68A),
            quoteBg: Color(0xFF7A3604),
            quoteBorder: Color(0xFFF59E0B),
            tintSeed: Color(0xFF9C4606),
          ),
        BriskAccent.coral => const _AccentTokenSpec(
            primary: Color(0xFFC21C1C),
            hover: Color(0xFFA01616),
            text: Color(0xFFB31A1A),
            outgoing: Color(0xFFBC1B1B),
            outgoingMeta: Color(0xFFFEE2E2),
            outgoingRead: Color(0xFFFFD4D4),
            quoteBg: Color(0xFF951515),
            quoteBorder: Color(0xFFF87171),
            tintSeed: Color(0xFFC21C1C),
          ),
        BriskAccent.indigo => const _AccentTokenSpec(
            primary: Color(0xFF4338CA),
            hover: Color(0xFF3730A3),
            text: Color(0xFF4338CA),
            outgoing: Color(0xFF4338CA),
            outgoingMeta: Color(0xFFE0E7FF),
            outgoingRead: Color(0xFFC7D2FE),
            quoteBg: Color(0xFF342B9E),
            quoteBorder: Color(0xFF818CF8),
            tintSeed: Color(0xFF4338CA),
          ),
      };
    }

    return switch (accent) {
      BriskAccent.azure => const _AccentTokenSpec(
          primary: Color(0xFF2563EB),
          hover: Color(0xFF1D4ED8),
          text: Color(0xFF72B4FF),
          outgoing: Color(0xFF1D4ED8),
          outgoingMeta: Color(0xFFD4E4FF),
          outgoingRead: Color(0xFF9CE6FE),
          quoteBg: Color(0xFF163CA8),
          quoteBorder: Color(0xFF3B6DE6),
          tintSeed: Color(0xFF2563EB),
        ),
      BriskAccent.ocean => const _AccentTokenSpec(
          primary: Color(0xFF0277B5),
          hover: Color(0xFF036296),
          text: Color(0xFF62CCFA),
          outgoing: Color(0xFF0369A1),
          outgoingMeta: Color(0xFFE0F2FE),
          outgoingRead: Color(0xFFCCF0FE),
          quoteBg: Color(0xFF06517A),
          quoteBorder: Color(0xFF38BDF8),
          tintSeed: Color(0xFF0EA5E9),
        ),
      BriskAccent.emerald => const _AccentTokenSpec(
          primary: Color(0xFF157649),
          hover: Color(0xFF11603B),
          text: Color(0xFF56E394),
          outgoing: Color(0xFF146E44),
          outgoingMeta: Color(0xFFDCFCE7),
          outgoingRead: Color(0xFFBBF7D0),
          quoteBg: Color(0xFF0F5634),
          quoteBorder: Color(0xFF34D399),
          tintSeed: Color(0xFF10B981),
        ),
      BriskAccent.amber => const _AccentTokenSpec(
          primary: Color(0xFFA64C07),
          hover: Color(0xFF8A3E05),
          text: Color(0xFFFBC43A),
          outgoing: Color(0xFF9A4506),
          outgoingMeta: Color(0xFFFEF3C7),
          outgoingRead: Color(0xFFFDE68A),
          quoteBg: Color(0xFF7A3504),
          quoteBorder: Color(0xFFF59E0B),
          tintSeed: Color(0xFFD97706),
        ),
      BriskAccent.coral => const _AccentTokenSpec(
          primary: Color(0xFFC81E1E),
          hover: Color(0xFFA81818),
          text: Color(0xFFFC8B8B),
          outgoing: Color(0xFFB91C1C),
          outgoingMeta: Color(0xFFFEE2E2),
          outgoingRead: Color(0xFFFFD4D4),
          quoteBg: Color(0xFF921515),
          quoteBorder: Color(0xFFF87171),
          tintSeed: Color(0xFFEF4444),
        ),
      BriskAccent.indigo => const _AccentTokenSpec(
          primary: Color(0xFF4F46E5),
          hover: Color(0xFF4338CA),
          text: Color(0xFFA8B5FF),
          outgoing: Color(0xFF4338CA),
          outgoingMeta: Color(0xFFE0E7FF),
          outgoingRead: Color(0xFFC7D2FE),
          quoteBg: Color(0xFF342B9E),
          quoteBorder: Color(0xFF818CF8),
          tintSeed: Color(0xFF6366F1),
        ),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is BriskColors &&
        other.canvas == canvas &&
        other.surface1 == surface1 &&
        other.surface2 == surface2 &&
        other.surfaceHover == surfaceHover &&
        other.surfaceSelected == surfaceSelected &&
        other.elevated == elevated &&
        other.borderSubtle == borderSubtle &&
        other.borderStrong == borderStrong &&
        other.borderSelected == borderSelected &&
        other.textPrimary == textPrimary &&
        other.textSecondary == textSecondary &&
        other.textMuted == textMuted &&
        other.brandPrimary == brandPrimary &&
        other.brandPrimaryHover == brandPrimaryHover &&
        other.brandText == brandText &&
        other.brandSubtle == brandSubtle &&
        other.brandOnPrimary == brandOnPrimary &&
        other.glacierAccent == glacierAccent &&
        other.glacierSubtle == glacierSubtle &&
        other.bubbleOutgoing == bubbleOutgoing &&
        other.bubbleOutgoingText == bubbleOutgoingText &&
        other.bubbleOutgoingMeta == bubbleOutgoingMeta &&
        other.bubbleOutgoingRead == bubbleOutgoingRead &&
        other.bubbleOutgoingQuoteBg == bubbleOutgoingQuoteBg &&
        other.bubbleOutgoingQuoteBorder == bubbleOutgoingQuoteBorder &&
        other.bubbleIncoming == bubbleIncoming &&
        other.statusOnline == statusOnline &&
        other.statusWarning == statusWarning &&
        other.statusWarningSubtle == statusWarningSubtle &&
        other.statusWarningBorder == statusWarningBorder &&
        other.statusDanger == statusDanger &&
        other.statusDangerText == statusDangerText &&
        other.statusDangerSubtle == statusDangerSubtle &&
        other.statusDangerBorder == statusDangerBorder &&
        other.scrim == scrim;
  }

  @override
  int get hashCode => Object.hashAll(<Object>[
        canvas,
        surface1,
        surface2,
        surfaceHover,
        surfaceSelected,
        elevated,
        borderSubtle,
        borderStrong,
        borderSelected,
        textPrimary,
        textSecondary,
        textMuted,
        brandPrimary,
        brandPrimaryHover,
        brandText,
        brandSubtle,
        brandOnPrimary,
        glacierAccent,
        glacierSubtle,
        bubbleOutgoing,
        bubbleOutgoingText,
        bubbleOutgoingMeta,
        bubbleOutgoingRead,
        bubbleOutgoingQuoteBg,
        bubbleOutgoingQuoteBorder,
        bubbleIncoming,
        statusOnline,
        statusWarning,
        statusWarningSubtle,
        statusWarningBorder,
        statusDanger,
        statusDangerText,
        statusDangerSubtle,
        statusDangerBorder,
        scrim,
      ]);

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

@immutable
class _AccentTokenSpec {
  const _AccentTokenSpec({
    required this.primary,
    required this.hover,
    required this.text,
    required this.outgoing,
    required this.outgoingMeta,
    required this.outgoingRead,
    required this.quoteBg,
    required this.quoteBorder,
    required this.tintSeed,
  });

  final Color primary;
  final Color hover;
  final Color text;
  final Color outgoing;
  final Color outgoingMeta;
  final Color outgoingRead;
  final Color quoteBg;
  final Color quoteBorder;
  final Color tintSeed;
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

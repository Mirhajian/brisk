import 'package:flutter/material.dart';

import '../ui/design/brisk_tokens.dart';

/// Accent color choices derived from Brisk's palette (zero legacy third-party hexes).
enum BriskAccent {
  azure('Cobalt', Color(0xFF1554DF)),
  ocean('Glacier', Color(0xFF0369A1)),
  emerald('Emerald', Color(0xFF15803D)),
  amber('Amber', Color(0xFFB45309)),
  coral('Crimson', Color(0xFFC81E1E)),
  indigo('Indigo', Color(0xFF4338CA));

  const BriskAccent(this.label, this.color);
  final String label;
  final Color color;
}

/// Curated Brisk theme presets (enum names kept stable for persisted settings).
enum BriskThemePreset {
  nightBlue('Carbon Slate', Brightness.dark),
  tintedSlate('Deep Graphite', Brightness.dark),
  dayClassic('Warm Porcelain', Brightness.light),
  dayCrisp('Porcelain', Brightness.light);

  const BriskThemePreset(this.label, this.brightness);
  final String label;
  final Brightness brightness;
}

/// Legacy compatibility extension kept for untouched Phase 2D screens while
/// sourcing all colors from Brisk's Porcelain / Carbon Slate + Cobalt Ink system.
class BriskPalette extends ThemeExtension<BriskPalette> {
  const BriskPalette({
    required this.sidebarBg,
    required this.headerBg,
    required this.chatBg,
    required this.infoBg,
    required this.surfaceElevated,
    required this.searchFill,
    required this.divider,
    required this.incomingBubble,
    required this.incomingBorder,
    required this.outgoingBubbleTop,
    required this.outgoingBubbleBottom,
    required this.outgoingText,
    required this.outgoingMeta,
    required this.selectedChat,
    required this.hoverChat,
    required this.codeBg,
    required this.mutedText,
    required this.datePillBg,
    required this.datePillText,
    required this.accent,
  });

  final Color sidebarBg;
  final Color headerBg;
  final Color chatBg;
  final Color infoBg;
  final Color surfaceElevated;
  final Color searchFill;
  final Color divider;
  final Color incomingBubble;
  final Color incomingBorder;
  final Color outgoingBubbleTop;
  final Color outgoingBubbleBottom;
  final Color outgoingText;
  final Color outgoingMeta;
  final Color selectedChat;
  final Color hoverChat;
  final Color codeBg;
  final Color mutedText;
  final Color datePillBg;
  final Color datePillText;
  final Color accent;

  Color get outgoingBubble => outgoingBubbleBottom;

  static BriskPalette forPreset(BriskThemePreset preset, Color accent) {
    final c = preset.brightness == Brightness.dark
        ? BriskColors.dark
        : BriskColors.light;

    return switch (preset) {
      BriskThemePreset.nightBlue => BriskPalette(
          sidebarBg: c.surface1,
          headerBg: c.surface1,
          chatBg: c.canvas,
          infoBg: c.surface1,
          surfaceElevated: c.elevated,
          searchFill: c.surface2,
          divider: c.borderSubtle,
          incomingBubble: c.bubbleIncoming,
          incomingBorder: c.borderSubtle,
          outgoingBubbleTop: c.bubbleOutgoing,
          outgoingBubbleBottom: c.bubbleOutgoing,
          outgoingText: c.bubbleOutgoingText,
          outgoingMeta: c.bubbleOutgoingMeta,
          selectedChat: c.surfaceSelected,
          hoverChat: c.surfaceHover,
          codeBg: c.canvas,
          mutedText: c.textMuted,
          datePillBg: c.surface2,
          datePillText: c.textSecondary,
          accent: c.brandPrimary,
        ),
      BriskThemePreset.tintedSlate => BriskPalette(
          sidebarBg: const Color(0xFF161A22),
          headerBg: const Color(0xFF161A22),
          chatBg: const Color(0xFF0F131A),
          infoBg: const Color(0xFF161A22),
          surfaceElevated: const Color(0xFF232938),
          searchFill: const Color(0xFF1E2431),
          divider: const Color(0xFF293244),
          incomingBubble: const Color(0xFF1E2431),
          incomingBorder: const Color(0xFF2B3548),
          outgoingBubbleTop: c.bubbleOutgoing,
          outgoingBubbleBottom: c.bubbleOutgoing,
          outgoingText: c.bubbleOutgoingText,
          outgoingMeta: c.bubbleOutgoingMeta,
          selectedChat: c.surfaceSelected,
          hoverChat: const Color(0xFF252D3D),
          codeBg: const Color(0xFF0F131A),
          mutedText: c.textMuted,
          datePillBg: const Color(0xFF1E2431),
          datePillText: c.textSecondary,
          accent: c.brandPrimary,
        ),
      BriskThemePreset.dayClassic => BriskPalette(
          sidebarBg: c.surface1,
          headerBg: c.surface1,
          chatBg: const Color(0xFFF2F4F7),
          infoBg: c.surface1,
          surfaceElevated: c.elevated,
          searchFill: const Color(0xFFE9EEF4),
          divider: c.borderSubtle,
          incomingBubble: c.bubbleIncoming,
          incomingBorder: c.borderSubtle,
          outgoingBubbleTop: c.bubbleOutgoing,
          outgoingBubbleBottom: c.bubbleOutgoing,
          outgoingText: c.bubbleOutgoingText,
          outgoingMeta: c.bubbleOutgoingMeta,
          selectedChat: c.surfaceSelected,
          hoverChat: c.surfaceHover,
          codeBg: c.surface2,
          mutedText: c.textMuted,
          datePillBg: c.surface2,
          datePillText: c.textSecondary,
          accent: accent,
        ),
      BriskThemePreset.dayCrisp => BriskPalette(
          sidebarBg: c.surface1,
          headerBg: c.surface1,
          chatBg: c.canvas,
          infoBg: c.surface1,
          surfaceElevated: c.elevated,
          searchFill: c.surface2,
          divider: c.borderSubtle,
          incomingBubble: c.bubbleIncoming,
          incomingBorder: c.borderSubtle,
          outgoingBubbleTop: c.bubbleOutgoing,
          outgoingBubbleBottom: c.bubbleOutgoing,
          outgoingText: c.bubbleOutgoingText,
          outgoingMeta: c.bubbleOutgoingMeta,
          selectedChat: c.surfaceSelected,
          hoverChat: c.surfaceHover,
          codeBg: c.surface2,
          mutedText: c.textMuted,
          datePillBg: c.surface2,
          datePillText: c.textSecondary,
          accent: accent,
        ),
    };
  }

  static BriskPalette dark(Color accent) =>
      forPreset(BriskThemePreset.nightBlue, accent);
  static BriskPalette light(Color accent) =>
      forPreset(BriskThemePreset.dayCrisp, accent);

  @override
  BriskPalette copyWith({
    Color? sidebarBg,
    Color? headerBg,
    Color? chatBg,
    Color? infoBg,
    Color? surfaceElevated,
    Color? searchFill,
    Color? divider,
    Color? incomingBubble,
    Color? incomingBorder,
    Color? outgoingBubbleTop,
    Color? outgoingBubbleBottom,
    Color? outgoingText,
    Color? outgoingMeta,
    Color? selectedChat,
    Color? hoverChat,
    Color? codeBg,
    Color? mutedText,
    Color? datePillBg,
    Color? datePillText,
    Color? accent,
  }) =>
      BriskPalette(
        sidebarBg: sidebarBg ?? this.sidebarBg,
        headerBg: headerBg ?? this.headerBg,
        chatBg: chatBg ?? this.chatBg,
        infoBg: infoBg ?? this.infoBg,
        surfaceElevated: surfaceElevated ?? this.surfaceElevated,
        searchFill: searchFill ?? this.searchFill,
        divider: divider ?? this.divider,
        incomingBubble: incomingBubble ?? this.incomingBubble,
        incomingBorder: incomingBorder ?? this.incomingBorder,
        outgoingBubbleTop: outgoingBubbleTop ?? this.outgoingBubbleTop,
        outgoingBubbleBottom: outgoingBubbleBottom ?? this.outgoingBubbleBottom,
        outgoingText: outgoingText ?? this.outgoingText,
        outgoingMeta: outgoingMeta ?? this.outgoingMeta,
        selectedChat: selectedChat ?? this.selectedChat,
        hoverChat: hoverChat ?? this.hoverChat,
        codeBg: codeBg ?? this.codeBg,
        mutedText: mutedText ?? this.mutedText,
        datePillBg: datePillBg ?? this.datePillBg,
        datePillText: datePillText ?? this.datePillText,
        accent: accent ?? this.accent,
      );

  @override
  BriskPalette lerp(ThemeExtension<BriskPalette>? other, double t) {
    if (other is! BriskPalette) return this;
    return BriskPalette(
      sidebarBg: Color.lerp(sidebarBg, other.sidebarBg, t)!,
      headerBg: Color.lerp(headerBg, other.headerBg, t)!,
      chatBg: Color.lerp(chatBg, other.chatBg, t)!,
      infoBg: Color.lerp(infoBg, other.infoBg, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      searchFill: Color.lerp(searchFill, other.searchFill, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      incomingBubble: Color.lerp(incomingBubble, other.incomingBubble, t)!,
      incomingBorder: Color.lerp(incomingBorder, other.incomingBorder, t)!,
      outgoingBubbleTop:
          Color.lerp(outgoingBubbleTop, other.outgoingBubbleTop, t)!,
      outgoingBubbleBottom:
          Color.lerp(outgoingBubbleBottom, other.outgoingBubbleBottom, t)!,
      outgoingText: Color.lerp(outgoingText, other.outgoingText, t)!,
      outgoingMeta: Color.lerp(outgoingMeta, other.outgoingMeta, t)!,
      selectedChat: Color.lerp(selectedChat, other.selectedChat, t)!,
      hoverChat: Color.lerp(hoverChat, other.hoverChat, t)!,
      codeBg: Color.lerp(codeBg, other.codeBg, t)!,
      mutedText: Color.lerp(mutedText, other.mutedText, t)!,
      datePillBg: Color.lerp(datePillBg, other.datePillBg, t)!,
      datePillText: Color.lerp(datePillText, other.datePillText, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
    );
  }
}

class BriskTheme {
  BriskTheme._();

  static ThemeData build(
    Brightness brightness,
    BriskAccent accent, {
    BriskThemePreset? preset,
  }) {
    final resolvedPreset = preset ??
        (brightness == Brightness.dark
            ? BriskThemePreset.nightBlue
            : BriskThemePreset.dayCrisp);
    final isDark = resolvedPreset.brightness == Brightness.dark;
    final briskColors = isDark ? BriskColors.dark : BriskColors.light;
    final palette = BriskPalette.forPreset(resolvedPreset, accent.color);

    final scheme = ColorScheme(
      brightness: resolvedPreset.brightness,
      primary: briskColors.brandPrimary,
      onPrimary: briskColors.brandOnPrimary,
      primaryContainer: briskColors.brandSubtle,
      onPrimaryContainer: briskColors.brandText,
      secondary: briskColors.glacierAccent,
      onSecondary: isDark ? briskColors.canvas : briskColors.brandOnPrimary,
      secondaryContainer: briskColors.glacierSubtle,
      onSecondaryContainer: briskColors.glacierAccent,
      error: briskColors.statusDanger,
      onError: briskColors.brandOnPrimary,
      errorContainer: briskColors.statusDangerSubtle,
      onErrorContainer: briskColors.statusDangerText,
      surface: briskColors.surface1,
      onSurface: briskColors.textPrimary,
      surfaceContainerHighest: briskColors.surface2,
      onSurfaceVariant: briskColors.textSecondary,
      outline: briskColors.borderStrong,
      outlineVariant: briskColors.borderSubtle,
      shadow: isDark ? const Color(0xFF04070C) : const Color(0xFF0F172A),
      scrim: briskColors.scrim,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: resolvedPreset.brightness,
      colorScheme: scheme,
      fontFamily: BriskType.fontFamily,
      scaffoldBackgroundColor: briskColors.canvas,
      canvasColor: briskColors.canvas,
      dividerColor: briskColors.borderSubtle,
      dividerTheme: DividerThemeData(
        color: briskColors.borderSubtle,
        thickness: 1.0,
        space: 1.0,
      ),
      iconTheme: IconThemeData(
        color: briskColors.textSecondary,
        size: 20,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: briskColors.brandPrimary,
        selectionColor: briskColors.surfaceSelected,
        selectionHandleColor: briskColors.brandPrimary,
      ),
      extensions: <ThemeExtension<dynamic>>[briskColors, palette],
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: briskColors.surface2,
        hintStyle: BriskType.bodyCompact(color: briskColors.textMuted),
        border: OutlineInputBorder(
          borderRadius: BriskRadius.md,
          borderSide: BorderSide(color: briskColors.borderSubtle, width: 1.0),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BriskRadius.md,
          borderSide: BorderSide(color: briskColors.borderSubtle, width: 1.0),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BriskRadius.md,
          borderSide: BorderSide(color: briskColors.brandPrimary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BriskRadius.md,
          borderSide: BorderSide(color: briskColors.statusDanger, width: 1.2),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BriskRadius.md,
          borderSide: BorderSide(color: briskColors.statusDanger, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: BriskSpacing.sp12,
          vertical: BriskSpacing.sp12,
        ),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 450),
        decoration: BoxDecoration(
          color: briskColors.elevated,
          borderRadius: BriskRadius.sm,
          boxShadow: BriskElevation.floating(resolvedPreset.brightness),
        ),
        textStyle: BriskType.caption(color: briskColors.textPrimary),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: briskColors.elevated,
        elevation: 8,
        shadowColor: isDark
            ? const Color(0x7004070C)
            : const Color(0x1F0F172A),
        shape: const RoundedRectangleBorder(
          borderRadius: BriskRadius.md,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: briskColors.elevated,
        elevation: 12,
        shadowColor: isDark
            ? const Color(0x7004070C)
            : const Color(0x1F0F172A),
        shape: const RoundedRectangleBorder(
          borderRadius: BriskRadius.lg,
        ),
      ),
    );
  }
}

extension BriskPaletteContext on BuildContext {
  BriskPalette get palette => Theme.of(this).extension<BriskPalette>()!;
}

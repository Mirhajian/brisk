import 'package:flutter/material.dart';

enum BriskAccent {
  azure('Azure', Color(0xFF2EA6FF)),
  ocean('Ocean', Color(0xFF3390EC)),
  emerald('Emerald', Color(0xFF2EA67D)),
  amber('Amber', Color(0xFFE59738)),
  coral('Coral', Color(0xFFE0626E)),
  indigo('Indigo', Color(0xFF6B7FF2));

  const BriskAccent(this.label, this.color);
  final String label;
  final Color color;
}

/// Curated macOS-native inspired color themes for Brisk (original tokens).
enum BriskThemePreset {
  nightBlue('Night Blue', Brightness.dark),
  tintedSlate('Tinted Slate', Brightness.dark),
  dayClassic('Classic Day', Brightness.light),
  dayCrisp('Crisp Day', Brightness.light);

  const BriskThemePreset(this.label, this.brightness);
  final String label;
  final Brightness brightness;
}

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
    return switch (preset) {
      BriskThemePreset.nightBlue => BriskPalette(
          sidebarBg: const Color(0xFF17212B),
          headerBg: const Color(0xFF17212B),
          chatBg: const Color(0xFF0E1621),
          infoBg: const Color(0xFF17212B),
          surfaceElevated: const Color(0xFF1F2D3B),
          searchFill: const Color(0xFF242F3D),
          divider: const Color(0xFF101921),
          incomingBubble: const Color(0xFF182533),
          incomingBorder: const Color(0x14FFFFFF),
          outgoingBubbleTop: Color.alphaBlend(accent.withValues(alpha: 0.36), const Color(0xFF2B5278)),
          outgoingBubbleBottom: Color.alphaBlend(accent.withValues(alpha: 0.24), const Color(0xFF25486A)),
          outgoingText: const Color(0xFFFFFFFF),
          outgoingMeta: const Color(0xC2D5E7F8),
          selectedChat: Color.alphaBlend(accent.withValues(alpha: 0.26), const Color(0xFF1D2C3D)),
          hoverChat: const Color(0x0DFFFFFF),
          codeBg: const Color(0xFF0B131B),
          mutedText: const Color(0xFF7D93A8),
          datePillBg: const Color(0xB8182533),
          datePillText: const Color(0xFFD5E1EC),
          accent: accent,
        ),
      BriskThemePreset.tintedSlate => BriskPalette(
          sidebarBg: const Color(0xFF23252D),
          headerBg: const Color(0xFF23252D),
          chatBg: const Color(0xFF191B22),
          infoBg: const Color(0xFF23252D),
          surfaceElevated: const Color(0xFF2E313B),
          searchFill: const Color(0xFF323540),
          divider: const Color(0xFF343844),
          incomingBubble: const Color(0xFF2D303A),
          incomingBorder: const Color(0x14FFFFFF),
          outgoingBubbleTop: Color.alphaBlend(accent.withValues(alpha: 0.52), const Color(0xFF202530)),
          outgoingBubbleBottom: Color.alphaBlend(accent.withValues(alpha: 0.40), const Color(0xFF1C2029)),
          outgoingText: const Color(0xFFF5F6FA),
          outgoingMeta: const Color(0xB8E0E4EE),
          selectedChat: Color.alphaBlend(accent.withValues(alpha: 0.24), const Color(0xFF23252D)),
          hoverChat: const Color(0x0EFFFFFF),
          codeBg: const Color(0xFF15171D),
          mutedText: const Color(0xFF9198A8),
          datePillBg: const Color(0xBF282B35),
          datePillText: const Color(0xFFDCE0E8),
          accent: accent,
        ),
      BriskThemePreset.dayClassic => BriskPalette(
          sidebarBg: const Color(0xFFFFFFFF),
          headerBg: const Color(0xFFFFFFFF),
          chatBg: const Color(0xFFDDE7DF),
          infoBg: const Color(0xFFFFFFFF),
          surfaceElevated: const Color(0xFFF6F8FA),
          searchFill: const Color(0xFFF1F3F5),
          divider: const Color(0xFFE6EAEE),
          incomingBubble: const Color(0xFFFFFFFF),
          incomingBorder: const Color(0x14000000),
          outgoingBubbleTop: const Color(0xFFECFCE0),
          outgoingBubbleBottom: const Color(0xFFE0F7D2),
          outgoingText: const Color(0xFF11181C),
          outgoingMeta: const Color(0xFF5A7F54),
          selectedChat: Color.alphaBlend(accent.withValues(alpha: 0.14), const Color(0xFFFFFFFF)),
          hoverChat: const Color(0x08000000),
          codeBg: const Color(0xFFF2F5F7),
          mutedText: const Color(0xFF707C88),
          datePillBg: const Color(0xC83A5240),
          datePillText: const Color(0xFFFFFFFF),
          accent: accent,
        ),
      BriskThemePreset.dayCrisp => BriskPalette(
          sidebarBg: const Color(0xFFFFFFFF),
          headerBg: const Color(0xFFFCFDFF),
          chatBg: const Color(0xFFE9EFF5),
          infoBg: const Color(0xFFFFFFFF),
          surfaceElevated: const Color(0xFFF4F7FA),
          searchFill: const Color(0xFFF0F3F7),
          divider: const Color(0xFFE4E9EF),
          incomingBubble: const Color(0xFFFFFFFF),
          incomingBorder: const Color(0x12000000),
          outgoingBubbleTop: Color.alphaBlend(accent.withValues(alpha: 0.90), const Color(0xFFFFFFFF)),
          outgoingBubbleBottom: Color.alphaBlend(accent.withValues(alpha: 0.98), const Color(0xFF1D4E89)),
          outgoingText: const Color(0xFFFFFFFF),
          outgoingMeta: const Color(0xD6FFFFFF),
          selectedChat: Color.alphaBlend(accent.withValues(alpha: 0.14), const Color(0xFFFFFFFF)),
          hoverChat: const Color(0x08000000),
          codeBg: const Color(0xFFF2F5F9),
          mutedText: const Color(0xFF707E8C),
          datePillBg: const Color(0xBD3E566E),
          datePillText: const Color(0xFFFFFFFF),
          accent: accent,
        ),
    };
  }

  static BriskPalette dark(Color accent) => forPreset(BriskThemePreset.nightBlue, accent);
  static BriskPalette light(Color accent) => forPreset(BriskThemePreset.dayCrisp, accent);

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
      outgoingBubbleTop: Color.lerp(outgoingBubbleTop, other.outgoingBubbleTop, t)!,
      outgoingBubbleBottom: Color.lerp(outgoingBubbleBottom, other.outgoingBubbleBottom, t)!,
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

  static ThemeData build(Brightness brightness, BriskAccent accent, {BriskThemePreset? preset}) {
    final resolvedPreset = preset ??
        (brightness == Brightness.dark ? BriskThemePreset.nightBlue : BriskThemePreset.dayCrisp);
    final palette = BriskPalette.forPreset(resolvedPreset, accent.color);
    final scheme = ColorScheme.fromSeed(
      seedColor: accent.color,
      brightness: resolvedPreset.brightness,
      surface: palette.sidebarBg,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: resolvedPreset.brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: palette.chatBg,
      dividerColor: palette.divider,
      extensions: [palette],
      fontFamilyFallback: const ['Vazirmatn', '.AppleSystemUIFont', 'SF Pro Text', 'Helvetica Neue', 'Arial'],
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.searchFill,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: palette.accent.withValues(alpha: 0.55), width: 1.2),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 450),
        decoration: BoxDecoration(
          color: palette.surfaceElevated,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: palette.divider),
        ),
        textStyle: TextStyle(
          fontSize: 11,
          color: resolvedPreset.brightness == Brightness.dark ? Colors.white : const Color(0xFF1A1F24),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.surfaceElevated,
        elevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: palette.divider),
        ),
      ),
    );
  }
}

extension BriskPaletteContext on BuildContext {
  BriskPalette get palette => Theme.of(this).extension<BriskPalette>()!;
}

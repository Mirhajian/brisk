import 'dart:collection' show LinkedHashMap;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'brisk_tokens.dart';

/// Canonical avatar initials & deterministic color helper shared across
/// Chat List, Chat Header, Group Bubbles, and Profile (`DESIGN.md` Section 6).
abstract final class BriskAvatarHelper {
  static final RegExp _stripNonLetter = RegExp(
    r'[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFE00-\uFE0F\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2300}-\u{23FF}\u{2B00}-\u{2BFF}]',
    unicode: true,
  );
  static final RegExp _rtlLetter =
      RegExp(r'[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]');

  /// Curated 8-color soft-tonal Light palette (pairs with deep high-contrast ink).
  static const List<Color> _lightTones = <Color>[
    Color(0xFFDCE8FE), // Cobalt mist
    Color(0xFFD4EEFC), // Glacier sky
    Color(0xFFD7F2E3), // Sage leaf
    Color(0xFFE6E0FE), // Soft indigo
    Color(0xFFFDECC8), // Warm ochre
    Color(0xFFFBE1EA), // Soft rose
    Color(0xFFD3F1EC), // Calm teal
    Color(0xFFE3E8F1), // Porcelain slate
  ];

  /// Matching deep ink foregrounds for [_lightTones] (all >= 5.5:1 WCAG AA).
  static const List<Color> _lightInks = <Color>[
    Color(0xFF1246B8),
    Color(0xFF035A8C),
    Color(0xFF146C35),
    Color(0xFF4F21B0),
    Color(0xFF8A4206),
    Color(0xFFA61B52),
    Color(0xFF0E645D),
    Color(0xFF2D3A4F),
  ];

  /// Curated 8-color slate-calibrated Dark palette (pairs with `#ECF1F8` >= 7:1).
  static const List<Color> _darkTones = <Color>[
    Color(0xFF1E3A6E), // Deep cobalt
    Color(0xFF153E5C), // Deep glacier
    Color(0xFF164333), // Deep sage
    Color(0xFF2D2E68), // Deep indigo
    Color(0xFF4A3519), // Deep amber
    Color(0xFF4A2444), // Deep plum
    Color(0xFF154448), // Deep teal
    Color(0xFF2A3548), // Carbon slate
  ];

  /// Extracts clean avatar initials matching `RoomSummary.initials`:
  /// - Strips emojis, dingbats, variation selectors, ZWJ, and BiDi format chars.
  /// - Returns **1 single letter** for Persian/Arabic names (e.g. `"مریم 🌿"` -> `"م"`).
  /// - Returns 1–2 uppercase letters for Latin names (e.g. `"Sara Ahmadi"` -> `"SA"`, `"Nadia ⚡"` -> `"N"`).
  /// - Returns `"?"` if empty.
  static String initialsFor(String rawName) {
    final cleaned = rawName.replaceAll(_stripNonLetter, ' ').trim();
    if (cleaned.isEmpty) return '?';
    final words = cleaned
        .split(RegExp(r'\s+'))
        .map((w) => w.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), ''))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return '?';
    final firstChar = String.fromCharCode(words.first.runes.first);
    if (_rtlLetter.hasMatch(firstChar)) {
      return firstChar;
    }
    if (words.length >= 2) {
      final secondChar = String.fromCharCode(words[1].runes.first);
      return '$firstChar$secondChar'.toUpperCase();
    }
    return firstChar.toUpperCase();
  }

  static int _indexFor(String seed) {
    final hash = seed.codeUnits
        .fold<int>(0, (acc, ch) => (acc * 37 + ch) & 0x7fffffff);
    return hash % _lightTones.length;
  }

  /// Deterministic canonical avatar fill color for [seed] across all surfaces.
  static Color toneFor(String seed, BriskColors c) {
    final idx = _indexFor(seed);
    return c.isDark ? _darkTones[idx] : _lightTones[idx];
  }

  /// High-contrast foreground color paired with [bg] (harmonious deep ink for
  /// Light soft-tonal avatars, crisp off-white for Dark slate avatars).
  static Color foregroundFor(Color bg, BriskColors c) {
    if (!c.isDark) {
      final lightIdx = _lightTones.indexOf(bg);
      if (lightIdx >= 0) return _lightInks[lightIdx];
    }
    return bg.computeLuminance() > 0.50 ? c.textPrimary : c.brandOnPrimary;
  }
}

/// Solid tonal circular avatar with optional image bytes/async loader and an
/// honest online indicator dot (solid fill + cutout ring, zero glow/pulse).
///
/// Backward-compatible with existing call sites across Brisk while honoring
/// `DESIGN.md` (zero decorative gradients, `letterSpacing: 0.0` for Persian
/// initials, RTL-aware status dot placement, and full `Semantics`).
class BriskAvatar extends StatefulWidget {
  const BriskAvatar({
    super.key,
    this.initials = '',
    this.color,
    this.size = 40,
    this.child,
    this.showStatusDot = false,
    this.isOnline,
    this.statusDotColor,
    this.statusRingColor,
    this.fontSize,
    this.borderColor,
    this.imageBytes,
    this.imageLoader,
    this.imageKey,
    this.semanticsLabel,
  });

  final String initials;
  final Color? color;
  final double size;
  final Widget? child;
  final bool showStatusDot;

  /// Semantic alias for [showStatusDot]; if provided, takes precedence.
  final bool? isOnline;
  final Color? statusDotColor;
  final Color? statusRingColor;
  final double? fontSize;
  final Color? borderColor;
  final Uint8List? imageBytes;
  final Future<Uint8List?> Function()? imageLoader;
  final String? imageKey;
  final String? semanticsLabel;

  @override
  State<BriskAvatar> createState() => _BriskAvatarState();
}

class _BriskAvatarState extends State<BriskAvatar> {
  static const int _maxMemoryImageCache = 256;
  static final LinkedHashMap<String, MemoryImage> _keyedImageCache =
      LinkedHashMap<String, MemoryImage>();

  static MemoryImage _obtainMemoryImage(String? key, Uint8List bytes) {
    if (key != null && key.isNotEmpty) {
      final existing = _keyedImageCache.remove(key);
      if (existing != null && identical(existing.bytes, bytes)) {
        _keyedImageCache[key] = existing;
        return existing;
      }
      final created = MemoryImage(bytes);
      if (_keyedImageCache.length >= _maxMemoryImageCache) {
        _keyedImageCache.remove(_keyedImageCache.keys.first);
      }
      _keyedImageCache[key] = created;
      return created;
    }
    return MemoryImage(bytes);
  }

  Uint8List? _loadedBytes;
  bool _isLoading = false;
  int _loadGeneration = 0;
  Uint8List? _cachedProviderBytes;
  String? _cachedProviderKey;
  int? _cachedProviderCachePx;
  ImageProvider? _cachedProvider;

  bool get _hasDirectBytes =>
      widget.imageBytes != null && widget.imageBytes!.isNotEmpty;

  ImageProvider _resolveImageProvider(Uint8List bytes, int cachePx) {
    if (identical(_cachedProviderBytes, bytes) &&
        _cachedProviderKey == widget.imageKey &&
        _cachedProviderCachePx == cachePx &&
        _cachedProvider != null) {
      return _cachedProvider!;
    }
    final memImage = _obtainMemoryImage(widget.imageKey, bytes);
    final provider = ResizeImage.resizeIfNeeded(cachePx, cachePx, memImage);
    _cachedProviderBytes = bytes;
    _cachedProviderKey = widget.imageKey;
    _cachedProviderCachePx = cachePx;
    _cachedProvider = provider;
    return provider;
  }

  @override
  void initState() {
    super.initState();
    if (!_hasDirectBytes && widget.imageLoader != null) {
      _startLoad();
    }
  }

  @override
  void didUpdateWidget(BriskAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (_hasDirectBytes) {
      if (_isLoading || _loadedBytes != null) {
        _loadGeneration++;
        _isLoading = false;
        _loadedBytes = null;
      }
      return;
    }

    if (widget.imageLoader == null) {
      if (_isLoading || _loadedBytes != null) {
        _loadGeneration++;
        _isLoading = false;
        _loadedBytes = null;
      }
      return;
    }

    if (widget.imageKey != null) {
      final keyChanged = oldWidget.imageKey != widget.imageKey;
      final hadDirectBytes =
          oldWidget.imageBytes != null && oldWidget.imageBytes!.isNotEmpty;
      final loaderNewlyAttached = oldWidget.imageLoader == null;
      if (keyChanged ||
          (hadDirectBytes && _loadedBytes == null && !_isLoading) ||
          loaderNewlyAttached) {
        _loadedBytes = null;
        _startLoad();
      }
      return;
    }

    final becameAvailable = oldWidget.imageLoader == null ||
        (oldWidget.imageBytes != null && oldWidget.imageBytes!.isNotEmpty);
    final identityChanged =
        oldWidget.initials != widget.initials || oldWidget.color != widget.color;

    if (becameAvailable || identityChanged) {
      _loadedBytes = null;
      _startLoad();
    }
  }

  void _startLoad() {
    final loader = widget.imageLoader;
    if (loader == null) return;

    final generation = ++_loadGeneration;
    _isLoading = true;

    loader().then((bytes) {
      if (!mounted || generation != _loadGeneration) return;
      final valid = bytes != null && bytes.isNotEmpty ? bytes : null;
      _isLoading = false;
      if (identical(valid, _loadedBytes)) return;
      setState(() {
        _loadedBytes = valid;
      });
    }).catchError((_) {
      if (!mounted || generation != _loadGeneration) return;
      _isLoading = false;
      if (_loadedBytes == null) return;
      setState(() {
        _loadedBytes = null;
      });
    });
  }

  @override
  void dispose() {
    _loadGeneration++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final size = widget.size;
    final fillColor = widget.color ?? c.brandPrimary;
    final resolvedFontSize = widget.fontSize ?? (size * 0.36).clamp(11.0, 28.0);
    final showOnline = widget.isOnline ?? widget.showStatusDot;
    final dotSize = (size * 0.25).clamp(8.0, 12.0);
    final ringWidth = 2.0;
    final ringColor = widget.statusRingColor ?? c.surface1;
    final dotColor = widget.statusDotColor ?? c.statusOnline;

    final effectiveBytes = _hasDirectBytes ? widget.imageBytes : _loadedBytes;
    final hasImage = effectiveBytes != null && effectiveBytes.isNotEmpty;

    Widget buildFallback() => Center(
          child: widget.child ??
              Text(
                widget.initials,
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: TextStyle(
                  fontFamily: BriskType.fontFamily,
                  color: BriskAvatarHelper.foregroundFor(fillColor, c),
                  fontSize: resolvedFontSize,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.0,
                  height: 1.0,
                ),
              ),
        );

    Widget content;
    if (hasImage) {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final cachePx = (size * dpr).round().clamp(32, 256);
      content = ClipOval(
        child: Image(
          image: _resolveImageProvider(effectiveBytes, cachePx),
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => buildFallback(),
        ),
      );
    } else {
      content = buildFallback();
    }

    final circle = DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: fillColor,
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: widget.borderColor ?? c.borderSubtle,
            width: 1.0,
          ),
        ),
        child: SizedBox(
          width: size,
          height: size,
          child: content,
        ),
      ),
    );

    Widget result = circle;
    if (showOnline) {
      result = SizedBox(
        width: size,
        height: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            circle,
            PositionedDirectional(
              end: -0.5,
              bottom: -0.5,
              child: Container(
                width: dotSize + ringWidth * 2,
                height: dotSize + ringWidth * 2,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: ringColor,
                ),
                alignment: Alignment.center,
                child: Container(
                  width: dotSize,
                  height: dotSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: dotColor,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (widget.semanticsLabel != null) {
      return Semantics(
        label: widget.semanticsLabel,
        image: hasImage,
        excludeSemantics: true,
        child: result,
      );
    }
    return ExcludeSemantics(child: result);
  }
}

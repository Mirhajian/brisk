import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../design/design_system.dart';

/// Solid high-contrast circular upload progress indicator with an optional
/// cancel button (zero blur, zero glow, zero perpetual spin loops).
class BriskUploadProgressRing extends StatefulWidget {
  const BriskUploadProgressRing({
    super.key,
    this.progress,
    this.size = 44,
    this.onCancel,
    this.animate = true,
  });

  final double? progress;
  final double size;
  final VoidCallback? onCancel;
  final bool animate;

  @override
  State<BriskUploadProgressRing> createState() =>
      _BriskUploadProgressRingState();
}

class _BriskUploadProgressRingState extends State<BriskUploadProgressRing> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final size = widget.size;
    final clampedProgress = widget.progress?.clamp(0.0, 1.0);
    final strokeWidth = (size * 0.068).clamp(2.2, 3.6);
    final iconSize = (size * 0.43).clamp(14.0, 24.0);
    final isCancellable = widget.onCancel != null;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final effectiveAnimate = widget.animate && !reducedMotion;

    final pct = clampedProgress != null
        ? BriskDigits.localize(
            '${(clampedProgress * 100).round()}',
            isPersian: isRtl,
          )
        : null;
    final semanticLabel = pct != null
        ? (isCancellable
            ? (isRtl ? 'لغو بارگذاری، $pct درصد' : 'Cancel upload, $pct percent')
            : (isRtl ? 'در حال بارگذاری، $pct درصد' : 'Uploading, $pct percent'))
        : (isCancellable
            ? (isRtl ? 'لغو بارگذاری' : 'Cancel upload')
            : (isRtl ? 'در حال بارگذاری' : 'Uploading'));

    return MouseRegion(
      cursor: isCancellable ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: isCancellable ? (_) => setState(() => _hovered = true) : null,
      onExit: isCancellable ? (_) => setState(() => _hovered = false) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onCancel,
        child: Semantics(
          button: isCancellable,
          label: semanticLabel,
          child: SizedBox(
            width: size,
            height: size,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _hovered
                    ? const Color(0xE00B0F15)
                    : c.mediaTimestampPill,
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: Padding(
                      padding: EdgeInsets.all(strokeWidth * 0.9),
                      child: clampedProgress == null
                          ? CustomPaint(
                              painter: _UploadProgressRingPainter(
                                progress: null,
                                rotation: 0,
                                strokeWidth: strokeWidth,
                              ),
                            )
                          : TweenAnimationBuilder<double>(
                              tween: Tween<double>(end: clampedProgress),
                              duration: effectiveAnimate
                                  ? const Duration(milliseconds: 180)
                                  : Duration.zero,
                              curve: Curves.easeOutCubic,
                              builder: (_, value, _) => CustomPaint(
                                painter: _UploadProgressRingPainter(
                                  progress: value,
                                  rotation: 0,
                                  strokeWidth: strokeWidth,
                                ),
                              ),
                            ),
                    ),
                  ),
                  Icon(
                    isCancellable ? LucideIcons.x : LucideIcons.arrowUp,
                    key: ValueKey(isCancellable),
                    color: Colors.white,
                    size: iconSize,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UploadProgressRingPainter extends CustomPainter {
  const _UploadProgressRingPainter({
    required this.progress,
    required this.rotation,
    required this.strokeWidth,
  });

  final double? progress;
  final double rotation;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    if (radius <= 0) return;

    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.18)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    final arcPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final rect = Rect.fromCircle(center: center, radius: radius);
    final p = progress;
    if (p == null) {
      final startAngle = -math.pi / 2 + rotation;
      const sweepAngle = math.pi * 0.72;
      canvas.drawArc(rect, startAngle, sweepAngle, false, arcPaint);
    } else {
      final clamped = p.clamp(0.0, 1.0);
      final sweepAngle = math.max(0.05, clamped) * 2 * math.pi;
      canvas.drawArc(rect, -math.pi / 2, sweepAngle, false, arcPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _UploadProgressRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.rotation != rotation ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// Data descriptor for one tile inside a [MediaAlbumGrid].
class MediaAlbumTile {
  const MediaAlbumTile({
    required this.id,
    this.mediaSourceJson,
    this.mediaLoader,
    this.bytes,
    this.localPath,
    this.isVideo = false,
    this.isUploading = false,
    this.uploadProgress,
    this.onCancelUpload,
    this.title,
    this.subtitle,
  });

  final String id;
  final String? mediaSourceJson;
  final Future<Uint8List?> Function(String mediaSourceJson)? mediaLoader;
  final Uint8List? bytes;
  final String? localPath;
  final bool isVideo;
  final bool isUploading;
  final double? uploadProgress;
  final VoidCallback? onCancelUpload;
  final String? title;
  final String? subtitle;
}

/// Balanced mosaic album grid with crisp 2px inner seams, cached tile loading,
/// upload progress overlays, video indicators, and an optional metadata badge.
class MediaAlbumGrid extends StatelessWidget {
  const MediaAlbumGrid({
    super.key,
    required this.tiles,
    this.maxWidth = 360,
    this.radius = 14,
    required this.onTileTap,
    this.metadataOverlay,
  });

  static const double _seam = 2.0;
  static const int _maxVisibleTiles = 10;

  final List<MediaAlbumTile> tiles;
  final double maxWidth;
  final double radius;
  final ValueChanged<int> onTileTap;
  final Widget? metadataOverlay;

  @override
  Widget build(BuildContext context) {
    if (tiles.isEmpty) return const SizedBox.shrink();

    final visibleCount = math.min(tiles.length, _maxVisibleTiles);
    final overflowCount = tiles.length - visibleCount;

    final gridContent = visibleCount == 1
        ? _buildSingleTile(tiles.first, 0)
        : SizedBox(
            width: maxWidth,
            child: _buildMosaicLayout(visibleCount, overflowCount),
          );

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Stack(
          children: [
            gridContent,
            if (metadataOverlay != null)
              PositionedDirectional(
                end: 8,
                bottom: 8,
                child: metadataOverlay!,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSingleTile(MediaAlbumTile tile, int index) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: math.min(160, maxWidth),
        maxWidth: maxWidth,
        minHeight: 120,
        maxHeight: 340,
      ),
      child: _MediaAlbumTileView(
        key: ValueKey('album_tile_${tile.id}_$index'),
        tile: tile,
        isSingle: true,
        isCompact: false,
        overflowCount: 0,
        onTap: () => onTileTap(index),
      ),
    );
  }

  Widget _buildMosaicLayout(int count, int overflowCount) {
    Widget tileAt(int index, {bool compact = false}) {
      final isLast = index == count - 1;
      return _MediaAlbumTileView(
        key: ValueKey('album_tile_${tiles[index].id}_$index'),
        tile: tiles[index],
        isSingle: false,
        isCompact: compact,
        overflowCount: isLast ? overflowCount : 0,
        onTap: () => onTileTap(index),
      );
    }

    Widget rowOf(List<int> indices, double height, {bool compact = false}) {
      final children = <Widget>[];
      for (var i = 0; i < indices.length; i++) {
        if (i > 0) children.add(const SizedBox(width: _seam));
        children.add(Expanded(child: tileAt(indices[i], compact: compact)));
      }
      return SizedBox(
        height: height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );
    }

    Widget columnOfRows(List<Widget> rows) {
      final children = <Widget>[];
      for (var i = 0; i < rows.length; i++) {
        if (i > 0) children.add(const SizedBox(height: _seam));
        children.add(rows[i]);
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
    }

    switch (count) {
      case 2:
        return rowOf([0, 1], 180);
      case 3:
        return SizedBox(
          height: 256,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 3, child: tileAt(0)),
              const SizedBox(width: _seam),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: tileAt(1, compact: true)),
                    const SizedBox(height: _seam),
                    Expanded(child: tileAt(2, compact: true)),
                  ],
                ),
              ),
            ],
          ),
        );
      case 4:
        return columnOfRows([
          rowOf([0, 1], 138),
          rowOf([2, 3], 138),
        ]);
      case 5:
        return columnOfRows([
          rowOf([0, 1], 144),
          rowOf([2, 3, 4], 108, compact: true),
        ]);
      case 6:
        return columnOfRows([
          rowOf([0, 1, 2], 116, compact: true),
          rowOf([3, 4, 5], 116, compact: true),
        ]);
      case 7:
        return columnOfRows([
          rowOf([0, 1], 124),
          rowOf([2, 3, 4], 96, compact: true),
          rowOf([5, 6], 116),
        ]);
      case 8:
        return columnOfRows([
          rowOf([0, 1], 122),
          rowOf([2, 3, 4], 96, compact: true),
          rowOf([5, 6, 7], 96, compact: true),
        ]);
      case 9:
        return columnOfRows([
          rowOf([0, 1, 2], 104, compact: true),
          rowOf([3, 4, 5], 104, compact: true),
          rowOf([6, 7, 8], 104, compact: true),
        ]);
      default:
        return columnOfRows([
          rowOf([0, 1], 110),
          rowOf([2, 3, 4], 90, compact: true),
          rowOf([5, 6, 7], 90, compact: true),
          rowOf([8, 9], 110),
        ]);
    }
  }
}

class _MediaAlbumTileView extends StatefulWidget {
  const _MediaAlbumTileView({
    super.key,
    required this.tile,
    required this.isSingle,
    required this.isCompact,
    required this.overflowCount,
    required this.onTap,
  });

  final MediaAlbumTile tile;
  final bool isSingle;
  final bool isCompact;
  final int overflowCount;
  final VoidCallback onTap;

  @override
  State<_MediaAlbumTileView> createState() => _MediaAlbumTileViewState();
}

class _MediaAlbumTileViewState extends State<_MediaAlbumTileView> {
  static const int _maxCacheEntries = 64;
  static final Map<String, Uint8List> _bytesCache = <String, Uint8List>{};

  Uint8List? _loadedBytes;
  bool _loading = false;
  bool _failed = false;
  bool _hovered = false;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _initMediaSource();
  }

  @override
  void didUpdateWidget(covariant _MediaAlbumTileView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldTile = oldWidget.tile;
    final newTile = widget.tile;
    if (oldTile.bytes != newTile.bytes ||
        oldTile.localPath != newTile.localPath ||
        oldTile.mediaSourceJson != newTile.mediaSourceJson ||
        oldTile.mediaLoader != newTile.mediaLoader) {
      _initMediaSource();
    }
  }

  void _initMediaSource() {
    _loadGeneration++;
    final tile = widget.tile;

    if (tile.bytes != null) {
      _loadedBytes = tile.bytes;
      _loading = false;
      _failed = false;
      return;
    }

    if (tile.localPath != null && tile.localPath!.isNotEmpty) {
      _loadedBytes = null;
      _loading = false;
      _failed = false;
      return;
    }

    final json = tile.mediaSourceJson;
    final loader = tile.mediaLoader;
    if (json == null || json.isEmpty || loader == null) {
      _loadedBytes = null;
      _loading = false;
      _failed = true;
      return;
    }

    final cached = _bytesCache[json];
    if (cached != null) {
      _bytesCache.remove(json);
      _bytesCache[json] = cached;
      _loadedBytes = cached;
      _loading = false;
      _failed = false;
      return;
    }

    final generation = _loadGeneration;
    _loadedBytes = null;
    _loading = true;
    _failed = false;

    loader(json).then((data) {
      if (data != null) {
        if (_bytesCache.length >= _maxCacheEntries) {
          _bytesCache.remove(_bytesCache.keys.first);
        }
        _bytesCache[json] = data;
      }
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loadedBytes = data;
        _loading = false;
        _failed = data == null;
      });
    }).catchError((_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loadedBytes = null;
        _loading = false;
        _failed = true;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final tile = widget.tile;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final media = _buildMediaContent(context);
    final localizedOverflow = BriskDigits.localize(
      '${widget.overflowCount}',
      isPersian: isRtl,
    );
    final labelParts = <String>[
      if (tile.title != null && tile.title!.isNotEmpty)
        tile.title!
      else if (tile.isVideo)
        (isRtl ? 'ویدیو' : 'Video')
      else
        (isRtl ? 'عکس' : 'Photo'),
      if (widget.overflowCount > 0)
        (isRtl ? '$localizedOverflow مورد دیگر' : '$localizedOverflow more items'),
    ];

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Semantics(
          button: true,
          label: labelParts.join(', '),
          child: Stack(
            fit: widget.isSingle ? StackFit.passthrough : StackFit.expand,
            children: [
              media,
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    color: _hovered
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.transparent,
                  ),
                ),
              ),
              if (tile.isUploading) ...[
                const Positioned.fill(
                  child: IgnorePointer(
                    child: ColoredBox(color: Color(0x42080D14)),
                  ),
                ),
                Center(
                  child: BriskUploadProgressRing(
                    progress: tile.uploadProgress,
                    size: widget.isCompact ? 36 : 44,
                    onCancel: tile.onCancelUpload,
                  ),
                ),
              ],
              if (tile.isVideo && widget.overflowCount == 0)
                if (tile.isUploading)
                  PositionedDirectional(
                    top: 7,
                    start: 7,
                    child: _buildMiniVideoBadge(),
                  )
                else
                  Center(
                    child: _buildPlayBadge(),
                  ),
              if (widget.overflowCount > 0)
                Positioned.fill(
                  child: ColoredBox(
                    color: const Color(0xCC0D1117),
                    child: Center(
                      child: Text(
                        '+$localizedOverflow',
                        textDirection: TextDirection.ltr,
                        style: BriskType.displayTitle(
                          isPersian: isRtl,
                          color: Colors.white,
                        ).copyWith(fontFeatures: BriskType.tabularFigures),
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

  Widget _buildMediaContent(BuildContext context) {
    final tile = widget.tile;
    final cacheWidth = widget.isSingle ? 720 : 480;

    if (tile.bytes != null) {
      return Image.memory(
        tile.bytes!,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        cacheWidth: cacheWidth,
        errorBuilder: (_, _, _) => _buildErrorPlaceholder(context),
      );
    }

    if (!kIsWeb && tile.localPath != null && tile.localPath!.isNotEmpty) {
      return Image.file(
        File(tile.localPath!),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        cacheWidth: cacheWidth,
        errorBuilder: (_, _, _) => _buildErrorPlaceholder(context),
      );
    }

    final loaded = _loadedBytes;
    if (loaded != null) {
      return Image.memory(
        loaded,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        cacheWidth: cacheWidth,
        errorBuilder: (_, _, _) => _buildErrorPlaceholder(context),
      );
    }

    if (_loading) {
      return _buildLoadingPlaceholder(context);
    }

    if (_failed) {
      return _buildErrorPlaceholder(context);
    }

    return _buildLoadingPlaceholder(context);
  }

  Widget _buildLoadingPlaceholder(BuildContext context) {
    final c = context.briskColors;
    final content = ColoredBox(
      color: c.surface2,
      child: Center(
        child: Icon(
          widget.tile.isVideo ? LucideIcons.video : LucideIcons.image,
          size: widget.isCompact ? 18 : 22,
          color: c.textMuted,
        ),
      ),
    );
    return widget.isSingle
        ? SizedBox(width: 240, height: 170, child: content)
        : content;
  }

  Widget _buildErrorPlaceholder(BuildContext context) {
    final c = context.briskColors;
    final content = ColoredBox(
      color: c.surface2,
      child: Center(
        child: Icon(
          widget.tile.isVideo ? LucideIcons.videoOff : LucideIcons.imageOff,
          color: c.textMuted,
          size: widget.isCompact ? 20 : 26,
        ),
      ),
    );
    return widget.isSingle
        ? SizedBox(width: 220, height: 150, child: content)
        : content;
  }

  Widget _buildPlayBadge() {
    final size = widget.isCompact ? 34.0 : 44.0;
    final iconSize = widget.isCompact ? 18.0 : 22.0;
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: Color(0xD90D1117),
        ),
        alignment: Alignment.center,
        child: Icon(
          LucideIcons.play,
          color: Colors.white,
          size: iconSize,
        ),
      ),
    );
  }

  Widget _buildMiniVideoBadge() {
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: const BoxDecoration(
          color: Color(0xD90D1117),
          borderRadius: BriskRadius.full,
        ),
        child: const Icon(
          LucideIcons.video,
          color: Colors.white,
          size: 13,
        ),
      ),
    );
  }
}

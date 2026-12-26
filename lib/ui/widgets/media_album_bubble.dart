import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Sleek frosted circular upload progress indicator with an optional cancel button.
///
/// Renders a sweeping determinate arc when [progress] is provided (clamped to
/// `0.0..1.0`), or a smoothly rotating indeterminate arc when [progress] is null.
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

class _BriskUploadProgressRingState extends State<BriskUploadProgressRing>
    with TickerProviderStateMixin {
  late final AnimationController _spinController;
  late final AnimationController _entranceController;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    );
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: widget.animate ? 0.0 : 1.0,
    );
    if (widget.animate) {
      _entranceController.forward();
    }
    _syncSpinState();
  }

  @override
  void didUpdateWidget(covariant BriskUploadProgressRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.progress != widget.progress ||
        oldWidget.animate != widget.animate) {
      _syncSpinState();
    }
    if (!widget.animate && _entranceController.value != 1.0) {
      _entranceController.value = 1.0;
    }
  }

  void _syncSpinState() {
    final shouldSpin = widget.animate && widget.progress == null;
    if (shouldSpin) {
      if (!_spinController.isAnimating) {
        _spinController.repeat();
      }
    } else {
      _spinController.stop();
    }
  }

  @override
  void dispose() {
    _spinController.dispose();
    _entranceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final clampedProgress = widget.progress?.clamp(0.0, 1.0);
    final strokeWidth = (size * 0.068).clamp(2.2, 3.6);
    final iconSize = (size * 0.43).clamp(14.0, 24.0);
    final isCancellable = widget.onCancel != null;

    final semanticLabel = clampedProgress != null
        ? isCancellable
            ? 'Cancel upload, ${(clampedProgress * 100).round()} percent'
            : 'Uploading, ${(clampedProgress * 100).round()} percent'
        : isCancellable
            ? 'Cancel upload'
            : 'Uploading';

    final ringContent = MouseRegion(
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
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.28),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: ClipOval(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _hovered
                          ? const Color(0xCC161F29)
                          : const Color(0xA60E141B),
                      border: Border.all(
                        color: Colors.white.withValues(
                          alpha: _hovered ? 0.34 : 0.20,
                        ),
                        width: 1,
                      ),
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned.fill(
                          child: Padding(
                            padding: EdgeInsets.all(strokeWidth * 0.9),
                            child: clampedProgress == null
                                ? AnimatedBuilder(
                                    animation: _spinController,
                                    builder: (_, _) => CustomPaint(
                                      painter: _UploadProgressRingPainter(
                                        progress: null,
                                        rotation:
                                            _spinController.value * 2 * math.pi,
                                        strokeWidth: strokeWidth,
                                      ),
                                    ),
                                  )
                                : TweenAnimationBuilder<double>(
                                    tween: Tween<double>(end: clampedProgress),
                                    duration: widget.animate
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
                        AnimatedSwitcher(
                          duration: widget.animate
                              ? const Duration(milliseconds: 150)
                              : Duration.zero,
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: ScaleTransition(
                              scale: Tween<double>(begin: 0.78, end: 1.0)
                                  .animate(anim),
                              child: child,
                            ),
                          ),
                          child: Icon(
                            isCancellable
                                ? Icons.close_rounded
                                : Icons.arrow_upward_rounded,
                            key: ValueKey(isCancellable),
                            color: Colors.white,
                            size: iconSize,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (!widget.animate) return ringContent;

    final curved = CurvedAnimation(
      parent: _entranceController,
      curve: Curves.easeOutCubic,
    );
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.82, end: 1.0).animate(curved),
        child: ringContent,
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
              Positioned(
                right: 8,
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
      // Refresh insertion order for lightweight LRU eviction.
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
    final media = _buildMediaContent(context);
    final labelParts = <String>[
      if (tile.title != null && tile.title!.isNotEmpty)
        tile.title!
      else if (tile.isVideo)
        'Video'
      else
        'Photo',
      if (widget.overflowCount > 0) '${widget.overflowCount} more items',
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
                    duration: const Duration(milliseconds: 140),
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
                  Positioned(
                    top: 7,
                    left: 7,
                    child: _buildMiniVideoBadge(),
                  )
                else
                  Center(
                    child: _buildPlayBadge(),
                  ),
              if (widget.overflowCount > 0)
                Positioned.fill(
                  child: ClipRect(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
                      child: ColoredBox(
                        color: const Color(0x8A0B1016),
                        child: Center(
                          child: Text(
                            '+${widget.overflowCount}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                            ),
                          ),
                        ),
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
        errorBuilder: (_, _, _) => _buildErrorPlaceholder(),
      );
    }

    if (!kIsWeb && tile.localPath != null && tile.localPath!.isNotEmpty) {
      return Image.file(
        File(tile.localPath!),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        cacheWidth: cacheWidth,
        errorBuilder: (_, _, _) => _buildErrorPlaceholder(),
      );
    }

    final loaded = _loadedBytes;
    if (loaded != null) {
      return Image.memory(
        loaded,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        cacheWidth: cacheWidth,
        errorBuilder: (_, _, _) => _buildErrorPlaceholder(),
      );
    }

    if (_loading) {
      return _buildLoadingPlaceholder(context);
    }

    if (_failed) {
      return _buildErrorPlaceholder();
    }

    return _buildLoadingPlaceholder(context);
  }

  Widget _buildLoadingPlaceholder(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final content = ColoredBox(
      color: isDark ? const Color(0xFF1A222C) : const Color(0xFFE7ECF1),
      child: Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(
            strokeWidth: 1.8,
            color: isDark
                ? Colors.white.withValues(alpha: 0.45)
                : const Color(0xFF6B7785),
          ),
        ),
      ),
    );
    return widget.isSingle
        ? SizedBox(width: 240, height: 170, child: content)
        : content;
  }

  Widget _buildErrorPlaceholder() {
    final content = ColoredBox(
      color: const Color(0xFF1A222C),
      child: Center(
        child: Icon(
          widget.tile.isVideo
              ? Icons.videocam_off_outlined
              : Icons.broken_image_outlined,
          color: Colors.white.withValues(alpha: 0.55),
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
    final iconSize = widget.isCompact ? 20.0 : 26.0;
    return IgnorePointer(
      child: SizedBox(
        width: size,
        height: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: ClipOval(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0x990E141B),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.26),
                    width: 1,
                  ),
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: iconSize,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMiniVideoBadge() {
    return IgnorePointer(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0x990E141B),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.18),
                width: 0.8,
              ),
            ),
            child: const Icon(
              Icons.videocam_rounded,
              color: Colors.white,
              size: 13,
            ),
          ),
        ),
      ),
    );
  }
}

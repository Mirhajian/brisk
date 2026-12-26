import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../platform/media_save_service.dart';

/// One media item rendered inside [showMediaGalleryLightbox].
class MediaLightboxItem {
  const MediaLightboxItem({
    this.bytes,
    this.loader,
    this.title,
    this.subtitle,
    this.caption,
    this.filename,
  });

  final Uint8List? bytes;
  final Future<Uint8List?> Function()? loader;
  final String? title;
  final String? subtitle;
  final String? caption;
  final String? filename;
}

/// Full-screen image lightbox with smooth zoom/pan, caption metadata, and Esc close.
Future<void> showMediaLightbox({
  required BuildContext context,
  required Uint8List bytes,
  String? title,
  String? subtitle,
}) {
  return showMediaGalleryLightbox(
    context: context,
    items: [
      MediaLightboxItem(
        bytes: bytes,
        title: title,
        subtitle: subtitle,
      ),
    ],
    initialIndex: 0,
  );
}

/// Full-screen gallery lightbox with keyboard navigation, swipe gestures,
/// frosted prev/next controls, counter pill, optional caption bar, and zoom/pan.
Future<void> showMediaGalleryLightbox({
  required BuildContext context,
  required List<MediaLightboxItem> items,
  int initialIndex = 0,
}) {
  if (items.isEmpty) return Future<void>.value();
  final safeIndex = initialIndex.clamp(0, items.length - 1);

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close media viewer',
    barrierColor: const Color(0xE8080D14),
    transitionDuration: const Duration(milliseconds: 180),
    transitionBuilder: (_, anim, _, child) => FadeTransition(
      opacity: anim,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.96, end: 1.0).animate(
          CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
    ),
    pageBuilder: (ctx, _, _) => _MediaGalleryLightboxView(
      items: items,
      initialIndex: safeIndex,
    ),
  );
}

class _MediaGalleryLightboxView extends StatefulWidget {
  const _MediaGalleryLightboxView({
    required this.items,
    required this.initialIndex,
  });

  final List<MediaLightboxItem> items;
  final int initialIndex;

  @override
  State<_MediaGalleryLightboxView> createState() =>
      _MediaGalleryLightboxViewState();
}

class _MediaGalleryLightboxViewState extends State<_MediaGalleryLightboxView> {
  final Map<int, Uint8List?> _resolvedBytes = <int, Uint8List?>{};
  final Set<int> _loadingIndices = <int>{};
  final Set<int> _failedIndices = <int>{};

  late int _index;
  int _slideDirection = 1;
  double _dragOffset = 0.0;
  bool _isDragging = false;
  bool _isZoomed = false;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _ensureLoaded(_index);
    _prefetchNeighbors(_index);
  }

  bool get _hasMultiple => widget.items.length > 1;
  bool get _canGoPrev => _index > 0;
  bool get _canGoNext => _index < widget.items.length - 1;

  void _ensureLoaded(int index) {
    if (index < 0 || index >= widget.items.length) return;
    final item = widget.items[index];
    if (item.bytes != null) {
      _resolvedBytes[index] = item.bytes;
      return;
    }
    if (_resolvedBytes.containsKey(index) ||
        _loadingIndices.contains(index) ||
        _failedIndices.contains(index)) {
      return;
    }
    final loader = item.loader;
    if (loader == null) {
      _failedIndices.add(index);
      return;
    }

    _loadingIndices.add(index);
    loader().then((bytes) {
      if (!mounted) return;
      setState(() {
        _loadingIndices.remove(index);
        if (bytes != null) {
          _resolvedBytes[index] = bytes;
        } else {
          _failedIndices.add(index);
        }
      });
    }).catchError((_) {
      if (!mounted) return;
      setState(() {
        _loadingIndices.remove(index);
        _failedIndices.add(index);
      });
    });
  }

  void _prefetchNeighbors(int centerIndex) {
    if (centerIndex > 0) _ensureLoaded(centerIndex - 1);
    if (centerIndex + 1 < widget.items.length) _ensureLoaded(centerIndex + 1);
  }

  void _goToIndex(int nextIndex) {
    if (nextIndex == _index ||
        nextIndex < 0 ||
        nextIndex >= widget.items.length) {
      return;
    }
    setState(() {
      _slideDirection = nextIndex > _index ? 1 : -1;
      _index = nextIndex;
      _dragOffset = 0.0;
      _isDragging = false;
      _isZoomed = false;
    });
    _ensureLoaded(nextIndex);
    _prefetchNeighbors(nextIndex);
  }

  void _goPrev() {
    if (_canGoPrev) _goToIndex(_index - 1);
  }

  void _goNext() {
    if (_canGoNext) _goToIndex(_index + 1);
  }

  void _onHorizontalDragStart(DragStartDetails details) {
    if (!_hasMultiple || _isZoomed) return;
    setState(() {
      _isDragging = true;
      _dragOffset = 0.0;
    });
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (!_hasMultiple || !_isDragging || _isZoomed) return;
    final nextOffset = _dragOffset + details.delta.dx;
    final atEdge = (nextOffset > 0 && !_canGoPrev) || (nextOffset < 0 && !_canGoNext);
    setState(() {
      _dragOffset = atEdge
          ? _dragOffset + details.delta.dx * 0.25
          : nextOffset;
    });
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    if (!_hasMultiple || !_isDragging) return;
    final velocity = details.primaryVelocity ?? 0.0;
    final offset = _dragOffset;
    if ((velocity < -280 || offset < -64) && _canGoNext) {
      _goNext();
    } else if ((velocity > 280 || offset > 64) && _canGoPrev) {
      _goPrev();
    } else {
      setState(() {
        _dragOffset = 0.0;
        _isDragging = false;
      });
    }
  }

  void _onHorizontalDragCancel() {
    if (!_isDragging) return;
    setState(() {
      _dragOffset = 0.0;
      _isDragging = false;
    });
  }

  Future<Uint8List?> _currentBytes() async {
    final cached = _resolvedBytes[_index];
    if (cached != null && cached.isNotEmpty) return cached;
    final item = widget.items[_index];
    if (item.bytes != null && item.bytes!.isNotEmpty) return item.bytes;
    if (item.loader != null) {
      final loaded = await item.loader!();
      if (loaded != null && loaded.isNotEmpty) {
        _resolvedBytes[_index] = loaded;
        return loaded;
      }
    }
    return null;
  }

  Future<void> _saveCurrent({bool saveAs = false}) async {
    final bytes = await _currentBytes();
    if (bytes == null || !mounted) return;
    final item = widget.items[_index];
    if (saveAs) {
      await MediaSaveService.saveAs(
        context,
        bytes: bytes,
        filename: item.filename,
      );
    } else {
      await MediaSaveService.saveToDownloads(
        context,
        bytes: bytes,
        filename: item.filename,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.items[_index];
    final horizontalEdgeInset = _hasMultiple ? 78.0 : 32.0;
    final hasCaption = item.caption != null && item.caption!.isNotEmpty;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): _goPrev,
        const SingleActivator(LogicalKeyboardKey.arrowRight): _goNext,
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () =>
            _saveCurrent(saveAs: true),
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
            _saveCurrent(saveAs: true),
      },
      child: Focus(
        autofocus: true,
        child: Material(
          color: Colors.transparent,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).pop(),
                  child: const SizedBox.expand(),
                ),
              ),
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragStart: _onHorizontalDragStart,
                  onHorizontalDragUpdate: _onHorizontalDragUpdate,
                  onHorizontalDragEnd: _onHorizontalDragEnd,
                  onHorizontalDragCancel: _onHorizontalDragCancel,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      horizontalEdgeInset,
                      68,
                      horizontalEdgeInset,
                      hasCaption ? 86 : 48,
                    ),
                    child: Center(
                      child: AnimatedContainer(
                        duration: _isDragging
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        transform: Matrix4.translationValues(_dragOffset, 0, 0),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, anim) {
                            final isIncoming = child.key == ValueKey(_index);
                            final beginX = isIncoming
                                ? 0.08 * _slideDirection
                                : -0.08 * _slideDirection;
                            return FadeTransition(
                              opacity: anim,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: Offset(beginX, 0),
                                  end: Offset.zero,
                                ).animate(anim),
                                child: child,
                              ),
                            );
                          },
                          child: KeyedSubtree(
                            key: ValueKey(_index),
                            child: _buildCurrentMedia(item),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 34,
                left: 20,
                right: 20,
                child: SizedBox(
                  height: 40,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (item.title != null && item.title!.isNotEmpty)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 160),
                            child: Column(
                              key: ValueKey('${_index}_${item.title}_${item.subtitle}'),
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  item.title!,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (item.subtitle != null &&
                                    item.subtitle!.isNotEmpty)
                                  Text(
                                    item.subtitle!,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 11.5,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      if (_hasMultiple)
                        _FrostedPill(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: Text(
                            '${_index + 1} / ${widget.items.length}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _FrostedCircleButton(
                              tooltip: 'Save to Downloads',
                              icon: Icons.download_rounded,
                              size: 38,
                              iconSize: 19,
                              onPressed: () => _saveCurrent(saveAs: false),
                            ),
                            const SizedBox(width: 8),
                            _FrostedCircleButton(
                              tooltip: 'Save As… (⌘S)',
                              icon: Icons.save_alt_rounded,
                              size: 38,
                              iconSize: 18,
                              onPressed: () => _saveCurrent(saveAs: true),
                            ),
                            const SizedBox(width: 8),
                            _FrostedCircleButton(
                              tooltip: 'Close (Esc)',
                              icon: Icons.close_rounded,
                              size: 38,
                              iconSize: 20,
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_hasMultiple) ...[
                Positioned(
                  left: 18,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _FrostedCircleButton(
                      tooltip: 'Previous (←)',
                      icon: Icons.chevron_left_rounded,
                      size: 44,
                      iconSize: 28,
                      onPressed: _canGoPrev ? _goPrev : null,
                    ),
                  ),
                ),
                Positioned(
                  right: 18,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _FrostedCircleButton(
                      tooltip: 'Next (→)',
                      icon: Icons.chevron_right_rounded,
                      size: 44,
                      iconSize: 28,
                      onPressed: _canGoNext ? _goNext : null,
                    ),
                  ),
                ),
              ],
              Positioned(
                left: 32,
                right: 32,
                bottom: 20,
                child: IgnorePointer(
                  ignoring: !hasCaption,
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      child: hasCaption
                          ? ConstrainedBox(
                              key: ValueKey('caption_$_index'),
                              constraints: const BoxConstraints(maxWidth: 640),
                              child: _FrostedPill(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                borderRadius: 14,
                                child: Text(
                                  item.caption!,
                                  textAlign: TextAlign.center,
                                  maxLines: 4,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    height: 1.38,
                                  ),
                                ),
                              ),
                            )
                          : const SizedBox.shrink(key: ValueKey('no_caption')),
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

  Widget _buildCurrentMedia(MediaLightboxItem item) {
    final bytes = item.bytes ?? _resolvedBytes[_index];
    if (bytes != null) {
      return _ZoomableMediaFrame(
        bytes: bytes,
        onZoomChanged: (zoomed) {
          if (_isZoomed != zoomed) {
            _isZoomed = zoomed;
          }
        },
      );
    }

    if (_loadingIndices.contains(_index)) {
      return const SizedBox(
        width: 120,
        height: 120,
        child: Center(
          child: CircularProgressIndicator(
            strokeWidth: 2.2,
            color: Colors.white70,
          ),
        ),
      );
    }

    return const SizedBox(
      width: 160,
      height: 120,
      child: Center(
        child: Icon(
          Icons.broken_image_outlined,
          color: Colors.white54,
          size: 36,
        ),
      ),
    );
  }
}

class _ZoomableMediaFrame extends StatefulWidget {
  const _ZoomableMediaFrame({
    required this.bytes,
    required this.onZoomChanged,
  });

  final Uint8List bytes;
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_ZoomableMediaFrame> createState() => _ZoomableMediaFrameState();
}

class _ZoomableMediaFrameState extends State<_ZoomableMediaFrame> {
  final TransformationController _controller = TransformationController();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_notifyZoom);
  }

  void _notifyZoom() {
    widget.onZoomChanged(_controller.value.getMaxScaleOnAxis() > 1.02);
  }

  @override
  void dispose() {
    _controller.removeListener(_notifyZoom);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      transformationController: _controller,
      minScale: 0.6,
      maxScale: 4.0,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.memory(
          widget.bytes,
          fit: BoxFit.contain,
          gaplessPlayback: true,
        ),
      ),
    );
  }
}

class _FrostedPill extends StatelessWidget {
  const _FrostedPill({
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    this.borderRadius = 999,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: const Color(0x990E141B),
            borderRadius: BorderRadius.circular(borderRadius),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.16),
              width: 1,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _FrostedCircleButton extends StatefulWidget {
  const _FrostedCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 40,
    this.iconSize = 22,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;

  @override
  State<_FrostedCircleButton> createState() => _FrostedCircleButtonState();
}

class _FrostedCircleButtonState extends State<_FrostedCircleButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 140),
      opacity: enabled ? 1.0 : 0.3,
      child: Tooltip(
        message: widget.tooltip,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: enabled ? (_) => setState(() => _hovered = true) : null,
          onExit: enabled ? (_) => setState(() => _hovered = false) : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed,
            child: Semantics(
              button: true,
              enabled: enabled,
              label: widget.tooltip,
              child: SizedBox(
                width: widget.size,
                height: widget.size,
                child: ClipOval(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _hovered && enabled
                            ? const Color(0xCC1E2833)
                            : const Color(0x990E141B),
                        border: Border.all(
                          color: Colors.white.withValues(
                            alpha: _hovered && enabled ? 0.30 : 0.16,
                          ),
                          width: 1,
                        ),
                      ),
                      child: Icon(
                        widget.icon,
                        color: Colors.white,
                        size: widget.iconSize,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

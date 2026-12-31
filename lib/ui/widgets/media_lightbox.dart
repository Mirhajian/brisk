import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/text_direction.dart';
import '../../platform/media_save_service.dart';
import '../design/design_system.dart';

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
/// solid high-contrast controls, counter pill, optional caption bar, and zoom/pan.
Future<void> showMediaGalleryLightbox({
  required BuildContext context,
  required List<MediaLightboxItem> items,
  int initialIndex = 0,
}) {
  if (items.isEmpty) return Future<void>.value();
  final safeIndex = initialIndex.clamp(0, items.length - 1);
  final isRtl = Directionality.of(context) == TextDirection.rtl;
  final reducedMotion = MediaQuery.disableAnimationsOf(context);

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: isRtl ? 'بستن نمایشگر رسانه' : 'Close media viewer',
    barrierColor: const Color(0xF20D1117),
    transitionDuration:
        reducedMotion ? Duration.zero : const Duration(milliseconds: 180),
    transitionBuilder: (_, anim, _, child) {
      if (reducedMotion) return child;
      return FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: anim.drive(
            Tween<double>(begin: 0.96, end: 1.0).chain(
              CurveTween(curve: Curves.easeOutCubic),
            ),
          ),
          child: child,
        ),
      );
    },
    pageBuilder: (ctx, _, _) => Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: _MediaGalleryLightboxView(
        items: items,
        initialIndex: safeIndex,
      ),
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
    final atEdge =
        (nextOffset > 0 && !_canGoPrev) || (nextOffset < 0 && !_canGoNext);
    setState(() {
      _dragOffset =
          atEdge ? _dragOffset + details.delta.dx * 0.25 : nextOffset;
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
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final bytes = await _currentBytes();
    if (bytes == null || !mounted) return;
    final item = widget.items[_index];
    if (saveAs) {
      await MediaSaveService.saveAs(
        context,
        bytes: bytes,
        filename: item.filename,
        isRtl: isRtl,
      );
    } else {
      await MediaSaveService.saveToDownloads(
        context,
        bytes: bytes,
        filename: item.filename,
        isRtl: isRtl,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.items[_index];
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final isMacOS = !kIsWeb && Platform.isMacOS;
    final saveShortcut = isMacOS ? '⌘S' : 'Ctrl+S';
    final horizontalEdgeInset = _hasMultiple ? 78.0 : 32.0;
    final hasCaption = item.caption != null && item.caption!.isNotEmpty;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final counterLabel = BriskDigits.localize(
      '${_index + 1} / ${widget.items.length}',
      isPersian: isRtl,
    );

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
                      topPad + 72,
                      horizontalEdgeInset,
                      bottomPad + (hasCaption ? 92 : 48),
                    ),
                    child: Center(
                      child: AnimatedContainer(
                        duration: (_isDragging || reducedMotion)
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        transform: Matrix4.translationValues(_dragOffset, 0, 0),
                        child: AnimatedSwitcher(
                          duration: reducedMotion
                              ? Duration.zero
                              : const Duration(milliseconds: 200),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, anim) {
                            if (reducedMotion) return child;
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
                top: topPad + 20,
                left: 20,
                right: 20,
                child: SizedBox(
                  height: 44,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (item.title != null && item.title!.isNotEmpty)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 260),
                            child: AnimatedSwitcher(
                              duration: reducedMotion
                                  ? Duration.zero
                                  : const Duration(milliseconds: 140),
                              child: Column(
                                key: ValueKey(
                                  '${_index}_${item.title}_${item.subtitle}',
                                ),
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    item.title!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textDirection: BidiDetector.detect(
                                      item.title!,
                                      fallback: isRtl
                                          ? TextDirection.rtl
                                          : TextDirection.ltr,
                                    ),
                                    style: BriskType.labelStrong(
                                      isPersian:
                                          BidiDetector.containsRtl(item.title!),
                                      color: Colors.white,
                                    ),
                                  ),
                                  if (item.subtitle != null &&
                                      item.subtitle!.isNotEmpty)
                                    Text(
                                      BriskDigits.localize(
                                        item.subtitle!,
                                        isPersian: isRtl,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: BriskType.micro(
                                        isPersian: isRtl,
                                        color: const Color(0xFFB3C0D4),
                                        tabular: true,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if (_hasMultiple)
                        _ViewerPill(
                          padding: const EdgeInsets.symmetric(
                            horizontal: BriskSpacing.sp12,
                            vertical: 6,
                          ),
                          child: Text(
                            counterLabel,
                            textDirection: TextDirection.ltr,
                            style: BriskType.caption(
                              isPersian: isRtl,
                              color: Colors.white,
                              weight: FontWeight.w600,
                              tabular: true,
                            ),
                          ),
                        ),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _ViewerIconButton(
                              tooltip: isRtl
                                  ? 'ذخیره در دانلودها'
                                  : 'Save to Downloads',
                              icon: LucideIcons.download,
                              size: 38,
                              iconSize: 18,
                              onPressed: () => _saveCurrent(saveAs: false),
                            ),
                            const SizedBox(width: BriskSpacing.sp8),
                            _ViewerIconButton(
                              tooltip: isRtl
                                  ? 'ذخیره در مسیر دلخواه… ($saveShortcut)'
                                  : 'Save As… ($saveShortcut)',
                              icon: LucideIcons.folderDown,
                              size: 38,
                              iconSize: 18,
                              onPressed: () => _saveCurrent(saveAs: true),
                            ),
                            const SizedBox(width: BriskSpacing.sp8),
                            _ViewerIconButton(
                              tooltip: isRtl ? 'بستن (Esc)' : 'Close (Esc)',
                              icon: LucideIcons.x,
                              size: 38,
                              iconSize: 19,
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
                    child: _ViewerIconButton(
                      tooltip: isRtl ? 'قبلی (←)' : 'Previous (←)',
                      icon: LucideIcons.chevronLeft,
                      size: 44,
                      iconSize: 22,
                      onPressed: _canGoPrev ? _goPrev : null,
                    ),
                  ),
                ),
                Positioned(
                  right: 18,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _ViewerIconButton(
                      tooltip: isRtl ? 'بعدی (→)' : 'Next (→)',
                      icon: LucideIcons.chevronRight,
                      size: 44,
                      iconSize: 22,
                      onPressed: _canGoNext ? _goNext : null,
                    ),
                  ),
                ),
              ],
              Positioned(
                left: 32,
                right: 32,
                bottom: bottomPad + 20,
                child: IgnorePointer(
                  ignoring: !hasCaption,
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: reducedMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 160),
                      child: hasCaption
                          ? ConstrainedBox(
                              key: ValueKey('caption_$_index'),
                              constraints: const BoxConstraints(maxWidth: 640),
                              child: _ViewerPill(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: BriskSpacing.sp16,
                                  vertical: 10,
                                ),
                                borderRadius: BriskRadius.md,
                                child: Text(
                                  item.caption!,
                                  textDirection: BidiDetector.detect(
                                    item.caption!,
                                    fallback: isRtl
                                        ? TextDirection.rtl
                                        : TextDirection.ltr,
                                  ),
                                  textAlign: TextAlign.center,
                                  maxLines: 4,
                                  overflow: TextOverflow.ellipsis,
                                  style: BriskType.bodyCompact(
                                    isPersian:
                                        BidiDetector.containsRtl(item.caption!),
                                    color: Colors.white,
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
            color: Color(0xFFB3C0D4),
          ),
        ),
      );
    }

    return const SizedBox(
      width: 160,
      height: 120,
      child: Center(
        child: Icon(
          LucideIcons.imageOff,
          color: Color(0xFF9BA9BF),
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
        borderRadius: BriskRadius.sm,
        child: Image.memory(
          widget.bytes,
          fit: BoxFit.contain,
          gaplessPlayback: true,
        ),
      ),
    );
  }
}

/// Solid dark pill for lightbox counter and caption overlays (zero blur/glow).
class _ViewerPill extends StatelessWidget {
  const _ViewerPill({
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    this.borderRadius = BriskRadius.full,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: const Color(0xFF161B22),
        borderRadius: borderRadius,
        border: Border.all(
          color: const Color(0xFF2B3548),
          width: 1.0,
        ),
      ),
      child: child,
    );
  }
}

/// Solid dark circular action button for lightbox controls (zero blur/glow).
class _ViewerIconButton extends StatefulWidget {
  const _ViewerIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 40,
    this.iconSize = 20,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;

  @override
  State<_ViewerIconButton> createState() => _ViewerIconButtonState();
}

class _ViewerIconButtonState extends State<_ViewerIconButton> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final enabled = widget.onPressed != null;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 120),
      opacity: enabled ? 1.0 : 0.30,
      child: Tooltip(
        message: widget.tooltip,
        child: Semantics(
          button: true,
          enabled: enabled,
          label: widget.tooltip,
          excludeSemantics: true,
          child: FocusableActionDetector(
            enabled: enabled,
            mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
            onShowHoverHighlight: (v) => setState(() => _hovered = v),
            onShowFocusHighlight: (v) => setState(() => _focused = v),
            actions: <Type, Action<Intent>>{
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  widget.onPressed?.call();
                  return null;
                },
              ),
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onPressed,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: widget.size,
                height: widget.size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _hovered && enabled
                      ? const Color(0xFF232C3B)
                      : const Color(0xFF161B22),
                  border: Border.all(
                    color: _focused
                        ? c.glacierAccent
                        : (_hovered && enabled
                            ? const Color(0xFF3E4E68)
                            : const Color(0xFF2B3548)),
                    width: _focused ? 2.0 : 1.0,
                  ),
                ),
                alignment: Alignment.center,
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
    );
  }
}

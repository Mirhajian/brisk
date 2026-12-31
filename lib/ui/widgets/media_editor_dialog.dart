import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../design/design_system.dart';
import 'media_send_dialog.dart';
import 'motion.dart';

/// Opens the built-in photo or video editor for [item].
///
/// Returns the absolute path to the edited temporary file, or `null` if the
/// user cancelled. For video edits, if `ffmpeg` is unavailable or fails, a
/// friendly notice is shown and the original [item.path] is returned.
Future<String?> showMediaEditorDialog(
  BuildContext context, {
  required MediaDraftItem item,
  bool isRtl = false,
}) {
  final reducedMotion = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<String>(
    context: context,
    barrierDismissible: false,
    barrierLabel: isRtl ? 'بستن ویرایشگر' : 'Close media editor',
    barrierColor: const Color(0xF20D1117),
    transitionDuration:
        reducedMotion ? Duration.zero : const Duration(milliseconds: 200),
    transitionBuilder: (_, anim, _, child) {
      if (reducedMotion) return child;
      return FadeTransition(
        opacity: anim.drive(CurveTween(curve: Curves.easeOutCubic)),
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
    pageBuilder: (ctx, _, _) => item.isVideo
        ? _VideoEditorDialog(item: item, isRtl: isRtl)
        : _PhotoEditorDialog(item: item, isRtl: isRtl),
  );
}

// =============================================================================
// Photo Editor (pure dart:ui Canvas -> PNG)
// =============================================================================

enum _PhotoTool { crop, adjust, draw }

enum _CropAspect {
  free('Free', null),
  square('1:1', 1.0),
  fourThree('4:3', 4.0 / 3.0),
  sixteenNine('16:9', 16.0 / 9.0);

  const _CropAspect(this.label, this.ratio);
  final String label;
  final double? ratio;
}

class _DrawStroke {
  _DrawStroke({
    required this.points,
    required this.color,
    required this.widthFraction,
  });

  final List<Offset> points;
  final Color color;
  final double widthFraction;
}

const List<Color> _kBrushSwatches = [
  Color(0xFFFFFFFF),
  Color(0xFF38BDF8),
  Color(0xFFEF4444),
  Color(0xFFF59E0B),
  Color(0xFF22C55E),
  Color(0xFF141B22),
];

class _PhotoEditorDialog extends StatefulWidget {
  const _PhotoEditorDialog({required this.item, required this.isRtl});

  final MediaDraftItem item;
  final bool isRtl;

  @override
  State<_PhotoEditorDialog> createState() => _PhotoEditorDialogState();
}

class _PhotoEditorDialogState extends State<_PhotoEditorDialog> {
  ui.Image? _image;
  bool _loading = true;
  bool _saving = false;
  String? _loadError;

  _PhotoTool _tool = _PhotoTool.crop;
  _CropAspect _aspect = _CropAspect.free;

  // Normalized crop rect in oriented image space (0..1).
  Rect _crop = const Rect.fromLTWH(0, 0, 1, 1);

  int _quarterTurns = 0; // 0..3 clockwise
  bool _flipH = false;
  bool _flipV = false;

  double _brightness = 0.0; // -1..1
  double _contrast = 0.0; // -1..1
  double _saturation = 0.0; // -1..1

  final List<_DrawStroke> _strokes = [];
  _DrawStroke? _activeStroke;
  Color _brushColor = _kBrushSwatches[1];
  double _brushSize = 6.0; // logical pixels at 520px reference width

  // Crop drag tracking
  String? _activeHandle; // 'tl', 'tr', 'bl', 'br', 'move'
  Offset? _lastDragNorm;

  @override
  void initState() {
    super.initState();
    _loadImage();
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _loadImage() async {
    try {
      final bytes = await File(widget.item.path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() {
        _image = frame.image;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = widget.isRtl
            ? 'خطا در بارگذاری تصویر'
            : 'Failed to load image';
        _loading = false;
      });
    }
  }

  double get _orientedWidth {
    final img = _image;
    if (img == null) return 1.0;
    return (_quarterTurns.isOdd ? img.height : img.width).toDouble();
  }

  double get _orientedHeight {
    final img = _image;
    if (img == null) return 1.0;
    return (_quarterTurns.isOdd ? img.width : img.height).toDouble();
  }

  List<double> _buildColorMatrix() {
    final sat = (1.0 + _saturation).clamp(0.0, 2.0);
    final inv = 1.0 - sat;
    const lr = 0.2126;
    const lg = 0.7152;
    const lb = 0.0722;

    final c = (1.0 + _contrast).clamp(0.15, 2.2);
    final cTrans = 128.0 * (1.0 - c);
    final bOffset = _brightness * 100.0;
    final offset = cTrans + bOffset;

    return <double>[
      c * (inv * lr + sat), c * (inv * lg), c * (inv * lb), 0, offset,
      c * (inv * lr), c * (inv * lg + sat), c * (inv * lb), 0, offset,
      c * (inv * lr), c * (inv * lg), c * (inv * lb + sat), 0, offset,
      0, 0, 0, 1, 0,
    ];
  }

  Rect _rotateRectCW(Rect r) {
    return Rect.fromLTRB(1.0 - r.bottom, r.left, 1.0 - r.top, r.right);
  }

  Offset _rotatePointCW(Offset p) => Offset(1.0 - p.dy, p.dx);

  void _rotate90() {
    setState(() {
      _quarterTurns = (_quarterTurns + 1) % 4;
      _crop = _rotateRectCW(_crop);
      for (final stroke in _strokes) {
        for (var i = 0; i < stroke.points.length; i++) {
          stroke.points[i] = _rotatePointCW(stroke.points[i]);
        }
      }
      if (_aspect != _CropAspect.free) {
        _applyAspect(_aspect);
      }
    });
  }

  void _toggleFlipH() {
    setState(() {
      _flipH = !_flipH;
      _crop = Rect.fromLTRB(1.0 - _crop.right, _crop.top, 1.0 - _crop.left, _crop.bottom);
      for (final stroke in _strokes) {
        for (var i = 0; i < stroke.points.length; i++) {
          final p = stroke.points[i];
          stroke.points[i] = Offset(1.0 - p.dx, p.dy);
        }
      }
    });
  }

  void _toggleFlipV() {
    setState(() {
      _flipV = !_flipV;
      _crop = Rect.fromLTRB(_crop.left, 1.0 - _crop.bottom, _crop.right, 1.0 - _crop.top);
      for (final stroke in _strokes) {
        for (var i = 0; i < stroke.points.length; i++) {
          final p = stroke.points[i];
          stroke.points[i] = Offset(p.dx, 1.0 - p.dy);
        }
      }
    });
  }

  void _applyAspect(_CropAspect aspect) {
    _aspect = aspect;
    final ratio = aspect.ratio;
    if (ratio == null) return;
    final imgAspect = _orientedWidth / _orientedHeight;
    double w;
    double h;
    if (imgAspect > ratio) {
      h = 1.0;
      w = (ratio / imgAspect).clamp(0.1, 1.0);
    } else {
      w = 1.0;
      h = (imgAspect / ratio).clamp(0.1, 1.0);
    }
    _crop = Rect.fromLTWH((1.0 - w) / 2.0, (1.0 - h) / 2.0, w, h);
  }

  void _resetAll() {
    setState(() {
      _crop = const Rect.fromLTWH(0, 0, 1, 1);
      _aspect = _CropAspect.free;
      _quarterTurns = 0;
      _flipH = false;
      _flipV = false;
      _brightness = 0.0;
      _contrast = 0.0;
      _saturation = 0.0;
      _strokes.clear();
    });
  }

  Future<void> _save() async {
    final img = _image;
    if (img == null || _saving) return;
    setState(() => _saving = true);

    try {
      final ow = _orientedWidth;
      final oh = _orientedHeight;
      final cropPx = Rect.fromLTRB(
        (_crop.left * ow).clamp(0.0, ow - 1.0),
        (_crop.top * oh).clamp(0.0, oh - 1.0),
        (_crop.right * ow).clamp(1.0, ow),
        (_crop.bottom * oh).clamp(1.0, oh),
      );
      final outW = math.max(1, cropPx.width.round());
      final outH = math.max(1, cropPx.height.round());

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.clipRect(Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()));
      canvas.translate(-cropPx.left, -cropPx.top);

      // Draw oriented & filtered source image into (0, 0, ow, oh).
      canvas.save();
      canvas.translate(ow / 2.0, oh / 2.0);
      if (_quarterTurns != 0) {
        canvas.rotate(_quarterTurns * math.pi / 2.0);
      }
      if (_flipH || _flipV) {
        canvas.scale(_flipH ? -1.0 : 1.0, _flipV ? -1.0 : 1.0);
      }
      final srcRect = Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());
      final dstRect = Rect.fromCenter(
        center: Offset.zero,
        width: img.width.toDouble(),
        height: img.height.toDouble(),
      );
      final paint = Paint()
        ..filterQuality = ui.FilterQuality.high
        ..colorFilter = ColorFilter.matrix(_buildColorMatrix());
      canvas.drawImageRect(img, srcRect, dstRect, paint);
      canvas.restore();

      // Replay freehand strokes in oriented image space.
      for (final stroke in _strokes) {
        if (stroke.points.isEmpty) continue;
        final strokePaint = Paint()
          ..color = stroke.color
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.5, stroke.widthFraction * ow);
        if (stroke.points.length == 1) {
          final pt = Offset(stroke.points.first.dx * ow, stroke.points.first.dy * oh);
          canvas.drawCircle(pt, strokePaint.strokeWidth / 2.0, Paint()..color = stroke.color);
        } else {
          final path = Path();
          final first = stroke.points.first;
          path.moveTo(first.dx * ow, first.dy * oh);
          for (var i = 1; i < stroke.points.length; i++) {
            final pt = stroke.points[i];
            path.lineTo(pt.dx * ow, pt.dy * oh);
          }
          canvas.drawPath(path, strokePaint);
        }
      }

      final picture = recorder.endRecording();
      final rendered = await picture.toImage(outW, outH);
      picture.dispose();
      final byteData = await rendered.toByteData(format: ui.ImageByteFormat.png);
      rendered.dispose();
      if (byteData == null) throw StateError('PNG encoding failed');

      final outPath =
          '${Directory.systemTemp.path}/brisk_edited_${DateTime.now().millisecondsSinceEpoch}.png';
      try {
        await File(outPath).writeAsBytes(
          byteData.buffer.asUint8List(),
          flush: true,
        );
      } catch (_) {
        await cleanupBriskEditedTempFiles([outPath]);
        rethrow;
      }

      if (!mounted) {
        await cleanupBriskEditedTempFiles([outPath]);
        return;
      }
      Navigator.of(context).pop(outPath);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            widget.isRtl
                ? 'ذخیره تصویر ویرایش‌شده ناموفق بود.'
                : 'Could not export edited image.',
          ),
        ),
      );
    }
  }

  Rect _fitImageRect(Size boxSize) {
    final imgAspect = _orientedWidth / _orientedHeight;
    final boxAspect = boxSize.width / math.max(boxSize.height, 1.0);
    double w;
    double h;
    if (boxAspect > imgAspect) {
      h = boxSize.height;
      w = h * imgAspect;
    } else {
      w = boxSize.width;
      h = w / imgAspect;
    }
    return Rect.fromCenter(
      center: Offset(boxSize.width / 2.0, boxSize.height / 2.0),
      width: w,
      height: h,
    );
  }

  void _onPanStart(DragStartDetails details, Rect imgRect) {
    final local = details.localPosition;
    final norm = Offset(
      ((local.dx - imgRect.left) / imgRect.width).clamp(0.0, 1.0),
      ((local.dy - imgRect.top) / imgRect.height).clamp(0.0, 1.0),
    );

    if (_tool == _PhotoTool.draw) {
      final stroke = _DrawStroke(
        points: [norm],
        color: _brushColor,
        widthFraction: _brushSize / 520.0,
      );
      setState(() {
        _activeStroke = stroke;
        _strokes.add(stroke);
      });
      return;
    }

    if (_tool == _PhotoTool.crop) {
      final cropPx = Rect.fromLTRB(
        imgRect.left + _crop.left * imgRect.width,
        imgRect.top + _crop.top * imgRect.height,
        imgRect.left + _crop.right * imgRect.width,
        imgRect.top + _crop.bottom * imgRect.height,
      );
      const hit = 26.0;
      if ((local - cropPx.topLeft).distance <= hit) {
        _activeHandle = 'tl';
      } else if ((local - cropPx.topRight).distance <= hit) {
        _activeHandle = 'tr';
      } else if ((local - cropPx.bottomLeft).distance <= hit) {
        _activeHandle = 'bl';
      } else if ((local - cropPx.bottomRight).distance <= hit) {
        _activeHandle = 'br';
      } else if (cropPx.contains(local)) {
        _activeHandle = 'move';
      } else {
        _activeHandle = null;
      }
      _lastDragNorm = norm;
    }
  }

  void _onPanUpdate(DragUpdateDetails details, Rect imgRect) {
    final local = details.localPosition;
    final norm = Offset(
      ((local.dx - imgRect.left) / imgRect.width).clamp(0.0, 1.0),
      ((local.dy - imgRect.top) / imgRect.height).clamp(0.0, 1.0),
    );

    if (_tool == _PhotoTool.draw && _activeStroke != null) {
      setState(() => _activeStroke!.points.add(norm));
      return;
    }

    if (_tool == _PhotoTool.crop && _activeHandle != null && _lastDragNorm != null) {
      final d = norm - _lastDragNorm!;
      _lastDragNorm = norm;
      const minSize = 0.08;
      var l = _crop.left;
      var t = _crop.top;
      var r = _crop.right;
      var b = _crop.bottom;

      if (_activeHandle == 'move') {
        final w = r - l;
        final h = b - t;
        l = (l + d.dx).clamp(0.0, 1.0 - w);
        t = (t + d.dy).clamp(0.0, 1.0 - h);
        r = l + w;
        b = t + h;
      } else {
        if (_activeHandle!.contains('l')) l = (l + d.dx).clamp(0.0, r - minSize);
        if (_activeHandle!.contains('r')) r = (r + d.dx).clamp(l + minSize, 1.0);
        if (_activeHandle!.contains('t')) t = (t + d.dy).clamp(0.0, b - minSize);
        if (_activeHandle!.contains('b')) b = (b + d.dy).clamp(t + minSize, 1.0);

        final ratio = _aspect.ratio;
        if (ratio != null) {
          final imgAspect = _orientedWidth / _orientedHeight;
          final targetNormRatio = ratio / imgAspect;
          final w = r - l;
          final desiredH = w / targetNormRatio;
          if (_activeHandle!.contains('t')) {
            t = (b - desiredH).clamp(0.0, b - minSize);
            final adjW = (b - t) * targetNormRatio;
            if (_activeHandle!.contains('l')) {
              l = (r - adjW).clamp(0.0, r - minSize);
            } else {
              r = (l + adjW).clamp(l + minSize, 1.0);
            }
          } else {
            b = (t + desiredH).clamp(t + minSize, 1.0);
            final adjW = (b - t) * targetNormRatio;
            if (_activeHandle!.contains('l')) {
              l = (r - adjW).clamp(0.0, r - minSize);
            } else {
              r = (l + adjW).clamp(l + minSize, 1.0);
            }
          }
        }
      }

      setState(() => _crop = Rect.fromLTRB(l, t, r, b));
    }
  }

  void _onPanEnd(DragEndDetails _) {
    _activeStroke = null;
    _activeHandle = null;
    _lastDragNorm = null;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final rtl = widget.isRtl;
    final size = MediaQuery.sizeOf(context);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (!_saving) Navigator.of(context).pop();
        },
      },
      child: Directionality(
        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
        child: Material(
          color: Colors.transparent,
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: (size.width - 48).clamp(340.0, 920.0),
                maxHeight: (size.height - 40).clamp(400.0, 780.0),
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF161B22),
                  borderRadius: BriskRadius.lg,
                  border: Border.all(
                    color: const Color(0xFF2B3548),
                    width: 1.0,
                  ),
                ),
                padding: const EdgeInsets.all(BriskSpacing.sp16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildTopBar(c, rtl),
                    const SizedBox(height: BriskSpacing.sp12),
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF0D1117),
                          borderRadius: BriskRadius.md,
                          border: Border.all(
                            color: const Color(0xFF222B3A),
                            width: 1.0,
                          ),
                        ),
                        padding: const EdgeInsets.all(18),
                        child: _buildCanvasArea(c, rtl),
                      ),
                    ),
                    const SizedBox(height: BriskSpacing.sp12),
                    _buildToolControls(c, rtl),
                    const SizedBox(height: 10),
                    _buildModeBar(c, rtl),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(BriskColors c, bool rtl) {
    return Row(
      children: [
        PressScale(
          onTap: _saving ? null : () => Navigator.of(context).pop(),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: const Color(0xFF212936),
              borderRadius: BriskRadius.sm,
              border: Border.all(color: const Color(0xFF313D52)),
            ),
            child: Text(
              rtl ? 'انصراف' : 'Cancel',
              style: BriskType.caption(
                isPersian: rtl,
                color: const Color(0xFFD5DEEC),
                weight: FontWeight.w600,
              ),
            ),
          ),
        ),
        const SizedBox(width: BriskSpacing.sp12),
        Expanded(
          child: Text(
            rtl ? 'ویرایش عکس' : 'Edit Photo',
            textAlign: TextAlign.center,
            style: BriskType.sectionTitle(
              isPersian: rtl,
              color: Colors.white,
              weight: FontWeight.w700,
            ),
          ),
        ),
        _IconChip(
          icon: LucideIcons.rotateCw,
          tooltip: rtl ? 'چرخش ۹۰ درجه' : 'Rotate 90°',
          onTap: _image == null ? null : _rotate90,
        ),
        const SizedBox(width: 6),
        _IconChip(
          icon: LucideIcons.flipHorizontal2,
          tooltip: rtl ? 'قرینه افقی' : 'Flip horizontal',
          active: _flipH,
          onTap: _image == null ? null : _toggleFlipH,
        ),
        const SizedBox(width: 6),
        _IconChip(
          icon: LucideIcons.flipVertical2,
          tooltip: rtl ? 'قرینه عمودی' : 'Flip vertical',
          active: _flipV,
          onTap: _image == null ? null : _toggleFlipV,
        ),
        const SizedBox(width: 6),
        _IconChip(
          icon: LucideIcons.rotateCcw,
          tooltip: rtl ? 'بازنشانی' : 'Reset all',
          onTap: _image == null ? null : _resetAll,
        ),
        const SizedBox(width: 10),
        PressScale(
          onTap: (_image == null || _saving) ? null : _save,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: c.brandPrimary,
              borderRadius: BriskRadius.sm,
            ),
            child: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(
                    rtl ? 'ذخیره' : 'Save',
                    style: BriskType.labelStrong(
                      isPersian: rtl,
                      color: c.brandOnPrimary,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildCanvasArea(BriskColors c, bool rtl) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.2,
          color: Color(0xFFB3C0D4),
        ),
      );
    }
    if (_loadError != null || _image == null) {
      return Center(
        child: Text(
          _loadError ?? (rtl ? 'تصویر در دسترس نیست' : 'Image unavailable'),
          style: BriskType.bodyCompact(
            isPersian: rtl,
            color: const Color(0xFFB3C0D4),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (_, constraints) {
        final boxSize = Size(constraints.maxWidth, constraints.maxHeight);
        final imgRect = _fitImageRect(boxSize);

        return MouseRegion(
          cursor: _tool == _PhotoTool.draw
              ? SystemMouseCursors.precise
              : (_tool == _PhotoTool.crop
                  ? SystemMouseCursors.grab
                  : SystemMouseCursors.basic),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (d) => _onPanStart(d, imgRect),
            onPanUpdate: (d) => _onPanUpdate(d, imgRect),
            onPanEnd: _onPanEnd,
            child: CustomPaint(
              size: boxSize,
              painter: _PhotoEditorPainter(
                image: _image!,
                imgRect: imgRect,
                quarterTurns: _quarterTurns,
                flipH: _flipH,
                flipV: _flipV,
                colorMatrix: _buildColorMatrix(),
                strokes: _strokes,
                crop: _crop,
                showCropOverlay: _tool == _PhotoTool.crop,
                accent: c.glacierAccent,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildToolControls(BriskColors c, bool rtl) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 140),
      child: switch (_tool) {
        _PhotoTool.crop => Row(
            key: const ValueKey('tool-crop'),
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final preset in _CropAspect.values) ...[
                _PillOption(
                  label: preset == _CropAspect.free && rtl
                      ? 'آزاد'
                      : BriskDigits.localize(preset.label, isPersian: rtl),
                  selected: _aspect == preset,
                  accent: c.brandPrimary,
                  isRtl: rtl,
                  onTap: () => setState(() => _applyAspect(preset)),
                ),
                if (preset != _CropAspect.values.last)
                  const SizedBox(width: BriskSpacing.sp8),
              ],
            ],
          ),
        _PhotoTool.adjust => Row(
            key: const ValueKey('tool-adjust'),
            children: [
              Expanded(
                child: _AdjustSlider(
                  label: rtl ? 'روشنایی' : 'Brightness',
                  value: _brightness,
                  accent: c.glacierAccent,
                  isRtl: rtl,
                  onChanged: (v) => setState(() => _brightness = v),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: _AdjustSlider(
                  label: rtl ? 'کنتراست' : 'Contrast',
                  value: _contrast,
                  accent: c.glacierAccent,
                  isRtl: rtl,
                  onChanged: (v) => setState(() => _contrast = v),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: _AdjustSlider(
                  label: rtl ? 'اشباع رنگ' : 'Saturation',
                  value: _saturation,
                  accent: c.glacierAccent,
                  isRtl: rtl,
                  onChanged: (v) => setState(() => _saturation = v),
                ),
              ),
            ],
          ),
        _PhotoTool.draw => Row(
            key: const ValueKey('tool-draw'),
            children: [
              for (final color in _kBrushSwatches) ...[
                GestureDetector(
                  onTap: () => setState(() => _brushColor = color),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _brushColor == color
                            ? c.glacierAccent
                            : const Color(0xFF475569),
                        width: _brushColor == color ? 2.5 : 1.0,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: BriskSpacing.sp8),
              ],
              const SizedBox(width: BriskSpacing.sp8),
              const Icon(
                LucideIcons.paintbrush,
                size: 16,
                color: Color(0xFFB3C0D4),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 7),
                    activeTrackColor: c.glacierAccent,
                    inactiveTrackColor: const Color(0xFF2B3548),
                    thumbColor: Colors.white,
                  ),
                  child: Slider(
                    value: _brushSize,
                    min: 2.0,
                    max: 24.0,
                    onChanged: (v) => setState(() => _brushSize = v),
                  ),
                ),
              ),
              _IconChip(
                icon: LucideIcons.undo2,
                tooltip: rtl ? 'واگرد' : 'Undo',
                onTap: _strokes.isEmpty
                    ? null
                    : () => setState(() => _strokes.removeLast()),
              ),
              const SizedBox(width: 6),
              _IconChip(
                icon: LucideIcons.trash2,
                tooltip: rtl ? 'پاک کردن همه' : 'Clear strokes',
                onTap: _strokes.isEmpty
                    ? null
                    : () => setState(() => _strokes.clear()),
              ),
            ],
          ),
      },
    );
  }

  Widget _buildModeBar(BriskColors c, bool rtl) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF0D1117),
        borderRadius: BriskRadius.md,
        border: Border.all(color: const Color(0xFF222B3A)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _EditorTab(
              icon: LucideIcons.crop,
              label: rtl ? 'برش' : 'Crop',
              selected: _tool == _PhotoTool.crop,
              accent: c.brandPrimary,
              isRtl: rtl,
              onTap: () => setState(() => _tool = _PhotoTool.crop),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _EditorTab(
              icon: LucideIcons.slidersHorizontal,
              label: rtl ? 'تنظیمات' : 'Adjust',
              selected: _tool == _PhotoTool.adjust,
              accent: c.brandPrimary,
              isRtl: rtl,
              onTap: () => setState(() => _tool = _PhotoTool.adjust),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _EditorTab(
              icon: LucideIcons.penTool,
              label: rtl ? 'نقاشی' : 'Draw',
              selected: _tool == _PhotoTool.draw,
              accent: c.brandPrimary,
              isRtl: rtl,
              onTap: () => setState(() => _tool = _PhotoTool.draw),
            ),
          ),
        ],
      ),
    );
  }
}

class _PhotoEditorPainter extends CustomPainter {
  const _PhotoEditorPainter({
    required this.image,
    required this.imgRect,
    required this.quarterTurns,
    required this.flipH,
    required this.flipV,
    required this.colorMatrix,
    required this.strokes,
    required this.crop,
    required this.showCropOverlay,
    required this.accent,
  });

  final ui.Image image;
  final Rect imgRect;
  final int quarterTurns;
  final bool flipH;
  final bool flipV;
  final List<double> colorMatrix;
  final List<_DrawStroke> strokes;
  final Rect crop;
  final bool showCropOverlay;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final cropPx = Rect.fromLTRB(
      imgRect.left + crop.left * imgRect.width,
      imgRect.top + crop.top * imgRect.height,
      imgRect.left + crop.right * imgRect.width,
      imgRect.top + crop.bottom * imgRect.height,
    );

    canvas.save();
    if (!showCropOverlay) {
      canvas.clipRect(cropPx);
    }

    // Draw oriented & color-filtered image into imgRect.
    canvas.save();
    canvas.translate(imgRect.center.dx, imgRect.center.dy);
    if (quarterTurns != 0) {
      canvas.rotate(quarterTurns * math.pi / 2.0);
    }
    if (flipH || flipV) {
      canvas.scale(flipH ? -1.0 : 1.0, flipV ? -1.0 : 1.0);
    }
    final unrotW = quarterTurns.isOdd ? imgRect.height : imgRect.width;
    final unrotH = quarterTurns.isOdd ? imgRect.width : imgRect.height;
    final src = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    final dst = Rect.fromCenter(center: Offset.zero, width: unrotW, height: unrotH);
    final paint = Paint()
      ..filterQuality = ui.FilterQuality.medium
      ..colorFilter = ColorFilter.matrix(colorMatrix);
    canvas.drawImageRect(image, src, dst, paint);
    canvas.restore();

    // Draw brush strokes in normalized oriented image space.
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      final sw = math.max(1.5, stroke.widthFraction * imgRect.width);
      final sp = Paint()
        ..color = stroke.color
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..strokeWidth = sw;
      if (stroke.points.length == 1) {
        final pt = Offset(
          imgRect.left + stroke.points.first.dx * imgRect.width,
          imgRect.top + stroke.points.first.dy * imgRect.height,
        );
        canvas.drawCircle(pt, sw / 2.0, Paint()..color = stroke.color);
      } else {
        final path = Path()
          ..moveTo(
            imgRect.left + stroke.points.first.dx * imgRect.width,
            imgRect.top + stroke.points.first.dy * imgRect.height,
          );
        for (var i = 1; i < stroke.points.length; i++) {
          final pt = stroke.points[i];
          path.lineTo(
            imgRect.left + pt.dx * imgRect.width,
            imgRect.top + pt.dy * imgRect.height,
          );
        }
        canvas.drawPath(path, sp);
      }
    }
    canvas.restore();

    if (showCropOverlay) {
      // Dim outside crop area.
      final scrimPath = Path.combine(
        PathOperation.difference,
        Path()..addRect(imgRect),
        Path()..addRect(cropPx),
      );
      canvas.drawPath(scrimPath, Paint()..color = const Color(0x9E000000));

      // Subtle rule-of-thirds grid.
      final gridPaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.28)
        ..strokeWidth = 0.8;
      for (var i = 1; i <= 2; i++) {
        final gx = cropPx.left + cropPx.width * (i / 3.0);
        final gy = cropPx.top + cropPx.height * (i / 3.0);
        canvas.drawLine(Offset(gx, cropPx.top), Offset(gx, cropPx.bottom), gridPaint);
        canvas.drawLine(Offset(cropPx.left, gy), Offset(cropPx.right, gy), gridPaint);
      }

      // Outer border.
      canvas.drawRect(
        cropPx,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = Colors.white.withValues(alpha: 0.90),
      );

      // L-bracket corner handles.
      final handlePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round
        ..color = accent;
      const arm = 18.0;
      void drawCorner(Offset c, double sx, double sy) {
        final p = Path()
          ..moveTo(c.dx + sx * arm, c.dy)
          ..lineTo(c.dx, c.dy)
          ..lineTo(c.dx, c.dy + sy * arm);
        canvas.drawPath(p, handlePaint);
      }

      drawCorner(cropPx.topLeft, 1, 1);
      drawCorner(cropPx.topRight, -1, 1);
      drawCorner(cropPx.bottomLeft, 1, -1);
      drawCorner(cropPx.bottomRight, -1, -1);
    }
  }

  @override
  bool shouldRepaint(covariant _PhotoEditorPainter oldDelegate) => true;
}

// =============================================================================
// Video Editor (ffmpeg trim / mute / optional 720p compress)
// =============================================================================

class _VideoEditorDialog extends StatefulWidget {
  const _VideoEditorDialog({required this.item, required this.isRtl});

  final MediaDraftItem item;
  final bool isRtl;

  @override
  State<_VideoEditorDialog> createState() => _VideoEditorDialogState();
}

class _VideoEditorDialogState extends State<_VideoEditorDialog> {
  String? _ffmpegPath;
  String? _ffprobePath;

  double _durationSec = 0.0;
  double _startSec = 0.0;
  double _endSec = 0.0;
  int _videoWidth = 0;
  int _videoHeight = 0;
  int _fileSizeBytes = 0;

  bool _probing = true;
  bool _muteAudio = false;
  bool _compress720p = false;
  bool _saving = false;
  double? _progress;
  String? _notice;

  Directory? _thumbDir;
  final List<String> _thumbPaths = [];
  String? _activePreviewPath;
  Process? _activeProcess;

  @override
  void initState() {
    super.initState();
    _initToolsAndProbe();
  }

  @override
  void dispose() {
    _activeProcess?.kill();
    final dir = _thumbDir;
    _thumbDir = null;
    if (dir != null) {
      dir.delete(recursive: true).catchError((_) => dir);
    }
    super.dispose();
  }

  Future<String?> _findBinary(String name) async {
    final candidates = [
      '/opt/homebrew/bin/$name',
      '/usr/local/bin/$name',
      name,
    ];
    for (final c in candidates) {
      if (c.contains('/')) {
        if (await File(c).exists()) return c;
      } else {
        try {
          final res = await Process.run('which', [c]);
          if (res.exitCode == 0) {
            final found = (res.stdout as String).trim();
            if (found.isNotEmpty) return found;
          }
        } catch (_) {}
      }
    }
    return null;
  }

  Future<void> _initToolsAndProbe() async {
    try {
      final f = File(widget.item.path);
      if (await f.exists()) {
        _fileSizeBytes = await f.length();
      }
    } catch (_) {}

    _ffmpegPath = await _findBinary('ffmpeg');
    _ffprobePath = await _findBinary('ffprobe');

    if (_ffprobePath != null) {
      try {
        final res = await Process.run(_ffprobePath!, [
          '-v',
          'error',
          '-show_entries',
          'format=duration:stream=codec_type,width,height',
          '-of',
          'json',
          widget.item.path,
        ]);
        if (res.exitCode == 0) {
          final map = jsonDecode(res.stdout as String) as Map<String, dynamic>;
          final format = map['format'] as Map<String, dynamic>?;
          final durStr = format?['duration']?.toString();
          final dur = durStr != null ? double.tryParse(durStr) : null;
          if (dur != null && dur > 0) _durationSec = dur;
          final streams = map['streams'] as List<dynamic>?;
          if (streams != null) {
            for (final s in streams) {
              if (s is Map && s['codec_type'] == 'video') {
                _videoWidth = (s['width'] as num?)?.toInt() ?? 0;
                _videoHeight = (s['height'] as num?)?.toInt() ?? 0;
                break;
              }
            }
          }
        }
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() {
      if (_durationSec <= 0) _durationSec = 0;
      _startSec = 0;
      _endSec = _durationSec;
      _probing = false;
      if (_ffmpegPath == null) {
        _notice = widget.isRtl
            ? 'ابزار ffmpeg یافت نشد. می‌توانید ویدیوی اصلی را بدون تغییر ارسال کنید.'
            : 'ffmpeg was not found on this device. You can send the original video as-is.';
      }
    });

    if (_ffmpegPath != null && _durationSec > 0) {
      _extractThumbnails();
    }
  }

  Future<void> _extractThumbnails() async {
    final ffmpeg = _ffmpegPath;
    if (ffmpeg == null || _durationSec <= 0) return;
    try {
      final dir = await Directory.systemTemp.createTemp('brisk_vthumbs_');
      if (!mounted) {
        await dir.delete(recursive: true).catchError((_) => dir);
        return;
      }
      _thumbDir = dir;
      const count = 8;
      for (var i = 0; i < count; i++) {
        if (!mounted) {
          _thumbDir = null;
          await dir.delete(recursive: true).catchError((_) => dir);
          return;
        }
        final t = (_durationSec * (i + 0.5) / count).clamp(0.0, _durationSec);
        final out = '${dir.path}/f_$i.jpg';
        final res = await Process.run(ffmpeg, [
          '-y',
          '-ss',
          t.toStringAsFixed(2),
          '-i',
          widget.item.path,
          '-frames:v',
          '1',
          '-vf',
          'scale=320:-1',
          '-q:v',
          '4',
          out,
        ]);
        if (res.exitCode == 0 && await File(out).exists() && mounted) {
          setState(() {
            _thumbPaths.add(out);
            _activePreviewPath ??= out;
          });
        }
      }
    } catch (_) {}
  }

  void _updatePreviewForTime(double sec) {
    if (_thumbPaths.isEmpty || _durationSec <= 0) return;
    final idx = ((sec / _durationSec) * _thumbPaths.length)
        .floor()
        .clamp(0, _thumbPaths.length - 1);
    final candidate = _thumbPaths[idx];
    if (_activePreviewPath != candidate) {
      setState(() => _activePreviewPath = candidate);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final ffmpeg = _ffmpegPath;
    if (ffmpeg == null) {
      _returnOriginalWithNotice(
        widget.isRtl
            ? 'ffmpeg نصب نیست — ویدیوی اصلی انتخاب شد.'
            : 'ffmpeg not found — using original video.',
      );
      return;
    }

    setState(() {
      _saving = true;
      _progress = 0.0;
      _notice = null;
    });

    final outPath =
        '${Directory.systemTemp.path}/brisk_edited_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final trimmedDuration = math.max(0.1, _endSec - _startSec);

    final args = <String>['-y'];
    if (_durationSec > 0 && _startSec > 0.05) {
      args.addAll(['-ss', _startSec.toStringAsFixed(3)]);
    }
    if (_durationSec > 0 && _endSec > 0.05 && _endSec < _durationSec - 0.05) {
      args.addAll(['-to', _endSec.toStringAsFixed(3)]);
    }
    args.addAll(['-i', widget.item.path]);

    if (_compress720p) {
      args.addAll([
        '-vf',
        "scale='min(1280,iw)':-2",
        '-c:v',
        'libx264',
        '-preset',
        'fast',
        '-crf',
        '26',
        '-pix_fmt',
        'yuv420p',
      ]);
    } else {
      args.addAll([
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-crf',
        '22',
        '-pix_fmt',
        'yuv420p',
      ]);
    }

    if (_muteAudio) {
      args.add('-an');
    } else {
      args.addAll(['-c:a', 'aac', '-b:a', '128k']);
    }

    args.addAll(['-movflags', '+faststart', outPath]);

    try {
      final proc = await Process.start(ffmpeg, args);
      _activeProcess = proc;

      final timeRegex = RegExp(r'time=(\d+):(\d+):(\d+\.?\d*)');
      proc.stderr.transform(utf8.decoder).listen((chunk) {
        final match = timeRegex.firstMatch(chunk);
        if (match != null && mounted && _durationSec > 0) {
          final h = double.tryParse(match.group(1)!) ?? 0;
          final m = double.tryParse(match.group(2)!) ?? 0;
          final s = double.tryParse(match.group(3)!) ?? 0;
          final elapsed = h * 3600 + m * 60 + s;
          setState(() {
            _progress = (elapsed / trimmedDuration).clamp(0.0, 0.99);
          });
        }
      });

      final exitCode = await proc.exitCode;
      _activeProcess = null;
      if (!mounted) {
        await cleanupBriskEditedTempFiles([outPath]);
        return;
      }

      final exists = await File(outPath).exists();
      if (!mounted) {
        if (exists) await cleanupBriskEditedTempFiles([outPath]);
        return;
      }
      if (exitCode == 0 && exists) {
        Navigator.of(context).pop(outPath);
      } else {
        if (exists) await cleanupBriskEditedTempFiles([outPath]);
        _returnOriginalWithNotice(
          widget.isRtl
              ? 'ویرایش ویدیو ناموفق بود — ویدیوی اصلی حفظ شد.'
              : 'Video processing failed — keeping original video.',
        );
      }
    } catch (_) {
      await cleanupBriskEditedTempFiles([outPath]);
      if (!mounted) return;
      _returnOriginalWithNotice(
        widget.isRtl
            ? 'اجرای ffmpeg ناموفق بود — ویدیوی اصلی حفظ شد.'
            : 'Could not run ffmpeg — keeping original video.',
      );
    }
  }

  void _returnOriginalWithNotice(String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
    Navigator.of(context).pop(widget.item.path);
  }

  String _formatTime(double seconds, {required bool isRtl}) {
    final total = seconds.clamp(0.0, 86400.0);
    final mins = total ~/ 60;
    final secs = total % 60;
    final raw =
        '${mins.toString().padLeft(2, '0')}:${secs.toStringAsFixed(1).padLeft(4, '0')}';
    return BriskDigits.localize(raw, isPersian: isRtl);
  }

  String _formatBytes(int bytes, {required bool isRtl}) {
    if (bytes <= 0) return '';
    final raw = bytes < 1024 * 1024
        ? '${(bytes / 1024).toStringAsFixed(1)} KB'
        : '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    return BriskDigits.localize(raw, isPersian: isRtl);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final rtl = widget.isRtl;
    final size = MediaQuery.sizeOf(context);
    final trimDur = math.max(0.0, _endSec - _startSec);
    final canEditVideo = !_saving && _ffmpegPath != null;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (!_saving) Navigator.of(context).pop();
        },
      },
      child: Directionality(
        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
        child: Material(
          color: Colors.transparent,
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: (size.width - 48).clamp(340.0, 720.0),
                maxHeight: (size.height - 48).clamp(380.0, 620.0),
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF161B22),
                  borderRadius: BriskRadius.lg,
                  border: Border.all(
                    color: const Color(0xFF2B3548),
                    width: 1.0,
                  ),
                ),
                padding: const EdgeInsets.all(18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(c, rtl),
                    const SizedBox(height: 14),
                    _buildPreview(c, rtl),
                    const SizedBox(height: 14),
                    if (_notice != null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: BriskSpacing.sp12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: c.statusWarningSubtle,
                          borderRadius: BriskRadius.sm,
                          border: Border.all(
                            color: c.statusWarningBorder,
                            width: 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              LucideIcons.info,
                              color: c.statusWarning,
                              size: 16,
                            ),
                            const SizedBox(width: BriskSpacing.sp8),
                            Expanded(
                              child: Text(
                                _notice!,
                                style: BriskType.caption(
                                  isPersian: rtl,
                                  color: c.statusWarning,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp12),
                    ],
                    if (_durationSec > 0) ...[
                      _buildTrimTimeline(c, rtl),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _MetaChip(
                            label: rtl ? 'شروع' : 'Start',
                            value: _formatTime(_startSec, isRtl: rtl),
                            isRtl: rtl,
                          ),
                          _MetaChip(
                            label: rtl ? 'مدت' : 'Duration',
                            value: _formatTime(trimDur, isRtl: rtl),
                            accent: c.glacierAccent,
                            isRtl: rtl,
                          ),
                          _MetaChip(
                            label: rtl ? 'پایان' : 'End',
                            value: _formatTime(_endSec, isRtl: rtl),
                            isRtl: rtl,
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: _TogglePill(
                            icon: _muteAudio
                                ? LucideIcons.volumeX
                                : LucideIcons.volume2,
                            label: rtl ? 'بی‌صدا کردن' : 'Mute audio',
                            selected: _muteAudio,
                            accent: c.glacierAccent,
                            isRtl: rtl,
                            onTap: canEditVideo
                                ? () => setState(() => _muteAudio = !_muteAudio)
                                : null,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _TogglePill(
                            icon: LucideIcons.minimize2,
                            label: rtl
                                ? 'فشرده‌سازی ۷۲۰p'
                                : 'Compress to 720p',
                            selected: _compress720p,
                            accent: c.glacierAccent,
                            isRtl: rtl,
                            onTap: canEditVideo
                                ? () => setState(
                                      () => _compress720p = !_compress720p,
                                    )
                                : null,
                          ),
                        ),
                      ],
                    ),
                    if (_saving) ...[
                      const SizedBox(height: 14),
                      ClipRRect(
                        borderRadius: BriskRadius.full,
                        child: LinearProgressIndicator(
                          value: _progress,
                          minHeight: 5,
                          backgroundColor: const Color(0xFF2B3548),
                          valueColor: AlwaysStoppedAnimation<Color>(
                            c.brandPrimary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BriskColors c, bool rtl) {
    return Row(
      children: [
        PressScale(
          onTap: () {
            _activeProcess?.kill();
            Navigator.of(context).pop();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: const Color(0xFF212936),
              borderRadius: BriskRadius.sm,
              border: Border.all(color: const Color(0xFF313D52)),
            ),
            child: Text(
              rtl ? 'انصراف' : 'Cancel',
              style: BriskType.caption(
                isPersian: rtl,
                color: const Color(0xFFD5DEEC),
                weight: FontWeight.w600,
              ),
            ),
          ),
        ),
        Expanded(
          child: Text(
            rtl ? 'ویرایش ویدیو' : 'Edit Video',
            textAlign: TextAlign.center,
            style: BriskType.sectionTitle(
              isPersian: rtl,
              color: Colors.white,
              weight: FontWeight.w700,
            ),
          ),
        ),
        PressScale(
          onTap: (_probing || _saving) ? null : _save,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: c.brandPrimary,
              borderRadius: BriskRadius.sm,
            ),
            child: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(
                    rtl ? 'ذخیره' : 'Save',
                    style: BriskType.labelStrong(
                      isPersian: rtl,
                      color: c.brandOnPrimary,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildPreview(BriskColors c, bool rtl) {
    final sizeLabel = _formatBytes(_fileSizeBytes, isRtl: rtl);
    final resLabel = (_videoWidth > 0 && _videoHeight > 0)
        ? BriskDigits.localize('$_videoWidth×$_videoHeight', isPersian: rtl)
        : '';

    return Container(
      height: 220,
      decoration: BoxDecoration(
        color: const Color(0xFF0D1117),
        borderRadius: BriskRadius.md,
        border: Border.all(color: const Color(0xFF222B3A)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_activePreviewPath != null)
            Image.file(
              File(_activePreviewPath!),
              fit: BoxFit.contain,
              gaplessPlayback: true,
            )
          else
            Center(
              child: _probing
                  ? const CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Color(0xFFB3C0D4),
                    )
                  : Icon(
                      LucideIcons.video,
                      size: 46,
                      color: c.glacierAccent,
                    ),
            ),
          Positioned(
            bottom: 10,
            left: 12,
            right: 12,
            child: Row(
              children: [
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: c.mediaTimestampPill,
                      borderRadius: BriskRadius.sm,
                    ),
                    child: Text(
                      widget.item.filename,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.caption(
                        color: Colors.white,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const Spacer(),
                if (resLabel.isNotEmpty || sizeLabel.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: BriskSpacing.sp8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: c.mediaTimestampPill,
                      borderRadius: BriskRadius.sm,
                    ),
                    child: Text(
                      [resLabel, sizeLabel]
                          .where((s) => s.isNotEmpty)
                          .join(' · '),
                      textDirection: TextDirection.ltr,
                      style: BriskType.micro(
                        isPersian: rtl,
                        color: const Color(0xFFD5DEEC),
                        tabular: true,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTrimTimeline(BriskColors c, bool rtl) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: LayoutBuilder(
        builder: (_, constraints) {
          final width = constraints.maxWidth;
          const handleW = 14.0;
          final usableW = math.max(1.0, width - handleW * 2);
          final startFrac = (_startSec / _durationSec).clamp(0.0, 1.0);
          final endFrac = (_endSec / _durationSec).clamp(0.0, 1.0);
          final leftX = startFrac * usableW;
          final rightX = endFrac * usableW + handleW;
          final minGapSec = math.min(0.5, _durationSec * 0.05);

          return SizedBox(
            height: 54,
            child: Stack(
              children: [
                // Filmstrip background
                Positioned.fill(
                  child: ClipRRect(
                    borderRadius: BriskRadius.sm,
                    child: Container(
                      color: const Color(0xFF1F2734),
                      child: _thumbPaths.isEmpty
                          ? const SizedBox.expand()
                          : Row(
                              children: [
                                for (final path in _thumbPaths)
                                  Expanded(
                                    child: Image.file(
                                      File(path),
                                      fit: BoxFit.cover,
                                      height: 54,
                                      gaplessPlayback: true,
                                    ),
                                  ),
                              ],
                            ),
                    ),
                  ),
                ),
                // Left dimmed region
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: leftX,
                  child: Container(
                    decoration: const BoxDecoration(
                      color: Color(0xBD0D1117),
                      borderRadius: BorderRadius.horizontal(
                        left: Radius.circular(8),
                      ),
                    ),
                  ),
                ),
                // Right dimmed region
                Positioned(
                  left: rightX + handleW,
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: Container(
                    decoration: const BoxDecoration(
                      color: Color(0xBD0D1117),
                      borderRadius: BorderRadius.horizontal(
                        right: Radius.circular(8),
                      ),
                    ),
                  ),
                ),
                // Top & bottom active borders
                Positioned(
                  left: leftX,
                  width: math.max(0.0, rightX + handleW - leftX),
                  top: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BriskRadius.sm,
                        border: Border.all(color: c.glacierAccent, width: 2.5),
                      ),
                    ),
                  ),
                ),
                // Start handle
                Positioned(
                  left: leftX,
                  top: 0,
                  bottom: 0,
                  width: handleW,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeLeftRight,
                    child: GestureDetector(
                      onHorizontalDragUpdate: (d) {
                        final deltaSec = (d.delta.dx / usableW) * _durationSec;
                        final next = (_startSec + deltaSec)
                            .clamp(0.0, _endSec - minGapSec);
                        setState(() => _startSec = next);
                        _updatePreviewForTime(next);
                      },
                      child: Container(
                        decoration: BoxDecoration(
                          color: c.glacierAccent,
                          borderRadius: const BorderRadius.horizontal(
                            left: Radius.circular(8),
                          ),
                        ),
                        child: const Center(
                          child: SizedBox(
                            width: 2.5,
                            height: 20,
                            child: ColoredBox(color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // End handle
                Positioned(
                  left: rightX,
                  top: 0,
                  bottom: 0,
                  width: handleW,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeLeftRight,
                    child: GestureDetector(
                      onHorizontalDragUpdate: (d) {
                        final deltaSec = (d.delta.dx / usableW) * _durationSec;
                        final next = (_endSec + deltaSec)
                            .clamp(_startSec + minGapSec, _durationSec);
                        setState(() => _endSec = next);
                        _updatePreviewForTime(next);
                      },
                      child: Container(
                        decoration: BoxDecoration(
                          color: c.glacierAccent,
                          borderRadius: const BorderRadius.horizontal(
                            right: Radius.circular(8),
                          ),
                        ),
                        child: const Center(
                          child: SizedBox(
                            width: 2.5,
                            height: 20,
                            child: ColoredBox(color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// =============================================================================
// Shared Compact Controls
// =============================================================================

class _IconChip extends StatelessWidget {
  const _IconChip({
    required this.icon,
    required this.tooltip,
    this.active = false,
    this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: PressScale(
        enabled: enabled,
        onTap: onTap,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: active
                ? c.surfaceSelected
                : (enabled ? const Color(0xFF212936) : const Color(0xFF1A202B)),
            borderRadius: BriskRadius.sm,
            border: Border.all(
              color: active ? c.borderSelected : const Color(0xFF313D52),
            ),
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 16,
            color: enabled
                ? (active ? c.glacierAccent : const Color(0xFFE2E8F0))
                : const Color(0xFF5A6577),
          ),
        ),
      ),
    );
  }
}

class _PillOption extends StatelessWidget {
  const _PillOption({
    required this.label,
    required this.selected,
    required this.accent,
    required this.isRtl,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accent;
  final bool isRtl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? accent : const Color(0xFF212936),
          borderRadius: BriskRadius.full,
          border: Border.all(
            color: selected ? accent : const Color(0xFF313D52),
          ),
        ),
        child: Text(
          label,
          style: BriskType.caption(
            isPersian: isRtl,
            color: selected ? Colors.white : const Color(0xFFD5DEEC),
            weight: selected ? FontWeight.w600 : FontWeight.w500,
            tabular: true,
          ),
        ),
      ),
    );
  }
}

class _EditorTab extends StatelessWidget {
  const _EditorTab({
    required this.icon,
    required this.label,
    required this.selected,
    required this.accent,
    required this.isRtl,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final Color accent;
  final bool isRtl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: selected ? accent : Colors.transparent,
          borderRadius: BriskRadius.sm,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: selected ? Colors.white : const Color(0xFF9BA9BF),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: BriskType.labelStrong(
                isPersian: isRtl,
                color: selected ? Colors.white : const Color(0xFF9BA9BF),
                weight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AdjustSlider extends StatelessWidget {
  const _AdjustSlider({
    required this.label,
    required this.value,
    required this.accent,
    required this.isRtl,
    required this.onChanged,
  });

  final String label;
  final double value;
  final Color accent;
  final bool isRtl;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final pct = (value * 100).round();
    final pctText = BriskDigits.localize(
      pct > 0 ? '+$pct' : '$pct',
      isPersian: isRtl,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: BriskType.micro(
                isPersian: isRtl,
                color: const Color(0xFFD5DEEC),
                tabular: false,
              ),
            ),
            Text(
              pctText,
              textDirection: TextDirection.ltr,
              style: BriskType.micro(
                isPersian: isRtl,
                color: const Color(0xFF9BA9BF),
                tabular: true,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            activeTrackColor: accent,
            inactiveTrackColor: const Color(0xFF2B3548),
            thumbColor: Colors.white,
          ),
          child: Slider(
            value: value,
            min: -1.0,
            max: 1.0,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({
    required this.label,
    required this.value,
    required this.isRtl,
    this.accent,
  });

  final String label;
  final String value;
  final bool isRtl;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFF212936),
        borderRadius: BriskRadius.sm,
        border: Border.all(
          color: accent ?? const Color(0xFF313D52),
          width: 1.0,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: BriskType.micro(
              isPersian: isRtl,
              color: const Color(0xFF9BA9BF),
              tabular: false,
            ),
          ),
          Text(
            value,
            textDirection: TextDirection.ltr,
            style: BriskType.caption(
              isPersian: isRtl,
              color: accent ?? Colors.white,
              weight: FontWeight.w600,
              tabular: true,
            ),
          ),
        ],
      ),
    );
  }
}

class _TogglePill extends StatelessWidget {
  const _TogglePill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.accent,
    required this.isRtl,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final Color accent;
  final bool isRtl;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? const Color(0xFF1D304D)
                : const Color(0xFF212936),
            borderRadius: BriskRadius.md,
            border: Border.all(
              color: selected ? accent : const Color(0xFF313D52),
              width: 1.0,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? accent : const Color(0xFFD5DEEC),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.caption(
                    isPersian: isRtl,
                    color: selected ? Colors.white : const Color(0xFFD5DEEC),
                    weight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

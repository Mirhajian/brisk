import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import 'motion.dart';

// Shared semantic palette accents harmonized with BriskAccent.
const Color _kDestructiveRed = Color(0xFFE0626E);
const Color _kPositiveGreen = Color(0xFF2EA67D);

const List<String> _kMonoFallback = <String>[
  'Menlo',
  'Monaco',
  'Consolas',
  'Liberation Mono',
  'monospace',
];

const List<FontFeature> _kTabularFeatures = <FontFeature>[
  FontFeature.tabularFigures(),
];

bool _isDarkPalette(BuildContext context, BriskPalette p) =>
    Theme.of(context).brightness == Brightness.dark ||
    p.sidebarBg.computeLuminance() < 0.5;

Color _primaryText(BuildContext context, BriskPalette p) =>
    _isDarkPalette(context, p)
        ? const Color(0xFFF0F4F8)
        : const Color(0xFF141B22);

Color _secondaryText(BuildContext context, BriskPalette p) =>
    Color.alphaBlend(
      _primaryText(context, p).withValues(alpha: 0.25),
      p.mutedText,
    );

Color _subtleSurfaceBorder(BuildContext context, BriskPalette p) =>
    p.divider;

String _formatCompactNumber(double value) {
  if (!value.isFinite) return '0';
  final abs = value.abs();
  if (abs >= 1000000) {
    final scaled = value / 1000000;
    return '${_trimZero(scaled.toStringAsFixed(abs >= 10000000 ? 0 : 1))}M';
  }
  if (abs >= 10000) {
    final scaled = value / 1000;
    return '${_trimZero(scaled.toStringAsFixed(1))}K';
  }
  if (abs == abs.roundToDouble()) {
    return value.round().toString();
  }
  if (abs >= 100) return _trimZero(value.toStringAsFixed(1));
  if (abs >= 1) return _trimZero(value.toStringAsFixed(1));
  return _trimZero(value.toStringAsFixed(2));
}

String _trimZero(String text) {
  if (!text.contains('.')) return text;
  var out = text;
  while (out.endsWith('0')) {
    out = out.substring(0, out.length - 1);
  }
  if (out.endsWith('.')) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

void _copyWithFeedback(BuildContext context, String text, {String? label}) {
  if (text.isEmpty) return;
  Clipboard.setData(ClipboardData(text: text));
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final p = context.palette;
  final fg = _primaryText(context, p);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 1800),
        backgroundColor: p.surfaceElevated,
        elevation: 4,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: p.divider),
        ),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_rounded, size: 16, color: p.accent),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label == null ? 'Copied to clipboard' : 'Copied $label',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: fg),
              ),
            ),
          ],
        ),
      ),
    );
}

/// Immutable datum shared by admin donut and horizontal bar visualizations.
@immutable
class AdminChartSlice {
  const AdminChartSlice({
    required this.label,
    required this.value,
    required this.color,
    this.subtitle,
  });

  final String label;
  final double value;
  final Color color;
  final String? subtitle;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AdminChartSlice &&
        other.label == label &&
        other.value == value &&
        other.color == color &&
        other.subtitle == subtitle;
  }

  @override
  int get hashCode => Object.hash(label, value, color, subtitle);
}

/// Sleek KPI card with icon badge, quiet uppercase label, large tabular value,
/// optional subtitle/pill badge, and hover state when interactive.
class AdminStatCard extends StatefulWidget {
  const AdminStatCard({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.subtitle,
    this.badge,
    this.accentColor,
    this.badgeColor,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? subtitle;
  final String? badge;
  final Color? accentColor;
  final Color? badgeColor;
  final VoidCallback? onTap;

  @override
  State<AdminStatCard> createState() => _AdminStatCardState();
}

class _AdminStatCardState extends State<AdminStatCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = _primaryText(context, p);
    final isDark = _isDarkPalette(context, p);
    final accent = widget.accentColor ?? p.accent;
    final badgeTint = widget.badgeColor ?? accent;
    final interactive = widget.onTap != null;

    final bgColor = interactive && _hovered
        ? Color.alphaBlend(p.hoverChat, p.surfaceElevated)
        : p.surfaceElevated;
    final borderColor = interactive && _hovered
        ? accent.withValues(alpha: isDark ? 0.50 : 0.42)
        : _subtleSurfaceBorder(context, p);

    Widget card = AnimatedContainer(
      duration: BriskDurations.fast,
      curve: BriskCurves.easeOut,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
        boxShadow: interactive && _hovered
            ? [
                BoxShadow(
                  color: accent.withValues(alpha: isDark ? 0.14 : 0.08),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: isDark ? 0.18 : 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: accent.withValues(alpha: isDark ? 0.24 : 0.18),
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(widget.icon, size: 17, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.75,
                    color: p.mutedText,
                  ),
                ),
              ),
              if (widget.badge != null && widget.badge!.isNotEmpty) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: badgeTint.withValues(alpha: isDark ? 0.18 : 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      widget.badge!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: badgeTint,
                        fontFeatures: _kTabularFeatures,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              widget.value,
              maxLines: 1,
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                height: 1.08,
                letterSpacing: -0.4,
                color: fg,
                fontFeatures: _kTabularFeatures,
              ),
            ),
          ),
          if (widget.subtitle != null && widget.subtitle!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: _secondaryText(context, p),
                    ),
                  ),
                ),
                if (interactive) ...[
                  const SizedBox(width: 4),
                  AnimatedOpacity(
                    duration: BriskDurations.fast,
                    opacity: _hovered ? 1.0 : 0.45,
                    child: Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 11,
                      color: p.mutedText,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );

    if (!interactive) return card;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: card,
      ),
    );
  }
}

/// Interactive animated ring/donut chart with responsive legend placement.
class AdminMemoryDonutChart extends StatefulWidget {
  const AdminMemoryDonutChart({
    super.key,
    required this.slices,
    required this.centerLabel,
    required this.centerValue,
    this.animate = true,
    this.size = 188,
    this.strokeWidth = 22,
    this.emptyLabel = 'No data',
    this.valueFormatter,
    this.onTapSlice,
  });

  final List<AdminChartSlice> slices;
  final String centerLabel;
  final String centerValue;
  final bool animate;
  final double size;
  final double strokeWidth;
  final String emptyLabel;
  final String Function(double value)? valueFormatter;
  final ValueChanged<AdminChartSlice>? onTapSlice;

  @override
  State<AdminMemoryDonutChart> createState() => _AdminMemoryDonutChartState();
}

class _AdminMemoryDonutChartState extends State<AdminMemoryDonutChart>
    with TickerProviderStateMixin {
  late final AnimationController _sweepController;
  late final Animation<double> _sweepAnimation;
  late final AnimationController _focusController;

  int? _hoveredIndex;
  int? _selectedIndex;
  int? _lastFocusedIndex;

  int? get _activeIndex => _hoveredIndex ?? _selectedIndex;

  List<AdminChartSlice> get _visibleSlices =>
      widget.slices.where((s) => s.value.isFinite && s.value > 0).toList();

  @override
  void initState() {
    super.initState();
    _sweepController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 620),
      value: widget.animate ? 0.0 : 1.0,
    );
    _sweepAnimation = CurvedAnimation(
      parent: _sweepController,
      curve: BriskCurves.snappy,
    );
    _focusController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      value: 0.0,
    );
    if (widget.animate) {
      _sweepController.forward();
    }
  }

  @override
  void didUpdateWidget(AdminMemoryDonutChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    final validLen = _visibleSlices.length;
    if (_hoveredIndex != null && _hoveredIndex! >= validLen) {
      _hoveredIndex = null;
    }
    if (_selectedIndex != null && _selectedIndex! >= validLen) {
      _selectedIndex = null;
    }
    if (_lastFocusedIndex != null && _lastFocusedIndex! >= validLen) {
      _lastFocusedIndex = null;
    }
    if (oldWidget.animate != widget.animate && !widget.animate) {
      _sweepController.value = 1.0;
    } else if (widget.animate &&
        oldWidget.slices.isEmpty &&
        widget.slices.isNotEmpty) {
      // Animate only on initial data arrival so periodic sync updates never flicker the ring.
      _sweepController.forward(from: 0.0);
    }
  }

  bool _listEquals(List<AdminChartSlice> a, List<AdminChartSlice> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _sweepController.dispose();
    _focusController.dispose();
    super.dispose();
  }

  void _setActive({int? hovered, int? selected, bool updateSelected = false}) {
    final nextHovered = hovered;
    final nextSelected = updateSelected ? selected : _selectedIndex;
    final nextActive = nextHovered ?? nextSelected;
    if (nextHovered == _hoveredIndex && nextSelected == _selectedIndex) return;

    setState(() {
      _hoveredIndex = nextHovered;
      _selectedIndex = nextSelected;
      if (nextActive != null) {
        _lastFocusedIndex = nextActive;
      }
    });

    if (nextActive != null) {
      _focusController.forward(from: _focusController.value == 1.0 ? 0.0 : _focusController.value);
    } else {
      _focusController.reverse();
    }
  }

  int? _hitTestSlice(Offset localPos, double dimension, List<AdminChartSlice> slices) {
    if (slices.isEmpty) return null;
    final total = slices.fold<double>(0.0, (sum, s) => sum + s.value);
    if (total <= 0) return null;

    final center = Offset(dimension / 2, dimension / 2);
    final delta = localPos - center;
    final distance = delta.distance;
    final maxRadius = (dimension / 2) - 4;
    final baseRadius = maxRadius - widget.strokeWidth * 0.65;
    final hitInner = baseRadius - widget.strokeWidth * 0.9;
    final hitOuter = baseRadius + widget.strokeWidth * 0.95;

    if (distance < hitInner || distance > hitOuter) return null;

    var angle = math.atan2(delta.dy, delta.dx) + (math.pi / 2);
    if (angle < 0) angle += math.pi * 2;

    final visualSweeps = _computeVisualSweeps(slices, total);
    var cursor = 0.0;
    for (var i = 0; i < slices.length; i++) {
      final sweep = visualSweeps[i];
      if (angle >= cursor && angle <= cursor + sweep) {
        return i;
      }
      cursor += sweep;
    }
    return slices.length - 1;
  }

  String _formatValue(double v) =>
      widget.valueFormatter?.call(v) ?? _formatCompactNumber(v);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = _primaryText(context, p);
    final isDark = _isDarkPalette(context, p);
    final slices = _visibleSlices;
    final total = slices.fold<double>(0.0, (sum, s) => sum + s.value);
    final activeIdx = _activeIndex;
    final activeSlice =
        activeIdx != null && activeIdx < slices.length ? slices[activeIdx] : null;

    final centerTopLabel =
        activeSlice != null ? activeSlice.label : widget.centerLabel;
    final centerMainValue = activeSlice != null
        ? _formatValue(activeSlice.value)
        : widget.centerValue;
    final centerPct = activeSlice != null && total > 0
        ? '${((activeSlice.value / total) * 100).toStringAsFixed(1)}%'
        : null;

    final trackColor = isDark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.06);

    Widget buildDonut(double dimension) {
      return SizedBox.square(
        dimension: dimension,
        child: MouseRegion(
          cursor: slices.isEmpty ? SystemMouseCursors.basic : SystemMouseCursors.click,
          onHover: (event) {
            final idx = _hitTestSlice(event.localPosition, dimension, slices);
            _setActive(hovered: idx);
          },
          onExit: (_) => _setActive(hovered: null),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) {
              final idx = _hitTestSlice(details.localPosition, dimension, slices);
              if (idx == null) {
                _setActive(hovered: _hoveredIndex, selected: null, updateSelected: true);
                return;
              }
              final nextSel = _selectedIndex == idx ? null : idx;
              _setActive(
                hovered: _hoveredIndex,
                selected: nextSel,
                updateSelected: true,
              );
              widget.onTapSlice?.call(slices[idx]);
            },
            child: Stack(
              alignment: Alignment.center,
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    size: Size.square(dimension),
                    painter: _DonutChartPainter(
                      slices: slices,
                      total: total,
                      sweepProgress: _sweepAnimation,
                      focusProgress: _focusController,
                      activeIndex: activeIdx ?? _lastFocusedIndex,
                      hasActive: activeIdx != null,
                      strokeWidth: widget.strokeWidth,
                      trackColor: trackColor,
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(widget.strokeWidth + 16),
                  child: AnimatedSwitcher(
                    duration: BriskDurations.fast,
                    switchInCurve: BriskCurves.easeOut,
                    switchOutCurve: Curves.easeIn,
                    child: Column(
                      key: ValueKey<String>('$centerTopLabel|$centerMainValue|$centerPct'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          slices.isEmpty ? widget.emptyLabel : centerTopLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.4,
                            color: activeSlice != null ? activeSlice.color : p.mutedText,
                          ),
                        ),
                        const SizedBox(height: 3),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            slices.isEmpty ? '—' : centerMainValue,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              height: 1.05,
                              color: fg,
                              fontFeatures: _kTabularFeatures,
                            ),
                          ),
                        ),
                        if (centerPct != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            centerPct,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: p.mutedText,
                              fontFeatures: _kTabularFeatures,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget buildLegend() {
      if (slices.isEmpty) {
        return Text(
          widget.emptyLabel,
          style: TextStyle(fontSize: 12.5, color: p.mutedText),
        );
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < slices.length; i++)
            _DonutLegendRow(
              slice: slices[i],
              percentage: total > 0 ? (slices[i].value / total) * 100 : 0.0,
              valueText: _formatValue(slices[i].value),
              isActive: activeIdx == i,
              isDimmed: activeIdx != null && activeIdx != i,
              onHoverChanged: (hovering) {
                _setActive(hovered: hovering ? i : null);
              },
              onTap: () {
                final nextSel = _selectedIndex == i ? null : i;
                _setActive(
                  hovered: _hoveredIndex,
                  selected: nextSel,
                  updateSelected: true,
                );
                widget.onTapSlice?.call(slices[i]);
              },
            ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 520.0;
        final donutSize = math.min(widget.size, math.max(120.0, maxW - 16));
        final sideBySide = maxW >= 420 && slices.isNotEmpty;

        if (sideBySide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              buildDonut(donutSize),
              const SizedBox(width: 24),
              Expanded(child: buildLegend()),
            ],
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            buildDonut(donutSize),
            if (slices.isNotEmpty) ...[
              const SizedBox(height: 16),
              buildLegend(),
            ],
          ],
        );
      },
    );
  }
}

class _DonutLegendRow extends StatelessWidget {
  const _DonutLegendRow({
    required this.slice,
    required this.percentage,
    required this.valueText,
    required this.isActive,
    required this.isDimmed,
    required this.onHoverChanged,
    required this.onTap,
  });

  final AdminChartSlice slice;
  final double percentage;
  final String valueText;
  final bool isActive;
  final bool isDimmed;
  final ValueChanged<bool> onHoverChanged;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = _primaryText(context, p);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onHoverChanged(true),
      onExit: (_) => onHoverChanged(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedOpacity(
          duration: BriskDurations.fast,
          opacity: isDimmed ? 0.52 : 1.0,
          child: AnimatedContainer(
            duration: BriskDurations.fast,
            curve: BriskCurves.easeOut,
            margin: const EdgeInsets.symmetric(vertical: 2),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: isActive ? p.hoverChat : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isActive
                    ? slice.color.withValues(alpha: 0.35)
                    : Colors.transparent,
              ),
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: BriskDurations.fast,
                  width: isActive ? 11 : 9,
                  height: isActive ? 11 : 9,
                  decoration: BoxDecoration(
                    color: slice.color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        slice.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                          color: fg,
                        ),
                      ),
                      if (slice.subtitle != null && slice.subtitle!.isNotEmpty)
                        Text(
                          slice.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: p.mutedText,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  valueText,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: fg,
                    fontFeatures: _kTabularFeatures,
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 48,
                  child: Text(
                    percentage > 0 && percentage < 0.05
                        ? '<0.1%'
                        : '${percentage.toStringAsFixed(1)}%',
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: p.mutedText,
                      fontFeatures: _kTabularFeatures,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Computes donut arc sweeps with a clean minimum visual angle so tiny slices
/// (e.g. 0.03%) stay crisply visible and tappable without distorting the legend.
List<double> _computeVisualSweeps(List<AdminChartSlice> slices, double total) {
  final n = slices.length;
  if (n == 0 || total <= 0) return const [];
  if (n == 1) return const [math.pi * 2];

  const fullCircle = math.pi * 2;
  final minSweep = math.min(0.11, fullCircle / (n * 2.5));
  final raw = [for (final s in slices) (s.value / total) * fullCircle];

  var deficit = 0.0;
  var surplus = 0.0;
  for (final r in raw) {
    if (r < minSweep) {
      deficit += (minSweep - r);
    } else {
      surplus += (r - minSweep);
    }
  }
  if (deficit <= 0 || surplus <= 0) return raw;

  final scale = (surplus - deficit) / surplus;
  return [
    for (final r in raw)
      r < minSweep ? minSweep : (minSweep + (r - minSweep) * scale),
  ];
}

class _DonutChartPainter extends CustomPainter {
  _DonutChartPainter({
    required this.slices,
    required this.total,
    required this.sweepProgress,
    required this.focusProgress,
    required this.activeIndex,
    required this.hasActive,
    required this.strokeWidth,
    required this.trackColor,
  }) : super(repaint: Listenable.merge([sweepProgress, focusProgress]));

  final List<AdminChartSlice> slices;
  final double total;
  final Animation<double> sweepProgress;
  final Animation<double> focusProgress;
  final int? activeIndex;
  final bool hasActive;
  final double strokeWidth;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = (size.shortestSide / 2) - strokeWidth * 0.65 - 4;
    if (baseRadius <= 4) return;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, baseRadius, trackPaint);

    if (slices.isEmpty || total <= 0) return;

    final sweepFactor = sweepProgress.value.clamp(0.0, 1.0);
    final focusFactor = Curves.easeOutCubic.transform(
      focusProgress.value.clamp(0.0, 1.0),
    );
    final gapRad = slices.length > 1 ? 0.036 : 0.0;
    final visualSweeps = _computeVisualSweeps(slices, total);

    var startAngle = -math.pi / 2;
    for (var i = 0; i < slices.length; i++) {
      final slice = slices[i];
      final arcSweep = visualSweeps[i] * sweepFactor;
      if (arcSweep <= 0.002) continue;

      final isFocused = activeIndex == i;
      final effectiveGap = math.min(gapRad, arcSweep * 0.30);
      final drawStart = startAngle + effectiveGap / 2;
      final drawSweep = math.max(0.012, arcSweep - effectiveGap);

      final widthBoost = isFocused ? 5.5 * focusFactor : 0.0;
      final currentStroke = strokeWidth + widthBoost;
      final currentRadius = baseRadius + (isFocused ? 1.5 * focusFactor : 0.0);
      final dimAlpha =
          hasActive && !isFocused ? (1.0 - 0.52 * focusFactor) : 1.0;

      if (isFocused && focusFactor > 0.01) {
        final glowPaint = Paint()
          ..color = slice.color.withValues(alpha: 0.22 * focusFactor)
          ..style = PaintingStyle.stroke
          ..strokeWidth = currentStroke + 6
          ..strokeCap = StrokeCap.butt
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: currentRadius),
          drawStart,
          drawSweep,
          false,
          glowPaint,
        );
      }

      // Consistent butt caps ensure tiny and large segments sit side-by-side cleanly.
      final paint = Paint()
        ..color = slice.color.withValues(alpha: dimAlpha.clamp(0.0, 1.0))
        ..style = PaintingStyle.stroke
        ..strokeWidth = currentStroke
        ..strokeCap = StrokeCap.butt;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: currentRadius),
        drawStart,
        drawSweep,
        false,
        paint,
      );

      startAngle += arcSweep;
    }
  }

  @override
  bool shouldRepaint(_DonutChartPainter oldDelegate) =>
      oldDelegate.slices != slices ||
      oldDelegate.total != total ||
      oldDelegate.activeIndex != activeIndex ||
      oldDelegate.hasActive != hasActive ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.trackColor != trackColor;
}

/// Ranked horizontal bar chart with smooth width animation, hover states, and
/// crisp tabular numeric alignment.
class AdminHorizontalBarChart extends StatefulWidget {
  const AdminHorizontalBarChart({
    super.key,
    required this.items,
    this.valueSuffix = '',
    this.animate = true,
    this.maxItems = 10,
    this.onTapItem,
    this.sortDescending = true,
    this.emptyMessage = 'No items to display',
    this.valueFormatter,
  });

  final List<AdminChartSlice> items;
  final String valueSuffix;
  final bool animate;
  final int maxItems;
  final ValueChanged<AdminChartSlice>? onTapItem;
  final bool sortDescending;
  final String emptyMessage;
  final String Function(double value)? valueFormatter;

  @override
  State<AdminHorizontalBarChart> createState() =>
      _AdminHorizontalBarChartState();
}

class _AdminHorizontalBarChartState extends State<AdminHorizontalBarChart> {
  int? _hoveredIndex;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = _primaryText(context, p);
    final isDark = _isDarkPalette(context, p);

    final prepared = List<AdminChartSlice>.from(widget.items)
        .where((e) => e.value.isFinite)
        .toList();
    if (widget.sortDescending) {
      prepared.sort((a, b) => b.value.compareTo(a.value));
    }
    final capped = prepared.take(math.max(0, widget.maxItems)).toList();

    if (capped.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: Text(
            widget.emptyMessage,
            style: TextStyle(fontSize: 12.5, color: p.mutedText),
          ),
        ),
      );
    }

    final maxValue = capped.fold<double>(
      0.0,
      (best, item) => item.value > best ? item.value : best,
    );
    final trackColor = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.055);
    final clickable = widget.onTapItem != null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < capped.length; i++)
          _buildRow(
            context: context,
            p: p,
            fg: fg,
            isDark: isDark,
            index: i,
            item: capped[i],
            ratio: maxValue > 0 ? (capped[i].value / maxValue).clamp(0.0, 1.0) : 0.0,
            trackColor: trackColor,
            clickable: clickable,
          ),
      ],
    );
  }

  Widget _buildRow({
    required BuildContext context,
    required BriskPalette p,
    required Color fg,
    required bool isDark,
    required int index,
    required AdminChartSlice item,
    required double ratio,
    required Color trackColor,
    required bool clickable,
  }) {
    final hovered = _hoveredIndex == index;
    final formatted = widget.valueFormatter?.call(item.value) ??
        _formatCompactNumber(item.value);
    final valueText = '$formatted${widget.valueSuffix}';
    final rankText = (index + 1).toString().padLeft(2, '0');

    return MouseRegion(
      cursor: clickable ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hoveredIndex = index),
      onExit: (_) => setState(() {
        if (_hoveredIndex == index) _hoveredIndex = null;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: clickable ? () => widget.onTapItem!(item) : null,
        child: AnimatedContainer(
          duration: BriskDurations.fast,
          curve: BriskCurves.easeOut,
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: hovered ? p.hoverChat : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: hovered
                  ? item.color.withValues(alpha: isDark ? 0.34 : 0.28)
                  : Colors.transparent,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    rankText,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      fontFamilyFallback: _kMonoFallback,
                      color: hovered ? item.color : p.mutedText,
                      fontFeatures: _kTabularFeatures,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: hovered ? FontWeight.w600 : FontWeight.w500,
                        color: fg,
                      ),
                    ),
                  ),
                  if (item.subtitle != null && item.subtitle!.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      flex: 0,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 120),
                        child: Text(
                          item.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: p.mutedText,
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 10),
                  Text(
                    valueText,
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: fg,
                      fontFeatures: _kTabularFeatures,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  height: hovered ? 8 : 6,
                  color: trackColor,
                  alignment: AlignmentDirectional.centerStart,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(
                      begin: widget.animate ? 0.0 : ratio,
                      end: ratio,
                    ),
                    duration: widget.animate
                        ? Duration(milliseconds: 420 + (index * 35).clamp(0, 280))
                        : Duration.zero,
                    curve: BriskCurves.snappy,
                    builder: (context, animatedRatio, _) {
                      return FractionallySizedBox(
                        widthFactor: animatedRatio.clamp(0.0, 1.0),
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            gradient: LinearGradient(
                              colors: [
                                item.color.withValues(alpha: hovered ? 0.90 : 0.78),
                                item.color,
                              ],
                            ),
                            boxShadow: hovered
                                ? [
                                    BoxShadow(
                                      color: item.color.withValues(alpha: 0.35),
                                      blurRadius: 8,
                                    ),
                                  ]
                                : null,
                          ),
                        ),
                      );
                    },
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

/// Smooth area/line sparkline chart with dashed gridlines, vertical gradient
/// fill, interactive hover scrubber, and graceful empty/single-point states.
class AdminSparklineChart extends StatefulWidget {
  const AdminSparklineChart({
    super.key,
    required this.values,
    this.labels = const <String>[],
    this.color,
    this.unit = 'MB',
    this.height = 110,
    this.title,
    this.emptyMessage = 'Waiting for samples…',
    this.showBounds = true,
    this.animate = true,
  });

  final List<double> values;
  final List<String> labels;
  final Color? color;
  final String unit;
  final double height;
  final String? title;
  final String emptyMessage;
  final bool showBounds;
  final bool animate;

  @override
  State<AdminSparklineChart> createState() => _AdminSparklineChartState();
}

class _AdminSparklineChartState extends State<AdminSparklineChart> {
  int? _hoverIndex;

  List<double> get _cleanValues =>
      widget.values.where((v) => v.isFinite).toList();

  String _formatWithUnit(double value) {
    final numStr = _formatCompactNumber(value);
    if (widget.unit.isEmpty) return numStr;
    return '$numStr ${widget.unit}';
  }

  int? _nearestIndex(double dx, double width, int count) {
    if (count <= 0) return null;
    if (count == 1) return 0;
    const padX = 8.0;
    final usable = math.max(1.0, width - padX * 2);
    final t = ((dx - padX) / usable).clamp(0.0, 1.0);
    return (t * (count - 1)).round().clamp(0, count - 1);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = _primaryText(context, p);
    final isDark = _isDarkPalette(context, p);
    final lineColor = widget.color ?? p.accent;
    final series = _cleanValues;

    final clampedHover = _hoverIndex != null && _hoverIndex! < series.length
        ? _hoverIndex
        : null;
    final focusIdx = series.isEmpty ? null : (clampedHover ?? (series.length - 1));
    final focusValue = focusIdx != null ? series[focusIdx] : null;
    final focusLabel = focusIdx != null && focusIdx < widget.labels.length
        ? widget.labels[focusIdx]
        : (clampedHover != null ? 'Sample #${clampedHover + 1}' : 'Latest');

    final double? delta = series.length >= 2 && focusIdx != null && focusIdx > 0
        ? series[focusIdx] - series[0]
        : null;

    double minVal = 0;
    double maxVal = 0;
    if (series.isNotEmpty) {
      minVal = series.reduce(math.min);
      maxVal = series.reduce(math.max);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (widget.title != null && widget.title!.isNotEmpty) ...[
              Expanded(
                child: Text(
                  widget.title!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.mutedText,
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ] else ...[
              Expanded(
                child: Text(
                  focusLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: p.mutedText,
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            if (focusValue != null) ...[
              Text(
                _formatWithUnit(focusValue),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: fg,
                  fontFeatures: _kTabularFeatures,
                ),
              ),
              if (delta != null && delta.abs() > 0.01) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: (delta >= 0 ? lineColor : _kPositiveGreen)
                        .withValues(alpha: isDark ? 0.16 : 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${delta >= 0 ? '+' : ''}${_formatCompactNumber(delta)}',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: delta >= 0 ? lineColor : _kPositiveGreen,
                      fontFeatures: _kTabularFeatures,
                    ),
                  ),
                ),
              ],
            ] else
              Text(
                '—',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: p.mutedText,
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: math.max(48.0, widget.height),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              return MouseRegion(
                onHover: (event) {
                  if (series.isEmpty) return;
                  final idx = _nearestIndex(event.localPosition.dx, width, series.length);
                  if (idx != _hoverIndex) {
                    setState(() => _hoverIndex = idx);
                  }
                },
                onExit: (_) {
                  if (_hoverIndex != null) {
                    setState(() => _hoverIndex = null);
                  }
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: (details) {
                    if (series.isEmpty) return;
                    final idx = _nearestIndex(details.localPosition.dx, width, series.length);
                    if (idx != _hoverIndex) {
                      setState(() => _hoverIndex = idx);
                    }
                  },
                  onHorizontalDragEnd: (_) {
                    if (_hoverIndex != null) {
                      setState(() => _hoverIndex = null);
                    }
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        child: TweenAnimationBuilder<double>(
                          tween: Tween<double>(
                            begin: widget.animate ? 0.0 : 1.0,
                            end: 1.0,
                          ),
                          duration: widget.animate
                              ? const Duration(milliseconds: 500)
                              : Duration.zero,
                          curve: BriskCurves.snappy,
                          builder: (context, reveal, _) {
                            return CustomPaint(
                              painter: _SparklinePainter(
                                values: series,
                                color: lineColor,
                                gridColor: p.mutedText.withValues(
                                  alpha: isDark ? 0.18 : 0.22,
                                ),
                                surfaceColor: p.surfaceElevated,
                                highlightIndex: focusIdx,
                                showCrosshair: clampedHover != null,
                                reveal: reveal,
                                isDark: isDark,
                              ),
                            );
                          },
                        ),
                      ),
                      if (series.isEmpty)
                        Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: p.surfaceElevated,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: p.divider),
                            ),
                            child: Text(
                              widget.emptyMessage,
                              style: TextStyle(fontSize: 11.5, color: p.mutedText),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        if (widget.showBounds && series.isNotEmpty) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Flexible(
                child: Text(
                  widget.labels.isNotEmpty
                      ? widget.labels.first
                      : 'Min ${_formatCompactNumber(minVal)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: p.mutedText,
                    fontFeatures: _kTabularFeatures,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Text(
                    widget.labels.length >= 2
                        ? '${_formatCompactNumber(minVal)}–${_formatWithUnit(maxVal)}  ·  ${widget.labels.last}'
                        : 'Max ${_formatWithUnit(maxVal)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: p.mutedText,
                      fontFeatures: _kTabularFeatures,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _SparklinePainter extends CustomPainter {
  const _SparklinePainter({
    required this.values,
    required this.color,
    required this.gridColor,
    required this.surfaceColor,
    required this.highlightIndex,
    required this.showCrosshair,
    required this.reveal,
    required this.isDark,
  });

  final List<double> values;
  final Color color;
  final Color gridColor;
  final Color surfaceColor;
  final int? highlightIndex;
  final bool showCrosshair;
  final double reveal;
  final bool isDark;

  void _drawDashedHorizontal(Canvas canvas, double y, double startX, double endX, Paint paint) {
    const dash = 4.0;
    const gap = 4.0;
    var x = startX;
    while (x < endX) {
      final stop = math.min(x + dash, endX);
      canvas.drawLine(Offset(x, y), Offset(stop, y), paint);
      x += dash + gap;
    }
  }

  void _drawDashedVertical(Canvas canvas, double x, double startY, double endY, Paint paint) {
    const dash = 3.5;
    const gap = 3.5;
    var y = startY;
    while (y < endY) {
      final stop = math.min(y + dash, endY);
      canvas.drawLine(Offset(x, y), Offset(x, stop), paint);
      y += dash + gap;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    const padX = 8.0;
    const padTop = 10.0;
    const padBottom = 8.0;
    final chartW = math.max(1.0, size.width - padX * 2);
    final chartH = math.max(1.0, size.height - padTop - padBottom);
    final bottomY = padTop + chartH;

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1.0;

    for (final frac in const [0.0, 0.5, 1.0]) {
      final y = padTop + chartH * frac;
      _drawDashedHorizontal(canvas, y, padX, padX + chartW, gridPaint);
    }

    if (values.isEmpty) return;

    var minVal = values.reduce(math.min);
    var maxVal = values.reduce(math.max);
    if ((maxVal - minVal).abs() < 1e-6) {
      final pad = minVal.abs() > 1 ? minVal.abs() * 0.1 : 1.0;
      minVal -= pad;
      maxVal += pad;
    } else {
      final margin = (maxVal - minVal) * 0.12;
      minVal = math.max(0.0, minVal - margin * 0.4);
      maxVal += margin;
    }
    final range = math.max(1e-6, maxVal - minVal);

    Offset pointAt(int i) {
      final t = values.length == 1 ? 0.5 : i / (values.length - 1);
      final norm = ((values[i] - minVal) / range).clamp(0.0, 1.0);
      return Offset(padX + t * chartW, bottomY - norm * chartH);
    }

    final pts = <Offset>[for (var i = 0; i < values.length; i++) pointAt(i)];

    if (pts.length == 1) {
      final single = pts.first;
      canvas.drawLine(
        Offset(padX, single.dy),
        Offset(padX + chartW, single.dy),
        Paint()
          ..color = color.withValues(alpha: 0.45)
          ..strokeWidth = 1.6,
      );
      _drawPoint(canvas, single, color, surfaceColor);
      return;
    }

    final linePath = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 0; i < pts.length - 1; i++) {
      final p0 = pts[i];
      final p1 = pts[i + 1];
      final ctrlX = (p0.dx + p1.dx) / 2;
      linePath.cubicTo(ctrlX, p0.dy, ctrlX, p1.dy, p1.dx, p1.dy);
    }

    final areaPath = Path.from(linePath)
      ..lineTo(pts.last.dx, bottomY)
      ..lineTo(pts.first.dx, bottomY)
      ..close();

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, padX + chartW * reveal + 10, size.height));

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          color.withValues(alpha: isDark ? 0.30 : 0.20),
          color.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromLTWH(padX, padTop, chartW, chartH));
    canvas.drawPath(areaPath, fillPaint);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, strokePaint);

    canvas.restore();

    if (highlightIndex != null && highlightIndex! >= 0 && highlightIndex! < pts.length) {
      final activePt = pts[highlightIndex!];
      if (showCrosshair) {
        _drawDashedVertical(
          canvas,
          activePt.dx,
          padTop,
          bottomY,
          Paint()
            ..color = color.withValues(alpha: 0.45)
            ..strokeWidth = 1.0,
        );
      }
      if (reveal > 0.85 || showCrosshair) {
        _drawPoint(canvas, activePt, color, surfaceColor);
      }
    }
  }

  void _drawPoint(Canvas canvas, Offset pt, Color accent, Color coreBg) {
    canvas.drawCircle(
      pt,
      8.0,
      Paint()..color = accent.withValues(alpha: 0.20),
    );
    canvas.drawCircle(pt, 4.5, Paint()..color = accent);
    canvas.drawCircle(pt, 2.0, Paint()..color = coreBg);
  }

  @override
  bool shouldRepaint(_SparklinePainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.color != color ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.surfaceColor != surfaceColor ||
      oldDelegate.highlightIndex != highlightIndex ||
      oldDelegate.showCrosshair != showCrosshair ||
      oldDelegate.reveal != reveal ||
      oldDelegate.isDark != isDark;
}

/// Column definition for [AdminDataTable].
class AdminTableColumn<T> {
  const AdminTableColumn({
    required this.label,
    required this.valueOf,
    this.sortKey,
    this.flex = 1,
    this.alignEnd = false,
    this.copyable = false,
    this.monospace = false,
    this.cellBuilder,
  });

  final String label;
  final String Function(T row) valueOf;
  final Comparable Function(T row)? sortKey;
  final int flex;
  final bool alignEnd;
  final bool copyable;
  final bool monospace;
  final Widget Function(T row)? cellBuilder;
}

/// Searchable, sortable, paginated clean data table card for admin views.
class AdminDataTable<T> extends StatefulWidget {
  const AdminDataTable({
    super.key,
    required this.columns,
    required this.rows,
    this.title,
    this.searchHint = 'Search…',
    this.emptyMessage = 'No matching entries',
    this.pageSize = 15,
    this.searchable = true,
    this.onRowTap,
    this.initialSortColumnIndex,
    this.initialSortAscending = true,
    this.trailing,
  });

  final List<AdminTableColumn<T>> columns;
  final List<T> rows;
  final String? title;
  final String searchHint;
  final String emptyMessage;
  final int pageSize;
  final bool searchable;
  final ValueChanged<T>? onRowTap;
  final int? initialSortColumnIndex;
  final bool initialSortAscending;
  final Widget? trailing;

  @override
  State<AdminDataTable<T>> createState() => _AdminDataTableState<T>();
}

class _AdminDataTableState<T> extends State<AdminDataTable<T>> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  int? _sortColumnIndex;
  bool _sortAscending = true;
  int _page = 0;
  int? _hoveredRowIndex;

  @override
  void initState() {
    super.initState();
    _sortColumnIndex = widget.initialSortColumnIndex;
    _sortAscending = widget.initialSortAscending;
    _searchController.addListener(_onSearchChanged);
  }

  void _onSearchChanged() {
    final next = _searchController.text;
    if (next == _query) return;
    setState(() {
      _query = next;
      _page = 0;
    });
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  List<T> _filteredAndSortedRows() {
    final needle = _query.trim().toLowerCase();
    var result = widget.rows;
    if (needle.isNotEmpty) {
      result = widget.rows.where((row) {
        for (final col in widget.columns) {
          if (col.valueOf(row).toLowerCase().contains(needle)) {
            return true;
          }
        }
        return false;
      }).toList();
    } else {
      result = List<T>.from(widget.rows);
    }

    final sortIdx = _sortColumnIndex;
    if (sortIdx != null && sortIdx >= 0 && sortIdx < widget.columns.length) {
      final col = widget.columns[sortIdx];
      result.sort((a, b) {
        final ka = col.sortKey != null
            ? col.sortKey!(a)
            : col.valueOf(a).toLowerCase();
        final kb = col.sortKey != null
            ? col.sortKey!(b)
            : col.valueOf(b).toLowerCase();
        final cmp = Comparable.compare(ka, kb);
        return _sortAscending ? cmp : -cmp;
      });
    }

    return result;
  }

  void _toggleSort(int columnIndex) {
    setState(() {
      if (_sortColumnIndex == columnIndex) {
        _sortAscending = !_sortAscending;
      } else {
        _sortColumnIndex = columnIndex;
        _sortAscending = true;
      }
      _page = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = _primaryText(context, p);
    final isDark = _isDarkPalette(context, p);
    final pageSize = math.max(1, widget.pageSize);
    final processed = _filteredAndSortedRows();
    final totalRows = processed.length;
    final totalPages = math.max(1, (totalRows / pageSize).ceil());
    final currentPage = _page.clamp(0, totalPages - 1);
    final startIdx = currentPage * pageSize;
    final endIdx = math.min(totalRows, startIdx + pageSize);
    final List<T> pageRows =
        totalRows == 0 ? <T>[] : processed.sublist(startIdx, endIdx);

    final showHeaderBar =
        (widget.title != null && widget.title!.isNotEmpty) ||
            widget.searchable ||
            widget.trailing != null;

    final stripeColor = p.hoverChat.withValues(alpha: isDark ? 0.025 : 0.022);
    final minTableWidth = math.max(
      320.0,
      widget.columns.fold<double>(0.0, (sum, c) => sum + c.flex * 116.0),
    );

    return Container(
      decoration: BoxDecoration(
        color: p.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showHeaderBar)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 460;
                  final titleGroup = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.title != null && widget.title!.isNotEmpty)
                        Flexible(
                          child: Text(
                            widget.title!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: fg,
                            ),
                          ),
                        ),
                      if (widget.title != null && widget.title!.isNotEmpty)
                        const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: p.searchFill,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '$totalRows',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: p.mutedText,
                            fontFeatures: _kTabularFeatures,
                          ),
                        ),
                      ),
                    ],
                  );

                  final searchField = widget.searchable
                      ? SizedBox(
                          height: 34,
                          child: TextField(
                            controller: _searchController,
                            style: TextStyle(fontSize: 12.5, color: fg),
                            cursorColor: p.accent,
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: widget.searchHint,
                              hintStyle: TextStyle(
                                fontSize: 12.5,
                                color: p.mutedText,
                              ),
                              filled: true,
                              fillColor: p.searchFill,
                              prefixIcon: Icon(
                                Icons.search_rounded,
                                size: 16,
                                color: p.mutedText,
                              ),
                              prefixIconConstraints: const BoxConstraints(
                                minWidth: 34,
                                minHeight: 34,
                              ),
                              suffixIcon: _query.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: 'Clear search',
                                      padding: EdgeInsets.zero,
                                      iconSize: 15,
                                      icon: Icon(
                                        Icons.close_rounded,
                                        color: p.mutedText,
                                      ),
                                      onPressed: () {
                                        _searchController.clear();
                                      },
                                    ),
                              suffixIconConstraints: const BoxConstraints(
                                minWidth: 30,
                                minHeight: 30,
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide.none,
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide.none,
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(
                                  color: p.accent.withValues(alpha: 0.55),
                                  width: 1.1,
                                ),
                              ),
                            ),
                          ),
                        )
                      : null;

                  if (compact) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(child: titleGroup),
                            if (widget.trailing != null) ...[
                              const SizedBox(width: 8),
                              widget.trailing!,
                            ],
                          ],
                        ),
                        if (searchField != null) ...[
                          const SizedBox(height: 10),
                          searchField,
                        ],
                      ],
                    );
                  }

                  return Row(
                    children: [
                      Expanded(child: titleGroup),
                      if (searchField != null) ...[
                        const SizedBox(width: 12),
                        SizedBox(width: 220, child: searchField),
                      ],
                      if (widget.trailing != null) ...[
                        const SizedBox(width: 8),
                        widget.trailing!,
                      ],
                    ],
                  );
                },
              ),
            ),
          Divider(height: 1, thickness: 1, color: p.divider),
          if (widget.columns.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(
                  widget.emptyMessage,
                  style: TextStyle(fontSize: 12.5, color: p.mutedText),
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final availW = constraints.maxWidth.isFinite
                    ? constraints.maxWidth
                    : minTableWidth;
                final tableW = math.max(availW, minTableWidth);

                final content = SizedBox(
                  width: tableW,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildColumnHeaderRow(p, fg),
                      Divider(height: 1, thickness: 1, color: p.divider),
                      if (pageRows.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 34,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.inbox_rounded,
                                size: 22,
                                color: p.mutedText.withValues(alpha: 0.7),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                widget.emptyMessage,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: p.mutedText,
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        for (var i = 0; i < pageRows.length; i++)
                          _buildDataRow(
                            context: context,
                            p: p,
                            fg: fg,
                            row: pageRows[i],
                            localIndex: i,
                            stripeColor: stripeColor,
                          ),
                    ],
                  ),
                );

                if (availW < minTableWidth) {
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: content,
                  );
                }
                return content;
              },
            ),
          if (totalRows > pageSize) ...[
            Divider(height: 1, thickness: 1, color: p.divider),
            _buildPaginationFooter(
              p: p,
              fg: fg,
              startIdx: startIdx,
              endIdx: endIdx,
              totalRows: totalRows,
              currentPage: currentPage,
              totalPages: totalPages,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildColumnHeaderRow(BriskPalette p, Color fg) {
    return Container(
      color: p.sidebarBg.withValues(alpha: 0.45),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Row(
        children: [
          for (var i = 0; i < widget.columns.length; i++)
            Expanded(
              flex: math.max(1, widget.columns[i].flex),
              child: _buildHeaderCell(p, fg, i, widget.columns[i]),
            ),
        ],
      ),
    );
  }

  Widget _buildHeaderCell(
    BriskPalette p,
    Color fg,
    int index,
    AdminTableColumn<T> col,
  ) {
    final active = _sortColumnIndex == index;
    final iconData = active
        ? (_sortAscending
            ? Icons.keyboard_arrow_up_rounded
            : Icons.keyboard_arrow_down_rounded)
        : Icons.unfold_more_rounded;

    return InkWell(
      onTap: () => _toggleSort(index),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          mainAxisAlignment:
              col.alignEnd ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            Flexible(
              child: Text(
                col.label.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: active ? fg : p.mutedText,
                ),
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              iconData,
              size: 14,
              color: active ? p.accent : p.mutedText.withValues(alpha: 0.55),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDataRow({
    required BuildContext context,
    required BriskPalette p,
    required Color fg,
    required T row,
    required int localIndex,
    required Color stripeColor,
  }) {
    final hovered = _hoveredRowIndex == localIndex;
    final clickable = widget.onRowTap != null;
    final rowBg = hovered
        ? p.hoverChat
        : (localIndex.isOdd ? stripeColor : Colors.transparent);

    return MouseRegion(
      cursor: clickable ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hoveredRowIndex = localIndex),
      onExit: (_) => setState(() {
        if (_hoveredRowIndex == localIndex) _hoveredRowIndex = null;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: clickable ? () => widget.onRowTap!(row) : null,
        child: AnimatedContainer(
          duration: BriskDurations.fast,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: rowBg,
            border: Border(
              bottom: BorderSide(color: p.divider.withValues(alpha: 0.55)),
            ),
          ),
          child: Row(
            children: [
              for (var i = 0; i < widget.columns.length; i++)
                Expanded(
                  flex: math.max(1, widget.columns[i].flex),
                  child: _buildCell(
                    context: context,
                    p: p,
                    fg: fg,
                    col: widget.columns[i],
                    row: row,
                    rowHovered: hovered,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCell({
    required BuildContext context,
    required BriskPalette p,
    required Color fg,
    required AdminTableColumn<T> col,
    required T row,
    required bool rowHovered,
  }) {
    final rawValue = col.valueOf(row);
    final Widget cellContent = col.cellBuilder != null
        ? col.cellBuilder!(row)
        : Text(
            rawValue,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: col.alignEnd ? TextAlign.end : TextAlign.start,
            style: TextStyle(
              fontSize: col.monospace ? 12 : 12.5,
              color: fg,
              fontFamily: col.monospace ? 'SF Mono' : null,
              fontFamilyFallback: col.monospace ? _kMonoFallback : null,
              fontFeatures: _kTabularFeatures,
            ),
          );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        mainAxisAlignment:
            col.alignEnd ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          Flexible(child: cellContent),
          if (col.copyable && rawValue.isNotEmpty) ...[
            const SizedBox(width: 4),
            AnimatedOpacity(
              duration: BriskDurations.fast,
              opacity: rowHovered ? 1.0 : 0.35,
              child: Tooltip(
                message: 'Copy ${col.label}',
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => _copyWithFeedback(
                    context,
                    rawValue,
                    label: col.label.toLowerCase(),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.copy_rounded,
                      size: 13,
                      color: rowHovered ? p.accent : p.mutedText,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPaginationFooter({
    required BriskPalette p,
    required Color fg,
    required int startIdx,
    required int endIdx,
    required int totalRows,
    required int currentPage,
    required int totalPages,
  }) {
    final canPrev = currentPage > 0;
    final canNext = currentPage < totalPages - 1;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final info = Text(
            'Showing ${startIdx + 1}–$endIdx of $totalRows',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              color: p.mutedText,
              fontFeatures: _kTabularFeatures,
            ),
          );

          final controls = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _PaginationIconButton(
                icon: Icons.chevron_left_rounded,
                tooltip: 'Previous page',
                enabled: canPrev,
                onTap: () => setState(() => _page = currentPage - 1),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  '${currentPage + 1} / $totalPages',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: fg,
                    fontFeatures: _kTabularFeatures,
                  ),
                ),
              ),
              _PaginationIconButton(
                icon: Icons.chevron_right_rounded,
                tooltip: 'Next page',
                enabled: canNext,
                onTap: () => setState(() => _page = currentPage + 1),
              ),
            ],
          );

          if (constraints.maxWidth < 300) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                info,
                const SizedBox(height: 6),
                controls,
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: info),
              controls,
            ],
          );
        },
      ),
    );
  }
}

class _PaginationIconButton extends StatelessWidget {
  const _PaginationIconButton({
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: p.searchFill.withValues(alpha: enabled ? 1.0 : 0.45),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: p.divider),
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 17,
            color: enabled
                ? _primaryText(context, p)
                : p.mutedText.withValues(alpha: 0.45),
          ),
        ),
      ),
    );
  }
}

/// Action card for triggering administrative bot commands with optional
/// monospace command preview pill, destructive styling, and busy spinner.
class AdminActionCard extends StatefulWidget {
  const AdminActionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.onRun,
    this.commandPreview,
    this.actionLabel = 'Run',
    this.isDestructive = false,
    this.busy = false,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String description;
  final String? commandPreview;
  final String actionLabel;
  final bool isDestructive;
  final bool busy;
  final bool enabled;
  final VoidCallback onRun;

  @override
  State<AdminActionCard> createState() => _AdminActionCardState();
}

class _AdminActionCardState extends State<AdminActionCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = _primaryText(context, p);
    final isDark = _isDarkPalette(context, p);
    final accent = widget.isDestructive ? _kDestructiveRed : p.accent;
    final canRun = widget.enabled && !widget.busy;

    final borderColor = _hovered && canRun
        ? accent.withValues(alpha: isDark ? 0.50 : 0.42)
        : (widget.isDestructive
            ? accent.withValues(alpha: isDark ? 0.24 : 0.22)
            : p.divider);

    final runBg = widget.isDestructive
        ? accent.withValues(alpha: canRun ? (isDark ? 0.20 : 0.14) : 0.08)
        : accent.withValues(alpha: canRun ? 1.0 : 0.45);
    final runFg = widget.isDestructive
        ? accent
        : (accent.computeLuminance() > 0.65
            ? const Color(0xFF141B22)
            : Colors.white);

    Widget buildActionButton() {
      return Material(
        color: runBg,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: canRun ? widget.onRun : null,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            constraints: const BoxConstraints(minWidth: 74, minHeight: 34),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: widget.isDestructive
                  ? Border.all(
                      color: accent.withValues(alpha: canRun ? 0.45 : 0.20),
                    )
                  : null,
            ),
            alignment: Alignment.center,
            child: widget.busy
                ? SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(runFg),
                    ),
                  )
                : Text(
                    widget.actionLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: runFg,
                    ),
                  ),
          ),
        ),
      );
    }

    Widget buildBody() {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            widget.description,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              height: 1.38,
              color: _secondaryText(context, p),
            ),
          ),
          if (widget.commandPreview != null &&
              widget.commandPreview!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Tooltip(
              message: 'Click to copy command',
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _copyWithFeedback(
                  context,
                  widget.commandPreview!,
                  label: 'command',
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: p.codeBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.divider),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          widget.commandPreview!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontFamily: 'SF Mono',
                            fontFamilyFallback: _kMonoFallback,
                            color: widget.isDestructive ? accent : fg,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        Icons.copy_rounded,
                        size: 12,
                        color: p.mutedText,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      );
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: BriskDurations.fast,
        curve: BriskCurves.easeOut,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: p.surfaceElevated,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 340;
            final iconBadge = Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: isDark ? 0.16 : 0.11),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: accent.withValues(alpha: isDark ? 0.25 : 0.18),
                ),
              ),
              alignment: Alignment.center,
              child: Icon(widget.icon, size: 18, color: accent),
            );

            if (compact) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      iconBadge,
                      const SizedBox(width: 12),
                      Expanded(child: buildBody()),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: buildActionButton(),
                  ),
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                iconBadge,
                const SizedBox(width: 12),
                Expanded(child: buildBody()),
                const SizedBox(width: 12),
                buildActionButton(),
              ],
            );
          },
        ),
      ),
    );
  }
}

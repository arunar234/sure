import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'ui.dart';

/// A filled line chart that draws itself in, bends into its new shape when the
/// period changes, and can be scrubbed: touch and drag to see the value at any
/// point ([onScrub] reports it; null on release). Nothing rebuilds while it
/// moves; only the picture is painted again.
class V2LineChart extends StatefulWidget {
  const V2LineChart({super.key, required this.points, this.height = 170, this.onScrub, this.baseline, this.label});
  final List<SeriesPoint> points;
  final double height;
  final ValueChanged<SeriesPoint?>? onScrub;

  /// A level to mark with a dashed line, such as zero.
  final double? baseline;

  /// What VoiceOver calls the chart.
  final String? label;

  @override
  State<V2LineChart> createState() => _V2LineChartState();
}

class _V2LineChartState extends State<V2LineChart> with TickerProviderStateMixin {
  late final AnimationController _draw = AnimationController(vsync: this, duration: V2.slow);
  late final AnimationController _morph = AnimationController(vsync: this, duration: const Duration(milliseconds: 420), value: 1);
  final ValueNotifier<int?> _index = ValueNotifier(null);
  late LineShape _shape;
  LineShape? _before;

  static LineShape _shapeOf(V2LineChart w) => LineShape([for (final p in w.points) p.value], baseline: w.baseline);

  @override
  void initState() {
    super.initState();
    _shape = _shapeOf(widget);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_draw.isDismissed && widget.points.length > 1) _appear();
  }

  void _appear() => V2Motion.reduced(context) ? _draw.value = 1 : _draw.forward(from: 0);

  @override
  void didUpdateWidget(V2LineChart old) {
    super.didUpdateWidget(old);
    if (identical(old.points, widget.points) && old.baseline == widget.baseline) return;
    final next = _shapeOf(widget);
    if (_index.value != null && _index.value! >= next.length) _end();
    if (next.sameAs(_shape)) return;
    // Where the line is right now, so a second change picks up from there.
    final from = _before == null || _morph.value == 1 ? _shape : LineShape.between(_before!, _shape, V2.ease.transform(_morph.value));
    _shape = next;
    if (next.length < 2) return;
    if (from.length < 2) {
      _appear();
    } else if (V2Motion.reduced(context)) {
      _before = null;
    } else {
      _before = from;
      _morph.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _draw.dispose();
    _morph.dispose();
    _index.dispose();
    super.dispose();
  }

  void _scrub(Offset local, double width) {
    final n = widget.points.length;
    if (n < 2) return;
    final i = (local.dx / (width - _LinePainter._inset) * (n - 1)).round().clamp(0, n - 1);
    if (i == _index.value) return;
    HapticFeedback.selectionClick();
    _index.value = i;
    widget.onScrub?.call(widget.points[i]);
  }

  void _end() {
    if (_index.value == null) return;
    _index.value = null;
    widget.onScrub?.call(null);
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: widget.label,
        child: SizedBox(
          height: widget.height,
          width: double.infinity,
          child: widget.points.length < 2
              ? const SizedBox()
              : LayoutBuilder(
                  builder: (context, box) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: (d) => _scrub(d.localPosition, box.maxWidth),
                    onHorizontalDragUpdate: (d) => _scrub(d.localPosition, box.maxWidth),
                    onHorizontalDragEnd: (_) => _end(),
                    onHorizontalDragCancel: _end,
                    onLongPressStart: (d) => _scrub(d.localPosition, box.maxWidth),
                    onLongPressMoveUpdate: (d) => _scrub(d.localPosition, box.maxWidth),
                    onLongPressEnd: (_) => _end(),
                    child: RepaintBoundary(
                      child: CustomPaint(
                        size: Size(box.maxWidth, widget.height),
                        painter: _LinePainter(shape: _shape, before: _before, draw: _draw, morph: _morph, index: _index, color: V2.accent(context), guide: V2.subtle(context), surface: V2.background(context)),
                      ),
                    ),
                  ),
                ),
        ),
      );
}

/// A line's values scaled to between 0 (bottom) and 1 (top), so two lines
/// with different ranges and lengths can be blended.
class LineShape {
  factory LineShape(List<double> values, {double? baseline}) {
    if (values.isEmpty) return const LineShape._([], null);
    var low = values.reduce(math.min), high = values.reduce(math.max);
    if (baseline != null) {
      low = math.min(low, baseline);
      high = math.max(high, baseline);
    }
    final span = (high - low).abs() < 1e-9 ? 1.0 : high - low;
    return LineShape._([for (final v in values) (v - low) / span], baseline == null ? null : (baseline - low) / span);
  }

  const LineShape._(this.heights, this.baseline);

  final List<double> heights;
  final double? baseline;
  int get length => heights.length;

  bool sameAs(LineShape other) {
    if (other.length != length || other.baseline != baseline) return false;
    for (var i = 0; i < length; i++) {
      if ((other.heights[i] - heights[i]).abs() > 1e-9) return false;
    }
    return true;
  }

  /// The height [x] of the way across (0 to 1), along the same curve the
  /// chart draws between two points.
  double at(double x) {
    if (length == 1) return heights.first;
    final place = x.clamp(0.0, 1.0) * (length - 1);
    final i = math.min(place.floor(), length - 2);
    final across = place - i;
    // The curve's own parameter for this x, by Newton's method.
    var t = across;
    for (var n = 0; n < 4; n++) {
      t -= (1.5 * t - 1.5 * t * t + t * t * t - across) / (1.5 - 3 * t + 3 * t * t);
    }
    return heights[i] + (heights[i + 1] - heights[i]) * (3 * t * t - 2 * t * t * t);
  }

  static LineShape between(LineShape a, LineShape b, double t) {
    final n = math.max(96, math.max(a.length, b.length));
    double mix(double from, double to) => from + (to - from) * t;
    return LineShape._(
      [for (var i = 0; i < n; i++) mix(a.at(i / (n - 1)), b.at(i / (n - 1)))],
      b.baseline == null ? null : mix(a.baseline ?? b.baseline!, b.baseline!),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter({required this.shape, required this.before, required this.draw, required this.morph, required this.index, required this.color, required this.guide, required this.surface})
      : super(repaint: Listenable.merge([draw, morph, index]));
  final LineShape shape;
  final LineShape? before;
  final Animation<double> draw;
  final Animation<double> morph;
  final ValueNotifier<int?> index;
  final Color color;
  final Color guide;
  final Color surface;

  // The finished line, kept so scrubbing doesn't trace it again.
  Path? _settled;
  Size? _settledFor;

  static const _inset = 6.0;

  Offset _point(LineShape s, int i, Size size) => Offset(_right(size) * i / (s.length - 1), _y(s.heights[i], size));
  double _right(Size size) => size.width - _inset;
  double _y(double height, Size size) => size.height - _inset - height * (size.height - _inset * 2);

  /// A curve through every point that never rises or dips between two of them,
  /// and doesn't flatten at each one the way a plain S-curve would.
  Path _trace(LineShape s, Size size) {
    final at = [for (var i = 0; i < s.length; i++) _point(s, i, size)];
    double rise(int i) => at[i + 1].dy - at[i].dy;
    double lean(int i) {
      if (i == 0) return rise(0);
      if (i == at.length - 1) return rise(i - 1);
      final before = rise(i - 1), after = rise(i);
      return before * after <= 0 ? 0 : 2 * before * after / (before + after);
    }

    final path = Path()..moveTo(at.first.dx, at.first.dy);
    for (var i = 1; i < at.length; i++) {
      final from = at[i - 1], to = at[i], third = (to.dx - from.dx) / 3;
      path.cubicTo(from.dx + third, from.dy + lean(i - 1) / 3, to.dx - third, to.dy - lean(i) / 3, to.dx, to.dy);
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (shape.length < 2) return;
    final moving = before != null && morph.value < 1;
    final now = moving ? LineShape.between(before!, shape, V2.ease.transform(morph.value)) : shape;
    final Path path;
    if (moving) {
      path = _trace(now, size);
    } else {
      if (_settledFor != size) _settled = null;
      path = _settled ??= _trace(shape, size);
      _settledFor = size;
    }

    if (now.baseline != null) {
      final y = _y(now.baseline!, size);
      final dash = Paint()
        ..color = guide.withValues(alpha: 0.7)
        ..strokeWidth = 1.5;
      for (var x = 0.0; x < size.width; x += 10) {
        canvas.drawLine(Offset(x, y), Offset(math.min(x + 6, size.width), y), dash);
      }
    }

    final progress = V2.ease.transform(draw.value);
    canvas.save();
    if (progress < 1) canvas.clipRect(Rect.fromLTWH(0, 0, size.width * progress, size.height));
    canvas.drawPath(
      Path.from(path)
        ..lineTo(_right(size), size.height)
        ..lineTo(0, size.height)
        ..close(),
      Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: 0.22), color.withValues(alpha: 0)]).createShader(Offset.zero & size),
    );
    canvas.drawPath(path, Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round);
    canvas.restore();

    final i = index.value;
    if (i != null && i < shape.length) {
      final p = _point(shape, i, size);
      canvas.drawLine(Offset(p.dx, 0), Offset(p.dx, size.height), Paint()
        ..color = guide.withValues(alpha: 0.6)
        ..strokeWidth = 1);
      _dot(canvas, p, 1);
    } else if (progress > 0.9) {
      final p = _point(now, now.length - 1, size);
      _dot(canvas, p, (progress - 0.9) * 10);
    }
  }

  void _dot(Canvas canvas, Offset p, double grown) {
    canvas.drawCircle(p, 6 * grown, Paint()..color = surface);
    canvas.drawCircle(p, 4 * grown, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _LinePainter old) => old.shape != shape || old.before != before || old.color != color || old.guide != guide || old.surface != surface;
}

/// One column of a [V2Columns] chart.
class V2Column {
  const V2Column({required this.label, required this.value, this.name});
  final String label;
  final double value;

  /// The column in full, for VoiceOver ("November 2026").
  final String? name;
}

/// Columns side by side, one of which can be picked. They grow from the
/// bottom one after another, and stretch to new heights when the data changes.
class V2Columns extends StatelessWidget {
  const V2Columns({super.key, required this.columns, required this.selected, required this.onSelected, required this.format, this.average, this.averageLabel, this.height = 150});
  final List<V2Column> columns;
  final int? selected;
  final ValueChanged<int> onSelected;
  final String Function(double) format;
  final double? average;
  final String? averageLabel;
  final double height;

  static const _labels = 20.0;

  @override
  Widget build(BuildContext context) {
    final top = columns.fold<double>(average ?? 0, (m, c) => math.max(m, c.value));
    final room = height - _labels - 4;
    final accent = V2.accent(context);
    final quiet = Color.alphaBlend(accent.withValues(alpha: 0.38), V2.card(context));
    final reduced = V2Motion.reduced(context);
    return SizedBox(
      height: height,
      child: Stack(clipBehavior: Clip.none, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final (i, c) in columns.indexed)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == selected,
                label: '${c.name ?? c.label}, ${format(c.value)}',
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onSelected(i);
                  },
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: top <= 0 ? 0 : c.value / top),
                      duration: reduced ? Duration.zero : V2.medium + Duration(milliseconds: 25 * i),
                      curve: V2.ease,
                      builder: (context, f, child) => SizedBox(height: c.value > 0 ? math.max(3, room * f) : 0, child: child),
                      child: FractionallySizedBox(
                        widthFactor: 0.62,
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 24),
                            child: AnimatedContainer(
                              duration: V2Motion.of(context, V2.fast),
                              decoration: BoxDecoration(color: selected == null || i == selected ? accent : quiet, borderRadius: const BorderRadius.vertical(top: Radius.circular(4))),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      height: _labels,
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Text(c.label, maxLines: 1, softWrap: false, overflow: TextOverflow.visible, textScaler: TextScaler.noScaling,
                            style: TextStyle(fontSize: 11, color: i == selected ? null : V2.subtle(context), fontWeight: i == selected ? FontWeight.w700 : FontWeight.w400)),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
        ]),
        if (average != null && average! > 0 && top > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: _labels + room * average! / top,
            child: IgnorePointer(child: CustomPaint(size: const Size(double.infinity, 1.5), painter: _DashPainter(V2.subtle(context)))),
          ),
      ]),
    );
  }
}

class _DashPainter extends CustomPainter {
  const _DashPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5;
    for (var x = 0.0; x < size.width; x += 10) {
      canvas.drawLine(Offset(x, 0), Offset(math.min(x + 6, size.width), 0), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

/// One part of a [V2ShareBar].
class V2Share {
  const V2Share({required this.id, required this.label, required this.share, required this.color});
  final String id;
  final String label;

  /// 0 to 1.
  final double share;
  final Color color;
}

/// The colors parts of a whole take, in order; the last is for "Other". Told
/// apart with color blindness on both backgrounds, neighbours most of all.
class V2Series {
  static const _light = [Color(0xFF257DE0), Color(0xFFF47230), Color(0xFF00B894), Color(0xFFF2A600), Color(0xFFEE7FAC)];
  static const _dark = [Color(0xFF338CED), Color(0xFFE76624), Color(0xFF00A888), Color(0xFFD28E05), Color(0xFFE24D8B)];
  static const count = 5;

  static Color of(BuildContext context, int i) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (i >= count) return dark ? const Color(0xFF7A7A80) : const Color(0xFF8E8E93);
    return (dark ? _dark : _light)[i];
  }
}

/// One whole split into parts, side by side. Parts slide to their new widths
/// when the split changes.
class V2ShareBar extends StatelessWidget {
  const V2ShareBar({super.key, required this.parts, this.height = 12});
  final List<V2Share> parts;
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
        label: parts.map((p) => '${p.label} ${(p.share * 100).round()} percent').join(', '),
        child: ExcludeSemantics(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: V2Motion.of(context, V2.slow),
            curve: V2.ease,
            builder: (context, grown, child) => ClipRRect(
              borderRadius: BorderRadius.circular(height / 2),
              child: Align(alignment: Alignment.centerLeft, widthFactor: 1, child: ClipRect(child: Align(alignment: Alignment.centerLeft, widthFactor: grown, child: child))),
            ),
            child: LayoutBuilder(builder: (context, box) {
              final shown = parts.where((p) => p.share > 0).toList();
              final total = shown.fold<double>(0, (s, p) => s + p.share);
              final room = box.maxWidth - 2 * math.max(0, shown.length - 1);
              return SizedBox(
                width: box.maxWidth,
                height: height,
                child: Row(children: [
                  for (final (i, p) in shown.indexed) ...[
                    if (i > 0) const SizedBox(width: 2),
                    AnimatedContainer(key: ValueKey(p.id), duration: V2Motion.of(context, V2.medium), curve: V2.ease, width: math.max(0, room * p.share / total), height: height, color: p.color),
                  ],
                ]),
              );
            }),
          ),
        ),
      );
}

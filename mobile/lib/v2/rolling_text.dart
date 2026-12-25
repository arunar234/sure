import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'ui.dart';

/// An amount whose digits roll to their new values, like an odometer. Digits
/// keep their place from the right, so only what changed moves. Once it
/// settles it is ordinary text.
class V2RollingText extends StatefulWidget {
  const V2RollingText(this.text, {super.key, this.style, this.still = false});
  final String text;
  final TextStyle? style;

  /// Change at once, for a value that follows a finger.
  final bool still;

  @override
  State<V2RollingText> createState() => _V2RollingTextState();
}

class _V2RollingTextState extends State<V2RollingText> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 620), value: 1)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed && mounted) setState(() {});
    });
  String _from = '';

  static final _digit = RegExp(r'\d');

  @override
  void didUpdateWidget(V2RollingText old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text) return;
    final rolls = !widget.still && !old.still && old.text.contains(_digit) && widget.text.contains(_digit) && !V2Motion.reduced(context);
    if (rolls) {
      _from = old.text;
      _c.forward(from: 0);
    } else {
      _c.value = 1;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Kerning is off so the text doesn't shift when the reels hand over to it.
    final given = DefaultTextStyle.of(context).style.merge(widget.style);
    final style = given.copyWith(fontFeatures: [...?given.fontFeatures, const FontFeature.disable('kern')]);
    if (!_c.isAnimating) return Text(widget.text, style: style, maxLines: 1, softWrap: false);
    return Semantics(
      label: widget.text,
      child: RepaintBoundary(child: CustomPaint(painter: _ReelPainter(_c, _Glyphs(style, MediaQuery.textScalerOf(context), Directionality.of(context)), _from, widget.text), child: Opacity(opacity: 0, child: ExcludeSemantics(child: Text(widget.text, style: style, maxLines: 1, softWrap: false))))),
    );
  }
}

/// Each character laid out once.
class _Glyphs {
  _Glyphs(this.style, this.scaler, this.direction);
  final TextStyle style;
  final TextScaler scaler;
  final TextDirection direction;
  final Map<String, TextPainter> _made = {};

  TextPainter operator [](String c) => _made[c] ??= TextPainter(text: TextSpan(text: c, style: style), textScaler: scaler, textDirection: direction)..layout();

  List<double> places(String text) {
    final out = <double>[];
    var x = 0.0;
    for (final c in text.split('')) {
      out.add(x);
      x += this[c].width;
    }
    return out;
  }
}

class _ReelPainter extends CustomPainter {
  _ReelPainter(this.t, this.glyphs, this.from, this.to) : super(repaint: t);
  final Animation<double> t;
  final _Glyphs glyphs;
  final String from;
  final String to;

  late final List<double> _fromX = glyphs.places(from);
  late final List<double> _toX = glyphs.places(to);

  @override
  void paint(Canvas canvas, Size size) {
    final columns = math.max(from.length, to.length);
    for (var place = 0; place < columns; place++) {
      final a = from.length - 1 - place, b = to.length - 1 - place;
      final before = a >= 0 ? from[a] : null, after = b >= 0 ? to[b] : null;
      // The right-hand digits land first and the big ones last.
      final late = 0.28 * place / math.max(1, columns - 1);
      final v = Curves.easeOutQuart.transform(((t.value - late) / 0.72).clamp(0.0, 1.0));
      final x = _mix(a >= 0 ? _fromX[a] : _toX[b], b >= 0 ? _toX[b] : _fromX[a], v);
      final was = int.tryParse(before ?? ''), now = int.tryParse(after ?? '');
      if (was != null && now != null) {
        _reel(canvas, x, _mix(was.toDouble(), now.toDouble(), v));
      } else if (before == after) {
        glyphs[after!].paint(canvas, Offset(x, 0));
      } else {
        if (before != null) _fading(canvas, before, x, 1 - v);
        if (after != null) _fading(canvas, after, x, v);
      }
    }
  }

  static double _mix(double a, double b, double v) => a + (b - a) * v;

  void _reel(Canvas canvas, double x, double value) {
    final low = value.floor(), part = value - low;
    final first = glyphs['${low % 10}'];
    if (part < 0.001) return first.paint(canvas, Offset(x, 0));
    final h = first.height;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(x, h * 0.1, first.width, h * 0.84));
    first.paint(canvas, Offset(x, -part * h));
    glyphs['${(low + 1) % 10}'].paint(canvas, Offset(x, (1 - part) * h));
    canvas.restore();
  }

  void _fading(Canvas canvas, String c, double x, double opacity) {
    if (opacity <= 0.01) return;
    final glyph = glyphs[c];
    canvas.saveLayer(Rect.fromLTWH(x, 0, glyph.width, glyph.height), Paint()..color = Colors.black.withValues(alpha: opacity));
    glyph.paint(canvas, Offset(x, 0));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ReelPainter old) => old.from != from || old.to != to || old.glyphs != glyphs;
}

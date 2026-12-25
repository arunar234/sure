import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../theme/sure_colors.dart';
import '../utils/money_masker.dart';
import 'api.dart';
import 'motion.dart';

export 'motion.dart';

/// Shared look of the redesigned screens: grouped cards, large titles, a teal
/// accent, money in tabular figures, colors that meet WCAG AA contrast, and
/// short, quiet animations.
class V2 {
  V2._();

  static const double pad = 16;
  static const double radius = 14;

  /// Motion: quick and settling, never bouncy.
  static const Duration fast = Duration(milliseconds: 180);
  static const Duration medium = Duration(milliseconds: 320);
  static const Duration slow = Duration(milliseconds: 650);
  static const Curve ease = Curves.easeOutCubic;

  static bool _dark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;

  static Color background(BuildContext c) => Theme.of(c).scaffoldBackgroundColor;
  static Color card(BuildContext c) => _dark(c) ? const Color(0xFF1C1C1E) : Colors.white;
  static Color separator(BuildContext c) => _dark(c) ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA);
  static Color subtle(BuildContext c) => readable(SureColors.of(c).palette.textSecondary, card(c));

  static Color accent(BuildContext c) => _dark(c) ? const Color(0xFF2DD4BF) : const Color(0xFF0F766E);
  static Color onAccent(BuildContext c) => _dark(c) ? const Color(0xFF002B27) : Colors.white;
  static Color green(BuildContext c) => readable(const Color(0xFF30D158), card(c));
  static Color red(BuildContext c) => readable(const Color(0xFFFF453A), card(c));
  static Color amber(BuildContext c) => readable(const Color(0xFFFFB340), card(c));

  static const tabular = [FontFeature.tabularFigures()];

  /// A text field with no box of its own, for one that sits inside a card.
  /// Every border is named because the theme supplies each separately.
  static InputDecoration bareField(BuildContext c, String hint) => InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: subtle(c).withValues(alpha: 0.7), fontWeight: FontWeight.w400),
        filled: false,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
      );

  // --- Contrast (WCAG 2.x) -------------------------------------------------

  static double _luminance(Color c) {
    double ch(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
  }

  static double contrast(Color a, Color b) {
    final la = _luminance(a), lb = _luminance(b);
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  /// [color] moved lighter (on dark backgrounds) or darker (on light ones)
  /// just enough to reach [ratio] against [bg]; hue is kept.
  static Color readable(Color color, Color bg, {double ratio = 4.5}) {
    if (contrast(color, bg) >= ratio) return color;
    final hsl = HSLColor.fromColor(color);
    final towardsLight = _luminance(bg) < 0.5;
    var l = hsl.lightness;
    for (var i = 0; i < 40; i++) {
      l = (l + (towardsLight ? 0.025 : -0.025)).clamp(0.0, 1.0);
      final candidate = hsl.withLightness(l).toColor();
      if (contrast(candidate, bg) >= ratio || l == 0 || l == 1) return candidate;
    }
    return hsl.withLightness(l).toColor();
  }

  // --- Formatting ------------------------------------------------------------

  static String money(double value, {String currency = 'USD', bool hidden = false, bool signed = false, int? decimals}) {
    final f = NumberFormat.simpleCurrency(name: currency, decimalDigits: decimals);
    final text = f.format(value.abs());
    final sign = value < 0 ? '−' : (signed && value > 0 ? '+' : '');
    return MoneyMasker.mask('$sign$text', hidden: hidden);
  }

  static Color hexColor(String? hex, Color fallback) {
    if (hex == null) return fallback;
    final h = hex.replaceAll('#', '');
    final v = int.tryParse(h.length == 6 ? 'FF$h' : h, radix: 16);
    return v == null ? fallback : Color(v);
  }

  /// "Today", "Yesterday", or "Mon, Dec 8".
  static String dayLabel(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return DateFormat(day.year == today.year ? 'EEE, MMM d' : 'MMM d, y').format(day);
  }
}

/// Shrinks slightly while pressed, like iOS buttons.
class V2Pressable extends StatefulWidget {
  const V2Pressable({super.key, required this.child, this.onTap, this.scale = 0.97});
  final Widget child;
  final VoidCallback? onTap;
  final double scale;

  @override
  State<V2Pressable> createState() => _V2PressableState();
}

class _V2PressableState extends State<V2Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    if (widget.onTap == null) return widget.child;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: () {
        HapticFeedback.selectionClick();
        widget.onTap!();
      },
      child: AnimatedScale(scale: _down && !V2Motion.reduced(context) ? widget.scale : 1, duration: V2.fast, curve: V2.ease, child: widget.child),
    );
  }
}

/// Fades and slides content up into place, optionally after [delay].
class V2FadeIn extends StatelessWidget {
  const V2FadeIn({super.key, required this.child, this.delay = Duration.zero, this.offset = 12});
  final Widget child;
  final Duration delay;
  final double offset;

  @override
  Widget build(BuildContext context) {
    if (V2Motion.reduced(context)) return child;
    final total = V2.medium + delay;
    final start = delay.inMicroseconds / total.inMicroseconds;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: total,
      curve: Interval(start, 1, curve: V2.ease),
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, (1 - t) * offset), child: child),
      ),
    );
  }
}

/// Crossfades text when its value changes (balances, net worth).
class V2AnimatedText extends StatelessWidget {
  const V2AnimatedText(this.text, {super.key, this.style});
  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: V2Motion.of(context, V2.medium),
        switchInCurve: V2.ease,
        switchOutCurve: Curves.easeIn,
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, if (current != null) current]),
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: SlideTransition(position: Tween(begin: const Offset(0, 0.15), end: Offset.zero).animate(anim), child: child),
        ),
        child: Text(text, key: ValueKey(text), style: style),
      );
}

class V2Card extends StatelessWidget {
  const V2Card({super.key, required this.child, this.padding = EdgeInsets.zero, this.onTap});
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // A Material, so list tiles inside can show their highlight.
    final box = Material(
      color: V2.card(context),
      borderRadius: BorderRadius.circular(V2.radius),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
    return onTap == null ? box : V2Pressable(onTap: onTap, scale: 0.98, child: box);
  }
}

/// Rows separated by hairlines inside one card.
class V2Group extends StatelessWidget {
  const V2Group({super.key, required this.children, this.indent = 62});
  final List<Widget> children;

  /// Where the hairlines start: past the icon, or [plain] for rows without one.
  final double indent;
  static const double plain = 16;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(Divider(height: 0.5, thickness: 0.5, indent: indent, color: V2.separator(context)));
      rows.add(children[i]);
    }
    return V2Card(child: Column(children: rows));
  }
}

/// A tappable row with a highlight and a light press-in.
class V2Row extends StatefulWidget {
  const V2Row({super.key, required this.child, this.onTap, this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10)});
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  @override
  State<V2Row> createState() => _V2RowState();
}

class _V2RowState extends State<V2Row> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: widget.padding, child: widget.child);
    if (widget.onTap == null) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: V2.fast,
        color: _down ? V2.separator(context).withValues(alpha: 0.6) : Colors.transparent,
        child: content,
      ),
    );
  }
}

class V2LargeTitle extends StatelessWidget {
  const V2LargeTitle(this.text, {super.key, this.trailing}) : _plain = false;

  /// Only the text, for a row that lays out its own space.
  const V2LargeTitle.plain(this.text, {super.key})
      : trailing = null,
        _plain = true;
  final String text;
  final Widget? trailing;
  final bool _plain;

  static const _style = TextStyle(fontSize: 32, fontWeight: FontWeight.w700, letterSpacing: -0.5);

  @override
  Widget build(BuildContext context) => _plain
      ? Padding(padding: const EdgeInsets.only(left: 4), child: Text(text, style: _style))
      : Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
        child: Row(children: [
          Expanded(child: Text(text, style: _style)),
          if (trailing != null) trailing!,
        ]),
      );
}

class V2Section extends StatelessWidget {
  const V2Section(this.title, {super.key, this.action, this.onAction});
  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 22, 4, 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
          if (action != null)
            GestureDetector(onTap: onAction, child: Text(action!, style: TextStyle(fontSize: 15, color: V2.accent(context)))),
        ]),
      );
}

class V2DayHeader extends StatelessWidget {
  const V2DayHeader(this.date, {super.key});
  final DateTime date;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 6),
        child: Text(V2.dayLabel(date).toUpperCase(),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.3, color: V2.subtle(context))),
      );
}

/// Merchant logo, or a colored letter tile (white letter on a color dark
/// enough for it).
class V2Avatar extends StatelessWidget {
  const V2Avatar({super.key, required this.label, this.logoUrl, this.color, this.size = 36});
  final String label;
  final String? logoUrl;
  final Color? color;
  final double size;

  static const _palette = [Color(0xFF0A84FF), Color(0xFF30A46C), Color(0xFFFF9500), Color(0xFF5E5CE6), Color(0xFFFF375F), Color(0xFF0E7490), Color(0xFFBF5AF2), Color(0xFF8B6F47)];

  @override
  Widget build(BuildContext context) {
    final letter = label.trim().isEmpty ? '•' : label.trim()[0].toUpperCase();
    final base = color ?? _palette[label.hashCode.abs() % _palette.length];
    final bg = V2.readable(base, Colors.white, ratio: 3.0); // white letters stay legible
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(size * 0.28)),
      child: Text(letter, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * 0.42)),
    );
    if (logoUrl == null || logoUrl!.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.28),
      child: Image.network(
        logoUrl!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => fallback,
        frameBuilder: (context, child, frame, sync) =>
            sync ? child : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: V2.medium, child: frame == null ? fallback : child),
      ),
    );
  }
}

class V2Pill extends StatelessWidget {
  const V2Pill({super.key, required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final bg = Color.alphaBlend(color.withValues(alpha: 0.16), V2.card(context));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(7)),
      child: Text(text, style: TextStyle(fontSize: 11, color: V2.readable(color, bg), fontWeight: FontWeight.w500)),
    );
  }
}

class V2TransactionRow extends StatelessWidget {
  const V2TransactionRow({super.key, required this.t, required this.hidden, this.onTap, this.showAccount = true, this.mergeTransfer = false});
  final FeedTransaction t;
  final bool hidden;
  final VoidCallback? onTap;
  final bool showAccount;

  /// Show a confirmed transfer as one "From → To" row.
  final bool mergeTransfer;

  @override
  Widget build(BuildContext context) {
    final merged = mergeTransfer && t.isConfirmedTransfer;
    final income = t.signedCents > 0 && !merged;
    final uncategorized = t.categoryName == null && !t.isTransferLike;
    final title = merged
        ? (t.signedCents < 0 ? '${t.accountName ?? ''} → ${t.transferOtherAccount ?? ''}' : '${t.transferOtherAccount ?? ''} → ${t.accountName ?? ''}')
        : t.displayName;
    final pill = merged || (t.isTransferLike && t.categoryName == null)
        ? ('Transfer', const Color(0xFF64D2FF))
        : (t.categoryName ?? 'Uncategorized', uncategorized ? V2.amber(context) : V2.hexColor(t.categoryColor, V2.subtle(context)));

    return V2Row(
      onTap: onTap,
      child: Row(children: [
        merged
            ? Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: V2.separator(context), borderRadius: BorderRadius.circular(10)),
                child: Icon(Icons.swap_horiz, size: 20, color: V2.subtle(context)),
              )
            : V2Avatar(label: t.displayName, logoUrl: t.merchantLogoUrl),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
            const SizedBox(height: 3),
            Row(children: [
              V2Pill(text: pill.$1, color: pill.$2),
              if (t.pending) ...[const SizedBox(width: 6), V2Pill(text: 'Pending', color: V2.subtle(context))],
              if (showAccount && !merged && t.accountName != null) ...[
                const SizedBox(width: 6),
                Flexible(child: Text(t.accountName!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: V2.subtle(context)))),
              ],
            ]),
          ]),
        ),
        const SizedBox(width: 8),
        Text(merged ? V2.money(t.amount.abs(), currency: t.currency, hidden: hidden) : V2.money(t.amount, currency: t.currency, hidden: hidden, signed: true),
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, fontFeatures: V2.tabular, color: income ? V2.green(context) : null)),
      ]),
    );
  }
}

/// A filled line chart that draws itself in and can be scrubbed: touch and
/// drag to see the value at any point ([onScrub] reports it; null on release).
class V2LineChart extends StatefulWidget {
  const V2LineChart({super.key, required this.points, this.height = 170, this.onScrub});
  final List<SeriesPoint> points;
  final double height;
  final ValueChanged<SeriesPoint?>? onScrub;

  @override
  State<V2LineChart> createState() => _V2LineChartState();
}

class _V2LineChartState extends State<V2LineChart> with SingleTickerProviderStateMixin {
  late final AnimationController _draw = AnimationController(vsync: this, duration: V2.slow);
  int? _index;

  void _drawIn() => V2Motion.reduced(context) ? _draw.value = 1 : _draw.forward(from: 0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_draw.isDismissed) _drawIn();
  }

  @override
  void didUpdateWidget(V2LineChart old) {
    super.didUpdateWidget(old);
    if (!identical(old.points, widget.points)) _drawIn();
  }

  @override
  void dispose() {
    _draw.dispose();
    super.dispose();
  }

  void _scrub(Offset local, double width) {
    final n = widget.points.length;
    if (n < 2) return;
    final i = (local.dx / width * (n - 1)).round().clamp(0, n - 1);
    if (i != _index) {
      HapticFeedback.selectionClick();
      setState(() => _index = i);
      widget.onScrub?.call(widget.points[i]);
    }
  }

  void _end() {
    if (_index == null) return;
    setState(() => _index = null);
    widget.onScrub?.call(null);
  }

  @override
  Widget build(BuildContext context) {
    final points = widget.points;
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: points.length < 2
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
                child: AnimatedBuilder(
                  animation: _draw,
                  builder: (context, _) => CustomPaint(
                    size: Size(box.maxWidth, widget.height),
                    painter: _LinePainter(
                      points.map((p) => p.value).toList(),
                      V2.accent(context),
                      V2.subtle(context),
                      V2.ease.transform(_draw.value),
                      _index,
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.values, this.color, this.guide, this.progress, this.index);
  final List<double> values;
  final Color color;
  final Color guide;
  final double progress;
  final int? index;

  @override
  void paint(Canvas canvas, Size size) {
    final minV = values.reduce(math.min);
    final maxV = values.reduce(math.max);
    final span = (maxV - minV).abs() < 1e-9 ? 1.0 : maxV - minV;
    Offset at(int i) => Offset(size.width * i / (values.length - 1), size.height - 6 - (values[i] - minV) / span * (size.height - 12));

    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < values.length; i++) {
      final p0 = at(i - 1), p1 = at(i);
      final c = (p1.dx - p0.dx) / 2;
      path.cubicTo(p0.dx + c, p0.dy, p1.dx - c, p1.dy, p1.dx, p1.dy);
    }

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * progress, size.height));
    final area = Path.from(path)..lineTo(size.width, size.height)..lineTo(0, size.height)..close();
    canvas.drawPath(
      area,
      Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0)]).createShader(Offset.zero & size),
    );
    final scrubbing = index != null;
    canvas.drawPath(path, Paint()
      ..color = scrubbing ? color.withValues(alpha: 0.85) : color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round);
    canvas.restore();

    if (scrubbing) {
      final p = at(index!);
      canvas.drawLine(Offset(p.dx, 0), Offset(p.dx, size.height), Paint()
        ..color = guide.withValues(alpha: 0.6)
        ..strokeWidth = 1);
      canvas.drawCircle(p, 7, Paint()..color = color.withValues(alpha: 0.25));
      canvas.drawCircle(p, 4.5, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(covariant _LinePainter old) =>
      old.progress != progress || old.index != index || !identical(old.values, values) || old.color != color;
}

/// A shimmering placeholder while content loads.
class V2Skeleton extends StatefulWidget {
  const V2Skeleton({super.key, this.rows = 4});
  final int rows;

  @override
  State<V2Skeleton> createState() => _V2SkeletonState();
}

class _V2SkeletonState extends State<V2Skeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100), value: 0.5);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    V2Motion.reduced(context) ? _c.stop() : _c.repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: 0.45, end: 0.9).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
        child: V2Card(
          child: Column(children: [
            for (var i = 0; i < widget.rows; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(children: [
                  Container(width: 36, height: 36, decoration: BoxDecoration(color: V2.separator(context), borderRadius: BorderRadius.circular(10))),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Container(height: 12, width: 150, decoration: BoxDecoration(color: V2.separator(context), borderRadius: BorderRadius.circular(4))),
                      const SizedBox(height: 6),
                      Container(height: 10, width: 90, decoration: BoxDecoration(color: V2.separator(context), borderRadius: BorderRadius.circular(4))),
                    ]),
                  ),
                  Container(height: 12, width: 60, decoration: BoxDecoration(color: V2.separator(context), borderRadius: BorderRadius.circular(4))),
                ]),
              ),
          ]),
        ),
      );
}

class V2Message extends StatelessWidget {
  const V2Message(this.text, {super.key, this.isError = false});
  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) => V2FadeIn(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(text, textAlign: TextAlign.center, style: TextStyle(color: isError ? V2.red(context) : V2.subtle(context))),
        ),
      );
}

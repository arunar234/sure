import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../theme/sure_colors.dart';
import '../utils/money_masker.dart';
import 'api.dart';

/// Shared look of the redesigned screens: grouped cards, large titles, a teal
/// accent, money in tabular figures.
class V2 {
  V2._();

  static const double pad = 16;
  static const double radius = 14;

  static Color accent(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? const Color(0xFF2DD4BF) : const Color(0xFF0F766E);
  static Color onAccent(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? const Color(0xFF002B27) : Colors.white;
  static Color card(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? const Color(0xFF1C1C1E) : Colors.white;
  static Color separator(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA);
  static Color subtle(BuildContext context) => SureColors.of(context).palette.textSecondary;
  static Color green(BuildContext context) => const Color(0xFF30D158);
  static Color red(BuildContext context) => const Color(0xFFFF453A);
  static Color amber(BuildContext context) => const Color(0xFFFFB340);

  static const tabular = [FontFeature.tabularFigures()];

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

class V2Card extends StatelessWidget {
  const V2Card({super.key, required this.child, this.padding = EdgeInsets.zero, this.onTap});
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: padding, child: child);
    return Material(
      color: V2.card(context),
      borderRadius: BorderRadius.circular(V2.radius),
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
  }
}

/// Rows separated by hairlines inside one card.
class V2Group extends StatelessWidget {
  const V2Group({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(Divider(height: 0.5, thickness: 0.5, indent: 62, color: V2.separator(context)));
      rows.add(children[i]);
    }
    return V2Card(child: Column(children: rows));
  }
}

class V2LargeTitle extends StatelessWidget {
  const V2LargeTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
        child: Row(children: [
          Expanded(child: Text(text, style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w700, letterSpacing: -0.5))),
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

class V2Chips<T> extends StatelessWidget {
  const V2Chips({super.key, required this.options, required this.selected, required this.onSelected});
  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final (value, label) in options)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: GestureDetector(
                onTap: () => onSelected(value),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: value == selected ? V2.accent(context) : V2.card(context),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: value == selected ? FontWeight.w600 : FontWeight.w400,
                        color: value == selected ? V2.onAccent(context) : null,
                      )),
                ),
              ),
            ),
        ]),
      );
}

/// Merchant logo, or a colored letter tile.
class V2Avatar extends StatelessWidget {
  const V2Avatar({super.key, required this.label, this.logoUrl, this.color, this.size = 36});
  final String label;
  final String? logoUrl;
  final Color? color;
  final double size;

  static const _palette = [Color(0xFF0A84FF), Color(0xFF30A46C), Color(0xFFFF9500), Color(0xFF5E5CE6), Color(0xFFFF375F), Color(0xFF64D2FF), Color(0xFFBF5AF2), Color(0xFFAC8E68)];

  @override
  Widget build(BuildContext context) {
    final letter = label.trim().isEmpty ? '•' : label.trim()[0].toUpperCase();
    final bg = color ?? _palette[label.hashCode.abs() % _palette.length];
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
      child: Image.network(logoUrl!, width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, __, ___) => fallback),
    );
  }
}

class V2TransactionRow extends StatelessWidget {
  const V2TransactionRow({super.key, required this.t, required this.hidden, this.onTap, this.showAccount = true});
  final FeedTransaction t;
  final bool hidden;
  final VoidCallback? onTap;
  final bool showAccount;

  @override
  Widget build(BuildContext context) {
    final income = t.signedCents > 0;
    final uncategorized = t.categoryName == null && !(t.kind?.contains('transfer') ?? false) && t.kind != 'funds_movement';
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(children: [
          V2Avatar(label: t.displayName, logoUrl: t.merchantLogoUrl),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
              const SizedBox(height: 3),
              Row(children: [
                _Pill(
                  text: t.categoryName ?? (uncategorized ? 'Uncategorized' : (t.kind == 'funds_movement' ? 'Transfer' : 'Other')),
                  color: uncategorized ? V2.amber(context) : V2.hexColor(t.categoryColor, V2.subtle(context)),
                ),
                if (t.pending) ...[const SizedBox(width: 6), _Pill(text: 'Pending', color: V2.subtle(context))],
                if (showAccount && t.accountName != null) ...[
                  const SizedBox(width: 6),
                  Flexible(child: Text(t.accountName!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: V2.subtle(context)))),
                ],
              ]),
            ]),
          ),
          const SizedBox(width: 8),
          Text(V2.money(t.amount, currency: t.currency, hidden: hidden, signed: true),
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, fontFeatures: V2.tabular, color: income ? V2.green(context) : null)),
        ]),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(7)),
        child: Text(text, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w500)),
      );
}

/// A smooth filled line chart.
class V2LineChart extends StatelessWidget {
  const V2LineChart({super.key, required this.points, this.height = 90, this.fill = true});
  final List<SeriesPoint> points;
  final double height;
  final bool fill;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: points.length < 2
            ? const SizedBox()
            : CustomPaint(painter: _LinePainter(points.map((p) => p.value).toList(), V2.accent(context), fill)),
      );
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.values, this.color, this.fill);
  final List<double> values;
  final Color color;
  final bool fill;

  @override
  void paint(Canvas canvas, Size size) {
    final minV = values.reduce((a, b) => a < b ? a : b);
    final maxV = values.reduce((a, b) => a > b ? a : b);
    final span = (maxV - minV).abs() < 1e-9 ? 1.0 : maxV - minV;
    Offset at(int i) => Offset(size.width * i / (values.length - 1), size.height - 4 - (values[i] - minV) / span * (size.height - 8));

    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < values.length; i++) {
      final p0 = at(i - 1), p1 = at(i);
      final mid = Offset((p0.dx + p1.dx) / 2, (p0.dy + p1.dy) / 2);
      path.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
    }
    path.lineTo(at(values.length - 1).dx, at(values.length - 1).dy);

    if (fill) {
      final area = Path.from(path)..lineTo(size.width, size.height)..lineTo(0, size.height)..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: 0.32), color.withValues(alpha: 0)])
              .createShader(Offset.zero & size),
      );
    }
    canvas.drawPath(path, Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(covariant _LinePainter old) => old.values != values || old.color != color;
}

class V2Message extends StatelessWidget {
  const V2Message(this.text, {super.key, this.isError = false});
  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(24),
        child: Text(text, textAlign: TextAlign.center, style: TextStyle(color: isError ? V2.red(context) : V2.subtle(context))),
      );
}

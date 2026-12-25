import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/privacy_provider.dart';
import '../theme/sure_theme.dart';
import 'api.dart';
import 'api_access.dart';
import 'sort_screen.dart';
import 'transfer_review_screen.dart';
import 'ui.dart';

/// Whether last month's recap is worth offering: early in a month, and not
/// opened yet.
Future<DateTime?> unseenRecap([DateTime? now]) async {
  now ??= DateTime.now();
  if (now.day > 10) return null;
  final month = DateTime(now.year, now.month - 1);
  return (await SharedPreferences.getInstance()).getBool(_seenKey(month)) == true ? null : month;
}

String _seenKey(DateTime month) => 'recap_seen_${DateFormat('yyyy-MM').format(month)}';

Route<void> recapRoute({DateTime? month, AuditorApi? api}) => MaterialPageRoute(fullscreenDialog: true, builder: (_) => RecapScreen(month: month, api: api));

/// A month told as a few full-screen pages. They turn on their own; tap to
/// move along, hold to stay, swipe down to leave.
class RecapScreen extends StatefulWidget {
  const RecapScreen({super.key, this.month, this.api});

  /// The last finished one when null.
  final DateTime? month;
  final AuditorApi? api;

  @override
  State<RecapScreen> createState() => _RecapScreenState();
}

typedef _Page = ({Color color, Widget Function(BuildContext) build});

class _RecapScreenState extends State<RecapScreen> with ApiAccess, SingleTickerProviderStateMixin {
  static const _stay = Duration(seconds: 7);
  static final _dark = SureTheme.dark;
  static final _today = DateTime.now();
  late DateTime _month = widget.month ?? DateTime(_today.year, _today.month - 1);
  late final AnimationController _clock = AnimationController(vsync: this, duration: _stay)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) _turn(1);
    });
  Recap? _data;
  String? _error;
  int _page = 0;
  DateTime? _pressed;

  @override
  AuditorApi? get givenApi => widget.api;

  /// Pages only turn by themselves for someone who can see them move.
  bool get _runs => !V2Motion.reduced(context) && !MediaQuery.accessibleNavigationOf(context);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final month = _month;
    try {
      final data = await (await api())?.recap(month);
      if (!mounted || data == null || month != _month) return;
      setState(() {
        _data = data;
        _error = null;
        _page = 0;
      });
      _start();
      if (data.finished) (await SharedPreferences.getInstance()).setBool(_seenKey(month), true).ignore();
    } catch (_) {
      if (mounted && month == _month) setState(() => _error = "Couldn't load this month. Check Tailscale and try again.");
    }
  }

  void _start() {
    _clock.value = 0;
    if (_runs && _page < _pages(_data!).length - 1) _clock.forward();
  }

  void _turn(int by) {
    final d = _data;
    if (d == null) return;
    final to = (_page + by).clamp(0, _pages(d).length - 1);
    if (to == _page) return by < 0 ? _start() : null;
    HapticFeedback.selectionClick();
    setState(() => _page = to);
    _start();
  }

  void _hold() {
    _pressed = DateTime.now();
    _clock.stop();
  }

  void _release() {
    _pressed = null;
    final d = _data;
    if (d != null && _runs && _page < _pages(d).length - 1) _clock.forward();
  }

  void _show(DateTime month) {
    _clock.stop();
    setState(() {
      _month = month;
      _data = null;
      _error = null;
    });
    _load();
  }

  Future<void> _go(Widget screen) async {
    _clock.stop();
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    if (mounted) _show(_month);
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final pages = d == null ? const <_Page>[] : _pages(d);
    final color = pages.isEmpty ? const Color(0xFF17171A) : pages[_page].color;
    // The story has its own dark pages whatever the app's theme is.
    return Theme(
      data: _dark,
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: Colors.black,
          body: AnimatedContainer(
            duration: V2Motion.of(context, const Duration(milliseconds: 500)),
            curve: V2.ease,
            decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [color, Color.lerp(color, Colors.black, 0.6)!])),
            child: SafeArea(
              child: Column(children: [
                Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 0), child: _Segments(count: math.max(1, pages.length), page: _page, clock: _clock)),
                _bar(context, d),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (_) => _hold(),
                    onTapUp: (t) {
                      final held = _pressed == null ? Duration.zero : DateTime.now().difference(_pressed!);
                      _release();
                      if (held < const Duration(milliseconds: 280)) _turn(t.localPosition.dx < MediaQuery.sizeOf(context).width * 0.3 ? -1 : 1);
                    },
                    onTapCancel: _release,
                    onHorizontalDragEnd: (e) {
                      if ((e.primaryVelocity ?? 0).abs() > 150) _turn(e.primaryVelocity! < 0 ? 1 : -1);
                    },
                    onVerticalDragEnd: (e) {
                      if ((e.primaryVelocity ?? 0) > 500) Navigator.maybePop(context);
                    },
                    child: AnimatedSwitcher(
                      duration: V2Motion.of(context, const Duration(milliseconds: 360)),
                      switchInCurve: const Interval(0.25, 1, curve: V2.ease),
                      switchOutCurve: const Interval(0.55, 1),
                      child: SizedBox.expand(key: ValueKey((_month, _page, d == null, _error)), child: _content(context, pages)),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, List<_Page> pages) {
    if (_error != null) return Center(child: V2Message(_error!, isError: true));
    if (pages.isEmpty) return const Center(child: CircularProgressIndicator.adaptive(backgroundColor: Colors.white));
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 26),
        child: ConstrainedBox(constraints: BoxConstraints(minHeight: box.maxHeight), child: Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.only(bottom: 56), child: pages[_page].build(context)))),
      ),
    );
  }

  Widget _bar(BuildContext context, Recap? d) {
    final latest = DateTime(_today.year, _today.month);
    final first = d?.firstMonth ?? _month;
    final before = DateTime(_month.year, _month.month - 1), after = DateTime(_month.year, _month.month + 1);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(children: [
        IconButton(tooltip: 'Earlier month', icon: const Icon(Icons.chevron_left), onPressed: before.isBefore(first) ? null : () => _show(before)),
        V2AnimatedText(DateFormat.yMMMM().format(_month), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        IconButton(tooltip: 'Later month', icon: const Icon(Icons.chevron_right), onPressed: after.isAfter(latest) ? null : () => _show(after)),
        const Spacer(),
        IconButton(tooltip: 'Close', icon: const Icon(Icons.close), onPressed: () => Navigator.maybePop(context)),
      ]),
    );
  }

  // --- The pages ---------------------------------------------------------------

  static const _dim = Color(0xCCFFFFFF);
  static const _big = TextStyle(fontSize: 30, fontWeight: FontWeight.w700, height: 1.15, letterSpacing: -0.4);

  String _money(double v, {bool signed = false}) => V2.money(v, currency: _data?.currency ?? 'USD', hidden: context.read<PrivacyProvider>().hidden, decimals: 0, signed: signed);

  /// Lines that arrive one after another.
  Widget _lines(List<Widget> children) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [for (final (i, c) in children.indexed) V2FadeIn(delay: Duration(milliseconds: 160 + 90 * i), offset: 18, child: c)],
      );

  List<_Page> _pages(Recap d) {
    final name = DateFormat.MMMM().format(d.month);
    if (d.purchases == 0 && d.income == 0 && d.spent == 0) {
      return [(color: const Color(0xFF3A3A40), build: (_) => _lines([Text('Nothing to tell about $name', style: _big)]))];
    }
    return [
      (color: const Color(0xFF0B5E57), build: (_) => _spent(d, name)),
      if (d.categories.isNotEmpty) (color: const Color(0xFF3B3A9E), build: (_) => _where(d)),
      if (d.biggest.isNotEmpty) (color: const Color(0xFF8A3A12), build: (_) => _biggest(d)),
      if (d.favorite != null || d.quietDays > 0) (color: const Color(0xFF8C1D4A), build: (_) => _habits(d)),
      (color: const Color(0xFF14532D), build: (_) => _kept(d, name)),
      if (d.netWorth.length > 1) (color: const Color(0xFF1E3A6E), build: (_) => _worth(d)),
      if (d.unsorted > 0 || d.unconfirmedTransfers > 0) (color: const Color(0xFF43434A), build: (context) => _tidy(context, d)),
    ];
  }

  Widget _spent(Recap d, String name) {
    final usual = d.normalSpent;
    final against = usual ?? d.previousSpent;
    final change = d.spent - against;
    final since = usual != null ? 'a usual month' : DateFormat.MMMM().format(DateTime(d.month.year, d.month.month - 1));
    return _lines([
      Text(d.finished ? 'In $name you spent' : 'So far in $name you’ve spent', style: const TextStyle(fontSize: 20, color: _dim)),
      _CountUp(d.spent, format: _money, style: const TextStyle(fontSize: 58, fontWeight: FontWeight.w800, letterSpacing: -1.5, fontFeatures: V2.tabular)),
      const SizedBox(height: 12),
      if (against > 0) Text(change.abs() < math.max(20, against * 0.03) ? 'About the same as $since.' : '${_money(change.abs())} ${change > 0 ? 'more' : 'less'} than $since.', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
      Text('${NumberFormat.decimalPattern().format(d.purchases)} purchase${d.purchases == 1 ? '' : 's'}', style: const TextStyle(fontSize: 17, color: _dim)),
    ]);
  }

  Widget _where(Recap d) {
    final top = d.categories.map((c) => c.total).reduce(math.max);
    return _lines([
      Text('Most went to ${d.categories.first.name}', style: _big),
      const SizedBox(height: 26),
      for (final (i, c) in d.categories.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
              Text(_money(c.total), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, fontFeatures: V2.tabular)),
            ]),
            const SizedBox(height: 7),
            _GrowingBar(share: c.total / top, delay: 0.1 * i, strong: i == 0),
          ]),
        ),
    ]);
  }

  Widget _biggest(Recap d) => _lines([
        Text(d.biggest.length == 1 ? 'The biggest purchase' : 'The biggest purchases', style: _big),
        const SizedBox(height: 22),
        for (final b in d.biggest)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(children: [
              V2Avatar(label: b.name, logoUrl: b.logoUrl, size: 42),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(b.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  Text(DateFormat('EEEE, MMM d').format(b.date), style: const TextStyle(fontSize: 14, color: _dim)),
                ]),
              ),
              const SizedBox(width: 10),
              Text(_money(b.amount), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, fontFeatures: V2.tabular)),
            ]),
          ),
      ]);

  Widget _habits(Recap d) {
    final f = d.favorite, busiest = d.busiestDay;
    return _lines([
      if (f != null) ...[
        V2Avatar(label: f.name, logoUrl: f.logoUrl, size: 84),
        const SizedBox(height: 22),
        Text('${f.count} times at ${f.name}', style: _big),
        const SizedBox(height: 6),
        Text('${_money(f.total)} in all, more often than anywhere else.', style: const TextStyle(fontSize: 18, color: _dim)),
        const SizedBox(height: 30),
      ],
      if (busiest != null) Text('${DateFormat('EEEE, MMMM d').format(busiest.date)} was the biggest day, at ${_money(busiest.total)}.', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      if (d.quietDays > 0) ...[
        const SizedBox(height: 10),
        Text('On ${d.quietDays} day${d.quietDays == 1 ? '' : 's'} you bought nothing at all.', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      ],
    ]);
  }

  Widget _kept(Recap d, String name) {
    final top = math.max(1.0, math.max(d.income, d.spent));
    final kept = d.saved >= 0;
    Widget bar(String label, double value, double delay, bool strong) => Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
              Text(_money(value), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, fontFeatures: V2.tabular)),
            ]),
            const SizedBox(height: 7),
            _GrowingBar(share: value / top, delay: delay, strong: strong),
          ]),
        );
    return _lines([
      Text(kept ? 'You kept' : 'You spent more than came in, by', style: const TextStyle(fontSize: 20, color: _dim)),
      _CountUp(d.saved.abs(), format: _money, style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w800, letterSpacing: -1.2, fontFeatures: V2.tabular)),
      if (kept && d.income > 0) Text('${(d.saved / d.income * 100).round()}% of what came in', style: const TextStyle(fontSize: 18, color: _dim)),
      const SizedBox(height: 30),
      bar('Came in', d.income, 0.1, true),
      bar('Went out', d.spent, 0.2, false),
    ]);
  }

  Widget _worth(Recap d) {
    final start = d.netWorth.first.value, end = d.netWorth.last.value, change = end - start;
    return _lines([
      Text('Net worth ${change >= 0 ? 'grew by' : 'fell by'}', style: const TextStyle(fontSize: 20, color: _dim)),
      _CountUp(change.abs(), format: _money, style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w800, letterSpacing: -1.2, fontFeatures: V2.tabular)),
      Text('From ${_money(start)} to ${_money(end)}', style: const TextStyle(fontSize: 18, color: _dim)),
      const SizedBox(height: 28),
      IgnorePointer(child: V2LineChart(points: d.netWorth, height: 180, label: 'Net worth over the month')),
    ]);
  }

  Widget _tidy(BuildContext context, Recap d) => _lines([
        const Text('This story can get truer', style: _big),
        const SizedBox(height: 12),
        Text(
          [
            if (d.unconfirmedTransfers > 0) '${d.unconfirmedTransfers} payment${d.unconfirmedTransfers == 1 ? '' : 's'} that look like moves between your own accounts still count as spending.',
            if (d.unsorted > 0) '${d.unsorted} purchase${d.unsorted == 1 ? '' : 's'} worth ${_money(d.unsortedTotal)} ${d.unsorted == 1 ? 'has' : 'have'} no category.',
          ].join(' '),
          style: const TextStyle(fontSize: 18, height: 1.4, color: _dim),
        ),
        const SizedBox(height: 26),
        if (d.unconfirmedTransfers > 0) _action('Confirm transfers', Icons.swap_horiz, () => _go(TransferReviewScreen(api: widget.api))),
        if (d.unsorted > 0) _action('Sort purchases', Icons.style_outlined, () => _go(SortScreen(api: widget.api))),
      ]);

  Widget _action(String label, IconData icon, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: FilledButton.icon(
          onPressed: onTap,
          icon: Icon(icon),
          label: Text(label),
          style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: const Color(0xFF17171A), minimumSize: const Size.fromHeight(52), textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        ),
      );
}

/// How far along the story is, one segment a page.
class _Segments extends StatelessWidget {
  const _Segments({required this.count, required this.page, required this.clock});
  final int count;
  final int page;
  final Animation<double> clock;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Page ${page + 1} of $count',
        child: RepaintBoundary(child: CustomPaint(size: const Size(double.infinity, 3), painter: _SegmentPainter(count: count, page: page, clock: clock))),
      );
}

class _SegmentPainter extends CustomPainter {
  _SegmentPainter({required this.count, required this.page, required this.clock}) : super(repaint: clock);
  final int count;
  final int page;
  final Animation<double> clock;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = 5.0;
    final width = (size.width - gap * (count - 1)) / count;
    void bar(double left, double w, double alpha) => canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(left, 0, w, size.height), Radius.circular(size.height / 2)), Paint()..color = Colors.white.withValues(alpha: alpha));
    for (var i = 0; i < count; i++) {
      final left = i * (width + gap);
      bar(left, width, 0.32);
      // The last page waits for you, so its segment is simply full.
      final filled = i < page || (i == page && (i == count - 1 || !clock.isAnimating && clock.value == 0)) ? 1.0 : (i == page ? clock.value : 0.0);
      if (filled > 0) bar(left, width * filled, 1);
    }
  }

  @override
  bool shouldRepaint(_SegmentPainter old) => old.count != count || old.page != page;
}

/// An amount that counts up to itself when it appears.
class _CountUp extends StatelessWidget {
  const _CountUp(this.value, {required this.format, required this.style});
  final double value;
  final String Function(double) format;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Semantics(
        label: format(value),
        excludeSemantics: true,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: value),
            duration: V2Motion.of(context, const Duration(milliseconds: 1300)),
            curve: Curves.easeOutQuart,
            builder: (context, v, _) => Text(format(v), style: style, maxLines: 1),
          ),
        ),
      );
}

class _GrowingBar extends StatelessWidget {
  const _GrowingBar({required this.share, required this.delay, this.strong = false});
  final double share;

  /// How much of the time to wait first, 0 to 1.
  final double delay;
  final bool strong;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: share.clamp(0.0, 1.0)),
        duration: V2Motion.of(context, const Duration(milliseconds: 1100)),
        curve: Interval(delay.clamp(0.0, 0.6), 1, curve: V2.ease),
        builder: (context, f, _) => Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(widthFactor: math.max(0.01, f), child: Container(height: 10, decoration: BoxDecoration(color: Colors.white.withValues(alpha: strong ? 1 : 0.62), borderRadius: BorderRadius.circular(5)))),
        ),
      );
}

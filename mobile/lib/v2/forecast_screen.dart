import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/privacy_provider.dart';
import 'api.dart';
import 'api_access.dart';
import 'ui.dart';

/// Where cash is heading: today's balance with the bills, card payments and
/// paychecks ahead of it. Tap anything that won't happen to leave it out.
class ForecastScreen extends StatefulWidget {
  const ForecastScreen({super.key, this.api});
  final AuditorApi? api;

  /// Where the keys of events left out of the forecast are saved.
  static const leftOut = 'forecast_left_out';

  @override
  State<ForecastScreen> createState() => _ForecastScreenState();
}

class _ForecastScreenState extends State<ForecastScreen> with ApiAccess {
  static const _ranges = [(30, '30 days'), (60, '60 days'), (90, '90 days')];
  final _scrubbed = ValueNotifier<SeriesPoint?>(null);
  CashForecast? _data;
  String? _error;
  int _days = 30;
  Set<String> _without = {};
  List<SeriesPoint> _points = const [];

  @override
  AuditorApi? get givenApi => widget.api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _scrubbed.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final without = (await SharedPreferences.getInstance()).getStringList(ForecastScreen.leftOut)?.toSet() ?? {};
      final data = await (await api())?.cashForecast();
      if (!mounted || data == null) return;
      setState(() {
        _data = data;
        _without = without;
        _error = null;
        _plan();
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load the forecast. Check Tailscale and pull to retry.");
    }
  }

  void _plan() => _points = _data!.balances(_days, _without);

  Future<void> _toggle(ForecastEvent e) async {
    setState(() {
      _without = {..._without};
      if (!_without.remove(e.key)) _without.add(e.key);
      _plan();
    });
    await (await SharedPreferences.getInstance()).setStringList(ForecastScreen.leftOut, _without.toList());
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    final d = _data;
    return Scaffold(
      appBar: AppBar(title: const Text('Cash ahead')),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 40),
          children: [
            if (_error != null) V2Message(_error!, isError: true),
            if (_error == null || d != null) V2Handoff(ready: d != null, placeholder: const V2Skeleton(rows: 6), child: d == null ? const SizedBox() : _body(d, hidden)),
          ],
        ),
      ),
    );
  }

  Widget _body(CashForecast d, bool hidden) {
    final lowest = _points.reduce((a, b) => b.value < a.value ? b : a);
    final last = d.today.add(Duration(days: _days));
    final events = d.events.where((e) => !e.date.isAfter(last)).toList();
    String money(double v, {bool signed = false}) => V2.money(v, currency: d.currency, hidden: hidden, decimals: 0, signed: signed);
    final byDay = <DateTime, List<ForecastEvent>>{};
    for (final e in events) {
      byDay.putIfAbsent(e.date, () => []).add(e);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ValueListenableBuilder(
        valueListenable: _scrubbed,
        builder: (context, at, _) {
          final day = at ?? lowest;
          final short = day.value < 0;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(at != null ? DateFormat('EEEE, MMMM d').format(at.date) : 'Lowest before everyday spending, ${V2.dayLabel(lowest.date) == 'Today' ? 'today' : DateFormat.MMMd().format(lowest.date)}', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
              V2RollingText(money(day.value), still: at != null, style: TextStyle(fontSize: 38, fontWeight: FontWeight.w700, letterSpacing: -0.5, fontFeatures: V2.tabular, color: short ? V2.red(context) : null)),
              Text(
                short && at == null ? 'You would run short that day.' : '${money(d.balance)} now, ${money(_points.last.value)} on ${DateFormat.MMMd().format(last)}',
                style: TextStyle(fontSize: 14, color: short && at == null ? V2.red(context) : V2.subtle(context)),
              ),
            ]),
          );
        },
      ),
      const SizedBox(height: 10),
      V2LineChart(points: _points, height: 180, baseline: lowest.value < d.balance * 0.35 ? 0 : null, label: 'Cash over the next $_days days', onScrub: (p) => _scrubbed.value = p),
      const SizedBox(height: 12),
      V2Chips<int>(options: _ranges, selected: _days, onSelected: (v) => setState(() {
            _days = v;
            _plan();
          })),
      if (events.isEmpty)
        const V2Message('Nothing expected in this time. Paychecks and bills show up here once they have repeated three times.')
      else ...[
        const V2Section('What’s expected'),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Text('Tap one to leave it out.', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
        ),
        V2Group(children: [
          for (final (i, day) in byDay.entries.indexed)
            for (final e in day.value)
              V2FadeIn(key: ValueKey('${e.key} ${e.date}'), delay: V2FadeIn.stagger(i), child: _EventRow(e: e, counted: !_without.contains(e.key), currency: d.currency, hidden: hidden, onTap: () => _toggle(e))),
        ]),
      ],
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
        child: Text(
          [
            'Starts from ${d.accounts.join(', ')}. Everyday spending isn’t in here, only what has a date, so expect to have less than this.',
            for (final c in d.cardsWithoutBill) '$c isn’t either: its bank hasn’t shared the bill.',
          ].join(' '),
          style: TextStyle(fontSize: 13, height: 1.4, color: V2.subtle(context)),
        ),
      ),
    ]);
  }
}

class _EventRow extends StatelessWidget {
  const _EventRow({required this.e, required this.counted, required this.currency, required this.hidden, required this.onTap});
  final ForecastEvent e;
  final bool counted;
  final String currency;
  final bool hidden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final why = switch (e.kind) {
      'card' => 'Card bill',
      'bill' => 'Tracked bill',
      _ => e.seen == null ? 'Repeats' : 'Seen ${e.seen} times',
    };
    return MergeSemantics(
      child: Semantics(
        button: true,
        checked: counted,
        child: V2Row(
          onTap: onTap,
          child: AnimatedOpacity(
            opacity: counted ? 1 : 0.45,
            duration: V2Motion.of(context, V2.medium),
            child: Row(children: [
              e.kind == 'card'
                  ? Container(width: 36, height: 36, decoration: BoxDecoration(color: const Color(0xFF5E5CE6), borderRadius: BorderRadius.circular(10)), child: const Icon(Icons.credit_card, size: 20, color: Colors.white))
                  : V2Avatar(label: e.name, logoUrl: e.logoUrl),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                  Text('${DateFormat('EEE, MMM d').format(e.date)} · $why', maxLines: 2, style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
                ]),
              ),
              const SizedBox(width: 8),
              Text(V2.money(e.amount, currency: currency, hidden: hidden, signed: true, decimals: 0),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, fontFeatures: V2.tabular, color: e.amount > 0 ? V2.green(context) : null, decoration: counted ? null : TextDecoration.lineThrough)),
            ]),
          ),
        ),
      ),
    );
  }
}

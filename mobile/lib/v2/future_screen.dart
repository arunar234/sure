import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/privacy_provider.dart';
import 'api.dart';
import 'api_access.dart';
import 'ui.dart';

/// One large sum in ([amount] above zero) or out, [years] from now.
typedef LifeEvent = ({String name, double amount, int years});

/// Investments carried forward a month at a time, in today's money: they grow,
/// savings go in until work stops, and living costs come out from then on.
class FuturePlan {
  const FuturePlan({this.monthly = 1000, this.growth = 5, this.stopIn = 15, this.spending = 80000, this.crash = false, this.events = const []});

  final double monthly;

  /// Percent a year, over and above inflation.
  final double growth;
  final int stopIn;
  final double spending;

  /// Investments lose 30% a year from now.
  final bool crash;
  final List<LifeEvent> events;

  static const horizon = 45;

  FuturePlan copyWith({double? monthly, double? growth, int? stopIn, double? spending, bool? crash, List<LifeEvent>? events}) =>
      FuturePlan(monthly: monthly ?? this.monthly, growth: growth ?? this.growth, stopIn: stopIn ?? this.stopIn, spending: spending ?? this.spending, crash: crash ?? this.crash, events: events ?? this.events);

  /// What is left at the end of each year, starting with today.
  List<double> run(double start) {
    final rate = math.pow(1 + growth / 100, 1 / 12) - 1;
    var value = start;
    final out = [start];
    for (var month = 1; month <= horizon * 12; month++) {
      if (value > 0) value *= 1 + rate;
      value += month <= stopIn * 12 ? monthly : -spending / 12;
      if (crash && month == 12) value *= 0.7;
      if (month % 12 == 0) {
        for (final e in events) {
          if (e.years * 12 == month) value += e.amount;
        }
      }
      // Once it's gone it stays gone, unless there is still work or a windfall.
      value = math.max(0, value);
      if (month % 12 == 0) out.add(value);
    }
    return out;
  }

  /// Years until it runs out, or null if it lasts.
  int? emptyIn(double start) {
    final i = run(start).indexWhere((v) => v <= 0, 1);
    return i < 0 ? null : i;
  }

  /// The soonest work could stop with the money still lasting, if ever.
  int? earliestStop(double start) {
    for (var years = 0; years <= 40; years++) {
      if (copyWith(stopIn: years).emptyIn(start) == null) return years;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'monthly': monthly, 'growth': growth, 'stop_in': stopIn, 'spending': spending, 'crash': crash,
        'events': [for (final e in events) {'name': e.name, 'amount': e.amount, 'years': e.years}],
      };

  factory FuturePlan.fromJson(Map<String, dynamic> j) => FuturePlan(
        monthly: (j['monthly'] as num).toDouble(),
        growth: (j['growth'] as num).toDouble(),
        stopIn: (j['stop_in'] as num).toInt(),
        spending: (j['spending'] as num).toDouble(),
        crash: j['crash'] == true,
        events: [for (final e in j['events'] as List) (name: e['name'].toString(), amount: (e['amount'] as num).toDouble(), years: (e['years'] as num).toInt())],
      );
}

/// Where investments could go over the coming decades, and what would change
/// if you saved more, stopped sooner, bought a house or hit a crash.
class FutureScreen extends StatefulWidget {
  const FutureScreen({super.key, this.api});
  final AuditorApi? api;

  @override
  State<FutureScreen> createState() => _FutureScreenState();
}

class _FutureScreenState extends State<FutureScreen> with ApiAccess {
  static const _saved = 'future_plan';
  final _scrubbed = ValueNotifier<SeriesPoint?>(null);
  final _thisYear = DateTime.now().year;
  double? _start;
  String _currency = 'USD';
  String? _error;
  FuturePlan _plan = const FuturePlan();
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
      final saved = (await SharedPreferences.getInstance()).getString(_saved);
      final portfolio = await (await api())?.portfolio();
      if (!mounted || portfolio == null) return;
      setState(() {
        if (saved != null) _plan = FuturePlan.fromJson(jsonDecode(saved) as Map<String, dynamic>);
        _start = portfolio.value;
        _currency = portfolio.currency;
        _error = null;
        _draw();
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load your investments. Check Tailscale and pull to retry.");
    }
  }

  void _draw() => _points = [for (final (i, v) in _plan.run(_start!).indexed) SeriesPoint(DateTime(_thisYear + i), v)];

  void _set(FuturePlan plan, {bool save = true}) {
    setState(() {
      _plan = plan;
      _draw();
    });
    if (save) _save();
  }

  Future<void> _save() async => (await SharedPreferences.getInstance()).setString(_saved, jsonEncode(_plan.toJson()));

  Future<void> _addEvent() async {
    final added = await showModalBottomSheet<LifeEvent>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: V2.background(context),
      sheetAnimationStyle: v2SheetStyle(context),
      builder: (_) => _EventSheet(thisYear: _thisYear),
    );
    if (added != null && mounted) _set(_plan.copyWith(events: [..._plan.events, added]..sort((a, b) => a.years.compareTo(b.years))));
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    final start = _start;
    return Scaffold(
      appBar: AppBar(title: const Text('Your future')),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 40),
          children: [
            if (_error != null) V2Message(_error!, isError: true),
            if (_error == null || start != null) V2Handoff(ready: start != null, placeholder: const V2Skeleton(rows: 7), child: start == null ? const SizedBox() : _body(start, hidden)),
          ],
        ),
      ),
    );
  }

  Widget _body(double start, bool hidden) {
    final p = _plan;
    String money(double v) => V2.money(v, currency: _currency, hidden: hidden, decimals: 0);
    final empty = p.emptyIn(start), earliest = p.earliestStop(start);
    final worse = p.copyWith(growth: p.growth - 2).emptyIn(start);
    final stop = _thisYear + p.stopIn;
    final small = TextStyle(fontSize: 13, color: V2.subtle(context));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: ValueListenableBuilder(
          valueListenable: _scrubbed,
          builder: (context, at, _) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(at != null ? 'In ${at.date.year}' : 'If you stop working in $stop', style: small),
            at != null
                ? Text(money(at.value), style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -0.5, fontFeatures: V2.tabular))
                : V2AnimatedText(empty == null ? 'The money lasts' : 'It runs out in ${_thisYear + empty}', style: TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -0.5, color: empty == null ? null : V2.red(context))),
            Text(
              worse == empty
                  ? (empty == null ? 'Even with 2 points less growth a year.' : 'About the same with 2 points less growth.')
                  : 'With 2 points less growth a year, it runs out in ${_thisYear + worse!}.',
              style: TextStyle(fontSize: 14.5, color: V2.subtle(context)),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 10),
      V2LineChart(points: _points, height: 190, label: 'Investments over the next ${FuturePlan.horizon} years', onScrub: (v) => _scrubbed.value = v),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 14),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('$_thisYear', style: small), Text('${_thisYear + FuturePlan.horizon}', style: small)]),
      ),
      V2Card(
        onTap: earliest == null || earliest == p.stopIn ? null : () => _set(p.copyWith(stopIn: earliest)),
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          Icon(Icons.flag_outlined, color: V2.accent(context)),
          const SizedBox(width: 12),
          Expanded(
            child: V2AnimatedText(
              earliest == null ? 'Not within 40 years on this plan. Saving more or living on less changes that.' : 'The soonest you could stop: ${earliest == 0 ? 'now' : _thisYear + earliest}',
              style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
            ),
          ),
          if (earliest != null && earliest != p.stopIn) Text('Try it', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: V2.readable(V2.accent(context), V2.card(context)))),
        ]),
      ),
      const V2Section('What if'),
      V2Card(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
        child: Column(children: [
          V2ValueSlider(label: 'Stop working in', value: p.stopIn.toDouble(), max: 40, step: 1, format: (v) => '${_thisYear + v.round()}', onChanged: (v) => _set(p.copyWith(stopIn: v.round()), save: false), onSettled: (_) => _save()),
          V2ValueSlider(label: 'Invest each month until then', value: p.monthly, max: 15000, step: 250, format: money, onChanged: (v) => _set(p.copyWith(monthly: v), save: false), onSettled: (_) => _save()),
          V2ValueSlider(label: 'Live on, a year, after that', value: p.spending, min: 20000, max: 250000, step: 5000, format: money, onChanged: (v) => _set(p.copyWith(spending: v), save: false), onSettled: (_) => _save()),
          V2ValueSlider(label: 'Growth a year, after inflation', value: p.growth, max: 10, step: 0.5, format: (v) => '${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1)}%', onChanged: (v) => _set(p.copyWith(growth: v), save: false), onSettled: (_) => _save()),
        ]),
      ),
      const SizedBox(height: 10),
      V2Card(
        child: V2SwitchTile(
          title: const Text('A crash next year', style: TextStyle(fontSize: 15.5)),
          subtitle: const Text('Investments lose 30%'),
          value: p.crash,
          onChanged: (v) => _set(p.copyWith(crash: v)),
        ),
      ),
      V2Section('Big moments', action: 'Add', onAction: _addEvent),
      p.events.isEmpty
          ? Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Text('A house, college, an inheritance. Add one to see what it does.', style: TextStyle(fontSize: 14, color: V2.subtle(context))))
          : V2Group(indent: V2Group.plain, children: [
              for (final (i, e) in p.events.indexed)
                V2Row(
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                        Text('${_thisYear + e.years}', style: small),
                      ]),
                    ),
                    Text(V2.money(e.amount, currency: _currency, hidden: hidden, decimals: 0, signed: true), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, fontFeatures: V2.tabular, color: e.amount > 0 ? V2.green(context) : null)),
                    IconButton(tooltip: 'Remove ${e.name}', icon: Icon(Icons.close, size: 18, color: V2.subtle(context)), onPressed: () => _set(p.copyWith(events: [...p.events]..removeAt(i)))),
                  ]),
                ),
            ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 0),
        child: Text(
          'Starts from the ${money(start)} you have invested. Everything is in today’s money. Taxes, Social Security and your home aren’t in it, and markets never move in a straight line, so read this as a rough guide and not advice.',
          style: TextStyle(fontSize: 13, height: 1.4, color: V2.subtle(context)),
        ),
      ),
    ]);
  }
}

class _EventSheet extends StatefulWidget {
  const _EventSheet({required this.thisYear});
  final int thisYear;

  @override
  State<_EventSheet> createState() => _EventSheetState();
}

class _EventSheetState extends State<_EventSheet> {
  final _name = TextEditingController();
  final _amount = TextEditingController();
  bool _comesIn = false;
  double _years = 5;

  double? get _value => double.tryParse(_amount.text.replaceAll(RegExp(r'[^\d.]'), ''));

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('A big moment', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          V2Segmented<bool>(segments: const [(false, 'Costs money', null), (true, 'Brings money', null)], selected: _comesIn, onChanged: (v) => setState(() => _comesIn = v)),
          const SizedBox(height: 12),
          V2Card(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2), child: TextField(controller: _name, textCapitalization: TextCapitalization.sentences, decoration: V2.bareField(context, _comesIn ? 'Inheritance' : 'House down payment'), style: const TextStyle(fontSize: 16))),
          const SizedBox(height: 10),
          V2Card(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            child: TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {}), decoration: V2.bareField(context, 'Amount in today’s money'), style: const TextStyle(fontSize: 16)),
          ),
          const SizedBox(height: 14),
          V2ValueSlider(label: 'When', value: _years, min: 1, max: 40, step: 1, format: (v) => '${widget.thisYear + v.round()}', onChanged: (v) => setState(() => _years = v)),
          const SizedBox(height: 8),
          FilledButton(
            style: V2.solidButton(context),
            onPressed: (_value ?? 0) <= 0
                ? null
                : () => Navigator.pop<LifeEvent>(context, (
                      name: _name.text.trim().isEmpty ? (_comesIn ? 'Money in' : 'Big expense') : _name.text.trim(),
                      amount: _comesIn ? _value! : -_value!,
                      years: _years.round(),
                    )),
            child: const Text('Add to the plan'),
          ),
        ]),
      );
}

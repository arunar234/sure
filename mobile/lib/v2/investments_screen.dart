import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/account.dart';
import '../providers/accounts_provider.dart';
import '../providers/privacy_provider.dart';
import 'account_screen.dart';
import 'api.dart';
import 'api_access.dart';
import 'ui.dart';

enum _Sort { value, today, gain }

/// Everything invested as one portfolio: each holding added up across
/// accounts, how much of the whole it is, and what it has made.
class InvestmentsScreen extends StatefulWidget {
  const InvestmentsScreen({super.key, this.api});
  final AuditorApi? api;

  @override
  State<InvestmentsScreen> createState() => _InvestmentsScreenState();
}

class _InvestmentsScreenState extends State<InvestmentsScreen> with ApiAccess {
  Portfolio? _data;
  String? _error;
  bool _byAccount = false;
  _Sort _sort = _Sort.value;

  @override
  AuditorApi? get givenApi => widget.api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final data = await (await api())?.portfolio();
      if (!mounted || data == null) return;
      setState(() {
        _data = data;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load investments. Check Tailscale and pull to retry.");
    }
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    final d = _data;
    return Scaffold(
      appBar: AppBar(title: const Text('Investments')),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 40),
          children: [
            if (_error != null) V2Message(_error!, isError: true),
            if (_error == null || d != null) V2Handoff(ready: d != null, placeholder: const V2Skeleton(rows: 7), child: d == null ? const SizedBox() : _body(d, hidden)),
          ],
        ),
      ),
    );
  }

  Widget _body(Portfolio d, bool hidden) {
    if (d.positions.isEmpty) return const V2Message('No holdings yet. They show up once a brokerage is connected.');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          V2RollingText(V2.money(d.value, currency: d.currency, hidden: hidden), style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w700, letterSpacing: -0.5, fontFeatures: V2.tabular)),
          const SizedBox(height: 4),
          Wrap(spacing: 18, runSpacing: 2, children: [
            if (d.day != null) ChangeText(d.day!, label: 'today', currency: d.currency, hidden: hidden),
            if (d.gain != null) ChangeText(d.gain!, label: 'in all', currency: d.currency, hidden: hidden),
          ]),
        ]),
      ),
      const SizedBox(height: 16),
      _split(d, hidden),
      const SizedBox(height: 16),
      V2Segmented<bool>(
        segments: const [(false, 'Holdings', null), (true, 'Accounts', null)],
        selected: _byAccount,
        onChanged: (v) => setState(() => _byAccount = v),
      ),
      const SizedBox(height: 12),
      AnimatedSwitcher(
        duration: V2Motion.of(context, V2.medium),
        switchInCurve: V2.ease,
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [
          for (final p in previous) Positioned(top: 0, left: 0, right: 0, child: p),
          if (current != null) current,
        ]),
        child: _byAccount ? _accounts(d, hidden) : _holdings(d, hidden),
      ),
      if (d.notCounted.isNotEmpty) ...[
        const V2Section('Not counted here'),
        V2Group(indent: V2Group.plain, children: [
          for (final a in d.notCounted) _accountRow(a.id, a.name, V2.money(a.value, currency: d.currency, hidden: hidden, decimals: 0), 'Left out of your reports'),
        ]),
      ],
    ]);
  }

  /// The largest few parts and the rest, as one bar.
  Widget _split(Portfolio d, bool hidden) {
    final parts = _byAccount
        ? [for (final a in d.accounts) (a.id, a.name, a.weight)]
        : [for (final p in d.positions) (p.id, p.ticker, p.weight)];
    final shown = parts.take(V2Series.count).toList();
    final rest = parts.skip(V2Series.count).fold<double>(0, (s, p) => s + p.$3);
    final shares = [
      for (final (i, p) in shown.indexed) V2Share(id: '$i', label: p.$2, share: p.$3 / 100, color: V2Series.of(context, i)),
      if (rest > 0) V2Share(id: 'rest', label: 'Other', share: rest / 100, color: V2Series.of(context, V2Series.count)),
    ];
    final top = d.positions.first;
    // A fund spreads the risk itself; one company doesn't.
    final oneCompany = !RegExp(r'\b(etf|fund|trust|index|tr|shares|idx)\b', caseSensitive: false).hasMatch(top.name);
    return V2Card(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        V2ShareBar(parts: shares),
        const SizedBox(height: 12),
        AnimatedSwitcher(
          duration: V2Motion.of(context, V2.medium),
          child: Wrap(key: ValueKey(_byAccount), spacing: 14, runSpacing: 6, children: [
            for (final s in shares)
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 9, height: 9, decoration: BoxDecoration(color: s.color, borderRadius: BorderRadius.circular(3))),
                const SizedBox(width: 6),
                Flexible(child: Text(s.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
                const SizedBox(width: 5),
                Text(_percent(s.share * 100), style: TextStyle(fontSize: 13, color: V2.subtle(context), fontFeatures: V2.tabular)),
              ]),
          ]),
        ),
        if (oneCompany && top.weight >= 20) ...[
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.info_outline, size: 17, color: V2.amber(context)),
            const SizedBox(width: 8),
            Expanded(child: Text('${top.name} alone is ${_percent(top.weight)} of this.', style: TextStyle(fontSize: 13, color: V2.subtle(context)))),
          ]),
        ],
      ]),
    );
  }

  Widget _holdings(Portfolio d, bool hidden) {
    double by(Position p) => switch (_sort) {
          _Sort.value => p.value,
          _Sort.today => p.day?.amount ?? double.negativeInfinity,
          _Sort.gain => p.gain?.amount ?? double.negativeInfinity,
        };
    final sorted = [...d.positions]..sort((a, b) => by(b).compareTo(by(a)));
    return Column(key: const ValueKey('holdings'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      V2Chips<_Sort>(
        options: const [(_Sort.value, 'Largest'), (_Sort.today, 'Best today'), (_Sort.gain, 'Most gained')],
        selected: _sort,
        onSelected: (s) => setState(() => _sort = s),
      ),
      const SizedBox(height: 10),
      V2Card(
        child: V2SettlingList(
          rowHeight: 58,
          children: [for (final p in sorted) (p.id, _HoldingRow(p: p, today: _sort == _Sort.today, currency: d.currency, hidden: hidden, onTap: () => _open(p, d)))],
        ),
      ),
    ]);
  }

  void _open(Position p, Portfolio d) => Navigator.push(context, MaterialPageRoute(builder: (_) => PositionScreen(position: p, currency: d.currency, api: widget.api)));

  Widget _accounts(Portfolio d, bool hidden) => V2Group(key: const ValueKey('accounts'), indent: V2Group.plain, children: [
        for (final a in d.accounts) _accountRow(a.id, a.name, V2.money(a.value, currency: d.currency, hidden: hidden, decimals: 0), '${_percent(a.weight)} of the total'),
      ]);

  Widget _accountRow(String id, String name, String value, String detail) {
    final account = accountById(context, id);
    return V2Row(
      onTap: account == null ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => V2AccountScreen(account: account))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
            Text(detail, style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
          ]),
        ),
        Text(value, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, fontFeatures: V2.tabular)),
        if (account != null) Icon(Icons.chevron_right, size: 18, color: V2.subtle(context)),
      ]),
    );
  }
}

String _percent(double p) => '${p >= 10 || p == 0 ? p.round() : p.toStringAsFixed(1)}%';

Account? accountById(BuildContext context, String id) => context.read<AccountsProvider>().accounts.where((a) => a.id == id).firstOrNull;

/// "▲ $645 (0.1%) today"
class ChangeText extends StatelessWidget {
  const ChangeText(this.change, {super.key, this.label, this.currency = 'USD', this.hidden = false, this.size = 14, this.showAmount = true});
  final Change change;
  final String? label;
  final String currency;
  final bool hidden;
  final double size;
  final bool showAmount;

  @override
  Widget build(BuildContext context) {
    final up = change.amount >= 0;
    final percent = change.percent == null ? null : '${change.percent!.abs().toStringAsFixed(1)}%';
    final text = !showAmount && percent != null ? percent : '${V2.money(change.amount.abs(), currency: currency, hidden: hidden, decimals: 0)}${percent == null ? '' : ' ($percent)'}';
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: '${up ? '▲' : '▼'} $text', style: TextStyle(color: up ? V2.green(context) : V2.red(context), fontWeight: FontWeight.w500)),
        if (label != null) TextSpan(text: ' $label', style: TextStyle(color: V2.subtle(context))),
      ]),
      semanticsLabel: '${up ? 'up' : 'down'} $text ${label ?? ''}',
      style: TextStyle(fontSize: size, fontFeatures: V2.tabular),
    );
  }
}

class _Ticker extends StatelessWidget {
  const _Ticker(this.p, {this.size = 38});
  final Position p;
  final double size;

  @override
  Widget build(BuildContext context) => Hero(
        tag: 'position-${p.id}',
        transitionOnUserGestures: true,
        child: Material(
          color: V2.separator(context),
          borderRadius: BorderRadius.circular(size * 0.26),
          child: SizedBox(
            width: size * 1.26,
            height: size,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: FittedBox(fit: BoxFit.scaleDown, child: Text(p.ticker, style: TextStyle(fontSize: size * 0.32, fontWeight: FontWeight.w700))),
            ),
          ),
        ),
      );
}

class _HoldingRow extends StatelessWidget {
  const _HoldingRow({required this.p, required this.today, required this.currency, required this.hidden, required this.onTap});
  final Position p;
  final bool today;
  final String currency;
  final bool hidden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final change = today ? p.day : p.gain;
    final n = p.accounts.length;
    return V2Row(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(children: [
        _Ticker(p),
        const SizedBox(width: 12),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500)),
            Text([_percent(p.weight), if (n > 1) '$n accounts'].join(' · '), style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
          ]),
        ),
        const SizedBox(width: 8),
        Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(V2.money(p.value, currency: currency, hidden: hidden, decimals: 0), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, fontFeatures: V2.tabular)),
          if (change != null) ChangeText(change, currency: currency, hidden: hidden, size: 12.5) else Text('cost unknown', style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
        ]),
      ]),
    );
  }
}

/// Rows of one height that glide to their new places when their order changes.
class V2SettlingList extends StatelessWidget {
  const V2SettlingList({super.key, required this.children, required this.rowHeight});

  /// Each with the key that says it is the same row.
  final List<(String, Widget)> children;
  final double rowHeight;

  @override
  Widget build(BuildContext context) {
    final height = math.max(rowHeight, MediaQuery.textScalerOf(context).scale(rowHeight));
    // Built in one fixed order, so a move is a change of place and not of row.
    final fixed = children.indexed.toList()..sort((a, b) => a.$2.$1.compareTo(b.$2.$1));
    return SizedBox(
      height: height * children.length,
      child: Stack(children: [
        for (final (place, (id, row)) in fixed)
          AnimatedPositioned(
            key: ValueKey(id),
            duration: V2Motion.of(context, const Duration(milliseconds: 420)),
            curve: Curves.easeInOutCubicEmphasized,
            top: place * height,
            left: 0,
            right: 0,
            height: height,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: V2.card(context),
                border: place == 0 ? null : Border(top: BorderSide(color: V2.separator(context), width: 0.5)),
              ),
              child: row,
            ),
          ),
      ]),
    );
  }
}

/// One holding: its price over time, what it cost, and which accounts hold it.
class PositionScreen extends StatefulWidget {
  const PositionScreen({super.key, required this.position, this.currency = 'USD', this.api});
  final Position position;
  final String currency;
  final AuditorApi? api;

  @override
  State<PositionScreen> createState() => _PositionScreenState();
}

class _PositionScreenState extends State<PositionScreen> with ApiAccess {
  static const _ranges = [(30, '1M'), (90, '3M'), (365, '1Y'), (3650, 'All')];
  final _scrubbed = ValueNotifier<SeriesPoint?>(null);
  List<SeriesPoint>? _prices;
  int _days = 90;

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

  // The year is fetched whole, so the shorter ranges change without waiting.
  Future<void> _load() async {
    try {
      final all = _days > 365;
      final prices = await (await api())?.prices(widget.position.id, DateTime.now().subtract(Duration(days: all ? _days : 365)));
      if (mounted && prices != null) setState(() => _prices = prices);
    } catch (_) {
      if (mounted) setState(() => _prices ??= const []);
    }
  }

  List<SeriesPoint> get _shown {
    final since = DateTime.now().subtract(Duration(days: _days));
    return [for (final p in _prices ?? const <SeriesPoint>[]) if (p.date.isAfter(since)) p];
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    final p = widget.position;
    final points = _shown;
    String money(double v, {int? decimals}) => V2.money(v, currency: widget.currency, hidden: hidden, decimals: decimals);
    // A price is public; only what is yours is hidden.
    String price(double v) => V2.money(v, currency: widget.currency);
    Widget fact(String label, Widget value) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: 14.5, color: V2.subtle(context)))),
            value,
          ]),
        );
    Text plain(String text) => Text(text, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, fontFeatures: V2.tabular));

    return Scaffold(
      appBar: AppBar(),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 40),
        children: [
          Row(children: [
            _Ticker(p, size: 46),
            const SizedBox(width: 12),
            Expanded(child: Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
          ]),
          const SizedBox(height: 14),
          ValueListenableBuilder(
            valueListenable: _scrubbed,
            builder: (context, at, _) {
              final now = at?.value ?? p.price ?? points.lastOrNull?.value;
              final start = points.firstOrNull?.value;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(at == null ? 'Price' : DateFormat.yMMMd().format(at.date), style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                  V2RollingText(now == null ? '—' : price(now), still: at != null, style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -0.5, fontFeatures: V2.tabular)),
                  SizedBox(
                    height: 22,
                    child: now == null || start == null || start == 0
                        ? null
                        : ChangeText(Change(now - start, (now - start) / start * 100), currency: widget.currency, label: at == null ? _ranges.firstWhere((r) => r.$1 == _days).$2 : 'since ${DateFormat.MMMd().format(points.first.date)}', showAmount: false),
                  ),
                ]),
              );
            },
          ),
          const SizedBox(height: 8),
          V2LineChart(points: points, height: 180, label: '${p.ticker} price', onScrub: (at) => _scrubbed.value = at),
          if (_prices != null && points.length < 2) const V2Message('No price history for this one.'),
          const SizedBox(height: 12),
          V2Chips<int>(options: _ranges, selected: _days, onSelected: (d) {
            final needsMore = d > 365 && _days <= 365;
            setState(() => _days = d);
            if (needsMore) _load();
          }),
          const SizedBox(height: 16),
          V2FadeIn(
            child: V2Group(indent: V2Group.plain, children: [
              fact('Your value', plain(money(p.value))),
              fact('Shares', plain(hidden ? '••••' : NumberFormat('#,##0.####').format(p.qty))),
              if (p.avgCost != null) fact('Average cost', plain(money(p.avgCost!))),
              if (p.gain != null) fact(p.costIncomplete ? 'Gain, where the cost is known' : 'Gain', ChangeText(p.gain!, currency: widget.currency, hidden: hidden, size: 14.5)),
              if (p.day != null) fact('Today', ChangeText(p.day!, currency: widget.currency, hidden: hidden, size: 14.5)),
              fact('Share of investments', plain(_percent(p.weight))),
            ]),
          ),
          const V2Section('Held in'),
          V2FadeIn(
            delay: V2FadeIn.stagger(2),
            child: V2Group(indent: V2Group.plain, children: [
              for (final a in p.accounts)
                V2Row(
                  onTap: accountById(context, a.id) == null ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => V2AccountScreen(account: accountById(context, a.id)!))),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                        Text(hidden ? '••••' : '${NumberFormat('#,##0.####').format(a.qty)} shares', style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
                      ]),
                    ),
                    plain(money(a.value)),
                  ]),
                ),
            ]),
          ),
        ],
      ),
    );
  }
}

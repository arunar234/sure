import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../providers/privacy_provider.dart';
import 'api.dart';
import 'api_access.dart';
import 'transaction_sheet.dart';
import 'ui.dart';

/// A year with one merchant or category: a column per month, and the
/// transactions behind whichever month is picked.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, required this.title, this.logoUrl, this.color, this.merchantId, this.search, this.categoryId, this.only = false, this.api});

  /// Everything with whoever [t] was with.
  factory HistoryScreen.like(FeedTransaction t, {AuditorApi? api}) =>
      HistoryScreen(title: t.displayName, logoUrl: t.merchantLogoUrl, merchantId: t.merchantId, search: t.merchantId == null ? historySearch(t.name) : null, api: api);

  final String title;
  final String? logoUrl;
  final Color? color;
  final String? merchantId;

  /// Finds a merchant the bank never named.
  final String? search;

  /// Includes its subcategories, unless [only].
  final String? categoryId;
  final bool only;
  final AuditorApi? api;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

/// The part of a bank's description that stays the same from one charge to
/// the next: what comes before the store or reference number.
String historySearch(String name) {
  final words = name.trim().split(RegExp(r'\s+'));
  final kept = words.takeWhile((w) => !RegExp(r'\d').hasMatch(w)).take(5).join(' ').replaceAll(RegExp(r'[^\w)]+$'), '');
  return kept.length >= 4 ? kept : name.trim();
}

class _HistoryScreenState extends State<HistoryScreen> with ApiAccess {
  static const _span = 12;
  final _now = DateTime.now();
  List<FeedTransaction>? _all;
  String? _error;
  int? _picked;

  late final List<DateTime> _months = [for (var i = _span - 1; i >= 0; i--) DateTime(_now.year, _now.month - i)];

  @override
  AuditorApi? get givenApi => widget.api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final client = await api();
      if (client == null) return;
      var filter = const TransactionFilter();
      if (widget.categoryId != null) {
        final categories = widget.only ? const <CategoryOption>[] : await client.categories();
        filter = TransactionFilter(categories: {widget.categoryId!: widget.title, for (final c in categories) if (c.parentId == widget.categoryId) c.id: c.name});
      }
      final all = await client.allTransactions(since: _months.first, merchantId: widget.merchantId, search: widget.search, filter: filter);
      if (!mounted) return;
      setState(() {
        _all = [for (final t in all) if (!t.splitParent && !t.excluded && !t.isConfirmedTransfer) t];
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load. Check Tailscale and pull to retry.");
    }
  }

  static bool _in(DateTime month, DateTime d) => d.year == month.year && d.month == month.month;

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    return Scaffold(
      appBar: AppBar(),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 40),
          children: [
            Row(children: [
              V2Avatar(label: widget.title, logoUrl: widget.logoUrl, color: widget.color, size: 44),
              const SizedBox(width: 12),
              Expanded(child: Text(widget.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
            ]),
            const SizedBox(height: 14),
            if (_error != null) V2Message(_error!, isError: true),
            if (_error == null || _all != null) V2Handoff(ready: _all != null, placeholder: const V2Skeleton(rows: 6), child: _all == null ? const SizedBox() : _body(_all!, hidden)),
          ],
        ),
      ),
    );
  }

  Widget _body(List<FeedTransaction> all, bool hidden) {
    if (all.isEmpty) return const V2Message('Nothing in the last 12 months.');
    // Refunds come off what was spent. For someone who pays you, it's what came in.
    final net = all.fold<double>(0, (s, t) => s - t.amount);
    final earns = net < 0;
    double sum(Iterable<FeedTransaction> list) => list.fold<double>(0, (s, t) => s + (earns ? t.amount : -t.amount));
    final totals = [for (final m in _months) sum(all.where((t) => _in(m, t.date)))];
    final first = totals.indexWhere((v) => v != 0);
    final full = first < 0 ? const <double>[] : totals.sublist(first, _span - 1);
    final average = full.length < 2 ? null : full.fold<double>(0, (s, v) => s + v) / full.length;
    final picked = _picked;
    final shown = picked == null ? all : all.where((t) => _in(_months[picked], t.date)).toList();
    final total = picked == null ? sum(all) : totals[picked];
    final currency = all.first.currency;
    String money(double v) => V2.money(v, currency: currency, hidden: hidden, decimals: 0);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      V2Card(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          V2AnimatedText('${earns ? 'Received' : 'Spent'} ${picked == null ? 'in 12 months' : 'in ${DateFormat.yMMMM().format(_months[picked])}'}', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
          V2RollingText(money(total), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: -0.5, fontFeatures: V2.tabular)),
          V2AnimatedText('${shown.length} transaction${shown.length == 1 ? '' : 's'}${average == null ? '' : ' · usually ${money(average)} a month'}', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
          const SizedBox(height: 16),
          V2Columns(
            columns: [for (final (i, m) in _months.indexed) V2Column(label: DateFormat.MMM().format(m).substring(0, 1), name: DateFormat.yMMMM().format(m), value: totals[i] < 0 ? 0 : totals[i])],
            selected: picked,
            average: average,
            format: money,
            onSelected: (i) => setState(() => _picked = _picked == i ? null : i),
          ),
        ]),
      ),
      if (average != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text('The dashed line is the usual month. Tap a month to see what was in it.', style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
        ),
      AnimatedSwitcher(
        duration: V2Motion.of(context, V2.medium),
        switchInCurve: V2.ease,
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [
          for (final p in previous) Positioned(top: 0, left: 0, right: 0, child: p),
          if (current != null) current,
        ]),
        child: Column(key: ValueKey(picked), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, m) in _months.indexed.toList().reversed)
            if (picked == null || picked == i) ..._month(m, shown.where((t) => _in(m, t.date)).toList(), hidden),
          if (shown.isEmpty) const V2Message('Nothing that month.'),
        ]),
      ),
    ]);
  }

  List<Widget> _month(DateTime m, List<FeedTransaction> list, bool hidden) => list.isEmpty
      ? const []
      : [
          V2Section(DateFormat(m.year == _now.year ? 'MMMM' : 'MMMM y').format(m)),
          V2Group(indent: V2Group.plain, children: [
            for (final t in list)
              V2Row(
                onTap: () => showTransactionSheet(context, t, onChanged: _load, api: widget.api),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(widget.categoryId == null ? V2.dayLabel(t.date) : t.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                      Text([if (widget.categoryId != null) V2.dayLabel(t.date), if (t.accountName != null) t.accountName!].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  Text(V2.money(t.amount, currency: t.currency, hidden: hidden, signed: true),
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, fontFeatures: V2.tabular, color: t.signedCents > 0 ? V2.green(context) : null)),
                ]),
              ),
          ]),
        ];
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../providers/privacy_provider.dart';
import 'api.dart';
import 'filter_sheet.dart';
import 'transaction_sheet.dart';
import 'ui.dart';

enum TxnFilter { all, uncategorized, thisMonth, lastMonth }

/// Every transaction across accounts: search, quick filters, this month's
/// spending against last month's, and the list grouped by day.
class V2TransactionsScreen extends StatefulWidget {
  const V2TransactionsScreen({super.key, this.api});
  final AuditorApi? api;

  @override
  State<V2TransactionsScreen> createState() => V2TransactionsScreenState();
}

class V2TransactionsScreenState extends State<V2TransactionsScreen> {
  final _scroll = ScrollController();
  TxnFilter _filter = TxnFilter.all;
  TransactionFilter _narrow = const TransactionFilter();
  String _search = '';
  Timer? _debounce;
  final List<FeedTransaction> _items = [];
  int _page = 0;
  int _totalPages = 1;
  bool _loading = false;

  /// Bumped by each reload, so a slower answer to an earlier one is dropped.
  int _asked = 0;
  bool _stale = false;
  int? _matches;
  String? _error;
  int? _uncategorizedCount;
  double? _spentThisMonth;
  double? _spentLastMonthSoFar;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => reload());
  }

  @override
  void dispose() {
    _scroll.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void scrollToTop() {
    if (_scroll.hasClients) _scroll.animateTo(0, duration: V2.medium, curve: V2.ease);
  }

  Future<AuditorApi?> _api() async {
    if (widget.api != null) return widget.api;
    final token = await context.read<AuthProvider>().getValidAccessToken();
    return token == null ? null : AuditorApi(token: token);
  }

  (DateTime?, DateTime?) get _range {
    final now = DateTime.now();
    return switch (_filter) {
      TxnFilter.thisMonth => (DateTime(now.year, now.month, 1), null),
      TxnFilter.lastMonth => (DateTime(now.year, now.month - 1, 1), DateTime(now.year, now.month, 0)),
      _ => (null, null),
    };
  }

  /// The rows on screen stay, dimmed, until the new ones arrive.
  Future<void> reload() async {
    _asked++;
    _loading = false;
    setState(() {
      _page = 0;
      _totalPages = 1;
      _stale = _items.isNotEmpty;
      _error = null;
    });
    await Future.wait([_loadMore(), _loadSummary()]);
  }

  Future<void> _loadMore() async {
    if (_loading || _page >= _totalPages) return;
    _loading = true;
    final asked = _asked;
    try {
      final api = await _api();
      if (api == null) return;
      final (start, end) = _range;
      final page = await api.transactions(
        search: _search,
        uncategorized: _filter == TxnFilter.uncategorized,
        startDate: start,
        endDate: end,
        filter: _narrow,
        page: _page + 1,
        perPage: 50,
      );
      if (!mounted || asked != _asked) return;
      setState(() {
        if (_page == 0) _items.clear();
        _items.addAll(page.items);
        _page++;
        _totalPages = page.totalPages;
        _matches = page.totalCount;
        _stale = false;
      });
    } catch (_) {
      if (mounted && asked == _asked) {
        setState(() {
          _stale = false;
          _error = "Couldn't load transactions. Check Tailscale and pull to retry.";
        });
      }
    } finally {
      if (asked == _asked) _loading = false;
    }
  }

  void _narrowTo(TransactionFilter filter) {
    setState(() {
      _narrow = filter;
      // Two date ranges at once would fight; the one just chosen wins.
      if (filter.start != null || filter.end != null) _filter = _filter == TxnFilter.uncategorized ? _filter : TxnFilter.all;
    });
    reload();
  }

  Future<void> _openFilters() async {
    final picked = await showFilterSheet(context, current: _narrow, api: _api, search: _search);
    if (picked != null && mounted) _narrowTo(picked);
  }

  /// Money out this month vs. last month up to the same day (transfers left out).
  Future<void> _loadSummary() async {
    try {
      final api = await _api();
      if (api == null) return;
      final now = DateTime.now();
      final thisStart = DateTime(now.year, now.month, 1);
      final lastStart = DateTime(now.year, now.month - 1, 1);
      final lastSameDay = DateTime(now.year, now.month - 1, now.day.clamp(1, DateTime(now.year, now.month, 0).day));
      Future<double> spent(DateTime from, DateTime to) async {
        var total = 0.0;
        for (var p = 1; p <= 6; p++) {
          final page = await api.transactions(startDate: from, endDate: to, page: p, perPage: 100);
          for (final t in page.items) {
            final transfer = t.kind == 'funds_movement' || (t.kind?.contains('transfer') ?? false) || t.excluded;
            if (!transfer && t.signedCents < 0) total += -t.amount;
          }
          if (p >= page.totalPages) break;
        }
        return total;
      }

      final results = await Future.wait([
        spent(thisStart, now),
        spent(lastStart, lastSameDay),
        api.transactions(uncategorized: true, perPage: 1, startDate: now.subtract(const Duration(days: 90))).then((p) => p.totalCount.toDouble()),
      ]);
      if (!mounted) return;
      setState(() {
        _spentThisMonth = results[0];
        _spentLastMonthSoFar = results[1];
        _uncategorizedCount = results[2].toInt();
      });
    } catch (_) {}
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      _search = v;
      reload();
    });
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    final now = DateTime.now();
    final delta = (_spentThisMonth != null && _spentLastMonthSoFar != null) ? _spentThisMonth! - _spentLastMonthSoFar! : null;

    final children = <Widget>[
      V2ExpandingSearch(
        title: const FittedBox(fit: BoxFit.scaleDown, child: V2LargeTitle.plain('Transactions')),
        hint: 'Search merchants, names, amounts',
        onChanged: _onSearch,
      ),
      const SizedBox(height: 4),
      Row(children: [
        IconButton(
          tooltip: 'Filters',
          onPressed: _openFilters,
          icon: Badge(isLabelVisible: !_narrow.isEmpty, label: Text('${filterParts(_narrow).length}'), child: const Icon(Icons.tune, size: 22)),
        ),
        Expanded(
          child: V2Chips<TxnFilter>(
            options: [
              (TxnFilter.all, 'All'),
              (TxnFilter.uncategorized, 'Uncategorized${_uncategorizedCount == null ? '' : ' $_uncategorizedCount'}'),
              (TxnFilter.thisMonth, DateFormat.MMMM().format(now)),
              (TxnFilter.lastMonth, DateFormat.MMMM().format(DateTime(now.year, now.month - 1, 1))),
            ],
            selected: _filter,
            onSelected: (f) {
              setState(() {
                _filter = f;
                if (f == TxnFilter.thisMonth || f == TxnFilter.lastMonth) _narrow = _narrow.withoutDates;
              });
              reload();
            },
          ),
        ),
      ]),
      AnimatedSize(
        duration: V2Motion.of(context, V2.medium),
        curve: V2.ease,
        alignment: Alignment.topCenter,
        child: _narrow.isEmpty
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final (label, rest) in filterParts(_narrow)) V2FadeIn(key: ValueKey(label), offset: 0, child: V2ChoicePill(label: label, icon: Icons.close, onTap: () => _narrowTo(rest))),
                    ]),
                  ),
                  if (_matches != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 10, top: 10),
                      child: V2AnimatedText('${NumberFormat.decimalPattern().format(_matches)} found', style: TextStyle(fontSize: 13.5, color: V2.subtle(context))),
                    ),
                ]),
              ),
      ),
      const SizedBox(height: 10),
      if (_spentThisMonth != null && _narrow.isEmpty)
        V2FadeIn(child: V2Card(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Spent in ${DateFormat.MMMM().format(now)}', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                V2RollingText(V2.money(_spentThisMonth!, hidden: hidden, decimals: 0), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, fontFeatures: V2.tabular)),
              ]),
            ),
            if (delta != null)
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('vs. last month so far', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                Text(V2.money(delta, hidden: hidden, signed: true, decimals: 0),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: V2.tabular, color: delta <= 0 ? V2.green(context) : V2.red(context))),
              ]),
          ]),
        )),
      if (_error != null) V2Message(_error!, isError: true),
    ];

    // Only the first groups fade in over the placeholder; the rest go straight
    // into the list, which builds them as they scroll into view.
    final rows = _rows(hidden);
    children
      ..add(V2Handoff(
        ready: _page > 0 || _items.isNotEmpty || _error != null,
        placeholder: const Padding(padding: EdgeInsets.only(top: 14), child: V2Skeleton(rows: 6)),
        child: _dim(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows.take(6).toList())),
      ))
      ..addAll(rows.skip(6).map(_dim));

    return Scaffold(
      body: SafeArea(bottom: false, child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.pixels > n.metrics.maxScrollExtent - 500) _loadMore();
          return false;
        },
        child: RefreshIndicator.adaptive(
          onRefresh: reload,
          child: ListView(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 32),
            children: children,
          ),
        ),
      ),
      ),
    );
  }

  Widget _dim(Widget child) => AnimatedOpacity(opacity: _stale ? 0.45 : 1, duration: V2Motion.of(context, V2.fast), child: child);

  List<Widget> _rows(bool hidden) {
    if (_items.isEmpty) return [if (_error == null) const V2Message('Nothing here.')];
    final children = <Widget>[];
    DateTime? day;
    var group = <Widget>[];
    void flush() {
      if (group.isNotEmpty) children.add(V2Group(children: group));
      group = [];
    }
    // A confirmed transfer shows once (its outgoing leg, as "From → To").
    final visible = _items.where((t) => !t.splitParent && !(t.isConfirmedTransfer && t.signedCents > 0));
    for (final t in visible) {
      final d = DateTime(t.date.year, t.date.month, t.date.day);
      if (day != d) {
        flush();
        children.add(V2DayHeader(d));
        day = d;
      }
      group.add(V2TransactionRow(t: t, hidden: hidden, mergeTransfer: true, onTap: () => showTransactionSheet(context, t, onChanged: reload, api: widget.api)));
    }
    flush();
    if (_page < _totalPages) children.add(const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator(strokeWidth: 2))));
    return children;
  }
}

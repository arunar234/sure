import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/account.dart';
import '../providers/accounts_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/privacy_provider.dart';
import '../screens/manage/account_settings_screen.dart';
import '../screens/transaction_form_screen.dart';
import '../services/trades_service.dart';
import 'api.dart';
import 'transaction_sheet.dart';
import 'ui.dart';

enum _Tab { activity, holdings, trades }

/// One account: balance and its history, then its activity — and for
/// investment accounts its holdings and trades, everything Plaid reports.
class V2AccountScreen extends StatefulWidget {
  const V2AccountScreen({super.key, required this.account});
  final Account account;

  @override
  State<V2AccountScreen> createState() => _V2AccountScreenState();
}

class _V2AccountScreenState extends State<V2AccountScreen> {
  static const _ranges = [(30, '1M'), (90, '3M'), (180, '6M'), (365, '1Y'), (3650, 'All')];

  late Account _account = widget.account;
  int _rangeDays = 90;
  List<SeriesPoint> _balances = const [];
  SeriesPoint? _scrubbed;
  _Tab _tab = _Tab.activity;

  final List<FeedTransaction> _txns = [];
  int _page = 0;
  int _totalPages = 1;
  bool _loadingTxns = false;
  String _search = '';
  Timer? _debounce;

  List<Holding>? _holdings;
  List<Trade>? _trades;
  String? _error;

  bool get _isInvestment => const {'investment', 'crypto'}.contains(_account.accountType);

  @override
  void initState() {
    super.initState();
    if (_isInvestment) _tab = _Tab.holdings;
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAll());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<String?> _token() => context.read<AuthProvider>().getValidAccessToken();

  Future<void> _loadAll() async {
    final token = await _token();
    if (token == null) return;
    final api = AuditorApi(token: token);
    _error = null;
    await Future.wait([
      _loadBalances(api),
      _loadTxns(reset: true),
      if (_isInvestment) _loadHoldings(api),
      if (_isInvestment) _loadTrades(token),
    ]);
  }

  Future<void> _loadBalances([AuditorApi? api]) async {
    try {
      api ??= AuditorApi(token: (await _token())!);
      final points = await api.balances(_account.id, DateTime.now().subtract(Duration(days: _rangeDays)));
      if (mounted) setState(() => _balances = points);
    } catch (_) {}
  }

  Future<void> _loadHoldings(AuditorApi api) async {
    try {
      final h = await api.holdings(_account.id);
      if (mounted) setState(() => _holdings = h);
    } catch (_) {
      if (mounted) setState(() => _holdings = const []);
    }
  }

  Future<void> _loadTrades(String token) async {
    try {
      final t = await TradesService().forAccount(accessToken: token, accountId: _account.id);
      if (mounted) setState(() => _trades = t);
    } catch (_) {
      if (mounted) setState(() => _trades = const []);
    }
  }

  Future<void> _loadTxns({bool reset = false}) async {
    if (_loadingTxns || (!reset && _page >= _totalPages)) return;
    _loadingTxns = true;
    try {
      final token = await _token();
      if (token == null) return;
      final next = reset ? 1 : _page + 1;
      final page = await AuditorApi(token: token).transactions(accountId: _account.id, search: _search, page: next, perPage: 50);
      if (!mounted) return;
      setState(() {
        if (reset) _txns.clear();
        _txns.addAll(page.items);
        _page = next;
        _totalPages = page.totalPages;
      });
    } catch (e) {
      if (mounted) setState(() => _error = "Couldn't load. Check Tailscale and pull to retry.");
    } finally {
      _loadingTxns = false;
    }
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      _search = v;
      _loadTxns(reset: true);
    });
  }

  Future<void> _addTransaction() async {
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TransactionFormScreen(account: _account),
    );
    if (created == true) _loadAll();
  }

  Future<void> _openSettings() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => AccountSettingsScreen(account: _account)));
    if (!mounted) return;
    final updated = context.read<AccountsProvider>().accounts.where((a) => a.id == _account.id);
    if (updated.isNotEmpty) setState(() => _account = updated.first);
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    final a = _account;
    final balance = a.isLiability ? -a.balanceAsDouble.abs() : a.balanceAsDouble;
    final subtitle = [
      a.displayAccountType + (a.mask != null ? ' ••${a.mask}' : ''),
      if (a.providerName == 'plaid') 'Plaid',
      if (a.lastSyncedAt != null) 'synced ${_ago(a.lastSyncedAt!)}',
    ].join(' · ');

    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(icon: const Icon(Icons.add), tooltip: 'Add transaction', onPressed: _addTransaction),
          IconButton(icon: const Icon(Icons.tune), tooltip: 'Account settings', onPressed: _openSettings),
        ],
      ),
      body: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (_tab == _Tab.activity && n.metrics.pixels > n.metrics.maxScrollExtent - 400) _loadTxns();
          return false;
        },
        child: RefreshIndicator(
          onRefresh: _loadAll,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 40),
            children: [
              Row(children: [
                V2Avatar(label: a.institutionName ?? a.name, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(a.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                    Text(subtitle, style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                  ]),
                ),
              ]),
              const SizedBox(height: 12),
              Text(V2.money(_scrubbed?.value ?? balance, currency: a.currency, hidden: hidden),
                  style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w700, letterSpacing: -0.5, fontFeatures: V2.tabular)),
              V2AnimatedText(_scrubbed != null ? DateFormat.yMMMd().format(_scrubbed!.date) : _balanceDetail(a, hidden),
                  style: TextStyle(fontSize: 13, color: V2.subtle(context))),
              if (a.excludeFromNetWorth)
                Padding(padding: const EdgeInsets.only(top: 2), child: Text('Not counted in net worth', style: TextStyle(fontSize: 13, color: V2.amber(context)))),
              const SizedBox(height: 10),
              V2LineChart(points: _balances, height: 200, onScrub: (p) => setState(() => _scrubbed = p)),
              const SizedBox(height: 10),
              V2Chips<int>(options: _ranges, selected: _rangeDays, onSelected: (d) {
                setState(() => _rangeDays = d);
                _loadBalances();
              }),
              const SizedBox(height: 16),
              if (_isInvestment)
                SizedBox(width: double.infinity, child: SegmentedButton<_Tab>(
                  segments: const [
                    ButtonSegment(value: _Tab.holdings, label: Text('Holdings')),
                    ButtonSegment(value: _Tab.trades, label: Text('Trades')),
                    ButtonSegment(value: _Tab.activity, label: Text('Activity')),
                  ],
                  selected: {_tab},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() => _tab = s.first),
                )),
              if (_error != null) V2Message(_error!, isError: true),
              AnimatedSwitcher(
                duration: V2.medium,
                switchInCurve: V2.ease,
                transitionBuilder: (child, anim) => FadeTransition(opacity: anim, child: child),
                child: Column(
                  key: ValueKey(_tab),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: switch (_tab) {
                    _Tab.activity => _activity(hidden),
                    _Tab.holdings => _holdingsList(hidden),
                    _Tab.trades => _tradesList(hidden),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _balanceDetail(Account a, bool hidden) {
    final avail = a.availableBalance;
    if (a.accountType == 'credit_card' && avail != null) return 'Owed · ${V2.money(avail, hidden: hidden)} available';
    // Plaid's total minus the holdings it lists: money-market/core cash, or
    // amounts its holdings list doesn't itemize.
    if (_isInvestment && a.cashBalance != null && a.cashBalance != r'$0.00') return 'Current value · ${hidden ? '••••' : a.cashBalance} cash or other';
    if (_isInvestment) return 'Current value';
    if (avail != null && a.accountType == 'depository') return 'Current balance · ${V2.money(avail, hidden: hidden)} available';
    return 'Current balance';
  }

  List<Widget> _activity(bool hidden) {
    final children = <Widget>[
      const SizedBox(height: 12),
      TextField(
        onChanged: _onSearch,
        decoration: InputDecoration(
          hintText: 'Search transactions',
          prefixIcon: const Icon(Icons.search, size: 20),
          isDense: true,
          filled: true,
          fillColor: V2.card(context),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
        ),
      ),
    ];
    if (_txns.isEmpty) {
      children.add(_loadingTxns || _page == 0 ? const Padding(padding: EdgeInsets.only(top: 12), child: V2Skeleton()) : const V2Message('No transactions.'));
      return children;
    }
    DateTime? day;
    var group = <Widget>[];
    void flush() {
      if (group.isNotEmpty) children.add(V2Group(children: group));
      group = [];
    }
    for (final t in _txns) {
      final d = DateTime(t.date.year, t.date.month, t.date.day);
      if (day != d) {
        flush();
        children.add(V2DayHeader(d));
        day = d;
      }
      group.add(V2TransactionRow(t: t, hidden: hidden, showAccount: false, onTap: () => showTransactionSheet(context, t, onChanged: () => _loadTxns(reset: true))));
    }
    flush();
    if (_page < _totalPages) children.add(const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator(strokeWidth: 2))));
    return children;
  }

  List<Widget> _holdingsList(bool hidden) {
    final h = _holdings;
    if (h == null) return [const Padding(padding: EdgeInsets.only(top: 12), child: V2Skeleton())];
    if (h.isEmpty) return [const V2Message('No holdings reported.')];
    final total = h.fold<double>(0, (s, x) => s + x.value);
    final known = h.where((x) => x.hasCost);
    final cost = known.fold<double>(0, (s, x) => s + x.cost!);
    final gain = known.fold<double>(0, (s, x) => s + x.gain!);
    final unknownCount = h.length - known.length;
    return [
      const SizedBox(height: 12),
      V2FadeIn(
        child: V2Card(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Holdings value', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                Text(V2.money(total, hidden: hidden), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, fontFeatures: V2.tabular)),
              ]),
            ),
            if (known.isNotEmpty)
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('Gain vs. avg cost', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                Text('${V2.money(gain, hidden: hidden, signed: true)} (${cost == 0 ? 0 : (gain / cost * 100).toStringAsFixed(1)}%)',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: V2.tabular, color: gain >= 0 ? V2.green(context) : V2.red(context))),
              ]),
          ]),
        ),
      ),
      if (unknownCount > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: Text('Gain excludes $unknownCount holding${unknownCount == 1 ? '' : 's'} without a cost from Plaid.', style: TextStyle(fontSize: 12, color: V2.subtle(context))),
        ),
      const SizedBox(height: 10),
      V2Group(children: [
        for (final x in h)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(children: [
              Container(
                width: 46,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: V2.separator(context), borderRadius: BorderRadius.circular(9)),
                child: Text(x.ticker, maxLines: 1, overflow: TextOverflow.clip, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(x.name.isEmpty ? x.ticker : x.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500)),
                  Text('${NumberFormat.decimalPattern().format(x.qty)} × ${V2.money(x.price, hidden: hidden)} · ${total == 0 ? 0 : (x.value / total * 100).toStringAsFixed(1)}%',
                      style: TextStyle(fontSize: 12, color: V2.subtle(context))),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(V2.money(x.value, hidden: hidden), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, fontFeatures: V2.tabular)),
                if (x.hasCost)
                  Text('${V2.money(x.gain!, hidden: hidden, signed: true)} (${x.gainPercent!.toStringAsFixed(1)}%)',
                      style: TextStyle(fontSize: 12, fontFeatures: V2.tabular, color: x.gain! >= 0 ? V2.green(context) : V2.red(context)))
                else
                  Text('cost unknown', style: TextStyle(fontSize: 12, color: V2.subtle(context))),
              ]),
            ]),
          ),
      ]),
    ];
  }

  List<Widget> _tradesList(bool hidden) {
    final t = _trades;
    if (t == null) return [const Padding(padding: EdgeInsets.only(top: 12), child: V2Skeleton())];
    if (t.isEmpty) return [const V2Message('No trades yet.')];
    final children = <Widget>[];
    DateTime? day;
    var group = <Widget>[];
    void flush() {
      if (group.isNotEmpty) children.add(V2Group(children: group));
      group = [];
    }
    for (final x in t) {
      final d = DateTime(x.date.year, x.date.month, x.date.day);
      if (day != d) {
        flush();
        children.add(V2DayHeader(d));
        day = d;
      }
      final qty = x.qty?.abs();
      group.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(children: [
          V2Avatar(label: x.ticker ?? x.name, color: x.isSell ? V2.red(context) : V2.green(context)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(x.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500)),
              Text([if (x.activity != null) x.activity!, if (qty != null && qty > 0 && x.price != null) '${NumberFormat.decimalPattern().format(qty)} × ${x.price}'].join(' · '),
                  style: TextStyle(fontSize: 12, color: V2.subtle(context))),
            ]),
          ),
          Text(hidden ? '••••' : x.amount, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, fontFeatures: V2.tabular)),
        ]),
      ));
    }
    flush();
    return children;
  }

  static String _ago(DateTime t) {
    final m = DateTime.now().difference(t.toLocal()).inMinutes;
    if (m < 1) return 'just now';
    if (m < 60) return '$m min ago';
    if (m < 1440) return '${m ~/ 60} h ago';
    return DateFormat.MMMd().format(t.toLocal());
  }
}

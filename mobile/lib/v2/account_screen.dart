import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/account.dart';
import '../providers/accounts_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/privacy_provider.dart';
import '../screens/manage/account_settings_screen.dart';
import '../screens/manage/bank_sync_screen.dart';
import '../screens/transaction_form_screen.dart';
import '../services/trades_service.dart';
import 'api.dart';
import 'bills_screen.dart';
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
  final _scrubbed = ValueNotifier<SeriesPoint?>(null);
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
    _scrubbed.dispose();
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
      sheetAnimationStyle: v2SheetStyle(context),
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
        child: RefreshIndicator.adaptive(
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
              ValueListenableBuilder(
                valueListenable: _scrubbed,
                builder: (context, at, _) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  V2RollingText(V2.money(at?.value ?? balance, currency: a.currency, hidden: hidden),
                      still: at != null, style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w700, letterSpacing: -0.5, fontFeatures: V2.tabular)),
                  Text(at != null ? DateFormat.yMMMd().format(at.date) : _balanceDetail(a, hidden), style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                ]),
              ),
              if (a.excludeFromNetWorth)
                Padding(padding: const EdgeInsets.only(top: 2), child: Text('Not counted in net worth', style: TextStyle(fontSize: 13, color: V2.amber(context)))),
              const SizedBox(height: 10),
              V2LineChart(points: _balances, height: 200, label: 'Balance', onScrub: (p) => _scrubbed.value = p),
              const SizedBox(height: 10),
              V2Chips<int>(options: _ranges, selected: _rangeDays, onSelected: (d) {
                setState(() => _rangeDays = d);
                _loadBalances();
              }),
              const SizedBox(height: 16),
              if (a.accountType == 'credit_card') _CardBillSection(account: a, hidden: hidden),
              if (_isInvestment)
                V2Segmented<_Tab>(
                  segments: const [(_Tab.holdings, 'Holdings', null), (_Tab.trades, 'Trades', null), (_Tab.activity, 'Activity', null)],
                  selected: _tab,
                  onChanged: (t) => setState(() => _tab = t),
                ),
              if (_error != null) V2Message(_error!, isError: true),
              AnimatedSwitcher(
                duration: V2Motion.of(context, V2.medium),
                switchInCurve: V2.ease,
                layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [
                  for (final p in previous) Positioned(top: 0, left: 0, right: 0, child: p),
                  if (current != null) current,
                ]),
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
      V2ExpandingSearch(
        title: const Padding(padding: EdgeInsets.only(left: 4), child: Text('Activity', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
        hint: 'Search transactions',
        onChanged: _onSearch,
      ),
      V2Handoff(
        ready: _page > 0 || _error != null,
        placeholder: const Padding(padding: EdgeInsets.only(top: 12), child: V2Skeleton()),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _activityRows(hidden)),
      ),
    ];
    return children;
  }

  List<Widget> _activityRows(bool hidden) {
    if (_txns.isEmpty) return [if (_error == null) const V2Message('No transactions.')];
    final children = <Widget>[];
    DateTime? day;
    var group = <Widget>[];
    void flush() {
      if (group.isNotEmpty) children.add(V2Group(children: group));
      group = [];
    }
    for (final t in _txns.where((t) => !t.splitParent)) {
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
    return [
      V2Handoff(
        ready: h != null,
        placeholder: const Padding(padding: EdgeInsets.only(top: 12), child: V2Skeleton()),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: h == null ? const [] : _holdingRows(h, hidden)),
      ),
    ];
  }

  List<Widget> _holdingRows(List<Holding> h, bool hidden) {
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
    return [
      V2Handoff(
        ready: t != null,
        placeholder: const Padding(padding: EdgeInsets.only(top: 12), child: V2Skeleton()),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: t == null ? const [] : _tradeRows(t, hidden)),
      ),
    ];
  }

  List<Widget> _tradeRows(List<Trade> t, bool hidden) {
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

/// The card's bill: what's owed on the statement, by when, and at what APR.
/// When the bank hasn't shared it, says how to turn that on.
class _CardBillSection extends StatelessWidget {
  const _CardBillSection({required this.account, required this.hidden});
  final Account account;
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final card = account.card;
    if (card == null || !card.known) {
      if (account.providerName != 'plaid') return const SizedBox();
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: V2Card(
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BankSyncScreen())),
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Icon(Icons.event_outlined, color: V2.subtle(context)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Add the due date and APR', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                Text('In Bank sync, open ${account.institutionName ?? 'this bank'} and tap Share more data.', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
              ]),
            ),
            Icon(Icons.chevron_right, size: 18, color: V2.subtle(context)),
          ]),
        ),
      );
    }

    String money(double v) => V2.money(v, currency: account.currency, hidden: hidden);
    final days = card.daysUntilDue();
    final late = card.overdue || (days != null && days < 0 && !card.paid);
    final headline = card.paid
        ? 'Statement paid'
        : late
            ? 'Payment overdue'
            : days == null
                ? 'Statement'
                : dueLabel(days, card.dueDate!);
    final color = card.paid ? V2.green(context) : (late ? V2.red(context) : (days != null && days <= 3 ? V2.amber(context) : null));
    final used = card.creditLimit != null && card.creditLimit! > 0 ? (account.balanceAsDouble.abs() / card.creditLimit!).clamp(0.0, 1.0) : null;

    Widget fact(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: 14.5, color: V2.subtle(context)))),
            Text(value, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, fontFeatures: V2.tabular)),
          ]),
        );

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: V2FadeIn(
        child: V2Card(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(headline, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: color)),
                    if (card.dueDate != null && !card.paid) Text(DateFormat('EEEE, MMMM d').format(card.dueDate!), style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                  ]),
                ),
                if (card.statementRemaining != null)
                  Text(money(card.statementRemaining!), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, fontFeatures: V2.tabular)),
              ]),
            ),
            if (card.statementBalance != null)
              fact('Statement balance${card.statementDate == null ? '' : ', ${DateFormat.MMMd().format(card.statementDate!)}'}', money(card.statementBalance!)),
            if (card.minimumPayment != null) fact('Minimum payment', money(card.minimumPayment!)),
            if (card.lastPaymentAmount != null)
              fact('Last payment${card.lastPaymentDate == null ? '' : ', ${DateFormat.MMMd().format(card.lastPaymentDate!)}'}', money(card.lastPaymentAmount!)),
            if (card.apr != null) fact('Purchase APR', '${NumberFormat('0.##').format(card.apr)}%'),
            if (used != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: used),
                      duration: V2Motion.of(context, V2.slow),
                      curve: V2.ease,
                      builder: (context, v, _) => LinearProgressIndicator(value: v, minHeight: 6, backgroundColor: V2.separator(context), color: used > 0.3 ? V2.amber(context) : V2.accent(context)),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text('${(used * 100).round()}% of your ${V2.money(card.creditLimit!, currency: account.currency, hidden: hidden, decimals: 0)} limit used', style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}

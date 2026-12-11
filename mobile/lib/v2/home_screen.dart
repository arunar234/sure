import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/account.dart';
import '../providers/accounts_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/privacy_provider.dart';
import '../services/amazon_service.dart';
import '../services/bank_sync_service.dart';
import 'account_screen.dart';
import 'api.dart';
import 'transaction_sheet.dart';
import 'ui.dart';

/// Home: net worth and its trend, what needs attention, accounts by type and
/// the latest transactions. Shows saved balances at once, then refreshes from
/// the server and asks it to check the banks.
class V2HomeScreen extends StatefulWidget {
  const V2HomeScreen({super.key, this.onSeeAllTransactions, this.onOpenAmazon, this.onReviewUncategorized});

  final VoidCallback? onSeeAllTransactions;
  final VoidCallback? onOpenAmazon;
  final VoidCallback? onReviewUncategorized;

  @override
  State<V2HomeScreen> createState() => V2HomeScreenState();
}

class V2HomeScreenState extends State<V2HomeScreen> with WidgetsBindingObserver {
  static const _periods = [
    ('last_7_days', '1W'),
    ('last_30_days', '1M'),
    ('last_90_days', '3M'),
    ('current_year', 'YTD'),
    ('last_365_days', '1Y'),
    ('all_time', 'All'),
  ];
  static const _bankSyncEvery = Duration(minutes: 10);

  String _period = 'last_30_days';
  List<SeriesPoint> _series = const [];
  List<FeedTransaction> _recent = const [];
  int? _uncategorized;
  double? _amazonAtRisk;
  final Set<String> _expanded = {};
  DateTime? _lastBankSync;
  bool _bankSyncing = false;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => refresh());
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final updated = context.read<AccountsProvider>().lastUpdated;
    if (updated == null || DateTime.now().difference(updated) > const Duration(minutes: 1)) refresh();
  }

  Future<String?> _token() => context.read<AuthProvider>().getValidAccessToken();

  /// Saved balances first, then the server, then a bank check (at most every
  /// 10 minutes, or always when [forceBankSync]).
  Future<void> refresh({bool forceBankSync = false}) async {
    final token = await _token();
    if (token == null || !mounted) return;
    final accounts = context.read<AccountsProvider>();
    await Future.wait([
      accounts.fetchAccounts(accessToken: token, forceSync: true),
      _loadExtras(token),
    ]);

    final last = _lastBankSync;
    if (!mounted || _bankSyncing || (!forceBankSync && last != null && DateTime.now().difference(last) < _bankSyncEvery)) return;
    setState(() => _bankSyncing = true);
    _lastBankSync = DateTime.now();
    final done = await BankSyncService().syncAndWait(accessToken: token);
    if (!mounted) return;
    setState(() => _bankSyncing = false);
    if (done) {
      await Future.wait([accounts.fetchAccounts(accessToken: token, forceSync: true), _loadExtras(token)]);
    }
  }

  Future<void> _loadExtras(String token) async {
    final api = AuditorApi(token: token);
    final since = DateTime.now().subtract(const Duration(days: 90));
    await Future.wait([
      _loadSeries(api),
      api.transactions(perPage: 6).then((p) => _recent = p.items).catchError((_) => _recent),
      api.transactions(uncategorized: true, perPage: 1, startDate: since).then((p) => _uncategorized = p.totalCount).catchError((_) => _uncategorized ?? 0),
      AmazonService().fetch(accessToken: token).then((a) => _amazonAtRisk = a.moneyAtRisk).catchError((_) => _amazonAtRisk ?? 0),
    ]);
    if (mounted) setState(() {});
  }

  Future<void> _loadSeries(AuditorApi api) async {
    try {
      final s = await api.netWorthSeries(_period);
      if (mounted) setState(() => _series = s);
    } catch (_) {}
  }

  Future<void> _selectPeriod(String p) async {
    setState(() => _period = p);
    final token = await _token();
    if (token != null) await _loadSeries(AuditorApi(token: token));
  }

  void _openAccount(Account a) => Navigator.push(context, MaterialPageRoute(builder: (_) => V2AccountScreen(account: a))).then((_) => refresh());

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AccountsProvider>();
    final hidden = context.watch<PrivacyProvider>().hidden;
    final accounts = provider.accounts;
    final change = _series.length >= 2 ? _series.last.value - _series.first.value : null;
    final changePct = (change != null && _series.first.value != 0) ? change / _series.first.value.abs() * 100 : null;
    final periodLabel = _periods.firstWhere((p) => p.$1 == _period).$2;

    return Scaffold(
      body: SafeArea(bottom: false, child: RefreshIndicator(
        onRefresh: () => refresh(forceBankSync: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 32),
          children: [
            const V2LargeTitle('Home'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text('Net worth · ${_freshness(provider)}', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
              child: Text(
                hidden ? V2.money(0, hidden: true) : (provider.netWorthFormatted ?? '—'),
                style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w700, letterSpacing: -0.5, fontFeatures: V2.tabular),
              ),
            ),
            if (change != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
                child: Text.rich(TextSpan(children: [
                  TextSpan(
                    text: '${change >= 0 ? '▲' : '▼'} ${V2.money(change.abs(), hidden: hidden, decimals: 0)}${changePct == null ? '' : ' (${changePct.abs().toStringAsFixed(1)}%)'}',
                    style: TextStyle(color: change >= 0 ? V2.green(context) : V2.red(context), fontWeight: FontWeight.w500),
                  ),
                  TextSpan(text: '  $periodLabel', style: TextStyle(color: V2.subtle(context))),
                ])),
              ),
            V2LineChart(points: _series, height: 80),
            const SizedBox(height: 10),
            V2Chips<String>(options: _periods, selected: _period, onSelected: _selectPeriod),
            if ((_amazonAtRisk ?? 0) > 0 || (_uncategorized ?? 0) > 0) ...[
              const V2Section('Needs attention'),
              Row(children: [
                if ((_amazonAtRisk ?? 0) > 0)
                  Expanded(child: _AttentionTile(title: 'Amazon refunds', value: V2.money(_amazonAtRisk!, hidden: hidden), color: V2.red(context), detail: 'missing card credits', onTap: widget.onOpenAmazon)),
                if ((_amazonAtRisk ?? 0) > 0 && (_uncategorized ?? 0) > 0) const SizedBox(width: 10),
                if ((_uncategorized ?? 0) > 0)
                  Expanded(child: _AttentionTile(title: 'To review', value: '$_uncategorized', color: V2.amber(context), detail: 'uncategorized', onTap: widget.onReviewUncategorized)),
              ]),
            ],
            const V2Section('Accounts'),
            if (accounts.isEmpty)
              V2Message(provider.isLoading ? 'Loading…' : 'No accounts yet.')
            else
              _accountGroups(accounts, hidden),
            V2Section('Recent', action: 'See all', onAction: widget.onSeeAllTransactions),
            if (_recent.isEmpty)
              const V2Message('No transactions yet.')
            else
              V2Group(children: [
                for (final t in _recent)
                  V2TransactionRow(t: t, hidden: hidden, onTap: () => showTransactionSheet(context, t, onChanged: () => refresh())),
              ]),
          ],
        ),
      ),
      ),
    );
  }

  String _freshness(AccountsProvider p) {
    if (_bankSyncing) return 'Checking banks…';
    if (p.isRefreshing) return 'Updating…';
    final u = p.lastUpdated;
    if (u == null) return 'Saved balances';
    final m = DateTime.now().difference(u).inMinutes;
    if (m < 1) return 'Updated just now';
    if (m < 60) return 'Updated $m min ago';
    return 'Updated ${m ~/ 60} h ago';
  }

  Widget _accountGroups(List<Account> accounts, bool hidden) {
    final groups = <String, List<Account>>{};
    for (final a in accounts) {
      groups.putIfAbsent(a.accountType, () => []).add(a);
    }
    final order = ['depository', 'credit_card', 'investment', 'crypto', 'property', 'vehicle', 'other_asset', 'loan', 'other_liability'];
    int rank(String t) => order.contains(t) ? order.indexOf(t) : 99;
    final keys = groups.keys.toList()..sort((a, b) => rank(a).compareTo(rank(b)));

    final rows = <Widget>[];
    for (final type in keys) {
      final list = groups[type]!..sort((a, b) => b.balanceAsDouble.abs().compareTo(a.balanceAsDouble.abs()));
      final counted = list.where((a) => !a.excludeFromNetWorth);
      final total = counted.fold<double>(0, (s, a) => s + a.balanceAsDouble);
      final liability = list.first.isLiability;
      final open = _expanded.contains(type);
      final (label, icon, color) = _groupStyle(type, list.first.displayAccountType);
      rows.add(InkWell(
        onTap: () => setState(() => open ? _expanded.remove(type) : _expanded.add(type)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(children: [
            Container(width: 36, height: 36, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)), child: Icon(icon, color: Colors.white, size: 20)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                Text('${list.length} account${list.length == 1 ? '' : 's'}', style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
              ]),
            ),
            Text(V2.money(liability ? -total.abs() : total, hidden: hidden, decimals: 0),
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, fontFeatures: V2.tabular, color: liability ? V2.red(context) : null)),
            const SizedBox(width: 4),
            Icon(open ? Icons.expand_less : Icons.expand_more, size: 20, color: V2.subtle(context)),
          ]),
        ),
      ));
      if (open) {
        for (final a in list) {
          rows.add(InkWell(
            onTap: () => _openAccount(a),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(62, 9, 14, 9),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5)),
                    Text(
                      [if (a.institutionName != null) a.institutionName!, if (a.excludeFromNetWorth) 'Not in net worth'].join(' · '),
                      style: TextStyle(fontSize: 12, color: V2.subtle(context)),
                    ),
                  ]),
                ),
                Text(V2.money(a.balanceAsDouble, currency: a.currency, hidden: hidden),
                    style: TextStyle(fontSize: 14.5, fontFeatures: V2.tabular, color: a.excludeFromNetWorth ? V2.subtle(context) : null)),
                const SizedBox(width: 2),
                Icon(Icons.chevron_right, size: 18, color: V2.subtle(context)),
              ]),
            ),
          ));
        }
      }
    }
    return V2Group(children: rows);
  }

  static (String, IconData, Color) _groupStyle(String type, String fallback) => switch (type) {
        'depository' => ('Cash', Icons.attach_money, const Color(0xFF0A84FF)),
        'credit_card' => ('Credit cards', Icons.credit_card, const Color(0xFF5E5CE6)),
        'investment' => ('Investments', Icons.trending_up, const Color(0xFF30A46C)),
        'crypto' => ('Crypto', Icons.currency_bitcoin, const Color(0xFFFF9500)),
        'loan' => ('Loans', Icons.receipt_long, const Color(0xFFFF375F)),
        'property' => ('Property', Icons.home_outlined, const Color(0xFFAC8E68)),
        'vehicle' => ('Vehicles', Icons.directions_car_outlined, const Color(0xFF64D2FF)),
        _ => (fallback, Icons.account_balance_wallet_outlined, const Color(0xFF8E8E93)),
      };
}

class _AttentionTile extends StatelessWidget {
  const _AttentionTile({required this.title, required this.value, required this.color, required this.detail, this.onTap});
  final String title;
  final String value;
  final Color color;
  final String detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => V2Card(
        onTap: onTap,
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(fontSize: 13, color: V2.subtle(context))),
          const SizedBox(height: 2),
          Text(value, style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: color, fontFeatures: V2.tabular)),
          Text(detail, style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
        ]),
      );
}

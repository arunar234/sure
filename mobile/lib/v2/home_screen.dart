import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/account.dart';
import '../providers/accounts_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/privacy_provider.dart';
import '../screens/manage/bank_sync_screen.dart';
import '../services/amazon_service.dart';
import '../services/bank_connections_service.dart';
import '../services/bank_sync_service.dart';
import '../services/native_bridge.dart';
import 'account_screen.dart';
import 'alerts_screen.dart';
import 'api.dart';
import 'bills_screen.dart';
import 'transaction_sheet.dart';
import 'transfer_review_screen.dart';
import 'ui.dart';

/// What ios/AuditorWidget reads: net worth, how it moved, and what is due.
Map<String, dynamic> widgetSnapshot({required List<SeriesPoint> series, required String period, required List<UpcomingItem> upcoming, required bool hidden}) {
  // A widget is about 40 points wide per value at most, so 40 is plenty.
  final step = (series.length / 40).ceil();
  return {
    'net_worth': series.last.value,
    'change': series.last.value - series.first.value,
    'period': period,
    'hidden': hidden,
    'updated_at': DateTime.now().millisecondsSinceEpoch / 1000,
    'line': [for (var i = 0; i < series.length - 1; i += step) series[i].value, series.last.value],
    'upcoming': [
      for (final u in upcoming.take(3)) {'name': u.name, 'due': DateFormat('yyyy-MM-dd').format(u.due), if (u.amount != null) 'amount': u.amount},
    ],
  };
}

/// Home: net worth and its trend, problems that need you, things to review,
/// accounts by type and the latest transactions. Shows saved balances at
/// once, then refreshes from the server and asks it to check the banks.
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
  // Opening or returning to the app pulls from Plaid and refreshes prices;
  // this only stops repeated pulls within a minute from piling up.
  static const _bankSyncEvery = Duration(minutes: 1);

  final _scroll = ScrollController();
  String _period = 'last_30_days';
  List<SeriesPoint> _series = const [];
  SeriesPoint? _scrubbed;
  List<FeedTransaction>? _recent;
  int? _uncategorized;
  int? _transfersToConfirm;
  double? _amazonAtRisk;
  bool _amazonSignedOut = false;
  List<BankConnection> _brokenConnections = const [];
  List<RecurringBill> _bills = const [];
  int _unreadAlerts = 0;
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
    _scroll.dispose();
    super.dispose();
  }

  void scrollToTop() {
    if (_scroll.hasClients) _scroll.animateTo(0, duration: V2.medium, curve: V2.ease);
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
    await Future.wait([accounts.fetchAccounts(accessToken: token, forceSync: true), _loadExtras(token)]);

    final last = _lastBankSync;
    if (!mounted || _bankSyncing || (!forceBankSync && last != null && DateTime.now().difference(last) < _bankSyncEvery)) return;
    setState(() => _bankSyncing = true);
    _lastBankSync = DateTime.now();
    final done = await BankSyncService().syncAndWait(accessToken: token);
    if (!mounted) return;
    setState(() => _bankSyncing = false);
    if (done) await Future.wait([accounts.fetchAccounts(accessToken: token, forceSync: true), _loadExtras(token)]);
  }

  Future<void> _loadExtras(String token) async {
    final api = AuditorApi(token: token);
    final since = DateTime.now().subtract(const Duration(days: 90));
    await Future.wait([
      _loadSeries(api),
      api.transactions(perPage: 8).then((p) => _recent = p.items.where((t) => !t.splitParent && !(t.isConfirmedTransfer && t.signedCents > 0)).take(6).toList()).catchError((_) => _recent ?? const <FeedTransaction>[]),
      api.transactions(uncategorized: true, perPage: 1, startDate: since).then((p) => _uncategorized = p.totalCount).catchError((_) => _uncategorized ?? 0),
      api.recurring().then((b) => _bills = b).catchError((_) => _bills),
      api.alerts().then((a) => _unreadAlerts = a.unread).catchError((_) => _unreadAlerts),
      api.pendingTransfers().then((p) => _transfersToConfirm = p.totalCount).catchError((_) => _transfersToConfirm ?? 0),
      AmazonService().fetch(accessToken: token).then((a) {
        _amazonSignedOut = a.autoSyncNeedsSignIn;
        return _amazonAtRisk = a.moneyAtRisk;
      }).catchError((_) => _amazonAtRisk ?? 0),
      BankConnectionsService().list(accessToken: token).then((c) => _brokenConnections = c.where((x) => x.hasError).toList()).catchError((_) => _brokenConnections),
    ]);
    if (!mounted) return;
    setState(() {});
    _updateHomeScreen();
  }

  /// The app icon's badge and the Home Screen widget, which can only show what
  /// the app last knew.
  void _updateHomeScreen() {
    if (!NativeBridge.isSupported) return;
    NativeBridge.instance.setBadge(_unreadAlerts).ignore();
    if (_series.isEmpty) return;
    NativeBridge.instance
        .saveWidget(widgetSnapshot(
          series: _series,
          period: _periods.firstWhere((p) => p.$1 == _period).$2,
          upcoming: UpcomingItem.from(context.read<AccountsProvider>().accounts, _bills, withinDays: 30).where((u) => u.days >= 0).toList(),
          hidden: context.read<PrivacyProvider>().hidden,
        ))
        .ignore();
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

  void _open(Widget screen) => Navigator.push(context, MaterialPageRoute(builder: (_) => screen)).then((_) => refresh());

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AccountsProvider>();
    final hidden = context.watch<PrivacyProvider>().hidden;
    final accounts = provider.accounts;
    final scrub = _scrubbed;
    final first = _series.isNotEmpty ? _series.first.value : null;
    final shown = scrub?.value ?? (_series.isNotEmpty ? _series.last.value : null);
    final change = (first != null && shown != null) ? shown - first : null;
    final changePct = (change != null && first != null && first != 0) ? change / first.abs() * 100 : null;
    final periodLabel = _periods.firstWhere((p) => p.$1 == _period).$2;
    final headline = scrub != null
        ? V2.money(scrub.value, hidden: hidden)
        : (hidden ? V2.money(0, hidden: true) : (provider.netWorthFormatted ?? '—'));

    final upcoming = UpcomingItem.from(accounts, _bills, withinDays: 14);
    final attention = <Widget>[
      for (final a in accounts)
        if (a.card != null && !a.card!.paid && (a.card!.overdue || (a.card!.daysUntilDue() ?? 0) < 0))
          _AttentionTile(
            icon: Icons.credit_card,
            title: '${a.name} payment overdue',
            value: a.card!.statementRemaining == null ? 'Pay now' : V2.money(a.card!.statementRemaining!, currency: a.currency, hidden: hidden),
            detail: a.card!.dueDate == null ? 'the bank says it\'s late' : 'was due ${DateFormat.MMMd().format(a.card!.dueDate!)}',
            color: V2.red(context),
            onTap: () => _open(V2AccountScreen(account: a)),
          ),
      if ((_amazonAtRisk ?? 0) > 0)
        _AttentionTile(
          icon: Icons.receipt_long_outlined,
          title: 'Amazon refunds missing',
          value: V2.money(_amazonAtRisk!, hidden: hidden),
          detail: 'refunded by Amazon, not on your card',
          color: V2.red(context),
          onTap: widget.onOpenAmazon,
        ),
      if (_amazonSignedOut)
        _AttentionTile(
          icon: Icons.lock_clock,
          title: 'Amazon auto-sync paused',
          value: 'Sign in again',
          detail: 'new orders won\'t show up until you do',
          color: V2.red(context),
          onTap: widget.onOpenAmazon,
        ),
      for (final c in _brokenConnections)
        _AttentionTile(
          icon: Icons.link_off,
          title: '${c.institution} isn\'t syncing',
          value: c.requiresUpdate ? 'Sign in again' : 'Sync failed',
          detail: 'balances may be out of date',
          color: V2.red(context),
          onTap: () => _open(BankConnectionScreen(connection: c)),
        ),
    ];
    final review = <Widget>[
      if ((_transfersToConfirm ?? 0) > 0)
        _ReviewRow(icon: Icons.swap_horiz, title: 'Transfers to confirm', count: _transfersToConfirm!, onTap: () => _open(const TransferReviewScreen())),
      if ((_uncategorized ?? 0) > 0)
        _ReviewRow(icon: Icons.label_outline, title: 'Uncategorized, last 90 days', count: _uncategorized!, onTap: widget.onReviewUncategorized),
    ];

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () => refresh(forceBankSync: true),
          child: ListView(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 32),
            children: [
              V2LargeTitle(
                'Home',
                trailing: IconButton(
                  tooltip: _unreadAlerts == 0 ? 'Alerts' : 'Alerts, $_unreadAlerts new',
                  onPressed: () => _open(const AlertsScreen()),
                  icon: Badge(
                    isLabelVisible: _unreadAlerts > 0,
                    label: Text(_unreadAlerts > 99 ? '99+' : '$_unreadAlerts'),
                    child: const Icon(Icons.notifications_none, size: 26),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: V2AnimatedText(
                  scrub != null ? DateFormat.yMMMd().format(scrub.date) : 'Net worth · ${_freshness(provider)}',
                  style: TextStyle(fontSize: 13, color: V2.subtle(context)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
                child: Text(headline, style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w700, letterSpacing: -0.5, fontFeatures: V2.tabular)),
              ),
              SizedBox(
                height: 24,
                child: change == null
                    ? null
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
                        child: Text.rich(TextSpan(children: [
                          TextSpan(
                            text: '${change >= 0 ? '▲' : '▼'} ${V2.money(change.abs(), hidden: hidden, decimals: 0)}${changePct == null ? '' : ' (${changePct.abs().toStringAsFixed(1)}%)'}',
                            style: TextStyle(color: change >= 0 ? V2.green(context) : V2.red(context), fontWeight: FontWeight.w500),
                          ),
                          TextSpan(text: scrub != null ? '  since ${DateFormat.MMMd().format(_series.first.date)}' : '  $periodLabel', style: TextStyle(color: V2.subtle(context))),
                        ])),
                      ),
              ),
              const SizedBox(height: 8),
              V2LineChart(points: _series, height: 190, onScrub: (p) => setState(() => _scrubbed = p)),
              const SizedBox(height: 12),
              V2Chips<String>(options: _periods, selected: _period, onSelected: _selectPeriod),
              AnimatedSize(
                duration: V2Motion.of(context, V2.medium),
                curve: V2.ease,
                alignment: Alignment.topCenter,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (attention.isNotEmpty) ...[
                    const V2Section('Needs attention'),
                    for (final (i, w) in attention.indexed)
                      Padding(padding: const EdgeInsets.only(bottom: 8), child: V2FadeIn(delay: Duration(milliseconds: 40 * i), child: w)),
                  ],
                  if (upcoming.any((u) => u.days >= 0)) ...[
                    V2Section('Coming up', action: 'All bills', onAction: () => _open(const BillsScreen())),
                    V2FadeIn(
                      child: V2Group(children: [
                        for (final u in upcoming.where((u) => u.days >= 0).take(4))
                          UpcomingRow(item: u, hidden: hidden, onTap: () => _open(u.account != null ? V2AccountScreen(account: u.account!) : const BillsScreen())),
                      ]),
                    ),
                  ],
                  if (review.isNotEmpty) ...[
                    const V2Section('To review'),
                    V2FadeIn(child: V2Group(children: review)),
                  ],
                ]),
              ),
              const V2Section('Accounts'),
              V2Handoff(
                ready: accounts.isNotEmpty || !provider.isLoading,
                placeholder: const V2Skeleton(rows: 3),
                child: accounts.isEmpty ? const V2Message('No accounts yet.') : _accountGroups(accounts, hidden),
              ),
              V2Section('Recent', action: 'See all', onAction: widget.onSeeAllTransactions),
              V2Handoff(
                ready: _recent != null,
                placeholder: const V2Skeleton(rows: 6),
                child: (_recent ?? const []).isEmpty
                    ? const V2Message('No transactions yet.')
                    : V2Group(children: [
                        for (final t in _recent!)
                          V2TransactionRow(t: t, hidden: hidden, mergeTransfer: true, onTap: () => showTransactionSheet(context, t, onChanged: () => refresh())),
                      ]),
              ),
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
    const order = ['depository', 'credit_card', 'investment', 'crypto', 'property', 'vehicle', 'other_asset', 'loan', 'other_liability'];
    int rank(String t) => order.contains(t) ? order.indexOf(t) : 99;
    final keys = groups.keys.toList()..sort((a, b) => rank(a).compareTo(rank(b)));

    final rows = <Widget>[];
    for (final type in keys) {
      final list = groups[type]!..sort((a, b) => b.balanceAsDouble.abs().compareTo(a.balanceAsDouble.abs()));
      final total = list.where((a) => !a.excludeFromNetWorth).fold<double>(0, (s, a) => s + a.balanceAsDouble);
      final liability = list.first.isLiability;
      final open = _expanded.contains(type);
      final (label, icon, color) = _groupStyle(type, list.first.displayAccountType);
      rows.add(Column(children: [
        V2Row(
          onTap: () => setState(() => open ? _expanded.remove(type) : _expanded.add(type)),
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
            V2AnimatedText(V2.money(liability ? -total.abs() : total, hidden: hidden, decimals: 0),
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, fontFeatures: V2.tabular, color: liability ? V2.red(context) : null)),
            const SizedBox(width: 4),
            AnimatedRotation(turns: open ? 0.5 : 0, duration: V2Motion.of(context, V2.medium), curve: V2.ease, child: Icon(Icons.expand_more, size: 20, color: V2.subtle(context))),
          ]),
        ),
        AnimatedSize(
          duration: V2Motion.of(context, V2.medium),
          curve: V2.ease,
          alignment: Alignment.topCenter,
          child: !open
              ? const SizedBox(width: double.infinity)
              : Column(children: [
                  for (final a in list)
                    V2Row(
                      onTap: () => _open(V2AccountScreen(account: a)),
                      padding: const EdgeInsets.fromLTRB(62, 9, 14, 9),
                      child: Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5)),
                            Text([if (a.institutionName != null) a.institutionName!, if (a.excludeFromNetWorth) 'Not in net worth'].join(' · '),
                                style: TextStyle(fontSize: 12, color: V2.subtle(context))),
                          ]),
                        ),
                        Text(V2.money(a.balanceAsDouble, currency: a.currency, hidden: hidden),
                            style: TextStyle(fontSize: 14.5, fontFeatures: V2.tabular, color: a.excludeFromNetWorth ? V2.subtle(context) : null)),
                        const SizedBox(width: 2),
                        Icon(Icons.chevron_right, size: 18, color: V2.subtle(context)),
                      ]),
                    ),
                ]),
        ),
      ]));
    }
    return V2Group(children: rows);
  }

  static (String, IconData, Color) _groupStyle(String type, String fallback) => switch (type) {
        'depository' => ('Cash', Icons.attach_money, const Color(0xFF0A6FD6)),
        'credit_card' => ('Credit cards', Icons.credit_card, const Color(0xFF5E5CE6)),
        'investment' => ('Investments', Icons.trending_up, const Color(0xFF248A54)),
        'crypto' => ('Crypto', Icons.currency_bitcoin, const Color(0xFFC25E00)),
        'loan' => ('Loans', Icons.receipt_long, const Color(0xFFD62246)),
        'property' => ('Property', Icons.home_outlined, const Color(0xFF8B6F47)),
        'vehicle' => ('Vehicles', Icons.directions_car_outlined, const Color(0xFF0E7490)),
        _ => (fallback, Icons.account_balance_wallet_outlined, const Color(0xFF6E6E73)),
      };
}

class _AttentionTile extends StatelessWidget {
  const _AttentionTile({required this.icon, required this.title, required this.value, required this.detail, required this.color, this.onTap});
  final IconData icon;
  final String title;
  final String value;
  final String detail;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => V2Card(
        onTap: onTap,
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          Icon(icon, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              Text(detail, style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
            ]),
          ),
          Text(value, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: color, fontFeatures: V2.tabular)),
          const SizedBox(width: 2),
          Icon(Icons.chevron_right, size: 18, color: V2.subtle(context)),
        ]),
      );
}

class _ReviewRow extends StatelessWidget {
  const _ReviewRow({required this.icon, required this.title, required this.count, this.onTap});
  final IconData icon;
  final String title;
  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => V2Row(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: V2.separator(context), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, size: 20, color: V2.subtle(context)),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(title, style: const TextStyle(fontSize: 15))),
          Text('$count', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: V2.subtle(context))),
          const SizedBox(width: 2),
          Icon(Icons.chevron_right, size: 18, color: V2.subtle(context)),
        ]),
      );
}

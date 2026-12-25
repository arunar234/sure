import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/account.dart';
import '../providers/accounts_provider.dart';
import '../providers/privacy_provider.dart';
import 'api.dart';
import 'api_access.dart';
import 'forecast_screen.dart';
import 'ui.dart';

/// What could be spent today with every card paid off, every dated bill of the
/// next month covered, and a cushion left. It is measured at the lowest point
/// cash gets to, so a paycheck after a bill doesn't hide the bill.
class SafeToSpend {
  const SafeToSpend({required this.cash, required this.moneyIn, required this.bills, required this.cards, required this.cushion, required this.lowDay, this.days = 30});

  factory SafeToSpend.of(CashForecast plan, {required double cards, required double cushion, Set<String> without = const {}, int days = 30}) {
    final last = DateTime(plan.today.year, plan.today.month, plan.today.day + days);
    // Cards are counted at all they owe, so their bills would count twice.
    final events = plan.events.where((e) => e.kind != 'card' && !without.contains(e.key) && !e.date.isAfter(last)).toList()..sort((a, b) => a.date.compareTo(b.date));
    var moneyIn = 0.0, bills = 0.0, low = plan.balance, lowIn = 0.0, lowBills = 0.0, lowDay = plan.today;
    for (var i = 0; i < events.length; i++) {
      final e = events[i];
      e.amount > 0 ? moneyIn += e.amount : bills -= e.amount;
      final dayOver = i == events.length - 1 || events[i + 1].date != e.date;
      if (dayOver && plan.balance + moneyIn - bills < low) {
        low = plan.balance + moneyIn - bills;
        lowIn = moneyIn;
        lowBills = bills;
        lowDay = e.date;
      }
    }
    return SafeToSpend(cash: plan.balance, moneyIn: lowIn, bills: lowBills, cards: cards, cushion: cushion, lowDay: lowDay, days: days);
  }

  final double cash;

  /// What comes in and goes out up to [lowDay].
  final double moneyIn;
  final double bills;
  final double cards;
  final double cushion;
  final DateTime lowDay;

  /// How far ahead it looks, and so how long it has to last.
  final int days;

  double get amount => cash + moneyIn - bills - cards - cushion;

  /// Spread over every day it looks at. Paychecks are often guesses, so the
  /// pace never counts on the next one.
  double get perDay => math.max(0, amount) / days;

  static const _cushionKey = 'safe_to_spend_cushion';
  static Future<double> savedCushion() async => (await SharedPreferences.getInstance()).getDouble(_cushionKey) ?? 1000;
  static Future<void> saveCushion(double v) async => (await SharedPreferences.getInstance()).setDouble(_cushionKey, v);

  /// Everything the cards in [accounts] owe.
  static double owedOnCards(Iterable<Account> accounts) => accounts.where((a) => a.accountType == 'credit_card').fold(0, (s, a) => s + math.max(0, a.balanceAsDouble));
}

class SafeToSpendScreen extends StatefulWidget {
  const SafeToSpendScreen({super.key, this.api, this.cards});
  final AuditorApi? api;

  /// What the cards owe, instead of asking the accounts, for tests.
  final double? cards;

  @override
  State<SafeToSpendScreen> createState() => _SafeToSpendScreenState();
}

class _SafeToSpendScreenState extends State<SafeToSpendScreen> with ApiAccess {
  CashForecast? _plan;
  Set<String> _without = const {};
  double _cushion = 1000;
  String? _error;

  @override
  AuditorApi? get givenApi => widget.api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cushion = await SafeToSpend.savedCushion();
      final plan = await (await api())?.cashForecast(days: 30);
      if (!mounted || plan == null) return;
      setState(() {
        _plan = plan;
        _cushion = cushion;
        _without = prefs.getStringList(ForecastScreen.leftOut)?.toSet() ?? const {};
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load. Check Tailscale and pull to retry.");
    }
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    final cards = widget.cards ?? SafeToSpend.owedOnCards(context.watch<AccountsProvider>().accounts);
    final plan = _plan;
    return Scaffold(
      appBar: AppBar(title: const Text('Safe to spend')),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 40),
          children: [
            if (_error != null) V2Message(_error!, isError: true),
            if (_error == null || plan != null) V2Handoff(ready: plan != null, placeholder: const V2Skeleton(rows: 6), child: plan == null ? const SizedBox() : _body(plan, SafeToSpend.of(plan, cards: cards, cushion: _cushion, without: _without), hidden)),
          ],
        ),
      ),
    );
  }

  Widget _body(CashForecast plan, SafeToSpend s, bool hidden) {
    String money(double v, {bool signed = false}) => V2.money(v, currency: plan.currency, hidden: hidden, decimals: 0, signed: signed);
    final short = s.amount < 0;
    final low = V2.dayLabel(s.lowDay) == 'Today' ? 'today' : DateFormat.MMMd().format(s.lowDay);
    Widget line(String label, String? detail, double value, {bool total = false}) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: MergeSemantics(
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, style: TextStyle(fontSize: 15, fontWeight: total ? FontWeight.w700 : FontWeight.w500)),
                  if (detail != null) Text(detail, style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
                ]),
              ),
              V2RollingText(money(value, signed: !total && value != s.cash), style: TextStyle(fontSize: 15, fontWeight: total ? FontWeight.w700 : FontWeight.w500, fontFeatures: V2.tabular, color: total && short ? V2.red(context) : null)),
            ]),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(short ? 'You’re short by' : 'You can spend', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
          V2RollingText(money(s.amount.abs()), style: TextStyle(fontSize: 44, fontWeight: FontWeight.w700, letterSpacing: -0.8, fontFeatures: V2.tabular, color: short ? V2.red(context) : null)),
          Text(
            short ? 'Paying off the cards and the bills ahead would eat into your cushion.' : 'About ${money(s.perDay)} a day for the next ${s.days} days, with every card paid off and every dated bill covered.',
            style: TextStyle(fontSize: 14.5, height: 1.35, color: V2.subtle(context)),
          ),
        ]),
      ),
      const SizedBox(height: 18),
      V2Group(indent: V2Group.plain, children: [
        line('Cash today', plan.accounts.join(', '), s.cash),
        if (s.moneyIn > 0) line('Coming in', 'By $low', s.moneyIn),
        if (s.bills > 0) line('Bills', 'By $low, when cash is lowest', -s.bills),
        line('Owed on cards', 'Everything, not just what’s due', -s.cards),
        line('Cushion', 'Set it below', -s.cushion),
        line('Safe to spend', null, s.amount, total: true),
      ]),
      const V2Section('Your cushion'),
      V2Card(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
        child: V2ValueSlider(
          label: 'Always keep',
          value: _cushion,
          max: 10000,
          step: 250,
          format: money,
          onChanged: (v) => setState(() => _cushion = v),
          onSettled: SafeToSpend.saveCushion,
        ),
      ),
      const SizedBox(height: 16),
      V2Group(indent: V2Group.plain, children: [
        V2Row(
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => ForecastScreen(api: widget.api)));
            if (mounted) _load();
          },
          child: Row(children: [
            const Expanded(child: Text('See the paychecks and bills', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500))),
            Icon(Icons.chevron_right, size: 18, color: V2.subtle(context)),
          ]),
        ),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
        child: Text('Rent, or any other bill the app hasn’t seen repeat, isn’t in here. Raise the cushion to cover it. Money you invest isn’t counted either.', style: TextStyle(fontSize: 13, height: 1.4, color: V2.subtle(context))),
      ),
    ]);
  }
}

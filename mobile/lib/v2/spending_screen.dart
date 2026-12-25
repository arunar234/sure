import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../providers/privacy_provider.dart';
import 'api.dart';
import 'history_screen.dart';
import 'sort_screen.dart';
import 'transfer_review_screen.dart';
import 'ui.dart';

/// A month's spending by category, each against what's usual for it.
class SpendingScreen extends StatefulWidget {
  const SpendingScreen({super.key, this.api});
  final AuditorApi? api;

  @override
  State<SpendingScreen> createState() => _SpendingScreenState();
}

class _SpendingScreenState extends State<SpendingScreen> {
  static final _now = DateTime.now();
  late final List<(int, String)> _months = [
    for (var i = 0; i < 6; i++) (i, i == 0 ? 'This month' : DateFormat.MMMM().format(DateTime(_now.year, _now.month - i, 1))),
  ];
  int _month = 0;
  SpendingComparison? _data;

  /// Another month is on its way; the one before stays, dimmed, until then.
  bool _turning = false;
  String? _error;
  final Set<String> _open = {};

  /// Matched transfers nobody confirmed; until then they count as spending.
  int _unconfirmed = 0;

  Future<AuditorApi?> _api() async {
    if (widget.api != null) return widget.api;
    final token = await context.read<AuthProvider>().getValidAccessToken();
    return token == null ? null : AuditorApi(token: token);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final month = _month;
    try {
      final api = await _api();
      if (api == null) return;
      api.pendingTransfers().then((p) {
        if (mounted) setState(() => _unconfirmed = p.totalCount);
      }).catchError((_) {});
      final data = await api.spending(DateTime(_now.year, _now.month - month, 1), DateTime(_now.year, _now.month - month + 1, 0));
      if (!mounted || month != _month) return;
      setState(() {
        _data = data;
        _error = null;
        _turning = false;
      });
    } catch (_) {
      if (!mounted || month != _month) return;
      setState(() {
        // What is on screen belongs to another month.
        if (_turning) _data = null;
        _turning = false;
        _error = "Couldn't load spending. Check Tailscale and pull to retry.";
      });
    }
  }

  void _select(int month) {
    setState(() {
      _month = month;
      _turning = true;
      _error = null;
      _open.clear();
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    final d = _data;
    return Scaffold(
      appBar: AppBar(title: const Text('Spending')),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 40),
          children: [
            V2Chips<int>(options: _months, selected: _month, onSelected: _select),
            const SizedBox(height: 10),
            if (_error != null) V2Message(_error!, isError: true),
            if (_unconfirmed > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: V2FadeIn(
                  child: V2Card(
                    onTap: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => TransferReviewScreen(api: widget.api)));
                      if (mounted) _load();
                    },
                    padding: const EdgeInsets.all(14),
                    child: Row(children: [
                      Icon(Icons.swap_horiz, color: V2.amber(context)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('$_unconfirmed transfer${_unconfirmed == 1 ? '' : 's'} to confirm', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                          Text('Until you do, card payments and moves between your accounts count as spending here.', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                        ]),
                      ),
                      Icon(Icons.chevron_right, size: 18, color: V2.subtle(context)),
                    ]),
                  ),
                ),
              ),
            if (_error == null) V2Handoff(ready: d != null, placeholder: const V2Skeleton(rows: 7), child: d == null ? const SizedBox() : AnimatedOpacity(opacity: _turning ? 0.45 : 1, duration: V2Motion.of(context, V2.fast), child: _body(d, hidden))),
          ],
        ),
      ),
    );
  }

  Widget _body(SpendingComparison d, bool hidden) {
    if (d.rows.isEmpty) return const V2Message('No spending in this month.');
    final change = d.comparable && d.normal != null ? d.total - d.normal! : null;
    final biggest = d.rows.fold<double>(0, (m, r) => math.max(m, math.max(r.total, d.comparable ? r.normal ?? 0 : 0)));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      V2Card(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Spent ${DateFormat.MMMd().format(d.start)} to ${DateFormat.MMMd().format(d.end)}', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
          V2RollingText(V2.money(d.total, hidden: hidden), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: -0.5, fontFeatures: V2.tabular)),
          if (change != null)
            Text('${V2.money(change.abs(), hidden: hidden, decimals: 0)} ${change >= 0 ? 'more' : 'less'} than usual',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: change > 0 ? V2.red(context) : V2.green(context)))
          else
            Text('Not enough history before this month to say what’s usual.', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
        ]),
      ),
      if (change != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
          child: Row(children: [
            Container(width: 2, height: 12, color: V2.subtle(context)),
            const SizedBox(width: 7),
            Expanded(
              child: Text(d.baselineStart == null ? 'marks what’s usual' : 'marks what’s usual, from spending since ${DateFormat.yMMM().format(d.baselineStart!)}', style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
            ),
          ]),
        )
      else
        const SizedBox(height: 14),
      V2Card(
        child: Column(children: [
          for (final r in d.rows) _row(r, biggest, d.comparable, hidden),
        ]),
      ),
    ]);
  }

  Widget _row(SpendingRow r, double biggest, bool comparable, bool hidden) {
    final open = _open.contains(r.name);
    final parts = r.children.length > 1 ? r.children : const <SpendingRow>[];
    return Column(key: ValueKey(r.id ?? r.name), children: [
      V2Row(
        onTap: parts.isEmpty ? _history(r) : () => setState(() => open ? _open.remove(r.name) : _open.add(r.name)),
        child: _line(r, biggest, comparable, hidden, trailing: parts.isEmpty ? _chevron() : AnimatedRotation(
          turns: open ? 0.5 : 0,
          duration: V2Motion.of(context, V2.medium),
          curve: V2.ease,
          child: Icon(Icons.expand_more, size: 20, color: V2.subtle(context)),
        )),
      ),
      V2Expand(
        open: open,
        builder: (context) => Column(children: [
          for (final c in parts)
            V2Row(
              onTap: _history(c, only: c.id == r.id),
              padding: const EdgeInsets.fromLTRB(30, 7, 14, 7),
              child: _line(c, biggest, comparable, hidden, name: c.name == r.name ? '${r.name} (general)' : null, trailing: _chevron()),
            ),
          V2Row(
            onTap: _history(r),
            padding: const EdgeInsets.fromLTRB(30, 9, 14, 13),
            child: Row(children: [
              Expanded(child: Text('All of ${r.name} over the year', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: V2.readable(V2.accent(context), V2.card(context))))),
              _chevron(),
            ]),
          ),
        ]),
      ),
    ]);
  }

  Widget _chevron() => SizedBox(width: 20, child: Icon(Icons.chevron_right, size: 18, color: V2.subtle(context)));

  /// Opens the year behind a row, or the deck for what has no category yet.
  /// Null for groupings that aren't really a category.
  VoidCallback? _history(SpendingRow r, {bool only = false}) {
    final Widget screen;
    if (r.id != null) {
      screen = HistoryScreen(title: r.name, color: V2.hexColor(r.color, V2.accent(context)), categoryId: r.id, only: only, api: widget.api);
    } else if (r.name == 'Uncategorized') {
      screen = SortScreen(api: widget.api);
    } else {
      return null;
    }
    return () async {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
      if (mounted) _load();
    };
  }

  Widget _line(SpendingRow r, double biggest, bool comparable, bool hidden, {String? name, required Widget trailing}) {
    final change = comparable ? r.change : null;
    final notable = change != null && change.abs() >= math.max(20, (r.normal ?? 0) * 0.15);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(name ?? r.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500))),
        const SizedBox(width: 8),
        Text(V2.money(r.total, hidden: hidden, decimals: 0), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, fontFeatures: V2.tabular)),
        trailing,
      ]),
      const SizedBox(height: 6),
      _Bar(value: r.total, usual: comparable ? r.normal : null, max: biggest, color: V2.hexColor(r.color, V2.accent(context))),
      if (notable)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('${V2.money(change.abs(), hidden: hidden, decimals: 0)} ${change > 0 ? 'more' : 'less'} than usual', style: TextStyle(fontSize: 12, color: change > 0 ? V2.red(context) : V2.green(context))),
        ),
    ]);
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.value, required this.max, required this.color, this.usual});
  final double value;
  final double? usual;
  final double max;
  final Color color;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: max <= 0 ? 0 : value / max),
        duration: V2Motion.of(context, V2.slow),
        curve: V2.ease,
        builder: (context, f, _) => LayoutBuilder(
          builder: (context, box) => SizedBox(
            height: 12,
            child: Stack(alignment: Alignment.centerLeft, children: [
              Container(height: 6, decoration: BoxDecoration(color: V2.separator(context), borderRadius: BorderRadius.circular(3))),
              Container(width: box.maxWidth * f, height: 6, decoration: BoxDecoration(color: V2.readable(color, V2.card(context), ratio: 3), borderRadius: BorderRadius.circular(3))),
              if (usual != null && usual! > 0 && max > 0) Positioned(left: (box.maxWidth * usual! / max).clamp(0, box.maxWidth - 2), child: Container(width: 2, height: 12, color: V2.subtle(context))),
            ]),
          ),
        ),
      );
}

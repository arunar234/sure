import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../providers/privacy_provider.dart';
import '../screens/manage/catalog_widgets.dart';
import 'api.dart';
import 'api_access.dart';
import 'ui.dart';

String _shares(double n) => '${NumberFormat('#,##0.###').format(n)} share${n == 1 ? '' : 's'}';

/// Stock that vests over time: what is coming and roughly what it leaves after
/// tax, and what has already arrived.
class VestingScreen extends StatefulWidget {
  const VestingScreen({super.key, this.api});
  final AuditorApi? api;

  @override
  State<VestingScreen> createState() => _VestingScreenState();
}

class _VestingScreenState extends State<VestingScreen> with ApiAccess {
  VestingPlan? _plan;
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
      final plan = await (await api())?.vesting();
      if (!mounted || plan == null) return;
      setState(() {
        _plan = plan;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load vesting. Check Tailscale and pull to retry.");
    }
  }

  Future<bool> _project(String symbol) => change((api) async {
        final plan = await api.projectVests(symbol);
        if (mounted) setState(() => _plan = plan);
      });

  Future<void> _edit(String symbol, [StockVest? vest]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      sheetAnimationStyle: v2SheetStyle(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: V2.card(context),
      builder: (_) => _VestEditor(symbol: symbol, vest: vest, api: widget.api),
    );
    if (saved == true && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    final plan = _plan;
    return Scaffold(
      appBar: AppBar(title: const Text('Stock vesting'), actions: [
        IconButton(icon: const Icon(Icons.add), tooltip: 'Add a vest', onPressed: plan == null ? null : () => _edit(plan.grants.firstOrNull?.symbol ?? '')),
      ]),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(V2.pad, 8, V2.pad, 40),
          children: [
            if (_error != null) V2Message(_error!, isError: true),
            V2Handoff(
              ready: plan != null || _error != null,
              placeholder: const V2Skeleton(rows: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (plan != null && plan.grants.isEmpty) const V2Message('No vests yet. They appear on their own once your brokerage reports one, or add a date with +.'),
                for (final g in plan?.grants ?? const <StockGrant>[]) ..._grant(g, plan!.today, hidden),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _grant(StockGrant g, DateTime today, bool hidden) {
    // Something due today counts as coming until the brokerage reports it.
    final coming = g.vests.where((v) => v.source != 'detected' && !v.date.isBefore(today)).toList();
    final past = g.vests.where((v) => !coming.contains(v) && !v.date.isAfter(today)).toList().reversed.toList();
    final next = coming.firstOrNull;
    final keep = 1 - g.withholding;
    double? after(StockVest v) => g.price == null ? null : v.shares * g.price! * keep;
    final scheduled = coming.fold<double>(0, (s, v) => s + v.shares);
    final unscheduled = (g.unvested ?? 0) - scheduled;
    final subtle = TextStyle(fontSize: 13, color: V2.subtle(context));

    return [
      if (next != null)
        V2Card(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Next ${g.symbol} vest', style: subtle),
            const SizedBox(height: 2),
            Text('${DateFormat.yMMMd().format(next.date)} · ${_shares(next.shares)}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            if (after(next) case final amount?) ...[
              const SizedBox(height: 6),
              Text('About ${V2.money(amount, hidden: hidden, decimals: 0)} after tax', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: V2.green(context), fontFeatures: V2.tabular)),
              const SizedBox(height: 4),
              Text(
                'At ${V2.money(g.price!, hidden: hidden)} a share${g.priceDate == null ? '' : ' on ${DateFormat.MMMd().format(g.priceDate!)}'}, with ${(g.withholding * 100).toStringAsFixed(1)}% held back${g.withholdingKnown ? ' like last time' : ' (the usual rate)'}',
                style: subtle,
              ),
            ],
          ]),
        ),
      if (unscheduled > 0.5 && g.canProject) ...[
        const SizedBox(height: 12),
        V2Card(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${_shares(unscheduled)} of ${g.symbol} still to vest${coming.isEmpty ? '' : ' without a date'}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text('Your past vests follow a pattern. Fill in the coming dates from it, then check them against your brokerage.', style: subtle),
            const SizedBox(height: 12),
            V2ProgressButton(label: 'Fill in the dates', icon: Icons.event_available, doneLabel: 'Filled in', onPressed: () => _project(g.symbol)),
          ]),
        ),
      ],
      if (coming.isNotEmpty) ...[
        const V2Section('Coming up'),
        V2Group(children: [
          for (final v in coming)
            _VestRow(
              vest: v,
              amount: after(v) == null ? null : V2.money(after(v)!, hidden: hidden, decimals: 0),
              detail: '${_shares(v.shares)}${v.source == 'projected' ? ' · estimated date' : ''}',
              onTap: () => _edit(g.symbol, v),
            ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            '${coming.any((v) => v.source == 'projected') ? 'Estimated dates and share counts continue your past pattern; your brokerage has the real schedule. Tap one to correct it. ' : ''}Amounts are after tax, at the latest price.',
            style: subtle,
          ),
        ),
      ],
      if (past.isNotEmpty) ...[
        const V2Section('Vested'),
        V2Group(children: [
          for (final v in past)
            _VestRow(
              vest: v,
              amount: v.value == null ? null : V2.money(v.value!, hidden: hidden, decimals: 0),
              detail: [_shares(v.shares), if ((v.taxWithheld ?? 0) > 0) '${V2.money(v.taxWithheld!, hidden: hidden, decimals: 0)} tax held back'].join(' · '),
              onTap: v.source == 'detected' ? null : () => _edit(g.symbol, v),
            ),
        ]),
        Padding(padding: const EdgeInsets.fromLTRB(4, 8, 4, 0), child: Text('Worth on the day, before tax.', style: subtle)),
      ],
    ];
  }
}

class _VestRow extends StatelessWidget {
  const _VestRow({required this.vest, required this.detail, this.amount, this.onTap});
  final StockVest vest;
  final String detail;
  final String? amount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => V2Row(
        onTap: onTap,
        child: Row(children: [
          Container(
            width: 36,
            height: 40,
            decoration: BoxDecoration(color: V2.separator(context), borderRadius: BorderRadius.circular(10)),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(DateFormat.MMM().format(vest.date).toUpperCase(), style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: V2.subtle(context))),
              Text('${vest.date.day}', style: const TextStyle(fontSize: 15, height: 1.1, fontWeight: FontWeight.w700, fontFeatures: V2.tabular)),
            ]),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(DateFormat.yMMMM().format(vest.date), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
              Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
            ]),
          ),
          if (amount != null) Text(amount!, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, fontFeatures: V2.tabular)),
          if (onTap != null) Icon(Icons.chevron_right, size: 18, color: V2.subtle(context)),
        ]),
      );
}

class _VestEditor extends StatefulWidget {
  const _VestEditor({required this.symbol, this.vest, this.api});
  final String symbol;
  final StockVest? vest;
  final AuditorApi? api;

  @override
  State<_VestEditor> createState() => _VestEditorState();
}

class _VestEditorState extends State<_VestEditor> with ApiAccess {
  late final _symbol = TextEditingController(text: widget.symbol);
  late final _count = TextEditingController(text: widget.vest == null ? '' : NumberFormat('0.###').format(widget.vest!.shares));
  late DateTime _date = widget.vest?.date ?? DateTime.now().add(const Duration(days: 30));
  String? _problem;

  @override
  AuditorApi? get givenApi => widget.api;

  @override
  void dispose() {
    _symbol.dispose();
    _count.dispose();
    super.dispose();
  }

  Future<bool> _save() async {
    final shares = double.tryParse(_count.text.replaceAll(',', '').trim());
    if (_symbol.text.trim().isEmpty || shares == null || shares <= 0) {
      setState(() => _problem = 'Enter the stock symbol and how many shares.');
      return false;
    }
    final ok = await change((api) => api.saveVest(id: widget.vest?.id, symbol: _symbol.text.trim().toUpperCase(), date: _date, shares: shares));
    if (ok && mounted) Navigator.pop(context, true);
    return ok;
  }

  Future<void> _delete() async {
    if (await change((api) => api.deleteVest(widget.vest!.id)) && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.vest == null ? 'Add a vest' : 'Correct this vest', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 16),
          if (widget.vest == null) ...[
            TextField(controller: _symbol, autocorrect: false, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Stock symbol', hintText: 'AMZN', border: OutlineInputBorder())),
            const SizedBox(height: 12),
          ],
          TextField(controller: _count, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Shares', border: OutlineInputBorder())),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Vests on'),
            trailing: Text(DateFormat.yMMMd().format(_date), style: TextStyle(fontSize: 15, color: V2.accent(context))),
            onTap: () async {
              final now = DateTime.now();
              final picked = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(now.year - 5), lastDate: DateTime(now.year + 10));
              if (picked != null) setState(() => _date = picked);
            },
          ),
          if (_problem != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_problem!, style: TextStyle(color: V2.red(context)))),
          V2ProgressButton(label: 'Save', doneLabel: 'Saved', onPressed: _save),
          if (widget.vest != null)
            TextButton(
              onPressed: () async {
                if (await confirmDestructive(context, title: 'Remove this vest?', message: '${_shares(widget.vest!.shares)} on ${DateFormat.yMMMd().format(widget.vest!.date)}.', action: 'Remove') && mounted) await _delete();
              },
              child: Text('Remove', style: TextStyle(color: V2.red(context))),
            ),
        ]),
      );
}

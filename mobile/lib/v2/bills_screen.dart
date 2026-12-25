import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/account.dart';
import '../providers/accounts_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/privacy_provider.dart';
import 'account_screen.dart';
import 'api.dart';
import 'ui.dart';

/// Something with a due date: a card's bill or a repeating one.
class UpcomingItem {
  const UpcomingItem({required this.name, required this.due, required this.amount, this.currency = 'USD', this.detail, this.logoUrl, this.account, this.bill});
  final String name;
  final DateTime due;

  /// Null when the bank doesn't say how much.
  final double? amount;
  final String currency;
  final String? detail;
  final String? logoUrl;
  final Account? account;
  final RecurringBill? bill;

  int get days {
    final n = DateTime.now();
    return DateTime.utc(due.year, due.month, due.day).difference(DateTime.utc(n.year, n.month, n.day)).inDays;
  }

  /// Unpaid card bills and tracked bills, soonest first. Only what is due:
  /// a detected bill whose date slipped past isn't necessarily late.
  static List<UpcomingItem> from(List<Account> accounts, List<RecurringBill> bills, {int? withinDays}) {
    final items = [
      for (final a in accounts)
        if (a.accountType == 'credit_card' && a.isActive && a.card?.dueDate != null && !a.card!.paid)
          UpcomingItem(
            name: a.name,
            due: a.card!.dueDate!,
            amount: a.card!.statementRemaining ?? a.card!.minimumPayment,
            currency: a.currency,
            detail: a.card!.minimumPayment == null ? 'Card payment' : 'Card payment · minimum ${V2.money(a.card!.minimumPayment!, currency: a.currency)}',
            account: a,
          ),
      for (final b in bills)
        if (b.active && b.amount > 0) UpcomingItem(name: b.name, due: b.nextDate, amount: b.amount, currency: b.currency, detail: b.accountName, logoUrl: b.logoUrl, bill: b),
    ].where((i) => i.account != null || i.days >= 0).where((i) => withinDays == null || i.days <= withinDays).toList();
    items.sort((a, b) => a.due.compareTo(b.due));
    return items;
  }
}

String dueLabel(int days, DateTime due) => switch (days) {
      < -1 => '${-days} days late',
      -1 => '1 day late',
      0 => 'Due today',
      1 => 'Due tomorrow',
      <= 14 => 'Due in $days days',
      _ => 'Due ${DateFormat.MMMd().format(due)}',
    };

class UpcomingRow extends StatelessWidget {
  const UpcomingRow({super.key, required this.item, required this.hidden, this.onTap});
  final UpcomingItem item;
  final bool hidden;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final days = item.days;
    final color = days < 0 ? V2.red(context) : (days <= 3 ? V2.amber(context) : V2.subtle(context));
    return V2Row(
      onTap: onTap,
      child: Row(children: [
        item.account != null
            ? Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: const Color(0xFF5E5CE6), borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.credit_card, size: 20, color: Colors.white),
              )
            : V2Avatar(label: item.name, logoUrl: item.logoUrl),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
            const SizedBox(height: 2),
            Text(dueLabel(days, item.due), style: TextStyle(fontSize: 12.5, color: color, fontWeight: days <= 3 ? FontWeight.w600 : FontWeight.w400)),
          ]),
        ),
        const SizedBox(width: 8),
        Text(item.amount == null ? '—' : V2.money(item.amount!, currency: item.currency, hidden: hidden), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, fontFeatures: V2.tabular)),
      ]),
    );
  }
}

/// Card payments and repeating bills by due date, and the ones the server
/// noticed and wants a yes or no on.
class BillsScreen extends StatefulWidget {
  const BillsScreen({super.key, this.api});
  final AuditorApi? api;

  @override
  State<BillsScreen> createState() => _BillsScreenState();
}

class _BillsScreenState extends State<BillsScreen> {
  List<RecurringBill>? _bills;
  String? _error;
  final Set<String> _confirmed = {};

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
    try {
      final api = await _api();
      if (api == null) return;
      final bills = await api.recurring();
      if (mounted) setState(() { _bills = bills; _confirmed.clear(); _error = null; });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load bills. Check Tailscale and pull to retry.");
    }
  }

  Future<bool> _change(Future<void> Function(AuditorApi api) action) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final api = await _api();
      if (api == null) return false;
      await action(api);
      return true;
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e is ApiException && e.message != null ? e.message! : "Couldn't save. Check your connection and try again.")));
      return false;
    }
  }

  Future<bool> _confirm(RecurringBill b) async {
    if (!await _change((api) => api.confirmRecurring(b.id))) return false;
    if (!mounted) return true;
    setState(() => _confirmed.add(b.id));
    await Future<void>.delayed(V2ConfirmFill.duration + const Duration(milliseconds: 350));
    if (mounted) await _load();
    return true;
  }

  Future<bool> _dismiss(RecurringBill b) async {
    final ok = await _change((api) => api.dismissRecurring(b.id));
    if (ok && mounted) await _load();
    return ok;
  }

  Future<void> _add() async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      sheetAnimationStyle: v2SheetStyle(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: V2.card(context),
      builder: (_) => _AddBill(onSave: (name, amount, date) => _change((api) => api.addBill(name: name, amount: amount, nextDate: date))),
    );
    if (added == true && mounted) await _load();
  }

  Future<void> _details(RecurringBill b) async {
    final removed = await showModalBottomSheet<bool>(
      context: context,
      sheetAnimationStyle: v2SheetStyle(context),
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: V2.card(context),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              V2Avatar(label: b.name, logoUrl: b.logoUrl, size: 44),
              const SizedBox(width: 12),
              Expanded(child: Text(b.name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700))),
              Text(V2.money(b.amount, currency: b.currency, hidden: ctx.read<PrivacyProvider>().hidden), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, fontFeatures: V2.tabular)),
            ]),
            const SizedBox(height: 14),
            Text([
              'Next ${DateFormat.yMMMd().format(b.nextDate)}',
              if (b.lastDate != null && b.occurrences > 0) 'Last ${DateFormat.yMMMd().format(b.lastDate!)}',
              if (b.accountName != null) b.accountName!,
            ].join('\n'), style: TextStyle(fontSize: 14, height: 1.5, color: V2.subtle(ctx))),
            const SizedBox(height: 20),
            V2HoldButton(label: 'Stop tracking', onConfirmed: () => Navigator.pop(ctx, true)),
          ]),
        ),
      ),
    );
    if (removed == true && mounted) await _dismiss(b);
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    final accounts = context.watch<AccountsProvider>().accounts;
    final bills = _bills ?? const <RecurringBill>[];
    final upcoming = UpcomingItem.from(accounts, bills);
    final late = bills.where((b) => b.active && b.amount > 0 && !upcoming.any((u) => u.bill?.id == b.id)).toList();
    final suggested = bills.where((b) => b.suggested && b.amount > 0).toList();
    final monthly = bills.where((b) => b.active && b.amount > 0).fold<double>(0, (s, b) => s + b.amount);
    final cardsWithoutBill = accounts.where((a) => a.accountType == 'credit_card' && a.isActive && a.providerName == 'plaid' && !(a.card?.known ?? false)).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Bills'), actions: [IconButton(icon: const Icon(Icons.add), tooltip: 'Add a bill', onPressed: _add)]),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 40),
          children: [
            if (_error != null) V2Message(_error!, isError: true),
            V2Handoff(
              ready: _bills != null || _error != null,
              placeholder: const V2Skeleton(rows: 5),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (monthly > 0)
                  V2Card(
                    padding: const EdgeInsets.all(14),
                    child: Row(children: [
                      Expanded(child: Text('Tracked bills', style: TextStyle(fontSize: 14, color: V2.subtle(context)))),
                      V2AnimatedText('${V2.money(monthly, hidden: hidden)} a month', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, fontFeatures: V2.tabular)),
                    ]),
                  ),
                const V2Section('Coming up'),
                if (upcoming.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text('Nothing due. Add a bill with +, or open a transaction and tap “Repeats monthly”.', style: TextStyle(fontSize: 14, color: V2.subtle(context))),
                  )
                else
                  V2Group(children: [
                    for (final u in upcoming)
                      UpcomingRow(
                        item: u,
                        hidden: hidden,
                        onTap: () => u.account != null ? Navigator.push(context, MaterialPageRoute(builder: (_) => V2AccountScreen(account: u.account!))) : _details(u.bill!),
                      ),
                  ]),
                if (late.isNotEmpty) ...[
                  const V2Section('Not seen when expected'),
                  V2Group(children: [
                    for (final b in late)
                      V2Row(
                        onTap: () => _details(b),
                        child: Row(children: [
                          V2Avatar(label: b.name, logoUrl: b.logoUrl),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(b.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                              Text('Expected ${DateFormat.MMMd().format(b.nextDate)}', style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
                            ]),
                          ),
                          Text(V2.money(b.amount, currency: b.currency, hidden: hidden), style: const TextStyle(fontSize: 15, fontFeatures: V2.tabular)),
                        ]),
                      ),
                  ]),
                ],
                if (suggested.isNotEmpty) ...[
                  const V2Section('Do these repeat?'),
                  for (final b in suggested)
                    Padding(
                      key: ValueKey(b.id),
                      padding: const EdgeInsets.only(bottom: 10),
                      child: V2ConfirmFill(
                        show: _confirmed.contains(b.id),
                        label: 'Tracking',
                        child: V2Card(
                          padding: const EdgeInsets.all(14),
                          child: Column(children: [
                            Row(children: [
                              V2Avatar(label: b.name, logoUrl: b.logoUrl),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(b.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                                  Text('Seen ${b.occurrences} times', style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
                                ]),
                              ),
                              Text('about ${V2.money(b.amount, currency: b.currency, hidden: hidden)}', style: const TextStyle(fontSize: 15, fontFeatures: V2.tabular)),
                            ]),
                            const SizedBox(height: 12),
                            Row(children: [
                              Expanded(child: V2ProgressButton(label: 'No', outlined: true, onPressed: () => _dismiss(b))),
                              const SizedBox(width: 10),
                              Expanded(child: V2ProgressButton(label: 'Yes, track it', doneLabel: 'Tracking', onPressed: () => _confirm(b))),
                            ]),
                          ]),
                        ),
                      ),
                    ),
                ],
                if (cardsWithoutBill.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 18, 4, 0),
                    child: Text(
                      'No due date for ${cardsWithoutBill.map((a) => a.name).join(', ')}. To add ${cardsWithoutBill.length == 1 ? 'it' : 'them'}, open Settings › Bank sync, pick that connection and tap Share more data.',
                      style: TextStyle(fontSize: 12.5, color: V2.subtle(context)),
                    ),
                  ),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddBill extends StatefulWidget {
  const _AddBill({required this.onSave});
  final Future<bool> Function(String name, double amount, DateTime next) onSave;

  @override
  State<_AddBill> createState() => _AddBillState();
}

class _AddBillState extends State<_AddBill> {
  final _name = TextEditingController();
  final _amount = TextEditingController();
  DateTime _next = DateTime.now().add(const Duration(days: 1));
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<bool> _save() async {
    final amount = double.tryParse(_amount.text.replaceAll(',', '').trim());
    if (_name.text.trim().isEmpty || amount == null || amount <= 0) {
      setState(() => _problem = 'Enter a name and an amount.');
      return false;
    }
    setState(() => _problem = null);
    final ok = await widget.onSave(_name.text.trim(), amount, _next);
    if (ok && mounted) Navigator.pop(context, true);
    return ok;
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Add a monthly bill', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 16),
          TextField(controller: _name, autofocus: true, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Name', hintText: 'Rent, phone, gym…', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount', prefixText: '\$ ', border: OutlineInputBorder()),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Next due'),
            trailing: Text(DateFormat.yMMMd().format(_next), style: TextStyle(fontSize: 15, color: V2.accent(context))),
            onTap: () async {
              final picked = await showDatePicker(context: context, initialDate: _next, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 62)));
              if (picked != null) setState(() => _next = picked);
            },
          ),
          if (_problem != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_problem!, style: TextStyle(color: V2.red(context)))),
          V2ProgressButton(label: 'Add bill', doneLabel: 'Added', onPressed: _save),
        ]),
      );
}

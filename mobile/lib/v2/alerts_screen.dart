import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../providers/accounts_provider.dart';
import '../screens/amazon_screen.dart';
import '../screens/manage/bank_sync_screen.dart';
import '../services/native_bridge.dart';
import '../services/push_service.dart';
import 'account_screen.dart';
import 'api.dart';
import 'api_access.dart';
import 'bills_screen.dart';
import 'transaction_sheet.dart';
import 'ui.dart';

/// Opens what an alert, or the notification for one, is about.
Future<void> openAlertTarget(BuildContext context, Map<String, String> data, AuditorApi api) async {
  Future<void> push(Widget screen) => Navigator.push(context, MaterialPageRoute(builder: (_) => screen));

  if (data['transaction_id'] case final id?) {
    try {
      final t = await api.transaction(id);
      if (context.mounted) await showTransactionSheet(context, t);
      return;
    } catch (_) {
      // It may have been replaced since; its account still helps.
    }
    if (!context.mounted) return;
  }
  final account = context.read<AccountsProvider>().accounts.where((a) => a.id == data['account_id']).firstOrNull;
  if (account != null) return push(V2AccountScreen(account: account));
  if (data['recurring_transaction_id'] != null) return push(const BillsScreen());
  return switch (data['destination']) {
    'amazon' => push(const AmazonScreen()),
    'bank_sync' => push(const BankSyncScreen()),
    // A notification that doesn't say what it's about.
    _ => data.containsKey('alert_id') ? push(const AlertsScreen()) : Future.value(),
  };
}

(IconData, Color) _look(BuildContext context, String kind) => switch (kind) {
      'large_charge' => (Icons.shopping_bag_outlined, V2.accent(context)),
      'payment_due' => (Icons.event, V2.amber(context)),
      'refund_missing' => (Icons.receipt_long_outlined, V2.red(context)),
      'connection_broken' => (Icons.link_off, V2.red(context)),
      'low_balance' => (Icons.trending_down, V2.amber(context)),
      _ => (Icons.notifications_none, V2.subtle(context)),
    };

class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key, this.api});
  final AuditorApi? api;

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> with ApiAccess {
  AlertInbox? _inbox;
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
      final client = await api();
      if (client == null) return;
      final inbox = await client.alerts();
      if (!mounted) return;
      setState(() {
        _inbox = inbox;
        _error = null;
      });
      // Seen now. The dots stay until the next visit, so you can tell which are new.
      if (inbox.unread > 0) await client.readAlerts();
      await NativeBridge.instance.setBadge(0);
    } catch (_) {
      if (mounted && _inbox == null) setState(() => _error = "Couldn't load alerts. Check Tailscale and pull to retry.");
    }
  }

  Future<void> _open(AlertItem alert) async {
    final client = await api();
    if (client != null && mounted) await openAlertTarget(context, alert.data, client);
  }

  @override
  Widget build(BuildContext context) {
    final alerts = _inbox?.alerts ?? const <AlertItem>[];
    final days = <DateTime, List<AlertItem>>{};
    for (final a in alerts) {
      days.putIfAbsent(DateTime(a.createdAt.year, a.createdAt.month, a.createdAt.day), () => []).add(a);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Alerts'), actions: [
        IconButton(
          icon: const Icon(Icons.tune),
          tooltip: 'Choose alerts',
          onPressed: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => AlertSettingsScreen(api: widget.api)));
            if (mounted) await _load();
          },
        ),
      ]),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 40),
          children: [
            if (_error != null) V2Message(_error!, isError: true),
            V2Handoff(
              ready: _inbox != null || _error != null,
              placeholder: const V2Skeleton(rows: 5),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_inbox != null && alerts.isEmpty) const V2Message('Nothing yet. Big charges, bills coming due, missing refunds and connections that stop working will show up here.'),
                for (final e in days.entries) ...[
                  V2DayHeader(e.key),
                  V2Group(children: [for (final a in e.value) _AlertRow(alert: a, onTap: a.data.isEmpty ? null : () => _open(a))]),
                ],
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

class _AlertRow extends StatelessWidget {
  const _AlertRow({required this.alert, this.onTap});
  final AlertItem alert;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = _look(context, alert.kind);
    return V2Row(
      onTap: onTap,
      child: Row(children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(10)),
          child: Icon(icon, size: 20, color: color),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(alert.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: alert.read ? FontWeight.w500 : FontWeight.w700)),
            if (alert.body.isNotEmpty) Text(alert.body, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: V2.subtle(context))),
          ]),
        ),
        const SizedBox(width: 8),
        Text(DateFormat.jm().format(alert.createdAt), style: TextStyle(fontSize: 12, color: V2.subtle(context))),
        if (!alert.read)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Semantics(label: 'New', child: Container(width: 8, height: 8, decoration: BoxDecoration(color: V2.accent(context), shape: BoxShape.circle))),
          ),
      ]),
    );
  }
}

/// Which alerts to raise, over what amounts, and whether they reach this phone.
class AlertSettingsScreen extends StatefulWidget {
  const AlertSettingsScreen({super.key, this.api, this.push});
  final AuditorApi? api;
  final PushService? push;

  @override
  State<AlertSettingsScreen> createState() => _AlertSettingsScreenState();
}

class _AlertSettingsScreenState extends State<AlertSettingsScreen> with ApiAccess {
  Map<String, dynamic>? _settings;
  bool _pushReady = false;
  bool _pushOn = false;
  bool _pushBusy = false;
  String? _error;

  PushService get _push => widget.push ?? PushService.instance;

  @override
  AuditorApi? get givenApi => widget.api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final inbox = await (await api())?.alerts();
      final on = await _push.isOn();
      if (!mounted || inbox == null) return;
      setState(() {
        _settings = Map.of(inbox.settings);
        _pushReady = inbox.pushReady;
        _pushOn = on && inbox.pushRegistered;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load alert settings. Check Tailscale and try again.");
    }
  }

  Future<void> _set(String key, dynamic value) async {
    final before = _settings![key];
    setState(() => _settings![key] = value);
    if (!await change((api) => api.updateAlertSettings({key: value})) && mounted) setState(() => _settings![key] = before);
  }

  Future<void> _setPush(bool on) async {
    setState(() {
      _pushBusy = true;
      _pushOn = on;
    });
    var ok = false;
    try {
      final client = await api();
      if (client != null) {
        if (on) {
          ok = await _push.enable(client);
        } else {
          await _push.disable(client);
          ok = true;
        }
      }
    } on PlatformException catch (e) {
      if (mounted) say(e.message ?? "Couldn't turn on notifications.");
    } catch (e) {
      if (mounted) say(e is ApiException && e.message != null ? e.message! : "Couldn't reach the server. Try again.");
    }
    if (mounted) {
      setState(() {
        _pushBusy = false;
        if (!ok) _pushOn = !on;
      });
    }
  }

  Future<void> _editAmount(String key, String title) async {
    final text = TextEditingController(text: '${_settings![key]}');
    final value = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: text,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(prefixText: '\$ '),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, int.tryParse(text.text)), child: const Text('Save')),
        ],
      ),
    );
    if (value != null && value > 0) await _set(key, value);
  }

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    Widget toggle(String key, String title, String detail) => V2SwitchTile(
          title: Text(title),
          subtitle: Text(detail, style: TextStyle(color: V2.subtle(context))),
          value: s![key] == true,
          onChanged: (v) => _set(key, v),
        );
    Widget amount(String key, String title) => V2Row(
          onTap: () => _editAmount(key, title),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontSize: 15.5))),
            Text(V2.money((s![key] as num).toDouble(), decimals: 0), style: TextStyle(fontSize: 15.5, color: V2.accent(context), fontFeatures: V2.tabular)),
          ]),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Alert settings')),
      body: ListView(padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 40), children: [
        if (_error != null) V2Message(_error!, isError: true),
        if (s == null)
          if (_error == null) const V2Skeleton(rows: 5) else const SizedBox()
        else ...[
          const V2Section('This iPhone'),
          V2Group(indent: V2Group.plain, children: [
            V2SwitchTile(
              title: const Text('Send notifications'),
              subtitle: Text(
                _pushReady ? 'Even when the app is closed' : 'Not set up yet: the server needs an Apple push key. Alerts still collect in the app.',
                style: TextStyle(color: V2.subtle(context)),
              ),
              value: _pushOn,
              onChanged: _pushBusy || (!_pushReady && !_pushOn) ? null : _setPush,
            ),
            toggle('show_details', 'Show amounts and names', 'Off: a notification only says something needs a look'),
          ]),
          const V2Section('Tell me about'),
          V2Group(indent: V2Group.plain, children: [
            toggle('large_charge', 'Big charges', 'On any card or account'),
            if (s['large_charge'] == true) amount('large_charge_over', 'At or over'),
            toggle('payment_due', 'Bills coming due', 'Cards a few days ahead, and anything late'),
            toggle('low_balance', 'Low balances', 'When a bank account drops through the line'),
            if (s['low_balance'] == true) amount('low_balance_under', 'Under'),
            toggle('refund_missing', 'Missing Amazon refunds', 'Refunded by Amazon but not on your card'),
            toggle('connection_broken', 'Connections that stop', 'A bank or Amazon needs you to sign in again'),
          ]),
        ],
      ]),
    );
  }
}

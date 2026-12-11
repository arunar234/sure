import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../providers/accounts_provider.dart';
import '../../providers/auth_provider.dart';
import '../../services/api_config.dart';
import '../../services/bank_connections_service.dart';
import '../../services/bank_sync_service.dart';
import '../../v2/ui.dart';

String scheduleLabel(int? minutes) => switch (minutes) {
      null => 'Nightly only',
      < 60 => 'Every $minutes min',
      60 => 'Every hour',
      _ => 'Every ${minutes ~/ 60} hours',
    };

String _ago(DateTime? t) {
  if (t == null) return 'never';
  final m = DateTime.now().difference(t).inMinutes;
  if (m < 1) return 'just now';
  if (m < 60) return '$m min ago';
  if (m < 1440) return '${m ~/ 60} h ago';
  return DateFormat.MMMd().add_jm().format(t);
}

/// Settings › Bank sync: every bank connection with its status and schedule,
/// and syncing everything now.
class BankSyncScreen extends StatefulWidget {
  const BankSyncScreen({super.key, this.service, this.accessTokenLoader});
  final BankConnectionsService? service;
  final Future<String?> Function()? accessTokenLoader;

  @override
  State<BankSyncScreen> createState() => _BankSyncScreenState();
}

class _BankSyncScreenState extends State<BankSyncScreen> {
  late final BankConnectionsService _service = widget.service ?? BankConnectionsService();
  List<BankConnection>? _connections;
  String? _error;
  bool _syncingAll = false;

  Future<String?> _token() => (widget.accessTokenLoader ?? context.read<AuthProvider>().getValidAccessToken)();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final token = await _token();
      if (token == null) return;
      final list = await _service.list(accessToken: token);
      if (mounted) setState(() { _connections = list; _error = null; });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load connections. Check Tailscale and pull to retry.");
    }
  }

  Future<void> _syncAll() async {
    final token = await _token();
    if (token == null || !mounted) return;
    AccountsProvider? accounts;
    try {
      accounts = context.read<AccountsProvider>();
    } on ProviderNotFoundException {
      accounts = null;
    }
    setState(() => _syncingAll = true);
    final ok = await BankSyncService().syncAndWait(accessToken: token);
    if (!mounted) return;
    setState(() => _syncingAll = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? 'All accounts are up to date.' : "The sync didn't finish. Check each connection below.")));
    await accounts?.fetchAccounts(accessToken: token, forceSync: true);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final list = _connections;
    return Scaffold(
      appBar: AppBar(title: const Text('Bank sync')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(V2.pad),
          children: [
            V2Card(
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Sync everything now', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text('Pulls every connection and recalculates balances. The app also does this when you open it.',
                        style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                  ]),
                ),
                const SizedBox(width: 10),
                _syncingAll
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                    : FilledButton(onPressed: _syncAll, child: const Text('Sync')),
              ]),
            ),
            const V2Section('Connections'),
            if (_error != null) V2Message(_error!, isError: true),
            if (list == null && _error == null) const V2Message('Loading…'),
            if (list != null && list.isEmpty) const V2Message('No bank connections. Link a bank from the web app.'),
            if (list != null && list.isNotEmpty)
              V2Group(children: [
                for (final c in list)
                  InkWell(
                    onTap: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => BankConnectionScreen(connection: c, service: _service, accessTokenLoader: widget.accessTokenLoader)));
                      _load();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                      child: Row(children: [
                        V2Avatar(label: c.institution),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(c.institution, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                            Text(c.syncing ? 'Syncing…' : '${scheduleLabel(c.intervalMinutes)} · synced ${_ago(c.lastSyncedAt)}',
                                style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
                          ]),
                        ),
                        Icon(c.hasError ? Icons.error_outline : Icons.check_circle_outline, size: 20, color: c.hasError ? V2.red(context) : V2.green(context)),
                        const SizedBox(width: 4),
                        Icon(Icons.chevron_right, size: 18, color: V2.subtle(context)),
                      ]),
                    ),
                  ),
              ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
              child: Text('Each sync imports what Plaid has collected from your bank, and Plaid is asked to re-check the bank about once an hour. Investment holdings (share counts) update about once a day, when the brokerage sends them to Plaid.',
                  style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
            ),
          ],
        ),
      ),
    );
  }
}

/// One connection: status, accounts, how often it syncs, sync now, reconnect.
class BankConnectionScreen extends StatefulWidget {
  const BankConnectionScreen({super.key, required this.connection, this.service, this.accessTokenLoader});
  final BankConnection connection;
  final BankConnectionsService? service;
  final Future<String?> Function()? accessTokenLoader;

  @override
  State<BankConnectionScreen> createState() => _BankConnectionScreenState();
}

class _BankConnectionScreenState extends State<BankConnectionScreen> {
  late final BankConnectionsService _service = widget.service ?? BankConnectionsService();
  late BankConnection _c = widget.connection;
  bool _busy = false;

  Future<String?> _token() => (widget.accessTokenLoader ?? context.read<AuthProvider>().getValidAccessToken)();

  Future<void> _run(Future<BankConnection> Function(String token) action, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final token = await _token();
      if (token == null) return;
      final updated = await action(token);
      if (mounted) setState(() => _c = updated);
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text("Couldn't do that. Check your connection and try again.")));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final options = <int?>[null, ...c.intervalOptions];
    return Scaffold(
      appBar: AppBar(title: Text(c.institution), actions: [
        if (_busy) const Padding(padding: EdgeInsets.all(16), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
      ]),
      body: ListView(
        padding: const EdgeInsets.all(V2.pad),
        children: [
          V2Card(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Icon(c.hasError ? Icons.error_outline : Icons.check_circle, color: c.hasError ? V2.red(context) : V2.green(context)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.hasError ? (c.requiresUpdate ? 'Needs you to sign in to the bank again' : 'Last sync failed') : 'Connected',
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                  Text(c.syncing ? 'Syncing now…' : '${c.summary} · last synced ${_ago(c.lastSyncedAt)}', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                  if (c.errorMessage != null && !c.requiresUpdate) Text(c.errorMessage!, style: TextStyle(fontSize: 13, color: V2.red(context))),
                ]),
              ),
            ]),
          ),
          if (c.requiresUpdate) ...[
            const SizedBox(height: 10),
            FilledButton.icon(
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('Reconnect in the web app'),
              onPressed: () => launchUrl(Uri.parse('${ApiConfig.baseUrl}/accounts'), mode: LaunchMode.externalApplication),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text("Plaid's sign-in runs in Safari. Open Accounts there and choose Update on this connection.", style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
            ),
          ],
          if (c.missingDataProducts.isNotEmpty && c.providerType == 'PlaidItem') ...[
            const SizedBox(height: 12),
            V2Card(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('More data available', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text('${c.institution} can also share ${c.missingDataProducts.map(_productLabel).join(' and ')}. Plaid asks for your OK once, in its sign-in screen.',
                    style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                const SizedBox(height: 10),
                FilledButton.icon(
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('Share more data'),
                  onPressed: () => launchUrl(Uri.parse('${ApiConfig.baseUrl}/plaid_items/${c.id}/edit'), mode: LaunchMode.externalApplication),
                ),
              ]),
            ),
          ],
          const SizedBox(height: 12),
          V2Card(
            onTap: _busy || c.syncing ? null : () => _run((t) => _service.syncNow(accessToken: t, connection: c), 'Syncing ${c.institution}. Balances update in a minute or two.'),
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              const Expanded(child: Text('Sync now', style: TextStyle(fontSize: 15.5))),
              Icon(Icons.sync, color: V2.accent(context)),
            ]),
          ),
          if (c.schedulable) ...[
            const V2Section('Sync schedule'),
            V2Group(children: [
              for (final m in options)
                InkWell(
                  onTap: _busy || m == c.intervalMinutes
                      ? null
                      : () => _run((t) => _service.setSchedule(accessToken: t, connection: c, minutes: m), 'Now syncing ${scheduleLabel(m).toLowerCase()}.'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    child: Row(children: [
                      Expanded(child: Text(scheduleLabel(m), style: const TextStyle(fontSize: 15.5))),
                      if (m == c.intervalMinutes) Icon(Icons.check, color: V2.accent(context)),
                    ]),
                  ),
                ),
            ]),
            if (c.intervalMinutes != null && c.nextRunAt != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                child: Text('Next sync ${DateFormat.jm().format(c.nextRunAt!)}.', style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
              ),
          ],
          const V2Section('Details'),
          V2Group(children: [
            _detail(context, 'Provider', c.provider == 'plaid' ? 'Plaid' : c.provider),
            _detail(context, 'Accounts linked', '${c.linkedCount} of ${c.totalCount}'),
          ]),
        ],
      ),
    );
  }

  static String _productLabel(String p) => switch (p) {
        'liabilities' => 'credit card and loan details (statement balance, due date, minimum payment, APR)',
        'investments' => 'investment holdings and trades',
        'transactions' => 'transactions',
        _ => p,
      };

  Widget _detail(BuildContext context, String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [Expanded(child: Text(label)), Text(value, style: TextStyle(color: V2.subtle(context)))]),
      );
}

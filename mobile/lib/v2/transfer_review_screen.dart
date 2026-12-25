import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../providers/privacy_provider.dart';
import '../utils/money_masker.dart';
import 'api.dart';
import 'ui.dart';

/// Pairs the server matched as money moving between your own accounts. A
/// confirmed pair shows as one transfer and stops counting as spending or
/// income; a rejected one isn't suggested again.
class TransferReviewScreen extends StatefulWidget {
  const TransferReviewScreen({super.key, this.api});
  final AuditorApi? api;

  @override
  State<TransferReviewScreen> createState() => _TransferReviewScreenState();
}

class _TransferReviewScreenState extends State<TransferReviewScreen> {
  List<PendingTransfer>? _items;
  final Set<String> _busy = {};
  final Set<String> _confirmed = {};
  String? _error;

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
      final page = await api.pendingTransfers();
      if (mounted) setState(() { _items = page.items; _error = null; });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load. Check Tailscale and pull to retry.");
    }
  }

  Future<bool> _decide(PendingTransfer t, bool confirm) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy.add(t.id));
    try {
      final api = await _api();
      if (api == null) return false;
      await api.decideTransfer(t.id, confirm: confirm);
      if (confirm && mounted) {
        setState(() => _confirmed.add(t.id));
        await Future<void>.delayed(V2ConfirmFill.duration + const Duration(milliseconds: 350));
      }
      if (mounted) setState(() => _items!.removeWhere((x) => x.id == t.id));
      return true;
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text("Couldn't save. Check your connection and try again.")));
      return false;
    } finally {
      if (mounted) setState(() => _busy.remove(t.id));
    }
  }

  /// Confirms every pair listed, stopping at the first that fails.
  Future<bool> _confirmAll() async {
    final messenger = ScaffoldMessenger.of(context);
    final api = await _api();
    if (api == null) return false;
    for (final t in [..._items!]) {
      try {
        await api.decideTransfer(t.id, confirm: true);
      } catch (_) {
        messenger.showSnackBar(const SnackBar(content: Text("Couldn't confirm them all. The ones left are still listed.")));
        return false;
      }
      if (!mounted) return false;
      setState(() => _items!.removeWhere((x) => x.id == t.id));
    }
    await _load(); // the server lists 100 at a time
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('Transfers to confirm')),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(V2.pad),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Text('These look like money moving between your own accounts. Confirm to show each pair as one transfer, left out of spending and income.',
                  style: TextStyle(fontSize: 13, color: V2.subtle(context))),
            ),
            if (_error != null) V2Message(_error!, isError: true),
            if (items == null && _error == null) const V2Skeleton(rows: 3),
            if (items != null && items.isEmpty) const V2Message('All caught up.'),
            if (items != null && items.length > 2)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: V2ProgressButton(label: 'Confirm all ${items.length}', outlined: true, onPressed: _confirmAll),
              ),
            if (items != null)
              for (final (i, t) in items.indexed)
                Padding(
                  key: ValueKey(t.id),
                  padding: const EdgeInsets.only(bottom: 10),
                  child: V2FadeIn(
                    delay: Duration(milliseconds: 30 * i.clamp(0, 10)),
                    child: V2ConfirmFill(show: _confirmed.contains(t.id), child: V2Card(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(
                            child: Text('${t.fromAccount} → ${t.toAccount}', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                          ),
                          Text(MoneyMasker.mask(t.amount, hidden: hidden), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, fontFeatures: V2.tabular)),
                        ]),
                        const SizedBox(height: 4),
                        Text('${DateFormat.yMMMd().format(t.date)} · ${t.fromName}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
                        const SizedBox(height: 10),
                        IgnorePointer(
                            // Either answer locks both buttons while it saves.
                            ignoring: _busy.contains(t.id),
                            child: Row(children: [
                                Expanded(child: V2ProgressButton(label: 'Not a transfer', outlined: true, onPressed: () => _decide(t, false))),
                                const SizedBox(width: 10),
                                Expanded(child: V2ProgressButton(label: 'Confirm', doneLabel: 'Confirmed', onPressed: () => _decide(t, true))),
                              ])),
                      ]),
                    )),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

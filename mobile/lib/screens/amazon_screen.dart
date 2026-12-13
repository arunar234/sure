import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../providers/auth_provider.dart';
import '../providers/privacy_provider.dart';
import '../services/amazon_service.dart';
import '../theme/sure_colors.dart';
import '../theme/sure_spacing.dart';
import '../theme/sure_tokens.dart';
import '../utils/money_masker.dart';
import '../widgets/sure_button.dart';
import '../widgets/sure_card.dart';
import '../widgets/sure_chip.dart';

/// Amazon refund reconciliation, matching the web Amazon page: money at risk,
/// returns grouped by bucket, and a native Amazon browser (iOS) that syncs
/// Your Payments / Orders / gift card pages to the server.
class AmazonScreen extends StatefulWidget {
  const AmazonScreen({super.key, this.service, this.accessTokenLoader, this.initialData});

  /// Injected for tests and previews.
  final AmazonService? service;
  final Future<String?> Function()? accessTokenLoader;
  final AmazonReconciliation? initialData;

  @override
  State<AmazonScreen> createState() => _AmazonScreenState();
}

class _AmazonScreenState extends State<AmazonScreen> {
  late final AmazonService _service = widget.service ?? AmazonService();
  AmazonReconciliation? _data;
  String? _error;
  bool _loading = false;
  bool _includeStoreCard = true;
  String? _bucket;
  /// null: refunds when money is at risk (or nothing's ordered yet), else orders.
  String? _view;
  String _orderFilter = 'all';
  bool _askedServerSync = false;

  @override
  void initState() {
    super.initState();
    _data = widget.initialData;
    if (_data == null) WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<String?> _token() {
    final loader = widget.accessTokenLoader;
    if (loader != null) return loader();
    return context.read<AuthProvider>().getValidAccessToken();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final token = await _token();
      if (token == null) throw AmazonApiException('unauthorized', unauthorized: true);
      final data = await _service.fetch(accessToken: token, includeStoreCard: _includeStoreCard);
      if (!mounted) return;
      setState(() => _data = data);
      if (!_askedServerSync && data.autoSyncEnabled) {
        _askedServerSync = true;
        _syncOnServer(token);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e is AmazonApiException ? e.message : "Couldn't reach Auditor. Check Tailscale and pull to retry.");
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Opening the tab asks the server for anything new, then shows it.
  Future<void> _syncOnServer(String token) async {
    try {
      await _service.syncNow(accessToken: token);
      await Future<void>.delayed(const Duration(seconds: 12));
      if (mounted) await _load();
    } catch (_) {}
  }

  Future<void> _openAmazon() async {
    await AmazonSyncChannel.open(tokenLoader: _token);
    if (mounted) await _load();
  }

  Future<void> _reparse() async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final token = await _token();
    if (token == null) return;
    setState(() => _loading = true);
    try {
      await _service.reparse(accessToken: token);
      messenger.showSnackBar(SnackBar(content: Text(l.amazonReparseDone)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.toString())));
    }
    await _load();
  }

  String _selectedBucket(AmazonReconciliation data) {
    if (_bucket != null) return _bucket!;
    final first = data.buckets.where((b) => b.count > 0);
    return first.isNotEmpty ? first.first.key : (data.buckets.isNotEmpty ? data.buckets.first.key : '');
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final data = _data;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.amazonTitle),
        actions: [
          if (data != null && data.accountNames.isNotEmpty)
            PopupMenuButton<String>(
              onSelected: (_) => _reparse(),
              itemBuilder: (_) => [PopupMenuItem(value: 'reparse', child: Text(l.amazonReparse))],
            ),
        ],
      ),
      floatingActionButton: AmazonSyncChannel.isSupported
          ? FloatingActionButton.extended(
              onPressed: _openAmazon,
              icon: const Icon(Icons.sync),
              label: Text(l.amazonSync),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: _load,
        child: _body(context, data),
      ),
    );
  }

  Widget _body(BuildContext context, AmazonReconciliation? data) {
    final l = AppLocalizations.of(context);
    final palette = SureColors.of(context).palette;
    final hidden = context.watch<PrivacyProvider>().hidden;
    final money = NumberFormat.simpleCurrency(name: data?.currency ?? 'USD');
    String fmt(double? v) => v == null ? '—' : MoneyMasker.mask(money.format(v), hidden: hidden);

    final children = <Widget>[];
    if (_loading && data == null) {
      children.add(const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())));
    }
    if (_error != null) {
      children.add(SureCard(
        child: Row(children: [
          Icon(Icons.cloud_off, color: palette.destructive),
          const SizedBox(width: SureSpacing.lg),
          Expanded(child: Text(_error!, style: TextStyle(color: palette.textPrimary))),
        ]),
      ));
    }

    if (data != null && data.accountNames.isEmpty) {
      children.add(SureCard(
        child: Column(children: [
          Icon(Icons.inventory_2_outlined, size: 40, color: palette.textSecondary),
          const SizedBox(height: SureSpacing.lg),
          Text(l.amazonEmptyTitle, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: SureSpacing.md),
          Text(l.amazonEmptyMessage, textAlign: TextAlign.center, style: TextStyle(color: palette.textSecondary)),
          if (AmazonSyncChannel.isSupported) ...[
            const SizedBox(height: SureSpacing.xl),
            SureButton(label: l.amazonSync, onPressed: _openAmazon),
          ],
        ]),
      ));
    } else if (data != null) {
      final bucket = _selectedBucket(data);
      final info = data.buckets.where((b) => b.key == bucket).firstOrNull;
      final rows = data.rowsIn(bucket);
      final risky = data.moneyAtRisk > 0;

      children.addAll([
        _AutoSyncLine(data: data, onFix: AmazonSyncChannel.isSupported ? _openAmazon : null),
        const SizedBox(height: SureSpacing.md),
      ]);
      final view = _view ?? (data.moneyAtRisk > 0 || data.recentOrders.isEmpty ? 'refunds' : 'orders');
      children.addAll([
        Row(children: [
          for (final v in const [('orders', 'Orders'), ('refunds', 'Returns & refunds')])
            Padding(
              padding: const EdgeInsets.only(right: SureSpacing.md),
              child: SureChip(label: v.$2, selected: view == v.$1, onSelected: (_) => setState(() => _view = v.$1)),
            ),
        ]),
        const SizedBox(height: SureSpacing.lg),
      ]);
      if (view == 'orders') {
        children.addAll(_ordersSection(context, data, fmt));
      } else {
        children.addAll([
        Text(l.amazonSubtitle, style: TextStyle(color: palette.textSecondary, fontSize: 13)),
        const SizedBox(height: SureSpacing.lg),
        SureCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.amazonMoneyAtRisk, style: TextStyle(color: palette.textSecondary, fontSize: 13)),
            const SizedBox(height: SureSpacing.xs),
            Text(fmt(data.moneyAtRisk),
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: SureTokens.weightMedium,
                  color: risky ? palette.destructive : palette.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                )),
            const SizedBox(height: SureSpacing.xs),
            Text(l.amazonAtRiskCount(data.atRiskCount), style: TextStyle(color: palette.textSecondary, fontSize: 13)),
            if (data.notShippedTotal > 0) ...[
              const SizedBox(height: SureSpacing.xs),
              Row(children: [
                Icon(Icons.inventory_2_outlined, size: 16, color: palette.warning),
                const SizedBox(width: SureSpacing.xs),
                Expanded(
                  child: Text(l.amazonNotShippedTotal(fmt(data.notShippedTotal)),
                      style: TextStyle(color: palette.warning, fontSize: 13)),
                ),
              ]),
            ],
          ]),
        ),
        const SizedBox(height: SureSpacing.lg),
        SureCard(
          padding: const EdgeInsets.symmetric(horizontal: SureSpacing.xl, vertical: SureSpacing.sm),
          child: Row(children: [
            Expanded(child: Text(l.amazonIncludeStoreCard)),
            Switch.adaptive(
              value: _includeStoreCard,
              onChanged: (v) {
                setState(() => _includeStoreCard = v);
                _load();
              },
            ),
          ]),
        ),
        const SizedBox(height: SureSpacing.lg),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final b in data.buckets)
              Padding(
                padding: const EdgeInsets.only(right: SureSpacing.md),
                child: SureChip(
                  label: '${b.label} (${b.count})',
                  selected: b.key == bucket,
                  onSelected: (_) => setState(() => _bucket = b.key),
                ),
              ),
          ]),
        ),
        const SizedBox(height: SureSpacing.lg),
        if (info != null) ...[
          Text(info.title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: SureSpacing.xs),
          Text(info.description, style: TextStyle(color: palette.textSecondary, fontSize: 12)),
          const SizedBox(height: SureSpacing.md),
        ],
        if (rows.isEmpty)
          SureCard(child: Text(l.amazonNothingHere, style: TextStyle(color: palette.textSecondary)))
        else
          SureCard(
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) Divider(height: 1, color: palette.borderSubdued),
                _RowTile(row: rows[i], fmt: fmt, showAccount: data.accountNames.length > 1, atRisk: info?.atRisk ?? false),
              ],
            ]),
          ),
        if (data.recentCaptures.isNotEmpty) ...[
          const SizedBox(height: SureSpacing.xxxl),
          Text(l.amazonSyncLog, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: SureSpacing.md),
          for (final c in data.recentCaptures.take(10))
            Padding(
              padding: const EdgeInsets.only(bottom: SureSpacing.xs),
              child: Text(
                '${c.createdAt == null ? '' : '${DateFormat.MMMd().add_jm().format(c.createdAt!)} · '}'
                '${l.amazonSyncLogLine(c.account, _kindLabel(c.kind), c.found, c.added)}'
                '${c.error == null ? '' : ' · ${c.error}'}',
                style: TextStyle(
                  fontSize: 12,
                  fontFamily: SureTokens.fontMono,
                  color: c.error == null ? palette.textSecondary : palette.destructive,
                ),
              ),
            ),
        ],
      ]);
      }
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(SureSpacing.xl, SureSpacing.lg, SureSpacing.xl, 96),
      children: children,
    );
  }

  List<Widget> _ordersSection(BuildContext context, AmazonReconciliation data, String Function(double?) fmt) {
    final palette = SureColors.of(context).palette;
    final orders = data.recentOrders.where((o) => switch (_orderFilter) {
          'whole_foods' => o.wholeFoods,
          'amazon' => !o.wholeFoods,
          _ => true,
        }).toList();
    final now = DateTime.now();
    final thisMonth = data.recentOrders.where((o) => o.orderedOn != null && o.orderedOn!.year == now.year && o.orderedOn!.month == now.month && !o.cancelled);
    double sum(Iterable<AmazonOrderSummary> list) => list.fold(0.0, (t, o) => t + (o.total ?? 0));

    return [
      SureCard(
        child: Row(children: [
          Expanded(child: _Stat(label: 'Amazon this month', value: fmt(sum(thisMonth.where((o) => !o.wholeFoods))))),
          Expanded(child: _Stat(label: 'Whole Foods this month', value: fmt(sum(thisMonth.where((o) => o.wholeFoods))))),
        ]),
      ),
      const SizedBox(height: SureSpacing.lg),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final f in const [('all', 'All'), ('amazon', 'Amazon'), ('whole_foods', 'Whole Foods')])
            Padding(
              padding: const EdgeInsets.only(right: SureSpacing.md),
              child: SureChip(label: f.$2, selected: _orderFilter == f.$1, onSelected: (_) => setState(() => _orderFilter = f.$1)),
            ),
        ]),
      ),
      const SizedBox(height: SureSpacing.lg),
      if (orders.isEmpty)
        SureCard(child: Text('No orders yet. Sync Amazon once and new ones show up here.', style: TextStyle(color: palette.textSecondary)))
      else
        SureCard(
          padding: EdgeInsets.zero,
          child: Column(children: [
            for (var i = 0; i < orders.length; i++) ...[
              if (i > 0) Divider(height: 1, color: palette.borderSubdued),
              _OrderTile(order: orders[i], fmt: fmt, showAccount: data.accountNames.length > 1),
            ],
          ]),
        ),
    ];
  }

  static String _kindLabel(String kind) =>
      const {'payments': 'Your Payments', 'orders': 'Orders', 'gift_card': 'Gift card'}[kind] ?? kind;
}

class _RowTile extends StatelessWidget {
  const _RowTile({required this.row, required this.fmt, required this.showAccount, required this.atRisk});

  final AmazonRow row;
  final String Function(double?) fmt;
  final bool showAccount;
  final bool atRisk;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final palette = SureColors.of(context).palette;
    final date = DateFormat.yMMMd();
    final meta = [
      if (row.refundedOn != null) l.amazonRefundLine(date.format(row.refundedOn!), row.paymentMethod ?? ''),
      if (row.orderedOn != null) l.amazonOrderedLine(date.format(row.orderedOn!), fmt(row.orderTotal)),
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.all(SureSpacing.xl),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(SureTokens.radiusMd),
          child: Container(
            width: 48,
            height: 48,
            color: palette.surfaceInset,
            child: row.imageUrl == null
                ? Icon(Icons.inventory_2_outlined, color: palette.textSubdued)
                : Image.network(row.imageUrl!, fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => Icon(Icons.inventory_2_outlined, color: palette.textSubdued)),
          ),
        ),
        const SizedBox(width: SureSpacing.lg),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Text(row.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: SureTokens.weightMedium, color: palette.textPrimary)),
              ),
              if (row.amount != null) ...[
                const SizedBox(width: SureSpacing.md),
                Text(fmt(row.amount),
                    style: TextStyle(
                      fontWeight: SureTokens.weightMedium,
                      color: palette.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    )),
              ],
            ]),
            if (showAccount && row.amazonAccount != null) ...[
              const SizedBox(height: SureSpacing.xs),
              Text(row.amazonAccount!, style: TextStyle(fontSize: 12, color: palette.textSecondary)),
            ],
            if (row.note != null) ...[
              const SizedBox(height: SureSpacing.xs),
              Text(row.note!, style: TextStyle(fontSize: 12, color: atRisk ? palette.destructive : palette.textSecondary)),
            ],
            if (row.statusDetail != null) ...[
              const SizedBox(height: SureSpacing.xs),
              Text(row.statusDetail!, style: TextStyle(fontSize: 12, color: palette.textSecondary)),
            ],
            if (meta.isNotEmpty) ...[
              const SizedBox(height: SureSpacing.xs),
              Text(meta, style: TextStyle(fontSize: 11, color: palette.textSubdued)),
            ],
          ]),
        ),
      ]),
    );
  }
}


class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: TextStyle(color: palette.textSecondary, fontSize: 12)),
      const SizedBox(height: SureSpacing.xs),
      Text(value, style: TextStyle(fontSize: 20, fontWeight: SureTokens.weightMedium, color: palette.textPrimary, fontFeatures: const [FontFeature.tabularFigures()])),
    ]);
  }
}

/// "Auto-sync on · checked 4 min ago", or what to do when Amazon signed out.
class _AutoSyncLine extends StatelessWidget {
  const _AutoSyncLine({required this.data, this.onFix});
  final AmazonReconciliation data;
  final VoidCallback? onFix;

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    if (data.autoSyncNeedsSignIn) {
      final a = data.autoSync.firstWhere((a) => a.needsSignIn);
      return SureCard(
        child: Row(children: [
          Icon(Icons.lock_clock, color: palette.warning),
          const SizedBox(width: SureSpacing.md),
          Expanded(child: Text(a.error ?? 'Amazon signed out. Open Amazon to sign in again.', style: TextStyle(color: palette.textPrimary, fontSize: 13))),
          if (onFix != null) TextButton(onPressed: onFix, child: const Text('Open Amazon')),
        ]),
      );
    }
    final enabled = data.autoSync.where((a) => a.enabled).toList();
    final String text;
    if (enabled.isEmpty) {
      text = 'Tap Sync once to turn on auto-sync. After that, new orders show up on their own.';
    } else {
      final checked = enabled.map((a) => a.checkedAt).whereType<DateTime>().fold<DateTime?>(null, (m, d) => m == null || d.isAfter(m) ? d : m);
      text = 'Auto-sync on · ${checked == null ? 'first check soon' : 'checked ${_ago(checked)}'}';
    }
    return Row(children: [
      Icon(enabled.isEmpty ? Icons.sync_disabled : Icons.sync, size: 16, color: palette.textSecondary),
      const SizedBox(width: SureSpacing.xs),
      Expanded(child: Text(text, style: TextStyle(color: palette.textSecondary, fontSize: 12))),
    ]);
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return DateFormat.MMMd().format(t);
  }
}

class _OrderTile extends StatelessWidget {
  const _OrderTile({required this.order, required this.fmt, required this.showAccount});
  final AmazonOrderSummary order;
  final String Function(double?) fmt;
  final bool showAccount;

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    final image = order.items.map((i) => i.imageUrl).whereType<String>().firstOrNull;
    final meta = [
      if (order.orderedOn != null) DateFormat.yMMMd().format(order.orderedOn!),
      if (order.wholeFoods) 'Whole Foods',
      if (order.cancelled) 'Cancelled' else if (order.status != null) order.status!,
      if (showAccount && order.amazonAccount != null) order.amazonAccount!,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.all(SureSpacing.xl),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(SureTokens.radiusMd),
          child: Container(
            width: 48,
            height: 48,
            color: palette.surfaceInset,
            child: image == null
                ? Icon(order.wholeFoods ? Icons.local_grocery_store_outlined : Icons.inventory_2_outlined, color: palette.textSubdued)
                : Image.network(image, fit: BoxFit.contain, errorBuilder: (_, __, ___) => Icon(Icons.inventory_2_outlined, color: palette.textSubdued)),
          ),
        ),
        const SizedBox(width: SureSpacing.lg),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(order.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: SureTokens.weightMedium, color: order.cancelled ? palette.textSubdued : palette.textPrimary)),
            const SizedBox(height: SureSpacing.xs),
            Text(meta, style: TextStyle(fontSize: 12, color: palette.textSecondary)),
          ]),
        ),
        const SizedBox(width: SureSpacing.md),
        Text(fmt(order.total),
            style: TextStyle(
              fontWeight: SureTokens.weightMedium,
              color: order.cancelled ? palette.textSubdued : palette.textPrimary,
              decoration: order.cancelled ? TextDecoration.lineThrough : null,
              fontFeatures: const [FontFeature.tabularFigures()],
            )),
      ]),
    );
  }
}

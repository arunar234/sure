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
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e is AmazonApiException ? e.message : "Couldn't reach Auditor. Check Tailscale and pull to retry.");
    } finally {
      if (mounted) setState(() => _loading = false);
    }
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

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(SureSpacing.xl, SureSpacing.lg, SureSpacing.xl, 96),
      children: children,
    );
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

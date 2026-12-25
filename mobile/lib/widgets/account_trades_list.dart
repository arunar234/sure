import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../models/account.dart';
import '../providers/auth_provider.dart';
import '../providers/privacy_provider.dart';
import '../services/trades_service.dart';
import '../theme/sure_colors.dart';
import '../theme/sure_spacing.dart';
import '../theme/sure_tokens.dart';
import '../utils/money_masker.dart';
import 'sure_card.dart';

/// Buys, sells and reinvestments on an investment account, newest first.
class AccountTradesList extends StatefulWidget {
  const AccountTradesList({super.key, required this.account, this.service, this.accessTokenLoader});

  final Account account;

  /// Injected for tests.
  final TradesService? service;
  final Future<String?> Function()? accessTokenLoader;

  @override
  State<AccountTradesList> createState() => _AccountTradesListState();
}

class _AccountTradesListState extends State<AccountTradesList> {
  late final TradesService _service = widget.service ?? TradesService();
  List<Trade>? _trades;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final loader = widget.accessTokenLoader ?? context.read<AuthProvider>().getValidAccessToken;
    try {
      final token = await loader();
      if (token == null) return;
      final trades = await _service.forAccount(accessToken: token, accountId: widget.account.id);
      if (mounted) setState(() { _trades = trades; _error = null; });
    } catch (e) {
      if (mounted) setState(() => _error = "Couldn't load trades. Check Tailscale and pull to retry.");
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final palette = SureColors.of(context).palette;
    final hidden = context.watch<PrivacyProvider>().hidden;
    final trades = _trades;

    final children = <Widget>[];
    if (_error != null) {
      children.add(Padding(padding: const EdgeInsets.all(SureSpacing.xl), child: Text(_error!, style: TextStyle(color: palette.destructive))));
    } else if (trades == null) {
      children.add(const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())));
    } else if (trades.isEmpty) {
      children.add(Padding(padding: const EdgeInsets.all(SureSpacing.xxxl), child: Center(child: Text(l.tradesEmpty, style: TextStyle(color: palette.textSecondary)))));
    } else {
      final dateFmt = DateFormat.yMMMd();
      String? lastDay;
      for (final t in trades) {
        final day = dateFmt.format(t.date);
        if (day != lastDay) {
          children.add(Padding(
            padding: const EdgeInsets.fromLTRB(SureSpacing.xs, SureSpacing.xl, 0, SureSpacing.sm),
            child: Text(day.toUpperCase(), style: TextStyle(fontSize: 12, fontWeight: SureTokens.weightSemibold, color: palette.textSecondary)),
          ));
          lastDay = day;
        }
        final qty = t.qty?.abs();
        final detail = [
          if (t.activity != null && t.activity!.isNotEmpty) t.activity!,
          if (qty != null && qty > 0 && t.price != null) '${NumberFormat.decimalPattern().format(qty)} × ${MoneyMasker.mask(t.price!, hidden: hidden)}',
        ].join(' · ');
        children.add(SureCard(
          margin: const EdgeInsets.only(bottom: SureSpacing.md),
          padding: const EdgeInsets.all(SureSpacing.lg),
          child: Row(children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: palette.surfaceInset, borderRadius: BorderRadius.circular(SureTokens.radiusMd)),
              child: Text(t.ticker ?? '•', style: TextStyle(fontSize: 11, fontWeight: SureTokens.weightSemibold, color: palette.textPrimary), overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(width: SureSpacing.lg),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: SureTokens.weightMedium, color: palette.textPrimary)),
                if (detail.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(detail, style: TextStyle(fontSize: 12, color: palette.textSecondary)),
                ],
              ]),
            ),
            const SizedBox(width: SureSpacing.md),
            Text(MoneyMasker.mask(t.amount, hidden: hidden),
                style: TextStyle(fontWeight: SureTokens.weightMedium, color: palette.textPrimary, fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
        ));
      }
    }

    return RefreshIndicator.adaptive(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(SureSpacing.xl, 0, SureSpacing.xl, 96),
        children: children,
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/account.dart';
import '../../providers/auth_provider.dart';
import '../../providers/privacy_provider.dart';
import '../../services/accounts_service.dart';
import '../../theme/sure_colors.dart';
import '../../theme/sure_spacing.dart';
import '../../theme/sure_tokens.dart';
import '../../utils/money_masker.dart';
import '../../widgets/sure_list_group.dart';
import 'account_settings_screen.dart';

/// Settings › Accounts: every account, including disabled ones, grouped by
/// type, with what is switched off for each. Tap one to change its settings.
class ManageAccountsScreen extends StatefulWidget {
  const ManageAccountsScreen({super.key, this.service, this.accessTokenLoader});

  final AccountsService? service;
  final Future<String?> Function()? accessTokenLoader;

  @override
  State<ManageAccountsScreen> createState() => _ManageAccountsScreenState();
}

class _ManageAccountsScreenState extends State<ManageAccountsScreen> {
  late final AccountsService _service = widget.service ?? AccountsService();
  List<Account>? _accounts;
  String? _error;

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
      final accounts = await _service.getAccountsForSettings(accessToken: token);
      if (mounted) setState(() { _accounts = accounts; _error = null; });
    } catch (e) {
      if (mounted) setState(() => _error = AppLocalizations.of(context).manageLoadFailed);
    }
  }

  Future<void> _open(Account account) async {
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => AccountSettingsScreen(account: account, service: _service, accessTokenLoader: widget.accessTokenLoader),
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final palette = SureColors.of(context).palette;
    final hidden = context.watch<PrivacyProvider>().hidden;
    final accounts = _accounts;

    final children = <Widget>[];
    if (_error != null) {
      children.add(Padding(padding: const EdgeInsets.all(SureSpacing.xl), child: Text(_error!, style: TextStyle(color: palette.destructive))));
    } else if (accounts == null) {
      children.add(const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())));
    } else {
      final groups = <String, List<Account>>{};
      for (final a in accounts) {
        groups.putIfAbsent(a.displayAccountType, () => []).add(a);
      }
      for (final entry in groups.entries) {
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(SureSpacing.xs, SureSpacing.xl, 0, SureSpacing.sm),
          child: Text(entry.key, style: TextStyle(fontWeight: SureTokens.weightSemibold, color: palette.textSecondary)),
        ));
        children.add(SureListGroup(children: [
          for (final a in entry.value)
            SureListRow(
              title: a.name,
              subtitle: _statusLine(l, a),
              trailing: Text(MoneyMasker.mask(a.balance, hidden: hidden),
                  style: TextStyle(color: a.isActive ? palette.textPrimary : palette.textSubdued, fontFeatures: const [FontFeature.tabularFigures()])),
              onTap: () => _open(a),
            ),
        ]));
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(l.manageAccountsTitle)),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(SureSpacing.xl, 0, SureSpacing.xl, SureSpacing.huge),
          children: children,
        ),
      ),
    );
  }

  static String _statusLine(AppLocalizations l, Account a) {
    final parts = <String>[
      if (a.institutionName != null && a.institutionName!.isNotEmpty) a.institutionName!,
      if (!a.isActive) l.accountStatusDisabled,
      if (a.excludeFromNetWorth) l.accountNotInNetWorth,
      if (a.excludeFromReports) l.accountStatusNoReports,
    ];
    return parts.isEmpty ? l.accountStatusAllOn : parts.join(' · ');
  }
}

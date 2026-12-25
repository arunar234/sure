import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/account.dart';
import '../../providers/accounts_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/privacy_provider.dart';
import '../../services/accounts_service.dart';
import '../../theme/sure_colors.dart';
import '../../theme/sure_spacing.dart';
import '../../theme/sure_tokens.dart';
import '../../utils/money_masker.dart';
import '../../v2/motion.dart';
import '../../widgets/sure_list_group.dart';

/// One account's settings: name, whether it counts in net worth and reports,
/// whether it is active, and syncing it from the bank now.
class AccountSettingsScreen extends StatefulWidget {
  const AccountSettingsScreen({super.key, required this.account, this.service, this.accessTokenLoader});

  final Account account;
  final AccountsService? service;
  final Future<String?> Function()? accessTokenLoader;

  @override
  State<AccountSettingsScreen> createState() => _AccountSettingsScreenState();
}

class _AccountSettingsScreenState extends State<AccountSettingsScreen> {
  late final AccountsService _service = widget.service ?? AccountsService();
  late Account _account = widget.account;
  bool _saving = false;
  bool _syncRequested = false;

  Future<String?> _token() => (widget.accessTokenLoader ?? context.read<AuthProvider>().getValidAccessToken)();

  Future<void> _save({String? name, bool? excludeFromNetWorth, bool? excludeFromReports, bool? active}) async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    AccountsProvider? accountsProvider;
    try {
      accountsProvider = context.read<AccountsProvider>();
    } on ProviderNotFoundException {
      accountsProvider = null;
    }
    setState(() => _saving = true);
    try {
      final token = await _token();
      if (token == null) return;
      final updated = await _service.updateAccount(
        accessToken: token,
        accountId: _account.id,
        name: name,
        excludeFromNetWorth: excludeFromNetWorth,
        excludeFromReports: excludeFromReports,
        active: active,
      );
      if (!mounted) return;
      setState(() => _account = updated);
      // Net worth and the dashboard list come from the server; refresh them.
      await accountsProvider?.fetchAccounts(accessToken: token, forceSync: true);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e is AccountsApiException ? e.message : l.manageSaveFailed)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _rename() async {
    final l = AppLocalizations.of(context);
    final controller = TextEditingController(text: _account.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.accountSettingsRename),
        content: TextField(controller: controller, autofocus: true, textCapitalization: TextCapitalization.words),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(l.commonCancel)),
          TextButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: Text(l.commonSave)),
        ],
      ),
    );
    if (name != null && name.isNotEmpty && name != _account.name) await _save(name: name);
  }

  Future<void> _sync() async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final token = await _token();
      if (token == null) return;
      await _service.syncAccount(accessToken: token, accountId: _account.id);
      if (mounted) setState(() => _syncRequested = true);
      messenger.showSnackBar(SnackBar(content: Text(_account.linked ? l.accountSettingsSyncStarted : l.accountSettingsRecalcStarted)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e is AccountsApiException ? e.message : l.manageSaveFailed)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final palette = SureColors.of(context).palette;
    final hidden = context.watch<PrivacyProvider>().hidden;
    final a = _account;
    final synced = a.lastSyncedAt == null ? l.accountSettingsNeverSynced : l.accountSettingsLastSynced(DateFormat.yMMMd().add_jm().format(a.lastSyncedAt!.toLocal()));

    return Scaffold(
      appBar: AppBar(title: Text(l.accountSettingsTitle), actions: [
        if (_saving) const Padding(padding: EdgeInsets.all(16), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
      ]),
      body: ListView(
        padding: const EdgeInsets.all(SureSpacing.xl),
        children: [
          Text(a.name, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: SureTokens.weightSemibold)),
          const SizedBox(height: SureSpacing.xs),
          Text('${a.displayAccountType} · ${MoneyMasker.mask(a.balance, hidden: hidden)}', style: TextStyle(color: palette.textSecondary)),
          const SizedBox(height: SureSpacing.xl),
          SureListGroup(children: [
            SureListRow(title: l.accountSettingsName, subtitle: a.name, showChevron: true, onTap: _saving ? null : _rename),
          ]),
          const SizedBox(height: SureSpacing.xl),
          _Toggle(
            title: l.accountSettingsCountInNetWorth,
            subtitle: l.accountSettingsCountInNetWorthHelp,
            value: !a.excludeFromNetWorth,
            onChanged: _saving ? null : (v) => _save(excludeFromNetWorth: !v),
          ),
          _Toggle(
            title: l.accountSettingsIncludeInReports,
            subtitle: l.accountSettingsIncludeInReportsHelp,
            value: !a.excludeFromReports,
            onChanged: _saving ? null : (v) => _save(excludeFromReports: !v),
          ),
          _Toggle(
            title: l.accountSettingsActive,
            subtitle: l.accountSettingsActiveHelp,
            value: a.isActive,
            onChanged: _saving || !(a.isActive || a.status == 'disabled') ? null : (v) => _save(active: v),
          ),
          const SizedBox(height: SureSpacing.xl),
          SureListGroup(children: [
            SureListRow(
              title: a.linked ? l.accountSettingsSyncNow : l.accountSettingsRecalculate,
              subtitle: _syncRequested || a.syncing ? l.accountSettingsSyncing : synced,
              trailing: const Icon(Icons.sync),
              onTap: _syncRequested || a.syncing ? null : _sync,
            ),
          ]),
          const SizedBox(height: SureSpacing.xl),
          SureListGroup(children: [
            SureListRow(title: l.accountSettingsType, trailing: Text(a.displayAccountType)),
            if (a.institutionName != null && a.institutionName!.isNotEmpty)
              SureListRow(title: l.accountSettingsInstitution, trailing: Text(a.institutionName!)),
            SureListRow(title: l.accountSettingsConnection, trailing: Text(a.linked ? _providerLabel(a.providerName) : l.accountSettingsManual)),
            SureListRow(title: l.accountSettingsCurrency, trailing: Text(a.currency)),
          ]),
        ],
      ),
    );
  }

  static String _providerLabel(String? key) => switch (key) {
        'plaid' => 'Plaid',
        'simplefin' => 'SimpleFIN',
        null || '' => 'Linked',
        _ => key[0].toUpperCase() + key.substring(1),
      };
}

class _Toggle extends StatelessWidget {
  const _Toggle({required this.title, required this.subtitle, required this.value, required this.onChanged});

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return V2SwitchTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: SureSpacing.xs),
      title: Text(title),
      subtitle: Text(subtitle),
      value: value,
      onChanged: onChanged,
    );
  }
}

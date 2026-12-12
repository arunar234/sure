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

/// Opens a transaction's details, where its category and note can be changed.
Future<void> showTransactionSheet(BuildContext context, FeedTransaction t, {VoidCallback? onChanged}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: V2.card(context),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (_) => _TransactionSheet(t: t, onChanged: onChanged),
  );
}

class _TransactionSheet extends StatefulWidget {
  const _TransactionSheet({required this.t, this.onChanged});
  final FeedTransaction t;
  final VoidCallback? onChanged;

  @override
  State<_TransactionSheet> createState() => _TransactionSheetState();
}

class _TransactionSheetState extends State<_TransactionSheet> {
  late String? _categoryName = widget.t.categoryName;
  late String? _categoryColor = widget.t.categoryColor;
  late String? _notes = widget.t.notes;
  bool _saving = false;

  Future<AuditorApi?> _api() async {
    final token = await context.read<AuthProvider>().getValidAccessToken();
    return token == null ? null : AuditorApi(token: token);
  }

  Future<void> _save({String? categoryId, String? notes}) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    try {
      final api = await _api();
      if (api == null) return;
      await api.updateTransaction(widget.t.id, categoryId: categoryId, notes: notes);
      widget.onChanged?.call();
    } catch (e) {
      messenger.showSnackBar(const SnackBar(content: Text("Couldn't save. Check your connection and try again.")));
      rethrow;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickCategory() async {
    final api = await _api();
    if (api == null || !mounted) return;
    final picked = await showModalBottomSheet<CategoryOption>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: V2.card(context),
      builder: (_) => _CategoryPicker(load: api.categories, current: widget.t.categoryId),
    );
    if (picked == null) return;
    final before = (_categoryName, _categoryColor);
    setState(() {
      _categoryName = picked.name;
      _categoryColor = picked.color;
    });
    try {
      await _save(categoryId: picked.id);
    } catch (_) {
      if (mounted) {
        setState(() {
          _categoryName = before.$1;
          _categoryColor = before.$2;
        });
      }
    }
  }

  Future<void> _editNote() async {
    final controller = TextEditingController(text: _notes ?? '');
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Note'),
        content: TextField(controller: controller, autofocus: true, maxLines: 4, minLines: 1),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (value == null || value == (_notes ?? '')) return;
    final before = _notes;
    setState(() => _notes = value);
    try {
      await _save(notes: value);
    } catch (_) {
      if (mounted) setState(() => _notes = before);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    final hidden = context.watch<PrivacyProvider>().hidden;
    final income = t.signedCents > 0;
    Widget row(String label, Widget value, {VoidCallback? onTap}) => InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(children: [
              Expanded(child: Text(label, style: const TextStyle(fontSize: 15.5))),
              value,
              if (onTap != null) Icon(Icons.chevron_right, size: 18, color: V2.subtle(context)),
            ]),
          ),
        );
    Account? account;
    try {
      account = context.read<AccountsProvider>().accounts.where((a) => a.id == t.accountId).firstOrNull;
    } on ProviderNotFoundException {
      account = null;
    }
    final groupColor = Theme.of(context).brightness == Brightness.dark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(children: [
          Container(width: 36, height: 5, decoration: BoxDecoration(color: V2.separator(context), borderRadius: BorderRadius.circular(3))),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            if (_saving) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            TextButton(onPressed: () => Navigator.pop(context), child: Text('Done', style: TextStyle(fontWeight: FontWeight.w600, color: V2.accent(context)))),
          ]),
          V2Avatar(label: t.displayName, logoUrl: t.merchantLogoUrl, size: 56),
          const SizedBox(height: 10),
          Text(t.displayName, textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(V2.money(t.amount, currency: t.currency, hidden: hidden, signed: true),
              style: TextStyle(fontSize: 36, fontWeight: FontWeight.w700, fontFeatures: V2.tabular, color: income ? V2.green(context) : null)),
          Text([DateFormat.yMMMd().format(t.date), t.pending ? 'Pending' : 'Posted'].join(' · '),
              textAlign: TextAlign.center, style: TextStyle(color: V2.subtle(context))),
          const SizedBox(height: 18),
          Material(
            color: groupColor,
            borderRadius: BorderRadius.circular(V2.radius),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              row(
                'Category',
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: (_categoryName == null ? V2.amber(context) : V2.hexColor(_categoryColor, V2.subtle(context))).withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(_categoryName ?? 'Choose…',
                      style: TextStyle(fontSize: 13, color: _categoryName == null ? V2.amber(context) : V2.hexColor(_categoryColor, V2.subtle(context)))),
                ),
                onTap: _saving ? null : _pickCategory,
              ),
              if (account != null || t.accountName != null) ...[
                Divider(height: 0.5, thickness: 0.5, color: V2.separator(context)),
                row(
                  'Account',
                  Flexible(
                    flex: 3,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(account?.name ?? t.accountName!, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right),
                      if (account != null && _bankLine(account).isNotEmpty)
                        Text(_bankLine(account), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                    ]),
                  ),
                  onTap: account == null
                      ? null
                      : () {
                          Navigator.pop(context);
                          Navigator.push(context, MaterialPageRoute(builder: (_) => V2AccountScreen(account: account!)));
                        },
                ),
              ],
              Divider(height: 0.5, thickness: 0.5, color: V2.separator(context)),
              row('Note', Flexible(flex: 2, child: Align(alignment: Alignment.centerRight, child: Text(_notes?.isNotEmpty == true ? _notes! : 'Add', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: V2.subtle(context))))), onTap: _saving ? null : _editNote),
              if (t.merchantName != null && t.merchantName != t.name) ...[
                Divider(height: 0.5, thickness: 0.5, color: V2.separator(context)),
                row('Bank description', Flexible(flex: 2, child: Text(t.name, maxLines: 2, textAlign: TextAlign.right, style: TextStyle(color: V2.subtle(context))))),
              ],
              if (t.excluded) ...[
                Divider(height: 0.5, thickness: 0.5, color: V2.separator(context)),
                row('Budgets & reports', Text('Excluded', style: TextStyle(color: V2.subtle(context)))),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

class _CategoryPicker extends StatefulWidget {
  const _CategoryPicker({required this.load, this.current});
  final Future<List<CategoryOption>> Function() load;
  final String? current;

  @override
  State<_CategoryPicker> createState() => _CategoryPickerState();
}

class _CategoryPickerState extends State<_CategoryPicker> {
  List<CategoryOption>? _all;
  String _q = '';

  @override
  void initState() {
    super.initState();
    widget.load().then((c) {
      if (mounted) setState(() => _all = c..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())));
    }).catchError((_) {
      if (mounted) setState(() => _all = const []);
    });
  }

  @override
  Widget build(BuildContext context) {
    final list = (_all ?? const <CategoryOption>[]).where((c) => c.name.toLowerCase().contains(_q.toLowerCase())).toList();
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.7,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: TextField(
            autofocus: true,
            onChanged: (v) => setState(() => _q = v),
            decoration: InputDecoration(hintText: 'Search categories', prefixIcon: const Icon(Icons.search), isDense: true, filled: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none)),
          ),
        ),
        Expanded(
          child: _all == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(children: [
                  for (final c in list)
                    ListTile(
                      leading: CircleAvatar(radius: 7, backgroundColor: V2.hexColor(c.color, V2.subtle(context))),
                      title: Text(c.name),
                      trailing: c.id == widget.current ? Icon(Icons.check, color: V2.accent(context)) : null,
                      onTap: () => Navigator.pop(context, c),
                    ),
                ]),
        ),
      ]),
    );
  }
}

/// "Wealthfront ••4624": the bank and the account's last digits.
String _bankLine(Account a) => [
      if (a.institutionName != null && a.institutionName!.isNotEmpty) a.institutionName!,
      if (a.mask != null && a.mask!.isNotEmpty) '••${a.mask}',
    ].join(' ');

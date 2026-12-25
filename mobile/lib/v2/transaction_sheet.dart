import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/account.dart';
import '../providers/accounts_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/privacy_provider.dart';
import 'account_screen.dart';
import 'api.dart';
import 'history_screen.dart';
import 'split_screen.dart';
import 'transaction_extras.dart';
import 'ui.dart';

/// Asks for a category; null if dismissed.
Future<CategoryOption?> pickCategory(BuildContext context, AuditorApi api, {String? current}) => showModalBottomSheet<CategoryOption>(
      context: context,
      sheetAnimationStyle: v2SheetStyle(context),
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: V2.card(context),
      builder: (_) => _CategoryPicker(load: api.categories, current: current),
    );

/// Opens a transaction's details, where its category, tags and note can be
/// changed, and it can be split, tracked as a bill or left out of budgets.
Future<void> showTransactionSheet(BuildContext context, FeedTransaction t, {VoidCallback? onChanged, AuditorApi? api}) {
  return showModalBottomSheet(
    context: context,
    sheetAnimationStyle: v2SheetStyle(context),
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: V2.card(context),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (_) => _TransactionSheet(t: t, onChanged: onChanged, api: api),
  );
}

class _TransactionSheet extends StatefulWidget {
  const _TransactionSheet({required this.t, this.onChanged, this.api});
  final FeedTransaction t;
  final VoidCallback? onChanged;
  final AuditorApi? api;

  @override
  State<_TransactionSheet> createState() => _TransactionSheetState();
}

class _TransactionSheetState extends State<_TransactionSheet> {
  late String? _categoryName = widget.t.categoryName;
  late String? _categoryColor = widget.t.categoryColor;
  late String? _notes = widget.t.notes;
  late List<TagOption> _tags = widget.t.tags;
  late bool _excluded = widget.t.excluded;
  bool _tracked = false;
  bool _saving = false;

  Future<AuditorApi?> _api() async {
    if (widget.api != null) return widget.api;
    final token = await context.read<AuthProvider>().getValidAccessToken();
    return token == null ? null : AuditorApi(token: token);
  }

  /// Runs a change, showing the server's reason if it refuses.
  Future<bool> _change(Future<void> Function(AuditorApi api) action) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    try {
      final api = await _api();
      if (api == null) return false;
      await action(api);
      widget.onChanged?.call();
      return true;
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e is ApiException && e.message != null ? e.message! : "Couldn't save. Check your connection and try again.")));
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickCategory() async {
    final api = await _api();
    if (api == null || !mounted) return;
    final picked = await pickCategory(context, api, current: widget.t.categoryId);
    if (picked == null) return;
    final before = (_categoryName, _categoryColor);
    setState(() {
      _categoryName = picked.name;
      _categoryColor = picked.color;
    });
    if (await _change((api) => api.updateTransaction(widget.t.id, categoryId: picked.id)) || !mounted) return;
    setState(() {
      _categoryName = before.$1;
      _categoryColor = before.$2;
    });
  }

  Future<void> _pickTags() async {
    final api = await _api();
    if (api == null || !mounted) return;
    final picked = await showModalBottomSheet<List<TagOption>>(
      context: context,
      sheetAnimationStyle: v2SheetStyle(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: V2.card(context),
      builder: (_) => _TagPicker(api: api, selected: _tags),
    );
    if (picked == null) return;
    final before = _tags;
    setState(() => _tags = picked);
    if (!await _change((api) => api.updateTransaction(widget.t.id, tagIds: [for (final t in picked) t.id])) && mounted) setState(() => _tags = before);
  }

  Future<void> _setExcluded(bool value) async {
    setState(() => _excluded = value);
    if (!await _change((api) => api.updateTransaction(widget.t.id, excluded: value)) && mounted) setState(() => _excluded = !value);
  }

  Future<bool> _track() async {
    final ok = await _change((api) => api.trackAsBill(widget.t.id));
    if (ok) {
      // Leave the checkmark up a moment before the row changes.
      Future<void>.delayed(const Duration(milliseconds: 1300), () {
        if (mounted) setState(() => _tracked = true);
      });
    }
    return ok;
  }

  Future<void> _split() async {
    final api = await _api();
    if (api == null || !mounted) return;
    final changed = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => SplitScreen(transaction: widget.t, api: api)));
    if (changed != true || !mounted) return;
    widget.onChanged?.call();
    Navigator.pop(context);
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
    if (!await _change((api) => api.updateTransaction(widget.t.id, notes: value)) && mounted) setState(() => _notes = before);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    final hidden = context.watch<PrivacyProvider>().hidden;
    final income = t.signedCents > 0;
    // Parts of a split are changed together, in the split editor.
    final part = t.splitChild || t.splitParent;
    final canSplit = part || (!t.pending && !t.isTransferLike && !_excluded);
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
                onTap: _saving || part ? null : _pickCategory,
              ),
              if (!part) ...[
                Divider(height: 0.5, thickness: 0.5, color: V2.separator(context)),
                row(
                  'Tags',
                  Expanded(
                    flex: 2,
                    child: _tags.isEmpty
                        ? Align(alignment: Alignment.centerRight, child: Text('Add', style: TextStyle(color: V2.subtle(context))))
                        : Wrap(alignment: WrapAlignment.end, spacing: 5, runSpacing: 4, children: [for (final tag in _tags) V2Pill(text: tag.name, color: V2.hexColor(tag.color, V2.subtle(context)))]),
                  ),
                  onTap: _saving ? null : _pickTags,
                ),
              ],
              if (account != null || t.accountName != null) ...[
                Divider(height: 0.5, thickness: 0.5, color: V2.separator(context)),
                row(
                  'Account',
                  Expanded(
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
              if (!t.isTransferLike) ...[
                Divider(height: 0.5, thickness: 0.5, color: V2.separator(context)),
                row('Past year', Text('See all like this', style: TextStyle(color: V2.subtle(context))), onTap: () {
                  Navigator.pop(context);
                  Navigator.push(context, MaterialPageRoute(builder: (_) => HistoryScreen.like(t, api: widget.api)));
                }),
              ],
              Divider(height: 0.5, thickness: 0.5, color: V2.separator(context)),
              row('Note', Flexible(flex: 2, child: Align(alignment: Alignment.centerRight, child: Text(_notes?.isNotEmpty == true ? _notes! : 'Add', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: V2.subtle(context))))), onTap: _saving || part ? null : _editNote),
              if (t.merchantName != null && t.merchantName != t.name) ...[
                Divider(height: 0.5, thickness: 0.5, color: V2.separator(context)),
                row('Bank description', Expanded(flex: 2, child: Text(t.name, maxLines: 2, textAlign: TextAlign.right, style: TextStyle(color: V2.subtle(context))))),
              ],
              if (!part) ...[
                Divider(height: 0.5, thickness: 0.5, color: V2.separator(context)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 2, 12, 2),
                  child: MergeSemantics(
                    child: Row(children: [
                      const Expanded(child: Text('Count in budgets and reports', style: TextStyle(fontSize: 15.5))),
                      V2Switch(value: !_excluded, onChanged: _saving ? null : (v) => _setExcluded(!v)),
                    ]),
                  ),
                ),
              ],
              if (canSplit) ...[
                Divider(height: 0.5, thickness: 0.5, color: V2.separator(context)),
                row(part ? 'Part of a split' : 'Split', Text(part ? 'Edit' : 'Divide into categories', style: TextStyle(color: V2.subtle(context))), onTap: _saving ? null : _split),
              ],
            ]),
          ),
          TransactionExtrasView(transactionId: t.id, hidden: hidden, color: groupColor, canAdd: !part, api: widget.api),
          if (!part && !income && !t.isTransferLike) ...[
            const SizedBox(height: 14),
            _tracked
                ? Text('Tracked in More › Bills', style: TextStyle(fontSize: 14, color: V2.subtle(context)))
                : V2ProgressButton(label: 'Repeats monthly', icon: Icons.event_repeat, doneLabel: 'Tracking it', outlined: true, onPressed: _track),
          ],
        ]),
      ),
    );
  }
}

class _TagPicker extends StatefulWidget {
  const _TagPicker({required this.api, required this.selected});
  final AuditorApi api;
  final List<TagOption> selected;

  @override
  State<_TagPicker> createState() => _TagPickerState();
}

class _TagPickerState extends State<_TagPicker> {
  List<TagOption>? _all;
  late final Set<String> _on = {for (final t in widget.selected) t.id};
  final _new = TextEditingController();
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    widget.api.tags().then((t) {
      if (mounted) setState(() => _all = t);
    }).catchError((_) {
      if (mounted) setState(() => _all = [...widget.selected]);
    });
  }

  @override
  void dispose() {
    _new.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final name = _new.text.trim();
    if (name.isEmpty || _adding || _all == null) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _adding = true);
    try {
      final tag = await widget.api.createTag(name);
      if (!mounted) return;
      setState(() {
        _all!.add(tag);
        _on.add(tag.id);
        _new.clear();
      });
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text("Couldn't add that tag. It may already exist.")));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Expanded(child: Text('Tags', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
            TextButton(
              onPressed: _all == null ? null : () => Navigator.pop(context, [for (final t in _all!) if (_on.contains(t.id)) t]),
              child: Text('Done', style: TextStyle(fontWeight: FontWeight.w600, color: V2.accent(context))),
            ),
          ]),
          const SizedBox(height: 8),
          if (_all == null)
            const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
          else
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final t in _all!)
                FilterChip(
                  label: Text(t.name),
                  avatar: _on.contains(t.id) ? null : CircleAvatar(backgroundColor: V2.hexColor(t.color, V2.subtle(context)), radius: 5),
                  selected: _on.contains(t.id),
                  onSelected: (v) => setState(() => v ? _on.add(t.id) : _on.remove(t.id)),
                ),
            ]),
          const SizedBox(height: 14),
          TextField(
            controller: _new,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _create(),
            decoration: InputDecoration(
              hintText: 'New tag',
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              suffixIcon: IconButton(tooltip: 'Add tag', icon: const Icon(Icons.add), onPressed: _adding ? null : _create),
            ),
          ),
        ]),
      );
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

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../services/accounts_service.dart';
import '../../services/catalog_service.dart';
import '../../theme/sure_colors.dart';
import '../../theme/sure_spacing.dart';
import '../../widgets/sure_list_group.dart';
import '../../v2/motion.dart';
import 'catalog_widgets.dart';

/// Names for everything a rule can point at, so it reads as a sentence.
class RuleLookups {
  RuleLookups({this.categories = const [], this.tags = const [], this.merchants = const [], this.accounts = const {}});

  final List<CatalogCategory> categories;
  final List<CatalogTag> tags;
  final List<CatalogMerchant> merchants;
  final Map<String, String> accounts;

  String? categoryName(Object? id) => categories.where((c) => c.id == id).firstOrNull?.name;
  String? merchantName(Object? id) => merchants.where((m) => m.id == id).firstOrNull?.name;
  String? tagName(Object? id) => tags.where((t) => t.id == id).firstOrNull?.name;
}

enum ValueKind { text, number, category, merchant, account, transactionType }

class ConditionField {
  const ConditionField(this.type, this.label, this.kind);
  final String type;
  final String label;
  final ValueKind kind;

  List<(String, String)> get operators => switch (kind) {
        ValueKind.text => const [('like', 'contains'), ('not_like', 'does not contain'), ('starts_with', 'starts with'), ('ends_with', 'ends with'), ('=', 'is'), ('!=', 'is not')],
        ValueKind.number => const [('>', 'is more than'), ('>=', 'is at least'), ('<', 'is less than'), ('<=', 'is at most'), ('=', 'is')],
        _ => const [('=', 'is'), ('!=', 'is not'), ('is_null', 'is empty'), ('is_not_null', 'is set')],
      };
}

const conditionFields = [
  ConditionField('transaction_name', 'Name', ValueKind.text),
  ConditionField('transaction_merchant', 'Merchant', ValueKind.merchant),
  ConditionField('transaction_amount', 'Amount', ValueKind.number),
  ConditionField('transaction_category', 'Category', ValueKind.category),
  ConditionField('transaction_account', 'Account', ValueKind.account),
  ConditionField('transaction_type', 'Type', ValueKind.transactionType),
  ConditionField('transaction_notes', 'Notes', ValueKind.text),
  ConditionField('transaction_details', 'Bank details', ValueKind.text),
];

class ActionField {
  const ActionField(this.type, this.label, this.kind);
  final String type;
  final String label;

  /// null: the action takes no value.
  final ValueKind? kind;
}

const actionFields = [
  ActionField('set_transaction_category', 'Set category', ValueKind.category),
  ActionField('set_transaction_merchant', 'Set merchant', ValueKind.merchant),
  ActionField('set_transaction_tags', 'Add tags', null),
  ActionField('set_transaction_name', 'Rename to', ValueKind.text),
  ActionField('exclude_transaction', 'Exclude from reports', null),
];

const _valueless = {'is_null', 'is_not_null'};

String describeCondition(RuleCondition c, RuleLookups l) {
  if (c.type == 'compound') {
    final joiner = c.operator == 'or' ? ' or ' : ' and ';
    return '(${c.subConditions.map((s) => describeCondition(s, l)).join(joiner)})';
  }
  final field = conditionFields.where((f) => f.type == c.type).firstOrNull;
  final label = field?.label ?? c.type.replaceFirst('transaction_', '').replaceAll('_', ' ');
  final op = field?.operators.where((o) => o.$1 == c.operator).firstOrNull?.$2 ?? c.operator;
  if (_valueless.contains(c.operator)) return '$label $op';
  final value = switch (field?.kind) {
    ValueKind.category => l.categoryName(c.value) ?? 'a category',
    ValueKind.merchant => l.merchantName(c.value) ?? 'a merchant',
    ValueKind.account => l.accounts[c.value] ?? 'an account',
    ValueKind.number => '\$${c.value}',
    _ => '“${c.value ?? ''}”',
  };
  return '$label $op $value';
}

String describeAction(RuleAction a, RuleLookups l) {
  final field = actionFields.where((f) => f.type == a.type).firstOrNull;
  final label = field?.label ?? a.type.replaceAll('_', ' ');
  switch (a.type) {
    case 'set_transaction_category':
      return '$label to ${l.categoryName(a.value) ?? 'a category'}';
    case 'set_transaction_merchant':
      return '$label to ${l.merchantName(a.value) ?? 'a merchant'}';
    case 'set_transaction_tags':
      final ids = a.value is List ? (a.value as List) : [a.value];
      return '$label ${ids.map((i) => l.tagName(i) ?? 'tag').join(', ')}';
    case 'set_transaction_name':
      return '$label “${a.value}”';
    default:
      return label;
  }
}

/// Settings › Rules: what runs on new transactions. Turn on or off, edit,
/// run on past transactions, delete.
class RulesScreen extends StatefulWidget {
  const RulesScreen({super.key, this.service, this.accountsService, this.accessTokenLoader});

  final CatalogService? service;
  final AccountsService? accountsService;
  final Future<String?> Function()? accessTokenLoader;

  @override
  State<RulesScreen> createState() => _RulesScreenState();
}

class _RulesScreenState extends State<RulesScreen> {
  late final CatalogService _service = widget.service ?? CatalogService();
  late final AccountsService _accounts = widget.accountsService ?? AccountsService();
  List<CatalogRule>? _rules;
  RuleLookups _lookups = RuleLookups();
  String? _error;

  Future<String?> Function() get _tokenLoader => widget.accessTokenLoader ?? context.read<AuthProvider>().getValidAccessToken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final token = await _tokenLoader();
      if (token == null) return;
      final results = await Future.wait([
        _service.rules(token),
        _service.categories(token),
        _service.tags(token),
        _service.merchants(token),
        _accounts.getAccountsForSettings(accessToken: token),
      ]);
      if (!mounted) return;
      setState(() {
        _rules = results[0] as List<CatalogRule>;
        _lookups = RuleLookups(
          categories: (results[1] as List<CatalogCategory>)..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
          tags: results[2] as List<CatalogTag>,
          merchants: (results[3] as List<CatalogMerchant>)..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
          accounts: {for (final a in results[4] as List) a.id as String: a.name as String},
        );
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load rules. Pull to retry.");
    }
  }

  Future<void> _open([CatalogRule? rule]) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => RuleEditorScreen(rule: rule, lookups: _lookups, service: _service, accessTokenLoader: widget.accessTokenLoader)),
    );
    if (changed == true) await _load();
  }

  Future<void> _toggle(CatalogRule rule, bool active) async {
    setState(() => _rules = [for (final r in _rules!) r.id == rule.id ? CatalogRule(id: r.id, name: r.name, active: active, effectiveDate: r.effectiveDate, conditions: r.conditions, actions: r.actions) : r]);
    final saved = await runCatalogAction(context, (t) => _service.setRuleActive(t, rule.id, active), tokenLoader: widget.accessTokenLoader);
    if (saved == null) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    final rules = _rules ?? const <CatalogRule>[];
    return CatalogListScaffold(
      title: 'Rules',
      loading: _rules == null,
      error: _error,
      onRefresh: _load,
      onAdd: () => _open(),
      children: [
        if (rules.isEmpty)
          Padding(
            padding: const EdgeInsets.all(SureSpacing.xl),
            child: Text('No rules yet. A rule sets the category, merchant or tags on transactions that match it. Tap + to add one.',
                style: TextStyle(color: palette.textSecondary)),
          )
        else
          SureListGroup(children: [
            for (final r in rules)
              SureListRow(
                title: r.name ?? (r.conditions.isEmpty ? 'All transactions' : 'If ${r.conditions.map((c) => describeCondition(c, _lookups)).join(' and ')}'),
                subtitle: r.actions.map((a) => describeAction(a, _lookups)).join(' · '),
                trailing: V2Switch(value: r.active, onChanged: (v) => _toggle(r, v)),
                onTap: () => _open(r),
              ),
          ]),
      ],
    );
  }
}

class RuleEditorScreen extends StatefulWidget {
  const RuleEditorScreen({super.key, this.rule, required this.lookups, required this.service, this.accessTokenLoader});

  final CatalogRule? rule;
  final RuleLookups lookups;
  final CatalogService service;
  final Future<String?> Function()? accessTokenLoader;

  @override
  State<RuleEditorScreen> createState() => _RuleEditorScreenState();
}

class _RuleEditorScreenState extends State<RuleEditorScreen> {
  late final _name = TextEditingController(text: widget.rule?.name ?? '');
  late List<RuleCondition> _conditions = [...?widget.rule?.conditions];
  late final List<RuleAction> _actions = [...?widget.rule?.actions];
  late bool _active = widget.rule?.active ?? true;
  bool _busy = false;

  RuleLookups get _l => widget.lookups;

  @override
  void initState() {
    super.initState();
    if (widget.rule == null) _conditions = [const RuleCondition(type: 'transaction_name', operator: 'like', value: '')];
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<String?> _pickValue(ValueKind kind, {String? current, String label = 'Value'}) async {
    List<PickOption<String>>? options;
    switch (kind) {
      case ValueKind.category:
        options = [for (final c in _l.categories) PickOption(c.id, c.name, subtitle: c.parentName, color: c.color)];
      case ValueKind.merchant:
        options = [for (final m in _l.merchants) PickOption(m.id, m.name, color: m.color)];
      case ValueKind.account:
        options = [for (final e in _l.accounts.entries) PickOption(e.key, e.value)];
      case ValueKind.transactionType:
        options = const [PickOption('expense', 'Expense'), PickOption('income', 'Income'), PickOption('transfer', 'Transfer')];
      case ValueKind.text:
      case ValueKind.number:
        options = null;
    }
    if (options != null) {
      final picked = await pickFromList<String>(context, title: label, options: options, selected: [if (current != null) current]);
      return picked?.first;
    }
    final controller = TextEditingController(text: current ?? '');
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(label),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: kind == ValueKind.number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
          decoration: InputDecoration(prefixText: kind == ValueKind.number ? '\$ ' : null),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('OK')),
        ],
      ),
    );
  }

  String _valueLabel(ValueKind kind, String? value) {
    if (value == null || value.isEmpty) return 'Choose…';
    return switch (kind) {
      ValueKind.category => _l.categoryName(value) ?? 'Unknown category',
      ValueKind.merchant => _l.merchantName(value) ?? 'Unknown merchant',
      ValueKind.account => _l.accounts[value] ?? 'Unknown account',
      ValueKind.transactionType => value[0].toUpperCase() + value.substring(1),
      ValueKind.number => '\$$value',
      ValueKind.text => value,
    };
  }

  Widget _conditionCard(int i) {
    final c = _conditions[i];
    final palette = SureColors.of(context).palette;
    final field = conditionFields.where((f) => f.type == c.type).firstOrNull;
    final remove = IconButton(tooltip: 'Remove condition', icon: const Icon(Icons.close), onPressed: () => setState(() => _conditions.removeAt(i)));
    if (field == null) {
      return Card(child: ListTile(title: Text(describeCondition(c, _l)), subtitle: const Text('Edit this one on the web'), trailing: remove));
    }
    final ops = field.operators;
    final op = ops.any((o) => o.$1 == c.operator) ? c.operator : ops.first.$1;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(SureSpacing.md, SureSpacing.sm, 0, SureSpacing.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: DropdownButton<String>(
                value: field.type,
                isExpanded: true,
                underline: const SizedBox.shrink(),
                items: [for (final f in conditionFields) DropdownMenuItem(value: f.type, child: Text(f.label))],
                onChanged: (t) {
                  final nf = conditionFields.firstWhere((f) => f.type == t);
                  setState(() => _conditions[i] = RuleCondition(type: nf.type, operator: nf.operators.first.$1, value: ''));
                },
              ),
            ),
            remove,
          ]),
          DropdownButton<String>(
            value: op,
            underline: const SizedBox.shrink(),
            items: [for (final o in ops) DropdownMenuItem(value: o.$1, child: Text(o.$2))],
            onChanged: (v) => setState(() => _conditions[i] = RuleCondition(type: c.type, operator: v!, value: _valueless.contains(v) ? null : c.value)),
          ),
          if (!_valueless.contains(op))
            Padding(
              padding: const EdgeInsets.only(right: SureSpacing.md),
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44), alignment: Alignment.centerLeft),
                onPressed: () async {
                  final v = await _pickValue(field.kind, current: c.value, label: field.label);
                  if (v != null) setState(() => _conditions[i] = RuleCondition(type: c.type, operator: op, value: v));
                },
                child: Text(_valueLabel(field.kind, c.value), style: TextStyle(color: (c.value ?? '').isEmpty ? palette.textSubdued : palette.textPrimary)),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _actionCard(int i) {
    final a = _actions[i];
    final palette = SureColors.of(context).palette;
    final field = actionFields.where((f) => f.type == a.type).firstOrNull;
    final remove = IconButton(tooltip: 'Remove action', icon: const Icon(Icons.close), onPressed: () => setState(() => _actions.removeAt(i)));
    if (field == null) {
      return Card(child: ListTile(title: Text(describeAction(a, _l)), subtitle: const Text('Edit this one on the web'), trailing: remove));
    }
    Widget? valueButton;
    if (a.type == 'set_transaction_tags') {
      final ids = a.value is List ? (a.value as List).map((e) => e.toString()).toList() : [if (a.value != null && '${a.value}'.isNotEmpty) a.value.toString()];
      valueButton = OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44), alignment: Alignment.centerLeft),
        onPressed: () async {
          final picked = await pickFromList<String>(context,
              title: 'Tags', multiple: true, selected: ids, options: [for (final t in _l.tags) PickOption(t.id, t.name, color: t.color)]);
          if (picked != null) setState(() => _actions[i] = RuleAction(type: a.type, value: picked));
        },
        child: Text(ids.isEmpty ? 'Choose…' : ids.map((id) => _l.tagName(id) ?? 'tag').join(', '),
            style: TextStyle(color: ids.isEmpty ? palette.textSubdued : palette.textPrimary)),
      );
    } else if (field.kind != null) {
      final value = a.value?.toString();
      valueButton = OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44), alignment: Alignment.centerLeft),
        onPressed: () async {
          final v = await _pickValue(field.kind!, current: value, label: field.label);
          if (v != null) setState(() => _actions[i] = RuleAction(type: a.type, value: v));
        },
        child: Text(_valueLabel(field.kind!, value), style: TextStyle(color: (value ?? '').isEmpty ? palette.textSubdued : palette.textPrimary)),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(SureSpacing.md, SureSpacing.sm, 0, SureSpacing.md),
        child: Column(children: [
          Row(children: [
            Expanded(
              child: DropdownButton<String>(
                value: field.type,
                isExpanded: true,
                underline: const SizedBox.shrink(),
                items: [for (final f in actionFields) DropdownMenuItem(value: f.type, child: Text(f.label))],
                onChanged: (t) => setState(() => _actions[i] = RuleAction(type: t!)),
              ),
            ),
            remove,
          ]),
          if (valueButton != null) Padding(padding: const EdgeInsets.only(right: SureSpacing.md), child: valueButton),
        ]),
      ),
    );
  }

  String? _problem() {
    if (_actions.isEmpty) return 'Add at least one action.';
    for (final c in _conditions) {
      if (c.type != 'compound' && !_valueless.contains(c.operator) && (c.value ?? '').isEmpty) return 'Fill in every condition.';
    }
    for (final a in _actions) {
      final f = actionFields.where((f) => f.type == a.type).firstOrNull;
      final empty = a.value == null || (a.value is List ? (a.value as List).isEmpty : '${a.value}'.isEmpty);
      if ((f?.kind != null || a.type == 'set_transaction_tags') && empty) return 'Fill in every action.';
    }
    return null;
  }

  Future<bool> _save({bool runOnPast = false}) async {
    final problem = _problem();
    if (problem != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(problem)));
      return false;
    }
    setState(() => _busy = true);
    final saved = await runCatalogAction(context, (t) async {
      final rule = await widget.service.saveRule(t,
          id: widget.rule?.id,
          name: _name.text.trim().isEmpty ? null : _name.text.trim(),
          active: _active,
          effectiveDate: widget.rule?.effectiveDate,
          conditions: _conditions,
          actions: _actions);
      if (runOnPast) await widget.service.applyRule(t, rule.id);
      return rule;
    }, tokenLoader: widget.accessTokenLoader);
    if (!mounted) return saved != null;
    setState(() => _busy = false);
    if (saved != null) {
      if (runOnPast) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved. Running on past transactions now.')));
      Navigator.pop(context, true);
    }
    return saved != null;
  }

  Future<void> _delete() async {
    final ok = await confirmDestructive(context, title: 'Delete this rule?', message: 'Transactions it already changed stay as they are.');
    if (!ok || !mounted) return;
    final done = await runCatalogAction(context, (t) async {
      await widget.service.deleteRule(t, widget.rule!.id);
      return true;
    }, tokenLoader: widget.accessTokenLoader);
    if (done == true && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.rule == null ? 'New rule' : 'Edit rule'),
        actions: [
          if (widget.rule != null) IconButton(tooltip: 'Delete rule', icon: Icon(Icons.delete_outline, color: palette.destructive), onPressed: _busy ? null : _delete),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(SureSpacing.xl, SureSpacing.md, SureSpacing.xl, 140),
        children: [
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name (optional)', border: OutlineInputBorder())),
          const SectionLabel('If a transaction matches all of these'),
          if (_conditions.isEmpty) Padding(padding: const EdgeInsets.all(SureSpacing.sm), child: Text('No conditions: every transaction matches.', style: TextStyle(color: palette.textSecondary))),
          for (var i = 0; i < _conditions.length; i++) _conditionCard(i),
          TextButton.icon(
            onPressed: () => setState(() => _conditions.add(const RuleCondition(type: 'transaction_name', operator: 'like', value: ''))),
            icon: const Icon(Icons.add),
            label: const Text('Add condition'),
          ),
          const SectionLabel('Then'),
          for (var i = 0; i < _actions.length; i++) _actionCard(i),
          TextButton.icon(
            onPressed: () => setState(() => _actions.add(const RuleAction(type: 'set_transaction_category'))),
            icon: const Icon(Icons.add),
            label: const Text('Add action'),
          ),
          const SizedBox(height: SureSpacing.md),
          SureListGroup(children: [
            SureListRow(title: 'On', subtitle: 'Runs on new transactions as they sync', trailing: V2Switch(value: _active, onChanged: (v) => setState(() => _active = v))),
          ]),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(SureSpacing.xl, SureSpacing.sm, SureSpacing.xl, SureSpacing.md),
          child: Row(children: [
            Expanded(child: V2ProgressButton(label: 'Save & run on past', outlined: true, onPressed: _busy ? null : () => _save(runOnPast: true))),
            const SizedBox(width: SureSpacing.md),
            Expanded(child: V2ProgressButton(label: 'Save', doneLabel: 'Saved', onPressed: _busy ? null : _save)),
          ]),
        ),
      ),
    );
  }
}

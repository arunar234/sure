import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../providers/accounts_provider.dart';
import 'api.dart';
import 'ui.dart';

/// Each thing [f] narrows by, in words, with what is left once it is dropped.
List<(String, TransactionFilter)> filterParts(TransactionFilter f) {
  TransactionFilter without({bool way = false, bool amount = false, bool dates = false, String? account, String? category}) => TransactionFilter(
        accounts: {...f.accounts}..remove(account),
        categories: {...f.categories}..remove(category),
        moneyIn: way ? null : f.moneyIn,
        over: amount ? null : f.over,
        under: amount ? null : f.under,
        start: dates ? null : f.start,
        end: dates ? null : f.end,
      );
  String money(double v) => V2.money(v, decimals: v == v.roundToDouble() ? 0 : 2);
  String day(DateTime d) => DateFormat(d.year == DateTime.now().year ? 'MMM d' : 'MMM d, y').format(d);
  String range<T>(T? from, T? to, String Function(T) say, String after, String before) => from == null
      ? '$before ${say(to as T)}'
      : to == null
          ? '$after ${say(from)}'
          : '${say(from)} to ${say(to)}';
  return [
    if (f.moneyIn != null) (f.moneyIn! ? 'Money in' : 'Money out', without(way: true)),
    if (f.over != null || f.under != null) (range(f.over, f.under, money, 'Over', 'Under'), without(amount: true)),
    if (f.start != null || f.end != null) (range(f.start, f.end, day, 'Since', 'Until'), without(dates: true)),
    for (final a in f.accounts.entries) (a.value, without(account: a.key)),
    for (final c in f.categories.entries) (c.value, without(category: c.key)),
  ];
}

/// Asks what to narrow the list by; null if dismissed. [api] counts what each
/// choice would leave as it is made.
Future<TransactionFilter?> showFilterSheet(BuildContext context, {required TransactionFilter current, required Future<AuditorApi?> Function() api, String search = ''}) => showModalBottomSheet<TransactionFilter>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: V2.background(context),
      sheetAnimationStyle: v2SheetStyle(context),
      builder: (_) => _FilterSheet(current: current, api: api, search: search),
    );

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.current, required this.api, required this.search});
  final TransactionFilter current;
  final Future<AuditorApi?> Function() api;
  final String search;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late final Map<String, String> _accounts = {...widget.current.accounts};
  late final Map<String, String> _categories = {...widget.current.categories};
  late bool? _moneyIn = widget.current.moneyIn;
  late DateTime? _start = widget.current.start;
  late DateTime? _end = widget.current.end;
  late final _over = TextEditingController(text: _plain(widget.current.over));
  late final _under = TextEditingController(text: _plain(widget.current.under));
  List<CategoryOption> _all = const [];
  bool _allCategories = false;
  int? _count;
  Timer? _wait;

  static const _short = 10;

  static String _plain(double? v) => v == null ? '' : (v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2));
  static double? _amount(TextEditingController c) => double.tryParse(c.text.replaceAll(RegExp(r'[^\d.]'), ''));

  TransactionFilter get _filter => TransactionFilter(accounts: _accounts, categories: _categories, moneyIn: _moneyIn, over: _amount(_over), under: _amount(_under), start: _start, end: _end);

  @override
  void initState() {
    super.initState();
    _recount();
    _loadCategories();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _over.dispose();
    _under.dispose();
    super.dispose();
  }

  Future<void> _loadCategories() async {
    try {
      final all = await (await widget.api())?.categories();
      if (mounted && all != null) setState(() => _all = all..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())));
    } catch (_) {}
  }

  void _set(VoidCallback change) {
    setState(change);
    _recount();
  }

  void _toggle(Map<String, String> picked, String id, String name) => _set(() => picked.containsKey(id) ? picked.remove(id) : picked[id] = name);

  void _recount() {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 250), () async {
      final asked = _filter;
      try {
        final page = await (await widget.api())?.transactions(filter: asked, search: widget.search, perPage: 1);
        if (mounted && page != null && _key(asked) == _key(_filter)) setState(() => _count = page.totalCount);
      } catch (_) {}
    });
  }

  static String _key(TransactionFilter f) => '${f.query} ${f.start} ${f.end}';

  Future<void> _pickDates() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 10),
      lastDate: now,
      initialDateRange: _start == null ? null : DateTimeRange(start: _start!, end: _end ?? now),
    );
    if (picked == null || !mounted) return;
    _set(() {
      _start = picked.start;
      _end = picked.end;
    });
  }

  @override
  Widget build(BuildContext context) {
    final accounts = [...context.watch<AccountsProvider>().accounts]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final now = DateTime.now();
    final spans = [
      ('Any time', null),
      ('30 days', DateTime(now.year, now.month, now.day - 30)),
      ('90 days', DateTime(now.year, now.month, now.day - 90)),
      ('This year', DateTime(now.year)),
    ];
    final custom = (_start != null || _end != null) && !(_end == null && spans.any((s) => s.$2 == _start));
    // Picked ones stay in view when the rest are folded away.
    final categories = _allCategories ? _all : _all.where((c) => _categories.containsKey(c.id) || _all.indexOf(c) < _short).toList();
    final count = _count;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: V2.pad),
          child: Row(children: [
            const Expanded(child: Text('Filters', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
            AnimatedOpacity(
              opacity: _filter.isEmpty ? 0 : 1,
              duration: V2Motion.of(context, V2.fast),
              child: TextButton(
                style: V2.textButton(context),
                onPressed: _filter.isEmpty
                    ? null
                    : () => _set(() {
                          _accounts.clear();
                          _categories.clear();
                          _moneyIn = _start = _end = null;
                          _over.clear();
                          _under.clear();
                        }),
                child: const Text('Clear'),
              ),
            ),
          ]),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(V2.pad, 4, V2.pad, 16),
            children: [
              V2Segmented<bool?>(segments: const [(null, 'Both', null), (false, 'Money out', null), (true, 'Money in', null)], selected: _moneyIn, onChanged: (v) => _set(() => _moneyIn = v)),
              const V2Section('Amount'),
              Row(children: [
                Expanded(child: _amountField(_over, 'From')),
                Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text('to', style: TextStyle(color: V2.subtle(context)))),
                Expanded(child: _amountField(_under, 'Any')),
              ]),
              const V2Section('Dates'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (label, start) in spans)
                  V2ChoicePill(label: label, selected: !custom && _start == start && _end == null, onTap: () => _set(() {
                        _start = start;
                        _end = null;
                      })),
                V2ChoicePill(
                  label: custom ? filterParts(TransactionFilter(start: _start, end: _end)).first.$1 : 'Choose…',
                  icon: Icons.calendar_today_outlined,
                  selected: custom,
                  onTap: _pickDates,
                ),
              ]),
              if (accounts.isNotEmpty) ...[
                const V2Section('Accounts'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final a in accounts)
                    V2ChoicePill(label: a.mask == null || a.name.contains(a.mask!) ? a.name : '${a.name} ••${a.mask}', selected: _accounts.containsKey(a.id), onTap: () => _toggle(_accounts, a.id, a.name)),
                ]),
              ],
              if (_all.isNotEmpty) ...[
                const V2Section('Categories'),
                AnimatedSize(
                  duration: V2Motion.of(context, V2.medium),
                  curve: V2.ease,
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    width: double.infinity,
                    child: Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final c in categories)
                        V2ChoicePill(label: c.name, color: V2.hexColor(c.color, V2.subtle(context)), selected: _categories.containsKey(c.id), onTap: () => _toggle(_categories, c.id, c.name)),
                      if (!_allCategories && _all.length > categories.length) V2ChoicePill(label: '${_all.length - categories.length} more', icon: Icons.expand_more, onTap: () => setState(() => _allCategories = true)),
                    ]),
                  ),
                ),
              ],
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(V2.pad, 8, V2.pad, 12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: V2.solidButton(context),
                onPressed: () => Navigator.pop(context, _filter),
                child: V2AnimatedText(count == null ? 'Show transactions' : 'Show ${NumberFormat.decimalPattern().format(count)} transaction${count == 1 ? '' : 's'}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _amountField(TextEditingController controller, String hint) => V2Card(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        child: Row(children: [
          Text(r'$', style: TextStyle(fontSize: 16, color: V2.subtle(context))),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: controller,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => _set(() {}),
              decoration: V2.bareField(context, hint),
              style: const TextStyle(fontSize: 16),
            ),
          ),
        ]),
      );
}

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'api.dart';
import 'transaction_sheet.dart';
import 'ui.dart';

/// Divides one transaction into parts with their own categories, like a
/// Costco run that was half groceries and half clothes.
class SplitScreen extends StatefulWidget {
  const SplitScreen({super.key, required this.transaction, required this.api});
  final FeedTransaction transaction;
  final AuditorApi api;

  @override
  State<SplitScreen> createState() => _SplitScreenState();
}

class _Part {
  _Part({String name = '', double? amount, this.categoryId, this.categoryName})
      : name = TextEditingController(text: name),
        amount = TextEditingController(text: amount?.toStringAsFixed(2) ?? '');
  final TextEditingController name;
  final TextEditingController amount;
  String? categoryId;
  String? categoryName;

  int get cents => ((double.tryParse(amount.text.replaceAll(',', '').trim()) ?? 0) * 100).round();

  void dispose() {
    name.dispose();
    amount.dispose();
  }
}

class _SplitScreenState extends State<SplitScreen> {
  FeedTransaction get _t => widget.transaction;
  bool get _editing => _t.splitChild || _t.splitParent;

  List<_Part>? _parts;
  int _totalCents = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _editing ? _load() : _start();
  }

  void _start() {
    _totalCents = _t.signedCents.abs();
    _parts = [
      _Part(name: _t.displayName, amount: _totalCents / 100, categoryId: _t.categoryId, categoryName: _t.categoryName),
      _Part(name: _t.displayName),
    ];
  }

  Future<void> _load() async {
    try {
      final parts = await widget.api.splitParts(_t.id);
      if (!mounted) return;
      setState(() {
        _parts = [for (final p in parts) _Part(name: p.name, amount: p.amount, categoryId: p.categoryId, categoryName: p.categoryName)];
        // The parts always add up to the original amount.
        _totalCents = _parts!.fold(0, (s, p) => s + p.cents);
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load the parts. Go back and try again.");
    }
  }

  @override
  void dispose() {
    for (final p in _parts ?? const <_Part>[]) {
      p.dispose();
    }
    super.dispose();
  }

  int get _left => _totalCents - (_parts ?? const []).fold<int>(0, (s, p) => s + p.cents);

  /// With two parts, typing the second leaves the rest in the first, so
  /// there's no arithmetic to do.
  void _balance(int edited) {
    if (edited != 0 && _parts!.length == 2) {
      final rest = _totalCents - _parts![1].cents;
      if (rest >= 0) _parts![0].amount.text = (rest / 100).toStringAsFixed(2);
    }
    setState(() {});
  }

  Future<void> _category(_Part p) async {
    final picked = await pickCategory(context, widget.api, current: p.categoryId);
    if (picked != null && mounted) {
      setState(() {
        p.categoryId = picked.id;
        p.categoryName = picked.name;
      });
    }
  }

  Future<bool> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.api.splitTransaction(
        _t,
        [for (final p in _parts!) SplitPart(name: p.name.text.trim().isEmpty ? _t.displayName : p.name.text.trim(), amount: p.cents / 100, categoryId: p.categoryId)],
        replace: _editing,
      );
      if (mounted) Navigator.pop(context, true);
      return true;
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e is ApiException && e.message != null ? e.message! : "Couldn't save. Check your connection and try again.")));
      return false;
    }
  }

  Future<void> _undo() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.api.unsplitTransaction(_t.id);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text("Couldn't undo the split. Try again.")));
    }
  }

  @override
  Widget build(BuildContext context) {
    final parts = _parts;
    final left = parts == null ? 0 : _left;
    final ready = parts != null && left == 0 && parts.length > 1 && parts.every((p) => p.cents > 0);
    return Scaffold(
      appBar: AppBar(title: Text(_editing ? 'Edit split' : 'Split transaction')),
      body: ListView(padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 40), children: [
        if (_error != null) V2Message(_error!, isError: true),
        if (parts == null && _error == null) const V2Skeleton(rows: 3),
        if (parts != null) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
            child: Text('${V2.money(_totalCents / 100, currency: _t.currency)} at ${_t.displayName} on ${DateFormat.MMMd().format(_t.date)}', style: TextStyle(fontSize: 14, color: V2.subtle(context))),
          ),
          for (final (i, p) in parts.indexed)
            Padding(
              key: ObjectKey(p),
              padding: const EdgeInsets.only(bottom: 10),
              child: V2Card(
                padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                child: Column(children: [
                  Row(children: [
                    Expanded(child: TextField(controller: p.name, decoration: V2.bareField(context, 'Part ${i + 1}'), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500))),
                    SizedBox(
                      width: 96,
                      child: TextField(
                        controller: p.amount,
                        textAlign: TextAlign.right,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => _balance(i),
                        decoration: V2.bareField(context, '0.00'),
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: V2.tabular),
                      ),
                    ),
                    if (parts.length > 2)
                      IconButton(tooltip: 'Remove part', icon: const Icon(Icons.close, size: 18), onPressed: () => setState(() => parts.removeAt(i).dispose()))
                    else
                      const SizedBox(width: 8),
                  ]),
                  InkWell(
                    onTap: () => _category(p),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(children: [
                        Icon(Icons.label_outline, size: 17, color: V2.subtle(context)),
                        const SizedBox(width: 7),
                        Expanded(child: Text(p.categoryName ?? 'Choose a category', style: TextStyle(fontSize: 14, color: p.categoryName == null ? V2.amber(context) : V2.subtle(context)))),
                        Icon(Icons.chevron_right, size: 18, color: V2.subtle(context)),
                        const SizedBox(width: 8),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
          Row(children: [
            TextButton.icon(
              onPressed: () => setState(() => parts.add(_Part(name: _t.displayName, amount: left > 0 ? left / 100 : null))),
              style: TextButton.styleFrom(foregroundColor: V2.accent(context)),
              icon: const Icon(Icons.add, size: 19),
              label: const Text('Add a part'),
            ),
            const Spacer(),
            if (left != 0)
              Text(left > 0 ? '${V2.money(left / 100)} left to assign' : '${V2.money(-left / 100)} too much', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: V2.amber(context))),
          ]),
          const SizedBox(height: 14),
          V2ProgressButton(label: _editing ? 'Save split' : 'Split', doneLabel: 'Saved', onPressed: ready ? _save : null),
          if (_editing) ...[const SizedBox(height: 12), V2HoldButton(label: 'Undo split', onConfirmed: _undo)],
        ],
      ]),
    );
  }
}

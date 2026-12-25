import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../providers/privacy_provider.dart';
import '../../services/api_config.dart';
import '../../services/catalog_service.dart' show CatalogException;
import '../../theme/sure_colors.dart';
import '../../theme/sure_spacing.dart';
import '../../theme/sure_tokens.dart';
import '../../utils/money_masker.dart';
import '../../widgets/sure_list_group.dart';
import '../../v2/motion.dart';
import 'catalog_widgets.dart';
import '../../v2/transitions.dart';

class MetalItem {
  const MetalItem({
    required this.id,
    required this.metal,
    required this.description,
    required this.weight,
    required this.unit,
    required this.purity,
    required this.boughtOn,
    this.paidAmount,
    this.value,
  });

  final String id;
  final String metal;
  final String description;
  final double weight;
  final String unit;
  final double purity;
  final DateTime boughtOn;
  final double? paidAmount;
  final double? value;

  double? get gain => (value != null && paidAmount != null && paidAmount! > 0) ? value! - paidAmount! : null;

  factory MetalItem.fromJson(Map<String, dynamic> j) => MetalItem(
        id: j['id'].toString(),
        metal: j['metal']?.toString() ?? 'gold',
        description: j['description']?.toString() ?? '',
        weight: (j['weight'] as num?)?.toDouble() ?? 0,
        unit: j['unit']?.toString() ?? 'g',
        purity: (j['purity'] as num?)?.toDouble() ?? 1,
        boughtOn: DateTime.tryParse(j['bought_on']?.toString() ?? '') ?? DateTime.now(),
        paidAmount: (j['paid_amount'] as num?)?.toDouble(),
        value: (j['value'] as num?)?.toDouble(),
      );
}

class MetalHoldings {
  const MetalHoldings({required this.items, required this.spot, required this.totalValue, required this.totalPaid});
  final List<MetalItem> items;
  final Map<String, double> spot;
  final double totalValue;
  final double totalPaid;

  factory MetalHoldings.fromJson(Map<String, dynamic> j) => MetalHoldings(
        items: ((j['items'] as List?) ?? const []).whereType<Map>().map((m) => MetalItem.fromJson(m.cast<String, dynamic>())).toList(),
        spot: {
          for (final e in ((j['spot'] as Map?) ?? const {}).entries)
            if (e.value is Map && (e.value as Map)['price'] is num) e.key.toString(): ((e.value as Map)['price'] as num).toDouble(),
        },
        totalValue: (j['total_value'] as num?)?.toDouble() ?? 0,
        totalPaid: (j['total_paid'] as num?)?.toDouble() ?? 0,
      );
}

class MetalsApi {
  MetalsApi({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  Uri _uri([String? id]) => Uri.parse('${ApiConfig.baseUrl}/api/v1/metal_items${id == null ? '' : '/$id'}');
  Map<String, String> _headers(String t) => {...ApiConfig.getAuthHeaders(t), 'Content-Type': 'application/json'};

  void _check(http.Response res, Set<int> ok) {
    if (ok.contains(res.statusCode)) return;
    String message = 'Server said ${res.statusCode}';
    try {
      final body = jsonDecode(res.body);
      if (body is Map && body['message'] != null) message = body['message'].toString();
    } catch (_) {}
    throw CatalogException(message);
  }

  Future<MetalHoldings> load(String token) async {
    final res = await _client.get(_uri(), headers: _headers(token)).timeout(const Duration(seconds: 30));
    _check(res, {200});
    return MetalHoldings.fromJson((jsonDecode(res.body) as Map).cast<String, dynamic>());
  }

  Future<void> save(String token, Map<String, Object?> item, {String? id}) async {
    final body = jsonEncode({'metal_item': item});
    final res = id == null
        ? await _client.post(_uri(), headers: _headers(token), body: body).timeout(const Duration(seconds: 60))
        : await _client.patch(_uri(id), headers: _headers(token), body: body).timeout(const Duration(seconds: 60));
    _check(res, {200, 201});
  }

  Future<void> delete(String token, String id) async {
    final res = await _client.delete(_uri(id), headers: _headers(token)).timeout(const Duration(seconds: 60));
    _check(res, {204});
  }
}

const metalNames = {'gold': 'Gold', 'silver': 'Silver', 'platinum': 'Platinum'};
const unitNames = {'g': 'grams', 'ozt': 'troy oz', 'tola': 'tola', 'kg': 'kg'};
const purities = {
  'gold': [(0.999, '24k (999)'), (0.916, '22k (916)'), (0.75, '18k (750)'), (0.585, '14k (585)'), (0.417, '10k (417)')],
  'silver': [(0.999, 'Fine (999)'), (0.925, 'Sterling (925)'), (0.9, 'Coin (900)')],
  'platinum': [(0.9995, 'Bullion (9995)'), (0.95, 'Jewelry (950)')],
};

String purityLabel(String metal, double purity) =>
    (purities[metal] ?? const []).where((p) => (p.$1 - purity).abs() < 0.0006).map((p) => p.$2).firstOrNull ?? '${(purity * 1000).round()}';

String _weightLabel(double w, String unit) => '${NumberFormat('#,##0.###').format(w)} ${unitNames[unit] ?? unit}';

/// Gold, silver and platinum you own, valued at today's spot price. Each
/// metal is an account in net worth.
class MetalsScreen extends StatefulWidget {
  const MetalsScreen({super.key, this.api, this.accessTokenLoader});

  final MetalsApi? api;
  final Future<String?> Function()? accessTokenLoader;

  @override
  State<MetalsScreen> createState() => _MetalsScreenState();
}

class _MetalsScreenState extends State<MetalsScreen> {
  late final MetalsApi _api = widget.api ?? MetalsApi();
  MetalHoldings? _data;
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
      final data = await _api.load(token);
      if (mounted) setState(() { _data = data; _error = null; });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load your metals. Pull to retry.");
    }
  }

  Future<void> _edit([MetalItem? item]) async {
    final result = await showModalBottomSheet<Object>(
      context: context,
      sheetAnimationStyle: v2SheetStyle(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _MetalEditor(item: item),
    );
    if (!mounted || result == null) return;
    if (result == 'delete') {
      final ok = await confirmDestructive(context, title: 'Remove “${item!.description}”?', message: 'Its value comes off your net worth, including past days.', action: 'Remove');
      if (!ok || !mounted) return;
      await runCatalogAction(context, (t) => _api.delete(t, item.id), tokenLoader: widget.accessTokenLoader);
    } else if (result is Map<String, Object?>) {
      await runCatalogAction(context, (t) => _api.save(t, result, id: item?.id), tokenLoader: widget.accessTokenLoader);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    final hidden = context.watch<PrivacyProvider>().hidden;
    final money = NumberFormat.simpleCurrency(name: 'USD');
    String fmt(double? v) => v == null ? '—' : MoneyMasker.mask(money.format(v), hidden: hidden);
    final data = _data;

    final children = <Widget>[];
    if (data != null) {
      final gain = data.totalPaid > 0 ? data.totalValue - data.totalPaid : null;
      children.add(Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(SureSpacing.xl),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Worth today', style: TextStyle(color: palette.textSecondary, fontSize: 13)),
            const SizedBox(height: SureSpacing.xs),
            Text(fmt(data.totalValue), style: TextStyle(fontSize: 30, fontWeight: SureTokens.weightMedium, color: palette.textPrimary, fontFeatures: const [FontFeature.tabularFigures()])),
            if (gain != null)
              Text('${gain >= 0 ? '+' : '−'}${fmt(gain.abs())} vs what you paid',
                  style: TextStyle(color: gain >= 0 ? palette.success : palette.destructive, fontSize: 13)),
            const SizedBox(height: SureSpacing.md),
            Wrap(spacing: SureSpacing.lg, runSpacing: SureSpacing.xs, children: [
              for (final m in const ['gold', 'silver'])
                if (data.spot[m] != null)
                  Text('${metalNames[m]} ${money.format(data.spot[m])}/oz · ${money.format(data.spot[m]! / 31.1034768)}/g',
                      style: TextStyle(color: palette.textSecondary, fontSize: 12)),
            ]),
          ]),
        ),
      ));
      if (data.items.isEmpty) {
        children.add(Padding(
          padding: const EdgeInsets.all(SureSpacing.xl),
          child: Text('Add coins, bars or jewelry by weight and purity. Each metal shows up in net worth and follows the live price.',
              style: TextStyle(color: palette.textSecondary)),
        ));
      }
      for (final metal in metalNames.keys) {
        final items = data.items.where((i) => i.metal == metal).toList();
        if (items.isEmpty) continue;
        children.add(SectionLabel(metalNames[metal]!));
        children.add(SureListGroup(children: [
          for (final i in items)
            SureListRow(
              title: i.description,
              subtitle: '${_weightLabel(i.weight, i.unit)} · ${purityLabel(i.metal, i.purity)}${i.gain == null ? '' : ' · ${i.gain! >= 0 ? '+' : '−'}${fmt(i.gain!.abs())}'}',
              trailing: Text(fmt(i.value), style: TextStyle(color: palette.textPrimary, fontFeatures: const [FontFeature.tabularFigures()])),
              onTap: () => _edit(i),
            ),
        ]));
      }
    }

    return CatalogListScaffold(
      title: 'Gold & silver',
      loading: data == null,
      error: _error,
      onRefresh: _load,
      onAdd: () => _edit(),
      children: children,
    );
  }
}

class _MetalEditor extends StatefulWidget {
  const _MetalEditor({this.item});
  final MetalItem? item;

  @override
  State<_MetalEditor> createState() => _MetalEditorState();
}

class _MetalEditorState extends State<_MetalEditor> {
  late String _metal = widget.item?.metal ?? 'gold';
  late String _unit = widget.item?.unit ?? 'g';
  late double _purity = widget.item?.purity ?? 0.916;
  late DateTime _boughtOn = widget.item?.boughtOn ?? DateTime.now();
  late final _description = TextEditingController(text: widget.item?.description ?? '');
  late final _weight = TextEditingController(text: widget.item == null ? '' : NumberFormat('0.###').format(widget.item!.weight));
  late final _paid = TextEditingController(text: widget.item?.paidAmount == null ? '' : widget.item!.paidAmount!.toStringAsFixed(2));
  String? _problem;

  @override
  void dispose() {
    _description.dispose();
    _weight.dispose();
    _paid.dispose();
    super.dispose();
  }

  void _setMetal(String metal) {
    setState(() {
      _metal = metal;
      _purity = purities[metal]!.first.$1;
      if (metal == 'gold') _purity = 0.916;
    });
  }

  void _submit() {
    final weight = double.tryParse(_weight.text.trim());
    final paid = _paid.text.trim().isEmpty ? null : double.tryParse(_paid.text.trim().replaceAll(',', ''));
    if (_description.text.trim().isEmpty) return setState(() => _problem = 'Give it a name, like “Wedding bangles”.');
    if (weight == null || weight <= 0) return setState(() => _problem = 'Enter the weight.');
    if (_paid.text.trim().isNotEmpty && paid == null) return setState(() => _problem = 'Enter what you paid as a number.');
    Navigator.pop(context, <String, Object?>{
      if (widget.item == null) 'metal': _metal,
      'description': _description.text.trim(),
      'weight': weight,
      'unit': _unit,
      'purity': _purity,
      'paid_amount': paid,
      'bought_on': DateFormat('yyyy-MM-dd').format(_boughtOn),
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    final options = purities[_metal]!;
    final purityChoices = options.any((p) => (p.$1 - _purity).abs() < 0.0006) ? options : [...options, (_purity, purityLabel(_metal, _purity))];
    return Padding(
      padding: EdgeInsets.fromLTRB(SureSpacing.xl, 0, SureSpacing.xl, MediaQuery.of(context).viewInsets.bottom + SureSpacing.xl),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(widget.item == null ? 'Add gold or silver' : 'Edit', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: SureSpacing.lg),
          if (widget.item == null) ...[
            V2Segmented<String>(
              segments: [for (final m in metalNames.entries) (m.key, m.value, null)],
              selected: _metal,
              onChanged: _setMetal,
            ),
            const SizedBox(height: SureSpacing.lg),
          ],
          TextField(
            controller: _description,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'What is it?', hintText: 'Gold coin, bangles, silver bar…', border: OutlineInputBorder()),
          ),
          const SizedBox(height: SureSpacing.lg),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _weight,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Weight', border: OutlineInputBorder()),
              ),
            ),
            const SizedBox(width: SureSpacing.md),
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _unit,
                decoration: const InputDecoration(labelText: 'Unit', border: OutlineInputBorder()),
                items: [for (final u in unitNames.entries) DropdownMenuItem(value: u.key, child: Text(u.value))],
                onChanged: (v) => setState(() => _unit = v!),
              ),
            ),
          ]),
          const SizedBox(height: SureSpacing.lg),
          DropdownButtonFormField<double>(
            initialValue: purityChoices.firstWhere((p) => (p.$1 - _purity).abs() < 0.0006).$1,
            decoration: const InputDecoration(labelText: 'Purity', border: OutlineInputBorder()),
            items: [for (final p in purityChoices) DropdownMenuItem(value: p.$1, child: Text(p.$2))],
            onChanged: (v) => setState(() => _purity = v!),
          ),
          const SizedBox(height: SureSpacing.lg),
          TextField(
            controller: _paid,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'What you paid (optional)', prefixText: '\$ ', border: OutlineInputBorder()),
          ),
          const SizedBox(height: SureSpacing.md),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Bought on'),
            trailing: Text(DateFormat.yMMMd().format(_boughtOn), style: TextStyle(color: palette.textSecondary)),
            onTap: () async {
              final picked = await showDatePicker(context: context, initialDate: _boughtOn, firstDate: DateTime(1970), lastDate: DateTime.now());
              if (picked != null) setState(() => _boughtOn = picked);
            },
          ),
          if (_problem != null) Padding(padding: const EdgeInsets.only(bottom: SureSpacing.sm), child: Text(_problem!, style: TextStyle(color: palette.destructive))),
          Row(children: [
            if (widget.item != null)
              TextButton.icon(
                onPressed: () => Navigator.pop(context, 'delete'),
                style: TextButton.styleFrom(foregroundColor: palette.destructive),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Remove'),
              ),
            const Spacer(),
            FilledButton(onPressed: _submit, child: const Text('Save')),
          ]),
        ]),
      ),
    );
  }
}

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../services/api_config.dart';
import '../../services/catalog_service.dart' show CatalogException;
import '../../theme/sure_colors.dart';
import '../../widgets/sure_list_group.dart';
import '../../v2/motion.dart';
import 'catalog_widgets.dart';

/// The household's preferences as the web Preferences page has them.
class FamilyPreferences {
  const FamilyPreferences({
    required this.name,
    required this.currency,
    required this.country,
    required this.dateFormat,
    required this.timezone,
    required this.monthStartDay,
    required this.investmentContributionsAsSpending,
    this.dateFormats = const [],
    this.timezones = const [],
  });

  final String name;
  final String currency;
  final String country;
  final String dateFormat;
  final String timezone;
  final int monthStartDay;
  final bool investmentContributionsAsSpending;
  final List<(String, String)> dateFormats;
  final List<(String, String)> timezones;

  factory FamilyPreferences.fromJson(Map<String, dynamic> j) {
    List<(String, String)> opts(String key) => ((j['options'] as Map?)?[key] as List? ?? const [])
        .whereType<Map>()
        .map((o) => (o['label'].toString(), o['value'].toString()))
        .toList();
    return FamilyPreferences(
      name: j['name']?.toString() ?? '',
      currency: j['currency']?.toString() ?? 'USD',
      country: j['country']?.toString() ?? 'US',
      dateFormat: j['date_format']?.toString() ?? '%m-%d-%Y',
      timezone: j['timezone']?.toString() ?? '',
      monthStartDay: (j['month_start_day'] as num?)?.toInt() ?? 1,
      investmentContributionsAsSpending: j['investment_contributions_as_spending'] != false,
      dateFormats: opts('date_formats'),
      timezones: opts('timezones'),
    );
  }
}

class PreferencesApi {
  PreferencesApi({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  Uri get _uri => Uri.parse('${ApiConfig.baseUrl}/api/v1/family_settings');

  Future<FamilyPreferences> load(String token) async {
    final res = await _client.get(_uri, headers: ApiConfig.getAuthHeaders(token)).timeout(const Duration(seconds: 30));
    return _parse(res);
  }

  Future<FamilyPreferences> update(String token, Map<String, Object?> changes) async {
    final res = await _client
        .patch(_uri,
            headers: {...ApiConfig.getAuthHeaders(token), 'Content-Type': 'application/json'},
            body: jsonEncode({'family_settings': changes}))
        .timeout(const Duration(seconds: 30));
    return _parse(res);
  }

  FamilyPreferences _parse(http.Response res) {
    if (res.statusCode != 200) {
      String message = 'Server said ${res.statusCode}';
      try {
        final body = jsonDecode(res.body);
        if (body is Map && body['message'] != null) message = body['message'].toString();
      } catch (_) {}
      throw CatalogException(message);
    }
    return FamilyPreferences.fromJson((jsonDecode(res.body) as Map).cast<String, dynamic>());
  }
}

const _currencies = [
  ('USD', 'US dollar'), ('EUR', 'Euro'), ('GBP', 'British pound'), ('INR', 'Indian rupee'), ('CAD', 'Canadian dollar'),
  ('AUD', 'Australian dollar'), ('SGD', 'Singapore dollar'), ('JPY', 'Japanese yen'), ('CHF', 'Swiss franc'), ('CNY', 'Chinese yuan'),
  ('HKD', 'Hong Kong dollar'), ('NZD', 'New Zealand dollar'), ('SEK', 'Swedish krona'), ('NOK', 'Norwegian krone'), ('DKK', 'Danish krone'),
  ('MXN', 'Mexican peso'), ('BRL', 'Brazilian real'), ('ZAR', 'South African rand'), ('AED', 'UAE dirham'), ('KRW', 'South Korean won'),
];

const _countries = [
  ('US', 'United States'), ('IN', 'India'), ('GB', 'United Kingdom'), ('CA', 'Canada'), ('AU', 'Australia'), ('SG', 'Singapore'),
  ('DE', 'Germany'), ('FR', 'France'), ('NL', 'Netherlands'), ('IE', 'Ireland'), ('ES', 'Spain'), ('IT', 'Italy'), ('CH', 'Switzerland'),
  ('JP', 'Japan'), ('NZ', 'New Zealand'), ('AE', 'United Arab Emirates'), ('MX', 'Mexico'), ('BR', 'Brazil'), ('ZA', 'South Africa'),
];

/// Settings › Preferences: currency, region, dates and budget month.
class PreferencesScreen extends StatefulWidget {
  const PreferencesScreen({super.key, this.api, this.accessTokenLoader});

  final PreferencesApi? api;
  final Future<String?> Function()? accessTokenLoader;

  @override
  State<PreferencesScreen> createState() => _PreferencesScreenState();
}

class _PreferencesScreenState extends State<PreferencesScreen> {
  late final PreferencesApi _api = widget.api ?? PreferencesApi();
  FamilyPreferences? _prefs;
  String? _error;
  bool _saving = false;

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
      final prefs = await _api.load(token);
      if (mounted) setState(() { _prefs = prefs; _error = null; });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load preferences. Pull to retry.");
    }
  }

  Future<void> _save(Map<String, Object?> changes) async {
    setState(() => _saving = true);
    final saved = await runCatalogAction(context, (t) => _api.update(t, changes), tokenLoader: widget.accessTokenLoader);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (saved != null) _prefs = saved;
    });
  }

  Future<void> _pick(String title, List<(String, String)> options, String current, String field, {bool showValue = false}) async {
    final picked = await pickFromList<String>(context,
        title: title,
        selected: [current],
        options: [for (final o in options) PickOption(o.$2, o.$1, subtitle: showValue ? o.$2 : null)]);
    if (picked != null && picked.first != current) await _save({field: picked.first});
  }

  Future<void> _rename(String current) async {
    final controller = TextEditingController(text: current);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Household name'),
        content: TextField(controller: controller, autofocus: true, textCapitalization: TextCapitalization.words),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (name != null && name.isNotEmpty && name != current) await _save({'name': name});
  }

  static String _ordinal(int n) {
    if (n % 100 >= 11 && n % 100 <= 13) return '${n}th';
    return '$n${const {1: 'st', 2: 'nd', 3: 'rd'}[n % 10] ?? 'th'}';
  }

  String _dateExample(String rubyFormat) {
    final sample = DateTime(DateTime.now().year, 3, 7);
    final dart = rubyFormat
        .replaceAll('%Y', 'yyyy')
        .replaceAll('%m', 'MM')
        .replaceAll('%d', 'dd')
        .replaceAll('%e', 'd')
        .replaceAll('%b', 'MMM');
    try {
      return DateFormat(dart).format(sample);
    } catch (_) {
      return rubyFormat;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    final p = _prefs;
    String labelOf(List<(String, String)> list, String value) => list.where((o) => o.$1 == value || o.$2 == value).map((o) => o.$2 == value ? o.$1 : o.$2).firstOrNull ?? value;

    return CatalogListScaffold(
      title: 'Preferences',
      loading: p == null,
      error: _error,
      onRefresh: _load,
      actions: [if (_saving) const Padding(padding: EdgeInsets.all(16), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))],
      children: p == null
          ? const []
          : [
              const SectionLabel('Household'),
              SureListGroup(children: [
                SureListRow(title: 'Name', trailing: Text(p.name, style: TextStyle(color: palette.textSecondary)), onTap: () => _rename(p.name)),
                SureListRow(
                  title: 'Currency',
                  subtitle: 'Net worth and budgets are shown in this',
                  trailing: Text(p.currency, style: TextStyle(color: palette.textSecondary)),
                  onTap: () => _pick('Currency', [for (final c in _currencies) ('${c.$1} · ${c.$2}', c.$1)], p.currency, 'currency'),
                ),
                SureListRow(
                  title: 'Country',
                  trailing: Text(labelOf([for (final c in _countries) (c.$2, c.$1)], p.country), style: TextStyle(color: palette.textSecondary)),
                  onTap: () => _pick('Country', [for (final c in _countries) (c.$2, c.$1)], p.country, 'country'),
                ),
              ]),
              const SectionLabel('Dates'),
              SureListGroup(children: [
                SureListRow(
                  title: 'Date format',
                  trailing: Text(_dateExample(p.dateFormat), style: TextStyle(color: palette.textSecondary)),
                  onTap: () => _pick('Date format', [for (final f in p.dateFormats) ('${f.$1}  ·  ${_dateExample(f.$2)}', f.$2)], p.dateFormat, 'date_format'),
                ),
                SureListRow(
                  title: 'Timezone',
                  trailing: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 170),
                    child: Text(p.timezone, overflow: TextOverflow.ellipsis, style: TextStyle(color: palette.textSecondary)),
                  ),
                  onTap: () => _pick('Timezone', p.timezones, p.timezone, 'timezone'),
                ),
              ]),
              const SectionLabel('Budgets'),
              SureListGroup(children: [
                SureListRow(
                  title: 'Month starts on the',
                  subtitle: 'Use your payday if you budget paycheck to paycheck',
                  trailing: Text(_ordinal(p.monthStartDay), style: TextStyle(color: palette.textSecondary)),
                  onTap: () => _pick('Month starts on the', [for (var d = 1; d <= 28; d++) (_ordinal(d), '$d')], '${p.monthStartDay}', 'month_start_day'),
                ),
                SureListRow(
                  title: 'Count investing as spending',
                  subtitle: 'Money moved into investment accounts shows in spending',
                  trailing: V2Switch(
                    value: p.investmentContributionsAsSpending,
                    onChanged: _saving ? null : (v) => _save({'investment_contributions_as_spending': v}),
                  ),
                ),
              ]),
            ],
    );
  }
}

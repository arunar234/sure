import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/privacy_provider.dart';
import '../services/native_bridge.dart';
import 'api.dart';
import 'api_access.dart';
import 'ui.dart';

/// A year's sales, income and vests for a tax return, and a zip of
/// spreadsheets to hand to whoever prepares it.
class TaxYearScreen extends StatefulWidget {
  const TaxYearScreen({super.key, this.api, this.share});
  final AuditorApi? api;

  /// Hands over the exported file; replaced in tests.
  final Future<void> Function(String path)? share;

  @override
  State<TaxYearScreen> createState() => _TaxYearScreenState();
}

class _TaxYearScreenState extends State<TaxYearScreen> with ApiAccess {
  // Through early spring the return being prepared is last year's.
  late int _year = DateTime.now().month <= 4 ? DateTime.now().year - 1 : DateTime.now().year;
  TaxYearSummary? _summary;
  Set<String>? _picked;
  String? _error;

  @override
  AuditorApi? get givenApi => widget.api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final year = _year, picked = _picked;
    try {
      final summary = await (await api())?.taxYear(year, accountIds: picked?.toList());
      // A slow reply for a year or accounts you've since changed isn't wanted.
      if (!mounted || summary == null || year != _year || picked != _picked) return;
      setState(() {
        _summary = summary;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load $year. Check Tailscale and pull to retry.");
    }
  }

  void _pickYear(int year) {
    setState(() {
      _year = year;
      _summary = null;
    });
    _load();
  }

  void _toggle(String id, bool on) {
    final now = {for (final a in _summary!.accounts) if (_picked?.contains(a.id) ?? a.included) a.id};
    setState(() => _picked = on ? {...now, id} : ({...now}..remove(id)));
    _load();
  }

  Future<bool> _export() => change((api) async {
        final bytes = await api.taxExport(_year, accountIds: _picked?.toList());
        final file = File('${Directory.systemTemp.path}/auditor-taxes-$_year.zip');
        await file.writeAsBytes(bytes, flush: true);
        try {
          await (widget.share ?? NativeBridge.instance.share)(file.path);
        } finally {
          // Whatever was chosen in the share sheet has its own copy.
          if (file.existsSync()) file.deleteSync();
        }
      }, failure: "Couldn't make the export. Check your connection and try again.");

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    final s = _summary;
    final now = DateTime.now().year;
    String money(double v) => V2.money(v, hidden: hidden, decimals: 0);
    Widget line(String label, String value, {String? detail, Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: const TextStyle(fontSize: 15)),
                if (detail != null) Text(detail, style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
              ]),
            ),
            const SizedBox(width: 8),
            Text(value, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, fontFeatures: V2.tabular, color: color)),
          ]),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Tax year')),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(V2.pad, 8, V2.pad, 40),
          children: [
            V2Chips<int>(options: [for (var y = now; y > now - 4; y--) (y, '$y')], selected: _year, onSelected: _pickYear),
            const SizedBox(height: 12),
            if (_error != null) V2Message(_error!, isError: true),
            V2Handoff(
              ready: s != null || _error != null,
              placeholder: const V2Skeleton(rows: 6),
              child: s == null
                  ? const SizedBox()
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (s.unknownSales > 0) ...[
                        V2Card(
                          padding: const EdgeInsets.all(14),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Icon(Icons.info_outline, size: 20, color: V2.amber(context)),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '${s.unknownSales == 1 ? '1 sale is' : '${s.unknownSales} sales are'} missing the purchase price (${money(s.unknownProceeds)} of sales), so the gain below leaves ${s.unknownSales == 1 ? 'it' : 'them'} out. Use the 1099-B from your brokerage for ${s.unknownSales == 1 ? 'it' : 'those'}.',
                                style: const TextStyle(fontSize: 14, height: 1.35),
                              ),
                            ),
                          ]),
                        ),
                        const SizedBox(height: 12),
                      ],
                      V2Group(indent: V2Group.plain, children: [
                        line('Sales', money(s.proceeds), detail: '${s.sales} sale${s.sales == 1 ? '' : 's'} in the accounts below'),
                        line('Gain or loss', V2.money(s.knownGain, hidden: hidden, decimals: 0, signed: true),
                            detail: s.unknownSales > 0 ? 'Where the purchase price is known' : null, color: s.knownGain < 0 ? V2.red(context) : (s.knownGain > 0 ? V2.green(context) : null)),
                        line('Dividends', money(s.dividends)),
                        line('Interest', money(s.interest)),
                        if (s.withheld > 0) line('Tax held back', money(s.withheld), detail: 'From dividends and interest'),
                      ]),
                      if (s.vests > 0) ...[
                        const V2Section('Stock that vested'),
                        V2Group(indent: V2Group.plain, children: [
                          line('Worth when it vested', money(s.vestValue), detail: '${s.vests} vest${s.vests == 1 ? '' : 's'}; already in your W-2 pay'),
                          line('Tax held back', money(s.vestTax), detail: 'Also on the W-2'),
                        ]),
                      ],
                      const V2Section('Deductible'),
                      s.taggedCount > 0
                          ? V2Group(indent: V2Group.plain, children: [line('Tagged “tax”', money(s.tagged), detail: '${s.taggedCount} transaction${s.taggedCount == 1 ? '' : 's'}')])
                          : Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              child: Text('Nothing yet. Tag donations, medical bills and the like “tax” and they add up here.', style: TextStyle(fontSize: 14, color: V2.subtle(context))),
                            ),
                      const SizedBox(height: 20),
                      V2ProgressButton(label: 'Export $_year', icon: Icons.ios_share, doneLabel: 'Exported', onPressed: _export),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                        child: Text('A zip of spreadsheets for you or your accountant. It holds account names and amounts, so send it somewhere private.', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                      ),
                      if (s.accounts.isNotEmpty) ...[
                        const V2Section('Accounts counted'),
                        V2Group(indent: V2Group.plain, children: [
                          for (final a in s.accounts) V2SwitchTile(title: Text(a.name), value: _picked?.contains(a.id) ?? a.included, onChanged: (on) => _toggle(a.id, on)),
                        ]),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                          child: Text('Retirement accounts start switched off, since trades inside them aren’t taxed.', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
                        ),
                      ],
                    ]),
            ),
          ],
        ),
      ),
    );
  }
}
